// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Identifies ANY mappable pointer or Bluetooth controller input:
/// - Standard mouse buttons including Middle Click (2), Back (3), Forward (4), and extra buttons (5...31)
/// - Side/Thumb wheel left & right one-shot triggers
/// - Logitech HID++ 2.0 diverted controls (e.g. MX Master 3S Top 0x00C4, Thumb 0x00C3)
/// - Any generic Bluetooth/USB HID controller, presenter, or remote button (`usagePage` + `usage`)
enum MouseInputControl: Codable, Equatable, Hashable {
    case mouseButton(Int64) // 2...31 (2 = Middle, 3 = Back, 4 = Forward, 5...31 = extra)
    case sideWheelLeft
    case sideWheelRight
    case logitechCID(UInt16)
    case hidButton(usagePage: UInt32, usage: UInt32, label: String)

    var dedupKey: String {
        switch self {
        case let .mouseButton(btn):
            return "btn:\(btn)"
        case .sideWheelLeft:
            return "wheel:left"
        case .sideWheelRight:
            return "wheel:right"
        case let .logitechCID(cid):
            if let cgBtn = LogitechHIDPPSupport.matchingCGButton(forCID: cid) {
                return "btn:\(cgBtn)"
            }
            return String(format: "cid:%04X", cid)
        case let .hidButton(page, usage, _):
            return "hid:\(page):\(usage)"
        }
    }

    var cgButtonNumber: Int64? {
        guard case let .mouseButton(btn) = self else { return nil }
        return btn
    }

    var logitechCIDValue: UInt16? {
        guard case let .logitechCID(cid) = self else { return nil }
        return cid
    }

    /// True for standard macOS mouse buttons (Middle/Back/Forward/Extra) and horizontal/side wheel.
    /// Logitech HID++ CIDs and generic raw HID controller buttons are retired in v1.5.0 in favor
    /// of vendor companion software (e.g. Logi Options+).
    var isStandardMouseControl: Bool {
        switch self {
        case .mouseButton, .sideWheelLeft, .sideWheelRight:
            return true
        case .logitechCID, .hidButton:
            return false
        }
    }

    func displayName(korean: Bool) -> String {
        switch self {
        case let .mouseButton(btn):
            switch btn {
            case 2: return korean ? "가운데 버튼 (휠 클릭)" : "Middle Button (Wheel Click)"
            case 3: return korean ? "뒤로 측면 버튼 (버튼 4)" : "Back Side Button (Button 4)"
            case 4: return korean ? "앞으로 측면 버튼 (버튼 5)" : "Forward Side Button (Button 5)"
            default: return korean ? "추가 버튼 \(btn + 1)" : "Extra Button \(btn + 1)"
            }
        case .sideWheelLeft:
            return korean ? "엄지/측면 휠 왼쪽" : "Thumb / Side Wheel Left"
        case .sideWheelRight:
            return korean ? "엄지/측면 휠 오른쪽" : "Thumb / Side Wheel Right"
        case let .logitechCID(cid):
            if let known = LogitechControlID(rawValue: cid) {
                return known.displayName(korean: korean)
            }
            return String(format: "Logitech HID++ (0x%04X)", cid)
        case let .hidButton(page, usage, label):
            if !label.isEmpty { return label }
            return String(format: "BT/HID (0x%X:0x%X)", page, usage)
        }
    }
}

struct MouseControlRule: Codable, Equatable, Identifiable, Hashable {
    let id: UUID
    /// `nil` applies to all mice/controllers; non-nil restricts to a matching device product name.
    var deviceNameFilter: String?
    /// `nil` applies to all apps; non-nil restricts to a specific frontmost app bundle identifier.
    var appBundleID: String?
    var control: MouseInputControl
    var action: MacSuiteInputAction
    var enabled: Bool

    init(id: UUID = UUID(),
         deviceNameFilter: String? = nil,
         appBundleID: String? = nil,
         control: MouseInputControl,
         action: MacSuiteInputAction,
         enabled: Bool = true) {
        self.id = id
        self.deviceNameFilter = deviceNameFilter
        self.appBundleID = appBundleID
        self.control = control
        self.action = action
        self.enabled = enabled
    }
}

enum MouseControlPresetKind: String, CaseIterable, Identifiable {
    case windowSideButtons
    case multiButtonProductivity

    var id: String { rawValue }
}

/// Pure rule resolution, ownership checking, and generic presets for universal mouse & Bluetooth controller mapping.
enum MouseControlProfileSupport {
    /// Resolves the highest-specificity rule matching `control`, `frontmostBundleID`, and `deviceName`.
    /// Priority: (device + app) > (app only) > (device only) > (global default).
    static func matchRule(for control: MouseInputControl,
                          frontmostBundleID: String?,
                          deviceName: String?,
                          in rules: [MouseControlRule]) -> MouseControlRule? {
        var best: MouseControlRule?
        var bestScore = -1

        for rule in rules where rule.enabled && rule.control == control {
            var score = 0
            if let devFilter = rule.deviceNameFilter, !devFilter.isEmpty {
                guard let deviceName, deviceName.localizedCaseInsensitiveContains(devFilter) else { continue }
                score += 1
            }
            if let appFilter = rule.appBundleID, !appFilter.isEmpty {
                guard let frontmostBundleID,
                      frontmostBundleID.caseInsensitiveCompare(appFilter) == .orderedSame else { continue }
                score += 2
            }
            if score > bestScore {
                bestScore = score
                best = rule
            }
        }
        return best
    }

    static func decodeRules(_ data: Data?) -> [MouseControlRule] {
        guard let data,
              let decoded = try? JSONDecoder().decode([MouseControlRule].self, from: data) else {
            return []
        }
        return decoded
    }

    static func encodeRules(_ rules: [MouseControlRule]) -> Data? {
        try? JSONEncoder().encode(rules)
    }

    static func decodeThumbZoom(_ data: Data?) -> ThumbWheelZoomSettings {
        guard let data,
              let decoded = try? JSONDecoder().decode(ThumbWheelZoomSettings.self, from: data) else {
            return ThumbWheelZoomSettings()
        }
        return decoded
    }

    static func encodeThumbZoom(_ settings: ThumbWheelZoomSettings) -> Data? {
        try? JSONEncoder().encode(settings)
    }

    /// Returns true if any enabled universal `MouseControlRule` claims standard CG button `button` (including Middle Click = 2).
    static func claimsStandardButton(_ button: Int64, defaults: UserDefaults = .standard) -> Bool {
        guard button >= 2 && button <= 31,
              defaults.bool(forKey: AppFeature.mouseButtonShortcuts.availabilityKey),
              defaults.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled) else {
            return false
        }
        let rules = decodeRules(defaults.data(forKey: DefaultsKey.mouseControlRules))
        return rules.contains { $0.enabled && $0.control == .mouseButton(button) }
    }

    /// Migrates legacy `mouseButtonShortcuts` dictionary entries (`button -> GlobalShortcut`)
    /// into unified `MouseControlRule` entries without overriding existing rules on the same control.
    static func migrateLegacyShortcuts(legacy: [Int64: GlobalShortcut],
                                       existingRules: [MouseControlRule]) -> [MouseControlRule] {
        guard !legacy.isEmpty else { return existingRules }
        var result = existingRules
        let sortedKeys = legacy.keys.sorted()
        for rawInput in sortedKeys {
            guard let shortcut = legacy[rawInput] else { continue }
            let control: MouseInputControl?
            if rawInput == MouseButtonShortcutSupport.sideWheelLeftInput {
                control = .sideWheelLeft
            } else if rawInput == MouseButtonShortcutSupport.sideWheelRightInput {
                control = .sideWheelRight
            } else if rawInput >= 2 && rawInput <= 31 {
                control = .mouseButton(rawInput)
            } else {
                control = nil
            }
            guard let control else { continue }
            let alreadyClaimed = result.contains { rule in
                rule.enabled
                    && rule.control == control
                    && (rule.appBundleID?.isEmpty ?? true)
                    && (rule.deviceNameFilter?.isEmpty ?? true)
            }
            guard !alreadyClaimed else { continue }
            result.append(MouseControlRule(
                control: control,
                action: .sendShortcut(storageValue: shortcut.storageValue),
                enabled: true
            ))
        }
        return result
    }

    /// Generic public presets using standard mouse buttons only (never touching Logitech HID++ firmware).
    static func presetRules(for kind: MouseControlPresetKind) -> (rules: [MouseControlRule], enableThumbZoom: Bool) {
        switch kind {
        case .windowSideButtons:
            return (
                [
                    MouseControlRule(control: .mouseButton(4), action: .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)),
                    MouseControlRule(control: .mouseButton(3), action: .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)),
                    MouseControlRule(control: .mouseButton(2), action: .closeWindowOrTab(mode: .closeTabOrWindow)),
                ],
                false
            )

        case .multiButtonProductivity:
            return (
                [
                    MouseControlRule(control: .mouseButton(2), action: .closeWindowOrTab(mode: .closeTabOrWindow)),
                    MouseControlRule(control: .mouseButton(4), action: .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)),
                    MouseControlRule(control: .mouseButton(3), action: .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)),
                    MouseControlRule(control: .mouseButton(5), action: .missionControl),
                ],
                true
            )
        }
    }
}
