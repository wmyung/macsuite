// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Settings page for Menu Bar Organizer (Normal inline mode and Enhanced floating popup bar).
struct MenuBarOrganizerSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var organizer = MenuBarOrganizerService.shared
    @ObservedObject private var permissions = Permissions.shared

    @AppStorage(DefaultsKey.menuBarOrganizerEnabled) private var enabled = false
    @AppStorage(DefaultsKey.menuBarOrganizerMode) private var modeRaw = MenuBarOrganizerMode.enhanced.rawValue
    @AppStorage(DefaultsKey.menuBarOrganizerSymbol) private var symbolRaw = MenuBarOrganizerSymbol.ellipsis.rawValue
    @AppStorage(DefaultsKey.menuBarOrganizerAlwaysHidden) private var alwaysHidden = false
    @AppStorage(DefaultsKey.menuBarOrganizerAutoHide) private var autoHide = true
    @AppStorage(DefaultsKey.menuBarOrganizerAutoHideDelay) private var autoHideDelay = MenuBarOrganizerLayout.defaultAutoHideSeconds
    @AppStorage(DefaultsKey.menuBarOrganizerOpenOnHover) private var openOnHover = false
    @AppStorage(DefaultsKey.menuBarOrganizerLaunchCollapsed) private var launchCollapsed = true
    @AppStorage(DefaultsKey.menuBarOrganizerAutoCollapseNotch) private var autoCollapseNotch = true
    @AppStorage(DefaultsKey.menuBarOrganizerAutoExpandExternal) private var autoExpandExternal = false

    private var strings: MenuBarOrganizerStrings { FeatureStrings.menuBarOrganizer(l10n.language) }
    private var mode: MenuBarOrganizerMode { MenuBarOrganizerMode.sanitized(modeRaw) }
    private var symbol: MenuBarOrganizerSymbol { MenuBarOrganizerSymbol.sanitized(symbolRaw) }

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

                SettingsCard {
                    SettingsRow(symbol: "menubar.rectangle", title: strings.enable,
                                caption: strings.enableCaption) {
                        Toggle(strings.enable, isOn: $enabled)
                            .labelsHidden()
                            .onChange(of: enabled) { _, _ in
                                organizer.syncWithPreferences()
                            }
                    }

                    if enabled {
                        Divider()
                        SettingsRow(symbol: "square.stack.3d.up", title: strings.modeLabel,
                                    caption: mode == .enhanced ? strings.modeEnhancedCaption : strings.modeNormalCaption) {
                            Picker(strings.modeLabel, selection: Binding(
                                get: { mode },
                                set: { next in
                                    modeRaw = next.rawValue
                                    organizer.syncWithPreferences()
                                }
                            )) {
                                Text(strings.modeEnhanced).tag(MenuBarOrganizerMode.enhanced)
                                Text(strings.modeNormal).tag(MenuBarOrganizerMode.normal)
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }

                        if mode == .enhanced && !permissions.accessibility {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(strings.enhancedPermissionCaption)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                PermissionRow(kind: .accessibility)
                            }
                            .padding(.leading, settingsRowTextInset)
                        }

                        Divider()
                        SettingsRow(symbol: symbol.sfSymbolName(expanded: false), title: strings.triggerSymbol,
                                    caption: strings.triggerSymbolCaption) {
                            Picker(strings.triggerSymbol, selection: Binding(
                                get: { symbol },
                                set: { next in
                                    symbolRaw = next.rawValue
                                    organizer.syncWithPreferences()
                                }
                            )) {
                                ForEach(MenuBarOrganizerSymbol.allCases) { choice in
                                    Label(choice.rawValue, systemImage: choice.sfSymbolName(expanded: false))
                                        .tag(choice)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }

                        HStack(spacing: 10) {
                            Button(strings.toggleNow) { organizer.toggle() }
                            if mode == .enhanced {
                                Button(strings.showEnhancedPopup) { organizer.openEnhancedPopup() }
                            }
                        }
                        .padding(.leading, settingsRowTextInset)
                    }
                }

                if enabled {
                    SettingsCard {
                        SettingsRow(symbol: "eye.slash", title: strings.alwaysHiddenSection,
                                    caption: strings.alwaysHiddenCaption) {
                            Toggle(strings.alwaysHiddenSection, isOn: $alwaysHidden)
                                .labelsHidden()
                                .onChange(of: alwaysHidden) { _, _ in
                                    organizer.syncWithPreferences()
                                }
                        }

                        Divider()
                        SettingsRow(symbol: "timer", title: strings.autoHideToggle,
                                    caption: strings.autoHideCaption) {
                            Toggle(strings.autoHideToggle, isOn: $autoHide)
                                .labelsHidden()
                        }

                        if autoHide {
                            HStack(spacing: 12) {
                                Text(strings.autoHideDelay)
                                Slider(value: $autoHideDelay,
                                       in: MenuBarOrganizerLayout.minAutoHideSeconds...MenuBarOrganizerLayout.maxAutoHideSeconds,
                                       step: 1)
                                Text("\(Int(MenuBarOrganizerLayout.sanitizeAutoHideDelay(autoHideDelay)))s")
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                            .padding(.leading, settingsRowTextInset)
                        }

                        if mode == .enhanced {
                            Divider()
                            SettingsRow(symbol: "cursorarrow.motionlines", title: strings.openOnHover,
                                        caption: strings.openOnHoverCaption) {
                                Toggle(strings.openOnHover, isOn: $openOnHover)
                                    .labelsHidden()
                                    .onChange(of: openOnHover) { _, _ in
                                        organizer.syncWithPreferences()
                                    }
                            }
                        }

                        Divider()
                        SettingsRow(symbol: "arrow.left.to.line", title: strings.launchCollapsed,
                                    caption: strings.launchCollapsedCaption) {
                            Toggle(strings.launchCollapsed, isOn: $launchCollapsed)
                                .labelsHidden()
                        }
                    }

                    let isKo = l10n.language == .ko
                    SettingsCard(title: strings.notchDisplaySection) {
                        SettingsRow(
                            symbol: "arrow.left.and.right.square",
                            title: strings.iconSpacingTitle,
                            caption: strings.iconSpacingCaption
                        ) {
                            Picker("", selection: Binding(
                                get: { organizer.spacingPreset },
                                set: { organizer.applySpacingPreset($0) }
                            )) {
                                Text(isKo ? "macOS 기본값" : "System Default").tag(MenuBarSpacingPreset.systemDefault)
                                Text(isKo ? "좁게 (Compact)" : "Compact").tag(MenuBarSpacingPreset.compact)
                                Text(isKo ? "매우 좁게 (Tight)" : "Tight").tag(MenuBarSpacingPreset.tight)
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }

                        if organizer.spacingNeedsReloginNote {
                            Text(isKo
                                 ? "간격 설정이 저장되었습니다. 새로 실행하는 앱에 즉시 적용되며 전체 메뉴바 반영은 로그아웃 후 재로그인 시 적용됩니다."
                                 : "Spacing saved. New apps pick it up immediately; log out and back in to refresh all existing menu bar items.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, settingsRowTextInset)
                        }

                        Divider()
                        SettingsRow(
                            symbol: "macbook",
                            title: strings.autoCollapseNotchTitle,
                            caption: strings.autoCollapseNotchCaption
                        ) {
                            Toggle(strings.autoCollapseNotchTitle, isOn: $autoCollapseNotch)
                                .labelsHidden()
                                .onChange(of: autoCollapseNotch) { _, _ in organizer.applyDisplayTopologyRule() }
                        }

                        Divider()
                        SettingsRow(
                            symbol: "display.2",
                            title: strings.autoExpandExternalTitle,
                            caption: strings.autoExpandExternalCaption
                        ) {
                            Toggle(strings.autoExpandExternalTitle, isOn: $autoExpandExternal)
                                .labelsHidden()
                                .onChange(of: autoExpandExternal) { _, _ in organizer.applyDisplayTopologyRule() }
                        }
                    }
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
    }
}
