from __future__ import annotations

from dataclasses import asdict
import json
import os
from pathlib import Path
import platform

from .models import AppSettings, OutputMode, QuickPhrase


class SettingsStore:
    """Persists ONLY app settings and explicitly user-saved quick phrases locally.
    Never saves typed input text to disk for privacy.
    """

    def __init__(self, config_dir: Path | None = None) -> None:
        self.config_dir = config_dir or self._default_config_dir()
        self.settings_path = self.config_dir / "settings.json"
        self.phrases_path = self.config_dir / "quick_phrases.json"

    @staticmethod
    def _default_config_dir() -> Path:
        sys_name = platform.system()
        if sys_name == "Windows":
            base = Path(os.environ.get("APPDATA", Path.home() / "AppData" / "Roaming"))
            return base / "CallSpeak"
        if sys_name == "Darwin":
            return Path.home() / "Library" / "Application Support" / "CallSpeak"
        base = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
        return base / "callspeak"

    def load_settings(self) -> AppSettings:
        if not self.settings_path.exists():
            return AppSettings()
        try:
            raw = json.loads(self.settings_path.read_text(encoding="utf-8"))
            mode_val = raw.get("output_mode", OutputMode.LOCAL_PREVIEW.value)
            mode = OutputMode(mode_val) if mode_val in {m.value for m in OutputMode} else OutputMode.LOCAL_PREVIEW
            return AppSettings(
                output_mode=mode,
                selected_voice_id=raw.get("selected_voice_id"),
                rate_multiplier=float(raw.get("rate_multiplier", 1.0)),
                tts_volume=float(raw.get("tts_volume", 0.85)),
                mic_volume=float(raw.get("mic_volume", 0.85)),
                enable_monitoring=bool(raw.get("enable_monitoring", True)),
                virtual_output_device_name=raw.get("virtual_output_device_name"),
                monitor_output_device_name=raw.get("monitor_output_device_name"),
                microphone_input_device_name=raw.get("microphone_input_device_name"),
                font_size=int(raw.get("font_size", 16)),
                app_language=str(raw.get("app_language", "ko")),
                caption_source_id=raw.get("caption_source_id"),
            )
        except Exception:
            return AppSettings()

    def save_settings(self, settings: AppSettings) -> None:
        self.config_dir.mkdir(parents=True, exist_ok=True)
        payload = asdict(settings)
        payload["output_mode"] = settings.output_mode.value
        self.settings_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")

    def load_quick_phrases(self) -> list[QuickPhrase]:
        if not self.phrases_path.exists():
            return []
        try:
            raw = json.loads(self.phrases_path.read_text(encoding="utf-8"))
            result: list[QuickPhrase] = []
            for item in raw:
                result.append(
                    QuickPhrase(
                        id=str(item.get("id") or ""),
                        title=str(item.get("title", "")),
                        text=str(item.get("text", "")),
                        shortcut_slot=item.get("shortcut_slot"),
                    )
                )
            return result
        except Exception:
            return []

    def save_quick_phrases(self, phrases: list[QuickPhrase]) -> None:
        self.config_dir.mkdir(parents=True, exist_ok=True)
        payload = [asdict(p) for p in phrases]
        self.phrases_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
