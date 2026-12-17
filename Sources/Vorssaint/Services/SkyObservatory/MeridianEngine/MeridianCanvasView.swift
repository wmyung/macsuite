// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import MetalKit
import Observation
import SwiftUI

/// Per-display pause controller so SkyObservatoryService can independently pause/resume
/// each monitor's Metal surface (e.g. when a fullscreen app covers only one display)
/// without recreating the MTKView or NSHostingView.
@MainActor
@Observable
final class MeridianSurfacePauseController {
    var isPaused: Bool = false
    var showHUD: Bool = false
    var isScreenSaver: Bool = false
}

/// High-performance Metal observatory view with thermal/low-power throttling,
/// 1m-24h ultra-low-power periodic timer support, and WYSIWYG drag/zoom persistence.
struct MetalSkyRepresentable: NSViewRepresentable {
    let coordinator: MeridianObservatoryCoordinator
    let isInteractive: Bool
    let isPausedExternally: Bool
    let isScreenSaver: Bool

    init(
        coordinator: MeridianObservatoryCoordinator,
        isInteractive: Bool = true,
        isPausedExternally: Bool = false,
        isScreenSaver: Bool = false
    ) {
        self.coordinator = coordinator
        self.isInteractive = isInteractive
        self.isPausedExternally = isPausedExternally
        self.isScreenSaver = isScreenSaver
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
            let mode = coordinator.settings.state.mode
            var cam = coordinator.settings.camera(for: mode)
            let sens = 0.24 / max(0.5, cam.zoom)
            cam.yawDeg -= Double(dx) * sens
            cam.pitchDeg += Double(dy) * sens
            coordinator.settings.setCamera(cam, for: mode)
            coordinator.onVisualChange?()
        }
        view.onCameraZoom = { delta in
            guard isInteractive else { return }
            let mode = coordinator.settings.state.mode
            var cam = coordinator.settings.camera(for: mode)
            cam.zoom *= exp(Double(delta) * 0.06)
            coordinator.settings.setCamera(cam, for: mode)
            coordinator.onVisualChange?()
        }
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        configureCadence(view: view, delegate: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: InteractiveMetalView, context: Context) {
        _ = coordinator.powerRevision
        nsView.isInteractive = isInteractive
        configureCadence(view: nsView, delegate: context.coordinator)
        if coordinator.settings.state.refreshCadence.isPeriodicTimerMode || isPausedExternally {
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    static func dismantleNSView(_ nsView: InteractiveMetalView, coordinator: RenderDelegate) {
        coordinator.teardown()
        nsView.isPaused = true
        nsView.delegate = nil
    }

    private func configureCadence(view: InteractiveMetalView, delegate: RenderDelegate) {
        let cadence = coordinator.settings.state.refreshCadence
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled && coordinator.settings.state.pauseOnBatteryLowPower
        let thermal = ProcessInfo.processInfo.thermalState

        if isPausedExternally {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            delegate.stopPeriodicTimer()
            return
        }

        if isInteractive || isScreenSaver {
            let fps = min(60, cadence.effectiveFPS(thermalState: thermal, lowPowerMode: false))
            view.enableSetNeedsDisplay = false
            view.isPaused = false
            view.preferredFramesPerSecond = max(24, fps)
            delegate.stopPeriodicTimer()
            return
        }

        if cadence.isPeriodicTimerMode || lowPower || thermal == .critical {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            let interval = cadence.isPeriodicTimerMode ? cadence.timerIntervalSeconds : 60.0
            delegate.startPeriodicTimer(interval: interval, view: view)
        } else {
            delegate.stopPeriodicTimer()
            view.enableSetNeedsDisplay = false
            view.isPaused = false
            view.preferredFramesPerSecond = cadence.effectiveFPS(thermalState: thermal, lowPowerMode: lowPower)
        }
    }

    @MainActor
    final class RenderDelegate: NSObject, MTKViewDelegate {
        private let appCoordinator: MeridianObservatoryCoordinator
        private let startTime = CFAbsoluteTimeGetCurrent()
        private var periodicTimer: Timer?
        private weak var attachedView: MTKView?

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

            let settingsSnap = appCoordinator.settings.state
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

            guard let cmdBuf = queue.makeCommandBuffer(),
                  let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: rpDesc) else { return }
            hub.encodeFrame(encoder: encoder, uniforms: &uniforms, settings: settingsSnap)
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

/// Complete Observatory Canvas combining the GPU Metal sky + collision-free Observatory Atlas Typography
/// + subtle Horological Telemetry HUD. Shared by Settings Preview, Live Desktop Wallpaper, and Screen Saver.
struct MeridianObservatoryCompositeView: View {
    @Bindable var coordinator: MeridianObservatoryCoordinator
    let isInteractive: Bool
    let isPausedExternally: Bool
    let showHUD: Bool
    let isScreenSaver: Bool

    init(
        coordinator: MeridianObservatoryCoordinator,
        isInteractive: Bool = true,
        isPausedExternally: Bool = false,
        showHUD: Bool = true,
        isScreenSaver: Bool = false
    ) {
        self.coordinator = coordinator
        self.isInteractive = isInteractive
        self.isPausedExternally = isPausedExternally
        self.showHUD = showHUD
        self.isScreenSaver = isScreenSaver
    }

    var body: some View {
        GeometryReader { geo in
            let s = coordinator.settings.state
            let cam = coordinator.settings.camera(for: s.mode)
            let city = coordinator.settings.currentCity
            let hudRect = showHUD && s.showTelemetryHUD
                ? CGRect(x: 16, y: geo.size.height - 96, width: min(460, geo.size.width - 32), height: 84)
                : nil

            ZStack(alignment: .bottomLeading) {
                MetalSkyRepresentable(
                    coordinator: coordinator,
                    isInteractive: isInteractive,
                    isPausedExternally: isPausedExternally,
                    isScreenSaver: isScreenSaver
                )
                .ignoresSafeArea()

                if !isPausedExternally {
                    let labelPeriod: TimeInterval = {
                        if isInteractive { return 0.15 }
                        if s.refreshCadence.isPeriodicTimerMode && !isScreenSaver {
                            return max(5.0, min(60.0, s.refreshCadence.timerIntervalSeconds))
                        }
                        return 2.0
                    }()
                    TimelineView(.periodic(from: .now, by: labelPeriod)) { _ in
                        let labels = SkyAtlasProjector.projectLabels(
                            size: geo.size,
                            settings: coordinator.settings.state,
                            camera: coordinator.settings.camera(for: coordinator.settings.state.mode),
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

                if showHUD && s.showTelemetryHUD {
                    bottomTelemetryHUD(city: city, camera: cam)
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
    private func bottomTelemetryHUD(city: CityEntry, camera: CameraState) -> some View {
        let s = coordinator.settings.state
        let lang = s.language
        let ko = lang.resolved == .ko
        let sw = coordinator.liveBundle.spaceWeather
        let isMediaMode = (s.mode == .liveSun || s.mode == .deepSpaceGallery || (s.mode == .livingEarth && s.earthSatellite != .composite3D))
        let badgeHealth: FeedHealthStatus = isMediaMode ? (coordinator.currentLiveFrame?.health ?? .offline) : sw.health

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(s.mode.scaleBadge)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(MeridianTheme.onBrass)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(MeridianTheme.brass, in: Capsule())
                Text(MeridianL10n.modeTitle(s.mode, lang: lang))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MeridianTheme.brass)
                MeridianStatusBadge(status: badgeHealth, language: lang)
                if s.mode == .horizon && coordinator.currentTerrain.isRealDEM {
                    Text("55 km DEM")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MeridianTheme.textSecondary)
                }
                if coordinator.timelapseFrameCount >= 2 && s.enableTimelapseMotion && (s.mode == .liveSun || (s.mode == .livingEarth && s.earthSatellite != .composite3D)) {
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

            if s.mode == .particleChamber {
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
                    if s.mode == .livingEarth && s.showEarthEvents && !coordinator.liveBundle.earthquakes.isEmpty {
                        Text("USGS \(coordinator.liveBundle.earthquakes.count) · EONET \(coordinator.liveBundle.naturalEvents.count)")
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

/// Wrapper view bound to a per-display pause controller for desktop wallpaper & screen saver NSWindows.
struct MeridianManagedSurfaceView: View {
    let coordinator: MeridianObservatoryCoordinator
    let pauseController: MeridianSurfacePauseController

    var body: some View {
        MeridianObservatoryCompositeView(
            coordinator: coordinator,
            isInteractive: false,
            isPausedExternally: pauseController.isPaused,
            showHUD: pauseController.showHUD,
            isScreenSaver: pauseController.isScreenSaver
        )
    }
}
