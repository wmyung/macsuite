// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Settings page for the Menu Bar AI Token & Usage Bar (Claude, Codex, Cursor, OpenCode, Copilot).
/// Works independently whether Dynamic Island is enabled or disabled.
struct AITokenBarSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var usage = AgentUsageService.shared

    @AppStorage(DefaultsKey.aiTokenBarEnabled) private var enabled = false
    @AppStorage(DefaultsKey.aiTokenBarStyle) private var styleRaw = AITokenBarDisplayStyle.bars.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var limitDisplay = NotchAgentLimitDisplay.remaining.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitFocus) private var limitFocus = NotchAgentLimitFocus.mostUsed.rawValue
    @AppStorage(DefaultsKey.notchAgentsClaude) private var claude = true
    @AppStorage(DefaultsKey.notchAgentsCodex) private var codex = true
    @AppStorage(DefaultsKey.notchAgentsCursor) private var cursor = true
    @AppStorage(DefaultsKey.notchAgentsOpenCode) private var opencode = true
    @AppStorage(DefaultsKey.notchAgentsCopilot) private var copilot = true

    private var strings: AITokenBarStrings { FeatureStrings.aiTokenBar(l10n.language) }
    private var notchStrings: NotchAgentStrings { FeatureStrings.notchAgents(l10n.language) }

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
                    if enabled {
                        Button(strings.refreshButton) {
                            usage.syncWithPreferences()
                            usage.checkClaudeAccount()
                            usage.refreshCodexLimits(force: true)
                            CodexProfileLimitsService.shared.refresh(force: true)
                        }
                        .controlSize(.small)
                    }
                }

                SettingsCard {
                    SettingsRow(symbol: "sparkles", title: strings.enableLabel, caption: strings.enableCaption) {
                        Toggle(strings.enableLabel, isOn: $enabled)
                            .labelsHidden()
                            .onChange(of: enabled) { _, _ in
                                AgentUsageService.shared.syncWithPreferences()
                            }
                    }
                }

                if enabled {
                    SettingsCard(title: strings.appearanceSection) {
                        SettingsRow(symbol: "chart.bar.fill", title: strings.styleLabel) {
                            Picker("", selection: $styleRaw) {
                                Text(strings.styleBars).tag(AITokenBarDisplayStyle.bars.rawValue)
                                Text(strings.stylePercent).tag(AITokenBarDisplayStyle.percent.rawValue)
                                Text(strings.styleTokens).tag(AITokenBarDisplayStyle.tokens.rawValue)
                                Text(strings.styleCompact).tag(AITokenBarDisplayStyle.compact.rawValue)
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        SettingsRow(symbol: "percent", title: strings.limitDisplayLabel) {
                            Picker("", selection: $limitDisplay) {
                                Text(strings.limitRemaining).tag(NotchAgentLimitDisplay.remaining.rawValue)
                                Text(strings.limitUsed).tag(NotchAgentLimitDisplay.used.rawValue)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 200)
                        }

                        SettingsRow(symbol: "gauge.with.dots.needle.33percent", title: strings.limitFocusLabel) {
                            Picker("", selection: $limitFocus) {
                                ForEach(NotchAgentLimitFocus.allCases) { focus in
                                    Text(notchStrings.limitFocus(focus)).tag(focus.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 200)
                        }
                    }

                    SettingsCard(title: strings.providersSection) {
                        providerToggle(.claude, isOn: $claude)
                        providerToggle(.codex, isOn: $codex)
                        providerToggle(.cursor, isOn: $cursor)
                        providerToggle(.opencode, isOn: $opencode)
                        providerToggle(.copilot, isOn: $copilot)

                        if claude {
                            Divider()
                            ClaudeAccountSettings()
                        }
                        if codex {
                            Divider()
                            CodexAccountsSettings()
                        }
                    }
                }

                Text(strings.privacyNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.switch)
        .onChange(of: [claude, codex, cursor, opencode, copilot]) { _, _ in
            AgentUsageService.shared.syncWithPreferences()
        }
        .onAppear {
            if enabled {
                usage.syncWithPreferences()
                usage.pageDidAppear(preview: true)
            }
        }
    }

    private func providerToggle(_ provider: AgentProvider, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: provider.symbol)
                .frame(width: 22)
                .foregroundStyle(Color.accentColor)
            Text(provider.displayName)
                .font(.callout)
            Spacer()
            Toggle(provider.displayName, isOn: isOn)
                .labelsHidden()
        }
    }
}
