// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// How tightly the menu bar metric blocks pack together. The standard reserve
/// keeps every number rock-steady by sizing blocks for their largest possible
/// value, which reads as wide gaps on short values (user feedback); compact
/// hugs the current number instead.
enum MenuBarMetricSpacing: String, CaseIterable {
    case standard, compact

    static var current: MenuBarMetricSpacing {
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.menuBarMetricSpacing) ?? ""
        return MenuBarMetricSpacing(rawValue: Defaults.sanitizedMenuBarMetricSpacing(raw)) ?? .standard
    }
}
/// How percentage based monitor readings appear in the menu bar. Values keep
/// the existing numeric blocks; bars replace CPU, GPU, memory and disk usage
/// with a compact vertical gauge. Readings without a fixed 0...100 scale stay
/// numeric in either mode.
enum MenuBarMetricAppearance: String, CaseIterable {
    case values, bars

    var allowsCombinedTemperatures: Bool { self == .values }

    static var current: MenuBarMetricAppearance {
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.menuBarMetricAppearance) ?? ""
        let appearance = Defaults.sanitizedMenuBarMetricAppearance(raw)
        return MenuBarMetricAppearance(rawValue: appearance) ?? .values
    }
}

enum MenuBarUsageBarSupport {
    static let defaultNormalColor = "#64D2FF"
    static let defaultElevatedColor = "#FFD60A"
    static let defaultCriticalColor = "#FF453A"
    static let defaultMediumThreshold = 70
    static let defaultHighThreshold = 90

    enum Level {
        case normal, elevated, critical
    }

    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double
    }

    static func memoryFraction(used: UInt64?, total: UInt64?) -> Double? {
        guard let used, let total, total > 0 else { return nil }
        return clampedFraction(Double(used) / Double(total))
    }

    static func clampedFraction(_ fraction: Double) -> Double {
        guard fraction.isFinite else { return 0 }
        return min(1, max(0, fraction))
    }

    /// Quantizing to the number of drawable pixels keeps the image cache
    /// bounded while retaining every visible fill level.
    static func fillLevel(for fraction: Double, steps: Int) -> Int {
        guard steps > 0 else { return 0 }
        return Int((clampedFraction(fraction) * Double(steps)).rounded())
    }

    static func thresholds(medium: Int, high: Int) -> (medium: Int, high: Int) {
        let medium = min(99, max(1, medium))
        let high = min(100, max(medium + 1, high))
        return (medium, high)
    }

    static func level(for fraction: Double,
                      mediumPercent: Int = defaultMediumThreshold,
                      highPercent: Int = defaultHighThreshold) -> Level {
        let thresholds = thresholds(medium: mediumPercent, high: highPercent)
        let percent = clampedFraction(fraction) * 100
        switch percent {
        case Double(thresholds.high)...: return .critical
        case Double(thresholds.medium)...: return .elevated
        default: return .normal
        }
    }

    static func currentLevel(for fraction: Double,
                             defaults: UserDefaults = .standard) -> Level {
        level(for: fraction,
              mediumPercent: defaults.integer(forKey: DefaultsKey.menuBarUsageBarMediumThreshold),
              highPercent: defaults.integer(forKey: DefaultsKey.menuBarUsageBarHighThreshold))
    }

    static func currentColorHex(for level: Level,
                                defaults: UserDefaults = .standard) -> String {
        switch level {
        case .normal:
            return sanitizedColorHex(defaults.string(forKey: DefaultsKey.menuBarUsageBarNormalColor),
                                     fallback: defaultNormalColor)
        case .elevated:
            return sanitizedColorHex(defaults.string(forKey: DefaultsKey.menuBarUsageBarElevatedColor),
                                     fallback: defaultElevatedColor)
        case .critical:
            return sanitizedColorHex(defaults.string(forKey: DefaultsKey.menuBarUsageBarCriticalColor),
                                     fallback: defaultCriticalColor)
        }
    }

    static func sanitizedColorHex(_ raw: String?, fallback: String) -> String {
        let fallback = normalizedColorHex(fallback) ?? defaultNormalColor
        guard let raw, let normalized = normalizedColorHex(raw) else { return fallback }
        return normalized
    }

    static func rgb(for raw: String?, fallback: String) -> RGB {
        let hex = sanitizedColorHex(raw, fallback: fallback)
        let digits = String(hex.dropFirst())
        let value = UInt64(digits, radix: 16) ?? 0
        return RGB(red: Double((value >> 16) & 0xFF) / 255,
                   green: Double((value >> 8) & 0xFF) / 255,
                   blue: Double(value & 0xFF) / 255)
    }

    static func hex(red: Double, green: Double, blue: Double) -> String {
        let components = [red, green, blue].map {
            Int((clampedFraction($0) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", components[0], components[1], components[2])
    }

    private static func normalizedColorHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEF")
        guard digits.count == 6,
              digits.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { return nil }
        return "#" + digits
    }

}

enum MenuBarSpacingSupport {
    /// Idle CPU/GPU readings live right at the one-to-two digit boundary
    /// (4% one tick, 10% the next); reserving the bare current digit count
    /// made the whole bar wobble on every crossing. Two digits cover 0-99
    /// without ever moving.
    static let compactMinimumDigits = 2

    /// Highest digit count each block has shown this session, so a spike to
    /// three digits widens that block once and keeps it there instead of
    /// letting the width oscillate while the value hovers at the boundary.
    /// Touched only on the main thread (status item refresh and the settings
    /// preview both render there).
    private static var digitHighWater: [String: Int] = [:]

    /// A finite Keep Awake countdown is the only menu-bar content whose text
    /// changes just because time passed. Everything else refreshes from its
    /// publisher or preference change, so no timer should live at rest.
    static func needsTitleRefreshTimer(keepAwakeActive: Bool,
                                       showsCountdown: Bool,
                                       hasEndDate: Bool) -> Bool {
        keepAwakeActive && showsCountdown && hasEndDate
    }

    /// The reserve compact mode uses for a metric block: the current value's
    /// shape, widened to at least `compactMinimumDigits` digits and to the
    /// block's session high-water mark. Stable by construction; still far
    /// narrower than reserving each metric's absolute maximum.
    static func compactReserve(label: String, value: String) -> String {
        let digits = value.filter(\.isNumber).count
        let floor = compactFloor(currentDigits: digits, highWater: digitHighWater[label])
        digitHighWater[label] = floor
        return digitMatchedReserve(for: value, minimumDigits: floor)
    }

    static func compactFloor(currentDigits: Int, highWater: Int?) -> Int {
        max(currentDigits, compactMinimumDigits, highWater ?? 0)
    }

    /// A same-width stand-in for the value ("14%" gives "88%"), padded with
    /// extra digits in front of the first number until `minimumDigits` is
    /// met ("4%" with a minimum of 2 gives "88%"). Values without digits are
    /// returned shape-for-shape.
    static func digitMatchedReserve(for value: String, minimumDigits: Int = 0) -> String {
        var out = ""
        var digitCount = value.filter(\.isNumber).count
        var padded = false
        for character in value {
            if character.isNumber, !padded {
                while digitCount < minimumDigits {
                    out.append("8")
                    digitCount += 1
                }
                padded = true
            }
            out.append(character.isNumber ? "8" : character)
        }
        return out
    }

    /// The glue string drawn between two metric blocks.
    static func blockGlue(readableStyle: Bool, spacing: MenuBarMetricSpacing) -> String {
        switch spacing {
        case .standard: return readableStyle ? "  " : " "
        case .compact: return readableStyle ? " " : "\u{200A}"
        }
    }

    /// Whether the app glyph may hide so the menu bar shows metrics only
    /// (user request). Every gate protects the same invariant: the status
    /// item must never end up with no image and no text, and hiding must
    /// never swallow a signal the user opted into.
    /// - `metricsEnabled` keeps a countdown-only title from hiding the glyph.
    /// - `renderedTitleLength` covers the launch gap where metrics are on
    ///   but the first sample has not landed yet (empty title).
    /// - `separateMetrics` keeps the glyph when metrics live in their own
    ///   status items and the main one would otherwise be empty.
    /// - `mustShowForSignal` brings the glyph back while it carries a signal
    ///   (update available, a running Keep Awake, mic muted indicator).
    static func shouldHideStatusIcon(optionEnabled: Bool,
                                     separateMetrics: Bool,
                                     metricsEnabled: Bool,
                                     renderedTitleLength: Int,
                                     mustShowForSignal: Bool) -> Bool {
        optionEnabled
            && !separateMetrics
            && metricsEnabled
            && renderedTitleLength > 0
            && !mustShowForSignal
    }

    /// Whether a running Keep Awake session needs the glyph that metrics
    /// hide: the tinted or swapped glyph is the session's only mark there.
    /// Untinted, the app's own mark looks the same idle and active.
    static func keepAwakeSignals(active: Bool, tint: KeepAwakeIconTint, style: KeepAwakeActiveIcon) -> Bool {
        active && (tint != .none || style != .vorssaint)
    }

    /// Whether the whole main status item may hide in the separate-items
    /// mode, where each metric is its own clickable item and the main one
    /// carries only the glyph. It may only vanish while at least one metric
    /// item is actually installed (the panel stays reachable through them),
    /// its own title is empty (an active countdown renders there and must
    /// not disappear), and no signal needs the glyph back.
    static func shouldHideMainStatusItem(optionEnabled: Bool,
                                         separateMetrics: Bool,
                                         metricItemsShown: Int,
                                         renderedTitleLength: Int,
                                         mustShowForSignal: Bool) -> Bool {
        optionEnabled
            && separateMetrics
            && metricItemsShown > 0
            && renderedTitleLength == 0
            && !mustShowForSignal
    }

    /// Whether Dynamic Island takes the glyph's place (user request). The
    /// island itself opens Settings and the panel, so the glyph may go for as
    /// long as the island runs. If the island hides in fullscreen, the icon
    /// returns for access to the app even when both options were saved before
    /// this behavior existed. Signals also bring it back, and text the main
    /// item carries (metrics, a countdown) keeps the item.
    static func islandHidesStatusIcon(in defaults: UserDefaults, hiddenInFullscreen: Bool = false) -> Bool {
        defaults.bool(forKey: DefaultsKey.notchHidesMenuBarIcon)
            && NotchSupport.isEnabled(in: defaults)
            && !hiddenInFullscreen
    }

    /// How many refreshes in a row a metric may render nothing before its item
    /// goes. Long enough to ride out a sensor that skips a tick, short enough
    /// that a reading which stops for good does not leave an empty slot behind.
    /// Refreshes come from the monitor tick and from anything else that redraws
    /// the bar, so this is a small number of seconds, not an exact delay.
    static let emptyMetricRendersBeforeRemoval = 5

    /// Whether a pinned metric keeps its own item in the menu bar right now.
    /// A reading that is momentarily unavailable renders nothing for a tick,
    /// and taking the item away and putting it back for that is both a
    /// visible flicker and the churn the menu bar copes with worst. An item
    /// that already exists stays and goes blank, until the reading has been
    /// missing long enough to call it gone.
    static func keepsMetricStatusItem(hasRenderedTitle: Bool,
                                      itemExists: Bool,
                                      consecutiveEmptyRenders: Int = 0) -> Bool {
        if hasRenderedTitle { return true }
        guard itemExists else { return false }
        return consecutiveEmptyRenders < emptyMetricRendersBeforeRemoval
    }
}

enum StatusItemPlacementSupport {
    static let mainAutosaveName = "MacSuiteMenuBarItem"
    static let maxPlacementGeneration = 10_000

    static func placementGeneration(in defaults: UserDefaults) -> Int {
        min(max(defaults.integer(forKey: DefaultsKey.statusItemPlacementGeneration), 0),
            maxPlacementGeneration)
    }

    static func mainAutosaveName(in defaults: UserDefaults) -> String {
        autosaveName(forGeneration: placementGeneration(in: defaults))
    }

    static func autosaveName(forGeneration generation: Int) -> String {
        let generation = min(max(generation, 0), maxPlacementGeneration)
        guard generation > 0 else { return mainAutosaveName }
        return "\(mainAutosaveName).\(generation)"
    }

    static func preferredPositionKey(for autosaveName: String) -> String {
        "NSStatusItem Preferred Position \(autosaveName)"
    }

    /// The visibility macOS remembers for one item identity, in both the
    /// spellings it has used. Left behind, either keeps the item marked as
    /// hidden, which is the state the recovery exists to undo.
    private static func clearRememberedVisibility(of name: String, in defaults: UserDefaults) {
        defaults.removeObject(forKey: "NSStatusItem Visible \(name)")
        defaults.removeObject(forKey: "NSStatusItem VisibleCC \(name)")
    }

    private static func clearPreferredPosition(of name: String, in defaults: UserDefaults) {
        defaults.removeObject(forKey: preferredPositionKey(for: name))
    }

    private static func clearAllRememberedState(of name: String, in defaults: UserDefaults) {
        clearRememberedVisibility(of: name, in: defaults)
        clearPreferredPosition(of: name, in: defaults)
    }

    /// Undoes a remembered hidden state while leaving the arranged position
    /// alone. An item that starts over with no saved position is born at the
    /// left end of the status area, against the notch, which is the first
    /// zone macOS drops from a crowded bar (issue #167) — so the spot the
    /// person already arranged is worth far more than a fresh identity, and
    /// is only given up when keeping it demonstrably fails.
    static func clearRememberedVisibility(in defaults: UserDefaults) {
        clearRememberedVisibility(of: mainAutosaveName(in: defaults), in: defaults)
    }

    static func bumpPlacementGeneration(in defaults: UserDefaults) {
        let previousGeneration = placementGeneration(in: defaults)
        // Sweep every identity this install may have minted. Leaving Visible /
        // Preferred keys behind for older generations is how recovery quietly
        // accumulates junk without helping the next attempt (#1394).
        for generation in 0...previousGeneration {
            clearAllRememberedState(of: autosaveName(forGeneration: generation), in: defaults)
        }
        let nextGen = (previousGeneration % maxPlacementGeneration) + 1
        defaults.set(nextGen, forKey: DefaultsKey.statusItemPlacementGeneration)
        let nextName = mainAutosaveName(in: defaults)
        clearAllRememberedState(of: nextName, in: defaults)
    }

    /// Whether a status item's window frame says the icon is actually in a
    /// menu bar. Intersecting a screen is not enough: an item macOS declines
    /// to place at all (macOS 26 with the app switched off under System
    /// Settings > Menu Bar > "Allow in the Menu Bar") keeps its window at the
    /// bottom-left origin of the main display, sized like a real item, which
    /// intersects that screen and used to pass for "appeared" (#1394). Only a
    /// frame sitting in the menu bar band of an attached screen counts.
    static func isPlacedStatusFrame(_ frame: CGRect, screenFrames: [CGRect]) -> Bool {
        StatusItemAnchorSupport.isTrustworthyStatusFrame(frame, screenFrames: screenFrames)
    }

    /// On notched MacBooks, overflowing menu bar extras are pushed left of
    /// `auxiliaryTopRightArea` behind the camera housing while `isVisible` stays
    /// `true` and the window frame remains inside the top menu bar band.
    static func isOccludedByNotch(
        _ frame: CGRect,
        screenFrame: CGRect,
        auxiliaryTopRight: CGRect?
    ) -> Bool {
        guard screenFrame.intersects(frame),
              let rightArea = auxiliaryTopRight,
              rightArea.width > 0 else {
            return false
        }
        return frame.minX < rightArea.minX - 2
    }

    /// While macOS is still settling a newborn status window, recovery must
    /// keep waiting instead of escalating to an identity reset or the
    /// "still hidden" alert (#1394).
    static func shouldKeepWaitingForSettlement(isOnScreen: Bool,
                                               isSettling: Bool,
                                               settlingGraceLeft: Int) -> Bool {
        !isOnScreen && isSettling && settlingGraceLeft > 0
    }

    /// Removes ONLY remembered `Visible` / `VisibleCC` keys that explicitly store
    /// `false` (`0`) for `autosaveName`, leaving `Preferred Position` untouched so
    /// the user's arranged menu bar location survives relaunches and updates.
    static func clearStaleHiddenFlagsIfNeeded(for autosaveName: String,
                                              in defaults: UserDefaults) {
        for key in ["NSStatusItem Visible \(autosaveName)",
                    "NSStatusItem VisibleCC \(autosaveName)"] {
            if let boolVal = defaults.object(forKey: key) as? Bool, !boolVal {
                defaults.removeObject(forKey: key)
            } else if let numVal = defaults.object(forKey: key) as? NSNumber,
                      numVal.intValue == 0 {
                defaults.removeObject(forKey: key)
            }
        }
    }

    /// Restores a previously saved `Preferred Position` ONLY if the key is missing
    /// (for example, if macOS/AppKit dropped it during an update teardown), never
    /// overwriting an existing position.
    static func restorePreferredPositionIfMissing(_ position: Double?,
                                                  for autosaveName: String,
                                                  in defaults: UserDefaults) {
        guard let position, position.isFinite, position >= 0 else { return }
        let key = preferredPositionKey(for: autosaveName)
        guard defaults.object(forKey: key) == nil else { return }
        defaults.set(position, forKey: key)
    }

    /// Applies a pre-update menu bar visibility/position snapshot BEFORE
    /// `StatusItemController` creates its `NSStatusItem` instances so AppKit binds
    /// to the preserved preferred positions without stale hidden flags.
    static func prepareForPostUpdateLaunch(snapshot: PostUpdateMenuBarSnapshot,
                                           in defaults: UserDefaults) {
        let mainName = mainAutosaveName(in: defaults)
        if snapshot.mainIconWasOnScreen, !snapshot.mainIconHiddenByChoice {
            if mainName == snapshot.mainAutosaveName {
                restorePreferredPositionIfMissing(snapshot.mainPreferredPosition,
                                                  for: mainName,
                                                  in: defaults)
            }
            clearStaleHiddenFlagsIfNeeded(for: mainName, in: defaults)
        }
        if snapshot.aiTokenBarWasEnabled, snapshot.aiTokenBarWasOnScreen {
            restorePreferredPositionIfMissing(snapshot.aiTokenBarPreferredPosition,
                                              for: snapshot.aiTokenBarAutosaveName,
                                              in: defaults)
            clearStaleHiddenFlagsIfNeeded(for: snapshot.aiTokenBarAutosaveName, in: defaults)
        }
        if defaults.bool(forKey: DefaultsKey.tailIMEShowMenuBarBadge) {
            clearStaleHiddenFlagsIfNeeded(for: "MacSuiteTailIMEBadge", in: defaults)
        }
    }
}

/// Snapshot of live menu bar visibility & preferred positions captured right
/// before an in-app update terminates MacSuite. Consumed once on the relaunched
/// version so menu bar visibility settings and arranged spots stay preserved.
struct PostUpdateMenuBarSnapshot: Codable, Equatable {
    static let maxAgeSeconds: TimeInterval = 15 * 60

    let fromVersion: String
    let expectedVersion: String
    let mainIconWasOnScreen: Bool
    let mainIconHiddenByChoice: Bool
    let aiTokenBarWasEnabled: Bool
    let aiTokenBarWasOnScreen: Bool
    let mainAutosaveName: String
    let mainPreferredPosition: Double?
    let aiTokenBarAutosaveName: String
    let aiTokenBarPreferredPosition: Double?
    let capturedAt: TimeInterval

    func isFresh(now: TimeInterval) -> Bool {
        let elapsed = now - capturedAt
        return elapsed >= -60 && elapsed <= Self.maxAgeSeconds
    }

    var expectsAnyVisibleItem: Bool {
        (mainIconWasOnScreen && !mainIconHiddenByChoice)
            || (aiTokenBarWasEnabled && aiTokenBarWasOnScreen)
    }

    static func save(_ snapshot: PostUpdateMenuBarSnapshot, in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: DefaultsKey.postUpdateMenuBarSnapshot)
        }
    }

    /// Reads and clears any pending snapshot, returning it only when fresh and
    /// matching `currentVersion` (a failed update that relaunched the previous
    /// build must not run post-update recovery as if the update succeeded).
    static func consumeFresh(currentVersion: String,
                             in defaults: UserDefaults = .standard,
                             now: TimeInterval = Date().timeIntervalSince1970) -> PostUpdateMenuBarSnapshot? {
        guard let data = defaults.data(forKey: DefaultsKey.postUpdateMenuBarSnapshot) else {
            return nil
        }
        defaults.removeObject(forKey: DefaultsKey.postUpdateMenuBarSnapshot)
        guard let decoded = try? JSONDecoder().decode(PostUpdateMenuBarSnapshot.self, from: data),
              decoded.isFresh(now: now),
              decoded.expectedVersion == currentVersion else {
            return nil
        }
        return decoded
    }

    /// Synthesizes a conservative post-upgrade expectation for first-hop
    /// upgrades from builds predating pre-update snapshots (e.g. v1.5.2 → v1.5.3)
    /// or DMG drag-and-drop replacements.
    static func synthesizedForVersionUpgrade(fromVersion: String,
                                             currentVersion: String,
                                             mainIconHiddenByChoice: Bool,
                                             aiTokenBarEnabled: Bool,
                                             in defaults: UserDefaults = .standard,
                                             now: TimeInterval = Date().timeIntervalSince1970) -> PostUpdateMenuBarSnapshot {
        let mainName = StatusItemPlacementSupport.mainAutosaveName(in: defaults)
        return PostUpdateMenuBarSnapshot(
            fromVersion: fromVersion,
            expectedVersion: currentVersion,
            mainIconWasOnScreen: !mainIconHiddenByChoice,
            mainIconHiddenByChoice: mainIconHiddenByChoice,
            aiTokenBarWasEnabled: aiTokenBarEnabled,
            aiTokenBarWasOnScreen: aiTokenBarEnabled,
            mainAutosaveName: mainName,
            mainPreferredPosition: defaults.object(forKey: StatusItemPlacementSupport.preferredPositionKey(for: mainName)) as? Double,
            aiTokenBarAutosaveName: "MacSuiteAITokenBar",
            aiTokenBarPreferredPosition: defaults.object(forKey: StatusItemPlacementSupport.preferredPositionKey(for: "MacSuiteAITokenBar")) as? Double,
            capturedAt: now
        )
    }
}

/// Pure escalation policy for post-update menu bar recovery.
/// Preserves the user's arranged spot first (settle → soft recreate keeping
/// `Preferred Position`), and escalates to an identity reset only when allowed
/// (confirmed on-screen prior to update, or no external menu bar manager is
/// intentionally hiding the item) and macOS has NOT disallowed the app in
/// System Settings › Menu Bar.
enum PostUpdateMenuBarRecoveryPolicy {
    enum Phase: Equatable {
        case waitingInitial
        case waitingAfterRecreate
    }

    enum Action: Equatable {
        case done
        case waitNextTick
        case softRecreatePreservingPosition
        case resetPlacementIdentity
        case stopDisallowedBySystem
        case stopDeferredToExternalManager
        case abort
    }

    enum LaunchPlan: Equatable {
        case recover(snapshot: PostUpdateMenuBarSnapshot, hasConfirmedPreUpdateSnapshot: Bool)
        case skipBecauseConfirmedHidden
        case legacyFallback
    }

    /// Selects the post-update menu bar recovery plan at launch.
    /// When a confirmed pre-update snapshot is present, it is authoritative:
    /// if it reports no visible items before the update, recovery is skipped
    /// instead of falling through to a synthesized upgrade snapshot.
    static func selectLaunchPlan(
        inAppSnapshot: PostUpdateMenuBarSnapshot?,
        previousVersion: String?,
        currentVersion: String,
        isVersionUpgrade: Bool,
        mainIconHiddenByChoice: Bool,
        aiTokenBarEnabled: Bool,
        in defaults: UserDefaults = .standard,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> LaunchPlan {
        if let inAppSnapshot {
            return inAppSnapshot.expectsAnyVisibleItem
                ? .recover(snapshot: inAppSnapshot, hasConfirmedPreUpdateSnapshot: true)
                : .skipBecauseConfirmedHidden
        }
        if isVersionUpgrade, let previousVersion {
            let synthesized = PostUpdateMenuBarSnapshot.synthesizedForVersionUpgrade(
                fromVersion: previousVersion,
                currentVersion: currentVersion,
                mainIconHiddenByChoice: mainIconHiddenByChoice,
                aiTokenBarEnabled: aiTokenBarEnabled,
                in: defaults,
                now: now
            )
            return synthesized.expectsAnyVisibleItem
                ? .recover(snapshot: synthesized, hasConfirmedPreUpdateSnapshot: false)
                : .legacyFallback
        }
        return .legacyFallback
    }

    static func nextAction(phase: Phase,
                           attemptsLeft: Int,
                           mainNeeded: Bool,
                           mainOnScreen: Bool,
                           aiTokenBarNeeded: Bool,
                           aiTokenBarOnScreen: Bool,
                           mainHiddenByUserChoice: Bool,
                           hasConfirmedPreUpdateSnapshot: Bool,
                           externalManagerRunning: Bool,
                           systemAllowance: MenuBarAllowanceSupport.Allowance) -> Action {
        let effectiveMainNeeded = mainNeeded && !mainHiddenByUserChoice
        let allNeededVisible = (!effectiveMainNeeded || mainOnScreen)
            && (!aiTokenBarNeeded || aiTokenBarOnScreen)
        if !effectiveMainNeeded && !aiTokenBarNeeded {
            return .abort
        }
        if allNeededVisible {
            return .done
        }
        if attemptsLeft > 1 {
            return .waitNextTick
        }
        switch phase {
        case .waitingInitial:
            if externalManagerRunning && !hasConfirmedPreUpdateSnapshot {
                return .stopDeferredToExternalManager
            }
            return .softRecreatePreservingPosition
        case .waitingAfterRecreate:
            if systemAllowance == .disallowed {
                return .stopDisallowedBySystem
            }
            if externalManagerRunning && !hasConfirmedPreUpdateSnapshot {
                return .stopDeferredToExternalManager
            }
            return .resetPlacementIdentity
        }
    }
}
