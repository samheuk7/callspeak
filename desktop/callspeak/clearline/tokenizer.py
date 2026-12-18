"""Whisper token ids and text decoding, from the vocabulary stored in the ggml model file.

Special-token ids follow whisper.cpp (whisper_vocab): the multilingual models shift every
special token by one after <|endoftext|>, and large-v3 (100 languages) by one more.
"""

from __future__ import annotations

# whisper.cpp g_lang order (the language token is sot + 1 + index).
LANGUAGES = (
    "en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu ta no "
    "th ur hr bg lt la mi ml cy sk te fa lv bn sr az sl kn et mk br eu is hy ne mn bs kk sq sw "
    "gl mr pa si km sn yo so af oc ka be tg sd gu am yi lo uz fo ht ps tk nn mt sa lb my bo tl "
    "mg as tt haw ln ha ba jw su yue"
).split()

# whisper.cpp non_speech_tokens (from OpenAI's tokenizer.non_speech_tokens).
NON_SPEECH_SYMBOLS = (
    '"', "#", "(", ")", "*", "+", "/", ":", ";", "<", "=", ">", "@", "[", "\\", "]", "^",
    "_", "`", "{", "|", "}", "~", "「", "」", "『", "』", "<<", ">>", "<<<", ">>>", "--",
    "---", "-(", "-[", "('", '("', "((", "))", "(((", ")))", "[[", "]]", "{{", "}}", "♪♪",
    "♪♪♪", "♩", "♪", "♫", "♬", "♭", "♮", "♯",
)


class WhisperTokenizer:
    def __init__(self, vocab: list[bytes], n_vocab: int) -> None:
        self.vocab = vocab
        self.n_vocab = n_vocab
        self.is_multilingual = n_vocab >= 51865
        self._to_id: dict[bytes, int] = {}
        for i, tok in enumerate(vocab):
            self._to_id.setdefault(tok, i)

        eot, sot = 50256, 50257
        translate, transcribe, solm, prev, nosp, notimestamps, beg = 50357, 50358, 50359, 50360, 50361, 50362, 50363
        if self.is_multilingual:
            eot += 1
            sot += 1
            dt = self.num_languages - 98
            translate += dt
            transcribe += dt
            solm += dt
            prev += dt
            nosp += dt
            notimestamps += dt
            beg += dt
        self.eot, self.sot = eot, sot
        self.translate, self.transcribe = translate, transcribe
        self.solm, self.prev, self.nosp = solm, prev, nosp
        self.no_timestamps, self.timestamp_begin = notimestamps, beg

    @property
    def num_languages(self) -> int:
        return self.n_vocab - 51765 - (1 if self.is_multilingual else 0)

    def language_token(self, language: str) -> int:
        code = language.lower()
        if code not in LANGUAGES or LANGUAGES.index(code) >= self.num_languages:
            raise ValueError(f"unsupported language: {language}")
        return self.sot + 1 + LANGUAGES.index(code)

    def prompt(self, language: str | None, translate: bool = False) -> list[int]:
        tokens = [self.sot]
        if self.is_multilingual:
            tokens.append(self.language_token(language or "en"))
            tokens.append(self.translate if translate else self.transcribe)
        tokens.append(self.no_timestamps)
        return tokens

    def token_id(self, text: str) -> int | None:
        return self._to_id.get(text.encode("utf-8"))

    def decode(self, ids: list[int]) -> str:
        data = b"".join(self.vocab[i] for i in ids if 0 <= i < min(self.eot, len(self.vocab)))
        return data.decode("utf-8", errors="ignore")

    def suppressed_ids(self, suppress_non_speech: bool) -> list[int]:
        """Ids that can never be sampled in no-timestamp transcription (whisper_process_logits)."""
        ids = {self.no_timestamps, self.sot, self.nosp, self.solm, self.translate, self.transcribe, self.prev}
        ids.update(self.sot + 1 + i for i in range(self.num_languages))
        ids.update(range(self.timestamp_begin, self.n_vocab))
        if suppress_non_speech:
            for sym in NON_SPEECH_SYMBOLS:
                for variant in (sym, " " + sym):
                    tid = self.token_id(variant)
                    if tid is not None:
                        ids.add(tid)
            for variant in (" -", " '"):
                tid = self.token_id(variant)
                if tid is not None:
                    ids.add(tid)
        return sorted(i for i in ids if 0 <= i < self.n_vocab)
