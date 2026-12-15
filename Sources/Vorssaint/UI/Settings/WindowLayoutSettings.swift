// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct WindowLayoutSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var service = WindowLayoutService.shared
    @ObservedObject private var maximizer = WindowMaximizer.shared
    @AppStorage(DefaultsKey.windowMaximizeEnabled) private var maximizeEnabled = false
    @ObservedObject private var pointerDisplay = PointerDisplayService.shared
    @AppStorage(DefaultsKey.pointerDisplayEnabled) private var pointerDisplayEnabled = false
    @AppStorage(DefaultsKey.panelUtilityWindowLayout) private var showInPanel = true
    @AppStorage(DefaultsKey.windowLayoutShortcutsEnabled) private var shortcutsEnabled = true
    @AppStorage(DefaultsKey.windowDirectionalEnabled) private var directionalEnabled = false
    @AppStorage(DefaultsKey.windowDirectionalShortcut) private var directionalShortcutRaw = GlobalShortcut.windowDirectionalDefault.storageValue
    @AppStorage(DefaultsKey.windowEdgeSnapEnabled) private var edgeSnapEnabled = false
    @AppStorage(DefaultsKey.windowEdgeSnapDisabledZones) private var edgeSnapDisabledZones = ""
    @AppStorage(DefaultsKey.windowEdgeSnapZoneActions) private var edgeSnapZoneActions = ""
    @AppStorage(DefaultsKey.windowEdgeSnapRestoreOnDrag) private var edgeSnapRestoreOnDrag = false
    @AppStorage(DefaultsKey.windowGestureEnabled) private var gestureEnabled = false
    @AppStorage(DefaultsKey.windowGestureModifiers) private var gestureModifiers = WindowGestureSupport.defaultModifierStorageValue
    @AppStorage(DefaultsKey.windowGestureRaiseWindow) private var gestureRaiseWindow = false
    @AppStorage(DefaultsKey.windowLayoutWindowGap) private var windowGap = 0
    @AppStorage(DefaultsKey.windowLayoutScreenGap) private var screenGap = 0
    @AppStorage(DefaultsKey.windowReserveStageManagerSpace) private var reserveStageManagerSpace = false
    @AppStorage(DefaultsKey.windowLayoutMarginPercent) private var marginPercent = WindowLayoutMargin.defaultPercent
    @AppStorage(DefaultsKey.windowLayoutResizeStepPoints) private var resizeStepPoints = WindowLayoutResizeStep.defaultPoints
    @AppStorage(DefaultsKey.windowLayoutSideRepeatCyclesThirds) private var sideRepeatCyclesThirds = false
    @State private var directionalError: String?
    @State private var systemTilingEnabled = WindowEdgeSnapSupport.isSystemTilingEnabled
    @State private var rectanglePreview: RectangleImportPreview?
    @State private var rectangleImportStatus: String?
    @State private var rectangleRunning = RectangleImportSupport.isRectangleRunning()
    // Same preference the Switcher page exposes next to Dock Preview; it is
    // mirrored here because it is a window-juggling behavior people look for
    // on this page too.
    @AppStorage(DefaultsKey.dockClickCycleWindows) private var dockClickCycleWindows = false

    private var text: WindowLayoutFeatureStrings {
        FeatureStrings.windowLayout(l10n.language)
    }

    var body: some View {
        Form {
            if AppFeature.windowLayout.isAvailable {
                Section {
                    Toggle(text.showInPanel, isOn: $showInPanel)
                    Text(text.caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Label(text.permissionCaption, systemImage: "hand.raised")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !permissions.accessibility {
                Section(l10n.s.permissionRequired) {
                    PermissionRow(kind: .accessibility)
                }
            }

            // The green button override has no page of its own; it lives here
            // with the other window behaviors and keeps this page reachable
            // when it is the only one of the two still switched on in the hub.
            if AppFeature.windowMaximizer.isAvailable {
                windowMaximizerSection
            }

            if AppFeature.windowLayout.isAvailable || AppFeature.windowMaximizer.isAvailable {
                Section {
                    Toggle(WindowStageManagerStrings.localized(l10n.language).title,
                           isOn: $reserveStageManagerSpace)
                    Text(WindowStageManagerStrings.localized(l10n.language).caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if AppFeature.windowLayout.isAvailable {
                Section(text.gestureSection) {
                    Toggle(text.edgeSnapEnable, isOn: $edgeSnapEnabled)
                        .onChange(of: edgeSnapEnabled) { _, _ in
                            WindowLayoutService.shared.syncWithPreferences()
                        }
                    Text(text.edgeSnapCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    WindowEdgeSnapZonePicker(disabledZonesStorage: $edgeSnapDisabledZones,
                                             zoneActionsStorage: $edgeSnapZoneActions,
                                             text: text,
                                             resetTitle: l10n.s.shortcutReset)
                        .disabled(!edgeSnapEnabled)
                        .opacity(edgeSnapEnabled ? 1 : 0.45)
                        .onChange(of: edgeSnapDisabledZones) { _, _ in
                            WindowLayoutService.shared.syncWithPreferences()
                        }
                    Toggle(WindowEdgeSnapRestoreStrings.localized(l10n.language).title,
                           isOn: $edgeSnapRestoreOnDrag)
                        .disabled(!edgeSnapEnabled)
                    Text(WindowEdgeSnapRestoreStrings.localized(l10n.language).caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if systemTilingEnabled {
                        Label(text.edgeSnapSystemConflict, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        if edgeSnapEnabled {
                            Text(text.edgeSnapWaitingForSystem)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button(text.edgeSnapOpenSystemSettings) {
                            NSWorkspace.shared.open(WindowEdgeSnapSupport.desktopAndDockSettingsURL)
                        }
                        .controlSize(.small)
                    }
                    Toggle(text.gestureEnable, isOn: $gestureEnabled)
                        .onChange(of: gestureEnabled) { _, _ in
                            WindowLayoutService.shared.syncWithPreferences()
                        }
                    Text(text.gestureCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if gestureEnabled {
                        WindowGestureModifierPicker(storageValue: $gestureModifiers,
                                                    title: text.gestureModifiers)
                            .onChange(of: gestureModifiers) { _, _ in
                                WindowLayoutService.shared.syncWithPreferences()
                            }
                        WindowGestureHints(modifierStorage: gestureModifiers,
                                           moveText: text.gestureMove,
                                           resizeText: text.gestureResize)
                        Text(text.gestureResizeHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Toggle(text.gestureRaiseWindow, isOn: $gestureRaiseWindow)
                    }
                }

                Section(FeatureStrings.windowLayoutIgnoredApps(l10n.language).sectionTitle) {
                    WindowLayoutIgnoredAppsList()
                }

                Section(text.gapsSection) {
                    gapPicker(text.windowGap, selection: $windowGap)
                    gapPicker(text.screenGap, selection: $screenGap)
                    Text(text.gapsCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(text.shortcuts) {
                    Toggle(text.shortcuts, isOn: $shortcutsEnabled)
                        .onChange(of: shortcutsEnabled) { _, _ in
                            WindowLayoutService.shared.syncWithPreferences()
                        }
                    Text(text.shortcutsCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !service.failedShortcutActions.isEmpty {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Toggle(WindowDirectionalStrings.localized(l10n.language).title,
                           isOn: $directionalEnabled)
                        .onChange(of: directionalEnabled) { _, _ in service.syncWithPreferences() }
                    Text(WindowDirectionalStrings.localized(l10n.language).caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if directionalEnabled {
                        ShortcutRecorderButton(shortcut: directionalKeyShortcut,
                                               isEnabled: permissions.accessibility,
                                               waitingTitle: l10n.s.shortcutPressKeys,
                                               emptyTitle: directionalTrigger.displayString,
                                               notCapturedAction: { directionalError = l10n.s.shortcutNotCaptured },
                                               recordingChanged: { if $0 { directionalError = nil } },
                                               captureModifiersAction: { saveDirectionalTrigger(.modifiers($0)) },
                                               invalidAction: { directionalError = l10n.s.shortcutInvalid },
                                               captureAction: saveDirectionalShortcut)
                            .frame(width: 108)
                        if let directionalError {
                            Text(directionalError)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if service.directionalShortcutRegistrationFailed {
                            Text(l10n.s.shortcutUnavailable)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                // The pointer moves without Accessibility, so this sits outside
                // the window shortcuts toggle and works before that grant.
                Section {
                    Toggle(PointerDisplayStrings.localized(l10n.language).title,
                           isOn: $pointerDisplayEnabled)
                        .onChange(of: pointerDisplayEnabled) { _, _ in
                            // Also syncs the pointer key, and starts or stops
                            // watching app switches for Ignore apps.
                            service.syncWithPreferences()
                        }
                    Text(PointerDisplayStrings.localized(l10n.language).caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ShortcutPreferenceRow(role: .pointerNextDisplay,
                                          isEnabled: pointerDisplayEnabled,
                                          additionalConflict: {
                                              service.shortcutConflictTitle($0)
                                          }) {
                        pointerDisplay.syncWithPreferences()
                    }
                    if pointerDisplayEnabled, pointerDisplay.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Toggle(l10n.s.dockClickCycleWindows, isOn: $dockClickCycleWindows)
                        .onChange(of: dockClickCycleWindows) { _, _ in
                            DockClickService.shared.syncWithPreferences()
                        }
                    Text(l10n.s.dockClickCycleWindowsCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                placementSections

                Section(text.other) {
                    actionRow(.maximize)
                    actionRow(.marginMaximize)
                    marginSlider
                    actionRow(.maximizeHeight)
                    actionRow(.makeSmaller)
                    actionRow(.makeLarger)
                    resizeStepSlider
                    actionRow(.fullScreen)
                    actionRow(.center)
                    actionRow(.previousDisplay)
                    actionRow(.nextDisplay)
                    actionRow(.restore)
                    if let message = resultMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(resultColor)
                    }
                }

                rectangleCompatibilitySection
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            refreshSystemTilingState()
            rectangleRunning = RectangleImportSupport.isRectangleRunning()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemTilingState()
            rectangleRunning = RectangleImportSupport.isRectangleRunning()
        }
        .sheet(item: Binding(
            get: { rectanglePreview.map { RectanglePreviewSheetItem(preview: $0) } },
            set: { if $0 == nil { rectanglePreview = nil } }
        )) { item in
            rectangleImportPreviewSheet(item.preview)
        }
    }

    private var windowMaximizerSection: some View {
        Section {
            Toggle(l10n.s.windowMaximizeName, isOn: $maximizeEnabled)
                .onChange(of: maximizeEnabled) { _, _ in
                    WindowMaximizer.shared.syncWithPreferences()
                }
            Text(l10n.s.windowMaximizeCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
            if maximizeEnabled, maximizer.isRunning {
                Label(l10n.s.windowMaximizeActiveNow, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            WindowMaximizerExclusionsList()
        }
        .settingsFormSectionAnchor(.windowMaximizer)
    }

    private var directionalTrigger: WindowDirectionalTrigger {
        WindowDirectionalTrigger(storageValue: directionalShortcutRaw) ?? .key(.windowDirectionalDefault)
    }

    private var directionalKeyShortcut: GlobalShortcut {
        if case .key(let shortcut) = directionalTrigger { return shortcut }
        return .windowDirectionalDefault
    }

    private func saveDirectionalShortcut(_ shortcut: GlobalShortcut) {
        if let conflict = service.directionalShortcutConflictTitle(shortcut) {
            directionalError = String(format: l10n.s.shortcutConflictFormat, conflict)
            return
        }
        saveDirectionalTrigger(.key(shortcut))
    }

    private func saveDirectionalTrigger(_ trigger: WindowDirectionalTrigger) {
        directionalError = nil
        directionalShortcutRaw = trigger.storageValue
        service.syncWithPreferences()
    }

    /// The gaps take effect on the next placement — the engine reads them
    /// per apply — so the pickers need no service sync.
    private func gapPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(WindowLayoutGaps.presets, id: \.self) { value in
                Text(gapPresetTitle(value)).tag(value)
            }
        }
        .pickerStyle(.menu)
    }

    private func gapPresetTitle(_ value: Int) -> String {
        let name: String
        switch value {
        case 0: return text.gapNone
        case 8: name = text.gapTiny
        case 16: name = text.gapSmall
        case 32: name = text.gapMedium
        case 64: name = text.gapLarge
        case 128: name = text.gapExtraLarge
        default: return "\(value) px"
        }
        return "\(name) (\(value) px)"
    }

    private var marginSlider: some View {
        let pct = WindowLayoutMargin.sanitizedPercent(marginPercent)
        let coverage = Int((100.0 - pct * 2.0).rounded())
        return HStack(spacing: 12) {
            Slider(value: Binding(
                get: { pct },
                set: { marginPercent = WindowLayoutMargin.sanitizedPercent($0) }
            ), in: WindowLayoutMargin.percentRange, step: 1) {
                Text(text.marginPerEdge)
            }
            Text("\(Int(pct))% (\(coverage)%)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .trailing)
        }
    }

    private var resizeStepSlider: some View {
        let isKo = l10n.language == .ko
        let step = WindowLayoutResizeStep.sanitizedPoints(resizeStepPoints)
        return HStack(spacing: 12) {
            Slider(value: Binding(
                get: { step },
                set: { resizeStepPoints = WindowLayoutResizeStep.sanitizedPoints($0) }
            ), in: WindowLayoutResizeStep.pointsRange, step: 5) {
                Text(isKo ? "작게/크게 증감량" : "Smaller / Larger step")
            }
            Text("\(Int(step)) pt")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }

    private var rectangleCompatibilitySection: some View {
        let isKo = l10n.language == .ko
        return Section(isKo ? "창 배치 프리셋 · 외부 설정 가져오기" : "Window Presets & External Config Import") {
            if rectangleRunning {
                Label(isKo
                      ? "다른 창 관리 앱이 실행 중입니다. 같은 전역 단축키가 중복 등록되면 충돌할 수 있으니 MacSuite로 전환할 때 기존 앱을 종료해 주세요."
                      : "Another window manager app is currently running. Quit it when switching so global shortcuts do not collide.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button(isKo ? "표준 18종 창 배치 프리셋 적용" : "Apply Standard 18-Action Preset") {
                    let entries = RectangleImportSupport.actionKeyMap.map { _, action in
                        RectangleImportEntry(
                            action: action,
                            shortcut: RectangleImportSupport.recommendedPreset[action] ?? nil,
                            fromUserOverride: false,
                            conflictNote: nil
                        )
                    }
                    RectangleImportSupport.apply(entries: entries, marginPercent: 5.0, resizeStepPoints: 30.0)
                    WindowLayoutService.shared.syncWithPreferences()
                    rectangleImportStatus = isKo
                        ? "표준 18종 창 배치 단축키 프리셋(미지정 포함)을 적용했습니다."
                        : "Applied the standard 18-action window shortcut preset."
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(isKo ? "외부 창 배치 설정 가져오기 (.plist/.json)…" : "Import External Window Config (.plist/.json)…") {
                    loadRectanglePreview()
                }
                .controlSize(.small)
            }

            if let status = rectangleImportStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(isKo
                 ? "외부 창 관리 앱의 단축키 설정 파일(.plist/.json)은 읽기 전용으로만 분석하며 원본 파일을 수정하거나 다른 앱을 종료하지 않습니다. 마우스 버튼에도 18개 창 배치를 직접 배정할 수 있습니다."
                 : "Reads compatible external window-layout .plist/.json config files read-only without modifying them. All 18 actions can also be bound directly to mouse buttons even with keyboard shortcuts unassigned.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func loadRectanglePreview() {
        let isKo = l10n.language == .ko
        let conflictCheck: (GlobalShortcut, WindowLayoutAction) -> String? = { sc, action in
            if let role = GlobalShortcutRole.conflict(for: sc, excluding: nil) {
                return role.title(l10n.s)
            }
            return nil
        }
        if FileManager.default.fileExists(atPath: RectangleImportSupport.defaultPlistPath),
           let preview = RectangleImportSupport.loadFromFile(at: RectangleImportSupport.defaultPlistPath,
                                                             conflictResolver: conflictCheck) {
            rectanglePreview = preview
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = isKo ? "창 배치 단축키 설정 파일(.plist 또는 .json)을 선택하세요." : "Choose a compatible .plist or .json shortcut config file."
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url,
           let preview = RectangleImportSupport.loadFromFile(at: url.path, conflictResolver: conflictCheck) {
            rectanglePreview = preview
        } else {
            rectangleImportStatus = isKo
                ? "외부 설정 파일을 찾지 못했습니다. 표준 18종 프리셋 버튼을 바로 사용할 수 있습니다."
                : "No external config file loaded. You can apply the standard preset directly."
        }
    }

    private func rectangleImportPreviewSheet(_ preview: RectangleImportPreview) -> some View {
        let isKo = l10n.language == .ko
        return VStack(alignment: .leading, spacing: 12) {
            Text(isKo ? "외부 단축키 가져오기 미리보기" : "External Shortcut Import Preview")
                .font(.headline)
            Text(isKo
                 ? "출처: \(preview.sourceLabel) · 기본 프리셋: \(preview.usesAlternateDefaults ? "권장(Alternate)" : "클래식") + 사용자 덮어쓰기 합성"
                 : "Source: \(preview.sourceLabel) · Base: \(preview.usesAlternateDefaults ? "Recommended" : "Classic") + overrides")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(preview.entries) { entry in
                        HStack(spacing: 8) {
                            Text(entry.action.title(text))
                                .font(.callout)
                            if entry.fromUserOverride {
                                Text(isKo ? "사용자 지정" : "Custom")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            if let conflict = entry.conflictNote {
                                Text(isKo ? "충돌: \(conflict)" : "Conflict: \(conflict)")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Text(entry.shortcut?.displayString ?? (isKo ? "미지정" : "Unassigned"))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(entry.shortcut == nil ? .secondary : .primary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(maxHeight: 320)

            HStack {
                Spacer()
                Button(isKo ? "취소" : "Cancel") { rectanglePreview = nil }
                Button(isKo ? "18개 단축키 적용" : "Apply 18 Shortcuts") {
                    RectangleImportSupport.apply(
                        entries: preview.entries,
                        marginPercent: preview.almostMaximizeMarginPercent,
                        resizeStepPoints: preview.resizeStepPoints
                    )
                    WindowLayoutService.shared.syncWithPreferences()
                    rectangleImportStatus = isKo
                        ? "\(preview.sourceLabel)에서 18개 단축키를 가져와 적용했습니다."
                        : "Imported and applied 18 shortcuts from \(preview.sourceLabel)."
                    rectanglePreview = nil
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func refreshSystemTilingState() {
        systemTilingEnabled = WindowEdgeSnapSupport.isSystemTilingEnabled
        WindowLayoutService.shared.syncWithPreferences()
    }

    private static let halfActions: [WindowLayoutAction] = [
        .leftHalf, .rightHalf, .topHalf, .bottomHalf, .centerHalf,
    ]
    private static let thirdActions: [WindowLayoutAction] = [
        .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds, .centerTwoThirds,
        .topThird, .middleThird, .bottomThird, .topTwoThirds, .bottomTwoThirds,
    ]
    private static let quarterRowActions: [WindowLayoutAction] = [
        .topQuarter, .upperMiddleQuarter, .lowerMiddleQuarter, .bottomQuarter,
    ]
    private static let quarterColumnActions: [WindowLayoutAction] = [
        .leftQuarter, .leftMiddleQuarter, .rightMiddleQuarter, .rightQuarter,
    ]
    private static let sixthActions: [WindowLayoutAction] = [
        .topLeftSixth, .topCenterSixth, .topRightSixth,
        .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth,
    ]
    private static let cornerActions: [WindowLayoutAction] = [
        .topLeft, .topRight, .bottomLeft, .bottomRight,
    ]

    /// The placement families, grouped so the form body stays within the
    /// ten-view ViewBuilder limit.
    @ViewBuilder
    private var placementSections: some View {
        Section(text.halves) {
            ForEach(Self.halfActions) { action in
                actionRow(action)
            }
            Toggle(text.sideRepeatCycle, isOn: $sideRepeatCyclesThirds)
            Text(text.sideRepeatCycleCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        actionSection(text.thirds, Self.thirdActions)
        actionSection(text.quarterRows, Self.quarterRowActions)
        actionSection(text.quarterColumns, Self.quarterColumnActions)
        actionSection(text.sixths, Self.sixthActions)
        actionSection(text.corners, Self.cornerActions)
    }

    /// One section per placement family. Building the rows from an array keeps
    /// each section clear of the ten-view ViewBuilder limit and keeps the form
    /// body small enough for the type checker.
    private func actionSection(_ title: String, _ actions: [WindowLayoutAction]) -> some View {
        Section(title) {
            ForEach(actions) { action in
                actionRow(action)
            }
        }
    }

    /// One row per action: try-it button on the left, the action's global
    /// shortcut recorder inline on the right — every action is adjustable
    /// right where it lives, no separate shortcut list to hunt for.
    private func actionRow(_ action: WindowLayoutAction) -> some View {
        WindowLayoutActionRow(action: action,
                              title: title(for: action),
                              symbol: symbol(for: action),
                              applyEnabled: permissions.accessibility,
                              shortcutEnabled: shortcutsEnabled && permissions.accessibility)
    }

    private func title(for action: WindowLayoutAction) -> String {
        action.title(text)
    }

    private func symbol(for action: WindowLayoutAction) -> String {
        action.symbolName
    }

    private var resultMessage: String? {
        switch service.lastResult {
        case .success(let restored): return restored ? text.restored : text.done
        case .failure(.missingAccessibility): return text.missingPermission
        case .failure(.noWindow): return text.noWindow
        case .failure(.noRestore): return text.noRestore
        case .failure(.failed): return text.failed
        case nil: return nil
        }
    }

    private var resultColor: Color {
        switch service.lastResult {
        case .success: return .green
        case .failure: return .orange
        case nil: return .secondary
        }
    }
}

private struct WindowLayoutActionRow: View {
    @ObservedObject private var l10n = L10n.shared
    let action: WindowLayoutAction
    let title: String
    let symbol: String
    let applyEnabled: Bool
    let shortcutEnabled: Bool
    @AppStorage private var rawValue: String
    @State private var errorText: String?
    @State private var isRecording = false
    @State private var pendingTakeOver: GlobalShortcut?

    init(action: WindowLayoutAction,
         title: String,
         symbol: String,
         applyEnabled: Bool,
         shortcutEnabled: Bool) {
        self.action = action
        self.title = title
        self.symbol = symbol
        self.applyEnabled = applyEnabled
        self.shortcutEnabled = shortcutEnabled
        _rawValue = AppStorage(
            wrappedValue: action.defaultShortcut?.storageValue
                ?? WindowLayoutAction.clearedShortcutStorageValue,
            action.shortcutKey
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    WindowLayoutService.shared.apply(action)
                } label: {
                    Label(title, systemImage: symbol)
                }
                .disabled(!applyEnabled)
                Spacer()
                ShortcutRecorderButton(shortcut: pendingTakeOver
                                           ?? shortcut
                                           ?? action.defaultShortcut
                                           ?? .windowLayoutLeftDefault,
                                       isEnabled: shortcutEnabled,
                                       waitingTitle: l10n.s.shortcutPressKeys,
                                       emptyTitle: pendingTakeOver == nil && shortcut == nil ? l10n.s.shortcutNone : nil,
                                       clearAction: clear,
                                       notCapturedAction: { errorText = l10n.s.shortcutNotCaptured },
                                       recordingChanged: { recording in
                                           isRecording = recording
                                           if recording {
                                               errorText = nil
                                               pendingTakeOver = nil
                                           }
                                       },
                                       invalidAction: { errorText = l10n.s.shortcutInvalid },
                                       captureAction: save)
                    .frame(width: 108)
                    .disabled(!shortcutEnabled)
                Button {
                    clear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!shortcutEnabled || shortcut == nil)
                .help(l10n.s.shortcutClear)
                .accessibilityLabel(l10n.s.shortcutClear)
                Button(l10n.s.shortcutReset) {
                    rawValue = action.defaultShortcut?.storageValue
                        ?? WindowLayoutAction.clearedShortcutStorageValue
                    errorText = nil
                    pendingTakeOver = nil
                    SystemShortcutTakeover.setTakeOver(action.shortcutKey, false)
                    WindowLayoutService.shared.syncWithPreferences()
                }
                .disabled(!shortcutEnabled || shortcut == action.defaultShortcut)
            }
            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if isRecording {
                Text(ShortcutRecordingCaption.text(l10n.s, canClear: true))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let pendingTakeOver {
                SystemShortcutTakeOverOffer(
                    shortcut: pendingTakeOver,
                    onAccept: {
                        rawValue = pendingTakeOver.storageValue
                        SystemShortcutTakeover.setTakeOver(action.shortcutKey, true)
                        self.pendingTakeOver = nil
                        WindowLayoutService.shared.syncWithPreferences()
                    },
                    onDismiss: {
                        self.pendingTakeOver = nil
                        errorText = String(format: l10n.s.shortcutConflictFormat, "macOS")
                    }
                )
            }
        }
        .onChange(of: l10n.language) { _, _ in errorText = nil }
    }

    private var shortcut: GlobalShortcut? {
        WindowLayoutAction.resolvedShortcut(storedValue: rawValue,
                                            defaultShortcut: action.defaultShortcut)
    }

    private func clear() {
        rawValue = WindowLayoutAction.clearedShortcutStorageValue
        errorText = nil
        pendingTakeOver = nil
        SystemShortcutTakeover.setTakeOver(action.shortcutKey, false)
        WindowLayoutService.shared.syncWithPreferences()
    }

    private func save(_ shortcut: GlobalShortcut) {
        if let conflict = GlobalShortcutRole.conflict(for: shortcut, excluding: nil) {
            errorText = String(format: l10n.s.shortcutConflictFormat, conflict.title(l10n.s))
            return
        }
        if let conflict = WindowLayoutService.shared.shortcutConflictTitle(shortcut, excluding: action) {
            errorText = String(format: l10n.s.shortcutConflictFormat, conflict)
            return
        }
        // The offer is the last word on a combination: every other check has
        // already passed, so accepting it writes exactly what a save writes.
        switch SystemShortcutTakeoverSupport.recorderDecision(
            shortcut: shortcut,
            conflictsWithMacOS: SystemShortcutTakeover.conflictsWithMacOS(shortcut),
            takenOver: SystemShortcutTakeover.isTakenOver(action.shortcutKey),
            current: GlobalShortcut(storageValue: rawValue)) {
        case .offer:
            pendingTakeOver = shortcut
            errorText = nil
            return
        case .save(let clearTakeOver):
            rawValue = shortcut.storageValue
            errorText = nil
            if clearTakeOver { SystemShortcutTakeover.setTakeOver(action.shortcutKey, false) }
        }
        WindowLayoutService.shared.syncWithPreferences()
    }
}

private struct RectanglePreviewSheetItem: Identifiable {
    let id = UUID()
    let preview: RectangleImportPreview
}
