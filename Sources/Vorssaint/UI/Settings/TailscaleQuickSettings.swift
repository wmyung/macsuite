// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Settings page for Tailscale Quick Panel: temporary Tailscale HTTPS file sharing,
/// peers, IP copy, SSH, Screen Sharing, Ping, and Exit Node switcher.
struct TailscaleQuickSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = TailscaleQuickService.shared
    @ObservedObject private var virtualDisplay = VirtualDisplayService.shared
    @ObservedObject private var tailscaleDisplay = TailscaleDisplayService.shared

    @AppStorage(DefaultsKey.tailscaleDefaultSSHUser) private var defaultSSHUser = ""

    private var strings: TailscaleQuickStrings { FeatureStrings.tailscaleQuick(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(strings.pageTitle).font(.title2.bold())
                        Text(strings.hubDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(strings.refreshButton) { service.refresh() }
                        .disabled(service.isRefreshing)
                }

                if let msg = service.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                fileShareCard
                selfCard
                peersCard
                remotePrivacyCard
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear { service.refresh() }
    }

    // MARK: - Temporary File Share Card

    private var fileShareCard: some View {
        TailscaleFileShareCardView()
    }

    // MARK: - Self Device & Peers

    private var selfCard: some View {
        SettingsCard(title: strings.selfDeviceSection) {
            if let me = service.snapshot.selfNode {
                HStack(spacing: 10) {
                    Circle()
                        .fill(me.online ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(me.hostName).font(.headline)
                        if let ip = me.preferredIP {
                            Text(ip).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let ip = me.preferredIP {
                        Button(strings.copyIPButton) { service.copyIP(ip) }
                            .controlSize(.small)
                    }
                }

                if !service.snapshot.exitNodeCandidates.isEmpty {
                    Divider()
                    SettingsRow(symbol: "arrow.triangle.branch", title: strings.exitNodeLabel) {
                        Picker(strings.exitNodeLabel, selection: Binding(
                            get: { service.snapshot.activeExitNode?.preferredIP ?? "" },
                            set: { val in service.setExitNode(peerIP: val.isEmpty ? nil : val) }
                        )) {
                            Text(strings.exitNodeNone).tag("")
                            ForEach(service.snapshot.exitNodeCandidates) { peer in
                                if let ip = peer.preferredIP {
                                    Text("\(peer.hostName) (\(ip))").tag(ip)
                                }
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: 240)
                    }
                }

                Divider()
                SettingsRow(symbol: "terminal", title: strings.defaultSSHUserLabel) {
                    TextField("ubuntu", text: $defaultSSHUser)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                }
            } else {
                Text(strings.notConnected)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var peersCard: some View {
        SettingsCard(title: strings.peersSection) {
            if service.snapshot.peers.isEmpty {
                Text(strings.noPeers)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(service.snapshot.peers.enumerated()), id: \.element.id) { idx, peer in
                        if idx > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(peer.online ? Color.green : Color.secondary.opacity(0.45))
                                    .frame(width: 7, height: 7)
                                Text(peer.hostName).font(.callout.weight(.semibold))
                                Text(peer.os)
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                if let ip = peer.preferredIP {
                                    Text(ip)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(peer.online ? strings.onlineBadge : strings.offlineBadge)
                                    .font(.caption2)
                                    .foregroundStyle(peer.online ? .green : .secondary)
                            }
                            if let ping = service.pingResults[peer.id] {
                                Text(ping)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if let ip = peer.preferredIP {
                                HStack(spacing: 6) {
                                    Button(strings.copyIPButton) { service.copyIP(ip) }
                                    Button(strings.sshButton) { service.openSSH(to: peer, user: defaultSSHUser) }
                                    if peer.os.lowercased().contains("mac") {
                                        Button(strings.screenShareButton) { service.openScreenSharing(to: peer) }
                                    }
                                    if service.rustDesk != nil {
                                        Button(strings.rustDeskButton) { service.openRustDesk(to: peer) }
                                    }
                                    Button(strings.pingButton) { service.pingPeer(peer) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Safe Remote Privacy Helper (RustDesk Built-in Privacy Mode & ColorSync Restore)

    private var remotePrivacyCard: some View {
        SettingsCard(title: strings.remotePrivacySection) {
            HStack(spacing: 8) {
                Circle()
                    .fill(service.rustDesk?.supportsMacPrivacyMode == true ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                if let rd = service.rustDesk {
                    let ver = rd.version ?? "installed"
                    Text(String(
                        format: rd.supportsMacPrivacyMode
                            ? strings.remotePrivacyRustDeskReadyFormat
                            : strings.remotePrivacyRustDeskOlderFormat,
                        ver
                    ))
                    .font(.callout.weight(.medium))
                } else {
                    Text(strings.remotePrivacyRustDeskMissing)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if service.rustDesk != nil {
                    Button(strings.remotePrivacyOpenRustDeskButton) {
                        service.openRustDeskApp()
                    }
                    .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Label(strings.remotePrivacyRustDeskGuide, systemImage: "eye.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Label(strings.remotePrivacyScreenShareGuide, systemImage: "display.2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(strings.remotePrivacyRestoreCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        service.restoreDisplayGamma()
                    } label: {
                        Label(strings.remotePrivacyRestoreButton, systemImage: "sun.max")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        service.copyRestoreDisplayCommand()
                    } label: {
                        Label(strings.remotePrivacyCopySSHRestoreButton, systemImage: "terminal")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Text(TailscaleQuickSupport.restoreDisplayCommand)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }

            if virtualDisplay.isSupported && AppFeature.displayMode.isAvailable {
                let isKo = l10n.language == .ko
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.dashed.badge.record")
                        .foregroundStyle(virtualDisplay.isActive ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isKo ? "더미 플러그 없는 가상 디스플레이" : "Headless Virtual Display (No Dummy Plug)")
                            .font(.callout.weight(.medium))
                        Text(isKo
                             ? "모니터를 꺼둔 채 RustDesk에서 21:9/32:9 와이드·맥북 비율·사용자 지정 해상도로 접속할 수 있습니다. (현재: \(virtualDisplay.activationMode.label(korean: true)))"
                             : "Use 21:9/32:9 ultrawide, MacBook 16:10, and custom resolutions over RustDesk with no monitor connected. (Current: \(virtualDisplay.activationMode.label(korean: false)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(isKo ? "해상도 설정" : "Configure") {
                        (NSApp.delegate as? AppDelegate)?.openSettings(to: FeatureSettingsDestination(.displayMode))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer.and.macbook")
                        .foregroundStyle(tailscaleDisplay.isRunning ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isKo ? "Tailscale 원격 데스크톱 · 보조 모니터 (60–120fps 브라우저)" : "Tailscale Remote Desktop & Monitor (60–120fps Browser)")
                            .font(.callout.weight(.medium))
                        Text(tailscaleDisplay.isRunning
                             ? (isKo
                                ? "실행 중 (\(tailscaleDisplay.activeWidth)×\(tailscaleDisplay.activeHeight) · \(tailscaleDisplay.activeCodecBadge)) · QR 스캔 또는 브라우저 주소로 즉시 원격 제어"
                                : "Active (\(tailscaleDisplay.activeWidth)×\(tailscaleDisplay.activeHeight) · \(tailscaleDisplay.activeCodecBadge)) · Ready via QR or browser URL")
                             : (isKo
                                ? "별도 앱 설치 없이 스마트폰·태블릿·PC 브라우저로 이 Mac을 60–120fps 하드웨어 H.264 원격 제어하거나 무선 보조 모니터로 확장합니다."
                                : "Control this Mac from any phone, tablet, or desktop browser at 60–120fps hardware H.264 with audio, clipboard, file drop, and Wake-on-LAN."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !tailscaleDisplay.isRunning {
                        Button(isKo ? "원격 시작" : "Start Remote") {
                            tailscaleDisplay.startRemoteDesktop()
                            (NSApp.delegate as? AppDelegate)?.openSettings(to: FeatureSettingsDestination(.displayMode))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    Button(tailscaleDisplay.isRunning
                           ? (isKo ? "QR · 제어" : "QR / Control")
                           : (isKo ? "상세 설정" : "Configure")) {
                        (NSApp.delegate as? AppDelegate)?.openSettings(to: FeatureSettingsDestination(.displayMode))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}
