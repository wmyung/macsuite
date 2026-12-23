// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum SkyObservatoryTests {
    static func run(_ suite: TestSuite) {
        // MARK: Configuration sanitization & JSON bridge

        var dirty = SkyObservatoryConfig()
        dirty.location = SkyObservatoryLocation.custom(name: "  ", latitude: 140.0, longitude: -220.0)
        dirty.azimuth = -45.0
        dirty.altitude = 999.0
        dirty.fov = 5.0
        dirty.cycleIntervalSeconds = 2
        dirty.screenSaverIdleSeconds = 777
        let clean = dirty.sanitized()
        suite.expect(clean.location.latitude == 90.0 && clean.location.longitude == -180.0,
                     "custom observatory coordinates clamp to valid latitude/longitude ranges")
        suite.expect(abs(clean.azimuth - 315.0) < 0.001,
                     "azimuth normalizes into [0, 360)")
        suite.expect(clean.altitude == 85.0 && clean.fov == 22.0,
                     "altitude and FOV clamp to safe optical ranges")
        suite.expect(clean.cycleIntervalSeconds == 15,
                     "auto-cycle interval enforces 15-second minimum floor")
        var slowCycle = SkyObservatoryConfig()
        slowCycle.cycleIntervalSeconds = 200_000
        slowCycle.nasaPhotoIntervalSeconds = SkyObservatoryPhotoInterval.twentyFourHours.rawValue
        let slowClean = slowCycle.sanitized()
        suite.expect(slowClean.cycleIntervalSeconds == 86_400
                     && slowClean.nasaPhotoIntervalSeconds == 86_400,
                     "wallpaper rotation intervals support up to 24 hours (86400s) and clamp above")
        var fastPhoto = SkyObservatoryConfig()
        fastPhoto.nasaPhotoIntervalSeconds = SkyObservatoryPhotoInterval.fifteenSeconds.rawValue
        suite.expect(fastPhoto.sanitized().nasaPhotoIntervalSeconds == 15
                     && SkyObservatoryPhotoInterval.nearest(to: 15) == .fifteenSeconds
                     && SkyObservatoryPhotoInterval.nearest(to: 86_400) == .twentyFourHours,
                     "wallpaper photo rotation interval supports 15s through 24h presets")
        let koSkyStrings = FeatureStrings.skyObservatory(.ko)
        let enSkyStrings = FeatureStrings.skyObservatory(.enUS)
        suite.expect(koSkyStrings.photoIntervalLabel(.fifteenSeconds, language: .ko) == "15초마다"
                     && koSkyStrings.photoIntervalLabel(.twentyFourHours, language: .ko) == "24시간마다"
                     && enSkyStrings.photoIntervalLabel(.fifteenSeconds, language: .enUS) == "Every 15 sec"
                     && enSkyStrings.photoIntervalLabel(.twentyFourHours, language: .enUS) == "Every 24 hours",
                     "photoIntervalLabel formats seconds, minutes, and hours cleanly for 15s..24h")
        let rotBase = Date(timeIntervalSince1970: 1_700_000_000)
        suite.expect(abs(SkyObservatoryConfig.remainingRotationDelay(intervalSeconds: 86_400, lastRotationAt: rotBase, now: rotBase.addingTimeInterval(36_000)) - 50_400) < 0.01
                     && SkyObservatoryConfig.remainingRotationDelay(intervalSeconds: 86_400, lastRotationAt: rotBase, now: rotBase.addingTimeInterval(90_000)) == 0
                     && abs(SkyObservatoryConfig.remainingRotationDelay(intervalSeconds: 15, lastRotationAt: nil, now: rotBase) - 15) < 0.01,
                     "remainingRotationDelay preserves elapsed time across pauses/sleep for long 6h-24h intervals")

        // Low-power periodic refresh cadences (5m, 10m, 30m, 1h, 24h) & Lock Screen sync config
        suite.expect(SkyObservatoryFPS.everyFiveMinutes.isPeriodicInterval
                     && SkyObservatoryFPS.everyFiveMinutes.frameIntervalSeconds == 300
                     && SkyObservatoryFPS.everyTenMinutes.frameIntervalSeconds == 600
                     && SkyObservatoryFPS.everyThirtyMinutes.frameIntervalSeconds == 1800
                     && SkyObservatoryFPS.everyOneHour.frameIntervalSeconds == 3600
                     && SkyObservatoryFPS.everyTwentyFourHours.frameIntervalSeconds == 86_400
                     && !SkyObservatoryFPS.balanced.isPeriodicInterval
                     && koSkyStrings.fpsLabel(.everyTwentyFourHours, language: .ko).contains("24시간"),
                     "SkyObservatoryFPS supports ultra-low-power periodic intervals from 1m up to 24h")
        var lowPowerCfg = SkyObservatoryConfig()
        lowPowerCfg.wallpaperMode = .earth
        lowPowerCfg.wallpaperFPS = .everyTwentyFourHours
        lowPowerCfg.lockScreenEnabled = true
        let lowPowerDict = lowPowerCfg.javascriptDictionary(for: .wallpaper, language: .ko)
        let lowPowerRoundTrip = SkyObservatoryConfig.decode(lowPowerCfg.encode())
        suite.expect((lowPowerDict["fps"] as? Int) == 0
                     && ((lowPowerDict["frameIntervalSec"] as? Double) ?? 0) == 86_400
                     && lowPowerCfg.lockScreenSyncIntervalSeconds() == 86_400
                     && lowPowerRoundTrip.lockScreenEnabled == true
                     && lowPowerRoundTrip.wallpaperFPS == .everyTwentyFourHours,
                     "periodic low-power FPS and lockScreenEnabled serialize cleanly to JS bridge and JSON")
        suite.expect(clean.screenSaverIdleSeconds == SkyObservatoryIdleTimeout.fiveMinutes.rawValue,
                     "unrecognized idle timeout falls back to 5 minutes")

        // Extended screen saver idle timeout range: 1 minute through 24 hours
        let allTimeouts = SkyObservatoryIdleTimeout.allCases
        suite.expect(allTimeouts.contains(.oneMinute)
                     && allTimeouts.contains(.oneHour)
                     && allTimeouts.contains(.twoHours)
                     && allTimeouts.contains(.threeHours)
                     && allTimeouts.contains(.sixHours)
                     && allTimeouts.contains(.twelveHours)
                     && allTimeouts.contains(.twentyFourHours),
                     "SkyObservatoryIdleTimeout spans 1 minute up to 24 hours")
        var dayIdleCfg = SkyObservatoryConfig()
        dayIdleCfg.screenSaverIdleSeconds = SkyObservatoryIdleTimeout.twentyFourHours.rawValue
        var oneHourIdleCfg = SkyObservatoryConfig()
        oneHourIdleCfg.screenSaverIdleSeconds = SkyObservatoryIdleTimeout.oneHour.rawValue
        suite.expect(dayIdleCfg.sanitized().screenSaverIdleSeconds == 86_400
                     && oneHourIdleCfg.sanitized().screenSaverIdleSeconds == 3_600,
                     "sanitized config preserves extended 1h-24h screen saver idle timeouts")
        suite.expect(koSkyStrings.idleLabel(.oneMinute, language: .ko) == "1분"
                     && koSkyStrings.idleLabel(.oneHour, language: .ko) == "1시간"
                     && koSkyStrings.idleLabel(.sixHours, language: .ko) == "6시간"
                     && koSkyStrings.idleLabel(.twentyFourHours, language: .ko) == "24시간"
                     && enSkyStrings.idleLabel(.oneHour, language: .enUS) == "1 hour"
                     && enSkyStrings.idleLabel(.twentyFourHours, language: .enUS) == "24 hours",
                     "idleLabel formats minute and hour presets cleanly in KO and EN")
        suite.expect(!SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 86_399,
            thresholdSeconds: SkyObservatoryIdleTimeout.twentyFourHours.rawValue,
            isAlreadyActive: false,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isCleaningModeActive: false,
            isRecordingActive: false
        ) && SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 86_400,
            thresholdSeconds: SkyObservatoryIdleTimeout.twentyFourHours.rawValue,
            isAlreadyActive: false,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isCleaningModeActive: false,
            isRecordingActive: false
        ), "screen saver idle policy accurately activates at 24-hour (86400s) threshold")

        let nanLoc = SkyObservatoryLocation.custom(name: "NaN", latitude: .nan, longitude: .infinity)
        suite.expect(nanLoc.latitude == 37.5665 && nanLoc.longitude == 126.9780,
                     "non-finite coordinates fall back safely to Seoul")

        var roundTrip = SkyObservatoryConfig()
        roundTrip.wallpaperEnabled = true
        roundTrip.wallpaperMode = .space
        roundTrip.screenSaverEnabled = true
        roundTrip.screenSaverMode = .ground
        roundTrip.location = .jeju
        roundTrip.landscape = .sea
        roundTrip.lightPollution = .rural
        let encoded = roundTrip.encode()
        suite.expect(encoded != nil && SkyObservatoryConfig.decode(encoded) == roundTrip,
                     "SkyObservatoryConfig round-trips cleanly through JSON encoding")
        suite.expect(SkyObservatoryConfig.decode(Data("bad".utf8)) == SkyObservatoryConfig(),
                     "corrupt config data falls back cleanly to default settings")

        let wallJS = roundTrip.javascriptConfigureCall(for: .wallpaper, language: .ko) ?? ""
        suite.expect(wallJS.contains("window.MACSUITE_SKY") && wallJS.contains("\"mode\":\"space\"")
                     && wallJS.contains("\"interactive\":false") && wallJS.contains("\"landscape\":\"sea\""),
                     "wallpaper JS bridge payload encodes live mode and non-interactive settings")
        let snapJS = roundTrip.javascriptConfigureCall(for: .snapshot(.cycle), language: .enUS) ?? ""
        suite.expect(snapJS.contains("\"mode\":\"earth\"") && snapJS.contains("\"snapshotMode\":true"),
                     "snapshot bridge converts auto-cycle into a concrete render mode")

        var zeroCoords = SkyObservatoryConfig()
        zeroCoords.location = SkyObservatoryLocation.custom(name: "Null Island", latitude: 0, longitude: 0)
        zeroCoords.azimuth = 0
        zeroCoords.altitude = 0
        let zeroJS = zeroCoords.javascriptConfigureCall(for: .wallpaper, language: .enUS) ?? ""
        suite.expect(zeroJS.contains("\"lat\":0") && zeroJS.contains("\"lon\":0")
                     && zeroJS.contains("\"azimuth\":0") && zeroJS.contains("\"altitude\":0"),
                     "zero latitude, longitude, azimuth, and altitude serialize cleanly without fallback overwrite")

        // MARK: 3D Camera & Zoom Persistence (Ground, Earth, Celestial Sphere)

        let earthCamUpdate = SkyObservatoryCameraUpdate(
            mode: .earth, azimuth: nil, altitude: nil, fov: nil,
            distance: 2.15, theta: 0.42, phi: 1.1
        )
        let withEarthCam = SkyObservatoryConfig().applyingCameraUpdate(earthCamUpdate)
        suite.expect(abs(withEarthCam.earthDistance - 2.15) < 0.001
                     && abs((withEarthCam.earthTheta ?? 0) - 0.42) < 0.001
                     && abs((withEarthCam.earthPhi ?? 0) - 1.1) < 0.001,
                     "earth preview zoom and orbit angle persist accurately into config")
        let earthDict = withEarthCam.javascriptDictionary(for: .wallpaper, language: .ko)
        let earthJS = withEarthCam.javascriptConfigureCall(for: .wallpaper, language: .ko) ?? ""
        suite.expect(abs(((earthDict["earthDistance"] as? Double) ?? 0) - 2.15) < 0.001
                     && abs(((earthDict["earthTheta"] as? Double) ?? 0) - 0.42) < 0.001
                     && abs(((earthDict["earthPhi"] as? Double) ?? 0) - 1.1) < 0.001
                     && earthJS.contains("\"earthDistance\"") && earthJS.contains("\"earthTheta\""),
                     "saved earth zoom and orbit angle propagate to live wallpaper JS bridge")

        let spaceCamUpdate = SkyObservatoryCameraUpdate(
            mode: .space, azimuth: nil, altitude: nil, fov: nil,
            distance: 92.0, theta: -1.25, phi: 0.85
        )
        let withSpaceCam = withEarthCam.applyingCameraUpdate(spaceCamUpdate)
        suite.expect(abs(withSpaceCam.spaceDistance - 92.0) < 0.001
                     && abs((withSpaceCam.spaceTheta ?? 0) - (-1.25)) < 0.001
                     && abs((withSpaceCam.spacePhi ?? 0) - 0.85) < 0.001,
                     "celestial sphere zoom and angle persist independently from earth camera")

        let clampedCam = SkyObservatoryConfig().applyingCameraUpdate(
            SkyObservatoryCameraUpdate(
                mode: .earth, azimuth: nil, altitude: nil, fov: nil,
                distance: 0.2, theta: 10.0, phi: 99.0
            )
        )
        suite.expect(clampedCam.earthDistance == SkyObservatoryConfig.minEarthDistance
                     && (clampedCam.earthPhi ?? 0) <= SkyObservatoryConfig.maxOrbitPhi
                     && abs(clampedCam.earthTheta ?? 99) <= Double.pi,
                     "extreme camera updates clamp safely to valid orbit bounds")

        let resetEarth = withEarthCam.resettingCamera(for: .earth)
        suite.expect(resetEarth.earthDistance == SkyObservatoryConfig.defaultEarthDistance
                     && resetEarth.earthTheta == nil && resetEarth.earthPhi == nil,
                     "resetCamera restores default earth zoom and observer auto-aim")

        // Backward-compatible decoding of v1.6.1 configs lacking new camera/NASA fields
        let legacyV161JSON = Data("{\"wallpaperEnabled\":true,\"wallpaperMode\":\"ground\",\"azimuth\":90,\"altitude\":30,\"fov\":60}".utf8)
        let decodedLegacy = SkyObservatoryConfig.decode(legacyV161JSON)
        suite.expect(decodedLegacy.wallpaperEnabled
                     && decodedLegacy.wallpaperMode == .ground
                     && decodedLegacy.azimuth == 90
                     && decodedLegacy.earthDistance == SkyObservatoryConfig.defaultEarthDistance
                     && decodedLegacy.spaceDistance == SkyObservatoryConfig.defaultSpaceDistance
                     && decodedLegacy.nasaPhotoIntervalSeconds == SkyObservatoryPhotoInterval.fiveMinutes.rawValue,
                     "v1.6.1 saved configs decode cleanly with default v1.6.2 camera and NASA fields")

        // MARK: Curated NASA Astronomy Photo Gallery, Allowlist & Cache Eviction

        suite.expect(SkyObservatoryNASACatalog.isAllowedImageURL(URL(string: "https://cdn.esawebb.org/archives/images/screen/weic2216b.jpg")),
                     "official ESA/Webb HTTPS image URL is allowlisted")
        suite.expect(SkyObservatoryNASACatalog.isAllowedImageURL(URL(string: "https://science.nasa.gov/wp-content/uploads/2023/04/m51.webp")),
                     "official NASA Science HTTPS image URL is allowlisted")
        suite.expect(!SkyObservatoryNASACatalog.isAllowedImageURL(URL(string: "http://cdn.esawebb.org/archives/images/screen/weic2216b.jpg")),
                     "insecure HTTP NASA image URLs are rejected")
        suite.expect(!SkyObservatoryNASACatalog.isAllowedImageURL(URL(string: "https://evil.example.com/photo.jpg")),
                     "non-NASA/ESA external hosts are rejected")
        suite.expect(!SkyObservatoryNASACatalog.isAllowedImageURL(URL(string: "file:///etc/passwd")),
                     "file:// URLs are rejected by NASA image allowlist")

        let galleryURL = URL(fileURLWithPath: "Resources/SkyObservatory/data/nasa-gallery.json")
        let gallery = SkyObservatoryNASACatalog.loadCatalog(from: galleryURL)
        suite.expect(gallery.count >= 60,
                     "bundled NASA gallery catalog loads at least 60 curated official astronomy photos (got \(gallery.count))")
        suite.expect(Set(gallery.map(\.id)).count == gallery.count,
                     "every curated NASA photo has a unique id")
        for item in gallery {
            suite.expect(item.validatedImageURL != nil,
                         "NASA gallery item \(item.id) has an allowlisted HTTPS image URL")
            suite.expect(!item.titleKo.isEmpty && !item.titleEn.isEmpty,
                         "NASA gallery item \(item.id) has Korean and English titles")
            suite.expect(!item.titleKo.contains("\u{2014}") && !item.titleEn.contains("\u{2014}")
                         && !item.subtitleKo.contains("\u{2014}") && !item.subtitleEn.contains("\u{2014}"),
                         "NASA gallery item \(item.id) contains no em-dashes")
            suite.expect(!item.titleKo.contains("'") && !item.titleEn.contains("'")
                         && !item.subtitleKo.contains("'") && !item.subtitleEn.contains("'"),
                         "NASA gallery item \(item.id) uses curly apostrophes only")
        }

        if let first = gallery.first {
            for _ in 0..<15 {
                let picked = SkyObservatoryNASACatalog.pickRandomPhoto(from: gallery, excludingID: first.id)
                suite.expect(picked != nil && picked?.id != first.id,
                             "random NASA photo picker never immediately repeats the current photo")
            }
        }

        let koDist = SkyObservatoryNASACatalog.formattedDistance(7000, language: .ko) ?? ""
        let enDistM = SkyObservatoryNASACatalog.formattedDistance(2_500_000, language: .enUS) ?? ""
        suite.expect(koDist.contains("7,000") && koDist.contains("광년") && enDistM.contains("2.5M"),
                     "light-year distance formatter produces clean localized labels")

        let now = Date()
        let cacheFiles = [
            SkyObservatoryNASACatalog.CachedFileInfo(url: URL(fileURLWithPath: "/tmp/a"), bytes: 60, modified: now.addingTimeInterval(-300)),
            SkyObservatoryNASACatalog.CachedFileInfo(url: URL(fileURLWithPath: "/tmp/b"), bytes: 60, modified: now.addingTimeInterval(-200)),
            SkyObservatoryNASACatalog.CachedFileInfo(url: URL(fileURLWithPath: "/tmp/c"), bytes: 60, modified: now.addingTimeInterval(-100)),
        ]
        let evicted = SkyObservatoryNASACatalog.evictionURLs(
            files: cacheFiles,
            maxBytes: 120,
            keepingProtectedURLs: [URL(fileURLWithPath: "/tmp/c")]
        )
        suite.expect(evicted == [URL(fileURLWithPath: "/tmp/a")],
                     "LRU cache eviction removes oldest non-protected files first to stay within byte cap")

        let excessSnaps = SkyObservatoryIdlePolicy.excessSingleDisplaySnapshotURLs(
            files: (0..<7).map { i in
                SkyObservatoryNASACatalog.CachedFileInfo(
                    url: URL(fileURLWithPath: "/tmp/s\(i).png"),
                    bytes: 10,
                    modified: now.addingTimeInterval(TimeInterval(-i * 60))
                )
            },
            keepingMostRecent: 5,
            protectedURLs: [URL(fileURLWithPath: "/tmp/s0.png"), URL(fileURLWithPath: "/tmp/s6.png")]
        )
        suite.expect(excessSnaps.count == 1
                     && excessSnaps.contains(URL(fileURLWithPath: "/tmp/s5.png"))
                     && !excessSnaps.contains(URL(fileURLWithPath: "/tmp/s6.png")),
                     "single-display snapshot pruning protects actively assigned display files even when older")

        // MARK: Offline URL Scheme Asset Resolver (strict traversal & host security)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-sky-resolver-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try? FileManager.default.createDirectory(
            at: tempRoot.appendingPathComponent("data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try? FileManager.default.createDirectory(
            at: tempRoot.appendingPathComponent("tex", isDirectory: true),
            withIntermediateDirectories: true
        )

        let entryURL = SkyObservatoryAssetResolver.entryURL(mode: .earth, language: .ko, showHUD: true)
        suite.expect(SkyObservatoryAssetResolver.isAllowedNavigationURL(entryURL),
                     "generated entry URL passes navigation allowlist")
        suite.expect(!SkyObservatoryAssetResolver.isAllowedNavigationURL(URL(string: "https://example.com/")),
                     "external HTTPS URLs are strictly blocked from Sky Observatory WebView")
        suite.expect(!SkyObservatoryAssetResolver.isAllowedNavigationURL(URL(string: "file:///etc/passwd")),
                     "file:// URLs are strictly blocked from Sky Observatory WebView")

        let resolvedHTML = SkyObservatoryAssetResolver.resolve(requestURL: entryURL, rootDirectory: tempRoot)
        suite.expect(resolvedHTML?.mimeType == "text/html; charset=utf-8"
                     && resolvedHTML?.fileURL.lastPathComponent == "observatory.html",
                     "observatory.html resolves with UTF-8 HTML MIME type")

        let starsURL = URL(string: "macsuite-sky://observatory/data/stars.json")!
        let resolvedStars = SkyObservatoryAssetResolver.resolve(requestURL: starsURL, rootDirectory: tempRoot)
        suite.expect(resolvedStars?.mimeType == "application/json; charset=utf-8",
                     "nested data/stars.json resolves cleanly inside root")

        let earthURL = URL(string: "macsuite-sky://observatory/tex/earth.jpg")!
        let resolvedEarth = SkyObservatoryAssetResolver.resolve(requestURL: earthURL, rootDirectory: tempRoot)
        suite.expect(resolvedEarth?.mimeType == "image/jpeg",
                     "nested tex/earth.jpg resolves with image/jpeg MIME type")

        let traversalCases = [
            "macsuite-sky://observatory/../Info.plist",
            "macsuite-sky://observatory/data/../../etc/passwd",
            "macsuite-sky://observatory/.secret.json",
            "macsuite-sky://observatory/script.sh",
            "macsuite-sky://otherhost/observatory.html",
            "https://observatory/observatory.html",
        ]
        for bad in traversalCases {
            if let url = URL(string: bad) {
                suite.expect(SkyObservatoryAssetResolver.resolve(requestURL: url, rootDirectory: tempRoot) == nil,
                             "asset resolver rejects unsafe or non-allowlisted URL: \(bad)")
            }
        }

        // MARK: Idle Screen Saver & Power Pause Policy

        suite.expect(SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 300,
            thresholdSeconds: 300,
            isAlreadyActive: false,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isCleaningModeActive: false,
            isRecordingActive: false
        ), "screen saver activates when idle time reaches threshold under normal conditions")

        suite.expect(!SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 299.9,
            thresholdSeconds: 300,
            isAlreadyActive: false,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isCleaningModeActive: false,
            isRecordingActive: false
        ), "screen saver waits until full idle threshold elapses")

        suite.expect(!SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 600,
            thresholdSeconds: 300,
            isAlreadyActive: false,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isCleaningModeActive: true,
            isRecordingActive: false
        ), "screen saver never activates during Cleaning Mode")

        suite.expect(!SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 600,
            thresholdSeconds: 300,
            isAlreadyActive: false,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isCleaningModeActive: false,
            isRecordingActive: true
        ), "screen saver never interrupts active screen recording")

        suite.expect(!SkyObservatoryIdlePolicy.shouldActivateScreenSaver(
            featureAvailable: true,
            enabled: true,
            idleSeconds: 600,
            thresholdSeconds: 300,
            isAlreadyActive: false,
            isScreenLocked: true,
            isDisplayAsleep: false,
            isCleaningModeActive: false,
            isRecordingActive: false
        ), "screen saver does not run when screen is already locked")

        suite.expect(!SkyObservatoryIdlePolicy.shouldDismissOnPointerMove(
            start: CGPoint(x: 100, y: 100),
            current: CGPoint(x: 105, y: 105)
        ), "micro mouse jitter below 12pt does not falsely dismiss screen saver")

        suite.expect(SkyObservatoryIdlePolicy.shouldDismissOnPointerMove(
            start: CGPoint(x: 100, y: 100),
            current: CGPoint(x: 112, y: 100)
        ), "deliberate mouse movement >= 12pt immediately dismisses screen saver")

        suite.expect(SkyObservatoryIdlePolicy.shouldPauseDesktopWallpaper(
            isScreenLocked: false,
            isDisplayAsleep: false,
            isScreenSaverActive: true,
            pauseOnFullscreen: false,
            hasFullscreenAppOnScreen: false
        ), "desktop live wallpaper pauses automatically while screen saver runs")

        suite.expect(SkyObservatoryIdlePolicy.shouldPauseDesktopWallpaper(
            isScreenLocked: false,
            isDisplayAsleep: false,
            isScreenSaverActive: false,
            pauseOnFullscreen: true,
            hasFullscreenAppOnScreen: true
        ), "desktop live wallpaper pauses behind fullscreen apps when enabled")

        suite.expect(!SkyObservatoryIdlePolicy.shouldPauseDesktopWallpaper(
            isScreenLocked: false,
            isDisplayAsleep: false,
            isScreenSaverActive: false,
            pauseOnFullscreen: true,
            hasFullscreenAppOnScreen: false
        ), "desktop live wallpaper runs when visible and unlocked")

        suite.expect(SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
            applyAllDisplays: true,
            allCurrentScreensSucceeded: true,
            allSpacesStoreSucceeded: true
        ), "previous snapshots are swept only when all displays and all-spaces store updates succeed")
        suite.expect(!SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
            applyAllDisplays: true,
            allCurrentScreensSucceeded: true,
            allSpacesStoreSucceeded: false
        ), "previous snapshots are preserved if all-spaces store update fails")
        suite.expect(!SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
            applyAllDisplays: true,
            allCurrentScreensSucceeded: false,
            allSpacesStoreSucceeded: true
        ), "previous snapshots are preserved if any display failed")
        suite.expect(SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
            applyAllDisplays: false,
            allCurrentScreensSucceeded: true,
            allSpacesStoreSucceeded: true
        ) == false, "previous snapshots are preserved in single-display mode")

        // MARK: Multi-Display Coverage & Per-Screen Fullscreen Policy (incl. Extended Auxiliary Displays)

        let legacySingleDisplayJSON = Data("{\"wallpaperEnabled\":true,\"wallpaperAllDisplays\":false}".utf8)
        let decodedAllDisplays = SkyObservatoryConfig.decode(legacySingleDisplayJSON)
        suite.expect(decodedAllDisplays.wallpaperAllDisplays,
                     "SkyObservatoryConfig always enforces all-display coverage even on legacy single-display configs")

        let deskLevel = SkyObservatoryIdlePolicy.desktopWallpaperWindowLevel()
        suite.expect(deskLevel > Int(CGWindowLevelForKey(.desktopWindow))
                     && deskLevel < Int(CGWindowLevelForKey(.desktopIconWindow)),
                     "desktop wallpaper level sits above system WallpaperAgent layer and below desktop icons")
        suite.expect(SkyObservatoryIdlePolicy.screenSaverWindowLevel() > Int(CGWindowLevelForKey(.screenSaverWindow)),
                     "screen saver level sits above standard screen saver layer across all monitors")

        let mainSpec = SkyObservatoryScreenSpec(
            displayID: 1,
            appKitFrame: CGRect(x: 0, y: 0, width: 3008, height: 846),
            quartzBounds: CGRect(x: 0, y: 0, width: 3008, height: 846)
        )
        let extSpec = SkyObservatoryScreenSpec(
            displayID: 2,
            appKitFrame: CGRect(x: 3008, y: 0, width: 1366, height: 1024),
            quartzBounds: CGRect(x: 3008, y: -178, width: 1366, height: 1024)
        )
        let bogusSpec = SkyObservatoryScreenSpec(
            displayID: 3,
            appKitFrame: CGRect(x: 0, y: 0, width: 0, height: 0),
            quartzBounds: CGRect(x: 0, y: 0, width: 0, height: 0)
        )
        let validList = SkyObservatoryDisplayReconciler.validScreens(from: [mainSpec, extSpec, extSpec, bogusSpec])
        suite.expect(validList.count == 2 && validList.map(\.displayID) == [1, 2],
                     "validScreens deduplicates display IDs and drops zero-size degenerate displays")

        // Multiple displays with missing NSScreenNumber (0) must receive distinct synthetic IDs and never trap in diff()
        let zeroA = SkyObservatoryScreenSpec(
            displayID: 0,
            appKitFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            quartzBounds: CGRect(x: 0, y: 0, width: 1920, height: 1080)
        )
        let zeroB = SkyObservatoryScreenSpec(
            displayID: 0,
            appKitFrame: CGRect(x: 1920, y: 0, width: 1280, height: 800),
            quartzBounds: CGRect(x: 1920, y: 0, width: 1280, height: 800)
        )
        let syntheticValid = SkyObservatoryDisplayReconciler.validScreens(from: [zeroA, zeroB])
        let syntheticDiff = SkyObservatoryDisplayReconciler.diff(current: [], targets: [zeroA, zeroB])
        suite.expect(syntheticValid.count == 2
                     && syntheticValid[0].displayID != 0
                     && syntheticValid[1].displayID != 0
                     && syntheticValid[0].displayID != syntheticValid[1].displayID
                     && syntheticDiff.addScreens.count == 2,
                     "displays with missing screen number (0) receive unique synthetic IDs without trapping")

        // A display with ID 0 preceding a real display whose ID equals 0xFFFF_0001 must never steal the real ID
        let realReserved = SkyObservatoryScreenSpec(
            displayID: 0xFFFF_0001,
            appKitFrame: CGRect(x: 1920, y: 0, width: 1280, height: 800),
            quartzBounds: CGRect(x: 1920, y: 0, width: 1280, height: 800)
        )
        let reservedValid = SkyObservatoryDisplayReconciler.validScreens(from: [zeroA, realReserved])
        suite.expect(reservedValid.count == 2
                     && reservedValid[0].displayID != 0xFFFF_0001
                     && reservedValid[1].displayID == 0xFFFF_0001,
                     "synthetic display IDs skip real display IDs appearing later in the screen list")

        let addDiff = SkyObservatoryDisplayReconciler.diff(
            current: [(displayID: 1, frame: mainSpec.appKitFrame)],
            targets: [mainSpec, extSpec]
        )
        suite.expect(addDiff.hasChanges && addDiff.addScreens == [extSpec]
                     && addDiff.removeDisplayIDs.isEmpty && addDiff.updateFrames.isEmpty,
                     "display reconciler adds newly attached extended auxiliary display without touching primary")

        let resizedExt = SkyObservatoryScreenSpec(
            displayID: 2,
            appKitFrame: CGRect(x: 3008, y: 0, width: 1920, height: 1080),
            quartzBounds: CGRect(x: 3008, y: -234, width: 1920, height: 1080)
        )
        let resizeDiff = SkyObservatoryDisplayReconciler.diff(
            current: [(displayID: 1, frame: mainSpec.appKitFrame), (displayID: 2, frame: extSpec.appKitFrame)],
            targets: [mainSpec, resizedExt]
        )
        suite.expect(resizeDiff.addScreens.isEmpty && resizeDiff.removeDisplayIDs.isEmpty
                     && resizeDiff.updateFrames == [SkyObservatoryFrameUpdate(displayID: 2, frame: resizedExt.appKitFrame)],
                     "display reconciler updates resized secondary display frame in place")

        let disconnectDiff = SkyObservatoryDisplayReconciler.diff(
            current: [(displayID: 1, frame: mainSpec.appKitFrame), (displayID: 2, frame: extSpec.appKitFrame)],
            targets: [mainSpec]
        )
        suite.expect(disconnectDiff.removeDisplayIDs == [2] && disconnectDiff.addScreens.isEmpty,
                     "display reconciler tears down only disconnected displays")

        let noopDiff = SkyObservatoryDisplayReconciler.diff(
            current: [(displayID: 1, frame: mainSpec.appKitFrame), (displayID: 2, frame: extSpec.appKitFrame)],
            targets: [mainSpec, extSpec]
        )
        suite.expect(!noopDiff.hasChanges,
                     "display reconciler is a no-op when all connected displays already match")

        // A large non-fullscreen window on Display 1 (1400x840) must NOT falsely pause smaller Display 2 (1366x1024)
        let primaryOnlyWindow = CGRect(x: 100, y: 50, width: 1400, height: 800)
        let coveredNone = SkyObservatoryDisplayReconciler.fullscreenCoveredDisplayIDs(
            screens: [mainSpec, extSpec],
            windowBoundsList: [primaryOnlyWindow]
        )
        suite.expect(coveredNone.isEmpty,
                     "non-fullscreen window on primary display does not falsely pause secondary display")

        let fullscreenOnPrimary = CGRect(x: 0, y: 0, width: 3008, height: 846)
        let coveredPrimaryOnly = SkyObservatoryDisplayReconciler.fullscreenCoveredDisplayIDs(
            screens: [mainSpec, extSpec],
            windowBoundsList: [fullscreenOnPrimary]
        )
        suite.expect(coveredPrimaryOnly == [1],
                     "fullscreen app on primary pauses only primary while extended display keeps running")

        let smallPrimary = SkyObservatoryScreenSpec(
            displayID: 10,
            appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzBounds: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        let largeExternal = SkyObservatoryScreenSpec(
            displayID: 11,
            appKitFrame: CGRect(x: 1440, y: 0, width: 2560, height: 1440),
            quartzBounds: CGRect(x: 1440, y: 0, width: 2560, height: 1440)
        )
        let snapSize = SkyObservatoryDisplayReconciler.snapshotCaptureSize(for: [smallPrimary, largeExternal])
        suite.expect(snapSize.width >= 2560 && snapSize.height >= 1440,
                     "static snapshot resolution scales to the largest connected display")

        // MARK: Bundled Scientific Assets & Clean License Boundary

        let fm = FileManager.default
        let requiredFiles = [
            "Resources/SkyObservatory/observatory.html",
            "Resources/SkyObservatory/observatory.js",
            "Resources/SkyObservatory/three.js",
            "Resources/SkyObservatory/astro.js",
            "Resources/SkyObservatory/ATTRIBUTION.txt",
            "Resources/SkyObservatory/data/stars.json",
            "Resources/SkyObservatory/data/const.json",
            "Resources/SkyObservatory/data/cities.json",
            "Resources/SkyObservatory/data/nasa-gallery.json",
            "Resources/SkyObservatory/tex/earth.jpg",
            "Resources/SkyObservatory/tex/night.jpg",
            "Resources/SkyObservatory/tex/milkyway.jpg",
            "Resources/SkyObservatory/tex/moon.jpg",
        ]
        for rel in requiredFiles {
            suite.expect(fm.fileExists(atPath: rel), "required offline observatory asset exists: \(rel)")
        }
        let forbiddenPaths = [
            "Resources/SkyObservatory/tex/duo",
            "Resources/SkyObservatory/tex/rubin",
            "Resources/SkyObservatory/data/nasa.json",
            "Resources/SkyObservatory/data/astro.json",
        ]
        for forbidden in forbiddenPaths {
            suite.expect(!fm.fileExists(atPath: forbidden),
                         "excluded private/third-party drama asset is not bundled: \(forbidden)")
        }

        let htmlSrc = (try? String(contentsOfFile: "Resources/SkyObservatory/observatory.html", encoding: .utf8)) ?? ""
        suite.expect(htmlSrc.contains("<script type=\"module\" src=\"observatory.js\"></script>")
                     && htmlSrc.contains("Content-Security-Policy")
                     && !htmlSrc.contains("<script src=\"three.js\"></script>"),
                     "observatory.html enforces strict CSP and loads ES module observatory.js instead of classic script three.js")
        let jsSrc = (try? String(contentsOfFile: "Resources/SkyObservatory/observatory.js", encoding: .utf8)) ?? ""
        suite.expect(jsSrc.contains("import * as THREE from './three.js';")
                     && jsSrc.contains("finiteOr(CFG.lat")
                     && jsSrc.contains("finiteOr(CFG.azimuth")
                     && jsSrc.contains("contextLost = true;")
                     && jsSrc.contains("!contextLost")
                     && jsSrc.contains("skyCamera")
                     && jsSrc.contains("userPaused")
                     && jsSrc.contains("isOccludedByEarth")
                     && jsSrc.contains("dsoLabelParts")
                     && jsSrc.contains("buildLabelElement")
                     && jsSrc.contains("visibleHighlights")
                     && !jsSrc.contains("Number(CFG.lat) ||")
                     && !jsSrc.contains("if (!ready || document.hidden) return;"),
                     "observatory.js renders rich stars, constellations, DSOs, and asterisms across all modes without document.hidden stalls")
        let webSrc = (try? String(contentsOfFile: "Sources/Vorssaint/Services/SkyObservatory/SkyObservatoryWebView.swift", encoding: .utf8)) ?? ""
        suite.expect(webSrc.contains("webViewWebContentProcessDidTerminate")
                     && webSrc.contains("removeScriptMessageHandler(forName: \"skyCamera\")"),
                     "SkyObservatoryWebView reloads on WebContent termination and unregisters skyCamera on teardown")
        let svcSrc = (try? String(contentsOfFile: "Sources/Vorssaint/Services/SkyObservatory/SkyObservatoryService.swift", encoding: .utf8)) ?? ""
        suite.expect(svcSrc.contains("self?.currentSnapshotGeneration() == token")
                     && svcSrc.contains("window.MACSUITE_SKY.isReady()")
                     && svcSrc.contains("shouldSweepPreviousSnapshots(")
                     && svcSrc.contains("constrainFrameRect")
                     && svcSrc.contains("CGDisplayRegisterReconfigurationCallback")
                     && svcSrc.contains("reconcileWallpaperWindows")
                     && svcSrc.contains("reconcileScreenSaverWindows")
                     && svcSrc.contains("orderFrontRegardless()")
                     && svcSrc.contains("setUnifiedObservatoryEnabled")
                     && svcSrc.contains("MeridianObservatoryCoordinator.shared")
                     && svcSrc.contains("MeridianManagedSurfaceView")
                     && svcSrc.contains("renderCurrentSnapshotImage("),
                     "SkyObservatoryService reconciles all displays (incl. extended) with Metal Observatory engine, unified activation, CGDisplay reconfig hooks, and guarded snapshots")

        // MARK: MeridianSky v2.0 Native 60fps Metal Engine Assets & Self-Hosted Update Feed
        let meridianAssets = [
            "Resources/MeridianSky/Data/stars.json",
            "Resources/MeridianSky/Data/constellations.json",
            "Resources/MeridianSky/Data/dso.json",
            "Resources/MeridianSky/Data/cities.json",
            "Resources/MeridianSky/Data/gallery.json",
            "Resources/MeridianSky/Data/DATA_PROVENANCE.json",
            "Resources/MeridianSky/Textures/earth_day.jpg",
            "Resources/MeridianSky/Textures/earth_night.jpg",
            "Resources/MeridianSky/Textures/earth_clouds.jpg",
            "Resources/MeridianSky/Textures/moon.jpg",
        ]
        for asset in meridianAssets {
            suite.expect(fm.fileExists(atPath: asset), "required Meridian Metal Observatory asset exists: \(asset)")
        }
        let skySettingsSrc = (try? String(contentsOfFile: "Sources/Vorssaint/UI/Settings/SkyObservatorySettings.swift", encoding: .utf8)) ?? ""
        suite.expect(skySettingsSrc.contains("MeridianObservatoryCompositeView")
                     && skySettingsSrc.contains("SkyObservatoryPreviewView")
                     && skySettingsSrc.contains("setUnifiedObservatoryEnabled")
                     && !skySettingsSrc.lowercased().contains("snumood")
                     && !skySettingsSrc.contains("멍"),
                     "SkyObservatorySettings supports both Metal and Classic 3D/NASA previews with unified toggle, zero internal brand terms, and clean Korean labels")

        // Ensure zero informal "멍" labels remain anywhere in SkyObservatory or MeridianEngine
        let meridianCheckedFiles = [
            "Sources/Vorssaint/Services/SkyObservatory/MeridianEngine/MeridianSettings.swift",
            "Sources/Vorssaint/Services/SkyObservatory/MeridianEngine/MeridianLocalization.swift",
            "Sources/Vorssaint/Services/SkyObservatory/MeridianEngine/LiveSpaceFeedService.swift",
            "Sources/Vorssaint/Services/SkyObservatory/MeridianEngine/MetalShaders.swift",
            "Sources/Vorssaint/UI/Settings/SkyObservatorySettings.swift",
        ]
        for path in meridianCheckedFiles {
            let content = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            suite.expect(!content.contains("멍"), "no informal '멍' wording in \(path)")
        }

        // Per-surface independent schedules, dual engine & crisp Retina vector clock config round-trip
        var richCfg = SkyObservatoryConfig()
        richCfg.wallpaperEngine = .meridian
        richCfg.screenSaverEngine = .classic
        richCfg.lockScreenEngine = .meridian
        richCfg.wallpaperFPS = .everyFifteenMinutes
        richCfg.screenSaverFPS = .fluid
        richCfg.wallpaperCycleEnabled = true
        richCfg.wallpaperCycleIntervalSeconds = 600
        richCfg.screenSaverCycleEnabled = true
        richCfg.screenSaverCycleIntervalSeconds = 45
        richCfg.lockScreenSyncIntervalSecondsOverride = SkyObservatoryLockScreenInterval.sixHours.rawValue
        richCfg.lockScreenAutoCycle = true
        richCfg.wallpaperShowClock = true
        richCfg.screenSaverShowClock = false
        richCfg.lockScreenShowClock = false
        richCfg.clockStyle = .top
        richCfg.clockFontDesign = .rounded
        richCfg.clockFontWeight = .regular
        richCfg.clockShowSeconds = true
        richCfg.clockScale = 1.25
        richCfg.clockOpacity = 0.85
        let richRoundTrip = SkyObservatoryConfig.decode(richCfg.encode())
        suite.expect(richRoundTrip == richCfg
                     && richRoundTrip.lockScreenSyncIntervalSeconds() == 21_600
                     && SkyObservatoryFPS.everyFifteenMinutes.frameIntervalSeconds == 900
                     && SkyObservatoryFPS.everySixHours.frameIntervalSeconds == 21_600,
                     "per-surface engines, independent cadences, and vector clock typography round-trip cleanly")

        var manualLockCfg = SkyObservatoryConfig()
        manualLockCfg.lockScreenSyncIntervalSecondsOverride = SkyObservatoryLockScreenInterval.manual.rawValue
        suite.expect(manualLockCfg.sanitized().lockScreenSyncIntervalSeconds() == 0,
                     "manual-only Lock Screen schedule reports 0 interval")
        let updateSvcSrc = (try? String(contentsOfFile: "Sources/Vorssaint/Services/Update/UpdateService.swift", encoding: .utf8)) ?? ""
        suite.expect(updateSvcSrc.contains("https://games.snumood.com/api/macsuite-feed")
                     && updateSvcSrc.contains("allowedDownloadHosts")
                     && updateSvcSrc.contains("200...299"),
                     "UpdateService targets self-hosted DMG update feed with HTTPS host allowlist and HTTP 2xx validation")
        suite.expect(fm.isExecutableFile(atPath: "Scripts/publish_games_release.sh"),
                     "Scripts/publish_games_release.sh is present and executable")
        let attrSrc = (try? String(contentsOfFile: "Resources/SkyObservatory/ATTRIBUTION.txt", encoding: .utf8)) ?? ""
        suite.expect(attrSrc.contains("Permission is hereby granted, free of charge")
                     && attrSrc.contains("Copyright (c) 2010-2023 three.js authors")
                     && attrSrc.contains("ESA/Gaia/DPAC"),
                     "ATTRIBUTION.txt bundles Three.js MIT notice and ESA/Gaia/DPAC credit")

        // MARK: Localization & Typography Invariants

        for lang in AppLanguage.allCases {
            let s = FeatureStrings.skyObservatory(lang)
            let fields = [
                s.pageTitle, s.hubDescription, s.subtitle, s.previewSection, s.previewHint,
                s.wallpaperSection, s.wallpaperEnableToggle, s.screenSaverSection,
                s.startScreenSaverButton, s.screenSaverDismissHint, s.attributionFooter,
                s.commandStartScreenSaver, s.commandToggleWallpaper,
            ]
            for text in fields {
                suite.expect(!text.isEmpty, "SkyObservatoryStrings(\(lang.rawValue)) field is non-empty")
                suite.expect(!text.contains("\u{2014}"),
                             "SkyObservatoryStrings(\(lang.rawValue)) contains no em-dash: \(text)")
                suite.expect(!text.contains("'"),
                             "SkyObservatoryStrings(\(lang.rawValue)) uses curly apostrophes only: \(text)")
            }
        }

        // MARK: v1.21.0 Lock Screen Clock Suppression, Precision Location & Global Earth Telemetry

        var lockCfg = SkyObservatoryConfig()
        lockCfg.lockScreenShowClock = true
        suite.expect(!lockCfg.sanitized().lockScreenShowClock,
                     "SkyObservatoryConfig.sanitized() always suppresses observatory clock on Lock Screen to avoid duplicate macOS Lock Screen clock")

        let bundangDistrict = MacSuiteLocationSupport.nearestKoreanDistrict(latitude: 37.3519, longitude: 127.1237)
        suite.expect(bundangDistrict?.nameKo == "성남 분당" && bundangDistrict?.nameEn == "Bundang, Seongnam",
                     "nearestKoreanDistrict resolves Bundang coordinates to 성남 분당 rather than Seoul")

        let formattedKo = MacSuiteLocationSupport.formatKoreanPlacemark(
            countryCode: "KR",
            administrativeArea: "경기도",
            locality: "성남시",
            subLocality: "분당구",
            latitude: 37.3784,
            longitude: 127.1145
        )
        let formattedEn = MacSuiteLocationSupport.formatEnglishPlacemark(
            countryCode: "KR",
            administrativeArea: "Gyeonggi-do",
            locality: "Seongnam-si",
            subLocality: "Bundang-gu",
            latitude: 37.3784,
            longitude: 127.1145
        )
        suite.expect(formattedKo == "성남 분당" && formattedEn == "Bundang, Seongnam",
                     "CoreLocation placemark formatting produces precise district names (성남 분당 / Bundang, Seongnam)")

        let overriddenKo = MacSuiteLocationSupport.formatKoreanPlacemark(
            countryCode: "KR",
            administrativeArea: "서울특별시",
            locality: "서울특별시",
            subLocality: nil,
            latitude: 37.3784,
            longitude: 127.1145
        )
        let overriddenEn = MacSuiteLocationSupport.formatEnglishPlacemark(
            countryCode: "KR",
            administrativeArea: "Seoul",
            locality: "Seoul",
            subLocality: nil,
            latitude: 37.3784,
            longitude: 127.1145
        )
        suite.expect(overriddenKo == "성남 분당" && overriddenEn == "Bundang, Seongnam",
                     "Bundang coordinates override coarse Seoul geocoder fallback in both Korean and English")

        // Global Earth Telemetry Parsers & Numeric Safety
        suite.expect(GlobalEarthTelemetrySupport.safeRoundedInt(Double.nan, min: 0, max: 100_000) == nil
                     && GlobalEarthTelemetrySupport.safeRoundedInt(Double.infinity, min: 0, max: 100_000) == nil
                     && GlobalEarthTelemetrySupport.safeRoundedInt(1e30, min: 0, max: 100_000) == nil
                     && GlobalEarthTelemetrySupport.safeRoundedInt(32000.4, min: 0, max: 100_000) == 32000,
                     "safeRoundedInt rejects NaN/Infinity/overflow values and rounds valid telemetry safely")

        let extremeADSB = Data("""
        {"ac":[{"hex":"71be99","flight":"OVR999","lat":37.46,"lon":126.44,"alt_baro":1e30,"gs":1e30,"track":112.0}]}
        """.utf8)
        let parsedExtreme = GlobalEarthTelemetrySupport.parseADSBJSON(extremeADSB, isMilitary: false)
        suite.expect(parsedExtreme.count == 1 && parsedExtreme[0].altitudeFt == nil && parsedExtreme[0].speedKt == nil,
                     "parseADSBJSON survives extreme float overflow without trapping")

        let sampleADSB = Data("""
        {"ac":[{"hex":"71be12","flight":"KAL123 ","lat":37.46,"lon":126.44,"alt_baro":32000,"gs":455.2,"track":112.0,"t":"B77W"}]}
        """.utf8)
        let parsedADSB = GlobalEarthTelemetrySupport.parseADSBJSON(sampleADSB, isMilitary: false)
        suite.expect(parsedADSB.count == 1 && parsedADSB[0].callsign == "KAL123" && parsedADSB[0].altitudeFt == 32000 && !parsedADSB[0].isMilitary,
                     "parseADSBJSON extracts live flight callsign, coordinates, and altitude cleanly")

        let sampleAIS = Data("""
        {"type":"FeatureCollection","features":[{"mmsi":230123456,"geometry":{"type":"Point","coordinates":[24.94,60.15]},"properties":{"sog":12.4,"cog":185.0}}]}
        """.utf8)
        let parsedAIS = GlobalEarthTelemetrySupport.parseDigitrafficAISGeoJSON(sampleAIS)
        suite.expect(parsedAIS.count == 1 && parsedAIS[0].id == "ais-230123456" && !parsedAIS[0].isChokepoint,
                     "parseDigitrafficAISGeoJSON parses underway AIS vessels cleanly")

        let mixedBundle = GlobalEarthTelemetryBundle(
            vessels: parsedAIS + GlobalEarthTelemetrySupport.globalMaritimeCorridors,
            aisLiveOK: true
        )
        suite.expect(mixedBundle.liveAISVesselsCount == 1 && mixedBundle.maritimeCorridorsCount == GlobalEarthTelemetrySupport.globalMaritimeCorridors.count,
                     "GlobalEarthTelemetryBundle distinguishes live AIS vessels from static maritime corridors")

        let sampleGDACS = Data("""
        {"type":"FeatureCollection","features":[{"geometry":{"type":"Point","coordinates":[139.7,35.6]},"properties":{"eventtype":"TC","alertlevel":"Red","name":"Typhoon Test","country":"Japan","eventid":1001}}]}
        """.utf8)
        let parsedGDACS = GlobalEarthTelemetrySupport.parseGDACSGeoJSON(sampleGDACS)
        suite.expect(parsedGDACS.count == 1 && parsedGDACS[0].kind == .cyclone && parsedGDACS[0].alertLevel == "Red",
                     "parseGDACSGeoJSON parses UN GDACS global disaster alerts cleanly")

        let sampleRSS = Data("""
        <rss><channel><item><title>Missile strike reported near Kyiv in ongoing Ukraine war</title></item><item><title>Local flower festival opens in spring</title></item></channel></rss>
        """.utf8)
        let parsedConflicts = GlobalEarthTelemetrySupport.parseConflictRSS(sampleRSS, sourceName: "BBC World")
        suite.expect(parsedConflicts.count == 1 && parsedConflicts[0].regionKo == "우크라이나 전선" && parsedConflicts[0].severity == .high,
                     "parseConflictRSS geo-tags conflict headlines and filters unrelated news")

        suite.expect(AllowlistedHTTPSClient.allowedHosts.contains("api.adsb.lol")
                     && AllowlistedHTTPSClient.allowedHosts.contains("meri.digitraffic.fi")
                     && AllowlistedHTTPSClient.allowedHosts.contains("www.gdacs.org")
                     && AllowlistedHTTPSClient.allowedHosts.contains("feeds.bbci.co.uk"),
                     "AllowlistedHTTPSClient strictly allowlists verified keyless global Earth telemetry hosts")

        // MARK: v1.22.0 Airtight Lock Screen Clock Suppression & Legacy Snapshot Migration
        suite.expect(svcSrc.contains("sky-lock-noclock-")
                     && svcSrc.contains("needsClockFreeLockScreenMigration()")
                     && svcSrc.contains("isDesktopHiddenForLock")
                     && svcSrc.contains("updateWallpaperWindowLockVisibility()")
                     && svcSrc.contains("sessionDidResignActiveNotification"),
                     "SkyObservatoryService orders out desktop wallpaper windows during lock/sleep/session-resign and auto-migrates legacy clock-baked snapshots")
        suite.expect(jsSrc.contains("CFG.surface !== 'snapshot'")
                     && jsSrc.contains("hudClock.style.display = allowHUD"),
                     "observatory.js strictly hides #hudClock on snapshot surfaces")

        // MARK: v1.23.0 Desktop Wallpaper Clock TimeZone Resolver (no 1-hour drift in Korea / Bundang / custom coords)
        let kst = TimeZone(identifier: "Asia/Seoul")!
        let utc = TimeZone(secondsFromGMT: 0)!
        let bundangPresetTZ = SkyObservatoryTimeZoneResolver.resolve(
            cityID: "seongnam",
            latDeg: 37.3827,
            lonDeg: 127.1189,
            localTimeZone: utc
        )
        suite.expect(bundangPresetTZ.secondsFromGMT() == 9 * 3600,
                     "Bundang/Seongnam preset resolves to Asia/Seoul (UTC+9), never UTC+8 solar-longitude drift")

        let bundangCustomTZ = SkyObservatoryTimeZoneResolver.resolve(
            cityID: "custom",
            latDeg: 37.3827,
            lonDeg: 127.1189,
            localTimeZone: utc
        )
        suite.expect(bundangCustomTZ.secondsFromGMT() == 9 * 3600,
                     "Custom coordinates in Bundang (127.12°E) resolve to Asia/Seoul (UTC+9) even from non-KST host")

        let taipeiCustomFromKST = SkyObservatoryTimeZoneResolver.resolve(
            cityID: "custom",
            latDeg: 25.0330,
            lonDeg: 121.5654,
            localTimeZone: kst
        )
        suite.expect(taipeiCustomFromKST.secondsFromGMT() == 8 * 3600,
                     "Custom foreign coordinates (e.g. Taipei 121.57°E) are not pulled into host KST")

        let detectedTZ = SkyObservatoryTimeZoneResolver.resolve(
            cityID: "detected",
            latDeg: 37.3827,
            lonDeg: 127.1189,
            timeZoneIdentifier: nil,
            localTimeZone: kst
        )
        suite.expect(detectedTZ.secondsFromGMT() == 9 * 3600,
                     "Auto-detected location uses accurate civil KST timezone")

        let explicitTZ = SkyObservatoryTimeZoneResolver.resolve(
            cityID: "custom",
            latDeg: 35.6762,
            lonDeg: 139.6503,
            timeZoneIdentifier: "America/New_York",
            localTimeZone: kst
        )
        suite.expect(explicitTZ.identifier == "America/New_York",
                     "Explicit IANA timeZoneIdentifier takes priority when supplied")

        let nyTZ = SkyObservatoryTimeZoneResolver.resolve(
            cityID: "newyork",
            latDeg: 40.7128,
            lonDeg: -74.0060,
            localTimeZone: kst
        )
        suite.expect(nyTZ.identifier == "America/New_York",
                     "World catalog cities resolve to exact IANA timezone")

        // Verify every city in Resources/MeridianSky/Data/cities.json is explicitly mapped in cityTimeZoneIDs
        let citiesURL = URL(fileURLWithPath: "Resources/MeridianSky/Data/cities.json")
        if let citiesData = try? Data(contentsOf: citiesURL),
           let rawCities = try? JSONSerialization.jsonObject(with: citiesData) as? [[String: Any]] {
            suite.expect(rawCities.count >= 35, "bundled MeridianSky cities.json loads all catalog cities")
            for entry in rawCities {
                if let cid = entry["id"] as? String {
                    suite.expect(SkyObservatoryTimeZoneResolver.cityTimeZoneIDs[cid.lowercased()] != nil,
                                 "cities.json entry '\(cid)' has explicit IANA timezone mapping")
                }
            }
        }
    }
}
