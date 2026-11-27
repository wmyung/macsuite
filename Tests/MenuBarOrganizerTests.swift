// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum MenuBarOrganizerTests {
    static func run(_ suite: TestSuite) {
        // MARK: Mode & Symbol sanitization
        suite.expect(MenuBarOrganizerMode.sanitized("normal") == .normal, "normal mode parses cleanly")
        suite.expect(MenuBarOrganizerMode.sanitized("enhanced") == .enhanced, "enhanced mode parses cleanly")
        suite.expect(MenuBarOrganizerMode.sanitized("invalid") == .enhanced, "unknown mode falls back to enhanced")
        suite.expect(MenuBarOrganizerMode.sanitized(nil) == .enhanced, "nil mode falls back to enhanced")

        suite.expect(MenuBarOrganizerSymbol.sanitized("chevron") == .chevron, "chevron symbol parses cleanly")
        suite.expect(MenuBarOrganizerSymbol.sanitized("bogus") == .ellipsis, "unknown symbol falls back to ellipsis")
        suite.expect(MenuBarOrganizerSymbol.chevron.sfSymbolName(expanded: false) == "chevron.left",
                     "collapsed chevron points left")
        suite.expect(MenuBarOrganizerSymbol.chevron.sfSymbolName(expanded: true) == "chevron.right",
                     "expanded chevron points right")

        // MARK: Auto-hide delay clamping
        suite.expect(MenuBarOrganizerLayout.sanitizeAutoHideDelay(0.5) == 2, "delay clamps to 2s minimum")
        suite.expect(MenuBarOrganizerLayout.sanitizeAutoHideDelay(120) == 60, "delay clamps to 60s maximum")
        suite.expect(MenuBarOrganizerLayout.sanitizeAutoHideDelay(.nan) == 5, "NaN delay falls back to default 5s")
        suite.expect(MenuBarOrganizerLayout.sanitizeAutoHideDelay(12.4) == 12, "finite delay rounds cleanly")

        // MARK: Hidden item filtering & ordering
        let ownPID: pid_t = 999
        let items: [MenuBarHiddenItemDescriptor] = [
            // Own process item -> excluded
            MenuBarHiddenItemDescriptor(
                id: "999:0", pid: ownPID, bundleIdentifier: "com.wmyung.macsuite", appName: "MacSuite",
                title: "", itemDescription: "MacSuite", frame: CGRect(x: 400, y: 0, width: 24, height: 24), axIndex: 0
            ),
            // Core Control Center item -> excluded by default
            MenuBarHiddenItemDescriptor(
                id: "506:0", pid: 506, bundleIdentifier: "com.apple.controlcenter", appName: "Control Center",
                title: "", itemDescription: "Wi-Fi", frame: CGRect(x: 300, y: 0, width: 28, height: 24), axIndex: 0
            ),
            // Visible item to the right of separator -> excluded
            MenuBarHiddenItemDescriptor(
                id: "200:0", pid: 200, bundleIdentifier: "com.example.visible", appName: "VisibleApp",
                title: "VIS", itemDescription: "", frame: CGRect(x: 1100, y: 0, width: 28, height: 24), axIndex: 0
            ),
            // Hidden item pushed off-screen (negative X) -> included
            MenuBarHiddenItemDescriptor(
                id: "300:0", pid: 300, bundleIdentifier: "com.tailscale.ipn.macsys", appName: "Tailscale",
                title: "", itemDescription: "Tailscale", frame: CGRect(x: -5000, y: 0, width: 26, height: 24), axIndex: 0
            ),
            // Hidden item strictly left of separator (closer to trigger) -> included first
            MenuBarHiddenItemDescriptor(
                id: "400:0", pid: 400, bundleIdentifier: "com.example.slack", appName: "Slack",
                title: "3", itemDescription: "Slack", frame: CGRect(x: 820, y: 0, width: 28, height: 24), axIndex: 0
            ),
            // Zero-size ghost item -> excluded
            MenuBarHiddenItemDescriptor(
                id: "500:0", pid: 500, bundleIdentifier: "com.example.ghost", appName: "Ghost",
                title: "", itemDescription: "", frame: CGRect(x: 500, y: 0, width: 0, height: 24), axIndex: 0
            ),
        ]

        let filtered = MenuBarOrganizerLayout.filterHiddenItems(items, separatorLeftX: 900, ownPID: ownPID)
        suite.expect(filtered.map(\.id) == ["400:0", "300:0"],
                     "hidden items filter excludes own PID, core system items, visible items, and zero-size items, sorted closest-to-trigger first")
        suite.expect(filtered.first?.shortBadgeText == "3", "short title renders as compact badge")
        suite.expect(filtered.last?.displayLabel == "Tailscale", "description/appName used when title is empty")

        // MARK: Enhanced Mode popup frame clamping (notched MacBook & right-edge screen)
        let screenFull = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let screenVisible = CGRect(x: 0, y: 0, width: 1512, height: 944) // 38pt notched menu bar
        let rightEdgeAnchor = CGRect(x: 1470, y: 946, width: 26, height: 36)
        let popup = MenuBarOrganizerLayout.popupFrame(
            anchorFrame: rightEdgeAnchor,
            contentSize: CGSize(width: 300, height: 80),
            screenVisibleFrame: screenVisible,
            screenFullFrame: screenFull
        )
        suite.expect(popup.maxX <= screenFull.maxX - 8, "popup stays within right edge padding")
        suite.expect(popup.minX >= screenFull.minX + 8, "popup stays within left edge padding")
        suite.expect(popup.maxY <= screenVisible.maxY - 6, "popup sits cleanly below notched menu bar")

        // Multi-display secondary monitor at negative X origin
        let secondFull = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let secondVisible = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let leftEdgeAnchor = CGRect(x: -1910, y: 1056, width: 24, height: 24)
        let secondPopup = MenuBarOrganizerLayout.popupFrame(
            anchorFrame: leftEdgeAnchor,
            contentSize: CGSize(width: 260, height: 70),
            screenVisibleFrame: secondVisible,
            screenFullFrame: secondFull
        )
        suite.expect(secondPopup.minX == -1912, "secondary display left edge clamps cleanly")

        // MARK: Interactive pointer region check
        suite.expect(MenuBarOrganizerLayout.pointerInsideInteractiveRegion(
            CGPoint(x: 500, y: 965), screenFrames: [screenFull], popupFrame: popup
        ), "pointer inside menu bar band cancels auto-hide")
        suite.expect(MenuBarOrganizerLayout.pointerInsideInteractiveRegion(
            CGPoint(x: popup.midX, y: popup.midY), screenFrames: [screenFull], popupFrame: popup
        ), "pointer inside Enhanced popup cancels auto-hide")
        suite.expect(!MenuBarOrganizerLayout.pointerInsideInteractiveRegion(
            CGPoint(x: 300, y: 400), screenFrames: [screenFull], popupFrame: popup
        ), "pointer in lower workspace allows auto-hide")

        // MARK: Notch & External Display Auto-Rules + Spacing Presets
        suite.expect(MenuBarSpacingPreset.systemDefault.values == nil, "systemDefault clears custom spacing")
        suite.expect(MenuBarSpacingPreset.compact.values?.spacing == 8 && MenuBarSpacingPreset.tight.values?.spacing == 4,
                     "compact and tight spacing presets map to expected point gaps")
        suite.expect(MenuBarOrganizerLayout.displayAutoAction(
            hasNotchBuiltIn: true, hasExternalDisplay: false,
            autoCollapseOnNotchOnly: true, autoExpandOnExternalDisplay: true
        ) == .collapse, "notch-only built-in display auto-collapses when rule is enabled")
        suite.expect(MenuBarOrganizerLayout.displayAutoAction(
            hasNotchBuiltIn: true, hasExternalDisplay: true,
            autoCollapseOnNotchOnly: true, autoExpandOnExternalDisplay: true
        ) == .expand, "connecting external monitor auto-expands when rule is enabled")
        suite.expect(MenuBarOrganizerLayout.displayAutoAction(
            hasNotchBuiltIn: false, hasExternalDisplay: false,
            autoCollapseOnNotchOnly: true, autoExpandOnExternalDisplay: false
        ) == .noChange, "non-notch desktop without external-expand rule keeps current state")
    }
}
