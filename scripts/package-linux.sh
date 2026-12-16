#!/usr/bin/env bash
set -euo pipefail

# CallSpeak Linux Installer Packager (.deb + Portable .tar.gz)
# Developer: 김태범 (TaeBeom Kim)

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CallSpeak"
PKG_NAME="callspeak"
VERSION="${VERSION:-1.0.0}"
ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
    x86_64)  DEB_ARCH="amd64"; FILE_ARCH="x64" ;;
    aarch64|arm64) DEB_ARCH="arm64"; FILE_ARCH="arm64" ;;
    *)       DEB_ARCH="$ARCH_RAW"; FILE_ARCH="$ARCH_RAW" ;;
esac

DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}"
DEB_STAGE="$ROOT_DIR/build/deb-stage"
DEB_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-linux-${FILE_ARCH}.deb"
TAR_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-linux-${FILE_ARCH}.tar.gz"
SUMS_PATH="$DIST_DIR/SHA256SUMS-linux.txt"

echo "=========================================="
echo " CallSpeak Linux Installer Packager"
echo " Version: ${VERSION} | Arch: ${FILE_ARCH} (${DEB_ARCH})"
echo "=========================================="

cd "$ROOT_DIR"

if [[ "${SKIP_BUILD:-0}" != "1" || ! -x "$APP_DIR/${APP_NAME}" ]]; then
    echo "[1/4] Building standalone Linux binary with PyInstaller..."
    python3 -m pip install --upgrade pip
    python3 -m pip install -r desktop/requirements.txt pyinstaller
    pyinstaller --noconfirm --clean --windowed --name CallSpeak --paths desktop desktop/callspeak/__main__.py
else
    echo "[1/4] Using existing build in $APP_DIR"
fi

if [[ ! -x "$APP_DIR/${APP_NAME}" ]]; then
    echo "ERROR: Built executable not found at $APP_DIR/${APP_NAME}" >&2
    exit 1
fi

mkdir -p "$DIST_DIR"
rm -rf "$DEB_STAGE" "$DEB_PATH" "$TAR_PATH"

cat > "$APP_DIR/README.txt" << EOF
============================================================
CallSpeak Linux 설치 및 사용 안내 (Version ${VERSION})
============================================================

1. 실행: ./CallSpeak (또는 .deb 설치 후 앱 메뉴에서 CallSpeak 실행)
2. 권장 시스템 패키지 (오프라인 TTS + 가상 마이크):
   - Ubuntu/Debian: sudo apt install espeak-ng libportaudio2 pulseaudio-utils
   - Fedora       : sudo dnf install espeak-ng portaudio pulseaudio-utils
   - Arch Linux   : sudo pacman -S espeak-ng portaudio libpulse
3. Linux에서는 실행 시 PipeWire/PulseAudio가 'CallSpeak Virtual Mic'을 자동 생성합니다.

GitHub : https://github.com/samheuk7/callspeak
Sponsor: https://github.com/sponsors/samheuk7
============================================================
EOF

echo "[2/4] Creating portable .tar.gz archive..."
tar -C "$DIST_DIR" -czf "$TAR_PATH" "$APP_NAME"

echo "[3/4] Creating Debian/Ubuntu .deb installer package..."
if command -v dpkg-deb >/dev/null 2>&1; then
    mkdir -p \
        "$DEB_STAGE/DEBIAN" \
        "$DEB_STAGE/opt/callspeak" \
        "$DEB_STAGE/usr/bin" \
        "$DEB_STAGE/usr/share/applications"

    cp -R "$APP_DIR/." "$DEB_STAGE/opt/callspeak/"

    cat > "$DEB_STAGE/usr/bin/callspeak" << 'EOF'
#!/usr/bin/env bash
exec /opt/callspeak/CallSpeak "$@"
EOF
    chmod 0755 "$DEB_STAGE/usr/bin/callspeak"

    cat > "$DEB_STAGE/usr/share/applications/callspeak.desktop" << 'EOF'
[Desktop Entry]
Type=Application
Name=CallSpeak
Comment=Accessibility TTS & Call Speech Support App
Exec=/usr/bin/callspeak
Terminal=false
Categories=AudioVideo;Utility;Accessibility;
StartupNotify=true
EOF

    cat > "$DEB_STAGE/DEBIAN/control" << EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: TaeBeom Kim <samheuk7@users.noreply.github.com>
Depends: libportaudio2, espeak-ng, pulseaudio-utils
Homepage: https://github.com/samheuk7/callspeak
Description: CallSpeak accessibility TTS & virtual call microphone app
 Offline Korean/English text-to-speech app for phone and video calls
 with built-in PipeWire/PulseAudio virtual microphone support.
EOF

    dpkg-deb --build --root-owner-group "$DEB_STAGE" "$DEB_PATH"
    rm -rf "$DEB_STAGE"
else
    echo "WARNING: dpkg-deb not found; skipping .deb package (portable .tar.gz created)."
fi

echo "[4/4] Generating SHA-256 checksums..."
(
    cd "$DIST_DIR"
    FILES=()
    [[ -f "$(basename "$DEB_PATH")" ]] && FILES+=("$(basename "$DEB_PATH")")
    [[ -f "$(basename "$TAR_PATH")" ]] && FILES+=("$(basename "$TAR_PATH")")
    sha256sum "${FILES[@]}" > "$SUMS_PATH"
)

echo ""
echo "=========================================="
echo " SUCCESS: Linux Packages Ready!"
echo "=========================================="
ls -lh "$TAR_PATH" ${DEB_PATH:+"$DEB_PATH"} "$SUMS_PATH" 2>/dev/null || ls -lh "$TAR_PATH" "$SUMS_PATH"
cat "$SUMS_PATH"
