// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct DeskHubSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = DeskHubService.shared
    @State private var copiedFeedback = false

    private var strings: DeskHubStrings {
        FeatureStrings.deskHub(l10n.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let err = service.lastError {
                    banner(err, symbol: "exclamationmark.triangle.fill", tint: .orange)
                }
                if copiedFeedback {
                    banner(strings.copiedNotice, symbol: "checkmark.circle.fill", tint: .green)
                }

                masterCard
                if service.config.enabled {
                    connectionCard
                    devicesCard
                    dropCard
                }
                capabilitiesCard

                Text(strings.securityFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshAccessibilityStatus()
        }
    }

    private func banner(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.caption).foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var masterCard: some View {
        SettingsCard(title: strings.masterSection) {
            Toggle(strings.enableToggle, isOn: Binding(
                get: { service.config.enabled },
                set: { desired in
                    service.updateConfig { $0.enabled = desired }
                }
            ))
            Text(strings.enableCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Circle()
                    .fill(service.isRunning ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)
                Text(service.isRunning ? "\(strings.statusRunning) (:\(service.activePort))" : strings.statusStopped)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(service.isRunning ? .primary : .secondary)
                Spacer()
            }
        }
    }

    private var connectionCard: some View {
        SettingsCard(title: strings.connectionSection) {
            Picker(strings.networkScopeLabel, selection: Binding(
                get: { service.config.networkScope },
                set: { scope in
                    service.updateConfig { $0.networkScope = scope }
                }
            )) {
                Text(strings.scopeLanAndTailscale).tag(DeskHubNetworkScope.lanAndTailscale)
                Text(strings.scopeTailscaleOnly).tag(DeskHubNetworkScope.tailscaleOnly)
            }
            .pickerStyle(.segmented)

            Divider()

            HStack(alignment: .top, spacing: 18) {
                if let qrTarget = service.qrPairURLString,
                   let qrImg = DeskHubService.qrCodeImage(for: qrTarget, dimension: 164) {
                    Image(nsImage: qrImg)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 148, height: 148)
                        .padding(8)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))
                        .frame(width: 164, height: 164)
                        .overlay(
                            Image(systemName: "qrcode")
                                .font(.system(size: 40))
                                .foregroundStyle(.secondary)
                        )
                }

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(strings.pinLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Text(formattedPIN(service.pairingPIN))
                                .font(.system(size: 24, weight: .bold, design: .monospaced))
                                .textSelection(.enabled)
                            Button {
                                service.regeneratePIN()
                            } label: {
                                Label(strings.regeneratePinButton, systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    if let lan = service.lanURLString {
                        urlRow(label: strings.lanURLLabel, urlString: lan)
                    }
                    if let ts = service.tailscaleURLString {
                        urlRow(label: strings.tailscaleURLLabel, urlString: ts)
                    }

                    Text(strings.qrCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func urlRow(label: String, urlString: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(urlString)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                Button(strings.copyURLButton) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(urlString, forType: .string)
                    copiedFeedback = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        copiedFeedback = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
    }

    private var devicesCard: some View {
        SettingsCard(title: strings.devicesSection) {
            if service.connectedDevices.isEmpty {
                Text(strings.emptyDevicesMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        service.disconnectAllDevices()
                    } label: {
                        Text(strings.disconnectAllButton)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                ForEach(service.connectedDevices) { dev in
                    HStack(spacing: 10) {
                        Image(systemName: "iphone.gen3")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dev.name).font(.callout.weight(.medium))
                            Text(dev.peerIP)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(strings.disconnectDeviceButton) {
                            service.disconnectDevice(id: dev.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private var dropCard: some View {
        SettingsCard(title: strings.dropSection) {
            HStack(spacing: 8) {
                Button {
                    pickFileToShare()
                } label: {
                    Label(strings.shareFileButton, systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    let dir = service.ensureIncomingDirectoryExists()
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                } label: {
                    Label(strings.openFolderButton, systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                if !service.dropItems.isEmpty {
                    Button(strings.clearDropButton) {
                        service.clearDropHistory()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Text(strings.incomingFolderLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(service.incomingDirectoryURL().path)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(strings.chooseFolderButton) {
                    chooseIncomingFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Divider()

            if service.dropItems.isEmpty {
                Text(strings.emptyDropMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(service.dropItems.prefix(12)) { item in
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: dropIcon(for: item.kind))
                                .foregroundStyle(item.direction == .fromMac ? Color.blue : Color.green)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.fileName ?? item.text ?? "")
                                    .font(.callout)
                                    .lineLimit(2)
                                Text(item.senderName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let path = item.savedPath {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                } label: {
                                    Image(systemName: "folder.fill")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            } else if let txt = item.text {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(txt, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
    }

    private var capabilitiesCard: some View {
        SettingsCard(title: strings.capabilitiesSection) {
            capabilityRow(
                title: strings.clipboardToggle,
                caption: strings.clipboardCaption,
                binding: Binding(
                    get: { service.config.allowClipboardSync },
                    set: { val in service.updateConfig { $0.allowClipboardSync = val } }
                )
            )
            Divider()
            capabilityRow(
                title: strings.dropFilesToggle,
                caption: strings.dropFilesCaption,
                binding: Binding(
                    get: { service.config.allowDropAndFiles },
                    set: { val in service.updateConfig { $0.allowDropAndFiles = val } }
                )
            )
            Divider()
            capabilityRow(
                title: strings.mediaToggle,
                caption: strings.mediaCaption,
                binding: Binding(
                    get: { service.config.allowMediaControl },
                    set: { val in service.updateConfig { $0.allowMediaControl = val } }
                )
            )
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                capabilityRow(
                    title: strings.remoteInputToggle,
                    caption: strings.remoteInputCaption,
                    binding: Binding(
                        get: { service.config.allowRemoteInput },
                        set: { val in service.updateConfig { $0.allowRemoteInput = val } }
                    )
                )
                if service.config.allowRemoteInput && !service.accessibilityGranted {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                        Text(strings.accessibilityMissingNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(strings.openAccessibilityButton) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.top, 2)
                }
            }
            Divider()
            capabilityRow(
                title: strings.powerToggle,
                caption: strings.powerCaption,
                binding: Binding(
                    get: { service.config.allowPowerControl },
                    set: { val in service.updateConfig { $0.allowPowerControl = val } }
                )
            )
        }
    }

    private func capabilityRow(title: String, caption: String, binding: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: binding)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func dropIcon(for kind: DeskHubDropKind) -> String {
        switch kind {
        case .file: return "doc.fill"
        case .link: return "link"
        case .note: return "text.bubble.fill"
        }
    }

    private func formattedPIN(_ pin: String) -> String {
        guard pin.count == 6 else { return pin.isEmpty ? "------" : pin }
        return "\(pin.prefix(3)) \(pin.suffix(3))"
    }

    private func pickFileToShare() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                service.shareLocalFileFromMac(url)
            }
        }
    }

    private func chooseIncomingFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = service.incomingDirectoryURL()
        if panel.runModal() == .OK, let url = panel.url {
            service.updateConfig { $0.incomingFolderPath = url.path }
        }
    }
}
