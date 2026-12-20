// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreWLAN
import Darwin
import Foundation
import Network

final class WiFiOptimizerService: ObservableObject {
    static let shared = WiFiOptimizerService()

    @Published private(set) var config: WiFiOptimizerConfig
    @Published private(set) var snapshot: WiFiLinkSnapshot = .empty
    @Published private(set) var scannedNetworks: [WiFiScannedNetwork] = []
    @Published private(set) var channelSummaries: [WiFiChannelSummary] = []
    @Published private(set) var dnsBenchmarks: [WiFiDNSBenchmarkResult] = []
    @Published private(set) var diagnosticTips: [String] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isScanning = false
    @Published private(set) var isOptimizing = false
    @Published private(set) var isBenchmarkingDNS = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.wifi-optimizer", qos: .utility)
    private var pollTimer: Timer?
    private var pathMonitor: NWPathMonitor?
    private var consecutiveWeakChecks = 0
    private var consecutiveOfflineChecks = 0
    private var lastAutoRoamAt: Date?
    private var lastAutoHealAt: Date?
    private var lastCaptiveNoticeBSSID: String?
    private var cachedCWNetworks: [String: CWNetwork] = [:]
    private let cwLock = NSLock()
    private let guardLock = NSLock()
    private var guardGeneration: UInt64 = 0
    private var isGuardActiveFlag = false
    private var lastWiFiPathSatisfied = true

    private func currentGuardGeneration() -> UInt64 {
        guardLock.lock()
        defer { guardLock.unlock() }
        return guardGeneration
    }

    private func isGuardGenerationValid(_ gen: UInt64) -> Bool {
        guardLock.lock()
        defer { guardLock.unlock() }
        return isGuardActiveFlag && guardGeneration == gen
    }

    private init() {
        var loaded = WiFiOptimizerConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.wifiOptimizerConfig))
        loaded.enabled = AppFeature.wifiOptimizer.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.wifiOptimizerEnabled)
        self.config = loaded
    }

    var isAvailable: Bool {
        AppFeature.wifiOptimizer.isAvailable
    }

    func syncWithPreferences() {
        let shouldEnable = isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.wifiOptimizerEnabled)
        var loaded = WiFiOptimizerConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.wifiOptimizerConfig))
        loaded.enabled = shouldEnable
        config = loaded
        if shouldEnable {
            startGuardMonitoring()
        } else {
            stopGuardMonitoring()
        }
    }

    func updateConfig(_ mutate: (inout WiFiOptimizerConfig) -> Void) {
        var next = config
        mutate(&next)
        next = next.sanitized()
        if !isAvailable { next.enabled = false }
        config = next
        UserDefaults.standard.set(next.enabled, forKey: DefaultsKey.wifiOptimizerEnabled)
        if let encoded = next.encode() {
            UserDefaults.standard.set(encoded, forKey: DefaultsKey.wifiOptimizerConfig)
        }
        if next.enabled {
            startGuardMonitoring()
        } else {
            stopGuardMonitoring()
        }
    }

    func stopAll() {
        stopGuardMonitoring()
    }

    private func startGuardMonitoring() {
        stopGuardMonitoring()
        guardLock.lock()
        guardGeneration &+= 1
        isGuardActiveFlag = true
        guardLock.unlock()
        let interval = TimeInterval(config.sanitized().pollIntervalSeconds)
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.runScheduledGuardTick()
        }
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let satisfied = (path.status == .satisfied)
            self.guardLock.lock()
            self.lastWiFiPathSatisfied = satisfied
            self.guardLock.unlock()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard self.config.enabled else { return }
                self.refreshSnapshot(checkCaptive: true, runGuardActions: false)
            }
        }
        monitor.start(queue: workQueue)
        pathMonitor = monitor
        refreshSnapshot(checkCaptive: true, runGuardActions: false)
    }

    private func stopGuardMonitoring() {
        guardLock.lock()
        guardGeneration &+= 1
        isGuardActiveFlag = false
        lastWiFiPathSatisfied = true
        guardLock.unlock()
        pollTimer?.invalidate()
        pollTimer = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        consecutiveWeakChecks = 0
        consecutiveOfflineChecks = 0
    }

    // MARK: - Live Snapshot & Diagnostics

    func refreshSnapshot(checkCaptive: Bool = true, runGuardActions: Bool = false) {
        if isRefreshing { return }
        isRefreshing = true
        let cfg = config.sanitized()
        let isKo = (L10n.shared.language == .ko)

        workQueue.async { [weak self] in
            guard let self else { return }
            let snap = Self.sampleCurrentLink(checkCaptive: checkCaptive)
            DispatchQueue.main.async {
                self.snapshot = snap
                self.diagnosticTips = WiFiOptimizerSupport.buildDiagnosticTips(
                    snapshot: snap,
                    congestion: self.channelSummaries,
                    korean: isKo
                )
                self.isRefreshing = false
                if runGuardActions && self.config.enabled {
                    self.evaluateGuardPolicy(for: snap, config: cfg, korean: isKo)
                }
            }
        }
    }

    private func runScheduledGuardTick() {
        guard config.enabled, isAvailable else { return }
        refreshSnapshot(checkCaptive: true, runGuardActions: true)
    }

    private func evaluateGuardPolicy(for snap: WiFiLinkSnapshot, config cfg: WiFiOptimizerConfig, korean isKo: Bool) {
        guard snap.powerOn else { return }

        // 1. Captive Portal Helper
        if cfg.autoCaptivePortalHelper && snap.captiveState == .captivePortal {
            let key = snap.bssid ?? snap.ssid ?? "portal"
            if lastCaptiveNoticeBSSID != key {
                lastCaptiveNoticeBSSID = key
                statusMessage = isKo
                    ? "공용 Wi-Fi 로그인 페이지(캡티브 포털)가 감지되었습니다. ‘로그인 페이지 열기’를 눌러 인증하세요."
                    : "Captive portal detected. Click Open Login Portal to sign in."
            }
            return
        } else if snap.captiveState == .online {
            lastCaptiveNoticeBSSID = nil
        }

        // 2. Weak-Signal Anti-Flap Auto-Roaming (requires 2 consecutive weak checks + 3 min cooldown)
        if cfg.autoRoamWeakSignal && snap.isAssociated && snap.rssi < 0 && snap.rssi <= cfg.roamThresholdRSSI {
            consecutiveWeakChecks += 1
            let cooldownOK = lastAutoRoamAt.map { Date().timeIntervalSince($0) >= 180 } ?? true
            if consecutiveWeakChecks >= 2 && cooldownOK && !isScanning && !isOptimizing {
                consecutiveWeakChecks = 0
                lastAutoRoamAt = Date()
                attemptAutoRoam(current: snap, config: cfg, korean: isKo)
                return
            }
        } else {
            consecutiveWeakChecks = 0
        }

        // 3. Opt-in Stalled Link Auto-Heal (non-disruptive DNS cache flush + roam check only; NEVER kills Wi-Fi radio!)
        if cfg.autoHealStalledLink && snap.isAssociated && snap.captiveState == .offline && snap.gatewayPingMs == nil {
            consecutiveOfflineChecks += 1
            let cooldownOK = lastAutoHealAt.map { Date().timeIntervalSince($0) >= 600 } ?? true
            if consecutiveOfflineChecks >= 3 && cooldownOK && !isOptimizing {
                consecutiveOfflineChecks = 0
                lastAutoHealAt = Date()
                runOptimizeAndHeal(triggeredAutomatically: true)
            }
        } else {
            consecutiveOfflineChecks = 0
        }
    }

    private func attemptAutoRoam(current: WiFiLinkSnapshot, config cfg: WiFiOptimizerConfig, korean isKo: Bool) {
        let gen = currentGuardGeneration()
        workQueue.async { [weak self] in
            guard let self, self.isGuardGenerationValid(gen) else { return }
            let scanResult = Self.performScan(currentSnapshot: current)
            guard self.isGuardGenerationValid(gen) else { return }
            self.cwLock.lock()
            self.cachedCWNetworks = scanResult.byID
            self.cwLock.unlock()

            let target = WiFiOptimizerSupport.selectBestRoamTarget(
                current: current,
                candidates: scanResult.networks,
                config: cfg
            )
            var roamedLabel: String?
            if let target, let cwNet = scanResult.byID[target.id],
               self.isGuardGenerationValid(gen),
               let iface = CWWiFiClient.shared().interface() {
                do {
                    try iface.associate(to: cwNet, password: nil)
                    roamedLabel = target.ssid
                } catch {
                    roamedLabel = nil
                }
            }
            let updatedSnap = roamedLabel != nil ? Self.sampleCurrentLink(checkCaptive: true) : current
            DispatchQueue.main.async {
                self.scannedNetworks = scanResult.networks
                self.channelSummaries = WiFiOptimizerSupport.analyzeChannelCongestion(networks: scanResult.networks)
                self.snapshot = updatedSnap
                self.diagnosticTips = WiFiOptimizerSupport.buildDiagnosticTips(
                    snapshot: updatedSnap,
                    congestion: self.channelSummaries,
                    korean: isKo
                )
                if let name = roamedLabel {
                    self.statusMessage = isKo
                        ? "신호가 더 강한 AP(\(name), \(updatedSnap.rssi) dBm)로 자동 로밍했습니다."
                        : "Auto-roamed to stronger AP (\(name), \(updatedSnap.rssi) dBm)."
                }
            }
        }
    }

    // MARK: - Manual Actions: Scan, Switch AP, Optimize & Heal, DNS Presets & Benchmark

    func scanNearbyNetworks() {
        guard !isScanning else { return }
        isScanning = true
        lastError = nil
        let isKo = (L10n.shared.language == .ko)
        statusMessage = isKo ? "주변 Wi-Fi 채널과 신호를 스캔하고 있습니다…" : "Scanning nearby Wi-Fi channels…"

        workQueue.async { [weak self] in
            guard let self else { return }
            let snap = Self.sampleCurrentLink(checkCaptive: false)
            let scanResult = Self.performScan(currentSnapshot: snap)
            self.cwLock.lock()
            self.cachedCWNetworks = scanResult.byID
            self.cwLock.unlock()
            let summaries = WiFiOptimizerSupport.analyzeChannelCongestion(networks: scanResult.networks)
            DispatchQueue.main.async {
                self.snapshot = snap
                self.scannedNetworks = scanResult.networks
                self.channelSummaries = summaries
                self.diagnosticTips = WiFiOptimizerSupport.buildDiagnosticTips(
                    snapshot: snap,
                    congestion: summaries,
                    korean: isKo
                )
                self.isScanning = false
                self.statusMessage = isKo
                    ? "주변 AP \(scanResult.networks.count)개를 스캔했습니다."
                    : "Scanned \(scanResult.networks.count) nearby access points."
            }
        }
    }

    func switchToScannedNetwork(_ target: WiFiScannedNetwork) {
        let isKo = (L10n.shared.language == .ko)
        cwLock.lock()
        let cwNet = cachedCWNetworks[target.id]
        cwLock.unlock()
        guard let cwNet else {
            lastError = isKo ? "네트워크 정보를 다시 스캔한 뒤 시도해 주세요." : "Please re-scan nearby networks first."
            return
        }
        lastError = nil
        statusMessage = isKo ? "‘\(target.ssid)’ AP로 전환 중…" : "Switching to \(target.ssid)…"

        workQueue.async { [weak self] in
            guard let self else { return }
            guard let iface = CWWiFiClient.shared().interface() else {
                DispatchQueue.main.async {
                    self.lastError = isKo ? "Wi-Fi 인터페이스를 찾을 수 없습니다." : "Wi-Fi interface unavailable."
                }
                return
            }
            do {
                try iface.associate(to: cwNet, password: nil)
                Thread.sleep(forTimeInterval: 1.0)
                let snap = Self.sampleCurrentLink(checkCaptive: true)
                DispatchQueue.main.async {
                    self.snapshot = snap
                    self.diagnosticTips = WiFiOptimizerSupport.buildDiagnosticTips(
                        snapshot: snap,
                        congestion: self.channelSummaries,
                        korean: isKo
                    )
                    self.statusMessage = isKo
                        ? "‘\(target.ssid)’ AP(\(snap.rssi) dBm)로 전환했습니다."
                        : "Switched to \(target.ssid) (\(snap.rssi) dBm)."
                }
            } catch {
                DispatchQueue.main.async {
                    self.lastError = isKo
                        ? "‘\(target.ssid)’ 전환 실패: macOS에 저장된 Wi-Fi가 아니거나 비밀번호가 필요합니다."
                        : "Could not join \(target.ssid): network may not be saved in macOS Keychain."
                }
            }
        }
    }

    /// 1-click Connection Doctor:
    /// 1) Flushes macOS DNS cache (`dscacheutil -flushcache`),
    /// 2) Checks captive portal & restores DHCP DNS if blocked,
    /// 3) Scans and roams to a demonstrably stronger AP if current signal is weak,
    /// 4) Performs clean Wi-Fi radio soft-refresh if link is associated but offline.
    func runOptimizeAndHeal(triggeredAutomatically: Bool = false) {
        guard !isOptimizing else { return }
        isOptimizing = true
        lastError = nil
        let isKo = (L10n.shared.language == .ko)
        let cfg = config.sanitized()
        let autoGen: UInt64? = triggeredAutomatically ? currentGuardGeneration() : nil
        statusMessage = isKo ? "Wi-Fi 연결을 점검하고 최적화하고 있습니다…" : "Diagnosing and optimizing Wi-Fi…"

        workQueue.async { [weak self] in
            guard let self else { return }
            if let gen = autoGen, !self.isGuardGenerationValid(gen) {
                DispatchQueue.main.async { self.isOptimizing = false }
                return
            }
            var actions: [String] = []

            // Step 1: Flush local DNS cache (unprivileged, instant)
            _ = BoundedProcessRunner.run("/usr/bin/dscacheutil", ["-flushcache"], timeout: 5, maxOutputBytes: 16 * 1024)
            actions.append(isKo ? "DNS 캐시 초기화" : "Flushed DNS cache")

            // Step 2: Sample current state
            var snap = Self.sampleCurrentLink(checkCaptive: true)
            if let gen = autoGen, !self.isGuardGenerationValid(gen) {
                DispatchQueue.main.async { self.isOptimizing = false }
                return
            }

            // Step 3: Ensure Wi-Fi radio is on (only on explicit manual request)
            if !triggeredAutomatically, !snap.powerOn, let iface = CWWiFiClient.shared().interface() {
                try? iface.setPower(true)
                Thread.sleep(forTimeInterval: 1.5)
                actions.append(isKo ? "Wi-Fi 전원 켜기" : "Enabled Wi-Fi power")
                snap = Self.sampleCurrentLink(checkCaptive: true)
            }

            // Step 4: If weak signal, scan & try stronger AP on same SSID or known preferred SSID
            let scanResult = Self.performScan(currentSnapshot: snap)
            self.cwLock.lock()
            self.cachedCWNetworks = scanResult.byID
            self.cwLock.unlock()
            let summaries = WiFiOptimizerSupport.analyzeChannelCongestion(networks: scanResult.networks)

            if let gen = autoGen, !self.isGuardGenerationValid(gen) {
                DispatchQueue.main.async { self.isOptimizing = false }
                return
            }
            if snap.isAssociated,
               let better = WiFiOptimizerSupport.selectBestRoamTarget(current: snap, candidates: scanResult.networks, config: cfg),
               let cwNet = scanResult.byID[better.id],
               let iface = CWWiFiClient.shared().interface() {
                if (try? iface.associate(to: cwNet, password: nil)) != nil {
                    Thread.sleep(forTimeInterval: 1.2)
                    actions.append(isKo ? "더 강한 AP(\(better.ssid))로 전환" : "Roamed to stronger AP (\(better.ssid))")
                    snap = Self.sampleCurrentLink(checkCaptive: true)
                }
            }

            // Step 5: Soft-cycle Wi-Fi radio ONLY on explicit manual trigger when NWPath is unsatisfied,
            // captive probe is offline, AND the known local gateway failed ping (never on background auto-heal).
            let pathSatisfied: Bool = {
                self.guardLock.lock()
                defer { self.guardLock.unlock() }
                return self.lastWiFiPathSatisfied
            }()
            if WiFiOptimizerSupport.shouldSoftCycleRadio(
                snapshot: snap,
                wifiPathSatisfied: pathSatisfied,
                triggeredAutomatically: triggeredAutomatically
            ), let iface = CWWiFiClient.shared().interface() {
                try? iface.setPower(false)
                Thread.sleep(forTimeInterval: 0.7)
                try? iface.setPower(true)
                Thread.sleep(forTimeInterval: 2.5)
                actions.append(isKo ? "Wi-Fi 링크 재연결(DHCP 갱신)" : "Refreshed Wi-Fi radio & DHCP")
                snap = Self.sampleCurrentLink(checkCaptive: true)
            }

            let summaryLine = actions.joined(separator: " · ")
            DispatchQueue.main.async {
                self.snapshot = snap
                self.scannedNetworks = scanResult.networks
                self.channelSummaries = summaries
                self.diagnosticTips = WiFiOptimizerSupport.buildDiagnosticTips(
                    snapshot: snap,
                    congestion: summaries,
                    korean: isKo
                )
                self.isOptimizing = false
                if snap.captiveState == .captivePortal {
                    self.statusMessage = isKo
                        ? "\(summaryLine) 완료 · 공용 Wi-Fi 로그인 페이지가 필요합니다."
                        : "\(summaryLine) · Captive portal login required."
                } else {
                    let prefix = triggeredAutomatically
                        ? (isKo ? "자동 복구 완료: " : "Auto-healed: ")
                        : (isKo ? "최적화 완료: " : "Optimized: ")
                    self.statusMessage = "\(prefix)\(summaryLine) (\(snap.qualityScore)/100)"
                }
            }
        }
    }

    func flushDNSCacheOnly() {
        let isKo = (L10n.shared.language == .ko)
        workQueue.async { [weak self] in
            guard let self else { return }
            _ = BoundedProcessRunner.run("/usr/bin/dscacheutil", ["-flushcache"], timeout: 5, maxOutputBytes: 16 * 1024)
            DispatchQueue.main.async {
                self.statusMessage = isKo ? "macOS DNS 캐시를 비웠습니다." : "Flushed macOS DNS cache."
            }
        }
    }

    func openCaptivePortalLogin() {
        NSWorkspace.shared.open(WiFiOptimizerSupport.captiveCheckURL)
    }

    func applyDNSPreset(_ preset: WiFiDNSPreset) {
        let isKo = (L10n.shared.language == .ko)
        guard let serviceName = snapshot.serviceName,
              WiFiOptimizerSupport.isValidServiceName(serviceName) else {
            lastError = isKo
                ? "현재 Wi-Fi 네트워크 서비스 이름을 확인하지 못했습니다. ‘새로고침’ 후 다시 시도해 주세요."
                : "Could not resolve the active Wi-Fi network service name. Refresh and try again."
            return
        }
        lastError = nil
        statusMessage = isKo ? "DNS를 ‘\(preset.title(korean: true))’로 변경 중…" : "Switching DNS to \(preset.title(korean: false))…"

        workQueue.async { [weak self] in
            guard let self else { return }
            let serverArgs = preset.servers.isEmpty ? ["Empty"] : preset.servers
            var args = ["-setdnsservers", serviceName]
            args.append(contentsOf: serverArgs)

            // 1. Try direct unprivileged `networksetup` first (succeeds on standard admin accounts / unlocked prefs).
            let direct = BoundedProcessRunner.run("/usr/sbin/networksetup", args, timeout: 8, maxOutputBytes: 32 * 1024)
            var succeeded = (!direct.timedOut && direct.status == 0)

            // 2. If macOS requires admin elevation for networksetup, invoke AppleScript privilege prompt
            // strictly with hardcoded allowlisted server literals and validated service name.
            if !succeeded {
                let escapedService = serviceName.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                let serversJoined = serverArgs.joined(separator: " ")
                let cmd = "/usr/sbin/networksetup -setdnsservers '\(escapedService)' \(serversJoined) && /usr/bin/dscacheutil -flushcache"
                let appleScript = "do shell script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
                let elevated = BoundedProcessRunner.run("/usr/bin/osascript", ["-e", appleScript], timeout: 30, maxOutputBytes: 32 * 1024)
                succeeded = (!elevated.timedOut && elevated.status == 0)
            } else {
                _ = BoundedProcessRunner.run("/usr/bin/dscacheutil", ["-flushcache"], timeout: 5, maxOutputBytes: 16 * 1024)
            }

            let updatedSnap = Self.sampleCurrentLink(checkCaptive: true)
            DispatchQueue.main.async {
                self.snapshot = updatedSnap
                self.diagnosticTips = WiFiOptimizerSupport.buildDiagnosticTips(
                    snapshot: updatedSnap,
                    congestion: self.channelSummaries,
                    korean: isKo
                )
                if succeeded {
                    self.lastError = nil
                    self.statusMessage = isKo
                        ? "DNS를 ‘\(preset.title(korean: true))’로 적용했습니다."
                        : "Applied DNS preset: \(preset.title(korean: false))."
                } else {
                    self.lastError = isKo
                        ? "DNS 변경이 취소되었거나 권한이 거부되었습니다."
                        : "DNS change was cancelled or denied."
                }
            }
        }
    }

    func benchmarkDNSPresets() {
        guard !isBenchmarkingDNS else { return }
        isBenchmarkingDNS = true
        let isKo = (L10n.shared.language == .ko)
        statusMessage = isKo ? "주요 DNS 서버 응답 속도를 측정 중…" : "Benchmarking public DNS latency…"

        workQueue.async { [weak self] in
            guard let self else { return }
            let presets: [WiFiDNSPreset] = [.cloudflare, .google, .quad9, .cloudflareSecurity]
            var results: [WiFiDNSBenchmarkResult] = []
            for preset in presets {
                guard let host = preset.probeHost else { continue }
                let ms = Self.measureDNSQueryLatencyMs(serverIP: host)
                results.append(WiFiDNSBenchmarkResult(preset: preset, latencyMs: ms))
            }
            results.sort { a, b in
                switch (a.latencyMs, b.latencyMs) {
                case let (l?, r?): return l < r
                case (_?, nil): return true
                default: return false
                }
            }
            DispatchQueue.main.async {
                self.dnsBenchmarks = results
                self.isBenchmarkingDNS = false
                if let fastest = results.first, let ms = fastest.latencyMs {
                    self.statusMessage = isKo
                        ? "가장 빠른 DNS: \(fastest.preset.title(korean: true)) (\(String(format: "%.1f", ms)) ms)"
                        : "Fastest DNS: \(fastest.preset.title(korean: false)) (\(String(format: "%.1f", ms)) ms)"
                } else {
                    self.statusMessage = isKo
                        ? "DNS 응답 측정에 실패했습니다. 인터넷 연결을 확인하세요."
                        : "DNS benchmark failed; check internet connectivity."
                }
            }
        }
    }

    // MARK: - Native CoreWLAN & macOS Probes (Background Only)

    private static func sampleCurrentLink(checkCaptive: Bool) -> WiFiLinkSnapshot {
        let iface = CWWiFiClient.shared().interface()
        let ifName = iface?.interfaceName ?? "en0"
        let powerOn = iface?.powerOn() ?? false
        let rssi = iface?.rssiValue() ?? 0
        let noise = iface?.noiseMeasurement() ?? 0
        let txRate = iface?.transmitRate() ?? 0
        let ch = iface?.wlanChannel()
        let chNum = ch?.channelNumber ?? 0
        let band = mapBand(ch?.channelBand, channelNumber: chNum)
        let widthMHz = mapWidthMHz(ch?.channelWidth)
        let ssid = iface?.ssid()
        let bssid = iface?.bssid()
        let isAssociated = powerOn && (rssi < 0 || chNum > 0 || (ssid != nil && !ssid!.isEmpty))

        let orderOut = runText("/usr/sbin/networksetup", ["-listnetworkserviceorder"], timeout: 4)
        let serviceName = WiFiOptimizerSupport.parseNetworkServiceName(fromServiceOrderOutput: orderOut, interfaceName: ifName)

        let dnsServers: [String]?
        if let svc = serviceName, WiFiOptimizerSupport.isValidServiceName(svc) {
            let dnsRes = BoundedProcessRunner.run("/usr/sbin/networksetup", ["-getdnsservers", svc], timeout: 4, maxOutputBytes: 32 * 1024)
            if dnsRes.timedOut {
                dnsServers = nil
            } else {
                let text = String(decoding: dnsRes.output, as: UTF8.self)
                dnsServers = WiFiOptimizerSupport.parseDNSServers(fromNetworksetupOutput: text, exitStatus: dnsRes.status)
            }
        } else {
            dnsServers = nil
        }

        let routeOut = runText("/sbin/route", ["-n", "get", "default"], timeout: 3)
        let gateway = WiFiOptimizerSupport.parseDefaultGateway(fromRouteOutput: routeOut)
        let gwPing = (isAssociated && gateway != nil) ? measurePingMs(host: gateway!) : nil

        let captive: WiFiCaptivePortalState
        if !isAssociated {
            captive = .offline
        } else if checkCaptive {
            captive = probeCaptivePortal()
        } else {
            captive = .unknown
        }

        return WiFiLinkSnapshot(
            interfaceName: ifName,
            serviceName: serviceName,
            powerOn: powerOn,
            isAssociated: isAssociated,
            ssid: ssid,
            bssid: bssid,
            rssi: rssi,
            noise: noise,
            transmitRateMbps: txRate,
            channelNumber: chNum,
            channelWidthMHz: widthMHz,
            band: band,
            gatewayAddress: gateway,
            gatewayPingMs: gwPing,
            dnsServers: dnsServers,
            captiveState: captive,
            sampledAt: Date()
        )
    }

    private static func performScan(currentSnapshot: WiFiLinkSnapshot) -> (networks: [WiFiScannedNetwork], byID: [String: CWNetwork]) {
        guard let iface = CWWiFiClient.shared().interface(), iface.powerOn() else {
            return ([], [:])
        }
        let knownSSIDs: Set<String> = {
            if let profiles = iface.configuration()?.networkProfiles.array as? [CWNetworkProfile] {
                return Set(profiles.compactMap(\.ssid))
            }
            return []
        }()
        guard let found = try? iface.scanForNetworks(withName: nil) else {
            return ([], [:])
        }
        var items: [WiFiScannedNetwork] = []
        var byID: [String: CWNetwork] = [:]
        let curBSSID = currentSnapshot.bssid?.lowercased()
        let curSSID = currentSnapshot.ssid

        for (idx, net) in found.enumerated() {
            let ssid = net.ssid ?? "(Hidden / Location Required)"
            let bssid = net.bssid
            let chNum = net.wlanChannel?.channelNumber ?? 0
            let band = mapBand(net.wlanChannel?.channelBand, channelNumber: chNum)
            let isCurrent: Bool = {
                if let cb = curBSSID, let nb = bssid?.lowercased() { return cb == nb }
                if let cs = curSSID, !cs.isEmpty, net.ssid == cs, chNum == currentSnapshot.channelNumber { return true }
                return false
            }()
            let id = "\(bssid ?? "ap\(idx)")-\(chNum)-\(ssid)"
            let item = WiFiScannedNetwork(
                id: id,
                ssid: ssid,
                bssid: bssid,
                rssi: net.rssiValue,
                noise: net.noiseMeasurement,
                channelNumber: chNum,
                band: band,
                isKnown: net.ssid.map { knownSSIDs.contains($0) } ?? false,
                isCurrent: isCurrent
            )
            items.append(item)
            byID[id] = net
        }
        items.sort { a, b in
            if a.isCurrent != b.isCurrent { return a.isCurrent }
            if a.isKnown != b.isKnown { return a.isKnown }
            return a.rssi > b.rssi
        }
        return (Array(items.prefix(30)), byID)
    }

    private static func mapBand(_ cwBand: CWChannelBand?, channelNumber: Int) -> WiFiBand {
        if let cwBand {
            switch cwBand {
            case .band2GHz: return .ghz24
            case .band5GHz: return .ghz5
            case .band6GHz: return .ghz6
            default: break
            }
        }
        if (1...14).contains(channelNumber) { return .ghz24 }
        if channelNumber >= 32 { return .ghz5 }
        return .unknown
    }

    private static func mapWidthMHz(_ width: CWChannelWidth?) -> Int {
        guard let width else { return 0 }
        switch width {
        case .width20MHz: return 20
        case .width40MHz: return 40
        case .width80MHz: return 80
        case .width160MHz: return 160
        default: return 0
        }
    }

    private static func measurePingMs(host: String) -> Double? {
        guard WiFiOptimizerSupport.isValidIPv4(host) else { return nil }
        let out = runText("/sbin/ping", ["-n", "-c", "1", "-W", "1000", host], timeout: 2.5)
        return WiFiOptimizerSupport.parsePingLatencyMs(fromPingOutput: out)
    }

    /// Measures actual UDP DNS A-record query response latency (port 53) to `serverIP` without requiring ICMP.
    private static func measureDNSQueryLatencyMs(serverIP: String) -> Double? {
        guard WiFiOptimizerSupport.isValidIPv4(serverIP) else { return nil }
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return nil }
        defer { close(sock) }

        var tv = timeval(tv_sec: 1, tv_usec: 500_000)
        _ = setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(53).bigEndian
        guard inet_pton(AF_INET, serverIP, &addr.sin_addr) == 1 else { return nil }

        // Minimal RFC 1035 DNS A-record query for "example.com" (RD=1, QDCOUNT=1)
        let txIDHi = UInt8.random(in: 1...254)
        let txIDLo = UInt8.random(in: 1...254)
        let query: [UInt8] = [
            txIDHi, txIDLo, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            7, 0x65, 0x78, 0x61, 0x6d, 0x70, 0x6c, 0x65,
            3, 0x63, 0x6f, 0x6d, 0x00,
            0x00, 0x01, 0x00, 0x01
        ]

        let start = CFAbsoluteTimeGetCurrent()
        let sent = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(sock, query, query.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == query.count else { return nil }

        var recvBuf = [UInt8](repeating: 0, count: 512)
        let received = recv(sock, &recvBuf, recvBuf.count, 0)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        guard received >= 12, recvBuf[0] == txIDHi, recvBuf[1] == txIDLo,
              elapsedMs.isFinite, elapsedMs >= 0, elapsedMs < 10_000 else {
            return nil
        }
        return elapsedMs
    }

    private static func probeCaptivePortal() -> WiFiCaptivePortalState {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.0
        cfg.timeoutIntervalForResource = 3.5
        let delegate = NoRedirectDelegate()
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: WiFiOptimizerSupport.captiveCheckURL)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let sem = DispatchSemaphore(value: 0)
        let stateLock = NSLock()
        var state: WiFiCaptivePortalState = .offline
        let task = session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            let computed: WiFiCaptivePortalState
            if err != nil {
                computed = .offline
            } else if let http = resp as? HTTPURLResponse {
                let body = data.flatMap { String(data: $0.prefix(4096), encoding: .utf8) } ?? ""
                computed = WiFiOptimizerSupport.parseCaptivePortalResponse(statusCode: http.statusCode, body: body)
            } else {
                computed = .offline
            }
            stateLock.lock()
            state = computed
            stateLock.unlock()
        }
        task.resume()
        if sem.wait(timeout: .now() + 3.8) == .timedOut {
            task.cancel()
        }
        stateLock.lock()
        let finalState = state
        stateLock.unlock()
        return finalState
    }

    private static func runText(_ path: String, _ args: [String], timeout: TimeInterval) -> String {
        let res = BoundedProcessRunner.run(path, args, timeout: timeout, maxOutputBytes: 128 * 1024)
        guard !res.timedOut else { return "" }
        return String(decoding: res.output, as: UTF8.self)
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
