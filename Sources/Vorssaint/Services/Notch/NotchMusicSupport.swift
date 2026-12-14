// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A colour taken from the cover art, deepened so it reads as a halo over the
/// notch's black base. Artwork with no real colour of its own returns nothing,
/// which keeps a grey smudge from appearing behind neutral covers.
struct NotchArtworkTint: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    static func from(red: Double, green: Double, blue: Double) -> NotchArtworkTint? {
        let channels = [red, green, blue]
        guard channels.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }),
              let highest = channels.max(), let lowest = channels.min(),
              highest > 0.05 else { return nil }
        let range = highest - lowest
        guard range / highest >= 0.12 else { return nil }
        // Stretch the channels onto a fixed range so every cover glows with the
        // same strength instead of following its own exposure.
        let stretched = channels.map { min(1, max(0, ($0 - lowest) / range * 0.86 + 0.06)) }
        return NotchArtworkTint(red: stretched[0], green: stretched[1], blue: stretched[2])
    }
}

struct NotchPlayback: Equatable {
    /// How long a song stays shown after a reading finds nothing playing,
    /// which a player moving on to its next song can report for a moment.
    static let gapGracePeriod: TimeInterval = 1.5

    let track: RadialNowPlayingSnapshot
    let isPlaying: Bool
    let elapsed: TimeInterval
    let duration: TimeInterval
    let rate: Double
    let sampledAt: Date
    let canSeek: Bool
    var hasPosition: Bool = true
    var itemIdentifier: String? = nil
    var commandContext: NotchPlaybackContext? = nil
    var canSendCommandsDirectly = false
    /// Nil when the player's commands could not be read.
    var canSkipNext: Bool? = nil
    var canSkipPrevious: Bool? = nil

    /// The same recording from the same player. Readings without a name
    /// share no recording, so only their player tells them apart.
    static func sameRecording(_ first: NotchPlayback?, _ second: NotchPlayback?) -> Bool {
        first?.commandContext == second?.commandContext && first?.track.appPID == second?.track.appPID
    }

    func position(at date: Date) -> TimeInterval {
        min(duration, max(0, elapsed + (isPlaying ? max(0, date.timeIntervalSince(sampledAt)) * rate : 0)))
    }

    func seekPosition(_ proposed: Double, allowed: Bool? = nil) -> Double? {
        guard allowed ?? canSeek, duration > 0, proposed.isFinite else { return nil }
        return min(duration, max(0, proposed))
    }

    static func decode(_ data: Data, now: Date = Date(), previousArtwork: Data? = nil,
                       commandContext: NotchPlaybackContext? = nil,
                       canSendCommandsDirectly: Bool = false) -> NotchPlayback? {
        guard let reply = RadialNowPlayingSupport.adapterReply(from: data) else { return nil }
        var info = reply.info
        if info["artworkUnchanged"] as? Bool == true {
            info[RadialNowPlayingSupport.artworkDataKey] = previousArtwork
        }
        guard let track = RadialNowPlayingSupport.snapshot(
                info: info, isPlaying: true,
                appBundleIdentifier: reply.displayID, appPID: reply.pid) else { return nil }
        func seconds(_ key: String) -> Double {
            guard let value = (reply.info[key] as? NSNumber)?.doubleValue,
                  value.isFinite, value >= 0 else { return 0 }
            return min(value, 7 * 24 * 60 * 60)
        }
        let rawRate = (reply.info[RadialNowPlayingSupport.playbackRateKey] as? NSNumber)?.doubleValue
        let rate: Double
        if let rawRate, rawRate.isFinite { rate = min(16, max(0, rawRate)) }
        else { rate = 1 }
        return NotchPlayback(track: track,
                             isPlaying: RadialNowPlayingSupport.playbackIsActive(
                                remoteIsPlaying: reply.isPlaying, info: reply.info),
                             elapsed: seconds("kMRMediaRemoteNowPlayingInfoElapsedTime"),
                             duration: seconds("kMRMediaRemoteNowPlayingInfoDuration"),
                             rate: rate, sampledAt: now,
                             canSeek: reply.info["canSeek"] as? Bool == true,
                             hasPosition: (reply.info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)
                                .map { $0.doubleValue.isFinite && $0.doubleValue >= 0 } == true,
                             itemIdentifier: reply.info["itemIdentifier"] as? String,
                             commandContext: commandContext?.pid == track.appPID ? commandContext : nil,
                             canSendCommandsDirectly: canSendCommandsDirectly,
                             canSkipNext: reply.info["canSkipNext"] as? Bool,
                             canSkipPrevious: reply.info["canSkipPrevious"] as? Bool)
    }
}

/// Keeps one decoded cover in memory. Metadata-only updates of the same song
/// retain it; a new song gets a short grace period while its artwork arrives.
/// The deadline never moves with repeated missing-artwork replies.
/// A player can report a new song before replacing the old cover. The same
/// bytes on a new song stay visible, but become its own cover only if no
/// missing-artwork reply follows within that song's grace period.
struct NotchArtworkCache<Artwork> {
    static var transitionDuration: TimeInterval { 1.5 }
    private struct Identity: Equatable {
        let pid: Int32?
        let bundle: String?
        let item: String?
        let title: String?
        let artist: String?
        let album: String?

        init(_ playback: NotchPlayback) {
            pid = playback.track.appPID
            bundle = playback.track.appBundleIdentifier
            item = playback.itemIdentifier
            title = playback.track.title
            artist = playback.track.artist
            album = playback.track.album
        }
    }

    private var identity: Identity?
    private var artworkData: Data?
    private var inheritedUntil: Date?
    private(set) var artwork: Artwork?
    private(set) var expiresAt: Date?

    mutating func update(_ incoming: Artwork?, for playback: NotchPlayback?, now: Date = Date()) {
        guard let playback else { self = Self(); return }
        let next = Identity(playback)
        if identity?.pid != next.pid || identity?.bundle != next.bundle { self = Self() }
        if identity != next || inheritedUntil.map({ now >= $0 }) == true { inheritedUntil = nil }
        if let incoming {
            if artworkData == nil || playback.track.artworkData != artworkData {
                inheritedUntil = nil
            } else if identity != next {
                inheritedUntil = now.addingTimeInterval(Self.transitionDuration)
            }
            artwork = incoming
            identity = next
            artworkData = playback.track.artworkData
            expiresAt = nil
        } else if identity == next, inheritedUntil == nil {
            expiresAt = nil
        } else if artwork != nil {
            if expiresAt == nil { expiresAt = inheritedUntil ?? now.addingTimeInterval(Self.transitionDuration) }
            expire(at: now)
        }
    }

    mutating func expire(at now: Date = Date()) {
        guard let expiresAt, now >= expiresAt else { return }
        self = Self()
    }
}

/// Tells a new song from the updates a playing one keeps sending. A player
/// reports its song again for every pause, seek and cover, can fill in the
/// artist a moment after the title, and a reader that starts or changes source
/// first reports what was already on; none of that is a new song. Each player
/// keeps its own song, so another one standing in between tracks changes
/// nothing, and a song counts once it plays: some players report the next one
/// paused for a moment before it starts.
struct NotchTrackChange {
    private struct Song {
        let title: String
        let artist: String?

        /// A reading without the artist still names the same song.
        func matches(_ other: Song) -> Bool {
            title == other.title && (artist == nil || other.artist == nil || artist == other.artist)
        }
    }

    private var songs: [String: Song] = [:]

    /// Whether `playback` is a player moving on to another song. `first` marks
    /// the first reading since the reader started or changed source, which
    /// only sets where each player is.
    mutating func isNewSong(_ playback: NotchPlayback?, first: Bool) -> Bool {
        guard let playback, let player = Self.player(of: playback), let song = Self.song(of: playback) else { return false }
        guard !first else { songs[player] = song; return false }
        guard playback.isPlaying else { return false }
        guard let previous = songs.updateValue(song, forKey: player) else { return false }
        return !previous.matches(song)
    }

    /// Whether `next`, read after `current`, can be a player between songs:
    /// nothing playing, or a song that is not playing and is not the one that
    /// played, such as another player's paused song standing in or the next
    /// song reported before it starts. The same song paused is a pause. So is
    /// another player's song while the player that played still lists a song
    /// in `sources`, since that player was paused and automatic playback moved
    /// to the other.
    static func isBetweenSongs(_ next: NotchPlayback?, after current: NotchPlayback,
                               sources: [NotchPlaybackSource] = []) -> Bool {
        guard let next else { return true }
        guard current.isPlaying, !next.isPlaying else { return false }
        guard let player = Self.player(of: next), player == Self.player(of: current) else {
            return !sources.contains { $0.pid == current.track.appPID && $0.hasTrack }
        }
        guard let song = Self.song(of: next), let played = Self.song(of: current) else { return true }
        return !song.matches(played)
    }

    mutating func reset() { songs = [:] }

    private static func player(of playback: NotchPlayback) -> String? {
        playback.track.appBundleIdentifier ?? playback.track.appPID.map(String.init)
    }

    private static func song(of playback: NotchPlayback) -> Song? {
        cleaned(playback.track.title).map { Song(title: $0, artist: cleaned(playback.track.artist)) }
    }

    private static func cleaned(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

/// Playback snapshot reported directly by MacSuite's own built-in audio engines
/// (AI Playlist DJ, World Radio, MacAmp/Winamp) so Dynamic Island displays and
/// controls all in-app audio without depending on MediaRemote or Automation access.
struct MacSuiteInternalPlayback: Equatable {
    let ownerID: String
    let itemIdentifier: String
    let title: String
    let artist: String?
    let album: String?
    let isPlaying: Bool
    let elapsed: TimeInterval
    let duration: TimeInterval
    let sampledAt: Date
    let canSeek: Bool
    let canSkipNext: Bool
    let canSkipPrevious: Bool
    let artworkURLString: String?
    let artworkData: Data?
    let displayName: String
}

/// Interactive command handlers bound to the currently active in-app audio engine.
struct MacSuiteInternalPlaybackActions {
    let onTogglePlayPause: () -> Void
    let onNext: (() -> Void)?
    let onPrevious: (() -> Void)?
    let onSeek: ((Double) -> Void)?
    let onOpenPlayer: (() -> Void)?

    init(
        onTogglePlayPause: @escaping () -> Void,
        onNext: (() -> Void)? = nil,
        onPrevious: (() -> Void)? = nil,
        onSeek: ((Double) -> Void)? = nil,
        onOpenPlayer: (() -> Void)? = nil
    ) {
        self.onTogglePlayPause = onTogglePlayPause
        self.onNext = onNext
        self.onPrevious = onPrevious
        self.onSeek = onSeek
        self.onOpenPlayer = onOpenPlayer
    }
}

/// Per-app exclusion list for Dynamic Island: apps listed here have their
/// media playback state, notifications, clipboard toasts, and preferred-player
/// launches kept out of Dynamic Island.
enum NotchExcludedApps {
    static func excludedBundleIDs(in defaults: UserDefaults = .standard) -> Set<String> {
        let raw = defaults.stringArray(forKey: DefaultsKey.notchExcludedApps) ?? []
        let sanitized = Defaults.sanitizedBundleIdentifierList(raw)
        return Set(sanitized.map { $0.lowercased() })
    }

    static func isExcluded(bundleIdentifier: String?, in excluded: Set<String>) -> Bool {
        guard !excluded.isEmpty,
              let normalized = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return false
        }
        return excluded.contains(normalized)
    }

    static func isExcluded(bundleIdentifier: String?, defaults: UserDefaults = .standard) -> Bool {
        isExcluded(bundleIdentifier: bundleIdentifier, in: excludedBundleIDs(in: defaults))
    }

    static func isNotificationExcluded(
        bundleIdentifier: String?,
        appName: String?,
        excludedBundleIDs: Set<String>,
        excludedAppNames: Set<String>
    ) -> Bool {
        if isExcluded(bundleIdentifier: bundleIdentifier, in: excludedBundleIDs) {
            return true
        }
        guard !excludedAppNames.isEmpty,
              let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !name.isEmpty else {
            return false
        }
        return excludedAppNames.contains(name)
    }
}

/// Pure, testable reconciliation policy merging MacSuite's built-in audio players
/// with external macOS MediaRemote players in Dynamic Island.
enum NotchInternalPlaybackMerge {
    static let maximumArtworkBytes = 2 * 1024 * 1024
    private static let allowedArtworkHosts: Set<String> = [
        "i.ytimg.com",
        "i1.ytimg.com",
        "i2.ytimg.com",
        "i3.ytimg.com",
        "i4.ytimg.com",
        "img.youtube.com",
        "lh3.googleusercontent.com",
        "yt3.ggpht.com",
        "yt3.googleusercontent.com",
    ]

    /// Allows only HTTPS thumbnail fetches from verified public YouTube image CDNs
    /// so external metadata can never trigger SSRF to private/loopback hosts.
    static func isSafeArtworkURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              allowedArtworkHosts.contains(host) else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        return true
    }

    struct Resolution: Equatable {
        let useInternal: Bool
        let sources: [NotchPlaybackSource]
        let effectiveExternalPlayback: NotchPlayback?
        let externalWasExcluded: Bool
    }

    static func resolve(
        internalPlayback: MacSuiteInternalPlayback?,
        externalPlayback: NotchPlayback?,
        externalSources: [NotchPlaybackSource],
        chosenSource: NotchPlaybackSource.Selection?,
        ownPID: Int32,
        ownBundleIdentifier: String,
        excludedBundleIDs: Set<String> = []
    ) -> Resolution {
        let ownExcluded = NotchExcludedApps.isExcluded(bundleIdentifier: ownBundleIdentifier, in: excludedBundleIDs)
        let allowedInternal: MacSuiteInternalPlayback? = ownExcluded ? nil : internalPlayback

        let extExcluded = NotchExcludedApps.isExcluded(
            bundleIdentifier: externalPlayback?.track.appBundleIdentifier,
            in: excludedBundleIDs
        )
        let effectiveExternal: NotchPlayback? = extExcluded ? nil : externalPlayback

        var merged = externalSources.filter { entry in
            guard !NotchExcludedApps.isExcluded(bundleIdentifier: entry.bundleIdentifier, in: excludedBundleIDs) else {
                return false
            }
            return allowedInternal == nil || entry.pid != ownPID
        }
        if let allowedInternal {
            let ownSource = NotchPlaybackSource(
                pid: ownPID,
                bundleIdentifier: ownBundleIdentifier,
                isMusicApp: true,
                isPlaying: allowedInternal.isPlaying,
                hasTrack: true,
                displayName: allowedInternal.displayName
            )
            merged.append(ownSource)
        }
        merged.sort { $0.pid < $1.pid }

        guard let allowedInternal else {
            return Resolution(
                useInternal: false,
                sources: merged,
                effectiveExternalPlayback: effectiveExternal,
                externalWasExcluded: extExcluded
            )
        }

        if let chosenSource,
           !NotchExcludedApps.isExcluded(bundleIdentifier: chosenSource.bundleIdentifier, in: excludedBundleIDs) {
            if chosenSource.pid == ownPID {
                return Resolution(
                    useInternal: true,
                    sources: merged,
                    effectiveExternalPlayback: effectiveExternal,
                    externalWasExcluded: extExcluded
                )
            }
            if let effectiveExternal, effectiveExternal.track.appPID == chosenSource.pid {
                return Resolution(
                    useInternal: false,
                    sources: merged,
                    effectiveExternalPlayback: effectiveExternal,
                    externalWasExcluded: extExcluded
                )
            }
        }

        if allowedInternal.isPlaying {
            return Resolution(
                useInternal: true,
                sources: merged,
                effectiveExternalPlayback: effectiveExternal,
                externalWasExcluded: extExcluded
            )
        }

        // Internal player is paused: yield only if an external non-excluded player is actively playing.
        if let effectiveExternal, effectiveExternal.isPlaying, effectiveExternal.track.appPID != ownPID {
            return Resolution(
                useInternal: false,
                sources: merged,
                effectiveExternalPlayback: effectiveExternal,
                externalWasExcluded: extExcluded
            )
        }
        return Resolution(
            useInternal: true,
            sources: merged,
            effectiveExternalPlayback: effectiveExternal,
            externalWasExcluded: extExcluded
        )
    }

    static func makeNotchPlayback(
        from state: MacSuiteInternalPlayback,
        ownPID: Int32,
        ownBundleIdentifier: String,
        revision: UUID,
        artworkDataOverride: Data? = nil
    ) -> NotchPlayback {
        let track = RadialNowPlayingSnapshot(
            title: state.title,
            artist: state.artist,
            album: state.album,
            artworkData: artworkDataOverride ?? state.artworkData,
            appBundleIdentifier: ownBundleIdentifier,
            appPID: ownPID
        )
        let clampedDuration = (state.duration.isFinite && state.duration > 0) ? state.duration : 0
        let clampedElapsed = (state.elapsed.isFinite && state.elapsed >= 0)
            ? (clampedDuration > 0 ? min(clampedDuration, state.elapsed) : state.elapsed)
            : 0
        return NotchPlayback(
            track: track,
            isPlaying: state.isPlaying,
            elapsed: clampedElapsed,
            duration: clampedDuration,
            rate: state.isPlaying ? 1.0 : 0.0,
            sampledAt: state.sampledAt,
            canSeek: state.canSeek && clampedDuration > 0,
            hasPosition: clampedDuration > 0,
            itemIdentifier: state.itemIdentifier,
            commandContext: NotchPlaybackContext(pid: ownPID, revision: revision),
            canSendCommandsDirectly: true,
            canSkipNext: state.canSkipNext,
            canSkipPrevious: state.canSkipPrevious
        )
    }
}
