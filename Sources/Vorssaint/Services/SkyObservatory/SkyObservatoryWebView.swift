// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import WebKit

/// Offline custom URL scheme handler serving bundled Sky Observatory assets
/// strictly from `Bundle.main.resourceURL/SkyObservatory`.
final class SkyObservatorySchemeHandler: NSObject, WKURLSchemeHandler {
    private let rootDirectory: URL
    private var stoppedTasks = Set<ObjectIdentifier>()

    init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        stoppedTasks.remove(taskID)

        guard let requestURL = urlSchemeTask.request.url,
              let asset = SkyObservatoryAssetResolver.resolve(
                  requestURL: requestURL,
                  rootDirectory: rootDirectory
              ),
              let data = try? Data(contentsOf: asset.fileURL) else {
            guard !stoppedTasks.contains(taskID) else { return }
            let error = NSError(
                domain: NSURLErrorDomain,
                code: NSURLErrorFileDoesNotExist,
                userInfo: [NSLocalizedDescriptionKey: "Sky Observatory offline resource unavailable"]
            )
            urlSchemeTask.didFailWithError(error)
            return
        }

        guard !stoppedTasks.contains(taskID) else { return }
        let headers: [String: String] = [
            "Content-Type": asset.mimeType,
            "Content-Length": "\(data.count)",
            "Cache-Control": "no-store",
            "Access-Control-Allow-Origin": "\(SkyObservatoryAssetResolver.urlScheme)://\(SkyObservatoryAssetResolver.urlHost)",
            "Cross-Origin-Resource-Policy": "same-origin",
        ]
        let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) ?? URLResponse(
            url: requestURL,
            mimeType: asset.mimeType,
            expectedContentLength: data.count,
            textEncodingName: asset.mimeType.contains("utf-8") ? "utf-8" : nil
        )
        urlSchemeTask.didReceive(response)
        if !stoppedTasks.contains(taskID) {
            urlSchemeTask.didReceive(data)
        }
        if !stoppedTasks.contains(taskID) {
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        stoppedTasks.insert(ObjectIdentifier(urlSchemeTask))
    }
}

/// Weak proxy to prevent `WKUserContentController` from retaining the web view owner.
final class SkyObservatoryScriptProxy: NSObject, WKScriptMessageHandler {
    var onReady: ((Bool) -> Void)?
    var onCameraChange: ((SkyObservatoryCameraUpdate) -> Void)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "skyReady" {
            let dict = message.body as? [String: Any]
            let ok = (dict?["ready"] as? Bool) ?? true
            onReady?(ok)
            return
        }
        if message.name == "skyCamera", let dict = message.body as? [String: Any] {
            guard let modeRaw = dict["mode"] as? String,
                  let mode = SkyObservatoryViewMode(rawValue: modeRaw),
                  mode.isThreeDMode else {
                return
            }
            let number: (String) -> Double? = { key in
                if let n = dict[key] as? NSNumber {
                    let v = n.doubleValue
                    return v.isFinite ? v : nil
                }
                return nil
            }
            let update = SkyObservatoryCameraUpdate(
                mode: mode,
                azimuth: number("azimuth"),
                altitude: number("altitude"),
                fov: number("fov"),
                distance: number("distance"),
                theta: number("theta"),
                phi: number("phi")
            )
            onCameraChange?(update)
        }
    }
}

/// Strictly blocks any navigation outside `macsuite-sky://observatory/...`
/// and auto-reloads if WebKit terminates the WebContent process under memory pressure.
final class SkyObservatoryNavigationDelegate: NSObject, WKNavigationDelegate {
    var onFinishNavigation: (() -> Void)?
    var onContentProcessTerminated: (() -> Void)?

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if SkyObservatoryAssetResolver.isAllowedNavigationURL(navigationAction.request.url) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onFinishNavigation?()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onContentProcessTerminated?()
    }
}

/// Non-interactive WKWebView subclass for desktop wallpaper & screen saver surfaces.
final class SkyObservatoryCanvasWebView: WKWebView {
    var allowsUserInteraction: Bool = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        allowsUserInteraction ? super.hitTest(point) : nil
    }

    override var acceptsFirstResponder: Bool {
        allowsUserInteraction
    }
}

/// Encapsulates a live WKWebView instance + delegates so teardown breaks every reference cleanly.
final class SkyObservatoryWebHost {
    let webView: SkyObservatoryCanvasWebView
    private let schemeHandler: SkyObservatorySchemeHandler
    private let scriptProxy: SkyObservatoryScriptProxy
    private let navDelegate: SkyObservatoryNavigationDelegate
    private let initialEntryURL: URL
    private var pendingConfigureJS: String?
    private var pendingPaused: Bool?
    private var hasFinishedNavigation = false

    init?(frame: NSRect,
          surface: SkyObservatorySurface,
          config: SkyObservatoryConfig,
          language: AppLanguage,
          allowsInteraction: Bool,
          onReady: ((Bool) -> Void)? = nil,
          onCameraChange: ((SkyObservatoryCameraUpdate) -> Void)? = nil) {
        guard let rootDir = SkyObservatoryWebHost.bundledObservatoryDirectory() else {
            return nil
        }

        let schemeHandler = SkyObservatorySchemeHandler(rootDirectory: rootDir)
        let scriptProxy = SkyObservatoryScriptProxy()
        let navDelegate = SkyObservatoryNavigationDelegate()

        let userContent = WKUserContentController()
        userContent.add(scriptProxy, name: "skyReady")
        userContent.add(scriptProxy, name: "skyCamera")

        let webConfig = WKWebViewConfiguration()
        webConfig.websiteDataStore = .nonPersistent()
        webConfig.userContentController = userContent
        webConfig.suppressesIncrementalRendering = true
        webConfig.setURLSchemeHandler(schemeHandler, forURLScheme: SkyObservatoryAssetResolver.urlScheme)

        let webView = SkyObservatoryCanvasWebView(frame: frame, configuration: webConfig)
        webView.allowsUserInteraction = allowsInteraction
        webView.navigationDelegate = navDelegate
        webView.setValue(false, forKey: "drawsBackground")
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0).cgColor
        webView.autoresizingMask = [.width, .height]

        let initialMode: SkyObservatoryViewMode
        let showHUD: Bool
        let isSnapshot: Bool
        switch surface {
        case .wallpaper:
            initialMode = config.wallpaperMode.isThreeDMode ? config.wallpaperMode : .earth
            showHUD = config.wallpaperShowHUD
            isSnapshot = false
        case .screenSaver:
            initialMode = config.screenSaverMode.isThreeDMode ? config.screenSaverMode : .earth
            showHUD = config.screenSaverShowHUD
            isSnapshot = false
        case .preview(let m):
            initialMode = m.isThreeDMode ? m : .earth
            showHUD = false
            isSnapshot = false
        case .snapshot(let m):
            let concrete = m.snapshotMode
            initialMode = concrete.isThreeDMode ? concrete : .earth
            showHUD = false
            isSnapshot = true
        }

        let entryURL = SkyObservatoryAssetResolver.entryURL(
            mode: initialMode,
            language: language,
            showHUD: showHUD,
            interactive: allowsInteraction,
            snapshot: isSnapshot
        )

        self.webView = webView
        self.schemeHandler = schemeHandler
        self.scriptProxy = scriptProxy
        self.navDelegate = navDelegate
        self.initialEntryURL = entryURL
        self.pendingConfigureJS = config.javascriptConfigureCall(for: surface, language: language)

        navDelegate.onFinishNavigation = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasFinishedNavigation = true
                self.flushPendingStateToPage()
            }
        }
        navDelegate.onContentProcessTerminated = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasFinishedNavigation = false
                self.webView.load(URLRequest(url: self.initialEntryURL))
            }
        }
        scriptProxy.onReady = { [weak self] ok in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if ok {
                    self.hasFinishedNavigation = true
                    self.flushPendingStateToPage(forceRender: true)
                }
                onReady?(ok)
            }
        }
        scriptProxy.onCameraChange = { update in
            DispatchQueue.main.async {
                onCameraChange?(update)
            }
        }

        webView.load(URLRequest(url: entryURL))
    }

    private func flushPendingStateToPage(forceRender: Bool = false) {
        if let js = pendingConfigureJS {
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
        if let paused = pendingPaused {
            let flag = paused ? "true" : "false"
            webView.evaluateJavaScript("window.MACSUITE_SKY && window.MACSUITE_SKY.setPaused(\(flag));", completionHandler: nil)
        }
        if forceRender {
            webView.evaluateJavaScript("window.MACSUITE_SKY && window.MACSUITE_SKY.renderNow();", completionHandler: nil)
        }
    }

    static func bundledObservatoryDirectory() -> URL? {
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent("SkyObservatory", isDirectory: true)
            if FileManager.default.fileExists(atPath: bundled.appendingPathComponent("observatory.html").path) {
                return bundled
            }
        }
        let cwdFallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Resources/SkyObservatory", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdFallback.appendingPathComponent("observatory.html").path) {
            return cwdFallback
        }
        return nil
    }

    func apply(config: SkyObservatoryConfig, surface: SkyObservatorySurface, language: AppLanguage) {
        guard let js = config.javascriptConfigureCall(for: surface, language: language) else { return }
        pendingConfigureJS = js
        if hasFinishedNavigation {
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    func setPaused(_ paused: Bool) {
        pendingPaused = paused
        guard hasFinishedNavigation else { return }
        let flag = paused ? "true" : "false"
        webView.evaluateJavaScript("window.MACSUITE_SKY && window.MACSUITE_SKY.setPaused(\(flag));", completionHandler: nil)
    }

    func zoomBy(_ factor: Double) {
        guard hasFinishedNavigation, factor.isFinite else { return }
        let formatted = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), factor)
        webView.evaluateJavaScript("window.MACSUITE_SKY && window.MACSUITE_SKY.zoomBy(\(formatted));", completionHandler: nil)
    }

    func resetCamera(for mode: SkyObservatoryViewMode) {
        guard hasFinishedNavigation, mode.isThreeDMode else { return }
        webView.evaluateJavaScript("window.MACSUITE_SKY && window.MACSUITE_SKY.resetCamera('\(mode.rawValue)');", completionHandler: nil)
    }

    func teardown() {
        scriptProxy.onReady = nil
        scriptProxy.onCameraChange = nil
        navDelegate.onFinishNavigation = nil
        navDelegate.onContentProcessTerminated = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "skyReady")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "skyCamera")
        webView.removeFromSuperview()
    }
}

/// Bridge controller allowing SwiftUI zoom/reset buttons to drive the embedded 3D Preview cleanly.
final class SkyObservatoryPreviewBridge: ObservableObject {
    weak var host: SkyObservatoryWebHost?

    func zoomIn() {
        host?.zoomBy(0.84)
    }

    func zoomOut() {
        host?.zoomBy(1.18)
    }

    func resetCamera(for mode: SkyObservatoryViewMode) {
        host?.resetCamera(for: mode)
    }
}

/// Interactive embedded live 3D Sky Observatory preview used inside Settings.
/// Persists user drag/zoom edits directly to `SkyObservatoryService` and tears down
/// its WKWebView automatically when Settings closes (0 MB RAM at rest).
struct SkyObservatoryPreviewView: NSViewRepresentable {
    let config: SkyObservatoryConfig
    let mode: SkyObservatoryViewMode
    let language: AppLanguage
    let bridge: SkyObservatoryPreviewBridge
    let onCameraChange: (SkyObservatoryCameraUpdate) -> Void

    final class Coordinator {
        var host: SkyObservatoryWebHost?
        var lastMode: SkyObservatoryViewMode?
        var lastConfig: SkyObservatoryConfig?
        var lastLanguage: AppLanguage?
        var lastEmittedCameraConfig: SkyObservatoryConfig?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 270))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0).cgColor

        let coordinator = context.coordinator
        if let host = SkyObservatoryWebHost(
            frame: container.bounds,
            surface: .preview(mode),
            config: config,
            language: language,
            allowsInteraction: true,
            onCameraChange: { update in
                let baseline = coordinator.lastConfig ?? config
                let expected = baseline.applyingCameraUpdate(update)
                if expected != baseline {
                    coordinator.lastEmittedCameraConfig = expected
                }
                onCameraChange(update)
            }
        ) {
            container.addSubview(host.webView)
            coordinator.host = host
            coordinator.lastMode = mode
            coordinator.lastConfig = config
            coordinator.lastLanguage = language
            bridge.host = host
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let host = context.coordinator.host else { return }
        bridge.host = host

        // Skip echoing back a camera-only config update that just came from the user's own drag/zoom.
        if context.coordinator.lastMode == mode,
           context.coordinator.lastLanguage == language,
           let echoed = context.coordinator.lastEmittedCameraConfig,
           echoed == config {
            context.coordinator.lastConfig = config
            context.coordinator.lastEmittedCameraConfig = nil
            return
        }

        if context.coordinator.lastMode != mode
            || context.coordinator.lastConfig != config
            || context.coordinator.lastLanguage != language {
            context.coordinator.lastEmittedCameraConfig = nil
            host.apply(config: config, surface: .preview(mode), language: language)
            context.coordinator.lastMode = mode
            context.coordinator.lastConfig = config
            context.coordinator.lastLanguage = language
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.host?.teardown()
        coordinator.host = nil
    }
}
