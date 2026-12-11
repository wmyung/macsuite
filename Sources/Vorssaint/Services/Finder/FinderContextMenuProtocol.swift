// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CryptoKit
import Darwin
import Foundation

/// Action dispatched from the embedded Finder Sync Extension (`MacSuite >`)
/// to the host `MacSuite.app` process.
enum FinderContextActionKind: String, Codable, Equatable {
    case copyAbsolutePath
    case addToShelf
    case shareFile
    case quickConvert
    case openFileConverter
    case pdfVisualEdit
    case pdfMerge
    case pdfSplitEdit
    case pdfToImages
    case imagesToPDF
    case mediaCompressImage
    case mediaCompressVideo
    case mediaMakeGIF
    case imageOCR
    case uninstallApp
    case archiveSmartExtract
    case archiveExtractHere
    case archivePreview
    case archiveQuickZip
    case archiveCompressWithOptions
    case archiveCompressEachZip

    /// Immediate background actions never steal focus from Finder.
    var isImmediateBackgroundAction: Bool {
        switch self {
        case .copyAbsolutePath, .addToShelf, .quickConvert, .imageOCR,
             .archiveSmartExtract, .archiveExtractHere, .archiveQuickZip, .archiveCompressEachZip:
            return true
        case .shareFile, .openFileConverter, .pdfVisualEdit, .pdfMerge, .pdfSplitEdit,
             .pdfToImages, .imagesToPDF, .mediaCompressImage, .mediaCompressVideo,
             .mediaMakeGIF, .uninstallApp, .archivePreview, .archiveCompressWithOptions:
            return false
        }
    }
}

/// Mirror of user preferences and Feature Hub availability written by the host
/// app so the sandboxed Finder Sync Extension can build an accurate, localized
/// context menu with zero cross-container preference access.
struct FinderContextMenuConfig: Codable, Equatable {
    var enabled: Bool = true
    var languageCode: String = "ko"

    // User-configurable visibility & layout toggles
    var showCopyPath: Bool = true
    var topLevelCopyPath: Bool = true
    var flattenSubmenu: Bool = false
    var showArchiveTools: Bool = true
    var showShelf: Bool = true
    var showFileShare: Bool = true
    var showQuickConvert: Bool = true
    var showFileConverter: Bool = true
    var showPDFTools: Bool = true
    var showMediaTools: Bool = true
    var showImageOCR: Bool = true
    var showAppUninstaller: Bool = true

    // Feature Hub availability mirror (disabled features stay hidden)
    var availableShelf: Bool = true
    var availableFileShare: Bool = true
    var availablePDFFileTools: Bool = true
    var availableMediaTools: Bool = true
    var availableScreenOCR: Bool = true
    var availableUninstaller: Bool = true

    init(
        enabled: Bool = true,
        languageCode: String = "ko",
        showCopyPath: Bool = true,
        topLevelCopyPath: Bool = true,
        flattenSubmenu: Bool = false,
        showArchiveTools: Bool = true,
        showShelf: Bool = true,
        showFileShare: Bool = true,
        showQuickConvert: Bool = true,
        showFileConverter: Bool = true,
        showPDFTools: Bool = true,
        showMediaTools: Bool = true,
        showImageOCR: Bool = true,
        showAppUninstaller: Bool = true,
        availableShelf: Bool = true,
        availableFileShare: Bool = true,
        availablePDFFileTools: Bool = true,
        availableMediaTools: Bool = true,
        availableScreenOCR: Bool = true,
        availableUninstaller: Bool = true
    ) {
        self.enabled = enabled
        self.languageCode = languageCode
        self.showCopyPath = showCopyPath
        self.topLevelCopyPath = topLevelCopyPath
        self.flattenSubmenu = flattenSubmenu
        self.showArchiveTools = showArchiveTools
        self.showShelf = showShelf
        self.showFileShare = showFileShare
        self.showQuickConvert = showQuickConvert
        self.showFileConverter = showFileConverter
        self.showPDFTools = showPDFTools
        self.showMediaTools = showMediaTools
        self.showImageOCR = showImageOCR
        self.showAppUninstaller = showAppUninstaller
        self.availableShelf = availableShelf
        self.availableFileShare = availableFileShare
        self.availablePDFFileTools = availablePDFFileTools
        self.availableMediaTools = availableMediaTools
        self.availableScreenOCR = availableScreenOCR
        self.availableUninstaller = availableUninstaller
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        languageCode = try c.decodeIfPresent(String.self, forKey: .languageCode) ?? "ko"
        showCopyPath = try c.decodeIfPresent(Bool.self, forKey: .showCopyPath) ?? true
        topLevelCopyPath = try c.decodeIfPresent(Bool.self, forKey: .topLevelCopyPath) ?? true
        flattenSubmenu = try c.decodeIfPresent(Bool.self, forKey: .flattenSubmenu) ?? false
        showArchiveTools = try c.decodeIfPresent(Bool.self, forKey: .showArchiveTools) ?? true
        showShelf = try c.decodeIfPresent(Bool.self, forKey: .showShelf) ?? true
        showFileShare = try c.decodeIfPresent(Bool.self, forKey: .showFileShare) ?? true
        showQuickConvert = try c.decodeIfPresent(Bool.self, forKey: .showQuickConvert) ?? true
        showFileConverter = try c.decodeIfPresent(Bool.self, forKey: .showFileConverter) ?? true
        showPDFTools = try c.decodeIfPresent(Bool.self, forKey: .showPDFTools) ?? true
        showMediaTools = try c.decodeIfPresent(Bool.self, forKey: .showMediaTools) ?? true
        showImageOCR = try c.decodeIfPresent(Bool.self, forKey: .showImageOCR) ?? true
        showAppUninstaller = try c.decodeIfPresent(Bool.self, forKey: .showAppUninstaller) ?? true
        availableShelf = try c.decodeIfPresent(Bool.self, forKey: .availableShelf) ?? true
        availableFileShare = try c.decodeIfPresent(Bool.self, forKey: .availableFileShare) ?? true
        availablePDFFileTools = try c.decodeIfPresent(Bool.self, forKey: .availablePDFFileTools) ?? true
        availableMediaTools = try c.decodeIfPresent(Bool.self, forKey: .availableMediaTools) ?? true
        availableScreenOCR = try c.decodeIfPresent(Bool.self, forKey: .availableScreenOCR) ?? true
        availableUninstaller = try c.decodeIfPresent(Bool.self, forKey: .availableUninstaller) ?? true
    }

    var isKorean: Bool {
        languageCode.lowercased().hasPrefix("ko")
    }
}

/// Signed request payload carried from the sandboxed Finder Sync Extension to
/// the host app via an atomic file drop in `FinderSync/requests/<uuid>.json`.
struct FinderContextMenuRequest: Codable, Equatable {
    let id: String
    let action: FinderContextActionKind
    let targetFormat: String?
    let paths: [String]
    let timestamp: TimeInterval
    let hmacHex: String
}

/// One concrete menu row inside Finder's `MacSuite >` submenu.
/// Uses integer `tag` dispatch because FinderSync XPC drops `representedObject`
/// and closures across the extension boundary.
struct FinderContextMenuEntry: Equatable {
    let tag: Int
    let action: FinderContextActionKind
    let targetFormat: String?
    let title: String
    let symbolName: String
    let group: Int
}

/// Partitioned Finder context menu layout: items promoted directly to Finder's
/// top-level right-click menu vs. items grouped inside the `MacSuite >` submenu.
struct FinderContextMenuLayout: Equatable {
    let topLevelEntries: [FinderContextMenuEntry]
    let submenuEntries: [FinderContextMenuEntry]

    var isEmpty: Bool {
        topLevelEntries.isEmpty && submenuEntries.isEmpty
    }
}

/// Stable tag bijection for FinderSync `NSMenuItem.tag` dispatch.
enum FinderContextMenuTag {
    static let copyAbsolutePath = 90
    static let copyContainerPath = 91
    static let addToShelf = 100
    static let shareFile = 110
    static let openFileConverter = 200

    static let quickConvertBase = 210
    static let quickConvertFormats: [String] = [
        "pdf", "png", "jpeg", "heic", "docx", "txt", "md", "html",
        "json", "csv", "tsv", "mp4", "mp3", "m4a", "wav",
    ]

    static let pdfVisualEdit = 300
    static let pdfMerge = 301
    static let pdfSplitEdit = 302
    static let pdfToImages = 303
    static let imagesToPDF = 304

    static let mediaCompressImage = 400
    static let mediaCompressVideo = 401
    static let mediaMakeGIF = 402
    static let imageOCR = 410

    static let uninstallApp = 500

    static let archiveSmartExtract = 600
    static let archiveExtractHere = 601
    static let archivePreview = 602
    static let archiveQuickZip = 603
    static let archiveCompressWithOptions = 604
    static let archiveCompressEachZip = 605

    static func tag(for action: FinderContextActionKind, targetFormat: String? = nil) -> Int? {
        switch action {
        case .copyAbsolutePath: return copyAbsolutePath
        case .addToShelf: return addToShelf
        case .shareFile: return shareFile
        case .openFileConverter: return openFileConverter
        case .quickConvert:
            guard let fmt = targetFormat?.lowercased(),
                  let idx = quickConvertFormats.firstIndex(of: fmt) else { return nil }
            return quickConvertBase + idx
        case .pdfVisualEdit: return pdfVisualEdit
        case .pdfMerge: return pdfMerge
        case .pdfSplitEdit: return pdfSplitEdit
        case .pdfToImages: return pdfToImages
        case .imagesToPDF: return imagesToPDF
        case .mediaCompressImage: return mediaCompressImage
        case .mediaCompressVideo: return mediaCompressVideo
        case .mediaMakeGIF: return mediaMakeGIF
        case .imageOCR: return imageOCR
        case .uninstallApp: return uninstallApp
        case .archiveSmartExtract: return archiveSmartExtract
        case .archiveExtractHere: return archiveExtractHere
        case .archivePreview: return archivePreview
        case .archiveQuickZip: return archiveQuickZip
        case .archiveCompressWithOptions: return archiveCompressWithOptions
        case .archiveCompressEachZip: return archiveCompressEachZip
        }
    }

    static func decode(tag: Int) -> (action: FinderContextActionKind, targetFormat: String?)? {
        switch tag {
        case copyAbsolutePath, copyContainerPath: return (.copyAbsolutePath, nil)
        case addToShelf: return (.addToShelf, nil)
        case shareFile: return (.shareFile, nil)
        case openFileConverter: return (.openFileConverter, nil)
        case pdfVisualEdit: return (.pdfVisualEdit, nil)
        case pdfMerge: return (.pdfMerge, nil)
        case pdfSplitEdit: return (.pdfSplitEdit, nil)
        case pdfToImages: return (.pdfToImages, nil)
        case imagesToPDF: return (.imagesToPDF, nil)
        case mediaCompressImage: return (.mediaCompressImage, nil)
        case mediaCompressVideo: return (.mediaCompressVideo, nil)
        case mediaMakeGIF: return (.mediaMakeGIF, nil)
        case imageOCR: return (.imageOCR, nil)
        case uninstallApp: return (.uninstallApp, nil)
        case archiveSmartExtract: return (.archiveSmartExtract, nil)
        case archiveExtractHere: return (.archiveExtractHere, nil)
        case archivePreview: return (.archivePreview, nil)
        case archiveQuickZip: return (.archiveQuickZip, nil)
        case archiveCompressWithOptions: return (.archiveCompressWithOptions, nil)
        case archiveCompressEachZip: return (.archiveCompressEachZip, nil)
        default:
            let offset = tag - quickConvertBase
            if offset >= 0, offset < quickConvertFormats.count {
                return (.quickConvert, quickConvertFormats[offset])
            }
            return nil
        }
    }
}

/// Pure, extension-only planner shared by the sandboxed Finder Sync Extension
/// and unit tests. Never touches the filesystem or file contents so it remains
/// instant and sandbox-safe on every right-click.
enum FinderContextMenuPlanner {
    static let archiveCompoundExtensions: [String] = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz4", ".tar.z",
        ".7z.001", ".zip.001", ".part1.rar", ".part01.rar", ".part001.rar",
    ]
    static let archiveSingleExtensions: Set<String> = [
        "zip", "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz", "tzst",
        "gz", "bz2", "xz", "zst", "lz4", "cab", "cpio", "xar",
        "lha", "lzh", "arj", "iso", "z01",
    ]

    static func isArchivePath(_ path: String) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        guard !name.isEmpty else { return false }
        for suffix in archiveCompoundExtensions where name.hasSuffix(suffix) && name.count > suffix.count {
            return true
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return archiveSingleExtensions.contains(ext)
    }
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp",
    ]
    static let documentExtensions: Set<String> = [
        "docx", "doc", "rtf", "html", "htm", "txt", "md", "markdown", "hwp", "hwpx",
    ]
    static let dataExtensions: Set<String> = [
        "csv", "tsv", "json", "plist",
    ]
    static let videoExtensions: Set<String> = [
        "mp4", "mov", "mkv", "webm", "avi", "m4v",
    ]
    static let audioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "flac", "ogg", "aac",
    ]
    static let mediaExtensions: Set<String> = videoExtensions.union(audioExtensions)

    private enum Category {
        case image, document, data, video, audio
    }

    private static func category(forExtension ext: String) -> Category? {
        if imageExtensions.contains(ext) { return .image }
        if documentExtensions.contains(ext) { return .document }
        if dataExtensions.contains(ext) { return .data }
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        return nil
    }

    /// Canonical format identifier matching `FileConversionFormat.rawValue`.
    private static func canonicalFormat(forExtension ext: String) -> String {
        switch ext {
        case "jpg": return "jpeg"
        case "heif": return "heic"
        case "tif": return "tiff"
        case "htm": return "html"
        case "markdown": return "md"
        default: return ext
        }
    }

    /// Prioritized quick-convert targets (max 3) shared across all selected items,
    /// omitting any target format that already matches every selected item.
    static func quickConvertTargets(forExtensions extensions: [String]) -> [String] {
        guard !extensions.isEmpty else { return [] }
        let categories = extensions.compactMap { category(forExtension: $0) }
        guard categories.count == extensions.count else { return [] }

        func candidates(for ext: String, category: Category) -> [String] {
            switch category {
            case .image:
                return ["pdf", "png", "jpeg", "heic"]
            case .document:
                return ["pdf", "docx", "txt", "md", "html"]
            case .data:
                if ext == "plist" { return ["json"] }
                if ext == "json" { return ["csv", "tsv"] }
                return ["json", "csv", "tsv"]
            case .audio:
                return ["mp3", "m4a", "wav"]
            case .video:
                return ["mp4", "mp3", "m4a"]
            }
        }

        var common = candidates(for: extensions[0], category: categories[0])
        for (ext, cat) in zip(extensions.dropFirst(), categories.dropFirst()) {
            let allowed = Set(candidates(for: ext, category: cat))
            common = common.filter { allowed.contains($0) }
        }
        let canonicalInputs = Set(extensions.map(canonicalFormat(forExtension:)))
        let filtered = common.filter { target in
            !(canonicalInputs.count == 1 && canonicalInputs.contains(target))
        }
        return Array(filtered.prefix(3))
    }

    static func formatDisplayLabel(_ format: String) -> String {
        switch format.lowercased() {
        case "jpeg": return "JPG"
        default: return format.uppercased()
        }
    }

    static func isEligibleUninstallApp(path: String) -> Bool {
        let lower = path.lowercased()
        guard lower.hasSuffix(".app") else { return false }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if standardized.hasPrefix("/System/") || standardized == "/System" {
            return false
        }
        let name = URL(fileURLWithPath: standardized).lastPathComponent.lowercased()
        if name == "macsuite.app" || name == "macsuite (developer).app" {
            return false
        }
        return true
    }

    static func entries(forPaths paths: [String], config: FinderContextMenuConfig) -> [FinderContextMenuEntry] {
        guard config.enabled,
              !paths.isEmpty,
              paths.count <= FinderContextMenuIPC.maxPathsPerRequest else { return [] }
        let isKo = config.isKorean
        let exts = paths.map { URL(fileURLWithPath: $0).pathExtension.lowercased() }
        let count = paths.count

        let allPDF = exts.allSatisfy { $0 == "pdf" }
        let allImages = exts.allSatisfy { imageExtensions.contains($0) }
        let allVideos = exts.allSatisfy { videoExtensions.contains($0) }
        let allArchives = paths.allSatisfy { isArchivePath($0) }
        let anyConvertible = exts.contains { category(forExtension: $0) != nil }

        var result: [FinderContextMenuEntry] = []

        // Group -1: Copy Absolute Path (works on any file, folder, or multi-selection)
        if config.showCopyPath {
            let title = isKo
                ? (count > 1 ? "절대 경로 복사 (\(count)개)" : "절대 경로 복사")
                : (count > 1 ? "Copy Absolute Paths (\(count))" : "Copy Absolute Path")
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.copyAbsolutePath,
                action: .copyAbsolutePath,
                targetFormat: nil,
                title: title,
                symbolName: "doc.on.doc",
                group: -1
            ))
        }

        // Group 0: Archive Manager (Bandizip / Keka-grade extract & compress)
        if config.showArchiveTools && config.availablePDFFileTools {
            if allArchives {
                let smartTitle = isKo
                    ? (count > 1 ? "스마트 압축 풀기 (\(count)개)" : "스마트 압축 풀기")
                    : (count > 1 ? "Smart Extract (\(count) Archives)" : "Smart Extract")
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.archiveSmartExtract,
                    action: .archiveSmartExtract,
                    targetFormat: nil,
                    title: smartTitle,
                    symbolName: "archivebox.fill",
                    group: 0
                ))
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.archiveExtractHere,
                    action: .archiveExtractHere,
                    targetFormat: nil,
                    title: isKo ? "여기에 바로 풀기" : "Extract Here",
                    symbolName: "arrow.down.doc",
                    group: 0
                ))
                if count == 1 {
                    result.append(FinderContextMenuEntry(
                        tag: FinderContextMenuTag.archivePreview,
                        action: .archivePreview,
                        targetFormat: nil,
                        title: isKo ? "압축 파일 미리보기…" : "Preview Archive…",
                        symbolName: "eye",
                        group: 0
                    ))
                }
            }
            let quickZipTitle = isKo
                ? (count > 1 ? "ZIP으로 빠르게 압축 (\(count)개)" : "ZIP으로 빠르게 압축")
                : (count > 1 ? "Quick Compress \(count) Items to ZIP" : "Quick Compress to ZIP")
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.archiveQuickZip,
                action: .archiveQuickZip,
                targetFormat: nil,
                title: quickZipTitle,
                symbolName: "doc.zipper",
                group: 0
            ))
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.archiveCompressWithOptions,
                action: .archiveCompressWithOptions,
                targetFormat: nil,
                title: isKo ? "압축 설정 · 암호 넣기…" : "Compress with Options & Password…",
                symbolName: "lock.doc",
                group: 0
            ))
            if count >= 2 && !allArchives {
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.archiveCompressEachZip,
                    action: .archiveCompressEachZip,
                    targetFormat: nil,
                    title: isKo ? "각 항목을 개별 ZIP으로 압축" : "Compress Each Item to Separate ZIP",
                    symbolName: "square.stack.3d.up",
                    group: 0
                ))
            }
        }

        // Group 1: Shelf & File Share (works on any file or folder)
        if config.showShelf && config.availableShelf {
            let title = isKo
                ? (count > 1 ? "선반에 담기 (\(count)개)" : "선반에 담기")
                : (count > 1 ? "Add \(count) Items to Shelf" : "Add to Shelf")
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.addToShelf,
                action: .addToShelf,
                targetFormat: nil,
                title: title,
                symbolName: "tray.and.arrow.down",
                group: 1
            ))
        }
        if config.showFileShare && config.availableFileShare {
            let title = isKo
                ? (count > 1 ? "임시 파일 전송 (\(count)개)…" : "임시 파일 전송…")
                : (count > 1 ? "Share \(count) Items via Link…" : "Share File Link…")
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.shareFile,
                action: .shareFile,
                targetFormat: nil,
                title: title,
                symbolName: "link.badge.plus",
                group: 1
            ))
        }

        // Group 2: Quick 1-click Convert & File Converter
        var offeredQuickPDF = false
        if config.showQuickConvert && config.availablePDFFileTools {
            let quickTargets = quickConvertTargets(forExtensions: exts)
            for target in quickTargets {
                guard let tag = FinderContextMenuTag.tag(for: .quickConvert, targetFormat: target) else { continue }
                if target == "pdf" { offeredQuickPDF = true }
                let label = formatDisplayLabel(target)
                let title = isKo ? "\(label)로 빠르게 변환" : "Quick Convert to \(label)"
                result.append(FinderContextMenuEntry(
                    tag: tag,
                    action: .quickConvert,
                    targetFormat: target,
                    title: title,
                    symbolName: "arrow.triangle.2.circlepath",
                    group: 2
                ))
            }
        }
        if config.showFileConverter && config.availablePDFFileTools && anyConvertible {
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.openFileConverter,
                action: .openFileConverter,
                targetFormat: nil,
                title: isKo ? "파일 변환기에서 열기…" : "Open in File Converter…",
                symbolName: "doc.badge.gearshape",
                group: 2
            ))
        }

        // Group 3: PDF Tools
        if config.showPDFTools && config.availablePDFFileTools {
            if allPDF {
                if count >= 2 {
                    result.append(FinderContextMenuEntry(
                        tag: FinderContextMenuTag.pdfMerge,
                        action: .pdfMerge,
                        targetFormat: nil,
                        title: isKo ? "PDF 병합하기 (\(count)개)…" : "Merge \(count) PDFs…",
                        symbolName: "doc.on.doc",
                        group: 3
                    ))
                    result.append(FinderContextMenuEntry(
                        tag: FinderContextMenuTag.pdfVisualEdit,
                        action: .pdfVisualEdit,
                        targetFormat: nil,
                        title: isKo ? "PDF 페이지 시각적 편집…" : "Visual PDF Page Editor…",
                        symbolName: "rectangle.grid.2x2",
                        group: 3
                    ))
                } else {
                    result.append(FinderContextMenuEntry(
                        tag: FinderContextMenuTag.pdfVisualEdit,
                        action: .pdfVisualEdit,
                        targetFormat: nil,
                        title: isKo ? "PDF 페이지 시각적 편집…" : "Visual PDF Page Editor…",
                        symbolName: "rectangle.grid.2x2",
                        group: 3
                    ))
                    result.append(FinderContextMenuEntry(
                        tag: FinderContextMenuTag.pdfSplitEdit,
                        action: .pdfSplitEdit,
                        targetFormat: nil,
                        title: isKo ? "PDF 분할 · 회전 · 삭제…" : "Split, Rotate or Delete Pages…",
                        symbolName: "scissors",
                        group: 3
                    ))
                    result.append(FinderContextMenuEntry(
                        tag: FinderContextMenuTag.pdfToImages,
                        action: .pdfToImages,
                        targetFormat: nil,
                        title: isKo ? "PDF를 이미지로 변환…" : "Export PDF to Images…",
                        symbolName: "photo.on.rectangle",
                        group: 3
                    ))
                }
            } else if allImages && (count >= 2 || !offeredQuickPDF) {
                let title = isKo
                    ? (count > 1 ? "이미지 \(count)장을 PDF로 합치기…" : "이미지를 PDF로 만들기…")
                    : (count > 1 ? "Combine \(count) Images into PDF…" : "Create PDF from Image…")
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.imagesToPDF,
                    action: .imagesToPDF,
                    targetFormat: nil,
                    title: title,
                    symbolName: "doc.richtext",
                    group: 3
                ))
            }
        }

        // Group 4: Media Optimization & Image OCR
        if config.showMediaTools && config.availableMediaTools {
            if allImages {
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.mediaCompressImage,
                    action: .mediaCompressImage,
                    targetFormat: nil,
                    title: isKo ? "이미지 압축하기…" : "Compress Images…",
                    symbolName: "photo.badge.arrow.down",
                    group: 4
                ))
            } else if allVideos && count == 1 {
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.mediaCompressVideo,
                    action: .mediaCompressVideo,
                    targetFormat: nil,
                    title: isKo ? "동영상 압축하기…" : "Compress Video…",
                    symbolName: "film",
                    group: 4
                ))
                result.append(FinderContextMenuEntry(
                    tag: FinderContextMenuTag.mediaMakeGIF,
                    action: .mediaMakeGIF,
                    targetFormat: nil,
                    title: isKo ? "GIF 만들기…" : "Create GIF…",
                    symbolName: "sparkles.rectangle.stack",
                    group: 4
                ))
            }
        }
        if config.showImageOCR && config.availableScreenOCR && allImages && count == 1 {
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.imageOCR,
                action: .imageOCR,
                targetFormat: nil,
                title: isKo ? "이미지에서 텍스트 추출 (OCR)" : "Extract Text from Image (OCR)",
                symbolName: "text.viewfinder",
                group: 4
            ))
        }

        // Group 5: App Uninstaller (single non-system, non-self .app bundle)
        if config.showAppUninstaller && config.availableUninstaller
            && count == 1 && isEligibleUninstallApp(path: paths[0]) {
            result.append(FinderContextMenuEntry(
                tag: FinderContextMenuTag.uninstallApp,
                action: .uninstallApp,
                targetFormat: nil,
                title: isKo ? "MacSuite로 앱 완전 제거…" : "Uninstall App with MacSuite…",
                symbolName: "trash",
                group: 5
            ))
        }

        return result
    }

    /// Formats one or more POSIX absolute paths for clipboard copy (standardized,
    /// newline-separated for multi-selection).
    static func formattedAbsolutePaths(for paths: [String]) -> String {
        paths
            .filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .joined(separator: "\n")
    }

    /// Validates and standardizes logical POSIX absolute paths without resolving
    /// symlinks (preserving paths like `/tmp/...` or symlinked folders, and
    /// allowing broken symlinks via `lstat` just like Finder's Copy as Pathname).
    static func validateExistingAbsolutePaths(
        for rawPaths: [String],
        fileManager: FileManager = .default
    ) -> (validPaths: [String], missingCount: Int) {
        var validPaths: [String] = []
        validPaths.reserveCapacity(rawPaths.count)
        for rawPath in rawPaths {
            guard rawPath.hasPrefix("/") else { continue }
            let standardized = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            var st = stat()
            if fileManager.fileExists(atPath: standardized) || lstat(standardized, &st) == 0 {
                validPaths.append(standardized)
            }
        }
        return (validPaths, rawPaths.count - validPaths.count)
    }

    /// Splits planned entries into top-level Finder right-click items and items
    /// nested inside the `MacSuite >` submenu according to user preferences.
    static func layout(
        forPaths paths: [String],
        config: FinderContextMenuConfig,
        isContainerBackground: Bool = false
    ) -> FinderContextMenuLayout {
        guard config.enabled,
              !paths.isEmpty,
              paths.count <= FinderContextMenuIPC.maxPathsPerRequest else {
            return FinderContextMenuLayout(topLevelEntries: [], submenuEntries: [])
        }
        if isContainerBackground {
            guard config.showCopyPath else {
                return FinderContextMenuLayout(topLevelEntries: [], submenuEntries: [])
            }
            let entry = FinderContextMenuEntry(
                tag: FinderContextMenuTag.copyContainerPath,
                action: .copyAbsolutePath,
                targetFormat: nil,
                title: config.isKorean ? "현재 폴더 절대 경로 복사" : "Copy Folder Path",
                symbolName: "doc.on.doc",
                group: -1
            )
            if config.flattenSubmenu || config.topLevelCopyPath {
                return FinderContextMenuLayout(topLevelEntries: [entry], submenuEntries: [])
            }
            return FinderContextMenuLayout(topLevelEntries: [], submenuEntries: [entry])
        }

        let allEntries = entries(forPaths: paths, config: config)
        guard !allEntries.isEmpty else {
            return FinderContextMenuLayout(topLevelEntries: [], submenuEntries: [])
        }
        if config.flattenSubmenu {
            return FinderContextMenuLayout(topLevelEntries: allEntries, submenuEntries: [])
        }
        if config.topLevelCopyPath {
            let promoted = allEntries.filter { $0.action == .copyAbsolutePath }
            let nested = allEntries.filter { $0.action != .copyAbsolutePath }
            return FinderContextMenuLayout(topLevelEntries: promoted, submenuEntries: nested)
        }
        return FinderContextMenuLayout(topLevelEntries: [], submenuEntries: allEntries)
    }
}

struct FinderExtensionProcessSnapshot: Equatable {
    let matchingPIDs: [pid_t]
    let hasDuplicates: Bool
}

enum FinderContextMenuExtensionStatus: Equatable {
    case active
    case disabledBySystem
    case notRegistered
    case bundleMissing

    private static func lineMatchesBundleID(_ line: String, extensionBundleID: String) -> Bool {
        guard let range = line.range(of: extensionBundleID) else { return false }
        if range.lowerBound > line.startIndex {
            let prev = line[line.index(before: range.lowerBound)]
            if !prev.isWhitespace { return false }
        }
        if range.upperBound < line.endIndex {
            let next = line[range.upperBound]
            if next != "(" && !next.isWhitespace { return false }
        }
        return true
    }

    static func parsePluginKitOutput(_ output: String, extensionBundleID: String) -> Self {
        var sawDisabled = false
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard lineMatchesBundleID(line, extensionBundleID: extensionBundleID) else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("+") { return .active }
            if trimmed.hasPrefix("-") { sawDisabled = true }
        }
        return sawDisabled ? .disabledBySystem : .notRegistered
    }

    /// Extracts all registered `.appex` paths for `extensionBundleID` from `pluginkit -m -v -A -D -i <id>` output.
    static func parsePluginKitRegisteredPaths(_ output: String, extensionBundleID: String) -> [String] {
        var seen = Set<String>()
        var paths: [String] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard lineMatchesBundleID(line, extensionBundleID: extensionBundleID) else { continue }
            let columns = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let path = columns.last(where: { $0.hasPrefix("/") }), !path.isEmpty {
                let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
                if seen.insert(normalized).inserted {
                    paths.append(normalized)
                }
            }
        }
        return paths
    }

    /// Returns true if `execPath` belongs strictly to this app's `MacSuiteFinderSync` executable
    /// (canonical path, stale registered path, update-swap sibling in the same install dir, or mounted DMG copy),
    /// while isolating Developer builds (`MacSuite (Developer).app`).
    static func isOwnedExtensionExecutablePath(
        _ execPath: String,
        canonicalExecutablePath: String,
        extraTargetExecutables: Set<String> = [],
        bundleName: String = "MacSuite.app"
    ) -> Bool {
        let normalized = URL(fileURLWithPath: execPath).standardizedFileURL.path
        let canonical = URL(fileURLWithPath: canonicalExecutablePath).standardizedFileURL.path
        if normalized == canonical || extraTargetExecutables.contains(normalized) {
            return true
        }
        let appexTail = "/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync"
        guard normalized.hasSuffix(appexTail) else { return false }
        let appPath = String(normalized.dropLast(appexTail.count))
        let appURL = URL(fileURLWithPath: appPath).standardizedFileURL
        let canonicalAppDir = URL(fileURLWithPath: canonical)
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // MacSuiteFinderSync.appex
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // MacSuite.app
            .deletingLastPathComponent() // /Applications
            .standardizedFileURL.path
        let parentDir = appURL.deletingLastPathComponent().path
        let candidateName = appURL.lastPathComponent
        let isSiblingSwap = (parentDir == canonicalAppDir) && (
            candidateName == ".\(bundleName).update-new"
            || candidateName == "\(bundleName).update-new"
            || candidateName == "\(bundleName).new"
            || candidateName == "\(bundleName).old"
            || candidateName.hasPrefix("\(bundleName).update-old")
        )
        let isMountedDMGCopy = appPath.hasPrefix("/Volumes/") && candidateName == bundleName
        return isSiblingSwap || isMountedDMGCopy
    }

    /// Pure classifier for enumerated `(pid, liveExecutablePath)` pairs (from Darwin `proc_listallpids` + `proc_pidpath`).
    /// Flags `hasDuplicates == true` whenever any process runs from a non-canonical/stale bundle path OR
    /// more than 2 canonical instances are alive (macOS normally runs at most 1 Finder + 1 Open/Save panel instance).
    static func analyzeLiveExtensionProcesses(
        processes: [(pid: pid_t, executablePath: String)],
        canonicalExecutablePath: String,
        extraTargetExecutables: [String] = [],
        bundleName: String = "MacSuite.app"
    ) -> FinderExtensionProcessSnapshot {
        let canonical = URL(fileURLWithPath: canonicalExecutablePath).standardizedFileURL.path
        let extras = Set(extraTargetExecutables.map { URL(fileURLWithPath: $0).standardizedFileURL.path })

        var matchingPIDs: [pid_t] = []
        var canonicalCount = 0
        var hasStalePathProcess = false

        for entry in processes where entry.pid > 1 {
            let normPath = URL(fileURLWithPath: entry.executablePath).standardizedFileURL.path
            if normPath == canonical {
                matchingPIDs.append(entry.pid)
                canonicalCount += 1
                continue
            }
            if isOwnedExtensionExecutablePath(
                normPath,
                canonicalExecutablePath: canonical,
                extraTargetExecutables: extras,
                bundleName: bundleName
            ) {
                matchingPIDs.append(entry.pid)
                hasStalePathProcess = true
            }
        }

        return FinderExtensionProcessSnapshot(
            matchingPIDs: matchingPIDs,
            hasDuplicates: hasStalePathProcess || canonicalCount > 2
        )
    }

    /// Analyzes `ps -ww -axo pid=,command=` output for running `MacSuiteFinderSync` extension processes.
    static func analyzeRunningExtensionProcesses(
        psOutput: String,
        canonicalExecutablePath: String,
        extraTargetExecutables: [String] = [],
        bundleName: String = "MacSuite.app"
    ) -> FinderExtensionProcessSnapshot {
        let canonical = URL(fileURLWithPath: canonicalExecutablePath).standardizedFileURL.path
        let extras = Set(extraTargetExecutables.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let appexTail = "/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync"

        var processes: [(pid: pid_t, executablePath: String)] = []

        for rawLine in psOutput.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard let spaceIdx = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let pidStr = String(trimmed[..<spaceIdx])
            let cmd = trimmed[spaceIdx...].trimmingCharacters(in: .whitespaces)
            guard let pid = pid_t(pidStr), pid > 1 else { continue }

            if cmd == canonical || cmd.hasPrefix(canonical + " ") {
                processes.append((pid, canonical))
                continue
            }
            if let matchedExtra = extras.first(where: { cmd == $0 || cmd.hasPrefix($0 + " ") }) {
                processes.append((pid, matchedExtra))
                continue
            }
            if let tailRange = cmd.range(of: appexTail) {
                let execEnd = tailRange.upperBound
                let nextIsBoundary = (execEnd == cmd.endIndex) || cmd[execEnd] == " "
                if nextIsBoundary {
                    processes.append((pid, String(cmd[..<execEnd])))
                }
            }
        }

        return analyzeLiveExtensionProcesses(
            processes: processes,
            canonicalExecutablePath: canonical,
            extraTargetExecutables: Array(extras),
            bundleName: bundleName
        )
    }
}

/// Shared file-drop + HMAC-authenticated IPC helper used by both `MacSuite.app`
/// and `MacSuiteFinderSync.appex`.
enum FinderContextMenuIPC {
    static let maxRequestBytes = 4_194_304
    static let maxPathsPerRequest = 500
    static let liveFreshnessSeconds: TimeInterval = 60
    static let launchDrainFreshnessSeconds: TimeInterval = 180

    static func extensionBundleID(forHostBundleID hostBundleID: String) -> String {
        hostBundleID + ".finder-sync"
    }

    static func hostBundleID(forExtensionBundleID extBundleID: String) -> String {
        let suffix = ".finder-sync"
        if extBundleID.hasSuffix(suffix) {
            return String(extBundleID.dropLast(suffix.count))
        }
        return "com.wmyung.macsuite"
    }

    static func urlScheme(forHostBundleID hostBundleID: String) -> String {
        hostBundleID.hasSuffix(".dev") ? "macsuite-dev" : "macsuite"
    }

    static func doorbellURL(hostBundleID: String, requestID: String) -> URL? {
        guard UUID(uuidString: requestID) != nil else { return nil }
        let scheme = urlScheme(forHostBundleID: hostBundleID)
        return URL(string: "\(scheme)://finder-request/\(requestID)")
    }

    static func parseDoorbellRequestID(from url: URL, expectedHostBundleID: String) -> String? {
        guard url.scheme?.lowercased() == urlScheme(forHostBundleID: expectedHostBundleID),
              url.host?.lowercased() == "finder-request" else { return nil }
        let candidate = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !candidate.isEmpty,
              !candidate.contains("/"),
              UUID(uuidString: candidate) != nil else { return nil }
        return candidate
    }

    /// Resolves the user's real home directory even when running inside App Sandbox
    /// (where `NSHomeDirectory()` points inside `~/Library/Containers/<id>/Data`).
    static func realHomeDirectory() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func ipcDirectory(hostBundleID: String, home: URL = realHomeDirectory()) -> URL {
        home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(hostBundleID, isDirectory: true)
            .appendingPathComponent("FinderSync", isDirectory: true)
    }

    static func configURL(in ipcDir: URL) -> URL {
        ipcDir.appendingPathComponent("config.json", isDirectory: false)
    }

    static func secretURL(in ipcDir: URL) -> URL {
        ipcDir.appendingPathComponent("ipc-secret.bin", isDirectory: false)
    }

    static func requestsDirectory(in ipcDir: URL) -> URL {
        ipcDir.appendingPathComponent("requests", isDirectory: true)
    }

    static func tmpDirectory(in ipcDir: URL) -> URL {
        ipcDir.appendingPathComponent("tmp", isDirectory: true)
    }

    /// Verifies that `url` is an existing real directory (not a symlink) owned
    /// by the current UID, returning an open `O_DIRECTORY | O_NOFOLLOW` descriptor
    /// for safe relative operations (`fchmod`, `openat`, `unlinkat`).
    private static func openOwnedDirectory(_ url: URL) -> Int32? {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == getuid() else {
            _ = close(fd)
            return nil
        }
        return fd
    }

    private static func openOwnedSubdirectory(named name: String, in parentFD: Int32) -> Int32? {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return nil }
        let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == getuid() else {
            _ = close(fd)
            return nil
        }
        return fd
    }

    private static func listDirectoryNames(in dirFD: Int32) -> [String] {
        let dupFD = dup(dirFD)
        guard dupFD >= 0 else { return [] }
        guard let dirp = fdopendir(dupFD) else {
            _ = close(dupFD)
            return []
        }
        defer { _ = closedir(dirp) }
        var names: [String] = []
        while let entry = readdir(dirp) {
            let name = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." {
                names.append(name)
            }
        }
        return names.sorted()
    }

    static func ensureDirectories(in ipcDir: URL) throws {
        let fm = FileManager.default
        let attrs: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        var st = stat()
        if lstat(ipcDir.path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else {
                throw POSIXError(.EACCES)
            }
        } else {
            try fm.createDirectory(at: ipcDir, withIntermediateDirectories: true, attributes: attrs)
        }
        guard let ipcFD = openOwnedDirectory(ipcDir) else {
            throw POSIXError(.EACCES)
        }
        defer { _ = close(ipcFD) }
        _ = fchmod(ipcFD, 0o700)
        for sub in ["requests", "tmp"] {
            if mkdirat(ipcFD, sub, 0o700) != 0 && errno != EEXIST {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard let subFD = openOwnedSubdirectory(named: sub, in: ipcFD) else {
                throw POSIXError(.EACCES)
            }
            _ = fchmod(subFD, 0o700)
            _ = close(subFD)
        }
    }

    /// Loads or generates the 32-byte per-install IPC secret (`0600`).
    static func loadOrCreateSecret(in ipcDir: URL) -> Data? {
        if let existing = readSecret(in: ipcDir) {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        let data = Data(bytes)
        do {
            try ensureDirectories(in: ipcDir)
            try writeFileAtomically(data: data, named: "ipc-secret.bin", inSubdir: nil, ipcDir: ipcDir, mode: 0o600)
            return data
        } catch {
            return nil
        }
    }

    static func readSecret(in ipcDir: URL) -> Data? {
        guard let dirFD = openOwnedDirectory(ipcDir) else { return nil }
        defer { _ = close(dirFD) }
        guard let data = readRegularFileOwnedByCurrentUser(named: "ipc-secret.bin", inDirFD: dirFD, maxBytes: 128),
              data.count == 32 else { return nil }
        return data
    }

    static func writeConfig(_ config: FinderContextMenuConfig, in ipcDir: URL) throws {
        try ensureDirectories(in: ipcDir)
        let data = try JSONEncoder().encode(config)
        try writeFileAtomically(data: data, named: "config.json", inSubdir: nil, ipcDir: ipcDir, mode: 0o600)
    }

    static func readConfig(in ipcDir: URL) -> FinderContextMenuConfig? {
        guard let dirFD = openOwnedDirectory(ipcDir) else { return nil }
        defer { _ = close(dirFD) }
        guard let data = readRegularFileOwnedByCurrentUser(named: "config.json", inDirFD: dirFD, maxBytes: 32_768) else {
            return nil
        }
        return try? JSONDecoder().decode(FinderContextMenuConfig.self, from: data)
    }

    static func readPersistedConsumedIDs(in ipcDir: URL,
                                         now: TimeInterval = Date().timeIntervalSince1970) -> [String: TimeInterval] {
        guard let dirFD = openOwnedDirectory(ipcDir) else { return [:] }
        defer { _ = close(dirFD) }
        guard let data = readRegularFileOwnedByCurrentUser(named: "consumed-ids.json", inDirFD: dirFD, maxBytes: 131_072),
              let decoded = try? JSONDecoder().decode([String: TimeInterval].self, from: data) else {
            return [:]
        }
        return decoded.filter { now - $0.value <= launchDrainFreshnessSeconds + 60 }
    }

    private static func writePersistedConsumedIDs(_ ids: [String: TimeInterval], in ipcDir: URL) {
        guard let data = try? JSONEncoder().encode(ids) else { return }
        try? writeFileAtomically(data: data, named: "consumed-ids.json", inSubdir: nil, ipcDir: ipcDir, mode: 0o600)
    }

    /// Unambiguous length-prefixed binary encoding so no delimiter collision
    /// is possible regardless of control characters inside file paths.
    static func canonicalSigningData(id: String,
                                     action: FinderContextActionKind,
                                     targetFormat: String?,
                                     paths: [String],
                                     timestamp: TimeInterval) -> Data {
        var out = Data()
        func appendUInt64(_ v: UInt64) {
            var be = v.bigEndian
            withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
        }
        func appendString(_ s: String) {
            let bytes = Array(s.utf8)
            appendUInt64(UInt64(bytes.count))
            out.append(contentsOf: bytes)
        }
        let roundedTimestamp = Int64((timestamp * 1000.0).rounded())
        appendString("macsuite-finder-ipc-v2")
        appendString(id)
        appendString(action.rawValue)
        appendString(targetFormat ?? "")
        appendString(String(roundedTimestamp))
        appendUInt64(UInt64(paths.count))
        for path in paths {
            appendString(path)
        }
        return out
    }

    /// Signs a request when the selection fits within `maxPathsPerRequest`;
    /// returns `nil` instead of silently truncating oversized selections.
    static func signRequest(id: String,
                            action: FinderContextActionKind,
                            targetFormat: String?,
                            paths: [String],
                            timestamp: TimeInterval,
                            secret: Data) -> FinderContextMenuRequest? {
        guard !paths.isEmpty, paths.count <= maxPathsPerRequest else { return nil }
        let message = canonicalSigningData(
            id: id,
            action: action,
            targetFormat: targetFormat,
            paths: paths,
            timestamp: timestamp
        )
        let key = SymmetricKey(data: secret)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key)
        let hex = mac.map { String(format: "%02x", $0) }.joined()
        return FinderContextMenuRequest(
            id: id,
            action: action,
            targetFormat: targetFormat,
            paths: paths,
            timestamp: timestamp,
            hmacHex: hex
        )
    }

    static func verifyRequest(_ request: FinderContextMenuRequest,
                              secret: Data,
                              now: TimeInterval = Date().timeIntervalSince1970,
                              maxAge: TimeInterval = liveFreshnessSeconds) -> Bool {
        guard UUID(uuidString: request.id) != nil,
              !request.paths.isEmpty,
              request.paths.count <= maxPathsPerRequest,
              request.paths.allSatisfy({ !$0.isEmpty && !$0.contains("\0") }),
              request.timestamp.isFinite else { return false }
        let age = now - request.timestamp
        guard age >= -15 && age <= maxAge else { return false }
        guard let providedMAC = hexData(request.hmacHex), providedMAC.count == 32 else { return false }
        let message = canonicalSigningData(
            id: request.id,
            action: request.action,
            targetFormat: request.targetFormat,
            paths: request.paths,
            timestamp: request.timestamp
        )
        let key = SymmetricKey(data: secret)
        return HMAC<SHA256>.isValidAuthenticationCode(providedMAC, authenticating: message, using: key)
    }

    static func writeSignedRequest(_ request: FinderContextMenuRequest, in ipcDir: URL) throws {
        try ensureDirectories(in: ipcDir)
        guard UUID(uuidString: request.id) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let data = try JSONEncoder().encode(request)
        guard data.count <= maxRequestBytes else {
            throw POSIXError(.EFBIG)
        }
        try writeFileAtomically(data: data, named: "\(request.id).json", inSubdir: "requests", ipcDir: ipcDir, mode: 0o600)
    }

    /// Reads, unlinks safely via `unlinkat` on a directory fd opened relative to
    /// `ipcDir` (`openat(ipcFD, "requests", O_DIRECTORY | O_NOFOLLOW)`), rejects
    /// any already-consumed request ID (persisted across restarts), and verifies
    /// HMAC + freshness.
    static func consumeVerifiedRequest(id: String,
                                       in ipcDir: URL,
                                       secret: Data,
                                       consumedIDs: inout [String: TimeInterval],
                                       now: TimeInterval = Date().timeIntervalSince1970,
                                       maxAge: TimeInterval = liveFreshnessSeconds) -> FinderContextMenuRequest? {
        guard UUID(uuidString: id) != nil else { return nil }
        if consumedIDs.isEmpty {
            consumedIDs = readPersistedConsumedIDs(in: ipcDir, now: now)
        } else {
            consumedIDs = consumedIDs.filter { now - $0.value <= launchDrainFreshnessSeconds + 60 }
        }
        guard let ipcFD = openOwnedDirectory(ipcDir) else { return nil }
        defer { _ = close(ipcFD) }
        guard let reqDirFD = openOwnedSubdirectory(named: "requests", in: ipcFD) else { return nil }
        defer { _ = close(reqDirFD) }

        let filename = "\(id).json"
        let data = readRegularFileOwnedByCurrentUser(named: filename, inDirFD: reqDirFD, maxBytes: maxRequestBytes)
        _ = unlinkat(reqDirFD, filename, 0)
        guard consumedIDs[id] == nil,
              let data,
              let decoded = try? JSONDecoder().decode(FinderContextMenuRequest.self, from: data),
              decoded.id == id,
              verifyRequest(decoded, secret: secret, now: now, maxAge: maxAge) else {
            return nil
        }
        consumedIDs[id] = now
        writePersistedConsumedIDs(consumedIDs, in: ipcDir)
        return decoded
    }

    /// Drains all valid request files in `requests/` using `fdopendir` on a
    /// verified `openat` directory descriptor, unlinking every entry via `unlinkat`.
    static func drainVerifiedRequests(in ipcDir: URL,
                                      secret: Data,
                                      consumedIDs: inout [String: TimeInterval],
                                      now: TimeInterval = Date().timeIntervalSince1970,
                                      maxAge: TimeInterval = launchDrainFreshnessSeconds) -> [FinderContextMenuRequest] {
        if consumedIDs.isEmpty {
            consumedIDs = readPersistedConsumedIDs(in: ipcDir, now: now)
        } else {
            consumedIDs = consumedIDs.filter { now - $0.value <= launchDrainFreshnessSeconds + 60 }
        }
        guard let ipcFD = openOwnedDirectory(ipcDir) else { return [] }
        defer { _ = close(ipcFD) }
        guard let reqDirFD = openOwnedSubdirectory(named: "requests", in: ipcFD) else { return [] }
        defer { _ = close(reqDirFD) }

        let names = listDirectoryNames(in: reqDirFD)
        var results: [FinderContextMenuRequest] = []
        var consumedChanged = false
        for name in names {
            guard !name.contains("/"), name != ".", name != ".." else { continue }
            if name.hasSuffix(".json") {
                let id = String(name.dropLast(5))
                if UUID(uuidString: id) != nil {
                    let data = readRegularFileOwnedByCurrentUser(named: name, inDirFD: reqDirFD, maxBytes: maxRequestBytes)
                    _ = unlinkat(reqDirFD, name, 0)
                    if consumedIDs[id] == nil,
                       let data,
                       let decoded = try? JSONDecoder().decode(FinderContextMenuRequest.self, from: data),
                       decoded.id == id,
                       verifyRequest(decoded, secret: secret, now: now, maxAge: maxAge) {
                        consumedIDs[id] = now
                        consumedChanged = true
                        results.append(decoded)
                    }
                    continue
                }
            }
            _ = unlinkat(reqDirFD, name, 0)
        }
        if consumedChanged {
            writePersistedConsumedIDs(consumedIDs, in: ipcDir)
        }
        return results
    }

    // MARK: - Low-level safe file I/O

    static func writeFileAtomically(data: Data,
                                    named destName: String,
                                    inSubdir subdir: String?,
                                    ipcDir: URL,
                                    mode: mode_t) throws {
        guard !destName.isEmpty, !destName.contains("/") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        guard let ipcFD = openOwnedDirectory(ipcDir) else {
            throw POSIXError(.EACCES)
        }
        defer { _ = close(ipcFD) }
        guard let tmpFD = openOwnedSubdirectory(named: "tmp", in: ipcFD) else {
            throw POSIXError(.EACCES)
        }
        defer { _ = close(tmpFD) }
        let destFD: Int32
        let closeDestFD: Bool
        if let subdir {
            guard let subFD = openOwnedSubdirectory(named: subdir, in: ipcFD) else {
                throw POSIXError(.EACCES)
            }
            destFD = subFD
            closeDestFD = true
        } else {
            destFD = ipcFD
            closeDestFD = false
        }
        defer { if closeDestFD { _ = close(destFD) } }

        let tmpName = "\(UUID().uuidString).tmp"
        let fd = openat(tmpFD, tmpName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var writeFailed = false
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, base.advanced(by: offset), remaining)
                if n < 0 {
                    if errno == EINTR { continue }
                    writeFailed = true
                    break
                }
                offset += n
                remaining -= n
            }
        }
        _ = fchmod(fd, mode)
        let closeResult = close(fd)
        if writeFailed || closeResult != 0 {
            _ = unlinkat(tmpFD, tmpName, 0)
            throw POSIXError(.EIO)
        }
        if renameat(tmpFD, tmpName, destFD, destName) != 0 {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            _ = unlinkat(tmpFD, tmpName, 0)
            throw POSIXError(code)
        }
    }

    private static func readRegularFileOwnedByCurrentUser(named filename: String,
                                                          inDirFD dirFD: Int32,
                                                          maxBytes: Int) -> Data? {
        guard !filename.isEmpty, !filename.contains("/") else { return nil }
        var st = stat()
        guard fstatat(dirFD, filename, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        guard (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid(),
              st.st_size >= 0,
              st.st_size <= off_t(maxBytes) else { return nil }
        let fd = openat(dirFD, filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { _ = close(fd) }
        var fst = stat()
        guard fstat(fd, &fst) == 0,
              (fst.st_mode & S_IFMT) == S_IFREG,
              fst.st_uid == getuid(),
              fst.st_size >= 0,
              fst.st_size <= off_t(maxBytes) else { return nil }
        let expected = Int(fst.st_size)
        if expected == 0 { return Data() }
        var buffer = [UInt8](repeating: 0, count: expected)
        var total = 0
        while total < expected {
            let n = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress!.advanced(by: total), expected - total)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            total += n
        }
        return Data(buffer.prefix(total))
    }

    private static func hexData(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out = Data(capacity: chars.count / 2)
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            out.append((hi << 4) | lo)
            i += 2
        }
        return out
    }
}
