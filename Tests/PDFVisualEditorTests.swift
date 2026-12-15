// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
import PDFKit

enum PDFVisualEditorTests {
    static func run(_ suite: TestSuite) {
        let docA = URL(fileURLWithPath: "/tmp/docA.pdf")
        let docB = URL(fileURLWithPath: "/tmp/docB.pdf")

        // 1. Deck loading, drag reorder, left/right move, rotate, duplicate, delete, multi-PDF append, Undo/Redo
        var deck = PDFPageDeck()
        deck.load(url: docA, pageCount: 4)
        suite.expect(deck.count == 4 && !deck.hasEdits && !deck.canUndo && !deck.canRedo,
                     "deck loads 4 pages cleanly without initial undo history")

        let id0 = deck.pages[0].id
        let id2 = deck.pages[2].id
        let id3 = deck.pages[3].id

        // Drag page 0 to page 2 slot -> [1, 2, 0, 3]
        deck.move(fromID: id0, toID: id2)
        suite.expect(deck.pages.map(\.sourcePageIndex) == [1, 2, 0, 3] && deck.canUndo && deck.hasEdits,
                     "move reorders pages accurately and pushes undo state")

        // Rotate page 0 by 90 twice -> 180, then -90 -> 90
        deck.rotate(ids: [id0], by: 90)
        deck.rotate(ids: [id0], by: 90)
        suite.expect(deck.pages.first(where: { $0.id == id0 })?.rotationDelta == 180,
                     "rotate accumulates modulo 360 cleanly")
        deck.rotate(ids: [id0], by: -90)
        suite.expect(deck.pages.first(where: { $0.id == id0 })?.rotationDelta == 90,
                     "counter-clockwise rotate wraps cleanly to 90 degrees")

        // Duplicate page 3
        deck.duplicate(id: id3)
        suite.expect(deck.count == 5 && deck.pages[4].sourcePageIndex == 3,
                     "duplicate inserts a copy immediately after target page")

        // Delete refuses deleting every page unless allowEmpty == true
        let allIDs = Set(deck.pages.map(\.id))
        suite.expect(!deck.delete(ids: allIDs),
                     "delete refuses removing all pages by default to keep deck exportable")
        suite.expect(deck.count == 5, "deck remains intact after rejected full delete")

        // Delete single page succeeds
        suite.expect(deck.delete(ids: [id2]) && deck.count == 4,
                     "delete removes selected page while keeping remaining pages")

        // Append second PDF
        deck.append(url: docB, pageCount: 2)
        suite.expect(deck.count == 6 && deck.sourceFileCount == 2,
                     "append inserts pages from second PDF into the same visual deck")

        // Reverse order & Undo / Redo round-trip
        let beforeReverse = deck.pages.map(\.id)
        deck.reverseOrder()
        suite.expect(deck.pages.map(\.id) == beforeReverse.reversed(),
                     "reverseOrder flips entire page deck")
        suite.expect(deck.undo() && deck.pages.map(\.id) == beforeReverse && deck.canRedo,
                     "undo restores pre-reverse order and populates redo stack")
        suite.expect(deck.redo() && deck.pages.map(\.id) == beforeReverse.reversed(),
                     "redo re-applies reversed order")

        // 2. Real PDFKit visual deck export round-trip (reorder + rotate + delete + merge 2 PDFs)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-pdf-visual-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        guard let pdf1 = makeSamplePDF(at: tmpDir.appendingPathComponent("first.pdf"), pageCount: 3),
              let pdf2 = makeSamplePDF(at: tmpDir.appendingPathComponent("second.pdf"), pageCount: 2) else {
            suite.expect(false, "failed to create sample PDF fixtures for visual editor export test")
            return
        }

        var exportDeck = PDFPageDeck()
        exportDeck.load(url: pdf1, pageCount: 3)
        exportDeck.append(url: pdf2, pageCount: 2)
        // Reorder: move last page (second.pdf p2) to index 0, rotate index 1 by 90°, delete original page 2 of first.pdf
        let lastID = exportDeck.pages.last!.id
        let firstID = exportDeck.pages.first!.id
        let dropID = exportDeck.pages[1].id
        exportDeck.move(fromID: lastID, toID: firstID)
        exportDeck.rotate(ids: [firstID], by: 90)
        _ = exportDeck.delete(ids: [dropID])

        let exportResult = PDFVisualEditorSupport.exportVisualDeck(
            items: exportDeck.pages,
            outputDirectory: tmpDir,
            baseName: "rearranged"
        )
        switch exportResult {
        case .success(let outURL):
            let outDoc = PDFDocument(url: outURL)
            suite.expect(outDoc?.pageCount == 4,
                         "exported visual PDF has exact expected 4 pages after reorder+merge+delete")
            suite.expect(outDoc?.page(at: 1)?.rotation == 90,
                         "exported visual PDF preserves per-page 90 degree rotation")
        case .failure(let err):
            suite.expect(false, "exportVisualDeck failed unexpectedly: \(err.localizedDescription)")
        }

        // 3. Converted non-PDF origin metadata preservation (e.g. dropped HWP/DOCX staged into temp PDF)
        let stagedTempPDF = URL(fileURLWithPath: "/tmp/staged-uuid.pdf")
        let originalHWP = URL(fileURLWithPath: "/Users/example/Work/proposal.hwp")
        let originalPNG = URL(fileURLWithPath: "/Users/example/Work/diagram.png")
        var originDeck = PDFPageDeck()
        originDeck.load(url: stagedTempPDF, pageCount: 2, displayName: "proposal.hwp", originURL: originalHWP)
        originDeck.append(url: docB, pageCount: 1, displayName: "diagram.png", originURL: originalPNG)
        suite.expect(originDeck.primaryOriginURL == originalHWP
                        && originDeck.pages.first?.sourceFileName == "proposal.hwp"
                        && originDeck.pages.last?.sourceFileName == "diagram.png",
                     "PDFPageDeck preserves original non-PDF originURL and displayName across load and append")
        originDeck.clear()
        suite.expect(originDeck.primaryOriginURL == nil && originDeck.isEmpty,
                     "PDFPageDeck.clear resets primaryOriginURL cleanly")
    }

    private static func makeSamplePDF(at url: URL, pageCount: Int) -> URL? {
        let doc = PDFDocument()
        for idx in 0..<pageCount {
            let img = NSImage(size: NSSize(width: 200, height: 260), flipped: false) { rect in
                NSColor.white.setFill()
                rect.fill()
                let label = NSString(string: "Page \(idx + 1)")
                label.draw(at: NSPoint(x: 20, y: 120), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 18, weight: .bold),
                    .foregroundColor: NSColor.black,
                ])
                return true
            }
            guard let page = PDFPage(image: img) else { return nil }
            doc.insert(page, at: idx)
        }
        guard doc.write(to: url) else { return nil }
        return url
    }
}
