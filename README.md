# CallSpeak — 범용 통화 지원 macOS 음성 읽기 앱

macOS에서 사용자가 입력하거나 붙여 넣은 한국어·영어 문장을 macOS 기본 음성 합성(`AVSpeechSynthesizer`)으로 자연스럽게 읽고, **내 스피커 미리 듣기** 또는 **가상 오디오 장치(BlackHole 2ch)를 통한 통화 앱 마이크 입력 전달**을 지원하는 네이티브 SwiftUI macOS 앱입니다. (macOS 13+, Intel `x86_64` 및 Apple Silicon `arm64` 빌드 지원)

---

## 1. 핵심 기능 및 개인정보 보호

- **완전 로컬 오프라인 기본 처리**: `AVSpeechSynthesizer`와 Core Audio / `AVAudioEngine`만 사용하며 인터넷 연결, 유료 API, 외부 AI 서버 전송을 사용하지 않습니다.
- **개인정보 보호**:
  - 통화 녹음, 음성 인식, 외부 전송 기능 없음
  - 입력창에 적은 문장은 디스크나 로그에 기록하지 않음
  - **자주 쓰는 문장**은 사용자가 명시적으로 저장한 항목만 로컬(`UserDefaults`)에 보관
- **출력 모드 3종**:
  1. **내 스피커로 미리 듣기**: 내 스피커·헤드폰으로만 재생(통화로 전달되지 않음)
  2. **통화 전달 (TTS 전용)**: 실제 마이크를 제외하고 TTS 음성만 가상 오디오 장치로 전송
  3. **통화 전달 (마이크 + TTS 혼합)**: 실제 물리 마이크와 TTS를 혼합해 가상 오디오 장치로 전송(모니터링 시에는 TTS만 스피커로 출력해 자기 마이크 에코 방지)
- **안전 보호 기능**:
  - 재생 중 다시 시작해도 겹치지 않도록 세대 토큰으로 이전 재생 즉시 취소
  - 긴 문장 자동 구간 분할, 재생 대기열 및 **대기열 전체 취소**
  - 오디오 장치 연결 해제·변경 시 자동 감지 및 안전한 재생 중단
  - 오디오 루프 방지 가드(동일 입출력 장치 차단, 가상 장치의 마이크 입력 선택 차단, 시스템 기본 출력 루프 경고, 내장 스피커+내장 마이크 하울링 경고)
  - 앱 종료 시 모든 음성 합성 및 오디오 엔진 즉시 중단

---

## 2. 빌드 및 실행 방법

### 요구 사항
- macOS 13.0 이상
- Xcode Command Line Tools (Swift 5.10+)

### 원스텝 통합 설치 (앱 + BlackHole 2ch 한 번에 설치)
```sh
git clone https://github.com/samheuk7/callspeak.git
cd callspeak
./scripts/install-macos.sh
```
> `install-macos.sh`가 `CallSpeak.app` 빌드·`/Applications` 설치·`BlackHole 2ch` 가상 마이크 설치 및 `coreaudiod` 재시작까지 한 번에 처리합니다.

### 수동 빌드 및 실행
```sh
./scripts/build-app.sh
open "./build/CallSpeak.app"
```
`/Applications` 폴더에 직접 복사하려면:
```sh
ditto "./build/CallSpeak.app" "/Applications/CallSpeak.app"
```

### 자동 테스트 실행
```sh
swift test
```

---

## 3. 한국어 음성 확인 및 추가 방법 (오프라인 vs 다운로드 구분)

- **기본 내장 오프라인 음성**: macOS 기본 내장 음성(`Yuna (ko-KR)`, `Samantha (en-US)` 등)으로 **인터넷 없이 즉시 사용**할 수 있습니다.
- **고품질(향상됨/프리미엄) 음성 추가**: 최초 1회 다운로드가 필요하며, 다운로드 완료 후에는 **완전 오프라인**으로 더 자연스럽게 읽을 수 있습니다.

**추가 절차:**
1. macOS **시스템 설정 → 손쉬운 사용 → 읽기 및 말하기**(구버전은 **말하기 콘텐츠**)로 이동합니다.
2. **시스템 음성** 오른쪽의 정보(`i`) 또는 **음성 관리…** 를 클릭합니다.
3. `한국어`를 검색해 **유나(향상됨)** 또는 **소라(프리미엄)** 등의 다운로드 버튼을 누릅니다.
4. 다운로드 완료 후 **CallSpeak** 우측 상단의 **새로고침**(`Command + R`)을 누르면 목록에 즉시 반영됩니다.

---

## 4. 가상 오디오 장치(BlackHole 2ch) 설치 및 설정

통화 앱으로 TTS 음성을 전달하려면 양방향 가상 오디오 루프백 드라이버인 **BlackHole 2ch** 설치가 필요합니다.

### 선정 사유
- **프로젝트**: `ExistentialAudio/BlackHole` (오픈소스, **GNU GPL v3.0**)
- **호환성**: Intel (`x86_64`) 및 Apple Silicon (`arm64`) 유니버설 바이너리 공식 지원, 최신 macOS 대응
- **장점**: 별도 앱 전용 플러그인 없이 표준 macOS Core Audio HAL 장치로 동작하므로 FaceTime·화상회의·브라우저 통화 전반에서 범용 마이크로 선택 가능

### 설치 방법 (관리자 권한 필요)
- **방법 A — Homebrew로 설치**:
  ```sh
  brew install blackhole-2ch
  ```
- **방법 B — 공식 설치 파일(`.pkg`)**:
  GitHub `ExistentialAudio/BlackHole` 릴리스 또는 공식 사이트에서 **BlackHole 2ch** `.pkg`를 내려받아 설치합니다.
- **설치 직후 장치 활성화**:
  - BlackHole은 앱 아이콘이 없는 Core Audio 드라이버입니다.
  - 설치 직후 장치 목록에 보이지 않으면 터미널에서 `sudo killall -9 coreaudiod`를 실행하거나 Mac을 재시동한 뒤 **CallSpeak**에서 **새로고침(`Command + R`)** 을 누르세요.

### 오디오 루프(상대방 음성 재유입·하울링) 방지 설정
1. **macOS 시스템 기본 출력**과 **사운드 효과 출력**은 항상 **MacBook 스피커** 또는 **헤드폰**으로 유지합니다. (`BlackHole 2ch`를 시스템 기본 출력으로 지정하지 마세요.)
2. 통화 앱의 **스피커(출력)** 는 내 스피커/헤드폰으로, **마이크(입력)** 만 `BlackHole 2ch`로 지정합니다.
3. **마이크 + TTS 혼합 모드**와 **내게도 들려주기(모니터링)** 를 함께 사용할 때는 이어폰/헤드폰 사용을 권장합니다.

---

## 5. 통화 앱별 연결 방법

| 구분 | 대상 앱 / 서비스 | 오디오 입력 선택 방식 | 연결 방법 및 주의 사항 |
| --- | --- | --- | --- |
| **FaceTime** | FaceTime 음성·영상 통화 | 앱 상단 메뉴바 **비디오 → 마이크** 선택 | 메뉴바 **비디오 → BlackHole 2ch** 선택. 제어 센터의 **마이크 모드**는 **표준(Standard)** 권장(`음성 분리`는 합성 음성을 잡음으로 억제할 수 있음). |
| **Mac 일반 전화 연동** | iPhone 셀룰러 통화 연동 (Continuity Calling) | macOS **시스템 설정 → 사운드 → 입력** 장치 연동 | **시스템 설정 → 사운드 → 입력**을 `BlackHole 2ch`로 설정(출력은 스피커/헤드폰 유지). *(iPhone 단말 자체 앱 내부 오디오 직접 제어는 미지원)* |
| **데스크톱 통화 앱** | Zoom, Discord, Webex, KakaoTalk, Telegram, Teams, Slack | 앱 내 오디오/음성 설정에서 입력·출력 독립 선택 | 앱 설정 → 마이크: `BlackHole 2ch`, 스피커: 내 스피커/헤드폰. 노이즈 억제 기능이 TTS 시작 음절을 자르면 노이즈 억제를 낮음/끔으로 조정. |
| **브라우저 통화** | Google Meet, Discord Web, Teams Web (Chrome / Safari) | WebRTC(`getUserMedia`)로 마이크 권한 허용 후 장치 선택 | 통화 UI 오디오 설정에서 `BlackHole 2ch` 선택. Chrome은 주소창 왼쪽 권한 아이콘에서도 입력 장치 즉시 변경 가능. |

> **가상 장치를 직접 선택할 수 없는 앱의 대체 방법:** 앱 자체에 마이크 선택 메뉴가 없는 경우 **시스템 설정 → 사운드 → 입력**을 일시적으로 `BlackHole 2ch`로 지정하면 시스템 기본 마이크를 사용하는 앱에도 TTS 음성을 전달할 수 있습니다(출력은 반드시 스피커/헤드폰으로 유지).

---

## 6. 키보드 단축키

| 단축키 | 동작 |
| --- | --- |
| `Command + Return` | 읽기 시작 (선택된 모드에 따라 로컬 또는 통화 전달) |
| `Command + Option + Return` | 내 스피커로 미리 듣기 |
| `Command + Shift + Return` | 재생 대기열에 추가 |
| `Command + P` | 일시 정지 / 이어 읽기 |
| `Command + .` | 즉시 정지 |
| `Command + Shift + .` | 대기열 전체 취소 및 정지 |
| `Command + 1` ~ `Command + 9` | 저장된 자주 쓰는 문장 1~9번 즉시 읽기 |
| `Command + R` | 음성 및 오디오 장치 새로고침 |
| `Command + ,` | 설정 패널 펼치기 / 접기 |
| `Command + Shift + /` | 설치·연결 안내 열기 |

---

## 7. 크로스플랫폼 로드맵 (macOS · Windows · Linux)

- **macOS (완료)**: 네이티브 SwiftUI + `AVSpeechSynthesizer` + Core Audio (`BlackHole 2ch` 원스텝 통합 설치 지원)
- **Linux (예정)**: PipeWire / PulseAudio 내장 가상 마이크 자동 생성(별도 드라이버 설치 불필요) + 로컬 TTS
- **Windows (예정)**: Windows SAPI / OneCore 로컬 TTS + WASAPI 가상 마이크(`VB-Cable` 원스텝 통합 설치 지원)

---

## 개발자 및 라이선스

- **개발자**: 김태범 (TaeBeom Kim)
- **라이선스**: [MIT License](LICENSE)
