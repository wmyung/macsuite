// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Darwin
import Foundation

/// A single HTTPS internet radio station with geographic location.
struct WorldRadioStation: Identifiable, Codable, Equatable, Hashable {
    var id: String { url }
    let name: String
    let lat: Double
    let lon: Double
    let countryCode: String
    let state: String
    let tags: String
    let url: String
    let codec: String
    let bitrate: Int
    let isHLS: Bool
    let popularity: Int
}

/// A geographic city cluster (0.2° grid cell) grouping nearby stations on the 3D globe.
struct WorldRadioPlace: Identifiable, Equatable {
    let id: String
    let lat: Double
    let lon: Double
    let ux: Double
    let uy: Double
    let uz: Double
    let countryCode: String
    let name: String
    let stations: [WorldRadioStation]
    let popularity: Int
}

/// Saved favorite station record (persisted locally in UserDefaults).
struct WorldRadioFavorite: Identifiable, Codable, Equatable {
    var id: String { url }
    let url: String
    let name: String
    let countryCode: String
    let placeName: String
    let lat: Double
    let lon: Double
}

struct WorldRadioCountrySummary: Identifiable, Equatable {
    var id: String { countryCode }
    let countryCode: String
    let displayName: String
    let searchKey: String
    let stationCount: Int
    let topPlace: WorldRadioPlace
}

/// Decoded Natural Earth globe geometry (unit sphere 3D polylines + 10° lon/lat spatial index for near-land filtering).
struct WorldRadioLonLatRing {
    /// Interleaved `[lon0, lat0, lon1, lat1, ...]` in degrees.
    let coords: [Double]
    let minLon: Double
    let maxLon: Double
    let minLat: Double
    let maxLat: Double
}

struct WorldRadioGeoMap {
    let landRings: [[SIMD3<Double>]]
    let borderRings: [[SIMD3<Double>]]
    let landGrid: [String: [WorldRadioLonLatRing]]

    init(landRings: [[SIMD3<Double>]],
         borderRings: [[SIMD3<Double>]],
         landGrid: [String: [WorldRadioLonLatRing]] = [:]) {
        self.landRings = landRings
        self.borderRings = borderRings
        self.landGrid = landGrid
    }

    /// Point-in-land check matching `games/apps/radio/app.js` (0.4° coastal tolerance).
    func isNearLand(lat: Double, lon: Double) -> Bool {
        guard !landGrid.isEmpty else { return true }
        if isOnLand(lat: lat, lon: lon) { return true }
        let d = 0.4
        let dl = d / max(cos(lat * Double.pi / 180.0), 0.2)
        return isOnLand(lat: lat + d, lon: lon)
            || isOnLand(lat: lat - d, lon: lon)
            || isOnLand(lat: lat, lon: lon + dl)
            || isOnLand(lat: lat, lon: lon - dl)
            || isOnLand(lat: lat + d, lon: lon + dl)
            || isOnLand(lat: lat + d, lon: lon - dl)
            || isOnLand(lat: lat - d, lon: lon + dl)
            || isOnLand(lat: lat - d, lon: lon - dl)
    }

    private func isOnLand(lat: Double, lon rawLon: Double) -> Bool {
        var lon = rawLon
        if lon > 180 { lon -= 360 }
        if lon < -180 { lon += 360 }
        let key = "\(Int(floor(lon / 10.0))),\(Int(floor(lat / 10.0)))"
        guard let rings = landGrid[key] else { return false }
        var inside = false
        for ring in rings {
            if lon < ring.minLon || lon > ring.maxLon || lat < ring.minLat || lat > ring.maxLat { continue }
            let a = ring.coords
            guard a.count >= 4 else { continue }
            var j = a.count - 2
            var i = 0
            while i < a.count {
                let yi = a[i + 1]
                let yj = a[j + 1]
                if (yi > lat) != (yj > lat) {
                    let denom = (yj - yi)
                    if denom != 0, lon < ((a[j] - a[i]) * (lat - yi)) / denom + a[i] {
                        inside.toggle()
                    }
                }
                j = i
                i += 2
            }
        }
        return inside
    }
}

struct WorldRadioGlobeBasis {
    let cx: Double
    let cy: Double
    let cz: Double
    let ex: Double
    let ey: Double
    let ez: Double
    let nx: Double
    let ny: Double
    let nz: Double

    init(latDeg: Double, lonDeg: Double) {
        let d2r = Double.pi / 180.0
        let p0 = latDeg * d2r
        let l0 = lonDeg * d2r
        let cp = cos(p0), sp = sin(p0)
        let cl = cos(l0), sl = sin(l0)
        cx = cp * cl
        cy = cp * sl
        cz = sp
        ex = -sl
        ey = cl
        ez = 0
        nx = -sp * cl
        ny = -sp * sl
        nz = cp
    }

    /// Projects a unit-sphere vector onto screen coordinates, returning nil if on the far hemisphere.
    func project(ux: Double, uy: Double, uz: Double, center: CGPoint, radius: Double) -> CGPoint? {
        let dot = ux * cx + uy * cy + uz * cz
        guard dot >= 0 else { return nil }
        let px = ux * ex + uy * ey + uz * ez
        let py = ux * nx + uy * ny + uz * nz
        return CGPoint(x: center.x + px * radius, y: center.y - py * radius)
    }

    /// Projects with front-facing depth (`dot`) for depth-shaded city dots.
    func projectWithDepth(ux: Double, uy: Double, uz: Double, center: CGPoint, radius: Double, minDot: Double = 0.05) -> (point: CGPoint, depth: Double)? {
        let dot = ux * cx + uy * cy + uz * cz
        guard dot > minDot else { return nil }
        let px = ux * ex + uy * ey + uz * ez
        let py = ux * nx + uy * ny + uz * nz
        return (CGPoint(x: center.x + px * radius, y: center.y - py * radius), dot)
    }

    /// Projects a polygon vertex clamping far-hemisphere points smoothly onto the horizon rim
    /// so landmass polygons fill cleanly with `even-odd` winding (matching `games/apps/radio/app.js`).
    func projectHorizonClamped(ux: Double, uy: Double, uz: Double, center: CGPoint, radius: Double) -> CGPoint {
        var px = ux * ex + uy * ey + uz * ez
        var py = ux * nx + uy * ny + uz * nz
        let dot = ux * cx + uy * cy + uz * cz
        if dot < 0 {
            let m = hypot(px, py)
            if m > 1e-9 {
                px /= m
                py /= m
            } else {
                px = 1.0
                py = 0.0
            }
        }
        return CGPoint(x: center.x + px * radius, y: center.y - py * radius)
    }
}

/// Pure, unit-testable station parser, URL validator, city clusterer, country searcher,
/// and 3D globe geometry decoder inspired by games.snumood.com's World Radio.
enum WorldRadioSupport {
    static let mirrors = ["de1", "de2", "fi1", "nl1", "at1"]
    static let userAgent = "MacSuite-WorldRadio/1.2"
    static let refreshIntervalSeconds: TimeInterval = 24 * 3600
    static let retryIntervalSeconds: TimeInterval = 15 * 60
    static let maxURLLength = 400

    static let countryAliases: [String: String] = [
        "KR": "한국 남한 대한민국 korea south korea seoul",
        "US": "미국 usa america united states new york los angeles",
        "GB": "영국 uk england britain london",
        "JP": "일본 japan tokyo osaka",
        "CN": "중국 china beijing shanghai",
        "TW": "대만 타이완 taiwan taipei",
        "DE": "독일 germany berlin munich",
        "FR": "프랑스 france paris",
        "IT": "이탈리아 italy rome milan",
        "ES": "스페인 spain madrid barcelona",
        "CA": "캐나다 canada toronto vancouver",
        "AU": "호주 오스트레일리아 australia sydney melbourne",
        "BR": "브라질 brazil rio sao paulo",
        "NL": "네덜란드 netherlands amsterdam",
        "CH": "스위스 switzerland zurich",
        "SE": "스웨덴 sweden stockholm",
        "RU": "러시아 russia moscow",
        "VN": "베트남 vietnam",
        "TH": "태국 thailand bangkok",
        "SG": "싱가포르 singapore",
    ]

    /// Strict HTTPS-only stream URL validation so untrusted station rows can never invoke
    /// local file schemes, custom URI handlers, or insecure cleartext streams.
    static func isValidStreamURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= maxURLLength,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        let lowerHost = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if lowerHost.isEmpty
            || lowerHost == "localhost"
            || lowerHost.hasSuffix(".local")
            || lowerHost.hasSuffix(".localhost")
            || lowerHost.contains("%") {
            return false
        }
        // Canonical binary IPv6 validation via inet_pton (handles expanded/compressed/mixed forms).
        if lowerHost.contains(":") {
            var addr6 = in6_addr()
            guard inet_pton(AF_INET6, lowerHost, &addr6) == 1 else {
                return false
            }
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            guard bytes.count == 16 else { return false }
            let isAllZero = bytes.allSatisfy { $0 == 0 }
            let isLoopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
            let isIPv4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff
            let isIPv4Compatible = bytes[0..<12].allSatisfy { $0 == 0 }
            let isLinkLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80
            let isSiteLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0
            let isULA = (bytes[0] & 0xfe) == 0xfc
            let isMulticast = bytes[0] == 0xff
            let isNAT64WellKnown = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xff && bytes[3] == 0x9b
                && bytes[4..<12].allSatisfy { $0 == 0 }
            let isNAT64Local = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xff && bytes[3] == 0x9b
                && bytes[4] == 0x00 && bytes[5] == 0x01
            if isAllZero || isLoopback || isIPv4Mapped || isIPv4Compatible
                || isLinkLocal || isSiteLocal || isULA || isMulticast
                || isNAT64WellKnown || isNAT64Local {
                return false
            }
            return true
        }
        // Canonical IPv4 validation via inet_aton (covers dotted-quad, shorthand 127.1, decimal, hex, octal).
        var addr4 = in_addr()
        if inet_aton(lowerHost, &addr4) != 0 {
            let ip = UInt32(bigEndian: addr4.s_addr)
            let a = Int((ip >> 24) & 0xff)
            let b = Int((ip >> 16) & 0xff)
            if a == 0 || a == 10 || a == 127 { return false }
            if a == 169 && b == 254 { return false }
            if a == 172 && (16...31).contains(b) { return false }
            if a == 192 && b == 168 { return false }
            if a == 100 && (64...127).contains(b) { return false }
            if a >= 224 { return false }
        }
        return true
    }

    static func unitVector(latDeg: Double, lonDeg: Double) -> SIMD3<Double> {
        let d2r = Double.pi / 180.0
        let p = latDeg * d2r
        let l = lonDeg * d2r
        let cp = cos(p)
        return SIMD3<Double>(cp * cos(l), cp * sin(l), sin(p))
    }

    static func flagEmoji(for countryCode: String) -> String {
        let upper = countryCode.uppercased()
        guard upper.count == 2,
              upper.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else {
            return "📻"
        }
        var view = String.UnicodeScalarView()
        for scalar in upper.unicodeScalars {
            if let flagScalar = UnicodeScalar(0x1F1E6 - 65 + scalar.value) {
                view.append(flagScalar)
            }
        }
        return String(view)
    }

    static func countryDisplayName(for code: String, korean: Bool) -> String {
        let upper = code.uppercased()
        guard !upper.isEmpty else { return "" }
        let locale = Locale(identifier: korean ? "ko_KR" : "en_US")
        return locale.localizedString(forRegionCode: upper) ?? upper
    }

    /// Compacts and validates raw Radio Browser `/json/stations/search` JSON into sorted stations.
    static func parseRadioBrowserJSON(_ data: Data) -> [WorldRadioStation] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var out: [WorldRadioStation] = []
        var seenURLs = Set<String>()

        for dict in array {
            let rawURL = ((dict["url_resolved"] as? String) ?? (dict["url"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidStreamURL(rawURL) else { continue }
            if let sslErr = dict["ssl_error"] as? Int, sslErr != 0 { continue }
            if let sslErrBool = dict["ssl_error"] as? Bool, sslErrBool { continue }
            if let ok = dict["lastcheckok"] as? Int, ok == 0 { continue }
            if let okBool = dict["lastcheckok"] as? Bool, !okBool { continue }

            guard let lat = doubleValue(dict["geo_lat"]),
                  let lon = doubleValue(dict["geo_long"]),
                  lat.isFinite, lon.isFinite,
                  lat >= -90, lat <= 90,
                  lon >= -180, lon <= 180,
                  !(lat == 0 && lon == 0) else {
                continue
            }

            let rawName = compactWhitespace(dict["name"] as? String ?? "", maxLen: 80)
            guard !rawName.isEmpty, seenURLs.insert(rawURL).inserted else { continue }

            let cc = compactWhitespace(dict["countrycode"] as? String ?? "", maxLen: 2).uppercased()
            let state = compactWhitespace(dict["state"] as? String ?? "", maxLen: 40)
            let rawTags = (dict["tags"] as? String ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ",")
            let tags = String(rawTags.prefix(60))
            let codec = compactWhitespace(dict["codec"] as? String ?? "", maxLen: 12)
            let bitrate = max(0, intValue(dict["bitrate"]))
            let hls = intValue(dict["hls"]) != 0 || rawURL.lowercased().contains(".m3u8")
            let clicks = max(0, intValue(dict["clickcount"]))
            let votes = max(0, intValue(dict["votes"]))
            let pop = clicks + votes / 50

            out.append(WorldRadioStation(
                name: rawName,
                lat: (lat * 10_000).rounded() / 10_000,
                lon: (lon * 10_000).rounded() / 10_000,
                countryCode: cc,
                state: state,
                tags: tags,
                url: rawURL,
                codec: codec,
                bitrate: bitrate,
                isHLS: hls,
                popularity: pop
            ))
        }

        out.sort { $0.popularity > $1.popularity }
        return out
    }

    /// Clusters stations into ~0.2° geographic city dots (matching games/apps/radio/app.js).
    /// When `geoMap` is provided, filters out erroneous mid-ocean coordinates once at load time.
    static func buildPlaces(from stations: [WorldRadioStation],
                            korean: Bool,
                            geoMap: WorldRadioGeoMap? = nil) -> [WorldRadioPlace] {
        var groups: [String: [WorldRadioStation]] = [:]
        for s in stations {
            if let geoMap, !geoMap.isNearLand(lat: s.lat, lon: s.lon) {
                continue
            }
            let key = "\(Int((s.lat * 5.0).rounded())),\(Int((s.lon * 5.0).rounded()))"
            groups[key, default: []].append(s)
        }

        var places: [WorldRadioPlace] = []
        places.reserveCapacity(groups.count)
        for (key, list) in groups {
            let sorted = list.sorted { $0.popularity > $1.popularity }
            var latSum = 0.0
            var lonSum = 0.0
            var popSum = 0
            var stateCounts: [String: Int] = [:]
            var ccCounts: [String: Int] = [:]

            for s in sorted {
                latSum += s.lat
                lonSum += s.lon
                popSum += s.popularity
                if !s.state.isEmpty { stateCounts[s.state, default: 0] += 1 }
                if !s.countryCode.isEmpty { ccCounts[s.countryCode, default: 0] += 1 }
            }
            let avgLat = latSum / Double(sorted.count)
            let avgLon = lonSum / Double(sorted.count)
            let bestCC = ccCounts.max(by: { $0.value < $1.value })?.key ?? ""
            let bestState = stateCounts.max(by: { $0.value < $1.value })?.key
            let placeName = (bestState?.isEmpty == false ? bestState! : nil)
                ?? (bestCC.isEmpty ? nil : countryDisplayName(for: bestCC, korean: korean))
                ?? sorted[0].name
            let vec = unitVector(latDeg: avgLat, lonDeg: avgLon)
            places.append(WorldRadioPlace(
                id: key,
                lat: avgLat,
                lon: avgLon,
                ux: vec.x,
                uy: vec.y,
                uz: vec.z,
                countryCode: bestCC,
                name: placeName,
                stations: sorted,
                popularity: popSum
            ))
        }
        places.sort { $0.stations.count < $1.stations.count }
        return places
    }

    static func buildCountries(from places: [WorldRadioPlace], korean: Bool) -> [WorldRadioCountrySummary] {
        var byCC: [String: [WorldRadioPlace]] = [:]
        for p in places where !p.countryCode.isEmpty {
            byCC[p.countryCode, default: []].append(p)
        }
        return byCC.compactMap { cc, list in
            guard let top = list.max(by: { $0.stations.count < $1.stations.count }) else { return nil }
            let count = list.reduce(0) { $0 + $1.stations.count }
            let localName = countryDisplayName(for: cc, korean: korean)
            let enName = countryDisplayName(for: cc, korean: false)
            let alias = countryAliases[cc] ?? ""
            let key = normalizeSearch("\(localName) \(enName) \(cc) \(alias)")
            return WorldRadioCountrySummary(
                countryCode: cc,
                displayName: localName,
                searchKey: key,
                stationCount: count,
                topPlace: top
            )
        }.sorted { $0.stationCount > $1.stationCount }
    }

    static func normalizeSearch(_ s: String) -> String {
        s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    /// Finds the nearest city to a globe coordinate (lat, lon) within `maxAngleDeg`.
    static func nearestPlace(toLat lat: Double,
                             lon: Double,
                             in places: [WorldRadioPlace],
                             maxAngleDeg: Double = 14.0) -> WorldRadioPlace? {
        let target = unitVector(latDeg: lat, lonDeg: lon)
        let minDot = cos(maxAngleDeg * Double.pi / 180.0)
        var best: WorldRadioPlace?
        var bestDot = minDot
        for p in places {
            let dot = p.ux * target.x + p.uy * target.y + p.uz * target.z
            if dot > bestDot {
                bestDot = dot
                best = p
            }
        }
        return best
    }

    /// Finds up to `limit` nearby cities around `origin`, excluding `origin.id`.
    static func nearbyPlaces(around origin: WorldRadioPlace,
                             in places: [WorldRadioPlace],
                             limit: Int = 6) -> [WorldRadioPlace] {
        var scored: [(place: WorldRadioPlace, dot: Double)] = []
        scored.reserveCapacity(places.count)
        for p in places where p.id != origin.id {
            let dot = p.ux * origin.ux + p.uy * origin.uy + p.uz * origin.uz
            scored.append((place: p, dot: dot))
        }
        scored.sort { $0.dot > $1.dot }
        return scored.prefix(limit).map { $0.place }
    }

    /// Weighted random city pick (`sqrt(stationCount)` so both large and small cities appear).
    static func randomPlace(in places: [WorldRadioPlace]) -> WorldRadioPlace? {
        guard !places.isEmpty else { return nil }
        let total = places.reduce(0.0) { $0 + sqrt(Double(max(1, $1.stations.count))) }
        var r = Double.random(in: 0..<max(total, 1e-6))
        for p in places {
            r -= sqrt(Double(max(1, p.stations.count)))
            if r <= 0 { return p }
        }
        return places.last
    }

    /// Decodes delta-encoded Natural Earth `radio-geo-v1.json` rings into 3D unit-sphere vectors
    /// and a 10° lon/lat spatial index for fast near-land station filtering.
    static func decodeGeoMap(from data: Data) -> WorldRadioGeoMap? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let q = doubleValue(root["q"]) ?? 20.0
        guard q > 0 else { return nil }

        var landGrid: [String: [WorldRadioLonLatRing]] = [:]

        func decodeRings(_ raw: Any?, indexGrid: Bool) -> [[SIMD3<Double>]] {
            guard let rings = raw as? [[NSNumber]] else { return [] }
            return rings.compactMap { ring in
                guard ring.count >= 4 else { return nil }
                var pts: [SIMD3<Double>] = []
                pts.reserveCapacity(ring.count / 2)
                var ll: [Double] = []
                if indexGrid { ll.reserveCapacity(ring.count) }
                var x = 0.0
                var y = 0.0
                var minLon = 1e9, maxLon = -1e9, minLat = 1e9, maxLat = -1e9
                var i = 0
                while i + 1 < ring.count {
                    x += ring[i].doubleValue
                    y += ring[i + 1].doubleValue
                    let lon = x / q
                    let lat = y / q
                    pts.append(unitVector(latDeg: lat, lonDeg: lon))
                    if indexGrid {
                        ll.append(lon)
                        ll.append(lat)
                        if lon < minLon { minLon = lon }
                        if lon > maxLon { maxLon = lon }
                        if lat < minLat { minLat = lat }
                        if lat > maxLat { maxLat = lat }
                    }
                    i += 2
                }
                if indexGrid && ll.count >= 4 {
                    let llRing = WorldRadioLonLatRing(
                        coords: ll,
                        minLon: minLon,
                        maxLon: maxLon,
                        minLat: minLat,
                        maxLat: maxLat
                    )
                    let gx0 = Int(floor(minLon / 10.0))
                    let gx1 = Int(floor(maxLon / 10.0))
                    let gy0 = Int(floor(minLat / 10.0))
                    let gy1 = Int(floor(maxLat / 10.0))
                    if gx0 <= gx1 && gy0 <= gy1 {
                        for gx in gx0...gx1 {
                            for gy in gy0...gy1 {
                                landGrid["\(gx),\(gy)", default: []].append(llRing)
                            }
                        }
                    }
                }
                return pts
            }
        }

        let land = decodeRings(root["land"], indexGrid: true)
        let borders = decodeRings(root["borders"], indexGrid: false)
        return WorldRadioGeoMap(
            landRings: land,
            borderRings: borders,
            landGrid: landGrid
        )
    }

    /// Curated HTTPS fallback stations used immediately if the device is offline on first launch.
    static let fallbackStations: [WorldRadioStation] = [
        WorldRadioStation(name: "SomaFM Lush", lat: 37.7749, lon: -122.4194, countryCode: "US", state: "San Francisco", tags: "chill,vocals,ambient", url: "https://ice1.somafm.com/lush-128-mp3", codec: "MP3", bitrate: 128, isHLS: false, popularity: 960),
        WorldRadioStation(name: "SomaFM Groove Salad", lat: 37.7749, lon: -122.4194, countryCode: "US", state: "San Francisco", tags: "ambient,chill,downtempo,lofi", url: "https://ice2.somafm.com/groovesalad-128-mp3", codec: "MP3", bitrate: 128, isHLS: false, popularity: 980),
        WorldRadioStation(name: "SomaFM Drone Zone", lat: 37.7749, lon: -122.4194, countryCode: "US", state: "San Francisco", tags: "ambient,space,chill", url: "https://ice2.somafm.com/dronezone-128-mp3", codec: "MP3", bitrate: 128, isHLS: false, popularity: 910),
        WorldRadioStation(name: "FIP Paris", lat: 48.8566, lon: 2.3522, countryCode: "FR", state: "Paris", tags: "eclectic,jazz,world,chanson", url: "https://icecast.radiofrance.fr/fip-midfi.mp3", codec: "MP3", bitrate: 128, isHLS: false, popularity: 950),
        WorldRadioStation(name: "Radio Swiss Jazz", lat: 47.5596, lon: 7.5886, countryCode: "CH", state: "Basel", tags: "jazz,swing,soul", url: "https://stream.srg-ssr.ch/m/rsj/mp3_128", codec: "MP3", bitrate: 128, isHLS: false, popularity: 940),
        WorldRadioStation(name: "Radio Swiss Classic", lat: 47.5596, lon: 7.5886, countryCode: "CH", state: "Basel", tags: "classical,orchestra,piano", url: "https://stream.srg-ssr.ch/m/rsc_de/mp3_128", codec: "MP3", bitrate: 128, isHLS: false, popularity: 930),
        WorldRadioStation(name: "KEXP 90.3 FM Seattle", lat: 47.6062, lon: -122.3321, countryCode: "US", state: "Seattle", tags: "indie,alternative,rock", url: "https://kexp-mp3-128.streamguys1.com/kexp128.mp3", codec: "MP3", bitrate: 128, isHLS: false, popularity: 920),
        WorldRadioStation(name: "J-Pop Sakura", lat: 35.6762, lon: 139.6503, countryCode: "JP", state: "Tokyo", tags: "j-pop,japanese,pop", url: "https://cast1.torontocast.com:2170/;", codec: "MP3", bitrate: 128, isHLS: false, popularity: 820),
    ]

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let d = Double(s) { return Int(d) }
        return 0
    }

    private static func compactWhitespace(_ s: String, maxLen: Int) -> String {
        let collapsed = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(maxLen))
    }
}
