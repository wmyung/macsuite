// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Dedicated Settings page for Temporary File Share (Tailscale Funnel / Tailnet),
/// placed directly under the Files category in Settings.
struct TailscaleFileShareSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var tailscale = TailscaleQuickService.shared

    private var strings: TailscaleFileShareStrings { FeatureStrings.tailscaleFileShare(l10n.language) }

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
                    if AppFeature.tailscaleQuick.isAvailable {
                        Button(strings.openTailscalePanelButton) {
                            SettingsRouter.shared.request(FeatureSettingsDestination(.tailscaleQuick))
                        }
                        .controlSize(.small)
                    }
                }

                TailscaleFileShareCardView()

                Text(strings.unlimitedHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.switch)
        .onAppear { tailscale.refresh() }
    }
}

/// Reusable Tailscale Temporary File Share card with drag-and-drop, scope selection,
/// extended durations up to 30 days or unlimited until stopped, one-time links, and QR codes.
struct TailscaleFileShareCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var fileShare = TailscaleFileShareService.shared

    @AppStorage(DefaultsKey.tailscaleShareDefaultScope) private var shareScopeRaw = TailscaleShareScope.funnel.rawValue
    @AppStorage(DefaultsKey.tailscaleShareDefaultTTLMinutes) private var shareTTLMinutes = TailscaleShareTTL.hour1.rawValue
    @AppStorage(DefaultsKey.tailscaleShareDefaultOneTime) private var shareOneTime = false

    @State private var qrPopoverShareID: String?

    private var strings: TailscaleQuickStrings { FeatureStrings.tailscaleQuick(l10n.language) }
    private var shareStrings: TailscaleFileShareStrings { FeatureStrings.tailscaleFileShare(l10n.language) }
    private var shareScope: TailscaleShareScope { TailscaleShareScope.sanitized(shareScopeRaw) }
    private var shareTTL: TailscaleShareTTL { TailscaleShareTTL.sanitized(shareTTLMinutes) }

    var body: some View {
        let isKo = l10n.language == .ko
        return SettingsCard(title: shareStrings.shareCardTitle) {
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

            SettingsRow(symbol: "globe", title: shareStrings.scopeLabel) {
                Picker("", selection: $shareScopeRaw) {
                    Text(strings.fileShareScopeFunnel).tag(TailscaleShareScope.funnel.rawValue)
                    Text(strings.fileShareScopeTailnet).tag(TailscaleShareScope.tailnet.rawValue)
                }
                .pickerStyle(.segmented)
                .frame(width: 290)
                .disabled(!fileShare.activeShares.isEmpty)
            }

            SettingsRow(symbol: "timer", title: shareStrings.ttlLabel) {
                Picker("", selection: $shareTTLMinutes) {
                    ForEach(TailscaleShareTTL.allCases) { ttl in
                        Text(ttl.label(korean: isKo)).tag(ttl.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 230)
            }

            SettingsRow(symbol: "flame", title: shareStrings.oneTimeLabel,
                        caption: shareStrings.oneTimeCaption) {
                Toggle(shareStrings.oneTimeLabel, isOn: $shareOneTime)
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
                        Text("\(shareStrings.activeLinksSection) (\(fileShare.activeShares.count))")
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
                                    .foregroundStyle(item.expiresAt == nil ? Color.accentColor : .secondary)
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
}
