// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Darwin
import Foundation

struct ResumableDownloadTaskView: Identifiable, Equatable {
    enum State: Equatable {
        case probing
        case downloading
        case paused
        case completed(URL)
        case failed(String)
    }

    let id: String
    let sourceURL: String
    let fileName: String
    let destinationDir: String
    let totalBytes: UInt64
    let downloadedBytes: UInt64
    let completedChunks: Int
    let totalChunks: Int
    let bytesPerSecond: Double
    let state: State

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(downloadedBytes) / Double(totalBytes))
    }

    var formattedProgress: String {
        let done = ByteCountFormatter.string(fromByteCount: Int64(min(downloadedBytes, UInt64(Int64.max))), countStyle: .file)
        if totalBytes > 0 {
            let tot = ByteCountFormatter.string(fromByteCount: Int64(min(totalBytes, UInt64(Int64.max))), countStyle: .file)
            return "\(done) / \(tot)"
        }
        return done
    }

    var formattedSpeed: String? {
        guard bytesPerSecond >= 1024 else { return nil }
        let s = ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file)
        return "\(s)/s"
    }
}

/// Multi-connection segmented, auto-retrying, crash-resumable downloader for MacSuite share links
/// (Cloudflare Quick Tunnel, Tailscale Funnel/Tailnet, LAN) and any HTTP/HTTPS Range-capable URL.
final class ResumableDownloadService: ObservableObject {
    static let shared = ResumableDownloadService()

    @Published private(set) var tasks: [ResumableDownloadTaskView] = []
    @Published var downloadDirectory: String {
        didSet {
            UserDefaults.standard.set(downloadDirectory, forKey: DefaultsKey.resumableDownloadDirectory)
        }
    }
    @Published var concurrency: Int {
        didSet {
            let clamped = ResumableDownloadSupport.clampConcurrency(concurrency)
            if concurrency != clamped { concurrency = clamped; return }
            UserDefaults.standard.set(clamped, forKey: DefaultsKey.resumableDownloadConcurrency)
        }
    }

    private final class ActiveJob {
        let id: String
        let sourceURLString: String
        let downloadURL: URL
        let destinationDir: URL
        let partURL: URL
        let checkpointURL: URL
        var fileName: String
        var totalBytes: UInt64 = 0
        var etag: String?
        var chunkSize: UInt64 = 8 * 1024 * 1024
        var totalChunks: Int = 0
        var completedChunks: Set<Int> = []
        var downloadedBytes: UInt64 = 0
        var state: ResumableDownloadTaskView.State = .probing
        var speedBytesPerSec: Double = 0
        var lastSpeedSampleTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
        var lastSpeedSampleBytes: UInt64 = 0
        var cancelRequested: Bool = false
        var pauseRequested: Bool = false
        var workerTask: Task<Void, Never>?

        init(id: String, sourceURLString: String, downloadURL: URL, destinationDir: URL, fileName: String) {
            self.id = id
            self.sourceURLString = sourceURLString
            self.downloadURL = downloadURL
            self.destinationDir = destinationDir
            self.fileName = fileName
            self.partURL = ResumableDownloadSupport.partFileURL(in: destinationDir, for: downloadURL)
            self.checkpointURL = ResumableDownloadSupport.checkpointFileURL(in: destinationDir, for: downloadURL)
        }
    }

    private let lock = NSLock()
    private var jobs: [String: ActiveJob] = [:]
    private var jobOrder: [String] = []
    private var pendingCleanupTasks: [String: Task<Void, Never>] = [:]
    private let session: URLSession
    private let singleStreamSession: URLSession

    private init() {
        let savedDir = UserDefaults.standard.string(forKey: DefaultsKey.resumableDownloadDirectory) ?? ""
        if !savedDir.isEmpty && FileManager.default.fileExists(atPath: savedDir) {
            self.downloadDirectory = savedDir
        } else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads", isDirectory: true)
            self.downloadDirectory = downloads.path
        }
        let savedConc = UserDefaults.standard.integer(forKey: DefaultsKey.resumableDownloadConcurrency)
        self.concurrency = savedConc > 0
            ? ResumableDownloadSupport.clampConcurrency(savedConc)
            : ResumableDownloadSupport.defaultConcurrency

        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 300
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        self.session = URLSession(configuration: cfg)

        let singleCfg = URLSessionConfiguration.ephemeral
        singleCfg.waitsForConnectivity = true
        singleCfg.timeoutIntervalForRequest = 60
        // Whole-file single-stream transfers (e.g. large one-time links without Range) must not abort at 5 minutes.
        singleCfg.timeoutIntervalForResource = 86_400
        singleCfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        self.singleStreamSession = URLSession(configuration: singleCfg)

        restorePendingCheckpoints()
    }

    // MARK: - Public API

    @discardableResult
    func startDownload(rawURL: String) -> String? {
        let isKo = L10n.shared.language == .ko
        guard let normalizedURL = ResumableDownloadSupport.normalizedDownloadURL(from: rawURL) else {
            return isKo
                ? "올바른 HTTP/HTTPS 공유 주소를 입력해 주세요."
                : "Please enter a valid HTTP or HTTPS download URL."
        }
        let destDir = URL(fileURLWithPath: downloadDirectory, isDirectory: true)
        guard FileManager.default.isWritableFile(atPath: destDir.path) else {
            return isKo ? "저장 폴더에 쓰기 권한이 없습니다." : "Save folder is not writable."
        }

        // If an identical paused/failed job already exists, resume it cleanly!
        let existingID: String? = lock.withLock {
            jobs.values.first(where: { $0.downloadURL == normalizedURL })?.id
        }
        if let existingID {
            resumeDownload(id: existingID)
            return nil
        }

        let id = UUID().uuidString
        let initialName = ResumableDownloadSupport.sanitizedFilename(contentDisposition: nil, url: normalizedURL)
        let job = ActiveJob(
            id: id,
            sourceURLString: rawURL.trimmingCharacters(in: .whitespacesAndNewlines),
            downloadURL: normalizedURL,
            destinationDir: destDir,
            fileName: initialName
        )
        lock.withLock {
            jobs[id] = job
            jobOrder.insert(id, at: 0)
        }
        publishTasks()
        launchWorker(for: job)
        return nil
    }

    func pauseDownload(id: String) {
        let taskToCancel: Task<Void, Never>? = lock.withLock {
            guard let job = jobs[id] else { return nil }
            switch job.state {
            case .probing, .downloading:
                job.pauseRequested = true
                job.state = .paused
                job.speedBytesPerSec = 0
                return job.workerTask
            case .paused, .completed, .failed:
                return nil
            }
        }
        taskToCancel?.cancel()
        publishTasks()
    }

    func resumeDownload(id: String) {
        let job: ActiveJob? = lock.withLock {
            guard let j = jobs[id] else { return nil }
            switch j.state {
            case .downloading, .probing, .completed:
                return nil
            case .paused, .failed:
                j.pauseRequested = false
                j.cancelRequested = false
                j.state = .probing
                return j
            }
        }
        guard let job else { return }
        publishTasks()
        launchWorker(for: job)
    }

    func cancelAndRemoveDownload(id: String, deletePartial: Bool = true) {
        let removed: ActiveJob? = lock.withLock {
            guard let job = jobs.removeValue(forKey: id) else { return nil }
            job.cancelRequested = true
            job.workerTask?.cancel()
            jobOrder.removeAll { $0 == id }
            return job
        }
        publishTasks()
        if deletePartial, let removed {
            let storageKey = ResumableDownloadSupport.transferStorageKey(for: removed.downloadURL)
            let taskToAwait = lock.withLock { removed.workerTask }
            let partURL = removed.partURL
            let checkpointURL = removed.checkpointURL
            let priorCleanup = lock.withLock { pendingCleanupTasks[storageKey] }
            let cleanupTask = Task.detached(priority: .utility) { [weak self] in
                // Wait for any prior cleanup and the cancelled worker before removing partial files.
                _ = await priorCleanup?.value
                _ = await taskToAwait?.value
                try? FileManager.default.removeItem(at: partURL)
                try? FileManager.default.removeItem(at: checkpointURL)
                _ = self?.lock.withLock { () -> Void in
                    // Keep map tidy once cleanup finishes (only if not replaced by a newer cleanup).
                    if self?.pendingCleanupTasks[storageKey]?.isCancelled == false {
                        self?.pendingCleanupTasks.removeValue(forKey: storageKey)
                    }
                }
            }
            lock.withLock {
                pendingCleanupTasks[storageKey] = cleanupTask
            }
        }
    }

    func pauseAllForAppExit() {
        let runningTasks: [Task<Void, Never>] = lock.withLock {
            var list: [Task<Void, Never>] = []
            for job in jobs.values {
                switch job.state {
                case .probing, .downloading:
                    job.pauseRequested = true
                    job.state = .paused
                    if let t = job.workerTask { list.append(t) }
                case .paused, .completed, .failed:
                    break
                }
            }
            return list
        }
        for t in runningTasks { t.cancel() }
    }

    func openDownloadFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: downloadDirectory, isDirectory: true))
    }

    // MARK: - Checkpoint Restoration

    private func restorePendingCheckpoints() {
        let dir = URL(fileURLWithPath: downloadDirectory, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        let decoder = JSONDecoder()
        for url in files where url.lastPathComponent.hasSuffix(ResumableDownloadSupport.checkpointFileSuffix) {
            guard let data = try? Data(contentsOf: url),
                  let cp = try? decoder.decode(ResumableDownloadCheckpoint.self, from: data),
                  let dlURL = URL(string: cp.downloadURL) else { continue }
            let expectedCPURL = ResumableDownloadSupport.checkpointFileURL(in: dir, for: dlURL)
            guard url.standardizedFileURL == expectedCPURL.standardizedFileURL else {
                // Stale/legacy checkpoint with non-canonical filename: remove only this stray checkpoint,
                // never touch another active task's canonical .macsuite-part file.
                try? FileManager.default.removeItem(at: url)
                continue
            }
            let partURL = ResumableDownloadSupport.partFileURL(in: dir, for: dlURL)
            let partSize = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.uint64Value
            guard partSize == cp.totalBytes,
                  ResumableDownloadSupport.isStrongETag(cp.etag) else {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: partURL)
                continue
            }
            let id = UUID().uuidString
            let job = ActiveJob(
                id: id,
                sourceURLString: cp.sourceURL,
                downloadURL: dlURL,
                destinationDir: dir,
                fileName: cp.fileName
            )
            job.totalBytes = cp.totalBytes
            job.etag = cp.etag
            job.chunkSize = cp.chunkSize
            job.totalChunks = cp.chunkCount
            job.completedChunks = Set(cp.completedChunks)
            job.downloadedBytes = cp.completedByteCount
            job.state = .paused
            lock.withLock {
                jobs[id] = job
                jobOrder.append(id)
            }
        }
        publishTasks()
    }

    // MARK: - Segmented Download Worker

    private func launchWorker(for job: ActiveJob) {
        let workersCount = ResumableDownloadSupport.clampConcurrency(concurrency)
        let storageKey = ResumableDownloadSupport.transferStorageKey(for: job.downloadURL)
        lock.withLock {
            let previousWorker = job.workerTask
            let pendingCleanup = pendingCleanupTasks[storageKey]
            let worker = Task.detached(priority: .userInitiated) { [weak self] in
                // Serialize pause -> resume AND cancel-cleanup -> re-start transitions strictly so no two
                // tasks ever overlap on the same URL-keyed .macsuite-part / .macsuite-resume.json files.
                _ = await pendingCleanup?.value
                _ = await previousWorker?.value
                guard let self else { return }
                let aborted = self.lock.withLock { job.pauseRequested || job.cancelRequested }
                if aborted || Task.isCancelled { return }
                await self.runDownloadJob(job, maxWorkers: workersCount)
            }
            job.workerTask = worker
        }
    }

    private struct ProbeResult {
        let fileName: String
        let totalBytes: UInt64
        let etag: String?
        let supportsRanges: Bool
    }

    private func probeRemote(url: URL) async throws -> ProbeResult {
        // Try HEAD first
        var headReq = URLRequest(url: url)
        headReq.httpMethod = "HEAD"
        headReq.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let (_, resp) = try? await session.data(for: headReq),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            let lenStr = http.value(forHTTPHeaderField: "Content-Length") ?? ""
            let total = UInt64(lenStr) ?? 0
            let acceptRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            let etag = http.value(forHTTPHeaderField: "ETag")
            let cd = http.value(forHTTPHeaderField: "Content-Disposition")
            let name = ResumableDownloadSupport.sanitizedFilename(contentDisposition: cd, url: url)
            if total > 0 {
                return ProbeResult(fileName: name, totalBytes: total, etag: etag, supportsRanges: acceptRanges)
            }
        }

        // Fallback: 1-byte Range GET (`bytes=0-0`) for servers that omit Content-Length on HEAD
        var rangeReq = URLRequest(url: url)
        rangeReq.httpMethod = "GET"
        rangeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        rangeReq.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (_, resp) = try await session.data(for: rangeReq)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "ResumableDownload", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP response"])
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "ResumableDownload", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        let cd = http.value(forHTTPHeaderField: "Content-Disposition")
        let name = ResumableDownloadSupport.sanitizedFilename(contentDisposition: cd, url: url)
        let etag = http.value(forHTTPHeaderField: "ETag")
        if http.statusCode == 206,
           let parsed = ResumableDownloadSupport.parseContentRange(http.value(forHTTPHeaderField: "Content-Range")) {
            return ProbeResult(fileName: name, totalBytes: parsed.total, etag: etag, supportsRanges: true)
        }
        let lenStr = http.value(forHTTPHeaderField: "Content-Length") ?? ""
        let total = UInt64(lenStr) ?? 0
        return ProbeResult(fileName: name, totalBytes: total, etag: etag, supportsRanges: false)
    }

    private func runDownloadJob(_ job: ActiveJob, maxWorkers: Int) async {
        let isKo = L10n.shared.language == .ko
        do {
            let probe = try await probeRemote(url: job.downloadURL)
            if Task.isCancelled { return }

            let finalFileName = probe.fileName
            let partURL = job.partURL
            let cpURL = job.checkpointURL

            // Fallback to single-stream download when server does not support Range, totalBytes is unknown,
            // or a strong ETag validator is unavailable (prevents mixing chunks if remote file mutates in flight).
            if !probe.supportsRanges || probe.totalBytes == 0 || !ResumableDownloadSupport.isStrongETag(probe.etag) {
                try await runSingleStreamDownload(job: job, fileName: finalFileName, partURL: partURL, totalBytes: probe.totalBytes)
                return
            }

            // Load existing checkpoint ONLY when normalized URL, totalBytes, strong ETag,
            // and on-disk part file size all match strictly; otherwise start clean.
            let chunkSize: UInt64
            let completedSet: Set<Int>
            let existingCP: ResumableDownloadCheckpoint? = {
                guard let data = try? Data(contentsOf: cpURL),
                      let cp = try? JSONDecoder().decode(ResumableDownloadCheckpoint.self, from: data) else {
                    return nil
                }
                let onDiskPartSize = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.uint64Value
                guard ResumableDownloadSupport.canResume(
                    checkpoint: cp,
                    downloadURL: job.downloadURL,
                    remoteTotalBytes: probe.totalBytes,
                    remoteETag: probe.etag,
                    existingPartFileSize: onDiskPartSize
                ) else {
                    return nil
                }
                return cp
            }()

            // Free disk space pre-check: fresh downloads need totalBytes + 64 MiB headroom;
            // resumes reuse the already-preallocated part file and only need 64 MiB headroom.
            let requiredSpace: UInt64 = (existingCP != nil)
                ? (64 * 1024 * 1024)
                : (probe.totalBytes &+ (64 * 1024 * 1024))
            if let freeBytes = Self.availableDiskSpace(at: job.destinationDir),
               requiredSpace > freeBytes {
                let reqStr = ByteCountFormatter.string(fromByteCount: Int64(min(requiredSpace, UInt64(Int64.max))), countStyle: .file)
                throw NSError(domain: "ResumableDownload", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: isKo
                        ? "저장 공간이 부족합니다 (필요: \(reqStr))."
                        : "Insufficient disk space (need \(reqStr))."
                ])
            }

            if let existingCP {
                chunkSize = existingCP.chunkSize
                completedSet = Set(existingCP.completedChunks)
            } else {
                try? FileManager.default.removeItem(at: partURL)
                try? FileManager.default.removeItem(at: cpURL)
                chunkSize = ResumableDownloadSupport.chunkSize(for: probe.totalBytes)
                completedSet = []
            }

            let allChunks = ResumableDownloadSupport.planChunks(totalBytes: probe.totalBytes, chunkSize: chunkSize)

            // Open or create part file and preallocate exact totalBytes with ftruncate.
            let fd = open(partURL.path, O_RDWR | O_CREAT, 0o600)
            guard fd >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            defer { _ = close(fd) }

            var st = stat()
            guard fstat(fd, &st) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let currentSize = UInt64(max(0, st.st_size))
            if currentSize != probe.totalBytes {
                guard existingCP == nil else {
                    throw NSError(domain: "ResumableDownload", code: 9, userInfo: [
                        NSLocalizedDescriptionKey: isKo ? "임시 파일 크기가 변경되어 재개할 수 없습니다." : "Partial file size changed unexpectedly."
                    ])
                }
                guard ftruncate(fd, off_t(probe.totalBytes)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ENOSPC)
                }
            }

            var checkpoint = ResumableDownloadCheckpoint(
                sourceURL: job.sourceURLString,
                downloadURL: job.downloadURL.absoluteString,
                fileName: finalFileName,
                totalBytes: probe.totalBytes,
                etag: probe.etag,
                chunkSize: chunkSize,
                chunkCount: allChunks.count,
                completedChunks: Array(completedSet).sorted(),
                createdAt: existingCP?.createdAt ?? Date(),
                updatedAt: Date()
            )
            try Self.writeCheckpointAtomically(checkpoint, to: cpURL)

            lock.withLock {
                job.fileName = finalFileName
                job.totalBytes = probe.totalBytes
                job.etag = probe.etag
                job.chunkSize = chunkSize
                job.totalChunks = allChunks.count
                job.completedChunks = completedSet
                job.downloadedBytes = checkpoint.completedByteCount
                job.lastSpeedSampleTime = CFAbsoluteTimeGetCurrent()
                job.lastSpeedSampleBytes = job.downloadedBytes
                job.state = .downloading
            }
            publishTasks()

            let pendingChunks = allChunks.filter { !completedSet.contains($0.index) }
            let queueLock = NSLock()
            var nextPendingIdx = 0
            var firstError: Error?

            let workerCount = min(maxWorkers, max(1, pendingChunks.count))
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<workerCount {
                    group.addTask { [weak self] in
                        guard let self else { return }
                        while !Task.isCancelled {
                            let chunk: ResumableDownloadChunk? = queueLock.withLock {
                                if firstError != nil || nextPendingIdx >= pendingChunks.count { return nil }
                                let c = pendingChunks[nextPendingIdx]
                                nextPendingIdx += 1
                                return c
                            }
                            guard let chunk else { return }
                            do {
                                let data = try await self.downloadChunkWithRetry(
                                    url: job.downloadURL,
                                    chunk: chunk,
                                    totalBytes: probe.totalBytes,
                                    etag: probe.etag
                                )
                                // Strict durability ordering: pwrite -> verified fsync -> atomic checkpoint commit.
                                try Self.pwriteAll(fd: fd, data: data, offset: chunk.start)
                                guard fsync(fd) == 0 else {
                                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                                }

                                try queueLock.withLock {
                                    checkpoint.completedChunks.append(chunk.index)
                                    checkpoint.updatedAt = Date()
                                    try Self.writeCheckpointAtomically(checkpoint, to: cpURL)
                                }

                                self.lock.withLock {
                                    job.completedChunks.insert(chunk.index)
                                    job.downloadedBytes = min(job.totalBytes, job.downloadedBytes &+ UInt64(data.count))
                                    let now = CFAbsoluteTimeGetCurrent()
                                    let dt = now - job.lastSpeedSampleTime
                                    if dt >= 0.4 {
                                        let delta = job.downloadedBytes >= job.lastSpeedSampleBytes
                                            ? (job.downloadedBytes - job.lastSpeedSampleBytes) : 0
                                        job.speedBytesPerSec = Double(delta) / dt
                                        job.lastSpeedSampleTime = now
                                        job.lastSpeedSampleBytes = job.downloadedBytes
                                    }
                                }
                                self.publishTasks()
                            } catch {
                                queueLock.withLock {
                                    if firstError == nil { firstError = error }
                                }
                                return
                            }
                        }
                    }
                }
            }

            let (isPaused, isCancelled) = lock.withLock { (job.pauseRequested, job.cancelRequested) }
            if isPaused || isCancelled || Task.isCancelled {
                if isPaused {
                    lock.withLock {
                        job.state = .paused
                        job.speedBytesPerSec = 0
                    }
                    publishTasks()
                }
                return
            }

            if let err = firstError {
                throw err
            }

            guard checkpoint.isComplete else {
                throw NSError(domain: "ResumableDownload", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: isKo ? "일부 분할 조각이 완료되지 않았습니다." : "Download incomplete."
                ])
            }

            // Finalize: verified fsync, apply quarantine xattr, atomic RENAME_EXCL to unique destination path.
            guard fsync(fd) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            Self.applyQuarantineXattr(to: partURL, sourceURL: job.downloadURL)
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: partURL.path)

            guard let finalURL = Self.commitPartAtomically(partURL: partURL, directory: job.destinationDir, preferredName: finalFileName) else {
                throw NSError(domain: "ResumableDownload", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: isKo ? "다운로드 파일을 최종 이름으로 저장하지 못했습니다." : "Could not finalize downloaded file."
                ])
            }
            try? FileManager.default.removeItem(at: cpURL)

            lock.withLock {
                job.downloadedBytes = job.totalBytes
                job.speedBytesPerSec = 0
                job.state = .completed(finalURL)
            }
            publishTasks()
            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([finalURL])
            }
        } catch {
            let (isPaused, isCancelled) = lock.withLock { (job.pauseRequested, job.cancelRequested) }
            if isPaused || isCancelled || Task.isCancelled { return }
            lock.withLock {
                job.speedBytesPerSec = 0
                job.state = .failed(error.localizedDescription)
            }
            publishTasks()
        }
    }

    private func downloadChunkWithRetry(
        url: URL,
        chunk: ResumableDownloadChunk,
        totalBytes: UInt64,
        etag: String?
    ) async throws -> Data {
        var lastError: Error = NSError(domain: "ResumableDownload", code: 5, userInfo: [NSLocalizedDescriptionKey: "Chunk failed"])
        for attempt in 1...ResumableDownloadSupport.maxRetriesPerChunk {
            if Task.isCancelled { throw CancellationError() }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("bytes=\(chunk.start)-\(chunk.end)", forHTTPHeaderField: "Range")
            req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if let etag, !etag.isEmpty {
                req.setValue(etag, forHTTPHeaderField: "If-Range")
            }
            do {
                // Stream headers first via bytes(for:) so a 200 OK full-file response (e.g. If-Range mismatch
                // when remote file changed) is rejected immediately without buffering gigabytes into memory.
                let (bytes, resp) = try await session.bytes(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw NSError(domain: "ResumableDownload", code: 6, userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP response"])
                }
                if http.statusCode == 404 || http.statusCode == 410 || http.statusCode == 403 {
                    throw NSError(domain: "ResumableDownload", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "Link expired or unavailable (HTTP \(http.statusCode))"
                    ])
                }
                let expectedLen = Int(chunk.length)
                guard http.statusCode == 206,
                      let parsedCR = ResumableDownloadSupport.parseContentRange(http.value(forHTTPHeaderField: "Content-Range")),
                      parsedCR.start == chunk.start,
                      parsedCR.end == chunk.end,
                      parsedCR.total == totalBytes else {
                    if http.statusCode == 200 {
                        // Remote file changed or proxy downgraded Range: abort immediately without retry storm.
                        throw NSError(domain: "ResumableDownload", code: 412, userInfo: [
                            NSLocalizedDescriptionKey: "Remote file changed during transfer (HTTP 200 instead of 206)"
                        ])
                    }
                    lastError = NSError(domain: "ResumableDownload", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "Unexpected range response (HTTP \(http.statusCode))"
                    ])
                    let delay = ResumableDownloadSupport.retryDelaySeconds(attempt: attempt)
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    continue
                }

                var data = Data()
                data.reserveCapacity(expectedLen)
                var iter = bytes.makeAsyncIterator()
                while let byte = try await iter.next() {
                    if Task.isCancelled { throw CancellationError() }
                    data.append(byte)
                    if data.count > expectedLen {
                        throw NSError(domain: "ResumableDownload", code: 416, userInfo: [
                            NSLocalizedDescriptionKey: "Chunk exceeded expected byte length"
                        ])
                    }
                }
                if ResumableDownloadSupport.validatePartialChunkResponse(
                    statusCode: http.statusCode,
                    contentRangeHeader: http.value(forHTTPHeaderField: "Content-Range"),
                    receivedByteCount: data.count,
                    expectedStart: chunk.start,
                    expectedEnd: chunk.end,
                    expectedTotal: totalBytes
                ) {
                    return data
                }
                lastError = NSError(domain: "ResumableDownload", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "Incomplete chunk payload (\(data.count)/\(expectedLen) bytes)"
                ])
            } catch {
                if error is CancellationError { throw error }
                let ns = error as NSError
                if ns.domain == "ResumableDownload" && (ns.code == 404 || ns.code == 410 || ns.code == 403 || ns.code == 412) {
                    throw error
                }
                lastError = error
            }
            let delay = ResumableDownloadSupport.retryDelaySeconds(attempt: attempt)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        throw lastError
    }

    private func runSingleStreamDownload(job: ActiveJob, fileName: String, partURL: URL, totalBytes: UInt64) async throws {
        lock.withLock {
            job.fileName = fileName
            job.totalBytes = totalBytes
            job.totalChunks = 1
            job.completedChunks = []
            job.downloadedBytes = 0
            job.state = .downloading
        }
        publishTasks()

        var req = URLRequest(url: job.downloadURL)
        req.httpMethod = "GET"
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (tempURL, resp) = try await singleStreamSession.download(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw NSError(domain: "ResumableDownload", code: 7, userInfo: [NSLocalizedDescriptionKey: "Single-stream download failed"])
        }
        try? FileManager.default.removeItem(at: partURL)
        try FileManager.default.moveItem(at: tempURL, to: partURL)
        Self.applyQuarantineXattr(to: partURL, sourceURL: job.downloadURL)
        guard let finalURL = Self.commitPartAtomically(partURL: partURL, directory: job.destinationDir, preferredName: fileName) else {
            throw NSError(domain: "ResumableDownload", code: 8, userInfo: [NSLocalizedDescriptionKey: "Could not save downloaded file"])
        }
        let finalSize = (try? FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? UInt64) ?? totalBytes
        lock.withLock {
            job.totalBytes = finalSize
            job.downloadedBytes = finalSize
            job.completedChunks = [0]
            job.state = .completed(finalURL)
        }
        publishTasks()
        DispatchQueue.main.async {
            NSWorkspace.shared.activateFileViewerSelecting([finalURL])
        }
    }

    // MARK: - POSIX & UI Helpers

    private static func pwriteAll(fd: Int32, data: Data, offset: UInt64) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.pwrite(fd, base.advanced(by: written), raw.count - written, off_t(offset) + off_t(written))
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    private static func writeCheckpointAtomically(_ checkpoint: ResumableDownloadCheckpoint, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(checkpoint)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func commitPartAtomically(partURL: URL, directory: URL, preferredName: String) -> URL? {
        for attempt in 0..<200 {
            let candidate = ArchiveSecurityPolicy.uniqueDestinationURL(
                in: directory,
                preferredName: attempt == 0 ? preferredName : "\(preferredName) \(attempt + 1)",
                isDirectory: false
            )
            if renamex_np(partURL.path, candidate.path, UInt32(RENAME_EXCL)) == 0 {
                return candidate
            }
            if errno != EEXIST {
                break
            }
        }
        return nil
    }

    private static func applyQuarantineXattr(to fileURL: URL, sourceURL: URL) {
        let ts = String(format: "%08x", UInt32(Date().timeIntervalSince1970))
        let qVal = "0081;\(ts);MacSuite;"
        let bytes = Array(qVal.utf8)
        _ = setxattr(fileURL.path, "com.apple.quarantine", bytes, bytes.count, 0, XATTR_NOFOLLOW)
    }

    private static func availableDiskSpace(at url: URL) -> UInt64? {
        guard let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let cap = vals.volumeAvailableCapacityForImportantUsage, cap > 0 else {
            return nil
        }
        return UInt64(cap)
    }

    private func publishTasks() {
        let snapshot: [ResumableDownloadTaskView] = lock.withLock {
            jobOrder.compactMap { id in
                guard let job = jobs[id] else { return nil }
                return ResumableDownloadTaskView(
                    id: job.id,
                    sourceURL: job.sourceURLString,
                    fileName: job.fileName,
                    destinationDir: job.destinationDir.path,
                    totalBytes: job.totalBytes,
                    downloadedBytes: job.downloadedBytes,
                    completedChunks: job.completedChunks.count,
                    totalChunks: job.totalChunks,
                    bytesPerSecond: job.speedBytesPerSec,
                    state: job.state
                )
            }
        }
        DispatchQueue.main.async {
            self.tasks = snapshot
        }
    }
}
