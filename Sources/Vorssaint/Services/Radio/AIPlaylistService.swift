// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
import Darwin
import Foundation

/// Owns a single `posix_spawn(..., POSIX_SPAWN_SETSID)` child session so cancelling a track
/// immediately signals the entire process group (`kill(-pid, SIGTERM)` -> `SIGKILL`), cleaning up
/// both `yt-dlp` and any `ffmpeg` subprocesses with zero orphan processes.
private final class AIPlaylistProcessCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var pgid: pid_t = 0

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func register(pid: pid_t) -> Bool {
        lock.lock()
        if cancelled {
            lock.unlock()
            killProcessGroup(pid)
            return false
        }
        pgid = pid
        lock.unlock()
        return true
    }

    func clear(pid: pid_t) {
        lock.lock()
        if pgid == pid { pgid = 0 }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        guard !cancelled else { lock.unlock(); return }
        cancelled = true
        let target = pgid
        pgid = 0
        lock.unlock()
        if target > 0 {
            killProcessGroup(target)
        }
    }

    private func killProcessGroup(_ groupID: pid_t) {
        _ = Darwin.kill(-groupID, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
            if Darwin.kill(-groupID, 0) == 0 {
                _ = Darwin.kill(-groupID, SIGKILL)
            }
        }
    }
}

/// Keyword-driven AI YouTube Playlist curator and native background `AVPlayer` audio player.
/// Downloads tracks to a rolling local `.m4a` cache with N+1 prefetch so playback is instant
/// without HTTP 403 / stalling, and coordinates with `WorldRadioService` via `MacSuiteAudioCoordinator`.
final class AIPlaylistService: ObservableObject {
    static let shared = AIPlaylistService()

    static var audioCacheDirectoryURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Caches", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = (bundleID?.isEmpty == false) ? bundleID! : "com.wmyung.macsuite"
        return caches
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent("ai-playlist-audio", isDirectory: true)
    }

    /// Removes leftover rolling audio cache files from prior runs (called synchronously at launch & quit).
    static func cleanupStaleAudioCacheOnLaunch() {
        let dir = audioCacheDirectoryURL
        try? FileManager.default.removeItem(at: dir)
    }

    enum GenerationState: Equatable {
        case idle
        case curating(engineLabel: String)
        case resolving(resolved: Int, total: Int, engineLabel: String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .curating, .resolving: return true
            default: return false
            }
        }
    }

    enum PlaybackState: Equatable {
        case stopped
        case loading
        case playing
        case paused
        case failed(String)
    }

    @Published private(set) var generationState: GenerationState = .idle
    @Published private(set) var playbackState: PlaybackState = .stopped
    @Published private(set) var playlistTitle: String = ""
    @Published private(set) var lastKeyword: String = ""
    @Published private(set) var lastEngineDetail: String = ""
    @Published private(set) var tracks: [AIPlaylistTrack] = []
    @Published private(set) var currentTrackIndex: Int?
    @Published private(set) var currentTimeSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published private(set) var shuffleEnabled: Bool = false
    @Published private(set) var repeatAllEnabled: Bool = true
    @Published private(set) var savedPlaylists: [AIPlaylistSavedList] = []
    @Published private(set) var needsYTDLPUpdate: Bool = false
    @Published private(set) var isUpdatingYTDLP: Bool = false
    @Published private(set) var loadingHint: String = ""
    @Published private(set) var availability = AIPlaylistEngineAvailability(
        codexInstalled: false,
        claudeInstalled: false,
        appleOnDeviceAvailable: false,
        ollamaModels: []
    )

    @Published var volume: Float = 0.8 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if clamped != volume { volume = clamped }
            player?.volume = clamped
            UserDefaults.standard.set(Double(clamped), forKey: DefaultsKey.aiPlaylistVolume)
        }
    }

    var currentTrack: AIPlaylistTrack? {
        guard let idx = currentTrackIndex, idx >= 0, idx < tracks.count else { return nil }
        return tracks[idx]
    }

    private let curationQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.curation", qos: .userInitiated)
    private let playbackQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.playback", qos: .userInitiated)
    private let prefetchQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.prefetch", qos: .utility)
    private let stateLock = NSLock()
    private var generationToken: UInt64 = 0
    private var playbackToken: UInt64 = 0
    private var activeDownloadCancellation: AIPlaylistProcessCancellation?
    private var activeDownloadVideoID: String?
    private var prefetchCancellation: AIPlaylistProcessCancellation?
    private var prefetchVideoID: String?
    private var prefetchGroup: DispatchGroup?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var consecutiveFailures = 0
    private var waitingForNextResolvedTrack = false
    private var lastErrorKind: AIPlaylistSupport.YTDLPAudioErrorKind = .none

    private init() {
        let savedVol = UserDefaults.standard.object(forKey: DefaultsKey.aiPlaylistVolume) as? Double
        self.volume = Float(min(max(savedVol ?? 0.8, 0), 1))
        self.savedPlaylists = AIPlaylistSupport.decodeSavedPlaylists(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistSavedLists)
        )
        MacSuiteAudioCoordinator.shared.register(owner: .aiPlaylist) { [weak self] in
            self?.stopPlaybackOnly()
        }
    }

    func refreshEngineAvailability() {
        AIPlaylistLLMClient.probeAvailability { [weak self] snap in
            self?.availability = snap
        }
    }

    func updateYTDLPAndRetry() {
        guard !isUpdatingYTDLP else { return }
        isUpdatingYTDLP = true
        YouTubeDownloaderService.shared.installOrUpdateEngine { [weak self] ok in
            guard let self else { return }
            self.isUpdatingYTDLP = false
            if ok {
                self.needsYTDLPUpdate = false
                self.consecutiveFailures = 0
                if let idx = self.currentTrackIndex, idx < self.tracks.count {
                    self.playTrack(at: idx)
                } else if !self.tracks.isEmpty {
                    self.playTrack(at: 0)
                }
            }
        }
    }

    func cancelGeneration() {
        stateLock.lock()
        generationToken &+= 1
        stateLock.unlock()
        let wasWaiting = waitingForNextResolvedTrack
        waitingForNextResolvedTrack = false
        if generationState.isBusy {
            generationState = .idle
        }
        if wasWaiting && playbackState == .loading {
            playbackState = .stopped
            loadingHint = ""
        }
    }

    func stop() {
        cancelGeneration()
        stopPlaybackOnly()
    }

    func stopAndClearCache() {
        stop()
        Self.cleanupStaleAudioCacheOnLaunch()
    }

    func stopPlaybackOnly() {
        stateLock.lock()
        playbackToken &+= 1
        let activeCancel = activeDownloadCancellation
        activeDownloadCancellation = nil
        activeDownloadVideoID = nil
        let preCancel = prefetchCancellation
        prefetchCancellation = nil
        prefetchVideoID = nil
        prefetchGroup = nil
        stateLock.unlock()

        activeCancel?.cancel()
        preCancel?.cancel()
        waitingForNextResolvedTrack = false
        tearDownPlayer()
        playbackState = .stopped
        loadingHint = ""
        currentTimeSeconds = 0
        durationSeconds = 0
    }

    // MARK: - Generate & Stream Playlist from Keyword

    func generatePlaylist(
        keyword rawKeyword: String,
        engine: AIPlaylistEngineChoice,
        trackCount: Int,
        preferredOllamaModel: String?
    ) {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }

        guard let ytdlpPath = resolveYTDLPBinary() else {
            YouTubeDownloaderService.shared.installOrUpdateEngine { [weak self] ok in
                guard let self else { return }
                if ok {
                    self.generatePlaylist(
                        keyword: keyword,
                        engine: engine,
                        trackCount: trackCount,
                        preferredOllamaModel: preferredOllamaModel
                    )
                } else {
                    self.generationState = .failed("유튜브 스트리밍 엔진(yt-dlp) 설치에 실패했습니다. 유튜브 다운로더 탭에서 설치 상태를 확인해 주세요.")
                }
            }
            generationState = .curating(engineLabel: "yt-dlp 엔진 설치 중…")
            return
        }

        stateLock.lock()
        generationToken &+= 1
        let genToken = generationToken
        stateLock.unlock()

        func isStale() -> Bool {
            stateLock.lock()
            let stale = (generationToken != genToken)
            stateLock.unlock()
            return stale
        }

        lastKeyword = keyword
        playlistTitle = keyword
        lastEngineDetail = engine.shortBadge(korean: L10n.shared.language == .ko)
        tracks = []
        currentTrackIndex = nil
        consecutiveFailures = 0
        waitingForNextResolvedTrack = false
        stopPlaybackOnly()

        let clampedCount = min(max(trackCount, 5), 30)
        generationState = .curating(engineLabel: engine.shortBadge(korean: L10n.shared.language == .ko))

        curationQueue.async { [weak self] in
            guard let self, !isStale() else { return }

            do {
                let curated = try AIPlaylistLLMClient.curate(
                    keyword: keyword,
                    trackCount: clampedCount,
                    choice: engine,
                    preferredOllamaModel: preferredOllamaModel,
                    isCancelled: isStale
                )
                if isStale() { return }

                var usedIDs = Set<String>()
                var resolvedCount = 0
                var startedPlayback = false

                if let curated {
                    let plan = curated.plan
                    let totalSeeds = plan.seeds.count
                    DispatchQueue.main.async {
                        guard !isStale() else { return }
                        self.playlistTitle = plan.title
                        self.lastEngineDetail = curated.engineDetail
                        self.generationState = .resolving(resolved: 0, total: totalSeeds, engineLabel: curated.engineDetail)
                    }

                    for seed in plan.seeds {
                        if isStale() { return }
                        let candidates = Self.searchYouTube(
                            ytdlpPath: ytdlpPath,
                            query: seed.query,
                            limit: 3
                        )
                        if let best = AIPlaylistSupport.bestCandidate(from: candidates, excludingVideoIDs: usedIDs) {
                            usedIDs.insert(best.videoID)
                            let track = AIPlaylistTrack(
                                id: best.videoID,
                                title: best.title,
                                artist: seed.artist.isEmpty ? best.uploader : seed.artist,
                                channel: best.uploader,
                                durationSeconds: best.durationSeconds,
                                thumbnailURL: best.thumbnailURL,
                                reason: seed.reason
                            )
                            resolvedCount += 1
                            let snapshotResolved = resolvedCount
                            let shouldAutoPlayFirst = !startedPlayback
                            if shouldAutoPlayFirst { startedPlayback = true }
                            DispatchQueue.main.async {
                                guard !isStale() else { return }
                                self.tracks.append(track)
                                let newIndex = self.tracks.count - 1
                                self.generationState = .resolving(
                                    resolved: snapshotResolved,
                                    total: totalSeeds,
                                    engineLabel: curated.engineDetail
                                )
                                if shouldAutoPlayFirst || self.waitingForNextResolvedTrack {
                                    self.waitingForNextResolvedTrack = false
                                    self.playTrack(at: newIndex)
                                }
                            }
                        }
                    }
                } else {
                    // Direct keyless YouTube search fallback
                    let detail = "YouTube Direct"
                    let queries = AIPlaylistSupport.directYouTubeQueries(for: keyword, count: clampedCount)
                    DispatchQueue.main.async {
                        guard !isStale() else { return }
                        self.playlistTitle = keyword
                        self.lastEngineDetail = detail
                        self.generationState = .resolving(resolved: 0, total: clampedCount, engineLabel: detail)
                    }

                    let perQueryLimit = max(5, (clampedCount + queries.count - 1) / max(1, queries.count) + 3)
                    for q in queries {
                        if isStale() || resolvedCount >= clampedCount { break }
                        let candidates = Self.searchYouTube(ytdlpPath: ytdlpPath, query: q, limit: perQueryLimit)
                        let sorted = candidates
                            .filter { !usedIDs.contains($0.videoID) }
                            .sorted { AIPlaylistSupport.scoreCandidate($0) > AIPlaylistSupport.scoreCandidate($1) }
                        for c in sorted {
                            if isStale() || resolvedCount >= clampedCount { break }
                            guard usedIDs.insert(c.videoID).inserted else { continue }
                            let track = AIPlaylistTrack(
                                id: c.videoID,
                                title: c.title,
                                artist: c.uploader,
                                channel: c.uploader,
                                durationSeconds: c.durationSeconds,
                                thumbnailURL: c.thumbnailURL,
                                reason: nil
                            )
                            resolvedCount += 1
                            let snapshotResolved = resolvedCount
                            let shouldAutoPlayFirst = !startedPlayback
                            if shouldAutoPlayFirst { startedPlayback = true }
                            DispatchQueue.main.async {
                                guard !isStale() else { return }
                                self.tracks.append(track)
                                let newIndex = self.tracks.count - 1
                                self.generationState = .resolving(
                                    resolved: snapshotResolved,
                                    total: clampedCount,
                                    engineLabel: detail
                                )
                                if shouldAutoPlayFirst || self.waitingForNextResolvedTrack {
                                    self.waitingForNextResolvedTrack = false
                                    self.playTrack(at: newIndex)
                                }
                            }
                        }
                    }
                }

                DispatchQueue.main.async {
                    guard !isStale() else { return }
                    if self.tracks.isEmpty {
                        self.generationState = .failed("키워드에 맞는 유튜브 음악을 찾지 못했습니다. 다른 키워드로 시도해 보세요.")
                    } else {
                        self.generationState = .idle
                        if self.waitingForNextResolvedTrack {
                            self.waitingForNextResolvedTrack = false
                            self.playbackState = .failed("오디오 스트림을 불러오지 못했습니다. 다른 곡을 선택하거나 다시 시도해 주세요.")
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard !isStale() else { return }
                    self.generationState = .failed(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Playback Controls

    func playTrack(at index: Int) {
        guard index >= 0 && index < tracks.count else { return }
        waitingForNextResolvedTrack = false
        guard let ytdlpPath = resolveYTDLPBinary() else {
            playbackState = .failed("yt-dlp 엔진이 필요합니다.")
            return
        }
        let ffmpegPath = resolveFFmpegBinary()

        MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)

        let track = tracks[index]
        currentTrackIndex = index
        currentTimeSeconds = 0
        durationSeconds = Double(track.durationSeconds ?? 0)
        playbackState = .loading
        needsYTDLPUpdate = false
        loadingHint = L10n.shared.language == .ko ? "오디오 준비 중… (빠른 로컬 캐시)" : "Preparing audio…"
        tearDownPlayer()

        let nextDownloadCancel = AIPlaylistProcessCancellation()
        let downloadCancel: AIPlaylistProcessCancellation
        var adoptedPrefetchGroup: DispatchGroup?
        var prevActiveCancel: AIPlaylistProcessCancellation?
        var unrelatedPrefetchCancel: AIPlaylistProcessCancellation?

        stateLock.lock()
        playbackToken &+= 1
        let token = playbackToken
        prevActiveCancel = activeDownloadCancellation
        if prefetchVideoID == track.id, let existingGroup = prefetchGroup, let existingCancel = prefetchCancellation {
            // Coalesce with in-flight N+1 prefetch for the exact same track!
            adoptedPrefetchGroup = existingGroup
            downloadCancel = existingCancel
            activeDownloadCancellation = existingCancel
            activeDownloadVideoID = track.id
            prefetchCancellation = nil
            prefetchVideoID = nil
            prefetchGroup = nil
        } else {
            unrelatedPrefetchCancel = prefetchCancellation
            prefetchCancellation = nil
            prefetchVideoID = nil
            prefetchGroup = nil
            downloadCancel = nextDownloadCancel
            activeDownloadCancellation = nextDownloadCancel
            activeDownloadVideoID = track.id
        }
        stateLock.unlock()

        prevActiveCancel?.cancel()
        unrelatedPrefetchCancel?.cancel()

        playbackQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let preStale = (self.playbackToken != token)
            self.stateLock.unlock()
            guard !preStale, !downloadCancel.isCancelled else { return }

            if let group = adoptedPrefetchGroup {
                let waitResult = group.wait(timeout: .now() + 45)
                if waitResult == .timedOut {
                    downloadCancel.cancel()
                    _ = group.wait(timeout: .now() + 2)
                    DispatchQueue.main.async {
                        self.stateLock.lock()
                        let stale = (self.playbackToken != token)
                        if !stale, self.activeDownloadCancellation === downloadCancel {
                            self.activeDownloadCancellation = nil
                        }
                        self.stateLock.unlock()
                        guard !stale else { return }
                        self.loadingHint = ""
                        self.lastErrorKind = .networkOrBlocked
                        self.handleTrackLoadFailure()
                    }
                    return
                }
                // Re-check token and our own cancellation object after waiting so a track skip
                // or stop never starts a stray download or borrows the next track's cancellation.
                self.stateLock.lock()
                let postWaitStale = (self.playbackToken != token)
                self.stateLock.unlock()
                guard !postWaitStale, !downloadCancel.isCancelled else { return }
            }

            let result = self.prepareCachedAudioFile(
                ytdlpPath: ytdlpPath,
                ffmpegPath: ffmpegPath,
                videoID: track.id,
                cancellation: downloadCancel
            )

            DispatchQueue.main.async {
                self.stateLock.lock()
                let stale = (self.playbackToken != token)
                if !stale, self.activeDownloadCancellation === downloadCancel {
                    self.activeDownloadCancellation = nil
                }
                self.stateLock.unlock()
                guard !stale else { return }

                switch result {
                case let .success(localFileURL):
                    self.loadingHint = ""
                    self.needsYTDLPUpdate = false
                    self.lastErrorKind = .none
                    self.startAVPlayer(with: localFileURL, fallbackDuration: Double(track.durationSeconds ?? 0), token: token)
                case let .failure(kind):
                    self.loadingHint = ""
                    self.lastErrorKind = kind
                    if kind == .outdatedOrChallenge {
                        self.needsYTDLPUpdate = true
                    }
                    self.handleTrackLoadFailure()
                case .cancelled:
                    self.loadingHint = ""
                }
            }
        }
    }

    func togglePlayPause() {
        switch playbackState {
        case .playing:
            player?.pause()
            playbackState = .paused
        case .paused:
            MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
            player?.play()
            playbackState = .playing
        case .stopped, .failed:
            if let idx = currentTrackIndex, idx < tracks.count {
                playTrack(at: idx)
            } else if !tracks.isEmpty {
                playTrack(at: 0)
            }
        case .loading:
            break
        }
    }

    func nextTrack() {
        guard !tracks.isEmpty else { return }
        if shuffleEnabled && tracks.count > 1 {
            var next = Int.random(in: 0..<tracks.count)
            if next == currentTrackIndex {
                next = (next + 1) % tracks.count
            }
            playTrack(at: next)
            return
        }
        let current = currentTrackIndex ?? -1
        if current + 1 < tracks.count {
            playTrack(at: current + 1)
        } else if repeatAllEnabled {
            playTrack(at: 0)
        } else {
            stopPlaybackOnly()
        }
    }

    func previousTrack() {
        guard !tracks.isEmpty else { return }
        if currentTimeSeconds > 3.0 {
            seek(to: 0)
            return
        }
        let current = currentTrackIndex ?? 0
        if current > 0 {
            playTrack(at: current - 1)
        } else if repeatAllEnabled {
            playTrack(at: tracks.count - 1)
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTimeSeconds = clamped
    }

    func toggleShuffle() {
        shuffleEnabled.toggle()
    }

    func toggleRepeatAll() {
        repeatAllEnabled.toggle()
    }

    func removeTrack(at index: Int) {
        guard index >= 0 && index < tracks.count else { return }
        let wasPlaying = (currentTrackIndex == index)
        tracks.remove(at: index)
        if tracks.isEmpty {
            currentTrackIndex = nil
            stopPlaybackOnly()
            return
        }
        if wasPlaying {
            let nextIdx = min(index, tracks.count - 1)
            playTrack(at: nextIdx)
        } else if let cur = currentTrackIndex, cur > index {
            currentTrackIndex = cur - 1
        }
    }

    // MARK: - Saved Playlists

    func saveCurrentPlaylist() {
        guard !tracks.isEmpty else { return }
        let item = AIPlaylistSavedList(
            id: UUID(),
            title: playlistTitle.isEmpty ? lastKeyword : playlistTitle,
            keyword: lastKeyword,
            engineUsed: lastEngineDetail,
            createdAt: Date(),
            tracks: tracks
        )
        savedPlaylists.insert(item, at: 0)
        if savedPlaylists.count > 20 {
            savedPlaylists.removeLast(savedPlaylists.count - 20)
        }
        persistSavedPlaylists()
    }

    func loadSavedPlaylist(_ saved: AIPlaylistSavedList, autoplay: Bool = true) {
        cancelGeneration()
        playlistTitle = saved.title
        lastKeyword = saved.keyword
        lastEngineDetail = saved.engineUsed
        tracks = saved.tracks
        consecutiveFailures = 0
        if autoplay && !tracks.isEmpty {
            playTrack(at: 0)
        } else {
            currentTrackIndex = nil
            stopPlaybackOnly()
        }
    }

    func deleteSavedPlaylist(id: UUID) {
        savedPlaylists.removeAll { $0.id == id }
        persistSavedPlaylists()
    }

    func sendTrackToDownloader(_ track: AIPlaylistTrack) {
        YouTubeDownloaderService.shared.pendingPrefillURL = track.watchURLString
        SettingsRouter.shared.request(FeatureSettingsDestination(.youtubeDownloader))
    }

    private func persistSavedPlaylists() {
        if let data = AIPlaylistSupport.encodeSavedPlaylists(savedPlaylists) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistSavedLists)
        }
    }

    // MARK: - AVPlayer & yt-dlp Helpers

    private func startAVPlayer(with streamURL: URL, fallbackDuration: Double, token: UInt64) {
        let item = AVPlayerItem(url: streamURL)
        let av = AVPlayer(playerItem: item)
        av.volume = volume
        av.automaticallyWaitsToMinimizeStalling = true
        self.player = av

        statusObserver = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.stateLock.lock()
                let stale = (self.playbackToken != token)
                self.stateLock.unlock()
                guard !stale else { return }

                switch observed.status {
                case .readyToPlay:
                    self.consecutiveFailures = 0
                    let itemDur = CMTimeGetSeconds(observed.duration)
                    if itemDur.isFinite && itemDur > 0 {
                        self.durationSeconds = itemDur
                    } else if fallbackDuration > 0 {
                        self.durationSeconds = fallbackDuration
                    }
                    self.playbackState = .playing
                    self.scheduleNextTrackPrefetch()
                case .failed:
                    self.handleTrackLoadFailure()
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.stateLock.lock()
            let stale = (self.playbackToken != token)
            self.stateLock.unlock()
            guard !stale else { return }
            self.nextTrack()
        }

        timeObserver = av.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            let sec = CMTimeGetSeconds(time)
            if sec.isFinite && sec >= 0 {
                self.currentTimeSeconds = sec
            }
        }

        av.play()
    }

    private func handleTrackLoadFailure() {
        consecutiveFailures += 1
        let maxAutoSkips = (lastErrorKind == .outdatedOrChallenge) ? 1 : 3
        if consecutiveFailures < maxAutoSkips {
            if let cur = currentTrackIndex, cur + 1 < tracks.count {
                nextTrack()
                return
            }
            if generationState.isBusy {
                // Track #1 failed while tracks #2..N are still resolving; auto-play the next resolved track.
                tearDownPlayer()
                waitingForNextResolvedTrack = true
                playbackState = .loading
                return
            }
            if tracks.count > 1 {
                nextTrack()
                return
            }
        }
        waitingForNextResolvedTrack = false
        tearDownPlayer()
        let isKo = L10n.shared.language == .ko
        switch lastErrorKind {
        case .outdatedOrChallenge:
            needsYTDLPUpdate = true
            playbackState = .failed(isKo
                ? "YouTube 오디오 추출이 차단되었습니다(HTTP 403 또는 JS 챌린지). 아래 버튼으로 yt-dlp 엔진을 업데이트한 뒤 다시 재생해 주세요."
                : "YouTube audio extraction was blocked (HTTP 403 / JS challenge). Update yt-dlp below and retry.")
        case .networkOrBlocked:
            playbackState = .failed(isKo
                ? "네트워크 연결 지연으로 오디오를 불러오지 못했습니다. 연결 상태를 확인하고 다시 시도해 주세요."
                : "Network timeout while loading audio. Check your connection and try again.")
        case .unavailable, .none:
            playbackState = .failed(isKo
                ? "오디오를 불러오지 못했습니다. 다른 곡을 선택하거나 다시 시도해 주세요."
                : "Could not load audio for this track. Select another track or retry.")
        }
    }

    private func tearDownPlayer() {
        if let obs = timeObserver, let av = player {
            av.removeTimeObserver(obs)
        }
        timeObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        if let end = endObserver {
            NotificationCenter.default.removeObserver(end)
            endObserver = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    // MARK: - Rolling Local .m4a Audio Cache & N+1 Prefetch

    private enum AudioPrepareResult {
        case success(URL)
        case failure(AIPlaylistSupport.YTDLPAudioErrorKind)
        case cancelled
    }

    private func scheduleNextTrackPrefetch() {
        guard !tracks.isEmpty,
              let cur = currentTrackIndex,
              !shuffleEnabled,
              let ytdlpPath = resolveYTDLPBinary() else { return }
        let nextIndex: Int?
        if cur + 1 < tracks.count {
            nextIndex = cur + 1
        } else if repeatAllEnabled && tracks.count > 1 {
            nextIndex = 0
        } else {
            nextIndex = nil
        }
        guard let nextIndex else { return }
        let nextVideoID = tracks[nextIndex].id
        guard Self.existingCachedAudioURL(for: nextVideoID) == nil else { return }

        let ffmpegPath = resolveFFmpegBinary()
        let cancel = AIPlaylistProcessCancellation()
        let group = DispatchGroup()
        var previousCancel: AIPlaylistProcessCancellation?

        stateLock.lock()
        if prefetchVideoID == nextVideoID || activeDownloadVideoID == nextVideoID {
            stateLock.unlock()
            return
        }
        previousCancel = prefetchCancellation
        prefetchCancellation = cancel
        prefetchVideoID = nextVideoID
        prefetchGroup = group
        group.enter()
        stateLock.unlock()

        previousCancel?.cancel()

        prefetchQueue.async { [weak self] in
            defer {
                self?.stateLock.lock()
                if self?.prefetchVideoID == nextVideoID {
                    self?.prefetchVideoID = nil
                    self?.prefetchCancellation = nil
                    self?.prefetchGroup = nil
                }
                self?.stateLock.unlock()
                group.leave()
            }
            guard let self, !cancel.isCancelled else { return }
            _ = self.prepareCachedAudioFile(
                ytdlpPath: ytdlpPath,
                ffmpegPath: ffmpegPath,
                videoID: nextVideoID,
                cancellation: cancel
            )
        }
    }

    private func prepareCachedAudioFile(
        ytdlpPath: String,
        ffmpegPath: String?,
        videoID: String,
        cancellation: AIPlaylistProcessCancellation
    ) -> AudioPrepareResult {
        guard AIPlaylistSupport.isValidYouTubeVideoID(videoID) else { return .failure(.unavailable) }
        if cancellation.isCancelled { return .cancelled }

        if let cached = Self.existingCachedAudioURL(for: videoID) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: cached.path)
            return .success(cached)
        }

        let cacheDir = Self.audioCacheDirectoryURL
        do {
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.none)
        }

        let watchURL = "https://www.youtube.com/watch?v=\(videoID)"
        let outputTemplate = cacheDir.appendingPathComponent("\(videoID).%(ext)s").path
        var args: [String] = [
            "--ignore-config",
            "--no-playlist",
            "--no-warnings",
            "--no-progress",
            "--concurrent-fragments", "4",
            "--socket-timeout", "15",
            "--retries", "2",
            "--fragment-retries", "2",
            "-f", "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/bestaudio[ext=mp4]/bestaudio/best",
        ]
        if let ffmpegPath {
            let ffmpegDir = URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent().path
            args.append(contentsOf: ["--ffmpeg-location", ffmpegDir, "-x", "--audio-format", "m4a", "--audio-quality", "5"])
        }
        args.append(contentsOf: [
            "--print", "after_move:filepath",
            "-o", outputTemplate,
            "--",
            watchURL,
        ])

        let env = Self.ytdlpEnvironment()
        let res = Self.runCancellableSessionProcess(
            ytdlpPath,
            args,
            timeout: 45,
            maxOutputBytes: 64 * 1024,
            environment: env,
            cancellation: cancellation
        )

        if cancellation.isCancelled {
            Self.cleanupPartialDownloads(for: videoID, in: cacheDir)
            return .cancelled
        }

        let outputText = String(decoding: res.output, as: UTF8.self)
        if res.timedOut || res.status != 0 {
            Self.cleanupPartialDownloads(for: videoID, in: cacheDir)
            if res.timedOut {
                return .failure(.networkOrBlocked)
            }
            return .failure(AIPlaylistSupport.classifyYTDLPError(outputText))
        }

        let standardizedDirPrefix = cacheDir.standardizedFileURL.path + "/"
        var resolvedURL: URL?
        for rawLine in outputText.split(whereSeparator: \.isNewline).reversed() {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let candidate = URL(fileURLWithPath: line).standardizedFileURL
            if candidate.path.hasPrefix(standardizedDirPrefix),
               FileManager.default.fileExists(atPath: candidate.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: candidate.path),
               let size = attrs[.size] as? NSNumber,
               size.int64Value > 4096 {
                resolvedURL = candidate
                break
            }
        }
        if resolvedURL == nil {
            resolvedURL = Self.existingCachedAudioURL(for: videoID)
        }
        guard let finalURL = resolvedURL else {
            Self.cleanupPartialDownloads(for: videoID, in: cacheDir)
            return .failure(AIPlaylistSupport.classifyYTDLPError(outputText))
        }

        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: finalURL.path)
        pruneAudioCache(extraProtectedVideoID: videoID)
        return .success(finalURL)
    }

    private func pruneAudioCache(extraProtectedVideoID: String?) {
        var protected = Set<String>()
        if let extraProtectedVideoID { protected.insert(extraProtectedVideoID) }
        stateLock.lock()
        if let active = activeDownloadVideoID { protected.insert(active) }
        if let prefetch = prefetchVideoID { protected.insert(prefetch) }
        stateLock.unlock()

        let cacheDir = Self.audioCacheDirectoryURL
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [AIPlaylistSupport.CachedAudioEntry] = []
        for url in files {
            let ext = url.pathExtension.lowercased()
            guard AIPlaylistSupport.playableAudioExtensions.contains(ext) else { continue }
            let base = url.deletingPathExtension().lastPathComponent
            guard AIPlaylistSupport.isValidYouTubeVideoID(base) else { continue }
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true else { continue }
            entries.append(AIPlaylistSupport.CachedAudioEntry(
                videoID: base,
                fileURL: url,
                sizeBytes: Int64(vals.fileSize ?? 0),
                modifiedAt: vals.contentModificationDate ?? .distantPast
            ))
        }
        let toDelete = AIPlaylistSupport.cacheEvictionCandidates(
            entries: entries,
            protectedVideoIDs: protected
        )
        for url in toDelete {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func existingCachedAudioURL(for videoID: String) -> URL? {
        guard AIPlaylistSupport.isValidYouTubeVideoID(videoID) else { return nil }
        let dir = audioCacheDirectoryURL
        for ext in ["m4a", "mp4", "aac", "mp3", "wav", "caf"] {
            let url = dir.appendingPathComponent("\(videoID).\(ext)", isDirectory: false)
            if FileManager.default.fileExists(atPath: url.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber,
               size.int64Value > 4096 {
                return url
            }
        }
        return nil
    }

    private static func cleanupPartialDownloads(for videoID: String, in cacheDir: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return
        }
        let prefix = "\(videoID)."
        for url in files {
            let name = url.lastPathComponent
            guard name.hasPrefix(prefix) else { continue }
            if name.contains(".part") || name.hasSuffix(".ytdl") || name.hasSuffix(".tmp") || name.hasSuffix(".webm") {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func ytdlpEnvironment() -> [String: String] {
        let home = NSHomeDirectory()
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.deno/bin",
            "\(home)/.local/bin",
            "/usr/bin",
            "/bin",
        ]
        return [
            "PATH": extraPaths.joined(separator: ":"),
            "HOME": home,
            "LANG": "en_US.UTF-8",
        ]
    }

    private func resolveYTDLPBinary() -> String? {
        let candidates = [
            YouTubeDownloaderService.managedYTDLPURL.path,
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func resolveFFmpegBinary() -> String? {
        let candidates = [
            YouTubeDownloaderService.managedYTDLPURL.deletingLastPathComponent().appendingPathComponent("ffmpeg").path,
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func searchYouTube(ytdlpPath: String, query: String, limit: Int) -> [YouTubeSearchCandidate] {
        let safeQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeQuery.isEmpty else { return [] }
        let searchArg = "ytsearch\(max(1, min(limit, 15))):\(safeQuery)"
        let res = BoundedProcessRunner.runInNewSession(
            ytdlpPath,
            [
                "--ignore-config",
                "--no-warnings",
                "--quiet",
                "--flat-playlist",
                "-J",
                "--",
                searchArg,
            ],
            timeout: 20,
            maxOutputBytes: 1024 * 1024,
            environment: ytdlpEnvironment()
        )
        guard !res.timedOut, res.status == 0 else { return [] }
        return AIPlaylistSupport.parseYTDLPSearchOutput(res.output)
    }

    private static let processExitQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.proc-exit")

    private static func runCancellableSessionProcess(
        _ path: String,
        _ arguments: [String],
        timeout: TimeInterval,
        maxOutputBytes: Int,
        environment: [String: String],
        cancellation: AIPlaylistProcessCancellation
    ) -> BoundedProcessRunner.Result {
        guard !cancellation.isCancelled else {
            return BoundedProcessRunner.Result(status: -1, output: Data(), timedOut: false)
        }
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let writer = pipe.fileHandleForWriting

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                    | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        sigdelset(&defaultSignals, SIGKILL)
        sigdelset(&defaultSignals, SIGSTOP)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writer.fileDescriptor, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, writer.fileDescriptor, STDERR_FILENO)

        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envp.forEach { free($0) } }

        var pid: pid_t = 0
        let spawnErr = posix_spawn(&pid, path, &actions, &attributes, argv, envp)
        try? writer.close()
        guard spawnErr == 0, pid > 0 else {
            try? reader.close()
            return BoundedProcessRunner.Result(status: -1, output: Data(), timedOut: false)
        }

        let bufLock = NSLock()
        var outputData = Data()
        let drained = DispatchSemaphore(value: 0)
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                drained.signal()
            } else {
                bufLock.lock()
                let avail = max(0, maxOutputBytes - outputData.count)
                if avail > 0 { outputData.append(chunk.prefix(avail)) }
                bufLock.unlock()
            }
        }

        let finished = DispatchSemaphore(value: 0)
        var rawExitStatus: Int32 = 0
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: processExitQueue)
        source.setEventHandler {
            var st: Int32 = 0
            while waitpid(pid, &st, 0) < 0 && errno == EINTR {}
            rawExitStatus = st
            source.cancel()
            finished.signal()
        }
        source.resume()

        if !cancellation.register(pid: pid) {
            _ = finished.wait(timeout: .now() + 1.0)
            source.cancel()
            reader.readabilityHandler = nil
            try? reader.close()
            return BoundedProcessRunner.Result(status: -1, output: Data(), timedOut: false)
        }

        var didFinish = finished.wait(timeout: .now() + max(1, timeout)) == .success
        let timedOut = !didFinish && !cancellation.isCancelled
        if timedOut {
            _ = Darwin.kill(-pid, SIGTERM)
            didFinish = finished.wait(timeout: .now() + 0.5) == .success
            if !didFinish {
                _ = Darwin.kill(-pid, SIGKILL)
                _ = finished.wait(timeout: .now() + 0.5)
            }
        }

        cancellation.clear(pid: pid)
        source.cancel()
        _ = drained.wait(timeout: .now() + 0.2)
        reader.readabilityHandler = nil
        try? reader.close()

        let finalOutput: Data = {
            bufLock.lock()
            defer { bufLock.unlock() }
            return outputData
        }()
        let sig = rawExitStatus & 0x7f
        let exitCode: Int32 = (sig == 0) ? ((rawExitStatus >> 8) & 0xff) : sig
        return BoundedProcessRunner.Result(
            status: (timedOut || cancellation.isCancelled) ? -1 : exitCode,
            output: finalOutput,
            timedOut: timedOut
        )
    }
}
