// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation

final class DevCacheCleanerService: ObservableObject {
    static let shared = DevCacheCleanerService()

    enum Phase: Equatable {
        case idle
        case scanning
        case results
        case cleaning
        case done(freed: Int64, failed: Int)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var entries: [DevCacheEntry] = []
    @Published private(set) var scanProgressLabel: String = ""
    @Published var scanRoots: [String] {
        didSet {
            UserDefaults.standard.set(scanRoots, forKey: DefaultsKey.devCacheScanRoots)
        }
    }

    private var scanToken = UUID()
    private var activeCancellation: CleanerSupport.ScanCancellation?

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: DefaultsKey.devCacheScanRoots) ?? []
        self.scanRoots = saved.isEmpty ? Self.defaultExistingScanRoots() : saved
    }

    static func defaultExistingScanRoots(homeDirectory: String = NSHomeDirectory()) -> [String] {
        let fm = FileManager.default
        return DevCacheSupport.defaultProjectRootRelatives.compactMap { rel in
            let full = homeDirectory + rel
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { return nil }
            return full
        }
    }

    func resetDefaultScanRoots() {
        scanRoots = Self.defaultExistingScanRoots()
    }

    func addScanRoot(_ url: URL) {
        let standardized = url.standardizedFileURL
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let resolved = standardized.resolvingSymlinksInPath().standardizedFileURL.path
        // Only allow real directories inside the user's home directory so discovered items are always eligible.
        guard resolved.hasPrefix(home + "/") || resolved == home else { return }
        guard !Self.isSymbolicLink(standardized) else { return }
        let path = standardized.path
        guard !path.isEmpty, !scanRoots.contains(path) else { return }
        scanRoots.append(path)
    }

    func removeScanRoot(_ path: String) {
        scanRoots.removeAll { $0 == path }
    }

    func toggleSelection(id: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }),
              !entries[idx].readOnlyAdvisory else { return }
        entries[idx].isSelected.toggle()
    }

    func selectSafeDefaults() {
        for i in entries.indices {
            guard !entries[i].readOnlyAdvisory else {
                entries[i].isSelected = false
                continue
            }
            if entries[i].isCaution || entries[i].isProjectLocal {
                entries[i].isSelected = false
            } else {
                entries[i].isSelected = true
            }
        }
    }

    func clearSelection() {
        for i in entries.indices {
            entries[i].isSelected = false
        }
    }

    var selectedEntries: [DevCacheEntry] {
        entries.filter { $0.isSelected && !$0.readOnlyAdvisory }
    }

    var selectedBytes: Int64 {
        selectedEntries.reduce(0) { $0 + $1.sizeBytes }
    }

    var totalDiscoveredBytes: Int64 {
        entries.reduce(0) { $0 + $1.sizeBytes }
    }

    // MARK: - Scanning

    func startScan() {
        cancelScan()
        let token = UUID()
        scanToken = token
        let cancellation = CleanerSupport.ScanCancellation()
        activeCancellation = cancellation
        entries = []
        scanProgressLabel = ""
        phase = .scanning

        let rootsSnapshot = scanRoots
        let home = NSHomeDirectory()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var discovered: [DevCacheEntry] = []
            var seenPaths = Set<String>()
            let now = Date()

            // 1. Known global developer & AI caches
            for spec in DevCacheSupport.globalCacheSpecs {
                guard !cancellation.isCancelled else { return }
                let fullPath = home + spec.relativePath
                let url = URL(fileURLWithPath: fullPath).standardizedFileURL
                let fm = FileManager.default
                guard fm.fileExists(atPath: url.path) else { continue }
                // Skip symlinked cache roots so we never misreport external-drive size or follow out-of-home links.
                guard !Self.isSymbolicLink(url) else { continue }
                if !spec.readOnlyAdvisory {
                    guard DevCacheSupport.isSafeToTrash(url, homeDirectory: home, readOnlyAdvisory: false) else { continue }
                }

                DispatchQueue.main.async { [weak self] in
                    guard let self, self.scanToken == token else { return }
                    self.scanProgressLabel = spec.title
                }

                let size = Self.diskSize(of: url, cancellation: cancellation)
                guard !cancellation.isCancelled, size > 0 else { continue }
                let mtime = Self.lastModifiedDate(of: url) ?? now

                if seenPaths.insert(url.path).inserted {
                    discovered.append(DevCacheEntry(
                        url: url,
                        category: spec.category,
                        title: spec.title,
                        projectName: nil,
                        sizeBytes: size,
                        lastModified: mtime,
                        now: now,
                        isProjectLocal: false,
                        isCaution: spec.isCaution,
                        readOnlyAdvisory: spec.readOnlyAdvisory,
                        recommended: spec.precheck
                    ))
                }
            }

            // 2. Bounded-depth project artifact scan (node_modules, .venv, venv, target, .build)
            let rulesByName = Dictionary(uniqueKeysWithValues: DevCacheSupport.projectArtifactRules.map { ($0.directoryName, $0) })
            let resolvedHome = URL(fileURLWithPath: home).resolvingSymlinksInPath().standardizedFileURL.path
            for rootPath in rootsSnapshot {
                guard !cancellation.isCancelled else { return }
                let rootURL = URL(fileURLWithPath: rootPath).standardizedFileURL
                guard !Self.isSymbolicLink(rootURL) else { continue }
                let resolvedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolvedRoot.hasPrefix(resolvedHome + "/") || resolvedRoot == resolvedHome else { continue }
                Self.scanProjectRoot(
                    rootURL,
                    maxDepth: 4,
                    rulesByName: rulesByName,
                    now: now,
                    seenPaths: &seenPaths,
                    discovered: &discovered,
                    cancellation: cancellation,
                    onProgress: { label in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.scanToken == token else { return }
                            self.scanProgressLabel = label
                        }
                    }
                )
            }

            guard !cancellation.isCancelled else { return }
            discovered.sort { $0.sizeBytes > $1.sizeBytes }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.scanToken == token else { return }
                self.activeCancellation = nil
                self.scanProgressLabel = ""
                self.entries = discovered
                self.phase = .results
            }
        }
    }

    func cancelScan() {
        activeCancellation?.cancel()
        activeCancellation = nil
        scanToken = UUID()
        if phase == .scanning {
            phase = entries.isEmpty ? .idle : .results
        }
    }

    // MARK: - Safe Cleanup (Move to Trash)

    func trashSelected() {
        let chosen = selectedEntries
        guard !chosen.isEmpty, phase == .results else { return }
        phase = .cleaning
        let home = NSHomeDirectory()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            var freed: Int64 = 0
            var failed = 0
            var removedIDs = Set<String>()

            for entry in chosen {
                guard !Self.isSymbolicLink(entry.url),
                      DevCacheSupport.isSafeToTrash(
                          entry.url,
                          homeDirectory: home,
                          readOnlyAdvisory: entry.readOnlyAdvisory
                      ) else {
                    failed += 1
                    continue
                }
                guard fm.fileExists(atPath: entry.url.path) else {
                    removedIDs.insert(entry.id)
                    continue
                }
                do {
                    try fm.trashItem(at: entry.url, resultingItemURL: nil)
                    freed += entry.sizeBytes
                    removedIDs.insert(entry.id)
                } catch {
                    failed += 1
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.phase == .cleaning else { return }
                self.entries.removeAll { removedIDs.contains($0.id) }
                self.phase = .done(freed: freed, failed: failed)
            }
        }
    }

    // MARK: - Filesystem Helpers

    private static func scanProjectRoot(
        _ root: URL,
        maxDepth: Int,
        rulesByName: [String: DevCacheSupport.ProjectArtifactRule],
        now: Date,
        seenPaths: inout Set<String>,
        discovered: inout [DevCacheEntry],
        cancellation: CleanerSupport.ScanCancellation,
        onProgress: (String) -> Void
    ) {
        let fm = FileManager.default
        var stack: [(url: URL, depth: Int)] = [(root, 0)]
        let skipNames: Set<String> = [".git", ".hg", ".svn", "Library", ".Trash", "Pods", "__pycache__"]

        while let (dir, depth) = stack.popLast() {
            guard !cancellation.isCancelled else { return }
            guard depth <= maxDepth else { continue }
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
                options: [.skipsPackageDescendants]
            ) else { continue }

            for child in children {
                guard !cancellation.isCancelled else { return }
                guard let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      vals.isDirectory == true,
                      vals.isSymbolicLink != true else { continue }

                let name = child.lastPathComponent
                if skipNames.contains(name) { continue }

                if let rule = rulesByName[name] {
                    // Verify companion project manifest exists in parent directory before flagging!
                    let parent = child.deletingLastPathComponent()
                    let matchingManifest = rule.expectedManifests.first { manifest in
                        fm.fileExists(atPath: parent.appendingPathComponent(manifest).path)
                    }
                    guard let manifestName = matchingManifest else { continue }

                    let standardized = child.standardizedFileURL
                    guard seenPaths.insert(standardized.path).inserted else { continue }
                    let projectName = parent.lastPathComponent
                    onProgress("\(projectName)/\(name)")

                    let size = diskSize(of: standardized, cancellation: cancellation)
                    guard !cancellation.isCancelled, size >= DevCacheSupport.minimumProjectArtifactBytes else { continue }

                    let manifestDate = lastModifiedDate(of: parent.appendingPathComponent(manifestName))
                    let dirDate = lastModifiedDate(of: parent)
                    let artifactDate = lastModifiedDate(of: standardized)
                    let effectiveDate = [manifestDate, dirDate, artifactDate].compactMap { $0 }.max() ?? now

                    // Project-local artifacts always start unchecked so actively developed projects
                    // whose manifest was not recently edited are never pre-selected automatically.
                    discovered.append(DevCacheEntry(
                        url: standardized,
                        category: rule.category,
                        title: "\(projectName) · \(name)",
                        projectName: projectName,
                        sizeBytes: size,
                        lastModified: effectiveDate,
                        now: now,
                        isProjectLocal: true,
                        isCaution: false,
                        readOnlyAdvisory: false,
                        recommended: false
                    ))
                    // Never descend into matched artifact directories (avoids nested node_modules double-counting)
                    continue
                }

                // Skip hidden directories except when explicitly scanning a hidden root
                if name.hasPrefix(".") { continue }
                if depth + 1 <= maxDepth {
                    stack.append((child, depth + 1))
                }
            }
        }
    }

    private static func diskSize(of url: URL, cancellation: CleanerSupport.ScanCancellation) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        if !isDir.boolValue {
            guard let vals = try? url.resourceValues(forKeys: keys) else { return 0 }
            return Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            count += 1
            if count % 256 == 0 && cancellation.isCancelled { return 0 }
            guard let vals = try? fileURL.resourceValues(forKeys: keys),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }

    private static func lastModifiedDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }
}
