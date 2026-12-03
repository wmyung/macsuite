// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreImage
import CryptoKit
import Darwin
import Foundation
import Network
import UniformTypeIdentifiers

struct TailscaleSharedFileItem: Identifiable, Equatable {
    let id: String // cryptographic token
    let displayName: String
    let sourcePath: String
    let servedPath: String
    let isTemporaryArchive: Bool
    let fileSize: UInt64
    let shareURL: URL
    let scope: TailscaleShareScope
    let createdAt: Date
    /// `nil` means unlimited duration (remains active until manually stopped or app exit).
    let expiresAt: Date?
    let oneTimeOnly: Bool
    var downloadCount: Int
    var inFlightDownloads: Int
    var consumed: Bool

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return Date() >= expiresAt
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(min(fileSize, UInt64(Int64.max))), countStyle: .file)
    }

    func remainingSummary(now: Date = Date(), korean: Bool) -> String {
        guard let expiresAt else {
            return korean ? "무제한 (수동 중지 전까지)" : "Unlimited (until stopped)"
        }
        let secs = max(0, Int(expiresAt.timeIntervalSince(now)))
        let d = secs / 86_400
        let h = (secs % 86_400) / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        if d > 0 {
            return korean ? "\(d)일 \(h)시간 남음" : "\(d)d \(h)h left"
        }
        if h > 0 {
            return korean ? "\(h)시간 \(m)분 남음" : "\(h)h \(m)m left"
        }
        if m > 0 {
            return korean ? "\(m)분 \(s)초 남음" : "\(m)m \(s)s left"
        }
        return korean ? "\(s)초 남음" : "\(s)s left"
    }
}

/// Pipe-based crash/kill cleanup guard that removes ONLY MacSuite's `/macsuite-share`
/// Tailscale Serve/Funnel mount if the app terminates unexpectedly while sharing.
private final class TailscaleShareMountGuard {
    private let process: Process
    private let input: FileHandle
    private let finished: DispatchSemaphore
    private var stopped = false

    init?(cliPath: String, scope: TailscaleShareScope, httpsPort: Int, mountPath: String) {
        let script = """
        IFS= read -r status
        if [ "$status" = "clean" ]; then exit 0; fi
        if [ -x "$1" ]; then
            "$1" "$2" "--https=$3" "--set-path=$4" off >/dev/null 2>&1 || true
        fi
        """
        let proc = Process()
        let pipe = Pipe()
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let sem = DispatchSemaphore(value: 0)
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [
            "-c", script, "sh",
            cliPath, scope.cliSubcommand, String(httpsPort), mountPath,
        ]
        proc.standardInput = pipe
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { _ in sem.signal() }

        do {
            try proc.run()
        } catch {
            try? pipe.fileHandleForWriting.close()
            return nil
        }
        self.process = proc
        self.input = pipe.fileHandleForWriting
        self.finished = sem
    }

    deinit {
        if !stopped {
            stop(alreadyUnmounted: false)
        }
    }

    func stop(alreadyUnmounted: Bool) {
        guard !stopped else { return }
        stopped = true
        if alreadyUnmounted {
            try? input.write(contentsOf: Data("clean\n".utf8))
        }
        try? input.close()
        let waitTime: TimeInterval = alreadyUnmounted ? 1.0 : 5.0
        if finished.wait(timeout: .now() + waitTime) != .success {
            process.terminate()
            if finished.wait(timeout: .now() + 0.5) != .success {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }
}

/// Pipe-based crash/kill cleanup guard that terminates our `cloudflared` child process
/// if MacSuite exits unexpectedly (e.g. SIGKILL) while a Quick Tunnel is active.
private final class CloudflaredProcessGuard {
    private let process: Process
    private let input: FileHandle
    private let finished: DispatchSemaphore
    private var stopped = false

    init?(targetPID: pid_t, expectedExec: String, configMarker: String) {
        let script = """
        IFS= read -r status
        if [ "$status" = "clean" ]; then exit 0; fi
        if kill -0 "$1" 2>/dev/null; then
            args=$(/bin/ps -ww -p "$1" -o args= 2>/dev/null || true)
            case "$args" in
                "$2 "*--config*"$3"*)
                    kill -TERM "$1" 2>/dev/null || true
                    ;;
            esac
        fi
        """
        let proc = Process()
        let pipe = Pipe()
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let sem = DispatchSemaphore(value: 0)
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script, "sh", String(targetPID), expectedExec, configMarker]
        proc.standardInput = pipe
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch {
            try? pipe.fileHandleForWriting.close()
            return nil
        }
        self.process = proc
        self.input = pipe.fileHandleForWriting
        self.finished = sem
    }

    deinit {
        if !stopped { stop(alreadyStopped: false) }
    }

    func stop(alreadyStopped: Bool) {
        guard !stopped else { return }
        stopped = true
        if alreadyStopped {
            try? input.write(contentsOf: Data("clean\n".utf8))
        }
        try? input.close()
        let waitTime: TimeInterval = alreadyStopped ? 0.8 : 2.5
        if finished.wait(timeout: .now() + waitTime) != .success {
            process.terminate()
        }
    }
}

/// Temporary file sharing over Cloudflare Quick Tunnel (public HTTPS, NO Tailscale required),
/// Tailscale Funnel (public HTTPS), Tailscale Serve (tailnet HTTPS), or Local Wi-Fi (LAN HTTP).
/// Serves only explicitly registered files with 128-bit random URLs, streaming chunked I/O,
/// strict one-time download enforcement, connection caps + read timeouts, link-preview bot protection,
/// and fail-closed non-destructive tunnel & mount cleanup.
final class TailscaleFileShareService: ObservableObject {
    static let shared = TailscaleFileShareService()

    private static let maxConcurrentConnections = 32
    private static let headerReadTimeoutSeconds: TimeInterval = 10.0
    private static let cliQueueKey = DispatchSpecificKey<Bool>()

    @Published private(set) var activeShares: [TailscaleSharedFileItem] = []
    @Published private(set) var isBusy = false
    @Published private(set) var busyStatusText: String?
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?
    @Published private(set) var funnelEnableURL: URL?
    @Published private(set) var lastFailedRequest: (url: URL, ttl: TailscaleShareTTL, oneTimeOnly: Bool)?
    @Published private(set) var activeMount: TailscaleShareMountRecord?
    @Published private(set) var cloudflaredPath: String?
    @Published private(set) var isInstallingCloudflared = false
    /// Files or folders pre-selected from Finder right-click (`MacSuite > Share File Link…`),
    /// waiting for the user to confirm share scope / TTL and start sharing.
    @Published private(set) var stagedShareURLs: [URL] = []

    private let serverQueue = DispatchQueue(label: "com.wmyung.macsuite.tailscale-share.server", qos: .userInitiated)
    private let cliQueue = DispatchQueue(label: "com.wmyung.macsuite.tailscale-share.cli", qos: .userInitiated)
    private let installLock = NSLock()
    private var installWaiters: [(String?) -> Void] = []
    private var installInProgress = false
    private var backgroundInstallAttempted = false
    private let stateLock = NSLock()
    private var shareTable: [String: TailscaleSharedFileItem] = [:]
    private var shareGeneration: UInt64 = 0
    private var activeConnections = 0

    // Owned exclusively by `cliQueue`:
    private var listener: NWListener?
    private var localPort: UInt16 = 0
    private var lanListener: NWListener?
    private var lanPort: UInt16 = 0
    private var mountedRecord: TailscaleShareMountRecord?
    private var mountedLocalPort: UInt16 = 0
    private var mountGuard: TailscaleShareMountGuard?
    private var cloudflaredProcess: Process?
    private var cloudflaredGuard: CloudflaredProcessGuard?
    private var cloudflaredLogPipe: Pipe?
    private var cloudflaredBaseURL: URL?
    private var cloudflaredTargetPort: UInt16 = 0
    private var cloudflaredEmptyConfigURL: URL?

    private var expiryTimer: Timer?

    private init() {
        cliQueue.setSpecific(key: Self.cliQueueKey, value: true)
        cloudflaredPath = Self.resolveCloudflaredPath()
    }

    func refreshBinaryAvailability() {
        let found = Self.resolveCloudflaredPath()
        DispatchQueue.main.async {
            self.cloudflaredPath = found
        }
    }

    static var managedCloudflaredURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("bin/cloudflared")
    }

    static func resolveCloudflaredPath() -> String? {
        let candidates = [
            managedCloudflaredURL.path,
            "/opt/homebrew/bin/cloudflared",
            "/usr/local/bin/cloudflared",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Triggers a one-time silent background install of the pinned, SHA-256-verified official
    /// `cloudflared` arm64 binary when Temporary File Share is enabled and no binary exists yet.
    func ensureCloudflaredAvailableInBackground() {
        guard AppFeature.tailscaleFileShare.isAvailable else { return }
        if let existing = Self.resolveCloudflaredPath() {
            DispatchQueue.main.async { self.cloudflaredPath = existing }
            return
        }
        installLock.lock()
        let alreadyTried = backgroundInstallAttempted
        backgroundInstallAttempted = true
        installLock.unlock()
        guard !alreadyTried else { return }
        installCloudflaredAsync(completion: nil)
    }

    /// Single-flight installer for official `cloudflared` (`darwin-arm64`) with pinned SHA-256 verification,
    /// tar-slip member checks, atomic rename, and post-verification quarantine cleanup.
    func installCloudflaredAsync(completion: ((String?) -> Void)? = nil) {
        if let existing = Self.resolveCloudflaredPath() {
            DispatchQueue.main.async {
                self.cloudflaredPath = existing
                completion?(existing)
            }
            return
        }

        installLock.lock()
        if let completion { installWaiters.append(completion) }
        if installInProgress {
            installLock.unlock()
            return
        }
        installInProgress = true
        installLock.unlock()

        DispatchQueue.main.async {
            self.isInstallingCloudflared = true
            if self.isBusy {
                self.busyStatusText = L10n.shared.language == .ko
                    ? "Cloudflare 공유 엔진(cloudflared) 자동 설치 중…"
                    : "Installing Cloudflare Quick Tunnel engine…"
            }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let installedPath = Self.downloadAndVerifyCloudflared()
            guard let self else { return }
            self.installLock.lock()
            let waiters = self.installWaiters
            self.installWaiters.removeAll()
            self.installInProgress = false
            self.installLock.unlock()

            DispatchQueue.main.async {
                self.isInstallingCloudflared = false
                if let installedPath {
                    self.cloudflaredPath = installedPath
                }
                for w in waiters { w(installedPath) }
            }
        }
    }

    private func installCloudflaredSync() -> String? {
        if let existing = Self.resolveCloudflaredPath() {
            return existing
        }
        let sem = DispatchSemaphore(value: 0)
        var resolved: String?
        installCloudflaredAsync { path in
            resolved = path
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 90.0)
        return resolved ?? Self.resolveCloudflaredPath()
    }

    private static func downloadAndVerifyCloudflared() -> String? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("macsuite-cf-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        guard (try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)) != nil else { return nil }

        let archiveURL = tempDir.appendingPathComponent("cloudflared.tgz")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 75
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let dlSem = DispatchSemaphore(value: 0)
        var dlOK = false
        session.downloadTask(with: TailscaleFileShareSupport.pinnedCloudflaredArm64URL) { localTemp, resp, err in
            defer { dlSem.signal() }
            guard err == nil,
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let localTemp else { return }
            do {
                if fm.fileExists(atPath: archiveURL.path) { try fm.removeItem(at: archiveURL) }
                try fm.moveItem(at: localTemp, to: archiveURL)
                dlOK = true
            } catch {}
        }.resume()
        guard dlSem.wait(timeout: .now() + 80.0) == .success, dlOK else { return nil }

        // Verify pinned SHA-256 digest before inspecting or extracting archive.
        guard let archiveData = try? Data(contentsOf: archiveURL, options: .mappedIfSafe) else { return nil }
        let digest = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        guard digest.caseInsensitiveCompare(TailscaleFileShareSupport.pinnedCloudflaredArm64SHA256) == .orderedSame else {
            return nil
        }

        // Validate tar members strictly (reject `..` or absolute paths) before extraction.
        let listRes = runProcessOutput(executable: "/usr/bin/tar", arguments: ["-tzf", archiveURL.path], timeout: 15.0)
        guard listRes.status == 0, let listData = listRes.stdout else { return nil }
        let members = String(decoding: listData, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        guard !members.isEmpty, members.allSatisfy(TailscaleFileShareSupport.isSafeTarMemberPath) else { return nil }

        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)
        guard (try? fm.createDirectory(at: extractDir, withIntermediateDirectories: true)) != nil else { return nil }
        guard runProcess(executable: "/usr/bin/tar", arguments: ["-xzf", archiveURL.path, "-C", extractDir.path], timeout: 25.0) else {
            return nil
        }

        let extractedBin = extractDir.appendingPathComponent("cloudflared")
        guard fm.fileExists(atPath: extractedBin.path) else { return nil }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: extractedBin.path)

        let targetURL = managedCloudflaredURL
        let binDir = targetURL.deletingLastPathComponent()
        guard (try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)) != nil else { return nil }

        let stagedURL = binDir.appendingPathComponent(".cloudflared-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: extractedBin, to: stagedURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedURL.path)
            _ = runProcess(executable: "/usr/bin/xattr", arguments: ["-d", "com.apple.quarantine", stagedURL.path], timeout: 3.0)
            if rename(stagedURL.path, targetURL.path) != 0 {
                try? fm.removeItem(at: stagedURL)
                return nil
            }
        } catch {
            try? fm.removeItem(at: stagedURL)
            return nil
        }

        guard fm.isExecutableFile(atPath: targetURL.path) else { return nil }
        return targetURL.path
    }

    /// Reads the process start epoch seconds via `proc_pidinfo(PROC_PIDTBSDINFO)` to defeat PID reuse.
    private static func processStartTimeSeconds(pid: pid_t) -> Int64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let res = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard res == size else { return nil }
        return Int64(info.pbi_start_tvsec)
    }

    /// Terminates any orphaned `cloudflared` process from a previous crashed run ONLY after
    /// verifying BOTH exact resolved executable path AND process start timestamp (protects against PID reuse
    /// and never touches a user's independent Homebrew/launchd `cloudflared` tunnel).
    static func cleanupOrphanedCloudflaredSync(defaults: UserDefaults = .standard) {
        let pidValue = defaults.integer(forKey: DefaultsKey.fileShareCloudflaredPID)
        let expectedExec = defaults.string(forKey: DefaultsKey.fileShareCloudflaredExec) ?? ""
        let expectedStart = (defaults.object(forKey: DefaultsKey.fileShareCloudflaredStartTime) as? NSNumber)?.int64Value ?? 0
        defer {
            defaults.removeObject(forKey: DefaultsKey.fileShareCloudflaredPID)
            defaults.removeObject(forKey: DefaultsKey.fileShareCloudflaredExec)
            defaults.removeObject(forKey: DefaultsKey.fileShareCloudflaredStartTime)
        }
        guard pidValue > 1, !expectedExec.isEmpty, expectedStart > 0 else { return }
        let pid = pid_t(pidValue)
        var pathBuf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        guard len > 0 else { return }
        let actualPath = String(cString: pathBuf)
        let expectedResolved = URL(fileURLWithPath: expectedExec).resolvingSymlinksInPath().path
        let actualResolved = URL(fileURLWithPath: actualPath).resolvingSymlinksInPath().path
        guard actualResolved == expectedResolved,
              let actualStart = processStartTimeSeconds(pid: pid),
              actualStart == expectedStart else {
            return
        }
        kill(pid, SIGTERM)
    }

    /// Removes any `/macsuite-share` mount and orphaned `cloudflared` persisted from a previous crashed run.
    /// Keeps the persisted mount record intact if unmount fails so the next launch can retry.
    /// Returns `true` if no mount existed or the mount is confirmed removed.
    @discardableResult
    static func cleanupOrphanedMountSync(defaults: UserDefaults = .standard) -> Bool {
        cleanupOrphanedCloudflaredSync(defaults: defaults)
        guard let data = defaults.data(forKey: DefaultsKey.tailscaleShareActiveMount),
              let record = try? JSONDecoder().decode(TailscaleShareMountRecord.self, from: data) else {
            return true
        }
        guard let cli = resolveCLIPath() else { return false }
        let args = TailscaleFileShareSupport.unmountArguments(
            scope: record.scope,
            httpsPort: record.httpsPort,
            mountPath: record.mountPath
        )
        let ok = runProcess(executable: cli, arguments: args, timeout: 6.0)
        if ok {
            defaults.removeObject(forKey: DefaultsKey.tailscaleShareActiveMount)
            return true
        }
        let check = runProcessOutput(executable: cli, arguments: ["serve", "status", "--json"], timeout: 4.0)
        if check.status == 0,
           TailscaleFileShareSupport.statusConfirmsUnmounted(serveStatusJSON: check.stdout, record: record) {
            defaults.removeObject(forKey: DefaultsKey.tailscaleShareActiveMount)
            return true
        }
        return false
    }

    /// Serialized on `cliQueue` so launch cleanup can never race with a share started immediately.
    static func cleanupOrphanedMountAtLaunch() {
        let service = shared
        service.cliQueue.async {
            guard service.mountedRecord == nil, service.currentShareCount() == 0 else { return }
            cleanupOrphanedMountSync()
        }
    }

    /// Creates a temporary download URL for a file or folder via Cloudflare Quick Tunnel,
    /// Tailscale Funnel/Serve, or LAN HTTP and copies it to the clipboard.
    func stageFilesForShare(_ urls: [URL]) {
        let valid = urls.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        stagedShareURLs = valid
    }

    func clearStagedShare() {
        stagedShareURLs = []
    }

    func shareFiles(urls: [URL],
                    scope: TailscaleShareScope,
                    ttl: TailscaleShareTTL,
                    oneTimeOnly: Bool) {
        let valid = urls.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        stagedShareURLs = []
        if valid.count == 1 {
            shareFile(url: valid[0], scope: scope, ttl: ttl, oneTimeOnly: oneTimeOnly)
            return
        }
        guard !isBusy else { return }
        lastError = nil
        lastMessage = nil
        funnelEnableURL = nil
        lastFailedRequest = nil
        let isKo = L10n.shared.language == .ko
        busyStatusText = isKo
            ? "\(valid.count)개 항목을 ZIP으로 묶는 중…"
            : "Packaging \(valid.count) items into ZIP…"
        isBusy = true
        let expectedGen = currentShareGeneration()
        cliQueue.async { [weak self] in
            guard let self else { return }
            guard let zipURL = Self.archiveMultipleItemsToCache(urls: valid) else {
                self.finishWithError(isKo ? "선택한 항목을 ZIP으로 압축하지 못했습니다." : "Failed to archive selected items.")
                return
            }
            self.createShareWork(
                url: zipURL,
                scope: scope,
                ttl: ttl,
                oneTimeOnly: oneTimeOnly,
                expectedGeneration: expectedGen,
                preBuiltArchiveDisplayName: "MacSuite-Shared-\(valid.count)-Items.zip"
            )
        }
    }

    func shareFile(url: URL,
                   scope: TailscaleShareScope,
                   ttl: TailscaleShareTTL,
                   oneTimeOnly: Bool) {
        guard !isBusy else { return }
        lastError = nil
        lastMessage = nil
        funnelEnableURL = nil
        lastFailedRequest = nil
        busyStatusText = L10n.shared.language == .ko
            ? (scope == .cloudflareQuick ? "Cloudflare 임시 터널 연결 중…" : "임시 공유 링크 생성 중…")
            : (scope == .cloudflareQuick ? "Opening Cloudflare Quick Tunnel…" : "Creating temporary share link…")
        isBusy = true
        let expectedGen = currentShareGeneration()

        cliQueue.async { [weak self] in
            guard let self else { return }
            self.createShareWork(
                url: url,
                scope: scope,
                ttl: ttl,
                oneTimeOnly: oneTimeOnly,
                expectedGeneration: expectedGen
            )
        }
    }

    func revokeShare(id: String) {
        var removed: TailscaleSharedFileItem?
        stateLock.lock()
        removed = shareTable.removeValue(forKey: id)
        let nowEmpty = shareTable.isEmpty
        stateLock.unlock()

        if let removed, removed.isTemporaryArchive {
            try? FileManager.default.removeItem(atPath: removed.servedPath)
        }
        publishSnapshot()

        if nowEmpty {
            cliQueue.async { [weak self] in
                guard let self, self.currentShareCount() == 0 else { return }
                self.teardownServerAndMountOnCLIQueue()
            }
        }
    }

    func stopAll() {
        let items = bumpGenerationAndDrainAllShares()
        for item in items where item.isTemporaryArchive {
            try? FileManager.default.removeItem(atPath: item.servedPath)
        }
        publishSnapshot()
        cliQueue.async { [weak self] in
            guard let self, self.currentShareCount() == 0 else { return }
            self.teardownServerAndMountOnCLIQueue()
        }
    }

    /// Synchronous teardown for `applicationWillTerminate`, bundle deletion, and uninstall.
    /// Bounded to 2.5 seconds so an in-flight folder archive (`ditto`) can never stall quit indefinitely.
    func stopAllSync() {
        let items = bumpGenerationAndDrainAllShares()
        for item in items where item.isTemporaryArchive {
            try? FileManager.default.removeItem(atPath: item.servedPath)
        }
        if DispatchQueue.getSpecific(key: Self.cliQueueKey) == true {
            teardownServerAndMountOnCLIQueue()
        } else {
            let done = DispatchSemaphore(value: 0)
            cliQueue.async {
                self.teardownServerAndMountOnCLIQueue()
                done.signal()
            }
            // Wait up to 2.5s on shutdown; if a long folder zip is still unwinding,
            // let the persisted crash/mount guard + next launch handle orphan cleanup instead of hanging quit.
            _ = done.wait(timeout: .now() + 2.5)
        }
        if Thread.isMainThread {
            activeShares = []
            activeMount = nil
            stopExpiryTimer()
        }
    }

    func copyURL(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        lastMessage = L10n.shared.language == .ko
            ? "임시 공유 링크를 클립보드에 복사했습니다."
            : "Copied temporary share link to clipboard."
    }

    /// Generates a crisp QR code `NSImage` locally via CoreImage for quick phone download.
    static func qrCodeImage(for urlString: String, dimension: CGFloat = 180) -> NSImage? {
        guard let data = urlString.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, dimension / output.extent.width)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    // MARK: - Core Creation Workflow (runs exclusively on `cliQueue`)

    private func createShareWork(url: URL,
                                 scope: TailscaleShareScope,
                                 ttl: TailscaleShareTTL,
                                 oneTimeOnly: Bool,
                                 expectedGeneration: UInt64,
                                 preBuiltArchiveDisplayName: String? = nil) {
        let isKo = L10n.shared.language == .ko
        guard expectedGeneration == currentShareGeneration() else {
            if preBuiltArchiveDisplayName != nil { try? FileManager.default.removeItem(at: url) }
            DispatchQueue.main.async { self.isBusy = false; self.busyStatusText = nil }
            return
        }

        // 1. Validate source file or archive folder safely.
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            finishWithError(isKo ? "선택한 파일을 찾을 수 없습니다." : "Selected file does not exist.")
            return
        }

        let servedURL: URL
        let displayName: String
        let isTempArchive: Bool
        if let preBuiltArchiveDisplayName {
            servedURL = url
            displayName = preBuiltArchiveDisplayName
            isTempArchive = true
        } else if isDir.boolValue {
            DispatchQueue.main.async {
                self.busyStatusText = isKo ? "폴더를 ZIP으로 압축하는 중…" : "Archiving folder to ZIP…"
            }
            guard let zipURL = Self.archiveFolderToCache(folderURL: url) else {
                finishWithError(isKo ? "폴더 압축에 실패했습니다." : "Failed to archive folder.")
                return
            }
            servedURL = zipURL
            displayName = "\(url.lastPathComponent).zip"
            isTempArchive = true
        } else {
            servedURL = url
            displayName = url.lastPathComponent
            isTempArchive = false
        }

        guard expectedGeneration == currentShareGeneration() else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            DispatchQueue.main.async { self.isBusy = false; self.busyStatusText = nil }
            return
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: servedURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            finishWithError(isKo ? "파일 크기를 읽을 수 없습니다." : "Could not read file attributes.")
            return
        }

        let token = TailscaleFileShareSupport.generateSecureToken(byteCount: 16)
        let shareURL: URL
        var newActiveMount: TailscaleShareMountRecord? = activeMount

        switch scope {
        case .cloudflareQuick:
            guard let boundPort = ensureLoopbackServerRunningOnCLIQueue() else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                finishWithError(isKo ? "로컬 파일 서버 시작에 실패했습니다." : "Failed to start local loopback file server.")
                return
            }
            switch ensureCloudflareQuickTunnelOnCLIQueue(localPort: boundPort) {
            case .failure(let errMsg):
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                if currentShareCount() == 0 { teardownServerAndMountOnCLIQueue() }
                finishWithError(errMsg)
                return
            case .success(let tunnelBase):
                guard let built = TailscaleFileShareSupport.buildCloudflareShareURL(
                    tunnelBaseURL: tunnelBase,
                    token: token,
                    fileName: displayName
                ) else {
                    if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                    finishWithError(isKo ? "Cloudflare 공유 URL 생성에 실패했습니다." : "Failed to build Cloudflare share URL.")
                    return
                }
                shareURL = built
            }

        case .lan:
            guard let boundLANPort = ensureLANListenerRunningOnCLIQueue(),
                  let lanIP = Self.detectLocalLANIPv4() else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                if currentShareCount() == 0 { teardownServerAndMountOnCLIQueue() }
                finishWithError(isKo
                                ? "로컬 Wi-Fi/이더넷 IP 주소를 확인할 수 없습니다. 네트워크 연결을 확인해 주세요."
                                : "Could not determine local LAN IPv4 address. Check your Wi-Fi or Ethernet connection.")
                return
            }
            guard let built = TailscaleFileShareSupport.buildLANShareURL(
                localIP: lanIP,
                port: boundLANPort,
                token: token,
                fileName: displayName
            ) else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                finishWithError(isKo ? "로컬 네트워크 공유 URL 생성에 실패했습니다." : "Failed to construct LAN share URL.")
                return
            }
            shareURL = built

        case .funnel, .tailnet:
            guard let cli = Self.resolveCLIPath() else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                DispatchQueue.main.async {
                    self.lastFailedRequest = (url, ttl, oneTimeOnly)
                }
                finishWithError(isKo
                                ? "Tailscale CLI를 찾지 못했습니다. Tailscale 없이 공유하려면 ‘Cloudflare 공개’ 모드를 선택해 주세요."
                                : "Tailscale CLI not found. Switch to ‘Cloudflare Public’ to share without Tailscale.")
                return
            }

            guard let statusData = Self.runProcessOutput(executable: cli, arguments: ["status", "--json"], timeout: 4.0).stdout,
                  let snapshot = TailscaleQuickSupport.parseStatusJSON(statusData),
                  let selfNode = snapshot.selfNode,
                  !selfNode.dnsName.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).isEmpty else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                DispatchQueue.main.async {
                    self.lastFailedRequest = (url, ttl, oneTimeOnly)
                }
                finishWithError(isKo
                                ? "Tailscale MagicDNS 이름을 확인할 수 없습니다. Tailscale 로그인 상태를 확인하거나 ‘Cloudflare 공개’ 모드를 사용해 주세요."
                                : "Could not read Tailscale MagicDNS hostname. Check Tailscale login or switch to Cloudflare Public.")
                return
            }
            let dnsName = selfNode.dnsName.trimmingCharacters(in: CharacterSet(charactersIn: ". "))

            guard let boundPort = ensureLoopbackServerRunningOnCLIQueue() else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                finishWithError(isKo ? "로컬 파일 서버 시작에 실패했습니다." : "Failed to start local loopback file server.")
                return
            }

            let mountResult = ensureTailscaleMountOnCLIQueue(cli: cli, requestedScope: scope, localPort: boundPort)
            let mount: TailscaleShareMountRecord
            switch mountResult {
            case .success(let record):
                mount = record
                newActiveMount = record
            case .failure(let errorMsg, let enableURL):
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                if currentShareCount() == 0 {
                    teardownServerAndMountOnCLIQueue()
                }
                DispatchQueue.main.async {
                    self.funnelEnableURL = enableURL
                    self.lastFailedRequest = (url, ttl, oneTimeOnly)
                }
                finishWithError(errorMsg)
                return
            }

            guard let built = TailscaleFileShareSupport.buildShareURL(
                dnsName: dnsName,
                httpsPort: mount.httpsPort,
                token: token,
                fileName: displayName,
                mountPath: mount.mountPath
            ) else {
                if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
                finishWithError(isKo ? "공유 URL 생성에 실패했습니다." : "Failed to construct share URL.")
                return
            }
            shareURL = built
        }

        // Abort cleanly if stopAll/shutdown fired while tunnel/CLI was initializing.
        guard expectedGeneration == currentShareGeneration() else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            if currentShareCount() == 0 {
                teardownServerAndMountOnCLIQueue()
            }
            DispatchQueue.main.async { self.isBusy = false; self.busyStatusText = nil }
            return
        }

        let now = Date()
        let item = TailscaleSharedFileItem(
            id: token,
            displayName: displayName,
            sourcePath: url.path,
            servedPath: servedURL.path,
            isTemporaryArchive: isTempArchive,
            fileSize: fileSize,
            shareURL: shareURL,
            scope: scope,
            createdAt: now,
            expiresAt: ttl.expirationDate(from: now),
            oneTimeOnly: oneTimeOnly,
            downloadCount: 0,
            inFlightDownloads: 0,
            consumed: false
        )

        stateLock.lock()
        let stillCurrent = (shareGeneration == expectedGeneration)
        if stillCurrent {
            shareTable[token] = item
        }
        stateLock.unlock()

        guard stillCurrent else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            if currentShareCount() == 0 {
                teardownServerAndMountOnCLIQueue()
            }
            DispatchQueue.main.async { self.isBusy = false; self.busyStatusText = nil }
            return
        }

        DispatchQueue.main.async {
            self.isBusy = false
            self.busyStatusText = nil
            self.activeMount = newActiveMount
            self.startExpiryTimerIfNeeded()
            self.publishSnapshot()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(shareURL.absoluteString, forType: .string)
            let scopeName = scope.label(korean: isKo)
            if ttl.isUnlimited {
                self.lastMessage = isKo
                    ? "\(scopeName) 임시 링크를 생성해 클립보드에 복사했습니다 (수동 중지 전까지 유지)."
                    : "Created \(scopeName) link and copied it to clipboard (active until stopped)."
            } else {
                self.lastMessage = isKo
                    ? "\(scopeName) 임시 링크를 생성해 클립보드에 복사했습니다 (\(ttl.label(korean: true)) 후 자동 만료)."
                    : "Created \(scopeName) link and copied it to clipboard (expires in \(ttl.label(korean: false)))."
            }
        }
    }

    private enum MountOutcome {
        case success(TailscaleShareMountRecord)
        case failure(String, enableURL: URL?)
    }

    private enum CloudflareTunnelOutcome {
        case success(URL)
        case failure(String)
    }

    /// Starts or reuses a `cloudflared` Quick Tunnel (`https://<random>.trycloudflare.com`),
    /// waiting for both URL output and `"Registered tunnel connection"` (automatically falling back
    /// from QUIC to `--protocol http2` on restricted corporate/hospital networks).
    private func ensureCloudflareQuickTunnelOnCLIQueue(localPort: UInt16) -> CloudflareTunnelOutcome {
        let isKo = L10n.shared.language == .ko
        if let proc = cloudflaredProcess, proc.isRunning,
           let base = cloudflaredBaseURL, cloudflaredTargetPort == localPort {
            return .success(base)
        }
        stopCloudflareTunnelOnCLIQueue()

        let cfBin: String
        if let existing = Self.resolveCloudflaredPath() {
            cfBin = existing
        } else {
            DispatchQueue.main.async {
                self.busyStatusText = isKo
                    ? "Cloudflare 공유 엔진(cloudflared) 자동 설치 중…"
                    : "Installing Cloudflare Quick Tunnel engine…"
            }
            guard let installed = installCloudflaredSync() else {
                return .failure(isKo
                                ? "Cloudflare 엔진(cloudflared) 자동 설치에 실패했습니다. 인터넷 연결을 확인하거나 ‘로컬 Wi-Fi (LAN)’ 모드를 사용해 주세요."
                                : "Automatic cloudflared installation failed. Check your internet connection or switch to Local Wi-Fi (LAN) mode.")
            }
            cfBin = installed
        }
        DispatchQueue.main.async { self.cloudflaredPath = cfBin }

        let attempts: [(forceHTTP2: Bool, label: String)] = [
            (false, isKo ? "Cloudflare Quick Tunnel 연결 중…" : "Opening Cloudflare Quick Tunnel…"),
            (true, isKo ? "QUIC 차단 감지 · HTTP/2 모드로 재연결 중…" : "Retrying Cloudflare Quick Tunnel over HTTP/2…"),
        ]

        for attempt in attempts {
            DispatchQueue.main.async { self.busyStatusText = attempt.label }
            if let tunnelURL = launchCloudflaredAttempt(executable: cfBin, localPort: localPort, forceHTTP2: attempt.forceHTTP2) {
                return .success(tunnelURL)
            }
            stopCloudflareTunnelOnCLIQueue()
        }

        return .failure(isKo
                        ? "Cloudflare Quick Tunnel 연결에 실패했습니다. 인터넷 연결을 확인하거나 ‘로컬 Wi-Fi (LAN)’ 모드를 시도해 주세요."
                        : "Could not establish Cloudflare Quick Tunnel. Check your internet connection or try Local Wi-Fi (LAN) mode.")
    }

    private func launchCloudflaredAttempt(executable: String, localPort: UInt16, forceHTTP2: Bool) -> URL? {
        // Point `--config` at an isolated empty temp file so user's `~/.cloudflared/config.yml` never breaks quick tunnels.
        let emptyConfig = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-cf-empty-\(UUID().uuidString).yml")
        try? Data().write(to: emptyConfig, options: .atomic)
        cloudflaredEmptyConfigURL = emptyConfig

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = TailscaleFileShareSupport.cloudflaredArguments(
            localPort: localPort,
            emptyConfigPath: emptyConfig.path,
            forceHTTP2: forceHTTP2
        )
        let logPipe = Pipe()
        proc.standardOutput = logPipe
        proc.standardError = logPipe
        proc.standardInput = FileHandle.nullDevice

        let readySem = DispatchSemaphore(value: 0)
        let parseLock = NSLock()
        var discoveredURL: URL?
        var connectionRegistered = false
        var signaled = false
        var lineBuf = Data()

        func signalOnce() {
            if !signaled {
                signaled = true
                readySem.signal()
            }
        }

        logPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                parseLock.lock()
                signalOnce()
                parseLock.unlock()
                return
            }
            parseLock.lock()
            lineBuf.append(chunk)
            while let nl = lineBuf.firstIndex(of: 0x0A) {
                let lineData = lineBuf.subdata(in: 0..<nl)
                lineBuf.removeSubrange(0...nl)
                let line = String(decoding: lineData, as: UTF8.self)
                if discoveredURL == nil, let url = TailscaleFileShareSupport.extractCloudflaredQuickTunnelURL(fromLogLine: line) {
                    discoveredURL = url
                }
                if TailscaleFileShareSupport.isCloudflaredConnectionRegistered(inLogLine: line) {
                    connectionRegistered = true
                }
                if discoveredURL != nil && connectionRegistered {
                    signalOnce()
                }
            }
            parseLock.unlock()
        }

        proc.terminationHandler = { _ in
            parseLock.lock()
            signalOnce()
            parseLock.unlock()
        }

        do {
            try proc.run()
        } catch {
            logPipe.fileHandleForReading.readabilityHandler = nil
            try? FileManager.default.removeItem(at: emptyConfig)
            cloudflaredEmptyConfigURL = nil
            return nil
        }

        cloudflaredProcess = proc
        cloudflaredLogPipe = logPipe
        cloudflaredTargetPort = localPort
        UserDefaults.standard.set(Int(proc.processIdentifier), forKey: DefaultsKey.fileShareCloudflaredPID)
        UserDefaults.standard.set(executable, forKey: DefaultsKey.fileShareCloudflaredExec)
        if let startSec = Self.processStartTimeSeconds(pid: proc.processIdentifier) {
            UserDefaults.standard.set(NSNumber(value: startSec), forKey: DefaultsKey.fileShareCloudflaredStartTime)
        }
        cloudflaredGuard = CloudflaredProcessGuard(
            targetPID: proc.processIdentifier,
            expectedExec: executable,
            configMarker: emptyConfig.lastPathComponent
        )

        _ = readySem.wait(timeout: .now() + 14.0)
        // Keep draining stdout/stderr until EOF so cloudflared can never block on a full 64 KB pipe buffer during long shares.
        logPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            }
        }

        parseLock.lock()
        let finalURL = discoveredURL
        let registered = connectionRegistered
        parseLock.unlock()

        guard proc.isRunning, let tunnelURL = finalURL, registered else {
            return nil
        }

        // Wait for authoritative Cloudflare DNS propagation via DoH (1.1.1.1 -> dns.google) BEFORE
        // touching macOS system DNS or returning the URL. Probing via URLSession(tunnelURL) too early
        // poisons macOS mDNSResponder with an NXDOMAIN negative cache for minutes!
        if let host = tunnelURL.host?.lowercased() {
            let isKo = L10n.shared.language == .ko
            let dnsStarted = Date()
            let maxWait: TimeInterval = 28.0
            let dohConfig = URLSessionConfiguration.ephemeral
            dohConfig.timeoutIntervalForRequest = 3.0
            let dohSession = URLSession(configuration: dohConfig)
            defer { dohSession.invalidateAndCancel() }

            var dnsReady = false
            var dohReachableCount = 0
            var attemptIndex = 0
            while Date().timeIntervalSince(dnsStarted) < maxWait && proc.isRunning {
                attemptIndex += 1
                let elapsed = Int(Date().timeIntervalSince(dnsStarted).rounded())
                DispatchQueue.main.async {
                    self.busyStatusText = isKo
                        ? "Cloudflare 주소 전파 확인 중… (\(elapsed)초)"
                        : "Waiting for Cloudflare DNS propagation… (\(elapsed)s)"
                }
                let (ips, reachable) = Self.queryDoHAddresses(host: host, session: dohSession)
                if reachable { dohReachableCount += 1 }
                if !ips.isEmpty {
                    dnsReady = true
                    break
                }
                // If both DoH resolvers appear firewall-blocked on every attempt, wait ~18s silently
                // (without poisoning mDNSResponder) before proceeding.
                if dohReachableCount == 0 && attemptIndex >= 4 && Date().timeIntervalSince(dnsStarted) >= 18.0 {
                    break
                }
                Thread.sleep(forTimeInterval: 1.0)
            }
            if dnsReady && proc.isRunning {
                // Brief settle so edge TLS route & recursive resolvers pick up the fresh DNS record.
                Thread.sleep(forTimeInterval: 1.0)
            }
        }

        guard proc.isRunning else { return nil }
        cloudflaredBaseURL = tunnelURL
        return tunnelURL
    }

    private static func queryDoHAddresses(host: String, session: URLSession) -> (ips: [String], anyEndpointReachable: Bool) {
        let encodedHost = host.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? host
        let endpoints: [(urlString: String, accept: String)] = [
            ("https://1.1.1.1/dns-query?name=\(encodedHost)&type=A", "application/dns-json"),
            ("https://dns.google/resolve?name=\(encodedHost)&type=A", "application/json"),
        ]
        var anyReachable = false
        for ep in endpoints {
            guard let url = URL(string: ep.urlString) else { continue }
            var req = URLRequest(url: url)
            req.setValue(ep.accept, forHTTPHeaderField: "Accept")
            let sem = DispatchSemaphore(value: 0)
            var resultIPs: [String] = []
            var ok = false
            session.dataTask(with: req) { data, resp, err in
                defer { sem.signal() }
                if err == nil, let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), let data {
                    ok = true
                    resultIPs = TailscaleFileShareSupport.parseDoHAnswerIPs(from: data)
                }
            }.resume()
            _ = sem.wait(timeout: .now() + 3.2)
            if ok { anyReachable = true }
            if !resultIPs.isEmpty {
                return (resultIPs, true)
            }
        }
        return ([], anyReachable)
    }

    private func stopCloudflareTunnelOnCLIQueue() {
        if let proc = cloudflaredProcess {
            if proc.isRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(1.0)
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
            cloudflaredProcess = nil
        }
        cloudflaredLogPipe?.fileHandleForReading.readabilityHandler = nil
        try? cloudflaredLogPipe?.fileHandleForReading.close()
        cloudflaredLogPipe = nil
        cloudflaredBaseURL = nil
        cloudflaredTargetPort = 0
        UserDefaults.standard.removeObject(forKey: DefaultsKey.fileShareCloudflaredPID)
        UserDefaults.standard.removeObject(forKey: DefaultsKey.fileShareCloudflaredExec)
        UserDefaults.standard.removeObject(forKey: DefaultsKey.fileShareCloudflaredStartTime)
        if let g = cloudflaredGuard {
            cloudflaredGuard = nil
            g.stop(alreadyStopped: true)
        }
        if let cfg = cloudflaredEmptyConfigURL {
            cloudflaredEmptyConfigURL = nil
            try? FileManager.default.removeItem(at: cfg)
        }
    }

    private func ensureLANListenerRunningOnCLIQueue() -> UInt16? {
        if lanListener != nil, lanPort > 0 {
            return lanPort
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let newListener = try? NWListener(using: params) else { return nil }
        let readySem = DispatchSemaphore(value: 0)
        var boundPort: UInt16 = 0
        var signaled = false

        newListener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                boundPort = newListener.port?.rawValue ?? 0
                if !signaled { signaled = true; readySem.signal() }
            case .failed, .cancelled:
                if !signaled { signaled = true; readySem.signal() }
            default:
                break
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleIncomingConnection(connection, isLANListener: true)
        }
        newListener.start(queue: serverQueue)

        guard readySem.wait(timeout: .now() + 3.0) == .success, boundPort > 0 else {
            newListener.cancel()
            return nil
        }
        lanListener = newListener
        lanPort = boundPort
        return boundPort
    }

    private func stopLANListenerOnCLIQueue() {
        lanListener?.cancel()
        lanListener = nil
        lanPort = 0
    }

    private static func detectLocalLANIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var preferred: String?
        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let sa = current.pointee.ifa_addr,
               sa.pointee.sa_family == UInt8(AF_INET) {
                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostBuf)
                    let name = String(cString: current.pointee.ifa_name)
                    if !ip.hasPrefix("169.254.") && !ip.hasPrefix("100.") {
                        if name == "en0" || name == "en1" {
                            preferred = ip
                            break
                        } else if fallback == nil {
                            fallback = ip
                        }
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }
        return preferred ?? fallback
    }

    private func ensureTailscaleMountOnCLIQueue(cli: String,
                                                requestedScope: TailscaleShareScope,
                                                localPort: UInt16) -> MountOutcome {
        let isKo = L10n.shared.language == .ko
        // Reuse our live mount only when it belongs to this process's current loopback port.
        if let live = mountedRecord, mountedLocalPort == localPort {
            if live.scope == requestedScope {
                return .success(live)
            }
            if currentShareCount() > 0 {
                return .failure(isKo
                                ? "현재 \(live.scope == .funnel ? "외부 공개(Funnel)" : "Tailnet 전용") 공유 링크가 활성화되어 있습니다. 공유 범위를 바꾸려면 기존 링크를 먼저 중지해 주세요."
                                : "Active \(live.scope == .funnel ? "Public Funnel" : "Tailnet-only") links are running. Stop existing links before switching share scope.",
                                enableURL: nil)
            }
            guard unmountOnlyOnCLIQueue(cli: cli, record: live) else {
                return .failure(isKo
                                ? "이전 Tailscale 공유 마운트 해제에 실패해 새 마운트를 중단했습니다. Tailscale 연결을 확인한 뒤 다시 시도해 주세요."
                                : "Failed to unmount previous Tailscale share; aborting new mount so recovery state is preserved.",
                                enableURL: nil)
            }
        } else if let stale = loadCurrentMount() {
            guard unmountOnlyOnCLIQueue(cli: cli, record: stale) else {
                return .failure(isKo
                                ? "이전 실행에서 남은 Tailscale 공유 마운트 해제에 실패했습니다. 잠시 후 다시 시도해 주세요."
                                : "Failed to clean up a previous Tailscale share mount; aborting so recovery state is preserved.",
                                enableURL: nil)
            }
        }

        let statusOut = Self.runProcessOutput(executable: cli, arguments: ["serve", "status", "--json"], timeout: 4.0)
        guard statusOut.status == 0, let statusJSON = statusOut.stdout else {
            return .failure(isKo
                            ? "기존 Tailscale Serve 상태를 확인할 수 없어 안전을 위해 공유를 중단했습니다. Tailscale 연결 상태를 확인해 주세요."
                            : "Could not read current Tailscale Serve status; refusing to mount so existing routes stay protected.",
                            enableURL: nil)
        }

        let persistedOwner = loadCurrentMount()
        guard let httpsPort = TailscaleFileShareSupport.selectSafeHTTPSPort(
            serveStatusJSON: statusJSON,
            ownedRecord: persistedOwner
        ) else {
            return .failure(isKo
                            ? "Tailscale Funnel/Serve에 사용할 빈 HTTPS 포트(8443, 10000, 443)가 모두 사용 중입니다. ‘Cloudflare 공개’ 모드를 사용해 주세요."
                            : "All Tailscale Funnel/Serve HTTPS ports (8443, 10000, 443) are busy. Switch to Cloudflare Public mode.",
                            enableURL: nil)
        }

        let args = TailscaleFileShareSupport.mountArguments(
            scope: requestedScope,
            httpsPort: httpsPort,
            localPort: localPort,
            mountPath: TailscaleFileShareSupport.mountPath
        )
        let res = Self.runProcessOutput(executable: cli, arguments: args, timeout: 10.0)
        guard res.status == 0 else {
            let stdoutText = String(decoding: res.stdout ?? Data(), as: UTF8.self)
            let stderrText = String(decoding: res.stderr ?? Data(), as: UTF8.self)
            let combined = (stdoutText + "\n" + stderrText).trimmingCharacters(in: .whitespacesAndNewlines)
            let enableURL = TailscaleFileShareSupport.extractTailscaleFunnelEnableURL(fromOutput: combined)
            if requestedScope == .funnel {
                let msg = enableURL != nil
                    ? (isKo
                       ? "Tailscale 계정에서 Funnel이 아직 켜져 있지 않습니다. 아래 버튼으로 Funnel을 켜거나, Tailscale 없이 ‘Cloudflare 공개’로 바로 공유할 수 있습니다."
                       : "Tailscale Funnel is not enabled on your tailnet yet. Open the Funnel activation link below, or share immediately via Cloudflare Public without Tailscale.")
                    : (isKo
                       ? "Tailscale Funnel을 열 수 없습니다. 아래 버튼으로 Tailscale 없이 ‘Cloudflare 공개’로 바로 공유해 보세요. (\(combined.prefix(160)))"
                       : "Could not open Tailscale Funnel. Try sharing immediately via Cloudflare Public without Tailscale. (\(combined.prefix(160)))")
                return .failure(msg, enableURL: enableURL)
            }
            return .failure(isKo
                            ? "Tailscale Serve 설정에 실패했습니다. HTTPS 인증서 기능이 켜져 있는지 확인해 주세요. (\(combined.prefix(160)))"
                            : "Could not configure Tailscale Serve. Ensure HTTPS certificates are enabled on your tailnet. (\(combined.prefix(160)))",
                            enableURL: nil)
        }

        let record = TailscaleShareMountRecord(
            scope: requestedScope,
            httpsPort: httpsPort,
            mountPath: TailscaleFileShareSupport.mountPath
        )
        mountedRecord = record
        mountedLocalPort = localPort
        saveCurrentMount(record)
        mountGuard = TailscaleShareMountGuard(
            cliPath: cli,
            scope: record.scope,
            httpsPort: record.httpsPort,
            mountPath: record.mountPath
        )
        return .success(record)
    }

    @discardableResult
    private func unmountOnlyOnCLIQueue(cli: String, record: TailscaleShareMountRecord) -> Bool {
        let args = TailscaleFileShareSupport.unmountArguments(
            scope: record.scope,
            httpsPort: record.httpsPort,
            mountPath: record.mountPath
        )
        var unmounted = Self.runProcess(executable: cli, arguments: args, timeout: 6.0)
        if !unmounted {
            let check = Self.runProcessOutput(executable: cli, arguments: ["serve", "status", "--json"], timeout: 4.0)
            if check.status == 0,
               TailscaleFileShareSupport.statusConfirmsUnmounted(serveStatusJSON: check.stdout, record: record) {
                unmounted = true
            }
        }
        mountedRecord = nil
        mountedLocalPort = 0
        // Keep the persisted record if unmount failed so next launch / uninstall retries cleanup!
        if unmounted {
            clearCurrentMount()
        }
        if let g = mountGuard {
            mountGuard = nil
            g.stop(alreadyUnmounted: unmounted)
        }
        return unmounted
    }

    private func teardownServerAndMountOnCLIQueue() {
        stopCloudflareTunnelOnCLIQueue()
        stopLANListenerOnCLIQueue()
        stopLoopbackServerOnCLIQueue()
        if let record = mountedRecord ?? loadCurrentMount() {
            if let cli = Self.resolveCLIPath() {
                unmountOnlyOnCLIQueue(cli: cli, record: record)
            } else {
                mountedRecord = nil
                mountedLocalPort = 0
                mountGuard?.stop(alreadyUnmounted: false)
                mountGuard = nil
            }
        } else if let g = mountGuard {
            mountGuard = nil
            g.stop(alreadyUnmounted: true)
        }
        DispatchQueue.main.async {
            self.activeMount = nil
            self.stopExpiryTimer()
        }
    }

    // MARK: - Loopback-Only NWListener HTTP/1.1 Streaming Server

    private func ensureLoopbackServerRunningOnCLIQueue() -> UInt16? {
        if listener != nil, localPort > 0 {
            return localPort
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        guard let newListener = try? NWListener(using: params) else { return nil }
        let readySem = DispatchSemaphore(value: 0)
        var boundPort: UInt16 = 0
        var signaled = false

        newListener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                boundPort = newListener.port?.rawValue ?? 0
                if !signaled { signaled = true; readySem.signal() }
            case .failed, .cancelled:
                if !signaled { signaled = true; readySem.signal() }
            default:
                break
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleIncomingConnection(connection, isLANListener: false)
        }
        newListener.start(queue: serverQueue)

        guard readySem.wait(timeout: .now() + 3.0) == .success, boundPort > 0 else {
            newListener.cancel()
            return nil
        }
        listener = newListener
        localPort = boundPort
        return boundPort
    }

    private func stopLoopbackServerOnCLIQueue() {
        listener?.cancel()
        listener = nil
        localPort = 0
    }

    private func handleIncomingConnection(_ connection: NWConnection, isLANListener: Bool) {
        if activeConnections >= Self.maxConcurrentConnections {
            connection.start(queue: serverQueue)
            sendSimpleResponse(connection: connection, status: "503 Service Unavailable", body: "Too many connections\n")
            return
        }
        activeConnections += 1
        var released = false
        let releaseSlot = { [weak self] in
            guard !released else { return }
            released = true
            if let self, self.activeConnections > 0 {
                self.activeConnections -= 1
            }
        }

        let timeoutWork = DispatchWorkItem { [weak connection] in
            connection?.cancel()
            releaseSlot()
        }
        serverQueue.asyncAfter(deadline: .now() + Self.headerReadTimeoutSeconds, execute: timeoutWork)

        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                timeoutWork.cancel()
                releaseSlot()
            default:
                break
            }
        }
        connection.start(queue: serverQueue)
        readHTTPRequestHeaders(connection: connection, buffer: Data(), timeoutWork: timeoutWork, isLANListener: isLANListener)
    }

    private func readHTTPRequestHeaders(connection: NWConnection, buffer: Data, timeoutWork: DispatchWorkItem, isLANListener: Bool) {
        let maxHeaderBytes = 16 * 1024
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else {
                timeoutWork.cancel()
                connection.cancel()
                return
            }
            if error != nil {
                timeoutWork.cancel()
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            if accumulated.count > maxHeaderBytes {
                timeoutWork.cancel()
                self.sendSimpleResponse(connection: connection, status: "431 Request Header Fields Too Large", body: "Headers too large\n")
                return
            }
            if accumulated.range(of: Data("\r\n\r\n".utf8)) != nil || isComplete {
                timeoutWork.cancel()
                self.dispatchHTTPRequest(connection: connection, rawHeaders: accumulated, isLANListener: isLANListener)
            } else {
                self.readHTTPRequestHeaders(connection: connection, buffer: accumulated, timeoutWork: timeoutWork, isLANListener: isLANListener)
            }
        }
    }

    private func dispatchHTTPRequest(connection: NWConnection, rawHeaders: Data, isLANListener: Bool) {
        guard let req = TailscaleFileShareSupport.parseHTTPRequest(rawHeaders) else {
            sendSimpleResponse(connection: connection, status: "400 Bad Request", body: "Bad Request\n")
            return
        }
        guard req.method == "GET" || req.method == "HEAD" || req.method == "POST" else {
            sendSimpleResponse(connection: connection, status: "405 Method Not Allowed",
                               extraHeaders: ["Allow": "GET, HEAD, POST"], body: "Method Not Allowed\n")
            return
        }
        if TailscaleFileShareSupport.isLinkPreviewBot(userAgent: req.headers["user-agent"]) {
            sendSimpleResponse(connection: connection, status: "403 Forbidden", body: "Preview disabled\n")
            return
        }
        guard let token = TailscaleFileShareSupport.extractToken(fromRequestPath: req.path) else {
            sendSimpleResponse(connection: connection, status: "404 Not Found", body: "Not Found\n")
            return
        }

        // Serve a friendly zero-dependency HTML download page when a human browser opens the link
        // (WITHOUT burning one-time downloads or incrementing counters until the actual download starts!).
        // Serve sanitized JSON metadata (`?meta=1`) for chunked/resumable downloaders with the exact
        // same token, scope, and expiry checks (never exposes local paths, never consumes 1-time tokens).
        if req.method == "GET" && TailscaleFileShareSupport.isMetaQuery(path: req.path) {
            let metaLookup: (item: TailscaleSharedFileItem?, expired: Bool) = {
                stateLock.lock()
                defer { stateLock.unlock() }
                guard let matchedKey = shareTable.keys.first(where: { TailscaleFileShareSupport.constantTimeEquals($0, token) }),
                      let item = shareTable[matchedKey] else {
                    return (nil, false)
                }
                if isLANListener ? (item.scope != .lan) : (item.scope == .lan) {
                    return (nil, false)
                }
                if item.isExpired || (item.oneTimeOnly && item.consumed) {
                    return (nil, true)
                }
                return (item, false)
            }()
            if metaLookup.expired {
                sendSimpleResponse(connection: connection, status: "410 Gone", body: "This temporary link has expired.\n")
                return
            }
            guard let item = metaLookup.item else {
                sendSimpleResponse(connection: connection, status: "404 Not Found", body: "Not Found\n")
                return
            }
            let etag = Self.computeStrongETag(forPath: item.servedPath, fallbackSize: item.fileSize)
            let json = TailscaleFileShareSupport.metaJSONData(
                fileName: item.displayName,
                fileSize: item.fileSize,
                etag: etag,
                oneTimeOnly: item.oneTimeOnly
            )
            sendJSONResponse(connection: connection, status: "200 OK", bodyData: json)
            return
        }

        if TailscaleFileShareSupport.shouldServeBrowserLandingPage(request: req) {
            let previewLookup: (item: TailscaleSharedFileItem?, expired: Bool) = {
                stateLock.lock()
                defer { stateLock.unlock() }
                guard let matchedKey = shareTable.keys.first(where: { TailscaleFileShareSupport.constantTimeEquals($0, token) }),
                      let item = shareTable[matchedKey] else {
                    return (nil, false)
                }
                if isLANListener ? (item.scope != .lan) : (item.scope == .lan) {
                    return (nil, false)
                }
                if item.isExpired || (item.oneTimeOnly && item.consumed) {
                    return (nil, true)
                }
                return (item, false)
            }()
            if previewLookup.expired {
                sendSimpleResponse(connection: connection, status: "410 Gone", body: "This temporary link has expired.\n")
                return
            }
            guard let item = previewLookup.item else {
                sendSimpleResponse(connection: connection, status: "404 Not Found", body: "Not Found\n")
                return
            }
            let isKo = L10n.shared.language == .ko || (req.headers["accept-language"]?.lowercased().contains("ko") == true)
            let html = TailscaleFileShareSupport.renderDownloadLandingHTML(
                fileName: item.displayName,
                formattedSize: item.formattedSize,
                fileSize: item.fileSize,
                remainingSummary: item.remainingSummary(korean: isKo),
                oneTimeOnly: item.oneTimeOnly,
                korean: isKo
            )
            sendHTMLResponse(connection: connection, status: "200 OK", html: html)
            return
        }

        let isHead = (req.method == "HEAD")
        let rangeHeader = req.headers["range"]

        // Atomic lookup + scope isolation + expiry + strict one-time claim under lock.
        // For `oneTimeOnly`, ANY GET (regardless of Range header) consumes the token so
        // `Range: bytes=1-` can never bypass the one-time limit.
        let lookup: (item: TailscaleSharedFileItem?, expired: Bool, claimedDownload: Bool) = {
            stateLock.lock()
            defer { stateLock.unlock() }
            guard let matchedKey = shareTable.keys.first(where: { TailscaleFileShareSupport.constantTimeEquals($0, token) }),
                  var item = shareTable[matchedKey] else {
                return (nil, false, false)
            }
            // Enforce listener scope isolation: LAN-only shares are never served via Cloudflare/Tailscale, and vice versa.
            if isLANListener ? (item.scope != .lan) : (item.scope == .lan) {
                return (nil, false, false)
            }
            if item.isExpired {
                shareTable.removeValue(forKey: matchedKey)
                return (nil, true, false)
            }
            if item.oneTimeOnly {
                if item.consumed {
                    return (nil, true, false)
                }
                if !isHead {
                    item.consumed = true
                    item.downloadCount += 1
                    item.inFlightDownloads += 1
                    shareTable[matchedKey] = item
                    return (item, false, true)
                }
                return (item, false, false)
            }

            let parsedRange = TailscaleFileShareSupport.parseRangeHeader(rangeHeader, fileSize: item.fileSize)
            let startsAtZero = (parsedRange == nil || parsedRange?.start == 0)
            if !isHead && startsAtZero {
                item.downloadCount += 1
                item.inFlightDownloads += 1
                shareTable[matchedKey] = item
                return (item, false, true)
            }
            return (item, false, false)
        }()

        if lookup.expired {
            publishSnapshot()
            sendSimpleResponse(connection: connection, status: "410 Gone", body: "This temporary link has expired.\n")
            checkAutoTeardownIfEmpty()
            return
        }
        guard let item = lookup.item else {
            sendSimpleResponse(connection: connection, status: "404 Not Found", body: "Not Found\n")
            return
        }
        if lookup.claimedDownload {
            publishSnapshot()
        }

        let fileURL = URL(fileURLWithPath: item.servedPath)
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            completeInFlight(token: item.id, claimedDownload: lookup.claimedDownload)
            sendSimpleResponse(connection: connection, status: "404 Not Found", body: "File unavailable\n")
            return
        }

        let totalSize = item.fileSize
        let currentETag = Self.computeStrongETag(forPath: item.servedPath, fallbackSize: totalSize)
        let ifRangeOK = TailscaleFileShareSupport.ifRangeMatches(req.headers["if-range"], currentETag: currentETag)
        // One-time links always serve a single full stream (`Accept-Ranges: none`) so partial
        // range probing can never bypass single-download semantics. If `If-Range` mismatches,
        // RFC 9110 requires serving the full `200 OK` representation.
        let range: TailscaleByteRange? = (item.oneTimeOnly || !ifRangeOK)
            ? nil
            : TailscaleFileShareSupport.parseRangeHeader(rangeHeader, fileSize: totalSize)
        if !item.oneTimeOnly && ifRangeOK && rangeHeader != nil && range == nil && totalSize > 0 {
            try? handle.close()
            completeInFlight(token: item.id, claimedDownload: lookup.claimedDownload)
            sendSimpleResponse(
                connection: connection,
                status: "416 Range Not Satisfiable",
                extraHeaders: ["Content-Range": "bytes */\(totalSize)"],
                body: "Range Not Satisfiable\n"
            )
            return
        }

        let mimeType = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let disposition = TailscaleFileShareSupport.contentDispositionHeader(for: item.displayName)

        let statusLine: String
        let startOffset: UInt64
        let bytesToSend: UInt64
        var headerLines: [String] = []

        if let range {
            statusLine = "HTTP/1.1 206 Partial Content"
            startOffset = range.start
            bytesToSend = range.length
            headerLines.append("Content-Range: bytes \(range.start)-\(range.end)/\(totalSize)")
        } else {
            statusLine = "HTTP/1.1 200 OK"
            startOffset = 0
            bytesToSend = totalSize
        }

        headerLines += [
            "Content-Type: \(mimeType)",
            "Content-Length: \(bytesToSend)",
            "Content-Disposition: \(disposition)",
            "Content-Encoding: identity",
            "ETag: \(currentETag)",
            "Accept-Ranges: \(item.oneTimeOnly ? "none" : "bytes")",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store, private, no-transform",
            "Referrer-Policy: no-referrer",
            "Content-Security-Policy: default-src 'none'",
            "Connection: close",
        ]

        let headerData = Data(([statusLine] + headerLines + ["", ""]).joined(separator: "\r\n").utf8)

        if isHead || bytesToSend == 0 {
            try? handle.close()
            sendFinalAndClose(connection: connection, data: headerData) { [weak self] in
                self?.completeInFlight(token: item.id, claimedDownload: lookup.claimedDownload)
            }
            return
        }

        do {
            try handle.seek(toOffset: startOffset)
        } catch {
            try? handle.close()
            completeInFlight(token: item.id, claimedDownload: lookup.claimedDownload)
            sendSimpleResponse(connection: connection, status: "500 Internal Server Error", body: "Read error\n")
            return
        }

        connection.send(content: headerData, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else {
                try? handle.close()
                connection.cancel()
                self?.completeInFlight(token: item.id, claimedDownload: lookup.claimedDownload)
                return
            }
            self.streamChunk(
                connection: connection,
                handle: handle,
                remaining: bytesToSend,
                token: item.id,
                claimedDownload: lookup.claimedDownload
            )
        })
    }

    private func streamChunk(connection: NWConnection,
                             handle: FileHandle,
                             remaining: UInt64,
                             token: String,
                             claimedDownload: Bool) {
        guard remaining > 0 else {
            try? handle.close()
            sendFinalAndClose(connection: connection, data: nil) { [weak self] in
                self?.completeInFlight(token: token, claimedDownload: claimedDownload)
            }
            return
        }
        let chunkSize = Int(min(remaining, 64 * 1024))
        let chunk: Data
        do {
            chunk = try handle.read(upToCount: chunkSize) ?? Data()
        } catch {
            try? handle.close()
            connection.cancel()
            completeInFlight(token: token, claimedDownload: claimedDownload)
            return
        }
        guard !chunk.isEmpty else {
            try? handle.close()
            sendFinalAndClose(connection: connection, data: nil) { [weak self] in
                self?.completeInFlight(token: token, claimedDownload: claimedDownload)
            }
            return
        }
        let nextRemaining = remaining - UInt64(chunk.count)
        if nextRemaining == 0 {
            try? handle.close()
            sendFinalAndClose(connection: connection, data: chunk) { [weak self] in
                self?.completeInFlight(token: token, claimedDownload: claimedDownload)
            }
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else {
                try? handle.close()
                connection.cancel()
                self?.completeInFlight(token: token, claimedDownload: claimedDownload)
                return
            }
            self.streamChunk(
                connection: connection,
                handle: handle,
                remaining: nextRemaining,
                token: token,
                claimedDownload: claimedDownload
            )
        })
    }

    /// Sends the final TCP payload with a graceful FIN (`isComplete: true`) and waits briefly
    /// before tearing down the connection so reverse proxies (`cloudflared` / Tailscale) never
    /// receive a premature TCP RST (`502 Bad Gateway`).
    private func sendFinalAndClose(connection: NWConnection,
                                   data: Data?,
                                   onFinish: (() -> Void)? = nil) {
        connection.send(
            content: data,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                onFinish?()
                self?.serverQueue.asyncAfter(deadline: .now() + 0.5) {
                    connection.cancel()
                }
            }
        )
    }

    private static func computeStrongETag(forPath path: String, fallbackSize: UInt64) -> String {
        var st = stat()
        if stat(path, &st) == 0 {
            let mtimeNs = Int64(st.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(st.st_mtimespec.tv_nsec)
            return TailscaleFileShareSupport.strongETag(
                inode: UInt64(st.st_ino),
                fileSize: UInt64(max(0, st.st_size)),
                mtimeNs: mtimeNs
            )
        }
        return TailscaleFileShareSupport.strongETag(inode: 0, fileSize: fallbackSize, mtimeNs: 0)
    }

    private func sendJSONResponse(connection: NWConnection, status: String, bodyData: Data) {
        let headers = [
            "HTTP/1.1 \(status)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(bodyData.count)",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store, private, no-transform",
            "Referrer-Policy: no-referrer",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var payload = Data(headers.utf8)
        payload.append(bodyData)
        sendFinalAndClose(connection: connection, data: payload)
    }

    private func sendHTMLResponse(connection: NWConnection, status: String, html: String) {
        let bodyData = Data(html.utf8)
        let lines = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(bodyData.count)",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store, private",
            "Referrer-Policy: no-referrer",
            "Content-Security-Policy: default-src 'none'; connect-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'self'",
            "Connection: close",
        ]
        var payload = Data((lines + ["", ""]).joined(separator: "\r\n").utf8)
        payload.append(bodyData)
        sendFinalAndClose(connection: connection, data: payload)
    }

    private func completeInFlight(token: String, claimedDownload: Bool) {
        var removedArchivePath: String?
        var shouldTeardown = false

        stateLock.lock()
        if var item = shareTable[token] {
            if claimedDownload && item.inFlightDownloads > 0 {
                item.inFlightDownloads -= 1
            }
            if (item.oneTimeOnly && item.consumed && item.inFlightDownloads == 0)
                || (item.isExpired && item.inFlightDownloads == 0) {
                shareTable.removeValue(forKey: token)
                if item.isTemporaryArchive {
                    removedArchivePath = item.servedPath
                }
            } else {
                shareTable[token] = item
            }
        }
        shouldTeardown = shareTable.isEmpty
        stateLock.unlock()

        if let path = removedArchivePath {
            try? FileManager.default.removeItem(atPath: path)
        }
        publishSnapshot()
        if shouldTeardown {
            cliQueue.async { [weak self] in
                guard let self, self.currentShareCount() == 0 else { return }
                self.teardownServerAndMountOnCLIQueue()
            }
        }
    }

    private func sendSimpleResponse(connection: NWConnection,
                                    status: String,
                                    extraHeaders: [String: String] = [:],
                                    body: String) {
        let bodyData = Data(body.utf8)
        var lines = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(bodyData.count)",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        for (k, v) in extraHeaders {
            lines.append("\(k): \(v)")
        }
        var payload = Data((lines + ["", ""]).joined(separator: "\r\n").utf8)
        payload.append(bodyData)
        sendFinalAndClose(connection: connection, data: payload)
    }

    // MARK: - Expiry Timer & State Helpers

    private func startExpiryTimerIfNeeded() {
        guard expiryTimer == nil else { return }
        let t = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.sweepExpiredShares()
        }
        t.tolerance = 1.0
        RunLoop.main.add(t, forMode: .common)
        expiryTimer = t
    }

    private func stopExpiryTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }

    private func sweepExpiredShares() {
        let now = Date()
        var expiredArchives: [String] = []
        var changed = false
        var nowEmpty = false

        stateLock.lock()
        for (key, item) in shareTable where item.expiresAt.map({ now >= $0 }) == true && item.inFlightDownloads == 0 {
            shareTable.removeValue(forKey: key)
            if item.isTemporaryArchive { expiredArchives.append(item.servedPath) }
            changed = true
        }
        nowEmpty = shareTable.isEmpty
        stateLock.unlock()

        for path in expiredArchives {
            try? FileManager.default.removeItem(atPath: path)
        }
        if changed {
            publishSnapshot()
        } else if !activeShares.isEmpty {
            objectWillChange.send()
        }
        if nowEmpty && activeMount != nil {
            cliQueue.async { [weak self] in
                guard let self, self.currentShareCount() == 0 else { return }
                self.teardownServerAndMountOnCLIQueue()
            }
        }
    }

    private func checkAutoTeardownIfEmpty() {
        if currentShareCount() == 0 {
            cliQueue.async { [weak self] in
                guard let self, self.currentShareCount() == 0 else { return }
                self.teardownServerAndMountOnCLIQueue()
            }
        }
    }

    private func currentShareCount() -> Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return shareTable.count
    }

    private func currentShareGeneration() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return shareGeneration
    }

    private func bumpGenerationAndDrainAllShares() -> [TailscaleSharedFileItem] {
        stateLock.lock()
        shareGeneration &+= 1
        let items = Array(shareTable.values)
        shareTable.removeAll()
        stateLock.unlock()
        return items
    }

    private func publishSnapshot() {
        stateLock.lock()
        let sorted = shareTable.values.sorted { $0.createdAt > $1.createdAt }
        stateLock.unlock()
        DispatchQueue.main.async {
            self.activeShares = sorted
        }
    }

    private func finishWithError(_ message: String) {
        DispatchQueue.main.async {
            self.isBusy = false
            self.lastError = message
        }
    }

    private func loadCurrentMount() -> TailscaleShareMountRecord? {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.tailscaleShareActiveMount) else {
            return nil
        }
        return try? JSONDecoder().decode(TailscaleShareMountRecord.self, from: data)
    }

    private func saveCurrentMount(_ record: TailscaleShareMountRecord) {
        if let data = try? JSONEncoder().encode(record) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.tailscaleShareActiveMount)
        }
    }

    private func clearCurrentMount() {
        UserDefaults.standard.removeObject(forKey: DefaultsKey.tailscaleShareActiveMount)
    }

    private static func archiveFolderToCache(folderURL: URL) -> URL? {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite", isDirectory: true)
            .appendingPathComponent("tailscale-shares", isDirectory: true)
        guard let base else { return nil }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let zipURL = base.appendingPathComponent("\(UUID().uuidString)-\(folderURL.lastPathComponent).zip")
        let ok = runProcess(
            executable: "/usr/bin/ditto",
            arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", folderURL.path, zipURL.path],
            timeout: 120.0
        )
        if !ok {
            try? FileManager.default.removeItem(at: zipURL)
            return nil
        }
        return zipURL
    }

    private static func archiveMultipleItemsToCache(urls: [URL]) -> URL? {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite", isDirectory: true)
            .appendingPathComponent("tailscale-shares", isDirectory: true)
        guard let base else { return nil }
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        let stagingDir = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
        let zipURL = base.appendingPathComponent("\(UUID().uuidString)-shared-items.zip")
        defer { try? fm.removeItem(at: stagingDir) }
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            var usedNames: Set<String> = []
            for url in urls {
                let rawName = url.lastPathComponent
                let ext = url.pathExtension
                let stem = ext.isEmpty ? rawName : url.deletingPathExtension().lastPathComponent
                var name = rawName
                var idx = 2
                while usedNames.contains(name.lowercased()) {
                    name = ext.isEmpty ? "\(stem)-\(idx)" : "\(stem)-\(idx).\(ext)"
                    idx += 1
                }
                usedNames.insert(name.lowercased())
                try fm.copyItem(at: url, to: stagingDir.appendingPathComponent(name))
            }
        } catch {
            return nil
        }
        let ok = runProcess(
            executable: "/usr/bin/ditto",
            arguments: ["-c", "-k", "--sequesterRsrc", stagingDir.path, zipURL.path],
            timeout: 120.0
        )
        if !ok {
            try? fm.removeItem(at: zipURL)
            return nil
        }
        return zipURL
    }

    private static func resolveCLIPath() -> String? {
        TailscaleQuickSupport.cliSearchPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func runProcessOutput(executable: String,
                                         arguments: [String],
                                         timeout: TimeInterval) -> (status: Int32, stdout: Data?, stderr: Data?) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return (-1, nil, nil)
        }
        let done = DispatchSemaphore(value: 0)
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        DispatchQueue.global(qos: .utility).async {
            proc.waitUntilExit()
            group.wait()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return (-1, nil, nil)
        }
        return (proc.terminationStatus, outData, errData)
    }

    private static func runProcess(executable: String, arguments: [String], timeout: TimeInterval) -> Bool {
        runProcessOutput(executable: executable, arguments: arguments, timeout: timeout).status == 0
    }
}
