"""Quick Clearline: CallSpeak's own Whisper inference engine (NumPy only).

Runs OpenAI Whisper models (MIT) straight from the whisper.cpp ggml-*.bin files CallSpeak
already ships, without whisper.cpp. It follows whisper.cpp's decoding rules (greedy, then
temperature fallback with best-of-5), with two differences that make captions lighter:

- The encoder sees only the speech plus a short margin (`audio_window_frames`), not a
  30 s window padded with silence, so a 2-8 s utterance costs a fraction of the work.
- Attention is exact over that window (whisper.cpp's flash attention pads keys to a
  multiple of 256 without masking them).

Select it for live captions with CALLSPEAK_ASR_ENGINE=clearline, and compare it with
whisper.cpp on your own recordings with `python -m callspeak.clearline --help`.
"""

from .decoding import DecodeOptions, DecodeResult, QuickClearline, audio_window_frames

__all__ = ["DecodeOptions", "DecodeResult", "QuickClearline", "audio_window_frames"]
