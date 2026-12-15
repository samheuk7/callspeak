# CallSpeak — 청각장애인을 위한 범용 통화 지원 오픈소스 음성 읽기 앱 (macOS · Windows · Linux)

> **개발 취지**  
> **CallSpeak**은 청각장애인(및 발화에 어려움이 있는 분들)이 전화 통화나 화상 통화에서 타이핑만으로 자연스럽게 소통할 수 있도록 돕기 위해, **Intel Mac(`x86_64`) 환경에서도 가볍고 안정적으로 동작하도록 지원하기 위해** **김태범(TaeBeom Kim)** 이 개발을 시작한 공개 소스 접근성 프로젝트입니다. 현재는 Intel Mac뿐만 아니라 Apple Silicon Mac, Windows, Linux까지 범용으로 확장하여 지원합니다. *(사용·수정·공유 시 개발자 사전 허가 필요 — [LICENSE](LICENSE) 참고)*  
> *CallSpeak is an offline, source-available accessibility TTS project started by TaeBeom Kim to help deaf and hard-of-hearing people communicate smoothly on phone and video calls—originally created with first-class **Intel Mac (`x86_64`)** support, and now expanded across Apple Silicon macOS, Windows, and Linux. (Prior permission from the author is required to use, modify, or share — see [LICENSE](LICENSE).)*

**macOS, Windows, Linux**에서 사용자가 입력하거나 붙여 넣은 한국어·영어 문장을 OS 기본 오프라인 음성 합성으로 자연스럽게 읽고, **내 스피커 미리 듣기** 또는 **가상 마이크를 통한 통화 앱 음성 전달**을 지원하는 Apple UI 스타일 데스크톱 앱입니다.

- **개발자**: 김태범 (TaeBeom Kim)
- **GitHub**: https://github.com/samheuk7/callspeak
- **라이선스**: [LICENSE](LICENSE) (개발자 **김태범**의 사전 허가를 받은 후 사용·수정·공유 가능 / All Rights Reserved)

---

## 1. 핵심 기능 및 디자인

- **Apple UI 스타일의 깔끔한 단일 창 + 펼치기 설정 패널**:
  - 기본 실행 시 문장 입력과 재생에 집중할 수 있는 콤팩트한 단일 창으로 열립니다.
  - 상단 **설정** 버튼(또는 `Command + ,` / `Ctrl + ,`)을 누를 때만 음성·오디오 라우팅·자주 쓰는 문장 설정 패널이 옆으로 부드럽게 펼쳐집니다.
- **완전 로컬 오프라인 처리 & 개인정보 보호**:
  - 유료 API나 외부 AI 서버 전송 없이 각 OS의 로컬 음성 합성 엔진만 사용합니다.
  - 입력창에 적은 문장은 디스크나 로그에 기록하지 않으며, 사용자가 명시적으로 저장한 **자주 쓰는 문장**만 로컬에 보관합니다.
- **출력 모드 3종**:
  1. **내 스피커로 미리 듣기**: 내 스피커·헤드폰으로만 재생(통화로 전달되지 않음)
  2. **통화 전달 (TTS 전용)**: 실제 마이크를 제외하고 TTS 음성만 가상 마이크로 전송
  3. **통화 전달 (마이크 + TTS 혼합)**: 실제 물리 마이크와 TTS를 혼합해 통화로 전송(모니터링 시에는 TTS만 스피커로 출력해 자기 목소리 에코 방지)
- **안전 보호 기능**:
  - 세대 토큰으로 중복 발화 방지, 긴 문장 자동 구간 분할, 대기열 및 전체 취소
  - 오디오 루프/하울링 방지 가드 및 앱 종료 시 즉시 오디오 엔진 정리

---

## 2. OS별 원스텝 통합 설치 (설치 시 한국어 / English 선택 지원)

> 모든 OS 설치기(`install-macos.sh`, `install-linux.sh`, `install-windows.ps1`)는 설치 시작 시 **한국어(Korean)** / **English** 선택 프롬프트를 제공하며, 설치 후에도 앱 내 **설정 → 화면 · 언어 · 글씨 크기**에서 언제든 전환할 수 있습니다.

```sh
git clone https://github.com/samheuk7/callspeak.git
cd callspeak
```

### macOS (네이티브 SwiftUI 앱 + BlackHole 2ch 한 번에 설치)
```sh
./scripts/install-macos.sh
```
- `CallSpeak.app` 빌드 → `/Applications/CallSpeak.app` 설치 → `BlackHole 2ch` 설치 및 `coreaudiod` 재시작까지 한 번에 자동 완료됩니다.
- 수동 빌드: `./scripts/build-app.sh`

### Linux (PipeWire / PulseAudio 내장 가상 마이크 — 별도 드라이버 불필요)
```sh
./scripts/install-linux.sh
```
- `espeak-ng`, `PortAudio`, 앱 실행 환경 및 데스크톱 바로가기를 한 번에 설치합니다.
- Linux에서는 **CallSpeak** 실행 시 PipeWire/PulseAudio가 **`CallSpeak Virtual Mic`** 가상 마이크를 자동 생성하므로 별도의 서드파티 드라이버를 설치할 필요가 없습니다.

### Windows (PowerShell 통합 설치기 — 앱 + VB-Cable 한 번에 설치)
PowerShell에서 실행:
```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\install-windows.ps1
```
- Python 환경, **CallSpeak** 앱, **VB-Cable** 가상 마이크 드라이버, 바탕화면/시작 메뉴 바로가기까지 한 번에 설치합니다.

---

## 3. 통화 앱별 연결 방법

| OS | 가상 마이크 이름 (통화 앱에서 선택할 마이크) | 주의 사항 |
| --- | --- | --- |
| **macOS** | `BlackHole 2ch` | macOS 시스템 기본 출력 및 사운드 효과 출력은 항상 내 스피커/헤드폰으로 유지 |
| **Windows** | `CABLE Output (VB-Audio Virtual Cable)` | Windows 기본 재생 장치는 스피커/헤드폰 유지, CallSpeak 가상 출력은 `CABLE Input` 선택 |
| **Linux** | `CallSpeak Virtual Mic` | 앱 실행 시 자동 생성됨, CallSpeak 가상 출력은 `CallSpeak_Virtual_Output` 선택 |

- **FaceTime (macOS)**: 통화 중 메뉴바 **비디오 → 마이크 → `BlackHole 2ch`** *(제어 센터 마이크 모드는 **표준** 권장)*
- **Mac 일반 전화 연동 (iPhone Continuity)**: **시스템 설정 → 사운드 → 입력 → `BlackHole 2ch`** *(출력은 스피커/헤드폰 유지)*
- **Zoom / Discord / 카카오톡 / Teams / Slack / Google Meet (전 OS)**: 통화 앱 오디오 설정에서 **마이크**만 위 가상 마이크로 지정하고 **스피커**는 내 스피커/헤드폰을 유지합니다.

---

## 4. 키보드 단축키

| macOS | Windows / Linux | 동작 |
| --- | --- | --- |
| `Command + Return` | `Ctrl + Return` | 읽기 시작 (선택 모드) |
| `Command + Option + Return` | `Ctrl + Alt + Return` | 내 스피커로 미리 듣기 |
| `Command + Shift + Return` | `Ctrl + Shift + Return` | 재생 대기열에 추가 |
| `Command + P` | `Ctrl + P` | 일시 정지 / 이어 읽기 |
| `Command + .` | `Ctrl + .` | 즉시 정지 |
| `Command + Shift + .` | — | 대기열 전체 취소 및 정지 |
| `Command + ,` | `Ctrl + ,` | 설정 패널 펼치기 / 접기 |
| `Command + D` | `Ctrl + D` | 전화번호 입력 후 바로 전화 걸기 (iPhone 연동 / `tel://`) |
| `Command + S` | `Ctrl + S` | 통화 종료 후 발화 내용 텍스트(`.txt`) 파일로 저장 |
| `Command + +` / `-` / `0` | — | 입력창 글씨 크기 키우기 / 줄이기 / 기본값 |
| `Command + R` | `Ctrl + R` | 음성 및 오디오 장치 새로고침 |
| `Command + 1` ~ `9` | — | 저장된 자주 쓰는 문장 1~9번 즉시 읽기 |

---

## 5. 프로젝트 구조 및 자동 테스트

```text
callspeak/
├── Package.swift                 # macOS 네이티브 SwiftUI 앱 (Sources/MacTTSCore, Sources/MacTTSApp)
├── Tests/MacTTSCoreTests/        # macOS CoreAudio/AVSpeechSynthesizer 통합 테스트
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

## 개발자 및 라이선스

- **개발자**: 김태범 (TaeBeom Kim)
- **라이선스**: [LICENSE](LICENSE) — 개발자 사전 허가 후 사용·수정·공유 가능 (All Rights Reserved — Prior Permission Required)
