// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Pure, hardware-independent helpers for TailIME HID remap recovery and uninstall cleanup.
enum TailIMEHIDRecoverySupport {
    static let srcKey = "HIDKeyboardModifierMappingSrc"
    static let dstKey = "HIDKeyboardModifierMappingDst"

    /// Source modifier usages that TailIME or SuperKey may remap to F18/F19/F20.
    static let knownSourceUsages: Set<UInt64> = [
        HIDKeyUsage.capsLock,
        HIDKeyUsage.rightCommand,
        HIDKeyUsage.rightOption,
        HIDKeyUsage.rightControl,
    ]

    /// Destination F-key usages used by TailIME (F18/F19/F20) and SuperKey (F18).
    static let knownTargetUsages: Set<UInt64> = [
        HIDKeyUsage.f18,
        HIDKeyUsage.f19,
        HIDKeyUsage.f20,
    ]

    /// Builds a valid `/usr/bin/hidutil --set` JSON payload representing the
    /// keyboard `UserKeyMapping` table with TailIME's remapping excluded.
    static func buildFallbackHIDUtilJSON(from mappings: [[String: NSNumber]],
                                         excludingSource: UInt64? = nil,
                                         restoringOriginalDst: UInt64? = nil) -> String {
        var filtered: [[String: UInt64]] = []
        for entry in mappings {
            guard let src = entry[srcKey]?.uint64Value,
                  let dst = entry[dstKey]?.uint64Value else { continue }
            if let excludingSource, src == excludingSource { continue }
            filtered.append([srcKey: src, dstKey: dst])
        }
        if let excludingSource, let restoringOriginalDst {
            filtered.append([srcKey: excludingSource, dstKey: restoringOriginalDst])
        }
        let root: [String: Any] = ["UserKeyMapping": filtered]
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return #"{"UserKeyMapping":[]}"#
        }
        return json
    }

    /// Strips only known TailIME/SuperKey modifier-to-F18/F19/F20 mappings
    /// while preserving all unrelated user key remappings (e.g. CapsLock -> Control).
    static func strippingOrphanedTailIMEMappings(from mappings: [[String: NSNumber]]) -> [[String: NSNumber]] {
        mappings.filter { entry in
            guard let src = entry[srcKey]?.uint64Value,
                  let dst = entry[dstKey]?.uint64Value else { return true }
            return !(knownSourceUsages.contains(src) && knownTargetUsages.contains(dst))
        }
    }
}
