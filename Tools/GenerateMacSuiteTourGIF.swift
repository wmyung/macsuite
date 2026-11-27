// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

// Generates a lightweight, clean-room animated GIF demonstrating MacSuite's
// modular Dynamic Island pill for UpdateHighlightsView (zero upstream artwork).
// Usage: swift Tools/GenerateMacSuiteTourGIF.swift Resources/Gifs/highlights-notch.gif

import AppKit
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/Gifs/highlights-notch.gif"
let width = 451
let height = 400
let frameCount = 24
let frameDelay = 0.08

let outURL = URL(fileURLWithPath: outPath)
try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else {
    fputs("Failed to create GIF destination\n", stderr)
    exit(1)
}

let gifProps: [CFString: Any] = [
    kCGImagePropertyGIFDictionary: [
        kCGImagePropertyGIFLoopCount: 0
    ]
]
CGImageDestinationSetProperties(dest, gifProps as CFDictionary)

func renderFrame(_ idx: Int) -> CGImage? {
    let t = Double(idx) / Double(frameCount)
    let phase = sin(t * 2.0 * .pi)
    let expand = 0.5 + 0.5 * sin((t - 0.15) * 2.0 * .pi)

    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    guard let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // Soft slate-indigo desktop backdrop
    let full = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(colors: [
        NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.19, alpha: 1),
        NSColor(calibratedRed: 0.14, green: 0.17, blue: 0.30, alpha: 1),
    ])?.draw(in: full, angle: -65)

    // Subtle simulated display bezel & menu bar strip at top
    let menuBar = NSRect(x: 24, y: height - 56, width: width - 48, height: 28)
    NSColor(calibratedWhite: 1.0, alpha: 0.08).setFill()
    NSBezierPath(roundedRect: menuBar, xRadius: 8, yRadius: 8).fill()

    // Animated MacSuite Dynamic Island pill expanding below notch
    let pillW = 148.0 + 178.0 * expand
    let pillH = 34.0 + 112.0 * expand
    let pillRect = NSRect(
        x: (Double(width) - pillW) / 2.0,
        y: Double(height) - 28.0 - pillH,
        width: pillW,
        height: pillH
    )
    NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.09, alpha: 0.96).setFill()
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 20, yRadius: 20)
    pillPath.fill()
    NSColor(calibratedRed: 0.45, green: 0.56, blue: 0.98, alpha: 0.35).setStroke()
    pillPath.lineWidth = 1.2
    pillPath.stroke()

    // Animated equalizer bars & status badges inside expanded island
    if expand > 0.25 {
        let alpha = min(1.0, (expand - 0.25) / 0.45)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(alpha)
        ]
        "MacSuite".draw(at: NSPoint(x: pillRect.minX + 20, y: pillRect.maxY - 46), withAttributes: titleAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: alpha)
        ]
        "Modular Utilities · Battery · IME · Menu Bar".draw(
            at: NSPoint(x: pillRect.minX + 20, y: pillRect.maxY - 66),
            withAttributes: subAttrs
        )

        // Live audio-bar visualizer
        for b in 0..<5 {
            let h = 8.0 + 18.0 * abs(sin(t * 2.0 * .pi + Double(b) * 0.9))
            let bar = NSRect(
                x: pillRect.maxX - 58 + Double(b) * 8.0,
                y: pillRect.maxY - 58,
                width: 4.5,
                height: h
            )
            NSColor(calibratedRed: 0.42, green: 0.68, blue: 1.0, alpha: alpha).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
        }

        // Bottom quick-chip strip
        let chips = ["80%", "한/EN", "HiDPI", "BT"]
        let chipW = (pillW - 40 - 18) / 4.0
        for (cIdx, label) in chips.enumerated() {
            let cx = pillRect.minX + 20 + Double(cIdx) * (chipW + 6)
            let chipRect = NSRect(x: cx, y: pillRect.minY + 16, width: chipW, height: 26)
            NSColor(calibratedWhite: 1.0, alpha: 0.11 * alpha).setFill()
            NSBezierPath(roundedRect: chipRect, xRadius: 8, yRadius: 8).fill()
            let cAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92 * alpha)
            ]
            let sz = label.size(withAttributes: cAttrs)
            label.draw(
                at: NSPoint(x: chipRect.midX - sz.width / 2, y: chipRect.midY - sz.height / 2),
                withAttributes: cAttrs
            )
        }
    }

    // Subtle lower caption card
    let cardRect = NSRect(x: 56, y: 58, width: width - 112, height: 74)
    NSColor(calibratedWhite: 1.0, alpha: 0.06).setFill()
    NSBezierPath(roundedRect: cardRect, xRadius: 14, yRadius: 14).fill()
    let glowAlpha = 0.25 + 0.15 * phase
    NSColor(calibratedRed: 0.46, green: 0.56, blue: 0.98, alpha: glowAlpha).setStroke()
    let border = NSBezierPath(roundedRect: cardRect, xRadius: 14, yRadius: 14)
    border.lineWidth = 1.0
    border.stroke()

    let footTitle = "MacSuite"
    let footAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 15, weight: .bold),
        .foregroundColor: NSColor.white
    ]
    let fsz = footTitle.size(withAttributes: footAttrs)
    footTitle.draw(at: NSPoint(x: Double(width) / 2 - fsz.width / 2, y: cardRect.midY + 4), withAttributes: footAttrs)

    let footSub = "All-in-one modular macOS utility"
    let fsAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
        .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 1)
    ]
    let ssz = footSub.size(withAttributes: fsAttrs)
    footSub.draw(at: NSPoint(x: Double(width) / 2 - ssz.width / 2, y: cardRect.midY - 16), withAttributes: fsAttrs)

    cg.flush()
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage
}

let frameProps: [CFString: Any] = [
    kCGImagePropertyGIFDictionary: [
        kCGImagePropertyGIFDelayTime: frameDelay,
        kCGImagePropertyGIFUnclampedDelayTime: frameDelay
    ]
]

for i in 0..<frameCount {
    guard let img = renderFrame(i) else { exit(1) }
    CGImageDestinationAddImage(dest, img, frameProps as CFDictionary)
}

guard CGImageDestinationFinalize(dest) else {
    fputs("Failed to finalize GIF\n", stderr)
    exit(1)
}
print("Generated clean-room MacSuite tour GIF at \(outPath)")
