// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

private enum KeyboardMapperTab: String, CaseIterable, Identifiable {
    case shortcuts, hidRemap, koreanKey
    var id: String { rawValue }
}

private enum NewShortcutActionKind: String, CaseIterable, Identifiable {
    case openApp, openFolder, windowLayout, appCommand, closeWindow, missionControl, toggleKorean, media
    var id: String { rawValue }
}

/// Unified Karabiner-replacement Settings view:
/// 1) Global App / Folder / Window / Action Shortcuts + Home/End
/// 2) Per-Keyboard HID Key Remapping (Fn, L/R Modifiers, CapsLock, \, F18/F19)
/// 3) 1-Click Korean/English Trigger Setup + Read-Only Karabiner JSON Importer.
struct KeyboardMapperSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = KeyboardMapperService.shared
    @ObservedObject private var hidManager = UnifiedHIDRemapManager.shared
    @ObservedObject private var tailIME = TailIMEService.shared

    @AppStorage(DefaultsKey.keyboardMapperEnabled) private var enabled = false
    @AppStorage(DefaultsKey.keyboardMapperHomeEndEnabled) private var homeEndEnabled = false
    @AppStorage(DefaultsKey.keyboardMapperKoreanWonToBacktick) private var koreanWonToBacktick = false
    @AppStorage(DefaultsKey.keyboardMapperShiftBackspaceForwardDelete) private var shiftBackspaceForwardDelete = false
    @AppStorage(DefaultsKey.keyboardMapperHIDEnabled) private var hidEnabled = false

    @State private var activeTab: KeyboardMapperTab = .shortcuts

    // New shortcut builder state
    @State private var draftKind: NewShortcutActionKind = .openApp
    @State private var draftShortcut: GlobalShortcut?
    @State private var draftOptionalAny = false
    @State private var draftAppBundleID = ""
    @State private var draftAppName = ""
    @State private var draftAppToggleHide = false
    @State private var draftFolderPath = ""
    @State private var draftWindowAction: WindowLayoutAction = .leftHalf
    @State private var draftAppCommand: MacSuiteAppCommandKind = .newTerminalWindow
    @State private var draftCloseMode: CloseWindowActionMode = .closeTabOrWindow
    @State private var draftMediaKind: MacSuiteMediaControlKind = .playPause
    @State private var recordError: String?

    // New HID remap rule state
    @State private var draftDeviceID = "global"
    @State private var draftFromKey: HIDRemapKey = .capsLock
    @State private var draftToKey: HIDRemapKey = .escape

    // Karabiner read-only import preview state
    @State private var karabinerPreview: KarabinerImportPreview?

    private var strings: KeyboardMapperStrings { FeatureStrings.keyboardMapper(l10n.language) }

    var body: some View {
        let isKo = l10n.language == .ko
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(strings.pageTitle).font(.title2.bold())
                            Text(strings.hubDescription)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        headerActionButtons(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(strings.pageTitle).font(.title2.bold())
                            Text(strings.hubDescription)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        headerActionButtons(isKo: isKo)
                    }
                }

                // Live hybrid engine health + connected keyboards + live key input tester
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        Circle()
                            .fill((service.isTapRunning || service.carbonRegisteredCount > 0) ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(isKo
                             ? "단축키 엔진: Carbon \(service.carbonRegisteredCount)개 · \(service.isTapRunning ? (service.tapIsHIDLevel ? "HID 탭 활성" : "세션 탭 활성") : "이벤트 탭 대기")"
                             : "Engine: \(service.carbonRegisteredCount) Carbon · \(service.isTapRunning ? (service.tapIsHIDLevel ? "HID Tap active" : "Session Tap active") : "Tap idle")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if case let .app(secureApp, _) = SecureInputMonitor.shared.holder {
                            Text(isKo ? "· 보안 입력(\(secureApp))" : "· Secure Input (\(secureApp))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if SecureInputMonitor.shared.holder != .off {
                            Text(isKo ? "· 보안 입력 활성" : "· Secure Input active")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button(service.isDiagnosticTesting
                               ? (isKo ? "키 테스트 중지" : "Stop Key Test")
                               : (isKo ? "실시간 키 테스트" : "Test Keys")) {
                            service.isDiagnosticTesting.toggle()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    if service.isDiagnosticTesting {
                        Text(service.lastDiagnosticEvent
                             ?? (isKo ? "내장/외장(매직키보드)에서 단축키를 눌러 보세요. 수신된 keyCode·모디파이어·매칭 결과가 여기 표시됩니다." : "Press any shortcut on your built-in or external Magic Keyboard to inspect keyCode, modifiers, and rule match."))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !hidManager.deviceDiagnostics.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(hidManager.deviceDiagnostics) { dev in
                                let badge = dev.descriptor.isBuiltIn
                                    ? (isKo ? "내장" : "Built-in")
                                    : (isKo ? "외장(\(dev.transport))" : "External (\(dev.transport))")
                                let vidPid: String = {
                                    if let v = dev.descriptor.vendorID, let p = dev.descriptor.productID {
                                        return String(format: " %04X:%04X", v, p)
                                    }
                                    return ""
                                }()
                                HStack(spacing: 6) {
                                    Image(systemName: dev.descriptor.isBuiltIn ? "laptopcomputer" : "keyboard")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text("\(dev.descriptor.productName) [\(badge)\(vidPid)]")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    if !dev.activeSummary.isEmpty {
                                        Text("· \(dev.activeSummary)")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }

                    ForEach(hidManager.systemModifierWarnings, id: \.self) { warn in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Text(warn)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                if AppFeature.mouseButtonShortcuts.isAvailable {
                    HStack(spacing: 8) {
                        Image(systemName: "computermouse.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(isKo
                             ? "마우스 버튼·엄지 휠·블루투스 컨트롤러 키 설정은 설정 › 마우스 최상단에서 바로 구성할 수 있습니다."
                             : "Configure mouse buttons, thumb-wheel zoom, and Bluetooth controllers at the top of Settings › Mouse.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(strings.openMouseSettingsButton) {
                            SettingsRouter.shared.request(FeatureSettingsDestination(.mouse, sectionAnchor: .mouseButtonShortcuts))
                        }
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if !permissions.accessibility {
                    SettingsCard {
                        PermissionRow(kind: .accessibility)
                    }
                }

                if let note = service.lastStatusNote {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor)
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Picker("", selection: $activeTab) {
                    Text(strings.tabShortcuts).tag(KeyboardMapperTab.shortcuts)
                    Text(strings.tabHIDRemap).tag(KeyboardMapperTab.hidRemap)
                    Text(strings.tabKoreanKey).tag(KeyboardMapperTab.koreanKey)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch activeTab {
                case .shortcuts:
                    shortcutsTab(isKo: isKo)
                case .hidRemap:
                    hidRemapTab(isKo: isKo)
                case .koreanKey:
                    koreanKeyTab(isKo: isKo)
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.switch)
        .onAppear {
            hidManager.refreshConnectedKeyboards()
        }
        .onDisappear {
            if service.isDiagnosticTesting {
                service.isDiagnosticTesting = false
            }
        }
        .sheet(item: Binding(
            get: { karabinerPreview.map { KarabinerPreviewSheetItem(preview: $0) } },
            set: { if $0 == nil { karabinerPreview = nil } }
        )) { item in
            karabinerImportSheet(preview: item.preview)
        }
    }

    private func headerActionButtons(isKo: Bool) -> some View {
        HStack(spacing: 6) {
            Button(isKo ? "추천 프리셋" : "Recommended Preset") {
                openRecommendedPreset()
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)

            Menu(strings.importKarabinerButton) {
                if FileManager.default.fileExists(atPath: KarabinerImportSupport.defaultConfigPath) {
                    Button(isKo ? "이 Mac의 karabiner.json 열기" : "Open ~/.config/karabiner/karabiner.json") {
                        let running = HIDRemapper.isKarabinerRunning()
                        if let preview = KarabinerImportSupport.loadDefault(karabinerRunning: running) {
                            karabinerPreview = preview
                        }
                    }
                }
                Button(isKo ? "백업 파일 선택 (.json / .zip)…" : "Choose File (.json / .zip)…") {
                    openKarabinerFilePicker()
                }
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: - Tab 1: App / Folder / Window / Action Shortcuts

    private func shortcutsTab(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: strings.popularTogglesSection) {
                SettingsRow(symbol: "command", title: strings.enableLabel, caption: strings.enableCaption) {
                    Toggle(strings.enableLabel, isOn: $enabled)
                        .labelsHidden()
                        .onChange(of: enabled) { _, on in
                            service.syncWithPreferences()
                            if on, !permissions.accessibility { permissions.requestAccessibility() }
                        }
                }

                Divider()

                SettingsRow(symbol: "arrow.left.and.right.text.vertical",
                            title: strings.homeEndLabel,
                            caption: strings.homeEndCaption) {
                    Toggle(strings.homeEndLabel, isOn: $homeEndEnabled)
                        .labelsHidden()
                        .onChange(of: homeEndEnabled) { _, on in
                            if on && !enabled { enabled = true }
                            service.syncWithPreferences()
                        }
                }

                SettingsRow(symbol: "character.textbox",
                            title: strings.koreanWonBacktickLabel,
                            caption: isKo
                                ? "한글 상태에서도 ₩ 키로 마크다운/코드 백틱(`)을 바로 입력합니다 (⌥₩ = ₩, ⇧₩ = ~, 영어 그대로)."
                                : "Types backtick (`) when pressing ₩ in Korean input (⌥₩ types ₩, ⇧₩ stays ~).") {
                    Toggle("", isOn: $koreanWonToBacktick)
                        .labelsHidden()
                        .onChange(of: koreanWonToBacktick) { _, on in
                            if on && !enabled { enabled = true }
                            service.syncWithPreferences()
                        }
                }

                SettingsRow(symbol: "delete.forward",
                            title: strings.shiftBackspaceDeleteLabel,
                            caption: isKo
                                ? "Fn 키 없이 Shift + Backspace로 커서 앞 글자를 삭제합니다."
                                : "Deletes forward with Shift + Backspace without pressing Fn.") {
                    Toggle("", isOn: $shiftBackspaceForwardDelete)
                        .labelsHidden()
                        .onChange(of: shiftBackspaceForwardDelete) { _, on in
                            if on && !enabled { enabled = true }
                            service.syncWithPreferences()
                        }
                }

                Divider()

                SettingsRow(symbol: "delete.right",
                            title: strings.backslashDeleteLabel,
                            caption: isKo
                                ? "Enter 위 \\ 키를 전용 앞으로 삭제 키로 사용합니다 (물리 키보드 HID)."
                                : "Remaps Backslash (\\) to Forward Delete at the HID layer.") {
                    Toggle("", isOn: Binding(
                        get: { service.isBackslashForwardDeleteEnabled },
                        set: { service.setBackslashForwardDelete($0) }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "globe",
                            title: strings.fnCmdSwapLabel,
                            caption: isKo
                                ? "기본값은 MacBook 내장 키보드만 적용하여 외장 매직키보드의 ⌘ 키가 꼬이지 않도록 보호합니다."
                                : "Defaults to Built-in Keyboard only so external Magic Keyboards keep working Command shortcuts.") {
                    Picker("", selection: Binding(
                        get: { service.fnCommandSwapScope },
                        set: { service.setFnCommandSwapScope($0) }
                    )) {
                        ForEach(FnCommandSwapScope.allCases) { scope in
                            Text(scope.label(korean: isKo)).tag(scope)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 210, maxWidth: 280)
                }

                SettingsRow(symbol: "keyboard",
                            title: strings.externalModifierLabel,
                            caption: isKo
                                ? "외장 매직키보드/USB 키보드에서만 왼쪽 ⌃·⌥·⌘ 배열을 원클릭으로 변경합니다 (내장 키보드 영향 없음)."
                                : "Remaps Left Control/Option/Command ONLY on external keyboards (never affects your built-in keyboard).") {
                    Picker("", selection: Binding(
                        get: { service.externalModifierPreset },
                        set: { service.setExternalModifierPreset($0) }
                    )) {
                        ForEach(ExternalModifierPreset.allCases) { preset in
                            Text(preset.label(korean: isKo)).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 220, maxWidth: 295)
                }

                SettingsRow(symbol: "character.bubble",
                            title: strings.rightCmdKoreanLabel,
                            caption: isKo
                                ? "오른쪽 ⌘ 단독 누름으로 즉시 한영 전환 (왼쪽 ⌘ 단축키는 그대로 유지)."
                                : "Instant Korean/English switch with Right Command.") {
                    Toggle("", isOn: Binding(
                        get: { service.isRightCommandKoreanEnabled },
                        set: { service.setRightCommandKorean($0) }
                    ))
                    .labelsHidden()
                }

                SettingsRow(symbol: "capslock",
                            title: strings.capsLockQuickLabel) {
                    Picker("", selection: Binding(
                        get: { service.capsLockQuickMode },
                        set: { service.setCapsLockQuickMode($0) }
                    )) {
                        ForEach(CapsLockQuickMode.allCases) { mode in
                            Text(mode.label(korean: isKo)).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 175, maxWidth: 220)
                }
            }

            SettingsCard(title: strings.addShortcutSection) {
                HStack(spacing: 10) {
                    Picker(isKo ? "동작 종류" : "Action", selection: $draftKind) {
                        Text(isKo ? "앱 열기 / 전환" : "Open / Switch App").tag(NewShortcutActionKind.openApp)
                        Text(isKo ? "폴더 열기" : "Open Folder").tag(NewShortcutActionKind.openFolder)
                        Text(isKo ? "창 배치 직접 실행" : "Window Layout Action").tag(NewShortcutActionKind.windowLayout)
                        Text(isKo ? "앱 작업 (새 터미널/문서)" : "App Command (New Window/Doc)").tag(NewShortcutActionKind.appCommand)
                        Text(isKo ? "창 / 탭 닫기" : "Close Tab / Window").tag(NewShortcutActionKind.closeWindow)
                        Text("Mission Control").tag(NewShortcutActionKind.missionControl)
                        Text(isKo ? "한/영 전환" : "Toggle Korean/English").tag(NewShortcutActionKind.toggleKorean)
                        Text(isKo ? "미디어 제어" : "Media Control").tag(NewShortcutActionKind.media)
                    }
                    .pickerStyle(.menu)
                    .frame(minWidth: 220, maxWidth: 290)

                    Spacer(minLength: 6)

                    ShortcutRecorderButton(
                        shortcut: draftShortcut ?? GlobalShortcut.keepAwakeDefault,
                        isEnabled: true,
                        waitingTitle: l10n.s.shortcutPressKeys,
                        emptyTitle: draftShortcut == nil ? (isKo ? "단축키 녹화" : "Record Key") : nil,
                        notCapturedAction: { recordError = l10n.s.shortcutNotCaptured },
                        recordingChanged: { if $0 { recordError = nil } },
                        invalidAction: { recordError = l10n.s.shortcutInvalid },
                        captureAction: { draftShortcut = $0; recordError = nil }
                    )
                    .frame(minWidth: 132, maxWidth: 165)
                }

                // Kind-specific target selector
                switch draftKind {
                case .openApp:
                    HStack(spacing: 8) {
                        Button(isKo ? "앱 선택…" : "Choose App…") { chooseApp() }
                            .controlSize(.small)
                        Text(draftAppName.isEmpty ? (isKo ? "선택된 앱 없음" : "No app selected") : draftAppName)
                            .font(.callout)
                            .foregroundStyle(draftAppName.isEmpty ? .secondary : .primary)
                        Spacer()
                        Toggle(isKo ? "앞에 있을 때 숨기기 토글" : "Toggle hide if active", isOn: $draftAppToggleHide)
                            .font(.caption)
                    }
                case .openFolder:
                    HStack(spacing: 8) {
                        Button(isKo ? "폴더 선택…" : "Choose Folder…") { chooseFolder() }
                            .controlSize(.small)
                        Text(draftFolderPath.isEmpty ? (isKo ? "선택된 폴더 없음" : "No folder selected") : (draftFolderPath as NSString).abbreviatingWithTildeInPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                case .windowLayout:
                    Picker(isKo ? "창 배치" : "Layout", selection: $draftWindowAction) {
                        ForEach(RectangleImportSupport.actionKeyMap, id: \.action) { pair in
                            Text(pair.action.title(FeatureStrings.windowLayout(l10n.language)))
                                .tag(pair.action)
                        }
                    }
                    .pickerStyle(.menu)
                case .appCommand:
                    Picker(isKo ? "작업" : "Command", selection: $draftAppCommand) {
                        Text(isKo ? "Terminal 새 창" : "New Terminal Window").tag(MacSuiteAppCommandKind.newTerminalWindow)
                        Text(isKo ? "새 텍스트 문서 (CotEditor/TextEdit)" : "New Text Document").tag(MacSuiteAppCommandKind.newTextEditorDocument)
                        Text(isKo ? "Finder 새 창" : "New Finder Window").tag(MacSuiteAppCommandKind.newFinderWindow)
                    }
                    .pickerStyle(.menu)
                case .closeWindow:
                    Picker(isKo ? "닫기 방식" : "Mode", selection: $draftCloseMode) {
                        Text(isKo ? "현재 탭 / 창 닫기 (⌘W)" : "Close Tab / Window (⌘W)").tag(CloseWindowActionMode.closeTabOrWindow)
                        Text(isKo ? "창 전체 닫기 (⇧⌘W)" : "Close Entire Window (⇧⌘W)").tag(CloseWindowActionMode.closeWindow)
                    }
                    .pickerStyle(.segmented)
                case .media:
                    Picker(isKo ? "미디어" : "Media", selection: $draftMediaKind) {
                        Text(isKo ? "재생 / 일시정지" : "Play / Pause").tag(MacSuiteMediaControlKind.playPause)
                        Text(isKo ? "다음 곡" : "Next Track").tag(MacSuiteMediaControlKind.nextTrack)
                        Text(isKo ? "이전 곡" : "Previous Track").tag(MacSuiteMediaControlKind.previousTrack)
                        Text(isKo ? "음량 올리기" : "Volume Up").tag(MacSuiteMediaControlKind.volumeUp)
                        Text(isKo ? "음량 내리기" : "Volume Down").tag(MacSuiteMediaControlKind.volumeDown)
                        Text(isKo ? "음소거" : "Mute").tag(MacSuiteMediaControlKind.mute)
                    }
                    .pickerStyle(.menu)
                case .missionControl, .toggleKorean:
                    EmptyView()
                }

                HStack {
                    Toggle(isKo ? "추가 보조키 허용 (Karabiner optional: any)" : "Allow extra modifiers (optional: any)",
                           isOn: $draftOptionalAny)
                        .font(.caption)
                    Spacer()
                    Button(isKo ? "단축키 추가" : "Add Shortcut") {
                        commitDraftShortcut()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canCommitDraftShortcut)
                }

                if let recordError {
                    Text(recordError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !service.shortcutRules.isEmpty {
                    Divider()
                    VStack(spacing: 6) {
                        ForEach(service.shortcutRules) { rule in
                            HStack(spacing: 8) {
                                Image(systemName: rule.action.symbolName)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(rule.action.displayLabel(language: l10n.language))
                                        .font(.callout)
                                        .lineLimit(1)
                                    if rule.optionalAnyModifiers {
                                        Text(isKo ? "추가 보조키 허용" : "optional: any")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(rule.shortcut?.displayString ?? rule.shortcutStorage)
                                    .font(.system(.caption, design: .monospaced).weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                Toggle("", isOn: Binding(
                                    get: { rule.enabled },
                                    set: { val in
                                        var copy = rule
                                        copy.enabled = val
                                        service.updateShortcutRule(copy)
                                    }
                                ))
                                .labelsHidden()
                                Button {
                                    service.removeShortcutRule(id: rule.id)
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Per-Keyboard HID Key Remapper

    private func hidRemapTab(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard {
                SettingsRow(symbol: "keyboard", title: strings.hidEnableLabel, caption: strings.hidEnableCaption) {
                    Toggle(strings.hidEnableLabel, isOn: $hidEnabled)
                        .labelsHidden()
                        .onChange(of: hidEnabled) { _, _ in
                            service.syncWithPreferences()
                        }
                }

                if !hidManager.statusMessage.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: hidManager.skippedBecauseKarabiner ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(hidManager.skippedBecauseKarabiner ? .orange : .green)
                        Text(hidManager.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(strings.restoreHIDButton) {
                            service.restoreAllHIDKeys()
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }

            SettingsCard(title: strings.addHIDRuleSection) {
                HStack(spacing: 8) {
                    Picker(isKo ? "대상 키보드" : "Keyboard", selection: $draftDeviceID) {
                        Text(isKo ? "모든 물리 키보드 (전역)" : "All Physical Keyboards (Global)").tag("global")
                        Text(isKo ? "MacBook 내장 키보드만" : "Built-in Keyboard Only").tag("builtin")
                        Text(isKo ? "외장 키보드만 (매직키보드/USB)" : "External Keyboards Only").tag("external")
                        ForEach(hidManager.connectedKeyboards) { kb in
                            Text(kb.isBuiltIn ? "\(kb.productName) (내장)" : kb.productName).tag(kb.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minWidth: 220, maxWidth: 320)

                    Button {
                        hidManager.refreshConnectedKeyboards()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.small)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Picker(isKo ? "원래 키" : "From", selection: $draftFromKey) {
                            ForEach(HIDRemapKey.allCases) { k in
                                Text(k.displayName(korean: isKo)).tag(k)
                            }
                        }
                        .pickerStyle(.menu)

                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)

                        Picker(isKo ? "바꿀 키" : "To", selection: $draftToKey) {
                            ForEach(HIDRemapKey.allCases) { k in
                                Text(k.displayName(korean: isKo)).tag(k)
                            }
                        }
                        .pickerStyle(.menu)

                        Button(isKo ? "규칙 추가" : "Add") {
                            let targetDevice: KeyboardDeviceDescriptor? = {
                                if draftDeviceID == "builtin" { return .builtInOnly }
                                if draftDeviceID == "external" { return .externalOnly }
                                return hidManager.connectedKeyboards.first { $0.id == draftDeviceID }
                            }()
                            service.addHIDRule(HIDKeyRemapRule(device: targetDevice, from: draftFromKey, to: draftToKey))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Picker(isKo ? "원래 키" : "From", selection: $draftFromKey) {
                                ForEach(HIDRemapKey.allCases) { k in
                                    Text(k.displayName(korean: isKo)).tag(k)
                                }
                            }
                            .pickerStyle(.menu)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.secondary)
                            Picker(isKo ? "바꿀 키" : "To", selection: $draftToKey) {
                                ForEach(HIDRemapKey.allCases) { k in
                                    Text(k.displayName(korean: isKo)).tag(k)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        HStack {
                            Spacer()
                            Button(isKo ? "규칙 추가" : "Add") {
                                let targetDevice: KeyboardDeviceDescriptor? = {
                                    if draftDeviceID == "builtin" { return .builtInOnly }
                                    if draftDeviceID == "external" { return .externalOnly }
                                    return hidManager.connectedKeyboards.first { $0.id == draftDeviceID }
                                }()
                                service.addHIDRule(HIDKeyRemapRule(device: targetDevice, from: draftFromKey, to: draftToKey))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }

                // Quick common presets anyone can click
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        hidQuickAddButtons(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(isKo ? "자주 쓰는 예시:" : "Quick add:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            hidQuickAddButtonsOnly(isKo: isKo)
                        }
                    }
                }

                if !service.hidRules.isEmpty {
                    Divider()
                    VStack(spacing: 6) {
                        ForEach(service.hidRules) { rule in
                            HStack(spacing: 8) {
                                Text(rule.device?.productName ?? (isKo ? "전역" : "Global"))
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                Text("\(rule.from.displayName(korean: isKo))  →  \(rule.to.displayName(korean: isKo))")
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Toggle("", isOn: Binding(
                                    get: { rule.enabled },
                                    set: { val in
                                        var copy = rule
                                        copy.enabled = val
                                        service.updateHIDRule(copy)
                                    }
                                ))
                                .labelsHidden()
                                Button {
                                    service.removeHIDRule(id: rule.id)
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func hidQuickAddButtons(isKo: Bool) -> some View {
        Text(isKo ? "자주 쓰는 예시:" : "Quick add:")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
        hidQuickAddButtonsOnly(isKo: isKo)
    }

    @ViewBuilder
    private func hidQuickAddButtonsOnly(isKo: Bool) -> some View {
        Button(isKo ? "Fn ↔ 왼쪽 ⌘" : "Swap Fn ↔ L⌘") {
            let target: KeyboardDeviceDescriptor? = {
                if draftDeviceID == "builtin" { return .builtInOnly }
                if draftDeviceID == "external" { return .externalOnly }
                return hidManager.connectedKeyboards.first { $0.id == draftDeviceID }
            }()
            service.addHIDRule(HIDKeyRemapRule(device: target, from: .fnGlobe, to: .leftCommand))
            service.addHIDRule(HIDKeyRemapRule(device: target, from: .leftCommand, to: .fnGlobe))
        }
        .controlSize(.mini)
        .fixedSize(horizontal: true, vertical: false)

        Button(isKo ? "\\ → 앞으로 삭제" : "\\ → Forward Delete") {
            let target: KeyboardDeviceDescriptor? = {
                if draftDeviceID == "builtin" { return .builtInOnly }
                if draftDeviceID == "external" { return .externalOnly }
                return hidManager.connectedKeyboards.first { $0.id == draftDeviceID }
            }()
            service.addHIDRule(HIDKeyRemapRule(device: target, from: .backslash, to: .forwardDelete))
        }
        .controlSize(.mini)
        .fixedSize(horizontal: true, vertical: false)

        Button(isKo ? "Caps Lock → Esc" : "Caps Lock → Esc") {
            let target: KeyboardDeviceDescriptor? = {
                if draftDeviceID == "builtin" { return .builtInOnly }
                if draftDeviceID == "external" { return .externalOnly }
                return hidManager.connectedKeyboards.first { $0.id == draftDeviceID }
            }()
            service.addHIDRule(HIDKeyRemapRule(device: target, from: .capsLock, to: .escape))
        }
        .controlSize(.mini)
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Tab 3: Easy 1-Click Korean/English Trigger Setup

    private func koreanKeyTab(isKo: Bool) -> some View {
        SettingsCard(title: strings.koreanPresetSection) {
            HStack {
                Text(isKo
                     ? "현재 TailIME 상태: \(tailIME.currentLanguage.displayName) · 활성 트리거 \(tailIME.settings.userTriggers.count)개"
                     : "Current TailIME: \(tailIME.currentLanguage.displayName) · \(tailIME.settings.userTriggers.count) active trigger(s)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(strings.openTailIMEButton) {
                    SettingsRouter.shared.request(FeatureSettingsDestination(.tailIME))
                }
                .controlSize(.small)
            }

            Divider()

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                ForEach(KoreanEnglishQuickPreset.allCases) { preset in
                    Button {
                        service.applyKoreanEnglishPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.title(korean: isKo))
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(preset.subtitle(korean: isKo))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Helpers & Karabiner Sheet

    private var canCommitDraftShortcut: Bool {
        guard draftShortcut != nil else { return false }
        switch draftKind {
        case .openApp: return !draftAppName.isEmpty || !draftAppBundleID.isEmpty
        case .openFolder: return !draftFolderPath.isEmpty
        default: return true
        }
    }

    private func commitDraftShortcut() {
        guard let sc = draftShortcut else { return }
        let action: MacSuiteInputAction
        let name: String
        switch draftKind {
        case .openApp:
            action = .openApp(bundleID: draftAppBundleID, appName: draftAppName, toggleHide: draftAppToggleHide)
            name = draftAppName
        case .openFolder:
            let display = (draftFolderPath as NSString).lastPathComponent
            action = .openFolder(path: draftFolderPath, displayName: display)
            name = display
        case .windowLayout:
            action = .windowLayout(actionRawValue: draftWindowAction.rawValue)
            name = draftWindowAction.title(FeatureStrings.windowLayout(l10n.language))
        case .appCommand:
            action = .appCommand(kind: draftAppCommand)
            name = action.displayLabel(language: l10n.language)
        case .closeWindow:
            action = .closeWindowOrTab(mode: draftCloseMode)
            name = action.displayLabel(language: l10n.language)
        case .missionControl:
            action = .missionControl
            name = "Mission Control"
        case .toggleKorean:
            action = .toggleKoreanEnglish
            name = "Korean/English"
        case .media:
            action = .mediaControl(kind: draftMediaKind)
            name = action.displayLabel(language: l10n.language)
        }
        if !enabled { enabled = true }
        service.addShortcutRule(KeyboardShortcutRule(
            name: name,
            shortcut: sc,
            optionalAnyModifiers: draftOptionalAny,
            action: action
        ))
        draftShortcut = nil
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let bundle = Bundle(url: url)
            draftAppBundleID = bundle?.bundleIdentifier ?? ""
            draftAppName = url.deletingPathExtension().lastPathComponent
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            draftFolderPath = url.path
        }
    }

    private func openRecommendedPreset() {
        let running = HIDRemapper.isKarabinerRunning()
        karabinerPreview = KarabinerImportSupport.builtInRecommendedPreset(
            karabinerRunning: running,
            isInstalledApp: { bundleID, appName in
                MacSuiteInputActionExecutor.isApplicationInstalled(bundleID: bundleID, appName: appName)
            }
        )
    }

    private func openKarabinerFilePicker() {
        let running = HIDRemapper.isKarabinerRunning()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json, .zip]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url,
           let preview = KarabinerImportSupport.load(at: url, karabinerRunning: running) {
            karabinerPreview = preview
        }
    }

    private func karabinerImportSheet(preview: KarabinerImportPreview) -> some View {
        KarabinerImportSheetView(preview: preview) { selectedShortcuts, selectedHID, enableHomeEnd in
            service.applyKarabinerImport(
                shortcuts: selectedShortcuts,
                hidRules: selectedHID,
                enableHomeEnd: enableHomeEnd
            )
            karabinerPreview = nil
        } onCancel: {
            karabinerPreview = nil
        }
    }
}

private struct KarabinerPreviewSheetItem: Identifiable {
    let id = UUID()
    let preview: KarabinerImportPreview
}

private struct KarabinerImportSheetView: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var shortcutItems: [KarabinerImportShortcutItem]
    @State private var hidItems: [KarabinerImportHIDItem]
    @State private var importHomeEnd: Bool
    let profileName: String
    let karabinerIsRunning: Bool
    let onImport: ([KeyboardShortcutRule], [HIDKeyRemapRule], Bool) -> Void
    let onCancel: () -> Void

    init(preview: KarabinerImportPreview,
         onImport: @escaping ([KeyboardShortcutRule], [HIDKeyRemapRule], Bool) -> Void,
         onCancel: @escaping () -> Void) {
        _shortcutItems = State(initialValue: preview.shortcutItems)
        _hidItems = State(initialValue: preview.hidItems)
        _importHomeEnd = State(initialValue: preview.enablesHomeEndNavigation)
        profileName = preview.profileName
        karabinerIsRunning = preview.karabinerIsRunning
        self.onImport = onImport
        self.onCancel = onCancel
    }

    var body: some View {
        let isKo = l10n.language == .ko
        VStack(alignment: .leading, spacing: 12) {
            Text(isKo ? "Karabiner 설정 가져오기 미리보기 (\(profileName))" : "Karabiner Import Preview (\(profileName))")
                .font(.headline)

            if karabinerIsRunning {
                Label(isKo
                      ? "Karabiner-Elements가 실행 중입니다. 키 변경(HID) 규칙은 가져오되 Karabiner를 끄기 전까지 충돌 방지를 위해 자동 대기합니다."
                      : "Karabiner-Elements is running. Imported HID rules will wait until Karabiner is stopped to avoid conflicts.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(isKo ? "Home / End 줄 처음·끝 이동 가져오기" : "Import Home / End line navigation", isOn: $importHomeEnd)
                .font(.callout)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !shortcutItems.isEmpty {
                        Text(isKo ? "단축키 규칙 (\(shortcutItems.count))" : "Shortcut rules (\(shortcutItems.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach($shortcutItems) { $item in
                            HStack(spacing: 8) {
                                Toggle("", isOn: $item.selected)
                                    .labelsHidden()
                                    .disabled(item.shortcutRule == nil)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.ruleDescription).font(.callout).lineLimit(1)
                                    statusBadge(item.status, isKo: isKo)
                                }
                                Spacer()
                                if let sc = item.shortcutRule?.shortcut {
                                    Text(sc.displayString)
                                        .font(.system(.caption, design: .monospaced))
                                }
                            }
                        }
                    }

                    if !hidItems.isEmpty {
                        Divider()
                        Text(isKo ? "키보드 키 변경 (\(hidItems.count))" : "Key remaps (\(hidItems.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach($hidItems) { $item in
                            HStack(spacing: 8) {
                                Toggle("", isOn: $item.selected)
                                    .labelsHidden()
                                    .disabled(item.hidRule == nil)
                                Text(item.scopeLabel)
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                if let h = item.hidRule {
                                    Text("\(h.from.displayName(korean: isKo)) → \(h.to.displayName(korean: isKo))")
                                        .font(.callout)
                                } else {
                                    statusBadge(item.status, isKo: isKo)
                                }
                                Spacer()
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 340)

            HStack {
                Text(isKo ? "원본 karabiner.json은 절대 수정하지 않습니다." : "Your karabiner.json is never modified.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(isKo ? "취소" : "Cancel", action: onCancel)
                Button(isKo ? "선택 항목 가져오기" : "Import Selected") {
                    let chosenShortcuts = shortcutItems.filter(\.selected).compactMap(\.shortcutRule)
                    let chosenHID = hidItems.filter(\.selected).compactMap(\.hidRule)
                    onImport(chosenShortcuts, chosenHID, importHomeEnd)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    @ViewBuilder
    private func statusBadge(_ status: KarabinerImportItemStatus, isKo: Bool) -> some View {
        switch status {
        case .ready:
            Text(isKo ? "가져오기 가능" : "Ready").font(.caption2).foregroundStyle(.green)
        case let .conflict(msg):
            Text(isKo ? "충돌: \(msg)" : "Conflict: \(msg)").font(.caption2).foregroundStyle(.orange)
        case let .unsupported(msg):
            Text(isKo ? "미지원: \(msg)" : "Unsupported: \(msg)").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
