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

        // 3. Canonical mountpoint containment & loopback NFS matching (NFC vs NFD Korean)
        let base = URL(fileURLWithPath: "/Users/test/CloudDrives", isDirectory: true)
        let mp = CloudDriveMountSupport.mountPointURL(forFolderName: "개인 드라이브", baseDirectory: base)
        suite.expect(mp?.path == "/Users/test/CloudDrives/개인 드라이브",
                     "mountPointURL places sanitized Korean folder strictly under ~/CloudDrives")
        suite.expect(CloudDriveMountSupport.mountPointURL(forFolderName: "...", baseDirectory: base) == nil,
                     "mountPointURL rejects folder names that sanitize to empty")

        let nfdMntOn = "/Users/test/CloudDrives/" + "개인 드라이브".decomposedStringWithCanonicalMapping
        suite.expect(CloudDriveMountSupport.isLoopbackNFSMount(
            fsType: "nfs", mntFrom: "localhost:/개인 드라이브", mntOn: nfdMntOn, mountsRoot: base.path
        ), "isLoopbackNFSMount matches NFD Korean mount path under NFC mountsRoot")
        suite.expect(CloudDriveMountSupport.isLoopbackNFSMount(
            fsType: "nfs", mntFrom: "127.0.0.1:/drive", mntOn: "/Users/test/CloudDrives/Work", mountsRoot: base.path
        ) && !CloudDriveMountSupport.isLoopbackNFSMount(
            fsType: "nfs", mntFrom: "localhost:/nested", mntOn: "/Users/test/CloudDrives/Work/Nested", mountsRoot: base.path
        ) && !CloudDriveMountSupport.isLoopbackNFSMount(
            fsType: "nfs", mntFrom: "192.168.1.10:/nas", mntOn: "/Users/test/CloudDrives/NAS", mountsRoot: base.path
        ) && !CloudDriveMountSupport.isLoopbackNFSMount(
            fsType: "nfs", mntFrom: "localhost:/other", mntOn: "/Users/test/Other/Mount", mountsRoot: base.path
        ), "isLoopbackNFSMount restricts cleanup strictly to direct-child loopback NFS mounts inside ~/CloudDrives")

        // 3b. Trusted HTTPS download URL, archive entry traversal guard & VFS dirty-write guard
        suite.expect(CloudDriveMountSupport.isTrustedRcloneDownloadURL(URL(string: "https://downloads.rclone.org/v1.76.0/SHA256SUMS")!)
                     && !CloudDriveMountSupport.isTrustedRcloneDownloadURL(URL(string: "http://downloads.rclone.org/v1.76.0/SHA256SUMS")!)
                     && !CloudDriveMountSupport.isTrustedRcloneDownloadURL(URL(string: "https://evil.example/rclone.zip")!),
                     "isTrustedRcloneDownloadURL enforces HTTPS and official host allowlist")
        suite.expect(CloudDriveMountSupport.areRcloneArchiveEntriesSafe(
            ["rclone-v1.76.0-osx-arm64/", "rclone-v1.76.0-osx-arm64/rclone"],
            expectedRootFolder: "rclone-v1.76.0-osx-arm64"
        ) && !CloudDriveMountSupport.areRcloneArchiveEntriesSafe(
            ["rclone-v1.76.0-osx-arm64/../evil"],
            expectedRootFolder: "rclone-v1.76.0-osx-arm64"
        ) && !CloudDriveMountSupport.areRcloneArchiveEntriesSafe(
            ["/etc/passwd"],
            expectedRootFolder: "rclone-v1.76.0-osx-arm64"
        ), "areRcloneArchiveEntriesSafe rejects traversal, absolute, and out-of-root ZIP entries")
        suite.expect(CloudDriveMountSupport.isVFSMetaDirty(Data("{\"Dirty\":true}".utf8))
                     && !CloudDriveMountSupport.isVFSMetaDirty(Data("{\"Dirty\":false}".utf8))
                     && CloudDriveMountSupport.isVFSMetaDirty(Data("corrupt".utf8)),
                     "isVFSMetaDirty detects pending uploads and fails closed on corrupt metadata")

        // 4. Harmless mountpoint artifact sweep whitelist (never matches real user files)
        suite.expect(CloudDriveMountSupport.isHarmlessMountPointArtifact(".DS_Store")
                     && CloudDriveMountSupport.isHarmlessMountPointArtifact(".metadata_never_index")
                     && !CloudDriveMountSupport.isHarmlessMountPointArtifact("report.pdf")
                     && !CloudDriveMountSupport.isHarmlessMountPointArtifact(".env"),
                     "isHarmlessMountPointArtifact only whitelists safe Finder/Spotlight metadata files")

        // 5. Hardened zero-shell rclone nfsmount, config create & config reconnect argument builders
        let cache = URL(fileURLWithPath: "/Users/test/Caches/gdrive", isDirectory: true)
        let nfsCache = URL(fileURLWithPath: "/Users/test/Caches/nfs", isDirectory: true)
        let mountArgs = CloudDriveMountSupport.nfsmountArguments(
            configPath: "/Users/test/rclone.conf",
            remoteName: remote,
            mountPoint: mp!,
            cacheDir: cache,
            readOnly: true,
            cacheMode: .full,
            sharedWithMe: true,
            teamDriveID: "0A1B2C3D",
            nfsCacheDir: nfsCache,
            volumeName: "개인 드라이브"
        )
        suite.expect(mountArgs != nil
                     && mountArgs?.first == "nfsmount"
                     && mountArgs?.contains("--ask-password=false") == true
                     && mountArgs?.contains("--volname") == true
                     && mountArgs?.contains("--nfs-cache-type") == true
                     && mountArgs?.contains("disk") == true
                     && mountArgs?.contains("--nfs-cache-dir") == true
                     && mountArgs?.contains("1000000") == true
                     && mountArgs?.contains("--noappledouble") == true
                     && mountArgs?.contains("--noapplexattr") == true
                     && mountArgs?.contains("--vfs-read-chunk-size") == true
                     && mountArgs?.contains("--read-only") == true
                     && mountArgs?.contains("--drive-shared-with-me") == true
                     && mountArgs?.contains("--drive-team-drive") == true
                     && mountArgs?.contains("--non-interactive") == false,
                     "nfsmountArguments builds hardened macOS rclone nfsmount flags with disk NFS handle cache and valid global flags")
        let requiredMountOpts = ["soft", "intr", "locallocks", "noquota", "timeo=100", "retrans=6", "deadtimeout=30", "mutejukebox"]
        let argsArr = mountArgs ?? []
        let hasAllMacNFSOpts = requiredMountOpts.allSatisfy { opt in
            zip(argsArr, argsArr.dropFirst()).contains { $0.0 == "-o" && $0.1 == opt }
        }
        suite.expect(hasAllMacNFSOpts,
                     "nfsmountArguments passes tuned macOS mount_nfs -o flags (soft/intr/locallocks/noquota/timeo=100/retrans=6/deadtimeout=30/mutejukebox) to suppress KernelEventAgent alerts")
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

        let reconnectArgs = CloudDriveMountSupport.configReconnectArguments(
            configPath: "/Users/test/rclone.conf",
            remoteName: remote
        )
        suite.expect(reconnectArgs != nil
                     && reconnectArgs?.starts(with: ["config", "reconnect", "\(remote):"]) == true
                     && reconnectArgs?.contains("--auto-confirm") == true,
                     "configReconnectArguments builds safe in-place OAuth reconnect flags")

        // 6. Error classification (re-auth vs transient network vs port conflict + secret redaction)
        let expiredErr = CloudDriveMountSupport.classifyRcloneError(
            "oauth2: cannot fetch token: 400 Bad Request {\"error\":\"invalid_grant\",\"access_token\":\"ya29.secret\"}",
            exitCode: 1,
            korean: true
        )
        suite.expect(expiredErr.needsReauth && !expiredErr.isTransientNetwork && !expiredErr.message.contains("ya29.secret"),
                     "classifyRcloneError flags expired Google tokens for re-authentication and redacts secrets")

        let netErr = CloudDriveMountSupport.classifyRcloneError(
            "dial tcp: lookup www.googleapis.com: no such host",
            exitCode: 1,
            korean: false
        )
        suite.expect(!netErr.needsReauth && netErr.isTransientNetwork,
                     "classifyRcloneError marks offline DNS errors as transient network failures for auto-recovery")

        let portErr = CloudDriveMountSupport.classifyRcloneError(
            "listen tcp 127.0.0.1:53682: bind: address already in use",
            exitCode: 1,
            korean: false
        )
        suite.expect(!portErr.needsReauth && portErr.message.contains("53682"),
                     "classifyRcloneError detects OAuth callback port 53682 collisions")

        let ebusyErr = CloudDriveMountSupport.classifyRcloneError(
            "mount: /Users/test/CloudDrives/my-drive failed with 16: failed to mount NFS volume: exit status 16",
            exitCode: 1,
            korean: true
        )
        suite.expect(!ebusyErr.needsReauth && ebusyErr.message.contains("16"),
                     "classifyRcloneError detects macOS NFS EBUSY exit status 16 cleanly")

        let resolvedPrimary = CloudDriveMountSupport.resolveAvailableMountPoint(
            preferredFolderName: "my-drive",
            baseDirectory: base,
            isBlocked: { _ in false }
        )
        let resolvedFallback = CloudDriveMountSupport.resolveAvailableMountPoint(
            preferredFolderName: "my-drive",
            baseDirectory: base,
            isBlocked: { $0.lastPathComponent == "my-drive" }
        )
        suite.expect(resolvedPrimary?.url.lastPathComponent == "my-drive"
                     && resolvedPrimary?.usedFallback == false
                     && resolvedFallback?.url.lastPathComponent == "my-drive (2)"
                     && resolvedFallback?.usedFallback == true,
                     "resolveAvailableMountPoint falls back cleanly when primary path is kernel-wedged")

        let longName = String(repeating: "a", count: 64)
        let resolvedLongFallback = CloudDriveMountSupport.resolveAvailableMountPoint(
            preferredFolderName: longName,
            baseDirectory: base,
            isBlocked: { $0.lastPathComponent == longName }
        )
        suite.expect(resolvedLongFallback != nil
                     && resolvedLongFallback?.usedFallback == true
                     && resolvedLongFallback?.url.lastPathComponent != longName
                     && resolvedLongFallback?.url.lastPathComponent.hasSuffix(" (2)") == true,
                     "resolveAvailableMountPoint truncates 64-char names cleanly to make room for fallback suffix")

        let cmdDrive2 = "/opt/homebrew/bin/rclone nfsmount gdrive_1: /Users/test/CloudDrives/Drive (2) --config /cfg/rclone.conf"
        let cmdDrive1 = "/opt/homebrew/bin/rclone nfsmount gdrive_1: /Users/test/CloudDrives/Drive --config /cfg/rclone.conf"
        suite.expect(CloudDriveMountSupport.commandLineMatchesRcloneNFSMount(cmdDrive1, configPath: "/cfg/rclone.conf", mountPointPath: "/Users/test/CloudDrives/Drive")
                     && !CloudDriveMountSupport.commandLineMatchesRcloneNFSMount(cmdDrive2, configPath: "/cfg/rclone.conf", mountPointPath: "/Users/test/CloudDrives/Drive"),
                     "commandLineMatchesRcloneNFSMount enforces exact path boundaries so Drive never matches Drive (2)")

        // 7. Verified rclone release version & SHA256SUMS parsing
        suite.expect(CloudDriveMountSupport.parseRcloneVersionText("rclone v1.76.0\n") == "v1.76.0"
                     && CloudDriveMountSupport.parseRcloneVersionText("rclone ../evil") == nil,
                     "parseRcloneVersionText strictly validates semantic vX.Y.Z release strings")

        let sums = """
        aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff66667777888899990000  rclone-v1.76.0-osx-amd64.zip
        e72dc90b70f4947a7b72b61bde4a4fbba5777b2874fb448951ffdde67ebd0ab7  rclone-v1.76.0-osx-arm64.zip
        """
        suite.expect(
            CloudDriveMountSupport.parseRcloneSHA256Sums(sums, filename: "rclone-v1.76.0-osx-arm64.zip")
                == "e72dc90b70f4947a7b72b61bde4a4fbba5777b2874fb448951ffdde67ebd0ab7"
            && CloudDriveMountSupport.parseRcloneSHA256Sums(sums, filename: "missing.zip") == nil,
            "parseRcloneSHA256Sums extracts exact 64-hex SHA-256 digest for target archive"
        )

        suite.expect(CloudDriveMountSupport.reconnectBackoffSeconds(attempt: 1) == 3.0
                     && CloudDriveMountSupport.reconnectBackoffSeconds(attempt: 2) == 8.0
                     && CloudDriveMountSupport.reconnectBackoffSeconds(attempt: 3) == 20.0,
                     "reconnectBackoffSeconds follows bounded 3s -> 8s -> 20s escalation")

        // 8. Quota JSON parsing
        let quotaJSON = Data("{\"total\":16106127360,\"used\":5368709120,\"free\":10737418240}".utf8)
        let quota = CloudDriveMountSupport.parseQuotaJSON(quotaJSON)
        suite.expect(quota?.totalBytes == 16_106_127_360
                     && quota?.usedBytes == 5_368_709_120
                     && (quota?.usedFraction ?? 0) > 0.32 && (quota?.usedFraction ?? 0) < 0.34,
                     "parseQuotaJSON extracts Google Drive total/used/free bytes and fraction")
        suite.expect(CloudDriveMountSupport.parseQuotaJSON(Data("not json".utf8)) == nil,
                     "parseQuotaJSON returns nil on invalid JSON")

        // 9. OAuth secret redaction (JSON, =, :, Bearer, URL query)
        let leaky = #"Failed: {"access_token": "ya29.supersecret", "token": "JSONTOKEN99", 'client_secret': 'SINGLEKEYSECRET', "refresh_token": "1//0gSECRET"} Authorization: Bearer abc.def_123 client_secret: "QUOTEDSECRET" token='SINGLEQUOTED' https://example.test/cb?code=AUTHCODE123&state=ok"#
        let redacted = CloudDriveMountSupport.redactSecrets(from: leaky)
        suite.expect(!redacted.contains("ya29.supersecret")
                     && !redacted.contains("JSONTOKEN99")
                     && !redacted.contains("SINGLEKEYSECRET")
                     && !redacted.contains("1//0gSECRET")
                     && !redacted.contains("abc.def_123")
                     && !redacted.contains("QUOTEDSECRET")
                     && !redacted.contains("SINGLEQUOTED")
                     && !redacted.contains("AUTHCODE123")
                     && redacted.contains("[REDACTED]"),
                     "redactSecrets strips OAuth JSON, quoted/single-quoted key:value, Bearer tokens, and query codes")

        // 10. Trusted rclone path resolver (prefers managed bin, then Homebrew/usr-local/opt-local/user-local)
        let managed = URL(fileURLWithPath: "/AppSupport/bin", isDirectory: true)
        let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)
        let resolvedManaged = CloudDriveMountSupport.resolveRclonePath(
            managedBinDir: managed,
            homeDirectory: home,
            isExecutable: { $0 == "/AppSupport/bin/rclone" || $0 == "/opt/homebrew/bin/rclone" }
        )
        let resolvedLocal = CloudDriveMountSupport.resolveRclonePath(
            managedBinDir: managed,
            homeDirectory: home,
            isExecutable: { $0 == "/Users/test/.local/bin/rclone" }
        )
        suite.expect(resolvedManaged == "/AppSupport/bin/rclone"
                     && resolvedLocal == "/Users/test/.local/bin/rclone",
                     "resolveRclonePath checks managed bin then trusted Homebrew/usr-local/user-local paths")

        // 11. Desktop shortcut safety guards (only direct children inside ~/CloudDrives/)
        let desktopDir = URL(fileURLWithPath: "/Users/test/Desktop", isDirectory: true)
        let safeMP = URL(fileURLWithPath: "/Users/test/CloudDrives/my-drive", isDirectory: true)
        let desktopLink = CloudDriveMountSupport.desktopShortcutURL(forMountPoint: safeMP, desktopDirectory: desktopDir)
        suite.expect(desktopLink?.path == "/Users/test/Desktop/my-drive",
                     "desktopShortcutURL computes ~/Desktop/<mountFolderName>")
        suite.expect(CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Users/test/CloudDrives/my-drive", mountsRoot: "/Users/test/CloudDrives")
                     && CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Users/test/CloudDrives/my-drive (2)", mountsRoot: "/Users/test/CloudDrives")
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Users/test/CloudDrives", mountsRoot: "/Users/test/CloudDrives")
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Users/test/CloudDrives/a/b", mountsRoot: "/Users/test/CloudDrives")
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Users/test/CloudDrives/../Documents/secret", mountsRoot: "/Users/test/CloudDrives")
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Users/test/Desktop/important", mountsRoot: "/Users/test/CloudDrives")
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("relative/path", mountsRoot: "/Users/test/CloudDrives"),
                     "isSafeDesktopShortcutTarget accepts only direct children of mountsRoot and rejects traversal/outside paths")

        // 12. Multi-protocol support (Official Google Drive, native SMB, SFTP, WebDAV, S3/Cloudflare R2, legacy decode)
        suite.expect(CloudDriveMountSupport.parseOfficialGoogleDriveLabel(folderName: "GoogleDrive-wmresearchagent@gmail.com") == "wmresearchagent@gmail.com"
                     && CloudDriveMountSupport.parseOfficialGoogleDriveLabel(folderName: "GoogleDrive-") == "Google Drive"
                     && CloudDriveMountSupport.parseOfficialGoogleDriveLabel(folderName: "Dropbox") == nil,
                     "parseOfficialGoogleDriveLabel extracts email label from Apple CloudStorage GoogleDrive folders")

        let legacyJSON = Data("""
        {"id":"11111111-1111-1111-1111-111111111111","remoteName":"gdrive_1111111111","displayName":"Legacy","mountFolderName":"Legacy","readOnly":false,"cacheMode":"full","autoMount":true,"sharedWithMe":false,"teamDriveID":"","createdAt":0}
        """.utf8)
        let decodedLegacy = try? JSONDecoder().decode(CloudDriveAccount.self, from: legacyJSON)
        suite.expect(decodedLegacy?.provider == .googleDrive && decodedLegacy?.remoteSubpath == "" && decodedLegacy?.smbHost == "",
                     "CloudDriveAccount decodes legacy v1.8.x JSON cleanly defaulting provider to .googleDrive")

        let smbURL = CloudDriveMountSupport.buildSMBURL(host: "100.64.0.10", share: "Mac Data", username: "alice")
        suite.expect(smbURL?.absoluteString == "smb://alice@100.64.0.10/Mac%20Data"
                     && CloudDriveMountSupport.buildSMBURL(host: "-bad", share: "s", username: "") == nil
                     && CloudDriveMountSupport.buildSMBURL(host: "100.64.0.10", share: "../etc", username: "") == nil
                     && CloudDriveMountSupport.buildSMBURL(host: "100.64.0.10", share: "Data", username: "user:pass") == nil,
                     "buildSMBURL builds percent-encoded smb:// URLs and rejects flags, traversal, and embedded passwords")

        suite.expect(CloudDriveMountSupport.validateWebDAVURL("https://nas.example.com:5006/dav") != nil
                     && CloudDriveMountSupport.validateWebDAVURL("http://100.64.0.10:5005") != nil
                     && CloudDriveMountSupport.validateWebDAVURL("http://192.168.1.50:5005") != nil
                     && CloudDriveMountSupport.validateWebDAVURL("http://public.example.com/dav") == nil
                     && CloudDriveMountSupport.validateWebDAVURL("https://user:secret@nas.example.com/dav") == nil,
                     "validateWebDAVURL enforces HTTPS on public hosts, allows Tailscale/LAN HTTP, and blocks embedded credentials")

        let r2Endpoint = CloudDriveMountSupport.validateS3EndpointURL("abc123.r2.cloudflarestorage.com", provider: .cloudflare)
        suite.expect(r2Endpoint == "https://abc123.r2.cloudflarestorage.com"
                     && CloudDriveMountSupport.validateS3EndpointURL("", provider: .aws) == ""
                     && CloudDriveMountSupport.validateS3EndpointURL("", provider: .cloudflare) == nil,
                     "validateS3EndpointURL normalizes Cloudflare R2 HTTPS endpoints and validates provider requirements")

        let sftpArgs = CloudDriveMountSupport.configCreateSFTPArguments(
            configPath: "/Users/test/rclone.conf", remoteName: "sftp_1234567890",
            host: "100.64.0.20", port: 22, username: "ubuntu", keyFilePath: "~/.ssh/id_ed25519"
        )
        suite.expect(sftpArgs != nil
                     && sftpArgs?.contains("sftp") == true
                     && sftpArgs?.contains("host=100.64.0.20") == true
                     && sftpArgs?.contains("user=ubuntu") == true
                     && sftpArgs?.contains(where: { $0.hasPrefix("pass=") }) == false,
                     "configCreateSFTPArguments builds non-interactive SFTP args with zero passwords in argv")

        let webdavArgs = CloudDriveMountSupport.configCreateWebDAVArguments(
            configPath: "/Users/test/rclone.conf", remoteName: "webdav_1234567890",
            url: "https://nas.example.com:5006", vendor: .nextcloud, username: "alice"
        )
        suite.expect(webdavArgs != nil
                     && webdavArgs?.contains("webdav") == true
                     && webdavArgs?.contains("vendor=nextcloud") == true
                     && webdavArgs?.contains(where: { $0.hasPrefix("pass=") }) == false,
                     "configCreateWebDAVArguments builds non-interactive WebDAV args with zero passwords in argv")

        let r2Args = CloudDriveMountSupport.configCreateS3Arguments(
            configPath: "/Users/test/rclone.conf", remoteName: "s3_1234567890",
            provider: .cloudflare, endpoint: "https://abc123.r2.cloudflarestorage.com", region: ""
        )
        suite.expect(r2Args != nil
                     && r2Args?.contains("provider=Cloudflare") == true
                     && r2Args?.contains("region=auto") == true
                     && r2Args?.contains("no_check_bucket=true") == true
                     && r2Args?.contains(where: { $0.contains("secret_access_key") || $0.contains("access_key_id") }) == false,
                     "configCreateS3Arguments configures Cloudflare R2 with auto region, no_check_bucket, and zero keys in argv")

        let r2MountArgs = CloudDriveMountSupport.nfsmountArguments(
            configPath: "/Users/test/rclone.conf", remoteName: "s3_1234567890",
            mountPoint: mp!, cacheDir: cache, readOnly: false, cacheMode: .full,
            sharedWithMe: false, teamDriveID: "", nfsCacheDir: nfsCache,
            volumeName: "R2Bucket", provider: .s3, remoteSubpath: "my-bucket"
        )
        suite.expect(r2MountArgs != nil
                     && r2MountArgs?.contains("s3_1234567890:my-bucket") == true
                     && r2MountArgs?.contains("--drive-chunk-size") == false
                     && CloudDriveMountSupport.nfsmountArguments(
                        configPath: "/tmp/c", remoteName: "smb_1234567890",
                        mountPoint: mp!, cacheDir: cache, readOnly: false, cacheMode: .full,
                        sharedWithMe: false, teamDriveID: "", provider: .smb
                     ) == nil,
                     "nfsmountArguments targets S3 bucket subpaths cleanly without Google-only flags and rejects native SMB")

        suite.expect(CloudDriveMountSupport.isMacSuiteRemoteExport("localhost:sftp_1234567890")
                     && CloudDriveMountSupport.isMacSuiteRemoteExport("127.0.0.1:/webdav_abcdef1234")
                     && CloudDriveMountSupport.isMacSuiteRemoteExport("[::1]:s3_1234567890/my-bucket")
                     && !CloudDriveMountSupport.isMacSuiteRemoteExport("localhost:my_s3_bucket")
                     && !CloudDriveMountSupport.isMacSuiteRemoteExport("localhost:S3_ABCDEF1234")
                     && !CloudDriveMountSupport.isMacSuiteRemoteExport("localhost:s3_short")
                     && !CloudDriveMountSupport.isMacSuiteRemoteExport("10.0.0.5:s3_1234567890")
                     && !CloudDriveMountSupport.isMacSuiteRemoteExport("localhost:other_mount"),
                     "isMacSuiteRemoteExport strictly matches loopback MacSuite 10-hex remote exports only")

        let s3Leaky = #"Error: secret_access_key="SUPERSECRET99" access_key_id=AKIA12345 smb://alice:MYPASS@100.64.0.10/Data"#
        let s3Redacted = CloudDriveMountSupport.redactSecrets(from: s3Leaky)
        suite.expect(!s3Redacted.contains("SUPERSECRET99")
                     && !s3Redacted.contains("AKIA12345")
                     && !s3Redacted.contains("MYPASS"),
                     "redactSecrets strips S3 keys and SMB inline passwords")

        // 12b. Security & validation hardening (known_hosts, URL query/fragment rejection, OAuth resolution, subpath validation, SMB Desktop shortcut safety)
        let cfgPath = "/Users/test/rclone.conf"
        let mountsRootPath = "/Users/test/CloudDrives"
        let sftpArgsCheck = CloudDriveMountSupport.configCreateSFTPArguments(
            configPath: cfgPath, remoteName: "sftp_abc1234567", host: "100.64.0.20", port: 22, username: "ubuntu", keyFilePath: "~/.ssh/id_ed25519"
        )
        suite.expect(sftpArgsCheck?.contains("known_hosts_file=~/.ssh/known_hosts") == true,
                     "configCreateSFTPArguments enforces OpenSSH known_hosts_file verification")
        let sftpMountArgs = CloudDriveMountSupport.nfsmountArguments(
            configPath: cfgPath, remoteName: "sftp_abc1234567",
            mountPoint: mp!, cacheDir: cache, readOnly: false, cacheMode: .full,
            sharedWithMe: false, teamDriveID: "", provider: .sftp, remoteSubpath: "/home/ubuntu"
        )
        suite.expect(sftpMountArgs?.contains("--sftp-known-hosts-file") == true
                     && sftpMountArgs?.contains("~/.ssh/known_hosts") == true
                     && sftpMountArgs?[1] == "sftp_abc1234567:/home/ubuntu",
                     "nfsmountArguments enforces --sftp-known-hosts-file and preserves SFTP remote subpath")
        suite.expect(CloudDriveMountSupport.classifyRcloneError("knownhosts: key is unknown", exitCode: 1, korean: true).message.contains("known_hosts"),
                     "classifyRcloneError surfaces actionable host-key guidance on known_hosts failures")

        suite.expect(CloudDriveMountSupport.validateWebDAVURL("https://nas.example.com/dav?token=secret123") == nil
                     && CloudDriveMountSupport.validateWebDAVURL("https://nas.example.com/dav#frag") == nil
                     && CloudDriveMountSupport.validateS3EndpointURL("https://acct.r2.cloudflarestorage.com?key=secret", provider: .cloudflare) == nil,
                     "validateWebDAVURL and validateS3EndpointURL reject query strings and fragments to prevent argv token leaks")

        suite.expect(CloudDriveMountSupport.resolveGoogleOAuthCredentials(explicitID: "", explicitSecret: "", savedID: "id1.apps", savedSecret: "sec1")
                     == .resolved(clientID: "id1.apps", clientSecret: "sec1")
                     && CloudDriveMountSupport.resolveGoogleOAuthCredentials(explicitID: "id1.apps", explicitSecret: "", savedID: "id1.apps", savedSecret: "sec1")
                     == .resolved(clientID: "id1.apps", clientSecret: "sec1")
                     && CloudDriveMountSupport.resolveGoogleOAuthCredentials(explicitID: "other.apps", explicitSecret: "", savedID: "id1.apps", savedSecret: "sec1")
                     == .missingMatchingSecret
                     && CloudDriveMountSupport.resolveGoogleOAuthCredentials(explicitID: "", explicitSecret: "orphanSec", savedID: "", savedSecret: nil)
                     == .missingClientID
                     && CloudDriveMountSupport.resolveGoogleOAuthCredentials(explicitID: "", explicitSecret: "", savedID: "id1.apps", savedSecret: nil)
                     == .missingMatchingSecret,
                     "resolveGoogleOAuthCredentials reuses saved Keychain secret when UI pre-fills saved ID and rejects partial mismatched credentials")

        suite.expect(CloudDriveMountSupport.validateOptionalRemoteSubpath("", preserveLeadingSlash: false) == ""
                     && CloudDriveMountSupport.validateOptionalRemoteSubpath("/home/ubuntu", preserveLeadingSlash: true) == "/home/ubuntu"
                     && CloudDriveMountSupport.validateOptionalRemoteSubpath("../etc/passwd", preserveLeadingSlash: true) == nil
                     && CloudDriveMountSupport.validateOptionalRemoteSubpath("bucket:evil", preserveLeadingSlash: false) == nil
                     && CloudDriveMountSupport.nfsmountArguments(
                        configPath: cfgPath, remoteName: "s3_abc1234567",
                        mountPoint: mp!, cacheDir: cache, readOnly: false, cacheMode: .full,
                        sharedWithMe: false, teamDriveID: "", provider: .s3, remoteSubpath: "../escape"
                     ) == nil,
                     "validateOptionalRemoteSubpath rejects invalid non-empty paths instead of silently coercing to root")

        suite.expect(CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Volumes/MacProData", mountsRoot: mountsRootPath)
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Volumes", mountsRoot: mountsRootPath)
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Volumes/MacProData/nested", mountsRoot: mountsRootPath)
                     && !CloudDriveMountSupport.isSafeDesktopShortcutTarget("/Volumes/../etc", mountsRoot: mountsRootPath),
                     "isSafeDesktopShortcutTarget safely allows direct /Volumes/<share> SMB targets while blocking escapes")

        // 13. Single-Item Keychain Vault round-trip, secret CRUD, and legacy merge semantics
        var vault = CloudDriveSecretVault()
        suite.expect(vault.isEmpty, "fresh CloudDriveSecretVault is empty")
        vault.configPassphrase = "pass-primary"
        vault.globalGoogleClientSecret = "gsec-primary"
        vault.setCustomClientSecret("csec-1", forRemote: "gdrive_1")
        vault.setRemoteSecret("obs-pass", key: "pass", forRemote: "sftp_1")
        vault.setRemoteSecret("ak-1", key: "access_key_id", forRemote: "s3_1")
        vault.setRemoteSecret("sk-1", key: "secret_access_key", forRemote: "s3_1")
        suite.expect(!vault.isEmpty
                     && vault.customClientSecret(forRemote: "gdrive_1") == "csec-1"
                     && vault.remoteSecret(key: "pass", forRemote: "sftp_1") == "obs-pass"
                     && vault.remoteSecret(key: "access_key_id", forRemote: "s3_1") == "ak-1"
                     && vault.remoteSecret(key: "secret_access_key", forRemote: "s3_1") == "sk-1",
                     "CloudDriveSecretVault stores and retrieves all CloudDrive secret categories")

        let encodedVault = vault.encode()
        let decodedVault = encodedVault.flatMap(CloudDriveSecretVault.decode)
        suite.expect(decodedVault == vault, "CloudDriveSecretVault JSON round-trip preserves all secrets")

        // Legacy merge must fill missing keys WITHOUT overwriting existing vault entries
        var legacy = CloudDriveSecretVault()
        legacy.configPassphrase = "pass-old-should-not-overwrite"
        legacy.globalGoogleClientSecret = "gsec-old-should-not-overwrite"
        legacy.setCustomClientSecret("csec-2", forRemote: "gdrive_2")
        legacy.setRemoteSecret("obs-webdav", key: "pass", forRemote: "webdav_1")
        let changed = vault.mergeMissing(from: legacy)
        suite.expect(changed
                     && vault.configPassphrase == "pass-primary"
                     && vault.globalGoogleClientSecret == "gsec-primary"
                     && vault.customClientSecret(forRemote: "gdrive_2") == "csec-2"
                     && vault.remoteSecret(key: "pass", forRemote: "webdav_1") == "obs-webdav",
                     "CloudDriveSecretVault.mergeMissing fills absent legacy entries while preserving existing vault values")
        suite.expect(!vault.mergeMissing(from: legacy),
                     "CloudDriveSecretVault.mergeMissing is idempotent when all legacy entries are already present")

        // Deletable legacy check MUST skip conflicting legacy credentials and ONLY list exact matches
        let deletable = vault.deletableLegacyAccounts(
            from: legacy,
            passphraseAccount: "rclone-config-passphrase",
            globalGoogleAccount: "global-google-oauth-client-secret"
        )
        suite.expect(!deletable.contains("rclone-config-passphrase")
                     && !deletable.contains("global-google-oauth-client-secret")
                     && deletable.contains("client-secret-gdrive_2")
                     && deletable.contains("remote-webdav_1-pass"),
                     "deletableLegacyAccounts preserves conflicting legacy credentials and only deletes verified identical entries")

        vault.removeAllSecrets(forRemote: "s3_1")
        suite.expect(vault.remoteSecret(key: "access_key_id", forRemote: "s3_1") == nil
                     && vault.remoteSecret(key: "secret_access_key", forRemote: "s3_1") == nil
                     && vault.remoteSecret(key: "pass", forRemote: "sftp_1") == "obs-pass",
                     "CloudDriveSecretVault.removeAllSecrets removes only the target remote's secrets")

        // 14. Localization & machine-local backup isolation
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.cloudDriveMount(lang)
            suite.expect(!s.pageTitle.isEmpty && !s.accountsSection.isEmpty && !s.addAccountSection.isEmpty,
                         "CloudDriveMountStrings localized cleanly for \(lang.rawValue)")
        }
        suite.expect(SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.cloudDriveAccounts)
                     && SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.cloudDriveHasGoogleClientSecret),
                     "cloudDriveAccounts and cloudDriveHasGoogleClientSecret stay machine-local and are never exported in portable backups")
    }
}
