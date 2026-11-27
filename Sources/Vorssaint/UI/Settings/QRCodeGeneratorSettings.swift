// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated 100% offline Link / Text -> QR Code Generator under Settings › Files.
struct QRCodeGeneratorSettings: View {
    @ObservedObject private var l10n = L10n.shared

    @AppStorage(DefaultsKey.qrCodeCorrectionLevel) private var correctionRaw = QRCodeErrorCorrection.medium.rawValue
    @AppStorage(DefaultsKey.qrCodeExportSize) private var exportSize = 1024

    @State private var inputText = ""
    @State private var captionText = ""
    @State private var recentEntries: [QRCodeRecentEntry] = []
    @State private var statusBanner: String?

    private var strings: QRCodeGeneratorStrings { FeatureStrings.qrCodeGenerator(l10n.language) }
    private var correction: QRCodeErrorCorrection { QRCodeErrorCorrection.sanitized(correctionRaw) }

    var body: some View {
        let isKo = l10n.language == .ko
        let previewImage = QRCodeGeneratorSupport.renderNSImage(
            payload: inputText,
            correctionLevel: correction,
            pixelSize: 512,
            caption: captionText
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.hubDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard(title: strings.inputSection) {
                    HStack(spacing: 8) {
                        TextField(strings.inputPlaceholder, text: $inputText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.callout, design: .monospaced))

                        Button(strings.pasteButton) {
                            if let clip = NSPasteboard.general.string(forType: .string) {
                                inputText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        .controlSize(.small)

                        if !inputText.isEmpty {
                            Button {
                                inputText = ""
                                captionText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextField(strings.captionPlaceholder, text: $captionText)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)

                    if let statusBanner {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text(statusBanner).font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    HStack(alignment: .center, spacing: 20) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 210, height: captionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 210 : 234)
                                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)

                            if let previewImage {
                                Image(nsImage: previewImage)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 200, height: 224)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else {
                                VStack(spacing: 8) {
                                    Image(systemName: "qrcode")
                                        .font(.system(size: 42))
                                        .foregroundStyle(.gray.opacity(0.45))
                                    Text(strings.emptyHint)
                                        .font(.caption2)
                                        .foregroundStyle(.gray)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 12)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text(isKo
                                 ? "입력 길이: \(inputText.utf8.count) / \(QRCodeGeneratorSupport.maxPayloadUTF8Bytes) bytes"
                                 : "Payload: \(inputText.utf8.count) / \(QRCodeGeneratorSupport.maxPayloadUTF8Bytes) bytes")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(inputText.utf8.count > QRCodeGeneratorSupport.maxPayloadUTF8Bytes ? .red : .secondary)

                            Button {
                                copyQRImage(isKo: isKo)
                            } label: {
                                Label(strings.copyImageButton, systemImage: "doc.on.doc")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(previewImage == nil)

                            Button {
                                savePNG(isKo: isKo)
                            } label: {
                                Label(strings.savePNGButton, systemImage: "square.and.arrow.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(previewImage == nil)
                        }
                        .frame(maxWidth: 220)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                SettingsCard(title: strings.optionsSection) {
                    SettingsRow(symbol: "shield.checkerboard", title: strings.correctionLabel) {
                        Picker("", selection: $correctionRaw) {
                            ForEach(QRCodeErrorCorrection.allCases) { lvl in
                                Text(lvl.label(korean: isKo)).tag(lvl.rawValue)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(minWidth: 190, maxWidth: 240)
                    }

                    SettingsRow(symbol: "aspectratio", title: strings.sizeLabel) {
                        Picker("", selection: $exportSize) {
                            ForEach(QRCodeGeneratorSupport.exportSizes, id: \.self) { px in
                                Text("\(px) × \(px)").tag(px)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 256)
                    }
                }

                if !recentEntries.isEmpty {
                    SettingsCard(title: strings.recentSection) {
                        ForEach(recentEntries) { entry in
                            HStack(spacing: 8) {
                                Image(systemName: "qrcode")
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.label.isEmpty ? entry.payload : entry.label)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    Text(entry.payload)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Button(isKo ? "불러오기" : "Load") {
                                    inputText = entry.payload
                                    captionText = entry.label
                                }
                                .controlSize(.small)
                                Button {
                                    recentEntries.removeAll(where: { $0.id == entry.id })
                                    saveRecents()
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Text(strings.offlineNotice)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear {
            loadRecents()
            if inputText.isEmpty,
               let clip = NSPasteboard.general.string(forType: .string),
               QRCodeGeneratorSupport.looksLikeURL(clip) {
                inputText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func copyQRImage(isKo: Bool) {
        guard let img = QRCodeGeneratorSupport.renderNSImage(
            payload: inputText,
            correctionLevel: correction,
            pixelSize: exportSize,
            caption: captionText
        ) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        recordRecent()
        statusBanner = isKo ? "QR 코드 이미지를 클립보드에 복사했습니다." : "Copied QR code image to clipboard."
    }

    private func savePNG(isKo: Bool) {
        guard let png = QRCodeGeneratorSupport.pngData(
            payload: inputText,
            correctionLevel: correction,
            pixelSize: exportSize,
            caption: captionText
        ) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "macsuite-qr.png"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try png.write(to: url, options: .atomic)
                recordRecent()
                statusBanner = isKo ? "PNG로 저장했습니다: \(url.lastPathComponent)" : "Saved PNG: \(url.lastPathComponent)"
            } catch {
                statusBanner = error.localizedDescription
            }
        }
    }

    private func recordRecent() {
        guard let clean = QRCodeGeneratorSupport.normalizedPayload(inputText) else { return }
        let cleanLabel = captionText.trimmingCharacters(in: .whitespacesAndNewlines)
        recentEntries.removeAll(where: { $0.payload == clean })
        recentEntries.insert(QRCodeRecentEntry(payload: clean, label: cleanLabel), at: 0)
        if recentEntries.count > 12 {
            recentEntries = Array(recentEntries.prefix(12))
        }
        saveRecents()
    }

    private func loadRecents() {
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.qrCodeRecentEntries),
           let decoded = try? JSONDecoder().decode([QRCodeRecentEntry].self, from: data) {
            recentEntries = decoded
        }
    }

    private func saveRecents() {
        if let data = try? JSONEncoder().encode(recentEntries) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.qrCodeRecentEntries)
        }
    }
}
