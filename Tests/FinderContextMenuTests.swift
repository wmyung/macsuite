// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Darwin
import Foundation

enum FinderContextMenuTests {
    static func run(_ suite: TestSuite) {
        // 1. Tag bijection for all actions and quick-convert formats
        let directActions: [FinderContextActionKind] = [
            .copyAbsolutePath,
            .addToShelf, .shareFile, .openFileConverter,
            .pdfVisualEdit, .pdfMerge, .pdfSplitEdit, .pdfToImages, .imagesToPDF,
            .mediaCompressImage, .mediaCompressVideo, .mediaMakeGIF, .imageOCR,
            .uninstallApp,
            .archiveSmartExtract, .archiveExtractHere, .archivePreview,
            .archiveQuickZip, .archiveCompressWithOptions, .archiveCompressEachZip,
        ]
        var seenTags = Set<Int>()
        for action in directActions {
            let tag = FinderContextMenuTag.tag(for: action)
            suite.expect(tag != nil, "tag exists for \(action.rawValue)")
            if let tag {
                suite.expect(seenTags.insert(tag).inserted, "tag \(tag) is unique")
                let decoded = FinderContextMenuTag.decode(tag: tag)
                suite.expect(decoded?.action == action && decoded?.targetFormat == nil,
                             "tag \(tag) round-trips \(action.rawValue)")
            }
        }
        suite.expect(seenTags.insert(FinderContextMenuTag.copyContainerPath).inserted
                        && FinderContextMenuTag.decode(tag: FinderContextMenuTag.copyContainerPath)?.action == .copyAbsolutePath
                        && FinderContextMenuTag.decode(tag: FinderContextMenuTag.copyContainerPath)?.targetFormat == nil
                        && FinderContextActionKind.copyAbsolutePath.isImmediateBackgroundAction,
                     "copyContainerPath tag is unique, decodes to copyAbsolutePath, and copyAbsolutePath runs in background")
        for fmt in FinderContextMenuTag.quickConvertFormats {
            let tag = FinderContextMenuTag.tag(for: .quickConvert, targetFormat: fmt)
            suite.expect(tag != nil, "quick convert tag exists for \(fmt)")
            if let tag {
                suite.expect(seenTags.insert(tag).inserted, "quick convert tag \(tag) is unique")
                let decoded = FinderContextMenuTag.decode(tag: tag)
                suite.expect(decoded?.action == .quickConvert && decoded?.targetFormat == fmt,
                             "quick convert tag \(tag) round-trips \(fmt)")
            }
        }
        suite.expect(FinderContextMenuTag.decode(tag: -1) == nil
                        && FinderContextMenuTag.decode(tag: 9999) == nil,
                     "unknown menu tags fail cleanly")

        // 2. Planner behavior across file types, mixed selections, toggles, and language
        var fullKo = FinderContextMenuConfig()
        fullKo.languageCode = "ko"

        suite.expect(FinderContextMenuPlanner.entries(forPaths: [], config: fullKo).isEmpty,
                     "empty selection yields no menu entries")
        var disabled = fullKo
        disabled.enabled = false
        suite.expect(FinderContextMenuPlanner.entries(forPaths: ["/tmp/a.png"], config: disabled).isEmpty,
                     "master toggle off yields no menu entries")

        let pngEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/photo.png"], config: fullKo)
        let pngActions = pngEntries.map(\.action)
        let pngQuick = pngEntries.compactMap(\.targetFormat)
        suite.expect(pngActions.contains(.addToShelf)
                        && pngActions.contains(.shareFile)
                        && pngActions.contains(.openFileConverter)
                        && pngActions.contains(.mediaCompressImage)
                        && pngActions.contains(.imageOCR)
                        && !pngActions.contains(.uninstallApp)
                        && !pngQuick.contains("png")
                        && pngQuick == ["pdf", "jpeg", "heic"],
                     "single PNG offers Shelf, Share, Quick Convert (pdf/jpeg/heic, excluding png), Converter, Compress, OCR")
        suite.expect(pngEntries.allSatisfy { !$0.title.contains("\u{2014}") && !$0.title.contains("...") },
                     "Korean Finder menu titles never contain em-dash or three-dot ellipsis")

        let multiImgEntries = FinderContextMenuPlanner.entries(
            forPaths: ["/Users/demo/a.png", "/Users/demo/b.jpg"],
            config: fullKo
        )
        suite.expect(multiImgEntries.map(\.action).contains(.imagesToPDF)
                        && !multiImgEntries.map(\.action).contains(.imageOCR),
                     "multiple images offer Combine into PDF and hide single-image OCR")

        let hwpxEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/report.hwpx"], config: fullKo)
        suite.expect(hwpxEntries.compactMap(\.targetFormat) == ["pdf", "docx", "txt"]
                        && hwpxEntries.map(\.action).contains(.openFileConverter)
                        && !hwpxEntries.map(\.action).contains(.mediaCompressImage),
                     "HWPX offers PDF/DOCX/TXT quick convert and File Converter")

        let singlePDF = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/doc.pdf"], config: fullKo)
        suite.expect(singlePDF.map(\.action).contains(.pdfVisualEdit)
                        && singlePDF.map(\.action).contains(.pdfSplitEdit)
                        && singlePDF.map(\.action).contains(.pdfToImages)
                        && !singlePDF.map(\.action).contains(.pdfMerge),
                     "single PDF offers Visual Edit, Split/Edit, Export to Images, and omits Merge")

        let multiPDF = FinderContextMenuPlanner.entries(
            forPaths: ["/Users/demo/a.pdf", "/Users/demo/b.pdf"],
            config: fullKo
        )
        suite.expect(multiPDF.map(\.action).contains(.pdfMerge)
                        && multiPDF.map(\.action).contains(.pdfVisualEdit)
                        && !multiPDF.map(\.action).contains(.pdfSplitEdit),
                     "multiple PDFs offer Merge and Visual Edit")

        let videoEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/clip.mp4"], config: fullKo)
        suite.expect(videoEntries.map(\.action).contains(.mediaCompressVideo)
                        && videoEntries.map(\.action).contains(.mediaMakeGIF)
                        && videoEntries.compactMap(\.targetFormat) == ["mp3", "m4a"],
                     "single MP4 offers Compress Video, Create GIF, and MP3/M4A quick audio extraction")

        let appEntries = FinderContextMenuPlanner.entries(forPaths: ["/Applications/NotesApp.app"], config: fullKo)
        suite.expect(appEntries.map(\.action) == [.copyAbsolutePath, .archiveQuickZip, .archiveCompressWithOptions, .addToShelf, .shareFile, .uninstallApp],
                     "third-party .app bundle offers Copy Path, Archive compress, Shelf, Share, and Uninstall App")

        let sysAppEntries = FinderContextMenuPlanner.entries(forPaths: ["/System/Applications/Safari.app"], config: fullKo)
        let selfAppEntries = FinderContextMenuPlanner.entries(forPaths: ["/Applications/MacSuite.app"], config: fullKo)
        suite.expect(!sysAppEntries.map(\.action).contains(.uninstallApp)
                        && !selfAppEntries.map(\.action).contains(.uninstallApp),
                     "system apps and MacSuite itself are excluded from Uninstall App")

        // Mixed selection (.pdf + .txt): includes Copy Path, archive quick/options/individual + Shelf, Share, File Converter
        let mixedEntries = FinderContextMenuPlanner.entries(
            forPaths: ["/Users/demo/a.pdf", "/Users/demo/b.txt"],
            config: fullKo
        )
        suite.expect(mixedEntries.map(\.action) == [
            .copyAbsolutePath,
            .archiveQuickZip, .archiveCompressWithOptions, .archiveCompressEachZip,
            .addToShelf, .shareFile, .openFileConverter,
        ],
                     "mixed PDF + TXT selection keeps Copy Path, Archive actions, Shelf, Share, and File Converter without conflicting tool rows")

        // Single archive (.zip) and compound archive (.tar.gz): offer Smart Extract, Extract Here, Preview, and Compress
        let zipEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/project.zip"], config: fullKo)
        suite.expect(zipEntries.map(\.action).contains(.archiveSmartExtract)
                        && zipEntries.map(\.action).contains(.archiveExtractHere)
                        && zipEntries.map(\.action).contains(.archivePreview)
                        && zipEntries.map(\.action).contains(.archiveQuickZip)
                        && !zipEntries.map(\.action).contains(.archiveCompressEachZip),
                     "single archive offers Smart Extract, Extract Here, Preview, and re-compress options")

        let multiArchiveEntries = FinderContextMenuPlanner.entries(
            forPaths: ["/Users/demo/a.tar.gz", "/Users/demo/b.7z.001"],
            config: fullKo
        )
        suite.expect(multiArchiveEntries.map(\.action).contains(.archiveSmartExtract)
                        && multiArchiveEntries.map(\.action).contains(.archiveExtractHere)
                        && !multiArchiveEntries.map(\.action).contains(.archivePreview),
                     "multiple archives offer batch Smart Extract and Extract Here without single-file Preview")

        var noArchiveCfg = fullKo
        noArchiveCfg.showArchiveTools = false
        let noArchiveEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/project.zip"], config: noArchiveCfg)
        suite.expect(!noArchiveEntries.map(\.action).contains(.archiveSmartExtract)
                        && !noArchiveEntries.map(\.action).contains(.archiveQuickZip),
                     "showArchiveTools=false hides all archive actions")

        // Backwards-compatible decoding of legacy config.json without new keys
        let legacyJSON = Data("{\"enabled\":true,\"languageCode\":\"ko\",\"showShelf\":true}".utf8)
        let decodedLegacy = try? JSONDecoder().decode(FinderContextMenuConfig.self, from: legacyJSON)
        suite.expect(decodedLegacy?.showArchiveTools == true
                        && decodedLegacy?.showCopyPath == true
                        && decodedLegacy?.topLevelCopyPath == true
                        && decodedLegacy?.flattenSubmenu == false,
                     "legacy FinderContextMenuConfig JSON defaults showArchiveTools/showCopyPath/topLevelCopyPath to true and flattenSubmenu to false")

        // 2b. Copy Absolute Path formatting & top-level / submenu layout modes
        suite.expect(FinderContextMenuPlanner.formattedAbsolutePaths(for: ["/Users/demo/a.txt"]) == "/Users/demo/a.txt"
                        && FinderContextMenuPlanner.formattedAbsolutePaths(for: ["/Users/demo/a.txt", "/Users/demo/sub/../b.txt", "relative/skip"])
                            == "/Users/demo/a.txt\n/Users/demo/b.txt",
                     "formattedAbsolutePaths standardizes POSIX paths, joins multi-selection with newlines, and ignores non-absolute paths")

        let defaultLayout = FinderContextMenuPlanner.layout(forPaths: ["/Users/demo/photo.png"], config: fullKo)
        suite.expect(defaultLayout.topLevelEntries.map(\.action) == [.copyAbsolutePath]
                        && defaultLayout.topLevelEntries.first?.title == "절대 경로 복사"
                        && !defaultLayout.submenuEntries.map(\.action).contains(.copyAbsolutePath)
                        && defaultLayout.submenuEntries.map(\.action).contains(.addToShelf),
                     "default layout promotes Copy Absolute Path directly to top-level right-click menu without duplicating it inside MacSuite >")

        let multiCopyLayout = FinderContextMenuPlanner.layout(
            forPaths: ["/Users/demo/a.txt", "/Users/demo/b.txt"],
            config: fullKo
        )
        suite.expect(multiCopyLayout.topLevelEntries.first?.title == "절대 경로 복사 (2개)",
                     "multi-selection Copy Absolute Path title shows item count")

        var flattenedCfg = fullKo
        flattenedCfg.flattenSubmenu = true
        let flattenedLayout = FinderContextMenuPlanner.layout(forPaths: ["/Users/demo/photo.png"], config: flattenedCfg)
        suite.expect(flattenedLayout.submenuEntries.isEmpty
                        && flattenedLayout.topLevelEntries.map(\.action).contains(.copyAbsolutePath)
                        && flattenedLayout.topLevelEntries.map(\.action).contains(.addToShelf)
                        && flattenedLayout.topLevelEntries.map(\.action).contains(.archiveQuickZip),
                     "flattenSubmenu=true places all enabled MacSuite actions directly at top level with no submenu")

        var nestedCfg = fullKo
        nestedCfg.topLevelCopyPath = false
        nestedCfg.flattenSubmenu = false
        let nestedLayout = FinderContextMenuPlanner.layout(forPaths: ["/Users/demo/photo.png"], config: nestedCfg)
        suite.expect(nestedLayout.topLevelEntries.isEmpty
                        && nestedLayout.submenuEntries.first?.action == .copyAbsolutePath,
                     "topLevelCopyPath=false nests Copy Absolute Path inside MacSuite > submenu")

        var noCopyCfg = fullKo
        noCopyCfg.showCopyPath = false
        let noCopyLayout = FinderContextMenuPlanner.layout(forPaths: ["/Users/demo/photo.png"], config: noCopyCfg)
        suite.expect(noCopyLayout.topLevelEntries.isEmpty
                        && !noCopyLayout.submenuEntries.map(\.action).contains(.copyAbsolutePath)
                        && noCopyLayout.submenuEntries.map(\.action).contains(.addToShelf),
                     "showCopyPath=false hides Copy Absolute Path while keeping remaining submenu actions")

        let containerTop = FinderContextMenuPlanner.layout(
            forPaths: ["/Users/demo/Projects"],
            config: fullKo,
            isContainerBackground: true
        )
        suite.expect(containerTop.topLevelEntries.count == 1
                        && containerTop.topLevelEntries[0].tag == FinderContextMenuTag.copyContainerPath
                        && containerTop.topLevelEntries[0].title == "현재 폴더 절대 경로 복사"
                        && containerTop.submenuEntries.isEmpty,
                     "empty folder background right-click offers Copy Folder Path at top level using copyContainerPath tag")

        let containerNested = FinderContextMenuPlanner.layout(
            forPaths: ["/Users/demo/Projects"],
            config: nestedCfg,
            isContainerBackground: true
        )
        suite.expect(containerNested.topLevelEntries.isEmpty
                        && containerNested.submenuEntries.count == 1
                        && containerNested.submenuEntries[0].tag == FinderContextMenuTag.copyContainerPath,
                     "empty folder background right-click respects topLevelCopyPath=false by nesting inside MacSuite >")

        let containerHidden = FinderContextMenuPlanner.layout(
            forPaths: ["/Users/demo/Projects"],
            config: noCopyCfg,
            isContainerBackground: true
        )
        suite.expect(containerHidden.isEmpty,
                     "empty folder background right-click is empty when showCopyPath=false")

        // 2c. Real-filesystem validation for Copy Absolute Path (regular, directory, symlink, broken symlink, missing)
        let pathTmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-copy-path-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pathTmp) }
        try? FileManager.default.createDirectory(at: pathTmp, withIntermediateDirectories: true)
        let realFile = pathTmp.appendingPathComponent("note.txt")
        let subDir = pathTmp.appendingPathComponent("folder", isDirectory: true)
        let validLink = pathTmp.appendingPathComponent("link-to-note.txt")
        let brokenLink = pathTmp.appendingPathComponent("broken-link.txt")
        let missingFile = pathTmp.appendingPathComponent("does-not-exist.txt")
        try? Data("hello".utf8).write(to: realFile)
        try? FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: validLink, withDestinationURL: realFile)
        try? FileManager.default.createSymbolicLink(at: brokenLink, withDestinationURL: missingFile)

        let validBatch = FinderContextMenuPlanner.validateExistingAbsolutePaths(for: [
            realFile.path,
            subDir.path,
            validLink.path,
            brokenLink.path,
        ])
        suite.expect(validBatch.missingCount == 0
                        && validBatch.validPaths == [
                            realFile.standardizedFileURL.path,
                            subDir.standardizedFileURL.path,
                            validLink.standardizedFileURL.path,
                            brokenLink.standardizedFileURL.path,
                        ],
                     "validateExistingAbsolutePaths accepts regular files, directories, valid symlinks without dereferencing, and broken symlinks")

        let missingBatch = FinderContextMenuPlanner.validateExistingAbsolutePaths(for: [
            realFile.path,
            missingFile.path,
            "relative/not-allowed.txt",
        ])
        suite.expect(missingBatch.missingCount == 2
                        && missingBatch.validPaths == [realFile.standardizedFileURL.path],
                     "validateExistingAbsolutePaths flags missing files and non-absolute paths cleanly")

        // Per-item toggles and Feature Hub availability strictly filter rows
        var selective = fullKo
        selective.showShelf = false
        selective.showQuickConvert = false
        selective.showImageOCR = false
        selective.availableMediaTools = false
        let selectiveEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/photo.png"], config: selective)
        suite.expect(!selectiveEntries.map(\.action).contains(.addToShelf)
                        && !selectiveEntries.map(\.action).contains(.quickConvert)
                        && !selectiveEntries.map(\.action).contains(.imageOCR)
                        && !selectiveEntries.map(\.action).contains(.mediaCompressImage)
                        && selectiveEntries.map(\.action).contains(.shareFile)
                        && selectiveEntries.map(\.action).contains(.openFileConverter),
                     "per-item toggles and Feature Hub availability accurately hide disabled items")

        // English localization check
        var fullEn = fullKo
        fullEn.languageCode = "en"
        let enEntries = FinderContextMenuPlanner.entries(forPaths: ["/Users/demo/photo.png"], config: fullEn)
        suite.expect(enEntries.contains { $0.action == .addToShelf && $0.title == "Add to Shelf" }
                        && enEntries.allSatisfy { !$0.title.contains("\u{2014}") && !$0.title.contains("...") },
                     "English Finder menu strings localize cleanly without em-dash or ASCII dots")

        // 3. Doorbell URL parsing & scheme isolation
        let reqID = UUID().uuidString
        let relURL = FinderContextMenuIPC.doorbellURL(hostBundleID: "com.wmyung.macsuite", requestID: reqID)
        let devURL = FinderContextMenuIPC.doorbellURL(hostBundleID: "com.wmyung.macsuite.dev", requestID: reqID)
        suite.expect(relURL?.absoluteString == "macsuite://finder-request/\(reqID)"
                        && devURL?.absoluteString == "macsuite-dev://finder-request/\(reqID)",
                     "release and developer builds use isolated URL schemes")
        suite.expect(relURL.flatMap { FinderContextMenuIPC.parseDoorbellRequestID(from: $0, expectedHostBundleID: "com.wmyung.macsuite") } == reqID
                        && relURL.flatMap { FinderContextMenuIPC.parseDoorbellRequestID(from: $0, expectedHostBundleID: "com.wmyung.macsuite.dev") } == nil,
                     "doorbell parser enforces host bundle scheme match")
        let traversalURL = URL(string: "macsuite://finder-request/../../etc/passwd")!
        suite.expect(FinderContextMenuIPC.parseDoorbellRequestID(from: traversalURL, expectedHostBundleID: "com.wmyung.macsuite") == nil,
                     "doorbell parser rejects path traversal and non-UUID payloads")

        // 4. Atomic config, secret, signed request write/verify/consume, replay & symlink defense
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-finder-ipc-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let secret = FinderContextMenuIPC.loadOrCreateSecret(in: tmpRoot)
        suite.expect(secret?.count == 32, "IPC secret is generated as 32 random bytes")
        suite.expect(FinderContextMenuIPC.loadOrCreateSecret(in: tmpRoot) == secret,
                     "subsequent loadOrCreateSecret preserves the existing secret")
        if let secret {
            var cfg = FinderContextMenuConfig()
            cfg.languageCode = "ko"
            cfg.showPDFTools = false
            let wroteCfg = (try? FinderContextMenuIPC.writeConfig(cfg, in: tmpRoot)) != nil
            let readCfg = FinderContextMenuIPC.readConfig(in: tmpRoot)
            suite.expect(wroteCfg && readCfg == cfg, "atomic config write/read round-trips cleanly")

            let now: TimeInterval = 1_800_000_000
            var consumedIDs: [String: TimeInterval] = [:]

            // Length-prefixed canonical signing prevents delimiter-collision ambiguity
            let idAmb = UUID().uuidString
            let sigSingle = FinderContextMenuIPC.signRequest(
                id: idAmb, action: .addToShelf, targetFormat: nil,
                paths: ["/tmp/a\u{1F}/tmp/b"], timestamp: now, secret: secret
            )
            let sigSplit = FinderContextMenuIPC.signRequest(
                id: idAmb, action: .addToShelf, targetFormat: nil,
                paths: ["/tmp/a", "/tmp/b"], timestamp: now, secret: secret
            )
            suite.expect(sigSingle != nil && sigSplit != nil && sigSingle?.hmacHex != sigSplit?.hmacHex,
                         "length-prefixed HMAC distinguishes U+001F inside a single path from two separate paths")

            // Oversized selection (> maxPathsPerRequest) is refused cleanly rather than truncated
            let oversizedPaths = (0...FinderContextMenuIPC.maxPathsPerRequest).map { "/tmp/item\($0).png" }
            suite.expect(FinderContextMenuPlanner.entries(forPaths: oversizedPaths, config: fullKo).isEmpty
                            && FinderContextMenuIPC.signRequest(
                                id: UUID().uuidString, action: .addToShelf, targetFormat: nil,
                                paths: oversizedPaths, timestamp: now, secret: secret
                            ) == nil,
                         "selections above maxPathsPerRequest are refused without silent truncation")

            let id1 = UUID().uuidString
            let signed = FinderContextMenuIPC.signRequest(
                id: id1,
                action: .quickConvert,
                targetFormat: "pdf",
                paths: ["/Users/demo/a.hwpx"],
                timestamp: now,
                secret: secret
            )
            suite.expect(signed != nil && (try? FinderContextMenuIPC.writeSignedRequest(signed!, in: tmpRoot)) != nil,
                         "signed request writes atomically into requests/")
            if let signed {
                let consumed = FinderContextMenuIPC.consumeVerifiedRequest(
                    id: id1, in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now + 5
                )
                suite.expect(consumed == signed, "valid signed request verifies and consumes")
                let replayedMissing = FinderContextMenuIPC.consumeVerifiedRequest(
                    id: id1, in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now + 6
                )
                // Even if the exact same signed file is restored on disk within freshness window,
                // both in-memory consumedIDs and persisted consumed-ids.json (across restart) block replay!
                _ = try? FinderContextMenuIPC.writeSignedRequest(signed, in: tmpRoot)
                let replayedRestored = FinderContextMenuIPC.consumeVerifiedRequest(
                    id: id1, in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now + 7
                )
                var freshAfterRestart: [String: TimeInterval] = [:]
                _ = try? FinderContextMenuIPC.writeSignedRequest(signed, in: tmpRoot)
                let replayedAfterRestart = FinderContextMenuIPC.consumeVerifiedRequest(
                    id: id1, in: tmpRoot, secret: secret, consumedIDs: &freshAfterRestart, now: now + 8
                )
                suite.expect(replayedMissing == nil && replayedRestored == nil && replayedAfterRestart == nil,
                             "consumed request cannot be replayed even if restored on disk or after an app restart")
            }

            // Tampered HMAC
            let idBad = UUID().uuidString
            let tampered = FinderContextMenuRequest(
                id: idBad, action: .addToShelf, targetFormat: nil,
                paths: ["/Users/demo/a.txt"], timestamp: now,
                hmacHex: String(repeating: "a", count: 64)
            )
            _ = try? FinderContextMenuIPC.writeSignedRequest(tampered, in: tmpRoot)
            suite.expect(FinderContextMenuIPC.consumeVerifiedRequest(
                id: idBad, in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now + 1
            ) == nil,
                         "tampered HMAC request is rejected")

            // Expired timestamp
            let idOld = UUID().uuidString
            if let expired = FinderContextMenuIPC.signRequest(
                id: idOld, action: .addToShelf, targetFormat: nil,
                paths: ["/Users/demo/a.txt"], timestamp: now - 300, secret: secret
            ) {
                _ = try? FinderContextMenuIPC.writeSignedRequest(expired, in: tmpRoot)
            }
            suite.expect(FinderContextMenuIPC.consumeVerifiedRequest(
                id: idOld, in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now
            ) == nil,
                         "expired request outside freshness window is rejected")

            // Symlink inside requests/ rejected
            let idSym = UUID().uuidString
            let decoy = tmpRoot.appendingPathComponent("decoy.json")
            try? Data("{}".utf8).write(to: decoy)
            let symDest = FinderContextMenuIPC.requestsDirectory(in: tmpRoot).appendingPathComponent("\(idSym).json")
            try? FileManager.default.createSymbolicLink(at: symDest, withDestinationURL: decoy)
            suite.expect(FinderContextMenuIPC.consumeVerifiedRequest(
                id: idSym, in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now
            ) == nil,
                         "symlink in requests/ is rejected via fstatat/openat(O_NOFOLLOW)")

            // Drain collects fresh signed requests and sweeps junk
            let idDrain = UUID().uuidString
            let drainReq = FinderContextMenuIPC.signRequest(
                id: idDrain, action: .shareFile, targetFormat: nil,
                paths: ["/Users/demo/file.zip"], timestamp: now - 40, secret: secret
            )
            if let drainReq { _ = try? FinderContextMenuIPC.writeSignedRequest(drainReq, in: tmpRoot) }
            let junk = FinderContextMenuIPC.requestsDirectory(in: tmpRoot).appendingPathComponent("junk.txt")
            try? Data("junk".utf8).write(to: junk)
            let drained = FinderContextMenuIPC.drainVerifiedRequests(
                in: tmpRoot, secret: secret, consumedIDs: &consumedIDs, now: now
            )
            let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: FinderContextMenuIPC.requestsDirectory(in: tmpRoot).path)) ?? ["err"]
            suite.expect(drainReq != nil && drained == [drainReq!] && leftovers.isEmpty,
                         "drainVerifiedRequests recovers valid cold-launch requests and sweeps invalid files")

            // Symlinked requests/ directory must never be traversed or unlinked through
            let symRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsuite-finder-symdir-\(UUID().uuidString)", isDirectory: true)
            let victimDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsuite-finder-victim-\(UUID().uuidString)", isDirectory: true)
            defer {
                try? FileManager.default.removeItem(at: symRoot)
                try? FileManager.default.removeItem(at: victimDir)
            }
            try? FileManager.default.createDirectory(at: symRoot, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: victimDir, withIntermediateDirectories: true)
            let victimFile = victimDir.appendingPathComponent("keep.txt")
            try? Data("precious".utf8).write(to: victimFile)
            try? FileManager.default.createSymbolicLink(
                at: FinderContextMenuIPC.requestsDirectory(in: symRoot),
                withDestinationURL: victimDir
            )
            _ = FinderContextMenuIPC.drainVerifiedRequests(
                in: symRoot, secret: secret, consumedIDs: &consumedIDs, now: now
            )
            suite.expect(FileManager.default.fileExists(atPath: victimFile.path),
                         "drainVerifiedRequests refuses to unlink files through a symlinked requests/ directory")
        }

        // 5. pluginkit output parser
        let activeOut = "+    com.wmyung.macsuite.finder-sync(1.5.4)\tUUID\t/Applications/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex\n"
        let disabledOut = "-    com.wmyung.macsuite.finder-sync(1.5.4)\tUUID\t/Applications/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex\n"
        let neutralOut = "     com.wmyung.macsuite.finder-sync(1.5.4)\tUUID\t/Applications/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex\n"
        suite.expect(
            FinderContextMenuExtensionStatus.parsePluginKitOutput(activeOut, extensionBundleID: "com.wmyung.macsuite.finder-sync") == .active
                && FinderContextMenuExtensionStatus.parsePluginKitOutput(disabledOut, extensionBundleID: "com.wmyung.macsuite.finder-sync") == .disabledBySystem
                && FinderContextMenuExtensionStatus.parsePluginKitOutput(neutralOut, extensionBundleID: "com.wmyung.macsuite.finder-sync") == .notRegistered
                && FinderContextMenuExtensionStatus.parsePluginKitOutput(" (no matches)\n", extensionBundleID: "com.wmyung.macsuite.finder-sync") == .notRegistered,
            "pluginkit status parser accurately distinguishes active, disabledBySystem, and notRegistered"
        )

        // 5b. pluginkit duplicate path parser & running extension deduplication analyzer
        let multiPluginOut = """
        +    com.wmyung.macsuite.finder-sync(1.10.0)\tUUID1\t2026-12-08\t/Applications/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex
        +    com.wmyung.macsuite.finder-sync(1.9.0)\tUUID2\t2026-12-07\t/Volumes/MacSuite/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex
        +    com.wmyung.macsuite.dev.finder-sync(1.10.0)\tUUID3\t2026-12-08\t/Applications/MacSuite (Developer).app/Contents/PlugIns/MacSuiteFinderSync.appex
        """
        let parsedPaths = FinderContextMenuExtensionStatus.parsePluginKitRegisteredPaths(
            multiPluginOut,
            extensionBundleID: "com.wmyung.macsuite.finder-sync"
        )
        suite.expect(parsedPaths == [
            "/Applications/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex",
            "/Volumes/MacSuite/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex",
        ], "parsePluginKitRegisteredPaths extracts exact bundle ID paths while ignoring .dev.finder-sync")

        let canonicalExec = "/Applications/MacSuite.app/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync"
        let healthyPS = """
         96071 \(canonicalExec) -AppleLanguages ("ko", "ko-KR")
         96072 \(canonicalExec) -AppleLanguages ("ko-KR")
         96099 /Applications/MacSuite (Developer).app/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync -AppleLanguages ("ko-KR")
        """
        let healthySnap = FinderContextMenuExtensionStatus.analyzeRunningExtensionProcesses(
            psOutput: healthyPS,
            canonicalExecutablePath: canonicalExec
        )
        suite.expect(healthySnap.matchingPIDs == [96071, 96072] && !healthySnap.hasDuplicates,
                     "healthy Finder + Open/Save pair is not flagged as duplicate and ignores Developer build")

        let dup3PairsPS = """
         85817 \(canonicalExec) -AppleLanguages ("ko", "ko-KR")
         85821 \(canonicalExec) -AppleLanguages ("ko-KR")
         85822 \(canonicalExec) -AppleLanguages ("ko", "ko-KR")
         85823 \(canonicalExec) -AppleLanguages ("ko-KR")
         85839 \(canonicalExec) -AppleLanguages ("ko", "ko-KR")
         85841 \(canonicalExec) -AppleLanguages ("ko-KR")
        """
        let dupSnap = FinderContextMenuExtensionStatus.analyzeRunningExtensionProcesses(
            psOutput: dup3PairsPS,
            canonicalExecutablePath: canonicalExec
        )
        suite.expect(dupSnap.matchingPIDs.count == 6 && dupSnap.hasDuplicates,
                     "3 duplicate FinderSync pairs are detected and all 6 PIDs collected for clean teardown")

        let staleSiblingPS = """
         70001 \(canonicalExec) -AppleLanguages ("ko-KR")
         70002 /Applications/MacSuite.app.update-old.1234/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync -AppleLanguages ("ko-KR")
         70003 /Applications/MacSuite (Developer).app/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync -AppleLanguages ("ko-KR")
        """
        let staleSnap = FinderContextMenuExtensionStatus.analyzeRunningExtensionProcesses(
            psOutput: staleSiblingPS,
            canonicalExecutablePath: canonicalExec
        )
        suite.expect(staleSnap.matchingPIDs == [70001, 70002] && staleSnap.hasDuplicates,
                     "orphaned update-old sibling extension process is flagged without touching Developer build")

        // 6. Settings backup exports all 13 Finder context menu preferences
        let exported = SettingsBackupSupport.exportKeys()
        let finderKeys = [
            DefaultsKey.finderContextMenuEnabled,
            DefaultsKey.finderContextMenuShowCopyPath,
            DefaultsKey.finderContextMenuTopLevelCopyPath,
            DefaultsKey.finderContextMenuFlattenSubmenu,
            DefaultsKey.finderContextMenuShowArchiveTools,
            DefaultsKey.finderContextMenuShowShelf,
            DefaultsKey.finderContextMenuShowFileShare,
            DefaultsKey.finderContextMenuShowQuickConvert,
            DefaultsKey.finderContextMenuShowFileConverter,
            DefaultsKey.finderContextMenuShowPDFTools,
            DefaultsKey.finderContextMenuShowMediaTools,
            DefaultsKey.finderContextMenuShowImageOCR,
            DefaultsKey.finderContextMenuShowAppUninstaller,
        ]
        suite.expect(finderKeys.allSatisfy { exported.contains($0) },
                     "all 13 Finder context menu preferences travel in settings backups")

        // 7. Localized UI strings obey the no-em-dash / ellipsis rules
        for lang in [AppLanguage.ko, .enUS] {
            let s = FeatureStrings.finderContextMenu(lang)
            let values = Mirror(reflecting: s).children.compactMap { $0.value as? String }
            suite.expect(values.allSatisfy { !$0.isEmpty && !$0.contains("\u{2014}") && !$0.contains("...") },
                         "FinderContextMenuStrings (\(lang.rawValue)) are non-empty and free of em-dashes or ASCII dots")
        }
    }
}
