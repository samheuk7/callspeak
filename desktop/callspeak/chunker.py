from __future__ import annotations

import re


class TextChunker:
    """Splits long Korean/English paragraphs into clean sentence chunks for responsive TTS playback."""

    _SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?。！？\n])\s+")

    @staticmethod
    def normalize(text: str) -> str:
        cleaned = text.replace("\r\n", "\n").replace("\r", "\n")
        return cleaned.strip()

    @classmethod
    def split(cls, raw_text: str, max_chars: int = 180) -> list[str]:
        text = cls.normalize(raw_text)
        if not text:
            return []
        if len(text) <= max_chars:
            return [text]

        sentences = [s.strip() for s in cls._SENTENCE_SPLIT_RE.split(text) if s.strip()]
        chunks: list[str] = []
        current = ""

        for sentence in sentences:
            if len(sentence) > max_chars:
                if current:
                    chunks.append(current)
                    current = ""
                chunks.extend(cls._split_long_sentence(sentence, max_chars))
                continue

            candidate = f"{current} {sentence}".strip() if current else sentence
            if len(candidate) <= max_chars:
                current = candidate
            else:
                if current:
                    chunks.append(current)
                current = sentence

        if current:
            chunks.append(current)
        return chunks

    @staticmethod
    def _split_long_sentence(sentence: str, max_chars: int) -> list[str]:
        words = sentence.split(" ")
        parts: list[str] = []
        buf = ""
        for word in words:
            if len(word) > max_chars:
                if buf:
                    parts.append(buf)
                    buf = ""
                for i in range(0, len(word), max_chars):
                    parts.append(word[i : i + max_chars])
                continue
            cand = f"{buf} {word}".strip() if buf else word
            if len(cand) <= max_chars:
                buf = cand
            else:
                if buf:
                    parts.append(buf)
                buf = word
        if buf:
            parts.append(buf)
        return parts
