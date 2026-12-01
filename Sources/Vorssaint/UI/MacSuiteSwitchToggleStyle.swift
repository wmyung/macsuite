// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Custom AppKit switch control that draws the pill track and opaque white pill
/// thumb directly with Core Graphics (`NSBezierPath`), completely bypassing
/// macOS 26 Tahoe's Liquid Glass `NSSwitch` backdrop sublayer whose white knob
/// can fail to composite inside `NSHostingView` right after installation or
/// `.accessory` -> `.regular` activation-policy transitions.
final class MacSuiteSwitchControl: NSControl {
    var onToggle: ((Bool) -> Void)?
    var onTintColor: NSColor? {
        didSet {
            if oldValue != onTintColor { needsDisplay = true }
        }
    }
    var isWindowActive = true {
        didSet {
            if oldValue != isWindowActive { needsDisplay = true }
        }
    }
    var switchSize: SwiftUI.ControlSize = .regular {
        didSet {
            if oldValue != switchSize {
                invalidateIntrinsicContentSize()
                needsDisplay = true
            }
        }
    }

    var state: NSControl.StateValue = .off {
        didSet {
            if oldValue != state {
                needsDisplay = true
                NSAccessibility.post(element: self, notification: .valueChanged)
            }
        }
    }

    private var storedEnabled = true
    override var isEnabled: Bool {
        get { storedEnabled }
        set {
            if storedEnabled != newValue {
                storedEnabled = newValue
                needsDisplay = true
            }
        }
    }

    private var isPressed = false {
        didSet {
            if oldValue != isPressed { needsDisplay = true }
        }
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    private var metrics: (width: CGFloat, height: CGFloat, thumbWidth: CGFloat, inset: CGFloat) {
        switch switchSize {
        case .mini: return (26, 15, 14, 2)
        case .small: return (32, 18, 18, 2)
        case .large: return (46, 26, 26, 2)
        default: return (40, 22, 22, 2)
        }
    }

    override var intrinsicContentSize: NSSize {
        let m = metrics
        return NSSize(width: m.width, height: m.height)
    }

    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsetsZero
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override var focusRingMaskBounds: NSRect {
        let m = metrics
        return NSRect(
            x: (bounds.width - m.width) / 2,
            y: (bounds.height - m.height) / 2,
            width: m.width,
            height: m.height
        )
    }

    override func drawFocusRingMask() {
        let rect = focusRingMaskBounds
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let m = metrics
        let trackRect = NSRect(
            x: (bounds.width - m.width) / 2,
            y: (bounds.height - m.height) / 2,
            width: m.width,
            height: m.height
        )
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let isOn = (state == .on)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let alpha: CGFloat = isEnabled ? 1.0 : 0.45
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.setAlpha(alpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { NSGraphicsContext.current?.cgContext.endTransparencyLayer() }

        let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: m.height / 2, yRadius: m.height / 2)
        let trackFill: NSColor
        if isOn {
            if isWindowActive {
                trackFill = onTintColor ?? .controlAccentColor
            } else {
                trackFill = isDark ? NSColor.white.withAlphaComponent(0.32) : NSColor.black.withAlphaComponent(0.24)
            }
        } else {
            trackFill = isDark
                ? NSColor.white.withAlphaComponent(highContrast ? 0.30 : 0.22)
                : NSColor.black.withAlphaComponent(highContrast ? 0.26 : 0.16)
        }
        trackFill.setFill()
        trackPath.fill()

        let trackStroke: NSColor = (isOn && isWindowActive)
            ? NSColor.black.withAlphaComponent(highContrast ? 0.20 : 0.06)
            : (isDark
                ? NSColor.white.withAlphaComponent(highContrast ? 0.34 : 0.14)
                : NSColor.black.withAlphaComponent(highContrast ? 0.28 : 0.08))
        trackStroke.setStroke()
        trackPath.lineWidth = highContrast ? 1.0 : 0.5
        trackPath.stroke()

        // Guaranteed opaque white pill thumb (zero dependency on macOS 26 Liquid Glass sublayers)
        let thumbHeight = m.height - m.inset * 2
        let pressedGrow: CGFloat = isPressed ? 2.0 : 0.0
        let effectiveThumbWidth = min(m.thumbWidth + pressedGrow, m.width - m.inset * 2)
        let thumbX = isOn
            ? (trackRect.maxX - m.inset - effectiveThumbWidth)
            : (trackRect.minX + m.inset)
        let thumbRect = NSRect(
            x: thumbX,
            y: trackRect.minY + m.inset,
            width: effectiveThumbWidth,
            height: thumbHeight
        )
        let thumbPath = NSBezierPath(roundedRect: thumbRect, xRadius: thumbHeight / 2, yRadius: thumbHeight / 2)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.36 : 0.18)
        shadow.shadowBlurRadius = 2.0
        shadow.shadowOffset = NSSize(width: 0, height: -0.8)
        shadow.set()
        NSColor.white.setFill()
        thumbPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.withAlphaComponent(highContrast ? 0.24 : 0.08).setStroke()
        thumbPath.lineWidth = 0.5
        thumbPath.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        isPressed = bounds.insetBy(dx: -8, dy: -8).contains(pt)
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        guard isEnabled, wasPressed else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.insetBy(dx: -8, dy: -8).contains(pt) {
            toggleFromUser()
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else { super.keyDown(with: event); return }
        if event.characters == " " {
            toggleFromUser()
        } else {
            super.keyDown(with: event)
        }
    }

    private func toggleFromUser() {
        let nextOn = (state != .on)
        state = nextOn ? .on : .off
        onToggle?(nextOn)
    }

    // Native macOS Switch accessibility semantics
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .switch }
    override func accessibilityValue() -> Any? { NSNumber(value: state == .on ? 1 : 0) }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        toggleFromUser()
        return true
    }
}

private struct MacSuiteSwitchRepresentable: NSViewRepresentable {
    @Binding var isOn: Bool
    let controlSize: SwiftUI.ControlSize
    let isEnabled: Bool
    let isWindowActive: Bool
    let onTint: NSColor?

    func makeNSView(context: Context) -> MacSuiteSwitchControl {
        let control = MacSuiteSwitchControl()
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .vertical)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .vertical)
        return control
    }

    func updateNSView(_ control: MacSuiteSwitchControl, context: Context) {
        control.onTintColor = onTint
        control.switchSize = controlSize
        control.isEnabled = isEnabled
        control.isWindowActive = isWindowActive
        control.state = isOn ? .on : .off
        control.onToggle = { next in
            if isOn != next {
                isOn = next
            }
        }
    }
}

/// Custom macOS switch `ToggleStyle` backed by `MacSuiteSwitchControl` on
/// macOS 15+ (fixing the macOS 26 Liquid Glass missing white knob issue) while
/// preserving native `.switch` on macOS 14 Sonoma.
struct MacSuiteSwitchToggleStyle: ToggleStyle {
    var onTint: NSColor? = nil

    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 15.0, *) {
            MacSuiteSwitchBody(configuration: configuration, onTint: onTint)
        } else {
            Toggle(configuration)
                .toggleStyle(.switch)
        }
    }

    @available(macOS 15.0, *)
    private struct MacSuiteSwitchBody: View {
        let configuration: Configuration
        let onTint: NSColor?
        @Environment(\.labelsVisibility) private var labelsVisibility
        @Environment(\.controlSize) private var controlSize
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlActiveState) private var controlActiveState

        var body: some View {
            if labelsVisibility == .hidden {
                switchControl
                    .background(
                        configuration.label
                            .hidden()
                            .allowsHitTesting(false)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(false)
                    )
                    .accessibilityElement(children: .combine)
            } else {
                LabeledContent {
                    switchControl
                } label: {
                    configuration.label
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard isEnabled else { return }
                            configuration.isOn.toggle()
                        }
                }
            }
        }

        private var switchControl: some View {
            MacSuiteSwitchRepresentable(
                isOn: configuration.$isOn,
                controlSize: controlSize,
                isEnabled: isEnabled,
                isWindowActive: controlActiveState != .inactive,
                onTint: onTint
            )
        }
    }
}

extension ToggleStyle where Self == MacSuiteSwitchToggleStyle {
    static var macSuiteSwitch: MacSuiteSwitchToggleStyle { MacSuiteSwitchToggleStyle() }
    static func macSuiteSwitch(tint: NSColor?) -> MacSuiteSwitchToggleStyle {
        MacSuiteSwitchToggleStyle(onTint: tint)
    }
}
