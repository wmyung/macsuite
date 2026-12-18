// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Darwin
import Foundation
import Security

enum DeskHubNetworkScope: String, CaseIterable, Codable, Identifiable, Sendable {
    case lanAndTailscale
    case tailscaleOnly

    var id: String { rawValue }
}

struct DeskHubConfig: Codable, Equatable, Sendable {
    static let defaultPort: UInt16 = 18765
    static let minPort: UInt16 = 1024
    static let maxUploadBytes: Int64 = 200 * 1024 * 1024 // 200 MB
    static let maxJSONBodyBytes: Int = 256 * 1024        // 256 KB
    static let maxHeaderBytes: Int = 16 * 1024           // 16 KB
    static let maxClipboardBytes: Int = 128 * 1024       // 128 KB
    static let maxDropItems: Int = 60

    var enabled: Bool = false
    var networkScope: DeskHubNetworkScope = .lanAndTailscale
    var preferredPort: UInt16 = DeskHubConfig.defaultPort
    var allowClipboardSync: Bool = true
    var allowDropAndFiles: Bool = true
    var allowMediaControl: Bool = true
    /// Default OFF: requires explicit user opt-in and Accessibility permission.
    var allowRemoteInput: Bool = false
    /// Default OFF: requires explicit user opt-in for remote Lock Screen / Display Sleep.
    var allowPowerControl: Bool = false
    /// Empty string defaults to `~/Downloads/MacSuite Desk Hub`.
    var incomingFolderPath: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DeskHubConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        networkScope = try c.decodeIfPresent(DeskHubNetworkScope.self, forKey: .networkScope) ?? d.networkScope
        preferredPort = try c.decodeIfPresent(UInt16.self, forKey: .preferredPort) ?? d.preferredPort
        allowClipboardSync = try c.decodeIfPresent(Bool.self, forKey: .allowClipboardSync) ?? d.allowClipboardSync
        allowDropAndFiles = try c.decodeIfPresent(Bool.self, forKey: .allowDropAndFiles) ?? d.allowDropAndFiles
        allowMediaControl = try c.decodeIfPresent(Bool.self, forKey: .allowMediaControl) ?? d.allowMediaControl
        allowRemoteInput = try c.decodeIfPresent(Bool.self, forKey: .allowRemoteInput) ?? d.allowRemoteInput
        allowPowerControl = try c.decodeIfPresent(Bool.self, forKey: .allowPowerControl) ?? d.allowPowerControl
        incomingFolderPath = try c.decodeIfPresent(String.self, forKey: .incomingFolderPath) ?? d.incomingFolderPath
    }

    func sanitized() -> DeskHubConfig {
        var copy = self
        if copy.preferredPort < Self.minPort {
            copy.preferredPort = Self.defaultPort
        }
        copy.incomingFolderPath = copy.incomingFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    func encode() -> Data? {
        try? JSONEncoder().encode(sanitized())
    }

    static func decode(_ data: Data?) -> DeskHubConfig {
        guard let data, let decoded = try? JSONDecoder().decode(DeskHubConfig.self, from: data) else {
            return DeskHubConfig()
        }
        return decoded.sanitized()
    }
}

enum DeskHubDropKind: String, Codable, Sendable {
    case note
    case link
    case file
}

enum DeskHubDirection: String, Codable, Sendable {
    case fromMac
    case fromDevice
}

struct DeskHubDropItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let kind: DeskHubDropKind
    let direction: DeskHubDirection
    let senderName: String
    let createdAt: Date
    let text: String?
    let fileID: String?
    let fileName: String?
    let fileSize: Int64?
    let savedPath: String?
}

struct DeskHubConnectedDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let peerIP: String
    let connectedAt: Date
    var lastSeenAt: Date
}

enum DeskHubIPPolicy {
    /// Normalizes IPv6 zone suffixes (`fe80::1%en0`) and IPv4-mapped IPv6 (`::ffff:192.168.1.5`).
    static func normalizedIP(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pct = s.firstIndex(of: "%") {
            s = String(s[..<pct])
        }
        if s.lowercased().hasPrefix("::ffff:") {
            let v4 = String(s.dropFirst(7))
            if parseIPv4(v4) != nil {
                return v4
            }
        }
        return s
    }

    static func parseIPv4(_ ip: String) -> UInt32? {
        var addr = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    static func isLoopback(_ raw: String) -> Bool {
        let ip = normalizedIP(raw)
        if ip == "::1" { return true }
        guard let v4 = parseIPv4(ip) else { return false }
        return (v4 & 0xFF00_0000) == 0x7F00_0000 // 127.0.0.0/8
    }

    static func isTailscaleIP(_ raw: String) -> Bool {
        let ip = normalizedIP(raw)
        if let v4 = parseIPv4(ip) {
            return (v4 & 0xFFC0_0000) == 0x6440_0000 // 100.64.0.0/10
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, ip, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            // Tailscale IPv6 ULA prefix: fd7a:115c:a1e0::/48
            return bytes.count == 16
                && bytes[0] == 0xFD && bytes[1] == 0x7A
                && bytes[2] == 0x11 && bytes[3] == 0x5C
                && bytes[4] == 0xA1 && bytes[5] == 0xE0
        }
        return false
    }

    static func isPrivateLANIP(_ raw: String) -> Bool {
        let ip = normalizedIP(raw)
        if let v4 = parseIPv4(ip) {
            if (v4 & 0xFF00_0000) == 0x0A00_0000 { return true } // 10.0.0.0/8
            if (v4 & 0xFFF0_0000) == 0xAC10_0000 { return true } // 172.16.0.0/12
            if (v4 & 0xFFFF_0000) == 0xC0A8_0000 { return true } // 192.168.0.0/16
            if (v4 & 0xFFFF_0000) == 0xA9FE_0000 { return true } // 169.254.0.0/16 link-local
            return false
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, ip, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            guard bytes.count == 16 else { return false }
            let isULA = (bytes[0] & 0xFE) == 0xFC        // fc00::/7
            let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 // fe80::/10
            return isULA || isLinkLocal
        }
        return false
    }

    static func isAllowed(peerIP: String, scope: DeskHubNetworkScope) -> Bool {
        if isLoopback(peerIP) || isTailscaleIP(peerIP) {
            return true
        }
        switch scope {
        case .tailscaleOnly:
            return false
        case .lanAndTailscale:
            return isPrivateLANIP(peerIP)
        }
    }
}

struct DeskHubRateLimiter: Sendable {
    struct Bucket: Sendable {
        var failures: [Date] = []
        var lockedUntil: Date? = nil
    }

    private var buckets: [String: Bucket] = [:]
    private var globalBucket = Bucket()
    let maxFailures: Int
    let globalMaxFailures: Int
    let windowSeconds: TimeInterval
    let lockoutSeconds: TimeInterval
    let maxTrackedIPs: Int

    init(
        maxFailures: Int = 5,
        globalMaxFailures: Int = 15,
        windowSeconds: TimeInterval = 60,
        lockoutSeconds: TimeInterval = 60,
        maxTrackedIPs: Int = 256
    ) {
        self.maxFailures = maxFailures
        self.globalMaxFailures = globalMaxFailures
        self.windowSeconds = windowSeconds
        self.lockoutSeconds = lockoutSeconds
        self.maxTrackedIPs = maxTrackedIPs
    }

    mutating func isLocked(ip: String, now: Date = Date()) -> Bool {
        if let globalUntil = globalBucket.lockedUntil {
            if now < globalUntil { return true }
            globalBucket.lockedUntil = nil
            globalBucket.failures.removeAll()
        }
        let key = DeskHubIPPolicy.normalizedIP(ip)
        guard var b = buckets[key] else { return false }
        if let until = b.lockedUntil {
            if now < until { return true }
            b.lockedUntil = nil
            b.failures.removeAll()
            buckets[key] = b
        }
        return false
    }

    mutating func recordFailure(ip: String, now: Date = Date()) -> Bool {
        globalBucket.failures = globalBucket.failures.filter { now.timeIntervalSince($0) < windowSeconds }
        globalBucket.failures.append(now)
        var locked = false
        if globalBucket.failures.count >= globalMaxFailures {
            globalBucket.lockedUntil = now.addingTimeInterval(lockoutSeconds)
            locked = true
        }

        let key = DeskHubIPPolicy.normalizedIP(ip)
        if buckets.count >= maxTrackedIPs && buckets[key] == nil {
            buckets = buckets.filter { _, b in
                if let until = b.lockedUntil, now < until { return true }
                return b.failures.contains { now.timeIntervalSince($0) < windowSeconds }
            }
            if buckets.count >= maxTrackedIPs, let firstKey = buckets.keys.first {
                buckets.removeValue(forKey: firstKey)
            }
        }
        var b = buckets[key] ?? Bucket()
        b.failures = b.failures.filter { now.timeIntervalSince($0) < windowSeconds }
        b.failures.append(now)
        if b.failures.count >= maxFailures {
            b.lockedUntil = now.addingTimeInterval(lockoutSeconds)
            locked = true
        }
        buckets[key] = b
        return locked
    }

    mutating func reset(ip: String) {
        buckets.removeValue(forKey: DeskHubIPPolicy.normalizedIP(ip))
    }
}

enum DeskHubCryptoHelpers {
    static func randomBytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: max(1, count))
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return bytes
    }

    static func generateHexToken(byteCount: Int = 32) -> String {
        randomBytes(byteCount).map { String(format: "%02x", $0) }.joined()
    }

    static func generateSixDigitPIN() -> String {
        let b = randomBytes(4)
        let raw = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        return String(format: "%06u", raw % 1_000_000)
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= (a[i] ^ b[i])
        }
        return diff == 0
    }
}

enum DeskHubFilenameSanitizer {
    static func sanitize(_ raw: String, fallback: String = "shared-file.bin") -> String {
        let base = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .filter { ch in
                ch.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
            }
            .trimmingCharacters(in: .whitespacesAndNewlines)

        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            cleaned = fallback
        }
        if cleaned.count > 120 {
            let url = URL(fileURLWithPath: cleaned)
            let ext = url.pathExtension
            let stem = url.deletingPathExtension().lastPathComponent
            let suffix = ext.isEmpty ? "" : ".\(ext.prefix(16))"
            cleaned = String(stem.prefix(max(1, 120 - suffix.count))) + suffix
        }
        return cleaned
    }

    static func uniqueDestinationURL(in directory: URL, rawFileName: String) -> URL? {
        let safeDir = directory.standardizedFileURL
        let cleanName = sanitize(rawFileName)
        let fm = FileManager.default
        let baseURL = safeDir.appendingPathComponent(cleanName).standardizedFileURL
        guard baseURL.deletingLastPathComponent() == safeDir else { return nil }
        if !fm.fileExists(atPath: baseURL.path) {
            return baseURL
        }
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension
        for idx in 1...999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let candidate = safeDir.appendingPathComponent(candidateName).standardizedFileURL
            guard candidate.deletingLastPathComponent() == safeDir else { return nil }
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let uniqueName = ext.isEmpty ? "\(stem)-\(UUID().uuidString.prefix(6))" : "\(stem)-\(UUID().uuidString.prefix(6)).\(ext)"
        let fallbackURL = safeDir.appendingPathComponent(uniqueName).standardizedFileURL
        return fallbackURL.deletingLastPathComponent() == safeDir ? fallbackURL : nil
    }
}

struct DeskHubHTTPRequestHead: Equatable, Sendable {
    let method: String
    let rawTarget: String
    let path: String
    let queryItems: [String: String]
    let headers: [String: String]
    let contentLength: Int64

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    func cookie(named name: String) -> String? {
        guard let raw = header("cookie") else { return nil }
        for part in raw.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            if k == name {
                return String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

enum DeskHubHTTPParser {
    static let headerTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A])

    static func parseHead(from data: Data) -> (head: DeskHubHTTPRequestHead, bodyOffset: Int)? {
        guard let range = data.range(of: headerTerminator) else { return nil }
        let headerData = data[..<range.lowerBound]
        guard headerData.count <= DeskHubConfig.maxHeaderBytes,
              let text = String(data: headerData, encoding: .utf8) else {
            return nil
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        guard rawTarget.hasPrefix("/") else { return nil }

        var headers: [String: String] = [:]
        var sawContentLength = false
        for line in lines.dropFirst() {
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  !key.contains(where: { $0.isWhitespace || $0.isNewline }),
                  !val.contains("\r"), !val.contains("\n") else {
                return nil
            }
            if key == "transfer-encoding" {
                return nil
            }
            if key == "content-length" {
                if sawContentLength { return nil }
                sawContentLength = true
            }
            if let existing = headers[key], key == "cookie" {
                headers[key] = "\(existing); \(val)"
            } else {
                headers[key] = val
            }
        }

        let contentLength: Int64
        if let rawLen = headers["content-length"] {
            guard rawLen.allSatisfy(\.isNumber), let parsed = Int64(rawLen), parsed >= 0 else { return nil }
            contentLength = parsed
        } else {
            contentLength = 0
        }

        let comps = URLComponents(string: "http://deskhub.local\(rawTarget)")
        let path = comps?.path ?? rawTarget.components(separatedBy: "?").first ?? "/"
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }

        let head = DeskHubHTTPRequestHead(
            method: method,
            rawTarget: rawTarget,
            path: path,
            queryItems: query,
            headers: headers,
            contentLength: contentLength
        )
        return (head, range.upperBound)
    }

    /// Rejects cross-origin state-changing requests to prevent CSRF from malicious websites.
    static func isSameOriginAllowed(origin: String?, hostHeader: String?) -> Bool {
        guard let origin, !origin.isEmpty else { return true }
        guard let hostHeader, !hostHeader.isEmpty,
              let originURL = URL(string: origin),
              let originHost = originURL.host?.lowercased() else {
            return false
        }
        let scheme = originURL.scheme?.lowercased()
        guard scheme == "http" || scheme == "https" else { return false }
        let expectedHost = hostHeader.lowercased()
        let originAuthority: String
        if let port = originURL.port {
            originAuthority = "\(originHost):\(port)"
        } else {
            originAuthority = originHost
        }
        return originAuthority == expectedHost || originHost == expectedHost
    }
}

enum DeskHubPasteboardPrivacy {
    static let sensitiveTypeMarkers: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "de.petermaurer.TransientPasteboardType",
        "com.agilebits.onepassword",
        "com.typeit4me.clipping",
        "Pasteboard generator type",
    ]

    static func shouldExclude(pasteboardTypeNames: [String]) -> Bool {
        for raw in pasteboardTypeNames {
            if sensitiveTypeMarkers.contains(raw) {
                return true
            }
            let lower = raw.lowercased()
            if lower.contains("concealed") || lower.contains("transient") || lower.contains("1password") || lower.contains("bitwarden") {
                return true
            }
        }
        return false
    }
}
