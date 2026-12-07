// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum CloudDriveCacheMode: String, CaseIterable, Identifiable, Codable {
    case full
    case writes
    case minimal

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .full: return korean ? "전체 캐시 (권장 · 최대 호환)" : "Full Cache (Recommended)"
        case .writes: return korean ? "쓰기 캐시 (균형)" : "Writes Cache (Balanced)"
        case .minimal: return korean ? "최소 캐시 (디스크 절약)" : "Minimal Cache (Low Disk)"
        }
    }
}

struct CloudDriveAccount: Identifiable, Codable, Equatable {
    let id: UUID
    /// Deterministic safe ASCII rclone remote name (`gdrive_<10hex>`).
    let remoteName: String
    /// User-chosen display label (NFC-normalized).
    var displayName: String
    /// Sanitized local folder name inside `~/CloudDrives/`.
    var mountFolderName: String
    var readOnly: Bool
    var cacheMode: CloudDriveCacheMode
    var autoMount: Bool
    var sharedWithMe: Bool
    var teamDriveID: String
    let createdAt: Date
}

struct CloudDriveQuota: Equatable {
    let totalBytes: UInt64?
    let usedBytes: UInt64?
    let freeBytes: UInt64?

    var usedFraction: Double? {
        guard let t = totalBytes, t > 0, let u = usedBytes else { return nil }
        return min(1.0, max(0.0, Double(u) / Double(t)))
    }

    func summary(korean: Bool) -> String {
        let fmt: (UInt64) -> String = { b in
            ByteCountFormatter.string(fromByteCount: Int64(min(b, UInt64(Int64.max))), countStyle: .file)
        }
        if let u = usedBytes, let t = totalBytes, t > 0 {
            return korean ? "\(fmt(u)) / \(fmt(t)) 사용 중" : "\(fmt(u)) / \(fmt(t)) used"
        }
        if let u = usedBytes {
            return korean ? "\(fmt(u)) 사용 중" : "\(fmt(u)) used"
        }
        return ""
    }
}

enum CloudDriveConnectionState: Equatable {
    case disconnected
    case connecting
    case reconnecting(attempt: Int, maxAttempts: Int)
    case connected
    case unmounting
    case error(String, needsReauth: Bool = false)

    var isMounted: Bool { self == .connected }

    var isBusy: Bool {
        switch self {
        case .connecting, .reconnecting, .unmounting:
            return true
        default:
            return false
        }
    }
}

struct CloudDriveClassifiedError: Equatable {
    let message: String
    let needsReauth: Bool
    let isTransientNetwork: Bool
    let isMountPointBusy: Bool

    init(message: String, needsReauth: Bool, isTransientNetwork: Bool, isMountPointBusy: Bool = false) {
        self.message = message
        self.needsReauth = needsReauth
        self.isTransientNetwork = isTransientNetwork
        self.isMountPointBusy = isMountPointBusy
    }
}

/// Pure, unit-testable path sanitization, rclone argument building, error classification,
/// SHA-256 verification parsing, quota JSON parsing, and OAuth secret redaction for MacSuite's
/// RaiDrive-style multi-account Google Drive mounter.
enum CloudDriveMountSupport {
    static let defaultMountsFolderName = "CloudDrives"
    static let maxFolderNameLength = 64
    static let vfsCacheMaxSize = "4G"
    static let nfsCacheHandleLimit = "1000000"
    static let maxAutoReconnectAttempts = 3
    static let stableConnectionResetSeconds: TimeInterval = 60.0
    static let ebusyBlockExpirySeconds: TimeInterval = 60.0

    /// Trusted PATH guaranteeing `/sbin/mount_nfs` & `/sbin/umount` resolve even when launched from LaunchServices.
    static let safeCLIPath = "/sbin:/usr/sbin:/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"

    /// Resolves `rclone` strictly from trusted absolute locations (never untrusted `$PATH`).
    static func resolveRclonePath(
        managedBinDir: URL? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        var candidates: [String] = []
        if let managed = managedBinDir {
            candidates.append(managed.appendingPathComponent("rclone").path)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/rclone",
            "/usr/local/bin/rclone",
            "/opt/local/bin/rclone",
            homeDirectory.appendingPathComponent(".local/bin/rclone").path,
        ])
        return candidates.first(where: isExecutable)
    }

    /// Generates a safe, option-injection-proof ASCII rclone remote identifier.
    static func makeRemoteName(id: UUID) -> String {
        let hex = id.uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10)
        return "gdrive_\(hex)"
    }

    /// Validates that a remote name contains only safe ASCII alphanumerics/underscores
    /// and never begins with `-` or contains `:` / `/`.
    static func isValidRemoteName(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 40,
              !raw.hasPrefix("-"),
              let first = raw.unicodeScalars.first,
              CharacterSet.letters.contains(first) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        return raw.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// NFC-normalizes Korean/Unicode drive names and strips traversal, option-flag, and illegal characters.
    static func sanitizeMountFolderName(_ raw: String, fallback: String = "GoogleDrive") -> String {
        var name = raw.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading dots/hyphens so folder names are visible in Finder and never look like CLI flags.
        while name.hasPrefix(".") || name.hasPrefix("-") {
            name.removeFirst()
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while name.contains("..") {
            name = name.replacingOccurrences(of: "..", with: "")
        }
        // Strip ASCII control characters.
        name = String(name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count > maxFolderNameLength {
            name = String(name.prefix(maxFolderNameLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return name.isEmpty ? fallback : name
    }

    /// Ensures a unique folder name among existing accounts (case-insensitive NFC comparison).
    static func uniqueMountFolderName(_ desired: String, existingNames: Set<String>) -> String {
        let base = sanitizeMountFolderName(desired)
        let lowerExisting = Set(existingNames.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
        if !lowerExisting.contains(base.lowercased()) {
            return base
        }
        for idx in 2...999 {
            let candidate = "\(base) \(idx)"
            if !lowerExisting.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return "\(base)-\(UUID().uuidString.prefix(4))"
    }

    /// Validates that a sanitized team drive ID contains only safe Google Drive ID characters.
    static func sanitizeTeamDriveID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else { return "" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return "" }
        return String(trimmed.prefix(80))
    }

    /// Computes a canonical NFC mountpoint strictly inside `baseDirectory` (rejecting any escape).
    static func mountPointURL(forFolderName folderName: String, baseDirectory: URL) -> URL? {
        let safe = sanitizeMountFolderName(folderName, fallback: "")
        guard !safe.isEmpty, !safe.contains("/") else { return nil }
        let canonicalBase = canonicalNormalizedPath(baseDirectory.path)
        let prefix = canonicalBase.hasSuffix("/") ? canonicalBase : canonicalBase + "/"
        let candidate = baseDirectory.appendingPathComponent(safe, isDirectory: true).standardizedFileURL
        let canonicalCandidate = canonicalNormalizedPath(candidate.path)
        guard canonicalCandidate.hasPrefix(prefix) else { return nil }
        return candidate
    }

    /// Deterministic sibling fallback folder names (`<base> (2)` ... `<base> (16)`),
    /// reserving 5 chars for suffix so 64-char names never collapse back onto primary.
    static func fallbackFolderNames(for preferredFolderName: String) -> [String] {
        let fullBase = sanitizeMountFolderName(preferredFolderName)
        let maxBaseLen = max(1, maxFolderNameLength - 5)
        let truncatedBase = String(fullBase.prefix(maxBaseLen)).trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = truncatedBase.isEmpty ? "GoogleDrive" : truncatedBase
        return (2...16).map { "\(safeBase) (\($0))" }
    }

    /// Selects the preferred mountpoint when unmounted, or a clean sibling fallback (`<name> (2)`, ...)
    /// when a prior crash left the preferred path kernel-wedged in macOS NFS (`EBUSY` / exit status 16).
    static func resolveAvailableMountPoint(
        preferredFolderName: String,
        baseDirectory: URL,
        isBlocked: (URL) -> Bool
    ) -> (url: URL, usedFallback: Bool)? {
        guard let primary = mountPointURL(forFolderName: preferredFolderName, baseDirectory: baseDirectory) else {
            return nil
        }
        if !isBlocked(primary) {
            return (primary, false)
        }
        for candidateName in fallbackFolderNames(for: preferredFolderName) {
            if let candidate = mountPointURL(forFolderName: candidateName, baseDirectory: baseDirectory),
               !isBlocked(candidate) {
                return (candidate, true)
            }
        }
        return nil
    }

    /// Verifies an untruncated `ps -ww` command line belongs strictly to an `rclone nfsmount`
    /// instance using `configPath` and targeting `mountPointPath` as an exact path (even with spaces like `Drive (2)`).
    static func commandLineMatchesRcloneNFSMount(
        _ cmdLine: String,
        configPath: String,
        mountPointPath: String
    ) -> Bool {
        guard cmdLine.contains("rclone"),
              cmdLine.contains(" nfsmount ") else {
            return false
        }
        let variants = Set([mountPointPath, canonicalNormalizedPath(mountPointPath)])
        for path in variants {
            if cmdLine.contains(" \(path) --config \(configPath)") {
                return true
            }
        }
        return false
    }

    /// Normalizes a filesystem path to NFC standardized form (resolving `/var` -> `/private/var` etc. when possible)
    /// so macOS `getfsstat` NFD/NFC Korean paths compare reliably without touching hung mountpoints.
    static func canonicalNormalizedPath(_ rawPath: String) -> String {
        var path = URL(fileURLWithPath: rawPath).standardizedFileURL.path.precomposedStringWithCanonicalMapping
        if path.hasPrefix("/var/") {
            path = "/private" + path
        } else if path.hasPrefix("/tmp/") {
            path = "/private" + path
        }
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// Returns true for harmless Finder/Spotlight metadata files that can safely be swept from an unmounted
    /// mountpoint directory before `rclone nfsmount` runs (never matches real user documents).
    static func isHarmlessMountPointArtifact(_ fileName: String) -> Bool {
        switch fileName {
        case ".DS_Store", ".metadata_never_index", ".localized":
            return true
        default:
            return false
        }
    }

    /// Identifies a MacSuite loopback NFS mount that is a DIRECT child of `mountsRoot`
    /// (rejecting nested subpaths and non-loopback mounts) without touching VFS.
    static func isLoopbackNFSMount(
        fsType: String,
        mntFrom: String,
        mntOn: String,
        mountsRoot: String
    ) -> Bool {
        guard fsType == "nfs" else { return false }
        let loopbackFrom = mntFrom.hasPrefix("localhost:")
            || mntFrom.hasPrefix("127.0.0.1:")
            || mntFrom.hasPrefix("[::1]:")
        guard loopbackFrom else { return false }
        let rootNorm = canonicalNormalizedPath(mountsRoot)
        let prefix = rootNorm.hasSuffix("/") ? rootNorm : rootNorm + "/"
        let onNorm = canonicalNormalizedPath(mntOn)
        guard onNorm.hasPrefix(prefix) else { return false }
        let remainder = onNorm.dropFirst(prefix.count)
        return !remainder.isEmpty && !remainder.contains("/")
    }

    /// Computes a safe `~/Desktop/<DriveName>` symlink URL for a mounted Cloud Drive folder.
    /// Rejects empty, `.`, `..`, or path-separator components.
    static func desktopShortcutURL(forMountPoint mountPoint: URL, desktopDirectory: URL) -> URL? {
        let name = mountPoint.lastPathComponent.precomposedStringWithCanonicalMapping
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("\0") else {
            return nil
        }
        return desktopDirectory.appendingPathComponent(name, isDirectory: false)
    }

    /// Returns true ONLY when a Desktop symlink target (`readlink`) is an absolute path pointing
    /// strictly to a direct child inside `mountsRoot` (`~/CloudDrives/<name>`), guaranteeing MacSuite
    /// can never overwrite or unlink unrelated Desktop files or symlinks.
    static func isSafeDesktopShortcutTarget(_ rawTarget: String, mountsRoot: String) -> Bool {
        guard rawTarget.hasPrefix("/"),
              !rawTarget.contains("\0") else {
            return false
        }
        let components = rawTarget.split(separator: "/")
        if components.contains("..") || components.contains(".") {
            return false
        }
        let rootNorm = canonicalNormalizedPath(mountsRoot).lowercased()
        let prefix = rootNorm.hasSuffix("/") ? rootNorm : rootNorm + "/"
        let targetNorm = canonicalNormalizedPath(rawTarget).lowercased()
        guard targetNorm.hasPrefix(prefix) else { return false }
        let remainder = targetNorm.dropFirst(prefix.count)
        return !remainder.isEmpty && !remainder.contains("/")
    }

    /// Trusted HTTPS hosts permitted during official rclone archive download & redirects.
    static let trustedRcloneDownloadHosts: Set<String> = [
        "downloads.rclone.org",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    static func isTrustedRcloneDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        return trustedRcloneDownloadHosts.contains(host)
    }

    /// Validates that every ZIP archive member path is relative, traversal-free, and inside `expectedRootFolder`.
    static func areRcloneArchiveEntriesSafe(_ entryPaths: [String], expectedRootFolder: String) -> Bool {
        guard !entryPaths.isEmpty else { return false }
        let expectedPrefix = expectedRootFolder + "/"
        for raw in entryPaths {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.isEmpty { continue }
            if p.hasPrefix("/") || p.hasPrefix("\\") || p.contains("..") {
                return false
            }
            if p != expectedRootFolder && !p.hasPrefix(expectedPrefix) {
                return false
            }
        }
        return true
    }

    /// Returns true if a rclone `vfsMeta` JSON metadata file marks the cached object as having pending unuploaded writes.
    static func isVFSMetaDirty(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Fail-closed: if metadata is unreadable/corrupt, treat as potentially dirty so we never drop user writes.
            return true
        }
        if let dirty = obj["Dirty"] as? Bool, dirty {
            return true
        }
        return false
    }

    /// Zero-shell argument array for foreground `rclone nfsmount` (no kext / no macFUSE needed on macOS).
    /// Tuned for macOS Finder reliability, disk-backed NFS handle persistence (preventing ESTALE),
    /// responsive media streaming / random seeks, and graceful network retries.
    static func nfsmountArguments(
        configPath: String,
        remoteName: String,
        mountPoint: URL,
        cacheDir: URL,
        readOnly: Bool,
        cacheMode: CloudDriveCacheMode,
        sharedWithMe: Bool,
        teamDriveID: String,
        nfsCacheDir: URL? = nil,
        volumeName: String? = nil
    ) -> [String]? {
        guard isValidRemoteName(remoteName) else { return nil }
        let cleanVol = sanitizeMountFolderName(volumeName ?? mountPoint.lastPathComponent, fallback: remoteName)
        var args = [
            "nfsmount",
            "\(remoteName):",
            mountPoint.path,
            "--config", configPath,
            "--ask-password=false",
            "--volname", cleanVol,
            "--vfs-cache-mode", cacheMode.rawValue,
            "--vfs-cache-max-size", vfsCacheMaxSize,
            "--vfs-cache-max-age", "24h",
            "--vfs-read-chunk-size", "16M",
            "--vfs-read-chunk-size-limit", "128M",
            "--vfs-read-ahead", "32M",
            "--vfs-write-back", "2s",
            "--buffer-size", "16M",
            "--cache-dir", cacheDir.path,
            "--dir-cache-time", "5m",
            "--poll-interval", "30s",
            "--nfs-cache-handle-limit", nfsCacheHandleLimit,
            // macOS mount_nfs reliability flags:
            // - soft + intr + deadtimeout=30: prevent indefinite Finder hangs & orphaned wedged mounts
            // - locallocks + noquota: avoid dead RPCs to nonexistent lockd/rquotad on localhost rclone
            // - timeo=100 (10s) + retrans=6 + mutejukebox: tolerate slow Google Drive API calls without
            //   prematurely triggering Apple KernelEventAgent's "Server connection was interrupted" alert.
            "-o", "soft",
            "-o", "intr",
            "-o", "locallocks",
            "-o", "noquota",
            "-o", "timeo=100",
            "-o", "retrans=6",
            "-o", "deadtimeout=30",
            "-o", "mutejukebox",
            "--noappledouble",
            "--noapplexattr",
            "--drive-chunk-size", "32M",
            "--timeout", "30s",
            "--contimeout", "15s",
            "--low-level-retries", "5",
            "--retries", "3",
            "--log-level", "NOTICE",
        ]
        if let nfsCacheDir {
            args.append(contentsOf: ["--nfs-cache-type", "disk", "--nfs-cache-dir", nfsCacheDir.path])
        }
        if readOnly {
            args.append("--read-only")
        }
        if sharedWithMe {
            args.append("--drive-shared-with-me")
        }
        let cleanTeamID = sanitizeTeamDriveID(teamDriveID)
        if !cleanTeamID.isEmpty {
            args.append(contentsOf: ["--drive-team-drive", cleanTeamID])
        }
        return args
    }

    /// Zero-shell argument array for interactive browser OAuth via `rclone config create`.
    static func configCreateArguments(
        configPath: String,
        remoteName: String,
        teamDriveID: String,
        customClientID: String?
    ) -> [String]? {
        guard isValidRemoteName(remoteName) else { return nil }
        var args = [
            "config", "create",
            remoteName,
            "drive",
            "scope=drive",
            "--config", configPath,
            "--log-level", "ERROR",
        ]
        let cleanTeam = sanitizeTeamDriveID(teamDriveID)
        if !cleanTeam.isEmpty {
            args.append("team_drive=\(cleanTeam)")
        }
        if let cid = customClientID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cid.isEmpty, !cid.hasPrefix("-") {
            args.append("client_id=\(cid)")
        }
        return args
    }

    /// Zero-shell argument array for in-place OAuth re-authentication (`rclone config reconnect`).
    static func configReconnectArguments(
        configPath: String,
        remoteName: String
    ) -> [String]? {
        guard isValidRemoteName(remoteName) else { return nil }
        return [
            "config", "reconnect",
            "\(remoteName):",
            "--config", configPath,
            "--auto-confirm",
            "--log-level", "ERROR",
        ]
    }

    /// Bounded exponential backoff delay for automatic mount recovery.
    static func reconnectBackoffSeconds(attempt: Int) -> TimeInterval {
        switch attempt {
        case ...1: return 3.0
        case 2: return 8.0
        default: return 20.0
        }
    }

    /// Classifies raw `rclone` stderr into a redacted, user-actionable diagnostic message
    /// plus flags indicating whether OAuth re-authentication is required or if the error is transient.
    static func classifyRcloneError(_ rawStderr: String, exitCode: Int32, korean: Bool) -> CloudDriveClassifiedError {
        let redacted = redactSecrets(from: rawStderr).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = redacted.lowercased()

        if lower.contains("invalid_grant")
            || lower.contains("token has been expired or revoked")
            || lower.contains("couldn't fetch token")
            || lower.contains("oauth2: cannot fetch token")
            || lower.contains("401 unauthorized") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "Google 인증 토큰이 만료되었거나 취소되었습니다. ‘재인증’ 버튼을 눌러 다시 로그인해 주세요."
                    : "Google authorization token expired or was revoked. Click ‘Re-authenticate’ to sign in again.",
                needsReauth: true,
                isTransientNetwork: false
            )
        }

        if lower.contains("failed to load config file")
            || lower.contains("bad decrypt")
            || lower.contains("wrong password")
            || lower.contains("unable to decrypt")
            || lower.contains("config file is encrypted") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "암호화된 설정 파일을 열 수 없습니다(Keychain 접근 거부 또는 암호 불일치). 계정을 재인증하거나 다시 추가해 주세요."
                    : "Could not decrypt rclone config (Keychain access denied or passphrase mismatch). Re-authenticate or re-add the account.",
                needsReauth: true,
                isTransientNetwork: false
            )
        }

        if lower.contains("address already in use") || lower.contains("53682") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "OAuth 콜백 포트(53682)가 다른 프로세스에서 사용 중입니다. 기존 rclone 창을 닫고 다시 시도해 주세요."
                    : "OAuth callback port 53682 is already in use by another process. Close other rclone instances and try again.",
                needsReauth: false,
                isTransientNetwork: false
            )
        }

        if lower.contains("directory already mounted")
            || lower.contains("mountpoint is not empty")
            || lower.contains("directory not empty") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "마운트 폴더가 비어 있지 않거나 이미 사용 중입니다. 해당 폴더 안의 파일을 옮긴 뒤 다시 연결해 주세요."
                    : "Mount folder is not empty or is already mounted. Move any local files out of it and try again.",
                needsReauth: false,
                isTransientNetwork: false
            )
        }

        if lower.contains("failed with 16")
            || lower.contains("exit status 16")
            || lower.contains("resource busy") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "이전 NFS 마운트가 macOS 커널에 잠겨 있어(EBUSY 16) 해당 경로에 바로 연결하지 못했습니다. ‘연결’을 다시 누르면 깨끗한 경로로 자동 복구됩니다."
                    : "Previous NFS mount is still locked by macOS kernel (EBUSY 16). Click ‘Mount’ again to recover onto a clean mount path.",
                needsReauth: false,
                isTransientNetwork: false,
                isMountPointBusy: true
            )
        }

        if lower.contains("ratelimitexceeded")
            || lower.contains("userratelimitexceeded")
            || lower.contains("429 too many requests") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "Google Drive API 호출 한도에 도달했습니다. 잠시 후 자동으로 다시 시도하거나 고급 설정에서 개인 OAuth Client ID를 등록해 주세요."
                    : "Google Drive API rate limit reached. Retry shortly or configure a custom OAuth Client ID in Advanced settings.",
                needsReauth: false,
                isTransientNetwork: true
            )
        }

        if lower.contains("no such host")
            || lower.contains("network is unreachable")
            || lower.contains("i/o timeout")
            || lower.contains("connection reset")
            || lower.contains("tls handshake timeout")
            || lower.contains("eof")
            || lower.contains("context deadline exceeded") {
            return CloudDriveClassifiedError(
                message: korean
                    ? "네트워크 연결이 불안정해 Google Drive에 접속하지 못했습니다. 네트워크 복구 시 자동으로 다시 연결됩니다."
                    : "Network connection issue reaching Google Drive. Will reconnect automatically once online.",
                needsReauth: false,
                isTransientNetwork: true
            )
        }

        let lastMeaningful = redacted
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty }

        if let lastMeaningful, !lastMeaningful.isEmpty {
            let trimmed = String(lastMeaningful.prefix(240))
            return CloudDriveClassifiedError(message: trimmed, needsReauth: false, isTransientNetwork: false)
        }

        return CloudDriveClassifiedError(
            message: korean ? "연결이 종료되었습니다 (코드 \(exitCode))" : "Mount exited unexpectedly (code \(exitCode))",
            needsReauth: false,
            isTransientNetwork: true
        )
    }

    /// Parses official `downloads.rclone.org/version.txt` (`rclone v1.76.0` -> `v1.76.0`).
    static func parseRcloneVersionText(_ raw: String) -> String? {
        let tokens = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard let candidate = tokens.last(where: { $0.hasPrefix("v") }) else { return nil }
        guard candidate.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return candidate
    }

    /// Extracts the expected 64-char hex SHA-256 checksum for `filename` from official rclone `SHA256SUMS`.
    static func parseRcloneSHA256Sums(_ text: String, filename: String) -> String? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count == 2 else { continue }
            let hash = parts[0].lowercased()
            var name = parts[1].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            guard name == filename,
                  hash.count == 64,
                  hash.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
                continue
            }
            return hash
        }
        return nil
    }

    /// Parses JSON returned by `rclone about <remote>: --json`.
    static func parseQuotaJSON(_ data: Data) -> CloudDriveQuota? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        func uint64Val(_ key: String) -> UInt64? {
            if let n = root[key] as? NSNumber {
                let v = n.int64Value
                return v >= 0 ? UInt64(v) : nil
            }
            return nil
        }
        let total = uint64Val("total")
        let used = uint64Val("used")
        let free = uint64Val("free")
        guard total != nil || used != nil || free != nil else { return nil }
        return CloudDriveQuota(totalBytes: total, usedBytes: used, freeBytes: free)
    }

    /// Redacts OAuth access/refresh tokens, Bearer headers, query credentials, and client secrets
    /// from CLI output before displaying any diagnostic text in the UI.
    static func redactSecrets(from raw: String) -> String {
        var text = raw
        let patterns = [
            #"["']?(access_token|refresh_token|client_secret|id_token|password|token)["']?\s*[:=]\s*(?:"[^"]*"|'[^']*'|[^\s,;}"']+)"#,
            #"Bearer\s+[A-Za-z0-9\-._~+/]+=*"#,
            #"([?&](?:code|token|access_token|refresh_token|client_secret)=)[^&\s]+"#,
        ]
        for (idx, pat) in patterns.enumerated() {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                let ns = text as NSString
                let template = idx == 2 ? "$1[REDACTED]" : "[REDACTED]"
                text = regex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: template
                )
            }
        }
        return text
    }
}
