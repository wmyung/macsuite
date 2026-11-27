// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

private enum UniversalMouseActionKind: String, CaseIterable, Identifiable {
    case windowLayout, windowDragMove, windowDragResize, closeWindow, missionControl, openApp, openFolder, toggleKorean, media, shortcut
    var id: String { rawValue }
}

/// Universal mouse & Bluetooth controller action mapper + continuous thumb-wheel document/web zoom.
/// Works with any standard mouse, Bluetooth mouse, Bluetooth remote/controller, and Logitech HID++ 2.0 devices.
struct UniversalMouseControllerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = MouseButtonShortcutService.shared
    @ObservedObject private var logitech = LogitechHIDPPService.shared
    @ObservedObject private var hidControllers = HIDControllerInputService.shared
    @AppStorage(DefaultsKey.mouseButtonShortcutsEnabled) private var mouseShortcutsEnabled = false

    @State private var capturingControl = false
    @State private var selectedControl: MouseInputControl = .mouseButton(2)
    @State private var selectedActionKind: UniversalMouseActionKind = .windowLayout
    @State private var selectedWindowAction: WindowLayoutAction = .leftHalf
    @State private var selectedDragTarget: WindowDragTargetMode = .underPointer
    @State private var selectedCloseMode: CloseWindowActionMode = .closeTabOrWindow
    @State private var selectedMedia: MacSuiteMediaControlKind = .playPause
    @State private var selectedAppBundleID = ""
    @State private var selectedAppName = ""
    @State private var selectedFolderPath = "~/Desktop"
    @State private var selectedShortcut: GlobalShortcut?
    @State private var scopeAppBundleID = ""
    @State private var scopeDeviceName = ""
    @State private var conflictingMouseApps: [String] = []

    var body: some View {
        let isKo = l10n.language == .ko
        VStack(alignment: .leading, spacing: 12) {
            Divider()

            // Header + Presets
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(isKo ? "범용 마우스 · 블루투스 컨트롤러 동작 배정" : "Universal Mouse & Bluetooth Controller Actions")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if !mouseShortcutsEnabled {
                            Text(isKo ? "꺼짐" : "Off")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                        }
                    }
                    Text(isKo
                         ? "Logi Options+ 없이 가운데 버튼·사이드 버튼·Logitech HID++ 특수 버튼·블루투스 리모컨/컨트롤러에 창 배치, 드래그 창 이동/크기 조절, 창 닫기, Mission Control, 앱/폴더 열기를 바로 배정합니다."
                         : "Assign direct window layouts, drag move/resize, close, Mission Control, or apps/folders to Middle Click, side buttons, Logitech HID++ buttons, or any Bluetooth controller — no Logi Options+ required.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if !mouseShortcutsEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(isKo
                         ? "현재 마우스 버튼 단축키가 꺼져 있습니다. 아래 빠른 프리셋을 누르거나 동작 배정을 추가하면 자동으로 켜집니다."
                         : "Mouse button shortcuts are currently off. Clicking a preset or adding a binding turns them on automatically.")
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
                         ? "마우스 버튼 동작이 실제로 작동하려면 손쉬운 사용(Accessibility) 권한이 필요합니다."
                         : "Accessibility permission is required for mouse button actions to take effect.")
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

            if !conflictingMouseApps.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(isKo
                         ? "다른 마우스 유틸리티(\(conflictingMouseApps.joined(separator: ", ")))가 실행 중입니다. 같은 버튼을 동시에 가로채면 동작이 중복되거나 누락될 수 있습니다."
                         : "Another mouse utility (\(conflictingMouseApps.joined(separator: ", "))) is running and may intercept the same buttons.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(isKo ? "빠른 프리셋:" : "Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(isKo ? "창 제어 기본 (좌/우 절반 + 창 닫기)" : "Window Control (Halves + Close)") {
                        applyPresetWithEnable(.windowSideButtons)
                    }
                    .controlSize(.small)

                    Button(isKo ? "다버튼 생산성 배치 (MX Master 3S 참조)" : "Multi-Button Productivity (MX Master 3S Ref)") {
                        applyPresetWithEnable(.multiButtonProductivity)
                    }
                    .controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(isKo ? "빠른 프리셋:" : "Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(isKo ? "창 제어 기본 (좌/우 절반 + 창 닫기)" : "Window Control (Halves + Close)") {
                        applyPresetWithEnable(.windowSideButtons)
                    }
                    .controlSize(.small)

                    Button(isKo ? "다버튼 생산성 배치 (MX Master 3S 참조)" : "Multi-Button Productivity (MX Master 3S Ref)") {
                        applyPresetWithEnable(.multiButtonProductivity)
                    }
                    .controlSize(.small)
                }
            }

            if !logitech.statusNote.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(logitech.statusNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // Connected devices badge strip
            if !hidControllers.connectedDevices.isEmpty || !logitech.devices.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    let names = Array(Set(hidControllers.connectedDevices.map(\.name) + logitech.devices.map(\.productName))).sorted()
                    Text((isKo ? "연결된 장치: " : "Detected devices: ") + names.prefix(4).joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }

            // Control builder
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Picker(isKo ? "버튼 입력" : "Button", selection: $selectedControl) {
                        Text(MouseInputControl.mouseButton(2).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(2))
                        Text(MouseInputControl.mouseButton(3).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(3))
                        Text(MouseInputControl.mouseButton(4).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(4))
                        Text(MouseInputControl.mouseButton(5).displayName(korean: isKo)).tag(MouseInputControl.mouseButton(5))
                        Text(MouseInputControl.sideWheelLeft.displayName(korean: isKo)).tag(MouseInputControl.sideWheelLeft)
                        Text(MouseInputControl.sideWheelRight.displayName(korean: isKo)).tag(MouseInputControl.sideWheelRight)
                        Text(MouseInputControl.logitechCID(LogitechControlID.smartShiftTopButton.rawValue).displayName(korean: isKo))
                            .tag(MouseInputControl.logitechCID(LogitechControlID.smartShiftTopButton.rawValue))
                        Text(MouseInputControl.logitechCID(LogitechControlID.gestureThumbButton.rawValue).displayName(korean: isKo))
                            .tag(MouseInputControl.logitechCID(LogitechControlID.gestureThumbButton.rawValue))
                        if case .hidButton = selectedControl {
                            Text(selectedControl.displayName(korean: isKo)).tag(selectedControl)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minWidth: 210, maxWidth: 320, alignment: .leading)

                    Button(capturingControl
                           ? (isKo ? "입력 대기 중… (취소)" : "Press button… (Cancel)")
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

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        actionKindPicker(isKo: isKo)
                        actionParameterControl(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        actionKindPicker(isKo: isKo)
                        actionParameterControl(isKo: isKo)
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        scopeFilterFields(isKo: isKo)
                        Spacer(minLength: 4)
                        addBindingButton(isKo: isKo)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            scopeFilterFields(isKo: isKo)
                        }
                        HStack {
                            Spacer()
                            addBindingButton(isKo: isKo)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Active universal rules list
            if !service.controlRules.isEmpty {
                VStack(spacing: 6) {
                    ForEach(service.controlRules) { rule in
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
                                if rule.deviceNameFilter != nil || rule.appBundleID != nil {
                                    Text([rule.deviceNameFilter, rule.appBundleID].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .fixedSize(horizontal: false, vertical: true)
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
                        Text(isKo ? "엄지 휠 / 가로 휠 연속 문서·웹 확대/축소" : "Thumb / Horizontal Wheel Continuous Document & Web Zoom")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(isKo
                             ? "엄지 휠을 돌려 브라우저·PDF·문서 내용을 연속 확대/축소합니다 (활성 시 원래 가로 스크롤을 억제하며, 트랙패드와 수직 스크롤은 그대로 유지됩니다)."
                             : "Roll your horizontal/thumb wheel to zoom documents and web pages continuously while suppressing horizontal scroll (vertical scroll and trackpad stay untouched).")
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
            hidControllers.refreshDevices()
            conflictingMouseApps = Self.detectConflictingMouseApps()
        }
        .onReceive(service.$lastCapturedControl) { captured in
            guard capturingControl, let captured else { return }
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
        Picker(isKo ? "실행할 동작" : "Action", selection: $selectedActionKind) {
            Text(isKo ? "창 배치 직접 실행 (18종)" : "Window Layout (Direct)").tag(UniversalMouseActionKind.windowLayout)
            Text(isKo ? "누른 채 드래그로 창 이동" : "Hold + Drag Move Window").tag(UniversalMouseActionKind.windowDragMove)
            Text(isKo ? "누른 채 드래그로 창 크기 조절" : "Hold + Drag Resize Window").tag(UniversalMouseActionKind.windowDragResize)
            Text(isKo ? "창 / 탭 닫기" : "Close Tab / Window").tag(UniversalMouseActionKind.closeWindow)
            Text("Mission Control").tag(UniversalMouseActionKind.missionControl)
            Text(isKo ? "앱 열기 / 전환" : "Open / Switch App").tag(UniversalMouseActionKind.openApp)
            Text(isKo ? "폴더 열기" : "Open Folder").tag(UniversalMouseActionKind.openFolder)
            Text(isKo ? "한/영 전환 (TailIME)" : "Korean / English (TailIME)").tag(UniversalMouseActionKind.toggleKorean)
            Text(isKo ? "미디어 제어" : "Media Control").tag(UniversalMouseActionKind.media)
            Text(isKo ? "키보드 단축키 전송" : "Send Shortcut").tag(UniversalMouseActionKind.shortcut)
        }
        .pickerStyle(.menu)
        .frame(minWidth: 210, maxWidth: 280, alignment: .leading)
    }

    @ViewBuilder
    private func scopeFilterFields(isKo: Bool) -> some View {
        if supportsDeviceFilter(selectedControl) {
            TextField(isKo ? "장치 필터 (비우면 모든 장치)" : "Device filter (blank = all)", text: $scopeDeviceName)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .frame(minWidth: 160, maxWidth: 240)
        } else {
            Text(isKo ? "장치: 모든 마우스 공통" : "Device: all standard mice")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
        }
        TextField(isKo ? "앱 번들 ID (비우면 모든 앱)" : "App bundle ID (blank = all)", text: $scopeAppBundleID)
            .textFieldStyle(.roundedBorder)
            .font(.caption)
            .frame(minWidth: 170, maxWidth: 240)
    }

    private func addBindingButton(isKo: Bool) -> some View {
        Button(isKo ? "동작 배정 추가" : "Add Binding") {
            addRule()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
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

    private static func detectConflictingMouseApps() -> [String] {
        let known: [(prefix: String, label: String)] = [
            ("com.logi.optionsplus", "Logi Options+"),
            ("com.logitech.manager", "Logitech Options"),
            ("com.nuebling.mac-mouse-fix", "Mac Mouse Fix"),
            ("com.lujjjh.LinearMouse", "LinearMouse"),
            ("com.plentycom.app.SteerMouse", "SteerMouse"),
        ]
        var found: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let bid = app.bundleIdentifier else { continue }
            for entry in known where bid.hasPrefix(entry.prefix) {
                if !found.contains(entry.label) {
                    found.append(entry.label)
                }
            }
        }
        return found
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
            .frame(minWidth: 124, maxWidth: 160)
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
        let devFilter = supportsDeviceFilter(selectedControl)
            ? scopeDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let appFilter = scopeAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = MouseControlRule(
            deviceNameFilter: devFilter.isEmpty ? nil : devFilter,
            appBundleID: appFilter.isEmpty ? nil : appFilter,
            control: selectedControl,
            action: action,
            enabled: true
        )
        enableShortcutsIfNeeded()
        var rules = service.controlRules
        rules.append(rule)
        service.saveControlRules(rules)
    }

    private func supportsDeviceFilter(_ control: MouseInputControl) -> Bool {
        switch control {
        case .logitechCID, .hidButton: return true
        case .mouseButton, .sideWheelLeft, .sideWheelRight: return false
        }
    }
}
