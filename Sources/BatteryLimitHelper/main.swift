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
    private var sleepMonitoringActive = false
    private var heatProtectionPaused = false
    private var pendingDisableRestore = false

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
            _ = enforceCurrentConfig()
            startTimerIfNeeded()
            return true
        }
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

        switch type {
        case kIOMessageCanSystemSleep:
            if let argument {
                IOAllowPowerChange(powerRootPort, Int(bitPattern: argument))
            }
        case kIOMessageSystemWillSleep:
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
            if let argument {
                IOAllowPowerChange(powerRootPort, Int(bitPattern: argument))
            }
        case kIOMessageSystemHasPoweredOn:
            // Re-clear force discharge defensively on wake and re-apply charge limit.
            if hardware.dischargeKeyFamily != .unsupported && !config.mode.requiresForceDischarge {
                _ = hardware.setForceDischarge(false)
            }
            _ = enforceCurrentConfig()
        default:
            break
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
        t.setEventHandler { [weak self] in
            _ = self?.enforceCurrentConfig()
        }
        t.resume()
        timer = t
    }

    private func enforceCurrentConfig() -> BatteryLimitResponse {
        guard ownership.isHeld else {
            return BatteryLimitResponse(
                succeeded: false,
                snapshot: hardware.snapshot(activeConfig: config),
                error: .helperUnavailable
            )
        }
        let power = hardware.readPower()
        guard power.hasBattery, hardware.chargingKeyFamily != .unsupported else {
            return BatteryLimitResponse(
                succeeded: !config.enabled,
                snapshot: hardware.snapshot(activeConfig: config),
                error: config.enabled ? .unsupportedHardware : nil
            )
        }
        // Retry a previously failed disable/restore request automatically on periodic ticks.
        if pendingDisableRestore {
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
            return BatteryLimitResponse(
                succeeded: true,
                snapshot: hardware.snapshot(activeConfig: config),
                error: nil
            )
        }
        guard let chargePercent = power.chargePercent else {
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

        guard let currentlyInhibiting = hardware.readChargingInhibited() else {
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

        let batteryTempC = hardware.readBatteryTemperatureC()
        let decision = BatteryLimitPolicy.evaluate(
            config: config,
            currentPercent: chargePercent,
            externalConnected: power.externalConnected,
            currentlyInhibiting: currentlyInhibiting,
            currentlyDischarging: currentlyDischarging,
            batteryTemperatureC: batteryTempC,
            previouslyHeatPaused: heatProtectionPaused,
            nowEpoch: nowDate.timeIntervalSince1970
        )

        let effectiveMode: BatteryLimitMode
        let effectiveAction: BatteryLimitAction
        if decision.nextMode.requiresForceDischarge && !sleepMonitoringActive {
            effectiveMode = .maintain
            effectiveAction = .inhibitCharging
        } else {
            effectiveMode = decision.nextMode
            effectiveAction = decision.action
        }

        heatProtectionPaused = decision.heatProtectionActive

        if effectiveMode != config.mode || decision.calibrationHoldStartedEpoch != config.calibrationHoldStartedEpoch {
            config.mode = effectiveMode
            config.calibrationHoldStartedEpoch = decision.calibrationHoldStartedEpoch
            _ = BatteryLimitConfigStore.save(config)
        }

        var writeError: BatteryLimitErrorCode?
        switch effectiveAction {
        case .allowCharging:
            if currentlyDischarging {
                writeError = hardware.setForceDischarge(false)
            }
            if writeError == nil && currentlyInhibiting {
                writeError = hardware.setChargingInhibited(false)
            }
        case .inhibitCharging:
            if currentlyDischarging {
                writeError = hardware.setForceDischarge(false)
            }
            if writeError == nil && !currentlyInhibiting {
                writeError = hardware.setChargingInhibited(true)
            }
        case .forceDischarge:
            if !currentlyInhibiting {
                writeError = hardware.setChargingInhibited(true)
            }
            if writeError == nil && !currentlyDischarging {
                writeError = hardware.setForceDischarge(true)
            }
        case .noChange:
            break
        }

        let ledColor = BatteryLimitPolicy.desiredLEDColor(
            config: config,
            action: effectiveAction,
            currentlyInhibiting: hardware.readChargingInhibited() ?? currentlyInhibiting,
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
            // Preserve daemon-tracked schedule day & calibration hold epoch across app config updates
            // so updating a slider never re-fires today's scheduled top-up or resets calibration hold.
            var merged = decoded
            if merged.lastScheduledTopUpDay == nil {
                merged.lastScheduledTopUpDay = self.config.lastScheduledTopUpDay
            }
            if merged.mode == .calibrationHoldFull && merged.calibrationHoldStartedEpoch == nil {
                merged.calibrationHoldStartedEpoch = self.config.calibrationHoldStartedEpoch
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
            self.config = merged
            let response = self.enforceCurrentConfig()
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
            let saved = BatteryLimitConfigStore.save(next)
            self.config = next
            self.heatProtectionPaused = false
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
