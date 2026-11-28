// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Darwin
import Foundation
import os.log

/// Lightweight persistent lifecycle breadcrumb logger (`O_APPEND` POSIX writes)
/// that records sleep/wake transitions, periodic memory-footprint heartbeats,
/// and termination reasons so any unexpected exit on a MacBook leaves an exact
/// diagnostic trail even when macOS produces no `.ips` crash report.
final class AppLifecycleMonitor {
    static let shared = AppLifecycleMonitor()

    private static let osLog = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite",
        category: "lifecycle"
    )
    private static let heartbeatInterval: TimeInterval = 300
    private static let heartbeatTolerance: TimeInterval = 30

    private let ioLock = NSLock()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var heartbeatTimer: Timer?
    private var started = false
    private(set) var previousRunWasUnclean = false
    private(set) var previousLastEvent: String?

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private init() {}

    var supportDirectoryURL: URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return base.appendingPathComponent(bundleID, isDirectory: true)
    }

    var logFileURL: URL? {
        supportDirectoryURL?.appendingPathComponent("lifecycle.log", isDirectory: false)
    }

    var keepAliveRestartLogURL: URL? {
        supportDirectoryURL?.appendingPathComponent("keepalive-restarts.log", isDirectory: false)
    }

    func start() {
        guard !started else { return }
        started = true

        if let url = logFileURL {
            ioLock.lock()
            withCrossProcessLockLocked(in: url.deletingLastPathComponent()) {
                if let existing = try? String(contentsOf: url, encoding: .utf8) {
                    previousRunWasUnclean = LifecycleLogSupport.previousRunWasUnclean(in: existing)
                    previousLastEvent = LifecycleLogSupport.lastEventSummary(in: existing)
                    trimLogIfNeededLocked(at: url, currentContent: existing)
                }
            }
            ioLock.unlock()
        }

        let bundlePath = Bundle.main.bundlePath
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
        let immutable = UpdateInstallerSupport.runsFromImmutableLocation(
            appPath: bundlePath,
            volumeIsReadOnly: Self.volumeIsReadOnly
        )
        let footMB = Self.physicalFootprintMB()
        var detail = "pid=\(getpid()) ver=\(AppInfo.version) build=\(build) immutable=\(immutable) prev_unclean=\(previousRunWasUnclean) foot_mb=\(footMB) bundle=\(Self.sanitizedLogField(bundlePath))"
        if previousRunWasUnclean, let prev = previousLastEvent {
            detail += " prev_event=\(Self.sanitizedLogField(prev))"
        }
        record("launch", detail: detail)

        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("will_sleep", detail: "foot_mb=\(Self.physicalFootprintMB())")
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("did_wake", detail: "foot_mb=\(Self.physicalFootprintMB())")
                AppKeepAliveGuardian.shared.syncWithPreferences()
            },
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("screens_sleep")
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("screens_wake")
            },
            center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("session_resign")
            },
            center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.record("session_active")
            },
        ]

        let timer = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in
            self?.record("heartbeat", detail: "foot_mb=\(Self.physicalFootprintMB())")
        }
        timer.tolerance = Self.heartbeatTolerance
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    func stop() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        started = false
    }

    func record(_ event: String, detail: String = "") {
        Self.osLog.log("\(event, privacy: .public) \(detail, privacy: .public)")

        guard let url = logFileURL else { return }
        ioLock.lock()
        defer { ioLock.unlock() }
        let timestamp = Self.isoFormatter.string(from: Date())
        let line = detail.isEmpty ? "\(timestamp) \(event)\n" : "\(timestamp) \(event) \(detail)\n"
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        withCrossProcessLockLocked(in: dir) {
            appendLineLocked(line, to: url)
        }
    }

    private func withCrossProcessLockLocked(in directory: URL, _ body: () -> Void) {
        let lockPath = directory.appendingPathComponent(".lifecycle.lock", isDirectory: false).path
        let lockFD = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else {
            body()
            return
        }
        defer { Darwin.close(lockFD) }
        let locked = flock(lockFD, LOCK_EX) == 0
        defer { if locked { _ = flock(lockFD, LOCK_UN) } }
        body()
    }

    private func appendLineLocked(_ line: String, to url: URL) {
        let path = url.path
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        let bytes = Array(line.utf8)
        var written = 0
        while written < bytes.count {
            let n = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.write(fd, base.advanced(by: written), bytes.count - written)
            }
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                break
            }
            written += n
        }
        var st = stat()
        if fstat(fd, &st) == 0, st.st_size > Int64(LifecycleLogSupport.maxLogBytes * 2) {
            if let existing = try? String(contentsOf: url, encoding: .utf8) {
                trimLogIfNeededLocked(at: url, currentContent: existing)
            }
        }
    }

    private func trimLogIfNeededLocked(at url: URL, currentContent: String) {
        guard currentContent.utf8.count > LifecycleLogSupport.maxLogBytes else { return }
        let trimmed = LifecycleLogSupport.trimmedLogContent(
            currentContent,
            maxBytes: LifecycleLogSupport.maxLogBytes
        )
        try? trimmed.write(to: url, atomically: true, encoding: .utf8)
        _ = Darwin.chmod(url.path, 0o600)
    }

    static func volumeIsReadOnly(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path)
            .resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return values?.volumeIsReadOnly ?? true
    }

    static func physicalFootprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint / (1024 * 1024))
    }

    private static func sanitizedLogField(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

/// Detached `POSIX_SPAWN_SETSID` pipe guardian that keeps MacSuite running across
/// unexpected terminations (crashes, `SIGKILL`, etc.) during sleep/wake while
/// staying completely silent on clean quits, updates, uninstalls, logouts, and
/// shutdowns. Uses zero CPU while idle (blocked in kernel `read`).
final class AppKeepAliveGuardian {
    static let shared = AppKeepAliveGuardian()

    private static let maxUnexpectedGuardianRespawns = 5

    private let lock = NSLock()
    private var childPID: pid_t = 0
    private var writeFD: Int32 = -1
    private var exitSource: DispatchSourceProcess?
    private var respawnWork: DispatchWorkItem?
    private var unexpectedGuardianRespawns = 0

    private init() {}

    var isArmed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCurrentGuardianRunningLocked()
    }

    /// True only when our guardian child is genuinely alive (not exited/zombie).
    /// Unlike `kill(pid, 0)`, `waitpid(pid, ..., WNOHANG)` distinguishes an unreaped
    /// zombie from a running process and reaps an exited child immediately.
    private func isCurrentGuardianRunningLocked() -> Bool {
        guard writeFD >= 0, childPID > 0 else { return false }
        var status: Int32 = 0
        let waited = waitpid(childPID, &status, WNOHANG)
        if waited == 0 {
            return true
        }
        // Child exited (waited == childPID) or is already gone (ECHILD): clean up stale state.
        exitSource?.cancel()
        exitSource = nil
        Darwin.close(writeFD)
        writeFD = -1
        childPID = 0
        return false
    }

    func syncWithPreferences() {
        let enabled = UserDefaults.standard.bool(forKey: DefaultsKey.keepAliveOnUnexpectedExit)
        let bundlePath = Bundle.main.bundlePath
        let executablePath = Bundle.main.executablePath ?? ""
        let shouldArm = KeepAliveGuardianPolicy.shouldArmGuardian(
            enabled: enabled,
            isDeveloperBuild: AppInfo.isDeveloperBuild,
            bundlePath: bundlePath,
            executablePath: executablePath,
            volumeIsReadOnly: AppLifecycleMonitor.volumeIsReadOnly
        )
        if shouldArm {
            armIfNeeded(bundlePath: bundlePath, executablePath: executablePath)
        } else {
            disarmCleanly()
        }
    }

    private func armIfNeeded(bundlePath: String, executablePath: String) {
        lock.lock()
        if isCurrentGuardianRunningLocked() {
            lock.unlock()
            return
        }
        respawnWork?.cancel()
        respawnWork = nil

        guard let restartLogPath = AppLifecycleMonitor.shared.keepAliveRestartLogURL?.path,
              let lifecycleLogPath = AppLifecycleMonitor.shared.logFileURL?.path else {
            lock.unlock()
            return
        }
        let procName = (executablePath as NSString).lastPathComponent
        let script = KeepAliveGuardianPolicy.guardianScript()
        let args = [
            "-c",
            script,
            KeepAliveGuardianPolicy.processTag,
            bundlePath,
            executablePath,
            String(getpid()),
            restartLogPath,
            lifecycleLogPath,
            String(getuid()),
            procName,
        ]
        do {
            let spawned = try DetachedProcess.spawnWithStdinPipe("/bin/sh", args)
            childPID = spawned.pid
            writeFD = spawned.stdinWriteFD
            let source = DispatchSource.makeProcessSource(
                identifier: spawned.pid,
                eventMask: .exit,
                queue: .main
            )
            let watchedPID = spawned.pid
            source.setEventHandler { [weak self] in
                self?.handleGuardianExitedUnexpectedly(pid: watchedPID)
            }
            exitSource = source
            source.resume()
            lock.unlock()
            AppLifecycleMonitor.shared.record("keepalive_armed", detail: "guardian_pid=\(spawned.pid)")
        } catch {
            unexpectedGuardianRespawns += 1
            let attempt = unexpectedGuardianRespawns
            var retryWork: DispatchWorkItem?
            if attempt <= Self.maxUnexpectedGuardianRespawns {
                let work = DispatchWorkItem { [weak self] in
                    self?.syncWithPreferences()
                }
                respawnWork = work
                retryWork = work
            }
            lock.unlock()
            AppLifecycleMonitor.shared.record(
                "keepalive_arm_failed",
                detail: "attempt=\(attempt) error=\(error.localizedDescription)"
            )
            if let retryWork {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: retryWork)
            }
        }
    }

    private func handleGuardianExitedUnexpectedly(pid watchedPID: pid_t) {
        lock.lock()
        guard childPID == watchedPID else {
            lock.unlock()
            return
        }
        exitSource?.cancel()
        exitSource = nil
        if writeFD >= 0 {
            Darwin.close(writeFD)
            writeFD = -1
        }
        childPID = 0
        var status: Int32 = 0
        _ = waitpid(watchedPID, &status, WNOHANG)
        unexpectedGuardianRespawns += 1
        let attempt = unexpectedGuardianRespawns
        let canRespawn = attempt <= Self.maxUnexpectedGuardianRespawns
        respawnWork?.cancel()
        var scheduledWork: DispatchWorkItem?
        if canRespawn {
            let work = DispatchWorkItem { [weak self] in
                self?.syncWithPreferences()
            }
            respawnWork = work
            scheduledWork = work
        } else {
            respawnWork = nil
        }
        lock.unlock()

        AppLifecycleMonitor.shared.record(
            "keepalive_guardian_exited",
            detail: "guardian_pid=\(watchedPID) respawn_attempt=\(attempt)"
        )
        if let scheduledWork {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: scheduledWork)
        }
    }

    /// Signals the detached guardian to exit cleanly without relaunching MacSuite.
    /// Safe to call repeatedly from `applicationWillTerminate`, `SelfUninstall`,
    /// `bundleDeletionWatchdog`, or when the user disables the toggle.
    func disarmCleanly() {
        lock.lock()
        respawnWork?.cancel()
        respawnWork = nil
        exitSource?.cancel()
        exitSource = nil
        let fd = writeFD
        let pid = childPID
        writeFD = -1
        childPID = 0
        lock.unlock()

        if fd >= 0 {
            let msg = Array("clean\n".utf8)
            _ = msg.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.write(fd, base, msg.count)
            }
            Darwin.close(fd)
        }
        if pid > 0 {
            reapAsync(pid: pid, sendTermIfStuck: true)
        }
    }

    private func reapAsync(pid: pid_t, sendTermIfStuck: Bool) {
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            for _ in 0..<20 {
                let waited = waitpid(pid, &status, WNOHANG)
                if waited == pid || (waited == -1 && errno == ECHILD) {
                    return
                }
                usleep(100_000)
            }
            if sendTermIfStuck {
                _ = Darwin.kill(pid, SIGTERM)
                for _ in 0..<10 {
                    let waited = waitpid(pid, &status, WNOHANG)
                    if waited == pid || (waited == -1 && errno == ECHILD) {
                        return
                    }
                    usleep(100_000)
                }
            }
        }
    }
}
