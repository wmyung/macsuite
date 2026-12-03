// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import CoreMedia
import CSystemBridge
import Darwin
import Foundation
import ImageIO
import Network
import ScreenCaptureKit
import UniformTypeIdentifiers
import VideoToolbox

/// Turns any Tailscale-connected device (iPad, iPhone, another Mac, Windows PC, Android)
/// into a real macOS extended secondary monitor with ZERO client app installation:
/// creates a dedicated 2nd `CGVirtualDisplay` (`0x5645` / `0x4D53_0002`), captures it
/// via ScreenCaptureKit, encodes hardware JPEG frames on a dedicated queue, and serves a
/// hardened Tailscale-only HTTP + `NWProtocolWebSocket` HTML5/Canvas/PWA viewer.
final class TailscaleDisplayService: NSObject, ObservableObject {
    static let shared = TailscaleDisplayService()

    let isSupported: Bool = macsuite_virtual_display_is_supported()

    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isStarting: Bool = false
    @Published private(set) var extendedDisplayID: CGDirectDisplayID?
    @Published private(set) var tailscaleIPv4: String?
    @Published private(set) var httpPort: UInt16 = 0
    @Published private(set) var wsPort: UInt16 = 0
    @Published private(set) var connectionURL: String?
    @Published private(set) var qrCodeImage: NSImage?
    @Published private(set) var activeWidth: Int = TailscaleDisplayPreset.ipadPro13.width
    @Published private(set) var activeHeight: Int = TailscaleDisplayPreset.ipadPro13.height
    @Published private(set) var connectedClientInfo: String?
    @Published private(set) var clientViewportSize: CGSize?
    @Published private(set) var liveFPS: Int = 0
    @Published private(set) var hasScreenRecordingPermission: Bool = CGPreflightScreenCaptureAccess()
    @Published private(set) var hasAccessibilityPermission: Bool = CGPreflightPostEventAccess()
    @Published private(set) var lastError: String?
    @Published private(set) var statusNote: String?

    @Published var selectedPreset: TailscaleDisplayPreset = .ipadPro13
    @Published var placement: TailscaleDisplayPlacement = .right
    @Published var quality: TailscaleDisplayQuality = .balanced
    /// Default OFF: host user must explicitly opt in to allow remote touch/mouse clicks on the secondary monitor.
    @Published var allowRemoteInput: Bool = false

    // MARK: - Internal State

    private let netQueue = DispatchQueue(label: "com.wmyung.macsuite.ts-display.net", qos: .userInitiated)
    private let captureQueue = DispatchQueue(label: "com.wmyung.macsuite.ts-display.capture", qos: .userInteractive)
    private let encodeQueue = DispatchQueue(label: "com.wmyung.macsuite.ts-display.encode", qos: .userInitiated)

    private var handle: MacSuiteVirtualDisplayRef?
    private var activeVirtualToken: UInt64 = 0
    private var sessionGeneration: UInt64 = 0
    private var sessionToken: String = ""

    private var httpListener: NWListener?
    private var wsListener: NWListener?
    private var statsTimer: Timer?
    private var screenObserver: NSObjectProtocol?

    // Capture & cross-queue mirror state (guarded strictly by streamLock — never cross-queue sync)
    private let streamLock = NSLock()
    private var scStream: SCStream?
    private var encodeInFlight: Bool = false
    private var currentQualityProfile: TailscaleDisplayQuality = .balanced
    private var currentAllowInput: Bool = false
    private var currentExtendedDisplayID: CGDirectDisplayID = 0
    private var lockedSessionGeneration: UInt64 = 0
    private var lockedSessionToken: String = ""
    private var lockedIsRunning: Bool = false
    private var lockedHasAuthenticatedClient: Bool = false
    private var lockedClientViewport: (w: Int, h: Int, dpr: Double)?
    private var lockedMouseButtonsDown: UInt8 = 0
    private var lockedLastMousePoint: CGPoint?
    private var frameSequence: UInt32 = 0
    private var lastAckedSequence: UInt32 = 0
    private var lastSentFrameTime: CFAbsoluteTime = 0
    private var framesSentInWindow: Int = 0
    private var lastFPSResetTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    // Active WebSocket client state (owned exclusively by netQueue)
    private var activeClientConnection: NWConnection?
    private var activeClientID: UUID?
    private var activeClientPeerIP: String?
    private var rateLimiter = TailscaleDisplayRateLimiter()
    private var expectedHostIP: String = ""
    private var expectedHTTPPort: UInt16 = 0
    private var expectedWSPort: UInt16 = 0
    private var cachedHostName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName

    private static let maxInFlightUnackedFrames: UInt32 = 3

    private override init() {
        super.init()
        loadPreferences()
    }

    // MARK: - Preferences

    private func loadPreferences() {
        let d = UserDefaults.standard
        selectedPreset = TailscaleDisplayPreset.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayPreset))
        placement = TailscaleDisplayPlacement.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayPlacement))
        quality = TailscaleDisplayQuality.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayQuality))
        activeWidth = selectedPreset.width
        activeHeight = selectedPreset.height
        streamLock.withLock {
            currentQualityProfile = quality
        }
    }

    func refreshEnvironment() {
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        hasAccessibilityPermission = CGPreflightPostEventAccess()
        if let quickIP = Self.cachedAuthoritativeTailscaleIPv4() {
            tailscaleIPv4 = quickIP
            return
        }
        netQueue.async { [weak self] in
            let detected = Self.resolveAuthoritativeTailscaleIPv4()
            DispatchQueue.main.async {
                self?.tailscaleIPv4 = detected
            }
        }
    }

    func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        }
    }

    func requestAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.hasAccessibilityPermission = CGPreflightPostEventAccess()
        }
    }

    // MARK: - Start / Stop

    func start() {
        DispatchQueue.main.async {
            self.startOnMain()
        }
    }

    func stop() {
        if Thread.isMainThread {
            stopOnMain()
        } else {
            DispatchQueue.main.sync {
                self.stopOnMain()
            }
        }
    }

    func setPreset(_ preset: TailscaleDisplayPreset) {
        selectedPreset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: DefaultsKey.tailscaleDisplayPreset)
        activeWidth = preset.width
        activeHeight = preset.height
        if isRunning {
            applyResolutionOnMain(width: preset.width, height: preset.height)
        }
    }

    func setPlacement(_ newPlacement: TailscaleDisplayPlacement) {
        placement = newPlacement
        UserDefaults.standard.set(newPlacement.rawValue, forKey: DefaultsKey.tailscaleDisplayPlacement)
        if isRunning, let extID = extendedDisplayID {
            applyExtendedPlacement(displayID: extID, placement: newPlacement)
        }
    }

    func setQuality(_ newQuality: TailscaleDisplayQuality) {
        quality = newQuality
        UserDefaults.standard.set(newQuality.rawValue, forKey: DefaultsKey.tailscaleDisplayQuality)
        streamLock.withLock {
            currentQualityProfile = newQuality
        }
        if isRunning {
            updateCaptureStreamConfiguration()
        }
    }

    func setAllowRemoteInput(_ enabled: Bool) {
        if enabled && !CGPreflightPostEventAccess() {
            allowRemoteInput = false
            hasAccessibilityPermission = false
            requestAccessibilityPermission()
            let isKo = L10n.shared.language == .ko
            lastError = isKo
                ? "원격 터치/마우스 입력을 켜려면 손쉬운 사용(Accessibility) 권한이 필요합니다."
                : "Accessibility permission is required to enable remote touch/mouse input."
            return
        }
        allowRemoteInput = enabled
        hasAccessibilityPermission = CGPreflightPostEventAccess()
        streamLock.withLock {
            currentAllowInput = enabled
        }
        if !enabled {
            releaseHeldHostMouseButtons()
        }
        broadcastConfigToActiveClient(allowInput: enabled)
    }

    func applyClientAutoFit() {
        guard isRunning, let vp = clientViewportSize,
              let norm = TailscaleDisplayGeometry.normalizedViewportResolution(
                viewportWidth: Int(vp.width.rounded()),
                viewportHeight: Int(vp.height.rounded())
              ) else { return }
        applyResolutionOnMain(width: norm.width, height: norm.height)
    }

    func copyConnectionURL() {
        guard let url = connectionURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        let isKo = L10n.shared.language == .ko
        statusNote = isKo ? "연결 주소를 클립보드에 복사했습니다." : "Connection URL copied to clipboard."
    }

    // MARK: - Main-Thread Lifecycle

    private func startOnMain() {
        guard !isRunning, !isStarting else { return }
        let isKo = L10n.shared.language == .ko
        lastError = nil
        statusNote = nil

        guard isSupported else {
            lastError = isKo
                ? "이 macOS 버전에서는 가상 보조 모니터 API를 사용할 수 없습니다."
                : "Virtual display API is unavailable on this macOS version."
            return
        }

        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        guard hasScreenRecordingPermission else {
            lastError = isKo
                ? "보조 모니터 화면을 전송하려면 macOS 화면 기록(Screen Recording) 권한이 필요합니다."
                : "Screen Recording permission is required to stream the extended monitor."
            requestScreenRecordingPermission()
            return
        }

        isStarting = true
        sessionGeneration &+= 1
        let gen = sessionGeneration
        let token = TailscaleDisplaySecurity.generateSessionToken()
        sessionToken = token
        cachedHostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        streamLock.withLock {
            lockedSessionGeneration = gen
            lockedSessionToken = token
            lockedIsRunning = false
            lockedHasAuthenticatedClient = false
            lockedClientViewport = nil
        }

        // Resolve authoritative Tailscale daemon IPv4 (verified on an active utun* interface) off main thread.
        netQueue.async { [weak self] in
            guard let self else { return }
            let resolvedIP = Self.resolveAuthoritativeTailscaleIPv4()
            DispatchQueue.main.async {
                guard self.sessionGeneration == gen else { return }
                guard let tsIP = resolvedIP else {
                    self.tailscaleIPv4 = nil
                    self.isStarting = false
                    self.lastError = isKo
                        ? "활성 Tailscale 인터페이스(utun · 100.64.0.0/10)를 확인하지 못했습니다. Tailscale이 실행·로그인되어 있는지 확인해 주세요."
                        : "Could not verify an active Tailscale utun interface (100.64.0.0/10). Ensure Tailscale is connected."
                    return
                }
                self.tailscaleIPv4 = tsIP
                self.continueStartWithVerifiedTailscaleIP(tsIP, token: token, generation: gen, isKo: isKo)
            }
        }
    }

    private func continueStartWithVerifiedTailscaleIP(_ tsIP: String, token: String, generation gen: UInt64, isKo: Bool) {
        // 1. Start Tailscale-only WebSocket & HTTP listeners first so we know exact ephemeral ports.
        startNetworkListeners(tailscaleIP: tsIP, generation: gen) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.sessionGeneration == gen else { return }
                switch result {
                case .failure(let msg):
                    self.isStarting = false
                    self.lastError = msg.localizedDescription
                    self.stopNetworkListeners()
                case .success(let ports):
                    self.httpPort = ports.httpPort
                    self.wsPort = ports.wsPort
                    // 2. Create the dedicated secondary CGVirtualDisplay (0x5645 / 0x4D53_0002).
                    guard let extID = self.createExtendedVirtualDisplay(
                        targetWidth: self.activeWidth,
                        targetHeight: self.activeHeight
                    ) else {
                        self.isStarting = false
                        self.stopNetworkListeners()
                        self.lastError = isKo
                            ? "확장 가상 모니터를 생성하지 못했습니다."
                            : "Could not create the secondary virtual display."
                        return
                    }
                    self.extendedDisplayID = extID
                    self.streamLock.withLock {
                        self.currentExtendedDisplayID = extID
                        self.currentQualityProfile = self.quality
                        self.currentAllowInput = self.allowRemoteInput
                        self.lockedIsRunning = true
                        self.frameSequence = 0
                        self.lastAckedSequence = 0
                    }

                    let urlStr = TailscaleDisplaySecurity.connectionURLString(
                        tailscaleIP: tsIP,
                        httpPort: ports.httpPort,
                        token: token
                    )
                    self.connectionURL = urlStr
                    self.qrCodeImage = QRCodeGeneratorSupport.renderNSImage(
                        payload: urlStr,
                        correctionLevel: .medium,
                        pixelSize: 480
                    )
                    self.isStarting = false
                    self.isRunning = true
                    self.statusNote = isKo
                        ? "QR 코드를 스캔하거나 연결 주소를 열면 바로 보조 모니터가 표시됩니다."
                        : "Scan the QR code or open the URL on any Tailscale device."

                    self.installScreenObserver()
                    self.startStatsTimer()

                    // Allow WindowServer a short settle window before positioning + starting SCStream.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        guard let self, self.sessionGeneration == gen, self.isRunning else { return }
                        self.applyExtendedModeAndPlacement(
                            displayID: extID,
                            width: self.activeWidth,
                            height: self.activeHeight,
                            placement: self.placement
                        )
                        self.startCaptureStream(displayID: extID, generation: gen)
                    }
                }
            }
        }
    }

    /// Strict teardown order:
    /// 1) invalidate generation -> 2) stop SCStream & wait -> 3) close WS/HTTP listeners -> 4) destroy CGVirtualDisplay.
    private func stopOnMain() {
        guard isRunning || isStarting || handle != nil || httpListener != nil || wsListener != nil else { return }
        sessionGeneration &+= 1
        isRunning = false
        isStarting = false

        statsTimer?.invalidate()
        statsTimer = nil
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }

        // Step 0: Release any held remote mouse buttons before tearing down.
        releaseHeldHostMouseButtons()

        // Step 1: Stop ScreenCaptureKit BEFORE destroying the virtual display.
        let streamToStop: SCStream? = streamLock.withLock {
            let s = scStream
            scStream = nil
            currentExtendedDisplayID = 0
            lockedSessionGeneration = sessionGeneration
            lockedSessionToken = ""
            lockedIsRunning = false
            lockedHasAuthenticatedClient = false
            lockedClientViewport = nil
            encodeInFlight = false
            return s
        }
        if let streamToStop {
            let sem = DispatchSemaphore(value: 0)
            streamToStop.stopCapture { _ in
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 1.0)
        }

        // Step 2: Close WebSocket & HTTP listeners.
        stopNetworkListeners()

        // Step 3: Destroy the secondary CGVirtualDisplay handle.
        activeVirtualToken &+= 1
        if let h = handle {
            handle = nil
            macsuite_virtual_display_destroy(h)
        }

        extendedDisplayID = nil
        httpPort = 0
        wsPort = 0
        sessionToken = ""
        connectionURL = nil
        qrCodeImage = nil
        connectedClientInfo = nil
        clientViewportSize = nil
        liveFPS = 0
        statusNote = nil
        DisplayModeService.shared.refresh()
    }

    // MARK: - Secondary CGVirtualDisplay Creation & Arrangement

    private func buildExtendedModeSpecs(extraWidth: Int? = nil, extraHeight: Int? = nil) -> [MacSuiteVirtualDisplayModeSpec] {
        var seen = Set<String>()
        var specs: [MacSuiteVirtualDisplayModeSpec] = []
        func add(_ w: Int, _ h: Int) {
            guard w >= 800, w <= 3840, h >= 430, h <= 2160 else { return }
            let evenW = (w % 2 == 0) ? w : (w - 1)
            let key = "\(evenW)x\(h)"
            if seen.insert(key).inserted {
                specs.append(MacSuiteVirtualDisplayModeSpec(width: UInt32(evenW), height: UInt32(h), refresh_rate: 60.0))
            }
        }
        for preset in TailscaleDisplayPreset.allCases {
            add(preset.width, preset.height)
        }
        if let ew = extraWidth, let eh = extraHeight {
            add(ew, eh)
        }
        return specs
    }

    private func createExtendedVirtualDisplay(targetWidth: Int, targetHeight: Int) -> CGDirectDisplayID? {
        activeVirtualToken &+= 1
        let token = activeVirtualToken
        let specs = buildExtendedModeSpecs(extraWidth: targetWidth, extraHeight: targetHeight)
        guard !specs.isEmpty else { return nil }

        let tiers: [(UInt32, UInt32)] = [(3840, 2160), (2560, 1440)]
        for (maxW, maxH) in tiers {
            let filtered = specs.filter { $0.width <= maxW && $0.height <= maxH }
            guard !filtered.isEmpty else { continue }
            var outID: UInt32 = 0
            let created: MacSuiteVirtualDisplayRef? = VirtualDisplayIdentity.extendedDisplayName.withCString { cName in
                filtered.withUnsafeBufferPointer { buf in
                    var cfg = MacSuiteVirtualDisplayConfig(
                        name: cName,
                        vendor_id: VirtualDisplayIdentity.vendorID,
                        product_id: VirtualDisplayIdentity.extendedProductID,
                        serial_number: VirtualDisplayIdentity.extendedSerialNumber,
                        max_pixels_wide: maxW,
                        max_pixels_high: maxH,
                        width_mm: 300.0,
                        height_mm: 210.0,
                        hi_dpi: false,
                        rotation: 0,
                        modes: buf.baseAddress,
                        mode_count: Int32(buf.count)
                    )
                    return macsuite_virtual_display_create(
                        &cfg,
                        Self.virtualDisplayTerminatedTrampoline,
                        token,
                        &outID
                    )
                }
            }
            if let created, outID != 0 {
                handle = created
                return outID
            }
        }
        return nil
    }

    private static let virtualDisplayTerminatedTrampoline: MacSuiteVirtualDisplayTerminationCallback = { token, _ in
        DispatchQueue.main.async {
            let svc = TailscaleDisplayService.shared
            guard svc.activeVirtualToken == token, svc.isRunning else { return }
            let isKo = L10n.shared.language == .ko
            svc.lastError = isKo
                ? "WindowServer에 의해 보조 모니터 세션이 종료되었습니다."
                : "Extended virtual display was terminated by WindowServer."
            svc.stopOnMain()
        }
    }

    private func applyResolutionOnMain(width: Int, height: Int) {
        guard let extID = extendedDisplayID, let h = handle else { return }
        let evenW = (width % 2 == 0) ? width : max(800, width - 1)
        let evenH = (height % 2 == 0) ? height : max(430, height - 1)
        activeWidth = evenW
        activeHeight = evenH

        let specs = buildExtendedModeSpecs(extraWidth: evenW, extraHeight: evenH)
        _ = specs.withUnsafeBufferPointer { buf in
            macsuite_virtual_display_apply_settings(h, false, 0, buf.baseAddress, Int32(buf.count))
        }

        let gen = sessionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.sessionGeneration == gen, self.isRunning else { return }
            self.applyExtendedModeAndPlacement(
                displayID: extID,
                width: evenW,
                height: evenH,
                placement: self.placement
            )
            self.updateCaptureStreamConfiguration()
        }
    }

    private func applyExtendedModeAndPlacement(
        displayID: CGDirectDisplayID,
        width: Int,
        height: Int,
        placement: TailscaleDisplayPlacement
    ) {
        let opts: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any] as CFDictionary
        if let rawModes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] {
            if let match = rawModes.first(where: { $0.width == width && $0.height == height && $0.pixelWidth == width })
                ?? rawModes.first(where: { $0.width == width && $0.height == height }) {
                var config: CGDisplayConfigRef?
                if CGBeginDisplayConfiguration(&config) == .success, let config {
                    CGConfigureDisplayWithDisplayMode(config, displayID, match, nil)
                    CGCompleteDisplayConfiguration(config, .forSession)
                }
            }
        }
        applyExtendedPlacement(displayID: displayID, placement: placement)
        DisplayModeService.shared.refresh()
    }

    private func applyExtendedPlacement(displayID: CGDirectDisplayID, placement: TailscaleDisplayPlacement) {
        let primaryID = CGMainDisplayID()
        guard primaryID != 0, primaryID != displayID else { return }
        let primaryBounds = CGDisplayBounds(primaryID)
        let extBounds = CGDisplayBounds(displayID)
        guard primaryBounds.width > 0, extBounds.width > 0 else { return }
        let origin = TailscaleDisplayGeometry.extendedOrigin(
            extendedSize: extBounds.size,
            primaryBounds: primaryBounds,
            placement: placement
        )
        var config: CGDisplayConfigRef?
        if CGBeginDisplayConfiguration(&config) == .success, let config {
            CGConfigureDisplayOrigin(config, displayID, Int32(origin.x.rounded()), Int32(origin.y.rounded()))
            CGCompleteDisplayConfiguration(config, .forSession)
        }
    }

    private func installScreenObserver() {
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.isRunning, let extID = self.extendedDisplayID else { return }
                let bounds = CGDisplayBounds(extID)
                if bounds.width > 0 && bounds.height > 0 {
                    self.activeWidth = Int(bounds.width.rounded())
                    self.activeHeight = Int(bounds.height.rounded())
                }
            }
        }
    }

    // MARK: - ScreenCaptureKit Capture Pipeline

    private func startCaptureStream(displayID: CGDirectDisplayID, generation: UInt64) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async {
                    guard self.sessionGeneration == generation, self.isRunning else { return }
                    self.lastError = error.localizedDescription
                }
                return
            }
            guard let scDisplay = content?.displays.first(where: { $0.displayID == displayID }) else {
                // Retry once shortly if WindowServer hasn't exposed the new display to SCK yet.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.sessionGeneration == generation, self.isRunning else { return }
                    self.startCaptureStreamOnce(displayID: displayID, generation: generation)
                }
                return
            }
            self.attachAndStartSCStream(for: scDisplay, generation: generation)
        }
    }

    private func startCaptureStreamOnce(displayID: CGDirectDisplayID, generation: UInt64) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self else { return }
            guard let scDisplay = content?.displays.first(where: { $0.displayID == displayID }) else {
                DispatchQueue.main.async {
                    guard self.sessionGeneration == generation, self.isRunning else { return }
                    let isKo = L10n.shared.language == .ko
                    self.lastError = error?.localizedDescription ?? (isKo
                        ? "ScreenCaptureKit에서 확장 디스플레이를 찾지 못했습니다."
                        : "ScreenCaptureKit could not find the extended virtual display.")
                }
                return
            }
            self.attachAndStartSCStream(for: scDisplay, generation: generation)
        }
    }

    private func makeStreamConfiguration(displayWidth: Int, displayHeight: Int) -> SCStreamConfiguration {
        let (profile, vp) = streamLock.withLock { (currentQualityProfile, lockedClientViewport) }
        let clientPxW = vp.map { Int((Double($0.w) * min(2.0, max(1.0, $0.dpr))).rounded()) }
        let clientPxH = vp.map { Int((Double($0.h) * min(2.0, max(1.0, $0.dpr))).rounded()) }
        let dims = TailscaleDisplayGeometry.streamEncodeDimensions(
            displayWidth: displayWidth,
            displayHeight: displayHeight,
            clientPixelWidth: clientPxW,
            clientPixelHeight: clientPxH,
            maxLongEdge: profile.maxEncodeLongEdge
        )
        let cfg = SCStreamConfiguration()
        cfg.width = dims.width
        cfg.height = dims.height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(profile.targetFPS))
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = true
        cfg.queueDepth = 3
        return cfg
    }

    private func attachAndStartSCStream(for scDisplay: SCDisplay, generation: UInt64) {
        let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
        let cfg = makeStreamConfiguration(displayWidth: scDisplay.width, displayHeight: scDisplay.height)
        let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        } catch {
            DispatchQueue.main.async {
                guard self.sessionGeneration == generation else { return }
                self.lastError = error.localizedDescription
            }
            return
        }

        // Atomically verify session generation AND publish scStream under the same lock
        // so concurrent stopOnMain() can never miss a newly created stream.
        let registered: Bool = streamLock.withLock {
            guard self.lockedSessionGeneration == generation, self.lockedIsRunning else {
                return false
            }
            self.scStream = stream
            return true
        }
        guard registered else { return }

        stream.startCapture { [weak self] error in
            guard let self else { return }
            let stillActive = self.streamLock.withLock {
                self.lockedSessionGeneration == generation && self.lockedIsRunning && self.scStream === stream
            }
            if !stillActive {
                stream.stopCapture { _ in }
                return
            }
            if let error {
                DispatchQueue.main.async {
                    guard self.sessionGeneration == generation, self.isRunning else { return }
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    private func updateCaptureStreamConfiguration() {
        let stream = streamLock.withLock { scStream }
        guard let stream else { return }
        let cfg = makeStreamConfiguration(displayWidth: activeWidth, displayHeight: activeHeight)
        stream.updateConfiguration(cfg) { _ in }
    }

    // MARK: - Tailscale-Only HTTP & WebSocket Servers (NWListener)

    private func startNetworkListeners(
        tailscaleIP: String,
        generation: UInt64,
        completion: @escaping (Result<(httpPort: UInt16, wsPort: UInt16), Error>) -> Void
    ) {
        netQueue.async { [weak self] in
            guard let self else { return }
            guard let ipv4 = IPv4Address(tailscaleIP) else {
                completion(.failure(NSError(domain: "TailscaleDisplay", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid Tailscale IPv4 address."
                ])))
                return
            }

            self.expectedHostIP = tailscaleIP
            self.rateLimiter = TailscaleDisplayRateLimiter()

            // 1. WebSocket Listener (native Apple NWProtocolWebSocket)
            let wsOptions = NWProtocolWebSocket.Options()
            wsOptions.autoReplyPing = true
            wsOptions.maximumMessageSize = 262_144
            wsOptions.setClientRequestHandler(self.netQueue) { [weak self] _, headers in
                guard let self else {
                    return NWProtocolWebSocket.Response(status: .reject, subprotocol: nil, additionalHeaders: nil)
                }
                let origin = headers.first(where: { $0.name.lowercased() == "origin" })?.value
                let validOrigin = TailscaleDisplaySecurity.isValidWebSocketOrigin(
                    origin,
                    expectedHost: self.expectedHostIP,
                    expectedHTTPPort: self.expectedHTTPPort
                )
                guard validOrigin else {
                    return NWProtocolWebSocket.Response(status: .reject, subprotocol: nil, additionalHeaders: nil)
                }
                return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil, additionalHeaders: nil)
            }

            let wsParams = NWParameters.tcp
            wsParams.allowLocalEndpointReuse = true
            wsParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(ipv4), port: .any)
            wsParams.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

            // 2. HTTP Listener
            let httpParams = NWParameters.tcp
            httpParams.allowLocalEndpointReuse = true
            httpParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(ipv4), port: .any)

            do {
                let wsL = try NWListener(using: wsParams)
                let httpL = try NWListener(using: httpParams)
                self.wsListener = wsL
                self.httpListener = httpL

                var wsReadyPort: UInt16 = 0
                var httpReadyPort: UInt16 = 0
                var finished = false

                func finishOnce(_ result: Result<(httpPort: UInt16, wsPort: UInt16), Error>) {
                    guard !finished else { return }
                    finished = true
                    completion(result)
                }

                func checkBothReady() {
                    if wsReadyPort != 0 && httpReadyPort != 0 {
                        self.expectedHTTPPort = httpReadyPort
                        self.expectedWSPort = wsReadyPort
                        finishOnce(.success((httpPort: httpReadyPort, wsPort: wsReadyPort)))
                    }
                }

                wsL.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        wsReadyPort = wsL.port?.rawValue ?? 0
                        checkBothReady()
                    case .failed(let err):
                        finishOnce(.failure(err))
                    default:
                        break
                    }
                }
                httpL.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        httpReadyPort = httpL.port?.rawValue ?? 0
                        checkBothReady()
                    case .failed(let err):
                        finishOnce(.failure(err))
                    default:
                        break
                    }
                }

                wsL.newConnectionHandler = { [weak self] conn in
                    self?.handleNewWebSocketConnection(conn, generation: generation)
                }
                httpL.newConnectionHandler = { [weak self] conn in
                    self?.handleNewHTTPConnection(conn)
                }

                wsL.start(queue: self.netQueue)
                httpL.start(queue: self.netQueue)
            } catch {
                completion(.failure(error))
            }
        }
    }

    private func stopNetworkListeners() {
        netQueue.sync {
            activeClientConnection?.cancel()
            activeClientConnection = nil
            activeClientID = nil
            activeClientPeerIP = nil
            httpListener?.cancel()
            httpListener = nil
            wsListener?.cancel()
            wsListener = nil
            expectedHTTPPort = 0
            expectedWSPort = 0
        }
    }

    // MARK: - HTTP Connection Handler (netQueue)

    private func handleNewHTTPConnection(_ conn: NWConnection) {
        let peerIP = Self.peerIPAddress(from: conn.endpoint)
        guard let peerIP, TailscaleDisplaySecurity.isAllowedTailscalePeer(address: peerIP) else {
            conn.cancel()
            return
        }
        conn.start(queue: netQueue)

        var buffer = Data()
        var completed = false
        let headerDelimiter = Data("\r\n\r\n".utf8)
        let maxHeaderBytes = 8192

        let timeoutItem = DispatchWorkItem {
            if !completed {
                completed = true
                conn.cancel()
            }
        }
        netQueue.asyncAfter(deadline: .now() + 3.0, execute: timeoutItem)

        func readMore() {
            let remaining = maxHeaderBytes - buffer.count
            guard remaining > 0 else {
                completed = true
                timeoutItem.cancel()
                sendHTTPResponse(conn: conn, status: "431 Request Header Fields Too Large", contentType: "text/plain; charset=utf-8", body: Data("Headers Too Large".utf8))
                return
            }
            conn.receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self] data, _, isComplete, error in
                guard let self, !completed else { return }
                if let data, !data.isEmpty {
                    buffer.append(data)
                }
                if buffer.range(of: headerDelimiter) != nil {
                    completed = true
                    timeoutItem.cancel()
                    self.processHTTPRequest(buffer, conn: conn)
                    return
                }
                if error != nil || isComplete || buffer.count >= maxHeaderBytes {
                    completed = true
                    timeoutItem.cancel()
                    if error == nil && !buffer.isEmpty {
                        self.sendHTTPResponse(conn: conn, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Incomplete HTTP Request".utf8))
                    } else {
                        conn.cancel()
                    }
                    return
                }
                readMore()
            }
        }

        readMore()
    }

    private func processHTTPRequest(_ data: Data, conn: NWConnection) {
        guard let requestText = String(data: data, encoding: .utf8) else {
            conn.cancel()
            return
        }
        let lines = requestText.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else {
            sendHTTPResponse(conn: conn, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8))
            return
        }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendHTTPResponse(conn: conn, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8))
            return
        }
        let method = String(parts[0])
        let rawPath = String(parts[1])
        guard method == "GET" else {
            sendHTTPResponse(conn: conn, status: "405 Method Not Allowed", contentType: "text/plain; charset=utf-8", body: Data("Method Not Allowed".utf8))
            return
        }
        var hostHeader: String?
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "host" {
                    hostHeader = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    break
                }
            }
        }
        guard TailscaleDisplaySecurity.isValidHostHeader(
            hostHeader,
            expectedHost: expectedHostIP,
            expectedPort: expectedHTTPPort
        ) else {
            sendHTTPResponse(conn: conn, status: "403 Forbidden", contentType: "text/plain; charset=utf-8", body: Data("Forbidden Host".utf8))
            return
        }

        let pathOnly = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        switch pathOnly {
        case "/", "/index.html":
            let (w, h) = currentDisplayDimensions()
            let body = TailscaleDisplayWebClient.indexHTML(
                wsPort: expectedWSPort,
                hostName: cachedHostName,
                displayWidth: w,
                displayHeight: h
            )
            sendHTTPResponse(conn: conn, status: "200 OK", contentType: "text/html; charset=utf-8", body: body)
        case "/manifest.json":
            let body = TailscaleDisplayWebClient.manifestJSON(hostName: cachedHostName)
            sendHTTPResponse(conn: conn, status: "200 OK", contentType: "application/manifest+json; charset=utf-8", body: body)
        default:
            sendHTTPResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))
        }
    }

    private func sendHTTPResponse(conn: NWConnection, status: String, contentType: String, body: Data) {
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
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

    // MARK: - WebSocket Connection Handler (netQueue)

    private func handleNewWebSocketConnection(_ conn: NWConnection, generation: UInt64) {
        guard let peerIP = Self.peerIPAddress(from: conn.endpoint),
              TailscaleDisplaySecurity.isAllowedTailscalePeer(address: peerIP) else {
            conn.cancel()
            return
        }
        if rateLimiter.isLockedOut(ip: peerIP) {
            conn.cancel()
            return
        }

        let connID = UUID()
        var isAuthenticated = false

        // Unauthenticated connections must authenticate within 5 seconds.
        let authTimeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if !isAuthenticated && self.activeClientID != connID {
                conn.cancel()
            }
        }
        netQueue.asyncAfter(deadline: .now() + 5.0, execute: authTimeout)

        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                authTimeout.cancel()
                if self.activeClientID == connID {
                    self.activeClientConnection = nil
                    self.activeClientID = nil
                    self.activeClientPeerIP = nil
                    self.streamLock.withLock {
                        self.lockedHasAuthenticatedClient = false
                        self.lockedClientViewport = nil
                    }
                    self.releaseHeldHostMouseButtons()
                    DispatchQueue.main.async {
                        self.connectedClientInfo = nil
                        self.clientViewportSize = nil
                        self.liveFPS = 0
                    }
                }
            default:
                break
            }
        }

        func receiveNext() {
            conn.receiveMessage { [weak self] data, context, _, error in
                guard let self else { return }
                if error != nil {
                    conn.cancel()
                    return
                }
                if let data,
                   let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                    switch meta.opcode {
                    case .text:
                        self.handleWSJSON(
                            data: data,
                            conn: conn,
                            connID: connID,
                            peerIP: peerIP,
                            generation: generation,
                            isAuthenticated: &isAuthenticated,
                            authTimeout: authTimeout
                        )
                    case .close:
                        conn.cancel()
                        return
                    default:
                        break
                    }
                }
                if conn.state == .ready {
                    receiveNext()
                }
            }
        }

        conn.start(queue: netQueue)
        receiveNext()
    }

    private func handleWSJSON(
        data: Data,
        conn: NWConnection,
        connID: UUID,
        peerIP: String,
        generation: UInt64,
        isAuthenticated: inout Bool,
        authTimeout: DispatchWorkItem
    ) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return }

        if !isAuthenticated {
            guard type == "auth", let provided = obj["token"] as? String else {
                conn.cancel()
                return
            }
            if rateLimiter.isLockedOut(ip: peerIP) {
                sendWSText(["type": "error", "message": "Too many failed attempts. Try again later."], on: conn) {
                    conn.cancel()
                }
                return
            }
            let expectedToken = streamLock.withLock {
                self.lockedSessionGeneration == generation ? self.lockedSessionToken : ""
            }
            guard TailscaleDisplaySecurity.constantTimeEqual(provided, expectedToken) else {
                _ = rateLimiter.recordFailure(ip: peerIP)
                sendWSText(["type": "error", "message": "Invalid session token."], on: conn) {
                    conn.cancel()
                }
                return
            }

            isAuthenticated = true
            authTimeout.cancel()
            rateLimiter.recordSuccess(ip: peerIP)

            // Replace any previous active client cleanly so stale tabs don't accumulate.
            if let prev = activeClientConnection, activeClientID != connID {
                prev.cancel()
            }
            activeClientConnection = conn
            activeClientID = connID
            activeClientPeerIP = peerIP

            let vw = (obj["vw"] as? Int) ?? Int((obj["vw"] as? Double) ?? 0)
            let vh = (obj["vh"] as? Int) ?? Int((obj["vh"] as? Double) ?? 0)
            let dpr = (obj["dpr"] as? Double) ?? 1.0
            let ua = (obj["ua"] as? String) ?? ""

            let allowIn = streamLock.withLock { () -> Bool in
                lockedHasAuthenticatedClient = true
                if vw > 0 && vh > 0 {
                    lockedClientViewport = (vw, vh, dpr)
                }
                frameSequence = 0
                lastAckedSequence = 0
                return currentAllowInput
            }
            sendWSText(["type": "welcome", "allowInput": allowIn], on: conn)

            let deviceLabel = Self.friendlyClientLabel(userAgent: ua, peerIP: peerIP)
            DispatchQueue.main.async {
                self.connectedClientInfo = deviceLabel
                if vw > 0 && vh > 0 {
                    self.clientViewportSize = CGSize(width: vw, height: vh)
                }
                self.updateCaptureStreamConfiguration()
            }
            return
        }

        guard activeClientID == connID else { return }

        switch type {
        case "ack":
            if let seq = (obj["seq"] as? UInt32) ?? (obj["seq"] as? Int).map({ UInt32(max(0, $0)) }) {
                streamLock.withLock {
                    if seq > lastAckedSequence {
                        lastAckedSequence = seq
                    }
                }
            }
        case "viewport":
            let vw = (obj["vw"] as? Int) ?? Int((obj["vw"] as? Double) ?? 0)
            let vh = (obj["vh"] as? Int) ?? Int((obj["vh"] as? Double) ?? 0)
            let dpr = (obj["dpr"] as? Double) ?? 1.0
            if vw > 0 && vh > 0 {
                streamLock.withLock {
                    lockedClientViewport = (vw, vh, dpr)
                }
                DispatchQueue.main.async {
                    self.clientViewportSize = CGSize(width: vw, height: vh)
                    self.updateCaptureStreamConfiguration()
                }
            }
        case "fit":
            let vw = (obj["vw"] as? Int) ?? Int((obj["vw"] as? Double) ?? 0)
            let vh = (obj["vh"] as? Int) ?? Int((obj["vh"] as? Double) ?? 0)
            if let norm = TailscaleDisplayGeometry.normalizedViewportResolution(viewportWidth: vw, viewportHeight: vh) {
                DispatchQueue.main.async {
                    self.clientViewportSize = CGSize(width: vw, height: vh)
                    self.applyResolutionOnMain(width: norm.width, height: norm.height)
                }
            }
        case "ptr":
            handleRemotePointer(obj)
        case "scroll":
            handleRemoteScroll(obj)
        default:
            break
        }
    }

    private func handleRemotePointer(_ obj: [String: Any]) {
        let (allowed, extID) = streamLock.withLock { (currentAllowInput, currentExtendedDisplayID) }
        guard allowed, extID != 0, CGPreflightPostEventAccess() else { return }
        guard let kind = obj["kind"] as? String,
              let nx = obj["nx"] as? Double,
              let ny = obj["ny"] as? Double else { return }
        let btn = (obj["btn"] as? Int) ?? 0
        // Fresh bounds check ensures pointer is strictly clamped to our active extended display.
        let bounds = CGDisplayBounds(extID)
        guard let point = TailscaleDisplayInputMapper.clampedGlobalPoint(
            normalizedX: nx,
            normalizedY: ny,
            displayBounds: bounds
        ) else { return }

        let eventType: CGEventType
        let mouseButton: CGMouseButton = (btn == 2) ? .right : .left
        let bit: UInt8 = (btn == 2) ? 0x02 : 0x01
        switch kind {
        case "down":
            eventType = (btn == 2) ? .rightMouseDown : .leftMouseDown
            streamLock.withLock {
                lockedMouseButtonsDown |= bit
                lockedLastMousePoint = point
            }
        case "drag":
            eventType = (btn == 2) ? .rightMouseDragged : .leftMouseDragged
            streamLock.withLock { lockedLastMousePoint = point }
        case "up":
            eventType = (btn == 2) ? .rightMouseUp : .leftMouseUp
            streamLock.withLock {
                lockedMouseButtonsDown &= ~bit
                lockedLastMousePoint = point
            }
        default:
            eventType = .mouseMoved
            streamLock.withLock { lockedLastMousePoint = point }
        }
        if let ev = CGEvent(mouseEventSource: nil, mouseType: eventType, mouseCursorPosition: point, mouseButton: mouseButton) {
            ev.post(tap: .cghidEventTap)
        }
    }

    /// Synthesizes matching mouse-up events if the remote client disconnects or input is disabled mid-drag.
    private func releaseHeldHostMouseButtons() {
        let (held, point): (UInt8, CGPoint?) = streamLock.withLock {
            let h = lockedMouseButtonsDown
            let p = lockedLastMousePoint
            lockedMouseButtonsDown = 0
            return (h, p)
        }
        guard held != 0, let pt = point, CGPreflightPostEventAccess() else { return }
        if (held & 0x01) != 0,
           let ev = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left) {
            ev.post(tap: .cghidEventTap)
        }
        if (held & 0x02) != 0,
           let ev = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp, mouseCursorPosition: pt, mouseButton: .right) {
            ev.post(tap: .cghidEventTap)
        }
    }

    private func handleRemoteScroll(_ obj: [String: Any]) {
        let (allowed, extID) = streamLock.withLock { (currentAllowInput, currentExtendedDisplayID) }
        guard allowed, extID != 0, CGPreflightPostEventAccess() else { return }
        guard let nx = obj["nx"] as? Double,
              let ny = obj["ny"] as? Double else { return }
        let dx = Int32(max(-120, min(120, (obj["dx"] as? Int) ?? 0)))
        let dy = Int32(max(-120, min(120, (obj["dy"] as? Int) ?? 0)))
        let bounds = CGDisplayBounds(extID)
        guard let point = TailscaleDisplayInputMapper.clampedGlobalPoint(
            normalizedX: nx,
            normalizedY: ny,
            displayBounds: bounds
        ) else { return }
        if let moveEv = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
            moveEv.post(tap: .cghidEventTap)
        }
        if let scrollEv = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -dy, wheel2: -dx, wheel3: 0) {
            scrollEv.post(tap: .cghidEventTap)
        }
    }

    private func broadcastConfigToActiveClient(allowInput: Bool) {
        netQueue.async { [weak self] in
            guard let self, let conn = self.activeClientConnection else { return }
            self.sendWSText(["type": "config", "allowInput": allowInput], on: conn)
        }
    }

    private func sendWSText(_ payload: [String: Any], on conn: NWConnection, completion: (() -> Void)? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
            completion?()
            return
        }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "ts-display-json", metadata: [meta])
        conn.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in
            completion?()
        })
    }

    // MARK: - Helpers

    private func startStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, self.isRunning else { return }
            let fps: Int = self.streamLock.withLock {
                let now = CFAbsoluteTimeGetCurrent()
                let dt = max(0.2, now - self.lastFPSResetTime)
                let val = Int((Double(self.framesSentInWindow) / dt).rounded())
                self.framesSentInWindow = 0
                self.lastFPSResetTime = now
                return val
            }
            if self.liveFPS != fps {
                self.liveFPS = fps
            }
        }
    }

    private func currentDisplayDimensions() -> (Int, Int) {
        let extID = streamLock.withLock { currentExtendedDisplayID }
        if extID != 0 {
            let b = CGDisplayBounds(extID)
            if b.width > 0 && b.height > 0 {
                return (Int(b.width.rounded()), Int(b.height.rounded()))
            }
        }
        return (1366, 1024)
    }

    /// Returns all active `utun*` CGNAT IPv4 addresses (`100.64.0.0/10`) currently bound on this Mac.
    private static func activeUtunCGNATIPv4Addresses() -> Set<String> {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var matches = Set<String>()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let sa = current.pointee.ifa_addr,
               sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                if name.hasPrefix("utun") {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuf)
                        if TailscaleDisplaySecurity.isAllowedTailscalePeer(address: ip) && !ip.hasPrefix("127.") {
                            matches.insert(ip)
                        }
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }
        return matches
    }

    /// Fast main-thread check using cached `TailscaleQuickService` self IP cross-checked against active `utun*`.
    private static func cachedAuthoritativeTailscaleIPv4() -> String? {
        let utunIPs = activeUtunCGNATIPv4Addresses()
        guard !utunIPs.isEmpty else { return nil }
        if let selfNode = TailscaleQuickService.shared.snapshot.selfNode,
           selfNode.online,
           let ip = selfNode.preferredIP,
           utunIPs.contains(ip) {
            return ip
        }
        return nil
    }

    /// Authoritative Tailscale IPv4 resolution: requires BOTH Tailscale daemon self IPv4 confirmation
    /// AND a live local `utun*` interface owning that exact address (never falls back to non-Tailscale VPNs/LAN).
    static func resolveAuthoritativeTailscaleIPv4() -> String? {
        let utunIPs = activeUtunCGNATIPv4Addresses()
        guard !utunIPs.isEmpty else { return nil }
        if let status = TailscaleDiscovery.fetchStatusSync(timeout: 2.5),
           let selfNode = status.selfNode,
           let ip = selfNode.ipv4,
           utunIPs.contains(ip) {
            return ip
        }
        return nil
    }

    private static func peerIPAddress(from endpoint: NWEndpoint) -> String? {
        switch endpoint {
        case .hostPort(let host, _):
            switch host {
            case .ipv4(let addr):
                return addr.debugDescription
            case .ipv6(let addr):
                return addr.debugDescription
            case .name(let str, _):
                return str
            @unknown default:
                return nil
            }
        default:
            return nil
        }
    }

    private static func friendlyClientLabel(userAgent: String, peerIP: String) -> String {
        let ua = userAgent.lowercased()
        let device: String
        if ua.contains("ipad") {
            device = "iPad"
        } else if ua.contains("iphone") {
            device = "iPhone"
        } else if ua.contains("macintosh") {
            device = "Mac"
        } else if ua.contains("windows") {
            device = "Windows"
        } else if ua.contains("android") {
            device = "Android"
        } else {
            device = "Browser"
        }
        return "\(device) (\(peerIP))"
    }
}

// MARK: - SCStreamOutput & SCStreamDelegate

extension TailscaleDisplayService: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }

        // Skip idle/blank/suspended frames immediately for ~0% idle CPU.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let encodeSpec: (seq: UInt32, quality: Double)? = streamLock.withLock {
            guard scStream === stream, lockedHasAuthenticatedClient, !encodeInFlight else { return nil }
            let unacked = frameSequence &- lastAckedSequence
            if unacked >= Self.maxInFlightUnackedFrames && (now - lastSentFrameTime) < 0.4 {
                return nil
            }
            encodeInFlight = true
            frameSequence &+= 1
            return (frameSequence, currentQualityProfile.jpegQuality)
        }
        guard let spec = encodeSpec else { return }

        // Dispatch hardware JPEG encoding onto dedicated serial encodeQueue (never blocks captureQueue or MainActor).
        encodeQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.streamLock.withLock { self.encodeInFlight = false }
            }

            guard self.streamLock.withLock({ self.lockedHasAuthenticatedClient }) else { return }

            var cgImageOut: CGImage?
            let vtStatus = VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &cgImageOut)
            guard vtStatus == noErr, let cgImage = cgImageOut else { return }

            let mutable = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                mutable as CFMutableData,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else { return }
            let options: CFDictionary = [
                kCGImageDestinationLossyCompressionQuality: spec.quality
            ] as CFDictionary
            CGImageDestinationAddImage(dest, cgImage, options)
            guard CGImageDestinationFinalize(dest) else { return }

            let tsMs = UInt32(truncatingIfNeeded: UInt64(CFAbsoluteTimeGetCurrent() * 1000.0))
            let packet = TailscaleDisplayFrameCodec.encodeFrame(
                sequence: spec.seq,
                width: UInt16(clamping: cgImage.width),
                height: UInt16(clamping: cgImage.height),
                timestampMs: tsMs,
                jpegPayload: mutable as Data
            )

            self.netQueue.async { [weak self] in
                guard let self, let conn = self.activeClientConnection, conn.state == .ready else { return }
                let meta = NWProtocolWebSocket.Metadata(opcode: .binary)
                let ctx = NWConnection.ContentContext(identifier: "ts-display-frame", metadata: [meta])
                conn.send(content: packet, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
                self.streamLock.withLock {
                    self.lastSentFrameTime = CFAbsoluteTimeGetCurrent()
                    self.framesSentInWindow += 1
                }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let stillActive = self.streamLock.withLock { self.scStream === stream }
            guard stillActive, self.isRunning else { return }
            self.lastError = error.localizedDescription
        }
    }
}
