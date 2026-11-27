// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum BatteryLimitMode: String, Codable, Equatable, CaseIterable {
    case maintain
    case topUpToFull
    case forceDischarge
    case calibrationChargeFirst
    case calibrationDischarge
    case calibrationChargeFinal
    case calibrationHoldFull

    var isCalibration: Bool {
        switch self {
        case .calibrationChargeFirst, .calibrationDischarge, .calibrationChargeFinal, .calibrationHoldFull:
            return true
        case .maintain, .topUpToFull, .forceDischarge:
            return false
        }
    }

    var requiresForceDischarge: Bool {
        self == .forceDischarge || self == .calibrationDischarge
    }
}

struct BatteryLimitConfiguration: Codable, Equatable {
    var enabled: Bool
    var limitPercent: Int
    var hysteresisPercent: Int
    var controlMagSafeLED: Bool
    var mode: BatteryLimitMode
    var heatProtectionEnabled: Bool
    var heatProtectionMaxCelsius: Int
    var scheduledTopUpEnabled: Bool
    var scheduledTopUpMinutes: Int
    var lastScheduledTopUpDay: String?
    var calibrationHoldStartedEpoch: TimeInterval?

    init(
        enabled: Bool,
        limitPercent: Int,
        hysteresisPercent: Int,
        controlMagSafeLED: Bool,
        mode: BatteryLimitMode,
        heatProtectionEnabled: Bool = true,
        heatProtectionMaxCelsius: Int = BatteryLimitPolicy.defaultHeatMaxCelsius,
        scheduledTopUpEnabled: Bool = false,
        scheduledTopUpMinutes: Int = BatteryLimitPolicy.defaultScheduledTopUpMinutes,
        lastScheduledTopUpDay: String? = nil,
        calibrationHoldStartedEpoch: TimeInterval? = nil
    ) {
        self.enabled = enabled
        self.limitPercent = limitPercent
        self.hysteresisPercent = hysteresisPercent
        self.controlMagSafeLED = controlMagSafeLED
        self.mode = mode
        self.heatProtectionEnabled = heatProtectionEnabled
        self.heatProtectionMaxCelsius = heatProtectionMaxCelsius
        self.scheduledTopUpEnabled = scheduledTopUpEnabled
        self.scheduledTopUpMinutes = scheduledTopUpMinutes
        self.lastScheduledTopUpDay = lastScheduledTopUpDay
        self.calibrationHoldStartedEpoch = calibrationHoldStartedEpoch
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        limitPercent = try c.decodeIfPresent(Int.self, forKey: .limitPercent) ?? BatteryLimitPolicy.defaultLimit
        hysteresisPercent = try c.decodeIfPresent(Int.self, forKey: .hysteresisPercent) ?? BatteryLimitPolicy.defaultHysteresis
        controlMagSafeLED = try c.decodeIfPresent(Bool.self, forKey: .controlMagSafeLED) ?? true
        mode = try c.decodeIfPresent(BatteryLimitMode.self, forKey: .mode) ?? .maintain
        heatProtectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .heatProtectionEnabled) ?? true
        heatProtectionMaxCelsius = try c.decodeIfPresent(Int.self, forKey: .heatProtectionMaxCelsius) ?? BatteryLimitPolicy.defaultHeatMaxCelsius
        scheduledTopUpEnabled = try c.decodeIfPresent(Bool.self, forKey: .scheduledTopUpEnabled) ?? false
        scheduledTopUpMinutes = try c.decodeIfPresent(Int.self, forKey: .scheduledTopUpMinutes) ?? BatteryLimitPolicy.defaultScheduledTopUpMinutes
        lastScheduledTopUpDay = try c.decodeIfPresent(String.self, forKey: .lastScheduledTopUpDay)
        calibrationHoldStartedEpoch = try c.decodeIfPresent(TimeInterval.self, forKey: .calibrationHoldStartedEpoch)
    }

    static let `default` = BatteryLimitConfiguration(
        enabled: false,
        limitPercent: BatteryLimitPolicy.defaultLimit,
        hysteresisPercent: BatteryLimitPolicy.defaultHysteresis,
        controlMagSafeLED: true,
        mode: .maintain
    )

    var sanitized: BatteryLimitConfiguration {
        let clampedLimit = min(max(limitPercent, BatteryLimitPolicy.minLimit), BatteryLimitPolicy.maxLimit)
        let clampedHysteresis = min(max(hysteresisPercent, 0), BatteryLimitPolicy.maxHysteresis)
        let clampedHeat = min(max(heatProtectionMaxCelsius, BatteryLimitPolicy.minHeatCelsius), BatteryLimitPolicy.maxHeatCelsius)
        let clampedMinutes = min(max(scheduledTopUpMinutes, 0), 1439)
        let effectiveMode: BatteryLimitMode = enabled ? mode : .maintain
        return BatteryLimitConfiguration(
            enabled: enabled,
            limitPercent: clampedLimit,
            hysteresisPercent: clampedHysteresis,
            controlMagSafeLED: controlMagSafeLED,
            mode: effectiveMode,
            heatProtectionEnabled: heatProtectionEnabled,
            heatProtectionMaxCelsius: clampedHeat,
            scheduledTopUpEnabled: scheduledTopUpEnabled,
            scheduledTopUpMinutes: clampedMinutes,
            lastScheduledTopUpDay: lastScheduledTopUpDay,
            calibrationHoldStartedEpoch: effectiveMode == .calibrationHoldFull ? calibrationHoldStartedEpoch : nil
        )
    }

    var resumePercent: Int {
        max(BatteryLimitPolicy.minimumSafeDischargePercent + 5, limitPercent - hysteresisPercent)
    }
}

enum BatteryLimitChargingKeyFamily: String, Codable, Equatable {
    case tahoeCHTE
    case legacyCH0B
    case unsupported
}

enum BatteryLimitDischargeKeyFamily: String, Codable, Equatable {
    case chie
    case ch0j
    case ch0i
    case unsupported
}

enum BatteryLimitLEDColor: String, Codable, Equatable {
    case auto
    case off
    case green
    case orange
}

enum BatteryLimitAction: String, Codable, Equatable {
    case allowCharging
    case inhibitCharging
    case forceDischarge
    case noChange
}

enum BatteryLimitErrorCode: String, Codable, Equatable {
    case helperUnavailable
    case unsupportedHardware
    case smcWriteFailed
    case readBackMismatch
    case invalidConfiguration
}

struct BatteryLimitSnapshot: Codable, Equatable {
    var hasBattery: Bool
    var chargePercent: Int?
    var externalConnected: Bool
    var isCharging: Bool
    var isChargingInhibited: Bool
    var isDischargingForced: Bool
    var batteryTemperatureC: Double?
    var isHeatProtectionActive: Bool
    var chargingKeyFamily: BatteryLimitChargingKeyFamily
    var dischargeKeyFamily: BatteryLimitDischargeKeyFamily
    var activeConfiguration: BatteryLimitConfiguration

    init(
        hasBattery: Bool,
        chargePercent: Int?,
        externalConnected: Bool,
        isCharging: Bool,
        isChargingInhibited: Bool,
        isDischargingForced: Bool,
        batteryTemperatureC: Double? = nil,
        isHeatProtectionActive: Bool = false,
        chargingKeyFamily: BatteryLimitChargingKeyFamily,
        dischargeKeyFamily: BatteryLimitDischargeKeyFamily,
        activeConfiguration: BatteryLimitConfiguration
    ) {
        self.hasBattery = hasBattery
        self.chargePercent = chargePercent
        self.externalConnected = externalConnected
        self.isCharging = isCharging
        self.isChargingInhibited = isChargingInhibited
        self.isDischargingForced = isDischargingForced
        self.batteryTemperatureC = batteryTemperatureC
        self.isHeatProtectionActive = isHeatProtectionActive
        self.chargingKeyFamily = chargingKeyFamily
        self.dischargeKeyFamily = dischargeKeyFamily
        self.activeConfiguration = activeConfiguration
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasBattery = try c.decode(Bool.self, forKey: .hasBattery)
        chargePercent = try c.decodeIfPresent(Int.self, forKey: .chargePercent)
        externalConnected = try c.decode(Bool.self, forKey: .externalConnected)
        isCharging = try c.decode(Bool.self, forKey: .isCharging)
        isChargingInhibited = try c.decode(Bool.self, forKey: .isChargingInhibited)
        isDischargingForced = try c.decode(Bool.self, forKey: .isDischargingForced)
        batteryTemperatureC = try c.decodeIfPresent(Double.self, forKey: .batteryTemperatureC)
        isHeatProtectionActive = try c.decodeIfPresent(Bool.self, forKey: .isHeatProtectionActive) ?? false
        chargingKeyFamily = try c.decode(BatteryLimitChargingKeyFamily.self, forKey: .chargingKeyFamily)
        dischargeKeyFamily = try c.decode(BatteryLimitDischargeKeyFamily.self, forKey: .dischargeKeyFamily)
        activeConfiguration = try c.decode(BatteryLimitConfiguration.self, forKey: .activeConfiguration)
    }

    static let empty = BatteryLimitSnapshot(
        hasBattery: false,
        chargePercent: nil,
        externalConnected: false,
        isCharging: false,
        isChargingInhibited: false,
        isDischargingForced: false,
        batteryTemperatureC: nil,
        isHeatProtectionActive: false,
        chargingKeyFamily: .unsupported,
        dischargeKeyFamily: .unsupported,
        activeConfiguration: .default
    )
}

struct BatteryLimitResponse: Codable, Equatable {
    var succeeded: Bool
    var snapshot: BatteryLimitSnapshot
    var error: BatteryLimitErrorCode?
}

/// Pure, hardware-independent decision policy and SMC byte mappings for
/// Apple Silicon battery charge protection.
enum BatteryLimitPolicy {
    static let minLimit = 50
    static let maxLimit = 95
    static let defaultLimit = 80
    static let maxHysteresis = 20
    static let defaultHysteresis = 5
    /// Hard safety floor: force discharge is NEVER allowed at or below 15%.
    static let minimumSafeDischargePercent = 15
    static let minHeatCelsius = 32
    static let maxHeatCelsius = 45
    static let defaultHeatMaxCelsius = 38
    static let heatResumeHysteresisCelsius = 2.0
    static let defaultScheduledTopUpMinutes = 420 // 07:00
    static let scheduledTopUpWindowMinutes = 10
    static let calibrationHoldDurationSeconds: TimeInterval = 3600

    static func validConfiguration(_ config: BatteryLimitConfiguration) -> Bool {
        (minLimit...maxLimit).contains(config.limitPercent)
            && (0...maxHysteresis).contains(config.hysteresisPercent)
            && (minHeatCelsius...maxHeatCelsius).contains(config.heatProtectionMaxCelsius)
            && (0...1439).contains(config.scheduledTopUpMinutes)
    }

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    /// Returns whether scheduled Top-Up should fire right now (at most once per calendar day).
    static func shouldTriggerScheduledTopUp(
        config: BatteryLimitConfiguration,
        now: Date,
        calendar: Calendar = .current
    ) -> (shouldTrigger: Bool, dayKey: String) {
        let today = dayKey(for: now, calendar: calendar)
        guard config.enabled,
              config.scheduledTopUpEnabled,
              config.mode == .maintain,
              config.lastScheduledTopUpDay != today else {
            return (false, today)
        }
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let target = min(max(config.scheduledTopUpMinutes, 0), 1439)
        let diff = nowMinutes - target
        let inWindow = diff >= 0 && diff < scheduledTopUpWindowMinutes
        return (inWindow, today)
    }

    struct PolicyDecision: Equatable {
        let action: BatteryLimitAction
        let nextMode: BatteryLimitMode
        let heatProtectionActive: Bool
        let calibrationHoldStartedEpoch: TimeInterval?
    }

    /// Computes the next charging action and updated mode given live battery readings.
    static func decideAction(config: BatteryLimitConfiguration,
                             currentPercent: Int,
                             externalConnected: Bool,
                             currentlyInhibiting: Bool,
                             currentlyDischarging: Bool) -> (action: BatteryLimitAction, nextMode: BatteryLimitMode) {
        let full = evaluate(
            config: config,
            currentPercent: currentPercent,
            externalConnected: externalConnected,
            currentlyInhibiting: currentlyInhibiting,
            currentlyDischarging: currentlyDischarging,
            batteryTemperatureC: nil,
            previouslyHeatPaused: false,
            nowEpoch: 0
        )
        return (full.action, full.nextMode)
    }

    /// Full hardware-independent policy including Heat Protection and Calibration state machine.
    static func evaluate(config: BatteryLimitConfiguration,
                         currentPercent: Int,
                         externalConnected: Bool,
                         currentlyInhibiting: Bool,
                         currentlyDischarging: Bool,
                         batteryTemperatureC: Double?,
                         previouslyHeatPaused: Bool,
                         nowEpoch: TimeInterval) -> PolicyDecision {
        let cfg = config.sanitized
        guard cfg.enabled else {
            // Disabled: preserve system/third-party state on periodic ticks;
            // explicit disable/uninstall paths restore normal charging once.
            return PolicyDecision(action: .noChange, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
        }

        // Priority 1: Heat Protection overrides charging and cancels force discharge.
        // If already paused for heat and temperature temporarily becomes unreadable, fail safe (stay paused).
        if cfg.heatProtectionEnabled {
            if let temp = batteryTemperatureC {
                let maxT = Double(cfg.heatProtectionMaxCelsius)
                let resumeT = maxT - heatResumeHysteresisCelsius
                if temp >= maxT || (previouslyHeatPaused && temp > resumeT) {
                    let safeMode: BatteryLimitMode = cfg.mode.requiresForceDischarge ? .maintain : cfg.mode
                    return PolicyDecision(
                        action: .inhibitCharging,
                        nextMode: safeMode,
                        heatProtectionActive: true,
                        calibrationHoldStartedEpoch: safeMode == .calibrationHoldFull ? cfg.calibrationHoldStartedEpoch : nil
                    )
                }
            } else if previouslyHeatPaused {
                let safeMode: BatteryLimitMode = cfg.mode.requiresForceDischarge ? .maintain : cfg.mode
                return PolicyDecision(
                    action: .inhibitCharging,
                    nextMode: safeMode,
                    heatProtectionActive: true,
                    calibrationHoldStartedEpoch: safeMode == .calibrationHoldFull ? cfg.calibrationHoldStartedEpoch : nil
                )
            }
        }

        switch cfg.mode {
        case .calibrationChargeFirst:
            if currentPercent >= 100 {
                if externalConnected {
                    return PolicyDecision(action: .forceDischarge, nextMode: .calibrationDischarge, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
                }
                return PolicyDecision(action: .inhibitCharging, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            return PolicyDecision(action: .allowCharging, nextMode: .calibrationChargeFirst, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)

        case .calibrationDischarge:
            if currentPercent <= minimumSafeDischargePercent {
                return PolicyDecision(action: .allowCharging, nextMode: .calibrationChargeFinal, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            if !externalConnected {
                return PolicyDecision(
                    action: currentlyDischarging ? .inhibitCharging : .noChange,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil
                )
            }
            return PolicyDecision(action: .forceDischarge, nextMode: .calibrationDischarge, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)

        case .calibrationChargeFinal:
            if currentPercent >= 100 {
                return PolicyDecision(
                    action: .allowCharging,
                    nextMode: .calibrationHoldFull,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nowEpoch
                )
            }
            return PolicyDecision(action: .allowCharging, nextMode: .calibrationChargeFinal, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)

        case .calibrationHoldFull:
            let started = cfg.calibrationHoldStartedEpoch ?? nowEpoch
            if nowEpoch >= started + calibrationHoldDurationSeconds {
                return PolicyDecision(action: .inhibitCharging, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            return PolicyDecision(
                action: currentPercent < 100 ? .allowCharging : .noChange,
                nextMode: .calibrationHoldFull,
                heatProtectionActive: false,
                calibrationHoldStartedEpoch: started
            )

        case .forceDischarge:
            // Hard safety floor or target reached: immediately restore adapter power.
            if currentPercent <= minimumSafeDischargePercent || currentPercent <= cfg.limitPercent {
                let nextAction: BatteryLimitAction = currentPercent >= cfg.limitPercent
                    ? .inhibitCharging
                    : .allowCharging
                return PolicyDecision(action: nextAction, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            if !externalConnected {
                return PolicyDecision(
                    action: currentlyDischarging ? .inhibitCharging : .noChange,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil
                )
            }
            return PolicyDecision(action: .forceDischarge, nextMode: .forceDischarge, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)

        case .topUpToFull:
            if currentPercent >= 100 {
                return PolicyDecision(action: .inhibitCharging, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            return PolicyDecision(action: .allowCharging, nextMode: .topUpToFull, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)

        case .maintain:
            if currentlyDischarging {
                return PolicyDecision(
                    action: currentPercent >= cfg.limitPercent ? .inhibitCharging : .allowCharging,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil
                )
            }
            if currentPercent >= cfg.limitPercent {
                return PolicyDecision(action: .inhibitCharging, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            if currentPercent <= cfg.resumePercent {
                return PolicyDecision(action: .allowCharging, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
            }
            return PolicyDecision(action: .noChange, nextMode: .maintain, heatProtectionActive: false, calibrationHoldStartedEpoch: nil)
        }
    }

    static func desiredLEDColor(config: BatteryLimitConfiguration,
                                action: BatteryLimitAction,
                                currentlyInhibiting: Bool,
                                currentlyDischarging: Bool) -> BatteryLimitLEDColor {
        guard config.enabled, config.controlMagSafeLED else { return .auto }
        switch action {
        case .forceDischarge:
            return .off
        case .inhibitCharging:
            return .green
        case .allowCharging:
            return .orange
        case .noChange:
            if currentlyDischarging { return .off }
            return currentlyInhibiting ? .green : .orange
        }
    }

    // MARK: - Whitelisted SMC Payloads

    static func chargingBytes(family: BatteryLimitChargingKeyFamily, inhibit: Bool) -> [(key: String, bytes: [UInt8])] {
        switch family {
        case .tahoeCHTE:
            return [("CHTE", inhibit ? [0x01, 0x00, 0x00, 0x00] : [0x00, 0x00, 0x00, 0x00])]
        case .legacyCH0B:
            let val: UInt8 = inhibit ? 0x02 : 0x00
            return [("CH0B", [val]), ("CH0C", [val])]
        case .unsupported:
            return []
        }
    }

    static func dischargeBytes(family: BatteryLimitDischargeKeyFamily, forceDischarge: Bool) -> [(key: String, bytes: [UInt8])] {
        switch family {
        case .chie:
            return [("CHIE", [forceDischarge ? 0x08 : 0x00])]
        case .ch0j:
            return [("CH0J", [forceDischarge ? 0x01 : 0x00])]
        case .ch0i:
            return [("CH0I", [forceDischarge ? 0x01 : 0x00])]
        case .unsupported:
            return []
        }
    }

    static func magSafeLEDBytes(color: BatteryLimitLEDColor) -> [UInt8] {
        switch color {
        case .auto: return [0x00]
        case .off: return [0x01]
        case .green: return [0x03]
        case .orange: return [0x04]
        }
    }

    static func isChargingInhibited(family: BatteryLimitChargingKeyFamily, bytes: [UInt8]) -> Bool? {
        switch family {
        case .tahoeCHTE:
            guard bytes.count == 4 else { return nil }
            return bytes[0] != 0 || bytes[1] != 0 || bytes[2] != 0 || bytes[3] != 0
        case .legacyCH0B:
            guard let first = bytes.first else { return nil }
            return first != 0
        case .unsupported:
            return nil
        }
    }

    static func isDischargingForced(family: BatteryLimitDischargeKeyFamily, bytes: [UInt8]) -> Bool? {
        guard let first = bytes.first else { return nil }
        switch family {
        case .chie, .ch0j, .ch0i:
            return first != 0
        case .unsupported:
            return nil
        }
    }
}

/// Read-only detector for third-party battery SMC limiters that could fight MacSuite.
enum BatteryLimitConflictDetector {
    struct ConflictCandidate {
        let name: String
        let bundleIDs: [String]
        let paths: [String]
    }

    static let knownLimiters: [ConflictCandidate] = [
        ConflictCandidate(
            name: "battery (actuallymentor)",
            bundleIDs: ["co.palokaj.battery"],
            paths: ["Library/LaunchAgents/battery.plist"]
        ),
        ConflictCandidate(
            name: "AlDente",
            bundleIDs: ["com.apphousekitchen.aldente-pro", "com.davidwernhart.AlDente"],
            paths: []
        ),
        ConflictCandidate(
            name: "BatFi",
            bundleIDs: ["software.micropixels.BatFi"],
            paths: []
        ),
    ]

    static func detect(runningBundleIDs: Set<String>,
                       homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                       fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        var found: [String] = []
        for candidate in knownLimiters {
            let runningMatch = candidate.bundleIDs.contains { runningBundleIDs.contains($0) }
            let pathMatch = candidate.paths.contains { rel in
                fileExists(homeDirectory.appendingPathComponent(rel).path)
            }
            if runningMatch || pathMatch {
                found.append(candidate.name)
            }
        }
        return found
    }
}
