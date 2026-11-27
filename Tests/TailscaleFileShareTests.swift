// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum TailscaleFileShareTests {
    static func run(_ suite: TestSuite) {
        // 1. Safe HTTPS port selection fails closed, honors Foreground sessions, and requires explicit ownership
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: nil) == nil,
                     "fails closed when serve status JSON is missing")
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: Data("invalid".utf8)) == nil,
                     "fails closed when serve status JSON is malformed")
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: Data("{}".utf8)) == 8443,
                     "picks 8443 when serve status is a valid empty JSON object")

        let existingStatus = """
        {
          "TCP": {
            "6767": { "TCPForward": "127.0.0.1:6767" },
            "8443": { "HTTPS": true },
            "8765": { "HTTPS": true }
          },
          "Web": {
            "node-a.example.ts.net:8443": {
              "Handlers": { "/": { "Proxy": "http://127.0.0.1:3000" } }
            }
          }
        }
        """.data(using: .utf8)!
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: existingStatus) == 10000,
                     "skips occupied 8443 and chooses unused Funnel-compatible port 10000")

        let foregroundBusyStatus = """
        {
          "Foreground": {
            "sess1": {
              "TCP": { "8443": { "HTTPS": true } }
            }
          }
        }
        """.data(using: .utf8)!
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: foregroundBusyStatus) == 10000,
                     "treats Foreground tailscale serve/funnel ports as busy")

        let ownedStatus = """
        {
          "TCP": { "8443": { "HTTPS": true } },
          "Web": {
            "node-a.example.ts.net:8443": {
              "Handlers": { "/macsuite-share": { "Proxy": "http://127.0.0.1:51234" } }
            }
          }
        }
        """.data(using: .utf8)!
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: ownedStatus, ownedRecord: nil) == 10000,
                     "never reuses /macsuite-share port without explicit persisted ownership record")
        let ownedRec = TailscaleShareMountRecord(scope: .funnel, httpsPort: 8443, mountPath: "/macsuite-share")
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: ownedStatus, ownedRecord: ownedRec) == 8443,
                     "reuses port only when it matches MacSuite's persisted ownedRecord and sole handler")
        suite.expect(!TailscaleFileShareSupport.statusConfirmsUnmounted(serveStatusJSON: ownedStatus, record: ownedRec),
                     "statusConfirmsUnmounted returns false while handler is still present")
        suite.expect(TailscaleFileShareSupport.statusConfirmsUnmounted(serveStatusJSON: Data("{}".utf8), record: ownedRec),
                     "statusConfirmsUnmounted returns true once handler is absent")
        suite.expect(TailscaleFileShareSupport.statusConfirmsUnmounted(serveStatusJSON: Data("{\"Web\":123}".utf8), record: ownedRec) == false,
                     "statusConfirmsUnmounted fails closed on malformed Web JSON type")
        let ownedPlusForeground = """
        {
          "TCP": { "8443": { "HTTPS": true } },
          "Web": { "node-a.example.ts.net:8443": { "Handlers": { "/macsuite-share": { "Proxy": "http://127.0.0.1:51234" } } } },
          "Foreground": { "s1": { "TCP": { "8443": { "HTTPS": true } } } }
        }
        """.data(using: .utf8)!
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: ownedPlusForeground, ownedRecord: ownedRec) == 10000,
                     "never reuses owned port when a Foreground session also occupies it")
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: Data("{\"TCP\":[]}".utf8)) == nil,
                     "fails closed when TCP field has unexpected JSON type")

        let allBusyStatus = """
        {
          "TCP": { "443": { "HTTPS": true }, "8443": { "HTTPS": true }, "10000": { "HTTPS": true } }
        }
        """.data(using: .utf8)!
        suite.expect(TailscaleFileShareSupport.selectSafeHTTPSPort(serveStatusJSON: allBusyStatus) == nil,
                     "returns nil rather than overwriting when all Funnel ports are busy")

        // 2. CLI arguments are isolated to --https + --set-path (never reset!)
        let mountArgs = TailscaleFileShareSupport.mountArguments(scope: .funnel, httpsPort: 8443, localPort: 54321)
        suite.expect(mountArgs == ["funnel", "--bg", "--yes", "--https=8443", "--set-path=/macsuite-share", "http://127.0.0.1:54321"],
                     "builds exact isolated funnel mount arguments")
        let unmountArgs = TailscaleFileShareSupport.unmountArguments(scope: .tailnet, httpsPort: 10000)
        suite.expect(unmountArgs == ["serve", "--https=10000", "--set-path=/macsuite-share", "off"],
                     "builds exact isolated serve unmount arguments without touching other services")

        // 3. Share URL building & RFC 5987 Korean filename header
        let url = TailscaleFileShareSupport.buildShareURL(
            dnsName: "mac-studio.example.ts.net.",
            httpsPort: 8443,
            token: "0123456789abcdef0123456789abcdef",
            fileName: "보고서 최종.pdf"
        )
        suite.expect(url?.scheme == "https" && url?.host == "mac-studio.example.ts.net" && url?.port == 8443,
                     "builds valid HTTPS Tailscale share URL with trimmed trailing dot")
        let url443 = TailscaleFileShareSupport.buildShareURL(
            dnsName: "mac-studio.example.ts.net",
            httpsPort: 443,
            token: "0123456789abcdef0123456789abcdef",
            fileName: "a.txt"
        )
        suite.expect(url443?.absoluteString == "https://mac-studio.example.ts.net/macsuite-share/0123456789abcdef0123456789abcdef/a.txt",
                     "omits :443 on standard HTTPS port")
        suite.expect(TailscaleFileShareSupport.buildShareURL(dnsName: "bad host/evil", httpsPort: 8443, token: "0123456789abcdef", fileName: "a.txt") == nil,
                     "rejects invalid DNS hostnames")

        let disp = TailscaleFileShareSupport.contentDispositionHeader(for: "회의록\r\nInjected: yes.pdf")
        suite.expect(!disp.contains("\r") && !disp.contains("\n") && disp.contains("filename*=UTF-8''"),
                     "strips CRLF injection and includes RFC 5987 UTF-8 filename")

        // 4. Token extraction works for both stripped and full mount paths & rejects traversal
        let tok = "abcdef0123456789abcdef0123456789"
        suite.expect(TailscaleFileShareSupport.extractToken(fromRequestPath: "/\(tok)/report.pdf") == tok,
                     "extracts token when Tailscale strips /macsuite-share prefix")
        suite.expect(TailscaleFileShareSupport.extractToken(fromRequestPath: "/macsuite-share/\(tok)/report.pdf?dl=1") == tok,
                     "extracts token when full /macsuite-share prefix is preserved")
        suite.expect(TailscaleFileShareSupport.extractToken(fromRequestPath: "/../../etc/passwd") == nil,
                     "rejects path traversal")

        // 5. HTTP request & Range parsing + link-preview bot filter
        let rawReq = "GET /\(tok)/file.zip HTTP/1.1\r\nHost: example.ts.net\r\nRange: bytes=0-1023\r\nUser-Agent: Mozilla/5.0\r\n\r\n"
        let parsed = TailscaleFileShareSupport.parseHTTPRequest(Data(rawReq.utf8))
        suite.expect(parsed?.method == "GET" && parsed?.headers["range"] == "bytes=0-1023",
                     "parses HTTP request method and lowercased headers")
        let range = TailscaleFileShareSupport.parseRangeHeader("bytes=0-1023", fileSize: 5000)
        suite.expect(range == TailscaleByteRange(start: 0, end: 1023),
                     "parses standard byte range")
        let suffixRange = TailscaleFileShareSupport.parseRangeHeader("bytes=-500", fileSize: 5000)
        suite.expect(suffixRange == TailscaleByteRange(start: 4500, end: 4999),
                     "parses suffix byte range")
        suite.expect(TailscaleFileShareSupport.parseRangeHeader("bytes=6000-7000", fileSize: 5000) == nil,
                     "rejects out-of-bounds byte range")
        suite.expect(TailscaleFileShareSupport.isLinkPreviewBot(userAgent: "facebookexternalhit/1.1"),
                     "detects link-preview scrapers")
        suite.expect(TailscaleFileShareSupport.isLinkPreviewBot(userAgent: "kakaotalk-scrap/1.0"),
                     "detects KakaoTalk link-preview scraper")
        suite.expect(!TailscaleFileShareSupport.isLinkPreviewBot(userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X)"),
                     "allows ordinary web browsers")

        // 6. Extended TTL options (up to 30 days + unlimited until manually stopped)
        suite.expect(TailscaleShareTTL.days3.rawValue == 72 * 60 && TailscaleShareTTL.days7.rawValue == 168 * 60
                     && TailscaleShareTTL.days30.rawValue == 720 * 60 && TailscaleShareTTL.unlimited.rawValue == 0,
                     "extended TTL options cover 3d, 7d, 30d and unlimited (0)")
        suite.expect(TailscaleShareTTL.unlimited.isUnlimited && TailscaleShareTTL.unlimited.seconds == nil
                     && TailscaleShareTTL.days30.seconds == TimeInterval(30 * 86400),
                     "unlimited TTL has nil seconds while 30d maps to 30 full days")
        suite.expect(TailscaleShareTTL.sanitized(0) == .unlimited && TailscaleShareTTL.sanitized(43200) == .days30
                     && TailscaleShareTTL.sanitized(-5) == .hour1,
                     "sanitized accepts extended TTL values and falls back cleanly for invalid values")
        let now = Date()
        suite.expect(TailscaleShareTTL.unlimited.expirationDate(from: now) == nil
                     && TailscaleShareTTL.days30.expirationDate(from: now) == now.addingTimeInterval(30 * 86400),
                     "expirationDate returns nil for unlimited and exact +30d offset for days30")
        suite.expect(TailscaleShareTTL.unlimited.label(korean: true).contains("무제한")
                     && TailscaleShareTTL.days30.label(korean: false) == "30 days",
                     "TTL labels format Korean and English cleanly")

        // 7. Cloudflare Quick Tunnel URL validation, Funnel enable URL parsing & LAN share URLs
        let cfLog = """
        2026-11-27T00:00:01Z INF Requesting new quick Tunnel on https://api.trycloudflare.com
        2026-11-27T00:00:02Z INF |  https://bright-forest-4821.trycloudflare.com  |
        2026-11-27T00:00:03Z INF Registered tunnel connection connIndex=0
        """
        let extractedCF = TailscaleFileShareSupport.extractCloudflaredQuickTunnelURL(fromLogLine: cfLog)
        suite.expect(extractedCF?.host == "bright-forest-4821.trycloudflare.com",
                     "extracts trycloudflare.com tunnel URL while rejecting api.trycloudflare.com")
        suite.expect(TailscaleFileShareSupport.extractCloudflaredQuickTunnelURL(fromLogLine: "https://api.trycloudflare.com") == nil,
                     "strictly rejects api.trycloudflare.com as a tunnel URL")
        suite.expect(TailscaleFileShareSupport.isCloudflaredConnectionRegistered(inLogLine: cfLog),
                     "detects cloudflared Registered tunnel connection readiness log")

        let funnelOut = "Funnel is not enabled. To enable, visit:\n  https://login.tailscale.com/f/funnel?node=n12345abc\n"
        suite.expect(TailscaleFileShareSupport.extractTailscaleFunnelEnableURL(fromOutput: funnelOut)?.absoluteString
                     == "https://login.tailscale.com/f/funnel?node=n12345abc",
                     "extracts Tailscale Funnel activation URL from CLI output")

        let lanURL = TailscaleFileShareSupport.buildLANShareURL(
            localIP: "192.168.1.42", port: 54321, token: tok, fileName: "문서.pdf"
        )
        suite.expect(lanURL?.scheme == "http" && lanURL?.host == "192.168.1.42" && lanURL?.port == 54321,
                     "builds direct local Wi-Fi/LAN HTTP share URL")

        // 8. v1.4.0 cloudflared auto-install tar-slip validation, DoH DNS parsing, and browser HTML landing page
        suite.expect(TailscaleFileShareSupport.isSafeTarMemberPath("cloudflared")
                     && TailscaleFileShareSupport.isSafeTarMemberPath("./cloudflared")
                     && !TailscaleFileShareSupport.isSafeTarMemberPath("../cloudflared")
                     && !TailscaleFileShareSupport.isSafeTarMemberPath("/usr/local/bin/cloudflared")
                     && !TailscaleFileShareSupport.isSafeTarMemberPath("a/../cloudflared"),
                     "tar-slip guard blocks path traversal and absolute paths while accepting normal archive paths")

        let dohJSON = """
        {"Status":0,"Answer":[{"name":"test.trycloudflare.com.","type":1,"TTL":60,"data":"104.16.1.2"},{"name":"test.trycloudflare.com.","type":5,"TTL":60,"data":"cname.example.com."}]}
        """.data(using: .utf8)!
        suite.expect(TailscaleFileShareSupport.parseDoHAnswerIPs(from: dohJSON) == ["104.16.1.2"],
                     "DoH JSON parser extracts A/AAAA IP answers and ignores CNAME records")
        suite.expect(TailscaleFileShareSupport.parseDoHAnswerIPs(from: Data("{\"Status\":3}".utf8)).isEmpty,
                     "DoH JSON parser returns empty array on NXDOMAIN (Status != 0)")

        suite.expect(TailscaleFileShareSupport.isDirectDownloadQuery(path: "/macsuite-share/\(tok)/a.pdf?dl=1")
                     && !TailscaleFileShareSupport.isDirectDownloadQuery(path: "/macsuite-share/\(tok)/a.pdf"),
                     "detects ?dl=1 direct download query flag")
        suite.expect(TailscaleFileShareSupport.shouldServeBrowserLandingPage(
            request: TailscaleParsedHTTPRequest(
                method: "GET",
                path: "/macsuite-share/\(tok)/a.pdf",
                headers: ["accept": "text/html,application/xhtml+xml", "user-agent": "Mozilla/5.0"]
            )
        ), "serves browser landing page for ordinary GET text/html browser navigation")
        suite.expect(!TailscaleFileShareSupport.shouldServeBrowserLandingPage(
            request: TailscaleParsedHTTPRequest(
                method: "GET",
                path: "/macsuite-share/\(tok)/a.pdf?dl=1",
                headers: ["accept": "text/html", "user-agent": "Mozilla/5.0"]
            )
        ) && !TailscaleFileShareSupport.shouldServeBrowserLandingPage(
            request: TailscaleParsedHTTPRequest(
                method: "GET",
                path: "/macsuite-share/\(tok)/a.pdf",
                headers: ["accept": "*/*", "user-agent": "curl/8.7.1"]
            )
        ), "streams raw file bytes for ?dl=1 and curl/CLI requests")

        let regularHTML = TailscaleFileShareSupport.renderDownloadLandingHTML(
            fileName: "<script>alert(1)</script>.pdf",
            formattedSize: "1.2 MB",
            remainingSummary: "1h",
            oneTimeOnly: false,
            korean: true
        )
        let oneTimeHTML = TailscaleFileShareSupport.renderDownloadLandingHTML(
            fileName: "secret.zip",
            formattedSize: "4.0 MB",
            remainingSummary: "1h",
            oneTimeOnly: true,
            korean: true
        )
        suite.expect(!regularHTML.contains("<script>alert(1)")
                     && regularHTML.contains("&lt;script&gt;alert(1)")
                     && TailscaleFileShareSupport.htmlEscaped("<b>\"a&b\"</b>") == "&lt;b&gt;&quot;a&amp;b&quot;&lt;/b&gt;"
                     && regularHTML.contains("href=\"?dl=1\"")
                     && !regularHTML.contains("href=\"/"),
                     "browser landing page escapes XSS and uses relative ?dl=1 URL (works behind Tailscale /macsuite-share prefix)")
        suite.expect(oneTimeHTML.contains("method=\"POST\" action=\"\"") && !oneTimeHTML.contains("window.location.href"),
                     "one-time landing page uses relative POST action=\"\" so browser/chat prefetches never burn the link and Tailscale prefix stays intact")
    }
}
