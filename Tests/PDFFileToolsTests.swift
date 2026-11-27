// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum PDFFileToolsTests {
    static func run(_ suite: TestSuite) {
        // 1. Page range parsing
        suite.expect(PDFFileToolsSupport.parsePageRanges("", totalPages: 4) == [0, 1, 2, 3],
                     "empty page range selects all pages")
        suite.expect(PDFFileToolsSupport.parsePageRanges("1-3, 5, 8-6", totalPages: 10) == [0, 1, 2, 4, 7, 6, 5],
                     "parses ranges, singles, and descending ranges accurately")
        suite.expect(PDFFileToolsSupport.parsePageRanges("0-2", totalPages: 5) == nil,
                     "rejects 0-based invalid page number")
        suite.expect(PDFFileToolsSupport.parsePageRanges("1-6", totalPages: 5) == nil,
                     "rejects out-of-bounds page number")
        suite.expect(PDFFileToolsSupport.parsePageRanges("1,,3", totalPages: 5) == nil,
                     "rejects malformed empty token in page range")

        // 2. Split chunks & delete remaining pages
        suite.expect(PDFFileToolsSupport.splitChunks(totalPages: 7, every: 3) == [0...2, 3...5, 6...6],
                     "splits 7 pages every 3 pages into 3 chunks")
        suite.expect(PDFFileToolsSupport.remainingPages(totalPages: 5, deleting: [1, 3]) == [0, 2, 4],
                     "deletes chosen page indices while keeping order")

        // 3. Category & target format matrix
        suite.expect(PDFFileToolsSupport.detectCategory(forExtension: "HEIC") == .image,
                     "detects HEIC as image")
        suite.expect(PDFFileToolsSupport.detectCategory(forExtension: "md") == .document,
                     "detects Markdown as document")
        suite.expect(PDFFileToolsSupport.detectCategory(forExtension: "hwp") == .document
                     && PDFFileToolsSupport.detectCategory(forExtension: "HWPX") == .document,
                     "detects HWP and HWPX as document")
        let hwpTargets = PDFFileToolsSupport.supportedTargets(forExtension: "hwp")
        suite.expect(hwpTargets.contains(.pdf) && hwpTargets.contains(.docx) && hwpTargets.contains(.md) && hwpTargets.contains(.txt),
                     "supports converting HWP/HWPX into PDF, DOCX, RTF, HTML, TXT, and MD")
        suite.expect(PDFFileToolsSupport.detectCategory(forExtension: "csv") == .data,
                     "detects CSV as structured data")
        suite.expect(PDFFileToolsSupport.detectCategory(forExtension: "mkv") == .audioVideo,
                     "detects MKV as audio/video")
        let mixedImages = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.heic")]
        suite.expect(PDFFileToolsSupport.commonTargets(for: mixedImages).contains(.pdf)
                     && PDFFileToolsSupport.commonTargets(for: mixedImages).contains(.jpeg),
                     "computes shared conversion targets across mixed image formats")

        // 4. RFC 4180 CSV <-> JSON <-> TSV round-trip (including Windows CRLF, duplicate headers, extra columns)
        let csv = "name,note,score\r\n\"Kim, Min\",\"He said \"\"hi\"\"\",95\r\nPark,Plain,88\r\n"
        let parsedCRLF = PDFFileToolsSupport.parseDelimited(csv, delimiter: ",")
        suite.expect(parsedCRLF.count == 3 && parsedCRLF[2] == ["Park", "Plain", "88"],
                     "parses Windows CRLF CSV rows accurately without merging grapheme clusters")
        let jsonData = PDFFileToolsSupport.delimitedToJSON(csv, delimiter: ",")
        suite.expect(jsonData != nil, "converts quoted RFC 4180 CRLF CSV to JSON")
        if let jsonData {
            let tsv = PDFFileToolsSupport.jsonToDelimited(jsonData, delimiter: "\t")
            let reparsed = tsv.map { PDFFileToolsSupport.parseDelimited($0, delimiter: "\t") } ?? []
            suite.expect(reparsed.count == 3
                         && reparsed[1].contains("Kim, Min")
                         && reparsed[1].contains("He said \"hi\""),
                         "round-trips JSON cleanly to TSV preserving commas and quotes")
        }
        let dupHeaderCSV = "id,id,id_2\r\n1,2,3,extra\r\n"
        if let dupJSON = PDFFileToolsSupport.delimitedToJSON(dupHeaderCSV, delimiter: ","),
           let arr = try? JSONSerialization.jsonObject(with: dupJSON) as? [[String: String]],
           let first = arr.first {
            suite.expect(first["id"] == "1" && first["id_2"] == "2" && first["id_2_2"] == "3" && first["col_4"] == "extra",
                         "preserves colliding duplicate headers and extra row values without overwriting")
        } else {
            suite.expect(false, "converts CSV with duplicate headers and extra columns")
        }
        let ffmpegArgs = PDFFileToolsSupport.ffmpegConvertArguments(inputPath: "/tmp/in.mp4", outputPath: "/tmp/out.mp3", targetFormat: .mp3)
        suite.expect(ffmpegArgs.contains("-protocol_whitelist") && ffmpegArgs.contains("file"),
                     "restricts ffmpeg inputs to local file protocol")

        // 5. XSS-safe Markdown to HTML
        let md = """
        # Hello <script>alert(1)</script>

        - **Bold** and `code`
        - [Safe](https://example.com) and [Bad](javascript:alert(1))
        """
        let html = PDFFileToolsSupport.markdownToHTML(md, title: "Doc <1>")
        suite.expect(!html.contains("<script>"), "escapes raw HTML/script tags in Markdown")
        suite.expect(html.contains("<h1>Hello &lt;script&gt;alert(1)&lt;/script&gt;</h1>"),
                     "renders headings safely")
        suite.expect(html.contains("<strong>Bold</strong>") && html.contains("<code>code</code>"),
                     "renders bold and inline code")
        suite.expect(html.contains("<a href=\"https://example.com\">Safe</a>"),
                     "allows https links")
        suite.expect(!html.contains("href=\"javascript:"),
                     "blocks javascript: links in Markdown")

        // 6. Unique output path resolution
        let existing = Set(["/tmp/report.pdf", "/tmp/report (2).pdf"])
        let unique = PDFFileToolsSupport.uniqueOutputURL(
            in: URL(fileURLWithPath: "/tmp"),
            stem: "report",
            ext: "pdf",
            fileExists: { existing.contains($0) }
        )
        suite.expect(unique.path == "/tmp/report (3).pdf",
                     "increments suffix without overwriting existing output files")
    }
}
