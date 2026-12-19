// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Runtime-compiled Metal Shading Language (MSL) source for Meridian Sky v2.0.
/// All shared structs strictly use 16-byte aligned `float4` lanes so Swift and Metal memory layouts
/// match bit-for-bit across Apple Silicon and Intel GPUs with zero padding ambiguity.
public enum MeridianMetalShaders {
    public static let source: String = #"""
#include <metal_stdlib>
using namespace metal;

struct FrameUniforms {
    float4 viewportTimeMode;     // xy=viewportSize, z=time, w=mode (0..7)
    float4 camParams;            // x=yawRad, y=pitchRad, z=zoom, w=fovRad
    float4 geoTime;              // x=latRad, y=lonRad, z=lstRad, w=gmstRad
    float4 sunHorizAndAlt;       // xyz=sunHorizDir, w=sunAltDeg
    float4 moonHorizAndIllum;    // xyz=moonHorizDir, w=moonIllum
    float4 sunEqAndKp;           // xyz=sunEqDir, w=kpIndex
    float4 flagsA;               // x=lightPollution, y=showMilkyWay, z=showAurora, w=showTerrain
    float4 flagsB;               // x=redNightVision, y=twinkleStrength, z=hasLiveTexture, w=hasAuroraTex
    float4 mediaParams;          // x=kenBurnsPhase, y=imageAspect, z=solarWindSpeed, w=earthIsLiveSat
    float4 issAndFlag;           // xyz=issECEFUnit, w=showISS
    float4 mediaCropParams;      // x=maskInner, y=maskOuter, z=yShift, w=timelapseBlend
    float4 particleParams;       // x=protonFlux, y=electronFlux, z=flarePower, w=starBrightness
    float4 flagsC;               // x=showLiveClouds, y=showEarthEvents, z=meteorActivity, w=hasCloudTex
    float4 earthFX;              // x=showAtmosphere, y=sensorMode (0=natural,1=NVG,2=FLIR,3=noir), z=markerCount (0..64), w=reserved
    float4 planetPos[9];         // mode 3: orrery pos (Mercury..Pluto); mode 1/2: legacy fallback beacons
    float4 planetColors[9];      // mode 3: rgb=color, a=radius; mode 1/2: legacy fallback colors
};

struct EarthMarkerGPU {
    float4 posAndIntensity;      // xyz=ECEF unit vector, w=intensity (0.2..1.5)
    float4 colorAndKind;         // rgb=color, a=kind (1=quake, 2=disaster, 3=flight, 4=vessel, 5=conflict)
};

struct StarVertexIn {
    float4 eqPosAndMag;          // xyz=J2000 unit vector, w=mag
    float4 rgbAndPhase;          // rgb=spectral tint, w=twinkle seed
};

struct LineVertexIn {
    float4 eqPosSelf;            // xyz=this endpoint J2000 unit vector
    float4 eqPosOther;           // xyz=other endpoint J2000 unit vector (for strict ghost-line rejection)
    float4 color;
};

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

struct StarOut {
    float4 position [[position]];
    float  pointSize [[point_size]];
    float3 color;
    float  alpha;
    float  spike;
    float  retroMode;
};

struct LineOut {
    float4 position [[position]];
    float4 color;
};

// ---------------- Math & Noise Helpers ----------------

static inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static inline float hash31(float3 p) {
    p = fract(p * float3(443.897, 441.423, 437.195));
    p += dot(p, p.yzx + 19.19);
    return fract((p.x + p.y) * p.z);
}

static inline float noise2(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(hash21(i + float2(0.0, 0.0)), hash21(i + float2(1.0, 0.0)), u.x),
        mix(hash21(i + float2(0.0, 1.0)), hash21(i + float2(1.0, 1.0)), u.x),
        u.y
    );
}

static inline float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    float2x2 rot = float2x2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 5; i++) {
        v += a * noise2(p);
        p = rot * p * 2.03 + float2(17.1, 31.7);
        a *= 0.5;
    }
    return v;
}

static inline float ridgedFbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    float2x2 rot = float2x2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 4; i++) {
        float n = 1.0 - abs(noise2(p) * 2.0 - 1.0);
        v += a * n * n;
        p = rot * p * 2.15 + float2(11.3, 23.9);
        a *= 0.5;
    }
    return v;
}

// Equatorial J2000 unit vector -> Local Horizontal ENU (+X East, +Y Up, +Z South)
static inline float3 eqToHoriz(float3 eq, float latRad, float lstRad) {
    float cl = cos(lstRad), sl = sin(lstRad);
    float cosHA_cd = cl * eq.x + sl * eq.y;
    float sinHA_cd = sl * eq.x - cl * eq.y;
    float sinDec = eq.z;
    float sp = sin(latRad), cp = cos(latRad);
    float up    = sinDec * sp + cosHA_cd * cp;
    float east  = -sinHA_cd;
    float south = -sinDec * cp + cosHA_cd * sp;
    return float3(east, up, south);
}

static inline float3 horizToEq(float3 h, float latRad, float lstRad) {
    float sp = sin(latRad), cp = cos(latRad);
    float sinDec   = h.y * sp - h.z * cp;
    float cosHA_cd = h.y * cp + h.z * sp;
    float sinHA_cd = -h.x;
    float cl = cos(lstRad), sl = sin(lstRad);
    float ex = cl * cosHA_cd + sl * sinHA_cd;
    float ey = sl * cosHA_cd - cl * sinHA_cd;
    return normalize(float3(ex, ey, sinDec));
}

// Equatorial J2000 -> Galactic (l, b) radians
static inline float2 eqToGalactic(float3 eq) {
    float3 gx = float3(-0.05487556, -0.87343709, -0.48383502);
    float3 gy = float3( 0.49410943, -0.44482963,  0.74698224);
    float3 gz = float3(-0.86766615, -0.19807637,  0.45598378);
    float3 g = float3(dot(gx, eq), dot(gy, eq), dot(gz, eq));
    float b = asin(clamp(g.z, -1.0, 1.0));
    float l = atan2(g.y, g.x);
    return float2(l, b);
}

// Photographic-Grade 100% Procedural Galactic Milky Way + Unresolved Micro-Stars + Iconic Deep-Sky Nebulae
// (Zero Gaia CC-BY-NC/SA dependency; crisp dark dust filaments + sparkling star clouds)
static inline float3 proceduralMilkyWay(float3 eqDir) {
    float2 lb = eqToGalactic(eqDir);
    float l = lb.x;
    float b = lb.y;

    float coreBand  = exp(-pow(b / 0.14, 2.0));
    float outerBand = exp(-pow(b / 0.36, 2.0));
    float bulge     = exp(-pow(l / 0.58, 2.0)) * exp(-pow(b / 0.22, 2.0));

    // Domain-warped fine Galactic coordinates (avoids low-res blurry cloud blobs)
    float2 gp = float2(l * 3.8, b * 11.0);
    float2 warp = float2(fbm(gp * 0.7 + float2(1.4, -2.1)), fbm(gp * 0.7 + float2(6.2, 3.7)));
    float starCloud = fbm(gp * 1.45 + warp * 1.6);
    float fineFil   = ridgedFbm(gp * 2.8 - warp * 1.2);

    // Sharp Great Rift dark dust absorption along the Galactic equator (Cygnus -> Aquila -> Sagittarius)
    float riftCenter = 0.018 * sin(l * 2.4 + 0.5) - 0.012 * cos(l * 4.1);
    float riftEnv    = exp(-pow((b - riftCenter) / 0.052, 2.0)) * smoothstep(-2.4, 1.8, -abs(l - 0.35) + 1.9);
    float dustVeins  = smoothstep(0.32, 0.74, ridgedFbm(gp * 2.2 + warp * 1.35));
    float dustTrans  = 1.0 - 0.84 * riftEnv * dustVeins;

    // Subtle cool-indigo spiral arms transitioning to warm champagne-silver Galactic core (never muddy brown)
    float3 armCol  = float3(0.42, 0.58, 0.86);
    float3 coreCol = float3(0.86, 0.80, 0.72);
    float density  = (coreBand * (0.28 + 0.72 * starCloud * fineFil) + outerBand * 0.12 + bulge * 0.62) * dustTrans;
    float3 col     = mix(armCol, coreCol, clamp(bulge * 1.15 + 0.18 * starCloud, 0.0, 1.0)) * density * 0.24;

    // 2-layer crisp CIRCULAR pinpoint unresolved micro-starfield concentrated along the Galactic plane (zero square voxels!)
    float3 p1 = eqDir * 240.0;
    float3 c1 = floor(p1);
    float3 f1 = fract(p1) - 0.5;
    float s1 = hash31(c1);
    float jitter1 = (s1 - 0.5) * 0.35;
    float d1 = length(f1 - float3(jitter1, fract(s1 * 17.3) * 0.35 - 0.175, fract(s1 * 41.7) * 0.35 - 0.175));
    float pt1 = exp(-d1 * d1 * 48.0);
    float micro1 = smoothstep(0.955, 0.998, s1) * pt1 * (0.20 + 0.80 * outerBand * dustTrans);

    float3 p2 = eqDir * 440.0;
    float3 c2 = floor(p2);
    float3 f2 = fract(p2) - 0.5;
    float s2 = hash31(c2);
    float d2 = length(f2);
    float pt2 = exp(-d2 * d2 * 44.0);
    float micro2 = smoothstep(0.935, 0.996, s2) * pt2 * (0.12 + 0.88 * coreBand * dustTrans);

    float3 microTint1 = mix(float3(0.75, 0.86, 1.0), float3(1.0, 0.92, 0.78), fract(s1 * 37.3));
    float3 microTint2 = mix(float3(0.70, 0.84, 1.0), float3(1.0, 0.88, 0.70), fract(s2 * 53.7));
    col += microTint1 * micro1 * 0.90 + microTint2 * micro2 * 0.55;

    // Iconic Deep-Sky Glow Halos at exact J2000 coordinates (so M42, M31, Pleiades truly glow in the sky!)
    // M42 Orion Nebula (RA 83.82 deg, Dec -5.39 deg)
    float3 m42Dir = float3(0.1072, 0.9898, -0.0939);
    float m42Ang = acos(clamp(dot(eqDir, m42Dir), -1.0, 1.0));
    if (m42Ang < 0.045) {
        float m42Glow = exp(-pow(m42Ang / 0.013, 2.0));
        float m42Outer = exp(-pow(m42Ang / 0.028, 2.0)) * 0.35;
        col += float3(0.92, 0.46, 0.74) * m42Glow * 0.42 + float3(0.42, 0.68, 0.96) * m42Outer * 0.26;
    }

    // M31 Andromeda Galaxy (RA 10.68 deg, Dec +41.27 deg)
    float3 m31Dir = float3(0.7385, 0.1394, 0.6596);
    float m31Ang = acos(clamp(dot(eqDir, m31Dir), -1.0, 1.0));
    if (m31Ang < 0.06) {
        float m31Core = exp(-pow(m31Ang / 0.012, 2.0));
        float m31Halo = exp(-pow(m31Ang / 0.032, 2.0)) * 0.30;
        col += float3(0.96, 0.90, 0.78) * (m31Core * 0.34 + m31Halo * 0.22);
    }

    // M45 Pleiades (RA 56.75 deg, Dec +24.12 deg)
    float3 m45Dir = float3(0.5005, 0.7634, 0.4086);
    float m45Ang = acos(clamp(dot(eqDir, m45Dir), -1.0, 1.0));
    if (m45Ang < 0.05) {
        float m45Veil = exp(-pow(m45Ang / 0.022, 2.0));
        col += float3(0.40, 0.70, 1.0) * m45Veil * 0.24;
    }

    // Large & Small Magellanic Clouds
    float3 lmcDir = normalize(float3(0.055, 0.341, -0.938));
    float3 smcDir = normalize(float3(0.288, 0.067, -0.955));
    float lmc = exp(-pow(acos(clamp(dot(eqDir, lmcDir), -1.0, 1.0)) / 0.058, 2.0));
    float smc = exp(-pow(acos(clamp(dot(eqDir, smcDir), -1.0, 1.0)) / 0.036, 2.0));
    col += float3(0.62, 0.76, 0.98) * (lmc * 0.15 + smc * 0.10);

    return col;
}

static inline void horizonCameraBasis(float yawRad, float pitchRad, thread float3 &fwd, thread float3 &right, thread float3 &up) {
    float cp = cos(pitchRad), sp = sin(pitchRad);
    fwd = normalize(float3(cp * sin(yawRad), sp, -cp * cos(yawRad)));
    right = normalize(cross(fwd, float3(0.0, 1.0, 0.0)));
    up = normalize(cross(right, fwd));
}

static inline float3 applyRedNightVision(float3 c, float redToggle) {
    if (redToggle < 0.5) return c;
    float lum = dot(c, float3(0.299, 0.587, 0.114));
    return float3(min(1.0, lum * 1.35 + c.r * 0.25), lum * 0.07, lum * 0.04);
}

// ---------------- Fullscreen Triangle Vertex ----------------

vertex FullscreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 pos[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    FullscreenOut out;
    out.position = float4(pos[vid], 0.0, 1.0);
    out.uv = pos[vid] * 0.5 + 0.5;
    out.uv.y = 1.0 - out.uv.y;
    return out;
}

// ---------------- Mode 0: Horizon Observatory + Depth-Effect Clock + Meteors + 55 km DEM ----------------

fragment float4 horizonSkyFragment(
    FullscreenOut in [[stage_in]],
    constant FrameUniforms &u [[buffer(0)]],
    constant float *terrainBands [[buffer(1)]],
    texture2d<float> depthClockTex [[texture(6)]],
    texture2d<float> moonTex       [[texture(7)]]
) {
    constexpr sampler linClamp(filter::linear, address::clamp_to_edge);

    float2 viewport = u.viewportTimeMode.xy;
    float  time     = u.viewportTimeMode.z;
    float  camYaw   = u.camParams.x;
    float  camPitch = u.camParams.y;
    float  camZoom  = max(0.35, u.camParams.z);
    float  fovRad   = u.camParams.w;
    float  latRad   = u.geoTime.x;
    float  lstRad   = u.geoTime.z;
    float3 sunDir   = normalize(u.sunHorizAndAlt.xyz);
    float  sunAlt   = u.sunHorizAndAlt.w;
    float3 moonDir  = normalize(u.moonHorizAndIllum.xyz);
    float  moonIll  = u.moonHorizAndIllum.w;
    float  kpIndex  = u.sunEqAndKp.w;
    float  lp       = u.flagsA.x;
    float  showMW   = u.flagsA.y;
    float  showAu   = u.flagsA.z;
    float  showTer  = u.flagsA.w;
    float  redNV    = u.flagsB.x;
    float  meteorAct = max(0.35, u.flagsC.z);

    float2 ndc = float2(in.uv.x * 2.0 - 1.0, (1.0 - in.uv.y) * 2.0 - 1.0);
    float aspect = viewport.x / max(1.0, viewport.y);
    float vHalf = clamp(fovRad * 0.5 / camZoom, 0.14, 1.15);
    float tanVHalf = tan(vHalf);
    float hHalf = min(2.65, vHalf * aspect);

    // Cylindrical-azimuthal panoramic projection: wider displays reveal genuinely MORE horizontal sky
    // and continuous 55 km mountain horizon with ZERO edge stretching on ultrawide monitors.
    float rayAz  = camYaw + ndc.x * hHalf;
    float rayAlt = clamp(camPitch + atan(ndc.y * tanVHalf), -1.52, 1.52);
    float cAlt   = cos(rayAlt);
    float3 dir   = normalize(float3(cAlt * sin(rayAz), sin(rayAlt), -cAlt * cos(rayAz)));

    float altDeg = asin(clamp(dir.y, -1.0, 1.0)) * 57.2957795;
    float azRad  = atan2(dir.x, -dir.z);
    float azDeg  = fmod(azRad * 57.2957795 + 360.0, 360.0);

    float dayT   = smoothstep(-8.0, 10.0, sunAlt);
    float twiT   = smoothstep(-16.0, -2.0, sunAlt) * (1.0 - smoothstep(2.0, 14.0, sunAlt));
    float nightT = 1.0 - smoothstep(-14.0, -2.0, sunAlt);
    float zenithMix = pow(clamp(dir.y, 0.0, 1.0), 0.52);

    // Velvet astronomical night sky with subtle upper-atmosphere airglow & delicate horizon luminance
    float3 nightZenith  = float3(0.008, 0.014, 0.036);
    float3 nightHorizon = mix(float3(0.036, 0.060, 0.118), float3(0.16, 0.13, 0.11), lp * 0.62);
    float3 nightSky     = mix(nightHorizon, nightZenith, zenithMix);
    // Faint OH atmospheric airglow band around 5-16 deg elevation
    float airglowBand = exp(-pow((altDeg - 9.0) / 8.0, 2.0)) * nightT * (1.0 - lp * 0.5);
    nightSky += float3(0.018, 0.042, 0.056) * airglowBand;

    float3 dayZenith  = float3(0.07, 0.22, 0.54);
    float3 dayHorizon = float3(0.48, 0.68, 0.90);
    float3 daySky     = mix(dayHorizon, dayZenith, pow(clamp(dir.y, 0.0, 1.0), 0.42));

    float3 sky = mix(nightSky, daySky, dayT);

    // Azimuthal Twilight & Golden-Hour Rayleigh Scattering
    float sunCos = max(0.0, dot(dir, sunDir));
    float horizonBand = exp(-max(0.0, altDeg + 2.0) / 14.0);
    float3 sunsetCol = mix(float3(0.90, 0.36, 0.18), float3(0.98, 0.72, 0.40), pow(sunCos, 2.0));
    sky += sunsetCol * twiT * horizonBand * (0.30 + 0.88 * pow(sunCos, 3.0));

    if (sunAlt > -2.5) {
        float sunDisc = smoothstep(0.99975, 0.99993, sunCos);
        float sunHalo = pow(sunCos, 48.0) * 0.48 + pow(sunCos, 8.0) * 0.14;
        sky += float3(1.0, 0.94, 0.80) * (sunDisc * 2.2 + sunHalo * smoothstep(-2.5, 4.0, sunAlt));
    }

    // Textured NASA LRO Moon + Soft Atmospheric Moon Halo
    float moonCos = max(0.0, dot(dir, moonDir));
    if (moonDir.y > -0.05) {
        float moonWash = pow(moonCos, 16.0) * 0.14 * moonIll * nightT + pow(moonCos, 180.0) * 0.26 * moonIll;
        sky += float3(0.58, 0.72, 0.94) * moonWash;
        float moonRadiusRad = 0.011; // Slightly enhanced visual legibility (~0.63 deg)
        float mAng = acos(clamp(moonCos, -1.0, 1.0));
        if (mAng < moonRadiusRad) {
            float3 mRight = normalize(cross(moonDir, float3(0.0, 1.0, 0.0)));
            float3 mUp    = normalize(cross(mRight, moonDir));
            float2 mLocal = float2(dot(dir, mRight), dot(dir, mUp)) / moonRadiusRad;
            float r2 = dot(mLocal, mLocal);
            if (r2 < 1.0) {
                float mz = sqrt(1.0 - r2);
                float3 mn = normalize(mRight * mLocal.x + mUp * mLocal.y - moonDir * mz);
                float2 mUV = float2(0.5 + mLocal.x * 0.42, 0.5 - mLocal.y * 0.42);
                float3 lunar = moonTex.sample(linClamp, mUV).rgb;
                float lit = smoothstep(-0.15, 0.25, dot(mn, sunDir));
                float3 moonCol = (lunar * 0.88 + 0.12) * (0.08 + 0.95 * lit) * float3(1.0, 0.97, 0.90);
                sky = mix(sky, moonCol, smoothstep(1.0, 0.88, sqrt(r2)));
            }
        }
    }

    if (showMW > 0.5 && nightT > 0.05 && dir.y > -0.05) {
        float3 eqDir = horizToEq(dir, latRad, lstRad);
        float3 mw = proceduralMilkyWay(eqDir);
        float mwFade = smoothstep(-0.02, 0.16, dir.y) * nightT * (1.0 - 0.58 * lp);
        sky += mw * mwFade;
    }

    // Live Kp-reactive Aurora Curtains
    if (showAu > 0.5 && nightT > 0.1 && dir.y > 0.01) {
        float absLat = abs(latRad * 57.2957795);
        float poleFace = latRad >= 0.0 ? max(0.0, -dir.z) : max(0.0, dir.z);
        float auroraPower = smoothstep(1.8, 6.2, kpIndex) * smoothstep(30.0, 62.0, absLat + kpIndex * 4.2);
        if (auroraPower > 0.01 && poleFace > 0.05) {
            float curtainX = azRad * 4.5 + time * 0.08;
            float ribbon = fbm(float2(curtainX, dir.y * 2.2 - time * 0.04));
            float rays   = sin(azRad * 28.0 + ribbon * 7.5 + time * 0.35) * 0.5 + 0.5;
            float altEnv = smoothstep(0.02, 0.18, dir.y) * (1.0 - smoothstep(0.28, 0.68, dir.y));
            float strength = auroraPower * poleFace * altEnv * smoothstep(0.30, 0.82, ribbon) * (0.45 + 0.55 * rays);
            float3 auCol = mix(float3(0.16, 0.94, 0.58), float3(0.60, 0.26, 0.84), smoothstep(0.18, 0.52, dir.y));
            sky += auCol * strength * 0.78 * nightT;
        }
    }

    // Delicate Shooting Stars / Active Meteor Shower Streaks
    if (nightT > 0.25 && in.uv.y < 0.72) {
        for (int m = 0; m < 2; m++) {
            float period = (m == 0) ? 9.5 : 14.3;
            float phaseT = fmod(time + float(m) * 4.7, period);
            if (phaseT < 1.35) {
                float cycle = floor((time + float(m) * 4.7) / period);
                float seed = hash21(float2(cycle + float(m) * 19.3, 7.1));
                if (seed < clamp(meteorAct, 0.35, 0.95)) {
                    float2 start = float2(0.18 + 0.64 * hash21(float2(cycle, 1.3 + float(m))),
                                          0.10 + 0.34 * hash21(float2(cycle, 4.7 + float(m))));
                    float ang = 2.15 + 0.55 * hash21(float2(cycle, 9.1 + float(m)));
                    float2 mDir = float2(cos(ang), sin(ang));
                    float prog = phaseT / 1.35;
                    float2 head = start + mDir * (prog * 0.26);
                    float2 rel = in.uv - head;
                    float along = dot(rel, -mDir);
                    float perp  = abs(rel.x * mDir.y - rel.y * mDir.x);
                    float tailLen = 0.095 * sin(prog * 3.14159);
                    if (along >= 0.0 && along < tailLen && perp < 0.004) {
                        float streak = exp(-perp * 1200.0) * (1.0 - along / max(0.001, tailLen));
                        float env = sin(prog * 3.14159);
                        float3 mCol = mix(float3(1.0, 0.98, 0.92), float3(0.45, 0.92, 0.82), along / max(0.001, tailLen));
                        sky += mCol * streak * env * 1.15 * nightT;
                    }
                }
            }
        }
    }

    // Clock is now rendered at full native Retina vector resolution in SwiftUI / CoreGraphics
    // (decoupled from sky refresh cadence so it always ticks in real time with zero aliasing or stretching).

    // 5-Band Real 55 km Copernicus DEM Terrain Horizon Silhouette (with layered atmospheric depth & starlit crest!)
    if (showTer > 0.5) {
        float binF = fmod(azDeg * 2.0, 720.0);
        int i0 = int(floor(binF)) % 720;
        int i1 = (i0 + 1) % 720;
        float frac = fract(binF);

        for (int b = 4; b >= 0; b--) {
            int baseIdx = b * 720;
            float ridgeDeg = mix(terrainBands[baseIdx + i0], terrainBands[baseIdx + i1], frac);
            float cov = smoothstep(ridgeDeg + 0.12, ridgeDeg - 0.10, altDeg);
            if (cov > 0.001) {
                float distFactor = float(b) / 4.0;
                // Distinct 5-layer depth separation so mountain ranges look sculptural even on dark nights
                float3 nearNight = float3(0.016, 0.021, 0.035);
                float3 farNight  = float3(0.056, 0.084, 0.142);
                float3 nearDay   = float3(0.08, 0.11, 0.15);
                float3 farDay    = float3(0.28, 0.39, 0.56);
                float3 ridgeCol  = mix(mix(nearNight, farNight, distFactor), mix(nearDay, farDay, distFactor), dayT);
                // Twilight rim & subtle warm distant valley haze
                ridgeCol += sunsetCol * twiT * (0.12 + 0.22 * distFactor) * (0.4 + 0.6 * pow(sunCos, 2.0));
                float valleyMist = exp(-max(0.0, altDeg + 1.5) / 3.5) * distFactor * lp * nightT;
                ridgeCol += float3(0.24, 0.18, 0.12) * valleyMist * 0.42;
                // Crisp moonlit/starlit silver-blue ridgeline rim edge
                float crest = smoothstep(ridgeDeg - 0.55, ridgeDeg, altDeg) * cov;
                ridgeCol += float3(0.14, 0.21, 0.34) * crest * (0.45 + 0.65 * distFactor);
                sky = mix(sky, ridgeCol, cov);
            }
        }
        if (altDeg < -2.0) {
            float3 groundCol = mix(float3(0.011, 0.014, 0.023), float3(0.06, 0.08, 0.10), dayT);
            sky = mix(sky, groundCol, smoothstep(-2.0, -6.0, altDeg));
        }
    }

    return float4(applyRedNightVision(sky, redNV), 1.0);
}

// ---------------- Mode 1 & 2: Living Earth (Live Clouds + USGS Quakes + EONET + OVATION + ISS) + Celestial Sphere ----------------

fragment float4 livingEarthFragment(
    FullscreenOut in [[stage_in]],
    constant FrameUniforms &u [[buffer(0)]],
    constant EarthMarkerGPU *markers [[buffer(2)]],
    texture2d<float> earthDayTex     [[texture(0)]],
    texture2d<float> earthNightTex   [[texture(1)]],
    texture2d<float> liveFeedTex     [[texture(2)]],
    texture2d<float> auroraTex       [[texture(3)]],
    texture2d<float> earthCloudTex   [[texture(4)]],
    texture2d<float> liveFeedNextTex [[texture(5)]]
) {
    constexpr sampler linWrap(filter::linear, address::repeat);
    constexpr sampler linClamp(filter::linear, address::clamp_to_edge);

    float2 viewport = u.viewportTimeMode.xy;
    float  time     = u.viewportTimeMode.z;
    int    mode     = int(u.viewportTimeMode.w + 0.5);
    float  yaw      = u.camParams.x;
    float  pitch    = clamp(u.camParams.y, -1.42, 1.42);
    float  zoom     = max(0.45, u.camParams.z);
    float  latRad   = u.geoTime.x;
    float  lonRad   = u.geoTime.y;
    float  gmstRad  = u.geoTime.w;
    float3 sunEq    = normalize(u.sunEqAndKp.xyz);
    float  kpIndex  = u.sunEqAndKp.w;
    float  showMW   = u.flagsA.y;
    float  showAu   = u.flagsA.z;
    float  redNV    = u.flagsB.x;
    float  hasLive  = u.flagsB.z;
    float  hasAuTex = u.flagsB.w;
    float  earthSat = u.mediaParams.w;
    float  tlBlend  = clamp(u.mediaCropParams.w, 0.0, 1.0);
    float3 issUnit  = normalize(u.issAndFlag.xyz);
    float  showISS  = u.issAndFlag.w;
    float  showCld  = u.flagsC.x;
    float  showEvs  = u.flagsC.y;
    float  hasCld   = u.flagsC.w;
    float  showAtm  = u.earthFX.x;
    int    sensorMode = int(u.earthFX.y + 0.5);
    int    markerCount = clamp(int(u.earthFX.z + 0.5), 0, 64);

    float2 ndc = float2(in.uv.x * 2.0 - 1.0, (1.0 - in.uv.y) * 2.0 - 1.0);
    float aspect = viewport.x / max(1.0, viewport.y);

    float isSphere = (mode == 2) ? 1.0 : 0.0;
    float portraitScale = (aspect < 1.0) ? (1.0 / max(0.55, aspect)) : 1.0;
    float camDist = mix(2.75, 4.05, isSphere) * portraitScale / zoom;
    float3 camPos = camDist * float3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw));
    float3 fwd = normalize(-camPos);
    float3 right = normalize(cross(fwd, float3(0.0, 1.0, 0.0)));
    float3 up = normalize(cross(right, fwd));
    float3 rayDir = normalize(fwd + right * (ndc.x * aspect * tan(0.55)) + up * (ndc.y * tan(0.55)));

    float cg = cos(gmstRad), sg = sin(gmstRad);
    float3 eqBg = normalize(float3(cg * rayDir.x - sg * rayDir.z, sg * rayDir.x + cg * rayDir.z, rayDir.y));
    float3 col = float3(0.005, 0.008, 0.017);
    if (showMW > 0.5) {
        col += proceduralMilkyWay(eqBg) * 0.92;
    }

    // Live GOES-19 / GOES-18 / DSCOVR EPIC Satellite Timelapse Mode
    if (mode == 1 && earthSat > 0.5 && hasLive > 0.5) {
        float2 p = float2(ndc.x * aspect, ndc.y);
        float scale = 0.88 * min(1.0, aspect) * clamp(zoom, 0.65, 2.2);
        float2 tuv = (p / scale) * 0.5 + 0.5;
        tuv.y = 1.0 - tuv.y;
        float r2 = dot(p / scale, p / scale);
        if (r2 < 1.02) {
            float3 satA = liveFeedTex.sample(linClamp, tuv).rgb;
            float3 satB = liveFeedNextTex.sample(linClamp, tuv).rgb;
            float3 sat  = (tlBlend > 0.001) ? mix(satA, satB, tlBlend) : satA;
            col = mix(col, sat, smoothstep(1.00, 0.96, sqrt(r2)));
            col += float3(0.28, 0.60, 1.0) * exp(-abs(sqrt(r2) - 0.96) * 26.0) * 0.36;
        }
        return float4(applyRedNightVision(col, redNV), 1.0);
    }

    float b = dot(camPos, rayDir);
    float c = dot(camPos, camPos) - 1.0;
    float disc = b * b - c;
    float cAtm = dot(camPos, camPos) - 1.145 * 1.145;
    float discAtm = b * b - cAtm;

    float sxEcef =  cg * sunEq.x + sg * sunEq.y;
    float syEcef = -sg * sunEq.x + cg * sunEq.y;
    float3 sunDirYUp = normalize(float3(sxEcef, sunEq.z, -syEcef));

    if (disc > 0.0) {
        float tHit = -b - sqrt(disc);
        float3 hit = camPos + rayDir * tHit;
        float3 n = normalize(hit);

        float lat = asin(clamp(n.y, -1.0, 1.0));
        float lon = atan2(-n.z, n.x);
        float uCoord = lon / (2.0 * 3.14159265) + 0.5;
        float vCoord = 0.5 - lat / 3.14159265;

        float3 dayTex   = earthDayTex.sample(linWrap, float2(uCoord, vCoord)).rgb;
        float3 nightTex = earthNightTex.sample(linWrap, float2(uCoord, vCoord)).rgb;

        float ndl = dot(n, sunDirYUp);
        float dayMix = smoothstep(-0.10, 0.16, ndl);
        // Subtle delicate Rayleigh sunset line strictly along the terminator (no muddy night stripe!)
        float twilightBand = exp(-pow((ndl - 0.015) / 0.055, 2.0));

        float3 viewDir = normalize(camPos - hit);
        float3 halfVec = normalize(sunDirYUp + viewDir);
        float spec = pow(max(0.0, dot(n, halfVec)), 48.0) * smoothstep(0.05, 0.45, ndl);
        float oceanMask = smoothstep(0.04, 0.14, dayTex.b - max(dayTex.r, dayTex.g) * 0.85);

        // Live NASA VIIRS Infrared Global Cloud Layer + Animated Trade-Wind Relief & Drop Shadow
        float cloudVal = 0.0;
        float cloudShadow = 0.0;
        if (showCld > 0.5) {
            float windShift = time * 0.00032;
            float2 cldUV = float2(uCoord + windShift, vCoord);
            float procWarp = fbm(float2(lon * 2.6 + time * 0.006, lat * 3.2));
            float procCld = smoothstep(0.46, 0.82, fbm(float2(lon * 3.4 + procWarp * 1.15 + time * 0.004, lat * 4.0))) * 0.72;
            if (hasCld > 0.5) {
                float texCld = earthCloudTex.sample(linWrap, cldUV).r;
                float texShd = earthCloudTex.sample(linWrap, cldUV + float2(-0.0045, 0.0032)).r;
                // Preserve crisp satellite clouds while gently lifting thin decks so Earth always shows rich cloud cover
                cloudVal = clamp(max(texCld * 1.12, texCld * 0.75 + procCld * 0.35), 0.0, 1.0);
                cloudShadow = clamp(max(texShd * 1.05, procCld * 0.45), 0.0, 1.0);
            } else {
                cloudVal = procCld;
                cloudShadow = smoothstep(0.46, 0.82, fbm(float2((lon - 0.025) * 3.4 + procWarp * 1.15 + time * 0.004, (lat - 0.018) * 4.0))) * 0.65;
            }
        }

        float shadowAtten = 1.0 - cloudShadow * 0.38 * dayMix;
        float3 litDay = dayTex * (0.14 + 1.10 * max(0.0, ndl)) * shadowAtten
                      + float3(0.95, 0.92, 0.86) * spec * oceanMask * (1.0 - cloudVal * 0.88) * 0.42;
        float3 cityLights = pow(nightTex, 1.25) * float3(1.24, 0.96, 0.64) * 1.62 * (1.0 - cloudVal * 0.48);
        float3 litNight = dayTex * 0.045 + float3(0.010, 0.018, 0.038) + cityLights;
        float3 earthCol = mix(litNight, litDay, dayMix);

        // Composite volumetric illuminated 3D clouds (crisp sunlit white, warm rose-gold terminator, soft moonlit night clouds)
        if (cloudVal > 0.02) {
            float3 cloudDayCol   = float3(0.97, 0.98, 1.00) * (0.28 + 0.94 * max(0.0, ndl));
            float3 cloudNightCol = float3(0.08, 0.12, 0.22) + cityLights * 0.20;
            float3 cloudCol = mix(cloudNightCol, cloudDayCol, smoothstep(-0.14, 0.18, ndl));
            cloudCol += float3(0.98, 0.58, 0.34) * twilightBand * 0.48;
            earthCol = mix(earthCol, cloudCol, clamp(cloudVal * 0.92, 0.0, 0.95));
        }

        // Rich multi-layer Rayleigh & Mie Atmospheric Aerial Perspective on Earth's surface
        if (showAtm > 0.5) {
            earthCol += float3(0.92, 0.44, 0.22) * twilightBand * 0.22;
            float ndv = max(0.0, dot(n, viewDir));
            float aerialHaze = pow(1.0 - ndv, 2.2) * smoothstep(-0.18, 0.55, ndl);
            float3 rayleighCol = mix(float3(0.24, 0.54, 0.98), float3(0.54, 0.84, 1.0), smoothstep(0.0, 0.65, ndl));
            earthCol = mix(earthCol, rayleighCol, clamp(aerialHaze * 0.42, 0.0, 0.52));
            float sharpLimb = pow(1.0 - ndv, 4.4);
            float3 limbCol = mix(float3(0.16, 0.40, 0.82), float3(0.48, 0.82, 1.0), smoothstep(-0.25, 0.45, ndl));
            earthCol += limbCol * sharpLimb * 1.15;
            earthCol += float3(1.0, 0.56, 0.28) * pow(1.0 - ndv, 3.2) * twilightBand * 0.48;
        }

        // Live NOAA OVATION Aurora Oval Texture
        if (showAu > 0.5) {
            float auVal = 0.0;
            if (hasAuTex > 0.5) {
                float lon360 = fmod(lon * 57.2957795 + 360.0, 360.0) / 360.0;
                float latNorm = (lat * 57.2957795 + 90.0) / 180.0;
                auVal = auroraTex.sample(linWrap, float2(lon360, latNorm)).r;
            } else {
                float ovalLat = (69.0 - kpIndex * 2.1) * 0.01745329;
                float distOval = abs(abs(lat) - ovalLat);
                float shimmer = fbm(float2(lon * 6.0 + time * 0.12, lat * 12.0));
                auVal = exp(-pow(distOval / 0.075, 2.0)) * shimmer * (0.35 + 0.08 * kpIndex);
            }
            float nightWeight = 1.0 - smoothstep(-0.1, 0.3, ndl);
            float3 auGlow = mix(float3(0.14, 0.95, 0.58), float3(0.58, 0.30, 0.94), smoothstep(0.45, 0.9, auVal));
            earthCol += auGlow * smoothstep(0.06, 0.65, auVal) * (0.45 + 0.78 * nightWeight);
        }

        // Apply optional tactical sensor look BEFORE drawing crisp luminous live markers!
        if (sensorMode == 1) {
            // Night Vision (NVG) phosphor green
            float lum = dot(earthCol, float3(0.299, 0.587, 0.114));
            float grain = (hash21(in.uv * viewport + fract(time * 7.3)) - 0.5) * 0.045;
            earthCol = float3(0.06, 0.94, 0.34) * pow(clamp(lum * 1.45 + grain, 0.0, 1.0), 0.85);
        } else if (sensorMode == 2) {
            // Thermal (FLIR) ironbow palette
            float heat = clamp(dot(earthCol, float3(0.35, 0.45, 0.20)) * 1.35 + cloudVal * 0.22 + length(cityLights) * 0.35, 0.0, 1.0);
            float3 c0 = float3(0.04, 0.02, 0.16);
            float3 c1 = float3(0.46, 0.08, 0.52);
            float3 c2 = float3(0.92, 0.34, 0.10);
            float3 c3 = float3(1.00, 0.95, 0.62);
            if (heat < 0.33) earthCol = mix(c0, c1, heat / 0.33);
            else if (heat < 0.66) earthCol = mix(c1, c2, (heat - 0.33) / 0.33);
            else earthCol = mix(c2, c3, (heat - 0.66) / 0.34);
        } else if (sensorMode == 3) {
            // Noir tactical monochrome
            float lum = dot(earthCol, float3(0.299, 0.587, 0.114));
            float hi = smoothstep(0.04, 0.94, lum);
            earthCol = float3(hi * 0.88, hi * 0.91, hi * 0.96);
        }

        // 64-slot Live Global Earth Telemetry Beacons (USGS Quakes, GDACS/EONET Disasters, ADS-B Flights, Maritime AIS, Global Conflicts)
        for (int i = 0; i < markerCount; i++) {
            float kind = markers[i].colorAndKind.a;
            if (kind < 0.5) continue;
            float3 evPos = normalize(markers[i].posAndIntensity.xyz);
            float intensity = clamp(markers[i].posAndIntensity.w, 0.2, 1.5);
            float evAng = acos(clamp(dot(n, evPos), -1.0, 1.0));
            if (evAng < 0.12) {
                float3 evCol = markers[i].colorAndKind.rgb;
                if (kind < 1.5) {
                    // 1: Expanding concentric USGS/GDACS seismic wave ring
                    float coreDot = smoothstep(0.015, 0.006, evAng);
                    float phase = fract(time * 0.38 + float(i) * 0.23);
                    float ringR = 0.014 + phase * (0.062 * intensity);
                    float ring = exp(-pow((evAng - ringR) / 0.0055, 2.0)) * (1.0 - phase);
                    earthCol += evCol * (coreDot * 0.95 + ring * 0.88);
                } else if (kind < 2.5) {
                    // 2: NASA EONET / UN GDACS Wildfire, Volcano, Cyclone, Flood beacon
                    float coreDot = smoothstep(0.015, 0.006, evAng);
                    float halo = exp(-pow((evAng - 0.028) / 0.0085, 2.0)) * (0.55 + 0.45 * sin(time * 2.1 + float(i)));
                    earthCol += evCol * (coreDot * 0.98 + halo * 0.72);
                } else if (kind < 3.5) {
                    // 3: Live Aircraft / Military ADS-B transponder ping
                    float coreDot = smoothstep(0.011, 0.004, evAng);
                    float glint = exp(-pow(evAng / 0.018, 2.0)) * 0.55;
                    earthCol = mix(earthCol, evCol, clamp(coreDot * 0.95 + glint * 0.55, 0.0, 1.0));
                } else if (kind < 4.5) {
                    // 4: Live Maritime Vessel / Strategic Strait Hub
                    float coreDot = smoothstep(0.011, 0.0045, evAng);
                    float wake = exp(-pow((evAng - 0.020) / 0.006, 2.0)) * 0.42;
                    earthCol = mix(earthCol, evCol, clamp(coreDot * 0.90 + wake * 0.50, 0.0, 1.0));
                } else {
                    // 5: Global Conflict / Crisis Radar Alert Beacon (crimson dual pulse)
                    float coreDot = smoothstep(0.016, 0.007, evAng);
                    float pulse = fract(time * 0.52 + float(i) * 0.31);
                    float ring1 = exp(-pow((evAng - (0.016 + pulse * 0.055)) / 0.005, 2.0)) * (1.0 - pulse);
                    float ring2 = exp(-pow((evAng - 0.024) / 0.006, 2.0)) * (0.6 + 0.4 * sin(time * 3.0 + float(i)));
                    earthCol += evCol * (coreDot * 1.10 + ring1 * 0.95 + ring2 * 0.55);
                }
            }
        }

        // Observer Brass Pin
        float3 obsPos = float3(cos(latRad) * cos(lonRad), sin(latRad), -cos(latRad) * sin(lonRad));
        float obsAngle = acos(clamp(dot(n, obsPos), -1.0, 1.0));
        float pinDot = smoothstep(0.020, 0.010, obsAngle);
        float pinRing = exp(-pow((obsAngle - 0.044) / 0.007, 2.0)) * (0.65 + 0.35 * sin(time * 2.2));
        earthCol = mix(earthCol, float3(0.94, 0.80, 0.50), clamp(pinDot + pinRing * 0.6, 0.0, 1.0));

        // Live ISS Orbital Marker
        if (showISS > 0.5) {
            float issAngle = acos(clamp(dot(n, issUnit), -1.0, 1.0));
            float issDot = smoothstep(0.019, 0.008, issAngle);
            float issHalo = exp(-pow((issAngle - 0.040) / 0.007, 2.0));
            earthCol = mix(earthCol, float3(0.45, 0.94, 1.0), clamp(issDot + issHalo * 0.60, 0.0, 1.0));
        }

        col = earthCol;
    } else if (discAtm > 0.0 && showAtm > 0.5) {
        // Luminous outer Rayleigh atmosphere halo extending gracefully into space
        float closest = sqrt(max(0.0, dot(camPos, camPos) - b * b));
        float3 limbPos = normalize(camPos + rayDir * (-b));
        float sunSide = smoothstep(-0.35, 0.55, dot(limbPos, sunDirYUp));
        float alt = max(0.0, closest - 1.0);
        float innerGlow = exp(-alt * 28.0) * (0.35 + 0.95 * sunSide);
        float outerGlow = exp(-alt * 11.5) * (0.12 + 0.42 * sunSide);
        float3 atmCol = mix(float3(0.18, 0.46, 0.92), float3(0.42, 0.78, 1.0), sunSide);
        if (sensorMode == 1) atmCol = float3(0.12, 0.92, 0.40);
        else if (sensorMode == 2) atmCol = float3(0.90, 0.36, 0.16);
        else if (sensorMode == 3) atmCol = float3(0.75, 0.80, 0.88);
        col += atmCol * (innerGlow * 0.68 + outerGlow * 0.38);
    }

    // Translucent Armillary Celestial Sphere Shell (Mode 2)
    if (isSphere > 0.5) {
        float cShell = dot(camPos, camPos) - 2.22 * 2.22;
        float discShell = b * b - cShell;
        if (discShell > 0.0) {
            float tS = -b - sqrt(discShell);
            if (tS > 0.0) {
                float3 hS = normalize(camPos + rayDir * tS);
                float fS = pow(1.0 - abs(dot(hS, rayDir)), 3.8);
                float eqRing = exp(-abs(hS.y) * 110.0) * 0.34;
                // Tilted 23.4 deg ecliptic brass hairline
                float ecY = hS.y * 0.9175 - hS.z * 0.3978;
                float ecRing = exp(-abs(ecY) * 110.0) * 0.28;
                col += float3(0.48, 0.74, 1.0) * (fS * 0.24 + eqRing) + float3(0.88, 0.74, 0.48) * ecRing;
            }
        }
    }

    return float4(applyRedNightVision(col, redNV), 1.0);
}

// ---------------- Mode 3: Remastered 3D Solar System Orrery (Textured Earth, Mars, Jupiter GRS, Saturn Ring Shadows) ----------------

fragment float4 solarSystemFragment(
    FullscreenOut in [[stage_in]],
    constant FrameUniforms &u [[buffer(0)]],
    texture2d<float> earthDayTex   [[texture(0)]],
    texture2d<float> earthCloudTex [[texture(4)]]
) {
    constexpr sampler linWrap(filter::linear, address::repeat);

    float2 viewport = u.viewportTimeMode.xy;
    float  time     = u.viewportTimeMode.z;
    float  yaw      = u.camParams.x;
    float  pitch    = clamp(u.camParams.y, 0.14, 1.48);
    float  zoom     = max(0.35, u.camParams.z);
    float  showMW   = u.flagsA.y;
    float  redNV    = u.flagsB.x;

    float2 ndc = float2(in.uv.x * 2.0 - 1.0, (1.0 - in.uv.y) * 2.0 - 1.0);
    float aspect = viewport.x / max(1.0, viewport.y);

    float portraitScale = (aspect < 1.0) ? (1.0 / max(0.55, aspect)) : 1.0;
    float dist = 16.0 * portraitScale / zoom;
    float3 camPos = dist * float3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw));
    float3 fwd = normalize(-camPos);
    float3 right = normalize(cross(fwd, float3(0.0, 1.0, 0.0)));
    float3 up = normalize(cross(right, fwd));
    float3 rayDir = normalize(fwd + right * (ndc.x * aspect * 0.55) + up * (ndc.y * 0.55));

    float3 col = float3(0.005, 0.007, 0.015);
    if (showMW > 0.5) {
        col += proceduralMilkyWay(rayDir) * 0.58;
    }

    // Ecliptic Orbital Rings with Directional Motion Trail + Main Asteroid Belt
    if (abs(rayDir.y) > 0.001) {
        float tPlane = -camPos.y / rayDir.y;
        if (tPlane > 0.0 && tPlane < 120.0) {
            float3 p = camPos + rayDir * tPlane;
            float r = length(p.xz);
            float angle = atan2(p.z, p.x);

            float radii[9] = { 1.65, 2.25, 2.75, 3.40, 5.10, 6.90, 9.20, 11.40, 13.20 };
            for (int i = 0; i < 9; i++) {
                float ring = exp(-pow((r - radii[i]) / 0.026, 2.0));
                if (ring > 0.01) {
                    float pAng = atan2(u.planetPos[i].z, u.planetPos[i].x);
                    float dAng = fmod(pAng - angle + 6.2831853, 6.2831853);
                    float trail = 0.25 + 0.75 * exp(-dAng * 1.15);
                    float3 ringTint = (i == 2) ? float3(0.36, 0.72, 1.0) : mix(float3(0.45, 0.50, 0.62), u.planetColors[i].rgb, 0.42);
                    col += ringTint * ring * trail * ((i == 2) ? 0.44 : 0.24);
                }
            }

            float beltEnv = exp(-pow((r - 4.25) / 0.42, 2.0));
            if (beltEnv > 0.02) {
                float grains = smoothstep(0.64, 0.95, noise2(float2(r * 28.0, angle * 36.0 + time * 0.03)));
                col += float3(0.66, 0.61, 0.54) * beltEnv * grains * 0.28;
            }
        }
    }

    // Blazing Solar Corona + Soft Optical Anamorphic Glint
    float b = dot(camPos, rayDir);
    float closest = sqrt(max(0.0, dot(camPos, camPos) - b * b));
    col += float3(1.0, 0.80, 0.44) * (exp(-closest * 1.65) * 1.05 + exp(-closest * 0.48) * 0.26);

    float cSun = dot(camPos, camPos) - 0.64 * 0.64;
    float dSun = b * b - cSun;
    if (dSun > 0.0) {
        float tS = -b - sqrt(dSun);
        float3 hit = normalize(camPos + rayDir * tS);
        float gran = fbm(hit.xy * 7.5 + float2(time * 0.05, -time * 0.03));
        float limb = pow(max(0.0, dot(hit, normalize(camPos))), 0.42);
        col = mix(float3(0.98, 0.36, 0.06), float3(1.0, 0.97, 0.82), limb * (0.76 + 0.34 * gran));
    }

    // Depth-sorted 9-body planetary raytracing (so front planets/rings always properly occlude behind!)
    float bestT = 1e9;
    float3 bestPlanetCol = col;
    bool hitPlanet = false;

    for (int i = 0; i < 9; i++) {
        float3 center = u.planetPos[i].xyz;
        float rad = u.planetColors[i].a;
        if (rad <= 0.001) continue;

        float3 oc = camPos - center;
        float bp = dot(oc, rayDir);
        float cp = dot(oc, oc) - rad * rad;
        float dp = bp * bp - cp;
        if (dp > 0.0) {
            float tP = -bp - sqrt(dp);
            if (tP > 0.0 && tP < bestT) {
                bestT = tP;
                hitPlanet = true;
                float3 hp = camPos + rayDir * tP;
                float3 np = normalize(hp - center);
                float3 toSun = normalize(-center);
                float3 viewD = normalize(camPos - hp);
                float ndl = max(0.0, dot(np, toSun));
                float lit = 0.14 + 1.02 * ndl;
                float uP = atan2(-np.z, np.x) / 6.2831853 + 0.5 + time * 0.015;
                float vP = 0.5 - asin(clamp(np.y, -1.0, 1.0)) / 3.14159265;

                float3 surfCol = u.planetColors[i].rgb;
                if (i == 0) { // Mercury: cratered warm graphite
                    float cr = ridgedFbm(float2(uP * 14.0, vP * 8.0));
                    surfCol = mix(float3(0.46, 0.44, 0.42), float3(0.76, 0.73, 0.68), cr);
                } else if (i == 1) { // Venus: swirling golden-cream clouds
                    float sw = fbm(float2(uP * 8.0 + sin(vP * 9.0) * 0.4, vP * 12.0));
                    surfCol = mix(float3(0.78, 0.64, 0.42), float3(0.98, 0.90, 0.72), sw);
                } else if (i == 2) { // Earth: Real NASA Blue Marble + Live VIIRS Clouds!
                    float3 eDay = earthDayTex.sample(linWrap, float2(uP, vP)).rgb;
                    float eCld  = earthCloudTex.sample(linWrap, float2(uP + 0.02, vP)).r;
                    surfCol = mix(eDay * 1.25, float3(0.96, 0.98, 1.0), eCld * 0.85);
                } else if (i == 3) { // Mars: ochre basins + dark basalt highlands + bright polar ice caps
                    float mTerr = fbm(float2(uP * 9.0, vP * 6.0));
                    surfCol = mix(float3(0.48, 0.22, 0.13), float3(0.86, 0.46, 0.26), mTerr);
                    float iceCap = smoothstep(0.84, 0.93, abs(np.y));
                    surfCol = mix(surfCol, float3(0.95, 0.94, 0.92), iceCap);
                } else if (i == 4) { // Jupiter: turbulent Rossby bands + Great Red Spot
                    float warp = fbm(float2(uP * 10.0, vP * 14.0)) * 0.08;
                    float latB = sin((vP + warp) * 34.0) * 0.5 + 0.5;
                    float fine = fbm(float2(uP * 18.0, (vP + warp) * 28.0));
                    surfCol = mix(float3(0.70, 0.50, 0.36), float3(0.95, 0.89, 0.78), latB * 0.75 + fine * 0.25);
                    float2 grsD = float2((fract(uP - 0.32) - 0.5) * 3.8, (vP - 0.64) * 9.5);
                    float grs = exp(-dot(grsD, grsD) * 12.0);
                    surfCol = mix(surfCol, float3(0.86, 0.34, 0.20), grs * 0.85);
                } else if (i == 5) { // Saturn: velvety golden bands + ring shadow
                    float sBand = sin(vP * 26.0) * 0.5 + 0.5;
                    surfCol = mix(float3(0.76, 0.67, 0.48), float3(0.94, 0.87, 0.68), sBand * 0.6 + 0.4);
                } else if (i == 6 || i == 7) { // Uranus & Neptune: luminous ice giants
                    float iBand = 0.85 + 0.15 * sin(vP * 20.0 + fbm(float2(uP * 6.0, vP * 8.0)) * 2.0);
                    surfCol = u.planetColors[i].rgb * iBand;
                }

                float3 pCol = surfCol * lit;
                float rim = pow(1.0 - max(0.0, dot(np, viewD)), 2.8);
                if (i == 2) pCol += float3(0.35, 0.74, 1.0) * rim * 0.65;
                else if (i == 3) pCol += float3(0.92, 0.52, 0.34) * rim * 0.38;
                else if (i == 1) pCol += float3(1.0, 0.88, 0.64) * rim * 0.40;
                else if (i == 6 || i == 7) pCol += float3(0.45, 0.80, 1.0) * rim * 0.45;
                bestPlanetCol = pCol;
            }
        }
    }

    if (hitPlanet) {
        col = bestPlanetCol;
    }

    // Saturn translucent tilted rings with Cassini division & Saturn shadow cast onto rings
    {
        float3 sCenter = u.planetPos[5].xyz;
        float  sRad    = u.planetColors[5].a;
        if (sRad > 0.001) {
            float3 ringN = normalize(float3(0.18, 0.94, -0.28)); // 26.7 deg axial tilt
            float denom = dot(rayDir, ringN);
            if (abs(denom) > 0.001) {
                float tR = dot(sCenter - camPos, ringN) / denom;
                if (tR > 0.0 && (!hitPlanet || tR < bestT)) {
                    float3 rp = camPos + rayDir * tR - sCenter;
                    float rr = length(rp) / sRad;
                    if (rr > 1.26 && rr < 2.42) {
                        float cassini = 1.0 - smoothstep(1.88, 1.93, rr) * (1.0 - smoothstep(1.98, 2.03, rr));
                        float innerC  = smoothstep(1.26, 1.44, rr);
                        float outerA  = 1.0 - smoothstep(2.26, 2.42, rr);
                        float bands   = 0.72 + 0.28 * sin(rr * 46.0) * cos(rr * 19.0);
                        // Check whether Saturn casts a shadow onto this ring point
                        float3 toSun = normalize(-sCenter);
                        float bSh = dot(rp, toSun);
                        float cSh = dot(rp, rp) - sRad * sRad;
                        float inShadow = (bSh < 0.0 && (bSh * bSh - cSh) > 0.0) ? 0.22 : 1.0;
                        float alpha = clamp(cassini * innerC * outerA * 0.82, 0.0, 0.88);
                        float3 ringCol = mix(float3(0.76, 0.68, 0.54), float3(0.95, 0.89, 0.74), bands) * inShadow;
                        col = mix(col, ringCol, alpha);
                    }
                }
            }
        }
    }

    return float4(applyRedNightVision(col, redNV), 1.0);
}

// ---------------- Mode 4 & 5: Live Sun 24h Timelapse (Clean Radial Crop!) & Deep Space Gallery ----------------

fragment float4 liveMediaFragment(
    FullscreenOut in [[stage_in]],
    constant FrameUniforms &u [[buffer(0)]],
    texture2d<float> liveTexA [[texture(2)]],
    texture2d<float> liveTexB [[texture(5)]]
) {
    constexpr sampler linClamp(filter::linear, address::clamp_to_edge);
    float2 viewport = u.viewportTimeMode.xy;
    float  time     = u.viewportTimeMode.z;
    int    mode     = int(u.viewportTimeMode.w + 0.5);
    float  camZoom  = u.camParams.z;
    float  redNV    = u.flagsB.x;
    float  hasLive  = u.flagsB.z;
    float  kbPhase  = u.mediaParams.x;
    float  imgAsp   = max(0.25, u.mediaParams.y);
    float  maskIn   = u.mediaCropParams.x > 0.05 ? u.mediaCropParams.x : 0.435;
    float  maskOut  = u.mediaCropParams.y > 0.05 ? u.mediaCropParams.y : 0.468;
    float  yShift   = u.mediaCropParams.z;
    float  tlBlend  = clamp(u.mediaCropParams.w, 0.0, 1.0);

    float2 ndc = float2(in.uv.x * 2.0 - 1.0, (1.0 - in.uv.y) * 2.0 - 1.0);
    float aspect = viewport.x / max(1.0, viewport.y);

    if (mode == 4) {
        float3 bg = float3(0.006, 0.005, 0.009);
        float2 p = float2(ndc.x * aspect, ndc.y);
        float r = length(p);
        float scale = 0.94 * min(1.0, aspect) * clamp(camZoom, 0.6, 2.6);

        if (hasLive > 0.5) {
            float2 tuv = (p / scale) * 0.5 + 0.5;
            tuv.y = 1.0 - tuv.y + yShift;
            if (tuv.x >= 0.0 && tuv.x <= 1.0 && tuv.y >= 0.0 && tuv.y <= 1.0) {
                float3 imgA = liveTexA.sample(linClamp, tuv).rgb;
                float3 imgB = liveTexB.sample(linClamp, tuv).rgb;
                float3 img  = (tlBlend > 0.001) ? mix(imgA, imgB, tlBlend) : imgA;

                // Clean radial aperture crop + bottom strip guard: removes NASA SDO / NOAA SUVI / CCOR timestamps & borders completely!
                float radialDist = length(tuv - float2(0.5, 0.5 + yShift));
                float radialMask = smoothstep(maskOut, maskIn, radialDist);
                float bottomClean = smoothstep(0.945, 0.905, tuv.y);
                bg = mix(bg, img, radialMask * bottomClean);
            }
            // Subtle warm coronal ambiance breathing gently around the aperture
            float pulse = exp(-abs(r - scale * (maskIn * 1.92)) * 9.0) * (0.09 + 0.04 * sin(time * 1.2));
            bg += float3(0.95, 0.68, 0.28) * pulse;
        } else {
            // Guaranteed offline procedural EUV solar disc
            float rNorm = r / (0.58 * clamp(camZoom, 0.6, 2.2));
            float ang = atan2(p.y, p.x);
            float corona = exp(-max(0.0, rNorm - 0.95) * 3.8) * (0.65 + 0.35 * fbm(float2(ang * 5.0, rNorm * 3.0 - time * 0.08)));
            bg += float3(0.98, 0.64, 0.18) * corona * 0.85;
            if (rNorm < 1.0) {
                float z = sqrt(max(0.0, 1.0 - rNorm * rNorm));
                float2 spUV = p / (0.58 * clamp(camZoom, 0.6, 2.2)) * 3.5;
                float plasma = fbm(spUV + float2(time * 0.03, -time * 0.02));
                float loops  = smoothstep(0.55, 0.85, fbm(spUV * 2.4 - float2(time * 0.05, 0.0)));
                float limb   = pow(z, 0.55);
                float3 sunCol = mix(float3(0.45, 0.14, 0.02), float3(1.0, 0.84, 0.38), limb * (0.55 + 0.55 * plasma));
                sunCol += float3(1.0, 0.95, 0.72) * loops * 0.45;
                bg = sunCol;
            }
        }
        return float4(applyRedNightVision(bg, redNV), 1.0);
    }

    // Mode 5: Deep Space Gallery (4K Hubble / ESA Webb with Ken Burns Drift)
    if (hasLive > 0.5) {
        float2 uv = in.uv - 0.5;
        if (aspect > imgAsp) {
            uv.y *= (imgAsp / aspect);
        } else {
            uv.x *= (aspect / imgAsp);
        }
        float kbZoom = (1.0 + 0.07 * sin(kbPhase * 3.14159265)) * clamp(camZoom, 0.7, 2.5);
        float2 kbPan = float2(0.020 * sin(kbPhase * 6.28318), 0.014 * cos(kbPhase * 6.28318));
        uv = uv / kbZoom + 0.5 + kbPan;
        float3 pic = liveTexA.sample(linClamp, clamp(uv, 0.001, 0.999)).rgb;
        float vig = 1.0 - 0.24 * smoothstep(0.55, 1.35, length(ndc));
        return float4(applyRedNightVision(pic * vig, redNV), 1.0);
    }

    float3 neb = float3(0.012, 0.016, 0.028);
    float n1 = fbm(ndc * 2.2 + float2(time * 0.01, 0.0));
    float n2 = fbm(ndc * 4.5 - float2(0.0, time * 0.008));
    neb += float3(0.52, 0.34, 0.20) * smoothstep(0.45, 0.88, n1) * 0.38;
    neb += float3(0.22, 0.36, 0.58) * smoothstep(0.40, 0.85, n2) * 0.32;
    return float4(applyRedNightVision(neb, redNV), 1.0);
}

// ---------------- Mode 6: Retro Phosphor CRT Observatory ----------------

fragment float4 retroCRTFragment(
    FullscreenOut in [[stage_in]],
    constant FrameUniforms &u [[buffer(0)]]
) {
    float2 viewport = u.viewportTimeMode.xy;
    float2 ndc = float2(in.uv.x * 2.0 - 1.0, (1.0 - in.uv.y) * 2.0 - 1.0);
    float aspect = viewport.x / max(1.0, viewport.y);
    float2 p = float2(ndc.x * aspect, ndc.y) / max(0.55, min(1.0, aspect));
    float r = length(p);

    float3 col = float3(0.010, 0.028, 0.018);
    float ring0  = exp(-abs(r - 0.90) * 140.0);
    float ring30 = exp(-abs(r - 0.60) * 150.0) * 0.45;
    float ring60 = exp(-abs(r - 0.30) * 150.0) * 0.35;
    float crossX = exp(-abs(p.x) * 220.0) * step(r, 0.90) * 0.25;
    float crossY = exp(-abs(p.y) * 220.0) * step(r, 0.90) * 0.25;

    col += float3(0.24, 0.94, 0.48) * (ring0 + ring30 + ring60 + crossX + crossY) * 0.55;
    float scan = 0.90 + 0.10 * sin(in.position.y * 1.8);
    float vig  = 1.0 - 0.30 * dot(ndc, ndc);
    return float4(col * scan * vig, 1.0);
}

// ---------------- Mode 7: 10^-15 m Subatomic Cloud Chamber ----------------
// Driven live by NOAA GOES >=10 MeV Solar Protons, >=2 MeV Relativistic Electrons, and DSCOVR Solar Wind.

fragment float4 particleChamberFragment(
    FullscreenOut in [[stage_in]],
    constant FrameUniforms &u [[buffer(0)]]
) {
    float2 viewport = u.viewportTimeMode.xy;
    float  time     = u.viewportTimeMode.z;
    float  zoom     = clamp(u.camParams.z, 0.6, 2.4);
    float  redNV    = u.flagsB.x;
    float  protonF  = clamp(log10(max(0.05, u.particleParams.x) + 1.0), 0.1, 3.0);
    float  elecF    = clamp(log10(max(1.0, u.particleParams.y) + 1.0) / 3.0, 0.25, 1.6);
    float  windNorm = clamp((u.mediaParams.z - 250.0) / 500.0, 0.15, 1.5);

    float2 ndc = float2(in.uv.x * 2.0 - 1.0, (1.0 - in.uv.y) * 2.0 - 1.0);
    float aspect = viewport.x / max(1.0, viewport.y);
    float2 p = float2(ndc.x * aspect, ndc.y) / zoom;
    float r = length(p);

    // Deep obsidian cloud-chamber background with subtle supersaturated alcohol-vapor mist
    float mist = fbm(p * 2.4 + float2(time * 0.015 * windNorm, -time * 0.010));
    float mist2 = fbm(p * 5.2 - float2(time * 0.022, time * 0.014));
    float3 col = float3(0.008, 0.013, 0.024) + float3(0.022, 0.042, 0.072) * mist * (1.0 - smoothstep(0.4, 1.45, r));
    col += float3(0.015, 0.024, 0.040) * mist2 * 0.55;

    // Delicate scientific chamber measurement rings (horological brass & slate)
    float reticle = exp(-abs(r - 0.35) * 220.0) * 0.25
                  + exp(-abs(r - 0.72) * 200.0) * 0.30
                  + exp(-abs(r - 1.08) * 180.0) * 0.18;
    float crossHair = (exp(-abs(p.x) * 320.0) + exp(-abs(p.y) * 320.0)) * 0.08 * smoothstep(1.2, 0.1, r);
    col += float3(0.85, 0.72, 0.50) * (reticle * 0.32 + crossHair);

    // 1. Relativistic Electron Spiral Tracks (Curved Larmor arcs in Earth's magnetic field — GOES >=2 MeV e-)
    for (int i = 0; i < 12; i++) {
        float fi = float(i);
        float cycleLen = 6.5 + hash21(float2(fi, 1.7)) * 5.5;
        float tLocal = fmod(time * (0.45 + 0.35 * elecF) + fi * 1.91, cycleLen);
        float life = tLocal / cycleLen;
        float cycID = floor((time * (0.45 + 0.35 * elecF) + fi * 1.91) / cycleLen);

        float2 center = float2(
            (hash21(float2(cycID + fi * 13.0, 2.3)) - 0.5) * aspect * 1.45,
            (hash21(float2(cycID + fi * 17.0, 5.1)) - 0.5) * 1.35
        );
        float radBase = 0.08 + 0.20 * hash21(float2(cycID + fi, 8.7));
        float dirSign = (i % 2 == 0) ? 1.0 : -1.0;

        float2 dp = p - center;
        float dist = length(dp);
        float ang = atan2(dp.y, dp.x) * dirSign;
        float rot = hash21(float2(cycID + fi, 11.4)) * 6.283;
        float aNorm = fract((ang + rot) / 6.2831853);
        // Tight logarithmic inward spiral
        float targetR = radBase * (1.0 - 0.58 * aNorm);
        float dCurve = abs(dist - targetR);
        float arcEnv = smoothstep(0.0, 0.12, aNorm) * smoothstep(min(0.98, life * 1.6), max(0.01, life * 1.6 - 0.55), aNorm);
        float fade = sin(clamp(life, 0.0, 1.0) * 3.14159);
        float track = exp(-dCurve * 340.0) * arcEnv * fade;
        float glow  = exp(-dCurve * 55.0) * arcEnv * fade * 0.22;
        float3 eCol = mix(float3(0.32, 0.78, 1.0), float3(0.68, 0.92, 1.0), 1.0 - aNorm);
        col += eCol * (track * 0.95 + glow) * (0.65 + 0.35 * elecF);
    }

    // 2. Solar Proton & Cosmic-Ray Muon Straight Vapor Tracks (GOES >=10 MeV p+)
    for (int j = 0; j < 7; j++) {
        float fj = float(j);
        float period = 5.2 + hash21(float2(fj, 3.1)) * 4.8;
        float tLoc = fmod(time * (0.5 + 0.3 * protonF) + fj * 2.37, period);
        float life = tLoc / period;
        float cyc  = floor((time * (0.5 + 0.3 * protonF) + fj * 2.37) / period);

        float2 orig = float2(
            (hash21(float2(cyc + fj * 9.0, 14.2)) - 0.5) * aspect * 1.5,
            (hash21(float2(cyc + fj * 7.0, 19.8)) - 0.5) * 1.4
        );
        float ang = hash21(float2(cyc + fj, 23.4)) * 6.2831853;
        float2 dVec = float2(cos(ang), sin(ang));
        float len = 0.42 + 0.55 * hash21(float2(cyc + fj, 29.1));

        float2 rel = p - orig;
        float along = dot(rel, dVec);
        float perp  = abs(rel.x * dVec.y - rel.y * dVec.x);
        float headPos = life * len * 1.45;
        if (along > 0.0 && along < headPos && along < len) {
            float vaporNoise = 0.72 + 0.28 * noise2(float2(along * 45.0, fj * 10.0));
            float trailFade = smoothstep(0.0, 0.06, along) * (1.0 - smoothstep(len * 0.7, len, along)) * sin(life * 3.14159);
            float core = exp(-perp * 420.0) * vaporNoise * trailFade;
            float halo = exp(-perp * 65.0) * trailFade * 0.25;
            // Warm horological gold for heavy solar protons, crisp white-violet for muons
            float3 pCol = (j % 3 == 0) ? float3(0.84, 0.76, 1.0) : float3(1.0, 0.82, 0.48);
            col += pCol * (core * 1.15 + halo) * (0.65 + 0.35 * protonF);
        }
    }

    // 3. Expanding Cherenkov / Solar X-Ray Photon Ripples
    for (int k = 0; k < 3; k++) {
        float fk = float(k);
        float phase = fract(time * 0.16 + fk * 0.333);
        float cyc = floor(time * 0.16 + fk * 0.333);
        float2 cPt = float2(
            (hash21(float2(cyc + fk * 5.0, 41.0)) - 0.5) * aspect * 0.9,
            (hash21(float2(cyc + fk * 5.0, 47.0)) - 0.5) * 0.8
        );
        float dR = length(p - cPt);
        float waveR = phase * 0.55;
        float ring = exp(-pow((dR - waveR) / 0.012, 2.0)) * (1.0 - phase) * sin(phase * 3.14159);
        col += float3(0.45, 0.88, 0.96) * ring * 0.36;
    }

    // Gentle vignette for contemplative darkroom focus
    float vig = 1.0 - 0.28 * smoothstep(0.45, 1.45, length(ndc));
    return float4(applyRedNightVision(col * vig, redNV), 1.0);
}

// ---------------- Star Field Shaders (HDR Jewel Core + Optical Diffraction Spikes) ----------------

vertex StarOut starVertex(
    const device StarVertexIn *stars [[buffer(0)]],
    constant FrameUniforms &u [[buffer(1)]],
    constant float *terrainBands [[buffer(2)]],
    uint vid [[vertex_id]]
) {
    StarVertexIn s = stars[vid];
    float3 eqPos = s.eqPosAndMag.xyz;
    float  mag   = s.eqPosAndMag.w;
    float3 rgb   = s.rgbAndPhase.rgb;
    float  phase = s.rgbAndPhase.w;

    float2 viewport = u.viewportTimeMode.xy;
    float  time     = u.viewportTimeMode.z;
    int    mode     = int(u.viewportTimeMode.w + 0.5);
    float  camYaw   = u.camParams.x;
    float  camPitch = u.camParams.y;
    float  camZoom  = max(0.35, u.camParams.z);
    float  fovRad   = u.camParams.w;
    float  latRad   = u.geoTime.x;
    float  lstRad   = u.geoTime.z;
    float  gmstRad  = u.geoTime.w;
    float  sunAlt   = u.sunHorizAndAlt.w;
    float  lp       = u.flagsA.x;
    float  showTer  = u.flagsA.w;
    float  twinkleS = u.flagsB.y;
    float  hasLive  = u.flagsB.z;
    float  earthSat = u.mediaParams.w;

    StarOut out;
    out.retroMode = (mode == 6) ? 1.0 : 0.0;

    float aspect = viewport.x / max(1.0, viewport.y);
    float2 proj = float2(2.0, 2.0);
    float vis = 0.0;
    float altDeg = 90.0;

    if (mode == 0) {
        float3 h = eqToHoriz(eqPos, latRad, lstRad);
        altDeg = asin(clamp(h.y, -1.0, 1.0)) * 57.2957795;

        float horizonFloor = -0.5;
        if (showTer > 0.5) {
            float azDeg = fmod(atan2(h.x, -h.z) * 57.2957795 + 360.0, 360.0);
            int idx = int(floor(azDeg * 2.0)) % 720;
            float maxRidge = -5.0;
            for (int b = 0; b < 5; b++) {
                maxRidge = max(maxRidge, terrainBands[b * 720 + idx]);
            }
            horizonFloor = maxRidge;
        }

        if (altDeg > horizonFloor - 0.12) {
            float vHalf = clamp(fovRad * 0.5 / camZoom, 0.14, 1.15);
            float tanVHalf = tan(vHalf);
            float hHalf = min(2.65, vHalf * aspect);
            float az = atan2(h.x, -h.z);
            float alt = asin(clamp(h.y, -1.0, 1.0));
            float dAz = az - camYaw;
            dAz = atan2(sin(dAz), cos(dAz));
            float dAlt = alt - camPitch;
            if (abs(dAlt) < 1.38 && abs(dAz) < hHalf * 1.08) {
                proj = float2(dAz / hHalf, tan(dAlt) / tanVHalf);
                float nightT = 1.0 - smoothstep(-10.0, 4.0, sunAlt);
                float airmassFade = smoothstep(horizonFloor - 0.05, horizonFloor + 5.0, altDeg);
                vis = nightT * airmassFade * (1.0 - 0.30 * lp * smoothstep(2.2, 6.2, mag));
            }
        }
    } else if (mode == 1 || mode == 2) {
        float isSphere = (mode == 2) ? 1.0 : 0.0;
        float portraitScale = (aspect < 1.0) ? (1.0 / max(0.55, aspect)) : 1.0;
        float camDist = mix(2.75, 4.05, isSphere) * portraitScale / max(0.45, camZoom);
        float pClamped = clamp(camPitch, -1.42, 1.42);
        float3 camPos = camDist * float3(cos(pClamped) * cos(camYaw), sin(pClamped), cos(pClamped) * sin(camYaw));
        float3 fwd = normalize(-camPos);
        float3 right = normalize(cross(fwd, float3(0.0, 1.0, 0.0)));
        float3 up = normalize(cross(right, fwd));

        float cg = cos(gmstRad), sg = sin(gmstRad);
        float ex =  cg * eqPos.x + sg * eqPos.y;
        float ey = -sg * eqPos.x + cg * eqPos.y;
        float3 dir = normalize(float3(ex, eqPos.z, -ey));

        float z = dot(dir, fwd);
        if (z > 0.1) {
            float tanHalf = tan(0.55);
            proj = float2(dot(dir, right) / (z * aspect * tanHalf), dot(dir, up) / (z * tanHalf));
            float b = dot(camPos, dir);
            float c = dot(camPos, camPos) - 1.04 * 1.04;
            bool blocked = (b * b - c) > 0.0 && (-b > 0.0);
            if (mode == 1 && earthSat > 0.5 && hasLive > 0.5) {
                float2 p = float2(proj.x * aspect, proj.y);
                float satScale = 0.88 * min(1.0, aspect) * clamp(camZoom, 0.65, 2.2);
                blocked = length(p / satScale) < 1.02;
            }
            if (!blocked) vis = 0.96;
        }
    } else if (mode == 3) {
        float portraitScale = (aspect < 1.0) ? (1.0 / max(0.55, aspect)) : 1.0;
        float dist = 16.0 * portraitScale / camZoom;
        float pClamped = clamp(camPitch, 0.14, 1.48);
        float3 camPos = dist * float3(cos(pClamped) * cos(camYaw), sin(pClamped), cos(pClamped) * sin(camYaw));
        float3 fwd = normalize(-camPos);
        float3 right = normalize(cross(fwd, float3(0.0, 1.0, 0.0)));
        float3 up = normalize(cross(right, fwd));
        float z = dot(eqPos, fwd);
        if (z > 0.1) {
            proj = float2(dot(eqPos, right) / (z * aspect * 0.55), dot(eqPos, up) / (z * 0.55));
            vis = 0.78;
        }
    } else if (mode == 6) {
        float3 h = eqToHoriz(eqPos, latRad, lstRad);
        if (h.y > 0.0) {
            float crtScale = max(0.55, min(1.0, aspect));
            float r = (1.0 - h.y) * 0.90 * crtScale;
            float2 dir2 = normalize(float2(h.x, -h.z) + 1e-6);
            proj = float2(dir2.x * r / aspect, dir2.y * r);
            vis = 0.96;
        }
    }

    if (vis <= 0.01 || abs(proj.x) > 1.08 || abs(proj.y) > 1.08) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.pointSize = 0.0;
        out.color = float3(0.0);
        out.alpha = 0.0;
        out.spike = 0.0;
        return out;
    }

    float bright = clamp((6.8 - mag) / 8.2, 0.14, 1.0);
    float twinkle = 1.0;
    if (twinkleS > 0.01 && mode == 0) {
        float lowAltBoost = mix(0.28, 0.07, clamp(altDeg / 55.0, 0.0, 1.0));
        twinkle = 1.0 + lowAltBoost * twinkleS * sin(time * (3.2 + fract(phase) * 4.5) + phase * 6.283);
    }

    float starBoost = clamp(u.particleParams.w > 0.1 ? u.particleParams.w : 1.0, 0.5, 1.8);
    float scaleDPI = clamp(viewport.y / 820.0, 1.0, 2.8);
    // Rich HDR dynamic range: Sirius/Rigel/Betelgeuse truly bloom like astronomical jewels
    float pSize = (2.4 + pow(bright, 1.85) * 26.0) * scaleDPI * twinkle * mix(0.85, 1.25, (starBoost - 0.5) / 1.3);

    out.position = float4(proj, 0.0, 1.0);
    out.pointSize = clamp(pSize, 2.2, 48.0);
    out.color = (mode == 6) ? float3(0.32, 1.0, 0.56) : rgb;
    out.alpha = clamp(pow(bright, 0.85) * vis * twinkle * 1.25 * starBoost, 0.14, 1.0);
    out.spike = (mag < 2.35 && mode != 6) ? clamp((2.50 - mag) / 3.2, 0.0, 1.0) : 0.0;
    return out;
}

fragment float4 starFragment(
    StarOut in [[stage_in]],
    float2 pt [[point_coord]],
    constant FrameUniforms &u [[buffer(0)]]
) {
    float2 p = pt * 2.0 - 1.0;
    float r = length(p);
    if (r > 1.0) discard_fragment();

    float core  = exp(-r * r * 22.0);
    float inner = exp(-r * r * 6.5) * 0.68;
    float halo  = exp(-r * r * 2.4) * 0.32;
    float spikes = 0.0;
    if (in.spike > 0.01) {
        // Subtle 4-point optical diffraction spikes on 1st-2nd magnitude jewel stars
        float sx = exp(-abs(p.y) * 28.0) * exp(-abs(p.x) * 2.8);
        float sy = exp(-abs(p.x) * 28.0) * exp(-abs(p.y) * 2.8);
        spikes = (sx + sy) * in.spike * 0.85;
    }

    float lum = core + inner + halo + spikes;
    float3 finalCol = mix(in.color * 1.22, float3(1.0), clamp(core * 0.78, 0.0, 1.0)) * lum;
    finalCol = applyRedNightVision(finalCol, u.flagsB.x);
    return float4(finalCol * in.alpha, clamp(lum * in.alpha, 0.0, 1.0));
}

// ---------------- Constellation & Asterism Line Shader (5-Point Earth Occlusion + Strict Max-Arc Guard) ----------------

vertex LineOut lineVertex(
    const device LineVertexIn *verts [[buffer(0)]],
    constant FrameUniforms &u [[buffer(1)]],
    uint vid [[vertex_id]]
) {
    LineVertexIn v = verts[vid];
    float3 eqA = v.eqPosSelf.xyz;
    float3 eqB = v.eqPosOther.xyz;

    float2 viewport = u.viewportTimeMode.xy;
    int    mode     = int(u.viewportTimeMode.w + 0.5);
    float  camYaw   = u.camParams.x;
    float  camPitch = u.camParams.y;
    float  camZoom  = max(0.35, u.camParams.z);
    float  fovRad   = u.camParams.w;
    float  latRad   = u.geoTime.x;
    float  lstRad   = u.geoTime.z;
    float  gmstRad  = u.geoTime.w;
    float  sunAlt   = u.sunHorizAndAlt.w;
    float  redNV    = u.flagsB.x;

    LineOut out;
    float aspect = viewport.x / max(1.0, viewport.y);
    float2 proj = float2(2.0, 2.0);
    float alpha = 0.0;

    // Hard geometric guard: reject any segment spanning > 26 deg (cos < 0.898) so stray chords are impossible
    if (dot(eqA, eqB) > 0.898) {
        if (mode == 0) {
            float3 hA = eqToHoriz(eqA, latRad, lstRad);
            float3 hB = eqToHoriz(eqB, latRad, lstRad);
            if (hA.y > 0.0 && hB.y > 0.0) {
                float vHalf = clamp(fovRad * 0.5 / camZoom, 0.14, 1.15);
                float tanVHalf = tan(vHalf);
                float hHalf = min(2.65, vHalf * aspect);
                float azA = atan2(hA.x, -hA.z);
                float azB = atan2(hB.x, -hB.z);
                float altA = asin(clamp(hA.y, -1.0, 1.0));
                float altB = asin(clamp(hB.y, -1.0, 1.0));
                float dAzA = atan2(sin(azA - camYaw), cos(azA - camYaw));
                float dAzB = atan2(sin(azB - camYaw), cos(azB - camYaw));
                float dAltA = altA - camPitch;
                float dAltB = altB - camPitch;
                // Strict seam guard: never connect endpoints across the ±pi azimuth wrap boundary
                if (abs(dAltA) < 1.32 && abs(dAltB) < 1.32
                    && abs(dAzA) < hHalf * 1.06 && abs(dAzB) < hHalf * 1.06
                    && abs(dAzA - dAzB) < 1.15) {
                    proj = float2(dAzA / hHalf, tan(dAltA) / tanVHalf);
                    float nightT = 1.0 - smoothstep(-8.0, 4.0, sunAlt);
                    float hMin = min(hA.y, hB.y);
                    alpha = v.color.a * nightT * smoothstep(0.0, 0.10, hMin);
                }
            }
        } else if (mode == 1 || mode == 2) {
            float isSphere = (mode == 2) ? 1.0 : 0.0;
            float portraitScale = (aspect < 1.0) ? (1.0 / max(0.55, aspect)) : 1.0;
            float camDist = mix(2.75, 4.05, isSphere) * portraitScale / max(0.45, camZoom);
            float pClamped = clamp(camPitch, -1.42, 1.42);
            float3 camPos = camDist * float3(cos(pClamped) * cos(camYaw), sin(pClamped), cos(pClamped) * sin(camYaw));
            float3 fwd = normalize(-camPos);
            float3 right = normalize(cross(fwd, float3(0.0, 1.0, 0.0)));
            float3 up = normalize(cross(right, fwd));

            float cg = cos(gmstRad), sg = sin(gmstRad);
            float3 dirA = normalize(float3(cg * eqA.x + sg * eqA.y, eqA.z, -(-sg * eqA.x + cg * eqA.y)));
            float3 dirB = normalize(float3(cg * eqB.x + sg * eqB.y, eqB.z, -(-sg * eqB.x + cg * eqB.y)));

            float zA = dot(dirA, fwd);
            float zB = dot(dirB, fwd);
            if (zA > 0.24 && zB > 0.24) {
                // 5-sample Earth-sphere occlusion test along the entire segment (zero Earth-crossing lines!)
                float c = dot(camPos, camPos) - 1.12 * 1.12;
                bool occluded = false;
                for (int s = 0; s <= 4; s++) {
                    float t = float(s) * 0.25;
                    float3 dS = normalize(mix(dirA, dirB, t));
                    float bS = dot(camPos, dS);
                    if ((bS * bS - c) > 0.0 && (-bS > 0.0)) {
                        occluded = true;
                        break;
                    }
                }
                if (!occluded) {
                    float tanHalf = tan(0.55);
                    proj = float2(dot(dirA, right) / (zA * aspect * tanHalf), dot(dirA, up) / (zA * tanHalf));
                    alpha = v.color.a * 0.65;
                }
            }
        } else if (mode == 6) {
            float3 hA = eqToHoriz(eqA, latRad, lstRad);
            float3 hB = eqToHoriz(eqB, latRad, lstRad);
            if (hA.y > 0.02 && hB.y > 0.02) {
                float crtScale = max(0.55, min(1.0, aspect));
                float r = (1.0 - hA.y) * 0.90 * crtScale;
                float2 dir2 = normalize(float2(hA.x, -hA.z) + 1e-6);
                proj = float2(dir2.x * r / aspect, dir2.y * r);
                alpha = v.color.a * 0.82;
            }
        }
    }

    out.position = float4(proj, 0.0, 1.0);
    float3 col = (mode == 6) ? float3(0.28, 0.94, 0.50) : v.color.rgb;
    out.color = float4(applyRedNightVision(col, redNV), alpha);
    return out;
}

fragment float4 lineFragment(LineOut in [[stage_in]]) {
    if (in.color.a < 0.01) discard_fragment();
    return in.color;
}
"""#
}
