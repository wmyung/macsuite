# MacSuite

**Apple Silicon Mac을 위한 올인원 모듈형 메뉴바 유틸리티 — 초저지연 한영 전환(TailIME 완전 내장), SMC 배터리 80% 제한·열 보호·예약 충전, Apple Music 실행 차단, 노치 대응 메뉴바 정리, HiDPI/주사율 전환, 블루투스 이어폰 원클릭 연결·마이크 고정, Tailscale 퀵 패널·임시 파일 공유, 유튜브 다운로더, PDF 편집·파일 변환과 88개 모듈을 앱 하나로. 텔레메트리 없음. 구독 없음.**

[English](README.md) | **한국어**

[![Platform](https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon%20arm64-black)](https://github.com/wmyung/macsuite/releases/latest)
[![Runtime](https://img.shields.io/badge/runtime-native%20Swift%20%2F%20AppKit-orange)](#소스에서-직접-빌드)
[![Modules](https://img.shields.io/badge/modular%20hub-88%20tools-blue)](#주요-기능)
[![Privacy](https://img.shields.io/badge/telemetry-zero-brightgreen)](docs/PRIVACY.md)
[![License: GPL v3+](https://img.shields.io/badge/License-GPLv3%2B-yellow.svg)](./LICENSE)
[![Download](https://img.shields.io/badge/Release-v1.1.2-0071e3)](https://github.com/wmyung/macsuite/releases/tag/v1.1.2)

---

맥을 쓰다 보면 배터리 충전 제한(`battery`/`AlDente`), Apple Music 차단(`noTunes`), 메뉴바 정리(`Bartender`/`Ice`), 해상도·HiDPI 전환(`BetterDisplay`), 블루투스 이어폰 연결(`AirBuddy`), 한영 전환기(`TailIME`), 클립보드·창 스냅·시스템 모니터까지 유틸리티 6~10개를 따로 깔게 됩니다. 아이콘은 노치 뒤로 숨고, 백그라운드 프로세스와 유료 구독만 늘어납니다.

**MacSuite**는 이 모든 기능을 **Apple Silicon 네이티브 Swift 앱 1개, 메뉴바 아이콘 1개**로 통합했습니다. **설정 › 기능(Features)**에서 **쓰는 모듈만 켜서 설치**할 수 있어, 끈 모듈은 메모리와 백그라운드 리소스를 전혀 쓰지 않습니다.

---

## 설치파일 바로 다운로드 (`v1.1.2`)

Apple Silicon (`arm64`) · macOS 14 Sonoma 이상 · 한국어 포함 15개 언어 지원

| 설치파일 | 바로 다운로드 | 용량 | SHA-256 |
|---|---|---|---|
| **디스크 이미지 (권장)** | **[MacSuite-1.1.2.dmg](https://github.com/wmyung/macsuite/releases/download/v1.1.2/MacSuite-1.1.2.dmg)** | 24.0 MB | `179d6fc5dfd296dbc730ab94e1143f1dac736348279d7d7adcd6a744afdf5dc3` |
| **압축 파일 (`.zip`)** | **[MacSuite-1.1.2-arm64.zip](https://github.com/wmyung/macsuite/releases/download/v1.1.2/MacSuite-1.1.2-arm64.zip)** | 24.0 MB | `da9903dd1cc3f5c1a0d5697ab3bc4a47105b98be632b2b634e2b930f0dac568e` |
| **체크섬 파일** | **[SHA256SUMS.txt](https://github.com/wmyung/macsuite/releases/download/v1.1.2/SHA256SUMS.txt)** | 176 B | [v1.1.2 릴리스 노트 보기](https://github.com/wmyung/macsuite/releases/tag/v1.1.2) |

### 3단계 설치 방법
1. **[MacSuite-1.1.2.dmg](https://github.com/wmyung/macsuite/releases/download/v1.1.2/MacSuite-1.1.2.dmg)**를 내려받아 열고 **`MacSuite.app`을 `Applications(응용 프로그램)` 폴더로 드래그**합니다.
2. **MacSuite**를 실행하면 메뉴바 아이콘 하나로 바로 동작합니다.
3. `v1.1.2`부터는 메뉴 패널 하단의 **업데이트** 버튼으로 설정·키체인·macOS 권한을 유지한 채 제자리에서 바로 업데이트할 수 있습니다.

> **로컬 서명 오픈소스 빌드 안내:**
> 현재 배포 바이너리는 로컬 오픈소스 인증서(`MacSuite Local Signing`)로 서명되어 있으며 Apple 공증(notarization)은 적용되지 않았습니다. 최초 실행 시 macOS Gatekeeper 경고가 뜨면 `MacSuite.app`을 **`우클릭 → 열기`** 하거나 터미널에서 격리 속성을 한 번 해제해 주세요:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MacSuite.app
> ```
> 소스에서 직접 빌드하고 싶다면 [소스에서 직접 빌드](#소스에서-직접-빌드)를 참고하세요(전체 Xcode.app 불필요).

---

## 기존에 따로 쓰던 앱들을 어떻게 하나로 합쳤나요?

| 통합 영역 | 대체하는 기존 앱 | MacSuite 구현 방식 |
|---|---|---|
| **TailIME 완전 내장** | `TailIME.app`, `gksdud` 등 별도 한영 앱 | 별도 앱·추가 메뉴바 아이콘 없이 기본 내장 실행 + 앱별 자동 한영 전환 + 커서 옆 `가`/`A` 표시기 + Tailscale 원격 동기화 |
| **배터리 충전 제한 (SMC)** | `battery`, `AlDente` | `SMAppService` 특권 데몬 내장: 50~95% 상한, MagSafe LED 연동, **배터리 온도 열 보호**, **매일 예약 100% 충전**, **4단계 캘리브레이션** |
| **메뉴바 오거나이저** | `Bartender`, `Ice`, `Hidden Bar` | 권한 없는 기본 모드 + Enhanced 플로팅 팝업 바 + **노치 아이콘 간격 프리셋** + **디스플레이 구성별 자동 접기/펼치기** |
| **Apple Music 실행 차단** | `noTunes` | Always-Block 활성화 중 Apple Music / iTunes 실행을 자동 종료(이어폰 연결·미디어 키 자동 실행 및 수동 실행 포함, 사용 시 토글 해제 가능 / 손쉬운 사용 권한 불필요) |
| **디스플레이 HiDPI · 주사율** | `BetterDisplay` (해상도/Hz) | 외장·내장 모니터 HiDPI·해상도·주사율(Hz) 원클릭 전환 + **15초 자동 복구 안전장치** |
| **블루투스 이어폰 & 마이크 고정** | `AirBuddy`, `ToothFairy` | **AirPods 및 표준 블루투스 오디오(`Major Class 0x04`) 이어폰·헤드폰**(Sony·Bose·Galaxy Buds·Beats·Sennheiser 등) 원클릭 연결/해제 + **마이크 고정(SCO 음질 저하 완화)** |
| **Tailscale 퀵 패널 & 임시 파일 공유** | `tailscale status` / `funnel` | 피어 목록, IP 복사, SSH/화면 공유, Ping, Exit Node 전환 + **파일·폴더에 임시 HTTPS 주소(Funnel 공개 / Tailnet 전용, 만료·1회 다운로드·QR) 붙여 바로 공유** |
| **유튜브 다운로더 & PDF·파일 변환** | 웹 변환기, `yt-dlp`, PDF 툴 | 유튜브 영상(MP4)·음성(M4A/MP3/WAV) 다운로드(공식 `yt-dlp_macos` 원클릭 설치) + PDF 합치기·자르기·추출/삭제/회전·PDF↔이미지 + 이미지·DOCX/RTF/HTML/MD/PDF·CSV/JSON/TSV/PLIST·`ffmpeg` 파일 상호 변환 |
| **모듈형 유틸리티 허브 (88개)** | 각종 개별 유틸리티 | 앱별 볼륨 믹서, 팬 제어, 창 전환·스냅, 클립보드, 스니펫, 셸프, 스크린샷·녹화, Command Bar, Radial Menu, 클리너, 언인스톨러, Homebrew, Dynamic Island (미설치 모듈 리소스 0) |

---

## 개별 앱 조합과의 비교

| 항목 | **MacSuite** | 유료·무료 앱 6~10개 개별 설치 |
|---|---|---|
| **비용 / 라이선스** | **무료, GPL-3.0-or-later** | 다수 앱 별도 구매 또는 구독 |
| **메뉴바 차지** | **아이콘 1개** (통합 패널 + 퀵 스트립) | 아이콘 6~10개 (노치 뒤 가림) |
| **안 쓰는 기능 리소스** | **0** (모듈별 설치/해제) | 앱마다 백그라운드 프로세스 상주 |
| **초저지연 한영 전환 + 앱별 자동 전환 + 커서 `가`/`A`** | ✅ 기본 내장 | ❌ 별도 앱 설치 필요 |
| **Tailscale 원격 한영 동기화 (Mac ↔ Mac / Windows)** | ✅ 기본 내장 (`Curve25519` + `HMAC-SHA256`) | ❌ 별도 앱 설치 필요 |
| **SMC 배터리 상한 + 열 보호 + 예약 100% + 캘리브레이션** | ✅ 내장 Apple Silicon SMC 데몬 | 💰 대부분 Pro 유료 기능 |
| **노치 아이콘 간격 + Enhanced 플로팅 바 + 모니터 규칙** | ✅ 기본 내장 | 💰 별도 유료 메뉴바 앱 |
| **HiDPI/Hz 전환 + 15초 자동 복구** | ✅ 기본 내장 | 💰 별도 디스플레이 앱 |
| **AirPods + Sony·Bose·Galaxy Buds 등 이어폰 연결 & 마이크 고정** | ✅ 표준 블루투스 오디오(`0x04`) 기기 지원 | ⚠️ AirPods 전용이거나 유료 |
| **Apple Music 실행 차단 (`noTunes`)** | ✅ 기본 내장 (권한 불필요, 토글 가능) | 별도 상주 앱 필요 |
| **Tailscale 피어 · SSH · VNC · Exit Node 퀵 패널** | ✅ 기본 내장 | 별도 CLI/앱 필요 |
| **텔레메트리 / 계정 로그인** | ❌ **없음 (로컬 우선, 텔레메트리 0)** | 앱별 상이 |

---

## 주요 기능

### 1. `TailIME` 완전 내장 (초저지연 한영 전환 · 앱별 자동 전환 · Tailscale 원격 동기화)
- 별도 `TailIME.app`을 띄우지 않고 MacSuite 내부에서 기본 동작하며, 기존 단독 `TailIME.app`이 켜져 있으면 설정에서 원클릭으로 종료·전환할 수 있습니다.
- `CGEventTap` + FIFO `HoldGate` 기반 `keyDown` 즉시 전환 및 macOS 26+ `TextInputSwitcher` 자동 웜업을 지원하며, 기존 Karabiner·macOS 단축키 설정은 건드리지 않습니다.
- **앱별 자동 한영 전환 & 기억**: 터미널·IDE에서는 영문, 메신저에서는 한글로 자동 전환하거나 앱별 마지막 입력 언어를 기억합니다.
- **커서 옆 `가`/`A` 표시기**: 한영 전환 시 텍스트 커서 옆에 0.6초간 반투명 미니 배지를 표시합니다.
- **Tailscale 원격 동기화**: WireGuard로 암호화된 Tailscale 터널 위에서 6자리 SAS 페어링 + `Curve25519` 키 합의 + `HMAC-SHA256` 인증 UDP 패킷으로 원격 Mac 및 Windows와 한영 상태를 동기화합니다.

### 2. 배터리 충전 제한 (Apple Silicon SMC)
- `SMAppService` 특권 데몬(`com.wmyung.macsuite.battery-limit`)을 내장해 **50~95% 충전 제한**, 히스테리시스, **MagSafe LED 연동(`ACLC`)**을 지원합니다.
- **열 보호(Heat Protection)**: SMC 배터리 온도 센서(`TB0T`/`TB1T`/`TB2T`)를 감시해 설정 온도 이상이 되면 충전을 일시 정지하고 2°C 하강 시 재개하며, 이미 열 보호로 일시 정지된 상태에서 센서 읽기에 실패하면 조기 재개를 막고 일시 정지 상태를 유지합니다.
- **매일 예약 100% 충전(Scheduled Top-Up)** 및 **4단계 캘리브레이션 모드**(먼저 100% 충전 → 15% 하한 방전 → 100% 완충 → 1시간 유지 → 제한 복귀)와 슬립 안전 보호, 타 배터리 앱 충돌 감지를 제공합니다.

### 3. 메뉴바 오거나이저 (노치 맥북 최적화)
- **기본 모드(권한 불필요)**: 구분선 접기/펼치기, 항상 숨김 섹션, 자동 숨김 타이머, 전역 단축키.
- **Enhanced 모드**: `AXExtrasMenuBar` 기반 플로팅 팝업 바로 숨겨진 아이콘을 노치 아래에 깔끔하게 표시.
- **노치 간격 프리셋 & 디스플레이 규칙**: `NSStatusItemSpacing` 간격 프리셋(기본 / Compact / Tight)과 내장 단독·외장 모니터 연결별 자동 접기/펼치기 규칙을 지원합니다.

### 4. 디스플레이 해상도 · HiDPI · 주사율(Hz) 전환
- 메뉴 패널과 설정에서 내장·외장 디스플레이의 HiDPI·표준 해상도와 주사율(Hz)을 바로 전환할 수 있습니다.
- 먼저 세션 임시 적용(`.forSession`) 후 **15초 안에 ‘유지’를 누르지 않으면 이전 해상도로 자동 복구**되어 블랙아웃 위험을 막습니다.

### 5. 블루투스 이어폰 원클릭 연결 & 마이크 고정
- **AirPods뿐만 아니라 Sony, Bose, Galaxy Buds, Beats, Sennheiser, Marshall 등 표준 블루투스 오디오(`Major Class 0x04`) 이어폰·헤드폰**을 자동 인식(키보드·마우스 제외)해 메뉴 패널에서 원클릭으로 연결/해제 및 오디오 출력을 전환합니다.
- **마이크 고정(Mic Lock)**: 블루투스 이어폰이 연결돼도 시스템 기본 입력을 Mac 내장(또는 지정한 비-블루투스) 마이크로 자동 고정해, 음악·영상 감상이나 통화 대기 중 SCO 저음질 모드로 전환되는 현상을 줄여 줍니다.

### 6. Tailscale 퀵 패널 · 임시 파일 공유 & Apple Music 차단 (`noTunes`)
- **Tailscale 임시 파일 공유**: 파일이나 폴더를 끌어다 놓으면 128비트 랜덤 토큰이 붙은 **임시 HTTPS 다운로드 주소**를 생성해 클립보드에 복사합니다. **외부 사람 포함 공개(`Tailscale Funnel`)** 또는 **내 Tailnet 전용(`Tailscale Serve`)**, 자동 만료(15분/1시간/6시간/24시간), 1회 다운로드 후 자동 만료, QR 코드, 메신저 미리보기 봇 차단, 기존 Tailscale Serve 포트를 절대 건드리지 않는 비파괴 포트 격리를 지원합니다.
- **Tailscale 퀵 패널**: Tailnet 기기 온라인 상태 확인, IP 원클릭 복사, SSH(`ssh://`, IPv4·IPv6 브래킷 지원), 화면 공유(`vnc://`), 빠른 Ping, **Exit Node 전환**을 셸 호출 없이 안전하게 실행합니다.
- **Apple Music 차단**: Always-Block 활성화 중에는 손쉬운 사용 권한 없이도 Apple Music / iTunes 실행을 즉시 종료합니다.

### 7. 유튜브 다운로더 & PDF 편집 · 주요 파일 상호 변환
- **유튜브 다운로더**: 유튜브 주소를 붙여넣으면 영상(MP4: 최고 화질/4K/1080p/720p/480p) 또는 음성(M4A/MP3/WAV)을 저장합니다. 공식 `yt-dlp_macos` 바이너리를 SHA-256 검증 후 원클릭으로 설치·갱신하며 셸 호출 없이 안전하게 실행합니다.
- **PDF 편집 · 파일 변환**: `PDFKit` 네이티브 PDF 합치기, N페이지씩 분할, 페이지 범위 추출·삭제·회전, PDF ↔ PNG/JPEG 변환과 더불어 이미지(PNG/JPEG/HEIC/TIFF/BMP/PDF), 문서(DOCX/RTF/HTML/Markdown/TXT ↔ PDF), 데이터(CSV/TSV/JSON/PLIST), 오디오/비디오(`ffmpeg`) 파일 일괄 변환을 지원합니다.

### 8. 모듈형 유틸리티 허브 (총 88개 모듈) & 안전한 삭제·복구
- 앱별 볼륨 믹서, 시스템 모니터, SMC 팬 제어, 창 전환기·창 스냅, Dock 미리보기, 클립보드 히스토리, 텍스트 스니펫, 파일 셸프, 스크린샷·화면 녹화, Command Bar, Radial Menu, 클리너, 앱 제거기, Homebrew 관리, Keep Awake, Dynamic Island 등 88개 모듈을 원하는 것만 켜서 사용할 수 있습니다.
- **한영키·시스템 상태 자동 복구**: 강제 종료(`kill -9`), 실행 중 앱 휴지통 이동, 또는 완전 제거 시 커널 파이프 HID 복구 가드와 번들 삭제 감시기가 MacSuite가 설정한 키보드 HID 리매핑, Tailscale 공유 마운트, 메뉴바 간격, SMC 배터리·팬 상태, 로그인 항목, 키체인 항목을 자동으로 원복합니다.

---

## 소스에서 직접 빌드

Apple Silicon (`arm64`) Mac, macOS 14 이상, **Xcode Command Line Tools**(`xcode-select --install`)만 있으면 됩니다(전체 Xcode.app 불필요).

```bash
git clone https://github.com/wmyung/macsuite.git
cd macsuite

./build.sh --install          # 릴리스 빌드, 로컬 서명 후 /Applications/MacSuite.app 설치
./Tools/make-dmg.sh           # dist/ 폴더에 DMG 설치파일 생성
./build.sh --dev --install    # 격리된 개발자 앱(com.wmyung.macsuite.dev) 빌드·설치
./build.sh --test             # 전체 자동화 테스트 실행
```

---

## 권한 · 개인정보 · 깔끔한 제거

- **개인정보**: 로컬 우선, 텔레메트리·분석·계정 요구 없음(앱 업데이트 확인, 선택적 가사 조회, Homebrew 조회 등 사용자가 쓰는 선택 기능만 외부 요청을 수행합니다). 기능별 권한 목록은 [docs/PERMISSIONS.md](docs/PERMISSIONS.md), 개인정보 안내 및 문제 해결은 [docs/PRIVACY.md](docs/PRIVACY.md)와 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)를 참고하세요.
- **완전 제거**: 앱 내 **설정 › 고급 › 제거(Uninstall)** 또는 `./Tools/uninstall.sh` 실행 시 배터리 충전·팬 제어를 정상 상태로 복구하고, `SMAppService` 데몬 등록 해제, TCC 권한 초기화, 설정 파일 정리까지 한 번에 처리합니다.

---

## 관련 프로젝트

- **[wmyung/tailime](https://github.com/wmyung/tailime)** — macOS·Windows용 단독 한영 전환기(MIT). MacSuite에는 macOS용 TailIME이 완전 내장되어 있으며, Windows PC와 Mac ↔ Windows 원격 한영 동기화를 쓰려면 Windows 쪽에 `TailIME`을 설치하세요.
- **[wmyung/memento](https://github.com/wmyung/memento)** — 로컬 우선 AI 에이전트 메모리 시스템(SQLite 팩트 스토어 + Git/Markdown 위키 + 키워드 브리지).

---

## 라이선스 · 저작권 · 상표 고지

MacSuite는 **[GNU GPL v3 or later](LICENSE)** 라이선스의 자유 소프트웨어이며 **어떠한 보증도 제공하지 않습니다(NO WARRANTY)**.

전체 저작권 고지, 서드파티 출처(`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT) 및 독립 상표 분리 내용은 [NOTICE](NOTICE)와 [TRADEMARKS.md](TRADEMARKS.md)를 참고하세요. MacSuite는 독립 포크 프로젝트이며 Vorssaint, Apple, Tailscale과 제휴하거나 공식 후원을 받지 않습니다.
