// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import IOKit
import IOKit.ps

/// Hardware controller for Apple Silicon battery charge limiting via SMC and IOKit.
/// Only writes whitelisted battery keys (`CHTE`/`CH0B`/`CH0C`, `CHIE`/`CH0J`/`CH0I`, `ACLC`)
/// and verifies every charging/discharge write with read-back.
final class BatteryLimitHardware {
    struct PowerReading {
        let querySucceeded: Bool
        let hasBattery: Bool
        let chargePercent: Int?
        let externalConnected: Bool
        let isCharging: Bool
    }

    private let smc: SMCClient?
    private let batteryTempKeys: [SMCClient.Key]
    let chargingKeyFamily: BatteryLimitChargingKeyFamily
    let dischargeKeyFamily: BatteryLimitDischargeKeyFamily
    let supportsMagSafeLED: Bool
    /// True when legacy `CH0B` (1-byte) also exists alongside `CHTE` on M1/M2/M3 Macs running macOS Tahoe,
    /// allowing fallback mirroring if `CHTE` alone does not stop charging after sleep/wake.
    let hasLegacyCH0BKey: Bool

    init() {
        let client = SMCClient()
        self.smc = client
        if let client {
            var tempKeys = ["TB0T", "TB1T", "TB2T"].compactMap { client.key(named: $0) }
            if tempKeys.isEmpty {
                tempKeys = client.keys { $0.hasPrefix("TB") }
            }
            self.batteryTempKeys = tempKeys

            let hasCH0B = (client.key(named: "CH0B")?.dataSize == 1)
            self.hasLegacyCH0BKey = hasCH0B

            if let chte = client.key(named: "CHTE"), chte.dataSize == 4 {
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
            self.hasLegacyCH0BKey = false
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
        var percent: Int?
        if let current = props["CurrentCapacity"] as? Int,
           let maxCap = props["MaxCapacity"] as? Int, maxCap > 0 {
            if maxCap == 100 {
                percent = min(max(current, 0), 100)
            } else {
                percent = min(max(Int((Double(current) / Double(maxCap) * 100.0).rounded()), 0), 100)
            }
        }
        return PowerReading(querySucceeded: true, hasBattery: true, chargePercent: percent, externalConnected: external, isCharging: charging)
    }

    func readChargingInhibited(requireLegacyMirror: Bool = false) -> Bool? {
        guard let smc else { return nil }
        switch chargingKeyFamily {
        case .tahoeCHTE:
            guard let key = smc.key(named: "CHTE"),
                  let bytes = smc.readBytes(key),
                  let inhibited = BatteryLimitPolicy.isChargingInhibited(family: .tahoeCHTE, bytes: bytes) else {
                return nil
            }
            if requireLegacyMirror && hasLegacyCH0BKey {
                guard let legacyInhibited = readLegacyCH0BInhibited() else { return nil }
                return inhibited && legacyInhibited
            }
            return inhibited
        case .legacyCH0B:
            return readLegacyCH0BInhibited()
        case .unsupported:
            return nil
        }
    }

    private func readLegacyCH0BInhibited() -> Bool? {
        guard let smc,
              let ch0b = smc.key(named: "CH0B"),
              let ch0bBytes = smc.readBytes(ch0b),
              let ch0bInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0bBytes) else {
            return nil
        }
        // Verify CH0C as well when present; fail closed (nil) if CH0C exists but fails to read.
        if let ch0c = smc.key(named: "CH0C"), ch0c.dataSize == 1 {
            guard let ch0cBytes = smc.readBytes(ch0c),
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
        return BatteryLimitSnapshot(
            hasBattery: power.hasBattery,
            chargePercent: power.chargePercent,
            externalConnected: power.externalConnected,
            isCharging: power.isCharging,
            isChargingInhibited: power.hasBattery ? (readChargingInhibited() ?? false) : false,
            isDischargingForced: power.hasBattery ? (readDischargingForced() ?? false) : false,
            batteryTemperatureC: power.hasBattery ? readBatteryTemperatureC() : nil,
            isHeatProtectionActive: isHeatProtectionActive,
            chargingKeyFamily: chargingKeyFamily,
            dischargeKeyFamily: dischargeKeyFamily,
            activeConfiguration: activeConfig
        )
    }

    /// Returns `true` if ANY existing whitelisted charging key (`CHTE`, `CH0B`, `CH0C`) is currently
    /// inhibiting charging (non-zero). Returns `false` ONLY when every existing key reads back clear (`0`).
    /// Returns `nil` if SMC is unavailable or any existing charging key fails to read.
    func readAnyChargingKeyInhibited() -> Bool? {
        guard let smc, chargingKeyFamily != .unsupported else { return nil }
        var anyInhibited = false
        var checkedAny = false

        if chargingKeyFamily == .tahoeCHTE {
            guard let key = smc.key(named: "CHTE"),
                  let bytes = smc.readBytes(key),
                  let inhibited = BatteryLimitPolicy.isChargingInhibited(family: .tahoeCHTE, bytes: bytes) else {
                return nil
            }
            checkedAny = true
            anyInhibited = anyInhibited || inhibited
        }

        if hasLegacyCH0BKey {
            guard let ch0b = smc.key(named: "CH0B"),
                  let ch0bBytes = smc.readBytes(ch0b),
                  let ch0bInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0bBytes) else {
                return nil
            }
            checkedAny = true
            anyInhibited = anyInhibited || ch0bInhibited

            if let ch0c = smc.key(named: "CH0C"), ch0c.dataSize == 1 {
                guard let ch0cBytes = smc.readBytes(ch0c),
                      let ch0cInhibited = BatteryLimitPolicy.isChargingInhibited(family: .legacyCH0B, bytes: ch0cBytes) else {
                    return nil
                }
                anyInhibited = anyInhibited || ch0cInhibited
            }
        }

        return checkedAny ? anyInhibited : nil
    }

    /// Writes the whitelisted charging key(s) and verifies via read-back.
    /// - When `inhibit == true`: verifies all required inhibit keys read back inhibited (including
    ///   `CH0B`/`CH0C` if `mirrorLegacyCH0B` is enabled on a dual-key Mac).
    /// - When `inhibit == false`: clears EVERY existing charging key (`CHTE`, `CH0B`, `CH0C`),
    ///   propagates write errors, and verifies via `readAnyChargingKeyInhibited() == false` so
    ///   disable/unregister/restore never reports success while any key still blocks charging.
    func setChargingInhibited(_ inhibit: Bool, mirrorLegacyCH0B: Bool = false) -> BatteryLimitErrorCode? {
        guard let smc, chargingKeyFamily != .unsupported else {
            return .unsupportedHardware
        }
        let writes = BatteryLimitPolicy.chargingBytes(family: chargingKeyFamily, inhibit: inhibit)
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
        if chargingKeyFamily == .tahoeCHTE && hasLegacyCH0BKey && (mirrorLegacyCH0B || !inhibit) {
            for entry in BatteryLimitPolicy.chargingBytes(family: .legacyCH0B, inhibit: inhibit) {
                guard let key = smc.key(named: entry.key), Int(key.dataSize) == entry.bytes.count else {
                    if entry.key == "CH0C" { continue }
                    return .smcWriteFailed
                }
                do {
                    try smc.writeBytes(entry.bytes, to: key)
                } catch {
                    return .smcWriteFailed
                }
            }
        }
        if inhibit {
            guard let observed = readChargingInhibited(requireLegacyMirror: mirrorLegacyCH0B), observed == true else {
                return .readBackMismatch
            }
        } else {
            guard let anyStillInhibited = readAnyChargingKeyInhibited(), anyStillInhibited == false else {
                return .readBackMismatch
            }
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
