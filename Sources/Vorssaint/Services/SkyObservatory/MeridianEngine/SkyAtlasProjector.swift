// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation
import simd

public enum AtlasLabelKind: Sendable {
    case sun
    case moon
    case planet
    case brightStar
    case secondaryStar
    case constellation
    case asterism
    case dso
    case iss
    case fireball
    case earthquake
    case earthEvent
}

public struct AtlasProjectedLabel: Identifiable, Sendable {
    public let id: String
    public let kind: AtlasLabelKind
    public let title: String
    public let subtitle: String?
    public let badge: String?           // e.g. "M31", "M42", "ISS", "M5.4"
    public let screenPoint: CGPoint     // Top-left origin, in points
    public let dotRGB: SIMD3<Float>?
    public let priority: Int            // Higher wins collision culling
    public let raDeg: Double?
    public let decDeg: Double?
}

/// Projects stars, 88 constellations, asterisms, Messier/NGC DSOs, Sun, Moon, Planets,
/// live ISS, live USGS Earthquakes, NASA EONET natural events, and JPL Fireballs into
/// collision-free Observatory Atlas labels across EVERY view mode (with Earth ray-sphere occlusion,
/// Depth-Clock exclusion, Orrery body clearance, and HUD exclusion zone protection).
public enum SkyAtlasProjector {
    public static func projectLabels(
        size: CGSize,
        settings: MeridianSettings.Snapshot,
        camera: CameraState,
        city: CityEntry,
        date: Date,
        terrain: TerrainHorizonProfile?,
        liveBundle: LiveCosmosBundle,
        issPosition: ISSLivePosition,
        hudExclusionRect: CGRect? = nil
    ) -> [AtlasProjectedLabel] {
        guard size.width >= 120, size.height >= 100 else { return [] }
        let mode = settings.mode
        if mode == .liveSun || mode == .deepSpaceGallery || mode == .particleChamber {
            return []
        }

        let jdUT = EphemerisEngine.julianDate(from: date)
        let latRad = city.lat * EphemerisEngine.deg2rad
        let lstRad = EphemerisEngine.lstDegrees(jdUT: jdUT, lonDeg: city.lon) * EphemerisEngine.deg2rad
        let gmstRad = EphemerisEngine.gmstDegrees(jdUT: jdUT) * EphemerisEngine.deg2rad
        let ko = settings.preferKorean

        let aspect = Double(size.width / max(1.0, size.height))
        let fovRad = min(105.0, max(42.0, settings.horizonFovDeg)) * EphemerisEngine.deg2rad
        let yawRad = camera.yawDeg * EphemerisEngine.deg2rad
        let pitchRad = camera.pitchDeg * EphemerisEngine.deg2rad
        let zoom = max(0.45, camera.zoom)
        let portraitScale = (aspect < 1.0) ? (1.0 / max(0.55, aspect)) : 1.0

        var extraExclusions: [CGRect] = []
        if let hud = hudExclusionRect {
            extraExclusions.append(hud.insetBy(dx: -12, dy: -12))
        }
        // Keep labels clear of the aspect-neutral Retina Clock zone when enabled
        if mode == .horizon && settings.showDepthClock {
            let refH = min(size.height, size.width / 1.45)
            let clkW = min(size.width * 0.65, refH * 0.72)
            let clkH = refH * 0.28
            extraExclusions.append(CGRect(
                x: (size.width - clkW) * 0.5,
                y: size.height * 0.52,
                width: clkW,
                height: clkH
            ))
        }

        func projectEq(_ raDeg: Double, _ decDeg: Double, checkTerrain: Bool = true) -> CGPoint? {
            let eq = EphemerisEngine.equatorialUnitVector(raDeg: raDeg, decDeg: decDeg)
            if mode == .horizon {
                let h = eqToHoriz(eq, latRad: latRad, lstRad: lstRad)
                let altRad = asin(max(-1.0, min(1.0, h.y)))
                let altDeg = altRad * EphemerisEngine.rad2deg
                if checkTerrain && settings.terrainStyle != .none {
                    let azDeg = EphemerisEngine.normDeg(atan2(h.x, -h.z) * EphemerisEngine.rad2deg)
                    let floorDeg = Double(terrain?.maxElevationDeg(atAzimuthDeg: azDeg) ?? 0.0)
                    if altDeg < floorDeg + 0.4 { return nil }
                } else if altDeg < -1.0 {
                    return nil
                }
                let vHalf = min(1.15, max(0.14, fovRad * 0.5 / zoom))
                let tanVHalf = tan(vHalf)
                let hHalf = min(2.65, vHalf * aspect)
                let az = atan2(h.x, -h.z)
                let dAz = atan2(sin(az - yawRad), cos(az - yawRad))
                let dAlt = altRad - pitchRad
                guard abs(dAlt) < 1.35, abs(dAz) < hHalf * 1.02 else { return nil }
                let nx = dAz / hHalf
                let ny = tan(dAlt) / tanVHalf
                return ndcToScreen(nx: nx, ny: ny, size: size)
            } else if mode == .livingEarth || mode == .celestialSphere {
                let isSphere = (mode == .celestialSphere)
                let camDist = (isSphere ? 4.05 : 2.75) * portraitScale / zoom
                let pClamped = max(-1.42, min(1.42, pitchRad))
                let camPos = camDist * SIMD3<Double>(cos(pClamped) * cos(yawRad), sin(pClamped), cos(pClamped) * sin(yawRad))
                let fwd = simd_normalize(-camPos)
                let right = simd_normalize(simd_cross(fwd, SIMD3<Double>(0, 1, 0)))
                let up = simd_normalize(simd_cross(right, fwd))

                let cg = cos(gmstRad), sg = sin(gmstRad)
                let ex =  cg * eq.x + sg * eq.y
                let ey = -sg * eq.x + cg * eq.y
                let dir = simd_normalize(SIMD3<Double>(ex, eq.z, -ey))

                let z = simd_dot(dir, fwd)
                guard z > 0.12 else { return nil }
                let b = simd_dot(camPos, dir)
                let c = simd_dot(camPos, camPos) - 1.09 * 1.09
                if (b * b - c) > 0 && (-b > 0) { return nil } // Occluded by Earth + atmosphere

                let tanHalf = tan(0.55)
                let nx = simd_dot(dir, right) / (z * aspect * tanHalf)
                let ny = simd_dot(dir, up) / (z * tanHalf)
                return ndcToScreen(nx: nx, ny: ny, size: size)
            } else if mode == .retroTerminal {
                let h = eqToHoriz(eq, latRad: latRad, lstRad: lstRad)
                guard h.y > 0.03 else { return nil }
                let crtScale = max(0.55, min(1.0, aspect))
                let r = (1.0 - h.y) * 0.90 * crtScale
                let len = max(1e-6, sqrt(h.x * h.x + h.z * h.z))
                let nx = (h.x / len) * r / aspect
                let ny = (-h.z / len) * r
                return ndcToScreen(nx: nx, ny: ny, size: size)
            }
            return nil
        }

        var candidates: [AtlasProjectedLabel] = []

        // Solar System Orrery: heliocentric AU distances + planet-radius clearance so ZERO labels collide with Sun/Saturn/Venus!
        if mode == .solarSystem {
            let dist = 16.0 * portraitScale / max(0.35, zoom)
            let pClamped = max(0.14, min(1.48, pitchRad))
            let camPos = dist * SIMD3<Double>(cos(pClamped) * cos(yawRad), sin(pClamped), cos(pClamped) * sin(yawRad))
            let fwd = simd_normalize(-camPos)
            let right = simd_normalize(simd_cross(fwd, SIMD3<Double>(0, 1, 0)))
            let up = simd_normalize(simd_cross(right, fwd))

            func project3D(_ p: SIMD3<Double>) -> (pt: CGPoint, z: Double)? {
                let d = p - camPos
                let z = simd_dot(d, fwd)
                guard z > 0.5 else { return nil }
                let nx = simd_dot(d, right) / (z * aspect * 0.55)
                let ny = simd_dot(d, up) / (z * 0.55)
                guard let pt = ndcToScreen(nx: nx, ny: ny, size: size) else { return nil }
                return (pt, z)
            }

            func screenRadiusPx(worldRadius: Double, depthZ: Double) -> CGFloat {
                CGFloat((worldRadius / (depthZ * 0.55)) * Double(size.height) * 0.5)
            }

            if let sunProj = project3D(.zero) {
                let sunR = screenRadiusPx(worldRadius: 0.68, depthZ: sunProj.z)
                // Reserve Sun disc exclusion box so Mercury/Venus NEVER overlap the Sun!
                extraExclusions.append(CGRect(x: sunProj.pt.x - sunR, y: sunProj.pt.y - sunR, width: sunR * 2, height: sunR * 2))
                candidates.append(AtlasProjectedLabel(
                    id: "orrery-sun", kind: .sun,
                    title: MeridianL10n.t(.sun, lang: settings.language),
                    subtitle: "G2V · 1.00 M☉",
                    badge: nil, screenPoint: CGPoint(x: sunProj.pt.x - 16, y: sunProj.pt.y + sunR + 18),
                    dotRGB: SIMD3<Float>(1.0, 0.85, 0.45), priority: 100, raDeg: nil, decDeg: nil
                ))
            }

            let earthH = EphemerisEngine.earthHeliocentricAU(date: date)
            let earthScaled = scaledHeliocentric(earthH, radius: 2.75)
            if let eProj = project3D(earthScaled) {
                let eR = screenRadiusPx(worldRadius: 0.27, depthZ: eProj.z)
                let earthTitle: String
                switch settings.language.resolved {
                case .ko: earthTitle = "지구"
                case .ja, .zhHans, .zhHant: earthTitle = "地球"
                case .es: earthTitle = "Tierra"
                case .fr: earthTitle = "Terre"
                case .de: earthTitle = "Erde"
                case .ptBR, .it: earthTitle = "Terra"
                default: earthTitle = "Earth"
                }
                candidates.append(AtlasProjectedLabel(
                    id: "orrery-earth", kind: .planet,
                    title: earthTitle,
                    subtitle: String(format: "%.2f AU (☉)", simd_length(earthH)),
                    badge: nil, screenPoint: CGPoint(x: eProj.pt.x + eR + 10, y: eProj.pt.y - 6),
                    dotRGB: SIMD3<Float>(0.36, 0.72, 1.0), priority: 98, raDeg: nil, decDeg: nil
                ))
            }

            let orreryRadii: [Double] = [1.65, 2.25, 3.40, 5.10, 6.90, 9.20, 11.40, 13.20]
            let worldSizes:  [Double] = [0.16, 0.25, 0.22, 0.58, 1.15, 0.35, 0.33, 0.14] // Saturn uses ring radius!
            let planets = EphemerisEngine.planetPositions(date: date, latDeg: city.lat, lonDeg: city.lon)
            for (idx, p) in planets.enumerated() where idx < orreryRadii.count {
                let pos = scaledHeliocentric(p.heliocentricAU, radius: orreryRadii[idx])
                if let proj = project3D(pos) {
                    let rPx = screenRadiusPx(worldRadius: worldSizes[idx], depthZ: proj.z)
                    let helioAU = simd_length(p.heliocentricAU)
                    // Offset labels radially away from Sun center so inner planets fan out cleanly
                    let sunCenter = project3D(.zero)?.pt ?? CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let dx = proj.pt.x - sunCenter.x
                    let dy = proj.pt.y - sunCenter.y
                    let labelPt: CGPoint
                    if dx < -15 {
                        // Left side of Sun -> shift cleanly left/above so text never crosses the Sun!
                        labelPt = CGPoint(x: proj.pt.x - rPx - 96, y: proj.pt.y - (dy < 0 ? 18 : -4))
                    } else if idx == 4 { // Saturn with wide rings -> place neatly outside the outer A-ring
                        labelPt = CGPoint(x: proj.pt.x + rPx * 1.02, y: proj.pt.y + rPx * 0.34)
                    } else if idx == 1 { // Venus -> slight downward offset to avoid colliding with Mars/Earth
                        labelPt = CGPoint(x: proj.pt.x - 108, y: proj.pt.y - 16)
                    } else {
                        labelPt = CGPoint(x: proj.pt.x + rPx + 10, y: proj.pt.y - 8)
                    }
                    candidates.append(AtlasProjectedLabel(
                        id: "orrery-\(p.planet.rawValue)", kind: .planet,
                        title: MeridianL10n.planetName(p.planet, lang: settings.language),
                        subtitle: String(format: "%.2f AU · mag %.1f", helioAU, p.magnitude),
                        badge: nil, screenPoint: labelPt,
                        dotRGB: p.planet.tintRGB, priority: 95 - idx, raDeg: p.raDeg, decDeg: p.decDeg
                    ))
                }
            }

            // Highlight closest live JPL Near-Earth Asteroid near Earth's orbit
            if let cad = liveBundle.closeApproaches.first {
                let neoPos = earthScaled + SIMD3<Double>(0.55, 0.34, -0.45)
                if let proj = project3D(neoPos) {
                    candidates.append(AtlasProjectedLabel(
                        id: "orrery-neo-\(cad.designation)", kind: .fireball,
                        title: cad.designation,
                        subtitle: String(format: "%.1f LD · %.1f km/s", cad.lunarDistances, cad.velocityKmS),
                        badge: "NEO", screenPoint: proj.pt,
                        dotRGB: SIMD3<Float>(0.95, 0.45, 0.42), priority: 86, raDeg: nil, decDeg: nil
                    ))
                }
            }
            return cullCollisions(candidates, size: size, density: max(1.0, settings.labelDensity), exclusions: extraExclusions)
        }

        // Earth Surface Markers (ISS + Live USGS Earthquakes + NASA EONET Volcanoes/Storms + JPL Fireballs)
        if (mode == .livingEarth || mode == .celestialSphere) && settings.earthSatellite == .composite3D {
            let isSphere = (mode == .celestialSphere)
            let camDist = (isSphere ? 4.05 : 2.75) * portraitScale / zoom
            let pClamped = max(-1.42, min(1.42, pitchRad))
            let camPos = camDist * SIMD3<Double>(cos(pClamped) * cos(yawRad), sin(pClamped), cos(pClamped) * sin(yawRad))
            let fwd = simd_normalize(-camPos)
            let right = simd_normalize(simd_cross(fwd, SIMD3<Double>(0, 1, 0)))
            let up = simd_normalize(simd_cross(right, fwd))
            let tanHalf = tan(0.55)

            func projectEarthPoint(latDeg: Double, lonDeg: Double, r: Double = 1.03) -> CGPoint? {
                let la = latDeg * EphemerisEngine.deg2rad
                let lo = lonDeg * EphemerisEngine.deg2rad
                let pos = r * SIMD3<Double>(cos(la) * cos(lo), sin(la), -cos(la) * sin(lo))
                guard simd_dot(simd_normalize(pos), simd_normalize(camPos)) > 0.16 else { return nil }
                let d = pos - camPos
                let z = simd_dot(d, fwd)
                guard z > 0.1 else { return nil }
                let nx = simd_dot(d, right) / (z * aspect * tanHalf)
                let ny = simd_dot(d, up) / (z * tanHalf)
                return ndcToScreen(nx: nx, ny: ny, size: size)
            }

            if settings.showISSTrack,
               let pt = projectEarthPoint(latDeg: issPosition.latitudeDeg, lonDeg: issPosition.longitudeDeg, r: 1.05) {
                candidates.append(AtlasProjectedLabel(
                    id: "earth-iss", kind: .iss,
                    title: MeridianL10n.t(.issName, lang: settings.language),
                    subtitle: String(format: "%.0f km · %.2f km/s", issPosition.altitudeKm, issPosition.speedKmS),
                    badge: "ISS", screenPoint: pt,
                    dotRGB: SIMD3<Float>(0.45, 0.94, 1.0), priority: 100, raDeg: nil, decDeg: nil
                ))
            }

            if settings.showEarthEvents {
                for eq in liveBundle.earthquakes.prefix(4) {
                    if let pt = projectEarthPoint(latDeg: eq.latDeg, lonDeg: eq.lonDeg, r: 1.02) {
                        let shortPlace = eq.place.count > 26 ? String(eq.place.prefix(25)) + "…" : eq.place
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-eq-\(eq.id)", kind: .earthquake,
                            title: shortPlace,
                            subtitle: String(format: "USGS · %.0f km", eq.depthKm),
                            badge: String(format: "M%.1f", eq.magnitude), screenPoint: pt,
                            dotRGB: SIMD3<Float>(1.0, 0.60, 0.26), priority: 93, raDeg: nil, decDeg: nil
                        ))
                    }
                }
                for d in liveBundle.globalTelemetry.disasters.prefix(4) {
                    if let pt = projectEarthPoint(latDeg: d.latDeg, lonDeg: d.lonDeg, r: 1.02) {
                        let shortTitle = d.title.count > 24 ? String(d.title.prefix(23)) + "…" : d.title
                        let kindLabel = settings.preferKorean ? d.kind.labelKo : d.kind.labelEn
                        let col: SIMD3<Float> = d.alertLevel.lowercased() == "red"
                            ? SIMD3<Float>(1.0, 0.25, 0.30)
                            : SIMD3<Float>(1.0, 0.62, 0.22)
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-gdacs-\(d.id)", kind: .earthEvent,
                            title: shortTitle,
                            subtitle: "GDACS · \(kindLabel)",
                            badge: d.alertLevel.uppercased(), screenPoint: pt,
                            dotRGB: col, priority: d.alertLevel.lowercased() == "red" ? 94 : 88, raDeg: nil, decDeg: nil
                        ))
                    }
                }
                for ev in liveBundle.naturalEvents.prefix(3) {
                    if let pt = projectEarthPoint(latDeg: ev.latDeg, lonDeg: ev.lonDeg, r: 1.02) {
                        let shortTitle = ev.title.count > 26 ? String(ev.title.prefix(25)) + "…" : ev.title
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-eonet-\(ev.id)", kind: .earthEvent,
                            title: shortTitle,
                            subtitle: "NASA EONET · \(ev.categoryTitle)",
                            badge: ev.categoryID == "severeStorms" ? "STORM" : "EARTH", screenPoint: pt,
                            dotRGB: SIMD3<Float>(0.96, 0.42, 0.48), priority: 86, raDeg: nil, decDeg: nil
                        ))
                    }
                }
            }

            if settings.showEarthConflicts {
                for conflict in liveBundle.globalTelemetry.conflicts.prefix(4) {
                    if let pt = projectEarthPoint(latDeg: conflict.latDeg, lonDeg: conflict.lonDeg, r: 1.025) {
                        let title = settings.preferKorean ? conflict.regionKo : conflict.regionEn
                        let shortHead = conflict.headline.count > 28 ? String(conflict.headline.prefix(27)) + "…" : conflict.headline
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-conflict-\(conflict.id)", kind: .earthEvent,
                            title: title,
                            subtitle: shortHead,
                            badge: settings.preferKorean ? "분쟁" : "CONFLICT", screenPoint: pt,
                            dotRGB: SIMD3<Float>(1.0, 0.22, 0.28), priority: 95, raDeg: nil, decDeg: nil
                        ))
                    }
                }
            }

            if settings.showEarthFlights {
                for mil in liveBundle.globalTelemetry.militaryFlights.prefix(3) {
                    if let pt = projectEarthPoint(latDeg: mil.latDeg, lonDeg: mil.lonDeg, r: 1.03) {
                        let altStr = mil.altitudeFt.map { "FL\($0 / 100)" } ?? "ADS-B"
                        let spdStr = mil.speedKt.map { "\($0) kt" } ?? ""
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-mil-\(mil.id)", kind: .iss,
                            title: mil.callsign,
                            subtitle: spdStr.isEmpty ? altStr : "\(altStr) · \(spdStr)",
                            badge: "MIL", screenPoint: pt,
                            dotRGB: SIMD3<Float>(1.0, 0.82, 0.28), priority: 84, raDeg: nil, decDeg: nil
                        ))
                    }
                }
                for flt in liveBundle.globalTelemetry.flights.prefix(4) {
                    if let pt = projectEarthPoint(latDeg: flt.latDeg, lonDeg: flt.lonDeg, r: 1.028) {
                        let altStr = flt.altitudeFt.map { "FL\($0 / 100)" } ?? "ADS-B"
                        let spdStr = flt.speedKt.map { "\($0) kt" } ?? ""
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-flt-\(flt.id)", kind: .iss,
                            title: flt.callsign,
                            subtitle: spdStr.isEmpty ? altStr : "\(altStr) · \(spdStr)",
                            badge: "✈", screenPoint: pt,
                            dotRGB: SIMD3<Float>(0.38, 0.90, 1.0), priority: 81, raDeg: nil, decDeg: nil
                        ))
                    }
                }
            }

            if settings.showEarthShips {
                for ship in liveBundle.globalTelemetry.vessels.prefix(4) {
                    if let pt = projectEarthPoint(latDeg: ship.latDeg, lonDeg: ship.lonDeg, r: 1.02) {
                        let sub: String
                        if let spd = ship.speedKt {
                            sub = String(format: "AIS · %.1f kt", spd)
                        } else {
                            sub = settings.preferKorean ? "주요 해상 항로" : "Maritime Corridor"
                        }
                        candidates.append(AtlasProjectedLabel(
                            id: "earth-ship-\(ship.id)", kind: .earthEvent,
                            title: ship.name,
                            subtitle: sub,
                            badge: "⚓", screenPoint: pt,
                            dotRGB: SIMD3<Float>(0.22, 0.95, 0.74), priority: 78, raDeg: nil, decDeg: nil
                        ))
                    }
                }
            }

            for fb in liveBundle.fireballs.prefix(2) {
                if let pt = projectEarthPoint(latDeg: fb.latDeg, lonDeg: fb.lonDeg, r: 1.02) {
                    candidates.append(AtlasProjectedLabel(
                        id: "earth-fb-\(fb.id)", kind: .fireball,
                        title: MeridianL10n.t(.fireball, lang: settings.language),
                        subtitle: String(format: "%.2f kt · %@", fb.energyKt, String(fb.date.prefix(10))),
                        badge: "JPL", screenPoint: pt,
                        dotRGB: SIMD3<Float>(0.95, 0.52, 0.38), priority: 74, raDeg: nil, decDeg: nil
                    ))
                }
            }
        }

        // Solar System bodies (Sun, Moon, Planets)
        if settings.showPlanetLabels {
            let sun = EphemerisEngine.sunPosition(date: date, latDeg: city.lat, lonDeg: city.lon)
            if let pt = projectEq(sun.raDeg, sun.decDeg) {
                candidates.append(AtlasProjectedLabel(
                    id: "body-sun", kind: .sun,
                    title: MeridianL10n.t(.sun, lang: settings.language),
                    subtitle: String(format: "Alt %.0f° · %.3f AU", sun.horizontal.altDeg, sun.distanceAU),
                    badge: nil, screenPoint: pt,
                    dotRGB: SIMD3<Float>(1.0, 0.85, 0.45), priority: 99, raDeg: sun.raDeg, decDeg: sun.decDeg
                ))
            }

            let moon = EphemerisEngine.moonPosition(date: date, latDeg: city.lat, lonDeg: city.lon)
            if let pt = projectEq(moon.raDeg, moon.decDeg) {
                let pct = Int((moon.illumination * 100.0).rounded())
                candidates.append(AtlasProjectedLabel(
                    id: "body-moon", kind: .moon,
                    title: "\(MeridianL10n.t(.moon, lang: settings.language)) · \(ko ? moon.phaseNameKo : moon.phaseNameEn)",
                    subtitle: ko ? "조도 \(pct)% · \(Int(moon.distanceKm)) km" : "\(pct)% lit · \(Int(moon.distanceKm)) km",
                    badge: nil, screenPoint: pt,
                    dotRGB: SIMD3<Float>(0.98, 0.96, 0.85), priority: 98, raDeg: moon.raDeg, decDeg: moon.decDeg
                ))
            }

            for p in EphemerisEngine.planetPositions(date: date, latDeg: city.lat, lonDeg: city.lon) {
                if let pt = projectEq(p.raDeg, p.decDeg) {
                    let magStr = String(format: "%+.1f", p.magnitude)
                    candidates.append(AtlasProjectedLabel(
                        id: "body-\(p.planet.rawValue)", kind: .planet,
                        title: MeridianL10n.planetName(p.planet, lang: settings.language),
                        subtitle: ko ? "\(magStr)등 · \(String(format: "%.2f", p.distanceAU)) AU" : "mag \(magStr) · \(String(format: "%.2f", p.distanceAU)) AU",
                        badge: nil, screenPoint: pt,
                        dotRGB: p.planet.tintRGB, priority: p.magnitude < 1.5 ? 95 : 84, raDeg: p.raDeg, decDeg: p.decDeg
                    ))
                }
            }
        }

        // Rich Star Labels (IAU named + bright stars with B-V spectral color dot)
        if settings.showStarLabels {
            for s in CatalogRepository.shared.stars where s.mag <= 3.35 && (s.en != nil || s.bayer != nil) {
                guard let pt = projectEq(s.ra, s.dec) else { continue }
                let isMajor = s.mag <= 1.65
                let title = ko ? s.displayNameKo : s.displayNameEn
                let lyText: String
                if let ly = s.ly, ly > 0 {
                    lyText = ko ? "\(Int(ly.rounded()))광년" : "\(Int(ly.rounded())) ly"
                } else {
                    lyText = ""
                }
                let magStr = String(format: "%.1f", s.mag)
                let sub: String
                if isMajor {
                    sub = [s.bayerCode, ko ? "\(magStr)등" : "mag \(magStr)", lyText]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                } else {
                    sub = ko ? "\(magStr)등" : "mag \(magStr)"
                }
                let prio = isMajor ? Int(92 - s.mag * 3) : Int(64 - s.mag * 4)
                candidates.append(AtlasProjectedLabel(
                    id: "star-\(s.hip)",
                    kind: isMajor ? .brightStar : .secondaryStar,
                    title: title,
                    subtitle: sub,
                    badge: nil,
                    screenPoint: pt,
                    dotRGB: s.spectralRGB,
                    priority: prio,
                    raDeg: s.ra,
                    decDeg: s.dec
                ))
            }
        }

        // 88 Constellation Labels
        if settings.showConstellationLabels {
            for c in CatalogRepository.shared.constellations {
                guard let pt = projectEq(c.ra, c.dec) else { continue }
                let title = ko ? "\(c.ko)  \(c.en)" : c.en
                candidates.append(AtlasProjectedLabel(
                    id: "con-\(c.id)",
                    kind: .constellation,
                    title: title,
                    subtitle: nil,
                    badge: nil,
                    screenPoint: pt,
                    dotRGB: nil,
                    priority: c.edges.count >= 5 ? 74 : 58,
                    raDeg: c.ra,
                    decDeg: c.dec
                ))
            }
        }

        // Deep-Sky Objects
        if settings.showDSOLabels {
            for d in CatalogRepository.shared.dsos where d.mag <= 8.5 {
                guard let pt = projectEq(d.ra, d.dec) else { continue }
                let title = "\(d.glyph) \(ko ? d.ko : d.en)"
                let distStr: String?
                if let ly = d.ly, ly > 0 {
                    if ly >= 1_000_000 {
                        distStr = ko ? String(format: "%.1fM광년", ly / 1_000_000.0) : String(format: "%.1f Mly", ly / 1_000_000.0)
                    } else {
                        distStr = ko ? "\(Int(ly))광년" : "\(Int(ly)) ly"
                    }
                } else {
                    distStr = nil
                }
                candidates.append(AtlasProjectedLabel(
                    id: "dso-\(d.id)",
                    kind: .dso,
                    title: title,
                    subtitle: distStr,
                    badge: d.id,
                    screenPoint: pt,
                    dotRGB: nil,
                    priority: d.mag < 5.5 ? 78 : 54,
                    raDeg: d.ra,
                    decDeg: d.dec
                ))
            }
        }

        return cullCollisions(candidates, size: size, density: settings.labelDensity, exclusions: extraExclusions)
    }

    private static func cullCollisions(
        _ candidates: [AtlasProjectedLabel],
        size: CGSize,
        density: Double,
        exclusions: [CGRect]
    ) -> [AtlasProjectedLabel] {
        let sorted = candidates.sorted { $0.priority > $1.priority }
        let areaFactor = Double(size.width * size.height) / (1440.0 * 900.0)
        let maxLabels = max(14, min(95, Int(52.0 * sqrt(max(0.25, areaFactor)) * max(0.35, density))))

        var placed: [CGRect] = exclusions
        var accepted: [AtlasProjectedLabel] = []
        accepted.reserveCapacity(maxLabels)

        let margin: CGFloat = 24
        for item in sorted {
            if accepted.count >= maxLabels { break }
            let pt = item.screenPoint
            if pt.x < margin || pt.x > size.width - margin || pt.y < margin || pt.y > size.height - margin {
                continue
            }
            let charW: CGFloat = item.kind == .constellation ? 6.8 : 7.4
            let w = min(230, max(76, CGFloat(item.title.count) * charW + (item.badge != nil ? 48 : 18)))
            let h: CGFloat = item.subtitle != nil ? 32 : 18
            let box = CGRect(x: pt.x - 6, y: pt.y - h * 0.5, width: w + 12, height: h + 8)

            if placed.contains(where: { $0.intersects(box) }) {
                continue
            }
            placed.append(box)
            accepted.append(item)
        }
        return accepted
    }

    private static func eqToHoriz(_ eq: SIMD3<Double>, latRad: Double, lstRad: Double) -> SIMD3<Double> {
        let cl = cos(lstRad), sl = sin(lstRad)
        let cosHA = cl * eq.x + sl * eq.y
        let sinHA = sl * eq.x - cl * eq.y
        let sp = sin(latRad), cp = cos(latRad)
        return SIMD3<Double>(
            -sinHA,
            eq.z * sp + cosHA * cp,
            -eq.z * cp + cosHA * sp
        )
    }

    private static func horizonBasis(yawRad: Double, pitchRad: Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
        let cp = cos(pitchRad), sp = sin(pitchRad)
        let fwd = simd_normalize(SIMD3<Double>(cp * sin(yawRad), sp, -cp * cos(yawRad)))
        let right = simd_normalize(simd_cross(fwd, SIMD3<Double>(0, 1, 0)))
        let up = simd_normalize(simd_cross(right, fwd))
        return (fwd, right, up)
    }

    private static func ndcToScreen(nx: Double, ny: Double, size: CGSize) -> CGPoint? {
        guard nx >= -0.98 && nx <= 0.98 && ny >= -0.98 && ny <= 0.98 else { return nil }
        let x = (nx * 0.5 + 0.5) * Double(size.width)
        let y = (0.5 - ny * 0.5) * Double(size.height)
        return CGPoint(x: x, y: y)
    }

    public static func scaledHeliocentric(_ helioAU: SIMD3<Double>, radius: Double) -> SIMD3<Double> {
        let flat = SIMD2<Double>(helioAU.x, helioAU.y)
        let len = max(1e-6, simd_length(flat))
        let angle = atan2(helioAU.y, helioAU.x)
        let incY = (helioAU.z / len) * radius * 0.35
        return SIMD3<Double>(cos(angle) * radius, incY, -sin(angle) * radius)
    }
}
