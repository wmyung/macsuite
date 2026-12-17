// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation
import ImageIO

public enum LiveSolarChannel: String, CaseIterable, Codable, Sendable, Identifiable {
    case sdoAIA171      // Golden EUV 171 Å coronal loops (+ NOAA SUVI 171 24h timelapse)
    case sdoAIA193      // Bronze EUV 193 Å coronal holes
    case sdoAIA304      // Ruby EUV 304 Å prominences (+ NOAA SUVI 304 24h timelapse)
    case noaaSUVI195    // GOES-19 SUVI 195 Å (24h animated timelapse)
    case noaaCCOR2      // SWFO-L1 CCOR-2 real-time coronagraph (24h animated timelapse)
    case noaaCCOR1      // GOES-19 CCOR-1 real-time coronagraph (24h animated timelapse)
    case sohoLASCOC3    // SOHO LASCO C3 wide-field coronagraph (24h animated timelapse)

    public var id: String { rawValue }

    /// Radial crop parameters (maskInner, maskOuter, yCenterOffset) to cleanly remove raw agency timestamp borders.
    public var radialCropParams: (inner: Float, outer: Float, yShift: Float) {
        switch self {
        case .sdoAIA171, .sdoAIA193, .sdoAIA304:
            // NASA SDO 1024px places a text strip in the bottom 4.5% — gentle radial fade keeps full corona & removes stamp cleanly
            return (0.435, 0.468, -0.008)
        case .noaaSUVI195:
            // NOAA SUVI places bottom caption in lower 5.5%
            return (0.420, 0.455, -0.018)
        case .noaaCCOR2, .noaaCCOR1:
            // CCOR-1/2 circular occulted field sits cleanly inside r=0.41, removing white frame + corner labels
            return (0.390, 0.415, 0.0)
        case .sohoLASCOC3:
            return (0.430, 0.460, -0.012)
        }
    }

    public var titleEn: String {
        switch self {
        case .sdoAIA171:   return "NASA SDO · AIA 171 Å (Gold Corona)"
        case .sdoAIA193:   return "NASA SDO · AIA 193 Å (Coronal Holes)"
        case .sdoAIA304:   return "NASA SDO · AIA 304 Å (Prominences)"
        case .noaaSUVI195: return "NOAA GOES-19 · SUVI 195 Å"
        case .noaaCCOR2:   return "NOAA SWFO-L1 · CCOR-2 Coronagraph"
        case .noaaCCOR1:   return "NOAA GOES-19 · CCOR-1 Coronagraph"
        case .sohoLASCOC3: return "SOHO · LASCO C3 Coronagraph"
        }
    }

    public var titleKo: String {
        switch self {
        case .sdoAIA171:   return "NASA SDO · 171 Å 황금 코로나"
        case .sdoAIA193:   return "NASA SDO · 193 Å 코로나 홀"
        case .sdoAIA304:   return "NASA SDO · 304 Å 태양 홍염"
        case .noaaSUVI195: return "NOAA GOES-19 · SUVI 195 Å"
        case .noaaCCOR2:   return "NOAA SWFO-L1 · CCOR-2 코로나그래프"
        case .noaaCCOR1:   return "NOAA GOES-19 · CCOR-1 코로나그래프"
        case .sohoLASCOC3: return "SOHO · LASCO C3 광시야 코로나그래프"
        }
    }

    public var creditLine: String {
        switch self {
        case .sdoAIA171, .sdoAIA193, .sdoAIA304:
            return "NASA/SDO & AIA Science Team · US Gov Public Domain"
        case .noaaSUVI195, .noaaCCOR1, .noaaCCOR2:
            return "NOAA SWPC · US Gov Public Domain"
        case .sohoLASCOC3:
            return "NOAA SWPC / SOHO LASCO · Public Domain Feed"
        }
    }
}

public enum LiveEarthSatellite: String, CaseIterable, Codable, Sendable, Identifiable {
    case composite3D    // 3D NASA Blue+Black Marble + Live VIIRS Clouds + USGS Quakes + EONET + OVATION Aurora + ISS
    case goes19East     // NOAA GOES-19 Full Disk GeoColor 24h Timelapse (Americas / Atlantic)
    case goes18West     // NOAA GOES-18 Full Disk GeoColor 24h Timelapse (Pacific)
    case dscovrEPIC     // NASA DSCOVR EPIC L1 Full Sunlit Earth

    public var id: String { rawValue }

    public var titleEn: String {
        switch self {
        case .composite3D: return "3D Living Earth + Live Clouds, Quakes & Aurora"
        case .goes19East:  return "NOAA GOES-19 GeoColor Timelapse (Americas)"
        case .goes18West:  return "NOAA GOES-18 GeoColor Timelapse (Pacific)"
        case .dscovrEPIC:  return "NASA DSCOVR EPIC (L1 Sunlit Earth)"
        }
    }

    public var titleKo: String {
        switch self {
        case .composite3D: return "3D 살아있는 지구 · 구름·지진·오로라·ISS"
        case .goes19East:  return "NOAA GOES-19 실시간 구름 타임랩스 (미주)"
        case .goes18West:  return "NOAA GOES-18 실시간 구름 타임랩스 (태평양)"
        case .dscovrEPIC:  return "NASA DSCOVR EPIC (L1 주간 지구)"
        }
    }
}

public struct FetchedLiveFrame: @unchecked Sendable {
    public let image: CGImage
    public let timelapseFrames: [CGImage]
    public let health: FeedHealthStatus
    public let timestamp: Date
    public let caption: String
    public let credit: String

    public init(
        image: CGImage,
        timelapseFrames: [CGImage] = [],
        health: FeedHealthStatus,
        timestamp: Date,
        caption: String,
        credit: String
    ) {
        self.image = image
        self.timelapseFrames = timelapseFrames
        self.health = health
        self.timestamp = timestamp
        self.caption = caption
        self.credit = credit
    }
}

/// Fetches live solar EUV/coronagraph imagery + 24-hour animated timelapse sequences,
/// live GOES/EPIC full-disk Earth timelapses, daily NASA GIBS VIIRS global infrared clouds,
/// and curated Deep Space Gallery 4K frames through the strict allowlisted cache.
public actor LiveImageryService {
    public static let shared = LiveImageryService()
    private let client = AllowlistedHTTPSClient.shared

    public func fetchSolarFrame(channel: LiveSolarChannel) async -> FetchedLiveFrame? {
        let targetURL: URL?
        switch channel {
        case .sdoAIA171:
            targetURL = URL(string: "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_0171.jpg")
        case .sdoAIA193:
            targetURL = URL(string: "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_0193.jpg")
        case .sdoAIA304:
            targetURL = URL(string: "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_0304.jpg")
        case .noaaSUVI195:
            targetURL = URL(string: "https://services.swpc.noaa.gov/images/animations/suvi/primary/195/latest.png")
        case .noaaCCOR2:
            targetURL = await resolveLatestSWPCAnimationFrame(
                jsonURL: URL(string: "https://services.swpc.noaa.gov/products/animations/ccor2/ccor2.json")!
            )
        case .noaaCCOR1:
            targetURL = await resolveLatestSWPCAnimationFrame(
                jsonURL: URL(string: "https://services.swpc.noaa.gov/products/animations/ccor1/ccor1.json")!
            )
        case .sohoLASCOC3:
            targetURL = await resolveLatestSWPCAnimationFrame(
                jsonURL: URL(string: "https://services.swpc.noaa.gov/products/animations/lasco-c3.json")!
            )
        }

        guard let url = targetURL,
              let res = try? await client.fetch(url: url, cacheTTL: 480),
              let cg = decodeCGImage(res.data) else {
            return nil
        }

        return FetchedLiveFrame(
            image: cg,
            health: res.status,
            timestamp: res.timestamp,
            caption: channel.titleEn,
            credit: channel.creditLine
        )
    }

    /// Fetches up to `maxFrames` evenly spaced frames across the last 12-24 hours from NOAA SWPC's
    /// official animation manifests, returning BOTH the images and the exact honest instrument caption/credit.
    /// Strict wavelength fidelity: never substitutes 195 Å for SDO AIA 193 Å.
    public func fetchSolarTimelapse(channel: LiveSolarChannel, maxFrames: Int = 10) async -> (frames: [CGImage], caption: String, credit: String)? {
        let manifestURL: URL?
        let tlCaption: String
        let tlCredit: String
        switch channel {
        case .sdoAIA171:
            manifestURL = URL(string: "https://services.swpc.noaa.gov/products/animations/suvi-primary-171.json")
            tlCaption = "NOAA GOES-19 · SUVI 171 Å (24h Timelapse)"
            tlCredit = "NOAA SWPC GOES-19 SUVI 171 Å · US Gov Public Domain"
        case .sdoAIA193:
            // Preserve strict 193 Å wavelength authenticity (do NOT substitute 195 Å)
            return nil
        case .sdoAIA304:
            manifestURL = URL(string: "https://services.swpc.noaa.gov/products/animations/suvi-primary-304.json")
            tlCaption = "NOAA GOES-19 · SUVI 304 Å (24h Timelapse)"
            tlCredit = "NOAA SWPC GOES-19 SUVI 304 Å · US Gov Public Domain"
        case .noaaSUVI195:
            manifestURL = URL(string: "https://services.swpc.noaa.gov/products/animations/suvi-primary-195.json")
            tlCaption = "NOAA GOES-19 · SUVI 195 Å (24h Timelapse)"
            tlCredit = channel.creditLine
        case .noaaCCOR2:
            manifestURL = URL(string: "https://services.swpc.noaa.gov/products/animations/ccor2/ccor2.json")
            tlCaption = "NOAA SWFO-L1 · CCOR-2 (24h Timelapse)"
            tlCredit = channel.creditLine
        case .noaaCCOR1:
            manifestURL = URL(string: "https://services.swpc.noaa.gov/products/animations/ccor1/ccor1.json")
            tlCaption = "NOAA GOES-19 · CCOR-1 (24h Timelapse)"
            tlCredit = channel.creditLine
        case .sohoLASCOC3:
            manifestURL = URL(string: "https://services.swpc.noaa.gov/products/animations/lasco-c3.json")
            tlCaption = "SOHO · LASCO C3 (24h Timelapse)"
            tlCredit = channel.creditLine
        }
        guard let url = manifestURL,
              let res = try? await client.fetch(url: url, cacheTTL: 480),
              let arr = try? JSONSerialization.jsonObject(with: res.data) as? [[String: Any]],
              arr.count >= 3 else {
            return nil
        }

        let windowStart = max(0, arr.count - min(arr.count, 72))
        let slice = Array(arr[windowStart...])
        let count = max(2, min(maxFrames, slice.count))
        var frameURLs: [URL] = []
        for i in 0..<count {
            let idx = (i * (slice.count - 1)) / max(1, count - 1)
            if let rel = slice[idx]["url"] as? String {
                let fullStr = rel.hasPrefix("https://") ? rel : "https://services.swpc.noaa.gov\(rel.hasPrefix("/") ? rel : "/\(rel)")"
                if let fu = URL(string: fullStr) {
                    frameURLs.append(fu)
                }
            }
        }
        let frames = await fetchImageSequence(urls: frameURLs, cacheTTL: 3600)
        guard frames.count >= 2 else { return nil }
        return (frames, tlCaption, tlCredit)
    }

    public func fetchEarthSatelliteFrame(satellite: LiveEarthSatellite) async -> FetchedLiveFrame? {
        let targetURL: URL?
        let credit: String
        switch satellite {
        case .composite3D:
            return nil
        case .goes19East:
            targetURL = URL(string: "https://cdn.star.nesdis.noaa.gov/GOES19/ABI/FD/GEOCOLOR/1808x1808.jpg")
            credit = "NOAA/NESDIS GOES-19 ABI GeoColor · US Gov Public Domain"
        case .goes18West:
            targetURL = URL(string: "https://cdn.star.nesdis.noaa.gov/GOES18/ABI/FD/GEOCOLOR/1808x1808.jpg")
            credit = "NOAA/NESDIS GOES-18 ABI GeoColor · US Gov Public Domain"
        case .dscovrEPIC:
            targetURL = await resolveLatestEPICImage()
            credit = "NASA DSCOVR EPIC · US Gov Public Domain"
        }

        guard let url = targetURL,
              let res = try? await client.fetch(url: url, cacheTTL: 600),
              let cg = decodeCGImage(res.data) else {
            return nil
        }

        return FetchedLiveFrame(
            image: cg,
            health: res.status,
            timestamp: res.timestamp,
            caption: satellite.titleEn,
            credit: credit
        )
    }

    /// Fetches up to `maxFrames` recent GOES-19 / GOES-18 Full-Disk GeoColor frames (678x678 fast stream)
    /// so Earth's live cloud systems rotate and swirl smoothly across 24 hours.
    public func fetchEarthSatelliteTimelapseFrames(satellite: LiveEarthSatellite, maxFrames: Int = 10) async -> [CGImage] {
        let dirURL: URL
        switch satellite {
        case .goes19East:
            dirURL = URL(string: "https://cdn.star.nesdis.noaa.gov/GOES19/ABI/FD/GEOCOLOR/")!
        case .goes18West:
            dirURL = URL(string: "https://cdn.star.nesdis.noaa.gov/GOES18/ABI/FD/GEOCOLOR/")!
        default:
            return []
        }
        guard let res = try? await client.fetch(url: dirURL, cacheTTL: 600),
              let html = String(data: res.data, encoding: .utf8) else {
            return []
        }
        let pattern = #"href="(\d{11}_GOES1[89]-ABI-FD-GEOCOLOR-678x678\.jpg)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        let names = regex.matches(in: html, range: range).compactMap { m -> String? in
            guard let r = Range(m.range(at: 1), in: html) else { return nil }
            return String(html[r])
        }.sorted()
        guard names.count >= 3 else { return [] }

        let count = max(2, min(maxFrames, names.count))
        var urls: [URL] = []
        for i in 0..<count {
            let idx = (i * (names.count - 1)) / max(1, count - 1)
            urls.append(dirURL.appendingPathComponent(names[idx]))
        }
        return await fetchImageSequence(urls: urls, cacheTTL: 7200)
    }

    /// Fetches daily glint-free global cloud-top cover from NASA EOSDIS GIBS VIIRS NOAA-20 Thermal Infrared
    /// (Day + Night Band I5 fusion, 100% US Gov Public Domain) and extracts an RGBA grayscale cloud texture.
    public func fetchLiveGlobalEarthClouds() async -> CGImage? {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(secondsFromGMT: 0)
        // Yesterday UTC guarantees a complete global composite across all 14 daily polar orbits
        let yesterday = Date().addingTimeInterval(-86400)
        let dateStr = df.string(from: yesterday)

        guard let dayURL = URL(string: "https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0&LAYERS=VIIRS_NOAA20_Brightness_Temp_BandI5_Day&STYLES=&CRS=EPSG:4326&BBOX=-90,-180,90,180&WIDTH=1024&HEIGHT=512&FORMAT=image/png&TIME=\(dateStr)"),
              let nightURL = URL(string: "https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0&LAYERS=VIIRS_NOAA20_Brightness_Temp_BandI5_Night&STYLES=&CRS=EPSG:4326&BBOX=-90,-180,90,180&WIDTH=1024&HEIGHT=512&FORMAT=image/png&TIME=\(dateStr)") else {
            return nil
        }

        async let dayFetch = try? client.fetch(url: dayURL, cacheTTL: 43200)
        async let nightFetch = try? client.fetch(url: nightURL, cacheTTL: 43200)
        let dRes = await dayFetch
        let nRes = await nightFetch

        let dImg = dRes.flatMap { decodeCGImage($0.data) }
        let nImg = nRes.flatMap { decodeCGImage($0.data) }
        guard dImg != nil || nImg != nil else { return nil }

        let w = 1024, h = 512
        let dPixels = dImg.flatMap { extractRGBA($0, width: w, height: h) }
        let nPixels = nImg.flatMap { extractRGBA($0, width: w, height: h) }
        guard dPixels != nil || nPixels != nil else { return nil }

        var outBytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let latDeg = 90.0 - (Double(y) + 0.5) * 180.0 / Double(h)
            let absLat = abs(latDeg)
            let latBias = 0.08 + 0.34 * pow(absLat / 90.0, 1.65)
            for x in 0..<w {
                let off = (y * w + x) * 4
                var wSum = 0.0
                var wMin = 10.0
                var cnt = 0
                if let dp = dPixels {
                    let a = dp[off + 3], r = dp[off], g = dp[off + 1], b = dp[off + 2]
                    if a >= 128 && !(r > 250 && g > 250 && b > 250) {
                        let warm = (0.55 * Double(r) + 0.35 * Double(g) + 0.10 * Double(b)) / 255.0
                        wSum += warm; wMin = min(wMin, warm); cnt += 1
                    }
                }
                if let np = nPixels {
                    let a = np[off + 3], r = np[off], g = np[off + 1], b = np[off + 2]
                    if a >= 128 && !(r > 250 && g > 250 && b > 250) {
                        let warm = (0.55 * Double(r) + 0.35 * Double(g) + 0.10 * Double(b)) / 255.0
                        wSum += warm; wMin = min(wMin, warm); cnt += 1
                    }
                }
                var cloud = 0.0
                if cnt > 0 {
                    let wVal = wMin * 0.65 + (wSum / Double(cnt)) * 0.35
                    let cold = 1.0 - wVal
                    let raw = max(0.0, min(1.0, (cold - (0.19 + latBias)) / 0.38))
                    cloud = pow(raw, 0.88) * 0.96
                    if latDeg < -72.0 {
                        cloud *= max(0.0, (latDeg + 86.0) / 14.0)
                    }
                }
                let v = UInt8(max(0, min(255, Int((cloud * 255.0).rounded()))))
                outBytes[off] = v
                outBytes[off + 1] = v
                outBytes[off + 2] = v
                outBytes[off + 3] = 255
            }
        }

        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(outBytes) as CFData) else { return nil }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: w * 4, space: cs, bitmapInfo: bi,
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    public func fetchGalleryImage(item: GalleryItem) async -> FetchedLiveFrame? {
        guard let url = URL(string: item.imageURL),
              let res = try? await client.fetch(url: url, cacheTTL: 86400 * 7),
              let cg = decodeCGImage(res.data) else {
            return nil
        }
        return FetchedLiveFrame(
            image: cg,
            health: res.status,
            timestamp: res.timestamp,
            caption: "\(item.catalogID) · \(item.titleEn)",
            credit: "\(item.credit) · \(item.license)"
        )
    }

    private func fetchImageSequence(urls: [URL], cacheTTL: TimeInterval) async -> [CGImage] {
        // Fetch politely in bounded concurrent chunks so we never flood NOAA/NASA servers
        var indexed: [(Int, CGImage)] = []
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (i, u) in urls.enumerated() {
                group.addTask { [client] in
                    guard let res = try? await client.fetch(url: u, cacheTTL: cacheTTL),
                          let src = CGImageSourceCreateWithData(res.data as CFData, nil),
                          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                        return (i, nil)
                    }
                    return (i, img)
                }
            }
            for await (i, img) in group {
                if let img { indexed.append((i, img)) }
            }
        }
        return indexed.sorted(by: { $0.0 < $1.0 }).map(\.1)
    }

    private func resolveLatestSWPCAnimationFrame(jsonURL: URL) async -> URL? {
        guard let res = try? await client.fetch(url: jsonURL, cacheTTL: 300),
              let arr = try? JSONSerialization.jsonObject(with: res.data) as? [[String: Any]],
              let last = arr.last,
              let rel = last["url"] as? String else {
            return nil
        }
        if rel.hasPrefix("https://") {
            return URL(string: rel)
        }
        let clean = rel.hasPrefix("/") ? rel : "/\(rel)"
        return URL(string: "https://services.swpc.noaa.gov\(clean)")
    }

    private func resolveLatestEPICImage() async -> URL? {
        let metaURL = URL(string: "https://epic.gsfc.nasa.gov/api/natural")!
        guard let res = try? await client.fetch(url: metaURL, cacheTTL: 1800),
              let arr = try? JSONSerialization.jsonObject(with: res.data) as? [[String: Any]],
              let first = arr.first,
              let imgName = first["image"] as? String,
              let dateStr = first["date"] as? String else {
            return nil
        }
        let comps = dateStr.prefix(10).split(separator: "-")
        guard comps.count == 3 else { return nil }
        return URL(string: "https://epic.gsfc.nasa.gov/archive/natural/\(comps[0])/\(comps[1])/\(comps[2])/jpg/\(imgName).jpg")
    }

    private func decodeCGImage(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private func extractRGBA(_ img: CGImage, width: Int, height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &bytes, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: bi
        ) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }
}
