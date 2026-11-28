// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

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
                    diagnosticsCard
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.switch)
        .onAppear {
            service.syncWithPreferences()
            service.setDiagnosticsLive(true)
        }
        .onDisappear {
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
                            Picker("", selection: Binding(
                                get: { rule.targetLanguage },
                                set: { lang in
                                    service.addOrUpdateAppRule(
                                        bundleID: rule.bundleIdentifier,
                                        appName: rule.appName,
                                        targetLanguage: lang
                                    )
                                }
                            )) {
                                Text("EN (ABC)").tag(InputLanguage.english)
                                Text("한글").tag(InputLanguage.korean)
                            }
                            .pickerStyle(.segmented)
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
                            ForEach(service.runningSelectableApps(), id: \.bundleID) { item in
                                Menu(item.name) {
                                    Button("\(item.name) → EN (ABC)") {
                                        service.addOrUpdateAppRule(bundleID: item.bundleID, appName: item.name, targetLanguage: .english)
                                    }
                                    Button("\(item.name) → 한글") {
                                        service.addOrUpdateAppRule(bundleID: item.bundleID, appName: item.name, targetLanguage: .korean)
                                    }
                                }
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
                        Picker("", selection: $customRuleLang) {
                            Text("EN").tag(InputLanguage.english)
                            Text("한").tag(InputLanguage.korean)
                        }
                        .pickerStyle(.segmented)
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

    private var diagnosticsCard: some View {
        SettingsCard(title: strings.diagnosticsSection) {
            VStack(alignment: .leading, spacing: 8) {
                Text("HID Tap: \(service.hidTapActive ? "ON" : "OFF") · Session Tap: \(service.sessionTapActive ? "ON" : "OFF") · Secure Input: \(service.secureInputAppName ?? "OFF")")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
