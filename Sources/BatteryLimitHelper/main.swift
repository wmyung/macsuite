// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import os

private let log = Logger(subsystem: BatteryLimitIdentifiers.helperID, category: "BatteryLimit")

private final class BatteryLimitOwnership {
    private var lockFile: Int32 = -1

    var isHeld: Bool { lockFile >= 0 }

    func acquire() -> Bool {
        if lockFile >= 0 { return true }
        let fd = Darwin.open(BatteryLimitIdentifiers.lockPath,
                             O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW,
                             mode_t(0o600))
        guard fd >= 0 else { return false }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              (info.st_mode & mode_t(0o077)) == 0,
              info.st_nlink == 1,
              flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(fd)
            return false
        }
        lockFile = fd
        return true
    }

    func release() {
        guard lockFile >= 0 else { return }
        _ = flock(lockFile, LOCK_UN)
        Darwin.close(lockFile)
        lockFile = -1
    }

    deinit { release() }
}

private enum BatteryLimitConfigStore {
    private static let parentDir = "/Library/Application Support"
    private static let tempFileName = BatteryLimitIdentifiers.configFileName + ".tmp"

    /// Opens and validates the root-owned config directory without following symlinks.
    private static func openVerifiedDirectoryFD(createIfMissing: Bool) -> Int32? {
        var parentInfo = stat()
        guard lstat(parentDir, &parentInfo) == 0,
              parentInfo.st_uid == 0,
              (parentInfo.st_mode & S_IFMT) == S_IFDIR,
              (parentInfo.st_mode & mode_t(0o022)) == 0 else {
            log.error("Refusing config directory operation: /Library/Application Support failed root/permission check.")
            return nil
        }

        let dir = BatteryLimitIdentifiers.configDirectory
        if createIfMissing {
            var existing = stat()
            if lstat(dir, &existing) != 0 {
                guard mkdir(dir, mode_t(0o755)) == 0 || errno == EEXIST else {
                    log.error("Failed to create config directory (errno=\(errno)).")
                    return nil
                }
            }
        }

        let dirFD = Darwin.open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else { return nil }
        var dirInfo = stat()
        guard fstat(dirFD, &dirInfo) == 0,
              dirInfo.st_uid == 0,
              (dirInfo.st_mode & S_IFMT) == S_IFDIR,
              (dirInfo.st_mode & mode_t(0o022)) == 0 else {
            Darwin.close(dirFD)
            log.error("Refusing config directory: ownership or permissions unsafe.")
            return nil
        }
        return dirFD
    }

    static func load() -> BatteryLimitConfiguration {
        guard let dirFD = openVerifiedDirectoryFD(createIfMissing: false) else { return .default }
        defer { Darwin.close(dirFD) }

        let fd = openat(dirFD, BatteryLimitIdentifiers.configFileName, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return .default }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              (info.st_mode & mode_t(0o077)) == 0,
              info.st_size > 0, info.st_size <= Int64(BatteryLimitIPC.maxPayloadBytes) else {
            return .default
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.readToEnd(),
              let config = BatteryLimitIPC.decodeConfiguration(data) else {
            return .default
        }
        return config
    }

    @discardableResult
    static func save(_ config: BatteryLimitConfiguration) -> Bool {
        guard let data = BatteryLimitIPC.encode(config.sanitized),
              let dirFD = openVerifiedDirectoryFD(createIfMissing: true) else {
            return false
        }
        defer { Darwin.close(dirFD) }

        _ = unlinkat(dirFD, tempFileName, 0)
        let fd = openat(dirFD, tempFileName, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else {
            log.error("Failed to create temp config file (errno=\(errno)).")
            return false
        }
        let written = data.withUnsafeBytes { ptr in
            Darwin.write(fd, ptr.baseAddress, ptr.count)
        }
        let synced = fsync(fd) == 0
        let closed = Darwin.close(fd) == 0
        guard written == data.count && synced && closed else {
            _ = unlinkat(dirFD, tempFileName, 0)
            log.error("Failed writing or syncing battery config file.")
            return false
        }
        guard renameat(dirFD, tempFileName, dirFD, BatteryLimitIdentifiers.configFileName) == 0 else {
            _ = unlinkat(dirFD, tempFileName, 0)
            log.error("Failed atomic rename of battery config file (errno=\(errno)).")
            return false
        }
        _ = fsync(dirFD)
        return true
    }

    @discardableResult
    static func remove() -> Bool {
        guard let dirFD = openVerifiedDirectoryFD(createIfMissing: false) else {
            // Directory does not exist -> already removed.
            var info = stat()
            return lstat(BatteryLimitIdentifiers.configDirectory, &info) != 0 && errno == ENOENT
        }
        defer { Darwin.close(dirFD) }
        if unlinkat(dirFD, BatteryLimitIdentifiers.configFileName, 0) == 0 {
            return true
        }
        return errno == ENOENT
    }
}

private final class BatteryLimitController {
    private let queue = DispatchQueue(label: BatteryLimitIdentifiers.helperID + ".controller")
    private let ownership = BatteryLimitOwnership()
    private let hardware = BatteryLimitHardware()
    private var config: BatteryLimitConfiguration
    private var timer: DispatchSourceTimer?
    private var powerNotifyPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0
    private var powerRootPort: io_connect_t = 0
    private var batteryNotifyPort: IONotificationPortRef?
    private var batteryInterestNotifier: io_object_t = 0
    private var batteryEventDebounce: DispatchWorkItem?
    private var wakeReassertItems: [DispatchWorkItem] = []
    private var chargingSleepAssertionID: IOPMAssertionID = 0
    private var sleepMonitoringActive = false
    private var heatProtectionPaused = false
    private var pendingDisableRestore = false
    private var activeChargingWhileInhibitedStreak = 0
    private var secondaryKeyMirrorActive = false
    private var preSleepHoldUntil: TimeInterval = 0
    private var inDarkWake = false
    private var consecutiveDarkWakeTicks = 0
    private var postWakeHoldTicksRemaining = 0
    private var postWakeHoldUntil: TimeInterval = 0
    private var inhibitedBySleepGuard = false
    private var recentLoopTimestamps: [TimeInterval] = []

    private func resetSleepGuardsForExplicitUserChange() {
        preSleepHoldUntil = 0
        inDarkWake = false
        consecutiveDarkWakeTicks = 0
        postWakeHoldTicksRemaining = 0
        postWakeHoldUntil = 0
        inhibitedBySleepGuard = false
        recentLoopTimestamps.removeAll()
    }

    init() {
        self.config = BatteryLimitConfigStore.load()
    }

    /// Acquires exclusive SMC hardware ownership BEFORE the XPC listener opens.
    func startWithExclusiveOwnership() -> Bool {
        queue.sync {
            guard ownership.acquire() else {
                log.error("Another battery-limit helper instance holds the shared hardware lock.")
                return false
            }
            // Safety on startup: unconditionally clear force-discharge regardless of readback.
            if hardware.dischargeKeyFamily != .unsupported {
                if let err = hardware.setForceDischarge(false) {
                    log.error("Startup force-discharge clear failed: \(err.rawValue, privacy: .public)")
                }
            }
            if config.mode.requiresForceDischarge {
                config.mode = .maintain
                _ = BatteryLimitConfigStore.save(config)
            }
            installSleepNotification()
            installBatteryInterestNotification()
            _ = enforceCurrentConfig(forceSMCRewrite: true)
            startTimerIfNeeded()
            return true
        }
    }

    private func installBatteryInterestNotification() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, queue)
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        var notifier: io_object_t = 0
        let kr = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            { refCon, _, _, _ in
                guard let refCon else { return }
                let ctrl = Unmanaged<BatteryLimitController>.fromOpaque(refCon).takeUnretainedValue()
                ctrl.scheduleBatteryEventEnforcement()
            },
            refCon,
            &notifier
        )
        guard kr == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            return
        }
        self.batteryNotifyPort = port
        self.batteryInterestNotifier = notifier
    }

    private func scheduleBatteryEventEnforcement() {
        guard config.enabled || pendingDisableRestore else { return }
        batteryEventDebounce?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.batteryEventDebounce = nil
            _ = self.enforceCurrentConfig()
        }
        batteryEventDebounce = item
        queue.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    private func cancelWakeReassertions() {
        for item in wakeReassertItems { item.cancel() }
        wakeReassertItems.removeAll()
    }

    private func scheduleWakeReassertionBurst() {
        cancelWakeReassertions()
        guard config.enabled else { return }
        // macOS powerd / AppleSmartBatteryManager often re-initializes charging 1-5s after wake
        // or DarkWake; re-assert across that window so SMC never stays unlocked.
        for delay in [2.0, 6.0, 15.0] {
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.config.enabled else { return }
                _ = self.enforceCurrentConfig(forceSMCRewrite: true)
            }
            wakeReassertItems.append(item)
            queue.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    private func updateChargingSleepAssertion(shouldHold: Bool) {
        if shouldHold {
            guard chargingSleepAssertionID == 0 else { return }
            var assertionID: IOPMAssertionID = 0
            let reason = "MacSuite battery charge limit waiting to reach target cap before idle sleep" as CFString
            let kr = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &assertionID
            )
            if kr == kIOReturnSuccess {
                chargingSleepAssertionID = assertionID
            }
        } else {
            releaseChargingSleepAssertion()
        }
    }

    private func releaseChargingSleepAssertion() {
        guard chargingSleepAssertionID != 0 else { return }
        IOPMAssertionRelease(chargingSleepAssertionID)
        chargingSleepAssertionID = 0
    }

    private func installSleepNotification() {
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        var notifyPort: IONotificationPortRef?
        var notifier: io_object_t = 0
        let rootPort = IORegisterForSystemPower(
            refCon,
            &notifyPort,
            { refCon, _, messageType, messageArgument in
                guard let refCon else { return }
                let ctrl = Unmanaged<BatteryLimitController>.fromOpaque(refCon).takeUnretainedValue()
                ctrl.handlePowerMessage(type: messageType, argument: messageArgument)
            },
            &notifier
        )
        guard rootPort != 0, let notifyPort else {
            sleepMonitoringActive = false
            log.error("Failed to register IORegisterForSystemPower; force-discharge disabled for safety.")
            return
        }
        self.powerRootPort = rootPort
        self.powerNotifyPort = notifyPort
        self.powerNotifier = notifier
        IONotificationPortSetDispatchQueue(notifyPort, queue)
        sleepMonitoringActive = true
    }

    private func handlePowerMessage(type: UInt32, argument: UnsafeMutableRawPointer?) {
        let kIOMessageCanSystemSleep: UInt32 = 0xE000_0270
        let kIOMessageSystemWillSleep: UInt32 = 0xE000_0280
        let kIOMessageSystemHasPoweredOn: UInt32 = 0xE000_0300
        let kIOMessageSystemWillPowerOn: UInt32 = 0xE000_0320

        switch type {
        case kIOMessageCanSystemSleep:
            // Idle sleep check (never sent for lid-close or manual sleep): deny idle sleep via
            // IOCancelPowerChange while actively charging toward the cap or stabilizing after wake
            // (matching charlie0129/batt). Firmware-managed bfF0 Macs do not need idle-sleep blocking.
            if let argument {
                var shouldCancel = false
                if hardware.chargingKeyFamily != .firmwareBF,
                   hardware.chargingKeyFamily != .unsupported,
                   config.enabled,
                   config.preventSleepWhileCharging {
                    let power = hardware.readPower()
                    if power.hasBattery, let pct = power.chargePercent {
                        let nowRef = Date().timeIntervalSinceReferenceDate
                        let effectiveHoldTicks = (postWakeHoldTicksRemaining > 0 || nowRef < postWakeHoldUntil)
                            ? max(1, postWakeHoldTicksRemaining)
                            : 0
                        shouldCancel = BatteryLimitPolicy.shouldCancelIdleSystemSleep(
                            config: config,
                            currentPercent: pct,
                            externalConnected: power.externalConnected,
                            isCharging: power.isCharging,
                            holdingAtLimit: config.holdingAtLimit,
                            heatProtectionActive: heatProtectionPaused,
                            postWakeHoldRemainingTicks: effectiveHoldTicks
                        )
                    }
                }
                if shouldCancel {
                    IOCancelPowerChange(powerRootPort, Int(bitPattern: argument))
                } else {
                    IOAllowPowerChange(powerRootPort, Int(bitPattern: argument))
                }
            }
        case kIOMessageSystemWillSleep:
            // Hold off any `.allowCharging` action for 60s while macOS finishes entering sleep
            // (which can take up to ~30s), preventing timers or battery-interest events from
            // re-enabling charging right before the CPU freezes (charlie0129/batt preSleepLoopDelay).
            preSleepHoldUntil = Date().timeIntervalSinceReferenceDate + BatteryLimitPolicy.preSleepHoldSeconds
            inDarkWake = false
            cancelWakeReassertions()
            batteryEventDebounce?.cancel()
            batteryEventDebounce = nil
            releaseChargingSleepAssertion()

            // CRITICAL SAFETY: unconditionally clear force discharge before sleep
            // with short retries so the MacBook never drains while sleeping.
            var clearFailed = false
            if hardware.dischargeKeyFamily != .unsupported {
                for attempt in 1...3 {
                    if let err = hardware.setForceDischarge(false) {
                        clearFailed = true
                        log.error("Pre-sleep force-discharge clear attempt \(attempt) failed: \(err.rawValue, privacy: .public)")
                        if attempt < 3 { usleep(50_000) }
                    } else {
                        clearFailed = false
                        break
                    }
                }
            }
            if config.mode.requiresForceDischarge {
                config.mode = .maintain
                _ = BatteryLimitConfigStore.save(config)
            }
            if clearFailed {
                log.fault("Pre-sleep force-discharge clear failed after 3 attempts; will re-clear immediately on wake.")
            }

            if config.enabled && hardware.chargingKeyFamily != .unsupported {
                if hardware.chargingKeyFamily == .firmwareBF {
                    if config.mode == .maintain {
                        // Preserve any active heat-reduced cap when entering sleep so a hot battery
                        // never has its cap raised back to config.limitPercent while asleep.
                        let power = hardware.readPower()
                        let targetUpper: Int
                        let targetLower: Int
                        if heatProtectionPaused,
                           !hardware.hasSecondaryChargingKey,
                           let pct = power.chargePercent,
                           pct >= BatteryLimitPolicy.minLimit {
                            targetUpper = min(pct, config.limitPercent)
                            targetLower = max(BatteryLimitPolicy.minimumSafeDischargePercent + 5, targetUpper - 5)
                        } else {
                            targetUpper = config.limitPercent
                            targetLower = config.resumePercent
                        }
                        for attempt in 1...2 {
                            if hardware.setFirmwareChargeLimit(
                                enabled: true,
                                lower: targetLower,
                                upper: targetUpper
                            ) == nil {
                                break
                            }
                            if attempt < 2 { usleep(40_000) }
                        }
                    }
                } else if BatteryLimitPolicy.shouldInhibitBeforeSleep(config: config) {
                    // Unconditionally disable charging before sleep in `.maintain` mode (even below
                    // `limitPercent`, e.g. 60-79%) so AC power never charges to 100% during sleep.
                    // Only latch `holdingAtLimit` if we had actually reached/held the cap.
                    let power = hardware.readPower()
                    if power.hasBattery, let pct = power.chargePercent,
                       BatteryLimitPolicy.shouldLatchHoldingAtLimitBeforeSleep(config: config, currentPercent: pct),
                       !config.holdingAtLimit {
                        config.holdingAtLimit = true
                        _ = BatteryLimitConfigStore.save(config)
                    }
                    if !config.holdingAtLimit {
                        inhibitedBySleepGuard = true
                    }
                    for attempt in 1...2 {
                        if hardware.setChargingInhibited(true, mirrorSecondaryKey: secondaryKeyMirrorActive) == nil {
                            break
                        }
                        if attempt < 2 { usleep(40_000) }
                    }
                }
            }
            if let argument {
                IOAllowPowerChange(powerRootPort, Int(bitPattern: argument))
            }
        case kIOMessageSystemWillPowerOn:
            // Fired during DarkWake / Power Nap as well as early wake: NEVER allow `.allowCharging`
            // while in DarkWake; immediately re-clamp SMC inhibit so Power Nap cannot charge to 100%.
            inDarkWake = true
            consecutiveDarkWakeTicks = 0
            postWakeHoldTicksRemaining = BatteryLimitPolicy.postWakeHoldTicks
            postWakeHoldUntil = Date().timeIntervalSinceReferenceDate
                + BatteryLimitPolicy.loopIntervalSeconds * Double(BatteryLimitPolicy.postWakeHoldTicks)
            if hardware.dischargeKeyFamily != .unsupported && !config.mode.requiresForceDischarge {
                _ = hardware.setForceDischarge(false)
            }
            _ = enforceCurrentConfig(forceSMCRewrite: true)
            scheduleWakeReassertionBurst()
        case kIOMessageSystemHasPoweredOn:
            // Full wake: clear pre-sleep hold, enforce inhibit immediately, and hold `.allowCharging`
            // for at least 30s of steady awake ticks (`postWakeHoldTicks` + `postWakeHoldUntil`).
            inDarkWake = false
            consecutiveDarkWakeTicks = 0
            preSleepHoldUntil = 0
            postWakeHoldTicksRemaining = BatteryLimitPolicy.postWakeHoldTicks
            postWakeHoldUntil = Date().timeIntervalSinceReferenceDate
                + BatteryLimitPolicy.loopIntervalSeconds * Double(BatteryLimitPolicy.postWakeHoldTicks)
            if hardware.dischargeKeyFamily != .unsupported && !config.mode.requiresForceDischarge {
                _ = hardware.setForceDischarge(false)
            }
            _ = enforceCurrentConfig(forceSMCRewrite: true)
            scheduleWakeReassertionBurst()
        default:
            break
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        let interval = BatteryLimitPolicy.loopIntervalSeconds
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(1))
        t.setEventHandler { [weak self] in
            self?.handlePeriodicTick()
        }
        t.resume()
        timer = t
    }

    private func handlePeriodicTick() {
        let now = Date().timeIntervalSinceReferenceDate
        let missed = BatteryLimitPolicy.hasMissedLoops(timestamps: recentLoopTimestamps, now: now)
        if missed {
            // Reset the sliding window on a detected sleep gap so recovery takes a clean 30s
            // of steady awake ticks instead of re-triggering for the entire 6-entry history.
            // Preserve `inDarkWake` if Power Nap is still active; only SystemHasPoweredOn clears it immediately.
            recentLoopTimestamps = [now]
            log.notice("Detected missed battery-limit loop ticks (silent sleep/DarkWake); holding charging inhibited until steady.")
            preSleepHoldUntil = 0
            consecutiveDarkWakeTicks = 0
            postWakeHoldTicksRemaining = BatteryLimitPolicy.postWakeHoldTicks
            postWakeHoldUntil = now + BatteryLimitPolicy.loopIntervalSeconds * Double(BatteryLimitPolicy.postWakeHoldTicks)
        } else {
            recentLoopTimestamps.append(now)
            if recentLoopTimestamps.count > BatteryLimitPolicy.missedLoopWindowCount {
                recentLoopTimestamps.removeFirst(recentLoopTimestamps.count - BatteryLimitPolicy.missedLoopWindowCount)
            }
            if inDarkWake {
                // Failsafe: only exit DarkWake if the daemon stays continuously awake for 120s
                // (12 uninterrupted 10s ticks, far longer than normal 10-30s Power Nap bursts)
                // in case a SystemHasPoweredOn notification was dropped.
                consecutiveDarkWakeTicks += 1
                if consecutiveDarkWakeTicks >= 12 {
                    inDarkWake = false
                    consecutiveDarkWakeTicks = 0
                }
            }
            if !inDarkWake && postWakeHoldTicksRemaining > 0 {
                if now >= postWakeHoldUntil {
                    postWakeHoldTicksRemaining = 0
                } else {
                    postWakeHoldTicksRemaining = max(1, postWakeHoldTicksRemaining - 1)
                }
            }
        }
        _ = enforceCurrentConfig(forceSMCRewrite: missed, missedLoopDetected: missed)
    }

    private func enforceCurrentConfig(
        forceSMCRewrite: Bool = false,
        missedLoopDetected: Bool = false
    ) -> BatteryLimitResponse {
        guard ownership.isHeld else {
            releaseChargingSleepAssertion()
            return BatteryLimitResponse(
                succeeded: false,
                snapshot: hardware.snapshot(activeConfig: config),
                error: .helperUnavailable
            )
        }
        let power = hardware.readPower()
        guard power.hasBattery, hardware.chargingKeyFamily != .unsupported else {
            releaseChargingSleepAssertion()
            return BatteryLimitResponse(
                succeeded: !config.enabled,
                snapshot: hardware.snapshot(activeConfig: config),
                error: config.enabled ? .unsupportedHardware : nil
            )
        }
        // Retry a previously failed disable/restore request automatically on periodic ticks.
        if pendingDisableRestore {
            releaseChargingSleepAssertion()
            if let err = hardware.restoreNormalCharging() {
                return BatteryLimitResponse(
                    succeeded: false,
                    snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
                    error: err
                )
            }
            var next = config
            next.enabled = false
            next.mode = .maintain
            let saved = BatteryLimitConfigStore.save(next)
            pendingDisableRestore = !saved
            if saved {
                heatProtectionPaused = false
                config = next
            }
            return BatteryLimitResponse(
                succeeded: saved,
                snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
                error: saved ? nil : .smcWriteFailed
            )
        }

        // When disabled, do not touch SMC or MagSafe LED on periodic ticks (avoids fighting other tools).
        guard config.enabled else {
            releaseChargingSleepAssertion()
            cancelWakeReassertions()
            activeChargingWhileInhibitedStreak = 0
            return BatteryLimitResponse(
                succeeded: true,
                snapshot: hardware.snapshot(activeConfig: config),
                error: nil
            )
        }
        guard let chargePercent = power.chargePercent else {
            releaseChargingSleepAssertion()
            // Unconditionally attempt force-discharge clear while percent is unreadable so retries never stop.
            var clearErr: BatteryLimitErrorCode?
            if hardware.dischargeKeyFamily != .unsupported {
                clearErr = hardware.setForceDischarge(false)
            }
            if clearErr == nil && config.mode.requiresForceDischarge {
                config.mode = .maintain
                _ = BatteryLimitConfigStore.save(config)
            }
            return BatteryLimitResponse(
                succeeded: false,
                snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
                error: clearErr ?? .helperUnavailable
            )
        }

        // Refuse force discharge (including calibration discharge) unless sleep safety monitoring is verified active.
        if config.mode.requiresForceDischarge && !sleepMonitoringActive {
            releaseChargingSleepAssertion()
            config.mode = .maintain
            _ = BatteryLimitConfigStore.save(config)
            if hardware.dischargeKeyFamily != .unsupported {
                _ = hardware.setForceDischarge(false)
            }
            return BatteryLimitResponse(
                succeeded: false,
                snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
                error: .helperUnavailable
            )
        }

        // Evaluate daily scheduled Top-Up before deciding the SMC action.
        let nowDate = Date()
        let scheduleCheck = BatteryLimitPolicy.shouldTriggerScheduledTopUp(config: config, now: nowDate)
        if scheduleCheck.shouldTrigger {
            config.mode = .topUpToFull
            config.lastScheduledTopUpDay = scheduleCheck.dayKey
            _ = BatteryLimitConfigStore.save(config)
        }

        guard let currentlyInhibiting = hardware.readChargingInhibited(requireSecondaryMirror: secondaryKeyMirrorActive) else {
            releaseChargingSleepAssertion()
            log.error("SMC charging-inhibit read failed; refusing to guess state.")
            if config.mode.requiresForceDischarge {
                config.mode = .maintain
                _ = BatteryLimitConfigStore.save(config)
                if hardware.dischargeKeyFamily != .unsupported {
                    _ = hardware.setForceDischarge(false)
                }
            }
            return BatteryLimitResponse(
                succeeded: false,
                snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
                error: .readBackMismatch
            )
        }
        // Fail safe on discharge read failure: never silently report success while discharge state is unreadable.
        let currentlyDischarging: Bool
        if hardware.dischargeKeyFamily == .unsupported {
            currentlyDischarging = false
        } else if let readVal = hardware.readDischargingForced() {
            currentlyDischarging = readVal
        } else {
            releaseChargingSleepAssertion()
            log.error("SMC force-discharge read failed; cancelling force discharge and failing closed.")
            if config.mode.requiresForceDischarge {
                config.mode = .maintain
                _ = BatteryLimitConfigStore.save(config)
            }
            _ = hardware.setForceDischarge(false)
            return BatteryLimitResponse(
                succeeded: false,
                snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
                error: .readBackMismatch
            )
        }

        let nowRef = Date().timeIntervalSinceReferenceDate
        let isInPreSleepHold = (nowRef < preSleepHoldUntil)
        let effectivePostWakeHoldTicks = (postWakeHoldTicksRemaining > 0 || nowRef < postWakeHoldUntil)
            ? max(1, postWakeHoldTicksRemaining)
            : 0
        let sleepGuardActive = (hardware.chargingKeyFamily != .firmwareBF)
            && (isInPreSleepHold || inDarkWake || effectivePostWakeHoldTicks > 0 || missedLoopDetected)

        let batteryTempC = hardware.readBatteryTemperatureC()
        let decision = BatteryLimitPolicy.evaluate(
            config: config,
            currentPercent: chargePercent,
            externalConnected: power.externalConnected,
            currentlyInhibiting: currentlyInhibiting,
            currentlyDischarging: currentlyDischarging,
            batteryTemperatureC: batteryTempC,
            previouslyHeatPaused: heatProtectionPaused,
            nowEpoch: nowDate.timeIntervalSince1970,
            inhibitedBySleepGuard: inhibitedBySleepGuard && !sleepGuardActive
        )

        let effectiveMode: BatteryLimitMode
        let rawAction: BatteryLimitAction
        if decision.nextMode.requiresForceDischarge && !sleepMonitoringActive {
            effectiveMode = .maintain
            rawAction = .inhibitCharging
        } else {
            effectiveMode = decision.nextMode
            rawAction = decision.action
        }

        let wasHeatPaused = heatProtectionPaused
        heatProtectionPaused = decision.heatProtectionActive

        if effectiveMode != config.mode
            || decision.calibrationHoldStartedEpoch != config.calibrationHoldStartedEpoch
            || decision.nextHoldingAtLimit != config.holdingAtLimit {
            config.mode = effectiveMode
            config.calibrationHoldStartedEpoch = decision.calibrationHoldStartedEpoch
            config.holdingAtLimit = decision.nextHoldingAtLimit
            _ = BatteryLimitConfigStore.save(config)
        }

        var writeError: BatteryLimitErrorCode?
        var appliedAction: BatteryLimitAction = rawAction
        if hardware.chargingKeyFamily == .firmwareBF {
            // Hardware firmware-managed limit (bfF0/bfD0/bfE0): SMC itself enforces the upper/lower
            // window even during sleep and shutdown.
            activeChargingWhileInhibitedStreak = 0
            inhibitedBySleepGuard = false
            if effectiveMode == .maintain && !decision.heatProtectionActive {
                if currentlyDischarging {
                    writeError = hardware.setForceDischarge(false)
                }
                let directBlocked = hardware.hasSecondaryChargingKey
                    && (hardware.readAnyDirectChargingKeyInhibited() ?? true)
                if writeError == nil && hardware.hasSecondaryChargingKey && (forceSMCRewrite || wasHeatPaused || currentlyDischarging || directBlocked) {
                    writeError = hardware.setDirectChargingInhibitIfAvailable(false)
                }
                if writeError == nil {
                    let fw = hardware.readFirmwareChargeLimit()
                    let needsWrite = forceSMCRewrite
                        || fw == nil
                        || fw?.active != true
                        || fw?.upper != config.limitPercent
                        || fw?.lower != config.resumePercent
                    if needsWrite {
                        writeError = hardware.setFirmwareChargeLimit(
                            enabled: true,
                            lower: config.resumePercent,
                            upper: config.limitPercent
                        )
                    }
                }
            } else if decision.heatProtectionActive {
                if currentlyDischarging {
                    writeError = hardware.setForceDischarge(false)
                }
                if writeError == nil && hardware.hasSecondaryChargingKey {
                    writeError = hardware.setDirectChargingInhibitIfAvailable(true)
                } else if writeError == nil {
                    // Firmware-only Mac without CH0B/CHTE: cap bfD0 at currentPercent when >= 50%
                    // so charging actually pauses; below 50% do not falsely claim heat pause is active.
                    if chargePercent >= BatteryLimitPolicy.minLimit {
                        let heatUpper = min(chargePercent, config.limitPercent)
                        let heatLower = max(BatteryLimitPolicy.minimumSafeDischargePercent + 5, heatUpper - 5)
                        writeError = hardware.setFirmwareChargeLimit(
                            enabled: true,
                            lower: heatLower,
                            upper: heatUpper
                        )
                    } else {
                        heatProtectionPaused = false
                        writeError = hardware.setFirmwareChargeLimit(
                            enabled: true,
                            lower: config.resumePercent,
                            upper: config.limitPercent
                        )
                    }
                }
            } else if rawAction == .forceDischarge {
                if hardware.hasSecondaryChargingKey {
                    writeError = hardware.setDirectChargingInhibitIfAvailable(true)
                }
                if writeError == nil && (forceSMCRewrite || !currentlyDischarging) {
                    writeError = hardware.setForceDischarge(true)
                }
            } else {
                // Top-Up to 100% or calibration charge: temporarily disable firmware limit.
                if currentlyDischarging {
                    writeError = hardware.setForceDischarge(false)
                }
                let anyBlocked = hardware.readAnyChargingKeyInhibited() ?? true
                if writeError == nil && (forceSMCRewrite || anyBlocked) {
                    writeError = hardware.setChargingInhibited(false)
                }
            }
            releaseChargingSleepAssertion()
        } else {
            let effectiveAction = BatteryLimitPolicy.applySleepWakeGuard(
                action: rawAction,
                mode: effectiveMode,
                isInPreSleepHold: isInPreSleepHold,
                isInDarkWake: inDarkWake,
                postWakeHoldRemainingTicks: effectivePostWakeHoldTicks,
                missedLoopDetected: missedLoopDetected
            )
            appliedAction = effectiveAction
            if effectiveAction == .inhibitCharging && rawAction != .inhibitCharging && !config.holdingAtLimit {
                inhibitedBySleepGuard = true
            } else if config.holdingAtLimit || chargePercent >= config.limitPercent {
                inhibitedBySleepGuard = false
            }

            switch effectiveAction {
            case .allowCharging:
                activeChargingWhileInhibitedStreak = 0
                if currentlyDischarging {
                    writeError = hardware.setForceDischarge(false)
                }
                let anyKeyBlocked = hardware.readAnyChargingKeyInhibited() ?? true
                if writeError == nil && (forceSMCRewrite || currentlyInhibiting || anyKeyBlocked) {
                    writeError = hardware.setChargingInhibited(false, mirrorSecondaryKey: secondaryKeyMirrorActive)
                }
                if writeError == nil {
                    inhibitedBySleepGuard = false
                }
            case .inhibitCharging:
                if currentlyDischarging {
                    writeError = hardware.setForceDischarge(false)
                }
                let stillActivelyCharging = power.externalConnected && power.isCharging
                if stillActivelyCharging && currentlyInhibiting {
                    activeChargingWhileInhibitedStreak += 1
                    if activeChargingWhileInhibitedStreak >= 2,
                       hardware.hasSecondaryChargingKey,
                       !secondaryKeyMirrorActive {
                        log.notice("Battery remained charging despite primary SMC inhibit (\(self.hardware.chargingKeyFamily.rawValue, privacy: .public)); enabling secondary SMC key mirror.")
                        secondaryKeyMirrorActive = true
                    }
                } else {
                    activeChargingWhileInhibitedStreak = 0
                }
                if writeError == nil && (forceSMCRewrite || !currentlyInhibiting || stillActivelyCharging) {
                    writeError = hardware.setChargingInhibited(true, mirrorSecondaryKey: secondaryKeyMirrorActive)
                }
            case .forceDischarge:
                activeChargingWhileInhibitedStreak = 0
                if forceSMCRewrite || !currentlyInhibiting {
                    writeError = hardware.setChargingInhibited(true, mirrorSecondaryKey: secondaryKeyMirrorActive)
                }
                if writeError == nil && (forceSMCRewrite || !currentlyDischarging) {
                    writeError = hardware.setForceDischarge(true)
                }
            case .noChange:
                // Even in hysteresis deadband, if we are supposed to be holding at the cap yet
                // hardware reports actively charging (e.g. powerd re-enabled charging after wake), re-inhibit!
                if decision.nextHoldingAtLimit && power.externalConnected && power.isCharging {
                    activeChargingWhileInhibitedStreak += 1
                    if activeChargingWhileInhibitedStreak >= 2,
                       hardware.hasSecondaryChargingKey,
                       !secondaryKeyMirrorActive {
                        secondaryKeyMirrorActive = true
                    }
                    writeError = hardware.setChargingInhibited(true, mirrorSecondaryKey: secondaryKeyMirrorActive)
                } else {
                    activeChargingWhileInhibitedStreak = 0
                }
            }

            let shouldHoldSleep = (writeError == nil) && !isInPreSleepHold && !inDarkWake
                && BatteryLimitPolicy.shouldHoldChargingSleepAssertion(
                    config: config,
                    currentPercent: chargePercent,
                    externalConnected: power.externalConnected,
                    isCharging: power.isCharging,
                    holdingAtLimit: config.holdingAtLimit,
                    heatProtectionActive: decision.heatProtectionActive
                )
            updateChargingSleepAssertion(shouldHold: shouldHoldSleep)
        }

        let liveInhibiting: Bool = {
            if hardware.chargingKeyFamily == .firmwareBF {
                return (hardware.readFirmwareChargeLimit()?.active == true) && !power.isCharging
            }
            return hardware.readChargingInhibited(requireSecondaryMirror: secondaryKeyMirrorActive) ?? currentlyInhibiting
        }()
        let ledColor = BatteryLimitPolicy.desiredLEDColor(
            config: config,
            action: appliedAction,
            currentlyInhibiting: liveInhibiting,
            currentlyDischarging: hardware.readDischargingForced() ?? currentlyDischarging
        )
        hardware.setMagSafeLED(ledColor)

        return BatteryLimitResponse(
            succeeded: writeError == nil,
            snapshot: hardware.snapshot(activeConfig: config, isHeatProtectionActive: heatProtectionPaused),
            error: writeError
        )
    }

    func status(reply: @escaping (Data) -> Void) {
        queue.async {
            let response = self.enforceCurrentConfig()
            reply(BatteryLimitIPC.encode(response))
        }
    }

    func applyConfiguration(_ data: Data, reply: @escaping (Data) -> Void) {
        queue.async {
            guard self.ownership.isHeld else {
                let response = BatteryLimitResponse(
                    succeeded: false,
                    snapshot: self.hardware.snapshot(activeConfig: self.config),
                    error: .helperUnavailable
                )
                reply(BatteryLimitIPC.encode(response))
                return
            }
            guard let decoded = BatteryLimitIPC.decodeConfiguration(data) else {
                let response = BatteryLimitResponse(
                    succeeded: false,
                    snapshot: self.hardware.snapshot(activeConfig: self.config),
                    error: .invalidConfiguration
                )
                reply(BatteryLimitIPC.encode(response))
                return
            }
            // Preserve daemon-tracked schedule day, calibration hold epoch, and holdingAtLimit latch
            // across app config updates so updating unrelated settings never drops sleep protection.
            var merged = decoded
            if merged.lastScheduledTopUpDay == nil {
                merged.lastScheduledTopUpDay = self.config.lastScheduledTopUpDay
            }
            if merged.mode == .calibrationHoldFull && merged.calibrationHoldStartedEpoch == nil {
                merged.calibrationHoldStartedEpoch = self.config.calibrationHoldStartedEpoch
            }
            if merged.enabled && merged.mode == .maintain {
                let currentPct = self.hardware.readPower().chargePercent
                if let currentPct, currentPct >= merged.limitPercent {
                    merged.holdingAtLimit = true
                } else if let currentPct, currentPct <= merged.resumePercent {
                    merged.holdingAtLimit = false
                } else {
                    merged.holdingAtLimit = self.config.holdingAtLimit && (merged.limitPercent <= self.config.limitPercent)
                }
            } else {
                merged.holdingAtLimit = false
            }
            let wasEnabled = self.config.enabled
            // When disabling an active limiter, restore normal charging FIRST so a failed SMC
            // restore never disables periodic enforcement while charging is still inhibited.
            if wasEnabled && !merged.enabled {
                let power = self.hardware.readPower()
                let needsRestore = !power.querySucceeded || power.hasBattery
                if needsRestore {
                    guard self.hardware.hasSMCConnection,
                          self.hardware.chargingKeyFamily != .unsupported else {
                        let response = BatteryLimitResponse(
                            succeeded: false,
                            snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                            error: .helperUnavailable
                        )
                        reply(BatteryLimitIPC.encode(response))
                        return
                    }
                    if let err = self.hardware.restoreNormalCharging() {
                        if self.config.mode.requiresForceDischarge {
                            self.config.mode = .maintain
                            _ = BatteryLimitConfigStore.save(self.config)
                        }
                        self.pendingDisableRestore = true
                        let response = BatteryLimitResponse(
                            succeeded: false,
                            snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                            error: err
                        )
                        reply(BatteryLimitIPC.encode(response))
                        return
                    }
                }
                self.pendingDisableRestore = false
                guard BatteryLimitConfigStore.save(merged) else {
                    let response = BatteryLimitResponse(
                        succeeded: false,
                        snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                        error: .smcWriteFailed
                    )
                    reply(BatteryLimitIPC.encode(response))
                    return
                }
                self.config = merged
                self.heatProtectionPaused = false
                self.resetSleepGuardsForExplicitUserChange()
                self.cancelWakeReassertions()
                self.releaseChargingSleepAssertion()
                self.activeChargingWhileInhibitedStreak = 0
                let response = BatteryLimitResponse(
                    succeeded: true,
                    snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: false),
                    error: nil
                )
                reply(BatteryLimitIPC.encode(response))
                return
            }

            self.pendingDisableRestore = false
            guard BatteryLimitConfigStore.save(merged) else {
                let response = BatteryLimitResponse(
                    succeeded: false,
                    snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                    error: .smcWriteFailed
                )
                reply(BatteryLimitIPC.encode(response))
                return
            }
            // Preserve pre-sleep guards if the app's sleep hook sends a force-discharge cancel
            // (regardless of whether the daemon already switched to .maintain in SystemWillSleep).
            let inPreSleepWindow = Date().timeIntervalSinceReferenceDate < self.preSleepHoldUntil
            let isSleepHookMaintainSync = (self.config.mode.requiresForceDischarge || inPreSleepWindow)
                && merged.mode == .maintain
                && merged.enabled
                && merged.limitPercent == self.config.limitPercent
            self.config = merged
            if !isSleepHookMaintainSync {
                self.resetSleepGuardsForExplicitUserChange()
            }
            let response = self.enforceCurrentConfig(forceSMCRewrite: true)
            reply(BatteryLimitIPC.encode(response))
        }
    }

    func restoreNormalCharging(reply: @escaping (Data) -> Void) {
        queue.async {
            guard self.ownership.isHeld else {
                let response = BatteryLimitResponse(
                    succeeded: false,
                    snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                    error: .helperUnavailable
                )
                reply(BatteryLimitIPC.encode(response))
                return
            }
            let power = self.hardware.readPower()
            let needsRestore = !power.querySucceeded || power.hasBattery
            if needsRestore {
                guard self.hardware.hasSMCConnection,
                      self.hardware.chargingKeyFamily != .unsupported else {
                    let response = BatteryLimitResponse(
                        succeeded: false,
                        snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                        error: .helperUnavailable
                    )
                    reply(BatteryLimitIPC.encode(response))
                    return
                }
                // Restore SMC hardware FIRST; keep config enabled (in maintain mode) and flag pendingDisableRestore so daemon retries automatically.
                if let err = self.hardware.restoreNormalCharging() {
                    if self.config.mode.requiresForceDischarge {
                        self.config.mode = .maintain
                        _ = BatteryLimitConfigStore.save(self.config)
                    }
                    self.pendingDisableRestore = true
                    let response = BatteryLimitResponse(
                        succeeded: false,
                        snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: self.heatProtectionPaused),
                        error: err
                    )
                    reply(BatteryLimitIPC.encode(response))
                    return
                }
            }
            self.pendingDisableRestore = false
            var next = self.config
            next.enabled = false
            next.mode = .maintain
            next.holdingAtLimit = false
            let saved = BatteryLimitConfigStore.save(next)
            self.config = next
            self.heatProtectionPaused = false
            self.resetSleepGuardsForExplicitUserChange()
            self.cancelWakeReassertions()
            self.releaseChargingSleepAssertion()
            self.activeChargingWhileInhibitedStreak = 0
            let response = BatteryLimitResponse(
                succeeded: saved,
                snapshot: self.hardware.snapshot(activeConfig: self.config, isHeatProtectionActive: false),
                error: saved ? nil : .smcWriteFailed
            )
            reply(BatteryLimitIPC.encode(response))
        }
    }

    func prepareForUnregister(reply: @escaping (Data) -> Void) {
        queue.async {
            guard self.ownership.isHeld else {
                let response = BatteryLimitResponse(
                    succeeded: false,
                    snapshot: self.hardware.snapshot(activeConfig: self.config),
                    error: .helperUnavailable
                )
                reply(BatteryLimitIPC.encode(response))
                return
            }
            let power = self.hardware.readPower()
            // Only skip SMC restoration when we positively verified this Mac has NO internal battery.
            let needsRestore = !power.querySucceeded || power.hasBattery
            if needsRestore {
                guard self.hardware.hasSMCConnection,
                      self.hardware.chargingKeyFamily != .unsupported else {
                    let response = BatteryLimitResponse(
                        succeeded: false,
                        snapshot: self.hardware.snapshot(activeConfig: self.config),
                        error: .helperUnavailable
                    )
                    reply(BatteryLimitIPC.encode(response))
                    return
                }
                if let err = self.hardware.restoreNormalCharging() {
                    // Keep config intact if hardware restore failed so daemon can retry.
                    let response = BatteryLimitResponse(
                        succeeded: false,
                        snapshot: self.hardware.snapshot(activeConfig: self.config),
                        error: err
                    )
                    reply(BatteryLimitIPC.encode(response))
                    return
                }
            }
            self.config = .default
            self.resetSleepGuardsForExplicitUserChange()
            self.cancelWakeReassertions()
            self.releaseChargingSleepAssertion()
            self.activeChargingWhileInhibitedStreak = 0
            let removed = BatteryLimitConfigStore.remove()
            let response = BatteryLimitResponse(
                succeeded: removed,
                snapshot: self.hardware.snapshot(activeConfig: self.config),
                error: removed ? nil : .smcWriteFailed
            )
            reply(BatteryLimitIPC.encode(response))
        }
    }

    func handleShutdownSignal() {
        queue.sync {
            cancelWakeReassertions()
            batteryEventDebounce?.cancel()
            batteryEventDebounce = nil
            releaseChargingSleepAssertion()
            if batteryInterestNotifier != 0 {
                IOObjectRelease(batteryInterestNotifier)
                batteryInterestNotifier = 0
            }
            if let port = batteryNotifyPort {
                IONotificationPortDestroy(port)
                batteryNotifyPort = nil
            }
            // Unconditionally clear force-discharge on daemon shutdown/restart.
            if hardware.dischargeKeyFamily != .unsupported {
                if let err = hardware.setForceDischarge(false) {
                    log.error("Shutdown force-discharge clear failed: \(err.rawValue, privacy: .public)")
                }
            }
            if !config.enabled && hardware.isSupported {
                _ = hardware.restoreNormalCharging()
            }
            ownership.release()
        }
    }
}

private final class HelperDelegate: NSObject, NSXPCListenerDelegate, BatteryLimitXPCProtocol {
    let controller = BatteryLimitController()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.setCodeSigningRequirement(BatteryLimitIdentifiers.appCodeRequirement)
        newConnection.exportedInterface = NSXPCInterface(with: BatteryLimitXPCProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        return true
    }

    func status(withReply reply: @escaping (Data) -> Void) {
        controller.status(reply: reply)
    }

    func applyConfiguration(_ configurationData: Data, withReply reply: @escaping (Data) -> Void) {
        controller.applyConfiguration(configurationData, reply: reply)
    }

    func restoreNormalCharging(withReply reply: @escaping (Data) -> Void) {
        controller.restoreNormalCharging(reply: reply)
    }

    func prepareForUnregister(withReply reply: @escaping (Data) -> Void) {
        controller.prepareForUnregister(reply: reply)
    }
}

if CommandLine.arguments.contains("--selftest") {
    let hw = BatteryLimitHardware()
    let snap = hw.snapshot(activeConfig: .default)
    let encoded = BatteryLimitIPC.encode(BatteryLimitResponse(succeeded: true, snapshot: snap, error: nil))
    guard BatteryLimitIPC.decodeResponse(encoded) != nil else {
        fputs("battery-limit helper selftest failed\n", stderr)
        exit(1)
    }
    print("battery-limit helper selftest OK (hasBattery=\(snap.hasBattery), chargingKey=\(snap.chargingKeyFamily.rawValue))")
    exit(0)
}

guard geteuid() == 0 else {
    fputs("battery-limit helper must run as root via launchd\n", stderr)
    exit(1)
}

private let delegate = HelperDelegate()
guard delegate.controller.startWithExclusiveOwnership() else {
    fputs("battery-limit helper failed to acquire exclusive hardware lock\n", stderr)
    exit(EX_TEMPFAIL)
}

let listener = NSXPCListener(machServiceName: BatteryLimitIdentifiers.helperID)
listener.delegate = delegate
listener.setConnectionCodeSigningRequirement(BatteryLimitIdentifiers.appCodeRequirement)
listener.resume()

signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)
let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .userInitiated))
sigTerm.setEventHandler {
    delegate.controller.handleShutdownSignal()
    exit(0)
}
sigTerm.resume()

let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global(qos: .userInitiated))
sigInt.setEventHandler {
    delegate.controller.handleShutdownSignal()
    exit(0)
}
sigInt.resume()

dispatchMain()
