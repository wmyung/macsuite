// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Combine
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private final class SkyDesktopWallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class SkyScreenSaverWindow: NSWindow {
    var onDismissInput: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func keyDown(with event: NSEvent) {
        onDismissInput?()
    }

    override func mouseDown(with event: NSEvent) {
        onDismissInput?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onDismissInput?()
    }
}

/// Manages MacSuite’s offline real-time 3D Sky Observatory & Curated NASA Space Photo
/// Live Desktop Wallpaper, Live Screen Saver, and 1-click Static Wallpaper Snapshot.
final class SkyObservatoryService: ObservableObject {
    static let shared = SkyObservatoryService()

    @Published private(set) var config: SkyObservatoryConfig
    @Published private(set) var isWallpaperRunning = false
    @Published private(set) var isWallpaperPaused = false
    @Published private(set) var isScreenSaverActive = false
    @Published private(set) var isCapturingSnapshot = false
    @Published private(set) var connectedDisplayCount: Int = NSScreen.screens.count
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?

    struct DisplayedNASAPhoto {
        let photo: SkyObservatoryNASAPhoto
        let image: NSImage
    }

    @Published private(set) var displayedNASAPhoto: DisplayedNASAPhoto?
    @Published private(set) var isLoadingNASAPhoto = false

    var currentNASAPhoto: SkyObservatoryNASAPhoto? { displayedNASAPhoto?.photo }
    var currentNASAImage: NSImage? { displayedNASAPhoto?.image }

    private enum SurfaceRenderer {
        case metal(NSHostingView<MeridianManagedSurfaceView>, MeridianSurfacePauseController)
        case web(SkyObservatoryWebHost)
        case nasa(SkyNASAPhotoCanvasView)

        func setPaused(_ paused: Bool) {
            switch self {
            case .metal(_, let ctrl):
                MainActor.assumeIsolated {
                    ctrl.isPaused = paused
                }
            case .web(let host): host.setPaused(paused)
            case .nasa(let view): view.setPaused(paused)
            }
        }

        func teardown() {
            switch self {
            case .metal(let hosting, let ctrl):
                MainActor.assumeIsolated {
                    ctrl.isPaused = true
                }
                hosting.removeFromSuperview()
            case .web(let host): host.teardown()
            case .nasa(let view):
                view.teardown()
                view.removeFromSuperview()
            }
        }
    }

    private struct SurfaceWindow {
        let displayID: CGDirectDisplayID
        var frame: CGRect
        let window: NSWindow
        let renderer: SurfaceRenderer
    }

    private var wallpaperSurfaces: [SurfaceWindow] = []
    private var wallpaperUsesNASAMode = false
    private var screenSaverSurfaces: [SurfaceWindow] = []
    private var screenSaverUsesNASAMode = false
    private var displayReconcileWorks: [DispatchWorkItem] = []
    private var cgReconfigCallbackInstalled = false

    private var snapshotWindow: NSWindow?
    private var snapshotHost: SkyObservatoryWebHost?
    private let snapshotGenerationLock = NSLock()
    private var snapshotToken = UUID()
    private var activeSnapshotIsSilent = false
    private var pendingSilentLockScreenSync = false

    private var idlePollTimer: Timer?
    private var fullscreenPollTimer: Timer?
    private var nasaRotationTimer: Timer?
    private var lastAppliedStaticWallpaperURL: URL?
    private var knownTopologyDisplayIDs = Set<UInt32>()
    private var nasaRotationTimerInterval: TimeInterval?
    private var lastNASARotationDate: Date?
    private var lockScreenSyncTimer: Timer?
    private var lockScreenSyncTimerInterval: TimeInterval?
    private var lockScreenDebounceWork: DispatchWorkItem?
    private var lastLockScreenSyncDate: Date?
    private var nasaFetchToken = UUID()
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var screenSaverActivatedUptime: TimeInterval = 0
    private var screenSaverStartMouseLocation: CGPoint = .zero
    private var cursorHidden = false

    private var isScreenLocked = false
    private var isDisplayAsleep = false
    private var observersInstalled = false
    private var languageObserver: AnyCancellable?

    private init() {
        let saved = UserDefaults.standard.data(forKey: DefaultsKey.skyObservatoryConfig)
        self.config = SkyObservatoryConfig.decode(saved)
    }

    var isAvailable: Bool {
        AppFeature.skyObservatory.isAvailable
    }

    var nasaCatalogCount: Int {
        SkyObservatoryNASAGalleryStore.shared.photos.count
    }

    private func setSnapshotGeneration(_ token: UUID) {
        snapshotGenerationLock.lock()
        snapshotToken = token
        snapshotGenerationLock.unlock()
    }

    private func currentSnapshotGeneration() -> UUID {
        snapshotGenerationLock.lock()
        let current = snapshotToken
        snapshotGenerationLock.unlock()
        return current
    }

    var isMetalEngineAvailable: Bool {
        MainActor.assumeIsolated {
            MeridianMetalHub.shared.device != nil && MeridianMetalHub.shared.shaderCompileError == nil
        }
    }

    var isUnifiedObservatoryActive: Bool {
        config.wallpaperEnabled && config.lockScreenEnabled && config.screenSaverEnabled
    }

    /// 1-click unified activation: enables Sky Observatory across Live Desktop Wallpaper,
    /// macOS Lock Screen / Static Wallpaper, and Live Screen Saver on ALL monitors (including extended displays).
    func setUnifiedObservatoryEnabled(_ enabled: Bool, mode: ObservatoryMode? = nil) {
        guard isAvailable else { return }
        if enabled {
            MainActor.assumeIsolated {
                let coord = MeridianObservatoryCoordinator.shared
                coord.syncAppLanguage(L10n.shared.language)
                coord.startServicesIfNeeded()
                if let mode {
                    coord.selectMode(mode)
                }
                coord.settings.state.liveWallpaperEnabled = true
                coord.settings.state.coverAllDisplays = true
            }
            updateConfig { cfg in
                cfg.wallpaperEnabled = true
                cfg.wallpaperAllDisplays = true
                cfg.lockScreenEnabled = true
                cfg.screenSaverEnabled = true
                if cfg.screenSaverIdleSeconds <= 0 {
                    cfg.screenSaverIdleSeconds = SkyObservatoryIdleTimeout.fiveMinutes.rawValue
                }
            }
            applyCurrentSkyAsStaticWallpaper(silent: false)
        } else {
            MainActor.assumeIsolated {
                let coord = MeridianObservatoryCoordinator.shared
                coord.settings.state.liveWallpaperEnabled = false
                coord.stopServices()
            }
            updateConfig { cfg in
                cfg.wallpaperEnabled = false
                cfg.lockScreenEnabled = false
                cfg.screenSaverEnabled = false
            }
        }
    }

    /// Selects a Powers-of-Ten Metal Observatory mode and ensures Wallpaper + Lock Screen + Screen Saver
    /// across all monitors reflect it immediately when active.
    func selectMeridianMode(_ mode: ObservatoryMode, activateAllIfOff: Bool = false) {
        guard isAvailable else { return }
        MainActor.assumeIsolated {
            let coord = MeridianObservatoryCoordinator.shared
            coord.syncAppLanguage(L10n.shared.language)
            coord.selectMode(mode)
        }
        if activateAllIfOff && !config.wallpaperEnabled {
            setUnifiedObservatoryEnabled(true, mode: mode)
            return
        }
        if config.lockScreenEnabled {
            scheduleLockScreenSync(delay: 0.7)
        }
    }

    func syncWithPreferences() {
        guard isAvailable else {
            stopAll()
            return
        }

        ensureObserversInstalled()
        let initialPairs = activeScreenPairs()
        connectedDisplayCount = initialPairs.count
        knownTopologyDisplayIDs = Set(initialPairs.map(\.spec.displayID))
        IdleMemoryReclaimCoordinator.shared.register(key: "sky_observatory") { [weak self] trigger in
            self?.handleMemoryReclaim(trigger) ?? false
        }

        if config.wallpaperEnabled || config.screenSaverEnabled || config.lockScreenEnabled {
            MainActor.assumeIsolated {
                let coord = MeridianObservatoryCoordinator.shared
                coord.syncAppLanguage(L10n.shared.language)
                coord.startServicesIfNeeded()
            }
        }

        if config.wallpaperEnabled {
            startOrRefreshWallpaperWindows()
        } else {
            teardownWallpaperWindows()
        }

        updateIdleTimer()
        updateNASARotationTimer()
        if config.lockScreenEnabled && resolvedLastLockScreenSyncDate() == nil {
            scheduleLockScreenSync(delay: 0.5)
            updateLockScreenSyncTimer(forceReschedule: true)
        } else {
            updateLockScreenSyncTimer()
        }
    }

    func stopAll() {
        cancelScheduledDisplayReconciles()
        stopScreenSaver()
        teardownWallpaperWindows()
        MainActor.assumeIsolated {
            MeridianObservatoryCoordinator.shared.stopServices()
        }
        cancelSnapshotCapture()
        idlePollTimer?.invalidate()
        idlePollTimer = nil
        fullscreenPollTimer?.invalidate()
        fullscreenPollTimer = nil
        nasaRotationTimer?.invalidate()
        nasaRotationTimer = nil
        nasaRotationTimerInterval = nil
        lockScreenDebounceWork?.cancel()
        lockScreenDebounceWork = nil
        pendingSilentLockScreenSync = false
        lockScreenSyncTimer?.invalidate()
        lockScreenSyncTimer = nil
        lockScreenSyncTimerInterval = nil
        nasaFetchToken = UUID()
        isLoadingNASAPhoto = false
        SkyObservatoryNASAGalleryStore.shared.cancelAllDownloads()
        SkyObservatoryNASAGalleryStore.shared.clearMemoryCache()
        displayedNASAPhoto = nil
        IdleMemoryReclaimCoordinator.shared.unregister(key: "sky_observatory")
    }

    func updateConfig(_ mutate: (inout SkyObservatoryConfig) -> Void) {
        var next = config
        mutate(&next)
        next = next.sanitized()
        guard next != config else { return }

        let old = config
        config = next
        persistConfig()

        guard isAvailable else {
            stopAll()
            return
        }

        ensureObserversInstalled()

        let wallpaperRendererKindChanged = old.wallpaperMode.isNASAPhotoMode != next.wallpaperMode.isNASAPhotoMode
        let layoutChanged = old.wallpaperEnabled != next.wallpaperEnabled
            || old.wallpaperAllDisplays != next.wallpaperAllDisplays
            || wallpaperRendererKindChanged

        let anySurfaceEnabled = next.wallpaperEnabled || next.screenSaverEnabled || next.lockScreenEnabled
        let hadSurfaceEnabled = old.wallpaperEnabled || old.screenSaverEnabled || old.lockScreenEnabled
        if anySurfaceEnabled {
            MainActor.assumeIsolated {
                let coord = MeridianObservatoryCoordinator.shared
                coord.syncAppLanguage(L10n.shared.language)
                coord.startServicesIfNeeded()
                coord.settings.state.liveWallpaperEnabled = next.wallpaperEnabled
                coord.settings.state.coverAllDisplays = true
            }
        } else if hadSurfaceEnabled && !isScreenSaverActive {
            MainActor.assumeIsolated {
                let coord = MeridianObservatoryCoordinator.shared
                coord.settings.state.liveWallpaperEnabled = false
                coord.stopServices()
            }
        }

        if next.wallpaperEnabled {
            if layoutChanged || wallpaperSurfaces.isEmpty {
                startOrRefreshWallpaperWindows()
            } else {
                pushConfigToWallpaperWindows()
                refreshWallpaperPauseState()
            }
        } else {
            teardownWallpaperWindows()
        }

        if isScreenSaverActive {
            let ssKindChanged = old.screenSaverMode.isNASAPhotoMode != next.screenSaverMode.isNASAPhotoMode
            if ssKindChanged {
                stopScreenSaver()
                startScreenSaver(preview: true)
            } else {
                pushConfigToScreenSaverWindows()
            }
        }

        updateIdleTimer()
        updateNASARotationTimer()
        if next.lockScreenEnabled {
            let visualChanged = old.wallpaperMode != next.wallpaperMode
                || old.wallpaperAllDisplays != next.wallpaperAllDisplays
                || old.location != next.location
                || old.landscape != next.landscape
                || old.lightPollution != next.lightPollution
                || old.showConstellations != next.showConstellations
                || old.showLabels != next.showLabels
                || old.showMilkyWay != next.showMilkyWay
                || old.showAtmosphere != next.showAtmosphere
                || old.showPlanets != next.showPlanets
                || old.showHorizon != next.showHorizon
                || old.showObserverMarker != next.showObserverMarker
                || old.azimuth != next.azimuth
                || old.altitude != next.altitude
                || old.fov != next.fov
                || old.earthDistance != next.earthDistance
                || old.earthTheta != next.earthTheta
                || old.earthPhi != next.earthPhi
                || old.spaceDistance != next.spaceDistance
                || old.spaceTheta != next.spaceTheta
                || old.spacePhi != next.spacePhi
            var scheduledImmediate = false
            if !old.lockScreenEnabled {
                scheduleLockScreenSync(delay: 0.2)
                scheduledImmediate = true
            } else if visualChanged {
                scheduleLockScreenSync(delay: 1.2)
                scheduledImmediate = true
            }
            updateLockScreenSyncTimer(
                forceReschedule: scheduledImmediate
                    || old.wallpaperFPS != next.wallpaperFPS
                    || old.wallpaperMode != next.wallpaperMode
            )
        } else {
            lockScreenDebounceWork?.cancel()
            lockScreenDebounceWork = nil
            pendingSilentLockScreenSync = false
            updateLockScreenSyncTimer()
        }
    }

    /// Saves camera/zoom adjustments from the interactive Settings 3D Preview directly into
    /// persistent settings and mirrors them immediately to any active 3D wallpaper or screen saver.
    func applyPreviewCamera(_ update: SkyObservatoryCameraUpdate) {
        updateConfig { cfg in
            cfg = cfg.applyingCameraUpdate(update)
        }
    }

    func resetCamera(for mode: SkyObservatoryViewMode) {
        updateConfig { cfg in
            cfg = cfg.resettingCamera(for: mode)
        }
    }

    func toggleLiveWallpaper() {
        guard isAvailable else { return }
        setUnifiedObservatoryEnabled(!config.wallpaperEnabled)
    }

    // MARK: - Curated NASA Space Photo Gallery

    func ensureInitialNASAPhotoLoaded() {
        guard isAvailable else { return }
        if currentNASAPhoto != nil && currentNASAImage != nil { return }
        if let saved = SkyObservatoryNASAGalleryStore.shared.photo(withID: config.nasaPhotoCurrentID) {
            loadNASAPhoto(saved, animated: false)
        } else {
            nextRandomNASAPhoto()
        }
    }

    func nextRandomNASAPhoto() {
        guard isAvailable else { return }
        if isMetalEngineAvailable {
            let handledByMeridian = MainActor.assumeIsolated { () -> Bool in
                let coord = MeridianObservatoryCoordinator.shared
                guard coord.settings.state.mode == .deepSpaceGallery else { return false }
                coord.nextGalleryItem()
                return true
            }
            if handledByMeridian { return }
        }
        let excluding = currentNASAPhoto?.id ?? config.nasaPhotoCurrentID
        guard let next = SkyObservatoryNASAGalleryStore.shared.pickRandom(excludingID: excluding) else {
            return
        }
        loadNASAPhoto(next, animated: true, isRotationEvent: true)
    }

    private func resolvedLastNASARotationDate() -> Date? {
        if let cached = lastNASARotationDate { return cached }
        let stored = UserDefaults.standard.double(forKey: DefaultsKey.skyObservatoryLastNASARotationEpoch)
        guard stored > 0 else { return nil }
        let d = Date(timeIntervalSince1970: stored)
        lastNASARotationDate = d
        return d
    }

    private func recordNASARotationTimestamp(_ date: Date) {
        lastNASARotationDate = date
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: DefaultsKey.skyObservatoryLastNASARotationEpoch)
    }

    private func loadNASAPhoto(_ photo: SkyObservatoryNASAPhoto, animated: Bool, isRotationEvent: Bool = false) {
        let token = UUID()
        nasaFetchToken = token
        isLoadingNASAPhoto = true

        SkyObservatoryNASAGalleryStore.shared.fetchImage(for: photo) { [weak self] image, resolvedPhoto in
            guard let self, self.isAvailable, self.nasaFetchToken == token else { return }
            self.isLoadingNASAPhoto = false
            if let image {
                // Publish metadata and image as one atomic value so subscribers never observe a mismatch.
                self.displayedNASAPhoto = DisplayedNASAPhoto(photo: resolvedPhoto, image: image)
                if resolvedPhoto.validatedImageURL != nil,
                   self.config.nasaPhotoCurrentID != resolvedPhoto.id {
                    self.config.nasaPhotoCurrentID = resolvedPhoto.id
                    self.persistConfig()
                }
                self.pushNASAPhotoToActiveSurfaces(image: image, photo: resolvedPhoto, animated: animated)
                if isRotationEvent {
                    self.recordNASARotationTimestamp(Date())
                    self.updateNASARotationTimer(forceReschedule: true)
                }
                if self.config.lockScreenEnabled && self.config.wallpaperMode == .nasaPhoto {
                    self.applyCurrentSkyAsStaticWallpaper(mode: .nasaPhoto, silent: true)
                }
            }
        }
    }

    private func pushNASAPhotoToActiveSurfaces(image: NSImage, photo: SkyObservatoryNASAPhoto, animated: Bool) {
        for surface in wallpaperSurfaces {
            if case .nasa(let view) = surface.renderer {
                view.display(image: image, photo: photo, animated: animated)
            }
        }
        for surface in screenSaverSurfaces {
            if case .nasa(let view) = surface.renderer {
                view.display(image: image, photo: photo, animated: animated)
            }
        }
    }

    private func updateNASARotationTimer(forceReschedule: Bool = false) {
        let wallpaperNeedsNASA = isWallpaperRunning && wallpaperUsesNASAMode && !isWallpaperPaused
        let screenSaverNeedsNASA = isScreenSaverActive && screenSaverUsesNASAMode
        let lockScreenNeedsNASA = config.lockScreenEnabled && config.wallpaperMode == .nasaPhoto && !isScreenLocked && !isDisplayAsleep
        guard isAvailable, wallpaperNeedsNASA || screenSaverNeedsNASA || lockScreenNeedsNASA else {
            nasaRotationTimer?.invalidate()
            nasaRotationTimer = nil
            nasaRotationTimerInterval = nil
            return
        }

        let interval = TimeInterval(
            min(
                max(SkyObservatoryConfig.minRotationIntervalSeconds, config.nasaPhotoIntervalSeconds),
                SkyObservatoryConfig.maxRotationIntervalSeconds
            )
        )
        // Preserve an already running timer with the same interval unless explicitly rescheduled
        // after a manual or automatic photo rotation.
        if !forceReschedule && nasaRotationTimer != nil && nasaRotationTimerInterval == interval {
            return
        }

        let now = Date()
        if resolvedLastNASARotationDate() == nil {
            recordNASARotationTimestamp(now)
        }
        let remaining = SkyObservatoryConfig.remainingRotationDelay(
            intervalSeconds: config.nasaPhotoIntervalSeconds,
            lastRotationAt: resolvedLastNASARotationDate(),
            now: now
        )
        if !forceReschedule && remaining <= 0.5 && !isScreenLocked && !isDisplayAsleep {
            nextRandomNASAPhoto()
            scheduleNextNASARotationTimer(delay: interval, interval: interval)
            return
        }
        scheduleNextNASARotationTimer(delay: forceReschedule ? interval : max(1.0, remaining), interval: interval)
    }

    private func scheduleNextNASARotationTimer(delay: TimeInterval, interval: TimeInterval) {
        nasaRotationTimer?.invalidate()
        nasaRotationTimer = nil
        nasaRotationTimerInterval = interval

        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.nasaRotationTimer = nil
            self.nasaRotationTimerInterval = nil
            if self.isScreenLocked || self.isDisplayAsleep {
                return
            }
            let remaining = SkyObservatoryConfig.remainingRotationDelay(
                intervalSeconds: self.config.nasaPhotoIntervalSeconds,
                lastRotationAt: self.resolvedLastNASARotationDate(),
                now: Date()
            )
            if remaining > 1.0 {
                self.scheduleNextNASARotationTimer(delay: remaining, interval: interval)
                return
            }
            self.nextRandomNASAPhoto()
            self.scheduleNextNASARotationTimer(delay: interval, interval: interval)
        }
        timer.tolerance = min(15.0, delay * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        nasaRotationTimer = timer
    }

    // MARK: - Live Desktop Wallpaper

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func activeScreenPairs() -> [(screen: NSScreen, spec: SkyObservatoryScreenSpec)] {
        let all = NSScreen.screens
        guard !all.isEmpty else { return [] }
        let primaryMaxY = all.first?.frame.maxY ?? 0
        let reservedRealIDs = Set(all.compactMap { screen -> UInt32? in
            let id = Self.displayID(for: screen)
            return id != 0 ? id : nil
        })
        var seen = Set<UInt32>()
        var syntheticNext: UInt32 = 0xFFFF_0001
        var pairs: [(screen: NSScreen, spec: SkyObservatoryScreenSpec)] = []
        for screen in all {
            let f = screen.frame
            guard f.origin.x.isFinite, f.origin.y.isFinite,
                  f.size.width.isFinite, f.size.height.isFinite,
                  f.size.width >= 1.0, f.size.height >= 1.0 else {
                continue
            }
            let rawID = Self.displayID(for: screen)
            var id = rawID
            if id == 0 {
                while syntheticNext == 0 || reservedRealIDs.contains(syntheticNext) || seen.contains(syntheticNext) {
                    syntheticNext &+= 1
                }
                id = syntheticNext
                syntheticNext &+= 1
            }
            guard seen.insert(id).inserted else { continue }
            let cgBounds = (rawID != 0) ? CGDisplayBounds(rawID) : .zero
            let quartzBounds: CGRect
            if cgBounds.size.width >= 1.0 && cgBounds.size.height >= 1.0 {
                quartzBounds = cgBounds
            } else {
                quartzBounds = CGRect(
                    x: f.origin.x,
                    y: primaryMaxY - f.maxY,
                    width: f.size.width,
                    height: f.size.height
                )
            }
            let spec = SkyObservatoryScreenSpec(
                displayID: id,
                appKitFrame: f,
                quartzBounds: quartzBounds
            )
            pairs.append((screen, spec))
        }
        return pairs
    }

    private func targetWallpaperScreens() -> [NSScreen] {
        activeScreenPairs().map(\.screen)
    }

    private func createWallpaperSurface(
        for screen: NSScreen,
        spec: SkyObservatoryScreenSpec,
        level: NSWindow.Level,
        bgColor: NSColor,
        useNASA: Bool,
        language: AppLanguage
    ) -> SurfaceWindow? {
        let localRect = NSRect(origin: .zero, size: screen.frame.size)
        let window = SkyDesktopWallpaperWindow(
            contentRect: localRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = level
        window.isOpaque = true
        window.backgroundColor = bgColor
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.hidesOnDeactivate = false
        window.displaysWhenScreenProfileChanges = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.setFrame(screen.frame, display: true)

        if isMetalEngineAvailable {
            let (hosting, ctrl) = MainActor.assumeIsolated { () -> (NSHostingView<MeridianManagedSurfaceView>, MeridianSurfacePauseController) in
                let coord = MeridianObservatoryCoordinator.shared
                coord.syncAppLanguage(language)
                coord.startServicesIfNeeded()
                let pauseCtrl = MeridianSurfacePauseController()
                pauseCtrl.isPaused = false
                pauseCtrl.showHUD = config.wallpaperShowHUD
                pauseCtrl.isScreenSaver = false
                let view = MeridianManagedSurfaceView(coordinator: coord, pauseController: pauseCtrl)
                let host = NSHostingView(rootView: view)
                host.frame = localRect
                host.autoresizingMask = [.width, .height]
                return (host, pauseCtrl)
            }
            window.contentView = hosting
            window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(window.frame, screen.frame) {
                window.setFrame(screen.frame, display: true)
            }
            return SurfaceWindow(displayID: spec.displayID, frame: screen.frame, window: window, renderer: .metal(hosting, ctrl))
        }

        if useNASA {
            let photoView = SkyNASAPhotoCanvasView(frame: localRect)
            photoView.autoresizingMask = [.width, .height]
            photoView.configure(
                showHUD: config.wallpaperShowHUD,
                showCaption: config.nasaPhotoShowCaption,
                kenBurns: config.nasaPhotoKenBurns,
                language: language
            )
            if let img = currentNASAImage, let photo = currentNASAPhoto {
                photoView.display(image: img, photo: photo, animated: false)
            }
            window.contentView = photoView
            window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(window.frame, screen.frame) {
                window.setFrame(screen.frame, display: true)
            }
            return SurfaceWindow(displayID: spec.displayID, frame: screen.frame, window: window, renderer: .nasa(photoView))
        } else {
            guard let host = SkyObservatoryWebHost(
                frame: localRect,
                surface: .wallpaper,
                config: config,
                language: language,
                allowsInteraction: false
            ) else {
                window.close()
                return nil
            }
            window.contentView = host.webView
            window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(window.frame, screen.frame) {
                window.setFrame(screen.frame, display: true)
            }
            return SurfaceWindow(displayID: spec.displayID, frame: screen.frame, window: window, renderer: .web(host))
        }
    }

    private func startOrRefreshWallpaperWindows() {
        teardownWallpaperWindows()
        let pairs = activeScreenPairs()
        connectedDisplayCount = pairs.count
        guard isAvailable, config.wallpaperEnabled, !pairs.isEmpty else { return }

        let level = NSWindow.Level(rawValue: SkyObservatoryIdlePolicy.desktopWallpaperWindowLevel())
        let language = L10n.shared.language
        let bgColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)
        let useNASA = config.wallpaperMode.isNASAPhotoMode
        wallpaperUsesNASAMode = useNASA

        for pair in pairs {
            if let surface = createWallpaperSurface(
                for: pair.screen,
                spec: pair.spec,
                level: level,
                bgColor: bgColor,
                useNASA: useNASA,
                language: language
            ) {
                wallpaperSurfaces.append(surface)
            }
        }

        isWallpaperRunning = !wallpaperSurfaces.isEmpty
        if useNASA {
            ensureInitialNASAPhotoLoaded()
        }
        refreshWallpaperPauseState()
        updateNASARotationTimer()
    }

    private func reconcileWallpaperWindows() {
        let pairs = activeScreenPairs()
        connectedDisplayCount = pairs.count
        guard isAvailable, config.wallpaperEnabled else {
            if !wallpaperSurfaces.isEmpty { teardownWallpaperWindows() }
            return
        }
        guard !pairs.isEmpty else {
            teardownWallpaperWindows()
            return
        }

        let useNASA = config.wallpaperMode.isNASAPhotoMode
        if wallpaperSurfaces.isEmpty || wallpaperUsesNASAMode != useNASA {
            startOrRefreshWallpaperWindows()
            return
        }

        let currentEntries = wallpaperSurfaces.map { (displayID: $0.displayID, frame: $0.window.frame) }
        let diff = SkyObservatoryDisplayReconciler.diff(current: currentEntries, targets: pairs.map(\.spec))
        guard diff.hasChanges else {
            // Re-affirm ordering & visibility on every active display (e.g. after Space/wake rebuild).
            for surface in wallpaperSurfaces {
                surface.window.orderFrontRegardless()
            }
            refreshWallpaperPauseState()
            return
        }

        let removeSet = Set(diff.removeDisplayIDs)
        if !removeSet.isEmpty {
            var kept: [SurfaceWindow] = []
            for surface in wallpaperSurfaces {
                if removeSet.contains(surface.displayID) {
                    surface.renderer.teardown()
                    surface.window.orderOut(nil)
                    surface.window.contentView = nil
                    surface.window.close()
                } else {
                    kept.append(surface)
                }
            }
            wallpaperSurfaces = kept
        }

        let updateByID = Dictionary(
            diff.updateFrames.map { ($0.displayID, $0.frame) },
            uniquingKeysWith: { first, _ in first }
        )
        if !updateByID.isEmpty {
            for idx in wallpaperSurfaces.indices {
                let id = wallpaperSurfaces[idx].displayID
                if let newFrame = updateByID[id] {
                    wallpaperSurfaces[idx].frame = newFrame
                    wallpaperSurfaces[idx].window.setFrame(newFrame, display: true)
                    wallpaperSurfaces[idx].window.orderFrontRegardless()
                }
            }
        }

        if !diff.addScreens.isEmpty {
            let level = NSWindow.Level(rawValue: SkyObservatoryIdlePolicy.desktopWallpaperWindowLevel())
            let language = L10n.shared.language
            let bgColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)
            let pairByID = Dictionary(
                pairs.map { ($0.spec.displayID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for addedSpec in diff.addScreens {
                guard let pair = pairByID[addedSpec.displayID] else { continue }
                if let surface = createWallpaperSurface(
                    for: pair.screen,
                    spec: pair.spec,
                    level: level,
                    bgColor: bgColor,
                    useNASA: useNASA,
                    language: language
                ) {
                    wallpaperSurfaces.append(surface)
                }
            }
        }

        isWallpaperRunning = !wallpaperSurfaces.isEmpty
        if useNASA {
            ensureInitialNASAPhotoLoaded()
        }
        refreshWallpaperPauseState()
        updateNASARotationTimer()
    }

    private func teardownWallpaperWindows() {
        for surface in wallpaperSurfaces {
            surface.renderer.teardown()
            surface.window.orderOut(nil)
            surface.window.contentView = nil
            surface.window.close()
        }
        wallpaperSurfaces.removeAll()
        wallpaperUsesNASAMode = false
        isWallpaperRunning = false
        isWallpaperPaused = false
        updateFullscreenPollTimer()
        updateNASARotationTimer()
    }

    private func pushConfigToWallpaperWindows() {
        let language = L10n.shared.language
        for surface in wallpaperSurfaces {
            switch surface.renderer {
            case .metal(_, let ctrl):
                MainActor.assumeIsolated {
                    MeridianObservatoryCoordinator.shared.syncAppLanguage(language)
                    ctrl.showHUD = config.wallpaperShowHUD
                }
            case .web(let host):
                host.apply(config: config, surface: .wallpaper, language: language)
            case .nasa(let view):
                view.configure(
                    showHUD: config.wallpaperShowHUD,
                    showCaption: config.nasaPhotoShowCaption,
                    kenBurns: config.nasaPhotoKenBurns,
                    language: language
                )
            }
        }
    }

    private func refreshWallpaperPauseState() {
        guard !wallpaperSurfaces.isEmpty else {
            isWallpaperPaused = false
            updateFullscreenPollTimer()
            updateNASARotationTimer()
            return
        }
        let coveredIDs: Set<UInt32> = config.wallpaperPauseOnFullscreen ? detectFullscreenCoveredDisplayIDs() : []
        var allPaused = true
        for surface in wallpaperSurfaces {
            let screenPaused = SkyObservatoryIdlePolicy.shouldPauseDesktopWallpaper(
                isScreenLocked: isScreenLocked,
                isDisplayAsleep: isDisplayAsleep,
                isScreenSaverActive: isScreenSaverActive,
                pauseOnFullscreen: config.wallpaperPauseOnFullscreen,
                hasFullscreenAppOnScreen: coveredIDs.contains(surface.displayID)
            )
            surface.renderer.setPaused(screenPaused)
            if !screenPaused {
                allPaused = false
            }
        }
        isWallpaperPaused = allPaused
        updateFullscreenPollTimer()
        updateNASARotationTimer()
    }

    private func updateFullscreenPollTimer() {
        let shouldPoll = isAvailable
            && !wallpaperSurfaces.isEmpty
            && config.wallpaperPauseOnFullscreen
            && !isScreenLocked
            && !isDisplayAsleep
            && !isScreenSaverActive
        guard shouldPoll else {
            fullscreenPollTimer?.invalidate()
            fullscreenPollTimer = nil
            return
        }
        guard fullscreenPollTimer == nil else { return }
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.refreshWallpaperPauseState()
        }
        timer.tolerance = 0.75
        RunLoop.main.add(timer, forMode: .common)
        fullscreenPollTimer = timer
    }

    private func detectFullscreenCoveredDisplayIDs() -> Set<UInt32> {
        let specs = activeScreenPairs().map(\.spec)
        guard !specs.isEmpty else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var windowBounds: [CGRect] = []
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid == ownPID { continue }
            if let owner = info[kCGWindowOwnerName as String] as? String,
               owner == "Dock" || owner == "Window Server" || owner == "Finder" {
                continue
            }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            windowBounds.append(bounds)
        }
        return SkyObservatoryDisplayReconciler.fullscreenCoveredDisplayIDs(
            screens: specs,
            windowBoundsList: windowBounds
        )
    }

    // MARK: - Live Screen Saver

    private func createScreenSaverSurface(
        for screen: NSScreen,
        spec: SkyObservatoryScreenSpec,
        level: NSWindow.Level,
        bgColor: NSColor,
        useNASA: Bool,
        language: AppLanguage
    ) -> (surface: SurfaceWindow, window: SkyScreenSaverWindow)? {
        let localRect = NSRect(origin: .zero, size: screen.frame.size)
        let window = SkyScreenSaverWindow(
            contentRect: localRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = level
        window.isOpaque = true
        window.backgroundColor = bgColor
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.hidesOnDeactivate = false
        window.displaysWhenScreenProfileChanges = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.setFrame(screen.frame, display: true)
        window.onDismissInput = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.stopScreenSaver()
            }
        }

        if isMetalEngineAvailable {
            let (hosting, ctrl) = MainActor.assumeIsolated { () -> (NSHostingView<MeridianManagedSurfaceView>, MeridianSurfacePauseController) in
                let coord = MeridianObservatoryCoordinator.shared
                coord.syncAppLanguage(language)
                coord.startServicesIfNeeded()
                let pauseCtrl = MeridianSurfacePauseController()
                pauseCtrl.isPaused = false
                pauseCtrl.showHUD = config.screenSaverShowHUD
                pauseCtrl.isScreenSaver = true
                let view = MeridianManagedSurfaceView(coordinator: coord, pauseController: pauseCtrl)
                let host = NSHostingView(rootView: view)
                host.frame = localRect
                host.autoresizingMask = [.width, .height]
                return (host, pauseCtrl)
            }
            window.contentView = hosting
            window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(window.frame, screen.frame) {
                window.setFrame(screen.frame, display: true)
            }
            return (SurfaceWindow(displayID: spec.displayID, frame: screen.frame, window: window, renderer: .metal(hosting, ctrl)), window)
        }

        if useNASA {
            let photoView = SkyNASAPhotoCanvasView(frame: localRect)
            photoView.autoresizingMask = [.width, .height]
            photoView.configure(
                showHUD: config.screenSaverShowHUD,
                showCaption: config.nasaPhotoShowCaption,
                kenBurns: config.nasaPhotoKenBurns,
                language: language
            )
            if let img = currentNASAImage, let photo = currentNASAPhoto {
                photoView.display(image: img, photo: photo, animated: false)
            }
            window.contentView = photoView
            window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(window.frame, screen.frame) {
                window.setFrame(screen.frame, display: true)
            }
            return (SurfaceWindow(displayID: spec.displayID, frame: screen.frame, window: window, renderer: .nasa(photoView)), window)
        } else {
            guard let host = SkyObservatoryWebHost(
                frame: localRect,
                surface: .screenSaver,
                config: config,
                language: language,
                allowsInteraction: false
            ) else {
                window.close()
                return nil
            }
            window.contentView = host.webView
            window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(window.frame, screen.frame) {
                window.setFrame(screen.frame, display: true)
            }
            return (SurfaceWindow(displayID: spec.displayID, frame: screen.frame, window: window, renderer: .web(host)), window)
        }
    }

    func startScreenSaver(preview: Bool = false) {
        guard isAvailable else { return }
        if isScreenSaverActive { return }
        guard !CleaningModeManager.shared.isActive else { return }

        let pairs = activeScreenPairs()
        connectedDisplayCount = pairs.count
        guard !pairs.isEmpty else { return }

        ensureObserversInstalled()
        let useNASA = config.screenSaverMode.isNASAPhotoMode
        screenSaverUsesNASAMode = useNASA
        isScreenSaverActive = true
        refreshWallpaperPauseState()

        screenSaverActivatedUptime = ProcessInfo.processInfo.systemUptime
        screenSaverStartMouseLocation = NSEvent.mouseLocation

        let language = L10n.shared.language
        let bgColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)
        let level = NSWindow.Level(rawValue: SkyObservatoryIdlePolicy.screenSaverWindowLevel())
        var primaryWindow: SkyScreenSaverWindow?

        for pair in pairs {
            if let created = createScreenSaverSurface(
                for: pair.screen,
                spec: pair.spec,
                level: level,
                bgColor: bgColor,
                useNASA: useNASA,
                language: language
            ) {
                if primaryWindow == nil { primaryWindow = created.window }
                screenSaverSurfaces.append(created.surface)
            }
        }

        guard !screenSaverSurfaces.isEmpty else {
            isScreenSaverActive = false
            screenSaverUsesNASAMode = false
            refreshWallpaperPauseState()
            return
        }

        if let primaryWindow {
            NSApp.activate(ignoringOtherApps: true)
            primaryWindow.makeKeyAndOrderFront(nil)
        }
        // Re-order every display's screen saver window above all Spaces/menu bars after app activation.
        for surface in screenSaverSurfaces {
            surface.window.orderFrontRegardless()
            if !SkyObservatoryDisplayReconciler.framesRoughlyEqual(surface.window.frame, surface.frame) {
                surface.window.setFrame(surface.frame, display: true)
            }
        }

        if !cursorHidden {
            NSCursor.hide()
            cursorHidden = true
        }

        if useNASA {
            if currentNASAImage == nil || !preview {
                nextRandomNASAPhoto()
            } else {
                ensureInitialNASAPhotoLoaded()
            }
        }

        updateNASARotationTimer()
        installScreenSaverDismissMonitors(allowGracePeriod: preview)
    }

    private func reconcileScreenSaverWindows() {
        guard isScreenSaverActive, isAvailable else { return }
        let pairs = activeScreenPairs()
        connectedDisplayCount = pairs.count
        guard !pairs.isEmpty else {
            stopScreenSaver()
            return
        }

        let currentEntries = screenSaverSurfaces.map { (displayID: $0.displayID, frame: $0.window.frame) }
        let diff = SkyObservatoryDisplayReconciler.diff(current: currentEntries, targets: pairs.map(\.spec))

        let removeSet = Set(diff.removeDisplayIDs)
        if !removeSet.isEmpty {
            var kept: [SurfaceWindow] = []
            for surface in screenSaverSurfaces {
                if removeSet.contains(surface.displayID) {
                    surface.renderer.teardown()
                    surface.window.orderOut(nil)
                    surface.window.contentView = nil
                    surface.window.close()
                } else {
                    kept.append(surface)
                }
            }
            screenSaverSurfaces = kept
        }

        let updateByID = Dictionary(
            diff.updateFrames.map { ($0.displayID, $0.frame) },
            uniquingKeysWith: { first, _ in first }
        )
        if !updateByID.isEmpty {
            for idx in screenSaverSurfaces.indices {
                let id = screenSaverSurfaces[idx].displayID
                if let newFrame = updateByID[id] {
                    screenSaverSurfaces[idx].frame = newFrame
                    screenSaverSurfaces[idx].window.setFrame(newFrame, display: true)
                }
            }
        }

        if !diff.addScreens.isEmpty {
            let level = NSWindow.Level(rawValue: SkyObservatoryIdlePolicy.screenSaverWindowLevel())
            let language = L10n.shared.language
            let bgColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)
            let pairByID = Dictionary(
                pairs.map { ($0.spec.displayID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for addedSpec in diff.addScreens {
                guard let pair = pairByID[addedSpec.displayID] else { continue }
                if let created = createScreenSaverSurface(
                    for: pair.screen,
                    spec: pair.spec,
                    level: level,
                    bgColor: bgColor,
                    useNASA: screenSaverUsesNASAMode,
                    language: language
                ) {
                    screenSaverSurfaces.append(created.surface)
                }
            }
        }

        if screenSaverSurfaces.isEmpty {
            stopScreenSaver()
            return
        }
        for surface in screenSaverSurfaces {
            surface.window.orderFrontRegardless()
        }
    }

    func stopScreenSaver() {
        removeScreenSaverDismissMonitors()
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
        for surface in screenSaverSurfaces {
            surface.renderer.teardown()
            surface.window.orderOut(nil)
            surface.window.contentView = nil
            surface.window.close()
        }
        screenSaverSurfaces.removeAll()
        screenSaverUsesNASAMode = false
        if isScreenSaverActive {
            isScreenSaverActive = false
            refreshWallpaperPauseState()
        }
        updateNASARotationTimer()
    }

    private func pushConfigToScreenSaverWindows() {
        let language = L10n.shared.language
        for surface in screenSaverSurfaces {
            switch surface.renderer {
            case .metal(_, let ctrl):
                MainActor.assumeIsolated {
                    MeridianObservatoryCoordinator.shared.syncAppLanguage(language)
                    ctrl.showHUD = config.screenSaverShowHUD
                }
            case .web(let host):
                host.apply(config: config, surface: .screenSaver, language: language)
            case .nasa(let view):
                view.configure(
                    showHUD: config.screenSaverShowHUD,
                    showCaption: config.nasaPhotoShowCaption,
                    kenBurns: config.nasaPhotoKenBurns,
                    language: language
                )
            }
        }
    }

    private func installScreenSaverDismissMonitors(allowGracePeriod: Bool) {
        removeScreenSaverDismissMonitors()

        let mask: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved,
        ]

        let shouldDismiss: (NSEvent) -> Bool = { [weak self] event in
            guard let self, self.isScreenSaverActive else { return false }
            if event.type == .keyDown && event.keyCode == 53 {
                return true
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - self.screenSaverActivatedUptime
            if allowGracePeriod && elapsed < SkyObservatoryIdlePolicy.previewGraceSeconds {
                return false
            }
            if event.type == .mouseMoved {
                return SkyObservatoryIdlePolicy.shouldDismissOnPointerMove(
                    start: self.screenSaverStartMouseLocation,
                    current: NSEvent.mouseLocation
                )
            }
            return true
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if shouldDismiss(event) {
                self?.stopScreenSaver()
                return nil
            }
            return event
        }

        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            if shouldDismiss(event) {
                DispatchQueue.main.async { [weak self] in
                    self?.stopScreenSaver()
                }
            }
        }
    }

    private func removeScreenSaverDismissMonitors() {
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
            self.globalEventMonitor = nil
        }
    }

    private func updateIdleTimer() {
        idlePollTimer?.invalidate()
        idlePollTimer = nil

        guard isAvailable, config.screenSaverEnabled, config.screenSaverIdleSeconds > 0 else {
            return
        }

        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.pollIdleForScreenSaver()
        }
        timer.tolerance = 2.0
        RunLoop.main.add(timer, forMode: .common)
        idlePollTimer = timer
    }

    private func pollIdleForScreenSaver() {
        let idleSeconds = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: CGEventType(rawValue: ~0)!
        )
        let shouldStart = SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: isAvailable,
            enabled: config.screenSaverEnabled,
            idleSeconds: idleSeconds,
            thresholdSeconds: config.screenSaverIdleSeconds,
            isAlreadyActive: isScreenSaverActive,
            isScreenLocked: isScreenLocked,
            isDisplayAsleep: isDisplayAsleep,
            isCleaningModeActive: CleaningModeManager.shared.isActive,
            isRecordingActive: ScreenRecorderService.shared.isRecording
        )
        if shouldStart {
            startScreenSaver(preview: false)
        }
    }

    // MARK: - Automatic Lock Screen Wallpaper Sync

    private func resolvedLastLockScreenSyncDate() -> Date? {
        if let cached = lastLockScreenSyncDate { return cached }
        let stored = UserDefaults.standard.double(forKey: DefaultsKey.skyObservatoryLastLockScreenSyncEpoch)
        guard stored > 0 else { return nil }
        let d = Date(timeIntervalSince1970: stored)
        lastLockScreenSyncDate = d
        return d
    }

    private func recordLockScreenSyncTimestamp(_ date: Date) {
        lastLockScreenSyncDate = date
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: DefaultsKey.skyObservatoryLastLockScreenSyncEpoch)
    }

    private func scheduleLockScreenSync(delay: TimeInterval) {
        lockScreenDebounceWork?.cancel()
        lockScreenDebounceWork = nil
        guard isAvailable, config.lockScreenEnabled else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isAvailable, self.config.lockScreenEnabled else { return }
            self.lockScreenDebounceWork = nil
            self.applyCurrentSkyAsStaticWallpaper(mode: self.config.wallpaperMode, silent: true)
        }
        lockScreenDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, delay), execute: work)
    }

    private func updateLockScreenSyncTimer(forceReschedule: Bool = false) {
        // NASA photo mode syncs automatically on every photo load driven by updateNASARotationTimer.
        guard isAvailable, config.lockScreenEnabled, (isMetalEngineAvailable || config.wallpaperMode != .nasaPhoto) else {
            lockScreenSyncTimer?.invalidate()
            lockScreenSyncTimer = nil
            lockScreenSyncTimerInterval = nil
            return
        }
        let interval = config.lockScreenSyncIntervalSeconds()
        if !forceReschedule && lockScreenSyncTimer != nil && lockScreenSyncTimerInterval == interval {
            return
        }
        let now = Date()
        let remaining = SkyObservatoryConfig.remainingRotationDelay(
            intervalSeconds: Int(interval.rounded()),
            lastRotationAt: resolvedLastLockScreenSyncDate(),
            now: now
        )
        if !forceReschedule && remaining <= 0.5 && !isDisplayAsleep {
            applyCurrentSkyAsStaticWallpaper(mode: config.wallpaperMode, silent: true)
            scheduleNextLockScreenSyncTimer(delay: interval, interval: interval)
            return
        }
        scheduleNextLockScreenSyncTimer(delay: forceReschedule ? interval : max(1.0, remaining), interval: interval)
    }

    private func scheduleNextLockScreenSyncTimer(delay: TimeInterval, interval: TimeInterval) {
        lockScreenSyncTimer?.invalidate()
        lockScreenSyncTimer = nil
        lockScreenSyncTimerInterval = interval

        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.lockScreenSyncTimer = nil
            self.lockScreenSyncTimerInterval = nil
            guard self.isAvailable, self.config.lockScreenEnabled, (self.isMetalEngineAvailable || self.config.wallpaperMode != .nasaPhoto) else {
                return
            }
            if self.isDisplayAsleep { return }
            let remaining = SkyObservatoryConfig.remainingRotationDelay(
                intervalSeconds: Int(self.config.lockScreenSyncIntervalSeconds().rounded()),
                lastRotationAt: self.resolvedLastLockScreenSyncDate(),
                now: Date()
            )
            if remaining > 1.0 {
                self.scheduleNextLockScreenSyncTimer(delay: remaining, interval: interval)
                return
            }
            self.applyCurrentSkyAsStaticWallpaper(mode: self.config.wallpaperMode, silent: true)
            self.scheduleNextLockScreenSyncTimer(delay: interval, interval: interval)
        }
        timer.tolerance = min(30.0, delay * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        lockScreenSyncTimer = timer
    }

    // MARK: - 1-Click Static Sky / NASA Wallpaper Snapshot

    func applyCurrentSkyAsStaticWallpaper(mode: SkyObservatoryViewMode? = nil, silent: Bool = false) {
        guard isAvailable else { return }
        if silent && isCapturingSnapshot && !activeSnapshotIsSilent {
            pendingSilentLockScreenSync = true
            return
        }
        if silent {
            pendingSilentLockScreenSync = false
        }
        let strings = FeatureStrings.skyObservatory(L10n.shared.language)
        let targetMode = (mode ?? config.wallpaperMode).snapshotMode

        cancelSnapshotCapture()
        let token = UUID()
        setSnapshotGeneration(token)
        activeSnapshotIsSilent = silent
        isCapturingSnapshot = true
        if !silent {
            lastError = nil
            statusMessage = strings.staticWallpaperApplying
        }

        let pairs = activeScreenPairs()
        let captureSize = SkyObservatoryDisplayReconciler.snapshotCaptureSize(for: pairs.map(\.spec))

        if isMetalEngineAvailable {
            let pngData: Data? = MainActor.assumeIsolated {
                let coord = MeridianObservatoryCoordinator.shared
                coord.syncAppLanguage(L10n.shared.language)
                coord.startServicesIfNeeded()
                guard let cgImage = coord.renderCurrentSnapshotImage(
                    pixelWidth: Int(captureSize.width),
                    pixelHeight: Int(captureSize.height),
                    includePosterFooter: false
                ) else { return nil }
                let mutable = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
                    return nil
                }
                CGImageDestinationAddImage(dest, cgImage, nil)
                guard CGImageDestinationFinalize(dest) else { return nil }
                return mutable as Data
            }
            if let pngData, let fileURL = writeSnapshotPNG(pngData) {
                finishApplyingStaticWallpaperFile(fileURL, token: token)
                return
            }
        }

        if targetMode == .nasaPhoto {
            applyStaticNASAPhotoWallpaper(token: token)
            return
        }

        let screen = pairs.first?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let origin = screen?.frame.origin ?? .zero
        let offscreenWindow = NSWindow(
            contentRect: NSRect(origin: origin, size: captureSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        offscreenWindow.isOpaque = true
        offscreenWindow.backgroundColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)
        offscreenWindow.alphaValue = 0.01
        offscreenWindow.ignoresMouseEvents = true
        offscreenWindow.isReleasedWhenClosed = false
        offscreenWindow.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        offscreenWindow.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)

        var handled = false
        guard let host = SkyObservatoryWebHost(
            frame: NSRect(origin: .zero, size: captureSize),
            surface: .snapshot(targetMode),
            config: config,
            language: L10n.shared.language,
            allowsInteraction: false,
            onReady: { [weak self] ok in
                guard let self, self.currentSnapshotGeneration() == token, !handled else { return }
                handled = true
                if !ok {
                    self.failStaticWallpaperSnapshot(token: token)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.finishStaticWallpaperSnapshot(token: token)
                }
            }
        ) else {
            failStaticWallpaperSnapshot(token: token)
            offscreenWindow.close()
            return
        }

        offscreenWindow.contentView = host.webView
        offscreenWindow.orderBack(nil)
        snapshotWindow = offscreenWindow
        snapshotHost = host

        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            guard let self, self.currentSnapshotGeneration() == token, !handled else { return }
            handled = true
            self.failStaticWallpaperSnapshot(token: token)
        }
    }

    private func applyStaticNASAPhotoWallpaper(token: UUID) {
        let applyImage: (NSImage) -> Void = { [weak self] image in
            guard let self, self.isAvailable, self.currentSnapshotGeneration() == token else { return }
            guard let pngData = SkyObservatoryNASAGalleryStore.shared.pngData(from: image),
                  let fileURL = self.writeSnapshotPNG(pngData) else {
                self.failStaticWallpaperSnapshot(token: token)
                return
            }
            self.finishApplyingStaticWallpaperFile(fileURL, token: token)
        }

        if let existing = currentNASAImage {
            applyImage(existing)
            return
        }

        guard let targetPhoto = currentNASAPhoto
            ?? SkyObservatoryNASAGalleryStore.shared.pickRandom(excludingID: nil) else {
            failStaticWallpaperSnapshot(token: token)
            return
        }

        SkyObservatoryNASAGalleryStore.shared.fetchImage(for: targetPhoto) { [weak self] image, resolved in
            guard let self, self.isAvailable, self.currentSnapshotGeneration() == token else { return }
            guard let image else {
                self.failStaticWallpaperSnapshot(token: token)
                return
            }
            self.displayedNASAPhoto = DisplayedNASAPhoto(photo: resolved, image: image)
            applyImage(image)
        }
    }

    private func failStaticWallpaperSnapshot(token: UUID) {
        guard currentSnapshotGeneration() == token else { return }
        let strings = FeatureStrings.skyObservatory(L10n.shared.language)
        let wasSilent = activeSnapshotIsSilent
        setSnapshotGeneration(UUID())
        teardownSnapshotHost()
        activeSnapshotIsSilent = false
        isCapturingSnapshot = false
        if !wasSilent {
            statusMessage = nil
            lastError = strings.staticWallpaperFailed
            if pendingSilentLockScreenSync && config.lockScreenEnabled {
                pendingSilentLockScreenSync = false
                scheduleLockScreenSync(delay: 0.2)
            }
        }
    }

    private func cancelSnapshotCapture() {
        let wasSilent = activeSnapshotIsSilent
        setSnapshotGeneration(UUID())
        teardownSnapshotHost()
        activeSnapshotIsSilent = false
        if isCapturingSnapshot {
            isCapturingSnapshot = false
            if !wasSilent {
                statusMessage = nil
            }
        }
    }

    private func finishStaticWallpaperSnapshot(token: UUID) {
        guard isAvailable, currentSnapshotGeneration() == token, let host = snapshotHost else { return }

        host.webView.evaluateJavaScript("Boolean(window.MACSUITE_SKY && window.MACSUITE_SKY.isReady())") { [weak self] result, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isAvailable, self.currentSnapshotGeneration() == token,
                      let activeHost = self.snapshotHost, activeHost === host else { return }
                guard error == nil, (result as? Bool) == true else {
                    self.failStaticWallpaperSnapshot(token: token)
                    return
                }

                let snapConfig = WKSnapshotConfiguration()
                snapConfig.rect = activeHost.webView.bounds
                activeHost.webView.takeSnapshot(with: snapConfig) { [weak self] image, snapError in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isAvailable, self.currentSnapshotGeneration() == token else { return }
                        self.teardownSnapshotHost()

                        guard snapError == nil, let image,
                              let pngData = self.pngData(from: image),
                              let fileURL = self.writeSnapshotPNG(pngData) else {
                            self.failStaticWallpaperSnapshot(token: token)
                            return
                        }
                        self.finishApplyingStaticWallpaperFile(fileURL, token: token)
                    }
                }
            }
        }
    }

    private func finishApplyingStaticWallpaperFile(_ fileURL: URL, token: UUID) {
        let strings = FeatureStrings.skyObservatory(L10n.shared.language)
        let appliedAllDisplaysMode = config.wallpaperAllDisplays
        let wasSilent = activeSnapshotIsSilent
        applyDesktopImageURL(fileURL, token: token) { [weak self] applied, safeToSweepOld, storeSucceeded in
            guard let self, self.isAvailable, self.currentSnapshotGeneration() == token else {
                return
            }
            self.activeSnapshotIsSilent = false
            self.isCapturingSnapshot = false
            if applied {
                self.lastAppliedStaticWallpaperURL = fileURL
                if safeToSweepOld {
                    self.sweepOldSnapshots(keeping: fileURL)
                } else if !appliedAllDisplaysMode {
                    self.pruneExcessSingleDisplaySnapshots(protecting: fileURL)
                }
                if !wasSilent {
                    self.lastError = nil
                    self.statusMessage = strings.staticWallpaperSuccess
                }
                if !wasSilent && self.pendingSilentLockScreenSync && self.config.lockScreenEnabled {
                    self.pendingSilentLockScreenSync = false
                    self.scheduleLockScreenSync(delay: 0.2)
                } else if self.config.lockScreenEnabled || wasSilent {
                    self.recordLockScreenSyncTimestamp(Date())
                    self.updateLockScreenSyncTimer(forceReschedule: true)
                }
            } else {
                let inUseByAnyScreen = NSScreen.screens.contains {
                    NSWorkspace.shared.desktopImageURL(for: $0)?.standardizedFileURL == fileURL.standardizedFileURL
                }
                if !inUseByAnyScreen && !storeSucceeded {
                    try? FileManager.default.removeItem(at: fileURL)
                }
                if !wasSilent {
                    self.statusMessage = nil
                    self.lastError = strings.staticWallpaperFailed
                    if self.pendingSilentLockScreenSync && self.config.lockScreenEnabled {
                        self.pendingSilentLockScreenSync = false
                        self.scheduleLockScreenSync(delay: 0.2)
                    }
                }
            }
        }
    }

    private func pngData(from image: NSImage) -> Data? {
        SkyObservatoryNASAGalleryStore.shared.pngData(from: image)
    }

    private func snapshotDirectory() -> URL? {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("SkyObservatory", isDirectory: true)
    }

    private func writeSnapshotPNG(_ data: Data) -> URL? {
        guard let folder = snapshotDirectory() else { return nil }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let timestamp = Int(Date().timeIntervalSince1970)
            let fileURL = folder.appendingPathComponent("sky-wallpaper-\(timestamp)-\(UUID().uuidString.prefix(6)).png")
            try data.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            return nil
        }
    }

    private func sweepOldSnapshots(keeping currentURL: URL) {
        guard let folder = snapshotDirectory(),
              let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return
        }
        for url in existing where url.lastPathComponent.hasPrefix("sky-wallpaper-") && url != currentURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func pruneExcessSingleDisplaySnapshots(protecting currentURL: URL) {
        guard let folder = snapshotDirectory() else { return }
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else {
            return
        }
        let files: [SkyObservatoryNASACatalog.CachedFileInfo] = urls.compactMap { url in
            guard url.lastPathComponent.hasPrefix("sky-wallpaper-"),
                  let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return SkyObservatoryNASACatalog.CachedFileInfo(
                url: url,
                bytes: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate ?? .distantPast
            )
        }
        var protected: Set<URL> = [currentURL.standardizedFileURL]
        for screen in NSScreen.screens {
            if let activeURL = NSWorkspace.shared.desktopImageURL(for: screen) {
                protected.insert(activeURL.standardizedFileURL)
            }
        }
        let excess = SkyObservatoryIdlePolicy.excessSingleDisplaySnapshotURLs(
            files: files,
            keepingMostRecent: 12,
            protectedURLs: protected
        )
        for url in excess {
            try? fm.removeItem(at: url)
        }
    }

    private func applyDesktopImageURL(_ url: URL,
                                      token: UUID,
                                      completion: @escaping (_ applied: Bool, _ safeToSweepOld: Bool, _ storeSucceeded: Bool) -> Void) {
        let screens = targetWallpaperScreens()
        guard !screens.isEmpty else {
            completion(false, false, false)
            return
        }

        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            .allowClipping: true,
        ]
        var appliedCount = 0
        for screen in screens {
            if (try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)) != nil {
                appliedCount += 1
            }
        }
        let allCurrentScreensOK = (appliedCount == screens.count)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let storeOK = WallpaperStore.setImageOnAllSpaces(url) { [weak self] in
                self?.currentSnapshotGeneration() == token
            }
            DispatchQueue.main.async {
                let applied = allCurrentScreensOK
                let safeToSweepOld = SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
                    applyAllDisplays: true,
                    allCurrentScreensSucceeded: allCurrentScreensOK,
                    allSpacesStoreSucceeded: storeOK
                )
                completion(applied, safeToSweepOld, storeOK)
            }
        }
    }

    private func teardownSnapshotHost() {
        snapshotHost?.teardown()
        snapshotHost = nil
        snapshotWindow?.orderOut(nil)
        snapshotWindow?.contentView = nil
        snapshotWindow?.close()
        snapshotWindow = nil
    }

    // MARK: - Observers & Memory Discipline

    private static let cgDisplayReconfigTrampoline: CGDisplayReconfigurationCallBack = { _, flags, _ in
        let relevant: CGDisplayChangeSummaryFlags = [
            .addFlag, .removeFlag, .movedFlag, .setModeFlag,
            .enabledFlag, .disabledFlag, .desktopShapeChangedFlag,
            .mirrorFlag, .unMirrorFlag,
        ]
        guard !flags.intersection(relevant).isEmpty else { return }
        DispatchQueue.main.async {
            SkyObservatoryService.shared.handleDisplayTopologyChange()
        }
    }

    private func cancelScheduledDisplayReconciles() {
        for item in displayReconcileWorks {
            item.cancel()
        }
        displayReconcileWorks.removeAll()
    }

    private func handleDisplayTopologyChange() {
        connectedDisplayCount = activeScreenPairs().count
        guard isAvailable else { return }
        scheduleDisplayReconcile(includeImmediate: true)
    }

    private func reapplyStaticWallpaperToAllConnectedDisplaysIfNeeded() {
        guard isAvailable, !isDisplayAsleep, !isScreenLocked else { return }
        let pairs = activeScreenPairs()
        let currentIDs = Set(pairs.map(\.spec.displayID))
        let newlyAddedIDs = currentIDs.subtracting(knownTopologyDisplayIDs)
        knownTopologyDisplayIDs = currentIDs
        guard !pairs.isEmpty else { return }
        if !config.lockScreenEnabled && newlyAddedIDs.isEmpty {
            return
        }
        let screens = pairs.map(\.screen)

        // Resolve a currently active Sky Observatory static wallpaper file if still in use on any display
        // (so we never overwrite a wallpaper the user manually changed in System Settings, while still
        // surviving app relaunches when an existing monitor is displaying our snapshot).
        let activeSnapshotURL: URL? = {
            if let url = lastAppliedStaticWallpaperURL,
               FileManager.default.fileExists(atPath: url.path) {
                let stillActive = screens.contains {
                    NSWorkspace.shared.desktopImageURL(for: $0)?.standardizedFileURL == url.standardizedFileURL
                }
                if stillActive || config.lockScreenEnabled {
                    return url
                }
            }
            if let folder = snapshotDirectory()?.standardizedFileURL {
                for screen in screens {
                    if let current = NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL,
                       current.deletingLastPathComponent() == folder,
                       current.lastPathComponent.hasPrefix("sky-wallpaper-"),
                       FileManager.default.fileExists(atPath: current.path) {
                        return current
                    }
                }
            }
            return nil
        }()

        if let url = activeSnapshotURL {
            let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                .allowClipping: true,
            ]
            let targetPairs = config.lockScreenEnabled
                ? pairs
                : pairs.filter { newlyAddedIDs.contains($0.spec.displayID) }
            for pair in targetPairs {
                if NSWorkspace.shared.desktopImageURL(for: pair.screen)?.standardizedFileURL != url.standardizedFileURL {
                    _ = try? NSWorkspace.shared.setDesktopImageURL(url, for: pair.screen, options: options)
                }
            }
        } else if config.lockScreenEnabled {
            scheduleLockScreenSync(delay: 0.8)
        }
    }

    private func scheduleDisplayReconcile(includeImmediate: Bool) {
        cancelScheduledDisplayReconciles()
        let delays: [TimeInterval] = includeImmediate ? [0.15, 0.65, 1.6] : [0.45, 1.4]
        for (idx, delay) in delays.enumerated() {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isAvailable else { return }
                self.connectedDisplayCount = self.activeScreenPairs().count
                if self.config.wallpaperEnabled {
                    self.reconcileWallpaperWindows()
                }
                if self.isScreenSaverActive {
                    self.reconcileScreenSaverWindows()
                }
                if includeImmediate && idx == delays.count - 1 {
                    self.reapplyStaticWallpaperToAllConnectedDisplaysIfNeeded()
                }
            }
            displayReconcileWorks.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func ensureObserversInstalled() {
        guard !observersInstalled else { return }
        observersInstalled = true

        if !cgReconfigCallbackInstalled {
            if CGDisplayRegisterReconfigurationCallback(Self.cgDisplayReconfigTrampoline, nil) == .success {
                cgReconfigCallbackInstalled = true
            }
        }

        let nc = NotificationCenter.default
        let wsnc = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()

        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.handleDisplayTopologyChange()
        }

        wsnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isDisplayAsleep = true
            self.stopScreenSaver()
            self.refreshWallpaperPauseState()
        }
        wsnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isDisplayAsleep = false
            self.refreshWallpaperPauseState()
            self.scheduleDisplayReconcile(includeImmediate: false)
            self.updateLockScreenSyncTimer()
            self.flushPendingLockScreenSyncIfNeeded()
        }
        wsnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isDisplayAsleep = true
            self.stopScreenSaver()
            self.refreshWallpaperPauseState()
        }
        wsnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isDisplayAsleep = false
            self.refreshWallpaperPauseState()
            self.scheduleDisplayReconcile(includeImmediate: false)
            self.updateLockScreenSyncTimer()
            self.flushPendingLockScreenSyncIfNeeded()
        }
        wsnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.config.wallpaperEnabled && self.isAvailable {
                for surface in self.wallpaperSurfaces {
                    surface.window.orderFrontRegardless()
                }
            }
            self.refreshWallpaperPauseState()
        }
        wsnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWallpaperPauseState()
        }

        dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isScreenLocked = true
            self.stopScreenSaver()
            self.refreshWallpaperPauseState()
            if self.isAvailable && self.config.lockScreenEnabled && (self.isMetalEngineAvailable || self.config.wallpaperMode != .nasaPhoto) {
                let staleThreshold = min(300.0, self.config.lockScreenSyncIntervalSeconds())
                let isStale = self.resolvedLastLockScreenSyncDate().map {
                    Date().timeIntervalSince($0) >= staleThreshold
                } ?? true
                if isStale {
                    self.applyCurrentSkyAsStaticWallpaper(mode: self.config.wallpaperMode, silent: true)
                }
            }
        }
        dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isScreenLocked = false
            self.refreshWallpaperPauseState()
            self.updateLockScreenSyncTimer()
            self.flushPendingLockScreenSyncIfNeeded()
        }

        MainActor.assumeIsolated {
            MeridianObservatoryCoordinator.shared.onVisualChange = { [weak self] in
                guard let self, self.isAvailable else { return }
                if self.config.lockScreenEnabled && !self.isDisplayAsleep && !self.isScreenLocked {
                    self.scheduleLockScreenSync(delay: 1.0)
                }
            }
        }

        languageObserver = L10n.shared.$language
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    MeridianObservatoryCoordinator.shared.syncAppLanguage(L10n.shared.language)
                }
                if self.isWallpaperRunning {
                    self.pushConfigToWallpaperWindows()
                }
                if self.isScreenSaverActive {
                    self.pushConfigToScreenSaverWindows()
                }
            }
    }

    private func flushPendingLockScreenSyncIfNeeded() {
        guard isAvailable, config.lockScreenEnabled, pendingSilentLockScreenSync, !isDisplayAsleep, !isScreenLocked else {
            return
        }
        pendingSilentLockScreenSync = false
        scheduleLockScreenSync(delay: 0.5)
    }

    private func handleMemoryReclaim(_ trigger: IdleMemoryReclaimTrigger) -> Bool {
        switch trigger {
        case .systemSleep:
            isDisplayAsleep = true
            let hadScreenSaver = isScreenSaverActive
            let hadSnapshot = snapshotHost != nil || isCapturingSnapshot
            if isCapturingSnapshot && activeSnapshotIsSilent && config.lockScreenEnabled {
                pendingSilentLockScreenSync = true
            }
            stopScreenSaver()
            refreshWallpaperPauseState()
            cancelSnapshotCapture()
            SkyObservatoryNASAGalleryStore.shared.clearMemoryCache()
            return hadScreenSaver || hadSnapshot
        case .memoryPressure:
            var reclaimed = false
            if !isCapturingSnapshot && snapshotHost != nil {
                teardownSnapshotHost()
                reclaimed = true
            }
            SkyObservatoryNASAGalleryStore.shared.clearMemoryCache()
            refreshWallpaperPauseState()
            return reclaimed
        case .idleSweep:
            refreshWallpaperPauseState()
            return false
        }
    }

    private func persistConfig() {
        if let data = config.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.skyObservatoryConfig)
        }
    }
}
