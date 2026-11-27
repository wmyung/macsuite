// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreImage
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

/// Temporary file sharing over Tailscale Funnel (public HTTPS) or Tailscale Serve (tailnet HTTPS).
/// Serves only explicitly registered files via a loopback-only `NWListener` with 128-bit random URLs,
/// streaming chunked I/O, strict one-time download enforcement, connection caps + read timeouts,
/// link-preview bot protection, and fail-closed non-destructive Tailscale mount management.
final class TailscaleFileShareService: ObservableObject {
    static let shared = TailscaleFileShareService()

    private static let maxConcurrentConnections = 32
    private static let headerReadTimeoutSeconds: TimeInterval = 10.0
    private static let cliQueueKey = DispatchSpecificKey<Bool>()

    @Published private(set) var activeShares: [TailscaleSharedFileItem] = []
    @Published private(set) var isBusy = false
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?
    @Published private(set) var activeMount: TailscaleShareMountRecord?

    private let serverQueue = DispatchQueue(label: "com.wmyung.macsuite.tailscale-share.server", qos: .userInitiated)
    private let cliQueue = DispatchQueue(label: "com.wmyung.macsuite.tailscale-share.cli", qos: .userInitiated)
    private let stateLock = NSLock()
    private var shareTable: [String: TailscaleSharedFileItem] = [:]
    private var shareGeneration: UInt64 = 0
    private var activeConnections = 0

    // Owned exclusively by `cliQueue`:
    private var listener: NWListener?
    private var localPort: UInt16 = 0
    private var mountedRecord: TailscaleShareMountRecord?
    private var mountedLocalPort: UInt16 = 0
    private var mountGuard: TailscaleShareMountGuard?

    private var expiryTimer: Timer?

    private init() {
        cliQueue.setSpecific(key: Self.cliQueueKey, value: true)
    }

    /// Removes any `/macsuite-share` mount persisted from a previous crashed run.
    /// Keeps the persisted record intact if unmount fails so the next launch can retry.
    /// Returns `true` if no mount existed or the mount is confirmed removed.
    @discardableResult
    static func cleanupOrphanedMountSync(defaults: UserDefaults = .standard) -> Bool {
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

    /// Creates a temporary Tailscale HTTPS URL for a file or folder and copies it to the clipboard.
    func shareFile(url: URL,
                   scope: TailscaleShareScope,
                   ttl: TailscaleShareTTL,
                   oneTimeOnly: Bool) {
        guard !isBusy else { return }
        lastError = nil
        lastMessage = nil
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
                                 expectedGeneration: UInt64) {
        let isKo = L10n.shared.language == .ko
        guard expectedGeneration == currentShareGeneration() else {
            DispatchQueue.main.async { self.isBusy = false }
            return
        }
        guard let cli = Self.resolveCLIPath() else {
            finishWithError(isKo
                            ? "Tailscale CLI를 찾지 못했습니다. Tailscale 앱 또는 brew install tailscale을 설치해 주세요."
                            : "Tailscale CLI not found. Install Tailscale first.")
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
        if isDir.boolValue {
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
            DispatchQueue.main.async { self.isBusy = false }
            return
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: servedURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            finishWithError(isKo ? "파일 크기를 읽을 수 없습니다." : "Could not read file attributes.")
            return
        }

        // 2. Discover MagicDNS name (`Self.DNSName`) from `tailscale status --json`.
        guard let statusData = Self.runProcessOutput(executable: cli, arguments: ["status", "--json"], timeout: 4.0).stdout,
              let snapshot = TailscaleQuickSupport.parseStatusJSON(statusData),
              let selfNode = snapshot.selfNode,
              !selfNode.dnsName.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).isEmpty else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            finishWithError(isKo
                            ? "Tailscale MagicDNS 이름을 확인할 수 없습니다. Tailscale에 로그인되어 있는지 확인해 주세요."
                            : "Could not read Tailscale MagicDNS hostname. Ensure Tailscale is connected.")
            return
        }
        let dnsName = selfNode.dnsName.trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        // 3. Ensure loopback HTTP server is listening.
        guard let boundPort = ensureLoopbackServerRunningOnCLIQueue() else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            finishWithError(isKo ? "로컬 파일 서버 시작에 실패했습니다." : "Failed to start local loopback file server.")
            return
        }

        // 4. Mount or reuse our isolated `/macsuite-share` Tailscale Serve/Funnel route.
        let mountResult = ensureTailscaleMountOnCLIQueue(cli: cli, requestedScope: scope, localPort: boundPort)
        let mount: TailscaleShareMountRecord
        switch mountResult {
        case .success(let record):
            mount = record
        case .failure(let errorMsg):
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            if currentShareCount() == 0 {
                teardownServerAndMountOnCLIQueue()
            }
            finishWithError(errorMsg)
            return
        }

        // Abort cleanly if stopAll/shutdown fired while CLI was mounting.
        guard expectedGeneration == currentShareGeneration() else {
            if isTempArchive { try? FileManager.default.removeItem(at: servedURL) }
            if currentShareCount() == 0 {
                teardownServerAndMountOnCLIQueue()
            }
            DispatchQueue.main.async { self.isBusy = false }
            return
        }

        // 5. Register 128-bit cryptographic token + build HTTPS link.
        let token = TailscaleFileShareSupport.generateSecureToken(byteCount: 16)
        guard let shareURL = TailscaleFileShareSupport.buildShareURL(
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

        let now = Date()
        let item = TailscaleSharedFileItem(
            id: token,
            displayName: displayName,
            sourcePath: url.path,
            servedPath: servedURL.path,
            isTemporaryArchive: isTempArchive,
            fileSize: fileSize,
            shareURL: shareURL,
            scope: mount.scope,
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
            DispatchQueue.main.async { self.isBusy = false }
            return
        }

        DispatchQueue.main.async {
            self.isBusy = false
            self.activeMount = mount
            self.startExpiryTimerIfNeeded()
            self.publishSnapshot()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(shareURL.absoluteString, forType: .string)
            if ttl.isUnlimited {
                self.lastMessage = isKo
                    ? "임시 Tailscale 링크를 생성하고 클립보드에 복사했습니다 (수동 중지 전까지 유지)."
                    : "Created temporary Tailscale link and copied it to clipboard (active until manually stopped)."
            } else {
                self.lastMessage = isKo
                    ? "임시 Tailscale 링크를 생성하고 클립보드에 복사했습니다 (\(ttl.label(korean: true)) 후 자동 만료)."
                    : "Created temporary Tailscale link and copied it to clipboard (expires in \(ttl.label(korean: false)))."
            }
        }
    }

    private enum MountOutcome {
        case success(TailscaleShareMountRecord)
        case failure(String)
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
                                : "Active \(live.scope == .funnel ? "Public Funnel" : "Tailnet-only") links are running. Stop existing links before switching share scope.")
            }
            guard unmountOnlyOnCLIQueue(cli: cli, record: live) else {
                return .failure(isKo
                                ? "이전 Tailscale 공유 마운트 해제에 실패해 새 마운트를 중단했습니다. Tailscale 연결을 확인한 뒤 다시 시도해 주세요."
                                : "Failed to unmount previous Tailscale share; aborting new mount so recovery state is preserved.")
            }
        } else if let stale = loadCurrentMount() {
            guard unmountOnlyOnCLIQueue(cli: cli, record: stale) else {
                return .failure(isKo
                                ? "이전 실행에서 남은 Tailscale 공유 마운트 해제에 실패했습니다. 잠시 후 다시 시도해 주세요."
                                : "Failed to clean up a previous Tailscale share mount; aborting so recovery state is preserved.")
            }
        }

        let statusOut = Self.runProcessOutput(executable: cli, arguments: ["serve", "status", "--json"], timeout: 4.0)
        guard statusOut.status == 0, let statusJSON = statusOut.stdout else {
            return .failure(isKo
                            ? "기존 Tailscale Serve 상태를 확인할 수 없어 안전을 위해 공유를 중단했습니다. Tailscale 연결 상태를 확인해 주세요."
                            : "Could not read current Tailscale Serve status; refusing to mount so existing routes stay protected.")
        }

        let persistedOwner = loadCurrentMount()
        guard let httpsPort = TailscaleFileShareSupport.selectSafeHTTPSPort(
            serveStatusJSON: statusJSON,
            ownedRecord: persistedOwner
        ) else {
            return .failure(isKo
                            ? "Tailscale Funnel/Serve에 사용할 빈 HTTPS 포트(8443, 10000, 443)가 모두 사용 중입니다."
                            : "All Tailscale Funnel/Serve HTTPS ports (8443, 10000, 443) are already in use.")
        }

        let args = TailscaleFileShareSupport.mountArguments(
            scope: requestedScope,
            httpsPort: httpsPort,
            localPort: localPort,
            mountPath: TailscaleFileShareSupport.mountPath
        )
        let res = Self.runProcessOutput(executable: cli, arguments: args, timeout: 10.0)
        guard res.status == 0 else {
            let errText = String(decoding: res.stderr ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if requestedScope == .funnel {
                return .failure(isKo
                                ? "Tailscale Funnel을 켤 수 없습니다. Tailscale 관리 콘솔에서 Funnel·HTTPS가 허용되어 있는지 확인하거나 ‘Tailnet 전용’ 모드를 선택해 주세요. (\(errText.prefix(160)))"
                                : "Could not enable Tailscale Funnel. Enable Funnel & HTTPS in your Tailscale admin console or switch to Tailnet-only mode. (\(errText.prefix(160)))")
            }
            return .failure(isKo
                            ? "Tailscale Serve 설정에 실패했습니다. HTTPS 인증서 기능이 켜져 있는지 확인해 주세요. (\(errText.prefix(160)))"
                            : "Could not configure Tailscale Serve. Ensure HTTPS certificates are enabled on your tailnet. (\(errText.prefix(160)))")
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
            self?.handleIncomingConnection(connection)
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

    private func handleIncomingConnection(_ connection: NWConnection) {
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
        readHTTPRequestHeaders(connection: connection, buffer: Data(), timeoutWork: timeoutWork)
    }

    private func readHTTPRequestHeaders(connection: NWConnection, buffer: Data, timeoutWork: DispatchWorkItem) {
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
                self.dispatchHTTPRequest(connection: connection, rawHeaders: accumulated)
            } else {
                self.readHTTPRequestHeaders(connection: connection, buffer: accumulated, timeoutWork: timeoutWork)
            }
        }
    }

    private func dispatchHTTPRequest(connection: NWConnection, rawHeaders: Data) {
        guard let req = TailscaleFileShareSupport.parseHTTPRequest(rawHeaders) else {
            sendSimpleResponse(connection: connection, status: "400 Bad Request", body: "Bad Request\n")
            return
        }
        guard req.method == "GET" || req.method == "HEAD" else {
            sendSimpleResponse(connection: connection, status: "405 Method Not Allowed",
                               extraHeaders: ["Allow": "GET, HEAD"], body: "Method Not Allowed\n")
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

        let isHead = (req.method == "HEAD")
        let rangeHeader = req.headers["range"]

        // Atomic lookup + expiry + strict one-time claim under lock.
        // For `oneTimeOnly`, ANY GET (regardless of Range header) consumes the token so
        // `Range: bytes=1-` can never bypass the one-time limit.
        let lookup: (item: TailscaleSharedFileItem?, expired: Bool, claimedDownload: Bool) = {
            stateLock.lock()
            defer { stateLock.unlock() }
            guard let matchedKey = shareTable.keys.first(where: { TailscaleFileShareSupport.constantTimeEquals($0, token) }),
                  var item = shareTable[matchedKey] else {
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
        // One-time links always serve a single full stream (`Accept-Ranges: none`) so partial
        // range probing can never bypass single-download semantics.
        let range: TailscaleByteRange? = item.oneTimeOnly
            ? nil
            : TailscaleFileShareSupport.parseRangeHeader(rangeHeader, fileSize: totalSize)
        if !item.oneTimeOnly && rangeHeader != nil && range == nil && totalSize > 0 {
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
            "Accept-Ranges: \(item.oneTimeOnly ? "none" : "bytes")",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store, private",
            "Referrer-Policy: no-referrer",
            "Content-Security-Policy: default-src 'none'",
            "Connection: close",
        ]

        let headerData = Data(([statusLine] + headerLines + ["", ""]).joined(separator: "\r\n").utf8)

        if isHead || bytesToSend == 0 {
            try? handle.close()
            connection.send(content: headerData, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                self?.completeInFlight(token: item.id, claimedDownload: lookup.claimedDownload)
            })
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
            connection.cancel()
            completeInFlight(token: token, claimedDownload: claimedDownload)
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
            connection.cancel()
            completeInFlight(token: token, claimedDownload: claimedDownload)
            return
        }
        let nextRemaining = remaining - UInt64(chunk.count)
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
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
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
