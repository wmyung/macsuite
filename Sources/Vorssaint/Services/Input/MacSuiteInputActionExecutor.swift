// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Shared execution engine invoked by KeyboardMapperService, MouseButtonShortcutService,
/// HIDControllerInputService, and LogitechHIDPPService.
enum MacSuiteInputActionExecutor {
    static func execute(_ action: MacSuiteInputAction) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { execute(action) }
            return
        }
        switch action {
        case let .openApp(bundleID, appName, toggleHide):
            openOrActivateApp(bundleID: bundleID, appName: appName, toggleHide: toggleHide)

        case let .openFolder(path, _):
            let expanded = (path as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            // Strictly require a real directory and never launch macOS file packages (.app, .prefPane, etc.).
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir),
                  isDir.boolValue,
                  !NSWorkspace.shared.isFilePackage(atPath: expanded) else {
                return
            }
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            NSWorkspace.shared.open(url)

        case let .appCommand(kind):
            runAppCommand(kind)

        case let .windowLayout(raw):
            guard let layoutAction = WindowLayoutAction(rawValue: raw) else { return }
            _ = WindowLayoutService.shared.apply(layoutAction)

        case .windowDragMove, .windowDragResize:
            // Handled continuously during hold-drag by MouseButtonShortcutService + WindowLayoutService.
            break

        case let .closeWindowOrTab(mode):
            switch mode {
            case .closeTabOrWindow:
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_W), flags: .maskCommand)
            case .closeWindow:
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_W), flags: [.maskCommand, .maskShift])
            }

        case .missionControl:
            triggerMissionControl()

        case let .sendShortcut(storageValue):
            if let shortcut = GlobalShortcut(storageValue: storageValue, requiringModifier: false) {
                postKeyCombo(keyCode: CGKeyCode(shortcut.keyCode), flags: shortcut.modifiers.cgFlags)
            }

        case .toggleKoreanEnglish:
            TailIMEService.shared.toggleLocalLanguage()

        case let .mediaControl(kind):
            postMediaKey(kind)

        case let .zoomDocument(direction):
            switch direction {
            case .zoomIn:
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_Equal), flags: .maskCommand)
            case .zoomOut:
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_Minus), flags: .maskCommand)
            case .resetZoom:
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_0), flags: .maskCommand)
            }
        }
    }

    static func openOrActivateApp(bundleID: String, appName: String, toggleHide: Bool) {
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if toggleHide,
           let front = NSWorkspace.shared.frontmostApplication,
           ((!trimmedBundle.isEmpty && front.bundleIdentifier == trimmedBundle)
            || (!appName.isEmpty && front.localizedName?.caseInsensitiveCompare(appName) == .orderedSame)) {
            front.hide()
            return
        }

        // Always prefer `NSWorkspace.openApplication(at:configuration:)` with `activates = true`:
        // on macOS 14+, cooperative activation can refuse `NSRunningApplication.activate` from an
        // accessory menu bar app, whereas `openApplication` sends the system reopen event, switching
        // Spaces, restoring minimized windows, and creating a window if the app has none open.
        if let appURL = resolveApplicationURL(bundleID: trimmedBundle, appName: appName) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            return
        }

        if !trimmedBundle.isEmpty,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: trimmedBundle).first {
            running.unhide()
            running.activate(options: [.activateAllWindows])
        }
    }

    static func isApplicationInstalled(bundleID: String, appName: String) -> Bool {
        resolveApplicationURL(bundleID: bundleID, appName: appName) != nil
    }

    static func resolveApplicationURL(bundleID: String, appName: String) -> URL? {
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBundle.isEmpty {
            if let runningURL = NSRunningApplication.runningApplications(withBundleIdentifier: trimmedBundle).first?.bundleURL {
                return runningURL
            }
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmedBundle) {
                return appURL
            }
        }
        let cleanName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return nil }
        let searchDirs = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications"),
        ]
        let fileName = cleanName.hasSuffix(".app") ? cleanName : "\(cleanName).app"
        for dir in searchDirs {
            let candidate = (dir as NSString).appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    private static func runAppCommand(_ kind: MacSuiteAppCommandKind) {
        switch kind {
        case .newTerminalWindow:
            let script = """
            tell application "Terminal"
                do script ""
                activate
            end tell
            """
            runAppleScriptAsync(script)

        case .newTextEditorDocument:
            let hasCotEditor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.coteditor.CotEditor") != nil
            let appName = hasCotEditor ? "CotEditor" : "TextEdit"
            let script = """
            tell application "\(appName)"
                make new document
                activate
            end tell
            """
            runAppleScriptAsync(script)

        case .newFinderWindow:
            let script = """
            tell application "Finder"
                make new Finder window
                activate
            end tell
            """
            runAppleScriptAsync(script)
        }
    }

    private static func runAppleScriptAsync(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var errorInfo: NSDictionary?
            if let script = NSAppleScript(source: source) {
                script.executeAndReturnError(&errorInfo)
            }
        }
    }

    static func triggerMissionControl() {
        // First try macOS's own configured Mission Control keyboard shortcut if enabled,
        // otherwise fall back to launching the Mission Control system app directly.
        if let shortcut = SpaceWindowBridge.overviewShortcut(.missionControl) {
            SpaceWindowBridge.pressSpaceShortcut(shortcut)
            return
        }
        let mcURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        if FileManager.default.fileExists(atPath: mcURL.path) {
            NSWorkspace.shared.openApplication(at: mcURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: 0x564F5253)
        up.setIntegerValueField(.eventSourceUserData, value: 0x564F5253)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }

    private static func postMediaKey(_ kind: MacSuiteMediaControlKind) {
        let nxKey: Int32
        switch kind {
        case .playPause: nxKey = 16 // NX_KEYTYPE_PLAY
        case .nextTrack: nxKey = 17 // NX_KEYTYPE_NEXT
        case .previousTrack: nxKey = 18 // NX_KEYTYPE_PREVIOUS
        case .volumeUp: nxKey = 0   // NX_KEYTYPE_SOUND_UP
        case .volumeDown: nxKey = 1 // NX_KEYTYPE_SOUND_DOWN
        case .mute: nxKey = 7       // NX_KEYTYPE_MUTE
        }
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((nxKey << 16) | ((down ? 0xA : 0xB) << 8))
            if let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent {
                event.post(tap: .cgSessionEventTap)
            }
        }
        post(down: true)
        post(down: false)
    }
}
