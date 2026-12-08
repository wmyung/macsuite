// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFFileToolsSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = PDFFileToolsService.shared

    @State private var activeTab: PDFFileToolTab = .visualEditPDF

    // Visual Page-by-Page PDF Editor state
    @State private var visualDeck = PDFPageDeck()
    @State private var draggingPageID: UUID?

    // Chapter Split incoming PDF state
    @State private var chapterSplitExternalURL: URL?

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
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112), spacing: 6)],
                        spacing: 6
                    ) {
                        tabPill(.archiveManager, title: strings.tabArchiveManager, symbol: "archivebox.fill")
                        tabPill(.visualEditPDF, title: strings.tabVisualEditPDF, symbol: "rectangle.grid.2x2")
                        tabPill(.chapterSplitPDF, title: strings.tabChapterSplitPDF, symbol: "book.pages")
                        tabPill(.mergePDF, title: strings.tabMergePDF, symbol: "doc.on.doc")
                        tabPill(.splitEditPDF, title: strings.tabSplitEditPDF, symbol: "scissors")
                        tabPill(.pdfImages, title: strings.tabPDFImages, symbol: "photo.on.rectangle")
                        tabPill(.fileConverter, title: strings.tabFileConverter, symbol: "arrow.triangle.2.circlepath")
                    }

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
                case .visualEditPDF:
                    visualEditPDFCard
                case .chapterSplitPDF:
                    PDFChapterSplitView(
                        externalPDFURL: chapterSplitExternalURL,
                        onClearExternalURL: { chapterSplitExternalURL = nil }
                    )
                case .mergePDF:
                    mergePDFCard
                case .splitEditPDF:
                    splitEditPDFCard
                case .pdfImages:
                    pdfImagesCards
                case .fileConverter:
                    fileConverterCard
                case .archiveManager:
                    ArchiveManagerView(
                        strings: strings,
                        onShareTailscale: { shareOutputViaTailscale(path: $0) }
                    )
                }

                if activeTab != .archiveManager {
                    statusBanner
                    recentCard
                }

                Text(strings.ffmpegNotice)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear {
            service.refreshTools()
            applyPendingLaunchRequest()
        }
        .onChange(of: service.pendingLaunchRequest?.id) { _, _ in
            applyPendingLaunchRequest()
        }
    }

    private func applyPendingLaunchRequest() {
        guard let req = service.pendingLaunchRequest else { return }
        service.pendingLaunchRequest = nil
        activeTab = req.tab
        switch req.tab {
        case .visualEditPDF:
            let pdfs = req.urls.filter { $0.pathExtension.lowercased() == "pdf" }
            if !pdfs.isEmpty { loadVisualPDFs(pdfs, replace: true) }
        case .chapterSplitPDF:
            if let pdf = req.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) {
                chapterSplitExternalURL = pdf
            }
        case .mergePDF:
            let pdfs = req.urls.filter { $0.pathExtension.lowercased() == "pdf" }
            if !pdfs.isEmpty { mergeURLs = pdfs }
        case .splitEditPDF:
            if let pdf = req.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) {
                editPDFURL = pdf
            }
            if let op = req.editOperation { editOperation = op }
        case .pdfImages:
            let pdfs = req.urls.filter { $0.pathExtension.lowercased() == "pdf" }
            let images = req.urls.filter { PDFFileToolsSupport.imageExtensions.contains($0.pathExtension.lowercased()) }
            if let pdf = pdfs.first {
                exportPDFURL = pdf
            } else if !images.isEmpty {
                imageToPDFURLs = images
            }
        case .fileConverter:
            let supported = req.urls.filter { PDFFileToolsSupport.detectCategory(forExtension: $0.pathExtension) != nil }
            if !supported.isEmpty {
                convertURLs = supported
                syncSelectedTargetFormat()
            }
        case .archiveManager:
            if ArchiveManagerService.shared.pendingStageRequest == nil, !req.urls.isEmpty {
                let kind: ArchiveManagerService.ArchiveLaunchRequest.Kind =
                    (req.urls.count == 1 && ArchiveExtensions.isArchiveURL(req.urls[0])) ? .preview : .compress
                ArchiveManagerService.shared.pendingStageRequest = .init(kind: kind, urls: req.urls)
            }
        }
    }

    private func tabPill(_ tab: PDFFileToolTab, title: String, symbol: String) -> some View {
        let selected = activeTab == tab
        return Button {
            activeTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.secondary.opacity(0.10))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Visual Page-by-Page PDF Editor

    private var visualEditPDFCard: some View {
        let isKo = l10n.language == .ko
        let showSourceBadge = visualDeck.sourceFileCount > 1
        let hasSelection = !visualDeck.selectedIDs.isEmpty
        return SettingsCard(title: strings.tabVisualEditPDF) {
            if visualDeck.isEmpty {
                dropZone(hint: strings.visualEmptyHint, allowedExtensions: ["pdf"]) { dropped in
                    loadVisualPDFs(dropped, replace: true)
                }
                HStack {
                    Button(strings.visualOpenButton) {
                        pickFiles(types: [.pdf], multiple: true) { loadVisualPDFs($0, replace: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
            } else {
                // Top toolbar: file loading, Undo/Redo, Reverse, and summary
                HStack(spacing: 6) {
                    Button(strings.visualOpenButton) {
                        pickFiles(types: [.pdf], multiple: false) { loadVisualPDFs($0, replace: true) }
                    }
                    .controlSize(.small)

                    Button(strings.visualAppendButton) {
                        pickFiles(types: [.pdf], multiple: true) { loadVisualPDFs($0, replace: false) }
                    }
                    .controlSize(.small)

                    Button {
                        _ = visualDeck.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .controlSize(.small)
                    .disabled(!visualDeck.canUndo)
                    .help(strings.visualUndoButton)

                    Button {
                        _ = visualDeck.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .controlSize(.small)
                    .disabled(!visualDeck.canRedo)
                    .help(strings.visualRedoButton)

                    Button(strings.visualReverseButton) {
                        visualDeck.reverseOrder()
                    }
                    .controlSize(.small)
                    .disabled(visualDeck.count < 2)

                    Spacer()

                    Text(isKo
                         ? "총 \(visualDeck.count)쪽" + (visualDeck.hasEdits ? " · 편집됨" : "")
                         : "\(visualDeck.count) pages" + (visualDeck.hasEdits ? " · edited" : ""))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Button(strings.clearListButton) {
                        visualDeck.clear()
                    }
                    .controlSize(.small)
                }

                // Multi-selection bar
                HStack(spacing: 6) {
                    Button(visualDeck.selectedIDs.count == visualDeck.count
                           ? strings.visualClearSelectionButton
                           : strings.visualSelectAllButton) {
                        if visualDeck.selectedIDs.count == visualDeck.count {
                            visualDeck.clearSelection()
                        } else {
                            visualDeck.selectAll()
                        }
                    }
                    .controlSize(.small)

                    if hasSelection {
                        Text(isKo
                             ? "\(visualDeck.selectedIDs.count)쪽 선택됨"
                             : "\(visualDeck.selectedIDs.count) selected")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)

                        Button(strings.visualRotateSelectedButton) {
                            visualDeck.rotate(ids: visualDeck.selectedIDs, by: 90)
                        }
                        .controlSize(.small)

                        Button(strings.visualDeleteSelectedButton) {
                            _ = visualDeck.delete(ids: visualDeck.selectedIDs)
                        }
                        .controlSize(.small)
                        .disabled(visualDeck.selectedIDs.count >= visualDeck.count)

                        Button(strings.visualExtractSelectedButton) {
                            let stem = visualDeck.primarySourceURL?.deletingPathExtension().lastPathComponent ?? "pages"
                            service.exportVisualDeck(pages: visualDeck.selectedPagesInOrder, stem: "\(stem)_selected")
                        }
                        .controlSize(.small)
                        .disabled(service.state.isBusy)
                    }

                    Spacer()

                    Button(strings.visualSaveButton) {
                        let stem = visualDeck.primarySourceURL?.deletingPathExtension().lastPathComponent ?? "document"
                        service.exportVisualDeck(pages: visualDeck.pages, stem: stem)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.state.isBusy || visualDeck.isEmpty)
                }

                Divider()

                Text(isKo
                     ? "카드를 드래그해 페이지 순서를 바꾸거나, 클릭해 여러 페이지를 선택·회전·복제·삭제하세요. 다른 PDF 파일을 그리드에 끌어다 놓으면 뒤에 페이지가 추가됩니다."
                     : "Drag cards to reorder pages, click to select multiple pages, or use card controls to rotate, duplicate, and delete. Drop more PDFs onto the grid to append pages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                let columns = [GridItem(.adaptive(minimum: 132, maximum: 164), spacing: 12)]
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Array(visualDeck.pages.enumerated()), id: \.element.id) { index, item in
                        PDFVisualThumbnailCard(
                            item: item,
                            displayIndex: index + 1,
                            totalCount: visualDeck.count,
                            isSelected: visualDeck.selectedIDs.contains(item.id),
                            showSourceFile: showSourceBadge,
                            onToggleSelect: { visualDeck.toggleSelection(id: item.id) },
                            onMoveLeft: { visualDeck.moveLeft(id: item.id) },
                            onMoveRight: { visualDeck.moveRight(id: item.id) },
                            onRotate: { visualDeck.rotate(ids: [item.id], by: 90) },
                            onDuplicate: { visualDeck.duplicate(id: item.id) },
                            onDelete: { _ = visualDeck.delete(ids: [item.id]) }
                        )
                        .onDrag {
                            draggingPageID = item.id
                            return NSItemProvider(object: item.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: PDFPageReorderDropDelegate(
                            targetID: item.id,
                            draggingID: $draggingPageID,
                            onMove: { fromID, toID in
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    visualDeck.move(fromID: fromID, toID: toID)
                                }
                            }
                        ))
                    }
                }
                .padding(.vertical, 4)
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    let lock = NSLock()
                    var collected: [URL] = []
                    let group = DispatchGroup()
                    for provider in providers {
                        group.enter()
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            defer { group.leave() }
                            guard let url, url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return }
                            lock.lock()
                            collected.append(url)
                            lock.unlock()
                        }
                    }
                    group.notify(queue: .main) {
                        if !collected.isEmpty {
                            loadVisualPDFs(collected, replace: false)
                        }
                    }
                    return true
                }
            }
        }
    }

    private func loadVisualPDFs(_ urls: [URL], replace: Bool) {
        var didReplace = false
        for url in urls {
            guard let count = service.pageCount(for: url), count > 0 else { continue }
            if replace && !didReplace {
                visualDeck.load(url: url, pageCount: count)
                didReplace = true
            } else {
                visualDeck.append(url: url, pageCount: count)
            }
        }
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

            Text(l10n.language == .ko
                 ? "지원 형식: 문서(HWP·HWPX·DOCX·DOC·RTF·HTML·TXT·MD → PDF/DOCX/RTF/HTML/TXT/MD), 이미지(PNG/JPG/HEIC/TIFF/BMP/WEBP → PDF 등), 데이터(CSV/TSV/JSON/PLIST), 미디어(ffmpeg 설치 시 MP4/MOV/MP3/M4A/WAV/FLAC)."
                 : "Supported: Documents (HWP, HWPX, DOCX, DOC, RTF, HTML, TXT, MD -> PDF/DOCX/RTF/HTML/TXT/MD), Images, Data (CSV/TSV/JSON/PLIST), and Media (with ffmpeg).")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
                    if let progress {
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Button(strings.cancelButton) { service.cancel() }
                        .controlSize(.small)
                }
                if let progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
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
        SettingsRouter.shared.request(FeatureSettingsDestination(.tailscaleFileShare))
    }
}

private struct PDFPageReorderDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggingID: UUID?
    let onMove: (UUID, UUID) -> Void

    func dropEntered(info: DropInfo) {
        guard let sourceID = draggingID, sourceID != targetID else { return }
        onMove(sourceID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

private struct PDFVisualThumbnailCard: View {
    let item: PDFVisualPageItem
    let displayIndex: Int
    let totalCount: Int
    let isSelected: Bool
    let showSourceFile: Bool
    let onToggleSelect: () -> Void
    let onMoveLeft: () -> Void
    let onMoveRight: () -> Void
    let onRotate: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white)
                    .frame(height: 152)
                    .overlay {
                        if let thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .scaledToFit()
                                .rotationEffect(.degrees(Double(item.rotationDelta)))
                                .padding(6)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                                    lineWidth: isSelected ? 2.5 : 1)
                    )

                HStack(spacing: 4) {
                    Text("\(displayIndex)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(isSelected ? Color.accentColor : Color.black.opacity(0.68), in: Capsule())
                    if item.rotationDelta != 0 {
                        Text("\(item.rotationDelta)°")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.85), in: Capsule())
                    }
                }
                .padding(5)
            }
            .contentShape(Rectangle())
            .onTapGesture { onToggleSelect() }

            if showSourceFile {
                Text("\(item.sourceFileName) · p\(item.sourcePageIndex + 1)")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 4) {
                Button(action: onMoveLeft) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .disabled(displayIndex <= 1)

                Button(action: onMoveRight) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .disabled(displayIndex >= totalCount)

                Spacer(minLength: 2)

                Button(action: onRotate) {
                    Image(systemName: "rotate.right").font(.system(size: 10))
                }
                .buttonStyle(.borderless)

                Button(action: onDuplicate) {
                    Image(systemName: "plus.square.on.square").font(.system(size: 10))
                }
                .buttonStyle(.borderless)

                Button(action: onDelete) {
                    Image(systemName: "trash").font(.system(size: 10))
                        .foregroundStyle(totalCount > 1 ? Color.red : Color.secondary)
                }
                .buttonStyle(.borderless)
                .disabled(totalCount <= 1)
            }
            .padding(.horizontal, 2)
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
        )
        .onAppear {
            PDFFileToolsService.shared.loadThumbnail(for: item.sourceURL, pageIndex: item.sourcePageIndex) { img in
                thumbnail = img
            }
        }
        .onChange(of: item.sourceURL) { _, _ in
            PDFFileToolsService.shared.loadThumbnail(for: item.sourceURL, pageIndex: item.sourcePageIndex) { img in
                thumbnail = img
            }
        }
    }
}
