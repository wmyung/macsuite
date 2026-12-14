// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct VoiceDictationSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = VoiceDictationService.shared
    @AppStorage(DefaultsKey.voiceDictationEnabled) private var enabled = false
    @AppStorage(DefaultsKey.voiceDictationShortcut)
    private var shortcutStorage = GlobalShortcut.voiceDictationDefault.storageValue

    private var strings: VoiceDictationStrings {
        FeatureStrings.voiceDictation(l10n.language)
    }

    private var currentShortcut: GlobalShortcut {
        GlobalShortcut(storageValue: shortcutStorage) ?? .voiceDictationDefault
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                controlCard
                recognitionCard
                polishCard
                permissionsAndAICard
                historyCard
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshPermissionsAndAIStatus()
        }
    }

    private var controlCard: some View {
        SettingsCard(title: strings.pageTitle) {
            Toggle(strings.enableToggle, isOn: $enabled)
                .onChange(of: enabled) { _, _ in
                    service.syncWithPreferences()
                }
            Text(strings.enableCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack {
                Text(strings.shortcutLabel)
                Spacer()
                ShortcutRecorderButton(
                    shortcut: currentShortcut,
                    isEnabled: enabled,
                    waitingTitle: l10n.s.shortcutPressKeys,
                    invalidAction: { NSSound.beep() },
                    captureAction: { captured in
                        shortcutStorage = captured.storageValue
                        service.syncWithPreferences()
                    }
                )
                .frame(width: 150)

                Button {
                    shortcutStorage = GlobalShortcut.voiceDictationDefault.storageValue
                    service.syncWithPreferences()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(currentShortcut == .voiceDictationDefault)
            }

            if enabled && service.shortcutRegistrationFailed {
                Text(strings.shortcutConflict)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Divider()

            HStack(spacing: 10) {
                if service.phase == .idle {
                    Button {
                        service.startDictation()
                    } label: {
                        Label(strings.startNowButton, systemImage: "mic.fill")
                    }
                    .buttonStyle(.borderedProminent)
                } else if service.phase == .listening {
                    Button {
                        service.finishDictation()
                    } label: {
                        Label(strings.stopNowButton, systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button(strings.cancelButton) {
                        service.cancelDictation()
                    }
                    .buttonStyle(.bordered)
                } else {
                    ProgressView().controlSize(.small)
                    Text(strings.hudPolishing)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button(strings.cancelButton) {
                        service.cancelDictation()
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if let banner = service.statusBanner {
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            if let err = service.lastError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recognitionCard: some View {
        SettingsCard(title: strings.recognitionSection) {
            HStack {
                Text(strings.languageLabel)
                Spacer()
                Picker("", selection: $service.config.language) {
                    ForEach(VoiceDictationLanguage.allCases) { lang in
                        Text(strings.languageName(lang, uiLanguage: l10n.language)).tag(lang)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }

            Toggle(strings.onDeviceOnlyToggle, isOn: $service.config.requireOnDeviceOnly)
            Text(strings.onDeviceOnlyCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(strings.silenceAutoStopLabel)
                Spacer()
                Picker("", selection: $service.config.autoStopSilenceSeconds) {
                    ForEach(VoiceDictationConfig.silenceOptions, id: \.self) { sec in
                        Text(strings.silenceLabel(sec, uiLanguage: l10n.language)).tag(sec)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }
        }
    }

    private var polishCard: some View {
        SettingsCard(title: strings.polishSection) {
            HStack {
                Text(strings.polishModeLabel)
                Spacer()
                Picker("", selection: $service.config.polishMode) {
                    ForEach(VoiceDictationPolishMode.allCases) { mode in
                        Text(strings.polishModeName(mode, uiLanguage: l10n.language)).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
            }

            HStack {
                Text(strings.deliveryModeLabel)
                Spacer()
                Picker("", selection: $service.config.deliveryMode) {
                    ForEach(VoiceDictationDeliveryMode.allCases) { mode in
                        Text(strings.deliveryModeName(mode, uiLanguage: l10n.language)).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
            }

            Toggle(strings.floatingHUDToggle, isOn: $service.config.showFloatingHUD)
            Toggle(strings.soundFeedbackToggle, isOn: $service.config.playFeedbackSounds)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(strings.vocabularyLabel)
                    .font(.callout.weight(.medium))
                TextField(strings.vocabularyPlaceholder, text: $service.config.customVocabulary)
                    .textFieldStyle(.roundedBorder)
                Text(strings.vocabularyCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var permissionsAndAICard: some View {
        SettingsCard(title: strings.permissionsSection) {
            permissionRow(
                label: strings.micPermissionLabel,
                granted: service.micAuthorized,
                action: { service.requestMicrophonePermission() },
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            )
            permissionRow(
                label: strings.speechPermissionLabel,
                granted: service.speechAuthorized,
                action: { service.requestSpeechPermission() },
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            )
            permissionRow(
                label: strings.accessibilityPermissionLabel,
                granted: service.accessibilityAuthorized,
                action: { service.requestAccessibilityPermission() },
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )

            Divider()

            HStack(spacing: 8) {
                Text(strings.localAIStatusLabel)
                Spacer()
                if let label = service.localAIEngineLabel {
                    Text(String(format: strings.localAIReadyFormat, label))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                } else {
                    Text(strings.localAIUnavailableFallback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private func permissionRow(label: String, granted: Bool, action: @escaping () -> Void, settingsURL: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            if granted {
                Label(strings.grantedLabel, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Text(strings.neededLabel)
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button(strings.requestButton, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(strings.openSettingsButton) {
                    if let url = URL(string: settingsURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
    }

    private var historyCard: some View {
        SettingsCard(title: strings.historySection) {
            if service.history.isEmpty {
                Text(strings.historyEmpty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Spacer()
                    Button(strings.clearHistoryButton) {
                        service.clearHistory()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }

                VStack(spacing: 8) {
                    ForEach(service.history.prefix(8)) { item in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.finalText)
                                    .font(.callout)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    Text(item.timestamp, style: .time)
                                    Text("·")
                                    Text(strings.polishModeName(item.polishMode, uiLanguage: l10n.language))
                                }
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 8)
                            Button(strings.copyButton) {
                                service.copyHistoryItem(item)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }
}
