// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum UniversalMouseControlTests {
    static func run(_ suite: TestSuite) {
        // 1. Per-device & per-app rule specificity: (device+app) > (app) > (device) > (global)
        let globalRule = MouseControlRule(control: .mouseButton(2), action: .closeWindowOrTab(mode: .closeTabOrWindow))
        let deviceRule = MouseControlRule(deviceNameFilter: "MX Master", control: .mouseButton(2), action: .missionControl)
        let appRule = MouseControlRule(appBundleID: "com.apple.Safari", control: .mouseButton(2), action: .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue))
        let bothRule = MouseControlRule(deviceNameFilter: "MX Master", appBundleID: "com.apple.Safari", control: .mouseButton(2), action: .windowLayout(actionRawValue: WindowLayoutAction.maximize.rawValue))
        let allRules = [globalRule, deviceRule, appRule, bothRule]

        suite.expect(MouseControlProfileSupport.matchRule(for: .mouseButton(2), frontmostBundleID: "com.apple.Safari", deviceName: "MX Master 3S", in: allRules)?.id == bothRule.id,
                     "device+app rule beats app-only, device-only, and global rules")
        suite.expect(MouseControlProfileSupport.matchRule(for: .mouseButton(2), frontmostBundleID: "com.apple.Safari", deviceName: "Generic Mouse", in: allRules)?.id == appRule.id,
                     "app-only rule beats global rule on other devices")
        suite.expect(MouseControlProfileSupport.matchRule(for: .mouseButton(2), frontmostBundleID: "com.apple.Notes", deviceName: "MX Master 3S", in: allRules)?.id == deviceRule.id,
                     "device-only rule beats global rule in other apps")
        suite.expect(MouseControlProfileSupport.matchRule(for: .mouseButton(2), frontmostBundleID: "com.apple.Notes", deviceName: "Generic Mouse", in: allRules)?.id == globalRule.id,
                     "global rule acts as fallback")

        // 2. Middle Click (button 2) ownership check coordinates with standard buttons
        let suiteName = "com.vorssaint.tests.mouse-control.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: AppFeature.mouseButtonShortcuts.availabilityKey)
        defaults.set(true, forKey: DefaultsKey.mouseButtonShortcutsEnabled)
        defaults.set(MouseControlProfileSupport.encodeRules([globalRule]), forKey: DefaultsKey.mouseControlRules)

        suite.expect(MouseControlProfileSupport.claimsStandardButton(2, defaults: defaults),
                     "claimsStandardButton recognizes Middle Click (button 2) when mapped")
        suite.expect(!MouseControlProfileSupport.claimsStandardButton(3, defaults: defaults),
                     "claimsStandardButton returns false for unmapped buttons")

        // 3. Continuous Thumb-Wheel Zoom Accumulator (accumulation, invert, direction flip, quiet reset, rate cap)
        var acc = ThumbWheelZoomAccumulator()
        let t0: UInt64 = 1_000_000_000
        suite.expect(acc.consume(horizontalDelta: 6, timestamp: t0, invertDirection: false, sensitivity: 1.0, maxStepsPerSecond: 10) == 0,
                     "sub-threshold horizontal tick accumulates without firing early")
        suite.expect(acc.consume(horizontalDelta: 6, timestamp: t0 + 10_000_000, invertDirection: false, sensitivity: 1.0, maxStepsPerSecond: 10) == 1,
                     "crossing baseThreshold emits +1 zoom step")
        // Within 100ms rate cap (10/s), fast extra ticks are suppressed
        suite.expect(acc.consume(horizontalDelta: 24, timestamp: t0 + 30_000_000, invertDirection: false, sensitivity: 1.0, maxStepsPerSecond: 10) == 0,
                     "rate cap suppresses burst events faster than maxStepsPerSecond")
        // After 110ms, direction reversal clears stale remainder and emits -1
        suite.expect(acc.consume(horizontalDelta: -12, timestamp: t0 + 120_000_000, invertDirection: false, sensitivity: 1.0, maxStepsPerSecond: 10) == -1,
                     "opposite wheel direction emits -1 zoom out after rate interval")
        // Invert direction flips sign
        suite.expect(acc.consume(horizontalDelta: 12, timestamp: t0 + 700_000_000, invertDirection: true, sensitivity: 1.0, maxStepsPerSecond: 10) == -1,
                     "invertDirection reverses positive horizontal scroll to -1 zoom out")

        let previewMethod = ThumbWheelZoomAccumulator.resolvedMethod(for: "com.apple.Preview", settings: ThumbWheelZoomSettings())
        let chromeMethod = ThumbWheelZoomAccumulator.resolvedMethod(for: "com.google.Chrome", settings: ThumbWheelZoomSettings())
        suite.expect(previewMethod == .pinchGesture && chromeMethod == .commandPlusMinus,
                     "automatic zoom chooses pinchGesture for Preview and commandPlusMinus for Chrome")

        // 4. Logitech HID++ 2.0 packet builder, response parser, CID transitions, and 45ms deduplicator
        let getFeat = LogitechHIDPPSupport.buildGetFeatureReport(deviceIndex: 0xFF, featureID: LogitechHIDPPSupport.reprogControlsV4FeatureID)
        suite.expect(getFeat.count == 20 && getFeat[0] == 0x11 && getFeat[4] == 0x1B && getFeat[5] == 0x04,
                     "buildGetFeatureReport encodes 20-byte long 0x11 report for 0x1B04 REPROG_CONTROLS_V4 (BLE + Bolt)")

        let featResp: [UInt8] = [0x10, 0xFF, 0x00, 0x0A, 0x09, 0x00, 0x00]
        suite.expect(LogitechHIDPPSupport.parseGetFeatureResponse(featResp, expectedDeviceIndex: 0xFF) == 0x09,
                     "parseGetFeatureResponse extracts feature index 0x09")

        let divertCmd = LogitechHIDPPSupport.buildSetCidReportingReport(deviceIndex: 0xFF, featureIndex: 0x09, cid: 0x00C4, divert: true)
        let restoreCmd = LogitechHIDPPSupport.buildSetCidReportingReport(deviceIndex: 0xFF, featureIndex: 0x09, cid: 0x00C4, divert: false)
        suite.expect(divertCmd.count == 20 && divertCmd[4] == 0x00 && divertCmd[5] == 0xC4 && divertCmd[6] == 0x03,
                     "buildSetCidReportingReport(divert:true) sets divert|dvalid (0x03)")
        suite.expect(restoreCmd[6] == 0x02,
                     "buildSetCidReportingReport(divert:false) sets dvalid with divert=0 (0x02) to restore firmware default")

        let divertedEvt: [UInt8] = [0x11, 0xFF, 0x09, 0x00, 0x00, 0xC4, 0x00, 0xC3, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        let parsedCIDs = LogitechHIDPPSupport.parseDivertedButtonsEvent(divertedEvt, expectedDeviceIndex: 0xFF, reprogFeatureIndex: 0x09)
        suite.expect(parsedCIDs == [0x00C4, 0x00C3], "parseDivertedButtonsEvent extracts pressed big-endian CIDs")

        let edge = LogitechHIDPPSupport.cidTransitions(previous: [0x00C4], current: [0x00C3])
        suite.expect(edge.pressed == [0x00C3] && edge.released == [0x00C4],
                     "cidTransitions computes exact rising and falling button edges")

        var dedup = HIDPPEventDeduplicator()
        let key = MouseInputControl.logitechCID(LogitechControlID.middleButton.rawValue).dedupKey
        suite.expect(key == MouseInputControl.mouseButton(2).dedupKey,
                     "overlapping Logitech CID 0x0052 shares dedup key with standard Middle Click button 2")
        suite.expect(dedup.shouldAccept(key: key, at: 1_000_000_000)
                     && !dedup.shouldAccept(key: key, at: 1_020_000_000)
                     && dedup.shouldAccept(key: key, at: 1_060_000_000),
                     "deduplicator suppresses duplicate events inside 45ms window and accepts afterwards")

        // 5. Generic public presets use standard mouse buttons only (zero Logitech HID++ CIDs)
        let prodPreset = MouseControlProfileSupport.presetRules(for: .multiButtonProductivity)
        suite.expect(prodPreset.enableThumbZoom
                     && prodPreset.rules.count == 4
                     && prodPreset.rules.allSatisfy({ $0.control.isStandardMouseControl }),
                     "multiButtonProductivity preset uses 4 standard mouse controls without Logitech CID takeover")

        // 6. v1.5.0 standard control classification & legacy mouseButtonShortcuts migration
        suite.expect(MouseInputControl.mouseButton(2).isStandardMouseControl
                     && MouseInputControl.sideWheelLeft.isStandardMouseControl
                     && MouseInputControl.sideWheelRight.isStandardMouseControl
                     && !MouseInputControl.logitechCID(0x00C3).isStandardMouseControl
                     && !MouseInputControl.hidButton(usagePage: 0x0C, usage: 0xE9, label: "Vol+").isStandardMouseControl,
                     "isStandardMouseControl separates standard CG buttons/side wheel from retired Logitech CID & raw HID")

        let legacyMap: [Int64: GlobalShortcut] = [
            3: GlobalShortcut(keyCode: 8, modifiers: [.command]),   // Back -> Cmd+C
            4: GlobalShortcut(keyCode: 9, modifiers: [.command]),   // Forward -> Cmd+V (already claimed below)
            MouseButtonShortcutSupport.sideWheelLeftInput: GlobalShortcut(keyCode: 30, modifiers: [.command]),
        ]
        let existingRule = MouseControlRule(control: .mouseButton(4), action: .missionControl, enabled: true)
        let disabledBackRule = MouseControlRule(control: .mouseButton(3), action: .missionControl, enabled: false)
        let migrated = MouseControlProfileSupport.migrateLegacyShortcuts(legacy: legacyMap, existingRules: [existingRule, disabledBackRule])
        suite.expect(migrated.count == 4
                     && migrated.contains(where: { $0.control == .mouseButton(4) && $0.action == .missionControl && $0.enabled })
                     && migrated.contains(where: { $0.control == .mouseButton(3) && $0.action == .sendShortcut(storageValue: "command:8") && $0.enabled })
                     && migrated.contains(where: { $0.control == .sideWheelLeft && $0.action == .sendShortcut(storageValue: "command:30") && $0.enabled }),
                     "migrateLegacyShortcuts migrates legacy shortcuts even if a disabled draft rule exists, while preserving enabled mouseControlRules priority")

        // One-time v1.5.0 defaults migration disables retired keyboardMapperHIDEnabled and migrates mouse shortcuts idempotently
        let migSuiteName = "com.vorssaint.tests.v150-mig.\(UUID().uuidString)"
        let migDefaults = UserDefaults(suiteName: migSuiteName)!
        defer { migDefaults.removePersistentDomain(forName: migSuiteName) }
        migDefaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        migDefaults.set(["3": "command:8"], forKey: DefaultsKey.mouseButtonShortcuts)
        Defaults.migrateV150CompanionArchitecture(in: migDefaults)
        let migratedRules = MouseControlProfileSupport.decodeRules(migDefaults.data(forKey: DefaultsKey.mouseControlRules))
        suite.expect(!migDefaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled)
                     && migDefaults.bool(forKey: DefaultsKey.v150CompanionMigrated)
                     && migratedRules.count == 1
                     && migratedRules[0].control == .mouseButton(3)
                     && (migDefaults.dictionary(forKey: DefaultsKey.mouseButtonShortcuts) as? [String: String])?["3"] == "command:8",
                     "migrateV150CompanionArchitecture disables retired HID remapping, migrates legacy mouse rules, and keeps legacy dict read-only")

        // Corrupt/unreadable existing mouseControlRules blob must NEVER be overwritten during v1.5.0 migration.
        let corruptSuiteName = "com.vorssaint.tests.v150-corrupt.\(UUID().uuidString)"
        let corruptDefaults = UserDefaults(suiteName: corruptSuiteName)!
        defer { corruptDefaults.removePersistentDomain(forName: corruptSuiteName) }
        let rawBlob = Data("{\"futureSchema\":true}".utf8)
        corruptDefaults.set(rawBlob, forKey: DefaultsKey.mouseControlRules)
        corruptDefaults.set(["3": "command:8"], forKey: DefaultsKey.mouseButtonShortcuts)
        Defaults.migrateV150CompanionArchitecture(in: corruptDefaults)
        suite.expect(corruptDefaults.data(forKey: DefaultsKey.mouseControlRules) == rawBlob
                     && !corruptDefaults.bool(forKey: DefaultsKey.v150CompanionMigrated),
                     "migrateV150CompanionArchitecture preserves unreadable mouseControlRules data without overwriting it")
    }
}
