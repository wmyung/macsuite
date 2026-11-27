// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation

enum AITokenBarDisplayStyle: String, CaseIterable, Identifiable {
    /// Dual mini quota bars per provider (session + weekly), inspired by CodexBar.
    case bars
    /// Compact provider percentage list (e.g. "C 72% · X 88%").
    case percent
    /// Today's total token count and estimated API value (e.g. "1.4M · $3.20").
    case tokens
    /// Single most-used provider with reset countdown (e.g. "C 72% 2h14m").
    case compact

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> AITokenBarDisplayStyle {
        guard let raw, let value = AITokenBarDisplayStyle(rawValue: raw) else { return .bars }
        return value
    }
}

enum AITokenQuotaSeverity: Equatable {
    case normal
    case warning
    case critical

    static func forUsedFraction(_ used: Double) -> AITokenQuotaSeverity {
        if used >= 0.85 { return .critical }
        if used >= 0.65 { return .warning }
        return .normal
    }
}

struct AITokenBarProviderSummary: Equatable, Identifiable {
    let provider: AgentProvider
    let shortCode: String
    let sessionWindow: AgentLimitWindow?
    let weeklyWindow: AgentLimitWindow?
    let bindingWindow: AgentLimitWindow?
    let todayTokens: Int
    let todayCost: Double
    let liveCount: Int
    let severity: AITokenQuotaSeverity

    var id: AgentProvider { provider }

    func displayedPercent(for window: AgentLimitWindow, display: NotchAgentLimitDisplay) -> Int {
        let fraction = display == .remaining ? window.remainingFraction : window.usedFraction
        return Int((min(1, max(0, fraction)) * 100).rounded())
    }
}

/// Pure formatting, quota aggregation, and native AppKit dual-bar rendering for the Menu Bar AI Token Bar.
enum AITokenBarSupport {
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        AppFeature.aiTokenBar.isAvailable(in: defaults)
            && defaults.bool(forKey: DefaultsKey.aiTokenBarEnabled)
    }

    static func displayStyle(in defaults: UserDefaults = .standard) -> AITokenBarDisplayStyle {
        AITokenBarDisplayStyle.sanitized(defaults.string(forKey: DefaultsKey.aiTokenBarStyle))
    }

    static func shortCode(for provider: AgentProvider) -> String {
        switch provider {
        case .claude: return "CL"
        case .codex: return "CX"
        case .cursor: return "CR"
        case .opencode: return "OC"
        case .copilot: return "GH"
        }
    }

    static func compactTokenCount(_ count: Int) -> String {
        let n = max(0, count)
        let posix = Locale(identifier: "en_US_POSIX")
        if n >= 1_000_000_000 {
            return String(format: "%.1fB", locale: posix, Double(n) / 1_000_000_000)
        }
        if n >= 1_000_000 {
            return String(format: "%.1fM", locale: posix, Double(n) / 1_000_000)
        }
        if n >= 1_000 {
            return String(format: "%.1fK", locale: posix, Double(n) / 1_000)
        }
        return "\(n)"
    }

    static func compactCountdown(to date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let secs = Int(date.timeIntervalSince(now))
        guard secs > 0 else { return nil }
        let days = secs / 86_400
        let hours = (secs % 86_400) / 3600
        let minutes = (secs % 3600) / 60
        if days > 0 { return "\(days)d\(hours)h" }
        if hours > 0 { return "\(hours)h\(minutes)m" }
        return "\(max(1, minutes))m"
    }

    /// Aggregates per-provider quota windows and today's usage in deterministic order.
    static func summarize(snapshot: AgentUsageSnapshot,
                          now: Date,
                          enabledProviders: [AgentProvider],
                          focus: NotchAgentLimitFocus = .mostUsed,
                          extraCodexLimits: [AgentLimits] = []) -> [AITokenBarProviderSummary] {
        let today = snapshot.usage(.today)
        var result: [AITokenBarProviderSummary] = []

        for provider in enabledProviders {
            let limits: AgentLimits?
            if let direct = snapshot.limits[provider] {
                limits = direct
            } else if provider == .codex {
                limits = extraCodexLimits.first(where: { !$0.windows.isEmpty })
            } else {
                limits = nil
            }
            let windows = (limits?.windows ?? []).map { AgentLimitSupport.current($0, at: now) }
            let session = windows.first { $0.kind == .session && $0.scope == nil }
                ?? windows.first { $0.kind == .session }
            let weekly = windows.filter { $0.kind != .session }.max { $0.usedPercent < $1.usedPercent }
            let binding = NotchAgentSupport.focusedLimit(limits, focus: focus, now: now)
            let totals = today.byProvider[provider] ?? AgentTotals()
            let liveCount = snapshot.working(provider).count
            let hasActivity = snapshot.seen.contains(provider)
                || limits != nil
                || totals.tokens.total > 0
                || liveCount > 0
            guard hasActivity else { continue }

            let worstUsed = max(
                binding?.usedFraction ?? 0,
                max(session?.usedFraction ?? 0, weekly?.usedFraction ?? 0)
            )
            result.append(AITokenBarProviderSummary(
                provider: provider,
                shortCode: shortCode(for: provider),
                sessionWindow: session,
                weeklyWindow: weekly,
                bindingWindow: binding,
                todayTokens: totals.tokens.total,
                todayCost: totals.cost,
                liveCount: liveCount,
                severity: AITokenQuotaSeverity.forUsedFraction(worstUsed)
            ))
        }
        return result
    }

    /// Builds compact menu bar text for `.percent`, `.tokens`, or `.compact` modes.
    static func menuBarText(summaries: [AITokenBarProviderSummary],
                            snapshot: AgentUsageSnapshot,
                            style: AITokenBarDisplayStyle,
                            display: NotchAgentLimitDisplay,
                            now: Date) -> String {
        switch style {
        case .tokens:
            let today = snapshot.usage(.today).total
            let tokenText = compactTokenCount(today.tokens.total)
            if today.cost > 0 {
                return "\(tokenText) · $" + String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), today.cost)
            }
            return "\(tokenText) tok"

        case .percent:
            let limitParts: [String] = summaries.prefix(3).compactMap { item in
                if let win = item.bindingWindow {
                    let pct = item.displayedPercent(for: win, display: display)
                    return "\(item.shortCode) \(pct)%"
                }
                if item.todayTokens > 0 {
                    return "\(item.shortCode) \(compactTokenCount(item.todayTokens))"
                }
                return nil
            }
            if !limitParts.isEmpty {
                return limitParts.joined(separator: " · ")
            }
            let totalTok = snapshot.usage(.today).total.tokens.total
            return totalTok > 0 ? "AI \(compactTokenCount(totalTok))" : "AI"

        case .compact:
            let ranked = summaries.compactMap { item -> (AITokenBarProviderSummary, AgentLimitWindow)? in
                guard let win = item.bindingWindow else { return nil }
                return (item, win)
            }.max { $0.1.usedPercent < $1.1.usedPercent }

            if let (top, win) = ranked {
                let pct = top.displayedPercent(for: win, display: display)
                if let cd = compactCountdown(to: win.resetsAt ?? win.estimatedResetsAt, now: now) {
                    return "\(top.shortCode) \(pct)% \(cd)"
                }
                return "\(top.shortCode) \(pct)%"
            }
            let totalTok = snapshot.usage(.today).total.tokens.total
            return totalTok > 0 ? "AI \(compactTokenCount(totalTok))" : "AI"

        case .bars:
            return ""
        }
    }

    /// Renders compact, notch-safe CodexBar-style provider code + percentage + stacked dual-bar quota gauges
    /// into a dynamic-appearance `NSImage` for `NSStatusItem`.
    /// Each provider segment is ~48pt wide (~102pt total for Claude + Codex) so macOS never clips it behind
    /// the MacBook camera notch, and `NSImage(size:flipped:drawingHandler:)` resolves `NSColor.labelColor`
    /// dynamically on every draw so light and dark wallpapers across multiple displays stay crisp.
    static func renderBarsImage(summaries: [AITokenBarProviderSummary],
                                display: NotchAgentLimitDisplay,
                                isDarkMenuBar: Bool = true,
                                fallbackText: String? = nil) -> NSImage {
        _ = isDarkMenuBar
        let shown = Array(summaries.filter { $0.bindingWindow != nil || $0.sessionWindow != nil || $0.weeklyWindow != nil }.prefix(2))
        let height: CGFloat = 18
        if shown.isEmpty {
            let tokenSummary = summaries.first(where: { $0.todayTokens > 0 })
            let label: String? = {
                if let tokenSummary {
                    return "\(tokenSummary.shortCode) \(compactTokenCount(tokenSummary.todayTokens))"
                }
                return (fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            }()
            if let label {
                let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
                let textWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width)
                let size = NSSize(width: max(40, textWidth + 10), height: height)
                let image = NSImage(size: size, flipped: false) { _ in
                    let textColor = NSColor.labelColor
                    let pill = NSRect(x: 0.5, y: 1.5, width: size.width - 1, height: height - 3)
                    textColor.withAlphaComponent(0.10).setFill()
                    NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
                    textColor.withAlphaComponent(0.28).setStroke()
                    let border = NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4)
                    border.lineWidth = 0.75
                    border.stroke()
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: textColor,
                    ]
                    (label as NSString).draw(at: NSPoint(x: 5, y: 2.2), withAttributes: attrs)
                    return true
                }
                image.isTemplate = false
                return image
            }
            let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI Token Bar")
                ?? NSImage(size: NSSize(width: 16, height: 16))
            symbol.isTemplate = true
            return symbol
        }

        // Compact 48pt per provider (~102pt for 2 providers) so it fits cleanly beside the MacBook notch.
        let segmentWidth: CGFloat = 48
        let segmentGap: CGFloat = 6
        let totalWidth = CGFloat(shown.count) * segmentWidth + CGFloat(max(0, shown.count - 1)) * segmentGap
        let size = NSSize(width: totalWidth, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            let textColor = NSColor.labelColor
            let trackFill = textColor.withAlphaComponent(0.22)
            let trackBorder = textColor.withAlphaComponent(0.32)
            let codeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .bold),
                .foregroundColor: textColor,
            ]
            let pctAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold),
                .foregroundColor: textColor.withAlphaComponent(0.95),
            ]

            for (idx, item) in shown.enumerated() {
                let x0 = CGFloat(idx) * (segmentWidth + segmentGap)
                let primaryWin = item.bindingWindow ?? item.sessionWindow ?? item.weeklyWindow
                let pctVal = primaryWin.map { item.displayedPercent(for: $0, display: display) } ?? 0

                // Top line: compact code + percentage (`CL 87%`)
                NSString(string: item.shortCode).draw(at: NSPoint(x: x0, y: 8.5), withAttributes: codeAttrs)
                let pctStr = "\(pctVal)%" as NSString
                let pctW = pctStr.size(withAttributes: pctAttrs).width
                pctStr.draw(at: NSPoint(x: x0 + segmentWidth - pctW, y: 8.5), withAttributes: pctAttrs)

                // Bottom half: high-contrast stacked session (5h) & weekly (7d) gauge bars spanning the full 48pt segment
                let topFraction: Double = {
                    if let s = item.sessionWindow ?? item.bindingWindow {
                        return display == .remaining ? s.remainingFraction : s.usedFraction
                    }
                    return 0
                }()
                let bottomFraction: Double? = {
                    if let w = item.weeklyWindow {
                        return display == .remaining ? w.remainingFraction : w.usedFraction
                    }
                    return nil
                }()

                func fillColor(for window: AgentLimitWindow?) -> NSColor {
                    let sev = AITokenQuotaSeverity.forUsedFraction(window?.usedFraction ?? 0)
                    switch sev {
                    case .critical: return NSColor.systemRed
                    case .warning: return NSColor.systemOrange
                    case .normal: return NSColor.systemGreen
                    }
                }

                let topRect = NSRect(x: x0, y: bottomFraction == nil ? 2.5 : 5.0, width: segmentWidth, height: bottomFraction == nil ? 4.5 : 3.2)
                trackFill.setFill()
                NSBezierPath(roundedRect: topRect, xRadius: 1.6, yRadius: 1.6).fill()
                let topFillW = max(3, segmentWidth * CGFloat(min(1, max(0, topFraction))))
                fillColor(for: item.sessionWindow ?? item.bindingWindow).setFill()
                NSBezierPath(roundedRect: NSRect(x: topRect.minX, y: topRect.minY, width: topFillW, height: topRect.height),
                             xRadius: 1.6, yRadius: 1.6).fill()
                trackBorder.setStroke()
                let topOutline = NSBezierPath(roundedRect: topRect.insetBy(dx: 0.25, dy: 0.25), xRadius: 1.5, yRadius: 1.5)
                topOutline.lineWidth = 0.5
                topOutline.stroke()

                if let bottomFraction {
                    let botRect = NSRect(x: x0, y: 1.0, width: segmentWidth, height: 2.8)
                    trackFill.setFill()
                    NSBezierPath(roundedRect: botRect, xRadius: 1.4, yRadius: 1.4).fill()
                    let botFillW = max(3, segmentWidth * CGFloat(min(1, max(0, bottomFraction))))
                    fillColor(for: item.weeklyWindow).setFill()
                    NSBezierPath(roundedRect: NSRect(x: botRect.minX, y: botRect.minY, width: botFillW, height: botRect.height),
                                 xRadius: 1.4, yRadius: 1.4).fill()
                }
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
