// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
import CoreAudio
import Speech
import SwiftUI

final class VoiceDictationService: ObservableObject {
    static let shared = VoiceDictationService()

    enum Phase: Equatable {
        case idle
        case listening
        case polishing
    }

    @Published var config: VoiceDictationConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig()
            if oldValue.pushToTalkKey != config.pushToTalkKey {
                syncPushToTalkMonitors()
            }
            if oldValue.preferredLocalAIModel != config.preferredLocalAIModel
                || oldValue.customLocalOpenAIURL != config.customLocalOpenAIURL {
                refreshLocalAIStatus()
            }
        }
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var liveTranscript: String = ""
    @Published private(set) var audioLevel: Double = 0.0
    @Published private(set) var isUsingOnDevice: Bool = false
    @Published private(set) var activeSpeechEngineBadge: String = ""
    @Published private(set) var activeContextBadge: String = ""
    @Published private(set) var isHoldToTalkSession: Bool = false
    @Published private(set) var speakToEditSelectionLength: Int = 0
    @Published private(set) var shortcutRegistrationFailed = false
    @Published private(set) var lastError: String?
    @Published private(set) var statusBanner: String?
    @Published private(set) var localAIEngineLabel: String?
    @Published private(set) var history: [VoiceDictationHistoryItem] = []
    @Published private(set) var stats: VoiceDictationStats = VoiceDictationStats()

    @Published private(set) var micAuthorized = false
    @Published private(set) var speechAuthorized = false
    @Published private(set) var accessibilityAuthorized = false

    private let hotkey = QuickToolHotkey(id: 64)
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    /// Stores `@available(macOS 26.0, *) ModernSpeechAnalyzerSession` without raising stored-property availability.
    private var modernSession: AnyObject?

    private var sessionToken = UUID()
    private var pendingStartToken: UUID?
    private var sessionStartedAt: Date?
    private var targetAppPID: pid_t?
    private var targetContextSnapshot = VoiceDictationContextSnapshot(context: .general, appName: nil, windowHint: nil)
    private var surroundingContextText: String?
    private var speakToEditSelection: String?
    private var finalizeWork: DispatchWorkItem?
    private var hasDetectedSpeech = false
    private var lastSpeechActivityDate = Date()
    private var silenceTimer: Timer?
    private var escapeGlobalMonitor: Any?
    private var escapeLocalMonitor: Any?
    private var pttFlagsGlobalMonitor: Any?
    private var pttFlagsLocalMonitor: Any?
    private var pttKeyGlobalMonitor: Any?
    private var pttKeyLocalMonitor: Any?
    private var pttHoldTimer: DispatchWorkItem?
    private var pttStateMachine = VoiceDictationPTTStateMachine()
    private var isFeatureEnabled = false
    private var hudWindow: NSPanel?
    private var sleepObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private let audioDucker = VoiceDictationAudioDucker()

    private init() {
        self.config = VoiceDictationConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.voiceDictationConfig))
        self.stats = VoiceDictationStats.decode(UserDefaults.standard.data(forKey: DefaultsKey.voiceDictationStats))
        hotkey.onPress = { [weak self] in
            self?.toggleDictation()
        }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cancelDictation()
        }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.audioDucker.restoreIfNeeded()
        }
        refreshPermissionsAndAIStatus()
    }

    deinit {
        audioDucker.restoreIfNeeded()
        removePushToTalkMonitors()
        removeEscapeMonitors()
    }

    func syncWithPreferences() {
        let available = AppFeature.voiceDictation.isAvailable
        let enabled = available && UserDefaults.standard.bool(forKey: DefaultsKey.voiceDictationEnabled)
        isFeatureEnabled = enabled
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.voiceDictationShortcut, fallback: .voiceDictationDefault)
        shortcutRegistrationFailed = !hotkey.sync(
            enabled: enabled,
            shortcut: shortcut,
            storageKey: DefaultsKey.voiceDictationShortcut
        )
        syncPushToTalkMonitors()
        if !available {
            cancelDictation()
        }
    }

    func suspend() {
        hotkey.unregister()
        removePushToTalkMonitors()
        audioDucker.restoreIfNeeded()
    }

    func refreshPermissionsAndAIStatus() {
        micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speechAuthorized = SFSpeechRecognizer.authorizationStatus() == .authorized
        accessibilityAuthorized = AXIsProcessTrusted()
        refreshLocalAIStatus()
    }

    func refreshLocalAIStatus() {
        let pref = config.preferredLocalAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let customURL = VoiceDictationConfig.validatedLoopbackEndpointURL(config.customLocalOpenAIURL)
        AIPlaylistLLMClient.probeLocalTextEngine(
            preferredOllamaModel: pref.isEmpty ? nil : pref,
            customOpenAIEndpoint: customURL
        ) { [weak self] label in
            self?.localAIEngineLabel = label
        }
    }

    func requestMicrophonePermission() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                self?.micAuthorized = granted
            }
        }
    }

    func requestSpeechPermission() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.speechAuthorized = (status == .authorized)
            }
        }
    }

    func requestAccessibilityPermission() {
        Permissions.shared.requestAccessibility()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.accessibilityAuthorized = AXIsProcessTrusted()
        }
    }

    func clearHistory() {
        history.removeAll()
    }

    func resetStats() {
        stats = VoiceDictationStats()
        persistStats()
    }

    func copyHistoryItem(_ item: VoiceDictationHistoryItem) {
        copyToPasteboard(item.finalText)
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        statusBanner = strings.noticeCopiedTitle
    }

    /// Learns personal dictionary replacement rules (`wrong => canonical`) when a user fixes a
    /// misrecognized word in history, updates the history entry, and copies the fixed text.
    @discardableResult
    func learnCorrection(for itemID: UUID, editedText: String) -> Int {
        guard let idx = history.firstIndex(where: { $0.id == itemID }) else { return 0 }
        let original = history[idx]
        let trimmedEdited = editedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEdited.isEmpty else { return 0 }

        let learnedFromFinal = VoiceDictationTextCleaner.learnCorrectionRules(fromRaw: original.finalText, edited: trimmedEdited)
        let learned = learnedFromFinal.isEmpty
            ? VoiceDictationTextCleaner.learnCorrectionRules(fromRaw: original.rawText, edited: trimmedEdited)
            : learnedFromFinal

        history[idx] = VoiceDictationHistoryItem(
            id: original.id,
            timestamp: original.timestamp,
            rawText: original.rawText,
            finalText: trimmedEdited,
            polishMode: original.polishMode,
            usedLocalAI: original.usedLocalAI
        )
        copyToPasteboard(trimmedEdited)

        var addedCount = 0
        if !learned.isEmpty {
            let existingKeys = Set(config.vocabularyRules.map { "\(($0.wrong ?? "").lowercased())=>\($0.canonical)" })
            var additions: [String] = []
            for rule in learned {
                guard let wrong = rule.wrong else { continue }
                let key = "\(wrong.lowercased())=>\(rule.canonical)"
                if !existingKeys.contains(key) {
                    additions.append("\(wrong) => \(rule.canonical)")
                }
            }
            if !additions.isEmpty {
                let current = config.customVocabulary.trimmingCharacters(in: .whitespacesAndNewlines)
                let joined = additions.joined(separator: ", ")
                config.customVocabulary = current.isEmpty ? joined : "\(current), \(joined)"
                addedCount = additions.count
            }
        }

        let isKo = L10n.shared.language == .ko
        if addedCount > 0 {
            statusBanner = isKo
                ? "개인 사전에 교정 규칙 \(addedCount)건을 학습했습니다."
                : "Learned \(addedCount) correction rule(s) into Personal Dictionary."
        } else {
            statusBanner = isKo
                ? "수정된 문장을 복사했습니다."
                : "Copied corrected text."
        }
        return addedCount
    }

    // MARK: - Passive Push-to-Talk & Double-Tap Modifier Monitor

    private func syncPushToTalkMonitors() {
        removePushToTalkMonitors()
        pttStateMachine.reset()
        guard isFeatureEnabled, let targetCode = config.pushToTalkKey.keyCode else { return }

        let handleFlags: (NSEvent) -> Void = { [weak self] event in
            guard let self, event.keyCode == targetCode else { return }
            let isDown = Self.isModifierPressed(for: self.config.pushToTalkKey, flags: event.modifierFlags)
            let now = ProcessInfo.processInfo.systemUptime
            if isDown {
                let action = self.pttStateMachine.handleModifierKeyDown(at: now)
                self.dispatchPTTAction(action)
                self.pttHoldTimer?.cancel()
                let holdWork = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let fired = self.pttStateMachine.handleHoldTimerFired(at: ProcessInfo.processInfo.systemUptime)
                    self.dispatchPTTAction(fired)
                }
                self.pttHoldTimer = holdWork
                DispatchQueue.main.asyncAfter(deadline: .now() + VoiceDictationPTTStateMachine.holdThresholdSeconds, execute: holdWork)
            } else {
                self.pttHoldTimer?.cancel()
                self.pttHoldTimer = nil
                let action = self.pttStateMachine.handleModifierKeyUp(at: now)
                self.dispatchPTTAction(action)
            }
        }

        let handleOtherKey: (NSEvent) -> Void = { [weak self] _ in
            self?.pttStateMachine.handleOtherKeyPressed()
            self?.pttHoldTimer?.cancel()
            self?.pttHoldTimer = nil
        }

        pttFlagsGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            DispatchQueue.main.async { handleFlags(event) }
        }
        pttFlagsLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlags(event)
            return event
        }
        pttKeyGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            DispatchQueue.main.async { handleOtherKey(event) }
        }
        pttKeyLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleOtherKey(event)
            return event
        }
    }

    private func removePushToTalkMonitors() {
        pttHoldTimer?.cancel()
        pttHoldTimer = nil
        if let m = pttFlagsGlobalMonitor { NSEvent.removeMonitor(m); pttFlagsGlobalMonitor = nil }
        if let m = pttFlagsLocalMonitor { NSEvent.removeMonitor(m); pttFlagsLocalMonitor = nil }
        if let m = pttKeyGlobalMonitor { NSEvent.removeMonitor(m); pttKeyGlobalMonitor = nil }
        if let m = pttKeyLocalMonitor { NSEvent.removeMonitor(m); pttKeyLocalMonitor = nil }
    }

    private static func isModifierPressed(for key: VoiceDictationPushToTalkKey, flags: NSEvent.ModifierFlags) -> Bool {
        switch key {
        case .off: return false
        case .rightOption: return flags.contains(.option)
        case .fnGlobe: return flags.contains(.function)
        case .rightCommand: return flags.contains(.command)
        }
    }

    private func dispatchPTTAction(_ action: VoiceDictationPTTStateMachine.Action) {
        switch action {
        case .none:
            break
        case .startHoldDictation:
            if phase == .idle {
                startDictation(holdToTalk: true)
            }
        case .finishHoldDictation:
            if isHoldToTalkSession && phase == .listening {
                finishDictation()
            } else if isHoldToTalkSession && pendingStartToken != nil {
                cancelDictation()
            }
        case .toggleHandsFreeDictation:
            toggleDictation()
        }
    }

    // MARK: - Dictation Lifecycle

    func toggleDictation() {
        guard AppFeature.voiceDictation.isAvailable else { return }
        switch phase {
        case .idle:
            if pendingStartToken != nil {
                cancelDictation()
            } else {
                startDictation(holdToTalk: false)
            }
        case .listening:
            finishDictation()
        case .polishing:
            cancelDictation()
        }
    }

    func startDictation(holdToTalk: Bool = false) {
        guard phase == .idle, pendingStartToken == nil, AppFeature.voiceDictation.isAvailable else { return }
        lastError = nil
        statusBanner = nil
        speakToEditSelection = nil
        speakToEditSelectionLength = 0
        surroundingContextText = nil
        isHoldToTalkSession = holdToTalk
        sessionStartedAt = Date()

        let frontApp = NSWorkspace.shared.frontmostApplication
        let pid = frontApp?.processIdentifier
        let bundleID = frontApp?.bundleIdentifier
        let appName = frontApp?.localizedName
        targetAppPID = pid
        targetContextSnapshot = VoiceDictationAppContext.classifyWithHint(
            bundleIdentifier: bundleID,
            appName: appName,
            windowTitle: nil
        )
        activeContextBadge = targetContextSnapshot.badgeLabel(korean: L10n.shared.language == .ko)

        let startToken = UUID()
        pendingStartToken = startToken
        sessionToken = startToken

        // Capture active window title (for Gmail/Slack/Notion/GitHub browser classification),
        // highlighted selection (Speak-to-Edit), and short preceding cursor text (strictly read-only,
        // skipping password fields) off main thread.
        if let pid, pid != ProcessInfo.processInfo.processIdentifier, AXIsProcessTrusted() {
            let wantSpeakToEdit = config.enableSpeakToEdit
            let wantSurrounding = config.enableSurroundingContext
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let windowTitle = Self.readFocusedWindowTitle(pid: pid)
                let (selected, preceding) = Self.readSafeFocusedSelectionAndPrecedingContext(
                    pid: pid,
                    wantSelection: wantSpeakToEdit,
                    wantPreceding: wantSurrounding,
                    maxChars: 280
                )

                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          self.sessionToken == startToken,
                          (self.pendingStartToken == startToken || self.phase == .listening),
                          self.targetAppPID == pid else { return }
                    let snap = VoiceDictationAppContext.classifyWithHint(
                        bundleIdentifier: bundleID,
                        appName: appName,
                        windowTitle: windowTitle
                    )
                    self.targetContextSnapshot = snap
                    self.activeContextBadge = snap.badgeLabel(korean: L10n.shared.language == .ko)
                    if let selected, !selected.isEmpty, selected.count <= 4000 {
                        self.speakToEditSelection = selected
                        self.speakToEditSelectionLength = selected.count
                    }
                    if let preceding, !preceding.isEmpty {
                        self.surroundingContextText = preceding
                    }
                }
            }
        }

        ensurePermissionsThenBegin(startToken: startToken)
    }

    func finishDictation() {
        guard phase == .listening else { return }
        silenceTimer?.invalidate()
        silenceTimer = nil
        audioLevel = 0
        isHoldToTalkSession = false
        audioDucker.restoreIfNeeded()

        let token = sessionToken
        finalizeWork?.cancel()

        if #available(macOS 26.0, *), let session = modernSession as? ModernSpeechAnalyzerSession {
            phase = .polishing
            if config.showFloatingHUD {
                showOrUpdateHUD()
            }
            let fallbackWork = DispatchWorkItem { [weak self] in
                guard let self, self.sessionToken == token, self.phase == .polishing else { return }
                self.finalizeWork = nil
                self.proceedToPolishAndDeliver(token: token)
            }
            finalizeWork = fallbackWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: fallbackWork)

            session.finishAndCollect { [weak self] finalText in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sessionToken == token, self.phase == .polishing else { return }
                    if let finalText, !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.liveTranscript = finalText
                    }
                    self.finalizeWork?.cancel()
                    self.finalizeWork = nil
                    self.proceedToPolishAndDeliver(token: token)
                }
            }
            return
        }

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        if recognitionTask == nil {
            proceedToPolishAndDeliver(token: token)
            return
        }
        phase = .polishing
        if config.showFloatingHUD {
            showOrUpdateHUD()
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.sessionToken == token, self.phase == .polishing else { return }
            self.finalizeWork = nil
            self.proceedToPolishAndDeliver(token: token)
        }
        finalizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    private func proceedToPolishAndDeliver(token: UUID) {
        guard sessionToken == token else { return }
        finalizeWork?.cancel()
        finalizeWork = nil
        let raw = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedForEdit = speakToEditSelection
        let ctxSnapshot = targetContextSnapshot
        let precedingContext = surroundingContextText
        teardownAudioAndRecognition(keepHUD: !raw.isEmpty)

        guard !raw.isEmpty else {
            speakToEditSelection = nil
            speakToEditSelectionLength = 0
            surroundingContextText = nil
            phase = .idle
            hideHUD()
            return
        }

        let currentConfig = config
        let rules = currentConfig.vocabularyRules
        let vocabulary = currentConfig.vocabularyTerms
        let snippets = currentConfig.parsedSnippets
        let ruleCleaned: String
        switch currentConfig.polishMode {
        case .raw:
            ruleCleaned = raw
        default:
            ruleCleaned = VoiceDictationTextCleaner.cleanRuleBased(
                raw,
                vocabulary: vocabulary,
                rules: rules,
                autoFormatLists: currentConfig.autoFormatLists,
                snippets: snippets
            )
        }

        let effectiveInput = ruleCleaned.isEmpty ? raw : ruleCleaned
        let prefModel = currentConfig.preferredLocalAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let customEndpoint = VoiceDictationConfig.validatedLoopbackEndpointURL(currentConfig.customLocalOpenAIURL)

        // 1. Speak-to-Edit mode: transform user's selected text via spoken instruction
        if currentConfig.enableSpeakToEdit,
           let selectedForEdit,
           !selectedForEdit.isEmpty {
            phase = .polishing
            if currentConfig.showFloatingHUD { showOrUpdateHUD() }
            let prompt = VoiceDictationTextCleaner.buildSpeakToEditPrompt(
                selectedText: selectedForEdit,
                instruction: effectiveInput,
                language: currentConfig.language,
                vocabulary: vocabulary
            )
            let instructions = VoiceDictationTextCleaner.buildPolishInstructions(
                mode: currentConfig.polishMode,
                language: currentConfig.language,
                appContext: ctxSnapshot.context,
                sampleText: effectiveInput + " " + selectedForEdit,
                isSpeakToEdit: true
            )
            AIPlaylistLLMClient.polishTextLocally(
                prompt: prompt,
                instructions: instructions,
                preferredOllamaModel: prefModel.isEmpty ? nil : prefModel,
                customOpenAIEndpoint: customEndpoint
            ) { [weak self] result in
                guard let self, self.sessionToken == token, self.phase == .polishing else { return }
                self.speakToEditSelection = nil
                self.speakToEditSelectionLength = 0
                self.surroundingContextText = nil
                switch result {
                case .success(let output):
                    let validated = VoiceDictationTextCleaner.validateAndSanitizeAIOutput(
                        output.text,
                        originalInput: selectedForEdit,
                        fallback: selectedForEdit,
                        mode: currentConfig.polishMode,
                        isSpeakToEdit: true
                    )
                    self.localAIEngineLabel = output.engineLabel
                    self.completeDelivery(
                        raw: raw,
                        finalText: validated.text,
                        mode: currentConfig.polishMode,
                        usedLocalAI: validated.acceptedAI
                    )
                case .failure:
                    let strings = FeatureStrings.voiceDictation(L10n.shared.language)
                    self.lastError = strings.errorSpeakToEditNoAI
                    self.phase = .idle
                    self.liveTranscript = ""
                    self.targetAppPID = nil
                    self.hideHUD()
                }
            }
            return
        }

        speakToEditSelection = nil
        speakToEditSelectionLength = 0

        // 2. Ask Anything / Voice Draft mode: explicit spoken draft command ("초안 써줘 ...", "Ask: ...")
        if currentConfig.enableVoiceDraftCommands,
           let draftRequest = VoiceDictationTextCleaner.detectVoiceDraftCommand(effectiveInput) {
            phase = .polishing
            if currentConfig.showFloatingHUD { showOrUpdateHUD() }
            let prompt = VoiceDictationTextCleaner.buildVoiceDraftPrompt(
                request: draftRequest,
                language: currentConfig.language,
                vocabulary: vocabulary,
                appContext: ctxSnapshot.context,
                surroundingContext: currentConfig.enableSurroundingContext ? precedingContext : nil
            )
            let instructions = VoiceDictationTextCleaner.buildPolishInstructions(
                mode: .aiNatural,
                language: currentConfig.language,
                appContext: ctxSnapshot.context,
                sampleText: draftRequest,
                isSpeakToEdit: true
            )
            AIPlaylistLLMClient.polishTextLocally(
                prompt: prompt,
                instructions: instructions,
                preferredOllamaModel: prefModel.isEmpty ? nil : prefModel,
                customOpenAIEndpoint: customEndpoint
            ) { [weak self] result in
                guard let self, self.sessionToken == token, self.phase == .polishing else { return }
                self.surroundingContextText = nil
                switch result {
                case .success(let output):
                    let validated = VoiceDictationTextCleaner.validateAndSanitizeAIOutput(
                        output.text,
                        originalInput: draftRequest,
                        fallback: effectiveInput,
                        mode: .aiNatural,
                        isSpeakToEdit: true
                    )
                    self.localAIEngineLabel = output.engineLabel
                    self.completeDelivery(
                        raw: raw,
                        finalText: validated.text,
                        mode: currentConfig.polishMode,
                        usedLocalAI: validated.acceptedAI
                    )
                case .failure:
                    self.completeDelivery(raw: raw, finalText: effectiveInput, mode: currentConfig.polishMode, usedLocalAI: false)
                }
            }
            return
        }

        // 3. Context-aware local AI polishing
        if currentConfig.polishMode.usesLocalAI {
            phase = .polishing
            if currentConfig.showFloatingHUD { showOrUpdateHUD() }
            let prompt = VoiceDictationTextCleaner.buildPolishPrompt(
                rawText: effectiveInput,
                mode: currentConfig.polishMode,
                language: currentConfig.language,
                vocabulary: vocabulary,
                appContext: ctxSnapshot.context,
                autoFormatLists: currentConfig.autoFormatLists,
                surroundingContext: currentConfig.enableSurroundingContext ? precedingContext : nil,
                windowHint: ctxSnapshot.windowHint
            )
            let instructions = VoiceDictationTextCleaner.buildPolishInstructions(
                mode: currentConfig.polishMode,
                language: currentConfig.language,
                appContext: ctxSnapshot.context,
                sampleText: effectiveInput,
                isSpeakToEdit: false
            )
            AIPlaylistLLMClient.polishTextLocally(
                prompt: prompt,
                instructions: instructions,
                preferredOllamaModel: prefModel.isEmpty ? nil : prefModel,
                customOpenAIEndpoint: customEndpoint
            ) { [weak self] result in
                guard let self, self.sessionToken == token, self.phase == .polishing else { return }
                self.surroundingContextText = nil
                let finalText: String
                let usedAI: Bool
                switch result {
                case .success(let output):
                    let validated = VoiceDictationTextCleaner.validateAndSanitizeAIOutput(
                        output.text,
                        originalInput: effectiveInput,
                        fallback: effectiveInput,
                        mode: currentConfig.polishMode,
                        isSpeakToEdit: false
                    )
                    finalText = validated.text
                    self.localAIEngineLabel = output.engineLabel
                    usedAI = validated.acceptedAI
                case .failure:
                    finalText = effectiveInput
                    usedAI = false
                }
                self.completeDelivery(raw: raw, finalText: finalText, mode: currentConfig.polishMode, usedLocalAI: usedAI)
            }
        } else {
            surroundingContextText = nil
            completeDelivery(raw: raw, finalText: effectiveInput, mode: currentConfig.polishMode, usedLocalAI: false)
        }
    }

    func cancelDictation() {
        pendingStartToken = nil
        finalizeWork?.cancel()
        finalizeWork = nil
        sessionToken = UUID()
        isHoldToTalkSession = false
        audioDucker.restoreIfNeeded()
        teardownAudioAndRecognition(keepHUD: false)
        phase = .idle
        liveTranscript = ""
        audioLevel = 0
        targetAppPID = nil
        speakToEditSelection = nil
        speakToEditSelectionLength = 0
        surroundingContextText = nil
        hideHUD()
    }

    // MARK: - Permissions & Engine Setup

    private func ensurePermissionsThenBegin(startToken: UUID) {
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)

        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch micStatus {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.pendingStartToken == startToken else { return }
                    self.micAuthorized = granted
                    if granted {
                        self.ensureSpeechPermissionThenBegin(startToken: startToken)
                    } else {
                        self.pendingStartToken = nil
                        self.isHoldToTalkSession = false
                        self.lastError = strings.errorMicDenied
                    }
                }
            }
        case .authorized:
            micAuthorized = true
            ensureSpeechPermissionThenBegin(startToken: startToken)
        case .denied, .restricted:
            pendingStartToken = nil
            isHoldToTalkSession = false
            micAuthorized = false
            lastError = strings.errorMicDenied
        @unknown default:
            pendingStartToken = nil
            isHoldToTalkSession = false
            lastError = strings.errorMicDenied
        }
    }

    private func ensureSpeechPermissionThenBegin(startToken: UUID) {
        guard pendingStartToken == startToken, sessionToken == startToken else { return }
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        switch speechStatus {
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self, self.pendingStartToken == startToken, self.sessionToken == startToken else { return }
                    self.speechAuthorized = (status == .authorized)
                    if status == .authorized {
                        self.beginAudioRecognition(token: startToken)
                    } else {
                        self.pendingStartToken = nil
                        self.isHoldToTalkSession = false
                        self.lastError = strings.errorSpeechDenied
                    }
                }
            }
        case .authorized:
            speechAuthorized = true
            beginAudioRecognition(token: startToken)
        case .denied, .restricted:
            pendingStartToken = nil
            isHoldToTalkSession = false
            speechAuthorized = false
            lastError = strings.errorSpeechDenied
        @unknown default:
            pendingStartToken = nil
            isHoldToTalkSession = false
            lastError = strings.errorSpeechDenied
        }
    }

    private func beginAudioRecognition(token: UUID) {
        let locale = config.language.resolvedLocale()
        sessionToken = token

        if #available(macOS 26.0, *), config.speechEngine != .legacySFSpeech {
            beginModernSpeechAnalyzer(locale: locale, token: token)
            return
        }

        beginLegacySFSpeechRecognition(locale: locale, token: token)
    }

    @available(macOS 26.0, *)
    private func beginModernSpeechAnalyzer(locale: Locale, token: UUID) {
        let vocabulary = config.vocabularyTerms
        let allowLegacyFallback = (config.speechEngine == .auto)
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)

        let session = ModernSpeechAnalyzerSession(
            locale: locale,
            vocabulary: vocabulary,
            onTranscript: { [weak self] text in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sessionToken == token,
                          (self.phase == .listening || self.finalizeWork != nil) else { return }
                    if !text.isEmpty {
                        self.liveTranscript = text
                        self.hasDetectedSpeech = true
                        self.lastSpeechActivityDate = Date()
                    }
                }
            },
            onAudioLevel: { [weak self] level in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sessionToken == token, self.phase == .listening else { return }
                    self.audioLevel = self.audioLevel * 0.65 + level * 0.35
                    if level > 0.14 {
                        self.lastSpeechActivityDate = Date()
                    }
                }
            }
        )

        modernSession = session
        isUsingOnDevice = true
        activeSpeechEngineBadge = "SpeechAnalyzer"
        liveTranscript = ""
        audioLevel = 0
        hasDetectedSpeech = false
        lastSpeechActivityDate = Date()

        Task { [weak self] in
            do {
                try await session.start()
                await MainActor.run { [weak self] in
                    guard let self, self.sessionToken == token, self.pendingStartToken == token else {
                        session.cancel()
                        return
                    }
                    self.pendingStartToken = nil
                    self.phase = .listening
                    if self.config.playFeedbackSounds {
                        NSSound(named: NSSound.Name("Tink"))?.play()
                    }
                    if self.config.autoDuckMediaWhileListening {
                        // Brief delay so start chime finishes before muting background media
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                            guard let self, self.sessionToken == token, self.phase == .listening else { return }
                            self.audioDucker.duckIfNeeded()
                        }
                    }
                    self.installEscapeMonitors()
                    if self.config.showFloatingHUD {
                        self.showOrUpdateHUD()
                    }
                    if !self.isHoldToTalkSession {
                        self.startSilenceMonitor(token: token)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    session.cancel()
                    guard let self, self.sessionToken == token, self.pendingStartToken == token else { return }
                    self.modernSession = nil
                    if error is CancellationError {
                        self.pendingStartToken = nil
                        self.isHoldToTalkSession = false
                        self.phase = .idle
                        self.hideHUD()
                        return
                    }
                    if allowLegacyFallback {
                        self.beginLegacySFSpeechRecognition(locale: locale, token: token)
                    } else {
                        self.pendingStartToken = nil
                        self.isHoldToTalkSession = false
                        self.lastError = "\(strings.errorRecognizerUnavailable) (\(error.localizedDescription))"
                        self.phase = .idle
                        self.hideHUD()
                    }
                }
            }
        }
    }

    private func beginLegacySFSpeechRecognition(locale: Locale, token: UUID) {
        guard sessionToken == token else { return }
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            pendingStartToken = nil
            isHoldToTalkSession = false
            lastError = strings.errorRecognizerUnavailable
            return
        }

        let supportsOnDevice = recognizer.supportsOnDeviceRecognition
        if config.requireOnDeviceOnly && !supportsOnDevice {
            pendingStartToken = nil
            isHoldToTalkSession = false
            lastError = strings.errorOnDeviceUnavailable
            return
        }

        sessionToken = token
        speechRecognizer = recognizer
        isUsingOnDevice = supportsOnDevice
        activeSpeechEngineBadge = "SFSpeech"
        liveTranscript = ""
        audioLevel = 0
        hasDetectedSpeech = false
        lastSpeechActivityDate = Date()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = config.vocabularyTerms
        if supportsOnDevice {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            pendingStartToken = nil
            isHoldToTalkSession = false
            lastError = strings.errorRecognizerUnavailable
            teardownAudioAndRecognition(keepHUD: false)
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, weak request] buffer, _ in
            request?.append(buffer)
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { return }
            var sumSq: Float = 0
            for i in 0..<frameLength {
                let sample = channelData[i]
                sumSq += sample * sample
            }
            let rms = sqrt(sumSq / Float(frameLength))
            let level = VoiceDictationTextCleaner.normalizedAudioLevel(rms: rms)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sessionToken == token, self.phase == .listening else { return }
                self.audioLevel = self.audioLevel * 0.65 + level * 0.35
                if level > 0.14 {
                    self.lastSpeechActivityDate = Date()
                }
            }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            pendingStartToken = nil
            isHoldToTalkSession = false
            lastError = error.localizedDescription
            teardownAudioAndRecognition(keepHUD: false)
            return
        }

        pendingStartToken = nil
        audioEngine = engine
        phase = .listening
        if config.playFeedbackSounds {
            NSSound(named: NSSound.Name("Tink"))?.play()
        }
        if config.autoDuckMediaWhileListening {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                guard let self, self.sessionToken == token, self.phase == .listening else { return }
                self.audioDucker.duckIfNeeded()
            }
        }
        installEscapeMonitors()
        if config.showFloatingHUD {
            showOrUpdateHUD()
        }
        if !isHoldToTalkSession {
            startSilenceMonitor(token: token)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sessionToken == token else { return }
                if let result, (self.phase == .listening || self.finalizeWork != nil) {
                    let transcript = result.bestTranscription.formattedString
                    if !transcript.isEmpty {
                        self.liveTranscript = transcript
                        self.hasDetectedSpeech = true
                        self.lastSpeechActivityDate = Date()
                    }
                    if result.isFinal {
                        if self.finalizeWork != nil {
                            self.proceedToPolishAndDeliver(token: token)
                        } else if self.phase == .listening {
                            self.finishDictation()
                        }
                        return
                    }
                }
                if let error {
                    if self.finalizeWork != nil {
                        self.proceedToPolishAndDeliver(token: token)
                    } else if self.phase == .listening {
                        if !self.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.finishDictation()
                        } else {
                            self.lastError = error.localizedDescription
                            self.cancelDictation()
                        }
                    }
                }
            }
        }
    }

    private func startSilenceMonitor(token: UUID) {
        silenceTimer?.invalidate()
        let threshold = config.sanitizedSilenceSeconds
        guard threshold > 0 else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.sessionToken == token, self.phase == .listening else { return }
            guard self.hasDetectedSpeech,
                  !self.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if Date().timeIntervalSince(self.lastSpeechActivityDate) >= threshold {
                self.finishDictation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        silenceTimer = timer
    }

    private func teardownAudioAndRecognition(keepHUD: Bool) {
        silenceTimer?.invalidate()
        silenceTimer = nil
        removeEscapeMonitors()
        audioDucker.restoreIfNeeded()

        if #available(macOS 26.0, *), let session = modernSession as? ModernSpeechAnalyzerSession {
            session.cancel()
        }
        modernSession = nil

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        recognitionTask?.cancel()
        recognitionTask = nil
        speechRecognizer = nil
        audioLevel = 0
        if !keepHUD {
            hideHUD()
        }
    }

    private func completeDelivery(raw: String, finalText: String, mode: VoiceDictationPolishMode, usedLocalAI: Bool) {
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        phase = .idle
        liveTranscript = ""
        isHoldToTalkSession = false
        hideHUD()

        let duration = max(1.0, Date().timeIntervalSince(sessionStartedAt ?? Date()))
        sessionStartedAt = nil
        stats.record(text: finalText, speakingSeconds: duration)
        persistStats()

        let item = VoiceDictationHistoryItem(
            rawText: raw,
            finalText: finalText,
            polishMode: mode,
            usedLocalAI: usedLocalAI
        )
        history.insert(item, at: 0)
        if history.count > 20 {
            history = Array(history.prefix(20))
        }

        if config.playFeedbackSounds {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }

        let expectedPID = targetAppPID
        targetAppPID = nil
        let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let targetMatches = (expectedPID != nil) && (currentPID == expectedPID)
        let canAutoPaste = config.deliveryMode == .autoPaste && AXIsProcessTrusted() && targetMatches

        if canAutoPaste {
            let started = TransientPaste.shared.paste(
                finalText,
                didPostShortcut: { [weak self] in
                    self?.statusBanner = strings.noticePastedTitle
                },
                didFail: { [weak self] in
                    self?.copyToPasteboard(finalText)
                    self?.statusBanner = strings.noticeCopiedTitle
                }
            )
            if !started {
                copyToPasteboard(finalText)
                statusBanner = strings.noticeCopiedTitle
            }
        } else {
            copyToPasteboard(finalText)
            statusBanner = strings.noticeCopiedTitle
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - Accessibility Context Readers (Read-Only, Skips Password Fields)

    private static func readFocusedWindowTitle(pid: pid_t) -> String? {
        let appEl = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else { return nil }
        let winEl = winRef as! AXUIElement
        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(winEl, kAXTitleAttribute as CFString, &titleRef) == .success,
              let title = titleRef as? String else { return nil }
        return title
    }

    /// Atomically fetches the focused `AXUIElement` once, enforces fail-closed password/secure-field
    /// exclusion on that exact element handle (zero TOCTOU between check and read), and reads either
    /// selected text (for Speak-to-Edit) or short preceding cursor text (for context-aware polish).
    private static func readSafeFocusedSelectionAndPrecedingContext(
        pid: pid_t,
        wantSelection: Bool,
        wantPreceding: Bool,
        maxChars: Int
    ) -> (selected: String?, preceding: String?) {
        guard wantSelection || wantPreceding else { return (nil, nil) }
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.35)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef else { return (nil, nil) }
        let elem = focusedRef as! AXUIElement
        AXUIElementSetMessagingTimeout(elem, 0.35)

        // Fail-closed password / secure-field check bound to this exact AXUIElement handle.
        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String else {
            return (nil, nil)
        }
        if role.localizedCaseInsensitiveContains("secure") || role.localizedCaseInsensitiveContains("password") {
            return (nil, nil)
        }
        var subroleRef: CFTypeRef?
        let subroleStatus = AXUIElementCopyAttributeValue(elem, kAXSubroleAttribute as CFString, &subroleRef)
        if subroleStatus == .success, let subrole = subroleRef as? String {
            if subrole.localizedCaseInsensitiveContains("secure") || subrole.localizedCaseInsensitiveContains("password") {
                return (nil, nil)
            }
        } else if subroleStatus != .attributeUnsupported && subroleStatus != .noValue {
            return (nil, nil)
        }

        // 1. Read highlighted selection directly from the verified element handle.
        var selectedText: String?
        if wantSelection {
            var selRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(elem, kAXSelectedTextAttribute as CFString, &selRef) == .success,
               let raw = selRef as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { selectedText = trimmed }
            }
            if selectedText == nil {
                var markerRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(elem, "AXSelectedTextMarkerRange" as CFString, &markerRef) == .success,
                   let marker = markerRef {
                    var strRef: CFTypeRef?
                    if AXUIElementCopyParameterizedAttributeValue(elem, "AXStringForTextMarkerRange" as CFString, marker, &strRef) == .success,
                       let raw = strRef as? String {
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { selectedText = trimmed }
                    }
                }
            }
        }

        // 2. If no selection, read short preceding cursor text only for allowlisted text-editing roles.
        var precedingText: String?
        let allowedTextRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXWebArea"]
        if wantPreceding && (selectedText?.isEmpty ?? true) && allowedTextRoles.contains(role) {
            var valueRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(elem, kAXValueAttribute as CFString, &valueRef) == .success,
               let fullText = valueRef as? String,
               !fullText.isEmpty {
                var rangeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(elem, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
                   let rangeVal = rangeRef,
                   CFGetTypeID(rangeVal) == AXValueGetTypeID() {
                    var cfRange = CFRange(location: 0, length: 0)
                    if AXValueGetValue(rangeVal as! AXValue, .cfRange, &cfRange), cfRange.location > 0 {
                        let ns = fullText as NSString
                        let endLoc = min(ns.length, cfRange.location)
                        let startLoc = max(0, endLoc - maxChars)
                        let slice = ns.substring(with: NSRange(location: startLoc, length: endLoc - startLoc))
                        let trimmed = slice.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { precedingText = trimmed }
                    }
                }
                if precedingText == nil {
                    let trimmed = String(fullText.suffix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { precedingText = trimmed }
                }
            }
        }

        return (selectedText, precedingText)
    }

    // MARK: - Escape Key Cancellation

    private func installEscapeMonitors() {
        removeEscapeMonitors()
        escapeLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancelDictation()
                return nil
            }
            return event
        }
        escapeGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                DispatchQueue.main.async { self?.cancelDictation() }
            }
        }
    }

    private func removeEscapeMonitors() {
        if let local = escapeLocalMonitor {
            NSEvent.removeMonitor(local)
            escapeLocalMonitor = nil
        }
        if let global = escapeGlobalMonitor {
            NSEvent.removeMonitor(global)
            escapeGlobalMonitor = nil
        }
    }

    // MARK: - Floating Non-Activating Live HUD

    private func showOrUpdateHUD() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let panelWidth: CGFloat = 470
        let panelHeight: CGFloat = 98

        if hudWindow == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.contentView = NSHostingView(rootView: VoiceDictationHUDView(service: self))
            hudWindow = panel
        }

        if let panel = hudWindow, let screen {
            let visible = screen.visibleFrame
            let x = visible.midX - panelWidth / 2
            let y = visible.minY + 42
            panel.setFrame(NSRect(x: x, y: y, width: panelWidth, height: panelHeight), display: true)
            panel.orderFrontRegardless()
        }
    }

    private func hideHUD() {
        hudWindow?.orderOut(nil)
    }

    private func persistConfig() {
        if let data = config.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.voiceDictationConfig)
        }
    }

    private func persistStats() {
        if let data = stats.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.voiceDictationStats)
        }
    }
}

// MARK: - Safe Reversible Output Audio Ducker

private final class VoiceDictationAudioDucker {
    private var didMuteOutput = false
    private var mutedDeviceID: AudioDeviceID = 0

    func duckIfNeeded() {
        guard !didMuteOutput else { return }
        guard let devID = defaultOutputDeviceID(),
              let alreadyMuted = readMute(deviceID: devID),
              !alreadyMuted else {
            return
        }
        if setMute(deviceID: devID, muted: true) {
            didMuteOutput = true
            mutedDeviceID = devID
        }
    }

    func restoreIfNeeded() {
        guard didMuteOutput else { return }
        let devID = mutedDeviceID
        didMuteOutput = false
        mutedDeviceID = 0
        if devID != 0 {
            _ = setMute(deviceID: devID, muted: false)
        }
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }

    private func readMute(deviceID: AudioDeviceID) -> Bool? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : nil
    }

    private func setMute(deviceID: AudioDeviceID, muted: Bool) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(deviceID, &addr),
              AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
              settable.boolValue else { return false }
        var val: UInt32 = muted ? 1 : 0
        let status = AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
        return status == noErr
    }
}

// MARK: - macOS 26 Modern SpeechAnalyzer Streaming Session

@available(macOS 26.0, *)
private final class ModernSpeechAnalyzerSession: @unchecked Sendable {
    enum SessionError: LocalizedError {
        case localeUnsupported
        case assetNotInstalled
        case audioFormatUnavailable

        var errorDescription: String? {
            switch self {
            case .localeUnsupported: return "Locale is not supported by SpeechTranscriber."
            case .assetNotInstalled: return "SpeechTranscriber on-device asset is not installed."
            case .audioFormatUnavailable: return "Could not configure audio input format."
            }
        }
    }

    private let locale: Locale
    private let vocabulary: [String]
    private let onTranscript: (String) -> Void
    private let onAudioLevel: (Double) -> Void

    private let stateLock = NSLock()
    /// Serializes every `AVAudioEngine` lifecycle operation (`installTap`, `prepare`, `start`, `removeTap`, `stop`)
    /// so async `start()` on the cooperative pool can never race with `cancel()` / `finishAndCollect()` on main.
    private let audioEngineQueue = DispatchQueue(label: "com.wmyung.macsuite.voice-dictation.audio-engine")
    private var finalizedSegments: [String] = []
    private var volatileSegment: String = ""
    private var isStopped = false

    private var audioEngine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    init(
        locale: Locale,
        vocabulary: [String],
        onTranscript: @escaping (String) -> Void,
        onAudioLevel: @escaping (Double) -> Void
    ) {
        self.locale = locale
        self.vocabulary = vocabulary
        self.onTranscript = onTranscript
        self.onAudioLevel = onAudioLevel
    }

    private func isCancelled() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isStopped
    }

    private func registerPendingSession(
        analyzer: SpeechAnalyzer,
        continuation: AsyncStream<AnalyzerInput>.Continuation,
        resultsTask: Task<Void, Never>
    ) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if isStopped { return false }
        self.analyzer = analyzer
        self.inputContinuation = continuation
        self.resultsTask = resultsTask
        return true
    }

    func start() async throws {
        guard !isCancelled() else { throw CancellationError() }
        guard let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw SessionError.localeUnsupported
        }
        guard !isCancelled() else { throw CancellationError() }
        let transcriber = SpeechTranscriber(locale: supportedLocale, preset: .progressiveTranscription)

        let assetStatus = await AssetInventory.status(forModules: [transcriber])
        guard !isCancelled() else { throw CancellationError() }
        if assetStatus == .unsupported {
            throw SessionError.localeUnsupported
        }
        if assetStatus != .installed {
            if let installRequest = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                guard !isCancelled() else { throw CancellationError() }
                try await installRequest.downloadAndInstall()
            } else {
                throw SessionError.assetNotInstalled
            }
        }
        guard !isCancelled() else { throw CancellationError() }

        let engine = AVAudioEngine()
        let inputFormat: AVAudioFormat = audioEngineQueue.sync {
            engine.inputNode.outputFormat(forBus: 0)
        }
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            throw SessionError.audioFormatUnavailable
        }

        let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber],
            considering: inputFormat
        ) ?? inputFormat
        guard !isCancelled() else { throw CancellationError() }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let ctx = AnalysisContext()
            ctx.contextualStrings[.general] = vocabulary
            try? await analyzer.setContext(ctx)
        }
        guard !isCancelled() else {
            await analyzer.cancelAndFinishNow()
            throw CancellationError()
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        let resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { break }
                    let piece = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let combined = self.updateTranscript(piece: piece, isFinal: result.isFinal)
                    self.onTranscript(combined)
                }
            } catch {
                // Stream closed or cancelled cleanly.
            }
        }

        let registered = registerPendingSession(
            analyzer: analyzer,
            continuation: continuation,
            resultsTask: resultsTask
        )

        if !registered {
            resultsTask.cancel()
            continuation.finish()
            await analyzer.cancelAndFinishNow()
            throw CancellationError()
        }

        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            resultsTask.cancel()
            continuation.finish()
            await analyzer.cancelAndFinishNow()
            stopAudioAndCloseInput()
            throw error
        }

        guard !isCancelled() else {
            cancel()
            throw CancellationError()
        }

        let needsConversion = (inputFormat != targetFormat)
        let converter = needsConversion ? AVAudioConverter(from: inputFormat, to: targetFormat) : nil
        let levelCallback = self.onAudioLevel

        do {
            try audioEngineQueue.sync {
                guard !self.isCancelled() else { throw CancellationError() }
                let inputNode = engine.inputNode
                inputNode.removeTap(onBus: 0)
                inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
                    if let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                        let count = Int(buffer.frameLength)
                        var sumSq: Float = 0
                        for i in 0..<count {
                            let s = channelData[i]
                            sumSq += s * s
                        }
                        let rms = sqrt(sumSq / Float(count))
                        levelCallback(VoiceDictationTextCleaner.normalizedAudioLevel(rms: rms))
                    }

                    if let converter {
                        let ratio = targetFormat.sampleRate / max(inputFormat.sampleRate, 1)
                        let capacity = AVAudioFrameCount(max(1, ceil(Double(buffer.frameLength) * ratio) + 64))
                        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
                        var provided = false
                        var convError: NSError?
                        let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
                            if provided {
                                outStatus.pointee = .noDataNow
                                return nil
                            }
                            provided = true
                            outStatus.pointee = .haveData
                            return buffer
                        }
                        if (status == .haveData || status == .inputRanDry), convError == nil, outBuffer.frameLength > 0 {
                            continuation.yield(AnalyzerInput(buffer: outBuffer))
                        }
                    } else if let copy = Self.copyPCMBuffer(buffer) {
                        continuation.yield(AnalyzerInput(buffer: copy))
                    }
                }
                do {
                    engine.prepare()
                    try engine.start()
                } catch {
                    inputNode.removeTap(onBus: 0)
                    engine.stop()
                    throw error
                }
                if self.isCancelled() {
                    inputNode.removeTap(onBus: 0)
                    engine.stop()
                    throw CancellationError()
                }
                self.audioEngine = engine
            }
        } catch {
            cancel()
            throw error
        }
    }

    func finishAndCollect(completion: @escaping (String?) -> Void) {
        stopAudioAndCloseInput()
        stateLock.lock()
        let activeAnalyzer = analyzer
        let activeResultsTask = resultsTask
        analyzer = nil
        resultsTask = nil
        stateLock.unlock()
        Task { [weak self] in
            if let activeAnalyzer {
                try? await activeAnalyzer.finalizeAndFinishThroughEndOfInput()
            }
            if let activeResultsTask {
                _ = await activeResultsTask.value
            }
            completion(self?.currentCombinedTranscript())
        }
    }

    func cancel() {
        stopAudioAndCloseInput()
        stateLock.lock()
        let taskToCancel = resultsTask
        resultsTask = nil
        let activeAnalyzer = analyzer
        analyzer = nil
        stateLock.unlock()

        taskToCancel?.cancel()
        if let activeAnalyzer {
            Task {
                await activeAnalyzer.cancelAndFinishNow()
            }
        }
    }

    private func stopAudioAndCloseInput() {
        stateLock.lock()
        isStopped = true
        let continuation = inputContinuation
        inputContinuation = nil
        stateLock.unlock()

        audioEngineQueue.sync {
            if let engine = self.audioEngine {
                self.audioEngine = nil
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        }
        continuation?.finish()
    }

    private func updateTranscript(piece: String, isFinal: Bool) -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        if isFinal {
            if !piece.isEmpty {
                finalizedSegments.append(piece)
            }
            volatileSegment = ""
        } else {
            volatileSegment = piece
        }
        return Self.joinSegments(finalizedSegments, volatile: volatileSegment)
    }

    private func currentCombinedTranscript() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return Self.joinSegments(finalizedSegments, volatile: volatileSegment)
    }

    private static func joinSegments(_ finalized: [String], volatile: String) -> String {
        var parts = finalized
        if !volatile.isEmpty {
            parts.append(volatile)
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func copyPCMBuffer(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return nil
        }
        copy.frameLength = buffer.frameLength
        let srcList = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let dstList = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard srcList.count == dstList.count else { return nil }
        for i in 0..<srcList.count {
            guard let srcData = srcList[i].mData, let dstData = dstList[i].mData else { continue }
            let byteCount = Int(min(srcList[i].mDataByteSize, dstList[i].mDataByteSize))
            memcpy(dstData, srcData, byteCount)
            dstList[i].mDataByteSize = UInt32(byteCount)
        }
        return copy
    }
}

// MARK: - Live Floating HUD View

private struct VoiceDictationHUDView: View {
    @ObservedObject var service: VoiceDictationService
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let strings = FeatureStrings.voiceDictation(l10n.language)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if service.phase == .polishing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    waveformBars
                }

                Text(service.phase == .polishing
                     ? strings.hudPolishing
                     : (service.isHoldToTalkSession ? strings.hudHoldToTalk : strings.hudListening))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                if service.speakToEditSelectionLength > 0 {
                    Text(String(format: strings.hudSpeakToEditFormat, service.speakToEditSelectionLength))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.20), in: Capsule())
                        .foregroundStyle(.purple)
                } else if !service.activeContextBadge.isEmpty {
                    Text(service.activeContextBadge)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }

                if service.isUsingOnDevice {
                    Text(service.activeSpeechEngineBadge.isEmpty ? strings.hudOnDeviceBadge : service.activeSpeechEngineBadge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                }

                Spacer(minLength: 4)

                if service.phase == .listening && !service.isHoldToTalkSession {
                    Button(strings.hudDoneButton) {
                        service.finishDictation()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

                Button {
                    service.cancelDictation()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(strings.cancelButton)
            }

            Text(service.liveTranscript.isEmpty ? "…" : service.liveTranscript)
                .font(.system(size: 12))
                .foregroundStyle(service.liveTranscript.isEmpty ? .tertiary : .secondary)
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 470, height: 98)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    private var waveformBars: some View {
        let level = service.audioLevel
        let multipliers: [Double] = [0.45, 0.85, 1.0, 0.72, 0.4]
        return HStack(spacing: 2.5) {
            ForEach(0..<multipliers.count, id: \.self) { idx in
                let h = max(4, min(18, 4 + level * 16 * multipliers[idx]))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: h)
            }
        }
        .frame(height: 18)
        .animation(.easeOut(duration: 0.09), value: level)
    }
}
