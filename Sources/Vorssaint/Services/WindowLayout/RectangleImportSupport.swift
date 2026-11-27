// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import Foundation

struct RectangleImportEntry: Identifiable, Equatable {
    var id: WindowLayoutAction { action }
    let action: WindowLayoutAction
    /// Effective shortcut after merging Rectangle's base preset + user override (`nil` = unassigned).
    let shortcut: GlobalShortcut?
    let fromUserOverride: Bool
    let conflictNote: String?
}

struct RectangleImportPreview: Equatable {
    let sourceLabel: String
    let usesAlternateDefaults: Bool
    let entries: [RectangleImportEntry]
    let almostMaximizeMarginPercent: Double?
    let resizeStepPoints: Double?
    let rectangleIsRunning: Bool
}

/// Read-only importer & 1-click preset engine for Rectangle (`com.knollsoft.Rectangle`).
/// Never modifies Rectangle's preference plist and never terminates Rectangle automatically.
enum RectangleImportSupport {
    static let bundleIdentifier = "com.knollsoft.Rectangle"
    static let defaultPlistPath = (NSHomeDirectory() as NSString)
        .appendingPathComponent("Library/Preferences/com.knollsoft.Rectangle.plist")

    /// The 18 core Rectangle actions mapped cleanly to MacSuite's native `WindowLayoutAction`.
    static let actionKeyMap: [(plistKey: String, action: WindowLayoutAction)] = [
        ("leftHalf", .leftHalf),
        ("rightHalf", .rightHalf),
        ("centerHalf", .centerHalf),
        ("topHalf", .topHalf),
        ("bottomHalf", .bottomHalf),
        ("topLeft", .topLeft),
        ("topRight", .topRight),
        ("bottomLeft", .bottomLeft),
        ("bottomRight", .bottomRight),
        ("maximize", .maximize),
        ("almostMaximize", .marginMaximize),
        ("maximizeHeight", .maximizeHeight),
        ("smaller", .makeSmaller),
        ("larger", .makeLarger),
        ("center", .center),
        ("restore", .restore),
        ("nextDisplay", .nextDisplay),
        ("previousDisplay", .previousDisplay),
    ]

    /// Standard Rectangle "Recommended" (`alternateDefaultShortcuts == true`) 18-action shortcut table.
    /// Explicitly keeps `centerHalf` and `marginMaximize` unassigned (`nil`) to match Rectangle's defaults.
    static let recommendedPreset: [WindowLayoutAction: GlobalShortcut?] = [
        .leftHalf: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .option]),
        .rightHalf: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .option]),
        .centerHalf: nil,
        .topHalf: GlobalShortcut(keyCode: Int64(kVK_UpArrow), modifiers: [.control, .option]),
        .bottomHalf: GlobalShortcut(keyCode: Int64(kVK_DownArrow), modifiers: [.control, .option]),
        .topLeft: GlobalShortcut(keyCode: Int64(kVK_ANSI_U), modifiers: [.control, .option]),
        .topRight: GlobalShortcut(keyCode: Int64(kVK_ANSI_I), modifiers: [.control, .option]),
        .bottomLeft: GlobalShortcut(keyCode: Int64(kVK_ANSI_J), modifiers: [.control, .option]),
        .bottomRight: GlobalShortcut(keyCode: Int64(kVK_ANSI_K), modifiers: [.control, .option]),
        .maximize: GlobalShortcut(keyCode: Int64(kVK_Return), modifiers: [.control, .option]),
        .marginMaximize: nil,
        .maximizeHeight: GlobalShortcut(keyCode: Int64(kVK_UpArrow), modifiers: [.control, .option, .shift]),
        .makeSmaller: GlobalShortcut(keyCode: Int64(kVK_ANSI_Minus), modifiers: [.control, .option]),
        .makeLarger: GlobalShortcut(keyCode: Int64(kVK_ANSI_Equal), modifiers: [.control, .option]),
        .center: GlobalShortcut(keyCode: Int64(kVK_ANSI_C), modifiers: [.control, .option]),
        .restore: GlobalShortcut(keyCode: Int64(kVK_Delete), modifiers: [.control, .option]),
        .nextDisplay: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .option, .command]),
        .previousDisplay: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .option, .command]),
    ]

    /// Spectacle-compatible (`alternateDefaultShortcuts == false`) base table.
    static let spectaclePreset: [WindowLayoutAction: GlobalShortcut?] = [
        .leftHalf: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.option, .command]),
        .rightHalf: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.option, .command]),
        .centerHalf: nil,
        .topHalf: GlobalShortcut(keyCode: Int64(kVK_UpArrow), modifiers: [.option, .command]),
        .bottomHalf: GlobalShortcut(keyCode: Int64(kVK_DownArrow), modifiers: [.option, .command]),
        .topLeft: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .command]),
        .topRight: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .command]),
        .bottomLeft: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .shift, .command]),
        .bottomRight: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .shift, .command]),
        .maximize: GlobalShortcut(keyCode: Int64(kVK_ANSI_F), modifiers: [.option, .command]),
        .marginMaximize: nil,
        .maximizeHeight: nil,
        .makeSmaller: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .option, .shift]),
        .makeLarger: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .option, .shift]),
        .center: GlobalShortcut(keyCode: Int64(kVK_ANSI_C), modifiers: [.option, .command]),
        .restore: GlobalShortcut(keyCode: Int64(kVK_ANSI_Z), modifiers: [.option, .command]),
        .nextDisplay: GlobalShortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .option, .command]),
        .previousDisplay: GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .option, .command]),
    ]

    static func isRectangleRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// Parses a Rectangle plist or exported JSON dictionary read-only, merging the active base preset
    /// with user overrides (preserving explicit unassigned `{}` entries and Backspace vs Forward Delete keyCodes).
    static func parse(dictionary: [String: Any],
                      sourceLabel: String,
                      rectangleRunning: Bool = isRectangleRunning(),
                      conflictResolver: (GlobalShortcut, WindowLayoutAction) -> String? = { _, _ in nil }) -> RectangleImportPreview {
        let usesAlternate = (dictionary["alternateDefaultShortcuts"] as? Bool) ?? true
        let base = usesAlternate ? recommendedPreset : spectaclePreset
        let shortcutsContainer = (dictionary["shortcuts"] as? [String: Any]) ?? dictionary

        var entries: [RectangleImportEntry] = []
        for (key, action) in actionKeyMap {
            let effective: GlobalShortcut?
            let isOverride: Bool
            if let rawObj = shortcutsContainer[key] {
                isOverride = true
                if let dict = rawObj as? [String: Any], !dict.isEmpty {
                    effective = parseShortcutDict(dict)
                } else {
                    // Explicit empty dictionary `{}` in Rectangle means user cleared the shortcut.
                    effective = nil
                }
            } else {
                isOverride = false
                effective = base[action] ?? nil
            }
            let conflict = effective.flatMap { conflictResolver($0, action) }
            entries.append(RectangleImportEntry(
                action: action,
                shortcut: effective,
                fromUserOverride: isOverride,
                conflictNote: conflict
            ))
        }

        // Convert Rectangle's almostMaximizeWidth/Height (default 0.9) into MacSuite's per-edge margin % (default 5%).
        let widthRatio = doubleValue(dictionary["almostMaximizeWidth"])
        let heightRatio = doubleValue(dictionary["almostMaximizeHeight"])
        let marginPercent: Double? = {
            let ratio = widthRatio ?? heightRatio
            guard let ratio, ratio > 0.5, ratio <= 1.0 else { return nil }
            let perEdge = ((1.0 - ratio) * 50.0).rounded()
            return WindowLayoutMargin.sanitizedPercent(perEdge)
        }()

        let sizeOffset = doubleValue(dictionary["sizeOffset"]).map {
            WindowLayoutResizeStep.sanitizedPoints($0)
        }

        return RectangleImportPreview(
            sourceLabel: sourceLabel,
            usesAlternateDefaults: usesAlternate,
            entries: entries,
            almostMaximizeMarginPercent: marginPercent,
            resizeStepPoints: sizeOffset,
            rectangleIsRunning: rectangleRunning
        )
    }

    static func loadFromFile(at path: String = defaultPlistPath,
                             conflictResolver: (GlobalShortcut, WindowLayoutAction) -> String? = { _, _ in nil }) -> RectangleImportPreview? {
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if path.lowercased().hasSuffix(".json"),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return parse(dictionary: dict, sourceLabel: url.lastPathComponent, conflictResolver: conflictResolver)
        }
        if let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            return parse(dictionary: dict, sourceLabel: url.lastPathComponent, conflictResolver: conflictResolver)
        }
        return nil
    }

    /// Applies an imported or preset mapping into `defaults`, preserving unassigned entries as `"none"`.
    static func apply(entries: [RectangleImportEntry],
                      marginPercent: Double? = nil,
                      resizeStepPoints: Double? = nil,
                      to defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: DefaultsKey.windowLayoutShortcutsEnabled)
        for entry in entries {
            if let shortcut = entry.shortcut {
                defaults.set(shortcut.storageValue, forKey: entry.action.shortcutKey)
            } else {
                defaults.set(WindowLayoutAction.clearedShortcutStorageValue, forKey: entry.action.shortcutKey)
            }
        }
        if let marginPercent {
            defaults.set(WindowLayoutMargin.sanitizedPercent(marginPercent), forKey: DefaultsKey.windowLayoutMarginPercent)
        }
        if let resizeStepPoints {
            defaults.set(WindowLayoutResizeStep.sanitizedPoints(resizeStepPoints), forKey: DefaultsKey.windowLayoutResizeStepPoints)
        }
    }

    /// Converts Rectangle's `{ "keyCode": Int, "modifierFlags": Int }` (NSEvent.ModifierFlags raw value)
    /// into a `GlobalShortcut`, preserving exact keyCode (e.g. Backspace 51 vs Forward Delete 117).
    static func parseShortcutDict(_ dict: [String: Any]) -> GlobalShortcut? {
        guard let keyCodeInt = intValue(dict["keyCode"]),
              let rawFlags = intValue(dict["modifierFlags"]),
              keyCodeInt >= 0, keyCodeInt <= 127 else {
            return nil
        }
        let nsFlags = NSEvent.ModifierFlags(rawValue: UInt(bitPattern: rawFlags))
        let mods = GlobalShortcutModifiers(eventFlags: nsFlags)
        let sc = GlobalShortcut(keyCode: Int64(keyCodeInt), modifiers: mods)
        return sc.isValid ? sc : nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }
}

extension WindowLayoutFeatureStrings {
    var maximizeHeightTitle: String {
        switch L10n.shared.language {
        case .ko: return "높이 최대화"
        case .ja: return "高さを最大化"
        case .zhHans: return "最大化高度"
        case .zhTW, .zhHK: return "最大化高度"
        default: return "Maximize Height"
        }
    }

    var makeSmallerTitle: String {
        switch L10n.shared.language {
        case .ko: return "작게"
        case .ja: return "小さくする"
        case .zhHans: return "缩小"
        case .zhTW, .zhHK: return "縮小"
        default: return "Make Smaller"
        }
    }

    var makeLargerTitle: String {
        switch L10n.shared.language {
        case .ko: return "크게"
        case .ja: return "大きくする"
        case .zhHans: return "放大"
        case .zhTW, .zhHK: return "放大"
        default: return "Make Larger"
        }
    }
}
