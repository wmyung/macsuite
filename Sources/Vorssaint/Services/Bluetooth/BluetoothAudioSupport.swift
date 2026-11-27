// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum BluetoothAudioKind: String, Codable, Equatable {
    case airPodsPro
    case airPods
    case headphones
    case earbuds
    case speaker

    var sfSymbolName: String {
        switch self {
        case .airPodsPro: return "airpodspro"
        case .airPods: return "airpods"
        case .headphones: return "headphones"
        case .earbuds: return "earbuds"
        case .speaker: return "hifispeaker"
        }
    }
}

struct BluetoothAudioDeviceInfo: Identifiable, Equatable, Hashable {
    let address: String
    let name: String
    let isConnected: Bool
    let kind: BluetoothAudioKind
    let batteryPercent: Int?

    var id: String { address.lowercased() }
}

struct AudioInputCandidate: Identifiable, Equatable, Hashable {
    let uid: String
    let name: String
    let isBuiltIn: Bool
    let isBluetooth: Bool
    let isCurrentDefault: Bool

    var id: String { uid }
}

/// Pure Bluetooth Class-of-Device & microphone-lock policy covering BOTH AirPods
/// and all standard third-party Bluetooth earphones/headphones (Sony, Bose, Galaxy Buds, Beats, etc.).
enum BluetoothAudioClassifier {
    /// Bluetooth SIG Major Device Class 0x04 = Audio/Video.
    static let majorClassAudioVideo: UInt32 = 0x04
    /// Bluetooth SIG Major Device Class 0x05 = Peripheral (mice, keyboards, trackpads).
    static let majorClassPeripheral: UInt32 = 0x05

    static func isAudioDevice(majorClass: UInt32,
                              minorClass: UInt32,
                              name: String,
                              hasAudioService: Bool) -> Bool {
        if majorClass == majorClassPeripheral { return false }
        if majorClass == majorClassAudioVideo { return true }
        if hasAudioService { return true }
        let lower = name.lowercased()
        let audioHints = [
            "airpods", "buds", "beats", "bose", "wh-1000", "wf-1000",
            "headphone", "headset", "earphone", "earbud", "pods",
            "sennheiser", "marshall", "jabra", "b&o", "beoplay",
            "shokz", "soundcore", "momentum", "quietcomfort", "speaker", "homepod"
        ]
        return audioHints.contains { lower.contains($0) }
    }

    static func classifyKind(minorClass: UInt32, name: String) -> BluetoothAudioKind {
        let lower = name.lowercased()
        if lower.contains("airpods pro") { return .airPodsPro }
        if lower.contains("airpods max") { return .headphones }
        if lower.contains("airpods") { return .airPods }
        if lower.contains("buds") || lower.contains("wf-") || lower.contains("earbud") || lower.contains("earphone") {
            return .earbuds
        }
        if lower.contains("speaker") || minorClass == 0x05 { return .speaker }
        return .headphones
    }

    /// Selects the non-Bluetooth microphone to enforce when a Bluetooth earphone connects.
    /// Returns nil only when no non-Bluetooth input device exists at all.
    static func targetLockedInput(
        candidates: [AudioInputCandidate],
        preferredUID: String?
    ) -> AudioInputCandidate? {
        let nonBT = candidates.filter { !$0.isBluetooth }
        guard !nonBT.isEmpty else { return nil }
        if let preferredUID, !preferredUID.isEmpty,
           let exact = nonBT.first(where: { $0.uid == preferredUID }) {
            return exact
        }
        if let builtIn = nonBT.first(where: \.isBuiltIn) {
            return builtIn
        }
        return nonBT.first
    }
}
