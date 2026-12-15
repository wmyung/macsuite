// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Native local PDF Chapter Splitter:
/// - Auto-detects embedded PDF bookmarks (`PDFOutline`) with configurable depth & front-matter handling
/// - Offers bookmark-less text heading auto-detection & even N-page splitting
/// - Visual page previewer + paginated thumbnail strip to click-to-split chapters directly
/// - Inline chapter title editing, selective export, single-chapter save, and batch PDF / ZIP / PDF+ZIP export
struct PDFChapterSplitView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = PDFFileToolsService.shared

    let externalPDFURL: URL?
    let onClearExternalURL: () -> Void

    @State private var analysis: PDFChapterAnalysis?
    @State private var originalSourceURL: URL?
    @State private var chapters: [PDFChapterSegment] = []
    @State private var isLoadingDocument: Bool = false
    @State private var loadError: String?
    @State private var noticeText: String?
    @State private var isDropTargeted: Bool = false

    // Detection & Editing Controls
    @State private var outlineMaxDepth: Int = 1
    @State private var includeFrontMatter: Bool = true
    @State private var includeNumberPrefix: Bool = true
    @State private var exportMode: PDFChapterExportMode = .both
    @State private var manualSplitPageInput: String = ""
    @State private var evenSplitPages: Int = 20

    // Visual Page Browser state (paginated for smooth 1,000-page textbook performance)
    @State private var showVisualBrowser: Bool = true
    @State private var currentPreviewPage: Int = 0
    @State private var previewImage: NSImage?
    @State private var previewRequestToken: Int = 0
    @State private var thumbnailStripPage: Int = 0
    @State private var loadGeneration: Int = 0

    private let thumbsPerStripPage = 12

    private var isKo: Bool { l10n.language == .ko }
    private var chapterStrings: PDFChapterSplitStrings {
        FeatureStrings.pdfChapterSplit(l10n.language)
    }

    private static let chapterPalette: [Color] = [
        .blue, .purple, .teal, .orange, .pink, .indigo, .green, .brown,
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let analysis {
                loadedWorkspace(analysis: analysis)
            } else {
                emptyHeroCard
            }
        }
        .onAppear {
            if let url = externalPDFURL {
                loadPDF(url)
                onClearExternalURL()
            }
        }
        .onChange(of: externalPDFURL) { _, newURL in
            if let url = newURL {
                loadPDF(url)
                onClearExternalURL()
            }
        }
    }

    // MARK: - Empty Hero Drop Zone

    private var emptyHeroCard: some View {
        SettingsCard(title: chapterStrings.heroCardTitle) {
            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    Text(isKo ? "PDF 문서를 챕터별로 깔끔하게 분할하세요" : "Split PDF Documents Cleanly by Chapter")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text(isKo
                         ? "내장 목차(북마크)를 자동으로 인식하거나, 페이지를 직접 보며 챕터를 나누어 개별 PDF 및 ZIP 파일로 즉시 저장할 수 있습니다."
                         : "Automatically detects embedded bookmarks (Table of Contents), or browse pages visually to mark chapters and export individual PDFs and ZIP archives.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)

                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                            .frame(width: 48, height: 48)
                        if isLoadingDocument {
                            ProgressView().controlSize(.regular)
                        } else {
                            Image(systemName: "arrow.up.doc")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    Text(isKo
                         ? "PDF 또는 HWP·DOCX·PPTX·이미지 파일을 여기에 끌어다 놓거나 클릭하여 선택하세요"
                         : "Drop a PDF or PDF-convertible file here or click to choose")
                        .font(.headline)

                    Text(isKo
                         ? "대용량 원서, 논문집, 매뉴얼 및 HWP·HWPX·DOCX·PPTX·XLSX·이미지 모두 지원"
                         : "Supports PDFs plus HWP, HWPX, DOCX, PPTX, XLSX, HTML, Markdown, and images")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .padding(.horizontal, 16)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.2, dash: [6, 4])
                        )
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isLoadingDocument else { return }
                    pickSinglePDF()
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handlePDFDrop(providers)
                }

                if let loadError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(loadError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield")
                        .foregroundStyle(.green)
                    Text(isKo
                         ? "모든 분석과 분할은 Mac 로컬에서 안전하게 실행됩니다 (서버 전송 0%)"
                         : "All analysis and splitting runs 100% locally on your Mac (zero uploads)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Loaded Workspace

    @ViewBuilder
    private func loadedWorkspace(analysis: PDFChapterAnalysis) -> some View {
        documentHeaderCard(analysis: analysis)
        visualBrowserCard(analysis: analysis)
        chapterListAndExportCard(analysis: analysis)
    }

    private func documentHeaderCard(analysis: PDFChapterAnalysis) -> some View {
        SettingsCard(title: chapterStrings.documentToolsCardTitle) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text((originalSourceURL ?? analysis.sourceURL).lastPathComponent)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 8) {
                            Text(isKo ? "총 \(analysis.pageCount)쪽" : "\(analysis.pageCount) pages")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(PDFChapterSplitSupport.formatFileSize(analysis.fileSizeBytes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if !analysis.outlineEntries.isEmpty {
                                Text(isKo
                                     ? "내장 목차 \(analysis.outlineEntries.count)개 감지"
                                     : "\(analysis.outlineEntries.count) bookmarks found")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.12), in: Capsule())
                            } else {
                                Text(isKo ? "내장 목차 없음" : "No bookmarks")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                    Spacer()
                    if isLoadingDocument {
                        ProgressView().controlSize(.small)
                    }
                    Button(isKo ? "다른 파일…" : "Open File…") {
                        pickSinglePDF()
                    }
                    .controlSize(.small)
                    .disabled(service.state.isBusy || isLoadingDocument)

                    Button(isKo ? "닫기" : "Close") {
                        resetDocument()
                    }
                    .controlSize(.small)
                    .disabled(service.state.isBusy)
                }

                if let loadError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(loadError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                if !analysis.outlineEntries.isEmpty {
                    Divider()
                    HStack(spacing: 10) {
                        Text(isKo ? "목차 깊이" : "Outline Depth")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                        let depthOptions = outlineDepthOptions(maxDepth: analysis.maxOutlineDepth)
                        HStack(spacing: 4) {
                            ForEach(depthOptions, id: \.depth) { opt in
                                let active = outlineMaxDepth == opt.depth
                                Button(opt.label) {
                                    outlineMaxDepth = opt.depth
                                    applyOutline(analysis)
                                }
                                .buttonStyle(.plain)
                                .font(.caption.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? Color.accentColor : Color.secondary.opacity(0.12))
                                )
                            }
                        }

                        Spacer()

                        Toggle(isKo ? "앞부분(표지·목차) 포함" : "Include Front Matter", isOn: $includeFrontMatter)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                            .onChange(of: includeFrontMatter) { _, _ in
                                applyOutline(analysis)
                            }

                        Button(isKo ? "목차 재적용" : "Reapply TOC") {
                            applyOutline(analysis)
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                // Secondary split helpers: text heading scan, even N-page split, manual split page
                HStack(spacing: 10) {
                    Button {
                        runTextHeadingScan(analysis)
                    } label: {
                        Label(isKo ? "본문 제목 자동 탐지" : "Detect Text Headings", systemImage: "text.magnifyingglass")
                    }
                    .controlSize(.small)
                    .disabled(service.state.isBusy)
                    .help(isKo
                          ? "내장 북마크가 없는 원서·논문집에서 ‘Chapter 1’, ‘제1장’, ‘Part 1’ 등 본문 제목 페이지를 자동으로 찾아 분할합니다."
                          : "Scans page text for Chapter/Part/Appendix headings when embedded bookmarks are absent.")

                    Divider().frame(height: 16)

                    HStack(spacing: 4) {
                        Text(isKo ? "균등 분할:" : "Every:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Stepper("\(evenSplitPages)\(isKo ? "쪽" : "p")", value: $evenSplitPages, in: 1...max(1, analysis.pageCount))
                            .font(.caption.monospacedDigit())
                        Button(isKo ? "적용" : "Apply") {
                            chapters = PDFChapterSplitSupport.buildEvenSplitChapters(
                                totalPages: analysis.pageCount,
                                pagesPerChapter: evenSplitPages,
                                defaultPrefix: isKo ? "파트" : "Part"
                            )
                            noticeText = isKo
                                ? "\(evenSplitPages)쪽씩 총 \(chapters.count)개 파트로 분할했습니다."
                                : "Split evenly into \(chapters.count) parts (\(evenSplitPages) pages each)."
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        TextField(isKo ? "시작 쪽" : "Page #", text: $manualSplitPageInput)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 66)
                            .controlSize(.small)
                            .onSubmit { addManualSplitPoint(analysis: analysis) }
                        Button(isKo ? "+ 분할점" : "+ Split") {
                            addManualSplitPoint(analysis: analysis)
                        }
                        .controlSize(.small)
                        .disabled(Int(manualSplitPageInput.trimmingCharacters(in: .whitespaces)) == nil)
                    }
                }

                if let noticeText {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(noticeText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
    }

    // MARK: - Visual Page Browser & Click-to-Split Preview

    private func visualBrowserCard(analysis: PDFChapterAnalysis) -> some View {
        let totalStripPages = max(1, (analysis.pageCount + thumbsPerStripPage - 1) / thumbsPerStripPage)
        let safeStripPage = min(max(0, thumbnailStripPage), totalStripPages - 1)
        let stripStart = safeStripPage * thumbsPerStripPage
        let stripEnd = min(analysis.pageCount - 1, stripStart + thumbsPerStripPage - 1)
        let splitStarts = Set(chapters.dropFirst().map(\.startPage))
        let ownerChapterIdx = PDFChapterSplitSupport.chapterIndex(containing: currentPreviewPage, in: chapters)
        let isSplitHere = splitStarts.contains(currentPreviewPage)

        return SettingsCard(title: chapterStrings.pageBrowserCardTitle) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(isKo
                         ? "페이지를 보면서 새 챕터가 시작되는 쪽에서 ‘여기서 챕터 시작’을 클릭하세요."
                         : "Browse pages and toggle chapter split boundaries on any page.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(showVisualBrowser ? (isKo ? "미리보기 접기" : "Hide Preview") : (isKo ? "미리보기 펼치기" : "Show Preview")) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showVisualBrowser.toggle()
                        }
                    }
                    .controlSize(.small)
                }

                if showVisualBrowser {
                    // Large interactive page preview + split toggle
                    HStack(alignment: .top, spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 210, height: 276)
                                .overlay {
                                    if let previewImage {
                                        Image(nsImage: previewImage)
                                            .resizable()
                                            .scaledToFit()
                                            .padding(6)
                                    } else {
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(isSplitHere ? Color.orange : Color.secondary.opacity(0.28),
                                                lineWidth: isSplitHere ? 2.5 : 1)
                                )
                                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(isKo
                                     ? "\(currentPreviewPage + 1) / \(analysis.pageCount)쪽"
                                     : "Page \(currentPreviewPage + 1) of \(analysis.pageCount)")
                                    .font(.headline.monospacedDigit())

                                if let ownerIdx = ownerChapterIdx, ownerIdx < chapters.count {
                                    let color = chapterColor(for: ownerIdx)
                                    Text("Ch \(ownerIdx + 1) · \(chapters[ownerIdx].title)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(color)
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(color.opacity(0.12), in: Capsule())
                                }
                            }

                            if analysis.pageCount > 1 {
                                Slider(
                                    value: Binding(
                                        get: { Double(currentPreviewPage) },
                                        set: { jumpToPreviewPage(Int($0.rounded()), analysis: analysis) }
                                    ),
                                    in: 0...Double(analysis.pageCount - 1),
                                    step: 1
                                )
                            }

                            HStack(spacing: 8) {
                                Button {
                                    jumpToPreviewPage(max(0, currentPreviewPage - 1), analysis: analysis)
                                } label: {
                                    Label(isKo ? "이전 쪽" : "Prev", systemImage: "chevron.left")
                                }
                                .controlSize(.small)
                                .disabled(currentPreviewPage <= 0)

                                Button {
                                    jumpToPreviewPage(min(analysis.pageCount - 1, currentPreviewPage + 1), analysis: analysis)
                                } label: {
                                    Label(isKo ? "다음 쪽" : "Next", systemImage: "chevron.right")
                                }
                                .controlSize(.small)
                                .disabled(currentPreviewPage >= analysis.pageCount - 1)

                                Spacer()
                            }

                            Divider()

                            if currentPreviewPage == 0 {
                                Label(isKo ? "1쪽은 항상 첫 번째 챕터의 시작입니다." : "Page 1 always starts the first chapter.",
                                      systemImage: "bookmark.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Button {
                                    toggleSplit(at: currentPreviewPage, totalPages: analysis.pageCount)
                                } label: {
                                    Label(
                                        isSplitHere
                                            ? (isKo ? "\(currentPreviewPage + 1)쪽 챕터 분할 해제 (이전 챕터와 합치기)" : "Remove Split Before Page \(currentPreviewPage + 1)")
                                            : (isKo ? "\(currentPreviewPage + 1)쪽부터 새 챕터 시작" : "Start New Chapter at Page \(currentPreviewPage + 1)"),
                                        systemImage: isSplitHere ? "arrow.triangle.merge" : "scissors"
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSplitHere ? .orange : .accentColor)
                                .controlSize(.regular)

                                Text(isKo
                                     ? "아래 썸네일 카드의 가위(✂) 버튼으로도 여러 챕터 경계를 빠르게 지정할 수 있습니다."
                                     : "You can also click the scissors icon on any thumbnail card below to toggle split points.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 0)
                        }
                    }

                    Divider()

                    // Paginated Thumbnail Grid
                    HStack {
                        Text(isKo
                             ? "페이지 목록 (\(stripStart + 1)–\(stripEnd + 1)쪽)"
                             : "Pages \(stripStart + 1)–\(stripEnd + 1)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if totalStripPages > 1 {
                            HStack(spacing: 6) {
                                Button {
                                    thumbnailStripPage = max(0, safeStripPage - 1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                }
                                .controlSize(.small)
                                .disabled(safeStripPage <= 0)

                                Text("\(safeStripPage + 1) / \(totalStripPages)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)

                                Button {
                                    thumbnailStripPage = min(totalStripPages - 1, safeStripPage + 1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                }
                                .controlSize(.small)
                                .disabled(safeStripPage >= totalStripPages - 1)
                            }
                        }
                    }

                    let columns = [GridItem(.adaptive(minimum: 100, maximum: 122), spacing: 10)]
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(stripStart...stripEnd, id: \.self) { pageIdx in
                            let chIdx = PDFChapterSplitSupport.chapterIndex(containing: pageIdx, in: chapters) ?? 0
                            PDFChapterThumbnailCell(
                                sourceURL: analysis.sourceURL,
                                pageIndex: pageIdx,
                                chapterNumber: chIdx + 1,
                                chapterColor: chapterColor(for: chIdx),
                                isSelectedPreview: pageIdx == currentPreviewPage,
                                isSplitStart: splitStarts.contains(pageIdx),
                                canToggleSplit: pageIdx > 0,
                                isKo: isKo,
                                onSelect: {
                                    jumpToPreviewPage(pageIdx, analysis: analysis)
                                },
                                onToggleSplit: {
                                    toggleSplit(at: pageIdx, totalPages: analysis.pageCount)
                                    jumpToPreviewPage(pageIdx, analysis: analysis)
                                }
                            )
                            .id("\(loadGeneration)#\(pageIdx)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Editable Chapter List & Export Bar

    private func chapterListAndExportCard(analysis: PDFChapterAnalysis) -> some View {
        let selectedCount = chapters.filter(\.isSelected).count
        let previewFilenames = PDFChapterSplitSupport.uniqueChapterFilenames(
            for: chapters,
            includeNumberPrefix: includeNumberPrefix
        )

        return SettingsCard(title: chapterStrings.chaptersExportCardTitle) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(isKo
                         ? "총 \(chapters.count)개 챕터 · \(selectedCount)개 선택됨"
                         : "\(chapters.count) chapters · \(selectedCount) selected")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Button(selectedCount == chapters.count
                           ? (isKo ? "전체 해제" : "Deselect All")
                           : (isKo ? "전체 선택" : "Select All")) {
                        let target = selectedCount != chapters.count
                        for i in chapters.indices {
                            chapters[i].isSelected = target
                        }
                    }
                    .controlSize(.small)

                    Spacer()

                    Toggle(isKo ? "번호 접두사 (01_)" : "Number Prefix (01_)", isOn: $includeNumberPrefix)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                Divider()

                VStack(spacing: 8) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { idx, seg in
                        let color = chapterColor(for: idx)
                        let fileNamePreview = idx < previewFilenames.count ? previewFilenames[idx] : "\(seg.title).pdf"
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(
                                get: { idx < chapters.count ? chapters[idx].isSelected : true },
                                set: { if idx < chapters.count { chapters[idx].isSelected = $0 } }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()

                            Text(String(format: "%02d", idx + 1))
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(color, in: Capsule())

                            VStack(alignment: .leading, spacing: 2) {
                                TextField(isKo ? "챕터 이름" : "Chapter title", text: Binding(
                                    get: { idx < chapters.count ? chapters[idx].title : seg.title },
                                    set: { if idx < chapters.count { chapters[idx].title = $0 } }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)

                                Text(fileNamePreview)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Button {
                                showVisualBrowser = true
                                jumpToPreviewPage(seg.startPage, analysis: analysis)
                            } label: {
                                Text(seg.rangeDescription(korean: isKo))
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(isKo ? "클릭해 이 챕터의 시작 페이지 미리보기" : "Click to jump preview to this chapter")

                            Button {
                                service.exportSingleChapter(
                                    sourceURL: analysis.sourceURL,
                                    chapter: seg,
                                    preferredFileName: fileNamePreview,
                                    originURL: originalSourceURL ?? analysis.sourceURL
                                )
                            } label: {
                                Image(systemName: "arrow.down.doc")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.borderless)
                            .disabled(service.state.isBusy)
                            .help(isKo ? "이 챕터만 PDF로 즉시 저장" : "Export only this chapter as PDF")

                            Button {
                                chapters = PDFChapterSplitSupport.mergingChapterWithPrevious(
                                    chapterID: seg.id,
                                    in: chapters
                                )
                            } label: {
                                Image(systemName: "arrow.up.to.line")
                                    .font(.system(size: 11))
                                    .foregroundStyle(idx > 0 ? Color.secondary : Color.secondary.opacity(0.25))
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)
                            .help(isKo ? "이전 챕터와 합치기" : "Merge with previous chapter")
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(seg.isSelected ? Color.secondary.opacity(0.05) : Color.secondary.opacity(0.02))
                        )
                    }
                }

                Divider()

                // Export Mode Selector & Primary Save Button
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(PDFChapterExportMode.allCases) { mode in
                            let active = exportMode == mode
                            Button(mode.label(korean: isKo)) {
                                exportMode = mode
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(active ? .semibold : .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? Color.accentColor : Color.secondary.opacity(0.11))
                            )
                        }
                    }

                    Spacer()

                    Button {
                        service.exportChapters(
                            sourceURL: analysis.sourceURL,
                            chapters: chapters,
                            exportMode: exportMode,
                            includeNumberPrefix: includeNumberPrefix,
                            originURL: originalSourceURL ?? analysis.sourceURL
                        )
                    } label: {
                        Label(
                            isKo ? "선택한 \(selectedCount)개 챕터 저장" : "Export \(selectedCount) Chapters",
                            systemImage: exportMode == .zipArchive ? "doc.zipper" : "square.and.arrow.down.on.square"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.state.isBusy || selectedCount == 0)
                }
            }
        }
    }

    // MARK: - Actions & Helpers

    private func chapterColor(for index: Int) -> Color {
        Self.chapterPalette[abs(index) % Self.chapterPalette.count]
    }

    private func outlineDepthOptions(maxDepth: Int) -> [(depth: Int, label: String)] {
        let clamped = max(1, maxDepth)
        var opts: [(Int, String)] = [(1, isKo ? "1단계" : "Level 1")]
        if clamped >= 2 { opts.append((2, isKo ? "2단계" : "Level 2")) }
        if clamped >= 3 { opts.append((3, isKo ? "3단계" : "Level 3")) }
        if clamped > 3 { opts.append((clamped, isKo ? "전체 (\(clamped))" : "All (\(clamped))")) }
        return opts
    }

    private func pickSinglePDF() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            guard PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: url.pathExtension) else {
                loadError = isKo
                    ? "PDF로 열거나 변환할 수 없는 파일 형식입니다: \(url.lastPathComponent)"
                    : "File format cannot be opened or converted to PDF: \(url.lastPathComponent)"
                return
            }
            loadPDF(url)
        }
    }

    private func handlePDFDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL,
                          PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: url.pathExtension) else { return }
                    DispatchQueue.main.async {
                        loadPDF(url)
                    }
                }
                return true
            }
        }
        return false
    }

    private func loadPDF(_ url: URL) {
        guard PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: url.pathExtension) else {
            loadError = isKo
                ? "PDF로 열거나 변환할 수 없는 파일 형식입니다: \(url.lastPathComponent)"
                : "File format cannot be opened or converted to PDF: \(url.lastPathComponent)"
            return
        }
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoadingDocument = true
        loadError = nil
        noticeText = nil
        service.releaseThumbnailDocumentCache()

        if url.pathExtension.lowercased() == "pdf" {
            analyzePreparedPDF(pdfURL: url, originURL: url, gen: gen)
        } else {
            service.prepareFilesAsPDFs([url]) { result in
                guard gen == loadGeneration else { return }
                switch result {
                case .failure(let err):
                    isLoadingDocument = false
                    loadError = err.localizedDescription
                case .success(let prepared):
                    guard let first = prepared.first else {
                        isLoadingDocument = false
                        loadError = isKo ? "PDF로 변환된 페이지를 찾을 수 없습니다." : "No converted PDF pages found."
                        return
                    }
                    analyzePreparedPDF(pdfURL: first.pdfURL, originURL: first.originalURL, gen: gen)
                }
            }
        }
    }

    private func analyzePreparedPDF(pdfURL: URL, originURL: URL, gen: Int) {
        service.analyzePDFForChapters(url: pdfURL) { result in
            guard gen == loadGeneration else { return }
            isLoadingDocument = false
            switch result {
            case .failure(let err):
                loadError = err.localizedDescription
            case .success(let info):
                originalSourceURL = originURL
                analysis = info
                chapters = []
                includeFrontMatter = true
                evenSplitPages = min(max(1, info.pageCount / 4), 25)
                currentPreviewPage = 0
                thumbnailStripPage = 0
                let minValidDepth = info.outlineEntries.map(\.depth).min() ?? 1
                outlineMaxDepth = minValidDepth
                if !info.outlineEntries.isEmpty {
                    applyOutline(info)
                    showVisualBrowser = chapters.count <= 1
                } else {
                    chapters = [
                        PDFChapterSegment(
                            title: originURL.deletingPathExtension().lastPathComponent,
                            startPage: 0,
                            endPage: info.pageCount - 1,
                            isSelected: true
                        )
                    ]
                    showVisualBrowser = true
                    noticeText = isKo
                        ? "이 PDF에는 내장 목차(북마크)가 없습니다. 아래 페이지 미리보기에서 챕터 시작 페이지를 직접 클릭하거나 ‘본문 제목 자동 탐지’를 실행해 보세요."
                        : "No embedded bookmarks found. Click pages below to mark chapter starts or run ‘Detect Text Headings’."
                }
                loadLargePreview(for: info.sourceURL, pageIndex: 0)
            }
        }
    }

    private func applyOutline(_ info: PDFChapterAnalysis) {
        let built = PDFChapterSplitSupport.buildChaptersFromOutline(
            entries: info.outlineEntries,
            maxDepth: outlineMaxDepth,
            totalPages: info.pageCount,
            includeFrontMatter: includeFrontMatter,
            frontMatterTitle: isKo ? "표지 및 앞부분" : "Front Matter"
        )
        if !built.isEmpty {
            chapters = built
            noticeText = isKo
                ? "내장 목차(\(outlineMaxDepth)단계)에서 \(built.count)개 챕터를 자동 인식했습니다. 아래에서 챕터 이름을 수정하거나 페이지를 보며 분할점을 조정할 수 있습니다."
                : "Detected \(built.count) chapters from embedded bookmarks (depth \(outlineMaxDepth)). Edit titles or adjust split points below."
        } else {
            chapters = [
                PDFChapterSegment(
                    title: (originalSourceURL ?? info.sourceURL).deletingPathExtension().lastPathComponent,
                    startPage: 0,
                    endPage: info.pageCount - 1,
                    isSelected: true
                )
            ]
            noticeText = isKo
                ? "선택한 목차 깊이(\(outlineMaxDepth)단계)에 연결된 페이지가 없습니다. 더 깊은 단계를 선택하거나 페이지를 보며 직접 분할해 주세요."
                : "No bookmark destinations found at depth \(outlineMaxDepth). Try a deeper outline level or split manually below."
        }
    }

    private func runTextHeadingScan(_ info: PDFChapterAnalysis) {
        let targetURL = info.sourceURL
        let total = info.pageCount
        service.detectTextHeadingsForChapters(url: targetURL) { result in
            guard analysis?.sourceURL == targetURL else { return }
            switch result {
            case .failure(let err):
                noticeText = err.localizedDescription
            case .success(let starts):
                if starts.isEmpty {
                    noticeText = isKo
                        ? "본문에서 표준 챕터 제목(Chapter / 제N장 / Part 등)을 찾지 못했습니다. 스캔본 PDF인 경우 아래 페이지 미리보기에서 직접 분할점을 클릭해 주세요."
                        : "No standard text headings (Chapter/Part/Appendix) found. For scanned PDFs, use the visual page browser below."
                } else {
                    var normalizedStarts = starts
                    if let first = normalizedStarts.first, first.pageIndex > 0, includeFrontMatter {
                        normalizedStarts.insert((0, isKo ? "표지 및 앞부분" : "Front Matter"), at: 0)
                    }
                    chapters = PDFChapterSplitSupport.buildChaptersFromSplitStarts(
                        normalizedStarts,
                        totalPages: total,
                        defaultPrefix: isKo ? "챕터" : "Chapter"
                    )
                    noticeText = isKo
                        ? "본문 텍스트에서 \(starts.count)개 챕터 제목을 탐지해 총 \(chapters.count)개 챕터로 나누었습니다."
                        : "Detected \(starts.count) text headings and created \(chapters.count) chapters."
                }
            }
        }
    }

    private func addManualSplitPoint(analysis: PDFChapterAnalysis) {
        let trimmed = manualSplitPageInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let oneBased = Int(trimmed), oneBased >= 2, oneBased <= analysis.pageCount else {
            noticeText = isKo
                ? "분할 시작 페이지는 2~\(analysis.pageCount) 사이의 숫자여야 합니다."
                : "Enter a page number between 2 and \(analysis.pageCount)."
            return
        }
        let zeroBased = oneBased - 1
        manualSplitPageInput = ""
        if !chapters.dropFirst().contains(where: { $0.startPage == zeroBased }) {
            toggleSplit(at: zeroBased, totalPages: analysis.pageCount)
        }
        showVisualBrowser = true
        jumpToPreviewPage(zeroBased, analysis: analysis)
    }

    private func toggleSplit(at pageIndex: Int, totalPages: Int) {
        chapters = PDFChapterSplitSupport.togglingSplit(
            atPage: pageIndex,
            in: chapters,
            totalPages: totalPages,
            defaultPrefix: isKo ? "챕터" : "Chapter"
        )
    }

    private func jumpToPreviewPage(_ pageIndex: Int, analysis: PDFChapterAnalysis) {
        let clamped = min(max(0, pageIndex), max(0, analysis.pageCount - 1))
        currentPreviewPage = clamped
        thumbnailStripPage = clamped / thumbsPerStripPage
        loadLargePreview(for: analysis.sourceURL, pageIndex: clamped)
    }

    private func loadLargePreview(for url: URL, pageIndex: Int) {
        previewRequestToken &+= 1
        let token = previewRequestToken
        service.loadThumbnail(for: url, pageIndex: pageIndex, maxSize: CGSize(width: 440, height: 600)) { img in
            guard token == previewRequestToken else { return }
            previewImage = img
        }
    }

    private func resetDocument() {
        loadGeneration &+= 1
        isLoadingDocument = false
        originalSourceURL = nil
        analysis = nil
        chapters = []
        previewImage = nil
        loadError = nil
        noticeText = nil
        currentPreviewPage = 0
        thumbnailStripPage = 0
        service.releaseThumbnailDocumentCache()
    }
}

private struct PDFChapterThumbnailCell: View {
    let sourceURL: URL
    let pageIndex: Int
    let chapterNumber: Int
    let chapterColor: Color
    let isSelectedPreview: Bool
    let isSplitStart: Bool
    let canToggleSplit: Bool
    let isKo: Bool
    let onSelect: () -> Void
    let onToggleSplit: () -> Void

    @State private var thumb: NSImage?
    @State private var thumbRequestToken: Int = 0

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white)
                    .frame(height: 118)
                    .overlay {
                        if let thumb {
                            Image(nsImage: thumb)
                                .resizable()
                                .scaledToFit()
                                .padding(4)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(
                                isSplitStart ? Color.orange : (isSelectedPreview ? Color.accentColor : Color.secondary.opacity(0.24)),
                                lineWidth: (isSplitStart || isSelectedPreview) ? 2 : 1
                            )
                    )

                HStack(spacing: 3) {
                    Text("\(pageIndex + 1)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(isSelectedPreview ? Color.accentColor : Color.black.opacity(0.66), in: Capsule())

                    Text("Ch\(chapterNumber)")
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(chapterColor.opacity(0.88), in: Capsule())
                }
                .padding(4)
            }
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }

            if canToggleSplit {
                Button(action: onToggleSplit) {
                    HStack(spacing: 3) {
                        Image(systemName: isSplitStart ? "scissors.badge.ellipsis" : "scissors")
                            .font(.system(size: 9, weight: .semibold))
                        Text(isSplitStart ? (isKo ? "분할됨" : "Split") : (isKo ? "나누기" : "Split"))
                            .font(.system(size: 9, weight: isSplitStart ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2.5)
                    .foregroundStyle(isSplitStart ? Color.white : Color.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSplitStart ? Color.orange : Color.secondary.opacity(0.10))
                    )
                }
                .buttonStyle(.plain)
            } else {
                Text(isKo ? "첫 페이지" : "Start")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2.5)
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelectedPreview ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.04))
        )
        .onAppear { loadThumb() }
        .onChange(of: sourceURL) { _, _ in loadThumb() }
        .onChange(of: pageIndex) { _, _ in loadThumb() }
    }

    private func loadThumb() {
        thumbRequestToken &+= 1
        let token = thumbRequestToken
        thumb = nil
        PDFFileToolsService.shared.loadThumbnail(for: sourceURL, pageIndex: pageIndex, maxSize: CGSize(width: 180, height: 240)) { img in
            guard token == thumbRequestToken else { return }
            thumb = img
        }
    }
}
