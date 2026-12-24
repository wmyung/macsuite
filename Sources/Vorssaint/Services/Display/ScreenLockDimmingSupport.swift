// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Idle duration presets before MacSuite automatically locks the macOS screen.
enum AutoScreenLockTimeout: Int, CaseIterable, Identifiable, Sendable {
    case min1 = 60
    case min2 = 120
    case min3 = 180
    case min5 = 300
    case min10 = 600
    case min15 = 900
    case min30 = 1800
    case hour1 = 3600
    case hour2 = 7200

    static let defaultValue: AutoScreenLockTimeout = .min5

    var id: Int { rawValue }

    static func sanitized(_ raw: Int) -> AutoScreenLockTimeout {
        if let exact = AutoScreenLockTimeout(rawValue: raw) {
            return exact
        }
        guard raw > 0 else { return defaultValue }
        return allCases.min(by: { abs($0.rawValue - raw) < abs($1.rawValue - raw) }) ?? defaultValue
    }
}

/// Delay presets on the Lock Screen before MacSuite lowers screen brightness to 0%.
enum LockScreenDimDelay: Int, CaseIterable, Identifiable, Sendable {
    case immediate = 0
    case sec10 = 10
    case sec30 = 30
    case min1 = 60
    case min2 = 120
    case min3 = 180
    case min5 = 300
    case min10 = 600
    case min15 = 900
    case min30 = 1800
    case hour1 = 3600

    static let defaultValue: LockScreenDimDelay = .min1

    var id: Int { rawValue }

    static func sanitized(_ raw: Int) -> LockScreenDimDelay {
        if let exact = LockScreenDimDelay(rawValue: raw) {
            return exact
        }
        guard raw >= 0 else { return defaultValue }
        return allCases.min(by: { abs($0.rawValue - raw) < abs($1.rawValue - raw) }) ?? defaultValue
    }
}

/// How display brightness is turned back on after lock-screen dimming lowered it to 0%.
enum LockScreenDimRestoreMode: String, CaseIterable, Identifiable, Sendable {
    /// Automatically restores previous brightness when the user wakes/moves the mouse,
    /// presses a key, wakes displays, or unlocks the screen.
    case autoOnWake = "auto"
    /// Leaves brightness at 0% until the user raises it manually (brightness keys, Control Center, slider).
    case manual = "manual"

    static let defaultValue: LockScreenDimRestoreMode = .autoOnWake

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> LockScreenDimRestoreMode {
        guard let raw, let mode = LockScreenDimRestoreMode(rawValue: raw) else {
            return defaultValue
        }
        return mode
    }
}

/// Persisted crash-recovery snapshot of pre-dim brightness levels (machine-local state, never backed up).
struct ScreenLockDimmingSavedState: Codable, Equatable, Sendable {
    struct SavedDisplayLevel: Codable, Equatable, Sendable {
        let displayID: UInt32
        let fingerprint: String?
        let brightness: Double
        let viaBrightnessService: Bool

        init(displayID: UInt32, fingerprint: String?, brightness: Double, viaBrightnessService: Bool) {
            self.displayID = displayID
            self.fingerprint = fingerprint
            self.brightness = brightness
            self.viaBrightnessService = viaBrightnessService
        }
    }

    let levels: [SavedDisplayLevel]
    let restoreMode: String
    let dimmedAtEpoch: Double

    func encoded() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decoded(_ raw: String?) -> ScreenLockDimmingSavedState? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ScreenLockDimmingSavedState.self, from: data)
    }
}

/// Pure, unit-testable state-machine policy for Auto Screen Lock & Lock-Screen Brightness Zeroing.
enum ScreenLockDimmingPolicy {
    enum LockScreenDimAction: Equatable, Sendable {
        case none
        case dimToZero
        case restoreSaved(restartLockTimer: Bool)
        case keepSavedForManualRestore
    }

    static let minimumLockRequestCooldownSeconds: Double = 10.0
    static let immediateLockSettleSeconds: Double = 0.40
    static let immediateRedimAfterWakeIdleSeconds: Double = 3.0
    static let postDimActivityMinElapsedSeconds: Double = 0.80
    static let postDimActivityGraceMarginSeconds: Double = 0.35
    static let minimumRestoredBrightnessFloor: Double = 0.05

    /// Decides whether the idle timer should lock the screen now.
    static func shouldTriggerAutoLock(
        featureAvailable: Bool,
        enabled: Bool,
        idleSeconds: Double,
        thresholdSeconds: Int,
        isScreenLocked: Bool,
        isDisplayAsleep: Bool,
        isConsoleSessionActive: Bool,
        isCleaningModeActive: Bool,
        isRecordingActive: Bool,
        secondsSinceLastLockRequest: Double?,
        alreadyLockedForCurrentIdle: Bool
    ) -> Bool {
        guard featureAvailable,
              enabled,
              thresholdSeconds > 0,
              idleSeconds.isFinite,
              idleSeconds >= Double(thresholdSeconds),
              !isScreenLocked,
              !isDisplayAsleep,
              isConsoleSessionActive,
              !isCleaningModeActive,
              !isRecordingActive,
              !alreadyLockedForCurrentIdle else {
            return false
        }
        if let sinceLast = secondsSinceLastLockRequest, sinceLast < minimumLockRequestCooldownSeconds {
            return false
        }
        return true
    }

    /// Resets the single-shot auto-lock latch once fresh user input resets idle time below the threshold.
    static func shouldResetIdleLockLatch(idleSeconds: Double, thresholdSeconds: Int) -> Bool {
        guard idleSeconds.isFinite, idleSeconds >= 0, thresholdSeconds > 0 else { return false }
        return idleSeconds < min(Double(thresholdSeconds), 5.0)
    }

    /// Evaluates what lock-screen dimming should do on a tick, lock/unlock transition, or wake event.
    static func evaluateLockScreenDimming(
        featureAvailable: Bool,
        dimEnabled: Bool,
        restoreMode: LockScreenDimRestoreMode,
        delaySeconds: Int,
        isScreenLocked: Bool,
        isDisplayAsleep: Bool,
        isConsoleSessionActive: Bool,
        isCurrentlyDimmed: Bool,
        lockedOrWakeCycleStartUptime: Double?,
        dimmedAtUptime: Double?,
        nowUptime: Double,
        idleSeconds: Double,
        justWokeFromSleep: Bool,
        restartingAfterWakeRestore: Bool = false
    ) -> LockScreenDimAction {
        // Unlocked session: resolve any outstanding dimmed state according to restore mode.
        if !isScreenLocked {
            guard isCurrentlyDimmed else { return .none }
            switch restoreMode {
            case .autoOnWake:
                return .restoreSaved(restartLockTimer: false)
            case .manual:
                return .keepSavedForManualRestore
            }
        }

        // Locked session: never touch hardware belonging to another Fast User Switching user.
        guard isConsoleSessionActive else { return .none }

        // Already dimmed while locked: detect wake / HID activity for auto-restore mode.
        if isCurrentlyDimmed {
            guard restoreMode == .autoOnWake else { return .none }
            if justWokeFromSleep {
                return .restoreSaved(restartLockTimer: true)
            }
            if let dimmedAt = dimmedAtUptime {
                let elapsedSinceDim = nowUptime - dimmedAt
                if elapsedSinceDim >= postDimActivityMinElapsedSeconds,
                   idleSeconds.isFinite,
                   idleSeconds >= 0,
                   idleSeconds < (elapsedSinceDim - postDimActivityGraceMarginSeconds) {
                    return .restoreSaved(restartLockTimer: true)
                }
            }
            return .none
        }

        // Not yet dimmed while locked: check whether the lock-screen delay has elapsed.
        guard featureAvailable, dimEnabled, !isDisplayAsleep, let lockStart = lockedOrWakeCycleStartUptime else {
            return .none
        }
        let clampedDelay = max(0, delaySeconds)
        let elapsedLocked = nowUptime - lockStart
        if clampedDelay == 0 {
            let requiredIdle = restartingAfterWakeRestore
                ? immediateRedimAfterWakeIdleSeconds
                : immediateLockSettleSeconds
            guard elapsedLocked >= immediateLockSettleSeconds,
                  idleSeconds.isFinite,
                  idleSeconds >= requiredIdle else {
                return .none
            }
            return .dimToZero
        }
        guard elapsedLocked >= Double(clampedDelay),
              idleSeconds.isFinite,
              idleSeconds >= Double(clampedDelay) else {
            return .none
        }
        return .dimToZero
    }

    /// Clamps a saved brightness level to a safe visible range so corrupted/zero records never trap the user.
    static func restoredBrightnessLevel(saved: Double) -> Double {
        guard saved.isFinite else { return 0.5 }
        return min(1.0, max(minimumRestoredBrightnessFloor, saved))
    }

    /// Decides whether saved levels found on launch after a crash/relaunch should be restored automatically.
    static func launchRecoveryAction(
        savedState: ScreenLockDimmingSavedState?,
        isScreenLocked: Bool
    ) -> LockScreenDimAction {
        guard let savedState, !savedState.levels.isEmpty else { return .none }
        guard !isScreenLocked else { return .none }
        let mode = LockScreenDimRestoreMode.sanitized(savedState.restoreMode)
        switch mode {
        case .autoOnWake:
            return .restoreSaved(restartLockTimer: false)
        case .manual:
            return .keepSavedForManualRestore
        }
    }
}
