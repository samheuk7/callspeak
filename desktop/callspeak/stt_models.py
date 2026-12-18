"""Locates the bundled offline speech-recognition models used for live call captions.

Layout (inside any of the candidate roots below):

    models/
      silero_vad.onnx            Silero VAD (speech segmentation, ONNX Runtime)
      whisper/
        ggml-small.bin           Whisper model in whisper.cpp (ggml) format

The models are bundled into the installers by scripts/fetch-stt-models.(sh|ps1);
they are too large to commit to git.
"""

from __future__ import annotations

from dataclasses import dataclass
import os
from pathlib import Path
import sys

# Preferred Whisper models, best first. Any other ggml-*.bin in models/whisper/ is used as a fallback.
PREFERRED_WHISPER_MODELS = (
    "ggml-large-v3-turbo-q5_0.bin",
    "ggml-small.bin",
    "ggml-base.bin",
)

# Quick Clearline (NumPy) expands quantized weights to float32, so it prefers small over
# large-v3-turbo (about 1 GB of memory instead of over 3 GB).
CLEARLINE_PREFERRED_MODELS = (
    "ggml-small.bin",
    "ggml-small-q8_0.bin",
    "ggml-small-q5_1.bin",
    "ggml-large-v3-turbo-q5_0.bin",
    "ggml-base.bin",
)


@dataclass(frozen=True)
class CaptionModelPaths:
    asr_model: Path
    vad_model: Path

    @property
    def root(self) -> Path:
        return self.vad_model.parent


def candidate_model_roots() -> list[Path]:
    roots: list[Path] = []
    env = os.environ.get("CALLSPEAK_MODELS_DIR")
    if env:
        roots.append(Path(env))

    meipass = getattr(sys, "_MEIPASS", None)  # PyInstaller one-dir/one-file bundle
    if meipass:
        roots.append(Path(meipass) / "models")

    exe_dir = Path(sys.executable).resolve().parent
    roots.append(exe_dir / "models")
    roots.append(exe_dir.parent / "Resources" / "models")  # macOS .app bundle

    repo_root = Path(__file__).resolve().parents[2]
    roots.append(repo_root / "models")

    roots.append(Path("/opt/callspeak/models"))
    roots.append(Path("/usr/share/callspeak/models"))
    return roots


def find_whisper_model(whisper_dir: Path, preferred: tuple[str, ...] = PREFERRED_WHISPER_MODELS) -> Path | None:
    if not whisper_dir.is_dir():
        return None
    for name in preferred:
        candidate = whisper_dir / name
        if candidate.is_file():
            return candidate
    others = sorted(p for p in whisper_dir.glob("ggml-*.bin") if p.is_file())
    return others[0] if others else None


def find_caption_models(preferred: tuple[str, ...] = PREFERRED_WHISPER_MODELS) -> CaptionModelPaths | None:
    for root in candidate_model_roots():
        vad = root / "silero_vad.onnx"
        if not vad.is_file():
            continue
        asr = find_whisper_model(root / "whisper", preferred)
        if asr is not None:
            return CaptionModelPaths(asr_model=asr, vad_model=vad)
    return None
