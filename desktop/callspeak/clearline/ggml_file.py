"""Reader and writer for Whisper models in the whisper.cpp (legacy ggml) file format.

CallSpeak already ships Whisper as ggml-*.bin files for whisper.cpp; Quick Clearline
reads the very same files, so nothing new has to be downloaded.

File layout (all integers little-endian int32):

    magic 0x67676d6c ("ggml")
    hparams: n_vocab n_audio_ctx n_audio_state n_audio_head n_audio_layer
             n_text_ctx n_text_state n_text_head n_text_layer n_mels ftype
    mel filters: n_mel n_fft, then n_mel*n_fft float32
    vocab: count, then per token: length + raw bytes
    tensors until EOF: n_dims name_len type, ne[0..n_dims) (fastest axis first), name, data

Quantized tensors (Q4_0/Q4_1/Q5_0/Q5_1/Q8_0) are expanded to float32 on load, because NumPy
multiplies float32 matrices through BLAS far faster than anything it could do on packed blocks.
"""

from __future__ import annotations

from dataclasses import astuple, dataclass
import struct
from pathlib import Path

import numpy as np

GGML_MAGIC = 0x67676D6C
QNT_VERSION_FACTOR = 1000

TYPE_F32 = 0
TYPE_F16 = 1
TYPE_Q4_0 = 2
TYPE_Q4_1 = 3
TYPE_Q5_0 = 6
TYPE_Q5_1 = 7
TYPE_Q8_0 = 8

QK = 32  # values per quantized block

_BLOCK_DTYPES = {
    TYPE_Q4_0: np.dtype([("d", "<f2"), ("qs", "u1", 16)]),
    TYPE_Q4_1: np.dtype([("d", "<f2"), ("m", "<f2"), ("qs", "u1", 16)]),
    TYPE_Q5_0: np.dtype([("d", "<f2"), ("qh", "<u4"), ("qs", "u1", 16)]),
    TYPE_Q5_1: np.dtype([("d", "<f2"), ("m", "<f2"), ("qh", "<u4"), ("qs", "u1", 16)]),
    TYPE_Q8_0: np.dtype([("d", "<f2"), ("qs", "i1", 32)]),
}

TYPE_NAMES = {TYPE_F32: "f32", TYPE_F16: "f16", TYPE_Q4_0: "q4_0", TYPE_Q4_1: "q4_1",
              TYPE_Q5_0: "q5_0", TYPE_Q5_1: "q5_1", TYPE_Q8_0: "q8_0"}


class GgmlFormatError(ValueError):
    pass


@dataclass(frozen=True)
class WhisperHParams:
    n_vocab: int
    n_audio_ctx: int
    n_audio_state: int
    n_audio_head: int
    n_audio_layer: int
    n_text_ctx: int
    n_text_state: int
    n_text_head: int
    n_text_layer: int
    n_mels: int
    ftype: int

    @property
    def is_multilingual(self) -> bool:
        return self.n_vocab >= 51865


@dataclass
class GgmlWhisperFile:
    hparams: WhisperHParams
    mel_filters: np.ndarray  # (n_mel, n_fft) float32
    vocab: list[bytes]  # token bytes for ids 0..len-1 (special tokens are not stored)
    tensors: dict[str, np.ndarray]  # float32, shaped like the PyTorch state dict
    tensor_types: dict[str, int]


# ---------------------------------------------------------------- dequantization


def _f16(a: np.ndarray) -> np.ndarray:
    return a.astype(np.float32)[:, None]


def _nibbles(qs: np.ndarray) -> np.ndarray:
    # first half of a block = low nibbles, second half = high nibbles
    return np.concatenate([qs & 0x0F, qs >> 4], axis=1).astype(np.int32)


def _high_bits(qh: np.ndarray) -> np.ndarray:
    j = np.arange(16, dtype=np.uint32)
    lo = ((qh[:, None] >> j) << 4) & 0x10
    hi = (qh[:, None] >> (j + 12)) & 0x10
    return np.concatenate([lo, hi], axis=1).astype(np.int32)


def dequantize(raw: bytes | memoryview, ttype: int, count: int) -> np.ndarray:
    """Returns `count` float32 values from raw tensor bytes of the given ggml type."""
    if ttype == TYPE_F32:
        return np.frombuffer(raw, dtype="<f4", count=count).astype(np.float32)
    if ttype == TYPE_F16:
        return np.frombuffer(raw, dtype="<f2", count=count).astype(np.float32)
    dtype = _BLOCK_DTYPES.get(ttype)
    if dtype is None:
        raise GgmlFormatError(f"unsupported tensor type {ttype}")
    if count % QK:
        raise GgmlFormatError("quantized tensor size is not a multiple of 32")
    b = np.frombuffer(raw, dtype=dtype, count=count // QK)
    if ttype == TYPE_Q8_0:
        out = b["qs"].astype(np.float32) * _f16(b["d"])
    elif ttype == TYPE_Q4_0:
        out = (_nibbles(b["qs"]) - 8).astype(np.float32) * _f16(b["d"])
    elif ttype == TYPE_Q4_1:
        out = _nibbles(b["qs"]).astype(np.float32) * _f16(b["d"]) + _f16(b["m"])
    elif ttype == TYPE_Q5_0:
        q = (_nibbles(b["qs"]) | _high_bits(b["qh"])) - 16
        out = q.astype(np.float32) * _f16(b["d"])
    else:  # TYPE_Q5_1
        q = _nibbles(b["qs"]) | _high_bits(b["qh"])
        out = q.astype(np.float32) * _f16(b["d"]) + _f16(b["m"])
    return out.reshape(-1)


def tensor_nbytes(ttype: int, count: int) -> int:
    if ttype == TYPE_F32:
        return 4 * count
    if ttype == TYPE_F16:
        return 2 * count
    dtype = _BLOCK_DTYPES.get(ttype)
    if dtype is None:
        raise GgmlFormatError(f"unsupported tensor type {ttype}")
    return dtype.itemsize * (count // QK)


# ---------------------------------------------------------------- reading


class _Reader:
    def __init__(self, data: memoryview) -> None:
        self.data = data
        self.pos = 0

    def ints(self, n: int) -> tuple[int, ...]:
        end = self.pos + 4 * n
        if end > len(self.data):
            raise GgmlFormatError("unexpected end of model file")
        values = struct.unpack_from(f"<{n}i", self.data, self.pos)
        self.pos = end
        return values

    def take(self, n: int) -> memoryview:
        end = self.pos + n
        if n < 0 or end > len(self.data):
            raise GgmlFormatError("unexpected end of model file")
        chunk = self.data[self.pos:end]
        self.pos = end
        return chunk

    @property
    def at_end(self) -> bool:
        return self.pos >= len(self.data)


def load_ggml_whisper(path: str | Path) -> GgmlWhisperFile:
    data = memoryview(Path(path).read_bytes())
    r = _Reader(data)
    (magic,) = r.ints(1)
    if magic != GGML_MAGIC:
        raise GgmlFormatError("not a whisper.cpp ggml model (bad magic)")
    hp = WhisperHParams(*r.ints(11))
    if hp.n_audio_state != hp.n_text_state:
        raise GgmlFormatError("audio and text widths differ")

    n_mel, n_fft = r.ints(2)
    filters = np.frombuffer(r.take(4 * n_mel * n_fft), dtype="<f4").astype(np.float32).reshape(n_mel, n_fft)

    (n_tokens,) = r.ints(1)
    vocab: list[bytes] = []
    for _ in range(n_tokens):
        (length,) = r.ints(1)
        vocab.append(bytes(r.take(length)))

    tensors: dict[str, np.ndarray] = {}
    types: dict[str, int] = {}
    while not r.at_end:
        n_dims, name_len, ttype = r.ints(3)
        if not 1 <= n_dims <= 4:
            raise GgmlFormatError(f"bad tensor rank {n_dims}")
        ne = r.ints(n_dims)
        name = bytes(r.take(name_len)).decode("utf-8")
        count = int(np.prod(ne))
        raw = r.take(tensor_nbytes(ttype, count))
        shape = tuple(reversed(ne))
        arr = dequantize(raw, ttype, count).reshape(shape)
        if name in ("encoder.conv1.bias", "encoder.conv2.bias"):
            arr = arr.reshape(-1)  # stored as (n_state, 1)
        tensors[name] = np.ascontiguousarray(arr)
        types[name] = ttype
    return GgmlWhisperFile(hp, filters, vocab, tensors, types)


# ---------------------------------------------------------------- writing (tests, tools)


def _fp32_to_fp16_bits(x: np.ndarray) -> np.ndarray:
    return x.astype(np.float16)


def quantize(values: np.ndarray, ttype: int) -> bytes:
    """ggml reference quantizers (quantize_row_*_ref) for Q8_0 and Q5_0."""
    x = np.asarray(values, dtype=np.float32).reshape(-1, QK)
    if ttype == TYPE_Q8_0:
        amax = np.abs(x).max(axis=1)
        d = amax / 127.0
        inv = np.divide(1.0, d, out=np.zeros_like(d), where=d != 0)
        out = np.zeros(x.shape[0], dtype=_BLOCK_DTYPES[TYPE_Q8_0])
        out["d"] = _fp32_to_fp16_bits(d)
        out["qs"] = np.round(x * inv[:, None]).astype(np.int8)
        return out.tobytes()
    if ttype == TYPE_Q5_0:
        idx = np.abs(x).argmax(axis=1)
        mx = x[np.arange(x.shape[0]), idx]
        d = mx / -16.0
        inv = np.divide(1.0, d, out=np.zeros_like(d), where=d != 0)
        q = np.minimum(31, (x * inv[:, None] + 16.5).astype(np.int8)).astype(np.uint32)
        lo, hi = q[:, :16], q[:, 16:]
        out = np.zeros(x.shape[0], dtype=_BLOCK_DTYPES[TYPE_Q5_0])
        out["d"] = _fp32_to_fp16_bits(d)
        out["qs"] = ((lo & 0x0F) | ((hi & 0x0F) << 4)).astype(np.uint8)
        j = np.arange(16, dtype=np.uint32)
        qh = (((lo & 0x10) >> 4) << j).sum(axis=1) | (((hi & 0x10) >> 4) << (j + 16)).sum(axis=1)
        out["qh"] = qh.astype(np.uint32)
        return out.tobytes()
    raise GgmlFormatError(f"cannot quantize to type {ttype}")


def default_tensor_type(name: str, arr: np.ndarray, weight_type: int) -> int:
    """Same choice as whisper.cpp's converter + quantizer: matrices use the weight type,
    vectors, conv biases and positional embeddings stay float32, conv kernels at most f16."""
    if arr.ndim < 2 or name.endswith("positional_embedding") or name in ("encoder.conv1.bias", "encoder.conv2.bias"):
        return TYPE_F32
    if arr.ndim == 3:
        return TYPE_F32 if weight_type == TYPE_F32 else TYPE_F16
    return weight_type


def write_ggml_whisper(path: str | Path, hparams: WhisperHParams, mel_filters: np.ndarray,
                       vocab: list[bytes], tensors: dict[str, np.ndarray], weight_type: int = TYPE_F16) -> None:
    with open(path, "wb") as f:
        f.write(struct.pack("<i", GGML_MAGIC))
        f.write(struct.pack("<11i", *astuple(hparams)))
        filt = np.asarray(mel_filters, dtype=np.float32)
        f.write(struct.pack("<2i", *filt.shape))
        f.write(filt.astype("<f4").tobytes())
        f.write(struct.pack("<i", len(vocab)))
        for tok in vocab:
            f.write(struct.pack("<i", len(tok)))
            f.write(tok)
        for name, arr in tensors.items():
            arr = np.asarray(arr, dtype=np.float32)
            if name in ("encoder.conv1.bias", "encoder.conv2.bias"):
                arr = arr.reshape(-1, 1)
            ttype = default_tensor_type(name, arr, weight_type)
            if ttype in _BLOCK_DTYPES and arr.shape[-1] % QK:
                ttype = TYPE_F16
            encoded = name.encode("utf-8")
            f.write(struct.pack("<3i", arr.ndim, len(encoded), ttype))
            f.write(struct.pack(f"<{arr.ndim}i", *reversed(arr.shape)))
            f.write(encoded)
            if ttype == TYPE_F32:
                f.write(arr.astype("<f4").tobytes())
            elif ttype == TYPE_F16:
                f.write(arr.astype("<f2").tobytes())
            else:
                f.write(quantize(arr, ttype))
