// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Settings page for Display Resolution, HiDPI scaling, and Refresh Rate switching.
struct DisplayModeSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = DisplayModeService.shared
    @AppStorage(DefaultsKey.displayModeShowStandard) private var showStandard = false

    private var strings: DisplayModeStrings { FeatureStrings.displayMode(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(strings.pageTitle).font(.title2.bold())
                        Text(strings.hubDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(strings.refreshButton) { service.refresh() }
                }

                if let pending = service.pendingRevert {
                    revertBanner(pending)
                }

                if let err = service.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard {
                    SettingsRow(symbol: "sparkles.rectangle.stack", title: strings.showStandardModes) {
                        Toggle(strings.showStandardModes, isOn: $showStandard)
                            .labelsHidden()
                    }
                }

                if service.displays.isEmpty {
                    SettingsCard {
                        Text(strings.noDisplays)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(service.displays) { display in
                        displayCard(display)
                    }
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear { service.refresh() }
    }

    private func revertBanner(_ pending: PendingDisplayRevert) -> some View {
        SettingsCard {
            HStack(spacing: 12) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pending.displayName).font(.headline)
                    Text(String(format: strings.revertBannerFormat, pending.secondsRemaining))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(strings.revertNowButton) { service.revertPendingModeNow() }
                Button(strings.keepButton) { service.keepPendingMode() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func displayCard(_ display: ManagedDisplayInfo) -> some View {
        let filteredModes = DisplayModeCatalog.deduplicateAndSort(
            display.allModes,
            includeStandard: showStandard || !display.hasHiDPIModes
        )
        let choices = DisplayModeCatalog.distinctResolutionChoices(
            from: filteredModes,
            preferredHz: display.currentMode?.roundedHz
        )
        let currentKey = display.currentMode?.resolutionKey ?? ""
        let rateOptions = DisplayModeCatalog.refreshRates(for: currentKey, in: display.allModes)

        return SettingsCard {
            HStack(spacing: 8) {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                    .foregroundStyle(Color.accentColor)
                Text(display.name).font(.headline)
                Text(display.isBuiltIn ? strings.builtInTag : strings.externalTag)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
                Spacer()
                if let cur = display.currentMode {
                    HStack(spacing: 6) {
                        Text(cur.shortSummary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if display.currentRotation != .deg0 {
                            Text(display.currentRotation.shortLabel)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                        }
                    }
                }
            }

            Divider()

            let isKo = l10n.language == .ko
            SettingsRow(
                symbol: "rotate.right",
                title: strings.rotationLabel,
                caption: display.canRotate
                    ? (isKo ? "변경 후 15초 내 유지하지 않으면 자동으로 원래 방향으로 복원됩니다." : "Reverts automatically after 15 seconds unless confirmed.")
                    : (isKo ? "이 모니터는 macOS 화면 회전을 지원하지 않습니다." : "This display does not report rotation support in macOS.")
            ) {
                HStack(spacing: 6) {
                    Picker("", selection: Binding(
                        get: { display.currentRotation },
                        set: { angle in
                            if angle != display.currentRotation {
                                service.applyRotation(angle, to: display.displayID)
                            }
                        }
                    )) {
                        ForEach(DisplayRotationAngle.allCases) { angle in
                            Text(angle.shortLabel).tag(angle)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 216)
                    .disabled(!display.canRotate)

                    Button {
                        service.rotateClockwise(displayID: display.displayID)
                    } label: {
                        Image(systemName: "rotate.right")
                    }
                    .controlSize(.small)
                    .disabled(!display.canRotate)
                    .help(isKo ? "시계 방향 90° 회전" : "Rotate 90° clockwise")
                }
            }

            if display.canRotate {
                DisclosureGroup(isKo ? "이 모니터 회전 단축키 설정" : "Rotation shortcuts for this monitor") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(DisplayRotationShortcutAction.allCases) { action in
                            let bound = service.shortcut(for: display.monitorKey, action: action)
                            HStack(spacing: 10) {
                                Text(action.label(korean: isKo))
                                    .font(.callout)
                                Spacer()
                                ShortcutRecorderButton(
                                    shortcut: bound ?? GlobalShortcut.keepAwakeDefault,
                                    isEnabled: true,
                                    waitingTitle: isKo ? "단축키 입력…" : "Press keys…",
                                    requiresModifier: true,
                                    emptyTitle: bound == nil ? (isKo ? "단축키 없음" : "None") : nil,
                                    clearAction: bound != nil ? {
                                        service.setRotationShortcut(
                                            nil,
                                            monitorKey: display.monitorKey,
                                            monitorName: display.name,
                                            action: action
                                        )
                                    } : nil,
                                    invalidAction: {},
                                    captureAction: { newShortcut in
                                        service.setRotationShortcut(
                                            newShortcut,
                                            monitorKey: display.monitorKey,
                                            monitorName: display.name,
                                            action: action
                                        )
                                    }
                                )
                                .frame(width: 148)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.callout)
            }

            if !choices.isEmpty {
                Divider()
                SettingsRow(symbol: "arrow.up.left.and.arrow.down.right", title: strings.resolutionLabel) {
                    Picker(strings.resolutionLabel, selection: Binding(
                        get: {
                            choices.first(where: { $0.resolutionKey == currentKey })?.id ?? choices.first?.id ?? ""
                        },
                        set: { chosenID in
                            if let mode = choices.first(where: { $0.id == chosenID }) {
                                service.applyMode(mode, to: display.displayID)
                            }
                        }
                    )) {
                        ForEach(choices) { mode in
                            let badge = mode.isHiDPI ? strings.hiDPILabel : strings.standardLabel
                            Text("\(mode.resolutionLabel) (\(badge))").tag(mode.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 230)
                }
            }

            if rateOptions.count > 1 {
                Divider()
                SettingsRow(symbol: "speedometer", title: strings.refreshRateLabel) {
                    HStack(spacing: 6) {
                        ForEach(rateOptions) { mode in
                            let selected = display.currentMode?.roundedHz == mode.roundedHz
                            if selected {
                                Button("\(mode.roundedHz) Hz") {}
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            } else {
                                Button("\(mode.roundedHz) Hz") {
                                    service.applyMode(mode, to: display.displayID)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }
}
