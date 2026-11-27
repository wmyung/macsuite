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
    @Published private(set) var isWorking = false
    @Published private(set) var detectedConflicts: [String] = []

    private static let log = Logger(subsystem: BatteryLimitIdentifiers.appBundleID, category: "BatteryLimit")
    private let probeQueue = DispatchQueue(label: BatteryLimitIdentifiers.appBundleID + ".battery-limit.probe", qos: .utility)
    private var connection: NSXPCConnection?
    private var timer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    static var isHardwareSupported: Bool {
        PowerSampler.hasInternalBattery
    }

    private static var appService: SMAppService {
        SMAppService.daemon(plistName: BatteryLimitIdentifiers.plistName)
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
        return BatteryLimitConfiguration(
            enabled: enabled,
            limitPercent: limit,
            hysteresisPercent: hysteresis,
            controlMagSafeLED: led,
            mode: mode,
            heatProtectionEnabled: heatEnabled,
            heatProtectionMaxCelsius: heatMax,
            scheduledTopUpEnabled: schedEnabled,
            scheduledTopUpMinutes: schedMin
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
        refreshAccessState()
        switch accessState {
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
        case .enabled:
            applyCurrentConfiguration()
        case .unavailable:
            lastError = .helperUnavailable
        case .notRegistered:
            isWorking = true
            do {
                try Self.appService.register()
                UserDefaults.standard.set(Self.helperVersion, forKey: DefaultsKey.batteryLimitHelperVersion)
                refreshAccessState()
                isWorking = false
                if accessState == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                } else if accessState == .enabled {
                    applyCurrentConfiguration()
                }
            } catch {
                isWorking = false
                refreshAccessState()
                if accessState == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                } else {
                    lastError = .helperUnavailable
                }
            }
        }
        startTimerIfNeeded()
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
        let status = appService.status
        guard status == .enabled || status == .requiresApproval else { return true }
        if status == .enabled {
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
        let unregSem = DispatchSemaphore(value: 0)
        var unregOK = false
        appService.unregister { error in
            unregOK = (error == nil)
            unregSem.signal()
        }
        let unregWaited = unregSem.wait(timeout: .now() + 5.0)
        return (unregWaited == .success && unregOK) || appService.status == .notRegistered || appService.status == .notFound
    }

    // MARK: - Private helpers

    private func unregisterDaemon(completion: ((Bool) -> Void)?) {
        Self.appService.unregister { [weak self] error in
            DispatchQueue.main.async {
                self?.refreshAccessState()
                completion?(error == nil)
            }
        }
    }

    private func ensureHelperVersionCurrentAndApply() {
        let installedVersion = UserDefaults.standard.string(forKey: DefaultsKey.batteryLimitHelperVersion)
        if installedVersion != Self.helperVersion {
            try? Self.appService.register()
            UserDefaults.standard.set(Self.helperVersion, forKey: DefaultsKey.batteryLimitHelperVersion)
            refreshAccessState()
        }
        // Always query daemon status first so an authoritative daemon mode change
        // (e.g. sleep abort or completed Top-Up while the app was closed) is synced before applying.
        sendStatus()
    }

    private func refreshAccessState() {
        switch Self.appService.status {
        case .enabled:
            accessState = .enabled
        case .requiresApproval:
            accessState = .requiresApproval
        case .notRegistered:
            accessState = .notRegistered
        case .notFound:
            accessState = .unavailable
        @unknown default:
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
            self.sendStatus()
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
