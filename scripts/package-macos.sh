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
DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-macos-${ARCH}.dmg"
PKG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-macos-${ARCH}.pkg"
SUMS_PATH="$DIST_DIR/SHA256SUMS-macos-${ARCH}.txt"

echo "=========================================="
echo " CallSpeak macOS Installer Packager"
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
rm -rf "$STAGE_DIR" "$DMG_PATH" "$PKG_PATH"

# 2. Build drag-to-Applications .dmg
echo "[2/4] Creating drag-and-drop DMG installer..."
mkdir -p "$STAGE_DIR"
cp -R "$BUILD_APP" "$STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/설치 및 사용 안내 (README).txt" << 'EOF'
============================================================
CallSpeak macOS 설치 및 초기 설정 안내
============================================================

[설치 방법]
1. CallSpeak.app 아이콘을 옆의 Applications 폴더로 드래그하세요.
2. 응용 프로그램(Applications)에서 CallSpeak을 실행하세요.

[최초 1회 권한 세팅 (앱 내 '설정' 탭)]
1. 음성 인식 권한 -> '권한 요청' 클릭 후 허용
2. 시스템 오디오 녹음 권한 -> '권한 요청' 클릭 후 시스템 설정에서 허용
3. 마이크 권한 -> '권한 요청' 클릭 후 허용 ('말해서 입력' 사용 시)
4. 통화 가상 마이크(BlackHole 2ch):
   터미널에서 `brew install --cask blackhole-2ch` 또는
   https://existential.audio/blackhole/ 에서 설치 후
   macOS 시스템 설정 -> 사운드 -> 입력을 'BlackHole 2ch'로 선택하세요.

[GitHub / 후원]
- 프로젝트: https://github.com/samheuk7/callspeak
- 후원하기: https://github.com/sponsors/samheuk7
============================================================
EOF

hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGE_DIR"

# 3. Build double-click .pkg installer (installs directly to /Applications/CallSpeak.app)
echo "[3/4] Creating double-click PKG installer..."
PKG_ROOT="$ROOT_DIR/build/pkg-root"
rm -rf "$PKG_ROOT"
mkdir -p "$PKG_ROOT/Applications"
cp -R "$BUILD_APP" "$PKG_ROOT/Applications/${APP_NAME}.app"

pkgbuild \
    --root "$PKG_ROOT" \
    --identifier "${BUNDLE_ID}.pkg" \
    --version "$VERSION" \
    --install-location "/" \
    "$PKG_PATH"

rm -rf "$PKG_ROOT"

# 4. Generate SHA-256 checksums
echo "[4/4] Generating SHA-256 checksums..."
(
    cd "$DIST_DIR"
    shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$PKG_PATH")" > "$SUMS_PATH"
)

echo ""
echo "=========================================="
echo " SUCCESS: macOS Installer Packages Ready!"
echo "=========================================="
ls -lh "$DMG_PATH" "$PKG_PATH" "$SUMS_PATH"
cat "$SUMS_PATH"
