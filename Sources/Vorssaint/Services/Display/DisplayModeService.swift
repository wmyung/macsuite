// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import SwiftUI

struct ManagedDisplayInfo: Identifiable, Equatable {
    let displayID: CGDirectDisplayID
    let monitorKey: String
    let name: String
    let isBuiltIn: Bool
    let isVirtualDisplay: Bool
    let currentMode: DisplayModeDescriptor?
    let allModes: [DisplayModeDescriptor]
    let currentRotation: DisplayRotationAngle
    let canRotate: Bool

    var id: CGDirectDisplayID { displayID }

    var hasHiDPIModes: Bool {
        allModes.contains(where: \.isHiDPI)
    }
}

enum PendingDisplayRevertKind: Equatable {
    case mode
    case rotation
    case arrangement
    case mirror
}

struct PendingDisplayRevert: Equatable {
    let displayID: CGDirectDisplayID
    let displayName: String
    let previousSummary: String
    var secondsRemaining: Int
    let kind: PendingDisplayRevertKind

    var isRotation: Bool { kind == .rotation }
}

/// Native CoreGraphics display mode switcher (HiDPI, resolution, refresh rate) and
/// per-monitor 0°/90°/180°/270° rotation with Carbon global shortcuts, shared 15-second
/// rollback protection, crash recovery, and a floating confirmation HUD on the rotated display.
final class DisplayModeService: ObservableObject {
    static let shared = DisplayModeService()

    @Published private(set) var displays: [ManagedDisplayInfo] = []
    @Published private(set) var pendingRevert: PendingDisplayRevert?
    @Published private(set) var lastError: String?
    @Published private(set) var rotationShortcuts: [DisplayRotationShortcutRule] = []
    @Published private(set) var recentFavoritesByBucket: [String: [DisplayModeRecentFavorite]] = [:]

    private enum RollbackTarget {
        case mode(displayID: CGDirectDisplayID, mode: CGDisplayMode)
        case rotation(displayID: CGDirectDisplayID, monitorKey: String, previousAngle: DisplayRotationAngle)
        case origins(primaryDisplayID: CGDirectDisplayID, savedOrigins: [(CGDirectDisplayID, CGPoint)])
        case mirror(physicalDisplayID: CGDirectDisplayID, virtualDisplayID: CGDirectDisplayID)

        var displayID: CGDirectDisplayID {
            switch self {
            case .mode(let id, _), .rotation(let id, _, _), .origins(let id, _): return id
            case .mirror(_, let virtualID): return virtualID
            }
        }
    }

    private var screenObserver: NSObjectProtocol?
    private var revertTimer: Timer?
    private var rollbackTarget: RollbackTarget?
    private var pendingAppliedMode: (displayID: CGDirectDisplayID, mode: CGDisplayMode)?
    private var liveModeLookup: [CGDirectDisplayID: [String: CGDisplayMode]] = [:]
    private var hudPanel: NSPanel?

    // Carbon RegisterEventHotKey state (main thread only).
    private static let hotkeySignature: OSType = 0x4D53_4452 // 'MSDR'
    private var hotkeyHandlerRef: EventHandlerRef?
    private var registeredHotKeys: [UInt32: EventHotKeyRef] = [:]
    private var hotKeyBindings: [UInt32: DisplayRotationShortcutRule] = [:]

    private init() {
        loadRotationShortcuts()
        loadRecentFavorites()
    }

    func syncWithPreferences() {
        if AppFeature.displayMode.isAvailable {
            start()
        } else {
            stop()
        }
    }

    func start() {
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.refresh()
                self?.repositionFloatingRevertHUDIfNeeded()
                self?.recoverPendingRotationAtLaunch()
            }
        }
        loadRotationShortcuts()
        loadRecentFavorites()
        VirtualDisplayService.shared.start()
        refresh()
        reregisterRotationHotKeys()
    }

    func stop() {
        // Revert any unconfirmed trial mode or rotation cleanly before stopping/quitting.
        cancelRevertTimer(revert: true)
        TailscaleDisplayService.shared.stop()
        VirtualDisplayService.shared.stop()
        unregisterAllRotationHotKeys()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
        displays = []
        liveModeLookup = [:]
    }

    /// Crash-recovery check invoked on app launch and display reconnects: if MacSuite terminated
    /// during an unconfirmed 15-second trial display rotation, restore the previous orientation
    /// and ONLY delete the recovery record once restoration is verified (or expired > 24h).
    func recoverPendingRotationAtLaunch() {
        // Do not interfere while an active in-process trial countdown owns the record.
        guard rollbackTarget == nil else { return }
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.displayRotationPendingRevert)
        guard let persisted = DisplayRotationSupport.decodePendingRevert(raw) else { return }

        // Expire abandoned records older than 24h (e.g. a permanently detached monitor).
        if Date() > persisted.deadline.addingTimeInterval(24 * 3600) {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.displayRotationPendingRevert)
            return
        }

        if displays.isEmpty {
            refresh()
        }
        let targetDisplayID: CGDirectDisplayID? =
            displays.first(where: { $0.monitorKey == persisted.monitorKey })?.displayID
            ?? displays.first(where: { $0.displayID == persisted.displayID })?.displayID

        // If the display is not attached yet, keep the record so screen-change reconnect can restore it.
        guard let targetID = targetDisplayID else { return }
        let current = DisplayRotationAngle(clampingDegrees: CGDisplayRotation(targetID))
        if current == persisted.previousAngle {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.displayRotationPendingRevert)
            return
        }
        if MonitorPanelBridge.setOrientation(persisted.previousAngle, for: targetID) {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.displayRotationPendingRevert)
            refresh()
        }
    }

    func refresh() {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displayIDs.count), &displayIDs, &count) == .success else {
            displays = []
            return
        }

        var screenNames: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                screenNames[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
            }
        }

        let rotationSupportMap = MonitorPanelBridge.orientationCapabilities()
        let options: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any] as CFDictionary
        var result: [ManagedDisplayInfo] = []
        var newLookup: [CGDirectDisplayID: [String: CGDisplayMode]] = [:]

        for idx in 0..<Int(count) {
            let id = displayIDs[idx]
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let isVirtual = VirtualDisplayService.shared.isVirtualDisplayID(id)
            let rawName = screenNames[id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name: String = {
                if !rawName.isEmpty { return rawName }
                if isVirtual { return VirtualDisplayIdentity.displayName }
                return isBuiltIn ? "Built-in Display" : "Display \(idx + 1)"
            }()
            let monitorKey = Self.monitorKey(for: id)
            let currentCG = CGDisplayCopyDisplayMode(id)
            let currentDesc = currentCG.map(Self.descriptor(from:))
            let currentRotation = DisplayRotationAngle(clampingDegrees: CGDisplayRotation(id))
            let canRotate = rotationSupportMap[id] ?? false

            var rawDescs: [DisplayModeDescriptor] = []
            var byID: [String: CGDisplayMode] = [:]
            if let rawModes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] {
                for mode in rawModes {
                    guard mode.isUsableForDesktopGUI() else { continue }
                    let desc = Self.descriptor(from: mode)
                    rawDescs.append(desc)
                    if byID[desc.id] == nil || desc.isNative {
                        byID[desc.id] = mode
                    }
                }
            }
            let cleaned = DisplayModeCatalog.deduplicateAndSort(rawDescs, includeStandard: true)
            newLookup[id] = byID
            result.append(ManagedDisplayInfo(
                displayID: id,
                monitorKey: monitorKey,
                name: name,
                isBuiltIn: isBuiltIn,
                isVirtualDisplay: isVirtual,
                currentMode: currentDesc,
                allModes: cleaned,
                currentRotation: currentRotation,
                canRotate: canRotate
            ))
        }

        // Virtual and external displays first so remote / external controls sit at the top.
        liveModeLookup = newLookup
        displays = result.sorted { lhs, rhs in
            if lhs.isVirtualDisplay != rhs.isVirtualDisplay { return lhs.isVirtualDisplay && !rhs.isVirtualDisplay }
            if lhs.isBuiltIn != rhs.isBuiltIn { return !lhs.isBuiltIn && rhs.isBuiltIn }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Resolution / Refresh Rate Switching

    func applyMode(_ descriptor: DisplayModeDescriptor,
                   to displayID: CGDirectDisplayID,
                   showFloatingHUD: Bool = false) {
        lastError = nil
        if liveModeLookup[displayID]?[descriptor.id] == nil {
            refresh()
        }
        guard let targetMode = liveModeLookup[displayID]?[descriptor.id] else {
            lastError = "Selected display mode is no longer available."
            return
        }

        // Shared rollback slot: if another display, a rotation, or an origin change has an unconfirmed trial, revert it first.
        if let existing = rollbackTarget {
            let needsRevert: Bool
            switch existing {
            case .mode(let id, _): needsRevert = (id != displayID)
            case .rotation, .origins, .mirror: needsRevert = true
            }
            if needsRevert {
                guard cancelRevertTimer(revert: true) else {
                    lastError = "Could not revert the previous display change before applying a new one."
                    return
                }
            }
        }

        // Preserve the original confirmed mode if retrying during an active 15s countdown on the same display.
        let confirmedRollback: CGDisplayMode
        if case let .mode(id, savedMode) = rollbackTarget, id == displayID {
            confirmedRollback = savedMode
        } else if let current = CGDisplayCopyDisplayMode(displayID) {
            confirmedRollback = current
        } else {
            lastError = "Could not capture current display mode for safe rollback; refusing change."
            return
        }

        let displayName = displays.first(where: { $0.displayID == displayID })?.name ?? "Display"
        let isVirtual = VirtualDisplayService.shared.isVirtualDisplayID(displayID)

        // Apply trial mode for this session only; persist permanently ONLY when user clicks Keep
        // (virtual displays always stay .forSession so macOS prefs aren't polluted on quit).
        guard commitDisplayMode(targetMode, to: displayID, option: .forSession) else {
            lastError = "macOS rejected the display mode change."
            return
        }

        pendingAppliedMode = (displayID, targetMode)
        startRevertCountdown(
            target: .mode(displayID: displayID, mode: confirmedRollback),
            displayName: displayName,
            previousSummary: Self.descriptor(from: confirmedRollback).shortSummary,
            showFloatingHUD: showFloatingHUD || isVirtual
        )
        refresh()
    }

    /// Applies a pre-confirmed preferred resolution immediately on initial virtual display startup
    /// without prompting a 15-second rollback banner. Always commits with `.forSession`.
    @discardableResult
    func applyVirtualModeSilently(_ descriptor: DisplayModeDescriptor, to displayID: CGDirectDisplayID) -> Bool {
        if liveModeLookup[displayID]?[descriptor.id] == nil {
            refresh()
        }
        guard let targetMode = liveModeLookup[displayID]?[descriptor.id] else { return false }
        let ok = commitDisplayMode(targetMode, to: displayID, option: .forSession)
        if ok {
            refresh()
        }
        return ok
    }

    /// Applies a newly added custom or unconfirmed initial resolution on a virtual display under
    /// 15-second rollback protection targeting a specified prior/safe resolution.
    /// Reverts any unrelated display's pending trial change first so no rollback slot is overwritten.
    @discardableResult
    func applyVirtualModeWithExplicitRollback(
        _ descriptor: DisplayModeDescriptor,
        rollbackTo rollbackDescriptor: DisplayModeDescriptor,
        displayID: CGDirectDisplayID
    ) -> Bool {
        lastError = nil
        if let existing = rollbackTarget {
            let needsRevert: Bool
            switch existing {
            case .mode(let id, _): needsRevert = (id != displayID)
            case .rotation, .origins, .mirror: needsRevert = true
            }
            if needsRevert {
                guard cancelRevertTimer(revert: true) else {
                    lastError = "Could not revert the previous display change before applying a new one."
                    return false
                }
            }
        }
        refresh()
        guard let targetMode = liveModeLookup[displayID]?[descriptor.id],
              let rollbackMode = liveModeLookup[displayID]?[rollbackDescriptor.id] else {
            lastError = "Could not locate requested or rollback mode on the virtual display."
            return false
        }
        guard commitDisplayMode(targetMode, to: displayID, option: .forSession) else {
            lastError = "macOS rejected the virtual display mode change."
            return false
        }
        pendingAppliedMode = (displayID, targetMode)
        startRevertCountdown(
            target: .mode(displayID: displayID, mode: rollbackMode),
            displayName: VirtualDisplayIdentity.displayName,
            previousSummary: rollbackDescriptor.shortSummary,
            showFloatingHUD: true
        )
        refresh()
        return true
    }

    /// Reverts any pending trial change targeting a display other than `excludingDisplayID`
    /// (or any rotation/origin change) before a virtual display recreate proceeds.
    @discardableResult
    func revertPendingRevertIfOtherDisplay(_ excludingDisplayID: CGDirectDisplayID?) -> Bool {
        guard let existing = rollbackTarget else { return true }
        switch existing {
        case .mode(let id, _) where id == excludingDisplayID:
            return true
        case .mode, .rotation, .origins, .mirror:
            return cancelRevertTimer(revert: true)
        }
    }

    /// Promotes `displayID` to the CoreGraphics main display (origin 0,0) while preserving
    /// relative positions of other active displays, guarded by 15-second automatic rollback.
    func makeDisplayMainWithRollback(displayID: CGDirectDisplayID, displayName: String) {
        lastError = nil
        if rollbackTarget != nil {
            guard cancelRevertTimer(revert: true) else {
                lastError = "Could not revert the previous display change before changing main display."
                return
            }
        }
        var activeIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(activeIDs.count), &activeIDs, &count) == .success, count > 1 else {
            return
        }
        let ids = Array(activeIDs.prefix(Int(count)))
        guard ids.contains(displayID) else { return }

        let savedOrigins: [(CGDirectDisplayID, CGPoint)] = ids.map { ($0, CGDisplayBounds($0).origin) }
        let targetOrigin = CGDisplayBounds(displayID).origin
        guard targetOrigin != .zero else { return }

        let shiftedOrigins: [(CGDirectDisplayID, CGPoint)] = savedOrigins.map { id, origin in
            (id, CGPoint(x: origin.x - targetOrigin.x, y: origin.y - targetOrigin.y))
        }
        guard commitDisplayOrigins(shiftedOrigins, option: .forSession) else {
            lastError = "macOS rejected the main display arrangement change."
            return
        }

        let isKo = L10n.shared.language == .ko
        startRevertCountdown(
            target: .origins(primaryDisplayID: displayID, savedOrigins: savedOrigins),
            displayName: displayName,
            previousSummary: isKo ? "이전 주 디스플레이" : "previous main display",
            showFloatingHUD: true
        )
        refresh()
    }

    /// Starts a 15-second floating confirmation HUD guarding a newly enabled HiDPI mirror set.
    /// Returns `false` without modifying the rollback slot if a prior pending change could not be reverted.
    @discardableResult
    func registerHiDPIMirrorRollback(
        physicalDisplayID: CGDirectDisplayID,
        virtualDisplayID: CGDirectDisplayID,
        displayName: String,
        previousSummary: String
    ) -> Bool {
        if rollbackTarget != nil {
            guard cancelRevertTimer(revert: true) else {
                lastError = "Could not revert the previous display change before applying HiDPI mirroring."
                return false
            }
        }
        startRevertCountdown(
            target: .mirror(physicalDisplayID: physicalDisplayID, virtualDisplayID: virtualDisplayID),
            displayName: displayName,
            previousSummary: previousSummary,
            showFloatingHUD: true
        )
        refresh()
        return true
    }

    /// Returns true if an unconfirmed trial revert is currently active on `displayID`.
    func hasPendingRevert(for displayID: CGDirectDisplayID) -> Bool {
        pendingRevert?.displayID == displayID
    }

    /// Clears a pending revert slot silently if the target display is intentionally torn down.
    func clearPendingRevertIfTargeting(_ displayID: CGDirectDisplayID) {
        guard let target = rollbackTarget, target.displayID == displayID else { return }
        cancelRevertTimer(revert: false)
    }

    // MARK: - Per-Monitor Display Rotation

    func applyRotation(_ targetAngle: DisplayRotationAngle, to displayID: CGDirectDisplayID) {
        lastError = nil
        guard let display = displays.first(where: { $0.displayID == displayID }) else {
            refresh()
            lastError = "대상 모니터를 찾지 못했습니다."
            return
        }
        guard display.canRotate else {
            lastError = "\(display.name) 모니터는 macOS 화면 회전을 지원하지 않습니다."
            return
        }

        let liveAngle = DisplayRotationAngle(clampingDegrees: CGDisplayRotation(displayID))
        if liveAngle == targetAngle { return }

        // Shared rollback slot: revert any pending mode change, origin change, or rotation on a different monitor first.
        if let existing = rollbackTarget {
            let needsRevert: Bool
            switch existing {
            case .rotation(let id, _, _): needsRevert = (id != displayID)
            case .mode, .origins, .mirror: needsRevert = true
            }
            if needsRevert {
                guard cancelRevertTimer(revert: true) else {
                    lastError = "이전 화면 변경을 되돌리지 못해 회전을 취소했습니다."
                    return
                }
            }
        }

        let confirmedPreviousAngle: DisplayRotationAngle
        let hadExistingRotationRollback: Bool
        if case let .rotation(id, _, prevAngle) = rollbackTarget, id == displayID {
            confirmedPreviousAngle = prevAngle
            hadExistingRotationRollback = true
        } else {
            confirmedPreviousAngle = liveAngle
            hadExistingRotationRollback = false
        }

        // Persist crash-recovery state BEFORE rotating so an unexpected exit still restores cleanly.
        let persisted = PersistedDisplayRotationRevert(
            monitorKey: display.monitorKey,
            displayID: displayID,
            previousAngle: confirmedPreviousAngle,
            deadline: Date().addingTimeInterval(TimeInterval(DisplayModeCatalog.revertTimeoutSeconds))
        )
        UserDefaults.standard.set(
            DisplayRotationSupport.encodePendingRevert(persisted),
            forKey: DefaultsKey.displayRotationPendingRevert
        )

        let appliedExact = MonitorPanelBridge.setOrientation(targetAngle, for: displayID)
        let afterAngle = DisplayRotationAngle(clampingDegrees: CGDisplayRotation(displayID))
        if !appliedExact && afterAngle == liveAngle {
            // Preserve any already-active trial recovery record for this monitor; clear only if none existed.
            if !hadExistingRotationRollback {
                UserDefaults.standard.removeObject(forKey: DefaultsKey.displayRotationPendingRevert)
            }
            lastError = "\(display.name) 화면을 \(targetAngle.shortLabel)로 회전하지 못했습니다."
            refresh()
            return
        }

        startRevertCountdown(
            target: .rotation(displayID: displayID, monitorKey: display.monitorKey, previousAngle: confirmedPreviousAngle),
            displayName: display.name,
            previousSummary: confirmedPreviousAngle.shortLabel,
            showFloatingHUD: true
        )
        refresh()
    }

    func rotateClockwise(displayID: CGDirectDisplayID) {
        let current = DisplayRotationAngle(clampingDegrees: CGDisplayRotation(displayID))
        applyRotation(current.nextClockwise, to: displayID)
    }

    func keepPendingMode() {
        if case .mirror = rollbackTarget {
            VirtualDisplayService.shared.confirmHiDPIMirroring()
        }
        if let applied = pendingAppliedMode {
            let desc = Self.descriptor(from: applied.mode)
            let isVirtual = VirtualDisplayService.shared.isVirtualDisplayID(applied.displayID)
            if isVirtual {
                // Virtual displays disappear on quit, so never write permanent WindowServer display prefs;
                // persist the confirmed mode cleanly in MacSuite preferences instead.
                VirtualDisplayService.shared.confirmAppliedMode(
                    width: desc.logicalWidth,
                    height: desc.logicalHeight,
                    isHiDPI: desc.isHiDPI,
                    hz: desc.roundedHz
                )
            } else if !commitDisplayMode(applied.mode, to: applied.displayID, option: .permanently) {
                lastError = "Display mode stayed active for this session, but permanent save failed."
            }
            recordRecentFavorite(desc, forDisplayID: applied.displayID, isVirtual: isVirtual)
        }
        cancelRevertTimer(revert: false)
    }

    // MARK: - Recent Resolution Favorites

    func favoriteBucketKey(for display: ManagedDisplayInfo) -> String {
        display.isVirtualDisplay
            ? DisplayModeRecentFavoritesStore.virtualDisplayBucketKey
            : display.monitorKey
    }

    func recentFavorites(for display: ManagedDisplayInfo) -> [DisplayModeRecentFavorite] {
        recentFavoritesByBucket[favoriteBucketKey(for: display)] ?? []
    }

    var virtualDisplayRecentFavorites: [DisplayModeRecentFavorite] {
        recentFavoritesByBucket[DisplayModeRecentFavoritesStore.virtualDisplayBucketKey] ?? []
    }

    func removeRecentFavorite(resolutionKey: String, forBucketKey bucketKey: String) {
        recentFavoritesByBucket = DisplayModeRecentFavoritesStore.remove(
            resolutionKey: resolutionKey,
            for: bucketKey,
            in: recentFavoritesByBucket
        )
        saveRecentFavorites()
    }

    private func recordRecentFavorite(
        _ descriptor: DisplayModeDescriptor,
        forDisplayID displayID: CGDirectDisplayID,
        isVirtual: Bool
    ) {
        let bucketKey: String
        if isVirtual {
            bucketKey = DisplayModeRecentFavoritesStore.virtualDisplayBucketKey
        } else if let existing = displays.first(where: { $0.displayID == displayID }) {
            bucketKey = existing.monitorKey
        } else {
            bucketKey = Self.stableMonitorKey(for: displayID)
        }
        let fav = DisplayModeRecentFavorite(descriptor: descriptor)
        recentFavoritesByBucket = DisplayModeRecentFavoritesStore.record(
            fav,
            for: bucketKey,
            in: recentFavoritesByBucket
        )
        saveRecentFavorites()
    }

    private func loadRecentFavorites() {
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.displayModeRecentFavorites)
        recentFavoritesByBucket = DisplayModeRecentFavoritesStore.decode(raw)
    }

    private func saveRecentFavorites() {
        UserDefaults.standard.set(
            DisplayModeRecentFavoritesStore.encode(recentFavoritesByBucket),
            forKey: DefaultsKey.displayModeRecentFavorites
        )
    }

    func revertPendingModeNow() {
        cancelRevertTimer(revert: true)
    }

    // MARK: - Per-Monitor Rotation Shortcuts

    func shortcut(for monitorKey: String, action: DisplayRotationShortcutAction) -> GlobalShortcut? {
        guard let rule = rotationShortcuts.first(where: { $0.monitorKey == monitorKey && $0.action == action && $0.enabled }) else {
            return nil
        }
        return GlobalShortcut(storageValue: rule.shortcutStorage)
    }

    func setRotationShortcut(
        _ shortcut: GlobalShortcut?,
        monitorKey: String,
        monitorName: String,
        action: DisplayRotationShortcutAction
    ) {
        lastError = nil
        if let shortcut, shortcut.conflictsWithSystemShortcut {
            lastError = "macOS 시스템 단축키와 충돌합니다. 다른 조합을 선택해 주세요."
            return
        }
        rotationShortcuts = DisplayRotationSupport.upsertRule(
            in: rotationShortcuts,
            monitorKey: monitorKey,
            monitorName: monitorName,
            action: action,
            shortcutStorage: shortcut?.storageValue
        )
        saveRotationShortcuts()
        if AppFeature.displayMode.isAvailable {
            reregisterRotationHotKeys()
        }
    }

    private func loadRotationShortcuts() {
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.displayRotationShortcuts)
        rotationShortcuts = DisplayRotationSupport.decodeRules(raw)
    }

    private func saveRotationShortcuts() {
        UserDefaults.standard.set(
            DisplayRotationSupport.encodeRules(rotationShortcuts),
            forKey: DefaultsKey.displayRotationShortcuts
        )
    }

    private func installHotKeyHandlerIfNeeded() {
        guard hotkeyHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == DisplayModeService.hotkeySignature else {
                    return OSStatus(eventNotHandledErr)
                }
                let service = Unmanaged<DisplayModeService>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    service.handleRotationHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &handler
        )
        if status == noErr {
            hotkeyHandlerRef = handler
        }
    }

    private func reregisterRotationHotKeys() {
        unregisterAllRotationHotKeys()
        let enabledRules = rotationShortcuts.filter(\.enabled)
        guard !enabledRules.isEmpty else { return }
        installHotKeyHandlerIfNeeded()

        var nextID: UInt32 = 1
        for rule in enabledRules {
            guard let sc = GlobalShortcut(storageValue: rule.shortcutStorage) else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: Self.hotkeySignature, id: nextID)
            let status = RegisterEventHotKey(
                sc.carbonKeyCode,
                sc.carbonModifiers,
                hkID,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                registeredHotKeys[nextID] = ref
                hotKeyBindings[nextID] = rule
                nextID += 1
            }
        }
    }

    private func unregisterAllRotationHotKeys() {
        for ref in registeredHotKeys.values {
            UnregisterEventHotKey(ref)
        }
        registeredHotKeys.removeAll()
        hotKeyBindings.removeAll()
    }

    private func handleRotationHotKey(id: UInt32) {
        guard AppFeature.displayMode.isAvailable,
              let rule = hotKeyBindings[id] else { return }
        refresh()
        guard let display = displays.first(where: { $0.monitorKey == rule.monitorKey }) else {
            lastError = "\(rule.monitorName) 모니터가 연결되어 있지 않습니다."
            return
        }
        let targetAngle = rule.action.targetAngle(from: display.currentRotation)
        applyRotation(targetAngle, to: display.displayID)
    }

    // MARK: - Private Rollback & Floating HUD Helpers

    private func commitDisplayMode(_ mode: CGDisplayMode,
                                   to displayID: CGDirectDisplayID,
                                   option: CGConfigureOption) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        let setErr = CGConfigureDisplayWithDisplayMode(config, displayID, mode, nil)
        guard setErr == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, option) == .success
    }

    private func commitDisplayOrigins(_ origins: [(CGDirectDisplayID, CGPoint)],
                                      option: CGConfigureOption) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        for (id, point) in origins {
            let err = CGConfigureDisplayOrigin(config, id, Int32(point.x.rounded()), Int32(point.y.rounded()))
            guard err == .success else {
                CGCancelDisplayConfiguration(config)
                return false
            }
        }
        return CGCompleteDisplayConfiguration(config, option) == .success
    }

    private func startRevertCountdown(target: RollbackTarget,
                                      displayName: String,
                                      previousSummary: String,
                                      showFloatingHUD: Bool) {
        revertTimer?.invalidate()
        revertTimer = nil
        rollbackTarget = target
        let kind: PendingDisplayRevertKind
        switch target {
        case .mode: kind = .mode
        case .rotation: kind = .rotation
        case .origins: kind = .arrangement
        case .mirror: kind = .mirror
        }
        pendingRevert = PendingDisplayRevert(
            displayID: target.displayID,
            displayName: displayName,
            previousSummary: previousSummary,
            secondsRemaining: DisplayModeCatalog.revertTimeoutSeconds,
            kind: kind
        )
        if showFloatingHUD {
            presentFloatingRevertHUD(on: target.displayID)
        } else {
            dismissFloatingRevertHUD()
        }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, var pending = self.pendingRevert else { return }
            if pending.secondsRemaining <= 1 {
                self.cancelRevertTimer(revert: true)
            } else {
                pending.secondsRemaining -= 1
                self.pendingRevert = pending
            }
        }
        RunLoop.main.add(t, forMode: .common)
        revertTimer = t
    }

    @discardableResult
    private func cancelRevertTimer(revert: Bool) -> Bool {
        revertTimer?.invalidate()
        revertTimer = nil
        let wasRotationRollback: Bool
        if case .rotation = rollbackTarget {
            wasRotationRollback = true
        } else {
            wasRotationRollback = false
        }
        if revert, let saved = rollbackTarget {
            let ok: Bool
            switch saved {
            case let .mode(displayID, mode):
                ok = commitDisplayMode(mode, to: displayID, option: .forSession)
                if ok && VirtualDisplayService.shared.isVirtualDisplayID(displayID) {
                    VirtualDisplayService.shared.revertStagedTargetToConfirmedPreferences()
                }
            case let .rotation(displayID, _, previousAngle):
                ok = MonitorPanelBridge.setOrientation(previousAngle, for: displayID)
            case let .origins(_, savedOrigins):
                ok = commitDisplayOrigins(savedOrigins, option: .forSession)
            case let .mirror(physicalDisplayID, _):
                ok = VirtualDisplayService.shared.revertUnconfirmedHiDPIMirroring(physicalDisplayID: physicalDisplayID)
            }
            if !ok {
                lastError = "화면을 자동으로 되돌리지 못했습니다. '지금 되돌리기'를 다시 눌러 주세요."
                // Keep automatic rollback protection alive by retrying on a short countdown
                // instead of leaving the pending revert stranded with no timer.
                if var pending = pendingRevert {
                    pending.secondsRemaining = max(pending.secondsRemaining, 5)
                    pendingRevert = pending
                    let retryTimer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                        guard let self, var current = self.pendingRevert else { return }
                        if current.secondsRemaining <= 1 {
                            self.cancelRevertTimer(revert: true)
                        } else {
                            current.secondsRemaining -= 1
                            self.pendingRevert = current
                        }
                    }
                    RunLoop.main.add(retryTimer, forMode: .common)
                    revertTimer = retryTimer
                }
                refresh()
                return false
            }
        }
        // Only clear persisted crash-recovery record when this slot actually owned a rotation;
        // never erase an unrelated unplugged monitor's pending recovery record during stop() or mode changes.
        if wasRotationRollback {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.displayRotationPendingRevert)
        }
        rollbackTarget = nil
        pendingAppliedMode = nil
        pendingRevert = nil
        dismissFloatingRevertHUD()
        if revert { refresh() }
        return true
    }

    private func presentFloatingRevertHUD(on displayID: CGDirectDisplayID) {
        dismissFloatingRevertHUD()
        let content = DisplayRotationRevertHUDView()
        let hosting = NSHostingView(rootView: content)
        let size = NSSize(width: 390, height: 112)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "MacSuite"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = hosting

        // Position centered on the rotated screen so the user can always reach Revert / Keep.
        positionFloatingHUD(panel, on: displayID)
        panel.orderFrontRegardless()
        hudPanel = panel
    }

    private func positionFloatingHUD(_ panel: NSPanel, on displayID: CGDirectDisplayID) {
        let size = panel.frame.size
        let targetScreen = NSScreen.screens.first(where: { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) ?? NSScreen.main
        if let frame = targetScreen?.visibleFrame {
            let origin = NSPoint(
                x: frame.midX - size.width / 2,
                y: frame.midY - size.height / 2
            )
            panel.setFrameOrigin(origin)
        }
    }

    private func repositionFloatingRevertHUDIfNeeded() {
        guard let panel = hudPanel, let pending = pendingRevert else { return }
        positionFloatingHUD(panel, on: pending.displayID)
    }

    private func dismissFloatingRevertHUD() {
        hudPanel?.orderOut(nil)
        hudPanel = nil
    }

    static func stableMonitorKey(for displayID: CGDirectDisplayID) -> String {
        monitorKey(for: displayID)
    }

    private static func monitorKey(for displayID: CGDirectDisplayID) -> String {
        let vendor = CGDisplayVendorNumber(displayID)
        let model = CGDisplayModelNumber(displayID)
        let serial = CGDisplaySerialNumber(displayID)
        var uuidString: String?
        if let unmanaged = CGDisplayCreateUUIDFromDisplayID(displayID) {
            let cfUUID = unmanaged.takeRetainedValue()
            uuidString = CFUUIDCreateString(kCFAllocatorDefault, cfUUID) as String?
        }
        return DisplayRotationSupport.stableMonitorKey(
            vendor: vendor,
            model: model,
            serial: serial,
            uuidString: uuidString
        )
    }

    private static func descriptor(from mode: CGDisplayMode) -> DisplayModeDescriptor {
        let flags = mode.ioFlags
        let kDisplayModeNativeFlag: UInt32 = 0x0200_0000
        return DisplayModeDescriptor(
            logicalWidth: mode.width,
            logicalHeight: mode.height,
            pixelWidth: mode.pixelWidth,
            pixelHeight: mode.pixelHeight,
            refreshRateHz: mode.refreshRate,
            isNative: (flags & kDisplayModeNativeFlag) != 0,
            ioModeID: mode.ioDisplayModeID
        )
    }
}

// MARK: - Dynamic MonitorPanel.framework Runtime Bridge

private enum MonitorPanelBridge {
    private static var loaded = false

    private static func ensureLoaded() -> Bool {
        if loaded { return true }
        guard let bundle = Bundle(path: "/System/Library/PrivateFrameworks/MonitorPanel.framework") else {
            return false
        }
        loaded = bundle.load()
        return loaded
    }

    private static func currentMPDisplays() -> [NSObject] {
        guard ensureLoaded(),
              let mgrClass = NSClassFromString("MPDisplayMgr") as? NSObject.Type else {
            return []
        }
        let mgr = mgrClass.init()
        let selDisplays = NSSelectorFromString("displays")
        guard mgr.responds(to: selDisplays),
              let raw = mgr.perform(selDisplays)?.takeUnretainedValue() as? [NSObject] else {
            return []
        }
        return raw
    }

    private static func displayID(of mpDisplay: NSObject) -> CGDirectDisplayID? {
        let sel = NSSelectorFromString("displayID")
        guard mpDisplay.responds(to: sel),
              let imp = mpDisplay.method(for: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UInt32
        let fn = unsafeBitCast(imp, to: Getter.self)
        return CGDirectDisplayID(fn(mpDisplay, sel))
    }

    private static func canChangeOrientation(of mpDisplay: NSObject) -> Bool {
        let sel = NSSelectorFromString("canChangeOrientation")
        let setSel = NSSelectorFromString("setOrientation:")
        guard mpDisplay.responds(to: sel),
              mpDisplay.responds(to: setSel),
              let imp = mpDisplay.method(for: sel) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        let fn = unsafeBitCast(imp, to: Getter.self)
        return fn(mpDisplay, sel)
    }

    static func orientationCapabilities() -> [CGDirectDisplayID: Bool] {
        var result: [CGDirectDisplayID: Bool] = [:]
        for mp in currentMPDisplays() {
            if let id = displayID(of: mp) {
                result[id] = canChangeOrientation(of: mp)
            }
        }
        return result
    }

    static func setOrientation(_ angle: DisplayRotationAngle, for targetID: CGDirectDisplayID) -> Bool {
        let selSet = NSSelectorFromString("setOrientation:")
        for mp in currentMPDisplays() {
            guard displayID(of: mp) == targetID,
                  canChangeOrientation(of: mp),
                  let imp = mp.method(for: selSet) else { continue }
            typealias Setter = @convention(c) (AnyObject, Selector, Int32) -> Void
            let fn = unsafeBitCast(imp, to: Setter.self)
            fn(mp, selSet, Int32(angle.rawValue))
            // Allow WindowServer a brief settle window for asynchronous orientation commits.
            for attempt in 0..<10 {
                let verified = DisplayRotationAngle(clampingDegrees: CGDisplayRotation(targetID))
                if verified == angle {
                    return true
                }
                if attempt < 9 {
                    Thread.sleep(forTimeInterval: 0.04)
                }
            }
            return DisplayRotationAngle(clampingDegrees: CGDisplayRotation(targetID)) == angle
        }
        return false
    }
}

// MARK: - Floating Revert Confirmation HUD

private struct DisplayRotationRevertHUDView: View {
    @ObservedObject private var service = DisplayModeService.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let isKo = l10n.language == .ko
        VStack(alignment: .leading, spacing: 10) {
            if let pending = service.pendingRevert {
                let iconName: String = {
                    switch pending.kind {
                    case .rotation: return "rotate.right.fill"
                    case .mode: return "display"
                    case .arrangement: return "rectangle.on.rectangle"
                    case .mirror: return "rectangle.on.rectangle.angled"
                    }
                }()
                let messageText: String = {
                    switch pending.kind {
                    case .rotation:
                        return isKo
                            ? "\(pending.secondsRemaining)초 후 자동으로 원래 방향(\(pending.previousSummary))으로 되돌아갑니다."
                            : "Reverting to \(pending.previousSummary) automatically in \(pending.secondsRemaining)s."
                    case .mode:
                        return isKo
                            ? "\(pending.secondsRemaining)초 후 자동으로 이전 해상도(\(pending.previousSummary))로 되돌아갑니다."
                            : "Reverting to \(pending.previousSummary) automatically in \(pending.secondsRemaining)s."
                    case .arrangement:
                        return isKo
                            ? "\(pending.secondsRemaining)초 후 자동으로 \(pending.previousSummary) 배치로 되돌아갑니다."
                            : "Reverting to \(pending.previousSummary) automatically in \(pending.secondsRemaining)s."
                    case .mirror:
                        return isKo
                            ? "\(pending.secondsRemaining)초 후 자동으로 HiDPI 미러링이 해제되고 \(pending.previousSummary)로 되돌아갑니다."
                            : "Disabling HiDPI mirroring and restoring \(pending.previousSummary) automatically in \(pending.secondsRemaining)s."
                    }
                }()
                let keepLabel: String = {
                    switch pending.kind {
                    case .rotation: return isKo ? "이 방향 유지" : "Keep Rotation"
                    case .mode: return isKo ? "이 해상도 유지" : "Keep Resolution"
                    case .arrangement: return isKo ? "이 배치 유지" : "Keep Arrangement"
                    case .mirror: return isKo ? "이 미러링 유지" : "Keep Mirroring"
                    }
                }()
                HStack(spacing: 10) {
                    Image(systemName: iconName)
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pending.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        Text(messageText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack {
                    Spacer()
                    Button(isKo ? "지금 되돌리기" : "Revert Now") {
                        service.revertPendingModeNow()
                    }
                    .keyboardShortcut(.cancelAction)
                    Button(keepLabel) {
                        service.keepPendingMode()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(14)
        .frame(width: 390)
    }
}
