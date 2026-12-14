// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

final class PresentationToolsService: ObservableObject {
    static let shared = PresentationToolsService()

    @Published var config: PresentationToolsConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig()
            refreshActiveOverlays()
        }
    }

    @Published private(set) var isDrawActive = false
    @Published private(set) var isSpotlightActive = false
    @Published private(set) var isFocusDimActive = false
    @Published var isDrawClickThrough = false {
        didSet {
            for win in drawWindows {
                win.ignoresMouseEvents = isDrawClickThrough
            }
        }
    }

    @Published var activeDrawTool: PresentationDrawTool
    @Published var activeInkColor: PresentationInkColor
    @Published var activeFadeInk: Bool

    @Published private(set) var drawShortcutFailed = false
    @Published private(set) var spotlightShortcutFailed = false
    @Published private(set) var focusDimShortcutFailed = false

    private let drawHotkey = QuickToolHotkey(id: 65)
    private let spotlightHotkey = QuickToolHotkey(id: 66)
    private let focusDimHotkey = QuickToolHotkey(id: 67)

    // Overlay windows
    private var drawWindows: [PresentationDrawOverlayWindow] = []
    private var drawCanvasViews: [PresentationDrawCanvasView] = []
    private var palettePanel: NSPanel?
    private var fadeTickTimer: Timer?
    private var drawLocalKeyMonitor: Any?
    private var drawGlobalEscapeMonitor: Any?

    private var spotlightWindows: [NSWindow] = []
    private var spotlightViews: [PresentationSpotlightView] = []
    private var spotlightGlobalMonitor: Any?
    private var spotlightLocalMonitor: Any?
    private var spotlightRippleTimer: Timer?

    private var focusDimWindows: [NSWindow] = []
    private var focusDimViews: [PresentationFocusDimView] = []
    private var focusDimTimer: Timer?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?

    private init() {
        let loaded = PresentationToolsConfig.decode(UserDefaults.standard.data(forKey: DefaultsKey.presentationToolsConfig))
        self.config = loaded
        self.activeDrawTool = loaded.defaultTool
        self.activeInkColor = loaded.defaultColor
        self.activeFadeInk = loaded.fadeInkEnabled

        drawHotkey.onPress = { [weak self] in self?.toggleDraw() }
        spotlightHotkey.onPress = { [weak self] in self?.toggleSpotlight() }
        focusDimHotkey.onPress = { [weak self] in self?.toggleFocusDim() }

        installObservers()
    }

    func syncWithPreferences() {
        let available = AppFeature.presentationTools.isAvailable
        let enabled = available && UserDefaults.standard.bool(forKey: DefaultsKey.presentationToolsEnabled)

        let drawShortcut = GlobalShortcut.saved(for: DefaultsKey.presentationDrawShortcut, fallback: .presentationDrawDefault)
        let spotlightShortcut = GlobalShortcut.saved(for: DefaultsKey.presentationSpotlightShortcut, fallback: .presentationSpotlightDefault)
        let focusDimShortcut = GlobalShortcut.saved(for: DefaultsKey.presentationFocusDimShortcut, fallback: .presentationFocusDimDefault)

        drawShortcutFailed = !drawHotkey.sync(enabled: enabled, shortcut: drawShortcut, storageKey: DefaultsKey.presentationDrawShortcut)
        spotlightShortcutFailed = !spotlightHotkey.sync(enabled: enabled, shortcut: spotlightShortcut, storageKey: DefaultsKey.presentationSpotlightShortcut)
        focusDimShortcutFailed = !focusDimHotkey.sync(enabled: enabled, shortcut: focusDimShortcut, storageKey: DefaultsKey.presentationFocusDimShortcut)

        if !available {
            stopAll()
        }
    }

    func suspend() {
        drawHotkey.unregister()
        spotlightHotkey.unregister()
        focusDimHotkey.unregister()
    }

    func stopAll() {
        stopDraw()
        stopSpotlight()
        stopFocusDim()
    }

    // MARK: - 1. Live Screen Annotation

    func toggleDraw() {
        guard AppFeature.presentationTools.isAvailable else { return }
        if isDrawActive { stopDraw() } else { startDraw() }
    }

    func startDraw() {
        guard !isDrawActive else { return }
        activeDrawTool = config.defaultTool
        activeInkColor = config.defaultColor
        activeFadeInk = config.fadeInkEnabled
        isDrawClickThrough = false
        isDrawActive = true
        rebuildDrawWindows()
        showPalettePanel()
        installDrawKeyMonitor()
        startFadeTimerIfNeeded()
    }

    func stopDraw() {
        guard isDrawActive || !drawWindows.isEmpty else { return }
        isDrawActive = false
        isDrawClickThrough = false
        fadeTickTimer?.invalidate()
        fadeTickTimer = nil
        if let mon = drawLocalKeyMonitor {
            NSEvent.removeMonitor(mon)
            drawLocalKeyMonitor = nil
        }
        if let mon = drawGlobalEscapeMonitor {
            NSEvent.removeMonitor(mon)
            drawGlobalEscapeMonitor = nil
        }
        palettePanel?.orderOut(nil)
        palettePanel = nil
        for win in drawWindows {
            win.orderOut(nil)
        }
        drawWindows.removeAll()
        drawCanvasViews.removeAll()
    }

    func undoLastStroke() {
        // Undo most recently created stroke across all display canvases.
        var newestCanvas: PresentationDrawCanvasView?
        var newestTime: TimeInterval = -1
        for canvas in drawCanvasViews {
            if let last = canvas.strokes.last, last.createdAt > newestTime {
                newestTime = last.createdAt
                newestCanvas = canvas
            }
        }
        newestCanvas?.undoLast()
    }

    func clearAllStrokes() {
        for canvas in drawCanvasViews {
            canvas.clear()
        }
    }

    private func rebuildDrawWindows() {
        for win in drawWindows { win.orderOut(nil) }
        drawWindows.removeAll()
        drawCanvasViews.removeAll()

        for screen in NSScreen.screens {
            let win = PresentationDrawOverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 2)
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            win.ignoresMouseEvents = isDrawClickThrough

            let canvas = PresentationDrawCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size), service: self)
            canvas.autoresizingMask = [.width, .height]
            win.contentView = canvas
            win.orderFrontRegardless()
            if screen == NSScreen.main {
                win.makeKey()
            }
            drawWindows.append(win)
            drawCanvasViews.append(canvas)
        }
    }

    private func showPalettePanel() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let width: CGFloat = 560
        let height: CGFloat = 52
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: PresentationDrawPaletteView(service: self))
        if let screen {
            let vf = screen.visibleFrame
            panel.setFrame(NSRect(x: vf.midX - width / 2, y: vf.minY + 28, width: width, height: height), display: true)
        }
        panel.orderFrontRegardless()
        palettePanel = panel
    }

    private func installDrawKeyMonitor() {
        if let mon = drawLocalKeyMonitor {
            NSEvent.removeMonitor(mon)
            drawLocalKeyMonitor = nil
        }
        if let mon = drawGlobalEscapeMonitor {
            NSEvent.removeMonitor(mon)
            drawGlobalEscapeMonitor = nil
        }
        drawLocalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isDrawActive else { return event }
            if event.keyCode == 53 { // Escape always exits draw mode
                self.stopDraw()
                return nil
            }
            // Do not swallow typing inside Settings or other windows when click-through is on
            // or when a non-draw window is key.
            guard !self.isDrawClickThrough,
                  let keyWindow = NSApp.keyWindow,
                  self.drawWindows.contains(where: { $0 === keyWindow }) else {
                return event
            }
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if event.modifierFlags.contains(.command), chars == "z" {
                self.undoLastStroke()
                return nil
            }
            switch chars {
            case "1": self.activeDrawTool = .pen; return nil
            case "2": self.activeDrawTool = .highlighter; return nil
            case "3": self.activeDrawTool = .arrow; return nil
            case "4": self.activeDrawTool = .rectangle; return nil
            case "5": self.activeDrawTool = .ellipse; return nil
            case "c": self.clearAllStrokes(); return nil
            case "f": self.activeFadeInk.toggle(); self.startFadeTimerIfNeeded(); return nil
            default: return event
            }
        }
        // Global Escape monitor so ESC exits draw mode even when click-through is enabled and another app is focused.
        drawGlobalEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                DispatchQueue.main.async { self?.stopDraw() }
            }
        }
    }

    func startFadeTimerIfNeeded() {
        guard isDrawActive else { return }
        let hasFading = drawCanvasViews.contains(where: { $0.hasFadingStrokes })
        guard activeFadeInk || hasFading else {
            fadeTickTimer?.invalidate()
            fadeTickTimer = nil
            return
        }
        if fadeTickTimer != nil { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self, self.isDrawActive else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let duration = self.config.sanitizedFadeSeconds
            var anyFadingLeft = false
            for canvas in self.drawCanvasViews {
                if canvas.tickFade(now: now, duration: duration) {
                    anyFadingLeft = true
                }
            }
            if !anyFadingLeft && !self.activeFadeInk {
                self.fadeTickTimer?.invalidate()
                self.fadeTickTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTickTimer = timer
    }

    // MARK: - 2. Cursor Spotlight

    func toggleSpotlight() {
        guard AppFeature.presentationTools.isAvailable else { return }
        if isSpotlightActive { stopSpotlight() } else { startSpotlight() }
    }

    func startSpotlight() {
        guard !isSpotlightActive else { return }
        isSpotlightActive = true
        rebuildSpotlightWindows()
        installSpotlightMonitors()
        updateSpotlightCursor(NSEvent.mouseLocation)
    }

    func stopSpotlight() {
        guard isSpotlightActive || !spotlightWindows.isEmpty else { return }
        isSpotlightActive = false
        spotlightRippleTimer?.invalidate()
        spotlightRippleTimer = nil
        if let g = spotlightGlobalMonitor {
            NSEvent.removeMonitor(g)
            spotlightGlobalMonitor = nil
        }
        if let l = spotlightLocalMonitor {
            NSEvent.removeMonitor(l)
            spotlightLocalMonitor = nil
        }
        for win in spotlightWindows { win.orderOut(nil) }
        spotlightWindows.removeAll()
        spotlightViews.removeAll()
    }

    private func rebuildSpotlightWindows() {
        for win in spotlightWindows { win.orderOut(nil) }
        spotlightWindows.removeAll()
        spotlightViews.removeAll()

        for screen in NSScreen.screens {
            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 3)
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let view = PresentationSpotlightView(frame: NSRect(origin: .zero, size: screen.frame.size), screenFrame: screen.frame)
            view.configure(from: config)
            win.contentView = view
            win.orderFrontRegardless()
            spotlightWindows.append(win)
            spotlightViews.append(view)
        }
    }

    private func installSpotlightMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseDown, .rightMouseDown]
        spotlightGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            DispatchQueue.main.async {
                self?.handleSpotlightEvent(event)
            }
        }
        spotlightLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleSpotlightEvent(event)
            return event
        }
    }

    private func handleSpotlightEvent(_ event: NSEvent) {
        guard isSpotlightActive else { return }
        let loc = NSEvent.mouseLocation
        updateSpotlightCursor(loc)
        if config.spotlightClickRippleEnabled && (event.type == .leftMouseDown || event.type == .rightMouseDown) {
            let now = ProcessInfo.processInfo.systemUptime
            for view in spotlightViews {
                view.triggerClickRipple(globalPoint: loc, at: now)
            }
            startSpotlightRippleTimer()
        }
    }

    private func updateSpotlightCursor(_ globalPoint: NSPoint) {
        for view in spotlightViews {
            view.cursorGlobalPoint = globalPoint
        }
    }

    private func startSpotlightRippleTimer() {
        if spotlightRippleTimer != nil { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self, self.isSpotlightActive else { return }
            let now = ProcessInfo.processInfo.systemUptime
            var anyActive = false
            for view in self.spotlightViews {
                if view.tickRipples(now: now) {
                    anyActive = true
                }
            }
            if !anyActive {
                self.spotlightRippleTimer?.invalidate()
                self.spotlightRippleTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        spotlightRippleTimer = timer
    }

    // MARK: - 3. Inactive Window Focus Dim (HazeOver-style)

    func toggleFocusDim() {
        guard AppFeature.presentationTools.isAvailable else { return }
        if isFocusDimActive { stopFocusDim() } else { startFocusDim() }
    }

    func startFocusDim() {
        guard !isFocusDimActive else { return }
        isFocusDimActive = true
        rebuildFocusDimWindows()
        refreshFocusDimCutouts()
        let timer = Timer(timeInterval: 0.16, repeats: true) { [weak self] _ in
            self?.refreshFocusDimCutouts()
        }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .common)
        focusDimTimer = timer
    }

    func stopFocusDim() {
        guard isFocusDimActive || !focusDimWindows.isEmpty else { return }
        isFocusDimActive = false
        focusDimTimer?.invalidate()
        focusDimTimer = nil
        for win in focusDimWindows { win.orderOut(nil) }
        focusDimWindows.removeAll()
        focusDimViews.removeAll()
    }

    private func rebuildFocusDimWindows() {
        for win in focusDimWindows { win.orderOut(nil) }
        focusDimWindows.removeAll()
        focusDimViews.removeAll()

        for screen in NSScreen.screens {
            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) - 1)
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let view = PresentationFocusDimView(frame: NSRect(origin: .zero, size: screen.frame.size), screenFrame: screen.frame)
            view.dimOpacity = config.sanitizedFocusDimOpacity
            view.cornerRadius = config.sanitizedFocusDimCornerRadius
            win.contentView = view
            win.orderFrontRegardless()
            focusDimWindows.append(win)
            focusDimViews.append(view)
        }
    }

    private func refreshFocusDimCutouts() {
        guard isFocusDimActive, !focusDimViews.isEmpty else { return }
        guard let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 0

        let rawInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let records: [WindowFocusCutoutResolver.WindowRecord] = rawInfo.compactMap { dict in
            guard let pidNum = dict[kCGWindowOwnerPID as String] as? NSNumber,
                  let layerNum = dict[kCGWindowLayer as String] as? NSNumber,
                  let alphaNum = dict[kCGWindowAlpha as String] as? NSNumber,
                  let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict) else {
                return nil
            }
            return WindowFocusCutoutResolver.WindowRecord(
                pid: pidNum.int32Value,
                layer: layerNum.intValue,
                alpha: alphaNum.doubleValue,
                boundsTopLeft: rect
            )
        }

        for view in focusDimViews {
            let cutouts = WindowFocusCutoutResolver.cutoutRects(
                windows: records,
                frontmostPID: frontPID,
                scope: config.focusDimScope,
                screenFrameAppKit: view.screenFrame,
                primaryScreenMaxY: primaryMaxY
            )
            view.update(
                cutouts: cutouts,
                dimOpacity: config.sanitizedFocusDimOpacity,
                cornerRadius: config.sanitizedFocusDimCornerRadius
            )
        }
    }

    // MARK: - Observers & Config Refresh

    private func refreshActiveOverlays() {
        if isSpotlightActive {
            for view in spotlightViews {
                view.configure(from: config)
            }
        }
        if isFocusDimActive {
            refreshFocusDimCutouts()
        }
        if isDrawActive {
            startFadeTimerIfNeeded()
        }
    }

    private func installObservers() {
        let wsnc = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(wsnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshFocusDimCutouts()
        })
        workspaceObservers.append(wsnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshFocusDimCutouts()
        })
        workspaceObservers.append(wsnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopAll()
        })
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.isDrawActive { self.rebuildDrawWindows() }
            if self.isSpotlightActive {
                self.rebuildSpotlightWindows()
                self.updateSpotlightCursor(NSEvent.mouseLocation)
            }
            if self.isFocusDimActive {
                self.rebuildFocusDimWindows()
                self.refreshFocusDimCutouts()
            }
        }
    }

    private func persistConfig() {
        if let data = config.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.presentationToolsConfig)
        }
    }
}

// MARK: - Drawing Overlay Window & Canvas

private final class PresentationDrawOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class PresentationDrawCanvasView: NSView {
    private unowned let service: PresentationToolsService
    private(set) var strokes: [PresentationStroke] = []
    private var activeStroke: PresentationStroke?

    var hasFadingStrokes: Bool {
        strokes.contains(where: \.fadesOut) || (activeStroke?.fadesOut == true)
    }

    init(frame: NSRect, service: PresentationToolsService) {
        self.service = service
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let now = ProcessInfo.processInfo.systemUptime
        let baseWidth = service.config.sanitizedStrokeWidth
        let width = service.activeDrawTool == .highlighter ? baseWidth * 3.4 : baseWidth
        activeStroke = PresentationStroke(
            tool: service.activeDrawTool,
            color: service.activeInkColor,
            lineWidth: width,
            points: [pt],
            createdAt: now,
            fadesOut: service.activeFadeInk
        )
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard var current = activeStroke else { return }
        let pt = convert(event.locationInWindow, from: nil)
        switch current.tool {
        case .pen, .highlighter:
            if let last = current.points.last, hypot(pt.x - last.x, pt.y - last.y) < 1.5 {
                return
            }
            current.points.append(pt)
        case .arrow, .rectangle, .ellipse:
            if current.points.count <= 1 {
                current.points.append(pt)
            } else {
                current.points[1] = pt
            }
        }
        activeStroke = current
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard var finished = activeStroke else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if finished.points.count == 1 {
            finished.points.append(pt)
        }
        strokes.append(finished)
        activeStroke = nil
        if finished.fadesOut {
            service.startFadeTimerIfNeeded()
        }
        needsDisplay = true
    }

    func undoLast() {
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
        needsDisplay = true
    }

    func clear() {
        strokes.removeAll()
        activeStroke = nil
        needsDisplay = true
    }

    func tickFade(now: TimeInterval, duration: TimeInterval) -> Bool {
        let before = strokes.count
        let hadFading = strokes.contains(where: \.fadesOut)
        strokes.removeAll { $0.isExpired(at: now, fadeDuration: duration) }
        if hadFading || strokes.count != before {
            needsDisplay = true
        }
        return strokes.contains(where: \.fadesOut) || (activeStroke?.fadesOut == true)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let now = ProcessInfo.processInfo.systemUptime
        let fadeDuration = service.config.sanitizedFadeSeconds

        for stroke in strokes {
            drawStroke(stroke, in: ctx, now: now, fadeDuration: fadeDuration)
        }
        if let active = activeStroke {
            drawStroke(active, in: ctx, now: now, fadeDuration: fadeDuration)
        }
    }

    private func drawStroke(_ stroke: PresentationStroke, in ctx: CGContext, now: TimeInterval, fadeDuration: TimeInterval) {
        guard let first = stroke.points.first else { return }
        let alpha = stroke.opacity(at: now, fadeDuration: fadeDuration)
        guard alpha > 0.01 else { return }
        let c = stroke.color.rgba

        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha))
        ctx.setFillColor(CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha))
        ctx.setLineWidth(stroke.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch stroke.tool {
        case .pen, .highlighter:
            ctx.beginPath()
            ctx.move(to: first)
            if stroke.points.count == 2 {
                ctx.addLine(to: stroke.points[1])
            } else if stroke.points.count > 2 {
                for i in 1..<stroke.points.count {
                    let prev = stroke.points[i - 1]
                    let curr = stroke.points[i]
                    let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                    ctx.addQuadCurve(to: mid, control: prev)
                }
                if let last = stroke.points.last {
                    ctx.addLine(to: last)
                }
            }
            ctx.strokePath()

        case .arrow:
            guard let end = stroke.points.last else { break }
            let dx = end.x - first.x
            let dy = end.y - first.y
            let length = hypot(dx, dy)
            guard length > 2 else { break }
            let angle = atan2(dy, dx)
            let headLen = min(max(stroke.lineWidth * 3.8, 16), length * 0.45)
            let headAngle: CGFloat = .pi / 6.5
            let shaftEnd = CGPoint(
                x: end.x - cos(angle) * (headLen * 0.65),
                y: end.y - sin(angle) * (headLen * 0.65)
            )
            ctx.beginPath()
            ctx.move(to: first)
            ctx.addLine(to: shaftEnd)
            ctx.strokePath()

            let leftWing = CGPoint(x: end.x - cos(angle - headAngle) * headLen, y: end.y - sin(angle - headAngle) * headLen)
            let rightWing = CGPoint(x: end.x - cos(angle + headAngle) * headLen, y: end.y - sin(angle + headAngle) * headLen)
            ctx.beginPath()
            ctx.move(to: end)
            ctx.addLine(to: leftWing)
            ctx.addLine(to: rightWing)
            ctx.closePath()
            ctx.fillPath()

        case .rectangle:
            guard let end = stroke.points.last else { break }
            let rect = CGRect(
                x: min(first.x, end.x),
                y: min(first.y, end.y),
                width: abs(end.x - first.x),
                height: abs(end.y - first.y)
            )
            ctx.stroke(rect)

        case .ellipse:
            guard let end = stroke.points.last else { break }
            let rect = CGRect(
                x: min(first.x, end.x),
                y: min(first.y, end.y),
                width: abs(end.x - first.x),
                height: abs(end.y - first.y)
            )
            ctx.strokeEllipse(in: rect)
        }
        ctx.restoreGState()
    }
}

private struct PresentationDrawPaletteView: View {
    @ObservedObject var service: PresentationToolsService
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let strings = FeatureStrings.presentationTools(l10n.language)
        HStack(spacing: 8) {
            ForEach(PresentationDrawTool.allCases) { tool in
                Button {
                    service.activeDrawTool = tool
                } label: {
                    Image(systemName: tool.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(
                            service.activeDrawTool == tool
                                ? Color.accentColor.opacity(0.28)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(strings.toolName(tool, uiLanguage: l10n.language))
            }

            Divider().frame(height: 22)

            ForEach(PresentationInkColor.allCases) { color in
                let rgba = color.rgba
                Button {
                    service.activeInkColor = color
                } label: {
                    Circle()
                        .fill(Color(red: rgba.r, green: rgba.g, blue: rgba.b))
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: service.activeInkColor == color ? 2.2 : 0)
                        )
                        .padding(2)
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 22)

            Button {
                service.activeFadeInk.toggle()
                service.startFadeTimerIfNeeded()
            } label: {
                Image(systemName: "wand.and.rays")
                    .font(.system(size: 13))
                    .frame(width: 26, height: 26)
                    .background(service.activeFadeInk ? Color.orange.opacity(0.28) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help(strings.toolbarFadeInk)

            Button {
                service.isDrawClickThrough.toggle()
            } label: {
                Image(systemName: service.isDrawClickThrough ? "cursorarrow.motionlines" : "hand.draw")
                    .font(.system(size: 13))
                    .frame(width: 26, height: 26)
                    .background(service.isDrawClickThrough ? Color.blue.opacity(0.28) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help(strings.toolbarPassThrough)

            Button { service.undoLastStroke() } label: {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help(strings.toolbarUndo)

            Button { service.clearAllStrokes() } label: {
                Image(systemName: "trash").font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help(strings.toolbarClear)

            Button(strings.toolbarExit) {
                service.stopDraw()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Cursor Spotlight Overlay View

private final class PresentationSpotlightView: NSView {
    struct Ripple {
        let localPoint: CGPoint
        let startedAt: TimeInterval
    }

    let screenFrame: CGRect
    var cursorGlobalPoint: NSPoint = .zero {
        didSet { needsDisplay = true }
    }
    private var radius: CGFloat = 150
    private var dimOpacity: CGFloat = 0.62
    private var showRing = true
    private var ripples: [Ripple] = []

    init(frame: NSRect, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(from config: PresentationToolsConfig) {
        radius = config.sanitizedSpotlightRadius
        dimOpacity = config.sanitizedSpotlightDimOpacity
        showRing = config.spotlightRingEnabled
        needsDisplay = true
    }

    func triggerClickRipple(globalPoint: NSPoint, at now: TimeInterval) {
        guard screenFrame.contains(globalPoint) else { return }
        let local = CGPoint(x: globalPoint.x - screenFrame.origin.x, y: globalPoint.y - screenFrame.origin.y)
        ripples.append(Ripple(localPoint: local, startedAt: now))
        needsDisplay = true
    }

    func tickRipples(now: TimeInterval) -> Bool {
        let duration: TimeInterval = 0.48
        ripples.removeAll { (now - $0.startedAt) >= duration }
        needsDisplay = true
        return !ripples.isEmpty
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let localCursor = CGPoint(
            x: cursorGlobalPoint.x - screenFrame.origin.x,
            y: cursorGlobalPoint.y - screenFrame.origin.y
        )
        let cursorOnThisScreen = bounds.insetBy(dx: -radius, dy: -radius).contains(localCursor)

        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(bounds)
        if cursorOnThisScreen {
            let circleRect = CGRect(
                x: localCursor.x - radius,
                y: localCursor.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            path.addEllipse(in: circleRect)
        }
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: dimOpacity))
        ctx.fillPath(using: .evenOdd)

        if cursorOnThisScreen && showRing {
            let ringRect = CGRect(
                x: localCursor.x - radius,
                y: localCursor.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.45))
            ctx.setLineWidth(2.0)
            ctx.strokeEllipse(in: ringRect)
        }

        let now = ProcessInfo.processInfo.systemUptime
        for ripple in ripples {
            let progress = CGFloat(min(1.0, max(0.0, (now - ripple.startedAt) / 0.48)))
            let r = 14 + progress * 44
            let alpha = (1.0 - progress) * 0.85
            let rect = CGRect(x: ripple.localPoint.x - r, y: ripple.localPoint.y - r, width: r * 2, height: r * 2)
            ctx.setStrokeColor(CGColor(red: 1.0, green: 0.84, blue: 0.16, alpha: alpha))
            ctx.setLineWidth(2.5)
            ctx.strokeEllipse(in: rect)
        }
        ctx.restoreGState()
    }
}

// MARK: - Window Focus Dim Overlay View

private final class PresentationFocusDimView: NSView {
    let screenFrame: CGRect
    var dimOpacity: CGFloat = 0.42
    var cornerRadius: CGFloat = 12
    private var cutouts: [CGRect] = []

    init(frame: NSRect, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(cutouts newCutouts: [CGRect], dimOpacity: CGFloat, cornerRadius: CGFloat) {
        let changed = self.cutouts != newCutouts
            || abs(self.dimOpacity - dimOpacity) > 0.005
            || abs(self.cornerRadius - cornerRadius) > 0.1
        guard changed else { return }
        self.cutouts = newCutouts
        self.dimOpacity = dimOpacity
        self.cornerRadius = cornerRadius
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        ctx.saveGState()
        // Fill full backdrop first, then punch union holes with `.clear` blend mode so
        // overlapping windows of the active app never re-darken each other.
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: dimOpacity))
        ctx.fill(bounds)
        ctx.setBlendMode(.clear)
        for rect in cutouts {
            let r = min(cornerRadius, rect.width * 0.25, rect.height * 0.25)
            let cutoutPath = CGMutablePath()
            if r > 0.5 {
                cutoutPath.addRoundedRect(in: rect, cornerWidth: r, cornerHeight: r)
            } else {
                cutoutPath.addRect(rect)
            }
            ctx.addPath(cutoutPath)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }
}
