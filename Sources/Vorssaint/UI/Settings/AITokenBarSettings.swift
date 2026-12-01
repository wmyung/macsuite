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
                    livePreviewCard(isKo: l10n.language == .ko)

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
                            .frame(minWidth: 210, maxWidth: 280)
                        }

                        SettingsRow(symbol: "percent", title: strings.limitDisplayLabel) {
                            Picker("", selection: $limitDisplay) {
                                Text(strings.limitRemaining).tag(NotchAgentLimitDisplay.remaining.rawValue)
                                Text(strings.limitUsed).tag(NotchAgentLimitDisplay.used.rawValue)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 210)
                        }

                        SettingsRow(symbol: "gauge.with.dots.needle.33percent", title: strings.limitFocusLabel) {
                            Picker("", selection: $limitFocus) {
                                ForEach(NotchAgentLimitFocus.allCases) { focus in
                                    Text(notchStrings.limitFocus(focus)).tag(focus.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(minWidth: 190, maxWidth: 250)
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
        .toggleStyle(.macSuiteSwitch)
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

    @ViewBuilder
    private func livePreviewCard(isKo: Bool) -> some View {
        let now = Date()
        let extraCodex = CodexProfileLimitsService.shared.states.compactMap { $0.currentLimits(at: now) }
        let providers = NotchAgentSupport.providers()
        let display = NotchAgentLimitDisplay(rawValue: limitDisplay) ?? .remaining
        let focus = NotchAgentLimitFocus(rawValue: limitFocus) ?? .mostUsed
        let style = AITokenBarDisplayStyle.sanitized(styleRaw)
        let summaries = AITokenBarSupport.summarize(
            snapshot: usage.snapshot,
            now: now,
            enabledProviders: providers,
            focus: focus,
            extraCodexLimits: extraCodex
        )
        let appDel = NSApp.delegate as? AppDelegate
        let occluded = appDel?.isAITokenBarOccluded() == true

        SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(isKo ? "메뉴바 미리보기" : "Menu Bar Preview")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if style == .bars {
                        let todayTok = usage.snapshot.usage(.today).total.tokens.total
                        let fallback = todayTok > 0
                            ? "AI \(AITokenBarSupport.compactTokenCount(todayTok))"
                            : ((usage.claudeAccountChecking || usage.codexAccountChecking) ? "AI …" : "AI")
                        let img = AITokenBarSupport.renderBarsImage(
                            summaries: summaries,
                            display: display,
                            fallbackText: fallback
                        )
                        Image(nsImage: img)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        let text = AITokenBarSupport.menuBarText(
                            summaries: summaries,
                            snapshot: usage.snapshot,
                            style: style,
                            display: display,
                            now: now
                        )
                        Text(text)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    Button(isKo ? "메뉴바 위치 초기화" : "Reset Position") {
                        appDel?.resetAITokenBarPlacement()
                    }
                    .controlSize(.mini)
                    .fixedSize(horizontal: true, vertical: false)
                }

                if occluded {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text(isKo
                             ? "메뉴바 게이지가 카메라 노치 또는 메뉴바 정리기 뒤로 숨어 있습니다. ‘메뉴바 위치 초기화’를 누르거나 ⌘+드래그로 오른쪽으로 옮겨 주세요."
                             : "The AI Token Bar is currently occluded behind the notch or Menu Bar Organizer. Click 'Reset Position' or ⌘-drag it to the right.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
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
