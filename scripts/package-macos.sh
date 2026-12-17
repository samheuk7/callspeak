#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CallSpeak"
BUNDLE_ID="io.github.samheuk7.callspeak"
VERSION="${VERSION:-1.0.0}"
ARCH="${ARCH:-$(uname -m)}"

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

# 2. Build double-click .pkg installer (CallSpeak.app; BlackHole 2ch is installed separately)
echo "[2/4] Creating PKG installer (CallSpeak.app)..."
mkdir -p "$PKG_ROOT/Applications" "$PKG_SCRIPTS"
cp -R "$BUILD_APP" "$PKG_ROOT/Applications/${APP_NAME}.app"

cat > "$PKG_SCRIPTS/postinstall" << EOF
#!/usr/bin/env bash
set -u

LOG_FILE="/tmp/callspeak-postinstall.log"
exec >> "\$LOG_FILE" 2>&1
echo "[\$(date)] CallSpeak postinstall started"

# BlackHole 2ch is not downloaded or run automatically (no unverified downloads as root).
# The DMG README and the app's setup guide point users to the official installer.
if [[ -d "/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver" ]]; then
    echo "BlackHole 2ch is already installed."
else
    echo "BlackHole 2ch not found. Install it from https://existential.audio/blackhole/ or with: brew install blackhole-2ch"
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
cp "$PKG_PATH" "$STAGE_DIR/CallSpeak 설치기.pkg"
cp -R "$BUILD_APP" "$STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/설치 및 사용 안내 (README).txt" << 'EOF'
============================================================
CallSpeak macOS 올인원 설치 안내
============================================================

[1. CallSpeak 설치]
- 'CallSpeak 설치기.pkg'를 더블클릭하거나,
  CallSpeak.app 아이콘을 Applications 폴더로 드래그하세요.
- 이 앱은 Apple 공증(notarization)을 받지 않았습니다. 처음 열 때 막히면
  Finder에서 앱(또는 .pkg)을 Control-클릭 -> '열기'를 누르거나,
  시스템 설정 -> 개인정보 보호 및 보안 -> '그래도 열기'를 누르세요.

[2. 통화용 가상 마이크(BlackHole 2ch) 설치 - 별도 설치]
- 공식 사이트: https://existential.audio/blackhole/
- 또는 Homebrew: brew install blackhole-2ch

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
