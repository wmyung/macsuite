// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

/// Pure, hardware-independent descriptor of a selectable CoreGraphics display mode.
struct DisplayModeDescriptor: Identifiable, Equatable, Hashable {
    let logicalWidth: Int
    let logicalHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRateHz: Double
    let isNative: Bool
    let ioModeID: Int32

    var isHiDPI: Bool {
        pixelWidth > logicalWidth && pixelHeight > logicalHeight
    }

    var roundedHz: Int {
        refreshRateHz > 0.5 ? Int(refreshRateHz.rounded()) : 60
    }

    var resolutionKey: String {
        "\(logicalWidth)x\(logicalHeight):\(isHiDPI ? "hidpi" : "std")"
    }

    var id: String {
        "\(logicalWidth)x\(logicalHeight)@\(roundedHz):\(isHiDPI ? "2x" : "1x")"
    }

    var resolutionLabel: String {
        "\(logicalWidth) × \(logicalHeight)"
    }

    var shortSummary: String {
        let scale = isHiDPI ? "HiDPI" : "1x"
        return "\(logicalWidth)×\(logicalHeight) \(scale) · \(roundedHz)Hz"
    }
}

/// Pure filtering, deduplication, and refresh-rate selection logic for DisplayMode.
enum DisplayModeCatalog {
    static let revertTimeoutSeconds = 15

    /// Deduplicates raw CoreGraphics modes by `(logicalWidth, logicalHeight, isHiDPI, roundedHz)`,
    /// preferring native modes and higher pixel counts, and sorts largest-first.
    static func deduplicateAndSort(_ raw: [DisplayModeDescriptor], includeStandard: Bool) -> [DisplayModeDescriptor] {
        var bestByID: [String: DisplayModeDescriptor] = [:]
        for mode in raw {
            // Allow super-ultrawide & compact macOS scaled heights (e.g. 2048x576, 1920x540, 960x540, 840x525)
            // while still excluding legacy tiny modes like 640x480.
            guard mode.logicalWidth >= 800, mode.logicalHeight >= 500 else { continue }
            if !includeStandard && !mode.isHiDPI { continue }
            if let existing = bestByID[mode.id] {
                if mode.isNative && !existing.isNative {
                    bestByID[mode.id] = mode
                } else if mode.pixelWidth > existing.pixelWidth {
                    bestByID[mode.id] = mode
                }
            } else {
                bestByID[mode.id] = mode
            }
        }
        return bestByID.values.sorted { lhs, rhs in
            if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI && !rhs.isHiDPI }
            if lhs.logicalWidth != rhs.logicalWidth { return lhs.logicalWidth > rhs.logicalWidth }
            if lhs.logicalHeight != rhs.logicalHeight { return lhs.logicalHeight > rhs.logicalHeight }
            return lhs.roundedHz > rhs.roundedHz
        }
    }

    /// Unique `(logicalWidth, logicalHeight, isHiDPI)` choices paired with their best matching mode
    /// for a preferred refresh rate.
    static func distinctResolutionChoices(from modes: [DisplayModeDescriptor],
                                          preferredHz: Int?) -> [DisplayModeDescriptor] {
        var grouped: [String: [DisplayModeDescriptor]] = [:]
        for m in modes {
            grouped[m.resolutionKey, default: []].append(m)
        }
        let chosen: [DisplayModeDescriptor] = grouped.values.compactMap { bucket in
            if let preferredHz,
               let exact = bucket.first(where: { $0.roundedHz == preferredHz }) {
                return exact
            }
            return bucket.max(by: { $0.roundedHz < $1.roundedHz })
        }
        return chosen.sorted { lhs, rhs in
            if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI && !rhs.isHiDPI }
            if lhs.logicalWidth != rhs.logicalWidth { return lhs.logicalWidth > rhs.logicalWidth }
            return lhs.logicalHeight > rhs.logicalHeight
        }
    }

    /// All distinct refresh rates supported at a specific `(logicalWidth, logicalHeight, isHiDPI)`.
    static func refreshRates(for resolutionKey: String, in modes: [DisplayModeDescriptor]) -> [DisplayModeDescriptor] {
        modes
            .filter { $0.resolutionKey == resolutionKey }
            .sorted { $0.roundedHz > $1.roundedHz }
    }
}
