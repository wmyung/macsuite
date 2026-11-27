// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Modifications Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Static identity of the app, shared by UI, notifications and tooling.
enum AppInfo {
    static let name = "MacSuite"
    static let copyright = "© 2026 MacSuite (based on Vorssaint, GPL-3.0-or-later)"
    static let websiteURL = URL(string: "https://github.com/wmyung/macsuite")!
    static let repositoryURL = URL(string: "https://github.com/wmyung/macsuite")!
    static let coffeeURL = URL(string: "https://github.com/wmyung/macsuite")!
    static let discordURL = URL(string: "https://github.com/wmyung/macsuite/discussions")!
    static let socialURL = URL(string: "https://github.com/wmyung/macsuite")!

    /// The bundle version. The fallback only applies to the bare binary
    /// (e.g. `--selftest`), never the shipped app, which reads its Info.plist.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// True for the local "MacSuite (Developer)" build (bundle id ends in `.dev`).
    /// It is never published and never auto-updates; all work is tested here first.
    static var isDeveloperBuild: Bool {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".dev")
    }

    /// True when the current version is a pre-release (e.g. 1.0.0-beta.1 or 1.0.0-rc.1).
    static var isBeta: Bool {
        if isDeveloperBuild && UserDefaults.standard.bool(forKey: DefaultsKey.simulateBetaUI) {
            return true
        }
        let v = version.lowercased()
        return v.contains("-beta") || v.contains("-rc") || v.contains("-alpha")
    }

    /// The git commit a Developer build was compiled from. nil in release builds.
    static var buildCommit: String? {
        Bundle.main.object(forInfoDictionaryKey: "MacSuiteBuildCommit") as? String
    }
}
