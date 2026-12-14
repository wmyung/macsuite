// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct PresentationToolsSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = PresentationToolsService.shared
    @AppStorage(DefaultsKey.presentationToolsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.presentationDrawShortcut)
    private var drawShortcutRaw = GlobalShortcut.presentationDrawDefault.storageValue
    @AppStorage(DefaultsKey.presentationSpotlightShortcut)
    private var spotlightShortcutRaw = GlobalShortcut.presentationSpotlightDefault.storageValue
    @AppStorage(DefaultsKey.presentationFocusDimShortcut)
    private var focusDimShortcutRaw = GlobalShortcut.presentationFocusDimDefault.storageValue

    private var strings: PresentationToolsStrings {
        FeatureStrings.presentationTools(l10n.language)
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

                liveControlsCard
                drawSettingsCard
                spotlightSettingsCard
                focusDimSettingsCard
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
    }

    private var liveControlsCard: some View {
        SettingsCard(title: strings.liveControlsSection) {
            Toggle(strings.enableToggle, isOn: $enabled)
                .onChange(of: enabled) { _, _ in
                    service.syncWithPreferences()
                }
            Text(strings.enableCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            modeRow(
                title: strings.drawModeTitle,
                caption: strings.drawModeCaption,
                symbol: "pencil.tip.crop.circle",
                isActive: service.isDrawActive,
                shortcut: GlobalShortcut(storageValue: drawShortcutRaw) ?? .presentationDrawDefault,
                defaultShortcut: .presentationDrawDefault,
                conflict: enabled && service.drawShortcutFailed,
                onToggle: { service.toggleDraw() },
                onCapture: { captured in
                    drawShortcutRaw = captured.storageValue
                    service.syncWithPreferences()
                }
            )

            Divider()

            modeRow(
                title: strings.spotlightModeTitle,
                caption: strings.spotlightModeCaption,
                symbol: "flashlight.on.fill",
                isActive: service.isSpotlightActive,
                shortcut: GlobalShortcut(storageValue: spotlightShortcutRaw) ?? .presentationSpotlightDefault,
                defaultShortcut: .presentationSpotlightDefault,
                conflict: enabled && service.spotlightShortcutFailed,
                onToggle: { service.toggleSpotlight() },
                onCapture: { captured in
                    spotlightShortcutRaw = captured.storageValue
                    service.syncWithPreferences()
                }
            )

            Divider()

            modeRow(
                title: strings.focusDimModeTitle,
                caption: strings.focusDimModeCaption,
                symbol: "macwindow.on.rectangle",
                isActive: service.isFocusDimActive,
                shortcut: GlobalShortcut(storageValue: focusDimShortcutRaw) ?? .presentationFocusDimDefault,
                defaultShortcut: .presentationFocusDimDefault,
                conflict: enabled && service.focusDimShortcutFailed,
                onToggle: { service.toggleFocusDim() },
                onCapture: { captured in
                    focusDimShortcutRaw = captured.storageValue
                    service.syncWithPreferences()
                }
            )

            if service.isDrawActive || service.isSpotlightActive || service.isFocusDimActive {
                Divider()
                HStack {
                    Spacer()
                    Button(strings.stopAllButton) {
                        service.stopAll()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func modeRow(
        title: String,
        caption: String,
        symbol: String,
        isActive: Bool,
        shortcut: GlobalShortcut,
        defaultShortcut: GlobalShortcut,
        conflict: Bool,
        onToggle: @escaping () -> Void,
        onCapture: @escaping (GlobalShortcut) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.callout.weight(.semibold))
                        if isActive {
                            Text(strings.activeBadge)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                ShortcutRecorderButton(
                    shortcut: shortcut,
                    isEnabled: enabled,
                    waitingTitle: l10n.s.shortcutPressKeys,
                    invalidAction: { NSSound.beep() },
                    captureAction: onCapture
                )
                .frame(width: 130)

                Button {
                    onCapture(defaultShortcut)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(shortcut == defaultShortcut)

                Toggle("", isOn: Binding(get: { isActive }, set: { _ in onToggle() }))
                    .labelsHidden()
            }

            if conflict {
                Text(strings.shortcutConflict)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var drawSettingsCard: some View {
        SettingsCard(title: strings.drawSettingsSection) {
            HStack {
                Text(strings.defaultToolLabel)
                Spacer()
                Picker("", selection: $service.config.defaultTool) {
                    ForEach(PresentationDrawTool.allCases) { tool in
                        Label(strings.toolName(tool, uiLanguage: l10n.language), systemImage: tool.symbolName).tag(tool)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            HStack {
                Text(strings.defaultColorLabel)
                Spacer()
                HStack(spacing: 8) {
                    ForEach(PresentationInkColor.allCases) { color in
                        let c = color.rgba
                        Button {
                            service.config.defaultColor = color
                            service.activeInkColor = color
                        } label: {
                            Circle()
                                .fill(Color(red: c.r, green: c.g, blue: c.b))
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary, lineWidth: service.config.defaultColor == color ? 2 : 0)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Text(strings.strokeWidthLabel)
                Spacer()
                Slider(value: $service.config.strokeWidth, in: 2...16, step: 1)
                    .frame(width: 180)
                Text("\(Int(service.config.strokeWidth)) px")
                    .font(.caption.monospacedDigit())
                    .frame(width: 44, alignment: .trailing)
            }

            Toggle(strings.fadeInkToggle, isOn: $service.config.fadeInkEnabled)
            Text(strings.fadeInkCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if service.config.fadeInkEnabled {
                HStack {
                    Text(strings.fadeDurationLabel)
                    Spacer()
                    Slider(value: $service.config.fadeInkSeconds, in: 1.0...6.0, step: 0.5)
                        .frame(width: 180)
                    Text(String(format: "%.1fs", service.config.fadeInkSeconds))
                        .font(.caption.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    private var spotlightSettingsCard: some View {
        SettingsCard(title: strings.spotlightSettingsSection) {
            HStack {
                Text(strings.spotlightRadiusLabel)
                Spacer()
                Slider(value: $service.config.spotlightRadius, in: 80...320, step: 10)
                    .frame(width: 180)
                Text("\(Int(service.config.spotlightRadius)) pt")
                    .font(.caption.monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }

            HStack {
                Text(strings.spotlightOpacityLabel)
                Spacer()
                Slider(value: $service.config.spotlightDimOpacity, in: 0.25...0.85, step: 0.05)
                    .frame(width: 180)
                Text("\(Int((service.config.spotlightDimOpacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }

            Toggle(strings.spotlightRingToggle, isOn: $service.config.spotlightRingEnabled)
            Toggle(strings.spotlightClickRippleToggle, isOn: $service.config.spotlightClickRippleEnabled)
        }
    }

    private var focusDimSettingsCard: some View {
        SettingsCard(title: strings.focusDimSettingsSection) {
            HStack {
                Text(strings.focusDimOpacityLabel)
                Spacer()
                Slider(value: $service.config.focusDimOpacity, in: 0.15...0.75, step: 0.05)
                    .frame(width: 180)
                Text("\(Int((service.config.focusDimOpacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }

            HStack {
                Text(strings.focusDimScopeLabel)
                Spacer()
                Picker("", selection: $service.config.focusDimScope) {
                    Text(strings.focusDimScopeActiveWindow).tag(PresentationFocusDimScope.activeWindowOnly)
                    Text(strings.focusDimScopeActiveApp).tag(PresentationFocusDimScope.activeAppWindows)
                }
                .labelsHidden()
                .frame(width: 220)
            }
        }
    }
}
