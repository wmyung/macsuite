// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Carbon.HIToolbox
import SwiftUI

private enum RemoteActionTriggerKindUI: String, CaseIterable, Identifiable {
    case shortcut
    case mouseButton
    var id: String { rawValue }
}

private enum RemoteActionCategoryUI: String, CaseIterable, Identifiable {
    case windowLayout
    case closeTab
    case closeWindow
    case missionControl
    case zoomDocument
    case mediaControl
    case sendShortcut
    var id: String { rawValue }
}

/// Lightweight pure-SwiftUI segmented choice pill that avoids macOS 26 Tahoe's
/// `SystemSegmentedControl` `ObservationRegistrar` leak (which grows linearly in memory
/// and quadratically in main-thread layout CPU across repeated SwiftUI body updates).
private struct TailIMESegmentedChoice<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value
    var accessibilityGroupLabel: String = ""

    private func stepSelection(by delta: Int) {
        guard !options.isEmpty else { return }
        let currentIndex = options.firstIndex(where: { $0.value == selection }) ?? 0
        let nextIndex = max(0, min(options.count - 1, currentIndex + delta))
        if selection != options[nextIndex].value {
            selection = options[nextIndex].value
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let selected = (selection == option.value)
                Button {
                    if selection != option.value {
                        selection = option.value
                    }
                } label: {
                    Text(option.title)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .background(
                            Group {
                                if selected {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color(nsColor: .controlBackgroundColor))
                                        .shadow(color: Color.black.opacity(0.10), radius: 1, y: 0.5)
                                }
                            }
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onMoveCommand { direction in
            switch direction {
            case .left: stepSelection(by: -1)
            case .right: stepSelection(by: 1)
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityGroupLabel)
    }
}

/// Native SwiftUI Settings page for integrated TailIME (Korean/English switching & Tailscale sync).
struct TailIMESettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = TailIMEService.shared
    @ObservedObject private var permissions = Permissions.shared

    @AppStorage(DefaultsKey.tailIMEEnabled) private var enabled = true
    @AppStorage(DefaultsKey.tailIMEShowMenuBarBadge) private var showBadge = false

    @State private var directIPText = ""
    @State private var importTokenText = ""
    @State private var showImportSheet = false
    @State private var customRuleBundleID = ""
    @State private var customRuleAppName = ""
    @State private var customRuleLang: InputLanguage = .english
    @State private var cachedRunningApps: [(bundleID: String, name: String)] = []
    @State private var liveDiagnosticsEnabled = false

    // Remote Mac Action Bridge editor state
    @State private var newRemoteTriggerKind: RemoteActionTriggerKindUI = .shortcut
    @State private var newRemoteTriggerShortcut = GlobalShortcut(
        keyCode: Int64(kVK_LeftArrow),
        modifiers: [.control, .command]
    )
    @State private var newRemoteTriggerMouseButton: Int64 = 4 // Forward side button
    @State private var newRemoteActionCategory: RemoteActionCategoryUI = .windowLayout
    @State private var newRemoteWindowAction: WindowLayoutAction = .leftHalf
    @State private var newRemoteZoomDirection: DocumentZoomDirection = .zoomIn
    @State private var newRemoteMediaKind: MacSuiteMediaControlKind = .playPause
    @State private var newRemoteOutputShortcut = GlobalShortcut(
        keyCode: Int64(kVK_ANSI_D),
        modifiers: [.shift, .command]
    )
    @State private var remoteShortcutInvalidMessage: String?

    private var strings: TailIMEStrings { FeatureStrings.tailIME(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.hubDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let req = service.pendingPairRequest {
                    pendingPairBanner(req)
                }

                if service.standaloneTailIMEConflict {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(strings.standaloneConflictWarning)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(l10n.language == .ko ? "단독 앱 종료 후 내장 전환" : "Switch to Built-in") {
                            service.adoptFromStandaloneTailIME()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if service.legacyIdentityMismatch {
                    HStack(spacing: 10) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(.orange)
                        Text(l10n.language == .ko
                             ? "기존 단독 TailIME의 페어링 목록을 가져왔지만 암호화 키가 달라 원격 한영 전환이 차단되고 있습니다. 기존 키를 가져오면 재페어링 없이 바로 연결됩니다."
                             : "Trusted peers were imported from standalone TailIME, but MacSuite generated a new key. Import your legacy TailIME key to reconnect without re-pairing.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(l10n.language == .ko ? "기존 TailIME 키 가져오기" : "Import Legacy Key") {
                            service.importLegacyTailIMEIdentity()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(service.keychainLoading)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if service.keychainErrorStatus != nil && !service.standaloneTailIMEConflict {
                    keychainRecoveryBanner
                }

                if service.superKeyConflict {
                    conflictBanner(strings.superKeyConflictWarning)
                }

                if let statusMsg = service.statusBannerMessage {
                    Text(statusMsg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                generalCard

                if enabled {
                    appAutoSwitchCard
                    triggersCard
                    remoteTailscaleCard
                    remoteActionBridgeCard
                    diagnosticsCard
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.syncWithPreferences()
            cachedRunningApps = service.runningSelectableApps()
            service.setDiagnosticsLive(liveDiagnosticsEnabled)
        }
        .onDisappear {
            liveDiagnosticsEnabled = false
            service.setDiagnosticsLive(false)
            service.setRecordingTrigger(false)
        }
        .sheet(isPresented: $showImportSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text(strings.importPairingTokenButton).font(.headline)
                TextField("TKP1:...", text: $importTokenText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                HStack {
                    Spacer()
                    Button(FeatureStrings.hub(l10n.language).presetConfirmCancel) {
                        showImportSheet = false
                    }
                    Button(strings.importPairingTokenButton) {
                        service.importPairingToken(importTokenText)
                        importTokenText = ""
                        showImportSheet = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(importTokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
    }

    private func pendingPairBanner(_ req: TailIMEPendingPairRequest) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(req.peerName) (\(req.sourceIP))")
                    .font(.headline)
                Text("SAS: \(req.sasCode)")
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.accentColor)
                HStack(spacing: 10) {
                    Button(strings.approvePairButton) {
                        service.respondToPendingPair(approve: true)
                    }
                    .buttonStyle(.borderedProminent)
                    Button(strings.rejectPairButton) {
                        service.respondToPendingPair(approve: false)
                    }
                }
            }
        }
    }

    private var keychainRecoveryBanner: some View {
        let isKo = l10n.language == .ko
        let statusCode = service.keychainErrorStatus ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "key.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isKo
                         ? "Tailscale 원격 한영 전환용 신원 키가 잠겨 있습니다 (OSStatus \(statusCode))"
                         : "TailIME remote sync identity key is locked (OSStatus \(statusCode))")
                        .font(.callout.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(isKo
                         ? "기존 키체인에서 1회 잠금 해제하면 이 Mac 전용 보안 파일(0600)로 자동 이전되어 기존 페어링을 유지하면서 이후 업데이트에서도 다시 묻지 않습니다. 키체인 창이 뜨지 않거나 계속 막히면 새 로컬 키로 즉시 복구하세요."
                         : "Unlock once from Keychain to migrate into a machine-bound local file (0600) preserving existing pairings forever. If Keychain stays blocked, recover immediately with a fresh local key.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Button(isKo ? "기존 키체인 1회 잠금 해제 (페어링 유지)" : "Unlock Keychain Once (Keep Pairings)") {
                        service.retryKeychainUnlock()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.keychainLoading)

                    Button(isKo ? "키체인 없이 새 로컬 키로 즉시 복구" : "Recover with Fresh Local Key") {
                        service.resetToLocalIdentityKey()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(service.keychainLoading)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Button(isKo ? "기존 키체인 1회 잠금 해제 (페어링 유지)" : "Unlock Keychain Once (Keep Pairings)") {
                        service.retryKeychainUnlock()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.keychainLoading)

                    Button(isKo ? "키체인 없이 새 로컬 키로 즉시 복구" : "Recover with Fresh Local Key") {
                        service.resetToLocalIdentityKey()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(service.keychainLoading)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func engineStatusCaption(isKo: Bool, tapOK: Bool) -> String {
        if service.standaloneTailIMEConflict {
            return isKo ? "단독 TailIME 앱과 충돌 중입니다." : "Paused due to standalone TailIME conflict."
        }
        if service.isPaused {
            return isKo ? "일시정지됨 (macOS 기본 한영 처리 사용 중)" : "Paused (using macOS default switching)"
        }
        if !service.isRunning || !service.engineReady {
            return isKo ? "엔진이 아직 시작되지 않았습니다. '엔진 다시 시작'을 눌러주세요." : "Engine is not active. Click Restart Engine."
        }
        if service.hidTapActive {
            return isKo ? "활성 작동 중 (HID + 세션 이벤트 탭 정상)" : "Active (HID + Session event taps running)"
        }
        if service.sessionTapActive {
            return isKo ? "세션 탭 폴백 작동 중 (입력 모니터링 허용 시 HID 초저지연 활성화)" : "Active via session tap fallback (grant Input Monitoring for HID tap)"
        }
        if !permissions.accessibility {
            return isKo ? "손쉬운 사용 권한이 필요합니다." : "Accessibility permission is required."
        }
        return isKo
            ? "이벤트 탭이 활성화되지 않았습니다. 손쉬운 사용/입력 모니터링 권한을 다시 확인하고 '엔진 다시 시작'을 눌러주세요."
            : "Event tap is not active. Re-check Accessibility/Input Monitoring permissions and click Restart Engine."
    }

    private func conflictBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var generalCard: some View {
        SettingsCard {
            SettingsRow(symbol: "character.bubble", title: strings.enable, caption: strings.enableCaption) {
                Toggle(strings.enable, isOn: $enabled)
                    .labelsHidden()
                    .onChange(of: enabled) { _, _ in
                        service.syncWithPreferences()
                    }
            }

            if enabled {
                if !permissions.accessibility {
                    PermissionRow(kind: .accessibility)
                        .padding(.leading, settingsRowTextInset)
                }

                Divider()
                HStack(spacing: 10) {
                    let isKo = l10n.language == .ko
                    let tapOK = service.hidTapActive || service.sessionTapActive
                    let liveActive = service.isRunning && service.engineReady && tapOK && !service.isPaused && !service.standaloneTailIMEConflict
                    Circle()
                        .fill(liveActive ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(service.currentLanguage.shortBadge) · \(service.currentSourceName)")
                            .font(.system(.callout, design: .monospaced))
                        Text(engineStatusCaption(isKo: isKo, tapOK: tapOK))
                            .font(.caption2)
                            .foregroundStyle(liveActive ? Color.secondary : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !liveActive && !service.standaloneTailIMEConflict {
                        Button(isKo ? "엔진 다시 시작" : "Restart Engine") {
                            service.restartEngine()
                        }
                        .controlSize(.small)
                    }
                    Button(strings.switchNowButton) { service.toggleLocalLanguage() }
                }
                .padding(.leading, settingsRowTextInset)

                Divider()
                SettingsRow(symbol: "menubar.rectangle", title: strings.showMenuBarBadge,
                            caption: strings.showMenuBarBadgeCaption) {
                    Toggle(strings.showMenuBarBadge, isOn: $showBadge)
                        .labelsHidden()
                        .onChange(of: showBadge) { _, newValue in
                            service.syncWithPreferences()
                            if newValue {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                    if !service.menuBarBadgeOnScreen {
                                        service.recoverMenuBarBadge()
                                    }
                                }
                            }
                        }
                }

                if showBadge && !service.menuBarBadgeOnScreen {
                    let isKo = l10n.language == .ko
                    HStack(spacing: 8) {
                        Image(systemName: "menubar.arrow.up.rectangle")
                            .foregroundStyle(.orange)
                        Text(isKo
                             ? "TailIME 메뉴바 배지가 숨겨졌거나 노치·메뉴바 정리기 왼쪽에 가려져 있습니다."
                             : "The TailIME menu bar badge is hidden or occluded behind the notch or Menu Bar Organizer.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button(isKo ? "배지 다시 표시" : "Restore Badge") {
                            service.recoverMenuBarBadge()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(9)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.leading, settingsRowTextInset)
                }

                SettingsRow(symbol: "pause.circle", title: strings.pauseToggle, caption: strings.pauseCaption) {
                    Toggle(strings.pauseToggle, isOn: Binding(
                        get: { service.isPaused },
                        set: { if $0 != service.isPaused { service.togglePause() } }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "text.cursor",
                            title: strings.cursorIndicatorTitle,
                            caption: strings.cursorIndicatorCaption) {
                    Toggle(strings.cursorIndicatorTitle, isOn: Binding(
                        get: { service.settings.showCursorIndicator },
                        set: { val in service.updateSettings { $0.showCursorIndicator = val } }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "rectangle.badge.checkmark", title: strings.showLocalHUD,
                            caption: strings.showLocalHUDCaption) {
                    Toggle(strings.showLocalHUD, isOn: Binding(
                        get: { service.settings.showLocalHUD },
                        set: { val in service.updateSettings { $0.showLocalHUD = val } }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "bolt.shield", title: strings.localHoldGate,
                            caption: strings.localHoldGateCaption) {
                    Toggle(strings.localHoldGate, isOn: Binding(
                        get: { service.settings.localHoldGateEnabled },
                        set: { val in service.updateSettings { $0.localHoldGateEnabled = val } }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "escape", title: strings.escapeToEnglish,
                            caption: strings.escapeToEnglishCaption) {
                    Toggle(strings.escapeToEnglish, isOn: Binding(
                        get: { service.settings.escapeToEnglish },
                        set: { val in service.updateSettings { $0.escapeToEnglish = val } }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "textformat.abc", title: strings.swapBackquote,
                            caption: strings.swapBackquoteCaption) {
                    Toggle(strings.swapBackquote, isOn: Binding(
                        get: { service.settings.swapBackquoteInKorean },
                        set: { val in service.updateSettings { $0.swapBackquoteInKorean = val } }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "desktopcomputer", title: strings.autoABCOnRemote,
                            caption: strings.autoABCOnRemoteCaption) {
                    Toggle(strings.autoABCOnRemote, isOn: Binding(
                        get: { service.settings.autoEnglishOnRemoteFocus },
                        set: { val in service.updateSettings { $0.autoEnglishOnRemoteFocus = val } }
                    ))
                    .labelsHidden()
                }
            }
        }
    }

    private var appAutoSwitchCard: some View {
        let isKo = l10n.language == .ko
        return SettingsCard(title: strings.appAutoSwitchSection) {
            SettingsRow(
                symbol: "app.badge.checkmark",
                title: strings.appAutoSwitchTitle,
                caption: strings.appAutoSwitchCaption
            ) {
                Toggle(strings.appAutoSwitchTitle, isOn: Binding(
                    get: { service.settings.autoSwitchByAppEnabled },
                    set: { val in service.updateSettings { $0.autoSwitchByAppEnabled = val } }
                ))
                .labelsHidden()
            }

            SettingsRow(
                symbol: "clock.arrow.circlepath",
                title: strings.rememberPerAppTitle,
                caption: strings.rememberPerAppCaption
            ) {
                Toggle(strings.rememberPerAppTitle, isOn: Binding(
                    get: { service.settings.rememberLastLanguagePerApp },
                    set: { val in service.updateSettings { $0.rememberLastLanguagePerApp = val } }
                ))
                .labelsHidden()
            }

            if service.settings.autoSwitchByAppEnabled {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(service.settings.appAutoSwitchRules) { rule in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rule.appName).font(.callout.weight(.medium))
                                Text(rule.bundleIdentifier).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            TailIMESegmentedChoice(
                                options: [
                                    ("EN (ABC)", InputLanguage.english),
                                    ("한글", InputLanguage.korean),
                                ],
                                selection: Binding(
                                    get: { rule.targetLanguage },
                                    set: { lang in
                                        service.addOrUpdateAppRule(
                                            bundleID: rule.bundleIdentifier,
                                            appName: rule.appName,
                                            targetLanguage: lang
                                        )
                                    }
                                ),
                                accessibilityGroupLabel: rule.appName
                            )
                            .frame(width: 145)

                            Button {
                                service.removeAppRule(bundleID: rule.bundleIdentifier)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }

                    Divider()
                    HStack(spacing: 8) {
                        Menu(isKo ? "실행 중인 앱 추가…" : "Add running app…") {
                            ForEach(cachedRunningApps, id: \.bundleID) { item in
                                Menu(item.name) {
                                    Button("\(item.name) → EN (ABC)") {
                                        service.addOrUpdateAppRule(bundleID: item.bundleID, appName: item.name, targetLanguage: .english)
                                    }
                                    Button("\(item.name) → 한글") {
                                        service.addOrUpdateAppRule(bundleID: item.bundleID, appName: item.name, targetLanguage: .korean)
                                    }
                                }
                            }
                            Divider()
                            Button(isKo ? "앱 목록 새로고침" : "Refresh app list") {
                                cachedRunningApps = service.runningSelectableApps()
                            }
                        }
                        Spacer()
                        Button(isKo ? "기본 규칙 복원" : "Reset defaults") {
                            service.resetDefaultAppRules()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        TextField(isKo ? "번들 ID (예: com.apple.Notes)" : "Bundle ID (e.g. com.apple.Notes)", text: $customRuleBundleID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        TextField(isKo ? "앱 이름" : "App name", text: $customRuleAppName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                        TailIMESegmentedChoice(
                            options: [
                                ("EN", InputLanguage.english),
                                ("한", InputLanguage.korean),
                            ],
                            selection: $customRuleLang,
                            accessibilityGroupLabel: isKo ? "기본 언어" : "Target language"
                        )
                        .frame(width: 82)
                        Button(isKo ? "추가" : "Add") {
                            service.addOrUpdateAppRule(
                                bundleID: customRuleBundleID,
                                appName: customRuleAppName,
                                targetLanguage: customRuleLang
                            )
                            customRuleBundleID = ""
                            customRuleAppName = ""
                        }
                        .disabled(customRuleBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.leading, settingsRowTextInset)
            }
        }
    }

    private var triggersCard: some View {
        SettingsCard(title: strings.triggersSection) {
            SettingsRow(symbol: "keyboard", title: strings.karabinerStatus,
                        caption: service.karabinerSummary) {
                Button(service.isRecordingTrigger ? strings.recordingPrompt : strings.recordTriggerButton) {
                    service.setRecordingTrigger(!service.isRecordingTrigger)
                }
            }

            if !service.activeTriggers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(service.activeTriggers, id: \.id) { trig in
                        HStack {
                            Text(trig.label)
                                .font(.system(.callout, design: .monospaced))
                            Text(trig.origin.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if trig.origin == .userRecorded || trig.origin == .userPreset {
                                Button {
                                    service.removeTrigger(id: trig.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.leading, settingsRowTextInset)
            }

            Divider()
            SettingsRow(symbol: "command", title: strings.hidRemapToggle, caption: strings.hidRemapCaption) {
                Toggle(strings.hidRemapToggle, isOn: Binding(
                    get: { service.settings.optionalHIDRemapEnabled },
                    set: { val in service.updateSettings { $0.optionalHIDRemapEnabled = val } }
                ))
                .labelsHidden()
                .disabled(service.superKeyConflict)
            }
        }
    }

    private var remoteTailscaleCard: some View {
        SettingsCard(title: strings.remoteSection) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ID: \(service.deviceID.prefix(12))")
                        .font(.system(.caption, design: .monospaced))
                    Text("UDP: \(service.boundUDPAddresses.isEmpty ? "-" : service.boundUDPAddresses.joined(separator: ", "))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Button(strings.refreshPeersButton) { service.refreshTailscale(probePaired: true) }
                            .controlSize(.small)
                        Button(strings.copyPairingTokenButton) { _ = service.exportPairingToken() }
                            .controlSize(.small)
                        Button(strings.importPairingTokenButton) { showImportSheet = true }
                            .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Button(strings.refreshPeersButton) { service.refreshTailscale(probePaired: true) }
                                .controlSize(.small)
                            Button(strings.copyPairingTokenButton) { _ = service.exportPairingToken() }
                                .controlSize(.small)
                        }
                        Button(strings.importPairingTokenButton) { showImportSheet = true }
                            .controlSize(.small)
                    }
                }
            }

            if service.keychainErrorStatus != nil {
                HStack(spacing: 8) {
                    Button(strings.retryKeychainButton) { service.retryKeychainUnlock() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(service.keychainLoading)
                    Button(l10n.language == .ko ? "새 로컬 키로 즉시 복구" : "Recover with Local Key") {
                        service.resetToLocalIdentityKey()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(service.keychainLoading)
                }
            }

            Divider()
            SettingsRow(symbol: "key.fill", title: strings.importLegacyIdentityButton,
                        caption: strings.importLegacyIdentityCaption) {
                Button(strings.importLegacyIdentityButton) { service.importLegacyTailIMEIdentity() }
                    .disabled(service.keychainLoading)
            }

            Divider()
            SettingsRow(symbol: "network", title: strings.directIPLabel) {
                HStack(spacing: 6) {
                    TextField("100.x.y.z", text: $directIPText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    Button(strings.pairDirectIPButton) {
                        service.initiatePairing(withIP: directIPText)
                    }
                    .disabled(directIPText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if !service.trustedPeers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(service.trustedPeers, id: \.deviceID) { rec in
                        let ip = rec.lastKnownIP ?? ""
                        let state = service.peerStates[ip]
                        HStack(spacing: 8) {
                            Circle()
                                .fill((state?.daemonReachable == true) ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                            Text(rec.name)
                                .font(.callout.weight(.medium))
                            Text(ip.isEmpty ? rec.deviceID.prefix(8).description : ip)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if let os = rec.os, !os.isEmpty {
                                Text(os)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let st = state, st.daemonReachable {
                                Text(st.currentLanguage.shortBadge)
                                    .font(.system(.caption, design: .monospaced).bold())
                            }
                            Button {
                                service.removeTrustedPeer(deviceID: rec.deviceID)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var remoteActionBridgeCard: some View {
        let isKo = l10n.language == .ko
        let wlStrings = FeatureStrings.windowLayout(l10n.language)
        return SettingsCard(title: strings.remoteActionsSection) {
            SettingsRow(
                symbol: "rectangle.split.2x1",
                title: strings.remoteActionsEnableToggle,
                caption: strings.remoteActionsEnableCaption
            ) {
                Toggle("", isOn: Binding(
                    get: { service.settings.remoteActionsEnabled },
                    set: { val in service.updateSettings { $0.remoteActionsEnabled = val } }
                ))
                .labelsHidden()
            }

            Divider()
            SettingsRow(
                symbol: "arrow.down.left.circle",
                title: strings.remoteActionsAllowIncomingToggle,
                caption: strings.remoteActionsAllowIncomingCaption
            ) {
                Toggle("", isOn: Binding(
                    get: { service.settings.allowIncomingRemoteActions },
                    set: { val in service.updateSettings { $0.allowIncomingRemoteActions = val } }
                ))
                .labelsHidden()
            }

            SettingsRow(
                symbol: "command.square",
                title: strings.remoteActionsAllowShortcutsToggle,
                caption: strings.remoteActionsAllowShortcutsCaption
            ) {
                Toggle("", isOn: Binding(
                    get: { service.settings.allowIncomingRemoteShortcuts },
                    set: { val in service.updateSettings { $0.allowIncomingRemoteShortcuts = val } }
                ))
                .labelsHidden()
                .disabled(!service.settings.allowIncomingRemoteActions)
            }

            if service.settings.remoteActionsEnabled {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text(isKo ? "1클릭 빠른 프리셋 (발신 Mac에서 선택)" : "1-Click Presets (Configure on Client Mac)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Button(isKo ? "Logi Options+ 좌/우 절반 (⌃⌘← / ⌃⌘→)" : "Logi Options+ Left/Right (⌃⌘← / ⌃⌘→)") {
                                service.applyRemoteActionPreset(.logiRustDeskWindowHalves)
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)

                            Button(isKo ? "창 배치 4종 (⌃⌘←/→/↑/↓)" : "Window Suite (⌃⌘←/→/↑/↓)") {
                                service.applyRemoteActionPreset(.logiRustDeskWindowSuite)
                            }
                            .controlSize(.small)

                            Button(isKo ? "마우스 버튼 직접 전달" : "Direct Mouse Side Buttons") {
                                service.applyRemoteActionPreset(.mouseSideButtonsRemoteWindow)
                            }
                            .controlSize(.small)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Button(isKo ? "Logi Options+ 좌/우 절반 (⌃⌘← / ⌃⌘→)" : "Logi Options+ Left/Right (⌃⌘← / ⌃⌘→)") {
                                service.applyRemoteActionPreset(.logiRustDeskWindowHalves)
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)

                            HStack(spacing: 8) {
                                Button(isKo ? "창 배치 4종 (⌃⌘←/→/↑/↓)" : "Window Suite (⌃⌘←/→/↑/↓)") {
                                    service.applyRemoteActionPreset(.logiRustDeskWindowSuite)
                                }
                                .controlSize(.small)

                                Button(isKo ? "마우스 버튼 직접 전달" : "Direct Mouse Side Buttons") {
                                    service.applyRemoteActionPreset(.mouseSideButtonsRemoteWindow)
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    if !service.settings.remoteActionRules.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(service.settings.remoteActionRules) { rule in
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(
                                        get: { rule.enabled },
                                        set: { service.toggleRemoteActionRule(id: rule.id, enabled: $0) }
                                    ))
                                    .labelsHidden()
                                    .controlSize(.mini)

                                    Text(rule.trigger.displayLabel(korean: isKo))
                                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                                    Image(systemName: "arrow.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)

                                    Text(rule.action.displayLabel(language: l10n.language))
                                        .font(.callout)
                                        .lineLimit(1)

                                    Spacer(minLength: 4)

                                    Button {
                                        service.removeRemoteActionRule(id: rule.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(isKo ? "새 원격 액션 규칙 추가" : "Add Custom Remote Action Rule")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TailIMESegmentedChoice(
                                options: [
                                    (isKo ? "단축키" : "Shortcut", RemoteActionTriggerKindUI.shortcut),
                                    (isKo ? "마우스 버튼" : "Mouse Button", RemoteActionTriggerKindUI.mouseButton),
                                ],
                                selection: $newRemoteTriggerKind,
                                accessibilityGroupLabel: isKo ? "트리거 종류" : "Trigger type"
                            )
                            .frame(width: 170)

                            if newRemoteTriggerKind == .shortcut {
                                ShortcutRecorderButton(
                                    shortcut: newRemoteTriggerShortcut,
                                    isEnabled: true,
                                    waitingTitle: isKo ? "키 입력…" : "Press keys…",
                                    requiresModifier: true,
                                    invalidAction: {
                                        remoteShortcutInvalidMessage = isKo
                                            ? "⌃/⌥/⌘ 조합 또는 펑션 키를 입력하세요."
                                            : "Use a ⌃/⌥/⌘ modifier combo or function key."
                                    },
                                    captureAction: { captured in
                                        newRemoteTriggerShortcut = captured
                                        remoteShortcutInvalidMessage = nil
                                    }
                                )
                                .frame(width: 130, height: 24)
                            } else {
                                Picker("", selection: $newRemoteTriggerMouseButton) {
                                    Text(isKo ? "앞으로 버튼 (버튼 5)" : "Forward (Btn 5)").tag(Int64(4))
                                    Text(isKo ? "뒤로 버튼 (버튼 4)" : "Back (Btn 4)").tag(Int64(3))
                                    Text(isKo ? "휠 클릭 (버튼 3)" : "Middle Click (Btn 3)").tag(Int64(2))
                                    Text(isKo ? "추가 버튼 6" : "Extra Button 6").tag(Int64(5))
                                    Text(isKo ? "추가 버튼 7" : "Extra Button 7").tag(Int64(6))
                                }
                                .labelsHidden()
                                .frame(width: 165)
                            }

                            Spacer(minLength: 0)
                        }

                        HStack(spacing: 8) {
                            Picker("", selection: $newRemoteActionCategory) {
                                Text(isKo ? "원격 창 배치" : "Remote Window").tag(RemoteActionCategoryUI.windowLayout)
                                Text(isKo ? "원격 탭 닫기 (⌘W)" : "Remote Close Tab").tag(RemoteActionCategoryUI.closeTab)
                                Text(isKo ? "원격 창 닫기 (⇧⌘W)" : "Remote Close Window").tag(RemoteActionCategoryUI.closeWindow)
                                Text("Mission Control").tag(RemoteActionCategoryUI.missionControl)
                                Text(isKo ? "문서 확대/축소" : "Document Zoom").tag(RemoteActionCategoryUI.zoomDocument)
                                Text(isKo ? "미디어 제어" : "Media Control").tag(RemoteActionCategoryUI.mediaControl)
                                Text(isKo ? "원격 단축키 전송" : "Send Shortcut").tag(RemoteActionCategoryUI.sendShortcut)
                            }
                            .labelsHidden()
                            .frame(width: 170)

                            if newRemoteActionCategory == .windowLayout {
                                Picker("", selection: $newRemoteWindowAction) {
                                    ForEach(WindowLayoutAction.shortcutActions) { act in
                                        Text(act.title(wlStrings)).tag(act)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 170)
                            } else if newRemoteActionCategory == .zoomDocument {
                                Picker("", selection: $newRemoteZoomDirection) {
                                    Text(isKo ? "확대 (⌘+)" : "Zoom In (⌘+)").tag(DocumentZoomDirection.zoomIn)
                                    Text(isKo ? "축소 (⌘-)" : "Zoom Out (⌘-)").tag(DocumentZoomDirection.zoomOut)
                                    Text(isKo ? "초기화 (⌘0)" : "Reset (⌘0)").tag(DocumentZoomDirection.resetZoom)
                                }
                                .labelsHidden()
                                .frame(width: 150)
                            } else if newRemoteActionCategory == .mediaControl {
                                Picker("", selection: $newRemoteMediaKind) {
                                    Text(isKo ? "재생/일시정지" : "Play/Pause").tag(MacSuiteMediaControlKind.playPause)
                                    Text(isKo ? "다음 트랙" : "Next Track").tag(MacSuiteMediaControlKind.nextTrack)
                                    Text(isKo ? "이전 트랙" : "Previous Track").tag(MacSuiteMediaControlKind.previousTrack)
                                    Text(isKo ? "음량 올리기" : "Volume Up").tag(MacSuiteMediaControlKind.volumeUp)
                                    Text(isKo ? "음량 내리기" : "Volume Down").tag(MacSuiteMediaControlKind.volumeDown)
                                    Text(isKo ? "음소거" : "Mute").tag(MacSuiteMediaControlKind.mute)
                                }
                                .labelsHidden()
                                .frame(width: 150)
                            } else if newRemoteActionCategory == .sendShortcut {
                                ShortcutRecorderButton(
                                    shortcut: newRemoteOutputShortcut,
                                    isEnabled: true,
                                    waitingTitle: isKo ? "전송 키…" : "Output keys…",
                                    requiresModifier: true,
                                    invalidAction: {
                                        remoteShortcutInvalidMessage = isKo
                                            ? "전송할 단축키는 ⌃/⌥/⌘ 조합 또는 펑션 키여야 합니다."
                                            : "Output shortcut must include ⌃/⌥/⌘ or a function key."
                                    },
                                    captureAction: { captured in
                                        newRemoteOutputShortcut = captured
                                        remoteShortcutInvalidMessage = nil
                                    }
                                )
                                .frame(width: 130, height: 24)
                            }

                            Spacer(minLength: 4)

                            Button(isKo ? "규칙 추가" : "Add Rule") {
                                addSelectedRemoteActionRule()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        if let errMsg = remoteShortcutInvalidMessage {
                            Text(errMsg)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if newRemoteActionCategory == .sendShortcut {
                            Text(isKo
                                 ? "참고: 원격 단축키 전송은 수신 측 Mac(예: Mac Pro)에서 '원격 단축키 직접 주입 허용'을 켜야 실행됩니다."
                                 : "Note: Sending shortcuts requires 'Allow Incoming Remote Shortcut Injection' enabled on the receiving Mac.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, settingsRowTextInset)
            }
        }
    }

    private func addSelectedRemoteActionRule() {
        let trigger: RemoteActionTrigger
        switch newRemoteTriggerKind {
        case .shortcut:
            trigger = .shortcut(
                keyCode: newRemoteTriggerShortcut.keyCode,
                modifiers: NormalizedModifiers(globalShortcutModifiers: newRemoteTriggerShortcut.modifiers)
            )
        case .mouseButton:
            trigger = .mouseButton(newRemoteTriggerMouseButton)
        }
        guard trigger.isValid else {
            remoteShortcutInvalidMessage = l10n.language == .ko
                ? "유효한 단축키 또는 마우스 버튼을 선택해 주세요."
                : "Please select a valid shortcut or mouse button."
            return
        }

        let action: RemoteBridgeAction
        switch newRemoteActionCategory {
        case .windowLayout:
            action = .windowLayout(actionRawValue: newRemoteWindowAction.rawValue)
        case .closeTab:
            action = .closeTabOrWindow
        case .closeWindow:
            action = .closeWindow
        case .missionControl:
            action = .missionControl
        case .zoomDocument:
            action = .zoomDocument(directionRawValue: newRemoteZoomDirection.rawValue)
        case .mediaControl:
            action = .mediaControl(kindRawValue: newRemoteMediaKind.rawValue)
        case .sendShortcut:
            action = .sendShortcut(
                keyCode: newRemoteOutputShortcut.keyCode,
                modifiers: NormalizedModifiers(globalShortcutModifiers: newRemoteOutputShortcut.modifiers)
            )
        }

        service.addOrUpdateRemoteActionRule(trigger: trigger, action: action)
        remoteShortcutInvalidMessage = nil
    }

    private var diagnosticsCard: some View {
        let isKo = l10n.language == .ko
        return SettingsCard(title: strings.diagnosticsSection) {
            VStack(alignment: .leading, spacing: 8) {
                Text("HID Tap: \(service.hidTapActive ? "ON" : "OFF") · Session Tap: \(service.sessionTapActive ? "ON" : "OFF") · Secure Input: \(service.secureInputAppName ?? "OFF")")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isKo ? "실시간 키 이벤트 진단 로그 기록" : "Live key event diagnostics log", isOn: Binding(
                    get: { liveDiagnosticsEnabled },
                    set: { val in
                        liveDiagnosticsEnabled = val
                        service.setDiagnosticsLive(val)
                    }
                ))
                .font(.caption)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Button(strings.restoreKeyboardMappingsButton) { service.forceRestoreAllHIDMappings() }
                            .controlSize(.small)
                        Button(strings.wakeInputSwitcherButton) { service.wakeTextInputSwitcher() }
                            .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Button(strings.restoreKeyboardMappingsButton) { service.forceRestoreAllHIDMappings() }
                            .controlSize(.small)
                        Button(strings.wakeInputSwitcherButton) { service.wakeTextInputSwitcher() }
                            .controlSize(.small)
                    }
                }
            }
            if !service.diagnosticLog.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(service.diagnosticLog.suffix(12).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(height: 110)
            }
        }
    }
}
