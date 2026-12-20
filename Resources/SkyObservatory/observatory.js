// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors
// Real-time 3D Sky Observatory renderer for MacSuite Live Wallpaper, Screen Saver & Settings Preview.
// Powered by offline scientific data (Yale Bright Star Catalog, IAU constellations, NASA Blue/Black Marble, LRO Moon, ESA Gaia Milky Way).

import * as THREE from './three.js';

(function () {
  'use strict';

  const A = window.ASTRO;
  if (!A || !THREE) {
    try { window.webkit?.messageHandlers?.skyReady?.postMessage({ ready: false }); } catch (_) {}
    return;
  }

  const D2R = Math.PI / 180;
  const R2D = 180 / Math.PI;
  const clamp = (x, a, b) => (x < a ? a : x > b ? b : x);
  const finiteOr = (v, fb) => {
    if (v === '' || v == null) return fb;
    const n = Number(v);
    return Number.isFinite(n) ? n : fb;
  };
  const finiteOrNull = (v) => {
    if (v === '' || v == null) return null;
    const n = Number(v);
    return Number.isFinite(n) ? n : null;
  };
  const lerp = (a, b, t) => a + (b - a) * t;
  const smooth = (a, b, x) => {
    const t = clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
  };
  const m4 = (m) => new THREE.Matrix4().set(m[0], m[1], m[2], 0, m[3], m[4], m[5], 0, m[6], m[7], m[8], 0, 0, 0, 0, 1);
  const fixedGroup = () => { const g = new THREE.Group(); g.matrixAutoUpdate = false; return g; };
  const setMat = (o, m) => { o.matrix.copy(m4(m)); o.matrixWorldNeedsUpdate = true; };
  const SM = [1, 0, 0, 0, 0, 1, 0, -1, 0];
  const toV3 = (a) => new THREE.Vector3(a[0], a[1], a[2]);
  const SPH = 40;

  const PCOL = {
    mercury: [0.85, 0.83, 0.80],
    venus: [1.0, 0.96, 0.86],
    mars: [1.0, 0.62, 0.44],
    jupiter: [1.0, 0.92, 0.80],
    saturn: [0.98, 0.90, 0.70],
    uranus: [0.68, 0.94, 0.98],
    neptune: [0.56, 0.72, 1.0],
    sun: [1.0, 0.92, 0.65],
    moon: [0.92, 0.94, 0.98],
  };

  const PNAME = {
    sun: ['태양', 'Sun'],
    moon: ['달', 'Moon'],
    mercury: ['수성', 'Mercury'],
    venus: ['금성', 'Venus'],
    mars: ['화성', 'Mars'],
    jupiter: ['목성', 'Jupiter'],
    saturn: ['토성', 'Saturn'],
    uranus: ['천왕성', 'Uranus'],
    neptune: ['해왕성', 'Neptune'],
  };

  const LP = {
    rural: [6.4, 1.0, 0.08],
    suburb: [5.2, 0.5, 0.42],
    city: [3.8, 0.14, 0.9],
  };

  const CYCLE_ORDER = ['ground', 'earth', 'space'];

  const CFG = {
    mode: 'ground',          // 'ground' | 'space' | 'earth' | 'cycle'
    lang: 'ko',              // 'ko' | 'en'
    lat: 37.5665,
    lon: 126.9780,
    locationName: '서울',
    landscape: 'hills',      // 'hills' | 'city' | 'sea' | 'none'
    lightPollution: 'suburb',// 'rural' | 'suburb' | 'city'
    showConstellations: true,
    showLabels: true,
    showMilkyWay: true,
    showAtmosphere: true,
    showPlanets: true,
    showHorizon: true,
    showObserverMarker: true,
    showHUD: false,
    autoDrift: true,
    interactive: false,
    fps: 24,
    azimuth: 180,
    altitude: 24,
    fov: 72,
    earthDistance: 3.25,
    earthTheta: null,
    earthPhi: null,
    spaceDistance: 14.5,
    spaceTheta: null,
    spacePhi: null,
    moonScale: 2.2,
    cycleIntervalSec: 180,
    timeScale: 1,
    snapshotMode: false,
  };

  let activeMode = 'ground';
  let cycleIndex = 0;
  let lastCycleAt = Date.now();
  let cycleFadeTimer = null;
  let userPaused = false;
  let paused = false;
  let contextLost = false;
  let ready = false;
  let readyNotified = false;
  let loadedTexSuccess = 0;
  let texFailed = false;
  const REQUIRED_TEX = 4;

  let VW = Math.max(1, window.innerWidth);
  let VH = Math.max(1, window.innerHeight);

  const stageEl = document.getElementById('stage');
  const canvas = document.getElementById('view');
  const labelsEl = document.getElementById('labels');
  const hudEl = document.getElementById('hud');
  const hudClock = document.getElementById('hudClock');
  const hudDate = document.getElementById('hudDate');
  const hudMode = document.getElementById('hudMode');
  const hudPlace = document.getElementById('hudPlace');
  const hudSky = document.getElementById('hudSky');
  const fallbackEl = document.getElementById('fallback');

  const initSnapshotParam = (() => {
    try { return new URLSearchParams(window.location.search).get('snapshot') === '1'; } catch (_) { return false; }
  })();
  let renderer = null;
  try {
    renderer = new THREE.WebGLRenderer({
      canvas,
      antialias: true,
      preserveDrawingBuffer: initSnapshotParam,
      powerPreference: 'default',
    });
  } catch (err) {
    renderer = null;
  }

  if (!renderer) {
    fallbackEl.classList.add('show');
    notifyReady(false);
    return;
  }

  const PR = () => Math.min(window.devicePixelRatio || 1, 2);
  renderer.setPixelRatio(PR());
  renderer.autoClear = true;
  renderer.setClearColor(0x02040a, 1);

  canvas.addEventListener('webglcontextlost', (e) => {
    e.preventDefault();
    contextLost = true;
    paused = true;
    rescheduleRenderLoop();
    notifyReady(false);
  }, false);
  canvas.addEventListener('webglcontextrestored', () => {
    contextLost = false;
    paused = userPaused;
    dirty = true;
    if (ready && !paused && isPeriodicMode()) {
      renderFrame(performance.now(), 0);
    }
    rescheduleRenderLoop();
  }, false);

  function notifyReady(ok) {
    if (readyNotified) return;
    readyNotified = true;
    try {
      window.webkit?.messageHandlers?.skyReady?.postMessage({ ready: !!ok });
    } catch (_) {}
  }

  const texLoader = new THREE.TextureLoader();
  function loadTex(url, srgb) {
    const t = texLoader.load(
      url,
      () => {
        loadedTexSuccess++;
        dirty = true;
        if (ready && !paused && isPeriodicMode()) {
          renderFrame(performance.now(), 0);
        }
        checkAllReady();
      },
      undefined,
      () => {
        texFailed = true;
        notifyReady(false);
      }
    );
    t.generateMipmaps = false;
    t.minFilter = THREE.LinearFilter;
    t.magFilter = THREE.LinearFilter;
    if (srgb) t.colorSpace = THREE.SRGBColorSpace;
    return t;
  }

  const TEX = {
    earth: loadTex('tex/earth.jpg', true),
    night: loadTex('tex/night.jpg', true),
    mw: loadTex('tex/milkyway.jpg', true),
    moon: loadTex('tex/moon.jpg', true),
  };

  let STARS = null;
  let CONS = [];
  let ASTERS = [];
  let DSOS = [];
  const NAMED = { list: [], byI: new Map() };
  let ST = null;
  let eclBuiltFor = 0;
  let dirty = true;
  let visibleHighlights = { planets: [], cons: [], stars: [], dsos: [] };

  // Supplemental catalog metadata (distance in light-years & category) for iconic Messier/NGC landmarks.
  // Standard public astronomical catalog facts; merged cleanly with bundled data/const.json DSO entries.
  const DSO_META = {
    M31: { kind: 'galaxy', ly: 2540000 },
    M42: { kind: 'nebula', ly: 1344 },
    M45: { kind: 'cluster', ly: 444 },
    M44: { kind: 'cluster', ly: 577 },
    M13: { kind: 'cluster', ly: 22200 },
    M8: { kind: 'nebula', ly: 4100 },
    M57: { kind: 'nebula', ly: 2570 },
    M27: { kind: 'nebula', ly: 1360 },
    M51: { kind: 'galaxy', ly: 31000000 },
    M81: { kind: 'galaxy', ly: 11800000 },
    M22: { kind: 'cluster', ly: 10600 },
    'NGC 869/884': { kind: 'cluster', ly: 7500 },
    'NGC 5139': { kind: 'cluster', ly: 17000 },
    LMC: { kind: 'galaxy', ly: 163000 },
    SMC: { kind: 'galaxy', ly: 200000 },
  };
  const EXTRA_DSOS = [
    ['M1', '게 성운', 'Crab Nebula', 83.6331, 22.0145, 8.4, 'nebula', 6500],
    ['M16', '독수리 성운', 'Eagle Nebula', 274.700, -13.807, 6.0, 'nebula', 5700],
    ['M20', '삼렬 성운', 'Trifid Nebula', 270.675, -23.030, 6.3, 'nebula', 4100],
    ['M33', '삼각형자리 은하', 'Triangulum Galaxy', 23.4621, 30.6599, 5.7, 'galaxy', 2730000],
    ['M104', '솜브레로 은하', 'Sombrero Galaxy', 189.9976, -11.6231, 8.0, 'galaxy', 31100000],
    ['NGC 3372', '용골자리 성운', 'Carina Nebula', 161.265, -59.867, 1.0, 'nebula', 8500],
    ['M7', '프톨레마이오스 성단', 'Ptolemy Cluster', 268.467, -34.793, 3.3, 'cluster', 980],
    ['M6', '나비 성단', 'Butterfly Cluster', 265.083, -32.217, 4.2, 'cluster', 1600],
  ];

  // Simulated clock (defaults to live wall clock; supports timeScale >= 1)
  let simAnchorWall = Date.now();
  let simAnchorMs = simAnchorWall;
  function currentSimMs() {
    const nowWall = Date.now();
    if (CFG.timeScale === 1) return nowWall;
    return simAnchorMs + (nowWall - simAnchorWall) * CFG.timeScale;
  }

  const sv = (i) => [STARS.v[i * 3], STARS.v[i * 3 + 1], STARS.v[i * 3 + 2]];
  const L = (ko, en) => (CFG.lang === 'en' ? en : ko);
  const bodyName = (id) => L(PNAME[id][0], PNAME[id][1]);
  const conName = (c) => (CFG.lang === 'en' ? c.en : c.ko);

  function setStarEpoch(year) {
    if (STARS.epoch != null && Math.abs(year - STARS.epoch) < 5) return false;
    STARS.epoch = year;
    const yrs = year + 0.5 - 2000;
    for (let i = 0; i < STARS.n; i++) {
      const [ra, de] = A.properMotion(STARS.ra[i], STARS.dec[i], STARS.pmra[i], STARS.pmde[i], yrs);
      STARS.v.set(A.vecRD(ra, de), i * 3);
    }
    return true;
  }

  function updateCentroids() {
    for (const c of CONS) {
      let x = 0, y = 0, z = 0;
      for (const i of c.set) {
        x += STARS.v[i * 3];
        y += STARS.v[i * 3 + 1];
        z += STARS.v[i * 3 + 2];
      }
      const r = Math.hypot(x, y, z) || 1;
      c.cen = [x / r, y / r, z / r];
    }
    for (const a of ASTERS) {
      let x = 0, y = 0, z = 0;
      for (const i of a.set) {
        x += STARS.v[i * 3];
        y += STARS.v[i * 3 + 1];
        z += STARS.v[i * 3 + 2];
      }
      const r = Math.hypot(x, y, z) || 1;
      a.cen = [x / r, y / r, z / r];
    }
  }

  async function loadCatalogs() {
    const getJSON = (u) => fetch(u).then((r) => {
      if (!r.ok) throw new Error(u + ' ' + r.status);
      return r.json();
    });
    const [st, co] = await Promise.all([getJSON('data/stars.json'), getJSON('data/const.json')]);
    const rows = st.rows;
    const n = rows.length;
    STARS = {
      n,
      ra: new Float64Array(n),
      dec: new Float64Array(n),
      pmra: new Float32Array(n),
      pmde: new Float32Array(n),
      v: new Float32Array(n * 3),
      mag: new Float32Array(n),
      col: new Float32Array(n * 3),
      seed: new Float32Array(n),
      hr: new Int32Array(n),
      byHr: new Map(),
      epoch: null,
    };
    for (let i = 0; i < n; i++) {
      const r = rows[i];
      STARS.hr[i] = r[0];
      STARS.ra[i] = r[1];
      STARS.dec[i] = r[2];
      STARS.mag[i] = r[3];
      STARS.pmra[i] = r[5];
      STARS.pmde[i] = r[6];
      STARS.byHr.set(r[0], i);
      const bv = r[4] == null ? 0.6 : clamp(r[4], -0.4, 2.0);
      let [cr, cg, cb] = A.tempToRGB(A.bvToTemp(bv));
      const m = Math.max(cr, cg, cb) || 1;
      cr /= m; cg /= m; cb /= m;
      const sat = 1.25;
      const g = (cr + cg + cb) / 3;
      STARS.col.set([
        clamp(g + (cr - g) * sat, 0, 1),
        clamp(g + (cg - g) * sat, 0, 1),
        clamp(g + (cb - g) * sat, 0, 1),
      ], i * 3);
      STARS.seed[i] = ((r[0] * 2654435761) >>> 0) / 4294967296;
    }
    setStarEpoch(new Date(currentSimMs()).getUTCFullYear());
    for (const hr in st.names) {
      const i = STARS.byHr.get(+hr);
      if (i == null) continue;
      const [en, ko] = st.names[hr];
      const row = rows[i];
      const plx = Number(row[7]) || 0;
      const ly = plx >= 0.2 ? (3261.56 / plx) : null;
      const sp = typeof row[8] === 'string' ? row[8].trim() : '';
      const desig = typeof row[9] === 'string' ? row[9].trim() : '';
      const con = typeof row[10] === 'string' ? row[10].trim() : '';
      const rCol = Math.round(clamp(STARS.col[i * 3], 0.35, 1) * 255);
      const gCol = Math.round(clamp(STARS.col[i * 3 + 1], 0.35, 1) * 255);
      const bCol = Math.round(clamp(STARS.col[i * 3 + 2], 0.35, 1) * 255);
      NAMED.list.push({
        i,
        hr: +hr,
        en,
        ko,
        mag: STARS.mag[i],
        ly,
        sp,
        desig,
        con,
        hex: `rgb(${rCol},${gCol},${bCol})`,
      });
    }
    NAMED.list.sort((a, b) => a.mag - b.mag);
    NAMED.byI = new Map(NAMED.list.map((x) => [x.i, x]));
    CONS = co.cons.map((c) => {
      const idx = c.l.map(([a, b]) => [STARS.byHr.get(a), STARS.byHr.get(b)])
        .filter(([a, b]) => a != null && b != null);
      const set = [...new Set(idx.flat())];
      return { ab: c.ab, en: c.en, ko: c.ko, idx, set, cen: [0, 0, 0] };
    });
    ASTERS = (co.asters || []).map((a) => {
      const idx = a.l.map(([x, y]) => [STARS.byHr.get(x), STARS.byHr.get(y)])
        .filter(([x, y]) => x != null && y != null);
      const set = [...new Set(idx.flat())];
      return { ko: a.ko, en: a.en, idx, set, cen: [0, 0, 0] };
    });
    const dsoSeen = new Set();
    DSOS = [];
    for (const d of (co.dso || [])) {
      const id = String(d[0] || '');
      if (!id || dsoSeen.has(id)) continue;
      dsoSeen.add(id);
      const meta = DSO_META[id] || { kind: 'dso', ly: null };
      DSOS.push({
        id,
        ko: String(d[1] || id),
        en: String(d[2] || id),
        ra: Number(d[3]) || 0,
        dec: Number(d[4]) || 0,
        mag: Number(d[5]) || 6.0,
        kind: meta.kind,
        ly: meta.ly,
        v: A.vecRD(Number(d[3]) || 0, Number(d[4]) || 0),
      });
    }
    for (const d of EXTRA_DSOS) {
      if (dsoSeen.has(d[0])) continue;
      dsoSeen.add(d[0]);
      DSOS.push({
        id: d[0],
        ko: d[1],
        en: d[2],
        ra: d[3],
        dec: d[4],
        mag: d[5],
        kind: d[6],
        ly: d[7],
        v: A.vecRD(d[3], d[4]),
      });
    }
    DSOS.sort((a, b) => a.mag - b.mag);
    updateCentroids();
  }

  // ---------------- Shared Shaders ----------------
  const GL_REFR = `
uniform float uRefr; uniform float uCut; uniform float uCutY;
vec3 refr(vec3 d){
  if(uRefr < 0.5) return d;
  float h = degrees(asin(clamp(d.y, -1.0, 1.0)));
  if(h < -1.9) return d;
  float R = 1.02 / tan(radians(h + 10.3 / (h + 5.11))) / 60.0;
  float h2 = radians(h + R);
  vec2 xz = d.xz; float l = length(xz);
  xz = l > 1e-6 ? xz / l : vec2(0.0, -1.0);
  return vec3(xz.x * cos(h2), sin(h2), xz.y * cos(h2));
}`;

  function starMaterial() {
    return new THREE.ShaderMaterial({
      uniforms: {
        uCutY: { value: 0 }, uLim: { value: 5.2 }, uScale: { value: 2.5 }, uPx: { value: PR() },
        uTime: { value: 0 }, uTwinkle: { value: 0 }, uExt: { value: 0 }, uAlpha: { value: 1 },
        uRefr: { value: 0 }, uCut: { value: 0 }, uRad: { value: 1000 },
        uZen: { value: new THREE.Vector3(0, 1, 0) }, uZenDim: { value: 0 }, uMaxPx: { value: 44 },
      },
      vertexShader: GL_REFR + `
        attribute float aMag; attribute vec3 aCol; attribute float aSeed;
        uniform float uLim, uScale, uPx, uTime, uTwinkle, uExt, uAlpha, uRad, uZenDim, uMaxPx; uniform vec3 uZen;
        varying vec3 vCol; varying float vA; varying float vSpike;
        void main(){
          vec3 w = normalize((modelMatrix * vec4(position, 1.0)).xyz);
          w = refr(w);
          float alt = w.y;
          float m = aMag;
          if(uExt > 0.5){ float s = max(alt, 0.0); float X = 1.0 / (s + 0.025 * exp(-11.0 * s)); m += 0.22 * (X - 1.0); }
          if(uTwinkle > 0.0){
            float k = uTwinkle * (0.18 + 0.82 * pow(1.0 - clamp(alt, 0.0, 1.0), 3.0));
            m += k * 0.32 * sin(uTime * (4.0 + aSeed * 9.0) + aSeed * 61.0) * sin(uTime * (2.3 + aSeed * 5.0) + aSeed * 17.0);
          }
          float rel = pow(10.0, -0.4 * (m - uLim));
          float a = clamp(rel, 0.0, 1.0);
          float size = uScale * clamp(pow(rel, 0.38), 0.9, 22.0);
          a *= uAlpha;
          if(uCut > 0.5) a *= smoothstep(uCutY - 0.004, uCutY + 0.004, alt);
          if(uZenDim > 0.0) a *= mix(1.0, 0.28, uZenDim * step(dot(normalize(position), uZen), 0.0));
          vA = a;
          vSpike = clamp((rel - 25.0) / 300.0, 0.0, 1.0);
          vCol = aCol;
          gl_Position = projectionMatrix * viewMatrix * vec4(w * uRad, 1.0);
          gl_PointSize = a <= 0.003 ? 0.0 : min(size * uPx, uMaxPx * uPx);
        }`,
      fragmentShader: `
        varying vec3 vCol; varying float vA; varying float vSpike;
        void main(){
          vec2 p = gl_PointCoord * 2.0 - 1.0; float r = length(p);
          float core = exp(-r * r * 7.0);
          float halo = exp(-r * 3.4) * 0.5;
          float sp = vSpike * (exp(-abs(p.x) * 26.0) * exp(-abs(p.y) * 2.2) + exp(-abs(p.y) * 26.0) * exp(-abs(p.x) * 2.2)) * 0.55;
          float i = (core + halo + sp) * vA;
          if(i < 0.004) discard;
          vec3 c = mix(vCol, vec3(1.0), core * 0.5);
          gl_FragColor = vec4(c * i * 1.25, 1.0);
        }`,
      transparent: true,
      depthTest: false,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });
  }

  function lineMaterial(color, alpha) {
    return new THREE.ShaderMaterial({
      uniforms: {
        uCutY: { value: 0 }, uColor: { value: new THREE.Color(color) },
        uAlpha: { value: alpha }, uRad: { value: 1000 }, uRefr: { value: 0 }, uCut: { value: 0 },
      },
      vertexShader: GL_REFR + `uniform float uRad; varying float vAlt;
        void main(){ vec3 w = normalize((modelMatrix * vec4(position, 1.0)).xyz); w = refr(w); vAlt = w.y; gl_Position = projectionMatrix * viewMatrix * vec4(w * uRad, 1.0); }`,
      fragmentShader: `uniform vec3 uColor; uniform float uAlpha; uniform float uCut; uniform float uCutY; varying float vAlt;
        void main(){ float a = uAlpha; if(uCut > 0.5) a *= smoothstep(uCutY - 0.002, uCutY + 0.006, vAlt); if(a < 0.003) discard; gl_FragColor = vec4(uColor * a, 1.0); }`,
      transparent: true,
      depthTest: false,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });
  }

  const THICK = [];
  function thickLineMaterial(color, alpha, width) {
    const mat = new THREE.ShaderMaterial({
      uniforms: {
        uCutY: { value: 0 }, uColor: { value: new THREE.Color(color) },
        uAlpha: { value: alpha }, uRad: { value: 1000 }, uRefr: { value: 0 },
        uCut: { value: 0 }, uWidth: { value: width }, uRes: { value: new THREE.Vector2(VW, VH) },
      },
      vertexShader: GL_REFR + `uniform float uRad; uniform float uWidth; uniform vec2 uRes;
        attribute vec3 aEnd; attribute float aSide; attribute float aT; varying float vAlt;
        void main(){
          vec3 wa = refr(normalize((modelMatrix * vec4(position, 1.0)).xyz));
          vec3 wb = refr(normalize((modelMatrix * vec4(aEnd, 1.0)).xyz));
          vec4 ca = projectionMatrix * viewMatrix * vec4(wa * uRad, 1.0);
          vec4 cb = projectionMatrix * viewMatrix * vec4(wb * uRad, 1.0);
          vAlt = aT < 0.5 ? wa.y : wb.y;
          const float EPS = 0.01;
          if (ca.w <= EPS && cb.w <= EPS) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); return; }
          if (ca.w <= EPS) ca = mix(ca, cb, (EPS - ca.w) / (cb.w - ca.w));
          if (cb.w <= EPS) cb = mix(cb, ca, (EPS - cb.w) / (ca.w - cb.w));
          vec2 d = (cb.xy / cb.w - ca.xy / ca.w) * uRes;
          float L = length(d);
          vec2 n = L > 1e-6 ? vec2(-d.y, d.x) / L : vec2(0.0, 1.0);
          vec4 c = aT < 0.5 ? ca : cb;
          c.xy += n * aSide * uWidth / uRes * c.w;
          gl_Position = c;
        }`,
      fragmentShader: `uniform vec3 uColor; uniform float uAlpha; uniform float uCut; uniform float uCutY; varying float vAlt;
        void main(){ float a = uAlpha; if(uCut > 0.5) a *= smoothstep(uCutY - 0.002, uCutY + 0.006, vAlt); if(a < 0.003) discard; gl_FragColor = vec4(uColor * a, 1.0); }`,
      transparent: true,
      depthTest: false,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
      side: THREE.DoubleSide,
    });
    THICK.push(mat);
    return mat;
  }

  function thickGeo(pairs) {
    const n = pairs.length;
    const pos = new Float32Array(n * 12);
    const end = new Float32Array(n * 12);
    const side = new Float32Array(n * 4);
    const tt = new Float32Array(n * 4);
    const idx = new Uint32Array(n * 6);
    pairs.forEach(([a, b], k) => {
      for (let j = 0; j < 4; j++) {
        pos.set(a, (k * 4 + j) * 3);
        end.set(b, (k * 4 + j) * 3);
        side[k * 4 + j] = j % 2 ? -1 : 1;
        tt[k * 4 + j] = j < 2 ? 0 : 1;
      }
      idx.set([k * 4, k * 4 + 1, k * 4 + 2, k * 4 + 1, k * 4 + 3, k * 4 + 2], k * 6);
    });
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(pos, 3));
    g.setAttribute('aEnd', new THREE.BufferAttribute(end, 3));
    g.setAttribute('aSide', new THREE.BufferAttribute(side, 1));
    g.setAttribute('aT', new THREE.BufferAttribute(tt, 1));
    g.setIndex(new THREE.BufferAttribute(idx, 1));
    return g;
  }

  function mwMaterial() {
    return new THREE.ShaderMaterial({
      uniforms: { uCutY: { value: 0 }, uTex: { value: TEX.mw }, uI: { value: 1 }, uCut: { value: 0 }, uRad: { value: 990 } },
      vertexShader: `uniform float uRad; varying vec3 vL; varying vec3 vW;
        void main(){ vL = position; vW = normalize((modelMatrix * vec4(position, 1.0)).xyz); gl_Position = projectionMatrix * viewMatrix * vec4(vW * uRad, 1.0); }`,
      fragmentShader: `uniform sampler2D uTex; uniform float uI; uniform float uCut; uniform float uCutY; varying vec3 vL; varying vec3 vW;
        void main(){
          vec3 d = normalize(vL);
          float ra = atan(d.y, d.x), dec = asin(clamp(d.z, -1.0, 1.0));
          vec2 uv = vec2(fract(0.5 - ra / 6.28318531), 0.5 + dec / 3.14159265);
          vec3 c = texture2D(uTex, uv).rgb;
          c = c * c * 1.35;
          float f = uI;
          if(uCut > 0.5) f *= smoothstep(uCutY - 0.005, uCutY + 0.03, vW.y) * mix(0.3, 1.0, smoothstep(uCutY, uCutY + 0.4, vW.y));
          gl_FragColor = vec4(c * f, 1.0);
        }`,
      side: THREE.BackSide,
      transparent: true,
      depthTest: false,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });
  }

  function litMaterial(map, opt = {}) {
    return new THREE.ShaderMaterial({
      uniforms: {
        uTex: { value: map },
        uNightTex: { value: opt.night || map },
        uNight: { value: opt.night ? 1 : 0 },
        uSun: { value: new THREE.Vector3(1, 0, 0) },
        uCutY: { value: 0 },
        uAmb: { value: opt.amb ?? 0.05 },
        uRim: { value: opt.rim ?? 0 },
        uGain: { value: opt.gain ?? 1.1 },
        uRimCol: { value: new THREE.Color(opt.rimCol ?? 0x6fa8ff) },
        uCut: { value: 0 },
      },
      vertexShader: `varying vec2 vUv; varying vec3 vN; varying vec3 vW; varying vec3 vV;
        void main(){ vUv = uv; vN = normalize(mat3(modelMatrix) * normal); vec4 w = modelMatrix * vec4(position, 1.0); vW = w.xyz; vV = normalize(cameraPosition - w.xyz); gl_Position = projectionMatrix * viewMatrix * w; }`,
      fragmentShader: `uniform sampler2D uTex; uniform sampler2D uNightTex; uniform float uNight; uniform vec3 uSun; uniform float uAmb; uniform float uRim; uniform float uGain; uniform vec3 uRimCol; uniform float uCut; uniform float uCutY;
        varying vec2 vUv; varying vec3 vN; varying vec3 vW; varying vec3 vV;
        void main(){
          if(uCut > 0.5 && normalize(vW).y < uCutY - 0.002) discard;
          vec3 L = normalize(uSun);
          vec3 n = normalize(vN);
          float d = dot(n, L);
          vec3 c = texture2D(uTex, vUv).rgb;
          float lit = smoothstep(-0.03, 0.12, d) * (0.25 + 0.85 * max(d, 0.0));
          vec3 col = c * (uAmb + lit * uGain);
          if(uNight > 0.5){ vec3 nl = texture2D(uNightTex, vUv).rgb; col += nl * nl * 2.4 * (1.0 - smoothstep(-0.12, 0.08, d)); }
          float rim = pow(1.0 - max(dot(n, normalize(vV)), 0.0), 3.0) * uRim * (0.25 + 0.75 * smoothstep(-0.2, 0.4, d));
          col += uRimCol * rim;
          gl_FragColor = vec4(col, 1.0);
        }`,
    });
  }

  function glowMaterial(color, core, falloff) {
    return new THREE.ShaderMaterial({
      uniforms: {
        uCutY: { value: 0 }, uCol: { value: new THREE.Color(color) },
        uCore: { value: core }, uFall: { value: falloff }, uI: { value: 1 }, uCut: { value: 0 },
      },
      vertexShader: `varying vec2 vUv; varying float vY;
        void main(){ vUv = uv * 2.0 - 1.0; vec4 w = modelMatrix * vec4(position, 1.0); vY = normalize((modelMatrix * vec4(0.,0.,0.,1.)).xyz).y; gl_Position = projectionMatrix * viewMatrix * w; }`,
      fragmentShader: `uniform vec3 uCol; uniform float uCore; uniform float uFall; uniform float uI; uniform float uCut; uniform float uCutY;
        varying vec2 vUv; varying float vY;
        void main(){
          float r = length(vUv); if(r > 1.0) discard;
          float disc = 1.0 - smoothstep(uCore * 0.92, uCore, r);
          float g = exp(-max(r - uCore, 0.0) * uFall) * (1.0 - r) * 0.9;
          float a = (disc + g) * uI;
          if(uCut > 0.5) a *= smoothstep(uCutY - 0.01, uCutY + 0.002, vY);
          gl_FragColor = vec4(mix(uCol, vec3(1.0), disc * 0.85) * a, 1.0);
        }`,
      transparent: true,
      depthTest: false,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    });
  }

  function segGeo(pairs) {
    const pos = new Float32Array(pairs.length * 6);
    pairs.forEach(([a, b], k) => { pos.set(a, k * 6); pos.set(b, k * 6 + 3); });
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(pos, 3));
    return g;
  }

  function circlePairs(fn, n) {
    const out = [];
    let p = fn(0);
    for (let i = 1; i <= n; i++) {
      const q = fn(i / n);
      out.push([p, q]);
      p = q;
    }
    return out;
  }

  function starsGeo() {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(STARS.v, 3));
    g.setAttribute('aMag', new THREE.BufferAttribute(STARS.mag, 1));
    g.setAttribute('aCol', new THREE.BufferAttribute(STARS.col, 3));
    g.setAttribute('aSeed', new THREE.BufferAttribute(STARS.seed, 1));
    return g;
  }

  // ---------------- Ground Scene (땅에서 보는 실시간 하늘) ----------------
  const G = {};
  const LAND = { W: 4096, H: 512, top: 8, bot: -2, h: null, kind: null };
  const viewState = { az: CFG.azimuth, alt: CFG.altitude, fov: CFG.fov };

  function landHeights(kind) {
    const W = LAND.W;
    const lights = [];
    const far = new Float32Array(W);
    const near = new Float32Array(W);
    let seed = 20261101;
    const rnd = () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 4294967296);
    const wave = (n, amp, fmin, fmax) => {
      const ws = [];
      for (let k = 0; k < n; k++) {
        const f = Math.floor(fmin + rnd() * (fmax - fmin));
        ws.push([f, rnd() * 6.283, (amp * (0.4 + rnd() * 0.6)) / Math.sqrt(f)]);
      }
      return (x) => ws.reduce((t, [f, p, q]) => t + q * Math.sin((x / W) * 6.283 * f + p), 0);
    };
    const tree = (x, base, h, w) => {
      for (let k = -w; k <= w; k++) {
        const xx = (x + k + W) % W;
        near[xx] = Math.max(near[xx], base + h * (1 - Math.abs(k) / (w + 1)));
      }
    };
    if (kind === 'hills') {
      const w1 = wave(16, 2.6, 2, 22), w2 = wave(28, 1.8, 18, 150);
      const wn = wave(22, 1.8, 4, 60), wt = wave(30, 0.45, 150, 500);
      for (let x = 0; x < W; x++) {
        far[x] = clamp(1.0 + w1(x) + Math.abs(w2(x)) * 0.8, 0.25, 6);
        near[x] = clamp(0.32 + wn(x) * 0.5 + wt(x), 0.1, 1.6);
      }
      const base = Float32Array.from(near);
      for (let x = 0; x < W; x += 2) if (rnd() < 0.42) tree(x, base[x], 0.18 + rnd() * 0.5, 2 + Math.floor(rnd() * 4));
      for (let i = 0; i < 34; i++) { const x = Math.floor(rnd() * W); lights.push([x, base[x] * (0.3 + rnd() * 0.5), rnd(), 2]); }
    } else if (kind === 'city') {
      const wf = wave(14, 2.6, 2, 30);
      for (let x = 0; x < W; x++) far[x] = clamp(0.7 + wf(x) * 0.6, 0.2, 2.4);
      let x = 0;
      while (x < W) {
        const w = 12 + Math.floor(rnd() * 52);
        const h = rnd() < 0.15 ? 0.25 : 0.7 + Math.pow(rnd(), 1.8) * 4.6;
        for (let k = 0; k < w && x + k < W; k++) near[x + k] = h;
        for (let r = 0.35; r < h - 0.2; r += 0.33) {
          for (let c = x + 3; c < x + w - 3; c += 5) if (rnd() < 0.42) lights.push([c, r, rnd(), 2]);
        }
        if (rnd() < 0.12) {
          const tx = x + Math.floor(w / 2);
          for (let k = -1; k <= 1; k++) near[(tx + k + W) % W] = h + 1 + rnd() * 1.4;
          lights.push([tx, h + 1, 1, 3]);
        }
        x += w + (rnd() < 0.3 ? Math.floor(rnd() * 18) : 0);
      }
    } else if (kind === 'sea') {
      const wf = wave(10, 1.4, 3, 20);
      for (let x = 0; x < W; x++) {
        const az = (x / W) * 360;
        const isl = Math.max(0, 1 - Math.abs(((az - 300 + 540) % 360) - 180) / 22);
        far[x] = isl > 0 ? Math.max(0, (0.3 + wf(x) * 0.3) * isl * 2.6) : 0;
        near[x] = 0.015;
      }
      for (let i = 0; i < 6; i++) lights.push([Math.floor(W * (0.8 + rnd() * 0.07)), 0.06, rnd(), 2]);
    }
    return { layers: [{ h: far, haze: 0.85 }, { h: near, haze: 0.08 }], lights };
  }

  function buildLand() {
    if (!G.scene) return;
    if (LAND.kind === CFG.landscape && (CFG.landscape === 'none' || G.land)) return;
    LAND.kind = CFG.landscape;
    if (G.land) {
      G.scene.remove(G.land);
      G.land.geometry.dispose();
      G.land.material.uniforms.uMask.value.dispose();
      G.land.material.dispose();
      G.land = null;
    }
    if (CFG.landscape === 'none') {
      LAND.h = null;
      return;
    }
    const d = landHeights(CFG.landscape);
    const W = LAND.W, H = LAND.H;
    const h = new Float32Array(W).fill(-90);
    for (const l of d.layers) for (let x = 0; x < W; x++) if (l.h[x] > h[x]) h[x] = l.h[x];
    LAND.h = h;
    let mx = -90, mn = 90;
    for (let x = 0; x < W; x++) { if (h[x] > mx) mx = h[x]; if (h[x] < mn) mn = h[x]; }
    LAND.top = clamp(Math.ceil(mx + 1.5), 8, 40);
    LAND.bot = clamp(Math.floor(Math.min(mn, 0) - 1.5), -8, -2);
    const cv = document.createElement('canvas');
    cv.width = W; cv.height = H;
    const g = cv.getContext('2d');
    g.fillStyle = '#000';
    g.fillRect(0, 0, W, H);
    const tb = Math.tan(LAND.bot * D2R), tt = Math.tan(LAND.top * D2R);
    const yOf = (alt) => H - ((Math.tan(alt * D2R) - tb) / (tt - tb)) * H;
    const poly = (arr, haze) => {
      g.fillStyle = `rgb(${Math.round(haze * 255)},255,0)`;
      g.beginPath();
      g.moveTo(-1, H);
      g.lineTo(-1, yOf(arr[W - 1]));
      for (let x = 0; x < W; x++) g.lineTo(x + 0.5, yOf(arr[x]));
      g.lineTo(W + 1, yOf(arr[0]));
      g.lineTo(W + 1, H);
      g.closePath();
      g.fill();
    };
    for (const l of d.layers) poly(l.h, l.haze);
    const nearHaze = d.layers[d.layers.length - 1].haze;
    g.fillStyle = `rgb(${Math.round(nearHaze * 255)},255,0)`;
    g.fillRect(0, Math.max(yOf(Math.min(0, mn)), yOf(0)), W, H);
    g.globalCompositeOperation = 'lighter';
    for (const [x, alt, r, sz] of d.lights) {
      g.fillStyle = `rgb(0,0,${Math.floor(120 + r * 135)})`;
      g.fillRect(x, yOf(alt) - sz / 2, sz, sz);
    }
    g.globalCompositeOperation = 'source-over';
    const t = new THREE.CanvasTexture(cv);
    t.generateMipmaps = false;
    t.minFilter = THREE.LinearFilter;
    t.wrapS = THREE.RepeatWrapping;
    const R = 1400, seg = 360, pos = [], uv = [], idx = [];
    for (let i = 0; i <= seg; i++) {
      const az = (i / seg) * 360, sn = Math.sin(az * D2R), c = Math.cos(az * D2R);
      for (const [v, alt] of [[0, LAND.bot], [1, LAND.top]]) {
        pos.push(R * sn, R * Math.tan(alt * D2R), -R * c);
        uv.push(i / seg, v);
      }
    }
    for (let i = 0; i < seg; i++) {
      const k = i * 2;
      idx.push(k, k + 1, k + 2, k + 1, k + 3, k + 2);
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
    geo.setIndex(idx);
    const mat = new THREE.ShaderMaterial({
      uniforms: { uMask: { value: t }, uFar: { value: new THREE.Color() }, uNear: { value: new THREE.Color() }, uLight: { value: 0 } },
      vertexShader: 'varying vec2 vUv; void main(){ vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
      fragmentShader: `uniform sampler2D uMask; uniform vec3 uFar; uniform vec3 uNear; uniform float uLight; varying vec2 vUv;
        void main(){
          vec4 m = texture2D(uMask, vUv);
          float a = m.g, li = m.b * uLight;
          if(a < 0.01 && li < 0.01) discard;
          float hz = a > 0.01 ? m.r / a : 0.0;
          vec3 c = mix(uNear, uFar, smoothstep(0.0, 1.0, hz)) + vec3(1.0, 0.76, 0.4) * li;
          gl_FragColor = vec4(c, max(a, li));
        }`,
      transparent: true,
      depthTest: false,
      depthWrite: false,
      side: THREE.DoubleSide,
    });
    G.land = new THREE.Mesh(geo, mat);
    G.land.renderOrder = 6;
    G.land.frustumCulled = false;
    G.scene.add(G.land);
  }

  const landAlt = (az) => {
    if (!LAND.h || !CFG.showHorizon || activeMode !== 'ground') return -90;
    return LAND.h[Math.floor((((az % 360) + 360) % 360) / 360 * LAND.W) % LAND.W];
  };

  function buildGround() {
    G.scene = new THREE.Scene();
    G.cam = new THREE.PerspectiveCamera(72, VW / VH, 0.5, 4000);
    G.domeMat = new THREE.ShaderMaterial({
      uniforms: {
        uSun: { value: new THREE.Vector3(0, -1, 0) },
        uMoon: { value: new THREE.Vector3(0, -1, 0) },
        uMoonI: { value: 0 },
        uLP: { value: 0.42 },
        uAtm: { value: 1 },
        uGround: { value: 1 },
        uCutY: { value: 0 },
        uLand: { value: new THREE.Color(0x0b0d0b) },
      },
      vertexShader: 'varying vec3 vP; void main(){ vP = position; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
      fragmentShader: `uniform vec3 uSun; uniform vec3 uMoon; uniform float uMoonI; uniform float uLP; uniform float uAtm; uniform float uGround; uniform float uCutY; uniform vec3 uLand; varying vec3 vP;
        vec3 sky(vec3 d){
          float h = d.y, hh = max(h, 0.0), ss = uSun.y;
          float day = smoothstep(-0.035, 0.28, ss) * uAtm;
          float twi = smoothstep(-0.31, -0.02, ss) * (1.0 - smoothstep(0.03, 0.34, ss)) * uAtm;
          float cosS = dot(d, uSun);
          vec3 night = mix(vec3(0.004, 0.007, 0.02), vec3(0.012, 0.02, 0.045), pow(1.0 - hh, 3.0));
          night += uAtm * uLP * (vec3(0.11, 0.075, 0.035) * pow(1.0 - hh, 7.0) + vec3(0.012, 0.012, 0.016));
          vec3 zen = vec3(0.09, 0.27, 0.68), hor = vec3(0.6, 0.75, 0.92);
          vec3 dayc = mix(zen, hor, pow(1.0 - hh, 2.6));
          dayc += vec3(1.0, 0.95, 0.85) * (pow(max(cosS, 0.0), 5.0) * 0.22 + pow(max(cosS, 0.0), 80.0) * 0.55);
          vec2 dx = normalize(d.xz + vec2(1e-5)), sx = normalize(uSun.xz + vec2(1e-5));
          float side = 0.5 + 0.5 * dot(dx, sx);
          vec3 low = mix(vec3(0.24, 0.17, 0.33), vec3(1.0, 0.47, 0.17), pow(side, 2.2));
          low = mix(low, vec3(1.0, 0.78, 0.45), pow(side, 8.0) * smoothstep(-0.12, 0.0, ss));
          vec3 twc = mix(vec3(0.06, 0.1, 0.27), low, pow(1.0 - hh, 3.2));
          twc *= 0.3 + 0.7 * smoothstep(-0.31, -0.04, ss);
          vec3 c = night * (1.0 - day) + dayc * day + twc * twi * (1.0 - day * 0.6);
          float mu = smoothstep(-0.02, 0.15, uMoon.y) * uMoonI * (1.0 - day) * uAtm;
          c += mu * (vec3(0.03, 0.05, 0.09) * (0.6 + 0.4 * pow(1.0 - hh, 2.0)) + vec3(0.25, 0.27, 0.3) * pow(max(dot(d, uMoon), 0.0), 60.0) * 0.4);
          return c;
        }
        void main(){
          vec3 d = normalize(vP);
          if(d.y < uCutY && uGround > 0.5){
            vec3 hz = sky(normalize(vec3(d.x, 0.0, d.z)));
            float k = smoothstep(0.0, -0.08, d.y);
            gl_FragColor = vec4(mix(uLand + hz * 0.05, uLand * (0.75 + 0.25 * (1.0 + d.y)), k), 1.0);
            return;
          }
          vec3 c = sky(d);
          if(d.y < 0.0) c *= 0.55 + 0.45 * smoothstep(-0.3, 0.0, d.y);
          gl_FragColor = vec4(c, 1.0);
        }`,
      side: THREE.BackSide,
      depthTest: false,
      depthWrite: false,
    });
    G.dome = new THREE.Mesh(new THREE.SphereGeometry(1500, 64, 32), G.domeMat);
    G.dome.renderOrder = 0;
    G.scene.add(G.dome);

    G.cel = fixedGroup(); G.scene.add(G.cel);
    G.date = fixedGroup(); G.scene.add(G.date);
    G.mw = new THREE.Mesh(new THREE.SphereGeometry(1, 96, 48), mwMaterial());
    G.mw.renderOrder = 1;
    G.cel.add(G.mw);

    G.starMat = starMaterial();
    G.starMat.uniforms.uExt.value = 1;
    G.starMat.uniforms.uCut.value = 1;
    G.stars = new THREE.Points(starsGeo(), G.starMat);
    G.stars.frustumCulled = false;
    G.stars.renderOrder = 3;
    G.cel.add(G.stars);

    G.conMat = thickLineMaterial(0x8fb2ff, 0.56, 2.0);
    G.con = new THREE.Mesh(thickGeo(CONS.flatMap((c) => c.idx.map(([a, b]) => [sv(a), sv(b)]))), G.conMat);
    G.con.frustumCulled = false;
    G.con.renderOrder = 2;
    G.cel.add(G.con);

    G.eclMat = lineMaterial(0xffb45a, 0.42);
    G.ecl = new THREE.LineSegments(new THREE.BufferGeometry(), G.eclMat);
    G.ecl.frustumCulled = false;
    G.ecl.renderOrder = 2;
    G.date.add(G.ecl);

    const pg = new THREE.BufferGeometry();
    G.plPos = new Float32Array(A.PLANETS.length * 3);
    G.plMag = new Float32Array(A.PLANETS.length);
    G.plCol = new Float32Array(A.PLANETS.length * 3);
    A.PLANETS.forEach((p, i) => G.plCol.set(PCOL[p], i * 3));
    pg.setAttribute('position', new THREE.BufferAttribute(G.plPos, 3));
    pg.setAttribute('aMag', new THREE.BufferAttribute(G.plMag, 1));
    pg.setAttribute('aCol', new THREE.BufferAttribute(G.plCol, 3));
    pg.setAttribute('aSeed', new THREE.BufferAttribute(new Float32Array(A.PLANETS.length).fill(0.5), 1));
    G.plMat = starMaterial();
    G.plMat.uniforms.uExt.value = 1;
    G.plMat.uniforms.uCut.value = 1;
    G.pl = new THREE.Points(pg, G.plMat);
    G.pl.frustumCulled = false;
    G.pl.renderOrder = 4;
    G.scene.add(G.pl);

    G.sunMat = glowMaterial(0xfff1c8, 0.12, 9);
    G.sunMat.uniforms.uCut.value = 1;
    G.sun = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), G.sunMat);
    G.sun.renderOrder = 4;
    G.scene.add(G.sun);

    G.moonMat = litMaterial(TEX.moon, { amb: 0.035, gain: 1.55 });
    G.moonMat.uniforms.uCut.value = 1;
    G.moon = new THREE.Mesh(new THREE.SphereGeometry(1, 64, 32), G.moonMat);
    G.moon.renderOrder = 5;
    G.moon.matrixAutoUpdate = false;
    G.scene.add(G.moon);

    G.moonGlowMat = glowMaterial(0xdfe8ff, 0.0, 3.2);
    G.moonGlowMat.uniforms.uCut.value = 1;
    G.moonGlow = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), G.moonGlowMat);
    G.moonGlow.renderOrder = 4;
    G.scene.add(G.moonGlow);

    buildLand();
  }

  // ---------------- Space & Earth Scene (천구 · 지구) ----------------
  const P = {};
  function buildSpace() {
    P.scene = new THREE.Scene();
    P.cam = new THREE.PerspectiveCamera(46, VW / VH, 0.01, 5000);
    P.cel = fixedGroup(); P.scene.add(P.cel);
    P.date = fixedGroup(); P.scene.add(P.date);

    P.mw = new THREE.Mesh(new THREE.SphereGeometry(1, 96, 48), mwMaterial());
    P.mw.material.uniforms.uRad.value = 600;
    P.mw.material.uniforms.uI.value = 0.62;
    P.mw.material.depthTest = true;
    P.mw.renderOrder = 0;
    P.cel.add(P.mw);

    P.starMat = starMaterial();
    P.starMat.uniforms.uRad.value = SPH;
    P.starMat.uniforms.uLim.value = 5.6;
    P.starMat.uniforms.uZenDim.value = 1;
    P.starMat.depthTest = true;
    P.stars = new THREE.Points(starsGeo(), P.starMat);
    P.stars.frustumCulled = false;
    P.stars.renderOrder = 2;
    P.cel.add(P.stars);

    P.conMat = thickLineMaterial(0x9cbcff, 0.68, 2.0);
    P.conMat.uniforms.uRad.value = SPH;
    P.conMat.depthTest = true;
    P.con = new THREE.Mesh(G.con.geometry, P.conMat);
    P.con.frustumCulled = false;
    P.con.renderOrder = 1;
    P.cel.add(P.con);

    const eqPairs = [];
    for (let dec = -60; dec <= 60; dec += 30) eqPairs.push(...circlePairs((t) => A.vecRD(t * 360, dec), 144));
    for (let ra = 0; ra < 360; ra += 30) eqPairs.push(...circlePairs((t) => A.vecRD(ra, -90 + t * 180), 72));
    P.eqMat = lineMaterial(0x4fa0ff, 0.16);
    P.eqMat.uniforms.uRad.value = SPH;
    P.eqMat.depthTest = true;
    P.eq = new THREE.LineSegments(segGeo(eqPairs), P.eqMat);
    P.eq.frustumCulled = false;
    P.eq.renderOrder = 1;
    P.date.add(P.eq);

    P.equMat = lineMaterial(0x5fc8ff, 0.68);
    P.equMat.uniforms.uRad.value = SPH;
    P.equMat.depthTest = true;
    P.equ = new THREE.LineSegments(segGeo(circlePairs((t) => A.vecRD(t * 360, 0), 180)), P.equMat);
    P.equ.frustumCulled = false;
    P.equ.renderOrder = 1;
    P.date.add(P.equ);

    P.eclMat = lineMaterial(0xffb45a, 0.68);
    P.eclMat.uniforms.uRad.value = SPH;
    P.eclMat.depthTest = true;
    P.ecl = new THREE.LineSegments(new THREE.BufferGeometry(), P.eclMat);
    P.ecl.frustumCulled = false;
    P.ecl.renderOrder = 1;
    P.date.add(P.ecl);

    const axG = new THREE.BufferGeometry().setFromPoints([new THREE.Vector3(0, -SPH, 0), new THREE.Vector3(0, SPH, 0)]);
    P.axis = new THREE.Line(axG, new THREE.LineDashedMaterial({ color: 0x8fb4ff, dashSize: 0.7, gapSize: 0.45, transparent: true, opacity: 0.45, depthWrite: false }));
    P.axis.computeLineDistances();
    P.scene.add(P.axis);

    // Real-time 3D Earth (Blue Marble + Black Marble night lights + atmospheric Fresnel rim)
    P.earthMat = litMaterial(TEX.earth, { amb: 0.08, rim: 1.08, rimCol: 0x6cb4ff, night: TEX.night, gain: 1.16 });
    P.earth = new THREE.Mesh(new THREE.SphereGeometry(1, 128, 64), P.earthMat);
    P.scene.add(P.earth);

    // Volumetric rotating 3D Cloud Deck around Earth (day/sunset/night illumination)
    P.cloudMat = new THREE.ShaderMaterial({
      uniforms: { uSun: P.earthMat.uniforms.uSun, uTime: { value: 0 } },
      vertexShader: 'varying vec3 vN; varying vec3 vLocal; void main(){ vLocal = normalize(position); vN = normalize(mat3(modelMatrix) * normal); gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
      fragmentShader: `
        uniform vec3 uSun;
        uniform float uTime;
        varying vec3 vN;
        varying vec3 vLocal;
        float h21(vec2 p){ p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
        float n2(vec2 p){ vec2 i = floor(p), f = fract(p); f = f*f*(3.0-2.0*f); return mix(mix(h21(i), h21(i+vec2(1.,0.)), f.x), mix(h21(i+vec2(0.,1.)), h21(i+vec2(1.,1.)), f.x), f.y); }
        float fbm(vec2 p){ float v=0., a=0.5; mat2 m = mat2(0.8,-0.6,0.6,0.8); for(int i=0;i<5;i++){ v += a*n2(p); p = m*p*2.02 + vec2(17.1, 31.7); a *= 0.5; } return v; }
        void main(){
          float lat = asin(clamp(vLocal.y, -1.0, 1.0));
          float lon = atan(-vLocal.z, vLocal.x);
          float w = fbm(vec2(lon * 2.4 + uTime * 0.004, lat * 3.0));
          float c = smoothstep(0.45, 0.80, fbm(vec2(lon * 3.3 + w * 1.15 + uTime * 0.003, lat * 3.8)));
          if (c < 0.03) discard;
          float ndl = dot(normalize(vN), normalize(uSun));
          float dayMix = smoothstep(-0.14, 0.20, ndl);
          float twi = exp(-pow((ndl - 0.015) / 0.06, 2.0));
          vec3 dayCol = vec3(0.96, 0.98, 1.0) * (0.28 + 0.92 * max(0.0, ndl));
          vec3 nightCol = vec3(0.07, 0.11, 0.20);
          vec3 col = mix(nightCol, dayCol, dayMix) + vec3(0.98, 0.56, 0.34) * twi * 0.45;
          gl_FragColor = vec4(col, c * 0.78);
        }
      `,
      transparent: true,
      depthWrite: false,
    });
    P.clouds = new THREE.Mesh(new THREE.SphereGeometry(1.014, 96, 48), P.cloudMat);
    P.earth.add(P.clouds);

    // Rich multi-layer Rayleigh Atmospheric Scattering Halo
    P.atm = new THREE.Mesh(new THREE.SphereGeometry(1.088, 64, 32), new THREE.ShaderMaterial({
      uniforms: { uSun: P.earthMat.uniforms.uSun },
      vertexShader: 'varying vec3 vN; varying vec3 vV; void main(){ vN = normalize(mat3(modelMatrix) * normal); vec4 w = modelMatrix * vec4(position,1.0); vV = normalize(cameraPosition - w.xyz); gl_Position = projectionMatrix * viewMatrix * w; }',
      fragmentShader: 'uniform vec3 uSun; varying vec3 vN; varying vec3 vV; void main(){ vec3 n = normalize(vN); vec3 v = normalize(vV); float f = pow(1.0 - abs(dot(n, v)), 2.2); float ndl = dot(n, normalize(uSun)); float l = 0.26 + 0.82 * smoothstep(-0.32, 0.52, ndl); float twi = exp(-pow((ndl - 0.02) / 0.10, 2.0)); vec3 col = mix(vec3(0.24, 0.56, 1.0), vec3(0.50, 0.82, 1.0), smoothstep(0.0, 0.6, ndl)) + vec3(0.95, 0.52, 0.26) * twi * 0.32; gl_FragColor = vec4(col * f * l * 1.15, 1.0); }',
      side: THREE.BackSide,
      transparent: true,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
    }));
    P.scene.add(P.atm);

    // Observer pin + horizon disc + zenith arrow
    P.obs = new THREE.Group();
    P.earth.add(P.obs);
    P.obsDisk = new THREE.Mesh(new THREE.CircleGeometry(0.28, 64), new THREE.MeshBasicMaterial({ color: 0x7fe0ff, transparent: true, opacity: 0.15, side: THREE.DoubleSide, depthWrite: false }));
    P.obsDisk.rotation.x = -Math.PI / 2;
    P.obsDisk.position.y = 0.004;
    P.obs.add(P.obsDisk);
    P.obsRing = new THREE.Mesh(new THREE.RingGeometry(0.272, 0.288, 64), new THREE.MeshBasicMaterial({ color: 0x9fefff, transparent: true, opacity: 0.75, side: THREE.DoubleSide, depthWrite: false }));
    P.obsRing.rotation.x = -Math.PI / 2;
    P.obsRing.position.y = 0.005;
    P.obs.add(P.obsRing);
    P.obsZen = new THREE.ArrowHelper(new THREE.Vector3(0, 1, 0), new THREE.Vector3(0, 0, 0), 0.55, 0xffd27a, 0.09, 0.055);
    P.obs.add(P.obsZen);
    P.obsPin = new THREE.Mesh(new THREE.SphereGeometry(0.028, 16, 8), new THREE.MeshBasicMaterial({ color: 0xffd27a }));
    P.obsPin.position.y = 0.015;
    P.obs.add(P.obsPin);

    // Translucent celestial sphere shell
    P.shell = new THREE.Mesh(new THREE.SphereGeometry(SPH, 64, 32), new THREE.ShaderMaterial({
      vertexShader: 'varying vec3 vN; varying vec3 vV; void main(){ vN = normalize(mat3(modelMatrix) * normal); vec4 w = modelMatrix * vec4(position,1.0); vV = normalize(cameraPosition - w.xyz); gl_Position = projectionMatrix * viewMatrix * w; }',
      fragmentShader: 'varying vec3 vN; varying vec3 vV; void main(){ float f = pow(1.0 - abs(dot(normalize(vN), normalize(vV))), 3.0); gl_FragColor = vec4(vec3(0.32, 0.5, 0.95) * f * 0.36, 1.0); }',
      transparent: true,
      depthWrite: false,
      depthTest: false,
      blending: THREE.AdditiveBlending,
      side: THREE.DoubleSide,
    }));
    P.shell.renderOrder = 0;
    P.scene.add(P.shell);

    P.sunMat = glowMaterial(0xfff1c8, 0.2, 4.8);
    P.sunMat.depthTest = true;
    P.sun = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), P.sunMat);
    P.sun.scale.setScalar(3.4);
    P.sun.renderOrder = 3;
    P.scene.add(P.sun);

    P.moonMat = litMaterial(TEX.moon, { amb: 0.04, gain: 1.3 });
    P.moon = new THREE.Mesh(new THREE.SphereGeometry(0.2725, 48, 24), P.moonMat);
    P.moon.matrixAutoUpdate = false;
    P.scene.add(P.moon);

    P.moonOrbit = new THREE.Line(new THREE.BufferGeometry(), new THREE.LineBasicMaterial({ color: 0xcfd8ff, transparent: true, opacity: 0.26, depthWrite: false }));
    P.scene.add(P.moonOrbit);

    const pg = new THREE.BufferGeometry();
    P.plPos = new Float32Array(A.PLANETS.length * 3);
    P.plMag = new Float32Array(A.PLANETS.length).fill(0);
    pg.setAttribute('position', new THREE.BufferAttribute(P.plPos, 3));
    pg.setAttribute('aMag', new THREE.BufferAttribute(P.plMag, 1));
    pg.setAttribute('aCol', new THREE.BufferAttribute(G.plCol, 3));
    pg.setAttribute('aSeed', new THREE.BufferAttribute(new Float32Array(A.PLANETS.length).fill(0.5), 1));
    P.plMat = starMaterial();
    P.plMat.uniforms.uRad.value = SPH;
    P.plMat.uniforms.uLim.value = 6;
    P.plMat.uniforms.uScale.value = 3.2;
    P.plMat.depthTest = true;
    P.pl = new THREE.Points(pg, P.plMat);
    P.pl.frustumCulled = false;
    P.pl.renderOrder = 3;
    P.scene.add(P.pl);

    P.orb = { th: 0.5, ph: 1.15, d: 10, tth: 0.5, tph: 1.15, td: 10 };
  }

  function buildEcliptic() {
    eclBuiltFor = ST.T;
    const g = segGeo(circlePairs((t) => A.eclToEq(t * 360, 0, ST.eps), 180));
    if (G.ecl) { G.ecl.geometry.dispose(); G.ecl.geometry = g; }
    if (P.ecl) P.ecl.geometry = g;
  }

  function computeState() {
    const ms = currentSimMs();
    ST = A.compute(ms, CFG.lat, CFG.lon);
    if (setStarEpoch(new Date(ms).getUTCFullYear())) {
      if (G.stars) G.stars.geometry.attributes.position.needsUpdate = true;
      if (P.stars) P.stars.geometry.attributes.position.needsUpdate = true;
      updateCentroids();
      if (G.con) {
        const g1 = thickGeo(CONS.flatMap((c) => c.idx.map(([a, b]) => [sv(a), sv(b)])));
        G.con.geometry.dispose();
        G.con.geometry = g1;
        if (P.con) P.con.geometry = g1;
      }
    }
    if (!eclBuiltFor || Math.abs(eclBuiltFor - ST.T) > 0.05) buildEcliptic();
  }

  function observerBaseTheta() {
    if (!ST) return 0;
    const lat = CFG.lat * D2R;
    const lon = CFG.lon * D2R + ST.gmst * D2R;
    const v = new THREE.Vector3(Math.cos(lat) * Math.cos(lon), Math.sin(lat), -Math.cos(lat) * Math.sin(lon));
    return Math.atan2(v.x, v.z);
  }

  function normSignedPi(a) {
    let x = ((a + Math.PI) % (Math.PI * 2) + Math.PI * 2) % (Math.PI * 2) - Math.PI;
    return x;
  }

  function aimOrbitForMode(m, immediate) {
    if (!ST || !P.orb) return;
    const lat = CFG.lat * D2R;
    const lon = CFG.lon * D2R + ST.gmst * D2R;
    const v = new THREE.Vector3(Math.cos(lat) * Math.cos(lon), Math.sin(lat), -Math.cos(lat) * Math.sin(lon));
    const baseTh = Math.atan2(v.x, v.z);
    if (m === 'earth') {
      const thOff = CFG.earthTheta != null ? CFG.earthTheta : -0.35;
      const phi = CFG.earthPhi != null ? CFG.earthPhi : clamp(Math.acos(v.y) + 0.14, 0.35, Math.PI - 0.35);
      P.orb.tth = baseTh + thOff;
      P.orb.tph = clamp(phi, 0.15, Math.PI - 0.15);
      P.orb.td = clamp(CFG.earthDistance, 1.65, 14.0);
    } else if (m === 'space') {
      const thOff = CFG.spaceTheta != null ? CFG.spaceTheta : 0.45;
      const phi = CFG.spacePhi != null ? CFG.spacePhi : 1.18;
      P.orb.tth = baseTh + thOff;
      P.orb.tph = clamp(phi, 0.15, Math.PI - 0.15);
      P.orb.td = clamp(CFG.spaceDistance, 3.0, 160.0);
    }
    if (immediate) {
      P.orb.th = P.orb.tth;
      P.orb.ph = P.orb.tph;
      P.orb.d = P.orb.td;
    }
  }

  function refrW(w) {
    const [az, alt] = A.azAlt(w);
    if (alt < -1.9) return w;
    return A.worldOf(az, alt + A.refraction(alt));
  }

  function starW(v) {
    const w = A.mulMV(ST.M, v);
    return activeMode === 'ground' ? refrW(w) : w;
  }

  function limMag(fov) {
    const [base] = LP[CFG.lightPollution] || LP.suburb;
    let lim = base;
    if (CFG.showAtmosphere) {
      const sa = ST.bodies.sun.alt;
      const day = sa >= 5 ? -3.5
        : sa >= 0 ? lerp(-1.2, -3.5, sa / 5)
        : sa >= -6 ? lerp(2.6, -1.2, (sa + 6) / 6)
        : sa >= -12 ? lerp(base - 1.2, 2.6, (sa + 12) / 6)
        : sa >= -18 ? lerp(base, base - 1.2, (sa + 18) / 6)
        : base;
      lim = Math.min(lim, day);
      const m = ST.bodies.moon;
      if (m.alt > 0) lim -= 1.3 * m.illum * smooth(0, 15, m.alt) * smooth(-6, -14, sa);
    }
    return lim + clamp(1.6 * Math.log10(70 / fov), 0, 3.2);
  }

  function horizonSky() {
    const ss = ST.bodies.sun.world[1];
    const atm = CFG.showAtmosphere ? 1 : 0;
    const day = smooth(-0.035, 0.28, ss) * atm;
    const twi = smooth(-0.31, -0.02, ss) * (1 - smooth(0.03, 0.34, ss)) * atm;
    const lp = (LP[CFG.lightPollution] || LP.suburb)[2] * atm;
    const n = [0.012 + 0.12 * lp, 0.02 + 0.09 * lp, 0.045 + 0.05 * lp];
    return [0, 1, 2].map((k) => n[k] * (1 - day) + [0.6, 0.75, 0.92][k] * day + [0.55, 0.32, 0.28][k] * twi * 0.7 * (0.3 + 0.7 * smooth(-0.31, -0.04, ss)));
  }

  function updateGround(now, dtSec) {
    const st = ST;
    if (CFG.autoDrift && !dragState.active && !CFG.snapshotMode && !CFG.interactive) {
      viewState.az = A.norm360(viewState.az + dtSec * 0.65);
    }
    const c = G.cam;
    const asp = VW / VH;
    c.aspect = asp;
    c.fov = asp >= 1 ? 2 * Math.atan(Math.tan((viewState.fov / 2) * D2R) / asp) * R2D : viewState.fov;
    c.updateProjectionMatrix();
    c.position.set(0, 0, 0);
    viewState.alt = clamp(viewState.alt, -85, 85);
    const f = A.worldOf(viewState.az, viewState.alt);
    c.up.set(0, 1, 0);
    c.lookAt(f[0], f[1], f[2]);

    setMat(G.cel, st.M);
    setMat(G.date, st.H);

    const lim = limMag(viewState.fov);
    const scale = 3.1 * Math.pow(70 / viewState.fov, 0.2);
    for (const mat of [G.starMat, G.plMat]) {
      const q = mat.uniforms;
      q.uLim.value = lim;
      q.uScale.value = scale;
      q.uPx.value = PR();
      q.uTime.value = now / 1000;
      q.uTwinkle.value = CFG.showAtmosphere ? 1 : 0;
      q.uExt.value = CFG.showAtmosphere ? 1 : 0;
      q.uRefr.value = 1;
      q.uCut.value = CFG.showHorizon ? 1 : 0;
    }
    G.plMat.uniforms.uScale.value = scale * 1.15;

    const sun = st.bodies.sun, moon = st.bodies.moon;
    const night = smooth(-4, -16, sun.alt);
    const lpCfg = LP[CFG.lightPollution] || LP.suburb;
    const mwI = (CFG.showAtmosphere ? lpCfg[1] * night * (1 - 0.65 * moon.illum * smooth(-2, 10, moon.alt)) : 0.9) * 0.95;
    G.mw.visible = CFG.showMilkyWay && mwI > 0.01;
    G.mw.material.uniforms.uI.value = mwI;
    G.mw.material.uniforms.uCut.value = CFG.showHorizon ? 1 : 0;

    const lineVis = CFG.showAtmosphere ? lerp(0.45, 1.0, night) : 1.0;
    G.conMat.uniforms.uAlpha.value = 0.56 * lineVis;
    G.conMat.uniforms.uRefr.value = 1;
    G.conMat.uniforms.uCut.value = CFG.showHorizon ? 1 : 0;
    G.con.visible = CFG.showConstellations;

    G.eclMat.uniforms.uAlpha.value = 0.36 * lineVis;
    G.eclMat.uniforms.uRefr.value = 1;
    G.eclMat.uniforms.uCut.value = CFG.showHorizon ? 1 : 0;
    G.ecl.visible = CFG.showConstellations;

    const d = G.domeMat.uniforms;
    d.uSun.value.set(...sun.world);
    d.uMoon.value.set(...moon.world);
    d.uMoonI.value = moon.illum;
    d.uLP.value = lpCfg[2];
    d.uAtm.value = CFG.showAtmosphere ? 1 : 0;
    d.uGround.value = CFG.showHorizon ? 1 : 0;
    const day = CFG.showAtmosphere ? smooth(-0.035, 0.28, sun.world[1]) : 0;
    const hz = horizonSky();
    d.uLand.value.setRGB(
      lerp(hz[0] * 0.05 + 0.004, 0.09, day),
      lerp(hz[1] * 0.05 + 0.005, 0.12, day),
      lerp(hz[2] * 0.06 + 0.007, 0.07, day)
    );

    G.pl.visible = CFG.showPlanets;
    A.PLANETS.forEach((p, i) => {
      const b = st.bodies[p];
      G.plPos.set(b.world, i * 3);
      G.plMag[i] = b.mag;
    });
    G.pl.geometry.attributes.position.needsUpdate = true;
    G.pl.geometry.attributes.aMag.needsUpdate = true;

    const sw = toV3(sun.world), swA = toV3(refrW(sun.world));
    G.sun.position.copy(swA).multiplyScalar(1200);
    G.sun.quaternion.copy(G.cam.quaternion);
    G.sun.scale.setScalar(1200 * Math.tan(sun.radiusDeg * D2R) / 0.12);
    G.sunMat.uniforms.uCut.value = CFG.showHorizon ? 1 : 0;

    const mw = toV3(refrW(moon.world));
    const ms = 1100 * Math.tan(moon.radiusDeg * D2R) * CFG.moonScale;
    const x = mw.clone().negate().normalize();
    const en = toV3(A.mulMV(st.H, [0, -Math.sin(st.eps * D2R), Math.cos(st.eps * D2R)]));
    const y = en.sub(x.clone().multiplyScalar(en.dot(x))).normalize();
    const z = new THREE.Vector3().crossVectors(x, y);
    G.moon.matrix.makeBasis(x, y, z).scale(new THREE.Vector3(ms, ms, ms)).setPosition(mw.clone().multiplyScalar(1100));
    G.moon.matrixWorldNeedsUpdate = true;
    G.moonMat.uniforms.uSun.value.copy(sw);
    G.moonMat.uniforms.uCut.value = CFG.showHorizon ? 1 : 0;

    G.moonGlow.position.copy(mw).multiplyScalar(1090);
    G.moonGlow.quaternion.copy(G.cam.quaternion);
    G.moonGlow.scale.setScalar(ms * 7);
    G.moonGlowMat.uniforms.uI.value = (CFG.showAtmosphere ? 0.32 : 0.12) * moon.illum * (1 - day * 0.8);
    G.moonGlowMat.uniforms.uCut.value = CFG.showHorizon ? 1 : 0;

    if (G.land) {
      G.land.visible = CFG.showHorizon && CFG.landscape !== 'none';
      const lu = G.land.material.uniforms;
      lu.uFar.value.setRGB(
        lerp(hz[0] * 0.3 + 0.02, 0.36, day * 0.6),
        lerp(hz[1] * 0.32 + 0.026, 0.45, day * 0.6),
        lerp(hz[2] * 0.45 + 0.046, 0.58, day * 0.6)
      );
      lu.uNear.value.setRGB(
        lerp(hz[0] * 0.05 + 0.004, 0.09, day),
        lerp(hz[1] * 0.05 + 0.005, 0.12, day),
        lerp(hz[2] * 0.06 + 0.007, 0.07, day)
      );
      lu.uLight.value = 1 - day;
    }
  }

  function updateSpaceOrEarth(now, dtSec, isEarthMode) {
    const st = ST;
    const SMP = A.mulMM(SM, st.P);
    setMat(P.cel, SMP);
    setMat(P.date, SM);

    P.earth.rotation.y = st.gmst * D2R;
    if (P.cloudMat) {
      P.cloudMat.uniforms.uTime.value = now / 1000;
      P.clouds.rotation.y = (now / 1000) * 0.0028;
    }
    const lat = CFG.lat * D2R, lon = CFG.lon * D2R;
    const nrm = new THREE.Vector3(Math.cos(lat) * Math.cos(lon), Math.sin(lat), -Math.cos(lat) * Math.sin(lon));
    P.obs.position.copy(nrm);
    P.obs.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), nrm);

    P.obs.visible = CFG.showObserverMarker;
    P.obsDisk.visible = !isEarthMode;
    P.obsRing.visible = !isEarthMode;
    P.obsZen.visible = !isEarthMode;
    P.obsPin.visible = CFG.showObserverMarker;

    const zEq = [Math.cos(lat) * A.cosd(st.lst), Math.cos(lat) * A.sind(st.lst), Math.sin(lat)];
    P.starMat.uniforms.uZen.value.set(...A.mulMV(A.transpose(st.P), zEq));
    P.starMat.uniforms.uZenDim.value = isEarthMode ? 0 : 1;
    P.starMat.uniforms.uLim.value = isEarthMode ? 5.9 : 5.6;
    P.starMat.uniforms.uPx.value = PR();
    P.starMat.uniforms.uTime.value = now / 1000;
    P.starMat.uniforms.uScale.value = (isEarthMode ? 1.85 : 2.15) * Math.pow(50 / P.cam.fov, 0.2);

    const sunT = toV3(A.mulMV(SM, st.bodies.sun.eq));
    P.earthMat.uniforms.uSun.value.copy(sunT);
    P.moonMat.uniforms.uSun.value.copy(sunT);
    P.sun.position.copy(sunT).multiplyScalar(SPH - 1);
    P.sun.quaternion.copy(P.cam.quaternion);
    P.sun.visible = true;

    const mg = toV3(A.mulMV(SM, st.bodies.moon.eqGeo));
    const moonDist = isEarthMode ? 6.2 : 7.5;
    const mpos = mg.clone().multiplyScalar(moonDist);
    const x = mg.clone().negate();
    const en = toV3(A.mulMV(SM, [0, -Math.sin(st.eps * D2R), Math.cos(st.eps * D2R)]));
    const y = en.sub(x.clone().multiplyScalar(en.dot(x))).normalize();
    const z = new THREE.Vector3().crossVectors(x, y);
    P.moon.matrix.makeBasis(x, y, z).setPosition(mpos);
    P.moon.matrixWorldNeedsUpdate = true;

    const simMs = currentSimMs();
    if (!P.orbitAt || Math.abs(P.orbitAt - simMs) > 86400000 || P.orbitDist !== moonDist) {
      P.orbitAt = simMs;
      P.orbitDist = moonDist;
      const pts = [];
      for (let k = 0; k <= 64; k++) {
        const T = A.centuries(A.tdOf(A.jdOf(simMs + (k / 64) * 27.32 * 86400000)));
        const m = A.moonEcl(T);
        pts.push(toV3(A.mulMV(SM, A.eclToEq(m.lon, m.lat, A.obliquity(T)))).multiplyScalar(moonDist));
      }
      P.moonOrbit.geometry.dispose();
      P.moonOrbit.geometry = new THREE.BufferGeometry().setFromPoints(pts);
    }

    A.PLANETS.forEach((p, i) => {
      P.plPos.set(A.mulMV(SM, st.bodies[p].eq), i * 3);
      P.plMag[i] = clamp(st.bodies[p].mag, -3, 6) - 1.2;
    });
    P.pl.geometry.attributes.position.needsUpdate = true;
    P.pl.geometry.attributes.aMag.needsUpdate = true;

    // Visual distinction between Celestial Sphere ('space') and Live Earth ('earth'),
    // while preserving subtle constellations and planets in Earth mode for rich sky context.
    P.mw.visible = CFG.showMilkyWay;
    P.mw.material.uniforms.uI.value = isEarthMode ? 0.58 : 0.55;
    P.pl.visible = CFG.showPlanets;
    P.plMat.uniforms.uPx.value = PR();
    P.plMat.uniforms.uTime.value = now / 1000;
    P.con.visible = CFG.showConstellations;
    P.conMat.uniforms.uAlpha.value = isEarthMode ? 0.34 : 0.62;
    P.eq.visible = !isEarthMode;
    P.equ.visible = !isEarthMode;
    P.ecl.visible = !isEarthMode;
    P.axis.visible = !isEarthMode;
    P.shell.visible = !isEarthMode;
    P.moonOrbit.visible = !isEarthMode;

    const b = P.orb;
    if (CFG.autoDrift && !dragState.active && !CFG.snapshotMode && !CFG.interactive) {
      b.tth += dtSec * (isEarthMode ? 0.032 : 0.042);
    }
    b.th = lerp(b.th, b.tth, 0.14);
    b.ph = lerp(b.ph, b.tph, 0.14);
    b.d = lerp(b.d, b.td, 0.14);
    P.cam.aspect = VW / VH;
    P.cam.updateProjectionMatrix();
    P.cam.position.set(
      b.d * Math.sin(b.ph) * Math.sin(b.th),
      b.d * Math.cos(b.ph),
      b.d * Math.sin(b.ph) * Math.cos(b.th)
    );
    P.cam.lookAt(0, 0, 0);
  }

  // ---------------- Labels (Rich Observatory Atlas Typography) ----------------
  const LB = { pool: [], used: 0, rects: [], hudRect: null, sizeCache: new Map() };
  const _v = new THREE.Vector3();
  const _w = new THREE.Vector3();
  const _oc = new THREE.Vector3();
  const _od = new THREE.Vector3();

  const textW = (t, scale = 1.0) => {
    if (!t) return 0;
    let w = 0;
    for (const ch of t) w += ch.charCodeAt(0) > 0x2e80 ? 11.4 : 6.4;
    return w * scale;
  };

  function formatMag(mag) {
    if (!Number.isFinite(mag)) return '';
    return CFG.lang === 'en' ? `${mag.toFixed(1)}m` : `${mag.toFixed(1)}등`;
  }

  function formatLY(ly) {
    if (!Number.isFinite(ly) || ly <= 0) return '';
    if (CFG.lang === 'en') {
      if (ly >= 1000000) return `${(ly / 1000000).toFixed(1)}M ly`;
      if (ly >= 10000) return `${Math.round(ly / 1000)}k ly`;
      if (ly >= 100) return `${Math.round(ly)} ly`;
      return `${ly.toFixed(1)} ly`;
    }
    if (ly >= 10000) {
      const man = ly / 10000;
      return man >= 100 ? `${Math.round(man)}만광년` : `${man.toFixed(1)}만광년`;
    }
    if (ly >= 100) return `${Math.round(ly).toLocaleString('ko-KR')}광년`;
    return `${ly.toFixed(1)}광년`;
  }

  function dsoSymbol(kind) {
    if (kind === 'galaxy') return '◎';
    if (kind === 'nebula') return '✦';
    return '◇';
  }

  function planetHex(id) {
    const c = PCOL[id];
    if (!c) return '#ffe7a8';
    return `rgb(${Math.round(c[0] * 255)},${Math.round(c[1] * 255)},${Math.round(c[2] * 255)})`;
  }

  function buildLabelElement(el, opts) {
    const key = `${opts.cls}|${opts.dot || ''}|${opts.sym || ''}|${opts.tag || ''}|${opts.name || ''}|${opts.sub || ''}`;
    if (el._k === key) return;
    el._k = key;
    el.className = 'lb ' + opts.cls;
    while (el.firstChild) el.removeChild(el.firstChild);
    if (opts.dot) {
      const d = document.createElement('span');
      d.className = 'dot';
      d.style.color = opts.dot;
      d.style.backgroundColor = opts.dot;
      el.appendChild(d);
    }
    if (opts.sym) {
      const s = document.createElement('span');
      s.className = 'sym';
      s.textContent = opts.sym;
      el.appendChild(s);
    }
    if (opts.tag) {
      const tg = document.createElement('span');
      tg.className = 'tag';
      tg.textContent = opts.tag;
      el.appendChild(tg);
    }
    if (opts.name) {
      const nm = document.createElement('span');
      nm.className = 'name';
      nm.textContent = opts.name;
      el.appendChild(nm);
    }
    if (opts.sub) {
      const sb = document.createElement('span');
      sb.className = 'sub';
      sb.textContent = opts.sub;
      el.appendChild(sb);
    }
  }

  function estimateLabelWidth(opts, compact) {
    const scale = compact ? 0.88 : 1.0;
    let w = 0;
    if (opts.dot) w += 9;
    if (opts.sym) w += 13;
    if (opts.tag) w += textW(opts.tag, 0.85 * scale) + 14;
    if (opts.name) w += textW(opts.name, scale);
    if (opts.sub) w += textW(opts.sub, 0.86 * scale) + 6;
    return w;
  }

  function rectsOverlap(a, b) {
    return a[0] < b[2] && a[2] > b[0] && a[1] < b[3] && a[3] > b[1];
  }

  function lbAddRich(x, y, opts, force = false, centered = false) {
    const compact = VW < 720 || VH < 420;
    const cls = compact ? `${opts.cls} compact` : opts.cls;
    const finalOpts = { ...opts, cls };
    const key = `${finalOpts.cls}|${finalOpts.dot || ''}|${finalOpts.sym || ''}|${finalOpts.tag || ''}|${finalOpts.name || ''}|${finalOpts.sub || ''}`;
    const cached = LB.sizeCache.get(key);
    const w = cached ? cached[0] : estimateLabelWidth(finalOpts, compact);
    const h = cached ? cached[1] : (compact ? 14 : 17);
    const padX = compact ? 5 : 8;
    const padY = compact ? 3 : 5;
    const lx = centered ? (x - w / 2) : (x + 7);
    let ly = y - h / 2;

    if (lx + w < 6 || ly + h < 6 || lx > VW - 6 || ly > VH - 6) return false;
    if (!force && (lx < 4 || lx + w > VW - 4 || ly < 4 || ly + h > VH - 4)) return false;

    const makeRect = (yPos) => [lx - padX, yPos - padY, lx + w + padX, yPos + h + padY];
    let r = makeRect(ly);
    if (force) {
      // High-priority labels (Sun, Moon, Observer, Cardinals) never overlap the HUD card
      // and search non-colliding vertical offsets (including clearing above the HUD if needed).
      const offsets = [0, -(h + 8), (h + 8), -(h + 8) * 2, (h + 8) * 2];
      const candYs = offsets.map((dy) => clamp(ly + dy, 4, Math.max(4, VH - h - 4)));
      if (LB.hudRect && rectsOverlap(r, LB.hudRect)) {
        const aboveHudY = LB.hudRect[1] - h - padY - 6;
        if (aboveHudY >= 4) candYs.push(aboveHudY);
      }
      let placedClean = false;
      for (const candY of candYs) {
        const candR = makeRect(candY);
        let hits = false;
        for (const q of LB.rects) {
          if (rectsOverlap(candR, q)) { hits = true; break; }
        }
        if (!hits) {
          ly = candY;
          r = candR;
          placedClean = true;
          break;
        }
      }
      if (!placedClean && LB.hudRect && rectsOverlap(r, LB.hudRect)) {
        return false;
      }
    } else {
      for (const q of LB.rects) {
        if (rectsOverlap(r, q)) return false;
      }
    }
    LB.rects.push(r);
    let el = LB.pool[LB.used];
    if (!el) {
      el = document.createElement('div');
      labelsEl.appendChild(el);
      LB.pool.push(el);
    }
    LB.used++;
    buildLabelElement(el, finalOpts);
    el.style.transform = `translate(${lx.toFixed(1)}px,${ly.toFixed(1)}px)`;
    el.style.display = '';
    if (!cached) {
      const mw = el.offsetWidth;
      const mh = el.offsetHeight;
      if (mw > 0 && mh > 0) {
        if (LB.sizeCache.size > 600) LB.sizeCache.clear();
        LB.sizeCache.set(key, [mw, mh]);
      }
    }
    return true;
  }

  function lbAdd(text, x, y, cls, force) {
    return lbAddRich(x, y, { cls, name: text }, force, false);
  }
  function lbCenter(text, x, y, cls) {
    return lbAddRich(x, y, { cls, name: text }, true, true);
  }
  function scr(cam, p) {
    _v.copy(p).project(cam);
    if (_v.z > 1 || _v.z < -1) return null;
    return [(_v.x * 0.5 + 0.5) * VW, (-_v.y * 0.5 + 0.5) * VH];
  }
  function groundScr(w) {
    const f = new THREE.Vector3(0, 0, -1).applyQuaternion(G.cam.quaternion);
    if (f.x * w[0] + f.y * w[1] + f.z * w[2] < 0.05) return null;
    return scr(G.cam, _w.set(w[0] * 1000, w[1] * 1000, w[2] * 1000));
  }
  function visibleGround(w) {
    if (!CFG.showHorizon) return true;
    const [az, alt] = A.azAlt(w);
    return alt > landAlt(az) + 0.2;
  }

  /// Returns true when the line of sight from `camPos` to `worldPoint` passes through
  /// the Earth + atmosphere sphere at the origin (preventing background star/constellation
  /// labels from cluttering across Earth's surface in Earth & Celestial Sphere modes).
  function isOccludedByEarth(camPos, worldPoint, radius = 1.14) {
    _od.copy(worldPoint).sub(camPos);
    const segLenSq = _od.lengthSq();
    if (segLenSq < 1e-6) return false;
    _oc.copy(camPos);
    const t = clamp(-_oc.dot(_od) / segLenSq, 0, 1);
    if (t <= 0 || t >= 1) return false;
    _oc.addScaledVector(_od, t);
    return _oc.lengthSq() < radius * radius;
  }

  function starLabelParts(s, rich, compact) {
    const primary = CFG.lang === 'en' ? s.en : (s.ko || s.en);
    const isMajor = s.mag <= 1.65;
    let sub = '';
    if (!compact) {
      if (rich && s.mag <= 2.45) {
        const bits = [];
        if (s.desig && s.con) bits.push(`${s.desig} ${s.con}`);
        bits.push(formatMag(s.mag));
        if (s.ly) bits.push(formatLY(s.ly));
        sub = bits.join(' · ');
      } else if (rich && s.mag <= 3.6) {
        const bits = [];
        if (s.desig && s.con) bits.push(`${s.desig} ${s.con}`);
        bits.push(formatMag(s.mag));
        sub = bits.join(' · ');
      } else if (s.mag <= 3.6) {
        sub = formatMag(s.mag);
      }
    } else if (isMajor) {
      const bits = [formatMag(s.mag)];
      if (s.ly) bits.push(formatLY(s.ly));
      sub = bits.join(' · ');
    } else if (s.mag <= 3.0) {
      sub = formatMag(s.mag);
    }
    return {
      cls: isMajor ? 'star major' : 'star',
      dot: s.hex,
      name: primary,
      sub,
    };
  }

  function conLabelParts(c, rich, compact) {
    const primary = conName(c);
    let sub = '';
    if (!compact && rich) {
      sub = CFG.lang === 'en' ? c.ab : c.en;
    }
    return { cls: 'con', name: primary, sub };
  }

  function dsoLabelParts(d, rich, compact) {
    const primary = CFG.lang === 'en' ? d.en : d.ko;
    const sub = (!compact && rich && d.ly) ? formatLY(d.ly) : '';
    return {
      cls: 'dso',
      sym: dsoSymbol(d.kind),
      tag: d.id,
      name: primary,
      sub,
    };
  }

  function moonLabelParts(moon, compact) {
    const phase = A.moonPhaseName ? A.moonPhaseName(moon, CFG.lang !== 'en') : '';
    const pct = `${Math.round(moon.illum * 100)}%`;
    const sub = compact ? pct : (phase ? `${phase} · ${pct}` : pct);
    return {
      cls: 'moon',
      dot: '#fff5d1',
      name: bodyName('moon'),
      sub,
    };
  }

  function drawLabels() {
    LB.used = 0;
    LB.rects = [];
    LB.hudRect = null;
    visibleHighlights = { planets: [], cons: [], stars: [], dsos: [] };

    // Reserve the visible HUD card box so celestial labels never hide underneath it.
    if (CFG.showHUD && hudEl && hudEl.classList.contains('show')) {
      const hr = hudEl.getBoundingClientRect();
      if (hr.width > 0 && hr.height > 0) {
        const box = [hr.left - 10, hr.top - 10, hr.right + 10, hr.bottom + 10];
        LB.hudRect = box;
        LB.rects.push(box);
      }
    }

    if (CFG.showLabels && ST) {
      const compact = VW < 720 || VH < 420;
      const rich = VW >= 820 && VH >= 480;
      const maxLabels = compact ? 26 : Math.min(110, Math.max(52, Math.floor((VW * VH) / 22000)));

      if (activeMode === 'ground') {
        const C = CFG.lang === 'en' ? ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'] : ['북', '북동', '동', '남동', '남', '남서', '서', '북서'];
        for (let k = 0; k < 8; k++) {
          const az = k * 45;
          const p = groundScr(A.worldOf(az, Math.max(landAlt(az), 0) + 1.4 * (viewState.fov / 65)));
          if (p) lbCenter(C[k], p[0], p[1] - 4, k % 2 ? 'card sub' : 'card');
        }
        const mlim = limMag(viewState.fov);
        if (CFG.showPlanets) {
          for (const id of ['sun', 'moon', ...A.PLANETS]) {
            const b = ST.bodies[id];
            if (!b) continue;
            if (id !== 'sun' && id !== 'moon' && b.mag > Math.max(mlim + 1.2, 5.8)) continue;
            const w = refrW(b.world);
            if (!visibleGround(w)) continue;
            const p = groundScr(w);
            if (!p) continue;
            if (id === 'moon') {
              lbAddRich(p[0] + 10, p[1], moonLabelParts(b, compact), true, false);
            } else if (id === 'sun') {
              lbAddRich(p[0] + 10, p[1], { cls: 'sun', dot: '#ffd478', name: bodyName('sun') }, true, false);
            } else {
              const placed = lbAddRich(p[0] + 3, p[1], {
                cls: 'pl',
                dot: planetHex(id),
                name: bodyName(id),
                sub: formatMag(b.mag),
              }, false, false);
              if (placed) visibleHighlights.planets.push(bodyName(id));
            }
          }
        }
        // Iconic Deep-Sky Objects (Nebulae, Galaxies, Star Clusters)
        for (const d of DSOS) {
          if (LB.used >= maxLabels) break;
          if (d.mag > Math.max(mlim + 2.8, 8.8) && viewState.fov > 55) continue;
          const w = starW(d.v);
          if (!visibleGround(w)) continue;
          const p = groundScr(w);
          if (p && lbAddRich(p[0] + 2, p[1], dsoLabelParts(d, rich, compact), false, false)) {
            visibleHighlights.dsos.push(d.id);
          }
        }
        // Major 1st-magnitude bright stars first (rich metadata)
        const starLim = clamp(2.85 + 1.8 * Math.log10(90 / viewState.fov), 2.3, 4.6);
        const effStarLim = Math.max(starLim, Math.min(mlim, 3.6));
        for (const s of NAMED.list) {
          if (LB.used >= maxLabels) break;
          if (s.mag > 1.75) break;
          const w = starW(sv(s.i));
          if (!visibleGround(w)) continue;
          const p = groundScr(w);
          if (p && lbAddRich(p[0], p[1], starLabelParts(s, rich, compact), false, false)) {
            visibleHighlights.stars.push(CFG.lang === 'en' ? s.en : (s.ko || s.en));
          }
        }
        // Seasonal Asterisms (Big Dipper, Summer/Winter/Spring Triangle, Great Square)
        if (CFG.showConstellations && viewState.fov < 130) {
          for (const a of ASTERS) {
            if (LB.used >= maxLabels) break;
            const w = starW(a.cen);
            if (!visibleGround(w)) continue;
            const p = groundScr(w);
            if (p) {
              lbAddRich(p[0], p[1] - 10, {
                cls: 'aster',
                sym: '△',
                name: CFG.lang === 'en' ? a.en : a.ko,
              }, false, true);
            }
          }
          // All 88 Constellations
          for (const c of CONS) {
            if (LB.used >= maxLabels) break;
            const w = starW(c.cen);
            if (!visibleGround(w)) continue;
            const p = groundScr(w);
            if (p && lbAddRich(p[0], p[1], conLabelParts(c, rich, compact), false, true)) {
              visibleHighlights.cons.push(conName(c));
            }
          }
        }
        // Secondary Named Stars (up to effStarLim)
        for (const s of NAMED.list) {
          if (LB.used >= maxLabels) break;
          if (s.mag <= 1.75) continue;
          if (s.mag > effStarLim) break;
          const w = starW(sv(s.i));
          if (!visibleGround(w)) continue;
          const p = groundScr(w);
          if (p) {
            lbAddRich(p[0], p[1], starLabelParts(s, rich, compact), false, false);
          }
        }
      } else if (activeMode === 'space' || activeMode === 'earth') {
        const isEarth = activeMode === 'earth';
        const SMP = A.mulMM(SM, ST.P);
        const camPos = P.cam.position;
        const camLen = camPos.length();
        const earthGuardRadius = isEarth ? 1.18 : 1.08;
        const projectCelestial = (unitEqVec) => {
          const worldPt = toV3(unitEqVec).multiplyScalar(SPH);
          if (camLen > SPH * 1.02 && worldPt.dot(camPos) < -SPH * 0.15) return null;
          if (isOccludedByEarth(camPos, worldPt, earthGuardRadius)) return null;
          return scr(P.cam, worldPt);
        };

        if (CFG.showObserverMarker) {
          const o = new THREE.Vector3();
          P.obs.getWorldPosition(o);
          const po = scr(P.cam, o.clone().multiplyScalar(1.05));
          if (po && o.clone().sub(camPos).dot(o) < 0) {
            lbAddRich(po[0] + 6, po[1], { cls: 'sun', dot: '#ffd478', name: CFG.locationName }, true, false);
          }
        }

        if (!isOccludedByEarth(camPos, P.sun.position, earthGuardRadius)) {
          const ps = scr(P.cam, P.sun.position);
          if (ps) lbAddRich(ps[0] + 10, ps[1], { cls: 'sun', dot: '#ffd478', name: bodyName('sun') }, true, false);
        }

        const moonWorld = new THREE.Vector3().setFromMatrixPosition(P.moon.matrix);
        if (!isOccludedByEarth(camPos, moonWorld, 1.04)) {
          const pm = scr(P.cam, moonWorld);
          if (pm) lbAddRich(pm[0] + 8, pm[1], moonLabelParts(ST.bodies.moon, compact), true, false);
        }

        if (CFG.showPlanets) {
          for (const p of A.PLANETS) {
            const b = ST.bodies[p];
            if (!b) continue;
            const q = projectCelestial(A.mulMV(SM, b.eq));
            if (q && lbAddRich(q[0] + 2, q[1], {
              cls: 'pl',
              dot: planetHex(p),
              name: bodyName(p),
              sub: formatMag(b.mag),
            }, false, false)) {
              visibleHighlights.planets.push(bodyName(p));
            }
          }
        }

        // Deep-Sky Objects around Earth / Celestial Sphere
        for (const d of DSOS) {
          if (LB.used >= maxLabels) break;
          if (d.mag > (isEarth ? 6.5 : 8.5)) continue;
          const q = projectCelestial(A.mulMV(SMP, d.v));
          if (q && lbAddRich(q[0] + 2, q[1], dsoLabelParts(d, rich, compact), false, false)) {
            visibleHighlights.dsos.push(d.id);
          }
        }

        // Bright 1st-magnitude named stars
        const spaceStarLim = isEarth
          ? (compact ? 2.1 : 3.25)
          : clamp(2.5 + 1.6 * Math.log10(20 / Math.max(3, P.orb.d)), 2.3, 4.0);
        for (const s of NAMED.list) {
          if (LB.used >= maxLabels) break;
          if (s.mag > 1.75) break;
          const q = projectCelestial(A.mulMV(SMP, sv(s.i)));
          if (q && lbAddRich(q[0], q[1], starLabelParts(s, rich, compact), false, false)) {
            visibleHighlights.stars.push(CFG.lang === 'en' ? s.en : (s.ko || s.en));
          }
        }

        // Seasonal Asterisms & All 88 Constellations
        if (CFG.showConstellations) {
          for (const a of ASTERS) {
            if (LB.used >= maxLabels) break;
            const q = projectCelestial(A.mulMV(SMP, a.cen));
            if (q) {
              lbAddRich(q[0], q[1] - 9, {
                cls: 'aster',
                sym: '△',
                name: CFG.lang === 'en' ? a.en : a.ko,
              }, false, true);
            }
          }
          for (const c of CONS) {
            if (LB.used >= maxLabels) break;
            const q = projectCelestial(A.mulMV(SMP, c.cen));
            if (q && lbAddRich(q[0], q[1], conLabelParts(c, rich, compact), false, true)) {
              visibleHighlights.cons.push(conName(c));
            }
          }
        }

        // Secondary named stars filling remaining open sky cleanly
        for (const s of NAMED.list) {
          if (LB.used >= maxLabels) break;
          if (s.mag <= 1.75) continue;
          if (s.mag > spaceStarLim) break;
          const q = projectCelestial(A.mulMV(SMP, sv(s.i)));
          if (q) {
            lbAddRich(q[0], q[1], starLabelParts(s, rich, compact), false, false);
          }
        }
      }
    }
    for (let i = LB.used; i < LB.pool.length; i++) {
      if (LB.pool[i].style.display !== 'none') LB.pool[i].style.display = 'none';
    }
  }

  // ---------------- HUD (Screen Saver optional clock/location/sky digest) ----------------
  let lastHudSec = -1;
  function updateHUD() {
    const allowHUD = !!CFG.showHUD && CFG.surface !== 'snapshot';
    hudEl.classList.toggle('show', allowHUD);
    if (hudClock) hudClock.style.display = allowHUD ? '' : 'none';
    if (!allowHUD) return;
    const now = new Date(currentSimMs());
    const sec = Math.floor(now.getTime() / 1000);
    if (sec === lastHudSec) return;
    lastHudSec = sec;
    const hh = String(now.getHours()).padStart(2, '0');
    const mm = String(now.getMinutes()).padStart(2, '0');
    hudClock.textContent = `${hh}:${mm}`;
    const locale = CFG.lang === 'en' ? 'en-US' : 'ko-KR';
    try {
      hudDate.textContent = now.toLocaleDateString(locale, { year: 'numeric', month: 'long', day: 'numeric', weekday: 'short' });
    } catch (_) {
      hudDate.textContent = now.toISOString().slice(0, 10);
    }
    const modeTitles = {
      ground: L('땅에서 보는 하늘', 'Ground Sky'),
      space: L('실시간 천구', 'Celestial Sphere'),
      earth: L('실시간 지구', 'Live Earth'),
    };
    hudMode.textContent = modeTitles[activeMode] || modeTitles.ground;
    const moon = ST ? ST.bodies.moon : null;
    const moonPhase = moon && A.moonPhaseName ? A.moonPhaseName(moon, CFG.lang !== 'en') : '';
    const moonPct = moon ? Math.round(moon.illum * 100) : null;
    const moonInfo = moonPct != null
      ? ` · ${moonPhase || L('달', 'Moon')} ${moonPct}%`
      : '';
    hudPlace.textContent = `${CFG.locationName}${moonInfo}`;

    if (hudSky) {
      const chunks = [];
      if (visibleHighlights.planets.length) {
        chunks.push(`${L('행성', 'Planets')} ${visibleHighlights.planets.slice(0, 4).join('·')}`);
      }
      if (visibleHighlights.cons.length) {
        chunks.push(`${L('별자리', 'Constellations')} ${visibleHighlights.cons.slice(0, 4).join('·')}`);
      }
      if (visibleHighlights.stars.length) {
        chunks.push(`${L('주요 별', 'Bright Stars')} ${visibleHighlights.stars.slice(0, 4).join('·')}`);
      }
      if (visibleHighlights.dsos.length) {
        chunks.push(`${L('심우주', 'Deep Sky')} ${visibleHighlights.dsos.slice(0, 3).join('·')}`);
      }
      const line = chunks.join('  |  ');
      hudSky.textContent = line;
      hudSky.classList.toggle('show', line.length > 0);
    }
  }

  // ---------------- Interactive Drag/Zoom & Camera Sync (Settings Preview) ----------------
  let cameraEmitTimer = null;
  function postCameraNow() {
    if (cameraEmitTimer) {
      clearTimeout(cameraEmitTimer);
      cameraEmitTimer = null;
    }
    if (!CFG.interactive || !ready) return;
    let payload = null;
    if (activeMode === 'ground') {
      CFG.azimuth = A.norm360(viewState.az);
      CFG.altitude = clamp(viewState.alt, -20, 85);
      CFG.fov = clamp(viewState.fov, 22, 115);
      payload = {
        mode: 'ground',
        azimuth: Number(CFG.azimuth.toFixed(2)),
        altitude: Number(CFG.altitude.toFixed(2)),
        fov: Number(CFG.fov.toFixed(2)),
      };
    } else if ((activeMode === 'earth' || activeMode === 'space') && P.orb) {
      const thOff = normSignedPi(P.orb.tth - observerBaseTheta());
      const phi = clamp(P.orb.tph, 0.15, Math.PI - 0.15);
      const minD = activeMode === 'earth' ? 1.65 : 3.0;
      const maxD = activeMode === 'earth' ? 14.0 : 160.0;
      const dist = clamp(P.orb.td, minD, maxD);
      if (activeMode === 'earth') {
        CFG.earthDistance = dist;
        CFG.earthTheta = thOff;
        CFG.earthPhi = phi;
      } else {
        CFG.spaceDistance = dist;
        CFG.spaceTheta = thOff;
        CFG.spacePhi = phi;
      }
      payload = {
        mode: activeMode,
        distance: Number(dist.toFixed(3)),
        theta: Number(thOff.toFixed(4)),
        phi: Number(phi.toFixed(4)),
      };
    }
    if (payload) {
      try {
        window.webkit?.messageHandlers?.skyCamera?.postMessage(payload);
      } catch (_) {}
    }
  }

  function scheduleCameraEmit(immediate) {
    if (!CFG.interactive || !ready) return;
    if (immediate) {
      postCameraNow();
      return;
    }
    if (cameraEmitTimer) return;
    cameraEmitTimer = setTimeout(postCameraNow, 150);
  }

  function applyZoomFactor(factor) {
    const k = clamp(finiteOr(factor, 1), 0.5, 2.0);
    if (activeMode === 'ground') {
      viewState.fov = clamp(viewState.fov * k, 22, 115);
    } else if (P.orb) {
      const minD = activeMode === 'earth' ? 1.65 : 3.0;
      const maxD = activeMode === 'earth' ? 14.0 : 160.0;
      P.orb.td = clamp(P.orb.td * k, minD, maxD);
    }
    dirty = true;
    scheduleCameraEmit(false);
  }

  const dragState = { active: false, moved: false, x: 0, y: 0 };
  canvas.addEventListener('pointerdown', (e) => {
    if (!CFG.interactive) return;
    dragState.active = true;
    dragState.moved = false;
    dragState.x = e.clientX;
    dragState.y = e.clientY;
    canvas.classList.add('drag');
    canvas.setPointerCapture?.(e.pointerId);
  });
  canvas.addEventListener('pointermove', (e) => {
    if (!CFG.interactive || !dragState.active) return;
    const dx = e.clientX - dragState.x;
    const dy = e.clientY - dragState.y;
    if (Math.abs(dx) > 0.2 || Math.abs(dy) > 0.2) dragState.moved = true;
    dragState.x = e.clientX;
    dragState.y = e.clientY;
    if (activeMode === 'ground') {
      const s = viewState.fov / Math.max(200, VH);
      viewState.az = A.norm360(viewState.az - dx * s);
      viewState.alt = clamp(viewState.alt + dy * s, -20, 85);
    } else if (P.orb) {
      P.orb.tth -= dx * 0.008;
      P.orb.tph = clamp(P.orb.tph - dy * 0.008, 0.15, Math.PI - 0.15);
    }
    dirty = true;
    scheduleCameraEmit(false);
  });
  const endDrag = () => {
    const wasMoved = dragState.moved;
    dragState.active = false;
    dragState.moved = false;
    canvas.classList.remove('drag');
    if (wasMoved) scheduleCameraEmit(true);
  };
  canvas.addEventListener('pointerup', endDrag);
  canvas.addEventListener('pointercancel', endDrag);
  canvas.addEventListener('wheel', (e) => {
    if (!CFG.interactive) return;
    e.preventDefault();
    const k = e.deltaY > 0 ? 1.08 : 0.92;
    applyZoomFactor(k);
  }, { passive: false });

  // ---------------- Resize & Mode Switching ----------------
  function resize() {
    VW = Math.max(1, window.innerWidth);
    VH = Math.max(1, window.innerHeight);
    const pr = PR();
    renderer.setPixelRatio(pr);
    renderer.setSize(VW, VH, false);
    for (const m of THICK) m.uniforms.uRes.value.set(VW, VH);
    dirty = true;
    if (ready && !paused && isPeriodicMode()) {
      renderFrame(performance.now(), 0);
    }
  }
  window.addEventListener('resize', resize);

  function switchActiveMode(nextMode, fade) {
    if (cycleFadeTimer) {
      clearTimeout(cycleFadeTimer);
      cycleFadeTimer = null;
      stageEl.classList.remove('fading');
    }
    const target = ['ground', 'space', 'earth'].includes(nextMode) ? nextMode : 'ground';
    const apply = () => {
      activeMode = target;
      if (target === 'ground') {
        viewState.az = CFG.azimuth;
        viewState.alt = CFG.altitude;
        viewState.fov = CFG.fov;
      } else if (target === 'space' || target === 'earth') {
        aimOrbitForMode(target, true);
      }
      lastHudSec = -1;
      dirty = true;
      if (ready && !paused && isPeriodicMode()) {
        renderFrame(performance.now(), 0);
      }
    };
    if (fade && target !== activeMode) {
      stageEl.classList.add('fading');
      cycleFadeTimer = setTimeout(() => {
        cycleFadeTimer = null;
        apply();
        stageEl.classList.remove('fading');
      }, 420);
    } else {
      apply();
    }
  }

  function applyConfig(patch) {
    if (!patch || typeof patch !== 'object') return;
    const prevMode = CFG.mode;
    const prevLand = CFG.landscape;
    const prevAz = CFG.azimuth;
    const prevAlt = CFG.altitude;
    const prevFov = CFG.fov;
    const prevEarthD = CFG.earthDistance;
    const prevEarthTh = CFG.earthTheta;
    const prevEarthPh = CFG.earthPhi;
    const prevSpaceD = CFG.spaceDistance;
    const prevSpaceTh = CFG.spaceTheta;
    const prevSpacePh = CFG.spacePhi;
    Object.assign(CFG, patch);
    CFG.lat = clamp(finiteOr(CFG.lat, 37.5665), -90, 90);
    CFG.lon = clamp(finiteOr(CFG.lon, 126.9780), -180, 180);
    if (patch && patch.frameIntervalSec != null && Number.isFinite(Number(patch.frameIntervalSec))) {
      const iv = Number(patch.frameIntervalSec);
      if (iv >= 1) {
        CFG.frameIntervalSec = clamp(iv, 1, 86400);
        CFG.fps = 0;
      } else {
        CFG.fps = clamp(finiteOr(CFG.fps, 24), 5, 60);
        CFG.frameIntervalSec = 1 / CFG.fps;
      }
    } else if (CFG.fps === 0 && Number.isFinite(CFG.frameIntervalSec) && CFG.frameIntervalSec >= 1) {
      CFG.frameIntervalSec = clamp(CFG.frameIntervalSec, 1, 86400);
    } else {
      CFG.fps = clamp(finiteOr(CFG.fps, 24), 5, 60);
      CFG.frameIntervalSec = 1 / CFG.fps;
    }
    CFG.fov = clamp(finiteOr(CFG.fov, 72), 22, 115);
    CFG.altitude = clamp(finiteOr(CFG.altitude, 24), -20, 85);
    CFG.azimuth = A.norm360(finiteOr(CFG.azimuth, 180));
    CFG.earthDistance = clamp(finiteOr(CFG.earthDistance, 3.25), 1.65, 14.0);
    CFG.earthTheta = finiteOrNull(CFG.earthTheta);
    CFG.earthPhi = CFG.earthPhi == null ? null : clamp(finiteOr(CFG.earthPhi, 1.05), 0.15, Math.PI - 0.15);
    CFG.spaceDistance = clamp(finiteOr(CFG.spaceDistance, 14.5), 3.0, 160.0);
    CFG.spaceTheta = finiteOrNull(CFG.spaceTheta);
    CFG.spacePhi = CFG.spacePhi == null ? null : clamp(finiteOr(CFG.spacePhi, 1.18), 0.15, Math.PI - 0.15);
    CFG.cycleIntervalSec = clamp(finiteOr(CFG.cycleIntervalSec, 180), 15, 86400);
    CFG.timeScale = clamp(finiteOr(CFG.timeScale, 1), 1, 3600);

    document.body.classList.toggle('interactive', !!CFG.interactive);

    if (CFG.azimuth !== prevAz) viewState.az = CFG.azimuth;
    if (CFG.altitude !== prevAlt) viewState.alt = CFG.altitude;
    if (CFG.fov !== prevFov) viewState.fov = CFG.fov;

    const earthCamChanged = CFG.earthDistance !== prevEarthD || CFG.earthTheta !== prevEarthTh || CFG.earthPhi !== prevEarthPh;
    const spaceCamChanged = CFG.spaceDistance !== prevSpaceD || CFG.spaceTheta !== prevSpaceTh || CFG.spacePhi !== prevSpacePh;

    if (ready) {
      if (CFG.landscape !== prevLand) buildLand();
      computeState();
      if (CFG.mode !== 'cycle' && cycleFadeTimer) {
        clearTimeout(cycleFadeTimer);
        cycleFadeTimer = null;
        stageEl.classList.remove('fading');
      }
      const snapOrbit = !!CFG.snapshotMode || isPeriodicMode();
      if (CFG.mode === 'cycle') {
        if (prevMode !== 'cycle') {
          cycleIndex = 0;
          lastCycleAt = Date.now();
          switchActiveMode(CYCLE_ORDER[0], false);
        } else if ((activeMode === 'earth' && earthCamChanged) || (activeMode === 'space' && spaceCamChanged)) {
          aimOrbitForMode(activeMode, snapOrbit);
        }
      } else if (CFG.mode !== activeMode) {
        switchActiveMode(CFG.mode, false);
      } else if (activeMode === 'earth' && (earthCamChanged || !dragState.active)) {
        aimOrbitForMode('earth', snapOrbit);
      } else if (activeMode === 'space' && (spaceCamChanged || !dragState.active)) {
        aimOrbitForMode('space', snapOrbit);
      }
      lastHudSec = -1;
      dirty = true;
      lastPeriodicRenderAt = Date.now();
      renderFrame(performance.now(), 0);
      rescheduleRenderLoop();
    }
  }

  // ---------------- Render Loop (FPS-capped, Periodic Low-Power & Pause-aware) ----------------
  let lastFrameAt = 0;
  let lastComputeAt = 0;
  let lastPeriodicRenderAt = Date.now();
  let rafId = null;
  let periodicTimerId = null;

  function isPeriodicMode() {
    return !CFG.interactive && !CFG.snapshotMode
      && Number.isFinite(CFG.frameIntervalSec) && CFG.frameIntervalSec >= 1;
  }

  function rescheduleRenderLoop() {
    if (periodicTimerId) {
      clearTimeout(periodicTimerId);
      periodicTimerId = null;
    }
    if (paused || !ready || CFG.snapshotMode) {
      if (rafId) {
        cancelAnimationFrame(rafId);
        rafId = null;
      }
      return;
    }
    if (isPeriodicMode()) {
      if (rafId) {
        cancelAnimationFrame(rafId);
        rafId = null;
      }
      const intervalMs = Math.round(clamp(CFG.frameIntervalSec, 1, 86400) * 1000);
      const elapsedMs = Math.max(0, Date.now() - lastPeriodicRenderAt);
      const delayMs = Math.max(250, intervalMs - elapsedMs);
      periodicTimerId = setTimeout(() => {
        periodicTimerId = null;
        if (paused || !ready || !isPeriodicMode()) return;
        lastPeriodicRenderAt = Date.now();
        lastComputeAt = 0;
        renderFrame(performance.now(), 0);
        rescheduleRenderLoop();
      }, delayMs);
    } else {
      if (!rafId) {
        rafId = requestAnimationFrame(tick);
      }
    }
  }

  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && ready && !paused && isPeriodicMode()) {
      const intervalMs = Math.round(clamp(CFG.frameIntervalSec, 1, 86400) * 1000);
      if (Date.now() - lastPeriodicRenderAt >= intervalMs) {
        lastPeriodicRenderAt = Date.now();
        lastComputeAt = 0;
        renderFrame(performance.now(), 0);
      }
      rescheduleRenderLoop();
    }
  });

  function renderFrame(now, dtSec) {
    if (!ready) return;
    if (CFG.mode === 'cycle' && !CFG.snapshotMode) {
      const wallNow = Date.now();
      if (wallNow - lastCycleAt >= CFG.cycleIntervalSec * 1000) {
        lastCycleAt = wallNow;
        cycleIndex = (cycleIndex + 1) % CYCLE_ORDER.length;
        switchActiveMode(CYCLE_ORDER[cycleIndex], true);
      }
    }
    if (!ST || now - lastComputeAt >= 1000 || CFG.timeScale > 1) {
      lastComputeAt = now;
      computeState();
    }
    if (activeMode === 'ground') {
      updateGround(now, dtSec);
      renderer.render(G.scene, G.cam);
    } else {
      updateSpaceOrEarth(now, dtSec, activeMode === 'earth');
      renderer.render(P.scene, P.cam);
    }
    drawLabels();
    updateHUD();
  }

  function tick(now) {
    if (isPeriodicMode() || paused || CFG.snapshotMode) {
      rafId = null;
      return;
    }
    rafId = requestAnimationFrame(tick);
    if (!ready) return;
    const minInterval = 1000 / Math.max(5, CFG.fps);
    const elapsed = now - lastFrameAt;
    if (!dirty && elapsed < minInterval) return;
    const dtSec = lastFrameAt > 0 ? Math.min(0.25, elapsed / 1000) : 0;
    lastFrameAt = now;
    dirty = false;
    renderFrame(now, dtSec);
  }

  function checkAllReady() {
    if (texFailed || contextLost) {
      notifyReady(false);
      return;
    }
    if (ready && loadedTexSuccess >= REQUIRED_TEX) {
      renderFrame(performance.now(), 0);
      setTimeout(() => {
        if (!texFailed && !contextLost) {
          renderFrame(performance.now(), 0);
          notifyReady(true);
        }
      }, 32);
    }
  }

  // ---------------- Public Native Bridge ----------------
  window.MACSUITE_SKY = {
    configure(patch) {
      applyConfig(patch);
    },
    setPaused(flag) {
      userPaused = !!flag;
      paused = userPaused || contextLost;
      if (!paused && ready) {
        lastFrameAt = performance.now();
        dirty = true;
        if (isPeriodicMode()) {
          const intervalMs = Math.round(clamp(CFG.frameIntervalSec, 1, 86400) * 1000);
          if (Date.now() - lastPeriodicRenderAt >= intervalMs) {
            lastPeriodicRenderAt = Date.now();
            lastComputeAt = 0;
            renderFrame(performance.now(), 0);
          }
        }
      }
      rescheduleRenderLoop();
    },
    zoomBy(factor) {
      if (!ready) return;
      applyZoomFactor(factor);
      postCameraNow();
    },
    resetCamera(targetMode) {
      const m = targetMode || activeMode;
      if (m === 'ground') {
        CFG.azimuth = 180;
        CFG.altitude = 24;
        CFG.fov = 72;
        viewState.az = 180;
        viewState.alt = 24;
        viewState.fov = 72;
      } else if (m === 'earth') {
        CFG.earthDistance = 3.25;
        CFG.earthTheta = null;
        CFG.earthPhi = null;
        if (activeMode === 'earth') aimOrbitForMode('earth', true);
      } else if (m === 'space') {
        CFG.spaceDistance = 14.5;
        CFG.spaceTheta = null;
        CFG.spacePhi = null;
        if (activeMode === 'space') aimOrbitForMode('space', true);
      }
      dirty = true;
      if (ready) renderFrame(performance.now(), 0);
    },
    renderNow() {
      if (!ready || contextLost) return false;
      computeState();
      renderFrame(performance.now(), 0);
      return true;
    },
    isReady() {
      return ready && !texFailed && !contextLost && loadedTexSuccess >= REQUIRED_TEX;
    },
  };

  // ---------------- Bootstrap ----------------
  // Read optional initial config from URL query string (?mode=earth&hud=1&interactive=1)
  try {
    const qp = new URLSearchParams(window.location.search);
    const initPatch = {};
    if (qp.get('mode')) initPatch.mode = qp.get('mode');
    if (qp.get('lang')) initPatch.lang = qp.get('lang');
    if (qp.get('hud') === '1') initPatch.showHUD = true;
    if (qp.get('interactive') === '1') initPatch.interactive = true;
    if (qp.get('snapshot') === '1') initPatch.snapshotMode = true;
    applyConfig(initPatch);
  } catch (_) {}

  loadCatalogs().then(() => {
    buildGround();
    buildSpace();
    resize();
    ready = true;
    computeState();
    if (CFG.mode === 'cycle') {
      cycleIndex = 0;
      lastCycleAt = Date.now();
      switchActiveMode(CYCLE_ORDER[0], false);
    } else {
      switchActiveMode(CFG.mode, false);
    }
    lastPeriodicRenderAt = Date.now();
    renderFrame(performance.now(), 0);
    checkAllReady();
    rescheduleRenderLoop();
  }).catch(() => {
    fallbackEl.classList.add('show');
    notifyReady(false);
  });
})();
