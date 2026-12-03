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
    /// Deterministic safe ASCII rclone remote name (`gdrive_<8hex>`).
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
    case connected
    case unmounting
    case error(String)

    var isMounted: Bool { self == .connected }
}

/// Pure, unit-testable path sanitization, rclone argument building, quota JSON parsing,
/// and OAuth secret redaction for MacSuite's RaiDrive-style multi-account Google Drive mounter.
enum CloudDriveMountSupport {
    static let defaultMountsFolderName = "CloudDrives"
    static let maxFolderNameLength = 64
    static let vfsCacheMaxSize = "2G"

    /// Resolves `rclone` strictly from trusted absolute locations (never `$PATH`).
    static func resolveRclonePath(
        managedBinDir: URL? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        var candidates: [String] = []
        if let managed = managedBinDir {
            candidates.append(managed.appendingPathComponent("rclone").path)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/rclone",
            "/usr/local/bin/rclone",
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

    /// Computes a canonical mountpoint strictly inside `baseDirectory` (rejecting any escape).
    static func mountPointURL(forFolderName folderName: String, baseDirectory: URL) -> URL? {
        let safe = sanitizeMountFolderName(folderName, fallback: "")
        guard !safe.isEmpty, !safe.contains("/") else { return nil }
        let canonicalBase = baseDirectory.standardizedFileURL.path
        let prefix = canonicalBase.hasSuffix("/") ? canonicalBase : canonicalBase + "/"
        let candidate = baseDirectory.appendingPathComponent(safe, isDirectory: true).standardizedFileURL
        guard candidate.path.hasPrefix(prefix) else { return nil }
        return candidate
    }

    /// Zero-shell argument array for foreground `rclone nfsmount` (no kext / no macFUSE needed on macOS).
    static func nfsmountArguments(
        configPath: String,
        remoteName: String,
        mountPoint: URL,
        cacheDir: URL,
        readOnly: Bool,
        cacheMode: CloudDriveCacheMode,
        sharedWithMe: Bool,
        teamDriveID: String
    ) -> [String]? {
        guard isValidRemoteName(remoteName) else { return nil }
        var args = [
            "nfsmount",
            "\(remoteName):",
            mountPoint.path,
            "--config", configPath,
            "--vfs-cache-mode", cacheMode.rawValue,
            "--vfs-cache-max-size", vfsCacheMaxSize,
            "--vfs-cache-max-age", "24h",
            "--cache-dir", cacheDir.path,
            "--dir-cache-time", "60s",
            "--poll-interval", "30s",
            "--nfs-cache-handle-limit", "10000",
            "--log-level", "ERROR",
        ]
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

    /// Redacts OAuth access/refresh tokens, Bearer headers, and client secrets from CLI output
    /// before displaying any diagnostic text in the UI.
    static func redactSecrets(from raw: String) -> String {
        var text = raw
        let patterns = [
            #""(access_token|refresh_token|client_secret|id_token)"\s*:\s*"[^"]*""#,
            #"(access_token|refresh_token|client_secret|token)\s*=\s*\S+"#,
            #"Bearer\s+[A-Za-z0-9\-._~+/]+=*"#,
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                let ns = text as NSString
                text = regex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "[REDACTED]"
                )
            }
        }
        return text
    }
}
