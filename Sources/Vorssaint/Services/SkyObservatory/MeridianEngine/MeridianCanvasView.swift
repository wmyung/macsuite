// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import MetalKit
import Observation
import SwiftUI

extension SkyObservatoryClockRenderOptions {
    func swiftUIFont(size: CGFloat) -> Font {
        let weight: Font.Weight
        switch fontWeight {
        case .ultraLight: weight = .ultraLight
        case .thin:       weight = .thin
        case .regular:    weight = .regular
        case .semibold:   weight = .semibold
        }
        let design: Font.Design
        switch fontDesign {
        case .default:    design = .default
        case .rounded:    design = .rounded
        case .serif:      design = .serif
        case .monospaced: design = .monospaced
        }
        return .system(size: size, weight: weight, design: design)
    }

    func makeNSFont(size: CGFloat) -> NSFont {
        let nsWeight: NSFont.Weight
        switch fontWeight {
        case .ultraLight: nsWeight = .ultraLight
        case .thin:       nsWeight = .thin
        case .regular:    nsWeight = .regular
        case .semibold:   nsWeight = .semibold
        }
        let base = NSFont.systemFont(ofSize: size, weight: nsWeight)
        let design: NSFontDescriptor.SystemDesign
        switch fontDesign {
        case .default:    design = .default
        case .rounded:    design = .rounded
        case .serif:      design = .serif
        case .monospaced: design = .monospaced
        }
        if let desc = base.fontDescriptor.withDesign(design),
           let designed = NSFont(descriptor: desc, size: size) {
            return designed
        }
        return base
    }
}

/// Per-display controller so SkyObservatoryService can independently control pause state,
/// HUD, clock options, mode override, and refresh cadence for each monitor without recreating views.
@MainActor
@Observable
final class MeridianSurfacePauseController {
    var isPaused: Bool = false
    var showHUD: Bool = false
    var isScreenSaver: Bool = false
    var overrideMode: ObservatoryMode? = nil
    var overrideCadence: RefreshCadence? = nil
    var clockOptions: SkyObservatoryClockRenderOptions = .disabled
    var cityNameOverride: String? = nil
    var cityLonDeg: Double = 126.9780
}

/// Independent controller for overlaying the crisp Retina vector clock onto Classic WebGL / NASA Photo surfaces.
@MainActor
@Observable
final class ClassicClockOverlayController {
    var isPaused: Bool = false
    var clockOptions: SkyObservatoryClockRenderOptions = .disabled
    var cityID: String = "seoul"
    var cityName: String = "서울"
    var cityLatDeg: Double = 37.5665
    var cityLonDeg: Double = 126.9780
    var timeZoneIdentifier: String? = nil
    var language: AppLanguage = .ko
}

/// Razor-sharp Retina vector clock overlay that ticks live every second completely independently
/// of the background sky refresh cadence (even when wallpaper refreshes every 5m, 1h, or 24h).
struct SkyObservatoryVectorClockOverlay: View {
    let options: SkyObservatoryClockRenderOptions
    let cityName: String
    let timeZone: TimeZone
    let languageCode: String
    let isKorean: Bool
    let isPaused: Bool
    // Optional Depth-Effect mountain silhouette occlusion for Metal Horizon mode
    let depthTerrain: TerrainHorizonProfile?
    let depthCamera: CameraState?
    let depthFovDeg: Double
    let depthSunAltDeg: Double

    init(
        options: SkyObservatoryClockRenderOptions,
        cityName: String,
        timeZone: TimeZone = .current,
        languageCode: String = "ko",
        isKorean: Bool = true,
        isPaused: Bool = false,
        depthTerrain: TerrainHorizonProfile? = nil,
        depthCamera: CameraState? = nil,
        depthFovDeg: Double = 68.0,
        depthSunAltDeg: Double = -20.0
    ) {
        self.options = options
        self.cityName = cityName
        self.timeZone = timeZone
        self.languageCode = languageCode
        self.isKorean = isKorean
        self.isPaused = isPaused
        self.depthTerrain = depthTerrain
        self.depthCamera = depthCamera
        self.depthFovDeg = depthFovDeg
        self.depthSunAltDeg = depthSunAltDeg
    }

    var body: some View {
        if options.enabled && !isPaused {
            GeometryReader { geo in
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let now = context.date
                    let refH = min(geo.size.height, geo.size.width / 1.45)
                    let baseSize = max(24.0, refH * (options.style == .corner ? 0.088 : 0.168) * CGFloat(options.scale))
                    let dateSize = max(11.0, baseSize * 0.15)
                    let timeStr = formattedTime(now)
                    let dateStr = formattedDate(now)

                    let clockView = clockTextStack(
                        timeStr: timeStr,
                        dateStr: dateStr,
                        baseSize: baseSize,
                        dateSize: dateSize,
                        geoSize: geo.size,
                        refH: refH
                    )
                    .frame(width: geo.size.width, height: geo.size.height)

                    // True 5-band Retina vector terrain clip mask: masks ONLY the clock text strictly above
                    // the maximum 5-band DEM mountain silhouette without painting over a single sky/mountain pixel!
                    if options.style == .depth,
                       let terrain = depthTerrain,
                       let cam = depthCamera {
                        clockView
                            .mask {
                                VectorTerrainSkyClipShape(
                                    terrain: terrain,
                                    camera: cam,
                                    fovDeg: depthFovDeg
                                )
                            }
                    } else {
                        clockView
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func clockTextStack(
        timeStr: String,
        dateStr: String,
        baseSize: CGFloat,
        dateSize: CGFloat,
        geoSize: CGSize,
        refH: CGFloat
    ) -> some View {
        let align: HorizontalAlignment = (options.style == .corner) ? .trailing : .center
        let stack = VStack(alignment: align, spacing: max(4, baseSize * 0.05)) {
            if options.showDate {
                Text("\(dateStr)  ·  \(cityName)")
                    .font(.system(size: dateSize, weight: .medium))
                    .tracking(max(1.0, dateSize * 0.10))
                    .foregroundStyle(Color(red: 0.92, green: 0.84, blue: 0.68).opacity(options.opacity * 0.92))
                    .shadow(color: .black.opacity(0.65 * options.opacity), radius: 6, x: 0, y: 2)
            }
            Text(timeStr)
                .font(options.swiftUIFont(size: baseSize))
                .monospacedDigit()
                .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93).opacity(options.opacity))
                .shadow(color: .black.opacity(0.55 * options.opacity), radius: max(8, baseSize * 0.09), x: 0, y: 4)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .fixedSize()

        switch options.style {
        case .depth:
            stack
                .position(x: geoSize.width * 0.5, y: geoSize.height * 0.65)
        case .center:
            stack
                .position(x: geoSize.width * 0.5, y: geoSize.height * 0.46)
        case .top:
            stack
                .position(x: geoSize.width * 0.5, y: max(baseSize * 0.9, geoSize.height * 0.22))
        case .corner:
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    stack
                        .padding(.trailing, max(20, refH * 0.045))
                        .padding(.bottom, max(18, refH * 0.045))
                }
            }
        }
    }

    private func formattedTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = timeZone
        f.dateFormat = options.use24Hour
            ? (options.showSeconds ? "HH:mm:ss" : "HH:mm")
            : (options.showSeconds ? "h:mm:ss a" : "h:mm a")
        return f.string(from: date)
    }

    private func formattedDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = timeZone
        f.locale = Locale(identifier: languageCode)
        f.dateFormat = isKorean ? "M월 d일 EEEE" : "EEE, MMM d"
        return f.string(from: date)
    }
}

/// Anti-aliased vector sky-above-terrain clip shape matching the exact 5-band panoramic Horizon
/// Metal shader so Depth Clock numerals are occluded cleanly by ALL 5 mountain bands without altering terrain pixels.
private struct VectorTerrainSkyClipShape: Shape {
    let terrain: TerrainHorizonProfile
    let camera: CameraState
    let fovDeg: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 10, rect.height > 10,
              terrain.bandsDeg.count == TerrainHorizonProfile.bandCount * TerrainHorizonProfile.azimuthBins else {
            path.addRect(rect)
            return path
        }

        let aspect = Double(rect.width / rect.height)
        let camZoom = max(0.35, camera.zoom)
        let fovRad = min(105.0, max(42.0, fovDeg)) * EphemerisEngine.deg2rad
        let vHalf = min(1.15, max(0.14, fovRad * 0.5 / camZoom))
        let tanVHalf = tan(vHalf)
        let hHalf = min(2.65, vHalf * aspect)
        let camYaw = camera.yawDeg * EphemerisEngine.deg2rad
        let camPitch = camera.pitchDeg * EphemerisEngine.deg2rad
        let visibleBins = Int(ceil((2.0 * hHalf * EphemerisEngine.rad2deg) * 2.0))
        let steps = min(1440, max(visibleBins * 2, 240))

        // Enclose everything ABOVE the maximum 5-band ridge line (SwiftUI y=0 is top!)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY - 4))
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
            let screenY = rect.minY + CGFloat(1.0 - (ndcY * 0.5 + 0.5)) * rect.height
            path.addLine(to: CGPoint(x: rect.minX + CGFloat(u) * rect.width, y: screenY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY - 4))
        path.closeSubpath()
        return path
    }
}

/// Transparent hosting view for placing the crisp Retina vector clock above Classic WebGL / NASA Photo windows.
struct SkyObservatoryClassicClockHostView: View {
    let controller: ClassicClockOverlayController

    var body: some View {
        let tz = MeridianMetalHub.timeZone(
            forCityID: controller.cityID,
            latDeg: controller.cityLatDeg,
            lonDeg: controller.cityLonDeg,
            timeZoneIdentifier: controller.timeZoneIdentifier
        )
        SkyObservatoryVectorClockOverlay(
            options: controller.clockOptions,
            cityName: controller.cityName,
            timeZone: tz,
            languageCode: controller.language.rawValue,
            isKorean: controller.language == .ko,
            isPaused: controller.isPaused
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// High-performance Metal observatory view with thermal/low-power throttling,
/// independent per-surface mode & cadence support, and WYSIWYG drag/zoom persistence.
struct MetalSkyRepresentable: NSViewRepresentable {
    let coordinator: MeridianObservatoryCoordinator
    let isInteractive: Bool
    let isPausedExternally: Bool
    let isScreenSaver: Bool
    let overrideMode: ObservatoryMode?
    let overrideCadence: RefreshCadence?

    init(
        coordinator: MeridianObservatoryCoordinator,
        isInteractive: Bool = true,
        isPausedExternally: Bool = false,
        isScreenSaver: Bool = false,
        overrideMode: ObservatoryMode? = nil,
        overrideCadence: RefreshCadence? = nil
    ) {
        self.coordinator = coordinator
        self.isInteractive = isInteractive
        self.isPausedExternally = isPausedExternally
        self.isScreenSaver = isScreenSaver
        self.overrideMode = overrideMode
        self.overrideCadence = overrideCadence
    }

    func makeCoordinator() -> RenderDelegate {
        RenderDelegate(appCoordinator: coordinator)
    }

    func makeNSView(context: Context) -> InteractiveMetalView {
        let view = InteractiveMetalView(frame: .zero, device: MeridianMetalHub.shared.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.01, green: 0.015, blue: 0.03, alpha: 1.0)
        view.framebufferOnly = true
        view.isInteractive = isInteractive
        view.onCameraDrag = { dx, dy in
            guard isInteractive else { return }
            let mode = overrideMode ?? coordinator.settings.state.mode
            var cam = coordinator.settings.camera(for: mode)
            let sens = 0.24 / max(0.5, cam.zoom)
            cam.yawDeg -= Double(dx) * sens
            cam.pitchDeg += Double(dy) * sens
            coordinator.settings.setCamera(cam, for: mode)
            coordinator.onVisualChange?()
        }
        view.onCameraZoom = { delta in
            guard isInteractive else { return }
            let mode = overrideMode ?? coordinator.settings.state.mode
            var cam = coordinator.settings.camera(for: mode)
            cam.zoom *= exp(Double(delta) * 0.06)
            coordinator.settings.setCamera(cam, for: mode)
            coordinator.onVisualChange?()
        }
        context.coordinator.overrideMode = overrideMode
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        configureCadence(view: view, delegate: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: InteractiveMetalView, context: Context) {
        _ = coordinator.powerRevision
        let effectiveMode = overrideMode ?? coordinator.settings.state.mode
        let effectiveCadence = overrideCadence ?? coordinator.settings.state.refreshCadence
        context.coordinator.overrideMode = overrideMode
        nsView.isInteractive = isInteractive
        configureCadence(view: nsView, delegate: context.coordinator)
        if effectiveCadence.isPeriodicTimerMode || isPausedExternally || effectiveMode != context.coordinator.lastRenderedMode {
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    static func dismantleNSView(_ nsView: InteractiveMetalView, coordinator: RenderDelegate) {
        coordinator.teardown()
        nsView.isPaused = true
        nsView.delegate = nil
    }

    private func configureCadence(view: InteractiveMetalView, delegate: RenderDelegate) {
        let cadence = overrideCadence ?? coordinator.settings.state.refreshCadence
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled && coordinator.settings.state.pauseOnBatteryLowPower
        let thermal = ProcessInfo.processInfo.thermalState

        if isPausedExternally {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            delegate.stopPeriodicTimer()
            return
        }

        if isInteractive {
            let fps = min(60, cadence.effectiveFPS(thermalState: thermal, lowPowerMode: false))
            view.enableSetNeedsDisplay = false
            view.isPaused = false
            view.preferredFramesPerSecond = max(30, fps)
            delegate.stopPeriodicTimer()
            return
        }

        // Both Wallpaper and Screen Saver honor their own chosen RefreshCadence (including 1m..24h periodic timers!)
        if cadence.isPeriodicTimerMode || (!isScreenSaver && (lowPower || thermal == .critical)) {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            let interval = cadence.isPeriodicTimerMode ? cadence.timerIntervalSeconds : 60.0
            delegate.startPeriodicTimer(interval: interval, view: view)
        } else {
            delegate.stopPeriodicTimer()
            view.enableSetNeedsDisplay = false
            view.isPaused = false
            view.preferredFramesPerSecond = cadence.effectiveFPS(thermalState: thermal, lowPowerMode: isScreenSaver ? false : lowPower)
        }
    }

    @MainActor
    final class RenderDelegate: NSObject, MTKViewDelegate {
        private let appCoordinator: MeridianObservatoryCoordinator
        private let startTime = CFAbsoluteTimeGetCurrent()
        private var periodicTimer: Timer?
        private weak var attachedView: MTKView?
        var overrideMode: ObservatoryMode? = nil
        var lastRenderedMode: ObservatoryMode? = nil

        init(appCoordinator: MeridianObservatoryCoordinator) {
            self.appCoordinator = appCoordinator
            super.init()
        }

        func attach(to view: MTKView) {
            self.attachedView = view
        }

        func startPeriodicTimer(interval: TimeInterval, view: MTKView) {
            if let existing = periodicTimer, abs(existing.timeInterval - interval) < 0.5 {
                return
            }
            periodicTimer?.invalidate()
            view.draw()
            periodicTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak view] _ in
                Task { @MainActor in
                    view?.draw()
                }
            }
        }

        func stopPeriodicTimer() {
            periodicTimer?.invalidate()
            periodicTimer = nil
        }

        func teardown() {
            stopPeriodicTimer()
            attachedView = nil
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let hub = appCoordinator.metalHub
            guard let queue = hub.commandQueue,
                  let drawable = view.currentDrawable,
                  let rpDesc = view.currentRenderPassDescriptor else { return }

            var settingsSnap = appCoordinator.settings.state
            if let overrideMode {
                settingsSnap.mode = overrideMode
            }
            lastRenderedMode = settingsSnap.mode
            let camera = appCoordinator.settings.camera(for: settingsSnap.mode)
            let elapsed = Float(CFAbsoluteTimeGetCurrent() - startTime)

            var uniforms = hub.buildUniforms(
                viewport: view.drawableSize,
                elapsedTime: elapsed,
                settings: settingsSnap,
                camera: camera,
                city: appCoordinator.settings.currentCity,
                date: appCoordinator.settings.effectiveDate,
                liveBundle: appCoordinator.liveBundle,
                issPosition: appCoordinator.issPosition
            )

            let earthMarkers = MeridianMetalHub.packEarthMarkers(
                settings: settingsSnap,
                liveBundle: appCoordinator.liveBundle
            )

            guard let cmdBuf = queue.makeCommandBuffer(),
                  let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: rpDesc) else { return }
            hub.encodeFrame(encoder: encoder, uniforms: &uniforms, settings: settingsSnap, earthMarkers: earthMarkers)
            encoder.endEncoding()
            cmdBuf.present(drawable)
            cmdBuf.commit()
        }
    }
}

final class InteractiveMetalView: MTKView {
    var isInteractive: Bool = true
    var onCameraDrag: ((CGFloat, CGFloat) -> Void)?
    var onCameraZoom: ((CGFloat) -> Void)?

    private var lastDragPoint: NSPoint?

    override var acceptsFirstResponder: Bool { isInteractive }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isInteractive ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isInteractive else { super.mouseDown(with: event); return }
        lastDragPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isInteractive else { super.mouseDragged(with: event); return }
        let pt = convert(event.locationInWindow, from: nil)
        if let prev = lastDragPoint {
            onCameraDrag?(pt.x - prev.x, pt.y - prev.y)
        }
        lastDragPoint = pt
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard isInteractive else { super.scrollWheel(with: event); return }
        onCameraZoom?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.15 : 1.0))
    }

    override func magnify(with event: NSEvent) {
        guard isInteractive else { super.magnify(with: event); return }
        onCameraZoom?(event.magnification * 12.0)
    }
}

/// Complete Observatory Canvas combining the GPU Metal sky + independent Retina Vector Clock
/// + collision-free Observatory Atlas Typography + subtle Horological Telemetry HUD.
struct MeridianObservatoryCompositeView: View {
    @Bindable var coordinator: MeridianObservatoryCoordinator
    let isInteractive: Bool
    let isPausedExternally: Bool
    let showHUD: Bool
    let isScreenSaver: Bool
    let overrideMode: ObservatoryMode?
    let overrideCadence: RefreshCadence?
    let clockOptions: SkyObservatoryClockRenderOptions

    init(
        coordinator: MeridianObservatoryCoordinator,
        isInteractive: Bool = true,
        isPausedExternally: Bool = false,
        showHUD: Bool = true,
        isScreenSaver: Bool = false,
        overrideMode: ObservatoryMode? = nil,
        overrideCadence: RefreshCadence? = nil,
        clockOptions: SkyObservatoryClockRenderOptions = .disabled
    ) {
        self.coordinator = coordinator
        self.isInteractive = isInteractive
        self.isPausedExternally = isPausedExternally
        self.showHUD = showHUD
        self.isScreenSaver = isScreenSaver
        self.overrideMode = overrideMode
        self.overrideCadence = overrideCadence
        self.clockOptions = clockOptions
    }

    var body: some View {
        GeometryReader { geo in
            let baseSettings = coordinator.settings.state
            let activeMode = overrideMode ?? baseSettings.mode
            let activeCadence = overrideCadence ?? baseSettings.refreshCadence
            let cam = coordinator.settings.camera(for: activeMode)
            let city = coordinator.settings.currentCity
            let hudRect = showHUD && baseSettings.showTelemetryHUD
                ? CGRect(x: 16, y: geo.size.height - 96, width: min(460, geo.size.width - 32), height: 84)
                : nil

            ZStack(alignment: .bottomLeading) {
                MetalSkyRepresentable(
                    coordinator: coordinator,
                    isInteractive: isInteractive,
                    isPausedExternally: isPausedExternally,
                    isScreenSaver: isScreenSaver,
                    overrideMode: overrideMode,
                    overrideCadence: overrideCadence
                )
                .ignoresSafeArea()

                // Independent Retina Vector Clock (always ticks in real time even on 5m/1h/24h sky refresh!)
                if clockOptions.enabled {
                    let sunAlt = EphemerisEngine.sunPosition(
                        date: coordinator.settings.effectiveDate,
                        latDeg: city.lat,
                        lonDeg: city.lon
                    ).horizontal.altDeg
                    let useDepthTerrain = (activeMode == .horizon && baseSettings.terrainStyle != .none && clockOptions.style == .depth)
                    let tz = MeridianMetalHub.timeZone(
                        forCityID: city.id,
                        latDeg: city.lat,
                        lonDeg: city.lon,
                        timeZoneIdentifier: baseSettings.useCustomCoords ? baseSettings.customTimeZoneID : nil
                    )
                    SkyObservatoryVectorClockOverlay(
                        options: clockOptions,
                        cityName: baseSettings.preferKorean ? city.ko : city.en,
                        timeZone: tz,
                        languageCode: baseSettings.language.resolved.rawValue,
                        isKorean: baseSettings.preferKorean,
                        isPaused: isPausedExternally,
                        depthTerrain: useDepthTerrain ? coordinator.currentTerrain : nil,
                        depthCamera: useDepthTerrain ? cam : nil,
                        depthFovDeg: baseSettings.horizonFovDeg,
                        depthSunAltDeg: sunAlt
                    )
                    .ignoresSafeArea()
                }

                if !isPausedExternally {
                    let labelPeriod: TimeInterval = {
                        if isInteractive { return 0.15 }
                        if activeCadence.isPeriodicTimerMode {
                            return max(5.0, min(60.0, activeCadence.timerIntervalSeconds))
                        }
                        return 2.0
                    }()
                    TimelineView(.periodic(from: .now, by: labelPeriod)) { _ in
                        let projSettings: MeridianSettings.Snapshot = {
                            var s = coordinator.settings.state
                            s.mode = activeMode
                            s.showDepthClock = clockOptions.enabled && clockOptions.style == .depth
                            return s
                        }()
                        let labels = SkyAtlasProjector.projectLabels(
                            size: geo.size,
                            settings: projSettings,
                            camera: coordinator.settings.camera(for: activeMode),
                            city: coordinator.settings.currentCity,
                            date: coordinator.settings.effectiveDate,
                            terrain: coordinator.currentTerrain,
                            liveBundle: coordinator.liveBundle,
                            issPosition: coordinator.issPosition,
                            hudExclusionRect: hudRect
                        )
                        ZStack(alignment: .topLeading) {
                            ForEach(labels) { label in
                                atlasLabelView(label)
                                    .position(x: label.screenPoint.x, y: label.screenPoint.y)
                            }
                        }
                        .allowsHitTesting(isInteractive)
                    }
                }

                if showHUD && baseSettings.showTelemetryHUD {
                    bottomTelemetryHUD(activeMode: activeMode, city: city, camera: cam)
                        .padding(18)
                }
            }
        }
    }

    @ViewBuilder
    private func atlasLabelView(_ label: AtlasProjectedLabel) -> some View {
        let content = HStack(alignment: .center, spacing: 5) {
            if let rgb = label.dotRGB {
                Circle()
                    .fill(Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)))
                    .frame(width: label.kind == .secondaryStar ? 4 : 5.5, height: label.kind == .secondaryStar ? 4 : 5.5)
                    .shadow(color: Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)).opacity(0.85), radius: 3)
            }
            if let badge = label.badge {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MeridianTheme.brass)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(MeridianTheme.body.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MeridianTheme.brass.opacity(0.45), lineWidth: 0.7))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label.title)
                    .font(titleFont(for: label.kind))
                    .tracking(label.kind == .constellation ? 1.0 : 0.1)
                    .foregroundStyle(titleColor(for: label.kind))
                    .shadow(color: .black.opacity(0.85), radius: 2, x: 0, y: 1)
                if let sub = label.subtitle {
                    Text(sub)
                        .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(MeridianTheme.textSecondary.opacity(0.92))
                        .shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 1)
                }
            }
        }
        .fixedSize()

        if isInteractive {
            Button {
                coordinator.selectedTarget = label
            } label: {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }

    private func titleFont(for kind: AtlasLabelKind) -> Font {
        switch kind {
        case .sun, .moon, .planet: return .system(size: 12, weight: .semibold)
        case .brightStar:          return .system(size: 11.5, weight: .semibold)
        case .secondaryStar:       return .system(size: 10, weight: .regular)
        case .constellation:       return .system(size: 10.5, weight: .medium)
        case .asterism:            return .system(size: 10.5, weight: .semibold)
        case .dso, .iss, .fireball, .earthquake, .earthEvent: return .system(size: 11, weight: .medium)
        }
    }

    private func titleColor(for kind: AtlasLabelKind) -> Color {
        switch kind {
        case .sun, .moon, .planet: return Color(red: 1.0, green: 0.90, blue: 0.65)
        case .brightStar:          return Color(red: 0.94, green: 0.96, blue: 1.0)
        case .secondaryStar:       return Color(red: 0.80, green: 0.85, blue: 0.93).opacity(0.78)
        case .constellation:       return MeridianTheme.celestial.opacity(0.88)
        case .asterism:            return MeridianTheme.brass
        case .dso:                 return Color(red: 0.86, green: 0.80, blue: 0.98)
        case .iss:                 return Color(red: 0.45, green: 0.92, blue: 1.0)
        case .fireball:            return MeridianTheme.alertCoral
        case .earthquake:          return Color(red: 1.0, green: 0.64, blue: 0.30)
        case .earthEvent:          return Color(red: 0.96, green: 0.46, blue: 0.52)
        }
    }

    @ViewBuilder
    private func bottomTelemetryHUD(activeMode: ObservatoryMode, city: CityEntry, camera: CameraState) -> some View {
        let s = coordinator.settings.state
        let lang = s.language
        let ko = lang.resolved == .ko
        let sw = coordinator.liveBundle.spaceWeather
        let isMediaMode = (activeMode == .liveSun || activeMode == .deepSpaceGallery || (activeMode == .livingEarth && s.earthSatellite != .composite3D))
        let badgeHealth: FeedHealthStatus = isMediaMode ? (coordinator.currentLiveFrame?.health ?? .offline) : sw.health

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(activeMode.scaleBadge)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(MeridianTheme.onBrass)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(MeridianTheme.brass, in: Capsule())
                Text(MeridianL10n.modeTitle(activeMode, lang: lang))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MeridianTheme.brass)
                MeridianStatusBadge(status: badgeHealth, language: lang)
                if activeMode == .horizon && coordinator.currentTerrain.isRealDEM {
                    Text("55 km DEM")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MeridianTheme.textSecondary)
                }
                if coordinator.timelapseFrameCount >= 2 && s.enableTimelapseMotion && (activeMode == .liveSun || (activeMode == .livingEarth && s.earthSatellite != .composite3D)) {
                    Text("24H TIMELAPSE · \(coordinator.timelapseFrameCount)F")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MeridianTheme.celestial)
                }
                if let frame = coordinator.currentLiveFrame {
                    Text(frame.caption)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(MeridianTheme.textPrimary)
                        .lineLimit(1)
                }
            }

            if activeMode == .particleChamber {
                HStack(spacing: 12) {
                    Text(sw.protonFlux10MeV.map { String(format: "p⁺ >=10MeV %.2f pfu", $0) } ?? "p⁺ —")
                    Text(sw.electronFlux2MeV.map { String(format: "e⁻ >=2MeV %.0f pfu", $0) } ?? "e⁻ —")
                    Text(sw.solarWindSpeedValue.map { String(format: "SW %d km/s", Int($0)) } ?? "SW —")
                    Text(sw.latestFlareClass.map { "X-Ray \($0)" } ?? "X-Ray —")
                }
                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(MeridianTheme.textSecondary)

                Text(MeridianL10n.t(.particleChamberCaption, lang: lang))
                    .font(.system(size: 10))
                    .foregroundStyle(MeridianTheme.textTertiary)
                    .lineLimit(1)
            } else {
                HStack(spacing: 12) {
                    Text(ko ? city.ko : city.en)
                    Text(sw.kpValue.map { String(format: "Kp %.1f (%@)", $0, sw.geomagneticScale) } ?? "Kp —")
                    Text(sw.solarWindSpeedValue.map { String(format: "SW %d km/s", Int($0)) } ?? "SW —")
                    Text(sw.bzValue.map { String(format: "Bz %+.1f nT", $0) } ?? "Bz —")
                    if activeMode == .livingEarth {
                        let gt = coordinator.liveBundle.globalTelemetry
                        let disasterTotal = coordinator.liveBundle.naturalEvents.count + gt.totalDisastersCount
                        let eqCount = coordinator.liveBundle.earthquakes.count
                        let shipPart = gt.aisLiveOK
                            ? "⚓ \(gt.liveAISVesselsCount) AIS"
                            : (ko ? "⚓ \(gt.maritimeCorridorsCount) 항로" : "⚓ \(gt.maritimeCorridorsCount) lanes")
                        Text("✈ \(gt.totalFlightsCount) · \(shipPart) · ⚠ \(gt.totalConflictsCount) · 🌋 \(disasterTotal) · M \(eqCount)")
                    } else if s.showISSTrack {
                        Text(String(format: "ISS %.1f°, %.1f°", coordinator.issPosition.latitudeDeg, coordinator.issPosition.longitudeDeg))
                    }
                }
                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(MeridianTheme.textSecondary)
            }

            if let frame = coordinator.currentLiveFrame {
                Text(frame.credit)
                    .font(.system(size: 9.5))
                    .foregroundStyle(MeridianTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(MeridianTheme.body.opacity(0.68), in: RoundedRectangle(cornerRadius: MeridianTheme.radiusElement))
        .overlay(RoundedRectangle(cornerRadius: MeridianTheme.radiusElement).strokeBorder(MeridianTheme.border, lineWidth: 0.75))
    }
}

/// Wrapper view bound to a per-display controller for desktop wallpaper & screen saver NSWindows.
struct MeridianManagedSurfaceView: View {
    let coordinator: MeridianObservatoryCoordinator
    let pauseController: MeridianSurfacePauseController

    var body: some View {
        MeridianObservatoryCompositeView(
            coordinator: coordinator,
            isInteractive: false,
            isPausedExternally: pauseController.isPaused,
            showHUD: pauseController.showHUD,
            isScreenSaver: pauseController.isScreenSaver,
            overrideMode: pauseController.overrideMode,
            overrideCadence: pauseController.overrideCadence,
            clockOptions: pauseController.clockOptions
        )
    }
}
