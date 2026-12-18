#!/usr/bin/env bash
# Downloads the offline live-caption models (and, on macOS, the sherpa-onnx C library)
# into the repo so the packagers can bundle them. Files are too large for git.
#
#   models/silero_vad.onnx                 Silero VAD (speech segmentation)
#   models/sensevoice/model.int8.onnx      SenseVoice small int8 (ko/en/zh/ja/yue ASR)
#   models/sensevoice/tokens.txt
#   models/sensevoice/LICENSE
#   Vendor/sherpa-onnx/lib/*.dylib         (only with --macos-libs)
#
# Usage: scripts/fetch-stt-models.sh [--macos-libs]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODELS_DIR="$ROOT_DIR/models"
VENDOR_DIR="$ROOT_DIR/Vendor/sherpa-onnx"
CACHE_DIR="${CALLSPEAK_DOWNLOAD_CACHE:-$ROOT_DIR/build/downloads}"

SHERPA_VERSION="2.0.4"
SV_NAME="sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17"
SV_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/${SV_NAME}.tar.bz2"
SV_SHA256="7d1efa2138a65b0b488df37f8b89e3d91a60676e416f515b952358d83dfd347e"
VAD_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"
VAD_SHA256="9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6"
MAC_X64_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/v${SHERPA_VERSION}/sherpa-onnx-v${SHERPA_VERSION}-osx-x64-shared.tar.bz2"
MAC_X64_SHA256="c4b5c47486516affccd26200e14dd0c4553fee1e8239bce901dac4e9948d7bf5"
MAC_UNI_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/v${SHERPA_VERSION}/sherpa-onnx-v${SHERPA_VERSION}-osx-universal2-shared.tar.bz2"
MAC_UNI_SHA256="b1bc569a86bedb086561a3545eade4516387938b76c5ad28bbff092e61812e2a"

WITH_MAC_LIBS=0
for arg in "$@"; do
    case "$arg" in
        --macos-libs) WITH_MAC_LIBS=1 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
    else shasum -a 256 "$1" | awk '{print $1}'; fi
}

fetch() { # url sha256 dest
    local url="$1" sha="$2" dest="$3"
    if [[ -f "$dest" && "$(sha256_of "$dest")" == "$sha" ]]; then
        echo "  cached: $(basename "$dest")"
        return
    fi
    echo "  downloading: $url"
    curl -fL --retry 3 --retry-delay 2 -o "$dest.part" "$url"
    local got; got="$(sha256_of "$dest.part")"
    if [[ "$got" != "$sha" ]]; then
        echo "ERROR: checksum mismatch for $(basename "$dest") (got $got)" >&2
        rm -f "$dest.part"
        exit 1
    fi
    mv "$dest.part" "$dest"
}

mkdir -p "$CACHE_DIR" "$MODELS_DIR/sensevoice"

echo "[stt] Silero VAD"
fetch "$VAD_URL" "$VAD_SHA256" "$CACHE_DIR/silero_vad.onnx"
cp "$CACHE_DIR/silero_vad.onnx" "$MODELS_DIR/silero_vad.onnx"

echo "[stt] SenseVoice (int8)"
if [[ ! -f "$MODELS_DIR/sensevoice/model.int8.onnx" || ! -f "$MODELS_DIR/sensevoice/.sha-$SV_SHA256" ]]; then
    fetch "$SV_URL" "$SV_SHA256" "$CACHE_DIR/$SV_NAME.tar.bz2"
    rm -rf "$CACHE_DIR/$SV_NAME"
    tar -xjf "$CACHE_DIR/$SV_NAME.tar.bz2" -C "$CACHE_DIR"
    rm -rf "$MODELS_DIR/sensevoice"
    mkdir -p "$MODELS_DIR/sensevoice"
    cp "$CACHE_DIR/$SV_NAME/model.int8.onnx" "$CACHE_DIR/$SV_NAME/tokens.txt" "$CACHE_DIR/$SV_NAME/LICENSE" "$MODELS_DIR/sensevoice/"
    touch "$MODELS_DIR/sensevoice/.sha-$SV_SHA256"
    rm -rf "$CACHE_DIR/$SV_NAME"
else
    echo "  already prepared"
fi

if [[ "$WITH_MAC_LIBS" == "1" ]]; then
    ARCH="${ARCH:-$(uname -m)}"
    if [[ "$ARCH" == "x86_64" ]]; then
        LIB_URL="$MAC_X64_URL"; LIB_SHA="$MAC_X64_SHA256"; LIB_NAME="osx-x64-shared"
    else
        LIB_URL="$MAC_UNI_URL"; LIB_SHA="$MAC_UNI_SHA256"; LIB_NAME="osx-universal2-shared"
    fi
    echo "[stt] sherpa-onnx v${SHERPA_VERSION} C library (${LIB_NAME})"
    TARBALL="$CACHE_DIR/sherpa-onnx-v${SHERPA_VERSION}-${LIB_NAME}.tar.bz2"
    fetch "$LIB_URL" "$LIB_SHA" "$TARBALL"
    rm -rf "$VENDOR_DIR/lib"
    mkdir -p "$VENDOR_DIR/lib"
    tar -xjf "$TARBALL" -C "$CACHE_DIR"
    cp "$CACHE_DIR/sherpa-onnx-v${SHERPA_VERSION}-${LIB_NAME}/lib/libsherpa-onnx-c-api.dylib" \
       "$CACHE_DIR/sherpa-onnx-v${SHERPA_VERSION}-${LIB_NAME}/lib/libonnxruntime.dylib" \
       "$VENDOR_DIR/lib/"
    rm -rf "$CACHE_DIR/sherpa-onnx-v${SHERPA_VERSION}-${LIB_NAME}"
fi

echo "[stt] Ready: $MODELS_DIR"
