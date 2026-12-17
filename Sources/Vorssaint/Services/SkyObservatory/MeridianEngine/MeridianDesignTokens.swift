// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Horological Observatory Design System (inspired by classical astronomical instruments & DESIGN.md restraint):
/// - Strictly avoids AI-slop purple/blue neon gradients, glowing card borders, emoji headers, and nested cards.
/// - Reserves visual brilliance solely for the real cosmos Metal viewport; UI chrome remains calm obsidian & champagne brass.
public enum MeridianTheme {
    // Stepped obsidian surface hierarchy (body -> surface -> card)
    public static let body       = Color(red: 0.043, green: 0.051, blue: 0.071) // #0B0D12
    public static let surface    = Color(red: 0.071, green: 0.082, blue: 0.114) // #12151D
    public static let card       = Color(red: 0.098, green: 0.114, blue: 0.153) // #191D27
    public static let muted      = Color(red: 0.145, green: 0.165, blue: 0.212) // #252A36
    public static let border     = Color(red: 0.210, green: 0.235, blue: 0.295).opacity(0.65)

    // Primary Horological Brass accent (1 primary CTA per screen)
    public static let brass      = Color(red: 0.851, green: 0.722, blue: 0.510) // #D9B882
    public static let onBrass    = Color(red: 0.082, green: 0.067, blue: 0.039) // #15110A

    // High-contrast ink tokens (WCAG AA >= 7:1 on obsidian)
    public static let textPrimary   = Color(red: 0.933, green: 0.941, blue: 0.957) // #EEF0F4
    public static let textSecondary = Color(red: 0.635, green: 0.667, blue: 0.725) // #A2AAB9
    public static let textTertiary  = Color(red: 0.455, green: 0.490, blue: 0.553) // #747D8D

    // Semantic status colors (always paired with explicit text labels)
    public static let liveGreen  = Color(red: 0.345, green: 0.761, blue: 0.545) // #58C28B
    public static let warnAmber  = Color(red: 0.898, green: 0.690, blue: 0.337) // #E5B056
    public static let alertCoral = Color(red: 0.878, green: 0.427, blue: 0.412) // #E06D69
    public static let celestial  = Color(red: 0.569, green: 0.761, blue: 0.961) // #91C2F5

    // Strict 4px radius & spacing scale
    public static let radiusInner: CGFloat     = 4
    public static let radiusElement: CGFloat   = 8
    public static let radiusContainer: CGFloat = 12
}

/// Custom CoreGraphics-backed toggle switch that avoids macOS 26 Tahoe Liquid Glass NSSwitch knob-disappearance bugs.
public struct MeridianSwitchToggleStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
            Spacer(minLength: 8)
            Button {
                withAnimation(.easeInOut(duration: 0.14)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? MeridianTheme.brass : MeridianTheme.muted)
                        .frame(width: 36, height: 20)
                        .overlay(
                            Capsule()
                                .strokeBorder(MeridianTheme.border, lineWidth: configuration.isOn ? 0 : 1)
                        )
                    Circle()
                        .fill(configuration.isOn ? MeridianTheme.onBrass : MeridianTheme.textPrimary)
                        .frame(width: 14, height: 14)
                        .padding(3)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
        }
    }
}

public struct MeridianStatusBadge: View {
    public let status: FeedHealthStatus
    public let language: MeridianLanguage

    public init(status: FeedHealthStatus, language: MeridianLanguage = .system) {
        self.status = status
        self.language = language
    }

    public init(status: FeedHealthStatus, preferKorean: Bool) {
        self.status = status
        self.language = preferKorean ? .ko : .en
    }

    private var dotColor: Color {
        switch status {
        case .live:    return MeridianTheme.liveGreen
        case .cached:  return MeridianTheme.celestial
        case .stale:   return MeridianTheme.warnAmber
        case .offline: return MeridianTheme.textTertiary
        }
    }

    public var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(MeridianL10n.statusLabel(status, lang: language))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(MeridianTheme.textPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(MeridianTheme.muted, in: Capsule())
        .overlay(Capsule().strokeBorder(MeridianTheme.border, lineWidth: 0.75))
    }
}
