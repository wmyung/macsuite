// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Filter options for browsing the Features hub catalog.
enum FeatureHubFilter: String, CaseIterable, Identifiable {
    case all
    case installed
    case available

    var id: String { rawValue }
}

/// Pure, bilingual discovery aliases shared by Settings sidebar search,
/// the Features hub search bar, and the Command Bar so users can always find
/// capabilities by everyday Korean/English terms or well-known app names —
/// even when a feature module is currently turned off.
enum FeatureDiscoverySupport {
    static let finderContextMenuDiscoveryKeywords: [String] = [
        "Finder", "우클릭", "우클릭 메뉴", "오른쪽 클릭", "컨텍스트 메뉴", "확장 메뉴",
        "MacSuite 메뉴", "하위 메뉴", "하위 메뉴 없이", "최상위", "바로 표시",
        "절대 경로", "절대경로", "절대 경로 복사", "경로 복사", "파일 경로", "POSIX",
        "압축", "압축 풀기", "스마트 풀기", "암호 압축",
        "ZIP", "7Z", "TAR", "RAR", "반디집", "Keka", "알집",
        "임시 파일 전송", "파일 전송", "파일 공유", "링크 공유",
        "빠른 변환", "원클릭 변환", "파일 변환", "HWP", "HWPX",
        "PDF", "PDF 편집", "미디어 압축", "GIF", "이미지 OCR", "텍스트 추출",
        "앱 제거", "완전 삭제", "선반", "선반에 담기",
        "right-click", "context menu", "submenu", "top-level", "flatten", "FinderSync",
        "copy path", "absolute path", "copy absolute path",
        "archive", "compress", "extract", "share", "convert", "OCR", "uninstall", "shelf",
    ]

    static func discoveryKeywords(for feature: AppFeature, language: AppLanguage) -> [String] {
        switch feature {
        case .finderCutPaste:
            return finderContextMenuDiscoveryKeywords + [
                "잘라내기", "붙여넣기", "파일 이동", "⌘X", "⌘V", "Cmd+X", "Cmd+V",
                "cut", "paste", "move files",
            ]
        case .finderRename:
            return [
                "Finder", "F2", "이름 바꾸기", "이름 변경", "파일명 변경", "단축키",
                "rename", "F2 rename",
            ]
        case .pdfFileTools:
            return [
                "PDF", "PDF 편집", "PDF 병합", "PDF 합치기", "PDF 분할", "PDF 자르기",
                "PDF 챕터", "챕터 분할", "챕터별 분할", "북마크", "목차", "TOC", "원서", "논문집",
                "PDF 이미지", "이미지 PDF", "파일 변환", "문서 변환", "HWP", "HWPX", "한글", "DOCX", "마크다운", "Markdown",
                "rhwp", "LibreOffice", "Pandoc", "pdf2docx", "서식 보존", "PDF DOCX", "PPTX", "XLSX", "ODT",
                "압축", "압축 관리", "압축 풀기", "압축 해제", "스마트 풀기", "암호 압축", "분할 압축",
                "ZIP", "7Z", "TAR", "RAR", "CP949", "한글 깨짐", "인코딩 복구",
                "반디집", "Bandizip", "Keka", "알집", "Unarchiver",
                "chapter", "bookmark", "split", "merge", "archive", "compress", "extract", "convert",
            ]
        case .cloudDriveMount:
            return [
                "클라우드 드라이브", "네트워크 드라이브", "원격 드라이브", "마운트",
                "구글 드라이브", "구글드라이브", "Google Drive", "공식 구글드라이브", "다중 계정",
                "SMB", "SFTP", "SSH", "WebDAV", "S3", "Cloudflare R2", "R2", "NAS",
                "Tailscale", "테일스케일", "RaiDrive", "rclone", "Volumes", "Finder 마운트",
                "cloud drive", "network drive", "mount", "remote drive",
            ]
        case .tailscaleFileShare:
            return [
                "임시 파일 전송", "파일 임시 공유", "파일 전송", "파일 공유", "링크 공유", "임시 링크",
                "QR", "QR 코드", "Cloudflare", "Quick Tunnel", "Tailscale", "Funnel", "Tailnet", "LAN",
                "대용량", "분할 다운로드", "이어받기", "다운로더",
                "temporary share", "file share", "file transfer", "public link", "resume download",
            ]
        case .menuBarOrganizer:
            return [
                "메뉴바", "메뉴 막대", "아이콘 정리", "아이콘 숨기기", "메뉴바 숨기기", "메뉴바 정리",
                "바텐더", "Bartender", "Hidden Bar", "Ice", "구분자", "항상 숨김",
                "노치", "인핸스드 모드", "플로팅 바", "팝업 바", "⌘ 드래그",
                "menu bar", "hide icons", "organizer", "divider", "notch",
            ]
        case .winampPlayer:
            return [
                "윈앰프", "위냅", "Winamp", "MacAmp", "MP3", "FLAC", "M4A", "WAV",
                "음악 플레이어", "오디오 플레이어", "로컬 음악", "이퀄라이저", "EQ",
                "비주얼라이저", "스펙트럼", "M3U", "플레이리스트", "미니 플레이어",
            ]
        case .aiPlaylistDJ:
            return [
                "AI 플레이리스트", "유튜브 플레이리스트", "음악 추천", "선곡", "보이스 DJ",
                "라디오 DJ", "사연", "Supertonic", "OmniVoice", "YouTube", "유튜브 음악", "playlist", "DJ",
            ]
        case .aiTokenBar:
            return [
                "AI 토큰", "토큰", "한도", "사용량", "게이지", "메뉴바", "초기화",
                "Claude", "Codex", "Cursor", "OpenCode", "Copilot", "quota", "token",
            ]
        case .worldRadio:
            return [
                "전세계 라디오", "지구본 라디오", "라디오", "Radio Garden", "생방송", "FM", "스트리밍", "radio", "globe",
            ]
        case .skyObservatory:
            return [
                "별그대", "실시간 하늘", "천문", "별자리", "우주", "천구", "지구",
                "NASA", "허블", "웹", "JWST", "화면보호기", "바탕화면", "라이브 배경화면",
                "astronomy", "sky", "screen saver", "live wallpaper",
            ]
        case .voiceDictation:
            return [
                "음성 받아쓰기", "음성 입력", "받아쓰기", "마이크 입력", "AI 정제", "온디바이스 음성",
                "SuperWhisper", "Wispr", "dictation", "voice typing", "speech to text", "whisper",
            ]
        case .presentationTools:
            return [
                "발표 도구", "화면 판서", "판서", "형광펜", "화살표", "레이저 포인터",
                "커서 스포트라이트", "스포트라이트", "비활성 창 디밍", "집중 모드",
                "Presentify", "HazeOver", "annotation", "spotlight", "focus dim",
            ]
        case .appLock:
            return [
                "앱 잠금", "지문인식", "지문", "Touch ID", "Face ID", "비밀번호", "암호 잠금",
                "Apple Watch", "블러 쉴드", "프라이버시", "app lock", "app locker", "biometric",
            ]
        case .youtubeDownloader:
            return [
                "유튜브", "YouTube", "다운로드", "다운로더", "영상 저장", "음성 추출", "음원 추출",
                "MP4", "MP3", "M4A", "WAV", "yt-dlp", "video download",
            ]
        case .qrCodeGenerator:
            return [
                "QR", "QR 코드", "큐알", "링크 공유", "바코드", "PNG", "qr code",
            ]
        case .keyboardMapper:
            return [
                "키보드", "단축키", "키 매핑", "키 변경", "카라비너", "Karabiner",
                "Home", "End", "백틱", "원화", "한영", "Shift+Backspace", "shortcut", "remap",
            ]
        case .tailIME:
            return [
                "TailIME", "한영", "한영 전환", "한글", "입력기", "자모 분리",
                "원격 한영", "원격 동기화", "RustDesk", "화면 공유", "Windows", "IME", "Korean",
            ]
        case .bluetoothAudio:
            return [
                "블루투스", "에어팟", "AirPods", "이어폰", "헤드폰", "Sony", "Bose", "Galaxy Buds", "Beats",
                "마이크 고정", "음질 저하", "SCO", "Bluetooth", "headphones", "mic lock",
            ]
        case .displayMode:
            return [
                "디스플레이", "해상도", "HiDPI", "모니터", "외장 모니터", "주사율", "Hz", "스케일링",
                "BetterDisplay", "resolution", "refresh rate", "display",
            ]
        case .batteryLimit:
            return [
                "배터리", "충전 제한", "80%", "AlDente", "알덴테", "SMC", "MagSafe", "수명 보호",
                "charge limit", "battery health",
            ]
        case .tailscaleQuick:
            return [
                "Tailscale", "테일스케일", "VPN", "피어", "SSH", "화면 공유", "Exit Node", "Ping", "IP",
            ]
        case .shelf:
            return [
                "선반", "파일 선반", "드래그", "임시 보관", "Dropover", "Yoink", "shelf", "drop zone",
            ]
        case .mediaTools:
            return [
                "미디어 압축", "동영상 압축", "이미지 압축", "GIF", "GIF 만들기",
                "크기 조절", "리사이즈", "워터마크", "일괄 이름 변경", "compress", "resize", "watermark",
            ]
        case .clipboardHistory:
            return [
                "클립보드", "복사 기록", "붙여넣기", "히스토리", "Paste", "Maccy", "clipboard", "history",
            ]
        case .pastePlain:
            return [
                "서식 없이 붙여넣기", "텍스트만 붙여넣기", "순수 텍스트", "plain text", "paste",
            ]
        case .urlCleaner:
            return [
                "링크 정리", "추적 제거", "UTM", "URL", "clean link", "tracking",
            ]
        case .diskImageInstaller:
            return [
                "DMG", "디스크 이미지", "설치", "자동 마운트", "disk image", "installer",
            ]
        case .switcher:
            return [
                "윈도우 전환", "앱 전환", "AltTab", "알트탭", "미리보기", "Cmd+Tab", "window switcher",
            ]
        case .dockPreview:
            return [
                "Dock 미리보기", "독 미리보기", "썸네일", "HyperDock", "DockAltTab", "dock preview",
            ]
        case .dockClick:
            return [
                "Dock 클릭", "독 클릭", "최소화", "창 전환", "dock click",
            ]
        case .windowLayout:
            return [
                "윈도우 정렬", "창 분할", "화면 분할", "스냅", "가장자리 맞춤",
                "Rectangle", "Magnet", "마그넷", "window snap", "tiling",
            ]
        case .windowMaximizer:
            return [
                "최대화", "초록색 버튼", "전체 화면 대신 최대화", "maximize", "green button",
            ]
        case .autoQuit:
            return [
                "자동 종료", "마지막 창", "RedQuits", "auto quit",
            ]
        case .quitWindowProtection:
            return [
                "실수 종료 방지", "종료 보호", "⌘Q", "⌘W", "Command+Q", "quit protection",
            ]
        case .screenshot:
            return [
                "스크린샷", "캡처", "스크롤 캡처", "긴 화면 캡처", "CleanShot", "편집", "모자이크", "화살표", "screenshot",
            ]
        case .screenRecorder:
            return [
                "화면 녹화", "화면 기록", "시스템 오디오", "마이크", "녹화", "screen recorder", "recording",
            ]
        case .screenOCR:
            return [
                "OCR", "글자 인식", "텍스트 복사", "화면 텍스트", "QR 인식", "TextSniper", "text recognition",
            ]
        case .colorPicker:
            return [
                "색상 선택", "스포이드", "HEX", "RGB", "컬러 피커", "color picker", "eyedropper",
            ]
        case .cleaner:
            return [
                "정리기", "캐시 삭제", "정크 정리", "용량 확보", "CleanMyMac", "cleaner", "cache", "junk",
            ]
        case .uninstaller:
            return [
                "앱 제거", "앱 완전 제거", "완전 삭제", "잔여 파일", "AppCleaner", "uninstaller",
            ]
        case .homebrew:
            return [
                "Homebrew", "홈브류", "brew", "패키지 관리", "패키지 업데이트",
            ]
        case .appUpdates:
            return [
                "앱 업데이트", "업데이트 확인", "Latest", "Sparkle", "app updates",
            ]
        case .killProcess:
            return [
                "프로세스 종료", "강제 종료", "작업 관리자", "Activity Monitor", "kill process",
            ]
        case .portManager:
            return [
                "포트", "포트 관리", "localhost", "LISTEN", "개발 서버", "port manager",
            ]
        case .keepAwake:
            return [
                "절전 방지", "잠자기 방지", "카페인", "Amphetamine", "Caffeinate",
                "덮개 닫기", "클램쉘", "마우스 흔들기", "keep awake", "clamshell",
            ]
        case .mixer:
            return [
                "볼륨 믹서", "앱별 볼륨", "음량 조절", "SoundSource", "volume mixer", "per-app volume",
            ]
        case .soundOutputSwitcher:
            return [
                "사운드 출력", "오디오 출력 전환", "스피커 전환", "sound output",
            ]
        case .audioPriority:
            return [
                "오디오 우선순위", "선호 오디오 장치", "마이크 우선순위", "audio priority",
            ]
        case .micMute:
            return [
                "마이크 음소거", "뮤트", "mic mute", "microphone",
            ]
        case .musicBlock:
            return [
                "음악 앱 차단", "Apple Music 차단", "noTunes", "미디어 키", "music block",
            ]
        case .notch:
            return [
                "Dynamic Island", "다이나믹 아일랜드", "노치", "Notch", "Boring Notch",
            ]
        case .commandBar:
            return [
                "커맨드 바", "빠른 검색", "런처", "Raycast", "Alfred", "Spotlight", "command bar",
            ]
        case .quickLauncher:
            return [
                "퀵 런처", "떠 있는 패널", "즐겨찾기 도구", "quick launcher",
            ]
        case .scratchpad:
            return [
                "메모장", "임시 메모", "스크래치패드", "scratchpad", "notes",
            ]
        case .radialMenu:
            return [
                "방사형 메뉴", "원형 메뉴", "파이 메뉴", "radial menu",
            ]
        case .cleaningMode:
            return [
                "청소 모드", "키보드 잠금", "화면 잠금", "KeyboardCleanTool", "cleaning mode",
            ]
        case .fanControl:
            return [
                "팬 제어", "팬 속도", "쿨링", "온도", "Macs Fan Control", "fan control",
            ]
        case .brightness:
            return [
                "화면 밝기", "외장 모니터 밝기", "DDC", "MonitorControl", "brightness",
            ]
        case .extraBrightness:
            return [
                "추가 밝기", "XDR", "Vivid", "extra brightness",
            ]
        case .bluetoothSleep:
            return [
                "잠자기 Bluetooth", "블루투스 끄기", "Bluesnooze", "bluetooth sleep",
            ]
        case .textSnippets:
            return [
                "텍스트 스니펫", "상용구", "자동 완성", "TextExpander", "Espanso", "snippets",
            ]
        case .superKey:
            return [
                "슈퍼 키", "하이퍼 키", "Hyper Key", "Caps Lock", "super key",
            ]
        case .scrollInverter, .scrollHorizontal, .scrollZoom, .smoothScroll, .linearScroll,
             .scrollSpeed, .mouseAcceleration, .mouseNavigation, .mouseButtonShortcuts,
             .middleClick, .mouseClickDebounce, .focusFollowsMouse:
            return ["마우스", "스크롤", "트랙패드", "mouse", "scroll"]
        case .keyboardDebounce:
            return ["키보드", "중복 입력", "채터링", "debounce"]
        case .spacesOrder:
            return ["Spaces", "데스크톱 순서", "가상 데스크톱"]
        case .quickToggles:
            return ["빠른 전환", "다크 모드", "숨김 파일", "quick toggles"]
        case .quitApps:
            return ["앱 종료", "모든 앱 종료", "quit apps"]
        case .cameraPreview:
            return ["카메라", "웹캠", "거울", "Hand Mirror", "camera preview"]
        case .wallpaper:
            return ["배경화면", "월페이퍼", "wallpaper"]
        case .notchGestures:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "제스처", "gestures"]
        case .notchTimer:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "타이머", "스톱워치", "timer", "stopwatch"]
        case .notchAccessories:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "액세서리", "배터리", "accessories"]
        case .notchNotifications:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "알림", "배너", "notifications"]
        case .notchLyrics:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "가사", "음악", "lyrics"]
        case .notchQueue:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "재생목록", "대기열", "queue"]
        case .notchLiveEqualizer:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "이퀄라이저", "equalizer", "EQ"]
        case .notchDownloads:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "다운로드", "파일", "downloads"]
        case .notchCalendar:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "캘린더", "일정", "달력", "calendar"]
        case .notchAgents:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "AI 에이전트", "Claude", "Codex", "Cursor", "agents"]
        case .notchWatch:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "시계", "Watch", "clock"]
        case .notchMascot:
            return ["Dynamic Island", "다이나믹 아일랜드", "노치", "notch", "마스코트", "캐릭터", "mascot"]
        case .monitorCPU:
            return ["시스템 모니터", "모니터", "CPU", "프로세서", "온도", "iStat", "Stats", "processor", "monitor"]
        case .monitorGPU:
            return ["시스템 모니터", "모니터", "GPU", "그래픽", "온도", "iStat", "Stats", "graphics", "monitor"]
        case .monitorMemory:
            return ["시스템 모니터", "모니터", "메모리", "RAM", "압력", "iStat", "Stats", "memory", "monitor"]
        case .monitorNetwork:
            return ["시스템 모니터", "모니터", "네트워크", "속도", "업로드", "다운로드", "iStat", "Stats", "network", "monitor"]
        case .monitorDisk:
            return ["시스템 모니터", "모니터", "디스크", "저장 공간", "SSD", "iStat", "Stats", "disk", "storage", "monitor"]
        case .monitorPower:
            return ["시스템 모니터", "모니터", "배터리", "전원", "충전", "전력", "iStat", "Stats", "battery", "power", "monitor"]
        case .connectedDevices:
            return ["시스템 모니터", "모니터", "연결된 기기", "블루투스 배터리", "connected devices", "monitor"]
        }
    }

    static func matchesHub(query: String, title: String, description: String,
                           feature: AppFeature, language: AppLanguage,
                           extraTitles: [String] = []) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let keywords = [description] + extraTitles + discoveryKeywords(for: feature, language: language)
        return SettingsSearchSupport.matches(query: trimmed, title: title, keywords: keywords)
    }
}
