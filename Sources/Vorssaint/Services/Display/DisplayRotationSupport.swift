// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Standard 90-degree macOS display rotation orientations.
enum DisplayRotationAngle: Int, CaseIterable, Identifiable, Codable, Hashable {
    case deg0 = 0
    case deg90 = 90
    case deg180 = 180
    case deg270 = 270

    var id: Int { rawValue }

    init(clampingDegrees raw: Double) {
        let normalized = ((Int(raw.rounded()) % 360) + 360) % 360
        switch normalized {
        case 45..<135: self = .deg90
        case 135..<225: self = .deg180
        case 225..<315: self = .deg270
        default: self = .deg0
        }
    }

    var nextClockwise: DisplayRotationAngle {
        switch self {
        case .deg0: return .deg90
        case .deg90: return .deg180
        case .deg180: return .deg270
        case .deg270: return .deg0
        }
    }

    var shortLabel: String {
        "\(rawValue)°"
    }

    func localizedLabel(korean: Bool) -> String {
        switch self {
        case .deg0: return korean ? "0° (기본)" : "0° (Standard)"
        case .deg90: return korean ? "90° (세로)" : "90° (Portrait)"
        case .deg180: return korean ? "180° (반전)" : "180° (Flipped)"
        case .deg270: return korean ? "270° (세로 반대)" : "270° (Portrait Alt)"
        }
    }
}

enum DisplayRotationShortcutAction: String, CaseIterable, Identifiable, Codable, Hashable {
    case cycleClockwise
    case set0
    case set90
    case set180
    case set270

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .cycleClockwise: return korean ? "시계 방향 90° 회전" : "Rotate 90° clockwise"
        case .set0: return korean ? "0° (기본 가로)" : "Rotate to 0°"
        case .set90: return korean ? "90° (세로)" : "Rotate to 90°"
        case .set180: return korean ? "180° (상하 반전)" : "Rotate to 180°"
        case .set270: return korean ? "270° (세로 반대)" : "Rotate to 270°"
        }
    }

    func targetAngle(from current: DisplayRotationAngle) -> DisplayRotationAngle {
        switch self {
        case .cycleClockwise: return current.nextClockwise
        case .set0: return .deg0
        case .set90: return .deg90
        case .set180: return .deg180
        case .set270: return .deg270
        }
    }
}

struct DisplayRotationShortcutRule: Codable, Equatable, Identifiable {
    let monitorKey: String
    var monitorName: String
    let action: DisplayRotationShortcutAction
    var shortcutStorage: String
    var enabled: Bool

    var id: String { "\(monitorKey)::\(action.rawValue)" }
}

struct PersistedDisplayRotationRevert: Codable, Equatable {
    let monitorKey: String
    let displayID: UInt32
    let previousAngle: DisplayRotationAngle
    let deadline: Date
}

/// Pure, hardware-independent helper functions for stable monitor identifiers,
/// rotation shortcut rule persistence, and crash-safe pending rotation recovery.
enum DisplayRotationSupport {
    /// Builds a stable per-monitor key that distinguishes identical serial-0 external displays
    /// via their CoreGraphics display UUID whenever available.
    static func stableMonitorKey(
        vendor: UInt32,
        model: UInt32,
        serial: UInt32,
        uuidString: String?
    ) -> String {
        if serial != 0 {
            return "\(vendor):\(model):s\(serial)"
        }
        if let uuid = uuidString?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
            return "\(vendor):\(model):u\(uuid.uppercased())"
        }
        return "\(vendor):\(model):0"
    }

    static func encodeRules(_ rules: [DisplayRotationShortcutRule]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(rules),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    static func decodeRules(_ raw: String?) -> [DisplayRotationShortcutRule] {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([DisplayRotationShortcutRule].self, from: data) else {
            return []
        }
        return decoded
    }

    static func encodePendingRevert(_ pending: PersistedDisplayRotationRevert) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(pending),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    static func decodePendingRevert(_ raw: String?) -> PersistedDisplayRotationRevert? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PersistedDisplayRotationRevert.self, from: data)
    }

    static func upsertRule(
        in rules: [DisplayRotationShortcutRule],
        monitorKey: String,
        monitorName: String,
        action: DisplayRotationShortcutAction,
        shortcutStorage: String?
    ) -> [DisplayRotationShortcutRule] {
        let targetID = "\(monitorKey)::\(action.rawValue)"
        var updated = rules.filter { $0.id != targetID }
        if let storage = shortcutStorage?.trimmingCharacters(in: .whitespacesAndNewlines), !storage.isEmpty {
            // Avoid duplicate bindings for the exact same shortcut across monitors/actions.
            updated.removeAll { $0.shortcutStorage == storage }
            updated.append(DisplayRotationShortcutRule(
                monitorKey: monitorKey,
                monitorName: monitorName,
                action: action,
                shortcutStorage: storage,
                enabled: true
            ))
        }
        return updated
    }
}
