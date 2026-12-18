// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum DeskHubTests {
    static func run(_ suite: TestSuite) {
        // 1. Safe defaults & config round-trip
        let defaults = DeskHubConfig()
        suite.expect(!defaults.enabled
                     && !defaults.allowRemoteInput
                     && !defaults.allowPowerControl
                     && defaults.preferredPort == DeskHubConfig.defaultPort,
                     "DeskHubConfig defaults to OFF with remote input and power control disabled")

        var custom = DeskHubConfig()
        custom.enabled = true
        custom.networkScope = .tailscaleOnly
        custom.preferredPort = 80 // below minPort -> clamped back to defaultPort
        custom.allowRemoteInput = true
        custom.allowPowerControl = true
        custom.incomingFolderPath = "  ~/Downloads/Hub  "
        let roundTrip = DeskHubConfig.decode(custom.encode())
        suite.expect(roundTrip.enabled
                     && roundTrip.networkScope == .tailscaleOnly
                     && roundTrip.preferredPort == DeskHubConfig.defaultPort
                     && roundTrip.allowRemoteInput
                     && roundTrip.allowPowerControl
                     && roundTrip.incomingFolderPath == "~/Downloads/Hub",
                     "DeskHubConfig clamps privileged ports, trims paths, and round-trips cleanly")

        let corrupted = DeskHubConfig.decode(Data("{invalid".utf8))
        suite.expect(corrupted == DeskHubConfig(),
                     "DeskHubConfig.decode falls back to safe defaults on corrupted data")

        // 2. Strict IP policy (LAN / Tailscale / Public Internet rejection)
        suite.expect(DeskHubIPPolicy.isAllowed(peerIP: "127.0.0.1", scope: .tailscaleOnly)
                     && DeskHubIPPolicy.isAllowed(peerIP: "::1", scope: .tailscaleOnly),
                     "DeskHubIPPolicy allows loopback in all scopes")
        suite.expect(DeskHubIPPolicy.isAllowed(peerIP: "100.92.212.68", scope: .tailscaleOnly)
                     && DeskHubIPPolicy.isAllowed(peerIP: "100.64.0.1", scope: .tailscaleOnly)
                     && DeskHubIPPolicy.isAllowed(peerIP: "100.127.255.254", scope: .tailscaleOnly)
                     && DeskHubIPPolicy.isAllowed(peerIP: "::ffff:100.68.91.10", scope: .tailscaleOnly)
                     && DeskHubIPPolicy.isAllowed(peerIP: "fd7a:115c:a1e0::1", scope: .tailscaleOnly),
                     "DeskHubIPPolicy allows Tailscale IPv4 CGNAT, IPv4-mapped IPv6, and Tailscale IPv6")
        suite.expect(DeskHubIPPolicy.isAllowed(peerIP: "192.168.1.50", scope: .lanAndTailscale)
                     && DeskHubIPPolicy.isAllowed(peerIP: "10.0.0.12", scope: .lanAndTailscale)
                     && DeskHubIPPolicy.isAllowed(peerIP: "172.16.4.8", scope: .lanAndTailscale)
                     && DeskHubIPPolicy.isAllowed(peerIP: "fe80::1%en0", scope: .lanAndTailscale)
                     && DeskHubIPPolicy.isAllowed(peerIP: "::ffff:192.168.0.25", scope: .lanAndTailscale),
                     "DeskHubIPPolicy allows private LAN IPs in lanAndTailscale scope")
        suite.expect(!DeskHubIPPolicy.isAllowed(peerIP: "192.168.1.50", scope: .tailscaleOnly)
                     && !DeskHubIPPolicy.isAllowed(peerIP: "10.0.0.12", scope: .tailscaleOnly)
                     && !DeskHubIPPolicy.isAllowed(peerIP: "fe80::1%en0", scope: .tailscaleOnly),
                     "DeskHubIPPolicy rejects private LAN IPs when scope is tailscaleOnly")
        for publicIP in ["8.8.8.8", "1.1.1.1", "140.238.32.60", "100.63.255.255", "100.128.0.1", "2001:4860:4860::8888", "not-an-ip"] {
            suite.expect(!DeskHubIPPolicy.isAllowed(peerIP: publicIP, scope: .lanAndTailscale)
                         && !DeskHubIPPolicy.isAllowed(peerIP: publicIP, scope: .tailscaleOnly),
                         "DeskHubIPPolicy rejects public or invalid IP \(publicIP)")
        }

        // 3. Rate limiter
        var limiter = DeskHubRateLimiter(maxFailures: 3, windowSeconds: 60, lockoutSeconds: 60)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        suite.expect(!limiter.isLocked(ip: "192.168.1.5", now: t0),
                     "Rate limiter starts unlocked")
        suite.expect(!limiter.recordFailure(ip: "192.168.1.5", now: t0)
                     && !limiter.recordFailure(ip: "192.168.1.5", now: t0.addingTimeInterval(2))
                     && limiter.recordFailure(ip: "192.168.1.5", now: t0.addingTimeInterval(4)),
                     "Rate limiter locks on 3rd failure within window")
        suite.expect(limiter.isLocked(ip: "::ffff:192.168.1.5", now: t0.addingTimeInterval(30)),
                     "Rate limiter normalizes IPv4-mapped IPv6 and enforces lockout")
        suite.expect(!limiter.isLocked(ip: "192.168.1.5", now: t0.addingTimeInterval(70)),
                     "Rate limiter unlocks after lockout expires")
        _ = limiter.recordFailure(ip: "10.0.0.2", now: t0)
        limiter.reset(ip: "10.0.0.2")
        suite.expect(!limiter.isLocked(ip: "10.0.0.2", now: t0),
                     "Rate limiter resets cleanly on successful pairing")

        var globalLimiter = DeskHubRateLimiter(maxFailures: 5, globalMaxFailures: 4, windowSeconds: 60, lockoutSeconds: 60)
        _ = globalLimiter.recordFailure(ip: "10.0.0.1", now: t0)
        _ = globalLimiter.recordFailure(ip: "10.0.0.2", now: t0)
        _ = globalLimiter.recordFailure(ip: "10.0.0.3", now: t0)
        suite.expect(globalLimiter.recordFailure(ip: "10.0.0.4", now: t0)
                     && globalLimiter.isLocked(ip: "10.0.0.99", now: t0.addingTimeInterval(5)),
                     "Rate limiter enforces global lockout across rotating source IPs")

        // 4. Crypto helpers
        let pin = DeskHubCryptoHelpers.generateSixDigitPIN()
        suite.expect(pin.count == 6 && pin.allSatisfy(\.isNumber),
                     "generateSixDigitPIN produces 6 ASCII digits")
        let tok = DeskHubCryptoHelpers.generateHexToken(byteCount: 32)
        suite.expect(tok.count == 64 && tok.allSatisfy { $0.isHexDigit },
                     "generateHexToken(32) produces 64 hex chars")
        suite.expect(DeskHubCryptoHelpers.constantTimeEquals("123456", "123456")
                     && !DeskHubCryptoHelpers.constantTimeEquals("123456", "123457")
                     && !DeskHubCryptoHelpers.constantTimeEquals("123456", "12345"),
                     "constantTimeEquals compares exact strings safely")

        // 5. Filename sanitizer & traversal defense
        suite.expect(DeskHubFilenameSanitizer.sanitize("../../etc/passwd") == "passwd",
                     "Filename sanitizer strips directory traversal")
        suite.expect(DeskHubFilenameSanitizer.sanitize("...hidden.txt") == "hidden.txt",
                     "Filename sanitizer strips leading dots")
        suite.expect(DeskHubFilenameSanitizer.sanitize("..") == "shared-file.bin",
                     "Filename sanitizer replaces bare dot segments with fallback")
        suite.expect(DeskHubFilenameSanitizer.sanitize("a/b\\c:d\u{0000}.png") == "c_d.png",
                     "Filename sanitizer removes path separators and control chars")

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("macsuite-deskhub-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let first = DeskHubFilenameSanitizer.uniqueDestinationURL(in: tempDir, rawFileName: "photo.jpg")
        suite.expect(first?.lastPathComponent == "photo.jpg",
                     "uniqueDestinationURL keeps clean filename when free")
        if let first {
            FileManager.default.createFile(atPath: first.path, contents: Data("x".utf8))
            let second = DeskHubFilenameSanitizer.uniqueDestinationURL(in: tempDir, rawFileName: "photo.jpg")
            suite.expect(second?.lastPathComponent == "photo (1).jpg",
                         "uniqueDestinationURL appends numeric suffix on collision")
        }

        // 6. HTTP parser & CSRF same-origin check
        let rawReq = "POST /api/drop/upload?name=hello%20world.txt HTTP/1.1\r\nHost: 192.168.1.10:18765\r\nCookie: a=1; deskhub_sid=abc123\r\nContent-Length: 42\r\nX-DeskHub-CSRF: tok99\r\n\r\nBODY"
        if let parsed = DeskHubHTTPParser.parseHead(from: Data(rawReq.utf8)) {
            suite.expect(parsed.head.method == "POST"
                         && parsed.head.path == "/api/drop/upload"
                         && parsed.head.queryItems["name"] == "hello world.txt"
                         && parsed.head.cookie(named: "deskhub_sid") == "abc123"
                         && parsed.head.header("x-deskhub-csrf") == "tok99"
                         && parsed.head.contentLength == 42,
                         "DeskHubHTTPParser decodes method, query, cookies, headers, and content length")
        } else {
            suite.expect(false, "DeskHubHTTPParser should parse valid HTTP request head")
        }

        let badLen = "POST /api/pair HTTP/1.1\r\nContent-Length: -5\r\n\r\n"
        suite.expect(DeskHubHTTPParser.parseHead(from: Data(badLen.utf8)) == nil,
                     "DeskHubHTTPParser rejects negative Content-Length")

        let chunkedReq = "POST /api/pair HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
        suite.expect(DeskHubHTTPParser.parseHead(from: Data(chunkedReq.utf8)) == nil,
                     "DeskHubHTTPParser rejects Transfer-Encoding framing")

        let dupLen = "POST /api/pair HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 10\r\n\r\n"
        suite.expect(DeskHubHTTPParser.parseHead(from: Data(dupLen.utf8)) == nil,
                     "DeskHubHTTPParser rejects duplicate Content-Length headers")

        let badHeaderLine = "GET / HTTP/1.1\r\nNotAValidHeaderLine\r\n\r\n"
        suite.expect(DeskHubHTTPParser.parseHead(from: Data(badHeaderLine.utf8)) == nil,
                     "DeskHubHTTPParser rejects malformed header lines")

        suite.expect(DeskHubHTTPParser.isSameOriginAllowed(origin: "http://192.168.1.10:18765", hostHeader: "192.168.1.10:18765")
                     && DeskHubHTTPParser.isSameOriginAllowed(origin: nil, hostHeader: "192.168.1.10:18765")
                     && !DeskHubHTTPParser.isSameOriginAllowed(origin: "https://evil.example.com", hostHeader: "192.168.1.10:18765")
                     && !DeskHubHTTPParser.isSameOriginAllowed(origin: "javascript:alert(1)", hostHeader: "192.168.1.10:18765"),
                     "DeskHubHTTPParser.isSameOriginAllowed blocks cross-origin and non-HTTP origins")

        // 7. Pasteboard privacy markers
        suite.expect(DeskHubPasteboardPrivacy.shouldExclude(pasteboardTypeNames: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"])
                     && DeskHubPasteboardPrivacy.shouldExclude(pasteboardTypeNames: ["com.agilebits.onepassword"])
                     && !DeskHubPasteboardPrivacy.shouldExclude(pasteboardTypeNames: ["public.utf8-plain-text", "public.rtf"]),
                     "DeskHubPasteboardPrivacy filters concealed/password-manager items without blocking normal text")

        // 8. Web UI XSS escaping, external script separation & manifest validity
        let html = DeskHubWebUI.indexHTML(hostName: "My </SCRIPT><script>Mac\"</script>")
        suite.expect(!html.contains("<title>My </SCRIPT>")
                     && html.contains("&lt;/SCRIPT&gt;")
                     && html.contains("<script src=\"/app.js\" defer></script>")
                     && !html.contains("<script>"),
                     "DeskHubWebUI escapes HTML special characters and loads JS externally without inline script tags")
        suite.expect(DeskHubWebUI.appJS().contains("deskhub-host"),
                     "DeskHubWebUI.appJS reads host metadata cleanly")
        let manifestData = Data(DeskHubWebUI.manifestJSON(hostName: "Hong's \"Mac\" </script>").utf8)
        suite.expect((try? JSONSerialization.jsonObject(with: manifestData)) is [String: Any],
                     "DeskHubWebUI.manifestJSON produces valid JSON")

        // 9. Strings localization, typography & trademark hygiene + catalog wiring
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.deskHub(lang)
            let combined = [s.pageTitle, s.subtitle, s.hubDescription, s.enableCaption, s.qrCaption, s.securityFooter].joined(separator: " ")
            suite.expect(!s.pageTitle.isEmpty && !s.hubDescription.isEmpty,
                         "DeskHubStrings populated for \(lang.rawValue)")
            suite.expect(!combined.contains("—") && !combined.contains("'"),
                         "DeskHubStrings avoids em-dash and straight apostrophe for \(lang.rawValue)")
            suite.expect(!combined.lowercased().contains("twindesk") && !combined.lowercased().contains("snumood"),
                         "DeskHubStrings excludes third-party trademarks and internal names for \(lang.rawValue)")
        }

        suite.expect(AppFeature.deskHub.group == .tools
                     && AppFeature.deskHub.permissions.isEmpty
                     && !AppFeature.deskHub.monitorsPermissionChanges
                     && AppFeature.deskHub.energyProfile == .idle,
                     "AppFeature.deskHub is registered under tools with idle profile and zero mandatory permissions")
    }
}
