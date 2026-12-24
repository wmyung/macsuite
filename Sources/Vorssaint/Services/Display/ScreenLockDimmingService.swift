// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import Foundation
import IOKit
import os

/// Coordinates idle-based automatic screen locking and delayed lock-screen brightness zeroing
/// with configurable automatic (wake/activity/unlock) or manual brightness restoration.
final class ScreenLockDimmingService: ObservableObject {
    static let shared = ScreenLockDimmingService()

    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite",
        category: "screen-lock-dimming"
    )

    @Published private(set) var isScreenLocked: Bool = false
    @Published private(set) var isDimmedToZero: Bool = false
    @Published private(set) var hasSavedLevelsToRestore: Bool = false

    private var lockObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var screensSleepObserver: NSObjectProtocol?
    private var screensWakeObserver: NSObjectProtocol?
    private var systemWakeObserver: NSObjectProtocol?

    private var pollTimer: Timer?
    private var pollIntervalCurrent: TimeInterval = 0
    private var immediateDimWork: DispatchWorkItem?
    private var restoreRetryWork: DispatchWorkItem?

    private var isDisplayAsleep: Bool = false
    private var lockedOrWakeCycleStartUptime: Double?
    private var restartingAfterWakeRestore: Bool = false
    private var dimmedAtUptime: Double?
    private var lastAutoLockRequestedAt: Double?
    private var alreadyLockedForCurrentIdle: Bool = false
    private var savedLevels: [ScreenLockDimmingSavedState.SavedDisplayLevel] = []
    private var savedStateRestoreMode: LockScreenDimRestoreMode?

    /// Resolved lazily once from `/System/Library/PrivateFrameworks/login.framework/login`,
    /// mirroring `QuickTogglesService`'s immediate screen-lock call with ScreenSaverEngine fallback.
    private static let lockScreenFunction: (@convention(c) () -> Int32)? = {
        let path = "/System/Library/PrivateFrameworks/login.framework/login"
        guard let handle = dlopen(path, RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
    }()

    /// Cheap check used by `AppDelegate` at launch so the singleton is not even instantiated
    /// when no saved crash-recovery brightness state exists on disk.
    static var hasSavedStateToRecover: Bool {
        guard let raw = UserDefaults.standard.string(forKey: DefaultsKey.lockScreenDimSavedLevels) else {
            return false
        }
        return !raw.isEmpty
    }

    private init() {
        isScreenLocked = Self.readSystemScreenLocked()
        if let recovered = ScreenLockDimmingSavedState.decoded(
            UserDefaults.standard.string(forKey: DefaultsKey.lockScreenDimSavedLevels)
        ), !recovered.levels.isEmpty {
            let mode = LockScreenDimRestoreMode.sanitized(recovered.restoreMode)
            savedLevels = recovered.levels
            savedStateRestoreMode = mode
            hasSavedLevelsToRestore = true
            if isScreenLocked || mode == .autoOnWake {
                isDimmedToZero = true
                // Anchor dimmedAtUptime slightly in the past so a wake/HID event right after a
                // locked-state crash/relaunch restores brightness promptly without an extra settle stall.
                dimmedAtUptime = ProcessInfo.processInfo.systemUptime - ScreenLockDimmingPolicy.postDimActivityMinElapsedSeconds
            }
        }
    }

    // MARK: - Preferences

    private var isFeatureAvailable: Bool {
        AppFeature.brightness.isAvailable
    }

    private var autoLockEnabled: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.autoScreenLockEnabled)
    }

    private var autoLockThresholdSeconds: Int {
        AutoScreenLockTimeout.sanitized(
            UserDefaults.standard.integer(forKey: DefaultsKey.autoScreenLockIdleSeconds)
        ).rawValue
    }

    private var lockDimEnabled: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.lockScreenDimEnabled)
    }

    private var lockDimDelaySeconds: Int {
        LockScreenDimDelay.sanitized(
            UserDefaults.standard.integer(forKey: DefaultsKey.lockScreenDimDelaySeconds)
        ).rawValue
    }

    private var restoreMode: LockScreenDimRestoreMode {
        LockScreenDimRestoreMode.sanitized(
            UserDefaults.standard.string(forKey: DefaultsKey.lockScreenDimRestoreMode)
        )
    }

    // MARK: - Lifecycle

    func recoverOnLaunchIfNeeded() {
        let saved = ScreenLockDimmingSavedState.decoded(
            UserDefaults.standard.string(forKey: DefaultsKey.lockScreenDimSavedLevels)
        )
        let lockedNow = Self.readSystemScreenLocked()
        isScreenLocked = lockedNow
        switch ScreenLockDimmingPolicy.launchRecoveryAction(savedState: saved, isScreenLocked: lockedNow) {
        case .restoreSaved:
            if let levels = saved?.levels, !levels.isEmpty {
                savedLevels = levels
                savedStateRestoreMode = saved.map { LockScreenDimRestoreMode.sanitized($0.restoreMode) }
                hasSavedLevelsToRestore = true
                isDimmedToZero = true
                restoreSavedDisplays(restartLockTimer: false, attemptsLeft: 10)
            }
        case .keepSavedForManualRestore:
            if let saved, !saved.levels.isEmpty {
                savedLevels = saved.levels
                savedStateRestoreMode = LockScreenDimRestoreMode.sanitized(saved.restoreMode)
            }
            releaseDimKeepingSaved()
        case .none:
            // Relaunched while still locked with saved dimmed state: keep observers and wake polling
            // armed so unlocking or waking automatically restores brightness even if preferences are off.
            if let saved, !saved.levels.isEmpty, lockedNow {
                savedLevels = saved.levels
                savedStateRestoreMode = LockScreenDimRestoreMode.sanitized(saved.restoreMode)
                hasSavedLevelsToRestore = true
                isDimmedToZero = true
                if dimmedAtUptime == nil {
                    dimmedAtUptime = ProcessInfo.processInfo.systemUptime - ScreenLockDimmingPolicy.postDimActivityMinElapsedSeconds
                }
                installObserversIfNeeded()
                updatePollSchedule()
            }
        case .dimToZero:
            break
        }
    }

    func restoreBeforeTerminationIfNeeded() {
        immediateDimWork?.cancel()
        immediateDimWork = nil
        restoreRetryWork?.cancel()
        restoreRetryWork = nil
        stopPollTimer()
        removeObservers()
        guard isDimmedToZero || !savedLevels.isEmpty else { return }
        let effectiveMode = savedStateRestoreMode ?? restoreMode
        // Only auto-restore on quit when the dimmed state was captured in auto mode; in manual mode
        // keep the persisted snapshot so "Restore Brightness Now" remains available after relaunch.
        if effectiveMode == .autoOnWake {
            var remaining: [ScreenLockDimmingSavedState.SavedDisplayLevel] = []
            for item in savedLevels {
                if !restoreSingleDisplaySync(item) {
                    remaining.append(item)
                }
            }
            if remaining.isEmpty {
                clearSavedDimState()
            } else {
                savedLevels = remaining
                isDimmedToZero = false
                hasSavedLevelsToRestore = true
                dimmedAtUptime = nil
                persistSavedState(levels: remaining, mode: effectiveMode)
            }
        }
    }

    func syncWithPreferences() {
        let active = isFeatureAvailable && (autoLockEnabled || lockDimEnabled)

        if !active {
            immediateDimWork?.cancel()
            immediateDimWork = nil
            if isDimmedToZero {
                if !isScreenLocked {
                    let effectiveMode = savedStateRestoreMode ?? restoreMode
                    if effectiveMode == .autoOnWake {
                        restoreSavedDisplays(restartLockTimer: false, attemptsLeft: 10)
                    } else {
                        releaseDimKeepingSaved()
                    }
                } else {
                    // Still locked with owed restoration: keep observers & wake polling active until unlock/wake.
                    installObserversIfNeeded()
                    updatePollSchedule()
                    return
                }
            }
            stopPollTimer()
            if !isDimmedToZero {
                removeObservers()
            }
            return
        }

        // If user turned off lock-screen dimming specifically while currently dimmed and unlocked,
        // auto-restore in auto mode or release dim tracking while keeping the manual restore snapshot.
        if !lockDimEnabled, isDimmedToZero, !isScreenLocked {
            immediateDimWork?.cancel()
            immediateDimWork = nil
            let effectiveMode = savedStateRestoreMode ?? restoreMode
            if effectiveMode == .autoOnWake {
                restoreSavedDisplays(restartLockTimer: false, attemptsLeft: 10)
            } else {
                releaseDimKeepingSaved()
            }
        }

        installObserversIfNeeded()
        isScreenLocked = Self.readSystemScreenLocked()
        if isScreenLocked && lockedOrWakeCycleStartUptime == nil {
            lockedOrWakeCycleStartUptime = ProcessInfo.processInfo.systemUptime
        }
        updatePollSchedule()
    }

    /// 1-click manual recovery action from Settings so users can always bring saved brightness back.
    func restoreBrightnessNow() {
        guard !savedLevels.isEmpty else { return }
        restoreSavedDisplays(restartLockTimer: isScreenLocked)
    }

    // MARK: - Observers

    private func installObserversIfNeeded() {
        guard lockObserver == nil else { return }
        let dist = DistributedNotificationCenter.default()
        lockObserver = dist.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenLocked()
        }
        unlockObserver = dist.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenUnlocked()
        }

        let ws = NSWorkspace.shared.notificationCenter
        screensSleepObserver = ws.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.isDisplayAsleep = true
            self.immediateDimWork?.cancel()
            self.immediateDimWork = nil
        }
        screensWakeObserver = ws.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDisplayOrSystemWake()
        }
        systemWakeObserver = ws.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDisplayOrSystemWake()
        }
    }

    private func removeObservers() {
        let dist = DistributedNotificationCenter.default()
        if let lockObserver { dist.removeObserver(lockObserver) }
        if let unlockObserver { dist.removeObserver(unlockObserver) }
        lockObserver = nil
        unlockObserver = nil

        let ws = NSWorkspace.shared.notificationCenter
        if let screensSleepObserver { ws.removeObserver(screensSleepObserver) }
        if let screensWakeObserver { ws.removeObserver(screensWakeObserver) }
        if let systemWakeObserver { ws.removeObserver(systemWakeObserver) }
        screensSleepObserver = nil
        screensWakeObserver = nil
        systemWakeObserver = nil
    }

    // MARK: - Event Handlers

    private func handleScreenLocked() {
        let now = ProcessInfo.processInfo.systemUptime
        isScreenLocked = true
        lockedOrWakeCycleStartUptime = now
        restartingAfterWakeRestore = false
        immediateDimWork?.cancel()
        immediateDimWork = nil

        if isFeatureAvailable && lockDimEnabled && lockDimDelaySeconds == 0 && !isDimmedToZero {
            let work = DispatchWorkItem { [weak self] in
                self?.evaluateLockState(justWokeFromSleep: false)
            }
            immediateDimWork = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + ScreenLockDimmingPolicy.immediateLockSettleSeconds + 0.05,
                execute: work
            )
        }
        updatePollSchedule()
    }

    private func handleScreenUnlocked() {
        let now = ProcessInfo.processInfo.systemUptime
        isScreenLocked = false
        isDisplayAsleep = false
        lockedOrWakeCycleStartUptime = nil
        restartingAfterWakeRestore = false
        alreadyLockedForCurrentIdle = false
        lastAutoLockRequestedAt = now
        immediateDimWork?.cancel()
        immediateDimWork = nil

        evaluateLockState(justWokeFromSleep: false)
        updatePollSchedule()
    }

    private func handleDisplayOrSystemWake() {
        isDisplayAsleep = false
        isScreenLocked = Self.readSystemScreenLocked()
        evaluateLockState(justWokeFromSleep: true)
        updatePollSchedule()
    }

    // MARK: - Polling & Evaluation

    private func desiredPollInterval() -> TimeInterval? {
        if isScreenLocked {
            if isDimmedToZero {
                let effectiveMode = savedStateRestoreMode ?? restoreMode
                // Fast responsive HID wake detection while locked, dimmed, and in auto-restore mode
                // (even if feature toggle was turned off while still dimmed on Lock Screen).
                return effectiveMode == .autoOnWake ? 0.35 : nil
            }
            return (isFeatureAvailable && lockDimEnabled) ? 1.0 : nil
        }
        return (isFeatureAvailable && autoLockEnabled) ? 2.0 : nil
    }

    private func updatePollSchedule() {
        guard let interval = desiredPollInterval() else {
            stopPollTimer()
            return
        }
        if pollTimer != nil && abs(pollIntervalCurrent - interval) < 0.01 {
            return
        }
        stopPollTimer()
        pollIntervalCurrent = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.handlePollTick()
        }
        timer.tolerance = min(0.5, interval * 0.25)
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
        pollIntervalCurrent = 0
    }

    private func handlePollTick() {
        // Keep lock state in sync even if a distributed notification was missed.
        let lockedNow = Self.readSystemScreenLocked()
        if lockedNow != isScreenLocked {
            if lockedNow {
                handleScreenLocked()
                return
            } else {
                handleScreenUnlocked()
                return
            }
        }

        if isScreenLocked {
            evaluateLockState(justWokeFromSleep: false)
        } else {
            evaluateAutoLock()
        }
    }

    private func evaluateAutoLock() {
        let idle = Self.currentHIDIdleSeconds()
        let threshold = autoLockThresholdSeconds
        if ScreenLockDimmingPolicy.shouldResetIdleLockLatch(idleSeconds: idle, thresholdSeconds: threshold) {
            alreadyLockedForCurrentIdle = false
        }
        let now = ProcessInfo.processInfo.systemUptime
        let sinceLast = lastAutoLockRequestedAt.map { now - $0 }
        let shouldLock = ScreenLockDimmingPolicy.shouldTriggerAutoLock(
            featureAvailable: isFeatureAvailable,
            enabled: autoLockEnabled,
            idleSeconds: idle,
            thresholdSeconds: threshold,
            isScreenLocked: isScreenLocked,
            isDisplayAsleep: isDisplayAsleep,
            isConsoleSessionActive: SessionActivity.shared.isActive,
            isCleaningModeActive: CleaningModeManager.shared.isActive,
            isRecordingActive: ScreenRecorderService.shared.isRecording,
            secondsSinceLastLockRequest: sinceLast,
            alreadyLockedForCurrentIdle: alreadyLockedForCurrentIdle
        )
        guard shouldLock else { return }
        alreadyLockedForCurrentIdle = true
        lastAutoLockRequestedAt = now
        Self.log.log("idle \(Int(idle))s reached auto-lock threshold \(threshold)s; locking screen")
        lockScreenNow()
    }

    private func evaluateLockState(justWokeFromSleep: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let idle = Self.currentHIDIdleSeconds()
        let effectiveRestoreMode = isDimmedToZero ? (savedStateRestoreMode ?? restoreMode) : restoreMode
        let action = ScreenLockDimmingPolicy.evaluateLockScreenDimming(
            featureAvailable: isFeatureAvailable,
            dimEnabled: lockDimEnabled,
            restoreMode: effectiveRestoreMode,
            delaySeconds: lockDimDelaySeconds,
            isScreenLocked: isScreenLocked,
            isDisplayAsleep: isDisplayAsleep,
            isConsoleSessionActive: SessionActivity.shared.isActive,
            isCurrentlyDimmed: isDimmedToZero,
            lockedOrWakeCycleStartUptime: lockedOrWakeCycleStartUptime,
            dimmedAtUptime: dimmedAtUptime,
            nowUptime: now,
            idleSeconds: idle,
            justWokeFromSleep: justWokeFromSleep,
            restartingAfterWakeRestore: restartingAfterWakeRestore
        )
        switch action {
        case .none:
            break
        case .dimToZero:
            dimAllDisplaysToZero()
        case .restoreSaved(let restartLockTimer):
            restoreSavedDisplays(restartLockTimer: restartLockTimer, attemptsLeft: 10)
        case .keepSavedForManualRestore:
            releaseDimKeepingSaved()
        }
    }

    // MARK: - Lock Screen & Display Brightness Control

    private func lockScreenNow() {
        if let lock = Self.lockScreenFunction {
            _ = lock()
        } else {
            let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func dimAllDisplaysToZero() {
        restoreRetryWork?.cancel()
        restoreRetryWork = nil

        let brightnessServiceActive = AppFeature.brightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.brightnessControlEnabled)
        let onlineIDs = Self.onlineDisplayIDs()
        let onlineSet = Set(onlineIDs)
        var captured: [ScreenLockDimmingSavedState.SavedDisplayLevel] = []
        var seenIDs = Set<UInt32>()

        // 1. Direct DisplayServices displays (built-in panel + Apple external displays).
        // Works even when BrightnessService ("Control displays") is switched off.
        for id in onlineIDs {
            var current: Float = 0
            guard let getBrightness = BrightnessBridge.getBrightness,
                  getBrightness(id, &current) == 0,
                  current.isFinite,
                  current > 0.001 else {
                continue
            }
            seenIDs.insert(id)
            captured.append(.init(
                displayID: id,
                fingerprint: Self.displayFingerprint(id),
                brightness: Double(current),
                viaBrightnessService: false
            ))
        }

        // 2. Additional external DDC / software-dimmed displays managed by BrightnessService.
        if brightnessServiceActive {
            for display in BrightnessService.shared.displays where display.isActive && display.method != nil {
                guard !seenIDs.contains(display.id), display.brightness > 0.001 else { continue }
                seenIDs.insert(display.id)
                captured.append(.init(
                    displayID: display.id,
                    fingerprint: Self.displayFingerprint(display.id),
                    brightness: display.brightness,
                    viaBrightnessService: true
                ))
            }
        }

        // 3. Preserve any still-dimmed display from an earlier unrecovered snapshot so repeated
        // dim cycles never overwrite and discard its original non-zero brightness.
        for prior in savedLevels where !seenIDs.contains(prior.displayID) && onlineSet.contains(prior.displayID) {
            if let expectedFP = prior.fingerprint,
               let liveFP = Self.displayFingerprint(prior.displayID),
               liveFP != expectedFP {
                continue
            }
            seenIDs.insert(prior.displayID)
            captured.append(prior)
        }

        guard !captured.isEmpty else {
            Self.log.log("lock-screen dim skipped: no non-zero controllable displays found")
            return
        }

        // Persist saved levels BEFORE lowering brightness to 0 for crash recovery.
        persistSavedState(levels: captured, mode: restoreMode)
        savedLevels = captured
        savedStateRestoreMode = restoreMode
        isDimmedToZero = true
        hasSavedLevelsToRestore = true
        restartingAfterWakeRestore = false
        dimmedAtUptime = ProcessInfo.processInfo.systemUptime

        for item in captured {
            if !item.viaBrightnessService {
                _ = BrightnessBridge.setBrightness?(item.displayID, 0.0)
            }
            if brightnessServiceActive {
                BrightnessService.shared.setBrightness(
                    0.0,
                    for: item.displayID,
                    showOSD: false,
                    smooth: false,
                    announces: false
                )
            }
        }

        Self.log.log("lock-screen dimmed \(captured.count) display(s) to 0% (restoreMode=\(self.restoreMode.rawValue, privacy: .public))")
        updatePollSchedule()
    }

    private func restoreSavedDisplays(restartLockTimer: Bool, attemptsLeft: Int = 10) {
        restoreRetryWork?.cancel()
        restoreRetryWork = nil

        let levelsToRestore = savedLevels
        guard !levelsToRestore.isEmpty else {
            clearSavedDimState()
            if restartLockTimer && isScreenLocked {
                lockedOrWakeCycleStartUptime = ProcessInfo.processInfo.systemUptime
                restartingAfterWakeRestore = true
            }
            updatePollSchedule()
            return
        }

        var remaining: [ScreenLockDimmingSavedState.SavedDisplayLevel] = []
        for item in levelsToRestore {
            if !restoreSingleDisplaySync(item) {
                remaining.append(item)
            }
        }

        if remaining.isEmpty {
            clearSavedDimState()
            if restartLockTimer && isScreenLocked {
                lockedOrWakeCycleStartUptime = ProcessInfo.processInfo.systemUptime
                restartingAfterWakeRestore = true
            }
            updatePollSchedule()
            return
        }

        if attemptsLeft <= 1 {
            // Keep unrecovered entries persisted for future wake/manual restore instead of silently losing them,
            // while clearing `isDimmedToZero` so we don't spin fast-poll forever.
            savedLevels = remaining
            isDimmedToZero = false
            hasSavedLevelsToRestore = true
            dimmedAtUptime = nil
            persistSavedState(levels: remaining, mode: savedStateRestoreMode ?? restoreMode)
            if restartLockTimer && isScreenLocked {
                lockedOrWakeCycleStartUptime = ProcessInfo.processInfo.systemUptime
                restartingAfterWakeRestore = true
            }
            Self.log.log("restore retries exhausted with \(remaining.count) display(s) still pending; keeping saved record for manual/next-wake retry")
            updatePollSchedule()
            return
        }

        // Display or BrightnessService DDC route may still be initializing; retry without dropping saved state.
        savedLevels = remaining
        let work = DispatchWorkItem { [weak self] in
            self?.restoreSavedDisplays(restartLockTimer: restartLockTimer, attemptsLeft: attemptsLeft - 1)
        }
        restoreRetryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.50, execute: work)
    }

    @discardableResult
    private func restoreSingleDisplaySync(_ item: ScreenLockDimmingSavedState.SavedDisplayLevel) -> Bool {
        let online = Set(Self.onlineDisplayIDs())
        guard online.contains(item.displayID) else {
            // Disconnected monitor no longer needs restoration.
            return true
        }
        if let expectedFP = item.fingerprint,
           let liveFP = Self.displayFingerprint(item.displayID),
           liveFP != expectedFP {
            // Different physical monitor reused this display ID; do not overwrite its brightness.
            return true
        }
        // Respect KeepAwake closed-lid dimming if the lid is currently shut with its own owed restore.
        if CGDisplayIsBuiltin(item.displayID) != 0,
           BrightnessService.lidClosed() == true,
           UserDefaults.standard.object(forKey: DefaultsKey.dimmedDisplaySavedBrightness) != nil {
            return true
        }

        let target = ScreenLockDimmingPolicy.restoredBrightnessLevel(saved: item.brightness)
        let brightnessServiceActive = AppFeature.brightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.brightnessControlEnabled)

        if item.viaBrightnessService {
            guard brightnessServiceActive else {
                // BrightnessService is disabled; try direct DisplayServices fallback if supported.
                // Return the actual write status so a failed DDC/software display is NOT falsely
                // marked restored and deleted from saved recovery state.
                return (BrightnessBridge.setBrightness?(item.displayID, Float(target)) == 0)
            }
            // Wait until BrightnessService has actually discovered an active brightness route for this display
            // so `setBrightness` is never silently dropped before `rebuild()` finishes at launch/wake.
            let routeReady = BrightnessService.shared.displays.contains {
                $0.id == item.displayID && $0.isActive && $0.method != nil
            }
            guard routeReady else {
                return false
            }
            BrightnessService.shared.setBrightness(
                target,
                for: item.displayID,
                showOSD: false,
                smooth: false,
                announces: false
            )
            return true
        }

        let wrote = (BrightnessBridge.setBrightness?(item.displayID, Float(target)) == 0)
        if wrote && brightnessServiceActive {
            BrightnessService.shared.setBrightness(
                target,
                for: item.displayID,
                showOSD: false,
                smooth: false,
                announces: false
            )
        }
        return wrote
    }

    private func persistSavedState(
        levels: [ScreenLockDimmingSavedState.SavedDisplayLevel],
        mode: LockScreenDimRestoreMode
    ) {
        let state = ScreenLockDimmingSavedState(
            levels: levels,
            restoreMode: mode.rawValue,
            dimmedAtEpoch: Date().timeIntervalSince1970
        )
        if let encoded = state.encoded() {
            UserDefaults.standard.set(encoded, forKey: DefaultsKey.lockScreenDimSavedLevels)
        }
    }

    private func releaseDimKeepingSaved() {
        restoreRetryWork?.cancel()
        restoreRetryWork = nil
        isDimmedToZero = false
        dimmedAtUptime = nil
        hasSavedLevelsToRestore = !savedLevels.isEmpty
    }

    private func clearSavedDimState() {
        restoreRetryWork?.cancel()
        restoreRetryWork = nil
        savedLevels = []
        savedStateRestoreMode = nil
        isDimmedToZero = false
        hasSavedLevelsToRestore = false
        dimmedAtUptime = nil
        UserDefaults.standard.removeObject(forKey: DefaultsKey.lockScreenDimSavedLevels)
    }

    // MARK: - System Queries

    private static func onlineDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func displayFingerprint(_ id: CGDirectDisplayID) -> String? {
        let vendor = CGDisplayVendorNumber(id)
        let model = CGDisplayModelNumber(id)
        let serial = CGDisplaySerialNumber(id)
        guard vendor != 0 || model != 0 || serial != 0 else { return nil }
        return "\(vendor):\(model):\(serial)"
    }

    private static func readSystemScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// Reads kernel-level HID idle time from `IOHIDSystem` (works accurately even on the macOS
    /// Lock Screen), falling back to `CGEventSource.secondsSinceLastEventType`.
    private static func currentHIDIdleSeconds() -> Double {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            if let prop = IORegistryEntryCreateCFProperty(
                service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? NSNumber {
                let seconds = prop.doubleValue / 1_000_000_000.0
                if seconds.isFinite && seconds >= 0 {
                    return seconds
                }
            }
        }
        return CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: CGEventType(rawValue: ~0)!
        )
    }
}
