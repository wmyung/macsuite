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
        suite.expect(clean.altitude == 85.0 && clean.fov == 25.0,
                     "altitude and FOV clamp to safe optical ranges")
        suite.expect(clean.cycleIntervalSeconds == 30,
                     "auto-cycle interval enforces minimum floor")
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
                     && !htmlSrc.contains("<script src=\"three.js\"></script>"),
                     "observatory.html loads ES module observatory.js instead of classic script three.js")
        let jsSrc = (try? String(contentsOfFile: "Resources/SkyObservatory/observatory.js", encoding: .utf8)) ?? ""
        suite.expect(jsSrc.contains("import * as THREE from './three.js';")
                     && jsSrc.contains("finiteOr(CFG.lat")
                     && jsSrc.contains("finiteOr(CFG.azimuth")
                     && jsSrc.contains("contextLost = true;")
                     && jsSrc.contains("!contextLost")
                     && !jsSrc.contains("Number(CFG.lat) ||"),
                     "observatory.js imports three.js as ES module, tracks WebGL context loss, and preserves zero lat/lon/azimuth values")
        let svcSrc = (try? String(contentsOfFile: "Sources/Vorssaint/Services/SkyObservatory/SkyObservatoryService.swift", encoding: .utf8)) ?? ""
        suite.expect(svcSrc.contains("self?.currentSnapshotGeneration() == token")
                     && svcSrc.contains("window.MACSUITE_SKY.isReady()")
                     && svcSrc.contains("shouldSweepPreviousSnapshots("),
                     "SkyObservatoryService guards WallpaperStore cancellation, re-verifies WebGL readiness before snapshot, and gates old-snapshot sweep")
        let attrSrc = (try? String(contentsOfFile: "Resources/SkyObservatory/ATTRIBUTION.txt", encoding: .utf8)) ?? ""
        suite.expect(attrSrc.contains("Permission is hereby granted, free of charge")
                     && attrSrc.contains("Copyright (c) 2010-2023 three.js authors"),
                     "ATTRIBUTION.txt bundles the complete Three.js MIT license notice")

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
