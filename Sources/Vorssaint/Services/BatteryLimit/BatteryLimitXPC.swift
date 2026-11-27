// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum BatteryLimitIdentifiers {
    /// Single shared hardware lock across release & dev builds so two daemons can never race on SMC.
    static let lockPath = "/var/run/macsuite-battery-limit.lock"

    #if VORSSAINT_DEVELOPMENT
    static let appBundleID = "com.wmyung.macsuite.dev"
    static let configDirectory = "/Library/Application Support/MacSuite-Dev"
    #else
    static let appBundleID = "com.wmyung.macsuite"
    static let configDirectory = "/Library/Application Support/MacSuite"
    #endif

    static let configFileName = "battery-limit.json"
    static let helperID = "\(appBundleID).battery-limit"
    static let plistName = "\(helperID).plist"
    static let configPath = "\(configDirectory)/\(configFileName)"

    static var appCodeRequirement: String {
        MacSuiteXPCRequirement.requirement(forIdentifier: appBundleID)
    }

    static var helperCodeRequirement: String {
        MacSuiteXPCRequirement.requirement(forIdentifier: helperID)
    }
}

/// High-level XPC protocol ONLY — never exposes raw SMC key writes.
@objc protocol BatteryLimitXPCProtocol {
    func status(withReply reply: @escaping (Data) -> Void)
    func applyConfiguration(_ configurationData: Data, withReply reply: @escaping (Data) -> Void)
    func restoreNormalCharging(withReply reply: @escaping (Data) -> Void)
    func prepareForUnregister(withReply reply: @escaping (Data) -> Void)
}

enum BatteryLimitIPC {
    static let maxPayloadBytes = 4096

    static func encode(_ response: BatteryLimitResponse) -> Data {
        (try? JSONEncoder().encode(response))
            ?? Data(#"{"succeeded":false,"snapshot":{"hasBattery":false,"externalConnected":false,"isCharging":false,"isChargingInhibited":false,"isDischargingForced":false,"chargingKeyFamily":"unsupported","dischargeKeyFamily":"unsupported","activeConfiguration":{"enabled":false,"limitPercent":80,"hysteresisPercent":5,"controlMagSafeLED":true,"mode":"maintain"}},"error":"smcWriteFailed"}"#.utf8)
    }

    static func decodeResponse(_ data: Data) -> BatteryLimitResponse? {
        guard data.count <= maxPayloadBytes * 4 else { return nil }
        return try? JSONDecoder().decode(BatteryLimitResponse.self, from: data)
    }

    static func encode(_ config: BatteryLimitConfiguration) -> Data? {
        guard BatteryLimitPolicy.validConfiguration(config) else { return nil }
        return try? JSONEncoder().encode(config)
    }

    static func decodeConfiguration(_ data: Data) -> BatteryLimitConfiguration? {
        guard data.count <= maxPayloadBytes,
              let cfg = try? JSONDecoder().decode(BatteryLimitConfiguration.self, from: data),
              BatteryLimitPolicy.validConfiguration(cfg) else { return nil }
        return cfg.sanitized
    }
}
