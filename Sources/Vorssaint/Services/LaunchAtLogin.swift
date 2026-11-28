// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation
import ServiceManagement

/// Launch at login, remembered and self-repairing.
///
/// All UI goes through here so the choice stored in preferences and the real
/// registration never drift apart. `LaunchAtLoginSupport` explains why the
/// system record alone cannot be trusted across relaunches.
///
/// Prefers `SMAppService.mainApp` first. If macOS rejects `SMAppService.mainApp`
/// with a system registration error (such as `EINVAL` / "Invalid argument" on
/// self-signed installs or wedged BTM state) without the user having denied
/// approval, falls back to a standard per-user LaunchAgent plist in
/// `~/Library/LaunchAgents/` launching the app bundle via `/usr/bin/open -g`.
enum LaunchAtLogin {
    /// Service Management can stall while answering, so every read and
    /// change runs here, off the main thread. The queue is serial, so a change
    /// made in Settings always runs after the startup repair.
    private static let operationQueue = DispatchQueue(
        label: "com.vorssaint.utils.launch-at-login", qos: .userInitiated)

    private static var bundleID: String {
        Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
    }

    private static var fallbackAgentLabel: String {
        LaunchAtLoginSupport.fallbackAgentLabel(forBundleID: bundleID)
    }

    private static var fallbackAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent(
                LaunchAtLoginSupport.fallbackAgentFilename(forBundleID: bundleID),
                isDirectory: false
            )
    }

    private static func mapStatus(_ status: SMAppService.Status) -> LaunchAtLoginSupport.Registration {
        switch status {
        case .enabled: return .enabled
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    private static var mainAppRegistration: LaunchAtLoginSupport.Registration {
        mapStatus(SMAppService.mainApp.status)
    }

    private static var fallbackPlistPresent: Bool {
        let path = fallbackAgentURL.path
        return FileManager.default.fileExists(atPath: path)
            || (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    private static var fallbackPlistDictionary: [String: Any]? {
        guard fallbackPlistPresent else { return nil }
        return NSDictionary(contentsOf: fallbackAgentURL) as? [String: Any]
    }

    private static var fallbackPlistIsValid: Bool {
        guard let dict = fallbackPlistDictionary,
              LaunchAtLoginSupport.isValidFallbackAgentPlist(dict, expectedLabel: fallbackAgentLabel),
              let targetPath = LaunchAtLoginSupport.fallbackAgentBundlePath(from: dict),
              FileManager.default.fileExists(atPath: targetPath) else {
            return false
        }
        return true
    }

    /// What the system holds for this app right now.
    static var registration: LaunchAtLoginSupport.Registration {
        let mainStatus = mainAppRegistration
        let plistValid = fallbackPlistIsValid
        let legacyStatus: LaunchAtLoginSupport.Registration? = plistValid
            ? mapStatus(SMAppService.statusForLegacyPlist(at: fallbackAgentURL))
            : nil
        return LaunchAtLoginSupport.combinedRegistration(
            mainApp: mainStatus,
            legacyPlistValid: plistValid,
            legacyPlistStatus: legacyStatus
        )
    }

    /// What the system will actually do at the next login.
    static var isEnabled: Bool { registration == .enabled }

    /// Thrown when the app runs from a place whose registration cannot
    /// survive a relaunch; the message tells the user how to fix it.
    struct UnstableLocationError: LocalizedError {
        var errorDescription: String? { L10n.shared.s.launchAtLoginNeedsApplications }
    }

    /// Registration can succeed while macOS still denies permission, including
    /// when Allow in the Background is off. Only the user can approve it.
    struct NeedsApprovalError: LocalizedError {
        var errorDescription: String? { L10n.shared.s.launchAtLoginNeedsApproval }
    }

    /// Reads the registration once any repair or change queued before it is
    /// done, and answers on the main thread.
    static func refresh(_ completion: @escaping (LaunchAtLoginSupport.Registration) -> Void) {
        operationQueue.async {
            let current = registration
            DispatchQueue.main.async { completion(current) }
        }
    }

    /// Reports the registration the change left behind, since a register call
    /// that succeeds can still leave the item waiting for approval. The answer
    /// arrives on the main thread, where the error's message reads the
    /// current language.
    static func setEnabled(_ enabled: Bool,
                           completion: @escaping (LaunchAtLoginSupport.Registration, Error?) -> Void) {
        operationQueue.async {
            let failure: Error?
            do {
                try setEnabledNow(enabled)
                failure = nil
            } catch {
                failure = error
            }
            let current = registration
            DispatchQueue.main.async { completion(current, failure) }
        }
    }

    private static func setEnabledNow(_ enabled: Bool) throws {
        if enabled, locationIsUnstable { throw UnstableLocationError() }
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.launchAtLoginWanted)

        if enabled {
            var primaryFailure: Error?
            do {
                try SMAppService.mainApp.register()
            } catch {
                primaryFailure = error
                // One clean reset retry in case a stale BTM record caused EINVAL.
                if mainAppRegistration == .off {
                    try? SMAppService.mainApp.unregister()
                    do {
                        try SMAppService.mainApp.register()
                        primaryFailure = nil
                    } catch {
                        primaryFailure = error
                    }
                }
            }

            let mainStatus = mainAppRegistration
            if mainStatus == .enabled {
                // Native SMAppService succeeded: sweep any legacy fallback plist so
                // macOS never launches the app twice at login.
                try? removeFallbackLaunchAgent()
                return
            }
            if mainStatus == .needsApproval {
                // Respect the user's explicit System Settings block; never bypass it.
                try? removeFallbackLaunchAgent()
                throw NeedsApprovalError()
            }

            // Native SMAppService.mainApp rejected registration (e.g. "Invalid argument"
            // on self-signed builds or wedged BTM state). Fall back to a standard user
            // LaunchAgent plist in ~/Library/LaunchAgents/.
            if LaunchAtLoginSupport.shouldFallbackToLaunchAgent(
                mainAppStatusAfterError: mainStatus,
                bundlePath: Bundle.main.bundlePath,
                locationIsUnstable: locationIsUnstable
            ) {
                do {
                    try installFallbackLaunchAgent(forBundlePath: Bundle.main.bundlePath)
                    if waitForFallbackApprovalStatus() == .needsApproval {
                        throw NeedsApprovalError()
                    }
                    return
                } catch let approvalError as NeedsApprovalError {
                    throw approvalError
                } catch {
                    UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.launchAtLoginWanted)
                    throw primaryFailure ?? error
                }
            }

            if let primaryFailure, !isEnabled {
                UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.launchAtLoginWanted)
                throw primaryFailure
            }
            return
        }

        // Disabling: clear BOTH native SMAppService.mainApp and any fallback LaunchAgent.
        var failure: Error?
        do {
            try SMAppService.mainApp.unregister()
        } catch {
            failure = error
        }
        do {
            try removeFallbackLaunchAgent()
        } catch {
            if failure == nil { failure = error }
        }
        // Only surface failures that leave the system out of step with the
        // user's choice. Unregistering an item that was already gone reports
        // an error even though the end state is exactly what the user asked
        // for.
        if let failure, registration != .off {
            // The stored intent must match what the user actually got;
            // keeping the failed wish would make the startup repair register
            // an item the UI showed as off.
            UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.launchAtLoginWanted)
            throw failure
        }
    }

    enum RemovalOutcome: Equatable {
        case unregistered
        case notRegistered
        case failed(String)
    }

    /// Serializes removal on `operationQueue` so an in-flight `repairAtStartup()`
    /// or `setEnabled()` cannot race and recreate the login item right after
    /// permission reset or uninstall.
    @discardableResult
    static func unregisterAllForRemoval() -> RemovalOutcome {
        operationQueue.sync {
            UserDefaults.standard.set(false, forKey: DefaultsKey.launchAtLoginWanted)
            let mainWasPresent = mainAppRegistration != .off
            let fallbackWasPresent = fallbackPlistPresent
            var failureReason: String?

            do {
                try SMAppService.mainApp.unregister()
            } catch {
                if mainAppRegistration != .off {
                    failureReason = error.localizedDescription
                }
            }
            do {
                try removeFallbackLaunchAgent()
            } catch {
                if fallbackPlistPresent {
                    failureReason = failureReason ?? error.localizedDescription
                }
            }

            if mainAppRegistration != .off || fallbackPlistPresent {
                return .failed(failureReason ?? "login item remained registered")
            }
            return (mainWasPresent || fallbackWasPresent) ? .unregistered : .notRegistered
        }
    }

    /// Redoes a registration the system lost and adopts an enable made in
    /// the system's own settings. Called once at startup.
    static func repairAtStartup() {
        operationQueue.async { repairNow() }
    }

    private static func repairNow() {
        let defaults = UserDefaults.standard
        let wanted = defaults.bool(forKey: DefaultsKey.launchAtLoginWanted)
        // Keep any existing fallback LaunchAgent deduplicated, valid, and
        // pointing to the current app location (never masking user denial).
        if fallbackPlistPresent {
            let mainStatus = mainAppRegistration
            if mainStatus == .enabled || mainStatus == .needsApproval {
                try? removeFallbackLaunchAgent()
            } else if !fallbackPlistIsValid {
                if wanted, !locationIsUnstable,
                   Bundle.main.bundlePath.hasSuffix(".app"),
                   Bundle.main.bundlePath != "/" {
                    try? installFallbackLaunchAgent(forBundlePath: Bundle.main.bundlePath)
                } else {
                    try? removeFallbackLaunchAgent()
                }
            } else if !locationIsUnstable,
                      let dict = fallbackPlistDictionary,
                      LaunchAtLoginSupport.fallbackAgentBundlePath(from: dict) != Bundle.main.bundlePath,
                      Bundle.main.bundlePath.hasSuffix(".app"),
                      Bundle.main.bundlePath != "/" {
                try? installFallbackLaunchAgent(forBundlePath: Bundle.main.bundlePath)
            }
        }

        switch LaunchAtLoginSupport.startupAction(
            wanted: wanted,
            registration: registration,
            locationIsUnstable: locationIsUnstable) {
        case .none:
            break
        case .adoptEnabled:
            defaults.set(true, forKey: DefaultsKey.launchAtLoginWanted)
        case .register:
            do {
                try SMAppService.mainApp.register()
                if mainAppRegistration == .enabled {
                    try? removeFallbackLaunchAgent()
                    break
                }
            } catch {
                // Fall through to LaunchAgent fallback when native registration fails.
            }
            if LaunchAtLoginSupport.shouldFallbackToLaunchAgent(
                mainAppStatusAfterError: mainAppRegistration,
                bundlePath: Bundle.main.bundlePath,
                locationIsUnstable: locationIsUnstable
            ) {
                try? installFallbackLaunchAgent(forBundlePath: Bundle.main.bundlePath)
            }
        }
    }

    private static func installFallbackLaunchAgent(forBundlePath bundlePath: String) throws {
        let dirURL = fallbackAgentURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dirURL,
            withIntermediateDirectories: true
        )
        let payload = LaunchAtLoginSupport.fallbackAgentPlist(
            label: fallbackAgentLabel,
            bundlePath: bundlePath,
            bundleIdentifier: bundleID
        )
        let data = try PropertyListSerialization.data(
            fromPropertyList: payload,
            format: .xml,
            options: 0
        )
        try data.write(to: fallbackAgentURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: fallbackAgentURL.path
        )
    }

    private static func removeFallbackLaunchAgent() throws {
        let url = fallbackAgentURL
        let existed = fallbackPlistPresent
        if existed {
            try FileManager.default.removeItem(at: url)
            _ = Shell.run(
                "/bin/launchctl",
                ["bootout", "gui/\(getuid())/\(fallbackAgentLabel)"],
                timeout: 3
            )
        }
    }

    /// Brief poll so `backgroundtaskmanagementd` can index a freshly written
    /// LaunchAgent plist and surface `.requiresApproval` if the user previously
    /// disallowed it in System Settings.
    private static func waitForFallbackApprovalStatus() -> LaunchAtLoginSupport.Registration {
        for _ in 0..<8 {
            let status = SMAppService.statusForLegacyPlist(at: fallbackAgentURL)
            if status == .enabled { return .enabled }
            if status == .requiresApproval { return .needsApproval }
            usleep(50_000)
        }
        return mapStatus(SMAppService.statusForLegacyPlist(at: fallbackAgentURL))
    }

    private static var locationIsUnstable: Bool {
        UpdateInstallerSupport.runsFromImmutableLocation(
            appPath: Bundle.main.bundlePath,
            volumeIsReadOnly: { path in
                let values = try? URL(fileURLWithPath: path)
                    .resourceValues(forKeys: [.volumeIsReadOnlyKey])
                return values?.volumeIsReadOnly ?? true
            })
    }
}
