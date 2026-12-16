// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
import QuartzCore

/// Enforces the strict NASA/ESA HTTPS host allowlist on redirects AND caps streamed
/// response bytes in real time (`maxDownloadBytes`) so oversized responses are aborted immediately.
private final class NASABoundedDownloadDelegate: NSObject, URLSessionDataDelegate {
    struct PendingDownload {
        let photo: SkyObservatoryNASAPhoto
        var buffer: Data
        let completion: (Data?, URLResponse?, Error?) -> Void
    }

    private let lock = NSLock()
    private var downloads: [Int: PendingDownload] = [:]

    func register(task: URLSessionDataTask,
                  photo: SkyObservatoryNASAPhoto,
                  completion: @escaping (Data?, URLResponse?, Error?) -> Void) {
        lock.lock()
        downloads[task.taskIdentifier] = PendingDownload(photo: photo, buffer: Data(), completion: completion)
        lock.unlock()
    }

    func cancelAndRemove(task: URLSessionDataTask) {
        lock.lock()
        downloads.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        task.cancel()
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if SkyObservatoryNASACatalog.isAllowedImageURL(request.url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse {
            guard (200...299).contains(http.statusCode),
                  SkyObservatoryNASACatalog.isAllowedImageURL(http.url),
                  http.expectedContentLength <= SkyObservatoryNASACatalog.maxDownloadBytes else {
                completionHandler(.cancel)
                return
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard var entry = downloads[dataTask.taskIdentifier] else {
            lock.unlock()
            dataTask.cancel()
            return
        }
        if Int64(entry.buffer.count + data.count) > SkyObservatoryNASACatalog.maxDownloadBytes {
            downloads[dataTask.taskIdentifier]?.buffer.removeAll(keepingCapacity: false)
            lock.unlock()
            dataTask.cancel()
            return
        }
        entry.buffer.append(data)
        downloads[dataTask.taskIdentifier] = entry
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let entry = downloads.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let entry else { return }
        entry.completion(error == nil ? entry.buffer : nil, task.response, error)
    }
}

/// Manages curated NASA / JWST / Hubble astronomy photographs, bounded local disk caching,
/// streamed size-capped HTTPS downloads, and honest offline fallback imagery.
final class SkyObservatoryNASAGalleryStore {
    static let shared = SkyObservatoryNASAGalleryStore()

    private(set) var photos: [SkyObservatoryNASAPhoto] = []
    private let downloadDelegate = NASABoundedDownloadDelegate()
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 35
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = ["User-Agent": "MacSuite/1.6.2 (NASA Astronomy Gallery)"]
        return URLSession(configuration: cfg, delegate: downloadDelegate, delegateQueue: nil)
    }()

    private let memoryCache = NSCache<NSString, NSImage>()
    private var inFlightTasks: [String: URLSessionDataTask] = [:]
    private var inFlightCompletions: [String: [(NSImage?, SkyObservatoryNASAPhoto) -> Void]] = [:]
    private let lock = NSLock()

    private init() {
        memoryCache.countLimit = 4
        loadBundledCatalog()
    }

    func loadBundledCatalog() {
        guard let root = SkyObservatoryWebHost.bundledObservatoryDirectory() else { return }
        let catalogURL = root.appendingPathComponent("data/nasa-gallery.json")
        photos = SkyObservatoryNASACatalog.loadCatalog(from: catalogURL)
    }

    func photo(withID id: String?) -> SkyObservatoryNASAPhoto? {
        guard let id, !id.isEmpty else { return nil }
        return photos.first(where: { $0.id == id })
    }

    func pickRandom(excludingID: String?) -> SkyObservatoryNASAPhoto? {
        if photos.isEmpty { loadBundledCatalog() }
        return SkyObservatoryNASACatalog.pickRandomPhoto(from: photos, excludingID: excludingID)
    }

    func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    func cancelAllDownloads() {
        lock.lock()
        let tasks = Array(inFlightTasks.values)
        let pendingByID = inFlightCompletions
        inFlightTasks.removeAll()
        inFlightCompletions.removeAll()
        lock.unlock()
        tasks.forEach { downloadDelegate.cancelAndRemove(task: $0) }
        for (id, callbacks) in pendingByID {
            let fallbackPhoto = photo(withID: id) ?? SkyObservatoryNASAPhoto(
                id: id, catalogId: id, titleKo: "", titleEn: "", subtitleKo: "", subtitleEn: "",
                credit: "NASA", distanceLy: nil, imageURL: "", sourceURL: ""
            )
            DispatchQueue.main.async {
                callbacks.forEach { $0(nil, fallbackPhoto) }
            }
        }
    }

    /// Loads the high-resolution image for `photo` from memory cache, bounded disk cache,
    /// or official NASA/ESA HTTPS origin. Coalesces concurrent requests for the same photo ID
    /// so no caller ever loses its completion callback.
    func fetchImage(for photo: SkyObservatoryNASAPhoto,
                    completion: @escaping (NSImage?, SkyObservatoryNASAPhoto) -> Void) {
        if let cached = memoryCache.object(forKey: photo.id as NSString) {
            DispatchQueue.main.async { completion(cached, photo) }
            return
        }

        if let diskURL = cacheFileURL(for: photo.id),
           let diskImage = loadValidatedImage(at: diskURL) {
            touchModifiedDate(at: diskURL)
            memoryCache.setObject(diskImage, forKey: photo.id as NSString)
            DispatchQueue.main.async { completion(diskImage, photo) }
            return
        }

        guard let remoteURL = photo.validatedImageURL else {
            let fallback = offlineFallbackPhotoAndImage()
            DispatchQueue.main.async { completion(fallback?.image, fallback?.photo ?? photo) }
            return
        }

        lock.lock()
        if inFlightTasks[photo.id] != nil {
            inFlightCompletions[photo.id, default: []].append(completion)
            lock.unlock()
            return
        }
        inFlightCompletions[photo.id] = [completion]
        let task = session.dataTask(with: remoteURL)
        inFlightTasks[photo.id] = task
        lock.unlock()

        downloadDelegate.register(task: task, photo: photo) { [weak self] data, response, error in
            guard let self else { return }
            self.lock.lock()
            guard self.inFlightTasks[photo.id] === task else {
                self.lock.unlock()
                return
            }
            let callbacks = self.inFlightCompletions.removeValue(forKey: photo.id) ?? []
            self.inFlightTasks.removeValue(forKey: photo.id)
            self.lock.unlock()

            let resolved: (NSImage?, SkyObservatoryNASAPhoto)
            if error == nil,
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               SkyObservatoryNASACatalog.isAllowedImageURL(http.url ?? remoteURL),
               let data,
               !data.isEmpty,
               Int64(data.count) <= SkyObservatoryNASACatalog.maxDownloadBytes,
               let image = NSImage(data: data),
               image.size.width >= 64,
               image.size.height >= 64 {
                self.saveToDiskCache(data: data, id: photo.id)
                self.memoryCache.setObject(image, forKey: photo.id as NSString)
                resolved = (image, photo)
            } else if let cachedFallback = self.anyCachedPhotoAndImage(excludingID: photo.id) {
                resolved = (cachedFallback.image, cachedFallback.photo)
            } else if let bundled = self.offlineFallbackPhotoAndImage() {
                resolved = (bundled.image, bundled.photo)
            } else {
                resolved = (nil, photo)
            }

            DispatchQueue.main.async {
                callbacks.forEach { $0(resolved.0, resolved.1) }
            }
        }
        task.resume()
    }

    func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Bounded Disk Cache (150 MB LRU)

    private func cacheDirectory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return caches
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("SkyObservatoryNASA", isDirectory: true)
    }

    private func sanitizedFileKey(for id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(cleaned.prefix(64))
    }

    private func cacheFileURL(for id: String) -> URL? {
        cacheDirectory()?.appendingPathComponent("\(sanitizedFileKey(for: id)).img")
    }

    private func loadValidatedImage(at url: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: url),
              let image = NSImage(data: data),
              image.size.width >= 64,
              image.size.height >= 64 else {
            return nil
        }
        return image
    }

    private func touchModifiedDate(at url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func saveToDiskCache(data: Data, id: String) {
        guard let folder = cacheDirectory(),
              let fileURL = cacheFileURL(for: id) else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            enforceDiskCacheLimit(in: folder, protecting: [fileURL])
        } catch {
            // Non-fatal: image stays available in memory cache.
        }
    }

    private func enforceDiskCacheLimit(in folder: URL, protecting protected: Set<URL>) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else {
            return
        }
        let entries: [SkyObservatoryNASACatalog.CachedFileInfo] = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return SkyObservatoryNASACatalog.CachedFileInfo(
                url: url,
                bytes: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate ?? .distantPast
            )
        }
        let toEvict = SkyObservatoryNASACatalog.evictionURLs(
            files: entries,
            maxBytes: SkyObservatoryNASACatalog.maxDiskCacheBytes,
            keepingProtectedURLs: protected
        )
        for url in toEvict {
            try? fm.removeItem(at: url)
        }
    }

    private func anyCachedPhotoAndImage(excludingID: String?) -> (photo: SkyObservatoryNASAPhoto, image: NSImage)? {
        let candidates = photos.shuffled()
        for item in candidates where item.id != excludingID {
            if let url = cacheFileURL(for: item.id), let img = loadValidatedImage(at: url) {
                return (item, img)
            }
        }
        return nil
    }

    private func offlineFallbackPhotoAndImage() -> (photo: SkyObservatoryNASAPhoto, image: NSImage)? {
        guard let root = SkyObservatoryWebHost.bundledObservatoryDirectory() else { return nil }
        let fallbacks: [(rel: String, photo: SkyObservatoryNASAPhoto)] = [
            (
                "tex/milkyway.jpg",
                SkyObservatoryNASAPhoto(
                    id: "offline_milkyway",
                    catalogId: "GAIA",
                    titleKo: "우리 은하 (은하수 전천 지도)",
                    titleEn: "Milky Way All-Sky Map",
                    subtitleKo: "오프라인 기본 우주 배경 · ESA/Gaia/DPAC · NASA SVS",
                    subtitleEn: "Offline space backdrop · ESA/Gaia/DPAC · NASA SVS",
                    credit: "ESA/Gaia · NASA SVS",
                    distanceLy: nil,
                    imageURL: "",
                    sourceURL: ""
                )
            ),
            (
                "tex/earth.jpg",
                SkyObservatoryNASAPhoto(
                    id: "offline_bluemarble",
                    catalogId: "EARTH",
                    titleKo: "블루 마블 지구",
                    titleEn: "NASA Blue Marble Earth",
                    subtitleKo: "오프라인 기본 지구 이미지 · NASA Visible Earth",
                    subtitleEn: "Offline Earth backdrop · NASA Visible Earth",
                    credit: "NASA Visible Earth",
                    distanceLy: nil,
                    imageURL: "",
                    sourceURL: ""
                )
            ),
        ]
        for entry in fallbacks {
            let url = root.appendingPathComponent(entry.rel)
            if let img = loadValidatedImage(at: url) {
                return (entry.photo, img)
            }
        }
        return nil
    }
}

/// Native GPU-composited AppKit surface displaying random NASA / JWST / Hubble photographs
/// with silky crossfade, optional Ken Burns slow zoom, photo caption, and optional clock HUD.
/// Uses ~20–30 MB RAM with zero WKWebView process overhead.
final class SkyNASAPhotoCanvasView: NSView {
    private let imageLayer = CALayer()
    private let scrimLayer = CAGradientLayer()
    private let hudContainer = NSVisualEffectView()
    private let clockLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    private var showHUD = false
    private var showCaption = true
    private var kenBurnsEnabled = true
    private var isPausedState = false
    private var currentPhoto: SkyObservatoryNASAPhoto?
    private var language: AppLanguage = .ko
    private var clockTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    deinit {
        clockTimer?.invalidate()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedRed: 0.008, green: 0.016, blue: 0.039, alpha: 1.0).cgColor
        layer?.masksToBounds = true

        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.frame = bounds
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(imageLayer)

        scrimLayer.colors = [
            NSColor.black.withAlphaComponent(0.52).cgColor,
            NSColor.black.withAlphaComponent(0.18).cgColor,
            NSColor.clear.cgColor,
        ]
        scrimLayer.locations = [0.0, 0.35, 1.0]
        scrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrimLayer.endPoint = CGPoint(x: 0.5, y: 0.42)
        scrimLayer.frame = bounds
        scrimLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(scrimLayer)

        hudContainer.material = .hudWindow
        hudContainer.blendingMode = .withinWindow
        hudContainer.state = .active
        hudContainer.wantsLayer = true
        hudContainer.layer?.cornerRadius = 16
        hudContainer.layer?.masksToBounds = true
        hudContainer.layer?.borderWidth = 1
        hudContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        hudContainer.translatesAutoresizingMaskIntoConstraints = false

        clockLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 44, weight: .light)
        clockLabel.textColor = NSColor.white.withAlphaComponent(0.96)

        dateLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        dateLabel.textColor = NSColor(calibratedRed: 0.82, green: 0.88, blue: 1.0, alpha: 0.86)

        badgeLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        badgeLabel.textColor = NSColor(calibratedRed: 0.72, green: 0.90, blue: 1.0, alpha: 0.94)
        badgeLabel.lineBreakMode = .byTruncatingTail

        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.96)
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        detailLabel.textColor = NSColor(calibratedRed: 0.80, green: 0.88, blue: 1.0, alpha: 0.86)
        detailLabel.maximumNumberOfLines = 2
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.preferredMaxLayoutWidth = 500

        let stack = NSStackView(views: [clockLabel, dateLabel, badgeLabel, titleLabel, detailLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(stack)
        addSubview(hudContainer)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: hudContainer.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: hudContainer.bottomAnchor, constant: -14),

            hudContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            hudContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),
            hudContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 540),
        ])
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        scrimLayer.frame = bounds
        CATransaction.commit()
    }

    func configure(showHUD: Bool, showCaption: Bool, kenBurns: Bool, language: AppLanguage) {
        self.showHUD = showHUD
        self.showCaption = showCaption
        self.kenBurnsEnabled = kenBurns
        self.language = language
        updateOverlayText()
        updateKenBurnsAnimation()
        syncClockTimer()
    }

    func display(image: NSImage, photo: SkyObservatoryNASAPhoto, animated: Bool = true) {
        currentPhoto = photo
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)

        if animated {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.85
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            imageLayer.add(fade, forKey: "skyNASACrossfade")
        }
        imageLayer.contents = cgImage ?? image
        updateOverlayText()
        updateKenBurnsAnimation(restart: true)
    }

    func setPaused(_ paused: Bool) {
        isPausedState = paused
        if paused {
            imageLayer.removeAnimation(forKey: "skyNASAKenBurns")
            clockTimer?.invalidate()
            clockTimer = nil
        } else {
            updateKenBurnsAnimation()
            syncClockTimer()
        }
    }

    func teardown() {
        clockTimer?.invalidate()
        clockTimer = nil
        imageLayer.removeAllAnimations()
        imageLayer.contents = nil
    }

    private func updateKenBurnsAnimation(restart: Bool = false) {
        guard kenBurnsEnabled, !isPausedState, imageLayer.contents != nil else {
            imageLayer.removeAnimation(forKey: "skyNASAKenBurns")
            imageLayer.transform = CATransform3DIdentity
            return
        }
        if !restart, imageLayer.animation(forKey: "skyNASAKenBurns") != nil {
            return
        }
        imageLayer.removeAnimation(forKey: "skyNASAKenBurns")
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 1.0
        anim.toValue = 1.065
        anim.duration = 48.0
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        imageLayer.add(anim, forKey: "skyNASAKenBurns")
    }

    private func syncClockTimer() {
        clockTimer?.invalidate()
        clockTimer = nil
        guard showHUD, !isPausedState else { return }
        updateClockText()
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            self?.updateClockText()
        }
        timer.tolerance = 3.0
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func updateClockText() {
        let now = Date()
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "en_US_POSIX")
        timeFmt.dateFormat = "HH:mm"
        clockLabel.stringValue = timeFmt.string(from: now)

        let dateFmt = DateFormatter()
        dateFmt.locale = language == .ko ? Locale(identifier: "ko_KR") : Locale(identifier: "en_US")
        dateFmt.dateFormat = language == .ko ? "yyyy년 M월 d일 E" : "EEE, MMM d, yyyy"
        dateLabel.stringValue = dateFmt.string(from: now)
    }

    private func updateOverlayText() {
        clockLabel.isHidden = !showHUD
        dateLabel.isHidden = !showHUD
        if showHUD { updateClockText() }

        let hasCaption = showCaption && currentPhoto != nil
        badgeLabel.isHidden = !hasCaption
        titleLabel.isHidden = !hasCaption
        detailLabel.isHidden = !hasCaption

        if let photo = currentPhoto, hasCaption {
            var badgeParts: [String] = []
            if !photo.catalogId.isEmpty { badgeParts.append("✦ \(photo.catalogId)") }
            if !photo.credit.isEmpty { badgeParts.append(photo.credit) }
            if let dist = SkyObservatoryNASACatalog.formattedDistance(photo.distanceLy, language: language) {
                badgeParts.append(dist)
            }
            badgeLabel.stringValue = badgeParts.joined(separator: " · ")
            badgeLabel.isHidden = badgeParts.isEmpty

            let primaryTitle = photo.displayTitle(language: language)
            let enTitle = photo.titleEn.trimmingCharacters(in: .whitespacesAndNewlines)
            if language == .ko && !enTitle.isEmpty && enTitle != primaryTitle {
                titleLabel.stringValue = "\(primaryTitle) · \(enTitle)"
            } else {
                titleLabel.stringValue = primaryTitle
            }

            let sub = photo.displaySubtitle(language: language)
            if !sub.isEmpty && sub != primaryTitle {
                detailLabel.stringValue = sub
                detailLabel.isHidden = false
            } else {
                detailLabel.stringValue = ""
                detailLabel.isHidden = true
            }
        }

        let showAnyOverlay = showHUD || hasCaption
        hudContainer.isHidden = !showAnyOverlay
        scrimLayer.isHidden = !showAnyOverlay
    }
}
