// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Darwin
import Foundation

/// Cross-process exclusive `flock` serializing all MacSuite HID `UserKeyMapping` read-modify-write
/// and crash/uninstall recovery paths (TailIME, SuperKey, and Unified Keyboard Mapper) so concurrent
/// `SIGKILL` cleanup helpers never overwrite each other's restorations.
enum HIDCleanupFileLock {
    private static let lockPath = "/tmp/macsuite-hid-cleanup-\(getuid()).lock"
    private static let threadDepthKey = "com.wmyung.macsuite.hidCleanupLockDepth"

    static func withExclusiveLock<T>(_ body: () -> T) -> T {
        let dict = Thread.current.threadDictionary
        let depth = (dict[threadDepthKey] as? Int) ?? 0
        if depth > 0 {
            dict[threadDepthKey] = depth + 1
            defer { dict[threadDepthKey] = depth }
            return body()
        }
        let fd = open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        if fd >= 0 {
            _ = flock(fd, LOCK_EX)
        }
        dict[threadDepthKey] = 1
        defer {
            dict[threadDepthKey] = 0
            if fd >= 0 {
                _ = flock(fd, LOCK_UN)
                close(fd)
            }
        }
        return body()
    }
}

/// Curated Apple TN2450 / USB HID + AppleVendorTopCase key usages supported by macOS `UserKeyMapping`.
enum HIDRemapKey: String, Codable, CaseIterable, Identifiable, Hashable {
    case fnGlobe
    case leftCommand
    case rightCommand
    case leftOption
    case rightOption
    case leftControl
    case rightControl
    case leftShift
    case rightShift
    case capsLock
    case backslash
    case forwardDelete
    case backspace
    case escape
    case grave
    case f13, f14, f15, f16, f17, f18, f19, f20
    case lang1
    case lang2

    var id: String { rawValue }

    /// Full 64-bit HID usage (`(usagePage << 32) | usage`).
    var hidUsage: UInt64 {
        switch self {
        case .fnGlobe:       return 0xFF00000003 // AppleVendorTopCase KeyboardFn (Globe)
        case .leftCommand:   return 0x7000000E3
        case .rightCommand:  return 0x7000000E7
        case .leftOption:    return 0x7000000E2
        case .rightOption:   return 0x7000000E6
        case .leftControl:   return 0x7000000E0
        case .rightControl:  return 0x7000000E4
        case .leftShift:     return 0x7000000E1
        case .rightShift:    return 0x7000000E5
        case .capsLock:      return 0x700000039
        case .backslash:     return 0x700000031
        case .forwardDelete: return 0x70000004C
        case .backspace:     return 0x70000002A
        case .escape:        return 0x700000029
        case .grave:         return 0x700000035
        case .f13:           return 0x700000068
        case .f14:           return 0x700000069
        case .f15:           return 0x70000006A
        case .f16:           return 0x70000006B
        case .f17:           return 0x70000006C
        case .f18:           return 0x70000006D
        case .f19:           return 0x70000006E
        case .f20:           return 0x70000006F
        case .lang1:         return 0x700000090
        case .lang2:         return 0x700000091
        }
    }

    func displayName(korean: Bool) -> String {
        switch self {
        case .fnGlobe:       return "Fn / Globe"
        case .leftCommand:   return korean ? "왼쪽 Command (⌘)" : "Left Command (⌘)"
        case .rightCommand:  return korean ? "오른쪽 Command (⌘)" : "Right Command (⌘)"
        case .leftOption:    return korean ? "왼쪽 Option (⌥)" : "Left Option (⌥)"
        case .rightOption:   return korean ? "오른쪽 Option (⌥)" : "Right Option (⌥)"
        case .leftControl:   return korean ? "왼쪽 Control (⌃)" : "Left Control (⌃)"
        case .rightControl:  return korean ? "오른쪽 Control (⌃)" : "Right Control (⌃)"
        case .leftShift:     return korean ? "왼쪽 Shift (⇧)" : "Left Shift (⇧)"
        case .rightShift:    return korean ? "오른쪽 Shift (⇧)" : "Right Shift (⇧)"
        case .capsLock:      return "Caps Lock (⇪)"
        case .backslash:     return korean ? "백슬래시 (\\)" : "Backslash (\\)"
        case .forwardDelete: return korean ? "앞으로 삭제 (⌦)" : "Forward Delete (⌦)"
        case .backspace:     return korean ? "Backspace (⌫)" : "Backspace (⌫)"
        case .escape:        return "Escape (⎋)"
        case .grave:         return "` / ~ (Backquote)"
        case .f13:           return "F13"
        case .f14:           return "F14"
        case .f15:           return "F15"
        case .f16:           return "F16"
        case .f17:           return "F17"
        case .f18:           return "F18"
        case .f19:           return "F19"
        case .f20:           return "F20"
        case .lang1:         return korean ? "한/영 (Lang1)" : "Lang1 / Kana"
        case .lang2:         return korean ? "영수 (Lang2)" : "Lang2 / Eisuu"
        }
    }

    static func fromKarabinerName(_ raw: String) -> HIDRemapKey? {
        switch raw.lowercased() {
        case "fn", "keyboard_fn": return .fnGlobe
        case "left_command", "left_gui": return .leftCommand
        case "right_command", "right_gui": return .rightCommand
        case "left_option", "left_alt": return .leftOption
        case "right_option", "right_alt": return .rightOption
        case "left_control": return .leftControl
        case "right_control": return .rightControl
        case "left_shift": return .leftShift
        case "right_shift": return .rightShift
        case "caps_lock": return .capsLock
        case "backslash": return .backslash
        case "delete_forward": return .forwardDelete
        case "delete_or_backspace": return .backspace
        case "escape": return .escape
        case "grave_accent_and_tilde": return .grave
        case "f13": return .f13
        case "f14": return .f14
        case "f15": return .f15
        case "f16": return .f16
        case "f17": return .f17
        case "f18": return .f18
        case "f19": return .f19
        case "f20": return .f20
        case "lang1", "japanese_kana": return .lang1
        case "lang2", "japanese_eisuu": return .lang2
        default: return nil
        }
    }

    static func fromUsage(_ usage: UInt64) -> HIDRemapKey? {
        allCases.first { $0.hidUsage == usage }
    }
}

/// Identifies a physical keyboard target (or nil for Global Default across all physical keyboards).
struct KeyboardDeviceDescriptor: Codable, Equatable, Hashable, Identifiable {
    /// Scoped wildcard targeting ONLY Apple internal/built-in keyboards (never external keyboards).
    static let builtInOnly = KeyboardDeviceDescriptor(
        vendorID: nil,
        productID: nil,
        isBuiltIn: true,
        productName: "Built-in Keyboard",
        isClassWildcard: true
    )
    /// Scoped wildcard targeting ONLY external (Bluetooth / USB) keyboards (never built-in keyboards).
    static let externalOnly = KeyboardDeviceDescriptor(
        vendorID: nil,
        productID: nil,
        isBuiltIn: false,
        productName: "External Keyboard",
        isClassWildcard: true
    )

    static func isAppleVendor(_ vendorID: Int) -> Bool {
        // 0x05AC (1452) = Apple USB/SPI, 0x004C (76) = Apple Bluetooth SIG (DualTransport Magic Keyboard).
        vendorID == 0x05AC || vendorID == 0x004C
    }

    var id: String {
        if isBuiltIn { return "builtin:\(vendorID ?? 0):\(productID ?? 0)" }
        if isExternalWildcard { return "external:all" }
        return "usb:\(vendorID ?? 0):\(productID ?? 0):\(productName)"
    }
    let vendorID: Int?
    let productID: Int?
    let isBuiltIn: Bool
    let productName: String
    let isClassWildcard: Bool

    init(vendorID: Int?, productID: Int?, isBuiltIn: Bool, productName: String, isClassWildcard: Bool = false) {
        self.vendorID = vendorID
        self.productID = productID
        self.isBuiltIn = isBuiltIn
        self.productName = productName
        self.isClassWildcard = isClassWildcard
    }

    private enum CodingKeys: String, CodingKey {
        case vendorID, productID, isBuiltIn, productName, isClassWildcard
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vendorID = try c.decodeIfPresent(Int.self, forKey: .vendorID)
        productID = try c.decodeIfPresent(Int.self, forKey: .productID)
        isBuiltIn = try c.decode(Bool.self, forKey: .isBuiltIn)
        productName = try c.decode(String.self, forKey: .productName)
        isClassWildcard = try c.decodeIfPresent(Bool.self, forKey: .isClassWildcard) ?? false
    }

    var isBuiltInWildcard: Bool {
        (isClassWildcard && isBuiltIn) || (isBuiltIn && vendorID == nil && productID == nil)
    }

    var isExternalWildcard: Bool {
        isClassWildcard && !isBuiltIn
    }

    private static func isPlaceholderProductName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.caseInsensitiveCompare("Built-in Keyboard") == .orderedSame
            || trimmed.caseInsensitiveCompare("External Keyboard") == .orderedSame {
            return true
        }
        if trimmed.hasPrefix("Imported Device ") {
            return true
        }
        return trimmed.hasPrefix("Keyboard (") && trimmed.hasSuffix(")")
    }

    /// Match specificity score (`0` = no match, `1` = built-in/external wildcard,
    /// `2` = Apple DualTransport Bluetooth<->USB same ProductID, `3` = exact VID:PID or exact product name).
    func matchSpecificity(vendorID: Int?, productID: Int?, isBuiltIn: Bool, productName: String) -> Int {
        if isBuiltInWildcard {
            return isBuiltIn ? 1 : 0
        }
        if isExternalWildcard {
            return !isBuiltIn ? 1 : 0
        }
        let nameCompatible = Self.isPlaceholderProductName(self.productName)
            || Self.isPlaceholderProductName(productName)
            || self.productName.caseInsensitiveCompare(productName) == .orderedSame
        if self.isBuiltIn && isBuiltIn {
            if let sv = self.vendorID, let sp = self.productID, let dv = vendorID, let dp = productID {
                if sv == dv && sp == dp && nameCompatible { return 3 }
                return 0
            }
            return nameCompatible ? 1 : 0
        }
        if let sv = self.vendorID, let sp = self.productID, let dv = vendorID, let dp = productID {
            if sv == dv && sp == dp && nameCompatible { return 3 }
            // Apple DualTransport keyboards (e.g. Magic Keyboard 0x004C:0x029F BT <-> 0x05AC:0x029F USB)
            if Self.isAppleVendor(sv) && Self.isAppleVendor(dv) && sp == dp && sp > 0 && nameCompatible {
                return 2
            }
            return 0
        }
        if !Self.isPlaceholderProductName(self.productName)
            && self.productName.caseInsensitiveCompare(productName) == .orderedSame {
            return 3
        }
        return 0
    }

    func matches(vendorID: Int?, productID: Int?, isBuiltIn: Bool, productName: String) -> Bool {
        matchSpecificity(vendorID: vendorID, productID: productID, isBuiltIn: isBuiltIn, productName: productName) > 0
    }
}

struct HIDKeyRemapRule: Codable, Equatable, Identifiable, Hashable {
    let id: UUID
    /// `nil` applies to all physical keyboards unless overridden by a device-specific rule.
    var device: KeyboardDeviceDescriptor?
    var from: HIDRemapKey
    var to: HIDRemapKey
    var enabled: Bool

    init(id: UUID = UUID(),
         device: KeyboardDeviceDescriptor? = nil,
         from: HIDRemapKey,
         to: HIDRemapKey,
         enabled: Bool = true) {
        self.id = id
        self.device = device
        self.from = from
        self.to = to
        self.enabled = enabled
    }
}

struct HIDMappingUndoEntry: Codable, Equatable, Hashable {
    let src: UInt64
    let dst: UInt64
    /// Original destination before MacSuite wrote `(src, dst)`, or `nil` if unmapped previously.
    let originalDst: UInt64?
}

struct HIDDeviceUndoRecord: Codable, Equatable {
    let registryID: String
    let productName: String
    /// Stable keyboard descriptor so reconnected keyboards only match their own undo record.
    var device: KeyboardDeviceDescriptor?
    var entries: [HIDMappingUndoEntry]
}

struct HIDReconciledDeviceTable: Equatable {
    /// Final desired `(src, dst)` mappings owned by MacSuite for this physical keyboard.
    let desiredMappings: [UInt64: UInt64]
    /// Human-readable conflict notices if two subsystems claimed the same source key.
    let conflicts: [String]
}

/// Pure, unit-testable HID key-table reconciler & undo calculator.
/// Ensures TailIME, SuperKey, Global rules, and Per-Keyboard overrides compose safely
/// without overwriting each other or deleting unrelated user HID mappings.
enum UnifiedHIDRemapSupport {
    static let srcKey = "HIDKeyboardModifierMappingSrc"
    static let dstKey = "HIDKeyboardModifierMappingDst"

    /// Computes the merged desired `(src -> dst)` map for a single physical keyboard.
    /// Priority (highest wins): Per-Device rules > Global rules > SuperKey > TailIME.
    static func effectiveTable(for device: KeyboardDeviceDescriptor,
                               rules: [HIDKeyRemapRule],
                               tailIMEMapping: (src: UInt64, dst: UInt64)? = nil,
                               superKeyMapping: (src: UInt64, dst: UInt64)? = nil) -> HIDReconciledDeviceTable {
        var desired: [UInt64: UInt64] = [:]
        var owners: [UInt64: String] = [:]
        var conflicts: [String] = []

        // 1. TailIME base mapping (lowest priority, overridden cleanly if user explicitly remaps same source)
        if let tail = tailIMEMapping, tail.src != tail.dst {
            desired[tail.src] = tail.dst
            owners[tail.src] = "TailIME"
        }

        // 2. SuperKey mapping
        if let sk = superKeyMapping, sk.src != sk.dst {
            if let existing = owners[sk.src], desired[sk.src] != sk.dst {
                conflicts.append("\(existing) vs SuperKey on 0x\(String(sk.src, radix: 16))")
            }
            desired[sk.src] = sk.dst
            owners[sk.src] = "SuperKey"
        }

        // 3. Global custom rules
        for rule in rules where rule.enabled && rule.device == nil && rule.from != rule.to {
            let src = rule.from.hidUsage
            let dst = rule.to.hidUsage
            if let existing = owners[src], desired[src] != dst {
                conflicts.append("\(existing) overridden by Global rule \(rule.from.rawValue)→\(rule.to.rawValue)")
            }
            desired[src] = dst
            owners[src] = "Global"
        }

        // 4. Device-specific overrides ordered from broadest (1 = built-in/external wildcard)
        //    to most specific (2 = Apple DualTransport same PID, 3 = exact VID:PID or name),
        //    so an exact Magic Keyboard rule always beats a wildcard or global rule.
        let matchedDeviceRules: [(specificity: Int, index: Int, rule: HIDKeyRemapRule)] = rules.enumerated().compactMap { idx, rule in
            guard rule.enabled, let ruleDev = rule.device else { return nil }
            let spec = ruleDev.matchSpecificity(
                vendorID: device.vendorID,
                productID: device.productID,
                isBuiltIn: device.isBuiltIn,
                productName: device.productName
            )
            return spec > 0 ? (spec, idx, rule) : nil
        }.sorted { lhs, rhs in
            if lhs.specificity != rhs.specificity { return lhs.specificity < rhs.specificity }
            return lhs.index < rhs.index
        }

        for item in matchedDeviceRules {
            let rule = item.rule
            let src = rule.from.hidUsage
            let dst = rule.to.hidUsage
            if src == dst {
                // Explicit identity mapping removes any inherited global/wildcard remap for this keyboard!
                desired.removeValue(forKey: src)
            } else {
                desired[src] = dst
            }
        }

        return HIDReconciledDeviceTable(desiredMappings: desired, conflicts: conflicts)
    }

    /// Computes the next `UserKeyMapping` table and updated undo entries when transitioning a keyboard
    /// from `previousUndo` to `desired`, strictly preserving any unrelated user mappings.
    static func applyDelta(current: [(src: UInt64, dst: UInt64)],
                           previousUndo: [HIDMappingUndoEntry],
                           desired: [UInt64: UInt64]) -> (updated: [(src: UInt64, dst: UInt64)], newUndo: [HIDMappingUndoEntry]) {
        // Step 1: Revert previous MacSuite-owned entries back to their recorded originals.
        var base = restore(current: current, undoEntries: previousUndo)
        var newUndo: [HIDMappingUndoEntry] = []

        // Step 2: Apply each newly desired entry, recording its pre-existing destination from `base`.
        for src in desired.keys.sorted() {
            guard let dst = desired[src] else { continue }
            let origDst = base.first(where: { $0.src == src })?.dst
            base.removeAll(where: { $0.src == src })
            base.append((src: src, dst: dst))
            newUndo.append(HIDMappingUndoEntry(src: src, dst: dst, originalDst: origDst))
        }
        return (base, newUndo)
    }

    /// Restores ONLY the `(src, dst)` pairs recorded in `undoEntries`, putting back `originalDst`
    /// if one existed and leaving every other user mapping intact.
    static func restore(current: [(src: UInt64, dst: UInt64)],
                        undoEntries: [HIDMappingUndoEntry]) -> [(src: UInt64, dst: UInt64)] {
        var result = current
        for entry in undoEntries {
            let hadOurs = result.contains(where: { $0.src == entry.src && $0.dst == entry.dst })
            guard hadOurs else { continue }
            result.removeAll(where: { $0.src == entry.src && $0.dst == entry.dst })
            if let orig = entry.originalDst {
                result.append((src: entry.src, dst: orig))
            }
        }
        return result
    }

    /// Serializes a mapping array into `/usr/bin/hidutil property --set` JSON for crash recovery.
    static func hidutilJSON(for entries: [(src: UInt64, dst: UInt64)]) -> String {
        let items = entries.map {
            "{\"HIDKeyboardModifierMappingSrc\":\($0.src),\"HIDKeyboardModifierMappingDst\":\($0.dst)}"
        }.joined(separator: ",")
        return "{\"UserKeyMapping\":[\(items)]}"
    }
}
