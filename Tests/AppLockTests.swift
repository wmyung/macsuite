// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum AppLockTests {
    static func run(_ suite: TestSuite) {
        // 1. Self-lock & system auth process protection
        suite.expect(!AppLockConfig.isLockable(bundleID: "com.wmyung.macsuite"),
                     "MacSuite itself must never be lockable")
        suite.expect(!AppLockConfig.isLockable(bundleID: "COM.WMYUNG.MACSUITE.DEV"),
                     "MacSuite dev bundle must never be lockable (case-insensitive)")
        suite.expect(!AppLockConfig.isLockable(bundleID: "com.apple.LocalAuthentication.UIAgent"),
                     "LocalAuthentication UIAgent must never be lockable to avoid Touch ID deadlock")
        suite.expect(!AppLockConfig.isLockable(bundleID: "com.apple.SecurityAgent"),
                     "SecurityAgent must never be lockable")
        suite.expect(!AppLockConfig.isLockable(bundleID: "  "),
                     "Blank bundle ID must not be lockable")
        suite.expect(AppLockConfig.isLockable(bundleID: "com.apple.MobileSMS"),
                     "Regular user apps like Messages are lockable")
        suite.expect(AppLockConfig.isAuthSystemAgent(bundleID: "com.apple.LocalAuthentication.UIAgent")
                     && AppLockConfig.isAuthSystemAgent(bundleID: "com.apple.SecurityAgent")
                     && !AppLockConfig.isAuthSystemAgent(bundleID: "com.apple.mail"),
                     "Auth system agents are cleanly distinguished from regular apps")

        // 2. Config upsert, deduplication, sanitization & JSON round-trip
        var cfg = AppLockConfig()
        suite.expect(!cfg.upsertApp(bundleID: "com.wmyung.macsuite", displayName: "MacSuite"),
                     "upsertApp rejects MacSuite itself")
        suite.expect(cfg.upsertApp(bundleID: "com.apple.Mail", displayName: "Mail", appPath: "/System/Applications/Mail.app"),
                     "upsertApp adds valid app")
        suite.expect(cfg.upsertApp(bundleID: "COM.APPLE.MAIL", displayName: "Apple Mail", appPath: nil),
                     "upsertApp updates existing app case-insensitively without duplicates")
        suite.expect(cfg.lockedApps.count == 1
                     && cfg.lockedApps[0].bundleID == "com.apple.mail"
                     && cfg.lockedApps[0].displayName == "Apple Mail"
                     && cfg.lockedApps[0].appPath == "/System/Applications/Mail.app",
                     "upsertApp preserves path and avoids duplicates")

        cfg.relockDelayMinutes = 999
        let encoded = cfg.encode()
        let decoded = AppLockConfig.decode(encoded)
        suite.expect(decoded.relockDelayMinutes == 60
                     && decoded.lockedApps.count == 1
                     && decoded.activeEntry(for: "COM.APPLE.MAIL")?.displayName == "Apple Mail",
                     "AppLockConfig clamps delay minutes and round-trips cleanly")

        // Corrupt JSON fails gracefully to safe defaults
        let fallback = AppLockConfig.decode(Data("not-json".utf8))
        suite.expect(fallback.lockedApps.isEmpty && fallback.relockPolicy == .afterMinutes && fallback.relockDelayMinutes == 5,
                     "AppLockConfig.decode returns safe defaults on invalid data")

        // 3. Session tracker: onQuit, immediatelyOnDeactivate, afterMinutes, auth-agent immunity, lockAll
        var tracker = AppLockSessionTracker()
        var policyCfg = AppLockConfig()
        _ = policyCfg.upsertApp(bundleID: "com.apple.Notes", displayName: "Notes")
        policyCfg.relockPolicy = .afterMinutes
        policyCfg.relockDelayMinutes = 5

        suite.expect(tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 100),
                     "Locked app challenges before first unlock")
        suite.expect(!tracker.shouldChallenge(bundleID: "com.apple.Safari", config: policyCfg, now: 100),
                     "Unlisted app never challenges")

        tracker.markUnlocked(bundleID: "com.apple.Notes", now: 100)
        suite.expect(!tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 120),
                     "Unlocked app does not challenge while active")

        // Transient Touch ID / SecurityAgent activation must NOT start deactivate countdown or re-lock
        tracker.noteDeactivated(bundleID: "com.apple.Notes", newlyActiveBundleID: "com.apple.LocalAuthentication.UIAgent", policy: .immediatelyOnDeactivate, now: 130)
        suite.expect(!tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 131),
                     "Transient auth agent focus must not re-lock unlocked app")

        // Switching to a regular app starts the 5-minute countdown
        tracker.noteDeactivated(bundleID: "com.apple.Notes", newlyActiveBundleID: "com.apple.Safari", policy: .afterMinutes, now: 200)
        suite.expect(!tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 499),
                     "App remains unlocked before delay expires (299s < 300s)")
        suite.expect(tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 500),
                     "App re-locks once background delay expires (300s >= 300s)")

        // Immediate re-lock policy
        policyCfg.relockPolicy = .immediatelyOnDeactivate
        tracker.markUnlocked(bundleID: "com.apple.Notes", now: 600)
        tracker.noteDeactivated(bundleID: "com.apple.Notes", newlyActiveBundleID: "com.apple.Safari", policy: .immediatelyOnDeactivate, now: 605)
        suite.expect(tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 606),
                     "immediatelyOnDeactivate re-locks immediately when switching to another regular app")

        // onQuit policy stays unlocked across deactivation, re-locks on terminate
        policyCfg.relockPolicy = .onQuit
        tracker.markUnlocked(bundleID: "com.apple.Notes", now: 700)
        tracker.noteDeactivated(bundleID: "com.apple.Notes", newlyActiveBundleID: "com.apple.Safari", policy: .onQuit, now: 710)
        suite.expect(!tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 2000),
                     "onQuit keeps app unlocked across deactivation")
        tracker.noteTerminated(bundleID: "com.apple.Notes")
        suite.expect(tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 2001),
                     "onQuit re-locks once app terminates")

        // lockAll clears every unlocked app
        tracker.markUnlocked(bundleID: "com.apple.Notes", now: 3000)
        tracker.lockAll()
        suite.expect(tracker.shouldChallenge(bundleID: "com.apple.Notes", config: policyCfg, now: 3001),
                     "lockAll immediately re-locks all apps")

        // 4. Localization & FeatureCatalog wiring
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.appLock(lang)
            suite.expect(!s.pageTitle.isEmpty && !s.shieldUnlockButton.isEmpty && !s.privacyNote.isEmpty,
                         "AppLockStrings populated for \(lang.rawValue)")
        }
        suite.expect(AppFeature.appLock.group == .tools && !AppFeature.appLock.monitorsPermissionChanges,
                     "AppLock is registered under tools without requiring Accessibility permission")
        suite.expect(GlobalShortcut.appLockNowDefault.modifiers == [.control, .option, .command],
                     "AppLock Lock-All default shortcut uses free Ctrl+Opt+Cmd layer")
    }
}
