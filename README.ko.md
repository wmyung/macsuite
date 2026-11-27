# MacSuite

**Apple Silicon Mac을 위한 올인원 모듈형 메뉴바 유틸리티 — 초저지연 한영 전환(TailIME 완전 내장), 메뉴바 AI 토큰·한도 게이지(Claude/Codex/Cursor/OpenCode/Copilot), 카라비너 없는 단축키·키보드별 키 변경, 로지옵션 없는 범용 마우스·블루투스 컨트롤러·엄지 휠 확대, Rectangle 호환 18종 창 제어, 미리보기 PDF 페이지 편집·범용 파일 변환, 3D 지구본 전세계 라디오, SMC 배터리 제한, Apple Music 차단, 노치 대응 메뉴바 정리, HiDPI/주사율 전환, 블루투스 이어폰·마이크 고정, Tailscale 퀵 패널·무제한 임시 파일 공유, 유튜브 다운로더까지 92개 모듈을 앱 하나로. 텔레메트리 없음. 구독 없음.**

[English](README.md) | **한국어**

[![Platform](https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon%20arm64-black)](https://github.com/wmyung/macsuite/releases/latest)
[![Runtime](https://img.shields.io/badge/runtime-native%20Swift%20%2F%20AppKit-orange)](#소스에서-직접-빌드)
[![Modules](https://img.shields.io/badge/modular%20hub-92%20tools-blue)](#주요-기능-상세-안내)
[![Privacy](https://img.shields.io/badge/telemetry-zero-brightgreen)](docs/PRIVACY.md)
[![License: GPL v3+](https://img.shields.io/badge/License-GPLv3%2B-yellow.svg)](./LICENSE)
[![Download](https://img.shields.io/badge/Release-v1.2.0-0071e3)](https://github.com/wmyung/macsuite/releases/tag/v1.2.0)

---

맥을 쾌적하게 세팅하려면 보통 유틸리티 앱을 10~15개씩 따로 설치하게 됩니다. `Karabiner-Elements`, `Logi Options+`, `Rectangle`, `CodexBar`, `AlDente`, `Bartender`/`Ice`, `BetterDisplay`, `AirBuddy`, `noTunes`, `AltTab`, `Maccy`, `Dropover`, `Stats`, `AppCleaner`, `TailIME`, PDF 편집기, 유튜브 다운로더까지—각각 메뉴바 아이콘을 차지하고, 백그라운드 데몬을 띄우고, 별도 권한과 유료 구독을 요구합니다.

**MacSuite**는 이 모든 기능을 **Apple Silicon 네이티브 Swift/AppKit 앱 1개**로 통합했습니다. **설정 › 기능(Features)** 허브에서 **필요한 모듈만 켜서 설치**할 수 있어, 꺼 둔 모듈은 백그라운드 서비스도 메모리도 전혀 사용하지 않습니다.

---

## 설치파일 바로 다운로드 (`v1.2.0`)

Apple Silicon (`arm64`) · macOS 14 Sonoma 이상 · 한국어 포함 15개 언어 지원

| 설치파일 | 바로 다운로드 | 용량 | SHA-256 |
|---|---|---|---|
| **디스크 이미지 (권장)** | **[MacSuite-1.2.0.dmg](https://github.com/wmyung/macsuite/releases/download/v1.2.0/MacSuite-1.2.0.dmg)** | `24.9 MB` | `224cef9e26d092b9602d5a89cfe3d65a555773e990c3e3fb2ad20a18d2044284` |
| **압축 파일 (`.zip`)** | **[MacSuite-1.2.0-arm64.zip](https://github.com/wmyung/macsuite/releases/download/v1.2.0/MacSuite-1.2.0-arm64.zip)** | `24.9 MB` | `b29079bfbfb86124210ed54c30d32e0321ad3a80576687f6e7dafe1f58c24fde` |
| **체크섬 파일** | **[SHA256SUMS.txt](https://github.com/wmyung/macsuite/releases/download/v1.2.0/SHA256SUMS.txt)** | `176 B` | [v1.2.0 릴리스 노트 보기](https://github.com/wmyung/macsuite/releases/tag/v1.2.0) |

### 3단계 설치 및 제자리 업데이트
1. **[MacSuite-1.2.0.dmg](https://github.com/wmyung/macsuite/releases/download/v1.2.0/MacSuite-1.2.0.dmg)**를 내려받아 열고 **`MacSuite.app`을 `Applications(응용 프로그램)` 폴더로 드래그**합니다.
2. **MacSuite**를 실행하면 메뉴바에서 바로 동작하며 Dock을 차지하지 않습니다.
3. 설치 이후에는 메뉴 패널 하단의 **업데이트** 버튼으로 설정·키체인·macOS 권한을 유지한 채 제자리에서 최신 버전으로 업데이트할 수 있습니다.

> **로컬 서명 오픈소스 빌드 안내:**
> 배포 바이너리는 로컬 오픈소스 인증서(`MacSuite Local Signing`)로 서명되어 있으며 Apple 공증(notarization)은 적용되지 않았습니다. 최초 실행 시 macOS Gatekeeper 경고가 뜨면 `MacSuite.app`을 **`우클릭 → 열기`** 하거나 터미널에서 격리 속성을 한 번 해제해 주세요:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MacSuite.app
> ```
> 소스에서 직접 빌드하고 싶다면 [소스에서 직접 빌드](#소스에서-직접-빌드)를 참고하세요(전체 Xcode.app 불필요).

---

## 어떤 앱들을 대체할 수 있나요?

| 기능 영역 | 대체하는 기존 앱 | MacSuite 구현 방식 및 범위 |
|---|---|---|
| **메뉴바 AI 토큰 · 한도 게이지** | `CodexBar`, `ClaudeBar` | **Dynamic Island 없이도 독립 실행**: Claude·Codex·Cursor·OpenCode·GitHub Copilot 세션(5h)/주간(7d) 이중 게이지 바, 퍼센트·토큰·비용·리셋 카운트다운 팝오버 |
| **단축키 · 키보드별 키 변경 · 한영키** | `Karabiner-Elements` *(일반 설정)* | 앱·폴더·창 전역 단축키(`optional: any`), Home/End 줄 이동, 키보드별 `IOHIDServiceClient` 멀티 키 변경(`Fn / Globe`, 좌우 모디파이어, Caps Lock, `\→⌦`, F13~F20), 원클릭 한영키 프리셋, 읽기 전용 `karabiner.json` 미리보기 가져오기 *(가상 드라이버 기반 복합 레이어/동시누름 규칙 제외)* |
| **범용 마우스 · 블루투스 컨트롤러** | `Logi Options+`, `BetterMouse`, `LinearMouse` *(버튼·휠)* | 가운데 클릭(버튼 2)·버튼 3~31·범용 블루투스/USB HID 컨트롤러·Logitech HID++ 2.0 유저스페이스(Logi Bolt/USB), 버튼으로 **18종 창 배치 직접 실행**, **누른 채 드래그로 창 이동/크기 조절**, **엄지 휠 연속 문서·웹 확대/축소** |
| **18종 창 배치 · 스냅 제어** | `Rectangle`, `Magnet`, `Moom` | `높이 최대화`, `작게`, `크게`, `거의 최대화`, `복원`, 절반/4분할/3분할/6분할/모니터 이동 등 18종+ 전체 내장, 원클릭 Rectangle 프리셋, 읽기 전용 `com.knollsoft.Rectangle.plist` 가져오기, 가장자리 드래그 스냅 |
| **미리보기 PDF 편집 · 파일 변환** | `PDFgear`, `Smallpdf`, `iLovePDF`, `Permute` *(기본)* | **페이지 썸네일 그리드에서 드래그 순서 변경·회전·복제·삭제·다중 PDF 삽입·40단계 실행 취소/다시 실행**, 합치기/분할/PDF↔이미지, 이미지·DOCX/RTF/HTML/MD/PDF·CSV/JSON/TSV/PLIST·`ffmpeg` 로컬 일괄 변환 |
| **3D 지구본 전세계 라디오** | `Radio Garden`, 웹 라디오 앱 | Natural Earth 3D 지구본, Radio Browser HTTPS 방송국, 도시 클러스터링, 한국어/영어 국가·장르 검색, 즐겨찾기, 랜덤 도시 점프, 수면 타이머, 백그라운드 `AVPlayer` 스트리밍 |
| **Tailscale 임시 파일 공유 & 퀵 패널** | `tailscale serve/funnel` CLI, 임시 파일 공유 웹 | **설정 › 파일 › 임시 파일 공유**에서 드래그&드롭으로 **최대 30일·무제한(수동 중지 전까지)** HTTPS 임시 공유 링크(Funnel 공개 / Tailnet 전용, 1회 다운로드, QR) + 피어 IP/SSH/VNC/Ping/Exit Node |
| **유튜브 영상 · 음성 다운로더** | `Downie`, `yt-dlp` CLI 래퍼 | 유튜브 URL로 MP4 영상(최고/4K/1080p/720p/480p)·오디오(M4A/MP3/WAV) 저장, 공식 `yt-dlp_macos` SHA-256 검증 원클릭 설치 |
| **초저지연 한영 전환 & 원격 동기화** | `TailIME.app`, `gksdud`, `Input Source Pro` | 별도 앱 없이 기본 내장, `keyDown` 즉시 전환, 앱별 자동 한영 전환·기억, 커서 옆 `가`/`A` 표시기, Tailscale Mac ↔ Mac/Windows 암호화 원격 동기화 |
| **배터리 충전 제한 (SMC)** | `AlDente Pro`, `battery` CLI | `SMAppService` 특권 데몬 내장: 50~95% 상한, MagSafe LED 연동, 배터리 온도 **열 보호**, **매일 예약 100% 충전**, **4단계 캘리브레이션** |
| **메뉴바 오거나이저 (노치 대응)** | `Bartender`, `Ice`, `Hidden Bar` | 권한 없는 기본 모드 + Enhanced 플로팅 팝업 바 + 노치 아이콘 간격 프리셋 + 내장/외장 모니터별 자동 접기/펼치기 |
| **디스플레이 HiDPI · 주사율** | `BetterDisplay` *(해상도/Hz 기본)* | 내장·외장 디스플레이 HiDPI·표준 해상도·주사율(Hz) 원클릭 전환 + **15초 자동 복구 안전장치** |
| **블루투스 이어폰 & 마이크 고정** | `AirBuddy`, `ToothFairy` | AirPods 및 Sony·Bose·Galaxy Buds·Beats 등 표준 블루투스 오디오(`0x04`) 원클릭 연결/해제 + **마이크 고정(SCO 음질 저하 완화)** |
| **Apple Music 실행 차단** | `noTunes` | Always-Block 활성화 중 Apple Music / iTunes 실행 즉시 종료(손쉬운 사용 권한 불필요) |
| **창 전환 · Dock · 클립보드 · 셸프** | `AltTab`, `DockDoor`, `Maccy`, `Dropover` | 썸네일 창 전환기, Dock 창 미리보기, 클립보드 히스토리·서식 없는 붙여넣기, 텍스트 스니펫, 드래그 파일 셸프 |
| **볼륨 믹서 · 모니터 · 팬 · 정리** | `SoundSource`, `iStat Menus`/`Stats`, `Macs Fan Control`, `AppCleaner`, `Amphetamine`, `CleanShot X`*(기본)*, `Boring.Notch` | 앱별 볼륨 믹서, 메뉴바 CPU/GPU/RAM/네트워크/디스크/전력 모니터, SMC 팬 곡선 제어, 스크린샷·OCR·화면 녹화/GIF, Command Bar, Radial Menu, 클리너, 앱 제거기, Homebrew 관리, Keep Awake, Dynamic Island |

---

## 개별 앱 10~15개 조합과의 비교

| 항목 | **MacSuite (`v1.2.0`)** | 개별 유료·무료 유틸리티 조합 |
|---|---|---|
| **비용 / 라이선스** | **무료, GNU GPL-3.0-or-later** | 유료 앱 다수 구매 및 월간 구독 |
| **메뉴바 혼잡도** | **통합 패널 + 선택적 AI 토큰 바** | 아이콘 10개 이상이 노치 뒤로 숨음 |
| **안 쓰는 기능 리소스** | **0** (모듈별 설치/해제 시 미로드) | 앱마다 상주 프로세스·데몬 실행 |
| **키보드·마우스·창 제어 연계** | **공통 동작 엔진으로 직접 연결** (버튼 → 창 배치/드래그) | Karabiner ↔ Logi Options ↔ Rectangle 3중 단축키 우회 |
| **앱 삭제·강제 종료 시 복구** | **커널 파이프 HID 가드 + 번들 삭제 감시 + 자동 원복** | 한영키·HID·공유 포트가 꼬인 채 남는 경우 빈번 |
| **텔레메트리 / 클라우드 강제** | **없음 (로컬 우선, 계정 불필요)** | 벤더별 로그인·분석 수집 상이 |

---

## 주요 기능 상세 안내

### 1. 메뉴바 AI 토큰 · 한도 게이지 (`설정 › 도구 › AI 토큰 바`) — *v1.2.0 신규*
- **Dynamic Island 없이도 독립 실행**되는 `CodexBar` / `ClaudeBar` 스타일의 실시간 메뉴바 상태 표시기입니다.
- **지원 프로바이더**: Claude, Codex, Cursor, OpenCode, GitHub Copilot의 로컬 세션 로그와 계정 한도 정보를 자동 집계합니다.
- **4가지 메뉴바 표시 스타일**:
  - **이중 게이지 바(`bars`)**: 프로바이더별 세션(5h) 상단 바 + 주간(7d) 하단 바를 색상 단계(녹색 / 주황 65%+ / 빨강 85%+)로 표시
  - **퍼센트(`percent`)**: `CL 72% · CX 88%` 형태로 남은 양 또는 사용량 표시
  - **오늘 토큰/비용(`tokens`)**: 오늘 누적 토큰 수와 추정 API 비용 표시
  - **압축 카운트다운(`compact`)**: 가장 한도에 가까운 프로바이더의 퍼센트와 리셋 남은 시간(`2h14m`) 표시
- 메뉴바 항목을 클릭하면 **오늘 / 7일 / 30일** 탭, 프로바이더별 세션·주간 게이지, 주요 모델별 토큰/비용, 실시간 작업 중인 세션 수를 팝오버로 확인할 수 있습니다.

### 2. 미리보기 페이지 단위 PDF 편집기 & 범용 파일 변환 (`설정 › 도구 › PDF 편집 · 파일 변환`) — *v1.2.0 확장*
- **페이지 미리보기 비주얼 편집(기본 탭)**:
  - PDF를 끌어다 놓으면 각 페이지를 썸네일 그리드로 비동기 렌더링해 한눈에 보면서 편집합니다.
  - **드래그&드롭 순서 변경**, 좌/우 이동, 시계/반시계 90° 회전, 페이지 복제, 페이지 삭제, 순서 뒤집기, 다중 선택 일괄 회전·삭제·선택 페이지만 추출을 지원합니다.
  - **다른 PDF 페이지 추가 삽입**으로 여러 PDF의 페이지를 시각적으로 섞어 배치할 수 있으며, **최대 40단계 실행 취소(Undo)/다시 실행(Redo)**과 원본 파일을 건드리지 않는 새 파일 저장을 제공합니다.
- **PDF 도구 & 범용 로컬 파일 변환**:
  - 다중 PDF 합치기, N페이지씩 분할, 페이지 범위 추출·삭제·일괄 회전, PDF ↔ PNG/JPEG 변환.
  - 이미지(`PNG/JPEG/HEIC/TIFF/BMP/PDF`), 문서(`DOCX/RTF/HTML/Markdown/TXT ↔ PDF`), 데이터(`CSV/TSV/JSON/PLIST`), 오디오/비디오(`ffmpeg`) 일괄 로컬 변환.

### 3. 파일 임시 공유 — 파일 메뉴 전용 페이지 & 최대 무제한 만료 (`설정 › 파일 › 임시 파일 공유`) — *v1.2.0 확장*
- **설정 › 파일** 메뉴 아래에 독립 페이지로 배치되었으며(Tailscale 퀵 패널에서도 접근 가능), 파일이나 폴더를 끌어다 놓기만 하면 128비트 랜덤 토큰이 붙은 **HTTPS 임시 다운로드 주소**를 생성해 클립보드에 복사합니다.
- **공유 범위**: 외부 사람 누구나 받을 수 있는 **공개(`Tailscale Funnel`)** 또는 내 Tailnet 기기만 접근 가능한 **Tailnet 전용(`Tailscale Serve`)**.
- **유연한 만료 시간**: `15분` · `1시간` · `6시간` · `24시간` · **`3일` · `7일` · `30일` · `무제한 (수동 중지 전까지)`** 중에서 선택할 수 있습니다.
- **보안 및 격리**: 1회 다운로드 후 자동 만료 옵션, 휴대폰 전송용 로컬 QR 코드, 카카오톡/슬랙 등 메신저 링크 미리보기 봇 차단, 기존 Tailscale Serve/Funnel 포트를 절대 덮어쓰지 않는 Fail-Closed 포트 격리 및 종료 시 자동 해제.

### 4. 3D 지구본 전세계 라디오 (`설정 › 도구 › 전세계 라디오`) — *v1.2.0 신규*
- 번들된 Natural Earth 세계 지도(`radio-geo-v1.json`) 기반 **인터랙티브 3D 정사영 지구본**을 마우스로 드래그해 회전하고 휠로 확대/축소하며 전세계 도시의 HTTPS 라디오 방송국을 탐색할 수 있습니다.
- **도시 클러스터링 & 다국어 검색**: Radio Browser 공개 HTTPS 디렉터리를 로컬 캐시와 함께 불러오며, 한국어/영어 국가 별칭(`한국`, `일본`, `프랑스`, `jazz`, `classical`, `lofi` 등)과 장르·도시명으로 즉시 검색합니다.
- **편의 기능**: 백그라운드 `AVPlayer` 실시간 스트리밍, 현재 곡 메타데이터 표시, 즐겨찾기, 랜덤 도시 점프, **수면 타이머(15/30/60분)**, 볼륨·음소거 제어, 그리고 **메뉴 패널 퀵 스트립**에서 바로 재생/일시정지·다음 방송국 전환을 지원합니다.

### 5. 단축키 · 키보드별 키 변경 · 원클릭 한영키 (`설정 › 도구 › 단축키 · 키 변경`) — *v1.2.0 신규*
- **전역 작업 단축키**: 어떤 앱·폴더·창 배치·Terminal 새 창·텍스트 편집기 새 문서·미디어·한영 전환도 원하는 전역 단축키로 즉시 실행합니다. `추가 모디파이어 허용(optional: any)` 옵션과 앱 열기/활성화 vs 열기/숨기기 토글 선택을 지원합니다.
- **Home / End 줄 이동**: macOS에서도 `Home`/`End`(+ `Shift` 범위 선택)를 줄 처음(`⌘←`)·줄 끝(`⌘→`)으로 자동 변환하며, Terminal/iTerm2/Ghostty/Warp 등 터미널 앱은 자동 제외합니다.
- **키보드별 물리 HID 키 변경**: 전역 기본 규칙 + 물리 키보드별 예외 규칙(내장 키보드와 외장 키보드를 다르게 지정 가능, 동일 키 지정 시 전역 규칙 취소)으로 `Fn / Globe (0xFF00000003)`, 좌/우 Command·Option·Control·Shift, Caps Lock, `\ → ⌦`, `F13–F20`을 리매핑합니다.
  - Karabiner-Elements 실행 시 충돌 방지를 위해 자동 일시 중지하며, TailIME·SuperKey와 배타적 파일 락(`flock`) 및 기준선 인계로 상호 충돌을 방지합니다.
  - 키보드 연결/해제(핫플러그)·잠자기 복귀 시 자동 재적용하며, 종료·강제 종료(`kill -9`)·앱 삭제·제거 시 커널 파이프 복구 가드로 MacSuite가 변경한 키만 원래대로 되돌립니다.
  - *참고: Apple Silicon 키보드의 `Fn / Globe` HID 매핑 동작은 키보드 모델·macOS 버전에 따라 차이가 있을 수 있으므로 Karabiner를 끈 상태에서 실기 확인을 권장합니다.*
- **원클릭 한영키 프리셋**: `오른쪽 Command (추천)`, `Caps Lock`, `오른쪽 Option`, `Shift + Space`, `Control + Space`, `F18 외부 연동` 중 한 번 클릭으로 TailIME과 HID 매핑을 동시에 세팅합니다.
- **읽기 전용 `karabiner.json` 미리보기 가져오기**: 기존 `~/.config/karabiner/karabiner.json`을 읽기 전용으로만 분석해(명령어 실행 0회, 원본 파일 수정 0회) 변환 가능 항목·중복 충돌·미지원 규칙을 미리 보여주고 선택한 항목만 가져옵니다.

### 6. 범용 마우스 · 블루투스 컨트롤러 & 엄지 휠 확대 (`설정 › 창과 제어 › 마우스`) — *v1.2.0 확장*
- **어떤 마우스·블루투스 컨트롤러든 버튼 배정**:
  - **가운데 버튼(휠 클릭, 버튼 2)**, 뒤로/앞으로 및 추가 버튼(버튼 3~31), 가로/엄지 휠 좌우 입력을 지원합니다.
  - **범용 블루투스/USB HID 컨트롤러**(프리젠터 리모컨, 매크로 패드, 게임패드 등)의 모든 버튼(1~32, Consumer 페이지)을 `버튼 눌러 인식`으로 바로 캡처해 배정합니다.
  - **Logitech HID++ 2.0 (`0x1B04`) 유저스페이스 지원**: `Logi Options+` 없이도 Logi Bolt / Unifying / USB 수신기(및 지원 시 BLE `0xFF43`)에서 MX Master 3S 등의 상단 버튼(`0x00C4`)·엄지 제스처 버튼(`0x00C3`)을 직접 수신하며, 종료·비활성화·재부팅 시 펌웨어 기본 상태로 복구합니다. `Logi Options+`가 실행 중이면 충돌 방지를 위해 자동 일시 중지합니다. *(참고: 직접 macOS Bluetooth 연결에서는 macOS 정책상 벤더 페이지 `0xFF00` 접근이 제한될 수 있으며, 이 경우에도 표준 버튼 2/3/4와 엄지 휠 확대는 정상 동작합니다.)*
- **마우스로 창을 바로 제어**:
  - 키보드 단축키를 거치지 않고 버튼에 **18종 창 배치 동작을 직접 배정**합니다.
  - **누른 채 드래그로 창 이동 / 창 크기 조절**(`포인터 아래 창` 또는 `활성 창`, 가장자리 스냅 연동, `Esc`로 원위치 취소)을 지원합니다.
  - 창/탭 닫기(`⌘W`/`⇧⌘W`), Mission Control, 앱/폴더 열기, 한영 전환, 미디어 제어, 임의 단축키 전송과 **앱별·장치별 프로필** 및 빠른 프리셋을 제공합니다.
- **엄지 휠 / 가로 휠 연속 문서·웹 확대/축소**: 엄지 휠을 돌려 브라우저·PDF·문서 내용을 연속 확대/축소하며(Preview/Photos/Maps/Figma 등은 네이티브 핀치 제스처, 브라우저/Office/에디터는 `⌘+`/`⌘-` 자동 선택), 방향 반전·감도·최대 속도 제한(rate cap)을 조절할 수 있습니다.

### 7. Rectangle 호환 18종 창 제어 (`설정 › 창과 제어 › 창 배치`) — *v1.2.0 확장*
- 기존 절반/4분할/3분할/6분할/최대화/거의 최대화/가운데/복원/디스플레이 이동에 **`높이 최대화(Maximize Height)`**, **`작게(Make Smaller)`**, **`크게(Make Larger)`**를 추가해 Rectangle 핵심 18개 동작을 완전히 내장했습니다.
- **크기 조절 단계(pt)**와 **거의 최대화 여백(%)** 슬라이더, **원클릭 Rectangle 18종 프리셋**, 그리고 기존 `~/Library/Preferences/com.knollsoft.Rectangle.plist` 또는 JSON 내보내기 파일을 건드리지 않고 읽어오는 **읽기 전용 미리보기 가져오기**(`alternateDefaultShortcuts` + 사용자 오버라이드 + 빈 `{}` 미지정 + Backspace/Forward Delete 구분 보존)를 지원합니다.

### 8. `TailIME` 완전 내장 (초저지연 한영 전환 · 앱별 자동 전환 · Tailscale 원격 동기화)
- 별도 `TailIME.app` 없이 MacSuite 내부에서 기본 동작하며, 기존 단독 `TailIME.app`이 켜져 있으면 원클릭으로 키체인 ID를 이관하고 전환할 수 있습니다.
- `CGEventTap` + FIFO `HoldGate` 기반 `keyDown` 즉시 전환, 앱별 자동 한영 전환·기억, 커서 옆 `가`/`A` 0.6초 미니 배지, Tailscale 터널 위 `Curve25519` + `HMAC-SHA256` 6자리 SAS 페어링 기반 Mac ↔ Mac / Windows 원격 한영 동기화를 지원합니다.

### 9. 배터리 충전 제한(SMC) · 메뉴바 오거나이저 · 디스플레이 HiDPI/Hz · 블루투스 이어폰 · Apple Music 차단
- **배터리 충전 제한 (SMC)**: `SMAppService` 특권 데몬으로 50~95% 상한, 히스테리시스, MagSafe LED 연동, 배터리 온도 **열 보호**, 매일 예약 100% 충전, 4단계 캘리브레이션을 제공합니다.
- **메뉴바 오거나이저**: 권한 없는 기본 접기/펼치기, Enhanced 플로팅 팝업 바, 노치 아이콘 간격 프리셋(Default/Compact/Tight), 내장/외장 모니터별 자동 규칙.
- **디스플레이 HiDPI · 주사율**: 세션 임시 적용 후 **15초 자동 복구 안전장치**로 안전하게 해상도와 주사율(Hz) 전환.
- **블루투스 이어폰 & 마이크 고정**: AirPods 및 Sony·Bose·Galaxy Buds·Beats 등 표준 블루투스 오디오(`0x04`) 원클릭 연결/해제 + 마이크 고정.
- **Apple Music 차단 (`noTunes`)**: Always-Block 활성화 중 손쉬운 사용 권한 없이 Apple Music/iTunes 실행 즉시 종료.

### 10. 유튜브 다운로더 & 92개 모듈형 유틸리티 허브
- **유튜브 다운로더**: URL 붙여넣기로 MP4 영상·M4A/MP3/WAV 음성 저장, SHA-256 검증 공식 `yt-dlp_macos` 원클릭 설치.
- **모듈형 허브 (총 92개 모듈)**: 앱별 볼륨 믹서, CPU/GPU/메모리/네트워크/디스크/전력 모니터, SMC 팬 제어, 창 전환기, Dock 미리보기, 클립보드 히스토리, 텍스트 스니펫, 파일 셸프, 스크린샷·OCR·화면 녹화/GIF, Command Bar, Radial Menu, 클리너, 앱 제거기, Homebrew 관리, Keep Awake, Dynamic Island 등.
- **안전한 삭제 및 자동 복구**: 강제 종료(`kill -9`), 실행 중 앱 휴지통 이동, 또는 완전 제거 시 커널 파이프 HID 가드·배타적 파일 락·번들 삭제 감시기가 키보드 HID 매핑, Logitech HID++ 상태, Tailscale 공유 마운트, 메뉴바 간격, SMC 배터리/팬 상태, 로그인 항목, 키체인 항목을 깔끔하게 복구합니다.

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

- **개인정보**: 로컬 우선, 텔레메트리·분석·계정 요구 없음(앱 업데이트 확인, 전세계 라디오 디렉터리/스트림, 선택적 가사 조회, Homebrew 조회 등 사용자가 쓰는 선택 기능만 외부 요청을 수행합니다). 기능별 권한 목록은 [docs/PERMISSIONS.md](docs/PERMISSIONS.md), 개인정보 안내 및 문제 해결은 [docs/PRIVACY.md](docs/PRIVACY.md)와 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)를 참고하세요.
- **완전 제거**: 앱 내 **설정 › 고급 › 제거(Uninstall)** 또는 `./Tools/uninstall.sh` 실행 시 배터리 충전·팬 제어·키보드 HID·Logitech HID++·Tailscale 공유 마운트·메뉴바 간격을 원복하고, `SMAppService` 데몬 등록 해제, TCC 권한 초기화, 설정 파일 정리까지 한 번에 처리합니다.

---

## 관련 프로젝트

- **[wmyung/tailime](https://github.com/wmyung/tailime)** — macOS·Windows용 단독 한영 전환기(MIT). MacSuite에는 macOS용 TailIME이 완전 내장되어 있으며, Windows PC와 Mac ↔ Windows 원격 한영 동기화를 쓰려면 Windows 쪽에 `TailIME`을 설치하세요.
- **[wmyung/memento](https://github.com/wmyung/memento)** — 로컬 우선 AI 에이전트 메모리 시스템(SQLite 팩트 스토어 + Git/Markdown 위키 + 키워드 브리지).

---

## 라이선스 · 저작권 · 상표 고지

MacSuite는 **[GNU GPL v3 or later](LICENSE)** 라이선스의 자유 소프트웨어이며 **어떠한 보증도 제공하지 않습니다(NO WARRANTY)**.

전체 저작권 고지, 서드파티 출처(`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT, `world-atlas` / Natural Earth ISC) 및 독립 상표 분리 내용은 [NOTICE](NOTICE)와 [TRADEMARKS.md](TRADEMARKS.md)를 참고하세요. MacSuite는 독립 포크 프로젝트이며 Vorssaint, Apple, Tailscale, Logitech, Karabiner, Rectangle과 제휴하거나 공식 후원을 받지 않습니다.
