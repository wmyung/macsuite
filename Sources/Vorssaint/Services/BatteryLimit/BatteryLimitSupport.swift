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
    /// Daemon-persisted hysteresis latch: remembers that the charge limit was already reached
    /// so an SMC reset during sleep/wake inside the hysteresis band immediately re-inhibits charging.
    var holdingAtLimit: Bool
    /// Prevents idle system sleep while actively charging below the limit so the MacBook reaches
    /// the target cap and latches SMC inhibit before going to sleep (never blocks lid-close sleep).
    var preventSleepWhileCharging: Bool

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
        calibrationHoldStartedEpoch: TimeInterval? = nil,
        holdingAtLimit: Bool = false,
        preventSleepWhileCharging: Bool = true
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
        self.holdingAtLimit = holdingAtLimit
        self.preventSleepWhileCharging = preventSleepWhileCharging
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
        holdingAtLimit = try c.decodeIfPresent(Bool.self, forKey: .holdingAtLimit) ?? false
        preventSleepWhileCharging = try c.decodeIfPresent(Bool.self, forKey: .preventSleepWhileCharging) ?? true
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
            calibrationHoldStartedEpoch: effectiveMode == .calibrationHoldFull ? calibrationHoldStartedEpoch : nil,
            holdingAtLimit: enabled && effectiveMode == .maintain ? holdingAtLimit : false,
            preventSleepWhileCharging: preventSleepWhileCharging
        )
    }

    var resumePercent: Int {
        max(BatteryLimitPolicy.minimumSafeDischargePercent + 5, limitPercent - hysteresisPercent)
    }
}

enum BatteryLimitChargingKeyFamily: String, Codable, Equatable {
    case firmwareBF
    case legacyCH0B
    case tahoeCHTE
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
    /// Periodic enforcement loop interval (10s, matching batt's sleep/wake responsiveness).
    static let loopIntervalSeconds: TimeInterval = 10.0
    /// Pre-sleep hold window: blocks re-enabling charging while macOS takes up to ~30s to enter sleep.
    static let preSleepHoldSeconds: TimeInterval = 60.0
    /// Post-wake awake-tick stabilization count (3 × 10s = 30s) before `.allowCharging` is permitted again.
    static let postWakeHoldTicks: Int = 3
    /// Sliding window size of loop timestamps (~60s) used to detect missed ticks after silent sleep/DarkWake.
    static let missedLoopWindowCount: Int = 6
    /// Maximum tolerated gap ratio between consecutive 10s ticks before treating as a missed loop (> 18s).
    static let missedLoopToleranceFactor: Double = 1.8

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
        let nextHoldingAtLimit: Bool

        init(
            action: BatteryLimitAction,
            nextMode: BatteryLimitMode,
            heatProtectionActive: Bool,
            calibrationHoldStartedEpoch: TimeInterval?,
            nextHoldingAtLimit: Bool = false
        ) {
            self.action = action
            self.nextMode = nextMode
            self.heatProtectionActive = heatProtectionActive
            self.calibrationHoldStartedEpoch = calibrationHoldStartedEpoch
            self.nextHoldingAtLimit = nextHoldingAtLimit
        }
    }

    /// Returns whether the daemon should inhibit charging right before entering sleep.
    /// In `.maintain` mode this is UNCONDITIONAL (even below `limitPercent`), matching `batt`'s
    /// sleep callback so closing the lid at 60–79% on AC power never charges to 100% during sleep.
    /// (Does not inhibit during explicit `.topUpToFull` or calibration modes.)
    static func shouldInhibitBeforeSleep(
        config: BatteryLimitConfiguration,
        currentPercent: Int = 0,
        currentlyInhibiting: Bool = false
    ) -> Bool {
        let cfg = config.sanitized
        guard cfg.enabled, cfg.mode == .maintain else { return false }
        _ = (currentPercent, currentlyInhibiting)
        return true
    }

    /// Returns whether `holdingAtLimit` should be latched when entering sleep (only when actually at/above
    /// the cap or already holding — never latching early when the user closes the lid at e.g. 60%).
    static func shouldLatchHoldingAtLimitBeforeSleep(
        config: BatteryLimitConfiguration,
        currentPercent: Int
    ) -> Bool {
        let cfg = config.sanitized
        guard cfg.enabled, cfg.mode == .maintain else { return false }
        return cfg.holdingAtLimit || currentPercent >= cfg.limitPercent
    }

    /// Detects whether any periodic daemon loop ticks were skipped due to silent sleep or DarkWake
    /// without a delivered `SystemWillSleep` notification.
    static func hasMissedLoops(
        timestamps: [TimeInterval],
        now: TimeInterval,
        interval: TimeInterval = loopIntervalSeconds,
        toleranceFactor: Double = missedLoopToleranceFactor
    ) -> Bool {
        let maxGap = interval * toleranceFactor
        guard let last = timestamps.last else { return false }
        if now - last > maxGap {
            return true
        }
        guard timestamps.count >= 2 else { return false }
        for idx in 1..<timestamps.count {
            if timestamps[idx] - timestamps[idx - 1] > maxGap {
                return true
            }
        }
        return false
    }

    /// Returns whether `kIOMessageCanSystemSleep` should call `IOCancelPowerChange` to prevent
    /// idle sleep while actively charging toward the cap or stabilizing immediately after wake.
    /// Never affects forced/lid-close sleep (`kIOMessageSystemWillSleep`).
    static func shouldCancelIdleSystemSleep(
        config: BatteryLimitConfiguration,
        currentPercent: Int,
        externalConnected: Bool,
        isCharging: Bool,
        holdingAtLimit: Bool,
        heatProtectionActive: Bool,
        postWakeHoldRemainingTicks: Int
    ) -> Bool {
        if shouldHoldChargingSleepAssertion(
            config: config,
            currentPercent: currentPercent,
            externalConnected: externalConnected,
            isCharging: isCharging,
            holdingAtLimit: holdingAtLimit,
            heatProtectionActive: heatProtectionActive
        ) {
            return true
        }
        let cfg = config.sanitized
        return cfg.enabled
            && cfg.preventSleepWhileCharging
            && cfg.mode == .maintain
            && externalConnected
            && !heatProtectionActive
            && !holdingAtLimit
            && postWakeHoldRemainingTicks > 0
            && currentPercent < cfg.limitPercent
    }

    /// Guards charging transitions during sleep entry, DarkWake, post-wake stabilization, and missed-loop recovery:
    /// in `.maintain` mode, `.allowCharging` is strictly blocked (downgraded to `.inhibitCharging`) while any
    /// sleep/DarkWake/missed-loop guard is active, while `.inhibitCharging` always runs immediately.
    static func applySleepWakeGuard(
        action: BatteryLimitAction,
        mode: BatteryLimitMode,
        isInPreSleepHold: Bool,
        isInDarkWake: Bool,
        postWakeHoldRemainingTicks: Int,
        missedLoopDetected: Bool
    ) -> BatteryLimitAction {
        guard mode == .maintain else { return action }
        let guardActive = isInPreSleepHold || isInDarkWake || postWakeHoldRemainingTicks > 0 || missedLoopDetected
        guard guardActive else { return action }
        switch action {
        case .allowCharging:
            return .inhibitCharging
        case .noChange:
            return (isInPreSleepHold || isInDarkWake || missedLoopDetected) ? .inhibitCharging : .noChange
        case .inhibitCharging, .forceDischarge:
            return action
        }
    }

    /// Returns whether the daemon should hold a `PreventUserIdleSystemSleep` assertion while
    /// plugged in and actively charging below the cap, releasing it as soon as charging pauses,
    /// heat protection activates, the charger disconnects, or the cap is reached.
    static func shouldHoldChargingSleepAssertion(
        config: BatteryLimitConfiguration,
        currentPercent: Int,
        externalConnected: Bool,
        isCharging: Bool,
        holdingAtLimit: Bool,
        heatProtectionActive: Bool = false
    ) -> Bool {
        let cfg = config.sanitized
        guard cfg.enabled,
              cfg.preventSleepWhileCharging,
              cfg.mode == .maintain,
              externalConnected,
              isCharging,
              !heatProtectionActive,
              !holdingAtLimit else {
            return false
        }
        return currentPercent < cfg.limitPercent
    }

    /// Compares user-controlled preference fields between the app and daemon to detect drift
    /// (for example after a fresh daemon start or missing config file) without overwriting daemon-owned modes.
    static func requiresReapplyOnSync(
        appConfig: BatteryLimitConfiguration,
        daemonConfig: BatteryLimitConfiguration
    ) -> Bool {
        let a = appConfig.sanitized
        let d = daemonConfig.sanitized
        return a.enabled != d.enabled
            || a.limitPercent != d.limitPercent
            || a.hysteresisPercent != d.hysteresisPercent
            || a.controlMagSafeLED != d.controlMagSafeLED
            || a.heatProtectionEnabled != d.heatProtectionEnabled
            || a.heatProtectionMaxCelsius != d.heatProtectionMaxCelsius
            || a.scheduledTopUpEnabled != d.scheduledTopUpEnabled
            || a.scheduledTopUpMinutes != d.scheduledTopUpMinutes
            || a.preventSleepWhileCharging != d.preventSleepWhileCharging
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
                         nowEpoch: TimeInterval,
                         inhibitedBySleepGuard: Bool = false) -> PolicyDecision {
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
                        calibrationHoldStartedEpoch: safeMode == .calibrationHoldFull ? cfg.calibrationHoldStartedEpoch : nil,
                        nextHoldingAtLimit: cfg.holdingAtLimit
                    )
                }
            } else if previouslyHeatPaused {
                let safeMode: BatteryLimitMode = cfg.mode.requiresForceDischarge ? .maintain : cfg.mode
                return PolicyDecision(
                    action: .inhibitCharging,
                    nextMode: safeMode,
                    heatProtectionActive: true,
                    calibrationHoldStartedEpoch: safeMode == .calibrationHoldFull ? cfg.calibrationHoldStartedEpoch : nil,
                    nextHoldingAtLimit: cfg.holdingAtLimit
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
                let reachedCap = currentPercent >= cfg.limitPercent
                return PolicyDecision(
                    action: reachedCap ? .inhibitCharging : .allowCharging,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil,
                    nextHoldingAtLimit: reachedCap
                )
            }
            if currentPercent >= cfg.limitPercent {
                return PolicyDecision(
                    action: .inhibitCharging,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil,
                    nextHoldingAtLimit: true
                )
            }
            if currentPercent <= cfg.resumePercent {
                return PolicyDecision(
                    action: .allowCharging,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil,
                    nextHoldingAtLimit: false
                )
            }
            // Inside hysteresis deadband (resumePercent < currentPercent < limitPercent):
            // 1. If we just recovered from heat protection or a temporary pre-sleep/DarkWake inhibit
            //    and had NOT reached the limit beforehand, resume charging instead of falsely latching holdingAtLimit.
            if (previouslyHeatPaused || inhibitedBySleepGuard) && !cfg.holdingAtLimit {
                return PolicyDecision(
                    action: .allowCharging,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil,
                    nextHoldingAtLimit: false
                )
            }
            // 2. If we were already holding at the limit and SMC reset charging inhibit across sleep/wake,
            //    immediately re-assert `.inhibitCharging` instead of letting it charge to 100%.
            if cfg.holdingAtLimit && !currentlyInhibiting {
                return PolicyDecision(
                    action: .inhibitCharging,
                    nextMode: .maintain,
                    heatProtectionActive: false,
                    calibrationHoldStartedEpoch: nil,
                    nextHoldingAtLimit: true
                )
            }
            // Never turn an arbitrary below-cap inhibit into holdingAtLimit; holdingAtLimit is only
            // latched when currentPercent >= limitPercent (or preserved when already true).
            return PolicyDecision(
                action: .noChange,
                nextMode: .maintain,
                heatProtectionActive: false,
                calibrationHoldStartedEpoch: nil,
                nextHoldingAtLimit: cfg.holdingAtLimit
            )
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

    /// Encodes a battery percentage (0...100) as 4-byte little-endian `uint32` for SMC firmware keys `bfD0`/`bfE0`.
    static func firmwareLimitBytes(percent: Int) -> [UInt8] {
        let clamped = UInt32(min(max(percent, 0), 100))
        return [
            UInt8(clamped & 0xFF),
            UInt8((clamped >> 8) & 0xFF),
            UInt8((clamped >> 16) & 0xFF),
            UInt8((clamped >> 24) & 0xFF),
        ]
    }

    /// Decodes a 4-byte little-endian `uint32` battery percentage from SMC firmware keys `bfD0`/`bfE0`.
    static func decodeFirmwareLimitPercent(_ bytes: [UInt8]) -> Int? {
        guard bytes.count == 4 else { return nil }
        let value = UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        guard value <= 100 else { return nil }
        return Int(value)
    }

    /// Activation byte for SMC firmware charge limit key `bfF0` (`0x02` = active, `0x00` = disabled).
    static func firmwareActivationBytes(active: Bool) -> [UInt8] {
        [active ? 0x02 : 0x00]
    }

    static func chargingBytes(family: BatteryLimitChargingKeyFamily, inhibit: Bool) -> [(key: String, bytes: [UInt8])] {
        switch family {
        case .firmwareBF:
            return [("bfF0", firmwareActivationBytes(active: inhibit))]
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
        case .firmwareBF:
            guard let first = bytes.first else { return nil }
            return first != 0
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
        ConflictCandidate(
            name: "batt",
            bundleIDs: ["cc.chl.batt"],
            paths: ["/Library/LaunchDaemons/cc.chl.batt.plist"]
        ),
    ]

    static func detect(runningBundleIDs: Set<String>,
                       homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                       fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        var found: [String] = []
        for candidate in knownLimiters {
            let runningMatch = candidate.bundleIDs.contains { runningBundleIDs.contains($0) }
            let pathMatch = candidate.paths.contains { rel in
                let fullPath = rel.hasPrefix("/") ? rel : homeDirectory.appendingPathComponent(rel).path
                return fileExists(fullPath)
            }
            if runningMatch || pathMatch {
                found.append(candidate.name)
            }
        }
        return found
    }
}

/// Pure, Foundation-only helper registration & LaunchDaemon fallback support
/// (compiled into both the main app and the helper binary).
enum BatteryLimitHelperRegistrationStatus: Equatable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
}

enum BatteryLimitHelperSupport {
    static var fallbackHelperDirectory: String { "/Library/PrivilegedHelperTools" }
    static var fallbackLaunchDaemonsDirectory: String { "/Library/LaunchDaemons" }

    static func fallbackHelperBinaryPath(helperID: String) -> String {
        "\(fallbackHelperDirectory)/\(helperID)"
    }

    static func fallbackPlistPath(plistName: String) -> String {
        "\(fallbackLaunchDaemonsDirectory)/\(plistName)"
    }

    /// Detects read-only DMG mounts, App Translocation, Trash, and temp folders where
    /// persistent LaunchDaemons cannot reliably reference or update from the bundle.
    static func isUnstableInstallLocation(_ bundlePath: String) -> Bool {
        let lower = bundlePath.lowercased()
        return lower.hasPrefix("/volumes/")
            || lower.contains("/apptranslocation/")
            || lower.contains("/.trash/")
            || lower.hasPrefix("/private/var/folders/")
            || lower.hasPrefix("/var/folders/")
    }

    /// Resolves combined access status across native `SMAppService.daemon` and the
    /// `/Library/LaunchDaemons` privileged fallback (used when self-signed builds or
    /// wedged macOS BTM records reject `SMAppService.daemon.register()`).
    static func resolveEffectiveStatus(
        native: BatteryLimitHelperRegistrationStatus,
        legacyPlistExists: Bool,
        legacyStatus: BatteryLimitHelperRegistrationStatus?,
        launchdJobLoaded: Bool,
        bundledHelperExists: Bool
    ) -> (status: BatteryLimitHelperRegistrationStatus, usesFallback: Bool) {
        if native == .enabled {
            return (.enabled, false)
        }
        if legacyPlistExists && (legacyStatus == .enabled || launchdJobLoaded) {
            return (.enabled, true)
        }
        if native == .requiresApproval || (legacyPlistExists && legacyStatus == .requiresApproval) {
            return (.requiresApproval, legacyPlistExists)
        }
        if native == .notRegistered || bundledHelperExists {
            return (.notRegistered, false)
        }
        return (.notFound, false)
    }

    static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func isSafeHelperIdentifier(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128 else { return false }
        return id.unicodeScalars.allSatisfy { s in
            (s >= "A" && s <= "Z") || (s >= "a" && s <= "z") || (s >= "0" && s <= "9") || s == "." || s == "-"
        }
    }

    /// Generates a valid root LaunchDaemon plist targeting `/Library/PrivilegedHelperTools/<helperID>`.
    static func buildFallbackLaunchDaemonPlist(helperID: String, executablePath: String) -> String? {
        guard isSafeHelperIdentifier(helperID), executablePath.hasPrefix("/") else { return nil }
        let safeID = xmlEscape(helperID)
        let safeExec = xmlEscape(executablePath)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(safeID)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(safeExec)</string>
            </array>
            <key>MachServices</key>
            <dict>
                <key>\(safeID)</key>
                <true/>
            </dict>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <dict>
                <key>Crashed</key>
                <true/>
            </dict>
            <key>ThrottleInterval</key>
            <integer>5</integer>
            <key>ExitTimeOut</key>
            <integer>30</integer>
        </dict>
        </plist>
        """
    }

    /// Builds a hardened root shell command run via `AdminShell` to install and bootstrap the signed
    /// helper binary into `/Library/PrivilegedHelperTools` and `/Library/LaunchDaemons`:
    /// - Copies the helper into root-owned `0755` `/Library/PrivilegedHelperTools/<id>.new.<pid>` first,
    ///   then verifies its code signature as root with `codesign -v --strict -R <helperCodeRequirement>`
    ///   BEFORE moving it into place or launching it (eliminating user-space TOCTOU).
    /// - Writes the LaunchDaemon plist directly from a root heredoc (never reading a user-writable `/tmp` plist)
    ///   and validates it with `plutil -lint` before installing.
    static func buildAdminInstallCommand(
        helperID: String,
        plistName: String,
        bundledHelperPath: String,
        helperCodeRequirement: String
    ) -> String? {
        guard isSafeHelperIdentifier(helperID),
              plistName == "\(helperID).plist",
              bundledHelperPath.hasPrefix("/"),
              !helperCodeRequirement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !helperCodeRequirement.contains("\n"),
              !helperCodeRequirement.contains("\r") else {
            return nil
        }
        let destHelper = fallbackHelperBinaryPath(helperID: helperID)
        guard let plistXML = buildFallbackLaunchDaemonPlist(helperID: helperID, executablePath: destHelper) else {
            return nil
        }
        let destPlist = fallbackPlistPath(plistName: plistName)
        let serviceTarget = "system/\(helperID)"
        let plistBase64 = Data(plistXML.utf8).base64EncodedString()

        return [
            "set -e",
            "TMP_HELPER=\(shellQuote("\(destHelper).new")).$$",
            "TMP_PLIST=\(shellQuote("\(destPlist).new")).$$",
            "trap '/bin/rm -f \"$TMP_HELPER\" \"$TMP_PLIST\"' EXIT",
            "/usr/bin/install -d -o root -g wheel -m 0755 \(shellQuote(fallbackHelperDirectory))",
            "/bin/cp -f \(shellQuote(bundledHelperPath)) \"$TMP_HELPER\"",
            "/usr/sbin/chown root:wheel \"$TMP_HELPER\"",
            "/bin/chmod 0755 \"$TMP_HELPER\"",
            "/usr/bin/xattr -dr com.apple.quarantine \"$TMP_HELPER\" 2>/dev/null || true",
            "/usr/bin/codesign -v --strict -R=\(shellQuote(helperCodeRequirement)) \"$TMP_HELPER\"",
            "printf %s \(shellQuote(plistBase64)) | /usr/bin/base64 --decode > \"$TMP_PLIST\"",
            "/usr/sbin/chown root:wheel \"$TMP_PLIST\"",
            "/bin/chmod 0644 \"$TMP_PLIST\"",
            "/usr/bin/plutil -lint -s \"$TMP_PLIST\"",
            "/bin/mv -f \"$TMP_HELPER\" \(shellQuote(destHelper))",
            "/bin/mv -f \"$TMP_PLIST\" \(shellQuote(destPlist))",
            "/bin/launchctl bootout \(shellQuote(serviceTarget)) 2>/dev/null || true",
            "/bin/launchctl enable \(shellQuote(serviceTarget)) 2>/dev/null || true",
            "BOOT_OK=0; for _i in 1 2 3 4; do if /bin/launchctl bootstrap system \(shellQuote(destPlist)) 2>/dev/null; then BOOT_OK=1; break; fi; /bin/sleep 0.4; done; [ \"$BOOT_OK\" = 1 ] || /bin/launchctl print \(shellQuote(serviceTarget)) >/dev/null 2>&1",
            "/bin/launchctl kickstart -k \(shellQuote(serviceTarget)) 2>/dev/null || true",
        ].joined(separator: "; ")
    }

    static func buildAdminUninstallCommand(helperID: String, plistName: String) -> String? {
        guard isSafeHelperIdentifier(helperID), plistName == "\(helperID).plist" else { return nil }
        let destHelper = fallbackHelperBinaryPath(helperID: helperID)
        let destPlist = fallbackPlistPath(plistName: plistName)
        let serviceTarget = "system/\(helperID)"
        return [
            "/bin/launchctl bootout \(shellQuote(serviceTarget)) 2>/dev/null || true",
            "/bin/rm -f \(shellQuote(destPlist)) \(shellQuote(destHelper))",
        ].joined(separator: "; ")
    }
}
