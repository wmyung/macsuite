// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum CloudDriveMountTests {
    static func run(_ suite: TestSuite) {
        // 1. Safe ASCII remote names & validation (blocks flag/path injection)
        let id = UUID()
        let remote = CloudDriveMountSupport.makeRemoteName(id: id)
        suite.expect(remote.hasPrefix("gdrive_") && CloudDriveMountSupport.isValidRemoteName(remote),
                     "makeRemoteName creates a valid option-safe ASCII remote identifier")
        suite.expect(!CloudDriveMountSupport.isValidRemoteName("--config")
                     && !CloudDriveMountSupport.isValidRemoteName("bad:name")
                     && !CloudDriveMountSupport.isValidRemoteName("a/b")
                     && !CloudDriveMountSupport.isValidRemoteName(""),
                     "isValidRemoteName rejects flags, colons, slashes, and empty strings")

        // 2. NFC Korean normalization & traversal/flag sanitization
        let nfdKorean = "구글드라이브".decomposedStringWithCanonicalMapping
        let nfcSanitized = CloudDriveMountSupport.sanitizeMountFolderName(nfdKorean)
        suite.expect(nfcSanitized == "구글드라이브".precomposedStringWithCanonicalMapping,
                     "sanitizeMountFolderName normalizes Korean folder names to NFC")
        suite.expect(CloudDriveMountSupport.sanitizeMountFolderName("--evil/../secret:drive") == "evil--secret-drive"
                     || (!CloudDriveMountSupport.sanitizeMountFolderName("--evil/../secret:drive").hasPrefix("-")
                         && !CloudDriveMountSupport.sanitizeMountFolderName("--evil/../secret:drive").contains("..")
                         && !CloudDriveMountSupport.sanitizeMountFolderName("--evil/../secret:drive").contains("/")),
                     "sanitizeMountFolderName strips leading hyphens, dot-dot traversals, and slashes")
        suite.expect(CloudDriveMountSupport.sanitizeMountFolderName("...") == "GoogleDrive",
                     "sanitizeMountFolderName falls back to GoogleDrive when input reduces to empty")

        let unique = CloudDriveMountSupport.uniqueMountFolderName("Work", existingNames: ["work", "Work 2"])
        suite.expect(unique == "Work 3",
                     "uniqueMountFolderName resolves case-insensitive collisions deterministically")

        // 3. Canonical mountpoint containment
        let base = URL(fileURLWithPath: "/Users/test/CloudDrives", isDirectory: true)
        let mp = CloudDriveMountSupport.mountPointURL(forFolderName: "개인 드라이브", baseDirectory: base)
        suite.expect(mp?.path == "/Users/test/CloudDrives/개인 드라이브",
                     "mountPointURL places sanitized Korean folder strictly under ~/CloudDrives")
        suite.expect(CloudDriveMountSupport.mountPointURL(forFolderName: "...", baseDirectory: base) == nil,
                     "mountPointURL rejects folder names that sanitize to empty")

        // 4. Zero-shell rclone nfsmount & config create argument builders
        let cache = URL(fileURLWithPath: "/Users/test/Caches/gdrive", isDirectory: true)
        let mountArgs = CloudDriveMountSupport.nfsmountArguments(
            configPath: "/Users/test/rclone.conf",
            remoteName: remote,
            mountPoint: mp!,
            cacheDir: cache,
            readOnly: true,
            cacheMode: .full,
            sharedWithMe: true,
            teamDriveID: "0A1B2C3D"
        )
        suite.expect(mountArgs != nil
                     && mountArgs?.first == "nfsmount"
                     && mountArgs?.contains("--read-only") == true
                     && mountArgs?.contains("--drive-shared-with-me") == true
                     && mountArgs?.contains("--drive-team-drive") == true
                     && mountArgs?.contains("--vfs-cache-mode") == true
                     && mountArgs?.contains("--no-appledouble") == false,
                     "nfsmountArguments builds exact macOS-supported rclone nfsmount flags without invalid options")
        suite.expect(CloudDriveMountSupport.nfsmountArguments(
            configPath: "/tmp/c", remoteName: "-bad", mountPoint: mp!, cacheDir: cache,
            readOnly: false, cacheMode: .full, sharedWithMe: false, teamDriveID: ""
        ) == nil, "nfsmountArguments rejects invalid remote names")

        let createArgs = CloudDriveMountSupport.configCreateArguments(
            configPath: "/Users/test/rclone.conf",
            remoteName: remote,
            teamDriveID: "0A1B2C3D",
            customClientID: "123.apps.googleusercontent.com"
        )
        suite.expect(createArgs != nil
                     && createArgs?.starts(with: ["config", "create", remote, "drive", "scope=drive"]) == true
                     && createArgs?.contains("team_drive=0A1B2C3D") == true
                     && createArgs?.contains("client_id=123.apps.googleusercontent.com") == true
                     && createArgs?.contains(where: { $0.contains("client_secret") }) == false,
                     "configCreateArguments passes drive/team_drive/client_id cleanly and never puts client_secret in argv")

        // 5. Quota JSON parsing
        let quotaJSON = Data("{\"total\":16106127360,\"used\":5368709120,\"free\":10737418240}".utf8)
        let quota = CloudDriveMountSupport.parseQuotaJSON(quotaJSON)
        suite.expect(quota?.totalBytes == 16_106_127_360
                     && quota?.usedBytes == 5_368_709_120
                     && (quota?.usedFraction ?? 0) > 0.32 && (quota?.usedFraction ?? 0) < 0.34,
                     "parseQuotaJSON extracts Google Drive total/used/free bytes and fraction")
        suite.expect(CloudDriveMountSupport.parseQuotaJSON(Data("not json".utf8)) == nil,
                     "parseQuotaJSON returns nil on invalid JSON")

        // 6. OAuth secret redaction
        let leaky = #"Failed: {"access_token": "ya29.supersecret", "refresh_token": "1//0gSECRET"} Authorization: Bearer abc.def_123 client_secret=TOPSECRET"#
        let redacted = CloudDriveMountSupport.redactSecrets(from: leaky)
        suite.expect(!redacted.contains("ya29.supersecret")
                     && !redacted.contains("1//0gSECRET")
                     && !redacted.contains("abc.def_123")
                     && !redacted.contains("TOPSECRET")
                     && redacted.contains("[REDACTED]"),
                     "redactSecrets strips OAuth access_token, refresh_token, Bearer tokens, and client_secret")

        // 7. Trusted rclone path resolver (prefers managed bin, then Homebrew, never $PATH)
        let managed = URL(fileURLWithPath: "/AppSupport/bin", isDirectory: true)
        let resolvedManaged = CloudDriveMountSupport.resolveRclonePath(
            managedBinDir: managed,
            isExecutable: { $0 == "/AppSupport/bin/rclone" || $0 == "/opt/homebrew/bin/rclone" }
        )
        let resolvedHomebrew = CloudDriveMountSupport.resolveRclonePath(
            managedBinDir: managed,
            isExecutable: { $0 == "/opt/homebrew/bin/rclone" }
        )
        suite.expect(resolvedManaged == "/AppSupport/bin/rclone"
                     && resolvedHomebrew == "/opt/homebrew/bin/rclone",
                     "resolveRclonePath checks managed bin then trusted Homebrew/usr-local paths")

        // 8. Localization & machine-local backup isolation
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.cloudDriveMount(lang)
            suite.expect(!s.pageTitle.isEmpty && !s.accountsSection.isEmpty && !s.addAccountSection.isEmpty,
                         "CloudDriveMountStrings localized cleanly for \(lang.rawValue)")
        }
        suite.expect(SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.cloudDriveAccounts),
                     "cloudDriveAccounts stays machine-local and is never exported in portable backups")
    }
}
