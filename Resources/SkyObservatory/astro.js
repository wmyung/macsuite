// 별빛 관측소 — 천문 계산 (브라우저: window.ASTRO, node: module.exports)
// 근거: Meeus『Astronomical Algorithms』2판(세차 21장, 태양 25장, 달 47장, 대기차 16장),
//       JPL 근사 궤도 요소(Standish, 3000 BC–3000 AD 표 — astroterm 과 같은 값), 행성 밝기 Mallama & Hilton(2018) 근사.
// 좌표 약속: 적도 좌표 벡터 e = (cosδ cosα, cosδ sinα, sinδ).  지평 '월드' 벡터 w = (동, 위, 남)  ← three.js 의 y-위, -z=북.
(function (root) {
  'use strict';
  const D2R = Math.PI / 180, R2D = 180 / Math.PI, TAU = Math.PI * 2;
  const norm360 = (x) => ((x % 360) + 360) % 360;
  const sind = (x) => Math.sin(x * D2R), cosd = (x) => Math.cos(x * D2R);

  const jdOf = (ms) => ms / 86400000 + 2440587.5;            // Date.getTime() → 율리우스일(UT). ΔT 는 아래 tdOf 에서
  // ΔT(초) — Espenak & Meeus 다항식(2005–2050 구간, 그 밖은 간단한 포물선). 달 위치에 약 0.03° 차이
  function deltaT(year) {
    if (year >= 2005 && year < 2050) { const t = year - 2000; return 62.92 + 0.32217 * t + 0.005589 * t * t; }
    const u = (year - 1820) / 100; return -20 + 32 * u * u;
  }
  const tdOf = (jd) => jd + deltaT(2000 + (jd - 2451545) / 365.25) / 86400;
  const centuries = (jd) => (jd - 2451545) / 36525;

  // 그리니치 평균 항성시(도) — Meeus 12.4
  function gmst(jd) {
    const T = centuries(jd);
    return norm360(280.46061837 + 360.98564736629 * (jd - 2451545) + 0.000387933 * T * T - T * T * T / 38710000);
  }
  const obliquity = (T) => 23.4392911 - 0.0130042 * T - 1.64e-7 * T * T + 5.04e-7 * T * T * T;   // 평균 황도 경사(도)

  // 세차 행렬 J2000 → 날짜의 평균 적도 (Meeus 21.2, 3x3 행 우선 배열)
  function precession(T) {
    const as = (x) => (x / 3600) * D2R;
    const z1 = as(2306.2181 * T + 0.30188 * T * T + 0.017998 * T * T * T);
    const z2 = as(2306.2181 * T + 1.09468 * T * T + 0.018203 * T * T * T);
    const th = as(2004.3109 * T - 0.42665 * T * T - 0.041833 * T * T * T);
    const cz = Math.cos(z1), sz = Math.sin(z1), cZ = Math.cos(z2), sZ = Math.sin(z2), ct = Math.cos(th), st = Math.sin(th);
    return [
      cz * ct * cZ - sz * sZ, -sz * ct * cZ - cz * sZ, -st * cZ,
      cz * ct * sZ + sz * cZ, -sz * ct * sZ + cz * cZ, -st * sZ,
      cz * st, -sz * st, ct,
    ];
  }
  const mulMV = (m, v) => [m[0] * v[0] + m[1] * v[1] + m[2] * v[2], m[3] * v[0] + m[4] * v[1] + m[5] * v[2], m[6] * v[0] + m[7] * v[1] + m[8] * v[2]];
  const mulMM = (a, b) => {
    const r = new Array(9);
    for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) r[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
    return r;
  };
  const transpose = (m) => [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]];

  // 날짜 적도 → 지평 월드(동, 위, 남). lat, lst 는 도
  function horizonMatrix(lat, lst) {
    const sp = sind(lat), cp = cosd(lat), sl = sind(lst), cl = cosd(lst);
    // X = ex cosL + ey sinL (자오선 쪽), Y = ex sinL - ey cosL (서쪽), Z = ez
    // 동 = -Y, 위 = cosφ X + sinφ Z, 남 = -(cosφ Z - sinφ X)
    return [
      -sl, cl, 0,
      cp * cl, cp * sl, sp,
      sp * cl, sp * sl, -cp,
    ];
  }
  const vecRD = (raDeg, decDeg) => { const c = cosd(decDeg); return [c * cosd(raDeg), c * sind(raDeg), sind(decDeg)]; };
  const rdOf = (v) => { const r = Math.hypot(v[0], v[1], v[2]); return [norm360(Math.atan2(v[1], v[0]) * R2D), Math.asin(v[2] / r) * R2D]; };
  // 월드 벡터 → [방위각(북에서 동쪽으로), 고도]
  const azAlt = (w) => { const r = Math.hypot(w[0], w[1], w[2]); return [norm360(Math.atan2(w[0], -w[2]) * R2D), Math.asin(w[1] / r) * R2D]; };
  const worldOf = (az, alt) => [cosd(alt) * sind(az), sind(alt), -cosd(alt) * cosd(az)];
  // 대기차(도): 참 고도 h → 겉보기 고도 증가량 (Sæmundsson, 기온 10°C·1010 hPa)
  const refraction = (h) => (h < -1.9 ? 0 : 1.02 / Math.tan((h + 10.3 / (h + 5.11)) * D2R) / 60);

  // 고유운동: J2000 위치에 (연-2000) 만큼 (mas/yr, pmRA 는 cosδ 이미 곱한 값이 아닌 ybsc5 의 μα·cosδ? → ybsc5 는 arcsec/yr 로 μα(대원 기준)) 적용
  function properMotion(ra, dec, pmra, pmde, years) {
    const c = Math.max(cosd(dec), 1e-6);
    return [ra + (pmra / 3.6e6) * years / c, dec + (pmde / 3.6e6) * years];
  }

  // ---------- 태양 (Meeus 25장, 정확도 약 0.01°) ----------
  function sunEcl(T) {                                   // 날짜 기준 겉보기 황경(도), 거리(AU)
    const L0 = 280.46646 + 36000.76983 * T + 0.0003032 * T * T;
    const M = 357.52911 + 35999.05029 * T - 0.0001537 * T * T;
    const e = 0.016708634 - 0.000042037 * T - 0.0000001267 * T * T;
    const C = (1.914602 - 0.004817 * T - 0.000014 * T * T) * sind(M) + (0.019993 - 0.000101 * T) * sind(2 * M) + 0.000289 * sind(3 * M);
    const tl = L0 + C, v = M + C;
    const R = (1.000001018 * (1 - e * e)) / (1 + e * cosd(v));
    const Om = 125.04 - 1934.136 * T;
    return { lon: norm360(tl - 0.00569 - 0.00478 * sind(Om)), lat: 0, dist: R, trueLon: norm360(tl), eps: obliquity(T) + 0.00256 * cosd(Om) };
  }
  function eclToEq(lon, lat, eps) {
    const cb = cosd(lat), x = cb * cosd(lon), y = cb * sind(lon), z = sind(lat), ce = cosd(eps), se = sind(eps);
    return [x, y * ce - z * se, y * se + z * ce];
  }

  // ---------- 달 (Meeus 47장: 47.A 앞 50항·47.B 앞 30항, 정확도 약 0.01–0.02°) ----------
  const MOON_LR = [   // D M M' F  Σl(1e-6 도)  Σr(1e-3 km)
    [0, 0, 1, 0, 6288774, -20905355], [2, 0, -1, 0, 1274027, -3699111], [2, 0, 0, 0, 658314, -2955968], [0, 0, 2, 0, 213618, -569925],
    [0, 1, 0, 0, -185116, 48888], [0, 0, 0, 2, -114332, -3149], [2, 0, -2, 0, 58793, 246158], [2, -1, -1, 0, 57066, -152138],
    [2, 0, 1, 0, 53322, -170733], [2, -1, 0, 0, 45758, -204586], [0, 1, -1, 0, -40923, -129620], [1, 0, 0, 0, -34720, 108743],
    [0, 1, 1, 0, -30383, 104755], [2, 0, 0, -2, 15327, 10321], [0, 0, 1, 2, -12528, 0], [0, 0, 1, -2, 10980, 79661],
    [4, 0, -1, 0, 10675, -34782], [0, 0, 3, 0, 10034, -23210], [4, 0, -2, 0, 8548, -21636], [2, 1, -1, 0, -7888, 24208],
    [2, 1, 0, 0, -6766, 30824], [1, 0, -1, 0, -5163, -8379], [1, 1, 0, 0, 4987, -16675], [2, -1, 1, 0, 4036, -12831],
    [2, 0, 2, 0, 3994, -10445], [4, 0, 0, 0, 3861, -11650], [2, 0, -3, 0, 3665, 14403], [0, 1, -2, 0, -2689, -7003],
    [2, 0, -1, 2, -2602, 0], [2, -1, -2, 0, 2390, 10056], [1, 0, 1, 0, -2348, 6322], [2, -2, 0, 0, 2236, -9884],
    [0, 1, 2, 0, -2120, 5751], [0, 2, 0, 0, -2069, 0], [2, -2, -1, 0, 2048, -4950], [2, 0, 1, -2, -1773, 4130],
    [2, 0, 0, 2, -1595, 0], [4, -1, -1, 0, 1215, -3958], [0, 0, 2, 2, -1110, 0], [3, 0, -1, 0, -892, 3258],
    [2, 1, 1, 0, -810, 2616], [4, -1, -2, 0, 759, -1897], [0, 2, -1, 0, -713, -2117], [2, 2, -1, 0, -700, 2354],
    [2, 1, -2, 0, 691, 0], [2, -1, 0, -2, 596, 0], [4, 0, 1, 0, 549, -1423], [0, 0, 4, 0, 537, -1117],
    [4, -1, 0, 0, 520, -1571], [1, 0, -2, 0, -487, -1739],
  ];
  const MOON_B = [    // D M M' F  Σb(1e-6 도)
    [0, 0, 0, 1, 5128122], [0, 0, 1, 1, 280602], [0, 0, 1, -1, 277693], [2, 0, 0, -1, 173237], [2, 0, -1, 1, 55413],
    [2, 0, -1, -1, 46271], [2, 0, 0, 1, 32573], [0, 0, 2, 1, 17198], [2, 0, 1, -1, 9266], [0, 0, 2, -1, 8822],
    [2, -1, 0, -1, 8216], [2, 0, -2, -1, 4324], [2, 0, 1, 1, 4200], [2, 1, 0, -1, -3359], [2, -1, -1, 1, 2463],
    [2, -1, 0, 1, 2211], [2, -1, -1, -1, 2065], [0, 1, -1, -1, -1870], [4, 0, -1, -1, 1828], [0, 1, 0, 1, -1794],
    [0, 0, 0, 3, -1749], [0, 1, -1, 1, -1565], [1, 0, 0, 1, -1491], [0, 1, 1, 1, -1475], [0, 1, 1, -1, -1410],
    [0, 1, 0, -1, -1344], [1, 0, 0, -1, -1335], [0, 0, 3, 1, 1107], [4, 0, 0, -1, 1021], [4, 0, -1, 1, 833],
  ];
  function moonEcl(T) {                                   // 날짜 기준 황경·황위(도), 지구 중심 거리(km) — 장동 미포함(평균 분점)
    const T2 = T * T, T3 = T2 * T, T4 = T3 * T;
    const Lp = 218.3164477 + 481267.88123421 * T - 0.0015786 * T2 + T3 / 538841 - T4 / 65194000;
    const D = 297.8501921 + 445267.1114034 * T - 0.0018819 * T2 + T3 / 545868 - T4 / 113065000;
    const M = 357.5291092 + 35999.0502909 * T - 0.0001536 * T2 + T3 / 24490000;
    const Mp = 134.9633964 + 477198.8675055 * T + 0.0087414 * T2 + T3 / 69699 - T4 / 14712000;
    const F = 93.272095 + 483202.0175233 * T - 0.0036539 * T2 - T3 / 3526000 + T4 / 863310000;
    const A1 = 119.75 + 131.849 * T, A2 = 53.09 + 479264.29 * T, A3 = 313.45 + 481266.484 * T;
    const E = 1 - 0.002516 * T - 0.0000074 * T2;
    let sl = 0, sr = 0, sb = 0;
    for (const [d, m, mp, f, l, r] of MOON_LR) {
      const a = d * D + m * M + mp * Mp + f * F, k = m === 0 ? 1 : (Math.abs(m) === 1 ? E : E * E);
      sl += l * k * sind(a); sr += r * k * cosd(a);
    }
    for (const [d, m, mp, f, b] of MOON_B) {
      const k = m === 0 ? 1 : (Math.abs(m) === 1 ? E : E * E);
      sb += b * k * sind(d * D + m * M + mp * Mp + f * F);
    }
    sl += 3958 * sind(A1) + 1962 * sind(Lp - F) + 318 * sind(A2);
    sb += -2235 * sind(Lp) + 382 * sind(A3) + 175 * sind(A1 - F) + 175 * sind(A1 + F) + 127 * sind(Lp - Mp) - 115 * sind(Lp + Mp);
    return { lon: norm360(Lp + sl / 1e6), lat: sb / 1e6, dist: 385000.56 + sr / 1000 };
  }

  // ---------- 행성 (JPL 근사 요소, J2000 황도 기준 일심 좌표, AU) ----------
  // [a, e, I, L, ϖ(근일점 경도), Ω] 와 세기당 변화율, 목성~해왕성 보정 b c s f
  const PL = {
    mercury: [[0.38709843, 0.20563661, 7.00559432, 252.25166724, 77.45771895, 48.33961819], [0, 0.00002123, -0.00590158, 149472.67486623, 0.15940013, -0.12214182]],
    venus: [[0.72332102, 0.00676399, 3.39777545, 181.9797085, 131.76755713, 76.67261496], [-0.00000026, -0.00005107, 0.00043494, 58517.8156026, 0.05679648, -0.27274174]],
    earth: [[1.00000018, 0.01673163, -0.00054346, 100.46691572, 102.93005885, -5.11260389], [-0.00000003, -0.00003661, -0.01337178, 35999.37306329, 0.3179526, -0.24123856]],
    mars: [[1.52371243, 0.09336511, 1.85181869, -4.56813164, -23.91744784, 49.71320984], [0.00000097, 0.00009149, -0.00724757, 19140.29934243, 0.45223625, -0.26852431]],
    jupiter: [[5.20248019, 0.0485359, 1.29861416, 34.33479152, 14.27495244, 100.29282654], [-0.00002864, 0.00018026, -0.00322699, 3034.90371757, 0.18199196, 0.13024619], [-0.00012452, 0.0606406, -0.35635438, 38.35125]],
    saturn: [[9.54149883, 0.05550825, 2.49424102, 50.07571329, 92.86136063, 113.63998702], [-0.00003065, -0.00032044, 0.00451969, 1222.11494724, 0.54179478, -0.25015002], [0.00025899, -0.13434469, 0.87320147, 38.35125]],
    uranus: [[19.18797948, 0.0468574, 0.77298127, 314.20276625, 172.43404441, 73.96250215], [-0.00020455, -0.0000155, -0.00180155, 428.49512595, 0.09266985, 0.05739699], [0.00058331, -0.97731848, 0.17689245, 7.67025]],
    neptune: [[30.06952752, 0.00895439, 1.7700552, 304.22289287, 46.68158724, 131.78635853], [0.00006447, 0.00000818, 0.000224, 218.46515314, 0.01009938, -0.00606302], [-0.00041348, 0.68346318, -0.10162547, 7.67025]],
    pluto: [[39.48211675, 0.2488273, 17.14001206, 238.92903833, 224.06891629, 110.30393684], [-0.00031596, 0.0000517, 0.00004818, 145.20780515, -0.04062942, -0.01183482]],   // 1800~2050 표
  };
  function helio(name, T) {
    const [el, rt, ex] = PL[name];
    const a = el[0] + rt[0] * T, e = el[1] + rt[1] * T, I = el[2] + rt[2] * T, L = el[3] + rt[3] * T, w = el[4] + rt[4] * T, O = el[5] + rt[5] * T;
    let M = L - w;
    if (ex) M += ex[0] * T * T + ex[1] * cosd(ex[3] * T) + ex[2] * sind(ex[3] * T);
    M = ((norm360(M) + 180) % 360) - 180;
    const Mr = M * D2R;
    let E = Mr + e * Math.sin(Mr);
    for (let i = 0; i < 8; i++) E -= (E - e * Math.sin(E) - Mr) / (1 - e * Math.cos(E));
    const xp = a * (Math.cos(E) - e), yp = a * Math.sqrt(1 - e * e) * Math.sin(E);
    const om = (w - O) * D2R, Or = O * D2R, Ir = I * D2R;
    const co = Math.cos(om), so = Math.sin(om), cO = Math.cos(Or), sO = Math.sin(Or), cI = Math.cos(Ir), sI = Math.sin(Ir);
    return [
      (co * cO - so * sO * cI) * xp + (-so * cO - co * sO * cI) * yp,
      (co * sO + so * cO * cI) * xp + (-so * sO + co * cO * cI) * yp,
      so * sI * xp + co * sI * yp,
    ];
  }
  // 궤도 그리기용: 한 바퀴 점(일심 황도 J2000, AU)
  function orbitPoints(name, T, n) {
    const [el, rt] = PL[name];
    const a = el[0] + rt[0] * T, e = el[1] + rt[1] * T, I = el[2] + rt[2] * T, w = el[4] + rt[4] * T, O = el[5] + rt[5] * T;
    const om = (w - O) * D2R, Or = O * D2R, Ir = I * D2R;
    const co = Math.cos(om), so = Math.sin(om), cO = Math.cos(Or), sO = Math.sin(Or), cI = Math.cos(Ir), sI = Math.sin(Ir);
    const pts = [];
    for (let i = 0; i <= n; i++) {
      const E = (i / n) * TAU, xp = a * (Math.cos(E) - e), yp = a * Math.sqrt(1 - e * e) * Math.sin(E);
      pts.push([(co * cO - so * sO * cI) * xp + (-so * cO - co * sO * cI) * yp, (co * sO + so * cO * cI) * xp + (-so * sO + co * cO * cI) * yp, so * sI * xp + co * sI * yp]);
    }
    return pts;
  }
  const EPS0 = 23.4392911;
  const eclJ2000ToEq = (v) => { const ce = cosd(EPS0), se = sind(EPS0); return [v[0], v[1] * ce - v[2] * se, v[1] * se + v[2] * ce]; };

  const MAG = {   // 행성 밝기: r(태양 거리), d(지구 거리), i(위상각, 도)
    mercury: (r, d, i) => -0.613 + 5 * Math.log10(r * d) + 6.328e-2 * i - 1.6336e-3 * i ** 2 + 3.3644e-5 * i ** 3 - 3.4265e-7 * i ** 4 + 1.6893e-9 * i ** 5 - 3.0334e-12 * i ** 6,
    venus: (r, d, i) => (i < 163.7 ? -4.384 - 1.044e-3 * i + 3.687e-4 * i ** 2 - 2.814e-6 * i ** 3 + 8.938e-9 * i ** 4 : 236.05828 - 2.81914 * i + 8.39034e-3 * i ** 2) + 5 * Math.log10(r * d),
    mars: (r, d, i) => -1.601 + 5 * Math.log10(r * d) + 2.267e-2 * i - 1.302e-4 * i ** 2,
    jupiter: (r, d, i) => -9.395 + 5 * Math.log10(r * d) + 3.7e-4 * i + 6.16e-4 * i ** 2,
    saturn: (r, d, i) => -8.914 + 5 * Math.log10(r * d) + 0.026 * i - 1.0,     // 고리 효과를 평균(-1.0)으로 근사
    uranus: (r, d, i) => -7.11 + 5 * Math.log10(r * d) + 6.587e-3 * i,
    neptune: (r, d) => -7.0 + 5 * Math.log10(r * d),
    pluto: (r, d) => -0.95 + 5 * Math.log10(r * d),     // JPL Horizons 겉보기 밝기에 맞춤(1990·2015·2026·2045 대조 ±0.05)
  };
  const RADIUS_KM = { sun: 695700, moon: 1737.4, mercury: 2439.7, venus: 6051.8, mars: 3389.5, jupiter: 69911, saturn: 58232, uranus: 25362, neptune: 24622, pluto: 1188.3 };
  const AU_KM = 149597870.7, C_AU_D = 173.1446327;
  const PLANETS = ['mercury', 'venus', 'mars', 'jupiter', 'saturn', 'uranus', 'neptune'];
  const DWARFS = ['pluto'];    // 왜행성: 위치·정보만(하늘에 점으로 그리지 않고, 오늘 밤 목록·태양계 장면에도 넣지 않음)

  // ---------- 한 순간의 하늘 상태 ----------
  // ms: Date.getTime(), lat/lon: 도(동경 +), 결과의 모든 벡터는 '날짜 적도' 단위 벡터, world 는 지평 월드
  function compute(ms, lat, lon) {
    const jd = jdOf(ms), jde = tdOf(jd), T = centuries(jde);
    const lst = norm360(gmst(jd) + lon);
    const P = precession(T), Hm = horizonMatrix(lat, lst), M = mulMM(Hm, P);
    const eps = obliquity(T);
    const out = { jd, jde, T, lst, gmst: gmst(jd), P, H: Hm, M, eps, lat, lon, bodies: {} };

    // 관측자 위치(지구 반지름 단위, 날짜 적도) — 달 시차용 (WGS84 근사)
    const f = 1 / 298.257, u = Math.atan((1 - f) * Math.tan(lat * D2R));
    const rc = Math.cos(u), rs = (1 - f) * Math.sin(u);
    const obs = [rc * cosd(lst), rc * sind(lst), rs];

    // 태양
    const s = sunEcl(T), sEq = eclToEq(s.lon, 0, s.eps);
    out.bodies.sun = { id: 'sun', eq: sEq, dist: s.dist, mag: -26.74, radiusDeg: Math.atan(RADIUS_KM.sun / (s.dist * AU_KM)) * R2D };
    // 달 (지구 중심 → 관측자 중심)
    const m = moonEcl(T), mEqG = eclToEq(m.lon, m.lat, eps);
    const RE = 6378.14, mv = [mEqG[0] * m.dist / RE - obs[0], mEqG[1] * m.dist / RE - obs[1], mEqG[2] * m.dist / RE - obs[2]];
    const mdist = Math.hypot(mv[0], mv[1], mv[2]) * RE, mEq = [mv[0] * RE / mdist, mv[1] * RE / mdist, mv[2] * RE / mdist];
    const elong = Math.acos(Math.max(-1, Math.min(1, mEqG[0] * sEq[0] + mEqG[1] * sEq[1] + mEqG[2] * sEq[2]))) * R2D;
    const phaseAng = Math.atan2(s.dist * AU_KM * sind(elong), m.dist - s.dist * AU_KM * cosd(elong)) * R2D;   // Meeus 48.3
    const illum = (1 + cosd(phaseAng)) / 2;
    const waxing = norm360(m.lon - s.lon) < 180;
    out.bodies.moon = {
      id: 'moon', eq: mEq, eqGeo: mEqG, dist: mdist, distGeo: m.dist, illum, phaseAngle: phaseAng, elong, waxing,
      age: norm360(m.lon - s.lon) / 360 * 29.530588853, lon: m.lon, lat: m.lat,
      mag: -12.73 + 0.026 * Math.abs(phaseAng) + 4e-9 * phaseAng ** 4, radiusDeg: Math.asin(RADIUS_KM.moon / mdist) * R2D,
    };
    // 행성 (빛 시간 한 번 보정)
    const earthH = helio('earth', T);
    out.earthHelio = earthH;
    out.helio = {};
    for (const p of [...PLANETS, ...DWARFS]) {
      let h = helio(p, T), g = [h[0] - earthH[0], h[1] - earthH[1], h[2] - earthH[2]];
      let d = Math.hypot(g[0], g[1], g[2]);
      h = helio(p, T - d / C_AU_D / 36525);
      g = [h[0] - earthH[0], h[1] - earthH[1], h[2] - earthH[2]];
      d = Math.hypot(g[0], g[1], g[2]);
      const r = Math.hypot(h[0], h[1], h[2]), R = Math.hypot(earthH[0], earthH[1], earthH[2]);
      const ia = Math.acos(Math.max(-1, Math.min(1, (r * r + d * d - R * R) / (2 * r * d)))) * R2D;
      const eqJ = eclJ2000ToEq([g[0] / d, g[1] / d, g[2] / d]);
      out.helio[p] = h;
      out.bodies[p] = {
        id: p, eq: mulMV(P, eqJ), dist: d, r, phaseAngle: ia, illum: (1 + cosd(ia)) / 2, mag: MAG[p](r, d, ia),
        radiusDeg: Math.atan(RADIUS_KM[p] / (d * AU_KM)) * R2D,
      };
    }
    for (const k in out.bodies) {
      const b = out.bodies[k];
      b.world = mulMV(Hm, b.eq);
      const [az, alt] = azAlt(b.world);
      b.az = az; b.alt = alt;
      [b.ra, b.dec] = rdOf(b.eq);
    }
    return out;
  }

  // 별 하나(J2000 단위 벡터)의 월드 벡터
  const starWorld = (state, v) => mulMV(state.M, v);

  // 뜨고 지는 시각: 고도 함수 altFn(ms) 를 10분 간격으로 훑어 h0 를 지나는 때를 이분법으로 (밀리초)
  function riseSet(altFn, startMs, h0, hours = 24) {
    const step = 10 * 60000, res = { rise: null, set: null, transit: null, maxAlt: -90 };
    let pt = startMs, prev = altFn(startMs);          // pt, prev: 마지막으로 h0 와 '같지 않았던' 표본(접하기만 하면 교차로 치지 않음)
    for (let t = startMs + step; t <= startMs + hours * 3600000; t += step) {
      const a = altFn(t);
      if (a > res.maxAlt) { res.maxAlt = a; res.transit = t; }
      if (a === h0) continue;
      if (prev !== h0 && (prev < h0) !== (a < h0)) {
        let lo = pt, hi = t; const below = prev < h0;
        for (let i = 0; i < 20; i++) { const mid = (lo + hi) / 2; if ((altFn(mid) < h0) === below) lo = mid; else hi = mid; }
        const when = (lo + hi) / 2;
        if (a > prev) { if (res.rise === null) res.rise = when; } else if (res.set === null) res.set = when;
      }
      prev = a; pt = t;
    }
    return res;
  }

  // B-V 색지수 → 표면 온도(K) (Ballesteros 2012) → sRGB (0..1)
  function bvToTemp(bv) { return 4600 * (1 / (0.92 * bv + 1.7) + 1 / (0.92 * bv + 0.62)); }
  function tempToRGB(K) {
    const t = K / 100;
    let r, g, b;
    if (t <= 66) { r = 255; g = 99.4708025861 * Math.log(t) - 161.1195681661; b = t <= 19 ? 0 : 138.5177312231 * Math.log(t - 10) - 305.0447927307; }
    else { r = 329.698727446 * Math.pow(t - 60, -0.1332047592); g = 288.1221695283 * Math.pow(t - 60, -0.0755148492); b = 255; }
    const c = (x) => Math.max(0, Math.min(255, x)) / 255;
    return [c(r), c(g), c(b)];
  }

  // 달 모양 이름
  function moonPhaseName(m, ko) {
    const a = m.age, L = (k, e) => (ko ? k : e);
    if (a < 1.0 || a > 28.5) return L('삭 (그믐 끝)', 'New Moon');
    if (a < 6.4) return L('초승달', 'Waxing Crescent');
    if (a < 8.4) return L('상현달', 'First Quarter');
    if (a < 13.8) return L('차오르는 달', 'Waxing Gibbous');
    if (a < 15.8) return L('보름달', 'Full Moon');
    if (a < 21.1) return L('기우는 달', 'Waning Gibbous');
    if (a < 23.1) return L('하현달', 'Last Quarter');
    return L('그믐달', 'Waning Crescent');
  }

  const API = {
    D2R, R2D, norm360, sind, cosd, jdOf, tdOf, deltaT, centuries, gmst, obliquity, precession, horizonMatrix, mulMV, mulMM, transpose,
    vecRD, rdOf, azAlt, worldOf, refraction, properMotion, sunEcl, moonEcl, eclToEq, helio, orbitPoints, eclJ2000ToEq,
    compute, starWorld, riseSet, bvToTemp, tempToRGB, moonPhaseName, PLANETS, DWARFS, RADIUS_KM, AU_KM, EPS0,
  };
  if (typeof module !== 'undefined' && module.exports) module.exports = API;
  else root.ASTRO = API;
})(typeof window !== 'undefined' ? window : globalThis);
