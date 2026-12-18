from __future__ import annotations

import sys


def caption_self_test(wav_path: str) -> int:
    """`CallSpeak --caption-test file.wav`: runs the offline caption engine on a 16-bit PCM WAV
    and prints the recognized sentences. Diagnoses model/library bundling without audio devices."""
    import time
    import wave

    import numpy as np

    from callspeak.caption_engine import CaptionEngine
    from callspeak.stt_models import find_caption_models

    models = find_caption_models()
    print(f"models: {models.root if models else 'NOT FOUND'}", flush=True)
    if models is None:
        return 2

    with wave.open(wav_path, "rb") as wf:
        rate = wf.getframerate()
        channels = wf.getnchannels()
        if wf.getsampwidth() != 2:
            print("only 16-bit PCM WAV is supported")
            return 2
        raw = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
    audio = (raw.astype(np.float32) / 32768.0).reshape(-1, channels)
    audio = np.concatenate([audio, np.zeros((rate, channels), dtype=np.float32)])

    finals: list[str] = []
    engine = CaptionEngine(on_partial=lambda _t: None, on_final=finals.append,
                           on_error=lambda m: print("error:", m))
    started = time.time()
    engine._load_models()
    print(f"engine: {engine.asr_engine}, model: {engine.models.asr_model.name}", flush=True)
    engine._running.set()
    import threading

    engine._worker = threading.Thread(target=engine._run, daemon=True)
    engine._worker.start()
    block = max(1, rate // 20)
    for i in range(0, len(audio), block):
        engine.feed(audio[i:i + block], rate)
    engine.wait_until_idle()
    engine.stop()
    for line in finals:
        print("caption:", line)
    print(f"done in {time.time() - started:.1f}s ({len(audio) / rate:.1f}s audio)")
    return 0 if finals else 1


def main() -> int:
    if len(sys.argv) >= 3 and sys.argv[1] == "--caption-test":
        return caption_self_test(sys.argv[2])
    from callspeak.ui import run_app

    return run_app()


if __name__ == "__main__":
    sys.exit(main())
