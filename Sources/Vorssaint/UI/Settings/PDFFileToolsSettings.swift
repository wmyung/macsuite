// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFFileToolsSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = PDFFileToolsService.shared

    @State private var activeTab: PDFFileToolTab = .mergePDF

    // Merge PDF state
    @State private var mergeURLs: [URL] = []

    // Split / Edit PDF state
    @State private var editPDFURL: URL?
    @State private var editOperation: PDFEditOperation = .extract
    @State private var pageRangeText = ""
    @State private var splitEveryPages = 1
    @State private var rotateDegrees = 90

    // PDF <-> Images state
    @State private var exportPDFURL: URL?
    @State private var exportPageRange = ""
    @State private var exportFormat: PDFExportImageFormat = .png
    @State private var exportDPI = 150
    @State private var imageToPDFURLs: [URL] = []

    // Universal File Converter state
    @State private var convertURLs: [URL] = []
    @State private var targetFormat: FileConversionFormat = .pdf
    @State private var imageQuality: Double = 0.88

    private var strings: PDFFileToolsStrings { FeatureStrings.pdfFileTools(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.hubDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard(title: strings.modeSection) {
                    Picker("", selection: $activeTab) {
                        Text(strings.tabMergePDF).tag(PDFFileToolTab.mergePDF)
                        Text(strings.tabSplitEditPDF).tag(PDFFileToolTab.splitEditPDF)
                        Text(strings.tabPDFImages).tag(PDFFileToolTab.pdfImages)
                        Text(strings.tabFileConverter).tag(PDFFileToolTab.fileConverter)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Divider()

                    SettingsRow(
                        symbol: "folder",
                        title: strings.outputFolderLabel,
                        caption: (service.outputDirectory as NSString).abbreviatingWithTildeInPath
                    ) {
                        HStack(spacing: 6) {
                            Button(strings.openFolderButton) { service.openOutputFolder() }
                            Button(strings.chooseFolderButton) { chooseOutputFolder() }
                        }
                    }
                }

                switch activeTab {
                case .mergePDF:
                    mergePDFCard
                case .splitEditPDF:
                    splitEditPDFCard
                case .pdfImages:
                    pdfImagesCards
                case .fileConverter:
                    fileConverterCard
                }

                statusBanner
                recentCard

                Text(strings.ffmpegNotice)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear { service.refreshTools() }
    }

    // MARK: - Merge PDF

    private var mergePDFCard: some View {
        SettingsCard(title: strings.tabMergePDF) {
            dropZone(hint: strings.dropHintPDF, allowedExtensions: ["pdf"]) { dropped in
                appendUnique(dropped, to: &mergeURLs)
            }

            if !mergeURLs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(mergeURLs.enumerated()), id: \.element.path) { idx, url in
                        HStack(spacing: 8) {
                            Text("\(idx + 1).")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 22, alignment: .trailing)
                            Image(systemName: "doc.richtext")
                                .foregroundStyle(Color.accentColor)
                            Text(url.lastPathComponent)
                                .font(.callout)
                                .lineLimit(1)
                            if let count = service.pageCount(for: url) {
                                Text("(\(count)p)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                if idx > 0 { mergeURLs.swapAt(idx, idx - 1) }
                            } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)

                            Button {
                                if idx + 1 < mergeURLs.count { mergeURLs.swapAt(idx, idx + 1) }
                            } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless)
                            .disabled(idx + 1 >= mergeURLs.count)

                            Button {
                                mergeURLs.remove(at: idx)
                            } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Button(strings.addFilesButton) {
                    pickFiles(types: [.pdf], multiple: true) { appendUnique($0, to: &mergeURLs) }
                }
                if !mergeURLs.isEmpty {
                    Button(strings.clearListButton) { mergeURLs.removeAll() }
                }
                Spacer()
                Button(strings.mergeButton) {
                    service.mergePDFs(urls: mergeURLs)
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.state.isBusy || mergeURLs.count < 2)
            }
        }
    }

    // MARK: - Split / Edit PDF

    private var splitEditPDFCard: some View {
        SettingsCard(title: strings.tabSplitEditPDF) {
            dropZone(hint: editPDFURL?.lastPathComponent ?? strings.dropHintPDF, allowedExtensions: ["pdf"]) { dropped in
                if let first = dropped.first { editPDFURL = first }
            }

            HStack {
                if let url = editPDFURL {
                    let count = service.pageCount(for: url) ?? 0
                    Label("\(url.lastPathComponent) (\(count)p)", systemImage: "doc.richtext")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                Spacer()
                Button(strings.addFilesButton) {
                    pickFiles(types: [.pdf], multiple: false) { if let f = $0.first { editPDFURL = f } }
                }
            }

            Divider()

            SettingsRow(symbol: "scissors", title: strings.splitActionLabel) {
                Picker("", selection: $editOperation) {
                    Text(strings.actionExtract).tag(PDFEditOperation.extract)
                    Text(strings.actionSplitEvery).tag(PDFEditOperation.splitEvery)
                    Text(strings.actionDelete).tag(PDFEditOperation.delete)
                    Text(strings.actionRotate).tag(PDFEditOperation.rotate)
                }
                .frame(width: 210)
            }

            if editOperation == .splitEvery {
                SettingsRow(symbol: "square.split.2x1", title: strings.splitEveryLabel) {
                    Stepper(value: $splitEveryPages, in: 1...500) {
                        Text("\(splitEveryPages)")
                            .font(.callout.monospacedDigit())
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            } else {
                SettingsRow(symbol: "number", title: strings.pageRangeLabel) {
                    TextField(strings.pageRangePlaceholder, text: $pageRangeText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 230)
                }
            }

            if editOperation == .rotate {
                SettingsRow(symbol: "rotate.right", title: strings.rotateAngleLabel) {
                    Picker("", selection: $rotateDegrees) {
                        Text("90°").tag(90)
                        Text("180°").tag(180)
                        Text("270°").tag(270)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }

            HStack {
                Spacer()
                Button(strings.runPDFActionButton) {
                    if let url = editPDFURL {
                        service.runPDFEdit(
                            url: url,
                            operation: editOperation,
                            pageRangeSpec: pageRangeText,
                            splitEvery: splitEveryPages,
                            rotateDegrees: rotateDegrees
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.state.isBusy || editPDFURL == nil)
            }
        }
    }

    // MARK: - PDF <-> Images

    private var pdfImagesCards: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: strings.pdfToImagesSection) {
                dropZone(hint: exportPDFURL?.lastPathComponent ?? strings.dropHintPDF, allowedExtensions: ["pdf"]) { dropped in
                    if let first = dropped.first { exportPDFURL = first }
                }

                HStack {
                    if let url = exportPDFURL {
                        Text("\(url.lastPathComponent) (\(service.pageCount(for: url) ?? 0)p)")
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(strings.addFilesButton) {
                        pickFiles(types: [.pdf], multiple: false) { if let f = $0.first { exportPDFURL = f } }
                    }
                }

                Divider()

                SettingsRow(symbol: "photo", title: strings.imageFormatLabel) {
                    Picker("", selection: $exportFormat) {
                        ForEach(PDFExportImageFormat.allCases) { fmt in
                            Text(fmt.label).tag(fmt)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }

                SettingsRow(symbol: "sparkles", title: strings.dpiLabel) {
                    Picker("", selection: $exportDPI) {
                        Text("150 DPI").tag(150)
                        Text("300 DPI").tag(300)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }

                SettingsRow(symbol: "number", title: strings.pageRangeLabel) {
                    TextField(strings.pageRangePlaceholder, text: $exportPageRange)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 230)
                }

                HStack {
                    Spacer()
                    Button(strings.exportImagesButton) {
                        if let url = exportPDFURL {
                            service.exportPDFToImages(
                                url: url,
                                pageRangeSpec: exportPageRange,
                                format: exportFormat,
                                dpi: exportDPI
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.state.isBusy || exportPDFURL == nil)
                }
            }

            SettingsCard(title: strings.imagesToPDFSection) {
                dropZone(hint: strings.dropHintFiles, allowedExtensions: PDFFileToolsSupport.imageExtensions) { dropped in
                    appendUnique(dropped, to: &imageToPDFURLs)
                }

                if !imageToPDFURLs.isEmpty {
                    Text(imageToPDFURLs.map(\.lastPathComponent).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack {
                    Button(strings.addFilesButton) {
                        pickFiles(types: [.image], multiple: true) { appendUnique($0, to: &imageToPDFURLs) }
                    }
                    if !imageToPDFURLs.isEmpty {
                        Button(strings.clearListButton) { imageToPDFURLs.removeAll() }
                    }
                    Spacer()
                    Button(strings.createPDFFromImagesButton) {
                        service.createPDFFromImages(urls: imageToPDFURLs)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.state.isBusy || imageToPDFURLs.isEmpty)
                }
            }
        }
    }

    // MARK: - Universal File Converter

    private var fileConverterCard: some View {
        let availableTargets = PDFFileToolsSupport.commonTargets(for: convertURLs)
        let showsQuality = (targetFormat == .jpeg || targetFormat == .heic)

        return SettingsCard(title: strings.converterSection) {
            dropZone(hint: strings.dropHintFiles, allowedExtensions: nil) { dropped in
                let supported = dropped.filter { PDFFileToolsSupport.detectCategory(forExtension: $0.pathExtension) != nil }
                appendUnique(supported, to: &convertURLs)
                syncSelectedTargetFormat()
            }

            if !convertURLs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(convertURLs.enumerated()), id: \.element.path) { idx, url in
                        HStack(spacing: 8) {
                            Image(systemName: "doc")
                                .foregroundStyle(Color.accentColor)
                            Text(url.lastPathComponent)
                                .font(.callout)
                                .lineLimit(1)
                            Text(url.pathExtension.uppercased())
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                            Spacer()
                            Button {
                                convertURLs.remove(at: idx)
                                syncSelectedTargetFormat()
                            } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Divider()

            SettingsRow(symbol: "arrow.triangle.2.circlepath", title: strings.targetFormatLabel) {
                Picker("", selection: $targetFormat) {
                    ForEach(availableTargets.isEmpty ? [.pdf, .png, .jpeg, .docx, .json] : availableTargets) { fmt in
                        Text(fmt.displayLabel).tag(fmt)
                    }
                }
                .frame(width: 150)
                .disabled(availableTargets.isEmpty)
            }

            if showsQuality {
                SettingsRow(symbol: "slider.horizontal.3", title: strings.qualityLabel) {
                    HStack(spacing: 8) {
                        Slider(value: $imageQuality, in: 0.5...1.0, step: 0.05)
                            .frame(width: 140)
                        Text("\(Int((imageQuality * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 36, alignment: .trailing)
                    }
                }
            }

            HStack {
                Button(strings.addFilesButton) {
                    pickFiles(types: [], multiple: true) { picked in
                        let supported = picked.filter { PDFFileToolsSupport.detectCategory(forExtension: $0.pathExtension) != nil }
                        appendUnique(supported, to: &convertURLs)
                        syncSelectedTargetFormat()
                    }
                }
                if !convertURLs.isEmpty {
                    Button(strings.clearListButton) {
                        convertURLs.removeAll()
                    }
                }
                Spacer()
                if service.state.isBusy {
                    Button(strings.cancelButton) { service.cancel() }
                }
                Button(strings.convertButton) {
                    service.convertFiles(urls: convertURLs, targetFormat: targetFormat, imageQuality: imageQuality)
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.state.isBusy || convertURLs.isEmpty || availableTargets.isEmpty)
            }
        }
    }

    // MARK: - Status & Recent Outputs

    @ViewBuilder
    private var statusBanner: some View {
        switch service.state {
        case .idle:
            EmptyView()
        case let .working(label, progress):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(label).font(.caption.weight(.medium))
                    Spacer()
                    Button(strings.cancelButton) { service.cancel() }
                        .controlSize(.small)
                }
                if let progress {
                    ProgressView(value: progress)
                }
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case let .finished(summary, paths):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(summary).font(.caption.weight(.medium))
                Spacer()
                if let first = paths.first {
                    Button(strings.revealButton) {
                        service.revealInFinder(path: first)
                    }
                    .controlSize(.small)

                    if AppFeature.tailscaleQuick.isAvailable {
                        Button(strings.shareTailscaleButton) {
                            shareOutputViaTailscale(path: first)
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case let .failed(reason):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var recentCard: some View {
        SettingsCard(title: strings.recentSection) {
            if service.recentOutputs.isEmpty {
                Text(strings.emptyRecent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(service.recentOutputs) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "doc.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(item.title)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        Button(strings.revealButton) {
                            service.revealInFinder(path: item.path)
                        }
                        .controlSize(.small)
                        if AppFeature.tailscaleQuick.isAvailable {
                            Button(strings.shareTailscaleButton) {
                                shareOutputViaTailscale(path: item.path)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func dropZone(hint: String,
                          allowedExtensions: Set<String>?,
                          onDropURLs: @escaping ([URL]) -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.doc")
                .foregroundStyle(.secondary)
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(Color.secondary.opacity(0.4))
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let lock = NSLock()
            var collected: [URL] = []
            let group = DispatchGroup()
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    defer { group.leave() }
                    guard let url, url.isFileURL else { return }
                    if let allowed = allowedExtensions,
                       !allowed.contains(url.pathExtension.lowercased()) {
                        return
                    }
                    lock.lock()
                    collected.append(url)
                    lock.unlock()
                }
            }
            group.notify(queue: .main) {
                if !collected.isEmpty {
                    onDropURLs(collected)
                }
            }
            return true
        }
    }

    private func pickFiles(types: [UTType], multiple: Bool, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = multiple
        if !types.isEmpty {
            panel.allowedContentTypes = types
        }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            completion(panel.urls)
        }
    }

    private func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: service.outputDirectory)
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            service.outputDirectory = url.path
        }
    }

    private func appendUnique(_ urls: [URL], to list: inout [URL]) {
        for url in urls where !list.contains(where: { $0.path == url.path }) {
            list.append(url)
        }
    }

    private func syncSelectedTargetFormat() {
        let targets = PDFFileToolsSupport.commonTargets(for: convertURLs)
        if !targets.isEmpty && !targets.contains(targetFormat) {
            targetFormat = targets[0]
        }
    }

    private func shareOutputViaTailscale(path: String) {
        TailscaleFileShareService.shared.shareFile(
            url: URL(fileURLWithPath: path),
            scope: TailscaleShareScope.sanitized(UserDefaults.standard.string(forKey: DefaultsKey.tailscaleShareDefaultScope)),
            ttl: TailscaleShareTTL.sanitized(UserDefaults.standard.integer(forKey: DefaultsKey.tailscaleShareDefaultTTLMinutes)),
            oneTimeOnly: false
        )
        SettingsRouter.shared.request(FeatureSettingsDestination(.tailscaleQuick))
    }
}
