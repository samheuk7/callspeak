#!/usr/bin/env bash
set -euo pipefail

# CallSpeak One-Step macOS Installer
# Installs CallSpeak.app to /Applications and optionally installs/activates BlackHole 2ch
# so voice routing to phone/video calls works right away.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CallSpeak"
INSTALL_PATH="/Applications/${APP_NAME}.app"
BLACKHOLE_DRIVER="/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver"
SKIP_BLACKHOLE="${SKIP_BLACKHOLE:-0}"

echo "=================================================="
echo "  CallSpeak macOS 통합 설치기 (개발자: 김태범)"
echo "=================================================="
echo ""

echo "[1/4] ${APP_NAME}.app 빌드 중..."
"$ROOT_DIR/scripts/build-app.sh"

echo ""
echo "[2/4] ${INSTALL_PATH} 설치 중..."
pkill -x MacTTSApp >/dev/null 2>&1 || true
rm -rf "$INSTALL_PATH"
ditto "$ROOT_DIR/build/${APP_NAME}.app" "$INSTALL_PATH"
codesign --verify --verbose=1 "$INSTALL_PATH"

echo ""
echo "[3/4] 가상 오디오 드라이버(BlackHole 2ch) 확인 중..."
if [[ "$SKIP_BLACKHOLE" == "1" ]]; then
    echo "SKIP_BLACKHOLE=1 설정으로 BlackHole 2ch 설치를 건너뜁니다."
elif [[ -d "$BLACKHOLE_DRIVER" ]]; then
    echo "BlackHole 2ch 드라이버가 이미 설치되어 있습니다."
else
    if command -v brew >/dev/null 2>&1; then
        echo "Homebrew로 BlackHole 2ch를 설치합니다 (관리자 암호가 필요할 수 있습니다)..."
        brew install blackhole-2ch
        echo "Core Audio 서비스(coreaudiod)를 재시작하여 BlackHole 2ch를 활성화합니다..."
        sudo killall -9 coreaudiod || true
        sleep 2
    else
        echo "안내: Homebrew가 설치되어 있지 않습니다."
        echo "  - Homebrew 설치 후 다시 실행하거나,"
        echo "  - https://existential.audio/blackhole/ 에서 BlackHole 2ch(.pkg)를 설치해 주세요."
    fi
fi

echo ""
echo "[4/4] ${APP_NAME}.app 실행 중..."
open "$INSTALL_PATH"

echo ""
echo "=================================================="
echo "  설치 완료! ${INSTALL_PATH}"
echo "  - 설정 패널 펼치기/접기: Command + ,"
echo "  - 오디오 장치 새로고침: Command + R"
echo "=================================================="
