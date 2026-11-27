// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum WorldRadioTests {
    static func run(_ suite: TestSuite) {
        // 1. Strict HTTPS stream URL validation
        suite.expect(WorldRadioSupport.isValidStreamURL("https://ice2.somafm.com/groovesalad-128-mp3"),
                     "accepts valid HTTPS radio stream URL")
        suite.expect(!WorldRadioSupport.isValidStreamURL("http://insecure.example.com/stream.mp3"),
                     "rejects cleartext HTTP stream URL")
        suite.expect(!WorldRadioSupport.isValidStreamURL("file:///etc/passwd"),
                     "rejects file:// URI scheme")
        suite.expect(!WorldRadioSupport.isValidStreamURL("https://127.0.0.1:8080/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://0.0.0.0/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://192.168.1.10/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://10.0.0.5/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://100.64.0.1/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://127.1/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://2130706433/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://0x7f.0.0.1/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[::1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[0:0:0:0:0:0:0:1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[0:0:0:0:0:ffff:127.0.0.1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[::ffff:10.0.0.1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[64:ff9b::127.0.0.1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[fe9f::1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://[fc00::1]/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://host.local/live.mp3")
                     && !WorldRadioSupport.isValidStreamURL("https://localhost/live.mp3"),
                     "rejects localhost, loopback, non-dotted/canonical IPv4, IPv6 private/mapped/NAT64, CGNAT, and .local stream URLs")
        suite.expect(WorldRadioSupport.isValidStreamURL("https://fc-radio.example.com/live.mp3")
                     && WorldRadioSupport.isValidStreamURL("https://fd-stream.example.org/aac")
                     && WorldRadioSupport.isValidStreamURL("https://[2606:4700::1]/live.mp3"),
                     "accepts public domain names starting with fc/fd and public IPv6 literals")
        suite.expect(!WorldRadioSupport.isValidStreamURL("https://example.com/" + String(repeating: "a", count: 420)),
                     "rejects overly long stream URLs (>400 chars)")

        // 2. Radio Browser JSON compaction, filtering, dedup, and popularity sorting
        let sampleJSON = """
        [
          {
            "name": "  Seoul Jazz FM  ",
            "url_resolved": "https://stream.example.kr/jazz.mp3",
            "geo_lat": 37.5665, "geo_long": 126.9780,
            "countrycode": "kr", "state": "Seoul", "tags": "jazz, chill , lounge",
            "codec": "MP3", "bitrate": 128, "hls": 0, "clickcount": 120, "votes": 500, "ssl_error": 0, "lastcheckok": 1
          },
          {
            "name": "Duplicate URL",
            "url_resolved": "https://stream.example.kr/jazz.mp3",
            "geo_lat": 37.5665, "geo_long": 126.9780,
            "countrycode": "KR", "state": "Seoul", "tags": "jazz",
            "codec": "MP3", "bitrate": 128, "hls": 0, "clickcount": 999, "votes": 0, "ssl_error": 0, "lastcheckok": 1
          },
          {
            "name": "Broken SSL",
            "url_resolved": "https://bad.example.com/live.mp3",
            "geo_lat": 35.6762, "geo_long": 139.6503,
            "countrycode": "JP", "state": "Tokyo", "tags": "pop",
            "codec": "MP3", "bitrate": 128, "hls": 0, "clickcount": 500, "votes": 0, "ssl_error": 1, "lastcheckok": 1
          },
          {
            "name": "Tokyo Ambient",
            "url_resolved": "https://stream.example.jp/ambient.m3u8",
            "geo_lat": 35.6762, "geo_long": 139.6503,
            "countrycode": "JP", "state": "Tokyo", "tags": "ambient,lofi",
            "codec": "AAC", "bitrate": 192, "hls": 1, "clickcount": 300, "votes": 1000, "ssl_error": 0, "lastcheckok": 1
          },
          {
            "name": "Null Island",
            "url_resolved": "https://null.example.com/zero.mp3",
            "geo_lat": 0, "geo_long": 0,
            "countrycode": "XX", "state": "", "tags": "",
            "codec": "MP3", "bitrate": 64, "hls": 0, "clickcount": 10, "votes": 0, "ssl_error": 0, "lastcheckok": 1
          }
        ]
        """.data(using: .utf8)!

        let stations = WorldRadioSupport.parseRadioBrowserJSON(sampleJSON)
        suite.expect(stations.count == 2, "filters duplicates, ssl_error, and (0,0) null island rows")
        suite.expect(stations[0].name == "Tokyo Ambient" && stations[0].isHLS
                     && stations[1].name == "Seoul Jazz FM" && stations[1].countryCode == "KR",
                     "sorts stations by popularity descending and normalizes country codes & whitespace")

        // 3. City clustering, country alias search, nearest-city & globe projection
        let places = WorldRadioSupport.buildPlaces(from: stations, korean: true)
        suite.expect(places.count == 2, "clusters Tokyo and Seoul into 2 distinct geographic cities")

        let countries = WorldRadioSupport.buildCountries(from: places, korean: true)
        suite.expect(countries.contains(where: { $0.countryCode == "KR" && $0.searchKey.contains("한국") }),
                     "builds searchable country summaries including Korean aliases")

        let nearest = WorldRadioSupport.nearestPlace(toLat: 37.5, lon: 127.0, in: places, maxAngleDeg: 5.0)
        suite.expect(nearest?.countryCode == "KR", "nearestPlace locates Seoul for nearby coordinates")

        let basis = WorldRadioGlobeBasis(latDeg: 37.5665, lonDeg: 126.9780)
        let seoulVec = WorldRadioSupport.unitVector(latDeg: 37.5665, lonDeg: 126.9780)
        let antipode = WorldRadioSupport.unitVector(latDeg: -37.5665, lonDeg: -53.0220)
        let projectedCenter = basis.project(ux: seoulVec.x, uy: seoulVec.y, uz: seoulVec.z, center: CGPoint(x: 100, y: 100), radius: 80)
        let projectedBack = basis.project(ux: antipode.x, uy: antipode.y, uz: antipode.z, center: CGPoint(x: 100, y: 100), radius: 80)
        suite.expect(projectedCenter != nil && abs(projectedCenter!.x - 100) < 0.01 && abs(projectedCenter!.y - 100) < 0.01,
                     "orthographic basis projects center coordinate to globe center")
        suite.expect(projectedBack == nil, "orthographic basis clips far-hemisphere points")

        // 4. Bundled Natural Earth radio-geo-v1.json asset decodes cleanly
        if let geoData = try? Data(contentsOf: URL(fileURLWithPath: "Resources/radio-geo-v1.json")),
           let geo = WorldRadioSupport.decodeGeoMap(from: geoData) {
            suite.expect(geo.landRings.count > 100 && geo.borderRings.count > 100,
                         "bundled Resources/radio-geo-v1.json decodes Natural Earth landmass and border rings")
        } else {
            suite.expect(false, "Resources/radio-geo-v1.json must be present and valid")
        }

        // 5. All offline fallback stations pass HTTPS validation
        suite.expect(WorldRadioSupport.fallbackStations.allSatisfy { WorldRadioSupport.isValidStreamURL($0.url) },
                     "all offline fallback radio stations use valid HTTPS stream URLs")

        // 6. Horizon-clamped projection & near-land filtering
        let clampedBack = basis.projectHorizonClamped(ux: antipode.x, uy: antipode.y, uz: antipode.z, center: CGPoint(x: 100, y: 100), radius: 80)
        let distFromCenter = hypot(clampedBack.x - 100, clampedBack.y - 100)
        suite.expect(abs(distFromCenter - 80.0) < 0.1,
                     "horizon-clamped projection snaps far-hemisphere polygon vertices onto limb circle")

        if let geoData = try? Data(contentsOf: URL(fileURLWithPath: "Resources/radio-geo-v1.json")),
           let geo = WorldRadioSupport.decodeGeoMap(from: geoData) {
            suite.expect(geo.isNearLand(lat: 37.5665, lon: 126.9780),
                         "Seoul coordinates pass near-land check")
            suite.expect(!geo.isNearLand(lat: -48.8767, lon: -123.3933),
                         "Point Nemo open ocean fails near-land check")
        }
    }
}
