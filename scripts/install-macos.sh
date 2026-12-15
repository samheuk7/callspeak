#!/usr/bin/env bash
set -euo pipefail

# CallSpeak One-Step macOS Installer (개발자: 김태범 / TaeBeom Kim)
# Lets the user choose Korean or English at install time, builds & installs CallSpeak.app,
# and installs/activates BlackHole 2ch virtual audio driver.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CallSpeak"
BUNDLE_ID="io.github.samheuk7.callspeak"
INSTALL_PATH="/Applications/${APP_NAME}.app"
BLACKHOLE_DRIVER="/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver"
SKIP_BLACKHOLE="${SKIP_BLACKHOLE:-0}"
APP_LANG="${APP_LANG:-}"

echo "=================================================="
echo "  CallSpeak macOS Installer / 통합 설치기"
echo "  Developer: 김태범 (TaeBeom Kim)"
echo "=================================================="
echo ""

if [[ -z "$APP_LANG" ]]; then
    echo "Select app language / 설치 언어를 선택하세요:"
    echo "  1) 한국어 (Korean) [Default]"
    echo "  2) English"
    printf "Choice [1/2]: "
    read -r LANG_CHOICE || true
    case "${LANG_CHOICE:-1}" in
        2|en|EN|english|English)
            APP_LANG="en"
            ;;
        *)
            APP_LANG="ko"
            ;;
    esac
fi

if [[ "$APP_LANG" == "en" ]]; then
    echo "-> Selected language: English"
    echo ""
    echo "[1/4] Building ${APP_NAME}.app..."
else
    echo "-> 선택된 언어: 한국어 (Korean)"
    echo ""
    echo "[1/4] ${APP_NAME}.app 빌드 중..."
fi

"$ROOT_DIR/scripts/build-app.sh"

echo ""
if [[ "$APP_LANG" == "en" ]]; then
    echo "[2/4] Installing ${INSTALL_PATH} and saving language preference (${APP_LANG})..."
else
    echo "[2/4] ${INSTALL_PATH} 설치 및 언어 설정(${APP_LANG}) 저장 중..."
fi
pkill -x MacTTSApp >/dev/null 2>&1 || true
rm -rf "$INSTALL_PATH"
ditto "$ROOT_DIR/build/${APP_NAME}.app" "$INSTALL_PATH"
codesign --verify --verbose=1 "$INSTALL_PATH"
defaults write "$BUNDLE_ID" com.tb.mactts.initialLanguage -string "$APP_LANG"

echo ""
if [[ "$APP_LANG" == "en" ]]; then
    echo "[3/4] Checking BlackHole 2ch virtual audio driver..."
else
    echo "[3/4] 가상 오디오 드라이버(BlackHole 2ch) 확인 중..."
fi
if [[ "$SKIP_BLACKHOLE" == "1" ]]; then
    echo "SKIP_BLACKHOLE=1 -> skipping BlackHole 2ch installation."
elif [[ -d "$BLACKHOLE_DRIVER" ]]; then
    if [[ "$APP_LANG" == "en" ]]; then
        echo "BlackHole 2ch driver is already installed."
    else
        echo "BlackHole 2ch 드라이버가 이미 설치되어 있습니다."
    fi
else
    if command -v brew >/dev/null 2>&1; then
        if [[ "$APP_LANG" == "en" ]]; then
            echo "Installing BlackHole 2ch via Homebrew (admin password may be required)..."
        else
            echo "Homebrew로 BlackHole 2ch를 설치합니다 (관리자 암호가 필요할 수 있습니다)..."
        fi
        brew install blackhole-2ch
        sudo killall -9 coreaudiod || true
        sleep 2
    else
        echo "Homebrew not found. Please install BlackHole 2ch from https://existential.audio/blackhole/"
    fi
fi

echo ""
if [[ "$APP_LANG" == "en" ]]; then
    echo "[4/4] Launching ${APP_NAME}.app..."
else
    echo "[4/4] ${APP_NAME}.app 실행 중..."
fi
open "$INSTALL_PATH"

echo ""
echo "=================================================="
if [[ "$APP_LANG" == "en" ]]; then
    echo "  Installation Complete! ${INSTALL_PATH}"
    echo "  - Toggle Settings: Command + ,"
    echo "  - Refresh Audio Devices: Command + R"
else
    echo "  설치 완료! ${INSTALL_PATH}"
    echo "  - 설정 패널 펼치기/접기: Command + ,"
    echo "  - 오디오 장치 새로고침: Command + R"
fi
echo "=================================================="
