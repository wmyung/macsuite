// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// When an unlocked app becomes locked again.
enum AppLockRelockPolicy: String, Codable, CaseIterable, Identifiable {
    case onQuit
    case immediatelyOnDeactivate
    case afterMinutes

    var id: String { rawValue }
}

/// A single application protected by Touch ID / Apple Watch / macOS password.
struct LockedAppEntry: Codable, Identifiable, Equatable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    var displayName: String
    var appPath: String?
    var enabled: Bool

    init(bundleID: String, displayName: String, appPath: String? = nil, enabled: Bool = true) {
        self.bundleID = AppLockConfig.normalizedBundleID(bundleID)
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appPath = appPath
        self.enabled = enabled
    }
}

/// Curated candidate app shown as a 1-click quick-add option when installed on this Mac.
struct AppLockQuickSuggestion: Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let fallbackName: String
    let defaultPaths: [String]
}

/// Persistent configuration for MacSuite App Lock.
struct AppLockConfig: Codable, Equatable {
    var lockedApps: [LockedAppEntry] = []
    var relockPolicy: AppLockRelockPolicy = .afterMinutes
    var relockDelayMinutes: Int = 5
    var relockOnSleepOrScreenLock: Bool = true
    var hideAppWhileLocked: Bool = true
    var requireAuthToChangeSettings: Bool = true
    var autoPromptBiometrics: Bool = true

    static let allowedDelayMinutes: [Int] = [1, 3, 5, 10, 15, 30]

    /// System processes and MacSuite itself that MUST NEVER be lockable,
    /// preventing authentication deadlocks (e.g. locking Touch ID's own UIAgent or MacSuite).
    static let neverLockableBundleIDs: Set<String> = [
        "com.wmyung.macsuite",
        "com.wmyung.macsuite.dev",
        "com.apple.loginwindow",
        "com.apple.securityagent",
        "com.apple.coreauthentication",
        "com.apple.localauthentication.uiagent",
        "com.apple.systemuiserver",
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.windowmanager",
        "com.apple.coreservices.uiagent",
    ]

    /// Transient system authentication/security agents whose brief activation must NOT
    /// trigger `immediatelyOnDeactivate` re-locking of the app currently being used.
    static let authSystemAgentBundleIDs: Set<String> = [
        "com.apple.securityagent",
        "com.apple.coreauthentication",
        "com.apple.localauthentication.uiagent",
        "com.apple.coreservices.uiagent",
        "com.apple.loginwindow",
    ]

    static let quickSuggestions: [AppLockQuickSuggestion] = [
        AppLockQuickSuggestion(bundleID: "com.apple.MobileSMS", fallbackName: "Messages", defaultPaths: ["/System/Applications/Messages.app"]),
        AppLockQuickSuggestion(bundleID: "com.apple.mail", fallbackName: "Mail", defaultPaths: ["/System/Applications/Mail.app"]),
        AppLockQuickSuggestion(bundleID: "com.apple.Notes", fallbackName: "Notes", defaultPaths: ["/System/Applications/Notes.app"]),
        AppLockQuickSuggestion(bundleID: "com.apple.Photos", fallbackName: "Photos", defaultPaths: ["/System/Applications/Photos.app"]),
        AppLockQuickSuggestion(bundleID: "com.apple.Passwords", fallbackName: "Passwords", defaultPaths: ["/System/Applications/Passwords.app"]),
        AppLockQuickSuggestion(bundleID: "com.apple.systempreferences", fallbackName: "System Settings", defaultPaths: ["/System/Applications/System Settings.app"]),
        AppLockQuickSuggestion(bundleID: "com.kakao.KakaoTalkMac", fallbackName: "KakaoTalk", defaultPaths: ["/Applications/KakaoTalk.app"]),
        AppLockQuickSuggestion(bundleID: "com.tinyspeck.slackmacgap", fallbackName: "Slack", defaultPaths: ["/Applications/Slack.app"]),
        AppLockQuickSuggestion(bundleID: "ru.keepcoder.Telegram", fallbackName: "Telegram", defaultPaths: ["/Applications/Telegram.app"]),
        AppLockQuickSuggestion(bundleID: "com.hnc.Discord", fallbackName: "Discord", defaultPaths: ["/Applications/Discord.app"]),
        AppLockQuickSuggestion(bundleID: "com.google.Chrome", fallbackName: "Google Chrome", defaultPaths: ["/Applications/Google Chrome.app"]),
        AppLockQuickSuggestion(bundleID: "com.apple.Safari", fallbackName: "Safari", defaultPaths: ["/Applications/Safari.app", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"]),
    ]

    static func normalizedBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isLockable(bundleID: String) -> Bool {
        let norm = normalizedBundleID(bundleID)
        guard !norm.isEmpty, !neverLockableBundleIDs.contains(norm) else { return false }
        return true
    }

    static func isAuthSystemAgent(bundleID: String) -> Bool {
        authSystemAgentBundleIDs.contains(normalizedBundleID(bundleID))
    }

    var clampedDelayMinutes: Int {
        min(max(relockDelayMinutes, 1), 60)
    }

    func activeEntry(for bundleID: String) -> LockedAppEntry? {
        let norm = Self.normalizedBundleID(bundleID)
        guard Self.isLockable(bundleID: norm) else { return nil }
        return lockedApps.first(where: { $0.enabled && Self.normalizedBundleID($0.bundleID) == norm })
    }

    func contains(bundleID: String) -> Bool {
        let norm = Self.normalizedBundleID(bundleID)
        return lockedApps.contains(where: { Self.normalizedBundleID($0.bundleID) == norm })
    }

    mutating func upsertApp(bundleID: String, displayName: String, appPath: String? = nil) -> Bool {
        let norm = Self.normalizedBundleID(bundleID)
        guard Self.isLockable(bundleID: norm) else { return false }
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? bundleID : cleanName
        if let idx = lockedApps.firstIndex(where: { Self.normalizedBundleID($0.bundleID) == norm }) {
            lockedApps[idx].displayName = finalName
            if let appPath, !appPath.isEmpty {
                lockedApps[idx].appPath = appPath
            }
            lockedApps[idx].enabled = true
        } else {
            lockedApps.append(LockedAppEntry(bundleID: norm, displayName: finalName, appPath: appPath, enabled: true))
        }
        return true
    }

    mutating func removeApp(bundleID: String) {
        let norm = Self.normalizedBundleID(bundleID)
        lockedApps.removeAll(where: { Self.normalizedBundleID($0.bundleID) == norm })
    }

    func sanitized() -> AppLockConfig {
        var copy = self
        copy.relockDelayMinutes = min(max(relockDelayMinutes, 1), 60)
        var seen = Set<String>()
        copy.lockedApps = lockedApps.compactMap { entry in
            let norm = Self.normalizedBundleID(entry.bundleID)
            guard Self.isLockable(bundleID: norm), seen.insert(norm).inserted else { return nil }
            return LockedAppEntry(
                bundleID: norm,
                displayName: entry.displayName.isEmpty ? norm : entry.displayName,
                appPath: entry.appPath,
                enabled: entry.enabled
            )
        }
        return copy
    }

    func encode() -> Data? {
        try? JSONEncoder().encode(sanitized())
    }

    static func decode(_ data: Data?) -> AppLockConfig {
        guard let data, let decoded = try? JSONDecoder().decode(AppLockConfig.self, from: data) else {
            return AppLockConfig()
        }
        return decoded.sanitized()
    }
}

/// Pure, monotonic-time session tracker for unlocked applications.
struct AppLockSessionTracker: Equatable {
    private(set) var unlockedAt: [String: TimeInterval] = [:]
    private(set) var deactivatedAt: [String: TimeInterval] = [:]

    func isCurrentlyUnlocked(bundleID: String, config: AppLockConfig, now: TimeInterval) -> Bool {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        guard unlockedAt[norm] != nil else { return false }
        if config.relockPolicy == .afterMinutes,
           let deadAt = deactivatedAt[norm],
           now - deadAt >= TimeInterval(config.clampedDelayMinutes * 60) {
            return false
        }
        return true
    }

    mutating func shouldChallenge(bundleID: String, config: AppLockConfig, now: TimeInterval) -> Bool {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        guard config.activeEntry(for: norm) != nil else { return false }
        guard unlockedAt[norm] != nil else { return true }
        if config.relockPolicy == .afterMinutes,
           let deadAt = deactivatedAt[norm],
           now - deadAt >= TimeInterval(config.clampedDelayMinutes * 60) {
            unlockedAt.removeValue(forKey: norm)
            deactivatedAt.removeValue(forKey: norm)
            return true
        }
        return false
    }

    mutating func markUnlocked(bundleID: String, now: TimeInterval) {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        unlockedAt[norm] = now
        deactivatedAt.removeValue(forKey: norm)
    }

    mutating func noteActivated(bundleID: String) {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        if unlockedAt[norm] != nil {
            deactivatedAt.removeValue(forKey: norm)
        }
    }

    mutating func noteDeactivated(
        bundleID: String,
        newlyActiveBundleID: String?,
        policy: AppLockRelockPolicy,
        now: TimeInterval
    ) {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        guard unlockedAt[norm] != nil else { return }
        if let next = newlyActiveBundleID, AppLockConfig.isAuthSystemAgent(bundleID: next) {
            return
        }
        switch policy {
        case .onQuit:
            break
        case .immediatelyOnDeactivate:
            unlockedAt.removeValue(forKey: norm)
            deactivatedAt.removeValue(forKey: norm)
        case .afterMinutes:
            deactivatedAt[norm] = now
        }
    }

    mutating func noteTerminated(bundleID: String) {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        unlockedAt.removeValue(forKey: norm)
        deactivatedAt.removeValue(forKey: norm)
    }

    mutating func lock(bundleID: String) {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        unlockedAt.removeValue(forKey: norm)
        deactivatedAt.removeValue(forKey: norm)
    }

    mutating func lockAll() {
        unlockedAt.removeAll()
        deactivatedAt.removeAll()
    }
}

/// Decoupled hook registered by `AppLockService` at app runtime so Feature Hub & preset
/// controls (which also compile into headless unit tests) can gate disabling App Lock behind
/// Touch ID / macOS password without coupling directly to `AppLockService`.
enum AppLockAuthGate {
    static var requiresAuthentication: () -> Bool = { false }
    static var authorize: (@escaping (Bool) -> Void) -> Void = { $0(true) }
}
