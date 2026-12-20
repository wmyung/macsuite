// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

struct WiFiOptimizerSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = WiFiOptimizerService.shared
    @ObservedObject private var locationService = MacSuiteLocationService.shared

    private var strings: WiFiOptimizerStrings { FeatureStrings.wifiOptimizer(l10n.language) }
    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                liveStatusCard
                guardSettingsCard
                dnsOptimizerCard
                scannerCard

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(strings.privacyNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshSnapshot(checkCaptive: true, runGuardActions: false)
        }
    }

    // MARK: - 1. Live Wi-Fi Status & Diagnostics Card

    private var liveStatusCard: some View {
        let snap = service.snapshot
        return SettingsCard(title: strings.statusSection) {
            HStack(alignment: .center, spacing: 14) {
                // Quality score badge
                VStack(spacing: 2) {
                    Text("\(snap.qualityScore)")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(gradeColor(snap.qualityGrade))
                    Text(snap.qualityGrade.label(korean: isKo))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(gradeColor(snap.qualityGrade))
                }
                .frame(width: 68, height: 60)
                .background(gradeColor(snap.qualityGrade).opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(snap.ssid ?? (snap.isAssociated ? (isKo ? "Wi-Fi 연결됨 (이름 권한 필요)" : "Connected (Location Needed)") : (isKo ? "연결 안 됨" : "Disconnected")))
                            .font(.headline)
                        Text("\(snap.band.rawValue) · Ch \(snap.channelNumber)\(snap.channelWidthMHz > 0 ? " (\(snap.channelWidthMHz)MHz)" : "")")
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }

                    HStack(spacing: 12) {
                        Label("\(snap.rssi) dBm", systemImage: "wifi")
                        Label("SNR \(snap.snr) dB", systemImage: "waveform.path")
                        Label(String(format: "%.0f Mbps", snap.transmitRateMbps), systemImage: "speedometer")
                        if let ping = snap.gatewayPingMs {
                            Label(String(format: "GW %.1f ms", ping), systemImage: "arrow.left.arrow.right")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Circle()
                            .fill(captiveColor(snap.captiveState))
                            .frame(width: 7, height: 7)
                        Text(snap.captiveState.label(korean: isKo))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(captiveColor(snap.captiveState))
                        if let bssid = snap.bssid {
                            Text("BSSID \(bssid)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Spacer()
            }

            if snap.isAssociated && snap.ssid == nil {
                HStack(spacing: 8) {
                    Image(systemName: "location.circle")
                        .foregroundStyle(.orange)
                    Text(isKo
                         ? "macOS 보안 정책상 Wi-Fi 이름(SSID)과 BSSID를 보려면 위치 서비스 권한이 필요합니다."
                         : "macOS requires Location Services permission to reveal Wi-Fi SSID and BSSID names.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(isKo ? "위치 권한 허용" : "Enable Location") {
                        locationService.detectCurrentLocation(applyGlobally: false)
                        if locationService.permissionDenied {
                            locationService.openLocationPrivacySettings()
                        }
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 8) {
                Button {
                    service.runOptimizeAndHeal(triggeredAutomatically: false)
                } label: {
                    if service.isOptimizing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(isKo ? "최적화 중…" : "Optimizing…")
                        }
                    } else {
                        Label(strings.optimizeNowButton, systemImage: "wand.and.stars")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isOptimizing)

                Button {
                    service.refreshSnapshot(checkCaptive: true, runGuardActions: false)
                } label: {
                    Label(strings.refreshButton, systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(service.isRefreshing)

                if snap.captiveState == .captivePortal {
                    Button {
                        service.openCaptivePortalLogin()
                    } label: {
                        Label(strings.openCaptivePortalButton, systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }

                Spacer()
            }

            if !service.diagnosticTips.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(service.diagnosticTips, id: \.self) { tip in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "checkmark.shield")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                            Text(tip)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if let msg = service.statusMessage, !msg.isEmpty {
                Text(msg).font(.caption).foregroundStyle(.secondary)
            }
            if let err = service.lastError, !err.isEmpty {
                Text(err).font(.caption).foregroundStyle(.red)
            }
        }
    }

    // MARK: - 2. Automatic Connection Guard Card

    private var guardSettingsCard: some View {
        SettingsCard(title: strings.guardSection) {
            SettingsRow(
                symbol: "shield.lefthalf.filled",
                title: strings.enableGuardToggle,
                caption: strings.enableGuardCaption
            ) {
                Toggle("", isOn: configBinding(\.enabled))
                    .labelsHidden()
            }

            Divider()

            SettingsRow(
                symbol: "antenna.radiowaves.left.and.right",
                title: strings.autoRoamToggle,
                caption: strings.autoRoamCaption
            ) {
                Toggle("", isOn: configBinding(\.autoRoamWeakSignal))
                    .labelsHidden()
            }

            if service.config.autoRoamWeakSignal {
                HStack {
                    Text("\(strings.roamThresholdLabel): \(service.config.roamThresholdRSSI) dBm")
                        .font(.callout)
                    Spacer()
                    Slider(
                        value: Binding(
                            get: { Double(service.config.roamThresholdRSSI) },
                            set: { v in service.updateConfig { $0.roamThresholdRSSI = Int(v.rounded()) } }
                        ),
                        in: -85 ... -62,
                        step: 1
                    )
                    .frame(width: 200)
                }

                HStack {
                    Text("\(strings.minImprovementLabel): +\(service.config.minImprovementDB) dB")
                        .font(.callout)
                    Spacer()
                    Slider(
                        value: Binding(
                            get: { Double(service.config.minImprovementDB) },
                            set: { v in service.updateConfig { $0.minImprovementDB = Int(v.rounded()) } }
                        ),
                        in: 6 ... 20,
                        step: 1
                    )
                    .frame(width: 200)
                }

                Toggle(strings.preferHigherBandToggle, isOn: configBinding(\.preferHigherBand))
            }

            Divider()

            SettingsRow(
                symbol: "person.badge.key",
                title: strings.captiveHelperToggle,
                caption: strings.captiveHelperCaption
            ) {
                Toggle("", isOn: configBinding(\.autoCaptivePortalHelper))
                    .labelsHidden()
            }

            SettingsRow(
                symbol: "arrow.triangle.2.circlepath",
                title: strings.autoHealToggle,
                caption: strings.autoHealCaption
            ) {
                Toggle("", isOn: configBinding(\.autoHealStalledLink))
                    .labelsHidden()
            }
        }
    }

    // MARK: - 3. DNS Benchmark & 1-Click Switch Card

    private var dnsOptimizerCard: some View {
        let currentDNS = service.snapshot.dnsServers
        let activePreset = currentDNS.flatMap { WiFiDNSPreset.matching(servers: $0) }
        let dnsDisplayText: String = {
            guard let list = currentDNS else {
                return isKo ? "확인 불가 (새로고침 필요)" : "Unavailable (Refresh needed)"
            }
            return list.isEmpty ? (isKo ? "자동 (DHCP)" : "Automatic (DHCP)") : list.joined(separator: ", ")
        }()
        return SettingsCard(title: strings.dnsSection) {
            HStack(spacing: 8) {
                Text(isKo ? "현재 DNS:" : "Active DNS:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(dnsDisplayText)
                    .font(.caption.monospaced().weight(.medium))
                Spacer()
                Button {
                    service.benchmarkDNSPresets()
                } label: {
                    if service.isBenchmarkingDNS {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label(strings.benchmarkDNSButton, systemImage: "gauge.with.dots.needle.67percent")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(service.isBenchmarkingDNS)

                Button(strings.flushDNSButton) {
                    service.flushDNSCacheOnly()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(WiFiDNSPreset.allCases) { preset in
                    let isSelected = (activePreset == preset)
                    let bench = service.dnsBenchmarks.first(where: { $0.preset == preset })
                    Button {
                        service.applyDNSPreset(preset)
                    } label: {
                        HStack {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            Text(preset.title(korean: isKo))
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer()
                            if let ms = bench?.latencyMs {
                                Text(String(format: "%.0f ms", ms))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(ms < 25 ? .green : .secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            (isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.06)),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 4. Nearby Networks & Channel Congestion Card

    private var scannerCard: some View {
        SettingsCard(title: strings.scannerSection) {
            HStack {
                Text(isKo
                     ? "주변 공유기의 신호 세기와 2.4/5/6 GHz 채널 혼잡도를 스캔합니다."
                     : "Scan nearby access points and 2.4/5/6 GHz channel congestion.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    service.scanNearbyNetworks()
                } label: {
                    if service.isScanning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label(strings.scanNetworksButton, systemImage: "dot.radiowaves.left.and.right")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isScanning)
            }

            if !service.channelSummaries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(service.channelSummaries.prefix(10)) { ch in
                            HStack(spacing: 4) {
                                Text("\(ch.band.rawValue) Ch\(ch.channelNumber)")
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                Text("×\(ch.networkCount)")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(ch.isCongested ? .orange : .green)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background((ch.isCongested ? Color.orange : Color.green).opacity(0.10), in: Capsule())
                        }
                    }
                }
            }

            if !service.scannedNetworks.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(service.scannedNetworks.prefix(12)) { net in
                        HStack(spacing: 8) {
                            Image(systemName: net.isCurrent ? "checkmark.circle.fill" : (net.isKnown ? "star.fill" : "wifi"))
                                .font(.caption)
                                .foregroundStyle(net.isCurrent ? .green : (net.isKnown ? .accentColor : .secondary))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(net.ssid)
                                    .font(.caption.weight(net.isCurrent ? .semibold : .regular))
                                    .lineLimit(1)
                                Text("\(net.band.rawValue) · Ch \(net.channelNumber)\(net.bssid.map { " · \($0)" } ?? "")")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("\(net.rssi) dBm")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(net.rssi >= -65 ? .green : (net.rssi >= -75 ? .orange : .red))
                            if !net.isCurrent && net.isKnown {
                                Button(isKo ? "전환" : "Join") {
                                    service.switchToScannedNetwork(net)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            net.isCurrent ? Color.green.opacity(0.08) : Color.secondary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func configBinding<T>(_ keyPath: WritableKeyPath<WiFiOptimizerConfig, T>) -> Binding<T> {
        Binding(
            get: { service.config[keyPath: keyPath] },
            set: { val in service.updateConfig { $0[keyPath: keyPath] = val } }
        )
    }

    private func gradeColor(_ grade: WiFiQualityGrade) -> Color {
        switch grade {
        case .excellent: return .green
        case .good: return .teal
        case .fair: return .orange
        case .weak, .disconnected: return .red
        }
    }

    private func captiveColor(_ state: WiFiCaptivePortalState) -> Color {
        switch state {
        case .online: return .green
        case .captivePortal: return .orange
        case .offline: return .red
        case .unknown: return .secondary
        }
    }
}
