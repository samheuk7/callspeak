"""Locates the bundled offline speech-recognition models used for live call captions.

Layout (inside any of the candidate roots below):

    models/
      silero_vad.onnx
      sensevoice/
        model.int8.onnx
        tokens.txt
        LICENSE

The models are bundled into the installers by scripts/fetch-stt-models.(sh|ps1);
they are too large to commit to git.
"""

from __future__ import annotations

from dataclasses import dataclass
import os
from pathlib import Path
import sys


@dataclass(frozen=True)
class CaptionModelPaths:
    asr_model: Path
    tokens: Path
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


def find_caption_models() -> CaptionModelPaths | None:
    for root in candidate_model_roots():
        asr = root / "sensevoice" / "model.int8.onnx"
        tokens = root / "sensevoice" / "tokens.txt"
        vad = root / "silero_vad.onnx"
        if asr.is_file() and tokens.is_file() and vad.is_file():
            return CaptionModelPaths(asr_model=asr, tokens=tokens, vad_model=vad)
    return None
