// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum PDFFileToolTab: String, CaseIterable, Identifiable {
    case visualEditPDF
    case chapterSplitPDF
    case mergePDF
    case splitEditPDF
    case pdfImages
    case fileConverter
    case archiveManager

    var id: String { rawValue }
}

enum PDFEditOperation: String, CaseIterable, Identifiable {
    case extract
    case splitEvery
    case delete
    case rotate

    var id: String { rawValue }
}

enum PDFExportImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg

    var id: String { rawValue }

    var label: String { rawValue.uppercased() }
    var fileExtension: String { self == .png ? "png" : "jpg" }
}

enum FileConversionCategory: String, Equatable {
    case image
    case document
    case data
    case audioVideo
}

enum FileConversionFormat: String, CaseIterable, Identifiable {
    case png, jpeg, heic, tiff, bmp, pdf
    case docx, hwpx, hwp, odt, rtf, html, txt, md
    case json, csv, tsv, plist
    case mp4, mov, mp3, m4a, wav, flac

    var id: String { rawValue }

    var displayLabel: String { rawValue.uppercased() }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        default: return rawValue
        }
    }

    var requiresFFmpeg: Bool {
        switch self {
        case .mp4, .mov, .mp3, .m4a, .wav, .flac: return true
        default: return false
        }
    }
}

/// Pure, testable helper algorithms for PDF page ranges, format routing,
/// CSV/JSON/TSV conversion, Markdown-to-HTML rendering, and safe file naming.
enum PDFFileToolsSupport {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp"]
    static let documentExtensions: Set<String> = [
        "hwp", "hwpx", "pdf",
        "docx", "doc", "odt", "rtf", "html", "htm", "txt", "md", "markdown",
        "pptx", "ppt", "odp", "xlsx", "xls", "ods",
    ]
    static let dataExtensions: Set<String> = ["csv", "tsv", "json", "plist"]
    static let mediaExtensions: Set<String> = ["mp4", "mov", "mkv", "webm", "avi", "m4v", "m4a", "mp3", "wav", "flac", "ogg", "aac"]

    /// Every file extension that is already a PDF or can be converted into a PDF
    /// (documents: HWP/HWPX/DOCX/DOC/ODT/RTF/PPTX/PPT/ODP/XLSX/XLS/ODS/HTML/MD/TXT;
    /// images: PNG/JPG/JPEG/HEIC/HEIF/TIFF/BMP/GIF/WEBP).
    static let pdfConvertibleExtensions: Set<String> = imageExtensions.union(documentExtensions)

    /// Returns `true` if a file with `ext` is a PDF or can be converted into a PDF
    /// for direct drop into PDF Merge, Visual Page Editor, Split/Edit, Chapter Split, or PDF→Images.
    static func isPDFOrConvertibleToPDF(extension ext: String) -> Bool {
        let lower = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if lower == "pdf" { return true }
        return supportedTargets(forExtension: lower).contains(.pdf)
    }

    /// Resolves the output directory for a file conversion or PDF edit operation.
    /// Priority:
    /// 1. Explicit `override` directory (if writable)
    /// 2. User-configured `customOutputDirectory` (when non-empty and writable/creatable)
    /// 3. Source file's own parent folder (`sourceURL.deletingLastPathComponent()`, default behavior)
    /// 4. `fallbackDirectory` (e.g. `~/Downloads`) when source folder is unavailable or read-only
    static func resolveOutputDirectory(
        forSource sourceURL: URL?,
        override: URL? = nil,
        customOutputDirectory: String? = nil,
        fallbackDirectory: URL,
        preferSourceOverCustom: Bool = false,
        isWritable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }
    ) -> URL {
        if let override, isWritable(override.path) {
            return override
        }
        let sourceDir: URL? = sourceURL.map { $0.deletingLastPathComponent().standardizedFileURL }
        if preferSourceOverCustom {
            if let sourceDir, isWritable(sourceDir.path) {
                return sourceDir
            }
            return fallbackDirectory
        }
        if let custom = customOutputDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            let customURL = URL(fileURLWithPath: custom, isDirectory: true)
            if isWritable(customURL.path) {
                return customURL
            }
        }
        if let sourceDir, isWritable(sourceDir.path) {
            return sourceDir
        }
        return fallbackDirectory
    }

    /// Parses 1-based page specifications such as `"1-3, 5, 8-10"` into ordered 0-based page indices.
    /// Empty or whitespace-only input returns all pages `0..<totalPages`.
    /// Returns `nil` when syntax is malformed or any page falls outside `1...totalPages`.
    static func parsePageRanges(_ spec: String, totalPages: Int) -> [Int]? {
        guard totalPages > 0 else { return nil }
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return Array(0..<totalPages)
        }
        var result: [Int] = []
        let tokens = trimmed.split(separator: ",", omittingEmptySubsequences: false)
        for rawToken in tokens {
            let token = rawToken.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { return nil }
            if token.contains("-") {
                let parts = token.split(separator: "-", omittingEmptySubsequences: false)
                guard parts.count == 2,
                      let start = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                      let end = Int(parts[1].trimmingCharacters(in: .whitespaces)),
                      start >= 1, end >= 1, start <= totalPages, end <= totalPages else {
                    return nil
                }
                if start <= end {
                    for p in start...end { result.append(p - 1) }
                } else {
                    for p in stride(from: start, through: end, by: -1) { result.append(p - 1) }
                }
            } else {
                guard let page = Int(token), page >= 1, page <= totalPages else { return nil }
                result.append(page - 1)
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Computes 0-based inclusive page chunks when splitting a PDF every `chunkSize` pages.
    static func splitChunks(totalPages: Int, every chunkSize: Int) -> [ClosedRange<Int>] {
        guard totalPages > 0, chunkSize > 0 else { return [] }
        var chunks: [ClosedRange<Int>] = []
        var start = 0
        while start < totalPages {
            let end = min(start + chunkSize - 1, totalPages - 1)
            chunks.append(start...end)
            start = end + 1
        }
        return chunks
    }

    /// Returns 0-based page indices that survive after deleting `indicesToDelete`.
    static func remainingPages(totalPages: Int, deleting indicesToDelete: Set<Int>) -> [Int] {
        guard totalPages > 0 else { return [] }
        return (0..<totalPages).filter { !indicesToDelete.contains($0) }
    }

    /// Detects the conversion category for a file extension (case-insensitive).
    static func detectCategory(forExtension ext: String) -> FileConversionCategory? {
        let lower = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if imageExtensions.contains(lower) { return .image }
        if documentExtensions.contains(lower) { return .document }
        if dataExtensions.contains(lower) { return .data }
        if mediaExtensions.contains(lower) { return .audioVideo }
        return nil
    }

    /// Returns supported target formats for a given source file extension.
    static func supportedTargets(forExtension ext: String) -> [FileConversionFormat] {
        let lower = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let category = detectCategory(forExtension: lower) else { return [] }
        switch category {
        case .image:
            return [.png, .jpeg, .heic, .tiff, .bmp, .pdf]
        case .document:
            if lower == "pdf" {
                return [.docx, .hwpx, .hwp, .html, .md, .rtf, .odt, .txt]
            }
            if lower == "hwp" {
                return [.pdf, .docx, .hwpx, .rtf, .odt, .html, .md, .txt]
            }
            if lower == "hwpx" {
                return [.pdf, .docx, .hwp, .rtf, .odt, .html, .md, .txt]
            }
            if ["pptx", "ppt", "odp"].contains(lower) {
                return [.pdf, .html, .md, .txt]
            }
            if ["xlsx", "xls", "ods"].contains(lower) {
                return [.pdf, .html, .csv, .txt]
            }
            return [.pdf, .docx, .hwpx, .rtf, .odt, .html, .md, .txt]
        case .data:
            if lower == "plist" {
                return [.json]
            }
            if lower == "json" {
                return [.csv, .tsv, .plist]
            }
            return [.json, .csv, .tsv]
        case .audioVideo:
            let audioOnly: Set<String> = ["m4a", "mp3", "wav", "flac", "ogg", "aac"]
            if audioOnly.contains(lower) {
                return [.mp3, .m4a, .wav, .flac]
            }
            return [.mp4, .mov, .mp3, .m4a, .wav, .flac]
        }
    }

    /// Returns common target formats shared across all selected files.
    static func commonTargets(for urls: [URL]) -> [FileConversionFormat] {
        guard let first = urls.first else { return [] }
        var common = supportedTargets(forExtension: first.pathExtension)
        for url in urls.dropFirst() {
            let next = Set(supportedTargets(forExtension: url.pathExtension))
            common = common.filter { next.contains($0) }
        }
        return common
    }

    // MARK: - CSV / TSV / JSON Pure Converters

    /// Parses RFC 4180 CSV or TSV text into rows of string cells.
    /// Operates on `unicodeScalars` so Windows CRLF (`\r\n`) is never merged into
    /// a single Swift extended grapheme cluster `Character`.
    static func parseDelimited(_ text: String, delimiter: Character) -> [[String]] {
        guard let delimScalar = delimiter.unicodeScalars.first else { return [] }
        let quoteScalar: UnicodeScalar = "\""
        let crScalar: UnicodeScalar = "\r"
        let lfScalar: UnicodeScalar = "\n"

        var rows: [[String]] = []
        var row: [String] = []
        var fieldScalars = String.UnicodeScalarView()
        var inQuotes = false
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if inQuotes {
                if s == quoteScalar {
                    if i + 1 < scalars.count && scalars[i + 1] == quoteScalar {
                        fieldScalars.append(quoteScalar)
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                        i += 1
                        continue
                    }
                } else {
                    fieldScalars.append(s)
                    i += 1
                    continue
                }
            } else {
                if s == quoteScalar && fieldScalars.isEmpty {
                    inQuotes = true
                    i += 1
                } else if s == delimScalar {
                    row.append(String(fieldScalars))
                    fieldScalars = String.UnicodeScalarView()
                    i += 1
                } else if s == crScalar {
                    row.append(String(fieldScalars))
                    fieldScalars = String.UnicodeScalarView()
                    rows.append(row)
                    row = []
                    if i + 1 < scalars.count && scalars[i + 1] == lfScalar {
                        i += 2
                    } else {
                        i += 1
                    }
                } else if s == lfScalar {
                    row.append(String(fieldScalars))
                    fieldScalars = String.UnicodeScalarView()
                    rows.append(row)
                    row = []
                    i += 1
                } else {
                    fieldScalars.append(s)
                    i += 1
                }
            }
        }
        if !fieldScalars.isEmpty || !row.isEmpty {
            row.append(String(fieldScalars))
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    static func formatDelimited(_ rows: [[String]], delimiter: Character) -> String {
        rows.map { row in
            row.map { cell in
                let needsQuote = cell.contains(delimiter) || cell.contains("\"")
                    || cell.unicodeScalars.contains("\n") || cell.unicodeScalars.contains("\r")
                if !needsQuote { return cell }
                let escaped = cell.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\""
            }.joined(separator: String(delimiter))
        }.joined(separator: "\n") + (rows.isEmpty ? "" : "\n")
    }

    static func delimitedToJSON(_ text: String, delimiter: Character) -> Data? {
        let rows = parseDelimited(text, delimiter: delimiter)
        guard let rawHeaders = rows.first, !rawHeaders.isEmpty else { return nil }
        // Deduplicate headers against ALL already-claimed keys so synthetic names
        // (e.g. id, id, id_2 -> id, id_2, id_2_2) and extra columns never collide.
        var claimedKeys = Set<String>()
        func claimUniqueKey(_ base: String) -> String {
            if claimedKeys.insert(base).inserted {
                return base
            }
            var suffix = 2
            while true {
                let candidate = "\(base)_\(suffix)"
                if claimedKeys.insert(candidate).inserted {
                    return candidate
                }
                suffix += 1
            }
        }
        let headers: [String] = rawHeaders.enumerated().map { idx, raw in
            claimUniqueKey(raw.isEmpty ? "col_\(idx + 1)" : raw)
        }
        var objects: [[String: String]] = []
        for row in rows.dropFirst() {
            var obj: [String: String] = [:]
            for (idx, key) in headers.enumerated() {
                obj[key] = idx < row.count ? row[idx] : ""
            }
            if row.count > headers.count {
                var rowKeys = Set(obj.keys)
                for extraIdx in headers.count..<row.count {
                    var extraKey = "col_\(extraIdx + 1)"
                    var suffix = 2
                    while rowKeys.contains(extraKey) {
                        extraKey = "col_\(extraIdx + 1)_\(suffix)"
                        suffix += 1
                    }
                    rowKeys.insert(extraKey)
                    obj[extraKey] = row[extraIdx]
                }
            }
            objects.append(obj)
        }
        return try? JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys])
    }

    static func jsonToDelimited(_ data: Data, delimiter: Character) -> String? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let items: [[String: Any]]
        if let arr = raw as? [[String: Any]] {
            items = arr
        } else if let obj = raw as? [String: Any] {
            items = [obj]
        } else {
            return nil
        }
        guard !items.isEmpty else { return nil }
        var headerSet = Set<String>()
        var headers: [String] = []
        for item in items {
            for key in item.keys.sorted() where headerSet.insert(key).inserted {
                headers.append(key)
            }
        }
        var rows: [[String]] = [headers]
        for item in items {
            let row = headers.map { key -> String in
                guard let val = item[key], !(val is NSNull) else { return "" }
                if let s = val as? String { return s }
                if let n = val as? NSNumber {
                    if CFGetTypeID(n) == CFBooleanGetTypeID() {
                        return n.boolValue ? "true" : "false"
                    }
                    return n.stringValue
                }
                if let nested = try? JSONSerialization.data(withJSONObject: val, options: [.sortedKeys]),
                   let str = String(data: nested, encoding: .utf8) {
                    return str
                }
                return String(describing: val)
            }
            rows.append(row)
        }
        return formatDelimited(rows, delimiter: delimiter)
    }

    // MARK: - XSS-Safe Lightweight Markdown to HTML

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func markdownToHTML(_ markdown: String, title: String = "Document") -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var html: [String] = []
        var inCodeBlock = false
        var inUnorderedList = false
        var inOrderedList = false

        func closeLists() {
            if inUnorderedList { html.append("</ul>"); inUnorderedList = false }
            if inOrderedList { html.append("</ol>"); inOrderedList = false }
        }

        func splitPipeRow(_ raw: String) -> [String] {
            var s = raw.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("|") { s.removeFirst() }
            if s.hasSuffix("|") { s.removeLast() }
            return s.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }

        func isTableSeparatorRow(_ raw: String) -> [String]? {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("|") && trimmed.contains("-") else { return nil }
            let cells = splitPipeRow(trimmed)
            guard !cells.isEmpty else { return nil }
            var alignments: [String] = []
            for cell in cells {
                let c = cell.trimmingCharacters(in: .whitespaces)
                guard !c.isEmpty else { return nil }
                let allowed = CharacterSet(charactersIn: ":-")
                guard c.unicodeScalars.allSatisfy({ allowed.contains($0) }),
                      c.filter({ $0 == "-" }).count >= 3 else { return nil }
                let left = c.hasPrefix(":")
                let right = c.hasSuffix(":")
                if left && right { alignments.append("center") }
                else if right { alignments.append("right") }
                else { alignments.append("left") }
            }
            return alignments
        }

        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                closeLists()
                if inCodeBlock {
                    html.append("</code></pre>")
                    inCodeBlock = false
                } else {
                    html.append("<pre><code>")
                    inCodeBlock = true
                }
                idx += 1
                continue
            }
            if inCodeBlock {
                html.append(escapeHTML(line))
                idx += 1
                continue
            }
            if trimmed.isEmpty {
                closeLists()
                idx += 1
                continue
            }
            // GFM pipe tables: header row + separator row + 0..N body rows
            if trimmed.contains("|"),
               idx + 1 < lines.count,
               let alignments = isTableSeparatorRow(lines[idx + 1]) {
                closeLists()
                let headers = splitPipeRow(trimmed)
                let colCount = max(headers.count, alignments.count)
                var t = "<table><thead><tr>"
                for c in 0..<colCount {
                    let cellText = c < headers.count ? headers[c] : ""
                    let align = c < alignments.count ? alignments[c] : "left"
                    t += "<th style=\"text-align:\(align)\">\(renderInlineMarkdown(cellText))</th>"
                }
                t += "</tr></thead><tbody>"
                idx += 2
                while idx < lines.count {
                    let bodyLine = lines[idx].trimmingCharacters(in: .whitespaces)
                    if bodyLine.isEmpty || !bodyLine.contains("|") { break }
                    let cells = splitPipeRow(bodyLine)
                    t += "<tr>"
                    for c in 0..<colCount {
                        let cellText = c < cells.count ? cells[c] : ""
                        let align = c < alignments.count ? alignments[c] : "left"
                        t += "<td style=\"text-align:\(align)\">\(renderInlineMarkdown(cellText))</td>"
                    }
                    t += "</tr>"
                    idx += 1
                }
                t += "</tbody></table>"
                html.append(t)
                continue
            }
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                if hashes.count >= 1 && hashes.count <= 6 {
                    let rest = trimmed.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty {
                        closeLists()
                        html.append("<h\(hashes.count)>\(renderInlineMarkdown(rest))</h\(hashes.count)>")
                        idx += 1
                        continue
                    }
                }
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeLists()
                html.append("<hr>")
                idx += 1
                continue
            }
            if trimmed.hasPrefix("> ") {
                closeLists()
                html.append("<blockquote>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</blockquote>")
                idx += 1
                continue
            }
            if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                if inOrderedList { html.append("</ol>"); inOrderedList = false }
                if !inUnorderedList { html.append("<ul>"); inUnorderedList = true }
                html.append("<li>☑ \(renderInlineMarkdown(String(trimmed.dropFirst(6))))</li>")
                idx += 1
                continue
            }
            if trimmed.hasPrefix("- [ ] ") {
                if inOrderedList { html.append("</ol>"); inOrderedList = false }
                if !inUnorderedList { html.append("<ul>"); inUnorderedList = true }
                html.append("<li>☐ \(renderInlineMarkdown(String(trimmed.dropFirst(6))))</li>")
                idx += 1
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                if inOrderedList { html.append("</ol>"); inOrderedList = false }
                if !inUnorderedList { html.append("<ul>"); inUnorderedList = true }
                html.append("<li>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</li>")
                idx += 1
                continue
            }
            if let dotIdx = trimmed.firstIndex(of: "."),
               trimmed[..<dotIdx].allSatisfy(\.isNumber),
               !trimmed[..<dotIdx].isEmpty,
               trimmed.index(after: dotIdx) < trimmed.endIndex,
               trimmed[trimmed.index(after: dotIdx)] == " " {
                if inUnorderedList { html.append("</ul>"); inUnorderedList = false }
                if !inOrderedList { html.append("<ol>"); inOrderedList = true }
                let item = String(trimmed[trimmed.index(dotIdx, offsetBy: 2)...])
                html.append("<li>\(renderInlineMarkdown(item))</li>")
                idx += 1
                continue
            }
            closeLists()
            html.append("<p>\(renderInlineMarkdown(trimmed))</p>")
            idx += 1
        }
        closeLists()
        if inCodeBlock { html.append("</code></pre>") }

        let safeTitle = escapeHTML(title)
        return """
        <!doctype html>
        <html lang="ko">
        <head>
        <meta charset="utf-8">
        <title>\(safeTitle)</title>
        <style data-macsuite-print="1">
        @page { size: A4; margin: 16mm; }
        body { font-family: -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Malgun Gothic", sans-serif; line-height: 1.65; color: #1c1c1e; max-width: 760px; margin: 0 auto; font-size: 11.5pt; word-break: keep-all; overflow-wrap: break-word; }
        h1, h2, h3, h4 { margin-top: 1.25em; margin-bottom: 0.45em; page-break-after: avoid; }
        h1 { font-size: 1.65em; border-bottom: 1px solid #d1d1d6; padding-bottom: 0.25em; }
        h2 { font-size: 1.35em; }
        p { margin: 0 0 0.7em 0; }
        table { border-collapse: collapse; width: 100%; margin: 12px 0; font-size: 10pt; }
        thead { display: table-header-group; }
        tr, pre, blockquote { page-break-inside: avoid; }
        th, td { border: 1px solid #c7c7cc; padding: 6px 8px; vertical-align: top; }
        th { background: #f2f2f7; font-weight: 600; }
        pre { background: #f5f5f7; padding: 10px 12px; border-radius: 6px; white-space: pre-wrap; font-family: Menlo, monospace; font-size: 9.5pt; }
        code { background: #f2f2f7; padding: 1px 4px; border-radius: 4px; font-family: Menlo, monospace; font-size: 9.5pt; }
        pre code { background: transparent; padding: 0; }
        blockquote { border-left: 3px solid #c7c7cc; margin: 8px 0; padding: 2px 12px; color: #48484a; }
        hr { border: none; border-top: 1px solid #d1d1d6; margin: 16px 0; }
        </style>
        </head>
        <body>
        \(html.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    private static func renderInlineMarkdown(_ raw: String) -> String {
        var out = escapeHTML(raw)
        // Inline code `...`
        out = replaceRegex(out, pattern: "`([^`]+)`") { m in "<code>\(m[1])</code>" }
        // Bold **...**
        out = replaceRegex(out, pattern: "\\*\\*([^*]+)\\*\\*") { m in "<strong>\(m[1])</strong>" }
        // Strikethrough ~~...~~
        out = replaceRegex(out, pattern: "~~([^~]+)~~") { m in "<del>\(m[1])</del>" }
        // Italic *...*
        out = replaceRegex(out, pattern: "\\*([^*]+)\\*") { m in "<em>\(m[1])</em>" }
        // Links [label](https://...) — strict http/https allowlist only
        out = replaceRegex(out, pattern: "\\[([^\\]]+)\\]\\((https?://[^\\s\\)]+)\\)") { m in
            "<a href=\"\(m[2])\">\(m[1])</a>"
        }
        return out
    }

    /// Pure-Swift structural HTML-to-Markdown fallback used when Pandoc is not installed.
    /// Preserves headings, tables, lists, links, bold/italic, code blocks, and blockquotes.
    static func htmlToMarkdown(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Strip head, style, and script blocks completely
        s = replaceRegex(s, pattern: "(?is)<(head|style|script)[^>]*>.*?</\\1>") { _ in "" }

        // Convert HTML tables into GFM Markdown pipe tables
        s = replaceRegex(s, pattern: "(?is)<table[^>]*>(.*?)</table>") { match in
            let tableInner = match[1]
            let rowMatches = extractRegexCaptures(tableInner, pattern: "(?is)<tr[^>]*>(.*?)</tr>")
            var rows: [[String]] = []
            for rowHTML in rowMatches {
                let cells = extractRegexCaptures(rowHTML, pattern: "(?is)<t[hd][^>]*>(.*?)</t[hd]>")
                    .map { cellHTML -> String in
                        let inline = inlineHTMLToMarkdown(cellHTML)
                            .replacingOccurrences(of: "\n", with: "<br>")
                            .replacingOccurrences(of: "|", with: "\\|")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        return inline
                    }
                if !cells.isEmpty { rows.append(cells) }
            }
            guard let header = rows.first, !header.isEmpty else { return "" }
            let colCount = rows.map(\.count).max() ?? header.count
            func pad(_ r: [String]) -> [String] {
                var padded = r
                while padded.count < colCount { padded.append("") }
                return padded
            }
            var lines: [String] = []
            lines.append("| " + pad(header).joined(separator: " | ") + " |")
            lines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
            for row in rows.dropFirst() {
                lines.append("| " + pad(row).joined(separator: " | ") + " |")
            }
            return "\n\n" + lines.joined(separator: "\n") + "\n\n"
        }

        // Code blocks
        s = replaceRegex(s, pattern: "(?is)<pre[^>]*><code[^>]*>(.*?)</code></pre>") { m in
            "\n\n```\n\(decodeHTMLEntities(stripTags(m[1])))\n```\n\n"
        }
        s = replaceRegex(s, pattern: "(?is)<pre[^>]*>(.*?)</pre>") { m in
            "\n\n```\n\(decodeHTMLEntities(stripTags(m[1])))\n```\n\n"
        }

        // Headings h1..h6
        for level in 1...6 {
            let prefix = String(repeating: "#", count: level)
            s = replaceRegex(s, pattern: "(?is)<h\(level)[^>]*>(.*?)</h\(level)>") { m in
                let inner = inlineHTMLToMarkdown(m[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.isEmpty ? "" : "\n\n\(prefix) \(inner)\n\n"
            }
        }

        // Blockquotes & horizontal rules
        s = replaceRegex(s, pattern: "(?is)<blockquote[^>]*>(.*?)</blockquote>") { m in
            let inner = inlineHTMLToMarkdown(m[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let quoted = inner.components(separatedBy: "\n").map { "> \($0)" }.joined(separator: "\n")
            return "\n\n\(quoted)\n\n"
        }
        s = replaceRegex(s, pattern: "(?is)<hr[^>]*/?>") { _ in "\n\n---\n\n" }

        // Lists
        s = replaceRegex(s, pattern: "(?is)<li[^>]*>(.*?)</li>") { m in
            let inner = inlineHTMLToMarkdown(m[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "\n- \(inner)"
        }
        s = replaceRegex(s, pattern: "(?is)</?(ul|ol)[^>]*>") { _ in "\n\n" }

        // Paragraphs, divs, breaks
        s = replaceRegex(s, pattern: "(?is)<p[^>]*>(.*?)</p>") { m in
            let inner = inlineHTMLToMarkdown(m[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "\n\n\(inner)\n\n"
        }
        s = inlineHTMLToMarkdown(s)

        // Normalize excessive blank lines
        let normalizedLines = s.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression) }
        var compact: [String] = []
        var blankRun = 0
        for line in normalizedLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blankRun += 1
                if blankRun <= 1 && !compact.isEmpty {
                    compact.append("")
                }
            } else {
                blankRun = 0
                compact.append(line)
            }
        }
        return compact.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func inlineHTMLToMarkdown(_ raw: String) -> String {
        var s = raw
        s = replaceRegex(s, pattern: "(?is)<br\\s*/?>") { _ in "\n" }
        s = replaceRegex(s, pattern: "(?is)<a[^>]*href=[\"'](https?://[^\"']+)[\"'][^>]*>(.*?)</a>") { m in
            let label = decodeHTMLEntities(stripTags(m[2])).trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? m[1] : "[\(label)](\(m[1]))"
        }
        s = replaceRegex(s, pattern: "(?is)<(strong|b)[^>]*>(.*?)</\\1>") { m in
            let inner = decodeHTMLEntities(stripTags(m[2])).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "**\(inner)**"
        }
        s = replaceRegex(s, pattern: "(?is)<(em|i)[^>]*>(.*?)</\\1>") { m in
            let inner = decodeHTMLEntities(stripTags(m[2])).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "*\(inner)*"
        }
        s = replaceRegex(s, pattern: "(?is)<code[^>]*>(.*?)</code>") { m in
            let inner = decodeHTMLEntities(stripTags(m[1]))
            return inner.isEmpty ? "" : "`\(inner)`"
        }
        s = decodeHTMLEntities(stripTags(s))
        return s
    }

    private static func stripTags(_ s: String) -> String {
        replaceRegex(s, pattern: "(?is)<[^>]+>") { _ in "" }
    }

    private static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    private static func extractRegexCaptures(_ text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges > 1 else { return nil }
            let r = m.range(at: 1)
            return r.location != NSNotFound ? ns.substring(with: r) : nil
        }
    }

    /// Renders plain UTF-8 text into a crisp A4-printable HTML document for WebKit PDF export.
    static func plainTextToHTML(_ text: String, title: String = "Document") -> String {
        let safeTitle = escapeHTML(title)
        let escaped = escapeHTML(text)
        return """
        <!doctype html>
        <html lang="ko">
        <head>
        <meta charset="utf-8">
        <title>\(safeTitle)</title>
        <style data-macsuite-print="1">
        @page { size: A4; margin: 16mm; }
        body { font-family: -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Malgun Gothic", sans-serif; font-size: 10.5pt; line-height: 1.6; color: #1c1c1e; }
        pre { margin: 0; white-space: pre-wrap; word-break: break-word; font-family: inherit; }
        </style>
        </head>
        <body><pre>\(escaped)</pre></body>
        </html>
        """
    }

    /// Reconstructs cleaner Markdown (section headings, lists, merged paragraphs, page breaks)
    /// from per-page PDF text when external layout engines are not installed.
    static func structuredPDFToMarkdown(pages: [String]) -> String {
        var outputPages: [String] = []
        for pageText in pages {
            let lines = pageText
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
            var blocks: [String] = []
            var paragraphBuf: [String] = []

            func flushParagraph() {
                guard !paragraphBuf.isEmpty else { return }
                blocks.append(paragraphBuf.joined(separator: " "))
                paragraphBuf.removeAll()
            }

            for raw in lines {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty {
                    flushParagraph()
                    continue
                }
                // Bullet or numbered list items stay on their own lines
                if line.hasPrefix("• ") || line.hasPrefix("· ") || line.hasPrefix("- ") || line.hasPrefix("* ") {
                    flushParagraph()
                    let body = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                    blocks.append("- \(body)")
                    continue
                }
                if line.range(of: #"^(Chapter|CHAPTER|Part|PART|Section|제\s*\d+\s*[장절편]|[0-9]+\.\s+\S)"#, options: .regularExpression) != nil,
                   line.count <= 90,
                   !line.hasSuffix(".") {
                    flushParagraph()
                    blocks.append("## \(line)")
                    continue
                }
                paragraphBuf.append(line)
                if line.hasSuffix(".") || line.hasSuffix("?") || line.hasSuffix("!") || line.hasSuffix("다.") || line.hasSuffix("요.") {
                    flushParagraph()
                }
            }
            flushParagraph()
            let joined = blocks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                outputPages.append(joined)
            }
        }
        return outputPages.joined(separator: "\n\n---\n\n") + "\n"
    }

    static func structuredPDFToHTML(pages: [String], title: String = "Document") -> String {
        markdownToHTML(structuredPDFToMarkdown(pages: pages), title: title)
    }

    private static func replaceRegex(_ text: String, pattern: String,
                                     transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            }
            var groups: [String] = []
            for idx in 0..<m.numberOfRanges {
                let r = m.range(at: idx)
                groups.append(r.location != NSNotFound ? ns.substring(with: r) : "")
            }
            result += transform(groups)
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            result += ns.substring(from: cursor)
        }
        return result
    }

    /// Merges one or more text/Markdown files in `directory` matching `fileExtension` in natural
    /// numeric order (`page_1`, `page_2`, ..., `page_10`) so multi-page CLI exports never drop pages.
    static func mergeNaturalSortedTextFiles(in directory: URL, fileExtension: String) throws -> String? {
        let targetExt = fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let files = try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            .filter { url in
                guard url.pathExtension.lowercased() == targetExt else { return false }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
                return values?.isRegularFile == true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else { return nil }
        let parts = try files.map { url in
            try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return "" }
        return parts.joined(separator: "\n\n") + "\n"
    }

    // MARK: - Safe Output Path & FFmpeg Arguments

    static func uniqueOutputURL(in directory: URL,
                                stem: String,
                                ext: String,
                                fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let cleanStem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let safeStem = cleanStem.isEmpty ? "output" : cleanStem
        let cleanExt = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        var candidate = directory.appendingPathComponent("\(safeStem).\(cleanExt)")
        var suffix = 2
        while fileExists(candidate.path) {
            candidate = directory.appendingPathComponent("\(safeStem) (\(suffix)).\(cleanExt)")
            suffix += 1
        }
        return candidate
    }

    static func ffmpegConvertArguments(inputPath: String,
                                       outputPath: String,
                                       targetFormat: FileConversionFormat) -> [String] {
        var args = ["-y", "-hide_banner", "-loglevel", "error", "-protocol_whitelist", "file", "-i", inputPath]
        switch targetFormat {
        case .mp4:
            args += ["-c:v", "libx264", "-preset", "fast", "-crf", "22", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
        case .mov:
            args += ["-c:v", "libx264", "-preset", "fast", "-crf", "20", "-c:a", "aac", "-b:a", "192k"]
        case .mp3:
            args += ["-vn", "-c:a", "libmp3lame", "-q:a", "2"]
        case .m4a:
            args += ["-vn", "-c:a", "aac", "-b:a", "192k"]
        case .wav:
            args += ["-vn", "-c:a", "pcm_s16le"]
        case .flac:
            args += ["-vn", "-c:a", "flac"]
        default:
            break
        }
        args.append(outputPath)
        return args
    }
}
