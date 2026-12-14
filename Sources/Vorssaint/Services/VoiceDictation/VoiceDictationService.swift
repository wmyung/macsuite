// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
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
        }
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var liveTranscript: String = ""
    @Published private(set) var audioLevel: Double = 0.0
    @Published private(set) var isUsingOnDevice: Bool = false
    @Published private(set) var shortcutRegistrationFailed = false
    @Published private(set) var lastError: String?
    @Published private(set) var statusBanner: String?
    @Published private(set) var localAIEngineLabel: String?
    @Published private(set) var history: [VoiceDictationHistoryItem] = []

    @Published private(set) var micAuthorized = false
    @Published private(set) var speechAuthorized = false
    @Published private(set) var accessibilityAuthorized = false

    private let hotkey = QuickToolHotkey(id: 64)
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?

    private var sessionToken = UUID()
    private var pendingStartToken: UUID?
    private var targetAppPID: pid_t?
    private var finalizeWork: DispatchWorkItem?
    private var hasDetectedSpeech = false
    private var lastSpeechActivityDate = Date()
    private var silenceTimer: Timer?
    private var escapeGlobalMonitor: Any?
    private var escapeLocalMonitor: Any?
    private var hudWindow: NSPanel?
    private var sleepObserver: NSObjectProtocol?

    private init() {
        self.config = VoiceDictationConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.voiceDictationConfig))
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
        refreshPermissionsAndAIStatus()
    }

    func syncWithPreferences() {
        let available = AppFeature.voiceDictation.isAvailable
        let enabled = available && UserDefaults.standard.bool(forKey: DefaultsKey.voiceDictationEnabled)
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.voiceDictationShortcut, fallback: .voiceDictationDefault)
        shortcutRegistrationFailed = !hotkey.sync(
            enabled: enabled,
            shortcut: shortcut,
            storageKey: DefaultsKey.voiceDictationShortcut
        )
        if !available {
            cancelDictation()
        }
    }

    func suspend() {
        hotkey.unregister()
    }

    func refreshPermissionsAndAIStatus() {
        micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speechAuthorized = SFSpeechRecognizer.authorizationStatus() == .authorized
        accessibilityAuthorized = AXIsProcessTrusted()
        AIPlaylistLLMClient.probeLocalTextEngine { [weak self] label in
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

    func copyHistoryItem(_ item: VoiceDictationHistoryItem) {
        copyToPasteboard(item.finalText)
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        statusBanner = strings.noticeCopiedTitle
    }

    // MARK: - Dictation Lifecycle

    func toggleDictation() {
        guard AppFeature.voiceDictation.isAvailable else { return }
        switch phase {
        case .idle:
            startDictation()
        case .listening:
            finishDictation()
        case .polishing:
            cancelDictation()
        }
    }

    func startDictation() {
        guard phase == .idle, pendingStartToken == nil, AppFeature.voiceDictation.isAvailable else { return }
        lastError = nil
        statusBanner = nil
        targetAppPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let startToken = UUID()
        pendingStartToken = startToken
        ensurePermissionsThenBegin(startToken: startToken)
    }

    func finishDictation() {
        guard phase == .listening else { return }
        // Stop microphone input & close audio request first, then allow a brief grace window
        // for Apple Speech to flush the final spoken words before cancelling the task.
        silenceTimer?.invalidate()
        silenceTimer = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        audioLevel = 0
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        let token = sessionToken
        finalizeWork?.cancel()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.60, execute: work)
    }

    private func proceedToPolishAndDeliver(token: UUID) {
        guard sessionToken == token else { return }
        finalizeWork?.cancel()
        finalizeWork = nil
        let raw = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        teardownAudioAndRecognition(keepHUD: !raw.isEmpty)

        guard !raw.isEmpty else {
            phase = .idle
            hideHUD()
            return
        }

        let currentConfig = config
        let vocabulary = currentConfig.vocabularyTerms
        let ruleCleaned: String
        switch currentConfig.polishMode {
        case .raw:
            ruleCleaned = raw
        default:
            ruleCleaned = VoiceDictationTextCleaner.cleanRuleBased(raw, vocabulary: vocabulary)
        }

        if currentConfig.polishMode.usesLocalAI {
            phase = .polishing
            if currentConfig.showFloatingHUD {
                showOrUpdateHUD()
            }
            let prompt = VoiceDictationTextCleaner.buildPolishPrompt(
                rawText: ruleCleaned.isEmpty ? raw : ruleCleaned,
                mode: currentConfig.polishMode,
                language: currentConfig.language,
                vocabulary: vocabulary
            )
            let instructions = "You are a strict offline dictation text editor. Return only the cleaned final text."
            AIPlaylistLLMClient.polishTextLocally(prompt: prompt, instructions: instructions) { [weak self] result in
                guard let self, self.sessionToken == token, self.phase == .polishing else { return }
                let finalText: String
                let usedAI: Bool
                switch result {
                case .success(let output):
                    finalText = VoiceDictationTextCleaner.sanitizeAIOutput(
                        output.text,
                        fallback: ruleCleaned.isEmpty ? raw : ruleCleaned
                    )
                    self.localAIEngineLabel = output.engineLabel
                    usedAI = true
                case .failure:
                    finalText = ruleCleaned.isEmpty ? raw : ruleCleaned
                    usedAI = false
                }
                self.completeDelivery(raw: raw, finalText: finalText, mode: currentConfig.polishMode, usedLocalAI: usedAI)
            }
        } else {
            completeDelivery(raw: raw, finalText: ruleCleaned.isEmpty ? raw : ruleCleaned, mode: currentConfig.polishMode, usedLocalAI: false)
        }
    }

    func cancelDictation() {
        pendingStartToken = nil
        finalizeWork?.cancel()
        finalizeWork = nil
        sessionToken = UUID()
        teardownAudioAndRecognition(keepHUD: false)
        phase = .idle
        liveTranscript = ""
        audioLevel = 0
        targetAppPID = nil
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
                        self.lastError = strings.errorMicDenied
                    }
                }
            }
        case .authorized:
            micAuthorized = true
            ensureSpeechPermissionThenBegin(startToken: startToken)
        case .denied, .restricted:
            pendingStartToken = nil
            micAuthorized = false
            lastError = strings.errorMicDenied
        @unknown default:
            pendingStartToken = nil
            lastError = strings.errorMicDenied
        }
    }

    private func ensureSpeechPermissionThenBegin(startToken: UUID) {
        guard pendingStartToken == startToken else { return }
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        switch speechStatus {
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self, self.pendingStartToken == startToken else { return }
                    self.speechAuthorized = (status == .authorized)
                    if status == .authorized {
                        self.pendingStartToken = nil
                        self.beginAudioRecognition()
                    } else {
                        self.pendingStartToken = nil
                        self.lastError = strings.errorSpeechDenied
                    }
                }
            }
        case .authorized:
            speechAuthorized = true
            pendingStartToken = nil
            beginAudioRecognition()
        case .denied, .restricted:
            pendingStartToken = nil
            speechAuthorized = false
            lastError = strings.errorSpeechDenied
        @unknown default:
            pendingStartToken = nil
            lastError = strings.errorSpeechDenied
        }
    }

    private func beginAudioRecognition() {
        let strings = FeatureStrings.voiceDictation(L10n.shared.language)
        let locale = config.language.resolvedLocale()
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            lastError = strings.errorRecognizerUnavailable
            return
        }

        let supportsOnDevice = recognizer.supportsOnDeviceRecognition
        if config.requireOnDeviceOnly && !supportsOnDevice {
            lastError = strings.errorOnDeviceUnavailable
            return
        }

        let token = UUID()
        sessionToken = token
        speechRecognizer = recognizer
        isUsingOnDevice = supportsOnDevice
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
            lastError = error.localizedDescription
            teardownAudioAndRecognition(keepHUD: false)
            return
        }

        audioEngine = engine
        phase = .listening
        if config.playFeedbackSounds {
            NSSound(named: NSSound.Name("Tink"))?.play()
        }
        installEscapeMonitors()
        if config.showFloatingHUD {
            showOrUpdateHUD()
        }
        startSilenceMonitor(token: token)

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
                        // If we already captured spoken text, deliver it cleanly rather than dropping it.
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
        hideHUD()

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

    // MARK: - Escape Key Cancellation

    private func installEscapeMonitors() {
        removeEscapeMonitors()
        escapeLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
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
        let panelWidth: CGFloat = 420
        let panelHeight: CGFloat = 92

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
}

private struct VoiceDictationHUDView: View {
    @ObservedObject var service: VoiceDictationService
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let strings = FeatureStrings.voiceDictation(l10n.language)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if service.phase == .polishing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    waveformBars
                }

                Text(service.phase == .polishing ? strings.hudPolishing : strings.hudListening)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                if service.isUsingOnDevice {
                    Text(strings.hudOnDeviceBadge)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.18), in: Capsule())
                        .foregroundStyle(.green)
                }

                Spacer(minLength: 4)

                if service.phase == .listening {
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
        .frame(width: 420, height: 92)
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
