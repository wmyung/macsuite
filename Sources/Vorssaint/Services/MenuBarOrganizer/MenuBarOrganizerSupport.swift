// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum MenuBarOrganizerMode: String, CaseIterable, Identifiable {
    case normal
    case enhanced

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> MenuBarOrganizerMode {
        guard let raw, let mode = MenuBarOrganizerMode(rawValue: raw) else { return .enhanced }
        return mode
    }
}

enum MenuBarOrganizerSymbol: String, CaseIterable, Identifiable {
    case ellipsis
    case chevron
    case dotsCircle
    case lines
    case grid

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> MenuBarOrganizerSymbol {
        guard let raw, let sym = MenuBarOrganizerSymbol(rawValue: raw) else { return .ellipsis }
        return sym
    }

    func sfSymbolName(expanded: Bool) -> String {
        switch self {
        case .ellipsis: return "ellipsis"
        case .chevron: return expanded ? "chevron.right" : "chevron.left"
        case .dotsCircle: return "ellipsis.circle"
        case .lines: return "line.3.horizontal"
        case .grid: return "circle.grid.2x2"
        }
    }
}

/// Pure, testable metadata describing one menu bar extra discovered via `AXExtrasMenuBar`.
struct MenuBarHiddenItemDescriptor: Identifiable, Equatable, Hashable {
    let id: String
    let pid: pid_t
    let bundleIdentifier: String
    let appName: String
    let title: String
    let itemDescription: String
    let frame: CGRect
    let axIndex: Int

    var displayLabel: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { return trimmedTitle }
        let trimmedDesc = itemDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDesc.isEmpty { return trimmedDesc }
        return appName
    }

    /// Short text badge shown alongside app icon (e.g. "한", "EN", "24°") when present.
    var shortBadgeText: String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 6 else { return nil }
        return trimmed
    }
}

/// Pure geometry, filtering, and timing logic for MenuBarOrganizer.
enum MenuBarSpacingPreset: String, CaseIterable, Identifiable {
    case systemDefault
    case compact
    case tight

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> MenuBarSpacingPreset {
        guard let raw, let preset = MenuBarSpacingPreset(rawValue: raw) else { return .systemDefault }
        return preset
    }

    /// Global macOS `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` values; nil resets to macOS defaults.
    var values: (spacing: Int, padding: Int)? {
        switch self {
        case .systemDefault: return nil
        case .compact: return (8, 6)
        case .tight: return (4, 4)
        }
    }
}

enum MenuBarDisplayAutoAction: Equatable {
    case collapse
    case expand
    case noChange
}

/// Safe `CFPreferences` writer for global macOS menu bar icon spacing/padding (zero shell calls).
enum MenuBarSpacingStore {
    static let spacingKey = "NSStatusItemSpacing" as CFString
    static let paddingKey = "NSStatusItemSelectionPadding" as CFString

    static func apply(preset: MenuBarSpacingPreset) -> Bool {
        if let vals = preset.values {
            CFPreferencesSetValue(spacingKey, vals.spacing as CFNumber,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSetValue(paddingKey, vals.padding as CFNumber,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        } else {
            CFPreferencesSetValue(spacingKey, nil,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSetValue(paddingKey, nil,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        return CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    static func currentPreset() -> MenuBarSpacingPreset {
        guard let sp = CFPreferencesCopyValue(spacingKey, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Int else {
            return .systemDefault
        }
        if sp <= 5 { return .tight }
        if sp <= 10 { return .compact }
        return .systemDefault
    }

    /// Restores macOS default menu bar icon spacing during full uninstall,
    /// ONLY if MacSuite itself previously changed it from `.systemDefault`.
    @discardableResult
    static func restoreIfManaged(defaults: UserDefaults = .standard) -> Bool {
        let preset = MenuBarSpacingPreset.sanitized(
            defaults.string(forKey: DefaultsKey.menuBarOrganizerSpacingPreset)
        )
        guard preset != .systemDefault else { return true }
        let ok = apply(preset: .systemDefault)
        if ok {
            defaults.removeObject(forKey: DefaultsKey.menuBarOrganizerSpacingPreset)
        }
        return ok
    }
}

enum MenuBarOrganizerLayout {
    static let hiddenSeparatorLength: CGFloat = 10_000
    static let expandedSeparatorLength: CGFloat = 14
    static let minAutoHideSeconds: Double = 2
    static let maxAutoHideSeconds: Double = 60
    static let defaultAutoHideSeconds: Double = 5
    static let menuBarBandHeight: CGFloat = 44

    /// System items that belong to macOS core chrome and should not be hijacked into
    /// the Enhanced popup unless explicitly placed to the left of the separator.
    static let coreSystemBundleIDs: Set<String> = [
        "com.apple.controlcenter",
        "com.apple.Spotlight",
        "com.apple.Siri",
    ]

    static func sanitizeAutoHideDelay(_ raw: Double) -> Double {
        guard raw.isFinite else { return defaultAutoHideSeconds }
        return min(max(raw.rounded(), minAutoHideSeconds), maxAutoHideSeconds)
    }

    /// Filters discovered `AXExtrasMenuBar` items to those positioned to the left of our separator
    /// (including items currently pushed to negative X when the separator is expanded to 10,000pt).
    static func filterHiddenItems(_ items: [MenuBarHiddenItemDescriptor],
                                  separatorLeftX: CGFloat,
                                  ownPID: pid_t,
                                  includeSystemExtras: Bool = false) -> [MenuBarHiddenItemDescriptor] {
        items
            .filter { item in
                guard item.pid != ownPID else { return false }
                guard item.frame.width > 0, item.frame.height > 0 else { return false }
                if !includeSystemExtras && coreSystemBundleIDs.contains(item.bundleIdentifier) {
                    return false
                }
                // Hidden items are either strictly to the left of the separator,
                // or pushed off-screen (negative X) while collapsed.
                return item.frame.maxX <= separatorLeftX + 2 || item.frame.minX < 0
            }
            .sorted { lhs, rhs in
                if abs(lhs.frame.minX - rhs.frame.minX) > 1 {
                    return lhs.frame.minX > rhs.frame.minX // closest to trigger first
                }
                if lhs.appName != rhs.appName {
                    return lhs.appName.localizedCaseInsensitiveCompare(rhs.appName) == .orderedAscending
                }
                return lhs.axIndex < rhs.axIndex
            }
    }

    /// Computes a notch-safe, screen-clamped AppKit (bottom-left origin) frame for the
    /// Enhanced Mode floating popup bar anchored directly below the trigger status item.
    static func popupFrame(anchorFrame: CGRect,
                           contentSize: CGSize,
                           screenVisibleFrame: CGRect,
                           screenFullFrame: CGRect) -> CGRect {
        let padding: CGFloat = 8
        let gapBelowMenuBar: CGFloat = 6

        // Anchor directly below the menu bar on the active screen.
        let topY = min(anchorFrame.minY, screenVisibleFrame.maxY) - gapBelowMenuBar
        let originY = max(screenVisibleFrame.minY + padding, topY - contentSize.height)

        let idealX = anchorFrame.midX - contentSize.width / 2
        let minX = screenFullFrame.minX + padding
        let maxX = max(minX, screenFullFrame.maxX - contentSize.width - padding)
        let originX = min(max(idealX, minX), maxX)

        return CGRect(x: originX.rounded(), y: originY.rounded(),
                      width: contentSize.width, height: contentSize.height)
    }

    /// True if a mouse pointer in AppKit global screen coordinates is still inside the
    /// menu bar band or the floating popup bar.
    static func pointerInsideInteractiveRegion(_ point: CGPoint,
                                               screenFrames: [CGRect],
                                               popupFrame: CGRect?) -> Bool {
        if let popupFrame, popupFrame.insetBy(dx: -12, dy: -12).contains(point) {
            return true
        }
        for screen in screenFrames {
            let barBand = CGRect(x: screen.minX,
                                 y: screen.maxY - menuBarBandHeight,
                                 width: screen.width,
                                 height: menuBarBandHeight + 4)
            if barBand.contains(point) {
                return true
            }
        }
        return false
    }

    /// Decides whether screen topology changes should auto-collapse (notch-only MacBook)
    /// or auto-expand (external display connected).
    static func displayAutoAction(hasNotchBuiltIn: Bool,
                                  hasExternalDisplay: Bool,
                                  autoCollapseOnNotchOnly: Bool,
                                  autoExpandOnExternalDisplay: Bool) -> MenuBarDisplayAutoAction {
        if hasExternalDisplay {
            return autoExpandOnExternalDisplay ? .expand : .noChange
        }
        if hasNotchBuiltIn && autoCollapseOnNotchOnly {
            return .collapse
        }
        return .noChange
    }
}
