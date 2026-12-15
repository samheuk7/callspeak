#!/usr/bin/env bash
set -euo pipefail

# CallSpeak One-Step Linux Installer (개발자: 김태범 / TaeBeom Kim)
# Lets the user choose Korean or English at install time, installs offline TTS (espeak-ng),
# PortAudio, isolated Python venv, desktop launcher, and verifies PipeWire/PulseAudio virtual mic.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/callspeak"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/callspeak"
VENV_DIR="$INSTALL_HOME/venv"
BIN_DIR="$HOME/.local/bin"
DESKTOP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
APP_LANG="${APP_LANG:-}"

echo "=================================================="
echo "  CallSpeak Linux Installer / 통합 설치기"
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

echo "-> Language: ${APP_LANG}"
echo ""

echo "[1/4] Installing required system packages (espeak-ng, portaudio, python3)..."
if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y python3 python3-venv python3-pip libportaudio2 espeak-ng pulseaudio-utils
elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y python3 python3-pip portaudio espeak-ng pulseaudio-utils
elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -Sy --noconfirm python python-pip portaudio espeak-ng libpulse
else
    echo "Note: Please ensure python3, portaudio, espeak-ng, and pactl are installed."
fi

echo ""
echo "[2/4] Setting up CallSpeak Python environment (${VENV_DIR})..."
mkdir -p "$INSTALL_HOME" "$CONFIG_DIR" "$BIN_DIR" "$DESKTOP_DIR"
python3 -m venv "$VENV_DIR"
"$VENV_DIR/bin/pip" install --upgrade pip
"$VENV_DIR/bin/pip" install "$ROOT_DIR/desktop"

# Save chosen initial language to settings.json
"$VENV_DIR/bin/python" -c "
import json
from pathlib import Path
p = Path('${CONFIG_DIR}') / 'settings.json'
data = json.loads(p.read_text(encoding='utf-8')) if p.exists() else {}
data['app_language'] = '${APP_LANG}'
p.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding='utf-8')
"

echo ""
echo "[3/4] Creating launcher and desktop entry..."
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
echo "[4/4] Checking PipeWire/PulseAudio built-in virtual microphone..."
if command -v pactl >/dev/null 2>&1; then
    echo "PipeWire/PulseAudio detected — 'CallSpeak Virtual Mic' will be created automatically on launch!"
else
    echo "Warning: pactl not found. Please make sure PipeWire or PulseAudio is active."
fi

echo ""
echo "=================================================="
echo "  Done! Run 'callspeak' or launch CallSpeak from your app menu."
echo "=================================================="
