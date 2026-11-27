// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import Foundation

struct ManagedDisplayInfo: Identifiable, Equatable {
    let displayID: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    let currentMode: DisplayModeDescriptor?
    let allModes: [DisplayModeDescriptor]

    var id: CGDirectDisplayID { displayID }

    var hasHiDPIModes: Bool {
        allModes.contains(where: \.isHiDPI)
    }
}

struct PendingDisplayRevert: Equatable {
    let displayID: CGDirectDisplayID
    let displayName: String
    let previousSummary: String
    var secondsRemaining: Int
}

/// Native CoreGraphics display mode switcher (HiDPI, resolution, and refresh rate)
/// with automatic 15-second rollback protection so an external monitor is never stranded.
final class DisplayModeService: ObservableObject {
    static let shared = DisplayModeService()

    @Published private(set) var displays: [ManagedDisplayInfo] = []
    @Published private(set) var pendingRevert: PendingDisplayRevert?
    @Published private(set) var lastError: String?

    private var screenObserver: NSObjectProtocol?
    private var revertTimer: Timer?
    private var rollbackMode: (displayID: CGDirectDisplayID, mode: CGDisplayMode)?
    private var pendingAppliedMode: (displayID: CGDirectDisplayID, mode: CGDisplayMode)?
    private var liveModeLookup: [CGDirectDisplayID: [String: CGDisplayMode]] = [:]

    private init() {}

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
            }
        }
        refresh()
    }

    func stop() {
        // Revert any unconfirmed trial mode cleanly before stopping/quitting so a screen is never stranded.
        cancelRevertTimer(revert: true)
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
        displays = []
        liveModeLookup = [:]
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

        let options: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any] as CFDictionary
        var result: [ManagedDisplayInfo] = []
        var newLookup: [CGDirectDisplayID: [String: CGDisplayMode]] = [:]

        for idx in 0..<Int(count) {
            let id = displayIDs[idx]
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let name = screenNames[id] ?? (isBuiltIn ? "Built-in Display" : "Display \(idx + 1)")
            let currentCG = CGDisplayCopyDisplayMode(id)
            let currentDesc = currentCG.map(Self.descriptor(from:))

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
                name: name,
                isBuiltIn: isBuiltIn,
                currentMode: currentDesc,
                allModes: cleaned
            ))
        }

        // External displays first so external monitor scaling controls sit at the top.
        liveModeLookup = newLookup
        displays = result.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return !lhs.isBuiltIn && rhs.isBuiltIn }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func applyMode(_ descriptor: DisplayModeDescriptor, to displayID: CGDirectDisplayID) {
        lastError = nil
        guard let targetMode = liveModeLookup[displayID]?[descriptor.id] else {
            refresh()
            lastError = "Selected display mode is no longer available."
            return
        }

        // If another display had an unconfirmed trial mode, revert it first; abort if revert fails.
        if let existing = rollbackMode, existing.displayID != displayID {
            guard cancelRevertTimer(revert: true) else {
                lastError = "Could not revert the previous display before switching another display."
                return
            }
        }

        // Preserve the original confirmed mode if retrying during an active 15s countdown on the same display.
        let confirmedRollback: CGDisplayMode
        if let existing = rollbackMode, existing.displayID == displayID {
            confirmedRollback = existing.mode
        } else if let current = CGDisplayCopyDisplayMode(displayID) {
            confirmedRollback = current
        } else {
            lastError = "Could not capture current display mode for safe rollback; refusing change."
            return
        }

        let displayName = displays.first(where: { $0.displayID == displayID })?.name ?? "Display"

        // Apply trial mode for this session only; persist permanently ONLY when user clicks Keep.
        guard commitDisplayMode(targetMode, to: displayID, option: .forSession) else {
            lastError = "macOS rejected the display mode change."
            return
        }

        pendingAppliedMode = (displayID, targetMode)
        startRevertCountdown(
            displayID: displayID,
            displayName: displayName,
            previousMode: confirmedRollback
        )
        refresh()
    }

    func keepPendingMode() {
        if let applied = pendingAppliedMode {
            if !commitDisplayMode(applied.mode, to: applied.displayID, option: .permanently) {
                lastError = "Display mode stayed active for this session, but permanent save failed."
            }
        }
        cancelRevertTimer(revert: false)
    }

    func revertPendingModeNow() {
        cancelRevertTimer(revert: true)
    }

    // MARK: - Private helpers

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

    private func startRevertCountdown(displayID: CGDirectDisplayID,
                                      displayName: String,
                                      previousMode: CGDisplayMode) {
        revertTimer?.invalidate()
        revertTimer = nil
        rollbackMode = (displayID, previousMode)
        let prevSummary = Self.descriptor(from: previousMode).shortSummary
        pendingRevert = PendingDisplayRevert(
            displayID: displayID,
            displayName: displayName,
            previousSummary: prevSummary,
            secondsRemaining: DisplayModeCatalog.revertTimeoutSeconds
        )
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
        if revert, let saved = rollbackMode {
            let ok = commitDisplayMode(saved.mode, to: saved.displayID, option: .forSession)
            if !ok {
                // Keep rollbackMode and pendingRevert intact so the user can retry reverting.
                lastError = "Failed to automatically revert display mode — click Revert Now to retry."
                refresh()
                return false
            }
        }
        rollbackMode = nil
        pendingAppliedMode = nil
        pendingRevert = nil
        if revert { refresh() }
        return true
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
