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

/// Quick 1-click Caps Lock role selector exposed in the Popular Karabiner Toggles card.
enum CapsLockQuickMode: String, CaseIterable, Identifiable {
    case standard
    case escape
    case leftControl
    case koreanEnglish

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .standard: return korean ? "기본 (Caps Lock)" : "Default"
        case .escape: return "Escape (⎋)"
        case .leftControl: return "Control (⌃)"
        case .koreanEnglish: return korean ? "한/영 전환" : "Korean/English"
        }
    }
}

/// Pre-parsed, immutable shortcut rule snapshot for lock-protected zero-allocation lookup
/// inside the dedicated CGEventTap thread.
struct CompiledShortcutRule: Equatable {
    let id: UUID
    let keyCode: Int64
    let modifiers: GlobalShortcutModifiers
    let modifierCount: Int
    let optionalAnyModifiers: Bool
    let handledByCarbon: Bool
    let action: MacSuiteInputAction

    init?(rule: KeyboardShortcutRule, handledByCarbon: Bool = false) {
        guard rule.enabled, let sc = rule.shortcut else { return nil }
        self.id = rule.id
        self.keyCode = sc.keyCode
        self.modifiers = sc.modifiers
        self.modifierCount = sc.modifiers.rawValue.nonzeroBitCount
        self.optionalAnyModifiers = rule.optionalAnyModifiers
        self.handledByCarbon = handledByCarbon
        self.action = rule.action
    }

    func matches(keyCode: Int64, modifiers: GlobalShortcutModifiers) -> Bool {
        guard self.keyCode == keyCode else { return false }
        if optionalAnyModifiers {
            return modifiers.isSuperset(of: self.modifiers)
        }
        return modifiers == self.modifiers
    }
}

/// Result of an in-place CGEvent edit (preserves native key auto-repeat and avoids synthetic double-typing).
struct InPlaceKeyEdit: Equatable {
    let keyCode: Int64
    let flags: CGEventFlags
}

/// Quick 1-click scope for `Fn (Globe) <-> Left Command` so external Magic Keyboards stay safe.
enum FnCommandSwapScope: String, CaseIterable, Identifiable {
    case off
    case builtInOnly
    case allKeyboards

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .off: return korean ? "꺼짐" : "Off"
        case .builtInOnly: return korean ? "내장 키보드만 (권장)" : "Built-in Only (Recommended)"
        case .allKeyboards: return korean ? "모든 키보드" : "All Keyboards"
        }
    }
}

/// Quick 1-click bottom-row modifier presets for external keyboards (e.g., Bluetooth Magic Keyboard / Windows keyboards).
enum ExternalModifierPreset: String, CaseIterable, Identifiable {
    case standard
    case controlToCommandCycle
    case swapControlCommand

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .standard: return korean ? "기본 유지" : "Default"
        case .controlToCommandCycle: return korean ? "⌃→⌘ · ⌥→⌃ · ⌘→⌥ (매직키보드 추천)" : "⌃→⌘ · ⌥→⌃ · ⌘→⌥ (Magic KB)"
        case .swapControlCommand: return korean ? "⌃ ↔ ⌘ 맞바꾸기" : "Swap ⌃ ↔ ⌘"
        }
    }
}

/// Pure rule-matching and in-place key translation helpers for KeyboardMapperService.
enum KeyboardMapperSupport {
    static let defaultHomeEndExcludedBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
    ]

    /// Returns `true` when a shortcut rule is exact-modifier and eligible for direct Carbon ownership.
    /// `.sendShortcut` rules MUST stay on the `CGEventTap` (which checks `syntheticEventMarker`) so
    /// remapped shortcuts such as A->B + B->A or self-mappings can never trigger an infinite Carbon loop.
    static func canUseCarbonHotKey(rule: KeyboardShortcutRule) -> Bool {
        guard rule.enabled,
              !rule.optionalAnyModifiers,
              let sc = rule.shortcut,
              sc.modifiers.hasPrimaryModifier else {
            return false
        }
        if case .sendShortcut = rule.action {
            return false
        }
        return true
    }

    /// Returns `true` when a shortcut rule can register its base modifier combo in Carbon `RegisterEventHotKey`
    /// as a rock-solid fallback across ALL keyboards (including under Secure Input when CGEventTap is paused).
    /// When `.cghidEventTap` is active, it intercepts and consumes events BEFORE Carbon sees them;
    /// when `.cgSessionEventTap` is used, only exact Carbon rules pass through so optional-any extras still work.
    static func canUseCarbonBaseFallback(rule: KeyboardShortcutRule) -> Bool {
        guard rule.enabled,
              let sc = rule.shortcut,
              sc.modifiers.hasPrimaryModifier else {
            return false
        }
        if case .sendShortcut = rule.action {
            return false
        }
        return true
    }

    /// Deduplicates rules eligible for Carbon base-combo registration so exact rules always beat
    /// `optionalAnyModifiers` rules on the same `(keyCode, modifiers)` combo.
    static func carbonBaseFallbackRules(from rules: [KeyboardShortcutRule]) -> [KeyboardShortcutRule] {
        var bestByCombo: [String: KeyboardShortcutRule] = [:]
        var order: [String] = []
        for rule in rules where canUseCarbonBaseFallback(rule: rule) {
            guard let sc = rule.shortcut else { continue }
            let comboKey = "\(sc.keyCode):\(sc.modifiers.rawValue)"
            if let existing = bestByCombo[comboKey] {
                // Exact modifier rule wins over optional-any rule for the exact base combo.
                if existing.optionalAnyModifiers && !rule.optionalAnyModifiers {
                    bestByCombo[comboKey] = rule
                }
            } else {
                bestByCombo[comboKey] = rule
                order.append(comboKey)
            }
        }
        return order.compactMap { bestByCombo[$0] }
    }

    /// Finds the highest-specificity matching shortcut rule:
    /// 1) Exact modifier matches (`!optionalAnyModifiers`) always win first.
    /// 2) Among `optionalAnyModifiers` rules, the rule requiring the MOST modifiers wins
    ///    (e.g. `⌃⇧⌘W` beats `⇧⌘W` even if `⇧⌘W` was added earlier), tie-breaking by rule order.
    static func matchShortcutRule(keyCode: Int64,
                                  modifiers: GlobalShortcutModifiers,
                                  rules: [KeyboardShortcutRule]) -> KeyboardShortcutRule? {
        if let exact = rules.first(where: { !$0.optionalAnyModifiers && $0.matches(keyCode: keyCode, modifiers: modifiers) }) {
            return exact
        }
        var best: KeyboardShortcutRule?
        var bestBits = -1
        for rule in rules where rule.optionalAnyModifiers && rule.matches(keyCode: keyCode, modifiers: modifiers) {
            let bits = rule.shortcut?.modifiers.rawValue.nonzeroBitCount ?? 0
            if bits > bestBits {
                bestBits = bits
                best = rule
            }
        }
        return best
    }

    /// Zero-allocation compiled rule lookup used on the dedicated CGEventTap thread.
    static func matchCompiledRule(keyCode: Int64,
                                  modifiers: GlobalShortcutModifiers,
                                  rules: [CompiledShortcutRule]) -> CompiledShortcutRule? {
        if let exact = rules.first(where: { !$0.optionalAnyModifiers && $0.matches(keyCode: keyCode, modifiers: modifiers) }) {
            return exact
        }
        var best: CompiledShortcutRule?
        var bestBits = -1
        for rule in rules where rule.optionalAnyModifiers && rule.matches(keyCode: keyCode, modifiers: modifiers) {
            if rule.modifierCount > bestBits {
                bestBits = rule.modifierCount
                best = rule
            }
        }
        return best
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

    /// Computes in-place `CGEvent` keyCode + flags edits for popular everyday Karabiner toggles:
    /// - Home / End (+ Shift) -> ⌘← / ⌘→ (+ Shift)
    /// - Korean input `₩` (keyCode 50) -> backtick (`` ` ``) by toggling `.maskAlternate` in place
    ///   (so plain `₩` types `` ` ``, `⌥₩` still types `₩`, `⇧₩` stays `~`, and English input is untouched)
    /// - `Shift + Backspace` -> Forward Delete (`⌦`)
    static func translateInPlaceKeyEdit(
        keyCode: Int64,
        rawFlags: CGEventFlags,
        homeEndEnabled: Bool,
        koreanWonToBacktickEnabled: Bool,
        isKoreanInputSource: Bool,
        shiftBackspaceForwardDeleteEnabled: Bool,
        frontmostBundleID: String?,
        excludedHomeEndBundleIDs: Set<String> = defaultHomeEndExcludedBundleIDs
    ) -> InPlaceKeyEdit? {
        let modifiers = GlobalShortcutModifiers(cgFlags: rawFlags)

        // 1. Home / End (+ Shift)
        if homeEndEnabled,
           let translated = translateHomeEnd(
               keyCode: keyCode,
               modifiers: modifiers,
               frontmostBundleID: frontmostBundleID,
               excludedBundleIDs: excludedHomeEndBundleIDs
           ) {
            var newFlags = rawFlags.subtracting([.maskControl, .maskAlternate, .maskSecondaryFn, .maskNumericPad])
            newFlags.insert(.maskCommand)
            if modifiers.contains(.shift) {
                newFlags.insert(.maskShift)
            } else {
                newFlags.remove(.maskShift)
            }
            return InPlaceKeyEdit(keyCode: Int64(translated.keyCode), flags: newFlags)
        }

        // 2. Korean input `₩` -> backtick (`` ` ``), `⌥₩` -> `₩`, `⇧₩` stays `~`
        if koreanWonToBacktickEnabled && isKoreanInputSource && keyCode == Int64(kVK_ANSI_Grave) {
            let hasCmdOrCtrlOrShift = modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.shift)
            if !hasCmdOrCtrlOrShift {
                var newFlags = rawFlags
                if modifiers.contains(.option) {
                    // Option+₩ -> literal ₩
                    newFlags.remove(.maskAlternate)
                } else {
                    // Plain ₩ -> Option+₩ (which macOS Korean 2-Set maps directly to backtick `` ` ``)
                    newFlags.insert(.maskAlternate)
                }
                return InPlaceKeyEdit(keyCode: keyCode, flags: newFlags)
            }
        }

        // 3. Shift + Backspace -> Forward Delete (⌦)
        if shiftBackspaceForwardDeleteEnabled && keyCode == Int64(kVK_Delete) && modifiers == [.shift] {
            var newFlags = rawFlags
            newFlags.remove(.maskShift)
            return InPlaceKeyEdit(keyCode: Int64(kVK_ForwardDelete), flags: newFlags)
        }

        return nil
    }
}
