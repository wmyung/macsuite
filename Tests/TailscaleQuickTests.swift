// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum TailscaleQuickTests {
    static func run(_ suite: TestSuite) {
        let json = """
        {
          "BackendState": "Running",
          "Self": {
            "ID": "self-1",
            "HostName": "workstation-1",
            "DNSName": "workstation-1.tailnet.ts.net.",
            "OS": "macOS",
            "TailscaleIPs": ["100.64.0.10", "fd7a:115c:a1e0::1"],
            "Online": true
          },
          "Peer": {
            "k1": {
              "ID": "peer-mac",
              "HostName": "laptop-mac",
              "DNSName": "laptop-mac.tailnet.ts.net.",
              "OS": "macOS",
              "TailscaleIPs": ["100.64.0.20"],
              "Online": true,
              "CurAddr": "192.168.1.5:41641",
              "ExitNodeOption": true,
              "ExitNode": true
            },
            "k2": {
              "ID": "peer-linux",
              "HostName": "linux-node",
              "DNSName": "linux-node.tailnet.ts.net.",
              "OS": "linux",
              "TailscaleIPs": ["100.64.0.30"],
              "Online": false,
              "Relay": "nrt",
              "ExitNodeOption": false,
              "ExitNode": false
            }
          }
        }
        """
        let snap = TailscaleQuickSupport.parseStatusJSON(Data(json.utf8))
        suite.expect(snap != nil, "parses valid tailscale status JSON")
        suite.expect(snap?.selfNode?.ipv4 == "100.64.0.10", "extracts self IPv4")
        suite.expect(snap?.peers.count == 2, "extracts both peers")
        suite.expect(snap?.peers.first?.hostName == "laptop-mac", "sorts online peers ahead of offline peers")
        suite.expect(snap?.exitNodeCandidates.map(\.hostName) == ["laptop-mac"], "filters Exit Node candidates")
        suite.expect(snap?.activeExitNode?.hostName == "laptop-mac", "identifies active Exit Node")

        // MARK: Strict URL & SSH argument validation
        suite.expect(TailscaleQuickSupport.isSafeSSHUser("alice"), "accepts normal SSH username")
        suite.expect(TailscaleQuickSupport.isSafeSSHUser("admin_01.test"), "accepts dot/underscore username")
        suite.expect(!TailscaleQuickSupport.isSafeSSHUser("-oProxyCommand=id"), "rejects flag-injection username starting with -")
        suite.expect(!TailscaleQuickSupport.isSafeSSHUser("user;rm -rf /"), "rejects shell metacharacters in username")

        let sshURL = TailscaleQuickSupport.buildSSHURL(user: "ubuntu", ip: "100.64.0.30")
        suite.expect(sshURL?.absoluteString == "ssh://ubuntu@100.64.0.30", "builds safe ssh:// URL for Tailscale IP")
        suite.expect(TailscaleQuickSupport.buildSSHURL(user: "ubuntu", ip: "192.168.1.1") == nil,
                     "rejects non-Tailscale LAN IP for SSH URL")
        suite.expect(TailscaleQuickSupport.buildSSHURL(user: "-evil", ip: "100.64.0.30") == nil,
                     "rejects unsafe SSH username")

        let vncURL = TailscaleQuickSupport.buildVNCURL(ip: "100.64.0.20")
        suite.expect(vncURL?.absoluteString == "vnc://100.64.0.20", "builds safe vnc:// URL for Tailscale IP")
        suite.expect(TailscaleQuickSupport.buildVNCURL(ip: "8.8.8.8") == nil,
                     "rejects public non-Tailscale IP for VNC URL")

        let sshV6 = TailscaleQuickSupport.buildSSHURL(user: "ubuntu", ip: "fd7a:115c:a1e0::1")
        suite.expect(sshV6?.absoluteString == "ssh://ubuntu@[fd7a:115c:a1e0::1]",
                     "brackets IPv6 Tailscale address in ssh:// URL")
        let vncV6 = TailscaleQuickSupport.buildVNCURL(ip: "fd7a:115c:a1e0::1")
        suite.expect(vncV6?.absoluteString == "vnc://[fd7a:115c:a1e0::1]",
                     "brackets IPv6 Tailscale address in vnc:// URL")

        // MARK: Safe RustDesk integration & --restore-display CLI
        suite.expect(TailscaleQuickSupport.buildRustDeskURL(ip: "100.64.0.20")?.absoluteString == "rustdesk://connection/new/100.64.0.20",
                     "builds safe rustdesk:// deep link for Tailscale IPv4")
        suite.expect(TailscaleQuickSupport.buildRustDeskURL(ip: "fd7a:115c:a1e0::1")?.absoluteString == "rustdesk://connection/new/fd7a:115c:a1e0::1",
                     "builds valid RFC 3986 rustdesk:// deep link for Tailscale IPv6")
        suite.expect(TailscaleQuickSupport.buildRustDeskURL(ip: "fd7a:115c:a1e0::1", port: 21118)?.path == "/new/[fd7a:115c:a1e0::1]:21118",
                     "encodes Tailscale IPv6 + port cleanly in rustdesk:// deep link")
        suite.expect(TailscaleQuickSupport.buildRustDeskURL(ip: "100.64.0.20", port: 21118)?.absoluteString == "rustdesk://connection/new/100.64.0.20:21118",
                     "appends valid direct IP port to rustdesk:// URL")
        suite.expect(TailscaleQuickSupport.buildRustDeskURL(ip: "192.168.1.50") == nil
                     && TailscaleQuickSupport.buildRustDeskURL(ip: "100.64.0.20", port: 70000) == nil,
                     "rejects non-Tailscale IPs and invalid ports for RustDesk links")
        suite.expect(TailscaleQuickSupport.buildRustDeskConnectArguments(ip: "100.64.0.20") == ["--connect", "100.64.0.20"]
                     && TailscaleQuickSupport.buildRustDeskConnectArguments(ip: "fd7a:115c:a1e0::1", port: 21118) == ["--connect", "[fd7a:115c:a1e0::1]:21118"]
                     && TailscaleQuickSupport.buildRustDeskConnectArguments(ip: "8.8.8.8") == nil,
                     "builds validated --connect arguments for Tailscale peers only")
        suite.expect(TailscaleQuickSupport.versionSupportsMacPrivacyMode("1.4.9")
                     && TailscaleQuickSupport.versionSupportsMacPrivacyMode("1.4.0-rc1")
                     && TailscaleQuickSupport.versionSupportsMacPrivacyMode("2.0.0")
                     && !TailscaleQuickSupport.versionSupportsMacPrivacyMode("1.3.9")
                     && !TailscaleQuickSupport.versionSupportsMacPrivacyMode(nil),
                     "detects RustDesk 1.4+ built-in macOS Privacy Mode support accurately")
        let detectedRD = TailscaleQuickSupport.detectRustDesk(
            searchPaths: ["/Applications/RustDesk.app"],
            exists: { $0 == "/Applications/RustDesk.app" },
            versionReader: { _ in "1.4.9" }
        )
        suite.expect(detectedRD == RustDeskInstallation(appPath: "/Applications/RustDesk.app", version: "1.4.9", supportsMacPrivacyMode: true),
                     "detects local RustDesk installation metadata cleanly")
        suite.expect(TailscaleQuickSupport.shouldRestoreDisplay(arguments: ["MacSuite", "--restore-display"])
                     && !TailscaleQuickSupport.shouldRestoreDisplay(arguments: ["--restore-display"])
                     && !TailscaleQuickSupport.shouldRestoreDisplay(arguments: ["MacSuite", "--selftest"]),
                     "recognizes --restore-display CLI argument safely")
    }
}
