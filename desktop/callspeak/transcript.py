from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime

from .models import OutputMode


@dataclass(frozen=True)
class TranscriptEntry:
    text: str
    output_mode: OutputMode
    timestamp: datetime = field(default_factory=datetime.now)
    label: str | None = None  # e.g. "상대방 · 실시간 자막"; defaults to the output mode title


CAPTION_LABEL = "상대방 · 실시간 자막"


def format_transcript_text(entries: list[TranscriptEntry], exported_at: datetime | None = None) -> str:
    now = exported_at or datetime.now()
    lines = [
        "========================================",
        "CallSpeak 통화 발화 기록",
        f"저장 시각: {now.strftime('%Y-%m-%d %H:%M:%S')}",
        f"총 발화 수: {len(entries)}건",
        "========================================",
        "",
    ]
    for entry in entries:
        lines.append(f"[{entry.timestamp.strftime('%H:%M:%S')}] ({entry.label or entry.output_mode.title})")
        lines.append(entry.text)
        lines.append("")
    return "\n".join(lines)


def default_transcript_filename(now: datetime | None = None) -> str:
    ts = (now or datetime.now()).strftime("%Y-%m-%d_%H%M%S")
    return f"CallSpeak_통화기록_{ts}.txt"
