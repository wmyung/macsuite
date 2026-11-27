// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum BluetoothAudioTests {
    static func run(_ suite: TestSuite) {
        // MARK: Universal Bluetooth audio classification (AirPods + third-party earphones)
        suite.expect(BluetoothAudioClassifier.isAudioDevice(majorClass: 0x04, minorClass: 0x06, name: "AirPods Pro", hasAudioService: true),
                     "recognizes AirPods Pro")
        suite.expect(BluetoothAudioClassifier.isAudioDevice(majorClass: 0x04, minorClass: 0x06, name: "WH-1000XM5", hasAudioService: true),
                     "recognizes Sony WH-1000XM5 headphones")
        suite.expect(BluetoothAudioClassifier.isAudioDevice(majorClass: 0x04, minorClass: 0x01, name: "Galaxy Buds2 Pro", hasAudioService: false),
                     "recognizes Samsung Galaxy Buds by Major Class Audio/Video")
        suite.expect(BluetoothAudioClassifier.isAudioDevice(majorClass: 0x00, minorClass: 0x00, name: "Bose QuietComfort Ultra", hasAudioService: true),
                     "recognizes Bose headphones via audio service / name fallback")
        suite.expect(!BluetoothAudioClassifier.isAudioDevice(majorClass: 0x05, minorClass: 0x10, name: "Magic Keyboard", hasAudioService: false),
                     "excludes Bluetooth keyboards (Major Class Peripheral)")
        suite.expect(!BluetoothAudioClassifier.isAudioDevice(majorClass: 0x05, minorClass: 0x20, name: "MX Master 3S", hasAudioService: false),
                     "excludes Bluetooth mice (Major Class Peripheral)")

        suite.expect(BluetoothAudioClassifier.classifyKind(minorClass: 0x06, name: "홍길동의 AirPods Pro") == .airPodsPro,
                     "classifies AirPods Pro icon")
        suite.expect(BluetoothAudioClassifier.classifyKind(minorClass: 0x06, name: "Galaxy Buds3") == .earbuds,
                     "classifies earbuds icon for Galaxy Buds")
        suite.expect(BluetoothAudioClassifier.classifyKind(minorClass: 0x06, name: "WH-1000XM5") == .headphones,
                     "classifies headphones icon for Sony WH-1000XM5")

        // MARK: Mic Lock target selection (never picks a Bluetooth mic)
        let candidates = [
            AudioInputCandidate(uid: "bt-sony", name: "WH-1000XM5", isBuiltIn: false, isBluetooth: true, isCurrentDefault: true),
            AudioInputCandidate(uid: "builtin-mic", name: "MacBook Pro Microphone", isBuiltIn: true, isBluetooth: false, isCurrentDefault: false),
            AudioInputCandidate(uid: "usb-shure", name: "Shure MV7", isBuiltIn: false, isBluetooth: false, isCurrentDefault: false),
        ]

        let autoPick = BluetoothAudioClassifier.targetLockedInput(candidates: candidates, preferredUID: "")
        suite.expect(autoPick?.uid == "builtin-mic", "auto mic lock picks Mac built-in microphone")

        let preferredPick = BluetoothAudioClassifier.targetLockedInput(candidates: candidates, preferredUID: "usb-shure")
        suite.expect(preferredPick?.uid == "usb-shure", "explicit preferred non-Bluetooth USB mic is respected")

        let stalePreferred = BluetoothAudioClassifier.targetLockedInput(candidates: candidates, preferredUID: "disconnected-usb")
        suite.expect(stalePreferred?.uid == "builtin-mic", "falls back to built-in mic if preferred USB mic is unplugged")

        let btPreferredRejected = BluetoothAudioClassifier.targetLockedInput(candidates: candidates, preferredUID: "bt-sony")
        suite.expect(btPreferredRejected?.uid == "builtin-mic", "never locks to a Bluetooth mic even if its UID was stored")
    }
}
