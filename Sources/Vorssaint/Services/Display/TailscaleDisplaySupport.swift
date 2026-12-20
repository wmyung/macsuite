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

/// Whether the secondary tablet/device shows an independent extended desktop or mirrors the primary Mac screen.
enum TailscaleDisplayMode: String, CaseIterable, Identifiable, Codable {
    case extend
    case mirror

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .extend: return korean ? "확장 화면 (창 옮기기)" : "Extend Desktop"
        case .mirror: return korean ? "주 화면 복제 (미러링)" : "Mirror Main Display"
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

/// Streaming frame rate & JPEG quality profile tuned for Tailscale direct LAN and DERP relays.
enum TailscaleDisplayQuality: String, CaseIterable, Identifiable, Codable {
    case balanced
    case sharp
    case smooth
    case lowBandwidth

    var id: String { rawValue }

    var targetFPS: Int {
        switch self {
        case .balanced: return 30
        case .sharp: return 30
        case .smooth: return 60
        case .lowBandwidth: return 20
        }
    }

    var jpegQuality: Double {
        switch self {
        case .balanced: return 0.70
        case .sharp: return 0.84
        case .smooth: return 0.58
        case .lowBandwidth: return 0.48
        }
    }

    var maxEncodeLongEdge: Int {
        switch self {
        case .balanced: return 1920
        case .sharp: return 2560
        case .smooth: return 1600
        case .lowBandwidth: return 1280
        }
    }

    func label(korean: Bool) -> String {
        switch self {
        case .balanced: return korean ? "균형 (30fps · 권장)" : "Balanced (30fps · Default)"
        case .sharp: return korean ? "선명하게 (텍스트 최적)" : "Sharp (Text Crisp)"
        case .smooth: return korean ? "부드럽게 (60fps)" : "Smooth (60fps)"
        case .lowBandwidth: return korean ? "저대역 (외부/릴레이)" : "Low Bandwidth (Relay)"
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

    /// Strict `Host` header validation defending against DNS rebinding attacks.
    static func isValidHostHeader(_ rawHost: String?, expectedHost: String, expectedPort: UInt16) -> Bool {
        guard let rawHost else { return false }
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let host = expectedHost.lowercased()
        if trimmed == "\(host):\(expectedPort)" { return true }
        if expectedPort == 80 && trimmed == host { return true }
        return false
    }

    /// Strict WebSocket `Origin` validation defending against Cross-Site WebSocket Hijacking (CSWSH).
    static func isValidWebSocketOrigin(_ rawOrigin: String?, expectedHost: String, expectedHTTPPort: UInt16) -> Bool {
        guard let rawOrigin else { return false }
        let trimmed = rawOrigin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let host = expectedHost.lowercased()
        if trimmed == "http://\(host):\(expectedHTTPPort)" { return true }
        if expectedHTTPPort == 80 && trimmed == "http://\(host)" { return true }
        return false
    }

    /// Builds the browser connection URL keeping the session secret strictly in the URL fragment (`#t=`),
    /// never in the query string, so it is never sent in HTTP requests or referrer headers.
    static func connectionURLString(tailscaleIP: String, httpPort: UInt16, token: String) -> String {
        "http://\(tailscaleIP):\(httpPort)/#t=\(token)"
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
    }

    static func manifestJSON(hostName: String) -> Data {
        let safeName = hostName
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\"", with: "")
        let json = """
        {
          "name": "MacSuite Display (\(safeName))",
          "short_name": "MacSuite Display",
          "start_url": "/",
          "display": "standalone",
          "orientation": "any",
          "background_color": "#090b10",
          "theme_color": "#090b10"
        }
        """
        return Data(json.utf8)
    }

    static func indexHTML(wsPort: UInt16, hostName: String, displayWidth: Int, displayHeight: Int) -> Data {
        let safeHost = escapeHTML(hostName)
        let html = """
        <!doctype html>
        <html lang="ko">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
        <meta name="apple-mobile-web-app-capable" content="yes">
        <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
        <meta name="apple-mobile-web-app-title" content="MacSuite Display">
        <meta name="referrer" content="no-referrer">
        <link rel="manifest" href="/manifest.json">
        <title>MacSuite Display · \(safeHost)</title>
        <style>
        *{box-sizing:border-box;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
        html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:#090b10;color:#eef2f7;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","Apple SD Gothic Neo",sans-serif;touch-action:none}
        #stage{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;background:#090b10;touch-action:none}
        canvas{display:block;max-width:100vw;max-height:100vh;object-fit:contain;touch-action:none;background:#090b10}
        #hud{position:fixed;top:max(10px,env(safe-area-inset-top));left:50%;transform:translateX(-50%);display:flex;align-items:center;gap:8px;padding:6px 12px;border-radius:999px;background:rgba(18,22,30,.82);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);border:1px solid rgba(255,255,255,.12);font-size:12px;z-index:20;transition:opacity .25s ease,transform .25s ease;max-width:94vw;white-space:nowrap}
        #hud.hidden{opacity:0;pointer-events:none;transform:translate(-50%,-10px)}
        #dot{width:8px;height:8px;border-radius:50%;background:#f59e0b;flex:none}
        #dot.ok{background:#22c55e}
        #dot.err{background:#ef4444}
        .btn{appearance:none;border:0;border-radius:999px;padding:4px 10px;background:rgba(255,255,255,.12);color:#fff;font-size:11.5px;font-weight:600;cursor:pointer}
        .btn:active{background:rgba(255,255,255,.24)}
        .btn.active{background:#0a84ff}
        #revealZone{position:fixed;top:0;left:0;right:0;height:28px;z-index:15}
        #banner{position:fixed;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px;padding:24px;text-align:center;background:rgba(9,11,16,.9);z-index:30}
        #banner.hidden{display:none}
        .title{font-size:17px;font-weight:700}
        .sub{font-size:13px;color:rgba(238,242,247,.72);max-width:420px;line-height:1.5}
        </style>
        </head>
        <body>
        <div id="revealZone"></div>
        <div id="hud">
          <span id="dot"></span>
          <span id="status">연결 중…</span>
          <span id="stats" style="opacity:.7">\(displayWidth)×\(displayHeight)</span>
          <button class="btn" id="fitBtn" type="button">화면 맞춤</button>
          <button class="btn" id="rotBtn" type="button">회전</button>
          <button class="btn" id="qualBtn" type="button">화질</button>
          <button class="btn" id="inputBtn" type="button">보기 전용</button>
          <button class="btn" id="fsBtn" type="button">전체화면</button>
        </div>
        <div id="stage"><canvas id="cv" width="\(displayWidth)" height="\(displayHeight)"></canvas></div>
        <div id="banner">
          <div class="title" id="bTitle">MacSuite 보조 모니터 연결 중…</div>
          <div class="sub" id="bSub">\(safeHost)의 확장 디스플레이에 안전하게 연결하고 있습니다.</div>
          <button class="btn active" id="retryBtn" type="button" style="display:none;padding:8px 18px;font-size:13px">다시 연결</button>
        </div>
        <script>
        (()=>{
        const WS_PORT=\(wsPort);
        const cv=document.getElementById('cv');
        const ctx=cv.getContext('2d',{alpha:false,desynchronized:true});
        const hud=document.getElementById('hud');
        const dot=document.getElementById('dot');
        const statusEl=document.getElementById('status');
        const statsEl=document.getElementById('stats');
        const fitBtn=document.getElementById('fitBtn');
        const rotBtn=document.getElementById('rotBtn');
        const qualBtn=document.getElementById('qualBtn');
        const inputBtn=document.getElementById('inputBtn');
        const fsBtn=document.getElementById('fsBtn');
        const banner=document.getElementById('banner');
        const bTitle=document.getElementById('bTitle');
        const bSub=document.getElementById('bSub');
        const retryBtn=document.getElementById('retryBtn');
        const revealZone=document.getElementById('revealZone');

        let wakeLock=null;
        async function requestWakeLock(){
          try{
            if('wakeLock' in navigator && !wakeLock){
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
        let hudTimer=null,reconnectTimer=null,backoff=600,decoding=false,pendingBuf=null;
        let framesInSec=0,lastFpsTime=performance.now(),currentFps=0;

        function showHud(){
          hud.classList.remove('hidden');
          clearTimeout(hudTimer);
          hudTimer=setTimeout(()=>hud.classList.add('hidden'),3200);
        }
        revealZone.addEventListener('pointerdown',showHud);
        window.addEventListener('mousemove',e=>{if(e.clientY<44)showHud();});
        document.addEventListener('gesturestart',e=>e.preventDefault(),{passive:false});
        document.addEventListener('gesturechange',e=>e.preventDefault(),{passive:false});

        function updateInputBtn(){
          if(!allowHostInput){
            inputMode='view';
            inputBtn.textContent='보기 전용';
            inputBtn.classList.remove('active');
            return;
          }
          if(inputMode==='direct'){
            inputBtn.textContent='터치 입력 ON';
            inputBtn.classList.add('active');
          }else{
            inputBtn.textContent='보기 전용';
            inputBtn.classList.remove('active');
          }
        }

        inputBtn.addEventListener('click',()=>{
          showHud();
          if(!allowHostInput){
            statusEl.textContent='Mac에서 터치 입력 허용 필요';
            return;
          }
          inputMode=(inputMode==='direct')?'view':'direct';
          updateInputBtn();
        });

        fitBtn.addEventListener('click',()=>{
          showHud();
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'fit',vw:Math.round(window.innerWidth),vh:Math.round(window.innerHeight),dpr:window.devicePixelRatio||1}));
          }
        });

        rotBtn.addEventListener('click',()=>{
          showHud();
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'rotate'}));
          }
        });

        qualBtn.addEventListener('click',()=>{
          showHud();
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'cycleQuality'}));
          }
        });

        fsBtn.addEventListener('click',()=>{
          showHud();
          const el=document.documentElement;
          if(document.fullscreenElement){document.exitFullscreen().catch(()=>{});}
          else if(el.requestFullscreen){el.requestFullscreen().catch(()=>{});}
          else if(el.webkitRequestFullscreen){el.webkitRequestFullscreen();}
          else{statusEl.textContent='Safari 공유 → 홈 화면에 추가';}
        });

        retryBtn.addEventListener('click',()=>{backoff=600;connect();});

        function resizeCanvasLayout(){
          const vw=window.innerWidth,vh=window.innerHeight;
          const aspect=(cv.width||16)/(cv.height||9);
          if(vw/vh>aspect){cv.style.height=vh+'px';cv.style.width=Math.round(vh*aspect)+'px';}
          else{cv.style.width=vw+'px';cv.style.height=Math.round(vw/aspect)+'px';}
        }
        window.addEventListener('resize',()=>{
          resizeCanvasLayout();
          if(ws&&ws.readyState===1&&authed){
            ws.send(JSON.stringify({type:'viewport',vw:Math.round(window.innerWidth),vh:Math.round(window.innerHeight),dpr:window.devicePixelRatio||1}));
          }
        });

        async function drawFrameBuffer(buf){
          if(decoding){pendingBuf=buf;return;}
          decoding=true;
          try{
            const dv=new DataView(buf);
            if(buf.byteLength<16||dv.getUint32(0)!==0x4D534644)return;
            const seq=dv.getUint32(4);
            const w=dv.getUint16(8);
            const h=dv.getUint16(10);
            const blob=new Blob([new Uint8Array(buf,16)],{type:'image/jpeg'});
            if(typeof createImageBitmap==='function'){
              const bmp=await createImageBitmap(blob);
              try{
                if(cv.width!==w||cv.height!==h){cv.width=w;cv.height=h;resizeCanvasLayout();}
                ctx.drawImage(bmp,0,0,cv.width,cv.height);
              }finally{
                if(bmp&&typeof bmp.close==='function')bmp.close();
              }
            }else{
              const url=URL.createObjectURL(blob);
              await new Promise(res=>{
                const img=new Image();
                img.onload=()=>{
                  if(cv.width!==w||cv.height!==h){cv.width=w;cv.height=h;resizeCanvasLayout();}
                  ctx.drawImage(img,0,0,cv.width,cv.height);
                  URL.revokeObjectURL(url);
                  res();
                };
                img.onerror=()=>{URL.revokeObjectURL(url);res();};
                img.src=url;
              });
            }
            framesInSec++;
            const now=performance.now();
            if(now-lastFpsTime>=1000){
              currentFps=Math.round(framesInSec*1000/(now-lastFpsTime));
              framesInSec=0;lastFpsTime=now;
              statsEl.textContent=cv.width+'×'+cv.height+' · '+currentFps+'fps';
            }
            if(ws&&ws.readyState===1){ws.send(JSON.stringify({type:'ack',seq}));}
          }catch(_){
          }finally{
            decoding=false;
            if(pendingBuf){const next=pendingBuf;pendingBuf=null;drawFrameBuffer(next);}
          }
        }

        function sendPointer(kind,e,button,allowClamp){
          if(!allowHostInput||inputMode!=='direct'||!ws||ws.readyState!==1||!authed)return;
          const r=cv.getBoundingClientRect();
          if(r.width<=0||r.height<=0)return;
          let nx=(e.clientX-r.left)/r.width;
          let ny=(e.clientY-r.top)/r.height;
          if(allowClamp){
            nx=Math.max(0,Math.min(1,nx));
            ny=Math.max(0,Math.min(1,ny));
          }else if(nx<0||nx>1||ny<0||ny>1){
            return;
          }
          ws.send(JSON.stringify({type:'ptr',kind,nx:+nx.toFixed(5),ny:+ny.toFixed(5),btn:button||0}));
        }
        let activePointer=false,activeButton=0,lastMoveTs=0;
        cv.addEventListener('pointerdown',e=>{
          if(inputMode!=='direct'||!allowHostInput){showHud();return;}
          e.preventDefault();activePointer=true;activeButton=(e.button===2?2:0);
          cv.setPointerCapture&&cv.setPointerCapture(e.pointerId);
          sendPointer('down',e,activeButton,false);
        });
        cv.addEventListener('pointermove',e=>{
          if(!activePointer&&(e.pointerType==='touch'||e.pointerType==='pen'))return;
          const now=performance.now();if(now-lastMoveTs<16)return;lastMoveTs=now;
          sendPointer(activePointer?'drag':'move',e,activePointer?activeButton:0,activePointer);
        });
        function endPointer(e){
          if(!activePointer)return;
          e.preventDefault();
          const btn=activeButton;
          activePointer=false;activeButton=0;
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

        function connect(){
          clearTimeout(reconnectTimer);
          if(!token){
            dot.className='err';
            bTitle.textContent='연결 토큰이 없습니다';
            bSub.textContent='MacSuite에서 QR 코드를 다시 스캔하거나 전체 연결 주소를 열어 주세요.';
            retryBtn.style.display='none';
            banner.classList.remove('hidden');
            return;
          }
          if(ws){try{ws.close();}catch(_){}}
          authed=false;
          dot.className='';
          statusEl.textContent='연결 중…';
          const url='ws://'+location.hostname+':'+WS_PORT+'/ws';
          ws=new WebSocket(url);
          ws.binaryType='arraybuffer';
          ws.onopen=()=>{
            ws.send(JSON.stringify({
              type:'auth',
              token,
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
                if(msg.qualityLabel)qualBtn.textContent=msg.qualityLabel;
                updateInputBtn();
                requestWakeLock();
                dot.className='ok';
                statusEl.textContent='연결됨 · \(safeHost)';
                banner.classList.add('hidden');
                showHud();
              }else if(msg.type==='config'){
                if(typeof msg.allowInput==='boolean')allowHostInput=msg.allowInput;
                if(msg.qualityLabel)qualBtn.textContent=msg.qualityLabel;
                updateInputBtn();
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
            statusEl.textContent='재연결 대기…';
            bTitle.textContent='연결이 끊어졌습니다';
            bSub.textContent='Tailscale 연결을 확인하며 자동으로 다시 연결하고 있습니다.';
            retryBtn.style.display='inline-block';
            banner.classList.remove('hidden');
            reconnectTimer=setTimeout(()=>{backoff=Math.min(5000,backoff*1.5);connect();},backoff);
          };
        }

        document.addEventListener('visibilitychange',()=>{
          if(!document.hidden){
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
