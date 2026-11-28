// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum PDFFileToolsState: Equatable {
    case idle
    case working(String, progress: Double?)
    case finished(String, paths: [String])
    case failed(String)

    var isBusy: Bool {
        if case .working = self { return true }
        return false
    }
}

struct PDFFileToolOutput: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let path: String
    let createdAt: Date
}

struct PDFFileToolsLaunchRequest: Equatable {
    let id = UUID()
    let tab: PDFFileToolTab
    let urls: [URL]
    let editOperation: PDFEditOperation?
}

enum PDFFileToolsConvertOutcome {
    case success([String])
    case failure(String)
}

/// Native macOS PDF page editor (merge/split/extract/delete/rotate/PDF↔Images)
/// and universal local file format converter (Images, Documents, CSV/JSON/TSV/PLIST, optional ffmpeg media).
final class PDFFileToolsService: ObservableObject {
    static let shared = PDFFileToolsService()

    @Published private(set) var state: PDFFileToolsState = .idle
    @Published private(set) var recentOutputs: [PDFFileToolOutput] = []
    @Published private(set) var ffmpegPath: String?
    @Published var pendingLaunchRequest: PDFFileToolsLaunchRequest?

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.pdf-file-tools", qos: .userInitiated)
    private let thumbQueue = DispatchQueue(label: "com.wmyung.macsuite.pdf-thumbnails", qos: .userInitiated)
    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()
    private let processLock = NSLock()
    private var activeProcess: Process?
    private var jobGeneration: UInt64 = 0

    private init() {
        refreshTools()
    }

    var outputDirectory: String {
        get {
            if let saved = UserDefaults.standard.string(forKey: DefaultsKey.pdfToolsOutputDirectory),
               !saved.isEmpty {
                return saved
            }
            return (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.pdfToolsOutputDirectory)
            objectWillChange.send()
        }
    }

    func refreshTools() {
        ffmpegPath = YouTubeDownloaderSupport.ffmpegSearchPaths.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    func openOutputFolder() {
        let dir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            openOutputFolder()
        }
    }

    func cancel() {
        processLock.lock()
        jobGeneration &+= 1
        let gen = jobGeneration
        let proc = activeProcess
        activeProcess = nil
        processLock.unlock()
        proc?.terminate()
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            if self.state.isBusy {
                self.state = .idle
            }
        }
    }

    func pageCount(for url: URL) -> Int? {
        PDFDocument(url: url)?.pageCount
    }

    // MARK: - Visual Page-by-Page Editor (Thumbnails & Export)

    /// Asynchronously renders a cached thumbnail for a single PDF page without blocking the UI.
    func loadThumbnail(for url: URL,
                       pageIndex: Int,
                       maxSize: CGSize = CGSize(width: 240, height: 320),
                       completion: @escaping (NSImage?) -> Void) {
        let cacheKey = "\(url.path)#\(pageIndex)#\(Int(maxSize.width))x\(Int(maxSize.height))" as NSString
        if let cached = thumbnailCache.object(forKey: cacheKey) {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        thumbQueue.async { [weak self] in
            guard let self else { return }
            if let cached = self.thumbnailCache.object(forKey: cacheKey) {
                DispatchQueue.main.async { completion(cached) }
                return
            }
            guard let doc = PDFDocument(url: url),
                  pageIndex >= 0, pageIndex < doc.pageCount,
                  let page = doc.page(at: pageIndex) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let image = page.thumbnail(of: maxSize, for: .mediaBox)
            self.thumbnailCache.setObject(image, forKey: cacheKey)
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// Exports an ordered, rotated, filtered `PDFVisualPageItem` deck into a new PDF without mutating sources.
    func exportVisualDeck(pages: [PDFVisualPageItem],
                          stem: String,
                          outputURL: URL? = nil) {
        let isKo = L10n.shared.language == .ko
        guard !pages.isEmpty else {
            state = .failed(isKo ? "저장할 페이지가 없습니다." : "No pages to save.")
            return
        }
        beginJob(isKo ? "편집된 PDF 저장 중…" : "Saving edited PDF…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            var loadedDocs: [URL: PDFDocument] = [:]
            let outDoc = PDFDocument()
            for (idx, item) in pages.enumerated() {
                if self.isStale(gen) { return }
                let doc: PDFDocument
                if let existing = loadedDocs[item.sourceURL] {
                    doc = existing
                } else {
                    guard let opened = PDFDocument(url: item.sourceURL) else {
                        self.fail(isKo
                                  ? "PDF를 읽을 수 없습니다: \(item.sourceFileName)"
                                  : "Could not read PDF: \(item.sourceFileName)", gen: gen)
                        return
                    }
                    loadedDocs[item.sourceURL] = opened
                    doc = opened
                }
                guard item.sourcePageIndex < doc.pageCount,
                      let rawPage = doc.page(at: item.sourcePageIndex),
                      let pageCopy = rawPage.copy() as? PDFPage else {
                    self.fail(isKo
                              ? "페이지를 복사할 수 없습니다: \(item.sourceFileName) (\(item.sourcePageIndex + 1)쪽)"
                              : "Could not copy page \(item.sourcePageIndex + 1) from \(item.sourceFileName)", gen: gen)
                    return
                }
                if item.rotationDelta != 0 {
                    let norm = (((pageCopy.rotation + item.rotationDelta) % 360) + 360) % 360
                    pageCopy.rotation = norm
                }
                outDoc.insert(pageCopy, at: outDoc.pageCount)
                self.updateProgress(Double(idx + 1) / Double(pages.count), gen: gen)
            }
            if self.isStale(gen) { return }
            guard outDoc.pageCount > 0 else {
                self.fail(isKo ? "내보낼 수 있는 유효한 페이지가 없습니다." : "No valid pages could be exported.", gen: gen)
                return
            }
            let safeStem = stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "edited" : stem
            let target = outputURL ?? self.defaultOutputURL(stem: "\(safeStem)_edited", ext: "pdf")
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard outDoc.write(to: target) else {
                self.fail(isKo ? "편집된 PDF 저장에 실패했습니다." : "Failed to save edited PDF.", gen: gen)
                return
            }
            let summary = isKo
                ? "편집본 PDF 저장 완료 (총 \(outDoc.pageCount)쪽)"
                : "Saved edited PDF (\(outDoc.pageCount) pages)"
            self.finish(summary: summary, paths: [target.path], gen: gen)
        }
    }

    // MARK: - PDF Merge

    func mergePDFs(urls: [URL], outputURL: URL? = nil) {
        guard urls.count >= 2 else {
            state = .failed(L10n.shared.language == .ko ? "합칠 PDF 파일을 2개 이상 선택해 주세요." : "Select at least 2 PDF files to merge.")
            return
        }
        beginJob(L10n.shared.language == .ko ? "PDF 합치는 중…" : "Merging PDFs…") { [weak self] gen in
            guard let self else { return }
            let merged = PDFDocument()
            var insertIndex = 0
            for (fileIdx, url) in urls.enumerated() {
                if self.isStale(gen) { return }
                guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                    self.fail(L10n.shared.language == .ko
                              ? "PDF를 읽을 수 없습니다: \(url.lastPathComponent)"
                              : "Could not read PDF: \(url.lastPathComponent)", gen: gen)
                    return
                }
                for pageIdx in 0..<doc.pageCount {
                    if let page = doc.page(at: pageIdx) {
                        merged.insert(page, at: insertIndex)
                        insertIndex += 1
                    }
                }
                self.updateProgress(Double(fileIdx + 1) / Double(urls.count), gen: gen)
            }
            if self.isStale(gen) { return }

            let target = outputURL ?? self.defaultOutputURL(
                stem: "\(urls[0].deletingPathExtension().lastPathComponent)_merged",
                ext: "pdf"
            )
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard merged.write(to: target) else {
                self.fail(L10n.shared.language == .ko ? "병합된 PDF 저장에 실패했습니다." : "Failed to write merged PDF.", gen: gen)
                return
            }
            let summary = L10n.shared.language == .ko
                ? "\(urls.count)개 PDF 병합 완료 (총 \(merged.pageCount)쪽)"
                : "Merged \(urls.count) PDFs (\(merged.pageCount) pages)"
            self.finish(summary: summary, paths: [target.path], gen: gen)
        }
    }

    // MARK: - PDF Split / Extract / Delete / Rotate

    func runPDFEdit(url: URL,
                    operation: PDFEditOperation,
                    pageRangeSpec: String,
                    splitEvery: Int,
                    rotateDegrees: Int) {
        beginJob(L10n.shared.language == .ko ? "PDF 편집 중…" : "Editing PDF…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                self.fail(L10n.shared.language == .ko ? "PDF를 읽을 수 없습니다." : "Could not open PDF file.", gen: gen)
                return
            }
            let total = doc.pageCount
            let stem = url.deletingPathExtension().lastPathComponent
            let outDir = self.ensuredOutputDirectory()

            switch operation {
            case .extract:
                guard let indices = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: total) else {
                    self.fail(self.invalidRangeMessage(total: total), gen: gen)
                    return
                }
                let outDoc = PDFDocument()
                for (i, pageIdx) in indices.enumerated() {
                    if self.isStale(gen) { return }
                    if let page = doc.page(at: pageIdx) {
                        outDoc.insert(page, at: i)
                    }
                    self.updateProgress(Double(i + 1) / Double(max(1, indices.count)), gen: gen)
                }
                if self.isStale(gen) { return }
                let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_extracted", ext: "pdf")
                guard outDoc.write(to: target) else {
                    self.fail("Failed to save extracted PDF.", gen: gen)
                    return
                }
                let msg = L10n.shared.language == .ko
                    ? "\(indices.count)쪽 추출 완료"
                    : "Extracted \(indices.count) pages"
                self.finish(summary: msg, paths: [target.path], gen: gen)

            case .splitEvery:
                let n = max(1, splitEvery)
                let chunks = PDFFileToolsSupport.splitChunks(totalPages: total, every: n)
                var paths: [String] = []
                for (idx, range) in chunks.enumerated() {
                    if self.isStale(gen) { return }
                    let part = PDFDocument()
                    for (offset, pageIdx) in range.enumerated() {
                        if let page = doc.page(at: pageIdx) {
                            part.insert(page, at: offset)
                        }
                    }
                    let label = range.lowerBound == range.upperBound
                        ? "p\(range.lowerBound + 1)"
                        : "p\(range.lowerBound + 1)-\(range.upperBound + 1)"
                    let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_\(label)", ext: "pdf")
                    guard part.write(to: target) else {
                        self.fail("Failed to save split PDF chunk \(idx + 1).", gen: gen)
                        return
                    }
                    paths.append(target.path)
                    self.updateProgress(Double(idx + 1) / Double(chunks.count), gen: gen)
                }
                let msg = L10n.shared.language == .ko
                    ? "\(paths.count)개 PDF 파일로 분할 완료"
                    : "Split into \(paths.count) PDF files"
                self.finish(summary: msg, paths: paths, gen: gen)

            case .delete:
                guard !pageRangeSpec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let toDelete = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: total) else {
                    self.fail(self.invalidRangeMessage(total: total), gen: gen)
                    return
                }
                let kept = PDFFileToolsSupport.remainingPages(totalPages: total, deleting: Set(toDelete))
                guard !kept.isEmpty else {
                    self.fail(L10n.shared.language == .ko ? "모든 페이지를 삭제할 수 없습니다." : "Cannot delete every page of the PDF.", gen: gen)
                    return
                }
                let outDoc = PDFDocument()
                for (i, pageIdx) in kept.enumerated() {
                    if self.isStale(gen) { return }
                    if let page = doc.page(at: pageIdx) {
                        outDoc.insert(page, at: i)
                    }
                    self.updateProgress(Double(i + 1) / Double(max(1, kept.count)), gen: gen)
                }
                if self.isStale(gen) { return }
                let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_edited", ext: "pdf")
                guard outDoc.write(to: target) else {
                    self.fail("Failed to save edited PDF.", gen: gen)
                    return
                }
                let msg = L10n.shared.language == .ko
                    ? "\(toDelete.count)쪽 삭제 완료 (남은 페이지 \(kept.count)쪽)"
                    : "Deleted \(toDelete.count) pages (\(kept.count) remaining)"
                self.finish(summary: msg, paths: [target.path], gen: gen)

            case .rotate:
                guard let indices = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: total) else {
                    self.fail(self.invalidRangeMessage(total: total), gen: gen)
                    return
                }
                let rotateSet = Set(indices)
                let outDoc = PDFDocument()
                for pageIdx in 0..<total {
                    if self.isStale(gen) { return }
                    guard let page = doc.page(at: pageIdx) else { continue }
                    if rotateSet.contains(pageIdx) {
                        page.rotation = (page.rotation + rotateDegrees) % 360
                    }
                    outDoc.insert(page, at: outDoc.pageCount)
                    self.updateProgress(Double(pageIdx + 1) / Double(max(1, total)), gen: gen)
                }
                if self.isStale(gen) { return }
                let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_rotated", ext: "pdf")
                guard outDoc.write(to: target) else {
                    self.fail("Failed to save rotated PDF.", gen: gen)
                    return
                }
                let msg = L10n.shared.language == .ko
                    ? "\(rotateSet.count)쪽을 \(rotateDegrees)° 회전 완료"
                    : "Rotated \(rotateSet.count) pages by \(rotateDegrees)°"
                self.finish(summary: msg, paths: [target.path], gen: gen)
            }
        }
    }

    // MARK: - PDF ↔ Images

    func exportPDFToImages(url: URL, pageRangeSpec: String, format: PDFExportImageFormat, dpi: Int) {
        beginJob(L10n.shared.language == .ko ? "PDF를 이미지로 변환 중…" : "Exporting PDF pages…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                self.fail(L10n.shared.language == .ko ? "PDF를 읽을 수 없습니다." : "Could not open PDF.", gen: gen)
                return
            }
            guard let indices = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: doc.pageCount) else {
                self.fail(self.invalidRangeMessage(total: doc.pageCount), gen: gen)
                return
            }
            let requestedScale = CGFloat(max(72, min(dpi, 300))) / 72.0
            let maxPixelDimension: CGFloat = 4096
            let outDir = self.ensuredOutputDirectory()
            let stem = url.deletingPathExtension().lastPathComponent
            let utType: CFString = (format == .png ? UTType.png.identifier : UTType.jpeg.identifier) as CFString
            var paths: [String] = []

            for (i, pageIdx) in indices.enumerated() {
                if self.isStale(gen) { return }
                guard let page = doc.page(at: pageIdx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                let longest = max(bounds.width, bounds.height, 1)
                let scale = min(requestedScale, maxPixelDimension / longest)
                let width = max(1, Int((bounds.width * scale).rounded()))
                let height = max(1, Int((bounds.height * scale).rounded()))
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                guard let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { continue }

                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: ctx)

                guard let cgImg = ctx.makeImage() else { continue }
                let target = PDFFileToolsSupport.uniqueOutputURL(
                    in: outDir,
                    stem: "\(stem)_p\(pageIdx + 1)",
                    ext: format.fileExtension
                )
                guard let dest = CGImageDestinationCreateWithURL(target as CFURL, utType, 1, nil) else { continue }
                let opts: CFDictionary = (format == .jpeg
                    ? [kCGImageDestinationLossyCompressionQuality: 0.9]
                    : [:]) as CFDictionary
                CGImageDestinationAddImage(dest, cgImg, opts)
                if CGImageDestinationFinalize(dest) {
                    paths.append(target.path)
                }
                self.updateProgress(Double(i + 1) / Double(indices.count), gen: gen)
            }

            guard !self.isStale(gen) else { return }
            guard !paths.isEmpty else {
                self.fail(L10n.shared.language == .ko ? "이미지 내보내기에 실패했습니다." : "Failed to export images.", gen: gen)
                return
            }
            let msg = L10n.shared.language == .ko
                ? "\(paths.count)쪽을 \(format.label) 이미지로 저장 완료"
                : "Exported \(paths.count) pages as \(format.label)"
            self.finish(summary: msg, paths: paths, gen: gen)
        }
    }

    func createPDFFromImages(urls: [URL]) {
        guard !urls.isEmpty else { return }
        beginJob(L10n.shared.language == .ko ? "이미지를 PDF로 합치는 중…" : "Building PDF from images…") { [weak self] gen in
            guard let self else { return }
            let outDoc = PDFDocument()
            for (idx, url) in urls.enumerated() {
                if self.isStale(gen) { return }
                guard let img = NSImage(contentsOf: url),
                      let page = PDFPage(image: img) else {
                    self.fail(L10n.shared.language == .ko
                              ? "이미지를 읽을 수 없습니다: \(url.lastPathComponent)"
                              : "Could not read image: \(url.lastPathComponent)", gen: gen)
                    return
                }
                outDoc.insert(page, at: outDoc.pageCount)
                self.updateProgress(Double(idx + 1) / Double(urls.count), gen: gen)
            }
            if self.isStale(gen) { return }
            let target = self.defaultOutputURL(
                stem: "\(urls[0].deletingPathExtension().lastPathComponent)_images",
                ext: "pdf"
            )
            guard outDoc.write(to: target) else {
                self.fail("Failed to write PDF.", gen: gen)
                return
            }
            let msg = L10n.shared.language == .ko
                ? "이미지 \(urls.count)장을 PDF로 합치기 완료"
                : "Combined \(urls.count) images into PDF"
            self.finish(summary: msg, paths: [target.path], gen: gen)
        }
    }

    // MARK: - Universal File Converter

    func convertFiles(urls: [URL],
                      targetFormat: FileConversionFormat,
                      imageQuality: Double = 0.88,
                      outputDirectoryOverride: URL? = nil,
                      onComplete: ((PDFFileToolsConvertOutcome) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        if state.isBusy {
            let msg = L10n.shared.language == .ko
                ? "다른 PDF·파일 변환 작업이 진행 중입니다."
                : "Another PDF or file conversion job is already running."
            onComplete?(.failure(msg))
            return
        }
        refreshTools()
        if targetFormat.requiresFFmpeg && ffmpegPath == nil {
            let msg = L10n.shared.language == .ko
                ? "영상·음성 변환에는 ffmpeg가 필요합니다. 터미널에서 `brew install ffmpeg` 실행 후 다시 시도해 주세요."
                : "Audio/video conversion requires ffmpeg (`brew install ffmpeg`)."
            state = .failed(msg)
            onComplete?(.failure(msg))
            return
        }
        beginJob(L10n.shared.language == .ko ? "파일 변환 중…" : "Converting files…") { [weak self] gen in
            guard let self else { return }
            let defaultOutDir = self.ensuredOutputDirectory()
            var outputs: [String] = []

            for (idx, src) in urls.enumerated() {
                if self.isStale(gen) { return }
                let ext = src.pathExtension.lowercased()
                guard let category = PDFFileToolsSupport.detectCategory(forExtension: ext) else {
                    let msg = "Unsupported source file: \(src.lastPathComponent)"
                    self.fail(msg, gen: gen)
                    DispatchQueue.main.async { onComplete?(.failure(msg)) }
                    return
                }
                let outDir: URL = {
                    if let override = outputDirectoryOverride,
                       FileManager.default.isWritableFile(atPath: override.path) {
                        return override
                    }
                    return defaultOutDir
                }()
                let dest = PDFFileToolsSupport.uniqueOutputURL(
                    in: outDir,
                    stem: src.deletingPathExtension().lastPathComponent,
                    ext: targetFormat.fileExtension
                )
                do {
                    switch category {
                    case .image:
                        try self.convertImage(src: src, dest: dest, target: targetFormat, quality: imageQuality)
                    case .document:
                        try self.convertDocument(src: src, dest: dest, target: targetFormat, gen: gen)
                    case .data:
                        try self.convertData(src: src, dest: dest, target: targetFormat)
                    case .audioVideo:
                        try self.convertMedia(src: src, dest: dest, target: targetFormat, gen: gen)
                    }
                    if self.isStale(gen) { return }
                    outputs.append(dest.path)
                    self.updateProgress(Double(idx + 1) / Double(urls.count), gen: gen)
                } catch {
                    if self.isStale(gen) { return }
                    let msg = "\(src.lastPathComponent): \(error.localizedDescription)"
                    self.fail(msg, gen: gen)
                    DispatchQueue.main.async { onComplete?(.failure(msg)) }
                    return
                }
            }

            let msg = L10n.shared.language == .ko
                ? "\(outputs.count)개 파일을 \(targetFormat.displayLabel) 형식으로 변환 완료"
                : "Converted \(outputs.count) file(s) to \(targetFormat.displayLabel)"
            self.finish(summary: msg, paths: outputs, gen: gen)
            let finalOutputs = outputs
            DispatchQueue.main.async { onComplete?(.success(finalOutputs)) }
        }
    }

    // MARK: - Converters

    private func convertImage(src: URL, dest: URL, target: FileConversionFormat, quality: Double) throws {
        if target == .pdf {
            guard let image = NSImage(contentsOf: src),
                  let page = PDFPage(image: image) else {
                throw simpleError("Could not decode image")
            }
            let doc = PDFDocument()
            doc.insert(page, at: 0)
            guard doc.write(to: dest) else { throw simpleError("Could not save PDF") }
            return
        }

        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw simpleError("Could not decode image")
        }
        let utType: UTType
        switch target {
        case .png: utType = .png
        case .jpeg: utType = .jpeg
        case .heic: utType = .heic
        case .tiff: utType = .tiff
        case .bmp: utType = .bmp
        default: throw simpleError("Unsupported image target \(target.rawValue)")
        }
        guard let destination = CGImageDestinationCreateWithURL(dest as CFURL, utType.identifier as CFString, 1, nil) else {
            throw simpleError("Could not create image destination")
        }
        var properties: [CFString: Any] = [:]
        if target == .jpeg || target == .heic {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.3), 1.0)
        }
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw simpleError("Image encoding failed")
        }
    }

    private func convertDocument(src: URL, dest: URL, target: FileConversionFormat, gen: UInt64) throws {
        let ext = src.pathExtension.lowercased()
        let isHWP = (ext == "hwp" || ext == "hwpx")
        let isMarkdown = (ext == "md" || ext == "markdown")

        if isHWP {
            try convertHWPDocument(src: src, dest: dest, target: target, gen: gen)
            return
        }

        // If source is Markdown, render to temporary HTML first (pure Swift, zero shell).
        var workingSource = src
        var tempFiles: [URL] = []
        defer {
            for tmp in tempFiles { try? FileManager.default.removeItem(at: tmp) }
        }

        if isMarkdown {
            let mdText = try String(contentsOf: src, encoding: .utf8)
            if target == .txt || target == .md {
                try mdText.write(to: dest, atomically: true, encoding: .utf8)
                return
            }
            let html = PDFFileToolsSupport.markdownToHTML(
                mdText,
                title: src.deletingPathExtension().lastPathComponent
            )
            if target == .html {
                try html.write(to: dest, atomically: true, encoding: .utf8)
                return
            }
            let tmpHTML = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsuite-md-\(UUID().uuidString).html")
            try html.write(to: tmpHTML, atomically: true, encoding: .utf8)
            tempFiles.append(tmpHTML)
            workingSource = tmpHTML
        }

        if target == .pdf {
            try renderDocumentToPDF(src: workingSource, dest: dest, tempFiles: &tempFiles, gen: gen)
            return
        }

        if target == .md {
            // Convert any non-HWP document into plain text via textutil and save as .md.
            try runAllowlistedProcess(
                executable: "/usr/bin/textutil",
                arguments: ["-convert", "txt", "-output", dest.path, "--", workingSource.path],
                gen: gen
            )
            return
        }

        let textutilFormat: String
        switch target {
        case .docx: textutilFormat = "docx"
        case .rtf: textutilFormat = "rtf"
        case .html: textutilFormat = "html"
        case .txt: textutilFormat = "txt"
        default: throw simpleError("Unsupported document target \(target.rawValue)")
        }

        try runAllowlistedProcess(
            executable: "/usr/bin/textutil",
            arguments: ["-convert", textutilFormat, "-output", dest.path, "--", workingSource.path],
            gen: gen
        )
    }

    private func convertHWPDocument(src: URL, dest: URL, target: FileConversionFormat, gen: UInt64) throws {
        let rawData = try Data(contentsOf: src)
        let title = src.deletingPathExtension().lastPathComponent

        do {
            let extracted = try HWPDocumentSupport.extract(from: rawData, title: title)
            switch target {
            case .txt:
                try extracted.plainText().write(to: dest, atomically: true, encoding: .utf8)
            case .md:
                try extracted.markdown().write(to: dest, atomically: true, encoding: .utf8)
            case .html:
                try extracted.safeHTML().write(to: dest, atomically: true, encoding: .utf8)
            case .pdf:
                try writeAttributedStringToA4PDF(extracted.attributedString(), dest: dest)
            case .rtf:
                let attr = extracted.attributedString()
                let data = try attr.data(
                    from: NSRange(location: 0, length: attr.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                try data.write(to: dest, options: .atomic)
            case .docx:
                let attr = extracted.attributedString()
                let data = try attr.data(
                    from: NSRange(location: 0, length: attr.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]
                )
                try data.write(to: dest, options: .atomic)
            default:
                throw simpleError("Unsupported HWP target format: \(target.rawValue)")
            }
        } catch HWPDocumentSupport.HWPError.legacyHWP97 {
            try convertLegacyHWP97WithLibreOffice(src: src, dest: dest, target: target, gen: gen)
        }
    }

    private func convertLegacyHWP97WithLibreOffice(src: URL, dest: URL, target: FileConversionFormat, gen: UInt64) throws {
        let candidates = [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice",
        ]
        guard let soffice = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw HWPDocumentSupport.HWPError.legacyHWP97
        }
        let libreTarget: String
        switch target {
        case .pdf: libreTarget = "pdf"
        case .docx: libreTarget = "docx"
        case .rtf: libreTarget = "rtf"
        case .html: libreTarget = "html"
        case .txt, .md: libreTarget = "txt"
        default: throw simpleError("Unsupported legacy HWP target \(target.rawValue)")
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-lo-\(UUID().uuidString)", isDirectory: true)
        let profileDir = workDir.appendingPathComponent("profile", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let result = BoundedProcessRunner.run(
            soffice,
            [
                "-env:UserInstallation=\(profileDir.absoluteString)",
                "--headless",
                "--norestore",
                "--nodefault",
                "--convert-to", libreTarget,
                "--outdir", outDir.path,
                src.path,
            ],
            timeout: 45,
            maxOutputBytes: 64 * 1024
        )
        if isStale(gen) { throw simpleError("Cancelled") }
        guard !result.timedOut, result.status == 0 else {
            throw simpleError("LibreOffice HWP97 변환에 실패했습니다.")
        }
        let expectedStem = src.deletingPathExtension().lastPathComponent
        let produced = (try? FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil))?
            .first(where: { $0.deletingPathExtension().lastPathComponent == expectedStem })
            ?? (try? FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil))?.first
        guard let produced else {
            throw simpleError("LibreOffice 변환 결과 파일을 찾지 못했습니다.")
        }
        if FileManager.default.fileExists(atPath: dest.path) {
            try? FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.moveItem(at: produced, to: dest)
    }

    private func renderDocumentToPDF(src: URL, dest: URL, tempFiles: inout [URL], gen: UInt64) throws {
        let ext = src.pathExtension.lowercased()
        let attributed: NSAttributedString

        if ext == "txt" {
            let plain = try String(contentsOf: src, encoding: .utf8)
            attributed = NSAttributedString(
                string: plain,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.black,
                ]
            )
        } else {
            // Convert DOCX/DOC/HTML into RTF via macOS native textutil so NSAttributedString loads reliably off-main.
            let rtfURL: URL
            if ext == "rtf" {
                rtfURL = src
            } else {
                let tmpRTF = FileManager.default.temporaryDirectory
                    .appendingPathComponent("macsuite-rtf-\(UUID().uuidString).rtf")
                try runAllowlistedProcess(
                    executable: "/usr/bin/textutil",
                    arguments: ["-convert", "rtf", "-output", tmpRTF.path, "--", src.path],
                    gen: gen
                )
                tempFiles.append(tmpRTF)
                rtfURL = tmpRTF
            }
            let data = try Data(contentsOf: rtfURL)
            attributed = try NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            )
        }

        try writeAttributedStringToA4PDF(attributed, dest: dest)
    }

    /// Paginates an `NSAttributedString` cleanly across A4 pages via CoreText (`CTFramesetter`).
    /// Runs safely on any background thread with zero print panels.
    private func writeAttributedStringToA4PDF(_ attributed: NSAttributedString, dest: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 595.28, height: 841.89) // A4 points
        let margin: CGFloat = 48
        let contentRect = mediaBox.insetBy(dx: margin, dy: margin)
        guard let ctx = CGContext(dest as CFURL, mediaBox: &mediaBox, nil) else {
            throw simpleError("Could not create PDF context")
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let totalLength = attributed.length
        var currentIndex = 0

        if totalLength == 0 {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
            ctx.closePDF()
            return
        }

        while currentIndex < totalLength {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)

            let path = CGMutablePath()
            path.addRect(contentRect)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
            CTFrameDraw(frame, ctx)

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()
            if visibleRange.length <= 0 {
                break
            }
            currentIndex += visibleRange.length
        }
        ctx.closePDF()
    }

    private func convertData(src: URL, dest: URL, target: FileConversionFormat) throws {
        let ext = src.pathExtension.lowercased()
        let rawData = try Data(contentsOf: src)

        if ext == "plist" && target == .json {
            let obj = try PropertyListSerialization.propertyList(from: rawData, options: [], format: nil)
            guard JSONSerialization.isValidJSONObject(obj) else {
                throw simpleError("Property list contains non-JSON types (such as Date or Data)")
            }
            let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: dest, options: .atomic)
            return
        }

        if ext == "json" && target == .plist {
            let obj = try JSONSerialization.jsonObject(with: rawData)
            let out = try PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0)
            try out.write(to: dest, options: .atomic)
            return
        }

        if (ext == "csv" || ext == "tsv") && target == .json {
            let text = String(decoding: rawData, as: UTF8.self)
            let delim: Character = (ext == "tsv") ? "\t" : ","
            guard let json = PDFFileToolsSupport.delimitedToJSON(text, delimiter: delim) else {
                throw simpleError("Could not parse delimited data")
            }
            try json.write(to: dest, options: .atomic)
            return
        }

        if ext == "json" && (target == .csv || target == .tsv) {
            let delim: Character = (target == .tsv) ? "\t" : ","
            guard let table = PDFFileToolsSupport.jsonToDelimited(rawData, delimiter: delim) else {
                throw simpleError("JSON must be an object or array of objects")
            }
            try table.write(to: dest, atomically: true, encoding: .utf8)
            return
        }

        if (ext == "csv" && target == .tsv) || (ext == "tsv" && target == .csv) {
            let text = String(decoding: rawData, as: UTF8.self)
            let srcDelim: Character = (ext == "tsv") ? "\t" : ","
            let dstDelim: Character = (target == .tsv) ? "\t" : ","
            let rows = PDFFileToolsSupport.parseDelimited(text, delimiter: srcDelim)
            let formatted = PDFFileToolsSupport.formatDelimited(rows, delimiter: dstDelim)
            try formatted.write(to: dest, atomically: true, encoding: .utf8)
            return
        }

        throw simpleError("Unsupported conversion \(ext) -> \(target.rawValue)")
    }

    private func convertMedia(src: URL, dest: URL, target: FileConversionFormat, gen: UInt64) throws {
        guard let ffmpeg = ffmpegPath else {
            throw simpleError("ffmpeg not installed")
        }
        let args = PDFFileToolsSupport.ffmpegConvertArguments(
            inputPath: src.path,
            outputPath: dest.path,
            targetFormat: target
        )
        try runAllowlistedProcess(executable: ffmpeg, arguments: args, gen: gen)
    }

    // MARK: - Process & State Helpers

    private func runAllowlistedProcess(executable: String, arguments: [String], gen: UInt64) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        processLock.lock()
        if jobGeneration != gen {
            processLock.unlock()
            throw simpleError("Cancelled")
        }
        activeProcess = proc
        processLock.unlock()

        defer {
            processLock.lock()
            if activeProcess === proc { activeProcess = nil }
            processLock.unlock()
        }

        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            let detail = String(decoding: errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw simpleError(detail.isEmpty ? "Process exited with status \(proc.terminationStatus)" : String(detail.prefix(240)))
        }
    }

    private func beginJob(_ message: String, work: @escaping (UInt64) -> Void) {
        processLock.lock()
        jobGeneration &+= 1
        let gen = jobGeneration
        let previous = activeProcess
        activeProcess = nil
        processLock.unlock()
        previous?.terminate()

        state = .working(message, progress: nil)
        workQueue.async {
            work(gen)
        }
    }

    private func isStale(_ gen: UInt64) -> Bool {
        processLock.lock()
        let stale = (jobGeneration != gen)
        processLock.unlock()
        return stale
    }

    private func updateProgress(_ value: Double, gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            if case let .working(label, _) = self.state {
                self.state = .working(label, progress: min(max(value, 0), 1))
            }
        }
    }

    private func finish(summary: String, paths: [String], gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            self.state = .finished(summary, paths: paths)
            let now = Date()
            for path in paths.prefix(8).reversed() {
                let item = PDFFileToolOutput(
                    title: (path as NSString).lastPathComponent,
                    path: path,
                    createdAt: now
                )
                self.recentOutputs.insert(item, at: 0)
            }
            if self.recentOutputs.count > 12 {
                self.recentOutputs.removeLast(self.recentOutputs.count - 12)
            }
        }
    }

    private func fail(_ message: String, gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            self.state = .failed(message)
        }
    }

    private func ensuredOutputDirectory() -> URL {
        let dir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func defaultOutputURL(stem: String, ext: String) -> URL {
        PDFFileToolsSupport.uniqueOutputURL(in: ensuredOutputDirectory(), stem: stem, ext: ext)
    }

    private func invalidRangeMessage(total: Int) -> String {
        L10n.shared.language == .ko
            ? "올바르지 않은 페이지 범위입니다. 1~\(total) 사이의 숫자로 입력해 주세요 (예: 1-3, 5)."
            : "Invalid page range. Enter numbers between 1 and \(total) (e.g. 1-3, 5)."
    }

    private func simpleError(_ message: String) -> NSError {
        NSError(domain: "com.wmyung.macsuite.pdf-file-tools", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
