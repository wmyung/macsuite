// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

// Generates original MacSuite brand artwork (independent of Vorssaint trademarks):
// - Resources/Brand/AppIcon-Default.png (1024x1024 macOS app icon)
// - Resources/Brand/logo.png (high-res monochrome template mark for menu bar & BrandMark)
import AppKit

let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let projectDir = scriptDir.deletingLastPathComponent()
let brandDir = projectDir.appendingPathComponent("Resources/Brand", isDirectory: true)
try FileManager.default.createDirectory(at: brandDir, withIntermediateDirectories: true)

func bitmapCanvas(_ px: Int, _ py: Int) -> NSBitmapImageRep {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: py,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fputs("failed to allocate bitmap canvas\n", stderr)
        exit(1)
    }
    rep.size = NSSize(width: px, height: py)
    return rep
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawMacSuiteAppIcon() -> Data {
    let size = 1024
    let rep = bitmapCanvas(size, size)
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext

    // Standard macOS icon grid squircle (824x824 centered in 1024x1024)
    let inset: CGFloat = 100
    let bodyRect = CGRect(x: inset, y: inset, width: CGFloat(size) - inset * 2, height: CGFloat(size) - inset * 2)
    let cornerRadius: CGFloat = 186
    let bodyPath = roundedRectPath(bodyRect, radius: cornerRadius)

    // Soft outer drop shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    cg.addPath(bodyPath)
    cg.setFillColor(NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.25, alpha: 1).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Gradient background clipped to squircle
    cg.saveGState()
    cg.addPath(bodyPath)
    cg.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.12, green: 0.18, blue: 0.36, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.32, blue: 0.48, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.48, blue: 0.56, alpha: 1).cgColor,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: bodyRect.minX, y: bodyRect.maxY),
            end: CGPoint(x: bodyRect.maxX, y: bodyRect.minY),
            options: []
        )
    }

    // Subtle top-left ambient glow
    let glowColors = [
        NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.96, alpha: 0.26).cgColor,
        NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.96, alpha: 0.0).cgColor,
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: bodyRect.minX + 220, y: bodyRect.maxY - 180),
            startRadius: 0,
            endCenter: CGPoint(x: bodyRect.minX + 260, y: bodyRect.maxY - 220),
            endRadius: 560,
            options: [.drawsBeforeStartLocation]
        )
    }

    // Crisp inner glass bezel
    cg.addPath(roundedRectPath(bodyRect.insetBy(dx: 5, dy: 5), radius: cornerRadius - 4))
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    cg.setLineWidth(8)
    cg.strokePath()
    cg.restoreGState()

    // Geometric 4-module bento emblem (MacSuite modular toolkit identity)
    // Coordinates in bottom-up CG space inside bodyRect (100..924)
    let tileSize: CGFloat = 204
    let gap: CGFloat = 44
    let gridWidth = tileSize * 2 + gap
    let startX = (CGFloat(size) - gridWidth) / 2
    let startY = (CGFloat(size) - gridWidth) / 2
    let tileRadius: CGFloat = 54

    let topLeft = CGRect(x: startX, y: startY + tileSize + gap, width: tileSize, height: tileSize)
    let topRight = CGRect(x: startX + tileSize + gap, y: startY + tileSize + gap, width: tileSize, height: tileSize)
    let bottomLeft = CGRect(x: startX, y: startY, width: tileSize, height: tileSize)
    let bottomRight = CGRect(x: startX + tileSize + gap, y: startY, width: tileSize, height: tileSize)

    // Subtle shadow behind emblem tiles
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: NSColor.black.withAlphaComponent(0.28).cgColor)

    // Top-left: solid luminous white module (Menu Bar / Core)
    cg.addPath(roundedRectPath(topLeft, radius: tileRadius))
    cg.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
    cg.fillPath()

    // Top-right: cyan-mint accent module (Active / Smart Switch)
    let accentPath = roundedRectPath(topRight, radius: tileRadius)
    cg.saveGState()
    cg.addPath(accentPath)
    cg.clip()
    let accentColors = [
        NSColor(calibratedRed: 0.45, green: 0.94, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.22, green: 0.78, blue: 0.92, alpha: 1.0).cgColor,
    ] as CFArray
    if let accentGrad = CGGradient(colorsSpace: colorSpace, colors: accentColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            accentGrad,
            start: CGPoint(x: topRight.minX, y: topRight.maxY),
            end: CGPoint(x: topRight.maxX, y: topRight.minY),
            options: []
        )
    }
    cg.restoreGState()

    // Bottom-left: frosted translucent module (Modular opt-in)
    cg.addPath(roundedRectPath(bottomLeft, radius: tileRadius))
    cg.setFillColor(NSColor.white.withAlphaComponent(0.76).cgColor)
    cg.fillPath()

    // Bottom-right: outlined ring tile with center dot (Precision control)
    cg.addPath(roundedRectPath(bottomRight, radius: tileRadius))
    cg.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Subtle inner cutout inside bottom-right tile for distinct silhouette
    let innerCut = bottomRight.insetBy(dx: 54, dy: 54)
    cg.addPath(roundedRectPath(innerCut, radius: 26))
    cg.setFillColor(NSColor(calibratedRed: 0.08, green: 0.34, blue: 0.46, alpha: 1.0).cgColor)
    cg.fillPath()

    // Crisp horizontal menu-bar stripe cue inside top-left tile
    let barRect = CGRect(x: topLeft.minX + 38, y: topLeft.maxY - 68, width: topLeft.width - 76, height: 24)
    cg.addPath(roundedRectPath(barRect, radius: 12))
    cg.setFillColor(NSColor(calibratedRed: 0.11, green: 0.24, blue: 0.42, alpha: 0.9).cgColor)
    cg.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    return data
}

func drawMacSuiteLogoMark() -> Data {
    // 512x512 crisp black monochrome mark on transparent canvas (tinted by macOS menu bar & UI)
    let size = 512
    let rep = bitmapCanvas(size, size)
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext

    let tile: CGFloat = 176
    let gap: CGFloat = 48
    let total = tile * 2 + gap
    let start = (CGFloat(size) - total) / 2
    let radius: CGFloat = 48

    let topLeft = CGRect(x: start, y: start + tile + gap, width: tile, height: tile)
    let topRight = CGRect(x: start + tile + gap, y: start + tile + gap, width: tile, height: tile)
    let bottomLeft = CGRect(x: start, y: start, width: tile, height: tile)
    let bottomRight = CGRect(x: start + tile + gap, y: start, width: tile, height: tile)

    cg.setFillColor(NSColor.black.cgColor)
    cg.addPath(roundedRectPath(topLeft, radius: radius))
    cg.fillPath()

    // Top-right circular node (breaks symmetry cleanly at 16pt menu bar size)
    cg.addEllipse(in: topRight)
    cg.fillPath()

    cg.addPath(roundedRectPath(bottomLeft, radius: radius))
    cg.fillPath()

    // Bottom-right hollow rounded square
    let ringStroke: CGFloat = 34
    cg.addPath(roundedRectPath(bottomRight.insetBy(dx: ringStroke / 2, dy: ringStroke / 2), radius: radius - 10))
    cg.setStrokeColor(NSColor.black.cgColor)
    cg.setLineWidth(ringStroke)
    cg.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    return data
}

try drawMacSuiteAppIcon().write(to: brandDir.appendingPathComponent("AppIcon-Default.png"))
try drawMacSuiteLogoMark().write(to: brandDir.appendingPathComponent("logo.png"))
print("Generated MacSuite brand assets in \(brandDir.path)")
