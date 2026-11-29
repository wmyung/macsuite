// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation

/// Reason an automatic memory-reclamation pass was triggered.
enum IdleMemoryReclaimTrigger: Equatable {
    case idleSweep(now: TimeInterval)
    case systemSleep
    case memoryPressure(critical: Bool)

    var logTag: String {
        switch self {
        case .idleSweep: return "idle_sweep"
        case .systemSleep: return "will_sleep"
        case .memoryPressure(let critical): return critical ? "pressure_critical" : "pressure_warning"
        }
    }
}

/// Central low-overhead coordinator that automatically sheds idle RAM caches and
/// persistent worker processes (AI voice worker, window thumbnail cache, clipboard
/// image thumbnails, wallpaper thumbnails) when features are idle, on system sleep,
/// or under macOS memory pressure.
///
/// Services register themselves lazily only after they come to life or allocate
/// memory, so unused features are never instantiated by this coordinator.
final class IdleMemoryReclaimCoordinator {
    static let shared = IdleMemoryReclaimCoordinator()

    typealias ReclaimHandler = (IdleMemoryReclaimTrigger) -> Bool

    private let lock = NSLock()
    private var handlers: [String: ReclaimHandler] = [:]
    private var started = false
    private var pressureSource: DispatchSourceMemoryPressure?
    private var sleepObserver: NSObjectProtocol?
    private var sweepTimer: Timer?

    private init() {}

    func register(key: String, handler: @escaping ReclaimHandler) {
        lock.lock()
        handlers[key] = handler
        lock.unlock()
    }

    func unregister(key: String) {
        lock.lock()
        handlers.removeValue(forKey: key)
        lock.unlock()
    }

    func start() {
        assert(Thread.isMainThread)
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let isCritical = source.data.contains(.critical)
            self.trigger(.memoryPressure(critical: isCritical))
        }
        source.resume()
        pressureSource = source

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.trigger(.systemSleep)
        }

        let timer = Timer(
            timeInterval: IdleMemoryReclaimPolicy.periodicSweepIntervalSeconds,
            repeats: true
        ) { [weak self] _ in
            self?.trigger(.idleSweep(now: ProcessInfo.processInfo.systemUptime))
        }
        timer.tolerance = IdleMemoryReclaimPolicy.periodicSweepToleranceSeconds
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer
    }

    func stop() {
        assert(Thread.isMainThread)
        lock.lock()
        started = false
        lock.unlock()

        pressureSource?.cancel()
        pressureSource = nil
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        sweepTimer?.invalidate()
        sweepTimer = nil
    }

    func trigger(_ reason: IdleMemoryReclaimTrigger) {
        assert(Thread.isMainThread)
        lock.lock()
        let snapshot = handlers
        lock.unlock()

        var reclaimedKeys: [String] = []
        for (key, handler) in snapshot.sorted(by: { $0.key < $1.key }) {
            if handler(reason) {
                reclaimedKeys.append(key)
            }
        }

        if !reclaimedKeys.isEmpty {
            AppLifecycleMonitor.shared.record(
                "memory_reclaim",
                detail: "trigger=\(reason.logTag) reclaimed=\(reclaimedKeys.joined(separator: ","))"
            )
        }
    }
}
