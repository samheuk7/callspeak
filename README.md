# CallSpeak — 청각장애인을 위한 양방향 통화 지원 오픈소스 음성·자막 앱 (macOS · Windows · Linux)

> **[🇰🇷 한국어 (Korean)](README.md)** · **[🇺🇸 English Guide](README.en.md)** · **[💖 개발자 후원 (GitHub Sponsors)](https://github.com/sponsors/samheuk7)** · **[☕ Buy Me a Coffee](https://buymeacoffee.com/sanbeom)**

> **개발 취지**  
> **CallSpeak**은 청각장애인(및 발화에 어려움이 있는 분들)이 전화 통화나 화상 통화에서 타이핑과 실시간 자막으로 자연스럽게 소통할 수 있도록 돕기 위해, macOS 기본 실시간 자막·실시간 말하기 기능이 지원되지 않는 **Intel Mac(`x86_64`) 환경**을 비롯해 **Windows(`x64`) · Linux(`x64`)**에서 가볍고 안정적으로 동작하도록 **김태범(TaeBeom Kim)** 이 개발한 오픈소스 접근성 프로젝트입니다. *(Apple Silicon Mac은 macOS 기본 접근성 기능이 내장되어 있어 별도 패키징에서 제외합니다. MIT 라이선스 — [LICENSE](LICENSE) 참고)*

> **개발 배경**  
> Apple 최신 기기(Apple 실리콘 Mac, iPhone 등)에는 통화 중 입력한 문장을 읽어 주는 **실시간 말하기(Live Speech)** 와 상대방 목소리를 글자로 보여 주는 **실시간 자막(Live Captions)** 이 기본으로 들어 있습니다. 하지만 Mac에서는 이 기능들이 Apple 실리콘 Mac에서만 지원되어 Intel Mac에서는 쓸 수 없습니다. **CallSpeak**은 Apple의 이 기능들에서 아이디어를 얻어, 같은 경험을 **Intel MacBook**뿐 아니라 **Windows · Linux**에서도 쓸 수 있도록 만든 프로젝트입니다. Apple 최신 기기가 없어도 이런 기능이 필요한 분들께 도움이 되면 좋겠습니다. 불편한 점이나 개선 아이디어가 있으면 [Issues](https://github.com/samheuk7/callspeak/issues)로 알려 주세요. *(CallSpeak은 Apple과 관련이 없는 독립 프로젝트입니다. 참고: [Apple 지원 — 실시간 말하기](https://support.apple.com/ko-kr/105018), [Apple 지원 — Mac의 실시간 자막](https://support.apple.com/ko-kr/guide/mac-help/mchldd11f4fd/mac))*

**macOS, Windows, Linux**에서 한국어·영어 문장을 OS 기본 오프라인 음성 합성(TTS)으로 자연스럽게 읽어 가상 마이크로 통화 상대방에게 전달하고, macOS에서는 **상대방 통화 음성의 실시간 텍스트 자막(STT)**, **맥북 마이크로 말해서 실시간 텍스트 입력**, 그리고 **전화 수신·발신 자동 감지 및 모드 전환**까지 한 창에서 통합 지원합니다.

- **개발자**: 김태범 (TaeBeom Kim)
- **GitHub**: https://github.com/samheuk7/callspeak
- **라이선스**: [MIT License](LICENSE) (함께 쓰는 서드파티 구성 요소는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 참고)

---

## 1. 핵심 기능

### 🎙️ 양방향 실시간 음성·자막 (macOS 네이티브)
- **상대방 통화 소리 실시간 자막 (`⌘L`)**:
  - macOS Core Audio Process Tap(macOS 14.2+) / ScreenCaptureKit(macOS 13+)을 이용해 **FaceTime · iPhone 연동 전화(`avconferenced`) · Zoom · Teams · Discord · 카카오톡** 등의 상대방 목소리를 실시간 한국어·영어 텍스트 자막으로 표시합니다.
  - **개인정보 안내**: Intel Mac에서는 macOS가 기기 안 음성 인식을 지원하지 않아, 상대방 음성이 **Apple 음성 인식 서버로 전송되어** 글자로 바뀝니다(Apple 실리콘 Mac에서는 기기 안에서 처리). `말해서 입력(⌘M)`도 같습니다. 앱의 자막 카드에도 이 안내가 표시되며, 필요하면 통화 상대방에게 자막 사용을 미리 알려 주세요.
  - CallSpeak 자체의 TTS 출력은 PID 기준으로 자동 제외되므로 내 TTS 음성이 상대방 자막으로 중복 인식되지 않습니다.
  - 긴 통화에서도 45초 주기 자동 세션 갱신과 발화 멈춤 감지로 끊김 없이 연속 인식됩니다.
- **맥북에 말해서 실시간 텍스트 생성 (`⌘M` · 수동 버튼 방식)**:
  - 평상시에는 마이크를 자동으로 녹음하지 않으며, 입력창 상단의 **`말해서 입력 (⌘M)`** 버튼을 직접 눌렀을 때만 맥북 마이크를 켜서 실시간으로 텍스트를 입력합니다.
  - `통화로 읽기(⌘↩)` 실행 시 자동으로 마이크 입력이 중지되어 TTS 소리가 되먹임되지 않습니다.
- **백그라운드 메뉴바 상주 & 전화 수신 시 창 자동 팝업**:
  - 창 닫기(빨간 X 버튼)를 눌러도 종료되지 않고 macOS 상단 **메뉴바 아이콘**에서 마이크 녹음 없이 조용히 대기합니다(`⌘Q` 또는 메뉴바 `완전 종료`로 종료).
  - 전화가 걸려 오거나 연결되면 CallSpeak 창이 **자동으로 맨 앞에 팝업**되며 즉시 **통화 전달(TTS 전용) 모드 + 상대방 실시간 자막**으로 전환됩니다.
- **통화 자동 전환 모드 (`⌘⇧A`, 기본 켜짐)**:
  - **평상시(통화 중이 아닐 때)**: 마이크 녹음 없이 조용히 대기합니다.
  - **전화를 받거나 걸었을 때(통화 자동 감지)**: Core Audio 프로세스 감지기가 iPhone 연동 전화·FaceTime·Zoom·카카오톡 통화를 자동 감지해 **통화 전달(TTS 전용) 모드**와 **상대방 실시간 자막**으로 즉시 전환합니다.
  - **통화 종료 시**: 상대방 자막을 자동 종료하고(전체 대화는 `기록` 탭에 보관) 대기 상태로 복귀합니다.
- **설정 탭 내장 초기 권한 세팅 (`⌘⇧P`) & 영구 권한 유지**:
  - 앱 최초 실행 시 또는 필수 권한이 미설정된 경우 **설정** 탭 상단의 **초기 권한 및 통화 세팅** 카드가 바로 표시됩니다.
  - ① 음성 인식 권한, ② 시스템 오디오 녹음 권한, ③ 마이크 권한, ④ `BlackHole 2ch` 및 macOS 사운드 입력을 한 화면에서 버튼 클릭만으로 순서대로 허용·확인할 수 있습니다.
  - 빌드 스크립트(`scripts/build-app.sh`)가 키체인의 Apple Development / Developer ID 인증서를 자동 감지해 고정 서명하므로, **권한을 1회만 허용하면 앱 재실행·업데이트 후에도 영구 유지**됩니다.

### 🔊 TTS 통화 전달 & 양방향 통화 기록
- **출력 모드 3종**:
  1. **내 스피커로 미리 듣기**: 내 스피커·헤드폰으로만 재생(통화로 전달되지 않음)
  2. **통화 전달 (TTS 전용)**: 실제 마이크를 차단하고 TTS 음성만 가상 마이크로 전송
  3. **통화 전달 (마이크 + TTS 혼합)**: 실제 물리 마이크와 TTS를 혼합해 통화로 전송(모니터링 시에는 TTS만 스피커로 출력해 에코 방지)
- **한 통화 = 한 페이지 요약 리포트 & `.txt` / `.pdf` 저장 (`⌘S`)**:
  - 통화별(통화 #1, 통화 #2…)로 자동 분리되어 **한 통화가 하나의 독립된 페이지**로 정리됩니다.
  - 외부 서버 전송 없이 로컬에서 **전화 내용 핵심 요약**, **시간·일정**, **숫자·연락처·장소**, **요청·확인 사항**, **약속·후속 조치**를 자동 추출해 보여줍니다.
  - 내가 TTS로 보낸 문장(**`나`**)과 실시간 자막으로 인식된 상대방 발화(**`상대방`**)를 포함한 1페이지 리포트를 **`.txt 1페이지`** 또는 **A4 `.pdf 1페이지`** 파일로 저장하거나 클립보드에 복사할 수 있습니다.
  - 입력창의 텍스트와 통화 기록은 사용자가 명시적으로 저장하기 전까지 디스크에 자동 기록되지 않습니다.
- **iPhone 연동 바로 전화 걸기 (`⌘D`)**:
  - 앱 내 키패드로 번호를 입력해 macOS Continuity(`tel://`)로 바로 전화를 걸며, 발신 시 자동으로 통화 모드 및 상대방 실시간 자막을 시작할 수 있습니다.
- **Apple UI 스타일의 단일 통합 창 (`390×640`)**:
  - **말하기 · 기록 · 설정** 탭 전환, 4단계 글씨 크기(`⌘+`/`⌘-`/`⌘0`), 한국어/English 실시간 전환, 자주 쓰는 문장 단축키(`⌘1`~`⌘9`), 오디오 루프/하울링 방지 가드를 제공합니다.

---

## 2. OS별 원스텝 통합 설치 (설치 시 한국어 / English 선택 지원)

### 설치 파일로 받기 (GitHub Releases)
[Releases](https://github.com/samheuk7/callspeak/releases) 페이지에서 OS에 맞는 파일을 받으세요. 설치 파일에는 Apple 공증(notarization)과 Windows 코드 서명이 없어서, 처음 열 때 경고가 한 번 뜰 수 있습니다.

- **macOS**: 앱이나 `.pkg`를 열었을 때 막히면 **시스템 설정 → 개인정보 보호 및 보안**으로 가서 아래쪽의 **그래도 열기**를 누르고 한 번 더 엽니다.
- **Windows**: **Windows의 PC 보호(SmartScreen)** 창이 뜨면 **추가 정보 → 실행**을 누릅니다.
- **Linux**: `.deb`는 `sudo apt install ./CallSpeak-*.deb`, `.tar.gz`는 압축을 풀고 동봉된 `install-deps.sh`를 실행합니다.
- **통화용 가상 마이크 드라이버는 따로 설치합니다**: macOS는 [BlackHole 2ch 공식 사이트](https://existential.audio/blackhole/) 또는 `brew install blackhole-2ch`, Windows는 [VB-CABLE 공식 사이트](https://vb-audio.com/Cable/)에서 받습니다. Linux는 필요 없습니다.

### 소스에서 직접 빌드·설치하기

> 모든 OS 설치기(`install-macos.sh`, `install-linux.sh`, `install-windows.ps1`)는 설치 시작 시 **한국어(Korean)** / **English** 선택 프롬프트를 제공하며, 설치 후에도 앱 내 **설정 → 화면 · 언어 · 글씨 크기**에서 언제든 전환할 수 있습니다.

```sh
git clone https://github.com/samheuk7/callspeak.git
cd callspeak
```

### Intel macOS (`x86_64` · 네이티브 SwiftUI 앱 + BlackHole 2ch 한 번에 설치)
```sh
./scripts/install-macos.sh
```
- `CallSpeak.app` 빌드 → `/Applications/CallSpeak.app` 설치 → Homebrew로 `BlackHole 2ch` 설치(Homebrew가 없으면 공식 사이트 안내) 및 `coreaudiod` 재시작까지 진행됩니다.
- 수동 빌드: `./scripts/build-app.sh`
- 설치 패키지 생성 (`.dmg` + `.pkg`, BlackHole 2ch는 별도 설치 안내): `./scripts/package-macos.sh` → `dist/` 폴더에 생성됩니다.

### Linux (PipeWire / PulseAudio 내장 가상 마이크 — 별도 드라이버 불필요)
```sh
./scripts/install-linux.sh
```
- `espeak-ng`, `PortAudio`, 앱 실행 환경 및 데스크톱 바로가기를 한 번에 설치합니다.
- Linux에서는 **CallSpeak** 실행 시 PipeWire/PulseAudio가 **`CallSpeak Virtual Mic`** 가상 마이크를 자동 생성하므로 별도의 서드파티 드라이버가 필요 없습니다.
- 설치 패키지 생성 (`.deb` 의존성 자동 설치 + 포터블 `.tar.gz` 1클릭 의존성 스크립트 포함): `./scripts/package-linux.sh` → `dist/` 폴더에 생성됩니다.

### Windows (PowerShell 통합 설치기)
PowerShell에서 실행:
```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\install-windows.ps1
```
- Python 환경, **CallSpeak** 앱, 바탕화면/시작 메뉴 바로가기를 설치합니다. **VB-CABLE**이 없으면 공식 다운로드 페이지를 열어 주며, 드라이버는 직접 받아 설치합니다.
- 설치 패키지 생성 (`.exe` 설치 마법사 + 포터블 `.zip`, VB-CABLE은 공식 페이지 안내): `.\scripts\package-windows.ps1` → `dist/` 폴더에 생성됩니다.

---

## 3. 처음 실행 시 권한 세팅 (macOS · 최초 1회)

앱을 처음 열면 **설정** 탭의 **초기 권한 및 통화 세팅** 카드가 자동으로 표시됩니다. 위에서부터 순서대로 눌러 허용해 주세요:

1. **음성 인식 권한 (필수)**: **권한 요청** 클릭 → `허용` *(상대방 자막 및 맥북 음성→텍스트 생성)*
2. **시스템 오디오 녹음 (필수)**: **권한 요청** 클릭 → 시스템 설정 → 개인정보 보호 및 보안 → **화면 및 시스템 오디오 녹음**에서 `CallSpeak` 허용 *(허용 후 macOS가 요청하면 앱 1회 재실행)*
3. **마이크 권한 (권장)**: **권한 요청** 클릭 → `허용` *(맥북에 말해서 텍스트 자동 생성 및 마이크 혼합 모드)*
4. **통화 가상 마이크 (`BlackHole 2ch`)**: **사운드 설정** → 입력 장치를 **`BlackHole 2ch`**로 선택 *(출력은 내 스피커/헤드폰 유지)*

---

## 4. 통화 앱별 연결 방법

| OS | 가상 마이크 이름 (통화 앱에서 선택할 마이크) | 주의 사항 |
| --- | --- | --- |
| **macOS** | `BlackHole 2ch` | macOS 시스템 기본 출력 및 사운드 효과 출력은 항상 내 스피커/헤드폰으로 유지 |
| **Windows** | `CABLE Output (VB-Audio Virtual Cable)` | Windows 기본 재생 장치는 스피커/헤드폰 유지, CallSpeak 가상 출력은 `CABLE Input` 선택 |
| **Linux** | `CallSpeak Virtual Mic` | 앱 실행 시 자동 생성됨, CallSpeak 가상 출력은 `CallSpeak_Virtual_Output` 선택 |

- **FaceTime (macOS)**: 통화 중 메뉴바 **비디오 → 마이크 → `BlackHole 2ch`** *(제어 센터 마이크 모드는 **표준** 권장)*
- **Mac 일반 전화 연동 (iPhone Continuity)**: **시스템 설정 → 사운드 → 입력 → `BlackHole 2ch`** *(출력은 스피커/헤드폰 유지)*
- **Zoom / Discord / 카카오톡 / Teams / Slack / Google Meet (전 OS)**: 통화 앱 오디오 설정에서 **마이크**만 위 가상 마이크로 지정하고 **스피커**는 내 스피커/헤드폰을 유지합니다.

---

## 5. 키보드 단축키

| macOS | Windows / Linux | 동작 |
| --- | --- | --- |
| `Command + Return` | `Ctrl + Return` | 읽기 시작 (선택 모드) |
| `Command + Option + Return` | `Ctrl + Alt + Return` | 내 스피커로 미리 듣기 |
| `Command + Shift + Return` | `Ctrl + Shift + Return` | 재생 대기열에 추가 |
| `Command + L` | — | 상대방 실시간 자막 시작 / 중지 |
| `Command + M` | — | 맥북 마이크로 말해서 텍스트 입력 시작 / 중지 |
| `Command + Shift + A` | — | 스마트 자동 전환 모드 켜기 / 끄기 |
| `Command + Shift + P` | — | 설정 탭 초기 권한 세팅으로 이동 |
| `Command + P` | `Ctrl + P` | 일시 정지 / 이어 읽기 |
| `Command + .` | `Ctrl + .` | 즉시 정지 |
| `Command + Shift + .` | — | 대기열 전체 취소 및 정지 |
| `Command + ,` | `Ctrl + ,` | 설정 탭 열기 / 돌아가기 |
| `Command + D` | `Ctrl + D` | 전화번호 입력 후 바로 전화 걸기 (iPhone 연동 / `tel://`) |
| `Command + S` | `Ctrl + S` | 양방향 통화 기록 보기 및 `.txt` 파일 저장 |
| `Command + +` / `-` / `0` | — | 입력창 글씨 크기 키우기 / 줄이기 / 기본값 |
| `Command + R` | `Ctrl + R` | 음성 및 오디오 장치 새로고침 |
| `Command + 1` ~ `9` | — | 저장된 자주 쓰는 문장 1~9번 즉시 읽기 |

---

## 6. 프로젝트 구조 및 자동 테스트

```text
callspeak/
├── Package.swift                 # macOS 네이티브 SwiftUI 앱 (Sources/MacTTSCore, Sources/MacTTSApp)
├── README.md                     # 한국어 안내문
├── README.en.md                  # 영문 안내문 (English Guide)
├── Sources/
│   ├── MacTTSCore/               # TTS 엔진, CoreAudio 라우터, 실시간 자막(STT), 마이크 받아쓰기, 통화 자동 감지기
│   └── MacTTSApp/                # SwiftUI 단일 통합 창 UI (실시간 자막, 받아쓰기, 내장 권한 세팅, 다이얼, 기록)
├── Tests/MacTTSCoreTests/        # macOS CoreAudio / TTS / STT / 통화 감지 단위·통합 테스트
├── desktop/                      # Windows · Linux · macOS 크로스플랫폼 Apple-UI 데스크톱 앱 (PySide6)
│   ├── callspeak/                # 오디오 라우터, OS별 오프라인 TTS, PipeWire 가상 마이크, UI
│   └── tests/                    # 크로스플랫폼 핵심 모듈 단위 테스트
├── scripts/
│   ├── install-macos.sh          # macOS 원스텝 통합 설치기
│   ├── install-linux.sh          # Linux 원스텝 통합 설치기
│   ├── install-windows.ps1       # Windows 원스텝 통합 설치기
│   ├── build-app.sh              # macOS .app 릴리스 번들 빌드
│   └── generate-icon.swift       # Apple HIG 스퀘어클 아이콘 생성기
└── .github/workflows/build.yml   # macOS · Windows · Linux 자동 테스트 및 빌드 CI
```

### 테스트 실행
```sh
# macOS 네이티브 테스트
swift test

# 크로스플랫폼(Windows/Linux/macOS) 핵심 테스트
python3 -m unittest discover -s desktop/tests -v
```

---

## 스토어 배포 및 개발 현황 안내

> **Apple App Store · Google Play 스토어 배포에 대하여**  
> 현재 **Apple App Store 및 Google Play 스토어 정식 배포는 추후 고민할 예정**입니다.  
> 개인 개발자로서 스토어 등록·유지 및 개발에 드는 비용이 쉽지 않은 상황이어서, 당장 스토어에 올리기보다는 **충분한 시간을 갖고 방향을 신중히 고민**하고 있습니다.  
> 당분간은 GitHub 소스 코드와 직접 설치 스크립트·설치 패키지(`.dmg` / `.pkg`)를 통해 계속 개선해 나가겠습니다. 따뜻한 응원과 관심에 감사드립니다.

---

## 개발자 · 후원 및 라이선스

- **개발자**: 김태범 (TaeBeom Kim)
- **문의 및 기능 요청**: 앱 내 **설정 → 문의사항 · 기능 반영 요청** 카드 또는 [GitHub Issues](https://github.com/samheuk7/callspeak/issues)
- **후원하기**: [💖 GitHub Sponsors (samheuk7)](https://github.com/sponsors/samheuk7) · [☕ Buy Me a Coffee (sanbeom)](https://buymeacoffee.com/sanbeom) — 개발 및 유지보수 비용 부담을 덜고 청각장애인 접근성 기능을 지속적으로 발전시키는 데 큰 힘이 됩니다. *(앱 내 **설정 → 개발자 후원 및 응원** 카드에서도 바로 이동할 수 있습니다.)*
- **라이선스**: [MIT License](LICENSE) — 누구나 자유롭게 사용·수정·배포할 수 있습니다. 서드파티 구성 요소의 라이선스는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)를 참고하세요.
