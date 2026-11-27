// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// User-friendly 1-click Korean/English trigger presets that wire TailIME + HID remapping cleanly.
enum KoreanEnglishQuickPreset: String, CaseIterable, Identifiable {
    case rightCommand
    case capsLock
    case rightOption
    case shiftSpace
    case controlSpace
    case f18External

    var id: String { rawValue }

    func title(korean: Bool) -> String {
        switch self {
        case .rightCommand: return korean ? "오른쪽 Command (추천)" : "Right Command (Recommended)"
        case .capsLock: return korean ? "Caps Lock (⇪)" : "Caps Lock (⇪)"
        case .rightOption: return korean ? "오른쪽 Option (⌥)" : "Right Option (⌥)"
        case .shiftSpace: return "Shift + Space"
        case .controlSpace: return "Control + Space"
        case .f18External: return korean ? "F18 (Karabiner / 외장 키보드 연동)" : "F18 (Karabiner / External Keyboard)"
        }
    }

    func subtitle(korean: Bool) -> String {
        switch self {
        case .rightCommand:
            return korean ? "오른쪽 ⌘ 단독 누름으로 즉시 한영 전환 (왼쪽 ⌘ 단축키는 그대로 유지)" : "Press Right ⌘ to toggle Korean/English instantly while Left ⌘ stays untouched."
        case .capsLock:
            return korean ? "Caps Lock 키를 지연 없는 한영 전환 키로 사용" : "Use Caps Lock for zero-lag Korean/English switching."
        case .rightOption:
            return korean ? "오른쪽 ⌥ 키로 한영 전환" : "Use Right ⌥ key for Korean/English switching."
        case .shiftSpace:
            return korean ? "키보드 리매핑 없이 Shift+Space로 즉시 전환" : "Instant Shift+Space toggle with zero HID remapping."
        case .controlSpace:
            return korean ? "키보드 리매핑 없이 Control+Space로 즉시 전환" : "Instant Control+Space toggle with zero HID remapping."
        case .f18External:
            return korean ? "Karabiner 등 외부 도구에서 F18을 보낼 때 자동 인식" : "Listens for F18 sent by Karabiner or programmable keyboards."
        }
    }
}

/// Pure rule-matching and Home/End translation helpers for KeyboardMapperService.
enum KeyboardMapperSupport {
    static let defaultHomeEndExcludedBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
    ]

    /// Finds the first matching shortcut rule. Exact-modifier rules take precedence over
    /// `optionalAnyModifiers` rules so a specific combo (e.g. ⌃⇧⌘D) wins over a wildcard rule.
    static func matchShortcutRule(keyCode: Int64,
                                  modifiers: GlobalShortcutModifiers,
                                  rules: [KeyboardShortcutRule]) -> KeyboardShortcutRule? {
        if let exact = rules.first(where: { !$0.optionalAnyModifiers && $0.matches(keyCode: keyCode, modifiers: modifiers) }) {
            return exact
        }
        return rules.first(where: { $0.optionalAnyModifiers && $0.matches(keyCode: keyCode, modifiers: modifiers) })
    }

    /// Translates Home (115) / End (119) (+ optional Shift) to macOS line-start (⌘←) / line-end (⌘→).
    /// Passes through unchanged if Command/Control/Option are also held or the active app is excluded.
    static func translateHomeEnd(keyCode: Int64,
                                 modifiers: GlobalShortcutModifiers,
                                 frontmostBundleID: String?,
                                 excludedBundleIDs: Set<String> = defaultHomeEndExcludedBundleIDs) -> (keyCode: CGKeyCode, flags: CGEventFlags)? {
        if let bid = frontmostBundleID, excludedBundleIDs.contains(bid) {
            return nil
        }
        let nonShift = modifiers.subtracting(.shift)
        guard nonShift.isEmpty else { return nil }
        let shiftFlag: CGEventFlags = modifiers.contains(.shift) ? .maskShift : []
        if keyCode == Int64(kVK_Home) {
            return (CGKeyCode(kVK_LeftArrow), CGEventFlags.maskCommand.union(shiftFlag))
        }
        if keyCode == Int64(kVK_End) {
            return (CGKeyCode(kVK_RightArrow), CGEventFlags.maskCommand.union(shiftFlag))
        }
        return nil
    }
}
