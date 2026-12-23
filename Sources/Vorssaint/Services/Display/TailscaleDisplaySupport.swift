// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Darwin
import Foundation
import Security

/// Device-tailored resolution presets for the Wireless & USB Extended Secondary Monitor.
enum TailscaleDisplayPreset: String, CaseIterable, Identifiable, Codable {
    case ipadPro13
    case ipadPro11
    case ipadMini
    case androidTab16x10Ultra
    case androidTab16x10QHD
    case androidTab16x10Balanced
    case androidTab16x10FHD
    case androidTab16x10Eco
    case iphoneLandscape
    case macBook16x10
    case windowsFHD
    case qhd16x9
    case ultrawide21x9

    var id: String { rawValue }

    var width: Int {
        switch self {
        case .ipadPro13: return 1366
        case .ipadPro11: return 1194
        case .ipadMini: return 1134
        case .androidTab16x10Ultra: return 2944
        case .androidTab16x10QHD: return 2560
        case .androidTab16x10Balanced: return 2208
        case .androidTab16x10FHD: return 1920
        case .androidTab16x10Eco: return 1472
        case .iphoneLandscape: return 932
        case .macBook16x10: return 1728
        case .windowsFHD: return 1920
        case .qhd16x9: return 2560
        case .ultrawide21x9: return 2560
        }
    }

    var height: Int {
        switch self {
        case .ipadPro13: return 1024
        case .ipadPro11: return 834
        case .ipadMini: return 744
        case .androidTab16x10Ultra: return 1840
        case .androidTab16x10QHD: return 1600
        case .androidTab16x10Balanced: return 1380
        case .androidTab16x10FHD: return 1200
        case .androidTab16x10Eco: return 920
        case .iphoneLandscape: return 430
        case .macBook16x10: return 1117
        case .windowsFHD: return 1080
        case .qhd16x9: return 1440
        case .ultrawide21x9: return 1080
        }
    }

    func label(korean: Bool) -> String {
        switch self {
        case .ipadPro13:
            return korean ? "iPad Pro 13\" (1366×1024)" : "iPad Pro 13\" (1366×1024)"
        case .ipadPro11:
            return korean ? "iPad Pro 11\" / Air (1194×834)" : "iPad Pro 11\" / Air (1194×834)"
        case .ipadMini:
            return korean ? "iPad mini (1134×744)" : "iPad mini (1134×744)"
        case .androidTab16x10Ultra:
            return korean ? "Android 태블릿 16:10 초고해상도 (2944×1840)" : "Android Tablet 16:10 Ultra (2944×1840)"
        case .androidTab16x10QHD:
            return korean ? "Android 태블릿 16:10 QHD (2560×1600)" : "Android Tablet 16:10 QHD (2560×1600)"
        case .androidTab16x10Balanced:
            return korean ? "Android 태블릿 16:10 선명 (2208×1380)" : "Android Tablet 16:10 Crisp (2208×1380)"
        case .androidTab16x10FHD:
            return korean ? "Android 태블릿 16:10 표준 (1920×1200)" : "Android Tablet 16:10 FHD (1920×1200)"
        case .androidTab16x10Eco:
            return korean ? "Android 태블릿 16:10 저발열·절약 (1472×920)" : "Android Tablet 16:10 Eco (1472×920)"
        case .iphoneLandscape:
            return korean ? "iPhone 가로 (932×430)" : "iPhone Landscape (932×430)"
        case .macBook16x10:
            return korean ? "MacBook 16:10 (1728×1117)" : "MacBook 16:10 (1728×1117)"
        case .windowsFHD:
            return korean ? "Windows / 모니터 FHD (1920×1080)" : "Windows / Monitor FHD (1920×1080)"
        case .qhd16x9:
            return korean ? "QHD 16:9 (2560×1440)" : "QHD 16:9 (2560×1440)"
        case .ultrawide21x9:
            return korean ? "와이드 21:9 (2560×1080)" : "Ultrawide 21:9 (2560×1080)"
        }
    }

    func dimensions(orientation: TailscaleDisplayOrientation) -> (width: Int, height: Int) {
        switch orientation {
        case .landscape: return (width, height)
        case .portrait: return (height, width)
        }
    }

    static func sanitized(_ raw: String?) -> TailscaleDisplayPreset {
        raw.flatMap(Self.init(rawValue:)) ?? .ipadPro13
    }
}

/// Transport mode for connecting a secondary monitor or Android/iPad tablet.
enum TailscaleDisplayConnectionMode: String, CaseIterable, Identifiable, Codable {
    case tailscaleOnly
    case localWiFi
    case usbAndroid

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .tailscaleOnly:
            return korean ? "Tailscale 전용" : "Tailscale Only"
        case .localWiFi:
            return korean ? "같은 Wi-Fi (LAN)" : "Same Wi-Fi (LAN)"
        case .usbAndroid:
            return korean ? "USB 케이블 직결 (Android)" : "USB Direct (Android ADB)"
        }
    }

    static func sanitized(_ raw: String?) -> TailscaleDisplayConnectionMode {
        raw.flatMap(Self.init(rawValue:)) ?? .tailscaleOnly
    }
}

/// Whether the host streams a full Remote Desktop (switchable physical/virtual monitors with full control),
/// an independent extended virtual monitor, or mirrors the primary Mac screen.
enum TailscaleDisplayMode: String, CaseIterable, Identifiable, Codable {
    case remoteDesktop
    case extend
    case mirror

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .remoteDesktop: return korean ? "원격 데스크톱" : "Remote Desktop"
        case .extend: return korean ? "확장 보조 모니터" : "Extend Monitor"
        case .mirror: return korean ? "주 화면 복제" : "Mirror Main"
        }
    }

    static func sanitized(_ raw: String?) -> TailscaleDisplayMode {
        raw.flatMap(Self.init(rawValue:)) ?? .extend
    }
}

/// Landscape or Portrait orientation for secondary virtual displays (especially useful on tablets).
enum TailscaleDisplayOrientation: String, CaseIterable, Identifiable, Codable {
    case landscape
    case portrait

    var id: String { rawValue }

    var toggled: TailscaleDisplayOrientation {
        self == .landscape ? .portrait : .landscape
    }

    func label(korean: Bool) -> String {
        switch self {
        case .landscape: return korean ? "가로" : "Landscape"
        case .portrait: return korean ? "세로" : "Portrait"
        }
    }

    static func sanitized(_ raw: String?) -> TailscaleDisplayOrientation {
        raw.flatMap(Self.init(rawValue:)) ?? .landscape
    }
}

/// Parsed Android USB device reported by `adb devices -l`.
struct TailscaleDisplayUSBDevice: Identifiable, Equatable, Hashable {
    let serial: String
    let state: String
    let model: String?
    let product: String?

    var id: String { serial }
    var isAuthorized: Bool { state == "device" }
    var isUnauthorized: Bool { state == "unauthorized" }

    var displayName: String {
        if let model, !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        if let product, !product.isEmpty {
            return product.replacingOccurrences(of: "_", with: " ")
        }
        return serial
    }
}

/// Pure helpers for Android USB ADB device discovery, port forwarding, and zero-APK browser launching.
enum TailscaleDisplayADBSupport {
    static func isValidSerial(_ serial: String) -> Bool {
        let trimmed = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else { return false }
        return trimmed.unicodeScalars.allSatisfy { s in
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z")
                || (s >= "0" && s <= "9") || s == "-" || s == "_" || s == "." || s == ":"
        }
    }

    static func parseDevicesOutput(_ output: String) -> [TailscaleDisplayUSBDevice] {
        var devices: [TailscaleDisplayUSBDevice] = []
        var seen = Set<String>()
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            let serial = parts[0]
            let state = parts[1]
            guard isValidSerial(serial), !seen.contains(serial) else { continue }
            seen.insert(serial)
            var model: String?
            var product: String?
            for token in parts.dropFirst(2) {
                if token.hasPrefix("model:") {
                    model = String(token.dropFirst("model:".count))
                } else if token.hasPrefix("product:") {
                    product = String(token.dropFirst("product:".count))
                }
            }
            devices.append(TailscaleDisplayUSBDevice(
                serial: serial,
                state: state,
                model: model,
                product: product
            ))
        }
        return devices
    }

    static func reverseArguments(serial: String, port: UInt16) -> [String]? {
        guard isValidSerial(serial), port > 0 else { return nil }
        return ["-s", serial, "reverse", "tcp:\(port)", "tcp:\(port)"]
    }

    static func removeReverseArguments(serial: String, port: UInt16) -> [String]? {
        guard isValidSerial(serial), port > 0 else { return nil }
        return ["-s", serial, "reverse", "--remove", "tcp:\(port)"]
    }

    static func launchBrowserArguments(serial: String, urlString: String) -> [String]? {
        guard isValidSerial(serial),
              let url = URL(string: urlString),
              url.scheme == "http",
              url.host == "127.0.0.1",
              let port = url.port,
              port > 0,
              !urlString.contains("'"),
              !urlString.contains("\""),
              !urlString.contains(" "),
              !urlString.contains(";"),
              !urlString.contains("&"),
              !urlString.contains("|") else {
            return nil
        }
        return ["-s", serial, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", urlString]
    }
}

/// Relative position of the extended virtual monitor against the primary macOS display.
enum TailscaleDisplayPlacement: String, CaseIterable, Identifiable, Codable {
    case right
    case left
    case above
    case below

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .right: return korean ? "오른쪽" : "Right"
        case .left: return korean ? "왼쪽" : "Left"
        case .above: return korean ? "위쪽" : "Above"
        case .below: return korean ? "아래쪽" : "Below"
        }
    }

    static func sanitized(_ raw: String?) -> TailscaleDisplayPlacement {
        raw.flatMap(Self.init(rawValue:)) ?? .right
    }
}

/// Streaming frame rate, hardware H.264 bitrate, and JPEG fallback profile tuned for
/// Tailscale direct P2P, LAN, USB, and DERP relay links.
enum TailscaleDisplayQuality: String, CaseIterable, Identifiable, Codable {
    case maxxing
    case balanced
    case sharp
    case smooth
    case lowBandwidth

    var id: String { rawValue }

    var targetFPS: Int {
        switch self {
        case .maxxing: return 60
        case .balanced: return 30
        case .sharp: return 30
        case .smooth: return 60
        case .lowBandwidth: return 20
        }
    }

    /// Target frame rate when hardware VideoToolbox H.264 + browser WebCodecs is active.
    var h264TargetFPS: Int {
        switch self {
        case .maxxing: return 120
        case .smooth: return 60
        case .balanced: return 60
        case .sharp: return 30
        case .lowBandwidth: return 20
        }
    }

    var h264BitrateBps: Int {
        switch self {
        case .maxxing: return 24_000_000
        case .sharp: return 16_000_000
        case .smooth: return 14_000_000
        case .balanced: return 9_000_000
        case .lowBandwidth: return 3_000_000
        }
    }

    var jpegQuality: Double {
        switch self {
        case .maxxing: return 0.78
        case .balanced: return 0.70
        case .sharp: return 0.84
        case .smooth: return 0.58
        case .lowBandwidth: return 0.48
        }
    }

    var maxEncodeLongEdge: Int {
        switch self {
        case .maxxing: return 2560
        case .balanced: return 1920
        case .sharp: return 2560
        case .smooth: return 1600
        case .lowBandwidth: return 1280
        }
    }

    func label(korean: Bool) -> String {
        switch self {
        case .maxxing: return korean ? "초고속 120fps (H.264 Max)" : "Maxxing (120fps H.264)"
        case .balanced: return korean ? "균형 (권장 · 60fps H.264)" : "Balanced (Default)"
        case .sharp: return korean ? "선명하게 (텍스트 최적)" : "Sharp (Text Crisp)"
        case .smooth: return korean ? "부드럽게 (60fps)" : "Smooth (60fps)"
        case .lowBandwidth: return korean ? "데이터 절약 (외부/릴레이)" : "Data Saver (Relay)"
        }
    }

    static func sanitized(_ raw: String?) -> TailscaleDisplayQuality {
        raw.flatMap(Self.init(rawValue:)) ?? .balanced
    }
}

/// Pure coordinate arrangement math and viewport-to-display sizing helpers.
enum TailscaleDisplayGeometry {
    /// Computes the CoreGraphics global origin for the extended display relative to the primary display bounds.
    static func extendedOrigin(
        extendedSize: CGSize,
        primaryBounds: CGRect,
        placement: TailscaleDisplayPlacement
    ) -> CGPoint {
        let extW = max(1, extendedSize.width.rounded())
        let extH = max(1, extendedSize.height.rounded())
        switch placement {
        case .right:
            let y = primaryBounds.minY + floor((primaryBounds.height - extH) / 2.0)
            return CGPoint(x: primaryBounds.maxX.rounded(), y: y)
        case .left:
            let y = primaryBounds.minY + floor((primaryBounds.height - extH) / 2.0)
            return CGPoint(x: (primaryBounds.minX - extW).rounded(), y: y)
        case .above:
            let x = primaryBounds.minX + floor((primaryBounds.width - extW) / 2.0)
            return CGPoint(x: x, y: (primaryBounds.minY - extH).rounded())
        case .below:
            let x = primaryBounds.minX + floor((primaryBounds.width - extW) / 2.0)
            return CGPoint(x: x, y: primaryBounds.maxY.rounded())
        }
    }

    /// Normalizes a client browser viewport `(vw, vh)` into an even-width macOS virtual display resolution,
    /// supporting both landscape and portrait tablet viewports.
    static func normalizedViewportResolution(
        viewportWidth: Int,
        viewportHeight: Int
    ) -> (width: Int, height: Int)? {
        guard viewportWidth >= 320, viewportHeight >= 320 else { return nil }
        let minW = viewportHeight > viewportWidth ? 430 : VirtualDisplayCustomResolution.minWidth
        let minH = viewportHeight > viewportWidth ? VirtualDisplayCustomResolution.minWidth : VirtualDisplayCustomResolution.minHeight
        var w = max(minW, min(3840, viewportWidth))
        var h = max(minH, min(3840, viewportHeight))
        if w % 2 != 0 { w -= 1 }
        if h % 2 != 0 { h -= 1 }
        guard w >= minW, h >= minH else { return nil }
        return (w, h)
    }

    /// Computes the capture/encode pixel size capped by both client viewport and quality long-edge limit.
    static func streamEncodeDimensions(
        displayWidth: Int,
        displayHeight: Int,
        clientPixelWidth: Int?,
        clientPixelHeight: Int?,
        maxLongEdge: Int
    ) -> (width: Int, height: Int) {
        let srcW = max(320, displayWidth)
        let srcH = max(240, displayHeight)
        var capW = maxLongEdge
        var capH = maxLongEdge
        if let cw = clientPixelWidth, cw >= 320, let ch = clientPixelHeight, ch >= 240 {
            capW = min(capW, max(640, cw))
            capH = min(capH, max(480, ch))
        }
        let scale = min(1.0, min(Double(capW) / Double(srcW), Double(capH) / Double(srcH)))
        var outW = max(320, Int((Double(srcW) * scale).rounded()))
        var outH = max(240, Int((Double(srcH) * scale).rounded()))
        if outW % 2 != 0 { outW -= 1 }
        if outH % 2 != 0 { outH -= 1 }
        return (max(320, outW), max(240, outH))
    }
}

/// Security validators for Tailscale-only secondary monitor connections:
/// CGNAT/ULA peer allowlist, DNS-rebinding `Host` guard, CSWSH `Origin` guard,
/// constant-time token comparison, and per-IP auth failure rate limiting.
enum TailscaleDisplaySecurity {
    static let sessionTokenBytes = 16 // 128-bit cryptographic session token

    static func generateSessionToken() -> String {
        var bytes = [UInt8](repeating: 0, count: sessionTokenBytes)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in 0..<bytes.count {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Constant-time string comparison preventing timing leaks on session token verification.
    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        var diff: UInt8 = UInt8(truncatingIfNeeded: a.count ^ b.count)
        let maxLen = max(a.count, b.count)
        for i in 0..<maxLen {
            let ca: UInt8 = i < a.count ? a[i] : 0
            let cb: UInt8 = i < b.count ? b[i] : 0
            diff |= (ca ^ cb)
        }
        return diff == 0 && a.count == b.count && !a.isEmpty
    }

    /// Returns `true` strictly for Tailscale CGNAT IPv4 (`100.64.0.0/10`),
    /// Tailscale IPv6 ULA (`fd7a:115c:a1e0::/48`), or local loopback (`127.0.0.0/8`, `::1`).
    static func isAllowedTailscalePeer(address rawAddress: String) -> Bool {
        isAllowedPeer(address: rawAddress, mode: .tailscaleOnly)
    }

    /// Validates peer IP address strictly according to the selected transport mode:
    /// - `.tailscaleOnly`: Tailscale CGNAT (`100.64.0.0/10`), Tailscale ULA (`fd7a:115c:a1e0::/48`), or loopback
    /// - `.localWiFi`: RFC 1918 private LAN (`10/8`, `172.16/12`, `192.168/16`), link-local, Tailscale, or loopback
    /// - `.usbAndroid`: strictly loopback (`127.0.0.0/8`, `::1`) via USB `adb reverse`
    static func isAllowedPeer(address rawAddress: String, mode: TailscaleDisplayConnectionMode) -> Bool {
        var cleaned = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        if let pct = cleaned.firstIndex(of: "%") {
            cleaned = String(cleaned[..<pct])
        }
        let lower = cleaned.lowercased()
        if lower.hasPrefix("::ffff:") {
            let mapped = String(lower.dropFirst("::ffff:".count))
            return isAllowedIPv4(mapped, mode: mode)
        }
        if lower.contains(":") {
            return isAllowedIPv6(lower, mode: mode)
        }
        return isAllowedIPv4(lower, mode: mode)
    }

    static func isPrivateLANIPv4(_ addr: String) -> Bool {
        var inAddr = in_addr()
        guard inet_pton(AF_INET, addr, &inAddr) == 1 else { return false }
        let hostOrder = UInt32(bigEndian: inAddr.s_addr)
        // 10.0.0.0/8
        if (hostOrder & 0xFF00_0000) == 0x0A00_0000 { return true }
        // 172.16.0.0/12
        if (hostOrder & 0xFFF0_0000) == 0xAC10_0000 { return true }
        // 192.168.0.0/16
        if (hostOrder & 0xFFFF_0000) == 0xC0A8_0000 { return true }
        // Link-local 169.254.0.0/16
        if (hostOrder & 0xFFFF_0000) == 0xA9FE_0000 { return true }
        return false
    }

    private static func isAllowedIPv4(_ addr: String, mode: TailscaleDisplayConnectionMode) -> Bool {
        var inAddr = in_addr()
        guard inet_pton(AF_INET, addr, &inAddr) == 1 else { return false }
        let hostOrder = UInt32(bigEndian: inAddr.s_addr)
        // Loopback: 127.0.0.0/8 (allowed in all modes; ONLY address allowed in .usbAndroid)
        if (hostOrder & 0xFF00_0000) == 0x7F00_0000 {
            return true
        }
        if mode == .usbAndroid {
            return false
        }
        // Tailscale CGNAT: 100.64.0.0/10
        if (hostOrder & 0xFFC0_0000) == 0x6440_0000 {
            return true
        }
        if mode == .localWiFi {
            return isPrivateLANIPv4(addr)
        }
        return false
    }

    private static func isAllowedIPv6(_ addr: String, mode: TailscaleDisplayConnectionMode) -> Bool {
        var in6Addr = in6_addr()
        guard inet_pton(AF_INET6, addr, &in6Addr) == 1 else { return false }
        let bytes: [UInt8] = withUnsafeBytes(of: &in6Addr) { Array($0) }
        guard bytes.count == 16 else { return false }
        // Loopback ::1
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
            return true
        }
        if mode == .usbAndroid {
            return false
        }
        // Tailscale IPv6 ULA: fd7a:115c:a1e0::/48
        if bytes[0] == 0xFD && bytes[1] == 0x7A
            && bytes[2] == 0x11 && bytes[3] == 0x5C
            && bytes[4] == 0xA1 && bytes[5] == 0xE0 {
            return true
        }
        if mode == .localWiFi {
            // Link-local fe80::/10 or RFC 4193 ULA fc00::/7
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
            if (bytes[0] & 0xFE) == 0xFC { return true }
        }
        return false
    }

    /// Generates a cryptographically random 128-bit base64 nonce for per-response strict CSP (`script-src 'nonce-...'`).
    static func generateCSPNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return Data(bytes).base64EncodedString()
        }
        return Data((UUID().uuidString.replacingOccurrences(of: "-", with: "")).utf8).base64EncodedString()
    }

    /// Strict `Host` header validation defending against DNS rebinding attacks.
    static func isValidHostHeader(_ rawHost: String?, expectedHost: String, expectedPort: UInt16) -> Bool {
        isValidHostHeader(rawHost, expectedHosts: [expectedHost], expectedPort: expectedPort)
    }

    static func isValidHostHeader(_ rawHost: String?, expectedHosts: [String], expectedPort: UInt16) -> Bool {
        guard let rawHost else { return false }
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for rawExpected in expectedHosts where !rawExpected.isEmpty {
            let host = rawExpected.lowercased()
            if trimmed == "\(host):\(expectedPort)" { return true }
            if (expectedPort == 80 || expectedPort == 443) && trimmed == host { return true }
        }
        return false
    }

    /// Strict WebSocket `Origin` validation defending against Cross-Site WebSocket Hijacking (CSWSH).
    static func isValidWebSocketOrigin(_ rawOrigin: String?, expectedHost: String, expectedHTTPPort: UInt16) -> Bool {
        isValidWebSocketOrigin(rawOrigin, expectedHosts: [expectedHost], expectedHTTPPort: expectedHTTPPort, useTLS: false)
    }

    static func isValidWebSocketOrigin(
        _ rawOrigin: String?,
        expectedHosts: [String],
        expectedHTTPPort: UInt16,
        useTLS: Bool
    ) -> Bool {
        guard let rawOrigin else { return false }
        let trimmed = rawOrigin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let scheme = useTLS ? "https" : "http"
        let defaultPort: UInt16 = useTLS ? 443 : 80
        for rawExpected in expectedHosts where !rawExpected.isEmpty {
            let host = rawExpected.lowercased()
            if trimmed == "\(scheme)://\(host):\(expectedHTTPPort)" { return true }
            if expectedHTTPPort == defaultPort && trimmed == "\(scheme)://\(host)" { return true }
        }
        return false
    }

    /// Builds the browser connection URL keeping the session secret strictly in the URL fragment (`#t=`),
    /// never in the query string, so it is never sent in HTTP requests or referrer headers.
    static func connectionURLString(tailscaleIP: String, httpPort: UInt16, token: String) -> String {
        connectionURLString(host: tailscaleIP, httpPort: httpPort, token: token, useTLS: false)
    }

    static func connectionURLString(host: String, httpPort: UInt16, token: String, useTLS: Bool) -> String {
        let scheme = useTLS ? "https" : "http"
        return "\(scheme)://\(host):\(httpPort)/#t=\(token)"
    }

    private static func isJSONBoolean(_ raw: Any) -> Bool {
        if type(of: raw) == Bool.self { return true }
        if let num = raw as? NSNumber {
            return CFGetTypeID(num) == CFBooleanGetTypeID()
        }
        return false
    }

    /// Safely parses an untrusted JSON numeric value into a bounded `Int` without Swift conversion traps
    /// on out-of-range doubles (e.g. `1e100`), `NaN`, or `Infinity`.
    static func parseBoundedInt(_ raw: Any?, min minValue: Int, max maxValue: Int) -> Int? {
        guard minValue <= maxValue, let raw, !isJSONBoolean(raw) else { return nil }
        if let n = raw as? Int {
            return Swift.min(maxValue, Swift.max(minValue, n))
        }
        if let d = raw as? Double {
            guard d.isFinite else { return nil }
            let rounded = d.rounded()
            if rounded < Double(minValue) { return minValue }
            if rounded > Double(maxValue) { return maxValue }
            return Int(rounded)
        }
        if let num = raw as? NSNumber {
            let d = num.doubleValue
            guard d.isFinite else { return nil }
            let rounded = d.rounded()
            if rounded < Double(minValue) { return minValue }
            if rounded > Double(maxValue) { return maxValue }
            return Int(rounded)
        }
        return nil
    }

    /// Safely parses an untrusted JSON numeric value into an exact `UInt32` (rejects negative, > UInt32.max, NaN, floats).
    static func parseExactUInt32(_ raw: Any?) -> UInt32? {
        guard let raw, !isJSONBoolean(raw) else { return nil }
        if let u = raw as? UInt32 { return u }
        if let n = raw as? Int { return UInt32(exactly: n) }
        if let n64 = raw as? Int64 { return UInt32(exactly: n64) }
        if let u64 = raw as? UInt64 { return UInt32(exactly: u64) }
        if let d = raw as? Double {
            guard d.isFinite, d >= 0, d <= Double(UInt32.max), d.rounded() == d else { return nil }
            return UInt32(exactly: d)
        }
        return nil
    }

    /// Safely parses an untrusted JSON numeric value into a finite bounded `Double`.
    static func parseBoundedDouble(_ raw: Any?, min minValue: Double, max maxValue: Double) -> Double? {
        guard minValue <= maxValue, let raw, !isJSONBoolean(raw) else { return nil }
        let d: Double
        if let v = raw as? Double {
            d = v
        } else if let i = raw as? Int {
            d = Double(i)
        } else if let num = raw as? NSNumber {
            d = num.doubleValue
        } else {
            return nil
        }
        guard d.isFinite else { return nil }
        return Swift.min(maxValue, Swift.max(minValue, d))
    }
}

/// Sliding-window per-IP authentication failure rate limiter.
struct TailscaleDisplayRateLimiter {
    let maxFailuresPerWindow: Int
    let windowSeconds: TimeInterval
    let lockoutSeconds: TimeInterval

    private var failuresByIP: [String: [Date]] = [:]
    private var lockoutUntilByIP: [String: Date] = [:]

    init(
        maxFailuresPerWindow: Int = 5,
        windowSeconds: TimeInterval = 60,
        lockoutSeconds: TimeInterval = 60
    ) {
        self.maxFailuresPerWindow = maxFailuresPerWindow
        self.windowSeconds = windowSeconds
        self.lockoutSeconds = lockoutSeconds
    }

    mutating func isLockedOut(ip: String, now: Date = Date()) -> Bool {
        if let until = lockoutUntilByIP[ip] {
            if now < until { return true }
            lockoutUntilByIP.removeValue(forKey: ip)
        }
        return false
    }

    mutating func recordFailure(ip: String, now: Date = Date()) -> Bool {
        pruneIfNeeded(now: now)
        let cutoff = now.addingTimeInterval(-windowSeconds)
        var list = (failuresByIP[ip] ?? []).filter { $0 >= cutoff }
        list.append(now)
        failuresByIP[ip] = list
        if list.count >= maxFailuresPerWindow {
            lockoutUntilByIP[ip] = now.addingTimeInterval(lockoutSeconds)
            failuresByIP.removeValue(forKey: ip)
            return true
        }
        return false
    }

    mutating func recordSuccess(ip: String) {
        failuresByIP.removeValue(forKey: ip)
        lockoutUntilByIP.removeValue(forKey: ip)
    }

    private mutating func pruneIfNeeded(now: Date) {
        guard failuresByIP.count > 64 || lockoutUntilByIP.count > 64 else { return }
        let cutoff = now.addingTimeInterval(-windowSeconds)
        failuresByIP = failuresByIP.compactMapValues { dates in
            let kept = dates.filter { $0 >= cutoff }
            return kept.isEmpty ? nil : kept
        }
        lockoutUntilByIP = lockoutUntilByIP.filter { $0.value > now }
    }
}

/// Maps normalized `[0, 1]` touch/pointer coordinates strictly inside the extended display's
/// global CoreGraphics bounding box, refusing any NaN/infinity or vanished display.
enum TailscaleDisplayInputMapper {
    static func clampedGlobalPoint(
        normalizedX: Double,
        normalizedY: Double,
        displayBounds: CGRect
    ) -> CGPoint? {
        guard normalizedX.isFinite, normalizedY.isFinite,
              displayBounds.width >= 2, displayBounds.height >= 2,
              displayBounds.origin.x.isFinite, displayBounds.origin.y.isFinite else {
            return nil
        }
        let nx = min(1.0, max(0.0, normalizedX))
        let ny = min(1.0, max(0.0, normalizedY))
        let x = displayBounds.minX + nx * (displayBounds.width - 1.0)
        let y = displayBounds.minY + ny * (displayBounds.height - 1.0)
        let clampedX = min(displayBounds.maxX - 1.0, max(displayBounds.minX, x))
        let clampedY = min(displayBounds.maxY - 1.0, max(displayBounds.minY, y))
        return CGPoint(x: clampedX, y: clampedY)
    }
}

/// 16-byte big-endian binary header prepended to each JPEG frame over WebSocket.
enum TailscaleDisplayFrameCodec {
    static let headerSize = 16
    static let magic: [UInt8] = [0x4D, 0x53, 0x46, 0x44] // "MSFD"

    struct Header: Equatable {
        let sequence: UInt32
        let width: UInt16
        let height: UInt16
        let timestampMs: UInt32
    }

    static func encodeFrame(
        sequence: UInt32,
        width: UInt16,
        height: UInt16,
        timestampMs: UInt32,
        jpegPayload: Data
    ) -> Data {
        var out = Data(capacity: headerSize + jpegPayload.count)
        out.append(contentsOf: magic)
        var seqBE = sequence.bigEndian
        var wBE = width.bigEndian
        var hBE = height.bigEndian
        var tsBE = timestampMs.bigEndian
        withUnsafeBytes(of: &seqBE) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &wBE) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &hBE) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &tsBE) { out.append(contentsOf: $0) }
        out.append(jpegPayload)
        return out
    }

    static func decodeHeader(_ data: Data) -> Header? {
        guard data.count >= headerSize else { return nil }
        let bytes = [UInt8](data.prefix(headerSize))
        guard bytes[0] == magic[0], bytes[1] == magic[1], bytes[2] == magic[2], bytes[3] == magic[3] else {
            return nil
        }
        let seq = (UInt32(bytes[4]) << 24) | (UInt32(bytes[5]) << 16) | (UInt32(bytes[6]) << 8) | UInt32(bytes[7])
        let w = (UInt16(bytes[8]) << 8) | UInt16(bytes[9])
        let h = (UInt16(bytes[10]) << 8) | UInt16(bytes[11])
        let ts = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
        return Header(sequence: seq, width: w, height: h, timestampMs: ts)
    }
}

/// Embedded zero-install HTML5/Canvas/PWA client served over the local Tailscale HTTP listener.
enum TailscaleDisplayWebClient {
    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func manifestJSON(hostName: String) -> Data {
        let cleaned = String(hostName.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
        let dict: [String: Any] = [
            "name": "MacSuite Display (\(cleaned))",
            "short_name": "MacSuite Display",
            "start_url": "/",
            "display": "standalone",
            "orientation": "any",
            "background_color": "#090b10",
            "theme_color": "#090b10",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]) {
            return data
        }
        return Data("{\"display\":\"standalone\"}".utf8)
    }

    static func indexHTML(
        wsPort: UInt16,
        hostName: String,
        displayWidth: Int,
        displayHeight: Int,
        scriptNonce: String = "",
        useTLS: Bool = false
    ) -> Data {
        let safeHost = escapeHTML(hostName)
        let safeNonce = String(scriptNonce.filter { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "/" || ch == "=" || ch == "-" || ch == "_")
        })
        let scriptTag = safeNonce.isEmpty ? "<script>" : "<script nonce=\"\(safeNonce)\">"
        let wsScheme = useTLS ? "wss://" : "ws://"
        let html = """
        <!doctype html>
        <html lang="ko">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
        <meta name="apple-mobile-web-app-capable" content="yes">
        <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
        <meta name="apple-mobile-web-app-title" content="MacSuite Remote">
        <meta name="referrer" content="no-referrer">
        <meta name="ms-host" content="\(safeHost)">
        <link rel="manifest" href="/manifest.json">
        <title>MacSuite Remote · \(safeHost)</title>
        <style>
        *{box-sizing:border-box;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
        html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:#090b10;color:#eef2f7;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","Apple SD Gothic Neo",sans-serif;touch-action:none}
        #stage{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;background:#090b10;touch-action:none}
        canvas{display:block;max-width:100vw;max-height:100vh;object-fit:contain;touch-action:none;background:#090b10}
        #hud{position:fixed;top:max(10px,env(safe-area-inset-top));left:50%;transform:translateX(-50%);display:flex;align-items:center;gap:6px;padding:6px 10px;border-radius:999px;background:rgba(18,22,30,.86);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);border:1px solid rgba(255,255,255,.14);font-size:12px;z-index:20;transition:opacity .25s ease,transform .25s ease;max-width:96vw;overflow-x:auto;white-space:nowrap;scrollbar-width:none}
        #hud::-webkit-scrollbar{display:none}
        #hud.hidden{opacity:0;pointer-events:none;transform:translate(-50%,-10px)}
        #dot{width:8px;height:8px;border-radius:50%;background:#f59e0b;flex:none}
        #dot.ok{background:#22c55e}
        #dot.err{background:#ef4444}
        .btn,select.btn{appearance:none;border:0;border-radius:999px;padding:4px 9px;background:rgba(255,255,255,.12);color:#fff;font-size:11.5px;font-weight:600;cursor:pointer;flex:none}
        select.btn{padding-right:14px}
        select.btn option{background:#12161e;color:#fff}
        .btn:active{background:rgba(255,255,255,.24)}
        .btn.active{background:#0a84ff}
        #revealZone{position:fixed;top:0;left:0;right:0;height:28px;z-index:15}
        #banner{position:fixed;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px;padding:24px;text-align:center;background:rgba(9,11,16,.92);z-index:30}
        #banner.hidden{display:none}
        .title{font-size:17px;font-weight:700}
        .sub{font-size:13px;color:rgba(238,242,247,.72);max-width:440px;line-height:1.5}
        #kbBar{position:fixed;bottom:max(10px,env(safe-area-inset-bottom));left:50%;transform:translateX(-50%);display:none;align-items:center;gap:5px;padding:6px 10px;border-radius:14px;background:rgba(18,22,30,.92);backdrop-filter:blur(16px);border:1px solid rgba(255,255,255,.15);z-index:25;max-width:96vw;overflow-x:auto;white-space:nowrap}
        #kbBar.show{display:flex}
        .kbtn{appearance:none;border:0;border-radius:8px;padding:6px 10px;background:rgba(255,255,255,.13);color:#fff;font-size:12px;font-weight:700;cursor:pointer;flex:none}
        .kbtn.on{background:#0a84ff}
        #imeInput{position:fixed;left:-9999px;top:0;width:1px;height:1px;opacity:0;pointer-events:none}
        #localCursor{position:fixed;width:16px;height:16px;border-radius:50%;border:2px solid #fff;background:rgba(10,132,255,.55);box-shadow:0 1px 6px rgba(0,0,0,.6);pointer-events:none;z-index:22;display:none;transform:translate(-50%,-50%)}
        #dropOverlay{position:fixed;inset:0;background:rgba(10,132,255,.22);border:3px dashed #60a5fa;display:none;align-items:center;justify-content:center;font-size:20px;font-weight:800;z-index:35;pointer-events:none}
        #dropOverlay.show{display:flex}
        #toast{position:fixed;bottom:64px;left:50%;transform:translateX(-50%);padding:8px 14px;border-radius:999px;background:rgba(18,22,30,.92);border:1px solid rgba(255,255,255,.16);font-size:12px;font-weight:600;z-index:40;opacity:0;pointer-events:none;transition:opacity .2s}
        #toast.show{opacity:1}
        </style>
        </head>
        <body>
        <div id="revealZone"></div>
        <div id="hud">
          <span id="dot"></span>
          <span id="status">연결 중…</span>
          <span id="stats" style="opacity:.75">\(displayWidth)×\(displayHeight)</span>
          <select class="btn" id="dispSel" style="display:none" aria-label="Display"></select>
          <button class="btn" id="fitBtn" type="button">화면 맞춤</button>
          <button class="btn" id="rotBtn" type="button">회전</button>
          <button class="btn" id="qualBtn" type="button">화질</button>
          <button class="btn" id="inputBtn" type="button">보기 전용</button>
          <button class="btn" id="touchModeBtn" type="button">직접 터치</button>
          <button class="btn" id="kbBtn" type="button">⌨️</button>
          <button class="btn" id="audioBtn" type="button">🔇</button>
          <button class="btn" id="clipBtn" type="button">📋</button>
          <button class="btn" id="uploadBtn" type="button">📤</button>
          <button class="btn" id="fsBtn" type="button">전체화면</button>
        </div>
        <div id="stage"><canvas id="cv" width="\(displayWidth)" height="\(displayHeight)"></canvas></div>
        <div id="localCursor"></div>
        <div id="dropOverlay">파일을 놓으면 Mac 다운로드 폴더로 즉시 전송됩니다</div>
        <div id="toast"></div>
        <div id="kbBar">
          <button class="kbtn" data-mod="meta" type="button">⌘</button>
          <button class="kbtn" data-mod="ctrl" type="button">⌃</button>
          <button class="kbtn" data-mod="alt" type="button">⌥</button>
          <button class="kbtn" data-mod="shift" type="button">⇧</button>
          <button class="kbtn" data-code="Escape" type="button">Esc</button>
          <button class="kbtn" data-code="Tab" type="button">Tab</button>
          <button class="kbtn" data-code="Backspace" type="button">⌫</button>
          <button class="kbtn" data-code="Enter" type="button">⏎</button>
          <button class="kbtn" data-code="Lang1" type="button">한/영</button>
          <button class="kbtn" data-combo="meta:KeyC" type="button">⌘C</button>
          <button class="kbtn" data-combo="meta:KeyV" type="button">⌘V</button>
          <button class="kbtn" data-combo="meta:Space" type="button">⌘Space</button>
          <button class="kbtn" data-code="ArrowLeft" type="button">←</button>
          <button class="kbtn" data-code="ArrowUp" type="button">↑</button>
          <button class="kbtn" data-code="ArrowDown" type="button">↓</button>
          <button class="kbtn" data-code="ArrowRight" type="button">→</button>
          <button class="kbtn" id="softKbBtn" type="button">한글/영문 입력</button>
        </div>
        <input id="imeInput" type="text" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false">
        <input id="fileInput" type="file" multiple style="display:none">
        <div id="banner">
          <div class="title" id="bTitle">MacSuite 원격 화면 연결 중…</div>
          <div class="sub" id="bSub">\(safeHost)에 초저지연 연결하고 있습니다.</div>
          <button class="btn active" id="retryBtn" type="button" style="display:none;padding:8px 18px;font-size:13px">다시 연결</button>
        </div>
        \(scriptTag)
        (()=>{
        const WS_PORT=\(wsPort);
        const WS_SCHEME='\(wsScheme)';
        const HOST_NAME=((document.querySelector('meta[name="ms-host"]')||{}).content||'');
        const cv=document.getElementById('cv');
        const ctx=cv.getContext('2d',{alpha:false,desynchronized:true});
        const hud=document.getElementById('hud');
        const dot=document.getElementById('dot');
        const statusEl=document.getElementById('status');
        const statsEl=document.getElementById('stats');
        const dispSel=document.getElementById('dispSel');
        const fitBtn=document.getElementById('fitBtn');
        const rotBtn=document.getElementById('rotBtn');
        const qualBtn=document.getElementById('qualBtn');
        const inputBtn=document.getElementById('inputBtn');
        const touchModeBtn=document.getElementById('touchModeBtn');
        const kbBtn=document.getElementById('kbBtn');
        const audioBtn=document.getElementById('audioBtn');
        const clipBtn=document.getElementById('clipBtn');
        const uploadBtn=document.getElementById('uploadBtn');
        const fsBtn=document.getElementById('fsBtn');
        const kbBar=document.getElementById('kbBar');
        const softKbBtn=document.getElementById('softKbBtn');
        const imeInput=document.getElementById('imeInput');
        const fileInput=document.getElementById('fileInput');
        const localCursor=document.getElementById('localCursor');
        const dropOverlay=document.getElementById('dropOverlay');
        const toastEl=document.getElementById('toast');
        const banner=document.getElementById('banner');
        const bTitle=document.getElementById('bTitle');
        const bSub=document.getElementById('bSub');
        const retryBtn=document.getElementById('retryBtn');
        const revealZone=document.getElementById('revealZone');

        const HAS_WEBCODECS=(typeof VideoDecoder==='function'&&typeof EncodedVideoChunk==='function'&&window.isSecureContext);

        let toastTimer=null;
        function showToast(msg){
          toastEl.textContent=msg;
          toastEl.classList.add('show');
          clearTimeout(toastTimer);
          toastTimer=setTimeout(()=>toastEl.classList.remove('show'),2400);
        }

        let wakeLock=null;
        async function requestWakeLock(){
          try{
            if('wakeLock' in navigator&&!wakeLock){
              wakeLock=await navigator.wakeLock.request('screen');
              wakeLock.addEventListener('release',()=>{wakeLock=null;});
            }
          }catch(_){}
        }

        let token='';
        if(location.hash&&location.hash.startsWith('#t=')){
          token=decodeURIComponent(location.hash.slice(3));
          try{sessionStorage.setItem('ms_disp_t',token);}catch(_){}
          try{history.replaceState(null,'',location.pathname);}catch(_){}
        }else{
          try{token=sessionStorage.getItem('ms_disp_t')||'';}catch(_){}
        }

        let ws=null,authed=false,allowHostInput=false,inputMode='view';
        let trackpadMode=false,tpX=0.5,tpY=0.5;
        let audioMuted=true,audioCtx=null,nextAudioTime=0;
        let lastMacClipboard='';
        let codecBadge='JPEG';
        let hudTimer=null,reconnectTimer=null,backoff=600,decoding=false,pendingBuf=null;
        let framesInSec=0,lastFpsTime=performance.now(),currentFps=0;
        let h264Decoder=null,h264ConfiguredKey='',lastKeyframeReqTs=0,h264AwaitingKey=false;
        const stickyMods={meta:false,ctrl:false,alt:false,shift:false};
        const pressedCodes=new Set();

        function showHud(){
          hud.classList.remove('hidden');
          clearTimeout(hudTimer);
          hudTimer=setTimeout(()=>hud.classList.add('hidden'),4200);
        }
        revealZone.addEventListener('pointerdown',showHud);
        window.addEventListener('mousemove',e=>{if(e.clientY<44)showHud();});
        document.addEventListener('gesturestart',e=>e.preventDefault(),{passive:false});
        document.addEventListener('gesturechange',e=>e.preventDefault(),{passive:false});

        function updateInputBtn(){
          if(!allowHostInput){
            releaseAllClientKeys();
            inputMode='view';
            inputBtn.textContent='보기 전용';
            inputBtn.classList.remove('active');
            localCursor.style.display='none';
            return;
          }
          if(inputMode==='direct'){
            inputBtn.textContent='원격 제어 ON';
            inputBtn.classList.add('active');
            if(trackpadMode)updateLocalCursorDOM();
          }else{
            releaseAllClientKeys();
            inputBtn.textContent='보기 전용';
            inputBtn.classList.remove('active');
            localCursor.style.display='none';
          }
        }

        function updateLocalCursorDOM(){
          if(!trackpadMode||inputMode!=='direct'||!allowHostInput){
            localCursor.style.display='none';
            return;
          }
          const r=cv.getBoundingClientRect();
          localCursor.style.display='block';
          localCursor.style.left=(r.left+tpX*r.width)+'px';
          localCursor.style.top=(r.top+tpY*r.height)+'px';
        }

        inputBtn.addEventListener('click',()=>{
          showHud();
          if(!allowHostInput){
            showToast('Mac 설정에서 원격 제어를 먼저 허용해 주세요');
            return;
          }
          inputMode=(inputMode==='direct')?'view':'direct';
          updateInputBtn();
        });

        touchModeBtn.addEventListener('click',()=>{
          showHud();
          trackpadMode=!trackpadMode;
          touchModeBtn.textContent=trackpadMode?'트랙패드':'직접 터치';
          touchModeBtn.classList.toggle('active',trackpadMode);
          updateLocalCursorDOM();
          showToast(trackpadMode?'가상 트랙패드 모드 (두 손가락 탭=우클릭 · 스크롤)':'직접 터치 모드');
        });

        kbBtn.addEventListener('click',()=>{
          showHud();
          kbBar.classList.toggle('show');
          kbBtn.classList.toggle('active',kbBar.classList.contains('show'));
        });

        audioBtn.addEventListener('click',async ()=>{
          showHud();
          audioMuted=!audioMuted;
          audioBtn.textContent=audioMuted?'🔇':'🔊';
          audioBtn.classList.toggle('active',!audioMuted);
          if(!audioMuted){
            try{
              if(!audioCtx){const AC=window.AudioContext||window.webkitAudioContext;audioCtx=new AC();}
              if(audioCtx.state==='suspended')await audioCtx.resume();
              nextAudioTime=audioCtx.currentTime+0.04;
            }catch(_){}
          }
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'audio',enabled:!audioMuted}));
          }
        });

        clipBtn.addEventListener('click',async ()=>{
          showHud();
          if(!ws||ws.readyState!==1||!authed)return;
          let sent=false;
          if(navigator.clipboard&&navigator.clipboard.readText){
            try{
              const txt=await navigator.clipboard.readText();
              if(txt&&txt!==lastMacClipboard){
                ws.send(JSON.stringify({type:'clip_set',text:txt.slice(0,32000)}));
                showToast('기기 클립보드를 Mac으로 전송했습니다');
                sent=true;
              }
            }catch(_){}
          }
          if(!sent&&lastMacClipboard&&navigator.clipboard&&navigator.clipboard.writeText){
            try{
              await navigator.clipboard.writeText(lastMacClipboard);
              showToast('Mac 클립보드를 기기로 복사했습니다');
              return;
            }catch(_){}
          }
          if(!sent){
            ws.send(JSON.stringify({type:'clip_get'}));
          }
        });

        uploadBtn.addEventListener('click',()=>{showHud();fileInput.click();});
        fileInput.addEventListener('change',()=>{
          if(fileInput.files&&fileInput.files.length>0)uploadFiles(fileInput.files);
          fileInput.value='';
        });

        async function uploadFiles(fileList){
          if(!token)return;
          for(const file of Array.from(fileList)){
            if(file.size>50*1024*1024){showToast('50MB 이하 파일만 전송할 수 있습니다: '+file.name);continue;}
            showToast('전송 중: '+file.name);
            try{
              const res=await fetch('/upload',{
                method:'POST',
                headers:{'X-MS-Token':token,'X-MS-Filename':encodeURIComponent(file.name),'Content-Type':'application/octet-stream'},
                body:file
              });
              const data=await res.json().catch(()=>({}));
              if(res.ok&&data.ok){showToast('Mac 다운로드 폴더에 저장됨: '+(data.name||file.name));}
              else{showToast('파일 전송 실패: '+(data.error||res.status));}
            }catch(_){showToast('파일 전송 중 오류 발생');}
          }
        }
        window.addEventListener('dragover',e=>{e.preventDefault();dropOverlay.classList.add('show');});
        window.addEventListener('dragleave',e=>{if(e.relatedTarget===null)dropOverlay.classList.remove('show');});
        window.addEventListener('drop',e=>{
          e.preventDefault();dropOverlay.classList.remove('show');
          if(e.dataTransfer&&e.dataTransfer.files&&e.dataTransfer.files.length>0){uploadFiles(e.dataTransfer.files);}
        });

        dispSel.addEventListener('change',()=>{
          showHud();
          const did=parseInt(dispSel.value,10);
          if(ws&&ws.readyState===1&&authed&&isFinite(did)&&did>0){
            ws.send(JSON.stringify({type:'switchDisplay',displayID:did}));
          }
        });

        fitBtn.addEventListener('click',()=>{
          showHud();
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'fit',vw:Math.round(window.innerWidth),vh:Math.round(window.innerHeight),dpr:window.devicePixelRatio||1}));
          }
        });
        rotBtn.addEventListener('click',()=>{
          showHud();
          if(ws&&ws.readyState===1&&authed){ws.send(JSON.stringify({type:'rotate'}));}
        });
        qualBtn.addEventListener('click',()=>{
          showHud();
          if(ws&&ws.readyState===1&&authed){ws.send(JSON.stringify({type:'cycleQuality'}));}
        });
        fsBtn.addEventListener('click',()=>{
          showHud();
          const el=document.documentElement;
          if(document.fullscreenElement){document.exitFullscreen().catch(()=>{});}
          else if(el.requestFullscreen){el.requestFullscreen().catch(()=>{});}
          else if(el.webkitRequestFullscreen){el.webkitRequestFullscreen();}
          else{showToast('Safari 공유 → 홈 화면에 추가를 이용해 주세요');}
        });
        retryBtn.addEventListener('click',()=>{backoff=600;connect();});

        function resizeCanvasLayout(){
          const vw=window.innerWidth,vh=window.innerHeight;
          const aspect=(cv.width||16)/(cv.height||9);
          if(vw/vh>aspect){cv.style.height=vh+'px';cv.style.width=Math.round(vh*aspect)+'px';}
          else{cv.style.width=vw+'px';cv.style.height=Math.round(vw/aspect)+'px';}
          updateLocalCursorDOM();
        }
        window.addEventListener('resize',()=>{
          resizeCanvasLayout();
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'viewport',vw:Math.round(window.innerWidth),vh:Math.round(window.innerHeight),dpr:window.devicePixelRatio||1}));
          }
        });

        function renderDisplaysList(list,activeID){
          if(!Array.isArray(list)||list.length===0){dispSel.style.display='none';return;}
          dispSel.textContent='';
          list.forEach(d=>{
            const opt=document.createElement('option');
            opt.value=String(d.id);
            opt.textContent=d.name+' ('+d.width+'×'+d.height+')';
            if(d.id===activeID)opt.selected=true;
            dispSel.appendChild(opt);
          });
          dispSel.style.display=list.length>1?'inline-block':'none';
        }

        function recordFrameStat(seq){
          framesInSec++;
          const now=performance.now();
          if(now-lastFpsTime>=1000){
            currentFps=Math.round(framesInSec*1000/(now-lastFpsTime));
            framesInSec=0;lastFpsTime=now;
            statsEl.textContent=cv.width+'×'+cv.height+' · '+currentFps+'fps · '+codecBadge;
          }
          if(ws&&ws.readyState===1){ws.send(JSON.stringify({type:'ack',seq}));}
        }

        function resetH264Decoder(){
          if(h264Decoder){try{h264Decoder.close();}catch(_){}}
          h264Decoder=null;h264ConfiguredKey='';h264AwaitingKey=false;
        }

        function decodeH264Frame(buf){
          if(!HAS_WEBCODECS)return;
          const dv=new DataView(buf);
          if(buf.byteLength<19)return;
          const seq=dv.getUint32(4);
          const w=dv.getUint16(8);
          const h=dv.getUint16(10);
          const tsMs=dv.getUint32(12);
          const flags=dv.getUint8(16);
          const avcLen=dv.getUint16(17);
          const isKey=(flags&1)!==0;
          if(19+avcLen>buf.byteLength)return;
          if(avcLen>=4){
            const avcBytes=new Uint8Array(buf,19,avcLen);
            const hex=n=>n.toString(16).padStart(2,'0');
            const codec='avc1.'+hex(avcBytes[1])+hex(avcBytes[2])+hex(avcBytes[3]);
            const cfgKey=codec+'_'+w+'x'+h+'_'+avcLen;
            if(!h264Decoder||h264Decoder.state==='closed'||h264ConfiguredKey!==cfgKey){
              resetH264Decoder();
              h264Decoder=new VideoDecoder({
                output:frame=>{
                  try{
                    const fw=frame.displayWidth||w,fh=frame.displayHeight||h;
                    if(cv.width!==fw||cv.height!==fh){cv.width=fw;cv.height=fh;resizeCanvasLayout();}
                    ctx.drawImage(frame,0,0,cv.width,cv.height);
                    codecBadge='H.264';
                  }finally{frame.close();}
                },
                error:()=>{
                  resetH264Decoder();
                  if(ws&&ws.readyState===1&&authed){ws.send(JSON.stringify({type:'keyframe'}));}
                }
              });
              try{
                h264Decoder.configure({codec,description:avcBytes.slice(),optimizeForLatency:true,hardwareAcceleration:'prefer-hardware'});
                h264ConfiguredKey=cfgKey;
              }catch(_){
                resetH264Decoder();
                if(ws&&ws.readyState===1&&authed){ws.send(JSON.stringify({type:'fallbackJPEG'}));}
                return;
              }
            }
          }
          if(!h264Decoder||h264Decoder.state!=='configured'){
            if(!isKey&&ws&&ws.readyState===1&&authed){ws.send(JSON.stringify({type:'keyframe'}));}
            return;
          }
          const payload=new Uint8Array(buf,19+avcLen);
          try{
            if(h264AwaitingKey&&!isKey){
              recordFrameStat(seq);
              const nowKf=performance.now();
              if(nowKf-lastKeyframeReqTs>=1000&&ws&&ws.readyState===1&&authed){
                lastKeyframeReqTs=nowKf;
                ws.send(JSON.stringify({type:'keyframe'}));
              }
              return;
            }
            if(h264Decoder.decodeQueueSize>4&&!isKey){
              h264AwaitingKey=true;
              recordFrameStat(seq);
              const nowKf=performance.now();
              if(nowKf-lastKeyframeReqTs>=1000&&ws&&ws.readyState===1&&authed){
                lastKeyframeReqTs=nowKf;
                ws.send(JSON.stringify({type:'keyframe'}));
              }
              return;
            }
            if(isKey)h264AwaitingKey=false;
            h264Decoder.decode(new EncodedVideoChunk({type:isKey?'key':'delta',timestamp:tsMs*1000,data:payload}));
            recordFrameStat(seq);
          }catch(_){
            resetH264Decoder();
            if(ws&&ws.readyState===1&&authed){ws.send(JSON.stringify({type:'keyframe'}));}
          }
        }

        function playAudioFrame(buf){
          if(audioMuted||!audioCtx||audioCtx.state!=='running'||buf.byteLength<=12)return;
          const dv=new DataView(buf);
          const sr=dv.getUint16(4);
          const ch=dv.getUint8(6);
          if(sr<8000||(ch!==1&&ch!==2))return;
          const pcmBytes=buf.byteLength-12;
          const samplesPerCh=Math.floor(pcmBytes/(2*ch));
          if(samplesPerCh<=0)return;
          const i16=new Int16Array(buf,12,samplesPerCh*ch);
          const ab=audioCtx.createBuffer(ch,samplesPerCh,sr);
          for(let c=0;c<ch;c++){
            const out=ab.getChannelData(c);
            for(let i=0;i<samplesPerCh;i++){out[i]=i16[i*ch+c]/32768.0;}
          }
          const src=audioCtx.createBufferSource();
          src.buffer=ab;
          src.connect(audioCtx.destination);
          const now=audioCtx.currentTime;
          if(nextAudioTime<now||nextAudioTime>now+0.25)nextAudioTime=now+0.025;
          src.start(nextAudioTime);
          nextAudioTime+=ab.duration;
        }

        async function drawFrameBuffer(buf){
          if(buf.byteLength<12)return;
          const dv=new DataView(buf);
          const magic=dv.getUint32(0);
          if(magic===0x4D534641){playAudioFrame(buf);return;}
          if(magic===0x4D534656){decodeH264Frame(buf);return;}
          if(magic!==0x4D534644||buf.byteLength<16)return;
          if(decoding){pendingBuf=buf;return;}
          decoding=true;
          try{
            const seq=dv.getUint32(4);
            const w=dv.getUint16(8);
            const h=dv.getUint16(10);
            const blob=new Blob([new Uint8Array(buf,16)],{type:'image/jpeg'});
            if(typeof createImageBitmap==='function'){
              const bmp=await createImageBitmap(blob);
              try{
                if(cv.width!==w||cv.height!==h){cv.width=w;cv.height=h;resizeCanvasLayout();}
                ctx.drawImage(bmp,0,0,cv.width,cv.height);
                codecBadge='JPEG';
              }finally{if(bmp&&typeof bmp.close==='function')bmp.close();}
            }else{
              const url=URL.createObjectURL(blob);
              await new Promise(res=>{
                const img=new Image();
                img.onload=()=>{
                  if(cv.width!==w||cv.height!==h){cv.width=w;cv.height=h;resizeCanvasLayout();}
                  ctx.drawImage(img,0,0,cv.width,cv.height);
                  codecBadge='JPEG';
                  URL.revokeObjectURL(url);res();
                };
                img.onerror=()=>{URL.revokeObjectURL(url);res();};
                img.src=url;
              });
            }
            recordFrameStat(seq);
          }catch(_){
          }finally{
            decoding=false;
            if(pendingBuf){const next=pendingBuf;pendingBuf=null;drawFrameBuffer(next);}
          }
        }

        function sendNormalizedPointer(kind,nx,ny,button){
          if(!allowHostInput||inputMode!=='direct'||!ws||ws.readyState!==1||!authed)return;
          ws.send(JSON.stringify({type:'ptr',kind,nx:+Math.max(0,Math.min(1,nx)).toFixed(5),ny:+Math.max(0,Math.min(1,ny)).toFixed(5),btn:button||0}));
        }
        function sendPointer(kind,e,button,allowClamp){
          if(!allowHostInput||inputMode!=='direct'||!ws||ws.readyState!==1||!authed)return;
          const r=cv.getBoundingClientRect();
          if(r.width<=0||r.height<=0)return;
          let nx=(e.clientX-r.left)/r.width,ny=(e.clientY-r.top)/r.height;
          if(allowClamp){nx=Math.max(0,Math.min(1,nx));ny=Math.max(0,Math.min(1,ny));}
          else if(nx<0||nx>1||ny<0||ny>1){return;}
          sendNormalizedPointer(kind,nx,ny,button);
        }

        let activePointer=false,activeButton=0,lastMoveTs=0;
        const activeTouches=new Map();
        let tpStartTs=0,tpMoved=false,tpDragging=false,tpLastTapTs=0,tpTwoFinger=false,tpLastY=0,tpLastX=0;

        cv.addEventListener('pointerdown',e=>{
          if(inputMode!=='direct'||!allowHostInput){showHud();return;}
          e.preventDefault();
          cv.setPointerCapture&&cv.setPointerCapture(e.pointerId);
          if(trackpadMode&&(e.pointerType==='touch'||e.pointerType==='pen')){
            activeTouches.set(e.pointerId,{x:e.clientX,y:e.clientY});
            if(activeTouches.size===1){
              const now=performance.now();
              tpStartTs=now;tpMoved=false;tpTwoFinger=false;tpLastX=e.clientX;tpLastY=e.clientY;
              if(now-tpLastTapTs<280){tpDragging=true;sendNormalizedPointer('down',tpX,tpY,0);}
            }else if(activeTouches.size===2){
              tpTwoFinger=true;tpMoved=false;tpLastX=e.clientX;tpLastY=e.clientY;
            }
            return;
          }
          activePointer=true;activeButton=(e.button===2?2:0);
          sendPointer('down',e,activeButton,false);
        });

        cv.addEventListener('pointermove',e=>{
          if(trackpadMode&&(e.pointerType==='touch'||e.pointerType==='pen')){
            if(!activeTouches.has(e.pointerId))return;
            const prev=activeTouches.get(e.pointerId);
            const dx=e.clientX-prev.x,dy=e.clientY-prev.y;
            activeTouches.set(e.pointerId,{x:e.clientX,y:e.clientY});
            if(Math.hypot(dx,dy)>2)tpMoved=true;
            const now=performance.now();if(now-lastMoveTs<14)return;lastMoveTs=now;
            if(tpTwoFinger){
              if(ws&&ws.readyState===1&&authed){
                ws.send(JSON.stringify({type:'scroll',nx:+tpX.toFixed(5),ny:+tpY.toFixed(5),dx:Math.round(-dx*1.4),dy:Math.round(-dy*1.4)}));
              }
              return;
            }
            const r=cv.getBoundingClientRect();
            const sens=1.35;
            tpX=Math.max(0,Math.min(1,tpX+(dx*sens)/Math.max(1,r.width)));
            tpY=Math.max(0,Math.min(1,tpY+(dy*sens)/Math.max(1,r.height)));
            updateLocalCursorDOM();
            sendNormalizedPointer(tpDragging?'drag':'move',tpX,tpY,0);
            return;
          }
          if(!activePointer&&(e.pointerType==='touch'||e.pointerType==='pen'))return;
          const now=performance.now();if(now-lastMoveTs<14)return;lastMoveTs=now;
          sendPointer(activePointer?'drag':'move',e,activePointer?activeButton:0,activePointer);
        });

        function endPointer(e){
          if(trackpadMode&&activeTouches.has(e.pointerId)){
            e.preventDefault();
            activeTouches.delete(e.pointerId);
            if(tpDragging&&activeTouches.size===0){
              tpDragging=false;sendNormalizedPointer('up',tpX,tpY,0);return;
            }
            if(!tpMoved&&performance.now()-tpStartTs<240&&activeTouches.size===0){
              if(tpTwoFinger){
                sendNormalizedPointer('down',tpX,tpY,2);
                setTimeout(()=>sendNormalizedPointer('up',tpX,tpY,2),30);
              }else{
                tpLastTapTs=performance.now();
                sendNormalizedPointer('down',tpX,tpY,0);
                setTimeout(()=>sendNormalizedPointer('up',tpX,tpY,0),30);
              }
            }
            if(activeTouches.size===0)tpTwoFinger=false;
            return;
          }
          if(!activePointer)return;
          e.preventDefault();
          const btn=activeButton;activePointer=false;activeButton=0;
          sendPointer('up',e,btn,true);
        }
        cv.addEventListener('pointerup',endPointer);
        cv.addEventListener('pointercancel',endPointer);
        cv.addEventListener('contextmenu',e=>{if(allowHostInput&&inputMode==='direct')e.preventDefault();});
        cv.addEventListener('wheel',e=>{
          if(!allowHostInput||inputMode!=='direct'||!ws||ws.readyState!==1||!authed)return;
          e.preventDefault();
          const r=cv.getBoundingClientRect();
          const nx=(e.clientX-r.left)/r.width,ny=(e.clientY-r.top)/r.height;
          ws.send(JSON.stringify({type:'scroll',nx:+nx.toFixed(5),ny:+ny.toFixed(5),dx:Math.round(e.deltaX),dy:Math.round(e.deltaY)}));
        },{passive:false});

        // Physical Keyboard & Mobile Shortcut Bar
        function sendKey(down,code,mods){
          if(!allowHostInput||inputMode!=='direct'||!ws||ws.readyState!==1||!authed)return;
          ws.send(JSON.stringify({
            type:'key',
            down:!!down,
            code:String(code||''),
            meta:!!(mods.meta||stickyMods.meta),
            ctrl:!!(mods.ctrl||stickyMods.ctrl),
            alt:!!(mods.alt||stickyMods.alt),
            shift:!!(mods.shift||stickyMods.shift)
          }));
        }
        function clearStickyMods(){
          for(const k of Object.keys(stickyMods))stickyMods[k]=false;
          kbBar.querySelectorAll('button[data-mod]').forEach(b=>b.classList.remove('on'));
        }
        function releaseAllClientKeys(){
          if(pressedCodes.size===0)return;
          const codes=Array.from(pressedCodes);
          pressedCodes.clear();
          if(!ws||ws.readyState!==1||!authed)return;
          for(const code of codes){
            ws.send(JSON.stringify({type:'key',down:false,code,meta:false,ctrl:false,alt:false,shift:false}));
          }
        }
        window.addEventListener('blur',releaseAllClientKeys);
        window.addEventListener('keydown',e=>{
          if(!allowHostInput||inputMode!=='direct'||!authed||document.activeElement===imeInput)return;
          if(e.isComposing||e.keyCode===229)return;
          if(e.code){
            e.preventDefault();
            pressedCodes.add(e.code);
            sendKey(true,e.code,{meta:e.metaKey,ctrl:e.ctrlKey,alt:e.altKey,shift:e.shiftKey});
          }
        });
        window.addEventListener('keyup',e=>{
          if(!allowHostInput||inputMode!=='direct'||!authed||document.activeElement===imeInput)return;
          if(e.code){
            e.preventDefault();
            pressedCodes.delete(e.code);
            sendKey(false,e.code,{meta:e.metaKey,ctrl:e.ctrlKey,alt:e.altKey,shift:e.shiftKey});
          }
        });
        kbBar.addEventListener('click',e=>{
          const btn=e.target.closest('button');if(!btn)return;
          const mod=btn.getAttribute('data-mod');
          if(mod){
            stickyMods[mod]=!stickyMods[mod];
            btn.classList.toggle('on',stickyMods[mod]);
            return;
          }
          const combo=btn.getAttribute('data-combo');
          if(combo){
            const parts=combo.split(':');
            const m={meta:parts[0]==='meta',ctrl:parts[0]==='ctrl',alt:parts[0]==='alt',shift:parts[0]==='shift'};
            sendKey(true,parts[1],m);
            setTimeout(()=>sendKey(false,parts[1],m),35);
            clearStickyMods();
            return;
          }
          const code=btn.getAttribute('data-code');
          if(code){
            sendKey(true,code,{});
            setTimeout(()=>sendKey(false,code,{}),35);
            clearStickyMods();
          }
        });
        softKbBtn.addEventListener('click',()=>{
          if(!allowHostInput||inputMode!=='direct'){showToast('원격 제어를 먼저 켜 주세요');return;}
          imeInput.value='';imeInput.focus();
        });
        let imeComposing=false;
        imeInput.addEventListener('compositionstart',()=>{imeComposing=true;});
        imeInput.addEventListener('compositionend',()=>{
          imeComposing=false;
          const t=imeInput.value;imeInput.value='';
          if(t&&ws&&ws.readyState===1&&authed&&allowHostInput&&inputMode==='direct'){
            ws.send(JSON.stringify({type:'text',text:t}));
          }
        });
        imeInput.addEventListener('input',()=>{
          if(imeComposing)return;
          const t=imeInput.value;imeInput.value='';
          if(t&&ws&&ws.readyState===1&&authed&&allowHostInput&&inputMode==='direct'){
            ws.send(JSON.stringify({type:'text',text:t}));
          }
        });
        imeInput.addEventListener('keydown',e=>{
          if(e.key==='Backspace'&&!imeInput.value){e.preventDefault();sendKey(true,'Backspace',{});setTimeout(()=>sendKey(false,'Backspace',{}),25);}
          else if(e.key==='Enter'){e.preventDefault();sendKey(true,'Enter',{});setTimeout(()=>sendKey(false,'Enter',{}),25);}
        });

        function connect(){
          clearTimeout(reconnectTimer);
          resetH264Decoder();
          if(!token){
            dot.className='err';
            bTitle.textContent='연결 토큰이 없습니다';
            bSub.textContent='MacSuite에서 QR 코드를 다시 스캔하거나 전체 연결 주소를 열어 주세요.';
            retryBtn.style.display='none';
            banner.classList.remove('hidden');
            return;
          }
          if(ws){try{ws.close();}catch(_){}}
          authed=false;dot.className='';statusEl.textContent='연결 중…';
          const scheme=(location.protocol==='https:')?'wss://':WS_SCHEME;
          const url=scheme+location.hostname+':'+WS_PORT+'/ws';
          ws=new WebSocket(url);
          ws.binaryType='arraybuffer';
          ws.onopen=()=>{
            ws.send(JSON.stringify({
              type:'auth',
              token,
              webcodecs:HAS_WEBCODECS,
              audio:!audioMuted,
              vw:Math.round(window.innerWidth),
              vh:Math.round(window.innerHeight),
              dpr:window.devicePixelRatio||1,
              ua:(navigator.userAgent||'').slice(0,80)
            }));
          };
          ws.onmessage=ev=>{
            if(typeof ev.data==='string'){
              let msg;try{msg=JSON.parse(ev.data);}catch(_){return;}
              if(msg.type==='welcome'){
                authed=true;backoff=600;
                allowHostInput=!!msg.allowInput;
                if(msg.defaultDirectInput&&allowHostInput)inputMode='direct';
                if(msg.qualityLabel)qualBtn.textContent=msg.qualityLabel;
                if(msg.codec)codecBadge=msg.codec;
                if(Array.isArray(msg.displays))renderDisplaysList(msg.displays,msg.activeDisplayID);
                updateInputBtn();
                requestWakeLock();
                dot.className='ok';
                statusEl.textContent=HOST_NAME?('연결됨 · '+HOST_NAME):'연결됨';
                banner.classList.add('hidden');
                showHud();
              }else if(msg.type==='config'){
                if(typeof msg.allowInput==='boolean')allowHostInput=msg.allowInput;
                if(msg.qualityLabel)qualBtn.textContent=msg.qualityLabel;
                if(msg.codec)codecBadge=msg.codec;
                if(Array.isArray(msg.displays))renderDisplaysList(msg.displays,msg.activeDisplayID);
                updateInputBtn();
              }else if(msg.type==='clip'){
                if(typeof msg.text==='string'&&msg.text.length>0){
                  lastMacClipboard=msg.text;
                  if(navigator.clipboard&&navigator.clipboard.writeText){
                    navigator.clipboard.writeText(msg.text).then(()=>showToast('Mac 클립보드 동기화됨')).catch(()=>{});
                  }
                }
              }else if(msg.type==='error'){
                dot.className='err';
                bTitle.textContent='인증 실패';
                bSub.textContent=msg.message||'세션이 만료되었습니다. MacSuite에서 QR을 다시 스캔해 주세요.';
                retryBtn.style.display='none';
                banner.classList.remove('hidden');
              }
            }else if(ev.data instanceof ArrayBuffer){
              drawFrameBuffer(ev.data);
            }
          };
          ws.onclose=()=>{
            authed=false;dot.className='err';
            pressedCodes.clear();
            resetH264Decoder();
            statusEl.textContent='재연결 대기…';
            bTitle.textContent='연결이 끊어졌습니다';
            bSub.textContent='네트워크 연결을 확인하며 자동으로 다시 연결하고 있습니다.';
            retryBtn.style.display='inline-block';
            banner.classList.remove('hidden');
            reconnectTimer=setTimeout(()=>{backoff=Math.min(5000,backoff*1.5);connect();},backoff);
          };
        }

        document.addEventListener('visibilitychange',()=>{
          if(document.hidden){
            releaseAllClientKeys();
          }else{
            requestWakeLock();
            if(!ws||ws.readyState!==1){backoff=500;connect();}
          }
        });

        resizeCanvasLayout();
        showHud();
        connect();
        })();
        </script>
        </body>
        </html>
        """
        return Data(html.utf8)
    }
}
