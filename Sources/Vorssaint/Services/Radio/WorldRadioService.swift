// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
import Combine
import Foundation

enum WorldRadioPlaybackState: Equatable {
    case idle
    case loading
    case playing
    case paused
    case failed(String)

    var isActive: Bool {
        self == .loading || self == .playing
    }
}

/// Native macOS Worldwide Radio engine using AVPlayer (supports HTTPS MP3/AAC/HLS streams
/// in the background even when Settings is closed), Radio Browser directory cache, favorites,
/// timed stream metadata, auto-reconnect, and sleep timer.
final class WorldRadioService: NSObject, ObservableObject {
    static let shared = WorldRadioService()

    @Published private(set) var stations: [WorldRadioStation] = []
    @Published private(set) var places: [WorldRadioPlace] = []
    @Published private(set) var countries: [WorldRadioCountrySummary] = []
    @Published private(set) var geoMap: WorldRadioGeoMap?
    @Published private(set) var isLoadingDirectory = false
    @Published private(set) var directoryError: String?

    @Published private(set) var currentStation: WorldRadioStation?
    @Published private(set) var selectedPlace: WorldRadioPlace?
    @Published private(set) var playbackState: WorldRadioPlaybackState = .idle
    @Published private(set) var nowPlayingTrack: String?
    @Published private(set) var failedStationURLs: Set<String> = []
    @Published private(set) var favorites: [WorldRadioFavorite] = []
    @Published var volume: Float = 0.75 {
        didSet {
            let clamped = min(1, max(0, volume))
            if clamped != volume { volume = clamped }
            player?.volume = isMuted ? 0 : clamped
            UserDefaults.standard.set(Double(clamped), forKey: DefaultsKey.worldRadioVolume)
        }
    }
    @Published var isMuted = false {
        didSet { player?.volume = isMuted ? 0 : volume }
    }
    @Published private(set) var sleepTimerEndsAt: Date?

    private var player: AVPlayer?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var metadataOutput: AVPlayerItemMetadataOutput?
    private var connectTimeoutWork: DispatchWorkItem?
    private var sleepTimer: Timer?
    private var hasRetriedCurrent = false
    private var lastFetchAttempt = Date.distantPast
    private var lastDirectorySuccessAt: Date?
    private var usingFallbackDirectory = false
    private var playbackGeneration: UInt64 = 0

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.world-radio", qos: .userInitiated)
    private let cacheURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("MacSuite", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("world-radio-stations.json")
    }()

    private override init() {
        super.init()
        let savedVol = UserDefaults.standard.object(forKey: DefaultsKey.worldRadioVolume) as? Double
        if let savedVol, savedVol.isFinite {
            volume = Float(min(1, max(0, savedVol)))
        }
        loadFavorites()
        loadGeoMapAsync()
        MacSuiteAudioCoordinator.shared.register(owner: .worldRadio) { [weak self] in
            self?.suspendForAudioHandoff()
        }
    }

    func ensureDirectoryLoaded(forceRefresh: Bool = false) {
        guard !isLoadingDirectory else { return }
        let now = Date()

        // First populate from local disk cache if memory is empty.
        if !forceRefresh, stations.isEmpty, let cached = readCachedStations() {
            applyStations(cached.stations)
            lastDirectorySuccessAt = cached.savedAt
            usingFallbackDirectory = false
            if now.timeIntervalSince(cached.savedAt) < WorldRadioSupport.refreshIntervalSeconds {
                return
            }
        }

        // Skip network fetch only when we already have a fresh (<24h) real directory.
        if !forceRefresh,
           !usingFallbackDirectory,
           !stations.isEmpty,
           let lastSuccess = lastDirectorySuccessAt,
           now.timeIntervalSince(lastSuccess) < WorldRadioSupport.refreshIntervalSeconds {
            return
        }

        // Back off automatic retries when offline/stale so UI re-opens don't hammer mirrors.
        if !forceRefresh,
           !stations.isEmpty,
           now.timeIntervalSince(lastFetchAttempt) < WorldRadioSupport.retryIntervalSeconds {
            return
        }

        isLoadingDirectory = true
        directoryError = nil
        lastFetchAttempt = now

        workQueue.async { [weak self] in
            guard let self else { return }
            let fetched = self.fetchFromRadioBrowserMirrors()
            DispatchQueue.main.async {
                self.isLoadingDirectory = false
                if let fetched, fetched.count >= 50 {
                    self.writeCachedStations(fetched)
                    self.applyStations(fetched)
                    self.lastDirectorySuccessAt = Date()
                    self.usingFallbackDirectory = false
                    self.directoryError = nil
                } else if self.stations.isEmpty {
                    self.applyStations(WorldRadioSupport.fallbackStations)
                    self.usingFallbackDirectory = true
                    self.directoryError = L10n.shared.language == .ko
                        ? "Radio Browser 서버에 연결할 수 없어 기본 추천 방송국만 표시합니다."
                        : "Could not reach Radio Browser mirrors; showing built-in fallback stations."
                }
            }
        }
    }

    // MARK: - Playback Controls

    func selectPlace(_ place: WorldRadioPlace, autoplay: Bool) {
        selectedPlace = place
        if autoplay, let first = place.stations.first(where: { !failedStationURLs.contains($0.url) }) ?? place.stations.first {
            play(station: first, in: place)
        }
    }

    func play(station: WorldRadioStation, in place: WorldRadioPlace? = nil) {
        guard WorldRadioSupport.isValidStreamURL(station.url),
              let streamURL = URL(string: station.url) else {
            playbackState = .failed(L10n.shared.language == .ko ? "유효하지 않은 스트림 주소입니다." : "Invalid stream URL.")
            return
        }

        if let place {
            selectedPlace = place
        } else if let owner = places.first(where: { $0.stations.contains(where: { $0.url == station.url }) }) {
            selectedPlace = owner
        }

        MacSuiteAudioCoordinator.shared.claimPlayback(for: .worldRadio)
        currentStation = station
        nowPlayingTrack = nil
        hasRetriedCurrent = false
        playbackState = .loading
        UserDefaults.standard.set(station.url, forKey: DefaultsKey.worldRadioLastStationURL)
        startStream(url: streamURL, station: station)
    }

    func togglePlayPause() {
        if playbackState == .playing || playbackState == .loading {
            pause()
        } else if let station = currentStation {
            play(station: station, in: selectedPlace)
        } else if let place = selectedPlace, let first = place.stations.first {
            play(station: first, in: place)
        } else if let random = WorldRadioSupport.randomPlace(in: places) {
            selectPlace(random, autoplay: true)
        }
    }

    func pause() {
        playbackGeneration &+= 1
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        if playbackState == .loading {
            tearDownPlayer()
        } else {
            player?.pause()
        }
        if currentStation != nil {
            playbackState = .paused
        } else {
            playbackState = .idle
        }
        publishToDynamicIsland()
    }

    /// Invoked by `MacSuiteAudioCoordinator` when another MacSuite player claims audio.
    /// Invalidates all observers/retries so a background stream failure can never resume and overlap.
    private func suspendForAudioHandoff() {
        playbackGeneration &+= 1
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        tearDownPlayer()
        playbackState = currentStation != nil ? .paused : .idle
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.worldRadio.rawValue)
    }

    func stop() {
        playbackGeneration &+= 1
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEndsAt = nil
        tearDownPlayer()
        playbackState = .idle
        nowPlayingTrack = nil
        MacSuiteAudioCoordinator.shared.releasePlayback(for: .worldRadio)
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.worldRadio.rawValue)
    }

    func nextStationInPlace(step: Int = 1) {
        let list = selectedPlace?.stations ?? []
        guard !list.isEmpty else { return }
        let curIdx = currentStation.flatMap { cur in list.firstIndex(where: { $0.url == cur.url }) } ?? -1
        for offset in 1...list.count {
            let idx = (curIdx + step * offset + list.count * 4) % list.count
            let candidate = list[idx]
            if !failedStationURLs.contains(candidate.url) || offset == list.count {
                play(station: candidate, in: selectedPlace)
                return
            }
        }
    }

    func jumpToRandomCity(autoplay: Bool = true) {
        guard let pick = WorldRadioSupport.randomPlace(in: places) else { return }
        selectPlace(pick, autoplay: autoplay)
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        guard let minutes, minutes > 0 else {
            sleepTimerEndsAt = nil
            return
        }
        let end = Date().addingTimeInterval(TimeInterval(minutes) * 60)
        sleepTimerEndsAt = end
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            self?.pause()
            self?.sleepTimerEndsAt = nil
            self?.sleepTimer = nil
        }
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
    }

    // MARK: - Favorites

    func isFavorite(_ station: WorldRadioStation) -> Bool {
        favorites.contains(where: { $0.url == station.url })
    }

    func toggleFavorite(_ station: WorldRadioStation, placeName: String? = nil) {
        if let idx = favorites.firstIndex(where: { $0.url == station.url }) {
            favorites.remove(at: idx)
        } else {
            let fav = WorldRadioFavorite(
                url: station.url,
                name: station.name,
                countryCode: station.countryCode,
                placeName: placeName ?? selectedPlace?.name ?? station.state,
                lat: station.lat,
                lon: station.lon
            )
            favorites.insert(fav, at: 0)
            if favorites.count > 200 { favorites = Array(favorites.prefix(200)) }
        }
        saveFavorites()
    }

    func removeFavorite(url: String) {
        favorites.removeAll(where: { $0.url == url })
        saveFavorites()
    }

    func station(forURL url: String) -> WorldRadioStation? {
        stations.first(where: { $0.url == url })
    }

    // MARK: - AVPlayer Internals

    private func startStream(url: URL, station: WorldRadioStation) {
        tearDownPlayer()
        playbackGeneration &+= 1
        let gen = playbackGeneration
        let item = AVPlayerItem(url: url)
        let meta = AVPlayerItemMetadataOutput(identifiers: nil)
        meta.setDelegate(self, queue: .main)
        item.add(meta)
        metadataOutput = meta

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.volume = isMuted ? 0 : volume
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        player = avPlayer

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self, self.playbackGeneration == gen, self.player?.currentItem === observedItem else { return }
                if observedItem.status == .failed {
                    self.handleStreamFailure(for: station, message: observedItem.error?.localizedDescription)
                }
            }
        }

        timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] avp, _ in
            DispatchQueue.main.async {
                guard let self, self.playbackGeneration == gen, self.player === avp else { return }
                switch avp.timeControlStatus {
                case .playing:
                    self.connectTimeoutWork?.cancel()
                    self.connectTimeoutWork = nil
                    self.hasRetriedCurrent = false
                    self.failedStationURLs.remove(station.url)
                    self.playbackState = .playing
                    self.publishToDynamicIsland()
                case .waitingToPlayAtSpecifiedRate:
                    if self.playbackState != .paused {
                        self.playbackState = .loading
                    }
                case .paused:
                    break
                @unknown default:
                    break
                }
            }
        }

        let timeout = DispatchWorkItem { [weak self] in
            guard let self,
                  self.playbackGeneration == gen,
                  self.playbackState == .loading else { return }
            self.handleStreamFailure(
                for: station,
                message: L10n.shared.language == .ko
                    ? "15초 동안 방송 응답이 없습니다."
                    : "No audio response within 15 seconds."
            )
        }
        connectTimeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0, execute: timeout)
        avPlayer.play()
    }

    private func handleStreamFailure(for station: WorldRadioStation, message: String?) {
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        guard playbackState != .paused,
              playbackState != .idle,
              MacSuiteAudioCoordinator.shared.isActiveOwner(.worldRadio) else {
            tearDownPlayer()
            return
        }
        if !hasRetriedCurrent, let url = URL(string: station.url) {
            hasRetriedCurrent = true
            startStream(url: url, station: station)
            return
        }
        tearDownPlayer()
        failedStationURLs.insert(station.url)
        playbackState = .failed(message ?? (L10n.shared.language == .ko ? "방송국에 연결할 수 없습니다." : "Could not connect to station."))
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.worldRadio.rawValue)
    }

    private func publishToDynamicIsland() {
        let ownerID = MacSuiteAudioCoordinator.Owner.worldRadio.rawValue
        guard MacSuiteAudioCoordinator.shared.isActiveOwner(.worldRadio),
              let station = currentStation,
              (playbackState == .playing || playbackState == .paused) else {
            NotchMusicService.shared.clearInternalPlayback(ownerID: ownerID)
            return
        }
        let isKo = (L10n.shared.language == .ko)
        let trackTitle = nowPlayingTrack?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = trackTitle.isEmpty ? station.name : trackTitle
        let placeLabel = selectedPlace?.name ?? station.state
        let artist: String? = trackTitle.isEmpty
            ? (placeLabel.isEmpty ? station.countryCode : placeLabel)
            : station.name
        let hasSiblings = (selectedPlace?.stations.count ?? 0) > 1
        let state = MacSuiteInternalPlayback(
            ownerID: ownerID,
            itemIdentifier: "radio:\(station.url)|\(title)",
            title: title,
            artist: artist,
            album: isKo ? "세계 라디오" : "World Radio",
            isPlaying: playbackState == .playing,
            elapsed: 0,
            duration: 0,
            sampledAt: Date(),
            canSeek: false,
            canSkipNext: hasSiblings,
            canSkipPrevious: hasSiblings,
            artworkURLString: nil,
            artworkData: nil,
            displayName: isKo ? "MacSuite 라디오" : "MacSuite Radio"
        )
        let actions = MacSuiteInternalPlaybackActions(
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onNext: hasSiblings ? { [weak self] in self?.nextStationInPlace(step: 1) } : nil,
            onPrevious: hasSiblings ? { [weak self] in self?.nextStationInPlace(step: -1) } : nil,
            onSeek: nil,
            onOpenPlayer: {
                (NSApp.delegate as? AppDelegate)?.openSettings(to: FeatureSettingsDestination(.worldRadio))
            }
        )
        NotchMusicService.shared.updateInternalPlayback(state, actions: actions)
    }

    private func tearDownPlayer() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let meta = metadataOutput {
            player?.currentItem?.remove(meta)
            metadataOutput = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    // MARK: - Directory & Geo Loading

    private func loadGeoMapAsync() {
        workQueue.async { [weak self] in
            guard let url = Bundle.main.url(forResource: "radio-geo-v1", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let map = WorldRadioSupport.decodeGeoMap(from: data) else {
                return
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.geoMap = map
                if !self.stations.isEmpty {
                    self.applyStations(self.stations)
                }
            }
        }
    }

    private func applyStations(_ list: [WorldRadioStation]) {
        let isKo = L10n.shared.language == .ko
        stations = list
        let builtPlaces = WorldRadioSupport.buildPlaces(from: list, korean: isKo, geoMap: geoMap)
        places = builtPlaces
        countries = WorldRadioSupport.buildCountries(from: builtPlaces, korean: isKo)
        if selectedPlace == nil {
            if let lastURL = UserDefaults.standard.string(forKey: DefaultsKey.worldRadioLastStationURL),
               let lastStation = list.first(where: { $0.url == lastURL }),
               let owner = builtPlaces.first(where: { $0.stations.contains(where: { $0.url == lastURL }) }) {
                selectedPlace = owner
                currentStation = lastStation
            } else if let seoul = WorldRadioSupport.nearestPlace(toLat: 37.5665, lon: 126.9780, in: builtPlaces, maxAngleDeg: 10) {
                selectedPlace = seoul
            } else {
                selectedPlace = builtPlaces.last
            }
        }
    }

    private func fetchFromRadioBrowserMirrors() -> [WorldRadioStation]? {
        let query = "/json/stations/search?has_geo_info=true&hidebroken=true&is_https=true&limit=25000&order=clickcount&reverse=true"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        for mirror in WorldRadioSupport.mirrors {
            guard let url = URL(string: "https://\(mirror).api.radio-browser.info\(query)") else { continue }
            var req = URLRequest(url: url)
            req.setValue(WorldRadioSupport.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            let sem = DispatchSemaphore(value: 0)
            var responseData: Data?
            let task = session.dataTask(with: req) { data, resp, _ in
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    responseData = data
                }
                sem.signal()
            }
            task.resume()
            _ = sem.wait(timeout: .now() + 36)

            if let data = responseData {
                let parsed = WorldRadioSupport.parseRadioBrowserJSON(data)
                if parsed.count >= 50 {
                    return parsed
                }
            }
        }
        return nil
    }

    private struct StationCacheEnvelope: Codable {
        let savedAt: Date
        let stations: [WorldRadioStation]
    }

    private func readCachedStations() -> StationCacheEnvelope? {
        guard let data = try? Data(contentsOf: cacheURL),
              let env = try? JSONDecoder().decode(StationCacheEnvelope.self, from: data),
              !env.stations.isEmpty else {
            return nil
        }
        return env
    }

    private func writeCachedStations(_ list: [WorldRadioStation]) {
        let env = StationCacheEnvelope(savedAt: Date(), stations: list)
        guard let data = try? JSONEncoder().encode(env) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    private func loadFavorites() {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.worldRadioFavorites),
              let decoded = try? JSONDecoder().decode([WorldRadioFavorite].self, from: data) else {
            favorites = []
            return
        }
        favorites = decoded
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.worldRadioFavorites)
        }
    }
}

extension WorldRadioService: AVPlayerItemMetadataOutputPushDelegate {
    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        let items = groups.flatMap(\.items)
        guard !items.isEmpty else { return }
        let expectedGen = playbackGeneration
        Task { @MainActor [weak self, weak output] in
            for item in items {
                if let raw = try? await item.load(.stringValue) {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        guard let self,
                              let output,
                              self.metadataOutput === output,
                              self.playbackGeneration == expectedGen,
                              MacSuiteAudioCoordinator.shared.isActiveOwner(.worldRadio),
                              (self.playbackState == .playing || self.playbackState == .loading) else {
                            return
                        }
                        self.nowPlayingTrack = trimmed
                        self.publishToDynamicIsland()
                        return
                    }
                }
            }
        }
    }
}
