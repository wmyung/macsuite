// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct DeskHubStrings {
    let pageTitle: String
    let subtitle: String
    let hubDescription: String

    let masterSection: String
    let enableToggle: String
    let enableCaption: String
    let statusRunning: String
    let statusStopped: String

    let connectionSection: String
    let networkScopeLabel: String
    let scopeLanAndTailscale: String
    let scopeTailscaleOnly: String
    let pinLabel: String
    let regeneratePinButton: String
    let copyURLButton: String
    let copiedNotice: String
    let qrCaption: String
    let lanURLLabel: String
    let tailscaleURLLabel: String

    let devicesSection: String
    let emptyDevicesMessage: String
    let disconnectDeviceButton: String
    let disconnectAllButton: String

    let dropSection: String
    let shareFileButton: String
    let incomingFolderLabel: String
    let chooseFolderButton: String
    let openFolderButton: String
    let clearDropButton: String
    let emptyDropMessage: String

    let capabilitiesSection: String
    let clipboardToggle: String
    let clipboardCaption: String
    let dropFilesToggle: String
    let dropFilesCaption: String
    let mediaToggle: String
    let mediaCaption: String
    let remoteInputToggle: String
    let remoteInputCaption: String
    let accessibilityMissingNote: String
    let openAccessibilityButton: String
    let powerToggle: String
    let powerCaption: String

    let securityFooter: String
    let commandToggleDeskHub: String
}

extension FeatureStrings {
    static func deskHub(_ language: AppLanguage) -> DeskHubStrings {
        switch language {
        case .ko:
            return DeskHubStrings(
                pageTitle: "데스크 허브 (무설치 웹 연결)",
                subtitle: "iPhone·iPad·Android·다른 PC 브라우저에서 앱 설치 없이 QR 코드나 PIN 한 번으로 접속해 클립보드·파일·메모 드롭·원격 트랙패드/키보드·미디어/볼륨·잠금/절전을 바로 사용합니다.",
                hubDescription: "앱 설치 없이 스마트폰·태블릿·PC 브라우저에서 QR/PIN으로 접속해 양방향 클립보드·파일 드롭·원격 트랙패드·미디어·잠금을 제어합니다.",
                masterSection: "데스크 허브 제어",
                enableToggle: "데스크 허브 활성화",
                enableCaption: "끄면 포트·서버·클립보드 감시를 완전히 중지하며, 기존 MacSuite 기능에 어떤 영향도 주지 않습니다.",
                statusRunning: "실행 중",
                statusStopped: "중지됨",
                connectionSection: "연결 및 QR · PIN 페어링",
                networkScopeLabel: "허용 네트워크",
                scopeLanAndTailscale: "로컬 Wi-Fi + Tailscale",
                scopeTailscaleOnly: "Tailscale 전용",
                pinLabel: "페어링 PIN (6자리)",
                regeneratePinButton: "새 PIN 발급",
                copyURLButton: "주소 복사",
                copiedNotice: "주소를 복사했습니다.",
                qrCaption: "iPhone·iPad·Android 카메라로 QR 코드를 스캔하면 별도 앱 설치 없이 브라우저에서 바로 연결됩니다. Safari 공유 메뉴에서 ‘홈 화면에 추가’하면 앱처럼 쓸 수 있습니다.",
                lanURLLabel: "로컬 Wi-Fi 주소",
                tailscaleURLLabel: "Tailscale 주소",
                devicesSection: "연결된 기기",
                emptyDevicesMessage: "현재 연결된 기기가 없습니다. QR 코드를 스캔하거나 브라우저에 위 주소를 입력해 연결하세요.",
                disconnectDeviceButton: "연결 해제",
                disconnectAllButton: "모두 해제",
                dropSection: "양방향 파일 · 메모 드롭",
                shareFileButton: "Mac 파일 공유 추가…",
                incomingFolderLabel: "받은 파일 저장 폴더",
                chooseFolderButton: "폴더 변경…",
                openFolderButton: "Finder에서 열기",
                clearDropButton: "기록 비우기",
                emptyDropMessage: "아직 주고받은 메모나 파일이 없습니다. Mac에서 파일을 추가하거나 폰 브라우저에서 텍스트·사진·파일을 보내 보세요.",
                capabilitiesSection: "허용 기능 (기본 안전 모드)",
                clipboardToggle: "양방향 클립보드 실시간 공유",
                clipboardCaption: "Mac과 연결된 브라우저 사이에서 텍스트 클립보드를 실시간 동기화합니다. 암호 관리자(Concealed/Transient) 항목은 자동으로 제외됩니다.",
                dropFilesToggle: "양방향 파일 · 사진 · 메모 드롭",
                dropFilesCaption: "메모·링크·사진·파일(최대 200 MB)을 채팅처럼 주고받고 받은 파일을 지정 폴더에 자동 저장합니다.",
                mediaToggle: "미디어 재생 · 시스템 볼륨 · 밝기 리모컨",
                mediaCaption: "스마트폰에서 재생/일시정지·이전/다음 곡·시스템 음량·음소거·화면 밝기를 조절합니다.",
                remoteInputToggle: "원격 트랙패드 · 키보드 입력 허용",
                remoteInputCaption: "브라우저 터치패드로 Mac 커서 이동·클릭·우클릭·스크롤 및 한글/영문 텍스트·단축키 입력을 허용합니다. (전역 입력 후킹 없음)",
                accessibilityMissingNote: "원격 트랙패드·키보드 입력에는 macOS 손쉬운 사용 권한이 필요합니다.",
                openAccessibilityButton: "손쉬운 사용 설정 열기",
                powerToggle: "원격 화면 잠금 · 디스플레이 절전 허용",
                powerCaption: "연결된 기기에서 확인 창을 거쳐 Mac 화면을 잠그거나 디스플레이를 절전 상태로 전환할 수 있습니다.",
                securityFooter: "로컬 Wi-Fi 모드는 사설망 내 HTTP로 동작하므로 신뢰하는 개인 Wi-Fi에서만 사용하세요. 공용 Wi-Fi 등에서는 WireGuard 암호화 경로를 사용하는 ‘Tailscale 전용’ 모드를 권장합니다. 모든 페어링은 1회용·자동 만료 PIN 및 QR 토큰, 전역/IP별 시도 제한, HttpOnly 세션 쿠키 및 CSRF 검증으로 보호됩니다.",
                commandToggleDeskHub: "데스크 허브 켜기/끄기"
            )
        default:
            return DeskHubStrings(
                pageTitle: "Desk Hub (Zero-Install Web)",
                subtitle: "Connect any iPhone, iPad, Android, or PC browser with a single QR scan or 6-digit PIN for bidirectional clipboard, file & note drop, remote trackpad/keyboard, media/volume, and lock/sleep controls.",
                hubDescription: "Connect phones, tablets, and PCs via browser QR/PIN with zero client install for clipboard sync, file drop, remote trackpad/keyboard, media, and lock controls.",
                masterSection: "Desk Hub Control",
                enableToggle: "Enable Desk Hub",
                enableCaption: "When off, zero sockets, timers, or clipboard watchers run, with zero impact on any existing MacSuite feature.",
                statusRunning: "Running",
                statusStopped: "Stopped",
                connectionSection: "Connection, QR & PIN Pairing",
                networkScopeLabel: "Allowed Network",
                scopeLanAndTailscale: "Local Wi-Fi + Tailscale",
                scopeTailscaleOnly: "Tailscale Only",
                pinLabel: "Pairing PIN (6 digits)",
                regeneratePinButton: "New PIN",
                copyURLButton: "Copy URL",
                copiedNotice: "URL copied.",
                qrCaption: "Scan with an iPhone, iPad, or Android camera to open straight in the browser with no app install. Use ‘Add to Home Screen’ for an app-like experience.",
                lanURLLabel: "Local Wi-Fi URL",
                tailscaleURLLabel: "Tailscale URL",
                devicesSection: "Connected Devices",
                emptyDevicesMessage: "No devices connected yet. Scan the QR code or open the URL above in a browser to pair.",
                disconnectDeviceButton: "Disconnect",
                disconnectAllButton: "Disconnect All",
                dropSection: "Bidirectional File & Note Drop",
                shareFileButton: "Share Mac File…",
                incomingFolderLabel: "Incoming Files Folder",
                chooseFolderButton: "Change…",
                openFolderButton: "Reveal in Finder",
                clearDropButton: "Clear Feed",
                emptyDropMessage: "No notes or files dropped yet. Share a file from this Mac or send text, photos, or files from your phone browser.",
                capabilitiesSection: "Allowed Capabilities (Safe Defaults)",
                clipboardToggle: "Bidirectional Clipboard Sync",
                clipboardCaption: "Syncs text clipboard live between this Mac and paired browsers. Password manager concealed/transient items are automatically skipped.",
                dropFilesToggle: "Bidirectional File, Photo & Note Drop",
                dropFilesCaption: "Exchange notes, links, photos, and files (up to 200 MB) in a chat-like feed with automatic saving into the incoming folder.",
                mediaToggle: "Media, System Volume & Brightness Remote",
                mediaCaption: "Control Play/Pause, Next/Previous track, system volume, mute, and display brightness from your phone.",
                remoteInputToggle: "Allow Remote Trackpad & Keyboard Input",
                remoteInputCaption: "Move cursor, click, right-click, scroll, and type text/shortcuts from a browser touch surface (uses no global event tap).",
                accessibilityMissingNote: "macOS Accessibility permission is required for remote trackpad and keyboard input.",
                openAccessibilityButton: "Open Accessibility Settings",
                powerToggle: "Allow Remote Screen Lock & Display Sleep",
                powerCaption: "Lets paired devices lock this Mac’s screen or sleep the display after an in-browser confirmation.",
                securityFooter: "Local Wi-Fi mode serves plain HTTP on your private LAN and is recommended only on trusted home networks; use ‘Tailscale Only’ for WireGuard-encrypted transport on shared Wi-Fi. Pairing uses single-use auto-expiring PIN/QR tokens, per-IP and global rate limits, HttpOnly cookies, and CSRF validation.",
                commandToggleDeskHub: "Toggle Desk Hub"
            )
        }
    }
}
