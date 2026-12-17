# CallSpeak — Two-Way Accessibility Call Voice & Live Caption App (macOS · Windows · Linux)

> **[🇰🇷 한국어 안내문 (Korean)](README.md)** · **[🇺🇸 English](README.en.md)** · **[💖 Sponsor on GitHub](https://github.com/sponsors/samheuk7)** · **[☕ Buy Me a Coffee](https://buymeacoffee.com/sanbeom)**

> **Project Mission**  
> **CallSpeak** is an open-source accessibility project created by **TaeBeom Kim** to help deaf and hard-of-hearing people (and anyone who has difficulty speaking) communicate naturally on phone and video calls using text-to-speech and real-time captions—specifically targeting **Intel Macs (`x86_64`)**, **Windows (`x64`)**, and **Linux (`x64`)** where Apple Silicon's built-in Live Captions / Live Speech features are unavailable. *(Apple Silicon `arm64` binaries are intentionally excluded since macOS provides native features there. MIT License — see [LICENSE](LICENSE).)*

> **Background**  
> Apple's latest devices (Apple silicon Macs, iPhone, and more) include **Live Speech**, which speaks what you type during calls, and **Live Captions**, which turns the other person's voice into text. On the Mac, however, these features are available only on Apple silicon models, so Intel Macs can't use them. **CallSpeak** takes its idea from these Apple features and brings the same experience to **Intel MacBooks**, as well as **Windows and Linux**. I hope it helps anyone who needs these features but doesn't have Apple's latest devices. If something is inconvenient or you have an idea for improvement, please let me know in [Issues](https://github.com/samheuk7/callspeak/issues). *(CallSpeak is an independent project and is not affiliated with Apple. See: [Apple Support — Live Speech](https://support.apple.com/en-us/105018), [Apple Support — Live Captions on Mac](https://support.apple.com/guide/mac-help/mchldd11f4fd/mac))*

CallSpeak lets you type or speak Korean/English sentences, speak them into phone or video calls via a virtual microphone using offline OS speech synthesis, and on macOS provides **real-time incoming caller speech-to-text captions**, **MacBook microphone voice-to-text dictation**, and **automatic call detection & mode switching** in one compact window.

- **Developer**: TaeBeom Kim (김태범)
- **GitHub**: https://github.com/samheuk7/callspeak
- **License**: [MIT License](LICENSE) (third-party components: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md))

---

## 1. Key Features

### 🎙️ Real-Time Two-Way Speech & Live Captions (Native macOS)
- **Live Incoming Caller Captions (`⌘L`)**:
  - Uses macOS Core Audio Process Taps (macOS 14.2+) with automatic ScreenCaptureKit fallback (macOS 13+) to capture incoming caller voices from **FaceTime, iPhone Continuity Calls (`avconferenced`), Zoom, Teams, Discord, and KakaoTalk** and display real-time Korean/English captions.
  - **Privacy note**: Intel Macs don't support on-device speech recognition, so the caller's voice is **sent to Apple's speech recognition servers** to make captions (Apple silicon Macs process it on the device). Dictation (`⌘M`) works the same way. The caption card in the app shows this notice too; consider letting the other person know you use captions.
  - Automatically excludes CallSpeak's own PID so your outbound TTS audio is never transcribed as the caller's voice.
  - Supports unlimited call duration with automatic speech-pause segmentation and proactive 45-second recognition session rotation.
- **On-Demand MacBook Voice-to-Text Dictation (`⌘M`)**:
  - Never records your microphone in the background when idle. Mic dictation starts **only when you explicitly click Dictate (`⌘M`)** and stops immediately when you click Stop or speak TTS (`⌘↩`).
- **Background Menu Bar Standby & Auto Window Pop-Up on Incoming Calls**:
  - Closing the window hides CallSpeak to the macOS **menu bar** (zero idle mic recording) instead of quitting, so it keeps watching for incoming calls cleanly (`⌘Q` or Menu Bar → Quit to exit completely).
  - The moment a phone call arrives or connects, CallSpeak **automatically pops its window to the front** and activates **Call Output (TTS Only) + Live Caller Captions**.
- **Auto Call-Switch Mode (`⌘⇧A`, enabled by default)**:
  - **When idle (no active call)**: Stays silent with zero background recording.
  - **When receiving or placing a call**: Core Audio process monitoring detects active calls (iPhone Continuity, FaceTime, Zoom, Teams, Discord, KakaoTalk, Slack, etc.) and automatically switches to **Call Output (TTS Only)** + **Live Caller Captions**.
  - **When the call ends**: Automatically stops caller captions (preserving the full conversation in the **Log** tab) and returns to silent standby.
- **Built-in Permissions & Initial Setup in Settings (`⌘⇧P`) with Permanent TCC Persistence**:
  - On first launch (or whenever Speech Recognition permission isn't granted yet), CallSpeak opens directly to the **Permissions & Call Setup** card embedded at the top of the **Settings** tab—no disruptive modal popups.
  - Walk through ① Speech Recognition, ② System Audio Recording, ③ Microphone, and ④ `BlackHole 2ch` Sound Input with live status badges and one-click action buttons.
  - `scripts/build-app.sh` automatically signs the bundle with your Keychain `Developer ID` / `Apple Development` certificate so **macOS preserves your permissions permanently across rebuilds and updates** (instead of resetting on every ad-hoc build).

### 🔊 Call TTS Routing & Two-Way Transcript Log
- **Three Output Modes**:
  1. **Local Speaker Preview**: Plays only on your speakers/headphones (never sent to calls).
  2. **Call Output (TTS Only)**: Mutes your physical microphone and sends only synthesized TTS speech to the virtual call microphone.
  3. **Call Output (Mic + TTS Mix)**: Mixes your physical microphone and TTS speech to the virtual call output (local monitoring plays TTS only to prevent self-voice echo).
- **One Call = One Page Summary Report & `.txt` / A4 `.pdf` Export (`⌘S`)**:
  - Automatically separates each phone call onto its own single-page record (Call #1, Call #2, …) or lets you start a new call page anytime.
  - Locally analyzes each call (100% offline, zero external APIs) to extract an **Executive Call Summary**, **Schedules & Times**, **Numbers/Locations**, **Requests & Questions**, and **Follow-up Action Items**.
  - Exports the full single-call summary and two-way dialogue (**Me** + **Caller**) as a structured **1-page `.txt`** report or a print-ready **single-page A4 `.pdf`**.
  - Typed text and transcripts are never written to disk automatically unless you explicitly save them.
- **Quick Dial via iPhone Continuity (`⌘D`)**:
  - Built-in keypad dials directly through macOS Continuity Calling (`tel://`) and can automatically switch to Call TTS mode and start live caller captions.
- **Compact Single-Window Apple-Style UI (`390×640`)**:
  - Clean **Speak · Log · Settings** tab switcher, 4 text-size presets (`⌘+`/`⌘-`/`⌘0`), instant Korean/English UI toggle, quick phrases (`⌘1`–`⌘9`), and built-in audio feedback/howling guard.

---

## 2. One-Step Installation (Korean / English Selection Included)

### Download from GitHub Releases
Get the file for your OS from the [Releases](https://github.com/samheuk7/callspeak/releases) page. The installers are not notarized by Apple or code-signed for Windows, so you may see a warning the first time you open them.

- **macOS**: if the app or `.pkg` is blocked, go to **System Settings → Privacy & Security**, click **Open Anyway** near the bottom, then open it again.
- **Windows**: if **Windows protected your PC (SmartScreen)** appears, click **More info → Run anyway**.
- **Linux**: install the `.deb` with `sudo apt install ./CallSpeak-*.deb`, or extract the `.tar.gz` and run the included `install-deps.sh`.
- **Install the virtual call-mic driver separately**: on macOS from the [official BlackHole 2ch site](https://existential.audio/blackhole/) or with `brew install blackhole-2ch`; on Windows from the [official VB-CABLE site](https://vb-audio.com/Cable/). Linux needs none.

### Build and install from source

> Every OS installer (`install-macos.sh`, `install-linux.sh`, `install-windows.ps1`) prompts for **Korean / English** at setup time, and you can switch anytime inside **Settings → Display, Language & Text Size**.

```sh
git clone https://github.com/samheuk7/callspeak.git
cd callspeak
```

### Intel macOS (`x86_64` · Native SwiftUI App + BlackHole 2ch)
```sh
./scripts/install-macos.sh
```
- Builds `CallSpeak.app`, installs it into `/Applications/CallSpeak.app`, installs `BlackHole 2ch` with Homebrew (or points you to the official site if Homebrew is missing), and restarts `coreaudiod`.
- Manual build: `./scripts/build-app.sh`
- Build installer packages (`.dmg` + `.pkg`; BlackHole 2ch is installed separately): `./scripts/package-macos.sh` → outputs to `dist/`.

### Linux (Built-in PipeWire / PulseAudio Virtual Mic — No Extra Driver Needed)
```sh
./scripts/install-linux.sh
```
- Installs `espeak-ng`, `PortAudio`, the desktop runtime, and a launcher shortcut.
- Automatically creates **`CallSpeak Virtual Mic`** via PipeWire/PulseAudio on launch.
- Build all-in-one installer packages (`.deb` with auto dependencies + portable `.tar.gz` with 1-click dep script): `./scripts/package-linux.sh` → outputs to `dist/`.

### Windows (PowerShell Installer)
Run in PowerShell:
```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\install-windows.ps1
```
- Installs the Python environment, **CallSpeak**, and Desktop/Start Menu shortcuts. If **VB-CABLE** is missing, it opens the official download page so you can install the driver yourself.
- Build installer packages (`.exe` setup wizard + portable `.zip`; VB-CABLE via its official page): `.\scripts\package-windows.ps1` → outputs to `dist/`.

---

## 3. First-Run macOS Permissions Setup (One-Time)

On first launch, CallSpeak opens directly to **Settings → Permissions & Call Setup**. Click through steps 1–4 once:

1. **Speech Recognition (Required)**: Click **Request** → Allow *(enables caller captions and MacBook voice-to-text)*.
2. **System Audio Recording (Required)**: Click **Request** → enable `CallSpeak` under **System Settings → Privacy & Security → Screen & System Audio Recording** *(relaunch CallSpeak once if macOS prompts)*.
3. **Microphone (Recommended)**: Click **Request** → Allow *(enables MacBook voice-to-text dictation and Mic + TTS Mix)*.
4. **Virtual Call Mic (`BlackHole 2ch`)**: Click **Sound** → set macOS Sound **Input** to **`BlackHole 2ch`** *(keep **Output** on your speakers/headphones)*.

---

## 4. Call App Audio Routing Guide

| OS | Virtual Microphone Name (select as Mic in Call App) | Notes |
| --- | --- | --- |
| **macOS** | `BlackHole 2ch` | Keep macOS system Output & Sound Effects on your speakers/headphones |
| **Windows** | `CABLE Output (VB-Audio Virtual Cable)` | Keep Windows default playback on speakers/headphones; select `CABLE Input` in CallSpeak |
| **Linux** | `CallSpeak Virtual Mic` | Auto-created on launch; select `CallSpeak_Virtual_Output` in CallSpeak |

- **FaceTime (macOS)**: During a call, menu bar **Video → Microphone → `BlackHole 2ch`** *(set Control Center Mic Mode to **Standard**)*.
- **Phone Calls via iPhone Continuity (macOS)**: **System Settings → Sound → Input → `BlackHole 2ch`** *(keep Output on speakers/headphones)*.
- **Zoom / Discord / KakaoTalk / Teams / Slack / Google Meet (All OS)**: Set **Microphone** to the virtual mic above and keep **Speaker** on your speakers/headphones.

---

## 5. Keyboard Shortcuts

| macOS | Windows / Linux | Action |
| --- | --- | --- |
| `Command + Return` | `Ctrl + Return` | Speak text immediately (active output mode) |
| `Command + Option + Return` | `Ctrl + Alt + Return` | Local speaker preview |
| `Command + Shift + Return` | `Ctrl + Shift + Return` | Add to speech queue |
| `Command + L` | — | Start / stop live caller captions |
| `Command + M` | — | Start / stop MacBook mic voice-to-text dictation |
| `Command + Shift + A` | — | Toggle Smart Auto-Switch mode |
| `Command + Shift + P` | — | Jump to Permissions & Setup in Settings |
| `Command + P` | `Ctrl + P` | Pause / resume playback |
| `Command + .` | `Ctrl + .` | Stop immediately |
| `Command + Shift + .` | — | Cancel all & clear queue |
| `Command + ,` | `Ctrl + ,` | Open / close Settings tab |
| `Command + D` | `Ctrl + D` | Quick Dial via iPhone (`tel://`) |
| `Command + S` | `Ctrl + S` | Open two-way Call Transcript Log & save `.txt` |
| `Command + +` / `-` / `0` | — | Increase / decrease / reset editor text size |
| `Command + R` | `Ctrl + R` | Refresh voices and audio devices |
| `Command + 1` – `9` | — | Speak saved Quick Phrase slots 1–9 |

---

## 6. Project Structure & Tests

```text
callspeak/
├── Package.swift                 # Native macOS SwiftUI app (MacTTSCore + MacTTSApp)
├── README.md                     # Korean guide
├── README.en.md                  # English guide
├── Sources/
│   ├── MacTTSCore/               # TTS engine, CoreAudio router, live STT captions, mic dictation, call auto-detector
│   └── MacTTSApp/                # Unified SwiftUI app (live captions, dictation, embedded setup, dialer, transcript)
├── Tests/MacTTSCoreTests/        # CoreAudio, TTS, STT, and call detection unit/integration tests
├── desktop/                      # Cross-platform Apple-UI desktop app for Windows / Linux / macOS (PySide6)
│   ├── callspeak/                # Audio router, offline OS TTS, PipeWire virtual mic, UI
│   └── tests/                    # Cross-platform core unit tests
├── scripts/
│   ├── install-macos.sh          # macOS one-step installer
│   ├── install-linux.sh          # Linux one-step installer
│   ├── install-windows.ps1       # Windows one-step installer
│   ├── build-app.sh              # macOS .app release bundler
│   └── generate-icon.swift       # Apple HIG squircle icon generator
└── .github/workflows/build.yml   # macOS · Windows · Linux CI build & test workflow
```

### Running Tests
```sh
# Native macOS tests
swift test

# Cross-platform (Windows/Linux/macOS) core tests
python3 -m unittest discover -s desktop/tests -v
```

---

## App Store & Distribution Notice

> **Regarding Apple App Store & Google Play Store Distribution**  
> Official publishing on the **Apple App Store and Google Play Store is something I plan to consider in the future**.  
> As an independent developer, covering ongoing development and store publishing costs is not easy right now, so I am taking time to carefully think through the best path forward.  
> In the meantime, CallSpeak will continue to be developed and shared via GitHub source, installer scripts, and standalone macOS installer packages (`.dmg` / `.pkg`). Thank you for your patience and support.

---

## Author, Sponsorship & License

- **Author**: TaeBeom Kim (김태범)
- **Inquiries & Feature Requests**: Use **Settings → Inquiries & Feature Requests** inside the app or open a [GitHub Issue](https://github.com/samheuk7/callspeak/issues)
- **Sponsor**: [💖 GitHub Sponsors (samheuk7)](https://github.com/sponsors/samheuk7) · [☕ Buy Me a Coffee (sanbeom)](https://buymeacoffee.com/sanbeom) — Your sponsorship directly helps cover ongoing development costs and supports accessibility improvements for CallSpeak. *(Also accessible inside **Settings → Support CallSpeak** in the app.)*
- **License**: [MIT License](LICENSE) — free to use, modify, and distribute. Third-party component licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
