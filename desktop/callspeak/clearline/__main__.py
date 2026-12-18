"""Speed and accuracy check for Quick Clearline, against whisper.cpp when it is installed.

    python -m callspeak.clearline models/whisper/ggml-small.bin clip1.wav clip2.wav --compare

Each WAV (16-bit PCM, any rate, mono or stereo, up to 30 s) is transcribed with:
  clearline      Quick Clearline, encoder sized to the speech (CallSpeak's live setting)
  clearline-30s  Quick Clearline with the original 30 s window (--compare)
  whisper.cpp pywhispercpp as CallSpeak used it so far: 30 s window for final text (--compare)
  whisper.cpp-short  pywhispercpp with the same speech-sized window (--compare)

A reference transcript next to the clip (clip1.txt) or --ref "..." (single clip) adds the
character error rate (CER, spaces and punctuation ignored), the usual measure for Korean.
"""

from __future__ import annotations

import argparse
from dataclasses import replace
from pathlib import Path
import re
import sys
import time
import wave

import numpy as np

from ..dsp import StreamingResampler
from .decoding import DecodeOptions, QuickClearline, audio_window_frames

_STRIP = re.compile(r"[\s\.,!?~'\"·…\-:;()\[\]]+")


def read_wav_16k(path: str | Path) -> np.ndarray:
    with wave.open(str(path), "rb") as wf:
        if wf.getsampwidth() != 2:
            raise ValueError(f"{path}: only 16-bit PCM WAV is supported")
        rate, channels = wf.getframerate(), wf.getnchannels()
        raw = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
    audio = (raw.astype(np.float32) / 32768.0).reshape(-1, channels).mean(axis=1)
    if rate != 16_000:
        audio = StreamingResampler(rate).process(audio.astype(np.float32))
    return np.ascontiguousarray(audio, dtype=np.float32)


def char_error_rate(hyp: str, ref: str) -> float:
    h, r = _STRIP.sub("", hyp).lower(), _STRIP.sub("", ref).lower()
    if not r:
        return 0.0 if not h else 1.0
    prev = list(range(len(h) + 1))
    for i, rc in enumerate(r, 1):
        cur = [i] + [0] * len(h)
        for j, hc in enumerate(h, 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (rc != hc))
        prev = cur
    return prev[-1] / len(r)


def _whispercpp(model_path: str, language: str, threads: int):
    try:
        from pywhispercpp.model import Model
    except Exception:
        return None
    return Model(model_path, redirect_whispercpp_logs_to=None, n_threads=threads, language=language,
                 translate=False, no_context=True, no_timestamps=True, single_segment=True,
                 print_progress=False, print_realtime=False, print_timestamps=False, print_special=False,
                 suppress_blank=True, suppress_nst=True)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="python -m callspeak.clearline", description=__doc__.split("\n\n")[0])
    ap.add_argument("model", help="whisper.cpp ggml model, e.g. models/whisper/ggml-small.bin")
    ap.add_argument("wavs", nargs="+", help="16-bit PCM WAV files (up to 30 s each)")
    ap.add_argument("--language", default="ko")
    ap.add_argument("--ref", help="reference transcript (with a single WAV)")
    ap.add_argument("--compare", action="store_true", help="also run the 30 s window and whisper.cpp")
    ap.add_argument("--threads", type=int, default=4, help="whisper.cpp threads")
    ap.add_argument("--max-tokens", type=int, default=None, help="cap tokens per clip (benchmarks)")
    ap.add_argument("--greedy", action="store_true", help="one greedy pass, no temperature fallback")
    args = ap.parse_args(argv)

    options = DecodeOptions(language=args.language, max_tokens=args.max_tokens)
    if args.greedy:
        options = replace(options, temperatures=(0.0,))
    cpp_params: dict[str, object] = {"language": args.language}
    if args.max_tokens:
        cpp_params["max_tokens"] = args.max_tokens
    if args.greedy:
        cpp_params["temperature_inc"] = 0.0

    t0 = time.perf_counter()
    engine = QuickClearline(args.model, options)
    print(f"Quick Clearline loaded in {time.perf_counter() - t0:.1f}s", flush=True)
    wcpp = _whispercpp(args.model, args.language, args.threads) if args.compare else None
    if args.compare and wcpp is None:
        print("(pywhispercpp is not installed: whisper.cpp columns skipped)")

    totals: dict[str, list[float]] = {}
    for wav in args.wavs:
        audio = read_wav_16k(wav)[: 30 * 16_000]
        seconds = audio.size / 16_000
        ref = args.ref if args.ref and len(args.wavs) == 1 else None
        txt = Path(wav).with_suffix(".txt")
        if ref is None and txt.is_file():
            ref = txt.read_text(encoding="utf-8").strip()
        print(f"\n{wav} ({seconds:.1f}s)" + (f"\n  ref: {ref}" if ref else ""))

        runs = [("clearline", lambda: engine.transcribe(audio).text)]
        if args.compare:
            full = replace(options, full_window=True)
            runs.append(("clearline-30s", lambda: engine.transcribe(audio, full).text))
            if wcpp is not None:
                ctx = audio_window_frames(audio.size)
                for name, ac in (("whisper.cpp", 0), ("whisper.cpp-short", ctx)):
                    runs.append((name, lambda ac=ac: "".join(
                        s.text for s in wcpp.transcribe(audio, audio_ctx=ac, **cpp_params)).strip()))
        for name, run in runs:
            t = time.perf_counter()
            text = run()
            dt = time.perf_counter() - t
            line = f"  {name:18s} {dt * 1000:7.0f} ms  RTF {dt / max(seconds, 1e-6):5.2f}"
            stats = totals.setdefault(name, [0.0, 0.0, 0.0, 0.0])
            stats[0] += dt
            stats[1] += seconds
            if ref:
                cer = char_error_rate(text, ref)
                stats[2] += cer * len(_STRIP.sub("", ref))
                stats[3] += len(_STRIP.sub("", ref))
                line += f"  CER {cer * 100:5.1f}%"
            print(line + f"  | {text}", flush=True)

    print("\nsummary")
    for name, (dt, secs, errs, chars) in totals.items():
        cer = f"  CER {errs / chars * 100:5.1f}%" if chars else ""
        print(f"  {name:18s} total {dt:6.1f}s for {secs:6.1f}s audio  RTF {dt / max(secs, 1e-6):5.2f}{cer}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
