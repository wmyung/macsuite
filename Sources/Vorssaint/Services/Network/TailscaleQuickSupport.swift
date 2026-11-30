// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct TailscaleQuickPeer: Identifiable, Equatable, Hashable {
    let id: String
    let hostName: String
    let dnsName: String
    let os: String
    let ipv4: String?
    let ipv6: String?
    let online: Bool
    let isDirect: Bool
    let relay: String
    let exitNodeOption: Bool
    let exitNodeActive: Bool

    var preferredIP: String? { ipv4 ?? ipv6 }

    var shortDNSName: String {
        let trimmed = dnsName.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trimmed.split(separator: ".").first.map(String.init) ?? hostName
    }
}

struct TailscaleQuickSnapshot: Equatable {
    let backendState: String
    let selfNode: TailscaleQuickPeer?
    let peers: [TailscaleQuickPeer]
    let cliAvailable: Bool

    static let empty = TailscaleQuickSnapshot(
        backendState: "Unknown",
        selfNode: nil,
        peers: [],
        cliAvailable: false
    )

    var exitNodeCandidates: [TailscaleQuickPeer] {
        peers.filter { $0.exitNodeOption && $0.preferredIP != nil }
    }

    var activeExitNode: TailscaleQuickPeer? {
        peers.first(where: \.exitNodeActive)
    }
}

struct RustDeskInstallation: Equatable {
    let appPath: String
    let version: String?
    let supportsMacPrivacyMode: Bool
}

/// Pure JSON parser and strict URL/argument validator for Tailscale Quick Panel.
/// Never constructs shell command strings; rejects unsafe usernames or non-Tailscale IPs.
enum TailscaleQuickSupport {
    static let cliSearchPaths: [String] = [
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    ]

    static let rustDeskSearchPaths: [String] = [
        "/Applications/RustDesk.app",
        (NSHomeDirectory() as NSString).appendingPathComponent("Applications/RustDesk.app"),
    ]

    static let restoreDisplayFlag = "--restore-display"
    static let restoreDisplayCommand = "/Applications/MacSuite.app/Contents/MacOS/MacSuite --restore-display"

    static func parseStatusJSON(_ data: Data) -> TailscaleQuickSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let backendState = (root["BackendState"] as? String) ?? "Unknown"
        let selfNode = (root["Self"] as? [String: Any]).flatMap { parseNode($0, fallbackID: "self") }

        var parsedPeers: [TailscaleQuickPeer] = []
        if let peerMap = root["Peer"] as? [String: Any] {
            for (key, value) in peerMap {
                guard let dict = value as? [String: Any],
                      let peer = parseNode(dict, fallbackID: key) else { continue }
                parsedPeers.append(peer)
            }
        }
        parsedPeers.sort { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.hostName.localizedCaseInsensitiveCompare(rhs.hostName) == .orderedAscending
        }

        return TailscaleQuickSnapshot(
            backendState: backendState,
            selfNode: selfNode,
            peers: parsedPeers,
            cliAvailable: true
        )
    }

    private static func parseNode(_ dict: [String: Any], fallbackID: String) -> TailscaleQuickPeer? {
        let hostName = (dict["HostName"] as? String) ?? ""
        let dnsName = (dict["DNSName"] as? String) ?? ""
        let os = (dict["OS"] as? String) ?? "unknown"
        let ips = (dict["TailscaleIPs"] as? [String]) ?? []
        let ipv4 = ips.first { $0.contains(".") && TailscaleIPValidator.isTailscaleIP($0) }
        let ipv6 = ips.first { $0.contains(":") && TailscaleIPValidator.isTailscaleIP($0) }
        let online = (dict["Online"] as? Bool) ?? false
        let curAddr = (dict["CurAddr"] as? String) ?? ""
        let relay = (dict["Relay"] as? String) ?? ""
        let exitNodeOption = (dict["ExitNodeOption"] as? Bool) ?? false
        let exitNodeActive = (dict["ExitNode"] as? Bool) ?? false
        let id = (dict["ID"] as? String) ?? ipv4 ?? ipv6 ?? fallbackID

        guard !hostName.isEmpty || ipv4 != nil || ipv6 != nil else { return nil }
        return TailscaleQuickPeer(
            id: id,
            hostName: hostName.isEmpty ? (ipv4 ?? ipv6 ?? fallbackID) : hostName,
            dnsName: dnsName,
            os: os,
            ipv4: ipv4,
            ipv6: ipv6,
            online: online,
            isDirect: !curAddr.isEmpty,
            relay: relay,
            exitNodeOption: exitNodeOption,
            exitNodeActive: exitNodeActive
        )
    }

    static func isSafeSSHUser(_ user: String) -> Bool {
        guard !user.isEmpty, user.count <= 64, !user.hasPrefix("-") else { return false }
        return user.unicodeScalars.allSatisfy { s in
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") || (s >= "0" && s <= "9")
                || s == "_" || s == "-" || s == "."
        }
    }

    static func buildSSHURL(user: String?, ip: String) -> URL? {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TailscaleIPValidator.isTailscaleIP(trimmedIP) else { return nil }
        let hostToken = trimmedIP.contains(":") ? "[\(trimmedIP)]" : trimmedIP
        if let rawUser = user?.trimmingCharacters(in: .whitespacesAndNewlines), !rawUser.isEmpty {
            guard isSafeSSHUser(rawUser) else { return nil }
            return URL(string: "ssh://\(rawUser)@\(hostToken)")
        }
        return URL(string: "ssh://\(hostToken)")
    }

    static func buildVNCURL(ip: String) -> URL? {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TailscaleIPValidator.isTailscaleIP(trimmedIP) else { return nil }
        let hostToken = trimmedIP.contains(":") ? "[\(trimmedIP)]" : trimmedIP
        return URL(string: "vnc://\(hostToken)")
    }

    /// Formats a strictly validated Tailscale IP (and optional port) for RustDesk direct IP connection.
    /// Brackets IPv6 only when a port suffix is attached or `bracketBareIPv6` is true.
    static func rustDeskDirectTarget(ip: String, port: Int? = nil, bracketBareIPv6: Bool = true) -> String? {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TailscaleIPValidator.isTailscaleIP(trimmedIP) else { return nil }
        let isIPv6 = trimmedIP.contains(":")
        if let port {
            guard (1...65_535).contains(port) else { return nil }
            let hostToken = isIPv6 ? "[\(trimmedIP)]" : trimmedIP
            return "\(hostToken):\(port)"
        }
        return (isIPv6 && bracketBareIPv6) ? "[\(trimmedIP)]" : trimmedIP
    }

    /// Builds a validated `rustdesk://connection/new/<tailscale-ip>` deep link using `URLComponents`
    /// so IPv6 targets (and optional ports) remain RFC 3986 compliant in the path segment.
    static func buildRustDeskURL(ip: String, port: Int? = nil) -> URL? {
        guard let target = rustDeskDirectTarget(ip: ip, port: port, bracketBareIPv6: false) else { return nil }
        var components = URLComponents()
        components.scheme = "rustdesk"
        components.host = "connection"
        components.path = "/new/\(target)"
        return components.url
    }

    /// Builds safe CLI arguments (`["--connect", target]`) for direct RustDesk launch fallback.
    static func buildRustDeskConnectArguments(ip: String, port: Int? = nil) -> [String]? {
        guard let target = rustDeskDirectTarget(ip: ip, port: port) else { return nil }
        return ["--connect", target]
    }

    /// RustDesk 1.4+ ships built-in macOS Privacy Mode (`privacy_mode_impl_macos`).
    static func versionSupportsMacPrivacyMode(_ version: String?) -> Bool {
        guard let raw = version?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let numeric = raw.split(separator: "-", maxSplits: 1).first.map(String.init) ?? raw
        let parts = numeric.split(separator: ".").compactMap { Int($0) }
        guard let major = parts.first else { return false }
        let minor = parts.count > 1 ? parts[1] : 0
        return major > 1 || (major == 1 && minor >= 4)
    }

    /// Detects a locally installed RustDesk app bundle without launching it.
    static func detectRustDesk(
        searchPaths: [String] = rustDeskSearchPaths,
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        versionReader: (String) -> String? = { appPath in
            let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
            guard let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any] else { return nil }
            return dict["CFBundleShortVersionString"] as? String
        }
    ) -> RustDeskInstallation? {
        for path in searchPaths where exists(path) {
            let version = versionReader(path)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanVersion = (version?.isEmpty == false) ? version : nil
            return RustDeskInstallation(
                appPath: path,
                version: cleanVersion,
                supportsMacPrivacyMode: versionSupportsMacPrivacyMode(cleanVersion)
            )
        }
        return nil
    }

    static func shouldRestoreDisplay(arguments: [String]) -> Bool {
        arguments.dropFirst().contains(restoreDisplayFlag)
    }
}
