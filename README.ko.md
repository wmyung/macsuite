# MacSuite

**Apple Silicon Mac을 위한 올인원 모듈형 메뉴바 유틸리티 — 초저지연 한영 전환(TailIME 완전 내장), 독립 실행 메뉴바 AI 토큰·한도 게이지, 키워드 기반 AI 플레이리스트 DJ(선택형 로컬 보이스 엔진), 클래식 오디오 데크 MP3/FLAC 플레이어(20밴드 FFT 스펙트럼 · 10밴드 EQ · 미니 플로팅 창), 다중 프로토콜 클라우드·네트워크 드라이브 마운트(SMB · SFTP · WebDAV · S3/R2 · Google Drive), 내장 압축 관리 및 Finder 우클릭 메뉴(윈도우 한글 CP949 복구 · 절대 경로 복사), Tailscale 무선 확장 보조모니터, 오프라인 3D 별그대 실시간 하늘 & NASA·ESA 천문 사진 바탕화면·화면보호기, 전역 단축키·키 매핑, 마우스 버튼·가로 휠 동작, 18종 창 배치 제어, 미리보기 PDF 편집·챕터별 분할·원본 서식 보존 문서 변환(HWP/HWPX · Office · PDF · Markdown), 3D 지구본 전세계 라디오, 모니터별 화면 회전·HiDPI·헤드리스 가상 디스플레이, 임시 파일 공유 및 대용량 분할·이어받기 다운로더, 오프라인 QR 코드 생성기, Touch ID·암호 앱 잠금, 온디바이스 음성 받아쓰기, 발표 도구, SMC 배터리 충전 제한, Apple Music 실행 차단, 노치 대응 메뉴바 정리, 블루투스 이어폰·마이크 고정, 노치 바까지 필요한 모듈만 켜서 쓰는 네이티브 앱. 텔레메트리 없음. 구독 없음.**

[English](README.md) | **한국어**

[![Platform](https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon%20arm64-black)](https://github.com/wmyung/macsuite/releases/latest)
[![Runtime](https://img.shields.io/badge/runtime-native%20Swift%20%2F%20AppKit-orange)](#소스에서-직접-빌드)
[![Privacy](https://img.shields.io/badge/telemetry-zero-brightgreen)](docs/PRIVACY.md)
[![License: GPL v3+](https://img.shields.io/badge/License-GPLv3%2B-yellow.svg)](./LICENSE)
[![Latest Release](https://img.shields.io/badge/Release-Latest-0071e3)](https://github.com/wmyung/macsuite/releases/latest)

---

맥을 쾌적하게 세팅하려면 보통 유틸리티 앱을 10~15개씩 따로 설치하게 됩니다. 각 앱마다 메뉴바 아이콘을 차지하고, 백그라운드 데몬을 띄우고, 별도 권한과 유료 구독을 요구합니다.

**MacSuite**는 이런 일상 워크플로를 **Apple Silicon 네이티브 Swift/AppKit 앱 1개**로 통합했습니다. **설정 › 기능(Features)** 허브와 온보딩에서 **필요한 모듈만 켜서 설치**할 수 있고, 꺼둔 모듈은 백그라운드 서비스와 메모리를 전혀 사용하지 않으며, 미사용 시 유휴 AI 보이스 워커와 썸네일·이미지 캐시 RAM을 자동으로 회수합니다.

---

## 설치파일 바로 다운로드

Apple Silicon (`arm64`) · macOS 14 Sonoma 이상 · 한국어 포함 15개 언어 지원

최신 `.dmg` 설치파일, 포터블 `.zip`, 그리고 `SHA256SUMS.txt`는 **[GitHub Releases (최신 릴리스)](https://github.com/wmyung/macsuite/releases/latest)**에서 바로 받을 수 있습니다.

### 3단계 설치 및 제자리 업데이트
1. [최신 릴리스](https://github.com/wmyung/macsuite/releases/latest)에서 `MacSuite-*.dmg`를 내려받아 열고 **`MacSuite.app`을 `Applications(응용 프로그램)` 폴더로 드래그**합니다.
2. **MacSuite**를 실행하면 메뉴바에서 바로 동작하며 Dock을 차지하지 않습니다.
3. 설치 이후에는 메뉴 패널 하단의 **업데이트** 버튼으로 설정·TailIME 신원 키·macOS 권한을 유지한 채 제자리에서 최신 버전으로 업데이트할 수 있습니다.

> **로컬 서명 오픈소스 빌드 안내:**
> 배포 바이너리는 로컬 오픈소스 인증서(`MacSuite Local Signing`)로 서명되어 있으며 Apple 공증(notarization)은 적용되지 않았습니다. 최초 실행 시 macOS Gatekeeper 경고가 뜨면 `MacSuite.app`을 **`우클릭 → 열기`** 하거나 터미널에서 격리 속성을 한 번 해제해 주세요:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MacSuite.app
> ```
> 소스에서 직접 빌드하고 싶다면 [소스에서 직접 빌드](#소스에서-직접-빌드)를 참고하세요(전체 Xcode.app 불필요).

---

## 주요 모듈 구성

| 기능 영역 | MacSuite 구현 방식 및 범위 |
|---|---|
| **메뉴바 AI 토큰 · 한도 게이지** | **노치 바 없이도 독립 실행**: 세션(5h)·주간(7d) 이중 색상 게이지 바와 퍼센트 표시, 라이트/다크 자동 대비, 다중 프로필 추적, 상세 진단 팝오버 |
| **미리보기 PDF 편집 · 챕터 분할 · 서식 보존 파일 변환** | **페이지 썸네일 그리드**(드래그 순서 변경·회전·복제·삭제·PDF 및 변환 가능 문서 드래그 삽입·40단계 실행 취소/다시 실행), **목차·북마크 기반 PDF 챕터별 분할**, 합치기/분할/PDF↔이미지, 그리고 선택 설치형 로컬 엔진(`rhwp` · `LibreOffice` · `Pandoc` · `pdf2docx`)을 활용한 **HWP/HWPX · DOCX/PPTX/XLSX/ODT · PDF · RTF · HTML · Markdown · CSV/JSON/PLIST** 원본 레이아웃 보존 변환 |
| **내장 압축 관리 & Finder 우클릭 메뉴** | Finder 우클릭 스마트 압축 풀기·여기에 풀기·미리보기·빠른 ZIP·암호 압축·절대 경로 복사·임시 파일 공유·빠른 변환 및 최상위 메뉴 평탄화 옵션, ZIP/7Z/TAR.GZ/XZ/ZST/BZ2 생성, 윈도우 한글 **CP949** ZIP 파일명 자동 복구, Zip-Slip/집폭탄 차단 |
| **클라우드 · 네트워크 드라이브 마운트** | macOS 내장 SMB 및 커널 확장·`sudo` 없는 NFS(`rclone nfsmount`)로 **SMB · SFTP · WebDAV · S3/Cloudflare R2 · Google Drive**를 Finder 로컬 폴더로 마운트(Keychain 암호화 설정, VFS 캐시 옵션) |
| **임시 파일 공유 & 대용량 분할 이어받기** | 파일·폴더 드래그만으로 **Cloudflare Quick Tunnel**, **로컬 Wi-Fi/LAN HTTP**, **Tailscale Funnel/Serve**(15분~무제한) 임시 링크 생성, 강한 `ETag`/`If-Range` 기반 병렬 분할·이어받기 다운로드 + **100% 오프라인 QR 코드 생성기** |
| **초저지연 한영 전환(TailIME) & 원격 Mac 액션 브리지** | 별도 앱 없이 기본 내장, 직접 TSM IPC `keyDown` 즉시 전환(`오른쪽 ⌘`·`Caps Lock`·`오른쪽 ⌥` 등), 앱별 자동 전환·기억, 커서 옆 `가`/`A` 표시기, Tailscale Mac ↔ Mac/Windows 암호화 원격 동기화 및 원격 Mac 액션 브리지 |
| **단축키 · 인기 토글 · 키 매핑** | Carbon + 백그라운드 `CGEventTap` 하이브리드 단축키(충돌 감지), 원클릭 토글(Home/End, 한글 `₩→\``, `Shift+Backspace→⌦`), 키보드별 물리 HID 리매핑, 읽기 전용 동반자 규칙 가져오기/내보내기(`Karabiner-Elements`와 깔끔하게 공존) |
| **마우스 버튼 · 가로 휠 동작** | 가운데 클릭·사이드 버튼·가로 휠에 18종 창 배치, 드래그 창 이동/크기 조절, Spaces 드래그, 엄지 휠 연속 확대/축소, 트랙패드 유지·마우스 휠만 반전 분리 모드(`Logi Options+`와 깔끔하게 공존) |
| **18종 창 배치 · 스냅 제어** | 절반/4분할/3분할/6분할/최대화/높이 최대화/거의 최대화/작게/크게/가운데/복원/모니터 이동, 가장자리 드래그 스냅, 원클릭 표준 프리셋, 읽기 전용 `.plist`/`.json` 외부 단축키 설정 가져오기 |
| **디스플레이 HiDPI · 회전 · 가상 디스플레이 · 외장 HiDPI 미러링** | 모니터별 HiDPI·주사율·`0°/90°/180°/270°` 회전 + 단축키, **더미 플러그 없는 헤드리스 가상 디스플레이**, **외장 모니터 원클릭 HiDPI 미러링**(1080p·QHD·와이드 모니터 2× HiDPI 스케일링 · 100%~50% 배율 칩 · 잠자기 시 자동 분리·재연결 보호), **Tailscale 무선 확장 보조모니터**(iPad·iPhone·Mac·Windows 브라우저/PWA 연결) — 모두 **15초 자동 복구** 안전 HUD 포함 |
| **SMC 배터리 충전 제한** | `SMAppService` 특권 데몬 내장: 50~95% 충전 상한, 히스테리시스, MagSafe LED 연동, 온도 기반 열 보호, 매일 예약 100% 충전, 4단계 캘리브레이션 |
| **메뉴바 오거나이저 (노치 대응)** | 권한 없는 기본 모드 + Enhanced 플로팅 팝업 바 + 노치 아이콘 간격 프리셋 + 내장/외장 모니터별 자동 규칙 |
| **3D 별그대 실시간 하늘 & 천문 사진 바탕화면 / 화면보호기** | 100% 오프라인 3D WebGL 천문 엔진(땅에서 보는 하늘 · 실시간 천구 · 실시간 지구 · 자동 순환)과 미리보기·바탕화면·잠금/화면보호기 시점 동기화 + NASA·ESA 공개 라이선스 천문 사진 슬라이드쇼 |
| **클래식 오디오 데크 & 3D 전세계 라디오** | 브러시드 메탈 로컬 MP3/FLAC/M4A/WAV 데크(실시간 20밴드 `vDSP` FFT 스펙트럼, 10밴드 그래픽 EQ + 12종 프리셋, M3U/M3U8 재생목록, 분리형 Windowshade 창) + Natural Earth 정사영 3D 지구본 라디오(Radio Browser 공개 디렉터리) |
| **AI 플레이리스트 DJ & 미디어 다운로더** | 키워드 기반 로컬 플레이리스트 선곡과 선택형 로컬 보이스 DJ(`Supertonic` / `OmniVoice`), 그리고 사용자가 권리를 보유한 영상·음성·재생목록 저장용 선택 설치 `yt-dlp` CLI 래퍼([준수 안내](#서드파티-라이선스--선택-엔진--이용-준수-안내) 참고) |
| **앱 잠금 · 온디바이스 음성 받아쓰기 · 발표 도구** | **Touch ID / 암호 앱 잠금**(즉시 블러 쉴드), **온디바이스 음성 받아쓰기**(선택형 로컬 텍스트 정제), **발표 도구**(화면 실시간 판서, 커서 스포트라이트, 비활성 창 디밍) |
| **블루투스 이어폰·마이크 고정 · Apple Music 차단 · 일상 유틸리티** | 모든 표준 블루투스 이어폰·헤드폰 원클릭 연결 및 Mac 내장 마이크 자동 고정(SCO 음질 저하 방지), Apple Music/iTunes Always-Block 차단, 앱별 볼륨 믹서, 시스템 모니터, SMC 팬 제어, 창 전환기, Dock 미리보기, 클립보드 히스토리, 텍스트 스니펫, 파일 셸프, 스크린샷·OCR·화면 녹화/GIF, 커맨드 바, 방사형 메뉴, 메모장, 클리너, 앱 제거기, Homebrew, Keep Awake, **노치 바** |

---

## 개별 유틸리티 10~15개 조합과의 비교

| 항목 | **MacSuite** | 개별 유틸리티 앱 조합 |
|---|---|---|
| **비용 / 라이선스** | **무료, GNU GPL-3.0-or-later** | 유료 앱 다수 구매 및 월간 구독 |
| **메뉴바 혼잡도** | **통합 패널 + 선택적 AI 토큰 바** | 아이콘 다수가 노치 뒤로 숨음 |
| **미사용 · 유휴 RAM 리소스** | **해제 시 0 + 유휴 워커·캐시 RAM 자동 회수** | 앱마다 상주 프로세스·캐시 상시 점유 |
| **키보드·마우스·창 제어 연계** | **공통 동작 엔진으로 직접 연결** | 여러 앱 간 단축키 우회 체인 |
| **앱 삭제·강제 종료 시 복구** | **커널 파이프 HID 가드 + 번들 삭제 감시 + 자동 원복** | 키 매핑·데몬·공유 포트가 잔류하는 경우 빈번 |
| **텔레메트리 / 계정 강제** | **없음 (로컬 우선, 계정 불필요)** | 벤더별 로그인·분석 수집 상이 |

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

- **개인정보**: 로컬 우선, 텔레메트리·분석·계정 요구 없음(앱 업데이트 확인, 전세계 라디오 디렉터리/스트림, 사용자가 실행하는 미디어/AI 조회, Homebrew 조회 등 명시적 선택 기능만 외부 요청을 수행합니다). 기능별 권한 목록은 [docs/PERMISSIONS.md](docs/PERMISSIONS.md), 개인정보 안내 및 문제 해결은 [docs/PRIVACY.md](docs/PRIVACY.md)와 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)를 참고하세요.
- **완전 제거**: 앱 내 **설정 › 고급 › 제거(Uninstall)** 또는 `./Tools/uninstall.sh` 실행 시 배터리 충전·팬 제어·키보드 HID·마우스 HID++·임시 공유/마운트·메뉴바 간격을 원복하고, `SMAppService` 데몬 등록 해제, TCC 권한 초기화, 설정 파일 정리까지 한 번에 처리합니다.

---

## 관련 프로젝트

- **[wmyung/tailime](https://github.com/wmyung/tailime)** — macOS·Windows용 단독 한영 전환기(MIT). MacSuite에는 macOS용 TailIME이 완전 내장되어 있으며, Windows PC와 Mac ↔ Windows 원격 한영 동기화를 쓰려면 Windows 쪽에 `TailIME`을 설치하세요.
- **[wmyung/memento](https://github.com/wmyung/memento)** — 로컬 우선 AI 에이전트 메모리 시스템(SQLite 팩트 스토어 + Git/Markdown 위키 + 키워드 브리지).

---

## 서드파티 라이선스 · 선택 엔진 · 이용 준수 안내

MacSuite는 **[GNU GPL v3 or later](LICENSE)** 라이선스의 자유 소프트웨어이며 **어떠한 보증도 제공하지 않습니다(NO WARRANTY)**.

- **번들된 서드파티 코드 및 공개 데이터셋**: 전체 저작권 고지와 출처(`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT, `world-atlas` / Natural Earth ISC, `Three.js` MIT, Yale BSC/IAU, Stellarium, GeoNames CC BY 4.0, NASA Public Domain 및 ESA CC BY 4.0 / CC BY-SA 3.0 IGO)는 [NOTICE](NOTICE)와 [Resources/SkyObservatory/ATTRIBUTION.txt](Resources/SkyObservatory/ATTRIBUTION.txt)를 참고하세요.
- **선택 설치 외부 엔진 및 AI 모델 (앱 번들 미포함)**: `rhwp`(MIT), `LibreOffice`(MPL-2.0), `Pandoc`(GPL-2.0+), `pdf2docx`(MIT / `PyMuPDF` AGPL-3.0), `rclone`(MIT), `yt-dlp`(The Unlicense), `FFmpeg`, `cloudflared`(Apache-2.0), `Supertonic`(BigScience Open RAIL-M), `OmniVoice`(Apache-2.0 / `mlx-audio` MIT)는 MacSuite에 번들·재배포되지 않습니다. 사용자가 설치를 선택한 경우 공식 업스트림에서 직접 내려받아 각 업스트림 라이선스하에 별도 로컬 CLI 프로세스로 실행됩니다.
- **상표권 및 비제휴 고지**: 자세한 내용은 [TRADEMARKS.md](TRADEMARKS.md)를 참고하세요. MacSuite는 독립 오픈소스 프로젝트이며 기술적 상호운용성 설명을 위해 언급된 어떠한 서드파티 기업이나 프로젝트와도 제휴하거나 공식 후원을 받지 않습니다.
- **저작권 및 서비스 약관 준수 책임**: 미디어 재생·다운로드·녹화·받아쓰기·음성 합성 기능은 저작권이 없는 공개 자료나 사용자가 권리·허락을 보유한 콘텐츠를 다루기 위한 범용 로컬 도구입니다. 관련 저작권법, 음성/초상 동의 규정, 제3자 플랫폼 이용약관 준수 책임은 전적으로 사용자에게 있습니다.
