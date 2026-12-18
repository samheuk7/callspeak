"""Whisper encoder-decoder forward pass in NumPy (float32, BLAS matrix products).

Encoder: 2 x Conv1d(k=3, GELU; the second with stride 2) -> + sinusoid-shaped positional
embedding -> N pre-norm transformer blocks -> LayerNorm. Decoder: token + positional
embedding -> N blocks of causal self-attention, cross-attention to the encoder output and MLP
-> LayerNorm -> logits against the token embedding matrix.

Differences from whisper.cpp that make it lighter for live captions:
- The encoder runs on exactly the frames it is given. whisper.cpp pads every final decode to
  30 s (1500 encoder positions) unless audio_ctx is set; here the caller decides.
- Cross-attention keys/values are computed once per utterance and shared by all decoders.
- The self-attention cache grows with the text instead of being allocated for 448 tokens.
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .ggml_file import GgmlWhisperFile, WhisperHParams

LN_EPS = 1e-5
_GELU_A = np.float32(0.044715)
_SQRT_2_OVER_PI = np.float32(0.7978845608028654)


def gelu(x: np.ndarray) -> np.ndarray:
    """tanh approximation, as used by ggml_gelu."""
    return 0.5 * x * (1.0 + np.tanh(_SQRT_2_OVER_PI * x * (1.0 + _GELU_A * x * x)))


def layer_norm(x: np.ndarray, w: np.ndarray, b: np.ndarray) -> np.ndarray:
    mean = x.mean(axis=-1, keepdims=True)
    xc = x - mean
    var = (xc * xc).mean(axis=-1, keepdims=True)
    return xc / np.sqrt(var + LN_EPS) * w + b


def softmax_inplace(x: np.ndarray) -> np.ndarray:
    x -= x.max(axis=-1, keepdims=True)
    np.exp(x, out=x)
    x /= x.sum(axis=-1, keepdims=True)
    return x


@dataclass
class _Linear:
    w: np.ndarray  # (out, in)
    b: np.ndarray | None

    def __call__(self, x: np.ndarray) -> np.ndarray:
        y = x @ self.w.T
        if self.b is not None:
            y += self.b
        return y


class _Attention:
    def __init__(self, t: dict[str, np.ndarray], prefix: str, n_head: int) -> None:
        self.q = _Linear(t[f"{prefix}.query.weight"], t[f"{prefix}.query.bias"])
        self.k = _Linear(t[f"{prefix}.key.weight"], None)
        self.v = _Linear(t[f"{prefix}.value.weight"], t[f"{prefix}.value.bias"])
        self.out = _Linear(t[f"{prefix}.out.weight"], t[f"{prefix}.out.bias"])
        self.n_head = n_head

    def split(self, x: np.ndarray) -> np.ndarray:
        """(..., T, C) -> (..., H, T, D)"""
        *lead, t, c = x.shape
        return np.swapaxes(x.reshape(*lead, t, self.n_head, c // self.n_head), -2, -3)

    def attend(self, q: np.ndarray, k: np.ndarray, v: np.ndarray, causal_offset: int | None = None) -> np.ndarray:
        """q (..., H, Tq, D), k/v (..., H, Tk, D) -> (..., Tq, C)"""
        d = q.shape[-1]
        scores = (q * np.float32(1.0 / np.sqrt(d))) @ np.swapaxes(k, -1, -2)
        if causal_offset is not None and q.shape[-2] > 1:
            tq, tk = scores.shape[-2], scores.shape[-1]
            mask = np.arange(tk)[None, :] > (np.arange(tq)[:, None] + causal_offset)
            scores[..., mask] = -np.inf
        out = softmax_inplace(scores) @ v
        out = np.swapaxes(out, -2, -3)
        return out.reshape(*out.shape[:-2], -1)


class _EncoderBlock:
    def __init__(self, t: dict[str, np.ndarray], p: str, n_head: int) -> None:
        self.attn = _Attention(t, f"{p}.attn", n_head)
        self.attn_ln = (t[f"{p}.attn_ln.weight"], t[f"{p}.attn_ln.bias"])
        self.mlp_ln = (t[f"{p}.mlp_ln.weight"], t[f"{p}.mlp_ln.bias"])
        self.fc1 = _Linear(t[f"{p}.mlp.0.weight"], t[f"{p}.mlp.0.bias"])
        self.fc2 = _Linear(t[f"{p}.mlp.2.weight"], t[f"{p}.mlp.2.bias"])

    def __call__(self, x: np.ndarray) -> np.ndarray:
        h = layer_norm(x, *self.attn_ln)
        a = self.attn
        x = x + a.out(a.attend(a.split(a.q(h)), a.split(a.k(h)), a.split(a.v(h))))
        h = layer_norm(x, *self.mlp_ln)
        return x + self.fc2(gelu(self.fc1(h)))


class _DecoderBlock:
    def __init__(self, t: dict[str, np.ndarray], p: str, n_head: int) -> None:
        self.attn = _Attention(t, f"{p}.attn", n_head)
        self.cross = _Attention(t, f"{p}.cross_attn", n_head)
        self.attn_ln = (t[f"{p}.attn_ln.weight"], t[f"{p}.attn_ln.bias"])
        self.cross_ln = (t[f"{p}.cross_attn_ln.weight"], t[f"{p}.cross_attn_ln.bias"])
        self.mlp_ln = (t[f"{p}.mlp_ln.weight"], t[f"{p}.mlp_ln.bias"])
        self.fc1 = _Linear(t[f"{p}.mlp.0.weight"], t[f"{p}.mlp.0.bias"])
        self.fc2 = _Linear(t[f"{p}.mlp.2.weight"], t[f"{p}.mlp.2.bias"])


@dataclass
class CrossCache:
    """Per-layer cross-attention keys/values, (H, T_audio, D) each."""
    k: list[np.ndarray]
    v: list[np.ndarray]


class DecoderState:
    """Self-attention cache for a batch of B sequences that share one audio window."""

    def __init__(self, cross: CrossCache, batch: int, n_layer: int) -> None:
        self.cross = cross
        self.batch = batch
        self.k: list[np.ndarray | None] = [None] * n_layer  # (B, H, T, D)
        self.v: list[np.ndarray | None] = [None] * n_layer
        self.n_past = 0

    def select(self, rows: np.ndarray) -> None:
        """Keeps/reorders batch rows (e.g. after picking the best candidate)."""
        self.k = [None if k is None else k[rows] for k in self.k]
        self.v = [None if v is None else v[rows] for v in self.v]
        self.batch = len(rows)


class WhisperModel:
    def __init__(self, f: GgmlWhisperFile) -> None:
        hp = f.hparams
        t = f.tensors
        self.hparams: WhisperHParams = hp
        self.mel_filters = f.mel_filters
        self.conv1_w = t["encoder.conv1.weight"].reshape(hp.n_audio_state, -1)  # (C, n_mels*3)
        self.conv1_b = t["encoder.conv1.bias"]
        self.conv2_w = t["encoder.conv2.weight"].reshape(hp.n_audio_state, -1)  # (C, C*3)
        self.conv2_b = t["encoder.conv2.bias"]
        self.enc_pos = t["encoder.positional_embedding"]
        self.enc_blocks = [_EncoderBlock(t, f"encoder.blocks.{i}", hp.n_audio_head) for i in range(hp.n_audio_layer)]
        self.enc_ln = (t["encoder.ln_post.weight"], t["encoder.ln_post.bias"])
        self.tok_emb = t["decoder.token_embedding.weight"]  # (n_vocab, C)
        self.dec_pos = t["decoder.positional_embedding"]
        self.dec_blocks = [_DecoderBlock(t, f"decoder.blocks.{i}", hp.n_text_head) for i in range(hp.n_text_layer)]
        self.dec_ln = (t["decoder.ln.weight"], t["decoder.ln.bias"])

    # ------------------------------------------------------------ encoder

    @staticmethod
    def _conv3(x: np.ndarray, w: np.ndarray, b: np.ndarray, stride: int) -> np.ndarray:
        """Conv1d, kernel 3, padding 1. x (C_in, T) -> (T_out, C_out)."""
        c_in, t = x.shape
        xp = np.zeros((c_in, t + 2), dtype=np.float32)
        xp[:, 1:-1] = x
        t_out = (t - 1) // stride + 1
        cols = np.lib.stride_tricks.sliding_window_view(xp, 3, axis=1)[:, ::stride][:, :t_out]  # (C_in, T_out, 3)
        cols = np.ascontiguousarray(np.transpose(cols, (1, 0, 2))).reshape(t_out, c_in * 3)
        return gelu(cols @ w.T + b)

    def encode(self, mel: np.ndarray) -> np.ndarray:
        """mel (n_mels, 2*n_ctx) -> (n_ctx, C). n_ctx may be anything up to n_audio_ctx."""
        n_ctx = mel.shape[1] // 2
        if not 1 <= n_ctx <= self.hparams.n_audio_ctx:
            raise ValueError("audio window must be 2..3000 mel frames")
        x = self._conv3(np.asarray(mel[:, : 2 * n_ctx], dtype=np.float32), self.conv1_w, self.conv1_b, 1)
        x = self._conv3(np.ascontiguousarray(x.T), self.conv2_w, self.conv2_b, 2)
        x = x + self.enc_pos[:n_ctx]
        for block in self.enc_blocks:
            x = block(x)
        return layer_norm(x, *self.enc_ln).astype(np.float32)

    def cross_cache(self, audio: np.ndarray) -> CrossCache:
        ks, vs = [], []
        for block in self.dec_blocks:
            c = block.cross
            ks.append(np.ascontiguousarray(c.split(c.k(audio))))
            vs.append(np.ascontiguousarray(c.split(c.v(audio))))
        return CrossCache(ks, vs)

    # ------------------------------------------------------------ decoder

    def new_state(self, cross: CrossCache, batch: int = 1) -> DecoderState:
        return DecoderState(cross, batch, len(self.dec_blocks))

    def decode(self, tokens: np.ndarray, state: DecoderState) -> np.ndarray:
        """tokens (B, n) appended after state.n_past -> logits of the last position (B, n_vocab)."""
        tokens = np.asarray(tokens, dtype=np.int64)
        n = tokens.shape[1]
        pos = state.n_past
        if pos + n > self.hparams.n_text_ctx:
            raise ValueError("text context is full")
        x = self.tok_emb[tokens] + self.dec_pos[pos:pos + n]  # (B, n, C)
        for i, block in enumerate(self.dec_blocks):
            a = block.attn
            h = layer_norm(x, *block.attn_ln)
            k_new, v_new = a.split(a.k(h)), a.split(a.v(h))  # (B, H, n, D)
            k = k_new if state.k[i] is None else np.concatenate([state.k[i], k_new], axis=2)
            v = v_new if state.v[i] is None else np.concatenate([state.v[i], v_new], axis=2)
            state.k[i], state.v[i] = k, v
            x = x + a.out(a.attend(a.split(a.q(h)), k, v, causal_offset=pos))

            c = block.cross
            h = layer_norm(x, *block.cross_ln)
            x = x + c.out(c.attend(c.split(c.q(h)), state.cross.k[i], state.cross.v[i]))

            h = layer_norm(x, *block.mlp_ln)
            x = x + block.fc2(gelu(block.fc1(h)))
        state.n_past = pos + n
        last = layer_norm(x[:, -1, :], *self.dec_ln)
        return (last @ self.tok_emb.T).astype(np.float32)
