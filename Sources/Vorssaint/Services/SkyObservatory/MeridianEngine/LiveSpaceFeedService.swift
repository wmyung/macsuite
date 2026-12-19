// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

public struct CloseApproachEvent: Sendable, Identifiable, Hashable {
    public let id: String
    public let designation: String
    public let closeApproachDate: String
    public let distanceAU: Double
    public let velocityKmS: Double
    public let absMagnitudeH: Double

    public var lunarDistances: Double {
        distanceAU * 389.172 // 1 AU = 389.172 mean lunar distances
    }
}

public struct FireballEvent: Sendable, Identifiable, Hashable {
    public let id: String
    public let date: String
    public let energyKt: Double
    public let latDeg: Double
    public let lonDeg: Double
    public let altitudeKm: Double?
    public let velocityKmS: Double?
}

public struct ScoutCandidate: Sendable, Identifiable, Hashable {
    public let id: String
    public let objectName: String
    public let neoScore: Int
    public let vMag: Double
    public let moidAU: Double?
}

public struct SpaceWeatherAlert: Sendable, Identifiable, Hashable {
    public let id: String
    public let issueTime: String
    public let summary: String
}

/// Real-time seismic event from USGS Earthquake Hazards Program (US Gov Public Domain).
public struct EarthquakeEvent: Sendable, Identifiable, Hashable {
    public let id: String
    public let magnitude: Double
    public let place: String
    public let latDeg: Double
    public let lonDeg: Double
    public let depthKm: Double
    public let time: Date
    public let tsunami: Bool
}

/// Real-time active Earth natural phenomenon from NASA EONET v3 (US Gov Public Domain).
public struct NaturalEarthEvent: Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let categoryID: String   // volcanoes, severeStorms, wildfires, seaLakeIce, dustHaze, etc.
    public let categoryTitle: String
    public let latDeg: Double
    public let lonDeg: Double
    public let dateISO: String
}

/// Unified "Right Now" contemplation card across all 7 cosmic scales (10^-15 m to 10^26 m).
public struct LiveWorldMoment: Sendable, Identifiable, Hashable {
    public let id: String
    public let scaleLabel: String        // "10⁻¹⁵ m", "10⁴ m", "10⁷ m", "10⁹ m", "10¹² m", "10²⁶ m"
    public let categoryEn: String
    public let categoryKo: String
    public let titleEn: String
    public let titleKo: String
    public let detailEn: String
    public let detailKo: String
    public let targetMode: ObservatoryMode
    public let targetLatDeg: Double?
    public let targetLonDeg: Double?
    public let targetRADeg: Double?
    public let targetDecDeg: Double?
    public let accentHex: String
}

/// 360 x 181 global aurora probability grid (0...100) from NOAA SWPC OVATION.
public struct AuroraOvationGrid: Sendable {
    public let observationTime: String
    public let forecastTime: String
    /// Flattened [latIdx * 360 + lonIdx], latIdx 0 = -90°, 180 = +90°; lonIdx 0 = 0°, 359 = 359°.
    public let probabilities: [UInt8]
    public let maxProbability: UInt8
}

public struct SpaceWeatherSnapshot: Sendable {
    public let fetchedAt: Date
    public let health: FeedHealthStatus
    public let kpHealth: FeedHealthStatus
    public let windHealth: FeedHealthStatus
    public let magHealth: FeedHealthStatus
    public let flareHealth: FeedHealthStatus
    public let auroraHealth: FeedHealthStatus
    public let particleHealth: FeedHealthStatus

    public let kpValue: Double?
    public let kpTimestamp: String
    public let solarWindSpeedValue: Double?
    public let solarWindDensityValue: Double?
    public let bzValue: Double?
    public let btValue: Double?
    public let latestFlareClass: String?
    public let latestFlareTime: String
    public let protonFlux10MeV: Double?       // NOAA GOES >=10 MeV integral proton flux (pfu)
    public let electronFlux2MeV: Double?      // NOAA GOES >=2 MeV relativistic electron flux (pfu)
    public let radioBlackoutScale: String     // R0..R5 or —
    public let solarRadiationScale: String    // S0..S5 or —
    public let geomagneticScale: String       // G0..G5 or —
    public let alerts: [SpaceWeatherAlert]
    public let auroraGrid: AuroraOvationGrid?

    /// Physical baseline accessors strictly for GPU shader rendering (UI reads optional values honestly).
    public var kpIndex: Double { kpValue ?? 2.0 }
    public var solarWindSpeedKmS: Double { solarWindSpeedValue ?? 380.0 }
    public var solarWindDensity: Double { solarWindDensityValue ?? 4.5 }
    public var bzNT: Double { bzValue ?? 0.0 }
    public var btNT: Double { btValue ?? 5.0 }
    public var protonFluxGPU: Double { protonFlux10MeV ?? 0.25 }
    public var electronFluxGPU: Double { electronFlux2MeV ?? 120.0 }

    public static let offlineBaseline = SpaceWeatherSnapshot(
        fetchedAt: Date(),
        health: .offline,
        kpHealth: .offline,
        windHealth: .offline,
        magHealth: .offline,
        flareHealth: .offline,
        auroraHealth: .offline,
        particleHealth: .offline,
        kpValue: nil,
        kpTimestamp: "—",
        solarWindSpeedValue: nil,
        solarWindDensityValue: nil,
        bzValue: nil,
        btValue: nil,
        latestFlareClass: nil,
        latestFlareTime: "—",
        protonFlux10MeV: nil,
        electronFlux2MeV: nil,
        radioBlackoutScale: "—",
        solarRadiationScale: "—",
        geomagneticScale: "—",
        alerts: [],
        auroraGrid: nil
    )

    public static func aggregateHealth(coreStatuses: [FeedHealthStatus]) -> FeedHealthStatus {
        guard !coreStatuses.isEmpty else { return .offline }
        if coreStatuses.allSatisfy({ $0 == .live }) { return .live }
        if coreStatuses.allSatisfy({ $0 == .offline }) { return .offline }
        if coreStatuses.allSatisfy({ $0 == .live || $0 == .cached }) { return .cached }
        return .stale // Partial degradation reported honestly as STALE, never LIVE
    }
}

public struct LiveCosmosBundle: Sendable {
    public var spaceWeather: SpaceWeatherSnapshot = .offlineBaseline
    public var closeApproaches: [CloseApproachEvent] = []
    public var fireballs: [FireballEvent] = []
    public var scoutCandidates: [ScoutCandidate] = []
    public var earthquakes: [EarthquakeEvent] = []
    public var naturalEvents: [NaturalEarthEvent] = []
    public var globalTelemetry: GlobalEarthTelemetryBundle = .empty
    public var issVectors: [ISSStateVector] = []
    public var issHealth: FeedHealthStatus = .offline
    public var jplHealth: FeedHealthStatus = .offline
    public var earthPulseHealth: FeedHealthStatus = .offline
    public var lastFullSync: Date?

    public init(
        spaceWeather: SpaceWeatherSnapshot = .offlineBaseline,
        closeApproaches: [CloseApproachEvent] = [],
        fireballs: [FireballEvent] = [],
        scoutCandidates: [ScoutCandidate] = [],
        earthquakes: [EarthquakeEvent] = [],
        naturalEvents: [NaturalEarthEvent] = [],
        globalTelemetry: GlobalEarthTelemetryBundle = .empty,
        issVectors: [ISSStateVector] = [],
        issHealth: FeedHealthStatus = .offline,
        jplHealth: FeedHealthStatus = .offline,
        earthPulseHealth: FeedHealthStatus = .offline,
        lastFullSync: Date? = nil
    ) {
        self.spaceWeather = spaceWeather
        self.closeApproaches = closeApproaches
        self.fireballs = fireballs
        self.scoutCandidates = scoutCandidates
        self.earthquakes = earthquakes
        self.naturalEvents = naturalEvents
        self.globalTelemetry = globalTelemetry
        self.issVectors = issVectors
        self.issHealth = issHealth
        self.jplHealth = jplHealth
        self.earthPulseHealth = earthPulseHealth
        self.lastFullSync = lastFullSync
    }

    /// Builds a curated live stream of real phenomena happening right now across every cosmic scale
    /// from 10^-15 m subatomic GOES particles to 10^26 m deep universe.
    public func buildLiveWorldMoments(city: CityEntry, issPos: ISSLivePosition, nextPass: ISSPassPrediction?) -> [LiveWorldMoment] {
        var out: [LiveWorldMoment] = []
        let sw = spaceWeather

        // 1. 10^-15 m Subatomic / Particle Pulse (NOAA GOES Detectors)
        let pStr = sw.protonFlux10MeV.map { String(format: "%.2f pfu", $0) } ?? "—"
        let eStr = sw.electronFlux2MeV.map { String(format: "%.0f pfu", $0) } ?? "—"
        out.append(LiveWorldMoment(
            id: "moment-particle",
            scaleLabel: "10⁻¹⁵ m",
            categoryEn: "SUBATOMIC · GOES PARTICLE PULSE",
            categoryKo: "미시 입자 · GOES 우주입자",
            titleEn: "Protons \(pStr) · Relativistic e⁻ \(eStr)",
            titleKo: "태양 양성자 \(pStr) · 고에너지 전자 \(eStr)",
            detailEn: "~65 billion solar neutrinos pass through each cm² of your hand every second while GOES monitors live space radiation.",
            detailKo: "지금 1초마다 약 650억 개의 태양 중성미자가 손끝을 스치며, 정지궤도 GOES가 실시간 입자 흐름을 기록 중입니다.",
            targetMode: .particleChamber,
            targetLatDeg: nil, targetLonDeg: nil, targetRADeg: nil, targetDecDeg: nil,
            accentHex: "79C0FF"
        ))

        // 2. 10^7 m Earth Crust Right Now (USGS Latest Significant / Recent Tremor)
        if let eq = earthquakes.first {
            let mins = max(1, Int(Date().timeIntervalSince(eq.time) / 60.0))
            let ageEn = mins < 60 ? "\(mins)m ago" : "\(mins / 60)h ago"
            let ageKo = mins < 60 ? "\(mins)분 전" : "\(mins / 60)시간 전"
            out.append(LiveWorldMoment(
                id: "moment-eq-\(eq.id)",
                scaleLabel: "10⁷ m",
                categoryEn: "LIVING EARTH · USGS SEISMIC PULSE",
                categoryKo: "지구 지각 · USGS 실시간 지진",
                titleEn: String(format: "M%.1f · %@", eq.magnitude, eq.place),
                titleKo: String(format: "규모 M%.1f · %@", eq.magnitude, eq.place),
                detailEn: String(format: "Depth %.0f km · %@ · Tap to rotate Earth directly to epicenter.", eq.depthKm, ageEn),
                detailKo: String(format: "깊이 %.0f km · %@ · 클릭하면 지구본이 진앙으로 회전합니다.", eq.depthKm, ageKo),
                targetMode: .livingEarth,
                targetLatDeg: eq.latDeg, targetLonDeg: eq.lonDeg, targetRADeg: nil, targetDecDeg: nil,
                accentHex: "F0883E"
            ))
        }

        // 3. 10^7 m Active Earth Phenomena (NASA EONET Volcano / Storm / Wildfire)
        if let ev = naturalEvents.first(where: { $0.categoryID == "volcanoes" || $0.categoryID == "severeStorms" }) ?? naturalEvents.first {
            out.append(LiveWorldMoment(
                id: "moment-eonet-\(ev.id)",
                scaleLabel: "10⁷ m",
                categoryEn: "NASA EONET · \(ev.categoryTitle.uppercased())",
                categoryKo: "NASA 지구 관측 · \(ev.categoryTitle)",
                titleEn: ev.title,
                titleKo: ev.title,
                detailEn: String(format: "Active right now at %.1f°, %.1f° · Tap to view on 3D Living Earth.", ev.latDeg, ev.lonDeg),
                detailKo: String(format: "현재 활동 중 (%.1f°, %.1f°) · 클릭해 3D 지구에서 살펴보세요.", ev.latDeg, ev.lonDeg),
                targetMode: .livingEarth,
                targetLatDeg: ev.latDeg, targetLonDeg: ev.lonDeg, targetRADeg: nil, targetDecDeg: nil,
                accentHex: "E06C75"
            ))
        }

        // 4. 10^7 m Orbital Outpost — Live ISS
        let issSubEn: String
        let issSubKo: String
        if let p = nextPass {
            let df = DateFormatter(); df.dateFormat = "HH:mm"
            issSubEn = String(format: "Currently %.0f km high · Next pass over %@ at %@ (peak %.0f°).", issPos.altitudeKm, city.en, df.string(from: p.maxElevationTime), p.maxElevationDeg)
            issSubKo = String(format: "현재 고도 %.0f km 비행 중 · %@ 다음 통과 %@ (최대 %.0f°).", issPos.altitudeKm, city.ko, df.string(from: p.maxElevationTime), p.maxElevationDeg)
        } else {
            issSubEn = String(format: "Flying at %.2f km/s (%.1f°, %.1f°) · Tap to track.", issPos.speedKmS, issPos.latitudeDeg, issPos.longitudeDeg)
            issSubKo = String(format: "초속 %.2f km 비행 중 (%.1f°, %.1f°) · 클릭해 추적.", issPos.speedKmS, issPos.latitudeDeg, issPos.longitudeDeg)
        }
        out.append(LiveWorldMoment(
            id: "moment-iss",
            scaleLabel: "10⁷ m",
            categoryEn: "LOW EARTH ORBIT · NASA ISS",
            categoryKo: "지구 저궤도 · 국제우주정거장",
            titleEn: String(format: "ISS Live · %.1f°, %.1f°", issPos.latitudeDeg, issPos.longitudeDeg),
            titleKo: String(format: "ISS 실시간 위치 · %.1f°, %.1f°", issPos.latitudeDeg, issPos.longitudeDeg),
            detailEn: issSubEn,
            detailKo: issSubKo,
            targetMode: .livingEarth,
            targetLatDeg: issPos.latitudeDeg, targetLonDeg: issPos.longitudeDeg, targetRADeg: nil, targetDecDeg: nil,
            accentHex: "56D4DD"
        ))

        // 5. 10^9 m Live Sun & Solar Wind
        let swStr = sw.solarWindSpeedValue.map { "\(Int($0)) km/s" } ?? "—"
        let kpStr = sw.kpValue.map { String(format: "Kp %.1f (%@)", $0, sw.geomagneticScale) } ?? "Kp —"
        let flStr = sw.latestFlareClass ?? "Quiet"
        out.append(LiveWorldMoment(
            id: "moment-sun",
            scaleLabel: "10⁹ m",
            categoryEn: "HELIOSPHERE · LIVE SOLAR TIMELAPSE",
            categoryKo: "태양권 · 실시간 태양 코로나",
            titleEn: "Solar Wind \(swStr) · \(kpStr) · Flare \(flStr)",
            titleKo: "태양풍 \(swStr) · \(kpStr) · 플레어 \(flStr)",
            detailEn: "Watch the last 24 hours of boiling solar corona & SWFO-L1 coronagraph eruptions in motion.",
            detailKo: "최근 24시간 동안 요동친 태양 코로나와 코로나그래프를 타임랩스로 감상하세요.",
            targetMode: .liveSun,
            targetLatDeg: nil, targetLonDeg: nil, targetRADeg: nil, targetDecDeg: nil,
            accentHex: "D9B882"
        ))

        // 6. 10^12 m Solar System — Closest JPL Near-Earth Asteroid
        if let cad = closeApproaches.first {
            out.append(LiveWorldMoment(
                id: "moment-cad-\(cad.id)",
                scaleLabel: "10¹² m",
                categoryEn: "SOLAR SYSTEM · JPL NEAR-EARTH OBJECT",
                categoryKo: "태양계 · JPL 근지구 소행성",
                titleEn: String(format: "Asteroid %@ · %.1f Lunar Dist", cad.designation, cad.lunarDistances),
                titleKo: String(format: "소행성 %@ · 달 거리의 %.1f배", cad.designation, cad.lunarDistances),
                detailEn: String(format: "Cruising at %.1f km/s on %@ · Open 3D Solar System Orrery.", cad.velocityKmS, cad.closeApproachDate),
                detailKo: String(format: "초속 %.1f km 통과 (%@) · 3D 태양계 오러리로 보기.", cad.velocityKmS, cad.closeApproachDate),
                targetMode: .solarSystem,
                targetLatDeg: nil, targetLonDeg: nil, targetRADeg: nil, targetDecDeg: nil,
                accentHex: "D9B882"
            ))
        }

        // 7. 10^26 m Deep Universe Contemplation
        out.append(LiveWorldMoment(
            id: "moment-deep-space",
            scaleLabel: "10²⁶ m",
            categoryEn: "DEEP UNIVERSE · WEBB & HUBBLE",
            categoryKo: "심우주 · 제임스웹 & 허블",
            titleEn: "Light from Millions to Billions of Years Ago",
            titleKo: "수백만~수십억 년 전 출발한 빛",
            detailEn: "Enter Zen Drift mode with 4K NASA & ESA/Webb deep-space masterpieces and pin directly to your desktop.",
            detailKo: "4K 제임스웹·허블 심우주 갤러리를 감상하고, 원하는 장면을 바탕화면·잠금화면으로 바로 적용해 보세요.",
            targetMode: .deepSpaceGallery,
            targetLatDeg: nil, targetLonDeg: nil, targetRADeg: nil, targetDecDeg: nil,
            accentHex: "B8A1F5"
        ))

        return out
    }
}

/// Fetches and validates live US Federal Public Domain Earth & astronomical telemetry from
/// NOAA SWPC (Space Weather + GOES Subatomic Particles), USGS Earthquakes, NASA EONET,
/// NASA ISS S3 OEM, and NASA/JPL CNEOS with polite caching and fail-closed health tracking.
public actor LiveSpaceFeedService {
    public static let shared = LiveSpaceFeedService()

    private let client = AllowlistedHTTPSClient.shared

    private enum Endpoints {
        static let kp = URL(string: "https://services.swpc.noaa.gov/products/noaa-planetary-k-index.json")!
        static let rtswWind = URL(string: "https://services.swpc.noaa.gov/json/rtsw/rtsw_wind_1m.json")!
        static let rtswMag = URL(string: "https://services.swpc.noaa.gov/json/rtsw/rtsw_mag_1m.json")!
        static let xrayFlares = URL(string: "https://services.swpc.noaa.gov/json/goes/primary/xray-flares-latest.json")!
        static let goesProtons = URL(string: "https://services.swpc.noaa.gov/json/goes/primary/integral-protons-1-day.json")!
        static let goesElectrons = URL(string: "https://services.swpc.noaa.gov/json/goes/primary/integral-electrons-1-day.json")!
        static let scales = URL(string: "https://services.swpc.noaa.gov/products/noaa-scales.json")!
        static let alerts = URL(string: "https://services.swpc.noaa.gov/products/alerts.json")!
        static let aurora = URL(string: "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json")!
        static let jplCAD = URL(string: "https://ssd-api.jpl.nasa.gov/cad.api?dist-max=0.05&date-min=now&limit=8")!
        static let jplFireball = URL(string: "https://ssd-api.jpl.nasa.gov/fireball.api?limit=12")!
        static let jplScout = URL(string: "https://ssd-api.jpl.nasa.gov/scout.api")!
        static let usgsDay25 = URL(string: "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson")!
        static let usgsAllHour = URL(string: "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/all_hour.geojson")!
        static let nasaEONET = URL(string: "https://eonet.gsfc.nasa.gov/api/v3/events?status=open&limit=24")!
        static let issOEM = ISSOrbitPropagator.officialNASAOEMURL
    }

    public func refreshAll() async -> LiveCosmosBundle {
        async let swTask = fetchSpaceWeather()
        async let cadTask = fetchCloseApproaches()
        async let fbTask = fetchFireballs()
        async let scoutTask = fetchScout()
        async let eqTask = fetchEarthquakes()
        async let eonetTask = fetchNaturalEvents()
        async let issTask = fetchISSOEM()

        let sw = await swTask
        let (cads, cadHealth) = await cadTask
        let fbs = await fbTask
        let scouts = await scoutTask
        let (eqs, eqHealth) = await eqTask
        let (eonetEvs, eonetHealth) = await eonetTask
        let (issVecs, issH) = await issTask

        let earthPulseH = SpaceWeatherSnapshot.aggregateHealth(coreStatuses: [eqHealth, eonetHealth])

        return LiveCosmosBundle(
            spaceWeather: sw,
            closeApproaches: cads,
            fireballs: fbs,
            scoutCandidates: scouts,
            earthquakes: eqs,
            naturalEvents: eonetEvs,
            issVectors: issVecs,
            issHealth: issH,
            jplHealth: cadHealth,
            earthPulseHealth: earthPulseH,
            lastFullSync: Date()
        )
    }

    public func fetchSpaceWeather() async -> SpaceWeatherSnapshot {
        async let kpRes = try? client.fetch(url: Endpoints.kp, cacheTTL: 300)
        async let windRes = try? client.fetch(url: Endpoints.rtswWind, cacheTTL: 120)
        async let magRes = try? client.fetch(url: Endpoints.rtswMag, cacheTTL: 120)
        async let flareRes = try? client.fetch(url: Endpoints.xrayFlares, cacheTTL: 180)
        async let protonRes = try? client.fetch(url: Endpoints.goesProtons, cacheTTL: 300)
        async let electronRes = try? client.fetch(url: Endpoints.goesElectrons, cacheTTL: 300)
        async let scaleRes = try? client.fetch(url: Endpoints.scales, cacheTTL: 300)
        async let alertRes = try? client.fetch(url: Endpoints.alerts, cacheTTL: 300)
        async let auroraRes = try? client.fetch(url: Endpoints.aurora, cacheTTL: 600)

        let kpData = await kpRes
        let windData = await windRes
        let magData = await magRes
        let flareData = await flareRes
        let protonData = await protonRes
        let electronData = await electronRes
        let scaleData = await scaleRes
        let alertData = await alertRes
        let auroraData = await auroraRes

        // Parse Kp: supports both 2026 NOAA object array [{"time_tag":..., "Kp":2.0}] and legacy 2D array
        var kpVal: Double?
        var kpTime = "—"
        if let d = kpData?.data,
           let obj = try? JSONSerialization.jsonObject(with: d) {
            if let dicts = obj as? [[String: Any]], let last = dicts.last {
                kpTime = (last["time_tag"] as? String) ?? kpTime
                kpVal = parseDouble(last["Kp"]) ?? parseDouble(last["kp_index"])
            } else if let arr = obj as? [[Any]], arr.count > 1, let last = arr.last, last.count >= 2 {
                kpTime = "\(last[0])"
                kpVal = parseDouble(last[1])
            }
        }
        let kpHealth: FeedHealthStatus = (kpVal != nil) ? (kpData?.status ?? .offline) : .offline

        // Parse RTSW 1m wind
        var windSpeed: Double?
        var windDens: Double?
        if let d = windData?.data,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for row in arr {
                if let spd = parseDouble(row["proton_speed"]), spd > 100 && spd < 2500 {
                    windSpeed = spd
                    if let den = parseDouble(row["proton_density"]), den >= 0 { windDens = den }
                    break
                }
            }
        }
        let windHealth: FeedHealthStatus = (windSpeed != nil) ? (windData?.status ?? .offline) : .offline

        // Parse RTSW 1m mag
        var bz: Double?
        var bt: Double?
        if let d = magData?.data,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for row in arr {
                if let bzv = parseDouble(row["bz_gsm"]) {
                    bz = bzv
                    if let btv = parseDouble(row["bt"]) { bt = btv }
                    break
                }
            }
        }
        let magHealth: FeedHealthStatus = (bz != nil) ? (magData?.status ?? .offline) : .offline

        // Parse latest X-ray flare
        var flareClass: String?
        var flareTime = "—"
        if let d = flareData?.data,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]],
           let first = arr.first {
            flareClass = (first["max_class"] as? String) ?? (first["current_class"] as? String)
            flareTime = (first["max_time"] as? String) ?? (first["time_tag"] as? String) ?? flareTime
        }
        let flareHealth: FeedHealthStatus = (flareClass != nil) ? (flareData?.status ?? .offline) : .offline

        // Parse NOAA GOES >=10 MeV integral proton flux
        var proton10: Double?
        if let d = protonData?.data,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for row in arr.reversed() {
                let energy = (row["energy"] as? String) ?? ""
                if energy.contains("10 MeV") || energy.contains(">=10"),
                   let fl = parseDouble(row["flux"]), fl >= 0 {
                    proton10 = fl
                    break
                }
            }
            if proton10 == nil, let last = arr.last, let fl = parseDouble(last["flux"]), fl >= 0 {
                proton10 = fl
            }
        }

        // Parse NOAA GOES >=2 MeV relativistic electron flux
        var electron2: Double?
        if let d = electronData?.data,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for row in arr.reversed() {
                if let fl = parseDouble(row["flux"]), fl >= 0 {
                    electron2 = fl
                    break
                }
            }
        }
        let pH: FeedHealthStatus = (proton10 != nil) ? (protonData?.status ?? .offline) : .offline
        let eH: FeedHealthStatus = (electron2 != nil) ? (electronData?.status ?? .offline) : .offline
        let particleHealth = SpaceWeatherSnapshot.aggregateHealth(coreStatuses: [pH, eH])

        // Parse NOAA Scales
        var rScale = "—", sScale = "—", gScale = "—"
        if let d = scaleData?.data,
           let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let current = dict["0"] as? [String: Any] {
            if let r = (current["R"] as? [String: Any])?["Scale"] { rScale = "R\(r)" }
            if let s = (current["S"] as? [String: Any])?["Scale"] { sScale = "S\(s)" }
            if let g = (current["G"] as? [String: Any])?["Scale"] { gScale = "G\(g)" }
        }

        // Parse latest Alerts
        var parsedAlerts: [SpaceWeatherAlert] = []
        if let d = alertData?.data,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for item in arr.prefix(5) {
                let id = (item["product_id"] as? String) ?? UUID().uuidString
                let time = (item["issue_datetime"] as? String) ?? ""
                let msg = ((item["message"] as? String) ?? "")
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("Space Weather Message Code") && !$0.hasPrefix("Serial Number") }
                    .prefix(2)
                    .joined(separator: " · ")
                if !msg.isEmpty {
                    parsedAlerts.append(SpaceWeatherAlert(id: "\(id)-\(time)", issueTime: time, summary: msg))
                }
            }
        }

        // Parse OVATION Aurora Grid
        var auroraGrid: AuroraOvationGrid?
        if let d = auroraData?.data,
           let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let coords = dict["coordinates"] as? [[Any]] {
            var grid = [UInt8](repeating: 0, count: 360 * 181)
            var peak: UInt8 = 0
            for c in coords where c.count >= 3 {
                guard let lon = parseInt(c[0]), let lat = parseInt(c[1]), let prob = parseInt(c[2]) else { continue }
                let lonIdx = ((lon % 360) + 360) % 360
                let latIdx = max(0, min(180, lat + 90))
                let clamped = UInt8(max(0, min(100, prob)))
                grid[latIdx * 360 + lonIdx] = clamped
                if clamped > peak { peak = clamped }
            }
            auroraGrid = AuroraOvationGrid(
                observationTime: (dict["Observation Time"] as? String) ?? "",
                forecastTime: (dict["Forecast Time"] as? String) ?? "",
                probabilities: grid,
                maxProbability: peak
            )
        }
        let auroraHealth: FeedHealthStatus = (auroraGrid != nil) ? (auroraData?.status ?? .offline) : .offline

        let health = SpaceWeatherSnapshot.aggregateHealth(coreStatuses: [kpHealth, windHealth, magHealth])

        return SpaceWeatherSnapshot(
            fetchedAt: Date(),
            health: health,
            kpHealth: kpHealth,
            windHealth: windHealth,
            magHealth: magHealth,
            flareHealth: flareHealth,
            auroraHealth: auroraHealth,
            particleHealth: particleHealth,
            kpValue: kpVal,
            kpTimestamp: kpTime,
            solarWindSpeedValue: windSpeed,
            solarWindDensityValue: windDens,
            bzValue: bz,
            btValue: bt,
            latestFlareClass: flareClass,
            latestFlareTime: flareTime,
            protonFlux10MeV: proton10,
            electronFlux2MeV: electron2,
            radioBlackoutScale: rScale,
            solarRadiationScale: sScale,
            geomagneticScale: gScale,
            alerts: parsedAlerts,
            auroraGrid: auroraGrid
        )
    }

    private func fetchEarthquakes() async -> ([EarthquakeEvent], FeedHealthStatus) {
        async let dayRes = try? client.fetch(url: Endpoints.usgsDay25, cacheTTL: 240)
        async let hourRes = try? client.fetch(url: Endpoints.usgsAllHour, cacheTTL: 120)
        let dRes = await dayRes
        let hRes = await hourRes

        var byID: [String: EarthquakeEvent] = [:]
        func ingest(_ data: Data?) {
            guard let data,
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = dict["features"] as? [[String: Any]] else { return }
            for f in features {
                guard let id = f["id"] as? String,
                      let props = f["properties"] as? [String: Any],
                      let geom = f["geometry"] as? [String: Any],
                      let coords = geom["coordinates"] as? [Any],
                      coords.count >= 2,
                      let lon = parseDouble(coords[0]),
                      let lat = parseDouble(coords[1]),
                      let mag = parseDouble(props["mag"]) else { continue }
                let depth = coords.count >= 3 ? (parseDouble(coords[2]) ?? 10.0) : 10.0
                let place = (props["place"] as? String) ?? String(format: "%.1f°, %.1f°", lat, lon)
                let ms = parseDouble(props["time"]) ?? (Date().timeIntervalSince1970 * 1000.0)
                let ts = (parseInt(props["tsunami"]) ?? 0) != 0
                byID[id] = EarthquakeEvent(
                    id: id,
                    magnitude: mag,
                    place: place,
                    latDeg: lat,
                    lonDeg: lon,
                    depthKm: max(0, depth),
                    time: Date(timeIntervalSince1970: ms / 1000.0),
                    tsunami: ts
                )
            }
        }
        ingest(dRes?.data)
        ingest(hRes?.data)

        // Prioritize strongest recent quakes (M4.0+ first, then newest)
        let sorted = byID.values.sorted { a, b in
            let aBig = a.magnitude >= 4.2
            let bBig = b.magnitude >= 4.2
            if aBig != bBig { return aBig }
            return a.time > b.time
        }
        let status: FeedHealthStatus
        if let s1 = dRes?.status, !sorted.isEmpty { status = s1 }
        else if let s2 = hRes?.status, !sorted.isEmpty { status = s2 }
        else { status = .offline }
        return (Array(sorted.prefix(24)), status)
    }

    private func fetchNaturalEvents() async -> ([NaturalEarthEvent], FeedHealthStatus) {
        guard let res = try? await client.fetch(url: Endpoints.nasaEONET, cacheTTL: 900),
              let dict = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any],
              let events = dict["events"] as? [[String: Any]] else {
            return ([], .offline)
        }
        var out: [NaturalEarthEvent] = []
        for ev in events {
            guard let id = ev["id"] as? String,
                  let title = ev["title"] as? String,
                  let cats = ev["categories"] as? [[String: Any]],
                  let cat = cats.first,
                  let geoms = ev["geometry"] as? [[String: Any]],
                  let lastGeom = geoms.last else { continue }
            let catID = (cat["id"] as? String) ?? "event"
            let catTitle = (cat["title"] as? String) ?? "Earth Event"
            let dateISO = (lastGeom["date"] as? String) ?? ""

            // Coordinates can be [lon, lat] for Point or [[[lon, lat], ...]] for Polygon
            var lat: Double?
            var lon: Double?
            if let pt = lastGeom["coordinates"] as? [Any], pt.count >= 2,
               let lo = parseDouble(pt[0]), let la = parseDouble(pt[1]) {
                lon = lo; lat = la
            } else if let rings = lastGeom["coordinates"] as? [[[Any]]],
                      let firstRing = rings.first, let firstPt = firstRing.first, firstPt.count >= 2,
                      let lo = parseDouble(firstPt[0]), let la = parseDouble(firstPt[1]) {
                lon = lo; lat = la
            }
            guard let latVal = lat, let lonVal = lon else { continue }
            out.append(NaturalEarthEvent(
                id: id,
                title: title,
                categoryID: catID,
                categoryTitle: catTitle,
                latDeg: latVal,
                lonDeg: lonVal,
                dateISO: dateISO
            ))
        }
        return (out, out.isEmpty ? .offline : res.status)
    }

    private func fetchCloseApproaches() async -> ([CloseApproachEvent], FeedHealthStatus) {
        guard let res = try? await client.fetch(url: Endpoints.jplCAD, cacheTTL: 3600),
              let json = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any],
              let fields = json["fields"] as? [String],
              let rows = json["data"] as? [[Any]] else {
            return ([], .offline)
        }
        let idx = Dictionary(uniqueKeysWithValues: fields.enumerated().map { ($1, $0) })
        var out: [CloseApproachEvent] = []
        for row in rows {
            guard let iDes = idx["des"], let iCd = idx["cd"], let iDist = idx["dist"], let iVrel = idx["v_rel"],
                  iDes < row.count, iCd < row.count, iDist < row.count, iVrel < row.count else { continue }
            let des = "\(row[iDes])"
            let cd = "\(row[iCd])"
            let dist = parseDouble(row[iDist]) ?? 0.05
            let vrel = parseDouble(row[iVrel]) ?? 10.0
            let h = idx["h"].flatMap { $0 < row.count ? parseDouble(row[$0]) : nil } ?? 24.0
            out.append(CloseApproachEvent(
                id: "\(des)-\(cd)",
                designation: des,
                closeApproachDate: cd,
                distanceAU: dist,
                velocityKmS: vrel,
                absMagnitudeH: h
            ))
        }
        return (out, res.status)
    }

    private func fetchFireballs() async -> [FireballEvent] {
        guard let res = try? await client.fetch(url: Endpoints.jplFireball, cacheTTL: 3600),
              let json = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any],
              let fields = json["fields"] as? [String],
              let rows = json["data"] as? [[Any]] else {
            return []
        }
        let idx = Dictionary(uniqueKeysWithValues: fields.enumerated().map { ($1, $0) })
        var out: [FireballEvent] = []
        for row in rows {
            guard let iDate = idx["date"], let iLat = idx["lat"], let iLatDir = idx["lat-dir"],
                  let iLon = idx["lon"], let iLonDir = idx["lon-dir"],
                  iLonDir < row.count,
                  let rawLat = parseDouble(row[iLat]),
                  let rawLon = parseDouble(row[iLon]) else { continue }
            let latDir = "\(row[iLatDir])"
            let lonDir = "\(row[iLonDir])"
            let lat = latDir == "S" ? -rawLat : rawLat
            let lon = lonDir == "W" ? -rawLon : rawLon
            let date = "\(row[iDate])"
            let impactE = idx["impact-e"].flatMap { $0 < row.count ? parseDouble(row[$0]) : nil } ?? 0.1
            let alt = idx["alt"].flatMap { $0 < row.count ? parseDouble(row[$0]) : nil }
            let vel = idx["vel"].flatMap { $0 < row.count ? parseDouble(row[$0]) : nil }
            out.append(FireballEvent(
                id: "\(date)-\(lat)-\(lon)",
                date: date,
                energyKt: impactE,
                latDeg: lat,
                lonDeg: lon,
                altitudeKm: alt,
                velocityKmS: vel
            ))
        }
        return out
    }

    private func fetchScout() async -> [ScoutCandidate] {
        guard let res = try? await client.fetch(url: Endpoints.jplScout, cacheTTL: 1800),
              let json = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any],
              let rows = json["data"] as? [[String: Any]] else {
            return []
        }
        return rows.prefix(6).compactMap { row in
            guard let name = row["objectName"] as? String else { return nil }
            let neo = parseInt(row["neoScore"]) ?? 0
            let vmag = parseDouble(row["Vmag"]) ?? 21.0
            let moid = parseDouble(row["moid"])
            return ScoutCandidate(id: name, objectName: name, neoScore: neo, vMag: vmag, moidAU: moid)
        }
    }

    private func fetchISSOEM() async -> ([ISSStateVector], FeedHealthStatus) {
        guard let res = try? await client.fetch(url: Endpoints.issOEM, cacheTTL: 7200),
              let text = String(data: res.data, encoding: .utf8) else {
            return ([], .offline)
        }
        let vecs = ISSOrbitPropagator.parseOEM(text)
        return (vecs, vecs.isEmpty ? .offline : res.status)
    }

    private func parseDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private func parseInt(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}
