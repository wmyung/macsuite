// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Single audio ownership coordinator ensuring built-in MacSuite audio players
/// (World Radio and AI YouTube Playlist Player) never play over each other.
final class MacSuiteAudioCoordinator {
    static let shared = MacSuiteAudioCoordinator()

    enum Owner: String, Equatable {
        case worldRadio
        case aiPlaylist
        case winampPlayer
    }

    private let lock = NSLock()
    private var activeOwner: Owner?
    private var stopHandlers: [Owner: () -> Void] = [:]

    private init() {}

    func register(owner: Owner, onStop: @escaping () -> Void) {
        lock.lock()
        stopHandlers[owner] = onStop
        lock.unlock()
    }

    /// Claims active audio playback for `owner` and stops any other currently active MacSuite player.
    func claimPlayback(for owner: Owner) {
        let handlersToStop: [() -> Void]
        lock.lock()
        activeOwner = owner
        handlersToStop = stopHandlers
            .filter { $0.key != owner }
            .map(\.value)
        lock.unlock()

        for stop in handlersToStop {
            if Thread.isMainThread {
                stop()
            } else {
                DispatchQueue.main.async { stop() }
            }
        }
    }

    func releasePlayback(for owner: Owner) {
        lock.lock()
        if activeOwner == owner {
            activeOwner = nil
        }
        lock.unlock()
    }

    func isActiveOwner(_ owner: Owner) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeOwner == owner
    }
}
