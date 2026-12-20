// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import Observation

public enum ObservatoryMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case particleChamber  // 10^-15 m: Live NOAA GOES Subatomic Proton/Electron/X-ray Cloud Chamber
    case horizon          // 10^4 m:   Real 55km DEM horizon + Depth Clock + Meteors + Sky
    case livingEarth      // 10^7 m:   3D Earth + Live NASA VIIRS Clouds + USGS Quakes + EONET + Aurora + ISS
    case celestialSphere  // 10^8 m:   Translucent Armillary Celestial Sphere around Living Earth
    case liveSun          // 10^9 m:   24h Animated SDO / SUVI / SWFO-L1 CCOR-2 / CCOR-1 / LASCO C3 Timelapse
    case solarSystem      // 10^12 m:  Textured 3D Orrery + Saturn Ring Shadows + Asteroid Belt + JPL NEOs
    case deepSpaceGallery // 10^26 m:  Curated 4K Hubble / JWST / Cassini / Apollo Cinema + Ken Burns
    case retroTerminal    // Classic Phosphor Green CRT Observatory Star Map

    public var id: String { rawValue }

    /// Powers-of-Ten cosmic scale badge.
    public var scaleBadge: String {
        switch self {
        case .particleChamber:  return "10⁻¹⁵ m"
        case .horizon:          return "10⁴ m"
        case .livingEarth:      return "10⁷ m"
        case .celestialSphere:  return "10⁸ m"
        case .liveSun:          return "10⁹ m"
        case .solarSystem:      return "10¹² m"
        case .deepSpaceGallery: return "10²⁶ m"
        case .retroTerminal:    return "CRT"
        }
    }

    public var titleEn: String {
        switch self {
        case .particleChamber:  return "Particle Pulse"
        case .horizon:          return "Horizon"
        case .livingEarth:      return "Living Earth"
        case .celestialSphere:  return "Celestial Sphere"
        case .liveSun:          return "Live Sun"
        case .solarSystem:      return "Solar System"
        case .deepSpaceGallery: return "Deep Universe"
        case .retroTerminal:    return "CRT Atlas"
        }
    }

    public var titleKo: String {
        switch self {
        case .particleChamber:  return "입자 관측 · 우주선"
        case .horizon:          return "지평선 하늘"
        case .livingEarth:      return "살아있는 지구"
        case .celestialSphere:  return "천구 · 별자리"
        case .liveSun:          return "실시간 태양 코로나"
        case .solarSystem:      return "태양계 오러리"
        case .deepSpaceGallery: return "심우주 갤러리"
        case .retroTerminal:    return "레트로 성도"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .particleChamber:  return "aqi.medium"
        case .horizon:          return "mountain.2"
        case .livingEarth:      return "globe.asia.australia"
        case .celestialSphere:  return "circle.hexagongrid"
        case .liveSun:          return "sun.max"
        case .solarSystem:      return "atom"
        case .deepSpaceGallery: return "sparkles"
        case .retroTerminal:    return "terminal"
        }
    }

    public var requiresProForLiveFeeds: Bool {
        switch self {
        case .liveSun, .deepSpaceGallery: return false
        default: return false
        }
    }
}

public enum RefreshCadence: String, CaseIterable, Codable, Sendable, Identifiable {
    case fps60
    case fps30
    case fps15
    case every1m
    case every5m
    case every10m
    case every15m
    case every30m
    case every1h
    case every6h
    case daily24h

    public var id: String { rawValue }

    public var labelEn: String {
        switch self {
        case .fps60:    return "60 FPS (Smooth)"
        case .fps30:    return "30 FPS (Balanced)"
        case .fps15:    return "15 FPS (Low Power)"
        case .every1m:  return "Every 1 min"
        case .every5m:  return "Every 5 min"
        case .every10m: return "Every 10 min"
        case .every15m: return "Every 15 min"
        case .every30m: return "Every 30 min"
        case .every1h:  return "Every 1 hour"
        case .every6h:  return "Every 6 hours"
        case .daily24h: return "Every 24 hours"
        }
    }

    public var labelKo: String {
        switch self {
        case .fps60:    return "60 FPS (부드러움)"
        case .fps30:    return "30 FPS (균형)"
        case .fps15:    return "15 FPS (절전)"
        case .every1m:  return "1분마다 (초절전)"
        case .every5m:  return "5분마다"
        case .every10m: return "10분마다"
        case .every15m: return "15분마다"
        case .every30m: return "30분마다"
        case .every1h:  return "1시간마다"
        case .every6h:  return "6시간마다"
        case .daily24h: return "24시간마다"
        }
    }

    public var isPeriodicTimerMode: Bool {
        switch self {
        case .fps60, .fps30, .fps15: return false
        default: return true
        }
    }

    public var preferredFramesPerSecond: Int {
        switch self {
        case .fps60: return 60
        case .fps30: return 30
        case .fps15: return 15
        default: return 1
        }
    }

    public var timerIntervalSeconds: TimeInterval {
        switch self {
        case .fps60:    return 1.0 / 60.0
        case .fps30:    return 1.0 / 30.0
        case .fps15:    return 1.0 / 15.0
        case .every1m:  return 60
        case .every5m:  return 300
        case .every10m: return 600
        case .every15m: return 900
        case .every30m: return 1800
        case .every1h:  return 3600
        case .every6h:  return 21600
        case .daily24h: return 86400
        }
    }

    /// Maps MacSuite's SkyObservatoryFPS setting cleanly to a Metal RefreshCadence.
    static func from(fps: SkyObservatoryFPS) -> RefreshCadence {
        switch fps {
        case .fluid: return .fps60
        case .smooth, .balanced: return .fps30
        case .powerSaver: return .fps15
        case .everyOneMinute: return .every1m
        case .everyFiveMinutes: return .every5m
        case .everyTenMinutes: return .every10m
        case .everyFifteenMinutes: return .every15m
        case .everyThirtyMinutes: return .every30m
        case .everyOneHour: return .every1h
        case .everySixHours: return .every6h
        case .everyTwentyFourHours: return .daily24h
        }
    }

    /// Respect macOS thermal state so wallpapers never drain batteries or fail App Review Guideline 2.4.1.
    public func effectiveFPS(thermalState: ProcessInfo.ThermalState, lowPowerMode: Bool) -> Int {
        if lowPowerMode || thermalState == .critical {
            return 1
        }
        switch thermalState {
        case .serious:
            return min(preferredFramesPerSecond, 15)
        case .fair:
            return min(preferredFramesPerSecond, 30)
        default:
            return preferredFramesPerSecond
        }
    }
}

public enum HorizonTerrainStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case realDEM
    case mountains
    case city
    case sea
    case none

    public var id: String { rawValue }

    public var labelKo: String {
        switch self {
        case .realDEM:   return "실제 55 km 지형 (Copernicus DEM)"
        case .mountains: return "산 능선 (오프라인)"
        case .city:      return "도시 실루엣"
        case .sea:       return "수평선 바다"
        case .none:      return "지평선 숨김"
        }
    }

    public var labelEn: String {
        switch self {
        case .realDEM:   return "Real 55 km Terrain (Copernicus DEM)"
        case .mountains: return "Mountain Ridges"
        case .city:      return "City Skyline"
        case .sea:       return "Open Ocean"
        case .none:      return "Hidden"
        }
    }
}

public struct CameraState: Codable, Sendable, Equatable {
    public var yawDeg: Double     // Horizon azimuth or orbit longitude
    public var pitchDeg: Double   // Elevation or orbit latitude
    public var zoom: Double       // 0.4 ... 3.5

    public init(yawDeg: Double, pitchDeg: Double, zoom: Double) {
        self.yawDeg = yawDeg
        self.pitchDeg = pitchDeg
        self.zoom = zoom
    }

    public static func defaultCamera(for mode: ObservatoryMode) -> CameraState {
        switch mode {
        case .particleChamber:  return CameraState(yawDeg: 0.0, pitchDeg: 0.0, zoom: 1.0)
        case .horizon:          return CameraState(yawDeg: 180.0, pitchDeg: 22.0, zoom: 1.0)
        case .livingEarth:      return CameraState(yawDeg: 127.0, pitchDeg: 28.0, zoom: 1.0)
        case .celestialSphere:  return CameraState(yawDeg: 140.0, pitchDeg: 22.0, zoom: 1.0)
        case .solarSystem:      return CameraState(yawDeg: 35.0, pitchDeg: 36.0, zoom: 1.0)
        case .liveSun:          return CameraState(yawDeg: 0.0, pitchDeg: 0.0, zoom: 1.0)
        case .deepSpaceGallery: return CameraState(yawDeg: 0.0, pitchDeg: 0.0, zoom: 1.0)
        case .retroTerminal:    return CameraState(yawDeg: 180.0, pitchDeg: 45.0, zoom: 1.0)
        }
    }
}

public enum EarthSensorMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case natural
    case nightVision
    case thermalFLIR
    case noir

    public var id: String { rawValue }

    public var labelKo: String {
        switch self {
        case .natural:     return "자연색 (실사)"
        case .nightVision: return "야간 투시 (NVG)"
        case .thermalFLIR: return "열화상 (FLIR)"
        case .noir:        return "누아르 (전술 흑백)"
        }
    }

    public var labelEn: String {
        switch self {
        case .natural:     return "Natural"
        case .nightVision: return "Night Vision (NVG)"
        case .thermalFLIR: return "Thermal (FLIR)"
        case .noir:        return "Noir"
        }
    }

    public var shaderCode: Float {
        switch self {
        case .natural:     return 0
        case .nightVision: return 1
        case .thermalFLIR: return 2
        case .noir:        return 3
        }
    }
}

@MainActor
@Observable
public final class MeridianSettings {
    public static let shared = MeridianSettings()

    private let defaults = UserDefaults.standard
    private let storageKey = "com.wmyung.macsuite.skyObservatory.v2"

    public struct Snapshot: Codable, Sendable, Equatable {
        public var mode: ObservatoryMode = .horizon
        public var liveWallpaperEnabled: Bool = false
        public var coverAllDisplays: Bool = true
        public var pauseOnFullscreenPerDisplay: Bool = true
        public var pauseOnBatteryLowPower: Bool = true
        public var refreshCadence: RefreshCadence = .fps30

        public var cityID: String = "seoul"
        public var customLatDeg: Double = 37.5665
        public var customLonDeg: Double = 126.9780
        public var customNameKo: String = ""
        public var customNameEn: String = ""
        public var customTimeZoneID: String = ""
        public var useCustomCoords: Bool = false

        public var terrainStyle: HorizonTerrainStyle = .realDEM
        public var solarChannel: LiveSolarChannel = .sdoAIA171
        public var earthSatellite: LiveEarthSatellite = .composite3D
        public var galleryIndex: Int = 0
        public var galleryRotationSeconds: Double = 300
        public var galleryKenBurns: Bool = true
        public var autoCycleModes: Bool = false
        public var autoCycleIntervalSeconds: Double = 900

        // Rich Observatory Atlas & v2.0 Contemplation Toggles
        public var showStarLabels: Bool = true
        public var showConstellationLines: Bool = true
        public var showConstellationLabels: Bool = true
        public var showAsterisms: Bool = true
        public var showDSOLabels: Bool = true
        public var showPlanetLabels: Bool = true
        public var showMilkyWay: Bool = true
        public var showLiveAurora: Bool = true
        public var showISSTrack: Bool = true
        public var showTelemetryHUD: Bool = true
        public var showAtmosphericTwinkle: Bool = true
        public var showDepthClock: Bool = true
        public var showEarthEvents: Bool = true
        public var showLiveClouds: Bool = true
        public var showEarthAtmosphere: Bool = true
        public var showEarthFlights: Bool = true
        public var showEarthShips: Bool = true
        public var showEarthConflicts: Bool = true
        public var earthSensorMode: EarthSensorMode = .natural
        public var enableTimelapseMotion: Bool = true
        public var enableCosmicAlerts: Bool = false   // Genuine opt-in: never prompts notifications unasked
        public var zenDriftMode: Bool = false
        public var redNightVision: Bool = false
        public var lightPollutionLevel: Double = 0.25 // 0 = pristine dark sky, 1 = urban
        public var labelDensity: Double = 0.85
        public var horizonFovDeg: Double = 68.0        // 42...105 deg vertical FOV (wide screens expand horizontally without stretching)
        public var starBrightness: Double = 1.0        // 0.5...1.8 star brightness multiplier

        // Global 10-language preference (defaults to automatic macOS system language detection)
        public var language: MeridianLanguage = .system
        public var preferKorean: Bool {
            get { language.resolved == .ko }
            set { language = newValue ? .ko : .en }
        }

        // Time machine
        public var timeOffsetSeconds: Double = 0
        public var timeSpeedMultiplier: Double = 1.0
        public var isTimePaused: Bool = false
        public var pausedAnchorDate: Date? = nil

        // Soundscape
        public var soundscapeEnabled: Bool = false
        public var soundscapeVolume: Float = 0.35
        public var solarWindSonification: Bool = true
        public var sleepTimerMinutes: Int = 0

        // Per-mode WYSIWYG camera persistence
        public var cameras: [String: CameraState] = [:]

        public init() {}

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Snapshot()
            mode = try c.decodeIfPresent(ObservatoryMode.self, forKey: .mode) ?? d.mode
            liveWallpaperEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveWallpaperEnabled) ?? d.liveWallpaperEnabled
            coverAllDisplays = true
            pauseOnFullscreenPerDisplay = try c.decodeIfPresent(Bool.self, forKey: .pauseOnFullscreenPerDisplay) ?? d.pauseOnFullscreenPerDisplay
            pauseOnBatteryLowPower = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBatteryLowPower) ?? d.pauseOnBatteryLowPower
            refreshCadence = try c.decodeIfPresent(RefreshCadence.self, forKey: .refreshCadence) ?? d.refreshCadence
            cityID = try c.decodeIfPresent(String.self, forKey: .cityID) ?? d.cityID
            customLatDeg = try c.decodeIfPresent(Double.self, forKey: .customLatDeg) ?? d.customLatDeg
            customLonDeg = try c.decodeIfPresent(Double.self, forKey: .customLonDeg) ?? d.customLonDeg
            customNameKo = try c.decodeIfPresent(String.self, forKey: .customNameKo) ?? d.customNameKo
            customNameEn = try c.decodeIfPresent(String.self, forKey: .customNameEn) ?? d.customNameEn
            customTimeZoneID = try c.decodeIfPresent(String.self, forKey: .customTimeZoneID) ?? d.customTimeZoneID
            useCustomCoords = try c.decodeIfPresent(Bool.self, forKey: .useCustomCoords) ?? d.useCustomCoords
            terrainStyle = try c.decodeIfPresent(HorizonTerrainStyle.self, forKey: .terrainStyle) ?? d.terrainStyle
            solarChannel = try c.decodeIfPresent(LiveSolarChannel.self, forKey: .solarChannel) ?? d.solarChannel
            earthSatellite = try c.decodeIfPresent(LiveEarthSatellite.self, forKey: .earthSatellite) ?? d.earthSatellite
            galleryIndex = try c.decodeIfPresent(Int.self, forKey: .galleryIndex) ?? d.galleryIndex
            galleryRotationSeconds = try c.decodeIfPresent(Double.self, forKey: .galleryRotationSeconds) ?? d.galleryRotationSeconds
            galleryKenBurns = try c.decodeIfPresent(Bool.self, forKey: .galleryKenBurns) ?? d.galleryKenBurns
            autoCycleModes = try c.decodeIfPresent(Bool.self, forKey: .autoCycleModes) ?? d.autoCycleModes
            autoCycleIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .autoCycleIntervalSeconds) ?? d.autoCycleIntervalSeconds
            showStarLabels = try c.decodeIfPresent(Bool.self, forKey: .showStarLabels) ?? d.showStarLabels
            showConstellationLines = try c.decodeIfPresent(Bool.self, forKey: .showConstellationLines) ?? d.showConstellationLines
            showConstellationLabels = try c.decodeIfPresent(Bool.self, forKey: .showConstellationLabels) ?? d.showConstellationLabels
            showAsterisms = try c.decodeIfPresent(Bool.self, forKey: .showAsterisms) ?? d.showAsterisms
            showDSOLabels = try c.decodeIfPresent(Bool.self, forKey: .showDSOLabels) ?? d.showDSOLabels
            showPlanetLabels = try c.decodeIfPresent(Bool.self, forKey: .showPlanetLabels) ?? d.showPlanetLabels
            showMilkyWay = try c.decodeIfPresent(Bool.self, forKey: .showMilkyWay) ?? d.showMilkyWay
            showLiveAurora = try c.decodeIfPresent(Bool.self, forKey: .showLiveAurora) ?? d.showLiveAurora
            showISSTrack = try c.decodeIfPresent(Bool.self, forKey: .showISSTrack) ?? d.showISSTrack
            showTelemetryHUD = try c.decodeIfPresent(Bool.self, forKey: .showTelemetryHUD) ?? d.showTelemetryHUD
            showAtmosphericTwinkle = try c.decodeIfPresent(Bool.self, forKey: .showAtmosphericTwinkle) ?? d.showAtmosphericTwinkle
            showDepthClock = try c.decodeIfPresent(Bool.self, forKey: .showDepthClock) ?? d.showDepthClock
            showEarthEvents = try c.decodeIfPresent(Bool.self, forKey: .showEarthEvents) ?? d.showEarthEvents
            showLiveClouds = try c.decodeIfPresent(Bool.self, forKey: .showLiveClouds) ?? d.showLiveClouds
            showEarthAtmosphere = try c.decodeIfPresent(Bool.self, forKey: .showEarthAtmosphere) ?? d.showEarthAtmosphere
            showEarthFlights = try c.decodeIfPresent(Bool.self, forKey: .showEarthFlights) ?? d.showEarthFlights
            showEarthShips = try c.decodeIfPresent(Bool.self, forKey: .showEarthShips) ?? d.showEarthShips
            showEarthConflicts = try c.decodeIfPresent(Bool.self, forKey: .showEarthConflicts) ?? d.showEarthConflicts
            earthSensorMode = try c.decodeIfPresent(EarthSensorMode.self, forKey: .earthSensorMode) ?? d.earthSensorMode
            enableTimelapseMotion = try c.decodeIfPresent(Bool.self, forKey: .enableTimelapseMotion) ?? d.enableTimelapseMotion
            enableCosmicAlerts = try c.decodeIfPresent(Bool.self, forKey: .enableCosmicAlerts) ?? d.enableCosmicAlerts
            zenDriftMode = try c.decodeIfPresent(Bool.self, forKey: .zenDriftMode) ?? d.zenDriftMode
            redNightVision = try c.decodeIfPresent(Bool.self, forKey: .redNightVision) ?? d.redNightVision
            lightPollutionLevel = try c.decodeIfPresent(Double.self, forKey: .lightPollutionLevel) ?? d.lightPollutionLevel
            labelDensity = try c.decodeIfPresent(Double.self, forKey: .labelDensity) ?? d.labelDensity
            horizonFovDeg = min(105.0, max(42.0, try c.decodeIfPresent(Double.self, forKey: .horizonFovDeg) ?? d.horizonFovDeg))
            starBrightness = min(1.8, max(0.5, try c.decodeIfPresent(Double.self, forKey: .starBrightness) ?? d.starBrightness))
            language = try c.decodeIfPresent(MeridianLanguage.self, forKey: .language) ?? d.language
            timeOffsetSeconds = try c.decodeIfPresent(Double.self, forKey: .timeOffsetSeconds) ?? d.timeOffsetSeconds
            timeSpeedMultiplier = try c.decodeIfPresent(Double.self, forKey: .timeSpeedMultiplier) ?? d.timeSpeedMultiplier
            isTimePaused = try c.decodeIfPresent(Bool.self, forKey: .isTimePaused) ?? d.isTimePaused
            pausedAnchorDate = try c.decodeIfPresent(Date.self, forKey: .pausedAnchorDate) ?? d.pausedAnchorDate
            soundscapeEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundscapeEnabled) ?? d.soundscapeEnabled
            soundscapeVolume = try c.decodeIfPresent(Float.self, forKey: .soundscapeVolume) ?? d.soundscapeVolume
            solarWindSonification = try c.decodeIfPresent(Bool.self, forKey: .solarWindSonification) ?? d.solarWindSonification
            sleepTimerMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepTimerMinutes) ?? d.sleepTimerMinutes
            cameras = try c.decodeIfPresent([String: CameraState].self, forKey: .cameras) ?? d.cameras
        }
    }

    /// Temporarily suspends writing mutations to UserDefaults (used by headless `--render-verify` so real user preferences are untouched).
    public var isPersistenceSuspended: Bool = false

    public var state: Snapshot {
        didSet {
            if !isPersistenceSuspended {
                persist()
            }
        }
    }

    private init() {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) {
            self.state = decoded
        } else if let legacy = defaults.data(forKey: "com.meridiansky.settings.v1"),
                  let decoded = try? JSONDecoder().decode(Snapshot.self, from: legacy) {
            self.state = decoded
        } else {
            self.state = Snapshot()
        }
    }

    public var currentCity: CityEntry {
        if state.useCustomCoords {
            let trimmedKo = state.customNameKo.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedEn = state.customNameEn.trimmingCharacters(in: .whitespacesAndNewlines)
            let district = MacSuiteLocationSupport.nearestKoreanDistrict(latitude: state.customLatDeg, longitude: state.customLonDeg)
            let ko = !trimmedKo.isEmpty
                ? trimmedKo
                : (district?.nameKo ?? String(format: "%.2f°, %.2f°", state.customLatDeg, state.customLonDeg))
            let en = !trimmedEn.isEmpty
                ? trimmedEn
                : (district?.nameEn ?? String(format: "%.2f°, %.2f°", state.customLatDeg, state.customLonDeg))
            return CityEntry(
                id: district?.id ?? "custom",
                en: en,
                ko: ko,
                country: district != nil ? "KR" : "",
                lat: state.customLatDeg,
                lon: state.customLonDeg,
                elev: 40
            )
        }
        return CatalogRepository.shared.cities.first(where: { $0.id == state.cityID })
            ?? CatalogRepository.shared.cities.first!
    }

    public var effectiveDate: Date {
        if state.isTimePaused, let anchor = state.pausedAnchorDate {
            return anchor
        }
        return Date().addingTimeInterval(state.timeOffsetSeconds)
    }

    public func toggleTimePaused() {
        if state.isTimePaused {
            if let anchor = state.pausedAnchorDate {
                state.timeOffsetSeconds = anchor.timeIntervalSinceNow
            }
            state.pausedAnchorDate = nil
            state.isTimePaused = false
        } else {
            state.pausedAnchorDate = effectiveDate
            state.isTimePaused = true
        }
    }

    public func shiftTime(by seconds: TimeInterval) {
        if state.isTimePaused, let anchor = state.pausedAnchorDate {
            state.pausedAnchorDate = anchor.addingTimeInterval(seconds)
        } else {
            state.timeOffsetSeconds += seconds
        }
    }

    public func camera(for mode: ObservatoryMode) -> CameraState {
        state.cameras[mode.rawValue] ?? CameraState.defaultCamera(for: mode)
    }

    public func setCamera(_ cam: CameraState, for mode: ObservatoryMode) {
        var clamped = cam
        clamped.yawDeg = EphemerisEngine.normDeg(cam.yawDeg)
        clamped.pitchDeg = max(-85.0, min(85.0, cam.pitchDeg))
        clamped.zoom = max(0.45, min(3.5, cam.zoom))
        state.cameras[mode.rawValue] = clamped
    }

    public func resetCamera(for mode: ObservatoryMode) {
        state.cameras[mode.rawValue] = CameraState.defaultCamera(for: mode)
    }

    public func jumpToNow() {
        state.timeOffsetSeconds = 0
        state.timeSpeedMultiplier = 1.0
        state.isTimePaused = false
        state.pausedAnchorDate = nil
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(state) {
            defaults.set(encoded, forKey: storageKey)
        }
    }
}
