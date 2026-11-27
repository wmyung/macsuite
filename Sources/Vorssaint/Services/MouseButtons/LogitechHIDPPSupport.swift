// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Known Logitech HID++ 2.0 Control IDs (CIDs) for MX Master / MX Anywhere / Ergo mice.
enum LogitechControlID: UInt16, CaseIterable, Identifiable, Codable {
    case middleButton = 0x0052
    case backButton = 0x0053
    case forwardButton = 0x0056
    case gestureThumbButton = 0x00C3
    case smartShiftTopButton = 0x00C4

    var id: UInt16 { rawValue }

    func displayName(korean: Bool) -> String {
        switch self {
        case .middleButton: return korean ? "휠 클릭 (HID++ 0x0052)" : "Middle Click (HID++ 0x0052)"
        case .backButton: return korean ? "뒤로 버튼 (HID++ 0x0053)" : "Back Button (HID++ 0x0053)"
        case .forwardButton: return korean ? "앞으로 버튼 (HID++ 0x0056)" : "Forward Button (HID++ 0x0056)"
        case .gestureThumbButton: return korean ? "엄지 제스처 버튼 (HID++ 0x00C3)" : "Thumb Gesture Button (HID++ 0x00C3)"
        case .smartShiftTopButton: return korean ? "맨 위 버튼 (HID++ 0x00C4)" : "Top SmartShift Button (HID++ 0x00C4)"
        }
    }
}

/// Pure, unit-testable Logitech HID++ 2.0 protocol packet builder, response parser,
/// diverted-button transition detector, and CGEvent/HID++ deduplicator.
enum LogitechHIDPPSupport {
    static let logitechVendorID = 0x046D
    static let shortReportID: UInt8 = 0x10
    static let longReportID: UInt8 = 0x11
    static let shortReportLength = 7
    static let longReportLength = 20
    static let softwareID: UInt8 = 0x0A
    static let rootFeatureIndex: UInt8 = 0x00
    static let reprogControlsV4FeatureID: UInt16 = 0x1B04
    static let hiResWheelFeatureID: UInt16 = 0x2121
    static let thumbWheelFeatureID: UInt16 = 0x2150

    /// Builds a HID++ 2.0 Root `getFeature(featureID)` long report (20 bytes, ID `0x11`).
    /// Long reports are accepted by both Bolt/Unifying USB receivers and direct Bluetooth (`0xFF43`) mice.
    static func buildGetFeatureReport(deviceIndex: UInt8, featureID: UInt16) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: longReportLength)
        report[0] = longReportID
        report[1] = deviceIndex
        report[2] = rootFeatureIndex
        report[3] = (0x00 << 4) | (softwareID & 0x0F) // function 0: getFeature
        report[4] = UInt8((featureID >> 8) & 0xFF)
        report[5] = UInt8(featureID & 0xFF)
        return report
    }

    /// Parses a Root `getFeature` response, returning the assigned feature index (1...255) or nil if unsupported.
    static func parseGetFeatureResponse(_ bytes: [UInt8], expectedDeviceIndex: UInt8) -> UInt8? {
        guard bytes.count >= shortReportLength,
              (bytes[0] == shortReportID || bytes[0] == longReportID),
              bytes[1] == expectedDeviceIndex,
              bytes[2] == rootFeatureIndex,
              (bytes[3] >> 4) == 0x00 else {
            return nil
        }
        let featureIdx = bytes[4]
        return featureIdx == 0 ? nil : featureIdx
    }

    /// Builds a `REPROG_CONTROLS_V4` (`0x1B04`) `setCidReporting` (function `0x03`) long report (20 bytes).
    /// Setting `divert: true` writes flags `0x03` (`divert | dvalid`); `divert: false` writes `0x02` (`dvalid` with `divert=0`)
    /// to cleanly restore the button back to firmware default behavior.
    static func buildSetCidReportingReport(deviceIndex: UInt8,
                                           featureIndex: UInt8,
                                           cid: UInt16,
                                           divert: Bool) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: longReportLength)
        report[0] = longReportID
        report[1] = deviceIndex
        report[2] = featureIndex
        report[3] = (0x03 << 4) | (softwareID & 0x0F) // function 3: setCidReporting
        report[4] = UInt8((cid >> 8) & 0xFF)
        report[5] = UInt8(cid & 0xFF)
        report[6] = divert ? 0x03 : 0x02 // bit0=divert, bit1=dvalid
        return report
    }

    /// Parses a `REPROG_CONTROLS_V4` `divertedButtonsEvent` (function `0x00`), returning active pressed CIDs.
    static func parseDivertedButtonsEvent(_ bytes: [UInt8],
                                          expectedDeviceIndex: UInt8,
                                          reprogFeatureIndex: UInt8) -> [UInt16]? {
        guard bytes.count >= shortReportLength,
              (bytes[0] == shortReportID || bytes[0] == longReportID),
              bytes[1] == expectedDeviceIndex,
              bytes[2] == reprogFeatureIndex,
              (bytes[3] >> 4) == 0x00 else {
            return nil
        }
        var pressed: [UInt16] = []
        // Up to 4 big-endian 16-bit CIDs starting at byte 4 (terminated by 0x0000).
        var offset = 4
        while offset + 1 < bytes.count && pressed.count < 4 {
            let cid = (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
            if cid == 0 { break }
            pressed.append(cid)
            offset += 2
        }
        return pressed
    }

    /// Computes rising-edge (newly pressed) and falling-edge (newly released) CIDs from consecutive reports.
    static func cidTransitions(previous: Set<UInt16>,
                               current: Set<UInt16>) -> (pressed: [UInt16], released: [UInt16]) {
        let pressed = current.subtracting(previous).sorted()
        let released = previous.subtracting(current).sorted()
        return (pressed, released)
    }

    /// Maps standard mouse button numbers that overlap with Logitech CIDs for deduplication.
    static func matchingCGButton(forCID cid: UInt16) -> Int64? {
        switch cid {
        case LogitechControlID.middleButton.rawValue: return 2
        case LogitechControlID.backButton.rawValue: return 3
        case LogitechControlID.forwardButton.rawValue: return 4
        default: return nil
        }
    }
}

/// Prevents double-triggering when both a standard CGEvent and a HID++ report arrive
/// for the same physical press within `windowNanoseconds` (default 45ms).
struct HIDPPEventDeduplicator {
    static let defaultWindowNanoseconds: UInt64 = 45_000_000
    private var lastFiredByKey: [String: UInt64] = [:]

    mutating func shouldAccept(key: String,
                               at timestamp: UInt64,
                               windowNanoseconds: UInt64 = defaultWindowNanoseconds) -> Bool {
        if let prev = lastFiredByKey[key],
           timestamp >= prev,
           (timestamp - prev) <= windowNanoseconds {
            return false
        }
        lastFiredByKey[key] = timestamp
        return true
    }

    mutating func reset() {
        lastFiredByKey.removeAll()
    }
}
