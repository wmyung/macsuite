// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CSystemBridge
import Foundation

enum DisplayModeTests {
    static func run(_ suite: TestSuite) {
        let modes: [DisplayModeDescriptor] = [
            DisplayModeDescriptor(logicalWidth: 2560, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRateHz: 60, isNative: true, ioModeID: 1),
            DisplayModeDescriptor(logicalWidth: 2560, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRateHz: 120, isNative: false, ioModeID: 2),
            DisplayModeDescriptor(logicalWidth: 2560, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRateHz: 60.02, isNative: false, ioModeID: 3), // duplicate 60Hz
            DisplayModeDescriptor(logicalWidth: 1920, logicalHeight: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRateHz: 120, isNative: false, ioModeID: 4),
            DisplayModeDescriptor(logicalWidth: 3840, logicalHeight: 2160, pixelWidth: 3840, pixelHeight: 2160, refreshRateHz: 60, isNative: false, ioModeID: 5), // standard 1x
            DisplayModeDescriptor(logicalWidth: 640, logicalHeight: 480, pixelWidth: 640, pixelHeight: 480, refreshRateHz: 60, isNative: false, ioModeID: 6), // too small
        ]

        let hiDPIOnly = DisplayModeCatalog.deduplicateAndSort(modes, includeStandard: false)
        suite.expect(hiDPIOnly.count == 3, "deduplicates 60Hz and excludes standard and tiny modes (got \(hiDPIOnly.count))")
        suite.expect(hiDPIOnly.allSatisfy(\.isHiDPI), "HiDPI-only filter keeps only Retina modes")
        suite.expect(hiDPIOnly.first?.logicalWidth == 2560 && hiDPIOnly.first?.roundedHz == 120,
                     "sorts largest HiDPI resolution and highest Hz first")
        let dedup60 = hiDPIOnly.first(where: { $0.logicalWidth == 2560 && $0.roundedHz == 60 })
        suite.expect(dedup60?.ioModeID == 1, "prefers native mode when deduplicating same resolution/Hz")

        let all = DisplayModeCatalog.deduplicateAndSort(modes, includeStandard: true)
        suite.expect(all.count == 4, "includeStandard adds 3840x2160 1x while still dropping 640x480")
        suite.expect(all.last?.isHiDPI == false && all.last?.logicalWidth == 3840,
                     "standard 1x modes sort after HiDPI modes")

        let choices120 = DisplayModeCatalog.distinctResolutionChoices(from: all, preferredHz: 120)
        suite.expect(choices120.count == 3, "distinct resolution choices collapse multi-Hz duplicates")
        suite.expect(choices120.first?.roundedHz == 120, "preferredHz 120 picks 120Hz variant")

        let rates = DisplayModeCatalog.refreshRates(for: "2560x1440:hidpi", in: all)
        suite.expect(rates.map(\.roundedHz) == [120, 60], "refreshRates returns descending Hz options for chosen resolution")

        // MARK: - Virtual Display Detector (Headless vs Physical)

        let placeholder = DisplayIdentitySnapshot(
            displayID: 23,
            vendorID: VirtualDisplayIdentity.headlessPlaceholderVendor,
            modelID: VirtualDisplayIdentity.headlessPlaceholderModel,
            serialNumber: 0,
            isActive: true,
            isAsleep: false,
            isBuiltIn: false,
            mirrorsDisplayID: 0
        )
        let ownVirtual = DisplayIdentitySnapshot(
            displayID: 24,
            vendorID: VirtualDisplayIdentity.vendorID,
            modelID: VirtualDisplayIdentity.productID,
            serialNumber: VirtualDisplayIdentity.serialNumber,
            isActive: true,
            isAsleep: false,
            isBuiltIn: false,
            mirrorsDisplayID: 0
        )
        let realMonitor = DisplayIdentitySnapshot(
            displayID: 1,
            vendorID: 0x10AC,
            modelID: 0xA1B2,
            serialNumber: 0x123456,
            isActive: true,
            isAsleep: false,
            isBuiltIn: false,
            mirrorsDisplayID: 0
        )
        let asleepMonitor = DisplayIdentitySnapshot(
            displayID: 2,
            vendorID: 0x10AC,
            modelID: 0xA1B3,
            serialNumber: 0x123457,
            isActive: true,
            isAsleep: true,
            isBuiltIn: false,
            mirrorsDisplayID: 0
        )
        let mirrorSlave = DisplayIdentitySnapshot(
            displayID: 3,
            vendorID: 0x1E6D,
            modelID: 0x5B11,
            serialNumber: 0x99,
            isActive: true,
            isAsleep: false,
            isBuiltIn: false,
            mirrorsDisplayID: 1
        )

        suite.expect(!VirtualDisplayDetector.hasPhysicalDisplay(in: [], activeVirtualDisplayID: nil),
                     "empty online display list is detected as headless")
        suite.expect(!VirtualDisplayDetector.hasPhysicalDisplay(in: [placeholder], activeVirtualDisplayID: nil),
                     "macOS unkn/virt headless placeholder is not counted as physical monitor")
        suite.expect(!VirtualDisplayDetector.hasPhysicalDisplay(in: [ownVirtual, placeholder], activeVirtualDisplayID: nil),
                     "MacSuite virtual display identified by fixed tuple is excluded even when activeVirtualDisplayID is nil")
        suite.expect(!VirtualDisplayDetector.hasPhysicalDisplay(in: [asleepMonitor], activeVirtualDisplayID: nil),
                     "asleep monitor does not count as an active physical display")
        suite.expect(VirtualDisplayDetector.physicalDisplayCount(in: [realMonitor, mirrorSlave, ownVirtual], activeVirtualDisplayID: 24) == 1,
                     "mirror slave and MacSuite virtual display do not inflate physical display count")
        suite.expect(!VirtualDisplayDetector.hasPhysicalDisplay(in: [realMonitor], activeVirtualDisplayID: 1),
                     "explicit activeVirtualDisplayID is always excluded")

        // MARK: - Virtual Display Preset Catalog & Max Pixel Tiers

        for category in VirtualDisplayAspectCategory.allCases where category != .custom {
            suite.expect(!VirtualDisplayPresetCatalog.presets(in: category).isEmpty,
                         "aspect category \(category.rawValue) has presets")
        }
        if let uw3440 = VirtualDisplayPresetCatalog.preset(width: 3440, height: 1440) {
            suite.expect(uw3440.defaultHiDPI == false, "3440x1440 ultrawide defaults to 1x for fast RustDesk streaming")
            suite.expect(!uw3440.isHeavyForRemote(hiDPI: false), "3440x1440 1x is within 4096px encoder limit")
            suite.expect(uw3440.isHeavyForRemote(hiDPI: true), "3440x1440 HiDPI (6880x2880) is flagged heavy")
            suite.expect(uw3440.backingPixels(hiDPI: true) == (6880, 2880), "backingPixels doubles dimensions when HiDPI is true")
        } else {
            suite.expect(false, "3440x1440 ultrawide preset exists in catalog")
        }
        if let fhd = VirtualDisplayPresetCatalog.preset(width: 1920, height: 1080) {
            suite.expect(fhd.defaultHiDPI == true && !fhd.isHeavyForRemote(hiDPI: true),
                         "1920x1080 HiDPI (3840x2160) defaults to Retina and stays within 4096px width")
        } else {
            suite.expect(false, "1920x1080 preset exists in catalog")
        }
        suite.expect(VirtualDisplayPresetCatalog.quickMenuPresets.count >= 8,
                     "quickMenuPresets exposes curated ultrawide, standard, and MacBook choices")

        let tier8K = VirtualDisplayMaxPixelTier.fallbackTiers[0]
        let tier4K = VirtualDisplayMaxPixelTier.fallbackTiers.last!
        let specs8K = VirtualDisplayPresetCatalog.modeSpecs(
            for: tier8K,
            customResolutions: [
                VirtualDisplayCustomResolution(width: 3440, height: 1440), // duplicate of preset
                VirtualDisplayCustomResolution(width: 3000, height: 1200),
            ]
        )
        suite.expect(specs8K.contains(where: { $0.width == 3000 && $0.height == 1200 && $0.refreshRate == 60 }),
                     "custom resolution is included in generated mode specs")
        suite.expect(specs8K.filter({ $0.width == 3440 && $0.height == 1440 && $0.refreshRate == 60 }).count == 1,
                     "duplicate custom resolution matching a built-in preset is deduplicated")
        suite.expect(specs8K.contains(where: { $0.width == 3440 && $0.height == 1440 && $0.refreshRate == 120 }),
                     "popular ultrawide mode includes 120Hz option")

        let specs4K = VirtualDisplayPresetCatalog.modeSpecs(
            for: tier4K,
            customResolutions: [VirtualDisplayCustomResolution(width: 5120, height: 1440)]
        )
        suite.expect(specs4K.allSatisfy { $0.width <= tier4K.maxPixelsWide && $0.height <= tier4K.maxPixelsHigh },
                     "4K fallback tier clamps out modes exceeding 3840x2160")

        let sixteenCustom = (0..<16).map { VirtualDisplayCustomResolution(width: 1600 + $0 * 20, height: 900) }
        let specsWithRollback = VirtualDisplayPresetCatalog.modeSpecs(
            for: tier8K,
            customResolutions: sixteenCustom,
            extraRequiredResolutions: [VirtualDisplayCustomResolution(width: 3120, height: 1320)]
        )
        suite.expect(specsWithRollback.contains(where: { $0.width == 3120 && $0.height == 1320 && $0.refreshRate == 60 }),
                     "extraRequiredResolutions preserves rollback baseline even when 16 custom resolutions are saved")

        // MARK: - Virtual Display Mode Matcher

        let virtualModes: [DisplayModeDescriptor] = [
            DisplayModeDescriptor(logicalWidth: 3440, logicalHeight: 1440, pixelWidth: 6880, pixelHeight: 2880, refreshRateHz: 60, isNative: false, ioModeID: 10),
            DisplayModeDescriptor(logicalWidth: 3440, logicalHeight: 1440, pixelWidth: 3440, pixelHeight: 1440, refreshRateHz: 60, isNative: false, ioModeID: 11),
            DisplayModeDescriptor(logicalWidth: 3440, logicalHeight: 1440, pixelWidth: 3440, pixelHeight: 1440, refreshRateHz: 120, isNative: false, ioModeID: 12),
            DisplayModeDescriptor(logicalWidth: 5120, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 1440, refreshRateHz: 60, isNative: false, ioModeID: 13),
        ]
        suite.expect(VirtualDisplayModeMatcher.bestMatch(width: 3440, height: 1440, preferHiDPI: false, preferHz: 60, in: virtualModes)?.ioModeID == 11,
                     "matcher selects exact 1x 60Hz mode")
        suite.expect(VirtualDisplayModeMatcher.bestMatch(width: 3440, height: 1440, preferHiDPI: false, preferHz: 120, in: virtualModes)?.ioModeID == 12,
                     "matcher selects exact 1x 120Hz mode")
        suite.expect(VirtualDisplayModeMatcher.bestMatch(width: 3440, height: 1440, preferHiDPI: true, preferHz: 120, in: virtualModes)?.ioModeID == 10,
                     "matcher preserves HiDPI preference and picks closest available Hz")
        suite.expect(VirtualDisplayModeMatcher.bestMatch(width: 5120, height: 1440, preferHiDPI: true, preferHz: 60, in: virtualModes)?.ioModeID == 13,
                     "matcher falls back to 1x when HiDPI variant does not exist for 5120x1440")
        suite.expect(VirtualDisplayModeMatcher.bestMatch(width: 1234, height: 567, preferHiDPI: false, preferHz: 60, in: virtualModes) == nil,
                     "matcher returns nil when resolution is unavailable")

        if let exactMatch = VirtualDisplayModeMatcher.match(width: 3440, height: 1440, preferHiDPI: false, preferHz: 120, in: virtualModes) {
            suite.expect(!exactMatch.hadFallback && exactMatch.fallbackNote(korean: true) == nil,
                         "exact HiDPI/Hz match reports no fallback note")
        } else {
            suite.expect(false, "exact match returns result")
        }
        if let fallbackMatch = VirtualDisplayModeMatcher.match(width: 5120, height: 1440, preferHiDPI: true, preferHz: 120, in: virtualModes) {
            suite.expect(fallbackMatch.hadFallback && !fallbackMatch.exactHiDPI && !fallbackMatch.exactHz
                         && fallbackMatch.fallbackNote(korean: false) != nil,
                         "HiDPI/Hz mismatch surfaces explicit fallback note")
        } else {
            suite.expect(false, "fallback match returns result")
        }

        // MARK: - Topology Reconcile Scheduler (Trailing Suppression Recheck)

        let now = Date(timeIntervalSince1970: 1_700_001_000)
        let suppressEnd = now.addingTimeInterval(1.2)
        suite.expect(VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: .off,
            now: now,
            suppressUntil: suppressEnd,
            isHandleOnline: false
        ) == nil, "off mode ignores topology events")
        if let trailingDelay = VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: .autoWhenHeadless,
            now: now,
            suppressUntil: suppressEnd,
            isHandleOnline: true,
            headlessHysteresis: 3.0
        ) {
            suite.expect(abs(trailingDelay - 4.2) < 0.01,
                         "autoWhenHeadless event during suppression schedules trailing recheck (remaining + hysteresis)")
        } else {
            suite.expect(false, "autoWhenHeadless never drops topology events during suppression")
        }
        if let alwaysTrailing = VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: .alwaysOn,
            now: now,
            suppressUntil: suppressEnd,
            isHandleOnline: true
        ) {
            suite.expect(abs(alwaysTrailing - 2.2) < 0.01,
                         "alwaysOn event during suppression schedules trailing recheck")
        } else {
            suite.expect(false, "alwaysOn does not drop topology events during suppression")
        }
        suite.expect(VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: .alwaysOn,
            now: suppressEnd.addingTimeInterval(1.0),
            suppressUntil: suppressEnd,
            isHandleOnline: true
        ) == nil, "alwaysOn skips reconcile when handle is already online outside suppression")
        suite.expect(VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: .alwaysOn,
            now: suppressEnd.addingTimeInterval(1.0),
            suppressUntil: suppressEnd,
            isHandleOnline: false
        ) == 1.5, "alwaysOn schedules recovery when handle went offline")

        // MARK: - Custom Resolution Validation & JSON Persistence

        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "3440", heightText: "1440")
                     == .success(VirtualDisplayCustomResolution(width: 3440, height: 1440)),
                     "accepts valid custom resolution")
        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "840", heightText: "525")
                     == .success(VirtualDisplayCustomResolution(width: 840, height: 525)),
                     "accepts valid Apple scaled resolution with height >= 500 and odd height (840x525)")
        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "1710", heightText: "1107")
                     == .success(VirtualDisplayCustomResolution(width: 1710, height: 1107)),
                     "accepts MacBook Air 15-inch native logical resolution (1710x1107)")
        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "3441", heightText: "1440") == .failure(.oddWidth),
                     "rejects odd width for remote video encoder compatibility")
        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "640", heightText: "480") == .failure(.outOfRange),
                     "rejects below-minimum custom resolution")
        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "8000", heightText: "4320") == .failure(.outOfRange),
                     "rejects above-maximum custom resolution")
        suite.expect(VirtualDisplayCustomResolution.validate(widthText: "wide", heightText: "1440") == .failure(.invalidNumbers),
                     "rejects non-numeric input")

        // Verify full macOS 32:9 DQHD + classic resolution ladder (matching System Settings "Show all resolutions")
        let fullMacLadder: [(Int, Int)] = [
            (5120, 1440), (4608, 1296), (4096, 1152), (3840, 1080),
            (3360, 946), (3200, 900), (3008, 846), (2560, 1440),
            (2560, 720), (2304, 648), (2048, 576), (1920, 1080),
            (1920, 540), (1680, 1050), (1600, 1200), (1600, 900),
            (1344, 1008), (1280, 1024), (1280, 960), (1280, 720),
            (1152, 864), (1024, 768), (960, 540), (840, 525), (800, 600),
        ]
        let missingFromSpecs = fullMacLadder.filter { w, h in
            !specs8K.contains(where: { Int($0.width) == w && Int($0.height) == h })
        }
        suite.expect(missingFromSpecs.isEmpty,
                     "all 25 macOS 32:9 & classic resolutions are registered in modeSpecs (missing: \(missingFromSpecs))")
        let syntheticLadderDescs = fullMacLadder.enumerated().map { idx, pair in
            DisplayModeDescriptor(
                logicalWidth: pair.0, logicalHeight: pair.1,
                pixelWidth: pair.0, pixelHeight: pair.1,
                refreshRateHz: 60, isNative: false, ioModeID: Int32(100 + idx)
            )
        }
        let filteredLadder = DisplayModeCatalog.deduplicateAndSort(syntheticLadderDescs, includeStandard: true)
        suite.expect(filteredLadder.count == fullMacLadder.count,
                     "DisplayModeCatalog preserves all 25 resolutions including 2048x576, 1920x540, 960x540, 840x525 (got \(filteredLadder.count))")

        let manyCustom = (0..<24).map { VirtualDisplayCustomResolution(width: 1600 + $0 * 20, height: 900) }
        let encoded = VirtualDisplayCustomResolution.encodeList(manyCustom)
        let decoded = VirtualDisplayCustomResolution.decodeList(encoded)
        suite.expect(decoded.count == VirtualDisplayCustomResolution.maxSavedCount,
                     "custom resolution persistence caps saved entries at \(VirtualDisplayCustomResolution.maxSavedCount)")
        suite.expect(VirtualDisplayCustomResolution.decodeList("not-json").isEmpty,
                     "corrupt custom resolution JSON decodes safely to empty list")

        // MARK: - Unexpected Termination Backoff Policy

        var recovery = VirtualDisplayRecoveryPolicy()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        suite.expect(recovery.recordTermination(at: t0) == 1.0, "first termination schedules 1s backoff")
        suite.expect(recovery.recordTermination(at: t0.addingTimeInterval(5)) == 3.0, "second termination schedules 3s backoff")
        suite.expect(recovery.recordTermination(at: t0.addingTimeInterval(15)) == 8.0, "third termination schedules 8s backoff")
        suite.expect(recovery.recordTermination(at: t0.addingTimeInterval(25)) == nil, "fourth termination within 60s trips circuit breaker")
        suite.expect(recovery.recordTermination(at: t0.addingTimeInterval(90)) == 1.0, "backoff window resets after 60s")
        recovery.reset()
        suite.expect(recovery.recentTerminations.isEmpty, "reset clears recorded termination history")

        // MARK: - External Monitor HiDPI Mirroring Scale Steps & Safety Guards

        let steps1080 = VirtualDisplayHiDPIMirrorSupport.scaleSteps(nativePixelWidth: 1920, nativePixelHeight: 1080)
        suite.expect(steps1080.first?.width == 1920 && steps1080.first?.height == 1080 && steps1080.first?.hiDPI == true,
                     "1080p external monitor gets crisp 1920x1080 HiDPI (3840x2160 backing) as 100% step")
        suite.expect(steps1080.allSatisfy { $0.width % 2 == 0 && $0.height % 2 == 0 && $0.backingWidth <= 7680 && $0.backingHeight <= 4320 },
                     "all 1080p HiDPI mirror steps have even dimensions within 8K backing limit")
        suite.expect(steps1080.count >= 4, "1080p monitor exposes multiple fractional HiDPI steps (100/85/75/67%)")

        let steps1440 = VirtualDisplayHiDPIMirrorSupport.scaleSteps(nativePixelWidth: 2560, nativePixelHeight: 1440)
        suite.expect(steps1440.contains(where: { $0.percent == 100 && $0.width == 2560 && $0.height == 1440 && $0.backingWidth == 5120 }),
                     "1440p QHD external monitor exposes 2560x1440 HiDPI (5120x2880 backing)")
        suite.expect(steps1440.contains(where: { $0.percent == 75 && $0.width == 1920 && $0.height == 1080 }),
                     "1440p QHD external monitor exposes exact 1920x1080 HiDPI at 75%")

        let stepsUltrawide = VirtualDisplayHiDPIMirrorSupport.scaleSteps(nativePixelWidth: 3440, nativePixelHeight: 1440)
        suite.expect(stepsUltrawide.first?.width == 3440 && stepsUltrawide.first?.height == 1440 && stepsUltrawide.first?.backingWidth == 6880,
                     "3440x1440 ultrawide monitor exposes 3440x1440 HiDPI (6880x2880 backing)")

        // Tier cap: if a Mac only allows 5120x2880 backing, 3440x1440 100% (6880px) is skipped cleanly and 75% (2580x1080 -> 5160px) too, falling back to <=5120px step.
        let stepsUltrawideCapped = VirtualDisplayHiDPIMirrorSupport.scaleSteps(
            nativePixelWidth: 3440, nativePixelHeight: 1440,
            maxBackingWidth: 5120, maxBackingHeight: 2880
        )
        suite.expect(!stepsUltrawideCapped.isEmpty && stepsUltrawideCapped.allSatisfy { $0.backingWidth <= 5120 && $0.backingHeight <= 2880 },
                     "HiDPI mirror steps strictly respect active GPU max backing pixel tier")
        suite.expect(VirtualDisplayHiDPIMirrorSupport.defaultScaleStep(
            nativePixelWidth: 3440, nativePixelHeight: 1440,
            maxBackingWidth: 5120, maxBackingHeight: 2880
        )?.backingWidth ?? 99999 <= 5120, "defaultScaleStep picks highest fitting HiDPI step when 100% exceeds tier")

        // Mirror eligibility safety checks
        let physSnap = DisplayIdentitySnapshot(
            displayID: 10, vendorID: 0x10AC, modelID: 0x4156, serialNumber: 12345,
            isActive: true, isAsleep: false, isBuiltIn: false, mirrorsDisplayID: 0
        )
        let virtualSnap = DisplayIdentitySnapshot(
            displayID: 99, vendorID: VirtualDisplayIdentity.vendorID,
            modelID: VirtualDisplayIdentity.productID, serialNumber: VirtualDisplayIdentity.serialNumber,
            isActive: true, isAsleep: false, isBuiltIn: false, mirrorsDisplayID: 0
        )
        let placeholderSnap = DisplayIdentitySnapshot(
            displayID: 77, vendorID: VirtualDisplayIdentity.headlessPlaceholderVendor,
            modelID: VirtualDisplayIdentity.headlessPlaceholderModel, serialNumber: 0,
            isActive: true, isAsleep: false, isBuiltIn: false, mirrorsDisplayID: 0
        )
        let mirroredPhysSnap = DisplayIdentitySnapshot(
            displayID: 10, vendorID: 0x10AC, modelID: 0x4156, serialNumber: 12345,
            isActive: true, isAsleep: false, isBuiltIn: false, mirrorsDisplayID: 99
        )
        let inactivePhysSnap = DisplayIdentitySnapshot(
            displayID: 11, vendorID: 0x10AC, modelID: 0x4156, serialNumber: 12346,
            isActive: false, isAsleep: false, isBuiltIn: false, mirrorsDisplayID: 0
        )
        suite.expect(VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay(physSnap, activeVirtualDisplayID: 99),
                     "real active external physical monitor is eligible for HiDPI mirroring")
        suite.expect(!VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay(inactivePhysSnap, activeVirtualDisplayID: 99),
                     "inactive/disabled display is rejected from HiDPI mirroring")
        suite.expect(!VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay(virtualSnap, activeVirtualDisplayID: 99),
                     "virtual display can never mirror onto itself")
        suite.expect(!VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay(placeholderSnap, activeVirtualDisplayID: 99),
                     "macOS unkn/virt headless placeholder is rejected from mirroring")
        suite.expect(VirtualDisplayHiDPIMirrorSupport.isMirroredToVirtual(mirroredPhysSnap, activeVirtualDisplayID: 99)
                     && !VirtualDisplayHiDPIMirrorSupport.isMirroredToVirtual(virtualSnap, activeVirtualDisplayID: 99),
                     "detects physical monitor actively mirrored onto our virtual display")

        // MARK: - Sleep / Wake Disconnect & Reconnect State Machine

        var lifecycle = VirtualDisplayLifecycleState()
        suite.expect(lifecycle.allowsActivation(activationMode: .alwaysOn, hasPhysicalDisplay: true),
                     "fresh lifecycle allows alwaysOn activation")
        suite.expect(lifecycle.beginSleep(disconnectOnSleepEnabled: true, isActive: true, isMirrored: true)
                     && lifecycle.isSuspendedForSleep
                     && !lifecycle.allowsActivation(activationMode: .alwaysOn, hasPhysicalDisplay: true),
                     "beginSleep suspends active/mirrored virtual display when sleep protection is enabled")
        suite.expect(lifecycle.finishWake(activationMode: .alwaysOn)
                     && !lifecycle.isSuspendedForSleep
                     && lifecycle.allowsActivation(activationMode: .alwaysOn, hasPhysicalDisplay: true),
                     "finishWake clears isSuspendedForSleep and re-enables virtual display & mirror restoration")

        // User temporary pause survives sleep/wake without unsolicited reconnect
        lifecycle.isTemporarilyDisconnected = true
        suite.expect(!lifecycle.allowsActivation(activationMode: .alwaysOn, hasPhysicalDisplay: false),
                     "paused virtual display stays disconnected")
        suite.expect(!lifecycle.beginSleep(disconnectOnSleepEnabled: true, isActive: false, isMirrored: false),
                     "already-paused virtual display does not enter sleep suspension")
        suite.expect(!lifecycle.finishWake(activationMode: .alwaysOn)
                     && lifecycle.isTemporarilyDisconnected
                     && !lifecycle.allowsActivation(activationMode: .alwaysOn, hasPhysicalDisplay: false),
                     "paused virtual display remains paused after wake")

        suite.expect(VirtualDisplaySleepPolicy.shouldDisconnectOnSleep(
            disconnectOnSleepEnabled: true, isActive: true, isMirrored: false
        ), "disconnects active virtual display on sleep when sleep protection is enabled")
        suite.expect(VirtualDisplaySleepPolicy.shouldDisconnectOnSleep(
            disconnectOnSleepEnabled: true, isActive: false, isMirrored: true
        ), "disconnects mirrored virtual display on sleep when sleep protection is enabled")
        suite.expect(!VirtualDisplaySleepPolicy.shouldDisconnectOnSleep(
            disconnectOnSleepEnabled: false, isActive: true, isMirrored: true
        ), "keeps virtual display attached on sleep when sleep protection is disabled")
        suite.expect(!VirtualDisplaySleepPolicy.shouldDisconnectOnSleep(
            disconnectOnSleepEnabled: true, isActive: false, isMirrored: false
        ), "does nothing on sleep when virtual display is already inactive")
        suite.expect(VirtualDisplaySleepPolicy.shouldReconnectOnWake(
            suspendedForSleep: true, activationMode: .alwaysOn, temporarilyDisconnected: false
        ), "reconnects suspended virtual display on wake when activation mode is active")
        suite.expect(!VirtualDisplaySleepPolicy.shouldReconnectOnWake(
            suspendedForSleep: true, activationMode: .alwaysOn, temporarilyDisconnected: true
        ), "respects user temporary disconnect pause across wake")
        suite.expect(!VirtualDisplaySleepPolicy.shouldReconnectOnWake(
            suspendedForSleep: true, activationMode: .off, temporarilyDisconnected: false
        ), "never reconnects on wake if activation mode is off")

        // MARK: - CSystemBridge Virtual Display Null-Safety & Runtime Probe

        suite.expect(macsuite_virtual_display_get_id(nil) == 0, "null virtual display handle returns ID 0")
        macsuite_virtual_display_destroy(nil)
        suite.expect(macsuite_virtual_display_is_supported(),
                     "CGVirtualDisplay private runtime bridge resolves cleanly on this macOS host")

        // MARK: - Recent Resolution Favorites Store & Partitioning (v1.26.4)

        var recentMap: [String: [DisplayModeRecentFavorite]] = [:]
        let fav1440 = DisplayModeRecentFavorite(logicalWidth: 2560, logicalHeight: 1440, isHiDPI: true)
        let fav1080 = DisplayModeRecentFavorite(logicalWidth: 1920, logicalHeight: 1080, isHiDPI: true)
        let favStd = DisplayModeRecentFavorite(logicalWidth: 1920, logicalHeight: 1080, isHiDPI: false)
        let favInvalid = DisplayModeRecentFavorite(logicalWidth: 320, logicalHeight: 240, isHiDPI: false)

        recentMap = DisplayModeRecentFavoritesStore.record(fav1440, for: "mon-1", in: recentMap)
        recentMap = DisplayModeRecentFavoritesStore.record(fav1080, for: "mon-1", in: recentMap)
        recentMap = DisplayModeRecentFavoritesStore.record(favStd, for: "mon-1", in: recentMap)
        recentMap = DisplayModeRecentFavoritesStore.record(favInvalid, for: "mon-1", in: recentMap)
        // Re-selecting fav1440 promotes it back to index 0 without duplicating
        recentMap = DisplayModeRecentFavoritesStore.record(fav1440, for: "mon-1", in: recentMap)
        suite.expect(recentMap["mon-1"] == [fav1440, favStd, fav1080],
                     "record maintains MRU order, deduplicates re-selected modes, and ignores invalid dimensions")

        // Cap per display at maxFavoritesPerDisplay (6)
        var cappedMap = recentMap
        for w in [1280, 1440, 1600, 1680, 2048, 3008, 3440] {
            cappedMap = DisplayModeRecentFavoritesStore.record(
                DisplayModeRecentFavorite(logicalWidth: w, logicalHeight: 1080, isHiDPI: true),
                for: "mon-cap",
                in: cappedMap
            )
        }
        suite.expect(cappedMap["mon-cap"]?.count == DisplayModeRecentFavoritesStore.maxFavoritesPerDisplay
                     && cappedMap["mon-cap"]?.first?.logicalWidth == 3440,
                     "per-display recent favorites are capped at \(DisplayModeRecentFavoritesStore.maxFavoritesPerDisplay) with newest first")

        // Bucket cap preserves virtualDisplayBucketKey and newly recorded bucket
        var manyBuckets: [String: [DisplayModeRecentFavorite]] = [
            DisplayModeRecentFavoritesStore.virtualDisplayBucketKey: [fav1440],
        ]
        for i in 0..<40 {
            manyBuckets = DisplayModeRecentFavoritesStore.record(
                fav1080,
                for: String(format: "mon-%02d", i),
                in: manyBuckets
            )
        }
        suite.expect(manyBuckets.count == DisplayModeRecentFavoritesStore.maxStoredDisplayBuckets
                     && manyBuckets[DisplayModeRecentFavoritesStore.virtualDisplayBucketKey] == [fav1440]
                     && manyBuckets["mon-39"] == [fav1080],
                     "stored display buckets stay bounded while preserving virtual display and active buckets")

        // Partition live choices: favorites strictly in MRU order at top, disjoint from others, union == choices
        let liveChoices = DisplayModeCatalog.distinctResolutionChoices(from: all, preferredHz: 120)
        let recentsForLive = [
            DisplayModeRecentFavorite(logicalWidth: 1920, logicalHeight: 1080, isHiDPI: true),
            DisplayModeRecentFavorite(logicalWidth: 9999, logicalHeight: 9999, isHiDPI: true), // unsupported/invalid
            DisplayModeRecentFavorite(logicalWidth: 2560, logicalHeight: 1440, isHiDPI: true),
        ]
        let partitioned = DisplayModeRecentFavoritesStore.partitionChoices(liveChoices, recentFavorites: recentsForLive)
        suite.expect(partitioned.favorites.map(\.resolutionKey) == ["1920x1080:hidpi", "2560x1440:hidpi"],
                     "partitionChoices places matching recent favorites in exact MRU order and skips unsupported entries")
        let favIDs = Set(partitioned.favorites.map(\.id))
        let otherIDs = Set(partitioned.others.map(\.id))
        suite.expect(favIDs.isDisjoint(with: otherIDs)
                     && partitioned.favorites.count + partitioned.others.count == liveChoices.count,
                     "partitionChoices produces disjoint favorites and others whose union equals all live choices")

        // Removal & JSON round-trip
        let afterRemove = DisplayModeRecentFavoritesStore.remove(resolutionKey: favStd.resolutionKey, for: "mon-1", in: recentMap)
        suite.expect(afterRemove["mon-1"] == [fav1440, fav1080], "remove deletes matching favorite from bucket")
        let encodedRecents = DisplayModeRecentFavoritesStore.encode(afterRemove)
        let decodedRecents = DisplayModeRecentFavoritesStore.decode(encodedRecents)
        suite.expect(decodedRecents == afterRemove, "recent resolution favorites JSON round-trips cleanly")
        suite.expect(DisplayModeRecentFavoritesStore.decode("not-valid-json").isEmpty,
                     "corrupt recent resolution favorites JSON decodes safely to empty dictionary")

        // Oversized decode preserves virtualDisplayBucketKey deterministically regardless of dictionary order
        var oversizedRawMap: [String: [DisplayModeRecentFavorite]] = [
            DisplayModeRecentFavoritesStore.virtualDisplayBucketKey: [fav1440],
        ]
        for i in 0..<45 {
            oversizedRawMap[String(format: "aaa-mon-%02d", i)] = [fav1080]
        }
        let decodedOversized = DisplayModeRecentFavoritesStore.decode(
            DisplayModeRecentFavoritesStore.encode(oversizedRawMap)
        )
        suite.expect(decodedOversized.count == DisplayModeRecentFavoritesStore.maxStoredDisplayBuckets
                     && decodedOversized[DisplayModeRecentFavoritesStore.virtualDisplayBucketKey] == [fav1440],
                     "decode preserves reserved virtual display bucket when trimming oversized maps")
    }
}
