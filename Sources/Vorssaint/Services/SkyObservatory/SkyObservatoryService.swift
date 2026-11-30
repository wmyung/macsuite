// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Combine
import CoreGraphics
import Foundation
import WebKit

private final class SkyDesktopWallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class SkyScreenSaverWindow: NSWindow {
    var onDismissInput: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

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

/// Manages MacSuite’s offline real-time 3D Sky Observatory Live Desktop Wallpaper,
/// Live Screen Saver, and 1-click Static Sky Wallpaper Snapshot.
final class SkyObservatoryService: ObservableObject {
    static let shared = SkyObservatoryService()

    @Published private(set) var config: SkyObservatoryConfig
    @Published private(set) var isWallpaperRunning = false
    @Published private(set) var isWallpaperPaused = false
    @Published private(set) var isScreenSaverActive = false
    @Published private(set) var isCapturingSnapshot = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?

    private struct SurfaceWindow {
        let window: NSWindow
        let host: SkyObservatoryWebHost
    }

    private var wallpaperSurfaces: [SurfaceWindow] = []
    private var screenSaverSurfaces: [SurfaceWindow] = []
    private var snapshotWindow: NSWindow?
    private var snapshotHost: SkyObservatoryWebHost?
    private let snapshotGenerationLock = NSLock()
    private var snapshotToken = UUID()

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

    private var idlePollTimer: Timer?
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

    func syncWithPreferences() {
        guard isAvailable else {
            stopAll()
            return
        }

        ensureObserversInstalled()
        IdleMemoryReclaimCoordinator.shared.register(key: "sky_observatory") { [weak self] trigger in
            self?.handleMemoryReclaim(trigger) ?? false
        }

        if config.wallpaperEnabled {
            startOrRefreshWallpaperWindows()
        } else {
            teardownWallpaperWindows()
        }

        updateIdleTimer()
    }

    func stopAll() {
        stopScreenSaver()
        teardownWallpaperWindows()
        cancelSnapshotCapture()
        idlePollTimer?.invalidate()
        idlePollTimer = nil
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

        let layoutChanged = old.wallpaperEnabled != next.wallpaperEnabled
            || old.wallpaperAllDisplays != next.wallpaperAllDisplays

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
            pushConfigToScreenSaverWindows()
        }

        updateIdleTimer()
    }

    func toggleLiveWallpaper() {
        guard isAvailable else { return }
        updateConfig { $0.wallpaperEnabled.toggle() }
    }

    // MARK: - Live Desktop Wallpaper

    private func targetWallpaperScreens() -> [NSScreen] {
        let all = NSScreen.screens
        guard !all.isEmpty else { return [] }
        if config.wallpaperAllDisplays {
            return all
        }
        return [NSScreen.main ?? all[0]]
    }

    private func startOrRefreshWallpaperWindows() {
        teardownWallpaperWindows()
        guard isAvailable, config.wallpaperEnabled else { return }

        let screens = targetWallpaperScreens()
        guard !screens.isEmpty else { return }

        let level = NSWindow.Level(rawValue: SkyObservatoryIdlePolicy.desktopWallpaperWindowLevel())
        let language = L10n.shared.language
        let bgColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)

        for screen in screens {
            let window = SkyDesktopWallpaperWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.setFrame(screen.frame, display: false)
            window.level = level
            window.isOpaque = true
            window.backgroundColor = bgColor
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

            guard let host = SkyObservatoryWebHost(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                surface: .wallpaper,
                config: config,
                language: language,
                allowsInteraction: false
            ) else {
                window.close()
                continue
            }

            window.contentView = host.webView
            window.orderBack(nil)
            wallpaperSurfaces.append(SurfaceWindow(window: window, host: host))
        }

        isWallpaperRunning = !wallpaperSurfaces.isEmpty
        refreshWallpaperPauseState()
    }

    private func teardownWallpaperWindows() {
        for surface in wallpaperSurfaces {
            surface.host.teardown()
            surface.window.orderOut(nil)
            surface.window.contentView = nil
            surface.window.close()
        }
        wallpaperSurfaces.removeAll()
        isWallpaperRunning = false
        isWallpaperPaused = false
    }

    private func pushConfigToWallpaperWindows() {
        let language = L10n.shared.language
        for surface in wallpaperSurfaces {
            surface.host.apply(config: config, surface: .wallpaper, language: language)
        }
    }

    private func refreshWallpaperPauseState() {
        guard !wallpaperSurfaces.isEmpty else {
            isWallpaperPaused = false
            return
        }
        let hasFullscreen = config.wallpaperPauseOnFullscreen ? detectFullscreenAppOnMainSpace() : false
        let shouldPause = SkyObservatoryIdlePolicy.shouldPauseDesktopWallpaper(
            isScreenLocked: isScreenLocked,
            isDisplayAsleep: isDisplayAsleep,
            isScreenSaverActive: isScreenSaverActive,
            pauseOnFullscreen: config.wallpaperPauseOnFullscreen,
            hasFullscreenAppOnScreen: hasFullscreen
        )
        isWallpaperPaused = shouldPause
        for surface in wallpaperSurfaces {
            surface.host.setPaused(shouldPause)
        }
    }

    private func detectFullscreenAppOnMainSpace() -> Bool {
        guard let screens = NSScreen.screens as [NSScreen]?, !screens.isEmpty else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid == ownPID { continue }
            if let owner = info[kCGWindowOwnerName as String] as? String,
               owner == "Dock" || owner == "Window Server" || owner == "Finder" {
                continue
            }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            for screen in screens {
                if bounds.width >= screen.frame.width - 2 && bounds.height >= screen.frame.height - 2 {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Live Screen Saver

    func startScreenSaver(preview: Bool = false) {
        guard isAvailable else { return }
        if isScreenSaverActive { return }
        guard !CleaningModeManager.shared.isActive else { return }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        ensureObserversInstalled()
        isScreenSaverActive = true
        refreshWallpaperPauseState()

        screenSaverActivatedUptime = ProcessInfo.processInfo.systemUptime
        screenSaverStartMouseLocation = NSEvent.mouseLocation

        let language = L10n.shared.language
        let bgColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0)
        var primaryWindow: SkyScreenSaverWindow?

        for screen in screens {
            let window = SkyScreenSaverWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = true
            window.backgroundColor = bgColor
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            window.onDismissInput = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    self?.stopScreenSaver()
                }
            }

            guard let host = SkyObservatoryWebHost(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                surface: .screenSaver,
                config: config,
                language: language,
                allowsInteraction: false
            ) else {
                window.close()
                continue
            }

            window.contentView = host.webView
            window.orderFrontRegardless()
            if primaryWindow == nil {
                primaryWindow = window
            }
            screenSaverSurfaces.append(SurfaceWindow(window: window, host: host))
        }

        guard !screenSaverSurfaces.isEmpty else {
            isScreenSaverActive = false
            refreshWallpaperPauseState()
            return
        }

        if let primaryWindow {
            NSApp.activate(ignoringOtherApps: true)
            primaryWindow.makeKeyAndOrderFront(nil)
        }

        if !cursorHidden {
            NSCursor.hide()
            cursorHidden = true
        }

        installScreenSaverDismissMonitors(allowGracePeriod: preview)
    }

    func stopScreenSaver() {
        removeScreenSaverDismissMonitors()
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
        for surface in screenSaverSurfaces {
            surface.host.teardown()
            surface.window.orderOut(nil)
            surface.window.contentView = nil
            surface.window.close()
        }
        screenSaverSurfaces.removeAll()
        if isScreenSaverActive {
            isScreenSaverActive = false
            refreshWallpaperPauseState()
        }
    }

    private func pushConfigToScreenSaverWindows() {
        let language = L10n.shared.language
        for surface in screenSaverSurfaces {
            surface.host.apply(config: config, surface: .screenSaver, language: language)
        }
    }

    private func installScreenSaverDismissMonitors(allowGracePeriod: Bool) {
        removeScreenSaverDismissMonitors()

        let mask: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved,
        ]

        let shouldDismiss: (NSEvent) -> Bool = { [weak self] event in
            guard let self, self.isScreenSaverActive else { return false }
            // Escape always dismisses immediately with zero grace delay.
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

    // MARK: - 1-Click Static Sky Wallpaper Snapshot

    func applyCurrentSkyAsStaticWallpaper(mode: SkyObservatoryViewMode? = nil) {
        guard isAvailable else { return }
        let strings = FeatureStrings.skyObservatory(L10n.shared.language)
        let targetMode = (mode ?? config.wallpaperMode).snapshotMode

        cancelSnapshotCapture()
        let token = UUID()
        setSnapshotGeneration(token)
        isCapturingSnapshot = true
        lastError = nil
        statusMessage = strings.staticWallpaperApplying

        let screen = NSScreen.main ?? NSScreen.screens.first
        let rawSize = screen?.frame.size ?? NSSize(width: 1920, height: 1080)
        let scale = min(2560.0 / max(rawSize.width, 1.0), 1600.0 / max(rawSize.height, 1.0), 1.5)
        let captureSize = NSSize(
            width: max(1280, (rawSize.width * scale).rounded()),
            height: max(720, (rawSize.height * scale).rounded())
        )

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

        // Fail cleanly if WebGL or textures never report ready (never apply a blank frame).
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            guard let self, self.currentSnapshotGeneration() == token, !handled else { return }
            handled = true
            self.failStaticWallpaperSnapshot(token: token)
        }
    }

    private func failStaticWallpaperSnapshot(token: UUID) {
        guard currentSnapshotGeneration() == token else { return }
        let strings = FeatureStrings.skyObservatory(L10n.shared.language)
        setSnapshotGeneration(UUID())
        teardownSnapshotHost()
        isCapturingSnapshot = false
        statusMessage = nil
        lastError = strings.staticWallpaperFailed
    }

    private func cancelSnapshotCapture() {
        setSnapshotGeneration(UUID())
        teardownSnapshotHost()
        if isCapturingSnapshot {
            isCapturingSnapshot = false
            statusMessage = nil
        }
    }

    private func finishStaticWallpaperSnapshot(token: UUID) {
        guard isAvailable, currentSnapshotGeneration() == token, let host = snapshotHost else { return }
        let strings = FeatureStrings.skyObservatory(L10n.shared.language)

        // Re-check WebGL readiness right before snapshot in case the GPU context was lost after ready.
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
                            self.isCapturingSnapshot = false
                            self.statusMessage = nil
                            self.lastError = strings.staticWallpaperFailed
                            return
                        }

                        self.applyDesktopImageURL(fileURL, token: token) { [weak self] applied, safeToSweepOld in
                            guard let self, self.isAvailable, self.currentSnapshotGeneration() == token else {
                                if !applied { try? FileManager.default.removeItem(at: fileURL) }
                                return
                            }
                            self.isCapturingSnapshot = false
                            if applied {
                                if safeToSweepOld {
                                    self.sweepOldSnapshots(keeping: fileURL)
                                }
                                self.lastError = nil
                                self.statusMessage = strings.staticWallpaperSuccess
                            } else {
                                try? FileManager.default.removeItem(at: fileURL)
                                self.statusMessage = nil
                                self.lastError = strings.staticWallpaperFailed
                            }
                        }
                    }
                }
            }
        }
    }

    private func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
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

    private func applyDesktopImageURL(_ url: URL,
                                      token: UUID,
                                      completion: @escaping (_ applied: Bool, _ safeToSweepOld: Bool) -> Void) {
        let screens = targetWallpaperScreens()
        guard !screens.isEmpty else {
            completion(false, false)
            return
        }

        var appliedCount = 0
        for screen in screens {
            let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
            if (try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)) != nil {
                appliedCount += 1
            }
        }
        let allCurrentScreensOK = (appliedCount == screens.count)
        let anyCurrentOK = appliedCount > 0

        if config.wallpaperAllDisplays {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let storeOK = WallpaperStore.setImageOnAllSpaces(url) { [weak self] in
                    self?.currentSnapshotGeneration() == token
                }
                DispatchQueue.main.async {
                    let applied = anyCurrentOK || storeOK
                    let safeToSweepOld = SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
                        applyAllDisplays: true,
                        allCurrentScreensSucceeded: allCurrentScreensOK,
                        allSpacesStoreSucceeded: storeOK
                    )
                    completion(applied, safeToSweepOld)
                }
            }
        } else {
            completion(anyCurrentOK, false)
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

    private func ensureObserversInstalled() {
        guard !observersInstalled else { return }
        observersInstalled = true

        let nc = NotificationCenter.default
        let wsnc = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()

        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.config.wallpaperEnabled && self.isAvailable {
                self.startOrRefreshWallpaperWindows()
            }
            if self.isScreenSaverActive {
                self.stopScreenSaver()
            }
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
        }
        wsnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWallpaperPauseState()
        }
        wsnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWallpaperPauseState()
        }

        dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isScreenLocked = true
            self.stopScreenSaver()
            self.refreshWallpaperPauseState()
        }
        dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isScreenLocked = false
            self.refreshWallpaperPauseState()
        }

        languageObserver = L10n.shared.$language
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.isWallpaperRunning {
                    self.pushConfigToWallpaperWindows()
                }
                if self.isScreenSaverActive {
                    self.pushConfigToScreenSaverWindows()
                }
            }
    }

    private func handleMemoryReclaim(_ trigger: IdleMemoryReclaimTrigger) -> Bool {
        switch trigger {
        case .systemSleep:
            isDisplayAsleep = true
            let hadScreenSaver = isScreenSaverActive
            let hadSnapshot = snapshotHost != nil || isCapturingSnapshot
            stopScreenSaver()
            refreshWallpaperPauseState()
            cancelSnapshotCapture()
            return hadScreenSaver || hadSnapshot
        case .memoryPressure(let critical):
            var reclaimed = false
            if !isCapturingSnapshot && snapshotHost != nil {
                teardownSnapshotHost()
                reclaimed = true
            }
            if critical && isWallpaperPaused && !wallpaperSurfaces.isEmpty {
                // Under critical memory pressure, pause is already active; keep user preference intact.
                refreshWallpaperPauseState()
            } else {
                refreshWallpaperPauseState()
            }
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
