#!/usr/bin/env bash
set -euo pipefail

# CallSpeak One-Step Linux Installer (개발자: 김태범)
# Installs offline TTS (espeak-ng), PortAudio, isolated Python venv, desktop launcher,
# and verifies PipeWire/PulseAudio built-in virtual microphone support (no extra driver needed!).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/callspeak"
VENV_DIR="$INSTALL_HOME/venv"
BIN_DIR="$HOME/.local/bin"
DESKTOP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"

echo "=================================================="
echo "  CallSpeak Linux 통합 설치기 (개발자: 김태범)"
echo "=================================================="
echo ""

echo "[1/4] 시스템 필수 패키지 확인 및 설치 (espeak-ng, portaudio, python3)..."
if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y python3 python3-venv python3-pip libportaudio2 espeak-ng pulseaudio-utils
elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y python3 python3-pip portaudio espeak-ng pulseaudio-utils
elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -Sy --noconfirm python python-pip portaudio espeak-ng libpulse
else
    echo "안내: 지원 패키지 매니저(apt/dnf/pacman)를 찾지 못했습니다. python3, portaudio, espeak-ng, pactl이 설치되어 있는지 확인해 주세요."
fi

echo ""
echo "[2/4] CallSpeak Python 가상환경 설치 중 (${VENV_DIR})..."
mkdir -p "$INSTALL_HOME" "$BIN_DIR" "$DESKTOP_DIR"
python3 -m venv "$VENV_DIR"
"$VENV_DIR/bin/pip" install --upgrade pip
"$VENV_DIR/bin/pip" install "$ROOT_DIR/desktop"

echo ""
echo "[3/4] 실행 명령 및 앱 메뉴 바로가기 생성 중..."
cat > "$BIN_DIR/callspeak" << EOF
#!/usr/bin/env bash
exec "${VENV_DIR}/bin/callspeak" "\$@"
EOF
chmod +x "$BIN_DIR/callspeak"

cat > "$DESKTOP_DIR/callspeak.desktop" << EOF
[Desktop Entry]
Type=Application
Name=CallSpeak
Comment=Offline TTS app for phone and video calls
Exec=${BIN_DIR}/callspeak
Terminal=false
Categories=AudioVideo;Audio;Utility;
EOF

echo ""
echo "[4/4] PipeWire/PulseAudio 내장 가상 마이크 확인..."
if command -v pactl >/dev/null 2>&1; then
    echo "PipeWire/PulseAudio(pactl) 감지됨 — CallSpeak 실행 시 'CallSpeak Virtual Mic'가 자동 생성됩니다!"
else
    echo "경고: pactl을 찾을 수 없습니다. PipeWire 또는 PulseAudio가 활성화되어 있는지 확인하세요."
fi

echo ""
echo "=================================================="
echo "  설치 완료! 실행: callspeak (또는 앱 런처에서 CallSpeak 검색)"
echo "=================================================="
