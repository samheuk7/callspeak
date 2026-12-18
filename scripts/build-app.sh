#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CallSpeak"
ARCH="${ARCH:-$(uname -m)}"
BUNDLE_DIR="$ROOT_DIR/build/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"
if [[ "${SKIP_STT_MODELS:-0}" != "1" ]]; then
    echo "[0/5] Preparing offline live-caption models + whisper.cpp library..."
    ARCH="$ARCH" bash "$ROOT_DIR/scripts/fetch-stt-models.sh" --macos-libs
fi

echo "[1/5] Building ${APP_NAME} for ${ARCH} (Release)..."
TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swift build -c release --arch "$ARCH"

BIN_PATH="$(TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swift build -c release --arch "$ARCH" --show-bin-path)/MacTTSApp"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "ERROR: Built executable not found at $BIN_PATH" >&2
    exit 1
fi

echo "[2/5] Packaging ${APP_NAME}.app bundle..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/MacTTSApp"
chmod +x "$MACOS_DIR/MacTTSApp"

# Offline live captions (whisper.cpp + Whisper + Silero VAD); dlopen'd at runtime, optional.
WHISPER_LIB_DIR="$ROOT_DIR/Vendor/whisper.cpp/lib"
WHISPER_MODEL_FILES=()
if [[ -d "$ROOT_DIR/models/whisper" ]]; then
    while IFS= read -r f; do WHISPER_MODEL_FILES+=("$f"); done < <(find "$ROOT_DIR/models/whisper" -maxdepth 1 -name 'ggml-*.bin' | sort)
fi
if [[ -e "$WHISPER_LIB_DIR/libwhisper.dylib" && -f "$ROOT_DIR/models/ggml-silero-v6.2.0.bin" && ${#WHISPER_MODEL_FILES[@]} -gt 0 ]]; then
    mkdir -p "$CONTENTS_DIR/Frameworks" "$RESOURCES_DIR/models/whisper"
    cp -a "$WHISPER_LIB_DIR"/*.dylib "$CONTENTS_DIR/Frameworks/"
    cp "$ROOT_DIR/models/ggml-silero-v6.2.0.bin" "$RESOURCES_DIR/models/"
    cp "${WHISPER_MODEL_FILES[@]}" "$RESOURCES_DIR/models/whisper/"
    echo "Bundled offline caption engine (whisper.cpp) and models."
else
    echo "WARNING: whisper.cpp library/models not found; offline captions will fall back to Apple Speech." >&2
fi
if [[ -f "$ROOT_DIR/THIRD_PARTY_NOTICES.md" ]]; then
    cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$RESOURCES_DIR/"
fi

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
else
    echo "WARNING: Resources/AppIcon.icns not found!" >&2
fi

echo "[3/5] Writing Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ko</string>
    <key>CFBundleDisplayName</key>
    <string>CallSpeak</string>
    <key>CFBundleExecutable</key>
    <string>MacTTSApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.samheuk7.callspeak</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CallSpeak</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 김태범 (TaeBeom Kim). MIT License.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>맥북 마이크로 말해서 실시간 텍스트를 입력(음성 받아쓰기)하거나 마이크 + TTS 혼합 모드에서 음성을 전달하기 위해 마이크 접근 권한이 필요합니다.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>전화 통화 중 상대방의 음성을 캡처하여 실시간 자막으로 변환하기 위해 시스템 오디오 녹음 권한이 필요합니다.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>통화 상대방의 음성을 실시간 텍스트 자막으로 인식하여 화면에 표시하기 위해 음성 인식 권한이 필요합니다.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "[4/5] Applying stable code signature (preserves macOS permissions permanently)..."
# Pick a persistent code signing identity so macOS TCC (Speech / System Audio / Mic)
# binds permissions to the certificate rather than a per-build ad-hoc CDHash.
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    for CANDIDATE in "Developer ID Application:" "Apple Development:" "CallSpeak Local Code Signing"; do
        MATCH="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' -v pat="$CANDIDATE" '$2 ~ pat { print $2; exit }')"
        if [[ -n "$MATCH" ]]; then
            SIGN_IDENTITY="$MATCH"
            break
        fi
    done
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "Signing with persistent certificate: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$BUNDLE_DIR"
else
    echo "WARNING: No persistent signing certificate found in Keychain; falling back to ad-hoc signature (-)."
    echo "         Tip: Install an Apple Development certificate so macOS preserves permissions across rebuilds."
    codesign --force --deep --sign - "$BUNDLE_DIR"
fi

echo "[5/5] Verifying ${ARCH} binary and bundle signature..."
file "$MACOS_DIR/MacTTSApp"
lipo -info "$MACOS_DIR/MacTTSApp"
codesign --verify --verbose=2 "$BUNDLE_DIR"
codesign -dv -r- "$BUNDLE_DIR" 2>&1 | grep -E "Authority=|designated =>" || true

echo "SUCCESS: Built $BUNDLE_DIR"
