// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CryptoKit
import Foundation

struct YouTubeRecentDownload: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let filePath: String
    let mode: YouTubeDownloadMode
    let finishedAt: Date
}

/// Native YouTube video/audio downloader backed by allowlisted `yt-dlp` (+ optional `ffmpeg`).
/// Zero shell invocation; includes 1-click SHA-256 verified standalone `yt-dlp_macos` installation.
final class YouTubeDownloaderService: ObservableObject {
    static let shared = YouTubeDownloaderService()

    enum State: Equatable {
        case idle
        case installingEngine(String)
        case downloading(title: String?, progress: Double?, detail: String)
        case finished(title: String, filePath: String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .installingEngine, .downloading: return true
            default: return false
            }
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var ytdlpPath: String?
    @Published private(set) var ytdlpVersion: String?
    @Published private(set) var ffmpegPath: String?
    @Published private(set) var recentDownloads: [YouTubeRecentDownload] = []

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.youtube-downloader", qos: .userInitiated)
    private let lock = NSLock()
    private var activeProcess: Process?
    private var cancelledByUser = false

    private init() {
        refreshBinaries()
    }

    static var defaultDownloadDirectory: String {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Downloads")
    }

    var saveDirectory: String {
        get {
            let stored = UserDefaults.standard.string(forKey: DefaultsKey.youtubeDownloadDirectory)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !stored.isEmpty, FileManager.default.fileExists(atPath: stored) {
                return stored
            }
            return Self.defaultDownloadDirectory
        }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.youtubeDownloadDirectory)
            objectWillChange.send()
        }
    }

    static var managedYTDLPURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return base
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("yt-dlp", isDirectory: false)
    }

    private static var candidateYTDLPPaths: [String] {
        [
            managedYTDLPURL.path,
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
        ]
    }

    private static let candidateFFmpegPaths: [String] = [
        "/opt/homebrew/bin/ffmpeg",
        "/usr/local/bin/ffmpeg",
    ]

    var isManagedEngineInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: Self.managedYTDLPURL.path)
    }

    func clipboardYouTubeURL() -> URL? {
        guard let str = NSPasteboard.general.string(forType: .string) else { return nil }
        return YouTubeDownloaderSupport.validatedURL(from: str)
    }

    func refreshBinaries() {
        let foundYTDLP = Self.candidateYTDLPPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
        let foundFFmpeg = Self.candidateFFmpegPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
        DispatchQueue.main.async {
            self.ytdlpPath = foundYTDLP
            self.ffmpegPath = foundFFmpeg
            if foundYTDLP == nil {
                self.ytdlpVersion = nil
            }
        }
        if let foundYTDLP {
            workQueue.async { [weak self] in
                let ver = Self.readVersion(binaryPath: foundYTDLP)
                DispatchQueue.main.async {
                    if self?.ytdlpPath == foundYTDLP {
                        self?.ytdlpVersion = ver
                    }
                }
            }
        }
    }

    func cancel() {
        lock.lock()
        cancelledByUser = true
        let proc = activeProcess
        lock.unlock()
        proc?.terminate()
    }

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: saveDirectory))
        }
    }

    func openSaveFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: saveDirectory))
    }

    /// Downloads the official standalone `yt-dlp_macos` universal binary from the latest
    /// GitHub release, verifies its exact SHA-256 against that release's `SHA2-256SUMS`,
    /// and installs it atomically into MacSuite's Application Support `bin/yt-dlp`.
    func installOrUpdateEngine(completion: ((Bool) -> Void)? = nil) {
        guard !state.isBusy else {
            completion?(false)
            return
        }
        state = .installingEngine("yt-dlp 최신 버전 확인 중…")

        let releaseAPI = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!
        var req = URLRequest(url: releaseAPI)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacSuite/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            guard let data, error == nil,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = try? JSONDecoder().decode(YTDLPRelease.self, from: data),
                  let binAsset = release.assets.first(where: { $0.name == "yt-dlp_macos" }),
                  let sumsAsset = release.assets.first(where: { $0.name == "SHA2-256SUMS" }) else {
                DispatchQueue.main.async {
                    self.state = .failed("yt-dlp 릴리스 정보를 불러오지 못했습니다.")
                    completion?(false)
                }
                return
            }

            let tag = release.tagName
            DispatchQueue.main.async {
                self.state = .installingEngine("yt-dlp \(tag) 체크섬 확인 중…")
            }

            URLSession.shared.dataTask(with: sumsAsset.browserDownloadURL) { sumsData, sumsResp, sumsErr in
                guard let sumsData, sumsErr == nil,
                      (sumsResp as? HTTPURLResponse)?.statusCode == 200,
                      let sumsText = String(data: sumsData, encoding: .utf8),
                      let expectedHash = YouTubeDownloaderSupport.expectedSHA256(forAsset: "yt-dlp_macos", inSumsText: sumsText) else {
                    DispatchQueue.main.async {
                        self.state = .failed("yt-dlp SHA-256 체크섬을 확인하지 못했습니다.")
                        completion?(false)
                    }
                    return
                }

                DispatchQueue.main.async {
                    self.state = .installingEngine("yt-dlp \(tag) 다운로드 중…")
                }

                let task = URLSession.shared.downloadTask(with: binAsset.browserDownloadURL) { tempURL, binResp, binErr in
                    guard let tempURL, binErr == nil,
                          (binResp as? HTTPURLResponse)?.statusCode == 200 else {
                        DispatchQueue.main.async {
                            self.state = .failed("yt-dlp 바이너리 다운로드에 실패했습니다.")
                            completion?(false)
                        }
                        return
                    }

                    do {
                        let binaryData = try Data(contentsOf: tempURL)
                        let digest = SHA256.hash(data: binaryData)
                        let actualHash = digest.map { String(format: "%02x", $0) }.joined()
                        guard actualHash == expectedHash else {
                            DispatchQueue.main.async {
                                self.state = .failed("yt-dlp SHA-256 무결성 검증에 실패했습니다.")
                                completion?(false)
                            }
                            return
                        }

                        let dest = Self.managedYTDLPURL
                        let dir = dest.deletingLastPathComponent()
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        let staged = dir.appendingPathComponent(".yt-dlp.new.\(UUID().uuidString)")
                        try binaryData.write(to: staged, options: .atomic)
                        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
                        if FileManager.default.fileExists(atPath: dest.path) {
                            _ = try FileManager.default.replaceItemAt(dest, withItemAt: staged)
                        } else {
                            try FileManager.default.moveItem(at: staged, to: dest)
                        }

                        DispatchQueue.main.async {
                            self.state = .idle
                            self.refreshBinaries()
                            completion?(true)
                        }
                    } catch {
                        DispatchQueue.main.async {
                            self.state = .failed("yt-dlp 설치 실패: \(error.localizedDescription)")
                            completion?(false)
                        }
                    }
                }
                task.resume()
            }.resume()
        }.resume()
    }

    func startDownload(
        rawURL: String,
        mode: YouTubeDownloadMode,
        videoQuality: YouTubeVideoQuality,
        audioFormat: YouTubeAudioFormat,
        allowPlaylist: Bool
    ) {
        guard !state.isBusy else { return }
        guard let url = YouTubeDownloaderSupport.validatedURL(from: rawURL) else {
            state = .failed("올바른 YouTube 주소가 아닙니다 (youtube.com / youtu.be).")
            return
        }

        let currentYTDLP = Self.candidateYTDLPPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let ytdlpBinary = currentYTDLP else {
            installOrUpdateEngine { [weak self] ok in
                guard ok, let self else { return }
                self.startDownload(
                    rawURL: rawURL,
                    mode: mode,
                    videoQuality: videoQuality,
                    audioFormat: audioFormat,
                    allowPlaylist: allowPlaylist
                )
            }
            return
        }

        let currentFFmpeg = Self.candidateFFmpegPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
        if mode == .audio && audioFormat.requiresFFmpeg && currentFFmpeg == nil {
            state = .failed("\(audioFormat.displayLabel) 변환에는 ffmpeg가 필요합니다 (M4A는 ffmpeg 없이 바로 가능, 또는 brew install ffmpeg).")
            return
        }

        let outDir = saveDirectory
        let ffmpegDir = currentFFmpeg.map { ($0 as NSString).deletingLastPathComponent }
        let args = YouTubeDownloaderSupport.buildArguments(
            url: url,
            mode: mode,
            videoQuality: videoQuality,
            audioFormat: audioFormat,
            allowPlaylist: allowPlaylist,
            outputDirectory: outDir,
            ffmpegDirectory: ffmpegDir
        )

        lock.lock()
        cancelledByUser = false
        lock.unlock()

        state = .downloading(title: nil, progress: nil, detail: "정보 확인 중…")

        workQueue.async { [weak self] in
            guard let self else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ytdlpBinary)
            proc.arguments = args
            proc.environment = [
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                "HOME": NSHomeDirectory(),
                "LANG": "en_US.UTF-8",
            ]

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            let parseLock = NSLock()
            var detectedTitle: String?
            var detectedFilePath: String?
            var lastErrorLine: String?
            var stdoutBuffer = Data()
            var stderrBuffer = Data()

            func handleLine(_ line: String, isStderr: Bool) {
                if let marker = YouTubeDownloaderSupport.parseMarker(line) {
                    parseLock.lock()
                    if marker.kind == "title" { detectedTitle = marker.value }
                    if marker.kind == "file" { detectedFilePath = marker.value }
                    let currentTitle = detectedTitle
                    parseLock.unlock()
                    if marker.kind == "title" {
                        DispatchQueue.main.async {
                            if case let .downloading(_, prog, detail) = self.state {
                                self.state = .downloading(title: currentTitle, progress: prog, detail: detail)
                            }
                        }
                    }
                    return
                }
                if let prog = YouTubeDownloaderSupport.parseProgressLine(line) {
                    parseLock.lock()
                    let currentTitle = detectedTitle
                    parseLock.unlock()
                    DispatchQueue.main.async {
                        if case .downloading = self.state {
                            self.state = .downloading(title: currentTitle, progress: prog.fraction, detail: prog.detail)
                        }
                    }
                    return
                }
                if isStderr {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("ERROR:") || !trimmed.isEmpty {
                        parseLock.lock()
                        lastErrorLine = trimmed
                        parseLock.unlock()
                    }
                }
            }

            func extractLines(from buffer: inout Data) -> [String] {
                var lines: [String] = []
                while let nl = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                    let slice = buffer.prefix(upTo: nl)
                    buffer.removeSubrange(...nl)
                    if !slice.isEmpty, let line = String(data: slice, encoding: .utf8) {
                        lines.append(line)
                    }
                }
                return lines
            }

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                parseLock.lock()
                stdoutBuffer.append(chunk)
                let lines = extractLines(from: &stdoutBuffer)
                parseLock.unlock()
                for line in lines {
                    handleLine(line, isStderr: false)
                }
            }

            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                parseLock.lock()
                stderrBuffer.append(chunk)
                let lines = extractLines(from: &stderrBuffer)
                parseLock.unlock()
                for line in lines {
                    handleLine(line, isStderr: true)
                }
            }

            self.lock.lock()
            self.activeProcess = proc
            self.lock.unlock()

            do {
                try proc.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                self.lock.lock()
                self.activeProcess = nil
                self.lock.unlock()
                DispatchQueue.main.async {
                    self.state = .failed("yt-dlp 실행 실패: \(error.localizedDescription)")
                }
                return
            }

            proc.waitUntilExit()

            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
            let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
            parseLock.lock()
            stdoutBuffer.append(remOut)
            var remainingOutLines = extractLines(from: &stdoutBuffer)
            if !stdoutBuffer.isEmpty, let tail = String(data: stdoutBuffer, encoding: .utf8) {
                remainingOutLines.append(tail)
                stdoutBuffer.removeAll()
            }
            stderrBuffer.append(remErr)
            var remainingErrLines = extractLines(from: &stderrBuffer)
            if !stderrBuffer.isEmpty, let tail = String(data: stderrBuffer, encoding: .utf8) {
                remainingErrLines.append(tail)
                stderrBuffer.removeAll()
            }
            parseLock.unlock()

            for line in remainingOutLines {
                handleLine(line, isStderr: false)
            }
            for line in remainingErrLines {
                handleLine(line, isStderr: true)
            }

            parseLock.lock()
            let finalTitle = detectedTitle ?? "YouTube"
            let finalPath = detectedFilePath ?? outDir
            let finalErr = lastErrorLine
            parseLock.unlock()

            self.lock.lock()
            self.activeProcess = nil
            let wasCancelled = self.cancelledByUser
            self.cancelledByUser = false
            self.lock.unlock()

            DispatchQueue.main.async {
                if wasCancelled {
                    self.state = .idle
                } else if proc.terminationStatus == 0 {
                    let rec = YouTubeRecentDownload(
                        title: finalTitle,
                        filePath: finalPath,
                        mode: mode,
                        finishedAt: Date()
                    )
                    self.recentDownloads.insert(rec, at: 0)
                    if self.recentDownloads.count > 10 {
                        self.recentDownloads.removeLast(self.recentDownloads.count - 10)
                    }
                    self.state = .finished(title: finalTitle, filePath: finalPath)
                } else {
                    self.state = .failed(finalErr ?? "다운로드에 실패했습니다 (종료 코드 \(proc.terminationStatus)).")
                }
            }
        }
    }

    private static func readVersion(binaryPath: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["--version"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}

private struct YTDLPRelease: Decodable {
    let tagName: String
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }

    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }
}
