// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// How aggressively Apple Music / iTunes launches are intercepted.
enum MusicBlockMode: String, CaseIterable, Identifiable {
    /// Blocks every launch of Apple Music / iTunes (including Bluetooth earphones
    /// and AVRCP play commands) unless temporarily paused. Needs no Accessibility.
    case alwaysBlock
    /// Blocks launches only right after an observed keyboard media key press.
    case mediaKeysOnly

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> MusicBlockMode {
        guard let raw, let mode = MusicBlockMode(rawValue: raw) else { return .alwaysBlock }
        return mode
    }
}

/// Pure rules for music-app launch blocking across both always-block (noTunes)
/// and media-key-only modes.
enum MusicLaunchSupport {
    static let systemDefinedEventTypeRawValue: UInt32 = 14
    static let auxiliaryControlButtonsSubtype = 8
    static let keyDownState = 10
    /// Launch Services needs a moment after the key to start the app.
    static let launchArmWindow: TimeInterval = 2.0
    /// Rate limit for replacement app opens in always-block mode so Bluetooth
    /// reconnect loops never spawn repeated app launches.
    static let alwaysBlockReplacementCooldown: TimeInterval = 2.5
    static let mediaKeyReplacementCooldown: TimeInterval = 1.0
    static let forceTerminateFollowUpDelay: TimeInterval = 0.25
    static let playPauseKeyCode: UInt16 = 16
    static let nextTrackKeyCode: UInt16 = 17
    static let previousTrackKeyCode: UInt16 = 18
    static let fastForwardKeyCode: UInt16 = 19
    static let rewindKeyCode: UInt16 = 20

    static let musicLaunchKeyCodes: Set<UInt16> = [
        playPauseKeyCode, nextTrackKeyCode, previousTrackKeyCode,
        fastForwardKeyCode, rewindKeyCode
    ]

    /// A player opened in place of the music app gets this long to finish
    /// launching, then this long to settle before it is asked to play.
    static let replacementLaunchTimeout: TimeInterval = 15
    static let replacementSettleDelay: TimeInterval = 1
    static let playbackAttempts = 3

    /// True for the key-down of a media key that would otherwise open the
    /// music app. Releases, auto-repeat and volume or brightness keys do not
    /// count, so those never arm the blocker.
    static func isMusicLaunchTrigger(subtype: Int, data1: Int) -> Bool {
        guard subtype == auxiliaryControlButtonsSubtype else { return false }
        let raw = UInt32(truncatingIfNeeded: data1)
        let state = Int((raw >> 8) & 0xFF)
        guard state == keyDownState, (raw & 0x1) == 0 else { return false }
        return musicLaunchKeyCodes.contains(keyCode(data1: data1))
    }

    static func keyCode(data1: Int) -> UInt16 {
        UInt16((UInt32(truncatingIfNeeded: data1) >> 16) & 0xFFFF)
    }

    /// procNotFound and connectionInvalid: the player was not listening yet,
    /// so the command never arrived and asking again cannot play twice. Any
    /// other failure, a timeout included, may follow delivery.
    static func playbackNeverArrived(_ status: Int) -> Bool {
        status == -600 || status == -609
    }

    /// A newer click or key press takes precedence over a media key. Invalid
    /// or expired evidence always leaves the launch alone. An infinite gesture
    /// age means the session has never seen one, and still needs a real key.
    static func shouldBlockLaunch(now: TimeInterval,
                                  lastTriggerAt: TimeInterval?,
                                  secondsSinceUserGesture: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, let lastTriggerAt,
              lastTriggerAt.isFinite, lastTriggerAt >= 0,
              !secondsSinceUserGesture.isNaN, secondsSinceUserGesture >= 0 else { return false }
        let elapsed = now - lastTriggerAt
        return (0...launchArmWindow).contains(elapsed) && secondsSinceUserGesture > elapsed
    }

    static func shouldBlockAlways(paused: Bool) -> Bool {
        !paused
    }

    static func shouldOpenReplacement(now: TimeInterval,
                                      lastReplacementAt: TimeInterval,
                                      cooldown: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, cooldown >= 0 else { return false }
        guard lastReplacementAt.isFinite, lastReplacementAt > 0 else { return true }
        return now - lastReplacementAt > cooldown
    }
}
