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
        let extraCodexLimits = codexAccounts.states.compactMap { $0.currentLimits(at: now) }
        let summaries = AITokenBarSupport.summarize(
            snapshot: usage.snapshot,
            now: now,
            enabledProviders: providers,
            focus: limitFocus,
            extraCodexLimits: extraCodexLimits
        )
        let periodUsage = usage.snapshot.usage(selectedPeriod)
        let isRefreshing = usage.claudeAccountChecking || usage.codexAccountChecking || codexAccounts.states.contains(where: \.checking)

        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                Text(strings.pageTitle)
                    .font(.headline)
                if isRefreshing {
                    ProgressView().controlSize(.mini)
                }
                Spacer()
                Button {
                    usage.syncWithPreferences()
                    usage.checkClaudeAccount()
                    usage.refreshCodexLimits(force: true)
                    codexAccounts.refresh(force: true)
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

            if let diag = diagnosticBannerText(isKo: isKo) {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(diag)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if summaries.isEmpty && codexAccounts.states.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: isRefreshing ? "arrow.triangle.2.circlepath" : "sparkle.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(isRefreshing
                         ? (isKo ? "Claude · Codex 한도 및 로컬 사용량을 불러오는 중입니다…" : "Fetching Claude & Codex limits and local usage…")
                         : strings.noDataCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(summaries) { item in
                            providerCard(item, now: now, periodUsage: periodUsage, isKo: isKo)
                        }

                        if !codexAccounts.states.isEmpty {
                            ForEach(codexAccounts.states) { account in
                                codexProfileCard(account, now: now, isKo: isKo)
                            }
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
                .frame(maxHeight: 380)
            }
        }
        .padding(14)
        .frame(width: 368)
        .onAppear {
            usage.syncWithPreferences()
            usage.pageDidAppear(preview: false)
            codexAccounts.pageDidAppear(preview: false)
            codexAccounts.refresh(force: false)
        }
        .onDisappear {
            usage.pageDidDisappear()
            codexAccounts.pageDidDisappear()
        }
    }

    private func diagnosticBannerText(isKo: Bool) -> String? {
        var notes: [String] = []
        if let cf = usage.claudeAccountFailure {
            switch cf {
            case .needsSignIn:
                notes.append(isKo ? "Claude CLI 로그인 필요" : "Claude CLI sign-in needed")
            case .missing:
                notes.append(isKo ? "Claude CLI 미발견 (로컬 로그만 표시)" : "Claude CLI not found (local logs only)")
            case .outdated:
                notes.append(isKo ? "Claude CLI 업데이트 필요" : "Claude CLI update required")
            case .unreachable:
                notes.append(isKo ? "Claude 한도 서버 응답 지연" : "Claude limits temporarily unreachable")
            }
        }
        if let xf = usage.codexAccountFailure {
            switch xf {
            case .needsSignIn:
                notes.append(isKo ? "Codex ChatGPT 계정 로그인 필요" : "Codex ChatGPT sign-in needed")
            case .missing:
                notes.append(isKo ? "Codex CLI/앱 미발견 (로컬 로그만 표시)" : "Codex CLI/app not found (local logs only)")
            case .outdated:
                notes.append(isKo ? "Codex CLI 업데이트 필요" : "Codex CLI update required")
            case .unreachable, .refused:
                notes.append(isKo ? "Codex 한도 조회 일시 실패" : "Codex limits temporarily unavailable")
            }
        }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    private func codexProfileCard(_ state: CodexProfileLimitsState, now: Date, isKo: Bool) -> some View {
        let limits = state.currentLimits(at: now)
        let windows = (limits?.windows ?? []).map { AgentLimitSupport.current($0, at: now) }
        let session = windows.first { $0.kind == .session && $0.scope == nil } ?? windows.first { $0.kind == .session }
        let weekly = windows.filter { $0.kind != .session }.max { $0.usedPercent < $1.usedPercent }
        let dummySummary = AITokenBarProviderSummary(
            provider: .codex,
            shortCode: "CX",
            sessionWindow: session,
            weeklyWindow: weekly,
            bindingWindow: session ?? weekly,
            todayTokens: 0,
            todayCost: 0,
            liveCount: 0,
            severity: .normal
        )
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: AgentProvider.codex.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Codex · \(state.profile.name)")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if let plan = state.plan {
                    Text(plan)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                Spacer()
                if state.checking {
                    ProgressView().controlSize(.mini)
                }
            }
            if let session {
                quotaRow(title: strings.sessionWindowLabel, window: session, item: dummySummary, now: now, isKo: isKo)
            }
            if let weekly {
                quotaRow(title: strings.weeklyWindowLabel, window: weekly, item: dummySummary, now: now, isKo: isKo)
            }
            if session == nil && weekly == nil {
                Text(state.checking
                     ? (isKo ? "한도 조회 중…" : "Checking limits…")
                     : (isKo ? "한도 정보 없음 (새로고침을 눌러 다시 조회하세요)" : "No quota windows yet (click refresh)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
