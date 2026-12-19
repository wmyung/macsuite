// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

// MARK: - Global Earth Telemetry Models (Keyless Public OSINT / Environmental Feeds)

public struct LiveFlightContact: Sendable, Identifiable, Hashable {
    public let id: String
    public let callsign: String
    public let latDeg: Double
    public let lonDeg: Double
    public let altitudeFt: Int?
    public let speedKt: Int?
    public let headingDeg: Double?
    public let isMilitary: Bool
    public let aircraftType: String?
}

public struct LiveVesselContact: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let latDeg: Double
    public let lonDeg: Double
    public let speedKt: Double?
    public let courseDeg: Double?
    public let isChokepoint: Bool
}

public enum ConflictSeverity: String, Sendable, Hashable {
    case high
    case elevated
}

public struct LiveConflictAlert: Sendable, Identifiable, Hashable {
    public let id: String
    public let regionKo: String
    public let regionEn: String
    public let headline: String
    public let source: String
    public let latDeg: Double
    public let lonDeg: Double
    public let severity: ConflictSeverity
}

public enum GlobalDisasterKind: String, Sendable, Hashable {
    case earthquake
    case cyclone
    case flood
    case volcano
    case wildfire
    case drought
    case other

    public var labelKo: String {
        switch self {
        case .earthquake: return "지진"
        case .cyclone:    return "태풍·사이클론"
        case .flood:      return "홍수"
        case .volcano:    return "화산"
        case .wildfire:   return "산불"
        case .drought:    return "가뭄"
        case .other:      return "재난"
        }
    }

    public var labelEn: String {
        switch self {
        case .earthquake: return "Quake"
        case .cyclone:    return "Cyclone"
        case .flood:      return "Flood"
        case .volcano:    return "Volcano"
        case .wildfire:   return "Wildfire"
        case .drought:    return "Drought"
        case .other:      return "Hazard"
        }
    }
}

public struct LiveDisasterAlert: Sendable, Identifiable, Hashable {
    public let id: String
    public let kind: GlobalDisasterKind
    public let alertLevel: String // "Red", "Orange", "Green"
    public let title: String
    public let country: String
    public let latDeg: Double
    public let lonDeg: Double
}

public struct GlobalEarthTelemetryBundle: Sendable, Equatable {
    public var flights: [LiveFlightContact] = []
    public var militaryFlights: [LiveFlightContact] = []
    public var vessels: [LiveVesselContact] = []
    public var conflicts: [LiveConflictAlert] = []
    public var disasters: [LiveDisasterAlert] = []
    public var flightsLiveOK: Bool = false
    public var aisLiveOK: Bool = false
    public var disastersLiveOK: Bool = false
    public var conflictsLiveOK: Bool = false
    public var fetchedAt: Date? = nil

    public static let empty = GlobalEarthTelemetryBundle()

    public var totalFlightsCount: Int { flights.count + militaryFlights.count }
    public var liveAISVesselsCount: Int { vessels.filter { !$0.isChokepoint }.count }
    public var maritimeCorridorsCount: Int { vessels.filter { $0.isChokepoint }.count }
    public var totalVesselsCount: Int { vessels.count }
    public var totalConflictsCount: Int { conflicts.count }
    public var totalDisastersCount: Int { disasters.count }
}

// MARK: - Pure Testable Parsers

public enum GlobalEarthTelemetrySupport {
    struct ConflictRegionEntry {
        let id: String
        let keywords: [String]
        let regionKo: String
        let regionEn: String
        let latDeg: Double
        let lonDeg: Double
    }

    static let conflictGazetteer: [ConflictRegionEntry] = [
        ConflictRegionEntry(id: "ukraine", keywords: ["ukraine", "kyiv", "kharkiv", "donetsk", "odesa", "crimea", "zaporizhzhia"], regionKo: "우크라이나 전선", regionEn: "Ukraine", latDeg: 48.5, lonDeg: 35.0),
        ConflictRegionEntry(id: "gaza", keywords: ["gaza", "rafah", "khan younis", "hamas", "west bank"], regionKo: "가자·팔레스타인", regionEn: "Gaza / Levant", latDeg: 31.42, lonDeg: 34.36),
        ConflictRegionEntry(id: "israel-lebanon", keywords: ["israel", "lebanon", "beirut", "hezbollah", "golan", "tel aviv"], regionKo: "이스라엘·레바논", regionEn: "Israel / Lebanon", latDeg: 33.27, lonDeg: 35.50),
        ConflictRegionEntry(id: "red-sea", keywords: ["red sea", "houthi", "yemen", "sanaa", "aden", "bab el-mandeb"], regionKo: "홍해·예멘 해협", regionEn: "Red Sea / Yemen", latDeg: 14.80, lonDeg: 42.95),
        ConflictRegionEntry(id: "iran-hormuz", keywords: ["iran", "tehran", "hormuz", "persian gulf"], regionKo: "이란·호르무즈 해협", regionEn: "Iran / Hormuz", latDeg: 26.56, lonDeg: 56.25),
        ConflictRegionEntry(id: "syria", keywords: ["syria", "damascus", "aleppo", "idlib"], regionKo: "시리아", regionEn: "Syria", latDeg: 35.00, lonDeg: 38.50),
        ConflictRegionEntry(id: "sudan", keywords: ["sudan", "khartoum", "darfur", "el fasher", "rsf"], regionKo: "수단 내전", regionEn: "Sudan", latDeg: 15.50, lonDeg: 32.56),
        ConflictRegionEntry(id: "myanmar", keywords: ["myanmar", "burma", "rakhine", "mandalay", "yangon"], regionKo: "미얀마 분쟁", regionEn: "Myanmar", latDeg: 19.76, lonDeg: 96.07),
        ConflictRegionEntry(id: "drc", keywords: ["congo", "goma", "kivu", "m23", "drc"], regionKo: "콩고 동부", regionEn: "Eastern DRC", latDeg: -1.66, lonDeg: 29.22),
        ConflictRegionEntry(id: "somalia", keywords: ["somalia", "mogadishu", "al-shabaab", "horn of africa"], regionKo: "소말리아·아프리카의 뿔", regionEn: "Somalia", latDeg: 2.05, lonDeg: 45.32),
        ConflictRegionEntry(id: "sahel", keywords: ["mali", "burkina faso", "niger", "sahel", "boko haram"], regionKo: "사헬 분쟁지대", regionEn: "Sahel Region", latDeg: 14.50, lonDeg: -1.50),
        ConflictRegionEntry(id: "taiwan-strait", keywords: ["taiwan strait", "taiwan", "south china sea", "spratly"], regionKo: "대만해협·남중국해", regionEn: "Taiwan Strait", latDeg: 24.00, lonDeg: 119.50),
        ConflictRegionEntry(id: "korean-peninsula", keywords: ["north korea", "pyongyang", "dmz", "ballistic missile"], regionKo: "한반도 안보 동향", regionEn: "Korean Peninsula", latDeg: 38.10, lonDeg: 127.10),
        ConflictRegionEntry(id: "afghan-pak", keywords: ["afghanistan", "kabul", "balochistan", "kashmir"], regionKo: "남아시아 국경", regionEn: "South Asia Border", latDeg: 33.80, lonDeg: 70.10),
        ConflictRegionEntry(id: "haiti", keywords: ["haiti", "port-au-prince"], regionKo: "아이티 위기", regionEn: "Haiti", latDeg: 18.54, lonDeg: -72.34),
    ]

    static let conflictActionKeywords: [String] = [
        "war", "strike", "airstrike", "missile", "drone", "shelling", "bomb", "attack",
        "clash", "troops", "military", "army", "rebel", "militia", "ceasefire", "killed",
        "battle", "conflict", "frontline", "artillery", "siege", "invasion", "nuclear", "navy"
    ]

    /// Major global maritime chokepoints & high-density shipping corridors (supplementing live AIS feeds).
    public static let globalMaritimeCorridors: [LiveVesselContact] = [
        LiveVesselContact(id: "port-busan", name: "Busan Port · Korea Strait", latDeg: 35.10, lonDeg: 129.04, speedKt: nil, courseDeg: 62, isChokepoint: true),
        LiveVesselContact(id: "port-incheon", name: "Incheon · Yellow Sea Lane", latDeg: 37.45, lonDeg: 126.58, speedKt: nil, courseDeg: 210, isChokepoint: true),
        LiveVesselContact(id: "port-shanghai", name: "Shanghai · East China Sea", latDeg: 31.23, lonDeg: 121.85, speedKt: nil, courseDeg: 135, isChokepoint: true),
        LiveVesselContact(id: "strait-malacca", name: "Strait of Malacca · Singapore", latDeg: 1.26, lonDeg: 103.82, speedKt: nil, courseDeg: 305, isChokepoint: true),
        LiveVesselContact(id: "strait-hormuz", name: "Strait of Hormuz", latDeg: 26.56, lonDeg: 56.25, speedKt: nil, courseDeg: 118, isChokepoint: true),
        LiveVesselContact(id: "suez-canal", name: "Suez Canal · Red Sea", latDeg: 30.58, lonDeg: 32.30, speedKt: nil, courseDeg: 165, isChokepoint: true),
        LiveVesselContact(id: "panama-canal", name: "Panama Canal Corridor", latDeg: 9.08, lonDeg: -79.68, speedKt: nil, courseDeg: 315, isChokepoint: true),
        LiveVesselContact(id: "english-channel", name: "English Channel · Rotterdam", latDeg: 51.05, lonDeg: 1.85, speedKt: nil, courseDeg: 48, isChokepoint: true),
        LiveVesselContact(id: "gibraltar", name: "Strait of Gibraltar", latDeg: 35.98, lonDeg: -5.45, speedKt: nil, courseDeg: 90, isChokepoint: true),
        LiveVesselContact(id: "los-angeles", name: "San Pedro · Trans-Pacific", latDeg: 33.72, lonDeg: -118.27, speedKt: nil, courseDeg: 270, isChokepoint: true),
    ]

    /// Safely converts an untrusted external floating-point number to a bounded Int without trapping on NaN/Infinity/overflow.
    public static func safeRoundedInt(_ value: Double?, min minVal: Int, max maxVal: Int) -> Int? {
        guard let value, value.isFinite else { return nil }
        let rounded = value.rounded()
        guard rounded >= Double(minVal), rounded <= Double(maxVal) else { return nil }
        return Int(rounded)
    }

    /// Parses `api.adsb.lol/v2/lat/...` or `/v2/mil` JSON payload cleanly.
    public static func parseADSBJSON(_ data: Data, isMilitary: Bool, limit: Int = 24) -> [LiveFlightContact] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["ac"] as? [[String: Any]] else {
            return []
        }
        var out: [LiveFlightContact] = []
        out.reserveCapacity(min(limit, list.count))
        for item in list {
            guard let lat = (item["lat"] as? NSNumber)?.doubleValue,
                  let lon = (item["lon"] as? NSNumber)?.doubleValue,
                  lat.isFinite, lon.isFinite,
                  abs(lat) <= 90, abs(lon) <= 180 else {
                continue
            }
            let hex = (item["hex"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawCallsign = (item["flight"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let callsign = rawCallsign.isEmpty ? (hex.isEmpty ? "ACFT" : hex.uppercased()) : rawCallsign
            let alt = safeRoundedInt((item["alt_baro"] as? NSNumber)?.doubleValue, min: -2_000, max: 120_000)
                ?? safeRoundedInt((item["alt_geom"] as? NSNumber)?.doubleValue, min: -2_000, max: 120_000)
            let gs = safeRoundedInt((item["gs"] as? NSNumber)?.doubleValue, min: 0, max: 3_000)
            let rawTrack = (item["track"] as? NSNumber)?.doubleValue
            let track = (rawTrack?.isFinite == true) ? rawTrack : nil
            let acType = (item["t"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(LiveFlightContact(
                id: "\(isMilitary ? "mil" : "civ")-\(hex.isEmpty ? callsign : hex)",
                callsign: callsign,
                latDeg: lat,
                lonDeg: lon,
                altitudeFt: alt,
                speedKt: gs,
                headingDeg: track,
                isMilitary: isMilitary,
                aircraftType: acType?.isEmpty == false ? acType : nil
            ))
            if out.count >= limit { break }
        }
        return out
    }

    /// Parses OpenSky Network `/api/states/all` JSON payload as regional fallback.
    public static func parseOpenSkyJSON(_ data: Data, limit: Int = 24) -> [LiveFlightContact] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let states = root["states"] as? [[Any]] else {
            return []
        }
        var out: [LiveFlightContact] = []
        for row in states where row.count >= 11 {
            guard let lon = (row[5] as? NSNumber)?.doubleValue,
                  let lat = (row[6] as? NSNumber)?.doubleValue,
                  lat.isFinite, lon.isFinite,
                  abs(lat) <= 90, abs(lon) <= 180 else {
                continue
            }
            let icao = (row[0] as? String) ?? ""
            let rawCall = (row[1] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let callsign = rawCall.isEmpty ? icao.uppercased() : rawCall
            let altMeters = (row[7] as? NSNumber)?.doubleValue
            let velMS = (row[9] as? NSNumber)?.doubleValue
            let rawHeading = (row[10] as? NSNumber)?.doubleValue
            let heading = (rawHeading?.isFinite == true) ? rawHeading : nil
            out.append(LiveFlightContact(
                id: "osky-\(icao)",
                callsign: callsign.isEmpty ? "FLT" : callsign,
                latDeg: lat,
                lonDeg: lon,
                altitudeFt: safeRoundedInt(altMeters.map { $0 * 3.28084 }, min: -2_000, max: 120_000),
                speedKt: safeRoundedInt(velMS.map { $0 * 1.94384 }, min: 0, max: 3_000),
                headingDeg: heading,
                isMilitary: false,
                aircraftType: nil
            ))
            if out.count >= limit { break }
        }
        return out
    }

    /// Parses Digitraffic Finland AIS GeoJSON (`meri.digitraffic.fi/api/ais/v1/locations`, CC BY 4.0).
    public static func parseDigitrafficAISGeoJSON(_ data: Data, limit: Int = 18) -> [LiveVesselContact] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else {
            return []
        }
        var out: [LiveVesselContact] = []
        let strideStep = max(1, features.count / max(1, limit))
        var idx = 0
        while idx < features.count && out.count < limit {
            let feat = features[idx]
            idx += strideStep
            guard let geom = feat["geometry"] as? [String: Any],
                  let coords = geom["coordinates"] as? [NSNumber],
                  coords.count >= 2 else {
                continue
            }
            let lon = coords[0].doubleValue
            let lat = coords[1].doubleValue
            guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { continue }
            let props = feat["properties"] as? [String: Any]
            let mmsiVal = (feat["mmsi"] as? NSNumber)?.intValue ?? (props?["mmsi"] as? NSNumber)?.intValue ?? idx
            let sog = (props?["sog"] as? NSNumber)?.doubleValue
            let cog = (props?["cog"] as? NSNumber)?.doubleValue
            // Keep underway vessels (sog > 1 kt) first for clean live motion
            if let sog, sog < 1.0 { continue }
            out.append(LiveVesselContact(
                id: "ais-\(mmsiVal)",
                name: "AIS \(mmsiVal)",
                latDeg: lat,
                lonDeg: lon,
                speedKt: sog,
                courseDeg: cog,
                isChokepoint: false
            ))
        }
        return out
    }

    /// Parses UN/EU GDACS GeoJSON live disaster alerts (`Red`, `Orange`, `Green`).
    public static func parseGDACSGeoJSON(_ data: Data, limit: Int = 20) -> [LiveDisasterAlert] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else {
            return []
        }
        var out: [LiveDisasterAlert] = []
        for (i, feat) in features.enumerated() {
            guard let geom = feat["geometry"] as? [String: Any],
                  let coords = geom["coordinates"] as? [NSNumber],
                  coords.count >= 2,
                  let props = feat["properties"] as? [String: Any] else {
                continue
            }
            let lon = coords[0].doubleValue
            let lat = coords[1].doubleValue
            guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { continue }
            let eventType = ((props["eventtype"] as? String) ?? "").uppercased()
            let kind: GlobalDisasterKind
            switch eventType {
            case "EQ": kind = .earthquake
            case "TC": kind = .cyclone
            case "FL": kind = .flood
            case "VO": kind = .volcano
            case "WF": kind = .wildfire
            case "DR": kind = .drought
            default:   kind = .other
            }
            let level = (props["alertlevel"] as? String) ?? "Green"
            let name = (props["name"] as? String) ?? (props["eventname"] as? String) ?? kind.labelEn
            let country = (props["country"] as? String) ?? ""
            let eventID = (props["eventid"] as? NSNumber)?.stringValue ?? "\(i)"
            out.append(LiveDisasterAlert(
                id: "gdacs-\(eventType)-\(eventID)",
                kind: kind,
                alertLevel: level,
                title: name.trimmingCharacters(in: .whitespacesAndNewlines),
                country: country.trimmingCharacters(in: .whitespacesAndNewlines),
                latDeg: lat,
                lonDeg: lon
            ))
            if out.count >= limit { break }
        }
        // Sort Red -> Orange -> Green so most severe global hazards surface first.
        return out.sorted { lhs, rhs in
            severityRank(lhs.alertLevel) > severityRank(rhs.alertLevel)
        }
    }

    private static func severityRank(_ level: String) -> Int {
        switch level.lowercased() {
        case "red":    return 3
        case "orange": return 2
        default:       return 1
        }
    }

    /// Parses keyless world-news RSS XML (`<item><title>...</title></item>`) and geo-tags active conflict/war alerts.
    public static func parseConflictRSS(_ data: Data, sourceName: String, limit: Int = 10) -> [LiveConflictAlert] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }
        let titles = extractRSSTitles(from: xml)
        var seenRegions: Set<String> = []
        var out: [LiveConflictAlert] = []
        for title in titles {
            let lower = title.lowercased()
            let isConflictTopic = conflictActionKeywords.contains(where: { lower.contains($0) })
            guard isConflictTopic else { continue }
            for region in conflictGazetteer {
                if region.keywords.contains(where: { lower.contains($0) }) {
                    guard seenRegions.insert(region.id).inserted else { break }
                    let highSev = lower.contains("strike") || lower.contains("missile") || lower.contains("killed") || lower.contains("war") || lower.contains("bomb")
                    out.append(LiveConflictAlert(
                        id: "conflict-\(region.id)-\(sourceName.lowercased())",
                        regionKo: region.regionKo,
                        regionEn: region.regionEn,
                        headline: title,
                        source: sourceName,
                        latDeg: region.latDeg,
                        lonDeg: region.lonDeg,
                        severity: highSev ? .high : .elevated
                    ))
                    break
                }
            }
            if out.count >= limit { break }
        }
        return out
    }

    private static func extractRSSTitles(from xml: String) -> [String] {
        var results: [String] = []
        let items = xml.components(separatedBy: "<item")
        for chunk in items.dropFirst() {
            guard let tStart = chunk.range(of: "<title>"),
                  let tEnd = chunk.range(of: "</title>", range: tStart.upperBound..<chunk.endIndex) else {
                continue
            }
            var raw = String(chunk[tStart.upperBound..<tEnd.lowerBound])
            raw = raw
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "’")
                .replacingOccurrences(of: "&apos;", with: "’")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                results.append(raw)
            }
        }
        return results
    }
}

// MARK: - Live Global Earth Telemetry Actor

public actor GlobalEarthTelemetryService {
    public static let shared = GlobalEarthTelemetryService()
    private let client = AllowlistedHTTPSClient.shared

    public func fetchGlobalBundle(
        observerLat: Double,
        observerLon: Double,
        includeRegionalFlights: Bool = true
    ) async -> GlobalEarthTelemetryBundle {
        // Snap external regional queries to a coarse 0.2 deg (~20 km) grid so exact home coordinates never leave the Mac.
        let coarseLat = (min(85.0, max(-85.0, observerLat)) * 5.0).rounded() / 5.0
        let coarseLon = (min(180.0, max(-180.0, observerLon)) * 5.0).rounded() / 5.0

        async let regionalFlights: (contacts: [LiveFlightContact], ok: Bool) = includeRegionalFlights
            ? fetchRegionalFlights(lat: coarseLat, lon: coarseLon)
            : ([], false)
        async let milFlights: (contacts: [LiveFlightContact], ok: Bool) = includeRegionalFlights
            ? fetchMilitaryFlights()
            : ([], false)
        async let aisVessels = fetchMaritimeVessels()
        async let gdacs = fetchGDACSDisasters()
        async let conflictAlerts = fetchConflictAlerts()

        let (civ, mil, shipsRes, disastersRes, conflictsRes) = await (
            regionalFlights, milFlights, aisVessels, gdacs, conflictAlerts
        )
        return GlobalEarthTelemetryBundle(
            flights: civ.contacts,
            militaryFlights: mil.contacts,
            vessels: shipsRes.contacts,
            conflicts: conflictsRes.alerts,
            disasters: disastersRes.alerts,
            flightsLiveOK: civ.ok || mil.ok,
            aisLiveOK: shipsRes.ok,
            disastersLiveOK: disastersRes.ok,
            conflictsLiveOK: conflictsRes.ok,
            fetchedAt: Date()
        )
    }

    private func fetchRegionalFlights(lat: Double, lon: Double) async -> (contacts: [LiveFlightContact], ok: Bool) {
        let latStr = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), lat)
        let lonStr = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), lon)
        if let url = URL(string: "https://api.adsb.lol/v2/lat/\(latStr)/lon/\(lonStr)/dist/250"),
           let res = try? await client.fetch(url: url, cacheTTL: 120) {
            let parsed = GlobalEarthTelemetrySupport.parseADSBJSON(res.data, isMilitary: false, limit: 22)
            if !parsed.isEmpty { return (parsed, res.status != .stale) }
        }
        let laMin = String(format: "%.1f", max(-85.0, lat - 10.0))
        let laMax = String(format: "%.1f", min(85.0, lat + 10.0))
        let loMin = String(format: "%.1f", max(-180.0, lon - 14.0))
        let loMax = String(format: "%.1f", min(180.0, lon + 14.0))
        if let url = URL(string: "https://opensky-network.org/api/states/all?lamin=\(laMin)&lomin=\(loMin)&lamax=\(laMax)&lomax=\(loMax)"),
           let res = try? await client.fetch(url: url, cacheTTL: 180) {
            let parsed = GlobalEarthTelemetrySupport.parseOpenSkyJSON(res.data, limit: 22)
            let validRoot = (try? JSONSerialization.jsonObject(with: res.data) as? [String: Any]) != nil
            return (parsed, res.status != .stale && validRoot)
        }
        return ([], false)
    }

    private func fetchMilitaryFlights() async -> (contacts: [LiveFlightContact], ok: Bool) {
        guard let url = URL(string: "https://api.adsb.lol/v2/mil"),
              let res = try? await client.fetch(url: url, cacheTTL: 180) else {
            return ([], false)
        }
        let parsed = GlobalEarthTelemetrySupport.parseADSBJSON(res.data, isMilitary: true, limit: 16)
        let validRoot = (try? JSONSerialization.jsonObject(with: res.data) as? [String: Any])?["ac"] != nil
        return (parsed, res.status != .stale && validRoot)
    }

    private func fetchMaritimeVessels() async -> (contacts: [LiveVesselContact], ok: Bool) {
        var combined = GlobalEarthTelemetrySupport.globalMaritimeCorridors
        if let url = URL(string: "https://meri.digitraffic.fi/api/ais/v1/locations"),
           let res = try? await client.fetch(url: url, cacheTTL: 300) {
            let liveAIS = GlobalEarthTelemetrySupport.parseDigitrafficAISGeoJSON(res.data, limit: 14)
            combined.insert(contentsOf: liveAIS, at: 0)
            return (combined, res.status != .stale && !liveAIS.isEmpty)
        }
        return (combined, false)
    }

    private func fetchGDACSDisasters() async -> (alerts: [LiveDisasterAlert], ok: Bool) {
        guard let url = URL(string: "https://www.gdacs.org/gdacsapi/api/events/geteventlist/SEARCH?alertlevel=Green;Orange;Red&limit=25"),
              let res = try? await client.fetch(url: url, cacheTTL: 600) else {
            return ([], false)
        }
        let parsed = GlobalEarthTelemetrySupport.parseGDACSGeoJSON(res.data, limit: 18)
        let validRoot = (try? JSONSerialization.jsonObject(with: res.data) as? [String: Any])?["features"] != nil
        return (parsed, res.status != .stale && validRoot)
    }

    private func fetchConflictAlerts() async -> (alerts: [LiveConflictAlert], ok: Bool) {
        var merged: [LiveConflictAlert] = []
        var seenRegions: Set<String> = []
        var anyFreshValid = false
        let feeds: [(String, String)] = [
            ("https://feeds.bbci.co.uk/news/world/rss.xml", "BBC World"),
            ("https://www.aljazeera.com/xml/rss/all.xml", "Al Jazeera")
        ]
        for (urlStr, source) in feeds {
            guard let url = URL(string: urlStr),
                  let res = try? await client.fetch(url: url, cacheTTL: 600) else {
                continue
            }
            let text = String(data: res.data, encoding: .utf8) ?? ""
            let looksLikeRSS = text.contains("<rss") || text.contains("<channel") || text.contains("<item")
            if res.status != .stale && looksLikeRSS {
                anyFreshValid = true
            }
            for alert in GlobalEarthTelemetrySupport.parseConflictRSS(res.data, sourceName: source, limit: 10) {
                if seenRegions.insert(alert.regionEn).inserted {
                    merged.append(alert)
                }
            }
        }
        return (merged, anyFreshValid)
    }
}
