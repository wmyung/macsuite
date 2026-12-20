// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum WiFiOptimizerTests {
    static func run(_ suite: TestSuite) {
        // 1. Config encode/decode & sanitization
        var cfg = WiFiOptimizerConfig()
        cfg.enabled = true
        cfg.roamThresholdRSSI = -120
        cfg.minImprovementDB = 2
        cfg.pollIntervalSeconds = 2
        let sanitized = cfg.sanitized()
        suite.expect(sanitized.roamThresholdRSSI == -85
                     && sanitized.minImprovementDB == 6
                     && sanitized.pollIntervalSeconds == 15,
                     "WiFiOptimizerConfig clamps roaming thresholds and polling intervals safely")
        let roundTrip = WiFiOptimizerConfig.decode(sanitized.encode())
        suite.expect(roundTrip == sanitized,
                     "WiFiOptimizerConfig round-trips cleanly through JSON")

        // 2. Strict service / interface / IPv4 validation
        suite.expect(WiFiOptimizerSupport.isValidInterfaceName("en0")
                     && WiFiOptimizerSupport.isValidInterfaceName("en2")
                     && !WiFiOptimizerSupport.isValidInterfaceName("en0; rm -rf /")
                     && !WiFiOptimizerSupport.isValidInterfaceName(""),
                     "isValidInterfaceName rejects shell metacharacters and empty strings")
        suite.expect(WiFiOptimizerSupport.isValidServiceName("Wi-Fi")
                     && WiFiOptimizerSupport.isValidServiceName("Wi-Fi 2")
                     && !WiFiOptimizerSupport.isValidServiceName("Wi-Fi; touch /tmp/x")
                     && !WiFiOptimizerSupport.isValidServiceName("Wi-Fi' && id"),
                     "isValidServiceName rejects shell injection payloads")
        suite.expect(WiFiOptimizerSupport.isValidIPv4("192.168.0.1")
                     && WiFiOptimizerSupport.isValidIPv4("1.1.1.1")
                     && !WiFiOptimizerSupport.isValidIPv4("999.1.1.1")
                     && !WiFiOptimizerSupport.isValidIPv4("1.1.1.1; id"),
                     "isValidIPv4 validates strict dotted-quad IPv4 literals")

        // 3. Hardware port, DNS, route, ping & captive portal parsers
        let hwOut = """
        Hardware Port: Ethernet 2
        Device: en0
        Ethernet Address: 00:11:22:33:44:55

        Hardware Port: Wi-Fi
        Device: en2
        Ethernet Address: 30:82:16:e7:9b:57
        """
        let orderOut = """
        An asterisk (*) denotes that a network service is disabled.
        (1) Hospital Wi-Fi
        (Hardware Port: Wi-Fi, Device: en2)
        (2) Tailscale
        (Hardware Port: Tailscale, Device: utun4)
        """
        suite.expect(WiFiOptimizerSupport.parseNetworkServiceName(fromServiceOrderOutput: orderOut, interfaceName: "en2") == "Hospital Wi-Fi"
                     && WiFiOptimizerSupport.parseWiFiServiceName(fromHardwarePortsOutput: hwOut, interfaceName: "en2") == "Wi-Fi",
                     "parseNetworkServiceName resolves user-renamed Wi-Fi service names accurately")

        suite.expect(WiFiOptimizerSupport.parseDNSServers(fromNetworksetupOutput: "There aren't any DNS Servers set on Wi-Fi.", exitStatus: 0) == []
                     && WiFiOptimizerSupport.parseDNSServers(fromNetworksetupOutput: "1.1.1.1\n1.0.0.1\n", exitStatus: 0) == ["1.1.1.1", "1.0.0.1"]
                     && WiFiOptimizerSupport.parseDNSServers(fromNetworksetupOutput: "", exitStatus: 1) == nil
                     && WiFiDNSPreset.matching(servers: ["1.1.1.1", "1.0.0.1"]) == .cloudflare
                     && WiFiDNSPreset.matching(servers: []) == .automatic,
                     "parseDNSServers distinguishes DHCP ([]), explicit servers, and lookup failures (nil)")

        let routeOut = "   route to: default\n    gateway: 192.168.1.1\n  interface: en2\n"
        suite.expect(WiFiOptimizerSupport.parseDefaultGateway(fromRouteOutput: routeOut) == "192.168.1.1",
                     "parseDefaultGateway extracts valid default IPv4 gateway")

        let pingOut = "64 bytes from 1.1.1.1: icmp_seq=0 ttl=57 time=12.483 ms"
        suite.expect(abs((WiFiOptimizerSupport.parsePingLatencyMs(fromPingOutput: pingOut) ?? 0) - 12.483) < 0.01,
                     "parsePingLatencyMs parses BSD ping latency accurately")

        let appleOK = "<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
        let hotelPortal = "<html><head><title>Hotel Wi-Fi Login</title></head><body>Sign in</body></html>"
        suite.expect(WiFiOptimizerSupport.parseCaptivePortalResponse(statusCode: 200, body: appleOK) == .online
                     && WiFiOptimizerSupport.parseCaptivePortalResponse(statusCode: 302, body: "") == .captivePortal
                     && WiFiOptimizerSupport.parseCaptivePortalResponse(statusCode: 200, body: hotelPortal) == .captivePortal
                     && WiFiOptimizerSupport.parseCaptivePortalResponse(statusCode: 503, body: "") == .offline,
                     "parseCaptivePortalResponse accurately distinguishes online, captive portal redirect/intercept, and offline")

        // 4. Signal quality score & anti-flap roaming selection
        let strongScore = WiFiOptimizerSupport.computeQualityScore(isAssociated: true, rssi: -52, noise: -92, txRateMbps: 600, gatewayPingMs: 4.0)
        let weakScore = WiFiOptimizerSupport.computeQualityScore(isAssociated: true, rssi: -82, noise: -90, txRateMbps: 24, gatewayPingMs: 85.0)
        suite.expect(strongScore >= 90 && weakScore < 35,
                     "computeQualityScore differentiates strong clean links from weak noisy links")

        let weakCurrent = WiFiLinkSnapshot(
            interfaceName: "en2", serviceName: "Wi-Fi", powerOn: true, isAssociated: true,
            ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:01", rssi: -79, noise: -92,
            transmitRateMbps: 48, channelNumber: 6, channelWidthMHz: 20, band: .ghz24,
            gatewayAddress: "192.168.1.1", gatewayPingMs: 28, dnsServers: [],
            captiveState: .online, sampledAt: Date()
        )
        let candidates: [WiFiScannedNetwork] = [
            WiFiScannedNetwork(id: "cur", ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:01", rssi: -79, noise: -92, channelNumber: 6, band: .ghz24, isKnown: true, isCurrent: true),
            WiFiScannedNetwork(id: "unknown-strong", ssid: "NeighborWiFi", bssid: "11:22:33:44:55:66", rssi: -45, noise: -92, channelNumber: 36, band: .ghz5, isKnown: false, isCurrent: false),
            WiFiScannedNetwork(id: "slight", ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:02", rssi: -76, noise: -92, channelNumber: 11, band: .ghz24, isKnown: true, isCurrent: false),
            WiFiScannedNetwork(id: "mesh5g", ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:03", rssi: -60, noise: -94, channelNumber: 52, band: .ghz5, isKnown: true, isCurrent: false),
        ]
        var roamCfg = WiFiOptimizerConfig()
        roamCfg.roamThresholdRSSI = -75
        roamCfg.minImprovementDB = 10
        let chosen = WiFiOptimizerSupport.selectBestRoamTarget(current: weakCurrent, candidates: candidates, config: roamCfg)
        suite.expect(chosen?.id == "mesh5g",
                     "selectBestRoamTarget ignores unknown networks and small fluctuations, choosing the stronger 5 GHz same-SSID AP")

        // No roaming when current signal is already healthy
        let healthyCurrent = WiFiLinkSnapshot(
            interfaceName: "en2", serviceName: "Wi-Fi", powerOn: true, isAssociated: true,
            ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:01", rssi: -58, noise: -92,
            transmitRateMbps: 520, channelNumber: 52, channelWidthMHz: 80, band: .ghz5,
            gatewayAddress: "192.168.1.1", gatewayPingMs: 5, dnsServers: [],
            captiveState: .online, sampledAt: Date()
        )
        suite.expect(WiFiOptimizerSupport.selectBestRoamTarget(current: healthyCurrent, candidates: candidates, config: roamCfg) == nil,
                     "selectBestRoamTarget does not roam when current signal is stronger than threshold")

        // Soft radio cycle safety: NEVER disconnect Wi-Fi when local gateway still responds (e.g. blocked captive probe on Tailscale/LAN)
        let blockedCaptiveWithLiveGW = WiFiLinkSnapshot(
            interfaceName: "en2", serviceName: "Wi-Fi", powerOn: true, isAssociated: true,
            ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:01", rssi: -58, noise: -92,
            transmitRateMbps: 520, channelNumber: 52, channelWidthMHz: 80, band: .ghz5,
            gatewayAddress: "192.168.1.1", gatewayPingMs: 4.5, dnsServers: [],
            captiveState: .offline, sampledAt: Date()
        )
        let deadGatewayLink = WiFiLinkSnapshot(
            interfaceName: "en2", serviceName: "Wi-Fi", powerOn: true, isAssociated: true,
            ssid: "OfficeMesh", bssid: "aa:bb:cc:dd:ee:01", rssi: -58, noise: -92,
            transmitRateMbps: 520, channelNumber: 52, channelWidthMHz: 80, band: .ghz5,
            gatewayAddress: "192.168.1.1", gatewayPingMs: nil, dnsServers: [],
            captiveState: .offline, sampledAt: Date()
        )
        suite.expect(!WiFiOptimizerSupport.shouldSoftCycleRadio(snapshot: blockedCaptiveWithLiveGW, wifiPathSatisfied: false, triggeredAutomatically: false)
                     && !WiFiOptimizerSupport.shouldSoftCycleRadio(snapshot: deadGatewayLink, wifiPathSatisfied: true, triggeredAutomatically: false)
                     && !WiFiOptimizerSupport.shouldSoftCycleRadio(snapshot: deadGatewayLink, wifiPathSatisfied: false, triggeredAutomatically: true)
                     && WiFiOptimizerSupport.shouldSoftCycleRadio(snapshot: deadGatewayLink, wifiPathSatisfied: false, triggeredAutomatically: false),
                     "shouldSoftCycleRadio forbids automatic radio cycling and requires manual trigger + unsatisfied path + dead gateway")

        // 5. Channel congestion & localization invariants
        let summaries = WiFiOptimizerSupport.analyzeChannelCongestion(networks: candidates)
        suite.expect(summaries.count == 4, "analyzeChannelCongestion summarizes unique band/channel buckets")

        for lang in AppLanguage.allCases {
            let s = FeatureStrings.wifiOptimizer(lang)
            let fields = [
                s.pageTitle, s.subtitle, s.hubDescription, s.statusSection, s.guardSection,
                s.dnsSection, s.scannerSection, s.enableGuardToggle, s.autoRoamToggle,
                s.optimizeNowButton, s.privacyNote, s.commandOptimizeWiFi,
            ]
            for text in fields {
                suite.expect(!text.isEmpty && !text.contains("\u{2014}") && !text.contains("'"),
                             "WiFiOptimizerStrings(\(lang.rawValue)) field is clean: \(text)")
            }
        }

        suite.expect(AppFeature.wifiOptimizer.group == .tools
                     && AppFeature.wifiOptimizer.permissions.isEmpty
                     && !AppFeature.wifiOptimizer.monitorsPermissionChanges
                     && AppFeature.wifiOptimizer.energyProfile == .idle,
                     "AppFeature.wifiOptimizer is registered under tools with idle profile and zero mandatory permissions")
    }
}
