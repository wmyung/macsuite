// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import Security

enum TailscaleShareScope: String, CaseIterable, Identifiable, Codable {
    /// Public HTTPS URL via Cloudflare Quick Tunnel (`cloudflared tunnel --url`, NO Tailscale needed!).
    case cloudflareQuick
    /// Public HTTPS URL via `tailscale funnel` (anyone on the internet can download).
    case funnel
    /// Tailnet-only HTTPS URL via `tailscale serve` (devices/users in your Tailnet only).
    case tailnet
    /// Local Wi-Fi / LAN plain HTTP URL (same network, zero internet dependencies).
    case lan

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> TailscaleShareScope {
        guard let raw, let scope = TailscaleShareScope(rawValue: raw) else { return .cloudflareQuick }
        return scope
    }

    var cliSubcommand: String {
        self == .funnel ? "funnel" : "serve"
    }

    var usesTailscale: Bool {
        self == .funnel || self == .tailnet
    }

    func label(korean: Bool) -> String {
        switch self {
        case .cloudflareQuick: return korean ? "Cloudflare 공개 (추천)" : "Cloudflare Public (Recommended)"
        case .funnel: return korean ? "Tailscale Funnel (공개)" : "Tailscale Funnel (Public)"
        case .tailnet: return korean ? "Tailnet 전용" : "Tailnet Only"
        case .lan: return korean ? "로컬 Wi-Fi (LAN)" : "Local Wi-Fi (LAN)"
        }
    }
}

enum TailscaleShareTTL: Int, CaseIterable, Identifiable {
    case minutes15 = 15
    case hour1 = 60
    case hours6 = 360
    case hours24 = 1440
    case days3 = 4320
    case days7 = 10080
    case days30 = 43200
    /// Stays active until the user manually revokes it or quits MacSuite (no automatic timer expiry).
    case unlimited = 0

    var id: Int { rawValue }

    var isUnlimited: Bool { self == .unlimited }

    var seconds: TimeInterval? {
        guard self != .unlimited else { return nil }
        return TimeInterval(rawValue) * 60
    }

    func expirationDate(from start: Date) -> Date? {
        guard let seconds else { return nil }
        return start.addingTimeInterval(seconds)
    }

    static func sanitized(_ minutes: Int) -> TailscaleShareTTL {
        TailscaleShareTTL(rawValue: minutes) ?? .hour1
    }

    func label(korean: Bool) -> String {
        switch self {
        case .minutes15: return korean ? "15분" : "15 min"
        case .hour1: return korean ? "1시간" : "1 hour"
        case .hours6: return korean ? "6시간" : "6 hours"
        case .hours24: return korean ? "24시간" : "24 hours"
        case .days3: return korean ? "3일" : "3 days"
        case .days7: return korean ? "7일" : "7 days"
        case .days30: return korean ? "30일" : "30 days"
        case .unlimited: return korean ? "무제한 (수동 중지 전까지)" : "Unlimited (until stopped)"
        }
    }
}

struct TailscaleShareMountRecord: Codable, Equatable {
    let scope: TailscaleShareScope
    let httpsPort: Int
    let mountPath: String
}

struct TailscaleParsedHTTPRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String] // lowercased header names
}

struct TailscaleByteRange: Equatable {
    let start: UInt64
    let end: UInt64
    var length: UInt64 { end - start + 1 }
}

/// Pure, unit-testable HTTP parsing, port selection, URL building, RFC 5987 header
/// encoding, and Tailscale CLI argument construction for temporary file sharing.
enum TailscaleFileShareSupport {
    static let mountPath = "/macsuite-share"

    /// Tailscale Funnel permits only HTTPS ports 443, 8443, and 10000.
    /// Prefer 8443 and 10000 first so we stay out of the way of port 443 web apps.
    static let candidateHTTPSPorts: [Int] = [8443, 10000, 443]

    /// Known chat/social link-preview scrapers blocked from touching temporary share links
    /// so sharing a link in KakaoTalk/Slack/Discord/iMessage never leaks or burns a 1-time link.
    private static let linkPreviewBotNeedles: [String] = [
        "kakaotalk-scrap",
        "slackbot",
        "telegrambot",
        "whatsapp",
        "discordbot",
        "twitterbot",
        "facebookexternalhit",
        "facebot",
        "linkedinbot",
        "applebot",
        "googlebot",
        "bingbot",
    ]

    static func generateSecureToken(byteCount: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: max(16, byteCount))
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }

    /// Selects a safe HTTPS port from `[8443, 10000, 443]` using `tailscale serve status --json`.
    /// Fails closed (returns `nil`) if status JSON is unavailable or unparseable so we NEVER
    /// risk adding public Funnel to a port already hosting a user's private Tailscale service.
    /// Inspects both background (`TCP`/`Web`) and foreground (`Foreground.*`) sessions, and
    /// reuses a busy port ONLY if it matches our explicitly persisted `ownedRecord` whose sole
    /// handler is `/macsuite-share`.
    static func selectSafeHTTPSPort(serveStatusJSON: Data?,
                                    ownedRecord: TailscaleShareMountRecord? = nil) -> Int? {
        guard let serveStatusJSON,
              let root = try? JSONSerialization.jsonObject(with: serveStatusJSON) as? [String: Any] else {
            return nil
        }

        var busyPorts = Set<Int>()
        var foregroundBusyPorts = Set<Int>()
        var verifiedOwnedPort: Int?

        func collectPorts(from container: [String: Any], allowOwnedMatch: Bool, into targetSet: inout Set<Int>) -> Bool {
            if let rawTCP = container["TCP"] {
                guard let tcp = rawTCP as? [String: Any] else { return false }
                for key in tcp.keys {
                    if let port = Int(key) {
                        targetSet.insert(port)
                    }
                }
            }

            if let rawWeb = container["Web"] {
                guard let web = rawWeb as? [String: Any] else { return false }
                for (hostPort, rawConfig) in web {
                    guard let colon = hostPort.lastIndex(of: ":"),
                          let port = Int(hostPort[hostPort.index(after: colon)...]) else { continue }
                    targetSet.insert(port)
                    if allowOwnedMatch,
                       let ownedRecord,
                       ownedRecord.httpsPort == port {
                        guard let config = rawConfig as? [String: Any],
                              let handlers = config["Handlers"] as? [String: Any] else { return false }
                        let keys = Set(handlers.keys)
                        if keys == [ownedRecord.mountPath] || keys == ["\(ownedRecord.mountPath)/"] {
                            verifiedOwnedPort = port
                        }
                    }
                }
            }
            return true
        }

        guard collectPorts(from: root, allowOwnedMatch: true, into: &busyPorts) else {
            return nil
        }

        if let rawForeground = root["Foreground"] {
            guard let foreground = rawForeground as? [String: Any] else { return nil }
            for value in foreground.values {
                guard let sessionDict = value as? [String: Any] else { return nil }
                guard collectPorts(from: sessionDict, allowOwnedMatch: false, into: &foregroundBusyPorts) else {
                    return nil
                }
            }
        }
        busyPorts.formUnion(foregroundBusyPorts)

        if let owned = verifiedOwnedPort,
           !foregroundBusyPorts.contains(owned),
           candidateHTTPSPorts.contains(owned) {
            return owned
        }
        return candidateHTTPSPorts.first { !busyPorts.contains($0) }
    }

    /// Returns true ONLY when `serve status --json` is valid and proves `record.mountPath`
    /// is no longer present on `record.httpsPort`. Fails closed on malformed JSON structure.
    static func statusConfirmsUnmounted(serveStatusJSON: Data?, record: TailscaleShareMountRecord) -> Bool {
        guard let serveStatusJSON,
              let root = try? JSONSerialization.jsonObject(with: serveStatusJSON) as? [String: Any] else {
            return false
        }
        guard let rawWeb = root["Web"] else {
            return true
        }
        guard let web = rawWeb as? [String: Any] else {
            return false
        }
        for (hostPort, rawConfig) in web {
            guard let colon = hostPort.lastIndex(of: ":"),
                  let port = Int(hostPort[hostPort.index(after: colon)...]),
                  port == record.httpsPort else { continue }
            guard let config = rawConfig as? [String: Any],
                  let handlers = config["Handlers"] as? [String: Any] else {
                return false
            }
            if handlers[record.mountPath] != nil || handlers["\(record.mountPath)/"] != nil {
                return false
            }
        }
        return true
    }

    /// Builds exact, zero-shell arguments for `tailscale funnel` / `tailscale serve`.
    static func mountArguments(scope: TailscaleShareScope,
                               httpsPort: Int,
                               localPort: UInt16,
                               mountPath: String = mountPath) -> [String] {
        [
            scope.cliSubcommand,
            "--bg",
            "--yes",
            "--https=\(httpsPort)",
            "--set-path=\(mountPath)",
            "http://127.0.0.1:\(localPort)",
        ]
    }

    static func unmountArguments(scope: TailscaleShareScope,
                                 httpsPort: Int,
                                 mountPath: String = mountPath) -> [String] {
        [
            scope.cliSubcommand,
            "--https=\(httpsPort)",
            "--set-path=\(mountPath)",
            "off",
        ]
    }

    /// Builds zero-shell arguments for `cloudflared` Quick Tunnel.
    /// Points `--config` at an empty temp file so any user `~/.cloudflared/config.yml` cannot interfere.
    static func cloudflaredArguments(localPort: UInt16,
                                     emptyConfigPath: String,
                                     forceHTTP2: Bool = false) -> [String] {
        var args = [
            "tunnel",
            "--no-autoupdate",
            "--config", emptyConfigPath,
            "--url", "http://127.0.0.1:\(localPort)",
        ]
        if forceHTTP2 {
            args.append(contentsOf: ["--protocol", "http2"])
        }
        return args
    }

    /// Extracts a validated Quick Tunnel URL (`https://<subdomain>.trycloudflare.com`) from `cloudflared` logs.
    /// Strictly rejects `api.trycloudflare.com` (which appears in cloudflared error logs) and any path/query suffix.
    static func extractCloudflaredQuickTunnelURL(fromLogLine line: String) -> URL? {
        guard let regex = try? NSRegularExpression(
            pattern: #"https://[a-z0-9][a-z0-9-]*\.trycloudflare\.com\b"#,
            options: [.caseInsensitive]
        ) else {
            return nil
        }
        let ns = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            let raw = ns.substring(with: match.range).lowercased()
            guard let url = URL(string: raw),
                  url.scheme == "https",
                  let host = url.host?.lowercased(),
                  host.hasSuffix(".trycloudflare.com") else {
                continue
            }
            let subdomain = String(host.dropLast(".trycloudflare.com".count))
            guard !subdomain.isEmpty,
                  subdomain != "api",
                  !subdomain.contains("."),
                  subdomain.unicodeScalars.allSatisfy({ ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "-" }) else {
                continue
            }
            return url
        }
        return nil
    }

    /// Returns true when `cloudflared` logs confirm an active edge tunnel registration.
    static func isCloudflaredConnectionRegistered(inLogLine line: String) -> Bool {
        line.localizedCaseInsensitiveContains("Registered tunnel connection")
    }

    /// Extracts Tailscale's Funnel enablement link (`https://login.tailscale.com/f/funnel...`)
    /// from combined stdout+stderr output when Funnel is not yet enabled on the tailnet.
    static func extractTailscaleFunnelEnableURL(fromOutput text: String) -> URL? {
        guard let range = text.range(
            of: #"https://login\.tailscale\.com/f/funnel[^\s"'<>)]*"#,
            options: .regularExpression
        ) else {
            return nil
        }
        let raw = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
        guard let url = URL(string: raw),
              url.scheme == "https",
              url.host?.lowercased() == "login.tailscale.com" else {
            return nil
        }
        return url
    }

    /// Builds a download URL hosted behind a Cloudflare Quick Tunnel.
    static func buildCloudflareShareURL(tunnelBaseURL: URL,
                                        token: String,
                                        fileName: String,
                                        mountPath: String = mountPath) -> URL? {
        guard let host = tunnelBaseURL.host?.lowercased(),
              extractCloudflaredQuickTunnelURL(fromLogLine: "https://\(host)") != nil,
              !token.isEmpty else {
            return nil
        }
        let safeFile = sanitizeDisplayFileName(fileName)
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        let encodedName = safeFile.addingPercentEncoding(withAllowedCharacters: allowed) ?? "download"
        let cleanMount = mountPath.hasPrefix("/") ? mountPath : "/\(mountPath)"
        return URL(string: "https://\(host)\(cleanMount)/\(token)/\(encodedName)")
    }

    /// Builds a same-network plain HTTP download URL (`http://<local-ip>:<port>/macsuite-share/<token>/<file>`).
    static func buildLANShareURL(localIP: String,
                                 port: UInt16,
                                 token: String,
                                 fileName: String,
                                 mountPath: String = mountPath) -> URL? {
        let host = localIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, port > 0, !token.isEmpty else { return nil }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return nil }
        let safeFile = sanitizeDisplayFileName(fileName)
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        let encodedName = safeFile.addingPercentEncoding(withAllowedCharacters: allowed) ?? "download"
        let cleanMount = mountPath.hasPrefix("/") ? mountPath : "/\(mountPath)"
        return URL(string: "http://\(host):\(port)\(cleanMount)/\(token)/\(encodedName)")
    }

    /// Builds the external HTTPS download URL for a shared file.
    static func buildShareURL(dnsName: String,
                              httpsPort: Int,
                              token: String,
                              fileName: String,
                              mountPath: String = mountPath) -> URL? {
        let host = dnsName.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n"))
        guard !host.isEmpty,
              host.unicodeScalars.allSatisfy({ s in
                  (s >= "a" && s <= "z") || (s >= "A" && s <= "Z")
                      || (s >= "0" && s <= "9") || s == "-" || s == "."
              }) else {
            return nil
        }
        guard !token.isEmpty else { return nil }
        let safeFile = sanitizeDisplayFileName(fileName)
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        let encodedName = safeFile.addingPercentEncoding(withAllowedCharacters: allowed) ?? "download"
        let portSuffix = (httpsPort == 443) ? "" : ":\(httpsPort)"
        let cleanMount = mountPath.hasPrefix("/") ? mountPath : "/\(mountPath)"
        return URL(string: "https://\(host)\(portSuffix)\(cleanMount)/\(token)/\(encodedName)")
    }

    static func sanitizeDisplayFileName(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? "file" : stripped
    }

    /// RFC 6266 + RFC 5987 safe `Content-Disposition` header supporting Korean/Unicode filenames.
    static func contentDispositionHeader(for fileName: String) -> String {
        let safe = sanitizeDisplayFileName(fileName)
        let asciiFallback = String(safe.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            if v >= 0x20 && v <= 0x7E && scalar != "\"" && scalar != "\\" && scalar != ";" {
                return Character(scalar)
            }
            return "_"
        })
        let fallback = asciiFallback.trimmingCharacters(in: CharacterSet(charactersIn: "_."))
            .isEmpty ? "download" : asciiFallback
        var rfc5987Allowed = CharacterSet.alphanumerics
        rfc5987Allowed.insert(charactersIn: "-._~")
        let encoded = safe.addingPercentEncoding(withAllowedCharacters: rfc5987Allowed) ?? fallback
        return "attachment; filename=\"\(fallback)\"; filename*=UTF-8''\(encoded)"
    }

    /// Extracts the share token from an incoming HTTP request path, supporting both
    /// Tailscale-stripped paths (`/<token>/...`) and full mounted paths (`/macsuite-share/<token>/...`).
    static func extractToken(fromRequestPath rawPath: String, mountPath: String = mountPath) -> String? {
        let pathOnly = rawPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? rawPath
        let components = pathOnly.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return nil }
        let cleanMountSegment = mountPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let tokenCandidate: String
        if components.first == cleanMountSegment {
            guard components.count >= 2 else { return nil }
            tokenCandidate = components[1]
        } else {
            tokenCandidate = components[0]
        }
        guard tokenCandidate.count >= 16,
              tokenCandidate.count <= 128,
              tokenCandidate.unicodeScalars.allSatisfy({ s in
                  (s >= "a" && s <= "f") || (s >= "0" && s <= "9") || (s >= "A" && s <= "F")
              }) else {
            return nil
        }
        return tokenCandidate
    }

    static func parseHTTPRequest(_ data: Data) -> TailscaleParsedHTTPRequest? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let headerBlock = text.components(separatedBy: "\r\n\r\n").first ?? text
        let lines = headerBlock.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return TailscaleParsedHTTPRequest(method: method, path: path, headers: headers)
    }

    static func parseRangeHeader(_ header: String?, fileSize: UInt64) -> TailscaleByteRange? {
        guard let header, fileSize > 0 else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.hasPrefix("bytes=") else { return nil }
        let spec = String(trimmed.dropFirst(6))
        // Reject multi-range requests cleanly (fall back to full response).
        guard !spec.contains(",") else { return nil }
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let startStr = String(parts[0]).trimmingCharacters(in: .whitespaces)
        let endStr = String(parts[1]).trimmingCharacters(in: .whitespaces)

        if startStr.isEmpty {
            // Suffix range: bytes=-500
            guard let suffix = UInt64(endStr), suffix > 0 else { return nil }
            let count = min(suffix, fileSize)
            return TailscaleByteRange(start: fileSize - count, end: fileSize - 1)
        }
        guard let start = UInt64(startStr), start < fileSize else { return nil }
        if endStr.isEmpty {
            return TailscaleByteRange(start: start, end: fileSize - 1)
        }
        guard let rawEnd = UInt64(endStr), rawEnd >= start else { return nil }
        return TailscaleByteRange(start: start, end: min(rawEnd, fileSize - 1))
    }

    static func isLinkPreviewBot(userAgent: String?) -> Bool {
        guard let ua = userAgent?.lowercased(), !ua.isEmpty else { return false }
        return linkPreviewBotNeedles.contains { ua.contains($0) }
    }

    // MARK: - Pinned Cloudflare Quick Tunnel Binary, DoH Readiness & Browser Download Page

    static let pinnedCloudflaredVersion = "2026.11.2"
    static let pinnedCloudflaredArm64URL = URL(
        string: "https://github.com/cloudflare/cloudflared/releases/download/2026.11.2/cloudflared-darwin-arm64.tgz"
    )!
    static let pinnedCloudflaredArm64SHA256 = "f6d58eeec91ad1ec5fd1f7e4a587303772929b2625be5d24068033851c36ff55"

    /// Validates a `tar -tzf` entry path to prevent Zip/Tar-Slip (`..` traversal, absolute paths, NUL bytes).
    static func isSafeTarMemberPath(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("\0") else { return false }
        let parts = trimmed.split(separator: "/").map(String.init)
        return !parts.contains("..")
    }

    /// Parses A/AAAA answer IP addresses from Cloudflare (`1.1.1.1`) or Google (`dns.google`) DoH JSON.
    static func parseDoHAnswerIPs(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = root["Answer"] as? [[String: Any]] else {
            return []
        }
        return answers.compactMap { ans -> String? in
            let typeNum = (ans["type"] as? NSNumber)?.intValue ?? 0
            guard typeNum == 1 || typeNum == 28,
                  let ip = ans["data"] as? String,
                  !ip.isEmpty else { return nil }
            return ip
        }
    }

    /// Returns true when the request query explicitly asks for direct binary download (`?dl=1` / `&dl=1`).
    static func isDirectDownloadQuery(path: String) -> Bool {
        guard let qIdx = path.firstIndex(of: "?") else { return false }
        let query = path[path.index(after: qIdx)...]
        for pair in query.split(separator: "&") {
            if pair == "dl=1" || pair == "download=1" {
                return true
            }
        }
        return false
    }

    /// Returns true when a human web browser opens the share URL (not `curl`/download manager,
    /// not a `Range:` resume, not `?dl=1`, and not a link-preview bot), so we can present a clean
    /// browser-friendly download card that starts the download smoothly and protects 1-time links.
    static func shouldServeBrowserLandingPage(request: TailscaleParsedHTTPRequest) -> Bool {
        guard request.method == "GET",
              !isDirectDownloadQuery(path: request.path),
              request.headers["range"] == nil,
              !isLinkPreviewBot(userAgent: request.headers["user-agent"]) else {
            return false
        }
        let accept = (request.headers["accept"] ?? "").lowercased()
        return accept.contains("text/html")
    }

    static func htmlEscaped(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Renders a zero-dependency, mobile/desktop responsive HTML download card.
    /// - Regular links auto-trigger `?dl=1` shortly after load AND provide a prominent Download button.
    /// - One-time links use an explicit `POST` form submit so bots and browser prefetchers never burn the link.
    static func renderDownloadLandingHTML(fileName: String,
                                          formattedSize: String,
                                          remainingSummary: String,
                                          oneTimeOnly: Bool,
                                          korean: Bool) -> String {
        let safeName = htmlEscaped(sanitizeDisplayFileName(fileName))
        let safeSize = htmlEscaped(formattedSize)
        let safeRemain = htmlEscaped(remainingSummary)

        let title = korean ? "MacSuite 파일 다운로드" : "MacSuite File Download"
        let badge = oneTimeOnly
            ? (korean ? "1회 다운로드 링크" : "One-time download link")
            : safeRemain
        let hint = oneTimeOnly
            ? (korean
                ? "이 링크는 1회만 다운로드할 수 있습니다. 아래 버튼을 누르면 바로 저장됩니다."
                : "This link can only be downloaded once. Click the button below to save the file.")
            : (korean
                ? "잠시 후 다운로드가 자동으로 시작됩니다. 시작되지 않으면 아래 버튼을 눌러 주세요."
                : "Your download will start automatically. If it doesn't, click the button below.")
        let btnText = korean ? "파일 다운로드" : "Download File"

        let actionHTML: String
        let autoScript: String
        if oneTimeOnly {
            // Empty action submits to the exact current browser URL (preserves Tailscale's /macsuite-share prefix).
            actionHTML = """
            <form method="POST" action="">
              <button type="submit" class="btn">\(btnText)</button>
            </form>
            """
            autoScript = ""
        } else {
            // Relative query href preserves the exact current browser path across Tailscale Serve/Funnel, Cloudflare, and LAN.
            actionHTML = """
            <a id="dl" class="btn" href="?dl=1">\(btnText)</a>
            """
            autoScript = """
            <script>setTimeout(function(){window.location.href="?dl=1";},250);</script>
            """
        }

        return """
        <!doctype html>
        <html lang="\(korean ? "ko" : "en")">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(safeName) - \(title)</title>
        <style>
        :root{color-scheme:light dark}
        body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","Apple SD Gothic Neo",sans-serif;background:#f5f5f7;color:#1d1d1f;padding:20px;box-sizing:border-box}
        @media(prefers-color-scheme:dark){body{background:#111216;color:#f5f5f7}.card{background:#1c1d22;border-color:#2e3038}.meta{color:#a1a1aa}.badge{background:rgba(10,132,255,.18);color:#64a8ff}}
        .card{width:100%;max-width:440px;background:#fff;border:1px solid #e5e5ea;border-radius:18px;padding:28px 24px;box-shadow:0 12px 32px rgba(0,0,0,.08);text-align:center}
        .brand{font-size:12px;font-weight:600;letter-spacing:.04em;color:#8e8e93;margin-bottom:14px}
        .name{font-size:19px;font-weight:700;word-break:break-word;margin:0 0 8px}
        .meta{font-size:13px;color:#6e6e73;margin:0 0 14px}
        .badge{display:inline-block;font-size:12px;font-weight:600;padding:4px 10px;border-radius:999px;background:rgba(0,113,227,.1);color:#0071e3;margin-bottom:18px}
        .hint{font-size:13px;line-height:1.5;color:#6e6e73;margin:0 0 22px}
        .btn{display:inline-block;width:100%;box-sizing:border-box;padding:13px 18px;border:none;border-radius:12px;background:#0071e3;color:#fff;font-size:15px;font-weight:600;text-decoration:none;cursor:pointer}
        .btn:hover{background:#0077ed}
        </style>
        </head>
        <body>
        <main class="card">
          <div class="brand">MacSuite Temporary File Share</div>
          <h1 class="name">\(safeName)</h1>
          <p class="meta">\(safeSize)</p>
          <div class="badge">\(badge)</div>
          <p class="hint">\(hint)</p>
          \(actionHTML)
        </main>
        \(autoScript)
        </body>
        </html>
        """
    }
}
