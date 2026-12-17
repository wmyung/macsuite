// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import simd

public enum PlanetID: String, CaseIterable, Codable, Sendable, Identifiable {
    case mercury, venus, mars, jupiter, saturn, uranus, neptune, pluto

    public var id: String { rawValue }

    public var nameEn: String {
        switch self {
        case .mercury: return "Mercury"
        case .venus: return "Venus"
        case .mars: return "Mars"
        case .jupiter: return "Jupiter"
        case .saturn: return "Saturn"
        case .uranus: return "Uranus"
        case .neptune: return "Neptune"
        case .pluto: return "Pluto"
        }
    }

    public var nameKo: String {
        switch self {
        case .mercury: return "수성"
        case .venus: return "금성"
        case .mars: return "화성"
        case .jupiter: return "목성"
        case .saturn: return "토성"
        case .uranus: return "천왕성"
        case .neptune: return "해왕성"
        case .pluto: return "명왕성"
        }
    }

    public var tintRGB: SIMD3<Float> {
        switch self {
        case .mercury: return SIMD3<Float>(0.78, 0.75, 0.72)
        case .venus:   return SIMD3<Float>(0.98, 0.92, 0.76)
        case .mars:    return SIMD3<Float>(0.93, 0.49, 0.34)
        case .jupiter: return SIMD3<Float>(0.92, 0.80, 0.65)
        case .saturn:  return SIMD3<Float>(0.93, 0.85, 0.64)
        case .uranus:  return SIMD3<Float>(0.64, 0.88, 0.92)
        case .neptune: return SIMD3<Float>(0.38, 0.58, 0.96)
        case .pluto:   return SIMD3<Float>(0.80, 0.72, 0.66)
        }
    }

    public var semiMajorAxisAU: Double {
        switch self {
        case .mercury: return 0.38709927
        case .venus:   return 0.72333566
        case .mars:    return 1.52371034
        case .jupiter: return 5.20288700
        case .saturn:  return 9.53667594
        case .uranus:  return 19.18916464
        case .neptune: return 30.06992276
        case .pluto:   return 39.48211675
        }
    }
}

public struct HorizontalCoord: Sendable, Hashable {
    public let altDeg: Double
    public let azDeg: Double    // 0 = North, 90 = East, 180 = South, 270 = West
}

public struct SunState: Sendable {
    public let raDeg: Double
    public let decDeg: Double
    public let distanceAU: Double
    public let eclipticLonDeg: Double
    public let horizontal: HorizontalCoord
    public let subsolarLatDeg: Double
    public let subsolarLonDeg: Double
}

public struct MoonState: Sendable {
    public let raDeg: Double
    public let decDeg: Double
    public let distanceKm: Double
    public let horizontal: HorizontalCoord
    public let illumination: Double     // 0...1
    public let phaseAngleDeg: Double    // 0 = full, 180 = new
    public let ageDays: Double          // 0...29.53
    public let phaseNameEn: String
    public let phaseNameKo: String
}

public struct PlanetState: Sendable, Identifiable {
    public let planet: PlanetID
    public let raDeg: Double
    public let decDeg: Double
    public let distanceAU: Double
    public let heliocentricAU: SIMD3<Double>
    public let magnitude: Double
    public let horizontal: HorizontalCoord

    public var id: PlanetID { planet }
}

public struct RiseTransitSet: Sendable {
    public let rise: Date?
    public let transit: Date?
    public let set: Date?
    public let maxAltitudeDeg: Double
    public let alwaysUp: Bool
    public let alwaysDown: Bool
}

public struct MeteorShower: Sendable, Identifiable {
    public let id: String
    public let nameEn: String
    public let nameKo: String
    public let peakMonth: Int
    public let peakDay: Int
    public let startDayOfYear: Int
    public let endDayOfYear: Int
    public let zhr: Int
    public let radiantRA: Double
    public let radiantDec: Double
    public let parentBody: String
}

/// Clean-room astronomical ephemeris engine implementing Jean Meeus (Astronomical Algorithms, 2nd ed.)
/// and JPL Standish (1800–2050 / 3000 BC–3000 AD) planetary mean elements.
public enum EphemerisEngine {
    public static let deg2rad = Double.pi / 180.0
    public static let rad2deg = 180.0 / Double.pi
    public static let j2000JD = 2451545.0

    public static func normDeg(_ angle: Double) -> Double {
        let r = angle.truncatingRemainder(dividingBy: 360.0)
        return r < 0 ? r + 360.0 : r
    }

    public static func julianDate(from date: Date) -> Double {
        date.timeIntervalSince1970 / 86400.0 + 2440587.5
    }

    public static func date(fromJulianDate jd: Double) -> Date {
        Date(timeIntervalSince1970: (jd - 2440587.5) * 86400.0)
    }

    /// Espenak & Meeus polynomial approximation of Delta-T (TT - UT) in seconds.
    public static func deltaTSeconds(jd: Double) -> Double {
        let year = 2000.0 + (jd - j2000JD) / 365.25
        if year >= 2005 && year <= 2050 {
            let t = year - 2000.0
            return 62.92 + 0.32217 * t + 0.005589 * t * t
        }
        let u = (year - 1820.0) / 100.0
        return -20.0 + 32.0 * u * u
    }

    public static func julianDateTT(from date: Date) -> Double {
        let jdUT = julianDate(from: date)
        return jdUT + deltaTSeconds(jd: jdUT) / 86400.0
    }

    /// Greenwich Mean Sidereal Time in degrees (Meeus Ch. 12, Eq. 12.4).
    public static func gmstDegrees(jdUT: Double) -> Double {
        let t = (jdUT - j2000JD) / 36525.0
        let theta = 280.46061837
            + 360.98564736629 * (jdUT - j2000JD)
            + 0.000387933 * t * t
            - (t * t * t) / 38710000.0
        return normDeg(theta)
    }

    public static func lstDegrees(jdUT: Double, lonDeg: Double) -> Double {
        normDeg(gmstDegrees(jdUT: jdUT) + lonDeg)
    }

    /// Mean obliquity of the ecliptic in radians (Meeus Ch. 22).
    public static func meanObliquityRad(jdTT: Double) -> Double {
        let t = (jdTT - j2000JD) / 36525.0
        let arcsec = 84381.448 - 46.8150 * t - 0.00059 * t * t + 0.001813 * t * t * t
        return (arcsec / 3600.0) * deg2rad
    }

    /// Equatorial J2000 unit vector from RA/Dec degrees.
    public static func equatorialUnitVector(raDeg: Double, decDeg: Double) -> SIMD3<Double> {
        let ra = raDeg * deg2rad
        let dec = decDeg * deg2rad
        let cd = cos(dec)
        return SIMD3<Double>(cd * cos(ra), cd * sin(ra), sin(dec))
    }

    /// J2000 -> Equator of date precession rotation matrix (Meeus Ch. 21, Lieske 1979).
    public static func precessionMatrix(jdTT: Double) -> simd_double3x3 {
        let t = (jdTT - j2000JD) / 36525.0
        let t2 = t * t
        let t3 = t2 * t
        let zeta = (2306.2181 * t + 0.30188 * t2 + 0.017998 * t3) / 3600.0 * deg2rad
        let z    = (2306.2181 * t + 1.09468 * t2 + 0.018203 * t3) / 3600.0 * deg2rad
        let theta = (2004.3109 * t - 0.42665 * t2 - 0.041833 * t3) / 3600.0 * deg2rad

        let cz = cos(z), sz = sin(z)
        let ct = cos(theta), st = sin(theta)
        let cze = cos(zeta), sze = sin(zeta)

        // Columns for simd_double3x3
        let col0 = SIMD3<Double>(
            cz * ct * cze - sz * sze,
            sz * ct * cze + cz * sze,
            st * cze
        )
        let col1 = SIMD3<Double>(
            -cz * ct * sze - sz * cze,
            -sz * ct * sze + cz * cze,
            -st * sze
        )
        let col2 = SIMD3<Double>(
            -cz * st,
            -sz * st,
            ct
        )
        return simd_double3x3(col0, col1, col2)
    }

    /// Sæmundsson atmospheric refraction correction (true altitude deg -> apparent altitude deg).
    public static func applyAtmosphericRefraction(trueAltDeg: Double) -> Double {
        guard trueAltDeg > -2.5 else { return trueAltDeg }
        let h = max(-1.0, trueAltDeg)
        let rArcmin = 1.02 / tan((h + 10.3 / (h + 5.11)) * deg2rad)
        return trueAltDeg + rArcmin / 60.0
    }

    public static func equatorialToHorizontal(
        raDeg: Double,
        decDeg: Double,
        jdUT: Double,
        latDeg: Double,
        lonDeg: Double,
        applyRefraction: Bool = true
    ) -> HorizontalCoord {
        let lst = lstDegrees(jdUT: jdUT, lonDeg: lonDeg)
        let ha = (lst - raDeg) * deg2rad
        let lat = latDeg * deg2rad
        let dec = decDeg * deg2rad

        let sinAlt = sin(dec) * sin(lat) + cos(dec) * cos(lat) * cos(ha)
        let trueAltDeg = asin(max(-1.0, min(1.0, sinAlt))) * rad2deg
        let altDeg = applyRefraction ? applyAtmosphericRefraction(trueAltDeg: trueAltDeg) : trueAltDeg

        let y = -sin(ha) * cos(dec)
        let x = sin(dec) * cos(lat) - cos(dec) * sin(lat) * cos(ha)
        let azDeg = normDeg(atan2(y, x) * rad2deg)
        return HorizontalCoord(altDeg: altDeg, azDeg: azDeg)
    }

    /// Convert equatorial J2000 vector to local ENU (East = +X, Up = +Y, North = -Z or standard right-handed).
    /// Here we use: +X = East, +Y = Up (Zenith), +Z = South (right-handed: East × Up = South).
    public static func horizontalUnitVector(altDeg: Double, azDeg: Double) -> SIMD3<Float> {
        let alt = altDeg * deg2rad
        let az = azDeg * deg2rad
        let ca = cos(alt)
        let east = ca * sin(az)
        let up = sin(alt)
        let south = -ca * cos(az)
        return SIMD3<Float>(Float(east), Float(up), Float(south))
    }

    /// Solar position (Meeus Ch. 25, ~0.01 deg accuracy).
    public static func sunPosition(date: Date, latDeg: Double, lonDeg: Double) -> SunState {
        let jdUT = julianDate(from: date)
        let jdTT = julianDateTT(from: date)
        let t = (jdTT - j2000JD) / 36525.0

        let l0 = normDeg(280.46646 + 36000.76983 * t + 0.0003032 * t * t)
        let m = normDeg(357.52911 + 35999.05029 * t - 0.0001537 * t * t)
        let mRad = m * deg2rad
        let e = 0.016708634 - 0.000042037 * t - 0.0000001267 * t * t

        let c = (1.914602 - 0.004817 * t - 0.000014 * t * t) * sin(mRad)
            + (0.019993 - 0.000101 * t) * sin(2.0 * mRad)
            + 0.000289 * sin(3.0 * mRad)

        let trueLon = l0 + c
        let trueAnom = (m + c) * deg2rad
        let distAU = (1.000001018 * (1.0 - e * e)) / (1.0 + e * cos(trueAnom))

        let omega = (125.04 - 1934.136 * t) * deg2rad
        let apparentLon = trueLon - 0.00569 - 0.00478 * sin(omega)
        let eps = meanObliquityRad(jdTT: jdTT) + 0.00256 * deg2rad * cos(omega)

        let lam = apparentLon * deg2rad
        let ra = normDeg(atan2(cos(eps) * sin(lam), cos(lam)) * rad2deg)
        let dec = asin(max(-1.0, min(1.0, sin(eps) * sin(lam)))) * rad2deg

        let horiz = equatorialToHorizontal(raDeg: ra, decDeg: dec, jdUT: jdUT, latDeg: latDeg, lonDeg: lonDeg)
        let gmst = gmstDegrees(jdUT: jdUT)
        var subLon = normDeg(ra - gmst)
        if subLon > 180.0 { subLon -= 360.0 }

        return SunState(
            raDeg: ra,
            decDeg: dec,
            distanceAU: distAU,
            eclipticLonDeg: normDeg(apparentLon),
            horizontal: horiz,
            subsolarLatDeg: dec,
            subsolarLonDeg: subLon
        )
    }

    /// Lunar position (Meeus Ch. 47 periodic series + WGS84 topocentric parallax + Ch. 48 phase).
    public static func moonPosition(date: Date, latDeg: Double, lonDeg: Double) -> MoonState {
        let jdUT = julianDate(from: date)
        let jdTT = julianDateTT(from: date)
        let t = (jdTT - j2000JD) / 36525.0
        let t2 = t * t
        let t3 = t2 * t
        let t4 = t3 * t

        let lPrime = normDeg(218.3164477 + 481267.88123421 * t - 0.0015786 * t2 + t3 / 538841.0 - t4 / 65194000.0)
        let d = normDeg(297.8501921 + 445267.1114034 * t - 0.0018819 * t2 + t3 / 545868.0 - t4 / 113065000.0)
        let m = normDeg(357.5291092 + 35999.0502909 * t - 0.0001536 * t2 + t3 / 24490000.0)
        let mPrime = normDeg(134.9633964 + 477198.8675055 * t + 0.0087414 * t2 + t3 / 69699.0 - t4 / 14712000.0)
        let f = normDeg(93.2720950 + 483202.0175233 * t - 0.0036539 * t2 - t3 / 3526000.0 + t4 / 863310000.0)
        let a1 = normDeg(119.75 + 131.849 * t) * deg2rad
        let a2 = normDeg(53.09 + 479264.290 * t) * deg2rad
        let a3 = normDeg(313.45 + 481266.484 * t) * deg2rad
        let e = 1.0 - 0.002516 * t - 0.0000074 * t2

        let dR = d * deg2rad, mR = m * deg2rad, mpR = mPrime * deg2rad, fR = f * deg2rad

        // Principal Meeus Table 47.A longitude (1e-6 deg) and distance (1e-3 km) terms
        let lonDistTerms: [(Double, Double, Double, Double, Double, Double)] = [
            (0, 0, 1, 0,  6288774, -20905355),
            (2, 0,-1, 0,  1274027,  -3699111),
            (2, 0, 0, 0,   658314,  -2955968),
            (0, 0, 2, 0,   213618,   -569925),
            (0, 1, 0, 0,  -185116,     48888),
            (0, 0, 0, 2,  -114332,     -3149),
            (2, 0,-2, 0,    58793,    246158),
            (2,-1,-1, 0,    57066,   -152138),
            (2, 0, 1, 0,    53322,   -170733),
            (2,-1, 0, 0,    45758,   -204586),
            (0, 1,-1, 0,   -40923,   -129620),
            (1, 0, 0, 0,   -34720,    108743),
            (0, 1, 1, 0,   -30383,    104755),
            (2, 0, 0,-2,    15327,     10321),
            (0, 0, 1, 2,   -12528,         0),
            (0, 0, 1,-2,    10980,     79661),
            (4, 0,-1, 0,    10675,    -34782),
            (0, 0, 3, 0,    10034,    -23210),
            (4, 0,-2, 0,     8548,    -21636),
            (2, 1,-1, 0,    -7888,     24208),
            (2, 1, 0, 0,    -6766,     30824),
            (1, 0,-1, 0,    -5163,     -8379),
            (1, 1, 0, 0,     4987,    -16675),
            (2,-1, 1, 0,     4036,    -12831),
            (2, 0, 2, 0,     3994,    -10445),
            (4, 0, 0, 0,     3861,    -11650),
            (2, 0,-3, 0,     3665,     14403),
            (0, 1,-2, 0,    -2689,     -7003),
            (2, 0,-1, 2,    -2602,         0),
            (2,-1,-2, 0,     2390,     10056),
        ]

        var sumL = 3958.0 * sin(a1) + 1962.0 * sin((lPrime - f) * deg2rad) + 318.0 * sin(a2)
        var sumR = 0.0
        for (cD, cM, cMp, cF, coeffL, coeffR) in lonDistTerms {
            let arg = cD * dR + cM * mR + cMp * mpR + cF * fR
            let eFactor = abs(cM) == 1 ? e : (abs(cM) == 2 ? e * e : 1.0)
            sumL += coeffL * eFactor * sin(arg)
            sumR += coeffR * eFactor * cos(arg)
        }

        // Principal Meeus Table 47.B latitude (1e-6 deg) terms
        let latTerms: [(Double, Double, Double, Double, Double)] = [
            (0, 0, 0, 1, 5128122),
            (0, 0, 1, 1,  280602),
            (0, 0, 1,-1,  277693),
            (2, 0, 0,-1,  173237),
            (2, 0,-1, 1,   55413),
            (2, 0,-1,-1,   46271),
            (2, 0, 0, 1,   32573),
            (0, 0, 2, 1,   17198),
            (2, 0, 1,-1,    9266),
            (0, 0, 2,-1,    8822),
            (2,-1, 0,-1,    8216),
            (2, 0,-2,-1,    4324),
            (2, 0, 1, 1,    4200),
            (2, 1, 0,-1,   -3359),
            (2,-1,-1, 1,    2463),
            (2,-1, 0, 1,    2211),
            (2,-1,-1,-1,    2065),
            (0, 1,-1,-1,   -1870),
        ]

        var sumB = -2235.0 * sin(lPrime * deg2rad) + 382.0 * sin(a3)
            + 175.0 * sin(a1 - fR) + 175.0 * sin(a1 + fR)
            + 127.0 * sin((lPrime - mPrime) * deg2rad) - 115.0 * sin((lPrime + mPrime) * deg2rad)
        for (cD, cM, cMp, cF, coeffB) in latTerms {
            let arg = cD * dR + cM * mR + cMp * mpR + cF * fR
            let eFactor = abs(cM) == 1 ? e : (abs(cM) == 2 ? e * e : 1.0)
            sumB += coeffB * eFactor * sin(arg)
        }

        let lamDeg = normDeg(lPrime + sumL / 1_000_000.0)
        let betaDeg = sumB / 1_000_000.0
        let distKm = 385000.56 + sumR / 1000.0

        let eps = meanObliquityRad(jdTT: jdTT)
        let lam = lamDeg * deg2rad
        let beta = betaDeg * deg2rad

        let geoRA = normDeg(atan2(sin(lam) * cos(eps) - tan(beta) * sin(eps), cos(lam)) * rad2deg)
        let geoDec = asin(max(-1.0, min(1.0, sin(beta) * cos(eps) + cos(beta) * sin(eps) * sin(lam)))) * rad2deg

        // Topocentric parallax correction (WGS84)
        let sinPi = 6378.137 / distKm
        let latRad = latDeg * deg2rad
        let u = atan(0.99664719 * tan(latRad))
        let rhoSinPhi = 0.99664719 * sin(u)
        let rhoCosPhi = cos(u)

        let lst = lstDegrees(jdUT: jdUT, lonDeg: lonDeg)
        let ha = (lst - geoRA) * deg2rad
        let decR = geoDec * deg2rad
        let dRA = atan2(-rhoCosPhi * sinPi * sin(ha), cos(decR) - rhoCosPhi * sinPi * cos(ha))
        let topoRA = normDeg(geoRA + dRA * rad2deg)
        let topoDec = atan2(
            (sin(decR) - rhoSinPhi * sinPi) * cos(dRA),
            cos(decR) - rhoCosPhi * sinPi * cos(ha)
        ) * rad2deg

        let horiz = equatorialToHorizontal(raDeg: topoRA, decDeg: topoDec, jdUT: jdUT, latDeg: latDeg, lonDeg: lonDeg)

        // Phase & illumination (Meeus Ch. 48)
        let sun = sunPosition(date: date, latDeg: latDeg, lonDeg: lonDeg)
        let cosPsi = sin(sun.decDeg * deg2rad) * sin(topoDec * deg2rad)
            + cos(sun.decDeg * deg2rad) * cos(topoDec * deg2rad) * cos((sun.raDeg - topoRA) * deg2rad)
        let psi = acos(max(-1.0, min(1.0, cosPsi)))
        let rSunKm = sun.distanceAU * 149_597_870.7
        let phaseAngleRad = atan2(rSunKm * sin(psi), distKm - rSunKm * cos(psi))
        let illumination = 0.5 * (1.0 + cos(phaseAngleRad))

        let elong = normDeg(lamDeg - sun.eclipticLonDeg)
        let ageDays = (elong / 360.0) * 29.530588853
        let (phaseEn, phaseKo) = moonPhaseName(elongDeg: elong)

        return MoonState(
            raDeg: topoRA,
            decDeg: topoDec,
            distanceKm: distKm,
            horizontal: horiz,
            illumination: max(0.0, min(1.0, illumination)),
            phaseAngleDeg: phaseAngleRad * rad2deg,
            ageDays: ageDays,
            phaseNameEn: phaseEn,
            phaseNameKo: phaseKo
        )
    }

    private static func moonPhaseName(elongDeg: Double) -> (String, String) {
        switch elongDeg {
        case 0..<11.25, 348.75...360: return ("New Moon", "삭 (그믐달)")
        case 11.25..<78.75:           return ("Waxing Crescent", "초승달")
        case 78.75..<101.25:          return ("First Quarter", "상현달")
        case 101.25..<168.75:         return ("Waxing Gibbous", "차오르는 달")
        case 168.75..<191.25:         return ("Full Moon", "보름달")
        case 191.25..<258.75:         return ("Waning Gibbous", "기우는 달")
        case 258.75..<281.25:         return ("Last Quarter", "하현달")
        default:                      return ("Waning Crescent", "그믐달")
        }
    }

    // JPL Standish orbital elements (1800–2050 AD) in AU & degrees/century
    private struct OrbitalElements {
        let a0, aRate: Double
        let e0, eRate: Double
        let i0, iRate: Double
        let l0, lRate: Double
        let wBar0, wBarRate: Double
        let om0, omRate: Double
        let b, c, s, f: Double // outer-planet empirical corrections
    }

    private static let earthElements = OrbitalElements(
        a0: 1.00000261, aRate: 0.00000562,
        e0: 0.01671123, eRate: -0.00004392,
        i0: -0.00001531, iRate: -0.01294668,
        l0: 100.46457166, lRate: 35999.37244981,
        wBar0: 102.93768193, wBarRate: 0.32327364,
        om0: 0.0, omRate: 0.0,
        b: 0, c: 0, s: 0, f: 0
    )

    private static let planetTable: [(PlanetID, OrbitalElements, Double)] = [
        (.mercury, OrbitalElements(a0: 0.38709927, aRate: 0.00000037, e0: 0.20563593, eRate: 0.00001906, i0: 7.00497902, iRate: -0.00594749, l0: 252.25032350, lRate: 149472.67411175, wBar0: 77.45779628, wBarRate: 0.16047689, om0: 48.33076593, omRate: -0.12534081, b: 0, c: 0, s: 0, f: 0), -0.60),
        (.venus,   OrbitalElements(a0: 0.72333566, aRate: 0.00000390, e0: 0.00677672, eRate: -0.00004107, i0: 3.39467605, iRate: -0.00078890, l0: 181.97909950, lRate: 58517.81538729, wBar0: 131.60246718, wBarRate: 0.00268329, om0: 76.67984255, omRate: -0.27769418, b: 0, c: 0, s: 0, f: 0), -4.40),
        (.mars,    OrbitalElements(a0: 1.52371034, aRate: 0.00001847, e0: 0.09339410, eRate: 0.00007882, i0: 1.84969142, iRate: -0.00813131, l0: -4.55343205, lRate: 19140.30268499, wBar0: -23.94362959, wBarRate: 0.44441088, om0: 49.55953891, omRate: -0.29257343, b: 0, c: 0, s: 0, f: 0), -1.52),
        (.jupiter, OrbitalElements(a0: 5.20288700, aRate: -0.00011607, e0: 0.04838624, eRate: -0.00013253, i0: 1.30439695, iRate: -0.00183714, l0: 34.39644051, lRate: 3034.74612775, wBar0: 14.72847983, wBarRate: 0.21252668, om0: 100.47390909, omRate: 0.20469106, b: -0.00012452, c: 0.06064060, s: -0.35635438, f: 38.35125000), -9.40),
        (.saturn,  OrbitalElements(a0: 9.53667594, aRate: -0.00125060, e0: 0.05386179, eRate: -0.00050991, i0: 2.48599187, iRate: 0.00193609, l0: 49.95424423, lRate: 1222.49362201, wBar0: 92.59887831, wBarRate: -0.41897216, om0: 113.66242448, omRate: -0.28867794, b: 0.00025899, c: -0.13434469, s: 0.87320147, f: 38.35125000), -8.88),
        (.uranus,  OrbitalElements(a0: 19.18916464, aRate: -0.00196176, e0: 0.04725744, eRate: -0.00004397, i0: 0.77263783, iRate: -0.00242939, l0: 313.23810451, lRate: 428.48202785, wBar0: 170.95427630, wBarRate: 0.40805281, om0: 74.01692503, omRate: 0.04240589, b: 0.00058331, c: -0.97731848, s: 0.17689245, f: 7.67025000), -7.19),
        (.neptune, OrbitalElements(a0: 30.06992276, aRate: 0.00026291, e0: 0.00859048, eRate: 0.00005105, i0: 1.77004347, iRate: 0.00035372, l0: -55.12002969, lRate: 218.45945325, wBar0: 44.96476227, wBarRate: -0.32241464, om0: 131.78422574, omRate: -0.00508664, b: -0.00041348, c: 0.68346318, s: -0.10162547, f: 7.67025000), -6.87),
        (.pluto,   OrbitalElements(a0: 39.48211675, aRate: -0.00031596, e0: 0.24882730, eRate: 0.00005170, i0: 17.14001206, iRate: 0.00004818, l0: 238.92903833, lRate: 145.20780515, wBar0: 224.06891629, wBarRate: -0.04062942, om0: 110.30393684, omRate: -0.01183482, b: -0.01262724, c: 0, s: 0, f: 0), -1.00),
    ]

    private static func heliocentricEcliptic(_ el: OrbitalElements, jdTT: Double) -> SIMD3<Double> {
        let t = (jdTT - j2000JD) / 36525.0
        let a = el.a0 + el.aRate * t
        let e = el.e0 + el.eRate * t
        let i = (el.i0 + el.iRate * t) * deg2rad
        let l = el.l0 + el.lRate * t
        let wBar = el.wBar0 + el.wBarRate * t
        let om = (el.om0 + el.omRate * t) * deg2rad
        let w = (wBar - (el.om0 + el.omRate * t)) * deg2rad

        var mDeg = l - wBar + el.b * t * t
        if el.f != 0 {
            let ft = el.f * t * deg2rad
            mDeg += el.c * cos(ft) + el.s * sin(ft)
        }
        mDeg = normDeg(mDeg)
        if mDeg > 180.0 { mDeg -= 360.0 }
        let mRad = mDeg * deg2rad

        // Solve Kepler's equation E - e*sin(E) = M via Newton-Raphson
        var bigE = mRad + e * sin(mRad)
        for _ in 0..<7 {
            let delta = (bigE - e * sin(bigE) - mRad) / (1.0 - e * cos(bigE))
            bigE -= delta
            if abs(delta) < 1e-11 { break }
        }

        let xPrime = a * (cos(bigE) - e)
        let yPrime = a * sqrt(max(0.0, 1.0 - e * e)) * sin(bigE)

        let cw = cos(w), sw = sin(w)
        let co = cos(om), so = sin(om)
        let ci = cos(i), si = sin(i)

        let x = (cw * co - sw * so * ci) * xPrime + (-sw * co - cw * so * ci) * yPrime
        let y = (cw * so + sw * co * ci) * xPrime + (-sw * so + cw * co * ci) * yPrime
        let z = (sw * si) * xPrime + (cw * si) * yPrime
        return SIMD3<Double>(x, y, z)
    }

    public static func earthHeliocentricAU(date: Date) -> SIMD3<Double> {
        heliocentricEcliptic(earthElements, jdTT: julianDateTT(from: date))
    }

    public static func planetPositions(date: Date, latDeg: Double, lonDeg: Double) -> [PlanetState] {
        let jdUT = julianDate(from: date)
        let jdTT = julianDateTT(from: date)
        let earth = heliocentricEcliptic(earthElements, jdTT: jdTT)
        let eps = meanObliquityRad(jdTT: jdTT)
        let ce = cos(eps), se = sin(eps)

        return planetTable.map { (planet, el, hMag) in
            // 1-step light-time correction
            var p = heliocentricEcliptic(el, jdTT: jdTT)
            let approxDist = simd_length(p - earth)
            p = heliocentricEcliptic(el, jdTT: jdTT - approxDist * 0.0057755183)

            let rel = p - earth
            let distAU = simd_length(rel)
            let rSun = simd_length(p)

            // Ecliptic J2000 -> Equatorial
            let xEq = rel.x
            let yEq = ce * rel.y - se * rel.z
            let zEq = se * rel.y + ce * rel.z

            let ra = normDeg(atan2(yEq, xEq) * rad2deg)
            let dec = asin(max(-1.0, min(1.0, zEq / max(1e-9, distAU)))) * rad2deg
            let horiz = equatorialToHorizontal(raDeg: ra, decDeg: dec, jdUT: jdUT, latDeg: latDeg, lonDeg: lonDeg)

            // Phase angle & apparent magnitude approximation
            let cosPhase = simd_dot(p, rel) / max(1e-9, rSun * distAU)
            let phaseDeg = acos(max(-1.0, min(1.0, cosPhase))) * rad2deg
            let phaseTerm: Double
            switch planet {
            case .mercury: phaseTerm = 0.038 * phaseDeg
            case .venus:   phaseTerm = 0.0009 * phaseDeg + 2.39e-4 * phaseDeg * phaseDeg
            case .mars:    phaseTerm = 0.016 * phaseDeg
            case .jupiter: phaseTerm = 0.005 * phaseDeg
            case .saturn:  phaseTerm = 0.044 * phaseDeg - 0.55 // nominal ring boost
            default:       phaseTerm = 0.002 * phaseDeg
            }
            let mag = hMag + 5.0 * log10(max(1e-6, rSun * distAU)) + phaseTerm

            return PlanetState(
                planet: planet,
                raDeg: ra,
                decDeg: dec,
                distanceAU: distAU,
                heliocentricAU: p,
                magnitude: mag,
                horizontal: horiz
            )
        }
    }

    /// Compute rise, transit, and set times around a given date (24h window centered on local date).
    public static func riseTransitSet(
        raDeg: Double,
        decDeg: Double,
        date: Date,
        latDeg: Double,
        lonDeg: Double,
        horizonDeg: Double = -0.5667
    ) -> RiseTransitSet {
        let start = date.addingTimeInterval(-12 * 3600)
        let steps = 72 // 20-minute increments over 24h
        let stepSec: TimeInterval = 1200

        func altAt(_ t: Date) -> Double {
            equatorialToHorizontal(
                raDeg: raDeg, decDeg: decDeg,
                jdUT: julianDate(from: t),
                latDeg: latDeg, lonDeg: lonDeg,
                applyRefraction: false
            ).altDeg - horizonDeg
        }

        var rise: Date?
        var set: Date?
        var maxAlt = -90.0
        var transit: Date?
        var anyUp = false
        var anyDown = false

        var prevT = start
        var prevA = altAt(prevT)
        if prevA >= 0 { anyUp = true } else { anyDown = true }
        maxAlt = prevA + horizonDeg
        transit = prevT

        for i in 1...steps {
            let t = start.addingTimeInterval(Double(i) * stepSec)
            let a = altAt(t)
            if a >= 0 { anyUp = true } else { anyDown = true }
            if a + horizonDeg > maxAlt {
                maxAlt = a + horizonDeg
                transit = t
            }
            if prevA < 0 && a >= 0 && rise == nil {
                rise = bisectCrossing(t0: prevT, t1: t, fn: altAt)
            } else if prevA >= 0 && a < 0 && set == nil {
                set = bisectCrossing(t0: prevT, t1: t, fn: altAt)
            }
            prevT = t
            prevA = a
        }

        return RiseTransitSet(
            rise: rise,
            transit: transit,
            set: set,
            maxAltitudeDeg: maxAlt,
            alwaysUp: anyUp && !anyDown,
            alwaysDown: anyDown && !anyUp
        )
    }

    private static func bisectCrossing(t0: Date, t1: Date, fn: (Date) -> Double) -> Date {
        var lo = t0
        var hi = t1
        let fLo = fn(lo)
        for _ in 0..<14 {
            let mid = Date(timeIntervalSince1970: 0.5 * (lo.timeIntervalSince1970 + hi.timeIntervalSince1970))
            let fMid = fn(mid)
            if (fLo < 0 && fMid < 0) || (fLo >= 0 && fMid >= 0) {
                lo = mid
            } else {
                hi = mid
            }
        }
        return Date(timeIntervalSince1970: 0.5 * (lo.timeIntervalSince1970 + hi.timeIntervalSince1970))
    }

    public static let majorMeteorShowers: [MeteorShower] = [
        MeteorShower(id: "QUA", nameEn: "Quadrantids", nameKo: "사분의자리 유성우", peakMonth: 1, peakDay: 3, startDayOfYear: 1, endDayOfYear: 12, zhr: 120, radiantRA: 230, radiantDec: 49, parentBody: "2003 EH1"),
        MeteorShower(id: "LYR", nameEn: "Lyrids", nameKo: "거문고자리 유성우", peakMonth: 4, peakDay: 22, startDayOfYear: 105, endDayOfYear: 118, zhr: 18, radiantRA: 271, radiantDec: 34, parentBody: "C/1861 G1 Thatcher"),
        MeteorShower(id: "ETA", nameEn: "Eta Aquariids", nameKo: "물병자리 에타 유성우", peakMonth: 5, peakDay: 6, startDayOfYear: 110, endDayOfYear: 148, zhr: 50, radiantRA: 338, radiantDec: -1, parentBody: "1P/Halley"),
        MeteorShower(id: "SDA", nameEn: "Southern Delta Aquariids", nameKo: "남쪽 물병자리 델타 유성우", peakMonth: 7, peakDay: 30, startDayOfYear: 193, endDayOfYear: 235, zhr: 25, radiantRA: 340, radiantDec: -16, parentBody: "96P/Machholz"),
        MeteorShower(id: "PER", nameEn: "Perseids", nameKo: "페르세우스자리 유성우", peakMonth: 8, peakDay: 12, startDayOfYear: 198, endDayOfYear: 236, zhr: 100, radiantRA: 48, radiantDec: 58, parentBody: "109P/Swift-Tuttle"),
        MeteorShower(id: "ORI", nameEn: "Orionids", nameKo: "오리온자리 유성우", peakMonth: 10, peakDay: 21, startDayOfYear: 275, endDayOfYear: 311, zhr: 20, radiantRA: 95, radiantDec: 16, parentBody: "1P/Halley"),
        MeteorShower(id: "LEO", nameEn: "Leonids", nameKo: "사자자리 유성우", peakMonth: 11, peakDay: 17, startDayOfYear: 310, endDayOfYear: 334, zhr: 15, radiantRA: 152, radiantDec: 22, parentBody: "55P/Tempel-Tuttle"),
        MeteorShower(id: "GEM", nameEn: "Geminids", nameKo: "쌍둥이자리 유성우", peakMonth: 12, peakDay: 14, startDayOfYear: 338, endDayOfYear: 354, zhr: 150, radiantRA: 112, radiantDec: 33, parentBody: "3200 Phaethon"),
        MeteorShower(id: "URS", nameEn: "Ursids", nameKo: "작은곰자리 유성우", peakMonth: 12, peakDay: 22, startDayOfYear: 351, endDayOfYear: 360, zhr: 10, radiantRA: 217, radiantDec: 76, parentBody: "8P/Tuttle"),
    ]

    public static func activeMeteorShowers(on date: Date) -> [MeteorShower] {
        let cal = Calendar(identifier: .gregorian)
        let doy = cal.ordinality(of: .day, in: .year, for: date) ?? 1
        return majorMeteorShowers.filter { doy >= $0.startDayOfYear && doy <= $0.endDayOfYear }
    }
}
