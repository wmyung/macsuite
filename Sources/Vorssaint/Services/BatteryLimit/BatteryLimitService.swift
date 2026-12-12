// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
import os
import ServiceManagement

/// App-side coordinator for Apple Silicon SMC battery charge protection.
/// Communicates exclusively with `com.wmyung.macsuite.battery-limit` over XPC
/// using dynamic code-signing requirements and enforces safe restore-before-unregister ordering.
final class BatteryLimitService: ObservableObject {
    enum AccessState: Equatable {
        case notRegistered
        case requiresApproval
        case enabled
        case unavailable
    }

    static let shared = BatteryLimitService()

    @Published private(set) var accessState: AccessState = .notRegistered
    @Published private(set) var snapshot: BatteryLimitSnapshot = .empty
    @Published private(set) var lastError: BatteryLimitErrorCode?
    @Published private(set) var lastRegistrationMessage: String?
    @Published private(set) var usingFallbackDaemon = false
    @Published private(set) var helperUpdateRequired = false
    @Published private(set) var isWorking = false
    @Published private(set) var detectedConflicts: [String] = []

    private static let log = Logger(subsystem: BatteryLimitIdentifiers.appBundleID, category: "BatteryLimit")
    private let probeQueue = DispatchQueue(label: BatteryLimitIdentifiers.appBundleID + ".battery-limit.probe", qos: .utility)
    private let registrationQueue = DispatchQueue(label: BatteryLimitIdentifiers.appBundleID + ".battery-limit.register", qos: .userInitiated)
    private var connection: NSXPCConnection?
    private var timer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    static var isHardwareSupported: Bool {
        PowerSampler.hasInternalBattery
    }

    private static var appService: SMAppService {
        SMAppService.daemon(plistName: BatteryLimitIdentifiers.plistName)
    }

    private static var bundledHelperURL: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchServices", isDirectory: true)
            .appendingPathComponent(BatteryLimitIdentifiers.helperID, isDirectory: false)
    }

    private static var fallbackPlistURL: URL {
        URL(fileURLWithPath: BatteryLimitHelperSupport.fallbackPlistPath(plistName: BatteryLimitIdentifiers.plistName))
    }

    private static func mapSMStatus(_ status: SMAppService.Status) -> BatteryLimitHelperRegistrationStatus {
        switch status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .notRegistered
        case .notFound: return .notFound
        @unknown default: return .notFound
        }
    }

    private static func isLaunchdJobLoaded() -> Bool {
        let res = Shell.run("/bin/launchctl", ["print", "system/\(BatteryLimitIdentifiers.helperID)"], timeout: 2.0)
        return res.status == 0
    }

    private static var helperVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "MacSuiteBatteryLimitHelperVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? AppInfo.version
    }

    private init() {
        refreshAccessState()
        refreshConflicts()
    }

    deinit {
        stopObservingWorkspace()
        timer?.invalidate()
        connection?.invalidate()
    }

    var currentConfiguration: BatteryLimitConfiguration {
        let d = UserDefaults.standard
        let enabled = AppFeature.batteryLimit.isAvailable && d.bool(forKey: DefaultsKey.batteryLimitEnabled)
        let limit = d.object(forKey: DefaultsKey.batteryLimitPercent) as? Int ?? BatteryLimitPolicy.defaultLimit
        let hysteresis = d.object(forKey: DefaultsKey.batteryLimitHysteresis) as? Int ?? BatteryLimitPolicy.defaultHysteresis
        let led = d.object(forKey: DefaultsKey.batteryLimitMagSafeLED) as? Bool ?? true
        let mode = BatteryLimitMode(rawValue: d.string(forKey: DefaultsKey.batteryLimitMode) ?? "") ?? .maintain
        let heatEnabled = d.object(forKey: DefaultsKey.batteryLimitHeatProtection) as? Bool ?? true
        let heatMax = d.object(forKey: DefaultsKey.batteryLimitHeatMaxCelsius) as? Int ?? BatteryLimitPolicy.defaultHeatMaxCelsius
        let schedEnabled = d.bool(forKey: DefaultsKey.batteryLimitScheduledTopUp)
        let schedMin = d.object(forKey: DefaultsKey.batteryLimitScheduledTopUpMinutes) as? Int ?? BatteryLimitPolicy.defaultScheduledTopUpMinutes
        let preventSleep = d.object(forKey: DefaultsKey.batteryLimitPreventSleepWhileCharging) as? Bool ?? true
        return BatteryLimitConfiguration(
            enabled: enabled,
            limitPercent: limit,
            hysteresisPercent: hysteresis,
            controlMagSafeLED: led,
            mode: mode,
            heatProtectionEnabled: heatEnabled,
            heatProtectionMaxCelsius: heatMax,
            scheduledTopUpEnabled: schedEnabled,
            scheduledTopUpMinutes: schedMin,
            preventSleepWhileCharging: preventSleep
        ).sanitized
    }

    func syncWithPreferences() {
        refreshAccessState()
        refreshConflicts()
        guard AppFeature.batteryLimit.isAvailable else {
            stopTimer()
            stopObservingWorkspace()
            if accessState == .enabled || accessState == .requiresApproval {
                restoreThenUnregister()
            } else {
                connection?.invalidate()
                connection = nil
            }
            return
        }

        guard Self.isHardwareSupported else {
            refreshLocalProbe()
            return
        }

        startObservingWorkspace()
        if accessState == .enabled {
            ensureHelperVersionCurrentAndApply()
            startTimerIfNeeded()
        } else {
            refreshLocalProbe()
        }
    }

    func refresh() {
        refreshAccessState()
        refreshConflicts()
        checkFallbackHelperBinaryDrift()
        if accessState == .enabled, Self.isHardwareSupported {
            sendStatus()
        } else {
            refreshLocalProbe()
        }
    }

    func refreshConflicts() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let found = BatteryLimitConflictDetector.detect(runningBundleIDs: running)
        if found != detectedConflicts {
            detectedConflicts = found
        }
    }

    func authorize() {
        lastRegistrationMessage = nil
        refreshAccessState()
        let strings = FeatureStrings.batteryLimit(L10n.shared.language)

        if BatteryLimitHelperSupport.isUnstableInstallLocation(Bundle.main.bundlePath) {
            lastError = .helperUnavailable
            lastRegistrationMessage = strings.helperUnstableLocationMessage
            return
        }

        switch accessState {
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
        case .enabled:
            applyCurrentConfiguration()
        case .unavailable:
            lastError = .helperUnavailable
            lastRegistrationMessage = strings.helperAdminFallbackFailedMessage
        case .notRegistered:
            guard !isWorking else { return }
            isWorking = true
            lastError = nil

            // Run SMAppService.register() on a concurrent utility queue with a bounded 5-second watchdog
            // so a wedged macOS backgroundtaskmanagementd (BTM) can never freeze the UI or block fallback.
            let completionLock = NSLock()
            var handled = false
            var timedOutFallbackStarted = false
            let finishAttempt: (_ timedOut: Bool, _ nativeError: Error?) -> Void = { [weak self] timedOut, nativeError in
                completionLock.lock()
                if handled {
                    let shouldCleanupLateNative = (!timedOut && timedOutFallbackStarted)
                    completionLock.unlock()
                    if shouldCleanupLateNative {
                        // A slow native register() finished after fallback took over: unregister it
                        // cleanly so native and fallback daemons never coexist.
                        let st = Self.appService.status
                        if st == .enabled || st == .requiresApproval {
                            Self.appService.unregister { _ in }
                        }
                    }
                    return
                }
                handled = true
                if timedOut {
                    timedOutFallbackStarted = true
                }
                completionLock.unlock()

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.refreshAccessState()
                    if !timedOut && self.accessState == .enabled {
                        self.isWorking = false
                        self.lastRegistrationMessage = nil
                        self.applyCurrentConfiguration()
                        self.startTimerIfNeeded()
                        return
                    }
                    if !timedOut && self.accessState == .requiresApproval {
                        self.isWorking = false
                        SMAppService.openSystemSettingsLoginItems()
                        self.startTimerIfNeeded()
                        return
                    }
                    if timedOut {
                        Self.log.notice("Native SMAppService battery-limit register timed out; falling back to LaunchDaemon install.")
                    } else if let nativeError {
                        Self.log.notice("Native SMAppService battery-limit register failed (\(nativeError.localizedDescription, privacy: .public)); falling back to LaunchDaemon install.")
                    }
                    self.installWithAdminFallback(forceWhenWorking: true)
                }
            }

            DispatchQueue.global(qos: .userInitiated).async {
                var nativeError: Error?
                do {
                    try Self.appService.register()
                    UserDefaults.standard.set(Self.helperVersion, forKey: DefaultsKey.batteryLimitHelperVersion)
                } catch {
                    nativeError = error
                    // One clean reset retry only if unregister finishes cleanly without timeout/error
                    // and the watchdog has not already fallen back.
                    completionLock.lock()
                    let alreadyTimedOut = handled
                    completionLock.unlock()
                    if !alreadyTimedOut && Self.appService.status == .notRegistered {
                        let resetSem = DispatchSemaphore(value: 0)
                        var unregError: Error?
                        Self.appService.unregister { err in
                            unregError = err
                            resetSem.signal()
                        }
                        let waitResult = resetSem.wait(timeout: .now() + 2.0)
                        completionLock.lock()
                        let stillActive = !handled
                        completionLock.unlock()
                        if stillActive && waitResult == .success && unregError == nil {
                            do {
                                try Self.appService.register()
                                UserDefaults.standard.set(Self.helperVersion, forKey: DefaultsKey.batteryLimitHelperVersion)
                                nativeError = nil
                            } catch {
                                nativeError = error
                            }
                        }
                    }
                }
                finishAttempt(false, nativeError)
            }

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 5.0) {
                finishAttempt(true, nil)
            }
            return
        }
        startTimerIfNeeded()
    }

    /// Directly installs & bootstraps the bundled signed helper into `/Library/PrivilegedHelperTools`
    /// and `/Library/LaunchDaemons` via a single macOS administrator password prompt.
    /// Verifies the root-owned helper binary's code signature as root before installation, and
    /// safely restores normal charging before detaching any existing enabled native daemon.
    func installWithAdminFallback(forceWhenWorking: Bool = false) {
        guard forceWhenWorking || !isWorking else { return }
        let strings = FeatureStrings.batteryLimit(L10n.shared.language)
        if BatteryLimitHelperSupport.isUnstableInstallLocation(Bundle.main.bundlePath) {
            isWorking = false
            lastError = .helperUnavailable
            lastRegistrationMessage = strings.helperUnstableLocationMessage
            return
        }
        let bundledHelperPath = Self.bundledHelperURL.path
        guard FileManager.default.isExecutableFile(atPath: bundledHelperPath) else {
            isWorking = false
            lastError = .helperUnavailable
            lastRegistrationMessage = strings.helperAdminFallbackFailedMessage
            return
        }
        guard let command = BatteryLimitHelperSupport.buildAdminInstallCommand(
            helperID: BatteryLimitIdentifiers.helperID,
            plistName: BatteryLimitIdentifiers.plistName,
            bundledHelperPath: bundledHelperPath,
            helperCodeRequirement: BatteryLimitIdentifiers.helperCodeRequirement
        ) else {
            isWorking = false
            lastError = .helperUnavailable
            lastRegistrationMessage = strings.helperAdminFallbackFailedMessage
            return
        }

        isWorking = true
        lastError = nil
        lastRegistrationMessage = nil

        let runElevatedInstall = { [weak self] in
            AdminShell.run(command, prompt: strings.helperAdminInstallPrompt) { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.connection?.invalidate()
                    self.connection = nil
                    self.refreshAccessState()
                    self.isWorking = false
                    if ok && self.accessState == .enabled {
                        UserDefaults.standard.set(Self.helperVersion, forKey: DefaultsKey.batteryLimitHelperVersion)
                        self.helperUpdateRequired = false
                        self.lastError = nil
                        self.lastRegistrationMessage = nil
                        self.applyCurrentConfiguration()
                        self.startTimerIfNeeded()
                    } else if ok && self.accessState == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                        self.startTimerIfNeeded()
                    } else {
                        self.lastError = .helperUnavailable
                        self.lastRegistrationMessage = strings.helperAdminFallbackFailedMessage
                    }
                }
            }
        }

        let failSafeAbort = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isWorking = false
                self.refreshAccessState()
                self.lastError = .helperUnavailable
                self.lastRegistrationMessage = strings.helperAdminFallbackFailedMessage
            }
        }

        // Safe handoff order:
        // 1. If an enabled native SMAppService daemon is running, ask it to restore normal charging
        //    first (with a bounded 2.5s timeout if it is wedged), then unregister it and confirm
        //    unregister succeeded so two daemons never coexist or leave charging inhibited on cancel.
        // 2. If native status is `.requiresApproval`, unregister it cleanly before proceeding.
        let nativeStatus = Self.appService.status
        if nativeStatus == .enabled {
            registrationQueue.async { [weak self] in
                guard let self else { return }
                let restoreLock = NSLock()
                let restoreSem = DispatchSemaphore(value: 0)
                var restoreResponded = false
                var restoreSucceeded = false
                let conn = NSXPCConnection(machServiceName: BatteryLimitIdentifiers.helperID, options: .privileged)
                conn.setCodeSigningRequirement(BatteryLimitIdentifiers.helperCodeRequirement)
                conn.remoteObjectInterface = NSXPCInterface(with: BatteryLimitXPCProtocol.self)
                conn.resume()
                if let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in restoreSem.signal() }) as? BatteryLimitXPCProtocol {
                    proxy.prepareForUnregister { data in
                        let ok: Bool
                        if let resp = BatteryLimitIPC.decodeResponse(data) {
                            ok = resp.succeeded || !resp.snapshot.hasBattery
                        } else {
                            ok = false
                        }
                        restoreLock.lock()
                        restoreResponded = true
                        restoreSucceeded = ok
                        restoreLock.unlock()
                        restoreSem.signal()
                    }
                    _ = restoreSem.wait(timeout: .now() + 2.5)
                }
                conn.invalidate()

                restoreLock.lock()
                let responded = restoreResponded
                let restored = restoreSucceeded
                restoreLock.unlock()

                // If the native daemon answered but explicitly failed hardware restore, abort safely.
                if responded && !restored {
                    Self.log.error("Aborting fallback install: active native daemon failed to restore normal charging.")
                    failSafeAbort()
                    return
                }

                let unregSem = DispatchSemaphore(value: 0)
                let unregLock = NSLock()
                var unregOK = false
                Self.appService.unregister { error in
                    unregLock.lock()
                    unregOK = (error == nil)
                    unregLock.unlock()
                    unregSem.signal()
                }
                let waited = unregSem.wait(timeout: .now() + 4.0)
                unregLock.lock()
                let didUnreg = unregOK
                unregLock.unlock()
                let detached = (waited == .success && didUnreg)
                    || Self.appService.status == .notRegistered
                    || Self.appService.status == .notFound
                guard detached else {
                    Self.log.error("Aborting fallback install: failed to detach existing native SMAppService daemon.")
                    failSafeAbort()
                    return
                }
                DispatchQueue.main.async {
                    self.connection?.invalidate()
                    self.connection = nil
                    runElevatedInstall()
                }
            }
        } else if nativeStatus == .requiresApproval {
            Self.appService.unregister { error in
                let detached = (error == nil)
                    || Self.appService.status == .notRegistered
                    || Self.appService.status == .notFound
                guard detached else {
                    failSafeAbort()
                    return
                }
                runElevatedInstall()
            }
        } else {
            runElevatedInstall()
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.batteryLimitEnabled)
        if !enabled {
            UserDefaults.standard.set(BatteryLimitMode.maintain.rawValue, forKey: DefaultsKey.batteryLimitMode)
        }
        if enabled && accessState != .enabled {
            authorize()
            return
        }
        if enabled {
            applyCurrentConfiguration()
        } else {
            restoreNormalCharging()
        }
    }

    func setLimitPercent(_ percent: Int) {
        let clamped = min(max(percent, BatteryLimitPolicy.minLimit), BatteryLimitPolicy.maxLimit)
        UserDefaults.standard.set(clamped, forKey: DefaultsKey.batteryLimitPercent)
        if currentConfiguration.enabled {
            applyCurrentConfiguration()
        }
    }

    func setHysteresisPercent(_ margin: Int) {
        let clamped = min(max(margin, 0), BatteryLimitPolicy.maxHysteresis)
        UserDefaults.standard.set(clamped, forKey: DefaultsKey.batteryLimitHysteresis)
        if currentConfiguration.enabled {
            applyCurrentConfiguration()
        }
    }

    func setMagSafeLED(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.batteryLimitMagSafeLED)
        if currentConfiguration.enabled {
            applyCurrentConfiguration()
        }
    }

    func toggleTopUpToFull() {
        guard currentConfiguration.enabled else { return }
        let nextMode: BatteryLimitMode = currentConfiguration.mode == .topUpToFull ? .maintain : .topUpToFull
        UserDefaults.standard.set(nextMode.rawValue, forKey: DefaultsKey.batteryLimitMode)
        applyCurrentConfiguration()
    }

    func toggleForceDischarge() {
        guard currentConfiguration.enabled else { return }
        let nextMode: BatteryLimitMode = currentConfiguration.mode == .forceDischarge ? .maintain : .forceDischarge
        UserDefaults.standard.set(nextMode.rawValue, forKey: DefaultsKey.batteryLimitMode)
        applyCurrentConfiguration()
    }

    func setHeatProtection(enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.batteryLimitHeatProtection)
        if currentConfiguration.enabled { applyCurrentConfiguration() }
    }

    func setHeatMaxCelsius(_ celsius: Int) {
        let clamped = min(max(celsius, BatteryLimitPolicy.minHeatCelsius), BatteryLimitPolicy.maxHeatCelsius)
        UserDefaults.standard.set(clamped, forKey: DefaultsKey.batteryLimitHeatMaxCelsius)
        if currentConfiguration.enabled { applyCurrentConfiguration() }
    }

    func setScheduledTopUp(enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.batteryLimitScheduledTopUp)
        if currentConfiguration.enabled { applyCurrentConfiguration() }
    }

    func setScheduledTopUpMinutes(_ minutesFromMidnight: Int) {
        let clamped = min(max(minutesFromMidnight, 0), 1439)
        UserDefaults.standard.set(clamped, forKey: DefaultsKey.batteryLimitScheduledTopUpMinutes)
        if currentConfiguration.enabled { applyCurrentConfiguration() }
    }

    func setPreventSleepWhileCharging(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.batteryLimitPreventSleepWhileCharging)
        if currentConfiguration.enabled { applyCurrentConfiguration() }
    }

    func toggleCalibration() {
        guard currentConfiguration.enabled else { return }
        let nextMode: BatteryLimitMode = currentConfiguration.mode.isCalibration ? .maintain : .calibrationChargeFirst
        UserDefaults.standard.set(nextMode.rawValue, forKey: DefaultsKey.batteryLimitMode)
        applyCurrentConfiguration()
    }

    func applyCurrentConfiguration() {
        guard Self.isHardwareSupported else {
            refreshLocalProbe()
            return
        }
        guard accessState == .enabled else {
            refreshLocalProbe()
            return
        }
        let cfg = currentConfiguration
        guard let encoded = BatteryLimitIPC.encode(cfg) else {
            lastError = .invalidConfiguration
            return
        }
        isWorking = true
        lastError = nil
        send { proxy, reply in
            proxy.applyConfiguration(encoded, withReply: reply)
        } completion: { [weak self] response in
            guard let self else { return }
            self.isWorking = false
            self.handleResponse(response)
        }
    }

    func restoreNormalCharging(completion: ((Bool) -> Void)? = nil) {
        guard accessState == .enabled else {
            refreshLocalProbe()
            completion?(true)
            return
        }
        isWorking = true
        send { proxy, reply in
            proxy.restoreNormalCharging(withReply: reply)
        } completion: { [weak self] response in
            guard let self else {
                completion?(false)
                return
            }
            self.isWorking = false
            self.handleResponse(response)
            completion?(response?.succeeded == true)
        }
    }

    /// Strict teardown order: ask helper to restore normal charging & remove config,
    /// verify restoration succeeded (or no battery hardware needs restore), and ONLY THEN
    /// unregister the LaunchDaemon so a MacBook is never stranded with charging inhibited.
    func restoreThenUnregister(completion: ((Bool) -> Void)? = nil) {
        refreshAccessState()
        guard accessState == .enabled else {
            unregisterDaemon(completion: completion)
            return
        }
        isWorking = true
        send { proxy, reply in
            proxy.prepareForUnregister(withReply: reply)
        } completion: { [weak self] response in
            guard let self else {
                completion?(false)
                return
            }
            self.isWorking = false
            self.handleResponse(response)
            let safelyRestored: Bool = {
                guard let response else { return false }
                if response.succeeded { return true }
                if !response.snapshot.hasBattery { return true }
                return false
            }()
            guard safelyRestored else {
                self.lastError = response?.error ?? .helperUnavailable
                completion?(false)
                return
            }
            self.connection?.invalidate()
            self.connection = nil
            self.unregisterDaemon(completion: completion)
        }
    }

    func restoreBeforeTerminationIfNeeded() {
        // If force discharge (or calibration discharge) was active, ensure it is cancelled cleanly before quitting.
        guard currentConfiguration.mode.requiresForceDischarge, accessState == .enabled else { return }
        UserDefaults.standard.set(BatteryLimitMode.maintain.rawValue, forKey: DefaultsKey.batteryLimitMode)
        applyCurrentConfiguration()
    }

    /// Synchronous helper teardown for `--uninstall` and in-app uninstall:
    /// restores normal charging and removes the root LaunchDaemon registration ONLY
    /// after verifying restore succeeded (or no internal battery exists).
    static func restoreAndUnregisterForRemoval() -> Bool {
        let nativeStatus = appService.status
        let legacyExists = FileManager.default.fileExists(atPath: fallbackPlistURL.path)
        let legacyStatus: SMAppService.Status? = legacyExists ? SMAppService.statusForLegacyPlist(at: fallbackPlistURL) : nil
        let isEnabled = (nativeStatus == .enabled) || (legacyExists && (legacyStatus == .enabled || isLaunchdJobLoaded()))
        let needsTeardown = isEnabled || nativeStatus == .requiresApproval || legacyExists
        guard needsTeardown else { return true }

        if isEnabled {
            let sem = DispatchSemaphore(value: 0)
            var restoredOK = false
            let conn = NSXPCConnection(machServiceName: BatteryLimitIdentifiers.helperID, options: .privileged)
            conn.setCodeSigningRequirement(BatteryLimitIdentifiers.helperCodeRequirement)
            conn.remoteObjectInterface = NSXPCInterface(with: BatteryLimitXPCProtocol.self)
            conn.resume()
            if let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in sem.signal() }) as? BatteryLimitXPCProtocol {
                proxy.prepareForUnregister { data in
                    if let resp = BatteryLimitIPC.decodeResponse(data) {
                        restoredOK = resp.succeeded || !resp.snapshot.hasBattery
                    }
                    sem.signal()
                }
                let waited = sem.wait(timeout: .now() + 5.0)
                if waited != .success {
                    restoredOK = false
                }
            }
            conn.invalidate()
            guard restoredOK else {
                log.error("Refusing to unregister battery-limit daemon: hardware restore did not succeed.")
                return false
            }
        }

        var nativeOK = true
        if nativeStatus == .enabled || nativeStatus == .requiresApproval {
            let unregSem = DispatchSemaphore(value: 0)
            var unregOK = false
            appService.unregister { error in
                unregOK = (error == nil)
                unregSem.signal()
            }
            let unregWaited = unregSem.wait(timeout: .now() + 5.0)
            nativeOK = (unregWaited == .success && unregOK) || appService.status == .notRegistered || appService.status == .notFound
        }

        var legacyOK = true
        if legacyExists,
           let cmd = BatteryLimitHelperSupport.buildAdminUninstallCommand(
               helperID: BatteryLimitIdentifiers.helperID,
               plistName: BatteryLimitIdentifiers.plistName
           ) {
            let strings = FeatureStrings.batteryLimit(L10n.shared.language)
            legacyOK = AdminShell.runSync(cmd, prompt: strings.helperAdminInstallPrompt)
                || !FileManager.default.fileExists(atPath: fallbackPlistURL.path)
        }
        return nativeOK && legacyOK
    }

    // MARK: - Private helpers

    private func unregisterDaemon(completion: ((Bool) -> Void)?) {
        let nativeStatus = Self.appService.status
        let needsNativeUnreg = (nativeStatus == .enabled || nativeStatus == .requiresApproval)
        let hadLegacy = FileManager.default.fileExists(atPath: Self.fallbackPlistURL.path)

        let finishLegacy: (_ nativeOK: Bool) -> Void = { [weak self] nativeOK in
            if hadLegacy,
               let cmd = BatteryLimitHelperSupport.buildAdminUninstallCommand(
                   helperID: BatteryLimitIdentifiers.helperID,
                   plistName: BatteryLimitIdentifiers.plistName
               ) {
                let strings = FeatureStrings.batteryLimit(L10n.shared.language)
                AdminShell.run(cmd, prompt: strings.helperAdminInstallPrompt) { legacyOK in
                    let removed = legacyOK || !FileManager.default.fileExists(atPath: Self.fallbackPlistURL.path)
                    DispatchQueue.main.async {
                        self?.refreshAccessState()
                        completion?(nativeOK && removed)
                    }
                }
            } else {
                DispatchQueue.main.async {
                    self?.refreshAccessState()
                    completion?(nativeOK)
                }
            }
        }

        if needsNativeUnreg {
            Self.appService.unregister { error in
                let detached = (error == nil)
                    || Self.appService.status == .notRegistered
                    || Self.appService.status == .notFound
                finishLegacy(detached)
            }
        } else {
            finishLegacy(true)
        }
    }

    private func ensureHelperVersionCurrentAndApply() {
        let installedVersion = UserDefaults.standard.string(forKey: DefaultsKey.batteryLimitHelperVersion)
        if installedVersion != Self.helperVersion, !usingFallbackDaemon {
            try? Self.appService.register()
            UserDefaults.standard.set(Self.helperVersion, forKey: DefaultsKey.batteryLimitHelperVersion)
            refreshAccessState()
        }
        checkFallbackHelperBinaryDrift()
        // Query daemon status first so an authoritative daemon mode change (e.g. sleep abort or
        // completed Top-Up) is synced, then reconcile if user settings drifted from the daemon config.
        send { proxy, reply in
            proxy.status(withReply: reply)
        } completion: { [weak self] response in
            guard let self else { return }
            self.handleResponse(response)
            if let response,
               BatteryLimitPolicy.requiresReapplyOnSync(
                appConfig: self.currentConfiguration,
                daemonConfig: response.snapshot.activeConfiguration
               ) {
                self.applyCurrentConfiguration()
            }
        }
    }

    private func checkFallbackHelperBinaryDrift() {
        guard usingFallbackDaemon else {
            helperUpdateRequired = false
            return
        }
        let bundled = Self.bundledHelperURL
        let installed = URL(fileURLWithPath: BatteryLimitHelperSupport.fallbackHelperBinaryPath(helperID: BatteryLimitIdentifiers.helperID))
        probeQueue.async { [weak self] in
            let fm = FileManager.default
            guard fm.fileExists(atPath: bundled.path),
                  fm.fileExists(atPath: installed.path),
                  let bundledData = try? Data(contentsOf: bundled, options: .mappedIfSafe),
                  let installedData = try? Data(contentsOf: installed, options: .mappedIfSafe) else {
                DispatchQueue.main.async { self?.helperUpdateRequired = false }
                return
            }
            let drifted = (bundledData != installedData)
            DispatchQueue.main.async {
                self?.helperUpdateRequired = drifted
            }
        }
    }

    private func refreshAccessState() {
        let native = Self.mapSMStatus(Self.appService.status)
        let legacyExists = FileManager.default.fileExists(atPath: Self.fallbackPlistURL.path)
        let legacyStatus: BatteryLimitHelperRegistrationStatus? = legacyExists
            ? Self.mapSMStatus(SMAppService.statusForLegacyPlist(at: Self.fallbackPlistURL))
            : nil
        let loaded = legacyExists && (legacyStatus != .enabled) ? Self.isLaunchdJobLoaded() : false
        let bundledExists = FileManager.default.isExecutableFile(atPath: Self.bundledHelperURL.path)
        let resolved = BatteryLimitHelperSupport.resolveEffectiveStatus(
            native: native,
            legacyPlistExists: legacyExists,
            legacyStatus: legacyStatus,
            launchdJobLoaded: loaded,
            bundledHelperExists: bundledExists
        )
        usingFallbackDaemon = resolved.usesFallback
        switch resolved.status {
        case .enabled:
            accessState = .enabled
        case .requiresApproval:
            accessState = .requiresApproval
        case .notRegistered:
            accessState = .notRegistered
        case .notFound:
            accessState = .unavailable
        }
    }

    private func sendStatus() {
        send { proxy, reply in
            proxy.status(withReply: reply)
        } completion: { [weak self] response in
            self?.handleResponse(response)
        }
    }

    private func handleResponse(_ response: BatteryLimitResponse?) {
        guard let response else {
            lastError = .helperUnavailable
            refreshAccessState()
            refreshLocalProbe()
            return
        }
        snapshot = response.snapshot
        lastError = response.error
        // Sync back mode transitions initiated by the daemon (e.g. topUp reached 100% or safety floor hit).
        let storedMode = UserDefaults.standard.string(forKey: DefaultsKey.batteryLimitMode)
        let daemonMode = response.snapshot.activeConfiguration.mode.rawValue
        if storedMode != daemonMode {
            UserDefaults.standard.set(daemonMode, forKey: DefaultsKey.batteryLimitMode)
        }
    }

    private func refreshLocalProbe() {
        let cfg = currentConfiguration
        probeQueue.async { [weak self] in
            let hw = BatteryLimitHardware()
            let snap = hw.snapshot(activeConfig: cfg)
            DispatchQueue.main.async {
                self?.snapshot = snap
            }
        }
    }

    private func makeConnection() -> NSXPCConnection {
        if let connection { return connection }
        let conn = NSXPCConnection(machServiceName: BatteryLimitIdentifiers.helperID, options: .privileged)
        conn.setCodeSigningRequirement(BatteryLimitIdentifiers.helperCodeRequirement)
        conn.remoteObjectInterface = NSXPCInterface(with: BatteryLimitXPCProtocol.self)
        conn.invalidationHandler = { [weak self] in
            DispatchQueue.main.async { self?.connection = nil }
        }
        conn.resume()
        connection = conn
        return conn
    }

    private func send(_ call: (BatteryLimitXPCProtocol, @escaping (Data) -> Void) -> Void,
                      completion: @escaping (BatteryLimitResponse?) -> Void) {
        let conn = makeConnection()
        var completed = false
        let finish: (BatteryLimitResponse?) -> Void = { response in
            DispatchQueue.main.async {
                guard !completed else { return }
                completed = true
                completion(response)
            }
        }
        guard let proxy = conn.remoteObjectProxyWithErrorHandler({ error in
            Self.log.error("BatteryLimit XPC error: \(error.localizedDescription, privacy: .public)")
            finish(nil)
        }) as? BatteryLimitXPCProtocol else {
            finish(nil)
            return
        }
        call(proxy) { data in
            finish(BatteryLimitIPC.decodeResponse(data))
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func startObservingWorkspace() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.accessState == .enabled else { return }
            self.ensureHelperVersionCurrentAndApply()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                guard let self, self.accessState == .enabled else { return }
                self.sendStatus()
            }
        }
        let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.currentConfiguration.mode.requiresForceDischarge else { return }
            UserDefaults.standard.set(BatteryLimitMode.maintain.rawValue, forKey: DefaultsKey.batteryLimitMode)
            self.applyCurrentConfiguration()
        }
        workspaceObservers = [wake, sleep]
    }

    private func stopObservingWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { center.removeObserver(obs) }
        workspaceObservers.removeAll()
    }
}
