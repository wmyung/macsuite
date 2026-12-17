// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import simd

public struct ISSStateVector: Sendable {
    public let timestamp: Date
    public let positionKm: SIMD3<Double>   // J2000 EME2000 km
    public let velocityKmS: SIMD3<Double>  // J2000 km/s
}

public struct ISSLivePosition: Sendable {
    public let timestamp: Date
    public let latitudeDeg: Double
    public let longitudeDeg: Double
    public let altitudeKm: Double
    public let speedKmS: Double
    public let horizontalFromObserver: HorizontalCoord
    public let isOfficialNASAOEM: Bool
}

public struct ISSPassPrediction: Sendable, Identifiable {
    public let id: String
    public let startTime: Date
    public let maxElevationTime: Date
    public let endTime: Date
    public let maxElevationDeg: Double
    public let peakAzimuthDeg: Double
}

/// Parses NASA's official public-domain ISS J2000 Orbit Ephemeris Message (ISS.OEM_J2K_EPH.txt)
/// and propagates real-time ISS position via Cubic Hermite interpolation without third-party APIs.
public enum ISSOrbitPropagator {
    public static let officialNASAOEMURL = URL(
        string: "https://nasa-public-data.s3.amazonaws.com/iss-coords/current/ISS_OEM/ISS.OEM_J2K_EPH.txt"
    )!

    /// Parse NASA CCSDS OEM J2000 state vectors.
    public static func parseOEM(_ text: String) -> [ISSStateVector] {
        var vectors: [ISSStateVector] = []
        vectors.reserveCapacity(4096)

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        // NASA OEM timestamps omit trailing 'Z' (UTC is specified in TIME_SYSTEM = UTC)
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.count >= 40, line.first?.isNumber == true else { continue }
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 7 else { continue }
            var tsStr = String(parts[0])
            if !tsStr.hasSuffix("Z") { tsStr.append("Z") }
            guard let date = isoWithFrac.date(from: tsStr) ?? isoPlain.date(from: tsStr),
                  let x = Double(parts[1]),
                  let y = Double(parts[2]),
                  let z = Double(parts[3]),
                  let vx = Double(parts[4]),
                  let vy = Double(parts[5]),
                  let vz = Double(parts[6]) else {
                continue
            }
            vectors.append(ISSStateVector(
                timestamp: date,
                positionKm: SIMD3<Double>(x, y, z),
                velocityKmS: SIMD3<Double>(vx, vy, vz)
            ))
        }
        return vectors.sorted { $0.timestamp < $1.timestamp }
    }

    /// Propagate ISS position at `date` using Hermite interpolation over NASA OEM vectors (or realistic fallback orbit).
    public static func position(
        at date: Date,
        vectors: [ISSStateVector],
        observerLatDeg: Double,
        observerLonDeg: Double
    ) -> ISSLivePosition {
        if let interpolated = interpolateHermite(at: date, vectors: vectors) {
            return convertJ2000ToLive(
                posKm: interpolated.pos,
                velKmS: interpolated.vel,
                at: date,
                observerLatDeg: observerLatDeg,
                observerLonDeg: observerLonDeg,
                official: true
            )
        }
        return fallbackPosition(at: date, observerLatDeg: observerLatDeg, observerLonDeg: observerLonDeg)
    }

    private static func interpolateHermite(at date: Date, vectors: [ISSStateVector]) -> (pos: SIMD3<Double>, vel: SIMD3<Double>)? {
        guard vectors.count >= 2 else { return nil }
        let t = date.timeIntervalSince1970
        let tFirst = vectors.first!.timestamp.timeIntervalSince1970
        let tLast = vectors.last!.timestamp.timeIntervalSince1970
        guard t >= tFirst && t <= tLast else { return nil }

        // Binary search bracketing interval
        var lo = 0
        var hi = vectors.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if vectors[mid].timestamp.timeIntervalSince1970 <= t {
                lo = mid
            } else {
                hi = mid
            }
        }
        let a = vectors[lo]
        let b = vectors[hi]
        let dt = b.timestamp.timeIntervalSince(a.timestamp)
        guard dt > 0 && dt <= 1800 else { return nil }
        let u = (t - a.timestamp.timeIntervalSince1970) / dt
        let u2 = u * u
        let u3 = u2 * u

        let h00 = 2 * u3 - 3 * u2 + 1
        let h10 = u3 - 2 * u2 + u
        let h01 = -2 * u3 + 3 * u2
        let h11 = u3 - u2

        let pos = h00 * a.positionKm + (h10 * dt) * a.velocityKmS + h01 * b.positionKm + (h11 * dt) * b.velocityKmS
        let vel = (1.0 - u) * a.velocityKmS + u * b.velocityKmS
        return (pos, vel)
    }

    private static func convertJ2000ToLive(
        posKm: SIMD3<Double>,
        velKmS: SIMD3<Double>,
        at date: Date,
        observerLatDeg: Double,
        observerLonDeg: Double,
        official: Bool
    ) -> ISSLivePosition {
        let jdUT = EphemerisEngine.julianDate(from: date)
        let gmstRad = EphemerisEngine.gmstDegrees(jdUT: jdUT) * EphemerisEngine.deg2rad
        let cg = cos(gmstRad), sg = sin(gmstRad)

        // ECI -> ECEF rotation about Z by GMST
        let ecef = SIMD3<Double>(
            cg * posKm.x + sg * posKm.y,
            -sg * posKm.x + cg * posKm.y,
            posKm.z
        )

        let rXY = sqrt(ecef.x * ecef.x + ecef.y * ecef.y)
        let rTotal = simd_length(ecef)
        let latRad = atan2(ecef.z, rXY)
        let lonRad = atan2(ecef.y, ecef.x)
        let altKm = rTotal - 6371.0088

        // Observer ECEF
        let obsLat = observerLatDeg * EphemerisEngine.deg2rad
        let obsLon = observerLonDeg * EphemerisEngine.deg2rad
        let re = 6371.0088
        let obsECEF = SIMD3<Double>(
            re * cos(obsLat) * cos(obsLon),
            re * cos(obsLat) * sin(obsLon),
            re * sin(obsLat)
        )
        let diff = ecef - obsECEF
        let east = -sin(obsLon) * diff.x + cos(obsLon) * diff.y
        let north = -sin(obsLat) * cos(obsLon) * diff.x - sin(obsLat) * sin(obsLon) * diff.y + cos(obsLat) * diff.z
        let up = cos(obsLat) * cos(obsLon) * diff.x + cos(obsLat) * sin(obsLon) * diff.y + sin(obsLat) * diff.z

        let horizDist = sqrt(east * east + north * north)
        let altDeg = atan2(up, horizDist) * EphemerisEngine.rad2deg
        let azDeg = EphemerisEngine.normDeg(atan2(east, north) * EphemerisEngine.rad2deg)

        return ISSLivePosition(
            timestamp: date,
            latitudeDeg: latRad * EphemerisEngine.rad2deg,
            longitudeDeg: lonRad * EphemerisEngine.rad2deg,
            altitudeKm: altKm,
            speedKmS: simd_length(velKmS),
            horizontalFromObserver: HorizontalCoord(altDeg: altDeg, azDeg: azDeg),
            isOfficialNASAOEM: official
        )
    }

    /// Deterministic offline fallback orbital model (51.64 deg inclination, 92.9 min period, 420 km altitude).
    private static func fallbackPosition(at date: Date, observerLatDeg: Double, observerLonDeg: Double) -> ISSLivePosition {
        let t = date.timeIntervalSince1970
        let period = 5574.0 // 92.9 min
        let inc = 51.64 * EphemerisEngine.deg2rad
        let r = 6791.0 // km
        let meanAnom = (2.0 * Double.pi / period) * t
        // Nodal precession ~ -5 deg/day
        let raan = (-5.0 * EphemerisEngine.deg2rad / 86400.0) * t
        let xOrb = r * cos(meanAnom)
        let yOrb = r * sin(meanAnom)
        let pos = SIMD3<Double>(
            cos(raan) * xOrb - sin(raan) * cos(inc) * yOrb,
            sin(raan) * xOrb + cos(raan) * cos(inc) * yOrb,
            sin(inc) * yOrb
        )
        let vMag = 7.66
        let vel = SIMD3<Double>(-sin(meanAnom) * vMag, cos(meanAnom) * vMag, 0)
        return convertJ2000ToLive(posKm: pos, velKmS: vel, at: date, observerLatDeg: observerLatDeg, observerLonDeg: observerLonDeg, official: false)
    }

    /// Predict the next overhead ISS passes (elevation >= 12 deg) over the next 24 hours.
    public static func upcomingPasses(
        from startDate: Date,
        vectors: [ISSStateVector],
        observerLatDeg: Double,
        observerLonDeg: Double,
        horizonHours: Int = 24,
        minPeakDeg: Double = 12.0
    ) -> [ISSPassPrediction] {
        var passes: [ISSPassPrediction] = []
        let stepSec: TimeInterval = 45
        let totalSteps = Int(Double(horizonHours) * 3600.0 / stepSec)

        var inPass = false
        var passStart = startDate
        var peakAlt = -90.0
        var peakTime = startDate
        var peakAz = 0.0

        for i in 0...totalSteps {
            let t = startDate.addingTimeInterval(Double(i) * stepSec)
            let st = position(at: t, vectors: vectors, observerLatDeg: observerLatDeg, observerLonDeg: observerLonDeg)
            let alt = st.horizontalFromObserver.altDeg
            if alt >= 5.0 {
                if !inPass {
                    inPass = true
                    passStart = t
                    peakAlt = alt
                    peakTime = t
                    peakAz = st.horizontalFromObserver.azDeg
                } else if alt > peakAlt {
                    peakAlt = alt
                    peakTime = t
                    peakAz = st.horizontalFromObserver.azDeg
                }
            } else if inPass {
                inPass = false
                if peakAlt >= minPeakDeg {
                    passes.append(ISSPassPrediction(
                        id: "\(Int(passStart.timeIntervalSince1970))",
                        startTime: passStart,
                        maxElevationTime: peakTime,
                        endTime: t,
                        maxElevationDeg: peakAlt,
                        peakAzimuthDeg: peakAz
                    ))
                    if passes.count >= 4 { break }
                }
            }
        }
        return passes
    }
}
