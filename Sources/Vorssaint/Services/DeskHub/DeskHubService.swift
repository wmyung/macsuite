// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AudioToolbox
import Combine
import CoreAudio
import CoreImage
import Darwin
import Foundation
import Network

final class DeskHubService: ObservableObject {
    static let shared = DeskHubService()

    private static let syntheticEventMarker: Int64 = 0x564F5253 // "VORS"
    private static let sessionCookieName = "deskhub_sid"
    private static let sessionTTLSeconds: TimeInterval = 12 * 3600
    private static let qrTokenTTLSeconds: TimeInterval = 5 * 60
    private static let pinTTLSeconds: TimeInterval = 10 * 60
    private static let tokenRefreshIntervalSeconds: TimeInterval = 4 * 60
    private static let maxSessions = 16
    private static let maxSSEClients = 24
    private static let maxActiveConnections = 48
    private static let maxConnectionsPerIP = 16
    private static let headerReadTimeoutSeconds: TimeInterval = 10
    private static let bodyReadTimeoutSeconds: TimeInterval = 15
    private static let uploadIdleTimeoutSeconds: TimeInterval = 30

    // MARK: - Published UI State (Main Thread Only)

    @Published private(set) var config: DeskHubConfig
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var activePort: UInt16 = 0
    @Published private(set) var lanURLString: String?
    @Published private(set) var tailscaleURLString: String?
    @Published private(set) var qrPairURLString: String?
    @Published private(set) var pairingPIN: String = ""
    @Published private(set) var connectedDevices: [DeskHubConnectedDevice] = []
    @Published private(set) var dropItems: [DeskHubDropItem] = []
    @Published private(set) var lastError: String?
    @Published private(set) var accessibilityGranted: Bool = AXIsProcessTrusted()

    // Main-thread generation counter to guard queued main-thread side effects against stop/reload races.
    private var mainThreadGeneration: UInt64 = 0
    private var clipboardPollTimer: Timer?

    // MARK: - Internal Server State (Strictly on `serverQueue`)

    private struct SessionRecord {
        let id: String
        let token: String
        let csrfToken: String
        var deviceName: String
        let peerIP: String
        let connectedAt: Date
        var lastSeenAt: Date
    }

    private final class SSEClient {
        let id: String
        let sessionID: String
        let connection: NWConnection

        init(id: String, sessionID: String, connection: NWConnection) {
            self.id = id
            self.sessionID = sessionID
            self.connection = connection
        }
    }

    private let serverQueue = DispatchQueue(label: "com.wmyung.macsuite.deskhub.server", qos: .userInitiated)
    private var listener: NWListener?
    private var generation: UInt64 = 0
    private var serverConfig: DeskHubConfig
    private var currentPIN: String = ""
    private var pinExpiresAt: Date = .distantPast
    private var qrToken: String = ""
    private var qrTokenExpiresAt: Date = .distantPast
    private var rateLimiter = DeskHubRateLimiter()
    private var sessionsByToken: [String: SessionRecord] = [:]
    private var sseClients: [String: SSEClient] = [:]
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var connectionPeerIPs: [ObjectIdentifier: String] = [:]
    private var connectionSessionIDs: [ObjectIdentifier: String] = [:]
    private var connectionTimeouts: [ObjectIdentifier: DispatchSourceTimer] = [:]
    private var sharedFilesByID: [String: URL] = [:]
    private var dropsSnapshot: [DeskHubDropItem] = []
    private var latestClipboardText: String = ""
    private var lastObservedChangeCount: Int = NSPasteboard.general.changeCount
    private var cachedVolume: Float = 0.5
    private var cachedMuted: Bool = false
    private var sseHeartbeatTimer: DispatchSourceTimer?
    private var tokenRefreshTimer: DispatchSourceTimer?

    private static let lockScreenFunction: (@convention(c) () -> Int32)? = {
        let path = "/System/Library/PrivateFrameworks/login.framework/login"
        guard let handle = dlopen(path, RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
    }()

    private init() {
        var loaded = DeskHubConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.deskHubConfig))
        loaded.enabled = AppFeature.deskHub.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.deskHubEnabled)
        self.config = loaded
        self.serverConfig = loaded
    }

    // MARK: - Lifecycle & Public Controls

    func syncWithPreferences() {
        let shouldEnable = AppFeature.deskHub.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.deskHubEnabled)
        var loaded = DeskHubConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.deskHubConfig))
        loaded.enabled = shouldEnable
        let apply = {
            self.config = loaded
            self.accessibilityGranted = AXIsProcessTrusted()
            if shouldEnable {
                self.startOrReload(with: loaded)
            } else {
                self.stop()
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func updateConfig(_ mutate: @escaping (inout DeskHubConfig) -> Void) {
        let work = {
            var next = self.config
            mutate(&next)
            next = next.sanitized()
            let scopeChanged = next.networkScope != self.config.networkScope
            let portChanged = next.preferredPort != self.config.preferredPort
            let enabledChanged = next.enabled != self.config.enabled
            let clipDisabled = !next.allowClipboardSync

            self.config = next
            UserDefaults.standard.set(next.enabled, forKey: DefaultsKey.deskHubEnabled)
            if let encoded = next.encode() {
                UserDefaults.standard.set(encoded, forKey: DefaultsKey.deskHubConfig)
            }
            self.accessibilityGranted = AXIsProcessTrusted()

            if !next.enabled || !AppFeature.deskHub.isAvailable {
                self.stop()
                return
            }

            if enabledChanged || scopeChanged || portChanged || !self.isRunning {
                self.startOrReload(with: next)
            } else {
                self.serverQueue.async {
                    self.serverConfig = next
                    if clipDisabled {
                        self.latestClipboardText = ""
                    }
                    self.broadcastStateLocked()
                }
                self.updateClipboardPollingState()
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func refreshAccessibilityStatus() {
        let granted = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.accessibilityGranted = granted
            self.serverQueue.async {
                self.broadcastStateLocked()
            }
        }
    }

    func regeneratePIN() {
        serverQueue.async {
            guard self.listener != nil else { return }
            self.rotatePINAndQRTokenLocked()
            self.startTokenRefreshTimerLocked(expectedGen: self.generation)
            let pin = self.currentPIN
            let qr = self.qrToken
            let port = self.listener?.port?.rawValue ?? 0
            let scope = self.serverConfig.networkScope
            DispatchQueue.main.async {
                self.pairingPIN = pin
                self.updatePublishedURLs(port: port, scope: scope, qrToken: qr)
            }
        }
    }

    func disconnectDevice(id: String) {
        serverQueue.async {
            let tokensToRemove = self.sessionsByToken.compactMap { $0.value.id == id ? $0.key : nil }
            for tok in tokensToRemove {
                self.sessionsByToken.removeValue(forKey: tok)
            }
            self.cancelConnectionsForSessionLocked(sessionID: id)
            if self.sessionsByToken.isEmpty {
                self.latestClipboardText = ""
            }
            self.publishConnectedDevicesLocked()
        }
    }

    func disconnectAllDevices() {
        serverQueue.async {
            self.sessionsByToken.removeAll()
            for (_, client) in self.sseClients {
                client.connection.cancel()
            }
            self.sseClients.removeAll()
            for (connKey, _) in self.connectionSessionIDs {
                self.cancelConnectionLocked(key: connKey)
            }
            self.connectionSessionIDs.removeAll()
            self.latestClipboardText = ""
            self.publishConnectedDevicesLocked()
        }
    }

    func shareLocalFileFromMac(_ url: URL) {
        let standardized = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir), !isDir.boolValue else {
            return
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: standardized.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 && size <= DeskHubConfig.maxUploadBytes else {
            DispatchQueue.main.async {
                let isKo = L10n.shared.language == .ko
                self.lastError = isKo
                    ? "공유할 수 있는 파일 크기는 1 B 이상 200 MB 이하입니다."
                    : "Shared files must be between 1 byte and 200 MB."
            }
            return
        }
        let fileID = DeskHubCryptoHelpers.generateHexToken(byteCount: 16)
        let item = DeskHubDropItem(
            id: UUID().uuidString,
            kind: .file,
            direction: .fromMac,
            senderName: Self.localHostDisplayName(),
            createdAt: Date(),
            text: nil,
            fileID: fileID,
            fileName: standardized.lastPathComponent,
            fileSize: size,
            savedPath: standardized.path
        )
        serverQueue.async {
            self.sharedFilesByID[fileID] = standardized
            self.appendDropItemLocked(item)
        }
    }

    func clearDropHistory() {
        serverQueue.async {
            self.dropsSnapshot.removeAll()
            self.sharedFilesByID.removeAll()
            self.publishDropsLocked()
            self.broadcastStateLocked()
        }
    }

    func incomingDirectoryURL() -> URL {
        Self.incomingDirectoryURL(for: config)
    }

    func ensureIncomingDirectoryExists() -> URL {
        Self.ensureIncomingDirectoryExists(for: config)
    }

    private static func incomingDirectoryURL(for cfg: DeskHubConfig) -> URL {
        let custom = cfg.incomingFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        return downloads.appendingPathComponent("MacSuite Desk Hub", isDirectory: true)
    }

    private static func ensureIncomingDirectoryExists(for cfg: DeskHubConfig) -> URL {
        let dir = incomingDirectoryURL(for: cfg)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func qrCodeImage(for urlString: String, dimension: CGFloat = 176) -> NSImage? {
        guard !urlString.isEmpty,
              let data = urlString.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, dimension / max(1, output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    func stop() {
        let stopMain = {
            self.mainThreadGeneration &+= 1
            self.clipboardPollTimer?.invalidate()
            self.clipboardPollTimer = nil
            self.isRunning = false
            self.activePort = 0
            self.lanURLString = nil
            self.tailscaleURLString = nil
            self.qrPairURLString = nil
            self.pairingPIN = ""
            self.connectedDevices = []
            self.lastError = nil
        }
        if Thread.isMainThread {
            stopMain()
        } else {
            DispatchQueue.main.async(execute: stopMain)
        }

        serverQueue.async {
            self.generation &+= 1
            self.sseHeartbeatTimer?.cancel()
            self.sseHeartbeatTimer = nil
            self.tokenRefreshTimer?.cancel()
            self.tokenRefreshTimer = nil
            self.listener?.stateUpdateHandler = nil
            self.listener?.newConnectionHandler = nil
            self.listener?.cancel()
            self.listener = nil
            for (_, timer) in self.connectionTimeouts {
                timer.cancel()
            }
            self.connectionTimeouts.removeAll()
            for (_, client) in self.sseClients {
                client.connection.cancel()
            }
            self.sseClients.removeAll()
            for (_, conn) in self.activeConnections {
                conn.cancel()
            }
            self.activeConnections.removeAll()
            self.connectionPeerIPs.removeAll()
            self.connectionSessionIDs.removeAll()
            self.sessionsByToken.removeAll()
            self.currentPIN = ""
            self.pinExpiresAt = .distantPast
            self.qrToken = ""
            self.qrTokenExpiresAt = .distantPast
            self.latestClipboardText = ""
        }
    }

    // MARK: - Server Boot

    private func startOrReload(with nextConfig: DeskHubConfig) {
        let nextMainGen: UInt64
        if Thread.isMainThread {
            mainThreadGeneration &+= 1
            nextMainGen = mainThreadGeneration
        } else {
            nextMainGen = 0
        }

        serverQueue.async {
            self.generation &+= 1
            let myGen = self.generation
            self.serverConfig = nextConfig

            // Tear down previous listener cleanly before rebinding.
            self.sseHeartbeatTimer?.cancel()
            self.sseHeartbeatTimer = nil
            self.tokenRefreshTimer?.cancel()
            self.tokenRefreshTimer = nil
            self.listener?.stateUpdateHandler = nil
            self.listener?.newConnectionHandler = nil
            self.listener?.cancel()
            self.listener = nil
            for (_, timer) in self.connectionTimeouts {
                timer.cancel()
            }
            self.connectionTimeouts.removeAll()
            for (_, client) in self.sseClients {
                client.connection.cancel()
            }
            self.sseClients.removeAll()
            for (_, conn) in self.activeConnections {
                conn.cancel()
            }
            self.activeConnections.removeAll()
            self.connectionPeerIPs.removeAll()
            self.connectionSessionIDs.removeAll()
            if !nextConfig.allowClipboardSync {
                self.latestClipboardText = ""
            }

            // Refresh audio baseline before serving.
            let audio = Self.readSystemAudioState()
            self.cachedVolume = audio.volume
            self.cachedMuted = audio.muted

            self.rotatePINAndQRTokenLocked()
            self.bindListenerLocked(
                port: nextConfig.preferredPort,
                allowFallback: true,
                expectedGen: myGen,
                expectedMainGen: nextMainGen
            )
        }
    }

    private func bindListenerLocked(port: UInt16, allowFallback: Bool, expectedGen: UInt64, expectedMainGen: UInt64) {
        guard expectedGen == self.generation else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        // In Tailscale Only mode, bind exclusively to the local Tailscale interface address so LAN packets are never accepted.
        var boundTailscaleIP: String?
        if serverConfig.networkScope == .tailscaleOnly {
            guard let tsIP = Self.discoverHostIPv4Addresses().tailscale else {
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.activePort = 0
                    self.lanURLString = nil
                    self.tailscaleURLString = nil
                    self.qrPairURLString = nil
                    let isKo = L10n.shared.language == .ko
                    self.lastError = isKo
                        ? "Tailscale 전용 모드를 사용하려면 먼저 Tailscale에 연결되어 있어야 합니다."
                        : "Connect to Tailscale first to use Tailscale Only mode."
                }
                return
            }
            boundTailscaleIP = tsIP
            let targetPort = NWEndpoint.Port(rawValue: port) ?? .any
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(tsIP), port: targetPort)
        }

        let nwListener: NWListener
        do {
            if boundTailscaleIP != nil {
                nwListener = try NWListener(using: params)
            } else if port > 0, let nwPort = NWEndpoint.Port(rawValue: port) {
                nwListener = try NWListener(using: params, on: nwPort)
            } else {
                nwListener = try NWListener(using: params)
            }
        } catch {
            if allowFallback && port != 0 {
                bindListenerLocked(port: 0, allowFallback: false, expectedGen: expectedGen, expectedMainGen: expectedMainGen)
                return
            }
            DispatchQueue.main.async {
                self.isRunning = false
                self.lastError = error.localizedDescription
            }
            return
        }

        if serverConfig.networkScope == .lanAndTailscale {
            nwListener.service = NWListener.Service(name: "MacSuite Desk Hub", type: "_http._tcp")
        }

        nwListener.stateUpdateHandler = { [weak self] state in
            guard let self, self.generation == expectedGen else { return }
            switch state {
            case .ready:
                let boundPort = nwListener.port?.rawValue ?? port
                let pin = self.currentPIN
                let qr = self.qrToken
                let scope = self.serverConfig.networkScope
                self.startSSEHeartbeatLocked()
                self.startTokenRefreshTimerLocked(expectedGen: expectedGen)
                DispatchQueue.main.async {
                    if expectedMainGen != 0 && self.mainThreadGeneration != expectedMainGen { return }
                    self.isRunning = true
                    self.activePort = boundPort
                    self.pairingPIN = pin
                    self.lastError = nil
                    self.updatePublishedURLs(port: boundPort, scope: scope, qrToken: qr)
                    self.updateClipboardPollingState()
                }
            case .failed(let err):
                nwListener.cancel()
                if allowFallback && port != 0 {
                    self.bindListenerLocked(port: 0, allowFallback: false, expectedGen: expectedGen, expectedMainGen: expectedMainGen)
                } else {
                    DispatchQueue.main.async {
                        self.isRunning = false
                        self.lastError = err.localizedDescription
                    }
                }
            default:
                break
            }
        }

        nwListener.newConnectionHandler = { [weak self] conn in
            guard let self, self.generation == expectedGen else {
                conn.cancel()
                return
            }
            self.handleAcceptedConnectionLocked(conn, expectedGen: expectedGen)
        }

        self.listener = nwListener
        nwListener.start(queue: serverQueue)
    }

    private func startSSEHeartbeatLocked() {
        sseHeartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: serverQueue)
        timer.schedule(deadline: .now() + 20, repeating: 20)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.pruneExpiredSessionsLocked()
            let ping = Data(": keepalive\n\n".utf8)
            for (id, client) in self.sseClients {
                client.connection.send(content: ping, completion: .contentProcessed { [weak self] err in
                    if err != nil {
                        self?.serverQueue.async {
                            self?.sseClients.removeValue(forKey: id)?.connection.cancel()
                        }
                    }
                })
            }
        }
        timer.resume()
        sseHeartbeatTimer = timer
    }

    private func startTokenRefreshTimerLocked(expectedGen: UInt64) {
        tokenRefreshTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: serverQueue)
        timer.schedule(
            deadline: .now() + Self.tokenRefreshIntervalSeconds,
            repeating: Self.tokenRefreshIntervalSeconds
        )
        timer.setEventHandler { [weak self] in
            guard let self, self.generation == expectedGen, self.listener != nil else { return }
            self.rotateQRTokenLocked()
            if self.pinExpiresAt.timeIntervalSinceNow <= 60 {
                self.currentPIN = DeskHubCryptoHelpers.generateSixDigitPIN()
                self.pinExpiresAt = Date().addingTimeInterval(Self.pinTTLSeconds)
            }
            let pin = self.currentPIN
            let qr = self.qrToken
            let port = self.listener?.port?.rawValue ?? 0
            let scope = self.serverConfig.networkScope
            DispatchQueue.main.async {
                self.pairingPIN = pin
                self.updatePublishedURLs(port: port, scope: scope, qrToken: qr)
            }
        }
        timer.resume()
        tokenRefreshTimer = timer
    }

    private func rotatePINAndQRTokenLocked() {
        currentPIN = DeskHubCryptoHelpers.generateSixDigitPIN()
        pinExpiresAt = Date().addingTimeInterval(Self.pinTTLSeconds)
        rotateQRTokenLocked()
    }

    private func rotateQRTokenLocked() {
        qrToken = DeskHubCryptoHelpers.generateHexToken(byteCount: 20)
        qrTokenExpiresAt = Date().addingTimeInterval(Self.qrTokenTTLSeconds)
    }

    // MARK: - Network Address Discovery

    private func updatePublishedURLs(port: UInt16, scope: DeskHubNetworkScope, qrToken: String) {
        guard port > 0 else {
            lanURLString = nil
            tailscaleURLString = nil
            qrPairURLString = nil
            return
        }
        let addrs = Self.discoverHostIPv4Addresses()
        let lan = addrs.lan.map { "http://\($0):\(port)" }
        let ts = addrs.tailscale.map { "http://\($0):\(port)" }
        self.lanURLString = scope == .lanAndTailscale ? lan : nil
        self.tailscaleURLString = ts

        let primaryBase: String?
        switch scope {
        case .tailscaleOnly:
            primaryBase = ts
        case .lanAndTailscale:
            primaryBase = lan ?? ts
        }
        if let primaryBase, !qrToken.isEmpty {
            self.qrPairURLString = "\(primaryBase)/?pair=\(qrToken)"
        } else {
            self.qrPairURLString = primaryBase
        }
    }

    private static func discoverHostIPv4Addresses() -> (lan: String?, tailscale: String?) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (nil, nil) }
        defer { freeifaddrs(ifaddr) }

        var lanCandidate: (priority: Int, ip: String)?
        var tsCandidate: String?

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
            if isUp, let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostBuf)
                    let ifName = String(cString: current.pointee.ifa_name)
                    if ifName.hasPrefix("utun") && DeskHubIPPolicy.isTailscaleIP(ip) {
                        if tsCandidate == nil { tsCandidate = ip }
                    } else if !ifName.hasPrefix("utun") && DeskHubIPPolicy.isPrivateLANIP(ip) {
                        let prio: Int
                        if ifName == "en0" { prio = 0 }
                        else if ifName.hasPrefix("en") { prio = 1 }
                        else { prio = 2 }
                        if lanCandidate == nil || prio < lanCandidate!.priority {
                            lanCandidate = (prio, ip)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return (lanCandidate?.ip, tsCandidate)
    }

    private static func localHostDisplayName() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    // MARK: - Connection Management, Limits & Timeouts

    private func handleAcceptedConnectionLocked(_ connection: NWConnection, expectedGen: UInt64) {
        let peerIP = Self.extractPeerIP(from: connection.endpoint)
        guard let rawPeerIP = peerIP else {
            connection.cancel()
            return
        }
        let normalizedPeer = DeskHubIPPolicy.normalizedIP(rawPeerIP)
        guard DeskHubIPPolicy.isAllowed(peerIP: normalizedPeer, scope: serverConfig.networkScope) else {
            connection.cancel()
            return
        }

        // Enforce global and per-IP active connection caps to prevent slowloris/socket exhaustion.
        if activeConnections.count >= Self.maxActiveConnections {
            connection.cancel()
            return
        }
        let perIPCount = connectionPeerIPs.values.filter { $0 == normalizedPeer }.count
        if perIPCount >= Self.maxConnectionsPerIP {
            connection.cancel()
            return
        }

        let key = ObjectIdentifier(connection)
        activeConnections[key] = connection
        connectionPeerIPs[key] = normalizedPeer

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                self.cleanupConnectionTrackingLocked(key: key)
            default:
                break
            }
        }
        connection.start(queue: serverQueue)
        armConnectionTimeoutLocked(connection: connection, seconds: Self.headerReadTimeoutSeconds)
        readRequestHeadLocked(connection: connection, peerIP: normalizedPeer, buffer: Data(), expectedGen: expectedGen)
    }

    private func armConnectionTimeoutLocked(connection: NWConnection, seconds: TimeInterval) {
        let key = ObjectIdentifier(connection)
        connectionTimeouts.removeValue(forKey: key)?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: serverQueue)
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.cancelConnectionLocked(key: ObjectIdentifier(connection))
        }
        timer.resume()
        connectionTimeouts[key] = timer
    }

    private func clearConnectionTimeoutLocked(connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        connectionTimeouts.removeValue(forKey: key)?.cancel()
    }

    private func cancelConnectionLocked(key: ObjectIdentifier) {
        connectionTimeouts.removeValue(forKey: key)?.cancel()
        connectionPeerIPs.removeValue(forKey: key)
        connectionSessionIDs.removeValue(forKey: key)
        if let conn = activeConnections.removeValue(forKey: key) {
            conn.cancel()
        }
    }

    private func cleanupConnectionTrackingLocked(key: ObjectIdentifier) {
        connectionTimeouts.removeValue(forKey: key)?.cancel()
        activeConnections.removeValue(forKey: key)
        connectionPeerIPs.removeValue(forKey: key)
        connectionSessionIDs.removeValue(forKey: key)
    }

    private func cancelConnectionsForSessionLocked(sessionID: String) {
        for (clientID, client) in sseClients where client.sessionID == sessionID {
            client.connection.cancel()
            sseClients.removeValue(forKey: clientID)
        }
        let matchingKeys = connectionSessionIDs.compactMap { $0.value == sessionID ? $0.key : nil }
        for key in matchingKeys {
            cancelConnectionLocked(key: key)
        }
    }

    private static func extractPeerIP(from endpoint: NWEndpoint) -> String? {
        switch endpoint {
        case .hostPort(let host, _):
            switch host {
            case .ipv4(let v4):
                return "\(v4)"
            case .ipv6(let v6):
                return DeskHubIPPolicy.normalizedIP("\(v6)")
            case .name(let name, _):
                return DeskHubIPPolicy.normalizedIP(name)
            @unknown default:
                return nil
            }
        default:
            return nil
        }
    }

    private func readRequestHeadLocked(connection: NWConnection, peerIP: String, buffer: Data, expectedGen: UInt64) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] chunk, _, isComplete, error in
            guard let self, self.generation == expectedGen else { connection.cancel(); return }
            if error != nil {
                connection.cancel()
                return
            }
            var nextBuf = buffer
            if let chunk {
                nextBuf.append(chunk)
            }
            if nextBuf.range(of: DeskHubHTTPParser.headerTerminator) != nil {
                guard let parsed = DeskHubHTTPParser.parseHead(from: nextBuf) else {
                    self.sendResponseLocked(connection: connection, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Malformed HTTP request".utf8))
                    return
                }
                let leftover = Data(nextBuf[parsed.bodyOffset...])
                self.dispatchParsedRequestLocked(
                    connection: connection,
                    peerIP: peerIP,
                    head: parsed.head,
                    initialBody: leftover,
                    expectedGen: expectedGen
                )
                return
            }
            if nextBuf.count > DeskHubConfig.maxHeaderBytes + 4 {
                self.sendResponseLocked(connection: connection, status: "431 Request Header Fields Too Large", contentType: "text/plain; charset=utf-8", body: Data("Headers too large".utf8))
                return
            }
            if isComplete {
                connection.cancel()
                return
            }
            self.readRequestHeadLocked(connection: connection, peerIP: peerIP, buffer: nextBuf, expectedGen: expectedGen)
        }
    }

    private func dispatchParsedRequestLocked(
        connection: NWConnection,
        peerIP: String,
        head: DeskHubHTTPRequestHead,
        initialBody: Data,
        expectedGen: UInt64
    ) {
        // Streaming file upload route handled separately so we never buffer 200 MB in RAM.
        if head.method == "POST" && head.path == "/api/drop/upload" {
            handleStreamingUploadLocked(
                connection: connection,
                peerIP: peerIP,
                head: head,
                initialBody: initialBody,
                expectedGen: expectedGen
            )
            return
        }

        // Reject overly large non-upload request bodies.
        if head.contentLength > Int64(DeskHubConfig.maxJSONBodyBytes) {
            sendJSONErrorLocked(connection: connection, status: "413 Payload Too Large", message: "Request body too large.")
            return
        }

        let targetLength = Int(head.contentLength)
        if initialBody.count >= targetLength {
            clearConnectionTimeoutLocked(connection: connection)
            let body = Data(initialBody.prefix(targetLength))
            routeRequestLocked(connection: connection, peerIP: peerIP, head: head, body: body, expectedGen: expectedGen)
            return
        }

        armConnectionTimeoutLocked(connection: connection, seconds: Self.bodyReadTimeoutSeconds)
        readRemainingBodyLocked(
            connection: connection,
            peerIP: peerIP,
            head: head,
            accumulated: initialBody,
            targetLength: targetLength,
            expectedGen: expectedGen
        )
    }

    private func readRemainingBodyLocked(
        connection: NWConnection,
        peerIP: String,
        head: DeskHubHTTPRequestHead,
        accumulated: Data,
        targetLength: Int,
        expectedGen: UInt64
    ) {
        let remaining = targetLength - accumulated.count
        guard remaining > 0 else {
            clearConnectionTimeoutLocked(connection: connection)
            routeRequestLocked(connection: connection, peerIP: peerIP, head: head, body: Data(accumulated.prefix(targetLength)), expectedGen: expectedGen)
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 64 * 1024)) { [weak self] chunk, _, isComplete, error in
            guard let self, self.generation == expectedGen else { connection.cancel(); return }
            if error != nil {
                connection.cancel()
                return
            }
            var next = accumulated
            if let chunk { next.append(chunk) }
            if next.count >= targetLength {
                self.clearConnectionTimeoutLocked(connection: connection)
                self.routeRequestLocked(connection: connection, peerIP: peerIP, head: head, body: Data(next.prefix(targetLength)), expectedGen: expectedGen)
                return
            }
            if isComplete {
                self.sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Incomplete body.")
                return
            }
            self.readRemainingBodyLocked(connection: connection, peerIP: peerIP, head: head, accumulated: next, targetLength: targetLength, expectedGen: expectedGen)
        }
    }

    // MARK: - HTTP Router

    private func routeRequestLocked(
        connection: NWConnection,
        peerIP: String,
        head: DeskHubHTTPRequestHead,
        body: Data,
        expectedGen: UInt64
    ) {
        guard expectedGen == self.generation else { connection.cancel(); return }
        pruneExpiredSessionsLocked()

        // 1. Static zero-install web app routes (public within allowed LAN/Tailscale scope)
        if head.method == "GET" {
            switch head.path {
            case "/", "/index.html":
                let html = DeskHubWebUI.indexHTML(hostName: Self.localHostDisplayName())
                sendResponseLocked(
                    connection: connection,
                    status: "200 OK",
                    contentType: "text/html; charset=utf-8",
                    body: Data(html.utf8),
                    extraHeaders: [
                        "Content-Security-Policy": "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'",
                        "Cache-Control": "no-store"
                    ]
                )
                return
            case "/app.js":
                let js = DeskHubWebUI.appJS()
                sendResponseLocked(
                    connection: connection,
                    status: "200 OK",
                    contentType: "application/javascript; charset=utf-8",
                    body: Data(js.utf8),
                    extraHeaders: ["Cache-Control": "no-store"]
                )
                return
            case "/manifest.json":
                let json = DeskHubWebUI.manifestJSON(hostName: Self.localHostDisplayName())
                sendResponseLocked(connection: connection, status: "200 OK", contentType: "application/manifest+json; charset=utf-8", body: Data(json.utf8))
                return
            case "/icon.svg":
                let svg = DeskHubWebUI.iconSVG()
                sendResponseLocked(connection: connection, status: "200 OK", contentType: "image/svg+xml; charset=utf-8", body: Data(svg.utf8))
                return
            default:
                break
            }
        }

        // 2. Pairing route (POST /api/pair)
        if head.method == "POST" && head.path == "/api/pair" {
            guard DeskHubHTTPParser.isSameOriginAllowed(origin: head.header("origin"), hostHeader: head.header("host")) else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Cross-origin request blocked.")
                return
            }
            handlePairLocked(connection: connection, peerIP: peerIP, body: body)
            return
        }

        // 3. All other /api/* routes require a valid paired session cookie.
        guard let session = authenticateSessionLocked(head: head) else {
            sendJSONErrorLocked(connection: connection, status: "401 Unauthorized", message: "Pairing required.")
            return
        }

        // Mutating routes require Same-Origin + CSRF token verification.
        if head.method != "GET" && head.method != "HEAD" {
            guard DeskHubHTTPParser.isSameOriginAllowed(origin: head.header("origin"), hostHeader: head.header("host")),
                  let suppliedCSRF = head.header("x-deskhub-csrf"),
                  DeskHubCryptoHelpers.constantTimeEquals(suppliedCSRF, session.csrfToken) else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "CSRF check failed.")
                return
            }
        }

        switch (head.method, head.path) {
        case ("GET", "/api/state"):
            let audio = Self.readSystemAudioState()
            cachedVolume = audio.volume
            cachedMuted = audio.muted
            let payload = statePayloadLocked(for: session)
            sendJSONObjectLocked(connection: connection, status: "200 OK", object: payload)

        case ("GET", "/api/events"):
            handleSSEConnectLocked(connection: connection, session: session)

        case ("POST", "/api/logout"):
            sessionsByToken.removeValue(forKey: session.token)
            cancelConnectionsForSessionLocked(sessionID: session.id)
            if sessionsByToken.isEmpty {
                latestClipboardText = ""
            }
            publishConnectedDevicesLocked()
            sendJSONObjectLocked(
                connection: connection,
                status: "200 OK",
                object: ["ok": true],
                extraHeaders: [
                    "Set-Cookie": "\(Self.sessionCookieName)=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0"
                ]
            )

        case ("POST", "/api/clipboard"):
            guard serverConfig.allowClipboardSync else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Clipboard sync is disabled.")
                return
            }
            guard let json = parseJSONObject(body), let text = json["text"] as? String else {
                sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Missing text.")
                return
            }
            let capped = String(text.prefix(DeskHubConfig.maxClipboardBytes))
            let capturedGen = self.generation
            let sessionID = session.id
            let sessionToken = session.token
            DispatchQueue.main.async {
                guard self.isRunning,
                      self.config.allowClipboardSync,
                      self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(capped, forType: .string)
                let newCount = NSPasteboard.general.changeCount
                self.serverQueue.async {
                    guard self.generation == capturedGen,
                          self.serverConfig.allowClipboardSync,
                          self.sessionsByToken[sessionToken] != nil else { return }
                    self.latestClipboardText = capped
                    self.lastObservedChangeCount = newCount
                    self.broadcastStateLocked()
                }
            }
            sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true])

        case ("POST", "/api/drop/note"):
            guard serverConfig.allowDropAndFiles else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Drop feed is disabled.")
                return
            }
            guard let json = parseJSONObject(body),
                  let rawText = json["text"] as? String else {
                sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Missing text.")
                return
            }
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Empty note.")
                return
            }
            let capped = String(trimmed.prefix(16_000))
            let lower = capped.lowercased()
            let kind: DeskHubDropKind = (lower.hasPrefix("https://") || lower.hasPrefix("http://")) && !capped.contains(" ") ? .link : .note
            let item = DeskHubDropItem(
                id: UUID().uuidString,
                kind: kind,
                direction: .fromDevice,
                senderName: session.deviceName,
                createdAt: Date(),
                text: capped,
                fileID: nil,
                fileName: nil,
                fileSize: nil,
                savedPath: nil
            )
            appendDropItemLocked(item)
            sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true, "id": item.id])

        case ("GET", _) where head.path.hasPrefix("/api/drop/file/"):
            guard serverConfig.allowDropAndFiles else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "File sharing is disabled.")
                return
            }
            let fileID = String(head.path.dropFirst("/api/drop/file/".count))
            guard !fileID.isEmpty, let fileURL = sharedFilesByID[fileID] else {
                sendJSONErrorLocked(connection: connection, status: "404 Not Found", message: "File not found.")
                return
            }
            connectionSessionIDs[ObjectIdentifier(connection)] = session.id
            streamFileDownloadLocked(connection: connection, fileURL: fileURL)

        case ("POST", "/api/media"):
            guard serverConfig.allowMediaControl else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Media control is disabled.")
                return
            }
            handleMediaActionLocked(connection: connection, session: session, body: body)

        case ("POST", "/api/input/pointer"):
            guard serverConfig.allowRemoteInput, AXIsProcessTrusted() else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Remote input is disabled or Accessibility permission is missing.")
                return
            }
            handlePointerInputLocked(connection: connection, session: session, body: body)

        case ("POST", "/api/input/text"):
            guard serverConfig.allowRemoteInput, AXIsProcessTrusted() else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Remote input is disabled or Accessibility permission is missing.")
                return
            }
            handleTextInputLocked(connection: connection, session: session, body: body)

        case ("POST", "/api/input/key"):
            guard serverConfig.allowRemoteInput, AXIsProcessTrusted() else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Remote input is disabled or Accessibility permission is missing.")
                return
            }
            handleKeyInputLocked(connection: connection, session: session, body: body)

        case ("POST", "/api/power"):
            guard serverConfig.allowPowerControl else {
                sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Power control is disabled.")
                return
            }
            handlePowerActionLocked(connection: connection, session: session, body: body)

        default:
            sendJSONErrorLocked(connection: connection, status: "404 Not Found", message: "Not found.")
        }
    }

    // MARK: - Pairing & Session Management

    private func handlePairLocked(connection: NWConnection, peerIP: String, body: Data) {
        let now = Date()
        if rateLimiter.isLocked(ip: peerIP, now: now) {
            sendJSONErrorLocked(connection: connection, status: "429 Too Many Requests", message: "Too many failed pairing attempts. Try again in a minute.")
            return
        }
        guard let json = parseJSONObject(body) else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Invalid JSON.")
            return
        }
        let rawName = (json["deviceName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceName = rawName.isEmpty ? "Web Device" : String(rawName.prefix(40))

        var matched = false
        if let suppliedQR = json["qrToken"] as? String, !suppliedQR.isEmpty {
            if now <= qrTokenExpiresAt && !qrToken.isEmpty && DeskHubCryptoHelpers.constantTimeEquals(suppliedQR, qrToken) {
                matched = true
            }
        } else if let suppliedPIN = json["pin"] as? String, !suppliedPIN.isEmpty {
            if now <= pinExpiresAt && !currentPIN.isEmpty && DeskHubCryptoHelpers.constantTimeEquals(suppliedPIN, currentPIN) {
                matched = true
            }
        }

        guard matched else {
            _ = rateLimiter.recordFailure(ip: peerIP, now: now)
            sendJSONErrorLocked(connection: connection, status: "401 Unauthorized", message: "Invalid or expired PIN/QR token.")
            return
        }

        rateLimiter.reset(ip: peerIP)
        // Single-use credentials: rotate BOTH PIN and QR token and reset refresh schedule.
        rotatePINAndQRTokenLocked()
        startTokenRefreshTimerLocked(expectedGen: generation)
        let nextPIN = currentPIN
        let nextQR = qrToken
        let port = listener?.port?.rawValue ?? 0
        let scope = serverConfig.networkScope
        DispatchQueue.main.async {
            self.pairingPIN = nextPIN
            self.updatePublishedURLs(port: port, scope: scope, qrToken: nextQR)
        }

        // Enforce maximum concurrent sessions by evicting oldest if needed.
        if sessionsByToken.count >= Self.maxSessions,
           let oldest = sessionsByToken.values.min(by: { $0.lastSeenAt < $1.lastSeenAt }) {
            sessionsByToken.removeValue(forKey: oldest.token)
            cancelConnectionsForSessionLocked(sessionID: oldest.id)
        }

        let token = DeskHubCryptoHelpers.generateHexToken(byteCount: 32)
        let csrf = DeskHubCryptoHelpers.generateHexToken(byteCount: 24)
        let rec = SessionRecord(
            id: UUID().uuidString,
            token: token,
            csrfToken: csrf,
            deviceName: deviceName,
            peerIP: peerIP,
            connectedAt: now,
            lastSeenAt: now
        )
        sessionsByToken[token] = rec
        publishConnectedDevicesLocked()

        // Seed clipboard preview ONLY when clipboard sync is enabled.
        if serverConfig.allowClipboardSync {
            DispatchQueue.main.async {
                self.captureCurrentClipboardIfSafe()
                self.updateClipboardPollingState()
            }
        }

        let cookie = "\(Self.sessionCookieName)=\(token); Path=/; HttpOnly; SameSite=Strict; Max-Age=\(Int(Self.sessionTTLSeconds))"
        sendJSONObjectLocked(
            connection: connection,
            status: "200 OK",
            object: ["ok": true, "csrfToken": csrf, "deviceId": rec.id],
            extraHeaders: ["Set-Cookie": cookie]
        )
    }

    private func authenticateSessionLocked(head: DeskHubHTTPRequestHead) -> SessionRecord? {
        guard let token = head.cookie(named: Self.sessionCookieName),
              var rec = sessionsByToken[token] else {
            return nil
        }
        let now = Date()
        if now.timeIntervalSince(rec.lastSeenAt) > Self.sessionTTLSeconds {
            sessionsByToken.removeValue(forKey: token)
            cancelConnectionsForSessionLocked(sessionID: rec.id)
            if sessionsByToken.isEmpty { latestClipboardText = "" }
            publishConnectedDevicesLocked()
            return nil
        }
        rec.lastSeenAt = now
        sessionsByToken[token] = rec
        return rec
    }

    private func pruneExpiredSessionsLocked() {
        let now = Date()
        var removedIDs: Set<String> = []
        for (tok, rec) in sessionsByToken where now.timeIntervalSince(rec.lastSeenAt) > Self.sessionTTLSeconds {
            sessionsByToken.removeValue(forKey: tok)
            removedIDs.insert(rec.id)
        }
        if !removedIDs.isEmpty {
            for sid in removedIDs {
                cancelConnectionsForSessionLocked(sessionID: sid)
            }
            if sessionsByToken.isEmpty {
                latestClipboardText = ""
            }
            publishConnectedDevicesLocked()
        }
    }

    private func publishConnectedDevicesLocked() {
        let list = sessionsByToken.values
            .sorted { $0.connectedAt > $1.connectedAt }
            .map {
                DeskHubConnectedDevice(
                    id: $0.id,
                    name: $0.deviceName,
                    peerIP: $0.peerIP,
                    connectedAt: $0.connectedAt,
                    lastSeenAt: $0.lastSeenAt
                )
            }
        DispatchQueue.main.async {
            self.connectedDevices = list
            self.updateClipboardPollingState()
        }
    }

    // MARK: - SSE & State Snapshot

    private func statePayloadLocked(for session: SessionRecord) -> [String: Any] {
        let dropsArray: [[String: Any]] = dropsSnapshot.map { item in
            var dict: [String: Any] = [
                "id": item.id,
                "kind": item.kind.rawValue,
                "direction": item.direction.rawValue,
                "senderName": item.senderName,
                "createdAt": item.createdAt.timeIntervalSince1970
            ]
            if let text = item.text { dict["text"] = text }
            if let fid = item.fileID { dict["fileID"] = fid }
            if let fname = item.fileName { dict["fileName"] = fname }
            if let fsize = item.fileSize { dict["fileSize"] = fsize }
            return dict
        }

        return [
            "hostName": Self.localHostDisplayName(),
            "deviceName": session.deviceName,
            "csrfToken": session.csrfToken,
            "clipboardText": serverConfig.allowClipboardSync ? latestClipboardText : "",
            "volume": Double(cachedVolume),
            "muted": cachedMuted,
            "capabilities": [
                "clipboard": serverConfig.allowClipboardSync,
                "drop": serverConfig.allowDropAndFiles,
                "media": serverConfig.allowMediaControl,
                "remoteInput": serverConfig.allowRemoteInput,
                "accessibilityGranted": AXIsProcessTrusted(),
                "power": serverConfig.allowPowerControl
            ],
            "drops": serverConfig.allowDropAndFiles ? dropsArray : []
        ]
    }

    private func handleSSEConnectLocked(connection: NWConnection, session: SessionRecord) {
        clearConnectionTimeoutLocked(connection: connection)
        if sseClients.count >= Self.maxSSEClients, let firstKey = sseClients.keys.first {
            sseClients.removeValue(forKey: firstKey)?.connection.cancel()
        }
        let clientID = UUID().uuidString
        let client = SSEClient(id: clientID, sessionID: session.id, connection: connection)
        sseClients[clientID] = client
        let connKey = ObjectIdentifier(connection)
        connectionSessionIDs[connKey] = session.id

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                self.sseClients.removeValue(forKey: clientID)
                self.cleanupConnectionTrackingLocked(key: connKey)
            default:
                break
            }
        }

        let headers = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-cache, no-transform\r\nConnection: keep-alive\r\nX-Content-Type-Options: nosniff\r\n\r\n"
        var initial = Data(headers.utf8)
        if let jsonData = try? JSONSerialization.data(withJSONObject: statePayloadLocked(for: session)),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            initial.append(Data("event: state\ndata: \(jsonString)\n\n".utf8))
        }
        connection.send(content: initial, completion: .contentProcessed { [weak self] err in
            if err != nil {
                self?.serverQueue.async {
                    self?.sseClients.removeValue(forKey: clientID)?.connection.cancel()
                }
            }
        })
    }

    private func broadcastStateLocked() {
        for (clientID, client) in sseClients {
            guard let session = sessionsByToken.values.first(where: { $0.id == client.sessionID }) else {
                client.connection.cancel()
                sseClients.removeValue(forKey: clientID)
                continue
            }
            guard let jsonData = try? JSONSerialization.data(withJSONObject: statePayloadLocked(for: session)),
                  let jsonString = String(data: jsonData, encoding: .utf8) else {
                continue
            }
            let frame = Data("event: state\ndata: \(jsonString)\n\n".utf8)
            client.connection.send(content: frame, completion: .contentProcessed { [weak self] err in
                if err != nil {
                    self?.serverQueue.async {
                        self?.sseClients.removeValue(forKey: clientID)?.connection.cancel()
                    }
                }
            })
        }
    }

    // MARK: - Streaming Upload & Download

    private func handleStreamingUploadLocked(
        connection: NWConnection,
        peerIP: String,
        head: DeskHubHTTPRequestHead,
        initialBody: Data,
        expectedGen: UInt64
    ) {
        pruneExpiredSessionsLocked()
        guard let session = authenticateSessionLocked(head: head) else {
            sendJSONErrorLocked(connection: connection, status: "401 Unauthorized", message: "Pairing required.")
            return
        }
        guard DeskHubHTTPParser.isSameOriginAllowed(origin: head.header("origin"), hostHeader: head.header("host")),
              let suppliedCSRF = head.header("x-deskhub-csrf"),
              DeskHubCryptoHelpers.constantTimeEquals(suppliedCSRF, session.csrfToken) else {
            sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "CSRF check failed.")
            return
        }
        guard serverConfig.allowDropAndFiles else {
            sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "File upload is disabled.")
            return
        }
        guard head.header("content-length") != nil else {
            sendJSONErrorLocked(connection: connection, status: "411 Length Required", message: "Content-Length required.")
            return
        }
        let expectedBytes = head.contentLength
        guard expectedBytes > 0 && expectedBytes <= DeskHubConfig.maxUploadBytes else {
            sendJSONErrorLocked(connection: connection, status: "413 Payload Too Large", message: "File exceeds 200 MB limit.")
            return
        }

        connectionSessionIDs[ObjectIdentifier(connection)] = session.id
        armConnectionTimeoutLocked(connection: connection, seconds: Self.uploadIdleTimeoutSeconds)

        let rawName = head.queryItems["name"] ?? "upload.bin"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-deskhub-\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tempURL) else {
            sendJSONErrorLocked(connection: connection, status: "500 Internal Server Error", message: "Cannot allocate temp file.")
            return
        }

        var written: Int64 = 0
        if !initialBody.isEmpty {
            let take = Int(min(Int64(initialBody.count), expectedBytes))
            do {
                try handle.write(contentsOf: initialBody.prefix(take))
                written += Int64(take)
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                sendJSONErrorLocked(connection: connection, status: "500 Internal Server Error", message: "Disk write error.")
                return
            }
        }

        if written >= expectedBytes {
            finalizeUploadLocked(
                connection: connection,
                session: session,
                handle: handle,
                tempURL: tempURL,
                rawName: rawName,
                byteCount: written,
                expectedGen: expectedGen
            )
            return
        }

        streamUploadChunkLocked(
            connection: connection,
            session: session,
            handle: handle,
            tempURL: tempURL,
            rawName: rawName,
            expectedBytes: expectedBytes,
            written: written,
            expectedGen: expectedGen
        )
    }

    private func streamUploadChunkLocked(
        connection: NWConnection,
        session: SessionRecord,
        handle: FileHandle,
        tempURL: URL,
        rawName: String,
        expectedBytes: Int64,
        written: Int64,
        expectedGen: UInt64
    ) {
        let remaining = expectedBytes - written
        guard remaining > 0 else {
            finalizeUploadLocked(
                connection: connection,
                session: session,
                handle: handle,
                tempURL: tempURL,
                rawName: rawName,
                byteCount: written,
                expectedGen: expectedGen
            )
            return
        }
        armConnectionTimeoutLocked(connection: connection, seconds: Self.uploadIdleTimeoutSeconds)
        let chunkCap = Int(min(remaining, 128 * 1024))
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunkCap) { [weak self] chunk, _, isComplete, error in
            guard let self,
                  self.generation == expectedGen,
                  self.serverConfig.allowDropAndFiles,
                  self.sessionsByToken[session.token] != nil else {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                connection.cancel()
                return
            }
            if error != nil {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                connection.cancel()
                return
            }
            var nextWritten = written
            if let chunk, !chunk.isEmpty {
                let take = Int(min(Int64(chunk.count), expectedBytes - nextWritten))
                do {
                    try handle.write(contentsOf: chunk.prefix(take))
                    nextWritten += Int64(take)
                } catch {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: tempURL)
                    self.sendJSONErrorLocked(connection: connection, status: "500 Internal Server Error", message: "Disk write error.")
                    return
                }
            }
            if nextWritten >= expectedBytes {
                self.finalizeUploadLocked(
                    connection: connection,
                    session: session,
                    handle: handle,
                    tempURL: tempURL,
                    rawName: rawName,
                    byteCount: nextWritten,
                    expectedGen: expectedGen
                )
                return
            }
            if isComplete {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                self.sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Upload interrupted.")
                return
            }
            self.streamUploadChunkLocked(
                connection: connection,
                session: session,
                handle: handle,
                tempURL: tempURL,
                rawName: rawName,
                expectedBytes: expectedBytes,
                written: nextWritten,
                expectedGen: expectedGen
            )
        }
    }

    private func finalizeUploadLocked(
        connection: NWConnection,
        session: SessionRecord,
        handle: FileHandle,
        tempURL: URL,
        rawName: String,
        byteCount: Int64,
        expectedGen: UInt64
    ) {
        clearConnectionTimeoutLocked(connection: connection)
        try? handle.close()
        // Re-verify generation, capability, and active session before persisting.
        guard generation == expectedGen,
              serverConfig.allowDropAndFiles,
              sessionsByToken[session.token] != nil else {
            try? FileManager.default.removeItem(at: tempURL)
            sendJSONErrorLocked(connection: connection, status: "403 Forbidden", message: "Session revoked or upload disabled.")
            return
        }

        let dir = Self.ensureIncomingDirectoryExists(for: serverConfig)
        guard let destURL = DeskHubFilenameSanitizer.uniqueDestinationURL(in: dir, rawFileName: rawName) else {
            try? FileManager.default.removeItem(at: tempURL)
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Invalid filename.")
            return
        }
        do {
            try FileManager.default.moveItem(at: tempURL, to: destURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            sendJSONErrorLocked(connection: connection, status: "500 Internal Server Error", message: "Failed to save file.")
            return
        }

        let fileID = DeskHubCryptoHelpers.generateHexToken(byteCount: 16)
        sharedFilesByID[fileID] = destURL
        let item = DeskHubDropItem(
            id: UUID().uuidString,
            kind: .file,
            direction: .fromDevice,
            senderName: session.deviceName,
            createdAt: Date(),
            text: nil,
            fileID: fileID,
            fileName: destURL.lastPathComponent,
            fileSize: byteCount,
            savedPath: destURL.path
        )
        appendDropItemLocked(item)
        sendJSONObjectLocked(
            connection: connection,
            status: "200 OK",
            object: ["ok": true, "id": item.id, "fileName": destURL.lastPathComponent, "fileSize": byteCount]
        )
    }

    private func streamFileDownloadLocked(connection: NWConnection, fileURL: URL) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize >= 0,
              fileSize <= DeskHubConfig.maxUploadBytes else {
            sendJSONErrorLocked(connection: connection, status: "404 Not Found", message: "File is no longer available or exceeds size limit.")
            return
        }
        let safeAsciiName = fileURL.lastPathComponent
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        let encodedName = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "download.bin"
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(fileSize)\r\nContent-Disposition: attachment; filename=\"\(safeAsciiName)\"; filename*=UTF-8''\(encodedName)\r\nX-Content-Type-Options: nosniff\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        armConnectionTimeoutLocked(connection: connection, seconds: Self.uploadIdleTimeoutSeconds)
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] err in
            guard let self else { try? handle.close(); connection.cancel(); return }
            if err != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self.sendNextFileChunkLocked(connection: connection, handle: handle, remainingBytes: fileSize)
        })
    }

    private func sendNextFileChunkLocked(connection: NWConnection, handle: FileHandle, remainingBytes: Int64) {
        if remainingBytes <= 0 {
            clearConnectionTimeoutLocked(connection: connection)
            try? handle.close()
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }
        armConnectionTimeoutLocked(connection: connection, seconds: Self.uploadIdleTimeoutSeconds)
        let readCap = Int(min(Int64(64 * 1024), remainingBytes))
        let data: Data
        do {
            data = try handle.read(upToCount: readCap) ?? Data()
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }
        if data.isEmpty {
            // File shrank before declared Content-Length: close immediately so client detects truncation.
            try? handle.close()
            connection.cancel()
            return
        }
        let nextRemaining = remainingBytes - Int64(data.count)
        connection.send(content: data, completion: .contentProcessed { [weak self] err in
            guard let self else { try? handle.close(); connection.cancel(); return }
            if err != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self.sendNextFileChunkLocked(connection: connection, handle: handle, remainingBytes: nextRemaining)
        })
    }

    private func appendDropItemLocked(_ item: DeskHubDropItem) {
        dropsSnapshot.insert(item, at: 0)
        if dropsSnapshot.count > DeskHubConfig.maxDropItems {
            let dropped = dropsSnapshot.suffix(from: DeskHubConfig.maxDropItems)
            for old in dropped {
                if let fid = old.fileID {
                    sharedFilesByID.removeValue(forKey: fid)
                }
            }
            dropsSnapshot = Array(dropsSnapshot.prefix(DeskHubConfig.maxDropItems))
        }
        publishDropsLocked()
        broadcastStateLocked()
    }

    private func publishDropsLocked() {
        let copy = dropsSnapshot
        DispatchQueue.main.async {
            self.dropItems = copy
        }
    }

    // MARK: - Clipboard Polling (Active ONLY while running + enabled + >= 1 connected device)

    private func updateClipboardPollingState() {
        let shouldPoll = isRunning && config.allowClipboardSync && !connectedDevices.isEmpty
        if shouldPoll {
            if clipboardPollTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
                    self?.pollClipboardTick()
                }
                timer.tolerance = 0.2
                clipboardPollTimer = timer
            }
        } else {
            clipboardPollTimer?.invalidate()
            clipboardPollTimer = nil
        }
    }

    private func pollClipboardTick() {
        guard isRunning, config.allowClipboardSync, !connectedDevices.isEmpty else { return }
        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        let capturedGen = mainThreadGeneration
        serverQueue.async {
            guard currentCount != self.lastObservedChangeCount else { return }
            self.lastObservedChangeCount = currentCount
            DispatchQueue.main.async {
                guard self.mainThreadGeneration == capturedGen else { return }
                self.captureCurrentClipboardIfSafe()
            }
        }
    }

    private func captureCurrentClipboardIfSafe() {
        guard isRunning, config.allowClipboardSync, !connectedDevices.isEmpty else { return }
        let pb = NSPasteboard.general
        let typeNames = (pb.types ?? []).map { $0.rawValue }
        if DeskHubPasteboardPrivacy.shouldExclude(pasteboardTypeNames: typeNames) {
            return
        }
        guard let str = pb.string(forType: .string), !str.isEmpty else { return }
        let capped = String(str.prefix(DeskHubConfig.maxClipboardBytes))
        let count = pb.changeCount
        serverQueue.async {
            guard self.serverConfig.allowClipboardSync, !self.sessionsByToken.isEmpty else { return }
            self.lastObservedChangeCount = count
            guard capped != self.latestClipboardText else { return }
            self.latestClipboardText = capped
            self.broadcastStateLocked()
        }
    }

    // MARK: - Media, Volume & Brightness Control

    private func handleMediaActionLocked(connection: NWConnection, session: SessionRecord, body: Data) {
        guard let json = parseJSONObject(body), let action = json["action"] as? String else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Missing action.")
            return
        }
        switch action {
        case "playPause":
            postSystemDefinedKey(16, sessionID: session.id) // NX_KEYTYPE_PLAY
        case "next":
            postSystemDefinedKey(17, sessionID: session.id) // NX_KEYTYPE_NEXT
        case "prev":
            postSystemDefinedKey(18, sessionID: session.id) // NX_KEYTYPE_PREVIOUS
        case "brightnessUp":
            postSystemDefinedKey(2, sessionID: session.id)  // NX_KEYTYPE_BRIGHTNESS_UP
        case "brightnessDown":
            postSystemDefinedKey(3, sessionID: session.id)  // NX_KEYTYPE_BRIGHTNESS_DOWN
        case "setVolume":
            if let v = json["volume"] as? Double {
                let clamped = Float(max(0.0, min(1.0, v)))
                Self.setSystemVolume(clamped)
                if clamped > 0.01 && cachedMuted {
                    Self.setSystemMuted(false)
                }
            }
        case "toggleMute":
            let cur = Self.readSystemAudioState()
            Self.setSystemMuted(!cur.muted)
        default:
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Unknown media action.")
            return
        }
        let updated = Self.readSystemAudioState()
        cachedVolume = updated.volume
        cachedMuted = updated.muted
        broadcastStateLocked()
        sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true, "volume": Double(updated.volume), "muted": updated.muted])
    }

    private func postSystemDefinedKey(_ nxKey: Int32, sessionID: String) {
        DispatchQueue.main.async {
            guard self.isRunning,
                  self.config.allowMediaControl,
                  self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
            func post(down: Bool) {
                let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
                let data1 = Int((nxKey << 16) | ((down ? 0xA : 0xB) << 8))
                if let event = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: flags,
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: data1,
                    data2: -1
                )?.cgEvent {
                    event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    event.post(tap: .cgSessionEventTap)
                }
            }
            post(down: true)
            post(down: false)
        }
    }

    private static func defaultOutputAudioDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : 0
    }

    private static func readSystemAudioState() -> (volume: Float, muted: Bool) {
        let dev = defaultOutputAudioDevice()
        guard dev != 0 else { return (0.5, false) }

        var volume: Float32 = 0.5
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(dev, &virtualAddr),
           AudioObjectGetPropertyData(dev, &virtualAddr, 0, nil, &volSize, &volume) == noErr {
            // Virtual main volume read cleanly.
        } else {
            for ch: UInt32 in [0, 1, 2] {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: ch
                )
                if AudioObjectHasProperty(dev, &addr),
                   AudioObjectGetPropertyData(dev, &addr, 0, nil, &volSize, &volume) == noErr {
                    break
                }
            }
        }

        var muteVal: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(dev, &muteAddr) {
            _ = AudioObjectGetPropertyData(dev, &muteAddr, 0, nil, &muteSize, &muteVal)
        }
        return (max(0, min(1, volume)), muteVal != 0)
    }

    private static func setSystemVolume(_ value: Float) {
        let dev = defaultOutputAudioDevice()
        guard dev != 0 else { return }
        var vol = Float32(max(0, min(1, value)))
        let size = UInt32(MemoryLayout<Float32>.size)
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(dev, &virtualAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(dev, &virtualAddr, &settable) == noErr, settable.boolValue {
                _ = AudioObjectSetPropertyData(dev, &virtualAddr, 0, nil, size, &vol)
                return
            }
        }
        for ch: UInt32 in [0, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(dev, &addr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue {
                    _ = AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &vol)
                }
            }
        }
    }

    private static func setSystemMuted(_ muted: Bool) {
        let dev = defaultOutputAudioDevice()
        guard dev != 0 else { return }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(dev, &addr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue {
                _ = AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &val)
            }
        }
    }

    // MARK: - Opt-In Remote Input (Zero CGEventTap, tagged 0x564F5253)

    private func handlePointerInputLocked(connection: NWConnection, session: SessionRecord, body: Data) {
        guard let json = parseJSONObject(body), let type = json["type"] as? String else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Invalid pointer payload.")
            return
        }
        let dx = max(-400.0, min(400.0, (json["dx"] as? Double) ?? 0))
        let dy = max(-400.0, min(400.0, (json["dy"] as? Double) ?? 0))
        let sessionID = session.id

        DispatchQueue.main.async {
            guard self.isRunning,
                  self.config.allowRemoteInput,
                  AXIsProcessTrusted(),
                  self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
            let source = CGEventSource(stateID: .hidSystemState)
            let currentLoc = CGEvent(source: nil)?.location ?? .zero
            switch type {
            case "move":
                let nextPoint = Self.clampToDisplayBounds(CGPoint(x: currentLoc.x + dx, y: currentLoc.y + dy))
                if let ev = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: nextPoint, mouseButton: .left) {
                    ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    ev.post(tap: .cghidEventTap)
                }
            case "click":
                if let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: currentLoc, mouseButton: .left),
                   let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: currentLoc, mouseButton: .left) {
                    down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    down.post(tap: .cghidEventTap)
                    up.post(tap: .cghidEventTap)
                }
            case "rightClick":
                if let down = CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: currentLoc, mouseButton: .right),
                   let up = CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: currentLoc, mouseButton: .right) {
                    down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    down.post(tap: .cghidEventTap)
                    up.post(tap: .cghidEventTap)
                }
            case "scroll":
                let wheelY = Int32(max(-600, min(600, dy.rounded())))
                let wheelX = Int32(max(-600, min(600, dx.rounded())))
                if let ev = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: wheelY, wheel2: wheelX, wheel3: 0) {
                    ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    ev.post(tap: .cghidEventTap)
                }
            default:
                break
            }
        }
        sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true])
    }

    private static func clampToDisplayBounds(_ point: CGPoint) -> CGPoint {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return point
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return point
        }
        var unionRect = CGRect.null
        for d in displays {
            unionRect = unionRect.union(CGDisplayBounds(d))
        }
        guard !unionRect.isNull else { return point }
        return CGPoint(
            x: max(unionRect.minX, min(unionRect.maxX - 1, point.x)),
            y: max(unionRect.minY, min(unionRect.maxY - 1, point.y))
        )
    }

    private func handleTextInputLocked(connection: NWConnection, session: SessionRecord, body: Data) {
        guard let json = parseJSONObject(body), let raw = json["text"] as? String, !raw.isEmpty else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Missing text.")
            return
        }
        let text = String(raw.prefix(2000))
        let sessionID = session.id
        DispatchQueue.main.async {
            guard self.isRunning,
                  self.config.allowRemoteInput,
                  AXIsProcessTrusted(),
                  self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
            guard let source = CGEventSource(stateID: .hidSystemState) else { return }
            let utf16 = Array(text.utf16)
            var idx = 0
            while idx < utf16.count {
                let end = min(idx + 16, utf16.count)
                var chunk = Array(utf16[idx..<end])
                if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                   let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                    down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                    up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                    down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
                    down.post(tap: .cgSessionEventTap)
                    up.post(tap: .cgSessionEventTap)
                }
                idx = end
            }
        }
        sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true])
    }

    private func handleKeyInputLocked(connection: NWConnection, session: SessionRecord, body: Data) {
        guard let json = parseJSONObject(body), let key = json["key"] as? String else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Missing key.")
            return
        }
        let spec: (CGKeyCode, CGEventFlags)?
        switch key {
        case "escape":    spec = (53, [])
        case "tab":       spec = (48, [])
        case "backspace": spec = (51, [])
        case "enter":     spec = (36, [])
        case "space":     spec = (49, [])
        case "left":      spec = (123, [])
        case "right":     spec = (124, [])
        case "down":      spec = (125, [])
        case "up":        spec = (126, [])
        case "cmd+c":     spec = (8, .maskCommand)
        case "cmd+v":     spec = (9, .maskCommand)
        case "cmd+z":     spec = (6, .maskCommand)
        case "cmd+a":     spec = (0, .maskCommand)
        case "cmd+w":     spec = (13, .maskCommand)
        case "cmd+tab":   spec = (48, .maskCommand)
        case "cmd+space": spec = (49, .maskCommand)
        default:          spec = nil
        }
        guard let (code, flags) = spec else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Unsupported key.")
            return
        }
        let sessionID = session.id
        DispatchQueue.main.async {
            guard self.isRunning,
                  self.config.allowRemoteInput,
                  AXIsProcessTrusted(),
                  self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
            guard let source = CGEventSource(stateID: .hidSystemState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else {
                return
            }
            down.flags = flags
            up.flags = flags
            down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
            up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        }
        sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true])
    }

    // MARK: - Opt-In Power Control

    private func handlePowerActionLocked(connection: NWConnection, session: SessionRecord, body: Data) {
        guard let json = parseJSONObject(body), let action = json["action"] as? String else {
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Missing action.")
            return
        }
        let sessionID = session.id
        switch action {
        case "lock":
            DispatchQueue.main.async {
                guard self.isRunning,
                      self.config.allowPowerControl,
                      self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
                if let fn = Self.lockScreenFunction {
                    _ = fn()
                }
            }
        case "sleepDisplay":
            DispatchQueue.main.async {
                guard self.isRunning,
                      self.config.allowPowerControl,
                      self.connectedDevices.contains(where: { $0.id == sessionID }) else { return }
                DispatchQueue.global(qos: .utility).async {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                    proc.arguments = ["displaysleepnow"]
                    try? proc.run()
                }
            }
        default:
            sendJSONErrorLocked(connection: connection, status: "400 Bad Request", message: "Unknown power action.")
            return
        }
        sendJSONObjectLocked(connection: connection, status: "200 OK", object: ["ok": true])
    }

    // MARK: - HTTP Response Helpers

    private func parseJSONObject(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func sendJSONObjectLocked(
        connection: NWConnection,
        status: String,
        object: [String: Any],
        extraHeaders: [String: String] = [:]
    ) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        var headers = extraHeaders
        headers["Cache-Control"] = "no-store"
        sendResponseLocked(
            connection: connection,
            status: status,
            contentType: "application/json; charset=utf-8",
            body: data,
            extraHeaders: headers
        )
    }

    private func sendJSONErrorLocked(connection: NWConnection, status: String, message: String) {
        sendJSONObjectLocked(connection: connection, status: status, object: ["ok": false, "error": message])
    }

    private func sendResponseLocked(
        connection: NWConnection,
        status: String,
        contentType: String,
        body: Data,
        extraHeaders: [String: String] = [:]
    ) {
        clearConnectionTimeoutLocked(connection: connection)
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "X-Content-Type-Options: nosniff",
            "Referrer-Policy: no-referrer",
            "Connection: close"
        ]
        for (k, v) in extraHeaders {
            headerLines.append("\(k): \(v)")
        }
        let headerString = headerLines.joined(separator: "\r\n") + "\r\n\r\n"
        var payload = Data(headerString.utf8)
        payload.append(body)
        connection.send(content: payload, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
