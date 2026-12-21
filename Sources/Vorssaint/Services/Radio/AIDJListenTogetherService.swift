// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreImage
import Darwin
import Foundation
import Network

/// Hosts a synchronized live AI DJ Listen-Together room over Cloudflare Quick Tunnel
/// (`https://<random>.trycloudflare.com/r/<secret-token>`) or local Wi-Fi so friends can open
/// one link in any mobile/desktop browser and hear the exact same music & AI DJ voice in sync.
final class AIDJListenTogetherService: ObservableObject {
    static let shared = AIDJListenTogetherService()

    @Published private(set) var isHosting: Bool = false
    @Published private(set) var isStarting: Bool = false
    @Published private(set) var shareURLString: String?
    @Published private(set) var qrCodeImage: NSImage?
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?
    @Published private(set) var listenerCount: Int = 0
    @Published private(set) var recentReactions: [AIDJListenTogetherReaction] = []
    @Published private(set) var recentFriendRequestNotice: String?

    @Published var transport: AIDJListenTogetherTransport {
        didSet {
            UserDefaults.standard.set(transport.rawValue, forKey: DefaultsKey.aiPlaylistListenTogetherTransport)
        }
    }

    @Published var allowFriendRequests: Bool {
        didSet {
            UserDefaults.standard.set(allowFriendRequests, forKey: DefaultsKey.aiPlaylistListenTogetherAllowRequests)
            stateLock.lock()
            lockedState.allowFriendRequests = allowFriendRequests
            stateLock.unlock()
        }
    }

    // MARK: - Private Runtime State

    private let serverQueue = DispatchQueue(label: "com.wmyung.macsuite.dj-listen-together.http", qos: .userInitiated)
    private let tunnelQueue = DispatchQueue(label: "com.wmyung.macsuite.dj-listen-together.tunnel", qos: .userInitiated)
    private let serverQueueKey = DispatchSpecificKey<UInt8>()
    private let stateLock = NSLock()
    private let tunnelProcessLock = NSLock()

    private var lockedState: AIDJListenTogetherBroadcastState
    private var lockedCurrentAudioFileURL: URL?
    private var lockedRoomToken: String = ""
    private var lockedActiveTransport: AIDJListenTogetherTransport = .cloudflareQuickTunnel
    private var lockedListeners: [String: Date] = [:]
    private var lockedReactions: [AIDJListenTogetherReaction] = []
    private var lockedNextReactionID: UInt64 = 1
    private var lockedReactionLimiter = AIDJListenTogetherSupport.SlidingRateLimiter(maxEvents: 8, windowSeconds: 10)
    private var lockedRequestLimiter = AIDJListenTogetherSupport.SlidingRateLimiter(maxEvents: 2, windowSeconds: 90)
    private var lockedGlobalRequestLimiter = AIDJListenTogetherSupport.SlidingRateLimiter(maxEvents: 6, windowSeconds: 90)
    private var lockedSessionGeneration: UInt64 = 0

    private var listener: NWListener?
    private var boundPort: UInt16 = 0
    private var cloudflaredProcess: Process?
    private var cloudflaredLogPipe: Pipe?
    private var cloudflaredEmptyConfigURL: URL?
    private var listenerPruneTimer: Timer?
    private var terminateObserver: NSObjectProtocol?

    private init() {
        let savedTransport = AIDJListenTogetherTransport.sanitized(
            UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistListenTogetherTransport)
        )
        let savedAllowReq: Bool
        if UserDefaults.standard.object(forKey: DefaultsKey.aiPlaylistListenTogetherAllowRequests) != nil {
            savedAllowReq = UserDefaults.standard.bool(forKey: DefaultsKey.aiPlaylistListenTogetherAllowRequests)
        } else {
            savedAllowReq = true
        }
        self.transport = savedTransport
        self.allowFriendRequests = savedAllowReq
        self.lockedState = .idle(allowFriendRequests: savedAllowReq)
        self.serverQueue.setSpecific(key: serverQueueKey, value: 1)

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.stopHostingSync()
        }
    }

    // MARK: - Host Broadcast State Sync (called by AIPlaylistService on Main Thread)

    func updateMusicPlayback(
        audioFileURL: URL,
        track: AIPlaylistTrack,
        playlistTitle: String,
        isPlaying: Bool,
        positionSeconds: Double,
        fileOffsetSeconds: Double,
        durationSeconds: Double,
        upNext: [AIPlaylistTrack],
        bumpRevision: Bool
    ) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let thumb = AIDJListenTogetherSupport.sanitizedThumbnailURL(track.thumbnailURL)
        let nextList = upNext.prefix(3).map {
            AIDJListenTogetherMediaTrackSummary(
                id: $0.id,
                title: $0.title,
                artist: $0.artist.isEmpty ? $0.channel : $0.artist,
                durationSeconds: $0.durationSeconds
            )
        }

        stateLock.lock()
        let fileChanged = (lockedCurrentAudioFileURL?.standardizedFileURL != audioFileURL.standardizedFileURL)
            || lockedState.mediaKind != "music"
            || lockedState.trackTitle != track.title
            || abs(lockedState.fileOffsetSeconds - fileOffsetSeconds) > 0.25
        if bumpRevision || fileChanged || lockedState.mediaRevision == 0 {
            lockedState.mediaRevision &+= 1
        }
        lockedCurrentAudioFileURL = audioFileURL
        lockedState.mediaKind = "music"
        lockedState.isPlaying = isPlaying
        lockedState.positionSeconds = max(0, positionSeconds)
        lockedState.fileOffsetSeconds = max(0, fileOffsetSeconds)
        lockedState.durationSeconds = max(0, durationSeconds)
        lockedState.stateTimestampMs = nowMs
        lockedState.playlistTitle = playlistTitle
        lockedState.trackTitle = track.title
        lockedState.trackArtist = track.artist.isEmpty ? track.channel : track.artist
        lockedState.thumbnailURL = thumb
        lockedState.djSpeaker = ""
        lockedState.djSubtitle = ""
        lockedState.upNext = nextList
        stateLock.unlock()
    }

    func updateDJSpeech(
        wavURL: URL,
        speaker: String,
        subtitle: String,
        playlistTitle: String,
        isPlaying: Bool,
        positionSeconds: Double,
        durationSeconds: Double,
        upNext: [AIPlaylistTrack]
    ) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let nextList = upNext.prefix(3).map {
            AIDJListenTogetherMediaTrackSummary(
                id: $0.id,
                title: $0.title,
                artist: $0.artist.isEmpty ? $0.channel : $0.artist,
                durationSeconds: $0.durationSeconds
            )
        }

        stateLock.lock()
        let fileChanged = (lockedCurrentAudioFileURL?.standardizedFileURL != wavURL.standardizedFileURL)
            || lockedState.mediaKind != "dj"
        if fileChanged || lockedState.mediaRevision == 0 || (isPlaying && positionSeconds <= 0.05) {
            lockedState.mediaRevision &+= 1
        }
        lockedCurrentAudioFileURL = wavURL
        lockedState.mediaKind = "dj"
        lockedState.isPlaying = isPlaying
        lockedState.positionSeconds = max(0, positionSeconds)
        lockedState.fileOffsetSeconds = 0
        lockedState.durationSeconds = max(0, durationSeconds)
        lockedState.stateTimestampMs = nowMs
        lockedState.playlistTitle = playlistTitle
        lockedState.trackTitle = speaker.isEmpty ? "AI DJ" : "\(speaker) · On Air"
        lockedState.trackArtist = playlistTitle
        lockedState.thumbnailURL = ""
        lockedState.djSpeaker = speaker
        lockedState.djSubtitle = subtitle
        lockedState.upNext = nextList
        stateLock.unlock()
    }

    func updatePlayPauseOrSeek(isPlaying: Bool, positionSeconds: Double) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        stateLock.lock()
        guard lockedState.mediaKind != "idle" else {
            stateLock.unlock()
            return
        }
        lockedState.isPlaying = isPlaying
        lockedState.positionSeconds = max(0, positionSeconds)
        lockedState.stateTimestampMs = nowMs
        stateLock.unlock()
    }

    func markIdle() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        stateLock.lock()
        lockedCurrentAudioFileURL = nil
        lockedState.mediaKind = "idle"
        lockedState.isPlaying = false
        lockedState.positionSeconds = 0
        lockedState.fileOffsetSeconds = 0
        lockedState.durationSeconds = 0
        lockedState.stateTimestampMs = nowMs
        lockedState.djSpeaker = ""
        lockedState.djSubtitle = ""
        stateLock.unlock()
    }

    // MARK: - Hosting Lifecycle

    func startHosting() {
        guard !isHosting && !isStarting else { return }
        let isKo = L10n.shared.language == .ko
        let selectedTransport = transport

        isStarting = true
        lastError = nil
        shareURLString = nil
        qrCodeImage = nil
        recentFriendRequestNotice = nil
        statusMessage = isKo
            ? (selectedTransport == .cloudflareQuickTunnel ? "라이브 서버 및 Cloudflare URL 준비 중…" : "로컬 Wi-Fi 라이브 서버 시작 중…")
            : (selectedTransport == .cloudflareQuickTunnel ? "Starting live server & Cloudflare URL…" : "Starting local Wi-Fi live server…")

        let token = AIDJListenTogetherSupport.generateRoomToken()
        stateLock.lock()
        lockedSessionGeneration &+= 1
        let gen = lockedSessionGeneration
        lockedRoomToken = token
        lockedActiveTransport = selectedTransport
        lockedListeners.removeAll()
        lockedReactions.removeAll()
        stateLock.unlock()

        // Seed state from any track already playing in AIPlaylistService
        AIPlaylistService.shared.syncCurrentPlaybackToListenTogether()

        let bindIP: String
        if selectedTransport == .localWiFi {
            guard let lanIP = TailscaleDisplayService.resolveActivePrivateLANIPv4() else {
                isStarting = false
                statusMessage = nil
                lastError = isKo
                    ? "활성화된 로컬 Wi-Fi IP 주소를 찾지 못했습니다. Wi-Fi 연결을 확인하거나 Cloudflare 공개 URL 모드를 사용해 주세요."
                    : "Could not find an active local Wi-Fi IPv4 address. Check Wi-Fi or use Cloudflare Public URL mode."
                return
            }
            bindIP = lanIP
        } else {
            bindIP = "127.0.0.1"
        }

        startHTTPServer(bindIP: bindIP, generation: gen) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let err):
                DispatchQueue.main.async {
                    guard self.currentGeneration() == gen else { return }
                    self.isStarting = false
                    self.isHosting = false
                    self.statusMessage = nil
                    self.lastError = err.localizedDescription
                }
            case .success(let port):
                if selectedTransport == .localWiFi {
                    guard let base = URL(string: "http://\(bindIP):\(port)") else { return }
                    let fullURL = AIDJListenTogetherSupport.shareURLString(baseURL: base, roomToken: token)
                    DispatchQueue.main.async {
                        guard self.currentGeneration() == gen else { return }
                        self.isStarting = false
                        self.isHosting = true
                        self.shareURLString = fullURL
                        self.qrCodeImage = Self.makeQRCodeImage(for: fullURL)
                        self.statusMessage = isKo
                            ? "같은 Wi-Fi 라이브 방송이 열렸습니다. 링크를 친구에게 보내 보세요."
                            : "Local Wi-Fi live room is ready. Share the link with friends."
                        self.startListenerPruneTimer()
                    }
                } else {
                    self.tunnelQueue.async {
                        self.launchCloudflareTunnel(localPort: port, roomToken: token, generation: gen, isKo: isKo)
                    }
                }
            }
        }
    }

    func stopHosting() {
        let isKo = L10n.shared.language == .ko
        stateLock.lock()
        lockedSessionGeneration &+= 1
        lockedRoomToken = ""
        lockedListeners.removeAll()
        lockedReactions.removeAll()
        stateLock.unlock()

        listenerPruneTimer?.invalidate()
        listenerPruneTimer = nil

        isStarting = false
        isHosting = false
        shareURLString = nil
        qrCodeImage = nil
        listenerCount = 0
        recentReactions = []
        recentFriendRequestNotice = nil
        lastError = nil
        statusMessage = isKo ? "라이브 함께 듣기가 종료되었습니다." : "Live Listen Together stopped."

        let detachedTunnel = detachCloudflareResources()
        serverQueue.async { [weak self] in
            self?.listener?.cancel()
            self?.listener = nil
            self?.boundPort = 0
        }
        DispatchQueue.global(qos: .userInitiated).async {
            Self.terminateCloudflareResources(detachedTunnel, maxWaitSeconds: 1.5)
        }
    }

    private func onServerQueueSync(_ block: () -> Void) {
        if DispatchQueue.getSpecific(key: serverQueueKey) != nil {
            block()
        } else {
            serverQueue.sync(execute: block)
        }
    }

    func stopHostingSync() {
        stateLock.lock()
        lockedSessionGeneration &+= 1
        lockedRoomToken = ""
        lockedListeners.removeAll()
        lockedReactions.removeAll()
        lockedCurrentAudioFileURL = nil
        lockedState = .idle(allowFriendRequests: lockedState.allowFriendRequests)
        stateLock.unlock()

        onServerQueueSync {
            self.listener?.cancel()
            self.listener = nil
            self.boundPort = 0
        }
        // Detach and terminate any running cloudflared process atomically under tunnelProcessLock
        // without blocking on tunnelQueue (which may be awaiting a 90s cloudflared auto-install).
        stopCloudflareTunnel(maxWaitSeconds: 0.4)

        let resetUI = {
            self.listenerPruneTimer?.invalidate()
            self.listenerPruneTimer = nil
            self.isStarting = false
            self.isHosting = false
            self.shareURLString = nil
            self.qrCodeImage = nil
            self.listenerCount = 0
            self.recentReactions = []
            self.recentFriendRequestNotice = nil
            self.lastError = nil
            self.statusMessage = nil
        }
        if Thread.isMainThread {
            resetUI()
        } else {
            DispatchQueue.main.async(execute: resetUI)
        }
    }

    func copyShareURLToPasteboard() {
        guard let url = shareURLString, !url.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url, forType: .string)
        let isKo = L10n.shared.language == .ko
        statusMessage = isKo ? "라이브 링크를 클립보드에 복사했습니다!" : "Copied live share URL to clipboard!"
    }

    func rotateRoomURL() {
        guard isHosting else { return }
        stopHosting()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.startHosting()
        }
    }

    private func currentGeneration() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lockedSessionGeneration
    }

    private func startListenerPruneTimer() {
        listenerPruneTimer?.invalidate()
        let timer = Timer(timeInterval: 4.0, repeats: true) { [weak self] _ in
            self?.pruneStaleListeners()
        }
        RunLoop.main.add(timer, forMode: .common)
        listenerPruneTimer = timer
    }

    private func pruneStaleListeners() {
        let cutoff = Date().addingTimeInterval(-AIDJListenTogetherSupport.listenerTTLSeconds)
        stateLock.lock()
        lockedListeners = lockedListeners.filter { $0.value >= cutoff }
        let count = lockedListeners.count
        let reactions = lockedReactions
        stateLock.unlock()
        DispatchQueue.main.async {
            self.listenerCount = count
            self.recentReactions = reactions
        }
    }

    // MARK: - Cloudflare Quick Tunnel (reuses MacSuite's SHA-256 verified cloudflared)

    private func launchCloudflareTunnel(localPort: UInt16, roomToken: String, generation: UInt64, isKo: Bool) {
        stopCloudflareTunnel()
        guard currentGeneration() == generation else { return }

        let cfBin: String
        if let existing = TailscaleFileShareService.resolveCloudflaredPath() {
            cfBin = existing
        } else {
            DispatchQueue.main.async {
                guard self.currentGeneration() == generation else { return }
                self.statusMessage = isKo
                    ? "Cloudflare 엔진(cloudflared) 자동 설치 중…"
                    : "Installing Cloudflare Quick Tunnel engine…"
            }
            let sem = DispatchSemaphore(value: 0)
            let pathLock = NSLock()
            var installedPath: String?
            TailscaleFileShareService.shared.installCloudflaredAsync { path in
                pathLock.lock()
                installedPath = path
                pathLock.unlock()
                sem.signal()
            }
            let installDeadline = Date().addingTimeInterval(90.0)
            while Date() < installDeadline {
                if currentGeneration() != generation { return }
                if sem.wait(timeout: .now() + 0.25) == .success { break }
            }
            guard currentGeneration() == generation else { return }
            pathLock.lock()
            let capturedPath = installedPath
            pathLock.unlock()
            guard let resolved = capturedPath ?? TailscaleFileShareService.resolveCloudflaredPath() else {
                DispatchQueue.main.async {
                    guard self.currentGeneration() == generation else { return }
                    self.stopHosting()
                    self.lastError = isKo
                        ? "Cloudflare 엔진(cloudflared) 설치에 실패했습니다. 인터넷 연결을 확인하거나 ‘같은 Wi-Fi’ 모드를 사용해 주세요."
                        : "Failed to install cloudflared. Check your internet connection or use Same Wi-Fi mode."
                }
                return
            }
            cfBin = resolved
        }

        let attempts: [(forceHTTP2: Bool, label: String)] = [
            (false, isKo ? "Cloudflare 공개 라이브 URL 생성 중…" : "Opening Cloudflare Quick Tunnel…"),
            (true, isKo ? "HTTP/2 폴백 모드로 Cloudflare 재연결 중…" : "Retrying Cloudflare Quick Tunnel via HTTP/2…"),
        ]

        for attempt in attempts {
            guard currentGeneration() == generation else { return }
            DispatchQueue.main.async {
                guard self.currentGeneration() == generation else { return }
                self.statusMessage = attempt.label
            }
            if let tunnelBaseURL = runCloudflaredAttempt(executable: cfBin, localPort: localPort, forceHTTP2: attempt.forceHTTP2, generation: generation) {
                guard currentGeneration() == generation else {
                    stopCloudflareTunnel()
                    return
                }
                let fullURL = AIDJListenTogetherSupport.shareURLString(baseURL: tunnelBaseURL, roomToken: roomToken)
                DispatchQueue.main.async {
                    guard self.currentGeneration() == generation else { return }
                    self.isStarting = false
                    self.isHosting = true
                    self.shareURLString = fullURL
                    self.qrCodeImage = Self.makeQRCodeImage(for: fullURL)
                    self.lastError = nil
                    self.statusMessage = isKo
                        ? "Cloudflare 라이브 URL이 열렸습니다! 친구에게 공유하면 브라우저에서 바로 같이 들을 수 있어요."
                        : "Cloudflare live URL is ready! Share it with friends to listen together in any browser."
                    self.startListenerPruneTimer()
                }
                return
            }
            stopCloudflareTunnel()
        }

        DispatchQueue.main.async {
            guard self.currentGeneration() == generation else { return }
            self.stopHosting()
            self.lastError = isKo
                ? "Cloudflare Quick Tunnel 연결에 실패했습니다. 잠시 후 다시 시도하거나 ‘같은 Wi-Fi’ 모드를 사용해 주세요."
                : "Could not establish Cloudflare Quick Tunnel. Retry shortly or switch to Same Wi-Fi mode."
        }
    }

    private func runCloudflaredAttempt(
        executable: String,
        localPort: UInt16,
        forceHTTP2: Bool,
        generation: UInt64
    ) -> URL? {
        guard currentGeneration() == generation else { return nil }
        let emptyConfig = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-dj-cf-\(UUID().uuidString).yml")
        try? Data().write(to: emptyConfig, options: .atomic)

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
        var liveReady = false
        var processTerminated = false
        var lineBuf = Data()

        func signalOnce() {
            if !signaled {
                signaled = true
                readySem.signal()
            }
        }

        // Register terminationHandler BEFORE proc.run() so there is zero race window
        // between readiness check and unexpected cloudflared exit.
        proc.terminationHandler = { [weak self] _ in
            parseLock.lock()
            processTerminated = true
            let shouldNotifyDisconnect = liveReady
            signalOnce()
            parseLock.unlock()
            guard shouldNotifyDisconnect, let self else { return }
            guard self.currentGeneration() == generation else { return }
            DispatchQueue.main.async {
                guard self.currentGeneration() == generation else { return }
                let isKo = L10n.shared.language == .ko
                self.stopHosting()
                self.lastError = isKo
                    ? "Cloudflare 터널 연결이 끊어졌습니다. 다시 시작해 새 라이브 링크를 생성해 주세요."
                    : "Cloudflare tunnel disconnected. Restart Live Listen Together to create a new link."
            }
        }

        logPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                parseLock.lock()
                signalOnce()
                parseLock.unlock()
                return
            }
            parseLock.lock()
            lineBuf.append(chunk)
            while let nl = lineBuf.firstIndex(of: 0x0A) {
                let lineData = lineBuf.subdata(in: lineBuf.startIndex..<nl)
                lineBuf.removeSubrange(lineBuf.startIndex...nl)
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
            if lineBuf.count > 65_536 { lineBuf.removeAll(keepingCapacity: false) }
            parseLock.unlock()
        }

        do {
            try proc.run()
        } catch {
            proc.terminationHandler = nil
            logPipe.fileHandleForReading.readabilityHandler = nil
            try? FileManager.default.removeItem(at: emptyConfig)
            return nil
        }

        tunnelProcessLock.lock()
        cloudflaredProcess = proc
        cloudflaredLogPipe = logPipe
        cloudflaredEmptyConfigURL = emptyConfig
        tunnelProcessLock.unlock()

        if currentGeneration() != generation {
            stopCloudflareTunnel(maxWaitSeconds: 0.4)
            return nil
        }

        // Keep draining logs after readiness so pipe buffer never blocks during hours-long sessions.
        let waitDeadline = Date().addingTimeInterval(22.0)
        while Date() < waitDeadline {
            if currentGeneration() != generation { return nil }
            if readySem.wait(timeout: .now() + 0.35) == .success { break }
            if !proc.isRunning { break }
        }

        parseLock.lock()
        let url = discoveredURL
        let registered = connectionRegistered
        let stillAlive = !processTerminated && proc.isRunning
        if stillAlive && url != nil && registered {
            liveReady = true
        }
        parseLock.unlock()

        guard stillAlive, let url, registered else {
            return nil
        }
        return url
    }

    private struct DetachedCloudflareResources {
        let pipe: Pipe?
        let proc: Process?
        let cfg: URL?
    }

    private func detachCloudflareResources() -> DetachedCloudflareResources {
        tunnelProcessLock.lock()
        let res = DetachedCloudflareResources(
            pipe: cloudflaredLogPipe,
            proc: cloudflaredProcess,
            cfg: cloudflaredEmptyConfigURL
        )
        cloudflaredLogPipe = nil
        cloudflaredProcess = nil
        cloudflaredEmptyConfigURL = nil
        tunnelProcessLock.unlock()
        return res
    }

    private static func terminateCloudflareResources(_ res: DetachedCloudflareResources, maxWaitSeconds: TimeInterval = 1.5) {
        if let pipe = res.pipe {
            pipe.fileHandleForReading.readabilityHandler = nil
        }
        if let proc = res.proc {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(max(0.1, maxWaitSeconds))
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        }
        if let cfg = res.cfg {
            try? FileManager.default.removeItem(at: cfg)
        }
    }

    private func stopCloudflareTunnel(maxWaitSeconds: TimeInterval = 1.5) {
        Self.terminateCloudflareResources(detachCloudflareResources(), maxWaitSeconds: maxWaitSeconds)
    }

    // MARK: - Local HTTP Range Server (NWListener)

    private func startHTTPServer(
        bindIP: String,
        generation: UInt64,
        completion: @escaping (Result<UInt16, Error>) -> Void
    ) {
        serverQueue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil

            guard let ipv4 = IPv4Address(bindIP) else {
                completion(.failure(NSError(domain: "AIDJListenTogether", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid IPv4 bind address."
                ])))
                return
            }

            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(ipv4), port: .any)

            do {
                let srv = try NWListener(using: params)
                self.listener = srv
                var finished = false
                func finishOnce(_ res: Result<UInt16, Error>) {
                    guard !finished else { return }
                    finished = true
                    completion(res)
                }

                srv.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        if let p = srv.port?.rawValue, p > 0 {
                            self.boundPort = p
                            finishOnce(.success(p))
                        } else {
                            finishOnce(.failure(NSError(domain: "AIDJListenTogether", code: 2, userInfo: [
                                NSLocalizedDescriptionKey: "HTTP listener did not receive a valid port."
                            ])))
                        }
                    case .failed(let err):
                        if !finished {
                            finishOnce(.failure(err))
                        } else if self.currentGeneration() == generation {
                            DispatchQueue.main.async {
                                guard self.currentGeneration() == generation else { return }
                                let isKo = L10n.shared.language == .ko
                                self.stopHosting()
                                self.lastError = isKo
                                    ? "로컬 라이브 서버 연결이 중단되었습니다(\(err.localizedDescription)). 네트워크 확인 후 다시 시작해 주세요."
                                    : "Local live server stopped unexpectedly (\(err.localizedDescription)). Check network and restart."
                            }
                        }
                    case .cancelled:
                        finishOnce(.failure(NSError(domain: "AIDJListenTogether", code: 3, userInfo: [
                            NSLocalizedDescriptionKey: "HTTP listener cancelled."
                        ])))
                    default:
                        break
                    }
                }

                srv.newConnectionHandler = { [weak self] conn in
                    self?.handleConnection(conn, generation: generation)
                }
                srv.start(queue: self.serverQueue)
            } catch {
                completion(.failure(error))
            }
        }
    }

    private func handleConnection(_ conn: NWConnection, generation: UInt64) {
        conn.start(queue: serverQueue)
        var buffer = Data()
        var requestDispatched = false
        let readTimeout = DispatchWorkItem {
            if !requestDispatched {
                conn.cancel()
            }
        }
        serverQueue.asyncAfter(deadline: .now() + 10.0, execute: readTimeout)

        func finishReadTimeout() {
            requestDispatched = true
            readTimeout.cancel()
        }

        func receiveMore() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
                guard let self else { finishReadTimeout(); conn.cancel(); return }
                if let data, !data.isEmpty {
                    buffer.append(data)
                }
                if buffer.count > 16_384 {
                    finishReadTimeout()
                    self.sendTextResponse(conn: conn, status: "413 Payload Too Large", contentType: "text/plain; charset=utf-8", body: Data("Payload Too Large".utf8))
                    return
                }
                let sep = Data("\r\n\r\n".utf8)
                if let headerEnd = buffer.range(of: sep) {
                    let headerData = buffer.subdata(in: buffer.startIndex..<headerEnd.lowerBound)
                    let headerStr = String(decoding: headerData, as: UTF8.self)
                    let lines = headerStr.components(separatedBy: "\r\n")
                    guard let reqLine = lines.first else {
                        finishReadTimeout()
                        conn.cancel()
                        return
                    }
                    let reqParts = reqLine.split(separator: " ")
                    guard reqParts.count >= 2 else {
                        finishReadTimeout()
                        self.sendTextResponse(conn: conn, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8))
                        return
                    }
                    let method = String(reqParts[0])
                    let target = String(reqParts[1])
                    var headers: [String: String] = [:]
                    for line in lines.dropFirst() {
                        if let colon = line.firstIndex(of: ":") {
                            let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            headers[k] = v
                        }
                    }
                    let contentLength = Int(headers["content-length"] ?? "0") ?? 0
                    if contentLength < 0 || contentLength > AIDJListenTogetherSupport.maxPOSTBodyBytes {
                        finishReadTimeout()
                        self.sendTextResponse(conn: conn, status: "413 Payload Too Large", contentType: "text/plain; charset=utf-8", body: Data("Payload Too Large".utf8))
                        return
                    }
                    let bodyStart = headerEnd.upperBound
                    let haveBody = buffer.count - bodyStart
                    if haveBody < contentLength && !isComplete && error == nil {
                        receiveMore()
                        return
                    }
                    finishReadTimeout()
                    let body = haveBody > 0
                        ? buffer.subdata(in: bodyStart..<min(buffer.count, bodyStart + contentLength))
                        : Data()
                    self.dispatchHTTPRequest(
                        conn: conn,
                        method: method,
                        target: target,
                        headers: headers,
                        body: body,
                        generation: generation
                    )
                    return
                }
                if isComplete || error != nil {
                    finishReadTimeout()
                    conn.cancel()
                    return
                }
                receiveMore()
            }
        }
        receiveMore()
    }

    private static func makeQRCodeImage(for string: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    private static func peerIPAddress(from conn: NWConnection) -> String {
        if case .hostPort(let host, _) = conn.endpoint {
            switch host {
            case .ipv4(let v4):
                return v4.debugDescription
            case .ipv6(let v6):
                return v6.debugDescription
            case .name(let name, _):
                return name
            @unknown default:
                return "peer"
            }
        }
        return "peer"
    }

    private static func isLoopbackIP(_ ip: String) -> Bool {
        ip == "127.0.0.1" || ip == "::1" || ip == "::ffff:127.0.0.1" || ip.lowercased() == "localhost"
    }

    private func dispatchHTTPRequest(
        conn: NWConnection,
        method: String,
        target: String,
        headers: [String: String],
        body: Data,
        generation: UInt64
    ) {
        stateLock.lock()
        let activeGen = lockedSessionGeneration
        let expectedToken = lockedRoomToken
        let activeTransport = lockedActiveTransport
        stateLock.unlock()

        guard activeGen == generation, !expectedToken.isEmpty else {
            sendTextResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Session ended".utf8))
            return
        }

        let route = AIDJListenTogetherSupport.parseRoute(method: method, target: target, expectedToken: expectedToken)
        let peerIP = Self.peerIPAddress(from: conn)
        // Trust Cloudflare edge IP header ONLY when proxied via loopback Cloudflare Quick Tunnel;
        // on local Wi-Fi LAN mode ALWAYS rate-limit by real socket peer IP so headers cannot be spoofed.
        let clientKey: String
        if activeTransport == .cloudflareQuickTunnel && Self.isLoopbackIP(peerIP),
           let cfIP = headers["cf-connecting-ip"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cfIP.isEmpty {
            clientKey = cfIP
        } else {
            clientKey = peerIP
        }

        switch route {
        case .unauthorized:
            sendTextResponse(conn: conn, status: "401 Unauthorized", contentType: "text/plain; charset=utf-8", body: Data("Unauthorized".utf8))
        case .notFound:
            sendTextResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))

        case .playerPage:
            let isKo = L10n.shared.language == .ko
            let scriptNonce = AIDJListenTogetherSupport.generateCSPNonce()
            let html = AIDJListenTogetherSupport.renderPlayerHTML(
                roomToken: expectedToken,
                korean: isKo,
                scriptNonce: scriptNonce
            )
            let data = Data(html.utf8)
            sendTextResponse(
                conn: conn,
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: method.uppercased() == "HEAD" ? Data() : data,
                explicitContentLength: data.count,
                extraHeaders: "Content-Security-Policy: default-src 'none'; script-src 'nonce-\(scriptNonce)'; style-src 'unsafe-inline'; img-src https://i.ytimg.com https://img.youtube.com data:; media-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none';\r\n"
            )

        case .state(let cid):
            let now = Date()
            let nowMs = Int64(now.timeIntervalSince1970 * 1000.0)
            let cutoff = now.addingTimeInterval(-AIDJListenTogetherSupport.listenerTTLSeconds)
            stateLock.lock()
            lockedListeners = lockedListeners.filter { $0.value >= cutoff }
            if let cid {
                if lockedListeners[cid] != nil || lockedListeners.count < AIDJListenTogetherSupport.maxListeners {
                    lockedListeners[cid] = now
                }
            }
            let count = lockedListeners.count
            let stateSnap = lockedState
            let reactions = lockedReactions
            stateLock.unlock()

            DispatchQueue.main.async {
                if self.listenerCount != count {
                    self.listenerCount = count
                }
            }
            let payload = AIDJListenTogetherStatePayload(
                serverNowMs: nowMs,
                listenerCount: count,
                state: stateSnap,
                recentReactions: reactions
            )
            let data = (try? JSONEncoder().encode(payload)) ?? Data("{}".utf8)
            sendTextResponse(conn: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: data)

        case .media(let requestedRev):
            stateLock.lock()
            let activeRev = lockedState.mediaRevision
            let activeURL = lockedCurrentAudioFileURL
            stateLock.unlock()

            guard requestedRev == activeRev, let fileURL = activeURL else {
                sendTextResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Media revision expired".utf8))
                return
            }
            streamAudioFile(conn: conn, fileURL: fileURL, method: method, rangeHeader: headers["range"])

        case .react:
            guard let parsed = AIDJListenTogetherSupport.parseReactionBody(body) else {
                sendTextResponse(conn: conn, status: "400 Bad Request", contentType: "application/json", body: Data(#"{"ok":false}"#.utf8))
                return
            }
            stateLock.lock()
            let allowed = lockedReactionLimiter.allow(key: clientKey)
            var reactionsCopy: [AIDJListenTogetherReaction] = []
            if allowed {
                let item = AIDJListenTogetherReaction(
                    id: lockedNextReactionID,
                    emoji: parsed.emoji,
                    sender: parsed.sender,
                    timestampMs: Int64(Date().timeIntervalSince1970 * 1000.0)
                )
                lockedNextReactionID &+= 1
                lockedReactions.append(item)
                if lockedReactions.count > 16 {
                    lockedReactions.removeFirst(lockedReactions.count - 16)
                }
                reactionsCopy = lockedReactions
            }
            stateLock.unlock()

            if !allowed {
                sendTextResponse(conn: conn, status: "429 Too Many Requests", contentType: "application/json", body: Data(#"{"ok":false}"#.utf8))
                return
            }
            DispatchQueue.main.async {
                self.recentReactions = reactionsCopy
            }
            sendTextResponse(conn: conn, status: "200 OK", contentType: "application/json", body: Data(#"{"ok":true}"#.utf8))

        case .request:
            stateLock.lock()
            let acceptsRequests = lockedState.allowFriendRequests
            let allowed = acceptsRequests
                && lockedRequestLimiter.allow(key: clientKey)
                && lockedGlobalRequestLimiter.allow(key: "__room__")
            stateLock.unlock()

            guard acceptsRequests else {
                sendTextResponse(conn: conn, status: "403 Forbidden", contentType: "application/json", body: Data(#"{"ok":false}"#.utf8))
                return
            }
            guard allowed else {
                sendTextResponse(conn: conn, status: "429 Too Many Requests", contentType: "application/json", body: Data(#"{"ok":false}"#.utf8))
                return
            }
            guard let req = AIDJListenTogetherSupport.parseFriendRequestBody(body) else {
                sendTextResponse(conn: conn, status: "400 Bad Request", contentType: "application/json", body: Data(#"{"ok":false}"#.utf8))
                return
            }
            // If a guest postcard contains acute crisis keywords, respond directly to that listener
            // with helpline support without disrupting or hijacking the host Mac's live broadcast.
            if AIDJVoiceSupport.containsCrisisSignal(req.story) || AIDJVoiceSupport.containsCrisisSignal(req.song) {
                let isKo = L10n.shared.language == .ko
                let msg = isKo
                    ? "마음이 많이 힘드시다면 자살예방 상담전화 109(24시간 무료)로 도움을 받아보세요."
                    : "If you are in distress, please reach out to 988 (24/7) or your local crisis helpline."
                let jsonObj: [String: Any] = ["ok": false, "message": msg]
                let data = (try? JSONSerialization.data(withJSONObject: jsonObj)) ?? Data(#"{"ok":false}"#.utf8)
                sendTextResponse(conn: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: data)
                return
            }
            DispatchQueue.main.async {
                let isKo = L10n.shared.language == .ko
                let notice = isKo
                    ? "친구 사연 도착 · \(req.nickname)\(req.song.isEmpty ? "" : " (\(req.song))")"
                    : "Friend postcard received from \(req.nickname)\(req.song.isEmpty ? "" : " (\(req.song))")"
                self.recentFriendRequestNotice = notice
                let preferredEngine = AIPlaylistEngineChoice.sanitized(
                    UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistPreferredEngine)
                )
                let preferredModel = UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistOllamaModel) ?? ""
                AIPlaylistService.shared.submitListenerLetter(
                    nickname: req.nickname,
                    story: req.story,
                    requestedSong: req.song,
                    playImmediately: false,
                    engine: preferredEngine,
                    preferredOllamaModel: preferredModel,
                    allowCrisisInterrupt: false
                )
            }
            sendTextResponse(conn: conn, status: "200 OK", contentType: "application/json", body: Data(#"{"ok":true}"#.utf8))
        }
    }

    private func streamAudioFile(conn: NWConnection, fileURL: URL, method: String, rangeHeader: String?) {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let sizeNum = attrs[.size] as? NSNumber else {
            sendTextResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Audio unavailable".utf8))
            return
        }
        let totalSize = sizeNum.int64Value
        guard totalSize > 0 else {
            sendTextResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Empty audio".utf8))
            return
        }

        let mime = AIDJListenTogetherSupport.mimeType(forFileExtension: fileURL.pathExtension)
        let status: String
        let startOffset: Int64
        let byteLength: Int64
        var rangeHeaders = "Accept-Ranges: bytes\r\n"

        if let rawRange = rangeHeader, !rawRange.isEmpty {
            guard let parsed = AIDJListenTogetherSupport.parseByteRangeHeader(rawRange, totalSize: totalSize) else {
                sendTextResponse(
                    conn: conn,
                    status: "416 Range Not Satisfiable",
                    contentType: "text/plain; charset=utf-8",
                    body: Data(),
                    extraHeaders: "Content-Range: bytes */\(totalSize)\r\n"
                )
                return
            }
            status = "206 Partial Content"
            startOffset = parsed.start
            byteLength = parsed.length
            rangeHeaders += "Content-Range: bytes \(parsed.start)-\(parsed.end)/\(totalSize)\r\n"
        } else {
            status = "200 OK"
            startOffset = 0
            byteLength = totalSize
        }

        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(mime)\r
        Content-Length: \(byteLength)\r
        \(rangeHeaders)Cache-Control: no-store\r
        Referrer-Policy: no-referrer\r
        X-Content-Type-Options: nosniff\r
        Connection: close\r
        \r

        """

        if method.uppercased() == "HEAD" {
            conn.send(content: Data(header.utf8), completion: .contentProcessed { _ in
                conn.cancel()
            })
            return
        }

        guard let fh = try? FileHandle(forReadingFrom: fileURL) else {
            sendTextResponse(conn: conn, status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: Data("Read failed".utf8))
            return
        }
        do {
            try fh.seek(toOffset: UInt64(startOffset))
        } catch {
            try? fh.close()
            sendTextResponse(conn: conn, status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: Data("Seek failed".utf8))
            return
        }

        let chunkSize = 256 * 1024
        var remaining = byteLength

        func sendNextChunk() {
            guard remaining > 0 else {
                try? fh.close()
                conn.cancel()
                return
            }
            let toRead = Int(min(Int64(chunkSize), remaining))
            let chunk: Data
            do {
                chunk = try fh.read(upToCount: toRead) ?? Data()
            } catch {
                try? fh.close()
                conn.cancel()
                return
            }
            if chunk.isEmpty {
                try? fh.close()
                conn.cancel()
                return
            }
            remaining -= Int64(chunk.count)
            conn.send(content: chunk, completion: .contentProcessed { err in
                if err != nil {
                    try? fh.close()
                    conn.cancel()
                    return
                }
                sendNextChunk()
            })
        }

        conn.send(content: Data(header.utf8), completion: .contentProcessed { err in
            if err != nil {
                try? fh.close()
                conn.cancel()
                return
            }
            sendNextChunk()
        })
    }

    private func sendTextResponse(
        conn: NWConnection,
        status: String,
        contentType: String,
        body: Data,
        explicitContentLength: Int? = nil,
        extraHeaders: String = ""
    ) {
        let len = explicitContentLength ?? body.count
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(len)\r
        \(extraHeaders)Cache-Control: no-store\r
        Referrer-Policy: no-referrer\r
        X-Content-Type-Options: nosniff\r
        X-Frame-Options: DENY\r
        Connection: close\r
        \r

        """
        var packet = Data(header.utf8)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}
