// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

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

                ResumableShareDownloaderCardView(strings: strings)

                TelegramStorageCardView()

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(strings.guideTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        guideBullet(symbol: "bolt.slash", text: strings.guidePowerLine)
                        guideBullet(symbol: "externaldrive", text: strings.guideSizeLine)
                        guideBullet(symbol: "lock.shield", text: strings.guideSecurityLine)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(strings.unlimitedHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear { tailscale.refresh() }
    }

    private func guideBullet(symbol: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbol)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: 13, alignment: .center)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Reusable Tailscale Temporary File Share card with drag-and-drop, scope selection,
/// extended durations up to 30 days or unlimited until stopped, one-time links, and QR codes.
struct TailscaleFileShareCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var fileShare = TailscaleFileShareService.shared

    @AppStorage(DefaultsKey.tailscaleShareDefaultScope) private var shareScopeRaw = TailscaleShareScope.cloudflareQuick.rawValue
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
            if !fileShare.stagedShareURLs.isEmpty {
                let staged = fileShare.stagedShareURLs
                let summary: String = {
                    if staged.count == 1 {
                        return staged[0].lastPathComponent
                    }
                    return isKo
                        ? "\(staged[0].lastPathComponent) 외 \(staged.count - 1)개 (자동 ZIP 묶음)"
                        : "\(staged[0].lastPathComponent) and \(staged.count - 1) more (auto ZIP bundle)"
                }()
                HStack(spacing: 10) {
                    Image(systemName: "paperplane.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isKo ? "Finder에서 선택한 항목 준비됨" : "Ready from Finder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(summary)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button(isKo ? "취소" : "Cancel") {
                        fileShare.clearStagedShare()
                    }
                    .controlSize(.small)
                    if staged.count == 1 && TelegramStorageService.shared.isConfigured && !TelegramStorageService.shared.encryptByDefault {
                        Button(isKo ? "텔레그램에 저장" : "Save to Telegram") {
                            TelegramStorageService.shared.uploadFile(url: staged[0], passphrase: nil)
                            fileShare.clearStagedShare()
                        }
                        .controlSize(.small)
                        .disabled(TelegramStorageService.shared.activeTransfer != nil)
                    }
                    Button(isKo ? "공유 링크 만들기" : "Create Share Link") {
                        fileShare.shareFiles(
                            urls: staged,
                            scope: shareScope,
                            ttl: shareTTL,
                            oneTimeOnly: shareOneTime
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(fileShare.isBusy)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                )
            }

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

            SettingsRow(symbol: "globe", title: shareStrings.scopeLabel,
                        caption: scopeHint(for: shareScope, isKo: isKo)) {
                Picker("", selection: $shareScopeRaw) {
                    ForEach(TailscaleShareScope.allCases) { scope in
                        Text(scope.label(korean: isKo)).tag(scope.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(minWidth: 230, maxWidth: 300)
            }

            if shareScope == .cloudflareQuick && fileShare.cloudflaredPath == nil {
                HStack(spacing: 8) {
                    if fileShare.isInstallingCloudflared {
                        ProgressView().controlSize(.small)
                        Text(isKo
                             ? "Cloudflare 공유 엔진(cloudflared)을 자동으로 설치하고 있습니다…"
                             : "Automatically installing Cloudflare Quick Tunnel engine (cloudflared)…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                        Text(isKo
                             ? "Cloudflare 엔진(cloudflared)을 한 번만 자동 설치하면 Tailscale 없이 누구나 브라우저로 파일을 바로 내려받을 수 있습니다. (파일을 드래그해도 자동 설치됩니다)"
                             : "Install the official SHA-256-verified cloudflared engine in one click (or drop any file to auto-install) to share public browser download links without Tailscale.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(isKo ? "지금 설치" : "Install Now") {
                            fileShare.installCloudflaredAsync()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(10)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            SettingsRow(symbol: "timer", title: shareStrings.ttlLabel) {
                Picker("", selection: $shareTTLMinutes) {
                    ForEach(TailscaleShareTTL.allCases) { ttl in
                        Text(ttl.label(korean: isKo)).tag(ttl.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(minWidth: 200, maxWidth: 260)
            }

            SettingsRow(symbol: "flame", title: shareStrings.oneTimeLabel,
                        caption: shareStrings.oneTimeCaption) {
                Toggle(shareStrings.oneTimeLabel, isOn: $shareOneTime)
                    .labelsHidden()
            }

            if fileShare.isBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(fileShare.busyStatusText ?? (isKo ? "임시 공유 주소 생성 중…" : "Creating temporary share link…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let err = fileShare.lastError {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        if let enableURL = fileShare.funnelEnableURL {
                            Button(isKo ? "Tailscale Funnel 활성화 열기" : "Enable Tailscale Funnel") {
                                NSWorkspace.shared.open(enableURL)
                            }
                            .controlSize(.small)
                        }
                        if let failedReq = fileShare.lastFailedRequest, fileShare.cloudflaredPath != nil {
                            Button(isKo ? "Cloudflare 공개 링크로 바로 공유" : "Share via Cloudflare Instead") {
                                shareScopeRaw = TailscaleShareScope.cloudflareQuick.rawValue
                                fileShare.shareFile(
                                    url: failedReq.url,
                                    scope: .cloudflareQuick,
                                    ttl: failedReq.ttl,
                                    oneTimeOnly: failedReq.oneTimeOnly
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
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
                                Image(systemName: item.scope == .tailnet ? "lock.shield" : "globe")
                                    .foregroundStyle(item.scope == .tailnet ? Color.green : Color.accentColor)
                                Text(item.displayName)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(item.formattedSize)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: true, vertical: false)
                                if item.oneTimeOnly {
                                    Text(isKo ? "1회용" : "1-time")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                Spacer(minLength: 4)
                                Text(item.remainingSummary(korean: isKo))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(item.expiresAt == nil ? Color.accentColor : .secondary)
                                    .fixedSize(horizontal: true, vertical: false)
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
                                        if let img = QRCodeGeneratorSupport.renderNSImage(
                                            payload: item.shareURL.absoluteString,
                                            correctionLevel: .medium,
                                            pixelSize: 512,
                                            caption: item.displayName
                                        ) {
                                            Image(nsImage: img)
                                                .interpolation(.none)
                                                .resizable()
                                                .scaledToFit()
                                                .frame(width: 180, height: 196)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        }
                                        Text(item.remainingSummary(korean: isKo))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        HStack(spacing: 6) {
                                            Button(isKo ? "QR 복사" : "Copy QR") {
                                                if let img = QRCodeGeneratorSupport.renderNSImage(
                                                    payload: item.shareURL.absoluteString,
                                                    correctionLevel: .medium,
                                                    pixelSize: 1024,
                                                    caption: item.displayName
                                                ) {
                                                    NSPasteboard.general.clearContents()
                                                    NSPasteboard.general.writeObjects([img])
                                                }
                                            }
                                            .controlSize(.mini)
                                            Button(isKo ? "PNG 저장" : "Save PNG") {
                                                saveShareQRPNG(url: item.shareURL.absoluteString, name: item.displayName)
                                            }
                                            .controlSize(.mini)
                                        }
                                    }
                                    .padding(14)
                                    .frame(width: 220)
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
        .onAppear {
            fileShare.refreshBinaryAvailability()
        }
    }

    private func scopeHint(for scope: TailscaleShareScope, isKo: Bool) -> String {
        switch scope {
        case .cloudflareQuick:
            return isKo
                ? "보내는 사람·받는 사람 모두 Tailscale 설치 없이 브라우저로 바로 다운로드할 수 있는 공개 HTTPS 링크"
                : "Public HTTPS link via Cloudflare Quick Tunnel; neither sender nor receiver needs Tailscale."
        case .funnel:
            return isKo
                ? "내 Tailscale MagicDNS 도메인으로 외부 공개 HTTPS 공유 (Tailscale Funnel 활성화 필요)"
                : "Public HTTPS via your Tailscale MagicDNS hostname (requires Tailscale Funnel)."
        case .tailnet:
            return isKo
                ? "같은 Tailnet에 연결된 내 기기·팀원만 접근 가능한 비공개 HTTPS 링크"
                : "Private HTTPS accessible only inside your Tailscale tailnet."
        case .lan:
            return isKo
                ? "같은 Wi-Fi·사내망 기기 간 초고속 직접 다운로드 (일반 HTTP, 인터넷 불필요)"
                : "Fast direct transfer over local Wi-Fi/Ethernet (plain HTTP, no internet required)."
        }
    }

    private func saveShareQRPNG(url: String, name: String) {
        guard let png = QRCodeGeneratorSupport.pngData(
            payload: url,
            correctionLevel: .medium,
            pixelSize: 1024,
            caption: name
        ) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(name)-qr.png"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let dest = panel.url {
            try? png.write(to: dest, options: .atomic)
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

/// Native multi-connection segmented & resumable large-file downloader card embedded inside
/// Temporary File Share Settings: handles Cloudflare Quick Tunnel, Tailscale, LAN, and any HTTP/HTTPS URL.
struct ResumableShareDownloaderCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var downloader = ResumableDownloadService.shared

    let strings: TailscaleFileShareStrings

    @State private var urlInput: String = ""
    @State private var inputError: String?

    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        SettingsCard(title: strings.downloadSectionTitle) {
            SettingsRow(
                symbol: "arrow.down.circle",
                title: strings.downloadURLLabel,
                caption: isKo
                    ? "Cloudflare · Tailscale 임시 공유 주소나 대용량 HTTP/HTTPS 파일 주소를 붙여넣으면 8~16MB 분할·병렬로 받고, 끊겨도 실패 조각부터 자동 이어받습니다."
                    : "Paste any Cloudflare/Tailscale share URL or HTTP/HTTPS file link for multi-part chunked downloading with automatic retry and crash-safe resume."
            ) {
                HStack(spacing: 6) {
                    TextField(isKo ? "https://….trycloudflare.com/d/…" : "https://…", text: $urlInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                    Button(isKo ? "붙여넣기" : "Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string) {
                            urlInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            inputError = nil
                        }
                    }
                    .controlSize(.small)
                    Button(isKo ? "분할 받기" : "Download") {
                        if let err = downloader.startDownload(rawURL: urlInput) {
                            inputError = err
                        } else {
                            inputError = nil
                            urlInput = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if let inputError {
                Text(inputError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            SettingsRow(
                symbol: "folder",
                title: strings.downloadFolderLabel,
                caption: (downloader.downloadDirectory as NSString).abbreviatingWithTildeInPath
            ) {
                HStack(spacing: 6) {
                    Button(isKo ? "열기" : "Open") {
                        downloader.openDownloadFolder()
                    }
                    .controlSize(.small)
                    Button(isKo ? "변경…" : "Change…") {
                        chooseFolder()
                    }
                    .controlSize(.small)
                }
            }

            SettingsRow(
                symbol: "square.split.2x2",
                title: strings.downloadConcurrencyLabel,
                caption: isKo
                    ? "동시에 받을 분할 연결 수입니다. (권장: 4)"
                    : "Concurrent Range connections per download (recommended: 4)."
            ) {
                Picker("", selection: $downloader.concurrency) {
                    ForEach([1, 2, 4, 6, 8], id: \.self) { count in
                        Text("\(count)×").tag(count)
                    }
                }
                .labelsHidden()
                .frame(width: 80)
            }

            if !downloader.tasks.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(downloader.tasks) { task in
                        downloadTaskRow(task)
                    }
                }
            }
        }
    }

    private func downloadTaskRow(_ task: ResumableDownloadTaskView) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: iconName(for: task.state))
                    .foregroundStyle(iconColor(for: task.state))
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.fileName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(task.formattedProgress)
                        if task.totalChunks > 1 {
                            Text("· \(task.completedChunks)/\(task.totalChunks)")
                        }
                        if let speed = task.formattedSpeed {
                            Text("· \(speed)")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                taskActionButtons(task)
            }

            if task.totalBytes > 0 {
                ProgressView(value: task.progress)
                    .progressViewStyle(.linear)
            } else if case .probing = task.state {
                ProgressView()
                    .controlSize(.small)
            }

            if case .failed(let msg) = task.state {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func taskActionButtons(_ task: ResumableDownloadTaskView) -> some View {
        switch task.state {
        case .probing, .downloading:
            Button(isKo ? "일시정지" : "Pause") {
                downloader.pauseDownload(id: task.id)
            }
            .controlSize(.small)
        case .paused, .failed:
            Button(isKo ? "이어받기" : "Resume") {
                downloader.resumeDownload(id: task.id)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button(isKo ? "삭제" : "Remove") {
                downloader.cancelAndRemoveDownload(id: task.id, deletePartial: true)
            }
            .controlSize(.small)
        case .completed(let fileURL):
            Button(isKo ? "Finder에서 보기" : "Reveal") {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            }
            .controlSize(.small)
            Button {
                downloader.cancelAndRemoveDownload(id: task.id, deletePartial: false)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
    }

    private func iconName(for state: ResumableDownloadTaskView.State) -> String {
        switch state {
        case .probing, .downloading: return "arrow.down.circle.fill"
        case .paused: return "pause.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func iconColor(for state: ResumableDownloadTaskView.State) -> Color {
        switch state {
        case .probing, .downloading: return .accentColor
        case .paused: return .secondary
        case .completed: return .green
        case .failed: return .orange
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: downloader.downloadDirectory)
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            downloader.downloadDirectory = url.path
        }
    }
}
