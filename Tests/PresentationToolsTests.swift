// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum PresentationToolsTests {
    static func run(_ suite: TestSuite) {
        // 1. Config Codable round-trip & sanitization clamping
        var cfg = PresentationToolsConfig()
        cfg.defaultTool = .arrow
        cfg.defaultColor = .cyan
        cfg.strokeWidth = 99
        cfg.fadeInkEnabled = true
        cfg.fadeInkSeconds = 0.1
        cfg.spotlightRadius = 999
        cfg.spotlightDimOpacity = 0.99
        cfg.focusDimOpacity = 0.02
        cfg.focusDimScope = .activeAppWindows
        let decoded = PresentationToolsConfig.decode(cfg.encode())
        suite.expect(decoded == cfg
                     && decoded.sanitizedStrokeWidth == 24.0
                     && decoded.sanitizedFadeSeconds == 0.8
                     && decoded.sanitizedSpotlightRadius == 360.0
                     && decoded.sanitizedSpotlightDimOpacity == 0.88
                     && decoded.sanitizedFocusDimOpacity == 0.10,
                     "PresentationToolsConfig round-trips and clamps geometry/opacity bounds")

        // 2. Stroke fade-out opacity & expiration
        let persistent = PresentationStroke(
            tool: .highlighter,
            color: .yellow,
            lineWidth: 16,
            points: [.zero, CGPoint(x: 50, y: 50)],
            createdAt: 100,
            fadesOut: false
        )
        suite.expect(abs(persistent.opacity(at: 999, fadeDuration: 2.0) - 0.38) < 0.01
                     && !persistent.isExpired(at: 999, fadeDuration: 2.0),
                     "non-fading highlighter stroke keeps translucent alpha and never expires")

        let laser = PresentationStroke(
            tool: .pen,
            color: .red,
            lineWidth: 5,
            points: [.zero, CGPoint(x: 50, y: 50)],
            createdAt: 100,
            fadesOut: true
        )
        suite.expect(laser.opacity(at: 100.5, fadeDuration: 2.0) > 0.9
                     && laser.opacity(at: 101.6, fadeDuration: 2.0) < 0.5
                     && laser.isExpired(at: 102.0, fadeDuration: 2.0),
                     "fading laser stroke holds initially, fades smoothly, and expires on schedule")

        // 3. WindowFocusCutoutResolver Quartz top-left -> AppKit screen-local cutout geometry
        let primaryMaxY: CGFloat = 1080
        let mainScreen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let windows: [WindowFocusCutoutResolver.WindowRecord] = [
            // Frontmost app main window at Quartz (100, 180, 800, 600) -> AppKit y = 1080 - 180 - 600 = 300
            .init(pid: 42, layer: 0, alpha: 1.0, boundsTopLeft: CGRect(x: 100, y: 180, width: 800, height: 600)),
            // Frontmost app secondary window
            .init(pid: 42, layer: 0, alpha: 1.0, boundsTopLeft: CGRect(x: 1000, y: 80, width: 500, height: 400)),
            // Menu bar / overlay window (layer != 0) should be ignored
            .init(pid: 42, layer: 25, alpha: 1.0, boundsTopLeft: CGRect(x: 0, y: 0, width: 1920, height: 24)),
            // Other app window
            .init(pid: 99, layer: 0, alpha: 1.0, boundsTopLeft: CGRect(x: 0, y: 0, width: 1200, height: 900)),
        ]

        let singleCutout = WindowFocusCutoutResolver.cutoutRects(
            windows: windows,
            frontmostPID: 42,
            scope: .activeWindowOnly,
            screenFrameAppKit: mainScreen,
            primaryScreenMaxY: primaryMaxY
        )
        suite.expect(singleCutout == [CGRect(x: 100, y: 300, width: 800, height: 600)],
                     "activeWindowOnly resolves exact AppKit cutout for frontmost main window only")

        let appCutouts = WindowFocusCutoutResolver.cutoutRects(
            windows: windows,
            frontmostPID: 42,
            scope: .activeAppWindows,
            screenFrameAppKit: mainScreen,
            primaryScreenMaxY: primaryMaxY
        )
        suite.expect(appCutouts.count == 2
                     && appCutouts[1] == CGRect(x: 1000, y: 600, width: 500, height: 400),
                     "activeAppWindows includes all layer-0 visible windows of frontmost app and excludes non-zero layers")

        // 4. Localization coverage
        for lang in [AppLanguage.ko, .enUS] {
            let s = FeatureStrings.presentationTools(lang)
            suite.expect(!s.pageTitle.isEmpty && !s.drawModeTitle.isEmpty && !s.spotlightModeTitle.isEmpty && !s.focusDimModeTitle.isEmpty,
                         "PresentationToolsStrings provides non-empty strings for \(lang)")
        }
    }
}
