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

/// Pure JSON parser and strict URL/argument validator for Tailscale Quick Panel.
/// Never constructs shell command strings; rejects unsafe usernames or non-Tailscale IPs.
enum TailscaleQuickSupport {
    static let cliSearchPaths: [String] = [
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    ]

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
}
