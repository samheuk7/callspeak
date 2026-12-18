#!/usr/bin/env bash
# Downloads the offline live-caption models (and, on macOS, builds the whisper.cpp library)
# into the repo so the packagers can bundle them. Files are too large for git.
#
#   models/silero_vad.onnx                 Silero VAD (speech segmentation, desktop app)
#   models/whisper/ggml-small.bin          Whisper small (OpenAI), ggml format, ko/en ASR
#   models/ggml-silero-v6.2.0.bin          Silero VAD in ggml format (only with --macos-libs)
#   Vendor/whisper.cpp/lib/*.dylib         whisper.cpp shared libraries (only with --macos-libs)
#
# Usage: scripts/fetch-stt-models.sh [--macos-libs]
#
# CALLSPEAK_WHISPER_MODEL picks another Whisper model: small (default), base, or
# large-v3-turbo-q5_0 (more accurate, about twice as slow on an Intel CPU).
# --macos-libs builds whisper.cpp from source and needs git, cmake and Xcode command line tools.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODELS_DIR="$ROOT_DIR/models"
VENDOR_DIR="$ROOT_DIR/Vendor/whisper.cpp"
CACHE_DIR="${CALLSPEAK_DOWNLOAD_CACHE:-$ROOT_DIR/build/downloads}"

# Silero VAD v6.2.3 (MIT), straight from the Silero project.
VAD_URL="https://raw.githubusercontent.com/snakers4/silero-vad/v6.2.3/src/silero_vad/data/silero_vad.onnx"
VAD_SHA256="1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3"

# Whisper models (MIT, OpenAI) converted to ggml by the whisper.cpp project.
# The SHA-1 values are the ones published in whisper.cpp's models/README.md.
WHISPER_BASE_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main"
WHISPER_MODEL="${CALLSPEAK_WHISPER_MODEL:-small}"
case "$WHISPER_MODEL" in
    small)               WHISPER_SHA1="55356645c2b361a969dfd0ef2c5a50d530afd8d5" ;;
    base)                WHISPER_SHA1="465707469ff3a37a2b9b8d8f89f2f99de7299dac" ;;
    large-v3-turbo-q5_0) WHISPER_SHA1="e050f7970618a659205450ad97eb95a18d69c9ee" ;;
    *) echo "Unknown CALLSPEAK_WHISPER_MODEL: $WHISPER_MODEL (use small, base or large-v3-turbo-q5_0)" >&2; exit 2 ;;
esac
WHISPER_FILE="ggml-${WHISPER_MODEL}.bin"

# whisper.cpp (MIT, ggml-org), pinned to a release tag and its commit.
WHISPER_CPP_TAG="v1.9.6"
WHISPER_CPP_COMMIT="96ec4d9823e9d0211944172da35f9f29134af990"
WHISPER_CPP_REPO="https://github.com/ggml-org/whisper.cpp.git"
GGML_VAD_SRC="models/for-tests-silero-v6.2.0-ggml.bin"
GGML_VAD_SHA256="2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987"
GGML_VAD_NAME="ggml-silero-v6.2.0.bin"

WITH_MAC_LIBS=0
for arg in "$@"; do
    case "$arg" in
        --macos-libs) WITH_MAC_LIBS=1 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

hash_of() { # algo(1|256) file
    if [[ "$1" == "1" ]] && command -v sha1sum >/dev/null 2>&1; then sha1sum "$2" | awk '{print $1}'
    elif [[ "$1" == "256" ]] && command -v sha256sum >/dev/null 2>&1; then sha256sum "$2" | awk '{print $1}'
    else shasum -a "$1" "$2" | awk '{print $1}'; fi
}

fetch() { # url algo hash dest
    local url="$1" algo="$2" sum="$3" dest="$4"
    if [[ -f "$dest" && "$(hash_of "$algo" "$dest")" == "$sum" ]]; then
        echo "  cached: $(basename "$dest")"
        return
    fi
    echo "  downloading: $url"
    curl -fL --retry 3 --retry-delay 2 -o "$dest.part" "$url"
    local got; got="$(hash_of "$algo" "$dest.part")"
    if [[ "$got" != "$sum" ]]; then
        echo "ERROR: checksum mismatch for $(basename "$dest") (got $got)" >&2
        rm -f "$dest.part"
        exit 1
    fi
    mv "$dest.part" "$dest"
}

mkdir -p "$CACHE_DIR" "$MODELS_DIR/whisper"

echo "[stt] Silero VAD"
fetch "$VAD_URL" 256 "$VAD_SHA256" "$CACHE_DIR/silero_vad.onnx"
cp "$CACHE_DIR/silero_vad.onnx" "$MODELS_DIR/silero_vad.onnx"

echo "[stt] Whisper ${WHISPER_MODEL}"
if [[ -f "$MODELS_DIR/whisper/$WHISPER_FILE" && -f "$MODELS_DIR/whisper/.sha1-$WHISPER_SHA1" ]]; then
    echo "  already prepared"
else
    fetch "$WHISPER_BASE_URL/$WHISPER_FILE" 1 "$WHISPER_SHA1" "$CACHE_DIR/$WHISPER_FILE"
    cp "$CACHE_DIR/$WHISPER_FILE" "$MODELS_DIR/whisper/$WHISPER_FILE"
    touch "$MODELS_DIR/whisper/.sha1-$WHISPER_SHA1"
fi

if [[ "$WITH_MAC_LIBS" == "1" ]]; then
    ARCH="${ARCH:-$(uname -m)}"
    if ! command -v cmake >/dev/null 2>&1; then
        echo "ERROR: cmake is needed to build whisper.cpp (install it with: brew install cmake)" >&2
        exit 1
    fi
    SRC_DIR="$CACHE_DIR/whisper.cpp-$WHISPER_CPP_TAG"
    if [[ ! -d "$SRC_DIR/.git" ]]; then
        echo "[stt] whisper.cpp $WHISPER_CPP_TAG source"
        rm -rf "$SRC_DIR"
        git clone --quiet --depth 1 --branch "$WHISPER_CPP_TAG" "$WHISPER_CPP_REPO" "$SRC_DIR"
    fi
    GOT_COMMIT="$(git -C "$SRC_DIR" rev-parse HEAD)"
    if [[ "$GOT_COMMIT" != "$WHISPER_CPP_COMMIT" ]]; then
        echo "ERROR: whisper.cpp $WHISPER_CPP_TAG is at $GOT_COMMIT, expected $WHISPER_CPP_COMMIT" >&2
        exit 1
    fi

    echo "[stt] Building whisper.cpp $WHISPER_CPP_TAG ($ARCH, CPU only)"
    if [[ "$ARCH" == "x86_64" ]]; then
        SIMD_FLAGS=(-DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON)
    else
        SIMD_FLAGS=()
    fi
    BUILD_DIR="$CACHE_DIR/whisper.cpp-build-$ARCH"
    INSTALL_DIR="$CACHE_DIR/whisper.cpp-install-$ARCH"
    rm -rf "$BUILD_DIR" "$INSTALL_DIR"
    cmake -S "$SRC_DIR" -B "$BUILD_DIR" \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=ON \
        -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
        -DCMAKE_INSTALL_PREFIX="$INSTALL_DIR" \
        -DCMAKE_INSTALL_RPATH="@loader_path" \
        -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
        -DWHISPER_BUILD_TESTS=OFF \
        -DWHISPER_BUILD_EXAMPLES=OFF \
        -DWHISPER_BUILD_SERVER=OFF \
        -DGGML_METAL=OFF \
        -DGGML_BLAS=OFF \
        -DGGML_OPENMP=OFF \
        -DGGML_NATIVE=OFF \
        "${SIMD_FLAGS[@]+"${SIMD_FLAGS[@]}"}" >/dev/null
    cmake --build "$BUILD_DIR" --config Release -j "$(sysctl -n hw.ncpu 2>/dev/null || echo 4)" >/dev/null
    cmake --install "$BUILD_DIR" --config Release >/dev/null

    rm -rf "$VENDOR_DIR/lib"
    mkdir -p "$VENDOR_DIR/lib"
    cp -a "$INSTALL_DIR"/lib/*.dylib "$VENDOR_DIR/lib/"
    cp "$SRC_DIR/LICENSE" "$VENDOR_DIR/LICENSE"
    if [[ ! -e "$VENDOR_DIR/lib/libwhisper.dylib" ]]; then
        echo "ERROR: libwhisper.dylib was not built" >&2
        exit 1
    fi

    echo "[stt] Silero VAD (ggml)"
    GOT_VAD="$(hash_of 256 "$SRC_DIR/$GGML_VAD_SRC")"
    if [[ "$GOT_VAD" != "$GGML_VAD_SHA256" ]]; then
        echo "ERROR: checksum mismatch for $GGML_VAD_SRC (got $GOT_VAD)" >&2
        exit 1
    fi
    cp "$SRC_DIR/$GGML_VAD_SRC" "$MODELS_DIR/$GGML_VAD_NAME"
fi

echo "[stt] Ready: $MODELS_DIR"
