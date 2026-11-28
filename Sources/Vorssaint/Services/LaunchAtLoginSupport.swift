// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Decision logic for keeping the launch at login registration alive.
///
/// The system's own record is not durable enough on its own. A registration
/// made from a temporary location (a mounted disk image, or the randomized
/// read-only mount the system uses for unmoved downloads) points at a path
/// that no longer exists on the next launch, and system updates have been
/// seen dropping third-party items outright. So the app remembers the user's
/// choice in preferences and redoes a lost registration at startup.
enum LaunchAtLoginSupport {
    /// Settings keeps its view alive when the window closes, so onAppear
    /// alone cannot refresh a choice made in System Settings.
    static let settingsRefreshRequested = Notification.Name("Vorssaint.launchAtLoginSettingsRefreshRequested")

    /// What the system holds for this app. `needsApproval` is a registration
    /// that exists but is not allowed to run. Background permission can block
    /// it even when it appears under Open at Login. Only the user can approve
    /// it in System Settings; registering again does not grant that permission.
    enum Registration: Equatable {
        case enabled
        case needsApproval
        case off
    }

    enum StartupAction: Equatable {
        /// Leave everything as it is.
        case none
        /// The system has launch at login on but the stored choice says off:
        /// the user turned it on outside the app, so adopt that choice.
        case adoptEnabled
        /// The user wants launch at login and the system lost the
        /// registration: register again from the current location.
        case register
    }

    /// What startup reconciliation should do. Startup never disables
    /// anything: turning the item off is always an explicit user action.
    /// Registration is only redone from a stable location, because a record
    /// made from an unstable one would just die with the mount again, and
    /// never over an item awaiting approval: the record is already there and
    /// registering again cannot approve it (issue #260).
    static func startupAction(wanted: Bool, registration: Registration,
                              locationIsUnstable: Bool) -> StartupAction {
        switch registration {
        case .enabled:
            return wanted ? .none : .adoptEnabled
        case .needsApproval:
            return .none
        case .off:
            return wanted && !locationIsUnstable ? .register : .none
        }
    }

    /// Label for the per-user LaunchAgent fallback used when `SMAppService.mainApp`
    /// rejects registration (for example, `EINVAL` / "Invalid argument" on macOS
    /// with self-signed builds or wedged Background Task Management state).
    static func fallbackAgentLabel(forBundleID bundleID: String) -> String {
        "\(bundleID).login"
    }

    /// Filename of the per-user LaunchAgent plist inside `~/Library/LaunchAgents/`.
    static func fallbackAgentFilename(forBundleID bundleID: String) -> String {
        "\(fallbackAgentLabel(forBundleID: bundleID)).plist"
    }

    /// Property list payload for launching the app bundle in the background at
    /// Aqua GUI login via `/usr/bin/open -g` (preserving app TCC identity and
    /// never respawning after a manual quit).
    static func fallbackAgentPlist(label: String, bundlePath: String,
                                   bundleIdentifier: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", "-g", bundlePath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [bundleIdentifier],
        ]
    }

    /// Reads the target `.app` bundle path from a fallback LaunchAgent plist, if valid.
    static func fallbackAgentBundlePath(from plist: [String: Any]) -> String? {
        guard let args = plist["ProgramArguments"] as? [String],
              args.count == 3,
              args[0] == "/usr/bin/open",
              args[1] == "-g",
              args[2].hasSuffix(".app"),
              args[2] != "/" else {
            return nil
        }
        return args[2]
    }

    /// Validates that a parsed fallback LaunchAgent dictionary carries all
    /// required keys and targets a valid `.app` bundle path.
    static func isValidFallbackAgentPlist(_ plist: [String: Any], expectedLabel: String) -> Bool {
        guard (plist["Label"] as? String) == expectedLabel,
              (plist["RunAtLoad"] as? Bool) == true,
              (plist["KeepAlive"] as? Bool) == false,
              (plist["LimitLoadToSessionType"] as? String) == "Aqua",
              fallbackAgentBundlePath(from: plist) != nil else {
            return false
        }
        return true
    }

    /// Combines the native `SMAppService.mainApp` status with the optional
    /// user LaunchAgent fallback.
    /// - Native `.enabled` always wins.
    /// - Native `.needsApproval` is NEVER masked by a fallback plist so user
    ///   denial in System Settings stays visible and respected.
    /// - Only a structurally valid fallback plist (pointing to an existing `.app`)
    ///   counts toward `.enabled` / `.needsApproval`; corrupted or stale files
    ///   report `.off` so startup repair can clean or rewrite them.
    static func combinedRegistration(mainApp: Registration,
                                     legacyPlistValid: Bool,
                                     legacyPlistStatus: Registration?) -> Registration {
        if mainApp == .enabled { return .enabled }
        if mainApp == .needsApproval { return .needsApproval }
        guard legacyPlistValid else { return .off }
        return legacyPlistStatus == .needsApproval ? .needsApproval : .enabled
    }

    /// Whether a failed `SMAppService.mainApp.register()` should fall back to
    /// installing a per-user LaunchAgent plist. Never bypasses `.needsApproval`
    /// (explicit user denial in System Settings) and never registers from an
    /// unstable/read-only location.
    static func shouldFallbackToLaunchAgent(mainAppStatusAfterError: Registration,
                                            bundlePath: String,
                                            locationIsUnstable: Bool) -> Bool {
        guard mainAppStatusAfterError == .off,
              !locationIsUnstable,
              bundlePath.hasSuffix(".app"),
              bundlePath != "/" else {
            return false
        }
        return true
    }
}
