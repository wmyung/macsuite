// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

final class NotchMusicService: ObservableObject {
    static let shared = NotchMusicService()
    @Published private(set) var playback: NotchPlayback?
    @Published private(set) var sources: [NotchPlaybackSource] = []
    @Published private(set) var sourceIsAutomatic = true
    /// The chosen source, which the automatic player can stand in for while
    /// it waits for its next track.
    @Published private(set) var selectedSourcePID: Int32?
    /// True from the first request until the adapter's first reply. Until then
    /// a missing playback is unknown, not "nothing playing".
    @Published private(set) var awaitingPlayback = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var artworkTint: NotchArtworkTint?
    @Published private(set) var commandFailed = false
    @Published private(set) var commandPending = false
    @Published private(set) var automationAvailability: NotchMusicAutomation.Availability?
    @Published private(set) var requestingAutomation = false
    @Published private(set) var upcoming: NotchQueueSnapshot? {
        didSet {
            guard upcoming != oldValue else { return }
            queueCovers.update(upcoming, decode: NSImage.init(data:))
            upcomingArtwork = queueCovers.images
        }
    }
    @Published private(set) var upcomingArtwork: [String: NSImage] = [:]
    private var queueCovers = NotchQueueCovers<NSImage>()
    @Published private(set) var queueLoading = false
    @Published private(set) var queueActionPending = false
    @Published private(set) var queueActionFailed = false
    /// A player moved on to another song; see NotchTrackChange. Sent before
    /// the song is published, while every surface still shows the old one.
    let trackChanges = PassthroughSubject<Void, Never>()
    /// The song shown stops, and no other plays yet: a gap between songs
    /// outlasted its grace period, or another player's paused song took over
    /// from a pause. Sent before that reading is published.
    let trackEnds = PassthroughSubject<Void, Never>()
    /// Immediate visual acknowledgement of an accepted swipe, before metadata arrives.
    let gestureSkips = PassthroughSubject<Bool, Never>()
    private var trackChange = NotchTrackChange()
    private struct Reading {
        let playback: NotchPlayback?
        let artwork: NSImage?
        let tint: NotchArtworkTint?
        let sources: [NotchPlaybackSource]
        let automatic: Bool?
        let selectedPID: Int32?
    }
    /// An empty reading waiting out a gap between songs; see receive(_:).
    private var gapReading: Reading?
    private var gapWork: DispatchWorkItem?
    private var queueVisible = false
    private var queueRequest: UUID?
    private var queueReply: [String: Any]?
    private var process: Process?
    private var output: Pipe?
    private var input: Pipe?
    private var generation = UUID()
    private var wantsPlayback = false
    private var includeOtherPlayers = false
    private var restartCount = 0
    private var restartWork: DispatchWorkItem?
    private var launchedAt: TimeInterval?
    /// The adapter keeps an explicit choice only while it runs, and it stops
    /// on lock, sleep or when the page closes. Tied to a process, so it is
    /// never saved across launches of the app.
    private var chosenSource: NotchPlaybackSource.Selection?
    private var restoringSource = false
    private var artworkCache = NotchArtworkCache<(image: NSImage, tint: NotchArtworkTint?)>()
    private var artworkWork: DispatchWorkItem?
    private var automationTarget: NotchMusicAutomation.Target?
    private var automationDiscovery = DispatchWorkItem {}
    private var automationCancellation = DispatchWorkItem {}
    private var automationConsentCancellation = DispatchWorkItem {}
    private var automationTimeout: DispatchWorkItem?
    private struct AutomationAction {
        let id = UUID()
        let command: Command
        let playback: NotchPlayback
        let availability: NotchMusicAutomation.Availability
    }
    private var automationAction: AutomationAction?
    private var awaitingAutomationValidation = false
    private let queue = DispatchQueue(label: "com.vorssaint.notch-music", qos: .utility)
    private lazy var commandWriter = NotchMusicCommandWriter { [queue = self.queue] action in queue.async(execute: action) }

    // Direct bridge for MacSuite's own built-in audio players (AI Playlist DJ, World Radio, Classic Audio Deck)
    private let ownPID: Int32 = ProcessInfo.processInfo.processIdentifier
    private var ownBundleIdentifier: String {
        let id = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id?.isEmpty == false) ? id! : "com.wmyung.macsuite"
    }
    private var externalReading: Reading?
    private var autoFallbackSourcePID: Int32?
    private var internalEntry: (playback: MacSuiteInternalPlayback, actions: MacSuiteInternalPlaybackActions)?
    private var internalContextKey: String?
    private var internalRevision = UUID()
    private var internalArtworkURL: String?
    private var internalArtworkData: Data?
    private var internalArtworkImage: NSImage?
    private var internalArtworkTint: NotchArtworkTint?
    private var internalArtworkFetch: BoundedArtworkFetch?

    private init() {}

    /// Reports live playback state from a built-in MacSuite player so Notch Bar
    /// reflects AI Playlist DJ, World Radio, and Classic Audio Deck immediately.
    func updateInternalPlayback(_ state: MacSuiteInternalPlayback, actions: MacSuiteInternalPlaybackActions) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.updateInternalPlayback(state, actions: actions)
            }
            return
        }
        let nextKey = "\(state.ownerID)|\(state.itemIdentifier)"
        if internalContextKey != nextKey {
            internalContextKey = nextKey
            internalRevision = UUID()
        }
        internalEntry = (state, actions)
        syncInternalArtwork(for: state)
        if wantsPlayback {
            publishReconciledState()
        }
    }

    /// Opens MacSuite's own built-in player window/panel if `track` belongs to the
    /// active internal audio engine (AI Playlist DJ, World Radio, or Classic Audio Deck).
    /// Returns `true` when handled internally, `false` for external macOS players.
    @discardableResult
    func openInternalPlayerIfActive(for track: RadialNowPlayingSnapshot?) -> Bool {
        guard let track,
              track.appPID == ownPID,
              let open = internalEntry?.actions.onOpenPlayer else {
            return false
        }
        NotchService.shared.collapse()
        open()
        return true
    }

    /// Opens the source player UI for `track`. When the track is playing from one of
    /// MacSuite's own built-in audio engines (AI Playlist DJ, World Radio, or Classic Audio Deck),
    /// routes directly to that in-app player window/panel instead of only activating the app.
    @discardableResult
    func openPlayer(for track: RadialNowPlayingSnapshot) -> Bool {
        if openInternalPlayerIfActive(for: track) {
            return true
        }
        RadialNowPlayingApplication.open(track)
        return false
    }

    /// Clears built-in playback for `ownerID` when that player stops (without disturbing another active player).
    func clearInternalPlayback(ownerID: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.clearInternalPlayback(ownerID: ownerID)
            }
            return
        }
        guard internalEntry?.playback.ownerID == ownerID else { return }
        internalEntry = nil
        internalContextKey = nil
        internalArtworkFetch?.cancel()
        internalArtworkFetch = nil
        internalArtworkURL = nil
        internalArtworkData = nil
        internalArtworkImage = nil
        internalArtworkTint = nil
        if chosenSource?.pid == ownPID {
            chosenSource = nil
        }
        if wantsPlayback {
            publishReconciledState()
        }
    }

    private func syncInternalArtwork(for state: MacSuiteInternalPlayback) {
        if let inlineData = state.artworkData, !inlineData.isEmpty {
            internalArtworkFetch?.cancel()
            internalArtworkFetch = nil
            internalArtworkURL = nil
            if internalArtworkData != inlineData {
                internalArtworkData = inlineData
                let img = ImageThumbnailer.thumbnail(data: inlineData, pointSize: 160, scale: 2)
                internalArtworkImage = img
                internalArtworkTint = img.flatMap(Self.artworkTint(of:))
            }
            return
        }

        let cleanURL = state.artworkURLString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanURL.isEmpty,
              let url = URL(string: cleanURL),
              NotchInternalPlaybackMerge.isSafeArtworkURL(url) else {
            internalArtworkFetch?.cancel()
            internalArtworkFetch = nil
            internalArtworkURL = nil
            internalArtworkData = nil
            internalArtworkImage = nil
            internalArtworkTint = nil
            return
        }

        guard cleanURL != internalArtworkURL else { return }
        internalArtworkFetch?.cancel()
        internalArtworkURL = cleanURL
        internalArtworkData = nil
        internalArtworkImage = nil
        internalArtworkTint = nil

        let fetch = BoundedArtworkFetch(url: url, maxBytes: NotchInternalPlaybackMerge.maximumArtworkBytes) { [weak self] data in
            guard let data, !data.isEmpty else { return }
            let img = ImageThumbnailer.thumbnail(data: data, pointSize: 160, scale: 2)
            let tint = img.flatMap(NotchMusicService.artworkTint(of:))
            DispatchQueue.main.async {
                guard let self, self.internalArtworkURL == cleanURL else { return }
                self.internalArtworkData = data
                self.internalArtworkImage = img
                self.internalArtworkTint = tint
                if self.wantsPlayback {
                    self.publishReconciledState()
                }
            }
        }
        internalArtworkFetch = fetch
        fetch.begin()
    }

    private static var adapter: [String]? {
        guard let script = Bundle.main.url(forResource: "now-playing", withExtension: "pl"),
              let library = Bundle.main.privateFrameworksURL?.appendingPathComponent("libMacSuiteNowPlaying.dylib"),
              FileManager.default.fileExists(atPath: library.path) else { return nil }
        return [script.path, library.path]
    }

    func start() {
        let includeOtherPlayers = UserDefaults.standard.bool(forKey: DefaultsKey.notchIncludeOtherPlayers)
        if wantsPlayback {
            guard self.includeOtherPlayers != includeOtherPlayers else { return }
            stop()
        }
        self.includeOtherPlayers = includeOtherPlayers
        wantsPlayback = true
        awaitingPlayback = (internalEntry == nil)
        restartCount = 0
        if internalEntry != nil {
            publishReconciledState()
        }
        launch()
    }

    private func launch() {
        guard wantsPlayback, process == nil else { return }
        guard let arguments = Self.adapter else { connectionEnded(); return }
        let process = Process()
        let output = Pipe()
        let input = Pipe()
        // A child can exit between checking isRunning and writing a command.
        // Keep that race an error, never a SIGPIPE that terminates the app.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { connectionEnded(); return }
        let requested = UUID()
        generation = requested
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments + [includeOtherPlayers ? "watch_all" : "watch"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = input
        // The adapter's `artworkUnchanged` stands for the player's own last
        // cover, never one found from a tab or Apple, so a later song that
        // keeps the same small cover still gets a lookup of its own.
        var playerArtwork: Data?
        var cachedArtwork: Data?
        var cachedImage: NSImage?
        var cachedTint: NotchArtworkTint?
        let reader = NotchMusicPipeReader { [weak self] data in
            let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let reply, reply["validationRequest"] != nil {
                DispatchQueue.main.async {
                    guard let self, self.generation == requested else { return }
                    self.receiveValidation(reply)
                }
                return
            }
            if let reply,
               reply["queueRequest"] != nil || reply["queueAction"] != nil {
                DispatchQueue.main.async {
                    guard let self, self.generation == requested else { return }
                    self.receiveQueue(reply)
                }
                return
            }
            if let sent = reply?["sent"] as? Bool {
                DispatchQueue.main.async {
                    guard let self, self.generation == requested else { return }
                    self.commandFailed = !sent
                }
                return
            }
            var next = NotchPlayback.decode(data, previousArtwork: playerArtwork,
                                           commandContext: reply.flatMap(NotchPlaybackContext.init(reply:)),
                                           canSendCommandsDirectly: reply?["canSendCommandsDirectly"] as? Bool == true)
            playerArtwork = next?.track.artworkData
            // A cover already found for a Firefox-family browser replaces
            // the player's missing or small cover before it is decoded.
            if let playback = next, let cover = NotchBrowserArtwork.shared.artwork(for: playback) {
                next = playback.withArtwork(cover)
            }
            if cachedArtwork != next?.track.artworkData {
                cachedArtwork = next?.track.artworkData
                cachedImage = cachedArtwork.flatMap { ImageThumbnailer.thumbnail(data: $0, pointSize: 160, scale: 2) }
                cachedTint = cachedImage.flatMap(NotchMusicService.artworkTint(of:))
            }
            let image = cachedImage
            let tint = cachedTint
            let automatic = reply?["sourceIsAutomatic"] as? Bool
            let selectedPID = automatic == false ? NotchPlaybackSource.decodePID(reply?["selectedPID"]) : nil
            let sources = NotchPlaybackSource.decode(reply?["sources"], selectedPID: selectedPID)
            DispatchQueue.main.async {
                guard let self, self.generation == requested,
                      self.acceptsSourceReply(automatic: automatic, sources: sources) else { return }
                // A pipe reply may still be decoding when the player stops
                // or restarts. Only the accepted adapter may start or cancel
                // a lookup, including while a chosen source is restored.
                let excludedIDs = NotchExcludedApps.excludedBundleIDs()
                let nextForArtwork = NotchExcludedApps.isExcluded(
                    bundleIdentifier: next?.track.appBundleIdentifier,
                    in: excludedIDs
                ) ? nil : next
                self.requestBrowserArtwork(for: nextForArtwork)
                self.receive(Reading(playback: next, artwork: image, tint: tint, sources: sources,
                                     automatic: automatic, selectedPID: selectedPID))
            }
        }
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            else { reader.append(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == requested else { return }
                self.connectionEnded()
            }
        }
        do {
            try process.run()
            commandWriter.start()
            self.process = process
            self.output = output
            self.input = input
            launchedAt = ProcessInfo.processInfo.systemUptime
            restoreSource()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            connectionEnded()
        }
    }

    /// A new adapter starts in Automatic. It finishes its first discovery
    /// before reading any command, so it checks the choice against fresh sources.
    private func restoreSource() {
        guard let chosenSource, chosenSource.pid != ownPID else { restoringSource = false; return }
        restoringSource = send(.source(chosenSource))
    }

    /// A restarted adapter reads once in Automatic before the restored choice
    /// reaches it. That reading is not shown, so the automatic player does not
    /// flash. A choice the adapter reports gone is forgotten.
    private func acceptsSourceReply(automatic: Bool?, sources: [NotchPlaybackSource]) -> Bool {
        let restoring = restoringSource
        restoringSource = false
        guard automatic == true, let chosenSource else { return true }
        guard sources.contains(where: { $0.selection == chosenSource }) else {
            self.chosenSource = nil
            return true
        }
        return !restoring
    }

    /// A player moving on to its next song can clear its metadata for a
    /// moment, which reads as nothing playing or as another player's paused
    /// song standing in, or report the next song paused before it starts. The
    /// page would empty or change and shrink, and the compact strip leave,
    /// until the next song plays. The last song stays through such a gap and
    /// the next reading replaces it at once. Later readings of the gap never
    /// extend the grace period.
    private func receive(_ reading: Reading) {
        externalReading = reading
        let excludedIDs = NotchExcludedApps.excludedBundleIDs()
        if let chosen = chosenSource,
           NotchExcludedApps.isExcluded(bundleIdentifier: chosen.bundleIdentifier, in: excludedIDs) {
            chosenSource = nil
            if process?.isRunning == true {
                _ = send(.source(nil))
            }
        }
        let resolution = NotchInternalPlaybackMerge.resolve(
            internalPlayback: internalEntry?.playback,
            externalPlayback: reading.playback,
            externalSources: reading.sources,
            chosenSource: chosenSource,
            ownPID: ownPID,
            ownBundleIdentifier: ownBundleIdentifier,
            excludedBundleIDs: excludedIDs
        )
        if resolution.useInternal {
            autoFallbackSourcePID = nil
            endPlaybackGap()
            publishReconciledState()
            return
        }
        if resolution.externalWasExcluded {
            // If the adapter selected an excluded app while another non-excluded player has a track,
            // ask the adapter to switch to that non-excluded player once so playback still appears.
            let externalFallback = resolution.sources.first(where: { $0.pid != ownPID && $0.hasTrack && $0.isPlaying })
                ?? resolution.sources.first(where: { $0.pid != ownPID && $0.hasTrack })
            if let fallback = externalFallback, autoFallbackSourcePID != fallback.pid, process?.isRunning == true {
                autoFallbackSourcePID = fallback.pid
                _ = send(.source(fallback.selection))
            }
        } else {
            autoFallbackSourcePID = nil
        }
        let effectivePlayback = resolution.effectiveExternalPlayback
        let mergedReading = Reading(
            playback: effectivePlayback,
            artwork: effectivePlayback == nil ? nil : reading.artwork,
            tint: effectivePlayback == nil ? nil : reading.tint,
            sources: resolution.sources,
            automatic: chosenSource == nil ? (reading.automatic ?? true) : false,
            selectedPID: effectivePlayback == nil ? nil : (chosenSource?.pid ?? reading.selectedPID)
        )
        // A player that still lists a song when another player's paused song
        // takes its place was paused. During a gap it had left, the song it
        // lists again can be its next one, still loading.
        let listing = gapWork == nil ? mergedReading.sources : []
        if !resolution.externalWasExcluded,
           let current = playback, !awaitingPlayback,
           current.track.appPID != ownPID,
           NotchTrackChange.isBetweenSongs(mergedReading.playback, after: current, sources: listing) {
            gapReading = mergedReading
            guard gapWork == nil else { return }
            let requested = generation
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == requested, let reading = self.gapReading else { return }
                self.endPlaybackGap()
                self.apply(reading)
            }
            gapWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + NotchPlayback.gapGracePeriod, execute: work)
            return
        }
        endPlaybackGap()
        apply(mergedReading)
    }

    func refreshExcludedApps() {
        autoFallbackSourcePID = nil
        endPlaybackGap()
        let excludedIDs = NotchExcludedApps.excludedBundleIDs()
        if let chosen = chosenSource,
           NotchExcludedApps.isExcluded(bundleIdentifier: chosen.bundleIdentifier, in: excludedIDs) {
            chosenSource = nil
            if process?.isRunning == true {
                _ = send(.source(nil))
            }
        }
        if wantsPlayback {
            publishReconciledState()
            requestBrowserArtwork(for: playback)
        } else {
            requestBrowserArtwork(for: nil)
        }
    }

    private func publishReconciledState() {
        guard wantsPlayback else { return }
        let ext = externalReading
        let excludedIDs = NotchExcludedApps.excludedBundleIDs()
        let resolution = NotchInternalPlaybackMerge.resolve(
            internalPlayback: internalEntry?.playback,
            externalPlayback: ext?.playback,
            externalSources: ext?.sources ?? [],
            chosenSource: chosenSource,
            ownPID: ownPID,
            ownBundleIdentifier: ownBundleIdentifier,
            excludedBundleIDs: excludedIDs
        )
        if resolution.useInternal, let entry = internalEntry {
            endPlaybackGap()
            let notchPlayback = NotchInternalPlaybackMerge.makeNotchPlayback(
                from: entry.playback,
                ownPID: ownPID,
                ownBundleIdentifier: ownBundleIdentifier,
                revision: internalRevision,
                artworkDataOverride: internalArtworkData
            )
            let reading = Reading(
                playback: notchPlayback,
                artwork: internalArtworkImage,
                tint: internalArtworkTint,
                sources: resolution.sources,
                automatic: chosenSource == nil,
                selectedPID: chosenSource?.pid
            )
            apply(reading)
        } else if let ext {
            let effectivePlayback = resolution.effectiveExternalPlayback
            if resolution.externalWasExcluded {
                let externalFallback = resolution.sources.first(where: { $0.pid != ownPID && $0.hasTrack && $0.isPlaying })
                    ?? resolution.sources.first(where: { $0.pid != ownPID && $0.hasTrack })
                if let fallback = externalFallback, autoFallbackSourcePID != fallback.pid, process?.isRunning == true {
                    autoFallbackSourcePID = fallback.pid
                    _ = send(.source(fallback.selection))
                }
            }
            let merged = Reading(
                playback: effectivePlayback,
                artwork: effectivePlayback == nil ? nil : ext.artwork,
                tint: effectivePlayback == nil ? nil : ext.tint,
                sources: resolution.sources,
                automatic: chosenSource == nil ? (ext.automatic ?? true) : false,
                selectedPID: effectivePlayback == nil ? nil : (chosenSource?.pid ?? ext.selectedPID)
            )
            apply(merged)
        } else {
            let empty = Reading(
                playback: nil,
                artwork: nil,
                tint: nil,
                sources: resolution.sources,
                automatic: chosenSource == nil,
                selectedPID: chosenSource?.pid
            )
            apply(empty)
        }
    }

    private func endPlaybackGap() {
        gapWork?.cancel()
        gapWork = nil
        gapReading = nil
    }

    private func apply(_ reading: Reading) {
        let first = awaitingPlayback
        if trackChange.isNewSong(reading.playback, first: first) { trackChanges.send() }
        else if !first, let current = playback, NotchTrackChange.isBetweenSongs(reading.playback, after: current) {
            trackEnds.send()
        }
        updateArtwork(reading.artwork, tint: reading.tint, playback: reading.playback)
        playback = reading.playback
        sources = reading.sources
        NotchPreferredPlayer.remember(reading.playback, in: reading.sources)
        sourceIsAutomatic = reading.automatic ?? true
        selectedSourcePID = reading.selectedPID
        awaitingPlayback = false
        updateAutomation(for: reading.playback)
        NotchLyricsService.shared.playbackChanged(reading.playback)
        updateQueue()
    }

    private func connectionEnded() {
        // An adapter that ran for over a minute is not crash looping, so its
        // exit gets a fresh budget instead of leaving music off until a restart.
        if let launchedAt, ProcessInfo.processInfo.systemUptime - launchedAt > 60 { restartCount = 0 }
        launchedAt = nil
        disconnect()
        guard wantsPlayback, restartCount < 2 else { awaitingPlayback = false; return }
        restartCount += 1
        let requested = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wantsPlayback, self.generation == requested else { return }
            self.restartWork = nil
            self.launch()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(restartCount), execute: work)
    }

    /// The redraw checks the track playing now, since the adapter can change
    /// it before this queued update reaches the main thread.
    private func requestBrowserArtwork(for playback: NotchPlayback?) {
        NotchBrowserArtwork.shared.request(for: playback) { [weak self] in
            DispatchQueue.main.async { self?.applyBrowserArtwork() }
        }
    }

    /// The option in Settings changed. The adapter replies only when the
    /// player changes, so the track playing now is looked up, or its lookup
    /// stops, at once. A song held through a gap gives way to the reading
    /// that replaces it.
    func syncBrowserCovers() {
        requestBrowserArtwork(for: gapWork == nil ? playback : gapReading?.playback)
    }

    /// The adapter only replies when the player changes, so a cover that
    /// arrives between replies goes in here for the track still playing.
    /// `playback` itself stays put, since a changed track would reset a scrub
    /// in progress. The next reply carries the cover from the lookup anyway.
    private func applyBrowserArtwork() {
        guard let playback,
              !NotchExcludedApps.isExcluded(bundleIdentifier: playback.track.appBundleIdentifier),
              let cover = NotchBrowserArtwork.shared.artwork(for: playback),
              let image = ImageThumbnailer.thumbnail(data: cover, pointSize: 160, scale: 2) else { return }
        updateArtwork(image, tint: Self.artworkTint(of: image), playback: playback.withArtwork(cover))
    }

    private func updateArtwork(_ image: NSImage?, tint: NotchArtworkTint?, playback: NotchPlayback?) {
        artworkWork?.cancel()
        artworkWork = nil
        artworkCache.update(image.map { (image: $0, tint: tint) }, for: playback)
        artwork = artworkCache.artwork?.image
        artworkTint = artworkCache.artwork?.tint
        guard let deadline = artworkCache.expiresAt else { return }
        let requested = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == requested, self.artworkCache.expiresAt == deadline else { return }
            self.artworkCache.expire(at: deadline)
            self.artwork = self.artworkCache.artwork?.image
            self.artworkTint = self.artworkCache.artwork?.tint
            self.artworkWork = nil
        }
        artworkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow), execute: work)
    }

    /// One averaged pixel is all a halo needs, and it costs nothing next to
    /// decoding the cover itself. Runs on the reader's queue, once per cover.
    private static func artworkTint(of image: NSImage) -> NotchArtworkTint? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let context = CGContext(data: base, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        return NotchArtworkTint.from(red: Double(pixel[0]) / 255,
                                     green: Double(pixel[1]) / 255,
                                     blue: Double(pixel[2]) / 255)
    }

    func stop() {
        wantsPlayback = false
        awaitingPlayback = false
        restartWork?.cancel()
        restartWork = nil
        restartCount = 0
        trackChange.reset()
        disconnect()
    }

    private func disconnect() {
        endPlaybackGap()
        artworkWork?.cancel()
        artworkWork = nil
        artworkCache = .init()
        automationDiscovery.cancel()
        automationConsentCancellation.cancel()
        automationTarget = nil
        automationAvailability = nil
        cancelAutomationAction()
        commandWriter.stop()
        queueVisible = false
        NotchLyricsService.shared.hide()
        NotchBrowserArtwork.shared.cancel()
        queueRequest = nil
        queueReply = nil
        upcoming = nil
        queueCovers = .init()
        queueLoading = false
        queueActionPending = false
        queueActionFailed = false
        generation = UUID()
        output?.fileHandleForReading.readabilityHandler = nil
        try? input?.fileHandleForWriting.close()
        if let process, process.isRunning {
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        process = nil
        input = nil
        output = nil
        externalReading = nil
        autoFallbackSourcePID = nil
        playback = nil
        sources = []
        sourceIsAutomatic = true
        selectedSourcePID = nil
        artwork = nil
        artworkTint = nil
        commandFailed = false
    }

    typealias Command = NotchPlaybackCommand

    func selectSource(_ selection: NotchPlaybackSource.Selection?) {
        // Choosing what is already in effect changes nothing in the adapter,
        // so the page, its lyrics and the island's size stay as they are. A
        // choice stays in effect while the automatic player fills its gap.
        if selection == nil ? sourceIsAutomatic
            : !sourceIsAutomatic && selectedSourcePID == selection?.pid { return }
        guard selection == nil || sources.contains(where: { $0.selection == selection }) else { return }

        if selection?.pid == ownPID, internalEntry != nil {
            chosenSource = selection
            cancelAutomationAction()
            setQueueVisible(false)
            endPlaybackGap()
            publishReconciledState()
            return
        }

        let adapterSelection = (selection?.pid == ownPID) ? nil : selection
        if process?.isRunning == true {
            _ = send(.source(adapterSelection))
        }
        chosenSource = selection
        cancelAutomationAction()
        setQueueVisible(false)
        endPlaybackGap()
        if selection == nil, internalEntry != nil {
            publishReconciledState()
            return
        }
        // Remove the old controls while the adapter validates and reads the
        // new source. No gesture can borrow the previous player's context.
        playback = nil
        artwork = nil
        artworkTint = nil
        awaitingPlayback = true
        updateAutomation(for: nil)
        NotchLyricsService.shared.playbackChanged(nil)
    }

    func setQueueVisible(_ visible: Bool) {
        queueVisible = visible && NotchQueueSupport.isEnabled() && playback != nil
        guard queueVisible else {
            commandWriter.setQueueRequest(nil)
            if queueRequest != nil { send(.queueStop) }
            queueRequest = nil
            queueReply = nil
            upcoming = nil
            queueLoading = false
            queueActionPending = false
            queueActionFailed = false
            return
        }
        guard queueRequest == nil else { return }
        refreshQueue()
    }

    func syncQueuePreference() {
        guard !NotchQueueSupport.isEnabled() else { return }
        setQueueVisible(false)
        queueCovers = .init()
    }

    func refreshQueue() {
        guard queueVisible, NotchQueueSupport.isEnabled(), playback != nil else { return }
        let request = UUID()
        queueRequest = request
        commandWriter.setQueueRequest(request)
        queueReply = nil
        upcoming = nil
        queueLoading = true
        queueActionFailed = false
        queueActionPending = false
        if !send(.queue(request)) { queueLoading = false; queueActionFailed = true }
    }

    var upcomingIsHeld: Bool {
        guard let upcoming else { return false }
        return upcoming.currentIdentifier != playback?.itemIdentifier || upcoming.pid != playback?.track.appPID
    }

    var upcomingRows: [NotchQueueItem] {
        upcoming?.items.filter { $0.id != playback?.itemIdentifier } ?? []
    }

    func playQueued(_ item: NotchQueueItem) {
        guard queueVisible, NotchQueueSupport.isEnabled(), let request = queueRequest, let upcoming,
              let playback, upcoming.currentIdentifier == playback.itemIdentifier,
              upcoming.pid == playback.track.appPID, upcoming.canPlay,
              upcoming.items.contains(where: { $0.id == item.id && $0.offset == item.offset }),
              !queueActionPending else { return }
        queueActionFailed = false
        queueActionPending = true
        let selected = NotchQueueSelection(requestID: request, pid: upcoming.pid,
            currentIdentifier: upcoming.currentIdentifier, itemIdentifier: item.id, offset: item.offset)
        if !send(.queuePlay(selected)) { queueActionPending = false; queueActionFailed = true }
    }

    private func receiveQueue(_ reply: [String: Any]) {
        guard let request = queueRequest, NotchQueueSupport.isEnabled() else { return }
        if reply["queueAction"] as? String == request.uuidString {
            queueActionPending = false
            queueActionFailed = reply["queueActionOK"] as? Bool != true
        } else if reply["queueRequest"] as? String == request.uuidString {
            queueLoading = false
            queueReply = reply
            updateQueue()
        }
    }

    private func updateQueue() {
        guard let request = queueRequest, let playback, let queueReply, NotchQueueSupport.isEnabled() else {
            upcoming = nil
            return
        }
        let next = NotchQueueSupport.decode(queueReply, requestID: request, playback: playback)
        if next == nil, upcoming != nil,
           NotchQueueSupport.awaitsSongQueue(queueReply, requestID: request, playback: playback) { return }
        upcoming = next
    }

    func seek(to position: Double, in track: RadialNowPlayingSnapshot, context: NotchPlaybackContext?) {
        guard let playback, playback.track == track,
              let context, context == playback.commandContext,
              let position = playback.seekPosition(position, allowed: canSeek) else { return }
        send(.seek(position), context: context)
    }

    @discardableResult
    func send(_ command: Command) -> Bool {
        send(command, context: playback?.commandContext)
    }

    func skipFromGesture(forward: Bool) {
        let command: Command = forward ? .next : .previous
        guard canPerform(command), send(command) else { return }
        gestureSkips.send(forward)
    }

    @discardableResult
    func send(_ command: Command, context: NotchPlaybackContext?) -> Bool {
        if command.requiresPlaybackContext,
           let playback,
           playback.track.appPID == ownPID,
           let entry = internalEntry {
            guard let context, context == playback.commandContext else { return false }
            commandFailed = false
            switch command {
            case .toggle:
                entry.actions.onTogglePlayPause()
                return true
            case .next:
                guard let onNext = entry.actions.onNext else { return false }
                onNext()
                return true
            case .previous:
                guard let onPrevious = entry.actions.onPrevious else { return false }
                onPrevious()
                return true
            case .seek(let seconds):
                guard let onSeek = entry.actions.onSeek else { return false }
                onSeek(seconds)
                return true
            default:
                return false
            }
        }
        switch command {
        case .queue, .queuePlay: guard queueVisible, NotchQueueSupport.isEnabled() else { return false }
        default: break
        }
        switch command {
        case .source, .queueStop: break
        default: guard playback != nil else { return false }
        }
        guard process?.isRunning == true, let input else { return false }
        if command.requiresPlaybackContext {
            // A song held through a gap has no player left to reach, and a
            // command would come back as a failure.
            guard gapWork == nil, let context, context == playback?.commandContext else { return false }
            guard !commandPending, let playback else { return false }
            if !playback.canSendCommandsDirectly { return beginAutomation(command, playback: playback) }
        }
        let requested = generation
        let requestedQueue = command.queueRequest
        commandFailed = false
        return commandWriter.submit(command, context: context, write: { data in
            try input.fileHandleForWriting.write(contentsOf: data)
        }, failed: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generation == requested,
                      requestedQueue == nil || self.queueRequest == requestedQueue else { return }
                self.commandFailed = true
                self.cancelAutomationAction()
                self.queueLoading = false
                self.queueActionPending = false
                self.queueActionFailed = self.queueRequest != nil
            }
        })
    }

    var canSeek: Bool {
        guard let playback, playback.hasPosition, playback.duration > 0 else { return false }
        return playback.canSendCommandsDirectly ? playback.canSeek
            : automationAvailability?.access == .granted && automationAvailability?.capabilities.position != nil
    }

    func canPerform(_ command: Command) -> Bool {
        guard let playback, playback.commandContext != nil, !commandPending else { return false }
        if case .seek = command { return canSeek }
        if playback.canSendCommandsDirectly { return !lacksTrackSkipping(command) }
        guard let available = automationAvailability, available.access == .granted else { return false }
        if command == .toggle { return available.capabilities.canToggle }
        return available.capabilities.event(for: command, isPlaying: playback.isPlaying) != nil
    }

    /// The player itself says it cannot skip this way, so the button is hidden.
    func lacksTrackSkipping(_ command: Command) -> Bool {
        guard let playback, playback.canSendCommandsDirectly else { return false }
        switch command {
        case .next: return playback.canSkipNext == false
        case .previous: return playback.canSkipPrevious == false
        default: return false
        }
    }

    func refreshAutomation() {
        automationTarget = nil
        updateAutomation(for: playback)
    }

    private func updateAutomation(for playback: NotchPlayback?) {
        if let action = automationAction, action.playback.commandContext != playback?.commandContext { cancelAutomationAction() }
        guard let playback, !playback.canSendCommandsDirectly, let target = NotchMusicAutomation.Target(playback) else {
            automationDiscovery.cancel()
            automationConsentCancellation.cancel()
            automationTarget = nil
            automationAvailability = nil
            cancelAutomationAction()
            return
        }
        guard target != automationTarget else { return }
        automationConsentCancellation.cancel()
        automationDiscovery.cancel()
        let cancellation = DispatchWorkItem {}
        automationDiscovery = cancellation
        automationTarget = target
        // Every page that shows the controls asks for a fresh look at the
        // same player. Its last answer stays on screen until the new one
        // lands, instead of the fallback row flashing on each open; sending
        // checks access again anyway. Another player starts from nothing.
        if automationAvailability?.target != target { automationAvailability = nil }
        let requested = generation
        queue.async { [weak self] in
            guard !cancellation.isCancelled else { return }
            let available = NotchMusicAutomation.inspect(target)
            DispatchQueue.main.async {
                guard let self, self.generation == requested, self.automationTarget == target,
                      !cancellation.isCancelled else { return }
                self.automationAvailability = available
            }
        }
    }

    /// Consent never queues the old gesture. The next press supplies a fresh
    /// recording context, which is re-read again before any Apple Event is sent.
    func requestAutomationAccess() {
        guard !requestingAutomation, let available = automationAvailability,
              available.access == .consent, available.target.isCurrent else { return }
        requestingAutomation = true
        let requested = generation
        let context = playback?.commandContext
        let cancellation = DispatchWorkItem {}
        automationConsentCancellation = cancellation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if !cancellation.isCancelled, available.target.isCurrent {
                _ = AppleScriptRunner.consentToAutomate(bundleID: available.target.bundleIdentifier)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.requestingAutomation = false
                guard !cancellation.isCancelled, self.generation == requested, self.playback?.commandContext == context,
                      self.automationTarget == available.target else { return }
                self.refreshAutomation()
            }
        }
    }

    private func beginAutomation(_ command: Command, playback: NotchPlayback) -> Bool {
        guard canPerform(command), let context = playback.commandContext,
              let available = automationAvailability, available.target.isCurrent else { return false }
        let action = AutomationAction(command: command, playback: playback, availability: available)
        automationAction = action
        awaitingAutomationValidation = true
        automationCancellation = DispatchWorkItem {}
        commandPending = true
        commandFailed = false
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.automationAction?.id == action.id else { return }
            self.cancelAutomationAction()
            self.commandFailed = true
        }
        automationTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        guard send(.validate(action.id, context)) else {
            cancelAutomationAction(); commandFailed = true; return false
        }
        return true
    }

    private func receiveValidation(_ reply: [String: Any]) {
        guard awaitingAutomationValidation, let action = automationAction,
              reply["validationRequest"] as? String == action.id.uuidString else { return }
        awaitingAutomationValidation = false
        guard reply["validationOK"] as? Bool == true, playback?.commandContext == action.playback.commandContext else {
            cancelAutomationAction(); commandFailed = true; return
        }
        automationTimeout?.cancel(); automationTimeout = nil
        let cancellation = automationCancellation
        let validatedAt = ProcessInfo.processInfo.systemUptime
        queue.async { [weak self] in
            let succeeded = NotchMusicAutomation.send(action.command, playback: action.playback,
                availability: action.availability, cancellation: cancellation, validatedAt: validatedAt)
            DispatchQueue.main.async {
                guard let self, !cancellation.isCancelled, self.automationAction?.id == action.id else { return }
                self.cancelAutomationAction()
                self.commandFailed = !succeeded
                if !succeeded { self.refreshAutomation() }
            }
        }
    }

    private func cancelAutomationAction() {
        automationCancellation.cancel()
        automationTimeout?.cancel(); automationTimeout = nil
        automationAction = nil
        awaitingAutomationValidation = false
        commandPending = false
    }

}

/// Pipe callbacks may split a UTF-8 character or join several replies. Parsing
/// stays serial and bounded before any metadata reaches the main thread.
private final class NotchMusicPipeReader {
    private let queue = DispatchQueue(label: "com.vorssaint.notch-music-reader", qos: .utility)
    private var buffer = Data()
    private let receive: (Data) -> Void
    init(receive: @escaping (Data) -> Void) { self.receive = receive }

    func append(_ data: Data) {
        // Backpressure keeps native metadata bursts from queuing unbounded
        // buffers. The pipe invokes this off-main and delivery never waits on UI.
        queue.sync {
            self.buffer.append(data)
            if self.buffer.count > RadialNowPlayingSupport.maximumAdapterReplyBytes {
                self.buffer.removeAll(keepingCapacity: false)
                return
            }
            while let end = self.buffer.firstIndex(of: 0x0A) {
                let line = Data(self.buffer[..<end])
                self.buffer.removeSubrange(...end)
                self.receive(line)
            }
        }
    }
}

/// Strictly bounded HTTPS image fetcher that rejects redirects and aborts mid-stream
/// if the response exceeds `maxBytes`, preventing SSRF and unbounded memory buffering.
private final class BoundedArtworkFetch: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private let url: URL
    private let maxBytes: Int
    private let onComplete: (Data?) -> Void
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer = Data()
    private var exceeded = false
    private var finished = false

    init(url: URL, maxBytes: Int, onComplete: @escaping (Data?) -> Void) {
        self.url = url
        self.maxBytes = maxBytes
        self.onComplete = onComplete
    }

    func begin() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        cfg.timeoutIntervalForResource = 8.0
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        var req = URLRequest(url: url, timeoutInterval: 6.0)
        req.httpShouldHandleCookies = false
        let t = s.dataTask(with: req)
        lock.lock()
        guard !finished else {
            lock.unlock()
            s.invalidateAndCancel()
            return
        }
        session = s
        task = t
        lock.unlock()
        t.resume()
    }

    func cancel() {
        lock.lock()
        finished = true
        let t = task
        let s = session
        task = nil
        session = nil
        buffer.removeAll(keepingCapacity: false)
        lock.unlock()
        t?.cancel()
        s?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Refuse redirects so allowlisted CDN hosts cannot redirect to private/internal targets.
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              response.expectedContentLength <= Int64(maxBytes) else {
            lock.lock()
            exceeded = true
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if finished || exceeded {
            lock.unlock()
            return
        }
        if buffer.count + data.count > maxBytes {
            exceeded = true
            buffer.removeAll(keepingCapacity: false)
            lock.unlock()
            dataTask.cancel()
            return
        }
        buffer.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let shouldFire = !finished
        finished = true
        let resultData: Data? = (error == nil && !exceeded && !buffer.isEmpty) ? buffer : nil
        let s = self.session
        self.session = nil
        self.task = nil
        buffer.removeAll(keepingCapacity: false)
        lock.unlock()
        s?.finishTasksAndInvalidate()
        if shouldFire {
            onComplete(resultData)
        }
    }
}
