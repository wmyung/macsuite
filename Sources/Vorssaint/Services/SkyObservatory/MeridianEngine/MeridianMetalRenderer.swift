// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Metal
import MetalKit
import simd
import UniformTypeIdentifiers

/// Bit-exact Swift mirror of MSL `FrameUniforms` (strictly 16-byte `SIMD4<Float>` lanes).
public struct MetalFrameUniforms {
    public var viewportTimeMode = SIMD4<Float>(1440, 900, 0, 0)
    public var camParams = SIMD4<Float>(Float.pi, 0.38, 1.0, 68.0 * .pi / 180.0)
    public var geoTime = SIMD4<Float>(0, 0, 0, 0)
    public var sunHorizAndAlt = SIMD4<Float>(0, -0.5, 0.86, -30)
    public var moonHorizAndIllum = SIMD4<Float>(0.3, 0.5, 0.8, 0.6)
    public var sunEqAndKp = SIMD4<Float>(1, 0, 0, 2.5)
    public var flagsA = SIMD4<Float>(0.25, 1, 1, 1)
    public var flagsB = SIMD4<Float>(0, 1, 0, 0)
    public var mediaParams = SIMD4<Float>(0, 1.0, 400, 0)
    public var issAndFlag = SIMD4<Float>(0, 1, 0, 1)
    public var mediaCropParams = SIMD4<Float>(0.435, 0.468, -0.008, 0.0)
    public var particleParams = SIMD4<Float>(0.25, 120.0, 0.2, 1.0)
    public var flagsC = SIMD4<Float>(1, 1, 0.55, 0)
    public var earthFX = SIMD4<Float>(1, 0, 0, 0)
    public var planetPos: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
        .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero
    )
    public var planetColors: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
        .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero
    )
}

public struct MetalEarthMarker {
    public var posAndIntensity: SIMD4<Float>
    public var colorAndKind: SIMD4<Float>
}

public struct MetalStarVertex {
    public var eqPosAndMag: SIMD4<Float>
    public var rgbAndPhase: SIMD4<Float>
}

public struct MetalLineVertex {
    public var eqPosSelf: SIMD4<Float>
    public var eqPosOther: SIMD4<Float>
    public var color: SIMD4<Float>
}

/// Shared GPU resource hub so all monitors (built-in + external + preview + offscreen snapshot)
/// reuse a single MTLDevice, compiled shader library, star buffer, constellation buffer, NASA textures,
/// live 24h timelapse texture sequence, live VIIRS clouds, and cached Depth-Effect Clock texture.
@MainActor
public final class MeridianMetalHub {
    public static let shared = MeridianMetalHub()

    public let device: MTLDevice?
    public let commandQueue: MTLCommandQueue?

    public private(set) var horizonPipeline: MTLRenderPipelineState?
    public private(set) var earthPipeline: MTLRenderPipelineState?
    public private(set) var solarPipeline: MTLRenderPipelineState?
    public private(set) var liveMediaPipeline: MTLRenderPipelineState?
    public private(set) var retroPipeline: MTLRenderPipelineState?
    public private(set) var particlePipeline: MTLRenderPipelineState?
    public private(set) var starPipeline: MTLRenderPipelineState?
    public private(set) var linePipeline: MTLRenderPipelineState?

    public private(set) var starBuffer: MTLBuffer?
    public private(set) var starCount: Int = 0
    public private(set) var constellationLineBuffer: MTLBuffer?
    public private(set) var constellationVertexCount: Int = 0
    public private(set) var asterismLineBuffer: MTLBuffer?
    public private(set) var asterismVertexCount: Int = 0
    public private(set) var terrainBuffer: MTLBuffer?
    private static let maxEarthMarkers = 64

    public private(set) var earthDayTex: MTLTexture?
    public private(set) var earthNightTex: MTLTexture?
    public private(set) var earthCloudTex: MTLTexture?
    public private(set) var moonTex: MTLTexture?
    public private(set) var fallbackBlackTex: MTLTexture?
    public private(set) var liveMediaTex: MTLTexture?
    public private(set) var liveMediaAspect: Float = 1.0
    public private(set) var timelapseTextures: [MTLTexture] = []
    public private(set) var auroraTex: MTLTexture?
    public private(set) var depthClockTex: MTLTexture?
    private var lastDepthClockKey: String = ""

    public private(set) var shaderCompileError: String?

    private init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()
        guard let dev else {
            self.shaderCompileError = "No Metal GPU device available"
            return
        }
        setupPipelines(device: dev)
        setupGeometryBuffers(device: dev)
        setupBundledTextures(device: dev)
        updateTerrainProfile(TerrainHorizonProfile.procedural(latDeg: 37.5665, lonDeg: 126.9780))
    }

    private func setupPipelines(device: MTLDevice) {
        do {
            let library = try device.makeLibrary(source: MeridianMetalShaders.source, options: nil)
            let fullVert = library.makeFunction(name: "fullscreenVertex")

            func makeBG(_ fragName: String) throws -> MTLRenderPipelineState {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = fullVert
                desc.fragmentFunction = library.makeFunction(name: fragName)
                desc.colorAttachments[0].pixelFormat = .bgra8Unorm
                return try device.makeRenderPipelineState(descriptor: desc)
            }

            horizonPipeline   = try makeBG("horizonSkyFragment")
            earthPipeline     = try makeBG("livingEarthFragment")
            solarPipeline     = try makeBG("solarSystemFragment")
            liveMediaPipeline = try makeBG("liveMediaFragment")
            retroPipeline     = try makeBG("retroCRTFragment")
            particlePipeline  = try makeBG("particleChamberFragment")

            let starDesc = MTLRenderPipelineDescriptor()
            starDesc.vertexFunction = library.makeFunction(name: "starVertex")
            starDesc.fragmentFunction = library.makeFunction(name: "starFragment")
            starDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            starDesc.colorAttachments[0].isBlendingEnabled = true
            starDesc.colorAttachments[0].rgbBlendOperation = .add
            starDesc.colorAttachments[0].alphaBlendOperation = .add
            starDesc.colorAttachments[0].sourceRGBBlendFactor = .one
            starDesc.colorAttachments[0].destinationRGBBlendFactor = .one
            starDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            starDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            starPipeline = try device.makeRenderPipelineState(descriptor: starDesc)

            let lineDesc = MTLRenderPipelineDescriptor()
            lineDesc.vertexFunction = library.makeFunction(name: "lineVertex")
            lineDesc.fragmentFunction = library.makeFunction(name: "lineFragment")
            lineDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            lineDesc.colorAttachments[0].isBlendingEnabled = true
            lineDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            lineDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            lineDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            lineDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            linePipeline = try device.makeRenderPipelineState(descriptor: lineDesc)
        } catch {
            self.shaderCompileError = "Metal shader compilation failed: \(error.localizedDescription)"
        }
    }

    private func setupGeometryBuffers(device: MTLDevice) {
        let repo = CatalogRepository.shared

        var starVerts: [MetalStarVertex] = []
        starVerts.reserveCapacity(repo.stars.count)
        for (i, s) in repo.stars.enumerated() {
            let eq = EphemerisEngine.equatorialUnitVector(raDeg: s.ra, decDeg: s.dec)
            let rgb = s.spectralRGB
            let phase = Float((i * 73) % 997) / 997.0
            starVerts.append(MetalStarVertex(
                eqPosAndMag: SIMD4<Float>(Float(eq.x), Float(eq.y), Float(eq.z), Float(s.mag)),
                rgbAndPhase: SIMD4<Float>(rgb.x, rgb.y, rgb.z, phase)
            ))
        }
        starCount = starVerts.count
        if !starVerts.isEmpty {
            starBuffer = device.makeBuffer(bytes: starVerts, length: starVerts.count * MemoryLayout<MetalStarVertex>.stride, options: .storageModeShared)
        }

        // Clean-room 88 constellation segments (refined silver-celestial engraving)
        var conVerts: [MetalLineVertex] = []
        let conColor = SIMD4<Float>(0.56, 0.76, 0.98, 0.28)
        for con in repo.constellations {
            for edge in con.edges where edge.count == 2 {
                guard let a = repo.starByHIP[edge[0]], let b = repo.starByHIP[edge[1]] else { continue }
                let va = EphemerisEngine.equatorialUnitVector(raDeg: a.ra, decDeg: a.dec)
                let vb = EphemerisEngine.equatorialUnitVector(raDeg: b.ra, decDeg: b.dec)
                // Guard against any edge > 25 deg
                guard simd_dot(va, vb) > 0.906 else { continue }
                let fa = SIMD4<Float>(Float(va.x), Float(va.y), Float(va.z), 1)
                let fb = SIMD4<Float>(Float(vb.x), Float(vb.y), Float(vb.z), 1)
                conVerts.append(MetalLineVertex(eqPosSelf: fa, eqPosOther: fb, color: conColor))
                conVerts.append(MetalLineVertex(eqPosSelf: fb, eqPosOther: fa, color: conColor))
            }
        }
        constellationVertexCount = conVerts.count
        if !conVerts.isEmpty {
            constellationLineBuffer = device.makeBuffer(bytes: conVerts, length: conVerts.count * MemoryLayout<MetalLineVertex>.stride, options: .storageModeShared)
        }

        // 7 iconic seasonal asterisms in warm horological brass
        var astVerts: [MetalLineVertex] = []
        let astColor = SIMD4<Float>(0.90, 0.76, 0.48, 0.50)
        for ast in repo.asterisms {
            for edge in ast.edges where edge.count == 2 {
                guard let a = repo.starByHIP[edge[0]], let b = repo.starByHIP[edge[1]] else { continue }
                let va = EphemerisEngine.equatorialUnitVector(raDeg: a.ra, decDeg: a.dec)
                let vb = EphemerisEngine.equatorialUnitVector(raDeg: b.ra, decDeg: b.dec)
                let fa = SIMD4<Float>(Float(va.x), Float(va.y), Float(va.z), 1)
                let fb = SIMD4<Float>(Float(vb.x), Float(vb.y), Float(vb.z), 1)
                astVerts.append(MetalLineVertex(eqPosSelf: fa, eqPosOther: fb, color: astColor))
                astVerts.append(MetalLineVertex(eqPosSelf: fb, eqPosOther: fa, color: astColor))
            }
        }
        asterismVertexCount = astVerts.count
        if !astVerts.isEmpty {
            asterismLineBuffer = device.makeBuffer(bytes: astVerts, length: astVerts.count * MemoryLayout<MetalLineVertex>.stride, options: .storageModeShared)
        }
    }

    private func setupBundledTextures(device: MTLDevice) {
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue,
            .textureStorageMode: MTLStorageMode.private.rawValue,
        ]
        if let url = CatalogRepository.resourceURL("Textures/earth_day", ext: "jpg") {
            earthDayTex = try? loader.newTexture(URL: url, options: opts)
        }
        if let url = CatalogRepository.resourceURL("Textures/earth_night", ext: "jpg") {
            earthNightTex = try? loader.newTexture(URL: url, options: opts)
        }
        if let url = CatalogRepository.resourceURL("Textures/earth_clouds", ext: "jpg") {
            earthCloudTex = try? loader.newTexture(URL: url, options: opts)
        }
        if let url = CatalogRepository.resourceURL("Textures/moon", ext: "jpg") {
            moonTex = try? loader.newTexture(URL: url, options: opts)
        }

        // Guaranteed 2x2 transparent-black fallback texture so Metal bindings are never nil
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 2, height: 2, mipmapped: false)
        desc.usage = [.shaderRead]
        if let black = device.makeTexture(descriptor: desc) {
            let zeros = [UInt8](repeating: 0, count: 16)
            black.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: zeros, bytesPerRow: 8)
            fallbackBlackTex = black
        }
    }

    public func updateTerrainProfile(_ profile: TerrainHorizonProfile) {
        guard let device, profile.bandsDeg.count == TerrainHorizonProfile.bandCount * TerrainHorizonProfile.azimuthBins else { return }
        terrainBuffer = device.makeBuffer(
            bytes: profile.bandsDeg,
            length: profile.bandsDeg.count * MemoryLayout<Float>.stride,
            options: .storageModeShared
        )
    }

    public func updateLiveMediaImage(_ image: CGImage?) {
        guard let device, let image else {
            liveMediaTex = nil
            timelapseTextures = []
            liveMediaAspect = 1.0
            return
        }
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue,
            .textureStorageMode: MTLStorageMode.private.rawValue,
        ]
        if let tex = try? loader.newTexture(cgImage: image, options: opts) {
            liveMediaTex = tex
            liveMediaAspect = Float(image.width) / Float(max(1, image.height))
        }
    }

    public func updateTimelapseImages(_ images: [CGImage]) {
        guard let device else { return }
        guard images.count >= 2 else {
            timelapseTextures = []
            return
        }
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue,
            .textureStorageMode: MTLStorageMode.private.rawValue,
        ]
        var uploaded: [MTLTexture] = []
        uploaded.reserveCapacity(images.count)
        for img in images {
            if let tex = try? loader.newTexture(cgImage: img, options: opts) {
                uploaded.append(tex)
            }
        }
        timelapseTextures = uploaded
    }

    public func updateLiveEarthCloudImage(_ image: CGImage?) {
        guard let device, let image else { return }
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue,
            .textureStorageMode: MTLStorageMode.private.rawValue,
        ]
        if let tex = try? loader.newTexture(cgImage: image, options: opts) {
            earthCloudTex = tex
        }
    }

    public func updateAuroraGrid(_ grid: AuroraOvationGrid?) {
        guard let device, let grid, grid.probabilities.count == 360 * 181 else {
            auroraTex = nil
            return
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 360, height: 181, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        let scaled = grid.probabilities.map { UInt8(min(255, Int($0) * 255 / 100)) }
        tex.replace(region: MTLRegionMake2D(0, 0, 360, 181), mipmapLevel: 0, withBytes: scaled, bytesPerRow: 360)
        auroraTex = tex
    }

    static func timeZone(forCityID cityID: String, lonDeg: Double) -> TimeZone {
        let map: [String: String] = [
            "seoul": "Asia/Seoul", "bundang": "Asia/Seoul", "busan": "Asia/Seoul", "jeju": "Asia/Seoul",
            "daejeon": "Asia/Seoul", "daegu": "Asia/Seoul",
            "tokyo": "Asia/Tokyo", "kyoto": "Asia/Tokyo", "osaka": "Asia/Tokyo",
            "taipei": "Asia/Taipei", "hongkong": "Asia/Hong_Kong", "shanghai": "Asia/Shanghai", "beijing": "Asia/Shanghai",
            "singapore": "Asia/Singapore", "bangkok": "Asia/Bangkok", "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata",
            "dubai": "Asia/Dubai", "istanbul": "Europe/Istanbul", "athens": "Europe/Athens", "cairo": "Africa/Cairo",
            "london": "Europe/London", "paris": "Europe/Paris", "berlin": "Europe/Berlin", "zurich": "Europe/Zurich",
            "rome": "Europe/Rome", "madrid": "Europe/Madrid", "reykjavik": "Atlantic/Reykjavik", "tromso": "Europe/Oslo",
            "newyork": "America/New_York", "new_york": "America/New_York", "boston": "America/New_York",
            "toronto": "America/Toronto", "chicago": "America/Chicago", "denver": "America/Denver",
            "losangeles": "America/Los_Angeles", "sanfrancisco": "America/Los_Angeles",
            "seattle": "America/Los_Angeles", "vancouver": "America/Vancouver", "fairbanks": "America/Anchorage",
            "honolulu": "Pacific/Honolulu", "maunakea": "Pacific/Honolulu", "atacama": "America/Santiago",
            "santiago": "America/Santiago", "saopaulo": "America/Sao_Paulo", "buenosaires": "America/Argentina/Buenos_Aires",
            "sydney": "Australia/Sydney", "auckland": "Pacific/Auckland", "capetown": "Africa/Johannesburg",
        ]
        if let id = map[cityID.lowercased()], let tz = TimeZone(identifier: id) {
            return tz
        }
        let approxOffset = Int((lonDeg / 15.0).rounded()) * 3600
        let localOffset = TimeZone.current.secondsFromGMT()
        // If custom coordinates fall in the user's own UTC offset band, keep system TimeZone (preserving DST).
        if abs(approxOffset - localOffset) <= 1800 {
            return .current
        }
        return TimeZone(secondsFromGMT: approxOffset) ?? .current
    }

    private static func timeZone(for city: CityEntry) -> TimeZone {
        timeZone(forCityID: city.id, lonDeg: city.lon)
    }

    /// Generates and caches an Apple Lock-Screen-style Horological Depth-Effect Clock RGBA texture
    /// positioned so the 55 km real mountain silhouette cleanly slices across the lower edge of the numerals.
    private func ensureDepthClockTexture(date: Date, city: CityEntry, language: MeridianLanguage) {
        guard let device else { return }
        let tz = Self.timeZone(for: city)
        let tf = DateFormatter()
        tf.timeZone = tz
        tf.dateFormat = "HH:mm"
        let timeStr = tf.string(from: date)

        let df = DateFormatter()
        df.timeZone = tz
        df.locale = Locale(identifier: language.resolved.rawValue)
        df.dateFormat = "EEE, MMM d"
        let dateStr = "\(df.string(from: date).uppercased())  ·  \((language.resolved == .ko ? city.ko : city.en).uppercased())"

        let key = "\(timeStr)|\(dateStr)"
        if key == lastDepthClockKey, depthClockTex != nil { return }
        lastDepthClockKey = key

        let w = 1600, h = 1000
        var raw = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: &raw, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bi) else { return }

        // Clear transparent
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))

        // Subtle soft shadow behind numerals for readability against bright stars/twilight
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 18, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48))

        // Eyebrow Date + Location above the giant time numerals (CGContext y=0 is bottom!)
        let eyeFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 22, nil)
        let eyeAttrs: [CFString: Any] = [
            kCTFontAttributeName: eyeFont,
            kCTForegroundColorAttributeName: CGColor(red: 0.89, green: 0.80, blue: 0.62, alpha: 0.86),
            kCTKernAttributeName: 3.2 as CFNumber,
        ]
        let eyeLine = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, dateStr as CFString, eyeAttrs as CFDictionary)!)
        let eyeBounds = CTLineGetBoundsWithOptions(eyeLine, .useOpticalBounds)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: (CGFloat(w) - eyeBounds.width) * 0.5, y: 404)
        CTLineDraw(eyeLine, ctx)

        // Giant ultra-refined Horological Time Numerals positioned so baseline sits ~218px from bottom
        // -> mountain ridges (~180..320px from bottom) physically overlap the lower portion of the digits!
        let bigFont = CTFontCreateWithName("HelveticaNeue-Thin" as CFString, 214, nil)
        let bigAttrs: [CFString: Any] = [
            kCTFontAttributeName: bigFont,
            kCTForegroundColorAttributeName: CGColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 0.95),
            kCTKernAttributeName: 6.0 as CFNumber,
        ]
        let bigLine = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, timeStr as CFString, bigAttrs as CFDictionary)!)
        let bigBounds = CTLineGetBoundsWithOptions(bigLine, .useOpticalBounds)
        ctx.textPosition = CGPoint(x: (CGFloat(w) - bigBounds.width) * 0.5, y: 218)
        CTLineDraw(bigLine, ctx)

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.shaderRead]
        if let tex = device.makeTexture(descriptor: desc) {
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: raw, bytesPerRow: w * 4)
            depthClockTex = tex
        }
    }

    /// Selects the active pair of timelapse textures and blend factor [0..1] for smooth animated playback.
    private func resolveLiveMediaTextures(elapsedTime: Float, enableTimelapse: Bool) -> (MTLTexture?, MTLTexture?, Float) {
        if enableTimelapse && timelapseTextures.count >= 2 {
            let n = timelapseTextures.count
            // 1.15 seconds per timelapse step -> silky breathing 24-hour cycle over ~12 seconds
            let fPos = (elapsedTime * 0.85).truncatingRemainder(dividingBy: Float(n))
            let i0 = max(0, min(n - 1, Int(floor(fPos))))
            let i1 = (i0 + 1) % n
            let frac = fPos - floor(fPos)
            return (timelapseTextures[i0], timelapseTextures[i1], frac)
        }
        return (liveMediaTex, liveMediaTex, 0.0)
    }

    public func buildUniforms(
        viewport: CGSize,
        elapsedTime: Float,
        settings: MeridianSettings.Snapshot,
        camera: CameraState,
        city: CityEntry,
        date: Date,
        liveBundle: LiveCosmosBundle,
        issPosition: ISSLivePosition
    ) -> MetalFrameUniforms {
        var u = MetalFrameUniforms()

        let modeIndex: Float
        switch settings.mode {
        case .horizon:          modeIndex = 0
        case .livingEarth:      modeIndex = 1
        case .celestialSphere:  modeIndex = 2
        case .solarSystem:      modeIndex = 3
        case .liveSun:          modeIndex = 4
        case .deepSpaceGallery: modeIndex = 5
        case .retroTerminal:    modeIndex = 6
        case .particleChamber:  modeIndex = 7
        }

        let jdUT = EphemerisEngine.julianDate(from: date)
        let latRad = Float(city.lat * EphemerisEngine.deg2rad)
        let lonRad = Float(city.lon * EphemerisEngine.deg2rad)
        let lstRad = Float(EphemerisEngine.lstDegrees(jdUT: jdUT, lonDeg: city.lon) * EphemerisEngine.deg2rad)
        let gmstRad = Float(EphemerisEngine.gmstDegrees(jdUT: jdUT) * EphemerisEngine.deg2rad)

        let sun = EphemerisEngine.sunPosition(date: date, latDeg: city.lat, lonDeg: city.lon)
        let sunH = EphemerisEngine.horizontalUnitVector(altDeg: sun.horizontal.altDeg, azDeg: sun.horizontal.azDeg)
        let sunEqD = EphemerisEngine.equatorialUnitVector(raDeg: sun.raDeg, decDeg: sun.decDeg)

        let moon = EphemerisEngine.moonPosition(date: date, latDeg: city.lat, lonDeg: city.lon)
        let moonH = EphemerisEngine.horizontalUnitVector(altDeg: moon.horizontal.altDeg, azDeg: moon.horizontal.azDeg)

        let issLat = issPosition.latitudeDeg * EphemerisEngine.deg2rad
        let issLon = issPosition.longitudeDeg * EphemerisEngine.deg2rad
        let issUnit = SIMD3<Float>(
            Float(cos(issLat) * cos(issLon)),
            Float(sin(issLat)),
            Float(-cos(issLat) * sin(issLon))
        )

        let (_, _, tlBlend) = resolveLiveMediaTextures(elapsedTime: elapsedTime, enableTimelapse: settings.enableTimelapseMotion)
        let crop = settings.solarChannel.radialCropParams
        let sw = liveBundle.spaceWeather
        let hasLiveAny = (liveMediaTex != nil) || !timelapseTextures.isEmpty

        let meteorActivity: Float = EphemerisEngine.activeMeteorShowers(on: date).isEmpty ? 0.50 : 0.92

        let fovDeg = min(105.0, max(42.0, settings.horizonFovDeg))
        u.viewportTimeMode = SIMD4<Float>(Float(viewport.width), Float(viewport.height), elapsedTime, modeIndex)
        u.camParams = SIMD4<Float>(
            Float(camera.yawDeg * EphemerisEngine.deg2rad),
            Float(camera.pitchDeg * EphemerisEngine.deg2rad),
            Float(camera.zoom),
            Float(fovDeg * EphemerisEngine.deg2rad)
        )
        u.geoTime = SIMD4<Float>(latRad, lonRad, lstRad, gmstRad)
        u.sunHorizAndAlt = SIMD4<Float>(sunH.x, sunH.y, sunH.z, Float(sun.horizontal.altDeg))
        u.moonHorizAndIllum = SIMD4<Float>(moonH.x, moonH.y, moonH.z, Float(moon.illumination))
        u.sunEqAndKp = SIMD4<Float>(Float(sunEqD.x), Float(sunEqD.y), Float(sunEqD.z), Float(sw.kpIndex))
        u.flagsA = SIMD4<Float>(
            Float(settings.lightPollutionLevel),
            settings.showMilkyWay ? 1 : 0,
            settings.showLiveAurora ? 1 : 0,
            settings.terrainStyle == .none ? 0 : 1
        )
        u.flagsB = SIMD4<Float>(
            settings.redNightVision ? 1 : 0,
            settings.showAtmosphericTwinkle ? 1 : 0,
            hasLiveAny ? 1 : 0,
            auroraTex != nil ? 1 : 0
        )
        let kb = settings.galleryKenBurns ? (elapsedTime * 0.015).truncatingRemainder(dividingBy: 1.0) : 0.0
        u.mediaParams = SIMD4<Float>(
            kb,
            liveMediaAspect,
            Float(sw.solarWindSpeedKmS),
            (settings.mode == .livingEarth && settings.earthSatellite != .composite3D) ? 1 : 0
        )
        u.issAndFlag = SIMD4<Float>(issUnit.x, issUnit.y, issUnit.z, settings.showISSTrack ? 1 : 0)
        u.mediaCropParams = SIMD4<Float>(crop.inner, crop.outer, crop.yShift, tlBlend)
        u.particleParams = SIMD4<Float>(
            Float(sw.protonFluxGPU),
            Float(sw.electronFluxGPU),
            Float(sw.kpIndex / 9.0),
            Float(min(1.8, max(0.5, settings.starBrightness)))
        )
        u.flagsC = SIMD4<Float>(
            settings.showLiveClouds ? 1 : 0,
            settings.showEarthEvents ? 1 : 0,
            meteorActivity,
            earthCloudTex != nil ? 1 : 0
        )

        let markerCount = Self.packEarthMarkers(settings: settings, liveBundle: liveBundle).count
        u.earthFX = SIMD4<Float>(
            settings.showEarthAtmosphere ? 1 : 0,
            settings.earthSensorMode.shaderCode,
            Float(min(markerCount, Self.maxEarthMarkers)),
            0
        )

        // Pack per-mode 9-slot vectors (Orrery planets in mode 3; Live USGS/EONET Earth pulse beacons in modes 1 & 2)
        if settings.mode == .solarSystem {
            let planets = EphemerisEngine.planetPositions(date: date, latDeg: city.lat, lonDeg: city.lon)
            let earthH = EphemerisEngine.earthHeliocentricAU(date: date)
            let eScaled = SkyAtlasProjector.scaledHeliocentric(earthH, radius: 2.75)

            var posArr = [SIMD4<Float>](repeating: .zero, count: 9)
            var colArr = [SIMD4<Float>](repeating: .zero, count: 9)

            posArr[2] = SIMD4<Float>(Float(eScaled.x), Float(eScaled.y), Float(eScaled.z), 0)
            colArr[2] = SIMD4<Float>(0.24, 0.58, 0.96, 0.27)

            let mapIndices = [0, 1, 3, 4, 5, 6, 7, 8]
            let radii: [Double] = [1.65, 2.25, 3.40, 5.10, 6.90, 9.20, 11.40, 13.20]
            let sizes: [Float]  = [0.16, 0.25, 0.22, 0.58, 0.50, 0.35, 0.33, 0.14]
            for (i, p) in planets.prefix(8).enumerated() {
                let slot = mapIndices[i]
                let sPos = SkyAtlasProjector.scaledHeliocentric(p.heliocentricAU, radius: radii[i])
                posArr[slot] = SIMD4<Float>(Float(sPos.x), Float(sPos.y), Float(sPos.z), 0)
                let c = p.planet.tintRGB
                colArr[slot] = SIMD4<Float>(c.x, c.y, c.z, sizes[i])
            }
            u.planetPos = (posArr[0], posArr[1], posArr[2], posArr[3], posArr[4], posArr[5], posArr[6], posArr[7], posArr[8])
            u.planetColors = (colArr[0], colArr[1], colArr[2], colArr[3], colArr[4], colArr[5], colArr[6], colArr[7], colArr[8])
        } else if settings.mode == .livingEarth || settings.mode == .celestialSphere {
            var posArr = [SIMD4<Float>](repeating: .zero, count: 9)
            var colArr = [SIMD4<Float>](repeating: .zero, count: 9)
            var slot = 0
            for eq in liveBundle.earthquakes.prefix(5) {
                let la = eq.latDeg * EphemerisEngine.deg2rad
                let lo = eq.lonDeg * EphemerisEngine.deg2rad
                let intensity = Float(max(0.35, min(1.4, (eq.magnitude - 1.5) / 4.2)))
                posArr[slot] = SIMD4<Float>(Float(cos(la) * cos(lo)), Float(sin(la)), Float(-cos(la) * sin(lo)), intensity)
                colArr[slot] = SIMD4<Float>(1.0, 0.58, 0.24, 1.0) // kind=1.0: expanding seismic wave
                slot += 1
            }
            for ev in liveBundle.naturalEvents.prefix(4) where slot < 9 {
                let la = ev.latDeg * EphemerisEngine.deg2rad
                let lo = ev.lonDeg * EphemerisEngine.deg2rad
                posArr[slot] = SIMD4<Float>(Float(cos(la) * cos(lo)), Float(sin(la)), Float(-cos(la) * sin(lo)), 0.8)
                let rgb: SIMD3<Float> = ev.categoryID == "severeStorms"
                    ? SIMD3<Float>(0.36, 0.88, 1.0)
                    : SIMD3<Float>(0.96, 0.36, 0.42)
                colArr[slot] = SIMD4<Float>(rgb.x, rgb.y, rgb.z, 2.0) // kind=2.0: pulsing EONET beacon
                slot += 1
            }
            u.planetPos = (posArr[0], posArr[1], posArr[2], posArr[3], posArr[4], posArr[5], posArr[6], posArr[7], posArr[8])
            u.planetColors = (colArr[0], colArr[1], colArr[2], colArr[3], colArr[4], colArr[5], colArr[6], colArr[7], colArr[8])
        }

        return u
    }

    /// Pure per-frame marker packer for Living Earth / Celestial Sphere GPU fragment inline bytes (2048 B <= 4096 B).
    public static func packEarthMarkers(
        settings: MeridianSettings.Snapshot,
        liveBundle: LiveCosmosBundle
    ) -> [MetalEarthMarker] {
        guard settings.mode == .livingEarth || settings.mode == .celestialSphere else { return [] }
        var packedMarkers: [MetalEarthMarker] = []
        packedMarkers.reserveCapacity(Self.maxEarthMarkers)
        func unitPos(_ latDeg: Double, _ lonDeg: Double, intensity: Float) -> SIMD4<Float> {
            let la = latDeg * EphemerisEngine.deg2rad
            let lo = lonDeg * EphemerisEngine.deg2rad
            return SIMD4<Float>(Float(cos(la) * cos(lo)), Float(sin(la)), Float(-cos(la) * sin(lo)), intensity)
        }
        if settings.showEarthEvents {
            for eq in liveBundle.earthquakes.prefix(8) {
                let intensity = Float(max(0.35, min(1.4, (eq.magnitude - 1.5) / 4.2)))
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(eq.latDeg, eq.lonDeg, intensity: intensity),
                    colorAndKind: SIMD4<Float>(1.0, 0.58, 0.24, 1.0)
                ))
            }
            for d in liveBundle.globalTelemetry.disasters.prefix(10) where packedMarkers.count < Self.maxEarthMarkers {
                let rgb: SIMD3<Float>
                switch d.alertLevel.lowercased() {
                case "red":    rgb = SIMD3<Float>(1.0, 0.22, 0.28)
                case "orange": rgb = SIMD3<Float>(1.0, 0.58, 0.18)
                default:       rgb = SIMD3<Float>(0.36, 0.88, 1.0)
                }
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(d.latDeg, d.lonDeg, intensity: d.alertLevel.lowercased() == "red" ? 1.25 : 0.85),
                    colorAndKind: SIMD4<Float>(rgb.x, rgb.y, rgb.z, d.kind == .earthquake ? 1.0 : 2.0)
                ))
            }
            for ev in liveBundle.naturalEvents.prefix(6) where packedMarkers.count < Self.maxEarthMarkers {
                let rgb: SIMD3<Float> = ev.categoryID == "severeStorms"
                    ? SIMD3<Float>(0.36, 0.88, 1.0)
                    : SIMD3<Float>(0.96, 0.36, 0.42)
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(ev.latDeg, ev.lonDeg, intensity: 0.85),
                    colorAndKind: SIMD4<Float>(rgb.x, rgb.y, rgb.z, 2.0)
                ))
            }
        }
        if settings.showEarthConflicts {
            for c in liveBundle.globalTelemetry.conflicts.prefix(10) where packedMarkers.count < Self.maxEarthMarkers {
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(c.latDeg, c.lonDeg, intensity: c.severity == .high ? 1.3 : 0.9),
                    colorAndKind: SIMD4<Float>(1.0, 0.16, 0.24, 5.0)
                ))
            }
        }
        if settings.showEarthFlights {
            for f in liveBundle.globalTelemetry.militaryFlights.prefix(8) where packedMarkers.count < Self.maxEarthMarkers {
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(f.latDeg, f.lonDeg, intensity: 1.0),
                    colorAndKind: SIMD4<Float>(1.0, 0.82, 0.28, 3.0)
                ))
            }
            for f in liveBundle.globalTelemetry.flights.prefix(12) where packedMarkers.count < Self.maxEarthMarkers {
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(f.latDeg, f.lonDeg, intensity: 0.8),
                    colorAndKind: SIMD4<Float>(0.38, 0.90, 1.0, 3.0)
                ))
            }
        }
        if settings.showEarthShips {
            let liveShips = liveBundle.globalTelemetry.vessels.filter { !$0.isChokepoint }.prefix(6)
            let corridors = liveBundle.globalTelemetry.vessels.filter { $0.isChokepoint }.prefix(4)
            for s in Array(liveShips) + Array(corridors) where packedMarkers.count < Self.maxEarthMarkers {
                packedMarkers.append(MetalEarthMarker(
                    posAndIntensity: unitPos(s.latDeg, s.lonDeg, intensity: s.isChokepoint ? 0.95 : 0.75),
                    colorAndKind: SIMD4<Float>(0.22, 0.95, 0.74, 4.0)
                ))
            }
        }
        return packedMarkers
    }

    public func encodeFrame(
        encoder: MTLRenderCommandEncoder,
        uniforms: inout MetalFrameUniforms,
        settings: MeridianSettings.Snapshot,
        earthMarkers: [MetalEarthMarker] = []
    ) {
        let fallback = fallbackBlackTex
        let bgPipe: MTLRenderPipelineState?
        switch settings.mode {
        case .horizon:          bgPipe = horizonPipeline
        case .livingEarth, .celestialSphere: bgPipe = earthPipeline
        case .solarSystem:      bgPipe = solarPipeline
        case .liveSun, .deepSpaceGallery: bgPipe = liveMediaPipeline
        case .retroTerminal:    bgPipe = retroPipeline
        case .particleChamber:  bgPipe = particlePipeline
        }

        let (texA, texB, _) = resolveLiveMediaTextures(
            elapsedTime: uniforms.viewportTimeMode.z,
            enableTimelapse: settings.enableTimelapseMotion
        )

        if let bgPipe {
            let activeMarkerCount = min(earthMarkers.count, Self.maxEarthMarkers)
            uniforms.earthFX.z = Float(activeMarkerCount)
            var inlineMarkers = [MetalEarthMarker](
                repeating: MetalEarthMarker(posAndIntensity: .zero, colorAndKind: .zero),
                count: Self.maxEarthMarkers
            )
            for i in 0..<activeMarkerCount {
                inlineMarkers[i] = earthMarkers[i]
            }
            encoder.setRenderPipelineState(bgPipe)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MetalFrameUniforms>.stride, index: 0)
            if let terrainBuffer {
                encoder.setFragmentBuffer(terrainBuffer, offset: 0, index: 1)
            }
            // Per-frame inline bytes (64 * 32 = 2048 bytes <= 4096-byte Metal limit) eliminates CPU/GPU shared-buffer races.
            inlineMarkers.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    encoder.setFragmentBytes(base, length: Self.maxEarthMarkers * MemoryLayout<MetalEarthMarker>.stride, index: 2)
                }
            }
            encoder.setFragmentTexture(earthDayTex ?? fallback, index: 0)
            encoder.setFragmentTexture(earthNightTex ?? fallback, index: 1)
            encoder.setFragmentTexture(texA ?? fallback, index: 2)
            encoder.setFragmentTexture(auroraTex ?? fallback, index: 3)
            encoder.setFragmentTexture(earthCloudTex ?? fallback, index: 4)
            encoder.setFragmentTexture(texB ?? texA ?? fallback, index: 5)
            encoder.setFragmentTexture(depthClockTex ?? fallback, index: 6)
            encoder.setFragmentTexture(moonTex ?? fallback, index: 7)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        // Draw Stars & Constellations on sky/space/orrery/CRT modes
        if settings.mode != .liveSun && settings.mode != .deepSpaceGallery && settings.mode != .particleChamber {
            if settings.showConstellationLines,
               let linePipeline,
               let conBuf = constellationLineBuffer,
               constellationVertexCount > 0,
               settings.mode != .solarSystem {
                encoder.setRenderPipelineState(linePipeline)
                encoder.setVertexBuffer(conBuf, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<MetalFrameUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: constellationVertexCount)

                if settings.showAsterisms, let astBuf = asterismLineBuffer, asterismVertexCount > 0 {
                    encoder.setVertexBuffer(astBuf, offset: 0, index: 0)
                    encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: asterismVertexCount)
                }
            }

            if let starPipeline, let starBuffer, starCount > 0 {
                encoder.setRenderPipelineState(starPipeline)
                encoder.setVertexBuffer(starBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<MetalFrameUniforms>.stride, index: 1)
                if let terrainBuffer {
                    encoder.setVertexBuffer(terrainBuffer, offset: 0, index: 2)
                }
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MetalFrameUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: starCount)
            }
        }
    }

    /// Renders a crisp offscreen 4K/display-native CGImage (with Metal sky + Depth Clock + CoreGraphics Observatory Atlas labels
    /// + optional Horological telemetry footer) for static wallpaper, Lock Screen sync, and viral 4K share cards.
    func renderOffscreenSnapshot(
        pixelWidth: Int,
        pixelHeight: Int,
        settings: MeridianSettings.Snapshot,
        camera: CameraState,
        city: CityEntry,
        date: Date,
        terrain: TerrainHorizonProfile?,
        liveBundle: LiveCosmosBundle,
        issPosition: ISSLivePosition,
        includePosterFooter: Bool = false,
        customCreditLine: String? = nil,
        elapsedTime: Float = 2.4,
        clockOptions: SkyObservatoryClockRenderOptions? = nil
    ) -> CGImage? {
        guard let device, let queue = commandQueue else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pixelWidth,
            height: pixelHeight,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let targetTex = device.makeTexture(descriptor: desc) else { return nil }

        let rpDesc = MTLRenderPassDescriptor()
        rpDesc.colorAttachments[0].texture = targetTex
        rpDesc.colorAttachments[0].loadAction = .clear
        rpDesc.colorAttachments[0].storeAction = .store
        rpDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0.008, green: 0.012, blue: 0.026, alpha: 1.0)

        var uniforms = buildUniforms(
            viewport: CGSize(width: pixelWidth, height: pixelHeight),
            elapsedTime: elapsedTime,
            settings: settings,
            camera: camera,
            city: city,
            date: date,
            liveBundle: liveBundle,
            issPosition: issPosition
        )

        let earthMarkers = Self.packEarthMarkers(settings: settings, liveBundle: liveBundle)
        guard let cmdBuf = queue.makeCommandBuffer(),
              let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: rpDesc) else { return nil }
        encodeFrame(encoder: encoder, uniforms: &uniforms, settings: settings, earthMarkers: earthMarkers)
        encoder.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let bytesPerRow = pixelWidth * 4
        var raw = [UInt8](repeating: 0, count: bytesPerRow * pixelHeight)
        targetTex.getBytes(&raw, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight), mipmapLevel: 0)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: &raw,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        // Enforce crisp Retina vector antialiasing & subpixel font positioning (zero stair-stepping!)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelQuantization(false)
        ctx.setShouldSubpixelQuantizeFonts(false)

        var labelSettings = settings
        labelSettings.showDepthClock = clockOptions?.enabled ?? false

        // Composite crisp Retina vector clock directly at full native display resolution (never stretched!)
        if let clk = clockOptions, clk.enabled {
            let depthTerrain = (settings.mode == .horizon && settings.terrainStyle != .none && clk.style == .depth) ? terrain : nil
            Self.drawCrispVectorClock(
                in: ctx,
                width: pixelWidth,
                height: pixelHeight,
                date: Date(),
                cityID: city.id,
                cityName: settings.preferKorean ? city.ko : city.en,
                lonDeg: city.lon,
                languageCode: settings.language.resolved.rawValue,
                isKorean: settings.preferKorean,
                options: clk,
                depthTerrain: depthTerrain,
                depthCamera: depthTerrain != nil ? camera : nil,
                depthFovDeg: settings.horizonFovDeg
            )
        }

        // Composite Observatory Atlas Labels cleanly using CoreGraphics (respecting Clock & footer zones)
        let labels = SkyAtlasProjector.projectLabels(
            size: CGSize(width: pixelWidth, height: pixelHeight),
            settings: labelSettings,
            camera: camera,
            city: city,
            date: date,
            terrain: terrain,
            liveBundle: liveBundle,
            issPosition: issPosition,
            hudExclusionRect: includePosterFooter ? CGRect(x: 0, y: CGFloat(pixelHeight) - 180, width: CGFloat(pixelWidth), height: 180) : nil
        )
        drawAtlasLabels(in: ctx, width: pixelWidth, height: pixelHeight, labels: labels, settings: labelSettings)

        if includePosterFooter {
            drawSharePosterFooter(
                in: ctx,
                width: pixelWidth,
                height: pixelHeight,
                city: city,
                date: date,
                settings: settings,
                liveBundle: liveBundle,
                customCreditLine: customCreditLine
            )
        }

        return ctx.makeImage()
    }

    private func drawAtlasLabels(
        in ctx: CGContext,
        width: Int,
        height: Int,
        labels: [AtlasProjectedLabel],
        settings: MeridianSettings.Snapshot
    ) {
        let scale = max(1.0, CGFloat(height) / 1080.0)
        for label in labels {
            let x = label.screenPoint.x
            let y = CGFloat(height) - label.screenPoint.y // CGContext bottom-left origin

            if let rgb = label.dotRGB {
                ctx.setFillColor(CGColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 0.95))
                let r = 3.2 * scale
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }

            let fontSize: CGFloat
            let color: CGColor
            switch label.kind {
            case .constellation:
                fontSize = 11.5 * scale
                color = CGColor(red: 0.62, green: 0.80, blue: 1.0, alpha: 0.88)
            case .sun, .moon, .planet:
                fontSize = 13.0 * scale
                color = CGColor(red: 1.0, green: 0.90, blue: 0.64, alpha: 0.96)
            case .dso:
                fontSize = 11.5 * scale
                color = CGColor(red: 0.86, green: 0.78, blue: 0.98, alpha: 0.92)
            case .iss:
                fontSize = 12.0 * scale
                color = CGColor(red: 0.45, green: 0.94, blue: 1.0, alpha: 0.98)
            case .earthquake:
                fontSize = 11.5 * scale
                color = CGColor(red: 1.0, green: 0.64, blue: 0.30, alpha: 0.98)
            case .earthEvent:
                fontSize = 11.5 * scale
                color = CGColor(red: 0.96, green: 0.46, blue: 0.52, alpha: 0.98)
            default:
                fontSize = (label.kind == .brightStar ? 12.5 : 10.5) * scale
                color = CGColor(red: 0.94, green: 0.96, blue: 1.0, alpha: label.kind == .brightStar ? 0.94 : 0.72)
            }

            let titleStr = label.badge != nil ? "[\(label.badge!)] \(label.title)" : label.title
            drawText(titleStr, at: CGPoint(x: x + 8 * scale, y: y - 5 * scale), size: fontSize, color: color, in: ctx)
            if let sub = label.subtitle {
                drawText(sub, at: CGPoint(x: x + 8 * scale, y: y - 19 * scale), size: 9.5 * scale, color: CGColor(red: 0.74, green: 0.79, blue: 0.88, alpha: 0.82), in: ctx)
            }
        }
    }

    private func drawSharePosterFooter(
        in ctx: CGContext,
        width: Int,
        height: Int,
        city: CityEntry,
        date: Date,
        settings: MeridianSettings.Snapshot,
        liveBundle: LiveCosmosBundle,
        customCreditLine: String?
    ) {
        let scale = max(1.0, CGFloat(height) / 1080.0)
        let barH = 92.0 * scale
        ctx.setFillColor(CGColor(red: 0.043, green: 0.051, blue: 0.071, alpha: 0.86))
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: barH))
        ctx.setFillColor(CGColor(red: 0.851, green: 0.722, blue: 0.510, alpha: 0.68))
        ctx.fill(CGRect(x: 0, y: barH, width: CGFloat(width), height: 1.5 * scale))

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        df.timeZone = TimeZone(secondsFromGMT: 0)
        let ts = df.string(from: date)
        let sw = liveBundle.spaceWeather
        let credit = customCreditLine ?? "NASA / NOAA / USGS / JPL Public Domain Telemetry"

        let kpPart = sw.kpValue.map { String(format: "Kp %.1f (%@)", $0, sw.geomagneticScale) } ?? "Kp — (Offline)"
        let swPart = sw.solarWindSpeedValue.map { "Solar Wind \(Int($0)) km/s" } ?? "Solar Wind —"
        let headline = "SKY OBSERVATORY  ·  \(settings.mode.scaleBadge)  ·  \(city.en.uppercased())  (\(String(format: "%.2f°, %.2f°", city.lat, city.lon)))"
        let meta = "\(settings.mode.titleEn.uppercased())  ·  \(ts)  ·  \(kpPart)  ·  \(swPart)  ·  \(credit)"
        drawText(headline, at: CGPoint(x: 36 * scale, y: 50 * scale), size: 18 * scale, color: CGColor(red: 0.851, green: 0.722, blue: 0.510, alpha: 1.0), in: ctx)
        drawText(meta, at: CGPoint(x: 36 * scale, y: 24 * scale), size: 12 * scale, color: CGColor(red: 0.82, green: 0.85, blue: 0.90, alpha: 0.90), in: ctx)
    }

    /// Composites the crisp Retina vector clock onto an existing PNG (used by Classic 3D & NASA Photo Lock Screen snapshots).
    static func compositeClock(
        onto pngData: Data,
        options: SkyObservatoryClockRenderOptions,
        cityID: String,
        cityName: String,
        lonDeg: Double,
        language: AppLanguage
    ) -> Data? {
        guard options.enabled,
              let src = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return pngData
        }
        let w = cgImage.width
        let h = cgImage.height
        guard w >= 64, h >= 64 else { return pngData }
        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bi) else {
            return pngData
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelQuantization(false)
        ctx.setShouldSubpixelQuantizeFonts(false)

        drawCrispVectorClock(
            in: ctx,
            width: w,
            height: h,
            date: Date(),
            cityID: cityID,
            cityName: cityName,
            lonDeg: lonDeg,
            languageCode: language.rawValue,
            isKorean: language == .ko,
            options: options
        )
        guard let outImg = ctx.makeImage() else { return pngData }
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
            return pngData
        }
        CGImageDestinationAddImage(dest, outImg, nil)
        guard CGImageDestinationFinalize(dest) else { return pngData }
        return mutable as Data
    }

    static func drawCrispVectorClock(
        in ctx: CGContext,
        width: Int,
        height: Int,
        date: Date,
        cityID: String,
        cityName: String,
        lonDeg: Double,
        languageCode: String,
        isKorean: Bool,
        options: SkyObservatoryClockRenderOptions,
        depthTerrain: TerrainHorizonProfile? = nil,
        depthCamera: CameraState? = nil,
        depthFovDeg: Double = 68.0
    ) {
        let tz = Self.timeZone(forCityID: cityID, lonDeg: lonDeg)
        let tf = DateFormatter()
        tf.timeZone = tz
        tf.dateFormat = options.use24Hour
            ? (options.showSeconds ? "HH:mm:ss" : "HH:mm")
            : (options.showSeconds ? "h:mm:ss a" : "h:mm a")
        let timeStr = tf.string(from: date)

        let df = DateFormatter()
        df.timeZone = tz
        df.locale = Locale(identifier: languageCode)
        df.dateFormat = isKorean ? "M월 d일 EEEE" : "EEE, MMM d"
        let dateStr = "\(df.string(from: date))  ·  \(cityName)"

        // Aspect-neutral sizing based on min(height, width/1.45) so ultrawide monitors never stretch or oversize text
        let refH = min(CGFloat(height), CGFloat(width) / 1.45)
        let baseSize = max(28.0, refH * (options.style == .corner ? 0.085 : 0.165) * CGFloat(options.scale))
        let nsFont = options.makeNSFont(size: baseSize)
        let alpha = CGFloat(options.opacity)

        ctx.saveGState()

        // In Depth style with Horizon terrain, clip clock strictly ABOVE the full 5-band mountain silhouette
        // so mountain ridges cleanly occlude the lower edge of the numerals without altering terrain pixels!
        if options.style == .depth,
           let terrain = depthTerrain,
           let cam = depthCamera,
           terrain.bandsDeg.count == TerrainHorizonProfile.bandCount * TerrainHorizonProfile.azimuthBins {
            let aspect = Double(width) / Double(max(1, height))
            let camZoom = max(0.35, cam.zoom)
            let fovRad = min(105.0, max(42.0, depthFovDeg)) * EphemerisEngine.deg2rad
            let vHalf = min(1.15, max(0.14, fovRad * 0.5 / camZoom))
            let tanVHalf = tan(vHalf)
            let hHalf = min(2.65, vHalf * aspect)
            let camYaw = cam.yawDeg * EphemerisEngine.deg2rad
            let camPitch = cam.pitchDeg * EphemerisEngine.deg2rad
            let visibleBins = Int(ceil((2.0 * hHalf * EphemerisEngine.rad2deg) * 2.0))
            let steps = min(1440, max(visibleBins * 2, 240))

            let clipPath = CGMutablePath()
            clipPath.move(to: CGPoint(x: 0, y: CGFloat(height) + 4))
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let rayAz = camYaw + (u * 2.0 - 1.0) * hHalf
                var azDeg = (rayAz * EphemerisEngine.rad2deg).truncatingRemainder(dividingBy: 360.0)
                if azDeg < 0 { azDeg += 360.0 }
                let binF = azDeg * 2.0
                let i0 = Int(floor(binF)) % 720
                let i1 = (i0 + 1) % 720
                let frac = Float(binF - floor(binF))
                var maxRidge: Float = -5.0
                for b in 0..<TerrainHorizonProfile.bandCount {
                    let baseIdx = b * TerrainHorizonProfile.azimuthBins
                    let r = terrain.bandsDeg[baseIdx + i0] * (1.0 - frac) + terrain.bandsDeg[baseIdx + i1] * frac
                    if r > maxRidge { maxRidge = r }
                }
                let dAlt = Double(maxRidge) * EphemerisEngine.deg2rad - camPitch
                let ndcY = tan(max(-1.35, min(1.35, dAlt))) / tanVHalf
                // CGContext origin is bottom-left!
                let cgY = CGFloat(ndcY * 0.5 + 0.5) * CGFloat(height)
                clipPath.addLine(to: CGPoint(x: CGFloat(u) * CGFloat(width), y: cgY))
            }
            clipPath.addLine(to: CGPoint(x: CGFloat(width), y: CGFloat(height) + 4))
            clipPath.closeSubpath()
            ctx.addPath(clipPath)
            ctx.clip()
        }

        ctx.setShadow(offset: CGSize(width: 0, height: -refH * 0.004), blur: refH * 0.018, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48 * alpha))

        let timeAttrs: [CFString: Any] = [
            kCTFontAttributeName: nsFont as CTFont,
            kCTForegroundColorAttributeName: CGColor(red: 0.97, green: 0.96, blue: 0.93, alpha: alpha),
            kCTKernAttributeName: (baseSize * 0.02) as CFNumber,
        ]
        let timeLine = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, timeStr as CFString, timeAttrs as CFDictionary)!)
        let timeBounds = CTLineGetBoundsWithOptions(timeLine, .useOpticalBounds)

        let xPos: CGFloat
        let yPos: CGFloat
        switch options.style {
        case .depth:
            xPos = (CGFloat(width) - timeBounds.width) * 0.5
            yPos = CGFloat(height) * 0.24
        case .center:
            xPos = (CGFloat(width) - timeBounds.width) * 0.5
            yPos = (CGFloat(height) - timeBounds.height) * 0.52
        case .top:
            xPos = (CGFloat(width) - timeBounds.width) * 0.5
            yPos = CGFloat(height) * 0.72
        case .corner:
            xPos = CGFloat(width) - timeBounds.width - refH * 0.05
            yPos = refH * 0.06
        }

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: xPos, y: yPos)
        CTLineDraw(timeLine, ctx)

        if options.showDate {
            let eyeSize = max(14.0, baseSize * 0.145)
            let eyeFont = NSFont.systemFont(ofSize: eyeSize, weight: .medium)
            let eyeAttrs: [CFString: Any] = [
                kCTFontAttributeName: eyeFont as CTFont,
                kCTForegroundColorAttributeName: CGColor(red: 0.91, green: 0.82, blue: 0.65, alpha: alpha * 0.90),
                kCTKernAttributeName: (eyeSize * 0.12) as CFNumber,
            ]
            let eyeLine = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, dateStr as CFString, eyeAttrs as CFDictionary)!)
            let eyeBounds = CTLineGetBoundsWithOptions(eyeLine, .useOpticalBounds)
            let eyeX = (options.style == .corner)
                ? (CGFloat(width) - eyeBounds.width - refH * 0.05)
                : ((CGFloat(width) - eyeBounds.width) * 0.5)
            ctx.textPosition = CGPoint(x: eyeX, y: yPos + timeBounds.height + eyeSize * 0.65)
            CTLineDraw(eyeLine, ctx)
        }
        ctx.restoreGState()
    }

    private func drawText(_ text: String, at point: CGPoint, size: CGFloat, color: CGColor, in ctx: CGContext) {
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = point
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
