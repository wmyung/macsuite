// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

public struct TonightHighlight: Sendable, Identifiable {
    public let id: String
    public let category: String
    public let titleEn: String
    public let titleKo: String
    public let detailEn: String
    public let detailKo: String
    public let targetRA: Double?
    public let targetDec: Double?
    public let recommendedMode: ObservatoryMode
}

public struct TonightBriefingReport: Sendable {
    public let generatedAt: Date
    public let cityName: String
    public let sunset: Date?
    public let moonSummaryEn: String
    public let moonSummaryKo: String
    public let highlights: [TonightHighlight]
}

public enum TonightBriefingEngine {
    public static func build(
        date: Date,
        city: CityEntry,
        spaceWeather: SpaceWeatherSnapshot?,
        issPasses: [ISSPassPrediction],
        closeApproaches: [CloseApproachEvent],
        timeZoneIdentifier: String? = nil
    ) -> TonightBriefingReport {
        // Compute local 21:00 observation window using accurate civil IANA timezone
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = SkyObservatoryTimeZoneResolver.resolve(
            cityID: city.id,
            latDeg: city.lat,
            lonDeg: city.lon,
            timeZoneIdentifier: timeZoneIdentifier
        )
        var comps = cal.dateComponents([.year, .month, .day], from: date)
        comps.hour = 21
        comps.minute = 0
        let tonight21 = cal.date(from: comps) ?? date

        let sunNow = EphemerisEngine.sunPosition(date: date, latDeg: city.lat, lonDeg: city.lon)
        let sunRTS = EphemerisEngine.riseTransitSet(
            raDeg: sunNow.raDeg, decDeg: sunNow.decDeg,
            date: date, latDeg: city.lat, lonDeg: city.lon,
            horizonDeg: -0.833
        )
        let moon = EphemerisEngine.moonPosition(date: tonight21, latDeg: city.lat, lonDeg: city.lon)
        let planets = EphemerisEngine.planetPositions(date: tonight21, latDeg: city.lat, lonDeg: city.lon)

        let moonPct = Int((moon.illumination * 100.0).rounded())
        let moonEn = "\(moon.phaseNameEn) (\(moonPct)% lit, age \(String(format: "%.1f", moon.ageDays))d)"
        let moonKo = "\(moon.phaseNameKo) (조도 \(moonPct)%, 월령 \(String(format: "%.1f", moon.ageDays))일)"

        var highlights: [TonightHighlight] = []

        // 1. Live Space Weather / Aurora Alert (only when real telemetry is available, never fake LIVE)
        if let sw = spaceWeather, let kp = sw.kpValue {
            let gScale = sw.geomagneticScale
            let windStr = sw.solarWindSpeedValue.map { "\(Int($0)) km/s" } ?? "—"
            let bzStr = sw.bzValue.map { String(format: "%+.1f nT", $0) } ?? "—"
            highlights.append(TonightHighlight(
                id: "space-weather",
                category: kp >= 4.0 ? "AURORA ALERT" : "SPACE WEATHER",
                titleEn: kp >= 4.0 ? "Elevated Geomagnetic Activity (Kp \(String(format: "%.1f", kp)))" : "Solar Wind & Magnetosphere (Kp \(String(format: "%.1f", kp)))",
                titleKo: kp >= 4.0 ? "지자기 폭풍·오로라 활성 (Kp \(String(format: "%.1f", kp)))" : "실시간 태양풍·지자기 (Kp \(String(format: "%.1f", kp)))",
                detailEn: "Solar wind \(windStr) · IMF Bz \(bzStr) · NOAA \(gScale)",
                detailKo: "태양풍 \(windStr) · 자기장 Bz \(bzStr) · 등급 \(gScale)",
                targetRA: nil, targetDec: nil,
                recommendedMode: kp >= 4.0 ? .livingEarth : .liveSun
            ))
        }

        // 2. Bright Visible Planets at 21:00
        let visiblePlanets = planets
            .filter { $0.horizontal.altDeg > 10.0 && $0.magnitude < 2.2 }
            .sorted { $0.magnitude < $1.magnitude }
        for p in visiblePlanets.prefix(2) {
            highlights.append(TonightHighlight(
                id: "planet-\(p.planet.rawValue)",
                category: "PLANET",
                titleEn: "\(p.planet.nameEn) shines at mag \(String(format: "%.1f", p.magnitude))",
                titleKo: "\(p.planet.nameKo) — 21시 고도 \(Int(p.horizontal.altDeg))° (등급 \(String(format: "%.1f", p.magnitude)))",
                detailEn: "Alt \(Int(p.horizontal.altDeg))° · Az \(Int(p.horizontal.azDeg))° · Dist \(String(format: "%.2f", p.distanceAU)) AU",
                detailKo: "방위각 \(Int(p.horizontal.azDeg))° · 지구 거리 \(String(format: "%.2f", p.distanceAU)) AU",
                targetRA: p.raDeg, targetDec: p.decDeg,
                recommendedMode: .horizon
            ))
        }

        // 3. Active Meteor Showers
        for shower in EphemerisEngine.activeMeteorShowers(on: date).prefix(1) {
            highlights.append(TonightHighlight(
                id: "meteor-\(shower.id)",
                category: "METEOR SHOWER",
                titleEn: "\(shower.nameEn) Active (ZHR ~\(shower.zhr)/hr)",
                titleKo: "\(shower.nameKo) 활동기 (시간당 최대 ~\(shower.zhr)개)",
                detailEn: "Parent: \(shower.parentBody) · Peak \(shower.peakMonth)/\(shower.peakDay)",
                detailKo: "모천체: \(shower.parentBody) · 극대일 \(shower.peakMonth)월 \(shower.peakDay)일",
                targetRA: shower.radiantRA, targetDec: shower.radiantDec,
                recommendedMode: .horizon
            ))
        }

        // 4. Next ISS Overhead Pass
        if let nextPass = issPasses.first {
            let df = DateFormatter()
            df.dateFormat = "HH:mm"
            let tStr = df.string(from: nextPass.maxElevationTime)
            highlights.append(TonightHighlight(
                id: "iss-pass",
                category: "ISS PASS",
                titleEn: "ISS Overhead Pass at \(tStr) (Max \(Int(nextPass.maxElevationDeg))°)",
                titleKo: "국제우주정거장(ISS) 상공 통과 \(tStr) (최대 고도 \(Int(nextPass.maxElevationDeg))°)",
                detailEn: "Live NASA J2000 OEM trajectory · Peak azimuth \(Int(nextPass.peakAzimuthDeg))°",
                detailKo: "NASA 공식 궤도력 기반 · 최대 고도 방위 \(Int(nextPass.peakAzimuthDeg))°",
                targetRA: nil, targetDec: nil,
                recommendedMode: .livingEarth
            ))
        }

        // 5. Closest Near-Earth Asteroid from NASA JPL CAD
        if let cad = closeApproaches.first {
            highlights.append(TonightHighlight(
                id: "cad-\(cad.designation)",
                category: "NEAR-EARTH ASTEROID",
                titleEn: "Asteroid \(cad.designation) flyby (\(String(format: "%.1f", cad.lunarDistances)) LD)",
                titleKo: "근지구 소행성 \(cad.designation) 근접 통과 (달 거리의 \(String(format: "%.1f", cad.lunarDistances))배)",
                detailEn: "Rel. velocity \(String(format: "%.1f", cad.velocityKmS)) km/s · \(cad.closeApproachDate)",
                detailKo: "상대 속도 \(String(format: "%.1f", cad.velocityKmS)) km/s · 통과 시각 \(cad.closeApproachDate)",
                targetRA: nil, targetDec: nil,
                recommendedMode: .solarSystem
            ))
        }

        // 6. Highest Bright Constellation at 21:00
        let jd21 = EphemerisEngine.julianDate(from: tonight21)
        let bestCon = CatalogRepository.shared.constellations
            .map { c -> (ConstellationEntry, HorizontalCoord) in
                (c, EphemerisEngine.equatorialToHorizontal(raDeg: c.ra, decDeg: c.dec, jdUT: jd21, latDeg: city.lat, lonDeg: city.lon))
            }
            .filter { $0.1.altDeg > 30.0 && $0.0.edges.count >= 4 }
            .max { $0.1.altDeg < $1.1.altDeg }

        if let (con, hz) = bestCon {
            highlights.append(TonightHighlight(
                id: "con-\(con.id)",
                category: "CONSTELLATION",
                titleEn: "\(con.en) near zenith at 21:00 (\(Int(hz.altDeg))°)",
                titleKo: "오늘 밤 21시 하늘의 주인공: \(con.ko) (\(Int(hz.altDeg))°)",
                detailEn: "High transparency window · Azimuth \(Int(hz.azDeg))°",
                detailKo: "관측 최적 고도 · 방위각 \(Int(hz.azDeg))°",
                targetRA: con.ra, targetDec: con.dec,
                recommendedMode: .horizon
            ))
        }

        return TonightBriefingReport(
            generatedAt: date,
            cityName: city.en,
            sunset: sunRTS.set,
            moonSummaryEn: moonEn,
            moonSummaryKo: moonKo,
            highlights: highlights
        )
    }
}
