// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum SkyObservatoryViewMode: String, CaseIterable, Codable, Identifiable {
    case ground
    case space
    case earth
    case cycle

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .ground: return "moon.stars.fill"
        case .space: return "sparkles"
        case .earth: return "globe.asia.australia.fill"
        case .cycle: return "arrow.triangle.2.circlepath"
        }
    }

    /// Concrete render mode used for single-frame static snapshots.
    var snapshotMode: SkyObservatoryViewMode {
        self == .cycle ? .earth : self
    }
}

enum SkyObservatoryLandscape: String, CaseIterable, Codable, Identifiable {
    case hills
    case city
    case sea
    case none

    var id: String { rawValue }
}

enum SkyObservatoryLightPollution: String, CaseIterable, Codable, Identifiable {
    case rural
    case suburb
    case city

    var id: String { rawValue }
}

enum SkyObservatoryFPS: Int, CaseIterable, Codable, Identifiable {
    case powerSaver = 15
    case balanced = 24
    case smooth = 30
    case fluid = 60

    var id: Int { rawValue }
}

enum SkyObservatoryIdleTimeout: Int, CaseIterable, Codable, Identifiable {
    case off = 0
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600
    case fifteenMinutes = 900
    case thirtyMinutes = 1800

    var id: Int { rawValue }
}

struct SkyObservatoryLocation: Codable, Equatable, Identifiable {
    let id: String
    var nameKo: String
    var nameEn: String
    var latitude: Double
    var longitude: Double

    func displayName(language: AppLanguage) -> String {
        let primary = language == .ko ? nameKo : nameEn
        let trimmed = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let fallback = (language == .ko ? nameEn : nameKo).trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "Seoul" : fallback
    }

    static func clampedLatitude(_ value: Double) -> Double {
        guard value.isFinite else { return 37.5665 }
        return min(max(value, -90.0), 90.0)
    }

    static func clampedLongitude(_ value: Double) -> Double {
        guard value.isFinite else { return 126.9780 }
        return min(max(value, -180.0), 180.0)
    }

    static func custom(name: String, latitude: Double, longitude: Double) -> SkyObservatoryLocation {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeLat = clampedLatitude(latitude)
        let safeLon = clampedLongitude(longitude)
        let label = trimmed.isEmpty
            ? String(format: "%.2f°, %.2f°", locale: Locale(identifier: "en_US_POSIX"), safeLat, safeLon)
            : String(trimmed.prefix(48))
        return SkyObservatoryLocation(
            id: "custom",
            nameKo: label,
            nameEn: label,
            latitude: safeLat,
            longitude: safeLon
        )
    }

    static let seoul = SkyObservatoryLocation(id: "seoul", nameKo: "서울", nameEn: "Seoul", latitude: 37.5665, longitude: 126.9780)
    static let bundang = SkyObservatoryLocation(id: "bundang", nameKo: "성남 분당", nameEn: "Bundang, Seongnam", latitude: 37.3519, longitude: 127.1237)
    static let busan = SkyObservatoryLocation(id: "busan", nameKo: "부산", nameEn: "Busan", latitude: 35.1796, longitude: 129.0756)
    static let jeju = SkyObservatoryLocation(id: "jeju", nameKo: "제주", nameEn: "Jeju", latitude: 33.4996, longitude: 126.5312)
    static let daejeon = SkyObservatoryLocation(id: "daejeon", nameKo: "대전", nameEn: "Daejeon", latitude: 36.3504, longitude: 127.3845)
    static let daegu = SkyObservatoryLocation(id: "daegu", nameKo: "대구", nameEn: "Daegu", latitude: 35.8714, longitude: 128.6014)
    static let tokyo = SkyObservatoryLocation(id: "tokyo", nameKo: "도쿄", nameEn: "Tokyo", latitude: 35.6762, longitude: 139.6503)
    static let newYork = SkyObservatoryLocation(id: "new_york", nameKo: "뉴욕", nameEn: "New York", latitude: 40.7128, longitude: -74.0060)
    static let london = SkyObservatoryLocation(id: "london", nameKo: "런던", nameEn: "London", latitude: 51.5072, longitude: -0.1276)
    static let paris = SkyObservatoryLocation(id: "paris", nameKo: "파리", nameEn: "Paris", latitude: 48.8566, longitude: 2.3522)
    static let sydney = SkyObservatoryLocation(id: "sydney", nameKo: "시드니", nameEn: "Sydney", latitude: -33.8688, longitude: 151.2093)
    static let reykjavik = SkyObservatoryLocation(id: "reykjavik", nameKo: "레이캬비크", nameEn: "Reykjavik", latitude: 64.1466, longitude: -21.9426)

    static let presets: [SkyObservatoryLocation] = [
        .seoul, .bundang, .busan, .jeju, .daejeon, .daegu,
        .tokyo, .newYork, .london, .paris, .sydney, .reykjavik,
    ]
}

enum SkyObservatorySurface {
    case wallpaper
    case screenSaver
    case preview(SkyObservatoryViewMode)
    case snapshot(SkyObservatoryViewMode)
}

struct SkyObservatoryConfig: Codable, Equatable {
    var wallpaperEnabled: Bool = false
    var wallpaperMode: SkyObservatoryViewMode = .earth
    var wallpaperAllDisplays: Bool = true
    var wallpaperFPS: SkyObservatoryFPS = .balanced
    var wallpaperPauseOnFullscreen: Bool = true
    var wallpaperShowHUD: Bool = false

    var screenSaverEnabled: Bool = false
    var screenSaverMode: SkyObservatoryViewMode = .cycle
    var screenSaverIdleSeconds: Int = SkyObservatoryIdleTimeout.fiveMinutes.rawValue
    var screenSaverFPS: SkyObservatoryFPS = .smooth
    var screenSaverShowHUD: Bool = true

    var location: SkyObservatoryLocation = .seoul
    var landscape: SkyObservatoryLandscape = .hills
    var lightPollution: SkyObservatoryLightPollution = .suburb

    var showConstellations: Bool = true
    var showLabels: Bool = true
    var showMilkyWay: Bool = true
    var showAtmosphere: Bool = true
    var showPlanets: Bool = true
    var showHorizon: Bool = true
    var showObserverMarker: Bool = true
    var autoDrift: Bool = true

    var azimuth: Double = 180.0
    var altitude: Double = 24.0
    var fov: Double = 72.0
    var cycleIntervalSeconds: Int = 180

    func sanitized() -> SkyObservatoryConfig {
        var copy = self
        copy.location.latitude = SkyObservatoryLocation.clampedLatitude(copy.location.latitude)
        copy.location.longitude = SkyObservatoryLocation.clampedLongitude(copy.location.longitude)
        copy.azimuth = copy.azimuth.isFinite
            ? ((copy.azimuth.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
            : 180.0
        copy.altitude = copy.altitude.isFinite ? min(max(copy.altitude, -20.0), 85.0) : 24.0
        copy.fov = copy.fov.isFinite ? min(max(copy.fov, 25.0), 115.0) : 72.0
        copy.cycleIntervalSeconds = min(max(copy.cycleIntervalSeconds, 30), 3600)
        if SkyObservatoryIdleTimeout(rawValue: copy.screenSaverIdleSeconds) == nil {
            copy.screenSaverIdleSeconds = SkyObservatoryIdleTimeout.fiveMinutes.rawValue
        }
        return copy
    }

    func javascriptDictionary(for surface: SkyObservatorySurface, language: AppLanguage) -> [String: Any] {
        let safe = sanitized()
        let mode: SkyObservatoryViewMode
        let fps: Int
        let showHUD: Bool
        let interactive: Bool
        let snapshotMode: Bool

        switch surface {
        case .wallpaper:
            mode = safe.wallpaperMode
            fps = safe.wallpaperFPS.rawValue
            showHUD = safe.wallpaperShowHUD
            interactive = false
            snapshotMode = false
        case .screenSaver:
            mode = safe.screenSaverMode
            fps = safe.screenSaverFPS.rawValue
            showHUD = safe.screenSaverShowHUD
            interactive = false
            snapshotMode = false
        case .preview(let previewMode):
            mode = previewMode
            fps = 30
            showHUD = false
            interactive = true
            snapshotMode = false
        case .snapshot(let snapMode):
            mode = snapMode.snapshotMode
            fps = 30
            showHUD = false
            interactive = false
            snapshotMode = true
        }

        return [
            "mode": mode.rawValue,
            "lang": language == .ko ? "ko" : "en",
            "lat": safe.location.latitude,
            "lon": safe.location.longitude,
            "locationName": safe.location.displayName(language: language),
            "landscape": safe.landscape.rawValue,
            "lightPollution": safe.lightPollution.rawValue,
            "showConstellations": safe.showConstellations,
            "showLabels": safe.showLabels,
            "showMilkyWay": safe.showMilkyWay,
            "showAtmosphere": safe.showAtmosphere,
            "showPlanets": safe.showPlanets,
            "showHorizon": safe.showHorizon,
            "showObserverMarker": safe.showObserverMarker,
            "showHUD": showHUD,
            "autoDrift": safe.autoDrift,
            "interactive": interactive,
            "fps": fps,
            "azimuth": safe.azimuth,
            "altitude": safe.altitude,
            "fov": safe.fov,
            "cycleIntervalSec": safe.cycleIntervalSeconds,
            "snapshotMode": snapshotMode,
        ]
    }

    func javascriptConfigureCall(for surface: SkyObservatorySurface, language: AppLanguage) -> String? {
        let dict = javascriptDictionary(for: surface, language: language)
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        return "window.MACSUITE_SKY && window.MACSUITE_SKY.configure(\(json));"
    }

    static func decode(_ data: Data?) -> SkyObservatoryConfig {
        guard let data,
              let decoded = try? JSONDecoder().decode(SkyObservatoryConfig.self, from: data) else {
            return SkyObservatoryConfig()
        }
        return decoded.sanitized()
    }

    func encode() -> Data? {
        try? JSONEncoder().encode(sanitized())
    }
}

/// Strictly validates and maps offline `macsuite-sky://observatory/...` asset requests
/// inside the bundled `SkyObservatory` directory. Blocks path traversal, hidden files,
/// external hosts, and non-allowlisted extensions.
enum SkyObservatoryAssetResolver {
    static let urlScheme = "macsuite-sky"
    static let urlHost = "observatory"

    static let allowedMimeTypes: [String: String] = [
        "html": "text/html; charset=utf-8",
        "js": "application/javascript; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "png": "image/png",
        "txt": "text/plain; charset=utf-8",
    ]

    struct ResolvedAsset: Equatable {
        let fileURL: URL
        let mimeType: String
    }

    static func isAllowedNavigationURL(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == urlScheme,
              url.host?.lowercased() == urlHost else {
            return false
        }
        return true
    }

    static func entryURL(mode: SkyObservatoryViewMode,
                         language: AppLanguage,
                         showHUD: Bool = false,
                         interactive: Bool = false,
                         snapshot: Bool = false) -> URL {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = urlHost
        components.path = "/observatory.html"
        var items = [
            URLQueryItem(name: "mode", value: mode.rawValue),
            URLQueryItem(name: "lang", value: language == .ko ? "ko" : "en"),
        ]
        if showHUD { items.append(URLQueryItem(name: "hud", value: "1")) }
        if interactive { items.append(URLQueryItem(name: "interactive", value: "1")) }
        if snapshot { items.append(URLQueryItem(name: "snapshot", value: "1")) }
        components.queryItems = items
        return components.url ?? URL(string: "macsuite-sky://observatory/observatory.html")!
    }

    static func resolve(requestURL: URL, rootDirectory: URL) -> ResolvedAsset? {
        guard isAllowedNavigationURL(requestURL) else { return nil }

        let rawPath = requestURL.path
        guard !rawPath.contains("\0"), !rawPath.contains("\\") else { return nil }

        var relative = rawPath
        while relative.hasPrefix("/") {
            relative.removeFirst()
        }
        if relative.isEmpty {
            relative = "observatory.html"
        }

        let segments = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return nil }
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." || seg.hasPrefix(".") {
                return nil
            }
        }

        let ext = URL(fileURLWithPath: relative).pathExtension.lowercased()
        guard let mimeType = allowedMimeTypes[ext] else { return nil }

        let canonicalRoot = rootDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        let candidate = canonicalRoot.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(rootPrefix) else { return nil }

        return ResolvedAsset(fileURL: candidate, mimeType: mimeType)
    }
}

/// Pure, testable activation, dismissal, and power-pause rules for Live Wallpaper & Screen Saver.
enum SkyObservatoryIdlePolicy {
    static let pointerDismissThresholdPoints: CGFloat = 12.0
    static let previewGraceSeconds: TimeInterval = 0.45

    static func desktopWallpaperWindowLevel() -> Int {
        Int(CGWindowLevelForKey(.desktopWindow))
    }

    static func shouldActivateScreenSaver(
        featureAvailable: Bool,
        enabled: Bool,
        idleSeconds: TimeInterval,
        thresholdSeconds: Int,
        isAlreadyActive: Bool,
        isScreenLocked: Bool,
        isDisplayAsleep: Bool,
        isCleaningModeActive: Bool,
        isRecordingActive: Bool
    ) -> Bool {
        guard featureAvailable, enabled, thresholdSeconds > 0 else { return false }
        guard !isAlreadyActive, !isScreenLocked, !isDisplayAsleep else { return false }
        guard !isCleaningModeActive, !isRecordingActive else { return false }
        guard idleSeconds.isFinite, idleSeconds >= TimeInterval(thresholdSeconds) else { return false }
        return true
    }

    static func shouldDismissOnPointerMove(
        start: CGPoint,
        current: CGPoint,
        thresholdPoints: CGFloat = pointerDismissThresholdPoints
    ) -> Bool {
        let dx = current.x - start.x
        let dy = current.y - start.y
        guard dx.isFinite, dy.isFinite, thresholdPoints >= 0 else { return false }
        return hypot(dx, dy) >= thresholdPoints
    }

    static func shouldPauseDesktopWallpaper(
        isScreenLocked: Bool,
        isDisplayAsleep: Bool,
        isScreenSaverActive: Bool,
        pauseOnFullscreen: Bool,
        hasFullscreenAppOnScreen: Bool
    ) -> Bool {
        if isScreenLocked || isDisplayAsleep || isScreenSaverActive {
            return true
        }
        return pauseOnFullscreen && hasFullscreenAppOnScreen
    }

    /// Sweeping older static wallpaper PNGs is safe ONLY when the new file was applied
    /// to every active display AND the multi-space WallpaperStore update succeeded.
    static func shouldSweepPreviousSnapshots(
        applyAllDisplays: Bool,
        allCurrentScreensSucceeded: Bool,
        allSpacesStoreSucceeded: Bool
    ) -> Bool {
        applyAllDisplays && allCurrentScreensSucceeded && allSpacesStoreSucceeded
    }
}
