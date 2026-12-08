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
    case docx, rtf, html, txt, md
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
    static let documentExtensions: Set<String> = ["docx", "doc", "rtf", "html", "htm", "txt", "md", "markdown", "hwp", "hwpx"]
    static let dataExtensions: Set<String> = ["csv", "tsv", "json", "plist"]
    static let mediaExtensions: Set<String> = ["mp4", "mov", "mkv", "webm", "avi", "m4v", "m4a", "mp3", "wav", "flac", "ogg", "aac"]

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
            return [.pdf, .docx, .rtf, .html, .txt, .md]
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

        for line in lines {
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
                continue
            }
            if inCodeBlock {
                html.append(escapeHTML(line))
                continue
            }
            if trimmed.isEmpty {
                closeLists()
                continue
            }
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                if hashes.count >= 1 && hashes.count <= 6 {
                    let rest = trimmed.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty {
                        closeLists()
                        html.append("<h\(hashes.count)>\(renderInlineMarkdown(rest))</h\(hashes.count)>")
                        continue
                    }
                }
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeLists()
                html.append("<hr>")
                continue
            }
            if trimmed.hasPrefix("> ") {
                closeLists()
                html.append("<blockquote>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</blockquote>")
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                if inOrderedList { html.append("</ol>"); inOrderedList = false }
                if !inUnorderedList { html.append("<ul>"); inUnorderedList = true }
                html.append("<li>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</li>")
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
                continue
            }
            closeLists()
            html.append("<p>\(renderInlineMarkdown(trimmed))</p>")
        }
        closeLists()
        if inCodeBlock { html.append("</code></pre>") }

        let safeTitle = escapeHTML(title)
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(safeTitle)</title>
        <style>
        body { font-family: -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", sans-serif; line-height: 1.6; color: #1c1c1e; max-width: 720px; margin: 24px auto; font-size: 13px; }
        h1, h2, h3 { margin-top: 1.2em; margin-bottom: 0.4em; }
        pre { background: #f2f2f7; padding: 10px 12px; border-radius: 6px; overflow-x: auto; font-family: Menlo, monospace; font-size: 11.5px; }
        code { background: #f2f2f7; padding: 1px 4px; border-radius: 4px; font-family: Menlo, monospace; font-size: 12px; }
        pre code { background: transparent; padding: 0; }
        blockquote { border-left: 3px solid #c7c7cc; margin: 8px 0; padding-left: 12px; color: #48484a; }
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
        // Italic *...*
        out = replaceRegex(out, pattern: "\\*([^*]+)\\*") { m in "<em>\(m[1])</em>" }
        // Links [label](https://...) — strict http/https allowlist only
        out = replaceRegex(out, pattern: "\\[([^\\]]+)\\]\\((https?://[^\\s\\)]+)\\)") { m in
            "<a href=\"\(m[2])\">\(m[1])</a>"
        }
        return out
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
