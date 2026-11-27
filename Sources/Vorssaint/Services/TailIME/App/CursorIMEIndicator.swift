// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import ApplicationServices
import Foundation
import SwiftUI

/// Pure geometry helper for positioning the floating `가` / `A` IME badge beside
/// the focused text caret (converting CG top-left coordinates to Cocoa bottom-left)
/// or beside the mouse pointer as a fallback, clamped inside visible screen bounds.
enum CursorIndicatorGeometry {
    static let panelSize = CGSize(width: 34, height: 24)

    static func panelOrigin(
        caretCGFrame: CGRect?,
        mouseCocoaLocation: CGPoint,
        panelSize: CGSize = CursorIndicatorGeometry.panelSize,
        primaryScreenMaxY: CGFloat,
        visibleFrames: [CGRect]
    ) -> CGPoint {
        let rawOrigin: CGPoint
        if let cg = caretCGFrame,
           cg.origin.x.isFinite, cg.origin.y.isFinite,
           cg.width.isFinite, cg.height.isFinite,
           (cg.width > 0 || cg.height > 0) {
            // Convert CoreGraphics top-left origin into Cocoa bottom-left origin.
            let cocoaY = primaryScreenMaxY - cg.origin.y + 6
            let cocoaX = cg.origin.x + max(cg.width, 2) + 6
            rawOrigin = CGPoint(x: cocoaX, y: cocoaY)
        } else {
            rawOrigin = CGPoint(x: mouseCocoaLocation.x + 14, y: mouseCocoaLocation.y + 18)
        }

        let probePoint = CGPoint(x: rawOrigin.x, y: rawOrigin.y)
        let targetScreen = visibleFrames.first(where: { $0.contains(probePoint) })
            ?? visibleFrames.first(where: { $0.contains(mouseCocoaLocation) })
            ?? visibleFrames.first
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let margin: CGFloat = 6
        let minX = targetScreen.minX + margin
        let maxX = max(minX, targetScreen.maxX - panelSize.width - margin)
        let minY = targetScreen.minY + margin
        let maxY = max(minY, targetScreen.maxY - panelSize.height - margin)

        return CGPoint(
            x: min(max(rawOrigin.x, minX), maxX),
            y: min(max(rawOrigin.y, minY), maxY)
        )
    }
}

/// Non-activating translucent `가` / `A` floating badge shown briefly beside the
/// active text caret (or pointer) whenever the local IME switches language.
final class CursorIMEIndicatorController {
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?
    private let axQueue = DispatchQueue(label: "com.wmyung.macsuite.tailime.cursor-indicator.ax", qos: .userInteractive)
    private var requestGeneration: UInt64 = 0

    func show(language: InputLanguage) {
        guard language == .korean || language == .english else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.requestGeneration &+= 1
            let gen = self.requestGeneration
            let mouse = NSEvent.mouseLocation
            let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 900
            let visibleFrames = NSScreen.screens.map(\.visibleFrame)

            if AXIsProcessTrusted() {
                self.axQueue.async { [weak self] in
                    let caretRect = Self.queryFocusedCaretCGRect()
                    DispatchQueue.main.async {
                        guard let self, self.requestGeneration == gen else { return }
                        let origin = CursorIndicatorGeometry.panelOrigin(
                            caretCGFrame: caretRect,
                            mouseCocoaLocation: mouse,
                            primaryScreenMaxY: primaryMaxY,
                            visibleFrames: visibleFrames
                        )
                        self.presentBadge(language: language, origin: origin)
                    }
                }
            } else {
                let origin = CursorIndicatorGeometry.panelOrigin(
                    caretCGFrame: nil,
                    mouseCocoaLocation: mouse,
                    primaryScreenMaxY: primaryMaxY,
                    visibleFrames: visibleFrames
                )
                self.presentBadge(language: language, origin: origin)
            }
        }
    }

    func hide() {
        DispatchQueue.main.async { [weak self] in
            self?.requestGeneration &+= 1
            self?.hideWorkItem?.cancel()
            self?.hideWorkItem = nil
            self?.panel?.orderOut(nil)
        }
    }

    private func presentBadge(language: InputLanguage, origin: CGPoint) {
        hideWorkItem?.cancel()
        let size = CursorIndicatorGeometry.panelSize
        let frame = NSRect(origin: origin, size: size)

        let p: NSPanel
        if let existing = panel {
            p = existing
            p.setFrame(frame, display: true)
        } else {
            p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel = p
        }

        p.contentView = NSHostingView(rootView: CursorIMEBadgeView(language: language))
        p.alphaValue = 1.0
        p.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                if self?.panel?.alphaValue == 0.0 {
                    self?.panel?.orderOut(nil)
                }
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    /// Queries the focused text element's caret bounding rect in CoreGraphics screen space.
    private static func queryFocusedCaretCGRect() -> CGRect? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.08)

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let rawFocused = focusedRef,
              CFGetTypeID(rawFocused) == AXUIElementGetTypeID() else {
            return nil
        }
        let focused = rawFocused as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, 0.08)

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeVal = rangeRef,
              CFGetTypeID(rangeVal) == AXValueGetTypeID() else {
            return nil
        }

        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            focused,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeVal,
            &boundsRef
        ) == .success,
              let boundsVal = boundsRef,
              CFGetTypeID(boundsVal) == AXValueGetTypeID() else {
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(boundsVal as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }
}

private struct CursorIMEBadgeView: View {
    let language: InputLanguage

    var body: some View {
        let isKo = (language == .korean)
        Text(isKo ? "가" : "A")
            .font(.system(size: 12.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: CursorIndicatorGeometry.panelSize.width,
                   height: CursorIndicatorGeometry.panelSize.height)
            .background(
                Capsule(style: .continuous)
                    .fill(isKo ? Color.accentColor.opacity(0.92) : Color(white: 0.22).opacity(0.90))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
            )
    }
}
