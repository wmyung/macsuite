// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum WiFiDNSPreset: String, CaseIterable, Identifiable, Codable {
    case automatic
    case cloudflare
    case google
    case quad9
    case cloudflareSecurity

    var id: String { rawValue }

    /// Strictly allowlisted static IPv4/IPv6 DNS server literals (never user-arbitrary shell strings).
    var servers: [String] {
        switch self {
        case .automatic:
            return []
        case .cloudflare:
            return ["1.1.1.1", "1.0.0.1"]
        case .google:
            return ["8.8.8.8", "8.8.4.4"]
        case .quad9:
            return ["9.9.9.9", "149.112.112.112"]
        case .cloudflareSecurity:
            return ["1.1.1.2", "1.0.0.2"]
        }
    }

    var probeHost: String? {
        servers.first
    }

    func title(korean: Bool) -> String {
        switch self {
        case .automatic:
            return korean ? "자동 (DHCP · 공용 Wi-Fi 안전)" : "Automatic (DHCP · Captive-Safe)"
        case .cloudflare:
            return "Cloudflare (1.1.1.1)"
        case .google:
            return "Google (8.8.8.8)"
        case .quad9:
            return "Quad9 (9.9.9.9)"
        case .cloudflareSecurity:
            return korean ? "Cloudflare 악성 차단 (1.1.1.2)" : "Cloudflare Malware Block (1.1.1.2)"
        }
    }

    static func matching(servers: [String]) -> WiFiDNSPreset? {
        let normalized = servers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if normalized.isEmpty { return .automatic }
        for preset in allCases where preset != .automatic {
            if normalized == preset.servers {
                return preset
            }
        }
        return nil
    }
}

enum WiFiBand: String, Codable, Equatable, Hashable {
    case ghz24 = "2.4 GHz"
    case ghz5 = "5 GHz"
    case ghz6 = "6 GHz"
    case unknown = "Wi-Fi"

    var preferenceRank: Int {
        switch self {
        case .ghz6: return 3
        case .ghz5: return 2
        case .ghz24: return 1
        case .unknown: return 0
        }
    }
}

enum WiFiQualityGrade: String, Equatable {
    case excellent
    case good
    case fair
    case weak
    case disconnected

    func label(korean: Bool) -> String {
        switch self {
        case .excellent:    return korean ? "최상" : "Excellent"
        case .good:         return korean ? "양호" : "Good"
        case .fair:         return korean ? "보통" : "Fair"
        case .weak:         return korean ? "약함" : "Weak"
        case .disconnected: return korean ? "연결 안 됨" : "Disconnected"
        }
    }
}

enum WiFiCaptivePortalState: String, Equatable {
    case unknown
    case online
    case captivePortal
    case offline

    func label(korean: Bool) -> String {
        switch self {
        case .unknown:       return korean ? "확인 전" : "Unknown"
        case .online:        return korean ? "인터넷 정상" : "Internet OK"
        case .captivePortal: return korean ? "로그인 페이지 필요 (캡티브 포털)" : "Captive Portal Login Required"
        case .offline:       return korean ? "인터넷 응답 없음" : "No Internet Response"
        }
    }
}

struct WiFiLinkSnapshot: Equatable {
    let interfaceName: String
    let serviceName: String?
    let powerOn: Bool
    let isAssociated: Bool
    let ssid: String?
    let bssid: String?
    let rssi: Int
    let noise: Int
    let transmitRateMbps: Double
    let channelNumber: Int
    let channelWidthMHz: Int
    let band: WiFiBand
    let gatewayAddress: String?
    let gatewayPingMs: Double?
    /// `nil` means DNS lookup failed/unavailable; `[]` means Automatic (DHCP); non-empty means explicit DNS servers.
    let dnsServers: [String]?
    let captiveState: WiFiCaptivePortalState
    let sampledAt: Date

    var snr: Int {
        guard isAssociated, rssi < 0, noise < 0 else { return 0 }
        return max(0, rssi - noise)
    }

    var qualityScore: Int {
        WiFiOptimizerSupport.computeQualityScore(
            isAssociated: isAssociated,
            rssi: rssi,
            noise: noise,
            txRateMbps: transmitRateMbps,
            gatewayPingMs: gatewayPingMs
        )
    }

    var qualityGrade: WiFiQualityGrade {
        guard powerOn, isAssociated else { return .disconnected }
        let s = qualityScore
        if s >= 80 { return .excellent }
        if s >= 60 { return .good }
        if s >= 40 { return .fair }
        return .weak
    }

    static let empty = WiFiLinkSnapshot(
        interfaceName: "en0",
        serviceName: nil,
        powerOn: false,
        isAssociated: false,
        ssid: nil,
        bssid: nil,
        rssi: 0,
        noise: 0,
        transmitRateMbps: 0,
        channelNumber: 0,
        channelWidthMHz: 0,
        band: .unknown,
        gatewayAddress: nil,
        gatewayPingMs: nil,
        dnsServers: nil,
        captiveState: .unknown,
        sampledAt: Date()
    )
}

struct WiFiScannedNetwork: Identifiable, Equatable {
    let id: String
    let ssid: String
    let bssid: String?
    let rssi: Int
    let noise: Int
    let channelNumber: Int
    let band: WiFiBand
    let isKnown: Bool
    let isCurrent: Bool

    var snr: Int {
        guard rssi < 0, noise < 0 else { return 0 }
        return max(0, rssi - noise)
    }
}

struct WiFiChannelSummary: Identifiable, Equatable {
    var id: String { "\(band.rawValue)-ch\(channelNumber)" }
    let band: WiFiBand
    let channelNumber: Int
    let networkCount: Int
    let strongestRSSI: Int

    var isCongested: Bool {
        band == .ghz24 ? networkCount >= 4 : networkCount >= 5
    }
}

struct WiFiDNSBenchmarkResult: Identifiable, Equatable {
    var id: String { preset.rawValue }
    let preset: WiFiDNSPreset
    let latencyMs: Double?
}

struct WiFiOptimizerConfig: Codable, Equatable {
    var enabled: Bool = false
    var autoRoamWeakSignal: Bool = true
    var roamThresholdRSSI: Int = -75
    var minImprovementDB: Int = 10
    var preferHigherBand: Bool = true
    var autoCaptivePortalHelper: Bool = true
    var autoHealStalledLink: Bool = false
    var pollIntervalSeconds: Int = 30

    func sanitized() -> WiFiOptimizerConfig {
        var copy = self
        copy.roamThresholdRSSI = min(max(copy.roamThresholdRSSI, -85), -62)
        copy.minImprovementDB = min(max(copy.minImprovementDB, 6), 20)
        copy.pollIntervalSeconds = min(max(copy.pollIntervalSeconds, 15), 120)
        return copy
    }

    func encode() -> Data? {
        try? JSONEncoder().encode(self)
    }

    static func decode(_ data: Data?) -> WiFiOptimizerConfig {
        guard let data, !data.isEmpty,
              let decoded = try? JSONDecoder().decode(WiFiOptimizerConfig.self, from: data) else {
            return WiFiOptimizerConfig()
        }
        return decoded.sanitized()
    }
}

enum WiFiOptimizerSupport {
    static let captiveCheckURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    /// Validates a BSD network interface identifier such as `en0` or `en2`.
    static func isValidInterfaceName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 16 else { return false }
        return trimmed.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0)
        }
    }

    /// Validates a macOS network service name (e.g. "Wi-Fi", "Wi-Fi 2") before passing to `networksetup`.
    static func isValidServiceName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value < 0x7F
                && scalar != "\"" && scalar != "'" && scalar != "`"
                && scalar != "$" && scalar != ";" && scalar != "&"
                && scalar != "|" && scalar != "\\" && scalar != "\n"
        }
    }

    /// Validates a strict IPv4 address string (e.g. `192.168.0.1`).
    static func isValidIPv4(_ raw: String) -> Bool {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard !part.isEmpty, part.count <= 3,
                  let val = Int(part), (0...255).contains(val),
                  part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber) else {
                return false
            }
        }
        return true
    }

    /// Computes a 0...100 Wi-Fi quality score combining RSSI, SNR, link rate, and gateway latency.
    static func computeQualityScore(
        isAssociated: Bool,
        rssi: Int,
        noise: Int,
        txRateMbps: Double,
        gatewayPingMs: Double?
    ) -> Int {
        guard isAssociated, rssi < 0 else { return 0 }
        // RSSI contribution (50%): -50 dBm -> 50 pts, -85 dBm -> 0 pts
        let rssiClamped = Double(min(max(rssi, -85), -50))
        let rssiScore = ((rssiClamped + 85.0) / 35.0) * 50.0

        // SNR contribution (25%): 35 dB -> 25 pts, 10 dB -> 0 pts
        let snrVal = (noise < 0) ? max(0, rssi - noise) : 20
        let snrClamped = Double(min(max(snrVal, 10), 35))
        let snrScore = ((snrClamped - 10.0) / 25.0) * 25.0

        // Link rate contribution (15%): 300+ Mbps -> 15 pts
        let txScore = min(15.0, max(0.0, txRateMbps / 300.0 * 15.0))

        // Gateway latency contribution (10%): <= 5 ms -> 10 pts, >= 100 ms -> 0 pts
        let pingScore: Double
        if let ping = gatewayPingMs, ping.isFinite, ping >= 0 {
            let clamped = min(max(ping, 5.0), 100.0)
            pingScore = ((100.0 - clamped) / 95.0) * 10.0
        } else {
            pingScore = 6.0
        }

        return min(100, max(1, Int((rssiScore + snrScore + txScore + pingScore).rounded())))
    }

    /// Selects a demonstrably stronger roaming candidate when the current link falls below `roamThresholdRSSI`.
    /// Uses anti-flap hysteresis (`minImprovementDB`), prioritizes same-SSID roaming (mesh/enterprise APs),
    /// and optionally considers stronger known preferred SSIDs.
    static func selectBestRoamTarget(
        current: WiFiLinkSnapshot,
        candidates: [WiFiScannedNetwork],
        config: WiFiOptimizerConfig
    ) -> WiFiScannedNetwork? {
        let cfg = config.sanitized()
        guard current.powerOn, current.isAssociated, current.rssi < 0 else { return nil }
        guard current.rssi <= cfg.roamThresholdRSSI else { return nil }

        let currentSSID = current.ssid?.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentBSSID = current.bssid?.lowercased()

        let eligible = candidates.filter { cand in
            guard cand.rssi < 0, !cand.isCurrent else { return false }
            if let curB = currentBSSID, let candB = cand.bssid?.lowercased(), curB == candB {
                return false
            }
            let sameSSID = (currentSSID != nil && !currentSSID!.isEmpty && cand.ssid == currentSSID)
            guard sameSSID || cand.isKnown else { return false }
            // Band-aware effective gain: if preferHigherBand is enabled, give 5/6 GHz a +4 dB preference over 2.4 GHz.
            let bandBonus = cfg.preferHigherBand ? (cand.band.preferenceRank - current.band.preferenceRank) * 4 : 0
            let effectiveGain = (cand.rssi - current.rssi) + bandBonus
            return effectiveGain >= cfg.minImprovementDB && cand.rssi > -76
        }

        return eligible.max { a, b in
            let aSame = (currentSSID != nil && a.ssid == currentSSID) ? 1 : 0
            let bSame = (currentSSID != nil && b.ssid == currentSSID) ? 1 : 0
            let aScore = a.rssi + (cfg.preferHigherBand ? a.band.preferenceRank * 4 : 0) + aSame * 3
            let bScore = b.rssi + (cfg.preferHigherBand ? b.band.preferenceRank * 4 : 0) + bSame * 3
            return aScore < bScore
        }
    }

    static func analyzeChannelCongestion(networks: [WiFiScannedNetwork]) -> [WiFiChannelSummary] {
        var grouped: [String: (band: WiFiBand, channel: Int, count: Int, strongest: Int)] = [:]
        for net in networks where net.channelNumber > 0 {
            let key = "\(net.band.rawValue)-\(net.channelNumber)"
            if var cur = grouped[key] {
                cur.count += 1
                if net.rssi < 0 && (cur.strongest == 0 || net.rssi > cur.strongest) {
                    cur.strongest = net.rssi
                }
                grouped[key] = cur
            } else {
                grouped[key] = (net.band, net.channelNumber, 1, net.rssi)
            }
        }
        return grouped.values
            .map { WiFiChannelSummary(band: $0.band, channelNumber: $0.channel, networkCount: $0.count, strongestRSSI: $0.strongest) }
            .sorted { a, b in
                if a.band.preferenceRank != b.band.preferenceRank {
                    return a.band.preferenceRank > b.band.preferenceRank
                }
                if a.networkCount != b.networkCount {
                    return a.networkCount > b.networkCount
                }
                return a.channelNumber < b.channelNumber
            }
    }

    /// Parses `networksetup -listnetworkserviceorder` to map a BSD interface (e.g. `en2`) to its actual
    /// macOS network service name (honoring user-renamed services like "Hospital Wi-Fi").
    static func parseNetworkServiceName(fromServiceOrderOutput output: String, interfaceName: String) -> String? {
        var pendingService: String?
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("("), !line.hasPrefix("(Hardware Port:") {
                if let closeIdx = line.firstIndex(of: ")") {
                    let afterParen = String(line[line.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
                    if !afterParen.isEmpty {
                        pendingService = afterParen
                    }
                }
            } else if line.contains("Device:"), let devRange = line.range(of: "Device:") {
                let tail = String(line[devRange.upperBound...])
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ")")))
                if tail == interfaceName, let svc = pendingService, isValidServiceName(svc) {
                    return svc
                }
                pendingService = nil
            }
        }
        return nil
    }

    /// Parses `networksetup -listallhardwareports` as secondary lookup when service order is unavailable.
    static func parseWiFiServiceName(fromHardwarePortsOutput output: String, interfaceName: String) -> String? {
        var currentPort: String?
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                currentPort = String(line.dropFirst("Hardware Port:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Device:") {
                let dev = String(line.dropFirst("Device:".count)).trimmingCharacters(in: .whitespaces)
                if dev == interfaceName, let port = currentPort, isValidServiceName(port) {
                    return port
                }
            }
        }
        return nil
    }

    /// Parses `networksetup -getdnsservers <service>` output into active DNS IP strings (`nil` on error).
    static func parseDNSServers(fromNetworksetupOutput output: String, exitStatus: Int32 = 0) -> [String]? {
        guard exitStatus == 0 else { return nil }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().contains("there aren't any dns") {
            return []
        }
        let parsed = trimmed
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && (isValidIPv4($0) || $0.contains(":")) }
        return parsed.isEmpty ? nil : parsed
    }

    /// Returns true ONLY when the link is genuinely dead on an explicit manual recovery:
    /// associated on Wi-Fi, macOS NWPath is NOT satisfied, internet probe is offline,
    /// AND a known IPv4 gateway failed to respond to ping.
    /// Background auto-heal NEVER cycles Wi-Fi power so VPN/Tailscale/LAN links are never dropped.
    static func shouldSoftCycleRadio(
        snapshot: WiFiLinkSnapshot,
        wifiPathSatisfied: Bool,
        triggeredAutomatically: Bool
    ) -> Bool {
        guard !triggeredAutomatically else { return false }
        return snapshot.powerOn
            && snapshot.isAssociated
            && !wifiPathSatisfied
            && snapshot.captiveState == .offline
            && snapshot.gatewayAddress != nil
            && snapshot.gatewayPingMs == nil
    }

    /// Parses `route -n get default` output to extract the default IPv4 gateway address.
    static func parseDefaultGateway(fromRouteOutput output: String) -> String? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("gateway:") {
                let gw = String(line.dropFirst("gateway:".count)).trimmingCharacters(in: .whitespaces)
                if isValidIPv4(gw) { return gw }
            }
        }
        return nil
    }

    /// Parses `ping -c 1` output for round-trip latency in milliseconds.
    static func parsePingLatencyMs(fromPingOutput output: String) -> Double? {
        guard let range = output.range(of: "time=") else { return nil }
        let tail = output[range.upperBound...]
        let numStr = tail.prefix { $0.isNumber || $0 == "." }
        guard let val = Double(numStr), val.isFinite, val >= 0, val < 30_000 else { return nil }
        return val
    }

    /// Evaluates Apple's `http://captive.apple.com/hotspot-detect.html` response to detect hotel/cafe/hospital captive portals.
    static func parseCaptivePortalResponse(statusCode: Int, body: String) -> WiFiCaptivePortalState {
        if (300...399).contains(statusCode) {
            return .captivePortal
        }
        if statusCode == 200 {
            if body.contains("<TITLE>Success</TITLE>") && body.contains("<BODY>Success</BODY>") {
                return .online
            }
            return .captivePortal
        }
        return .offline
    }

    /// Builds concise, actionable environment-aware recommendations from the current link snapshot.
    static func buildDiagnosticTips(
        snapshot: WiFiLinkSnapshot,
        congestion: [WiFiChannelSummary],
        korean: Bool
    ) -> [String] {
        var tips: [String] = []
        if !snapshot.powerOn {
            tips.append(korean ? "Wi-Fi 전원이 꺼져 있습니다. 상단에서 Wi-Fi를 켜 주세요." : "Wi-Fi radio is off. Turn Wi-Fi on to begin.")
            return tips
        }
        if !snapshot.isAssociated {
            tips.append(korean ? "현재 연결된 Wi-Fi가 없습니다. 아래 주변 네트워크 스캔으로 신호가 가장 강한 AP를 확인하세요." : "Not associated with a Wi-Fi network. Scan nearby APs to find the strongest signal.")
            return tips
        }
        if snapshot.captiveState == .captivePortal {
            tips.append(korean
                ? "공용 Wi-Fi 로그인 페이지(캡티브 포털)가 감지되었습니다. 로그인 창을 열고, 접속이 막히면 DNS를 ‘자동(DHCP)’으로 전환하세요."
                : "Captive portal detected. Open the login page and switch DNS to Automatic (DHCP) if the portal does not load.")
        } else if snapshot.captiveState == .offline {
            tips.append(korean
                ? "공유기에는 붙어 있지만 인터넷 응답이 없습니다. ‘연결 복구 · 최적화’를 눌러 DNS 캐시 초기화 및 Wi-Fi 재연결을 시도하세요."
                : "Connected to AP but no internet response. Run Optimize & Heal to flush DNS cache and refresh the link.")
        }
        if snapshot.rssi <= -75 {
            tips.append(korean
                ? "신호 세기가 약합니다(\(snapshot.rssi) dBm). 약신호 자동 로밍을 켜면 더 가까운 AP나 5GHz 공유기로 자동 전환합니다."
                : "Weak signal (\(snapshot.rssi) dBm). Enable Weak-Signal Auto-Roaming to switch to a closer AP automatically.")
        }
        if snapshot.band == .ghz24 {
            let crowded24 = congestion.filter { $0.band == .ghz24 && $0.isCongested }.count
            if crowded24 > 0 {
                tips.append(korean
                    ? "현재 혼잡한 2.4 GHz 대역에 연결되어 있습니다. 가능하면 5 GHz 또는 6 GHz 대역으로 전환하면 속도와 지연이 크게 개선됩니다."
                    : "Currently on a congested 2.4 GHz channel. Switching to 5 GHz or 6 GHz improves throughput and latency.")
            }
        }
        if let ping = snapshot.gatewayPingMs, ping >= 35.0 {
            tips.append(korean
                ? "공유기 응답 지연이 높습니다(\(Int(ping.rounded())) ms). 채널 간섭이나 무선 혼잡 가능성이 높습니다."
                : "Elevated router latency (\(Int(ping.rounded())) ms), suggesting wireless channel congestion or interference.")
        }
        if tips.isEmpty {
            tips.append(korean
                ? "현재 Wi-Fi 연결 상태가 매우 안정적입니다(신호 \(snapshot.rssi) dBm, SNR \(snapshot.snr) dB, \(snapshot.band.rawValue) 채널 \(snapshot.channelNumber))."
                : "Wi-Fi link looks healthy (\(snapshot.rssi) dBm, SNR \(snapshot.snr) dB, \(snapshot.band.rawValue) ch \(snapshot.channelNumber)).")
        }
        return tips
    }
}
