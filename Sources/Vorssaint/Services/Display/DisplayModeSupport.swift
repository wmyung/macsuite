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

/// Persisted recently confirmed display resolution promoted as a quick favorite at the top of
/// resolution switchers (Settings picker, virtual display presets, and Menu Panel quick menu).
struct DisplayModeRecentFavorite: Codable, Equatable, Hashable, Identifiable {
    let logicalWidth: Int
    let logicalHeight: Int
    let isHiDPI: Bool

    var resolutionKey: String {
        "\(logicalWidth)x\(logicalHeight):\(isHiDPI ? "hidpi" : "std")"
    }

    var id: String { resolutionKey }

    var resolutionLabel: String {
        "\(logicalWidth) × \(logicalHeight)"
    }

    var isValid: Bool {
        (800...7680).contains(logicalWidth) && (500...4320).contains(logicalHeight)
    }

    init(logicalWidth: Int, logicalHeight: Int, isHiDPI: Bool) {
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.isHiDPI = isHiDPI
    }

    init(descriptor: DisplayModeDescriptor) {
        self.logicalWidth = descriptor.logicalWidth
        self.logicalHeight = descriptor.logicalHeight
        self.isHiDPI = descriptor.isHiDPI
    }
}

/// Pure, hardware-independent MRU storage and partitioning helpers for per-display recent resolution favorites.
enum DisplayModeRecentFavoritesStore {
    static let maxFavoritesPerDisplay = 6
    static let maxStoredDisplayBuckets = 32
    static let virtualDisplayBucketKey = "__virtual_display__"

    /// Records `favorite` as the most recently selected resolution for `bucketKey`, deduplicating
    /// by `resolutionKey` and capping both per-display count and total stored monitor buckets.
    static func record(
        _ favorite: DisplayModeRecentFavorite,
        for bucketKey: String,
        in map: [String: [DisplayModeRecentFavorite]]
    ) -> [String: [DisplayModeRecentFavorite]] {
        let trimmedKey = bucketKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty, favorite.isValid else { return map }

        var next = map
        var bucket = (next[trimmedKey] ?? []).filter { $0.isValid && $0.resolutionKey != favorite.resolutionKey }
        bucket.insert(favorite, at: 0)
        if bucket.count > maxFavoritesPerDisplay {
            bucket = Array(bucket.prefix(maxFavoritesPerDisplay))
        }
        next[trimmedKey] = bucket

        if next.count > maxStoredDisplayBuckets {
            let overflow = next.count - maxStoredDisplayBuckets
            let removableKeys = next.keys
                .filter { $0 != trimmedKey && $0 != virtualDisplayBucketKey }
                .sorted()
            for key in removableKeys.prefix(overflow) {
                next.removeValue(forKey: key)
            }
        }
        return next
    }

    static func remove(
        resolutionKey: String,
        for bucketKey: String,
        in map: [String: [DisplayModeRecentFavorite]]
    ) -> [String: [DisplayModeRecentFavorite]] {
        var next = map
        guard var bucket = next[bucketKey] else { return next }
        bucket.removeAll { $0.resolutionKey == resolutionKey }
        if bucket.isEmpty {
            next.removeValue(forKey: bucketKey)
        } else {
            next[bucketKey] = bucket
        }
        return next
    }

    /// Partitions live selectable resolution `choices` into `(favorites, others)` where `favorites`
    /// strictly follows MRU order from `recentFavorites` and `others` preserves the original catalog order.
    /// The two arrays are guaranteed disjoint and their union equals `choices`.
    static func partitionChoices(
        _ choices: [DisplayModeDescriptor],
        recentFavorites: [DisplayModeRecentFavorite]
    ) -> (favorites: [DisplayModeDescriptor], others: [DisplayModeDescriptor]) {
        guard !choices.isEmpty, !recentFavorites.isEmpty else {
            return ([], choices)
        }
        var byKey: [String: DisplayModeDescriptor] = [:]
        for mode in choices where byKey[mode.resolutionKey] == nil {
            byKey[mode.resolutionKey] = mode
        }
        var favorites: [DisplayModeDescriptor] = []
        var usedKeys = Set<String>()
        for fav in recentFavorites {
            guard fav.isValid,
                  usedKeys.insert(fav.resolutionKey).inserted,
                  let live = byKey[fav.resolutionKey] else {
                continue
            }
            favorites.append(live)
        }
        let others = choices.filter { !usedKeys.contains($0.resolutionKey) }
        return (favorites, others)
    }

    static func encode(_ map: [String: [DisplayModeRecentFavorite]]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(map),
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text
    }

    static func decode(_ raw: String?) -> [String: [DisplayModeRecentFavorite]] {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: [DisplayModeRecentFavorite]].self, from: data) else {
            return [:]
        }
        var sanitized: [String: [DisplayModeRecentFavorite]] = [:]
        // Process deterministically with `virtualDisplayBucketKey` first so the reserved virtual
        // display bucket can never be dropped when trimming oversized persisted maps.
        let orderedKeys = decoded.keys.sorted { lhs, rhs in
            let lVirt = (lhs.trimmingCharacters(in: .whitespacesAndNewlines) == virtualDisplayBucketKey)
            let rVirt = (rhs.trimmingCharacters(in: .whitespacesAndNewlines) == virtualDisplayBucketKey)
            if lVirt != rVirt { return lVirt && !rVirt }
            return lhs < rhs
        }
        for rawKey in orderedKeys {
            guard let list = decoded[rawKey] else { continue }
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, sanitized[key] == nil else { continue }
            var seen = Set<String>()
            var cleanList: [DisplayModeRecentFavorite] = []
            for item in list where item.isValid {
                if seen.insert(item.resolutionKey).inserted {
                    cleanList.append(item)
                    if cleanList.count >= maxFavoritesPerDisplay { break }
                }
            }
            if !cleanList.isEmpty {
                sanitized[key] = cleanList
            }
            if sanitized.count >= maxStoredDisplayBuckets { break }
        }
        return sanitized
    }
}
