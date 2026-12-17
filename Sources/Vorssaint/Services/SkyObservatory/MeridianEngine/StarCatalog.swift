// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import simd

public struct StarEntry: Codable, Sendable, Identifiable, Hashable {
    public let hip: Int
    public let ra: Double       // degrees, ICRS J2000
    public let dec: Double      // degrees, ICRS J2000
    public let mag: Double      // Johnson V magnitude
    public let bv: Double       // B-V color index
    public let ly: Double?      // distance in light-years
    public let pmRa: Double?    // mas/yr
    public let pmDec: Double?   // mas/yr
    public let sp: String?      // spectral type
    public let en: String?      // IAU WGSN English proper name
    public let ko: String?      // Korean common name
    public let bayer: String?   // Greek letter
    public let con: String?     // 3-letter IAU constellation

    public var id: Int { hip }

    public var displayNameEn: String {
        if let en, !en.isEmpty { return en }
        if let bayer, !bayer.isEmpty, let con, !con.isEmpty { return "\(bayer) \(con)" }
        return "HIP \(hip)"
    }

    public var displayNameKo: String {
        if let ko, !ko.isEmpty { return ko }
        return displayNameEn
    }

    public var bayerCode: String {
        if let bayer, !bayer.isEmpty, let con, !con.isEmpty {
            return "\(bayer) \(con)"
        }
        return "HIP \(hip)"
    }

    public var spectralRGB: SIMD3<Float> {
        StarColor.rgb(bv: bv)
    }
}

public struct ConstellationEntry: Codable, Sendable, Identifiable, Hashable {
    public let id: String       // 3-letter IAU code
    public let en: String
    public let ko: String
    public let ra: Double
    public let dec: Double
    public let edges: [[Int]]   // Clean-room HIP pairs
}

public struct AsterismEntry: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let ko: String
    public let en: String
    public let edges: [[Int]]
}

public struct ConstellationBundle: Codable, Sendable {
    public let constellations: [ConstellationEntry]
    public let asterisms: [AsterismEntry]
}

public struct DSOEntry: Codable, Sendable, Identifiable, Hashable {
    public let id: String       // e.g. M31, NGC 3372
    public let en: String
    public let ko: String
    public let ra: Double
    public let dec: Double
    public let mag: Double
    public let type: String     // galaxy | nebula | cluster
    public let ly: Double?
    public let alt: String?

    public var glyph: String {
        switch type {
        case "galaxy": return "◎"
        case "cluster": return "◇"
        default: return "✦"
        }
    }
}

public struct CityEntry: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let en: String
    public let ko: String
    public let country: String
    public let lat: Double
    public let lon: Double
    public let elev: Double
}

public struct GalleryItem: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let titleEn: String
    public let titleKo: String
    public let catalogID: String
    public let constellation: String
    public let distanceLy: Double
    public let telescope: String
    public let credit: String
    public let license: String
    public let imageURL: String
    public let sourceURL: String
    public let ra: Double
    public let dec: Double
}

/// Ballesteros (2012) blackbody B-V color index to sRGB star tint.
public enum StarColor {
    public static func kelvin(bv: Double) -> Double {
        let clamped = max(-0.4, min(2.0, bv))
        let t = 4600.0 * (1.0 / (0.92 * clamped + 1.7) + 1.0 / (0.92 * clamped + 0.62))
        return max(1800.0, min(40000.0, t))
    }

    public static func rgb(bv: Double) -> SIMD3<Float> {
        let temp = kelvin(bv: bv) / 100.0
        let r: Double
        let g: Double
        let b: Double

        if temp <= 66.0 {
            r = 255.0
            g = 99.4708025861 * log(max(1.0, temp)) - 161.1195681661
            if temp <= 19.0 {
                b = 0.0
            } else {
                b = 138.5177312231 * log(temp - 10.0) - 305.0447927307
            }
        } else {
            r = 329.698727446 * pow(temp - 60.0, -0.1332047592)
            g = 288.1221695283 * pow(temp - 60.0, -0.0755148492)
            b = 255.0
        }

        // Slightly desaturate toward white so astronomical stars look luminous rather than neon
        let rn = max(0.0, min(1.0, r / 255.0))
        let gn = max(0.0, min(1.0, g / 255.0))
        let bn = max(0.0, min(1.0, b / 255.0))
        let mixW = 0.22
        return SIMD3<Float>(
            Float(rn * (1.0 - mixW) + mixW),
            Float(gn * (1.0 - mixW) + mixW),
            Float(bn * (1.0 - mixW) + mixW)
        )
    }
}

public enum CelestialSearchResult: Identifiable, Sendable, Hashable {
    case star(StarEntry)
    case constellation(ConstellationEntry)
    case dso(DSOEntry)
    case planet(PlanetID)

    public var id: String {
        switch self {
        case .star(let s): return "star:\(s.hip)"
        case .constellation(let c): return "con:\(c.id)"
        case .dso(let d): return "dso:\(d.id)"
        case .planet(let p): return "planet:\(p.rawValue)"
        }
    }

    public var titleEn: String {
        switch self {
        case .star(let s): return s.displayNameEn
        case .constellation(let c): return c.en
        case .dso(let d): return "\(d.id) · \(d.en)"
        case .planet(let p): return p.nameEn
        }
    }

    public var titleKo: String {
        switch self {
        case .star(let s): return s.displayNameKo
        case .constellation(let c): return c.ko
        case .dso(let d): return "\(d.id) · \(d.ko)"
        case .planet(let p): return p.nameKo
        }
    }
}

public final class CatalogRepository: Sendable {
    public static let shared = CatalogRepository()

    public let stars: [StarEntry]
    public let starByHIP: [Int: StarEntry]
    public let constellations: [ConstellationEntry]
    public let asterisms: [AsterismEntry]
    public let dsos: [DSOEntry]
    public let cities: [CityEntry]
    public let gallery: [GalleryItem]

    private init() {
        let loadedStars: [StarEntry] = Self.loadJSON("Data/stars") ?? []
        self.stars = loadedStars
        var map: [Int: StarEntry] = [:]
        map.reserveCapacity(loadedStars.count)
        for s in loadedStars {
            map[s.hip] = s
        }
        self.starByHIP = map

        let conBundle: ConstellationBundle = Self.loadJSON("Data/constellations") ?? ConstellationBundle(constellations: [], asterisms: [])
        self.constellations = conBundle.constellations
        self.asterisms = conBundle.asterisms
        self.dsos = Self.loadJSON("Data/dso") ?? []
        self.cities = Self.loadJSON("Data/cities") ?? [
            CityEntry(id: "seoul", en: "Seoul", ko: "서울", country: "KR", lat: 37.5665, lon: 126.9780, elev: 38)
        ]
        self.gallery = Self.loadJSON("Data/gallery") ?? []
    }

    private static func locateBundledResourcesRoot() -> URL? {
        let fm = FileManager.default
        let bundleName = "MeridianSky_MeridianCore.bundle"

        var candidates: [URL] = []
        // 0. MacSuite bundled MeridianSky directory (app bundle + repo CWD fallback)
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("MeridianSky", isDirectory: true))
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent("Resources/MeridianSky", isDirectory: true)
        )
        // 1. Standard macOS .app / .saver bundle Resources directory (App Store & codesign compliant)
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent(bundleName).appendingPathComponent("Contents/Resources/BundledResources"))
            candidates.append(res.appendingPathComponent(bundleName).appendingPathComponent("BundledResources"))
            candidates.append(res.appendingPathComponent("BundledResources"))
        }
        // 2. Framework / ScreenSaver bundle containing MeridianCore
        let classBundle = Bundle(for: CatalogRepository.self)
        if let res = classBundle.resourceURL {
            candidates.append(res.appendingPathComponent(bundleName).appendingPathComponent("Contents/Resources/BundledResources"))
            candidates.append(res.appendingPathComponent(bundleName).appendingPathComponent("BundledResources"))
            candidates.append(res.appendingPathComponent("BundledResources"))
        }
        // 3. SwiftPM CLI executable sibling directory (.build/debug or .build/release)
        let execSibling = classBundle.bundleURL.appendingPathComponent(bundleName)
        candidates.append(execSibling.appendingPathComponent("Contents/Resources/BundledResources"))
        candidates.append(execSibling.appendingPathComponent("BundledResources"))

        let parentSibling = classBundle.bundleURL.deletingLastPathComponent().appendingPathComponent(bundleName)
        candidates.append(parentSibling.appendingPathComponent("Contents/Resources/BundledResources"))
        candidates.append(parentSibling.appendingPathComponent("BundledResources"))

        for dir in candidates {
            if fm.fileExists(atPath: dir.appendingPathComponent("Data/stars.json").path) {
                return dir
            }
        }
        return nil
    }

    public static func resourceURL(_ relativePath: String, ext: String? = nil) -> URL? {
        guard let base = locateBundledResourcesRoot() else { return nil }
        let candidate: URL
        if let ext {
            candidate = base.appendingPathComponent(relativePath).appendingPathExtension(ext)
        } else {
            candidate = base.appendingPathComponent(relativePath)
        }
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private static func loadJSON<T: Decodable>(_ relativeWithoutExt: String) -> T? {
        guard let url = resourceURL(relativeWithoutExt, ext: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func search(query: String, limit: Int = 24) -> [CelestialSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        var results: [CelestialSearchResult] = []

        for p in PlanetID.allCases {
            if p.nameEn.lowercased().contains(q) || p.nameKo.lowercased().contains(q) {
                results.append(.planet(p))
            }
        }
        for c in constellations where results.count < limit {
            if c.en.lowercased().contains(q) || c.ko.lowercased().contains(q) || c.id.lowercased() == q {
                results.append(.constellation(c))
            }
        }
        for d in dsos where results.count < limit {
            if d.id.lowercased().contains(q) || d.en.lowercased().contains(q) || d.ko.lowercased().contains(q) || (d.alt?.lowercased().contains(q) ?? false) {
                results.append(.dso(d))
            }
        }
        for s in stars where results.count < limit {
            let matchesName = (s.en?.lowercased().contains(q) ?? false)
                || (s.ko?.lowercased().contains(q) ?? false)
                || s.bayerCode.lowercased().contains(q)
                || "hip \(s.hip)".contains(q)
            if matchesName {
                results.append(.star(s))
            }
        }
        return Array(results.prefix(limit))
    }
}
