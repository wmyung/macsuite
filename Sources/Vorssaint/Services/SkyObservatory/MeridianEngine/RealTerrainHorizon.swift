// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Compression
import Foundation

public struct TerrainHorizonProfile: Codable, Sendable {
    public static let azimuthBins = 720  // 0.5 degree resolution (0 = North, clockwise)
    public static let bandCount = 5      // 5 atmospheric distance layers (0.15 -> 55 km)

    public let latDeg: Double
    public let lonDeg: Double
    public let observerElevationM: Double
    public let maxRidgeDeg: Double
    public let maxRidgeAzimuthDeg: Double
    public let isRealDEM: Bool
    public let attribution: String
    public let schemaVersion: Int
    /// Flattened [bandIndex * 720 + azIndex] elevation angles in degrees.
    public let bandsDeg: [Float]

    public static let currentSchemaVersion = 2

    public func maxElevationDeg(atAzimuthDeg az: Double) -> Float {
        let norm = EphemerisEngine.normDeg(az)
        let idx = min(Self.azimuthBins - 1, Int((norm * 2.0).rounded()) % Self.azimuthBins)
        var best: Float = -5.0
        for b in 0..<Self.bandCount {
            best = max(best, bandsDeg[b * Self.azimuthBins + idx])
        }
        return best
    }

    public static func procedural(latDeg: Double, lonDeg: Double, style: String = "mountains") -> TerrainHorizonProfile {
        var bands = [Float](repeating: 0.0, count: bandCount * azimuthBins)
        let seed = abs(latDeg * 13.7 + lonDeg * 7.3)
        for b in 0..<bandCount {
            let amp: Double
            let freq: Double
            switch style {
            case "sea":
                amp = b == 0 ? 0.15 : 0.0
                freq = 2.0
            case "city":
                amp = b < 2 ? 2.6 - Double(b) * 0.7 : 0.4
                freq = 17.0 + Double(b) * 5.0
            default:
                amp = 1.2 + Double(b) * 0.95
                freq = 3.0 + Double(b) * 2.3
            }
            for i in 0..<azimuthBins {
                let rad = Double(i) * 0.5 * EphemerisEngine.deg2rad
                let wave: Double
                if style == "city" && b < 2 {
                    let block = floor(Double(i) / (6.0 + Double(b) * 3.0))
                    let h = abs(sin(block * 12.9898 + seed) * 43758.5453).truncatingRemainder(dividingBy: 1.0)
                    wave = h * amp
                } else {
                    let ridge = 0.55 * sin(rad * freq + seed + Double(b) * 1.4)
                        + 0.30 * sin(rad * (freq * 2.3) - seed * 0.7)
                        + 0.15 * cos(rad * (freq * 4.7) + Double(b) * 2.1)
                    wave = max(0.0, (ridge * 0.5 + 0.5) * amp)
                }
                bands[b * azimuthBins + i] = Float(wave)
            }
        }
        return TerrainHorizonProfile(
            latDeg: latDeg,
            lonDeg: lonDeg,
            observerElevationM: 40.0,
            maxRidgeDeg: style == "sea" ? 0.15 : 5.0,
            maxRidgeAzimuthDeg: 0.0,
            isRealDEM: false,
            attribution: "Procedural Horizon Silhouette",
            schemaVersion: Self.currentSchemaVersion,
            bandsDeg: bands
        )
    }
}

/// On-device 55 km 5-band real terrain horizon engine powered by Copernicus DEM GLO-90 COG
/// (AWS Open Data, Copernicus Free, Full & Open commercial-safe license — zero Viewfinder Panoramas NC contamination).
public actor RealTerrainHorizonEngine {
    public static let shared = RealTerrainHorizonEngine()

    public struct DEMTile: Sendable {
        public let width: Int
        public let height: Int
        public let latFloor: Int
        public let lonFloor: Int
        public let elevations: [Float] // row-major north-to-south, west-to-east
    }

    private var tileCache: [String: DEMTile] = [:]
    private var profileCache: [String: TerrainHorizonProfile] = [:]
    private let diskCacheDir: URL

    private static let distanceBandsKm: [(Double, Double)] = [
        (0.15, 1.8),
        (1.8, 4.5),
        (4.5, 11.0),
        (11.0, 24.0),
        (24.0, 55.0),
    ]

    public init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskCacheDir = base.appendingPathComponent("com.meridiansky.app/TerrainHorizon", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskCacheDir, withIntermediateDirectories: true)
    }

    /// Compute or load cached 55 km real terrain horizon for `(latDeg, lonDeg)`.
    /// Coordinates snap to a 0.005 deg (~500 m) grid so exact location never leaks.
    public func horizonProfile(latDeg: Double, lonDeg: Double, eyeHeightM: Double = 10.0) async -> TerrainHorizonProfile {
        let snapLat = (latDeg / 0.005).rounded() * 0.005
        let snapLon = (lonDeg / 0.005).rounded() * 0.005
        let key = String(format: "%.3f_%.3f_%.0f", snapLat, snapLon, eyeHeightM)

        if let cached = profileCache[key] {
            return cached
        }
        // Versioned cache filename guarantees stale/unverified v1 caches can never bypass v2 validation
        let diskURL = diskCacheDir.appendingPathComponent("profile_v\(TerrainHorizonProfile.currentSchemaVersion)_\(key).json")
        if let data = try? Data(contentsOf: diskURL),
           let decoded = try? JSONDecoder().decode(TerrainHorizonProfile.self, from: data),
           decoded.schemaVersion == TerrainHorizonProfile.currentSchemaVersion,
           decoded.bandsDeg.count == TerrainHorizonProfile.bandCount * TerrainHorizonProfile.azimuthBins {
            profileCache[key] = decoded
            return decoded
        }

        // Determine required 1x1 degree Copernicus DEM GLO-90 tiles covering 55 km radius
        let dLat = 58.0 / 111.32
        let cosLat = max(0.15, cos(snapLat * EphemerisEngine.deg2rad))
        let dLon = 58.0 / (111.32 * cosLat)

        let latMin = Int(floor(snapLat - dLat))
        let latMax = Int(floor(snapLat + dLat))
        let lonMin = Int(floor(snapLon - dLon))
        let lonMax = Int(floor(snapLon + dLon))

        enum TileFetchOutcome {
            case tile(DEMTile)
            case oceanAbsent    // Legitimate HTTP 404 (open ocean tile absent from Copernicus DEM)
            case failed         // Network/HTTP 5xx/corrupt decode failure -> MUST fail closed!
        }

        var loadedTiles: [String: DEMTile] = [:]
        var anyTileFailed = false
        for latF in latMin...latMax {
            guard latF >= -90 && latF <= 89 else { continue }
            for lonF in lonMin...lonMax {
                let normLonF = ((lonF + 180) % 360 + 360) % 360 - 180
                switch await fetchDEMTileOutcome(latFloor: latF, lonFloor: normLonF) {
                case .tile(let tile):
                    loadedTiles["\(latF)_\(normLonF)"] = tile
                case .oceanAbsent:
                    break
                case .failed:
                    anyTileFailed = true
                }
            }
        }

        // Fail-closed: never cache or label partial/failed DEM fetches as real terrain!
        guard !anyTileFailed && !loadedTiles.isEmpty else {
            return TerrainHorizonProfile.procedural(latDeg: snapLat, lonDeg: snapLon)
        }

        func sampleElevation(lat: Double, lon: Double) -> Double {
            let lf = Int(floor(lat))
            var lof = Int(floor(lon))
            if lof >= 180 { lof -= 360 }
            if lof < -180 { lof += 360 }
            guard let tile = loadedTiles["\(lf)_\(lof)"] else { return 0.0 }
            let fy = max(0.0, min(1.0, Double(lf + 1) - lat)) * Double(tile.height - 1)
            let fx = max(0.0, min(1.0, lon - Double(lof))) * Double(tile.width - 1)
            let x0 = Int(fx), y0 = Int(fy)
            let x1 = min(tile.width - 1, x0 + 1)
            let y1 = min(tile.height - 1, y0 + 1)
            let tx = fx - Double(x0), ty = fy - Double(y0)
            let v00 = Double(max(0.0, tile.elevations[y0 * tile.width + x0]))
            let v10 = Double(max(0.0, tile.elevations[y0 * tile.width + x1]))
            let v01 = Double(max(0.0, tile.elevations[y1 * tile.width + x0]))
            let v11 = Double(max(0.0, tile.elevations[y1 * tile.width + x1]))
            let top = v00 * (1.0 - tx) + v10 * tx
            let bot = v01 * (1.0 - tx) + v11 * tx
            return top * (1.0 - ty) + bot * ty
        }

        let obsElev = sampleElevation(lat: snapLat, lon: snapLon) + eyeHeightM
        let rEarth = 6_371_000.0
        let kRefr = 0.13
        let effEarth2 = 2.0 * rEarth / (1.0 - kRefr)
        let seaDipDeg = -acos(rEarth / (rEarth + max(0.0, obsElev))) * EphemerisEngine.rad2deg

        var bands = [Float](repeating: Float(seaDipDeg), count: TerrainHorizonProfile.bandCount * TerrainHorizonProfile.azimuthBins)
        var maxRidge: Double = seaDipDeg
        var maxRidgeAz: Double = 0.0

        let latScale = 1.0 / 111_320.0
        let lonScale = 1.0 / (111_320.0 * cosLat)

        for azIdx in 0..<TerrainHorizonProfile.azimuthBins {
            let azDeg = Double(azIdx) * 0.5
            let azRad = azDeg * EphemerisEngine.deg2rad
            let sinAz = sin(azRad)
            let cosAz = cos(azRad)

            for (bIdx, (dStartKm, dEndKm)) in Self.distanceBandsKm.enumerated() {
                var bandBest = seaDipDeg
                var dM = dStartKm * 1000.0
                let dEndM = dEndKm * 1000.0
                while dM <= dEndM {
                    let sLat = snapLat + (dM * cosAz) * latScale
                    let sLon = snapLon + (dM * sinAz) * lonScale
                    let elev = sampleElevation(lat: sLat, lon: sLon)
                    let dropM = (dM * dM) / effEarth2
                    let angleDeg = atan2(elev - obsElev - dropM, dM) * EphemerisEngine.rad2deg
                    if angleDeg > bandBest { bandBest = angleDeg }
                    dM += 90.0 + dM * 0.015
                }
                bands[bIdx * TerrainHorizonProfile.azimuthBins + azIdx] = Float(bandBest)
                if bandBest > maxRidge {
                    maxRidge = bandBest
                    maxRidgeAz = azDeg
                }
            }
        }

        let profile = TerrainHorizonProfile(
            latDeg: snapLat,
            lonDeg: snapLon,
            observerElevationM: obsElev,
            maxRidgeDeg: maxRidge,
            maxRidgeAzimuthDeg: maxRidgeAz,
            isRealDEM: true,
            attribution: "Copernicus DEM GLO-90 © DLR e.V. 2010–2014 & Airbus Defence and Space GmbH 2014–2018 provided under COPERNICUS by the EU and ESA; provided as-is without warranty or liability.",
            schemaVersion: TerrainHorizonProfile.currentSchemaVersion,
            bandsDeg: bands
        )
        profileCache[key] = profile
        if let encoded = try? JSONEncoder().encode(profile) {
            try? encoded.write(to: diskURL, options: .atomic)
        }
        return profile
    }

    private enum TileFetchOutcomeInternal {
        case tile(DEMTile)
        case oceanAbsent
        case failed
    }

    private func fetchDEMTileOutcome(latFloor: Int, lonFloor: Int) async -> TileFetchOutcomeInternal {
        let key = "\(latFloor)_\(lonFloor)"
        if let cached = tileCache[key] { return .tile(cached) }

        let ns = latFloor >= 0 ? "N" : "S"
        let ew = lonFloor >= 0 ? "E" : "W"
        let tileName = String(format: "Copernicus_DSM_COG_30_%@%02d_00_%@%03d_00_DEM", ns, abs(latFloor), ew, abs(lonFloor))
        let diskTile = diskCacheDir.appendingPathComponent("\(tileName).tif")

        let rawData: Data
        if let onDisk = try? Data(contentsOf: diskTile), onDisk.count > 1024, onDisk.count <= 12_000_000 {
            rawData = onDisk
        } else {
            guard let url = URL(string: "https://copernicus-dem-90m.s3.amazonaws.com/\(tileName)/\(tileName).tif") else {
                return .failed
            }
            // Route strictly through AllowlistedHTTPSClient for redirect host re-validation & streaming 12 MB byte cap
            switch await AllowlistedHTTPSClient.shared.fetchRaw(url: url, maxBytes: 12_000_000) {
            case .notFound:
                return .oceanAbsent
            case .failed:
                return .failed
            case .ok(let data):
                guard data.count > 1024 else { return .failed }
                rawData = data
                try? data.write(to: diskTile, options: .atomic)
                pruneDiskCache(maxBytes: 40 * 1024 * 1024)
            }
        }

        guard let parsed = Self.decodeCopernicusCOGFloat32(rawData, latFloor: latFloor, lonFloor: lonFloor) else {
            try? FileManager.default.removeItem(at: diskTile)
            return .failed
        }
        if tileCache.count > 16 {
            tileCache.removeAll()
        }
        tileCache[key] = parsed
        return .tile(parsed)
    }

    /// Pure-Swift TIFF COG decoder for Copernicus DEM GLO-90 (32-bit float, Deflate/zlib, Predictor 3).
    public static func decodeCopernicusCOGFloat32(_ data: Data, latFloor: Int, lonFloor: Int) -> DEMTile? {
        guard data.count > 64 else { return nil }
        let isLittle = data[0] == 0x49 && data[1] == 0x49
        guard isLittle else { return nil } // Copernicus COGs are little-endian II

        func u16(_ off: Int) -> UInt16 {
            guard off + 2 <= data.count else { return 0 }
            return UInt16(data[off]) | (UInt16(data[off + 1]) << 8)
        }
        func u32(_ off: Int) -> UInt32 {
            guard off + 4 <= data.count else { return 0 }
            return UInt32(data[off])
                | (UInt32(data[off + 1]) << 8)
                | (UInt32(data[off + 2]) << 16)
                | (UInt32(data[off + 3]) << 24)
        }

        let ifdOffset = Int(u32(4))
        guard ifdOffset + 2 < data.count else { return nil }
        let entryCount = Int(u16(ifdOffset))

        var width = 0, height = 0, bits = 0, compression = 0, predictor = 1
        var tileWidth = 0, tileLength = 0
        var tileOffsets: [Int] = []
        var tileCounts: [Int] = []

        func readU32Array(type: UInt16, count: Int, valFieldOff: Int) -> [Int]? {
            guard count > 0, count <= 4096 else { return nil }
            let elemSize = (type == 3) ? 2 : 4
            if count == 1 {
                guard valFieldOff + elemSize <= data.count else { return nil }
                return [type == 3 ? Int(u16(valFieldOff)) : Int(u32(valFieldOff))]
            }
            guard valFieldOff + 4 <= data.count else { return nil }
            let ptr = Int(u32(valFieldOff))
            let (totalBytes, mulOv) = count.multipliedReportingOverflow(by: elemSize)
            let (endOff, addOv) = ptr.addingReportingOverflow(totalBytes)
            guard !mulOv, !addOv, ptr >= 0, endOff <= data.count else { return nil }

            var arr: [Int] = []
            arr.reserveCapacity(count)
            for k in 0..<count {
                if type == 3 {
                    arr.append(Int(u16(ptr + k * 2)))
                } else {
                    arr.append(Int(u32(ptr + k * 4)))
                }
            }
            return arr
        }

        for i in 0..<entryCount {
            let off = ifdOffset + 2 + i * 12
            guard off + 12 <= data.count else { break }
            let tag = u16(off)
            let typ = u16(off + 2)
            let cnt = Int(u32(off + 4))
            let valOff = off + 8
            let scalarVal = typ == 3 ? Int(u16(valOff)) : Int(u32(valOff))
            switch tag {
            case 256: width = scalarVal
            case 257: height = scalarVal
            case 258: bits = scalarVal
            case 259: compression = scalarVal
            case 317: predictor = scalarVal
            case 322: tileWidth = scalarVal
            case 323: tileLength = scalarVal
            case 324:
                guard let parsed = readU32Array(type: typ, count: cnt, valFieldOff: valOff) else { return nil }
                tileOffsets = parsed
            case 325:
                guard let parsed = readU32Array(type: typ, count: cnt, valFieldOff: valOff) else { return nil }
                tileCounts = parsed
            default: break
            }
        }

        guard width > 0, height > 0, width <= 4096, height <= 4096,
              bits == 32, compression == 8,
              tileWidth > 0, tileLength > 0, tileWidth <= 4096, tileLength <= 4096,
              !tileOffsets.isEmpty, tileOffsets.count <= 4096, tileOffsets.count == tileCounts.count else {
            return nil
        }

        let tilesAcross = (width + tileWidth - 1) / tileWidth
        let tilesDown = (height + tileLength - 1) / tileLength
        let (totalTiles, tileOverflow) = tilesAcross.multipliedReportingOverflow(by: tilesDown)
        guard !tileOverflow, totalTiles > 0, totalTiles <= 4096, tileOffsets.count >= totalTiles else { return nil }

        let (pixelsPerTile, pxOverflow) = tileWidth.multipliedReportingOverflow(by: tileLength)
        let (tileRawBytes, bytesOverflow) = pixelsPerTile.multipliedReportingOverflow(by: 4)
        guard !pxOverflow, !bytesOverflow, tileRawBytes > 0, tileRawBytes <= 64 * 1024 * 1024 else { return nil }

        var output = [Float](repeating: 0.0, count: width * height)

        for ty in 0..<tilesDown {
            for tx in 0..<tilesAcross {
                let tIdx = ty * tilesAcross + tx
                let start = tileOffsets[tIdx]
                let len = tileCounts[tIdx]
                // Fail-closed: corrupt/truncated tile block MUST abort decoding rather than producing silent zero elevation!
                guard start >= 0, len > 2, start + len <= data.count else { return nil }

                // TIFF Deflate (compression 8) wraps RFC 1950 zlib header (2 bytes) before raw deflate stream
                let slice = data[(start + 2)..<(start + len)]
                var decompressed = [UInt8](repeating: 0, count: tileRawBytes)
                let decodedSize = slice.withUnsafeBytes { srcPtr -> Int in
                    guard let base = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                    return compression_decode_buffer(&decompressed, tileRawBytes, base, slice.count, nil, COMPRESSION_ZLIB)
                }
                guard decodedSize == tileRawBytes else { return nil }

                // Undo TIFF Predictor 3 (floating-point horizontal byte-plane differencing)
                for row in 0..<tileLength {
                    let globalY = ty * tileLength + row
                    if globalY >= height { break }
                    let rowBase = row * tileWidth * 4
                    if predictor == 3 {
                        for k in 1..<(tileWidth * 4) {
                            decompressed[rowBase + k] = decompressed[rowBase + k] &+ decompressed[rowBase + k - 1]
                        }
                    }
                    let copyCols = min(tileWidth, width - tx * tileWidth)
                    for col in 0..<copyCols {
                        let globalX = tx * tileWidth + col
                        let fBits: UInt32
                        if predictor == 3 {
                            // Predictor 3 stores byte planes big-endian order (MSB plane first)
                            let b0 = UInt32(decompressed[rowBase + col])
                            let b1 = UInt32(decompressed[rowBase + tileWidth + col])
                            let b2 = UInt32(decompressed[rowBase + tileWidth * 2 + col])
                            let b3 = UInt32(decompressed[rowBase + tileWidth * 3 + col])
                            fBits = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
                        } else {
                            let p = rowBase + col * 4
                            fBits = UInt32(decompressed[p])
                                | (UInt32(decompressed[p + 1]) << 8)
                                | (UInt32(decompressed[p + 2]) << 16)
                                | (UInt32(decompressed[p + 3]) << 24)
                        }
                        let val = Float(bitPattern: fBits)
                        output[globalY * width + globalX] = val.isFinite ? val : 0.0
                    }
                }
            }
        }

        return DEMTile(width: width, height: height, latFloor: latFloor, lonFloor: lonFloor, elevations: output)
    }

    private func pruneDiskCache(maxBytes: Int) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: diskCacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }
        var total = 0
        var entries: [(URL, Int, Date)] = []
        for f in files {
            let vals = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = vals?.fileSize ?? 0
            let dt = vals?.contentModificationDate ?? .distantPast
            total += sz
            entries.append((f, sz, dt))
        }
        guard total > maxBytes else { return }
        for (url, sz, _) in entries.sorted(by: { $0.2 < $1.2 }) {
            try? FileManager.default.removeItem(at: url)
            total -= sz
            if total <= maxBytes { break }
        }
    }
}
