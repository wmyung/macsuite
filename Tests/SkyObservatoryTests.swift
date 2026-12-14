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
        suite.expect(!SkyObservatoryAssetResolver.isAllowedNavigationURL(URL(string: "https://games.snumood.com/")),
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
        suite.expect(!SkyObservatoryIdlePolicy.shouldSweepPreviousSnapshots(
            applyAllDisplays: false,
            allCurrentScreensSucceeded: true,
            allSpacesStoreSucceeded: true
        ), "previous snapshots are preserved in single-display mode")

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
                     && !jsSrc.contains("Number(CFG.lat) ||"),
                     "observatory.js imports three.js as ES module, syncs skyCamera, tracks WebGL context loss & userPaused, and preserves zero coordinates")
        let webSrc = (try? String(contentsOfFile: "Sources/Vorssaint/Services/SkyObservatory/SkyObservatoryWebView.swift", encoding: .utf8)) ?? ""
        suite.expect(webSrc.contains("webViewWebContentProcessDidTerminate")
                     && webSrc.contains("removeScriptMessageHandler(forName: \"skyCamera\")"),
                     "SkyObservatoryWebView reloads on WebContent termination and unregisters skyCamera on teardown")
        let svcSrc = (try? String(contentsOfFile: "Sources/Vorssaint/Services/SkyObservatory/SkyObservatoryService.swift", encoding: .utf8)) ?? ""
        suite.expect(svcSrc.contains("self?.currentSnapshotGeneration() == token")
                     && svcSrc.contains("window.MACSUITE_SKY.isReady()")
                     && svcSrc.contains("shouldSweepPreviousSnapshots("),
                     "SkyObservatoryService guards WallpaperStore cancellation, re-verifies WebGL readiness before snapshot, and gates old-snapshot sweep")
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
    }
}
