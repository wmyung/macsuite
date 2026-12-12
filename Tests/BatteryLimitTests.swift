// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum BatteryLimitTests {
    static func run(_ suite: TestSuite) {
        // MARK: Configuration sanitization & validation
        let defaultCfg = BatteryLimitConfiguration.default
        suite.expect(defaultCfg.limitPercent == 80, "default charge limit is 80%")
        suite.expect(defaultCfg.hysteresisPercent == 5, "default hysteresis is 5%")
        suite.expect(defaultCfg.resumePercent == 75, "default resume threshold is 75%")
        suite.expect(BatteryLimitPolicy.validConfiguration(defaultCfg), "default config is valid")

        let outOfRangeLow = BatteryLimitConfiguration(
            enabled: true, limitPercent: 20, hysteresisPercent: -5, controlMagSafeLED: true, mode: .maintain
        )
        suite.expect(!BatteryLimitPolicy.validConfiguration(outOfRangeLow), "20% limit is rejected by validation")
        suite.expect(outOfRangeLow.sanitized.limitPercent == 50, "sanitized clamps low limit to 50%")
        suite.expect(outOfRangeLow.sanitized.hysteresisPercent == 0, "sanitized clamps negative hysteresis to 0%")

        let outOfRangeHigh = BatteryLimitConfiguration(
            enabled: true, limitPercent: 99, hysteresisPercent: 30, controlMagSafeLED: false, mode: .forceDischarge
        )
        suite.expect(!BatteryLimitPolicy.validConfiguration(outOfRangeHigh), "99% limit is rejected by validation")
        suite.expect(outOfRangeHigh.sanitized.limitPercent == 95, "sanitized clamps high limit to 95%")
        suite.expect(outOfRangeHigh.sanitized.hysteresisPercent == 20, "sanitized clamps high hysteresis to 20%")

        let disabledDischarge = BatteryLimitConfiguration(
            enabled: false, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .forceDischarge
        )
        suite.expect(disabledDischarge.sanitized.mode == .maintain, "disabled config forces mode back to maintain")

        // MARK: Policy state machine
        let maintain80 = BatteryLimitConfiguration(
            enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .maintain
        )

        // Reaching or exceeding 80% inhibits charging
        let atCap = BatteryLimitPolicy.decideAction(
            config: maintain80, currentPercent: 80, externalConnected: true,
            currentlyInhibiting: false, currentlyDischarging: false
        )
        suite.expect(atCap.action == .inhibitCharging && atCap.nextMode == .maintain,
                     "at 80% limit pauses charging")

        // Deadband (76%..79%) preserves current inhibit state (hysteresis)
        let inDeadband = BatteryLimitPolicy.decideAction(
            config: maintain80, currentPercent: 78, externalConnected: true,
            currentlyInhibiting: true, currentlyDischarging: false
        )
        suite.expect(inDeadband.action == .noChange && inDeadband.nextMode == .maintain,
                     "inside hysteresis deadband preserves state without thrashing")

        // Dropping to resume threshold (75%) resumes charging
        let atResume = BatteryLimitPolicy.decideAction(
            config: maintain80, currentPercent: 75, externalConnected: true,
            currentlyInhibiting: true, currentlyDischarging: false
        )
        suite.expect(atResume.action == .allowCharging && atResume.nextMode == .maintain,
                     "at 75% resume threshold re-enables charging")

        // Disabled config makes no periodic writes (avoids fighting third-party limiters)
        let disabledDecision = BatteryLimitPolicy.decideAction(
            config: disabledDischarge, currentPercent: 90, externalConnected: true,
            currentlyInhibiting: true, currentlyDischarging: true
        )
        suite.expect(disabledDecision.action == .noChange && disabledDecision.nextMode == .maintain,
                     "disabled policy stays idle on periodic ticks")

        // Top-up to 100% allows charging below 100 and auto-returns to maintain at 100
        let topUp = BatteryLimitConfiguration(
            enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .topUpToFull
        )
        let topUpMid = BatteryLimitPolicy.decideAction(
            config: topUp, currentPercent: 92, externalConnected: true,
            currentlyInhibiting: false, currentlyDischarging: false
        )
        suite.expect(topUpMid.action == .allowCharging && topUpMid.nextMode == .topUpToFull,
                     "top-up keeps charging at 92%")
        let topUpFull = BatteryLimitPolicy.decideAction(
            config: topUp, currentPercent: 100, externalConnected: true,
            currentlyInhibiting: false, currentlyDischarging: false
        )
        suite.expect(topUpFull.action == .inhibitCharging && topUpFull.nextMode == .maintain,
                     "top-up auto-returns to maintain mode at 100%")

        // Force discharge runs above target and stops immediately at target or hard 15% floor
        let forceDischarge = BatteryLimitConfiguration(
            enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .forceDischarge
        )
        let dischargeAbove = BatteryLimitPolicy.decideAction(
            config: forceDischarge, currentPercent: 90, externalConnected: true,
            currentlyInhibiting: false, currentlyDischarging: false
        )
        suite.expect(dischargeAbove.action == .forceDischarge && dischargeAbove.nextMode == .forceDischarge,
                     "force discharge activates above limit when plugged in")

        let dischargeReached = BatteryLimitPolicy.decideAction(
            config: forceDischarge, currentPercent: 80, externalConnected: true,
            currentlyInhibiting: false, currentlyDischarging: true
        )
        suite.expect(dischargeReached.action == .inhibitCharging && dischargeReached.nextMode == .maintain,
                     "force discharge stops and holds limit once target reached")

        let dischargeFloor = BatteryLimitPolicy.decideAction(
            config: forceDischarge, currentPercent: 15, externalConnected: true,
            currentlyInhibiting: false, currentlyDischarging: true
        )
        suite.expect(dischargeFloor.action == .allowCharging && dischargeFloor.nextMode == .maintain,
                     "hard 15% safety floor cancels force discharge and restores charging")

        let dischargeUnplugged = BatteryLimitPolicy.decideAction(
            config: forceDischarge, currentPercent: 90, externalConnected: false,
            currentlyInhibiting: false, currentlyDischarging: true
        )
        suite.expect(dischargeUnplugged.nextMode == .maintain,
                     "unplugging exits force discharge mode cleanly")

        // MARK: MagSafe LED mapping
        suite.expect(BatteryLimitPolicy.desiredLEDColor(
            config: maintain80, action: .inhibitCharging, currentlyInhibiting: false, currentlyDischarging: false
        ) == .green, "inhibit charging shows green MagSafe LED")
        suite.expect(BatteryLimitPolicy.desiredLEDColor(
            config: maintain80, action: .allowCharging, currentlyInhibiting: true, currentlyDischarging: false
        ) == .orange, "charging shows orange MagSafe LED")
        suite.expect(BatteryLimitPolicy.desiredLEDColor(
            config: maintain80, action: .forceDischarge, currentlyInhibiting: false, currentlyDischarging: false
        ) == .off, "force discharge turns MagSafe LED off")
        var noLED = maintain80
        noLED.controlMagSafeLED = false
        suite.expect(BatteryLimitPolicy.desiredLEDColor(
            config: noLED, action: .inhibitCharging, currentlyInhibiting: true, currentlyDischarging: false
        ) == .auto, "disabled MagSafe LED control restores auto")

        // MARK: Whitelisted SMC byte codecs
        let chteInhibit = BatteryLimitPolicy.chargingBytes(family: .tahoeCHTE, inhibit: true)
        suite.expect(chteInhibit.count == 1 && chteInhibit[0].key == "CHTE" && chteInhibit[0].bytes == [0x01, 0x00, 0x00, 0x00],
                     "CHTE inhibit payload is 4-byte 0x01000000")
        suite.expect(BatteryLimitPolicy.isChargingInhibited(family: .tahoeCHTE, bytes: [0x01, 0x00, 0x00, 0x00]) == true,
                     "CHTE inhibit readback decodes true")
        suite.expect(BatteryLimitPolicy.isChargingInhibited(family: .tahoeCHTE, bytes: [0x00, 0x00, 0x00, 0x00]) == false,
                     "CHTE allow readback decodes false")
        suite.expect(BatteryLimitPolicy.isChargingInhibited(family: .tahoeCHTE, bytes: [0x01]) == nil,
                     "CHTE rejects wrong byte length")

        let ch0bInhibit = BatteryLimitPolicy.chargingBytes(family: .legacyCH0B, inhibit: true)
        suite.expect(ch0bInhibit.map(\.key) == ["CH0B", "CH0C"] && ch0bInhibit[0].bytes == [0x02],
                     "legacy CH0B/CH0C inhibit payload is 0x02")
        suite.expect(BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: [0x02]) == true,
                     "CH0B inhibit readback decodes true")
        suite.expect(BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: [0x00]) == false,
                     "CH0B allow readback decodes false")

        suite.expect(BatteryLimitPolicy.dischargeBytes(family: .chie, forceDischarge: true).first?.bytes == [0x08],
                     "CHIE force discharge payload is 0x08")
        suite.expect(BatteryLimitPolicy.dischargeBytes(family: .ch0j, forceDischarge: true).first?.bytes == [0x01],
                     "CH0J force discharge payload is 0x01")
        suite.expect(BatteryLimitPolicy.dischargeBytes(family: .ch0i, forceDischarge: true).first?.bytes == [0x01],
                     "CH0I force discharge payload is 0x01")
        suite.expect(BatteryLimitPolicy.magSafeLEDBytes(color: .green) == [0x03], "ACLC green is 0x03")
        suite.expect(BatteryLimitPolicy.magSafeLEDBytes(color: .orange) == [0x04], "ACLC orange is 0x04")
        suite.expect(BatteryLimitPolicy.magSafeLEDBytes(color: .auto) == [0x00], "ACLC auto is 0x00")

        // MARK: IPC serialization round-trip
        let encoded = BatteryLimitIPC.encode(maintain80)
        suite.expect(encoded != nil, "BatteryLimitIPC encodes valid configuration")
        if let encoded {
            suite.expect(BatteryLimitIPC.decodeConfiguration(encoded) == maintain80,
                         "BatteryLimitIPC decodes identical configuration")
        }
        let oversized = Data(repeating: 0x20, count: BatteryLimitIPC.maxPayloadBytes + 1)
        suite.expect(BatteryLimitIPC.decodeConfiguration(oversized) == nil,
                     "BatteryLimitIPC rejects oversized payload")

        // MARK: Conflict detector
        let conflicts = BatteryLimitConflictDetector.detect(
            runningBundleIDs: ["co.palokaj.battery", "com.apphousekitchen.aldente-pro"],
            fileExists: { _ in false }
        )
        suite.expect(conflicts.contains("battery (actuallymentor)") && conflicts.contains("AlDente"),
                     "conflict detector identifies competing battery limiters by bundle ID")
        let plistConflict = BatteryLimitConflictDetector.detect(
            runningBundleIDs: [],
            fileExists: { $0.hasSuffix("Library/LaunchAgents/battery.plist") }
        )
        suite.expect(plistConflict == ["battery (actuallymentor)"],
                     "conflict detector detects background battery.plist launch agent")

        // MARK: Heat Protection (hysteresis + cancelling force discharge)
        let hotCharging = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 60,
            externalConnected: true,
            currentlyInhibiting: false,
            currentlyDischarging: false,
            batteryTemperatureC: 39.0,
            previouslyHeatPaused: false,
            nowEpoch: 1000
        )
        suite.expect(hotCharging.action == .inhibitCharging && hotCharging.heatProtectionActive,
                     "heat protection inhibits charging when temp >= maxCelsius (38C)")

        let coolingDeadband = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 60,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: 37.0,
            previouslyHeatPaused: true,
            nowEpoch: 1030
        )
        suite.expect(coolingDeadband.action == .inhibitCharging && coolingDeadband.heatProtectionActive,
                     "heat protection stays paused inside 2C cooling deadband (37C > 36C)")

        let cooledDown = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 60,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: 35.5,
            previouslyHeatPaused: true,
            nowEpoch: 1060
        )
        suite.expect(cooledDown.action == .allowCharging && !cooledDown.heatProtectionActive,
                     "heat protection resumes charging once cooled below 36C")

        let unreadableWhileHot = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 60,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: nil,
            previouslyHeatPaused: true,
            nowEpoch: 1090
        )
        suite.expect(unreadableWhileHot.action == .inhibitCharging && unreadableWhileHot.heatProtectionActive,
                     "heat protection stays paused (fail-safe) if temperature sensor briefly returns nil")

        let hotDischarge = BatteryLimitPolicy.evaluate(
            config: BatteryLimitConfiguration(enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .forceDischarge),
            currentPercent: 90,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: true,
            batteryTemperatureC: 40.0,
            previouslyHeatPaused: false,
            nowEpoch: 1000
        )
        suite.expect(hotDischarge.action == .inhibitCharging && hotDischarge.nextMode == .maintain && hotDischarge.heatProtectionActive,
                     "heat protection cancels force discharge immediately when battery overheats")

        // MARK: Scheduled daily Top-Up
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let scheduledCfg = BatteryLimitConfiguration(
            enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .maintain,
            scheduledTopUpEnabled: true, scheduledTopUpMinutes: 7 * 60, lastScheduledTopUpDay: nil
        )
        let at0703 = cal.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 7, minute: 3))!
        let trig = BatteryLimitPolicy.shouldTriggerScheduledTopUp(config: scheduledCfg, now: at0703, calendar: cal)
        suite.expect(trig.shouldTrigger && trig.dayKey == "2026-11-27",
                     "scheduled Top-Up triggers inside the 10-minute window")
        var alreadyRanCfg = scheduledCfg
        alreadyRanCfg.lastScheduledTopUpDay = "2026-11-27"
        suite.expect(!BatteryLimitPolicy.shouldTriggerScheduledTopUp(config: alreadyRanCfg, now: at0703, calendar: cal).shouldTrigger,
                     "scheduled Top-Up never re-triggers on the same day")

        // MARK: 4-Stage Calibration State Machine
        let calStep1 = BatteryLimitConfiguration(enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .calibrationChargeFirst)
        let toStep2 = BatteryLimitPolicy.evaluate(config: calStep1, currentPercent: 100, externalConnected: true, currentlyInhibiting: false, currentlyDischarging: false, batteryTemperatureC: 30, previouslyHeatPaused: false, nowEpoch: 100)
        suite.expect(toStep2.nextMode == .calibrationDischarge && toStep2.action == .forceDischarge,
                     "calibration step 1->2 starts discharge at 100%")

        let calStep2 = BatteryLimitConfiguration(enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .calibrationDischarge)
        let toStep3 = BatteryLimitPolicy.evaluate(config: calStep2, currentPercent: 15, externalConnected: true, currentlyInhibiting: true, currentlyDischarging: true, batteryTemperatureC: 30, previouslyHeatPaused: false, nowEpoch: 500)
        suite.expect(toStep3.nextMode == .calibrationChargeFinal && toStep3.action == .allowCharging,
                     "calibration step 2->3 stops discharge at 15% safety floor and charges back to 100%")

        let calStep3 = BatteryLimitConfiguration(enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .calibrationChargeFinal)
        let toStep4 = BatteryLimitPolicy.evaluate(config: calStep3, currentPercent: 100, externalConnected: true, currentlyInhibiting: false, currentlyDischarging: false, batteryTemperatureC: 30, previouslyHeatPaused: false, nowEpoch: 1000)
        suite.expect(toStep4.nextMode == .calibrationHoldFull && toStep4.calibrationHoldStartedEpoch == 1000,
                     "calibration step 3->4 starts 1-hour 100% hold timer")

        let calStep4 = BatteryLimitConfiguration(enabled: true, limitPercent: 80, hysteresisPercent: 5, controlMagSafeLED: true, mode: .calibrationHoldFull, calibrationHoldStartedEpoch: 1000)
        let holdDone = BatteryLimitPolicy.evaluate(config: calStep4, currentPercent: 100, externalConnected: true, currentlyInhibiting: false, currentlyDischarging: false, batteryTemperatureC: 30, previouslyHeatPaused: false, nowEpoch: 1000 + 3600)
        suite.expect(holdDone.nextMode == .maintain && holdDone.action == .inhibitCharging,
                     "calibration step 4 completes after 1 hour and returns to 80% maintain")

        // MARK: v1.14.0 Helper Registration & LaunchDaemon Fallback Support
        suite.expect(BatteryLimitHelperSupport.isUnstableInstallLocation("/Volumes/MacSuite/MacSuite.app")
                     && BatteryLimitHelperSupport.isUnstableInstallLocation("/private/var/folders/xx/AppTranslocation/abc/MacSuite.app")
                     && !BatteryLimitHelperSupport.isUnstableInstallLocation("/Applications/MacSuite.app"),
                     "detects DMG/AppTranslocation paths as unstable while allowing /Applications/MacSuite.app")

        let resNative = BatteryLimitHelperSupport.resolveEffectiveStatus(
            native: .enabled, legacyPlistExists: false, legacyStatus: nil, launchdJobLoaded: false, bundledHelperExists: true
        )
        let resFallback = BatteryLimitHelperSupport.resolveEffectiveStatus(
            native: .notFound, legacyPlistExists: true, legacyStatus: .notRegistered, launchdJobLoaded: true, bundledHelperExists: true
        )
        let resNotFoundRecoverable = BatteryLimitHelperSupport.resolveEffectiveStatus(
            native: .notFound, legacyPlistExists: false, legacyStatus: nil, launchdJobLoaded: false, bundledHelperExists: true
        )
        suite.expect(resNative.status == .enabled && !resNative.usesFallback
                     && resFallback.status == .enabled && resFallback.usesFallback
                     && resNotFoundRecoverable.status == .notRegistered,
                     "resolveEffectiveStatus supports native SMAppService, loaded fallback LaunchDaemon, and recovers .notFound when bundled helper exists")

        let plist = BatteryLimitHelperSupport.buildFallbackLaunchDaemonPlist(
            helperID: "com.wmyung.macsuite.battery-limit",
            executablePath: "/Library/PrivilegedHelperTools/com.wmyung.macsuite.battery-limit"
        )
        suite.expect(plist?.contains("<string>com.wmyung.macsuite.battery-limit</string>") == true
                     && plist?.contains("/Library/PrivilegedHelperTools/com.wmyung.macsuite.battery-limit") == true
                     && BatteryLimitHelperSupport.buildFallbackLaunchDaemonPlist(helperID: "bad;rm -rf /", executablePath: "/tmp/x") == nil,
                     "generates valid fallback LaunchDaemon plist and rejects unsafe helper identifiers")

        let installCmd = BatteryLimitHelperSupport.buildAdminInstallCommand(
            helperID: "com.wmyung.macsuite.battery-limit",
            plistName: "com.wmyung.macsuite.battery-limit.plist",
            bundledHelperPath: "/Applications/MacSuite.app/Contents/Library/LaunchServices/com.wmyung.macsuite.battery-limit",
            helperCodeRequirement: #"identifier "com.wmyung.macsuite.battery-limit" and certificate leaf = H"0123456789abcdef0123456789abcdef01234567""#
        )
        let uninstallCmd = BatteryLimitHelperSupport.buildAdminUninstallCommand(
            helperID: "com.wmyung.macsuite.battery-limit",
            plistName: "com.wmyung.macsuite.battery-limit.plist"
        )
        suite.expect(installCmd?.contains("/usr/bin/codesign -v --strict -R='") == true
                     && installCmd?.contains("/usr/bin/plutil -lint -s") == true
                     && installCmd?.contains("/bin/launchctl bootstrap system") == true
                     && installCmd?.contains("/Library/PrivilegedHelperTools/com.wmyung.macsuite.battery-limit") == true
                     && uninstallCmd?.contains("/bin/launchctl bootout") == true
                     && BatteryLimitHelperSupport.buildAdminInstallCommand(
                         helperID: "com.wmyung.macsuite.battery-limit",
                         plistName: "wrong.plist",
                         bundledHelperPath: "/a",
                         helperCodeRequirement: "identifier \"x\""
                     ) == nil
                     && BatteryLimitHelperSupport.buildAdminInstallCommand(
                         helperID: "com.wmyung.macsuite.battery-limit",
                         plistName: "com.wmyung.macsuite.battery-limit.plist",
                         bundledHelperPath: "/a",
                         helperCodeRequirement: "   "
                     ) == nil,
                     "builds root-verified codesign/plutil install & uninstall commands without user temp plists and rejects invalid inputs")

        // MARK: v1.14.2 Sleep/Wake Hysteresis Latch & Idle-Sleep Assertion Policy
        var holding80 = maintain80
        holding80.holdingAtLimit = true
        let postSleepReset = BatteryLimitPolicy.evaluate(
            config: holding80,
            currentPercent: 78,
            externalConnected: true,
            currentlyInhibiting: false,
            currentlyDischarging: false,
            batteryTemperatureC: 30,
            previouslyHeatPaused: false,
            nowEpoch: 2000
        )
        suite.expect(postSleepReset.action == .inhibitCharging && postSleepReset.nextHoldingAtLimit,
                     "holdingAtLimit latch immediately re-inhibits charging inside hysteresis deadband if SMC reset during sleep")

        let dropToResume = BatteryLimitPolicy.evaluate(
            config: holding80,
            currentPercent: 75,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: 30,
            previouslyHeatPaused: false,
            nowEpoch: 2030
        )
        suite.expect(dropToResume.action == .allowCharging && !dropToResume.nextHoldingAtLimit,
                     "dropping to resume threshold clears holdingAtLimit latch and resumes charging")

        let heatRecoverInDeadband = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 78,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: 35.0,
            previouslyHeatPaused: true,
            nowEpoch: 2060
        )
        suite.expect(heatRecoverInDeadband.action == .allowCharging && !heatRecoverInDeadband.nextHoldingAtLimit,
                     "recovering from heat protection inside deadband resumes charging without falsely latching holdingAtLimit")

        let sleepGuardMidBand = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 77,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: 30.0,
            previouslyHeatPaused: false,
            nowEpoch: 2070,
            inhibitedBySleepGuard: false
        )
        let sleepGuardReleased = BatteryLimitPolicy.evaluate(
            config: maintain80,
            currentPercent: 77,
            externalConnected: true,
            currentlyInhibiting: true,
            currentlyDischarging: false,
            batteryTemperatureC: 30.0,
            previouslyHeatPaused: false,
            nowEpoch: 2100,
            inhibitedBySleepGuard: true
        )
        suite.expect(!sleepGuardMidBand.nextHoldingAtLimit
                     && sleepGuardReleased.action == .allowCharging
                     && !sleepGuardReleased.nextHoldingAtLimit,
                     "temporary pre-sleep/DarkWake inhibit below cap never latches holdingAtLimit and resumes charging after post-wake hold")

        suite.expect(BatteryLimitPolicy.shouldInhibitBeforeSleep(config: holding80, currentPercent: 78, currentlyInhibiting: false)
                     && BatteryLimitPolicy.shouldInhibitBeforeSleep(config: maintain80, currentPercent: 80, currentlyInhibiting: false)
                     && BatteryLimitPolicy.shouldInhibitBeforeSleep(config: maintain80, currentPercent: 79, currentlyInhibiting: false)
                     && BatteryLimitPolicy.shouldInhibitBeforeSleep(config: maintain80, currentPercent: 60, currentlyInhibiting: false)
                     && !BatteryLimitPolicy.shouldInhibitBeforeSleep(config: topUp, currentPercent: 90, currentlyInhibiting: false),
                     "shouldInhibitBeforeSleep unconditionally inhibits charging before sleep in maintain mode (even below cap) while allowing top-up")

        suite.expect(BatteryLimitPolicy.shouldLatchHoldingAtLimitBeforeSleep(config: maintain80, currentPercent: 80)
                     && BatteryLimitPolicy.shouldLatchHoldingAtLimitBeforeSleep(config: holding80, currentPercent: 78)
                     && !BatteryLimitPolicy.shouldLatchHoldingAtLimitBeforeSleep(config: maintain80, currentPercent: 60),
                     "shouldLatchHoldingAtLimitBeforeSleep only latches holdingAtLimit when at/above cap or already holding")

        // MARK: v1.14.3 charlie0129/batt Firmware bfF0/bfD0/bfE0 & Sleep/DarkWake/Missed-Loop Guards
        let bf80 = BatteryLimitPolicy.firmwareLimitBytes(percent: 80)
        let bf75 = BatteryLimitPolicy.firmwareLimitBytes(percent: 75)
        suite.expect(bf80 == [0x50, 0x00, 0x00, 0x00]
                     && BatteryLimitPolicy.decodeFirmwareLimitPercent(bf80) == 80
                     && BatteryLimitPolicy.decodeFirmwareLimitPercent(bf75) == 75
                     && BatteryLimitPolicy.decodeFirmwareLimitPercent([0x65, 0x00, 0x00, 0x00]) == nil
                     && BatteryLimitPolicy.firmwareActivationBytes(active: true) == [0x02]
                     && BatteryLimitPolicy.firmwareActivationBytes(active: false) == [0x00]
                     && BatteryLimitPolicy.isChargingInhibited(family: .firmwareBF, bytes: [0x02]) == true
                     && BatteryLimitPolicy.isChargingInhibited(family: .firmwareBF, bytes: [0x00]) == false,
                     "firmware bfF0/bfD0/bfE0 little-endian codecs and activation flags round-trip accurately")

        suite.expect(!BatteryLimitPolicy.hasMissedLoops(timestamps: [100, 110, 120], now: 130)
                     && BatteryLimitPolicy.hasMissedLoops(timestamps: [100, 110, 120], now: 155)
                     && BatteryLimitPolicy.hasMissedLoops(timestamps: [100, 140, 150], now: 160),
                     "hasMissedLoops detects silent sleep or DarkWake gaps exceeding 1.8x the 10s loop interval")

        suite.expect(BatteryLimitPolicy.applySleepWakeGuard(action: .allowCharging, mode: .maintain, isInPreSleepHold: true, isInDarkWake: false, postWakeHoldRemainingTicks: 0, missedLoopDetected: false) == .inhibitCharging
                     && BatteryLimitPolicy.applySleepWakeGuard(action: .allowCharging, mode: .maintain, isInPreSleepHold: false, isInDarkWake: true, postWakeHoldRemainingTicks: 0, missedLoopDetected: false) == .inhibitCharging
                     && BatteryLimitPolicy.applySleepWakeGuard(action: .allowCharging, mode: .maintain, isInPreSleepHold: false, isInDarkWake: false, postWakeHoldRemainingTicks: 2, missedLoopDetected: false) == .inhibitCharging
                     && BatteryLimitPolicy.applySleepWakeGuard(action: .noChange, mode: .maintain, isInPreSleepHold: false, isInDarkWake: false, postWakeHoldRemainingTicks: 0, missedLoopDetected: true) == .inhibitCharging
                     && BatteryLimitPolicy.applySleepWakeGuard(action: .allowCharging, mode: .maintain, isInPreSleepHold: false, isInDarkWake: false, postWakeHoldRemainingTicks: 0, missedLoopDetected: false) == .allowCharging
                     && BatteryLimitPolicy.applySleepWakeGuard(action: .allowCharging, mode: .topUpToFull, isInPreSleepHold: false, isInDarkWake: false, postWakeHoldRemainingTicks: 3, missedLoopDetected: false) == .allowCharging,
                     "applySleepWakeGuard blocks allowCharging across pre-sleep, DarkWake, post-wake, and missed-loop windows in maintain mode")

        suite.expect(BatteryLimitPolicy.shouldCancelIdleSystemSleep(config: maintain80, currentPercent: 70, externalConnected: true, isCharging: false, holdingAtLimit: false, heatProtectionActive: false, postWakeHoldRemainingTicks: 2)
                     && !BatteryLimitPolicy.shouldCancelIdleSystemSleep(config: maintain80, currentPercent: 80, externalConnected: true, isCharging: false, holdingAtLimit: true, heatProtectionActive: false, postWakeHoldRemainingTicks: 2),
                     "shouldCancelIdleSystemSleep cancels idle sleep during active charging or post-wake stabilization below cap")

        let battConflict = BatteryLimitConflictDetector.detect(
            runningBundleIDs: [],
            fileExists: { $0 == "/Library/LaunchDaemons/cc.chl.batt.plist" }
        )
        suite.expect(battConflict == ["batt"],
                     "BatteryLimitConflictDetector detects system-level batt LaunchDaemon conflict")

        suite.expect(BatteryLimitPolicy.shouldHoldChargingSleepAssertion(config: maintain80, currentPercent: 65, externalConnected: true, isCharging: true, holdingAtLimit: false, heatProtectionActive: false)
                     && !BatteryLimitPolicy.shouldHoldChargingSleepAssertion(config: maintain80, currentPercent: 65, externalConnected: true, isCharging: false, holdingAtLimit: false, heatProtectionActive: false)
                     && !BatteryLimitPolicy.shouldHoldChargingSleepAssertion(config: maintain80, currentPercent: 65, externalConnected: true, isCharging: true, holdingAtLimit: false, heatProtectionActive: true)
                     && !BatteryLimitPolicy.shouldHoldChargingSleepAssertion(config: maintain80, currentPercent: 80, externalConnected: true, isCharging: true, holdingAtLimit: true, heatProtectionActive: false)
                     && !BatteryLimitPolicy.shouldHoldChargingSleepAssertion(config: maintain80, currentPercent: 65, externalConnected: false, isCharging: false, holdingAtLimit: false, heatProtectionActive: false),
                     "shouldHoldChargingSleepAssertion prevents idle sleep only while plugged in, actively charging below cap, and not heat-paused")

        var daemonDrifted = maintain80
        daemonDrifted.limitPercent = 90
        var daemonModeOnly = maintain80
        daemonModeOnly.mode = .topUpToFull
        daemonModeOnly.holdingAtLimit = true
        suite.expect(BatteryLimitPolicy.requiresReapplyOnSync(appConfig: maintain80, daemonConfig: daemonDrifted)
                     && !BatteryLimitPolicy.requiresReapplyOnSync(appConfig: maintain80, daemonConfig: daemonModeOnly),
                     "requiresReapplyOnSync detects user config drift without overwriting daemon-owned runtime state")
    }
}
