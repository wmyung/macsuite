// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
import Foundation

/// Keyword-driven AI YouTube Playlist curator and native background `AVPlayer` audio streamer.
/// Coordinates with `WorldRadioService` via `MacSuiteAudioCoordinator` so audio never overlaps.
final class AIPlaylistService: ObservableObject {
    static let shared = AIPlaylistService()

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
    private let stateLock = NSLock()
    private var generationToken: UInt64 = 0
    private var playbackToken: UInt64 = 0

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var consecutiveFailures = 0
    private var waitingForNextResolvedTrack = false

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
        }
    }

    func stop() {
        cancelGeneration()
        stopPlaybackOnly()
    }

    func stopPlaybackOnly() {
        stateLock.lock()
        playbackToken &+= 1
        stateLock.unlock()
        waitingForNextResolvedTrack = false
        tearDownPlayer()
        playbackState = .stopped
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

        MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)

        let track = tracks[index]
        currentTrackIndex = index
        currentTimeSeconds = 0
        durationSeconds = Double(track.durationSeconds ?? 0)
        playbackState = .loading
        tearDownPlayer()

        stateLock.lock()
        playbackToken &+= 1
        let token = playbackToken
        stateLock.unlock()

        playbackQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let preStale = (self.playbackToken != token)
            self.stateLock.unlock()
            guard !preStale else { return }

            let streamURL = Self.resolveAudioStreamURL(ytdlpPath: ytdlpPath, videoID: track.id)

            DispatchQueue.main.async {
                self.stateLock.lock()
                let stale = (self.playbackToken != token)
                self.stateLock.unlock()
                guard !stale else { return }

                guard let streamURL else {
                    self.handleTrackLoadFailure()
                    return
                }
                self.startAVPlayer(with: streamURL, fallbackDuration: Double(track.durationSeconds ?? 0), token: token)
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
        if consecutiveFailures < 3 {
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
        playbackState = .failed("오디오 스트림을 불러오지 못했습니다. 다른 곡을 선택하거나 다시 시도해 주세요.")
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

    private func resolveYTDLPBinary() -> String? {
        let candidates = [
            YouTubeDownloaderService.managedYTDLPURL.path,
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func searchYouTube(ytdlpPath: String, query: String, limit: Int) -> [YouTubeSearchCandidate] {
        let safeQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeQuery.isEmpty else { return [] }
        let searchArg = "ytsearch\(max(1, min(limit, 15))):\(safeQuery)"
        let env = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": NSHomeDirectory(),
            "LANG": "en_US.UTF-8",
        ]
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
            environment: env
        )
        guard !res.timedOut, res.status == 0 else { return [] }
        return AIPlaylistSupport.parseYTDLPSearchOutput(res.output)
    }

    private static func resolveAudioStreamURL(ytdlpPath: String, videoID: String) -> URL? {
        guard AIPlaylistSupport.isValidYouTubeVideoID(videoID) else { return nil }
        let watchURL = "https://www.youtube.com/watch?v=\(videoID)"
        let env = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": NSHomeDirectory(),
            "LANG": "en_US.UTF-8",
        ]
        // Prefer AVPlayer-native M4A/AAC audio stream so macOS plays seamlessly with minimal buffering.
        let res = BoundedProcessRunner.runInNewSession(
            ytdlpPath,
            [
                "--ignore-config",
                "--no-warnings",
                "--quiet",
                "--no-playlist",
                "-f", "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/bestaudio/best",
                "-g",
                "--",
                watchURL,
            ],
            timeout: 20,
            maxOutputBytes: 32 * 1024,
            environment: env
        )
        guard !res.timedOut, res.status == 0 else { return nil }
        let raw = String(decoding: res.output, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { $0.hasPrefix("https://") || $0.hasPrefix("http://") })
        return raw.flatMap { URL(string: $0) }
    }
}
