// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Smooth, interactive 3D orthographic globe matching `games.snumood.com`'s aesthetic and feel:
/// - Atmospheric blue outer glow, radial deep-ocean gradient, horizon-clamped even-odd landmass fills,
///   subtle country borders, zoom-scaled emerald city dots, golden tuned city halo, and glowing reticle.
/// - Native scroll-wheel zoom, trackpad pinch (`magnify`), double-click zoom (`0.75x .. 40x`),
///   drag rotation with momentum glide inertia, and smooth `flyTo` transitions.
/// - Spinning/zooming updates ONLY the reticle preview callback and NEVER interrupts the currently playing station
///   unless the user explicitly taps a city dot or turns on opt-in spin auto-tuning.
final class WorldRadioGlobeController: ObservableObject {
    fileprivate weak var view: WorldRadioGlobeNSView?

    func flyTo(lat: Double, lon: Double, zoom: Double? = nil) {
        view?.flyTo(lat: lat, lon: lon, zoom: zoom)
    }

    func zoomBy(factor: Double) {
        view?.zoomBy(factor: factor)
    }

    func resetView() {
        view?.flyTo(lat: 35.0, lon: 127.0, zoom: 1.25)
    }
}

struct WorldRadioInteractiveGlobeView: NSViewRepresentable {
    let geoMap: WorldRadioGeoMap?
    let places: [WorldRadioPlace]
    let selectedPlaceID: String?
    let autoTuneOnSpin: Bool
    let controller: WorldRadioGlobeController
    let onPreviewChanged: (WorldRadioPlace?) -> Void
    let onCityTapped: (WorldRadioPlace) -> Void
    let onAutoTuneSettled: (WorldRadioPlace) -> Void

    func makeNSView(context: Context) -> WorldRadioGlobeNSView {
        let view = WorldRadioGlobeNSView()
        controller.view = view
        view.onPreviewChanged = onPreviewChanged
        view.onCityTapped = onCityTapped
        view.onAutoTuneSettled = onAutoTuneSettled
        view.updateData(geoMap: geoMap, places: places, selectedPlaceID: selectedPlaceID, autoTuneOnSpin: autoTuneOnSpin)
        return view
    }

    func updateNSView(_ nsView: WorldRadioGlobeNSView, context: Context) {
        controller.view = nsView
        nsView.onPreviewChanged = onPreviewChanged
        nsView.onCityTapped = onCityTapped
        nsView.onAutoTuneSettled = onAutoTuneSettled
        nsView.updateData(geoMap: geoMap, places: places, selectedPlaceID: selectedPlaceID, autoTuneOnSpin: autoTuneOnSpin)
    }
}

final class WorldRadioGlobeNSView: NSView {
    private static let kMin: Double = 0.75
    private static let kMax: Double = 40.0
    private static let d2r: Double = Double.pi / 180.0

    var onPreviewChanged: ((WorldRadioPlace?) -> Void)?
    var onCityTapped: ((WorldRadioPlace) -> Void)?
    var onAutoTuneSettled: ((WorldRadioPlace) -> Void)?

    private var geoMap: WorldRadioGeoMap?
    private var places: [WorldRadioPlace] = []
    private var selectedPlaceID: String?
    private var autoTuneOnSpin = false

    private var latDeg: Double = 35.0
    private var lonDeg: Double = 127.0
    private var zoomK: Double = 1.25

    // Projected screen coordinates cached for accurate click hit-testing & reticle lookup
    private var visibleProjected: [(place: WorldRadioPlace, point: CGPoint, depth: Double)] = []
    private var lastReportedPreviewID: String?

    // Drag, momentum inertia, and flyTo animation state
    private var isDragging = false
    private var dragMoved: CGFloat = 0
    private var lastDragPoint: NSPoint = .zero
    private var lastDragTime: TimeInterval = 0
    private var downTime: TimeInterval = 0
    private var vx: Double = 0
    private var vy: Double = 0
    private var animTimer: Timer?
    private var flyState: FlyState?
    private var inertiaVel: (dx: Double, dy: Double)?
    private var saveWorkItem: DispatchWorkItem?

    private struct FlyState {
        let startLat: Double
        let startLon: Double
        let startK: Double
        let deltaLon: Double
        let endLat: Double
        let endK: Double
        let liftK: Double?
        let startedAt: TimeInterval
        let duration: TimeInterval
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let d = UserDefaults.standard
        let savedLat = d.double(forKey: DefaultsKey.worldRadioViewLat)
        let savedLon = d.double(forKey: DefaultsKey.worldRadioViewLon)
        let savedZoom = d.double(forKey: DefaultsKey.worldRadioViewZoom)
        if savedLat.isFinite && abs(savedLat) <= 85 { latDeg = savedLat }
        if savedLon.isFinite && abs(savedLon) <= 360 { lonDeg = normLon(savedLon) }
        if savedZoom.isFinite && savedZoom >= Self.kMin && savedZoom <= Self.kMax { zoomK = savedZoom }
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        animTimer?.invalidate()
        saveWorkItem?.cancel()
    }

    func updateData(geoMap: WorldRadioGeoMap?,
                    places: [WorldRadioPlace],
                    selectedPlaceID: String?,
                    autoTuneOnSpin: Bool) {
        let mapChanged = (self.geoMap == nil) != (geoMap == nil) || (self.geoMap?.landRings.count != geoMap?.landRings.count)
        let placesChanged = self.places.count != places.count || self.places.first?.id != places.first?.id
        let selChanged = self.selectedPlaceID != selectedPlaceID
        self.geoMap = geoMap
        self.places = places
        self.selectedPlaceID = selectedPlaceID
        self.autoTuneOnSpin = autoTuneOnSpin
        if mapChanged || placesChanged || selChanged {
            needsDisplay = true
        }
    }

    func zoomBy(factor: Double) {
        let targetK = clampZoom(zoomK * factor)
        flyTo(lat: latDeg, lon: lonDeg, zoom: targetK)
    }

    func flyTo(lat: Double, lon: Double, zoom: Double?) {
        stopAnimation()
        let dl = normLon(lon - lonDeg)
        let endLat = clampLat(lat)
        let endK = zoom.map(clampZoom) ?? zoomK
        let far = hypot(dl, endLat - latDeg)
        let duration = min(1.1, 0.28 + far * 0.005)
        let lift: Double? = (far > 40 && zoom != nil) ? min(zoomK, endK, 1.15) : nil
        flyState = FlyState(
            startLat: latDeg,
            startLon: lonDeg,
            startK: zoomK,
            deltaLon: dl,
            endLat: endLat,
            endK: endK,
            liftK: lift,
            startedAt: CACurrentMediaTime(),
            duration: duration
        )
        startAnimationLoop()
    }

    // MARK: - Pointer, Scroll & Pinch Gestures

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        stopAnimation()
        let pt = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 {
            // Double-click zooms smoothly toward the clicked point on the globe.
            let (center, radius) = globeGeometry()
            let dx = Double(pt.x - center.x)
            let dy = Double(pt.y - center.y)
            if hypot(dx, dy) < radius {
                rotateBy(dx: -dx, dy: -dy)
            }
            flyTo(lat: latDeg, lon: lonDeg, zoom: clampZoom(zoomK * 2.0))
            return
        }
        isDragging = true
        dragMoved = 0
        vx = 0
        vy = 0
        lastDragPoint = pt
        let now = CACurrentMediaTime()
        lastDragTime = now
        downTime = now
        window?.invalidateCursorRects(for: self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = Double(pt.x - lastDragPoint.x)
        let dy = Double(pt.y - lastDragPoint.y)
        lastDragPoint = pt
        dragMoved += CGFloat(abs(dx) + abs(dy))
        rotateBy(dx: dx, dy: dy)

        let now = CACurrentMediaTime()
        let dt = max(now - lastDragTime, 0.001)
        vx = vx * 0.55 + (dx / dt) * 0.45
        vy = vy * 0.55 + (dy / dt) * 0.45
        lastDragTime = now
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        window?.invalidateCursorRects(for: self)
        let pt = convert(event.locationInWindow, from: nil)
        let now = CACurrentMediaTime()

        if dragMoved < 6 && (now - downTime) < 0.5 {
            if let hit = nearestProjectedPlace(to: pt, maxPx: 20) {
                flyTo(lat: hit.lat, lon: hit.lon, zoom: max(zoomK, 2.4))
                onCityTapped?(hit)
            }
            return
        }

        if now - lastDragTime > 0.08 {
            vx = 0
            vy = 0
        }
        let stepX = vx * 0.016
        let stepY = vy * 0.016
        if hypot(stepX, stepY) >= 1.2 {
            inertiaVel = (stepX, stepY)
            startAnimationLoop()
        } else {
            finishInteraction()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        stopAnimation()
        let rawDelta = Double(event.scrollingDeltaY)
        guard abs(rawDelta) > 0.01 else { return }
        let sensitivity = event.hasPreciseScrollingDeltas ? 0.006 : 0.045
        zoomK = clampZoom(zoomK * exp(rawDelta * sensitivity))
        needsDisplay = true
        schedulePersistView()
    }

    override func magnify(with event: NSEvent) {
        stopAnimation()
        zoomK = clampZoom(zoomK * (1.0 + Double(event.magnification)))
        needsDisplay = true
        schedulePersistView()
    }

    // MARK: - Animation Loop

    private func startAnimationLoop() {
        guard animTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepAnimation()
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
    }

    private func stopAnimation() {
        animTimer?.invalidate()
        animTimer = nil
        flyState = nil
        inertiaVel = nil
    }

    private func stepAnimation() {
        if let fly = flyState {
            let elapsed = CACurrentMediaTime() - fly.startedAt
            let u = min(1.0, max(0.0, elapsed / max(0.05, fly.duration)))
            let e = u < 0.5 ? 2 * u * u : 1 - pow(-2 * u + 2, 2) / 2
            latDeg = clampLat(fly.startLat + (fly.endLat - fly.startLat) * e)
            lonDeg = normLon(fly.startLon + fly.deltaLon * e)
            if let lift = fly.liftK {
                let m = sin(Double.pi * u)
                let baseK = fly.startK + (fly.endK - fly.startK) * e
                zoomK = clampZoom(baseK * (1 - m) + min(baseK, lift) * m)
            } else {
                zoomK = clampZoom(fly.startK + (fly.endK - fly.startK) * e)
            }
            needsDisplay = true
            if u >= 1.0 {
                stopAnimation()
                schedulePersistView()
            }
            return
        }

        if var vel = inertiaVel {
            vel.dx *= 0.92
            vel.dy *= 0.92
            rotateBy(dx: vel.dx, dy: vel.dy)
            needsDisplay = true
            if hypot(vel.dx, vel.dy) < 0.25 {
                stopAnimation()
                finishInteraction()
            } else {
                inertiaVel = vel
            }
            return
        }

        stopAnimation()
    }

    private func finishInteraction() {
        schedulePersistView()
        if autoTuneOnSpin {
            let (center, _) = globeGeometry()
            if let hit = nearestProjectedPlace(to: center, maxPx: 24) {
                onAutoTuneSettled?(hit)
            }
        }
    }

    private func schedulePersistView() {
        saveWorkItem?.cancel()
        let lat = latDeg
        let lon = lonDeg
        let k = zoomK
        let work = DispatchWorkItem {
            let d = UserDefaults.standard
            d.set(lat, forKey: DefaultsKey.worldRadioViewLat)
            d.set(lon, forKey: DefaultsKey.worldRadioViewLon)
            d.set(k, forKey: DefaultsKey.worldRadioViewZoom)
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // MARK: - Projection Helpers

    private func globeGeometry() -> (center: CGPoint, radius: Double) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let base = max(80.0, Double(min(bounds.width, bounds.height)) * 0.43)
        return (center, base * zoomK)
    }

    private func rotateBy(dx: Double, dy: Double) {
        let (_, radius) = globeGeometry()
        let k = 1.0 / max(radius, 40.0) / Self.d2r
        let cosLat = max(cos(latDeg * Self.d2r), 0.22)
        lonDeg = normLon(lonDeg - dx * k / cosLat)
        latDeg = clampLat(latDeg + dy * k)
    }

    private func clampLat(_ v: Double) -> Double { max(-85.0, min(85.0, v)) }
    private func normLon(_ v: Double) -> Double {
        let m = (v + 180.0).truncatingRemainder(dividingBy: 360.0)
        return (m < 0 ? m + 360.0 : m) - 180.0
    }
    private func clampZoom(_ k: Double) -> Double { max(Self.kMin, min(Self.kMax, k)) }

    private func nearestProjectedPlace(to point: CGPoint, maxPx: Double) -> WorldRadioPlace? {
        var best: WorldRadioPlace?
        var bestDistSq = maxPx * maxPx
        for item in visibleProjected {
            let dx = Double(item.point.x - point.x)
            let dy = Double(item.point.y - point.y)
            let dSq = dx * dx + dy * dy
            if dSq < bestDistSq || (dSq == bestDistSq && best != nil && item.place.stations.count > best!.stations.count) {
                bestDistSq = dSq
                best = item.place
            }
        }
        return best
    }

    // MARK: - CoreGraphics Drawing (games.snumood.com aesthetic)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds
        guard rect.width > 4, rect.height > 4 else { return }

        let (center, radius) = globeGeometry()
        let r = CGFloat(radius)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // 1. Deep night sky backdrop (#070b12)
        ctx.setFillColor(CGColor(red: 0.027, green: 0.043, blue: 0.071, alpha: 1.0))
        ctx.fill(rect)

        // Subtle crisp starfield outside globe
        ctx.setFillColor(CGColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 0.25))
        let wInt = max(1, Int(rect.width))
        let hInt = max(1, Int(rect.height))
        for i in 0..<56 {
            let sx = CGFloat((i * 197 + 41) % wInt)
            let sy = CGFloat((i * 113 + 29) % hInt)
            let sz: CGFloat = (i % 5 == 0) ? 1.6 : 1.0
            ctx.fillEllipse(in: CGRect(x: sx, y: sy, width: sz, height: sz))
        }

        // 2. Atmospheric outer blue glow (rgba(62,160,255,0.18) -> transparent)
        if let glow = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(red: 0.243, green: 0.627, blue: 1.0, alpha: 0.18),
                CGColor(red: 0.243, green: 0.627, blue: 1.0, alpha: 0.0),
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawRadialGradient(
                glow,
                startCenter: center,
                startRadius: r * 0.90,
                endCenter: center,
                endRadius: r * 1.26,
                options: []
            )
        }

        // 3. Deep ocean sphere radial gradient (#0f1f33 -> #060e19)
        let globeRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.addEllipse(in: globeRect)
        ctx.clip()

        if let sea = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(red: 0.059, green: 0.122, blue: 0.200, alpha: 1.0),
                CGColor(red: 0.024, green: 0.055, blue: 0.098, alpha: 1.0),
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            let lightCenter = CGPoint(x: center.x - r * 0.35, y: center.y - r * 0.40)
            ctx.drawRadialGradient(
                sea,
                startCenter: lightCenter,
                startRadius: r * 0.08,
                endCenter: center,
                endRadius: r * 1.05,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // 4. Horizon-clamped even-odd landmass polygons (#2a3d54) + country borders
        let basis = WorldRadioGlobeBasis(latDeg: latDeg, lonDeg: lonDeg)
        if let map = geoMap {
            let landPath = CGMutablePath()
            for ring in map.landRings {
                // Skip rings completely on the back hemisphere.
                var anyFront = false
                for v in ring {
                    if v.x * basis.cx + v.y * basis.cy + v.z * basis.cz > 0 {
                        anyFront = true
                        break
                    }
                }
                guard anyFront, !ring.isEmpty else { continue }
                for (idx, v) in ring.enumerated() {
                    let pt = basis.projectHorizonClamped(ux: v.x, uy: v.y, uz: v.z, center: center, radius: radius)
                    if idx == 0 {
                        landPath.move(to: pt)
                    } else {
                        landPath.addLine(to: pt)
                    }
                }
                landPath.closeSubpath()
            }
            ctx.addPath(landPath)
            ctx.setFillColor(CGColor(red: 0.165, green: 0.239, blue: 0.329, alpha: 1.0)) // #2a3d54
            ctx.fillPath(using: .evenOdd)

            // Subtle country borders (rgba(160,190,220,0.18))
            let borderPath = CGMutablePath()
            for ring in map.borderRings {
                var penDown = false
                for v in ring {
                    if v.x * basis.cx + v.y * basis.cy + v.z * basis.cz < 0.02 {
                        penDown = false
                        continue
                    }
                    let px = v.x * basis.ex + v.y * basis.ey + v.z * basis.ez
                    let py = v.x * basis.nx + v.y * basis.ny + v.z * basis.nz
                    let pt = CGPoint(x: center.x + CGFloat(px * radius), y: center.y - CGFloat(py * radius))
                    if penDown {
                        borderPath.addLine(to: pt)
                    } else {
                        borderPath.move(to: pt)
                        penDown = true
                    }
                }
            }
            ctx.addPath(borderPath)
            ctx.setStrokeColor(CGColor(red: 0.627, green: 0.745, blue: 0.863, alpha: 0.18))
            ctx.setLineWidth(0.8)
            ctx.strokePath()
        }

        // 5. Glowing emerald city dots (#3ee08f) scaled smoothly with zoom & depth
        let zf = min(1.0 + log2(max(zoomK, 1.0)) * 0.28, 2.6)
        visibleProjected.removeAll(keepingCapacity: true)
        var selectedProjected: CGPoint?

        let dotsPath = CGMutablePath()
        let margin: CGFloat = 12
        for place in places {
            guard let proj = basis.projectWithDepth(ux: place.ux, uy: place.uy, uz: place.uz, center: center, radius: radius, minDot: 0.05) else {
                continue
            }
            let pt = proj.point
            if pt.x < -margin || pt.x > rect.width + margin || pt.y < -margin || pt.y > rect.height + margin {
                continue
            }
            visibleProjected.append((place, pt, proj.depth))
            if place.id == selectedPlaceID {
                selectedProjected = pt
            }
            let dotR = CGFloat(min(1.15 + sqrt(Double(place.stations.count)) * 0.55, 5.5) * zf * (0.55 + 0.45 * min(proj.depth * 2.2, 1.0)))
            dotsPath.addEllipse(in: CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2))
        }
        ctx.addPath(dotsPath)
        ctx.setFillColor(CGColor(red: 0.243, green: 0.878, blue: 0.561, alpha: 0.86)) // #3ee08f
        ctx.fillPath()

        // 6. Currently tuned / playing city golden marker (#ffc65c) + outer halo
        if let selPt = selectedProjected {
            let coreR = CGFloat(5.5 * min(zf, 1.8))
            let ringR = CGFloat(10.5 * min(zf, 1.8))
            ctx.setFillColor(CGColor(red: 1.0, green: 0.776, blue: 0.361, alpha: 0.24))
            ctx.fillEllipse(in: CGRect(x: selPt.x - ringR, y: selPt.y - ringR, width: ringR * 2, height: ringR * 2))
            ctx.setStrokeColor(CGColor(red: 1.0, green: 0.776, blue: 0.361, alpha: 0.55))
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: CGRect(x: selPt.x - ringR, y: selPt.y - ringR, width: ringR * 2, height: ringR * 2))
            ctx.setFillColor(CGColor(red: 1.0, green: 0.776, blue: 0.361, alpha: 1.0))
            ctx.fillEllipse(in: CGRect(x: selPt.x - coreR, y: selPt.y - coreR, width: coreR * 2, height: coreR * 2))
        }

        ctx.restoreGState()

        // 7. Globe subtle rim stroke
        ctx.setStrokeColor(CGColor(red: 0.471, green: 0.667, blue: 0.902, alpha: 0.26))
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: globeRect)

        // 8. Center reticle (`aim`) — turns golden when a city is centered underneath
        let hit = nearestProjectedPlace(to: center, maxPx: 24)
        let reticleR: CGFloat = hit != nil ? 23.0 : 21.0
        let reticleColor = hit != nil
            ? CGColor(red: 1.0, green: 0.776, blue: 0.361, alpha: 0.92)
            : CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.72)
        ctx.setStrokeColor(reticleColor)
        ctx.setLineWidth(1.8)
        ctx.strokeEllipse(in: CGRect(x: center.x - reticleR, y: center.y - reticleR, width: reticleR * 2, height: reticleR * 2))
        ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.95))
        ctx.fillEllipse(in: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))

        // Notify SwiftUI reticle preview pill only when the hovered city ID actually changes.
        let hitID = hit?.id
        if hitID != lastReportedPreviewID {
            lastReportedPreviewID = hitID
            DispatchQueue.main.async { [weak self] in
                self?.onPreviewChanged?(hit)
            }
        }
    }
}
