"""Test helper: drives libwhisper (whisper.cpp, as bundled with pywhispercpp) through ctypes,
so Quick Clearline's logits can be compared with whisper.cpp's for the same model file."""

from __future__ import annotations

import ctypes
import glob
import os
import site

import numpy as np

def find_libwhisper() -> str | None:
    dirs = list(site.getsitepackages()) + [site.getusersitepackages()]
    for d in dirs:
        for pattern in ("libwhisper.so*", "libwhisper*.dylib", "whisper.dll"):
            found = sorted(glob.glob(os.path.join(d, pattern)))
            if found:
                return found[0]
    return None


def _lib():
    path = find_libwhisper()
    if path is None:
        raise RuntimeError("libwhisper not found")
    return ctypes.CDLL(path)


class _Aheads(ctypes.Structure):
    _fields_ = [("n_heads", ctypes.c_size_t), ("heads", ctypes.c_void_p)]


class _CtxParams(ctypes.Structure):
    _fields_ = [("use_gpu", ctypes.c_bool), ("flash_attn", ctypes.c_bool), ("gpu_device", ctypes.c_int),
                ("dtw_token_timestamps", ctypes.c_bool), ("dtw_aheads_preset", ctypes.c_int),
                ("dtw_n_top", ctypes.c_int), ("dtw_aheads", _Aheads), ("dtw_mem_size", ctypes.c_size_t)]


class WhisperCpp:
    """Minimal whisper.cpp context: set mel or PCM, encode, decode and read the last logits row."""

    def __init__(self, path, flash_attn=True):
        L = self.L = _lib()
        L.whisper_context_default_params.restype = _CtxParams
        L.whisper_init_from_file_with_params.restype = ctypes.c_void_p
        L.whisper_init_from_file_with_params.argtypes = [ctypes.c_char_p, _CtxParams]
        L.whisper_init_from_file.restype = ctypes.c_void_p
        L.whisper_init_from_file.argtypes = [ctypes.c_char_p]
        L.whisper_set_mel.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.c_int]
        L.whisper_pcm_to_mel.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.c_int]
        L.whisper_encode.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
        L.whisper_decode.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int32), ctypes.c_int, ctypes.c_int, ctypes.c_int]
        L.whisper_get_logits.restype = ctypes.POINTER(ctypes.c_float)
        L.whisper_get_logits.argtypes = [ctypes.c_void_p]
        L.whisper_n_vocab.argtypes = [ctypes.c_void_p]
        L.whisper_free.argtypes = [ctypes.c_void_p]
        params = L.whisper_context_default_params()
        params.flash_attn = flash_attn
        params.use_gpu = False
        self.ctx = L.whisper_init_from_file_with_params(str(path).encode(), params)
        if not self.ctx:
            raise RuntimeError("whisper.cpp could not load " + str(path))
        self.n_vocab = L.whisper_n_vocab(self.ctx)

    def set_pcm(self, pcm, threads=4):
        a = np.ascontiguousarray(pcm, dtype=np.float32)
        assert self.L.whisper_pcm_to_mel(self.ctx, a.ctypes.data_as(ctypes.POINTER(ctypes.c_float)), a.size, threads) == 0

    def set_mel(self, mel):
        m = np.ascontiguousarray(mel, dtype=np.float32)
        self._mel = m
        assert self.L.whisper_set_mel(self.ctx, m.ctypes.data_as(ctypes.POINTER(ctypes.c_float)), m.shape[1], m.shape[0]) == 0

    def encode(self, threads=4):
        assert self.L.whisper_encode(self.ctx, 0, threads) == 0

    def decode(self, tokens, n_past, threads=4):
        arr = (ctypes.c_int32 * len(tokens))(*tokens)
        assert self.L.whisper_decode(self.ctx, arr, len(tokens), n_past, threads) == 0
        p = self.L.whisper_get_logits(self.ctx)
        n = len(tokens)
        return np.ctypeslib.as_array(p, shape=(n * self.n_vocab,))[(n - 1) * self.n_vocab:].copy()

    def close(self):
        self.L.whisper_free(self.ctx)
