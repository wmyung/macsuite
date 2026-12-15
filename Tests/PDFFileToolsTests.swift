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

        // 5. XSS-safe Markdown to HTML (including GFM pipe tables, strikethrough, task lists, print CSS)
        let md = """
        # Hello <script>alert(1)</script>

        - **Bold**, ~~strike~~, and `code`
        - [x] Done item
        - [Safe](https://example.com) and [Bad](javascript:alert(1))

        | 항목 | 결과 |
        |---|:---:|
        | 표 | 유지 |
        """
        let html = PDFFileToolsSupport.markdownToHTML(md, title: "Doc <1>")
        suite.expect(!html.contains("<script>"), "escapes raw HTML/script tags in Markdown")
        suite.expect(html.contains("<h1>Hello &lt;script&gt;alert(1)&lt;/script&gt;</h1>"),
                     "renders headings safely")
        suite.expect(html.contains("<strong>Bold</strong>") && html.contains("<del>strike</del>") && html.contains("<code>code</code>"),
                     "renders bold, strikethrough, and inline code")
        suite.expect(html.contains("<table><thead><tr>") && html.contains("<th style=\"text-align:center\">결과</th>") && html.contains("<td style=\"text-align:center\">유지</td>"),
                     "renders GFM pipe tables with column alignment")
        suite.expect(html.contains("☑ Done item"), "renders task list checkboxes")
        suite.expect(html.contains("@page { size: A4;"), "includes A4 print pagination CSS")
        suite.expect(html.contains("<a href=\"https://example.com\">Safe</a>"),
                     "allows https links")
        suite.expect(!html.contains("href=\"javascript:"),
                     "blocks javascript: links in Markdown")

        // 5b. Structural HTML -> Markdown fallback & structured PDF -> Markdown
        let sampleHTML = """
        <html><head><style>body{color:red;}</style><script>evil()</script></head>
        <body><h1>Report</h1><p>With <strong>bold</strong> and <a href="https://example.com">link</a>.</p>
        <table><tr><th>ColA</th><th>ColB</th></tr><tr><td>1</td><td>2</td></tr></table></body></html>
        """
        let convertedMD = PDFFileToolsSupport.htmlToMarkdown(sampleHTML)
        suite.expect(!convertedMD.contains("evil()")
                        && convertedMD.contains("# Report")
                        && convertedMD.contains("**bold**")
                        && convertedMD.contains("[link](https://example.com)")
                        && convertedMD.contains("| ColA | ColB |")
                        && convertedMD.contains("| 1 | 2 |"),
                     "htmlToMarkdown preserves headings, bold, links, and tables while stripping scripts/styles")

        let pdfMD = PDFFileToolsSupport.structuredPDFToMarkdown(pages: [
            "제 1 장 서론\n첫 번째 문장입니다.\n• 항목 하나\n• 항목 둘",
            "제 2 장 결론\n마무리 문장입니다.",
        ])
        suite.expect(pdfMD.contains("## 제 1 장 서론")
                        && pdfMD.contains("- 항목 하나")
                        && pdfMD.contains("---"),
                     "structuredPDFToMarkdown reconstructs headings, bullets, and page separators")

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

        // 7. Multi-engine document conversion router (Filee / rhwp / LibreOffice / Pandoc / pdf2docx / WebKit)
        let noEngines = DocumentEngineAvailability()
        let fullEngines = DocumentEngineAvailability(
            rhwpPath: "/mock/rhwp",
            libreOfficePath: "/mock/soffice",
            hasLibreOfficeH2Orestart: false,
            pandocPath: "/mock/pandoc",
            pdf2docxPath: "/mock/pdf2docx",
            markitdownPath: "/mock/markitdown",
            pdftotextPath: "/mock/pdftotext",
            uvPath: "/mock/uv",
            python3Path: "/usr/bin/python3"
        )
        let loH2OEngines = DocumentEngineAvailability(
            rhwpPath: "/mock/rhwp",
            libreOfficePath: "/mock/soffice",
            hasLibreOfficeH2Orestart: true,
            pandocPath: "/mock/pandoc"
        )

        suite.expect(PDFFileToolsSupport.detectCategory(forExtension: "pdf") == .document
                        && PDFFileToolsSupport.detectCategory(forExtension: "pptx") == .document
                        && PDFFileToolsSupport.detectCategory(forExtension: "xlsx") == .document
                        && PDFFileToolsSupport.supportedTargets(forExtension: "pdf").contains(.docx)
                        && PDFFileToolsSupport.supportedTargets(forExtension: "pdf").contains(.hwpx)
                        && !PDFFileToolsSupport.supportedTargets(forExtension: "pdf").contains(.pdf),
                     "PDF, PPTX, and XLSX are routed as document inputs with appropriate targets")

        let hwpToPDFBest = DocumentConversionRouter.planRoute(sourceExtension: "hwp", target: .pdf, engines: fullEngines)
        suite.expect(hwpToPDFBest.steps == [.rhwpExportPDF] && hwpToPDFBest.fidelity == .high,
                     "HWP -> PDF selects rhwp native layout engine when installed")

        let hwpToPDFFallback = DocumentConversionRouter.planRoute(sourceExtension: "hwpx", target: .pdf, engines: noEngines)
        suite.expect(!hwpToPDFFallback.isSupported
                        && hwpToPDFFallback.recommendedEngine == .rhwp
                        && hwpToPDFFallback.canAutoInstallRecommendedEngine(with: noEngines),
                     "HWPX -> PDF without rhwp refuses degraded plain-text HTML and schedules auto-install of rhwp")

        let hwpToDocxNoEngines = DocumentConversionRouter.planRoute(sourceExtension: "hwp", target: .docx, engines: noEngines)
        suite.expect(!hwpToDocxNoEngines.isSupported
                        && hwpToDocxNoEngines.recommendedEngine == .rhwp
                        && hwpToDocxNoEngines.canAutoInstallRecommendedEngine(with: noEngines),
                     "HWP -> DOCX without rhwp refuses degraded textutil output and schedules auto-install of rhwp")

        let hwpToDocxRhwpPandocOnly = DocumentConversionRouter.planRoute(
            sourceExtension: "hwp",
            target: .docx,
            engines: DocumentEngineAvailability(rhwpPath: "/mock/rhwp", pandocPath: "/mock/pandoc", python3Path: "/usr/bin/python3")
        )
        suite.expect(!hwpToDocxRhwpPandocOnly.isSupported
                        && hwpToDocxRhwpPandocOnly.recommendedEngine == .pdf2docx
                        && hwpToDocxRhwpPandocOnly.canAutoInstallRecommendedEngine(with: DocumentEngineAvailability(python3Path: "/usr/bin/python3")),
                     "HWP -> DOCX with only rhwp+Pandoc refuses layout-losing Markdown path and schedules pdf2docx auto-install")

        let docxToPDFNoEngines = DocumentConversionRouter.planRoute(sourceExtension: "docx", target: .pdf, engines: noEngines)
        suite.expect(!docxToPDFNoEngines.isSupported
                        && docxToPDFNoEngines.recommendedEngine == .libreOffice
                        && docxToPDFNoEngines.canAutoInstallRecommendedEngine(with: noEngines),
                     "DOCX -> PDF without LibreOffice refuses degraded textutil/Pandoc HTML and schedules auto-install of LibreOffice")

        let managedLOPath = LibreOfficeReleaseSpec.managedSofficeBinaryURL(hostBundleID: "com.wmyung.macsuite").path
        let detectedManagedLO = DocumentEngineAvailability.detect(
            hostBundleID: "com.wmyung.macsuite",
            isExecutable: { $0 == managedLOPath },
            fileExists: { _ in false }
        )
        suite.expect(detectedManagedLO.libreOfficePath == managedLOPath
                        && LibreOfficeReleaseSpec.pinnedSHA256.count == 64
                        && LibreOfficeReleaseSpec.downloadURLString.hasPrefix("https://"),
                     "detects MacSuite-managed LibreOffice.app and pins valid HTTPS + SHA-256 release metadata")

        let hwpToDocxH2O = DocumentConversionRouter.planRoute(sourceExtension: "hwp", target: .docx, engines: loH2OEngines)
        suite.expect(hwpToDocxH2O.steps == [.libreOfficeConvert(targetFilter: "docx", inFilter: nil)],
                     "HWP -> DOCX prefers LibreOffice+H2Orestart when installed")

        let hwpToDocxMulti = DocumentConversionRouter.planRoute(sourceExtension: "hwp", target: .docx, engines: fullEngines)
        suite.expect(hwpToDocxMulti.steps == [.rhwpExportPDF, .pdf2docxConvert] && hwpToDocxMulti.fidelity == .high,
                     "HWP -> DOCX chains rhwp export-pdf -> pdf2docx for high-fidelity layout")

        let docxToPDF = DocumentConversionRouter.planRoute(sourceExtension: "docx", target: .pdf, engines: fullEngines)
        suite.expect(docxToPDF.steps == [.libreOfficeConvert(targetFilter: "pdf", inFilter: nil)] && docxToPDF.fidelity == .high,
                     "DOCX -> PDF uses LibreOffice headless for full layout preservation")

        let docToMD = DocumentConversionRouter.planRoute(sourceExtension: "doc", target: .md, engines: fullEngines)
        suite.expect(docToMD.steps == [
            .libreOfficeConvert(targetFilter: "docx", inFilter: nil),
            .pandocConvert(fromFormat: "docx", toFormat: "gfm", standalone: false, embedResources: false),
        ], "legacy DOC -> MD chains LibreOffice -> Pandoc GFM instead of dumping plain text")

        let docxToMDFallback = DocumentConversionRouter.planRoute(sourceExtension: "docx", target: .md, engines: noEngines)
        suite.expect(docxToMDFallback.steps == [.textutilConvert(format: "html"), .builtInHTMLToMarkdown],
                     "DOCX -> MD without Pandoc converts via HTML -> structured Markdown instead of textutil txt")

        let pdfToDocxBest = DocumentConversionRouter.planRoute(sourceExtension: "pdf", target: .docx, engines: fullEngines)
        suite.expect(pdfToDocxBest.steps == [.pdf2docxConvert] && pdfToDocxBest.fidelity == .high,
                     "PDF -> DOCX prefers pdf2docx when installed")

        let pdfToDocxLO = DocumentConversionRouter.planRoute(
            sourceExtension: "pdf",
            target: .docx,
            engines: DocumentEngineAvailability(libreOfficePath: "/mock/soffice")
        )
        suite.expect(pdfToDocxLO.steps == [.libreOfficeConvert(targetFilter: "docx", inFilter: "writer_pdf_import")],
                     "PDF -> DOCX falls back to LibreOffice writer_pdf_import")

        let pdfToDocxNone = DocumentConversionRouter.planRoute(sourceExtension: "pdf", target: .docx, engines: noEngines)
        suite.expect(!pdfToDocxNone.isSupported && pdfToDocxNone.recommendedEngine == .pdf2docx,
                     "PDF -> DOCX refuses silent broken text output when neither pdf2docx nor LibreOffice is installed")

        let pdfToHWPX = DocumentConversionRouter.planRoute(sourceExtension: "pdf", target: .hwpx, engines: fullEngines)
        suite.expect(pdfToHWPX.steps == [.rhwpImportPDF(target: .hwpx)],
                     "PDF -> HWPX uses rhwp import-pdf")

        let mdToPDF = DocumentConversionRouter.planRoute(sourceExtension: "md", target: .pdf, engines: noEngines)
        suite.expect(mdToPDF.steps == [.builtInMarkdownToHTML, .webKitHTMLToPDF] && mdToPDF.fidelity == .high,
                     "Markdown -> PDF uses built-in WebKit paginated A4 PDF engine")

        let injected = DocumentConversionRouter.injectPrintCSSIfNeeded(into: "<html><head></head><body>Hi</body></html>")
        suite.expect(injected.contains("@page { size: A4;")
                        && DocumentConversionRouter.injectPrintCSSIfNeeded(into: injected) == injected,
                     "injectPrintCSSIfNeeded injects A4 CSS cleanly and is idempotent")

        // 7b. Multi-page natural-sorted merge for rhwp per-page Markdown / TXT exports
        let mergeTmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-merge-pages-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: mergeTmp) }
        try? FileManager.default.createDirectory(at: mergeTmp, withIntermediateDirectories: true)
        try? Data("Page Ten".utf8).write(to: mergeTmp.appendingPathComponent("doc_p10.md"))
        try? Data("Page One".utf8).write(to: mergeTmp.appendingPathComponent("doc_p1.md"))
        try? Data("Page Two".utf8).write(to: mergeTmp.appendingPathComponent("doc_p2.md"))
        let mergedPages = try? PDFFileToolsSupport.mergeNaturalSortedTextFiles(in: mergeTmp, fileExtension: "md")
        suite.expect(mergedPages == "Page One\n\nPage Two\n\nPage Ten\n",
                     "mergeNaturalSortedTextFiles concatenates multi-page rhwp outputs in exact numeric order without dropping pages")

        // 8. Capture & Screen OCR default shortcuts: ⌥⌘3 full screen, ⌥⌘4 selection, ⌥⌘6 OCR, ⌥⌘7 scrolling
        suite.expect(GlobalShortcut.screenshotFullScreenDefault == GlobalShortcut(keyCode: 20, modifiers: [.option, .command])
                        && GlobalShortcut.screenshotFullScreenDefault.displayString == "⌥⌘3"
                        && GlobalShortcut.screenshotDefault == GlobalShortcut(keyCode: 21, modifiers: [.option, .command])
                        && GlobalShortcut.screenshotDefault.displayString == "⌥⌘4"
                        && GlobalShortcut.screenOCRDefault == GlobalShortcut(keyCode: 22, modifiers: [.option, .command])
                        && GlobalShortcut.screenOCRDefault.displayString == "⌥⌘6"
                        && GlobalShortcut.screenshotScrollingDefault == GlobalShortcut(keyCode: 26, modifiers: [.option, .command])
                        && GlobalShortcut.screenshotScrollingDefault.displayString == "⌥⌘7"
                        && Defaults.registeredDefaults[DefaultsKey.screenshotFullScreenShortcutEnabled] as? Bool == true
                        && Defaults.registeredDefaults[DefaultsKey.screenshotShortcutEnabled] as? Bool == true
                        && Defaults.registeredDefaults[DefaultsKey.screenOCRShortcutEnabled] as? Bool == true
                        && Defaults.registeredDefaults[DefaultsKey.screenshotScrollingShortcutEnabled] as? Bool == true,
                     "capture & OCR defaults use ⌥⌘3/4/6/7 and start enabled while remaining user-editable")
        // 9. Universal PDF-convertible eligibility for PDF editor drop/pick targets
        let expectedPDFEligible = ["pdf", "PDF", "hwp", "hwpx", "docx", "doc", "odt", "rtf", "pptx", "ppt", "xlsx", "xls", "html", "htm", "md", "markdown", "txt", "png", "jpg", "jpeg", "heic", "tiff", "bmp", "gif", "webp"]
        suite.expect(expectedPDFEligible.allSatisfy { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0) },
                     "all PDF, document, and image formats are accepted in PDF editing and merging workflows")
        let expectedPDFRejected = ["mp4", "mp3", "mov", "csv", "tsv", "json", "plist", "zip", "dmg", ""]
        suite.expect(expectedPDFRejected.allSatisfy { !PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0) },
                     "non-PDF-convertible data, media, and archive formats are rejected from PDF editor drop targets")

        // 10. Output directory resolution (defaults to original file's own folder)
        let srcFile = URL(fileURLWithPath: "/Users/example/Documents/Report/draft.hwp")
        let srcDir = URL(fileURLWithPath: "/Users/example/Documents/Report", isDirectory: true)
        let fallbackDir = URL(fileURLWithPath: "/Users/example/Downloads", isDirectory: true)
        let customDir = "/Users/example/Desktop/Converted"
        let explicitOverride = URL(fileURLWithPath: "/Users/example/Projects/Out", isDirectory: true)

        let defaultOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: nil,
            customOutputDirectory: nil,
            fallbackDirectory: fallbackDir,
            isWritable: { _ in true }
        )
        suite.expect(defaultOut.standardizedFileURL.path == srcDir.standardizedFileURL.path,
                     "default conversion saves in the original file's own folder")

        let unwritableSourceOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: nil,
            customOutputDirectory: nil,
            fallbackDirectory: fallbackDir,
            isWritable: { path in path != srcDir.path }
        )
        suite.expect(unwritableSourceOut.standardizedFileURL.path == fallbackDir.standardizedFileURL.path,
                     "falls back to fallback directory when source folder is not writable")

        let customOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: nil,
            customOutputDirectory: customDir,
            fallbackDirectory: fallbackDir,
            preferSourceOverCustom: false,
            isWritable: { _ in true }
        )
        suite.expect(customOut.standardizedFileURL.path == URL(fileURLWithPath: customDir, isDirectory: true).standardizedFileURL.path,
                     "respects explicitly configured custom output folder when set")

        let finderQuickOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: nil,
            customOutputDirectory: customDir,
            fallbackDirectory: fallbackDir,
            preferSourceOverCustom: true,
            isWritable: { _ in true }
        )
        suite.expect(finderQuickOut.standardizedFileURL.path == srcDir.standardizedFileURL.path,
                     "preferSourceOverCustom keeps Finder quick-convert output alongside each source file")

        let finderQuickUnwritableOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: nil,
            customOutputDirectory: customDir,
            fallbackDirectory: fallbackDir,
            preferSourceOverCustom: true,
            isWritable: { path in path != srcDir.path }
        )
        suite.expect(finderQuickUnwritableOut.standardizedFileURL.path == fallbackDir.standardizedFileURL.path,
                     "preferSourceOverCustom falls back directly to Downloads when source folder is unwritable instead of jumping to custom folder")

        let bothUnwritableOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: nil,
            customOutputDirectory: customDir,
            fallbackDirectory: fallbackDir,
            preferSourceOverCustom: false,
            isWritable: { path in path == fallbackDir.path }
        )
        suite.expect(bothUnwritableOut.standardizedFileURL.path == fallbackDir.standardizedFileURL.path,
                     "falls back to Downloads when both custom folder and source folder are unwritable")

        let overrideOut = PDFFileToolsSupport.resolveOutputDirectory(
            forSource: srcFile,
            override: explicitOverride,
            customOutputDirectory: customDir,
            fallbackDirectory: fallbackDir,
            preferSourceOverCustom: true,
            isWritable: { _ in true }
        )
        suite.expect(overrideOut.standardizedFileURL.path == explicitOverride.standardizedFileURL.path,
                     "explicit output directory override takes highest priority")
    }
}
