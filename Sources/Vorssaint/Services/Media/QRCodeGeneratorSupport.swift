// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import CoreImage
import Foundation

enum QRCodeErrorCorrection: String, CaseIterable, Identifiable, Codable {
    case low = "L"
    case medium = "M"
    case quartile = "Q"
    case high = "H"

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> QRCodeErrorCorrection {
        guard let raw, let val = QRCodeErrorCorrection(rawValue: raw.uppercased()) else { return .medium }
        return val
    }

    func label(korean: Bool) -> String {
        switch self {
        case .low: return korean ? "낮음 (L · 7%)" : "Low (L · 7%)"
        case .medium: return korean ? "보통 (M · 15%)" : "Medium (M · 15%)"
        case .quartile: return korean ? "높음 (Q · 25%)" : "Quartile (Q · 25%)"
        case .high: return korean ? "최대 (H · 30%)" : "High (H · 30%)"
        }
    }
}

struct QRCodeRecentEntry: Codable, Equatable, Identifiable {
    let id: UUID
    let payload: String
    let label: String
    let createdAt: Date

    init(id: UUID = UUID(), payload: String, label: String = "", createdAt: Date = Date()) {
        self.id = id
        self.payload = payload
        self.label = label
        self.createdAt = createdAt
    }
}

/// Pure, 100% offline CoreImage QR Code generator (zero network requests, zero external binaries).
enum QRCodeGeneratorSupport {
    /// Maximum QR version 40 byte capacity (L level) is 2,953 UTF-8 bytes.
    static let maxPayloadUTF8Bytes = 2_953
    static let exportSizes: [Int] = [512, 1024, 2048]

    /// Normalizes a pasted string (trims whitespace, enforces QR capacity cap).
    static func normalizedPayload(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxPayloadUTF8Bytes else { return nil }
        return trimmed
    }

    /// Returns true if the clipboard/text looks like an HTTP(S) URL for convenient auto-fill.
    static func looksLikeURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }

    /// Renders a crisp, pixel-aligned QR code `CGImage` with clean white quiet-zone padding
    /// and optional bottom caption text.
    static func renderCGImage(payload: String,
                              correctionLevel: QRCodeErrorCorrection = .medium,
                              pixelSize: Int = 1024,
                              caption: String? = nil) -> CGImage? {
        guard let clean = normalizedPayload(payload),
              let data = clean.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue(correctionLevel.rawValue, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let targetDim = max(128, min(4096, pixelSize))
        let extent = output.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        guard let rawQR = ciContext.createCGImage(output, from: extent) else { return nil }

        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let quietZone = max(16, targetDim / 14)
        let qrBox = targetDim - quietZone * 2
        let captionBand = cleanCaption.isEmpty ? 0 : max(44, targetDim / 11)
        let totalHeight = targetDim + captionBand

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetDim,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // Crisp white background
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: targetDim, height: totalHeight))

        // Nearest-neighbor scaling so QR modules stay razor-sharp with zero blur
        ctx.interpolationQuality = .none
        let qrRect = CGRect(x: quietZone, y: quietZone + captionBand, width: qrBox, height: qrBox)
        ctx.draw(rawQR, in: qrRect)

        // Optional clean caption centered below the QR code
        if !cleanCaption.isEmpty {
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            let fontSize = CGFloat(max(16, targetDim / 28))
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: NSColor.black,
                .paragraphStyle: style,
            ]
            let textRect = CGRect(
                x: CGFloat(quietZone),
                y: CGFloat(quietZone / 2),
                width: CGFloat(targetDim - quietZone * 2),
                height: CGFloat(captionBand)
            )
            NSString(string: cleanCaption).draw(in: textRect, withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
        }

        return ctx.makeImage()
    }

    static func renderNSImage(payload: String,
                              correctionLevel: QRCodeErrorCorrection = .medium,
                              pixelSize: Int = 1024,
                              caption: String? = nil) -> NSImage? {
        guard let cg = renderCGImage(
            payload: payload,
            correctionLevel: correctionLevel,
            pixelSize: pixelSize,
            caption: caption
        ) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func pngData(payload: String,
                        correctionLevel: QRCodeErrorCorrection = .medium,
                        pixelSize: Int = 1024,
                        caption: String? = nil) -> Data? {
        guard let cg = renderCGImage(
            payload: payload,
            correctionLevel: correctionLevel,
            pixelSize: pixelSize,
            caption: caption
        ) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }
}
