// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CSystemBridge
import Darwin
import Foundation

struct ArchiveCompressOptions {
    var format: ArchiveFormat = .zip
    var level: ArchiveCompressionLevel = .normal
    var excludeMacOSJunk: Bool = true
    var splitSize: ArchiveSplitVolumeSize = .none
    var encryptFilenames: Bool = false
    var individualArchives: Bool = false
    /// Ephemeral password — never logged, never persisted, wiped after PTY handoff.
    var password: String? = nil
}

struct ArchiveRecentResult: Identifiable, Equatable {
    let id = UUID()
    let summary: String
    let outputPaths: [String]
    let timestamp: Date
}

enum ArchiveOperationError: Error, LocalizedError {
    case message(String)
    case passwordRequired
    case wrongPassword
    case cancelled

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .passwordRequired:
            return L10n.shared.language == .ko
                ? "암호가 걸린 압축 파일입니다. 암호를 입력해 주세요."
                : "This archive is password-protected. Please enter the password."
        case .wrongPassword:
            return L10n.shared.language == .ko
                ? "암호가 올바르지 않습니다."
                : "Incorrect archive password."
        case .cancelled:
            return L10n.shared.language == .ko ? "작업이 취소되었습니다." : "Operation cancelled."
        }
    }
}

/// Bandizip / Keka-grade Archive Manager service supporting Finder right-click smart extract,
/// archive preview + selective extract, encrypted ZIP/7Z creation (passwords fed via PTY, never argv),
/// Korean CP949 ZIP repair, Zip-Slip / symlink-escape defense, quarantine propagation, and atomic moves.
final class ArchiveManagerService: ObservableObject {
    static let shared = ArchiveManagerService()

    @Published private(set) var tools: ArchiveToolAvailability = ArchiveToolAvailability.detect()
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var progressLabel: String = ""
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var inspectedArchive: ArchiveInspectionResult?
    @Published private(set) var recentResults: [ArchiveRecentResult] = []

    /// Staged items forwarded from Finder right-click (`Compress with Options...` or `Preview Archive...`).
    @Published var pendingStageRequest: ArchiveLaunchRequest?

    struct ArchiveLaunchRequest: Equatable {
        enum Kind: Equatable {
            case compress
            case preview
        }
        let id = UUID()
        let kind: Kind
        let urls: [URL]
    }

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.archive-manager", qos: .userInitiated)
    private let cancelLock = NSLock()
    private let cancelFlagPtr: UnsafeMutablePointer<Int32>
    private static let stagingPrefix = ".macsuite-extract-"

    private init() {
        cancelFlagPtr = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        cancelFlagPtr.initialize(to: 0)
    }

    deinit {
        cancelFlagPtr.deinitialize(count: 1)
        cancelFlagPtr.deallocate()
    }

    func refreshTools() {
        let detected = ArchiveToolAvailability.detect()
        if tools != detected {
            tools = detected
        }
    }

    func cancelCurrentOperation() {
        cancelLock.withLock {
            cancelFlagPtr.pointee = 1
        }
    }

    private func resetCancelFlag() {
        cancelLock.withLock {
            cancelFlagPtr.pointee = 0
        }
    }

    private func isCancelled() -> Bool {
        cancelLock.withLock { cancelFlagPtr.pointee != 0 }
    }

    // MARK: - Public Operations

    /// Inspects archive entries (pure-Swift ZIP parser first, CLI fallback for 7z/RAR/TAR/etc.).
    func inspectArchive(
        at url: URL,
        password: String? = nil,
        completion: ((Result<ArchiveInspectionResult, ArchiveOperationError>) -> Void)? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        guard beginJob(label: isKo ? "압축 파일 분석 중…" : "Inspecting archive…") else {
            completion?(.failure(.message(isKo ? "다른 압축 작업이 진행 중입니다." : "Another archive job is running.")))
            return
        }
        let avail = ArchiveToolAvailability.detect()
        workQueue.async { [weak self] in
            guard let self else { return }
            let result = self.inspectArchiveSync(url: url, password: password, tools: avail, isKo: isKo)
            DispatchQueue.main.async {
                self.tools = avail
                switch result {
                case .success(let info):
                    self.inspectedArchive = info
                    self.finishJob(status: isKo
                                   ? "\(info.entries.count)개 항목 확인 완료"
                                   : "Loaded \(info.entries.count) entry(ies)",
                                   error: nil)
                case .failure(let err):
                    self.finishJob(status: nil, error: err.localizedDescription)
                }
                completion?(result)
            }
        }
    }

    /// Extracts an archive using Smart Auto, Extract Here, or Subfolder mode (optionally selective entries).
    func extractArchive(
        at url: URL,
        destinationDirectory: URL? = nil,
        mode: ArchiveExtractMode = .smartAuto,
        password: String? = nil,
        selectedEntryPaths: [String]? = nil,
        revealInFinder: Bool = true,
        completion: ((Result<[URL], ArchiveOperationError>) -> Void)? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        guard beginJob(label: isKo ? "\(url.lastPathComponent) 압축 푸는 중…" : "Extracting \(url.lastPathComponent)…") else {
            completion?(.failure(.message(isKo ? "다른 압축 작업이 진행 중입니다." : "Another archive job is running.")))
            return
        }
        let avail = ArchiveToolAvailability.detect()
        let destDir = destinationDirectory ?? url.deletingLastPathComponent()

        workQueue.async { [weak self] in
            guard let self else { return }
            let result = self.extractArchiveSync(
                archiveURL: url,
                destinationDir: destDir,
                mode: mode,
                password: password,
                selectedEntryPaths: selectedEntryPaths,
                tools: avail,
                isKo: isKo
            )
            DispatchQueue.main.async {
                self.tools = avail
                switch result {
                case .success(let outputs):
                    let summary = isKo
                        ? "\(url.lastPathComponent) 압축 풀기 완료 (\(outputs.count)개)"
                        : "Extracted \(url.lastPathComponent) (\(outputs.count) item(s))"
                    self.recordRecent(summary: summary, outputs: outputs)
                    self.finishJob(status: summary, error: nil)
                    if revealInFinder, !outputs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(outputs)
                    }
                case .failure(let err):
                    self.finishJob(status: nil, error: err.localizedDescription)
                }
                completion?(result)
            }
        }
    }

    /// Tests archive integrity without writing extracted files to disk.
    func testArchive(
        at url: URL,
        password: String? = nil,
        completion: ((Result<String, ArchiveOperationError>) -> Void)? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        guard beginJob(label: isKo ? "\(url.lastPathComponent) 무결성 검사 중…" : "Testing \(url.lastPathComponent)…") else {
            completion?(.failure(.message(isKo ? "다른 압축 작업이 진행 중입니다." : "Another archive job is running.")))
            return
        }
        let avail = ArchiveToolAvailability.detect()
        workQueue.async { [weak self] in
            guard let self else { return }
            let result = self.testArchiveSync(archiveURL: url, password: password, tools: avail, isKo: isKo)
            DispatchQueue.main.async {
                self.tools = avail
                switch result {
                case .success(let msg):
                    self.finishJob(status: msg, error: nil)
                case .failure(let err):
                    self.finishJob(status: nil, error: err.localizedDescription)
                }
                completion?(result)
            }
        }
    }

    /// Compresses one or more files/folders into a single archive or individual archives.
    func compressItems(
        urls: [URL],
        destinationDirectory: URL? = nil,
        archiveName: String? = nil,
        options: ArchiveCompressOptions,
        revealInFinder: Bool = true,
        completion: ((Result<[URL], ArchiveOperationError>) -> Void)? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        guard !urls.isEmpty else {
            completion?(.failure(.message(isKo ? "압축할 파일이나 폴더를 선택해 주세요." : "Select files or folders to compress.")))
            return
        }
        guard beginJob(label: isKo ? "\(options.format.shortLabel) 압축 중…" : "Compressing to \(options.format.shortLabel)…") else {
            completion?(.failure(.message(isKo ? "다른 압축 작업이 진행 중입니다." : "Another archive job is running.")))
            return
        }
        let avail = ArchiveToolAvailability.detect()
        let destDir = destinationDirectory ?? urls[0].deletingLastPathComponent()

        workQueue.async { [weak self] in
            guard let self else { return }
            let result = self.compressItemsSync(
                urls: urls,
                destinationDir: destDir,
                archiveName: archiveName,
                options: options,
                tools: avail,
                isKo: isKo
            )
            DispatchQueue.main.async {
                self.tools = avail
                switch result {
                case .success(let outputs):
                    let summary = isKo
                        ? "\(options.format.shortLabel) 압축 완료 (\(outputs.count)개)"
                        : "Created \(outputs.count) \(options.format.shortLabel) archive(s)"
                    self.recordRecent(summary: summary, outputs: outputs)
                    self.finishJob(status: summary, error: nil)
                    if revealInFinder, !outputs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(outputs)
                    }
                case .failure(let err):
                    self.finishJob(status: nil, error: err.localizedDescription)
                }
                completion?(result)
            }
        }
    }

    /// Prompts the user on the main thread with a native `NSSecureTextField` dialog for encrypted
    /// archives triggered directly from Finder right-click. Never persists or logs the password.
    func promptPasswordModal(for archiveName: String, isRetry: Bool) -> String? {
        let isKo = L10n.shared.language == .ko
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = isKo
            ? (isRetry ? "암호가 올바르지 않습니다 — 다시 입력" : "암호로 보호된 압축 파일")
            : (isRetry ? "Incorrect Password — Try Again" : "Password-Protected Archive")
        alert.informativeText = isKo
            ? "'\(archiveName)'의 압축을 풀려면 암호를 입력해 주세요."
            : "Enter the password to extract '\(archiveName)'."
        alert.addButton(withTitle: isKo ? "압축 풀기" : "Extract")
        alert.addButton(withTitle: isKo ? "취소" : "Cancel")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = isKo ? "암호 입력" : "Password"
        alert.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    // MARK: - Synchronous Core Implementations (workQueue)

    func inspectArchiveSync(
        url: URL,
        password: String?,
        tools: ArchiveToolAvailability,
        isKo: Bool
    ) -> Result<ArchiveInspectionResult, ArchiveOperationError> {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .failure(.message(isKo ? "압축 파일을 찾을 수 없습니다." : "Archive file not found."))
        }

        // Fast zero-subprocess pure-Swift ZIP inspector (handles UTF-8, 0x7075, CP949, encryption/AES flags).
        if ArchiveExtensions.isZipLike(url.path),
           let zipInfo = ArchiveZIPInspector.inspect(url: url) {
            return .success(zipInfo)
        }

        // Single-stream compressed file (.gz / .bz2 / .xz / .zst without .tar).
        if ArchiveExtensions.isSingleStreamCompressed(url.path) {
            let base = ArchiveExtensions.archiveBaseName(for: url.path)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let compSize = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            let entry = ArchiveEntry(
                id: "0:\(base)",
                path: base,
                uncompressedSize: compSize,
                compressedSize: compSize,
                isDirectory: false,
                isEncrypted: false,
                isSymlink: false,
                encoding: .utf8
            )
            return .success(ArchiveInspectionResult(
                archivePath: url.path,
                entries: [entry],
                isEncrypted: false,
                usesAES: false,
                needsCP949: false,
                isHeaderEncrypted: false,
                totalUncompressedSize: compSize,
                totalCompressedSize: compSize
            ))
        }

        // Prefer 7zz for 7z/RAR/CAB/ISO/WIM/ZIP64.
        if let sevenZip = tools.sevenZipPath {
            let res = runPTY(
                executable: sevenZip,
                arguments: ["l", "-slt", "--", url.path],
                workingDir: nil,
                password: password,
                maxPasswordPrompts: password == nil ? 0 : 1,
                timeoutMs: 30_000
            )
            if res.wrong_password_detected {
                return .failure(password == nil ? .passwordRequired : .wrongPassword)
            }
            if res.timed_out {
                return .failure(.message(isKo ? "압축 파일 목록 분석 시간이 초과되었습니다." : "Archive inspection timed out."))
            }
            if res.truncated {
                return .failure(.message(isKo ? "압축 파일 항목 목록이 너무 커서 안전 검사를 완료할 수 없습니다." : "Archive listing exceeded safety inspection buffer."))
            }
            if res.exit_code == 0 {
                let parsed = ArchiveSevenZipSLTParser.parse(res.output, archivePath: url.path)
                return .success(parsed)
            }
            if res.output.localizedCaseInsensitiveContains("enter password") ||
                res.output.localizedCaseInsensitiveContains("cannot open encrypted") {
                return .failure(password == nil ? .passwordRequired : .wrongPassword)
            }
        }

        // Fallback: /usr/bin/bsdtar -tf (works natively for TAR, TAR.GZ/BZ2/XZ/ZST, CPIO, ISO, XAR, ZIP64).
        if let bsdtar = tools.bsdtarPath {
            var args = ["-tf", url.path]
            if url.lastPathComponent.lowercased().hasSuffix(".tar.zst") || url.pathExtension.lowercased() == "tzst",
               let zstd = tools.zstdPath {
                args = ["--use-compress-program", zstd, "-tf", url.path]
            }
            let res = runPTY(
                executable: bsdtar,
                arguments: args,
                workingDir: nil,
                password: nil,
                maxPasswordPrompts: 0,
                timeoutMs: 30_000
            )
            if res.timed_out {
                return .failure(.message(isKo ? "압축 파일 목록 분석 시간이 초과되었습니다." : "Archive inspection timed out."))
            }
            if res.truncated {
                return .failure(.message(isKo ? "압축 파일 항목 목록이 너무 커서 안전 검사를 완료할 수 없습니다." : "Archive listing exceeded safety inspection buffer."))
            }
            if res.exit_code == 0 {
                var entries: [ArchiveEntry] = []
                for line in res.output.split(whereSeparator: \.isNewline) {
                    let path = String(line).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                    guard !path.isEmpty else { continue }
                    entries.append(ArchiveEntry(
                        id: "\(entries.count):\(path)",
                        path: path,
                        uncompressedSize: 0,
                        compressedSize: 0,
                        isDirectory: path.hasSuffix("/"),
                        isEncrypted: false,
                        isSymlink: false,
                        encoding: .utf8
                    ))
                    if entries.count > ArchiveSecurityPolicy.maxEntryCount + 1 { break }
                }
                return .success(ArchiveInspectionResult(
                    archivePath: url.path,
                    entries: entries,
                    isEncrypted: false,
                    usesAES: false,
                    needsCP949: false,
                    isHeaderEncrypted: false,
                    totalUncompressedSize: 0,
                    totalCompressedSize: 0
                ))
            }
        }

        let ext = url.pathExtension.lowercased()
        if (ext == "7z" || ext == "rar" || ext == "cbr" || ext == "alz" || ext == "egg") && !tools.hasSevenZip && !tools.hasUnar {
            return .failure(.message(isKo
                ? ".\(ext.uppercased()) 파일은 Homebrew로 7-Zip(sevenzip) 또는 unar를 설치하면 열 수 있습니다: brew install sevenzip"
                : ".\(ext.uppercased()) archives require 7-Zip or unar: brew install sevenzip"))
        }
        return .failure(.message(isKo ? "지원하지 않거나 손상된 압축 파일입니다." : "Unsupported or corrupted archive."))
    }

    func extractArchiveSync(
        archiveURL: URL,
        destinationDir: URL,
        mode: ArchiveExtractMode,
        password: String?,
        selectedEntryPaths: [String]?,
        tools: ArchiveToolAvailability,
        isKo: Bool
    ) -> Result<[URL], ArchiveOperationError> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: archiveURL.path) else {
            return .failure(.message(isKo ? "압축 파일을 찾을 수 없습니다." : "Archive file not found."))
        }
        guard fm.isWritableFile(atPath: destinationDir.path) else {
            return .failure(.message(isKo ? "대상 폴더에 쓰기 권한이 없습니다." : "Destination folder is not writable."))
        }

        // Step 1: Pre-flight inspection + security validation (Zip-Slip, entry cap, zip-bomb, disk budget).
        let inspection: ArchiveInspectionResult
        switch inspectArchiveSync(url: archiveURL, password: password, tools: tools, isKo: isKo) {
        case .success(let info):
            inspection = info
        case .failure(let err):
            return .failure(err)
        }

        if inspection.isEncrypted && (password == nil || password!.isEmpty) {
            return .failure(.passwordRequired)
        }

        if let selected = selectedEntryPaths {
            for p in selected {
                guard ArchiveSecurityPolicy.isSafeEntryPath(p) else {
                    return .failure(.message(ArchiveSecurityPolicy.SafetyViolation.unsafeEntryPath(p).message(korean: isKo)))
                }
            }
        }

        let availDisk = availableDiskSpace(at: destinationDir)
        if case .failure(let violation) = ArchiveSecurityPolicy.validateEntries(
            inspection.entries,
            availableDiskBytes: availDisk
        ) {
            return .failure(.message(violation.message(korean: isKo)))
        }

        // Step 2: Create private 0700 staging directory on the destination volume.
        let stagingDir = destinationDir.appendingPathComponent(
            "\(Self.stagingPrefix)\(UUID().uuidString.prefix(12))",
            isDirectory: true
        )
        do {
            try fm.createDirectory(
                at: stagingDir,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return .failure(.message(isKo ? "임시 추출 폴더를 생성하지 못했습니다." : "Could not create staging directory."))
        }
        defer { try? fm.removeItem(at: stagingDir) }

        // Step 3: Extract via safest capable backend into stagingDir.
        if let extractError = runBackendExtract(
            archiveURL: archiveURL,
            stagingDir: stagingDir,
            inspection: inspection,
            password: password,
            selectedEntryPaths: selectedEntryPaths,
            tools: tools,
            isKo: isKo
        ) {
            return .failure(extractError)
        }
        if isCancelled() { return .failure(.cancelled) }

        // Step 4: Post-walk staging with lstat (defeats symlink-then-write, device/FIFO, strips setuid/setgid).
        if let postWalkErr = validateAndSanitizeStaging(stagingDir: stagingDir, isKo: isKo) {
            return .failure(.message(postWalkErr))
        }

        // Remove macOS __MACOSX resource-fork wrapper folder inside staging if present alongside real items.
        let macosxDir = stagingDir.appendingPathComponent("__MACOSX", isDirectory: true)
        if fm.fileExists(atPath: macosxDir.path) {
            let children = (try? fm.contentsOfDirectory(atPath: stagingDir.path)) ?? []
            if children.count > 1 {
                try? fm.removeItem(at: macosxDir)
            }
        }

        // Step 5: Propagate com.apple.quarantine xattr from source archive to every extracted item (fail closed).
        guard propagateQuarantine(from: archiveURL, toTreeRoot: stagingDir) else {
            return .failure(.message(isKo
                ? "격리(Gatekeeper) 보안 속성을 추출 파일에 전파하지 못해 작업을 중단했습니다."
                : "Could not propagate macOS quarantine metadata to extracted files."))
        }

        // Step 6: Atomic move (renamex_np RENAME_EXCL + Finder-style collision suffixing).
        let extractedTopItems: [URL]
        do {
            extractedTopItems = try fm.contentsOfDirectory(
                at: stagingDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ).filter { $0.lastPathComponent != ".DS_Store" }
        } catch {
            return .failure(.message(isKo ? "추출된 결과를 읽지 못했습니다." : "Could not read extracted files."))
        }
        guard !extractedTopItems.isEmpty else {
            return .failure(.message(isKo ? "압축 파일이 비어 있습니다." : "Archive contained no files."))
        }

        let baseName = ArchiveExtensions.archiveBaseName(for: archiveURL.path)
        let shouldWrapSubfolder: Bool = {
            if selectedEntryPaths != nil { return false }
            switch mode {
            case .here:
                return false
            case .intoSubfolder:
                return true
            case .smartAuto:
                return extractedTopItems.count > 1
            }
        }()

        var finalOutputs: [URL] = []
        if shouldWrapSubfolder {
            guard let moved = moveAtomicallyWithExclusion(
                from: stagingDir,
                toDirectory: destinationDir,
                preferredName: baseName,
                isDirectory: true
            ) else {
                return .failure(.message(isKo ? "추출된 폴더를 최종 위치로 옮기지 못했습니다." : "Could not move extracted folder to destination."))
            }
            // Restore standard 0755 permissions on the user-visible output folder.
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: moved.path)
            finalOutputs.append(moved)
        } else {
            for item in extractedTopItems {
                var isDir: ObjCBool = false
                fm.fileExists(atPath: item.path, isDirectory: &isDir)
                guard let moved = moveAtomicallyWithExclusion(
                    from: item,
                    toDirectory: destinationDir,
                    preferredName: item.lastPathComponent,
                    isDirectory: isDir.boolValue
                ) else {
                    return .failure(.message(isKo ? "추출된 항목을 최종 위치로 옮기지 못했습니다: \(item.lastPathComponent)" : "Could not move extracted item: \(item.lastPathComponent)"))
                }
                finalOutputs.append(moved)
            }
        }
        return .success(finalOutputs)
    }

    private func runBackendExtract(
        archiveURL: URL,
        stagingDir: URL,
        inspection: ArchiveInspectionResult,
        password: String?,
        selectedEntryPaths: [String]?,
        tools: ArchiveToolAvailability,
        isKo: Bool
    ) -> ArchiveOperationError? {
        // Single-stream .gz / .bz2 / .xz / .zst (streamed directly to disk — zero 16 MiB memory cap)
        if ArchiveExtensions.isSingleStreamCompressed(archiveURL.path) {
            let ext = archiveURL.pathExtension.lowercased()
            let exec: String?
            switch ext {
            case "gz": exec = "/usr/bin/gzip"
            case "bz2": exec = "/usr/bin/bzip2"
            case "xz": exec = tools.xzPath
            case "zst": exec = tools.zstdPath
            default: exec = nil
            }
            guard let bin = exec, FileManager.default.isExecutableFile(atPath: bin) else {
                return .message(isKo ? ".\(ext) 압축 해제 도구가 설치되어 있지 않습니다." : "Decompressor for .\(ext) is not installed.")
            }
            let outFile = stagingDir.appendingPathComponent(ArchiveExtensions.archiveBaseName(for: archiveURL.path))
            return decompressSingleStreamToFile(
                executable: bin,
                archiveURL: archiveURL,
                outputFile: outFile,
                destinationDir: stagingDir,
                isKo: isKo
            )
        }

        let ext = archiveURL.pathExtension.lowercased()
        let lowerName = archiveURL.lastPathComponent.lowercased()

        // Encrypted or 7z/RAR/CAB -> prefer 7zz (supports AES-256 ZIP, 7z, RAR5) via PTY (zero password in argv).
        if (inspection.isEncrypted || ext == "7z" || ext == "rar" || ext == "cbr" || ext == "cab" || lowerName.hasSuffix(".001")),
           let sevenZip = tools.sevenZipPath {
            var args = ["x", "-y", "-o\(stagingDir.path)", "--", archiveURL.path]
            if let selected = selectedEntryPaths, !selected.isEmpty {
                args.append(contentsOf: selected)
            }
            let res = runPTY(
                executable: sevenZip,
                arguments: args,
                workingDir: nil,
                password: password,
                maxPasswordPrompts: password == nil ? 0 : 1,
                timeoutMs: 300_000
            )
            if res.cancelled { return .cancelled }
            if res.wrong_password_detected { return .wrongPassword }
            if res.exit_code == 0 { return nil }
            if res.output.localizedCaseInsensitiveContains("wrong password") ||
                res.output.localizedCaseInsensitiveContains("data error in encrypted") {
                return .wrongPassword
            }
            return .message(isKo ? "7-Zip 압축 해제 실패 (코드 \(res.exit_code))" : "7-Zip extraction failed (exit \(res.exit_code))")
        }

        // Encrypted ZIP without 7zz -> built-in /usr/bin/unzip via PTY (ZipCrypto).
        if inspection.isEncrypted && ArchiveExtensions.isZipLike(archiveURL.path) {
            if inspection.usesAES {
                return .message(isKo
                    ? "AES-256 암호화 ZIP은 Homebrew로 7-Zip 설치가 필요합니다: brew install sevenzip"
                    : "AES-256 encrypted ZIP archives require 7-Zip: brew install sevenzip")
            }
            guard let unzip = tools.unzipPath else {
                return .message(isKo ? "unzip 도구를 찾을 수 없습니다." : "unzip tool not found.")
            }
            var args = ["-o", "-d", stagingDir.path, archiveURL.path]
            if let selected = selectedEntryPaths, !selected.isEmpty {
                args.append(contentsOf: selected)
            }
            let res = runPTY(
                executable: unzip,
                arguments: args,
                workingDir: nil,
                password: password,
                maxPasswordPrompts: 1,
                timeoutMs: 300_000
            )
            if res.cancelled { return .cancelled }
            if res.wrong_password_detected || res.exit_code == 82 { return .wrongPassword }
            if res.exit_code == 0 || res.exit_code == 1 { return nil }
            return .message(isKo ? "암호화 ZIP 해제 실패 (코드 \(res.exit_code))" : "Encrypted ZIP extraction failed (exit \(res.exit_code))")
        }

        // Korean CP949 ZIP -> bsdtar with hdrcharset=CP949 (or unar -e cp949).
        if inspection.needsCP949 {
            if let unar = tools.unarPath, selectedEntryPaths == nil {
                let res = runPTY(
                    executable: unar,
                    arguments: ["-f", "-q", "-e", "cp949", "-o", stagingDir.path, archiveURL.path],
                    workingDir: nil,
                    password: password,
                    maxPasswordPrompts: password == nil ? 0 : 1,
                    timeoutMs: 300_000
                )
                if res.cancelled { return .cancelled }
                if res.exit_code == 0 { return nil }
            }
            if let bsdtar = tools.bsdtarPath {
                var args = ["--options", "hdrcharset=CP949", "-xf", archiveURL.path, "-C", stagingDir.path]
                if let selected = selectedEntryPaths, !selected.isEmpty {
                    args.append("--")
                    args.append(contentsOf: selected)
                }
                let res = runPTY(
                    executable: bsdtar,
                    arguments: args,
                    workingDir: nil,
                    password: nil,
                    maxPasswordPrompts: 0,
                    timeoutMs: 300_000
                )
                if res.cancelled { return .cancelled }
                if res.exit_code == 0 { return nil }
            }
        }

        // Legacy RAR/ALZ/EGG with unar if 7zz wasn't installed.
        if (ext == "rar" || ext == "cbr" || ext == "alz" || ext == "egg" || ext == "lzh"),
           let unar = tools.unarPath {
            let res = runPTY(
                executable: unar,
                arguments: ["-f", "-q", "-o", stagingDir.path, archiveURL.path],
                workingDir: nil,
                password: password,
                maxPasswordPrompts: password == nil ? 0 : 1,
                timeoutMs: 300_000
            )
            if res.cancelled { return .cancelled }
            if res.wrong_password_detected { return .wrongPassword }
            if res.exit_code == 0 { return nil }
        }

        // Default universal macOS extractor: /usr/bin/bsdtar (secure by default, never -P).
        guard let bsdtar = tools.bsdtarPath else {
            return .message(isKo ? "bsdtar 도구를 찾을 수 없습니다." : "bsdtar is unavailable.")
        }
        var args: [String] = []
        if lowerName.hasSuffix(".tar.zst") || ext == "tzst" {
            guard let zstd = tools.zstdPath else {
                return .message(isKo ? "TAR.ZST 해제에는 zstd가 필요합니다: brew install zstd" : "zstd is required for .tar.zst: brew install zstd")
            }
            args.append(contentsOf: ["--use-compress-program", zstd])
        }
        args.append(contentsOf: ["-xf", archiveURL.path, "-C", stagingDir.path])
        if let selected = selectedEntryPaths, !selected.isEmpty {
            args.append("--")
            args.append(contentsOf: selected)
        }
        let res = runPTY(
            executable: bsdtar,
            arguments: args,
            workingDir: nil,
            password: nil,
            maxPasswordPrompts: 0,
            timeoutMs: 300_000
        )
        if res.cancelled { return .cancelled }
        if res.exit_code == 0 { return nil }
        return .message(isKo
            ? "압축 해제에 실패했습니다 (종료 코드 \(res.exit_code)). 7z/RAR5는 brew install sevenzip 설치 후 지원됩니다."
            : "Extraction failed (exit \(res.exit_code)). For 7z/RAR5 install 7-Zip via: brew install sevenzip")
    }

    private func testArchiveSync(
        archiveURL: URL,
        password: String?,
        tools: ArchiveToolAvailability,
        isKo: Bool
    ) -> Result<String, ArchiveOperationError> {
        if let sevenZip = tools.sevenZipPath {
            let res = runPTY(
                executable: sevenZip,
                arguments: ["t", "--", archiveURL.path],
                workingDir: nil,
                password: password,
                maxPasswordPrompts: password == nil ? 0 : 1,
                timeoutMs: 120_000
            )
            if res.cancelled { return .cancelledResult() }
            if res.wrong_password_detected { return .failure(password == nil ? .passwordRequired : .wrongPassword) }
            if res.exit_code == 0 {
                return .success(isKo ? "무결성 검사 통과 — 파일이 정상입니다." : "Integrity test passed — archive is healthy.")
            }
            return .failure(.message(isKo ? "압축 파일이 손상되었거나 암호가 필요합니다." : "Archive appears corrupted or requires a password."))
        }
        if ArchiveExtensions.isZipLike(archiveURL.path), let unzip = tools.unzipPath {
            let res = runPTY(
                executable: unzip,
                arguments: ["-t", archiveURL.path],
                workingDir: nil,
                password: password,
                maxPasswordPrompts: password == nil ? 0 : 1,
                timeoutMs: 120_000
            )
            if res.cancelled { return .cancelledResult() }
            if res.wrong_password_detected || res.exit_code == 82 {
                return .failure(password == nil ? .passwordRequired : .wrongPassword)
            }
            if res.exit_code == 0 {
                return .success(isKo ? "ZIP 무결성 검사 통과 — 오류 없음." : "ZIP integrity test passed — no errors detected.")
            }
            return .failure(.message(isKo ? "ZIP 무결성 검사 실패 (코드 \(res.exit_code))" : "ZIP integrity test failed (exit \(res.exit_code))"))
        }
        if let bsdtar = tools.bsdtarPath {
            let res = runPTY(
                executable: bsdtar,
                arguments: ["-tf", archiveURL.path],
                workingDir: nil,
                password: nil,
                maxPasswordPrompts: 0,
                timeoutMs: 120_000
            )
            if res.exit_code == 0 {
                return .success(isKo ? "아카이브 구조 검사 통과." : "Archive structure check passed.")
            }
        }
        return .failure(.message(isKo ? "압축 파일 검사에 실패했습니다." : "Archive test failed."))
    }

    func compressItemsSync(
        urls: [URL],
        destinationDir: URL,
        archiveName: String?,
        options: ArchiveCompressOptions,
        tools: ArchiveToolAvailability,
        isKo: Bool
    ) -> Result<[URL], ArchiveOperationError> {
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: destinationDir.path) else {
            return .failure(.message(isKo ? "저장 폴더에 쓰기 권한이 없습니다." : "Output directory is not writable."))
        }
        if options.format.requiresSevenZip && !tools.hasSevenZip {
            return .failure(.message(isKo
                ? "7Z 압축에는 7-Zip이 필요합니다. 터미널에서 brew install sevenzip 실행 후 다시 시도해 주세요."
                : "7Z creation requires 7-Zip: brew install sevenzip"))
        }
        if options.format == .tarZst && !tools.hasZstd {
            return .failure(.message(isKo
                ? "TAR.ZST 압축에는 zstd가 필요합니다: brew install zstd"
                : "TAR.ZST requires zstd: brew install zstd"))
        }

        if options.individualArchives && urls.count > 1 {
            var outputs: [URL] = []
            for (idx, item) in urls.enumerated() {
                if isCancelled() { return .failure(.cancelled) }
                DispatchQueue.main.async {
                    self.progressLabel = isKo
                        ? "개별 압축 중 (\(idx + 1)/\(urls.count)): \(item.lastPathComponent)"
                        : "Compressing (\(idx + 1)/\(urls.count)): \(item.lastPathComponent)"
                }
                let base = item.deletingPathExtension().lastPathComponent
                let stem = base.isEmpty ? item.lastPathComponent : base
                switch compressGroupSync(
                    urls: [item],
                    destinationDir: destinationDir,
                    preferredStem: stem,
                    options: options,
                    tools: tools,
                    isKo: isKo
                ) {
                case .success(let out):
                    outputs.append(out)
                case .failure(let err):
                    return .failure(err)
                }
            }
            return .success(outputs)
        }

        let defaultStem: String = {
            if let custom = archiveName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return custom
            }
            if urls.count == 1 {
                var isDir: ObjCBool = false
                fm.fileExists(atPath: urls[0].path, isDirectory: &isDir)
                return isDir.boolValue
                    ? urls[0].lastPathComponent
                    : urls[0].deletingPathExtension().lastPathComponent
            }
            return "Archive"
        }()

        switch compressGroupSync(
            urls: urls,
            destinationDir: destinationDir,
            preferredStem: defaultStem,
            options: options,
            tools: tools,
            isKo: isKo
        ) {
        case .success(let out):
            return .success([out])
        case .failure(let err):
            return .failure(err)
        }
    }

    private func compressGroupSync(
        urls: [URL],
        destinationDir: URL,
        preferredStem: String,
        options: ArchiveCompressOptions,
        tools: ArchiveToolAvailability,
        isKo: Bool
    ) -> Result<URL, ArchiveOperationError> {
        let fm = FileManager.default
        let sanitizedStem = preferredStem
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalStem = sanitizedStem.isEmpty ? "Archive" : sanitizedStem
        let archiveFileName = "\(finalStem).\(options.format.fileExtension)"

        // Stage inside a private 0700 directory on the destination volume so concurrent file creation
        // or failed runs can never modify or delete any pre-existing user file.
        let stageDir = destinationDir.appendingPathComponent(".macsuite-compress-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: stageDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return .failure(.message(error.localizedDescription))
        }
        defer { try? fm.removeItem(at: stageDir) }

        let stagedTargetURL = stageDir.appendingPathComponent(archiveFileName, isDirectory: false)

        // All inputs share one parent dir in Finder; if mixed parents, use common root or full paths.
        let parentDirs = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        let commonParent: String? = (parentDirs.count == 1) ? parentDirs.first : nil
        let relativeNames = urls.map { commonParent != nil ? $0.lastPathComponent : $0.path }

        let hasPassword = (options.password != nil && !options.password!.isEmpty) && options.format.supportsPassword

        func commitStagedOutputs() -> Result<URL, ArchiveOperationError> {
            guard let producedNames = try? fm.contentsOfDirectory(atPath: stageDir.path)
                .filter({ $0 != ".DS_Store" })
                .sorted(),
                  !producedNames.isEmpty else {
                return .failure(.message(isKo ? "압축 결과 파일을 찾지 못했습니다." : "No archive output file was produced."))
            }
            // Single archive file: atomic RENAME_EXCL with collision-free Finder-style naming.
            if producedNames.count == 1 {
                let stagedFile = stageDir.appendingPathComponent(producedNames[0])
                guard let committed = moveAtomicallyWithExclusion(
                    from: stagedFile,
                    toDirectory: destinationDir,
                    preferredName: producedNames[0],
                    isDirectory: false
                ) else {
                    return .failure(.message(isKo ? "압축 파일을 최종 위치로 저장하지 못했습니다." : "Could not commit archive to destination."))
                }
                return .success(committed)
            }
            // Split volumes (e.g. .001/.002 or .z01/.zip): commit the ENTIRE set atomically under one
            // consistent prefix with RENAME_EXCL; on any EEXIST collision, roll back already-moved parts
            // and retry the whole set with the next suffix so split sets can never diverge.
            for suffixIndex in 1...200 {
                let candidatePrefix = (suffixIndex == 1) ? finalStem : "\(finalStem) \(suffixIndex)"
                var movedPairs: [(staged: URL, dest: URL)] = []
                var hitCollision = false
                var hardError = false

                for name in producedNames {
                    let stagedPart = stageDir.appendingPathComponent(name)
                    let finalName = name.hasPrefix(finalStem)
                        ? candidatePrefix + String(name.dropFirst(finalStem.count))
                        : "\(candidatePrefix)-\(name)"
                    let destPart = destinationDir.appendingPathComponent(finalName)
                    if renamex_np(stagedPart.path, destPart.path, UInt32(RENAME_EXCL)) == 0 {
                        movedPairs.append((staged: stagedPart, dest: destPart))
                    } else if errno == EEXIST {
                        hitCollision = true
                        break
                    } else {
                        hardError = true
                        break
                    }
                }

                if !hitCollision && !hardError {
                    let primary = movedPairs.first(where: {
                        $0.dest.lastPathComponent.hasSuffix(".001") || $0.dest.lastPathComponent.hasSuffix(".zip")
                    })?.dest ?? movedPairs[0].dest
                    return .success(primary)
                }

                // Roll back any parts moved during this attempt back into stageDir.
                for pair in movedPairs.reversed() {
                    _ = rename(pair.dest.path, pair.staged.path)
                }
                if hardError {
                    return .failure(.message(isKo ? "분할 압축 파일을 저장하지 못했습니다." : "Could not commit split volume to destination."))
                }
            }
            return .failure(.message(isKo ? "분할 압축 파일 이름 충돌로 저장하지 못했습니다." : "Could not allocate a unique split-archive filename set."))
        }

        // 1. 7Z or AES-256 encrypted ZIP (or split 7Z) via 7zz
        if (options.format == .sevenZ || (options.format == .zip && hasPassword && tools.hasSevenZip)),
           let sevenZip = tools.sevenZipPath {
            var args = ["a"]
            if options.format == .zip {
                args.append("-tzip")
                args.append("-mem=AES256")
            } else {
                args.append("-t7z")
                if hasPassword && options.encryptFilenames {
                    args.append("-mhe=on")
                }
            }
            if hasPassword {
                // Bare `-p` (no password value in argv!) forces 7zz to prompt interactively over our PTY.
                args.append("-p")
            }
            args.append("-mx=\(options.level.numericLevel)")
            if options.format.supportsSplitVolumes, let splitArg = options.splitSize.cliSizeArgument {
                args.append("-v\(splitArg)")
            }
            if options.excludeMacOSJunk {
                for pattern in [".DS_Store", "__MACOSX", "._*", ".Spotlight-V100", ".Trashes", ".fseventsd"] {
                    args.append("-xr!\(pattern)")
                }
            }
            args.append("--")
            args.append(stagedTargetURL.path)
            args.append(contentsOf: relativeNames)

            let res = runPTY(
                executable: sevenZip,
                arguments: args,
                workingDir: commonParent,
                password: hasPassword ? options.password : nil,
                maxPasswordPrompts: hasPassword ? 2 : 0,
                timeoutMs: 600_000
            )
            if res.cancelled {
                return .failure(.cancelled)
            }
            if res.timed_out {
                return .failure(.message(isKo ? "7-Zip 압축 시간이 초과되었습니다." : "7-Zip compression timed out."))
            }
            if hasPassword && res.passwords_sent < 1 {
                return .failure(.message(isKo ? "암호 입력이 적용되지 않아 압축을 중단했습니다." : "Password prompt was not applied; aborted to prevent unencrypted output."))
            }
            if res.exit_code == 0 {
                return commitStagedOutputs()
            }
            return .failure(.message(isKo ? "7-Zip 압축 실패 (코드 \(res.exit_code))" : "7-Zip compression failed (exit \(res.exit_code))"))
        }

        // 2. ZIP via built-in /usr/bin/zip (supports password ZipCrypto via PTY `-e`, split volumes `-s`, junk exclusion)
        if options.format == .zip {
            guard let zipBin = tools.zipPath else {
                return .failure(.message(isKo ? "/usr/bin/zip을 찾을 수 없습니다." : "/usr/bin/zip not found."))
            }
            var args = ["-r", "-y", "-\(options.level.numericLevel)"]
            if hasPassword {
                args.append("-e")
            }
            if let splitArg = options.splitSize.cliSizeArgument {
                args.append(contentsOf: ["-s", splitArg])
            }
            args.append(stagedTargetURL.path)
            args.append(contentsOf: relativeNames)
            if options.excludeMacOSJunk {
                args.append("-x")
                args.append(contentsOf: ArchiveMacOSJunkFilter.zipExcludePatterns)
            }

            let res = runPTY(
                executable: zipBin,
                arguments: args,
                workingDir: commonParent,
                password: hasPassword ? options.password : nil,
                maxPasswordPrompts: hasPassword ? 2 : 0,
                timeoutMs: 600_000
            )
            if res.cancelled {
                return .failure(.cancelled)
            }
            if res.timed_out {
                return .failure(.message(isKo ? "ZIP 압축 시간이 초과되었습니다." : "ZIP compression timed out."))
            }
            if hasPassword && res.passwords_sent < 2 {
                return .failure(.message(isKo ? "ZIP 암호 확인이 완료되지 않아 압축을 중단했습니다." : "ZIP password confirmation did not complete; aborted."))
            }
            if res.exit_code == 0 {
                return commitStagedOutputs()
            }
            return .failure(.message(isKo ? "ZIP 압축 실패 (코드 \(res.exit_code))" : "ZIP compression failed (exit \(res.exit_code))"))
        }

        // 3. TAR / TAR.GZ / TAR.BZ2 / TAR.XZ / TAR.ZST via /usr/bin/bsdtar
        guard let bsdtar = tools.bsdtarPath else {
            return .failure(.message(isKo ? "bsdtar를 찾을 수 없습니다." : "bsdtar not found."))
        }
        var args = ["-c"]
        switch options.format {
        case .tarGz: args.append("-z")
        case .tarBz2: args.append("-j")
        case .tarXz: args.append("-J")
        case .tarZst:
            if let zstd = tools.zstdPath {
                args.append(contentsOf: ["--use-compress-program", zstd])
            }
        case .tar, .zip, .sevenZ:
            break
        }
        if options.excludeMacOSJunk {
            args.append("--no-mac-metadata")
            for pattern in ArchiveMacOSJunkFilter.tarExcludePatterns {
                args.append(contentsOf: ["--exclude", pattern])
            }
        }
        args.append(contentsOf: ["-f", stagedTargetURL.path])
        if let commonParent {
            args.append(contentsOf: ["-C", commonParent])
            args.append("--")
            args.append(contentsOf: relativeNames)
        } else {
            for item in urls {
                args.append(contentsOf: ["-C", item.deletingLastPathComponent().path, item.lastPathComponent])
            }
        }

        let res = runPTY(
            executable: bsdtar,
            arguments: args,
            workingDir: nil,
            password: nil,
            maxPasswordPrompts: 0,
            timeoutMs: 600_000
        )
        if res.cancelled {
            return .failure(.cancelled)
        }
        if res.timed_out {
            return .failure(.message(isKo ? "\(options.format.shortLabel) 압축 시간이 초과되었습니다." : "\(options.format.shortLabel) compression timed out."))
        }
        if res.exit_code == 0 {
            return commitStagedOutputs()
        }
        return .failure(.message(isKo ? "\(options.format.shortLabel) 압축 실패 (코드 \(res.exit_code))" : "\(options.format.shortLabel) compression failed (exit \(res.exit_code))"))
    }

    // MARK: - Post-Walk Security Validation, Quarantine & Atomic Move

    /// Walks staging with `lstat` (never following symlinks):
    /// - Rejects any top-level symlink (cannot be safely moved out of staging without changing `.`/sibling meaning)
    /// - Rejects symlinks whose canonical target escapes their own top-level moved subtree
    /// - Rejects device nodes, FIFOs, and sockets
    /// - Strips setuid/setgid bits (`0o6000`)
    private func validateAndSanitizeStaging(stagingDir: URL, isKo: Bool) -> String? {
        let canonicalRoot = stagingDir.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"

        guard let topNames = try? FileManager.default.contentsOfDirectory(atPath: canonicalRoot) else {
            return isKo ? "추출된 임시 폴더를 검사할 수 없어 중단했습니다." : "Could not inspect extraction staging directory."
        }

        for topName in topNames {
            let topPath = (canonicalRoot as NSString).appendingPathComponent(topName)
            let topPrefix = topPath.hasSuffix("/") ? topPath : topPath + "/"
            var stack: [String] = [topPath]

            while let currentPath = stack.popLast() {
                var st = stat()
                guard lstat(currentPath, &st) == 0 else {
                    return isKo ? "추출된 항목의 보안 상태를 확인할 수 없어 중단했습니다." : "Could not inspect extracted entry metadata."
                }
                let fileType = st.st_mode & S_IFMT

                switch fileType {
                case S_IFBLK, S_IFCHR, S_IFIFO, S_IFSOCK:
                    return isKo
                        ? "보안상 허용되지 않는 특수 파일(장치/FIFO/소켓)이 포함되어 추출을 차단했습니다."
                        : "Blocked unsupported special file (device/FIFO/socket) inside archive."
                case S_IFLNK:
                    // Top-level symlinks (e.g. pointing to `.` or sibling) change meaning once moved out of staging.
                    if currentPath == topPath {
                        return isKo
                            ? "최상위 심볼릭 링크는 안전상 추출할 수 없어 차단했습니다."
                            : "Blocked top-level symlink inside archive."
                    }
                    var linkBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
                    let len = readlink(currentPath, &linkBuf, linkBuf.count - 1)
                    guard len > 0 else {
                        return isKo ? "손상된 심볼릭 링크가 포함되어 추출을 차단했습니다." : "Blocked unreadable symlink in archive."
                    }
                    let rawTarget = String(cString: linkBuf)
                    if rawTarget.hasPrefix("/") {
                        return isKo ? "외부 절대 경로를 가리키는 심볼릭 링크를 차단했습니다." : "Blocked symlink pointing to absolute path."
                    }
                    let parent = URL(fileURLWithPath: currentPath).deletingLastPathComponent()
                    let resolvedTarget = parent.appendingPathComponent(rawTarget).resolvingSymlinksInPath().standardizedFileURL.path
                    // Symlink must remain strictly inside its own top-level subtree (not merely stagingDir)
                    // so moving top-level items individually or renaming on collision can never redirect it.
                    let insideOwnSubtree = (resolvedTarget == topPath || resolvedTarget.hasPrefix(topPrefix))
                    let insideStaging = (resolvedTarget == canonicalRoot || resolvedTarget.hasPrefix(rootPrefix))
                    if !insideOwnSubtree || !insideStaging {
                        return isKo ? "대상 폴더 바깥을 가리키는 심볼릭 링크를 차단했습니다." : "Blocked symlink escaping its extracted folder."
                    }
                case S_IFREG, S_IFDIR:
                    var desiredMode = (st.st_mode & 0o7777) & ~mode_t(0o6000)
                    // Ensure extracted directories are owner-traversable so security walk & quarantine cannot be bypassed.
                    if fileType == S_IFDIR && (desiredMode & 0o700) != 0o700 {
                        desiredMode |= 0o700
                    }
                    if desiredMode != (st.st_mode & 0o7777) {
                        _ = chmod(currentPath, desiredMode)
                    }
                    if fileType == S_IFDIR {
                        guard let names = try? FileManager.default.contentsOfDirectory(atPath: currentPath) else {
                            return isKo ? "추출된 하위 폴더를 열람할 수 없어 안전 검사를 중단했습니다." : "Could not enumerate extracted directory for safety verification."
                        }
                        for name in names {
                            stack.append((currentPath as NSString).appendingPathComponent(name))
                        }
                    }
                default:
                    break
                }
            }
        }
        return nil
    }

    /// Propagates `com.apple.quarantine` extended attribute from the resolved source archive onto every
    /// extracted regular file and directory (never following symlinks). Returns `false` if the source
    /// archive was quarantined and propagating the attribute failed on any extracted item (fail closed).
    private func propagateQuarantine(from sourceArchive: URL, toTreeRoot rootDir: URL) -> Bool {
        let attrName = "com.apple.quarantine"
        // Follow symlinks on the INPUT archive so a symlink to a quarantined download still inherits quarantine.
        let resolvedSourcePath = sourceArchive.resolvingSymlinksInPath().path
        let size = getxattr(resolvedSourcePath, attrName, nil, 0, 0, 0)
        if size < 0 {
            return errno == ENOATTR
        }
        guard size > 0 else { return true }
        guard size <= 4096 else { return false }
        var buf = [UInt8](repeating: 0, count: size)
        let readLen = getxattr(resolvedSourcePath, attrName, &buf, size, 0, 0)
        guard readLen == size else { return false }

        var stack: [String] = [rootDir.path]
        while let path = stack.popLast() {
            var st = stat()
            guard lstat(path, &st) == 0 else { return false }
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFREG || fileType == S_IFDIR {
                if setxattr(path, attrName, buf, buf.count, 0, XATTR_NOFOLLOW) != 0 {
                    return false
                }
            }
            if fileType == S_IFDIR {
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
                    return false
                }
                for name in names {
                    stack.append((path as NSString).appendingPathComponent(name))
                }
            }
        }
        return true
    }

    /// Streams single-stream decompressor output (`.gz`, `.bz2`, `.xz`, `.zst`) directly to disk
    /// with O(1) memory, responsive poll-based cancellation & timeout, and 64 GiB / disk-budget enforcement.
    private func decompressSingleStreamToFile(
        executable: String,
        archiveURL: URL,
        outputFile: URL,
        destinationDir: URL,
        isKo: Bool
    ) -> ArchiveOperationError? {
        let fm = FileManager.default
        guard fm.createFile(atPath: outputFile.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let outHandle = try? FileHandle(forWritingTo: outputFile) else {
            return .message(isKo ? "임시 출력 파일을 생성할 수 없습니다." : "Could not create staged output file.")
        }
        defer { try? outHandle.close() }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = ["-dc", archiveURL.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return .message(error.localizedDescription)
        }

        let maxBytes: UInt64 = {
            var cap = ArchiveSecurityPolicy.maxAbsoluteUncompressedBytes
            if let avail = availableDiskSpace(at: destinationDir) {
                cap = min(cap, (avail / 10) * 9)
            }
            return cap
        }()

        let readFD = outPipe.fileHandleForReading.fileDescriptor
        let oldFlags = fcntl(readFD, F_GETFL, 0)
        if oldFlags >= 0 { _ = fcntl(readFD, F_SETFL, oldFlags | O_NONBLOCK) }

        var rawBuf = [UInt8](repeating: 0, count: 65_536)
        var totalWritten: UInt64 = 0
        var streamError: ArchiveOperationError?
        let deadline = Date().addingTimeInterval(300)

        while true {
            if isCancelled() {
                proc.terminate()
                streamError = .cancelled
                break
            }
            if Date() >= deadline {
                proc.terminate()
                streamError = .message(isKo ? "압축 해제 시간이 초과되었습니다." : "Decompression timed out.")
                break
            }
            var pfd = pollfd(fd: readFD, events: Int16(POLLIN | POLLHUP), revents: 0)
            let pr = Darwin.poll(&pfd, 1, 100)
            if pr == 0 {
                if !proc.isRunning { break }
                continue
            }
            if pr < 0 {
                if errno == EINTR { continue }
                break
            }
            let n = rawBuf.withUnsafeMutableBytes { buf in
                Darwin.read(readFD, buf.baseAddress, buf.count)
            }
            if n == 0 {
                break
            }
            if n < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                break
            }
            totalWritten &+= UInt64(n)
            if totalWritten > maxBytes {
                proc.terminate()
                streamError = .message(isKo
                    ? "압축 해제 용량이 안전 한도를 초과해 중단했습니다."
                    : "Decompressed stream exceeded safety size limit.")
                break
            }
            do {
                try outHandle.write(contentsOf: rawBuf[0..<n])
            } catch {
                proc.terminate()
                streamError = .message(error.localizedDescription)
                break
            }
        }

        if proc.isRunning {
            proc.terminate()
            let waitEnd = Date().addingTimeInterval(0.5)
            while proc.isRunning && Date() < waitEnd {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if proc.isRunning {
                _ = kill(proc.processIdentifier, SIGKILL)
            }
        }
        proc.waitUntilExit()
        try? outPipe.fileHandleForReading.close()
        if let streamError {
            try? fm.removeItem(at: outputFile)
            return streamError
        }
        guard proc.terminationStatus == 0 else {
            try? fm.removeItem(at: outputFile)
            return .message(isKo ? "단일 압축 파일 해제에 실패했습니다." : "Failed to decompress single-stream file.")
        }
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: outputFile.path)
        return nil
    }

    /// Moves `source` into `directory` atomically using `renamex_np(..., RENAME_EXCL)` so existing
    /// files can never be clobbered even under concurrent Finder operations.
    private func moveAtomicallyWithExclusion(
        from source: URL,
        toDirectory directory: URL,
        preferredName: String,
        isDirectory: Bool
    ) -> URL? {
        for attempt in 0..<20 {
            let candidate = ArchiveSecurityPolicy.uniqueDestinationURL(
                in: directory,
                preferredName: attempt == 0 ? preferredName : "\(preferredName) \(attempt + 1)",
                isDirectory: isDirectory
            )
            let rc = renamex_np(source.path, candidate.path, UInt32(RENAME_EXCL))
            if rc == 0 {
                return candidate
            }
            if errno != EEXIST {
                break
            }
        }
        return nil
    }

    // MARK: - PTY Process Execution & Parsers

    private struct PTYExecOutput {
        let exit_code: Int32
        let timed_out: Bool
        let cancelled: Bool
        let truncated: Bool
        let wrong_password_detected: Bool
        let passwords_sent: Int32
        let output: String
    }

    private func runPTY(
        executable: String,
        arguments: [String],
        workingDir: String?,
        password: String?,
        maxPasswordPrompts: Int32,
        timeoutMs: Int32
    ) -> PTYExecOutput {
        let allArgs = [executable] + arguments
        var cArgs: [UnsafeMutablePointer<CChar>?] = allArgs.map { strdup($0) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs {
                if let ptr { free(ptr) }
            }
        }

        var pwBytes: [UInt8] = password.map { Array($0.utf8) } ?? []
        defer {
            if !pwBytes.isEmpty {
                pwBytes.withUnsafeMutableBytes { raw in
                    macsuite_wipe_memory(raw.baseAddress, raw.count)
                }
            }
        }

        let outCap: Int32 = 2 * 1024 * 1024
        var outBuf = [CChar](repeating: 0, count: Int(outCap))

        let cancelPtr = self.cancelFlagPtr
        let rawRes: MacSuitePTYRunResult = executable.withCString { execPtr in
            let invokeWithDir: (UnsafePointer<CChar>?) -> MacSuitePTYRunResult = { dirPtr in
                cArgs.withUnsafeMutableBufferPointer { argvBuf in
                    if pwBytes.isEmpty {
                        return macsuite_pty_run_with_password(
                            execPtr,
                            argvBuf.baseAddress,
                            dirPtr,
                            nil,
                            0,
                            maxPasswordPrompts,
                            timeoutMs,
                            cancelPtr,
                            &outBuf,
                            outCap
                        )
                    }
                    return pwBytes.withUnsafeBufferPointer { pwBuf in
                        macsuite_pty_run_with_password(
                            execPtr,
                            argvBuf.baseAddress,
                            dirPtr,
                            pwBuf.baseAddress,
                            pwBuf.count,
                            maxPasswordPrompts,
                            timeoutMs,
                            cancelPtr,
                            &outBuf,
                            outCap
                        )
                    }
                }
            }
            if let workingDir {
                return workingDir.withCString { invokeWithDir($0) }
            }
            return invokeWithDir(nil)
        }

        let outputString = String(cString: outBuf)
        return PTYExecOutput(
            exit_code: rawRes.exit_code,
            timed_out: rawRes.timed_out,
            cancelled: rawRes.cancelled,
            truncated: rawRes.truncated,
            wrong_password_detected: rawRes.wrong_password_detected,
            passwords_sent: rawRes.passwords_sent,
            output: outputString
        )
    }

    private func availableDiskSpace(at url: URL) -> UInt64? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else {
            return nil
        }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return UInt64(important)
        }
        if let basic = values.volumeAvailableCapacity, basic > 0 {
            return UInt64(basic)
        }
        return nil
    }

    private func beginJob(label: String) -> Bool {
        guard !isBusy else { return false }
        resetCancelFlag()
        isBusy = true
        progressLabel = label
        errorMessage = nil
        statusMessage = nil
        return true
    }

    private func finishJob(status: String?, error: String?) {
        isBusy = false
        progressLabel = ""
        statusMessage = status
        errorMessage = error
    }

    private func recordRecent(summary: String, outputs: [URL]) {
        let entry = ArchiveRecentResult(
            summary: summary,
            outputPaths: outputs.map(\.path),
            timestamp: Date()
        )
        recentResults.insert(entry, at: 0)
        if recentResults.count > 12 {
            recentResults = Array(recentResults.prefix(12))
        }
    }
}

private extension Result where Failure == ArchiveOperationError {
    static func cancelledResult() -> Result<Success, ArchiveOperationError> {
        .failure(.cancelled)
    }
}
