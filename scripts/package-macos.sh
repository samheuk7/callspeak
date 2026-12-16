#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CallSpeak"
BUNDLE_ID="io.github.samheuk7.callspeak"
VERSION="${VERSION:-1.0.0}"
ARCH="${ARCH:-$(uname -m)}"
BLACKHOLE_PKG_URL="https://existential.audio/downloads/BlackHole2ch-0.7.1.pkg"

BUILD_APP="$ROOT_DIR/build/${APP_NAME}.app"
DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="$ROOT_DIR/build/dmg-stage"
PKG_ROOT="$ROOT_DIR/build/pkg-root"
PKG_SCRIPTS="$ROOT_DIR/build/pkg-scripts"
DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-macos-${ARCH}.dmg"
PKG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-macos-${ARCH}.pkg"
SUMS_PATH="$DIST_DIR/SHA256SUMS-macos-${ARCH}.txt"

echo "=========================================="
echo " CallSpeak macOS All-in-One Installer Packager"
echo " Version: ${VERSION} | Arch: ${ARCH}"
echo "=========================================="

# 1. Build & sign CallSpeak.app unless SKIP_BUILD=1 and bundle already exists
if [[ "${SKIP_BUILD:-0}" != "1" || ! -d "$BUILD_APP" ]]; then
    echo "[1/4] Building signed ${APP_NAME}.app..."
    ARCH="$ARCH" "$ROOT_DIR/scripts/build-app.sh"
else
    echo "[1/4] Using existing signed bundle: $BUILD_APP"
fi

if [[ ! -d "$BUILD_APP" ]]; then
    echo "ERROR: $BUILD_APP not found." >&2
    exit 1
fi

mkdir -p "$DIST_DIR"
rm -rf "$STAGE_DIR" "$PKG_ROOT" "$PKG_SCRIPTS" "$DMG_PATH" "$PKG_PATH"

# 2. Build double-click All-in-One .pkg installer (CallSpeak.app + automatic BlackHole 2ch installation)
echo "[2/4] Creating All-in-One PKG installer (CallSpeak + auto BlackHole 2ch)..."
mkdir -p "$PKG_ROOT/Applications" "$PKG_SCRIPTS"
cp -R "$BUILD_APP" "$PKG_ROOT/Applications/${APP_NAME}.app"

cat > "$PKG_SCRIPTS/postinstall" << EOF
#!/usr/bin/env bash
set -u

LOG_FILE="/tmp/callspeak-postinstall.log"
exec >> "\$LOG_FILE" 2>&1
echo "[\$(date)] CallSpeak postinstall started"

# Automatically install BlackHole 2ch virtual audio driver if not already installed
if [[ -d "/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver" ]]; then
    echo "BlackHole 2ch is already installed."
else
    echo "BlackHole 2ch not found. Installing automatically..."
    TMP_BH="/tmp/BlackHole2ch-install.pkg"
    if /usr/bin/curl -fsSL --connect-timeout 15 --max-time 90 "${BLACKHOLE_PKG_URL}" -o "\$TMP_BH"; then
        if /usr/sbin/installer -pkg "\$TMP_BH" -target /; then
            echo "BlackHole 2ch installed successfully."
            /usr/bin/killall -9 coreaudiod 2>/dev/null || true
        else
            echo "WARNING: BlackHole 2ch installer returned non-zero status."
        fi
        rm -f "\$TMP_BH"
    else
        echo "WARNING: Could not download BlackHole 2ch (offline?). Users can install it later via CallSpeak Guide."
    fi
fi

# Always succeed so CallSpeak.app installation completes cleanly even when offline
exit 0
EOF
chmod 0755 "$PKG_SCRIPTS/postinstall"

pkgbuild \
    --root "$PKG_ROOT" \
    --scripts "$PKG_SCRIPTS" \
    --identifier "${BUNDLE_ID}.pkg" \
    --version "$VERSION" \
    --install-location "/" \
    "$PKG_PATH"

rm -rf "$PKG_ROOT" "$PKG_SCRIPTS"

# 3. Build .dmg containing BOTH the All-in-One .pkg installer AND drag-to-Applications CallSpeak.app
echo "[3/4] Creating DMG disk image (includes All-in-One .pkg + CallSpeak.app)..."
mkdir -p "$STAGE_DIR"
cp "$PKG_PATH" "$STAGE_DIR/CallSpeak 통합 설치기 (BlackHole 자동 포함).pkg"
cp -R "$BUILD_APP" "$STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/설치 및 사용 안내 (README).txt" << 'EOF'
============================================================
CallSpeak macOS 올인원 설치 안내
============================================================

[추천: 한 번에 자동 설치 (CallSpeak + BlackHole 2ch 동시 설치)]
1. 'CallSpeak 통합 설치기 (BlackHole 자동 포함).pkg'를 더블클릭하세요.
2. 안내에 따라 설치하면 CallSpeak 앱과 통화용 가상 마이크(BlackHole 2ch)가
   한 번에 자동 설치됩니다.

[수동 설치 (BlackHole 2ch가 이미 설치된 경우)]
- CallSpeak.app 아이콘을 Applications 폴더로 드래그하세요.

[최초 1회 권한 세팅 (앱 실행 시 '설정' 탭)]
1. 음성 인식 권한 -> '권한 요청' 클릭 후 허용
2. 시스템 오디오 녹음 권한 -> '권한 요청' 클릭 후 시스템 설정에서 허용
3. 마이크 권한 -> '권한 요청' 클릭 후 허용 ('말해서 입력' 사용 시)
4. macOS 시스템 설정 -> 사운드 -> 입력을 'BlackHole 2ch'로 선택

GitHub : https://github.com/samheuk7/callspeak
Sponsor: https://github.com/sponsors/samheuk7
Coffee : https://buymeacoffee.com/sanbeom
============================================================
EOF

hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGE_DIR"

# 4. Generate SHA-256 checksums
echo "[4/4] Generating SHA-256 checksums..."
(
    cd "$DIST_DIR"
    shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$PKG_PATH")" > "$SUMS_PATH"
)

echo ""
echo "=========================================="
echo " SUCCESS: macOS All-in-One Packages Ready!"
echo "=========================================="
ls -lh "$DMG_PATH" "$PKG_PATH" "$SUMS_PATH"
cat "$SUMS_PATH"
