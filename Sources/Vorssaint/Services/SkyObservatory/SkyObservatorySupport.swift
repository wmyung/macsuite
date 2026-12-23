// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum SkyObservatoryEngine: String, CaseIterable, Codable, Identifiable {
    case meridian
    case classic

    var id: String { rawValue }
}

enum SkyObservatoryClockStyle: String, CaseIterable, Codable, Identifiable {
    case depth
    case center
    case top
    case corner

    var id: String { rawValue }
}

enum SkyObservatoryClockFontDesign: String, CaseIterable, Codable, Identifiable {
    case `default`
    case rounded
    case serif
    case monospaced

    var id: String { rawValue }
}

enum SkyObservatoryClockFontWeight: String, CaseIterable, Codable, Identifiable {
    case ultraLight
    case thin
    case regular
    case semibold

    var id: String { rawValue }
}

struct SkyObservatoryClockRenderOptions: Equatable, Sendable {
    var enabled: Bool
    var style: SkyObservatoryClockStyle
    var fontDesign: SkyObservatoryClockFontDesign
    var fontWeight: SkyObservatoryClockFontWeight
    var use24Hour: Bool
    var showSeconds: Bool
    var showDate: Bool
    var scale: Double
    var opacity: Double

    static let disabled = SkyObservatoryClockRenderOptions(
        enabled: false,
        style: .depth,
        fontDesign: .default,
        fontWeight: .thin,
        use24Hour: true,
        showSeconds: false,
        showDate: true,
        scale: 1.0,
        opacity: 0.92
    )
}

enum SkyObservatoryLockScreenInterval: Int, CaseIterable, Codable, Identifiable {
    case manual = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case tenMinutes = 600
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case oneHour = 3600
    case threeHours = 10800
    case sixHours = 21600
    case twelveHours = 43200
    case twentyFourHours = 86400

    var id: Int { rawValue }

    static func nearest(to seconds: Int) -> SkyObservatoryLockScreenInterval {
        if seconds <= 0 { return .manual }
        return allCases.filter { $0.rawValue > 0 }.min(by: { abs($0.rawValue - seconds) < abs($1.rawValue - seconds) }) ?? .thirtyMinutes
    }
}

enum SkyObservatoryViewMode: String, CaseIterable, Codable, Identifiable {
    case ground
    case space
    case earth
    case cycle
    case nasaPhoto

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .ground: return "moon.stars.fill"
        case .space: return "sparkles"
        case .earth: return "globe.asia.australia.fill"
        case .cycle: return "arrow.triangle.2.circlepath"
        case .nasaPhoto: return "photo.stack.fill"
        }
    }

    var isNASAPhotoMode: Bool {
        self == .nasaPhoto
    }

    var isThreeDMode: Bool {
        self != .nasaPhoto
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
    case fluid = 60
    case smooth = 30
    case balanced = 24
    case powerSaver = 15
    case everyOneMinute = -60
    case everyFiveMinutes = -300
    case everyTenMinutes = -600
    case everyFifteenMinutes = -900
    case everyThirtyMinutes = -1800
    case everyOneHour = -3600
    case everySixHours = -21600
    case everyTwentyFourHours = -86400

    var id: Int { rawValue }

    var isPeriodicInterval: Bool { rawValue < 0 }

    var frameIntervalSeconds: Double {
        rawValue > 0 ? (1.0 / Double(rawValue)) : Double(-rawValue)
    }
}

enum SkyObservatoryIdleTimeout: Int, CaseIterable, Codable, Identifiable {
    case off = 0
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case oneHour = 3600
    case twoHours = 7200
    case threeHours = 10800
    case sixHours = 21600
    case twelveHours = 43200
    case twentyFourHours = 86400

    var id: Int { rawValue }
}

enum SkyObservatoryPhotoInterval: Int, CaseIterable, Codable, Identifiable {
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600
    case thirtyMinutes = 1800
    case oneHour = 3600
    case threeHours = 10800
    case sixHours = 21600
    case twelveHours = 43200
    case twentyFourHours = 86400

    var id: Int { rawValue }

    static func nearest(to seconds: Int) -> SkyObservatoryPhotoInterval {
        let clamped = min(max(seconds, SkyObservatoryConfig.minRotationIntervalSeconds), SkyObservatoryConfig.maxRotationIntervalSeconds)
        return allCases.min(by: { abs($0.rawValue - clamped) < abs($1.rawValue - clamped) }) ?? .threeMinutes
    }
}

struct SkyObservatoryCameraUpdate: Equatable {
    let mode: SkyObservatoryViewMode
    let azimuth: Double?
    let altitude: Double?
    let fov: Double?
    let distance: Double?
    let theta: Double?
    let phi: Double?
}

struct SkyObservatoryLocation: Codable, Equatable, Identifiable {
    let id: String
    var nameKo: String
    var nameEn: String
    var latitude: Double
    var longitude: Double
    var timeZoneIdentifier: String?

    init(
        id: String,
        nameKo: String,
        nameEn: String,
        latitude: Double,
        longitude: Double,
        timeZoneIdentifier: String? = nil
    ) {
        self.id = id
        self.nameKo = nameKo
        self.nameEn = nameEn
        self.latitude = latitude
        self.longitude = longitude
        self.timeZoneIdentifier = timeZoneIdentifier
    }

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

    static func custom(
        name: String,
        latitude: Double,
        longitude: Double,
        timeZoneIdentifier: String? = nil
    ) -> SkyObservatoryLocation {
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
            longitude: safeLon,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }

    static let seoul = SkyObservatoryLocation(id: "seoul", nameKo: "서울", nameEn: "Seoul", latitude: 37.5665, longitude: 126.9780, timeZoneIdentifier: "Asia/Seoul")
    static let bundang = SkyObservatoryLocation(id: "bundang", nameKo: "성남 분당", nameEn: "Bundang, Seongnam", latitude: 37.3519, longitude: 127.1237, timeZoneIdentifier: "Asia/Seoul")
    static let busan = SkyObservatoryLocation(id: "busan", nameKo: "부산", nameEn: "Busan", latitude: 35.1796, longitude: 129.0756, timeZoneIdentifier: "Asia/Seoul")
    static let jeju = SkyObservatoryLocation(id: "jeju", nameKo: "제주", nameEn: "Jeju", latitude: 33.4996, longitude: 126.5312, timeZoneIdentifier: "Asia/Seoul")
    static let daejeon = SkyObservatoryLocation(id: "daejeon", nameKo: "대전", nameEn: "Daejeon", latitude: 36.3504, longitude: 127.3845, timeZoneIdentifier: "Asia/Seoul")
    static let daegu = SkyObservatoryLocation(id: "daegu", nameKo: "대구", nameEn: "Daegu", latitude: 35.8714, longitude: 128.6014, timeZoneIdentifier: "Asia/Seoul")
    static let tokyo = SkyObservatoryLocation(id: "tokyo", nameKo: "도쿄", nameEn: "Tokyo", latitude: 35.6762, longitude: 139.6503, timeZoneIdentifier: "Asia/Tokyo")
    static let newYork = SkyObservatoryLocation(id: "new_york", nameKo: "뉴욕", nameEn: "New York", latitude: 40.7128, longitude: -74.0060, timeZoneIdentifier: "America/New_York")
    static let london = SkyObservatoryLocation(id: "london", nameKo: "런던", nameEn: "London", latitude: 51.5072, longitude: -0.1276, timeZoneIdentifier: "Europe/London")
    static let paris = SkyObservatoryLocation(id: "paris", nameKo: "파리", nameEn: "Paris", latitude: 48.8566, longitude: 2.3522, timeZoneIdentifier: "Europe/Paris")
    static let sydney = SkyObservatoryLocation(id: "sydney", nameKo: "시드니", nameEn: "Sydney", latitude: -33.8688, longitude: 151.2093, timeZoneIdentifier: "Australia/Sydney")
    static let reykjavik = SkyObservatoryLocation(id: "reykjavik", nameKo: "레이캬비크", nameEn: "Reykjavik", latitude: 64.1466, longitude: -21.9426, timeZoneIdentifier: "Atlantic/Reykjavik")

    static let presets: [SkyObservatoryLocation] = [
        .seoul, .bundang, .busan, .jeju, .daejeon, .daegu,
        .tokyo, .newYork, .london, .paris, .sydney, .reykjavik,
    ]
}

/// Resolves the accurate civil IANA `TimeZone` for desktop wallpaper & observatory clocks so political
/// timezones (such as South Korea UTC+9 at 126.5°–130°E, France/Spain UTC+1/+2, and DST zones) never
/// drift 1 hour behind due to naive solar-longitude `round(lon / 15)` approximation.
enum SkyObservatoryTimeZoneResolver {
    static let cityTimeZoneIDs: [String: String] = [
        // South Korea (all districts & catalog cities use Asia/Seoul UTC+9)
        "seoul": "Asia/Seoul", "seongnam": "Asia/Seoul", "bundang": "Asia/Seoul",
        "suji": "Asia/Seoul", "yongin": "Asia/Seoul", "suwon": "Asia/Seoul",
        "dongtan": "Asia/Seoul", "anyang": "Asia/Seoul", "gwacheon": "Asia/Seoul",
        "hanam": "Asia/Seoul", "goyang": "Asia/Seoul", "bucheon": "Asia/Seoul",
        "songdo": "Asia/Seoul", "incheon": "Asia/Seoul", "gangnam": "Asia/Seoul",
        "songpa": "Asia/Seoul", "seocho": "Asia/Seoul", "mapo": "Asia/Seoul",
        "busan": "Asia/Seoul", "jeju": "Asia/Seoul", "daejeon": "Asia/Seoul",
        "daegu": "Asia/Seoul", "gwangju": "Asia/Seoul", "gangneung": "Asia/Seoul",
        // East & Southeast Asia
        "tokyo": "Asia/Tokyo", "kyoto": "Asia/Tokyo", "osaka": "Asia/Tokyo", "sapporo": "Asia/Tokyo",
        "taipei": "Asia/Taipei", "hongkong": "Asia/Hong_Kong",
        "shanghai": "Asia/Shanghai", "beijing": "Asia/Shanghai",
        "singapore": "Asia/Singapore", "bangkok": "Asia/Bangkok",
        "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata",
        // Middle East, Europe & Africa
        "dubai": "Asia/Dubai", "istanbul": "Europe/Istanbul", "athens": "Europe/Athens", "cairo": "Africa/Cairo",
        "london": "Europe/London", "paris": "Europe/Paris", "amsterdam": "Europe/Amsterdam",
        "berlin": "Europe/Berlin", "munich": "Europe/Berlin",
        "zurich": "Europe/Zurich", "zermatt": "Europe/Zurich",
        "rome": "Europe/Rome", "madrid": "Europe/Madrid", "lapalma": "Atlantic/Canary",
        "reykjavik": "Atlantic/Reykjavik", "tromso": "Europe/Oslo",
        "capetown": "Africa/Johannesburg",
        // Americas
        "newyork": "America/New_York", "new_york": "America/New_York", "boston": "America/New_York",
        "toronto": "America/Toronto", "chicago": "America/Chicago", "denver": "America/Denver",
        "flagstaff": "America/Phoenix", "yellowknife": "America/Yellowknife",
        "losangeles": "America/Los_Angeles", "sanfrancisco": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "vancouver": "America/Vancouver",
        "fairbanks": "America/Anchorage",
        "honolulu": "Pacific/Honolulu", "maunakea": "Pacific/Honolulu",
        "atacama": "America/Santiago", "paranal": "America/Santiago",
        "cerropachon": "America/Santiago", "santiago": "America/Santiago",
        "saopaulo": "America/Sao_Paulo", "buenosaires": "America/Argentina/Buenos_Aires",
        // Oceania
        "sydney": "Australia/Sydney", "melbourne": "Australia/Melbourne",
        "auckland": "Pacific/Auckland", "tekapo": "Pacific/Auckland",
    ]

    static func resolve(
        cityID: String,
        latDeg: Double? = nil,
        lonDeg: Double,
        timeZoneIdentifier: String? = nil,
        localTimeZone: TimeZone = .current
    ) -> TimeZone {
        if let rawTZ = timeZoneIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTZ.isEmpty,
           let explicit = TimeZone(identifier: rawTZ) {
            return explicit
        }

        let normalizedID = cityID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let mappedID = cityTimeZoneIDs[normalizedID], let tz = TimeZone(identifier: mappedID) {
            return tz
        }

        // All of South Korea observes Asia/Seoul (UTC+9), even though longitudes 124.5°–127.5°E sit west of 127.5°E.
        if let lat = latDeg, lat >= 33.0 && lat <= 38.9 && lonDeg >= 124.5 && lonDeg <= 132.0,
           let kst = TimeZone(identifier: "Asia/Seoul") {
            return kst
        }

        // Auto-detected Mac location always matches the user's system timezone when no explicit placemark TZ was stored.
        if normalizedID == "detected" {
            return localTimeZone
        }

        // If custom coordinates outside South Korea fall in the host's own rounded UTC offset band, keep system TimeZone (preserving DST).
        let approxOffset = Int((lonDeg / 15.0).rounded()) * 3600
        let localOffset = localTimeZone.secondsFromGMT()
        if abs(approxOffset - localOffset) <= 1800 {
            return localTimeZone
        }
        return TimeZone(secondsFromGMT: approxOffset) ?? localTimeZone
    }
}

enum SkyObservatorySurface {
    case wallpaper
    case screenSaver
    case preview(SkyObservatoryViewMode)
    case snapshot(SkyObservatoryViewMode)
}

struct SkyObservatoryConfig: Codable, Equatable {
    static let defaultEarthDistance: Double = 3.25
    static let defaultSpaceDistance: Double = 14.5
    static let minEarthDistance: Double = 1.65
    static let maxEarthDistance: Double = 14.0
    static let minSpaceDistance: Double = 3.0
    static let maxSpaceDistance: Double = 160.0
    static let minOrbitPhi: Double = 0.15
    static let maxOrbitPhi: Double = Double.pi - 0.15
    static let minRotationIntervalSeconds: Int = 15
    static let maxRotationIntervalSeconds: Int = 86_400

    /// Computes how many seconds remain until the next scheduled NASA wallpaper rotation,
    /// preserving elapsed wall-clock time across screen lock, display sleep, fullscreen pause, and relaunches.
    static func remainingRotationDelay(
        intervalSeconds: Int,
        lastRotationAt: Date?,
        now: Date = Date()
    ) -> TimeInterval {
        let interval = TimeInterval(min(max(intervalSeconds, minRotationIntervalSeconds), maxRotationIntervalSeconds))
        guard let lastRotationAt else { return interval }
        let elapsed = now.timeIntervalSince(lastRotationAt)
        if elapsed < 0 { return interval }
        return max(0, interval - elapsed)
    }

    var wallpaperEnabled: Bool = false
    var wallpaperMode: SkyObservatoryViewMode = .earth
    var wallpaperAllDisplays: Bool = true
    var wallpaperFPS: SkyObservatoryFPS = .balanced
    var wallpaperPauseOnFullscreen: Bool = true
    var wallpaperShowHUD: Bool = false
    var lockScreenEnabled: Bool = false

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

    // Ground camera (saved from Settings 3D Preview & sliders)
    var azimuth: Double = 180.0
    var altitude: Double = 24.0
    var fov: Double = 72.0

    // Earth & Celestial Sphere orbit cameras (saved from Settings 3D Preview)
    var earthDistance: Double = SkyObservatoryConfig.defaultEarthDistance
    var earthTheta: Double? = nil
    var earthPhi: Double? = nil
    var spaceDistance: Double = SkyObservatoryConfig.defaultSpaceDistance
    var spaceTheta: Double? = nil
    var spacePhi: Double? = nil

    var cycleIntervalSeconds: Int = 180

    // Curated NASA Space Photo Gallery settings
    var nasaPhotoIntervalSeconds: Int = SkyObservatoryPhotoInterval.fiveMinutes.rawValue
    var nasaPhotoShowCaption: Bool = true
    var nasaPhotoKenBurns: Bool = true
    var nasaPhotoCurrentID: String? = nil

    // Engine & per-surface mode/cadence independence (Meridian 60fps Metal vs Classic 3D/NASA)
    var wallpaperEngine: SkyObservatoryEngine = .meridian
    var screenSaverEngine: SkyObservatoryEngine = .meridian
    var lockScreenEngine: SkyObservatoryEngine = .meridian
    var wallpaperMeridianModeRaw: String? = nil
    var screenSaverMeridianModeRaw: String? = nil
    var lockScreenMeridianModeRaw: String? = nil
    var lockScreenClassicMode: SkyObservatoryViewMode? = nil

    // Independent mode/photo auto-change cadences for Wallpaper, Screen Saver, and Lock Screen
    var wallpaperCycleEnabled: Bool = false
    var wallpaperCycleIntervalSeconds: Int = 900
    var screenSaverCycleEnabled: Bool = false
    var screenSaverCycleIntervalSeconds: Int = 180
    var lockScreenSyncIntervalSecondsOverride: Int? = nil
    var lockScreenAutoCycle: Bool = false

    // Crisp Retina Vector Clock settings (independent of background sky refresh cadence)
    var wallpaperShowClock: Bool = true
    var screenSaverShowClock: Bool = true
    var lockScreenShowClock: Bool = false
    var clockStyle: SkyObservatoryClockStyle = .depth
    var clockFontDesign: SkyObservatoryClockFontDesign = .default
    var clockFontWeight: SkyObservatoryClockFontWeight = .thin
    var clockUse24Hour: Bool = true
    var clockShowSeconds: Bool = false
    var clockShowDate: Bool = true
    var clockScale: Double = 1.0
    var clockOpacity: Double = 0.92

    func clockRenderOptions(enabled: Bool) -> SkyObservatoryClockRenderOptions {
        SkyObservatoryClockRenderOptions(
            enabled: enabled,
            style: clockStyle,
            fontDesign: clockFontDesign,
            fontWeight: clockFontWeight,
            use24Hour: clockUse24Hour,
            showSeconds: clockShowSeconds,
            showDate: clockShowDate,
            scale: min(1.5, max(0.6, clockScale)),
            opacity: min(1.0, max(0.35, clockOpacity))
        )
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wallpaperEnabled = try c.decodeIfPresent(Bool.self, forKey: .wallpaperEnabled) ?? false
        wallpaperMode = try c.decodeIfPresent(SkyObservatoryViewMode.self, forKey: .wallpaperMode) ?? .earth
        wallpaperAllDisplays = try c.decodeIfPresent(Bool.self, forKey: .wallpaperAllDisplays) ?? true
        wallpaperFPS = try c.decodeIfPresent(SkyObservatoryFPS.self, forKey: .wallpaperFPS) ?? .balanced
        wallpaperPauseOnFullscreen = try c.decodeIfPresent(Bool.self, forKey: .wallpaperPauseOnFullscreen) ?? true
        wallpaperShowHUD = try c.decodeIfPresent(Bool.self, forKey: .wallpaperShowHUD) ?? false
        lockScreenEnabled = try c.decodeIfPresent(Bool.self, forKey: .lockScreenEnabled) ?? false

        screenSaverEnabled = try c.decodeIfPresent(Bool.self, forKey: .screenSaverEnabled) ?? false
        screenSaverMode = try c.decodeIfPresent(SkyObservatoryViewMode.self, forKey: .screenSaverMode) ?? .cycle
        screenSaverIdleSeconds = try c.decodeIfPresent(Int.self, forKey: .screenSaverIdleSeconds)
            ?? SkyObservatoryIdleTimeout.fiveMinutes.rawValue
        screenSaverFPS = try c.decodeIfPresent(SkyObservatoryFPS.self, forKey: .screenSaverFPS) ?? .smooth
        screenSaverShowHUD = try c.decodeIfPresent(Bool.self, forKey: .screenSaverShowHUD) ?? true

        location = try c.decodeIfPresent(SkyObservatoryLocation.self, forKey: .location) ?? .seoul
        landscape = try c.decodeIfPresent(SkyObservatoryLandscape.self, forKey: .landscape) ?? .hills
        lightPollution = try c.decodeIfPresent(SkyObservatoryLightPollution.self, forKey: .lightPollution) ?? .suburb

        showConstellations = try c.decodeIfPresent(Bool.self, forKey: .showConstellations) ?? true
        showLabels = try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? true
        showMilkyWay = try c.decodeIfPresent(Bool.self, forKey: .showMilkyWay) ?? true
        showAtmosphere = try c.decodeIfPresent(Bool.self, forKey: .showAtmosphere) ?? true
        showPlanets = try c.decodeIfPresent(Bool.self, forKey: .showPlanets) ?? true
        showHorizon = try c.decodeIfPresent(Bool.self, forKey: .showHorizon) ?? true
        showObserverMarker = try c.decodeIfPresent(Bool.self, forKey: .showObserverMarker) ?? true
        autoDrift = try c.decodeIfPresent(Bool.self, forKey: .autoDrift) ?? true

        azimuth = try c.decodeIfPresent(Double.self, forKey: .azimuth) ?? 180.0
        altitude = try c.decodeIfPresent(Double.self, forKey: .altitude) ?? 24.0
        fov = try c.decodeIfPresent(Double.self, forKey: .fov) ?? 72.0

        earthDistance = try c.decodeIfPresent(Double.self, forKey: .earthDistance)
            ?? SkyObservatoryConfig.defaultEarthDistance
        earthTheta = try c.decodeIfPresent(Double.self, forKey: .earthTheta)
        earthPhi = try c.decodeIfPresent(Double.self, forKey: .earthPhi)
        spaceDistance = try c.decodeIfPresent(Double.self, forKey: .spaceDistance)
            ?? SkyObservatoryConfig.defaultSpaceDistance
        spaceTheta = try c.decodeIfPresent(Double.self, forKey: .spaceTheta)
        spacePhi = try c.decodeIfPresent(Double.self, forKey: .spacePhi)

        cycleIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .cycleIntervalSeconds) ?? 180

        nasaPhotoIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .nasaPhotoIntervalSeconds)
            ?? SkyObservatoryPhotoInterval.fiveMinutes.rawValue
        nasaPhotoShowCaption = try c.decodeIfPresent(Bool.self, forKey: .nasaPhotoShowCaption) ?? true
        nasaPhotoKenBurns = try c.decodeIfPresent(Bool.self, forKey: .nasaPhotoKenBurns) ?? true
        nasaPhotoCurrentID = try c.decodeIfPresent(String.self, forKey: .nasaPhotoCurrentID)

        wallpaperEngine = try c.decodeIfPresent(SkyObservatoryEngine.self, forKey: .wallpaperEngine) ?? .meridian
        screenSaverEngine = try c.decodeIfPresent(SkyObservatoryEngine.self, forKey: .screenSaverEngine) ?? .meridian
        lockScreenEngine = try c.decodeIfPresent(SkyObservatoryEngine.self, forKey: .lockScreenEngine) ?? .meridian
        wallpaperMeridianModeRaw = try c.decodeIfPresent(String.self, forKey: .wallpaperMeridianModeRaw)
        screenSaverMeridianModeRaw = try c.decodeIfPresent(String.self, forKey: .screenSaverMeridianModeRaw)
        lockScreenMeridianModeRaw = try c.decodeIfPresent(String.self, forKey: .lockScreenMeridianModeRaw)
        lockScreenClassicMode = try c.decodeIfPresent(SkyObservatoryViewMode.self, forKey: .lockScreenClassicMode)

        wallpaperCycleEnabled = try c.decodeIfPresent(Bool.self, forKey: .wallpaperCycleEnabled) ?? false
        wallpaperCycleIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .wallpaperCycleIntervalSeconds) ?? 900
        screenSaverCycleEnabled = try c.decodeIfPresent(Bool.self, forKey: .screenSaverCycleEnabled) ?? false
        screenSaverCycleIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .screenSaverCycleIntervalSeconds) ?? 180
        lockScreenSyncIntervalSecondsOverride = try c.decodeIfPresent(Int.self, forKey: .lockScreenSyncIntervalSecondsOverride)
        lockScreenAutoCycle = try c.decodeIfPresent(Bool.self, forKey: .lockScreenAutoCycle) ?? false

        wallpaperShowClock = try c.decodeIfPresent(Bool.self, forKey: .wallpaperShowClock) ?? true
        screenSaverShowClock = try c.decodeIfPresent(Bool.self, forKey: .screenSaverShowClock) ?? true
        lockScreenShowClock = try c.decodeIfPresent(Bool.self, forKey: .lockScreenShowClock) ?? false
        clockStyle = try c.decodeIfPresent(SkyObservatoryClockStyle.self, forKey: .clockStyle) ?? .depth
        clockFontDesign = try c.decodeIfPresent(SkyObservatoryClockFontDesign.self, forKey: .clockFontDesign) ?? .default
        clockFontWeight = try c.decodeIfPresent(SkyObservatoryClockFontWeight.self, forKey: .clockFontWeight) ?? .thin
        clockUse24Hour = try c.decodeIfPresent(Bool.self, forKey: .clockUse24Hour) ?? true
        clockShowSeconds = try c.decodeIfPresent(Bool.self, forKey: .clockShowSeconds) ?? false
        clockShowDate = try c.decodeIfPresent(Bool.self, forKey: .clockShowDate) ?? true
        clockScale = try c.decodeIfPresent(Double.self, forKey: .clockScale) ?? 1.0
        clockOpacity = try c.decodeIfPresent(Double.self, forKey: .clockOpacity) ?? 0.92
    }

    private static func normalizedSignedPi(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        let twoPi = Double.pi * 2.0
        var wrapped = (value + Double.pi).truncatingRemainder(dividingBy: twoPi)
        if wrapped < 0 { wrapped += twoPi }
        return wrapped - Double.pi
    }

    private static func clampedPhi(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, minOrbitPhi), maxOrbitPhi)
    }

    func sanitized() -> SkyObservatoryConfig {
        var copy = self
        copy.wallpaperAllDisplays = true
        copy.location.latitude = SkyObservatoryLocation.clampedLatitude(copy.location.latitude)
        copy.location.longitude = SkyObservatoryLocation.clampedLongitude(copy.location.longitude)
        copy.azimuth = copy.azimuth.isFinite
            ? ((copy.azimuth.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
            : 180.0
        copy.altitude = copy.altitude.isFinite ? min(max(copy.altitude, -20.0), 85.0) : 24.0
        copy.fov = copy.fov.isFinite ? min(max(copy.fov, 22.0), 115.0) : 72.0

        copy.earthDistance = copy.earthDistance.isFinite
            ? min(max(copy.earthDistance, Self.minEarthDistance), Self.maxEarthDistance)
            : Self.defaultEarthDistance
        copy.earthTheta = Self.normalizedSignedPi(copy.earthTheta)
        copy.earthPhi = Self.clampedPhi(copy.earthPhi)

        copy.spaceDistance = copy.spaceDistance.isFinite
            ? min(max(copy.spaceDistance, Self.minSpaceDistance), Self.maxSpaceDistance)
            : Self.defaultSpaceDistance
        copy.spaceTheta = Self.normalizedSignedPi(copy.spaceTheta)
        copy.spacePhi = Self.clampedPhi(copy.spacePhi)

        copy.cycleIntervalSeconds = min(
            max(copy.cycleIntervalSeconds, Self.minRotationIntervalSeconds),
            Self.maxRotationIntervalSeconds
        )
        if SkyObservatoryIdleTimeout(rawValue: copy.screenSaverIdleSeconds) == nil {
            copy.screenSaverIdleSeconds = SkyObservatoryIdleTimeout.fiveMinutes.rawValue
        }
        if SkyObservatoryPhotoInterval(rawValue: copy.nasaPhotoIntervalSeconds) == nil {
            copy.nasaPhotoIntervalSeconds = SkyObservatoryPhotoInterval.fiveMinutes.rawValue
        }
        copy.wallpaperCycleIntervalSeconds = min(max(copy.wallpaperCycleIntervalSeconds, Self.minRotationIntervalSeconds), Self.maxRotationIntervalSeconds)
        copy.screenSaverCycleIntervalSeconds = min(max(copy.screenSaverCycleIntervalSeconds, Self.minRotationIntervalSeconds), Self.maxRotationIntervalSeconds)
        if let override = copy.lockScreenSyncIntervalSecondsOverride {
            copy.lockScreenSyncIntervalSecondsOverride = override <= 0
                ? 0
                : min(max(override, 60), Self.maxRotationIntervalSeconds)
        }
        copy.clockScale = copy.clockScale.isFinite ? min(max(copy.clockScale, 0.6), 1.5) : 1.0
        copy.clockOpacity = copy.clockOpacity.isFinite ? min(max(copy.clockOpacity, 0.35), 1.0) : 0.92
        // Never duplicate macOS's built-in Lock Screen clock on Lock Screen snapshots.
        copy.lockScreenShowClock = false
        return copy
    }

    func applyingCameraUpdate(_ update: SkyObservatoryCameraUpdate) -> SkyObservatoryConfig {
        var next = self
        switch update.mode {
        case .ground:
            if let az = update.azimuth, az.isFinite { next.azimuth = az }
            if let alt = update.altitude, alt.isFinite { next.altitude = alt }
            if let f = update.fov, f.isFinite { next.fov = f }
        case .earth:
            if let d = update.distance, d.isFinite { next.earthDistance = d }
            if let th = update.theta, th.isFinite { next.earthTheta = th }
            if let ph = update.phi, ph.isFinite { next.earthPhi = ph }
        case .space:
            if let d = update.distance, d.isFinite { next.spaceDistance = d }
            if let th = update.theta, th.isFinite { next.spaceTheta = th }
            if let ph = update.phi, ph.isFinite { next.spacePhi = ph }
        case .cycle, .nasaPhoto:
            break
        }
        return next.sanitized()
    }

    func resettingCamera(for mode: SkyObservatoryViewMode) -> SkyObservatoryConfig {
        var next = self
        switch mode {
        case .ground:
            next.azimuth = 180.0
            next.altitude = 24.0
            next.fov = 72.0
        case .earth:
            next.earthDistance = Self.defaultEarthDistance
            next.earthTheta = nil
            next.earthPhi = nil
        case .space:
            next.spaceDistance = Self.defaultSpaceDistance
            next.spaceTheta = nil
            next.spacePhi = nil
        case .cycle, .nasaPhoto:
            break
        }
        return next.sanitized()
    }

    /// Computes how often the macOS Lock Screen static snapshot should refresh in the background
    /// when `lockScreenEnabled` is active. Returns 0 when set to manual-only sync.
    func lockScreenSyncIntervalSeconds() -> TimeInterval {
        if let override = lockScreenSyncIntervalSecondsOverride {
            return override <= 0 ? 0 : TimeInterval(min(max(60, override), Self.maxRotationIntervalSeconds))
        }
        if wallpaperEngine == .classic && wallpaperMode == .nasaPhoto {
            return TimeInterval(min(max(Self.minRotationIntervalSeconds, nasaPhotoIntervalSeconds), Self.maxRotationIntervalSeconds))
        }
        if wallpaperFPS.isPeriodicInterval {
            return wallpaperFPS.frameIntervalSeconds
        }
        return 1800.0
    }

    func javascriptDictionary(for surface: SkyObservatorySurface, language: AppLanguage) -> [String: Any] {
        let safe = sanitized()
        let mode: SkyObservatoryViewMode
        let selectedFPS: SkyObservatoryFPS
        let showHUD: Bool
        let interactive: Bool
        let snapshotMode: Bool

        switch surface {
        case .wallpaper:
            mode = safe.wallpaperMode.isThreeDMode ? safe.wallpaperMode : .earth
            selectedFPS = safe.wallpaperFPS
            showHUD = safe.wallpaperShowHUD
            interactive = false
            snapshotMode = false
        case .screenSaver:
            mode = safe.screenSaverMode.isThreeDMode ? safe.screenSaverMode : .earth
            selectedFPS = safe.screenSaverFPS
            showHUD = safe.screenSaverShowHUD
            interactive = false
            snapshotMode = false
        case .preview(let previewMode):
            mode = previewMode.isThreeDMode ? previewMode : .earth
            selectedFPS = .smooth
            showHUD = false
            interactive = true
            snapshotMode = false
        case .snapshot(let snapMode):
            let concrete = snapMode.snapshotMode
            mode = concrete.isThreeDMode ? concrete : .earth
            selectedFPS = .smooth
            showHUD = false
            interactive = false
            snapshotMode = true
        }

        let fpsValue = selectedFPS.isPeriodicInterval ? 0 : selectedFPS.rawValue

        let surfaceCycleSec: Int
        switch surface {
        case .screenSaver:
            surfaceCycleSec = safe.screenSaverCycleIntervalSeconds
        default:
            surfaceCycleSec = safe.cycleIntervalSeconds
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
            "fps": fpsValue,
            "frameIntervalSec": selectedFPS.frameIntervalSeconds,
            "azimuth": safe.azimuth,
            "altitude": safe.altitude,
            "fov": safe.fov,
            "earthDistance": safe.earthDistance,
            "earthTheta": safe.earthTheta ?? NSNull(),
            "earthPhi": safe.earthPhi ?? NSNull(),
            "spaceDistance": safe.spaceDistance,
            "spaceTheta": safe.spaceTheta ?? NSNull(),
            "spacePhi": safe.spacePhi ?? NSNull(),
            "cycleIntervalSec": surfaceCycleSec,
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

/// Curated public-domain / CC BY 4.0 NASA, ESA/Webb, ESA/Hubble, and JPL astronomy photograph entry.
struct SkyObservatoryNASAPhoto: Codable, Equatable, Identifiable {
    let id: String
    let catalogId: String
    let titleKo: String
    let titleEn: String
    let subtitleKo: String
    let subtitleEn: String
    let credit: String
    let distanceLy: Double?
    let imageURL: String
    let sourceURL: String

    func displayTitle(language: AppLanguage) -> String {
        let primary = language == .ko ? titleKo : titleEn
        let trimmed = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return language == .ko ? titleEn : titleKo
    }

    func displaySubtitle(language: AppLanguage) -> String {
        let primary = language == .ko ? subtitleKo : subtitleEn
        let trimmed = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return language == .ko ? subtitleEn : subtitleKo
    }

    var validatedImageURL: URL? {
        guard let url = URL(string: imageURL),
              SkyObservatoryNASACatalog.isAllowedImageURL(url) else {
            return nil
        }
        return url
    }

    var validatedSourceURL: URL? {
        guard let url = URL(string: sourceURL),
              SkyObservatoryNASACatalog.isAllowedSourceURL(url) else {
            return nil
        }
        return url
    }
}

/// Pure, testable catalog loader, HTTPS host allowlist, random picker, and LRU cache policy
/// for curated NASA / JWST / Hubble astronomy photographs.
enum SkyObservatoryNASACatalog {
    static let maxDownloadBytes: Int64 = 25 * 1024 * 1024
    static let maxDiskCacheBytes: Int64 = 150 * 1024 * 1024

    static let allowedImageHosts: Set<String> = [
        "cdn.esawebb.org",
        "science.nasa.gov",
        "assets.science.nasa.gov",
        "images-assets.nasa.gov",
        "www.esa.int",
        "chandra.harvard.edu",
    ]

    static let allowedSourceHosts: Set<String> = allowedImageHosts.union([
        "esawebb.org",
        "esahubble.org",
        "images.nasa.gov",
        "photojournal.jpl.nasa.gov",
        "apod.nasa.gov",
        "www.nasa.gov",
    ])

    private struct CatalogFile: Codable {
        let version: Int
        let items: [SkyObservatoryNASAPhoto]
    }

    static func isAllowedImageURL(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedImageHosts.contains(host) else {
            return false
        }
        return true
    }

    static func isAllowedSourceURL(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedSourceHosts.contains(host) else {
            return false
        }
        return true
    }

    static func loadCatalog(from fileURL: URL) -> [SkyObservatoryNASAPhoto] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(CatalogFile.self, from: data) else {
            return []
        }
        return decoded.items.filter { $0.validatedImageURL != nil && !$0.id.isEmpty }
    }

    static func pickRandomPhoto(
        from items: [SkyObservatoryNASAPhoto],
        excludingID: String?
    ) -> SkyObservatoryNASAPhoto? {
        guard !items.isEmpty else { return nil }
        if items.count == 1 { return items[0] }
        let pool = excludingID.map { id in items.filter { $0.id != id } } ?? items
        return (pool.isEmpty ? items : pool).randomElement()
    }

    static func formattedDistance(_ distanceLy: Double?, language: AppLanguage) -> String? {
        guard let ly = distanceLy, ly.isFinite, ly > 0 else { return nil }
        let posix = Locale(identifier: "en_US_POSIX")
        if ly >= 1_000_000 {
            let millions = ly / 1_000_000.0
            let num = String(format: "%.1f", locale: posix, millions)
            return language == .ko ? "약 \(num)백만 광년" : "~\(num)M light-years"
        }
        let rounded = Int(ly.rounded())
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = language == .ko ? Locale(identifier: "ko_KR") : Locale(identifier: "en_US")
        let num = formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)"
        return language == .ko ? "약 \(num)광년" : "~\(num) light-years"
    }

    struct CachedFileInfo: Equatable {
        let url: URL
        let bytes: Int64
        let modified: Date
    }

    static func evictionURLs(
        files: [CachedFileInfo],
        maxBytes: Int64 = maxDiskCacheBytes,
        keepingProtectedURLs: Set<URL> = []
    ) -> [URL] {
        let total = files.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        guard total > maxBytes else { return [] }
        let sortedOldestFirst = files.sorted { $0.modified < $1.modified }
        var remaining = total
        var toDelete: [URL] = []
        for entry in sortedOldestFirst {
            guard remaining > maxBytes else { break }
            if keepingProtectedURLs.contains(entry.url) { continue }
            toDelete.append(entry.url)
            remaining -= max(0, entry.bytes)
        }
        return toDelete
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
        let effectiveMode = mode.isThreeDMode ? mode : .earth
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = urlHost
        components.path = "/observatory.html"
        var items = [
            URLQueryItem(name: "mode", value: effectiveMode.rawValue),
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
        Int(CGWindowLevelForKey(.desktopWindow)) + 1
    }

    static func screenSaverWindowLevel() -> Int {
        Int(CGWindowLevelForKey(.screenSaverWindow)) + 1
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

    /// When single-display static wallpapers are applied repeatedly, retain the most recent
    /// snapshots AND any file actively referenced by any display so nothing in use is deleted.
    static func excessSingleDisplaySnapshotURLs(
        files: [SkyObservatoryNASACatalog.CachedFileInfo],
        keepingMostRecent limit: Int = 5,
        protectedURLs: Set<URL> = []
    ) -> [URL] {
        guard limit > 0, files.count > limit else { return [] }
        let newestFirst = files.sorted { $0.modified > $1.modified }
        var kept = 0
        var excess: [URL] = []
        for entry in newestFirst {
            if protectedURLs.contains(entry.url.standardizedFileURL) || protectedURLs.contains(entry.url) {
                kept += 1
                continue
            }
            if kept < limit {
                kept += 1
            } else {
                excess.append(entry.url)
            }
        }
        return excess
    }
}

/// Pure, testable multi-display surface reconciler & per-screen fullscreen detector.
/// Ensures live wallpaper and screen saver always cover every active monitor
/// (primary, external, Sidecar, and extended virtual auxiliary displays) without
/// recreating healthy surfaces or letting a window on one monitor pause another.
struct SkyObservatoryScreenSpec: Equatable {
    let displayID: UInt32
    let appKitFrame: CGRect
    let quartzBounds: CGRect
}

struct SkyObservatoryFrameUpdate: Equatable {
    let displayID: UInt32
    let frame: CGRect
}

struct SkyObservatorySurfaceDiff: Equatable {
    let removeDisplayIDs: [UInt32]
    let updateFrames: [SkyObservatoryFrameUpdate]
    let addScreens: [SkyObservatoryScreenSpec]

    var hasChanges: Bool {
        !removeDisplayIDs.isEmpty || !updateFrames.isEmpty || !addScreens.isEmpty
    }
}

enum SkyObservatoryDisplayReconciler {
    private static func isValidRect(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width >= 1.0 && rect.size.height >= 1.0
    }

    static func validScreens(from screens: [SkyObservatoryScreenSpec]) -> [SkyObservatoryScreenSpec] {
        let reservedRealIDs = Set(screens.compactMap { $0.displayID != 0 ? $0.displayID : nil })
        var seen = Set<UInt32>()
        var result: [SkyObservatoryScreenSpec] = []
        var syntheticNext: UInt32 = 0xFFFF_0001
        for screen in screens {
            guard isValidRect(screen.appKitFrame), isValidRect(screen.quartzBounds) else { continue }
            var resolvedID = screen.displayID
            if resolvedID == 0 {
                while syntheticNext == 0 || reservedRealIDs.contains(syntheticNext) || seen.contains(syntheticNext) {
                    syntheticNext &+= 1
                }
                resolvedID = syntheticNext
                syntheticNext &+= 1
            }
            guard seen.insert(resolvedID).inserted else { continue }
            if resolvedID == screen.displayID {
                result.append(screen)
            } else {
                result.append(SkyObservatoryScreenSpec(
                    displayID: resolvedID,
                    appKitFrame: screen.appKitFrame,
                    quartzBounds: screen.quartzBounds
                ))
            }
        }
        return result
    }

    static func diff(
        current: [(displayID: UInt32, frame: CGRect)],
        targets: [SkyObservatoryScreenSpec]
    ) -> SkyObservatorySurfaceDiff {
        let validTargets = validScreens(from: targets)
        let targetByID = Dictionary(
            validTargets.map { ($0.displayID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let currentByID = Dictionary(
            current.map { ($0.displayID, $0.frame) },
            uniquingKeysWith: { first, _ in first }
        )

        var removeIDs: [UInt32] = []
        for entry in current where targetByID[entry.displayID] == nil {
            removeIDs.append(entry.displayID)
        }

        var updates: [SkyObservatoryFrameUpdate] = []
        var additions: [SkyObservatoryScreenSpec] = []
        for target in validTargets {
            if let existingFrame = currentByID[target.displayID] {
                if !framesRoughlyEqual(existingFrame, target.appKitFrame) {
                    updates.append(SkyObservatoryFrameUpdate(displayID: target.displayID, frame: target.appKitFrame))
                }
            } else {
                additions.append(target)
            }
        }

        return SkyObservatorySurfaceDiff(
            removeDisplayIDs: removeIDs,
            updateFrames: updates,
            addScreens: additions
        )
    }

    static func framesRoughlyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(a.origin.x - b.origin.x) < tolerance
            && abs(a.origin.y - b.origin.y) < tolerance
            && abs(a.size.width - b.size.width) < tolerance
            && abs(a.size.height - b.size.height) < tolerance
    }

    /// Returns the subset of display IDs actually covered by a fullscreen window on that same display,
    /// using Quartz global coordinates (`CGDisplayBounds` vs `kCGWindowBounds`).
    static func fullscreenCoveredDisplayIDs(
        screens: [SkyObservatoryScreenSpec],
        windowBoundsList: [CGRect],
        tolerance: CGFloat = 2.0
    ) -> Set<UInt32> {
        let valid = validScreens(from: screens)
        guard !valid.isEmpty, !windowBoundsList.isEmpty else { return [] }
        var covered = Set<UInt32>()
        for screen in valid {
            let db = screen.quartzBounds
            let minW = max(1.0, db.width - tolerance)
            let minH = max(1.0, db.height - tolerance)
            for wb in windowBoundsList {
                guard isValidRect(wb) else { continue }
                let overlap = wb.intersection(db)
                if !overlap.isNull && overlap.width >= minW && overlap.height >= minH {
                    covered.insert(screen.displayID)
                    break
                }
            }
        }
        return covered
    }

    /// Picks a crisp static snapshot resolution based on the largest connected display
    /// so lock-screen and static wallpapers stay sharp across all monitors.
    static func snapshotCaptureSize(
        for screens: [SkyObservatoryScreenSpec],
        maxWidth: CGFloat = 2880.0,
        maxHeight: CGFloat = 1800.0
    ) -> CGSize {
        let valid = validScreens(from: screens)
        let best = valid.max(by: { ($0.appKitFrame.width * $0.appKitFrame.height) < ($1.appKitFrame.width * $1.appKitFrame.height) })
        let rawSize = best?.appKitFrame.size ?? CGSize(width: 1920, height: 1080)
        let scale = min(maxWidth / max(rawSize.width, 1.0), maxHeight / max(rawSize.height, 1.0), 1.5)
        return CGSize(
            width: max(1280, (rawSize.width * scale).rounded()),
            height: max(720, (rawSize.height * scale).rounded())
        )
    }
}
