// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// Settings > Mouse > Mouse button actions (v1.5.0 simplified unified UI):
/// - ONE unified 2-step button-to-action mapper (replaces the old stacked shortcut-only table
///   and raw HID/bundle-ID builder).
/// - Respects Logi Options+ and vendor software cleanly (standard mouse buttons & side wheel only).
/// - Clean separate sections below for Spaces / Mission Control drag and Thumb/Horizontal Wheel Zoom.
struct MouseButtonShortcutsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = MouseButtonShortcutService.shared
    @AppStorage(DefaultsKey.mouseButtonShortcutsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.mouseSpacesGestureEnabled) private var spacesEnabled = false
    @AppStorage(DefaultsKey.mouseSpacesGestureButton) private var spacesButton = 0
    @AppStorage(DefaultsKey.mouseSpacesGestureFollowsDrag) private var spacesFollowsDrag = false

    @State private var spacesCapturing = false
    @State private var spacesFeedback: String?

    private var text: MouseButtonFeatureStrings { FeatureStrings.mouseButtons(l10n.language) }

    var body: some View {
        SettingsCard(title: text.pageTitle) {
            SettingsRow(symbol: "computermouse.fill", title: text.enableLabel, caption: text.enableCaption) {
                Toggle(text.enableLabel, isOn: $enabled)
                    .labelsHidden()
                    .onChange(of: enabled) { _, on in
                        MouseButtonShortcutService.shared.syncWithPreferences()
                        if on, !permissions.accessibility {
                            permissions.requestAccessibility()
                        }
                    }
            }

            UniversalMouseControllerView()
                .padding(.leading, settingsRowTextInset)

            Divider()

            SettingsRow(symbol: "rectangle.3.group", title: text.spacesEnableLabel,
                        caption: text.spacesEnableCaption) {
                Toggle(text.spacesEnableLabel, isOn: $spacesEnabled)
                    .labelsHidden()
                    .onChange(of: spacesEnabled) { _, on in
                        if !on {
                            stopSpacesCapture()
                            spacesButton = 0
                        }
                        MouseButtonShortcutService.shared.syncWithPreferences()
                        if on, !permissions.accessibility {
                            permissions.requestAccessibility()
                        }
                    }
            }

            if spacesEnabled {
                VStack(alignment: .leading, spacing: 10) {
                    spacesRow
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text.spacesFollowsDragLabel)
                            Text(text.spacesFollowsDragCaption)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Toggle(text.spacesFollowsDragLabel, isOn: $spacesFollowsDrag)
                            .labelsHidden()
                    }
                    if !spacesCommandsAreReachable {
                        Text(text.spacesShortcutsOffNote)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, settingsRowTextInset)
            }

            if enabled || spacesEnabled {
                MouseExceptionsList(scope: .buttonShortcuts)
            }
        }
        .settingsSectionAnchor(.mouseButtonShortcuts, cornerRadius: 16)
        .onDisappear {
            stopSpacesCapture()
        }
    }

    @ViewBuilder
    private var spacesRow: some View {
        if spacesCapturing {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    if service.isRunning {
                        Image(systemName: "circle.dashed")
                            .foregroundStyle(.secondary)
                        Text(text.spacesCaptureWaiting)
                    } else {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text(text.captureBlind)
                    }
                    Spacer()
                    Button(text.captureCancel) { stopSpacesCapture() }
                }
                if let spacesFeedback {
                    Text(spacesFeedback)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .onReceive(service.$lastInputSeen) { seen in
                handleSpacesCapture(seen)
            }
        } else if spacesButton != 0 {
            HStack(spacing: 8) {
                Text(MouseButtonShortcutSupport.buttonName(for: Int64(spacesButton), strings: text))
                Spacer()
                Button {
                    spacesButton = 0
                    MouseButtonShortcutService.shared.syncWithPreferences()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(text.removeButton)
                .accessibilityLabel(text.removeButton)
            }
        } else {
            Button {
                startSpacesCapture()
            } label: {
                Label(text.spacesPickButton, systemImage: "plus")
            }
        }
    }

    private var spacesCommandsAreReachable: Bool {
        SpaceWindowBridge.spaceShortcut(.left) != nil
            || SpaceWindowBridge.spaceShortcut(.right) != nil
            || SpaceWindowBridge.overviewShortcut(.missionControl) != nil
            || SpaceWindowBridge.overviewShortcut(.appExpose) != nil
    }

    private func startSpacesCapture() {
        spacesFeedback = nil
        spacesCapturing = true
        MouseButtonShortcutService.shared.setCapturing(true, forSpacesGesture: true)
        if !permissions.accessibility {
            permissions.requestAccessibility()
        }
    }

    private func stopSpacesCapture() {
        guard spacesCapturing else { return }
        spacesCapturing = false
        spacesFeedback = nil
        MouseButtonShortcutService.shared.setCapturing(false)
    }

    private func handleSpacesCapture(_ seen: Int64?) {
        guard spacesCapturing, let seen else { return }
        let claimedByRule = service.controlRules.contains { $0.enabled && $0.control == .mouseButton(seen) }
        if !MouseSpacesGestureSupport.canBind(seen) {
            spacesFeedback = text.spacesCaptureUnsupported
        } else if RadialMenuSupport.claimsMouseButton(seen) {
            spacesFeedback = text.captureWheel
        } else if claimedByRule {
            spacesFeedback = text.spacesCaptureExists
        } else {
            spacesButton = Int(seen)
            stopSpacesCapture()
        }
    }
}
