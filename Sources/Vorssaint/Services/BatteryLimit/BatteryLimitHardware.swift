// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import IOKit
import IOKit.ps

/// Hardware controller for Apple Silicon battery charge limiting via SMC and IOKit.
/// Only writes whitelisted battery keys (`bfF0`/`bfD0`/`bfE0`, `CH0B`/`CH0C`, `CHTE`,
/// `CHIE`/`CH0J`/`CH0I`, `ACLC`) and verifies every charging/discharge write with read-back.
final class BatteryLimitHardware {
    struct PowerReading {
        let querySucceeded: Bool
        let hasBattery: Bool
        let chargePercent: Int?
        let externalConnected: Bool
        let isCharging: Bool
    }

    struct FirmwareLimitState: Equatable {
        let active: Bool
        let lower: Int
        let upper: Int
    }

    private let smc: SMCClient?
    private let batteryTempKeys: [SMCClient.Key]
    private let buicKey: SMCClient.Key?
    let chargingKeyFamily: BatteryLimitChargingKeyFamily
    let dischargeKeyFamily: BatteryLimitDischargeKeyFamily
    let supportsMagSafeLED: Bool
    let hasFirmwareBFKeys: Bool
    let hasLegacyCH0BKey: Bool
    let hasLegacyCH0CKey: Bool
    let hasTahoeCHTEKey: Bool

    /// True when a secondary direct charging-inhibit key exists alongside the primary family
    /// (e.g. `CHTE` alongside `CH0B`/`CH0C`, or `CH0B` alongside `CHTE`), enabling mirrored
    /// inhibit writes if the primary key alone does not stop charging after sleep/wake.
    var hasSecondaryChargingKey: Bool {
        switch chargingKeyFamily {
        case .legacyCH0B: return hasTahoeCHTEKey
        case .tahoeCHTE: return hasLegacyCH0BKey
        case .firmwareBF: return hasLegacyCH0BKey || hasTahoeCHTEKey
        case .unsupported: return false
        }
    }

    init() {
        let client = SMCClient()
        self.smc = client
        if let client {
            var tempKeys = ["TB0T", "TB1T", "TB2T"].compactMap { client.key(named: $0) }
            if tempKeys.isEmpty {
                tempKeys = client.keys { $0.hasPrefix("TB") }
            }
            self.batteryTempKeys = tempKeys

            let buic = client.key(named: "BUIC")
            self.buicKey = (buic?.dataSize == 1) ? buic : nil

            let hasBFF0 = (client.key(named: "bfF0")?.dataSize == 1)
            let hasBFD0 = (client.key(named: "bfD0")?.dataSize == 4)
            let hasBFE0 = (client.key(named: "bfE0")?.dataSize == 4)
            let hasFirmwareBF = hasBFF0 && hasBFD0 && hasBFE0
            let hasCH0B = (client.key(named: "CH0B")?.dataSize == 1)
            let hasCH0C = (client.key(named: "CH0C")?.dataSize == 1)
            let hasCHTE = (client.key(named: "CHTE")?.dataSize == 4)

            self.hasFirmwareBFKeys = hasFirmwareBF
            self.hasLegacyCH0BKey = hasCH0B
            self.hasLegacyCH0CKey = hasCH0C
            self.hasTahoeCHTEKey = hasCHTE

            // Precedence matches charlie0129/batt:
            // 1. Hardware firmware charge limit (bfF0/bfD0/bfE0) — enforced by SMC even during sleep/shutdown.
            // 2. Legacy CH0B + CH0C pair — preferred over CHTE on dual-key Apple Silicon Macs.
            // 3. Tahoe CHTE (4-byte).
            // 4. Single CH0B fallback.
            if hasFirmwareBF {
                self.chargingKeyFamily = .firmwareBF
            } else if hasCH0B && hasCH0C {
                self.chargingKeyFamily = .legacyCH0B
            } else if hasCHTE {
                self.chargingKeyFamily = .tahoeCHTE
            } else if hasCH0B {
                self.chargingKeyFamily = .legacyCH0B
            } else {
                self.chargingKeyFamily = .unsupported
            }

            if let chie = client.key(named: "CHIE"), chie.dataSize == 1 {
                self.dischargeKeyFamily = .chie
            } else if let ch0j = client.key(named: "CH0J"), ch0j.dataSize == 1 {
                self.dischargeKeyFamily = .ch0j
            } else if let ch0i = client.key(named: "CH0I"), ch0i.dataSize == 1 {
                self.dischargeKeyFamily = .ch0i
            } else {
                self.dischargeKeyFamily = .unsupported
            }

            self.supportsMagSafeLED = (client.key(named: "ACLC")?.dataSize == 1)
        } else {
            self.batteryTempKeys = []
            self.buicKey = nil
            self.hasFirmwareBFKeys = false
            self.hasLegacyCH0BKey = false
            self.hasLegacyCH0CKey = false
            self.hasTahoeCHTEKey = false
            self.chargingKeyFamily = .unsupported
            self.dischargeKeyFamily = .unsupported
            self.supportsMagSafeLED = false
        }
    }

    var isSupported: Bool {
        readPower().hasBattery && chargingKeyFamily != .unsupported
    }

    var hasSMCConnection: Bool { smc != nil }

    func readPower() -> PowerReading {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            return PowerReading(querySucceeded: true, hasBattery: false, chargePercent: nil, externalConnected: true, isCharging: false)
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            // AppleSmartBattery exists in IORegistry, so a property query failure must NOT be mistaken for "no battery".
            return PowerReading(querySucceeded: false, hasBattery: true, chargePercent: nil, externalConnected: false, isCharging: false)
        }

        guard let installed = props["BatteryInstalled"] as? Bool else {
            return PowerReading(querySucceeded: false, hasBattery: true, chargePercent: nil, externalConnected: false, isCharging: false)
        }
        guard installed else {
            return PowerReading(querySucceeded: true, hasBattery: false, chargePercent: nil, externalConnected: true, isCharging: false)
        }

        // Prefer AppleRawExternalConnected so SMC adapter-block during force discharge does not
        // appear as physical charger unplugging on Apple Silicon MacBooks.
        let external = (props["AppleRawExternalConnected"] as? Bool)
            ?? (props["ExternalConnected"] as? Bool)
            ?? false
        let charging = (props["IsCharging"] as? Bool) ?? false
        var iokitPercent: Int?
        if let current = props["CurrentCapacity"] as? Int,
           let maxCap = props["MaxCapacity"] as? Int, maxCap > 0 {
            if maxCap == 100 {
                iokitPercent = min(max(current, 0), 100)
            } else {
                iokitPercent = min(max(Int((Double(current) / Double(maxCap) * 100.0).rounded()), 0), 100)
            }
        }
        // Prefer SMC BUIC (exact macOS menu-bar UI battery percentage, matching charlie0129/batt)
        // when available and sane, falling back to AppleSmartBattery CurrentCapacity.
        var percent = iokitPercent
        if let smc, let buicKey,
           let bytes = smc.readBytes(buicKey),
           let raw = bytes.first, raw <= 100 {
            let buicVal = Int(raw)
            // Only accept BUIC == 0 when IOKit positively confirms near-empty battery (never turn nil into 0%).
            if buicVal > 0 || (iokitPercent != nil && iokitPercent! <= 2) {
                percent = buicVal
            }
        }
        return PowerReading(querySucceeded: true, hasBattery: true, chargePercent: percent, externalConnected: external, isCharging: charging)
    }

    func readFirmwareChargeLimit() -> FirmwareLimitState? {
        guard let smc, hasFirmwareBFKeys,
              let bfF0 = smc.key(named: "bfF0"), bfF0.dataSize == 1,
              let bfD0 = smc.key(named: "bfD0"), bfD0.dataSize == 4,
              let bfE0 = smc.key(named: "bfE0"), bfE0.dataSize == 4,
              let f0Bytes = smc.readBytes(bfF0),
              let d0Bytes = smc.readBytes(bfD0),
              let e0Bytes = smc.readBytes(bfE0),
              let active = BatteryLimitPolicy.isChargingInhibited(family: .firmwareBF, bytes: f0Bytes),
              let upper = BatteryLimitPolicy.decodeFirmwareLimitPercent(d0Bytes),
              let lower = BatteryLimitPolicy.decodeFirmwareLimitPercent(e0Bytes) else {
            return nil
        }
        return FirmwareLimitState(active: active, lower: lower, upper: upper)
    }

    func setFirmwareChargeLimit(enabled: Bool, lower: Int, upper: Int) -> BatteryLimitErrorCode? {
        guard let smc, hasFirmwareBFKeys,
              let bfF0 = smc.key(named: "bfF0"), bfF0.dataSize == 1,
              let bfD0 = smc.key(named: "bfD0"), bfD0.dataSize == 4,
              let bfE0 = smc.key(named: "bfE0"), bfE0.dataSize == 4 else {
            return .unsupportedHardware
        }
        if enabled {
            let safeUpper = min(max(upper, BatteryLimitPolicy.minLimit), BatteryLimitPolicy.maxLimit)
            let safeLower = min(safeUpper, max(BatteryLimitPolicy.minimumSafeDischargePercent + 5, lower))
            do {
                try smc.writeBytes(BatteryLimitPolicy.firmwareLimitBytes(percent: safeUpper), to: bfD0)
                try smc.writeBytes(BatteryLimitPolicy.firmwareLimitBytes(percent: safeLower), to: bfE0)
                try smc.writeBytes(BatteryLimitPolicy.firmwareActivationBytes(active: true), to: bfF0)
            } catch {
                return .smcWriteFailed
            }
            guard let state = readFirmwareChargeLimit(),
                  state.active,
                  state.upper == safeUpper,
                  state.lower == safeLower else {
                return .readBackMismatch
            }
            return nil
        } else {
            do {
                try smc.writeBytes(BatteryLimitPolicy.firmwareActivationBytes(active: false), to: bfF0)
            } catch {
                return .smcWriteFailed
            }
            guard let state = readFirmwareChargeLimit(), !state.active else {
                return .readBackMismatch
            }
            return nil
        }
    }

    func readChargingInhibited(requireSecondaryMirror: Bool = false) -> Bool? {
        guard smc != nil else { return nil }
        switch chargingKeyFamily {
        case .firmwareBF:
            return readFirmwareChargeLimit()?.active
        case .legacyCH0B:
            guard let legacyInhibited = readLegacyCH0BInhibited() else { return nil }
            if requireSecondaryMirror && hasTahoeCHTEKey {
                guard let chteInhibited = readTahoeCHTEInhibited() else { return nil }
                return legacyInhibited && chteInhibited
            }
            return legacyInhibited
        case .tahoeCHTE:
            guard let chteInhibited = readTahoeCHTEInhibited() else { return nil }
            if requireSecondaryMirror && hasLegacyCH0BKey {
                guard let legacyInhibited = readLegacyCH0BInhibited() else { return nil }
                return chteInhibited && legacyInhibited
            }
            return chteInhibited
        case .unsupported:
            return nil
        }
    }

    private func readTahoeCHTEInhibited() -> Bool? {
        guard let smc,
              let key = smc.key(named: "CHTE"), key.dataSize == 4,
              let bytes = smc.readBytes(key) else {
            return nil
        }
        return BatteryLimitPolicy.isChargingInhibited(family: .tahoeCHTE, bytes: bytes)
    }

    private func readLegacyCH0BInhibited() -> Bool? {
        guard let smc,
              let ch0b = smc.key(named: "CH0B"), ch0b.dataSize == 1,
              let ch0bBytes = smc.readBytes(ch0b),
              let ch0bInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0bBytes) else {
            return nil
        }
        // Verify CH0C as well when present; fail closed (nil) if CH0C exists but fails to read.
        if hasLegacyCH0CKey {
            guard let ch0c = smc.key(named: "CH0C"), ch0c.dataSize == 1,
                  let ch0cBytes = smc.readBytes(ch0c),
                  let ch0cInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0cBytes) else {
                return nil
            }
            return ch0bInhibited && ch0cInhibited
        }
        return ch0bInhibited
    }

    func readDischargingForced() -> Bool? {
        guard let smc else { return nil }
        let keyName: String
        switch dischargeKeyFamily {
        case .chie: keyName = "CHIE"
        case .ch0j: keyName = "CH0J"
        case .ch0i: keyName = "CH0I"
        case .unsupported: return nil
        }
        guard let key = smc.key(named: keyName),
              let bytes = smc.readBytes(key),
              let forced = BatteryLimitPolicy.isDischargingForced(family: dischargeKeyFamily, bytes: bytes) else {
            return nil
        }
        return forced
    }

    func readBatteryTemperatureC() -> Double? {
        guard let smc, !batteryTempKeys.isEmpty else { return nil }
        let values = batteryTempKeys.compactMap { key -> Double? in
            guard let v = smc.readValue(key), v > 1.0, v < 100.0 else { return nil }
            return v
        }
        return values.max()
    }

    func snapshot(activeConfig: BatteryLimitConfiguration,
                  isHeatProtectionActive: Bool = false) -> BatteryLimitSnapshot {
        let power = readPower()
        let inhibitedForDisplay: Bool
        if !power.hasBattery {
            inhibitedForDisplay = false
        } else if chargingKeyFamily == .firmwareBF {
            let fwActive = readFirmwareChargeLimit()?.active ?? false
            let directBlocked = (hasLegacyCH0BKey && (readLegacyCH0BInhibited() == true))
                || (hasTahoeCHTEKey && (readTahoeCHTEInhibited() == true))
            inhibitedForDisplay = directBlocked || (fwActive && !power.isCharging)
        } else {
            inhibitedForDisplay = readChargingInhibited() ?? false
        }
        return BatteryLimitSnapshot(
            hasBattery: power.hasBattery,
            chargePercent: power.chargePercent,
            externalConnected: power.externalConnected,
            isCharging: power.isCharging,
            isChargingInhibited: inhibitedForDisplay,
            isDischargingForced: power.hasBattery ? (readDischargingForced() ?? false) : false,
            batteryTemperatureC: power.hasBattery ? readBatteryTemperatureC() : nil,
            isHeatProtectionActive: isHeatProtectionActive,
            chargingKeyFamily: chargingKeyFamily,
            dischargeKeyFamily: dischargeKeyFamily,
            activeConfiguration: activeConfig
        )
    }

    /// Returns `true` if ANY existing whitelisted charging key (`bfF0`, `CHTE`, `CH0B`, `CH0C`) is currently
    /// inhibiting or limiting charging (non-zero). Returns `false` ONLY when every existing key reads back clear (`0`).
    /// Returns `nil` if SMC is unavailable or any existing charging key fails to read.
    func readAnyChargingKeyInhibited() -> Bool? {
        guard let smc, chargingKeyFamily != .unsupported else { return nil }
        var anyInhibited = false
        var checkedAny = false

        if hasFirmwareBFKeys {
            guard let fw = readFirmwareChargeLimit() else { return nil }
            checkedAny = true
            anyInhibited = anyInhibited || fw.active
        }

        if hasTahoeCHTEKey {
            guard let inhibited = readTahoeCHTEInhibited() else { return nil }
            checkedAny = true
            anyInhibited = anyInhibited || inhibited
        }

        if hasLegacyCH0BKey {
            guard let ch0b = smc.key(named: "CH0B"), ch0b.dataSize == 1,
                  let ch0bBytes = smc.readBytes(ch0b),
                  let ch0bInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0bBytes) else {
                return nil
            }
            checkedAny = true
            anyInhibited = anyInhibited || ch0bInhibited

            if hasLegacyCH0CKey {
                guard let ch0c = smc.key(named: "CH0C"), ch0c.dataSize == 1,
                      let ch0cBytes = smc.readBytes(ch0c),
                      let ch0cInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0cBytes) else {
                    return nil
                }
                anyInhibited = anyInhibited || ch0cInhibited
            }
        }

        return checkedAny ? anyInhibited : nil
    }

    /// Returns `true` if any direct charging-inhibit key (`CH0B`, `CH0C`, `CHTE`) is currently non-zero.
    /// Used on `.firmwareBF` Macs so failed heat-protection or force-discharge clears are retried automatically.
    func readAnyDirectChargingKeyInhibited() -> Bool? {
        guard let smc else { return nil }
        var anyInhibited = false
        var checkedAny = false
        if hasTahoeCHTEKey {
            guard let inhibited = readTahoeCHTEInhibited() else { return nil }
            checkedAny = true
            anyInhibited = anyInhibited || inhibited
        }
        if hasLegacyCH0BKey {
            guard let ch0b = smc.key(named: "CH0B"), ch0b.dataSize == 1,
                  let ch0bBytes = smc.readBytes(ch0b),
                  let ch0bInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0bBytes) else {
                return nil
            }
            checkedAny = true
            anyInhibited = anyInhibited || ch0bInhibited
            if hasLegacyCH0CKey {
                guard let ch0c = smc.key(named: "CH0C"), ch0c.dataSize == 1,
                      let ch0cBytes = smc.readBytes(ch0c),
                      let ch0cInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0cBytes) else {
                    return nil
                }
                anyInhibited = anyInhibited || ch0cInhibited
            }
        }
        return checkedAny ? anyInhibited : false
    }

    /// Writes direct charging-inhibit key(s) (`CH0B`/`CH0C` and/or `CHTE`) when present on `.firmwareBF` Macs
    /// (for example during heat protection pause or force-discharge) and verifies via read-back.
    func setDirectChargingInhibitIfAvailable(_ inhibit: Bool) -> BatteryLimitErrorCode? {
        guard let smc else { return .unsupportedHardware }
        var wroteAny = false
        if hasLegacyCH0BKey {
            for entry in BatteryLimitPolicy.chargingBytes(family: .legacyCH0B, inhibit: inhibit) {
                guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                    if entry.key == "CH0C" { continue }
                    return .smcWriteFailed
                }
                do {
                    try smc.writeBytes(entry.bytes, to: key)
                    wroteAny = true
                } catch {
                    return .smcWriteFailed
                }
            }
        }
        if hasTahoeCHTEKey {
            for entry in BatteryLimitPolicy.chargingBytes(family: .tahoeCHTE, inhibit: inhibit) {
                guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                    return .smcWriteFailed
                }
                do {
                    try smc.writeBytes(entry.bytes, to: key)
                    wroteAny = true
                } catch {
                    return .smcWriteFailed
                }
            }
        }
        guard wroteAny else { return nil }
        if hasLegacyCH0BKey {
            guard let ch0b = smc.key(named: "CH0B"), ch0b.dataSize == 1,
                  let ch0bBytes = smc.readBytes(ch0b),
                  let ch0bInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0bBytes),
                  ch0bInhibited == inhibit else {
                return .readBackMismatch
            }
            if hasLegacyCH0CKey {
                guard let ch0c = smc.key(named: "CH0C"), ch0c.dataSize == 1,
                      let ch0cBytes = smc.readBytes(ch0c),
                      let ch0cInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0cBytes),
                      ch0cInhibited == inhibit else {
                    return .readBackMismatch
                }
            }
        }
        if hasTahoeCHTEKey {
            guard let chteObserved = readTahoeCHTEInhibited(), chteObserved == inhibit else {
                return .readBackMismatch
            }
        }
        return nil
    }

    /// Writes the whitelisted charging key(s) and verifies via read-back.
    /// - When `inhibit == true`: verifies all required inhibit keys read back inhibited (including
    ///   the secondary key if `mirrorSecondaryKey` is enabled on a dual-key Mac).
    /// - When `inhibit == false`: clears EVERY existing charging key (`bfF0`, `CH0B`, `CH0C`, `CHTE`),
    ///   propagates write errors, and verifies via `readAnyChargingKeyInhibited() == false` so
    ///   disable/unregister/restore never reports success while any key still blocks charging.
    func setChargingInhibited(_ inhibit: Bool, mirrorSecondaryKey: Bool = false) -> BatteryLimitErrorCode? {
        guard let smc, chargingKeyFamily != .unsupported else {
            return .unsupportedHardware
        }

        if !inhibit {
            if hasFirmwareBFKeys {
                if let err = setFirmwareChargeLimit(enabled: false, lower: 0, upper: 0) {
                    return err
                }
            }
            if hasLegacyCH0BKey {
                for entry in BatteryLimitPolicy.chargingBytes(family: .legacyCH0B, inhibit: false) {
                    guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                        if entry.key == "CH0C" { continue }
                        return .smcWriteFailed
                    }
                    do { try smc.writeBytes(entry.bytes, to: key) } catch { return .smcWriteFailed }
                }
            }
            if hasTahoeCHTEKey {
                for entry in BatteryLimitPolicy.chargingBytes(family: .tahoeCHTE, inhibit: false) {
                    guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                        return .smcWriteFailed
                    }
                    do { try smc.writeBytes(entry.bytes, to: key) } catch { return .smcWriteFailed }
                }
            }
            guard let anyStillInhibited = readAnyChargingKeyInhibited(), anyStillInhibited == false else {
                return .readBackMismatch
            }
            return nil
        }

        if chargingKeyFamily == .firmwareBF {
            if hasLegacyCH0BKey || hasTahoeCHTEKey {
                return setDirectChargingInhibitIfAvailable(true)
            }
            return nil
        }

        let writes = BatteryLimitPolicy.chargingBytes(family: chargingKeyFamily, inhibit: true)
        guard !writes.isEmpty else { return .unsupportedHardware }

        for entry in writes {
            guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                // CH0C is optional on some Macs if CH0B exists; require the primary key.
                if entry.key == "CH0C" { continue }
                return .unsupportedHardware
            }
            do {
                try smc.writeBytes(entry.bytes, to: key)
            } catch {
                return .smcWriteFailed
            }
        }
        if mirrorSecondaryKey {
            if chargingKeyFamily == .legacyCH0B && hasTahoeCHTEKey {
                for entry in BatteryLimitPolicy.chargingBytes(family: .tahoeCHTE, inhibit: true) {
                    guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                        return .smcWriteFailed
                    }
                    do { try smc.writeBytes(entry.bytes, to: key) } catch { return .smcWriteFailed }
                }
            } else if chargingKeyFamily == .tahoeCHTE && hasLegacyCH0BKey {
                for entry in BatteryLimitPolicy.chargingBytes(family: .legacyCH0B, inhibit: true) {
                    guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                        if entry.key == "CH0C" { continue }
                        return .smcWriteFailed
                    }
                    do { try smc.writeBytes(entry.bytes, to: key) } catch { return .smcWriteFailed }
                }
            }
        }
        guard let observed = readChargingInhibited(requireSecondaryMirror: mirrorSecondaryKey), observed == true else {
            return .readBackMismatch
        }
        return nil
    }

    /// Writes the whitelisted adapter-block (force discharge) key and verifies via read-back.
    func setForceDischarge(_ enable: Bool) -> BatteryLimitErrorCode? {
        guard let smc else {
            return (enable || dischargeKeyFamily != .unsupported) ? .smcWriteFailed : nil
        }
        guard dischargeKeyFamily != .unsupported else {
            return enable ? .unsupportedHardware : nil
        }
        let writes = BatteryLimitPolicy.dischargeBytes(family: dischargeKeyFamily, forceDischarge: enable)
        guard let entry = writes.first,
              let key = smc.key(named: entry.key),
              Int(key.dataSize) == entry.bytes.count else {
            return .smcWriteFailed
        }
        do {
            try smc.writeBytes(entry.bytes, to: key)
        } catch {
            return .smcWriteFailed
        }
        guard let observed = readDischargingForced(), observed == enable else { return .readBackMismatch }
        return nil
    }

    /// Best-effort MagSafe LED sync; never fails the main charging operation.
    func setMagSafeLED(_ color: BatteryLimitLEDColor) {
        guard let smc, supportsMagSafeLED,
              let key = smc.key(named: "ACLC"),
              key.dataSize == 1 else { return }
        let bytes = BatteryLimitPolicy.magSafeLEDBytes(color: color)
        try? smc.writeBytes(bytes, to: key)
    }

    /// Restores normal charging, re-enables adapter power, and resets MagSafe LED to auto.
    @discardableResult
    func restoreNormalCharging() -> BatteryLimitErrorCode? {
        let dischargeErr = setForceDischarge(false)
        let chargeErr = setChargingInhibited(false)
        setMagSafeLED(.auto)
        return chargeErr ?? dischargeErr
    }
}
