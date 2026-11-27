// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Settings page for Tailscale Quick Panel: temporary Tailscale HTTPS file sharing,
/// peers, IP copy, SSH, Screen Sharing, Ping, and Exit Node switcher.
struct TailscaleQuickSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = TailscaleQuickService.shared
    @ObservedObject private var fileShare = TailscaleFileShareService.shared

    @AppStorage(DefaultsKey.tailscaleDefaultSSHUser) private var defaultSSHUser = ""
    @AppStorage(DefaultsKey.tailscaleShareDefaultScope) private var shareScopeRaw = TailscaleShareScope.funnel.rawValue
    @AppStorage(DefaultsKey.tailscaleShareDefaultTTLMinutes) private var shareTTLMinutes = TailscaleShareTTL.hour1.rawValue
    @AppStorage(DefaultsKey.tailscaleShareDefaultOneTime) private var shareOneTime = false

    @State private var qrPopoverShareID: String?

    private var strings: TailscaleQuickStrings { FeatureStrings.tailscaleQuick(l10n.language) }
    private var shareScope: TailscaleShareScope { TailscaleShareScope.sanitized(shareScopeRaw) }
    private var shareTTL: TailscaleShareTTL { TailscaleShareTTL.sanitized(shareTTLMinutes) }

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
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.switch)
        .onAppear { service.refresh() }
    }

    // MARK: - Temporary File Share Card

    private var fileShareCard: some View {
        let isKo = l10n.language == .ko
        return SettingsCard(title: strings.fileShareSection) {
            HStack(spacing: 8) {
                Image(systemName: "link.badge.plus")
                    .foregroundStyle(Color.accentColor)
                Text(strings.fileShareDropHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(strings.fileShareChooseButton) {
                    chooseFileToShare()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(fileShare.isBusy)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(Color.accentColor.opacity(0.45))
            )
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard let first = providers.first else { return false }
                _ = first.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    DispatchQueue.main.async {
                        fileShare.shareFile(
                            url: url,
                            scope: shareScope,
                            ttl: shareTTL,
                            oneTimeOnly: shareOneTime
                        )
                    }
                }
                return true
            }

            Divider()

            SettingsRow(symbol: "globe", title: strings.fileShareScopeLabel) {
                Picker("", selection: $shareScopeRaw) {
                    Text(strings.fileShareScopeFunnel).tag(TailscaleShareScope.funnel.rawValue)
                    Text(strings.fileShareScopeTailnet).tag(TailscaleShareScope.tailnet.rawValue)
                }
                .pickerStyle(.segmented)
                .frame(width: 290)
                .disabled(!fileShare.activeShares.isEmpty)
            }

            SettingsRow(symbol: "timer", title: strings.fileShareTTLLabel) {
                Picker("", selection: $shareTTLMinutes) {
                    ForEach(TailscaleShareTTL.allCases) { ttl in
                        Text(ttl.label(korean: isKo)).tag(ttl.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 250)
            }

            SettingsRow(symbol: "flame", title: strings.fileShareOneTimeLabel,
                        caption: strings.fileShareOneTimeCaption) {
                Toggle(strings.fileShareOneTimeLabel, isOn: $shareOneTime)
                    .labelsHidden()
            }

            if fileShare.isBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(isKo ? "임시 Tailscale 주소 생성 중…" : "Creating temporary Tailscale link…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let err = fileShare.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let msg = fileShare.lastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Divider()

            if fileShare.activeShares.isEmpty {
                Text(strings.fileShareEmpty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(isKo
                             ? "활성 공유 링크 (\(fileShare.activeShares.count))"
                             : "Active temporary links (\(fileShare.activeShares.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(strings.fileShareStopAllButton) {
                            fileShare.stopAll()
                        }
                        .controlSize(.small)
                    }

                    ForEach(fileShare.activeShares) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Image(systemName: item.scope == .funnel ? "globe" : "lock.shield")
                                    .foregroundStyle(item.scope == .funnel ? Color.accentColor : Color.green)
                                Text(item.displayName)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                Text(item.formattedSize)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if item.oneTimeOnly {
                                    Text(isKo ? "1회용" : "1-time")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                }
                                Spacer()
                                Text(item.remainingSummary(korean: isKo))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            Text(item.shareURL.absoluteString)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)

                            HStack(spacing: 6) {
                                Text(isKo
                                     ? "다운로드 \(item.downloadCount)회"
                                     : "\(item.downloadCount) download(s)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button(strings.fileShareCopyLinkButton) {
                                    fileShare.copyURL(item.shareURL)
                                }
                                .controlSize(.small)

                                Button(strings.fileShareQRButton) {
                                    qrPopoverShareID = item.id
                                }
                                .controlSize(.small)
                                .popover(isPresented: Binding(
                                    get: { qrPopoverShareID == item.id },
                                    set: { if !$0 { qrPopoverShareID = nil } }
                                )) {
                                    VStack(spacing: 8) {
                                        if let img = TailscaleFileShareService.qrCodeImage(for: item.shareURL.absoluteString) {
                                            Image(nsImage: img)
                                                .interpolation(.none)
                                                .resizable()
                                                .frame(width: 170, height: 170)
                                        }
                                        Text(item.displayName)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text(item.remainingSummary(korean: isKo))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(14)
                                    .frame(width: 210)
                                }

                                Button(strings.fileShareRevokeButton) {
                                    fileShare.revokeShare(id: item.id)
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }

    private func chooseFileToShare() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            fileShare.shareFile(
                url: url,
                scope: shareScope,
                ttl: shareTTL,
                oneTimeOnly: shareOneTime
            )
        }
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
}
