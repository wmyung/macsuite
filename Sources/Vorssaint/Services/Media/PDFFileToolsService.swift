// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import WebKit

enum PDFFileToolsState: Equatable {
    case idle
    case working(String, progress: Double?)
    case finished(String, paths: [String])
    case failed(String)

    var isBusy: Bool {
        if case .working = self { return true }
        return false
    }
}

struct PDFFileToolOutput: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let path: String
    let createdAt: Date
}

struct PDFFileToolsLaunchRequest: Equatable {
    let id = UUID()
    let tab: PDFFileToolTab
    let urls: [URL]
    let editOperation: PDFEditOperation?
}

enum PDFFileToolsConvertOutcome {
    case success([String])
    case failure(String)
}

/// A PDF-ready input resolved from either an existing `.pdf` or an automatically converted
/// document/image (e.g. `.hwp`, `.hwpx`, `.docx`, `.png`), preserving the user's original URL.
struct PreparedPDFSource: Equatable {
    let originalURL: URL
    let pdfURL: URL
    let pageCount: Int

    var wasConverted: Bool {
        originalURL.standardizedFileURL != pdfURL.standardizedFileURL
    }
}

/// Native macOS PDF page editor (merge/split/extract/delete/rotate/PDF↔Images)
/// and universal local file format converter (Images, Documents, CSV/JSON/TSV/PLIST, optional ffmpeg media).
final class PDFFileToolsService: ObservableObject {
    static let shared = PDFFileToolsService()

    @Published private(set) var state: PDFFileToolsState = .idle
    @Published private(set) var recentOutputs: [PDFFileToolOutput] = []
    @Published private(set) var ffmpegPath: String?
    @Published private(set) var documentEngines = DocumentEngineAvailability()
    @Published private(set) var isInstallingEngine = false
    @Published private(set) var engineInstallStatus: String?
    @Published var pendingLaunchRequest: PDFFileToolsLaunchRequest?

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.pdf-file-tools", qos: .userInitiated)
    private let thumbQueue = DispatchQueue(label: "com.wmyung.macsuite.pdf-thumbnails", qos: .userInitiated)
    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()
    /// Single-document cache owned strictly by `thumbQueue` so scrolling thumbnails on 500+ page textbooks
    /// avoids re-parsing the PDF on every single page card while capping RAM to at most 1 open document.
    private var cachedThumbDocURL: URL?
    private var cachedThumbDocMTime: Date?
    private var cachedThumbDocInode: UInt64?
    private var cachedThumbDoc: PDFDocument?
    private let processLock = NSLock()
    private var activeProcess: Process?
    private var activeWebKitRenderer: WebKitPaginatedPDFRenderer?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var jobGeneration: UInt64 = 0
    private let importStagingDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("macsuite-pdf-import-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(8))", isDirectory: true)

    private init() {
        refreshTools()
        let currentDirName = importStagingDirectory.lastPathComponent
        workQueue.async {
            Self.cleanupStaleImportStagingDirectories(keepingDirectoryName: currentDirName)
        }
    }

    deinit {
        cleanupImportStaging()
    }

    func cleanupImportStaging() {
        try? FileManager.default.removeItem(at: importStagingDirectory)
    }

    /// Reclaims orphaned `macsuite-pdf-import-<pid>-*` temp directories left behind by prior crashes or force-quits.
    private static func cleanupStaleImportStagingDirectories(keepingDirectoryName currentName: String) {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        let prefix = "macsuite-pdf-import-"
        for entry in entries {
            let name = entry.lastPathComponent
            guard name.hasPrefix(prefix), name != currentName else { continue }
            let rest = name.dropFirst(prefix.count)
            let pidToken = rest.split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
            if let pid = Int32(pidToken), pid > 0 {
                // Only remove if the owning process is definitely gone (ESRCH).
                if kill(pid, 0) != 0 && errno == ESRCH {
                    try? fm.removeItem(at: entry)
                }
            } else {
                try? fm.removeItem(at: entry)
            }
        }
    }

    /// Empty string means save alongside each original file (default).
    var customOutputDirectory: String {
        get {
            UserDefaults.standard.string(forKey: DefaultsKey.pdfToolsOutputDirectory)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                      forKey: DefaultsKey.pdfToolsOutputDirectory)
            objectWillChange.send()
        }
    }

    var savesAlongsideSource: Bool {
        customOutputDirectory.isEmpty
    }

    func resetOutputDirectoryToSource() {
        customOutputDirectory = ""
    }

    var outputDirectory: String {
        get {
            let custom = customOutputDirectory
            if !custom.isEmpty {
                return custom
            }
            return (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
        }
        set {
            customOutputDirectory = newValue
        }
    }

    func refreshTools() {
        let ffmpeg = YouTubeDownloaderSupport.ffmpegSearchPaths.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
        let detected = DocumentEngineAvailability.detect()
        if Thread.isMainThread {
            ffmpegPath = ffmpeg
            documentEngines = detected
        } else {
            DispatchQueue.main.async {
                self.ffmpegPath = ffmpeg
                self.documentEngines = detected
            }
        }
    }

    func plannedDocumentRoute(for urls: [URL], target: FileConversionFormat) -> DocumentConversionRoute? {
        guard let firstDoc = urls.first(where: { PDFFileToolsSupport.detectCategory(forExtension: $0.pathExtension) == .document }) else {
            return nil
        }
        return DocumentConversionRouter.planRoute(
            sourceExtension: firstDoc.pathExtension,
            target: target,
            engines: documentEngines
        )
    }

    var hasManagedRhwp: Bool {
        FileManager.default.isExecutableFile(atPath: RhwpReleaseSpec.managedRhwpBinaryURL().path)
    }

    var hasManagedLibreOffice: Bool {
        FileManager.default.isExecutableFile(atPath: LibreOfficeReleaseSpec.managedSofficeBinaryURL().path)
    }

    var hasManagedPdf2Docx: Bool {
        FileManager.default.isExecutableFile(atPath: RhwpReleaseSpec.managedPdf2DocxBinaryURL().path)
    }

    /// Streams a file in 1 MB chunks to compute SHA-256 without loading large archives/DMGs into RAM.
    private static func fileSHA256Hex(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data = try autoreleasepool {
                try handle.read(upToCount: 1024 * 1024) ?? Data()
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads a verified release artifact to `destination` with live progress and cancellation support.
    private func downloadArtifactSync(
        from urlString: String,
        to destination: URL,
        timeoutSeconds: TimeInterval,
        gen: UInt64?,
        onProgress: @escaping (Double) -> Void
    ) throws {
        let isKo = L10n.shared.language == .ko
        guard let url = URL(string: urlString) else {
            throw simpleError(isKo ? "다운로드 주소가 올바르지 않습니다." : "Invalid download URL.")
        }
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        let dlSem = DispatchSemaphore(value: 0)
        let dlLock = NSLock()
        var dlError: Error?
        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.timeoutIntervalForRequest = 30
        sessionCfg.timeoutIntervalForResource = timeoutSeconds
        let session = URLSession(configuration: sessionCfg)

        let task = session.downloadTask(with: url) { tmpURL, response, error in
            defer { dlSem.signal() }
            if let error {
                dlLock.withLock { dlError = error }
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                dlLock.withLock { dlError = self.simpleError("HTTP \(http.statusCode)") }
                return
            }
            guard let tmpURL else {
                dlLock.withLock { dlError = self.simpleError("Empty download") }
                return
            }
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: destination.path) {
                    try? fm.removeItem(at: destination)
                }
                try fm.moveItem(at: tmpURL, to: destination)
            } catch {
                dlLock.withLock { dlError = error }
            }
        }

        let obs = task.progress.observe(\.fractionCompleted, options: [.new]) { progress, _ in
            let frac = min(max(progress.fractionCompleted, 0), 1)
            onProgress(frac)
        }

        if let gen {
            let registered: Bool = processLock.withLock {
                guard jobGeneration == gen else { return false }
                activeDownloadTask = task
                return true
            }
            guard registered else {
                obs.invalidate()
                session.invalidateAndCancel()
                throw simpleError("Cancelled")
            }
        }
        defer {
            obs.invalidate()
            if gen != nil {
                processLock.withLock {
                    if activeDownloadTask === task { activeDownloadTask = nil }
                }
            }
        }

        task.resume()
        if let gen, isStale(gen) {
            task.cancel()
            session.invalidateAndCancel()
            throw simpleError("Cancelled")
        }
        let waitResult = dlSem.wait(timeout: .now() + timeoutSeconds + 5)
        if waitResult == .timedOut {
            task.cancel()
            session.invalidateAndCancel()
            throw simpleError(isKo ? "엔진 다운로드 시간이 초과되었습니다." : "Engine download timed out.")
        }
        session.finishTasksAndInvalidate()
        if let gen, isStale(gen) { throw simpleError("Cancelled") }
        if let err = dlLock.withLock({ dlError }) {
            throw err
        }
    }

    /// Runs an installer subprocess with immediate cancellation and bounded timeout when called inside a job (`gen != nil`),
    /// or bounded timeout when called from manual engine installation (`gen == nil`).
    private func runInstallerProcess(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        gen: UInt64?,
        failureMessage: String
    ) throws {
        if let gen {
            try runAllowlistedProcess(executable: executable, arguments: arguments, timeout: timeout, gen: gen)
        } else {
            let res = BoundedProcessRunner.run(executable, arguments, timeout: timeout, maxOutputBytes: 64 * 1024)
            guard !res.timedOut, res.status == 0 else {
                throw simpleError(failureMessage)
            }
        }
    }

    /// Replaces an installed engine directory/bundle atomically on the same filesystem as `destination`
    /// so any prior working engine is preserved if staging or replacement fails.
    private static func replaceInstalledEngineAtomically(from stagedSibling: URL, to destination: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: stagedSibling, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: stagedSibling, to: destination)
        }
    }

    /// Downloads the pinned official `edwardkim/rhwp` arm64 release from GitHub,
    /// verifies its exact SHA-256 digest before extracting, and installs it into
    /// MacSuite's managed engines directory.
    func installRhwpEngine() {
        guard !isInstallingEngine, !state.isBusy else { return }
        let isKo = L10n.shared.language == .ko
        isInstallingEngine = true
        engineInstallStatus = isKo
            ? "rhwp v\(RhwpReleaseSpec.version) 다운로드 중 (약 \(RhwpReleaseSpec.approximateSizeLabel))…"
            : "Downloading rhwp v\(RhwpReleaseSpec.version) (~\(RhwpReleaseSpec.approximateSizeLabel))…"

        workQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.installRhwpEngineSync(gen: nil) { msg, _ in
                    DispatchQueue.main.async { self.engineInstallStatus = msg }
                }
                DispatchQueue.main.async {
                    self.isInstallingEngine = false
                    self.engineInstallStatus = isKo
                        ? "rhwp v\(RhwpReleaseSpec.version) 설치 완료 (HWP·HWPX 서식 보존 준비됨)"
                        : "Installed rhwp v\(RhwpReleaseSpec.version) (HWP/HWPX ready)"
                    self.refreshTools()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isInstallingEngine = false
                    self.engineInstallStatus = isKo
                        ? "설치 실패: \(error.localizedDescription)"
                        : "Install failed: \(error.localizedDescription)"
                    self.refreshTools()
                }
            }
        }
    }

    private func installRhwpEngineSync(
        gen: UInt64?,
        onStatus: @escaping (String, Double?) -> Void
    ) throws {
        let isKo = L10n.shared.language == .ko
        let fm = FileManager.default
        let stageDir = fm.temporaryDirectory.appendingPathComponent("macsuite-rhwp-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stageDir) }
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let tarballURL = stageDir.appendingPathComponent("rhwp.tar.gz")
        onStatus(
            isKo
                ? "한글 인쇄 조판 엔진(rhwp v\(RhwpReleaseSpec.version)) 다운로드 중 (약 \(RhwpReleaseSpec.approximateSizeLabel))…"
                : "Downloading HWP layout engine (rhwp v\(RhwpReleaseSpec.version), ~\(RhwpReleaseSpec.approximateSizeLabel))…",
            0.02
        )
        try downloadArtifactSync(
            from: RhwpReleaseSpec.downloadURLString,
            to: tarballURL,
            timeoutSeconds: 180,
            gen: gen
        ) { frac in
            let pct = Int((frac * 100).rounded())
            onStatus(
                isKo
                    ? "한글 인쇄 조판 엔진(rhwp) 다운로드 중 (\(pct)%)…"
                    : "Downloading HWP layout engine (rhwp, \(pct)%)…",
                frac * 0.8
            )
        }
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        onStatus(isKo ? "rhwp SHA-256 무결성 검증 중…" : "Verifying rhwp SHA-256 checksum…", 0.85)
        let digestHex = try Self.fileSHA256Hex(at: tarballURL)
        guard digestHex == RhwpReleaseSpec.pinnedSHA256 else {
            throw simpleError(isKo
                              ? "SHA-256 무결성 검증에 실패하여 rhwp 설치를 중단했습니다."
                              : "Aborted rhwp install: SHA-256 checksum mismatch.")
        }

        onStatus(isKo ? "rhwp 압축 해제 및 설치 중…" : "Extracting and verifying rhwp…", 0.90)
        // Inspect tar listing before extraction to reject any absolute or parent-traversal paths.
        let listResult = BoundedProcessRunner.run(
            "/usr/bin/tar",
            ["-tzf", tarballURL.path],
            timeout: 20,
            maxOutputBytes: 256 * 1024
        )
        guard !listResult.timedOut, listResult.status == 0,
              listResult.output.count < 256 * 1024 else {
            throw simpleError(isKo ? "rhwp 아카이브 목록 확인에 실패했습니다." : "Failed to inspect rhwp archive.")
        }
        let tarEntries = String(decoding: listResult.output, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        let unsafeEntry = tarEntries.contains { raw in
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.hasPrefix("/") || entry.contains("\0") { return true }
            return entry.split(separator: "/").contains("..")
        }
        guard !tarEntries.isEmpty, !unsafeEntry else {
            throw simpleError(isKo ? "안전하지 않은 아카이브 경로가 감지되어 중단했습니다." : "Aborted: unsafe path inside archive.")
        }

        let extractDir = stageDir.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let gen, isStale(gen) { throw simpleError("Cancelled") }
        try runInstallerProcess(
            executable: "/usr/bin/tar",
            arguments: ["-xzf", tarballURL.path, "--no-same-owner", "--no-same-permissions", "-C", extractDir.path],
            timeout: 45,
            gen: gen,
            failureMessage: isKo ? "rhwp 압축 해제에 실패했습니다." : "Failed to extract rhwp archive."
        )
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        let candidateBin = extractDir.appendingPathComponent("rhwp/rhwp")
        let binURL: URL = fm.fileExists(atPath: candidateBin.path)
            ? candidateBin
            : extractDir.appendingPathComponent("rhwp")
        var st = stat()
        guard lstat(binURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            throw simpleError(isKo ? "rhwp 실행 파일을 찾지 못했습니다." : "rhwp executable missing from archive.")
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)

        let verCheck = BoundedProcessRunner.run(binURL.path, ["--version"], timeout: 10, maxOutputBytes: 4096)
        guard !verCheck.timedOut, verCheck.status == 0 else {
            throw simpleError(isKo ? "rhwp 바이너리 실행 확인에 실패했습니다." : "rhwp binary self-check failed.")
        }

        let destDir = RhwpReleaseSpec.managedRhwpDirectory()
        let parentDir = destDir.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let stagedSibling = parentDir.appendingPathComponent(".rhwp-staging-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? fm.removeItem(at: stagedSibling) }
        try fm.createDirectory(at: stagedSibling, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let destBin = stagedSibling.appendingPathComponent("rhwp")
        try fm.copyItem(at: binURL, to: destBin)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destBin.path)
        let licenseSrc = binURL.deletingLastPathComponent().appendingPathComponent("LICENSE")
        if fm.fileExists(atPath: licenseSrc.path) {
            try? fm.copyItem(at: licenseSrc, to: stagedSibling.appendingPathComponent("LICENSE"))
        }
        let commitErr: Error? = processLock.withLock {
            if let gen, jobGeneration != gen { return simpleError("Cancelled") }
            do {
                try Self.replaceInstalledEngineAtomically(from: stagedSibling, to: destDir)
                return nil
            } catch {
                return error
            }
        }
        if let commitErr { throw commitErr }
        onStatus(isKo ? "rhwp 설치 완료" : "rhwp installed", 1.0)
    }

    func removeRhwpEngine() {
        guard !isInstallingEngine, !state.isBusy else { return }
        let isKo = L10n.shared.language == .ko
        try? FileManager.default.removeItem(at: RhwpReleaseSpec.managedRhwpDirectory())
        engineInstallStatus = isKo ? "내장 rhwp 엔진을 제거했습니다." : "Removed managed rhwp engine."
        refreshTools()
    }

    /// Downloads the pinned official Apple Silicon `LibreOffice.dmg` from The Document Foundation,
    /// verifies its exact SHA-256 digest and Apple Developer ID code signature, and installs it
    /// into MacSuite's managed engines directory (no admin password or Homebrew required).
    func installLibreOfficeEngine() {
        guard !isInstallingEngine, !state.isBusy else { return }
        let isKo = L10n.shared.language == .ko
        isInstallingEngine = true
        engineInstallStatus = isKo
            ? "LibreOffice \(LibreOfficeReleaseSpec.version) 다운로드 중 (약 \(LibreOfficeReleaseSpec.approximateSizeLabel))…"
            : "Downloading LibreOffice \(LibreOfficeReleaseSpec.version) (~\(LibreOfficeReleaseSpec.approximateSizeLabel))…"

        workQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.installLibreOfficeEngineSync(gen: nil) { msg, _ in
                    DispatchQueue.main.async { self.engineInstallStatus = msg }
                }
                DispatchQueue.main.async {
                    self.isInstallingEngine = false
                    self.engineInstallStatus = isKo
                        ? "LibreOffice \(LibreOfficeReleaseSpec.version) 설치 완료 (DOCX·PPTX·XLSX 인쇄 서식 보존 준비됨)"
                        : "Installed LibreOffice \(LibreOfficeReleaseSpec.version) (Office print-exact layout ready)"
                    self.refreshTools()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isInstallingEngine = false
                    self.engineInstallStatus = isKo
                        ? "설치 실패: \(error.localizedDescription)"
                        : "Install failed: \(error.localizedDescription)"
                    self.refreshTools()
                }
            }
        }
    }

    private func installLibreOfficeEngineSync(
        gen: UInt64?,
        onStatus: @escaping (String, Double?) -> Void
    ) throws {
        let isKo = L10n.shared.language == .ko
        let fm = FileManager.default
        let stageDir = fm.temporaryDirectory.appendingPathComponent("macsuite-lo-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stageDir) }
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let dmgURL = stageDir.appendingPathComponent("LibreOffice.dmg")
        onStatus(
            isKo
                ? "오피스 인쇄 조판 엔진(LibreOffice \(LibreOfficeReleaseSpec.version)) 다운로드 중 (약 \(LibreOfficeReleaseSpec.approximateSizeLabel))…"
                : "Downloading Office layout engine (LibreOffice \(LibreOfficeReleaseSpec.version), ~\(LibreOfficeReleaseSpec.approximateSizeLabel))…",
            0.02
        )
        try downloadArtifactSync(
            from: LibreOfficeReleaseSpec.downloadURLString,
            to: dmgURL,
            timeoutSeconds: 420,
            gen: gen
        ) { frac in
            let pct = Int((frac * 100).rounded())
            onStatus(
                isKo
                    ? "오피스 인쇄 조판 엔진(LibreOffice) 다운로드 중 (\(pct)%)…"
                    : "Downloading Office layout engine (LibreOffice, \(pct)%)…",
                frac * 0.75
            )
        }
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        onStatus(isKo ? "LibreOffice SHA-256 무결성 검증 중…" : "Verifying LibreOffice SHA-256 checksum…", 0.78)
        let digestHex = try Self.fileSHA256Hex(at: dmgURL)
        guard digestHex == LibreOfficeReleaseSpec.pinnedSHA256 else {
            throw simpleError(isKo
                              ? "SHA-256 무결성 검증에 실패하여 LibreOffice 설치를 중단했습니다."
                              : "Aborted LibreOffice install: SHA-256 checksum mismatch.")
        }

        let mountDir = stageDir.appendingPathComponent("mnt", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Register detach BEFORE calling hdiutil attach so even a timed-out or partial mount is always cleaned up.
        defer {
            let detachRes = BoundedProcessRunner.run(
                "/usr/bin/hdiutil",
                ["detach", mountDir.path, "-force"],
                timeout: 30,
                maxOutputBytes: 8192
            )
            if detachRes.timedOut || detachRes.status != 0 {
                // Retry with diskutil unmount force if hdiutil still sees a busy mount.
                _ = BoundedProcessRunner.run(
                    "/usr/sbin/diskutil",
                    ["unmount", "force", mountDir.path],
                    timeout: 15,
                    maxOutputBytes: 4096
                )
            }
        }
        if let gen, isStale(gen) { throw simpleError("Cancelled") }
        onStatus(isKo ? "LibreOffice 디스크 이미지 마운트 및 서명 검증 중…" : "Mounting and verifying LibreOffice signature…", 0.84)
        try runInstallerProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noverify", "-mountpoint", mountDir.path],
            timeout: 60,
            gen: gen,
            failureMessage: isKo ? "LibreOffice 디스크 이미지 마운트에 실패했습니다." : "Failed to mount LibreOffice DMG."
        )

        let mountedApp = mountDir.appendingPathComponent("LibreOffice.app", isDirectory: true)
        var appStat = stat()
        guard lstat(mountedApp.path, &appStat) == 0, (appStat.st_mode & S_IFMT) == S_IFDIR else {
            throw simpleError(isKo ? "DMG 안에서 LibreOffice.app을 찾지 못했습니다." : "LibreOffice.app missing from DMG.")
        }

        if let gen, isStale(gen) { throw simpleError("Cancelled") }
        try runInstallerProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--strict", mountedApp.path],
            timeout: 45,
            gen: gen,
            failureMessage: isKo ? "LibreOffice 코드 서명 검증에 실패했습니다." : "LibreOffice code signature verification failed."
        )
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        onStatus(isKo ? "LibreOffice 설치 중…" : "Installing LibreOffice…", 0.90)
        let destApp = LibreOfficeReleaseSpec.managedAppURL()
        let parentDir = destApp.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let stagedApp = parentDir.appendingPathComponent(".LibreOffice-staging-\(UUID().uuidString.prefix(8)).app", isDirectory: true)
        defer { try? fm.removeItem(at: stagedApp) }
        try runInstallerProcess(
            executable: "/usr/bin/ditto",
            arguments: [mountedApp.path, stagedApp.path],
            timeout: 180,
            gen: gen,
            failureMessage: isKo ? "LibreOffice 복사에 실패했습니다." : "Failed to copy LibreOffice.app."
        )
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        let sofficeBin = stagedApp.appendingPathComponent("Contents/MacOS/soffice")
        var binStat = stat()
        guard lstat(sofficeBin.path, &binStat) == 0, (binStat.st_mode & S_IFMT) == S_IFREG else {
            throw simpleError(isKo ? "LibreOffice soffice 실행 파일을 찾지 못했습니다." : "LibreOffice soffice executable missing.")
        }
        let verRes = BoundedProcessRunner.run(sofficeBin.path, ["--version"], timeout: 25, maxOutputBytes: 4096)
        guard !verRes.timedOut, verRes.status == 0 else {
            throw simpleError(isKo ? "LibreOffice 실행 확인에 실패했습니다." : "LibreOffice self-check failed.")
        }

        let commitErr: Error? = processLock.withLock {
            if let gen, jobGeneration != gen { return simpleError("Cancelled") }
            do {
                try Self.replaceInstalledEngineAtomically(from: stagedApp, to: destApp)
                return nil
            } catch {
                return error
            }
        }
        if let commitErr { throw commitErr }
        onStatus(isKo ? "LibreOffice 설치 완료" : "LibreOffice installed", 1.0)
    }

    func removeLibreOfficeEngine() {
        guard !isInstallingEngine, !state.isBusy else { return }
        let isKo = L10n.shared.language == .ko
        try? FileManager.default.removeItem(at: LibreOfficeReleaseSpec.managedAppURL())
        engineInstallStatus = isKo ? "내장 LibreOffice 엔진을 제거했습니다." : "Removed managed LibreOffice engine."
        refreshTools()
    }

    /// Installs `ArtifexSoftware/pdf2docx` into an isolated MacSuite-owned virtual environment
    /// using `uv` (preferred) or `python3 -m venv`, never touching system Python packages.
    func installPdf2DocxEngine() {
        guard !isInstallingEngine, !state.isBusy else { return }
        let engines = DocumentEngineAvailability.detect()
        let isKo = L10n.shared.language == .ko
        guard engines.canInstallPdf2Docx else {
            engineInstallStatus = isKo
                ? "pdf2docx 설치에는 uv 또는 Python 3이 필요합니다."
                : "Installing pdf2docx requires uv or Python 3."
            return
        }
        isInstallingEngine = true
        engineInstallStatus = isKo
            ? "pdf2docx 격리 환경 설치 중 (최초 1회, 약 20~60초)…"
            : "Installing pdf2docx into isolated environment…"

        workQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.installPdf2DocxEngineSync(engines: engines, gen: nil) { msg, _ in
                    DispatchQueue.main.async { self.engineInstallStatus = msg }
                }
                DispatchQueue.main.async {
                    self.isInstallingEngine = false
                    self.engineInstallStatus = isKo
                        ? "pdf2docx 설치 완료 (PDF → DOCX 레이아웃 복원 준비됨)"
                        : "Installed pdf2docx (PDF to DOCX layout recovery ready)"
                    self.refreshTools()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isInstallingEngine = false
                    self.engineInstallStatus = isKo
                        ? "설치 실패: \(error.localizedDescription)"
                        : "Install failed: \(error.localizedDescription)"
                    self.refreshTools()
                }
            }
        }
    }

    private func installPdf2DocxEngineSync(
        engines: DocumentEngineAvailability,
        gen: UInt64?,
        onStatus: @escaping (String, Double?) -> Void
    ) throws {
        let isKo = L10n.shared.language == .ko
        guard engines.canInstallPdf2Docx else {
            throw simpleError(isKo
                              ? "pdf2docx 설치에는 uv 또는 Python 3이 필요합니다."
                              : "Installing pdf2docx requires uv or Python 3.")
        }
        let fm = FileManager.default
        let destDir = RhwpReleaseSpec.managedPdf2DocxDirectory()
        let parentDir = destDir.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        // Python venv wrapper scripts embed the venv directory path, so install directly at `destDir`
        // while keeping any prior working installation in a sibling backup for guaranteed rollback on failure/cancel.
        let backupDir = parentDir.appendingPathComponent(".pdf2docx-backup-\(UUID().uuidString.prefix(8))", isDirectory: true)
        var movedPriorToBackup = false
        if fm.fileExists(atPath: destDir.path) {
            try fm.moveItem(at: destDir, to: backupDir)
            movedPriorToBackup = true
        }
        let venvDir = destDir.appendingPathComponent(".venv", isDirectory: true)
        var succeeded = false
        defer {
            if succeeded {
                if movedPriorToBackup { try? fm.removeItem(at: backupDir) }
            } else {
                try? fm.removeItem(at: destDir)
                if movedPriorToBackup {
                    try? fm.moveItem(at: backupDir, to: destDir)
                }
            }
        }
        let pinnedSpec = "pdf2docx==\(RhwpReleaseSpec.pdf2DocxVersion)"

        onStatus(
            isKo
                ? "pdf2docx 레이아웃 복원 엔진 자동 설치 중 (최초 1회)…"
                : "Installing pdf2docx layout recovery engine…",
            0.1
        )
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let gen, isStale(gen) { throw simpleError("Cancelled") }

        if let uv = engines.uvPath {
            do {
                try runInstallerProcess(
                    executable: uv,
                    arguments: ["venv", "--python", "3.12", venvDir.path],
                    timeout: 120,
                    gen: gen,
                    failureMessage: isKo ? "가상환경 생성에 실패했습니다." : "Failed to create Python venv."
                )
            } catch {
                if let gen, isStale(gen) { throw simpleError("Cancelled") }
                try runInstallerProcess(
                    executable: uv,
                    arguments: ["venv", venvDir.path],
                    timeout: 60,
                    gen: gen,
                    failureMessage: isKo ? "가상환경 생성에 실패했습니다." : "Failed to create Python venv."
                )
            }
            if let gen, isStale(gen) { throw simpleError("Cancelled") }
            onStatus(isKo ? "pdf2docx v\(RhwpReleaseSpec.pdf2DocxVersion) 패키지 설치 중…" : "Installing pdf2docx v\(RhwpReleaseSpec.pdf2DocxVersion)…", 0.5)
            let venvPy = venvDir.appendingPathComponent("bin/python").path
            try runInstallerProcess(
                executable: uv,
                arguments: ["pip", "install", "--python", venvPy, pinnedSpec],
                timeout: 240,
                gen: gen,
                failureMessage: isKo ? "pdf2docx 패키지 설치에 실패했습니다." : "Failed to install pdf2docx package."
            )
        } else if let py = engines.python3Path {
            try runInstallerProcess(
                executable: py,
                arguments: ["-m", "venv", venvDir.path],
                timeout: 60,
                gen: gen,
                failureMessage: isKo ? "Python 가상환경 생성에 실패했습니다." : "Failed to create Python venv."
            )
            if let gen, isStale(gen) { throw simpleError("Cancelled") }
            onStatus(isKo ? "pdf2docx v\(RhwpReleaseSpec.pdf2DocxVersion) 패키지 설치 중…" : "Installing pdf2docx v\(RhwpReleaseSpec.pdf2DocxVersion)…", 0.5)
            let venvPip = venvDir.appendingPathComponent("bin/pip").path
            try runInstallerProcess(
                executable: venvPip,
                arguments: ["install", "--no-input", pinnedSpec],
                timeout: 240,
                gen: gen,
                failureMessage: isKo ? "pdf2docx 패키지 설치에 실패했습니다." : "Failed to install pdf2docx package."
            )
        }

        let binPath = venvDir.appendingPathComponent("bin/pdf2docx").path
        guard fm.isExecutableFile(atPath: binPath) else {
            throw simpleError(isKo ? "pdf2docx 실행 파일을 찾지 못했습니다." : "pdf2docx executable not found after install.")
        }
        let committed: Bool = processLock.withLock {
            if let gen, jobGeneration != gen { return false }
            succeeded = true
            return true
        }
        guard committed else { throw simpleError("Cancelled") }
        onStatus(isKo ? "pdf2docx 설치 완료" : "pdf2docx installed", 1.0)
    }

    /// Automatically installs any missing print-exact conversion engine (`rhwp`, `LibreOffice`, or `pdf2docx`)
    /// on first use so users never get silently degraded plain-text PDFs.
    private func ensureRequiredEnginesForDocumentSync(
        src: URL,
        target: FileConversionFormat,
        engines: inout DocumentEngineAvailability,
        gen: UInt64
    ) throws {
        // Re-probe on the serial workQueue so any manual engine install queued just ahead of us is seen immediately.
        engines = DocumentEngineAvailability.detect()
        for _ in 0..<2 {
            if isStale(gen) { throw simpleError("Cancelled") }
            let route = DocumentConversionRouter.planRoute(
                sourceExtension: src.pathExtension,
                target: target,
                engines: engines
            )
            if route.isSupported { return }
            guard let rec = route.recommendedEngine else { return }

            let publishInstallState: (Bool, String?) -> Void = { installing, status in
                DispatchQueue.main.async {
                    self.isInstallingEngine = installing
                    if let status { self.engineInstallStatus = status }
                    if !installing { self.refreshTools() }
                }
            }
            let reportProgress: (String, Double?) -> Void = { msg, frac in
                self.updateStatus(msg, progress: frac, gen: gen)
                DispatchQueue.main.async { self.engineInstallStatus = msg }
            }

            switch rec {
            case .rhwp where !engines.hasRhwp:
                publishInstallState(true, nil)
                defer { publishInstallState(false, nil) }
                try installRhwpEngineSync(gen: gen, onStatus: reportProgress)
                engines = DocumentEngineAvailability.detect()
            case .libreOffice where !engines.hasLibreOffice:
                publishInstallState(true, nil)
                defer { publishInstallState(false, nil) }
                try installLibreOfficeEngineSync(gen: gen, onStatus: reportProgress)
                engines = DocumentEngineAvailability.detect()
            case .pdf2docx where !engines.hasPdf2Docx && engines.canInstallPdf2Docx:
                publishInstallState(true, nil)
                defer { publishInstallState(false, nil) }
                try installPdf2DocxEngineSync(engines: engines, gen: gen, onStatus: reportProgress)
                engines = DocumentEngineAvailability.detect()
            default:
                return
            }
            let latest = engines
            DispatchQueue.main.async { self.documentEngines = latest }
        }
    }

    func removePdf2DocxEngine() {
        guard !isInstallingEngine, !state.isBusy else { return }
        let isKo = L10n.shared.language == .ko
        try? FileManager.default.removeItem(at: RhwpReleaseSpec.managedPdf2DocxDirectory())
        engineInstallStatus = isKo ? "내장 pdf2docx 엔진을 제거했습니다." : "Removed managed pdf2docx engine."
        refreshTools()
    }

    func openOutputFolder() {
        let dir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            openOutputFolder()
        }
    }

    func cancel() {
        processLock.lock()
        jobGeneration &+= 1
        let gen = jobGeneration
        let proc = activeProcess
        let wk = activeWebKitRenderer
        let dl = activeDownloadTask
        activeProcess = nil
        activeWebKitRenderer = nil
        activeDownloadTask = nil
        processLock.unlock()
        proc?.terminate()
        dl?.cancel()
        if let wk {
            DispatchQueue.main.async { wk.cancel() }
        }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            if self.state.isBusy {
                self.state = .idle
            }
        }
    }

    func pageCount(for url: URL) -> Int? {
        PDFDocument(url: url)?.pageCount
    }

    // MARK: - Visual Page-by-Page Editor (Thumbnails & Export)

    /// Releases the single cached thumbnail `PDFDocument` and image cache so large textbooks return RAM immediately when cleared.
    func releaseThumbnailDocumentCache() {
        thumbnailCache.removeAllObjects()
        thumbQueue.async { [weak self] in
            self?.cachedThumbDocURL = nil
            self?.cachedThumbDocMTime = nil
            self?.cachedThumbDocInode = nil
            self?.cachedThumbDoc = nil
        }
    }

    /// Asynchronously renders a cached thumbnail for a single PDF page without blocking the UI.
    /// Validates file inode & modification time on `thumbQueue` before cache lookup so modified PDFs never serve stale thumbnails.
    func loadThumbnail(for url: URL,
                       pageIndex: Int,
                       maxSize: CGSize = CGSize(width: 240, height: 320),
                       completion: @escaping (NSImage?) -> Void) {
        thumbQueue.async { [weak self] in
            guard let self else { return }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let currentMTime = attrs?[.modificationDate] as? Date
            let currentInode = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
            let mtimeNs = Int64((currentMTime?.timeIntervalSince1970 ?? 0) * 1_000_000)
            let cacheKey = "\(url.path)#\(currentInode)#\(mtimeNs)#\(pageIndex)#\(Int(maxSize.width))x\(Int(maxSize.height))" as NSString
            if let cached = self.thumbnailCache.object(forKey: cacheKey) {
                DispatchQueue.main.async { completion(cached) }
                return
            }
            let doc: PDFDocument
            if self.cachedThumbDocURL == url,
               self.cachedThumbDocMTime == currentMTime,
               self.cachedThumbDocInode == currentInode,
               let existing = self.cachedThumbDoc {
                doc = existing
            } else if let opened = PDFDocument(url: url) {
                self.cachedThumbDocURL = url
                self.cachedThumbDocMTime = currentMTime
                self.cachedThumbDocInode = currentInode
                self.cachedThumbDoc = opened
                doc = opened
            } else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            guard pageIndex >= 0, pageIndex < doc.pageCount,
                  let page = doc.page(at: pageIndex) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let image: NSImage = autoreleasepool {
                page.thumbnail(of: maxSize, for: .mediaBox)
            }
            self.thumbnailCache.setObject(image, forKey: cacheKey)
            DispatchQueue.main.async { completion(image) }
        }
    }

    // MARK: - PDF Chapter Splitting (Embedded Outline, Text Heading Detection, Individual PDF & ZIP Export)

    /// Iteratively extracts all valid embedded bookmarks (`PDFOutline`) from a `PDFDocument` with cycle & entry-count guards
    /// (supports arbitrary nesting depth without stack overflow).
    static func extractOutlineEntries(from doc: PDFDocument, maxEntries: Int = 10_000, maxVisitedNodes: Int = 50_000) -> [PDFOutlineEntry] {
        guard let root = doc.outlineRoot, doc.pageCount > 0 else { return [] }
        var entries: [PDFOutlineEntry] = []
        var visited = Set<ObjectIdentifier>()
        visited.insert(ObjectIdentifier(root))
        var visitedCount = 0

        var stack: [(node: PDFOutline, depth: Int)] = []
        for idx in stride(from: root.numberOfChildren - 1, through: 0, by: -1) {
            if let child = root.child(at: idx) {
                stack.append((child, 1))
            }
        }

        while let (node, depth) = stack.popLast() {
            visitedCount += 1
            if visitedCount > maxVisitedNodes { break }
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { continue }

            let label = (node.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let targetPage = node.destination?.page
                ?? (node.action as? PDFActionGoTo)?.destination.page
            if !label.isEmpty, let page = targetPage {
                let pageIndex = doc.index(for: page)
                if pageIndex != NSNotFound && pageIndex >= 0 && pageIndex < doc.pageCount {
                    entries.append(PDFOutlineEntry(title: label, pageIndex: pageIndex, depth: depth))
                    if entries.count >= maxEntries {
                        break
                    }
                }
            }

            if node.numberOfChildren > 0 {
                for idx in stride(from: node.numberOfChildren - 1, through: 0, by: -1) {
                    if let child = node.child(at: idx) {
                        stack.append((child, depth + 1))
                    }
                }
            }
        }
        return entries
    }

    /// Asynchronously analyzes a PDF's page count, file size, and embedded outline/bookmarks off the main thread.
    func analyzePDFForChapters(url: URL, completion: @escaping (Result<PDFChapterAnalysis, Error>) -> Void) {
        let isKo = L10n.shared.language == .ko
        workQueue.async { [weak self] in
            guard let self else { return }
            guard FileManager.default.fileExists(atPath: url.path) else {
                let err = self.simpleError(isKo ? "PDF 파일을 찾을 수 없습니다." : "PDF file not found.")
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            guard let doc = PDFDocument(url: url) else {
                let err = self.simpleError(isKo ? "PDF 파일을 열 수 없습니다. 손상되었거나 지원되지 않는 형식입니다." : "Could not open PDF file.")
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            if doc.isLocked {
                let err = self.simpleError(isKo ? "암호로 보호된 PDF는 먼저 잠금을 해제한 뒤 분할할 수 있습니다." : "Password-protected PDFs must be unlocked before splitting.")
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            guard doc.pageCount > 0 else {
                let err = self.simpleError(isKo ? "페이지가 없는 빈 PDF 파일입니다." : "This PDF has no pages.")
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            let outline = Self.extractOutlineEntries(from: doc)
            let maxDepth = outline.map(\.depth).max() ?? 0
            let analysis = PDFChapterAnalysis(
                sourceURL: url,
                fileName: url.lastPathComponent,
                fileSizeBytes: size,
                pageCount: doc.pageCount,
                outlineEntries: outline,
                maxOutlineDepth: maxDepth
            )
            DispatchQueue.main.async { completion(.success(analysis)) }
        }
    }

    /// Scans page text off the main thread to auto-detect chapter headings when a PDF lacks embedded bookmarks.
    func detectTextHeadingsForChapters(
        url: URL,
        completion: @escaping (Result<[(pageIndex: Int, title: String?)], Error>) -> Void
    ) {
        let isKo = L10n.shared.language == .ko
        beginJob(isKo ? "PDF 본문에서 챕터 제목을 탐지하는 중…" : "Scanning PDF pages for chapter headings…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else {
                let msg = isKo ? "PDF 페이지를 읽을 수 없습니다." : "Could not read PDF pages."
                self.fail(msg, gen: gen)
                DispatchQueue.main.async { completion(.failure(self.simpleError(msg))) }
                return
            }
            let total = doc.pageCount
            var detected: [(pageIndex: Int, title: String?)] = []
            for idx in 0..<total {
                if self.isStale(gen) { return }
                let heading: String? = autoreleasepool {
                    guard let text = doc.page(at: idx)?.string, !text.isEmpty else { return nil }
                    return PDFChapterSplitSupport.detectChapterHeading(inPageText: text)
                }
                if let heading {
                    detected.append((idx, heading))
                }
                if idx == total - 1 || idx % 8 == 0 {
                    self.updateProgress(Double(idx + 1) / Double(total), gen: gen)
                }
            }
            if self.isStale(gen) { return }
            DispatchQueue.main.async {
                guard !self.isStale(gen) else { return }
                self.state = .idle
                completion(.success(detected))
            }
        }
    }

    private struct CommittedArtifact {
        let url: URL
        let dev: dev_t
        let ino: ino_t
    }

    /// Removes `artifact.url` ONLY if `lstat` confirms it still refers to the exact `(st_dev, st_ino)`
    /// originally committed by this job, preventing accidental deletion if another process replaced the path.
    private static func removeIfMatchingIdentity(_ artifact: CommittedArtifact) {
        var st = stat()
        guard lstat(artifact.url.path, &st) == 0,
              st.st_dev == artifact.dev,
              st.st_ino == artifact.ino else {
            return
        }
        try? FileManager.default.removeItem(at: artifact.url)
    }

    /// Atomically publishes a staged file or directory into `directory` using `renamex_np(..., RENAME_EXCL)`
    /// with collision retry (`name`, `name (2)`, ...) so existing user files/folders are never overwritten.
    /// Falls back cleanly to non-overwriting `FileManager.moveItem` when `renamex_np` returns `ENOTSUP`
    /// (e.g. exFAT USB volumes or SMB/NFS network shares).
    private static func commitAtomicallyExclusive(
        from stagedURL: URL,
        into directory: URL,
        preferredBaseName: String,
        fileExtension: String?,
        alreadySanitized: Bool = false
    ) -> CommittedArtifact? {
        var stagedStat = stat()
        guard lstat(stagedURL.path, &stagedStat) == 0 else { return nil }
        let safeBase: String = {
            if alreadySanitized && !preferredBaseName.isEmpty
                && !preferredBaseName.contains("/")
                && !preferredBaseName.contains("\\")
                && !preferredBaseName.contains("\0")
                && !preferredBaseName.contains("..") {
                return preferredBaseName
            }
            return PDFChapterSplitSupport.sanitizeChapterFilenameComponent(preferredBaseName, fallback: "output")
        }()
        let cleanExt = fileExtension?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let isDir = (fileExtension == nil)
        let fm = FileManager.default

        for suffix in 1...1000 {
            let nameBase = suffix == 1 ? safeBase : "\(safeBase) (\(suffix))"
            let fileName = (cleanExt != nil && !cleanExt!.isEmpty) ? "\(nameBase).\(cleanExt!)" : nameBase
            let candidate = directory.appendingPathComponent(fileName, isDirectory: isDir)
            let rc = renamex_np(stagedURL.path, candidate.path, UInt32(RENAME_EXCL))
            if rc == 0 {
                return CommittedArtifact(url: candidate, dev: stagedStat.st_dev, ino: stagedStat.st_ino)
            }
            let err = errno
            if err == EEXIST {
                continue
            }
            if err == ENOTSUP {
                if fm.fileExists(atPath: candidate.path) {
                    continue
                }
                do {
                    try fm.moveItem(at: stagedURL, to: candidate)
                    var movedStat = stat()
                    if lstat(candidate.path, &movedStat) == 0 {
                        return CommittedArtifact(url: candidate, dev: movedStat.st_dev, ino: movedStat.st_ino)
                    }
                    return CommittedArtifact(url: candidate, dev: stagedStat.st_dev, ino: stagedStat.st_ino)
                } catch {
                    if fm.fileExists(atPath: candidate.path) {
                        continue
                    }
                    return nil
                }
            }
            return nil
        }
        return nil
    }

    /// Losslessly splits a PDF into selected chapters inside a private job-owned staging directory
    /// and atomically commits individual PDFs, a clean UTF-8 ZIP archive, or both (zero partial output on cancel/failure).
    func exportChapters(
        sourceURL: URL,
        chapters: [PDFChapterSegment],
        exportMode: PDFChapterExportMode,
        includeNumberPrefix: Bool,
        originURL: URL? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        let selectedPreview = chapters.filter(\.isSelected)
        guard !selectedPreview.isEmpty else {
            state = .failed(isKo ? "저장할 챕터를 1개 이상 선택해 주세요." : "Select at least 1 chapter to export.")
            return
        }

        beginJob(isKo ? "챕터별 PDF 분할 저장 중…" : "Splitting PDF into chapters…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: sourceURL), !doc.isLocked, doc.pageCount > 0 else {
                self.fail(isKo ? "원본 PDF 파일을 읽을 수 없습니다." : "Could not open source PDF file.", gen: gen)
                return
            }
            guard let exportPlan = PDFChapterSplitSupport.buildExportPlan(
                for: chapters,
                totalPages: doc.pageCount,
                includeNumberPrefix: includeNumberPrefix
            ) else {
                self.fail(isKo ? "유효하지 않은 챕터 페이지 범위가 포함되어 있습니다." : "One or more chapter page ranges are out of bounds.", gen: gen)
                return
            }

            let effectiveOrigin = originURL ?? sourceURL
            let outRoot = self.resolvedOutputDirectory(forSource: effectiveOrigin)
            let stem = effectiveOrigin.deletingPathExtension().lastPathComponent
            let fm = FileManager.default

            // Create a private job-owned staging directory inside `outRoot` so final commits are
            // guaranteed same-filesystem atomic `renamex_np(RENAME_EXCL)` and partial output is always cleaned up.
            let jobRoot = outRoot.appendingPathComponent(".macsuite-chapters-tmp-\(UUID().uuidString)", isDirectory: true)
            let pdfStageDir = jobRoot.appendingPathComponent("chapters", isDirectory: true)
            defer {
                try? fm.removeItem(at: jobRoot)
            }

            do {
                try fm.createDirectory(at: pdfStageDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                self.fail(isKo ? "임시 작업 폴더를 생성하지 못했습니다: \(error.localizedDescription)" : "Failed to create staging folder: \(error.localizedDescription)", gen: gen)
                return
            }

            let totalSteps = Double(exportPlan.count) + (exportMode == .individualPDFs ? 0.0 : 1.0)

            for (idx, item) in exportPlan.enumerated() {
                if self.isStale(gen) { return }
                let destURL = pdfStageDir.appendingPathComponent(item.filename, isDirectory: false)
                let writeOK: Bool = autoreleasepool {
                    let chapterDoc = PDFDocument()
                    for pageIdx in item.segment.startPage...item.segment.endPage {
                        if self.isStale(gen) { return false }
                        guard let rawPage = doc.page(at: pageIdx),
                              let pageCopy = rawPage.copy() as? PDFPage else {
                            return false
                        }
                        chapterDoc.insert(pageCopy, at: chapterDoc.pageCount)
                    }
                    guard chapterDoc.pageCount > 0 else { return false }
                    return chapterDoc.write(to: destURL)
                }
                if self.isStale(gen) { return }
                guard writeOK else {
                    self.fail(isKo
                              ? "챕터 PDF 저장에 실패했습니다: \(item.filename)"
                              : "Failed to write chapter PDF: \(item.filename)", gen: gen)
                    return
                }
                self.updateProgress(Double(idx + 1) / totalSteps, gen: gen)
            }

            if self.isStale(gen) { return }

            // Build ZIP inside staging directory before committing any final outputs.
            let stagedZipURL = jobRoot.appendingPathComponent("chapters.zip", isDirectory: false)
            if exportMode == .zipArchive || exportMode == .both {
                do {
                    // Use Apple's native ditto with --norsrc so ZIP contains clean UTF-8 PDFs without __MACOSX junk.
                    try self.runAllowlistedProcess(
                        executable: "/usr/bin/ditto",
                        arguments: ["-c", "-k", "--norsrc", pdfStageDir.path, stagedZipURL.path],
                        gen: gen
                    )
                } catch {
                    if self.isStale(gen) { return }
                    self.fail(isKo ? "ZIP 압축 생성에 실패했습니다: \(error.localizedDescription)" : "Failed to create ZIP archive: \(error.localizedDescription)", gen: gen)
                    return
                }
                if self.isStale(gen) { return }
                self.updateProgress(1.0, gen: gen)
            }

            // Serialize final exclusive rename with cancel() via processLock so cancel cannot race between
            // commit and finish(), and roll back using (st_dev, st_ino) identity verification on partial failure.
            if exportMode == .individualPDFs || exportMode == .both {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pdfStageDir.path)
            }

            enum CommitOutcome {
                case cancelled
                case failed(String)
                case committed([CommittedArtifact])
            }

            let outcome: CommitOutcome = self.processLock.withLock {
                guard self.jobGeneration == gen else { return .cancelled }
                var artifacts: [CommittedArtifact] = []
                if exportMode == .zipArchive || exportMode == .both {
                    guard let zipArtifact = Self.commitAtomicallyExclusive(
                        from: stagedZipURL,
                        into: outRoot,
                        preferredBaseName: "\(stem)_chapters",
                        fileExtension: "zip"
                    ) else {
                        return .failed(isKo ? "ZIP 파일을 출력 폴더에 저장하지 못했습니다." : "Failed to publish ZIP archive to output folder.")
                    }
                    artifacts.append(zipArtifact)
                }
                if exportMode == .individualPDFs || exportMode == .both {
                    guard let dirArtifact = Self.commitAtomicallyExclusive(
                        from: pdfStageDir,
                        into: outRoot,
                        preferredBaseName: "\(stem)_chapters",
                        fileExtension: nil
                    ) else {
                        for a in artifacts { Self.removeIfMatchingIdentity(a) }
                        return .failed(isKo ? "챕터 폴더를 출력 폴더에 저장하지 못했습니다." : "Failed to publish chapters folder to output folder.")
                    }
                    artifacts.append(dirArtifact)
                }
                return .committed(artifacts)
            }

            let committedArtifacts: [CommittedArtifact]
            switch outcome {
            case .cancelled:
                return
            case .failed(let msg):
                self.fail(msg, gen: gen)
                return
            case .committed(let artifacts):
                committedArtifacts = artifacts
            }

            let finalPaths = committedArtifacts.map(\.url.path)
            let summary: String = {
                switch exportMode {
                case .individualPDFs:
                    let folderName = committedArtifacts.first?.url.lastPathComponent ?? "\(stem)_chapters"
                    return isKo
                        ? "\(exportPlan.count)개 챕터 PDF 저장 완료 (\(folderName))"
                        : "Saved \(exportPlan.count) chapter PDFs in \(folderName)"
                case .zipArchive:
                    return isKo
                        ? "\(exportPlan.count)개 챕터 ZIP 저장 완료"
                        : "Saved \(exportPlan.count) chapters as ZIP"
                case .both:
                    return isKo
                        ? "\(exportPlan.count)개 챕터 개별 PDF + ZIP 저장 완료"
                        : "Saved \(exportPlan.count) chapters (PDFs + ZIP)"
                }
            }()
            self.finish(summary: summary, paths: finalPaths, gen: gen)
        }
    }

    /// Exports a single chapter atomically as a standalone PDF in the resolved output folder (default: alongside original file),
    /// using the exact deduplicated `preferredFileName` shown in the UI preview.
    func exportSingleChapter(
        sourceURL: URL,
        chapter: PDFChapterSegment,
        preferredFileName: String,
        originURL: URL? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        beginJob(isKo ? "선택한 챕터 PDF 저장 중…" : "Saving chapter PDF…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: sourceURL), !doc.isLocked, doc.pageCount > 0 else {
                self.fail(isKo ? "원본 PDF 파일을 읽을 수 없습니다." : "Could not open source PDF file.", gen: gen)
                return
            }
            guard chapter.startPage >= 0, chapter.endPage >= chapter.startPage, chapter.endPage < doc.pageCount else {
                self.fail(isKo ? "유효하지 않은 챕터 페이지 범위입니다." : "Invalid chapter page range.", gen: gen)
                return
            }
            let outRoot = self.resolvedOutputDirectory(forSource: originURL ?? sourceURL)
            let fm = FileManager.default
            let jobRoot = outRoot.appendingPathComponent(".macsuite-chapter-tmp-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: jobRoot) }
            do {
                try fm.createDirectory(at: jobRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                self.fail(isKo ? "임시 작업 폴더를 생성하지 못했습니다." : "Failed to create staging folder.", gen: gen)
                return
            }

            let baseStem: String = {
                let name = preferredFileName.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.lowercased().hasSuffix(".pdf") {
                    return String(name.dropLast(4))
                }
                return name
            }()
            let stagedPDF = jobRoot.appendingPathComponent("chapter.pdf", isDirectory: false)

            let ok: Bool = autoreleasepool {
                let outDoc = PDFDocument()
                let total = chapter.endPage - chapter.startPage + 1
                for (offset, p) in (chapter.startPage...chapter.endPage).enumerated() {
                    if self.isStale(gen) { return false }
                    guard let raw = doc.page(at: p), let copy = raw.copy() as? PDFPage else { return false }
                    outDoc.insert(copy, at: outDoc.pageCount)
                    self.updateProgress(Double(offset + 1) / Double(max(1, total)), gen: gen)
                }
                return outDoc.pageCount > 0 && outDoc.write(to: stagedPDF)
            }
            if self.isStale(gen) { return }
            guard ok else {
                self.fail(isKo ? "챕터 PDF 저장에 실패했습니다." : "Failed to save chapter PDF.", gen: gen)
                return
            }

            enum SingleCommitOutcome {
                case cancelled
                case failed
                case committed(CommittedArtifact)
            }
            let outcome: SingleCommitOutcome = self.processLock.withLock {
                guard self.jobGeneration == gen else { return .cancelled }
                guard let artifact = Self.commitAtomicallyExclusive(
                    from: stagedPDF,
                    into: outRoot,
                    preferredBaseName: baseStem,
                    fileExtension: "pdf",
                    alreadySanitized: true
                ) else {
                    return .failed
                }
                return .committed(artifact)
            }
            let committed: CommittedArtifact
            switch outcome {
            case .cancelled:
                return
            case .failed:
                self.fail(isKo ? "출력 폴더에 PDF를 저장하지 못했습니다." : "Failed to publish chapter PDF to output folder.", gen: gen)
                return
            case .committed(let artifact):
                committed = artifact
            }
            let summary = isKo
                ? "‘\(chapter.title)’ 저장 완료 (\(chapter.pageCount)쪽)"
                : "Saved ‘\(chapter.title)’ (\(chapter.pageCount) pages)"
            self.finish(summary: summary, paths: [committed.url.path], gen: gen)
        }
    }

    /// Exports an ordered, rotated, filtered `PDFVisualPageItem` deck into a new PDF without mutating sources.
    func exportVisualDeck(pages: [PDFVisualPageItem],
                          stem: String,
                          originURL: URL? = nil,
                          outputURL: URL? = nil) {
        let isKo = L10n.shared.language == .ko
        guard !pages.isEmpty else {
            state = .failed(isKo ? "저장할 페이지가 없습니다." : "No pages to save.")
            return
        }
        beginJob(isKo ? "편집된 PDF 저장 중…" : "Saving edited PDF…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            var loadedDocs: [URL: PDFDocument] = [:]
            let outDoc = PDFDocument()
            for (idx, item) in pages.enumerated() {
                if self.isStale(gen) { return }
                let doc: PDFDocument
                if let existing = loadedDocs[item.sourceURL] {
                    doc = existing
                } else {
                    guard let opened = PDFDocument(url: item.sourceURL) else {
                        self.fail(isKo
                                  ? "PDF를 읽을 수 없습니다: \(item.sourceFileName)"
                                  : "Could not read PDF: \(item.sourceFileName)", gen: gen)
                        return
                    }
                    loadedDocs[item.sourceURL] = opened
                    doc = opened
                }
                guard item.sourcePageIndex < doc.pageCount,
                      let rawPage = doc.page(at: item.sourcePageIndex),
                      let pageCopy = rawPage.copy() as? PDFPage else {
                    self.fail(isKo
                              ? "페이지를 복사할 수 없습니다: \(item.sourceFileName) (\(item.sourcePageIndex + 1)쪽)"
                              : "Could not copy page \(item.sourcePageIndex + 1) from \(item.sourceFileName)", gen: gen)
                    return
                }
                if item.rotationDelta != 0 {
                    let norm = (((pageCopy.rotation + item.rotationDelta) % 360) + 360) % 360
                    pageCopy.rotation = norm
                }
                outDoc.insert(pageCopy, at: outDoc.pageCount)
                self.updateProgress(Double(idx + 1) / Double(pages.count), gen: gen)
            }
            if self.isStale(gen) { return }
            guard outDoc.pageCount > 0 else {
                self.fail(isKo ? "내보낼 수 있는 유효한 페이지가 없습니다." : "No valid pages could be exported.", gen: gen)
                return
            }
            let safeStem = stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "edited" : stem
            let outDir = self.resolvedOutputDirectory(forSource: originURL ?? pages.first?.sourceURL)
            let target = outputURL ?? PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(safeStem)_edited", ext: "pdf")
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard outDoc.write(to: target) else {
                self.fail(isKo ? "편집된 PDF 저장에 실패했습니다." : "Failed to save edited PDF.", gen: gen)
                return
            }
            let summary = isKo
                ? "편집본 PDF 저장 완료 (총 \(outDoc.pageCount)쪽)"
                : "Saved edited PDF (\(outDoc.pageCount) pages)"
            self.finish(summary: summary, paths: [target.path], gen: gen)
        }
    }

    /// Converts any non-PDF PDF-convertible files (HWP, HWPX, DOCX, DOC, PPTX, XLSX, images, HTML, MD, TXT…)
    /// into temporary staged PDFs so they can be dropped directly into PDF Visual Editor, Chapter Split,
    /// Split/Rotate/Delete, or PDF→Images while preserving each file's original URL and display name.
    func prepareFilesAsPDFs(
        _ urls: [URL],
        completion: @escaping (Result<[PreparedPDFSource], Error>) -> Void
    ) {
        let isKo = L10n.shared.language == .ko
        let eligible = urls.filter { PDFFileToolsSupport.isPDFOrConvertibleToPDF(extension: $0.pathExtension) }
        guard !eligible.isEmpty else {
            let err = simpleError(isKo ? "PDF로 열거나 변환할 수 있는 파일이 없습니다." : "No PDF or PDF-convertible files were provided.")
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        // Check busy & manual-install state BEFORE both fast-path and slow-path so an incoming drop never
        // races with an in-flight conversion or interrupts a manual engine installation.
        if state.isBusy || isInstallingEngine {
            let err = simpleError(isKo
                                  ? (isInstallingEngine ? "변환 엔진 설치가 진행 중입니다. 완료 후 다시 시도해 주세요." : "다른 PDF·파일 변환 작업이 진행 중입니다.")
                                  : (isInstallingEngine ? "A conversion engine installation is in progress. Please try again shortly." : "Another PDF or file conversion job is already running."))
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        // Fast-path when all dropped files are already PDFs (zero background conversion overhead).
        if eligible.allSatisfy({ $0.pathExtension.lowercased() == "pdf" }) {
            var ready: [PreparedPDFSource] = []
            for url in eligible {
                guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                    let msg = isKo ? "PDF를 읽을 수 없습니다: \(url.lastPathComponent)" : "Could not read PDF: \(url.lastPathComponent)"
                    let err = simpleError(msg)
                    DispatchQueue.main.async {
                        if !self.state.isBusy { self.state = .failed(msg) }
                        completion(.failure(err))
                    }
                    return
                }
                if doc.isLocked {
                    let msg = isKo ? "암호로 보호된 PDF입니다: \(url.lastPathComponent)" : "PDF is password-protected: \(url.lastPathComponent)"
                    let err = simpleError(msg)
                    DispatchQueue.main.async {
                        if !self.state.isBusy { self.state = .failed(msg) }
                        completion(.failure(err))
                    }
                    return
                }
                ready.append(PreparedPDFSource(originalURL: url, pdfURL: url, pageCount: doc.pageCount))
            }
            DispatchQueue.main.async { completion(.success(ready)) }
            return
        }

        let initialEngines = DocumentEngineAvailability.detect()
        if Thread.isMainThread {
            documentEngines = initialEngines
        } else {
            DispatchQueue.main.async { self.documentEngines = initialEngines }
        }

        beginJob(isKo ? "PDF로 변환해 불러오는 중…" : "Converting files to PDF…") { [weak self] gen in
            guard let self else { return }
            var enginesSnapshot = initialEngines
            let cancelError = self.simpleError(isKo ? "작업이 취소되었습니다." : "Operation cancelled.")
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: self.importStagingDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                self.fail(error.localizedDescription, gen: gen)
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }

            var prepared: [PreparedPDFSource] = []
            var createdStagingFiles: [URL] = []
            func cleanupCreatedStaging() {
                for url in createdStagingFiles {
                    try? fm.removeItem(at: url)
                }
            }

            for (idx, src) in eligible.enumerated() {
                if self.isStale(gen) {
                    cleanupCreatedStaging()
                    DispatchQueue.main.async { completion(.failure(cancelError)) }
                    return
                }
                do {
                    let staged = try self.ensurePDFInputSync(
                        src: src,
                        stagingDir: self.importStagingDirectory,
                        engines: &enginesSnapshot,
                        gen: gen
                    )
                    if staged.wasConverted {
                        createdStagingFiles.append(staged.pdfURL)
                    }
                    prepared.append(staged)
                    self.updateProgress(Double(idx + 1) / Double(eligible.count), gen: gen)
                } catch {
                    cleanupCreatedStaging()
                    if self.isStale(gen) {
                        DispatchQueue.main.async { completion(.failure(cancelError)) }
                        return
                    }
                    let msg = "\(src.lastPathComponent): \(error.localizedDescription)"
                    self.fail(msg, gen: gen)
                    DispatchQueue.main.async { completion(.failure(self.simpleError(msg))) }
                    return
                }
            }
            if self.isStale(gen) {
                cleanupCreatedStaging()
                DispatchQueue.main.async { completion(.failure(cancelError)) }
                return
            }
            DispatchQueue.main.async {
                guard !self.isStale(gen) else {
                    cleanupCreatedStaging()
                    completion(.failure(cancelError))
                    return
                }
                self.state = .idle
                completion(.success(prepared))
            }
        }
    }

    private func ensurePDFInputSync(
        src: URL,
        stagingDir: URL,
        engines: inout DocumentEngineAvailability,
        gen: UInt64
    ) throws -> PreparedPDFSource {
        let isKo = L10n.shared.language == .ko
        let ext = src.pathExtension.lowercased()
        if ext == "pdf" {
            guard let doc = PDFDocument(url: src), doc.pageCount > 0 else {
                throw simpleError(isKo ? "PDF를 읽을 수 없습니다." : "Could not read PDF.")
            }
            if doc.isLocked {
                throw simpleError(isKo ? "암호로 보호된 PDF입니다." : "PDF is password-protected.")
            }
            return PreparedPDFSource(originalURL: src, pdfURL: src, pageCount: doc.pageCount)
        }
        guard let category = PDFFileToolsSupport.detectCategory(forExtension: ext) else {
            throw simpleError(isKo ? "PDF로 변환할 수 없는 형식입니다." : "File format cannot be converted to PDF.")
        }
        let stem = src.deletingPathExtension().lastPathComponent
        let dest = PDFFileToolsSupport.uniqueOutputURL(
            in: stagingDir,
            stem: "\(stem)-\(UUID().uuidString.prefix(6))",
            ext: "pdf"
        )
        var cleanupCandidate: URL? = dest
        defer {
            if let leftover = cleanupCandidate {
                try? FileManager.default.removeItem(at: leftover)
            }
        }
        let finalPDFURL: URL
        switch category {
        case .image:
            try convertImage(src: src, dest: dest, target: .pdf, quality: 0.92)
            finalPDFURL = dest
        case .document:
            let res = try convertDocument(src: src, dest: dest, target: .pdf, engines: &engines, gen: gen)
            finalPDFURL = URL(fileURLWithPath: res.outputPath)
            if finalPDFURL.standardizedFileURL != dest.standardizedFileURL {
                try? FileManager.default.removeItem(at: dest)
                cleanupCandidate = finalPDFURL
            }
        case .data, .audioVideo:
            throw simpleError(isKo ? "PDF로 변환할 수 없는 형식입니다." : "File format cannot be converted to PDF.")
        }
        guard let doc = PDFDocument(url: finalPDFURL), doc.pageCount > 0 else {
            throw simpleError(isKo ? "변환된 PDF에 유효한 페이지가 없습니다." : "Converted PDF has no valid pages.")
        }
        cleanupCandidate = nil
        return PreparedPDFSource(originalURL: src, pdfURL: finalPDFURL, pageCount: doc.pageCount)
    }

    // MARK: - PDF Merge (Supports PDF + Any PDF-Convertible Document or Image)

    func mergePDFs(urls: [URL], outputURL: URL? = nil) {
        let isKo = L10n.shared.language == .ko
        guard urls.count >= 2 else {
            state = .failed(isKo ? "합칠 파일을 2개 이상 선택해 주세요." : "Select at least 2 files to merge.")
            return
        }
        if state.isBusy || isInstallingEngine {
            return
        }
        let initialEngines = DocumentEngineAvailability.detect()
        if Thread.isMainThread {
            documentEngines = initialEngines
        } else {
            DispatchQueue.main.async { self.documentEngines = initialEngines }
        }
        beginJob(isKo ? "PDF 합치는 중…" : "Merging into PDF…") { [weak self] gen in
            guard let self else { return }
            var enginesSnapshot = initialEngines
            let fm = FileManager.default
            let mergeTempDir = fm.temporaryDirectory
                .appendingPathComponent("macsuite-pdf-merge-\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: mergeTempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: mergeTempDir) }

            let merged = PDFDocument()
            var insertIndex = 0
            for (fileIdx, url) in urls.enumerated() {
                if self.isStale(gen) { return }
                let prepared: PreparedPDFSource
                do {
                    prepared = try self.ensurePDFInputSync(
                        src: url,
                        stagingDir: mergeTempDir,
                        engines: &enginesSnapshot,
                        gen: gen
                    )
                } catch {
                    if self.isStale(gen) { return }
                    self.fail("\(url.lastPathComponent): \(error.localizedDescription)", gen: gen)
                    return
                }
                guard let doc = PDFDocument(url: prepared.pdfURL), doc.pageCount > 0 else {
                    self.fail(isKo
                              ? "PDF를 읽을 수 없습니다: \(url.lastPathComponent)"
                              : "Could not read PDF: \(url.lastPathComponent)", gen: gen)
                    return
                }
                for pageIdx in 0..<doc.pageCount {
                    if let rawPage = doc.page(at: pageIdx), let page = rawPage.copy() as? PDFPage {
                        merged.insert(page, at: insertIndex)
                        insertIndex += 1
                    }
                }
                self.updateProgress(Double(fileIdx + 1) / Double(urls.count), gen: gen)
            }
            if self.isStale(gen) { return }

            let outDir = self.resolvedOutputDirectory(forSource: urls[0])
            let target = outputURL ?? PDFFileToolsSupport.uniqueOutputURL(
                in: outDir,
                stem: "\(urls[0].deletingPathExtension().lastPathComponent)_merged",
                ext: "pdf"
            )
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard merged.write(to: target) else {
                self.fail(isKo ? "병합된 PDF 저장에 실패했습니다." : "Failed to write merged PDF.", gen: gen)
                return
            }
            let summary = isKo
                ? "\(urls.count)개 파일 PDF 병합 완료 (총 \(merged.pageCount)쪽)"
                : "Merged \(urls.count) files into PDF (\(merged.pageCount) pages)"
            self.finish(summary: summary, paths: [target.path], gen: gen)
        }
    }

    // MARK: - PDF Split / Extract / Delete / Rotate

    func runPDFEdit(url: URL,
                    operation: PDFEditOperation,
                    pageRangeSpec: String,
                    splitEvery: Int,
                    rotateDegrees: Int,
                    originURL: URL? = nil) {
        beginJob(L10n.shared.language == .ko ? "PDF 편집 중…" : "Editing PDF…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                self.fail(L10n.shared.language == .ko ? "PDF를 읽을 수 없습니다." : "Could not open PDF file.", gen: gen)
                return
            }
            let total = doc.pageCount
            let effectiveOrigin = originURL ?? url
            let stem = effectiveOrigin.deletingPathExtension().lastPathComponent
            let outDir = self.resolvedOutputDirectory(forSource: effectiveOrigin)

            switch operation {
            case .extract:
                guard let indices = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: total) else {
                    self.fail(self.invalidRangeMessage(total: total), gen: gen)
                    return
                }
                let outDoc = PDFDocument()
                for (i, pageIdx) in indices.enumerated() {
                    if self.isStale(gen) { return }
                    if let page = doc.page(at: pageIdx) {
                        outDoc.insert(page, at: i)
                    }
                    self.updateProgress(Double(i + 1) / Double(max(1, indices.count)), gen: gen)
                }
                if self.isStale(gen) { return }
                let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_extracted", ext: "pdf")
                guard outDoc.write(to: target) else {
                    self.fail("Failed to save extracted PDF.", gen: gen)
                    return
                }
                let msg = L10n.shared.language == .ko
                    ? "\(indices.count)쪽 추출 완료"
                    : "Extracted \(indices.count) pages"
                self.finish(summary: msg, paths: [target.path], gen: gen)

            case .splitEvery:
                let n = max(1, splitEvery)
                let chunks = PDFFileToolsSupport.splitChunks(totalPages: total, every: n)
                var paths: [String] = []
                for (idx, range) in chunks.enumerated() {
                    if self.isStale(gen) { return }
                    let part = PDFDocument()
                    for (offset, pageIdx) in range.enumerated() {
                        if let page = doc.page(at: pageIdx) {
                            part.insert(page, at: offset)
                        }
                    }
                    let label = range.lowerBound == range.upperBound
                        ? "p\(range.lowerBound + 1)"
                        : "p\(range.lowerBound + 1)-\(range.upperBound + 1)"
                    let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_\(label)", ext: "pdf")
                    guard part.write(to: target) else {
                        self.fail("Failed to save split PDF chunk \(idx + 1).", gen: gen)
                        return
                    }
                    paths.append(target.path)
                    self.updateProgress(Double(idx + 1) / Double(chunks.count), gen: gen)
                }
                let msg = L10n.shared.language == .ko
                    ? "\(paths.count)개 PDF 파일로 분할 완료"
                    : "Split into \(paths.count) PDF files"
                self.finish(summary: msg, paths: paths, gen: gen)

            case .delete:
                guard !pageRangeSpec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let toDelete = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: total) else {
                    self.fail(self.invalidRangeMessage(total: total), gen: gen)
                    return
                }
                let kept = PDFFileToolsSupport.remainingPages(totalPages: total, deleting: Set(toDelete))
                guard !kept.isEmpty else {
                    self.fail(L10n.shared.language == .ko ? "모든 페이지를 삭제할 수 없습니다." : "Cannot delete every page of the PDF.", gen: gen)
                    return
                }
                let outDoc = PDFDocument()
                for (i, pageIdx) in kept.enumerated() {
                    if self.isStale(gen) { return }
                    if let page = doc.page(at: pageIdx) {
                        outDoc.insert(page, at: i)
                    }
                    self.updateProgress(Double(i + 1) / Double(max(1, kept.count)), gen: gen)
                }
                if self.isStale(gen) { return }
                let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_edited", ext: "pdf")
                guard outDoc.write(to: target) else {
                    self.fail("Failed to save edited PDF.", gen: gen)
                    return
                }
                let msg = L10n.shared.language == .ko
                    ? "\(toDelete.count)쪽 삭제 완료 (남은 페이지 \(kept.count)쪽)"
                    : "Deleted \(toDelete.count) pages (\(kept.count) remaining)"
                self.finish(summary: msg, paths: [target.path], gen: gen)

            case .rotate:
                guard let indices = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: total) else {
                    self.fail(self.invalidRangeMessage(total: total), gen: gen)
                    return
                }
                let rotateSet = Set(indices)
                let outDoc = PDFDocument()
                for pageIdx in 0..<total {
                    if self.isStale(gen) { return }
                    guard let page = doc.page(at: pageIdx) else { continue }
                    if rotateSet.contains(pageIdx) {
                        page.rotation = (page.rotation + rotateDegrees) % 360
                    }
                    outDoc.insert(page, at: outDoc.pageCount)
                    self.updateProgress(Double(pageIdx + 1) / Double(max(1, total)), gen: gen)
                }
                if self.isStale(gen) { return }
                let target = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: "\(stem)_rotated", ext: "pdf")
                guard outDoc.write(to: target) else {
                    self.fail("Failed to save rotated PDF.", gen: gen)
                    return
                }
                let msg = L10n.shared.language == .ko
                    ? "\(rotateSet.count)쪽을 \(rotateDegrees)° 회전 완료"
                    : "Rotated \(rotateSet.count) pages by \(rotateDegrees)°"
                self.finish(summary: msg, paths: [target.path], gen: gen)
            }
        }
    }

    // MARK: - PDF ↔ Images

    func exportPDFToImages(url: URL,
                           pageRangeSpec: String,
                           format: PDFExportImageFormat,
                           dpi: Int,
                           originURL: URL? = nil) {
        beginJob(L10n.shared.language == .ko ? "PDF를 이미지로 변환 중…" : "Exporting PDF pages…") { [weak self] gen in
            guard let self, !self.isStale(gen) else { return }
            guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                self.fail(L10n.shared.language == .ko ? "PDF를 읽을 수 없습니다." : "Could not open PDF.", gen: gen)
                return
            }
            guard let indices = PDFFileToolsSupport.parsePageRanges(pageRangeSpec, totalPages: doc.pageCount) else {
                self.fail(self.invalidRangeMessage(total: doc.pageCount), gen: gen)
                return
            }
            let requestedScale = CGFloat(max(72, min(dpi, 300))) / 72.0
            let maxPixelDimension: CGFloat = 4096
            let effectiveOrigin = originURL ?? url
            let outDir = self.resolvedOutputDirectory(forSource: effectiveOrigin)
            let stem = effectiveOrigin.deletingPathExtension().lastPathComponent
            let utType: CFString = (format == .png ? UTType.png.identifier : UTType.jpeg.identifier) as CFString
            var paths: [String] = []

            for (i, pageIdx) in indices.enumerated() {
                if self.isStale(gen) { return }
                guard let page = doc.page(at: pageIdx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                let longest = max(bounds.width, bounds.height, 1)
                let scale = min(requestedScale, maxPixelDimension / longest)
                let width = max(1, Int((bounds.width * scale).rounded()))
                let height = max(1, Int((bounds.height * scale).rounded()))
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                guard let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { continue }

                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: ctx)

                guard let cgImg = ctx.makeImage() else { continue }
                let target = PDFFileToolsSupport.uniqueOutputURL(
                    in: outDir,
                    stem: "\(stem)_p\(pageIdx + 1)",
                    ext: format.fileExtension
                )
                guard let dest = CGImageDestinationCreateWithURL(target as CFURL, utType, 1, nil) else { continue }
                let opts: CFDictionary = (format == .jpeg
                    ? [kCGImageDestinationLossyCompressionQuality: 0.9]
                    : [:]) as CFDictionary
                CGImageDestinationAddImage(dest, cgImg, opts)
                if CGImageDestinationFinalize(dest) {
                    paths.append(target.path)
                }
                self.updateProgress(Double(i + 1) / Double(indices.count), gen: gen)
            }

            guard !self.isStale(gen) else { return }
            guard !paths.isEmpty else {
                self.fail(L10n.shared.language == .ko ? "이미지 내보내기에 실패했습니다." : "Failed to export images.", gen: gen)
                return
            }
            let msg = L10n.shared.language == .ko
                ? "\(paths.count)쪽을 \(format.label) 이미지로 저장 완료"
                : "Exported \(paths.count) pages as \(format.label)"
            self.finish(summary: msg, paths: paths, gen: gen)
        }
    }

    func createPDFFromImages(urls: [URL]) {
        guard !urls.isEmpty else { return }
        beginJob(L10n.shared.language == .ko ? "이미지를 PDF로 합치는 중…" : "Building PDF from images…") { [weak self] gen in
            guard let self else { return }
            let outDoc = PDFDocument()
            for (idx, url) in urls.enumerated() {
                if self.isStale(gen) { return }
                guard let img = NSImage(contentsOf: url),
                      let page = PDFPage(image: img) else {
                    self.fail(L10n.shared.language == .ko
                              ? "이미지를 읽을 수 없습니다: \(url.lastPathComponent)"
                              : "Could not read image: \(url.lastPathComponent)", gen: gen)
                    return
                }
                outDoc.insert(page, at: outDoc.pageCount)
                self.updateProgress(Double(idx + 1) / Double(urls.count), gen: gen)
            }
            if self.isStale(gen) { return }
            let outDir = self.resolvedOutputDirectory(forSource: urls[0])
            let target = PDFFileToolsSupport.uniqueOutputURL(
                in: outDir,
                stem: "\(urls[0].deletingPathExtension().lastPathComponent)_images",
                ext: "pdf"
            )
            guard outDoc.write(to: target) else {
                self.fail("Failed to write PDF.", gen: gen)
                return
            }
            let msg = L10n.shared.language == .ko
                ? "이미지 \(urls.count)장을 PDF로 합치기 완료"
                : "Combined \(urls.count) images into PDF"
            self.finish(summary: msg, paths: [target.path], gen: gen)
        }
    }

    // MARK: - Universal File Converter

    func convertFiles(urls: [URL],
                      targetFormat: FileConversionFormat,
                      imageQuality: Double = 0.88,
                      outputDirectoryOverride: URL? = nil,
                      preferSourceFolder: Bool = false,
                      onComplete: ((PDFFileToolsConvertOutcome) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        if state.isBusy || isInstallingEngine {
            let msg = L10n.shared.language == .ko
                ? (isInstallingEngine ? "변환 엔진 설치가 진행 중입니다. 완료 후 다시 시도해 주세요." : "다른 PDF·파일 변환 작업이 진행 중입니다.")
                : (isInstallingEngine ? "A conversion engine installation is in progress. Please try again shortly." : "Another PDF or file conversion job is already running.")
            onComplete?(.failure(msg))
            return
        }
        refreshTools()
        if targetFormat.requiresFFmpeg && ffmpegPath == nil {
            let msg = L10n.shared.language == .ko
                ? "영상·음성 변환에는 ffmpeg가 필요합니다. 터미널에서 `brew install ffmpeg` 실행 후 다시 시도해 주세요."
                : "Audio/video conversion requires ffmpeg (`brew install ffmpeg`)."
            state = .failed(msg)
            onComplete?(.failure(msg))
            return
        }
        let initialEngines = DocumentEngineAvailability.detect()
        if Thread.isMainThread {
            documentEngines = initialEngines
        } else {
            DispatchQueue.main.async { self.documentEngines = initialEngines }
        }
        beginJob(L10n.shared.language == .ko ? "파일 변환 중…" : "Converting files…") { [weak self] gen in
            guard let self else { return }
            var enginesSnapshot = initialEngines
            var outputs: [String] = []
            var usedEngines: [String] = []

            for (idx, src) in urls.enumerated() {
                if self.isStale(gen) { return }
                let ext = src.pathExtension.lowercased()
                guard let category = PDFFileToolsSupport.detectCategory(forExtension: ext) else {
                    let msg = "Unsupported source file: \(src.lastPathComponent)"
                    self.fail(msg, gen: gen)
                    DispatchQueue.main.async { onComplete?(.failure(msg)) }
                    return
                }
                let outDir = self.resolvedOutputDirectory(
                    forSource: src,
                    override: outputDirectoryOverride,
                    preferSourceOverCustom: preferSourceFolder
                )
                let dest = PDFFileToolsSupport.uniqueOutputURL(
                    in: outDir,
                    stem: src.deletingPathExtension().lastPathComponent,
                    ext: targetFormat.fileExtension
                )
                do {
                    var finalOutputPath = dest.path
                    switch category {
                    case .image:
                        try self.convertImage(src: src, dest: dest, target: targetFormat, quality: imageQuality)
                    case .document:
                        let result = try self.convertDocument(
                            src: src,
                            dest: dest,
                            target: targetFormat,
                            engines: &enginesSnapshot,
                            gen: gen
                        )
                        finalOutputPath = result.outputPath
                        if !usedEngines.contains(result.engineSummary) {
                            usedEngines.append(result.engineSummary)
                        }
                    case .data:
                        try self.convertData(src: src, dest: dest, target: targetFormat)
                    case .audioVideo:
                        try self.convertMedia(src: src, dest: dest, target: targetFormat, gen: gen)
                    }
                    if self.isStale(gen) { return }
                    outputs.append(finalOutputPath)
                    self.updateProgress(Double(idx + 1) / Double(urls.count), gen: gen)
                } catch {
                    if self.isStale(gen) { return }
                    let msg = "\(src.lastPathComponent): \(error.localizedDescription)"
                    self.fail(msg, gen: gen)
                    DispatchQueue.main.async { onComplete?(.failure(msg)) }
                    return
                }
            }

            let engineSuffix = usedEngines.isEmpty ? "" : " (\(usedEngines.joined(separator: ", ")))"
            let msg = L10n.shared.language == .ko
                ? "\(outputs.count)개 파일을 \(targetFormat.displayLabel) 형식으로 변환 완료\(engineSuffix)"
                : "Converted \(outputs.count) file(s) to \(targetFormat.displayLabel)\(engineSuffix)"
            self.finish(summary: msg, paths: outputs, gen: gen)
            let finalOutputs = outputs
            DispatchQueue.main.async { onComplete?(.success(finalOutputs)) }
        }
    }

    // MARK: - Converters

    private func convertImage(src: URL, dest: URL, target: FileConversionFormat, quality: Double) throws {
        if target == .pdf {
            guard let image = NSImage(contentsOf: src),
                  let page = PDFPage(image: image) else {
                throw simpleError("Could not decode image")
            }
            let doc = PDFDocument()
            doc.insert(page, at: 0)
            guard doc.write(to: dest) else { throw simpleError("Could not save PDF") }
            return
        }

        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw simpleError("Could not decode image")
        }
        let utType: UTType
        switch target {
        case .png: utType = .png
        case .jpeg: utType = .jpeg
        case .heic: utType = .heic
        case .tiff: utType = .tiff
        case .bmp: utType = .bmp
        default: throw simpleError("Unsupported image target \(target.rawValue)")
        }
        guard let destination = CGImageDestinationCreateWithURL(dest as CFURL, utType.identifier as CFString, 1, nil) else {
            throw simpleError("Could not create image destination")
        }
        var properties: [CFString: Any] = [:]
        if target == .jpeg || target == .heic {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.3), 1.0)
        }
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw simpleError("Image encoding failed")
        }
    }

    private func convertDocument(
        src: URL,
        dest: URL,
        target: FileConversionFormat,
        engines: inout DocumentEngineAvailability,
        gen: UInt64
    ) throws -> (outputPath: String, engineSummary: String) {
        let isKo = L10n.shared.language == .ko
        // Auto-install any missing print-exact engine (rhwp / LibreOffice / pdf2docx) on first use
        // so documents always preserve print layout, tables, and selectable text.
        try ensureRequiredEnginesForDocumentSync(src: src, target: target, engines: &engines, gen: gen)
        let activeEngines = engines

        let route = DocumentConversionRouter.planRoute(
            sourceExtension: src.pathExtension,
            target: target,
            engines: activeEngines
        )
        guard route.isSupported else {
            throw simpleError(route.unsupportedMessage(isKo: isKo) ?? "Unsupported document conversion.")
        }

        let fm = FileManager.default
        let jobWorkDir = fm.temporaryDirectory
            .appendingPathComponent("macsuite-docconv-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: jobWorkDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: jobWorkDir) }

        let title = src.deletingPathExtension().lastPathComponent
        var currentInput = src
        var stagedAssetsDir: URL?
        var effectiveEngineSummary = route.engineSummary

        let runSteps: ([DocumentConversionStep], String) throws -> URL = { steps, runPrefix in
            var stepInput = src
            for (stepIdx, step) in steps.enumerated() {
                if self.isStale(gen) { throw self.simpleError("Cancelled") }
                let isFinalStep = (stepIdx == steps.count - 1)
                let stepDir = jobWorkDir.appendingPathComponent("\(runPrefix)-step-\(stepIdx)", isDirectory: true)
                try fm.createDirectory(at: stepDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

                let stepExt = self.expectedExtension(for: step, finalTarget: target, fallback: stepInput.pathExtension)
                let stepOutput = stepDir.appendingPathComponent(
                    isFinalStep ? "final.\(stepExt)" : "intermediate.\(stepExt)",
                    isDirectory: false
                )

                try self.executeConversionStep(
                    step,
                    input: stepInput,
                    output: stepOutput,
                    stepDir: stepDir,
                    title: title,
                    stagedAssetsDir: &stagedAssetsDir,
                    engines: activeEngines,
                    gen: gen
                )
                stepInput = stepOutput
            }
            guard fm.fileExists(atPath: stepInput.path) else {
                throw self.simpleError(L10n.shared.language == .ko
                                       ? "변환 엔진이 출력 파일을 생성하지 못했습니다."
                                       : "Conversion engine did not produce an output file.")
            }
            if target == .pdf {
                guard let parsed = PDFDocument(url: stepInput), parsed.pageCount > 0 else {
                    throw self.simpleError(L10n.shared.language == .ko
                                           ? "생성된 PDF가 비어 있거나 손상되었습니다."
                                           : "Generated PDF is empty or unreadable.")
                }
            }
            return stepInput
        }

        updateStatus(
            isKo
                ? "\(src.lastPathComponent) → \(target.displayLabel) 변환 중 (\(route.engineSummary))…"
                : "Converting \(src.lastPathComponent) to \(target.displayLabel) (\(route.engineSummary))…",
            progress: nil,
            gen: gen
        )

        do {
            currentInput = try runSteps(route.steps, "primary")
        } catch {
            if isStale(gen) { throw error }
            // Print-exact fallbacks ONLY for HWP/HWPX → PDF:
            // 1. rhwp direct PDF backend (still full print layout, tables & selectable text)
            // 2. LibreOffice + H2Orestart (if installed)
            // Never silently degrade to stripped plain-text HTML.
            let lowerExt = src.pathExtension.lowercased()
            if (lowerExt == "hwp" || lowerExt == "hwpx") && target == .pdf {
                var fallbackResult: (URL, String)?
                if route.primaryEngine == .rhwp && activeEngines.hasRhwp && !isStale(gen) {
                    if let directOut = try? runSteps([.rhwpExportPDFDirect], "fallback-rhwp-direct") {
                        fallbackResult = (directOut, "rhwp (direct)")
                    }
                }
                if fallbackResult == nil && route.primaryEngine != .libreOffice
                    && activeEngines.hasLibreOffice && activeEngines.hasLibreOfficeH2Orestart && !isStale(gen) {
                    if let loOut = try? runSteps([.libreOfficeConvert(targetFilter: "pdf", inFilter: nil)], "fallback-lo") {
                        fallbackResult = (loOut, "LibreOffice (H2Orestart)")
                    }
                }
                if let (fbURL, fbEngine) = fallbackResult {
                    currentInput = fbURL
                    effectiveEngineSummary = fbEngine
                } else {
                    throw error
                }
            } else {
                throw error
            }
        }

        // Publish staged final output atomically via RENAME_EXCL under processLock so cancel()
        // never leaves partial files and concurrent files at `dest` are never overwritten.
        var publishedURL: URL?
        var publishError: Error?
        processLock.withLock {
            guard jobGeneration == gen else { return }
            let outDir = dest.deletingLastPathComponent()
            let stem = dest.deletingPathExtension().lastPathComponent
            let ext = dest.pathExtension
            if let committed = Self.commitAtomicallyExclusive(
                from: currentInput,
                into: outDir,
                preferredBaseName: stem,
                fileExtension: ext.isEmpty ? nil : ext,
                alreadySanitized: true
            ) {
                publishedURL = committed.url
            } else {
                // Cross-volume fallback (e.g. /tmp -> external/different APFS volume): copy to unique non-existing path.
                let freshDest = PDFFileToolsSupport.uniqueOutputURL(in: outDir, stem: stem, ext: ext)
                do {
                    try fm.copyItem(at: currentInput, to: freshDest)
                    publishedURL = freshDest
                } catch {
                    publishError = error
                }
            }
            if publishedURL != nil, let assets = stagedAssetsDir, fm.fileExists(atPath: assets.path) {
                let destAssets = outDir.appendingPathComponent("_assets", isDirectory: true)
                try? fm.createDirectory(at: destAssets, withIntermediateDirectories: true)
                if let entries = try? fm.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil) {
                    for entry in entries {
                        let targetEntry = destAssets.appendingPathComponent(entry.lastPathComponent)
                        if !fm.fileExists(atPath: targetEntry.path) {
                            try? fm.copyItem(at: entry, to: targetEntry)
                        }
                    }
                }
            }
        }
        if let publishError { throw publishError }
        guard let publishedURL else { throw simpleError("Cancelled") }

        return (publishedURL.path, effectiveEngineSummary)
    }

    private func expectedExtension(
        for step: DocumentConversionStep,
        finalTarget: FileConversionFormat,
        fallback: String
    ) -> String {
        switch step {
        case .directCopy: return finalTarget.fileExtension
        case .rhwpExportPDF, .rhwpExportPDFDirect, .webKitHTMLToPDF: return "pdf"
        case .rhwpExportHWPX: return "hwpx"
        case .rhwpConvertToHWP: return "hwp"
        case .rhwpExportMarkdown, .markitdownConvert, .builtInHTMLToMarkdown: return "md"
        case .rhwpExportText, .pdftotextLayout: return "txt"
        case .rhwpImportPDF(let fmt): return fmt.fileExtension
        case .libreOfficeConvert(let filter, _): return filter
        case .pandocConvert(_, let toFormat, _, _):
            if toFormat == "gfm" { return "md" }
            if toFormat == "html5" { return "html" }
            if toFormat == "plain" { return "txt" }
            return toFormat
        case .pdf2docxConvert: return "docx"
        case .builtInMarkdownToHTML, .builtInPlainTextToHTML: return "html"
        case .builtInHWPExtract(let fmt), .builtInPDFStructuredExtract(let fmt): return fmt.fileExtension
        case .textutilConvert(let fmt): return fmt
        }
    }

    private func executeConversionStep(
        _ step: DocumentConversionStep,
        input: URL,
        output: URL,
        stepDir: URL,
        title: String,
        stagedAssetsDir: inout URL?,
        engines: DocumentEngineAvailability,
        gen: UInt64
    ) throws {
        let fm = FileManager.default
        switch step {
        case .directCopy:
            if fm.fileExists(atPath: output.path) { try? fm.removeItem(at: output) }
            try fm.copyItem(at: input, to: output)

        case .rhwpExportPDF:
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: [
                    "export-pdf",
                    input.path,
                    "-o", output.path,
                    "--profile", "print",
                    "--fallback-sans", "Apple SD Gothic Neo",
                    "--fallback-serif", "AppleMyungjo",
                ],
                gen: gen
            )

        case .rhwpExportPDFDirect:
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: [
                    "export-pdf",
                    input.path,
                    "-o", output.path,
                    "--backend", "direct",
                    "--profile", "print",
                ],
                gen: gen
            )

        case .rhwpExportHWPX:
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: ["export-hwpx", input.path, output.path],
                gen: gen
            )

        case .rhwpConvertToHWP:
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: ["convert", input.path, output.path],
                gen: gen
            )

        case .rhwpExportMarkdown:
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            let mdOutDir = stepDir.appendingPathComponent("rhwp-md", isDirectory: true)
            try fm.createDirectory(at: mdOutDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: ["export-markdown", input.path, "-o", mdOutDir.path],
                gen: gen
            )
            // rhwp writes per-page `.md` files on multi-page documents; merge all in natural order.
            guard let mergedMD = try PDFFileToolsSupport.mergeNaturalSortedTextFiles(in: mdOutDir, fileExtension: "md") else {
                throw simpleError("rhwp Markdown output was not generated.")
            }
            try mergedMD.write(to: output, atomically: true, encoding: .utf8)
            // Keep sibling `_assets` beside the staged Markdown file (for Pandoc embedding and final publish).
            let producedAssets = mdOutDir.appendingPathComponent("_assets", isDirectory: true)
            if fm.fileExists(atPath: producedAssets.path) {
                let targetAssets = output.deletingLastPathComponent().appendingPathComponent("_assets", isDirectory: true)
                try? fm.removeItem(at: targetAssets)
                try? fm.moveItem(at: producedAssets, to: targetAssets)
                stagedAssetsDir = targetAssets
            }

        case .rhwpExportText:
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            let txtOutDir = stepDir.appendingPathComponent("rhwp-txt", isDirectory: true)
            try fm.createDirectory(at: txtOutDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: ["export-text", input.path, "-o", txtOutDir.path],
                gen: gen
            )
            guard let mergedTXT = try PDFFileToolsSupport.mergeNaturalSortedTextFiles(in: txtOutDir, fileExtension: "txt") else {
                throw simpleError("rhwp text output was not generated.")
            }
            try mergedTXT.write(to: output, atomically: true, encoding: .utf8)

        case .rhwpImportPDF(let fmt):
            guard let rhwp = engines.rhwpPath else {
                throw simpleError("rhwp engine is not installed.")
            }
            let stagedTarget = stepDir.appendingPathComponent("imported.\(fmt.fileExtension)")
            try runAllowlistedProcess(
                executable: rhwp,
                arguments: ["import-pdf", input.path, stagedTarget.path, "--layout", "editable"],
                gen: gen
            )
            guard fm.fileExists(atPath: stagedTarget.path) else {
                throw simpleError("rhwp PDF import did not produce an output file.")
            }
            if fm.fileExists(atPath: output.path) { try? fm.removeItem(at: output) }
            try fm.moveItem(at: stagedTarget, to: output)

        case .libreOfficeConvert(let targetFilter, let inFilter):
            try convertWithLibreOffice(
                src: input,
                dest: output,
                targetFilter: targetFilter,
                inFilter: inFilter,
                engines: engines,
                stepDir: stepDir,
                gen: gen
            )

        case .pandocConvert(let fromFormat, let toFormat, let standalone, let embedResources):
            guard let pandoc = engines.pandocPath else {
                throw simpleError("Pandoc is not installed.")
            }
            var args: [String] = []
            let inputDir = input.deletingLastPathComponent()
            if embedResources || fromFormat == "gfm" {
                args += ["--resource-path", inputDir.path]
            } else {
                args.append("--sandbox")
            }
            if let fromFormat {
                args += ["-f", fromFormat]
            }
            args += ["-t", toFormat]
            if standalone { args.append("-s") }
            if embedResources { args.append("--embed-resources") }
            if toFormat == "gfm" { args += ["--wrap=none"] }
            args += [input.path, "-o", output.path]
            try runAllowlistedProcess(
                executable: pandoc,
                arguments: args,
                workingDirectory: inputDir,
                gen: gen
            )

        case .pdf2docxConvert:
            guard let pdf2docx = engines.pdf2docxPath else {
                throw simpleError("pdf2docx is not installed.")
            }
            try runAllowlistedProcess(
                executable: pdf2docx,
                arguments: ["convert", input.path, output.path],
                gen: gen
            )

        case .markitdownConvert:
            guard let markitdown = engines.markitdownPath else {
                throw simpleError("markitdown is not installed.")
            }
            try runAllowlistedProcess(
                executable: markitdown,
                arguments: [input.path, "-o", output.path],
                gen: gen
            )

        case .pdftotextLayout:
            guard let pdftotext = engines.pdftotextPath else {
                throw simpleError("pdftotext is not installed.")
            }
            try runAllowlistedProcess(
                executable: pdftotext,
                arguments: ["-layout", input.path, output.path],
                gen: gen
            )

        case .webKitHTMLToPDF:
            let rawHTML = try String(contentsOf: input, encoding: .utf8)
            let printableHTML = DocumentConversionRouter.injectPrintCSSIfNeeded(into: rawHTML)
            // Only allow local file:// baseURL when input lives inside our private temp staging dir;
            // user-supplied standalone HTML files render under an opaque origin with file:// blocked.
            let stagedBaseDir: URL? = input.deletingLastPathComponent().standardizedFileURL.path
                .hasPrefix(stepDir.deletingLastPathComponent().standardizedFileURL.path)
                ? input.deletingLastPathComponent()
                : nil
            try renderHTMLToPaginatedA4PDF(
                html: printableHTML,
                baseDirectory: stagedBaseDir,
                dest: output,
                gen: gen
            )

        case .builtInMarkdownToHTML:
            let mdText = try String(contentsOf: input, encoding: .utf8)
            let html = PDFFileToolsSupport.markdownToHTML(mdText, title: title)
            try html.write(to: output, atomically: true, encoding: .utf8)

        case .builtInHTMLToMarkdown:
            let htmlText = try String(contentsOf: input, encoding: .utf8)
            let md = PDFFileToolsSupport.htmlToMarkdown(htmlText)
            try md.write(to: output, atomically: true, encoding: .utf8)

        case .builtInHWPExtract(let fmt):
            let rawData = try Data(contentsOf: input)
            do {
                let extracted = try HWPDocumentSupport.extract(from: rawData, title: title)
                switch fmt {
                case .html:
                    try extracted.safeHTML().write(to: output, atomically: true, encoding: .utf8)
                case .md:
                    try extracted.markdown().write(to: output, atomically: true, encoding: .utf8)
                case .txt:
                    try extracted.plainText().write(to: output, atomically: true, encoding: .utf8)
                default:
                    throw simpleError("Unsupported built-in HWP extract target \(fmt.rawValue)")
                }
            } catch HWPDocumentSupport.HWPError.legacyHWP97 {
                let targetFilter = fmt == .md ? "txt" : fmt.rawValue
                try convertWithLibreOffice(
                    src: input,
                    dest: output,
                    targetFilter: targetFilter,
                    inFilter: nil,
                    engines: engines,
                    stepDir: stepDir,
                    gen: gen
                )
            }

        case .builtInPDFStructuredExtract(let fmt):
            guard let doc = PDFDocument(url: input), doc.pageCount > 0 else {
                throw simpleError(L10n.shared.language == .ko ? "PDF 파일을 읽을 수 없습니다." : "Could not open PDF.")
            }
            if doc.isLocked {
                throw simpleError(L10n.shared.language == .ko ? "암호로 보호된 PDF입니다." : "PDF is password-protected.")
            }
            var pageTexts: [String] = []
            pageTexts.reserveCapacity(doc.pageCount)
            for i in 0..<doc.pageCount {
                if isStale(gen) { throw simpleError("Cancelled") }
                let text = autoreleasepool { doc.page(at: i)?.string ?? "" }
                pageTexts.append(text)
            }
            switch fmt {
            case .txt:
                try (pageTexts.joined(separator: "\n\n") + "\n").write(to: output, atomically: true, encoding: .utf8)
            case .md:
                try PDFFileToolsSupport.structuredPDFToMarkdown(pages: pageTexts).write(to: output, atomically: true, encoding: .utf8)
            case .html:
                try PDFFileToolsSupport.structuredPDFToHTML(pages: pageTexts, title: title).write(to: output, atomically: true, encoding: .utf8)
            default:
                throw simpleError("Unsupported PDF extract target \(fmt.rawValue)")
            }

        case .builtInPlainTextToHTML:
            let plain = try String(contentsOf: input, encoding: .utf8)
            let html = PDFFileToolsSupport.plainTextToHTML(plain, title: title)
            try html.write(to: output, atomically: true, encoding: .utf8)

        case .textutilConvert(let format):
            try runAllowlistedProcess(
                executable: "/usr/bin/textutil",
                arguments: ["-convert", format, "-output", output.path, "--", input.path],
                gen: gen
            )
        }
    }

    private func convertWithLibreOffice(
        src: URL,
        dest: URL,
        targetFilter: String,
        inFilter: String?,
        engines: DocumentEngineAvailability,
        stepDir: URL,
        gen: UInt64
    ) throws {
        guard let soffice = engines.libreOfficePath else {
            throw simpleError(L10n.shared.language == .ko
                              ? "LibreOffice가 설치되어 있지 않습니다 (`brew install --cask libreoffice`)."
                              : "LibreOffice is not installed (`brew install --cask libreoffice`).")
        }
        let fm = FileManager.default
        let profileDir = stepDir.appendingPathComponent("lo-profile", isDirectory: true)
        let outDir = stepDir.appendingPathComponent("lo-out", isDirectory: true)
        try fm.createDirectory(at: profileDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        // If H2Orestart is installed in the user's LibreOffice profile and source is HWP/HWPX,
        // mirror `uno_packages` into the isolated profile so H2Orestart works with zero lock collisions.
        let srcExt = src.pathExtension.lowercased()
        if (srcExt == "hwp" || srcExt == "hwpx") && engines.hasLibreOfficeH2Orestart {
            let userUno = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support/LibreOffice/4/user/uno_packages", isDirectory: true)
            if fm.fileExists(atPath: userUno.path) {
                let stagedUser = profileDir.appendingPathComponent("user", isDirectory: true)
                try? fm.createDirectory(at: stagedUser, withIntermediateDirectories: true)
                try? fm.copyItem(at: userUno, to: stagedUser.appendingPathComponent("uno_packages", isDirectory: true))
            }
        }

        var args = [
            "-env:UserInstallation=\(profileDir.absoluteString)",
            "--headless",
            "--norestore",
            "--nodefault",
            "--nofirststartwizard",
        ]
        if let inFilter, !inFilter.isEmpty {
            args.append("--infilter=\(inFilter)")
        }
        args += [
            "--convert-to", targetFilter,
            "--outdir", outDir.path,
            src.path,
        ]
        try runAllowlistedProcess(executable: soffice, arguments: args, gen: gen)

        let expectedStem = src.deletingPathExtension().lastPathComponent
        let producedFiles = (try? fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)) ?? []
        let produced = producedFiles.first(where: {
            $0.deletingPathExtension().lastPathComponent == expectedStem && $0.pathExtension.lowercased() == targetFilter.lowercased()
        }) ?? producedFiles.first(where: {
            $0.pathExtension.lowercased() == targetFilter.lowercased()
        }) ?? producedFiles.first
        guard let produced else {
            throw simpleError(L10n.shared.language == .ko
                              ? "LibreOffice 변환 결과 파일을 찾지 못했습니다."
                              : "LibreOffice did not produce an output file.")
        }
        if fm.fileExists(atPath: dest.path) {
            try? fm.removeItem(at: dest)
        }
        try fm.moveItem(at: produced, to: dest)
    }

    /// Renders HTML into a real multi-page A4 PDF using offline, JS-disabled macOS WebKit
    /// (`WKWebView.printOperation`), preserving CSS tables, merged cells, headings, typography,
    /// and embedded images. Falls back cleanly to pure-Swift offline CoreText only if WebKit print fails.
    private func renderHTMLToPaginatedA4PDF(
        html: String,
        baseDirectory: URL?,
        dest: URL,
        gen: UInt64
    ) throws {
        if isStale(gen) { throw simpleError("Cancelled") }
        let sem = DispatchSemaphore(value: 0)
        let renderStateLock = NSLock()
        var renderSuccess = false
        let renderer = WebKitPaginatedPDFRenderer()

        let registered: Bool = processLock.withLock {
            guard jobGeneration == gen else { return false }
            activeWebKitRenderer = renderer
            return true
        }
        guard registered else { throw simpleError("Cancelled") }

        defer {
            processLock.withLock {
                if activeWebKitRenderer === renderer {
                    activeWebKitRenderer = nil
                }
            }
        }

        // Render WebKit to its own isolated path so that if it times out, the CoreText fallback
        // writing to `dest` can never race with a late-finishing NSPrintOperation.
        let webkitDest = dest.deletingLastPathComponent()
            .appendingPathComponent("webkit-\(UUID().uuidString.prefix(8)).pdf", isDirectory: false)

        DispatchQueue.main.async {
            if self.isStale(gen) {
                renderer.cancel()
                sem.signal()
                return
            }
            renderer.render(html: html, baseDirectory: baseDirectory, to: webkitDest) { ok in
                renderStateLock.withLock { renderSuccess = ok }
                sem.signal()
            }
        }

        let waitResult = sem.wait(timeout: .now() + 30)
        if waitResult == .timedOut {
            DispatchQueue.main.async { renderer.cancel() }
            // Wait briefly for main-thread teardown before proceeding.
            _ = sem.wait(timeout: .now() + 1)
        }
        if isStale(gen) { throw simpleError("Cancelled") }

        let didRenderOK = renderStateLock.withLock { renderSuccess }
        let fm = FileManager.default
        if didRenderOK, fm.fileExists(atPath: webkitDest.path),
           let size = (try? fm.attributesOfItem(atPath: webkitDest.path)[.size] as? NSNumber)?.int64Value,
           size > 64,
           let parsed = PDFDocument(url: webkitDest), parsed.pageCount > 0 {
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: webkitDest, to: dest)
            return
        }
        try? fm.removeItem(at: webkitDest)

        // Pure-Swift offline fallback (never calls NSAttributedString HTML importer on background thread).
        let fallbackText = PDFFileToolsSupport.htmlToMarkdown(html)
        let bodyFont = NSFont(name: "AppleSDGothicNeo-Regular", size: 11) ?? NSFont.systemFont(ofSize: 11)
        let paraStyle = NSMutableParagraphStyle()
        paraStyle.lineSpacing = 3
        let attributed = NSAttributedString(
            string: fallbackText,
            attributes: [
                .font: bodyFont,
                .foregroundColor: NSColor.black,
                .paragraphStyle: paraStyle,
            ]
        )
        try writeAttributedStringToA4PDF(attributed, dest: dest)
    }

    /// Paginates an `NSAttributedString` cleanly across A4 pages via CoreText (`CTFramesetter`).
    /// Runs safely on any background thread with zero print panels.
    private func writeAttributedStringToA4PDF(_ attributed: NSAttributedString, dest: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 595.28, height: 841.89) // A4 points
        let margin: CGFloat = 48
        let contentRect = mediaBox.insetBy(dx: margin, dy: margin)
        guard let ctx = CGContext(dest as CFURL, mediaBox: &mediaBox, nil) else {
            throw simpleError("Could not create PDF context")
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let totalLength = attributed.length
        var currentIndex = 0

        if totalLength == 0 {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
            ctx.closePDF()
            return
        }

        while currentIndex < totalLength {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)

            let path = CGMutablePath()
            path.addRect(contentRect)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
            CTFrameDraw(frame, ctx)

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()
            if visibleRange.length <= 0 {
                break
            }
            currentIndex += visibleRange.length
        }
        ctx.closePDF()
    }

    private func convertData(src: URL, dest: URL, target: FileConversionFormat) throws {
        let ext = src.pathExtension.lowercased()
        let rawData = try Data(contentsOf: src)

        if ext == "plist" && target == .json {
            let obj = try PropertyListSerialization.propertyList(from: rawData, options: [], format: nil)
            guard JSONSerialization.isValidJSONObject(obj) else {
                throw simpleError("Property list contains non-JSON types (such as Date or Data)")
            }
            let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: dest, options: .atomic)
            return
        }

        if ext == "json" && target == .plist {
            let obj = try JSONSerialization.jsonObject(with: rawData)
            let out = try PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0)
            try out.write(to: dest, options: .atomic)
            return
        }

        if (ext == "csv" || ext == "tsv") && target == .json {
            let text = String(decoding: rawData, as: UTF8.self)
            let delim: Character = (ext == "tsv") ? "\t" : ","
            guard let json = PDFFileToolsSupport.delimitedToJSON(text, delimiter: delim) else {
                throw simpleError("Could not parse delimited data")
            }
            try json.write(to: dest, options: .atomic)
            return
        }

        if ext == "json" && (target == .csv || target == .tsv) {
            let delim: Character = (target == .tsv) ? "\t" : ","
            guard let table = PDFFileToolsSupport.jsonToDelimited(rawData, delimiter: delim) else {
                throw simpleError("JSON must be an object or array of objects")
            }
            try table.write(to: dest, atomically: true, encoding: .utf8)
            return
        }

        if (ext == "csv" && target == .tsv) || (ext == "tsv" && target == .csv) {
            let text = String(decoding: rawData, as: UTF8.self)
            let srcDelim: Character = (ext == "tsv") ? "\t" : ","
            let dstDelim: Character = (target == .tsv) ? "\t" : ","
            let rows = PDFFileToolsSupport.parseDelimited(text, delimiter: srcDelim)
            let formatted = PDFFileToolsSupport.formatDelimited(rows, delimiter: dstDelim)
            try formatted.write(to: dest, atomically: true, encoding: .utf8)
            return
        }

        throw simpleError("Unsupported conversion \(ext) -> \(target.rawValue)")
    }

    private func convertMedia(src: URL, dest: URL, target: FileConversionFormat, gen: UInt64) throws {
        guard let ffmpeg = ffmpegPath else {
            throw simpleError("ffmpeg not installed")
        }
        let args = PDFFileToolsSupport.ffmpegConvertArguments(
            inputPath: src.path,
            outputPath: dest.path,
            targetFormat: target
        )
        try runAllowlistedProcess(executable: ffmpeg, arguments: args, gen: gen)
    }

    // MARK: - Process & State Helpers

    private func runAllowlistedProcess(
        executable: String,
        arguments: [String],
        workingDirectory: URL? = nil,
        timeout: TimeInterval? = nil,
        gen: UInt64
    ) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        if let workingDirectory {
            proc.currentDirectoryURL = workingDirectory
        }
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        processLock.lock()
        if jobGeneration != gen {
            processLock.unlock()
            throw simpleError("Cancelled")
        }
        activeProcess = proc
        processLock.unlock()

        let timeoutLock = NSLock()
        var didTimeout = false
        var timeoutTimer: DispatchSourceTimer?
        if let timeout, timeout > 0 {
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                timeoutLock.withLock { didTimeout = true }
                if proc.isRunning {
                    proc.terminate()
                }
            }
            timer.resume()
            timeoutTimer = timer
        }

        defer {
            timeoutTimer?.cancel()
            processLock.lock()
            if activeProcess === proc { activeProcess = nil }
            processLock.unlock()
        }

        try proc.run()
        if isStale(gen) {
            if proc.isRunning { proc.terminate() }
            proc.waitUntilExit()
            throw simpleError("Cancelled")
        }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        if timeoutLock.withLock({ didTimeout }) {
            throw simpleError(L10n.shared.language == .ko
                              ? "작업 시간이 초과되었습니다."
                              : "Process timed out.")
        }
        if isStale(gen) {
            throw simpleError("Cancelled")
        }

        guard proc.terminationStatus == 0 else {
            let detail = String(decoding: errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw simpleError(detail.isEmpty ? "Process exited with status \(proc.terminationStatus)" : String(detail.prefix(240)))
        }
    }

    private func beginJob(_ message: String, work: @escaping (UInt64) -> Void) {
        // Never allow a new PDF job to start while a manual engine installation is active.
        if isInstallingEngine {
            let isKo = L10n.shared.language == .ko
            QuickToolHUD.show(
                icon: "exclamationmark.triangle.fill",
                message: isKo
                    ? "변환 엔진 설치가 진행 중입니다. 완료 후 다시 시도해 주세요."
                    : "A conversion engine installation is in progress. Please try again shortly."
            )
            return
        }
        processLock.lock()
        jobGeneration &+= 1
        let gen = jobGeneration
        let previous = activeProcess
        let previousWK = activeWebKitRenderer
        let previousDL = activeDownloadTask
        activeProcess = nil
        activeWebKitRenderer = nil
        activeDownloadTask = nil
        processLock.unlock()
        previous?.terminate()
        previousDL?.cancel()
        if let previousWK {
            DispatchQueue.main.async { previousWK.cancel() }
        }

        state = .working(message, progress: nil)
        workQueue.async {
            work(gen)
        }
    }

    private func isStale(_ gen: UInt64) -> Bool {
        processLock.lock()
        let stale = (jobGeneration != gen)
        processLock.unlock()
        return stale
    }

    private func updateStatus(_ message: String, progress: Double?, gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            let clamped = progress.map { min(max($0, 0), 1) }
            self.state = .working(message, progress: clamped)
        }
    }

    private func updateProgress(_ value: Double, gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            if case let .working(label, _) = self.state {
                self.state = .working(label, progress: min(max(value, 0), 1))
            }
        }
    }

    private func finish(summary: String, paths: [String], gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            self.state = .finished(summary, paths: paths)
            let now = Date()
            for path in paths.prefix(8).reversed() {
                let item = PDFFileToolOutput(
                    title: (path as NSString).lastPathComponent,
                    path: path,
                    createdAt: now
                )
                self.recentOutputs.insert(item, at: 0)
            }
            if self.recentOutputs.count > 12 {
                self.recentOutputs.removeLast(self.recentOutputs.count - 12)
            }
        }
    }

    private func fail(_ message: String, gen: UInt64) {
        guard !isStale(gen) else { return }
        DispatchQueue.main.async {
            guard !self.isStale(gen) else { return }
            self.state = .failed(message)
        }
    }

    private func ensuredOutputDirectory() -> URL {
        let dir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func downloadsFallbackDirectory() -> URL {
        let dir = URL(fileURLWithPath: (NSHomeDirectory() as NSString).appendingPathComponent("Downloads"), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func resolvedOutputDirectory(
        forSource sourceURL: URL?,
        override: URL? = nil,
        preferSourceOverCustom: Bool = false
    ) -> URL {
        let custom = customOutputDirectory
        if !preferSourceOverCustom && !custom.isEmpty {
            try? FileManager.default.createDirectory(
                at: URL(fileURLWithPath: custom, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        let fallback = downloadsFallbackDirectory()
        return PDFFileToolsSupport.resolveOutputDirectory(
            forSource: sourceURL,
            override: override,
            customOutputDirectory: custom.isEmpty ? nil : custom,
            fallbackDirectory: fallback,
            preferSourceOverCustom: preferSourceOverCustom
        )
    }

    private func defaultOutputURL(stem: String, ext: String, forSource sourceURL: URL? = nil) -> URL {
        PDFFileToolsSupport.uniqueOutputURL(
            in: resolvedOutputDirectory(forSource: sourceURL),
            stem: stem,
            ext: ext
        )
    }

    private func invalidRangeMessage(total: Int) -> String {
        L10n.shared.language == .ko
            ? "올바르지 않은 페이지 범위입니다. 1~\(total) 사이의 숫자로 입력해 주세요 (예: 1-3, 5)."
            : "Invalid page range. Enter numbers between 1 and \(total) (e.g. 1-3, 5)."
    }

    private func simpleError(_ message: String) -> NSError {
        NSError(domain: "com.wmyung.macsuite.pdf-file-tools", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}

/// Offline, JavaScript-disabled, network-blocked macOS WebKit HTML → paginated A4 PDF renderer.
/// Replaces CoreText `CTFramesetter` so tables, merged cells, borders, headings, code blocks,
/// and inline images render with browser-grade fidelity without showing any print panel.
private final class WebKitPaginatedPDFRenderer: NSObject, WKNavigationDelegate {
    private static let blockNetworkRulesJSON = """
    [
      {"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}
    ]
    """
    private static let blockNetworkAndFileRulesJSON = """
    [
      {"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^file://"},"action":{"type":"block"}}
    ]
    """

    private var webView: WKWebView?
    private var offscreenWindow: NSWindow?
    private var destURL: URL?
    private var allowedBaseDir: URL?
    private var completion: ((Bool) -> Void)?
    private var didComplete = false
    /// Keeps `self` alive while AppKit's `NSConcretePrintOperation` holds an unretained delegate pointer
    /// on its background print thread, preventing use-after-free if the caller times out or cancels.
    private var selfRetainForPrintOp: WebKitPaginatedPDFRenderer?

    func render(html: String, baseDirectory: URL?, to dest: URL, completion: @escaping (Bool) -> Void) {
        self.destURL = dest
        self.allowedBaseDir = baseDirectory?.resolvingSymlinksInPath().standardizedFileURL
        self.completion = completion

        let startWebView: (WKContentRuleList?) -> Void = { [weak self] ruleList in
            guard let self, !self.didComplete else { return }
            // Fail closed: never render untrusted HTML if the offline network-blocking rule list failed to compile.
            guard let ruleList else {
                self.finish(ok: false)
                return
            }
            let cfg = WKWebViewConfiguration()
            cfg.defaultWebpagePreferences.allowsContentJavaScript = false
            cfg.websiteDataStore = .nonPersistent()
            cfg.userContentController.add(ruleList)
            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 595.28, height: 841.89), configuration: cfg)
            wv.navigationDelegate = self
            self.webView = wv
            wv.loadHTMLString(html, baseURL: baseDirectory)
        }

        let ruleID = baseDirectory == nil
            ? "com.wmyung.macsuite.offline-pdf-block-all"
            : "com.wmyung.macsuite.offline-pdf-block-network"
        let rulesJSON = baseDirectory == nil
            ? Self.blockNetworkAndFileRulesJSON
            : Self.blockNetworkRulesJSON

        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: ruleID,
            encodedContentRuleList: rulesJSON
        ) { ruleList, _ in
            DispatchQueue.main.async {
                startWebView(ruleList)
            }
        }
    }

    func cancel() {
        finish(ok: false)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }
        if url.isFileURL, let base = allowedBaseDir {
            let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
            let basePath = base.path
            if resolvedPath == basePath || resolvedPath.hasPrefix(basePath.hasSuffix("/") ? basePath : basePath + "/") {
                decisionHandler(.allow)
                return
            }
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(ok: false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(ok: false)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !didComplete, let destURL else { return }
        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.paperSize = NSSize(width: 595.28, height: 841.89) // A4
        printInfo.topMargin = 36
        printInfo.bottomMargin = 36
        printInfo.leftMargin = 36
        printInfo.rightMargin = 36
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.jobDisposition = .save
        printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destURL

        let win = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 850),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.contentView = webView
        self.offscreenWindow = win

        let op = webView.printOperation(with: printInfo)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        // NOTE: Keep default `canSpawnSeparateThread = true` because WKWebView's printOperation
        // performs IPC with the WebContent process on the main run loop (setting it false deadlocks).
        // Because AppKit invokes `printOperationDidRun` on that background print thread, `printOperationDidRun`
        // and `finish(ok:)` always hop back to `DispatchQueue.main.async` before touching `NSWindow`/`WKWebView`.
        op.view?.frame = NSRect(x: 0, y: 0, width: 595.28 - 72, height: 841.89 - 72)
        self.selfRetainForPrintOp = self
        op.runModal(
            for: win,
            delegate: self,
            didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
            contextInfo: nil
        )
    }

    @objc private func printOperationDidRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        // Always defer teardown onto the next main run-loop turn so AppKit's NSConcretePrintOperation
        // finishes unwinding its modal operation cleanly before we detach and close the offscreen window.
        DispatchQueue.main.async {
            let alreadyCompleted = self.didComplete
            let orphanDest = self.destURL
            self.finish(ok: success)
            if alreadyCompleted, let orphanDest {
                try? FileManager.default.removeItem(at: orphanDest)
            }
            self.selfRetainForPrintOp = nil
        }
    }

    private func finish(ok: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.finish(ok: ok)
            }
            return
        }
        guard !didComplete else { return }
        didComplete = true
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        offscreenWindow?.contentView = nil
        offscreenWindow?.orderOut(nil)
        offscreenWindow?.close()
        offscreenWindow = nil
        let cb = completion
        completion = nil
        cb?(ok)
    }
}
