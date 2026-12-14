// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum PresentationDrawTool: String, CaseIterable, Codable, Identifiable {
    case pen
    case highlighter
    case arrow
    case rectangle
    case ellipse

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        }
    }
}

enum PresentationInkColor: String, CaseIterable, Codable, Identifiable {
    case red
    case yellow
    case cyan
    case green
    case orange
    case white

    var id: String { rawValue }

    var rgba: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        switch self {
        case .red: return (1.0, 0.24, 0.22, 1.0)
        case .yellow: return (1.0, 0.84, 0.12, 1.0)
        case .cyan: return (0.16, 0.84, 1.0, 1.0)
        case .green: return (0.24, 0.90, 0.44, 1.0)
        case .orange: return (1.0, 0.56, 0.12, 1.0)
        case .white: return (1.0, 1.0, 1.0, 1.0)
        }
    }
}

enum PresentationFocusDimScope: String, CaseIterable, Codable, Identifiable {
    case activeWindowOnly
    case activeAppWindows

    var id: String { rawValue }
}

struct PresentationToolsConfig: Codable, Equatable {
    // Live Screen Annotation
    var defaultTool: PresentationDrawTool = .pen
    var defaultColor: PresentationInkColor = .red
    var strokeWidth: Double = 5.0
    var fadeInkEnabled: Bool = false
    var fadeInkSeconds: Double = 2.5

    // Cursor Spotlight
    var spotlightRadius: Double = 150.0
    var spotlightDimOpacity: Double = 0.62
    var spotlightRingEnabled: Bool = true
    var spotlightClickRippleEnabled: Bool = true

    // Window Focus Dim (HazeOver-style)
    var focusDimOpacity: Double = 0.42
    var focusDimScope: PresentationFocusDimScope = .activeWindowOnly
    var focusDimCornerRadius: Double = 12.0

    var sanitizedStrokeWidth: CGFloat {
        CGFloat(min(max(strokeWidth, 2.0), 24.0))
    }

    var sanitizedFadeSeconds: TimeInterval {
        min(max(fadeInkSeconds, 0.8), 10.0)
    }

    var sanitizedSpotlightRadius: CGFloat {
        CGFloat(min(max(spotlightRadius, 60.0), 360.0))
    }

    var sanitizedSpotlightDimOpacity: CGFloat {
        CGFloat(min(max(spotlightDimOpacity, 0.20), 0.88))
    }

    var sanitizedFocusDimOpacity: CGFloat {
        CGFloat(min(max(focusDimOpacity, 0.10), 0.80))
    }

    var sanitizedFocusDimCornerRadius: CGFloat {
        CGFloat(min(max(focusDimCornerRadius, 0.0), 28.0))
    }

    static func decode(_ data: Data?) -> PresentationToolsConfig {
        guard let data,
              let decoded = try? JSONDecoder().decode(PresentationToolsConfig.self, from: data) else {
            return PresentationToolsConfig()
        }
        return decoded
    }

    func encode() -> Data? {
        try? JSONEncoder().encode(self)
    }
}

struct PresentationStroke: Identifiable, Equatable {
    let id: UUID
    let tool: PresentationDrawTool
    let color: PresentationInkColor
    let lineWidth: CGFloat
    var points: [CGPoint]
    let createdAt: TimeInterval
    let fadesOut: Bool

    init(
        id: UUID = UUID(),
        tool: PresentationDrawTool,
        color: PresentationInkColor,
        lineWidth: CGFloat,
        points: [CGPoint],
        createdAt: TimeInterval,
        fadesOut: Bool
    ) {
        self.id = id
        self.tool = tool
        self.color = color
        self.lineWidth = lineWidth
        self.points = points
        self.createdAt = createdAt
        self.fadesOut = fadesOut
    }

    func opacity(at now: TimeInterval, fadeDuration: TimeInterval) -> CGFloat {
        let baseAlpha: CGFloat = tool == .highlighter ? 0.38 : 0.96
        guard fadesOut else { return baseAlpha }
        let age = max(0, now - createdAt)
        let hold = max(0.3, fadeDuration * 0.45)
        if age <= hold { return baseAlpha }
        let fadeSpan = max(0.25, fadeDuration - hold)
        let progress = min(1.0, (age - hold) / fadeSpan)
        return baseAlpha * CGFloat(1.0 - progress)
    }

    func isExpired(at now: TimeInterval, fadeDuration: TimeInterval) -> Bool {
        guard fadesOut else { return false }
        return (now - createdAt) >= fadeDuration
    }
}

/// Pure geometry helper converting Quartz global (top-left origin) CGWindowList frames
/// into AppKit screen-local (bottom-left origin) cutout rects for Window Focus Dimming.
enum WindowFocusCutoutResolver {
    struct WindowRecord: Equatable {
        let pid: Int32
        let layer: Int
        let alpha: Double
        let boundsTopLeft: CGRect
    }

    /// Converts a Quartz top-left global rect into AppKit bottom-left global coordinates.
    static func appKitGlobalRect(fromQuartz rect: CGRect, primaryScreenMaxY: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenMaxY - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Resolves screen-local cutout rects for the active window (or active app's windows).
    static func cutoutRects(
        windows: [WindowRecord],
        frontmostPID: Int32,
        scope: PresentationFocusDimScope,
        screenFrameAppKit: CGRect,
        primaryScreenMaxY: CGFloat
    ) -> [CGRect] {
        let matching = windows.filter { record in
            record.pid == frontmostPID
                && record.layer == 0
                && record.alpha > 0.01
                && record.boundsTopLeft.width >= 32
                && record.boundsTopLeft.height >= 32
        }
        let selected: [WindowRecord]
        switch scope {
        case .activeWindowOnly:
            selected = matching.first.map { [$0] } ?? []
        case .activeAppWindows:
            selected = matching
        }

        var cutouts: [CGRect] = []
        for win in selected {
            let global = appKitGlobalRect(fromQuartz: win.boundsTopLeft, primaryScreenMaxY: primaryScreenMaxY)
            let clipped = global.intersection(screenFrameAppKit)
            guard !clipped.isNull && clipped.width >= 1 && clipped.height >= 1 else { continue }
            cutouts.append(CGRect(
                x: clipped.origin.x - screenFrameAppKit.origin.x,
                y: clipped.origin.y - screenFrameAppKit.origin.y,
                width: clipped.width,
                height: clipped.height
            ))
        }
        return cutouts
    }
}
