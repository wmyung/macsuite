// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

private enum UnifiedMouseActionKind: String, CaseIterable, Identifiable {
    case windowLayout, windowDragMove, windowDragResize, closeWindow, missionControl, openApp, openFolder, toggleKorean, media, shortcut
    var id: String { rawValue }
}

/// Simplified, unified standard-mouse button action mapper + continuous thumb/horizontal wheel zoom (v1.5.0).
/// - Clean 2-step workflow: 1) Press/pick a standard mouse button or side wheel -> 2) Pick an action.
/// - No raw bundle ID text fields, no raw device filter text fields, no raw Logitech CID hex codes.
/// - Respects Logi Options+ and other vendor mouse utilities without fighting over firmware.
struct UniversalMouseControllerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = MouseButtonShortcutService.shared
    @AppStorage(DefaultsKey.mouseButtonShortcutsEnabled) private var mouseShortcutsEnabled = false

    @State private var capturingControl = false
    @State private var selectedControl: MouseInputControl = .mouseButton(3)
    @State private var selectedActionKind: UnifiedMouseActionKind = .windowLayout
    @State private var selectedWindowAction: WindowLayoutAction = .leftHalf
    @State private var selectedDragTarget: WindowDragTargetMode = .underPointer
    @State private var selectedCloseMode: CloseWindowActionMode = .closeTabOrWindow
    @State private var selectedMedia: MacSuiteMediaControlKind = .playPause
    @State private var selectedAppBundleID = ""
    @State private var selectedAppName = ""
    @State private var selectedFolderPath = "~/Desktop"
    @State private var selectedShortcut: GlobalShortcut?

    // Optional per-app restriction tucked cleanly behind a DisclosureGroup (App Picker, never raw bundle ID text!)
    @State private var showAppScope = false
    @State private var scopeAppBundleID = ""
    @State private var scopeAppName = ""

    @State private var detectedMouseApps: [DetectedInputUtility] = []

    private var standardRules: [MouseControlRule] {
        service.controlRules.filter { $0.control.isStandardMouseControl }
    }

    var body: some View {
        let isKo = l10n.language == .ko
        VStack(alignment: .leading, spacing: 12) {
            if !mouseShortcutsEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(isKo
                         ? "현재 마우스 버튼 동작이 꺼져 있습니다. 프리셋이나 규칙을 추가하면 자동으로 켜집니다."
                         : "Mouse button actions are off. Applying a preset or adding a rule turns them on automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(isKo ? "지금 켜기" : "Enable") {
                        enableShortcutsIfNeeded()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if !permissions.accessibility {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(.orange)
                    Text(isKo
                         ? "마우스 버튼 동작을 사용하려면 손쉬운 사용(Accessibility) 권한이 필요합니다."
                         : "Accessibility permission is required for mouse button actions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(isKo ? "권한 열기" : "Grant Access") {
                        permissions.requestAccessibility()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // Show ONLY currently running companion/conflicting mouse utilities
            ForEach(detectedMouseApps) { app in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: app.role == .companion ? "link.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(app.role == .companion ? Color.accentColor : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .font(.caption.weight(.semibold))
                        Text(isKo ? app.noteKo : app.noteEn)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((app.role == .companion ? Color.accentColor : Color.orange).opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if service.retiredLegacyRuleCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(isKo
                         ? "이전 버전의 로지텍 특수 버튼(HID++) 규칙 \(service.retiredLegacyRuleCount)개는 Logi Options+ 충돌 방지를 위해 비활성화되었습니다."
                         : "\(service.retiredLegacyRuleCount) legacy Logitech HID++ rule(s) were disabled in v1.5.0 to avoid colliding with Logi Options+.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(isKo ? "목록 정리" : "Clean Up") {
                        let cleaned = service.controlRules.filter { $0.control.isStandardMouseControl }
                        service.saveControlRules(cleaned)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
                .padding(8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // Quick 1-click presets (standard buttons only)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(isKo ? "빠른 프리셋:" : "Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(isKo ? "창 제어 기본 (사이드 좌/우 + 휠 클릭 닫기)" : "Window Basics (Sides + Middle Close)") {
                        applyPresetWithEnable(.windowSideButtons)
                    }
                    .controlSize(.small)

                    Button(isKo ? "생산성 기본 (+ 가로 휠 확대/축소)" : "Productivity (+ Side-Wheel Zoom)") {
                        applyPresetWithEnable(.multiButtonProductivity)
                    }
                    .controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(isKo ? "빠른 프리셋:" : "Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(isKo ? "창 제어 기본 (사이드 좌/우 + 휠 클릭 닫기)" : "Window Basics (Sides + Middle Close)") {
                        applyPresetWithEnable(.windowSideButtons)
                    }
                    .controlSize(.small)

                    Button(isKo ? "생산성 기본 (+ 가로 휠 확대/축소)" : "Productivity (+ Side-Wheel Zoom)") {
                        applyPresetWithEnable(.multiButtonProductivity)
                    }
                    .controlSize(.small)
                }
            }

            // Simplified 2-step rule builder
            VStack(alignment: .leading, spacing: 10) {
                // Step 1: Pick or press a mouse button
                HStack(spacing: 8) {
                    Text(isKo ? "1. 버튼" : "1. Button")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)

                    Picker("", selection: $selectedControl) {
                        Text(MouseInputControl.mouseButton(2).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(2))
                        Text(MouseInputControl.mouseButton(3).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(3))
                        Text(MouseInputControl.mouseButton(4).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(4))
                        Text(MouseInputControl.mouseButton(5).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(5))
                        Text(MouseInputControl.sideWheelLeft.displayName(korean: isKo)).tag(MouseInputControl.sideWheelLeft)
                        Text(MouseInputControl.sideWheelRight.displayName(korean: isKo)).tag(MouseInputControl.sideWheelRight)
                        if case let .mouseButton(btn) = selectedControl, btn >= 6 {
                            Text(selectedControl.displayName(korean: isKo)).tag(selectedControl)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 190, maxWidth: 260, alignment: .leading)

                    Button(capturingControl
                           ? (isKo ? "버튼 누르기 대기… (취소)" : "Press button… (Cancel)")
                           : (isKo ? "버튼 눌러 인식" : "Detect Button")) {
                        capturingControl.toggle()
                        if capturingControl && !permissions.accessibility {
                            permissions.requestAccessibility()
                        }
                        service.setCapturingUniversalControl(capturingControl)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                }

                if capturingControl {
                    Text(isKo
                         ? "원하는 마우스 버튼이나 가로 휠을 누르세요. 아무 반응이 없거나 키보드가 눌린다면 Logi Options+ 등 다른 마우스 앱이 그 버튼을 먼저 사용 중인 상태입니다."
                         : "Press a mouse button or tilt the side wheel. If nothing happens, vendor mouse software (such as Logi Options+) may already own that button.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Step 2: Pick an action
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(isKo ? "2. 동작" : "2. Action")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)
                        actionKindPicker(isKo: isKo)
                        actionParameterControl(isKo: isKo)
                        Spacer(minLength: 4)
                        addBindingButton(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(isKo ? "2. 동작" : "2. Action")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 56, alignment: .leading)
                            actionKindPicker(isKo: isKo)
                        }
                        HStack(spacing: 8) {
                            Spacer().frame(width: 56)
                            actionParameterControl(isKo: isKo)
                            Spacer(minLength: 4)
                            addBindingButton(isKo: isKo)
                        }
                    }
                }

                // Optional per-app scope tucked cleanly out of sight until needed
                DisclosureGroup(isKo ? "고급: 특정 앱에서만 적용 (선택)" : "Advanced: Limit to a specific app (optional)",
                                isExpanded: $showAppScope) {
                    HStack(spacing: 8) {
                        Button(scopeAppName.isEmpty ? (isKo ? "앱 선택…" : "Choose App…") : scopeAppName) {
                            chooseScopeApp()
                        }
                        .controlSize(.small)

                        if !scopeAppBundleID.isEmpty {
                            Text(scopeAppBundleID)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button {
                                scopeAppBundleID = ""
                                scopeAppName = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(isKo ? "비워두면 모든 앱에서 동작합니다." : "Leave empty to apply in all apps.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 4)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Single unified rule list
            if standardRules.isEmpty {
                Text(isKo ? "아직 등록된 마우스 버튼 동작이 없습니다. 위에서 버튼과 동작을 선택해 추가하세요." : "No mouse button actions yet. Pick a button and action above to add one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 6) {
                    ForEach(standardRules) { rule in
                        HStack(spacing: 8) {
                            Image(systemName: rule.action.symbolName)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.control.displayName(korean: isKo))
                                    .font(.callout.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(rule.action.displayLabel(language: l10n.language))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let appID = rule.appBundleID, !appID.isEmpty {
                                    Text((isKo ? "적용 앱: " : "App: ") + appDisplayName(for: appID))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                if case let .mouseButton(btn) = rule.control, RadialMenuSupport.claimsMouseButton(btn) {
                                    Text(FeatureStrings.mouseButtons(l10n.language).rowWheelNote)
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { rule.enabled },
                                set: { val in
                                    var updated = service.controlRules
                                    if let idx = updated.firstIndex(where: { $0.id == rule.id }) {
                                        updated[idx].enabled = val
                                        if val { enableShortcutsIfNeeded() }
                                        service.saveControlRules(updated)
                                    }
                                }
                            ))
                            .labelsHidden()
                            Button {
                                var updated = service.controlRules
                                updated.removeAll(where: { $0.id == rule.id })
                                service.saveControlRules(updated)
                            } label: {
                                Image(systemName: "trash").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            Divider()

            // Continuous Thumb-Wheel / Horizontal Wheel Document & Web Zoom
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isKo ? "엄지 휠 / 가로 휠 연속 문서·웹 확대/축소" : "Thumb / Horizontal Wheel Continuous Zoom")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(isKo
                             ? "엄지/가로 휠을 돌려 브라우저·PDF·문서를 연속 확대/축소합니다 (트랙패드와 수직 스크롤은 유지)."
                             : "Roll your horizontal/thumb wheel to zoom documents and web pages continuously (vertical scroll & trackpad stay untouched).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { service.thumbWheelZoom.enabled },
                        set: { val in
                            if val { enableShortcutsIfNeeded() }
                            var z = service.thumbWheelZoom
                            z.enabled = val
                            service.saveThumbWheelZoom(z)
                        }
                    ))
                    .labelsHidden()
                }

                if service.thumbWheelZoom.enabled {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            thumbZoomControls(isKo: isKo)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            thumbZoomControls(isKo: isKo)
                        }
                    }
                }
            }
        }
        .onAppear {
            let runningBundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            detectedMouseApps = KarabinerCompanionSupport.classifyMouseUtilities(runningBundleIDs: runningBundles)
        }
        .onReceive(service.$lastCapturedControl) { captured in
            guard capturingControl, let captured, captured.isStandardMouseControl else { return }
            selectedControl = captured
            capturingControl = false
            service.setCapturingUniversalControl(false)
        }
        .onDisappear {
            if capturingControl {
                capturingControl = false
                service.setCapturingUniversalControl(false)
            }
        }
    }

    private func actionKindPicker(isKo: Bool) -> some View {
        Picker("", selection: $selectedActionKind) {
            Text(isKo ? "창 배치 (18종)" : "Window Layout").tag(UnifiedMouseActionKind.windowLayout)
            Text(isKo ? "누른 채 드래그 창 이동" : "Hold + Drag Move").tag(UnifiedMouseActionKind.windowDragMove)
            Text(isKo ? "누른 채 드래그 크기 조절" : "Hold + Drag Resize").tag(UnifiedMouseActionKind.windowDragResize)
            Text(isKo ? "창 / 탭 닫기" : "Close Tab / Window").tag(UnifiedMouseActionKind.closeWindow)
            Text("Mission Control").tag(UnifiedMouseActionKind.missionControl)
            Text(isKo ? "앱 열기 / 전환" : "Open / Switch App").tag(UnifiedMouseActionKind.openApp)
            Text(isKo ? "폴더 열기" : "Open Folder").tag(UnifiedMouseActionKind.openFolder)
            Text(isKo ? "한/영 전환" : "Korean / English").tag(UnifiedMouseActionKind.toggleKorean)
            Text(isKo ? "미디어 제어" : "Media Control").tag(UnifiedMouseActionKind.media)
            Text(isKo ? "키보드 단축키 전송" : "Send Shortcut").tag(UnifiedMouseActionKind.shortcut)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(minWidth: 165, maxWidth: 215, alignment: .leading)
    }

    private var canAddRule: Bool {
        switch selectedActionKind {
        case .openApp: return !selectedAppName.isEmpty || !selectedAppBundleID.isEmpty
        case .shortcut: return selectedShortcut != nil
        default: return true
        }
    }

    private func addBindingButton(isKo: Bool) -> some View {
        Button(isKo ? "추가" : "Add") {
            addRule()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(!canAddRule)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func thumbZoomControls(isKo: Bool) -> some View {
        Toggle(isKo ? "방향 반전" : "Invert direction", isOn: Binding(
            get: { service.thumbWheelZoom.invertDirection },
            set: { val in
                var z = service.thumbWheelZoom
                z.invertDirection = val
                service.saveThumbWheelZoom(z)
            }
        ))
        .font(.caption)

        HStack(spacing: 6) {
            Text(isKo ? "감도" : "Sensitivity").font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(
                get: { service.thumbWheelZoom.sanitizedSensitivity },
                set: { val in
                    var z = service.thumbWheelZoom
                    z.sensitivity = val
                    service.saveThumbWheelZoom(z)
                }
            ), in: 0.5...3.0, step: 0.25)
            .frame(width: 96)
            Text(String(format: "%.2fx", locale: Locale(identifier: "en_US_POSIX"), service.thumbWheelZoom.sanitizedSensitivity))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }

        HStack(spacing: 6) {
            Text(isKo ? "속도 제한" : "Rate cap").font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(
                get: { service.thumbWheelZoom.sanitizedMaxStepsPerSecond },
                set: { val in
                    var z = service.thumbWheelZoom
                    z.maxStepsPerSecond = val
                    service.saveThumbWheelZoom(z)
                }
            ), in: 4...30, step: 2)
            .frame(width: 84)
            Text("\(Int(service.thumbWheelZoom.sanitizedMaxStepsPerSecond))/s")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func enableShortcutsIfNeeded() {
        if !mouseShortcutsEnabled {
            mouseShortcutsEnabled = true
            MouseButtonShortcutService.shared.syncWithPreferences()
        }
        if !permissions.accessibility {
            permissions.requestAccessibility()
        }
    }

    private func applyPresetWithEnable(_ preset: MouseControlPresetKind) {
        service.applyPreset(preset)
        mouseShortcutsEnabled = true
        if !permissions.accessibility {
            permissions.requestAccessibility()
        }
    }

    private func chooseScopeApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            scopeAppBundleID = Bundle(url: url)?.bundleIdentifier ?? ""
            scopeAppName = url.deletingPathExtension().lastPathComponent
        }
    }

    private func appDisplayName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }

    @ViewBuilder
    private func actionParameterControl(isKo: Bool) -> some View {
        switch selectedActionKind {
        case .windowLayout:
            Picker("", selection: $selectedWindowAction) {
                ForEach(RectangleImportSupport.actionKeyMap, id: \.action) { pair in
                    Text(pair.action.title(FeatureStrings.windowLayout(l10n.language)))
                        .tag(pair.action)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        case .windowDragMove, .windowDragResize:
            Picker("", selection: $selectedDragTarget) {
                Text(isKo ? "포인터 아래 창" : "Window under pointer").tag(WindowDragTargetMode.underPointer)
                Text(isKo ? "현재 활성 창" : "Frontmost window").tag(WindowDragTargetMode.frontmostWindow)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        case .closeWindow:
            Picker("", selection: $selectedCloseMode) {
                Text(isKo ? "현재 탭/창 닫기 (⌘W)" : "Close Tab/Window (⌘W)").tag(CloseWindowActionMode.closeTabOrWindow)
                Text(isKo ? "창 전체 닫기 (⇧⌘W)" : "Close Window (⇧⌘W)").tag(CloseWindowActionMode.closeWindow)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        case .media:
            Picker("", selection: $selectedMedia) {
                Text(isKo ? "재생/일시정지" : "Play/Pause").tag(MacSuiteMediaControlKind.playPause)
                Text(isKo ? "다음 곡" : "Next").tag(MacSuiteMediaControlKind.nextTrack)
                Text(isKo ? "이전 곡" : "Previous").tag(MacSuiteMediaControlKind.previousTrack)
                Text(isKo ? "음량 올리기" : "Vol +").tag(MacSuiteMediaControlKind.volumeUp)
                Text(isKo ? "음량 내리기" : "Vol -").tag(MacSuiteMediaControlKind.volumeDown)
                Text(isKo ? "음소거" : "Mute").tag(MacSuiteMediaControlKind.mute)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        case .openApp:
            Button(selectedAppName.isEmpty ? (isKo ? "앱 선택…" : "Choose App…") : selectedAppName) {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowedContentTypes = [.application]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                NSApp.activate(ignoringOtherApps: true)
                if panel.runModal() == .OK, let url = panel.url {
                    selectedAppBundleID = Bundle(url: url)?.bundleIdentifier ?? ""
                    selectedAppName = url.deletingPathExtension().lastPathComponent
                }
            }
            .controlSize(.small)
        case .openFolder:
            Button((selectedFolderPath as NSString).lastPathComponent) {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                NSApp.activate(ignoringOtherApps: true)
                if panel.runModal() == .OK, let url = panel.url {
                    selectedFolderPath = url.path
                }
            }
            .controlSize(.small)
        case .shortcut:
            ShortcutRecorderButton(
                shortcut: selectedShortcut ?? GlobalShortcut.keepAwakeDefault,
                isEnabled: true,
                waitingTitle: l10n.s.shortcutPressKeys,
                emptyTitle: selectedShortcut == nil ? (isKo ? "단축키 녹화" : "Record") : nil,
                notCapturedAction: {},
                recordingChanged: { _ in },
                invalidAction: {},
                captureAction: { selectedShortcut = $0 }
            )
            .frame(minWidth: 120, maxWidth: 155)
        case .missionControl, .toggleKorean:
            EmptyView()
        }
    }

    private func addRule() {
        let action: MacSuiteInputAction
        switch selectedActionKind {
        case .windowLayout:
            action = .windowLayout(actionRawValue: selectedWindowAction.rawValue)
        case .windowDragMove:
            action = .windowDragMove(target: selectedDragTarget)
        case .windowDragResize:
            action = .windowDragResize(target: selectedDragTarget)
        case .closeWindow:
            action = .closeWindowOrTab(mode: selectedCloseMode)
        case .missionControl:
            action = .missionControl
        case .openApp:
            guard !selectedAppName.isEmpty || !selectedAppBundleID.isEmpty else { return }
            action = .openApp(bundleID: selectedAppBundleID, appName: selectedAppName, toggleHide: false)
        case .openFolder:
            let display = (selectedFolderPath as NSString).lastPathComponent
            action = .openFolder(path: selectedFolderPath, displayName: display)
        case .toggleKorean:
            action = .toggleKoreanEnglish
        case .media:
            action = .mediaControl(kind: selectedMedia)
        case .shortcut:
            guard let sc = selectedShortcut else { return }
            action = .sendShortcut(storageValue: sc.storageValue)
        }
        let appFilter = scopeAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = MouseControlRule(
            deviceNameFilter: nil,
            appBundleID: appFilter.isEmpty ? nil : appFilter,
            control: selectedControl,
            action: action,
            enabled: true
        )
        enableShortcutsIfNeeded()
        var rules = service.controlRules
        // Replace existing rule for the same (control, appFilter) so duplicate rows never pile up.
        rules.removeAll { $0.control == rule.control && ($0.appBundleID ?? "") == (rule.appBundleID ?? "") }
        rules.append(rule)
        service.saveControlRules(rules)
    }
}
