// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import LocalAuthentication
import SwiftUI

/// Native Touch ID / Apple Watch / macOS Password App Locker.
/// Watches `NSWorkspace` app launches/activations, raises an instant multi-monitor frosted-glass
/// privacy shield, optionally hides the protected app, and unlocks via `LAContext(.deviceOwnerAuthentication)`
/// with zero Keychain prompts and zero kernel extensions.
final class AppLockService: ObservableObject {
    static let shared = AppLockService()

    enum AuthCapability: Equatable {
        case touchID
        case watchOrPassword
        case passwordOnly
        case unavailable
    }

    struct ActiveChallenge: Equatable {
        let token: UUID
        let bundleID: String
        let displayName: String
        let appPath: String?
        let pid: pid_t
        var isAuthenticating: Bool
        var lastError: String?
    }

    @Published var config: AppLockConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig()
            objectWillChange.send()
        }
    }
    @Published private(set) var isMonitoring = false
    @Published private(set) var authCapability: AuthCapability = .passwordOnly
    @Published private(set) var activeChallenge: ActiveChallenge?
    @Published private(set) var unlockedBundleIDs: Set<String> = []
    @Published private(set) var shortcutRegistrationFailed = false
    @Published private(set) var statusBanner: String?
    @Published private(set) var lastError: String?

    private let lockAllHotkey = QuickToolHotkey(id: 68)
    private var sessionTracker = AppLockSessionTracker()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenLockObserver: NSObjectProtocol?
    private var screenUnlockObserver: NSObjectProtocol?
    private var screenChangeObserver: NSObjectProtocol?
    private var shieldWindows: [NSPanel] = []
    private var activeLAContext: LAContext?
    private var authAttemptGeneration: UInt64 = 0
    private var lockAllEpoch: UInt64 = 0
    private var lastSafeAppPID: pid_t?
    private var lastSafeBundleID: String?
    private var lastSettingsAuthUptime: TimeInterval = 0
    private let settingsAuthGraceSeconds: TimeInterval = 30.0
    private var bannerClearWork: DispatchWorkItem?

    private init() {
        self.config = AppLockConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.appLockConfig))
        lockAllHotkey.onPress = { [weak self] in
            self?.lockAllNow(showBanner: true)
        }
        AppLockAuthGate.requiresAuthentication = { [weak self] in
            self?.requiresSettingsAuthentication ?? false
        }
        AppLockAuthGate.authorize = { [weak self] completion in
            guard let self else {
                completion(true)
                return
            }
            self.authorizeSensitiveAction(completion: completion)
        }
        refreshAuthCapability()
    }

    deinit {
        stopMonitoring()
    }

    // MARK: - Lifecycle & Preferences

    var isFeatureEnabled: Bool {
        AppFeature.appLock.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.appLockEnabled)
    }

    var requiresSettingsAuthentication: Bool {
        isFeatureEnabled
            && config.requireAuthToChangeSettings
            && config.lockedApps.contains(where: \.enabled)
    }

    func authorizeSensitiveAction(completion: @escaping (Bool) -> Void) {
        authenticateForSensitiveSettingsChangeIfNeeded(completion: completion)
    }

    func requestUpdateConfig(_ mutate: @escaping (inout AppLockConfig) -> Void) {
        authenticateForSensitiveSettingsChangeIfNeeded { [weak self] allowed in
            guard let self, allowed else { return }
            var next = self.config
            mutate(&next)
            self.config = next
            self.syncUnlockedSnapshot()
        }
    }

    func syncWithPreferences() {
        refreshAuthCapability()
        let enabled = isFeatureEnabled
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.appLockNowShortcut, fallback: .appLockNowDefault)
        shortcutRegistrationFailed = !lockAllHotkey.sync(
            enabled: enabled,
            shortcut: shortcut,
            storageKey: DefaultsKey.appLockNowShortcut
        )
        if enabled {
            startMonitoring()
        } else {
            stopMonitoring()
        }
    }

    func suspend() {
        lockAllHotkey.unregister()
        stopMonitoring()
    }

    func refreshAuthCapability() {
        let bioCtx = LAContext()
        var bioErr: NSError?
        if bioCtx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &bioErr) {
            authCapability = .touchID
            return
        }
        let watchCtx = LAContext()
        var watchErr: NSError?
        if #available(macOS 15.0, *),
           watchCtx.canEvaluatePolicy(.deviceOwnerAuthenticationWithCompanion, error: &watchErr) {
            authCapability = .watchOrPassword
            return
        }
        let ownerCtx = LAContext()
        var ownerErr: NSError?
        if ownerCtx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &ownerErr) {
            authCapability = .passwordOnly
        } else {
            authCapability = .unavailable
        }
    }

    func isAppCurrentlyUnlocked(_ bundleID: String) -> Bool {
        sessionTracker.isCurrentlyUnlocked(
            bundleID: bundleID,
            config: config,
            now: ProcessInfo.processInfo.systemUptime
        )
    }

    // MARK: - Settings Mutations (with Optional Auth Guard)

    func addApp(bundleID: String, displayName: String, appPath: String? = nil) {
        let strings = FeatureStrings.appLock(L10n.shared.language)
        guard AppLockConfig.isLockable(bundleID: bundleID) else {
            lastError = strings.appNotLockableError
            return
        }
        lastError = nil
        var next = config
        if next.upsertApp(bundleID: bundleID, displayName: displayName, appPath: appPath) {
            config = next
            sessionTracker.lock(bundleID: bundleID)
            syncUnlockedSnapshot()
        }
    }

    func addAppFromURL(_ appURL: URL) {
        guard let bundle = Bundle(url: appURL),
              let bundleID = bundle.bundleIdentifier else {
            return
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        addApp(bundleID: bundleID, displayName: name, appPath: appURL.path)
    }

    func requestRemoveApp(bundleID: String) {
        authenticateForSensitiveSettingsChangeIfNeeded { [weak self] allowed in
            guard let self, allowed else { return }
            var next = self.config
            next.removeApp(bundleID: bundleID)
            self.config = next
            self.sessionTracker.lock(bundleID: bundleID)
            self.syncUnlockedSnapshot()
            if self.activeChallenge?.bundleID == AppLockConfig.normalizedBundleID(bundleID) {
                self.dismissChallengeAndShield()
            }
        }
    }

    func requestSetAppEnabled(bundleID: String, enabled: Bool) {
        if enabled {
            var next = config
            let norm = AppLockConfig.normalizedBundleID(bundleID)
            if let idx = next.lockedApps.firstIndex(where: { AppLockConfig.normalizedBundleID($0.bundleID) == norm }) {
                next.lockedApps[idx].enabled = true
                config = next
                sessionTracker.lock(bundleID: norm)
                syncUnlockedSnapshot()
            }
            return
        }
        authenticateForSensitiveSettingsChangeIfNeeded { [weak self] allowed in
            guard let self, allowed else { return }
            var next = self.config
            let norm = AppLockConfig.normalizedBundleID(bundleID)
            if let idx = next.lockedApps.firstIndex(where: { AppLockConfig.normalizedBundleID($0.bundleID) == norm }) {
                next.lockedApps[idx].enabled = false
                self.config = next
                self.sessionTracker.lock(bundleID: norm)
                self.syncUnlockedSnapshot()
                if self.activeChallenge?.bundleID == norm {
                    self.dismissChallengeAndShield()
                }
            }
        }
    }

    func requestSetMasterEnabled(_ desired: Bool, completion: ((Bool) -> Void)? = nil) {
        if desired {
            UserDefaults.standard.set(true, forKey: DefaultsKey.appLockEnabled)
            syncWithPreferences()
            completion?(true)
            return
        }
        authenticateForSensitiveSettingsChangeIfNeeded { [weak self] allowed in
            guard let self else {
                completion?(false)
                return
            }
            guard allowed else {
                completion?(false)
                return
            }
            UserDefaults.standard.set(false, forKey: DefaultsKey.appLockEnabled)
            self.syncWithPreferences()
            completion?(true)
        }
    }

    func requestSetProtectSettings(_ desired: Bool, completion: ((Bool) -> Void)? = nil) {
        if desired {
            config.requireAuthToChangeSettings = true
            completion?(true)
            return
        }
        authenticateForSensitiveSettingsChangeIfNeeded { [weak self] allowed in
            guard let self, allowed else {
                completion?(false)
                return
            }
            self.config.requireAuthToChangeSettings = false
            completion?(true)
        }
    }

    func lockAppNow(bundleID: String) {
        let norm = AppLockConfig.normalizedBundleID(bundleID)
        lockAllEpoch &+= 1
        authAttemptGeneration &+= 1
        if activeChallenge?.bundleID == norm {
            dismissChallengeAndShield()
        }
        sessionTracker.lock(bundleID: norm)
        syncUnlockedSnapshot()
        if isFeatureEnabled,
           let front = NSWorkspace.shared.frontmostApplication,
           let frontID = front.bundleIdentifier,
           AppLockConfig.normalizedBundleID(frontID) == norm {
            evaluateApplication(front, isLaunchEvent: false)
        }
    }

    func lockAllNow(showBanner: Bool = false) {
        lockAllEpoch &+= 1
        authAttemptGeneration &+= 1
        dismissChallengeAndShield()
        sessionTracker.lockAll()
        lastSettingsAuthUptime = 0
        syncUnlockedSnapshot()
        if showBanner {
            showTemporaryBanner(FeatureStrings.appLock(L10n.shared.language).noticeAllLocked)
        }
        if isFeatureEnabled,
           let front = NSWorkspace.shared.frontmostApplication {
            evaluateApplication(front, isLaunchEvent: false)
        }
    }

    private func handleSleepOrScreenLock() {
        guard config.relockOnSleepOrScreenLock else { return }
        lockAllEpoch &+= 1
        authAttemptGeneration &+= 1
        dismissChallengeAndShield()
        sessionTracker.lockAll()
        lastSettingsAuthUptime = 0
        syncUnlockedSnapshot()
        // Immediately hide any frontmost protected app before sleep/lock settles so it cannot
        // be seen uncovered upon wake/unlock even if macOS skips a fresh didActivate notification.
        if isFeatureEnabled,
           let front = NSWorkspace.shared.frontmostApplication,
           let bid = front.bundleIdentifier,
           config.activeEntry(for: bid) != nil {
            if config.hideAppWhileLocked {
                front.hide()
            }
        }
    }

    private func handleWakeOrScreenUnlock() {
        guard isFeatureEnabled else { return }
        if let front = NSWorkspace.shared.frontmostApplication {
            evaluateApplication(front, isLaunchEvent: false)
        }
    }

    func installedQuickSuggestions() -> [(suggestion: AppLockQuickSuggestion, path: String, displayName: String)] {
        let fm = FileManager.default
        var results: [(AppLockQuickSuggestion, String, String)] = []
        for item in AppLockConfig.quickSuggestions {
            guard !config.contains(bundleID: item.bundleID) else { continue }
            var resolvedURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
            if resolvedURL == nil {
                for p in item.defaultPaths where fm.fileExists(atPath: p) {
                    resolvedURL = URL(fileURLWithPath: p)
                    break
                }
            }
            guard let appURL = resolvedURL else { continue }
            let bundle = Bundle(url: appURL)
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? item.fallbackName
            results.append((item, appURL.path, name))
        }
        return results
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        rememberCurrentSafeAppIfApplicable()

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                if app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                    self.evaluateApplication(app, isLaunchEvent: true)
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self.evaluateApplication(app, isLaunchEvent: false)
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundleID = app.bundleIdentifier else { return }
                let newlyActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                self.sessionTracker.noteDeactivated(
                    bundleID: bundleID,
                    newlyActiveBundleID: newlyActive,
                    policy: self.config.relockPolicy,
                    now: ProcessInfo.processInfo.systemUptime
                )
                self.syncUnlockedSnapshot()
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundleID = app.bundleIdentifier else { return }
                self.sessionTracker.noteTerminated(bundleID: bundleID)
                self.syncUnlockedSnapshot()
                if self.activeChallenge?.bundleID == AppLockConfig.normalizedBundleID(bundleID) {
                    self.dismissChallengeAndShield()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.handleSleepOrScreenLock()
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.handleWakeOrScreenUnlock()
            }
        )
        screenLockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSleepOrScreenLock()
        }
        screenUnlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWakeOrScreenUnlock()
        }
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.activeChallenge != nil else { return }
            self.rebuildShieldWindows()
        }
    }

    private func stopMonitoring() {
        isMonitoring = false
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        if let obs = screenLockObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            screenLockObserver = nil
        }
        if let obs = screenUnlockObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            screenUnlockObserver = nil
        }
        if let obs = screenChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            screenChangeObserver = nil
        }
        lockAllEpoch &+= 1
        authAttemptGeneration &+= 1
        dismissChallengeAndShield()
        sessionTracker.lockAll()
        lastSettingsAuthUptime = 0
        syncUnlockedSnapshot()
    }

    // MARK: - Enforcement & Shield Flow

    private func rememberCurrentSafeAppIfApplicable() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bid = front.bundleIdentifier else { return }
        let norm = AppLockConfig.normalizedBundleID(bid)
        if config.activeEntry(for: norm) == nil
            && !AppLockConfig.isAuthSystemAgent(bundleID: norm)
            && norm != AppLockConfig.normalizedBundleID(Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") {
            lastSafeAppPID = front.processIdentifier
            lastSafeBundleID = norm
        }
    }

    private func evaluateApplication(_ app: NSRunningApplication, isLaunchEvent: Bool) {
        guard isFeatureEnabled,
              let rawBundleID = app.bundleIdentifier else { return }
        let norm = AppLockConfig.normalizedBundleID(rawBundleID)

        if AppLockConfig.isAuthSystemAgent(bundleID: norm) {
            return
        }

        let ownBundleID = AppLockConfig.normalizedBundleID(Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite")
        if norm == ownBundleID {
            return
        }

        guard let entry = config.activeEntry(for: norm) else {
            if app.activationPolicy == .regular {
                lastSafeAppPID = app.processIdentifier
                lastSafeBundleID = norm
            }
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if !sessionTracker.shouldChallenge(bundleID: norm, config: config, now: now) {
            sessionTracker.noteActivated(bundleID: norm)
            syncUnlockedSnapshot()
            return
        }

        // Already challenging this exact app.
        if let existing = activeChallenge, existing.bundleID == norm {
            if config.hideAppWhileLocked {
                app.hide()
            }
            if !existing.isAuthenticating && config.autoPromptBiometrics && !isLaunchEvent {
                retryActiveChallengeAuthentication()
            }
            return
        }

        // Start a brand-new shield + auth challenge immediately.
        activeLAContext?.invalidate()
        activeLAContext = nil

        let displayName = entry.displayName.isEmpty
            ? (app.localizedName ?? rawBundleID)
            : entry.displayName
        let appPath = entry.appPath ?? app.bundleURL?.path

        let challenge = ActiveChallenge(
            token: UUID(),
            bundleID: norm,
            displayName: displayName,
            appPath: appPath,
            pid: app.processIdentifier,
            isAuthenticating: false,
            lastError: nil
        )
        activeChallenge = challenge
        rebuildShieldWindows()

        if config.hideAppWhileLocked {
            app.hide()
        }

        if config.autoPromptBiometrics {
            beginBiometricAuth(for: challenge)
        }
    }

    func retryActiveChallengeAuthentication() {
        guard let challenge = activeChallenge, !challenge.isAuthenticating else { return }
        beginBiometricAuth(for: challenge)
    }

    func cancelActiveChallenge() {
        guard let challenge = activeChallenge else { return }
        authAttemptGeneration &+= 1
        activeLAContext?.invalidate()
        activeLAContext = nil

        let targetApp = NSRunningApplication(processIdentifier: challenge.pid)
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: challenge.bundleID).first
        let hidTarget = targetApp?.hide() ?? true
        let activatedFallback = activateSafeFallbackApp(excluding: challenge.bundleID)

        // Transition immediately to non-authenticating state while keeping the shield up until
        // macOS confirms the protected app is actually hidden or no longer frontmost.
        var waiting = challenge
        waiting.isAuthenticating = false
        waiting.lastError = nil
        activeChallenge = waiting

        guard hidTarget || activatedFallback else {
            return
        }

        let expectedToken = challenge.token
        let expectedAttempt = authAttemptGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            guard let self,
                  self.activeChallenge?.token == expectedToken,
                  self.authAttemptGeneration == expectedAttempt else { return }
            let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                .map(AppLockConfig.normalizedBundleID)
            let stillFrontAndVisible = (frontBundle == challenge.bundleID) && !(targetApp?.isHidden ?? false)
            if !stillFrontAndVisible {
                self.dismissChallengeAndShield()
            }
        }
    }

    private func beginBiometricAuth(for challenge: ActiveChallenge) {
        let context = LAContext()
        var evalError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &evalError) else {
            var updated = challenge
            updated.isAuthenticating = false
            updated.lastError = evalError?.localizedDescription
                ?? FeatureStrings.appLock(L10n.shared.language).authCapabilityUnavailable
            activeChallenge = updated
            return
        }

        authAttemptGeneration &+= 1
        let attemptGen = authAttemptGeneration
        let epoch = lockAllEpoch

        activeLAContext?.invalidate()
        activeLAContext = context

        var inFlight = challenge
        inFlight.isAuthenticating = true
        inFlight.lastError = nil
        activeChallenge = inFlight

        let strings = FeatureStrings.appLock(L10n.shared.language)
        let reason = String(format: strings.authReasonOpenAppFormat, challenge.displayName)
        let token = challenge.token

        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self,
                      self.authAttemptGeneration == attemptGen,
                      self.lockAllEpoch == epoch,
                      self.activeChallenge?.token == token else { return }
                self.activeLAContext = nil
                if success {
                    self.sessionTracker.markUnlocked(
                        bundleID: challenge.bundleID,
                        now: ProcessInfo.processInfo.systemUptime
                    )
                    self.syncUnlockedSnapshot()
                    self.dismissChallengeAndShield()
                    if let target = NSRunningApplication(processIdentifier: challenge.pid)
                        ?? NSRunningApplication.runningApplications(withBundleIdentifier: challenge.bundleID).first {
                        target.unhide()
                        target.activate(options: [.activateAllWindows])
                    }
                } else {
                    let laCode = (error as? LAError)?.code
                    let isCancel = laCode == .userCancel || laCode == .systemCancel || laCode == .appCancel
                    if isCancel {
                        self.cancelActiveChallenge()
                    } else {
                        var updated = challenge
                        updated.isAuthenticating = false
                        updated.lastError = error?.localizedDescription
                        self.activeChallenge = updated
                        if self.config.hideAppWhileLocked,
                           let target = NSRunningApplication(processIdentifier: challenge.pid) {
                            target.hide()
                        }
                    }
                }
            }
        }
    }

    private func activateSafeFallbackApp(excluding lockedBundleID: String) -> Bool {
        let lockedNorm = AppLockConfig.normalizedBundleID(lockedBundleID)
        if let safePID = lastSafeAppPID,
           let safeApp = NSRunningApplication(processIdentifier: safePID),
           !safeApp.isTerminated,
           let bid = safeApp.bundleIdentifier,
           AppLockConfig.normalizedBundleID(bid) != lockedNorm,
           config.activeEntry(for: bid) == nil {
            if safeApp.activate(options: []) {
                return true
            }
        }
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
           config.activeEntry(for: "com.apple.finder") == nil,
           lockedNorm != "com.apple.finder" {
            if finder.activate(options: []) {
                return true
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isTerminated {
            guard let bid = app.bundleIdentifier else { continue }
            let norm = AppLockConfig.normalizedBundleID(bid)
            if norm != lockedNorm && config.activeEntry(for: norm) == nil {
                if app.activate(options: []) {
                    return true
                }
            }
        }
        return false
    }

    private func authenticateForSensitiveSettingsChangeIfNeeded(completion: @escaping (Bool) -> Void) {
        guard isFeatureEnabled,
              config.requireAuthToChangeSettings,
              config.lockedApps.contains(where: \.enabled) else {
            completion(true)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSettingsAuthUptime < settingsAuthGraceSeconds {
            completion(true)
            return
        }
        let context = LAContext()
        var err: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            // Only allow bypass when the macOS account has no password configured at all (`passcodeNotSet`),
            // avoiding permanent self-lockout while failing closed on all other auth errors/lockouts.
            if (err as? LAError)?.code == .passcodeNotSet {
                completion(true)
            } else {
                showTemporaryBanner(
                    err?.localizedDescription
                        ?? FeatureStrings.appLock(L10n.shared.language).authCapabilityUnavailable
                )
                completion(false)
            }
            return
        }
        let strings = FeatureStrings.appLock(L10n.shared.language)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: strings.authReasonSettingsChange) { [weak self] success, _ in
            DispatchQueue.main.async {
                guard let self else {
                    completion(false)
                    return
                }
                if success {
                    self.lastSettingsAuthUptime = ProcessInfo.processInfo.systemUptime
                    completion(true)
                } else {
                    self.showTemporaryBanner(strings.noticeAuthCancelled)
                    completion(false)
                }
            }
        }
    }

    // MARK: - Multi-Monitor Privacy Shield Windows

    private func rebuildShieldWindows() {
        for win in shieldWindows {
            win.orderOut(nil)
        }
        shieldWindows.removeAll()
        guard activeChallenge != nil else { return }

        let primaryScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        // Sit above all regular and floating application windows, while staying below system
        // Touch ID / LocalAuthentication modal dialogs so the biometric sheet is always visible on top.
        let shieldLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 10)

        for screen in NSScreen.screens {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = shieldLevel
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let showControls = (screen == primaryScreen)
            panel.contentView = NSHostingView(
                rootView: AppLockShieldOverlayView(service: self, showControls: showControls)
            )
            panel.orderFrontRegardless()
            shieldWindows.append(panel)
        }
    }

    private func dismissChallengeAndShield() {
        activeLAContext?.invalidate()
        activeLAContext = nil
        activeChallenge = nil
        for win in shieldWindows {
            win.orderOut(nil)
        }
        shieldWindows.removeAll()
    }

    // MARK: - Persistence & Helpers

    private func persistConfig() {
        if let data = config.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.appLockConfig)
        }
    }

    private func syncUnlockedSnapshot() {
        let now = ProcessInfo.processInfo.systemUptime
        unlockedBundleIDs = Set(
            config.lockedApps
                .map(\.bundleID)
                .filter { sessionTracker.isCurrentlyUnlocked(bundleID: $0, config: config, now: now) }
        )
    }

    private func showTemporaryBanner(_ text: String) {
        bannerClearWork?.cancel()
        statusBanner = text
        let work = DispatchWorkItem { [weak self] in
            self?.statusBanner = nil
        }
        bannerClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }
}

// MARK: - Shield Overlay SwiftUI View

private struct AppLockBlurBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct AppLockShieldOverlayView: View {
    @ObservedObject var service: AppLockService
    @ObservedObject private var l10n = L10n.shared
    let showControls: Bool

    private var strings: AppLockStrings {
        FeatureStrings.appLock(l10n.language)
    }

    var body: some View {
        ZStack {
            AppLockBlurBackdrop()
                .ignoresSafeArea()
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            if showControls, let challenge = service.activeChallenge {
                VStack(spacing: 16) {
                    ZStack(alignment: .bottomTrailing) {
                        if let appPath = challenge.appPath {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                                .resizable()
                                .frame(width: 72, height: 72)
                        } else {
                            Image(systemName: "app.fill")
                                .font(.system(size: 54))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Image(systemName: "lock.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white, Color.accentColor)
                            .offset(x: 6, y: 6)
                    }

                    Text(String(format: strings.shieldTitleFormat, challenge.displayName))
                        .font(.title2.bold())
                        .foregroundStyle(.white)

                    Text(strings.shieldSubtitle)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)

                    if let err = challenge.lastError, !err.isEmpty {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                    }

                    HStack(spacing: 12) {
                        Button(strings.shieldCancelButton) {
                            service.cancelActiveChallenge()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)

                        Button {
                            service.retryActiveChallengeAuthentication()
                        } label: {
                            HStack(spacing: 6) {
                                if challenge.isAuthenticating {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "touchid")
                                }
                                Text(strings.shieldUnlockButton)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(challenge.isAuthenticating)
                    }
                    .padding(.top, 4)
                }
                .padding(32)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                        )
                )
                .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
            }
        }
    }
}
