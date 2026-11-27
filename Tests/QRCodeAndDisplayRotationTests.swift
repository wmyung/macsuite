// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum QRCodeAndDisplayRotationTests {
    static func run(_ suite: TestSuite) {
        // 1. Offline QR Code Generator
        suite.expect(QRCodeGeneratorSupport.normalizedPayload("  https://example.com  ") == "https://example.com",
                     "trims valid QR payload")
        suite.expect(QRCodeGeneratorSupport.normalizedPayload("   \n\t  ") == nil,
                     "rejects whitespace-only QR payload")
        suite.expect(QRCodeGeneratorSupport.normalizedPayload(String(repeating: "a", count: 3000)) == nil,
                     "rejects oversized QR payload above 2953 bytes")

        let qrImg = QRCodeGeneratorSupport.renderCGImage(
            payload: "https://github.com/wmyung/macsuite",
            correctionLevel: .medium,
            pixelSize: 512,
            caption: "MacSuite"
        )
        suite.expect(qrImg != nil && (qrImg?.width ?? 0) == 512,
                     "renders crisp 512px CoreImage QR code with caption offline")

        let png = QRCodeGeneratorSupport.pngData(
            payload: "https://github.com/wmyung/macsuite",
            correctionLevel: .high,
            pixelSize: 512
        )
        let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        suite.expect(png != nil && Array((png ?? Data()).prefix(4)) == pngMagic,
                     "exports valid PNG bytes for QR code")

        // 2. Display Rotation Support
        suite.expect(DisplayRotationAngle(clampingDegrees: 0) == .deg0
                     && DisplayRotationAngle(clampingDegrees: 90) == .deg90
                     && DisplayRotationAngle(clampingDegrees: 180) == .deg180
                     && DisplayRotationAngle(clampingDegrees: 270) == .deg270
                     && DisplayRotationAngle(clampingDegrees: -90) == .deg270
                     && DisplayRotationAngle(clampingDegrees: 450) == .deg90,
                     "normalizes arbitrary rotation degrees to 0/90/180/270")

        suite.expect(DisplayRotationAngle.deg0.nextClockwise == .deg90
                     && DisplayRotationAngle.deg90.nextClockwise == .deg180
                     && DisplayRotationAngle.deg180.nextClockwise == .deg270
                     && DisplayRotationAngle.deg270.nextClockwise == .deg0,
                     "cycles 90 degrees clockwise cleanly")

        let kSerial = DisplayRotationSupport.stableMonitorKey(vendor: 1552, model: 4100, serial: 9988, uuidString: "AAA")
        let kUUID1 = DisplayRotationSupport.stableMonitorKey(vendor: 1552, model: 4100, serial: 0, uuidString: "1111-AAAA")
        let kUUID2 = DisplayRotationSupport.stableMonitorKey(vendor: 1552, model: 4100, serial: 0, uuidString: "2222-BBBB")
        suite.expect(kSerial == "1552:4100:s9988" && kUUID1 != kUUID2,
                     "distinguishes identical serial-0 external monitors via display UUID")

        var rules: [DisplayRotationShortcutRule] = []
        rules = DisplayRotationSupport.upsertRule(
            in: rules, monitorKey: kUUID1, monitorName: "Left",
            action: .cycleClockwise, shortcutStorage: "control+option+command:15"
        )
        rules = DisplayRotationSupport.upsertRule(
            in: rules, monitorKey: kUUID2, monitorName: "Right",
            action: .set90, shortcutStorage: "control+option+command:15"
        )
        suite.expect(rules.count == 1 && rules[0].monitorKey == kUUID2,
                     "replaces conflicting duplicate rotation shortcut cleanly across monitors")

        let encoded = DisplayRotationSupport.encodeRules(rules)
        let decoded = DisplayRotationSupport.decodeRules(encoded)
        suite.expect(decoded == rules, "round-trips rotation shortcut rules JSON")

        let revert = PersistedDisplayRotationRevert(
            monitorKey: kUUID1,
            displayID: 77,
            previousAngle: .deg0,
            deadline: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let decodedRevert = DisplayRotationSupport.decodePendingRevert(
            DisplayRotationSupport.encodePendingRevert(revert)
        )
        suite.expect(decodedRevert == revert, "round-trips persisted crash-recovery rotation revert state")

        // 3. Settings Window stable frame restoration
        let screenA = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let screenB = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
        let size = CGSize(width: 900, height: 640)
        let onB = SettingsWindowSupport.restoredFrame(
            savedOrigin: CGPoint(x: 2100, y: 200),
            size: size,
            attachedVisibleFrames: [screenA, screenB],
            fallbackVisible: screenA
        )
        suite.expect(onB.origin == CGPoint(x: 2100, y: 200) && onB.size == size,
                     "preserves exact saved Settings window position on secondary monitor without jumping")

        let disconnected = SettingsWindowSupport.restoredFrame(
            savedOrigin: CGPoint(x: 6000, y: 200),
            size: size,
            attachedVisibleFrames: [screenA],
            fallbackVisible: screenA
        )
        suite.expect(screenA.contains(disconnected),
                     "centers Settings window onto fallback screen only when saved display is disconnected")
    }
}
