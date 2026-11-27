// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum ThumbWheelZoomMethod: String, Codable, CaseIterable, Identifiable, Hashable {
    /// Chooses pinch-zoom vs Cmd+ / Cmd- automatically per frontmost application.
    case automatic
    /// Synthesizes macOS magnify (pinch) gesture events (smooth in browsers, Preview, Obsidian).
    case pinchGesture
    /// Sends Cmd+= / Cmd+- keystrokes (reliable in Office, editors, terminals, Electron apps).
    case commandPlusMinus

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> ThumbWheelZoomMethod {
        guard let raw, let val = ThumbWheelZoomMethod(rawValue: raw) else { return .automatic }
        return val
    }
}

struct ThumbWheelZoomSettings: Codable, Equatable {
    var enabled: Bool = false
    var invertDirection: Bool = false
    /// Sensitivity multiplier (`0.5 ... 3.0`, default `1.0`).
    var sensitivity: Double = 1.0
    /// Rate cap in zoom steps per second (`4 ... 30`, default `14`) so fast wheel flicks never queue lag.
    var maxStepsPerSecond: Double = 14.0
    var defaultMethod: ThumbWheelZoomMethod = .automatic
    var perAppMethodOverrides: [String: ThumbWheelZoomMethod] = [:]

    var sanitizedSensitivity: Double {
        guard sensitivity.isFinite else { return 1.0 }
        return min(3.0, max(0.5, sensitivity))
    }

    var sanitizedMaxStepsPerSecond: Double {
        guard maxStepsPerSecond.isFinite else { return 14.0 }
        return min(30.0, max(4.0, maxStepsPerSecond))
    }
}

/// Pure, unit-testable continuous horizontal/thumb-wheel zoom accumulator with
/// direction-reversal reset, configurable sensitivity, rate capping, and per-app zoom strategy.
struct ThumbWheelZoomAccumulator {
    static let quietResetNanoseconds: UInt64 = 400_000_000 // 400ms pause clears stale remainder
    static let baseThreshold: Double = 12.0

    private var remainder: Double = 0
    private var lastEventTimestamp: UInt64?
    private var lastEmitTimestamp: UInt64?
    private var lastDirection: Int = 0 // +1 zoom in, -1 zoom out

    mutating func reset() {
        remainder = 0
        lastEventTimestamp = nil
        lastEmitTimestamp = nil
        lastDirection = 0
    }

    /// Consumes a signed horizontal delta and returns the zoom step direction (`+1` = zoom in, `-1` = zoom out, `0` = wait).
    mutating func consume(horizontalDelta rawDelta: Double,
                          timestamp: UInt64,
                          invertDirection: Bool,
                          sensitivity: Double,
                          maxStepsPerSecond: Double) -> Int {
        guard rawDelta.isFinite, rawDelta != 0 else { return 0 }

        if let prev = lastEventTimestamp,
           timestamp < prev || (timestamp - prev) > Self.quietResetNanoseconds {
            remainder = 0
            lastDirection = 0
        }
        lastEventTimestamp = timestamp

        let signed = invertDirection ? -rawDelta : rawDelta
        let dir = signed > 0 ? 1 : -1
        // Immediate direction reversal drops leftover momentum in the old direction.
        if lastDirection != 0 && dir != lastDirection {
            remainder = 0
        }
        lastDirection = dir

        let sens = min(3.0, max(0.5, sensitivity.isFinite ? sensitivity : 1.0))
        remainder += abs(signed) * sens

        guard remainder >= Self.baseThreshold else { return 0 }

        let cap = min(30.0, max(4.0, maxStepsPerSecond.isFinite ? maxStepsPerSecond : 14.0))
        let minIntervalNs = UInt64((1_000_000_000.0 / cap).rounded())
        if let lastEmit = lastEmitTimestamp,
           timestamp >= lastEmit,
           (timestamp - lastEmit) < minIntervalNs {
            // Cap accumulated remainder so stopping the wheel stops zooming immediately.
            remainder = min(remainder, Self.baseThreshold)
            return 0
        }

        remainder = max(0, remainder - Self.baseThreshold)
        // Clamp backlog to at most one pending threshold so rapid spins never coast after stopping.
        remainder = min(remainder, Self.baseThreshold * 0.5)
        lastEmitTimestamp = timestamp
        return dir
    }

    /// Chooses the best zoom dispatch method for `bundleID`.
    static func resolvedMethod(for bundleID: String?,
                               settings: ThumbWheelZoomSettings) -> ThumbWheelZoomMethod {
        if let bid = bundleID, let override = settings.perAppMethodOverrides[bid], override != .automatic {
            return override
        }
        if settings.defaultMethod != .automatic {
            return settings.defaultMethod
        }
        guard let bid = bundleID?.lowercased() else { return .commandPlusMinus }
        let pinchPreferredPrefixes = [
            "com.apple.preview",
            "com.apple.photos",
            "com.apple.maps",
            "com.apple.freeform",
            "com.figma.desktop",
            "com.adobe.",
            "com.seriflabs.",
        ]
        if pinchPreferredPrefixes.contains(where: { bid.hasPrefix($0) }) {
            return .pinchGesture
        }
        return .commandPlusMinus
    }

    /// Dispatches one continuous zoom step to the frontmost app using the resolved method.
    static func dispatchZoomStep(direction: Int, method: ThumbWheelZoomMethod) {
        guard direction != 0 else { return }
        switch method {
        case .commandPlusMinus, .automatic:
            let keyCode = direction > 0 ? CGKeyCode(kVK_ANSI_Equal) : CGKeyCode(kVK_ANSI_Minus)
            postCommandKey(keyCode: keyCode)
        case .pinchGesture:
            let point = CGEvent(source: nil)?.location
            let mag = direction > 0 ? 0.12 : -0.12
            postPinchGesture(phase: 1, magnification: 0, at: point)
            postPinchGesture(phase: 2, magnification: mag, at: point)
            postPinchGesture(phase: 4, magnification: 0, at: point)
        }
    }

    private static func postCommandKey(keyCode: CGKeyCode) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.setIntegerValueField(.eventSourceUserData, value: 0x564F5253)
        up.setIntegerValueField(.eventSourceUserData, value: 0x564F5253)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }

    private static func postPinchGesture(phase: Int64, magnification: Double, at point: CGPoint?) {
        guard let gesture = CGEvent(source: nil),
              let gestureType = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue)),
              let subtypeField = CGEventField(rawValue: 110),
              let phaseField = CGEventField(rawValue: 132),
              let magField = CGEventField(rawValue: 113) else {
            return
        }
        if let point { gesture.location = point }
        gesture.type = gestureType
        gesture.setIntegerValueField(subtypeField, value: 8)
        gesture.setIntegerValueField(phaseField, value: phase)
        gesture.setDoubleValueField(magField, value: magnification)
        gesture.post(tap: .cgSessionEventTap)
    }
}
