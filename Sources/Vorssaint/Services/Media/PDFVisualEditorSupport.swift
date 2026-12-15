// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import PDFKit

/// Pure, unit-testable model for the Visual Page-by-Page PDF Editor.
/// Tracks page ordering, per-page rotation deltas, multi-selection, multi-PDF insertion,
/// and bounded Undo/Redo history without mutating source PDF files.
struct PDFVisualPageItem: Identifiable, Equatable, Hashable {
    let id: UUID
    let sourceURL: URL
    let sourcePageIndex: Int
    let sourceFileName: String
    /// Additional clockwise rotation in degrees (0, 90, 180, 270).
    var rotationDelta: Int

    init(id: UUID = UUID(),
         sourceURL: URL,
         sourcePageIndex: Int,
         sourceFileName: String? = nil,
         rotationDelta: Int = 0) {
        self.id = id
        self.sourceURL = sourceURL
        self.sourcePageIndex = max(0, sourcePageIndex)
        self.sourceFileName = sourceFileName ?? sourceURL.lastPathComponent
        let norm = ((rotationDelta % 360) + 360) % 360
        self.rotationDelta = (norm / 90) * 90
    }

    mutating func rotate(by degrees: Int) {
        let norm = (((rotationDelta + degrees) % 360) + 360) % 360
        rotationDelta = (norm / 90) * 90
    }
}

struct PDFPageDeck: Equatable {
    static let maxHistoryDepth = 40

    private(set) var pages: [PDFVisualPageItem] = []
    private(set) var selectedIDs: Set<UUID> = []
    private(set) var primarySourceURL: URL?
    /// Original user-supplied file URL for the primary document (e.g. `~/Documents/report.hwp`
    /// even when `primarySourceURL` points to a temporary converted PDF), so exports save alongside
    /// the original file with the original filename stem.
    private(set) var primaryOriginURL: URL?
    private(set) var hasEdits = false

    private var undoStack: [[PDFVisualPageItem]] = []
    private var redoStack: [[PDFVisualPageItem]] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEmpty: Bool { pages.isEmpty }
    var count: Int { pages.count }

    var sourceFileCount: Int {
        Set(pages.map(\.sourceURL)).count
    }

    var selectedPagesInOrder: [PDFVisualPageItem] {
        pages.filter { selectedIDs.contains($0.id) }
    }

    /// Replaces the entire deck with all pages from `url`.
    mutating func load(url: URL, pageCount: Int, displayName: String? = nil, originURL: URL? = nil) {
        guard pageCount > 0 else { return }
        primarySourceURL = url
        primaryOriginURL = originURL ?? url
        let label = displayName ?? originURL?.lastPathComponent ?? url.lastPathComponent
        pages = (0..<pageCount).map {
            PDFVisualPageItem(sourceURL: url, sourcePageIndex: $0, sourceFileName: label)
        }
        selectedIDs.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        hasEdits = false
    }

    /// Appends pages from another PDF onto the deck (or loads it if empty).
    mutating func append(url: URL, pageCount: Int, at index: Int? = nil, displayName: String? = nil, originURL: URL? = nil) {
        guard pageCount > 0 else { return }
        if pages.isEmpty {
            load(url: url, pageCount: pageCount, displayName: displayName, originURL: originURL)
            return
        }
        pushUndo()
        let label = displayName ?? originURL?.lastPathComponent ?? url.lastPathComponent
        let newPages = (0..<pageCount).map {
            PDFVisualPageItem(sourceURL: url, sourcePageIndex: $0, sourceFileName: label)
        }
        if let index, index >= 0, index <= pages.count {
            pages.insert(contentsOf: newPages, at: index)
        } else {
            pages.append(contentsOf: newPages)
        }
        hasEdits = true
    }

    mutating func clear() {
        pages.removeAll()
        selectedIDs.removeAll()
        primarySourceURL = nil
        primaryOriginURL = nil
        undoStack.removeAll()
        redoStack.removeAll()
        hasEdits = false
    }

    mutating func move(fromID: UUID, toID: UUID) {
        guard fromID != toID,
              let fromIndex = pages.firstIndex(where: { $0.id == fromID }),
              let toIndex = pages.firstIndex(where: { $0.id == toID }) else { return }
        pushUndo()
        let item = pages.remove(at: fromIndex)
        pages.insert(item, at: toIndex)
        hasEdits = true
    }

    mutating func moveLeft(id: UUID) {
        guard let idx = pages.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        pushUndo()
        pages.swapAt(idx, idx - 1)
        hasEdits = true
    }

    mutating func moveRight(id: UUID) {
        guard let idx = pages.firstIndex(where: { $0.id == id }), idx + 1 < pages.count else { return }
        pushUndo()
        pages.swapAt(idx, idx + 1)
        hasEdits = true
    }

    mutating func rotate(ids: Set<UUID>, by degrees: Int) {
        guard !ids.isEmpty else { return }
        let matched = pages.indices.filter { ids.contains(pages[$0].id) }
        guard !matched.isEmpty else { return }
        pushUndo()
        for idx in matched {
            pages[idx].rotate(by: degrees)
        }
        hasEdits = true
    }

    mutating func duplicate(id: UUID) {
        guard let idx = pages.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        let src = pages[idx]
        let copy = PDFVisualPageItem(
            sourceURL: src.sourceURL,
            sourcePageIndex: src.sourcePageIndex,
            sourceFileName: src.sourceFileName,
            rotationDelta: src.rotationDelta
        )
        pages.insert(copy, at: idx + 1)
        hasEdits = true
    }

    /// Deletes the given page IDs, refusing to delete every single page so the deck stays exportable
    /// unless `allowEmpty` is explicitly true.
    @discardableResult
    mutating func delete(ids: Set<UUID>, allowEmpty: Bool = false) -> Bool {
        guard !ids.isEmpty else { return false }
        let remaining = pages.filter { !ids.contains($0.id) }
        guard remaining.count != pages.count else { return false }
        if !allowEmpty, remaining.isEmpty { return false }
        pushUndo()
        pages = remaining
        selectedIDs.subtract(ids)
        hasEdits = true
        return true
    }

    mutating func reverseOrder() {
        guard pages.count >= 2 else { return }
        pushUndo()
        pages.reverse()
        hasEdits = true
    }

    mutating func toggleSelection(id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else if pages.contains(where: { $0.id == id }) {
            selectedIDs.insert(id)
        }
    }

    mutating func selectAll() {
        selectedIDs = Set(pages.map(\.id))
    }

    mutating func clearSelection() {
        selectedIDs.removeAll()
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(pages)
        pages = previous
        selectedIDs.formIntersection(Set(pages.map(\.id)))
        hasEdits = !undoStack.isEmpty
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(pages)
        pages = next
        selectedIDs.formIntersection(Set(pages.map(\.id)))
        hasEdits = true
        return true
    }

    private mutating func pushUndo() {
        undoStack.append(pages)
        if undoStack.count > Self.maxHistoryDepth {
            undoStack.removeFirst(undoStack.count - Self.maxHistoryDepth)
        }
        redoStack.removeAll()
    }
}

enum PDFVisualEditorExportError: LocalizedError {
    case emptyDeck
    case unreadableSource(String)
    case invalidPage(String, Int)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyDeck: return "No pages to export."
        case let .unreadableSource(name): return "Could not read PDF: \(name)"
        case let .invalidPage(name, index): return "Invalid page \(index + 1) in \(name)"
        case let .writeFailed(path): return "Could not write PDF to \(path)"
        }
    }
}

enum PDFVisualEditorSupport {
    /// Writes an ordered, per-page-rotated `PDFVisualPageItem` deck into a fresh PDF file without mutating sources.
    static func exportVisualDeck(items: [PDFVisualPageItem],
                                 outputDirectory: URL,
                                 baseName: String) -> Result<URL, Error> {
        guard !items.isEmpty else {
            return .failure(PDFVisualEditorExportError.emptyDeck)
        }
        var loadedDocs: [URL: PDFDocument] = [:]
        let outDoc = PDFDocument()
        for (idx, item) in items.enumerated() {
            let doc: PDFDocument
            if let existing = loadedDocs[item.sourceURL] {
                doc = existing
            } else {
                guard let opened = PDFDocument(url: item.sourceURL) else {
                    return .failure(PDFVisualEditorExportError.unreadableSource(item.sourceFileName))
                }
                loadedDocs[item.sourceURL] = opened
                doc = opened
            }
            guard item.sourcePageIndex < doc.pageCount,
                  let rawPage = doc.page(at: item.sourcePageIndex),
                  let pageCopy = rawPage.copy() as? PDFPage else {
                return .failure(PDFVisualEditorExportError.invalidPage(item.sourceFileName, item.sourcePageIndex))
            }
            if item.rotationDelta != 0 {
                let norm = (((pageCopy.rotation + item.rotationDelta) % 360) + 360) % 360
                pageCopy.rotation = norm
            }
            outDoc.insert(pageCopy, at: idx)
        }
        let target = PDFFileToolsSupport.uniqueOutputURL(in: outputDirectory, stem: baseName, ext: "pdf")
        guard outDoc.write(to: target) else {
            return .failure(PDFVisualEditorExportError.writeFailed(target.path))
        }
        return .success(target)
    }
}
