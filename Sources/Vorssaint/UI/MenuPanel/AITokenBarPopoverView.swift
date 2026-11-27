// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// CodexBar / ClaudeBar-inspired menu bar dropdown popover showing live quotas,
/// reset countdowns, today/week/month token counts, estimated API spend, and top models.
struct AITokenBarPopoverView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var codexAccounts = CodexProfileLimitsService.shared

    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var limitDisplayRaw = NotchAgentLimitDisplay.remaining.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitFocus) private var limitFocusRaw = NotchAgentLimitFocus.mostUsed.rawValue
    @State private var selectedPeriod: AgentPeriod = .today

    var onOpenSettings: () -> Void

    private var strings: AITokenBarStrings { FeatureStrings.aiTokenBar(l10n.language) }
    private var limitDisplay: NotchAgentLimitDisplay { NotchAgentLimitDisplay(rawValue: limitDisplayRaw) ?? .remaining }
    private var limitFocus: NotchAgentLimitFocus { NotchAgentLimitFocus(rawValue: limitFocusRaw) ?? .mostUsed }

    var body: some View {
        let isKo = l10n.language == .ko
        let now = Date()
        let providers = NotchAgentSupport.providers()
        let summaries = AITokenBarSupport.summarize(
            snapshot: usage.snapshot,
            now: now,
            enabledProviders: providers,
            focus: limitFocus
        )
        let periodUsage = usage.snapshot.usage(selectedPeriod)

        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                Text(strings.pageTitle)
                    .font(.headline)
                Spacer()
                Button {
                    usage.pageDidAppear(preview: true)
                    codexAccounts.pageDidAppear(preview: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(strings.refreshButton)

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help(strings.openSettingsButton)
            }

            // Period summary bar
            HStack(spacing: 10) {
                Picker("", selection: $selectedPeriod) {
                    Text(isKo ? "오늘" : "Today").tag(AgentPeriod.today)
                    Text(isKo ? "7일" : "7d").tag(AgentPeriod.week)
                    Text(isKo ? "30일" : "30d").tag(AgentPeriod.month)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 155)

                Spacer()

                VStack(alignment: .trailing, spacing: 1) {
                    Text(AITokenBarSupport.compactTokenCount(periodUsage.total.tokens.total) + " tok")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    if periodUsage.total.cost > 0 {
                        Text(String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), periodUsage.total.cost))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            if summaries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(strings.noDataCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(summaries) { item in
                            providerCard(item, now: now, periodUsage: periodUsage, isKo: isKo)
                        }

                        if !periodUsage.models.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(isKo ? "주요 모델" : "Top models")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(periodUsage.models.prefix(4)) { share in
                                    HStack {
                                        Text(share.name)
                                            .font(.caption)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(AITokenBarSupport.compactTokenCount(share.totals.tokens.total))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        if share.totals.cost > 0 {
                                            Text(String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), share.totals.cost))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                                .frame(width: 48, alignment: .trailing)
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(14)
        .frame(width: 340)
        .onAppear {
            usage.pageDidAppear(preview: true)
            codexAccounts.pageDidAppear(preview: true)
        }
    }

    private func providerCard(_ item: AITokenBarProviderSummary,
                              now: Date,
                              periodUsage: AgentPeriodUsage,
                              isKo: Bool) -> some View {
        let pTotals = periodUsage.byProvider[item.provider] ?? AgentTotals()
        let planName = usage.snapshot.plans[item.provider]?.name
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: item.provider.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(item.provider.displayName)
                    .font(.callout.weight(.semibold))
                if let planName {
                    Text(planName)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                if item.liveCount > 0 {
                    HStack(spacing: 3) {
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text("\(strings.activeNowLabel) \(item.liveCount)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }
                Spacer()
                Text(AITokenBarSupport.compactTokenCount(pTotals.tokens.total))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if pTotals.cost > 0 {
                    Text(String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), pTotals.cost))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if let session = item.sessionWindow {
                quotaRow(title: strings.sessionWindowLabel, window: session, item: item, now: now, isKo: isKo)
            }
            if let weekly = item.weeklyWindow {
                quotaRow(title: strings.weeklyWindowLabel, window: weekly, item: item, now: now, isKo: isKo)
            }

            if pTotals.tokens.total > 0 {
                HStack(spacing: 10) {
                    Text("In \(AITokenBarSupport.compactTokenCount(pTotals.tokens.input))")
                    Text("Out \(AITokenBarSupport.compactTokenCount(pTotals.tokens.output))")
                    if pTotals.tokens.cacheRead > 0 {
                        Text("Cache \(AITokenBarSupport.compactTokenCount(pTotals.tokens.cacheRead))")
                    }
                    Spacer()
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func quotaRow(title: String,
                          window: AgentLimitWindow,
                          item: AITokenBarProviderSummary,
                          now: Date,
                          isKo: Bool) -> some View {
        let pct = item.displayedPercent(for: window, display: limitDisplay)
        let fraction = limitDisplay == .remaining ? window.remainingFraction : window.usedFraction
        let sev = AITokenQuotaSeverity.forUsedFraction(window.usedFraction)
        let barColor: Color = sev == .critical ? .red : (sev == .warning ? .orange : .green)
        let resetText = AITokenBarSupport.compactCountdown(to: window.resetsAt ?? window.estimatedResetsAt, now: now)
        let pctSuffix = limitDisplay == .remaining ? (isKo ? "남음" : "left") : (isKo ? "사용" : "used")

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                if let resetText {
                    Text("· \(strings.resetsInPrefix) \(resetText)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Text("\(pct)% \(pctSuffix)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(barColor)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * CGFloat(min(1, max(0, fraction)))))
                }
            }
            .frame(height: 5)
        }
    }
}
