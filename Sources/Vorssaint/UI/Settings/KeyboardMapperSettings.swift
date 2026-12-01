// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

private enum KeyboardMapperTab: String, CaseIterable, Identifiable {
    case shortcuts, koreanKey
    var id: String { rawValue }
}

private enum NewShortcutActionKind: String, CaseIterable, Identifiable {
    case openApp, openFolder, windowLayout, appCommand, closeWindow, missionControl, toggleKorean, media
    var id: String { rawValue }
}

/// Unified Keyboard Shortcuts, Karabiner-Elements Companion, and Standalone Korean/English Key view (v1.5.0).
/// - Tab 1: Reliable global shortcuts (Carbon + CGEventTap with per-rule conflict detection),
///          immediate MacSuite popular toggles (Home/End, ₩→`, Shift+Backspace→⌦), and
///          Karabiner-Elements Companion popular toggle rules (generated cleanly as an asset file,
///          never mutating `karabiner.json`).
/// - Tab 2: 1-Click Korean/English key setup via TailIME — works smoothly WITHOUT Karabiner as well
///          as in Karabiner F18 companion mode.
struct KeyboardMapperSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = KeyboardMapperService.shared
    @ObservedObject private var tailIME = TailIMEService.shared

    @AppStorage(DefaultsKey.keyboardMapperEnabled) private var enabled = false
    @AppStorage(DefaultsKey.keyboardMapperHomeEndEnabled) private var homeEndEnabled = false
    @AppStorage(DefaultsKey.keyboardMapperKoreanWonToBacktick) private var koreanWonToBacktick = false
    @AppStorage(DefaultsKey.keyboardMapperShiftBackspaceForwardDelete) private var shiftBackspaceForwardDelete = false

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

    // Karabiner read-only shortcut import preview state
    @State private var karabinerPreview: KarabinerImportPreview?

    private var strings: KeyboardMapperStrings { FeatureStrings.keyboardMapper(l10n.language) }

    var body: some View {
        let isKo = l10n.language == .ko
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        headerTitleBlock
                        Spacer(minLength: 8)
                        headerActionButtons(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        headerTitleBlock
                        headerActionButtons(isKo: isKo)
                    }
                }

                // Live engine health + running companion/conflict apps + live key tester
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
                             ?? (isKo ? "키보드에서 단축키를 눌러 보세요. 수신된 keyCode·모디파이어·매칭 결과가 여기 표시됩니다." : "Press any shortcut to inspect keyCode, modifiers, and rule match."))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !service.detectedUtilities.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(service.detectedUtilities) { util in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: util.role == .companion ? "link.circle.fill" : "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(util.role == .companion ? Color.accentColor : Color.orange)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(util.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(isKo ? util.noteKo : util.noteEn)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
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
                             ? "마우스 버튼·가로 휠 동작 설정은 설정 › 마우스 최상단에서 바로 구성할 수 있습니다."
                             : "Configure standard mouse button & side-wheel actions at the top of Settings › Mouse.")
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
                    Text(strings.tabKoreanKey).tag(KeyboardMapperTab.koreanKey)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch activeTab {
                case .shortcuts:
                    shortcutsAndTogglesTab(isKo: isKo)
                case .koreanKey:
                    koreanKeyTab(isKo: isKo)
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshCompanionEnvironment()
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

    private var headerTitleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.pageTitle).font(.title2.bold())
            Text(strings.hubDescription)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headerActionButtons(isKo: Bool) -> some View {
        HStack(spacing: 6) {
            Button(isKo ? "추천 단축키" : "Recommended Shortcuts") {
                openRecommendedPreset()
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)

            Menu(strings.importKarabinerButton) {
                if FileManager.default.fileExists(atPath: KarabinerImportSupport.defaultConfigPath) {
                    Button(isKo ? "이 Mac의 karabiner.json에서 단축키 읽기" : "Read Shortcuts from ~/.config/karabiner/karabiner.json") {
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

    // MARK: - Tab 1: Shortcuts & Popular Toggles (MacSuite Immediate + Karabiner Companion)

    private func shortcutsAndTogglesTab(isKo: Bool) -> some View {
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

                // Immediate MacSuite CGEventTap toggles (zero Karabiner required)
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

                SettingsRow(symbol: "character.bubble",
                            title: strings.rightCmdKoreanLabel,
                            caption: isKo
                                ? "Karabiner 없이도 오른쪽 ⌘ 단독으로 즉시 한영 전환합니다 (Karabiner 실행 시 F18 수신으로 자동 전환)."
                                : "Instant Korean/English switch with Right Command even without Karabiner.") {
                    Toggle("", isOn: Binding(
                        get: { service.isRightCommandKoreanEnabled },
                        set: { service.setRightCommandKorean($0) }
                    ))
                    .labelsHidden()
                }

                Divider()

                // Karabiner-Elements Companion Popular Toggle Rules
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "keyboard.badge.ellipsis")
                            .foregroundStyle(Color.accentColor)
                        Text(isKo ? "Karabiner-Elements 동반자 인기 토글 (저수준 키 변경)" : "Karabiner-Elements Companion Toggles (Low-Level Key Swaps)")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(service.karabinerStatus.isRunning
                             ? (isKo ? "Karabiner 실행 중" : "Karabiner Running")
                             : (service.karabinerStatus.isInstalled
                                ? (isKo ? "Karabiner 설치됨" : "Karabiner Installed")
                                : (isKo ? "Karabiner 미설치" : "Karabiner Not Installed")))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(service.karabinerStatus.isRunning ? Color.green : Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((service.karabinerStatus.isRunning ? Color.green : Color.secondary).opacity(0.14), in: Capsule())
                    }
                    Text(isKo
                         ? "Fn·보조키·물리 키 치환은 DriverKit을 쓰는 Karabiner-Elements가 가장 안정적입니다. 아래 인기 토글을 고른 뒤 불러오기를 누르면 karabiner.json을 직접 수정하지 않고 공식 Complex Modifications 규칙으로 추가할 수 있습니다."
                         : "Low-level hardware key swaps belong in Karabiner-Elements (DriverKit). Choose your toggles below and import them cleanly as standard Complex Modifications — MacSuite never mutates karabiner.json.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if service.karabinerStatus.isInstalled && !service.karabinerStatus.configReadable {
                        Text(isKo
                             ? "karabiner.json을 아직 읽을 수 없어 현재 적용 상태를 표시하지 못합니다 (Karabiner 첫 실행 후 자동 인식됩니다)."
                             : "Unable to read karabiner.json yet; applied-rule badges appear once Karabiner creates its config.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if service.karabinerStatus.hasSimpleModificationOnFnOrCmd {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text(isKo
                                 ? "Karabiner의 Simple Modifications에 이미 Fn 또는 왼쪽 ⌘ 변경이 설정되어 있습니다. Complex 규칙과 중복 적용되지 않도록 확인하세요."
                                 : "Your Karabiner Simple Modifications already remap Fn or Left Command. Check for overlap before enabling the Complex rule.")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }

                karabinerToggleRow(
                    symbol: "globe",
                    title: strings.fnCmdSwapLabel,
                    caption: isKo
                        ? "MacBook 내장 키보드에만 적용(is_built_in_keyboard). 시스템 설정 › 키보드 › 🌐 키 누르면: '동작 안 함'을 권장합니다."
                        : "Built-in keyboard only (is_built_in_keyboard). Set System Settings › Keyboard › Press 🌐 key to 'Do Nothing'.",
                    applied: service.karabinerStatus.appliedRuleIDs.contains(.builtInFnCommandSwap),
                    isKo: isKo
                ) {
                    Toggle("", isOn: Binding(
                        get: { service.karabinerSelection.builtInFnCommandSwap },
                        set: { val in service.updateKarabinerSelection { $0.builtInFnCommandSwap = val } }
                    ))
                    .labelsHidden()
                }

                karabinerToggleRow(
                    symbol: "delete.right",
                    title: strings.backslashDeleteLabel,
                    caption: isKo
                        ? "ANSI 키보드의 Enter 위 \\ 키를 앞으로 삭제(⌦)로 변경합니다."
                        : "Maps Backslash (\\) to Forward Delete (⌦) on ANSI keyboards.",
                    applied: service.karabinerStatus.appliedRuleIDs.contains(.backslashToForwardDelete),
                    isKo: isKo
                ) {
                    Toggle("", isOn: Binding(
                        get: { service.karabinerSelection.backslashToForwardDelete },
                        set: { val in service.updateKarabinerSelection { $0.backslashToForwardDelete = val } }
                    ))
                    .labelsHidden()
                }

                karabinerToggleRow(
                    symbol: "keyboard",
                    title: strings.externalModifierLabel,
                    caption: isKo
                        ? "외장 키보드에서만 하단 보조키 배열을 변경합니다 (내장 키보드 영향 없음)."
                        : "Remaps bottom-row modifiers on external keyboards only (built-in untouched).",
                    applied: service.karabinerStatus.appliedRuleIDs.contains(.externalModifierCycle)
                        || service.karabinerStatus.appliedRuleIDs.contains(.externalPCSwapCtrlCmd),
                    isKo: isKo
                ) {
                    Picker("", selection: Binding(
                        get: { service.karabinerSelection.externalModifierLayout },
                        set: { val in service.updateKarabinerSelection { $0.externalModifierLayout = val } }
                    )) {
                        ForEach(KarabinerExternalModifierOption.allCases) { opt in
                            Text(opt.label(korean: isKo)).tag(opt)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 220, maxWidth: 295)
                }

                karabinerToggleRow(
                    symbol: "capslock",
                    title: strings.capsLockQuickLabel,
                    caption: isKo
                        ? "Caps Lock을 Esc 또는 Control로 사용합니다 (Caps Lock 한영 전환과는 상호 배타)."
                        : "Use Caps Lock as Escape or Left Control (mutually exclusive with Caps Lock Korean toggle).",
                    applied: service.karabinerStatus.appliedRuleIDs.contains(.capsLockToEscape)
                        || service.karabinerStatus.appliedRuleIDs.contains(.capsLockToLeftControl),
                    isKo: isKo
                ) {
                    Picker("", selection: Binding(
                        get: { service.karabinerSelection.capsLockRole },
                        set: { val in service.updateKarabinerSelection { $0.capsLockRole = val } }
                    )) {
                        ForEach(KarabinerCapsLockOption.allCases) { opt in
                            Text(opt.label(korean: isKo)).tag(opt)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 165, maxWidth: 220)
                }

                karabinerToggleRow(
                    symbol: "globe.asia.australia",
                    title: isKo ? "오른쪽 ⌘ → F18 (Karabiner + TailIME 한영키)" : "Right ⌘ → F18 (Karabiner + TailIME Korean Key)",
                    caption: isKo
                        ? "Karabiner 사용 중 오른쪽 ⌘를 지연 없는 전용 한영 전환 키(F18)로 보냅니다."
                        : "Maps Right Command to F18 in Karabiner for zero-lag TailIME switching.",
                    applied: service.karabinerStatus.appliedRuleIDs.contains(.rightCommandToF18),
                    isKo: isKo
                ) {
                    Toggle("", isOn: Binding(
                        get: { service.karabinerSelection.rightCommandToF18 },
                        set: { val in service.updateKarabinerSelection { $0.rightCommandToF18 = val } }
                    ))
                    .labelsHidden()
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        karabinerActionButtons(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        karabinerActionButtons(isKo: isKo)
                    }
                }
                .padding(.top, 2)
            }

            // Card 2: Global Shortcut Launcher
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
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.action.displayLabel(language: l10n.language))
                                        .font(.callout)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if rule.optionalAnyModifiers {
                                            Text(isKo ? "추가 보조키 허용" : "optional: any")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        if service.carbonFailedRuleIDs.contains(rule.id) {
                                            Text(isKo ? "Carbon 등록 실패 (다른 앱/시스템 점유 가능)" : "Carbon registration failed (combo may be claimed)")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                        }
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

    @ViewBuilder
    private func karabinerToggleRow<Control: View>(
        symbol: String,
        title: String,
        caption: String,
        applied: Bool,
        isKo: Bool,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    if applied {
                        Text(isKo ? "Karabiner 적용됨" : "Active in Karabiner")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.14), in: Capsule())
                    }
                }
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func karabinerActionButtons(isKo: Bool) -> some View {
        Button {
            service.exportAndImportToKarabiner()
        } label: {
            Label(
                isKo
                    ? "Karabiner에 규칙 불러오기 (\(service.karabinerSelection.selectedCount)개)"
                    : "Import \(service.karabinerSelection.selectedCount) Rule(s) to Karabiner",
                systemImage: "square.and.arrow.down.on.square"
            )
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(!service.karabinerSelection.hasAnySelected)

        Button(isKo ? "JSON 파일 저장…" : "Export JSON…") {
            exportKarabinerJSONPanel()
        }
        .controlSize(.small)
        .disabled(!service.karabinerSelection.hasAnySelected)

        if !service.karabinerStatus.isInstalled {
            Button(isKo ? "Karabiner-Elements 설치 페이지" : "Get Karabiner-Elements") {
                if let url = URL(string: "https://karabiner-elements.pqrs.org/") {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.small)
        }

        Spacer(minLength: 4)

        Button {
            service.refreshCompanionEnvironment()
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .controlSize(.small)
        .help(isKo ? "Karabiner 적용 상태 새로고침" : "Refresh Karabiner status")
    }

    // MARK: - Tab 2: Easy 1-Click Korean/English Key Setup (Works WITH or WITHOUT Karabiner)

    private func koreanKeyTab(isKo: Bool) -> some View {
        SettingsCard(title: strings.koreanPresetSection) {
            // Live standalone vs Karabiner companion status card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: tailIME.standaloneTailIMEConflict
                          ? "exclamationmark.triangle.fill"
                          : (tailIME.karabinerRunning ? "link.circle.fill" : "checkmark.circle.fill"))
                        .foregroundStyle(tailIME.standaloneTailIMEConflict ? .orange : (tailIME.karabinerRunning ? Color.accentColor : .green))
                    Text(isKo
                         ? "현재 TailIME: \(tailIME.currentLanguage.displayName) · 활성 트리거 \(tailIME.settings.userTriggers.count)개"
                         : "TailIME: \(tailIME.currentLanguage.displayName) · \(tailIME.settings.userTriggers.count) active trigger(s)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button(strings.openTailIMEButton) {
                        SettingsRouter.shared.request(FeatureSettingsDestination(.tailIME))
                    }
                    .controlSize(.small)
                }

                if tailIME.standaloneTailIMEConflict {
                    Text(isKo
                         ? "단독 TailIME.app이 실행 중입니다. 충돌을 피하려면 단독 TailIME 앱을 종료한 뒤 아래 프리셋을 선택하세요."
                         : "Standalone TailIME.app is running. Quit it before activating MacSuite's integrated Korean/English key.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if tailIME.karabinerRunning {
                    HStack(alignment: .center, spacing: 8) {
                        Text(isKo
                             ? "Karabiner-Elements 실행 중: MacSuite는 F18 수신에 집중하고 물리 키 변경은 Karabiner에 맡깁니다. Shift+Space / Ctrl+Space는 즉시 동작하며, 오른쪽 ⌘ 한영키는 아래 버튼으로 Karabiner에 한 번만 추가하면 됩니다."
                             : "Karabiner-Elements is running: MacSuite listens for F18 while Karabiner owns hardware remaps. Shift+Space / Ctrl+Space work immediately, or import Right ⌘ → F18 into Karabiner.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(isKo ? "오른쪽 ⌘→F18 불러오기" : "Import Right ⌘→F18") {
                            service.updateKarabinerSelection { $0.rightCommandToF18 = true }
                            service.exportAndImportToKarabiner()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if service.karabinerStatus.hasAnyCapsLockRemap
                        || service.karabinerStatus.appliedRuleIDs.contains(.capsLockToEscape)
                        || service.karabinerStatus.appliedRuleIDs.contains(.capsLockToLeftControl) {
                        Text(isKo
                             ? "주의: 현재 Karabiner-Elements에 Caps Lock → Esc/Control 규칙이 활성화되어 있습니다. Caps Lock 한영키를 쓰려면 Karabiner에서 먼저 해제하세요."
                             : "Warning: Karabiner-Elements currently maps Caps Lock to Escape/Control. Disable it in Karabiner before using Caps Lock for Korean/English.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(isKo
                         ? "Karabiner 없이 단독 동작 모드: 오른쪽 ⌘ · Caps Lock · 오른쪽 ⌥를 MacSuite가 직접 한영키로 변경합니다 (잠자기 복귀 및 외장 키보드 재연결 시 자동 유지).\(tailIME.hidRemapStatusMessage.isEmpty ? "" : " · \(tailIME.hidRemapStatusMessage)")"
                         : "Standalone Mode (No Karabiner needed): MacSuite directly remaps Right ⌘ / Caps Lock / Right ⌥ for Korean/English switching and automatically restores across sleep & keyboard reconnects.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Divider()

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                ForEach(KoreanEnglishQuickPreset.allCases) { preset in
                    let isSelected = isPresetActive(preset)
                    Button {
                        service.applyKoreanEnglishPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(preset.title(korean: isKo))
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            Text(preset.subtitle(korean: isKo))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            (isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func isPresetActive(_ preset: KoreanEnglishQuickPreset) -> Bool {
        guard AppFeature.tailIME.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.tailIMEEnabled) else {
            return false
        }
        let s = tailIME.settings
        switch preset {
        case .rightCommand:
            return s.optionalHIDRemapEnabled && s.optionalHIDSourceUsage == HIDKeyUsage.rightCommand
        case .capsLock:
            return s.optionalHIDRemapEnabled && s.optionalHIDSourceUsage == HIDKeyUsage.capsLock
        case .rightOption:
            return s.optionalHIDRemapEnabled && s.optionalHIDSourceUsage == HIDKeyUsage.rightOption
        case .shiftSpace:
            return !s.optionalHIDRemapEnabled && s.userTriggers.contains { $0.keyCode == VirtualKeyCode.space && $0.modifiers == [.shift] }
        case .controlSpace:
            return !s.optionalHIDRemapEnabled && s.userTriggers.contains { $0.keyCode == VirtualKeyCode.space && $0.modifiers == [.control] }
        case .f18External:
            return !s.optionalHIDRemapEnabled && s.userTriggers.contains { $0.keyCode == VirtualKeyCode.f18 }
        }
    }

    // MARK: - Helpers & Karabiner Import Sheet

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

    private func exportKarabinerJSONPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = KarabinerCompanionSupport.defaultAssetFilename
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            service.exportKarabinerAsset(to: url)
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
    @State private var importHomeEnd: Bool
    let hidItems: [KarabinerImportHIDItem]
    let profileName: String
    let onImport: ([KeyboardShortcutRule], [HIDKeyRemapRule], Bool) -> Void
    let onCancel: () -> Void

    init(preview: KarabinerImportPreview,
         onImport: @escaping ([KeyboardShortcutRule], [HIDKeyRemapRule], Bool) -> Void,
         onCancel: @escaping () -> Void) {
        _shortcutItems = State(initialValue: preview.shortcutItems)
        _importHomeEnd = State(initialValue: preview.enablesHomeEndNavigation)
        hidItems = preview.hidItems
        profileName = preview.profileName
        self.onImport = onImport
        self.onCancel = onCancel
    }

    var body: some View {
        let isKo = l10n.language == .ko
        VStack(alignment: .leading, spacing: 12) {
            Text(isKo ? "Karabiner 단축키 가져오기 미리보기 (\(profileName))" : "Karabiner Shortcut Import Preview (\(profileName))")
                .font(.headline)

            Text(isKo
                 ? "앱·폴더·작업 단축키와 Home/End만 MacSuite로 가져옵니다. Fn·보조키 등 저수준 키 변경은 안정성을 위해 Karabiner-Elements에서 그대로 유지하세요."
                 : "Imports app/folder/action shortcuts and Home/End into MacSuite. Low-level key remaps stay managed by Karabiner-Elements for reliability.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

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
                    } else {
                        Text(isKo ? "가져올 앱/폴더 단축키가 없습니다." : "No importable app/folder shortcuts found.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                    let detectedHID = hidItems.compactMap(\.hidRule)
                    onImport(chosenShortcuts, detectedHID, importHomeEnd)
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
