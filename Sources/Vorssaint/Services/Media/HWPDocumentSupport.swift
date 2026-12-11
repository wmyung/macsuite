// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation

/// Pure-Swift, sandbox-safe `.hwp` (v5 OLE2 CFBF) and `.hwpx` (KS X 6101 / OWPML ZIP+XML)
/// document extractor and renderer. Never shells out, never writes untrusted archives to disk,
/// and enforces strict cycle/size/ratio bounds against malformed or adversarial files.
enum HWPDocumentSupport {
    enum HWPError: Error, Equatable, LocalizedError {
        case invalidFormat
        case legacyHWP97
        case passwordProtected
        case distributionProtected
        case corruptedStructure
        case emptyDocument

        var errorDescription: String? {
            switch self {
            case .invalidFormat:
                return "지원하지 않거나 손상된 HWP/HWPX 문서입니다."
            case .legacyHWP97:
                return "구형 HWP 97 (V3.00) 문서입니다. 변환을 위해 LibreOffice가 필요합니다."
            case .passwordProtected:
                return "암호로 보호된 HWP 문서는 변환할 수 없습니다."
            case .distributionProtected:
                return "배포용(복사 방지) HWP 문서는 변환할 수 없습니다."
            case .corruptedStructure:
                return "HWP 문서 내부 구조가 손상되었거나 비정상적입니다."
            case .emptyDocument:
                return "문서에서 추출할 본문 텍스트를 찾지 못했습니다."
            }
        }
    }

    struct TableCell: Equatable {
        let text: String
        let colSpan: Int
        let rowSpan: Int

        init(text: String, colSpan: Int = 1, rowSpan: Int = 1) {
            self.text = text
            self.colSpan = max(1, colSpan)
            self.rowSpan = max(1, rowSpan)
        }
    }

    enum Block: Equatable {
        case paragraph(String)
        case table([[String]])
        case spannedTable([[TableCell]])
    }

    struct ExtractedDocument: Equatable {
        let title: String
        let formatLabel: String
        let blocks: [Block]

        func plainText() -> String {
            var lines: [String] = []
            for block in blocks {
                switch block {
                case .paragraph(let text):
                    lines.append(text)
                case .table(let rows):
                    for row in rows {
                        lines.append(row.joined(separator: "\t"))
                    }
                    lines.append("")
                case .spannedTable(let rows):
                    for row in rows {
                        lines.append(row.map(\.text).joined(separator: "\t"))
                    }
                    lines.append("")
                }
            }
            return lines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        }

        func markdown() -> String {
            var parts: [String] = []
            for block in blocks {
                switch block {
                case .paragraph(let text):
                    parts.append(text)
                case .table(let rows):
                    appendMarkdownTable(rows, to: &parts)
                case .spannedTable(let rows):
                    appendMarkdownTable(rows.map { $0.map(\.text) }, to: &parts)
                }
            }
            return parts.joined(separator: "\n\n")
                .trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        }

        private func appendMarkdownTable(_ rows: [[String]], to parts: inout [String]) {
            guard let header = rows.first, !header.isEmpty else { return }
            let colCount = rows.map(\.count).max() ?? header.count
            func escapeCell(_ s: String) -> String {
                s.replacingOccurrences(of: "|", with: "\\|")
                    .replacingOccurrences(of: "\n", with: "<br>")
            }
            func padRow(_ r: [String]) -> [String] {
                var padded = r.map(escapeCell)
                while padded.count < colCount { padded.append("") }
                return padded
            }
            var tableLines: [String] = []
            tableLines.append("| " + padRow(header).joined(separator: " | ") + " |")
            tableLines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
            for row in rows.dropFirst() {
                tableLines.append("| " + padRow(row).joined(separator: " | ") + " |")
            }
            parts.append(tableLines.joined(separator: "\n"))
        }

        func safeHTML() -> String {
            var body: [String] = []
            for block in blocks {
                switch block {
                case .paragraph(let text):
                    let escaped = PDFFileToolsSupport.escapeHTML(text)
                        .replacingOccurrences(of: "\n", with: "<br>")
                    body.append("<p>\(escaped)</p>")
                case .table(let rows):
                    var t = "<table><tbody>"
                    for row in rows {
                        t += "<tr>"
                        for cell in row {
                            let escaped = PDFFileToolsSupport.escapeHTML(cell)
                                .replacingOccurrences(of: "\n", with: "<br>")
                            t += "<td>\(escaped)</td>"
                        }
                        t += "</tr>"
                    }
                    t += "</tbody></table>"
                    body.append(t)
                case .spannedTable(let rows):
                    var t = "<table><tbody>"
                    for row in rows {
                        t += "<tr>"
                        for cell in row {
                            let escaped = PDFFileToolsSupport.escapeHTML(cell.text)
                                .replacingOccurrences(of: "\n", with: "<br>")
                            var attrs = ""
                            if cell.colSpan > 1 { attrs += " colspan=\"\(cell.colSpan)\"" }
                            if cell.rowSpan > 1 { attrs += " rowspan=\"\(cell.rowSpan)\"" }
                            t += "<td\(attrs)>\(escaped)</td>"
                        }
                        t += "</tr>"
                    }
                    t += "</tbody></table>"
                    body.append(t)
                }
            }
            let safeTitle = PDFFileToolsSupport.escapeHTML(title)
            return """
            <!doctype html>
            <html lang="ko">
            <head>
            <meta charset="utf-8">
            <title>\(safeTitle)</title>
            <style data-macsuite-print="1">
            @page { size: A4; margin: 16mm; }
            body { font-family: -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Malgun Gothic", sans-serif; line-height: 1.65; color: #1c1c1e; max-width: 760px; margin: 0 auto; font-size: 11pt; word-break: keep-all; overflow-wrap: break-word; }
            p { margin: 0 0 0.65em 0; white-space: pre-wrap; }
            table { border-collapse: collapse; width: 100%; margin: 10px 0; font-size: 10pt; }
            tr { page-break-inside: avoid; }
            td { border: 1px solid #b0b0b5; padding: 6px 8px; vertical-align: top; }
            </style>
            </head>
            <body>
            \(body.joined(separator: "\n"))
            </body>
            </html>
            """
        }

        /// Builds a pure `NSAttributedString` suitable for direct `.officeOpenXML` (DOCX)
        /// and `.rtf` (RTF) export when no external layout engine is installed.
        func attributedString() -> NSAttributedString {
            let result = NSMutableAttributedString()
            let bodyFont = NSFont(name: "AppleSDGothicNeo-Regular", size: 11)
                ?? NSFont.systemFont(ofSize: 11)
            let tableFont = NSFont(name: "AppleSDGothicNeo-Regular", size: 10)
                ?? NSFont.systemFont(ofSize: 10)

            let paraStyle = NSMutableParagraphStyle()
            paraStyle.lineSpacing = 3
            paraStyle.paragraphSpacing = 6

            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: NSColor.black,
                .paragraphStyle: paraStyle,
            ]

            for block in blocks {
                switch block {
                case .paragraph(let text):
                    result.append(NSAttributedString(string: text + "\n", attributes: bodyAttrs))
                case .table(let rows):
                    let spanned = rows.map { $0.map { TableCell(text: $0) } }
                    appendAttributedTable(spanned, tableFont: tableFont, bodyAttrs: bodyAttrs, to: result)
                case .spannedTable(let rows):
                    appendAttributedTable(rows, tableFont: tableFont, bodyAttrs: bodyAttrs, to: result)
                }
            }
            return result
        }

        private func appendAttributedTable(
            _ rows: [[TableCell]],
            tableFont: NSFont,
            bodyAttrs: [NSAttributedString.Key: Any],
            to result: NSMutableAttributedString
        ) {
            let colCount = max(1, rows.map { $0.reduce(0) { $0 + $1.colSpan } }.max() ?? 1)
            let textTable = NSTextTable()
            textTable.numberOfColumns = colCount
            textTable.collapsesBorders = true
            textTable.hidesEmptyCells = false
            for (rIdx, row) in rows.enumerated() {
                var colCursor = 0
                for cell in row {
                    let cellBlock = NSTextTableBlock(
                        table: textTable,
                        startingRow: rIdx,
                        rowSpan: cell.rowSpan,
                        startingColumn: colCursor,
                        columnSpan: cell.colSpan
                    )
                    cellBlock.setWidth(1, type: .absoluteValueType, for: .border)
                    cellBlock.setBorderColor(NSColor(calibratedWhite: 0.72, alpha: 1.0))
                    cellBlock.setWidth(4, type: .absoluteValueType, for: .padding)
                    let cellPara = NSMutableParagraphStyle()
                    cellPara.textBlocks = [cellBlock]
                    cellPara.lineSpacing = 2
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: tableFont,
                        .foregroundColor: NSColor.black,
                        .paragraphStyle: cellPara,
                    ]
                    result.append(NSAttributedString(string: cell.text + "\n", attributes: attrs))
                    colCursor += cell.colSpan
                }
            }
            result.append(NSAttributedString(string: "\n", attributes: bodyAttrs))
        }
    }

    // MARK: - Top-level Entry Point

    /// Auto-detects `.hwpx` (ZIP) vs `.hwp` (OLE2 v5) vs legacy HWP97 and extracts structured content.
    static func extract(from data: Data, title: String = "Document") throws -> ExtractedDocument {
        let bytes = [UInt8](data.prefix(32))
        guard bytes.count >= 4 else { throw HWPError.invalidFormat }

        // 1. Legacy HWP 97 (V3.00) signature
        if data.count >= 23,
           let prefix = String(data: data.prefix(23), encoding: .ascii),
           prefix.hasPrefix("HWP Document File V3.") {
            throw HWPError.legacyHWP97
        }

        // 2. HWPX (ZIP signature PK\x03\x04)
        if bytes[0] == 0x50, bytes[1] == 0x4B, bytes[2] == 0x03, bytes[3] == 0x04 {
            return try extractHWPX(from: data, title: title)
        }

        // 3. HWP v5 (OLE2 CFBF signature D0 CF 11 E0 A1 B1 1A E1)
        let ole2Magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        if bytes.count >= 8 && Array(bytes[0..<8]) == ole2Magic {
            return try extractHWPv5(from: data, title: title)
        }

        throw HWPError.invalidFormat
    }

    // MARK: - HWPX (OWPML ZIP + XML)

    static func extractHWPX(from data: Data, title: String = "Document") throws -> ExtractedDocument {
        let limits = InMemoryZIPReader.Limits(
            maxEntries: 1024,
            maxEntryBytes: 15 * 1024 * 1024,
            maxTotalBytes: 40 * 1024 * 1024,
            maxCompressionRatio: 100.0
        )
        let entries: [InMemoryZIPReader.EntryInfo]
        do {
            entries = try InMemoryZIPReader.listEntries(in: data, limits: limits)
        } catch {
            throw HWPError.corruptedStructure
        }

        let byLowerPath: [String: InMemoryZIPReader.EntryInfo] = Dictionary(
            entries.map { ($0.name.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var sectionEntries: [InMemoryZIPReader.EntryInfo] = []

        // Prefer manifest spine order from Contents/content.hpf when present.
        if let hpfEntry = byLowerPath["contents/content.hpf"],
           let hpfData = try? InMemoryZIPReader.readEntry(hpfEntry, from: data, limits: limits) {
            let spinePaths = parseHWPXSpine(from: hpfData)
            for rel in spinePaths {
                let normalized = rel.hasPrefix("contents/") ? rel : "contents/\(rel)"
                if let match = byLowerPath[normalized.lowercased()] {
                    sectionEntries.append(match)
                }
            }
        }

        // Fallback: all Contents/section*.xml sorted numerically.
        if sectionEntries.isEmpty {
            sectionEntries = entries
                .filter { entry in
                    let lower = entry.name.lowercased()
                    return lower.hasPrefix("contents/section") && lower.hasSuffix(".xml")
                }
                .sorted { numericSectionOrder($0.name) < numericSectionOrder($1.name) }
        }

        guard !sectionEntries.isEmpty else {
            throw HWPError.invalidFormat
        }

        var blocks: [Block] = []
        var totalBytesRead = 0
        for entry in sectionEntries {
            let remaining = limits.maxTotalBytes - totalBytesRead
            guard remaining > 0 else { throw HWPError.corruptedStructure }
            let sectionLimits = InMemoryZIPReader.Limits(
                maxEntries: limits.maxEntries,
                maxEntryBytes: min(limits.maxEntryBytes, remaining),
                maxTotalBytes: limits.maxTotalBytes,
                maxCompressionRatio: limits.maxCompressionRatio
            )
            let xmlData: Data
            do {
                xmlData = try InMemoryZIPReader.readEntry(entry, from: data, limits: sectionLimits)
            } catch {
                throw HWPError.corruptedStructure
            }
            totalBytesRead += xmlData.count
            let parsed = parseHWPXSectionXML(xmlData)
            blocks.append(contentsOf: parsed)
        }

        guard !blocks.isEmpty else {
            throw HWPError.emptyDocument
        }
        return ExtractedDocument(title: title, formatLabel: "HWPX", blocks: blocks)
    }

    private static func numericSectionOrder(_ name: String) -> (Int, String) {
        let digits = name.components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { Int($0) }
            .last ?? Int.max
        return (digits, name.lowercased())
    }

    private static func parseHWPXSpine(from data: Data) -> [String] {
        let delegate = HWPXSpineParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.orderedHrefs()
    }

    private static func parseHWPXSectionXML(_ data: Data) -> [Block] {
        let delegate = HWPXSectionParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.blocks
    }

    // MARK: - HWP v5 (OLE2 CFBF + BodyText/Section* + HWPTAG_PARA_TEXT)

    static func extractHWPv5(from data: Data, title: String = "Document") throws -> ExtractedDocument {
        let streams = try readOLE2Streams(from: data)

        guard let fileHeader = streams["fileheader"], fileHeader.count >= 40 else {
            throw HWPError.invalidFormat
        }
        let signature = String(data: fileHeader.prefix(17), encoding: .ascii) ?? ""
        guard signature == "HWP Document File" else {
            throw HWPError.invalidFormat
        }

        let headerBytes = [UInt8](fileHeader)
        let flags = readUInt32LE(headerBytes, at: 36)
        let isCompressed = (flags & 0x01) != 0
        let isEncrypted = (flags & 0x02) != 0
        let isDistribution = (flags & 0x04) != 0

        if isEncrypted { throw HWPError.passwordProtected }
        if isDistribution { throw HWPError.distributionProtected }

        let maxSections = 256
        let maxTotalDecompressedBytes = 50 * 1024 * 1024
        let maxTotalExtractedChars = 2_000_000

        let sectionKeys = streams.keys
            .filter { $0.hasPrefix("bodytext/section") }
            .sorted { numericSectionOrder($0) < numericSectionOrder($1) }

        guard !sectionKeys.isEmpty else {
            throw HWPError.invalidFormat
        }
        guard sectionKeys.count <= maxSections else {
            throw HWPError.corruptedStructure
        }

        var blocks: [Block] = []
        var totalDecompressedBytes = 0
        var totalChars = 0
        for key in sectionKeys {
            guard let rawSection = streams[key] else { continue }
            let remainingBudget = maxTotalDecompressedBytes - totalDecompressedBytes
            guard remainingBudget > 0 else { throw HWPError.corruptedStructure }
            let sectionData: Data
            if isCompressed {
                sectionData = try decompressHWPv5Stream(rawSection, maxOutputBytes: min(20 * 1024 * 1024, remainingBudget))
            } else {
                guard rawSection.count <= remainingBudget else { throw HWPError.corruptedStructure }
                sectionData = rawSection
            }
            totalDecompressedBytes += sectionData.count
            let paragraphs = parseHWPv5SectionRecords(sectionData)
            for p in paragraphs {
                totalChars += p.count
                if totalChars > maxTotalExtractedChars {
                    throw HWPError.corruptedStructure
                }
                blocks.append(.paragraph(p))
            }
        }

        guard !blocks.isEmpty else {
            throw HWPError.emptyDocument
        }
        return ExtractedDocument(title: title, formatLabel: "HWP v5", blocks: blocks)
    }

    private static func decompressHWPv5Stream(_ raw: Data, maxOutputBytes: Int = 20 * 1024 * 1024) throws -> Data {
        if raw.isEmpty { return Data() }
        let maxOut = max(1, maxOutputBytes)
        if let inflated = try? InMemoryZIPReader.inflateRawDeflate(
            raw,
            maxOutputBytes: maxOut,
            maxCompressionRatio: 100.0
        ) {
            return inflated
        }
        // Some non-standard HWP5 writers wrap streams with a 2-byte zlib header + 4-byte Adler32 trailer.
        if raw.count >= 6 {
            let b0 = raw[raw.startIndex]
            let b1 = raw[raw.index(after: raw.startIndex)]
            if (b0 & 0x0F) == 8 && ((Int(b0) << 8) + Int(b1)) % 31 == 0 {
                let stripped = raw.dropFirst(2)
                if let inflated = try? InMemoryZIPReader.inflateRawDeflate(
                    Data(stripped),
                    maxOutputBytes: maxOut,
                    maxCompressionRatio: 100.0
                ) {
                    return inflated
                }
            }
        }
        throw HWPError.corruptedStructure
    }

    /// Walks HWP v5 binary records and decodes `HWPTAG_PARA_TEXT` (tagID == 67).
    static func parseHWPv5SectionRecords(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        var paragraphs: [String] = []
        var cursor = 0
        var recordCount = 0
        let maxRecords = 500_000

        while cursor + 4 <= bytes.count && recordCount < maxRecords {
            recordCount += 1
            let header = readUInt32LE(bytes, at: cursor)
            cursor += 4
            let tagID = header & 0x3FF
            var size = Int((header >> 20) & 0xFFF)
            if size == 0xFFF {
                guard cursor + 4 <= bytes.count else { break }
                size = Int(readUInt32LE(bytes, at: cursor))
                cursor += 4
            }
            guard size >= 0, cursor + size <= bytes.count else { break }

            if tagID == 67 { // HWPTAG_PARA_TEXT
                let decoded = decodeHWPParaText(bytes, offset: cursor, length: size)
                let cleaned = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
                if !cleaned.isEmpty {
                    paragraphs.append(cleaned)
                }
            }
            cursor += size
        }
        return paragraphs
    }

    /// Decodes UTF-16LE `HWPTAG_PARA_TEXT` honoring the HWP 5.0 8-unit inline & extended control codes.
    static func decodeHWPParaText(_ bytes: [UInt8], offset: Int, length: Int) -> String {
        let unitCount = length / 2
        var units: [UInt16] = []
        units.reserveCapacity(unitCount)
        var pos = offset
        for _ in 0..<unitCount {
            units.append(UInt16(bytes[pos]) | (UInt16(bytes[pos + 1]) << 8))
            pos += 2
        }

        var output = String.UnicodeScalarView()
        var i = 0
        while i < units.count {
            let code = units[i]
            switch code {
            case 0:
                i += 1
            case 1, 2, 3, 4, 5, 6, 7, 8, 11, 12, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23:
                // Extended & inline controls occupy 8 UTF-16LE units (16 bytes).
                i += 8
            case 9:
                // Inline tab control occupies 8 UTF-16LE units.
                output.append("\t")
                i += 8
            case 10:
                output.append("\n")
                i += 1
            case 13:
                // Paragraph break
                i += 1
            case 24:
                output.append("-")
                i += 1
            case 30, 31:
                output.append(" ")
                i += 1
            default:
                if code >= 0xD800 && code <= 0xDBFF && i + 1 < units.count {
                    let low = units[i + 1]
                    if low >= 0xDC00 && low <= 0xDFFF {
                        let combined = 0x10000 + ((UInt32(code - 0xD800) << 10) | UInt32(low - 0xDC00))
                        if let scalar = UnicodeScalar(combined) {
                            output.append(scalar)
                        }
                        i += 2
                        continue
                    }
                }
                if code >= 32, let scalar = UnicodeScalar(code) {
                    output.append(scalar)
                }
                i += 1
            }
        }
        return String(output)
    }

    // MARK: - Bounded Pure-Swift OLE2 CFBF Reader

    private struct OLE2DirEntry {
        let name: String
        let objectType: UInt8
        let leftSibling: Int
        let rightSibling: Int
        let childID: Int
        let startSector: UInt32
        let streamSize: Int
    }

    /// Reads all streams from an OLE2 Compound Binary File with cycle detection and sector caps.
    /// Keys are lowercase forward-slash paths such as `"fileheader"` and `"bodytext/section0"`.
    static func readOLE2Streams(from data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        guard bytes.count >= 512 else { throw HWPError.invalidFormat }

        let ole2Magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        guard Array(bytes[0..<8]) == ole2Magic else { throw HWPError.invalidFormat }

        let sectorShift = readUInt16LE(bytes, at: 30)
        let miniSectorShift = readUInt16LE(bytes, at: 32)
        guard sectorShift == 9 || sectorShift == 12 else { throw HWPError.corruptedStructure }
        guard miniSectorShift == 6 else { throw HWPError.corruptedStructure }

        let sectorSize = 1 << Int(sectorShift)
        let miniSectorSize = 1 << Int(miniSectorShift)
        let maxSectors = 262_144
        let maxTotalRawStreamBytes = 50 * 1024 * 1024
        let maxStreamCount = 260

        let numFATSectors = Int(readUInt32LE(bytes, at: 44))
        let firstDirSector = readUInt32LE(bytes, at: 48)
        let miniStreamCutoff = Int(readUInt32LE(bytes, at: 56))
        let firstMiniFATSector = readUInt32LE(bytes, at: 60)
        let numMiniFATSectors = Int(readUInt32LE(bytes, at: 64))
        let firstDIFATSector = readUInt32LE(bytes, at: 68)
        let numDIFATSectors = Int(readUInt32LE(bytes, at: 72))

        let endOfChain: UInt32 = 0xFFFF_FFFE
        let freeSect: UInt32 = 0xFFFF_FFFF

        func sectorOffset(_ sector: UInt32) -> Int? {
            if sector >= 0xFFFF_FFFA { return nil }
            let off = (Int(sector) + 1) * sectorSize
            guard off >= 512, off + sectorSize <= bytes.count else { return nil }
            return off
        }

        // 1. Collect FAT sector numbers from header DIFAT (109 entries) + chained DIFAT sectors.
        var fatSectorIDs: [UInt32] = []
        for i in 0..<109 {
            let sid = readUInt32LE(bytes, at: 76 + i * 4)
            if sid != freeSect && sid != endOfChain {
                fatSectorIDs.append(sid)
            }
        }
        if numDIFATSectors > 0 && firstDIFATSector != endOfChain && firstDIFATSector != freeSect {
            var curDIFAT = firstDIFATSector
            var visitedDIFAT = Set<UInt32>()
            let entriesPerDIFAT = (sectorSize / 4) - 1
            for _ in 0..<min(numDIFATSectors, 1024) {
                if curDIFAT == endOfChain || curDIFAT == freeSect { break }
                guard visitedDIFAT.insert(curDIFAT).inserted else {
                    throw HWPError.corruptedStructure
                }
                guard let off = sectorOffset(curDIFAT) else { throw HWPError.corruptedStructure }
                for j in 0..<entriesPerDIFAT {
                    let sid = readUInt32LE(bytes, at: off + j * 4)
                    if sid != freeSect && sid != endOfChain {
                        fatSectorIDs.append(sid)
                    }
                }
                curDIFAT = readUInt32LE(bytes, at: off + entriesPerDIFAT * 4)
            }
        }

        if numFATSectors > 0 && fatSectorIDs.count > numFATSectors {
            fatSectorIDs = Array(fatSectorIDs.prefix(numFATSectors))
        }
        guard !fatSectorIDs.isEmpty else { throw HWPError.corruptedStructure }

        // 2. Build FAT table.
        var fat: [UInt32] = []
        fat.reserveCapacity(min(fatSectorIDs.count * (sectorSize / 4), maxSectors))
        for sid in fatSectorIDs {
            guard let off = sectorOffset(sid) else { throw HWPError.corruptedStructure }
            for j in 0..<(sectorSize / 4) {
                fat.append(readUInt32LE(bytes, at: off + j * 4))
                if fat.count > maxSectors { throw HWPError.corruptedStructure }
            }
        }

        func readChain(startSector: UInt32, maxBytes: Int) throws -> Data {
            var out = Data()
            var cur = startSector
            var visited = Set<UInt32>()
            while cur != endOfChain && cur != freeSect {
                guard visited.insert(cur).inserted else {
                    throw HWPError.corruptedStructure
                }
                guard visited.count <= maxSectors else {
                    throw HWPError.corruptedStructure
                }
                guard let off = sectorOffset(cur) else {
                    throw HWPError.corruptedStructure
                }
                out.append(contentsOf: bytes[off..<(off + sectorSize)])
                if out.count >= maxBytes {
                    return Data(out.prefix(maxBytes))
                }
                guard Int(cur) < fat.count else { break }
                cur = fat[Int(cur)]
            }
            return out
        }

        // 3. Read Directory stream and parse 128-byte entries.
        let dirData = try readChain(startSector: firstDirSector, maxBytes: 8 * 1024 * 1024)
        let dirBytes = [UInt8](dirData)
        let dirCount = dirBytes.count / 128
        guard dirCount > 0 else { throw HWPError.corruptedStructure }

        var entries: [OLE2DirEntry] = []
        entries.reserveCapacity(dirCount)
        for i in 0..<dirCount {
            let base = i * 128
            let nameByteLen = Int(readUInt16LE(dirBytes, at: base + 64))
            let safeLen = max(0, min(nameByteLen, 64))
            var nameUnits: [UInt16] = []
            var p = 0
            while p + 1 < safeLen {
                let u = UInt16(dirBytes[base + p]) | (UInt16(dirBytes[base + p + 1]) << 8)
                if u == 0 { break }
                nameUnits.append(u)
                p += 2
            }
            let name = String(utf16CodeUnits: nameUnits, count: nameUnits.count)
            let objType = dirBytes[base + 66]
            let left = Int(Int32(bitPattern: readUInt32LE(dirBytes, at: base + 68)))
            let right = Int(Int32(bitPattern: readUInt32LE(dirBytes, at: base + 72)))
            let child = Int(Int32(bitPattern: readUInt32LE(dirBytes, at: base + 76)))
            let startSect = readUInt32LE(dirBytes, at: base + 116)
            let sizeLow = UInt64(readUInt32LE(dirBytes, at: base + 120))
            let sizeHigh = sectorShift == 12 ? UInt64(readUInt32LE(dirBytes, at: base + 124)) : 0
            let fullSize = sizeLow | (sizeHigh << 32)
            let clampedSize = Int(min(fullSize, 40 * 1024 * 1024))
            entries.append(OLE2DirEntry(
                name: name,
                objectType: objType,
                leftSibling: left,
                rightSibling: right,
                childID: child,
                startSector: startSect,
                streamSize: clampedSize
            ))
        }

        // 4. Read MiniFAT & Root MiniStream (used for streams smaller than miniStreamCutoff).
        var miniFAT: [UInt32] = []
        if numMiniFATSectors > 0 && firstMiniFATSector != endOfChain && firstMiniFATSector != freeSect {
            let miniFATData = try readChain(
                startSector: firstMiniFATSector,
                maxBytes: min(numMiniFATSectors * sectorSize, 4 * 1024 * 1024)
            )
            let mfBytes = [UInt8](miniFATData)
            var idx = 0
            while idx + 4 <= mfBytes.count {
                miniFAT.append(readUInt32LE(mfBytes, at: idx))
                idx += 4
            }
        }
        let rootMiniStream: [UInt8]
        if let root = entries.first, root.objectType == 5, root.streamSize > 0,
           root.startSector != endOfChain, root.startSector != freeSect {
            let data = try readChain(startSector: root.startSector, maxBytes: root.streamSize)
            rootMiniStream = [UInt8](data)
        } else {
            rootMiniStream = []
        }

        func readMiniChain(startSector: UInt32, size: Int) throws -> Data {
            var out = Data()
            var cur = startSector
            var visited = Set<UInt32>()
            while cur != endOfChain && cur != freeSect && out.count < size {
                guard visited.insert(cur).inserted else {
                    throw HWPError.corruptedStructure
                }
                guard visited.count <= maxSectors else {
                    throw HWPError.corruptedStructure
                }
                let off = Int(cur) * miniSectorSize
                guard off >= 0, off + miniSectorSize <= rootMiniStream.count else {
                    throw HWPError.corruptedStructure
                }
                out.append(contentsOf: rootMiniStream[off..<(off + miniSectorSize)])
                guard Int(cur) < miniFAT.count else { break }
                cur = miniFAT[Int(cur)]
            }
            return Data(out.prefix(size))
        }

        // 5. Traverse the Red-Black directory tree starting from Root Entry's child.
        var result: [String: Data] = [:]
        var visitedDIDs = Set<Int>()
        var cumulativeStreamBytes = 0

        func walkTree(did: Int, prefix: String, depth: Int) throws {
            guard did >= 0, did < entries.count, depth <= 256 else { return }
            guard visitedDIDs.insert(did).inserted else { return }
            let entry = entries[did]
            if entry.leftSibling >= 0 {
                try walkTree(did: entry.leftSibling, prefix: prefix, depth: depth + 1)
            }
            let lowerName = entry.name.lowercased()
            let fullPath = prefix.isEmpty ? lowerName : "\(prefix)/\(lowerName)"
            if entry.objectType == 1 { // Storage
                if entry.childID >= 0 {
                    try walkTree(did: entry.childID, prefix: fullPath, depth: depth + 1)
                }
            } else if entry.objectType == 2 { // Stream
                // Only decode streams we actually need for HWP v5 extraction with strict cumulative budgets.
                if fullPath == "fileheader" || fullPath.hasPrefix("bodytext/section") {
                    guard result.count < maxStreamCount else { throw HWPError.corruptedStructure }
                    let remainingBytes = maxTotalRawStreamBytes - cumulativeStreamBytes
                    guard entry.streamSize <= remainingBytes else { throw HWPError.corruptedStructure }
                    let streamData: Data
                    if entry.streamSize == 0 {
                        streamData = Data()
                    } else if entry.streamSize < miniStreamCutoff && !rootMiniStream.isEmpty {
                        streamData = try readMiniChain(startSector: entry.startSector, size: entry.streamSize)
                    } else {
                        streamData = try readChain(startSector: entry.startSector, maxBytes: entry.streamSize)
                    }
                    cumulativeStreamBytes += streamData.count
                    guard cumulativeStreamBytes <= maxTotalRawStreamBytes else { throw HWPError.corruptedStructure }
                    result[fullPath] = streamData
                }
            }
            if entry.rightSibling >= 0 {
                try walkTree(did: entry.rightSibling, prefix: prefix, depth: depth + 1)
            }
        }

        if let root = entries.first, root.childID >= 0 {
            try walkTree(did: root.childID, prefix: "", depth: 0)
        }
        return result
    }

    private static func readUInt16LE(_ b: [UInt8], at i: Int) -> UInt16 {
        UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }

    private static func readUInt32LE(_ b: [UInt8], at i: Int) -> UInt32 {
        UInt32(b[i])
            | (UInt32(b[i + 1]) << 8)
            | (UInt32(b[i + 2]) << 16)
            | (UInt32(b[i + 3]) << 24)
    }
}

// MARK: - HWPX XML Delegates

private final class HWPXSpineParserDelegate: NSObject, XMLParserDelegate {
    private var idToHref: [String: String] = [:]
    private var spineIDRefs: [String] = []

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if local == "item", let id = attributeDict["id"], let href = attributeDict["href"] {
            idToHref[id] = href
        } else if local == "itemref", let idref = attributeDict["idref"] {
            spineIDRefs.append(idref)
        }
    }

    func orderedHrefs() -> [String] {
        spineIDRefs.compactMap { idToHref[$0] }
    }
}

private final class HWPXSectionParserDelegate: NSObject, XMLParserDelegate {
    var blocks: [HWPDocumentSupport.Block] = []

    private var inTextElement = false
    private var tableDepth = 0
    private var currentParagraph = ""
    private var currentTableRows: [[HWPDocumentSupport.TableCell]] = []
    private var currentRowCells: [HWPDocumentSupport.TableCell] = []
    private var currentCellParagraphs: [String] = []
    private var currentCellColSpan = 1
    private var currentCellRowSpan = 1

    private func localName(_ raw: String) -> String {
        raw.split(separator: ":").last.map(String.init)?.lowercased() ?? raw.lowercased()
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch localName(elementName) {
        case "tbl":
            if tableDepth == 0 {
                currentTableRows = []
            }
            tableDepth += 1
        case "tr":
            if tableDepth == 1 {
                currentRowCells = []
            }
        case "tc":
            if tableDepth == 1 {
                currentCellParagraphs = []
                currentCellColSpan = 1
                currentCellRowSpan = 1
            }
        case "cellspan":
            if tableDepth == 1 {
                if let cs = attributeDict["colSpan"].flatMap(Int.init), cs >= 1 {
                    currentCellColSpan = min(cs, 64)
                }
                if let rs = attributeDict["rowSpan"].flatMap(Int.init), rs >= 1 {
                    currentCellRowSpan = min(rs, 256)
                }
            }
        case "p":
            currentParagraph = ""
        case "t":
            inTextElement = true
        case "tab":
            currentParagraph.append("\t")
        case "linebreak":
            currentParagraph.append("\n")
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTextElement {
            currentParagraph.append(string)
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        switch localName(elementName) {
        case "t":
            inTextElement = false
        case "p":
            let cleaned = currentParagraph.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            currentParagraph = ""
            if tableDepth > 0 {
                if !cleaned.isEmpty {
                    currentCellParagraphs.append(cleaned)
                }
            } else if !cleaned.isEmpty {
                blocks.append(.paragraph(cleaned))
            }
        case "tc":
            if tableDepth == 1 {
                currentRowCells.append(HWPDocumentSupport.TableCell(
                    text: currentCellParagraphs.joined(separator: "\n"),
                    colSpan: currentCellColSpan,
                    rowSpan: currentCellRowSpan
                ))
                currentCellParagraphs = []
                currentCellColSpan = 1
                currentCellRowSpan = 1
            }
        case "tr":
            if tableDepth == 1 {
                currentTableRows.append(currentRowCells)
                currentRowCells = []
            }
        case "tbl":
            tableDepth = max(0, tableDepth - 1)
            if tableDepth == 0 {
                if !currentTableRows.isEmpty {
                    let hasSpans = currentTableRows.contains { row in
                        row.contains { $0.colSpan > 1 || $0.rowSpan > 1 }
                    }
                    if hasSpans {
                        blocks.append(.spannedTable(currentTableRows))
                    } else {
                        blocks.append(.table(currentTableRows.map { $0.map(\.text) }))
                    }
                }
                currentTableRows = []
            }
        default:
            break
        }
    }
}
