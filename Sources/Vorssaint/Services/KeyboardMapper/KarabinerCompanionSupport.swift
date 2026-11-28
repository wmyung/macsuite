// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// External keyboard modifier preset generated as a standard Karabiner-Elements complex rule.
enum KarabinerExternalModifierOption: String, Codable, CaseIterable, Identifiable {
    case standard
    case appleAndExternalCycle
    case pcSwapCtrlCmd

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .standard:
            return korean ? "기본 유지" : "Default"
        case .appleAndExternalCycle:
            return korean ? "⌃→⌘ · ⌥→⌃ · ⌘→⌥ (매직키보드 포함 외장)" : "⌃→⌘ · ⌥→⌃ · ⌘→⌥ (All External incl. Magic KB)"
        case .pcSwapCtrlCmd:
            return korean ? "⌃ ↔ ⌘ (비-Apple PC 외장 키보드만)" : "Swap ⌃ ↔ ⌘ (Non-Apple PC External Only)"
        }
    }
}

/// Caps Lock role generated as a standard Karabiner-Elements complex rule.
/// Mutually exclusive with MacSuite/TailIME Caps Lock Korean/English switching.
enum KarabinerCapsLockOption: String, Codable, CaseIterable, Identifiable {
    case standard
    case escape
    case leftControl

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .standard: return korean ? "기본 (Caps Lock)" : "Default"
        case .escape: return "Escape (⎋)"
        case .leftControl: return "Left Control (⌃)"
        }
    }
}

/// User's selected popular low-level Karabiner-Elements toggle rules (Companion Mode).
struct KarabinerCompanionSelection: Codable, Equatable {
    var builtInFnCommandSwap: Bool = false
    var backslashToForwardDelete: Bool = false
    var externalModifierLayout: KarabinerExternalModifierOption = .standard
    var capsLockRole: KarabinerCapsLockOption = .standard
    var rightCommandToF18: Bool = false

    var selectedRuleIDs: [KarabinerCompanionRuleID] {
        var ids: [KarabinerCompanionRuleID] = []
        if builtInFnCommandSwap { ids.append(.builtInFnCommandSwap) }
        if backslashToForwardDelete { ids.append(.backslashToForwardDelete) }
        switch externalModifierLayout {
        case .standard: break
        case .appleAndExternalCycle: ids.append(.externalModifierCycle)
        case .pcSwapCtrlCmd: ids.append(.externalPCSwapCtrlCmd)
        }
        switch capsLockRole {
        case .standard: break
        case .escape: ids.append(.capsLockToEscape)
        case .leftControl: ids.append(.capsLockToLeftControl)
        }
        if rightCommandToF18 { ids.append(.rightCommandToF18) }
        return ids
    }

    var hasAnySelected: Bool { !selectedRuleIDs.isEmpty }
    var selectedCount: Int { selectedRuleIDs.count }
}

/// Deterministic identifiers for MacSuite-generated Karabiner-Elements complex modification rules.
enum KarabinerCompanionRuleID: String, CaseIterable, Hashable {
    case builtInFnCommandSwap
    case backslashToForwardDelete
    case externalModifierCycle
    case externalPCSwapCtrlCmd
    case capsLockToEscape
    case capsLockToLeftControl
    case rightCommandToF18

    var ruleDescription: String {
        switch self {
        case .builtInFnCommandSwap:
            return "[MacSuite] Swap Fn (Globe) <-> Left Command (Built-in Keyboard Only)"
        case .backslashToForwardDelete:
            return "[MacSuite] Backslash (\\) -> Forward Delete (ANSI)"
        case .externalModifierCycle:
            return "[MacSuite] External Keyboard Modifiers: Left Ctrl -> Cmd, Opt -> Ctrl, Cmd -> Opt"
        case .externalPCSwapCtrlCmd:
            return "[MacSuite] Non-Apple External Keyboard: Swap Left Ctrl <-> Left Cmd"
        case .capsLockToEscape:
            return "[MacSuite] Caps Lock -> Escape"
        case .capsLockToLeftControl:
            return "[MacSuite] Caps Lock -> Left Control"
        case .rightCommandToF18:
            return "[MacSuite] Right Command -> F18 (TailIME Korean/English)"
        }
    }
}

/// Read-only inspection result of the user's Karabiner-Elements installation & config.
struct KarabinerCompanionStatus: Equatable {
    let isInstalled: Bool
    let isRunning: Bool
    let configReadable: Bool
    let appliedRuleIDs: Set<KarabinerCompanionRuleID>
    let hasSimpleModificationOnFnOrCmd: Bool
    let hasAnyCapsLockRemap: Bool
    let assetExists: Bool
    let assetPath: String

    static let empty = KarabinerCompanionStatus(
        isInstalled: false,
        isRunning: false,
        configReadable: false,
        appliedRuleIDs: [],
        hasSimpleModificationOnFnOrCmd: false,
        hasAnyCapsLockRemap: false,
        assetExists: false,
        assetPath: KarabinerCompanionSupport.defaultAssetPath
    )
}

/// Identifies a running third-party input utility (companion or potential shortcut/button conflict).
struct DetectedInputUtility: Identifiable, Equatable, Hashable {
    enum Role: Equatable, Hashable {
        case companion
        case conflict
    }
    var id: String { name }
    let name: String
    let role: Role
    let noteKo: String
    let noteEn: String
}

/// Pure Karabiner-Elements Companion rule generator, read-only status inspector,
/// safe asset writer (never mutating `karabiner.json`), and running-utility classifier.
enum KarabinerCompanionSupport {
    static let defaultAssetFilename = "macsuite-popular-toggles.json"

    static var defaultAssetsDirectory: String {
        (NSHomeDirectory() as NSString)
            .appendingPathComponent(".config/karabiner/assets/complex_modifications")
    }

    static var defaultAssetPath: String {
        (defaultAssetsDirectory as NSString).appendingPathComponent(defaultAssetFilename)
    }

    static var isKarabinerAppInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Applications/Karabiner-Elements.app")
    }

    /// Generates a valid Karabiner-Elements Complex Modifications asset dictionary
    /// following exact `pqrs-org/Karabiner-Elements` JSON schema:
    /// - Uses `apple_vendor_top_case_key_code: "keyboard_fn"` for Apple Fn/Globe.
    /// - Uses `optional: ["any"]` on modifier swaps so shortcut chords continue to work.
    /// - Scopes built-in vs external rules using `is_built_in_keyboard` and `is_keyboard`.
    static func buildAssetObject(for selection: KarabinerCompanionSelection) -> [String: Any] {
        let rules: [[String: Any]] = selection.selectedRuleIDs.map { buildRuleObject(for: $0) }
        return [
            "title": "MacSuite Popular Toggles (MacSuite 인기 토글 규칙)",
            "rules": rules,
        ]
    }

    /// Serializes the asset JSON deterministically with `.withoutEscapingSlashes`.
    static func serializeAssetJSON(for selection: KarabinerCompanionSelection) -> Data? {
        let obj = buildAssetObject(for: selection)
        return try? JSONSerialization.data(
            withJSONObject: obj,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    static func buildRuleObject(for id: KarabinerCompanionRuleID) -> [String: Any] {
        switch id {
        case .builtInFnCommandSwap:
            let builtInCondition: [[String: Any]] = [
                [
                    "type": "device_if",
                    "identifiers": [
                        ["is_built_in_keyboard": true],
                    ],
                ],
            ]
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "conditions": builtInCondition,
                        "from": [
                            "apple_vendor_top_case_key_code": "keyboard_fn",
                            "modifiers": ["optional": ["any"]],
                        ],
                        "to": [
                            ["key_code": "left_command"],
                        ],
                    ],
                    [
                        "type": "basic",
                        "conditions": builtInCondition,
                        "from": [
                            "key_code": "left_command",
                            "modifiers": ["optional": ["any"]],
                        ],
                        "to": [
                            ["apple_vendor_top_case_key_code": "keyboard_fn"],
                        ],
                    ],
                ],
            ]

        case .backslashToForwardDelete:
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "from": [
                            "key_code": "backslash",
                            "modifiers": ["optional": ["any"]],
                        ],
                        "to": [
                            ["key_code": "delete_forward"],
                        ],
                    ],
                ],
            ]

        case .externalModifierCycle:
            let externalKeyboardConditions: [[String: Any]] = [
                [
                    "type": "device_if",
                    "identifiers": [
                        ["is_keyboard": true],
                    ],
                ],
                [
                    "type": "device_unless",
                    "identifiers": [
                        ["is_built_in_keyboard": true],
                    ],
                ],
            ]
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "conditions": externalKeyboardConditions,
                        "from": ["key_code": "left_control", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "left_command"]],
                    ],
                    [
                        "type": "basic",
                        "conditions": externalKeyboardConditions,
                        "from": ["key_code": "left_option", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "left_control"]],
                    ],
                    [
                        "type": "basic",
                        "conditions": externalKeyboardConditions,
                        "from": ["key_code": "left_command", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "left_option"]],
                    ],
                ],
            ]

        case .externalPCSwapCtrlCmd:
            let nonAppleExternalConditions: [[String: Any]] = [
                [
                    "type": "device_if",
                    "identifiers": [
                        ["is_keyboard": true],
                    ],
                ],
                [
                    "type": "device_unless",
                    "identifiers": [
                        ["is_built_in_keyboard": true],
                        ["vendor_id": 1452], // Apple USB/SPI (0x05AC)
                        ["vendor_id": 76],   // Apple Bluetooth SIG (0x004C)
                    ],
                ],
            ]
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "conditions": nonAppleExternalConditions,
                        "from": ["key_code": "left_control", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "left_command"]],
                    ],
                    [
                        "type": "basic",
                        "conditions": nonAppleExternalConditions,
                        "from": ["key_code": "left_command", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "left_control"]],
                    ],
                ],
            ]

        case .capsLockToEscape:
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "from": ["key_code": "caps_lock", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "escape"]],
                    ],
                ],
            ]

        case .capsLockToLeftControl:
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "from": ["key_code": "caps_lock", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "left_control"]],
                    ],
                ],
            ]

        case .rightCommandToF18:
            return [
                "description": id.ruleDescription,
                "manipulators": [
                    [
                        "type": "basic",
                        "from": ["key_code": "right_command", "modifiers": ["optional": ["any"]]],
                        "to": [["key_code": "f18"]],
                    ],
                ],
            ]
        }
    }

    /// Writes ONLY a standalone complex-modifications asset file (NEVER overwrites `karabiner.json`).
    /// Resolves both parent and target symlinks before writing so symlinked dotfiles stay intact and
    /// any path pointing to `karabiner.json` is explicitly rejected.
    @discardableResult
    static func writeAssetFile(selection: KarabinerCompanionSelection,
                               toPath path: String = defaultAssetPath) throws -> URL {
        guard let data = serializeAssetJSON(for: selection) else {
            throw NSError(domain: "KarabinerCompanion", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Failed to serialize Karabiner rule JSON.",
            ])
        }
        let targetURL = URL(fileURLWithPath: path)
        let dirURL = targetURL.deletingLastPathComponent().resolvingSymlinksInPath()
        var resolvedFinalURL = dirURL.appendingPathComponent(targetURL.lastPathComponent)
        // Resolve both existing and dangling symlinks (URL.resolvingSymlinksInPath leaves dangling links unresolved).
        var hops = 0
        while hops < 8,
              let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: resolvedFinalURL.path) {
            if dest.hasPrefix("/") {
                resolvedFinalURL = URL(fileURLWithPath: dest)
            } else {
                resolvedFinalURL = resolvedFinalURL.deletingLastPathComponent().appendingPathComponent(dest)
            }
            resolvedFinalURL = resolvedFinalURL.standardizedFileURL
            hops += 1
        }
        resolvedFinalURL = resolvedFinalURL.resolvingSymlinksInPath()
        let protectedConfigURL = URL(fileURLWithPath: KarabinerImportSupport.defaultConfigPath).resolvingSymlinksInPath()
        if targetURL.lastPathComponent.caseInsensitiveCompare("karabiner.json") == .orderedSame
            || resolvedFinalURL.lastPathComponent.caseInsensitiveCompare("karabiner.json") == .orderedSame
            || resolvedFinalURL.path == protectedConfigURL.path {
            throw NSError(domain: "KarabinerCompanion", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to overwrite karabiner.json; choose a separate complex_modifications asset filename.",
            ])
        }
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        try data.write(to: resolvedFinalURL, options: .atomic)
        return resolvedFinalURL
    }

    /// Builds the official Karabiner-Elements native import deep link for an asset file URL.
    static func karabinerImportURL(forAssetURL assetURL: URL) -> URL? {
        let fileURLString = assetURL.absoluteString
        var components = URLComponents()
        components.scheme = "karabiner"
        components.host = "karabiner"
        components.path = "/assets/complex_modifications/import"
        components.queryItems = [URLQueryItem(name: "url", value: fileURLString)]
        return components.url
    }

    /// Strictly read-only inspection of `~/.config/karabiner/karabiner.json` to detect
    /// which MacSuite companion rules are currently enabled in the active profile and
    /// whether `simple_modifications` already remaps `fn` or `left_command`.
    static func inspectKarabinerConfig(data: Data) -> (parsed: Bool, applied: Set<KarabinerCompanionRuleID>, hasSimpleFnOrCmd: Bool, hasAnyCapsLockRemap: Bool) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = root["profiles"] as? [[String: Any]],
              !profiles.isEmpty else {
            return (false, [], false, false)
        }
        let profile = profiles.first(where: { ($0["selected"] as? Bool) == true }) ?? profiles[0]
        var applied = Set<KarabinerCompanionRuleID>()
        var hasSimpleFnOrCmd = false
        var hasAnyCapsLockRemap = false

        func inspectSimpleList(_ list: [[String: Any]]?, countGlobalApplied: Bool) {
            guard let list else { return }
            for mod in list {
                let from = mod["from"] as? [String: Any]
                let fromKey = ((from?["key_code"] as? String)
                    ?? (from?["apple_vendor_top_case_key_code"] as? String))?.lowercased()
                if fromKey == "fn" || fromKey == "keyboard_fn" || fromKey == "left_command" {
                    hasSimpleFnOrCmd = true
                }
                let toFirst: [String: Any]? = (mod["to"] as? [[String: Any]])?.first ?? (mod["to"] as? [String: Any])
                let toKey = ((toFirst?["key_code"] as? String)
                    ?? (toFirst?["apple_vendor_top_case_key_code"] as? String))?.lowercased()
                if fromKey == "caps_lock" && (toKey == "escape" || toKey == "left_control" || toKey == "right_control") {
                    hasAnyCapsLockRemap = true
                }
                guard countGlobalApplied else { continue }
                if fromKey == "backslash" && toKey == "delete_forward" {
                    applied.insert(.backslashToForwardDelete)
                } else if fromKey == "caps_lock" && toKey == "escape" {
                    applied.insert(.capsLockToEscape)
                } else if fromKey == "caps_lock" && toKey == "left_control" {
                    applied.insert(.capsLockToLeftControl)
                } else if fromKey == "right_command" && toKey == "f18" {
                    applied.insert(.rightCommandToF18)
                }
            }
        }

        // Only profile-wide simple_modifications count as global applied rules; per-device ones still warn on Fn/Cmd & Caps Lock overlap.
        inspectSimpleList(profile["simple_modifications"] as? [[String: Any]], countGlobalApplied: true)
        if let devices = profile["devices"] as? [[String: Any]] {
            for dev in devices where (dev["ignore"] as? Bool) != true {
                inspectSimpleList(dev["simple_modifications"] as? [[String: Any]], countGlobalApplied: false)
            }
        }

        if let complex = profile["complex_modifications"] as? [String: Any],
           let rules = complex["rules"] as? [[String: Any]] {
            for rule in rules {
                if let enabled = rule["enabled"] as? Bool, !enabled { continue }
                guard let manips = rule["manipulators"] as? [[String: Any]], !manips.isEmpty else { continue }
                let desc = (rule["description"] as? String) ?? ""

                // Match MacSuite-generated rules only when BOTH description and expected manipulators/conditions match.
                if let matchedID = KarabinerCompanionRuleID.allCases.first(where: { $0.ruleDescription == desc }),
                   ruleManipulatorsMatch(matchedID, manipulators: manips) {
                    applied.insert(matchedID)
                }

                // Also detect global user rules and any Caps Lock -> Esc/Ctrl conflict (including conditional ones).
                for manip in manips {
                    let from = manip["from"] as? [String: Any]
                    let fromKey = (from?["key_code"] as? String)?.lowercased()
                    let toFirst = (manip["to"] as? [[String: Any]])?.first
                    let toKey = (toFirst?["key_code"] as? String)?.lowercased()
                    if fromKey == "caps_lock" && (toKey == "escape" || toKey == "left_control" || toKey == "right_control") {
                        hasAnyCapsLockRemap = true
                    }
                    if let conds = manip["conditions"] as? [[String: Any]], !conds.isEmpty { continue }
                    if fromKey == "right_command" && toKey == "f18" {
                        applied.insert(.rightCommandToF18)
                    } else if fromKey == "backslash" && toKey == "delete_forward" {
                        applied.insert(.backslashToForwardDelete)
                    } else if fromKey == "caps_lock" && toKey == "escape" {
                        applied.insert(.capsLockToEscape)
                    } else if fromKey == "caps_lock" && toKey == "left_control" {
                        applied.insert(.capsLockToLeftControl)
                    }
                }
            }
        }

        return (true, applied, hasSimpleFnOrCmd, hasAnyCapsLockRemap)
    }

    private static func ruleManipulatorsMatch(_ id: KarabinerCompanionRuleID, manipulators: [[String: Any]]) -> Bool {
        func hasPair(fromKey: String, toKey: String, requireUnconditional: Bool = false, requireConditionType: String? = nil) -> Bool {
            manipulators.contains { m in
                let from = m["from"] as? [String: Any]
                let f = ((from?["key_code"] as? String) ?? (from?["apple_vendor_top_case_key_code"] as? String))?.lowercased()
                let toFirst = (m["to"] as? [[String: Any]])?.first
                let t = ((toFirst?["key_code"] as? String) ?? (toFirst?["apple_vendor_top_case_key_code"] as? String))?.lowercased()
                guard f == fromKey && t == toKey else { return false }
                let conds = (m["conditions"] as? [[String: Any]]) ?? []
                if requireUnconditional {
                    return conds.isEmpty
                }
                if let req = requireConditionType {
                    return conds.contains { ($0["type"] as? String) == req }
                }
                return true
            }
        }
        switch id {
        case .builtInFnCommandSwap:
            return hasPair(fromKey: "keyboard_fn", toKey: "left_command", requireConditionType: "device_if")
                && hasPair(fromKey: "left_command", toKey: "keyboard_fn", requireConditionType: "device_if")
        case .backslashToForwardDelete:
            return hasPair(fromKey: "backslash", toKey: "delete_forward", requireUnconditional: true)
        case .externalModifierCycle:
            return hasPair(fromKey: "left_control", toKey: "left_command", requireConditionType: "device_unless")
                && hasPair(fromKey: "left_option", toKey: "left_control", requireConditionType: "device_unless")
                && hasPair(fromKey: "left_command", toKey: "left_option", requireConditionType: "device_unless")
        case .externalPCSwapCtrlCmd:
            return hasPair(fromKey: "left_control", toKey: "left_command", requireConditionType: "device_unless")
                && hasPair(fromKey: "left_command", toKey: "left_control", requireConditionType: "device_unless")
        case .capsLockToEscape:
            return hasPair(fromKey: "caps_lock", toKey: "escape", requireUnconditional: true)
        case .capsLockToLeftControl:
            return hasPair(fromKey: "caps_lock", toKey: "left_control", requireUnconditional: true)
        case .rightCommandToF18:
            return hasPair(fromKey: "right_command", toKey: "f18", requireUnconditional: true)
        }
    }

    /// Evaluates live companion status using read-only filesystem checks.
    static func loadCurrentStatus(karabinerRunning: Bool,
                                  configPath: String = KarabinerImportSupport.defaultConfigPath,
                                  assetPath: String = defaultAssetPath) -> KarabinerCompanionStatus {
        let installed = isKarabinerAppInstalled
        let assetExists = FileManager.default.fileExists(atPath: assetPath)
        let inspected: (parsed: Bool, applied: Set<KarabinerCompanionRuleID>, hasSimpleFnOrCmd: Bool, hasAnyCapsLockRemap: Bool) = {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)) else {
                return (false, [], false, false)
            }
            return inspectKarabinerConfig(data: data)
        }()
        return KarabinerCompanionStatus(
            isInstalled: installed,
            isRunning: karabinerRunning,
            configReadable: inspected.parsed,
            appliedRuleIDs: inspected.applied,
            hasSimpleModificationOnFnOrCmd: inspected.hasSimpleFnOrCmd,
            hasAnyCapsLockRemap: inspected.hasAnyCapsLockRemap,
            assetExists: assetExists,
            assetPath: assetPath
        )
    }

    /// Classifies ONLY currently running third-party keyboard/shortcut utilities.
    static func classifyKeyboardUtilities(runningBundleIDs: Set<String>,
                                          karabinerRunning: Bool,
                                          standaloneTailIMERunning: Bool) -> [DetectedInputUtility] {
        var found: [DetectedInputUtility] = []
        if karabinerRunning {
            found.append(DetectedInputUtility(
                name: "Karabiner-Elements",
                role: .companion,
                noteKo: "동반자 모드: 저수준 키 변경은 Karabiner에 맡기고, MacSuite는 단축키·한영 F18 수신만 깔끔히 처리합니다.",
                noteEn: "Companion mode: Karabiner owns low-level key remaps while MacSuite handles shortcuts & F18 Korean switching."
            ))
        }
        if standaloneTailIMERunning {
            found.append(DetectedInputUtility(
                name: "TailIME (단독 앱)",
                role: .conflict,
                noteKo: "단독 TailIME 앱이 실행 중입니다. MacSuite 내장 한영키를 쓰려면 단독 TailIME을 종료해 주세요.",
                noteEn: "Standalone TailIME.app is running. Quit it before using MacSuite's integrated Korean/English key."
            ))
        }
        let shortcutApps: [(prefix: String, name: String)] = [
            ("com.hegenberg.BetterTouchTool", "BetterTouchTool"),
            ("org.hammerspoon.Hammerspoon", "Hammerspoon"),
            ("com.raycast.macos", "Raycast"),
            ("com.runningwithcrayons.Alfred", "Alfred"),
        ]
        for entry in shortcutApps {
            if runningBundleIDs.contains(where: { $0.hasPrefix(entry.prefix) }) {
                found.append(DetectedInputUtility(
                    name: entry.name,
                    role: .conflict,
                    noteKo: "같은 전역 단축키가 양쪽에 등록되면 \(entry.name)가 먼저 가로챌 수 있습니다.",
                    noteEn: "\(entry.name) may intercept global shortcuts assigned to the same key combo."
                ))
            }
        }
        return found
    }

    /// Classifies ONLY currently running third-party mouse utilities.
    static func classifyMouseUtilities(runningBundleIDs: Set<String>) -> [DetectedInputUtility] {
        var found: [DetectedInputUtility] = []
        let mouseApps: [(prefix: String, name: String, role: DetectedInputUtility.Role, ko: String, en: String)] = [
            ("com.logi.optionsplus", "Logi Options+", .companion,
             "로지텍 전용 버튼(제스처·SmartShift 등)은 Logi Options+에서 설정하고, 같은 버튼에 중복 지정하지 마세요.",
             "Configure Logitech-specific buttons (Gesture/SmartShift) in Logi Options+ and avoid binding the same button twice."),
            ("com.logitech.manager", "Logitech Options", .companion,
             "로지텍 전용 버튼은 Logitech Options에서 설정하고, 같은 버튼에 중복 지정하지 마세요.",
             "Configure Logitech-specific buttons in Logitech Options and avoid binding the same button twice."),
            ("com.nuebling.mac-mouse-fix", "Mac Mouse Fix", .conflict,
             "Mac Mouse Fix가 같은 마우스 버튼을 먼저 가로챌 수 있습니다.",
             "Mac Mouse Fix may intercept the same mouse buttons first."),
            ("com.lujjjh.LinearMouse", "LinearMouse", .conflict,
             "LinearMouse가 같은 마우스 버튼을 먼저 가로챌 수 있습니다.",
             "LinearMouse may intercept the same mouse buttons first."),
            ("com.plentycom.app.SteerMouse", "SteerMouse", .conflict,
             "SteerMouse가 같은 마우스 버튼을 먼저 가로챌 수 있습니다.",
             "SteerMouse may intercept the same mouse buttons first."),
        ]
        for entry in mouseApps {
            if runningBundleIDs.contains(where: { $0.hasPrefix(entry.prefix) }) {
                found.append(DetectedInputUtility(
                    name: entry.name,
                    role: entry.role,
                    noteKo: entry.ko,
                    noteEn: entry.en
                ))
            }
        }
        return found
    }
}
