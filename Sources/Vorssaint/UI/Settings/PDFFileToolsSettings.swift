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
    @State private var editOriginURL: URL?
    @State private var editOperation: PDFEditOperation = .extract
    @State private var pageRangeText = ""
    @State private var splitEveryPages = 1
    @State private var rotateDegrees = 90

    // PDF <-> Images state
    @State private var exportPDFURL: URL?
    @State private var exportOriginURL: URL?
    @State private var exportPageRange = ""
    @State private var exportFormat: PDFExportImageFormat = .png
    @State private var exportDPI = 150
    @State private var imageToPDFURLs: [URL] = []

    // Universal File Converter state
    @State private var convertURLs: [URL] = []
    @State private var targetFormat: FileConversionFormat = .pdf
    @State private var imageQuality: Double = 0.88

    private var strings: PDFFileToolsStrings { FeatureStrings.pdfFileTools(l10n.language) }
    private var pdfOrConvertibleExtensions: Set<String> {
        PDFFileToolsSupport.pdfConvertibleExtensions.union(["pdf"])
    }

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
                        caption: service.savesAlongsideSource
                            ? (l10n.language == .ko ? "원본 파일과 같은 폴더 (기본)" : "Same folder as original file (default)")
                            : (service.outputDirectory as NSString).abbreviatingWithTildeInPath
                    ) {
                        HStack(spacing: 6) {
                            if !service.savesAlongsideSource {
                                Button(l10n.language == .ko ? "원본 폴더 사용" : "Use Source Folder") {
                                    service.resetOutputDirectoryToSource()
                                }
                                Button(strings.openFolderButton) { service.openOutputFolder() }
                            }
                            Button(service.savesAlongsideSource
                                   ? (l10n.language == .ko ? "다른 폴더 지정…" : "Choose Folder…")
                                   : strings.chooseFolderButton) {
                                chooseOutputFolder()
                            }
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
                    documentEnginesCard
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
            let eligible = req.urls.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
            if !eligible.isEmpty { loadVisualPDFs(eligible, replace: true) }
        case .chapterSplitPDF:
            if let file = req.urls.first(where: { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }) {
                chapterSplitExternalURL = file
            }
        case .mergePDF:
            let eligible = req.urls.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
            if !eligible.isEmpty { mergeURLs = eligible }
        case .splitEditPDF:
            if let file = req.urls.first(where: { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }) {
                loadSingleEditInput(file)
            }
            if let op = req.editOperation { editOperation = op }
        case .pdfImages:
            let pdfs = req.urls.filter { $0.pathExtension.lowercased() == "pdf" }
            let images = req.urls.filter { PDFFileToolsSupport.imageExtensions.contains($0.pathExtension.lowercased()) }
            if let pdf = pdfs.first {
                loadSingleExportInput(pdf)
            } else if !images.isEmpty {
                imageToPDFURLs = images
            } else if let convertible = req.urls.first(where: { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }) {
                loadSingleExportInput(convertible)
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
                dropZone(
                    hint: isKo
                        ? "PDF 또는 HWP·HWPX·DOCX·PPTX·XLSX·이미지 등 PDF로 변환 가능한 파일을 끌어다 놓으세요"
                        : "Drop PDF, HWP, HWPX, DOCX, PPTX, XLSX, HTML, Markdown, or image files here",
                    allowedExtensions: pdfOrConvertibleExtensions
                ) { dropped in
                    loadVisualPDFs(dropped, replace: true)
                }
                HStack {
                    Button(strings.visualOpenButton) {
                        pickFiles(types: [], multiple: true) { picked in
                            let eligible = picked.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
                            loadVisualPDFs(eligible, replace: true)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.state.isBusy)
                    Spacer()
                }
            } else {
                // Top toolbar: file loading, Undo/Redo, Reverse, and summary
                HStack(spacing: 6) {
                    Button(strings.visualOpenButton) {
                        pickFiles(types: [], multiple: true) { picked in
                            let eligible = picked.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
                            loadVisualPDFs(eligible, replace: true)
                        }
                    }
                    .controlSize(.small)
                    .disabled(service.state.isBusy)

                    Button(strings.visualAppendButton) {
                        pickFiles(types: [], multiple: true) { picked in
                            let eligible = picked.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
                            loadVisualPDFs(eligible, replace: false)
                        }
                    }
                    .controlSize(.small)
                    .disabled(service.state.isBusy)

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
                            let stem = (visualDeck.primaryOriginURL ?? visualDeck.primarySourceURL)?
                                .deletingPathExtension().lastPathComponent ?? "pages"
                            service.exportVisualDeck(
                                pages: visualDeck.selectedPagesInOrder,
                                stem: "\(stem)_selected",
                                originURL: visualDeck.primaryOriginURL
                            )
                        }
                        .controlSize(.small)
                        .disabled(service.state.isBusy)
                    }

                    Spacer()

                    Button(strings.visualSaveButton) {
                        let stem = (visualDeck.primaryOriginURL ?? visualDeck.primarySourceURL)?
                            .deletingPathExtension().lastPathComponent ?? "document"
                        service.exportVisualDeck(
                            pages: visualDeck.pages,
                            stem: stem,
                            originURL: visualDeck.primaryOriginURL
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.state.isBusy || visualDeck.isEmpty)
                }

                Divider()

                Text(isKo
                     ? "카드를 드래그해 페이지 순서를 바꾸거나, 클릭해 여러 페이지를 선택·회전·복제·삭제하세요. 다른 PDF·HWP·DOCX·이미지 등 PDF 변환 가능 파일을 그리드에 끌어다 놓으면 자동으로 변환해 뒤에 페이지가 추가됩니다."
                     : "Drag cards to reorder pages, click to select multiple pages, or use card controls to rotate, duplicate, and delete. Drop more PDFs or PDF-convertible files (HWP, DOCX, images…) onto the grid to convert and append pages.")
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
                            guard let url, url.isFileURL,
                                  PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: url.pathExtension) else { return }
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
        let eligible = urls.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
        guard !eligible.isEmpty else { return }
        service.prepareFilesAsPDFs(eligible) { result in
            switch result {
            case .failure(let err):
                QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: err.localizedDescription)
            case .success(let prepared):
                var didReplace = false
                for item in prepared {
                    if replace && !didReplace {
                        visualDeck.load(
                            url: item.pdfURL,
                            pageCount: item.pageCount,
                            displayName: item.originalURL.lastPathComponent,
                            originURL: item.originalURL
                        )
                        didReplace = true
                    } else {
                        visualDeck.append(
                            url: item.pdfURL,
                            pageCount: item.pageCount,
                            displayName: item.originalURL.lastPathComponent,
                            originURL: item.originalURL
                        )
                    }
                }
            }
        }
    }

    private func loadSingleEditInput(_ url: URL) {
        guard PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: url.pathExtension) else { return }
        service.prepareFilesAsPDFs([url]) { result in
            switch result {
            case .failure(let err):
                QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: err.localizedDescription)
            case .success(let prepared):
                guard let first = prepared.first else { return }
                editPDFURL = first.pdfURL
                editOriginURL = first.originalURL
            }
        }
    }

    private func loadSingleExportInput(_ url: URL) {
        guard PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: url.pathExtension) else { return }
        service.prepareFilesAsPDFs([url]) { result in
            switch result {
            case .failure(let err):
                QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: err.localizedDescription)
            case .success(let prepared):
                guard let first = prepared.first else { return }
                exportPDFURL = first.pdfURL
                exportOriginURL = first.originalURL
            }
        }
    }

    // MARK: - Merge PDF

    private var mergePDFCard: some View {
        let isKo = l10n.language == .ko
        return SettingsCard(title: strings.tabMergePDF) {
            dropZone(
                hint: isKo
                    ? "합칠 PDF 또는 HWP·HWPX·DOCX·PPTX·XLSX·이미지 등 PDF 변환 가능 파일을 끌어다 놓으세요"
                    : "Drop PDFs or any PDF-convertible files (HWP, HWPX, DOCX, PPTX, XLSX, images…) to merge",
                allowedExtensions: pdfOrConvertibleExtensions
            ) { dropped in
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
                            if url.pathExtension.lowercased() == "pdf" {
                                if let count = service.pageCount(for: url) {
                                    Text("(\(count)p)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Text("\(url.pathExtension.uppercased()) → PDF")
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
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
                    pickFiles(types: [], multiple: true) { picked in
                        let eligible = picked.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
                        appendUnique(eligible, to: &mergeURLs)
                    }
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
        let isKo = l10n.language == .ko
        let displayName = (editOriginURL ?? editPDFURL)?.lastPathComponent
        return SettingsCard(title: strings.tabSplitEditPDF) {
            dropZone(
                hint: displayName ?? (isKo
                    ? "PDF 또는 HWP·HWPX·DOCX·PPTX·XLSX·이미지 등 PDF 변환 가능 파일을 끌어다 놓으세요"
                    : "Drop a PDF or any PDF-convertible file (HWP, DOCX, PPTX, images…) here"),
                allowedExtensions: pdfOrConvertibleExtensions
            ) { dropped in
                if let first = dropped.first { loadSingleEditInput(first) }
            }

            HStack {
                if let url = editPDFURL {
                    let count = service.pageCount(for: url) ?? 0
                    Label("\((editOriginURL ?? url).lastPathComponent) (\(count)p)", systemImage: "doc.richtext")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                Spacer()
                Button(strings.addFilesButton) {
                    pickFiles(types: [], multiple: false) { picked in
                        if let f = picked.first(where: { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }) {
                            loadSingleEditInput(f)
                        }
                    }
                }
                .disabled(service.state.isBusy)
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
                            rotateDegrees: rotateDegrees,
                            originURL: editOriginURL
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
        let isKo = l10n.language == .ko
        let exportDisplayName = (exportOriginURL ?? exportPDFURL)?.lastPathComponent
        return VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: strings.pdfToImagesSection) {
                dropZone(
                    hint: exportDisplayName ?? (isKo
                        ? "PDF 또는 HWP·HWPX·DOCX·PPTX·XLSX 등 PDF 변환 가능 파일을 끌어다 놓으세요"
                        : "Drop a PDF or PDF-convertible file (HWP, DOCX, PPTX…) here"),
                    allowedExtensions: pdfOrConvertibleExtensions
                ) { dropped in
                    if let first = dropped.first { loadSingleExportInput(first) }
                }

                HStack {
                    if let url = exportPDFURL {
                        Text("\((exportOriginURL ?? url).lastPathComponent) (\(service.pageCount(for: url) ?? 0)p)")
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(strings.addFilesButton) {
                        pickFiles(types: [], multiple: false) { picked in
                            if let f = picked.first(where: { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }) {
                                loadSingleExportInput(f)
                            }
                        }
                    }
                    .disabled(service.state.isBusy)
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
                                dpi: exportDPI,
                                originURL: exportOriginURL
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
        let isKo = l10n.language == .ko
        let availableTargets = PDFFileToolsSupport.commonTargets(for: convertURLs)
        let showsQuality = (targetFormat == .jpeg || targetFormat == .heic)
        let plannedRoute = service.plannedDocumentRoute(for: convertURLs, target: targetFormat)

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
                    ForEach(availableTargets.isEmpty ? [.pdf, .docx, .hwpx, .png, .jpeg, .json] : availableTargets) { fmt in
                        Text(fmt.displayLabel).tag(fmt)
                    }
                }
                .frame(width: 150)
                .disabled(availableTargets.isEmpty)
            }

            if let route = plannedRoute {
                let willAutoInstall = !route.isSupported && route.canAutoInstallRecommendedEngine(with: service.documentEngines)
                HStack(spacing: 8) {
                    let badgeColor: Color = {
                        if willAutoInstall { return .accentColor }
                        if !route.isSupported { return .orange }
                        switch route.fidelity {
                        case .high: return .green
                        case .standard: return .blue
                        case .basic: return .orange
                        }
                    }()
                    Image(systemName: route.isSupported ? "cpu" : (willAutoInstall ? "arrow.down.circle.fill" : "exclamationmark.triangle.fill"))
                        .font(.caption)
                        .foregroundStyle(badgeColor)
                    if route.isSupported {
                        Text(isKo
                             ? "사용 엔진: \(route.engineSummary) · \(route.fidelity.label(isKo: true))"
                             : "Engine: \(route.engineSummary) · \(route.fidelity.label(isKo: false))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if willAutoInstall, let rec = route.recommendedEngine {
                        Text(isKo
                             ? "변환 시 인쇄 모양·표·서식 보존을 위해 \(rec.shortLabel) 엔진을 자동 설치합니다 (최초 1회)."
                             : "Will auto-install \(rec.shortLabel) once before converting to preserve exact print layout.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let reason = route.unsupportedMessage(isKo: isKo) {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let rec = route.recommendedEngine {
                        if rec == .rhwp && !service.documentEngines.hasRhwp {
                            Button(isKo ? "rhwp 미리 설치" : "Install rhwp") {
                                service.installRhwpEngine()
                            }
                            .controlSize(.mini)
                            .disabled(service.isInstallingEngine || service.state.isBusy)
                        } else if rec == .libreOffice && !service.documentEngines.hasLibreOffice {
                            Button(isKo ? "LibreOffice 미리 설치" : "Install LibreOffice") {
                                service.installLibreOfficeEngine()
                            }
                            .controlSize(.mini)
                            .disabled(service.isInstallingEngine || service.state.isBusy)
                        } else if rec == .pdf2docx && !service.documentEngines.hasPdf2Docx && service.documentEngines.canInstallPdf2Docx {
                            Button(isKo ? "pdf2docx 미리 설치" : "Install pdf2docx") {
                                service.installPdf2DocxEngine()
                            }
                            .controlSize(.mini)
                            .disabled(service.isInstallingEngine || service.state.isBusy)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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

            let routeBlocked: Bool = {
                guard let route = plannedRoute else { return false }
                return !route.isSupported && !route.canAutoInstallRecommendedEngine(with: service.documentEngines)
            }()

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
                .disabled(service.state.isBusy || service.isInstallingEngine || convertURLs.isEmpty || availableTargets.isEmpty || routeBlocked)
            }

            Text(isKo
                 ? "지원 형식: 문서(HWP·HWPX·PDF·DOCX·DOC·ODT·RTF·PPTX·XLSX·HTML·MD·TXT 상호 변환 — 서식·표·이미지 보존), 이미지(PNG/JPG/HEIC/TIFF/BMP/WEBP → PDF 등), 데이터(CSV/TSV/JSON/PLIST), 미디어(ffmpeg 설치 시)."
                 : "Supported: Documents (HWP, HWPX, PDF, DOCX, DOC, ODT, RTF, PPTX, XLSX, HTML, MD, TXT with layout-preserving engines), Images, Data (CSV/TSV/JSON/PLIST), and Media (with ffmpeg).")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var documentEnginesCard: some View {
        let isKo = l10n.language == .ko
        let engines = service.documentEngines

        return SettingsCard(title: strings.converterEnginesSection) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(isKo
                         ? "파일 형식에 가장 적합한 고품질 로컬 엔진을 자동으로 선택합니다. 외부 오픈소스 엔진은 원본 배포처에서 각 라이선스(MIT·MPL-2.0·GPL)에 따라 직접 설치·실행되며 파일은 외부로 업로드되지 않습니다."
                         : "Automatically routes each file to the highest-fidelity local engine. Optional open-source engines are installed directly from upstream under their own licenses (MIT, MPL-2.0, GPL); nothing is ever uploaded.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(isKo ? "새로고침" : "Refresh") {
                        service.refreshTools()
                    }
                    .controlSize(.small)
                    .disabled(service.isInstallingEngine)
                }

                Divider()

                engineRow(
                    title: "rhwp v\(RhwpReleaseSpec.version) (MIT)",
                    subtitle: DocumentConversionEngine.rhwp.roleSummary(isKo: isKo),
                    installed: engines.hasRhwp,
                    badgeText: engines.hasRhwp ? (isKo ? "준비됨" : "Ready") : (isKo ? "미설치" : "Not installed")
                ) {
                    if engines.hasRhwp {
                        if service.hasManagedRhwp {
                            Button(isKo ? "제거" : "Remove") {
                                service.removeRhwpEngine()
                            }
                            .controlSize(.mini)
                            .disabled(service.isInstallingEngine || service.state.isBusy)
                        }
                    } else {
                        Button(isKo ? "원클릭 설치 (\(RhwpReleaseSpec.approximateSizeLabel))" : "Install (\(RhwpReleaseSpec.approximateSizeLabel))") {
                            service.installRhwpEngine()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.borderedProminent)
                        .disabled(service.isInstallingEngine || service.state.isBusy)
                    }
                }

                engineRow(
                    title: engines.hasLibreOfficeH2Orestart ? "LibreOffice + H2Orestart (MPL-2.0)" : "LibreOffice \(LibreOfficeReleaseSpec.version) (MPL-2.0)",
                    subtitle: DocumentConversionEngine.libreOffice.roleSummary(isKo: isKo),
                    installed: engines.hasLibreOffice,
                    badgeText: engines.hasLibreOffice ? (isKo ? "준비됨" : "Ready") : (isKo ? "미설치" : "Not installed")
                ) {
                    if engines.hasLibreOffice {
                        if service.hasManagedLibreOffice {
                            Button(isKo ? "제거" : "Remove") {
                                service.removeLibreOfficeEngine()
                            }
                            .controlSize(.mini)
                            .disabled(service.isInstallingEngine || service.state.isBusy)
                        }
                    } else {
                        Button(isKo ? "원클릭 설치 (\(LibreOfficeReleaseSpec.approximateSizeLabel))" : "Install (\(LibreOfficeReleaseSpec.approximateSizeLabel))") {
                            service.installLibreOfficeEngine()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.borderedProminent)
                        .disabled(service.isInstallingEngine || service.state.isBusy)
                    }
                }

                engineRow(
                    title: "Pandoc (GPL-2.0+)",
                    subtitle: DocumentConversionEngine.pandoc.roleSummary(isKo: isKo),
                    installed: engines.hasPandoc,
                    badgeText: engines.hasPandoc ? (isKo ? "준비됨" : "Ready") : (isKo ? "미설치" : "Not installed")
                ) {
                    if !engines.hasPandoc {
                        Button(isKo ? "설치 명령 복사" : "Copy brew cmd") {
                            copyCommandToPasteboard("brew install pandoc", isKo: isKo)
                        }
                        .controlSize(.mini)
                    }
                }

                engineRow(
                    title: "pdf2docx v\(RhwpReleaseSpec.pdf2DocxVersion) (MIT / PyMuPDF AGPL-3.0)",
                    subtitle: DocumentConversionEngine.pdf2docx.roleSummary(isKo: isKo),
                    installed: engines.hasPdf2Docx,
                    badgeText: engines.hasPdf2Docx ? (isKo ? "준비됨" : "Ready") : (isKo ? "선택" : "Optional")
                ) {
                    if engines.hasPdf2Docx {
                        if service.hasManagedPdf2Docx {
                            Button(isKo ? "제거" : "Remove") {
                                service.removePdf2DocxEngine()
                            }
                            .controlSize(.mini)
                            .disabled(service.isInstallingEngine)
                        }
                    } else if engines.canInstallPdf2Docx {
                        Button(isKo ? "원클릭 설치" : "Install") {
                            service.installPdf2DocxEngine()
                        }
                        .controlSize(.mini)
                        .disabled(service.isInstallingEngine)
                    }
                }

                engineRow(
                    title: "WebKit A4 PDF",
                    subtitle: DocumentConversionEngine.webKit.roleSummary(isKo: isKo),
                    installed: true,
                    badgeText: isKo ? "내장" : "Built-in"
                ) {
                    EmptyView()
                }

                if service.isInstallingEngine || service.engineInstallStatus != nil {
                    HStack(spacing: 8) {
                        if service.isInstallingEngine {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(Color.accentColor)
                                .font(.caption)
                        }
                        if let status = service.engineInstallStatus {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func engineRow<ActionContent: View>(
        title: String,
        subtitle: String,
        installed: Bool,
        badgeText: String,
        @ViewBuilder action: () -> ActionContent
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: installed ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(installed ? .green : .secondary)
                .font(.callout)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    Text(badgeText)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background((installed ? Color.green : Color.secondary).opacity(0.14), in: Capsule())
                        .foregroundStyle(installed ? .green : .secondary)
                }
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            action()
        }
    }

    private func copyCommandToPasteboard(_ command: String, isKo: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(command, forType: .string)
        QuickToolHUD.show(
            icon: "terminal.fill",
            message: isKo ? "설치 명령을 복사했습니다: \(command)" : "Copied install command: \(command)"
        )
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
