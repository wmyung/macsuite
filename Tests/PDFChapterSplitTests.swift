// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import PDFKit

enum PDFChapterSplitTests {
    static func run(_ suite: TestSuite) {
        // 1. Outline-to-chapter mapping with depth filtering, front-matter prepending, and deduplication
        let outline: [PDFOutlineEntry] = [
            PDFOutlineEntry(title: "Chapter 1: Intro", pageIndex: 3, depth: 1),
            PDFOutlineEntry(title: "1.1 Background", pageIndex: 3, depth: 2), // same page as depth 1 -> shallower wins
            PDFOutlineEntry(title: "1.2 Motivation", pageIndex: 6, depth: 2),
            PDFOutlineEntry(title: "Chapter 2: Methods", pageIndex: 10, depth: 1),
            PDFOutlineEntry(title: "Chapter 3: Results", pageIndex: 18, depth: 1),
            PDFOutlineEntry(title: "Invalid Future", pageIndex: 99, depth: 1),
            PDFOutlineEntry(title: "   ", pageIndex: 15, depth: 1),
        ]

        let depth1 = PDFChapterSplitSupport.buildChaptersFromOutline(
            entries: outline,
            maxDepth: 1,
            totalPages: 25,
            includeFrontMatter: true,
            frontMatterTitle: "표지 및 앞부분"
        )
        suite.expect(depth1.count == 4, "depth 1 with front matter produces 4 contiguous chapters")
        suite.expect(depth1[0].title == "표지 및 앞부분" && depth1[0].startPage == 0 && depth1[0].endPage == 2,
                     "front matter spans pages 0...2 before Chapter 1")
        suite.expect(depth1[1].title == "Chapter 1: Intro" && depth1[1].startPage == 3 && depth1[1].endPage == 9,
                     "Chapter 1 spans pages 3...9")
        suite.expect(depth1[2].title == "Chapter 2: Methods" && depth1[2].startPage == 10 && depth1[2].endPage == 17,
                     "Chapter 2 spans pages 10...17")
        suite.expect(depth1[3].title == "Chapter 3: Results" && depth1[3].startPage == 18 && depth1[3].endPage == 24,
                     "Chapter 3 spans pages 18...24")

        let depth1NoFront = PDFChapterSplitSupport.buildChaptersFromOutline(
            entries: outline,
            maxDepth: 1,
            totalPages: 25,
            includeFrontMatter: false
        )
        suite.expect(depth1NoFront.count == 3 && depth1NoFront[0].startPage == 3,
                     "disabling front matter starts directly at first outline entry")

        let depth2 = PDFChapterSplitSupport.buildChaptersFromOutline(
            entries: outline,
            maxDepth: 2,
            totalPages: 25,
            includeFrontMatter: false
        )
        suite.expect(depth2.count == 4
                     && depth2[0].title == "Chapter 1: Intro"
                     && depth2[0].startPage == 3 && depth2[0].endPage == 5
                     && depth2[1].title == "1.2 Motivation"
                     && depth2[1].startPage == 6 && depth2[1].endPage == 9,
                     "depth 2 prefers shallower title on colliding page 3 and includes subsection at page 6")

        // 2. Interactive visual split toggling & chapter merging
        var manual = [PDFChapterSegment(title: "Whole Book", startPage: 0, endPage: 19, isSelected: true)]
        manual = PDFChapterSplitSupport.togglingSplit(atPage: 7, in: manual, totalPages: 20, defaultPrefix: "챕터")
        suite.expect(manual.count == 2
                     && manual[0].title == "Whole Book" && manual[0].startPage == 0 && manual[0].endPage == 6
                     && manual[1].startPage == 7 && manual[1].endPage == 19,
                     "toggling split at page 7 splits single chapter cleanly while keeping original title")

        manual = PDFChapterSplitSupport.togglingSplit(atPage: 14, in: manual, totalPages: 20, defaultPrefix: "챕터")
        suite.expect(manual.count == 3
                     && manual[1].endPage == 13
                     && manual[2].startPage == 14 && manual[2].endPage == 19,
                     "toggling a second split at page 14 produces 3 contiguous chapters")

        // Toggling existing split at page 7 merges chapter 2 back into chapter 1
        manual = PDFChapterSplitSupport.togglingSplit(atPage: 7, in: manual, totalPages: 20, defaultPrefix: "챕터")
        suite.expect(manual.count == 2
                     && manual[0].startPage == 0 && manual[0].endPage == 13
                     && manual[1].startPage == 14 && manual[1].endPage == 19,
                     "toggling an existing split removes it by merging back into preceding chapter")

        // Page 0 and out-of-range toggles are no-ops
        let unchangedZero = PDFChapterSplitSupport.togglingSplit(atPage: 0, in: manual, totalPages: 20)
        let unchangedOOB = PDFChapterSplitSupport.togglingSplit(atPage: 20, in: manual, totalPages: 20)
        suite.expect(unchangedZero == manual && unchangedOOB == manual,
                     "toggling page 0 or out-of-range page is a safe no-op")

        // Merge with previous helper
        let firstUnchanged = PDFChapterSplitSupport.mergingChapterWithPrevious(chapterID: manual[0].id, in: manual)
        suite.expect(firstUnchanged.count == 2, "merging the first chapter with previous is a no-op")
        let mergedAll = PDFChapterSplitSupport.mergingChapterWithPrevious(chapterID: manual[1].id, in: manual)
        suite.expect(mergedAll.count == 1 && mergedAll[0].startPage == 0 && mergedAll[0].endPage == 19,
                     "merging chapter 2 into chapter 1 restores full range 0...19")

        // 3. Even split & split-starts builder
        let even = PDFChapterSplitSupport.buildEvenSplitChapters(totalPages: 11, pagesPerChapter: 4, defaultPrefix: "파트")
        suite.expect(even.count == 3
                     && even[0].startPage == 0 && even[0].endPage == 3
                     && even[1].startPage == 4 && even[1].endPage == 7
                     && even[2].startPage == 8 && even[2].endPage == 10,
                     "even split of 11 pages every 4 produces 3 chunks covering all pages")

        let fromStarts = PDFChapterSplitSupport.buildChaptersFromSplitStarts(
            [(5, "Ch 2"), (2, "Ch 1"), (5, "Duplicate Ignored"), (99, "OOB")],
            totalPages: 10,
            defaultPrefix: "Section"
        )
        suite.expect(fromStarts.count == 3
                     && fromStarts[0].startPage == 0 && fromStarts[0].endPage == 1
                     && fromStarts[1].title == "Ch 1" && fromStarts[1].startPage == 2 && fromStarts[1].endPage == 4
                     && fromStarts[2].title == "Ch 2" && fromStarts[2].startPage == 5 && fromStarts[2].endPage == 9,
                     "buildChaptersFromSplitStarts guarantees page 0 start, sorts, deduplicates, and filters OOB")

        // 4. Text heading heuristic detection (Korean & English + TOC rejection)
        suite.expect(PDFChapterSplitSupport.detectChapterHeading(inPageText: "Chapter 1: Foundations of Neuroscience\nSome body text...")
                     == "Chapter 1: Foundations of Neuroscience",
                     "detects English Chapter N heading")
        suite.expect(PDFChapterSplitSupport.detectChapterHeading(inPageText: "CHAPTER III\nClinical Trials\nBody text starts here.")
                     == "CHAPTER III Clinical Trials",
                     "combines bare CHAPTER III line with following subtitle line")
        suite.expect(PDFChapterSplitSupport.detectChapterHeading(inPageText: "제 2 장\n연구 방법론\n본문이 시작됩니다.")
                     == "제 2 장 연구 방법론",
                     "detects Korean 제 N 장 heading and merges subtitle line")
        suite.expect(PDFChapterSplitSupport.detectChapterHeading(inPageText: "부록 A. 설문 문항\n질문 1")
                     == "부록 A. 설문 문항",
                     "detects Korean Appendix (부록) heading")
        suite.expect(PDFChapterSplitSupport.detectChapterHeading(inPageText: "Table of Contents\nChapter 1: Intro ....... 12\nChapter 2: Methods ...... 34") == nil,
                     "rejects Table of Contents dot-leader lines")
        suite.expect(PDFChapterSplitSupport.detectChapterHeading(inPageText: "Chapter 1 Introduction   24") == nil,
                     "rejects Table of Contents spaced page-number lines")

        // 5. Safe chapter filename sanitization & collision-free zero-padded numbering
        let sanitized = PDFChapterSplitSupport.sanitizeChapterFilenameComponent(".. /제1장: 서론/개요?*\"<>|\0  ", fallback: "Chapter")
        suite.expect(sanitized == "제1장- 서론-개요",
                     "sanitizeChapterFilenameComponent strips traversal, path separators, illegal chars, and leading dots")

        let emojiTitle = String(repeating: "📚", count: 80)
        let emojiSafe = PDFChapterSplitSupport.sanitizeChapterFilenameComponent(emojiTitle, fallback: "Chapter")
        suite.expect(emojiSafe.utf8.count <= PDFChapterSplitSupport.maxFilenameUTF8Bytes
                     && emojiSafe.decomposedStringWithCanonicalMapping.utf8.count <= PDFChapterSplitSupport.maxFilenameUTF8Bytes,
                     "sanitizeChapterFilenameComponent caps UTF-8 byte length safely below macOS NAME_MAX even for 4-byte emoji")

        let collidingChapters = [
            PDFChapterSegment(title: "서론 / 개요", startPage: 0, endPage: 2),
            PDFChapterSegment(title: "서론: 개요", startPage: 3, endPage: 5),
            PDFChapterSegment(title: "   ", startPage: 6, endPage: 8),
        ]
        let numberedNames = PDFChapterSplitSupport.uniqueChapterFilenames(for: collidingChapters, includeNumberPrefix: true)
        suite.expect(numberedNames == ["01_서론 - 개요.pdf", "02_서론- 개요.pdf", "03_Chapter 3.pdf"],
                     "uniqueChapterFilenames generates zero-padded sanitized filenames")

        let unnumberedCollisions = [
            PDFChapterSegment(title: "Appendix", startPage: 0, endPage: 1),
            PDFChapterSegment(title: "appendix", startPage: 2, endPage: 3),
        ]
        let dedupNames = PDFChapterSplitSupport.uniqueChapterFilenames(for: unnumberedCollisions, includeNumberPrefix: false)
        suite.expect(dedupNames == ["Appendix.pdf", "appendix (2).pdf"],
                     "uniqueChapterFilenames deduplicates case-insensitive filename collisions")

        let manyChapters = (0..<105).map { PDFChapterSegment(title: "Sec", startPage: $0, endPage: $0) }
        let threeDigitNames = PDFChapterSplitSupport.uniqueChapterFilenames(for: manyChapters, includeNumberPrefix: true)
        suite.expect(threeDigitNames.first == "001_Sec.pdf" && threeDigitNames.last == "105_Sec.pdf",
                     "uniqueChapterFilenames scales to 3-digit zero padding for 100+ chapters")

        // 6. Output folder uniqueness & export validation
        let existingFolders = Set(["/tmp/book_chapters", "/tmp/book_chapters (2)"])
        let uniqueDir = PDFChapterSplitSupport.uniqueOutputDirectoryURL(
            in: URL(fileURLWithPath: "/tmp", isDirectory: true),
            folderName: "book_chapters",
            fileExists: { existingFolders.contains($0) }
        )
        suite.expect(uniqueDir.path == "/tmp/book_chapters (3)",
                     "uniqueOutputDirectoryURL avoids overwriting existing chapter folders")

        let validSelection = [
            PDFChapterSegment(title: "A", startPage: 0, endPage: 2, isSelected: false),
            PDFChapterSegment(title: "B", startPage: 3, endPage: 5, isSelected: true),
        ]
        let plan = PDFChapterSplitSupport.buildExportPlan(for: validSelection, totalPages: 6, includeNumberPrefix: true)
        suite.expect(plan?.count == 1 && plan?.first?.filename == "02_B.pdf",
                     "buildExportPlan keeps only selected chapters while preserving original visible chapter numbering matching preview")
        let noneSelected = [PDFChapterSegment(title: "A", startPage: 0, endPage: 2, isSelected: false)]
        suite.expect(PDFChapterSplitSupport.validateSegmentsForExport(noneSelected, totalPages: 6) == nil,
                     "validateSegmentsForExport rejects when zero chapters are selected")
        let outOfBounds = [PDFChapterSegment(title: "Bad", startPage: 0, endPage: 6, isSelected: true)]
        suite.expect(PDFChapterSplitSupport.validateSegmentsForExport(outOfBounds, totalPages: 6) == nil,
                     "validateSegmentsForExport rejects segments exceeding totalPages")

        // 7. Localization coverage for tabChapterSplitPDF
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.pdfFileTools(lang)
            suite.expect(!s.tabChapterSplitPDF.isEmpty,
                         "tabChapterSplitPDF is localized for \(lang.rawValue)")
        }

        // 8. Real PDFKit roundtrip: build a 4-page PDF with embedded PDFOutline & verify page extraction
        let doc = PDFDocument()
        for _ in 0..<4 {
            doc.insert(PDFPage(), at: doc.pageCount)
        }
        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Chapter 1"
        if let p0 = doc.page(at: 0) {
            ch1.destination = PDFDestination(page: p0, at: .zero)
        }
        let ch2 = PDFOutline()
        ch2.label = "Chapter 2"
        if let p2 = doc.page(at: 2) {
            ch2.destination = PDFDestination(page: p2, at: .zero)
        }
        root.insertChild(ch1, at: 0)
        root.insertChild(ch2, at: 1)
        doc.outlineRoot = root

        var extracted: [PDFOutlineEntry] = []
        if let outlineRoot = doc.outlineRoot {
            for i in 0..<outlineRoot.numberOfChildren {
                if let child = outlineRoot.child(at: i),
                   let label = child.label,
                   let page = child.destination?.page {
                    let idx = doc.index(for: page)
                    extracted.append(PDFOutlineEntry(title: label, pageIndex: idx, depth: 1))
                }
            }
        }
        let builtFromPDFKit = PDFChapterSplitSupport.buildChaptersFromOutline(entries: extracted, maxDepth: 1, totalPages: doc.pageCount)
        suite.expect(builtFromPDFKit.count == 2
                     && builtFromPDFKit[0].title == "Chapter 1" && builtFromPDFKit[0].startPage == 0 && builtFromPDFKit[0].endPage == 1
                     && builtFromPDFKit[1].title == "Chapter 2" && builtFromPDFKit[1].startPage == 2 && builtFromPDFKit[1].endPage == 3,
                     "real PDFKit PDFOutline roundtrip produces accurate chapter page ranges")
    }
}
