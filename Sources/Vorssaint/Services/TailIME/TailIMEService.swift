// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import ApplicationServices
import Carbon
import CSystemBridge
import Foundation
import IOKit

struct TailIMEPendingPairRequest: Identifiable, Equatable {
    let id = UUID()
    let peerName: String
    let sourceIP: String
    let sasCode: String
}

/// FeatureRuntime-managed orchestrator for the integrated TailIME engine.
/// Provides full Korean/English fast switching, Karabiner/HID support, Tailscale UDP
/// encrypted remote sync (macOS & Windows peers), and `tailime-ctl` CFMessagePort IPC,
/// while supporting clean mid-session start/stop without process-global side effects.
final class TailIMEService: ObservableObject {
    static let shared = TailIMEService()

    private func updateClaimedRemoteMouseButtons(_ buttons: Set<Int64>) {
        let tapReady = isRunning && engineActive && !isPaused && (hidTapActive || sessionTapActive)
        let effective: Set<Int64> = tapReady ? buttons : []
        RemoteActionMouseClaimState.updateClaimedButtons(effective)
    }

    @Published private(set) var isRunning = false
    @Published private(set) var engineReady = false
    @Published private(set) var isPaused = false
    @Published private(set) var menuBarBadgeOnScreen = true
    @Published private(set) var currentLanguage: InputLanguage = .english
    @Published private(set) var currentSourceName: String = ""
    @Published private(set) var accessibilityGranted: Bool = AXIsProcessTrusted()
    @Published private(set) var hidTapActive = false
    @Published private(set) var sessionTapActive = false
    @Published private(set) var boundUDPAddresses: [String] = []
    @Published private(set) var keychainLoading = false
    @Published private(set) var keychainErrorStatus: OSStatus?
    @Published private(set) var identityPersistent = false
    @Published private(set) var deviceID: String = ""
    @Published private(set) var karabinerSummary: String = ""
    @Published private(set) var activeTriggers: [TriggerSpec] = []
    @Published private(set) var settings: AppSettings = AppSettings()
    @Published private(set) var tailscaleSnapshot = TailscaleStatusSnapshot(selfNode: nil, peers: [])
    @Published private(set) var peerStates: [String: RemotePeerRuntimeState] = [:]
    @Published private(set) var trustedPeers: [TrustedPeerRecord] = []
    @Published private(set) var remoteContext = ActiveRemoteContext()
    @Published private(set) var secureInputAppName: String?
    @Published private(set) var conflictingApps: [String] = []
    @Published private(set) var standaloneTailIMEConflict = false
    @Published private(set) var legacyIdentityMismatch = false
    @Published private(set) var superKeyConflict = false
    @Published private(set) var karabinerRunning = false
    @Published private(set) var hidRemapAppliedCount = 0
    @Published private(set) var hidRemapStatusMessage = ""
    @Published private(set) var isRecordingTrigger = false
    @Published private(set) var statusBannerMessage: String?
    @Published private(set) var pendingPairRequest: TailIMEPendingPairRequest?
    @Published private(set) var diagnosticLog: [String] = []

    private let syntheticMarker = Int64.random(in: 1...Int64.max)
    private let settingsStore = SettingsStore()
    private let hidRemapper = HIDRemapper()
    private let hudController = HUDPanelController()
    private let cursorIndicator = CursorIMEIndicatorController()
    private let statusBarController = TailIMEStatusBarController()

    private var rememberedLanguageByBundle: [String: InputLanguage] = [:]
    private var lastActiveBundleID: String = ""
    private var lastAutoSwitchBundleID: String = ""
    private var lastShownIndicatorLanguage: InputLanguage?
    private var suppressAutoSwitchUntil: TimeInterval = 0
    private var suppressAutoSwitchBundleID: String = ""
    private var healthTickCount: Int = 0
    private var triggerPollInFlight = false
    private var tailscaleRefreshInFlight = false
    private var engineRunGeneration: UInt64 = 0
    private var pendingTailscaleRefreshProbePaired = false
    private var pendingTailscaleRefreshCompletions: [(String) -> Void] = []

    private var identity: CryptoIdentity = CryptoIdentity.generateEphemeral()
    private let keychainQueue = DispatchQueue(label: "com.wmyung.macsuite.tailime.keychain", qos: .userInitiated)
    private lazy var localEngine = LocalSwitchEngine(syntheticMarker: syntheticMarker)
    private lazy var tapController = EventTapController(syntheticMarker: syntheticMarker)
    private lazy var udpEndpoint = TailscaleUDPEndpoint(port: settingsStore.settings.udpPort)
    private lazy var remoteCoordinator = RemoteCoordinator(
        identity: identity,
        identityPersistent: identityPersistent,
        settingsStore: settingsStore,
        localEngine: localEngine,
        tapController: tapController,
        udpEndpoint: udpEndpoint
    )
    private lazy var sessionWatcher = RemoteSessionWatcher(
        settingsProvider: { [weak self] in self?.settingsStore.settings ?? AppSettings() },
        snapshotProvider: { [weak self] in self?.remoteCoordinator.currentTailscaleSnapshot ?? TailscaleStatusSnapshot(selfNode: nil, peers: []) }
    )
    private var controlServer: LocalControlServer?
    private var karabinerDiscovery = KarabinerDiscoveryResult(profileName: nil, detectedTriggers: [])
    private var currentLocalHoldGen: UInt64 = 0
    private var currentSessionHoldGen: UInt64 = 0
    private var transientHealHIDHoldGen: UInt64 = 0
    private var transientHealSessionHoldGen: UInt64 = 0

    private var isWired = false
    private var engineActive = false
    private var pendingAutoImportLegacyIdentity = false
    private var lastReconciledSuperKeyConflict: Bool?
    private var lastReconciledKarabinerRunning: Bool?
    private var consoleSessionActive = true
    private var hidNotifyPort: IONotificationPortRef?
    private var hidAddedIterator: io_iterator_t = 0
    private var hidRemovedIterator: io_iterator_t = 0
    private var hidReconcileFirstWork: DispatchWorkItem?
    private var hidReconcileFollowupWork: DispatchWorkItem?
    private var tailscaleTimer: Timer?
    private var healthTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pendingPairDecisionHandler: ((Bool) -> Void)?
    private var lastIncomingPairPromptAt: Date = .distantPast

    private init() {
        settings = settingsStore.settings
        trustedPeers = settingsStore.trustedPeers
        legacyIdentityMismatch = settingsStore.hasLegacyIdentityMismatch
        deviceID = identity.deviceID
    }

    private var shouldRun: Bool {
        AppFeature.tailIME.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.tailIMEEnabled)
    }

    var showMenuBarBadge: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.tailIMEShowMenuBarBadge)
    }

    func syncWithPreferences() {
        if shouldRun {
            // Heal split-brain state when legacy standalone TailIME settings were migrated
            // with `AppSettings.enabled == false` while MacSuite's TailIME toggle is ON.
            if !settingsStore.settings.enabled {
                settingsStore.updateSettings { $0.enabled = true }
            }
            if !isRunning {
                start()
            } else {
                statusBarController.setVisible(showMenuBarBadge)
                if engineActive {
                    reconcileHIDRemapper()
                    if AXIsProcessTrusted() && !hidTapActive {
                        tapController.restartIfNeeded()
                    }
                } else if !standaloneTailIMEConflict {
                    startEngineServices()
                }
                refreshPublishedState()
            }
            if showMenuBarBadge {
                scheduleMenuBarBadgeVisibilityCheck()
            }
        } else if isRunning {
            stop()
        }
    }

    /// Explicit recovery action triggered from Settings when TailIME appears stuck or inactive.
    func restartEngine() {
        guard shouldRun else {
            syncWithPreferences()
            return
        }
        if !settingsStore.settings.enabled {
            settingsStore.updateSettings { $0.enabled = true }
        }
        isPaused = false
        stop()
        start()
        if showMenuBarBadge {
            recoverMenuBarBadge()
        }
    }

    /// Recovers the TailIME menu bar badge when hidden by stale macOS status-item flags,
    /// camera-notch occlusion, or a collapsed Menu Bar Organizer section.
    func recoverMenuBarBadge() {
        guard shouldRun, showMenuBarBadge else { return }
        if AppFeature.menuBarOrganizer.isAvailable && MenuBarOrganizerService.shared.isRunning {
            MenuBarOrganizerService.shared.releaseTrappedOwnIcons()
        }
        statusBarController.recoverVisibility(clearPreferredPosition: true)
        refreshPublishedState()
        scheduleMenuBarBadgeVisibilityCheck()
    }

    private func scheduleMenuBarBadgeVisibilityCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.isRunning, self.showMenuBarBadge else { return }
            self.menuBarBadgeOnScreen = self.statusBarController.isOnScreen
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        engineRunGeneration &+= 1
        tailscaleRefreshInFlight = false
        pendingTailscaleRefreshProbePaired = false
        pendingTailscaleRefreshCompletions.removeAll()

        if !isWired {
            wireEverything()
            isWired = true
        }

        // Detect standalone TailIME.app holding the CLI Mach port (zero CFMessagePort leak).
        // Never start MacSuite's event tap or HID remapper while standalone TailIME owns input!
        if tailime_mach_service_exists(LocalControlServer.portName) {
            standaloneTailIMEConflict = true
            engineActive = false
            startTimers()
            statusBarController.setVisible(showMenuBarBadge)
            refreshPublishedState()
            return
        }

        standaloneTailIMEConflict = false
        startEngineServices()
        startTimers()
        statusBarController.setVisible(showMenuBarBadge)
        refreshPublishedState()
    }

    private func startEngineServices(autoImportLegacyIdentity: Bool = false) {
        guard isRunning, !engineActive else { return }
        if !settingsStore.settings.enabled {
            settingsStore.updateSettings { $0.enabled = true }
        }
        engineActive = true
        engineReady = true
        consoleSessionActive = Self.readConsoleSessionActive()

        startLocalControlServer()
        settingsStore.startWatchingKarabinerDirectory()
        localEngine.startObservingInputSourceNotifications()
        reloadTriggersAndKarabiner()
        remoteCoordinator.syncTapRemoteHintSnapshot()

        udpEndpoint.start()
        sessionWatcher.start()
        refreshTailscaleAsync(probePaired: false)

        if AXIsProcessTrusted() {
            tapController.start()
        }

        setupSystemNotifications()
        startHIDHotplugMonitorIfNeeded()
        reconcileHIDRemapper()
        if autoImportLegacyIdentity {
            importLegacyTailIMEIdentity(fallbackToLoadOnFailure: true)
        } else {
            loadKeychainIdentityAsync(activateForPrompt: false)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        engineActive = false
        engineReady = false
        engineRunGeneration &+= 1
        tailscaleRefreshInFlight = false
        pendingTailscaleRefreshProbePaired = false
        pendingTailscaleRefreshCompletions.removeAll()

        tailscaleTimer?.invalidate()
        tailscaleTimer = nil
        healthTimer?.invalidate()
        healthTimer = nil
        removeSystemNotifications()
        stopHIDHotplugMonitor()

        settingsStore.stopWatchingKarabinerDirectory()
        localEngine.stopObservingInputSourceNotifications()
        remoteCoordinator.stop()
        tapController.stop()
        udpEndpoint.stop()
        sessionWatcher.stop()
        controlServer?.stop()
        controlServer = nil
        hidRemapper.restoreAll()
        hidRemapAppliedCount = 0
        hidRemapStatusMessage = ""
        cursorIndicator.hide()
        statusBarController.setVisible(false)

        if let decision = pendingPairDecisionHandler {
            pendingPairDecisionHandler = nil
            pendingPairRequest = nil
            decision(false)
        }

        hidTapActive = false
        sessionTapActive = false
        boundUDPAddresses = []
        isRecordingTrigger = false
        standaloneTailIMEConflict = false
        lastReconciledSuperKeyConflict = nil
        lastReconciledKarabinerRunning = nil
        updateClaimedRemoteMouseButtons([])
    }

    // MARK: - User Actions (Settings / Menu Panel)

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        settingsStore.updateSettings(mutate)
    }

    func toggleLocalLanguage() {
        handleLocalTrigger()
    }

    func togglePause() {
        isPaused.toggle()
        tapController.updateSnapshot { $0.paused = self.isPaused }
        remoteCoordinator.syncTapRemoteHintSnapshot()
        reconcileHIDRemapper()
        refreshPublishedState()
    }

    // MARK: - Remote Mac Action Bridge Rules

    func applyRemoteActionPreset(_ preset: RemoteActionPresetKind) {
        settingsStore.updateSettings { s in
            s.remoteActionsEnabled = true
            s.remoteActionRules = RemoteActionMatcher.mergingPreset(preset, into: s.remoteActionRules)
        }
    }

    func addOrUpdateRemoteActionRule(trigger: RemoteActionTrigger, action: RemoteBridgeAction) {
        guard trigger.isValid else { return }
        settingsStore.updateSettings { s in
            s.remoteActionsEnabled = true
            if let idx = s.remoteActionRules.firstIndex(where: { $0.trigger == trigger }) {
                s.remoteActionRules[idx].action = action
                s.remoteActionRules[idx].enabled = true
            } else {
                s.remoteActionRules.append(RemoteActionRule(trigger: trigger, action: action, enabled: true))
            }
        }
    }

    func toggleRemoteActionRule(id: UUID, enabled: Bool) {
        settingsStore.updateSettings { s in
            if let idx = s.remoteActionRules.firstIndex(where: { $0.id == id }) {
                s.remoteActionRules[idx].enabled = enabled
            }
        }
    }

    func removeRemoteActionRule(id: UUID) {
        settingsStore.updateSettings { s in
            s.remoteActionRules.removeAll { $0.id == id }
        }
    }

    func clearRemoteActionRules() {
        settingsStore.updateSettings { s in
            s.remoteActionRules.removeAll()
        }
    }

    func setRecordingTrigger(_ recording: Bool) {
        isRecordingTrigger = recording
        tapController.updateSnapshot { $0.isRecordingTrigger = recording }
    }

    func removeTrigger(id: String) {
        settingsStore.updateSettings { s in
            s.userTriggers.removeAll { $0.id == id }
        }
    }

    func selectPinnedPeer(_ peerID: String?) {
        settingsStore.updateSettings { $0.pinnedPeerID = peerID }
    }

    func refreshTailscale(probePaired: Bool = true) {
        refreshTailscaleAsync(probePaired: probePaired) { [weak self] msg in
            self?.statusBannerMessage = msg
        }
    }

    func initiatePairing(withIP ip: String) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TailscaleIPValidator.isTailscaleIP(trimmed) else {
            statusBannerMessage = "유효한 Tailscale IP(100.64.0.0/10 또는 fd7a:115c:a1e0::/48)가 아닙니다."
            return
        }
        guard identityPersistent else {
            statusBannerMessage = "키체인 신원 키가 잠겨 있습니다. 먼저 키체인 다시 읽기를 눌러 주세요."
            return
        }
        remoteCoordinator.initiatePairing(withPeerIP: trimmed, isReply: false)
        statusBannerMessage = "\(trimmed)에 페어링 요청을 전송했습니다. 상대 기기에서 6자리 SAS 코드를 확인하세요."
    }

    func exportPairingToken() -> String? {
        guard identityPersistent else {
            statusBannerMessage = "키체인 신원 키를 먼저 잠금 해제해야 합니다."
            return nil
        }
        let ip = remoteCoordinator.currentTailscaleSnapshot.selfNode?.ipv4
            ?? TailscaleDiscovery.discoverLocalTailscaleIPs().ipv4
        guard let token = identity.exportPairingToken(
            hostName: remoteCoordinator.hostDisplayName,
            tailscaleIP: ip,
            port: settingsStore.settings.udpPort
        ) else {
            statusBannerMessage = "페어링 토큰 생성에 실패했습니다."
            return nil
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(token, forType: .string)
        statusBannerMessage = "페어링 토큰을 클립보드에 복사했습니다."
        return token
    }

    func importPairingToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rec = remoteCoordinator.importPairingToken(trimmed) {
            statusBannerMessage = "'\(rec.name)' 기기를 신뢰 목록에 추가했습니다."
            refreshPublishedState()
        } else {
            statusBannerMessage = "유효하지 않은 TKP1 페어링 토큰입니다."
        }
    }

    func removeTrustedPeer(deviceID: String) {
        settingsStore.removeTrustedPeer(deviceID: deviceID)
    }

    func respondToPendingPair(approve: Bool) {
        guard let handler = pendingPairDecisionHandler else { return }
        pendingPairDecisionHandler = nil
        pendingPairRequest = nil
        handler(approve)
    }

    func retryKeychainUnlock() {
        loadKeychainIdentityAsync(activateForPrompt: true)
    }

    /// Explicit user-confirmed recovery when an older macOS Keychain ACL blocks silent reads:
    /// replaces the locked MacSuite Keychain item with a machine-bound `0600` local key so
    /// Tailscale remote IME sync immediately resumes without ever triggering Keychain prompts again.
    func resetToLocalIdentityKey() {
        guard !keychainLoading else { return }
        let isKo = L10n.shared.language == .ko
        let alert = NSAlert()
        alert.messageText = isKo
            ? "키체인 없이 새 로컬 신원 키로 복구할까요?"
            : "Recover with a Fresh Local Identity Key?"
        alert.informativeText = isKo
            ? "잠겨 있는 기존 MacSuite 키체인 항목 대신 이 Mac 전용 보안 파일(0600)에 새 신원 키를 생성합니다.\n\n기존에 페어링한 원격 기기와 한 번만 다시 페어링하면 되며, 이후 앱 업데이트 시 '키체인 접근 허용 필요' 오류가 다시 발생하지 않습니다."
            : "Creates a fresh Curve25519 identity key in a machine-bound owner-only (0600) local file instead of the locked macOS Keychain item.\n\nYou will only need to re-pair remote Tailscale peers once, and future updates will never prompt for Keychain access again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: isKo ? "새 로컬 키로 복구" : "Create Local Key")
        alert.addButton(withTitle: isKo ? "취소" : "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        keychainLoading = true
        refreshPublishedState()
        keychainQueue.async { [weak self] in
            let result = CryptoIdentity.resetToFreshLocalIdentity(service: CryptoIdentity.macSuiteKeychainService)
            DispatchQueue.main.async {
                guard let self else { return }
                self.keychainLoading = false
                switch result {
                case .loaded(let loaded), .created(let loaded):
                    self.identity = loaded
                    self.identityPersistent = true
                    self.keychainErrorStatus = nil
                    self.legacyIdentityMismatch = false
                    self.remoteCoordinator.updateIdentity(loaded, persistent: true)
                    self.refreshTailscaleAsync(probePaired: false)
                    self.statusBannerMessage = isKo
                        ? "새 로컬 신원 키를 생성했습니다 (\(loaded.deviceID.prefix(8))). 상대 기기와 한 번만 다시 페어링하면 키체인 팝업 없이 원격 한영 전환이 작동합니다."
                        : "Created a fresh local identity key (\(loaded.deviceID.prefix(8))). Re-pair your remote peers once to resume Tailscale sync without Keychain prompts."
                case .keychainLocked(let status), .saveFailed(let status):
                    self.identityPersistent = false
                    self.keychainErrorStatus = status
                    self.statusBannerMessage = isKo
                        ? "로컬 신원 키 저장에 실패했습니다 (OSStatus \(status))."
                        : "Failed to save local identity key (OSStatus \(status))."
                }
                self.refreshPublishedState()
            }
        }
    }

    /// Non-destructive copy of an existing standalone TailIME Keychain key into MacSuite
    /// (never mutates standalone TailIME's Keychain item). Protects active MacSuite-only
    /// pairings: automatic transition skips overwriting when peers already authenticated
    /// with MacSuite's current key, and manual clicks prompt before overwriting.
    func importLegacyTailIMEIdentity(fallbackToLoadOnFailure: Bool = false) {
        guard !keychainLoading else { return }

        if settingsStore.hasAnyVerifiedNonLegacyPeer {
            if fallbackToLoadOnFailure {
                // Never silently overwrite a MacSuite key already used by paired peers during auto-transition.
                loadKeychainIdentityAsync(activateForPrompt: false)
                statusBannerMessage = "현재 MacSuite 키로 이미 연결된 기기가 있어 기존 키 자동 가져오기를 건너뛰었습니다. 필요 시 설정에서 직접 가져오세요."
                refreshPublishedState()
                return
            }
            let alert = NSAlert()
            alert.messageText = "기존 TailIME 키로 덮어쓰시겠습니까?"
            alert.informativeText = "현재 MacSuite 키로 이미 연결된 기기가 있습니다. 기존 단독 TailIME 키를 가져오면 현재 MacSuite 키로 페어링된 기기는 재페어링이 필요합니다."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "기존 키 가져오기")
            alert.addButton(withTitle: "취소")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        keychainLoading = true
        NSApp.activate(ignoringOtherApps: true)
        keychainQueue.async { [weak self] in
            let result = CryptoIdentity.importLegacyTailIMEIdentity(overwriteExisting: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.keychainLoading = false
                switch result {
                case .loaded(let loaded), .created(let loaded):
                    self.identity = loaded
                    self.identityPersistent = true
                    self.keychainErrorStatus = nil
                    self.settingsStore.markLegacyIdentityImported()
                    self.legacyIdentityMismatch = false
                    self.remoteCoordinator.updateIdentity(loaded, persistent: true)
                    self.refreshTailscaleAsync(probePaired: false)
                    self.statusBannerMessage = "기존 TailIME 키체인 신원을 MacSuite로 가져왔습니다 (\(loaded.deviceID.prefix(8))). 상대 기기와 연결을 확인합니다."
                case .keychainLocked(let status):
                    self.keychainErrorStatus = status
                    self.statusBannerMessage = "기존 TailIME 키체인 접근이 거부되었습니다 (OSStatus \(status))."
                    if fallbackToLoadOnFailure {
                        self.loadKeychainIdentityAsync(activateForPrompt: false)
                    }
                case .saveFailed(let status):
                    if status == errSecItemNotFound {
                        self.statusBannerMessage = "기존 단독 TailIME 키체인 항목을 찾지 못했습니다."
                    } else {
                        self.statusBannerMessage = "키체인 가져오기 실패 (OSStatus \(status))."
                    }
                    if fallbackToLoadOnFailure {
                        self.loadKeychainIdentityAsync(activateForPrompt: false)
                    }
                }
                self.refreshPublishedState()
            }
        }
    }

    func wakeTextInputSwitcher() {
        localEngine.switcherWaker.checkAndWarmAsync(force: true)
        statusBannerMessage = "TextInputSwitcher 서비스를 재활성화했습니다."
    }

    /// Emergency manual keyboard restoration triggered explicitly by the user:
    /// asks for confirmation before clearing any F18/F19/F20 modifier remappings
    /// so custom user Hyper keys are never removed unexpectedly.
    func forceRestoreAllHIDMappings() {
        let isKo = L10n.shared.language == .ko
        let alert = NSAlert()
        alert.messageText = isKo ? "키보드 HID 리매핑을 복구할까요?" : "Restore Keyboard HID Mappings?"
        alert.informativeText = isKo
            ? "MacSuite/TailIME가 남긴 CapsLock·오른쪽 Command/Option/Control → F18~F20 물리 키보드 매핑을 제거하고 원래 키 동작을 복구합니다. (직접 설정한 다른 키 매핑은 유지됩니다.)"
            : "Removes physical keyboard mappings from CapsLock / Right Command / Right Option / Right Control to F18–F20 left behind by TailIME or MacSuite. Other custom mappings are preserved."
        alert.alertStyle = .informational
        alert.addButton(withTitle: isKo ? "지금 복구" : "Restore Now")
        alert.addButton(withTitle: isKo ? "취소" : "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if settingsStore.settings.optionalHIDRemapEnabled {
            settingsStore.updateSettings { $0.optionalHIDRemapEnabled = false }
        }
        let cleaned = hidRemapper.restoreAllAndPurgeOrphanedTailIMEMappings()
        localEngine.switcherWaker.checkAndWarmAsync(force: true)
        if cleaned > 0 {
            statusBannerMessage = "물리 키보드 \(cleaned)대의 잔여 HID 리매핑을 즉시 복구했습니다."
        } else {
            statusBannerMessage = "잔여 HID 리매핑이 없으며 TextInputSwitcher를 재확인했습니다. (Karabiner-Elements를 사용 중이라면 Karabiner 설정도 함께 확인해 주세요.)"
        }
        refreshPublishedState()
    }

    func setDiagnosticsLive(_ visible: Bool) {
        tapController.updateSnapshot { $0.diagnosticsMonitorOpen = visible }
    }

    /// Gracefully terminates any running standalone `TailIME.app` so MacSuite's
    /// built-in engine takes over immediately without needing a separate app.
    func adoptFromStandaloneTailIME() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let standaloneApps = NSWorkspace.shared.runningApplications.filter { app in
            app.processIdentifier != myPID
                && ((app.bundleIdentifier?.lowercased() == "com.tailime.app")
                    || (app.localizedName?.lowercased() == "tailime"))
        }
        pendingAutoImportLegacyIdentity = settingsStore.hasLegacyIdentityMismatch
        for app in standaloneApps {
            _ = app.terminate()
        }
        statusBannerMessage = standaloneApps.isEmpty
            ? "단독 TailIME 프로세스를 확인하고 내장 엔진을 시작합니다."
            : "단독 TailIME 종료를 요청했습니다. 곧 MacSuite 내장 엔진으로 자동 전환됩니다."

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.isRunning else { return }
            if self.standaloneTailIMEConflict && !tailime_mach_service_exists(LocalControlServer.portName) {
                self.standaloneTailIMEConflict = false
                let shouldImportLegacy = self.pendingAutoImportLegacyIdentity || self.settingsStore.hasLegacyIdentityMismatch
                self.pendingAutoImportLegacyIdentity = false
                self.statusBannerMessage = shouldImportLegacy
                    ? "MacSuite 내장 TailIME 엔진으로 전환하고 기존 TailIME 키를 가져오는 중입니다."
                    : "MacSuite 내장 TailIME 엔진으로 전환 완료했습니다."
                self.startEngineServices(autoImportLegacyIdentity: shouldImportLegacy)
                self.refreshPublishedState()
            }
        }
    }

    func addOrUpdateAppRule(bundleID: String, appName: String, targetLanguage: InputLanguage) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, targetLanguage == .korean || targetLanguage == .english else { return }
        let display = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = display.isEmpty ? trimmed : display
        settingsStore.updateSettings { s in
            if let idx = s.appAutoSwitchRules.firstIndex(where: { $0.bundleIdentifier.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                s.appAutoSwitchRules[idx].targetLanguage = targetLanguage
                s.appAutoSwitchRules[idx].appName = finalName
            } else {
                s.appAutoSwitchRules.append(AppAutoSwitchRule(bundleIdentifier: trimmed, appName: finalName, targetLanguage: targetLanguage))
            }
        }
    }

    func removeAppRule(bundleID: String) {
        settingsStore.updateSettings { s in
            s.appAutoSwitchRules.removeAll { $0.bundleIdentifier.caseInsensitiveCompare(bundleID) == .orderedSame }
        }
    }

    func resetDefaultAppRules() {
        settingsStore.updateSettings { s in
            s.appAutoSwitchRules = AppAutoSwitchRule.defaults
        }
    }

    func runningSelectableApps() -> [(bundleID: String, name: String)] {
        let ownBundle = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        var seen = Set<String>()
        var result: [(String, String)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, !bid.isEmpty else { continue }
            let lower = bid.lowercased()
            guard lower != ownBundle, seen.insert(lower).inserted else { continue }
            result.append((bid, app.localizedName ?? bid))
        }
        return result.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    // MARK: - Wiring

    private func wireEverything() {
        settingsStore.onSettingsChanged = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.udpEndpoint.updatePort(self.settingsStore.settings.udpPort)
                self.reloadTriggersAndKarabiner()
                self.remoteCoordinator.syncTapRemoteHintSnapshot()
                self.reconcileHIDRemapper()
                self.sessionWatcher.refreshNow(reattachAX: false)
                self.refreshPublishedState()
            }
        }

        settingsStore.onTrustedPeersChanged = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.remoteCoordinator.syncKeysToEndpoint()
                self.refreshPublishedState()
            }
        }

        settingsStore.onKarabinerConfigChanged = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.reloadTriggersAndKarabiner()
                self.refreshPublishedState()
            }
        }

        localEngine.onWillPerformTransientHeal = { [weak self] targetBundleID in
            guard let self else { return false }
            // Synchronously extend BOTH HID & Session HoldGates past the ~94ms heal/settle window
            // (with discard-on-timeout) BEFORE activating the invisible offscreen NSTextView.
            // If arming fails or times out, abort the heal instead of opening an unguarded window!
            guard let gens = self.tapController.armHoldGatesForTransientHeal(maxDuration: 0.220) else {
                return false
            }
            self.suppressAutoSwitchBundleID = targetBundleID.lowercased()
            self.suppressAutoSwitchUntil = ProcessInfo.processInfo.systemUptime + 0.85
            self.transientHealHIDHoldGen = gens.hidGen
            self.transientHealSessionHoldGen = gens.sessionGen
            return true
        }

        localEngine.onDidFinishTransientHeal = { [weak self] discardBuffered in
            guard let self else { return }
            let reason: HoldGate<CGEvent>.FlushReason = discardBuffered ? .focusChanged : .completed
            if self.transientHealHIDHoldGen != 0 {
                let gen = self.transientHealHIDHoldGen
                self.transientHealHIDHoldGen = 0
                self.tapController.flushHoldGateAsync(reason: reason, expectedGeneration: gen, discard: discardBuffered)
            }
            if self.transientHealSessionHoldGen != 0 {
                let sgen = self.transientHealSessionHoldGen
                self.transientHealSessionHoldGen = 0
                self.tapController.flushSessionHoldGateAsync(reason: reason, expectedGeneration: sgen, discard: discardBuffered)
            }
        }

        localEngine.shouldAllowTransientHeal = { [weak self] in
            guard let self else { return false }
            return !self.sessionWatcher.currentContext.hasActiveRemoteSession
        }

        localEngine.onInputSourceChanged = { [weak self] info in
            guard let self, self.isRunning else { return }
            self.tapController.updateSnapshot { $0.localIsKorean = (info.language == .korean) }
            if self.currentLocalHoldGen != 0 {
                let gen = self.currentLocalHoldGen
                self.currentLocalHoldGen = 0
                self.tapController.flushHoldGateAsync(reason: .completed, expectedGeneration: gen)
            }
            if self.currentSessionHoldGen != 0 {
                let sgen = self.currentSessionHoldGen
                self.currentSessionHoldGen = 0
                self.tapController.flushSessionHoldGateAsync(reason: .completed, expectedGeneration: sgen)
            }
            if let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased(),
               !frontBundle.isEmpty,
               info.language == .korean || info.language == .english {
                self.rememberedLanguageByBundle[frontBundle] = info.language
            }
            if self.settingsStore.settings.showCursorIndicator,
               self.engineActive,
               !self.isPaused,
               !self.sessionWatcher.currentContext.hasActiveRemoteSession,
               (info.language == .korean || info.language == .english),
               info.language != self.lastShownIndicatorLanguage {
                self.lastShownIndicatorLanguage = info.language
                self.cursorIndicator.show(language: info.language)
            }
            self.remoteCoordinator.handleLocalSourceChangedWhileRemoteFocused(info)
            self.remoteCoordinator.broadcastLocalStateChange(info)
            self.refreshPublishedState()
        }

        tapController.onTapStatusChanged = { [weak self] hidOK, sessOK in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.hidTapActive != hidOK { self.hidTapActive = hidOK }
                if self.sessionTapActive != sessOK { self.sessionTapActive = sessOK }
                self.remoteCoordinator.syncTapRemoteHintSnapshot()
                self.refreshPublishedState()
            }
        }

        tapController.onLocalTriggerFired = { [weak self] spec, _, holdGen, fromSessionTap in
            DispatchQueue.main.async {
                self?.handleLocalTrigger(spec: spec, holdGen: holdGen, fromSessionTap: fromSessionTap)
            }
        }

        tapController.onRemoteTriggerFired = { [weak self] spec, isOwned, context, holdGen, injectedCarrier in
            DispatchQueue.main.async {
                self?.remoteCoordinator.handleRemoteTrigger(
                    spec: spec,
                    isOwned: isOwned,
                    context: context,
                    holdGen: holdGen,
                    alreadyInjectedCarrierKeyCode: injectedCarrier
                )
            }
        }

        tapController.onRemoteActionTriggered = { [weak self] rule, context in
            DispatchQueue.main.async {
                self?.remoteCoordinator.handleRemoteActionTrigger(rule: rule, context: context)
            }
        }

        tapController.onEscapeToEnglish = { [weak self] in
            DispatchQueue.main.async {
                self?.localEngine.switchTo(language: .english, allowHotkeyPulse: true)
            }
        }

        tapController.onRecordedTrigger = { [weak self] spec in
            DispatchQueue.main.async {
                guard let self else { return }
                self.setRecordingTrigger(false)
                self.settingsStore.updateSettings { s in
                    if !s.userTriggers.contains(where: { $0.id == spec.id }) {
                        s.userTriggers.append(spec)
                    }
                }
            }
        }

        tapController.onDiagnosticEvent = { [weak self] line in
            DispatchQueue.main.async {
                guard let self else { return }
                self.diagnosticLog.append(line)
                if self.diagnosticLog.count > 40 {
                    self.diagnosticLog.removeFirst(self.diagnosticLog.count - 40)
                }
            }
        }

        sessionWatcher.onContextChanged = { [weak self] context in
            guard let self, self.isRunning else { return }
            self.tapController.updateSnapshot { $0.remoteContext = context }
            self.remoteCoordinator.handleRemoteContextChanged(context)
            self.refreshPublishedState()
        }

        udpEndpoint.onBindStatusChanged = { [weak self] addrs in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.boundUDPAddresses != addrs { self.boundUDPAddresses = addrs }
                self.refreshPublishedState()
            }
        }

        remoteCoordinator.onStateUpdated = { [weak self] in
            self?.refreshPublishedState()
        }

        remoteCoordinator.onIncomingPairConfirmation = { [weak self] peerName, srcIP, sas, decision in
            DispatchQueue.main.async {
                guard let self, self.engineActive else { decision(false); return }
                let now = Date()
                // Global rate limit against unpaired tailnet prompt flooding before surfacing Settings.
                if self.pendingPairRequest != nil || now.timeIntervalSince(self.lastIncomingPairPromptAt) < 30 {
                    decision(false)
                    return
                }
                self.lastIncomingPairPromptAt = now
                self.pendingPairDecisionHandler = decision
                self.pendingPairRequest = TailIMEPendingPairRequest(peerName: peerName, sourceIP: srcIP, sasCode: sas)
                self.statusBannerMessage = "\(peerName) (\(srcIP))에서 페어링 요청이 도착했습니다. SAS 코드(\(sas)) 확인 후 승인하세요."
                if let delegate = NSApp.delegate as? AppDelegate {
                    delegate.openSettings(to: FeatureSettingsDestination(.tailIME))
                }
                NSApp.activate(ignoringOtherApps: true)
            }
        }

        remoteCoordinator.onRemoteSwitchedHUD = { [weak self] host, lang, rtt, isFallback in
            self?.hudController.showRemoteSwitch(hostName: host, language: lang, rttMs: rtt, isFallback: isFallback)
        }

        remoteCoordinator.onRemoteSwitchFailedHUD = { [weak self] host, detail in
            self?.hudController.showRemoteFailure(hostName: host, detail: detail)
        }

        remoteCoordinator.onRemoteActionHUD = { [weak self] host, action, rtt, ok, detail in
            self?.hudController.showRemoteAction(
                hostName: host,
                action: action,
                rttMs: rtt,
                ok: ok,
                failureDetail: detail
            )
        }

        remoteCoordinator.onRemoteActionClaimStateChanged = { [weak self] claimedButtons in
            self?.updateClaimedRemoteMouseButtons(claimedButtons)
        }

        remoteCoordinator.onExecuteIncomingRemoteAction = { [weak self] action in
            guard let self, self.isRunning, self.engineActive else {
                return .executionFailed
            }
            return Self.executeIncomingRemoteAction(action)
        }

        // Optional status bar badge callbacks
        statusBarController.onToggleLocalLanguage = { [weak self] in self?.handleLocalTrigger() }
        statusBarController.onTogglePause = { [weak self] in self?.togglePause() }
        statusBarController.onSelectPinnedPeer = { [weak self] id in self?.selectPinnedPeer(id) }
        statusBarController.onOpenSettings = { _ in
            if let delegate = NSApp.delegate as? AppDelegate {
                delegate.openSettings(to: FeatureSettingsDestination(.tailIME))
            }
        }
        statusBarController.onRequestAccessibility = {
            Permissions.shared.openAccessibilitySettings()
        }
        statusBarController.onRetryKeychain = { [weak self] in self?.retryKeychainUnlock() }
        statusBarController.onRefreshTailscale = { [weak self] in self?.refreshTailscale(probePaired: true) }
        statusBarController.onQuit = { [weak self] in
            // Disable/pause TailIME rather than terminating MacSuite!
            UserDefaults.standard.set(false, forKey: DefaultsKey.tailIMEEnabled)
            self?.syncWithPreferences()
        }
    }

    // MARK: - Local Fast Switch

    private func handleLocalTrigger(spec: TriggerSpec? = nil, holdGen: UInt64 = 0, fromSessionTap: Bool = false) {
        let s = settingsStore.settings
        let capturedLocalGen: UInt64 = (!fromSessionTap && holdGen != 0) ? holdGen : 0
        let capturedSessionGen: UInt64 = (fromSessionTap && holdGen != 0) ? holdGen : 0
        if holdGen != 0 {
            if fromSessionTap {
                if currentSessionHoldGen != 0 && currentSessionHoldGen != holdGen {
                    tapController.flushSessionHoldGateAsync(reason: .completed, expectedGeneration: currentSessionHoldGen)
                }
                currentSessionHoldGen = holdGen
            } else {
                if currentLocalHoldGen != 0 && currentLocalHoldGen != holdGen {
                    tapController.flushHoldGateAsync(reason: .completed, expectedGeneration: currentLocalHoldGen)
                }
                currentLocalHoldGen = holdGen
            }
        }

        let finishHold: (InputSourceInfo?) -> Void = { [weak self] info in
            guard let self else { return }
            if capturedLocalGen != 0 {
                if self.currentLocalHoldGen == capturedLocalGen {
                    self.currentLocalHoldGen = 0
                }
                self.tapController.flushHoldGateAsync(reason: .completed, expectedGeneration: capturedLocalGen)
            } else if capturedSessionGen == 0 && self.currentLocalHoldGen != 0 {
                let gen = self.currentLocalHoldGen
                self.currentLocalHoldGen = 0
                self.tapController.flushHoldGateAsync(reason: .completed, expectedGeneration: gen)
            }
            if capturedSessionGen != 0 {
                if self.currentSessionHoldGen == capturedSessionGen {
                    self.currentSessionHoldGen = 0
                }
                self.tapController.flushSessionHoldGateAsync(reason: .completed, expectedGeneration: capturedSessionGen)
            } else if capturedLocalGen == 0 && self.currentSessionHoldGen != 0 {
                let sgen = self.currentSessionHoldGen
                self.currentSessionHoldGen = 0
                self.tapController.flushSessionHoldGateAsync(reason: .completed, expectedGeneration: sgen)
            }
            if let info, self.settingsStore.settings.showLocalHUD {
                self.hudController.showLocalSwitch(language: info.language)
            }
        }

        if spec?.origin == .systemHotkey && localEngine.enabledKeyboardSources().count > 2 {
            localEngine.pulseNativePreviousSource(completion: finishHold)
            return
        }

        let targetLang = localEngine.toggleKoreanEnglish(allowHotkeyPulse: true, completion: finishHold)
        if s.showCursorIndicator && (targetLang == .korean || targetLang == .english) {
            lastShownIndicatorLanguage = targetLang
            cursorIndicator.show(language: targetLang)
        }
        if s.showLocalHUD {
            hudController.showLocalSwitch(language: targetLang)
        }
    }

    // MARK: - Reload & Health Checks

    private func reloadTriggersAndKarabiner() {
        let s = settingsStore.settings
        let hotkeys = localEngine.reloadSystemHotkeys()
        karabinerDiscovery = KarabinerConfigParser.loadDefault()

        activeTriggers = TriggerResolver.resolveActiveTriggers(
            settings: s,
            systemHotkeys: hotkeys,
            karabiner: karabinerDiscovery,
            hidRemapActive: hidRemapAppliedCount > 0
        )
        let safeCarrier = TriggerResolver.safeCarrierPair(
            preferred: s.carrierPair,
            avoidingTriggers: activeTriggers,
            systemHotkeys: hotkeys
        )
        let isKo = (localEngine.currentInputSource()?.language == .korean)

        tapController.updateSnapshot { snap in
            snap.enabled = s.enabled
            snap.paused = self.isPaused
            snap.activeTriggers = self.activeTriggers
            snap.carrierPair = safeCarrier
            snap.localIsKorean = isKo
            snap.localHoldGateEnabled = s.localHoldGateEnabled
            snap.swapBackquoteInKorean = s.swapBackquoteInKorean
            snap.escapeToEnglish = s.escapeToEnglish
        }
        remoteCoordinator.syncTapRemoteHintSnapshot()
    }

    private static func readConsoleSessionActive() -> Bool {
        if let dict = CGSessionCopyCurrentDictionary() as? [String: Any],
           let val = dict[kCGSessionOnConsoleKey as String] as? Bool {
            return val
        }
        return true
    }

    private func reconcileHIDRemapper() {
        let s = settingsStore.settings
        let conflict = AppFeature.superKey.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.superKeyEnabled)
        let karabinerNow = HIDRemapper.isKarabinerRunning()
        if superKeyConflict != conflict { superKeyConflict = conflict }
        if karabinerRunning != karabinerNow { karabinerRunning = karabinerNow }
        lastReconciledSuperKeyConflict = conflict
        lastReconciledKarabinerRunning = karabinerNow
        let wantsRemap = isRunning
            && engineActive
            && consoleSessionActive
            && !standaloneTailIMEConflict
            && s.enabled
            && !isPaused
            && s.optionalHIDRemapEnabled
            && !conflict
        let prevHIDActive = (hidRemapAppliedCount > 0)
        let status = hidRemapper.reconcile(
            enabled: wantsRemap,
            sourceUsage: s.optionalHIDSourceUsage,
            targetKeyCode: s.optionalHIDTargetKeyCode
        )
        if hidRemapAppliedCount != status.appliedCount { hidRemapAppliedCount = status.appliedCount }
        if hidRemapStatusMessage != status.message { hidRemapStatusMessage = status.message }
        if (hidRemapAppliedCount > 0) != prevHIDActive {
            reloadTriggersAndKarabiner()
        }
    }

    private func scheduleHIDReconcileRetries() {
        guard settingsStore.settings.optionalHIDRemapEnabled else { return }
        hidReconcileFirstWork?.cancel()
        hidReconcileFollowupWork?.cancel()
        let first = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.engineActive else { return }
            self.reconcileHIDRemapper()
        }
        let second = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.engineActive else { return }
            self.reconcileHIDRemapper()
        }
        hidReconcileFirstWork = first
        hidReconcileFollowupWork = second
        // Bluetooth Magic Keyboards and external USB keyboards often finish attaching 1.5-2.4s after wake/connect.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: first)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: second)
    }

    private static func drainIOIterator(_ iterator: io_iterator_t) {
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            IOObjectRelease(service)
        }
    }

    private func startHIDHotplugMonitorIfNeeded() {
        guard hidNotifyPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let onChange: IOServiceMatchingCallback = { refcon, iterator in
            TailIMEService.drainIOIterator(iterator)
            guard let refcon else { return }
            let svc = Unmanaged<TailIMEService>.fromOpaque(refcon).takeUnretainedValue()
            svc.scheduleHIDReconcileRetries()
        }

        var addedIter: io_iterator_t = 0
        if let matchAdd = IOServiceMatching("IOHIDEventService"),
           IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matchAdd, onChange, ctx, &addedIter) == KERN_SUCCESS {
            Self.drainIOIterator(addedIter)
            hidAddedIterator = addedIter
        }

        var removedIter: io_iterator_t = 0
        if let matchRem = IOServiceMatching("IOHIDEventService"),
           IOServiceAddMatchingNotification(port, kIOTerminatedNotification, matchRem, onChange, ctx, &removedIter) == KERN_SUCCESS {
            Self.drainIOIterator(removedIter)
            hidRemovedIterator = removedIter
        }

        hidNotifyPort = port
    }

    private func stopHIDHotplugMonitor() {
        hidReconcileFirstWork?.cancel()
        hidReconcileFirstWork = nil
        hidReconcileFollowupWork?.cancel()
        hidReconcileFollowupWork = nil
        if hidAddedIterator != 0 {
            IOObjectRelease(hidAddedIterator)
            hidAddedIterator = 0
        }
        if hidRemovedIterator != 0 {
            IOObjectRelease(hidRemovedIterator)
            hidRemovedIterator = 0
        }
        if let port = hidNotifyPort {
            IONotificationPortDestroy(port)
            hidNotifyPort = nil
        }
    }

    private func refreshTailscaleAsync(probePaired: Bool, onComplete: ((String) -> Void)? = nil) {
        if let onComplete {
            pendingTailscaleRefreshCompletions.append(onComplete)
        }
        if probePaired {
            pendingTailscaleRefreshProbePaired = true
        }
        guard !tailscaleRefreshInFlight else { return }
        tailscaleRefreshInFlight = true
        let gen = engineRunGeneration
        let trusted = settingsStore.trustedPeers
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let cliSnap = TailscaleDiscovery.fetchStatusSync()
            let localIPs = TailscaleDiscovery.discoverLocalTailscaleIPs()
            let enriched = TailscaleDiscovery.enrichSnapshot(
                cliSnap,
                localIPs: localIPs,
                trustedPeers: trusted
            )
            DispatchQueue.main.async {
                guard let self, self.engineRunGeneration == gen else { return }
                self.tailscaleRefreshInFlight = false
                let shouldProbe = self.pendingTailscaleRefreshProbePaired
                let completions = self.pendingTailscaleRefreshCompletions
                self.pendingTailscaleRefreshProbePaired = false
                self.pendingTailscaleRefreshCompletions.removeAll()
                guard self.isRunning else { return }

                self.remoteCoordinator.updateTailscaleSnapshot(enriched)
                if shouldProbe {
                    self.remoteCoordinator.probeAllPairedMacPeers()
                }
                self.sessionWatcher.refreshNow(reattachAX: false)
                self.refreshPublishedState()

                if !completions.isEmpty {
                    let desktopCount = enriched.desktopPeers.count
                    let message: String
                    if cliSnap != nil {
                        message = "Tailscale 기기 \(desktopCount)대 감지 완료"
                    } else if let selfV4 = enriched.selfNode?.ipv4 {
                        message = "Tailscale utun IP(\(selfV4)) 자동 바인딩 완료 (직접 IP 또는 토큰으로 연결 가능)"
                    } else {
                        message = "Tailscale 네트워크(utun)가 감지되지 않았습니다."
                    }
                    for callback in completions {
                        callback(message)
                    }
                }
            }
        }
    }

    private func setupSystemNotifications() {
        removeSystemNotifications()
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, self.isRunning, self.engineActive, !self.isPaused, !self.standaloneTailIMEConflict else { return }
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return }
                self.handleFrontmostAppActivated(bundleID: bundleID)
            },
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isRunning else { return }
                self.localEngine.switcherWaker.checkAndWarmAsync(force: true)
                self.refreshTailscaleAsync(probePaired: true)
                self.scheduleHIDReconcileRetries()
            },
            nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.tapController.flushHoldGateAsync(reason: .systemSleep, discard: false)
                self?.tapController.flushSessionHoldGateAsync(reason: .systemSleep, discard: false)
            },
            nc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.consoleSessionActive = false
                self.tapController.flushHoldGateAsync(reason: .systemSleep, discard: false)
                self.tapController.flushSessionHoldGateAsync(reason: .systemSleep, discard: false)
                self.udpEndpoint.setConsoleSessionActive(false)
                self.reconcileHIDRemapper()
            },
            nc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isRunning else { return }
                self.consoleSessionActive = true
                self.udpEndpoint.setConsoleSessionActive(true)
                self.localEngine.switcherWaker.checkAndWarmAsync(force: true)
                self.scheduleHIDReconcileRetries()
            },
        ]
    }

    private func removeSystemNotifications() {
        let nc = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { nc.removeObserver(obs) }
        workspaceObservers.removeAll()
    }

    private func handleFrontmostAppActivated(bundleID: String) {
        let lower = bundleID.lowercased()
        let now = ProcessInfo.processInfo.systemUptime
        let ownBundle = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        // Ignore the brief offscreen focus bounce from TransientIMEHealer so AppAutoSwitch
        // and per-app language memory never revert a freshly healed Korean layout!
        if now < suppressAutoSwitchUntil {
            if lower == ownBundle || lower == suppressAutoSwitchBundleID {
                return
            }
            // User switched to a 3rd app: clear suppression immediately so a subsequent
            // return to the original app is processed normally by AppAutoSwitch.
            suppressAutoSwitchUntil = 0
            suppressAutoSwitchBundleID = ""
        }
        let prevBundle = lastActiveBundleID
        lastActiveBundleID = lower
        // Save previous app's language before switching if remember-per-app is enabled.
        if !prevBundle.isEmpty,
           prevBundle != lower,
           let prevLang = localEngine.currentInputSource()?.language,
           prevLang == .korean || prevLang == .english {
            rememberedLanguageByBundle[prevBundle] = prevLang
        }

        guard !IsSecureEventInputEnabled(),
              !sessionWatcher.currentContext.hasActiveRemoteSession else { return }

        let s = settingsStore.settings
        guard s.enabled else { return }
        guard let target = AppAutoSwitchResolver.targetLanguage(
            forBundleID: bundleID,
            settings: s,
            rememberedByBundle: rememberedLanguageByBundle
        ) else { return }

        let currentLang = localEngine.currentInputSource()?.language
        guard currentLang != target else { return }
        lastAutoSwitchBundleID = lower
        localEngine.switchTo(language: target, allowHotkeyPulse: true)
        if s.showCursorIndicator {
            lastShownIndicatorLanguage = target
            cursorIndicator.show(language: target)
        }
    }

    private func startTimers() {
        let tsTimer = Timer(timeInterval: 30.0, repeats: true) { [weak self] _ in
            self?.refreshTailscaleAsync(probePaired: false)
        }
        tsTimer.tolerance = 5.0
        RunLoop.main.add(tsTimer, forMode: .common)
        tailscaleTimer = tsTimer

        let hTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.runHealthCheck()
        }
        hTimer.tolerance = 0.5
        RunLoop.main.add(hTimer, forMode: .common)
        healthTimer = hTimer
    }

    private func runHealthCheck() {
        guard isRunning else { return }

        // If standalone TailIME.app exited, automatically claim control and start MacSuite's engine.
        if standaloneTailIMEConflict {
            if !tailime_mach_service_exists(LocalControlServer.portName) {
                standaloneTailIMEConflict = false
                let shouldImportLegacy = pendingAutoImportLegacyIdentity
                pendingAutoImportLegacyIdentity = false
                startEngineServices(autoImportLegacyIdentity: shouldImportLegacy)
                refreshPublishedState()
            }
            return
        }

        let trusted = AXIsProcessTrusted()
        if trusted && !hidTapActive && engineActive {
            tapController.restartIfNeeded()
        }
        if showMenuBarBadge {
            let onScreen = statusBarController.isOnScreen
            if menuBarBadgeOnScreen != onScreen {
                menuBarBadgeOnScreen = onScreen
            }
        } else if !menuBarBadgeOnScreen {
            menuBarBadgeOnScreen = true
        }

        // Keep Super Key conflict guard live on main thread (fast UserDefaults check), and check
        // Karabiner process + system input-source shortcuts off-main so `tailime_find_pids_matching_path`
        // never stalls the main thread during fast typing.
        let nowSuperKeyConflict = AppFeature.superKey.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.superKeyEnabled)
        if lastReconciledSuperKeyConflict != nowSuperKeyConflict {
            reconcileHIDRemapper()
            reloadTriggersAndKarabiner()
            refreshPublishedState()
        }

        // Periodically (~6s for shortcuts/Karabiner config, ~2s for Karabiner process state) refresh off-main.
        healthTickCount &+= 1
        let shouldPollConfig = (healthTickCount % 3 == 0)
        if !triggerPollInFlight {
            triggerPollInFlight = true
            let prevHotkeys = localEngine.currentHotkeys
            let prevKarabiner = karabinerDiscovery
            let prevKarabinerRunning = lastReconciledKarabinerRunning
            let newlyWatched = shouldPollConfig ? settingsStore.ensureKarabinerDirectoryWatcherStarted() : false
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let nowKarabinerRunning = HIDRemapper.isKarabinerRunning()
                let latestHotkeys = shouldPollConfig ? SymbolicHotkeysParser.readSystem() : prevHotkeys
                let latestKarabiner = shouldPollConfig ? KarabinerConfigParser.loadDefault() : prevKarabiner
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.triggerPollInFlight = false
                    guard self.isRunning, self.engineActive else { return }
                    let karabinerStateChanged = (prevKarabinerRunning != nowKarabinerRunning)
                    let configChanged = shouldPollConfig && (newlyWatched || latestHotkeys != prevHotkeys || latestKarabiner != prevKarabiner)
                    if karabinerStateChanged {
                        self.reconcileHIDRemapper()
                    }
                    if karabinerStateChanged || configChanged {
                        self.reloadTriggersAndKarabiner()
                        self.refreshPublishedState()
                    }
                }
            }
        }

        let onConsole = Self.readConsoleSessionActive()
        if consoleSessionActive != onConsole {
            consoleSessionActive = onConsole
            reconcileHIDRemapper()
        }
        udpEndpoint.setConsoleSessionActive(onConsole)

        let secureOn = IsSecureEventInputEnabled()
        let prevSecure = secureInputAppName
        let nextSecure: String?
        if secureOn {
            tapController.flushHoldGateAsync(reason: .secureInput, discard: false)
            tapController.flushSessionHoldGateAsync(reason: .secureInput, discard: false)
            let pid = tailime_secure_input_pid()
            if pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
                nextSecure = app.localizedName ?? "PID \(pid)"
            } else {
                nextSecure = "시스템 암호 입력"
            }
        } else {
            nextSecure = nil
        }

        // Guard @Published assignment against no-op `nil = nil` writes, which otherwise
        // emit `objectWillChange` every 2 seconds and force SwiftUI re-layout passes.
        if prevSecure != nextSecure {
            secureInputAppName = nextSecure
        }
        if prevSecure != nextSecure || accessibilityGranted != trusted {
            refreshPublishedState()
        }
    }

    private func loadKeychainIdentityAsync(activateForPrompt: Bool) {
        guard !keychainLoading else {
            if activateForPrompt { NSApp.activate(ignoringOtherApps: true) }
            return
        }
        keychainLoading = true
        if activateForPrompt { NSApp.activate(ignoringOtherApps: true) }
        refreshPublishedState()

        keychainQueue.async { [weak self] in
            let result = CryptoIdentity.loadOrCreateMacSuiteIdentity(service: CryptoIdentity.macSuiteKeychainService)
            DispatchQueue.main.async {
                guard let self else { return }
                self.keychainLoading = false
                switch result {
                case .loaded(let loaded), .created(let loaded):
                    self.identity = loaded
                    self.identityPersistent = true
                    self.keychainErrorStatus = nil
                    self.remoteCoordinator.updateIdentity(loaded, persistent: true)
                    if activateForPrompt {
                        self.statusBannerMessage = L10n.shared.language == .ko
                            ? "신원 키 잠금을 해제하고 로컬 보안 파일로 이전했습니다 (\(loaded.deviceID.prefix(8))). 이후 업데이트 시 키체인 팝업이 다시 뜨지 않습니다."
                            : "Unlocked and migrated your identity key to local storage (\(loaded.deviceID.prefix(8))). Future updates will not prompt for Keychain."
                    }
                case .keychainLocked(let status), .saveFailed(let status):
                    self.identityPersistent = false
                    self.keychainErrorStatus = status
                    self.remoteCoordinator.updateIdentity(self.identity, persistent: false)
                    if activateForPrompt {
                        self.statusBannerMessage = L10n.shared.language == .ko
                            ? "키체인 접근이 거부되었습니다 (OSStatus \(status)). '키체인 없이 새 로컬 키로 즉시 복구'를 누르면 바로 원격 전환을 사용할 수 있습니다."
                            : "Keychain access was denied (OSStatus \(status)). Click 'Recover with Fresh Local Key' to resume remote sync immediately."
                    }
                }
                self.refreshPublishedState()
            }
        }
    }

    // MARK: - Local CLI IPC Server (`tailime-ctl` 100% compatible)

    private func startLocalControlServer() {
        controlServer?.stop()
        let server = LocalControlServer { [weak self] req in
            guard let self, self.isRunning else { return ["ok": false, "error": "tailime disabled"] }
            let cmd = (req["cmd"] as? String) ?? ""
            switch cmd {
            case "status":
                let cur = self.localEngine.currentInputSource()
                let ctx = self.sessionWatcher.currentContext
                let tapSnap = self.tapController.currentSnapshot()
                let conflicts = self.detectConflictingIMEApps()
                return [
                    "ok": true,
                    "version": "1.1.0-macsuite",
                    "enabled": self.settingsStore.settings.enabled,
                    "paused": self.isPaused,
                    "accessibility": AXIsProcessTrusted(),
                    "hidTap": self.hidTapActive,
                    "sessionTap": self.sessionTapActive,
                    "identityPersistent": self.identityPersistent,
                    "keychainLoading": self.keychainLoading,
                    "keychainError": self.keychainErrorStatus.map(Int.init) ?? 0,
                    "localSource": cur?.id ?? "",
                    "localLayout": self.localEngine.currentKeyboardLayoutID() ?? "",
                    "zombieKorean": self.localEngine.isCurrentSourceZombieKorean,
                    "localLang": cur?.language.rawValue ?? "unknown",
                    "triggers": self.activeTriggers.map(\.label),
                    "boundUDP": self.boundUDPAddresses,
                    "remoteFocused": ctx.hasActiveRemoteSession,
                    "remotePeer": ctx.resolvedPeer?.hostName ?? "",
                    "remoteBundle": ctx.bundleID,
                    "remoteResolution": ctx.resolutionSource,
                    "remoteIsLobby": ctx.isLobbyWindow,
                    "remoteCandidateIPs": ctx.candidatePeerIPs,
                    "hasActivePairedController": tapSnap.hasActivePairedController,
                    "remoteActionsEnabled": self.settingsStore.settings.remoteActionsEnabled,
                    "allowIncomingRemoteActions": self.settingsStore.settings.allowIncomingRemoteActions,
                    "allowIncomingRemoteShortcuts": self.settingsStore.settings.allowIncomingRemoteShortcuts,
                    "remoteActionRuleCount": self.settingsStore.settings.remoteActionRules.filter(\.enabled).count,
                    "conflictingApps": conflicts,
                    "trustedPeerCount": self.settingsStore.trustedPeers.count,
                ]
            case "toggle":
                self.handleLocalTrigger()
                return ["ok": true]
            case "set":
                guard let langStr = req["lang"] as? String,
                      let lang = InputLanguage(rawValue: langStr) else {
                    return ["ok": false, "error": "lang must be 'ko' or 'en'"]
                }
                self.localEngine.switchTo(language: lang, allowHotkeyPulse: true)
                return ["ok": true, "target": lang.rawValue]
            case "pause":
                self.isPaused = true
                self.tapController.updateSnapshot { $0.paused = true }
                self.remoteCoordinator.syncTapRemoteHintSnapshot()
                self.reconcileHIDRemapper()
                self.refreshPublishedState()
                return ["ok": true, "paused": true]
            case "resume":
                self.isPaused = false
                self.tapController.updateSnapshot { $0.paused = false }
                self.remoteCoordinator.syncTapRemoteHintSnapshot()
                self.reconcileHIDRemapper()
                self.refreshPublishedState()
                return ["ok": true, "paused": false]
            case "peers":
                let list = self.remoteCoordinator.currentTailscaleSnapshot.peers.map { p -> [String: Any] in
                    let ip = p.preferredIP ?? ""
                    let st = self.remoteCoordinator.peerStates[ip]
                    return [
                        "hostName": p.hostName,
                        "os": p.os,
                        "ip": ip,
                        "online": p.online,
                        "direct": p.isDirectPath,
                        "daemonReachable": st?.daemonReachable ?? false,
                        "lang": st?.currentLanguage.rawValue ?? "unknown",
                    ]
                }
                return ["ok": true, "peers": list]
            case "pair-export":
                guard self.identityPersistent else {
                    return ["ok": false, "error": "keychain access denied (status \(self.keychainErrorStatus ?? 0))"]
                }
                let ip = self.remoteCoordinator.currentTailscaleSnapshot.selfNode?.ipv4
                    ?? TailscaleDiscovery.discoverLocalTailscaleIPs().ipv4
                if let token = self.identity.exportPairingToken(
                    hostName: self.remoteCoordinator.hostDisplayName,
                    tailscaleIP: ip,
                    port: self.settingsStore.settings.udpPort
                ) {
                    return ["ok": true, "token": token]
                }
                return ["ok": false, "error": "failed to export token"]
            case "pair-import":
                guard let token = req["token"] as? String,
                      let payload = CryptoIdentity.decodePairingToken(token) else {
                    return ["ok": false, "error": "invalid pairing token"]
                }
                guard let sas = self.identity.confirmationCode(peerPublicKeyBase64: payload.publicKeyBase64) else {
                    return ["ok": false, "error": "cannot derive SAS for token"]
                }
                // Security: require explicit interactive UI confirmation in MacSuite Settings
                // rather than silently trusting a peer from an unauthenticated local Mach port call.
                let now = Date()
                if self.pendingPairRequest != nil || now.timeIntervalSince(self.lastIncomingPairPromptAt) < 10 {
                    return ["ok": false, "error": "another pairing confirmation is already pending"]
                }
                self.lastIncomingPairPromptAt = now
                self.pendingPairDecisionHandler = { [weak self] approved in
                    guard approved, let self else { return }
                    _ = self.remoteCoordinator.importPairingToken(token)
                    self.refreshPublishedState()
                }
                self.pendingPairRequest = TailIMEPendingPairRequest(
                    peerName: payload.name,
                    sourceIP: payload.tailscaleIP ?? "CLI token",
                    sasCode: sas
                )
                return ["ok": true, "pendingApproval": true, "peer": payload.name, "sas": sas]
            case "remote-set":
                guard self.identityPersistent else {
                    return ["ok": false, "error": "keychain access denied"]
                }
                guard let targetIP = req["ip"] as? String,
                      let langStr = req["lang"] as? String,
                      let lang = InputLanguage(rawValue: langStr) else {
                    return ["ok": false, "error": "ip and lang ('ko'|'en') required"]
                }
                guard let sent = self.remoteCoordinator.sendManualRemoteSet(targetQuery: targetIP, targetLang: lang) else {
                    return ["ok": false, "error": "peer not paired"]
                }
                return ["ok": true, "peer": sent.peerName, "ip": sent.ip, "target": lang.rawValue]
            case "quit":
                // Embedded inside MacSuite: disable the TailIME feature rather than terminating MacSuite!
                DispatchQueue.main.async {
                    UserDefaults.standard.set(false, forKey: DefaultsKey.tailIMEEnabled)
                    self.syncWithPreferences()
                }
                return ["ok": true]
            default:
                return ["ok": false, "error": "unknown command: \(cmd)"]
            }
        }
        server.start()
        controlServer = server
    }

    private func detectConflictingIMEApps() -> [String] {
        let knownConflicts: [(needle: String, displayName: String)] = [
            ("com.tailime.app", "TailIME (standalone)"),
            ("gksdud", "gksdud"),
            ("hangulsync", "HangulSync"),
            ("input source pro", "Input Source Pro"),
            ("inputsourcepro", "Input Source Pro"),
            ("kawa", "Kawa"),
        ]
        var found: [String] = []
        var seen: Set<String> = []
        let myPID = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != myPID {
            let name = (app.localizedName ?? "").lowercased()
            let bundle = (app.bundleIdentifier ?? "").lowercased()
            for (needle, display) in knownConflicts {
                if name.contains(needle) || bundle.contains(needle) {
                    if seen.insert(display).inserted {
                        found.append(display)
                    }
                }
            }
        }
        return found
    }

    private func refreshPublishedState() {
        let cur = localEngine.currentInputSource()
        let ctx = sessionWatcher.currentContext
        let s = settingsStore.settings
        let conflicts = detectConflictingIMEApps()

        let nextLanguage = cur?.language ?? .other
        let nextSourceName = cur?.localizedName ?? cur?.id ?? "Unknown"
        let nextAccessibility = AXIsProcessTrusted()
        let nextDeviceID = identity.deviceID
        let nextSnapshot = remoteCoordinator.currentTailscaleSnapshot
        let nextPeerStates = remoteCoordinator.peerStates
        let nextTrustedPeers = settingsStore.trustedPeers
        let nextLegacyMismatch = settingsStore.hasLegacyIdentityMismatch
        let nextSuperKeyConflict = AppFeature.superKey.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.superKeyEnabled)
        let nextKarabinerSummary: String
        if let profile = karabinerDiscovery.profileName {
            let count = karabinerDiscovery.detectedTriggers.count
            nextKarabinerSummary = "\(profile) (\(count))"
        } else {
            nextKarabinerSummary = "Not detected"
        }

        // Diff-guard every @Published assignment so unchanged refreshes never trigger redundant
        // SwiftUI layout passes on the main thread while the user is typing.
        if currentLanguage != nextLanguage { currentLanguage = nextLanguage }
        if currentSourceName != nextSourceName { currentSourceName = nextSourceName }
        if accessibilityGranted != nextAccessibility { accessibilityGranted = nextAccessibility }
        if settings != s { settings = s }
        if deviceID != nextDeviceID { deviceID = nextDeviceID }
        if tailscaleSnapshot.selfNode != nextSnapshot.selfNode
            || tailscaleSnapshot.peers != nextSnapshot.peers
            || tailscaleSnapshot.fromCLI != nextSnapshot.fromCLI {
            tailscaleSnapshot = nextSnapshot
        }
        if !Self.peerStatesVisuallyEqual(peerStates, nextPeerStates) { peerStates = nextPeerStates }
        if trustedPeers != nextTrustedPeers { trustedPeers = nextTrustedPeers }
        if legacyIdentityMismatch != nextLegacyMismatch { legacyIdentityMismatch = nextLegacyMismatch }
        if remoteContext != ctx { remoteContext = ctx }
        if conflictingApps != conflicts { conflictingApps = conflicts }
        if superKeyConflict != nextSuperKeyConflict { superKeyConflict = nextSuperKeyConflict }
        if karabinerSummary != nextKarabinerSummary { karabinerSummary = nextKarabinerSummary }

        let activeSummary = activeTriggers.isEmpty
            ? "None"
            : activeTriggers.map(\.label).joined(separator: ", ")
        let peerState: RemotePeerRuntimeState? = {
            if let ip = ctx.resolvedPeer?.preferredIP {
                return remoteCoordinator.peerStates[ip]
            }
            return nil
        }()
        let presentation = StatusBarPresentation(
            localLanguage: nextLanguage,
            localSourceName: nextSourceName,
            enabled: s.enabled,
            paused: isPaused,
            accessibilityGranted: nextAccessibility,
            keychainErrorStatus: keychainErrorStatus,
            secureInputAppName: secureInputAppName,
            conflictingApps: conflicts,
            remoteContext: ctx,
            remotePeerState: peerState,
            tailscalePeers: nextSnapshot.desktopPeers,
            pinnedPeerID: s.pinnedPeerID,
            activeTriggersSummary: activeSummary
        )
        statusBarController.update(presentation)
    }

    /// Compares peer runtime states by UI-visible fields only (ignoring `lastSeenAt`
    /// timestamps and sub-millisecond RTT jitter) so 20-second keepalives never trigger
    /// redundant SwiftUI body evaluations on `TailIMESettings`.
    private static func peerStatesVisuallyEqual(
        _ lhs: [String: RemotePeerRuntimeState],
        _ rhs: [String: RemotePeerRuntimeState]
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (ip, a) in lhs {
            guard let b = rhs[ip],
                  a.peerID == b.peerID,
                  a.hostName == b.hostName,
                  a.ip == b.ip,
                  a.daemonReachable == b.daemonReachable,
                  a.currentLanguage == b.currentLanguage,
                  a.currentSourceID == b.currentSourceID,
                  a.supportsInBandCarrier == b.supportsInBandCarrier else {
                return false
            }
        }
        return true
    }

    private static func executeIncomingRemoteAction(_ action: MacSuiteInputAction) -> RemoteActionRejectReason? {
        switch action {
        case let .windowLayout(raw):
            guard let layoutAction = WindowLayoutAction(rawValue: raw) else {
                return .invalidAction
            }
            switch WindowLayoutService.shared.apply(layoutAction) {
            case .success:
                return nil
            case .failure(.missingAccessibility):
                return .missingAccessibility
            case .failure(.noWindow):
                return .noWindow
            case .failure(.noRestore):
                return .noRestore
            case .failure(.failed):
                return .executionFailed
            }

        case .closeWindowOrTab, .zoomDocument, .sendShortcut:
            guard AXIsProcessTrusted() else {
                return .missingAccessibility
            }
            MacSuiteInputActionExecutor.execute(action)
            return nil

        case .missionControl, .mediaControl:
            MacSuiteInputActionExecutor.execute(action)
            return nil

        default:
            return .invalidAction
        }
    }
}
