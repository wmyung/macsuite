// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AudioToolbox
import CoreGraphics
import CoreMedia
import CSystemBridge
import Darwin
import Foundation
import ImageIO
import IOKit.pwr_mgt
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
    @Published private(set) var localLANIPv4: String?
    @Published private(set) var activeBindIPv4: String?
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

    @Published private(set) var adbPath: String?
    @Published private(set) var usbDevices: [TailscaleDisplayUSBDevice] = []
    @Published private(set) var activeUSBForwardSerial: String?
    @Published private(set) var isOpeningUSBViewer: Bool = false
    @Published private(set) var activeCodecBadge: String = "JPEG"
    @Published private(set) var activeTLSDomain: String?
    @Published private(set) var availableDisplays: [TailscaleRemoteDisplayDescriptor] = []
    @Published private(set) var lastFileDropNotice: String?
    @Published private(set) var wolTargets: [TailscaleRemoteWakeOnLAN.SavedTarget] = []

    @Published var connectionMode: TailscaleDisplayConnectionMode = .tailscaleOnly
    @Published var displayMode: TailscaleDisplayMode = .extend
    @Published var orientation: TailscaleDisplayOrientation = .landscape
    @Published var selectedPreset: TailscaleDisplayPreset = .ipadPro13
    @Published var placement: TailscaleDisplayPlacement = .right
    @Published var quality: TailscaleDisplayQuality = .balanced
    @Published var usbAutoConnectEnabled: Bool = false
    @Published var usbTargetSerial: String = ""
    @Published var preferTailscaleHTTPS: Bool = true
    @Published var streamAudioEnabled: Bool = true
    @Published var clipboardSyncEnabled: Bool = true
    /// Default OFF for secondary monitor; Remote Desktop quick-start enables it when Accessibility is granted.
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
    private var activeTLSIdentity: TailscaleRemoteTLSManager.LoadedIdentity?
    private var statsTimer: Timer?
    private var clipboardTimer: Timer?
    private var lastObservedPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var usbWatchTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private let usbQueue = DispatchQueue(label: "com.wmyung.macsuite.ts-display.usb", qos: .utility)
    private var lastAutoLaunchedUSBSerial: String?
    private var forwardedUSBPorts: (serial: String, httpPort: UInt16, wsPort: UInt16)?

    // Capture & cross-queue mirror state (guarded strictly by streamLock — never cross-queue sync)
    private let streamLock = NSLock()
    private var scStream: SCStream?
    private var h264Encoder: TailscaleRemoteH264Encoder?
    private var encodeInFlight: Bool = false
    private var currentQualityProfile: TailscaleDisplayQuality = .balanced
    private var currentAllowInput: Bool = false
    private var currentExtendedDisplayID: CGDirectDisplayID = 0
    private var lockedSessionGeneration: UInt64 = 0
    private var lockedSessionToken: String = ""
    private var lockedIsRunning: Bool = false
    private var lockedHasAuthenticatedClient: Bool = false
    private var lockedClientSupportsWebCodecs: Bool = false
    private var lockedForceJPEG: Bool = false
    private var lockedClientAudioEnabled: Bool = false
    private var lockedStreamAudioEnabled: Bool = true
    private var lockedClipboardSyncEnabled: Bool = true
    private var lockedDisplayMode: TailscaleDisplayMode = .extend
    private var lockedAvailableDisplays: [TailscaleRemoteDisplayDescriptor] = []
    private var lockedClientViewport: (w: Int, h: Int, dpr: Double)?
    private var lockedMouseButtonsDown: UInt8 = 0
    private var lockedLastMousePoint: CGPoint?
    private var lockedHeldKeyCodes: Set<CGKeyCode> = []
    private var frameSequence: UInt32 = 0
    private var lastAckedSequence: UInt32 = 0
    private var lastSentFrameTime: CFAbsoluteTime = 0
    private var framesSentInWindow: Int = 0
    private var lastFPSResetTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    // Active WebSocket client state (owned exclusively by netQueue)
    private var activeClientConnection: NWConnection?
    private var activeClientID: UUID?
    private var activeClientPeerIP: String?
    private var displayWakeAssertionID: IOPMAssertionID = 0
    private var lastClientKeyframeRequestTime: CFAbsoluteTime = 0
    private var activeUploadCount: Int = 0
    private var audioSendsInFlight: Int = 0
    private var consecutiveH264Failures: Int = 0 // owned exclusively by encodeQueue
    private var rateLimiter = TailscaleDisplayRateLimiter()
    private var expectedHostIP: String = ""
    private var expectedHostNames: [String] = []
    private var expectedUseTLS: Bool = false
    private var expectedConnectionMode: TailscaleDisplayConnectionMode = .tailscaleOnly
    private var expectedHTTPPort: UInt16 = 0
    private var expectedWSPort: UInt16 = 0
    private var cachedHostName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName

    private static let maxInFlightUnackedFrames: UInt32 = 4

    private override init() {
        super.init()
        loadPreferences()
    }

    // MARK: - Preferences

    private func loadPreferences() {
        let d = UserDefaults.standard
        connectionMode = TailscaleDisplayConnectionMode.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayConnectionMode))
        displayMode = TailscaleDisplayMode.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayMode))
        orientation = TailscaleDisplayOrientation.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayOrientation))
        selectedPreset = TailscaleDisplayPreset.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayPreset))
        placement = TailscaleDisplayPlacement.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayPlacement))
        quality = TailscaleDisplayQuality.sanitized(d.string(forKey: DefaultsKey.tailscaleDisplayQuality))
        usbAutoConnectEnabled = d.bool(forKey: DefaultsKey.tailscaleDisplayUSBAutoConnect)
        usbTargetSerial = d.string(forKey: DefaultsKey.tailscaleDisplayUSBTargetSerial) ?? ""
        preferTailscaleHTTPS = (d.object(forKey: DefaultsKey.tailscaleRemotePreferHTTPS) as? Bool) ?? true
        streamAudioEnabled = (d.object(forKey: DefaultsKey.tailscaleRemoteStreamAudio) as? Bool) ?? true
        clipboardSyncEnabled = (d.object(forKey: DefaultsKey.tailscaleRemoteClipboardSync) as? Bool) ?? true
        wolTargets = TailscaleRemoteWakeOnLAN.decodeTargets(d.data(forKey: DefaultsKey.tailscaleRemoteWOLTargets))
        let dims = selectedPreset.dimensions(orientation: orientation)
        activeWidth = dims.width
        activeHeight = dims.height
        streamLock.withLock {
            currentQualityProfile = quality
            lockedStreamAudioEnabled = streamAudioEnabled
            lockedClipboardSyncEnabled = clipboardSyncEnabled
            lockedDisplayMode = displayMode
        }
        adbPath = Self.resolveADBPath()
        refreshAvailableDisplays()
        if usbAutoConnectEnabled {
            startUSBWatchTimer()
        }
    }

    func refreshEnvironment() {
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        hasAccessibilityPermission = CGPreflightPostEventAccess()
        localLANIPv4 = Self.resolveActivePrivateLANIPv4()
        adbPath = Self.resolveADBPath()
        refreshUSBDevices()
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

    func refreshUSBDevices() {
        let resolvedADB = Self.resolveADBPath()
        DispatchQueue.main.async {
            self.adbPath = resolvedADB
        }
        guard let adb = resolvedADB else {
            DispatchQueue.main.async {
                self.usbDevices = []
            }
            return
        }
        usbQueue.async { [weak self] in
            let result = BoundedProcessRunner.run(
                adb,
                ["devices", "-l"],
                timeout: 3.0,
                maxOutputBytes: 64 * 1024
            )
            let parsed = result.status == 0
                ? TailscaleDisplayADBSupport.parseDevicesOutput(String(decoding: result.output, as: UTF8.self))
                : []
            DispatchQueue.main.async {
                guard let self else { return }
                self.usbDevices = parsed
                if self.usbTargetSerial.isEmpty, let firstAuth = parsed.first(where: \.isAuthorized) {
                    self.usbTargetSerial = firstAuth.serial
                    UserDefaults.standard.set(firstAuth.serial, forKey: DefaultsKey.tailscaleDisplayUSBTargetSerial)
                }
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

    /// One-click launcher for full Remote Desktop mode.
    /// Auto-enables remote mouse/keyboard ONLY on encrypted Tailscale or local USB loopback transports;
    /// plaintext LAN (.localWiFi) always requires explicit opt-in via the remote input toggle.
    func startRemoteDesktop() {
        DispatchQueue.main.async {
            if self.displayMode != .remoteDesktop {
                self.displayMode = .remoteDesktop
                UserDefaults.standard.set(TailscaleDisplayMode.remoteDesktop.rawValue, forKey: DefaultsKey.tailscaleDisplayMode)
            }
            if self.connectionMode != .localWiFi && CGPreflightPostEventAccess() && !self.allowRemoteInput {
                self.allowRemoteInput = true
                self.hasAccessibilityPermission = true
                self.streamLock.withLock { self.currentAllowInput = true }
            }
            if self.isRunning || self.isStarting {
                self.stopOnMain()
            }
            self.startOnMain()
        }
    }

    func setPreferTailscaleHTTPS(_ enabled: Bool) {
        guard preferTailscaleHTTPS != enabled else { return }
        let wasRunning = isRunning
        preferTailscaleHTTPS = enabled
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.tailscaleRemotePreferHTTPS)
        if wasRunning && connectionMode == .tailscaleOnly {
            stopOnMain()
            startOnMain()
        }
    }

    func setStreamAudioEnabled(_ enabled: Bool) {
        streamAudioEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.tailscaleRemoteStreamAudio)
        streamLock.withLock {
            lockedStreamAudioEnabled = enabled
        }
        if isRunning {
            updateCaptureStreamConfiguration()
        }
    }

    func setClipboardSyncEnabled(_ enabled: Bool) {
        clipboardSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.tailscaleRemoteClipboardSync)
        streamLock.withLock {
            lockedClipboardSyncEnabled = enabled
        }
        if enabled && isRunning && connectedClientInfo != nil {
            startClipboardWatcher()
        } else {
            stopClipboardWatcher()
        }
    }

    func addWOLTarget(name: String, macAddress: String, broadcastIP: String) -> Bool {
        guard let normalized = TailscaleRemoteWakeOnLAN.normalizeMAC(macAddress) else { return false }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBcast = broadcastIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBcast = TailscaleRemoteWakeOnLAN.isValidIPv4(cleanBcast) ? cleanBcast : "255.255.255.255"
        let item = TailscaleRemoteWakeOnLAN.SavedTarget(
            name: cleanName.isEmpty ? normalized : String(cleanName.prefix(40)),
            macAddress: normalized,
            broadcastIP: effectiveBcast
        )
        wolTargets.removeAll { $0.macAddress == normalized }
        wolTargets.insert(item, at: 0)
        if wolTargets.count > 12 {
            wolTargets = Array(wolTargets.prefix(12))
        }
        if let data = TailscaleRemoteWakeOnLAN.encodeTargets(wolTargets) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.tailscaleRemoteWOLTargets)
        }
        return true
    }

    func removeWOLTarget(id: UUID) {
        wolTargets.removeAll { $0.id == id }
        if let data = TailscaleRemoteWakeOnLAN.encodeTargets(wolTargets) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.tailscaleRemoteWOLTargets)
        }
    }

    func sendWakeOnLAN(macAddress: String, broadcastIP: String = "255.255.255.255") {
        let isKo = L10n.shared.language == .ko
        let res = TailscaleRemoteWakeOnLAN.sendMagicPacket(macAddress: macAddress, broadcastIP: broadcastIP)
        switch res {
        case .success(let normalized):
            lastError = nil
            statusNote = isKo
                ? "Wake-on-LAN 매직 패킷을 전송했습니다 (\(normalized))."
                : "Sent Wake-on-LAN magic packet to \(normalized)."
        case .failure(let err):
            lastError = err.localizedDescription
        }
    }

    func refreshAvailableDisplays() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return }
        let mainID = CGMainDisplayID()
        let activeIDs = Array(ids.prefix(Int(count)))
        var list: [TailscaleRemoteDisplayDescriptor] = []
        var extIndex = 1
        for did in activeIDs {
            let bounds = CGDisplayBounds(did)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let isMain = (did == mainID)
            let isBuiltIn = CGDisplayIsBuiltin(did) != 0
            let isVirtual = VirtualDisplayIdentity.isMacSuiteVirtualDisplay(
                vendor: CGDisplayVendorNumber(did),
                model: CGDisplayModelNumber(did),
                serial: CGDisplaySerialNumber(did)
            )
            let name: String
            if isVirtual {
                name = L10n.shared.language == .ko ? "가상 디스플레이" : "Virtual Display"
            } else if isBuiltIn {
                name = L10n.shared.language == .ko ? "내장 디스플레이" : "Built-in Display"
            } else {
                name = L10n.shared.language == .ko ? "외장 모니터 \(extIndex)" : "External Display \(extIndex)"
                extIndex += 1
            }
            list.append(TailscaleRemoteDisplayDescriptor(
                displayID: did,
                name: name,
                width: Int(bounds.width.rounded()),
                height: Int(bounds.height.rounded()),
                isMain: isMain,
                isBuiltIn: isBuiltIn,
                isVirtual: isVirtual
            ))
        }
        streamLock.withLock {
            self.lockedAvailableDisplays = list
        }
        DispatchQueue.main.async {
            self.availableDisplays = list
        }
    }

    func switchCapturedDisplay(to displayID: CGDirectDisplayID) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.switchCapturedDisplay(to: displayID)
            }
            return
        }
        guard isRunning, displayID != 0 else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success,
              ids.prefix(Int(count)).contains(displayID) else { return }
        let bounds = CGDisplayBounds(displayID)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let gen = sessionGeneration

        releaseHeldHostMouseButtons()
        releaseHeldHostKeys()

        let oldStream: SCStream? = streamLock.withLock {
            let s = scStream
            scStream = nil
            currentExtendedDisplayID = displayID
            encodeInFlight = false
            return s
        }
        encodeQueue.async { [weak self] in
            self?.h264Encoder?.invalidate()
        }
        extendedDisplayID = displayID
        activeWidth = Int(bounds.width.rounded())
        activeHeight = Int(bounds.height.rounded())
        refreshAvailableDisplays()

        let startNew = { [weak self] in
            guard let self, self.sessionGeneration == gen, self.isRunning else { return }
            self.startCaptureStream(displayID: displayID, generation: gen)
            self.broadcastConfigToActiveClient(allowInput: self.allowRemoteInput)
        }
        if let oldStream {
            oldStream.stopCapture { _ in
                DispatchQueue.main.async(execute: startNew)
            }
        } else {
            startNew()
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

    func setConnectionMode(_ mode: TailscaleDisplayConnectionMode) {
        guard connectionMode != mode else { return }
        let wasActive = isRunning || isStarting
        connectionMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: DefaultsKey.tailscaleDisplayConnectionMode)
        // Never silently carry an active remote-control grant into plaintext LAN (.localWiFi).
        if mode == .localWiFi && allowRemoteInput {
            allowRemoteInput = false
            streamLock.withLock { currentAllowInput = false }
            netQueue.async { [weak self] in
                self?.releaseHeldHostMouseButtons()
                self?.releaseHeldHostKeys()
            }
        }
        if wasActive {
            stopOnMain()
            startOnMain()
        }
    }

    func setDisplayMode(_ mode: TailscaleDisplayMode) {
        guard displayMode != mode else { return }
        let wasActive = isRunning || isStarting
        displayMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: DefaultsKey.tailscaleDisplayMode)
        if wasActive {
            stopOnMain()
            startOnMain()
        }
    }

    func setOrientation(_ newOrientation: TailscaleDisplayOrientation) {
        guard orientation != newOrientation else { return }
        orientation = newOrientation
        UserDefaults.standard.set(newOrientation.rawValue, forKey: DefaultsKey.tailscaleDisplayOrientation)
        let dims = selectedPreset.dimensions(orientation: newOrientation)
        activeWidth = dims.width
        activeHeight = dims.height
        if isRunning && displayMode == .extend {
            applyResolutionOnMain(width: dims.width, height: dims.height)
        }
    }

    func toggleOrientation() {
        setOrientation(orientation.toggled)
    }

    func setUSBAutoConnect(_ enabled: Bool) {
        usbAutoConnectEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.tailscaleDisplayUSBAutoConnect)
        if enabled {
            startUSBWatchTimer()
        } else {
            usbWatchTimer?.invalidate()
            usbWatchTimer = nil
            lastAutoLaunchedUSBSerial = nil
        }
    }

    func setUSBTargetSerial(_ serial: String) {
        usbTargetSerial = serial
        UserDefaults.standard.set(serial, forKey: DefaultsKey.tailscaleDisplayUSBTargetSerial)
    }

    func setPreset(_ preset: TailscaleDisplayPreset) {
        selectedPreset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: DefaultsKey.tailscaleDisplayPreset)
        let dims = preset.dimensions(orientation: orientation)
        activeWidth = dims.width
        activeHeight = dims.height
        if isRunning && displayMode == .extend {
            applyResolutionOnMain(width: dims.width, height: dims.height)
        }
    }

    func setPlacement(_ newPlacement: TailscaleDisplayPlacement) {
        placement = newPlacement
        UserDefaults.standard.set(newPlacement.rawValue, forKey: DefaultsKey.tailscaleDisplayPlacement)
        if isRunning, displayMode == .extend, let extID = extendedDisplayID {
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
            broadcastConfigToActiveClient(allowInput: allowRemoteInput, quality: newQuality)
        }
    }

    func cycleQualityFromClient() {
        let all = TailscaleDisplayQuality.allCases
        let idx = all.firstIndex(of: quality) ?? 0
        let next = all[(idx + 1) % all.count]
        setQuality(next)
    }

    /// Sets up USB `adb reverse` port forwarding and opens the MacSuite display viewer directly
    /// in the connected Android tablet's browser (zero Android APK installation required).
    func openOnUSBTablet(serial explicitSerial: String? = nil) {
        let isKo = L10n.shared.language == .ko
        guard isRunning, httpPort > 0, wsPort > 0, !sessionToken.isEmpty else {
            lastError = isKo
                ? "먼저 보조 모니터 세션을 시작해 주세요."
                : "Start the secondary monitor session first."
            return
        }
        guard let adb = Self.resolveADBPath() else {
            lastError = isKo
                ? "adb 도구를 찾지 못했습니다. Homebrew로 `brew install android-platform-tools`를 설치해 주세요."
                : "adb tool not found. Install it via `brew install android-platform-tools`."
            return
        }
        let targetSerial = explicitSerial
            ?? (usbTargetSerial.isEmpty ? nil : usbTargetSerial)
            ?? usbDevices.first(where: \.isAuthorized)?.serial
        guard let serial = targetSerial, TailscaleDisplayADBSupport.isValidSerial(serial) else {
            lastError = isKo
                ? "연결·승인된 Android 태블릿이 없습니다. USB 케이블 연결 후 태블릿에서 [USB 디버깅 허용]을 눌러 주세요."
                : "No authorized Android USB device found. Connect via USB and accept USB Debugging."
            return
        }

        let hPort = httpPort
        let wPort = wsPort
        let urlString = TailscaleDisplaySecurity.connectionURLString(
            tailscaleIP: "127.0.0.1",
            httpPort: hPort,
            token: sessionToken
        )
        guard let revHTTP = TailscaleDisplayADBSupport.reverseArguments(serial: serial, port: hPort),
              let revWS = TailscaleDisplayADBSupport.reverseArguments(serial: serial, port: wPort),
              let launchArgs = TailscaleDisplayADBSupport.launchBrowserArguments(serial: serial, urlString: urlString) else {
            return
        }

        isOpeningUSBViewer = true
        lastError = nil
        usbQueue.async { [weak self] in
            let r1 = BoundedProcessRunner.run(adb, revHTTP, timeout: 4.0, maxOutputBytes: 16 * 1024)
            let r2 = BoundedProcessRunner.run(adb, revWS, timeout: 4.0, maxOutputBytes: 16 * 1024)
            guard r1.status == 0 && r2.status == 0 else {
                let errText = (String(decoding: r1.output, as: UTF8.self) + " " + String(decoding: r2.output, as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isOpeningUSBViewer = false
                    self.lastError = isKo
                        ? "USB 포트 포워딩(adb reverse)에 실패했습니다. 태블릿 잠금을 풀고 USB 디버깅 허용을 확인해 주세요. \(errText)"
                        : "USB adb reverse failed. Unlock tablet and confirm USB Debugging. \(errText)"
                }
                return
            }

            let launchRes = BoundedProcessRunner.run(adb, launchArgs, timeout: 5.0, maxOutputBytes: 16 * 1024)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isOpeningUSBViewer = false
                self.activeUSBForwardSerial = serial
                self.forwardedUSBPorts = (serial, hPort, wPort)
                if launchRes.status == 0 {
                    self.statusNote = isKo
                        ? "Android 태블릿 브라우저에 USB 직결 화면을 열었습니다. 상단 ‘전체화면’을 눌러 보세요."
                        : "Opened USB secondary monitor directly in Android tablet browser. Tap Fullscreen for best results."
                } else {
                    self.statusNote = isKo
                        ? "USB 터널이 준비되었습니다. 태블릿 Chrome에서 \(urlString) 주소를 열어 주세요."
                        : "USB tunnel ready. Open \(urlString) in Chrome on your tablet."
                }
            }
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
            netQueue.async { [weak self] in
                self?.releaseHeldHostMouseButtons()
                self?.releaseHeldHostKeys()
            }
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

        guard isSupported || displayMode == .mirror || displayMode == .remoteDesktop else {
            lastError = isKo
                ? "이 macOS 버전에서는 가상 보조 모니터 API를 사용할 수 없습니다. 원격 데스크톱 또는 주 화면 복제 모드를 사용해 주세요."
                : "Virtual display API is unavailable on this macOS version. Try Remote Desktop or Mirror Main Display mode."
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

        let requestedConnMode = connectionMode
        let requestedDisplayMode = displayMode
        let wantHTTPS = (requestedConnMode == .tailscaleOnly) && preferTailscaleHTTPS

        isStarting = true
        sessionGeneration &+= 1
        let gen = sessionGeneration
        let token = TailscaleDisplaySecurity.generateSessionToken()
        sessionToken = token
        cachedHostName = TailscaleDiscovery.localComputerName()
        activeTLSDomain = nil
        activeCodecBadge = "JPEG"
        lastFileDropNotice = nil
        streamLock.withLock {
            lockedSessionGeneration = gen
            lockedSessionToken = token
            lockedIsRunning = false
            lockedHasAuthenticatedClient = false
            lockedClientSupportsWebCodecs = false
            lockedForceJPEG = false
            lockedClientAudioEnabled = false
            lockedClientViewport = nil
        }

        // Resolve bind IP and optional Tailscale MagicDNS TLS certificate off main thread.
        netQueue.async { [weak self] in
            guard let self else { return }
            let resolvedIP: String?
            switch requestedConnMode {
            case .tailscaleOnly:
                resolvedIP = Self.resolveAuthoritativeTailscaleIPv4()
            case .localWiFi:
                resolvedIP = Self.resolveActivePrivateLANIPv4()
            case .usbAndroid:
                resolvedIP = "127.0.0.1"
            }

            var loadedTLS: TailscaleRemoteTLSManager.LoadedIdentity?
            if resolvedIP != nil && wantHTTPS {
                loadedTLS = TailscaleRemoteTLSManager.loadTailscaleTLSIdentitySync()
            }

            DispatchQueue.main.async {
                guard self.sessionGeneration == gen else { return }
                guard let bindIP = resolvedIP else {
                    self.isStarting = false
                    switch requestedConnMode {
                    case .tailscaleOnly:
                        self.tailscaleIPv4 = nil
                        self.lastError = isKo
                            ? "활성 Tailscale 인터페이스(utun · 100.64.0.0/10)를 확인하지 못했습니다. Tailscale이 실행·로그인되어 있거나 ‘같은 Wi-Fi’ / ‘USB 직결’ 모드를 선택해 주세요."
                            : "Could not verify an active Tailscale utun interface. Connect Tailscale or switch to Same Wi-Fi / USB Direct."
                    case .localWiFi:
                        self.localLANIPv4 = nil
                        self.lastError = isKo
                            ? "활성 로컬 Wi-Fi/이더넷 사설 IP(192.168/10/172.16)를 찾지 못했습니다. Wi-Fi 연결을 확인해 주세요."
                            : "No active local Wi-Fi/Ethernet private IPv4 address found."
                    case .usbAndroid:
                        self.lastError = isKo ? "로컬 루프백 바인딩에 실패했습니다." : "Loopback bind failed."
                    }
                    return
                }
                if requestedConnMode == .tailscaleOnly {
                    self.tailscaleIPv4 = bindIP
                } else if requestedConnMode == .localWiFi {
                    self.localLANIPv4 = bindIP
                }
                self.activeBindIPv4 = bindIP
                self.activeTLSIdentity = loadedTLS
                self.activeTLSDomain = loadedTLS?.domain
                self.continueStartWithVerifiedIP(
                    bindIP,
                    tlsIdentity: loadedTLS,
                    connectionMode: requestedConnMode,
                    displayMode: requestedDisplayMode,
                    token: token,
                    generation: gen,
                    isKo: isKo
                )
            }
        }
    }

    private func continueStartWithVerifiedIP(
        _ bindIP: String,
        tlsIdentity: TailscaleRemoteTLSManager.LoadedIdentity?,
        connectionMode activeConnMode: TailscaleDisplayConnectionMode,
        displayMode activeDispMode: TailscaleDisplayMode,
        token: String,
        generation gen: UInt64,
        isKo: Bool
    ) {
        // 1. Start HTTP(S) & WebSocket(WSS) listeners bound strictly to the chosen interface IP.
        startNetworkListeners(
            bindIP: bindIP,
            tlsIdentity: tlsIdentity,
            connectionMode: activeConnMode,
            generation: gen
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.sessionGeneration == gen else { return }
                switch result {
                case .failure(let msg):
                    self.isStarting = false
                    self.lastError = msg.localizedDescription
                    self.activeTLSIdentity = nil
                    self.activeTLSDomain = nil
                    self.stopNetworkListeners()
                case .success(let ports):
                    self.httpPort = ports.httpPort
                    self.wsPort = ports.wsPort

                    let targetDisplayID: CGDirectDisplayID
                    if activeDispMode == .mirror || activeDispMode == .remoteDesktop {
                        let mainID = CGMainDisplayID()
                        guard mainID != 0 else {
                            self.isStarting = false
                            self.activeTLSIdentity = nil
                            self.activeTLSDomain = nil
                            self.stopNetworkListeners()
                            self.lastError = isKo ? "주 디스플레이를 찾지 못했습니다." : "Could not locate primary display."
                            return
                        }
                        targetDisplayID = mainID
                        let b = CGDisplayBounds(mainID)
                        if b.width > 0 && b.height > 0 {
                            self.activeWidth = Int(b.width.rounded())
                            self.activeHeight = Int(b.height.rounded())
                        }
                    } else {
                        let dims = self.selectedPreset.dimensions(orientation: self.orientation)
                        self.activeWidth = dims.width
                        self.activeHeight = dims.height
                        guard let extID = self.createExtendedVirtualDisplay(
                            targetWidth: self.activeWidth,
                            targetHeight: self.activeHeight
                        ) else {
                            self.isStarting = false
                            self.activeTLSIdentity = nil
                            self.activeTLSDomain = nil
                            self.stopNetworkListeners()
                            self.lastError = isKo
                                ? "확장 가상 모니터를 생성하지 못했습니다."
                                : "Could not create the secondary virtual display."
                            return
                        }
                        targetDisplayID = extID
                    }

                    self.extendedDisplayID = targetDisplayID
                    self.streamLock.withLock {
                        self.currentExtendedDisplayID = targetDisplayID
                        self.currentQualityProfile = self.quality
                        self.currentAllowInput = self.allowRemoteInput
                        self.lockedDisplayMode = activeDispMode
                        self.lockedIsRunning = true
                        self.frameSequence = 0
                        self.lastAckedSequence = 0
                    }

                    let useTLS = (tlsIdentity != nil)
                    let displayHost = tlsIdentity?.domain ?? bindIP
                    let urlStr = TailscaleDisplaySecurity.connectionURLString(
                        host: displayHost,
                        httpPort: ports.httpPort,
                        token: token,
                        useTLS: useTLS
                    )
                    self.connectionURL = urlStr
                    self.qrCodeImage = activeConnMode == .usbAndroid
                        ? nil
                        : QRCodeGeneratorSupport.renderNSImage(
                            payload: urlStr,
                            correctionLevel: .medium,
                            pixelSize: 480
                        )
                    self.isStarting = false
                    self.isRunning = true
                    self.refreshAvailableDisplays()
                    switch activeConnMode {
                    case .tailscaleOnly:
                        if let domain = tlsIdentity?.domain {
                            self.statusNote = isKo
                                ? "Tailscale HTTPS(\(domain)) 활성화 · 브라우저에서 하드웨어 60–120fps H.264 원격 제어가 가능합니다."
                                : "Tailscale HTTPS (\(domain)) active · Hardware 60–120fps WebCodecs H.264 enabled in any browser."
                        } else {
                            self.statusNote = isKo
                                ? "QR 코드를 스캔하거나 연결 주소를 열면 브라우저에서 바로 연결됩니다."
                                : "Scan the QR code or open the URL on any Tailscale device."
                        }
                    case .localWiFi:
                        self.statusNote = isKo
                            ? "같은 Wi-Fi의 태블릿(Android/iPad)·PC에서 QR을 스캔하거나 주소를 여세요."
                            : "Scan the QR code or open the URL on any tablet/PC on the same Wi-Fi."
                    case .usbAndroid:
                        self.statusNote = isKo
                            ? "USB 직결 준비 완료 (127.0.0.1 하드웨어 H.264 지원). ‘태블릿에서 바로 열기 (USB)’를 눌러 보세요."
                            : "USB Direct ready (127.0.0.1 hardware H.264 supported). Click Open on Tablet (USB) below."
                    }

                    self.installScreenObserver()
                    self.startStatsTimer()

                    // If USB Direct mode has an authorized tablet connected right now, auto-setup adb reverse & launch!
                    if activeConnMode == .usbAndroid,
                       let autoSerial = (self.usbTargetSerial.isEmpty ? nil : self.usbTargetSerial)
                        ?? self.usbDevices.first(where: \.isAuthorized)?.serial,
                       self.usbDevices.contains(where: { $0.serial == autoSerial && $0.isAuthorized }) {
                        self.openOnUSBTablet(serial: autoSerial)
                    }

                    // Allow WindowServer a short settle window before positioning + starting SCStream.
                    let settleDelay: TimeInterval = (activeDispMode == .extend) ? 0.35 : 0.1
                    DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { [weak self] in
                        guard let self, self.sessionGeneration == gen, self.isRunning else { return }
                        if activeDispMode == .extend {
                            self.applyExtendedModeAndPlacement(
                                displayID: targetDisplayID,
                                width: self.activeWidth,
                                height: self.activeHeight,
                                placement: self.placement
                            )
                        }
                        self.startCaptureStream(displayID: targetDisplayID, generation: gen)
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
        stopClipboardWatcher()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }

        // Step 0: Release any held remote mouse buttons & keyboard keys before tearing down.
        releaseHeldHostMouseButtons()
        releaseHeldHostKeys()

        // Step 1: Stop ScreenCaptureKit BEFORE destroying the virtual display.
        let streamToStop: SCStream? = streamLock.withLock {
            let s = scStream
            scStream = nil
            currentExtendedDisplayID = 0
            lockedSessionGeneration = sessionGeneration
            lockedSessionToken = ""
            lockedIsRunning = false
            lockedHasAuthenticatedClient = false
            lockedClientSupportsWebCodecs = false
            lockedForceJPEG = false
            lockedClientAudioEnabled = false
            lockedClientViewport = nil
            encodeInFlight = false
            return s
        }
        encodeQueue.async { [weak self] in
            self?.h264Encoder?.invalidate()
            self?.h264Encoder = nil
            self?.consecutiveH264Failures = 0
        }
        if let streamToStop {
            let sem = DispatchSemaphore(value: 0)
            streamToStop.stopCapture { _ in
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 1.0)
        }

        // Step 2: Close WebSocket & HTTP listeners, release ephemeral TLS keychain, and remove USB adb reverse rules.
        stopNetworkListeners()
        activeTLSIdentity = nil
        activeTLSDomain = nil
        cleanupUSBPortForwards()

        // Step 3: Destroy the secondary CGVirtualDisplay handle.
        activeVirtualToken &+= 1
        if let h = handle {
            handle = nil
            macsuite_virtual_display_destroy(h)
        }

        extendedDisplayID = nil
        activeBindIPv4 = nil
        activeUSBForwardSerial = nil
        httpPort = 0
        wsPort = 0
        sessionToken = ""
        connectionURL = nil
        qrCodeImage = nil
        connectedClientInfo = nil
        clientViewportSize = nil
        liveFPS = 0
        activeCodecBadge = "JPEG"
        lastFileDropNotice = nil
        statusNote = nil
        DisplayModeService.shared.refresh()
    }

    // MARK: - Secondary CGVirtualDisplay Creation & Arrangement

    private func buildExtendedModeSpecs(extraWidth: Int? = nil, extraHeight: Int? = nil) -> [MacSuiteVirtualDisplayModeSpec] {
        var seen = Set<String>()
        var specs: [MacSuiteVirtualDisplayModeSpec] = []
        func add(_ w: Int, _ h: Int) {
            guard w >= 430, w <= 3840, h >= 430, h <= 3840 else { return }
            let evenW = (w % 2 == 0) ? w : (w - 1)
            let evenH = (h % 2 == 0) ? h : (h - 1)
            let key = "\(evenW)x\(evenH)"
            if seen.insert(key).inserted {
                specs.append(MacSuiteVirtualDisplayModeSpec(width: UInt32(evenW), height: UInt32(evenH), refresh_rate: 60.0))
            }
        }
        for preset in TailscaleDisplayPreset.allCases {
            add(preset.width, preset.height)
            add(preset.height, preset.width) // Portrait tablet orientation modes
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

        let tiers: [(UInt32, UInt32)] = [(3840, 3840), (3840, 2160), (2560, 1440)]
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
        let (profile, vp, useH264, wantAudio) = streamLock.withLock {
            (
                currentQualityProfile,
                lockedClientViewport,
                lockedClientSupportsWebCodecs && !lockedForceJPEG,
                lockedStreamAudioEnabled && lockedClientAudioEnabled
            )
        }
        let clientPxW = vp.flatMap { info -> Int? in
            let safeW = max(1, min(16_384, info.w))
            let safeDPR = info.dpr.isFinite ? min(2.0, max(1.0, info.dpr)) : 1.0
            return Int((Double(safeW) * safeDPR).rounded())
        }
        let clientPxH = vp.flatMap { info -> Int? in
            let safeH = max(1, min(16_384, info.h))
            let safeDPR = info.dpr.isFinite ? min(2.0, max(1.0, info.dpr)) : 1.0
            return Int((Double(safeH) * safeDPR).rounded())
        }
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
        let fps = useH264 ? profile.h264TargetFPS : profile.targetFPS
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(15, fps)))
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = true
        cfg.queueDepth = 4
        if #available(macOS 13.0, *) {
            cfg.capturesAudio = wantAudio
            cfg.excludesCurrentProcessAudio = false
            cfg.sampleRate = 48_000
            cfg.channelCount = 2
        }
        return cfg
    }

    private func attachAndStartSCStream(for scDisplay: SCDisplay, generation: UInt64) {
        let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
        let cfg = makeStreamConfiguration(displayWidth: scDisplay.width, displayHeight: scDisplay.height)
        let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
            if #available(macOS 13.0, *) {
                try? stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: captureQueue)
            }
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

    // MARK: - Transport-Scoped HTTP & WebSocket Servers (NWListener)

    private func startNetworkListeners(
        bindIP: String,
        tlsIdentity: TailscaleRemoteTLSManager.LoadedIdentity?,
        connectionMode: TailscaleDisplayConnectionMode,
        generation: UInt64,
        completion: @escaping (Result<(httpPort: UInt16, wsPort: UInt16), Error>) -> Void
    ) {
        netQueue.async { [weak self] in
            guard let self else { return }
            guard let ipv4 = IPv4Address(bindIP) else {
                completion(.failure(NSError(domain: "TailscaleDisplay", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid bind IPv4 address."
                ])))
                return
            }

            self.expectedHostIP = bindIP
            if let domain = tlsIdentity?.domain {
                self.expectedHostNames = [domain, bindIP]
                self.expectedUseTLS = true
            } else {
                self.expectedHostNames = [bindIP]
                self.expectedUseTLS = false
            }
            self.expectedConnectionMode = connectionMode
            self.rateLimiter = TailscaleDisplayRateLimiter()

            // 1. WebSocket Listener (native Apple NWProtocolWebSocket, optional TLS for wss://)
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
                    expectedHosts: self.expectedHostNames,
                    expectedHTTPPort: self.expectedHTTPPort,
                    useTLS: self.expectedUseTLS
                )
                guard validOrigin else {
                    return NWProtocolWebSocket.Response(status: .reject, subprotocol: nil, additionalHeaders: nil)
                }
                return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil, additionalHeaders: nil)
            }

            let wsParams: NWParameters
            let httpParams: NWParameters
            if let tlsIdentity {
                wsParams = NWParameters(tls: TailscaleRemoteTLSManager.makeTLSOptions(identity: tlsIdentity.nwIdentity), tcp: NWProtocolTCP.Options())
                httpParams = NWParameters(tls: TailscaleRemoteTLSManager.makeTLSOptions(identity: tlsIdentity.nwIdentity), tcp: NWProtocolTCP.Options())
            } else {
                wsParams = NWParameters.tcp
                httpParams = NWParameters.tcp
            }
            wsParams.allowLocalEndpointReuse = true
            wsParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(ipv4), port: .any)
            wsParams.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

            // 2. HTTP(S) Listener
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

    private func releaseDisplayWakeAssertionOnNetQueue() {
        if displayWakeAssertionID != 0 {
            IOPMAssertionRelease(displayWakeAssertionID)
            displayWakeAssertionID = 0
        }
    }

    private func cleanupStaleUploadTempFiles() {
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: downloadsDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for item in items where item.lastPathComponent.hasPrefix(".macsuite-upload-") && item.pathExtension == "tmp" {
            let mod = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if mod < cutoff {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    private func stopNetworkListeners() {
        netQueue.sync {
            releaseHeldHostMouseButtons()
            releaseHeldHostKeys()
            releaseDisplayWakeAssertionOnNetQueue()
            activeClientConnection?.cancel()
            activeClientConnection = nil
            activeClientID = nil
            activeClientPeerIP = nil
            audioSendsInFlight = 0
            httpListener?.cancel()
            httpListener = nil
            wsListener?.cancel()
            wsListener = nil
            expectedHostIP = ""
            expectedHostNames = []
            expectedUseTLS = false
            expectedHTTPPort = 0
            expectedWSPort = 0
        }
    }

    // MARK: - HTTP(S) Connection Handler (netQueue)

    private func handleNewHTTPConnection(_ conn: NWConnection) {
        let peerIP = Self.peerIPAddress(from: conn.endpoint)
        guard let peerIP, TailscaleDisplaySecurity.isAllowedPeer(address: peerIP, mode: expectedConnectionMode) else {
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
                if let range = buffer.range(of: headerDelimiter) {
                    completed = true
                    timeoutItem.cancel()
                    let headerData = Data(buffer[..<range.lowerBound])
                    let initialBody = Data(buffer[range.upperBound...])
                    self.processHTTPRequest(headerData: headerData, initialBody: initialBody, peerIP: peerIP, conn: conn)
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

    private func processHTTPRequest(headerData: Data, initialBody: Data, peerIP: String, conn: NWConnection) {
        guard let requestText = String(data: headerData, encoding: .utf8) else {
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

        var headers: [String: String] = [:]
        var hasDuplicateContentLength = false
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if key == "content-length" && headers[key] != nil {
                    hasDuplicateContentLength = true
                }
                headers[key] = val
            }
        }
        guard TailscaleDisplaySecurity.isValidHostHeader(
            headers["host"],
            expectedHosts: expectedHostNames,
            expectedPort: expectedHTTPPort
        ) else {
            sendHTTPResponse(conn: conn, status: "403 Forbidden", contentType: "text/plain; charset=utf-8", body: Data("Forbidden Host".utf8))
            return
        }

        let pathOnly = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

        if method == "POST" && pathOnly == "/upload" {
            handleFileUploadRequest(
                headers: headers,
                hasDuplicateContentLength: hasDuplicateContentLength,
                initialBody: initialBody,
                peerIP: peerIP,
                conn: conn
            )
            return
        }

        guard method == "GET" else {
            sendHTTPResponse(conn: conn, status: "405 Method Not Allowed", contentType: "text/plain; charset=utf-8", body: Data("Method Not Allowed".utf8))
            return
        }

        switch pathOnly {
        case "/", "/index.html":
            let (w, h) = currentDisplayDimensions()
            let nonce = TailscaleDisplaySecurity.generateCSPNonce()
            let body = TailscaleDisplayWebClient.indexHTML(
                wsPort: expectedWSPort,
                hostName: cachedHostName,
                displayWidth: w,
                displayHeight: h,
                scriptNonce: nonce,
                useTLS: expectedUseTLS
            )
            let wsScheme = expectedUseTLS ? "wss" : "ws"
            let wsSources = expectedHostNames
                .filter { !$0.isEmpty }
                .map { "\(wsScheme)://\($0):\(expectedWSPort)" }
                .joined(separator: " ")
            let csp = "default-src 'self'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; img-src 'self' blob: data:; connect-src 'self' \(wsSources); frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
            sendHTTPResponse(
                conn: conn,
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: body,
                contentSecurityPolicy: csp
            )
        case "/manifest.json":
            let body = TailscaleDisplayWebClient.manifestJSON(hostName: cachedHostName)
            sendHTTPResponse(conn: conn, status: "200 OK", contentType: "application/manifest+json; charset=utf-8", body: body)
        default:
            sendHTTPResponse(conn: conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))
        }
    }

    private func handleFileUploadRequest(
        headers: [String: String],
        hasDuplicateContentLength: Bool,
        initialBody: Data,
        peerIP: String,
        conn: NWConnection
    ) {
        if let origin = headers["origin"] {
            let validOrigin = TailscaleDisplaySecurity.isValidWebSocketOrigin(
                origin,
                expectedHosts: expectedHostNames,
                expectedHTTPPort: expectedHTTPPort,
                useTLS: expectedUseTLS
            )
            guard validOrigin else {
                sendJSONHTTPResponse(conn: conn, status: "403 Forbidden", payload: ["ok": false, "error": "Invalid origin"])
                return
            }
        }
        if rateLimiter.isLockedOut(ip: peerIP) {
            sendJSONHTTPResponse(conn: conn, status: "429 Too Many Requests", payload: ["ok": false, "error": "Too many attempts"])
            return
        }
        let expectedToken = streamLock.withLock { self.lockedIsRunning ? self.lockedSessionToken : "" }
        guard let providedToken = headers["x-ms-token"],
              TailscaleDisplaySecurity.constantTimeEqual(providedToken, expectedToken) else {
            _ = rateLimiter.recordFailure(ip: peerIP)
            sendJSONHTTPResponse(conn: conn, status: "401 Unauthorized", payload: ["ok": false, "error": "Unauthorized"])
            return
        }
        rateLimiter.recordSuccess(ip: peerIP)

        guard !hasDuplicateContentLength, headers["transfer-encoding"] == nil else {
            sendJSONHTTPResponse(conn: conn, status: "400 Bad Request", payload: ["ok": false, "error": "Unsupported transfer encoding"])
            return
        }
        guard let lenStr = headers["content-length"], let contentLength = Int(lenStr), contentLength >= 0 else {
            sendJSONHTTPResponse(conn: conn, status: "411 Length Required", payload: ["ok": false, "error": "Missing Content-Length"])
            return
        }
        guard contentLength <= TailscaleRemoteFileDropSupport.maxUploadBytes else {
            sendJSONHTTPResponse(conn: conn, status: "413 Payload Too Large", payload: ["ok": false, "error": "File exceeds 50 MB limit"])
            return
        }
        guard initialBody.count <= contentLength else {
            sendJSONHTTPResponse(conn: conn, status: "400 Bad Request", payload: ["ok": false, "error": "Body exceeds Content-Length"])
            return
        }
        guard activeUploadCount < 2 else {
            sendJSONHTTPResponse(conn: conn, status: "429 Too Many Requests", payload: ["ok": false, "error": "Too many concurrent uploads"])
            return
        }
        cleanupStaleUploadTempFiles()

        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        } catch {
            sendJSONHTTPResponse(conn: conn, status: "500 Internal Server Error", payload: ["ok": false, "error": "Cannot access Downloads"])
            return
        }

        let rawFilename = headers["x-ms-filename"] ?? "remote-upload.bin"
        let tempURL = downloadsDir.appendingPathComponent(".macsuite-upload-\(UUID().uuidString).tmp", isDirectory: false)
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let fileHandle = try? FileHandle(forWritingTo: tempURL) else {
            try? FileManager.default.removeItem(at: tempURL)
            sendJSONHTTPResponse(conn: conn, status: "500 Internal Server Error", payload: ["ok": false, "error": "Could not stage upload"])
            return
        }

        activeUploadCount += 1
        var received = 0
        var finished = false
        var inactivityTimeout: DispatchWorkItem?

        func markUploadFinished() {
            inactivityTimeout?.cancel()
            inactivityTimeout = nil
            if !finished {
                finished = true
                activeUploadCount = max(0, activeUploadCount - 1)
            }
        }

        func cleanupAndFail(status: String, message: String) {
            guard !finished else { return }
            markUploadFinished()
            try? fileHandle.close()
            try? FileManager.default.removeItem(at: tempURL)
            sendJSONHTTPResponse(conn: conn, status: status, payload: ["ok": false, "error": message])
        }

        func bumpInactivityTimeout() {
            inactivityTimeout?.cancel()
            let item = DispatchWorkItem {
                cleanupAndFail(status: "408 Request Timeout", message: "Upload stalled")
            }
            inactivityTimeout = item
            netQueue.asyncAfter(deadline: .now() + 30.0, execute: item)
        }
        bumpInactivityTimeout()

        func finalizeUpload() {
            guard !finished else { return }
            markUploadFinished()
            do {
                try fileHandle.close()
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
                var savedURL: URL?
                for _ in 0..<32 {
                    let candidate = TailscaleRemoteFileDropSupport.uniqueDestinationURL(filename: rawFilename, in: downloadsDir)
                    do {
                        try FileManager.default.moveItem(at: tempURL, to: candidate)
                        savedURL = candidate
                        break
                    } catch let err as NSError where err.domain == NSCocoaErrorDomain && err.code == NSFileWriteFileExistsError {
                        continue
                    }
                }
                guard let destURL = savedURL else {
                    try? FileManager.default.removeItem(at: tempURL)
                    sendJSONHTTPResponse(conn: conn, status: "500 Internal Server Error", payload: ["ok": false, "error": "Could not save file"])
                    return
                }
                let finalName = destURL.lastPathComponent
                DispatchQueue.main.async { [weak self] in
                    let isKo = L10n.shared.language == .ko
                    self?.lastFileDropNotice = isKo
                        ? "다운로드 폴더에 저장됨: \(finalName)"
                        : "Saved to Downloads: \(finalName)"
                }
                sendJSONHTTPResponse(conn: conn, status: "200 OK", payload: ["ok": true, "name": finalName])
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                sendJSONHTTPResponse(conn: conn, status: "500 Internal Server Error", payload: ["ok": false, "error": "Failed to finalize upload"])
            }
        }

        if !initialBody.isEmpty {
            do {
                try fileHandle.write(contentsOf: initialBody)
                received += initialBody.count
            } catch {
                cleanupAndFail(status: "500 Internal Server Error", message: "Disk write error")
                return
            }
        }
        if received >= contentLength {
            finalizeUpload()
            return
        }

        func receiveChunk() {
            guard !finished else { return }
            let remaining = contentLength - received
            if remaining <= 0 {
                finalizeUpload()
                return
            }
            conn.receive(minimumIncompleteLength: 1, maximumLength: min(65_536, remaining)) { data, _, isComplete, error in
                guard !finished else { return }
                if let data, !data.isEmpty {
                    do {
                        try fileHandle.write(contentsOf: data)
                        received += data.count
                        bumpInactivityTimeout()
                    } catch {
                        cleanupAndFail(status: "500 Internal Server Error", message: "Disk write error")
                        return
                    }
                }
                if received >= contentLength {
                    finalizeUpload()
                    return
                }
                if error != nil || isComplete {
                    cleanupAndFail(status: "400 Bad Request", message: "Incomplete upload body")
                    return
                }
                receiveChunk()
            }
        }

        receiveChunk()
    }

    private func sendJSONHTTPResponse(conn: NWConnection, status: String, payload: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":false}".utf8)
        sendHTTPResponse(conn: conn, status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    private func sendHTTPResponse(
        conn: NWConnection,
        status: String,
        contentType: String,
        body: Data,
        contentSecurityPolicy: String? = nil
    ) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Referrer-Policy: no-referrer\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        header += "X-Frame-Options: DENY\r\n"
        if let csp = contentSecurityPolicy {
            header += "Content-Security-Policy: \(csp)\r\n"
        }
        header += "Connection: close\r\n\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    // MARK: - WebSocket Connection Handler (netQueue)

    private func handleNewWebSocketConnection(_ conn: NWConnection, generation: UInt64) {
        guard let peerIP = Self.peerIPAddress(from: conn.endpoint),
              TailscaleDisplaySecurity.isAllowedPeer(address: peerIP, mode: expectedConnectionMode) else {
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
                    self.releaseDisplayWakeAssertionOnNetQueue()
                    self.activeClientConnection = nil
                    self.activeClientID = nil
                    self.activeClientPeerIP = nil
                    self.audioSendsInFlight = 0
                    self.streamLock.withLock {
                        self.lockedHasAuthenticatedClient = false
                        self.lockedClientSupportsWebCodecs = false
                        self.lockedForceJPEG = false
                        self.lockedClientAudioEnabled = false
                        self.lockedClientViewport = nil
                    }
                    self.releaseHeldHostMouseButtons()
                    self.releaseHeldHostKeys()
                    DispatchQueue.main.async {
                        self.stopClipboardWatcher()
                        self.connectedClientInfo = nil
                        self.clientViewportSize = nil
                        self.liveFPS = 0
                        self.activeCodecBadge = "JPEG"
                        self.updateCaptureStreamConfiguration()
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

            // Replace any previous active client cleanly so stale tabs don't accumulate
            // and release any mouse buttons/keys held by the previous client first.
            if let prev = activeClientConnection, activeClientID != connID {
                releaseHeldHostMouseButtons()
                releaseHeldHostKeys()
                prev.cancel()
            }
            activeClientConnection = conn
            activeClientID = connID
            activeClientPeerIP = peerIP
            audioSendsInFlight = 0

            let vw = TailscaleDisplaySecurity.parseBoundedInt(obj["vw"], min: 0, max: 16_384) ?? 0
            let vh = TailscaleDisplaySecurity.parseBoundedInt(obj["vh"], min: 0, max: 16_384) ?? 0
            let dpr = TailscaleDisplaySecurity.parseBoundedDouble(obj["dpr"], min: 1.0, max: 4.0) ?? 1.0
            let ua = (obj["ua"] as? String) ?? ""
            let wantsWebCodecs = (obj["webcodecs"] as? Bool) ?? false
            let wantsAudio = (obj["audio"] as? Bool) ?? false

            // Wake local display cleanly if the Mac screen was asleep when connecting remotely;
            // reuse/track displayWakeAssertionID and release on disconnect/stop so assertions never leak.
            var nextWakeID = self.displayWakeAssertionID
            let wakeRes = IOPMAssertionDeclareUserActivity(
                "MacSuite Remote Desktop" as CFString,
                kIOPMUserActiveLocal,
                &nextWakeID
            )
            if wakeRes == kIOReturnSuccess {
                self.displayWakeAssertionID = nextWakeID
            }

            let (allowIn, qual, activeDispID, displaysList, isRemoteMode) = streamLock.withLock {
                () -> (Bool, TailscaleDisplayQuality, CGDirectDisplayID, [TailscaleRemoteDisplayDescriptor], Bool) in
                lockedHasAuthenticatedClient = true
                lockedClientSupportsWebCodecs = wantsWebCodecs
                lockedForceJPEG = false
                lockedClientAudioEnabled = wantsAudio
                if vw > 0 && vh > 0 {
                    lockedClientViewport = (vw, vh, dpr)
                }
                frameSequence = 0
                lastAckedSequence = 0
                return (
                    currentAllowInput,
                    currentQualityProfile,
                    currentExtendedDisplayID,
                    lockedAvailableDisplays,
                    lockedDisplayMode == .remoteDesktop
                )
            }
            encodeQueue.async { [weak self] in
                self?.h264Encoder?.requestKeyframe()
            }
            let codecLabel = wantsWebCodecs ? "H.264" : "JPEG"
            sendWSText([
                "type": "welcome",
                "allowInput": allowIn,
                "defaultDirectInput": isRemoteMode,
                "qualityLabel": Self.shortQualityBadge(qual),
                "codec": codecLabel,
                "activeDisplayID": activeDispID,
                "displays": displaysList.map { $0.toJSONDictionary() },
            ], on: conn)

            let deviceLabel = Self.friendlyClientLabel(userAgent: ua, peerIP: peerIP)
            DispatchQueue.main.async {
                self.connectedClientInfo = deviceLabel
                self.activeCodecBadge = wantsWebCodecs ? "H.264 (HW)" : "JPEG"
                if vw > 0 && vh > 0 {
                    self.clientViewportSize = CGSize(width: vw, height: vh)
                }
                self.refreshAvailableDisplays()
                self.updateCaptureStreamConfiguration()
                if self.clipboardSyncEnabled {
                    self.startClipboardWatcher()
                }
            }
            return
        }

        guard activeClientID == connID else { return }

        switch type {
        case "ack":
            if let seq = TailscaleDisplaySecurity.parseExactUInt32(obj["seq"]) {
                streamLock.withLock {
                    if seq > lastAckedSequence {
                        lastAckedSequence = seq
                    }
                }
            }
        case "viewport":
            let vw = TailscaleDisplaySecurity.parseBoundedInt(obj["vw"], min: 0, max: 16_384) ?? 0
            let vh = TailscaleDisplaySecurity.parseBoundedInt(obj["vh"], min: 0, max: 16_384) ?? 0
            let dpr = TailscaleDisplaySecurity.parseBoundedDouble(obj["dpr"], min: 1.0, max: 4.0) ?? 1.0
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
            let vw = TailscaleDisplaySecurity.parseBoundedInt(obj["vw"], min: 0, max: 16_384) ?? 0
            let vh = TailscaleDisplaySecurity.parseBoundedInt(obj["vh"], min: 0, max: 16_384) ?? 0
            if let norm = TailscaleDisplayGeometry.normalizedViewportResolution(viewportWidth: vw, viewportHeight: vh) {
                DispatchQueue.main.async {
                    self.clientViewportSize = CGSize(width: vw, height: vh)
                    if self.displayMode == .extend {
                        self.applyResolutionOnMain(width: norm.width, height: norm.height)
                    }
                }
            }
        case "rotate":
            DispatchQueue.main.async {
                if self.displayMode == .extend {
                    self.toggleOrientation()
                }
            }
        case "cycleQuality":
            DispatchQueue.main.async {
                self.cycleQualityFromClient()
            }
        case "keyframe":
            let nowKF = CFAbsoluteTimeGetCurrent()
            if nowKF - lastClientKeyframeRequestTime >= 0.5 {
                lastClientKeyframeRequestTime = nowKF
                encodeQueue.async { [weak self] in
                    self?.h264Encoder?.requestKeyframe()
                }
            }
        case "fallbackJPEG":
            streamLock.withLock {
                lockedForceJPEG = true
            }
            DispatchQueue.main.async {
                self.activeCodecBadge = "JPEG"
                self.updateCaptureStreamConfiguration()
            }
        case "switchDisplay":
            if let did = TailscaleDisplaySecurity.parseExactUInt32(obj["displayID"]), did > 0 {
                switchCapturedDisplay(to: did)
            }
        case "audio":
            let enabled = (obj["enabled"] as? Bool) ?? false
            streamLock.withLock {
                lockedClientAudioEnabled = enabled
            }
            DispatchQueue.main.async {
                self.updateCaptureStreamConfiguration()
            }
        case "clip_set":
            let clipAllowed = streamLock.withLock { lockedClipboardSyncEnabled }
            if clipAllowed,
               let text = obj["text"] as? String,
               !text.isEmpty,
               text.utf8.count <= TailscaleRemoteFileDropSupport.maxClipboardBytes {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.clipboardSyncEnabled else { return }
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(text, forType: .string)
                    self.lastObservedPasteboardChangeCount = pb.changeCount
                }
            }
        case "clip_get":
            DispatchQueue.main.async { [weak self] in
                self?.pushClipboardToClient()
            }
        case "ptr":
            handleRemotePointer(obj)
        case "scroll":
            handleRemoteScroll(obj)
        case "key":
            handleRemoteKey(obj)
        case "text":
            handleRemoteText(obj)
        default:
            break
        }
    }

    private func handleRemoteKey(_ obj: [String: Any]) {
        guard CGPreflightPostEventAccess() else { return }
        guard let code = obj["code"] as? String,
              let down = obj["down"] as? Bool,
              let keyCode = TailscaleRemoteKeyboardSupport.macOSKeyCode(forBrowserCode: code) else {
            return
        }
        let meta = (obj["meta"] as? Bool) ?? false
        let ctrl = (obj["ctrl"] as? Bool) ?? false
        let alt = (obj["alt"] as? Bool) ?? false
        let shift = (obj["shift"] as? Bool) ?? false
        let flags = TailscaleRemoteKeyboardSupport.eventFlags(meta: meta, ctrl: ctrl, alt: alt, shift: shift)

        let allowedToPost: Bool = streamLock.withLock {
            guard currentAllowInput, currentExtendedDisplayID != 0 else { return false }
            if down {
                if !lockedHeldKeyCodes.contains(keyCode) && lockedHeldKeyCodes.count >= 64 {
                    return false
                }
                lockedHeldKeyCodes.insert(keyCode)
            } else {
                lockedHeldKeyCodes.remove(keyCode)
            }
            return true
        }
        guard allowedToPost else { return }

        if let ev = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down) {
            ev.flags = flags
            ev.post(tap: .cghidEventTap)
        }
    }

    private func handleRemoteText(_ obj: [String: Any]) {
        let (allowed, extID) = streamLock.withLock { (currentAllowInput, currentExtendedDisplayID) }
        guard allowed, extID != 0, CGPreflightPostEventAccess() else { return }
        guard let raw = obj["text"] as? String,
              let cleaned = TailscaleRemoteKeyboardSupport.sanitizeUnicodeInput(raw, maxUTF16Units: 64) else {
            return
        }
        // macOS CGEventKeyboardSetUnicodeString caps each event to 20 UTF-16 code units;
        // chunk along UnicodeScalar boundaries at max 16 units so Hangul & emoji surrogate pairs never split.
        for var slice in TailscaleRemoteKeyboardSupport.utf16Chunks(from: cleaned, maxUnitsPerChunk: 16) {
            if let downEv = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
               let upEv = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                downEv.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                upEv.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                downEv.post(tap: .cghidEventTap)
                upEv.post(tap: .cghidEventTap)
            }
        }
    }

    /// Synthesizes matching key-up events for any held remote keys on disconnect or input disable.
    private func releaseHeldHostKeys() {
        let held: [CGKeyCode] = streamLock.withLock {
            let codes = Array(lockedHeldKeyCodes)
            lockedHeldKeyCodes.removeAll()
            return codes
        }
        guard !held.isEmpty, CGPreflightPostEventAccess() else { return }
        for keyCode in held {
            if let ev = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) {
                ev.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: - Bidirectional Clipboard Sync (Password-Manager Safe)

    private func startClipboardWatcher() {
        clipboardTimer?.invalidate()
        lastObservedPasteboardChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollClipboardChanges()
        }
        RunLoop.main.add(timer, forMode: .common)
        clipboardTimer = timer
    }

    private func stopClipboardWatcher() {
        clipboardTimer?.invalidate()
        clipboardTimer = nil
    }

    private func pollClipboardChanges() {
        guard isRunning, clipboardSyncEnabled, connectedClientInfo != nil else { return }
        let pb = NSPasteboard.general
        let count = pb.changeCount
        guard count != lastObservedPasteboardChangeCount else { return }
        lastObservedPasteboardChangeCount = count
        pushClipboardToClient()
    }

    private func pushClipboardToClient() {
        guard isRunning, clipboardSyncEnabled else { return }
        let pb = NSPasteboard.general
        var allTypes: [NSPasteboard.PasteboardType] = pb.types ?? []
        if let items = pb.pasteboardItems {
            for item in items {
                allTypes.append(contentsOf: item.types)
            }
        }
        // Strictly refuse to transmit concealed / password-manager clipboard entries.
        if allTypes.contains(where: { TailscaleRemoteKeyboardSupport.isConcealedPasteboardType($0.rawValue) }) {
            return
        }
        guard let text = pb.string(forType: .string),
              !text.isEmpty,
              text.utf8.count <= TailscaleRemoteFileDropSupport.maxClipboardBytes else {
            return
        }
        netQueue.async { [weak self] in
            guard let self, let conn = self.activeClientConnection, conn.state == .ready else { return }
            self.sendWSText(["type": "clip", "text": text], on: conn)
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
        case "drag":
            eventType = (btn == 2) ? .rightMouseDragged : .leftMouseDragged
        case "up":
            eventType = (btn == 2) ? .rightMouseUp : .leftMouseUp
        default:
            eventType = .mouseMoved
        }
        let stillAllowed: Bool = streamLock.withLock {
            guard currentAllowInput, currentExtendedDisplayID == extID else { return false }
            switch kind {
            case "down":
                lockedMouseButtonsDown |= bit
            case "up":
                lockedMouseButtonsDown &= ~bit
            default:
                break
            }
            lockedLastMousePoint = point
            return true
        }
        guard stillAllowed else { return }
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
        let dx = Int32(TailscaleDisplaySecurity.parseBoundedInt(obj["dx"], min: -120, max: 120) ?? 0)
        let dy = Int32(TailscaleDisplaySecurity.parseBoundedInt(obj["dy"], min: -120, max: 120) ?? 0)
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

    private func broadcastConfigToActiveClient(allowInput: Bool, quality: TailscaleDisplayQuality? = nil) {
        let qual = quality ?? self.quality
        let badge = Self.shortQualityBadge(qual)
        let (displays, activeID, codecLabel) = streamLock.withLock {
            (
                lockedAvailableDisplays,
                currentExtendedDisplayID,
                (lockedClientSupportsWebCodecs && !lockedForceJPEG) ? "H.264" : "JPEG"
            )
        }
        netQueue.async { [weak self] in
            guard let self, let conn = self.activeClientConnection else { return }
            self.sendWSText([
                "type": "config",
                "allowInput": allowInput,
                "qualityLabel": badge,
                "codec": codecLabel,
                "activeDisplayID": activeID,
                "displays": displays.map { $0.toJSONDictionary() },
            ], on: conn)
        }
    }

    private static func shortQualityBadge(_ q: TailscaleDisplayQuality) -> String {
        switch q {
        case .maxxing: return "120fps"
        case .balanced: return "균형 30"
        case .sharp: return "선명"
        case .smooth: return "60fps"
        case .lowBandwidth: return "절약"
        }
    }

    // MARK: - USB Auto-Connect & ADB Helpers

    static func resolveADBPath() -> String? {
        let home = NSHomeDirectory()
        let candidates = [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "\(home)/.local/bin/adb",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func cleanupUSBPortForwards() {
        guard let fwd = forwardedUSBPorts else { return }
        forwardedUSBPorts = nil
        guard let adb = Self.resolveADBPath() else { return }
        let r1 = TailscaleDisplayADBSupport.removeReverseArguments(serial: fwd.serial, port: fwd.httpPort)
        let r2 = TailscaleDisplayADBSupport.removeReverseArguments(serial: fwd.serial, port: fwd.wsPort)
        usbQueue.async {
            if let r1 {
                _ = BoundedProcessRunner.run(adb, r1, timeout: 2.0, maxOutputBytes: 4096)
            }
            if let r2 {
                _ = BoundedProcessRunner.run(adb, r2, timeout: 2.0, maxOutputBytes: 4096)
            }
        }
    }

    private func startUSBWatchTimer() {
        usbWatchTimer?.invalidate()
        let timer = Timer(timeInterval: 4.0, repeats: true) { [weak self] _ in
            self?.pollUSBAutoConnect()
        }
        RunLoop.main.add(timer, forMode: .common)
        usbWatchTimer = timer
    }

    private func pollUSBAutoConnect() {
        guard usbAutoConnectEnabled, let adb = Self.resolveADBPath() else { return }
        usbQueue.async { [weak self] in
            let res = BoundedProcessRunner.run(adb, ["devices", "-l"], timeout: 2.5, maxOutputBytes: 32 * 1024)
            guard res.status == 0 else { return }
            let devices = TailscaleDisplayADBSupport.parseDevicesOutput(String(decoding: res.output, as: UTF8.self))
            DispatchQueue.main.async {
                guard let self, self.usbAutoConnectEnabled else { return }
                self.usbDevices = devices
                let preferred = self.usbTargetSerial.isEmpty
                    ? devices.first(where: \.isAuthorized)
                    : devices.first(where: { $0.serial == self.usbTargetSerial && $0.isAuthorized })
                guard let target = preferred else {
                    // Device disconnected; allow auto-connect again on next plug-in.
                    self.lastAutoLaunchedUSBSerial = nil
                    return
                }
                guard self.lastAutoLaunchedUSBSerial != target.serial else { return }
                self.lastAutoLaunchedUSBSerial = target.serial
                if !self.isRunning && !self.isStarting {
                    self.connectionMode = .usbAndroid
                    UserDefaults.standard.set(TailscaleDisplayConnectionMode.usbAndroid.rawValue, forKey: DefaultsKey.tailscaleDisplayConnectionMode)
                    self.startOnMain()
                } else if self.isRunning && self.connectionMode == .usbAndroid && self.connectedClientInfo == nil {
                    self.openOnUSBTablet(serial: target.serial)
                }
            }
        }
    }

    /// Resolves the Mac's primary active local Wi-Fi / Ethernet RFC 1918 private IPv4 address (never `utun*` or loopback).
    static func resolveActivePrivateLANIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var preferredEn0: String?
        var otherEn: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let sa = current.pointee.ifa_addr,
               sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                if name.hasPrefix("en") {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuf)
                        if TailscaleDisplaySecurity.isPrivateLANIPv4(ip) && !ip.hasPrefix("169.254.") {
                            if name == "en0" {
                                preferredEn0 = ip
                            } else if otherEn == nil {
                                otherEn = ip
                            }
                        }
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }
        return preferredEn0 ?? otherEn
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
        if #available(macOS 13.0, *), type == .audio {
            handleAudioSampleBuffer(sampleBuffer, from: stream)
            return
        }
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
        let encodeSpec: (seq: UInt32, profile: TailscaleDisplayQuality, useH264: Bool)? = streamLock.withLock {
            guard scStream === stream, lockedHasAuthenticatedClient, !encodeInFlight else { return nil }
            let unacked = frameSequence &- lastAckedSequence
            if unacked >= Self.maxInFlightUnackedFrames && (now - lastSentFrameTime) < 0.4 {
                return nil
            }
            encodeInFlight = true
            frameSequence &+= 1
            return (frameSequence, currentQualityProfile, lockedClientSupportsWebCodecs && !lockedForceJPEG)
        }
        guard let spec = encodeSpec else { return }

        // Dispatch hardware H.264 / JPEG encoding onto dedicated serial encodeQueue (never blocks captureQueue or MainActor).
        encodeQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.streamLock.withLock { self.encodeInFlight = false }
            }

            guard self.streamLock.withLock({ self.lockedHasAuthenticatedClient }) else { return }
            let tsMs = UInt32(truncatingIfNeeded: UInt64(CFAbsoluteTimeGetCurrent() * 1000.0))

            if spec.useH264 {
                let encoder: TailscaleRemoteH264Encoder
                if let existing = self.h264Encoder {
                    encoder = existing
                } else {
                    let created = TailscaleRemoteH264Encoder { [weak self] seq, w, h, fts, isKey, avcC, payload in
                        guard let self else { return }
                        let packet = TailscaleRemoteH264Codec.encodeFrame(
                            sequence: seq,
                            width: UInt16(clamping: w),
                            height: UInt16(clamping: h),
                            timestampMs: fts,
                            isKeyframe: isKey,
                            avcC: avcC,
                            payload: payload
                        )
                        self.netQueue.async { [weak self] in
                            guard let self else { return }
                            let canSend = self.streamLock.withLock {
                                self.lockedHasAuthenticatedClient && self.lockedClientSupportsWebCodecs && !self.lockedForceJPEG
                            }
                            guard canSend, let conn = self.activeClientConnection, conn.state == .ready else { return }
                            let meta = NWProtocolWebSocket.Metadata(opcode: .binary)
                            let ctx = NWConnection.ContentContext(identifier: "ts-remote-h264", metadata: [meta])
                            conn.send(content: packet, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
                            self.streamLock.withLock {
                                self.lastSentFrameTime = CFAbsoluteTimeGetCurrent()
                                self.framesSentInWindow += 1
                            }
                        }
                    }
                    self.h264Encoder = created
                    encoder = created
                }

                let asyncFailures = encoder.asyncFailureCount
                if asyncFailures >= 3 {
                    self.h264Encoder?.invalidate()
                    self.h264Encoder = nil
                    self.consecutiveH264Failures = 0
                    self.streamLock.withLock { self.lockedForceJPEG = true }
                    DispatchQueue.main.async {
                        self.activeCodecBadge = "JPEG"
                        self.updateCaptureStreamConfiguration()
                        self.broadcastConfigToActiveClient(allowInput: self.allowRemoteInput)
                    }
                } else if encoder.encode(
                    pixelBuffer: pixelBuffer,
                    sequence: spec.seq,
                    timestampMs: tsMs,
                    bitrateBps: spec.profile.h264BitrateBps,
                    targetFPS: spec.profile.h264TargetFPS
                ) {
                    self.consecutiveH264Failures = 0
                    return
                } else {
                    self.consecutiveH264Failures += 1
                    if self.consecutiveH264Failures >= 3 {
                        self.h264Encoder?.invalidate()
                        self.h264Encoder = nil
                        self.streamLock.withLock { self.lockedForceJPEG = true }
                        DispatchQueue.main.async {
                            self.activeCodecBadge = "JPEG"
                            self.updateCaptureStreamConfiguration()
                            self.broadcastConfigToActiveClient(allowInput: self.allowRemoteInput)
                        }
                    }
                }
            }

            // Automatic hardware JPEG fallback (non-SecureContext or unsupported decoder).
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
                kCGImageDestinationLossyCompressionQuality: spec.profile.jpegQuality
            ] as CFDictionary
            CGImageDestinationAddImage(dest, cgImage, options)
            guard CGImageDestinationFinalize(dest) else { return }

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

    @available(macOS 13.0, *)
    private func handleAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer, from stream: SCStream) {
        let wantsAudio = streamLock.withLock {
            scStream === stream && lockedHasAuthenticatedClient && lockedStreamAudioEnabled && lockedClientAudioEnabled
        }
        guard wantsAudio,
              CMSampleBufferDataIsReady(sampleBuffer),
              let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc) else {
            return
        }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
              asbd.mBitsPerChannel == 32,
              asbd.mSampleRate >= 8000 else {
            return
        }
        let inChannels = Int(asbd.mChannelsPerFrame)
        guard inChannels == 1 || inChannels == 2 else { return }
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let maxBuffers = isNonInterleaved ? inChannels : 1
        let ablList = AudioBufferList.allocate(maximumBuffers: maxBuffers)
        defer { free(ablList.unsafeMutablePointer) }

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablList.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: maxBuffers),
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr, ablList.count >= maxBuffers else { return }

        let decimate = (Int(asbd.mSampleRate.rounded()) == 48_000) ? 2 : 1
        let outSampleRate = UInt16(clamping: Int(asbd.mSampleRate.rounded()) / decimate)
        guard outSampleRate >= 8000 else { return }

        var pcmSamples: [Int16] = []
        var hasNonZero = false
        var outCh: UInt8 = UInt8(inChannels)

        @inline(__always)
        func toInt16(_ v: Float) -> Int16 {
            let clamped = max(-1.0 as Float, min(1.0 as Float, v))
            let scaled = Int32((clamped * 32767.0).rounded())
            let s = Int16(clamping: scaled)
            if s != 0 { hasNonZero = true }
            return s
        }

        // Extend blockBuffer lifetime across all mData pointer reads so ARC cannot release it early.
        withExtendedLifetime(blockBuffer) {
            if isNonInterleaved {
                guard let ptr0 = ablList[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                let frames0 = Int(ablList[0].mDataByteSize) / MemoryLayout<Float>.size
                guard frames0 > 0 else { return }
                if inChannels == 2, let ptr1 = ablList[1].mData?.assumingMemoryBound(to: Float.self) {
                    let frames1 = Int(ablList[1].mDataByteSize) / MemoryLayout<Float>.size
                    let totalFrames = min(frames0, frames1)
                    let outFrames = totalFrames / decimate
                    guard outFrames > 0 else { return }
                    pcmSamples.reserveCapacity(outFrames * 2)
                    var idx = 0
                    while idx + decimate <= totalFrames {
                        let l = decimate == 2 ? (ptr0[idx] + ptr0[idx + 1]) * 0.5 : ptr0[idx]
                        let r = decimate == 2 ? (ptr1[idx] + ptr1[idx + 1]) * 0.5 : ptr1[idx]
                        pcmSamples.append(toInt16(l))
                        pcmSamples.append(toInt16(r))
                        idx += decimate
                    }
                } else {
                    outCh = 1
                    let outFrames = frames0 / decimate
                    guard outFrames > 0 else { return }
                    pcmSamples.reserveCapacity(outFrames)
                    var idx = 0
                    while idx + decimate <= frames0 {
                        let m = decimate == 2 ? (ptr0[idx] + ptr0[idx + 1]) * 0.5 : ptr0[idx]
                        pcmSamples.append(toInt16(m))
                        idx += decimate
                    }
                }
            } else {
                guard let ptr = ablList[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                let totalFloats = Int(ablList[0].mDataByteSize) / MemoryLayout<Float>.size
                let totalFrames = totalFloats / inChannels
                let outFrames = totalFrames / decimate
                guard outFrames > 0 else { return }
                pcmSamples.reserveCapacity(outFrames * inChannels)
                var frameIdx = 0
                while frameIdx + decimate <= totalFrames {
                    for ch in 0..<inChannels {
                        let base = frameIdx * inChannels + ch
                        let sample = decimate == 2
                            ? (ptr[base] + ptr[base + inChannels]) * 0.5
                            : ptr[base]
                        pcmSamples.append(toInt16(sample))
                    }
                    frameIdx += decimate
                }
            }
        }

        guard hasNonZero, !pcmSamples.isEmpty else { return }
        let leSamples = pcmSamples.map { $0.littleEndian }
        let pcmData = leSamples.withUnsafeBytes { Data($0) }
        let tsMs = UInt32(truncatingIfNeeded: UInt64(CFAbsoluteTimeGetCurrent() * 1000.0))
        let packet = TailscaleRemoteAudioCodec.encodeAudioFrame(
            sampleRate: outSampleRate,
            channels: outCh,
            timestampMs: tsMs,
            pcmInt16: pcmData
        )
        netQueue.async { [weak self] in
            guard let self,
                  self.audioSendsInFlight < 4,
                  let conn = self.activeClientConnection,
                  conn.state == .ready else { return }
            self.audioSendsInFlight += 1
            let meta = NWProtocolWebSocket.Metadata(opcode: .binary)
            let ctx = NWConnection.ContentContext(identifier: "ts-remote-audio", metadata: [meta])
            conn.send(content: packet, contentContext: ctx, isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.netQueue.async {
                    guard let self else { return }
                    self.audioSendsInFlight = max(0, self.audioSendsInFlight - 1)
                }
            })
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
