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

/// Bridges `AVAudioPlayerDelegate` completion back to `AIPlaylistService` on the main queue.
private final class AIDJAudioPlayerDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: (() -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onFinish?()
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async { [weak self] in
            self?.onFinish?()
        }
    }
}

/// Keyword-driven AI YouTube Playlist curator, dual-engine local Voice DJ orchestrator,
/// and native background `AVPlayer` audio player.
///
/// Key capabilities:
/// - 2-stage parallel LLM curation (5 immediate tracks -> remaining tracks in parallel) + "Continue Set"
/// - Direct keyless YouTube InnerTube HTTP search with match-gated precision scoring, resolve cache,
///   fallback video IDs, and automatic `yt-dlp` fallback
/// - Unified single-owner music (`AVPlayer`) + local DJ voice (`AVAudioPlayer`) state machine
///   with background pre-synthesis, RMS loudness matching, and listener story postcards (with crisis bypass)
final class AIPlaylistService: ObservableObject {
    private static let sharedLock = NSLock()
    private static var _hasSharedInstance = false
    static let shared: AIPlaylistService = {
        sharedLock.lock()
        _hasSharedInstance = true
        sharedLock.unlock()
        return AIPlaylistService()
    }()

    /// Stops playback and cleans caches only if `AIPlaylistService` was already
    /// instantiated, preserving lazy startup on uninstall and app termination.
    static func stopAndClearCacheIfLoaded() {
        sharedLock.lock()
        let loaded = _hasSharedInstance
        sharedLock.unlock()
        if loaded {
            shared.stopAndClearCache()
        } else {
            AIDJVoiceService.stopWorkerSyncIfLoaded()
        }
    }

    private static var bundleFolderName: String {
        let bundleID = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (bundleID?.isEmpty == false) ? bundleID! : "com.wmyung.macsuite"
    }

    static var audioCacheDirectoryURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Caches", isDirectory: true)
        return caches
            .appendingPathComponent(bundleFolderName, isDirectory: true)
            .appendingPathComponent("ai-playlist-audio", isDirectory: true)
    }

    static var stateDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent(bundleFolderName, isDirectory: true)
            .appendingPathComponent("ai-playlist", isDirectory: true)
    }

    /// Removes leftover rolling audio & voice clip cache files from prior runs (called synchronously at launch & quit).
    static func cleanupStaleAudioCacheOnLaunch() {
        try? FileManager.default.removeItem(at: audioCacheDirectoryURL)
        AIDJVoiceService.cleanupStaleVoiceClipCacheOnLaunch()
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
    @Published private(set) var favoriteTracks: [AIPlaylistTrack] = []
    @Published private(set) var folders: [AIPlaylistFolder] = []
    @Published private(set) var needsYTDLPUpdate: Bool = false
    @Published private(set) var isUpdatingYTDLP: Bool = false
    @Published private(set) var loadingHint: String = ""
    @Published private(set) var isContinuingSet: Bool = false
    @Published private(set) var isLoadingDirectURL: Bool = false
    @Published private(set) var availability = AIPlaylistEngineAvailability(
        appleOnDeviceAvailable: false,
        ollamaModels: []
    )

    // Local Voice DJ & Listener Postcard state
    @Published var djModeEnabled: Bool = false {
        didSet {
            guard djModeEnabled != oldValue else { return }
            UserDefaults.standard.set(djModeEnabled, forKey: DefaultsKey.aiPlaylistDJEnabled)
            if !djModeEnabled {
                let wasSpeaking = isDJSpeaking
                let pendingOpeningToken = openingIntroSynthesisToken
                let pendingOpeningTarget = openingIntroTargetIndex
                openingIntroSynthesisToken = nil
                openingIntroTargetIndex = nil
                pendingOpeningIntro = nil
                isSubmittingLetter = false
                pendingLetterPackage = nil
                queuedLetterSummary = nil
                djNotice = nil
                stateLock.lock()
                let wasSynthesizingOpening = (pendingOpeningToken != nil && pendingOpeningToken == playbackToken)
                letterToken &+= 1
                djTransitionToken &+= 1
                if wasSynthesizingOpening {
                    playbackToken &+= 1
                }
                preparedTransitionKey = nil
                preparedTransitionClips = []
                stateLock.unlock()

                if wasSpeaking {
                    // Skip straight into the queued track without waiting for DJ talk to finish.
                    stopDJSpeechOnly(invokeCompletion: true)
                } else {
                    stopDJSpeechOnly(invokeCompletion: false)
                    if wasSynthesizingOpening, let targetIdx = pendingOpeningTarget, targetIdx < tracks.count {
                        loadingHint = ""
                        playTrack(at: targetIdx)
                    }
                }
                AIDJVoiceService.scheduleIdleWorkerUnloadSoonIfLoaded()
            }
        }
    }
    @Published private(set) var isDJSpeaking: Bool = false
    @Published private(set) var activeDJSpeakerName: String = ""
    @Published private(set) var activeDJSubtitle: String = ""
    @Published private(set) var isSubmittingLetter: Bool = false
    @Published private(set) var queuedLetterSummary: String?
    @Published private(set) var activeCrisisBanner: Bool = false
    @Published private(set) var djNotice: String?

    @Published var volume: Float = 0.8 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if clamped != volume { volume = clamped }
            player?.volume = clamped
            djAudioPlayer?.volume = min(1.0, max(0.0, clamped * activeDJGain))
            UserDefaults.standard.set(Double(clamped), forKey: DefaultsKey.aiPlaylistVolume)
        }
    }

    var currentTrack: AIPlaylistTrack? {
        guard let idx = currentTrackIndex, idx >= 0, idx < tracks.count else { return nil }
        return tracks[idx]
    }

    private struct PreparedSpeechClip {
        let clip: AIDJSpeechClip
        let wavURL: URL
    }

    enum YouTubeURLActionMode: Equatable {
        case playNow
        case appendToPlaylist
    }

    private struct PreparedTransitionKey: Equatable {
        let recentTrackIDs: [String]
        let toTrackID: String
        let voiceFingerprint: String
        let generationToken: UInt64
        let talkSlot: Int
        let corner: AIDJRadioCornerKind
    }

    private struct QueuedLetterPackage {
        let clips: [PreparedSpeechClip]
        let textClips: [AIDJSpeechClip]
        let track: AIPlaylistTrack?
        let summary: String
    }

    private let curationQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.curation", qos: .userInitiated)
    private let stage2Queue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.curation-stage2", qos: .utility)
    private let letterQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.letter", qos: .userInitiated)
    private let playbackQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.playback", qos: .userInitiated)
    private let prefetchQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.prefetch", qos: .utility)
    private let djSynthQueue = DispatchQueue(label: "com.wmyung.macsuite.ai-playlist.dj-synth", qos: .utility)
    private let persistenceLock = NSLock()
    private let stateLock = NSLock()

    private var generationToken: UInt64 = 0
    private var playbackToken: UInt64 = 0
    private var letterToken: UInt64 = 0
    private var djTransitionToken: UInt64 = 0
    private var activeDownloadCancellation: AIPlaylistProcessCancellation?
    private var activeDownloadVideoID: String?
    private var prefetchCancellation: AIPlaylistProcessCancellation?
    private var prefetchVideoID: String?
    private var prefetchGroup: DispatchGroup?

    private var player: AVPlayer?
    private var activeMusicFileURL: URL?
    private var activeMusicFileOffsetSeconds: Double = 0
    private var lockedActiveMusicVideoID: String?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var consecutiveFailures = 0
    private var waitingForNextResolvedTrack = false
    private var lastErrorKind: AIPlaylistSupport.YTDLPAudioErrorKind = .none

    // DJ speech orchestration (main-thread owned except preparedTransition lock)
    private var djAudioPlayer: AVAudioPlayer?
    private var activeDJWavURL: URL?
    private var djAudioDelegate: AIDJAudioPlayerDelegate?
    private var activeDJGain: Float = 1.0
    private var activeDJCompletion: (() -> Void)?
    private var pendingOpeningIntro: String?
    private var openingIntroSpokenForToken: UInt64 = 0
    private var openingIntroSynthesisToken: UInt64?
    private var openingIntroTargetIndex: Int?
    private var preparedTransitionKey: PreparedTransitionKey?
    private var preparedTransitionClips: [PreparedSpeechClip] = []
    private var pendingLetterPackage: QueuedLetterPackage?
    private var tracksPlayedSinceLastDJTalk: Int = 0
    private var recentPlayedTracksSinceLastDJTalk: [AIPlaylistTrack] = []
    private var djTalkSlotIndex: Int = 0
    private var tracksCompletedTodayForStarNews: Int = 0
    private var starNewsCountDayKey: String = ""
    private var queuedShuffleNextIndex: Int?
    private var directURLToken: UInt64 = 0

    // Persistent resolve cache & recent track history
    private var resolveCache: [String: AIPlaylistResolveCacheEntry] = [:]
    private var recentTracks: [AIPlaylistRecentTrack] = []
    private var loadedPersistentStores = false

    private init() {
        let savedVol = UserDefaults.standard.object(forKey: DefaultsKey.aiPlaylistVolume) as? Double
        self.volume = Float(min(max(savedVol ?? 0.8, 0), 1))
        self.starNewsCountDayKey = UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJDailyTrackCountDay) ?? ""
        self.tracksCompletedTodayForStarNews = max(0, UserDefaults.standard.integer(forKey: DefaultsKey.aiPlaylistDJDailyTrackCount))
        let storedDJFlag = UserDefaults.standard.object(forKey: DefaultsKey.aiPlaylistDJEnabled) as? Bool
        let storedVoiceRaw = UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJVoiceEngine)
        self.djModeEnabled = AIPlaylistSupport.initialDJModeEnabled(
            storedFlag: storedDJFlag,
            storedVoiceEngineRaw: storedVoiceRaw
        )
        self.savedPlaylists = AIPlaylistSupport.decodeSavedPlaylists(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistSavedLists)
        )
        self.favoriteTracks = AIPlaylistSupport.decodeFavoriteTracks(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistFavoriteTracks)
        )
        self.folders = AIPlaylistSupport.decodeFolders(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistFolders)
        )
        MacSuiteAudioCoordinator.shared.register(owner: .aiPlaylist) { [weak self] in
            self?.stopPlaybackOnly()
        }
    }

    func refreshEngineAvailability() {
        AIPlaylistLLMClient.probeAvailability { [weak self] snap in
            self?.availability = snap
        }
        AIDJVoiceService.shared.refreshStatus()
    }

    func dismissCrisisBanner() {
        activeCrisisBanner = false
    }

    func clearDJNotice() {
        djNotice = nil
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
        letterToken &+= 1
        directURLToken &+= 1
        stateLock.unlock()
        isContinuingSet = false
        isLoadingDirectURL = false
        isSubmittingLetter = false
        let wasWaiting = waitingForNextResolvedTrack
        waitingForNextResolvedTrack = false
        if generationState.isBusy {
            generationState = .idle
        }
        if wasWaiting && playbackState == .loading {
            playbackState = .stopped
            loadingHint = ""
            AIDJListenTogetherService.shared.markIdle()
        }
    }

    func stop() {
        cancelGeneration()
        stopPlaybackOnly()
    }

    func stopAndClearCache() {
        stop()
        AIDJListenTogetherService.shared.stopHostingSync()
        AIDJVoiceService.stopWorkerSyncIfLoaded()
        Self.cleanupStaleAudioCacheOnLaunch()
    }

    func stopPlaybackOnly() {
        stateLock.lock()
        playbackToken &+= 1
        letterToken &+= 1
        djTransitionToken &+= 1
        let activeCancel = activeDownloadCancellation
        activeDownloadCancellation = nil
        activeDownloadVideoID = nil
        let preCancel = prefetchCancellation
        prefetchCancellation = nil
        prefetchVideoID = nil
        prefetchGroup = nil
        preparedTransitionKey = nil
        preparedTransitionClips = []
        stateLock.unlock()

        activeCancel?.cancel()
        preCancel?.cancel()
        waitingForNextResolvedTrack = false
        openingIntroSynthesisToken = nil
        openingIntroTargetIndex = nil
        isSubmittingLetter = false
        pendingLetterPackage = nil
        queuedLetterSummary = nil
        stopDJSpeechOnly(invokeCompletion: false)
        AIDJVoiceService.scheduleIdleWorkerUnloadSoonIfLoaded()
        tearDownPlayer()
        playbackState = .stopped
        loadingHint = ""
        currentTimeSeconds = 0
        durationSeconds = 0
        MacSuiteAudioCoordinator.shared.releasePlayback(for: .aiPlaylist)
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)
        AIDJListenTogetherService.shared.markIdle()
    }

    // MARK: - Generate & Stream Playlist from Keyword (2-Stage Parallel Curation + InnerTube)

    func generatePlaylist(
        keyword rawKeyword: String,
        engine: AIPlaylistEngineChoice,
        trackCount: Int,
        preferredOllamaModel: String?
    ) {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }

        // If the user pasted a direct YouTube URL into the main input box, play it directly
        // in the background without wasting an LLM curation call.
        if AIPlaylistSupport.parseYouTubeURL(keyword) != nil {
            playOrAddYouTubeURL(keyword, mode: .playNow, includePlaylistIfPresent: true)
            return
        }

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

        let isKo = (L10n.shared.language == .ko)
        lastKeyword = keyword
        playlistTitle = keyword
        lastEngineDetail = engine.shortBadge(korean: isKo)
        tracks = []
        currentTrackIndex = nil
        consecutiveFailures = 0
        waitingForNextResolvedTrack = false
        isContinuingSet = false
        pendingOpeningIntro = nil
        tracksPlayedSinceLastDJTalk = 0
        recentPlayedTracksSinceLastDJTalk = []
        djTalkSlotIndex = 0
        djNotice = nil
        stopPlaybackOnly()

        let clampedCount = min(max(trackCount, 5), AIPlaylistSupport.maxTrackCount)
        let djEnabled = djModeEnabled
        generationState = .curating(engineLabel: engine.shortBadge(korean: isKo))

        let djToneHint: String?
        let djHostingPrompt: String?
        if djEnabled {
            let voiceSnapForTone = AIDJVoiceService.shared.synthesisSnapshot()
            djToneHint = AIDJVoiceStyleCatalog.toneGuidance(
                for: voiceSnapForTone.cast,
                engine: voiceSnapForTone.engine,
                assets: voiceSnapForTone.assets
            )
            let rawHostPrompt = AIPlaylistSupport.sanitizeDJHostingPrompt(
                UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJHostPrompt)
            )
            djHostingPrompt = rawHostPrompt.isEmpty ? nil : rawHostPrompt
        } else {
            djToneHint = nil
            djHostingPrompt = nil
        }

        curationQueue.async { [weak self] in
            guard let self, !isStale() else { return }
            self.loadPersistentStoresIfNeeded()
            let recentAvoid = self.recentAvoidList(limit: 30)

            // Fetch community mood playlist songs only for short, broad mood phrases;
            // detailed or constrained user instructions skip noisy community playlists so tracks 6+ never drift.
            let referenceTracks = (engine == .youtubeDirect || !AIPlaylistSupport.shouldFetchMoodReferences(for: keyword))
                ? []
                : Self.fetchMoodReferenceTracks(keyword: keyword, korean: isKo, isCancelled: isStale)
            if isStale() { return }

            let useTwoStage = (clampedCount >= 12 && engine != .youtubeDirect)
            let stage1Target = useTwoStage ? 5 : clampedCount
            let stage1SeedRequest = useTwoStage ? 8 : min(AIPlaylistSupport.maxTrackCount, clampedCount + 5)

            do {
                let curated1 = try AIPlaylistLLMClient.curate(
                    keyword: keyword,
                    trackCount: stage1SeedRequest,
                    choice: engine,
                    preferredOllamaModel: preferredOllamaModel,
                    korean: isKo,
                    avoid: recentAvoid,
                    djToneHint: djToneHint,
                    djHostingPrompt: djHostingPrompt,
                    includeDJ: djEnabled,
                    referenceTracks: referenceTracks,
                    isCancelled: isStale
                )
                if isStale() { return }

                var usedIDs = Set<String>()
                var usedTrackKeys = Set<String>()
                var resolvedCount = 0
                var startedPlayback = false

                if let curated1 {
                    let plan1 = curated1.plan
                    let totalTarget = min(clampedCount, useTwoStage ? clampedCount : max(plan1.seeds.count, clampedCount))
                    DispatchQueue.main.async {
                        guard !isStale() else { return }
                        self.playlistTitle = plan1.title
                        self.pendingOpeningIntro = djEnabled ? plan1.intro : nil
                        self.lastEngineDetail = curated1.engineDetail
                        self.generationState = .resolving(resolved: 0, total: totalTarget, engineLabel: curated1.engineDetail)
                    }

                    // Launch Stage 2 curation in parallel while Stage 1 tracks resolve,
                    // anchoring Stage 2 strictly to Stage 1's tracks & user instruction so tracks 6+ never drift!
                    var stage2Plan: AIPlaylistCurationPlan?
                    let stage2Group = DispatchGroup()
                    if useTwoStage {
                        let remainingTarget = max(5, clampedCount - stage1Target)
                        let stage2SeedRequest = min(AIPlaylistSupport.maxTrackCount, remainingTarget + 6)
                        let stage1Avoid = plan1.seeds.map { $0.artist.isEmpty ? $0.title : "\($0.artist) - \($0.title)" }
                        let combinedAvoid = Array((stage1Avoid + recentAvoid).prefix(40))
                        let stage2Engine = curated1.engineUsed
                        let stage2Continuity = isKo
                            ? "앞선 첫 5곡과 정확히 같은 지시·장르·시대·언어·분위기를 끝까지 엄격히 유지해 이어서 선곡하세요. 무관한 장르나 임의의 인기곡으로 벗어나지 마세요."
                            : "Strictly maintain the exact same listener instruction, genre, era, language, and mood established by the first 5 tracks; never drift into unrelated songs."
                        stage2Group.enter()
                        self.stage2Queue.async {
                            defer { stage2Group.leave() }
                            if isStale() { return }
                            if let res2 = try? AIPlaylistLLMClient.curate(
                                keyword: keyword,
                                trackCount: stage2SeedRequest,
                                choice: stage2Engine,
                                preferredOllamaModel: preferredOllamaModel,
                                korean: isKo,
                                avoid: combinedAvoid,
                                continuationNote: stage2Continuity,
                                djToneHint: djToneHint,
                                djHostingPrompt: djHostingPrompt,
                                includeDJ: djEnabled,
                                referenceTracks: referenceTracks,
                                anchorTracks: stage1Avoid,
                                isCancelled: isStale
                            ) {
                                stage2Plan = res2.plan
                            }
                        }
                    }

                    // Resolve Stage 1 seeds strictly via InnerTube HTTP search (keep extras as backup if needed)
                    var leftoverStage1Seeds: [AIPlaylistCuratedSeed] = []
                    for (idx, seed) in plan1.seeds.enumerated() {
                        if isStale() { return }
                        if resolvedCount >= stage1Target {
                            leftoverStage1Seeds = Array(plan1.seeds[idx...])
                            break
                        }
                        if let track = self.resolveSeedToTrack(
                            seed: seed,
                            ytdlpPath: ytdlpPath,
                            korean: isKo,
                            excludingVideoIDs: usedIDs,
                            excludingTrackKeys: usedTrackKeys,
                            isCancelled: isStale
                        ) {
                            usedIDs.insert(track.id)
                            let key = AIPlaylistSupport.normalizedTrackKey(artist: track.artist, title: track.title)
                            if !key.isEmpty { usedTrackKeys.insert(key) }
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
                                    total: max(totalTarget, snapshotResolved),
                                    engineLabel: curated1.engineDetail
                                )
                                if shouldAutoPlayFirst {
                                    self.waitingForNextResolvedTrack = false
                                    self.playFirstTrackWithOptionalOpening(at: newIndex, genToken: genToken)
                                } else if self.waitingForNextResolvedTrack {
                                    self.waitingForNextResolvedTrack = false
                                    self.playTrack(at: newIndex)
                                }
                            }
                        }
                    }

                    // Wait for Stage 2 and stream remaining tracks seamlessly (resolve high-confidence Stage 1 leftovers first!)
                    if useTwoStage {
                        stage2Group.wait()
                        if isStale() { return }
                        let stage2Seeds = leftoverStage1Seeds + (stage2Plan?.seeds ?? [])
                        if !stage2Seeds.isEmpty {
                            let newTotal = min(clampedCount, max(clampedCount, resolvedCount + stage2Seeds.count))
                            for seed in stage2Seeds {
                                if isStale() || resolvedCount >= clampedCount { break }
                                if let track = self.resolveSeedToTrack(
                                    seed: seed,
                                    ytdlpPath: ytdlpPath,
                                    korean: isKo,
                                    excludingVideoIDs: usedIDs,
                                    excludingTrackKeys: usedTrackKeys,
                                    isCancelled: isStale
                                ) {
                                    usedIDs.insert(track.id)
                                    let key = AIPlaylistSupport.normalizedTrackKey(artist: track.artist, title: track.title)
                                    if !key.isEmpty { usedTrackKeys.insert(key) }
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
                                            total: min(clampedCount, max(newTotal, snapshotResolved)),
                                            engineLabel: curated1.engineDetail
                                        )
                                        if shouldAutoPlayFirst {
                                            self.waitingForNextResolvedTrack = false
                                            self.playFirstTrackWithOptionalOpening(at: newIndex, genToken: genToken)
                                        } else if self.waitingForNextResolvedTrack {
                                            self.waitingForNextResolvedTrack = false
                                            self.playTrack(at: newIndex)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    // If local/on-device LLM curation returned fewer resolved tracks than requested
                    // (e.g. small on-device context cap, Stage 2 timeout, or unmatched seeds),
                    // automatically top up the remaining tracks via keyless YouTube Direct search
                    // so the playlist never stalls at just 1 or a few songs.
                    if !isStale() && resolvedCount < clampedCount {
                        let topUpLabel = resolvedCount > 0 ? "\(curated1.engineDetail) + YouTube" : "YouTube Direct"
                        DispatchQueue.main.async {
                            guard !isStale() else { return }
                            self.lastEngineDetail = topUpLabel
                        }
                        self.topUpTracksViaYouTubeDirect(
                            keyword: keyword,
                            targetTotal: clampedCount,
                            ytdlpPath: ytdlpPath,
                            korean: isKo,
                            engineLabel: topUpLabel,
                            genToken: genToken,
                            usedIDs: &usedIDs,
                            usedTrackKeys: &usedTrackKeys,
                            resolvedCount: &resolvedCount,
                            startedPlayback: &startedPlayback,
                            isStale: isStale
                        )
                    }
                } else {
                    // Direct keyless YouTube search fallback (strict official-track filtered & cleaned metadata)
                    let detail = "YouTube Direct"
                    DispatchQueue.main.async {
                        guard !isStale() else { return }
                        self.playlistTitle = keyword
                        self.lastEngineDetail = detail
                        self.generationState = .resolving(resolved: 0, total: clampedCount, engineLabel: detail)
                    }
                    self.topUpTracksViaYouTubeDirect(
                        keyword: keyword,
                        targetTotal: clampedCount,
                        ytdlpPath: ytdlpPath,
                        korean: isKo,
                        engineLabel: detail,
                        genToken: genToken,
                        usedIDs: &usedIDs,
                        usedTrackKeys: &usedTrackKeys,
                        resolvedCount: &resolvedCount,
                        startedPlayback: &startedPlayback,
                        isStale: isStale
                    )
                }

                self.persistResolveCache()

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

    /// Fills any remaining track slots up to `targetTotal` using keyless YouTube InnerTube/yt-dlp
    /// search, preserving `usedIDs` and `usedTrackKeys` so no duplicate songs are appended.
    private func topUpTracksViaYouTubeDirect(
        keyword: String,
        targetTotal: Int,
        ytdlpPath: String,
        korean: Bool,
        engineLabel: String,
        genToken: UInt64,
        usedIDs: inout Set<String>,
        usedTrackKeys: inout Set<String>,
        resolvedCount: inout Int,
        startedPlayback: inout Bool,
        isStale: @escaping () -> Bool
    ) {
        let needed = max(0, targetTotal - resolvedCount)
        guard needed > 0 else { return }
        let queries = AIPlaylistSupport.directYouTubeQueries(for: keyword, count: needed, korean: korean)
        let perQueryLimit = max(8, (needed + queries.count - 1) / max(1, queries.count) + 5)

        for q in queries {
            if isStale() || resolvedCount >= targetTotal { break }
            let candidates = Self.searchYouTubeInnerTube(query: q, korean: korean)
                ?? Self.searchYouTube(ytdlpPath: ytdlpPath, query: q, limit: perQueryLimit)
            let sorted = candidates
                .filter { c in
                    guard !usedIDs.contains(c.videoID) else { return false }
                    guard let dur = c.durationSeconds, (75...600).contains(dur) else { return false }
                    guard !AIPlaylistSupport.isDisqualifiedCandidateTitle(c.title, expectedTitle: keyword) else {
                        return false
                    }
                    guard !AIPlaylistSupport.isLiveOrBroadcastCandidate(
                        title: c.title,
                        uploader: c.uploader,
                        expectedTitle: keyword
                    ) else {
                        return false
                    }
                    return true
                }
                .sorted { AIPlaylistSupport.scoreCandidate($0) > AIPlaylistSupport.scoreCandidate($1) }
            for c in sorted {
                if isStale() || resolvedCount >= targetTotal { break }
                let meta = AIPlaylistSupport.cleanTrackDisplayMetadata(videoTitle: c.title, uploader: c.uploader)
                let key = AIPlaylistSupport.normalizedTrackKey(artist: meta.artist, title: meta.title)
                if !key.isEmpty && !usedTrackKeys.insert(key).inserted { continue }
                guard usedIDs.insert(c.videoID).inserted else { continue }
                let track = AIPlaylistTrack(
                    id: c.videoID,
                    title: meta.title,
                    artist: meta.artist,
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
                        total: targetTotal,
                        engineLabel: engineLabel
                    )
                    if shouldAutoPlayFirst {
                        self.waitingForNextResolvedTrack = false
                        self.playFirstTrackWithOptionalOpening(at: newIndex, genToken: genToken)
                    } else if self.waitingForNextResolvedTrack {
                        self.waitingForNextResolvedTrack = false
                        self.playTrack(at: newIndex)
                    }
                }
            }
        }
    }

    // MARK: - Direct YouTube URL Playback & Playlist Import (No AI Playlist Required)

    /// Plays a direct YouTube video or playlist URL immediately in the background (even without
    /// an existing playlist), OR appends only that video / only that URL's playlist to the queue.
    func playOrAddYouTubeURL(
        _ rawURL: String,
        mode: YouTubeURLActionMode,
        includePlaylistIfPresent: Bool
    ) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let isKo = (L10n.shared.language == .ko)
        guard let target = AIPlaylistSupport.parseYouTubeURL(trimmed) else {
            djNotice = isKo
                ? "올바른 YouTube 영상 또는 재생목록 주소를 입력해 주세요."
                : "Please enter a valid YouTube video or playlist URL."
            return
        }

        guard let ytdlpPath = resolveYTDLPBinary() else {
            YouTubeDownloaderService.shared.installOrUpdateEngine { [weak self] ok in
                guard let self else { return }
                if ok {
                    self.playOrAddYouTubeURL(trimmed, mode: mode, includePlaylistIfPresent: includePlaylistIfPresent)
                } else {
                    self.djNotice = isKo
                        ? "유튜브 스트리밍 엔진(yt-dlp) 설치에 실패했습니다."
                        : "Failed to install the YouTube streaming engine (yt-dlp)."
                }
            }
            djNotice = isKo ? "yt-dlp 엔진 설치 중…" : "Installing yt-dlp engine…"
            return
        }

        let fetchPlaylist: Bool
        switch target {
        case .video:
            fetchPlaylist = false
        case .playlist:
            fetchPlaylist = true
        case .videoInPlaylist:
            fetchPlaylist = includePlaylistIfPresent
        }

        stateLock.lock()
        directURLToken &+= 1
        let myURLToken = directURLToken
        stateLock.unlock()

        func isURLStale() -> Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            return directURLToken != myURLToken
        }

        isLoadingDirectURL = true
        djNotice = fetchPlaylist
            ? (isKo ? "유튜브 재생목록 정보를 불러오는 중…" : "Loading YouTube playlist…")
            : (isKo ? "유튜브 영상 정보를 불러오는 중…" : "Loading YouTube track…")

        curationQueue.async { [weak self] in
            guard let self, !isURLStale() else { return }

            let resolvedTitle: String?
            let candidates: [YouTubeSearchCandidate]
            var chapterTracks: [AIPlaylistTrack] = []

            if fetchPlaylist, let playlistID = target.playlistID {
                // Prefer yt-dlp --flat-playlist for user-supplied playlist URLs because it follows
                // all YouTube playlist continuation pages cleanly (up to maxDirectPlaylistTracks = 200),
                // falling back to InnerTube /next if yt-dlp returns empty.
                let ytdlpResult = Self.fetchYTDLPURLMetadata(
                    ytdlpPath: ytdlpPath,
                    url: "https://www.youtube.com/playlist?list=\(playlistID)",
                    playlistMode: true
                )
                var mergedTitle = ytdlpResult.title
                var mergedCandidates = ytdlpResult.candidates
                if mergedCandidates.isEmpty {
                    let innerResult = Self.fetchInnerTubePlaylistCandidates(playlistID: playlistID, korean: isKo)
                    mergedTitle = innerResult.playlistTitle
                    mergedCandidates = innerResult.candidates
                }
                // If the URL specified a concrete video (`watch?v=VID&list=PID`) outside the returned slice,
                // prepend that video (with minimal fallback metadata if lookup failed) and keep the cap at maxDirectPlaylistTracks.
                if let vid = target.videoID,
                   !mergedCandidates.contains(where: { $0.videoID == vid }) {
                    let singleRes = Self.fetchYTDLPURLMetadata(
                        ytdlpPath: ytdlpPath,
                        url: "https://www.youtube.com/watch?v=\(vid)",
                        playlistMode: false
                    )
                    if let first = singleRes.candidates.first {
                        mergedCandidates.insert(first, at: 0)
                    } else if let oembed = Self.fetchYouTubeOEmbed(videoID: vid) {
                        mergedCandidates.insert(oembed, at: 0)
                    } else {
                        mergedCandidates.insert(
                            YouTubeSearchCandidate(
                                videoID: vid,
                                title: "YouTube (\(vid))",
                                uploader: "",
                                durationSeconds: nil,
                                thumbnailURL: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
                            ),
                            at: 0
                        )
                    }
                    if mergedCandidates.count > AIPlaylistSupport.maxDirectPlaylistTracks {
                        mergedCandidates = Array(mergedCandidates.prefix(AIPlaylistSupport.maxDirectPlaylistTracks))
                    }
                }
                resolvedTitle = mergedTitle
                candidates = mergedCandidates
            } else if let videoID = target.videoID {
                let ytdlpResult = Self.fetchYTDLPURLMetadataWithChapters(
                    ytdlpPath: ytdlpPath,
                    url: "https://www.youtube.com/watch?v=\(videoID)"
                )
                if ytdlpResult.chapterTracks.count >= 2 {
                    resolvedTitle = ytdlpResult.albumTitle
                    chapterTracks = ytdlpResult.chapterTracks
                    candidates = []
                } else if !ytdlpResult.candidates.isEmpty {
                    resolvedTitle = nil
                    candidates = ytdlpResult.candidates
                } else if let oembed = Self.fetchYouTubeOEmbed(videoID: videoID) {
                    resolvedTitle = nil
                    candidates = [oembed]
                } else {
                    resolvedTitle = nil
                    candidates = [
                        YouTubeSearchCandidate(
                            videoID: videoID,
                            title: "YouTube (\(videoID))",
                            uploader: "",
                            durationSeconds: nil,
                            thumbnailURL: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
                        ),
                    ]
                }
            } else {
                resolvedTitle = nil
                candidates = []
            }

            if isURLStale() { return }

            let isChapterSplit = (chapterTracks.count >= 2)
            let builtTracks: [AIPlaylistTrack] = isChapterSplit
                ? chapterTracks
                : candidates.map { cand in
                    let meta = AIPlaylistSupport.cleanTrackDisplayMetadata(videoTitle: cand.title, uploader: cand.uploader)
                    return AIPlaylistTrack(
                        id: cand.videoID,
                        title: meta.title,
                        artist: meta.artist,
                        channel: cand.uploader,
                        durationSeconds: cand.durationSeconds,
                        thumbnailURL: cand.thumbnailURL,
                        reason: nil
                    )
                }

            DispatchQueue.main.async {
                guard !isURLStale() else { return }
                self.isLoadingDirectURL = false

                guard !builtTracks.isEmpty else {
                    self.djNotice = isKo
                        ? "해당 YouTube 주소에서 재생할 항목을 찾지 못했습니다."
                        : "Could not find playable tracks at that YouTube URL."
                    return
                }

                switch mode {
                case .playNow:
                    if fetchPlaylist || isChapterSplit {
                        self.cancelGeneration()
                        self.stopPlaybackOnly()
                        self.shuffleEnabled = false
                        self.queuedShuffleNextIndex = nil
                        self.tracks = builtTracks
                        self.playlistTitle = resolvedTitle ?? (isKo ? "YouTube 재생목록" : "YouTube Playlist")
                        self.lastEngineDetail = isChapterSplit ? (isKo ? "YouTube 챕터 분할" : "YouTube Chapters") : "YouTube URL"
                        self.tracksPlayedSinceLastDJTalk = 0
                        self.recentPlayedTracksSinceLastDJTalk = []
                        let startIdx: Int = {
                            if !isChapterSplit, let vid = target.videoID, let idx = builtTracks.firstIndex(where: { $0.id == vid }) {
                                return idx
                            }
                            return 0
                        }()
                        self.djNotice = isChapterSplit
                            ? (isKo
                                ? "한 영상의 \(builtTracks.count)곡을 챕터별로 자동 분할했습니다. 곡 사이 DJ 멘트가 정상 재생됩니다."
                                : "Split \(builtTracks.count) songs from video chapters so DJ commentary plays between tracks.")
                            : (isKo
                                ? "YouTube 재생목록 \(builtTracks.count)곡을 불러와 백그라운드 재생을 시작합니다."
                                : "Loaded \(builtTracks.count) tracks from YouTube playlist.")
                        self.playTrack(at: startIdx)
                    } else if let track = builtTracks.first {
                        // Play directly in background even when no playlist exists!
                        if let existingIdx = self.tracks.firstIndex(where: { $0.id == track.id }) {
                            self.djNotice = isKo
                                ? "백그라운드 재생: \(track.title)"
                                : "Playing in background: \(track.title)"
                            self.playTrack(at: existingIdx)
                        } else if self.tracks.isEmpty {
                            self.playlistTitle = track.title
                            self.lastEngineDetail = "YouTube URL"
                            self.tracks = [track]
                            self.tracksPlayedSinceLastDJTalk = 0
                            self.recentPlayedTracksSinceLastDJTalk = []
                            self.djNotice = isKo
                                ? "백그라운드 바로 재생: \(track.title)"
                                : "Playing directly in background: \(track.title)"
                            self.playTrack(at: 0)
                        } else {
                            let insertIdx = min((self.currentTrackIndex ?? -1) + 1, self.tracks.count)
                            self.tracks.insert(track, at: insertIdx)
                            self.djNotice = isKo
                                ? "백그라운드 바로 재생: \(track.title)"
                                : "Playing in background: \(track.title)"
                            self.playTrack(at: insertIdx)
                        }
                    }

                case .appendToPlaylist:
                    var existingIDs = Set(self.tracks.map(\.id))
                    var addedCount = 0
                    for track in builtTracks {
                        if existingIDs.insert(track.id).inserted {
                            self.tracks.append(track)
                            addedCount += 1
                        }
                    }
                    if self.playlistTitle.isEmpty {
                        self.playlistTitle = resolvedTitle ?? builtTracks.first?.title ?? (isKo ? "YouTube 재생목록" : "YouTube Playlist")
                    }
                    if self.lastEngineDetail.isEmpty {
                        self.lastEngineDetail = "YouTube URL"
                    }
                    if addedCount > 0 {
                        if isChapterSplit {
                            self.djNotice = isKo
                                ? "영상의 \(addedCount)곡 챕터를 재생목록에 추가했습니다."
                                : "Added \(addedCount) chapter tracks from the video."
                        } else {
                            self.djNotice = fetchPlaylist
                                ? (isKo ? "주소의 재생목록에서 \(addedCount)곡을 목록에 추가했습니다." : "Added \(addedCount) tracks from the playlist URL.")
                                : (isKo ? "‘\(builtTracks[0].title)’ 곡을 재생목록에 추가했습니다." : "Added ‘\(builtTracks[0].title)’ to the playlist.")
                        }
                    } else {
                        self.djNotice = isKo
                            ? "이미 재생목록에 들어 있는 곡입니다."
                            : "Already in the current playlist."
                    }
                }
            }
        }
    }

    private static func fetchYouTubeOEmbed(videoID: String) -> YouTubeSearchCandidate? {
        guard AIPlaylistSupport.isValidYouTubeVideoID(videoID) else { return nil }
        var comps = URLComponents(string: "https://www.youtube.com/oembed")
        comps?.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoID)"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5.0)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5.0
        cfg.timeoutIntervalForResource = 6.0
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let sem = DispatchSemaphore(value: 0)
        var parsed: YouTubeSearchCandidate?
        session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            guard err == nil,
                  let data,
                  let http = resp as? HTTPURLResponse,
                  http.statusCode == 200 else {
                return
            }
            parsed = AIPlaylistSupport.parseYouTubeOEmbed(data, videoID: videoID)
        }.resume()
        _ = sem.wait(timeout: .now() + 6.5)
        return parsed
    }

    private static func fetchInnerTubePlaylistCandidates(
        playlistID: String,
        korean: Bool
    ) -> (playlistTitle: String?, candidates: [YouTubeSearchCandidate]) {
        guard AIPlaylistSupport.isValidYouTubePlaylistID(playlistID, allowRadioMix: true) else {
            return (nil, [])
        }
        let payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20260401.01.00",
                    "hl": korean ? "ko" : "en",
                    "gl": korean ? "KR" : "US",
                ],
            ],
            "playlistId": playlistID,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload),
              let data = performInnerTubePost(
                  endpoint: AIPlaylistSupport.innerTubeNextEndpoint,
                  body: body,
                  korean: korean,
                  timeout: 6.0
              ) else {
            return (nil, [])
        }
        return AIPlaylistSupport.parseInnerTubePlaylistCandidates(data, maxSongs: AIPlaylistSupport.maxDirectPlaylistTracks)
    }

    private static func fetchYTDLPURLMetadata(
        ytdlpPath: String,
        url: String,
        playlistMode: Bool
    ) -> (title: String?, candidates: [YouTubeSearchCandidate]) {
        var args = [
            "--no-warnings",
            "--ignore-errors",
            "--skip-download",
            "-J",
        ]
        if playlistMode {
            args.append(contentsOf: ["--flat-playlist", "--playlist-end", "\(AIPlaylistSupport.maxDirectPlaylistTracks)"])
        } else {
            args.append("--no-playlist")
        }
        args.append(contentsOf: ["--", url])

        let env = ytdlpEnvironment()
        let res = BoundedProcessRunner.runInNewSession(
            ytdlpPath,
            args,
            timeout: playlistMode ? 25 : 12,
            maxOutputBytes: 8 * 1024 * 1024,
            environment: env
        )
        guard !res.timedOut, !res.output.isEmpty else { return (nil, []) }
        return AIPlaylistSupport.parseYTDLPURLMetadata(res.output, maxSongs: AIPlaylistSupport.maxDirectPlaylistTracks)
    }

    private static func fetchYTDLPURLMetadataWithChapters(
        ytdlpPath: String,
        url: String
    ) -> (albumTitle: String?, chapterTracks: [AIPlaylistTrack], candidates: [YouTubeSearchCandidate]) {
        let args = [
            "--no-warnings",
            "--ignore-errors",
            "--skip-download",
            "--no-playlist",
            "-J",
            "--",
            url,
        ]
        let env = ytdlpEnvironment()
        let res = BoundedProcessRunner.runInNewSession(
            ytdlpPath,
            args,
            timeout: 15,
            maxOutputBytes: 8 * 1024 * 1024,
            environment: env
        )
        guard !res.timedOut, !res.output.isEmpty else { return (nil, [], []) }
        let chapterRes = AIPlaylistSupport.parseYTDLPChapterTracks(res.output)
        if chapterRes.tracks.count >= 2 {
            return (chapterRes.albumTitle, chapterRes.tracks, [])
        }
        let plain = AIPlaylistSupport.parseYTDLPURLMetadata(res.output, maxSongs: 1)
        return (plain.title, [], plain.candidates)
    }

    // MARK: - Continue Set ("이어서 더 고르기")

    func continuePlaylist(
        note: String,
        engine: AIPlaylistEngineChoice,
        additionalCount: Int = 10,
        preferredOllamaModel: String?
    ) {
        let baseKeyword = lastKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseKeyword.isEmpty, !generationState.isBusy, !isContinuingSet else { return }
        guard let ytdlpPath = resolveYTDLPBinary() else { return }

        stateLock.lock()
        let genToken = generationToken
        stateLock.unlock()

        func isStale() -> Bool {
            stateLock.lock()
            let stale = (generationToken != genToken)
            stateLock.unlock()
            return stale
        }

        let isKo = (L10n.shared.language == .ko)
        let djEnabled = djModeEnabled
        let existingTracksSnapshot = tracks
        let clampedMore = min(max(additionalCount, 6), 20)
        isContinuingSet = true
        djNotice = isKo ? "비슷한 분위기로 \(clampedMore)곡 더 선곡하는 중…" : "Curating \(clampedMore) more tracks…"

        curationQueue.async { [weak self] in
            guard let self, !isStale() else { return }
            self.loadPersistentStoresIfNeeded()

            var usedIDs = Set(existingTracksSnapshot.map(\.id))
            var usedTrackKeys = Set(existingTracksSnapshot.compactMap {
                let k = AIPlaylistSupport.normalizedTrackKey(artist: $0.artist, title: $0.title)
                return k.isEmpty ? nil : k
            })
            let avoidCurrent = existingTracksSnapshot.map { $0.artist.isEmpty ? $0.title : "\($0.artist) - \($0.title)" }
            let combinedAvoid = Array((avoidCurrent + self.recentAvoidList(limit: 20)).prefix(40))
            let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

            let continueToneHint: String?
            let continueHostPrompt: String?
            if djEnabled {
                let voiceSnapForContinue = AIDJVoiceService.shared.synthesisSnapshot()
                continueToneHint = AIDJVoiceStyleCatalog.toneGuidance(
                    for: voiceSnapForContinue.cast,
                    engine: voiceSnapForContinue.engine,
                    assets: voiceSnapForContinue.assets
                )
                let rawContinueHostPrompt = AIPlaylistSupport.sanitizeDJHostingPrompt(
                    UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJHostPrompt)
                )
                continueHostPrompt = rawContinueHostPrompt.isEmpty ? nil : rawContinueHostPrompt
            } else {
                continueToneHint = nil
                continueHostPrompt = nil
            }
            let refKeyword = trimmedNote.isEmpty ? baseKeyword : "\(baseKeyword) \(trimmedNote)"
            let referenceTracks = (engine == .youtubeDirect || !AIPlaylistSupport.shouldFetchMoodReferences(for: refKeyword))
                ? []
                : Self.fetchMoodReferenceTracks(
                    keyword: refKeyword,
                    korean: isKo,
                    isCancelled: isStale
                )
            var added = 0
            do {
                if let curated = try AIPlaylistLLMClient.curate(
                    keyword: baseKeyword,
                    trackCount: min(AIPlaylistSupport.maxTrackCount, clampedMore + 5),
                    choice: engine,
                    preferredOllamaModel: preferredOllamaModel,
                    korean: isKo,
                    avoid: combinedAvoid,
                    continuationNote: trimmedNote.isEmpty ? nil : trimmedNote,
                    djToneHint: continueToneHint,
                    djHostingPrompt: continueHostPrompt,
                    includeDJ: djEnabled,
                    referenceTracks: referenceTracks,
                    anchorTracks: Array(avoidCurrent.prefix(12)),
                    isCancelled: isStale
                ) {
                    for seed in curated.plan.seeds {
                        if isStale() || added >= clampedMore { break }
                        if let track = self.resolveSeedToTrack(
                            seed: seed,
                            ytdlpPath: ytdlpPath,
                            korean: isKo,
                            excludingVideoIDs: usedIDs,
                            excludingTrackKeys: usedTrackKeys,
                            isCancelled: isStale
                        ) {
                            usedIDs.insert(track.id)
                            let key = AIPlaylistSupport.normalizedTrackKey(artist: track.artist, title: track.title)
                            if !key.isEmpty { usedTrackKeys.insert(key) }
                            added += 1
                            DispatchQueue.main.async {
                                guard !isStale() else { return }
                                self.tracks.append(track)
                            }
                        }
                    }
                }

                // Top up any shortfall in continuation tracks via keyless YouTube Direct search
                if !isStale() && added < clampedMore {
                    let queries = AIPlaylistSupport.directYouTubeQueries(
                        for: refKeyword,
                        count: clampedMore - added,
                        korean: isKo
                    )
                    for q in queries {
                        if isStale() || added >= clampedMore { break }
                        let cands = Self.searchYouTubeInnerTube(query: q, korean: isKo)
                            ?? Self.searchYouTube(ytdlpPath: ytdlpPath, query: q, limit: (clampedMore - added) + 8)
                        let filtered = cands.filter { c in
                            guard !usedIDs.contains(c.videoID) else { return false }
                            guard let dur = c.durationSeconds, (75...600).contains(dur) else { return false }
                            guard !AIPlaylistSupport.isDisqualifiedCandidateTitle(c.title, expectedTitle: baseKeyword) else { return false }
                            guard !AIPlaylistSupport.isLiveOrBroadcastCandidate(title: c.title, uploader: c.uploader, expectedTitle: baseKeyword) else { return false }
                            return true
                        }
                        for c in filtered.sorted(by: { AIPlaylistSupport.scoreCandidate($0) > AIPlaylistSupport.scoreCandidate($1) }) {
                            if isStale() || added >= clampedMore { break }
                            let meta = AIPlaylistSupport.cleanTrackDisplayMetadata(videoTitle: c.title, uploader: c.uploader)
                            let key = AIPlaylistSupport.normalizedTrackKey(artist: meta.artist, title: meta.title)
                            if !key.isEmpty && !usedTrackKeys.insert(key).inserted { continue }
                            guard usedIDs.insert(c.videoID).inserted else { continue }
                            let track = AIPlaylistTrack(
                                id: c.videoID,
                                title: meta.title,
                                artist: meta.artist,
                                channel: c.uploader,
                                durationSeconds: c.durationSeconds,
                                thumbnailURL: c.thumbnailURL,
                                reason: nil
                            )
                            added += 1
                            DispatchQueue.main.async {
                                guard !isStale() else { return }
                                self.tracks.append(track)
                            }
                        }
                    }
                }
                self.persistResolveCache()
                let totalAdded = added
                DispatchQueue.main.async {
                    guard !isStale() else { return }
                    self.isContinuingSet = false
                    self.djNotice = totalAdded > 0
                        ? (isKo ? "\(totalAdded)곡을 재생 목록 뒤에 이어 붙였습니다." : "Added \(totalAdded) more tracks to the queue.")
                        : (isKo ? "새로 추가할 곡을 찾지 못했습니다." : "Could not find additional distinct tracks.")
                }
            } catch {
                DispatchQueue.main.async {
                    guard !isStale() else { return }
                    self.isContinuingSet = false
                    self.djNotice = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Listener Story Postcard ("사연 엽서") & Crisis Safety Bypass

    func submitListenerLetter(
        nickname: String,
        story rawStory: String,
        requestedSong rawSong: String,
        playImmediately: Bool,
        engine: AIPlaylistEngineChoice,
        preferredOllamaModel: String?,
        allowCrisisInterrupt: Bool = true
    ) {
        let story = rawStory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !story.isEmpty else { return }

        let isKo = (L10n.shared.language == .ko)
        let voiceSnap = AIDJVoiceService.shared.synthesisSnapshot()

        // 1. SAFETY FIRST (runs even if another normal postcard is currently preparing):
        // crisis / self-harm signal immediately halts current music/generation/queued banter
        // and bypasses LLM banter & song recommendations completely.
        // Remote listen-together postcards pass `allowCrisisInterrupt: false` so an untrusted
        // room guest cannot hijack or halt the host's active radio session (they receive a direct
        // helpline response from the HTTP server instead).
        if AIDJVoiceSupport.containsCrisisSignal(story) || AIDJVoiceSupport.containsCrisisSignal(rawSong) {
            guard allowCrisisInterrupt else { return }
            cancelGeneration()
            stopPlaybackOnly()
            activeCrisisBanner = true
            djNotice = isKo
                ? "마음이 많이 힘드시다면 자살예방 상담전화 109(24시간 무료)로 꼭 도움을 받아보세요."
                : "If you are in distress, please reach out to 988 (24/7) or your local crisis helpline."
            let crisisClips = AIDJVoiceSupport.safeCrisisClips(
                cast: voiceSnap.cast,
                korean: isKo,
                useStyleFallback: voiceSnap.engine == .supertonic3
            )
            if let first = crisisClips.first {
                activeDJSpeakerName = first.hostName
                activeDJSubtitle = first.text
            }
            if voiceSnap.isReady {
                stateLock.lock()
                letterToken &+= 1
                let myLetterTok = letterToken
                playbackToken &+= 1
                let myPlaybackTok = playbackToken
                stateLock.unlock()

                func isCrisisStale() -> Bool {
                    stateLock.lock()
                    defer { stateLock.unlock() }
                    return letterToken != myLetterTok || playbackToken != myPlaybackTok
                }

                isSubmittingLetter = true
                djSynthQueue.async { [weak self] in
                    guard let self else { return }
                    let prepared = self.synthesizeClipsSync(crisisClips, snapshot: voiceSnap, isCancelled: isCrisisStale)
                    DispatchQueue.main.async {
                        guard !isCrisisStale() else { return }
                        self.isSubmittingLetter = false
                        guard !prepared.isEmpty else { return }
                        MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
                        self.playDJSpeechSequence(clips: prepared, token: myPlaybackTok) {
                            self.playbackState = .stopped
                            NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)
                            AIDJListenTogetherService.shared.markIdle()
                        }
                    }
                }
            }
            return
        }

        guard djModeEnabled, !isSubmittingLetter else { return }

        stateLock.lock()
        letterToken &+= 1
        let myLetterToken = letterToken
        let myGenToken = generationToken
        stateLock.unlock()

        func isLetterStale() -> Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            return letterToken != myLetterToken || generationToken != myGenToken
        }

        // Invalidate any previously queued postcard so it cannot play while this new one prepares.
        pendingLetterPackage = nil
        queuedLetterSummary = nil
        isSubmittingLetter = true
        djNotice = isKo ? "DJ가 사연을 읽고 선곡을 준비하고 있어요…" : "Preparing your listener postcard…"

        let ytdlpPath = resolveYTDLPBinary()
        let existingIDs = Set(tracks.map(\.id))

        letterQueue.async { [weak self] in
            guard let self, !isLetterStale() else { return }
            self.loadPersistentStoresIfNeeded()

            let cleanSong = rawSong.trimmingCharacters(in: .whitespacesAndNewlines)
            let letterToneHint = AIDJVoiceStyleCatalog.toneGuidance(
                for: voiceSnap.cast,
                engine: voiceSnap.engine,
                assets: voiceSnap.assets
            )
            let rawLetterHostPrompt = AIPlaylistSupport.sanitizeDJHostingPrompt(
                UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJHostPrompt)
            )
            let letterHostPrompt: String? = rawLetterHostPrompt.isEmpty ? nil : rawLetterHostPrompt
            let plan = AIPlaylistLLMClient.generateLetterPlan(
                nickname: nickname,
                story: story,
                requestedSong: cleanSong.isEmpty ? nil : cleanSong,
                cast: voiceSnap.cast,
                korean: isKo,
                choice: engine,
                preferredOllamaModel: preferredOllamaModel,
                djToneHint: letterToneHint,
                djHostingPrompt: letterHostPrompt,
                useStyleFallback: voiceSnap.engine == .supertonic3,
                isCancelled: isLetterStale
            )
            if isLetterStale() { return }

            // Resolve requested or AI-recommended song
            var resolvedTrack: AIPlaylistTrack?
            if let plan, let title = plan.suggestedTitle {
                let seed = AIPlaylistCuratedSeed(
                    artist: plan.suggestedArtist ?? "",
                    title: title,
                    query: plan.suggestedQuery ?? "\(plan.suggestedArtist ?? "") \(title) official audio",
                    reason: plan.suggestedReason,
                    artistSpoken: plan.suggestedArtistSpoken,
                    titleSpoken: plan.suggestedTitleSpoken
                )
                resolvedTrack = self.resolveSeedToTrack(
                    seed: seed,
                    ytdlpPath: ytdlpPath ?? "",
                    korean: isKo,
                    excludingVideoIDs: [],
                    excludingTrackKeys: [],
                    isCancelled: isLetterStale
                )
            } else if !cleanSong.isEmpty && !isLetterStale() {
                let cands = Self.searchYouTubeInnerTube(query: cleanSong, korean: isKo)
                    ?? (ytdlpPath.map { Self.searchYouTube(ytdlpPath: $0, query: cleanSong, limit: 5) } ?? [])
                let cleanCands = cands.filter { c in
                    guard let dur = c.durationSeconds, (75...600).contains(dur) else { return false }
                    return !AIPlaylistSupport.isDisqualifiedCandidateTitle(c.title, expectedTitle: cleanSong)
                }
                if !isLetterStale(),
                   let best = AIPlaylistSupport.bestCandidate(from: cleanCands, excludingVideoIDs: []) {
                    let meta = AIPlaylistSupport.cleanTrackDisplayMetadata(videoTitle: best.title, uploader: best.uploader)
                    resolvedTrack = AIPlaylistTrack(
                        id: best.videoID,
                        title: meta.title,
                        artist: meta.artist,
                        channel: best.uploader,
                        durationSeconds: best.durationSeconds,
                        thumbnailURL: best.thumbnailURL,
                        reason: plan?.suggestedReason
                    )
                }
            }
            if isLetterStale() { return }
            self.persistResolveCache()

            let clips = AIDJVoiceSupport.buildLetterPlaybackClips(
                nickname: nickname,
                story: story,
                plan: plan,
                resolvedTrack: resolvedTrack,
                cast: voiceSnap.cast,
                korean: isKo,
                useStyleFallback: voiceSnap.engine == .supertonic3
            )

            let prepared: [PreparedSpeechClip] = voiceSnap.isReady
                ? self.synthesizeClipsSync(clips, snapshot: voiceSnap, isCancelled: isLetterStale)
                : []
            if isLetterStale() { return }

            let nickLabel = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary: String
            if let resolvedTrack {
                summary = isKo
                    ? "\(nickLabel.isEmpty ? "청취자" : nickLabel) 사연 + \(resolvedTrack.title)"
                    : "Postcard from \(nickLabel.isEmpty ? "Listener" : nickLabel) + \(resolvedTrack.title)"
            } else {
                summary = isKo
                    ? "\(nickLabel.isEmpty ? "청취자" : nickLabel) 사연"
                    : "Postcard from \(nickLabel.isEmpty ? "Listener" : nickLabel)"
            }

            let pkg = QueuedLetterPackage(clips: prepared, textClips: clips, track: resolvedTrack, summary: summary)

            DispatchQueue.main.async {
                guard !isLetterStale() else { return }
                self.isSubmittingLetter = false
                guard self.djModeEnabled else { return }
                if playImmediately || self.playbackState == .stopped || self.currentTrack == nil {
                    self.presentLetterPackageNow(pkg, existingIDs: existingIDs)
                } else {
                    self.pendingLetterPackage = pkg
                    self.queuedLetterSummary = isKo
                        ? "예약됨: \(summary) (현재 곡이 끝나면 소개됩니다)"
                        : "Queued: \(summary) (plays after current song)"
                    self.djNotice = self.queuedLetterSummary
                }
            }
        }
    }

    private func presentLetterPackageNow(
        _ pkg: QueuedLetterPackage,
        existingIDs: Set<String>
    ) {
        guard djModeEnabled else {
            pendingLetterPackage = nil
            queuedLetterSummary = nil
            return
        }
        let isKo = (L10n.shared.language == .ko)
        pendingLetterPackage = nil
        queuedLetterSummary = nil

        var targetTrackIndex: Int?
        if let song = pkg.track {
            if let existingIdx = tracks.firstIndex(where: { $0.id == song.id }), existingIDs.contains(song.id) {
                targetTrackIndex = existingIdx
            } else {
                let insertIdx = min((currentTrackIndex ?? -1) + 1, tracks.count)
                tracks.insert(song, at: insertIdx)
                targetTrackIndex = insertIdx
            }
        }

        if !pkg.clips.isEmpty {
            stateLock.lock()
            playbackToken &+= 1
            let token = playbackToken
            stateLock.unlock()

            tracksPlayedSinceLastDJTalk = 0
            recentPlayedTracksSinceLastDJTalk = []
            tearDownPlayer()
            MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
            djNotice = nil
            playDJSpeechSequence(clips: pkg.clips, token: token) { [weak self] in
                guard let self else { return }
                if let idx = targetTrackIndex, idx < self.tracks.count {
                    self.playTrack(at: idx)
                } else {
                    self.nextTrack(allowDJTransition: false)
                }
            }
        } else {
            // Voice engine off or not installed: play requested track first, then display postcard captions
            if let idx = targetTrackIndex, idx < tracks.count {
                playTrack(at: idx)
            }
            activeDJSpeakerName = pkg.textClips.first?.hostName ?? "DJ"
            activeDJSubtitle = pkg.textClips.map(\.text).joined(separator: " ")
            djNotice = isKo
                ? "DJ 음성이 꺼져 있어 자막으로 사연을 표시했습니다."
                : "Voice engine is off; showing postcard script as captions."
        }
    }

    // MARK: - Playback Controls & Unified DJ Speech State Machine

    private func playFirstTrackWithOptionalOpening(at index: Int, genToken: UInt64) {
        guard index >= 0 && index < tracks.count else { return }
        guard djModeEnabled else {
            playTrack(at: index)
            return
        }
        let voiceSnap = AIDJVoiceService.shared.synthesisSnapshot()
        let shouldSpeakOpening = voiceSnap.isReady
            && voiceSnap.cast.speakOpeningIntro
            && openingIntroSpokenForToken != genToken

        guard shouldSpeakOpening else {
            playTrack(at: index)
            return
        }

        openingIntroSpokenForToken = genToken
        tracksPlayedSinceLastDJTalk = 0
        recentPlayedTracksSinceLastDJTalk = []
        djTalkSlotIndex = 0
        let isKo = (L10n.shared.language == .ko)
        let firstTrack = tracks[index]
        let hour = Calendar.current.component(.hour, from: Date())
        let clips = AIDJVoiceSupport.buildOpeningClips(
            planTitle: playlistTitle.isEmpty ? lastKeyword : playlistTitle,
            intro: pendingOpeningIntro,
            firstTrack: firstTrack,
            cast: voiceSnap.cast,
            korean: isKo,
            hour: hour,
            useStyleFallback: voiceSnap.engine == .supertonic3
        )
        guard !clips.isEmpty else {
            playTrack(at: index)
            return
        }

        stateLock.lock()
        playbackToken &+= 1
        let token = playbackToken
        stateLock.unlock()

        currentTrackIndex = index
        openingIntroSynthesisToken = token
        openingIntroTargetIndex = index
        playbackState = .loading
        loadingHint = isKo ? "DJ 오프닝 멘트 & 첫 곡 준비 중…" : "Preparing DJ intro & first track…"
        MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)

        // Start downloading Track 1 audio in parallel while synthesizing opening intro,
        // registered under prefetch state so playTrack(at: 0) coalesces without duplicate downloads!
        let ytdlpPath = resolveYTDLPBinary()
        let ffmpegPath = resolveFFmpegBinary()
        if let ytdlpPath {
            let preCancel = AIPlaylistProcessCancellation()
            let preGroup = DispatchGroup()
            var prevCancel: AIPlaylistProcessCancellation?
            stateLock.lock()
            prevCancel = prefetchCancellation
            prefetchCancellation = preCancel
            prefetchVideoID = firstTrack.id
            prefetchGroup = preGroup
            preGroup.enter()
            stateLock.unlock()
            prevCancel?.cancel()

            prefetchQueue.async { [weak self] in
                defer {
                    self?.stateLock.lock()
                    if self?.prefetchVideoID == firstTrack.id {
                        self?.prefetchVideoID = nil
                        self?.prefetchCancellation = nil
                        self?.prefetchGroup = nil
                    }
                    self?.stateLock.unlock()
                    preGroup.leave()
                }
                guard let self, !preCancel.isCancelled else { return }
                _ = self.prepareCachedAudioFile(
                    ytdlpPath: ytdlpPath,
                    ffmpegPath: ffmpegPath,
                    track: firstTrack,
                    cancellation: preCancel
                )
            }
        }

        djSynthQueue.async { [weak self] in
            guard let self else { return }
            let prepared = self.synthesizeClipsSync(clips, snapshot: voiceSnap) {
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return self.playbackToken != token
            }
            DispatchQueue.main.async {
                self.stateLock.lock()
                let stale = (self.playbackToken != token)
                self.stateLock.unlock()
                guard !stale else { return }
                self.openingIntroSynthesisToken = nil
                self.openingIntroTargetIndex = nil
                self.loadingHint = ""
                if prepared.isEmpty || !self.djModeEnabled {
                    self.playTrack(at: index)
                } else {
                    self.playDJSpeechSequence(clips: prepared, token: token) { [weak self] in
                        self?.playTrack(at: index)
                    }
                }
            }
        }
    }

    func playTrack(at index: Int) {
        guard index >= 0 && index < tracks.count else { return }
        queuedShuffleNextIndex = nil
        waitingForNextResolvedTrack = false
        openingIntroSynthesisToken = nil
        openingIntroTargetIndex = nil
        stopDJSpeechOnly(invokeCompletion: false)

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
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)

        let nextDownloadCancel = AIPlaylistProcessCancellation()
        let downloadCancel: AIPlaylistProcessCancellation
        var adoptedPrefetchGroup: DispatchGroup?
        var prevActiveCancel: AIPlaylistProcessCancellation?
        var unrelatedPrefetchCancel: AIPlaylistProcessCancellation?

        let mediaVideoID = track.effectiveVideoID
        stateLock.lock()
        playbackToken &+= 1
        let token = playbackToken
        prevActiveCancel = activeDownloadCancellation
        if prefetchVideoID == mediaVideoID, let existingGroup = prefetchGroup, let existingCancel = prefetchCancellation {
            adoptedPrefetchGroup = existingGroup
            downloadCancel = existingCancel
            activeDownloadCancellation = existingCancel
            activeDownloadVideoID = mediaVideoID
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
            activeDownloadVideoID = mediaVideoID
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
                let waitBudget: TimeInterval = track.isChapterTrack ? 120 : 45
                let waitResult = group.wait(timeout: .now() + waitBudget)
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
                self.stateLock.lock()
                let postWaitStale = (self.playbackToken != token)
                self.stateLock.unlock()
                guard !postWaitStale, !downloadCancel.isCancelled else { return }
            }

            let result = self.prepareCachedAudioFile(
                ytdlpPath: ytdlpPath,
                ffmpegPath: ffmpegPath,
                track: track,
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
                    self.recordRecentTrack(track)
                    self.startAVPlayer(with: localFileURL, track: track, token: token)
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

    func skipDJTalk() {
        guard isDJSpeaking else { return }
        stopDJSpeechOnly(invokeCompletion: true)
    }

    /// Plays today's "별그대소식 (오늘의 밤하늘 별자리)" DJ corner immediately on demand.
    func playStarNewsNow() {
        guard djModeEnabled else { return }
        let isKo = (L10n.shared.language == .ko)
        let voiceSnap = AIDJVoiceService.shared.synthesisSnapshot()
        let fact = AIDJRadioCornerSupport.computeStarNews(date: Date(), city: voiceSnap.cast.resolvedWeatherCity)
        let clips = AIDJRadioCornerSupport.buildStarNewsClips(
            fact: fact,
            cast: voiceSnap.cast,
            korean: isKo,
            useStyleFallback: voiceSnap.engine == .supertonic3,
            nextTrack: nil
        )
        guard !clips.isEmpty else { return }

        guard voiceSnap.isReady else {
            activeDJSpeakerName = clips.first?.hostName ?? "DJ"
            activeDJSubtitle = clips.map(\.text).joined(separator: " ")
            djNotice = isKo
                ? "DJ 음성이 꺼져 있어 별그대소식을 자막으로 표시했습니다."
                : "Voice engine is off; displaying Star News as captions."
            return
        }

        let wasPlayingTrackIndex = (playbackState == .playing && !isDJSpeaking) ? currentTrackIndex : nil
        stateLock.lock()
        playbackToken &+= 1
        let tok = playbackToken
        stateLock.unlock()

        tearDownPlayer()
        MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
        playbackState = .loading
        loadingHint = isKo ? "별그대소식 밤하늘 코너 준비 중…" : "Preparing Star News corner…"
        djNotice = nil

        djSynthQueue.async { [weak self] in
            guard let self else { return }
            let prepared = self.synthesizeClipsSync(clips, snapshot: voiceSnap) {
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return self.playbackToken != tok
            }
            DispatchQueue.main.async {
                self.stateLock.lock()
                let stale = (self.playbackToken != tok)
                self.stateLock.unlock()
                guard !stale else { return }
                self.loadingHint = ""
                guard !prepared.isEmpty else {
                    self.activeDJSpeakerName = clips.first?.hostName ?? "DJ"
                    self.activeDJSubtitle = clips.map(\.text).joined(separator: " ")
                    if let resumeIdx = wasPlayingTrackIndex, resumeIdx < self.tracks.count {
                        self.playTrack(at: resumeIdx)
                    } else {
                        self.playbackState = .stopped
                        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)
                        AIDJListenTogetherService.shared.markIdle()
                    }
                    return
                }
                self.playDJSpeechSequence(clips: prepared, token: tok) { [weak self] in
                    guard let self else { return }
                    if let resumeIdx = wasPlayingTrackIndex, resumeIdx < self.tracks.count {
                        self.playTrack(at: resumeIdx)
                    } else {
                        self.playbackState = .stopped
                        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)
                        AIDJListenTogetherService.shared.markIdle()
                    }
                }
            }
        }
    }

    func togglePlayPause() {
        if isDJSpeaking, let dj = djAudioPlayer {
            if dj.isPlaying {
                dj.pause()
                playbackState = .paused
            } else {
                MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
                dj.play()
                playbackState = .playing
            }
            publishToDynamicIsland()
            AIDJListenTogetherService.shared.updatePlayPauseOrSeek(
                isPlaying: playbackState == .playing,
                positionSeconds: dj.currentTime
            )
            return
        }
        switch playbackState {
        case .playing:
            player?.pause()
            playbackState = .paused
            publishToDynamicIsland()
            AIDJListenTogetherService.shared.updatePlayPauseOrSeek(isPlaying: false, positionSeconds: currentTimeSeconds)
        case .paused:
            MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
            player?.play()
            playbackState = .playing
            publishToDynamicIsland()
            AIDJListenTogetherService.shared.updatePlayPauseOrSeek(isPlaying: true, positionSeconds: currentTimeSeconds)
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

    private func resolvedNextTrackIndex(consumeQueuedShuffle: Bool) -> Int? {
        guard !tracks.isEmpty else { return nil }
        if shuffleEnabled && tracks.count > 1 {
            if let queued = queuedShuffleNextIndex,
               queued >= 0, queued < tracks.count,
               queued != currentTrackIndex {
                if consumeQueuedShuffle { queuedShuffleNextIndex = nil }
                return queued
            }
            var candidate = Int.random(in: 0..<tracks.count)
            if candidate == currentTrackIndex {
                candidate = (candidate + 1) % tracks.count
            }
            queuedShuffleNextIndex = consumeQueuedShuffle ? nil : candidate
            return candidate
        }
        queuedShuffleNextIndex = nil
        let current = currentTrackIndex ?? -1
        if current + 1 < tracks.count {
            return current + 1
        } else if repeatAllEnabled && tracks.count > 1 {
            return 0
        } else if repeatAllEnabled && tracks.count == 1 {
            return 0
        }
        return nil
    }

    private func recordCompletedTrackForDailyStarNews(nowDate: Date, timeZone: TimeZone) -> String {
        let todayKey = AIDJRadioCornerSupport.dayKey(for: nowDate, timeZone: timeZone)
        if starNewsCountDayKey != todayKey {
            starNewsCountDayKey = todayKey
            tracksCompletedTodayForStarNews = 0
        }
        tracksCompletedTodayForStarNews += 1
        UserDefaults.standard.set(starNewsCountDayKey, forKey: DefaultsKey.aiPlaylistDJDailyTrackCountDay)
        UserDefaults.standard.set(tracksCompletedTodayForStarNews, forKey: DefaultsKey.aiPlaylistDJDailyTrackCount)
        return todayKey
    }

    func nextTrack(allowDJTransition: Bool = false) {
        guard !tracks.isEmpty else { return }

        // Count every naturally finished song toward today's 7-song Star News threshold
        // (even if a listener postcard interrupts or the playlist reached its final song).
        let transitionNow = Date()
        var countedTodayKey: String?
        if allowDJTransition, let curIdx = currentTrackIndex, curIdx >= 0, curIdx < tracks.count {
            let voiceSnap = AIDJVoiceService.shared.synthesisSnapshot()
            countedTodayKey = recordCompletedTrackForDailyStarNews(
                nowDate: transitionNow,
                timeZone: voiceSnap.cast.resolvedWeatherCity.timeZone
            )
        }

        // If a listener postcard was queued for the next natural song boundary, play it first!
        if djModeEnabled, allowDJTransition, let queuedLetter = pendingLetterPackage {
            let existingIDs = Set(tracks.map(\.id))
            presentLetterPackageNow(queuedLetter, existingIDs: existingIDs)
            return
        }

        guard let targetIdx = resolvedNextTrackIndex(consumeQueuedShuffle: true) else {
            stopPlaybackOnly()
            return
        }

        if djModeEnabled,
           allowDJTransition,
           let curIdx = currentTrackIndex,
           curIdx >= 0, curIdx < tracks.count,
           targetIdx < tracks.count {
            let fromTrack = tracks[curIdx]
            let toTrack = tracks[targetIdx]
            let voiceSnap = AIDJVoiceService.shared.synthesisSnapshot()
            let nowDate = transitionNow
            let todayKey = countedTodayKey ?? AIDJRadioCornerSupport.dayKey(for: nowDate, timeZone: voiceSnap.cast.resolvedWeatherCity.timeZone)
            let lastStarNewsDay = UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJLastStarNewsDay)

            // Record this finished track in the current interval window
            tracksPlayedSinceLastDJTalk += 1
            if recentPlayedTracksSinceLastDJTalk.last?.id != fromTrack.id {
                recentPlayedTracksSinceLastDJTalk.append(fromTrack)
                let maxKeep = max(voiceSnap.cast.clampedCommentaryInterval, 3)
                if recentPlayedTracksSinceLastDJTalk.count > maxKeep {
                    recentPlayedTracksSinceLastDJTalk.removeFirst(recentPlayedTracksSinceLastDJTalk.count - maxKeep)
                }
            }

            let starNewsDue = AIDJRadioCornerSupport.shouldTriggerDailyStarNews(
                completedTracks: tracksCompletedTodayForStarNews,
                lastStarNewsDay: lastStarNewsDay,
                date: nowDate,
                cast: voiceSnap.cast
            )
            let regularTalkDue = AIDJVoiceSupport.shouldSpeakTransition(
                cast: voiceSnap.cast,
                tracksCompletedSinceLastTalk: tracksPlayedSinceLastDJTalk
            )

            if voiceSnap.isReady && (starNewsDue || regularTalkDue) {
                let recentSnapshot = recentPlayedTracksSinceLastDJTalk
                let recentIDs = recentSnapshot.map(\.id)
                let talkSlot = djTalkSlotIndex
                let corner = AIDJRadioCornerSupport.cornerForTransition(
                    talkSlot: talkSlot,
                    cast: voiceSnap.cast,
                    completedTracks: tracksCompletedTodayForStarNews,
                    lastStarNewsDay: lastStarNewsDay,
                    date: nowDate
                )
                if corner != .starNews {
                    djTalkSlotIndex += 1
                }
                stateLock.lock()
                let expectedKey = PreparedTransitionKey(
                    recentTrackIDs: recentIDs,
                    toTrackID: toTrack.id,
                    voiceFingerprint: voiceSnap.fingerprint,
                    generationToken: generationToken,
                    talkSlot: talkSlot,
                    corner: corner
                )
                let readyClips = (preparedTransitionKey == expectedKey) ? preparedTransitionClips : []
                if preparedTransitionKey == expectedKey {
                    preparedTransitionKey = nil
                    preparedTransitionClips = []
                }
                stateLock.unlock()

                tracksPlayedSinceLastDJTalk = 0
                recentPlayedTracksSinceLastDJTalk = []
                stateLock.lock()
                playbackToken &+= 1
                let tok = playbackToken
                stateLock.unlock()
                tearDownPlayer()
                MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)

                let starNewsClipStartedHandler: ((AIDJSpeechClip) -> Void)? = (corner == .starNews) ? { clip in
                    if clip.isStarNews {
                        UserDefaults.standard.set(todayKey, forKey: DefaultsKey.aiPlaylistDJLastStarNewsDay)
                    }
                } : nil

                if !readyClips.isEmpty {
                    playDJSpeechSequence(
                        clips: readyClips,
                        token: tok,
                        onClipStarted: starNewsClipStartedHandler
                    ) { [weak self] in
                        self?.playTrack(at: targetIdx)
                    }
                    return
                }

                // On-the-fly synthesis fallback (fetches weather off-main when dateWeather corner is due)
                let isKo = (L10n.shared.language == .ko)
                let hour = Calendar.current.component(.hour, from: nowDate)
                playbackState = .loading
                loadingHint = corner == .starNews
                    ? (isKo ? "별그대소식 밤하늘 코너 준비 중…" : "Preparing Star News corner…")
                    : (isKo ? "DJ 멘트 준비 중…" : "Preparing DJ commentary…")
                djSynthQueue.async { [weak self] in
                    guard let self else { return }
                    let weather: AIDJWeatherReading? = (corner == .dateWeather)
                        ? AIDJWeatherFetcher.shared.fetchSync(for: voiceSnap.cast.resolvedWeatherCity)
                        : nil
                    let clips = AIDJVoiceSupport.buildTransitionClips(
                        recentTracks: recentSnapshot,
                        nextTrack: toTrack,
                        trackNumber: targetIdx + 1,
                        cast: voiceSnap.cast,
                        korean: isKo,
                        hour: hour,
                        useStyleFallback: voiceSnap.engine == .supertonic3,
                        cornerKind: corner,
                        date: nowDate,
                        weather: weather
                    )
                    guard !clips.isEmpty else {
                        DispatchQueue.main.async {
                            self.stateLock.lock()
                            let stale = (self.playbackToken != tok)
                            self.stateLock.unlock()
                            guard !stale else { return }
                            self.loadingHint = ""
                            self.playTrack(at: targetIdx)
                        }
                        return
                    }
                    let prepared = self.synthesizeClipsSync(clips, snapshot: voiceSnap) {
                        self.stateLock.lock()
                        defer { self.stateLock.unlock() }
                        return self.playbackToken != tok
                    }
                    DispatchQueue.main.async {
                        self.stateLock.lock()
                        let stale = (self.playbackToken != tok)
                        self.stateLock.unlock()
                        guard !stale else { return }
                        self.loadingHint = ""
                        if prepared.isEmpty || !self.djModeEnabled {
                            self.playTrack(at: targetIdx)
                        } else {
                            self.playDJSpeechSequence(
                                clips: prepared,
                                token: tok,
                                onClipStarted: starNewsClipStartedHandler
                            ) { [weak self] in
                                self?.playTrack(at: targetIdx)
                            }
                        }
                    }
                }
                return
            }
        }

        playTrack(at: targetIdx)
    }

    func previousTrack() {
        guard !tracks.isEmpty else { return }
        if !isDJSpeaking && currentTimeSeconds > 3.0 {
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
        guard !isDJSpeaking else { return }
        let clampedRelative = max(0, seconds)
        let targetAbs: Double
        if let cur = currentTrack, cur.isChapterTrack, let start = cur.clipStartSeconds, let end = cur.clipEndSeconds {
            let maxRel = max(0, (end - start) - 0.5)
            targetAbs = start + min(clampedRelative, maxRel)
        } else {
            targetAbs = clampedRelative
        }
        let target = CMTime(seconds: targetAbs, preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTimeSeconds = clampedRelative
        publishToDynamicIsland()
        AIDJListenTogetherService.shared.updatePlayPauseOrSeek(
            isPlaying: playbackState == .playing,
            positionSeconds: clampedRelative
        )
    }

    func toggleShuffle() {
        shuffleEnabled.toggle()
        queuedShuffleNextIndex = nil
        if playbackState == .playing {
            scheduleNextDJTransitionPreSynthesis()
        }
    }

    func toggleRepeatAll() {
        repeatAllEnabled.toggle()
    }

    func removeTrack(at index: Int) {
        guard index >= 0 && index < tracks.count else { return }
        queuedShuffleNextIndex = nil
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

    // MARK: - DJ Speech Sequence Runner & Pre-Synthesis

    private func playDJSpeechSequence(
        clips: [PreparedSpeechClip],
        token: UInt64,
        onClipStarted: ((AIDJSpeechClip) -> Void)? = nil,
        onComplete: @escaping () -> Void
    ) {
        stopDJSpeechOnly(invokeCompletion: false)
        guard !clips.isEmpty else {
            onComplete()
            return
        }
        activeDJCompletion = onComplete
        playDJClipAt(index: 0, in: clips, token: token, onClipStarted: onClipStarted)
    }

    private func playDJClipAt(
        index: Int,
        in clips: [PreparedSpeechClip],
        token: UInt64,
        onClipStarted: ((AIDJSpeechClip) -> Void)? = nil
    ) {
        stateLock.lock()
        let stale = (playbackToken != token)
        stateLock.unlock()
        guard !stale else { return }

        guard index < clips.count else {
            let done = activeDJCompletion
            stopDJSpeechOnly(invokeCompletion: false)
            done?()
            return
        }

        let item = clips[index]
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: item.wavURL)
            let gain = AIDJVoiceService.measuredPlaybackGain(for: item.wavURL)
            activeDJGain = gain
            audioPlayer.volume = min(1.0, max(0.0, volume * gain))
            let delegate = AIDJAudioPlayerDelegate()
            delegate.onFinish = { [weak self] in
                guard let self else { return }
                self.playDJClipAt(index: index + 1, in: clips, token: token, onClipStarted: onClipStarted)
            }
            audioPlayer.delegate = delegate
            djAudioPlayer = audioPlayer
            activeDJWavURL = item.wavURL
            djAudioDelegate = delegate
            isDJSpeaking = true
            activeDJSpeakerName = item.clip.hostName
            activeDJSubtitle = item.clip.text
            playbackState = .playing
            publishToDynamicIsland()
            if audioPlayer.play() {
                AIDJListenTogetherService.shared.updateDJSpeech(
                    wavURL: item.wavURL,
                    speaker: item.clip.hostName,
                    subtitle: item.clip.text,
                    playlistTitle: playlistTitle,
                    isPlaying: true,
                    positionSeconds: 0,
                    durationSeconds: audioPlayer.duration,
                    upNext: upcomingTracksForBroadcast()
                )
                onClipStarted?(item.clip)
            } else {
                playDJClipAt(index: index + 1, in: clips, token: token, onClipStarted: onClipStarted)
            }
        } catch {
            playDJClipAt(index: index + 1, in: clips, token: token, onClipStarted: onClipStarted)
        }
    }

    private func stopDJSpeechOnly(invokeCompletion: Bool) {
        let wasSpeaking = isDJSpeaking || djAudioPlayer != nil || activeDJWavURL != nil
        djAudioDelegate?.onFinish = nil
        djAudioDelegate = nil
        djAudioPlayer?.stop()
        djAudioPlayer = nil
        activeDJWavURL = nil
        isDJSpeaking = false
        activeDJSpeakerName = ""
        activeDJSubtitle = ""
        if wasSpeaking && player == nil {
            AIDJListenTogetherService.shared.markIdle()
        }
        let completion = activeDJCompletion
        activeDJCompletion = nil
        if invokeCompletion {
            completion?()
        }
    }

    private func scheduleNextDJTransitionPreSynthesis() {
        guard djModeEnabled else { return }
        let voiceSnap = AIDJVoiceService.shared.synthesisSnapshot()
        guard voiceSnap.isReady,
              let curIdx = currentTrackIndex,
              curIdx >= 0, curIdx < tracks.count else {
            return
        }
        let nowDate = Date()
        let todayKey = AIDJRadioCornerSupport.dayKey(for: nowDate, timeZone: voiceSnap.cast.resolvedWeatherCity.timeZone)
        let currentDailyCount = (starNewsCountDayKey == todayKey) ? tracksCompletedTodayForStarNews : 0
        let projectedDailyCompleted = currentDailyCount + 1
        let lastStarNewsDay = UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJLastStarNewsDay)
        let starNewsDue = AIDJRadioCornerSupport.shouldTriggerDailyStarNews(
            completedTracks: projectedDailyCompleted,
            lastStarNewsDay: lastStarNewsDay,
            date: nowDate,
            cast: voiceSnap.cast
        )
        // Only pre-synthesize when the currently playing track will trigger daily Star News
        // or complete the user's X-track DJ commentary interval.
        let projectedCompleted = tracksPlayedSinceLastDJTalk + 1
        let regularTalkDue = voiceSnap.cast.speakBetweenTracks && AIDJVoiceSupport.shouldSpeakTransition(
            cast: voiceSnap.cast,
            tracksCompletedSinceLastTalk: projectedCompleted
        )
        guard starNewsDue || regularTalkDue else {
            return
        }

        guard let targetIdx = resolvedNextTrackIndex(consumeQueuedShuffle: false) else { return }

        let fromTrack = tracks[curIdx]
        let toTrack = tracks[targetIdx]
        var recentBlock = recentPlayedTracksSinceLastDJTalk
        if recentBlock.last?.id != fromTrack.id {
            recentBlock.append(fromTrack)
            let maxKeep = max(voiceSnap.cast.clampedCommentaryInterval, 3)
            if recentBlock.count > maxKeep {
                recentBlock.removeFirst(recentBlock.count - maxKeep)
            }
        }
        let recentIDs = recentBlock.map(\.id)

        let upcomingTalkSlot = djTalkSlotIndex
        let corner = AIDJRadioCornerSupport.cornerForTransition(
            talkSlot: upcomingTalkSlot,
            cast: voiceSnap.cast,
            completedTracks: projectedDailyCompleted,
            lastStarNewsDay: lastStarNewsDay,
            date: nowDate
        )
        stateLock.lock()
        let genTok = generationToken
        let transTok = djTransitionToken
        let key = PreparedTransitionKey(
            recentTrackIDs: recentIDs,
            toTrackID: toTrack.id,
            voiceFingerprint: voiceSnap.fingerprint,
            generationToken: genTok,
            talkSlot: upcomingTalkSlot,
            corner: corner
        )
        let alreadyReady = (preparedTransitionKey == key && !preparedTransitionClips.isEmpty)
        stateLock.unlock()
        guard !alreadyReady else { return }

        let isKo = (L10n.shared.language == .ko)
        let hour = Calendar.current.component(.hour, from: nowDate)

        djSynthQueue.async { [weak self] in
            guard let self else { return }
            let isCancelledCheck: () -> Bool = {
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return self.generationToken != genTok || self.djTransitionToken != transTok
            }
            if isCancelledCheck() { return }
            let weather: AIDJWeatherReading? = (corner == .dateWeather)
                ? AIDJWeatherFetcher.shared.fetchSync(for: voiceSnap.cast.resolvedWeatherCity)
                : nil
            if isCancelledCheck() { return }
            let clips = AIDJVoiceSupport.buildTransitionClips(
                recentTracks: recentBlock,
                nextTrack: toTrack,
                trackNumber: targetIdx + 1,
                cast: voiceSnap.cast,
                korean: isKo,
                hour: hour,
                useStyleFallback: voiceSnap.engine == .supertonic3,
                cornerKind: corner,
                date: nowDate,
                weather: weather
            )
            guard !clips.isEmpty else { return }
            let prepared = self.synthesizeClipsSync(clips, snapshot: voiceSnap, isCancelled: isCancelledCheck)
            guard !prepared.isEmpty else { return }
            self.stateLock.lock()
            if self.generationToken == genTok && self.djTransitionToken == transTok {
                self.preparedTransitionKey = key
                self.preparedTransitionClips = prepared
            }
            self.stateLock.unlock()
        }
    }

    private func synthesizeClipsSync(
        _ clips: [AIDJSpeechClip],
        snapshot: AIDJVoiceService.VoiceSynthesisSnapshot,
        isCancelled: () -> Bool = { false }
    ) -> [PreparedSpeechClip] {
        var prepared: [PreparedSpeechClip] = []
        for clip in clips {
            if isCancelled() { return [] }
            if let url = try? AIDJVoiceService.shared.synthesizeClipBlocking(clip, snapshot: snapshot) {
                prepared.append(PreparedSpeechClip(clip: clip, wavURL: url))
            }
        }
        return prepared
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
        tracksPlayedSinceLastDJTalk = 0
        recentPlayedTracksSinceLastDJTalk = []
        djTalkSlotIndex = 0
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

    // MARK: - Hearted Favorites & Classification Folders

    func isFavorited(_ track: AIPlaylistTrack) -> Bool {
        favoriteTracks.contains(where: { $0.id == track.id })
    }

    func toggleFavorite(_ track: AIPlaylistTrack) {
        let result = AIPlaylistSupport.toggleFavorite(track: track, in: favoriteTracks)
        favoriteTracks = result.tracks
        persistFavoriteTracks()
    }

    func playFavoriteTracks(startingAt index: Int = 0, shuffle: Bool = false) {
        guard !favoriteTracks.isEmpty else { return }
        let isKo = L10n.shared.language == .ko
        let list = shuffle ? favoriteTracks.shuffled() : favoriteTracks
        let safeIdx = shuffle ? 0 : min(max(0, index), list.count - 1)
        loadCustomTrackCollection(
            title: isKo ? "하트 표시한 곡" : "Liked Songs",
            keyword: isKo ? "하트 표시한 곡" : "Liked Songs",
            engineLabel: isKo ? "하트 컬렉션" : "Liked",
            tracks: list,
            startingAt: safeIdx
        )
    }

    @discardableResult
    func createFolder(name: String) -> AIPlaylistFolder? {
        let result = AIPlaylistSupport.createFolder(named: name, in: folders)
        folders = result.folders
        persistFolders()
        return result.created
    }

    func renameFolder(id: UUID, newName: String) {
        folders = AIPlaylistSupport.renameFolder(id: id, newName: newName, in: folders)
        persistFolders()
    }

    func deleteFolder(id: UUID) {
        folders = AIPlaylistSupport.deleteFolder(id: id, in: folders)
        persistFolders()
    }

    func addTrack(_ track: AIPlaylistTrack, toFolder folderID: UUID) {
        folders = AIPlaylistSupport.addTrack(track, toFolder: folderID, in: folders)
        persistFolders()
    }

    func removeTrack(trackID: String, fromFolder folderID: UUID) {
        folders = AIPlaylistSupport.removeTrack(trackID: trackID, fromFolder: folderID, in: folders)
        persistFolders()
    }

    func folderIDs(containing trackID: String) -> Set<UUID> {
        Set(folders.compactMap { folder in
            folder.tracks.contains(where: { $0.id == trackID }) ? folder.id : nil
        })
    }

    func playFolder(id: UUID, startingAt index: Int = 0, shuffle: Bool = false) {
        guard let folder = folders.first(where: { $0.id == id }), !folder.tracks.isEmpty else { return }
        let isKo = L10n.shared.language == .ko
        let list = shuffle ? folder.tracks.shuffled() : folder.tracks
        let safeIdx = shuffle ? 0 : min(max(0, index), list.count - 1)
        loadCustomTrackCollection(
            title: folder.name,
            keyword: folder.name,
            engineLabel: isKo ? "폴더" : "Folder",
            tracks: list,
            startingAt: safeIdx
        )
    }

    private func loadCustomTrackCollection(
        title: String,
        keyword: String,
        engineLabel: String,
        tracks nextTracks: [AIPlaylistTrack],
        startingAt index: Int
    ) {
        cancelGeneration()
        shuffleEnabled = false
        queuedShuffleNextIndex = nil
        playlistTitle = title
        lastKeyword = keyword
        lastEngineDetail = engineLabel
        tracks = nextTracks
        consecutiveFailures = 0
        tracksPlayedSinceLastDJTalk = 0
        recentPlayedTracksSinceLastDJTalk = []
        djTalkSlotIndex = 0
        if !tracks.isEmpty {
            playTrack(at: min(max(0, index), tracks.count - 1))
        } else {
            currentTrackIndex = nil
            stopPlaybackOnly()
        }
    }

    private func persistFavoriteTracks() {
        if let data = AIPlaylistSupport.encodeFavoriteTracks(favoriteTracks) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistFavoriteTracks)
        }
    }

    private func persistFolders() {
        if let data = AIPlaylistSupport.encodeFolders(folders) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistFolders)
        }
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

    // MARK: - Persistent Resolve Cache & Recent Play History

    private static let resolveCacheFilename = "resolve-cache-v3.json"

    private func loadPersistentStoresIfNeeded() {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        guard !loadedPersistentStores else { return }
        loadedPersistentStores = true
        let cacheFile = Self.stateDirectoryURL.appendingPathComponent(Self.resolveCacheFilename)
        let recentFile = Self.stateDirectoryURL.appendingPathComponent("recent-history.json")
        if let data = try? Data(contentsOf: cacheFile) {
            resolveCache = AIPlaylistSupport.prunedResolveCache(AIPlaylistSupport.decodeResolveCache(data))
        }
        if let data = try? Data(contentsOf: recentFile) {
            recentTracks = AIPlaylistSupport.decodeRecentTracks(data)
        }
    }

    private func persistResolveCache() {
        persistenceLock.lock()
        let pruned = AIPlaylistSupport.prunedResolveCache(resolveCache)
        resolveCache = pruned
        persistenceLock.unlock()
        guard let data = AIPlaylistSupport.encodeResolveCache(pruned) else { return }
        try? FileManager.default.createDirectory(at: Self.stateDirectoryURL, withIntermediateDirectories: true)
        try? data.write(to: Self.stateDirectoryURL.appendingPathComponent(Self.resolveCacheFilename), options: [.atomic])
    }

    private func recordRecentTrack(_ track: AIPlaylistTrack) {
        let key = AIPlaylistSupport.normalizedTrackKey(artist: track.artist, title: track.title)
        guard !key.isEmpty else { return }
        persistenceLock.lock()
        if !loadedPersistentStores {
            loadedPersistentStores = true
            let recentFile = Self.stateDirectoryURL.appendingPathComponent("recent-history.json")
            if let data = try? Data(contentsOf: recentFile) {
                recentTracks = AIPlaylistSupport.decodeRecentTracks(data)
            }
        }
        recentTracks.removeAll { AIPlaylistSupport.normalizedTrackKey(artist: $0.artist, title: $0.title) == key }
        recentTracks.insert(AIPlaylistRecentTrack(artist: track.artist, title: track.title, playedAt: Date()), at: 0)
        if recentTracks.count > AIPlaylistSupport.maxRecentTrackEntries {
            recentTracks.removeLast(recentTracks.count - AIPlaylistSupport.maxRecentTrackEntries)
        }
        let snapshot = recentTracks
        persistenceLock.unlock()
        if let data = AIPlaylistSupport.encodeRecentTracks(snapshot) {
            try? FileManager.default.createDirectory(at: Self.stateDirectoryURL, withIntermediateDirectories: true)
            try? data.write(to: Self.stateDirectoryURL.appendingPathComponent("recent-history.json"), options: [.atomic])
        }
    }

    private func recentAvoidList(limit: Int) -> [String] {
        persistenceLock.lock()
        let items = recentTracks.prefix(limit)
        persistenceLock.unlock()
        return items.map { $0.artist.isEmpty ? $0.title : "\($0.artist) - \($0.title)" }
    }

    // MARK: - Keyless YouTube InnerTube Resolve Pipeline

    private func resolveSeedToTrack(
        seed: AIPlaylistCuratedSeed,
        ytdlpPath: String,
        korean: Bool,
        excludingVideoIDs: Set<String>,
        excludingTrackKeys: Set<String>,
        isCancelled: () -> Bool = { false }
    ) -> AIPlaylistTrack? {
        if isCancelled() { return nil }
        let trackKey = AIPlaylistSupport.resolveCacheKey(artist: seed.artist, title: seed.title)
        if !trackKey.isEmpty && excludingTrackKeys.contains(trackKey) {
            return nil
        }

        let hasExplicitArtist = !seed.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasExplicitArtist else { return nil }

        // 1. Check fresh strict v2 resolve cache first (only when artist is known)
        if hasExplicitArtist && !trackKey.isEmpty {
            persistenceLock.lock()
            let cached = resolveCache[trackKey]
            persistenceLock.unlock()
            if let cached, AIPlaylistSupport.isResolveCacheEntryFresh(cached) {
                if cached.isMiss { return nil }
                if let vid = cached.videoID, !excludingVideoIDs.contains(vid) {
                    return AIPlaylistTrack(
                        id: vid,
                        title: seed.title.isEmpty ? cached.title : seed.title,
                        artist: seed.artist.isEmpty ? cached.uploader : seed.artist,
                        channel: cached.uploader,
                        durationSeconds: cached.durationSeconds,
                        thumbnailURL: cached.thumbnailURL,
                        reason: seed.reason,
                        artistSpoken: seed.artistSpoken,
                        titleSpoken: seed.titleSpoken,
                        year: seed.year,
                        fallbackVideoIDs: cached.fallbackVideoIDs.isEmpty ? nil : cached.fallbackVideoIDs
                    )
                }
            }
        }

        // 2. Multi-query cascade via InnerTube HTTP (with yt-dlp fallback), early stopping at score >= 4.0
        let queries = AIPlaylistSupport.resolveQueries(for: seed, korean: korean)
        var bestMatches: [(candidate: YouTubeSearchCandidate, score: Double)] = []
        var seenCandidateIDs = Set<String>()

        for q in queries {
            if isCancelled() { return nil }
            let candidates: [YouTubeSearchCandidate]
            if let innerTube = Self.searchYouTubeInnerTube(query: q, korean: korean) {
                candidates = innerTube
            } else if !ytdlpPath.isEmpty && !isCancelled() {
                candidates = Self.searchYouTube(ytdlpPath: ytdlpPath, query: q, limit: 6)
            } else {
                candidates = []
            }
            if isCancelled() { return nil }
            let picked = AIPlaylistSupport.pickYouTubeCandidates(
                for: seed,
                from: candidates,
                excludingVideoIDs: excludingVideoIDs.union(seenCandidateIDs),
                limit: 3
            )
            for item in picked {
                seenCandidateIDs.insert(item.candidate.videoID)
                bestMatches.append(item)
            }
            bestMatches.sort { $0.score > $1.score }
            if let top = bestMatches.first, top.score >= AIPlaylistSupport.strongMatchScoreThreshold {
                break
            }
        }

        if isCancelled() { return nil }

        // Strict artist+title matching only (modeled after dj_mood.py):
        // never fall back to an artist-less title match that can accept random covers or wrong tracks.
        let strictArtistAndTitleMatched = !bestMatches.isEmpty && hasExplicitArtist

        guard let top = bestMatches.first?.candidate else {
            if hasExplicitArtist && !trackKey.isEmpty {
                persistenceLock.lock()
                resolveCache[trackKey] = AIPlaylistResolveCacheEntry(
                    videoID: nil,
                    fallbackVideoIDs: [],
                    title: seed.title,
                    uploader: seed.artist,
                    durationSeconds: nil,
                    thumbnailURL: nil,
                    cachedAt: Date(),
                    isMiss: true
                )
                persistenceLock.unlock()
            }
            return nil
        }

        let fallbacks = bestMatches.dropFirst().prefix(2).map(\.candidate.videoID)
        // Persist strict artist+title hits in the 14-day resolve cache.
        if strictArtistAndTitleMatched && !trackKey.isEmpty {
            persistenceLock.lock()
            resolveCache[trackKey] = AIPlaylistResolveCacheEntry(
                videoID: top.videoID,
                fallbackVideoIDs: Array(fallbacks),
                title: top.title,
                uploader: top.uploader,
                durationSeconds: top.durationSeconds,
                thumbnailURL: top.thumbnailURL,
                cachedAt: Date(),
                isMiss: false
            )
            persistenceLock.unlock()
        }

        let cleanedMeta = AIPlaylistSupport.cleanTrackDisplayMetadata(videoTitle: top.title, uploader: top.uploader)
        let displayArtist = seed.artist.isEmpty ? cleanedMeta.artist : seed.artist
        let displayTitle = seed.title.isEmpty ? cleanedMeta.title : seed.title

        return AIPlaylistTrack(
            id: top.videoID,
            title: displayTitle,
            artist: displayArtist,
            channel: top.uploader,
            durationSeconds: top.durationSeconds,
            thumbnailURL: top.thumbnailURL,
            reason: seed.reason,
            artistSpoken: strictArtistAndTitleMatched ? seed.artistSpoken : nil,
            titleSpoken: strictArtistAndTitleMatched ? seed.titleSpoken : nil,
            year: seed.year,
            fallbackVideoIDs: fallbacks.isEmpty ? nil : Array(fallbacks)
        )
    }

    // MARK: - Keyless Mood Playlist Grounding (dj_mood.py SNS playlist parity)

    private static let moodReferenceCacheLock = NSLock()
    private static var moodReferenceCache: [String: (fetchedAt: Date, songs: [String])] = [:]

    /// Fetches community-curated YouTube playlist songs matching `keyword` (bounded <= 3.5s, 12h cache)
    /// so the LLM has real, mood-grounded songs to draw from instead of guessing.
    private static func fetchMoodReferenceTracks(
        keyword: String,
        korean: Bool,
        isCancelled: () -> Bool
    ) -> [String] {
        let trimmed = AIPlaylistSupport.sanitizeField(keyword, maxLength: 60)
        let cacheKey = "\(korean ? "ko" : "en")|\(AIPlaylistSupport.normalizeForMatch(trimmed))"
        guard !trimmed.isEmpty, cacheKey.count > 3 else { return [] }

        moodReferenceCacheLock.lock()
        if let hit = moodReferenceCache[cacheKey], Date().timeIntervalSince(hit.fetchedAt) < 12 * 3600 {
            moodReferenceCacheLock.unlock()
            return hit.songs
        }
        moodReferenceCacheLock.unlock()

        if isCancelled() { return [] }
        let deadline = Date().addingTimeInterval(3.5)
        let plQuery = korean ? "\(trimmed) 플레이리스트" : "\(trimmed) playlist"
        guard let reqBody = AIPlaylistSupport.innerTubePlaylistSearchRequestBody(query: plQuery, korean: korean),
              let searchData = performInnerTubePost(
                  endpoint: AIPlaylistSupport.innerTubeSearchEndpoint,
                  body: reqBody,
                  korean: korean,
                  timeout: 2.2
              ) else {
            return []
        }
        let playlistIDs = AIPlaylistSupport.parseInnerTubePlaylistIDs(searchData, maxPlaylists: 3)
        guard !playlistIDs.isEmpty, !isCancelled() else { return [] }

        var counts: [String: Int] = [:]
        var displayByKey: [String: String] = [:]
        for pid in playlistIDs {
            if isCancelled() || Date() >= deadline { break }
            let remaining = max(0.6, deadline.timeIntervalSinceNow)
            guard let nextBody = AIPlaylistSupport.innerTubeNextPlaylistRequestBody(playlistID: pid, korean: korean),
                  let nextData = performInnerTubePost(
                      endpoint: AIPlaylistSupport.innerTubeNextEndpoint,
                      body: nextBody,
                      korean: korean,
                      timeout: min(2.0, remaining)
                  ) else {
                continue
            }
            for item in AIPlaylistSupport.parseInnerTubePlaylistSongs(nextData, maxSongs: 35) {
                let key = AIPlaylistSupport.normalizedTrackKey(artist: item.artist, title: item.title)
                guard !key.isEmpty else { continue }
                counts[key, default: 0] += 1
                if displayByKey[key] == nil {
                    displayByKey[key] = item.artist.isEmpty ? item.title : "\(item.artist) - \(item.title)"
                }
            }
        }

        let ranked = counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(25)
            .compactMap { displayByKey[$0.key] }

        if !ranked.isEmpty {
            moodReferenceCacheLock.lock()
            moodReferenceCache[cacheKey] = (Date(), ranked)
            if moodReferenceCache.count > 80 {
                let oldest = moodReferenceCache.sorted { $0.value.fetchedAt < $1.value.fetchedAt }.prefix(20)
                for (k, _) in oldest { moodReferenceCache.removeValue(forKey: k) }
            }
            moodReferenceCacheLock.unlock()
        }
        return ranked
    }

    private static func performInnerTubePost(
        endpoint: URL,
        body: Data,
        korean: Bool,
        timeout: TimeInterval
    ) -> Data? {
        var req = URLRequest(url: endpoint, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue(korean ? "ko-KR,ko;q=0.9,en-US;q=0.8" : "en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 0.5
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let sem = DispatchSemaphore(value: 0)
        var resultData: Data?
        session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            guard err == nil,
                  let data,
                  let http = resp as? HTTPURLResponse,
                  http.statusCode == 200 else {
                return
            }
            resultData = data
        }.resume()

        if sem.wait(timeout: .now() + timeout + 0.8) == .timedOut {
            return nil
        }
        return resultData
    }

    private static func searchYouTubeInnerTube(query: String, korean: Bool) -> [YouTubeSearchCandidate]? {
        guard let body = AIPlaylistSupport.innerTubeSearchRequestBody(query: query, korean: korean) else {
            return []
        }
        var req = URLRequest(url: AIPlaylistSupport.innerTubeSearchEndpoint, timeoutInterval: 8.0)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue(korean ? "ko-KR,ko;q=0.9,en-US;q=0.8" : "en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 10.0
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let sem = DispatchSemaphore(value: 0)
        var parsed: [YouTubeSearchCandidate]?
        session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            guard err == nil,
                  let data,
                  let http = resp as? HTTPURLResponse,
                  http.statusCode == 200 else {
                return
            }
            parsed = AIPlaylistSupport.parseInnerTubeSearchResponse(data)
        }.resume()

        if sem.wait(timeout: .now() + 9.5) == .timedOut {
            return nil
        }
        return parsed
    }

    // MARK: - AVPlayer & yt-dlp Helpers

    /// Re-publishes whatever track or DJ clip is currently active into `AIDJListenTogetherService`
    /// (called immediately when the user turns on Live Listen Together mid-song).
    func syncCurrentPlaybackToListenTogether() {
        if isDJSpeaking, let wavURL = activeDJWavURL, let dj = djAudioPlayer {
            AIDJListenTogetherService.shared.updateDJSpeech(
                wavURL: wavURL,
                speaker: activeDJSpeakerName,
                subtitle: activeDJSubtitle,
                playlistTitle: playlistTitle,
                isPlaying: playbackState == .playing,
                positionSeconds: dj.currentTime,
                durationSeconds: dj.duration,
                upNext: upcomingTracksForBroadcast()
            )
            return
        }
        if let fileURL = activeMusicFileURL, let track = currentTrack,
           (playbackState == .playing || playbackState == .paused) {
            AIDJListenTogetherService.shared.updateMusicPlayback(
                audioFileURL: fileURL,
                track: track,
                playlistTitle: playlistTitle,
                isPlaying: playbackState == .playing,
                positionSeconds: currentTimeSeconds,
                fileOffsetSeconds: activeMusicFileOffsetSeconds,
                durationSeconds: durationSeconds,
                upNext: upcomingTracksForBroadcast(),
                bumpRevision: false
            )
        } else {
            AIDJListenTogetherService.shared.markIdle()
        }
    }

    private func upcomingTracksForBroadcast() -> [AIPlaylistTrack] {
        guard !tracks.isEmpty else { return [] }
        let start = (currentTrackIndex ?? -1) + 1
        guard start >= 0 && start < tracks.count else { return [] }
        return Array(tracks[start..<min(tracks.count, start + 3)])
    }

    private func startAVPlayer(with streamURL: URL, track: AIPlaylistTrack, token: UInt64) {
        let item = AVPlayerItem(url: streamURL)
        let av = AVPlayer(playerItem: item)
        av.volume = volume
        av.automaticallyWaitsToMinimizeStalling = true
        self.player = av
        self.activeMusicFileURL = streamURL
        self.activeMusicFileOffsetSeconds = track.isChapterTrack ? max(0, track.clipStartSeconds ?? 0) : 0
        stateLock.lock()
        self.lockedActiveMusicVideoID = track.effectiveVideoID
        stateLock.unlock()

        let isChapter = track.isChapterTrack
        let clipStart: Double = isChapter ? max(0, track.clipStartSeconds ?? 0) : 0
        var clipEnd: Double = isChapter ? (track.clipEndSeconds ?? 0) : 0
        let fallbackDuration = Double(track.durationSeconds ?? 0)
        if isChapter && clipEnd > clipStart {
            // Enforce sample-accurate AVFoundation end boundary so playback never bleeds into the next chapter.
            item.forwardPlaybackEndTime = CMTime(seconds: clipEnd, preferredTimescale: 600)
            self.durationSeconds = clipEnd - clipStart
            self.currentTimeSeconds = 0
        }

        var didFinishChapter = false
        var didStartChapterSeek = false
        let needsInitialSeek = (isChapter && clipStart > 0.1)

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
                    if isChapter {
                        if itemDur.isFinite && itemDur > clipStart + 1.0 {
                            clipEnd = min(clipEnd, itemDur)
                            observed.forwardPlaybackEndTime = CMTime(seconds: clipEnd, preferredTimescale: 600)
                        }
                        self.durationSeconds = max(1, clipEnd - clipStart)
                    } else if itemDur.isFinite && itemDur > 0 {
                        self.durationSeconds = itemDur
                    } else if fallbackDuration > 0 {
                        self.durationSeconds = fallbackDuration
                    }
                    if needsInitialSeek && !didStartChapterSeek {
                        didStartChapterSeek = true
                        av.seek(to: CMTime(seconds: clipStart, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                            DispatchQueue.main.async {
                                guard let self else { return }
                                self.stateLock.lock()
                                let seekStale = (self.playbackToken != token)
                                self.stateLock.unlock()
                                guard !seekStale else { return }
                                av.play()
                                self.playbackState = .playing
                                self.publishToDynamicIsland()
                                AIDJListenTogetherService.shared.updateMusicPlayback(
                                    audioFileURL: streamURL,
                                    track: track,
                                    playlistTitle: self.playlistTitle,
                                    isPlaying: true,
                                    positionSeconds: 0,
                                    fileOffsetSeconds: clipStart,
                                    durationSeconds: self.durationSeconds,
                                    upNext: self.upcomingTracksForBroadcast(),
                                    bumpRevision: true
                                )
                                self.scheduleNextTrackPrefetch()
                                self.scheduleNextDJTransitionPreSynthesis()
                            }
                        }
                    } else {
                        self.playbackState = .playing
                        self.publishToDynamicIsland()
                        AIDJListenTogetherService.shared.updateMusicPlayback(
                            audioFileURL: streamURL,
                            track: track,
                            playlistTitle: self.playlistTitle,
                            isPlaying: true,
                            positionSeconds: 0,
                            fileOffsetSeconds: 0,
                            durationSeconds: self.durationSeconds,
                            upNext: self.upcomingTracksForBroadcast(),
                            bumpRevision: true
                        )
                        self.scheduleNextTrackPrefetch()
                        self.scheduleNextDJTransitionPreSynthesis()
                    }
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
            guard !stale, !didFinishChapter else { return }
            didFinishChapter = true
            self.nextTrack(allowDJTransition: true)
        }

        timeObserver = av.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            self.stateLock.lock()
            let stale = (self.playbackToken != token)
            self.stateLock.unlock()
            guard !stale else { return }
            let sec = CMTimeGetSeconds(time)
            guard sec.isFinite && sec >= 0 else { return }
            if isChapter {
                let rel = max(0, sec - clipStart)
                self.currentTimeSeconds = min(rel, max(0, clipEnd - clipStart))
                // Primary end boundary is sample-accurate `AVPlayerItem.forwardPlaybackEndTime` (firing AVPlayerItemDidPlayToEndTime);
                // keep only a +0.5s safety net in case a stream skips the notification.
                if !didFinishChapter && clipEnd > clipStart + 1.0 && sec >= clipEnd + 0.5 {
                    didFinishChapter = true
                    av.pause()
                    self.nextTrack(allowDJTransition: true)
                }
            } else {
                self.currentTimeSeconds = sec
            }
        }

        if !needsInitialSeek {
            av.play()
        }
    }

    private func handleTrackLoadFailure() {
        consecutiveFailures += 1
        let maxAutoSkips = (lastErrorKind == .outdatedOrChallenge) ? 1 : 3
        if consecutiveFailures < maxAutoSkips {
            if let cur = currentTrackIndex, cur + 1 < tracks.count {
                nextTrack(allowDJTransition: false)
                return
            }
            if generationState.isBusy {
                tearDownPlayer()
                waitingForNextResolvedTrack = true
                playbackState = .loading
                return
            }
            if tracks.count > 1 {
                nextTrack(allowDJTransition: false)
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
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue)
    }

    private func publishToDynamicIsland() {
        let ownerID = MacSuiteAudioCoordinator.Owner.aiPlaylist.rawValue
        guard MacSuiteAudioCoordinator.shared.isActiveOwner(.aiPlaylist) else {
            return
        }
        let isKo = (L10n.shared.language == .ko)
        let now = Date()

        if isDJSpeaking {
            let hostName = activeDJSpeakerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let djTitle = hostName.isEmpty ? "AI DJ" : "DJ \(hostName)"
            let subtitleClean = activeDJSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitleSnippet = subtitleClean.isEmpty
                ? (currentTrack.map { AIDJVoiceSupport.cleanDisplayTitle(for: $0) } ?? (isKo ? "DJ 멘트 진행 중" : "DJ commentary"))
                : String(subtitleClean.prefix(64))
            let djDur = djAudioPlayer?.duration ?? 0
            let djElapsed = djAudioPlayer?.currentTime ?? 0
            let state = MacSuiteInternalPlayback(
                ownerID: ownerID,
                itemIdentifier: "dj:\(hostName):\(subtitleSnippet.prefix(24))",
                title: djTitle,
                artist: subtitleSnippet,
                album: playlistTitle.isEmpty ? (isKo ? "AI 라디오 DJ" : "AI Radio DJ") : playlistTitle,
                isPlaying: playbackState == .playing,
                elapsed: djElapsed,
                duration: djDur,
                sampledAt: now,
                canSeek: false,
                canSkipNext: true,
                canSkipPrevious: false,
                artworkURLString: currentTrack?.thumbnailURL,
                artworkData: nil,
                displayName: isKo ? "MacSuite AI DJ" : "MacSuite AI DJ"
            )
            let actions = MacSuiteInternalPlaybackActions(
                onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
                onNext: { [weak self] in self?.skipDJTalk() },
                onPrevious: nil,
                onSeek: nil,
                onOpenPlayer: {
                    (NSApp.delegate as? AppDelegate)?.openSettings(to: FeatureSettingsDestination(.aiPlaylistDJ))
                }
            )
            NotchMusicService.shared.updateInternalPlayback(state, actions: actions)
            return
        }

        guard let track = currentTrack,
              (playbackState == .playing || playbackState == .paused) else {
            if playbackState == .stopped {
                NotchMusicService.shared.clearInternalPlayback(ownerID: ownerID)
            }
            return
        }

        let cleanTitle = AIDJVoiceSupport.cleanDisplayTitle(for: track)
        let cleanArtist = AIDJVoiceSupport.cleanDisplayArtist(for: track)
        let state = MacSuiteInternalPlayback(
            ownerID: ownerID,
            itemIdentifier: "track:\(track.id)",
            title: cleanTitle.isEmpty ? track.title : cleanTitle,
            artist: cleanArtist.isEmpty ? nil : cleanArtist,
            album: playlistTitle.isEmpty ? (isKo ? "AI 플레이리스트" : "AI Playlist") : playlistTitle,
            isPlaying: playbackState == .playing,
            elapsed: currentTimeSeconds,
            duration: durationSeconds,
            sampledAt: now,
            canSeek: durationSeconds > 0,
            canSkipNext: tracks.count > 1 || repeatAllEnabled,
            canSkipPrevious: !tracks.isEmpty,
            artworkURLString: track.thumbnailURL,
            artworkData: nil,
            displayName: isKo ? "MacSuite AI DJ" : "MacSuite AI DJ"
        )
        let actions = MacSuiteInternalPlaybackActions(
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onNext: { [weak self] in self?.nextTrack(allowDJTransition: false) },
            onPrevious: { [weak self] in self?.previousTrack() },
            onSeek: { [weak self] pos in self?.seek(to: pos) },
            onOpenPlayer: {
                (NSApp.delegate as? AppDelegate)?.openSettings(to: FeatureSettingsDestination(.aiPlaylistDJ))
            }
        )
        NotchMusicService.shared.updateInternalPlayback(state, actions: actions)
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
        activeMusicFileURL = nil
        activeMusicFileOffsetSeconds = 0
        stateLock.lock()
        lockedActiveMusicVideoID = nil
        stateLock.unlock()
        if !isDJSpeaking {
            AIDJListenTogetherService.shared.markIdle()
        }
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
        let nextTrack = tracks[nextIndex]
        let nextVideoID = nextTrack.effectiveVideoID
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
                track: nextTrack,
                cancellation: cancel
            )
        }
    }

    private func prepareCachedAudioFile(
        ytdlpPath: String,
        ffmpegPath: String?,
        track: AIPlaylistTrack,
        cancellation: AIPlaylistProcessCancellation
    ) -> AudioPrepareResult {
        var lastFailure: AIPlaylistSupport.YTDLPAudioErrorKind = .unavailable
        let downloadTimeout: TimeInterval = track.isChapterTrack ? 120 : 45
        for candidateID in track.candidateVideoIDs {
            let res = prepareCachedAudioFile(
                ytdlpPath: ytdlpPath,
                ffmpegPath: ffmpegPath,
                videoID: candidateID,
                timeout: downloadTimeout,
                cancellation: cancellation
            )
            switch res {
            case .success:
                return res
            case .cancelled:
                return .cancelled
            case .failure(let kind):
                lastFailure = kind
                // Only fall through to alternate video IDs when video is unavailable/removed.
                if kind == .outdatedOrChallenge || kind == .networkOrBlocked {
                    return .failure(kind)
                }
            }
        }
        return .failure(lastFailure)
    }

    private func prepareCachedAudioFile(
        ytdlpPath: String,
        ffmpegPath: String?,
        videoID: String,
        timeout: TimeInterval = 45,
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
            timeout: timeout,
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
        if let playing = lockedActiveMusicVideoID { protected.insert(playing) }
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
