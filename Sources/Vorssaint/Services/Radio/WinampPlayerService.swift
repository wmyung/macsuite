// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI

/// Classic desktop local MP3/FLAC/M4A/WAV audio engine ("Classic Audio Deck") built on `AVAudioEngine`,
/// `AVAudioPlayerNode`, 10-band `AVAudioUnitEQ`, pre-allocated `vDSP` 20-bar spectrum analyzer,
/// audio route recovery, Now Playing integration, and a detachable floating classic window.
final class WinampPlayerService: ObservableObject {
    static let shared = WinampPlayerService()

    @Published private(set) var playlist: [WinampTrackItem] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isPaused: Bool = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var spectrumBars: [Float] = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
    @Published private(set) var spectrumPeaks: [Float] = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
    @Published private(set) var isFloatingWindowOpen: Bool = false
    @Published private(set) var lastError: String?

    @Published var showRemainingTime: Bool = false
    @Published var isWindowshade: Bool = false {
        didSet {
            updateFloatingWindowSize(animated: true)
            reconcileSpectrumTap()
        }
    }
    @Published var showEQDrawer: Bool = true {
        didSet { updateFloatingWindowSize(animated: true) }
    }
    @Published var showPlaylistDrawer: Bool = true {
        didSet { updateFloatingWindowSize(animated: true) }
    }
    @Published var alwaysOnTop: Bool = true {
        didSet {
            UserDefaults.standard.set(alwaysOnTop, forKey: DefaultsKey.winampAlwaysOnTop)
            floatingWindow?.level = alwaysOnTop ? .floating : .normal
        }
    }

    @Published var volume: Float = 0.85 {
        didSet {
            let v = WinampPlayerSupport.clampVolume(volume)
            if volume != v { volume = v; return }
            engine.mainMixerNode.outputVolume = v
            UserDefaults.standard.set(Double(v), forKey: DefaultsKey.winampVolume)
        }
    }
    @Published var balance: Float = 0.0 {
        didSet {
            let b = WinampPlayerSupport.clampBalance(balance)
            if balance != b { balance = b; return }
            playerNode.pan = b
            UserDefaults.standard.set(Double(b), forKey: DefaultsKey.winampBalance)
        }
    }
    @Published var shuffle: Bool = false {
        didSet { UserDefaults.standard.set(shuffle, forKey: DefaultsKey.winampShuffle) }
    }
    @Published var repeatMode: WinampRepeatMode = .all {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: DefaultsKey.winampRepeatMode) }
    }
    @Published var eqEnabled: Bool = true {
        didSet {
            applyEQParameters()
            UserDefaults.standard.set(eqEnabled, forKey: DefaultsKey.winampEQEnabled)
        }
    }
    @Published var eqPreset: WinampEQPreset = .flat {
        didSet { UserDefaults.standard.set(eqPreset.rawValue, forKey: DefaultsKey.winampEQPreset) }
    }
    @Published var eqPreampDB: Float = 0.0 {
        didSet {
            let clamped = WinampPlayerSupport.clampGainDB(eqPreampDB)
            if eqPreampDB != clamped { eqPreampDB = clamped; return }
            applyEQParameters()
            UserDefaults.standard.set(Double(clamped), forKey: DefaultsKey.winampEQPreamp)
        }
    }
    @Published var eqBandGains: [Float] = WinampEQPreset.flat.bandGains {
        didSet {
            applyEQParameters()
            persistEQBands()
        }
    }

    var currentTrack: WinampTrackItem? {
        guard let idx = currentIndex, idx >= 0, idx < playlist.count else { return nil }
        return playlist[idx]
    }

    // MARK: - Audio Engine & Lifecycle State

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: WinampEQPreset.bandFrequencies.count)
    private var currentAudioFile: AVAudioFile?
    private var currentSampleRate: Double = 44_100
    private var currentFileLengthFrames: AVAudioFramePosition = 0
    private var segmentStartFrame: AVAudioFramePosition = 0
    private var playbackGeneration: UInt64 = 0
    private var isGraphConfigured: Bool = false
    private var isTapInstalled: Bool = false

    // Realtime spectrum state (pre-allocated once; zero heap alloc on audio thread)
    private let spectrumProcessor = WinampSpectrumProcessor()
    private let spectrumLock = NSLock()
    private var stagedBars = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
    private var stagedPeaks = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
    private var scratchBars = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
    private var scratchPeaks = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
    private var spectrumDirty: Bool = false

    private var uiTimer: Timer?
    private var configChangeObserver: NSObjectProtocol?
    private var remoteCommandsInstalled: Bool = false
    private var isSettingsVisible: Bool = false
    private var isFloatingOccluded: Bool = false
    private let metadataQueue = DispatchQueue(label: "com.wmyung.macsuite.winamp.meta", qos: .userInitiated)

    // Detachable classic floating window
    private var floatingWindow: WinampFloatingWindow?
    private var windowCloseObserver: NSObjectProtocol?
    private var windowOcclusionObserver: NSObjectProtocol?
    private var windowMoveObserver: NSObjectProtocol?

    private init() {
        loadPreferences()
        configureAudioGraph()
        MacSuiteAudioCoordinator.shared.register(owner: .winampPlayer) { [weak self] in
            self?.pause()
        }
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.handleAudioConfigurationChange()
        }
    }

    deinit {
        if let obs = configChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    // MARK: - Audio Graph Setup & Device-Switch Recovery

    private func configureAudioGraph() {
        guard !isGraphConfigured else { return }
        isGraphConfigured = true

        engine.attach(playerNode)
        engine.attach(eqNode)

        for (idx, freq) in WinampEQPreset.bandFrequencies.enumerated() where idx < eqNode.bands.count {
            let band = eqNode.bands[idx]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = idx < eqBandGains.count ? eqBandGains[idx] : 0
            band.bypass = false
        }
        eqNode.globalGain = eqPreampDB
        eqNode.bypass = !eqEnabled

        engine.connect(playerNode, to: eqNode, format: nil)
        engine.connect(eqNode, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = volume
        playerNode.pan = balance
    }

    private func reconnectAudioGraph(for format: AVAudioFormat?) {
        WinampPlayerSupport.reconnectAudioGraph(
            engine: engine,
            playerNode: playerNode,
            eqNode: eqNode,
            format: format,
            volume: volume,
            balance: balance,
            eqEnabled: eqEnabled,
            eqPreampDB: eqPreampDB,
            eqBandGains: eqBandGains
        )
    }

    private func handleAudioConfigurationChange() {
        let wasPlaying = isPlaying
        let savedTime = computeLiveTime()
        removeSpectrumTapIfNeeded()
        if engine.isRunning {
            engine.stop()
        }
        reconnectAudioGraph(for: currentAudioFile?.processingFormat)

        guard let file = currentAudioFile else { return }
        if wasPlaying {
            do {
                try engine.start()
                scheduleFile(file, startingAtSeconds: savedTime, autoPlay: true)
                reconcileSpectrumTap()
            } catch {
                lastError = error.localizedDescription
                // Keep the track scheduled at savedTime so resuming after device settle plays cleanly.
                scheduleFile(file, startingAtSeconds: savedTime, autoPlay: false)
                currentTime = savedTime
                isPlaying = false
                isPaused = true
                updateNowPlayingInfo()
            }
        } else if isPaused {
            // Re-schedule silently at the paused position so resuming after a route change plays immediately.
            scheduleFile(file, startingAtSeconds: savedTime, autoPlay: false)
            currentTime = savedTime
        }
    }

    private func applyEQParameters(sampleRate: Double? = nil) {
        WinampPlayerSupport.applyEQParameters(
            eqNode: eqNode,
            eqEnabled: eqEnabled,
            eqPreampDB: eqPreampDB,
            eqBandGains: eqBandGains,
            sampleRate: sampleRate ?? currentSampleRate
        )
    }

    // MARK: - Visibility & Spectrum Tap Management

    func setSettingsVisible(_ visible: Bool) {
        isSettingsVisible = visible
        reconcileSpectrumTap()
    }

    private var shouldRunVisualizer: Bool {
        guard isPlaying else { return false }
        if isSettingsVisible { return true }
        return isFloatingWindowOpen && !isFloatingOccluded && !isWindowshade
    }

    private func reconcileSpectrumTap() {
        if shouldRunVisualizer {
            installSpectrumTapIfNeeded()
            startUITimerIfNeeded()
        } else {
            removeSpectrumTapIfNeeded()
            if !isPlaying {
                stopUITimer()
                resetVisualizerBars()
            }
        }
    }

    private func installSpectrumTapIfNeeded() {
        guard !isTapInstalled, engine.isRunning else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }

        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 512, format: format) { [weak self] buffer, _ in
            guard let self, let chData = buffer.floatChannelData else { return }
            let frameCount = Int(buffer.frameLength)
            guard frameCount > 0 else { return }
            self.spectrumProcessor.process(
                samples: chData[0],
                count: frameCount,
                outBars: &self.scratchBars,
                outPeaks: &self.scratchPeaks
            )
            // Non-blocking trylock on audio realtime thread (never stalls audio).
            if self.spectrumLock.try() {
                for i in 0..<WinampSpectrumProcessor.bandCount {
                    self.stagedBars[i] = self.scratchBars[i]
                    self.stagedPeaks[i] = self.scratchPeaks[i]
                }
                self.spectrumDirty = true
                self.spectrumLock.unlock()
            }
        }
        isTapInstalled = true
    }

    private func removeSpectrumTapIfNeeded() {
        guard isTapInstalled else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        isTapInstalled = false
    }

    private func resetVisualizerBars() {
        spectrumProcessor.reset()
        spectrumLock.withLock {
            for i in 0..<WinampSpectrumProcessor.bandCount {
                stagedBars[i] = 0
                stagedPeaks[i] = 0
            }
            spectrumDirty = false
        }
        if spectrumBars.contains(where: { $0 > 0.001 }) || spectrumPeaks.contains(where: { $0 > 0.001 }) {
            spectrumBars = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
            spectrumPeaks = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
        }
    }

    // MARK: - Playback Controls

    func play(index: Int? = nil) {
        if let index {
            guard index >= 0, index < playlist.count else { return }
            startTrack(at: index)
            return
        }
        if isPaused, let file = currentAudioFile {
            MacSuiteAudioCoordinator.shared.claimPlayback(for: .winampPlayer)
            if !engine.isRunning {
                do {
                    reconnectAudioGraph(for: file.processingFormat)
                    try engine.start()
                    scheduleFile(file, startingAtSeconds: currentTime, autoPlay: false)
                } catch {
                    lastError = error.localizedDescription
                    isPlaying = false
                    isPaused = true
                    return
                }
            }
            lastError = nil
            playerNode.play()
            isPlaying = true
            isPaused = false
            reconcileSpectrumTap()
            startUITimerIfNeeded()
            updateNowPlayingInfo()
            return
        }
        if let idx = currentIndex, idx >= 0, idx < playlist.count {
            startTrack(at: idx)
        } else if !playlist.isEmpty {
            startTrack(at: 0)
        }
    }

    func pause() {
        guard isPlaying else { return }
        currentTime = computeLiveTime()
        playerNode.pause()
        isPlaying = false
        isPaused = true
        reconcileSpectrumTap()
        updateNowPlayingInfo()
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func stop() {
        playbackGeneration &+= 1
        playerNode.stop()
        removeSpectrumTapIfNeeded()
        if engine.isRunning {
            engine.stop()
        }
        currentAudioFile = nil
        segmentStartFrame = 0
        currentTime = 0
        isPlaying = false
        isPaused = false
        stopUITimer()
        resetVisualizerBars()
        MacSuiteAudioCoordinator.shared.releasePlayback(for: .winampPlayer)
        clearNowPlayingInfo()
    }

    func nextTrack(manualSkip: Bool = true) {
        guard let next = WinampPlayerSupport.nextTrackIndex(
            currentIndex: currentIndex,
            count: playlist.count,
            repeatMode: repeatMode,
            shuffle: shuffle,
            manualSkip: manualSkip
        ) else {
            stop()
            return
        }
        startTrack(at: next)
    }

    func previousTrack() {
        if isPlaying && computeLiveTime() > 3.0, let idx = currentIndex {
            startTrack(at: idx)
            return
        }
        guard let prev = WinampPlayerSupport.previousTrackIndex(
            currentIndex: currentIndex,
            count: playlist.count,
            repeatMode: repeatMode
        ) else { return }
        startTrack(at: prev)
    }

    func seek(to seconds: TimeInterval) {
        guard let file = currentAudioFile, duration > 0 else { return }
        let clamped = max(0, min(duration - 0.05, seconds))
        let wasPlaying = isPlaying
        scheduleFile(file, startingAtSeconds: clamped, autoPlay: wasPlaying)
        currentTime = clamped
        updateNowPlayingInfo()
    }

    func selectEQPreset(_ preset: WinampEQPreset) {
        eqPreset = preset
        if preset != .custom {
            eqBandGains = preset.bandGains
        }
    }

    func setEQBand(index: Int, gainDB: Float) {
        guard index >= 0, index < eqBandGains.count else { return }
        eqBandGains[index] = WinampPlayerSupport.clampGainDB(gainDB)
        if eqPreset != .custom {
            eqPreset = .custom
        }
    }

    // MARK: - Track Scheduling

    private func startTrack(at index: Int) {
        guard index >= 0, index < playlist.count else { return }
        let track = playlist[index]
        let isKo = L10n.shared.language == .ko

        // Always halt any previously playing audio before attempting to open the next track
        // so an open/read error never leaves the prior song playing while UI reports stopped.
        removeSpectrumTapIfNeeded()
        playbackGeneration &+= 1
        playerNode.stop()
        if engine.isRunning {
            engine.stop()
        }
        currentAudioFile = nil

        guard FileManager.default.fileExists(atPath: track.path) else {
            lastError = isKo ? "파일을 찾을 수 없습니다: \(track.url.lastPathComponent)" : "File not found: \(track.url.lastPathComponent)"
            isPlaying = false
            isPaused = false
            stopUITimer()
            resetVisualizerBars()
            clearNowPlayingInfo()
            MacSuiteAudioCoordinator.shared.releasePlayback(for: .winampPlayer)
            return
        }

        do {
            let audioFile = try AVAudioFile(forReading: track.url)
            let format = audioFile.processingFormat
            guard format.sampleRate > 0, audioFile.length > 0 else {
                lastError = isKo ? "재생할 수 없는 오디오 파일입니다." : "Unplayable audio file."
                isPlaying = false
                isPaused = false
                stopUITimer()
                resetVisualizerBars()
                clearNowPlayingInfo()
                MacSuiteAudioCoordinator.shared.releasePlayback(for: .winampPlayer)
                return
            }

            lastError = nil
            MacSuiteAudioCoordinator.shared.claimPlayback(for: .winampPlayer)
            installRemoteCommandsIfNeeded()

            currentSampleRate = format.sampleRate
            reconnectAudioGraph(for: format)

            try engine.start()

            currentAudioFile = audioFile
            currentFileLengthFrames = audioFile.length
            currentIndex = index
            duration = Double(audioFile.length) / format.sampleRate
            currentTime = 0

            // Refresh accurate duration/sampleRate/channels/bitrate + lazy ID3 tags for large-folder tracks.
            // Defer persisting until ID3 tags finish loading so an interrupted load retries cleanly next time.
            if playlist[index].sampleRateHz == 0 || playlist[index].duration <= 0 {
                let trackID = track.id
                let trackURL = track.url
                playlist[index].duration = duration
                playlist[index].sampleRateHz = Int(format.sampleRate.rounded())
                playlist[index].channelCount = Int(format.channelCount)
                if duration > 0,
                   let size = (try? FileManager.default.attributesOfItem(atPath: track.path)[.size] as? NSNumber)?.doubleValue {
                    playlist[index].bitrateKbps = Int(((size * 8.0) / duration / 1000.0).rounded())
                }
                metadataQueue.async { [weak self] in
                    let loaded = Self.loadTrackMetadata(url: trackURL)
                    DispatchQueue.main.async {
                        guard let self, let liveIdx = self.playlist.firstIndex(where: { $0.id == trackID }) else { return }
                        if !loaded.title.isEmpty { self.playlist[liveIdx].title = loaded.title }
                        if !loaded.artist.isEmpty { self.playlist[liveIdx].artist = loaded.artist }
                        if !loaded.album.isEmpty { self.playlist[liveIdx].album = loaded.album }
                        if loaded.bitrateKbps > 0 { self.playlist[liveIdx].bitrateKbps = loaded.bitrateKbps }
                        self.persistPlaylist()
                        if self.currentIndex == liveIdx && MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer) {
                            self.updateNowPlayingInfo()
                        }
                    }
                }
            }

            scheduleFile(audioFile, startingAtSeconds: 0, autoPlay: true)
            isPlaying = true
            isPaused = false
            reconcileSpectrumTap()
            startUITimerIfNeeded()
            updateNowPlayingInfo()
        } catch {
            lastError = error.localizedDescription
            isPlaying = false
            isPaused = false
            stopUITimer()
            resetVisualizerBars()
            clearNowPlayingInfo()
            MacSuiteAudioCoordinator.shared.releasePlayback(for: .winampPlayer)
        }
    }

    private func scheduleFile(_ audioFile: AVAudioFile, startingAtSeconds seconds: TimeInterval, autoPlay: Bool) {
        playbackGeneration &+= 1
        let gen = playbackGeneration
        playerNode.stop()

        let maxStart = max(AVAudioFramePosition(0), audioFile.length - 1)
        let startFrame = max(AVAudioFramePosition(0), min(maxStart, AVAudioFramePosition((seconds * currentSampleRate).rounded())))
        scheduleSegmentFromFrame(audioFile, startFrame: startFrame, generation: gen, autoPlay: autoPlay)
    }

    private func scheduleSegmentFromFrame(
        _ audioFile: AVAudioFile,
        startFrame: AVAudioFramePosition,
        generation gen: UInt64,
        autoPlay: Bool
    ) {
        let remaining64 = max(AVAudioFramePosition(1), audioFile.length - startFrame)
        let chunkFrames64 = min(remaining64, AVAudioFramePosition(UInt32.max))
        let remaining = AVAudioFrameCount(chunkFrames64)
        let nextFrame = startFrame + chunkFrames64
        segmentStartFrame = startFrame

        playerNode.scheduleSegment(
            audioFile,
            startingFrame: startFrame,
            frameCount: remaining,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.playbackGeneration == gen, self.isPlaying else { return }
                if nextFrame < audioFile.length {
                    self.playerNode.stop()
                    self.scheduleSegmentFromFrame(audioFile, startFrame: nextFrame, generation: gen, autoPlay: true)
                } else {
                    self.nextTrack(manualSkip: false)
                }
            }
        }
        if autoPlay {
            if !engine.isRunning { try? engine.start() }
            playerNode.play()
        }
    }

    private func computeLiveTime() -> TimeInterval {
        guard isPlaying,
              let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              currentSampleRate > 0 else {
            return currentTime
        }
        let absFrame = Double(segmentStartFrame) + Double(playerTime.sampleTime)
        return max(0, min(duration, absFrame / currentSampleRate))
    }

    // MARK: - Playlist Management (Files, Folders, M3U)

    func addURLs(_ urls: [URL], autoPlayIfIdle: Bool = false) {
        metadataQueue.async { [weak self] in
            guard let self else { return }
            var discovered: [URL] = []
            let fm = FileManager.default
            for url in urls {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if let en = fm.enumerator(
                        at: url,
                        includingPropertiesForKeys: [.isRegularFileKey],
                        options: [.skipsHiddenFiles, .skipsPackageDescendants]
                    ) {
                        var folderAudio: [URL] = []
                        for case let child as URL in en {
                            if WinampPlayerSupport.isSupportedAudioURL(child) {
                                folderAudio.append(child)
                            }
                            if folderAudio.count >= 1000 { break }
                        }
                        folderAudio.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                        discovered.append(contentsOf: folderAudio)
                    }
                } else if url.pathExtension.lowercased() == "m3u" || url.pathExtension.lowercased() == "m3u8" {
                    if let text = try? String(contentsOf: url, encoding: .utf8) {
                        let parsed = WinampPlayerSupport.parseM3U(text, baseDirectory: url.deletingLastPathComponent())
                        discovered.append(contentsOf: parsed.filter { fm.fileExists(atPath: $0.path) })
                    }
                } else if WinampPlayerSupport.isSupportedAudioURL(url) {
                    discovered.append(url)
                }
            }

            // For large folders (e.g. cloud-mounted Google Drive libraries with hundreds of MP3s),
            // avoid reading every file upfront so adding folders stays instant and doesn't trigger bulk cloud downloads.
            let lightweight = discovered.count > 20
            let newItems = discovered.map { url in
                lightweight ? Self.lightweightTrackItem(url: url) : Self.loadTrackMetadata(url: url)
            }
            guard !newItems.isEmpty else { return }

            DispatchQueue.main.async {
                let wasEmpty = self.playlist.isEmpty
                var existingPaths = Set(self.playlist.map(\.path))
                for item in newItems where existingPaths.insert(item.path).inserted {
                    self.playlist.append(item)
                }
                self.persistPlaylist()
                if autoPlayIfIdle && !self.isPlaying && (wasEmpty || self.currentIndex == nil) {
                    self.startTrack(at: 0)
                }
            }
        }
    }

    func removeTrack(id: UUID) {
        guard let idx = playlist.firstIndex(where: { $0.id == id }) else { return }
        let wasCurrent = (currentIndex == idx)
        playlist.remove(at: idx)
        if wasCurrent {
            stop()
            if idx < playlist.count {
                currentIndex = idx
            } else {
                currentIndex = playlist.isEmpty ? nil : playlist.count - 1
            }
        } else if let cur = currentIndex, idx < cur {
            currentIndex = cur - 1
        }
        persistPlaylist()
    }

    func moveTrack(from sourceIndex: Int, to destIndex: Int) {
        guard sourceIndex != destIndex,
              sourceIndex >= 0, sourceIndex < playlist.count,
              destIndex >= 0, destIndex < playlist.count else { return }
        let currentID = currentTrack?.id
        let item = playlist.remove(at: sourceIndex)
        playlist.insert(item, at: destIndex)
        if let currentID {
            currentIndex = playlist.firstIndex(where: { $0.id == currentID })
        }
        persistPlaylist()
    }

    func clearPlaylist() {
        stop()
        playlist.removeAll()
        currentIndex = nil
        persistPlaylist()
    }

    func exportM3U8ToPanel() {
        guard !playlist.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "AudioDeck-Playlist.m3u8"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let content = WinampPlayerSupport.exportM3U8(tracks: playlist)
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private static func lightweightTrackItem(url: URL) -> WinampTrackItem {
        WinampTrackItem(
            id: UUID(),
            path: url.path,
            title: url.deletingPathExtension().lastPathComponent,
            artist: "",
            album: "",
            duration: 0,
            bitrateKbps: 0,
            sampleRateHz: 0,
            channelCount: 0
        )
    }

    private static func loadTrackMetadata(url: URL) -> WinampTrackItem {
        let asset = AVURLAsset(url: url)
        var title = ""
        var artist = ""
        var album = ""
        for item in asset.commonMetadata {
            guard let key = item.commonKey else { continue }
            if key == .commonKeyTitle, let v = item.stringValue, !v.isEmpty { title = v }
            if key == .commonKeyArtist, let v = item.stringValue, !v.isEmpty { artist = v }
            if key == .commonKeyAlbumName, let v = item.stringValue, !v.isEmpty { album = v }
        }
        let durationSec = CMTimeGetSeconds(asset.duration)
        let validDuration = (durationSec.isFinite && durationSec > 0) ? durationSec : 0
        var sampleRate = 44_100
        var channels = 2
        if let audioFile = try? AVAudioFile(forReading: url) {
            sampleRate = Int(audioFile.processingFormat.sampleRate.rounded())
            channels = Int(audioFile.processingFormat.channelCount)
        }
        var bitrateKbps = 0
        if validDuration > 0,
           let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.doubleValue {
            bitrateKbps = Int(((size * 8.0) / validDuration / 1000.0).rounded())
        }
        return WinampTrackItem(
            id: UUID(),
            path: url.path,
            title: title.isEmpty ? url.deletingPathExtension().lastPathComponent : title,
            artist: artist,
            album: album,
            duration: validDuration,
            bitrateKbps: bitrateKbps,
            sampleRateHz: sampleRate,
            channelCount: channels
        )
    }

    // MARK: - Detachable Floating Classic Window

    func openFloatingWindow() {
        if let win = floatingWindow {
            clampWindowToScreens(win)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            isFloatingWindowOpen = true
            isFloatingOccluded = !win.occlusionState.contains(.visible)
            reconcileSpectrumTap()
            return
        }

        let size = targetFloatingWindowSize()
        let origin = restoredFloatingOrigin(size: size)
        let win = WinampFloatingWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.isRestorable = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isMovableByWindowBackground = true
        win.level = alwaysOnTop ? .floating : .normal
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentViewController = NSHostingController(rootView: WinampFloatingDeckContainer())

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: win,
            queue: .main
        ) { [weak self, weak win] _ in
            guard let self, let win else { return }
            self.handleExternalWindowWillClose(win)
        }
        windowOcclusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: win,
            queue: .main
        ) { [weak self, weak win] _ in
            guard let self, let w = win, self.floatingWindow === w else { return }
            self.isFloatingOccluded = !w.occlusionState.contains(.visible)
            self.reconcileSpectrumTap()
        }
        windowMoveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: win,
            queue: .main
        ) { [weak self, weak win] _ in
            guard let self, let w = win, self.floatingWindow === w else { return }
            UserDefaults.standard.set(Double(w.frame.origin.x), forKey: DefaultsKey.winampWindowX)
            UserDefaults.standard.set(Double(w.frame.origin.y), forKey: DefaultsKey.winampWindowY)
        }

        floatingWindow = win
        clampWindowToScreens(win)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        isFloatingWindowOpen = true
        isFloatingOccluded = false
        reconcileSpectrumTap()
    }

    func closeFloatingWindow() {
        guard let win = floatingWindow else { return }
        win.orderOut(nil)
        detachFloatingWindow()
        // Defer AppKit close & NSHostingController teardown past the active SwiftUI button
        // event and autorelease pool drain so AppKit never releases views mid-event.
        DispatchQueue.main.async {
            win.close()
            win.contentViewController = nil
        }
    }

    private func handleExternalWindowWillClose(_ win: NSWindow) {
        guard floatingWindow === win else { return }
        detachFloatingWindow()
        DispatchQueue.main.async {
            win.contentViewController = nil
        }
    }

    private func detachFloatingWindow() {
        if let obs = windowCloseObserver { NotificationCenter.default.removeObserver(obs); windowCloseObserver = nil }
        if let obs = windowOcclusionObserver { NotificationCenter.default.removeObserver(obs); windowOcclusionObserver = nil }
        if let obs = windowMoveObserver { NotificationCenter.default.removeObserver(obs); windowMoveObserver = nil }
        floatingWindow = nil
        isFloatingWindowOpen = false
        isFloatingOccluded = false
        reconcileSpectrumTap()
    }

    private func targetFloatingWindowSize() -> NSSize {
        let w: CGFloat = 340
        if isWindowshade {
            return NSSize(width: w, height: 34)
        }
        var h: CGFloat = 186
        if showEQDrawer { h += 136 }
        if showPlaylistDrawer { h += 196 }
        return NSSize(width: w, height: h)
    }

    private func updateFloatingWindowSize(animated: Bool) {
        guard let win = floatingWindow else { return }
        let newSize = targetFloatingWindowSize()
        // Keep the top edge anchored cleanly during Windowshade/drawer toggles.
        let topY = win.frame.maxY
        let newFrame = NSRect(x: win.frame.origin.x, y: topY - newSize.height, width: newSize.width, height: newSize.height)
        win.setFrame(newFrame, display: true, animate: animated)
        clampWindowToScreens(win)
    }

    private func restoredFloatingOrigin(size: NSSize) -> NSPoint {
        let d = UserDefaults.standard
        if d.object(forKey: DefaultsKey.winampWindowX) != nil,
           d.object(forKey: DefaultsKey.winampWindowY) != nil {
            let pt = NSPoint(x: d.double(forKey: DefaultsKey.winampWindowX), y: d.double(forKey: DefaultsKey.winampWindowY))
            return clampedOrigin(pt, size: size)
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1440, height: 900)
        return NSPoint(x: screen.maxX - size.width - 40, y: screen.maxY - size.height - 60)
    }

    private func clampWindowToScreens(_ win: NSWindow) {
        let origin = clampedOrigin(win.frame.origin, size: win.frame.size)
        if origin != win.frame.origin {
            win.setFrameOrigin(origin)
        }
    }

    private func clampedOrigin(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return origin }
        let rect = NSRect(origin: origin, size: size)
        if screens.contains(where: { $0.visibleFrame.intersects(rect) }) {
            return origin
        }
        let target = (NSScreen.main ?? screens[0]).visibleFrame
        let x = max(target.minX + 12, min(target.maxX - size.width - 12, origin.x))
        let y = max(target.minY + 12, min(target.maxY - size.height - 12, origin.y))
        return NSPoint(x: x, y: y)
    }

    // MARK: - 30 fps Coalesced UI Timer & Now Playing

    private func startUITimerIfNeeded() {
        guard uiTimer == nil else { return }
        uiTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.isPlaying {
                let live = self.computeLiveTime()
                if abs(live - self.currentTime) >= 0.08 {
                    self.currentTime = live
                }
            }
            if self.isTapInstalled {
                var newBars: [Float]?
                var newPeaks: [Float]?
                self.spectrumLock.withLock {
                    if self.spectrumDirty {
                        newBars = self.stagedBars
                        newPeaks = self.stagedPeaks
                        self.spectrumDirty = false
                    }
                }
                if let b = newBars, let p = newPeaks {
                    self.spectrumBars = b
                    self.spectrumPeaks = p
                }
            }
        }
    }

    private func stopUITimer() {
        uiTimer?.invalidate()
        uiTimer = nil
    }

    private func installRemoteCommandsIfNeeded() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard let self, MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer) || self.currentTrack != nil else { return .commandFailed }
            self.play()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self, self.isPlaying else { return .commandFailed }
            self.pause()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer) || self.isPlaying || self.isPaused else { return .commandFailed }
            self.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer) else { return .commandFailed }
            self.nextTrack(manualSkip: true)
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer) else { return .commandFailed }
            self.previousTrack()
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer),
              let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist.isEmpty ? "Classic Audio Deck" : track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if !track.album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = track.album
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        let ownerID = MacSuiteAudioCoordinator.Owner.winampPlayer.rawValue
        let state = MacSuiteInternalPlayback(
            ownerID: ownerID,
            itemIdentifier: "winamp:\(track.id.uuidString)",
            title: track.title,
            artist: track.artist.isEmpty ? "Classic Audio Deck" : track.artist,
            album: track.album.isEmpty ? "Classic Audio Deck" : track.album,
            isPlaying: isPlaying,
            elapsed: currentTime,
            duration: duration,
            sampledAt: Date(),
            canSeek: duration > 0,
            canSkipNext: playlist.count > 1 || repeatMode != .off,
            canSkipPrevious: !playlist.isEmpty,
            artworkURLString: nil,
            artworkData: nil,
            displayName: "Classic Audio Deck"
        )
        let actions = MacSuiteInternalPlaybackActions(
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onNext: { [weak self] in self?.nextTrack(manualSkip: true) },
            onPrevious: { [weak self] in self?.previousTrack() },
            onSeek: { [weak self] pos in self?.seek(to: pos) },
            onOpenPlayer: { [weak self] in self?.openFloatingWindow() }
        )
        NotchMusicService.shared.updateInternalPlayback(state, actions: actions)
    }

    private func clearNowPlayingInfo() {
        if MacSuiteAudioCoordinator.shared.isActiveOwner(.winampPlayer) {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        NotchMusicService.shared.clearInternalPlayback(ownerID: MacSuiteAudioCoordinator.Owner.winampPlayer.rawValue)
    }

    // MARK: - Persistence

    private func loadPreferences() {
        let d = UserDefaults.standard
        if d.object(forKey: DefaultsKey.winampVolume) != nil {
            volume = WinampPlayerSupport.clampVolume(Float(d.double(forKey: DefaultsKey.winampVolume)))
        }
        if d.object(forKey: DefaultsKey.winampBalance) != nil {
            balance = WinampPlayerSupport.clampBalance(Float(d.double(forKey: DefaultsKey.winampBalance)))
        }
        shuffle = d.bool(forKey: DefaultsKey.winampShuffle)
        if let repRaw = d.string(forKey: DefaultsKey.winampRepeatMode), let rep = WinampRepeatMode(rawValue: repRaw) {
            repeatMode = rep
        }
        if d.object(forKey: DefaultsKey.winampEQEnabled) != nil {
            eqEnabled = d.bool(forKey: DefaultsKey.winampEQEnabled)
        }
        if let preRaw = d.string(forKey: DefaultsKey.winampEQPreset), let pre = WinampEQPreset(rawValue: preRaw) {
            eqPreset = pre
        }
        if d.object(forKey: DefaultsKey.winampEQPreamp) != nil {
            eqPreampDB = WinampPlayerSupport.clampGainDB(Float(d.double(forKey: DefaultsKey.winampEQPreamp)))
        }
        if let rawBands = d.string(forKey: DefaultsKey.winampEQBands),
           let data = rawBands.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([Float].self, from: data),
           decoded.count == WinampEQPreset.bandFrequencies.count {
            eqBandGains = decoded.map(WinampPlayerSupport.clampGainDB)
        }
        if d.object(forKey: DefaultsKey.winampAlwaysOnTop) != nil {
            alwaysOnTop = d.bool(forKey: DefaultsKey.winampAlwaysOnTop)
        }
        if let rawPL = d.data(forKey: DefaultsKey.winampSavedPlaylist),
           let decoded = try? JSONDecoder().decode([WinampTrackItem].self, from: rawPL) {
            playlist = decoded.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    private func persistEQBands() {
        if let data = try? JSONEncoder().encode(eqBandGains),
           let str = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(str, forKey: DefaultsKey.winampEQBands)
        }
    }

    private func persistPlaylist() {
        if let data = try? JSONEncoder().encode(playlist) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.winampSavedPlaylist)
        }
    }
}

/// Borderless draggable classic window that CAN become key for keyboard controls & search.
private final class WinampFloatingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct WinampFloatingDeckContainer: View {
    var body: some View {
        WinampClassicDeckView(isFloating: true)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(white: 0.35), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }
}
