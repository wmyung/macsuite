// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum WindowDragTargetMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case underPointer
    case frontmostWindow

    var id: String { rawValue }
}

enum CloseWindowActionMode: String, Codable, CaseIterable, Identifiable, Hashable {
    /// Standard Cmd+W (closes active tab in browsers/editors, or active window in single-window apps).
    case closeTabOrWindow
    /// Closes the entire active window (Shift+Cmd+W or AXCloseButton).
    case closeWindow

    var id: String { rawValue }
}

enum MacSuiteAppCommandKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case newTerminalWindow
    case newTextEditorDocument
    case newFinderWindow

    var id: String { rawValue }
}

enum MacSuiteMediaControlKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case playPause
    case nextTrack
    case previousTrack
    case volumeUp
    case volumeDown
    case mute

    var id: String { rawValue }
}

enum DocumentZoomDirection: String, Codable, CaseIterable, Identifiable, Hashable {
    case zoomIn
    case zoomOut
    case resetZoom

    var id: String { rawValue }
}

/// Unified, general-purpose action invoked directly by Keyboard Shortcuts, Mouse Buttons,
/// Bluetooth HID Controllers, or Logitech HID++ diverted buttons.
/// Direct MacSuite actions (Window Layout, Open App/Folder, TailIME, Window Drag) run natively
/// without depending on synthetic keyboard shortcuts.
enum MacSuiteInputAction: Codable, Equatable, Hashable {
    case openApp(bundleID: String, appName: String, toggleHide: Bool)
    case openFolder(path: String, displayName: String)
    case appCommand(kind: MacSuiteAppCommandKind)
    case windowLayout(actionRawValue: String)
    case windowDragMove(target: WindowDragTargetMode)
    case windowDragResize(target: WindowDragTargetMode)
    case closeWindowOrTab(mode: CloseWindowActionMode)
    case missionControl
    case sendShortcut(storageValue: String)
    case toggleKoreanEnglish
    case mediaControl(kind: MacSuiteMediaControlKind)
    case zoomDocument(direction: DocumentZoomDirection)

    /// True for actions that track pointer motion while the button is held down.
    var isHoldDragAction: Bool {
        switch self {
        case .windowDragMove, .windowDragResize: return true
        default: return false
        }
    }

    var windowLayoutAction: WindowLayoutAction? {
        guard case let .windowLayout(raw) = self else { return nil }
        return WindowLayoutAction(rawValue: raw)
    }

    func displayLabel(language: AppLanguage) -> String {
        let isKo = language == .ko
        switch self {
        case let .openApp(_, appName, toggleHide):
            let suffix = toggleHide ? (isKo ? " (열기/숨기기)" : " (Toggle)") : (isKo ? " 열기" : "")
            return isKo ? "앱: \(appName)\(suffix)" : "App: \(appName)\(suffix)"
        case let .openFolder(path, displayName):
            let label = displayName.isEmpty ? (path as NSString).lastPathComponent : displayName
            return isKo ? "폴더 열기: \(label)" : "Open Folder: \(label)"
        case let .appCommand(kind):
            switch kind {
            case .newTerminalWindow: return isKo ? "Terminal 새 창" : "New Terminal Window"
            case .newTextEditorDocument: return isKo ? "새 텍스트 문서 (CotEditor/TextEdit)" : "New Text Document"
            case .newFinderWindow: return isKo ? "Finder 새 창" : "New Finder Window"
            }
        case let .windowLayout(raw):
            if let action = WindowLayoutAction(rawValue: raw) {
                let title = action.title(FeatureStrings.windowLayout(language))
                return isKo ? "창 배치: \(title)" : "Window: \(title)"
            }
            return isKo ? "창 배치: \(raw)" : "Window: \(raw)"
        case let .windowDragMove(target):
            let t = target == .underPointer ? (isKo ? "포인터 아래 창" : "under pointer") : (isKo ? "활성 창" : "frontmost")
            return isKo ? "누른 채 창 이동 (\(t))" : "Drag to Move Window (\(t))"
        case let .windowDragResize(target):
            let t = target == .underPointer ? (isKo ? "포인터 아래 창" : "under pointer") : (isKo ? "활성 창" : "frontmost")
            return isKo ? "누른 채 창 크기 조절 (\(t))" : "Drag to Resize Window (\(t))"
        case let .closeWindowOrTab(mode):
            switch mode {
            case .closeTabOrWindow: return isKo ? "창 / 탭 닫기 (⌘W)" : "Close Tab / Window (⌘W)"
            case .closeWindow: return isKo ? "창 전체 닫기 (⇧⌘W)" : "Close Window (⇧⌘W)"
            }
        case .missionControl:
            return "Mission Control"
        case let .sendShortcut(storageValue):
            if let sc = GlobalShortcut(storageValue: storageValue) {
                return isKo ? "단축키: \(sc.displayString)" : "Shortcut: \(sc.displayString)"
            }
            return isKo ? "단축키" : "Shortcut"
        case .toggleKoreanEnglish:
            return isKo ? "한/영 전환 (TailIME)" : "Switch Korean / English (TailIME)"
        case let .mediaControl(kind):
            switch kind {
            case .playPause: return isKo ? "미디어 재생/일시정지" : "Media Play / Pause"
            case .nextTrack: return isKo ? "다음 트랙" : "Next Track"
            case .previousTrack: return isKo ? "이전 트랙" : "Previous Track"
            case .volumeUp: return isKo ? "음량 올리기" : "Volume Up"
            case .volumeDown: return isKo ? "음량 내리기" : "Volume Down"
            case .mute: return isKo ? "음소거 토글" : "Toggle Mute"
            }
        case let .zoomDocument(direction):
            switch direction {
            case .zoomIn: return isKo ? "문서·웹 확대" : "Zoom In"
            case .zoomOut: return isKo ? "문서·웹 축소" : "Zoom Out"
            case .resetZoom: return isKo ? "확대 초기화 (100%)" : "Reset Zoom (100%)"
            }
        }
    }

    var symbolName: String {
        switch self {
        case .openApp: return "app.badge"
        case .openFolder: return "folder"
        case .appCommand: return "terminal"
        case .windowLayout: return "rectangle.3.group"
        case .windowDragMove: return "arrow.up.and.down.and.arrow.left.and.right"
        case .windowDragResize: return "arrow.up.left.and.arrow.down.right"
        case .closeWindowOrTab: return "xmark.square"
        case .missionControl: return "rectangle.3.offgrid"
        case .sendShortcut: return "keyboard"
        case .toggleKoreanEnglish: return "character.bubble"
        case .mediaControl: return "playpause"
        case .zoomDocument: return "plus.magnifyingglass"
        }
    }
}
