// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Unit tests for Auto Screen Lock & Lock-Screen Brightness Zeroing (`ScreenLockDimmingSupport`).
enum ScreenLockDimmingTests {
    static func run(_ suite: TestSuite) {
        // 1. Timeout, delay, and restore mode sanitization
        suite.expect(AutoScreenLockTimeout.sanitized(300) == .min5, "exact auto-lock timeout resolves cleanly")
        suite.expect(AutoScreenLockTimeout.sanitized(0) == .defaultValue, "non-positive auto-lock timeout falls back to default")
        suite.expect(AutoScreenLockTimeout.sanitized(-10) == .defaultValue, "negative auto-lock timeout falls back to default")
        suite.expect(AutoScreenLockTimeout.sanitized(290) == .min5, "non-preset auto-lock timeout snaps to nearest preset")

        suite.expect(LockScreenDimDelay.sanitized(0) == .immediate, "0s delay maps to immediate")
        suite.expect(LockScreenDimDelay.sanitized(60) == .min1, "60s delay maps to 1 min")
        suite.expect(LockScreenDimDelay.sanitized(-5) == .defaultValue, "negative delay falls back to default")
        suite.expect(LockScreenDimDelay.sanitized(28) == .sec30, "non-preset delay snaps to nearest preset")

        suite.expect(LockScreenDimRestoreMode.sanitized("auto") == .autoOnWake, "auto restore mode parses cleanly")
        suite.expect(LockScreenDimRestoreMode.sanitized("manual") == .manual, "manual restore mode parses cleanly")
        suite.expect(LockScreenDimRestoreMode.sanitized("unknown") == .autoOnWake, "invalid restore mode falls back to auto")
        suite.expect(LockScreenDimRestoreMode.sanitized(nil) == .autoOnWake, "nil restore mode falls back to auto")

        // 2. Auto-lock trigger policy and guards
        suite.expect(
            ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 300,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: false,
                isRecordingActive: false,
                secondsSinceLastLockRequest: nil,
                alreadyLockedForCurrentIdle: false
            ),
            "triggers auto-lock when idle reaches threshold in active unlocked session"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 299.5,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: false,
                isRecordingActive: false,
                secondsSinceLastLockRequest: nil,
                alreadyLockedForCurrentIdle: false
            ),
            "does not auto-lock before threshold"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 600,
                thresholdSeconds: 300,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: false,
                isRecordingActive: false,
                secondsSinceLastLockRequest: nil,
                alreadyLockedForCurrentIdle: false
            ),
            "skips auto-lock when screen is already locked"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 600,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: false,
                isRecordingActive: true,
                secondsSinceLastLockRequest: nil,
                alreadyLockedForCurrentIdle: false
            ),
            "skips auto-lock while screen recording is active"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 600,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: true,
                isRecordingActive: false,
                secondsSinceLastLockRequest: nil,
                alreadyLockedForCurrentIdle: false
            ),
            "skips auto-lock while Cleaning Mode is active"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 600,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: false,
                isCleaningModeActive: false,
                isRecordingActive: false,
                secondsSinceLastLockRequest: nil,
                alreadyLockedForCurrentIdle: false
            ),
            "skips auto-lock when Fast User Switching session is inactive"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 600,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: false,
                isRecordingActive: false,
                secondsSinceLastLockRequest: 4.0,
                alreadyLockedForCurrentIdle: false
            ),
            "enforces cooldown after recent lock request"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldTriggerAutoLock(
                featureAvailable: true,
                enabled: true,
                idleSeconds: 600,
                thresholdSeconds: 300,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCleaningModeActive: false,
                isRecordingActive: false,
                secondsSinceLastLockRequest: 20.0,
                alreadyLockedForCurrentIdle: true
            ),
            "single-shot latch prevents repeating lock in same idle episode"
        )
        suite.expect(
            ScreenLockDimmingPolicy.shouldResetIdleLockLatch(idleSeconds: 1.0, thresholdSeconds: 300),
            "fresh input resets auto-lock latch"
        )
        suite.expect(
            !ScreenLockDimmingPolicy.shouldResetIdleLockLatch(idleSeconds: 15.0, thresholdSeconds: 300),
            "continued idleness does not reset auto-lock latch"
        )

        // 3. Lock-screen dimming delay: waits full lock duration AND requires lock-screen idleness
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1059,
                idleSeconds: 359,
                justWokeFromSleep: false
            ) == .none,
            "waits full configured lock delay even when total HID idle is already large from auto-lock"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1060,
                idleSeconds: 360,
                justWokeFromSleep: false
            ) == .dimToZero,
            "dims to 0% once lock duration and idle threshold both elapse"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1065,
                idleSeconds: 5,
                justWokeFromSleep: false
            ) == .none,
            "does not dim while user is actively typing password on Lock Screen"
        )
        // Immediate delay (0s) waits brief 0.4s lock-animation settle before dimming
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 0,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1000.2,
                idleSeconds: 0.2,
                justWokeFromSleep: false
            ) == .none,
            "immediate delay respects brief lock-screen animation settle"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 0,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1000.45,
                idleSeconds: 0.45,
                justWokeFromSleep: false
            ) == .dimToZero,
            "immediate delay dims right after settle when idle"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 0,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1002.0,
                idleSeconds: 0.1,
                justWokeFromSleep: false
            ) == .none,
            "immediate delay does not dim while user is actively typing on Lock Screen"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 0,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1001.5,
                idleSeconds: 1.5,
                justWokeFromSleep: false,
                restartingAfterWakeRestore: true
            ) == .none,
            "immediate delay grants 3s password-typing grace after wake restore on Lock Screen"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 0,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: false,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: nil,
                nowUptime: 1003.2,
                idleSeconds: 3.1,
                justWokeFromSleep: false,
                restartingAfterWakeRestore: true
            ) == .dimToZero,
            "immediate delay re-dims after 3s wake grace when user walks away without unlocking"
        )

        // 4. Auto-restore on wake/HID activity vs Manual restore
        // No user activity since dimming (idle grows monotonically with elapsed time) -> stays dimmed
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: 1060,
                nowUptime: 1065,
                idleSeconds: 365,
                justWokeFromSleep: false
            ) == .none,
            "auto mode stays dimmed while no new HID activity occurred"
        )
        // Trailing key-up 0.15s after immediate dim must not cause false restore
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 0,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: 1000.5,
                nowUptime: 1001.5,
                idleSeconds: 0.85,
                justWokeFromSleep: false
            ) == .none,
            "trailing key-up within 0.35s post-dim grace does not falsely wake brightness"
        )
        // Real mouse bump / keypress after dimming -> immediately restores AND restarts lock timer
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: 1060,
                nowUptime: 1065,
                idleSeconds: 0.2,
                justWokeFromSleep: false
            ) == .restoreSaved(restartLockTimer: true),
            "auto mode restores saved brightness on Lock Screen HID activity and restarts lock timer"
        )
        // Display/system wake while locked -> restores in auto mode, stays dimmed in manual mode
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: 1060,
                nowUptime: 1070,
                idleSeconds: 10,
                justWokeFromSleep: true
            ) == .restoreSaved(restartLockTimer: true),
            "auto mode restores saved brightness on display/system wake"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .manual,
                delaySeconds: 60,
                isScreenLocked: true,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: 1000,
                dimmedAtUptime: 1060,
                nowUptime: 1070,
                idleSeconds: 0.1,
                justWokeFromSleep: true
            ) == .none,
            "manual mode never auto-restores on wake or HID activity while locked"
        )

        // 5. Screen unlock behavior in Auto vs Manual modes
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .autoOnWake,
                delaySeconds: 60,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: nil,
                dimmedAtUptime: 1060,
                nowUptime: 1080,
                idleSeconds: 0.1,
                justWokeFromSleep: false
            ) == .restoreSaved(restartLockTimer: false),
            "auto mode restores brightness on screen unlock"
        )
        suite.expect(
            ScreenLockDimmingPolicy.evaluateLockScreenDimming(
                featureAvailable: true,
                dimEnabled: true,
                restoreMode: .manual,
                delaySeconds: 60,
                isScreenLocked: false,
                isDisplayAsleep: false,
                isConsoleSessionActive: true,
                isCurrentlyDimmed: true,
                lockedOrWakeCycleStartUptime: nil,
                dimmedAtUptime: 1060,
                nowUptime: 1080,
                idleSeconds: 0.1,
                justWokeFromSleep: false
            ) == .keepSavedForManualRestore,
            "manual mode exits lock-dim tracking on unlock while preserving saved levels for 1-click Settings restore"
        )

        // 6. Crash recovery persistence & SettingsBackup exclusion
        let savedAuto = ScreenLockDimmingSavedState(
            levels: [.init(displayID: 1, fingerprint: "1552:41010:0", brightness: 0.72, viaBrightnessService: false)],
            restoreMode: LockScreenDimRestoreMode.autoOnWake.rawValue,
            dimmedAtEpoch: 1_798_095_000
        )
        let encoded = savedAuto.encoded()
        suite.expect(ScreenLockDimmingSavedState.decoded(encoded) == savedAuto,
                     "saved brightness state round-trips through JSON")
        suite.expect(
            ScreenLockDimmingPolicy.launchRecoveryAction(savedState: savedAuto, isScreenLocked: false)
                == .restoreSaved(restartLockTimer: false),
            "auto-mode saved brightness recovers on unlocked launch after crash"
        )
        suite.expect(
            ScreenLockDimmingPolicy.launchRecoveryAction(savedState: savedAuto, isScreenLocked: true) == .none,
            "launch recovery does not brighten a currently locked screen"
        )
        let savedManual = ScreenLockDimmingSavedState(
            levels: savedAuto.levels,
            restoreMode: LockScreenDimRestoreMode.manual.rawValue,
            dimmedAtEpoch: 1_798_095_000
        )
        suite.expect(
            ScreenLockDimmingPolicy.launchRecoveryAction(savedState: savedManual, isScreenLocked: false)
                == .keepSavedForManualRestore,
            "manual-mode saved state stays preserved on unlocked launch without auto-raising brightness"
        )
        suite.expect(ScreenLockDimmingPolicy.restoredBrightnessLevel(saved: 0.0) == 0.05,
                     "zero saved brightness is lifted to safe minimum visible floor")
        suite.expect(ScreenLockDimmingPolicy.restoredBrightnessLevel(saved: 0.75) == 0.75,
                     "normal saved brightness is restored verbatim")
        suite.expect(ScreenLockDimmingPolicy.restoredBrightnessLevel(saved: .nan) == 0.5,
                     "non-finite saved brightness falls back to safe mid-level")

        // 7. SettingsBackup classification: portable preferences exported, machine-local crash state excluded
        let exported = SettingsBackupSupport.exportKeys()
        suite.expect(exported.contains(DefaultsKey.autoScreenLockEnabled)
                     && exported.contains(DefaultsKey.autoScreenLockIdleSeconds)
                     && exported.contains(DefaultsKey.lockScreenDimEnabled)
                     && exported.contains(DefaultsKey.lockScreenDimDelaySeconds)
                     && exported.contains(DefaultsKey.lockScreenDimRestoreMode),
                     "auto screen lock and lock-screen dimming preferences travel in portable backups")
        suite.expect(SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.lockScreenDimSavedLevels)
                     && !exported.contains(DefaultsKey.lockScreenDimSavedLevels),
                     "crash-recovery brightness snapshot is excluded from portable backups")

        // 8. Localization hygiene across all supported languages
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.screenLockDimming(lang)
            let fields = [
                s.cardTitle, s.autoLockToggle, s.autoLockCaption, s.autoLockTimeoutLabel,
                s.lockDimToggle, s.lockDimCaption, s.lockDimDelayLabel,
                s.restoreModeLabel, s.restoreModeAuto, s.restoreModeManual,
                s.restoreModeAutoCaption, s.restoreModeManualCaption,
                s.restoreNowButton, s.delayImmediate, s.statusDimmed,
            ]
            for text in fields {
                suite.expect(!text.isEmpty, "ScreenLockDimmingStrings(\(lang.rawValue)) field is non-empty")
                suite.expect(!text.contains("\u{2014}"), "ScreenLockDimmingStrings(\(lang.rawValue)) avoids em-dash")
                suite.expect(!text.contains("'"), "ScreenLockDimmingStrings(\(lang.rawValue)) uses curly apostrophes")
            }
            for t in AutoScreenLockTimeout.allCases {
                suite.expect(!s.autoLockTimeoutTitle(t, language: lang).isEmpty, "auto-lock timeout label non-empty")
            }
            for d in LockScreenDimDelay.allCases {
                suite.expect(!s.lockDimDelayTitle(d, language: lang).isEmpty, "lock-dim delay label non-empty")
            }
        }
    }
}
