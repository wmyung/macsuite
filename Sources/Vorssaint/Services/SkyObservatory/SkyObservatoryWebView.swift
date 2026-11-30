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

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "skyReady" else { return }
        let dict = message.body as? [String: Any]
        let ok = (dict?["ready"] as? Bool) ?? true
        onReady?(ok)
    }
}

/// Strictly blocks any navigation outside `macsuite-sky://observatory/...`.
final class SkyObservatoryNavigationDelegate: NSObject, WKNavigationDelegate {
    var onFinishNavigation: (() -> Void)?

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
    private var pendingConfigureJS: String?
    private var pendingPaused: Bool?
    private var hasFinishedNavigation = false

    init?(frame: NSRect,
          surface: SkyObservatorySurface,
          config: SkyObservatoryConfig,
          language: AppLanguage,
          allowsInteraction: Bool,
          onReady: ((Bool) -> Void)? = nil) {
        guard let rootDir = SkyObservatoryWebHost.bundledObservatoryDirectory() else {
            return nil
        }

        let schemeHandler = SkyObservatorySchemeHandler(rootDirectory: rootDir)
        let scriptProxy = SkyObservatoryScriptProxy()
        let navDelegate = SkyObservatoryNavigationDelegate()

        let userContent = WKUserContentController()
        userContent.add(scriptProxy, name: "skyReady")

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

        self.webView = webView
        self.schemeHandler = schemeHandler
        self.scriptProxy = scriptProxy
        self.navDelegate = navDelegate

        let initialMode: SkyObservatoryViewMode
        let showHUD: Bool
        let isSnapshot: Bool
        switch surface {
        case .wallpaper:
            initialMode = config.wallpaperMode
            showHUD = config.wallpaperShowHUD
            isSnapshot = false
        case .screenSaver:
            initialMode = config.screenSaverMode
            showHUD = config.screenSaverShowHUD
            isSnapshot = false
        case .preview(let m):
            initialMode = m
            showHUD = false
            isSnapshot = false
        case .snapshot(let m):
            initialMode = m.snapshotMode
            showHUD = false
            isSnapshot = true
        }

        self.pendingConfigureJS = config.javascriptConfigureCall(for: surface, language: language)
        navDelegate.onFinishNavigation = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasFinishedNavigation = true
                self.flushPendingStateToPage()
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

        let entryURL = SkyObservatoryAssetResolver.entryURL(
            mode: initialMode,
            language: language,
            showHUD: showHUD,
            interactive: allowsInteraction,
            snapshot: isSnapshot
        )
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

    func teardown() {
        scriptProxy.onReady = nil
        navDelegate.onFinishNavigation = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "skyReady")
        webView.removeFromSuperview()
    }
}

/// Interactive embedded live 3D Sky Observatory preview used inside Settings.
/// Tears down its WKWebView automatically when Settings closes (0 MB RAM at rest).
struct SkyObservatoryPreviewView: NSViewRepresentable {
    let config: SkyObservatoryConfig
    let mode: SkyObservatoryViewMode
    let language: AppLanguage

    final class Coordinator {
        var host: SkyObservatoryWebHost?
        var lastMode: SkyObservatoryViewMode?
        var lastConfig: SkyObservatoryConfig?
        var lastLanguage: AppLanguage?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 260))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0).cgColor

        if let host = SkyObservatoryWebHost(
            frame: container.bounds,
            surface: .preview(mode),
            config: config,
            language: language,
            allowsInteraction: true
        ) {
            container.addSubview(host.webView)
            context.coordinator.host = host
            context.coordinator.lastMode = mode
            context.coordinator.lastConfig = config
            context.coordinator.lastLanguage = language
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let host = context.coordinator.host else { return }
        if context.coordinator.lastMode != mode
            || context.coordinator.lastConfig != config
            || context.coordinator.lastLanguage != language {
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
