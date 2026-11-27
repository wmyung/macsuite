// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation

enum AITokenBarTests {
    static func run(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Standalone tracking works WITHOUT Dynamic Island enabled
        let suiteName = "com.vorssaint.tests.ai-token-bar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(false, forKey: AppFeature.notch.availabilityKey)
        defaults.set(false, forKey: DefaultsKey.notchEnabled)
        defaults.set(false, forKey: AppFeature.notchAgents.availabilityKey)
        defaults.set(false, forKey: DefaultsKey.notchAgentsEnabled)
        defaults.set(true, forKey: AppFeature.aiTokenBar.availabilityKey)
        defaults.set(true, forKey: DefaultsKey.aiTokenBarEnabled)

        suite.expect(AITokenBarSupport.isEnabled(in: defaults),
                     "AITokenBar reports enabled when feature is available and toggle is on")
        suite.expect(NotchAgentSupport.usageTrackingActive(in: defaults),
                     "usageTrackingActive turns on when AI Token Bar is enabled even with Dynamic Island disabled")
        suite.expect(!NotchAgentSupport.isEnabled(in: defaults),
                     "Dynamic Island notch agent active flag remains false when notch is off")

        // 2. Display style & token / countdown formatting
        suite.expect(AITokenBarDisplayStyle.sanitized("bars") == .bars
                     && AITokenBarDisplayStyle.sanitized("percent") == .percent
                     && AITokenBarDisplayStyle.sanitized("tokens") == .tokens
                     && AITokenBarDisplayStyle.sanitized("compact") == .compact
                     && AITokenBarDisplayStyle.sanitized("unknown") == .bars,
                     "AITokenBarDisplayStyle sanitizes all valid modes and defaults to bars")

        suite.expect(AITokenBarSupport.compactTokenCount(950) == "950"
                     && AITokenBarSupport.compactTokenCount(12_500) == "12.5K"
                     && AITokenBarSupport.compactTokenCount(2_400_000) == "2.4M"
                     && AITokenBarSupport.compactTokenCount(1_500_000_000) == "1.5B",
                     "compactTokenCount formats raw, K, M, and B counts cleanly")

        suite.expect(AITokenBarSupport.compactCountdown(to: now.addingTimeInterval(3600 * 2 + 60 * 14), now: now) == "2h14m"
                     && AITokenBarSupport.compactCountdown(to: now.addingTimeInterval(86_400 * 3 + 3600 * 5), now: now) == "3d5h"
                     && AITokenBarSupport.compactCountdown(to: now.addingTimeInterval(-10), now: now) == nil,
                     "compactCountdown formats hours/days and returns nil for past reset timestamps")

        // 3. Provider summarization, severity thresholds & dual-bar rendering
        var snapshot = AgentUsageSnapshot()
        snapshot.loaded = true
        snapshot.now = now
        snapshot.seen = [.claude, .codex]
        snapshot.limits[.claude] = AgentLimits(
            provider: .claude,
            windows: [
                AgentLimitWindow(id: "c5h", kind: .session, minutes: 300, scope: nil, usedPercent: 72, resetsAt: now.addingTimeInterval(3600 * 2 + 60 * 15)),
                AgentLimitWindow(id: "c7d", kind: .weekly, minutes: 10080, scope: nil, usedPercent: 45, resetsAt: now.addingTimeInterval(86_400 * 4)),
            ],
            observedAt: now,
            source: .claudeApp
        )
        snapshot.limits[.codex] = AgentLimits(
            provider: .codex,
            windows: [
                AgentLimitWindow(id: "x5h", kind: .session, minutes: 300, scope: nil, usedPercent: 88, resetsAt: now.addingTimeInterval(3600)),
                AgentLimitWindow(id: "x7d", kind: .weekly, minutes: 10080, scope: nil, usedPercent: 30, resetsAt: now.addingTimeInterval(86_400 * 5)),
            ],
            observedAt: now,
            source: .account
        )
        var todayUsage = AgentPeriodUsage()
        let claudeTotals = AgentTotals(tokens: AgentTokens(input: 500_000, cacheWrite: 0, cacheRead: 400_000, output: 100_000), cost: 2.50)
        let codexTotals = AgentTotals(tokens: AgentTokens(input: 300_000, cacheWrite: 0, cacheRead: 100_000, output: 50_000), cost: 1.25)
        todayUsage.byProvider = [.claude: claudeTotals, .codex: codexTotals]
        todayUsage.total = claudeTotals
        todayUsage.total += codexTotals
        snapshot.periods[.today] = todayUsage

        let summaries = AITokenBarSupport.summarize(snapshot: snapshot, now: now, enabledProviders: [.claude, .codex, .cursor])
        suite.expect(summaries.count == 2 && summaries[0].shortCode == "CL" && summaries[1].shortCode == "CX",
                     "summarize includes only active/seen providers in deterministic order")
        suite.expect(summaries[0].severity == .warning && summaries[1].severity == .critical,
                     "severity classifies 72% as warning and 88% as critical")

        let percentRemaining = AITokenBarSupport.menuBarText(
            summaries: summaries, snapshot: snapshot, style: .percent, display: .remaining, now: now
        )
        suite.expect(percentRemaining == "CL 28% · CX 12%",
                     "percent style shows remaining percentages when display=.remaining (got \(percentRemaining))")

        let percentUsed = AITokenBarSupport.menuBarText(
            summaries: summaries, snapshot: snapshot, style: .percent, display: .used, now: now
        )
        suite.expect(percentUsed == "CL 72% · CX 88%",
                     "percent style shows used percentages when display=.used (got \(percentUsed))")

        let tokensText = AITokenBarSupport.menuBarText(
            summaries: summaries, snapshot: snapshot, style: .tokens, display: .used, now: now
        )
        suite.expect(tokensText == "1.4M · $3.75" || tokensText == "1.5M · $3.75",
                     "tokens style formats total tokens and cost (got \(tokensText))")

        let compactText = AITokenBarSupport.menuBarText(
            summaries: summaries, snapshot: snapshot, style: .compact, display: .used, now: now
        )
        suite.expect(compactText == "CX 88% 1h0m",
                     "compact style highlights the most-used provider with reset countdown (got \(compactText))")

        let barImg = AITokenBarSupport.renderBarsImage(summaries: summaries, display: .remaining, isDarkMenuBar: true)
        suite.expect(barImg.size.width > 80 && barImg.size.height == 18 && !barImg.isTemplate,
                     "renderBarsImage draws non-template dual-bar image for active providers")

        // 4. Merging extra Codex profile limits and fallback badge when no limits exist yet
        var emptySnap = AgentUsageSnapshot()
        emptySnap.loaded = true
        emptySnap.now = now
        let extraCodex = AgentLimits(
            provider: .codex,
            windows: [
                AgentLimitWindow(id: "extra5h", kind: .session, minutes: 300, scope: nil, usedPercent: 35, resetsAt: now.addingTimeInterval(3600)),
            ],
            observedAt: now,
            source: .account
        )
        let merged = AITokenBarSupport.summarize(
            snapshot: emptySnap,
            now: now,
            enabledProviders: [.codex],
            extraCodexLimits: [extraCodex]
        )
        suite.expect(merged.count == 1 && merged[0].provider == .codex && merged[0].sessionWindow?.usedPercent == 35,
                     "summarize merges extraCodexLimits from CodexProfileLimitsService when primary snapshot has none")

        let fallbackImg = AITokenBarSupport.renderBarsImage(
            summaries: [],
            display: .remaining,
            isDarkMenuBar: true,
            fallbackText: "AI …"
        )
        suite.expect(fallbackImg.size.width >= 30 && fallbackImg.size.height == 18,
                     "renderBarsImage draws visible fallback label when limits are still loading")

        // 5. v1.4.0 notch-safe compact dual-bar width (<= 115pt for 2 providers so notch never clips it)
        suite.expect(barImg.size.width <= 115 && barImg.size.width >= 82,
                     "renderBarsImage keeps 2-provider dual-bar width notch-safe (got \(barImg.size.width)pt)")
    }
}
