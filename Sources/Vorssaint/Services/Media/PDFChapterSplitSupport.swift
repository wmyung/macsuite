// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// A single bookmark/outline entry extracted from a PDF's embedded Table of Contents (`PDFOutline`).
struct PDFOutlineEntry: Equatable, Hashable {
    let title: String
    let pageIndex: Int   // 0-based page index
    let depth: Int       // 1 = top-level chapter, 2 = section, 3 = subsection...
}

/// A user-editable chapter range to export as an individual PDF (and/or inside a ZIP archive).
struct PDFChapterSegment: Identifiable, Equatable {
    let id: UUID
    var title: String
    var startPage: Int   // 0-based inclusive
    var endPage: Int     // 0-based inclusive
    var isSelected: Bool

    init(
        id: UUID = UUID(),
        title: String,
        startPage: Int,
        endPage: Int,
        isSelected: Bool = true
    ) {
        self.id = id
        self.title = title
        self.startPage = startPage
        self.endPage = endPage
        self.isSelected = isSelected
    }

    var pageCount: Int {
        max(0, endPage - startPage + 1)
    }

    func rangeDescription(korean: Bool) -> String {
        let s = startPage + 1
        let e = endPage + 1
        if s == e {
            return korean ? "\(s)쪽 (1쪽)" : "p.\(s) (1p)"
        }
        return korean ? "\(s)–\(e)쪽 (\(pageCount)쪽)" : "p.\(s)–\(e) (\(pageCount)p)"
    }
}

/// Output format options for chapter splitting.
enum PDFChapterExportMode: String, CaseIterable, Identifiable {
    case individualPDFs
    case zipArchive
    case both

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .individualPDFs:
            return korean ? "개별 PDF 폴더" : "Individual PDFs"
        case .zipArchive:
            return korean ? "ZIP 압축 파일" : "ZIP Archive"
        case .both:
            return korean ? "PDF + ZIP 모두" : "PDFs + ZIP"
        }
    }
}

/// Metadata & embedded outline extraction summary for a loaded PDF document.
struct PDFChapterAnalysis: Equatable {
    let sourceURL: URL
    let fileName: String
    let fileSizeBytes: Int64
    let pageCount: Int
    let outlineEntries: [PDFOutlineEntry]
    let maxOutlineDepth: Int
}

/// Pure, unit-testable algorithms for PDF chapter splitting:
/// outline-to-chapter mapping, interactive split-point toggling & merging,
/// bookmark-less text heading detection, safe zero-padded filenames, and export validation.
enum PDFChapterSplitSupport {

    static let maxFilenameBaseLength = 80
    /// Safe UTF-8 byte ceiling for the base title component so prefix + collision suffix + `.pdf`
    /// always remain well below macOS `NAME_MAX` (255 UTF-8 bytes, even under NFD expansion or 4-byte emoji).
    static let maxFilenameUTF8Bytes = 150

    /// Builds contiguous, non-overlapping chapter segments from embedded PDF outline entries
    /// filtered to `depth <= maxDepth`. Deduplicates multiple entries pointing to the same
    /// start page (keeping the first/shallowest entry) and optionally prepends front matter
    /// when the first chapter starts after page 0 so no pages are silently dropped.
    static func buildChaptersFromOutline(
        entries: [PDFOutlineEntry],
        maxDepth: Int,
        totalPages: Int,
        includeFrontMatter: Bool = true,
        frontMatterTitle: String = "표지 및 앞부분"
    ) -> [PDFChapterSegment] {
        guard totalPages > 0, maxDepth >= 1 else { return [] }

        let valid = entries.filter {
            $0.depth >= 1 && $0.depth <= maxDepth
                && $0.pageIndex >= 0 && $0.pageIndex < totalPages
                && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !valid.isEmpty else { return [] }

        // Deduplicate by pageIndex: prefer shallower depth first, then original appearance order.
        var bestByPage: [Int: (entry: PDFOutlineEntry, order: Int)] = [:]
        for (idx, entry) in valid.enumerated() {
            if let existing = bestByPage[entry.pageIndex] {
                if entry.depth < existing.entry.depth {
                    bestByPage[entry.pageIndex] = (entry, idx)
                }
            } else {
                bestByPage[entry.pageIndex] = (entry, idx)
            }
        }

        let sortedStarts = bestByPage.values
            .sorted { $0.entry.pageIndex < $1.entry.pageIndex }
            .map { $0.entry }

        guard let first = sortedStarts.first else { return [] }

        var starts: [(pageIndex: Int, title: String)] = []
        if includeFrontMatter && first.pageIndex > 0 {
            let trimmedFront = frontMatterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            starts.append((0, trimmedFront.isEmpty ? "Front Matter" : trimmedFront))
        }
        for entry in sortedStarts {
            starts.append((entry.pageIndex, entry.title.trimmingCharacters(in: .whitespacesAndNewlines)))
        }

        var segments: [PDFChapterSegment] = []
        for i in 0..<starts.count {
            let start = starts[i].pageIndex
            let end = (i + 1 < starts.count) ? (starts[i + 1].pageIndex - 1) : (totalPages - 1)
            guard start <= end else { continue }
            segments.append(PDFChapterSegment(
                title: starts[i].title,
                startPage: start,
                endPage: end,
                isSelected: true
            ))
        }
        return segments
    }

    /// Builds contiguous chapters covering `0..<totalPages` from arbitrary split-start tuples.
    /// Guarantees page `0` is always present as the first chapter start.
    static func buildChaptersFromSplitStarts(
        _ starts: [(pageIndex: Int, title: String?)],
        totalPages: Int,
        defaultPrefix: String = "Chapter"
    ) -> [PDFChapterSegment] {
        guard totalPages > 0 else { return [] }
        var map: [Int: String] = [:]
        for item in starts {
            guard item.pageIndex >= 0 && item.pageIndex < totalPages else { continue }
            let trimmed = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if map[item.pageIndex] == nil || (!trimmed.isEmpty && map[item.pageIndex]?.isEmpty == true) {
                map[item.pageIndex] = trimmed
            }
        }
        if map[0] == nil {
            map[0] = ""
        }
        let orderedPages = map.keys.sorted()
        var segments: [PDFChapterSegment] = []
        for (idx, start) in orderedPages.enumerated() {
            let end = (idx + 1 < orderedPages.count) ? (orderedPages[idx + 1] - 1) : (totalPages - 1)
            guard start <= end else { continue }
            let rawTitle = map[start] ?? ""
            let title = rawTitle.isEmpty ? "\(defaultPrefix) \(idx + 1)" : rawTitle
            segments.append(PDFChapterSegment(
                title: title,
                startPage: start,
                endPage: end,
                isSelected: true
            ))
        }
        return segments
    }

    /// Builds equal-sized chapters of `pagesPerChapter` pages across `0..<totalPages`.
    static func buildEvenSplitChapters(
        totalPages: Int,
        pagesPerChapter: Int,
        defaultPrefix: String = "Part"
    ) -> [PDFChapterSegment] {
        guard totalPages > 0, pagesPerChapter > 0 else { return [] }
        let chunks = PDFFileToolsSupport.splitChunks(totalPages: totalPages, every: pagesPerChapter)
        return chunks.enumerated().map { idx, range in
            PDFChapterSegment(
                title: "\(defaultPrefix) \(idx + 1)",
                startPage: range.lowerBound,
                endPage: range.upperBound,
                isSelected: true
            )
        }
    }

    /// Toggles a chapter boundary immediately before `pageIndex` (`1..<totalPages`).
    /// - If `pageIndex` is already the start of an existing chapter (> 0), merges that chapter back
    ///   into the preceding chapter.
    /// - Otherwise splits the chapter containing `pageIndex` at `pageIndex`, preserving existing
    ///   chapter titles and selection states.
    static func togglingSplit(
        atPage pageIndex: Int,
        in current: [PDFChapterSegment],
        totalPages: Int,
        defaultPrefix: String = "Chapter"
    ) -> [PDFChapterSegment] {
        guard totalPages > 1, pageIndex > 0, pageIndex < totalPages else {
            return current
        }
        var segments = current.isEmpty
            ? [PDFChapterSegment(title: "\(defaultPrefix) 1", startPage: 0, endPage: totalPages - 1)]
            : current.sorted { $0.startPage < $1.startPage }

        // If pageIndex already starts a chapter (idx > 0), remove this split point by merging with previous.
        if let existingIdx = segments.firstIndex(where: { $0.startPage == pageIndex }), existingIdx > 0 {
            segments[existingIdx - 1].endPage = segments[existingIdx].endPage
            segments.remove(at: existingIdx)
            return segments
        }

        // Otherwise locate the segment containing pageIndex and split it cleanly.
        if let ownerIdx = segments.firstIndex(where: { pageIndex > $0.startPage && pageIndex <= $0.endPage }) {
            let originalEnd = segments[ownerIdx].endPage
            let inheritedSelection = segments[ownerIdx].isSelected
            segments[ownerIdx].endPage = pageIndex - 1
            let newChapter = PDFChapterSegment(
                title: "\(defaultPrefix) \(ownerIdx + 2)",
                startPage: pageIndex,
                endPage: originalEnd,
                isSelected: inheritedSelection
            )
            segments.insert(newChapter, at: ownerIdx + 1)
            return segments
        }

        // Fallback when custom gaps exist: rebuild from sorted start points plus pageIndex.
        var starts = segments.map { ($0.startPage, Optional($0.title)) }
        starts.append((pageIndex, nil))
        return buildChaptersFromSplitStarts(starts, totalPages: totalPages, defaultPrefix: defaultPrefix)
    }

    /// Merges the chapter with `chapterID` into the preceding chapter (no-op for the first chapter).
    static func mergingChapterWithPrevious(
        chapterID: UUID,
        in current: [PDFChapterSegment]
    ) -> [PDFChapterSegment] {
        guard let idx = current.firstIndex(where: { $0.id == chapterID }), idx > 0 else {
            return current
        }
        var updated = current
        updated[idx - 1].endPage = max(updated[idx - 1].endPage, updated[idx].endPage)
        updated.remove(at: idx)
        return updated
    }

    /// Returns the index in `chapters` that owns `pageIndex` (for color-coding page cards).
    static func chapterIndex(containing pageIndex: Int, in chapters: [PDFChapterSegment]) -> Int? {
        chapters.firstIndex { pageIndex >= $0.startPage && pageIndex <= $0.endPage }
    }

    /// Heuristic detector for bookmark-less textbooks, academic proceedings, and manuals.
    /// Examines the first 12 non-empty lines of a page for standalone chapter/part/appendix headers
    /// while ignoring Table-of-Contents dot-leader lines (e.g. `"Chapter 1 ...... 14"`) and long body prose.
    static func detectChapterHeading(inPageText text: String) -> String? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(12)

        guard !lines.isEmpty else { return nil }

        let patterns = [
            #"^(?:CHAPTER|Chapter)\s+(?:\d+|[IVXLCDM]+)(?:[\s.:–—-].*)?$"#,
            #"^(?:PART|Part)\s+(?:\d+|[IVXLCDM]+)(?:[\s.:–—-].*)?$"#,
            #"^(?:APPENDIX|Appendix)\s+[A-Z0-9]+(?:[\s.:–—-].*)?$"#,
            #"^제\s*\d+\s*(?:장|부|편)(?:[\s.:–—-].*)?$"#,
            #"^\d+\s*장(?:[\s.:–—-].+)?$"#,
            #"^부록\s*[A-Z0-9가-힣]*(?:[\s.:–—-].*)?$"#,
        ]

        let lineArray = Array(lines)
        for (idx, line) in lineArray.enumerated() {
            // Skip overly long paragraphs and TOC dot-leader lines (`.... 24`).
            guard line.count <= 90,
                  !line.contains("..."),
                  !line.contains("···"),
                  !line.contains("\t") else {
                continue
            }
            // Reject TOC entries ending with 2+ spaces followed by a page number (e.g. "Chapter 1   15").
            if line.range(of: #"\s{2,}\d{1,4}$"#, options: .regularExpression) != nil {
                continue
            }
            for pattern in patterns {
                if line.range(of: pattern, options: .regularExpression) != nil {
                    // If the header line is just "Chapter 1" or "제1장" and the next short line is its subtitle, combine cleanly!
                    let isBarePrefix = line.range(
                        of: #"^(?:(?:CHAPTER|Chapter|PART|Part)\s+(?:\d+|[IVXLCDM]+)|(?:APPENDIX|Appendix)\s+[A-Z0-9]+|제\s*\d+\s*(?:장|부|편)|\d+\s*장)\.?$"#,
                        options: .regularExpression
                    ) != nil
                    if isBarePrefix, idx + 1 < lineArray.count {
                        let nextLine = lineArray[idx + 1]
                        if nextLine.count >= 2 && nextLine.count <= 70
                            && !nextLine.contains("...")
                            && nextLine.range(of: #"^\d+$"#, options: .regularExpression) == nil {
                            return "\(line) \(nextLine)"
                        }
                    }
                    return line
                }
            }
        }
        return nil
    }

    /// Sanitizes a chapter title into a safe, NFC-normalized filename component
    /// (zero path separators, control chars, leading dots/hyphens, or traversal).
    static func sanitizeChapterFilenameComponent(_ raw: String, fallback: String = "Chapter") -> String {
        var s = raw.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "?", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "|", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip ASCII control chars.
        s = String(s.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })

        // Collapse repeated whitespace to single spaces.
        s = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")

        while s.hasPrefix(".") || s.hasPrefix("-") {
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while s.hasSuffix(".") || s.hasSuffix("-") {
            s.removeLast()
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while s.contains("..") {
            s = s.replacingOccurrences(of: "..", with: "")
        }
        if s.count > maxFilenameBaseLength {
            s = String(s.prefix(maxFilenameBaseLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Enforce UTF-8 byte ceiling (checking NFD form too since HFS+/APFS may normalize) so 4-byte emojis/CJK never exceed NAME_MAX.
        while s.decomposedStringWithCanonicalMapping.utf8.count > maxFilenameUTF8Bytes
                || s.utf8.count > maxFilenameUTF8Bytes {
            guard !s.isEmpty else { break }
            s.removeLast()
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix(".") || s.hasSuffix("-") {
            s.removeLast()
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.isEmpty ? fallback : s
    }

    /// Generates collision-free, zero-padded `.pdf` filenames for a list of chapters.
    /// Example: `["01_Introduction.pdf", "02_Methods.pdf", ...]`.
    static func uniqueChapterFilenames(
        for chapters: [PDFChapterSegment],
        includeNumberPrefix: Bool = true
    ) -> [String] {
        let digits = max(2, String(chapters.count).count)
        var usedLower = Set<String>()
        var result: [String] = []

        for (idx, chapter) in chapters.enumerated() {
            let safeTitle = sanitizeChapterFilenameComponent(chapter.title, fallback: "Chapter \(idx + 1)")
            let prefix = String(format: "%0*d_", digits, idx + 1)
            let base = includeNumberPrefix ? "\(prefix)\(safeTitle)" : safeTitle
            var candidate = "\(base).pdf"
            var suffix = 2
            while usedLower.contains(candidate.lowercased()) {
                candidate = "\(base) (\(suffix)).pdf"
                suffix += 1
            }
            usedLower.insert(candidate.lowercased())
            result.append(candidate)
        }
        return result
    }

    /// Returns a collision-free subfolder URL inside `parentDirectory` (never overwrites existing folders).
    static func uniqueOutputDirectoryURL(
        in parentDirectory: URL,
        folderName: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        let safeName = sanitizeChapterFilenameComponent(folderName, fallback: "chapters")
        var candidate = parentDirectory.appendingPathComponent(safeName, isDirectory: true)
        var suffix = 2
        while fileExists(candidate.path) {
            candidate = parentDirectory.appendingPathComponent("\(safeName) (\(suffix))", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    /// Validates `chapters` against `totalPages` and produces the exact `(segment, filename)` export plan
    /// for all selected chapters while preserving each chapter's original visible numbering (so unchecking
    /// Chapter 1 and exporting Chapter 2 writes `02_...pdf`, matching the UI preview 1:1).
    static func buildExportPlan(
        for chapters: [PDFChapterSegment],
        totalPages: Int,
        includeNumberPrefix: Bool
    ) -> [(segment: PDFChapterSegment, filename: String)]? {
        guard totalPages > 0, !chapters.isEmpty else { return nil }
        let allFilenames = uniqueChapterFilenames(for: chapters, includeNumberPrefix: includeNumberPrefix)
        var plan: [(segment: PDFChapterSegment, filename: String)] = []
        for (idx, seg) in chapters.enumerated() where seg.isSelected {
            guard seg.startPage >= 0,
                  seg.endPage >= seg.startPage,
                  seg.endPage < totalPages else {
                return nil
            }
            plan.append((seg, allFilenames[idx]))
        }
        return plan.isEmpty ? nil : plan
    }

    /// Validates that `chapters` has at least one selected segment and every selected segment
    /// falls strictly within `0..<totalPages` with `startPage <= endPage`.
    static func validateSegmentsForExport(_ chapters: [PDFChapterSegment], totalPages: Int) -> [PDFChapterSegment]? {
        buildExportPlan(for: chapters, totalPages: totalPages, includeNumberPrefix: true)?.map(\.segment)
    }

    /// Formats byte counts cleanly for document header badges.
    static func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
