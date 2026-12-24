// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import CryptoKit
import CSystemBridge
import Darwin
import Foundation
import Security

/// Full unit test suite for integrated TailIME Core + CSystemBridge.
enum TailIMETests {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String = "Assertion failed",
                              file: String = #fileID, line: Int = #line) throws {
        if !condition() {
            throw Failure(description: "\(file):\(line): \(message)")
        }
    }

    private static func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "",
                                                 file: String = #fileID, line: Int = #line) throws {
        if lhs != rhs {
            throw Failure(description: "\(file):\(line): expected \(rhs), got \(lhs) \(message)")
        }
    }

    private static func unwrap<T>(_ value: T?, _ message: String = "Unexpected nil",
                                  file: String = #fileID, line: Int = #line) throws -> T {
        guard let value else { throw Failure(description: "\(file):\(line): \(message)") }
        return value
    }

    private static func checkThrows<E: Error & Equatable>(_ expected: E, file: String = #fileID, line: Int = #line,
                                                          _ body: () throws -> Void) throws {
        do {
            try body()
            throw Failure(description: "\(file):\(line): expected error \(expected) but succeeded")
        } catch let err as E {
            if err != expected {
                throw Failure(description: "\(file):\(line): expected error \(expected), got \(err)")
            }
        } catch {
            throw Failure(description: "\(file):\(line): expected error \(expected), got \(error)")
        }
    }

    private static func test(_ suite: TestSuite, _ name: String, _ body: () throws -> Void) {
        do {
            try body()
            suite.expect(true, name)
        } catch {
            suite.expect(false, "\(name): \(error)")
        }
    }

    static func run(_ suite: TestSuite) {
        // MARK: 1. WireProtocol & CryptoIdentity

        test(suite, "Curve25519 ECDH derives identical per-peer HMAC keys, 6-digit SAS, and cross-OS golden vectors") {
            let macA = CryptoIdentity.generateEphemeral()
            let macB = CryptoIdentity.generateEphemeral()
            let macC = CryptoIdentity.generateEphemeral()

            let keyAB = try unwrap(macA.derivePeerHMACKey(peerPublicKeyBase64: macB.publicKeyBase64))
            let keyBA = try unwrap(macB.derivePeerHMACKey(peerPublicKeyBase64: macA.publicKeyBase64))
            try checkEqual(keyAB, keyBA)

            let sasAB = try unwrap(macA.confirmationCode(peerPublicKeyBase64: macB.publicKeyBase64))
            let sasBA = try unwrap(macB.confirmationCode(peerPublicKeyBase64: macA.publicKeyBase64))
            try checkEqual(sasAB, sasBA)
            try checkEqual(sasAB.count, 7)

            let keyAC = try unwrap(macA.derivePeerHMACKey(peerPublicKeyBase64: macC.publicKeyBase64))
            try check(keyAB != keyAC, "Different peer must have distinct HMAC key")

            // Cross-OS macOS Swift (CryptoKit) <-> Windows Go golden vector
            let rawA = Data((0..<32).map { UInt8(0x01 + $0) })
            let rawB = Data((0..<32).map { UInt8(0x21 + $0) })
            let detA = CryptoIdentity(privateKey: try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawA))
            let detB = CryptoIdentity(privateKey: try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawB))
            try checkEqual(detA.deviceID, "aaa8fff703b50b2297f4f6e13508f724")
            try checkEqual(detB.deviceID, "4457134794559182226754e9dd2f1083")
            try checkEqual(try unwrap(detA.confirmationCode(peerPublicKeyBase64: detB.publicKeyBase64)), "847-839")
            let detKey = try unwrap(detA.derivePeerHMACKey(peerPublicKeyBase64: detB.publicKeyBase64))
            let detHex = detKey.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
            try checkEqual(detHex, "6f351c0e9ccf5b46d5103e9a2cb40eba54edadfc128222dfc946c0fda59ec617")
        }

        test(suite, "Pairing token round-trip succeeds and rejects tampered tokens") {
            let macA = CryptoIdentity.generateEphemeral()
            let token = try unwrap(macA.exportPairingToken(hostName: "mac-desk", tailscaleIP: "100.64.0.10", port: 39418))
            try check(token.hasPrefix("TKP1:"))

            let decoded = try unwrap(CryptoIdentity.decodePairingToken(token))
            try checkEqual(decoded.deviceID, macA.deviceID)
            try checkEqual(decoded.name, "mac-desk")
            try checkEqual(decoded.tailscaleIP, "100.64.0.10")
            try checkEqual(decoded.port, 39418)
            try check(CryptoIdentity.decodePairingToken(token + "x") == nil)
        }

        test(suite, "CryptoIdentity Keychain loader NEVER overwrites existing key on ACL denial or cancel") {
            try checkEqual(CryptoIdentity.macSuiteKeychainService, "com.wmyung.macsuite.tailime.identity")
            let originalKey = Curve25519.KeyAgreement.PrivateKey()
            let expectedID = CryptoIdentity(privateKey: originalKey).deviceID

            var addCount = 0
            var updateCount = 0
            let loaded = CryptoIdentity.loadOrCreateWithStore(
                read: { .found(originalKey.rawRepresentation) },
                add: { _ in addCount += 1; return errSecSuccess },
                update: { _ in updateCount += 1; return errSecSuccess }
            )
            try checkEqual(loaded.identity?.deviceID, expectedID)
            try checkEqual(loaded.isPersistent, true)
            try check(loaded.errorStatus == nil)
            try checkEqual(addCount, 0)
            try checkEqual(updateCount, 0)

            for deniedStatus in [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed] {
                var deniedAdds = 0
                var deniedUpdates = 0
                let res = CryptoIdentity.loadOrCreateWithStore(
                    read: { .accessDenied(deniedStatus) },
                    add: { _ in deniedAdds += 1; return errSecSuccess },
                    update: { _ in deniedUpdates += 1; return errSecSuccess }
                )
                try check(res.identity == nil, "Must not silently mint a new identity on \(deniedStatus)")
                try checkEqual(res.isPersistent, false)
                try checkEqual(res.errorStatus, deniedStatus)
                try checkEqual(deniedAdds, 0)
                try checkEqual(deniedUpdates, 0)
            }

            var savedBytes: Data?
            var notFoundUpdates = 0
            let created = CryptoIdentity.loadOrCreateWithStore(
                read: { .notFound },
                add: { savedBytes = $0; return errSecSuccess },
                update: { _ in notFoundUpdates += 1; return errSecSuccess }
            )
            try checkEqual(created.isPersistent, true)
            try checkEqual(notFoundUpdates, 0)
            try checkEqual(savedBytes?.count, 32)
            let reloaded = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: unwrap(savedBytes))
            try checkEqual(CryptoIdentity(privateKey: reloaded).deviceID, created.identity?.deviceID)

            let saveFail = CryptoIdentity.loadOrCreateWithStore(
                read: { .notFound },
                add: { _ in errSecDuplicateItem },
                update: { _ in errSecSuccess }
            )
            try checkEqual(saveFail.isPersistent, false)
            try checkEqual(saveFail.errorStatus, errSecDuplicateItem)

            var corruptAdds = 0
            var repairedBytes: Data?
            let repaired = CryptoIdentity.loadOrCreateWithStore(
                read: { .found(Data([0x01, 0x02])) },
                add: { _ in corruptAdds += 1; return errSecSuccess },
                update: { repairedBytes = $0; return errSecSuccess }
            )
            try checkEqual(repaired.isPersistent, true)
            try checkEqual(corruptAdds, 0)
            try checkEqual(repairedBytes?.count, 32)
        }

        test(suite, "Authenticated TIV1 packet round-trip, tamper rejection, and clock skew") {
            let macA = CryptoIdentity.generateEphemeral()
            let macB = CryptoIdentity.generateEphemeral()
            let key = try unwrap(macA.derivePeerHMACKey(peerPublicKeyBase64: macB.publicKeyBase64))
            let nowMs: UInt64 = 1_760_000_000_000

            let msg = WireMessage(
                cmd: .set,
                senderDeviceID: macA.deviceID,
                senderName: "mac-laptop",
                bootSessionID: "boot-1",
                seq: 42,
                targetLanguage: .korean
            )

            let packet = try WirePacketCodec.encode(message: msg, key: key, timestampMs: nowMs, nonce: 999)
            let decoded = try WirePacketCodec.decode(data: packet, nowMs: nowMs + 100) { sender in
                sender == macA.deviceID ? key : nil
            }
            try checkEqual(decoded.authenticated, true)
            try checkEqual(decoded.nonce, 999)
            try checkEqual(decoded.message, msg)

            var tamperedMAC = packet
            tamperedMAC[tamperedMAC.count - 1] ^= 0x01
            try checkThrows(WirePacketError.invalidHMAC) {
                _ = try WirePacketCodec.decode(data: tamperedMAC, nowMs: nowMs) { _ in key }
            }

            var tamperedHdr = packet
            tamperedHdr[12] ^= 0x01
            try checkThrows(WirePacketError.invalidHMAC) {
                _ = try WirePacketCodec.decode(data: tamperedHdr, nowMs: nowMs) { _ in key }
            }

            try checkThrows(WirePacketError.timestampOutOfWindow) {
                _ = try WirePacketCodec.decode(data: packet, nowMs: nowMs + 400_000) { _ in key }
            }
        }

        test(suite, "Unauthenticated commands rejected except valid pairHello") {
            let macA = CryptoIdentity.generateEphemeral()
            let nowMs: UInt64 = 1_760_000_000_000

            let setMsg = WireMessage(cmd: .set, senderDeviceID: macA.deviceID, bootSessionID: "b1", seq: 1, targetLanguage: .english)
            try checkThrows(WirePacketError.unauthenticatedCommandNotAllowed) {
                _ = try WirePacketCodec.encode(message: setMsg, key: nil, timestampMs: nowMs)
            }

            let hello = WireMessage(
                cmd: .pairHello,
                senderDeviceID: macA.deviceID,
                senderName: "mac-desk",
                bootSessionID: "b1",
                seq: 1,
                publicKeyBase64: macA.publicKeyBase64
            )
            let packet = try WirePacketCodec.encode(message: hello, key: nil, timestampMs: nowMs)
            let decoded = try WirePacketCodec.decode(data: packet, nowMs: nowMs) { _ in nil }
            try checkEqual(decoded.authenticated, false)
            try checkEqual(decoded.message.cmd, .pairHello)
        }

        test(suite, "Sliding-window replay guard enforces latest-order for mutating commands and caches ACK") {
            var guardState = SlidingWindowReplayGuard()

            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 1, now: 10, isStateMutating: true), .accept)
            let ack1 = WireMessage(cmd: .ack, senderDeviceID: "self", bootSessionID: "b0", seq: 10, replyToSeq: 1, currentLanguage: .korean, ok: true, via: "udp")
            guardState.cacheReply(ack1, senderDeviceID: "peer1", bootSessionID: "b1", seq: 1)

            try checkEqual(
                guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 1, now: 10.04, isStateMutating: true),
                .duplicate(cachedReply: ack1)
            )
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 5, now: 11, isStateMutating: true), .accept)
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 3, now: 11.1, isStateMutating: true), .rejectStaleOrder)
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 4, now: 11.15, isStateMutating: false), .accept)
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 4, now: 11.2, isStateMutating: false), .duplicate(cachedReply: nil))
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 80, now: 12, isStateMutating: true), .accept)
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b1", seq: 2, now: 12.1, isStateMutating: true), .rejectTooOld)
            try checkEqual(guardState.checkAndRecord(senderDeviceID: "peer1", bootSessionID: "b2", seq: 1, now: 13, isStateMutating: true), .accept)
        }

        // MARK: 2. Trigger Engine & Parsers

        test(suite, "Karabiner multi-device config parses selected profile, devices, and complex to_if_alone") {
            let json = """
            {
              "profiles": [
                {
                  "name": "Unused",
                  "selected": false,
                  "simple_modifications": [
                    { "from": { "key_code": "right_command" }, "to": [{ "key_code": "f13" }] }
                  ]
                },
                {
                  "name": "Default profile",
                  "selected": true,
                  "simple_modifications": [
                    { "from": { "key_code": "right_command" }, "to": [{ "key_code": "f18" }] }
                  ],
                  "devices": [
                    {
                      "identifiers": { "is_keyboard": true, "vendor_id": 1452, "product_id": 641 },
                      "simple_modifications": [
                        { "from": { "key_code": "right_command" }, "to": [{ "key_code": "f19" }] }
                      ]
                    },
                    {
                      "identifiers": { "is_keyboard": true, "vendor_id": 1204, "product_id": 1296 },
                      "ignore": true,
                      "simple_modifications": [
                        { "from": { "key_code": "right_option" }, "to": [{ "key_code": "f15" }] }
                      ]
                    }
                  ],
                  "complex_modifications": {
                    "rules": [
                      {
                        "description": "Caps Lock alone -> Ctrl+Space",
                        "manipulators": [
                          {
                            "type": "basic",
                            "from": { "key_code": "caps_lock" },
                            "to_if_alone": [{ "key_code": "spacebar", "modifiers": ["left_control"] }]
                          }
                        ]
                      }
                    ]
                  }
                }
              ]
            }
            """
            let result = KarabinerConfigParser.parse(data: Data(json.utf8))
            try checkEqual(result.profileName, "Default profile")
            let codes = Set(result.detectedTriggers.map(\.keyCode))
            try check(codes.contains(VirtualKeyCode.f18))
            try check(codes.contains(VirtualKeyCode.f19))
            try check(codes.contains(VirtualKeyCode.space))
            try check(!codes.contains(VirtualKeyCode.f13))
            try check(!codes.contains(VirtualKeyCode.f15))
        }

        test(suite, "SymbolicHotkeysParser normalizes SecondaryFn on F-keys") {
            let dict: [String: Any] = [
                "60": ["enabled": 1, "value": ["type": "standard", "parameters": [65535, 79, 8388608]]],
                "61": ["enabled": 0, "value": ["type": "standard", "parameters": [32, 49, 262144]]],
            ]
            let snapshot = SymbolicHotkeysParser.parse(hotkeysDict: dict)
            try checkEqual(snapshot.previousSource?.enabled, true)
            try checkEqual(snapshot.previousSource?.keyCode, VirtualKeyCode.f18)
            try checkEqual(snapshot.previousSource?.modifiers, [])
            try check(snapshot.previousSource?.syntheticPulseFlags.contains(.maskSecondaryFn) == true)
        }

        test(suite, "Safe carrier pair avoids conflicts with user and system triggers") {
            let triggers = [TriggerSpec(keyCode: VirtualKeyCode.f18), TriggerSpec(keyCode: VirtualKeyCode.f19), TriggerSpec(keyCode: VirtualKeyCode.f16)]
            let hotkeys = InputSourceHotkeysSnapshot(
                previousSource: SymbolicHotkeySpec(id: "60", enabled: true, keyCode: VirtualKeyCode.f18, rawModifiers: 0),
                nextSource: nil,
                capsLockSwitchesToABC: false,
                fnKeyChangesInputSource: false
            )
            let pair = TriggerResolver.safeCarrierPair(preferred: CarrierPair(), avoidingTriggers: triggers, systemHotkeys: hotkeys)
            let used: Set<Int64> = [VirtualKeyCode.f18, VirtualKeyCode.f19, VirtualKeyCode.f16]
            try check(!used.contains(pair.koreanKeyCode))
            try check(!used.contains(pair.englishKeyCode))
            try check(!used.contains(pair.probeKeyCode))
            try checkEqual(Set([pair.koreanKeyCode, pair.englishKeyCode, pair.probeKeyCode]).count, 3)
        }

        test(suite, "Owned trigger swallows down, repeat, and matching up even if triggers update mid-hold") {
            let f18 = TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey)
            var matcher = TriggerMatcher(triggers: [f18])

            try checkEqual(matcher.process(KeyEventSample(kind: .keyDown, keyCode: VirtualKeyCode.f18, timestamp: 1.0)), .fireOwned(f18))
            try checkEqual(matcher.process(KeyEventSample(kind: .keyDown, keyCode: VirtualKeyCode.f18, isAutoRepeat: true, timestamp: 1.2)), .swallowOnly)
            matcher.updateTriggers([])
            try checkEqual(matcher.process(KeyEventSample(kind: .keyUp, keyCode: VirtualKeyCode.f18, timestamp: 1.3)), .swallowOnly)
            try checkEqual(matcher.process(KeyEventSample(kind: .keyDown, keyCode: VirtualKeyCode.f18, timestamp: 2.0)), .passThrough)
        }

        test(suite, "Shift+Space guard blocks accidental switch while typing capitals") {
            let shiftSpace = TriggerSpec(keyCode: VirtualKeyCode.space, modifiers: [.shift], kind: .ownedKey)
            var matcher = TriggerMatcher(triggers: [shiftSpace])

            _ = matcher.process(KeyEventSample(kind: .keyDown, keyCode: 0, modifiers: [.shift], timestamp: 1.0))
            try checkEqual(matcher.process(KeyEventSample(kind: .keyDown, keyCode: VirtualKeyCode.space, modifiers: [.shift], timestamp: 1.05)), .passThrough)

            _ = matcher.process(KeyEventSample(kind: .flagsChanged, keyCode: VirtualKeyCode.leftShift, modifiers: [], timestamp: 1.2))
            try checkEqual(matcher.process(KeyEventSample(kind: .keyDown, keyCode: VirtualKeyCode.space, modifiers: [.shift], timestamp: 1.3)), .fireOwned(shiftSpace))
        }

        test(suite, "Standalone modifier tap fires only on clean short press") {
            let rightCmd = TriggerSpec(keyCode: VirtualKeyCode.rightCommand, modifiers: [], kind: .modifierTap)
            var matcher = TriggerMatcher(triggers: [rightCmd])

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightCommand,
                modifiers: [.command], rawFlags: CGEventFlags.maskCommand.rawValue | 0x10, timestamp: 10.0
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightCommand,
                modifiers: [], rawFlags: 0, timestamp: 10.12
            )), .fireObserved(rightCmd))

            _ = matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightCommand,
                modifiers: [.command], rawFlags: CGEventFlags.maskCommand.rawValue | 0x10, timestamp: 11.0
            ))
            _ = matcher.process(KeyEventSample(kind: .keyDown, keyCode: 8, modifiers: [.command], timestamp: 11.05))
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightCommand,
                modifiers: [], rawFlags: 0, timestamp: 11.15
            )), .passThrough)

            _ = matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightCommand,
                modifiers: [.command], rawFlags: CGEventFlags.maskCommand.rawValue | 0x10, timestamp: 12.0
            ))
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightCommand,
                modifiers: [], rawFlags: 0, timestamp: 12.5
            )), .passThrough)
        }

        test(suite, "TriggerResolver preserves macOS Hotkey 61 untouched when Hotkey 60 is enabled") {
            let hotkeys = InputSourceHotkeysSnapshot(
                previousSource: SymbolicHotkeySpec(id: "60", enabled: true, keyCode: VirtualKeyCode.f18, rawModifiers: 0),
                nextSource: SymbolicHotkeySpec(id: "61", enabled: true, keyCode: VirtualKeyCode.space, rawModifiers: UInt64(CGEventFlags.maskControl.rawValue | CGEventFlags.maskAlternate.rawValue)),
                capsLockSwitchesToABC: false,
                fnKeyChangesInputSource: false
            )
            let resolved = TriggerResolver.resolveActiveTriggers(
                settings: AppSettings(),
                systemHotkeys: hotkeys,
                karabiner: KarabinerDiscoveryResult(profileName: nil, detectedTriggers: [])
            )
            try check(resolved.contains { $0.keyCode == VirtualKeyCode.f18 })
            try check(!resolved.contains { $0.keyCode == VirtualKeyCode.space }, "Hotkey 61 must stay untouched when Hotkey 60 is enabled")
        }

        test(suite, "Caps Lock observed trigger tracks physical down/up, rapid double-taps, and chords") {
            let capsSpec = TriggerSpec(keyCode: VirtualKeyCode.capsLock, modifiers: [], kind: .systemObserved, origin: .systemHotkey)
            var matcher = TriggerMatcher(triggers: [capsSpec])

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: true, timestamp: 10.00
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: false, timestamp: 10.07
            )), .fireObserved(capsSpec))

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: true, timestamp: 10.18
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: false, timestamp: 10.25
            )), .fireObserved(capsSpec))

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: true, timestamp: 11.00
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: false, timestamp: 11.26
            )), .fireObserved(capsSpec))

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: 0, isKeyPhysicallyDown: true, timestamp: 12.00
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: true, timestamp: 12.45
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: false, timestamp: 12.60
            )), .passThrough)

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: true, timestamp: 13.00
            )), .passThrough)
            _ = matcher.process(KeyEventSample(kind: .keyDown, keyCode: 0, modifiers: [], timestamp: 13.05))
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: false, timestamp: 13.12
            )), .passThrough)

            let fnSpec = TriggerSpec(keyCode: VirtualKeyCode.functionKey, modifiers: [], kind: .systemObserved, origin: .systemHotkey)
            var freshMatcher = TriggerMatcher(triggers: [capsSpec, fnSpec])
            try checkEqual(freshMatcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: true, timestamp: 14.00
            )), .passThrough)
            try checkEqual(freshMatcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: false, timestamp: 14.08
            )), .fireObserved(capsSpec))

            try checkEqual(freshMatcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: true, timestamp: 15.00
            )), .passThrough)
            _ = freshMatcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.functionKey,
                modifiers: [], rawFlags: CGEventFlags.maskSecondaryFn.rawValue, timestamp: 15.04
            ))
            try checkEqual(freshMatcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.capsLock,
                modifiers: [], rawFlags: CGEventFlags.maskAlphaShift.rawValue, isKeyPhysicallyDown: false, timestamp: 15.10
            )), .passThrough)
        }

        test(suite, "All left/right control & modifier keys work for standalone tap, Karabiner parsing, and Shift rollover") {
            let lCtrlSpec = TriggerSpec(keyCode: VirtualKeyCode.leftControl, modifiers: [], kind: .modifierTap, origin: .userPreset)
            let rShiftSpec = TriggerSpec(keyCode: VirtualKeyCode.rightShift, modifiers: [], kind: .modifierTap, origin: .userPreset)
            let f18Spec = TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .karabiner)
            var matcher = TriggerMatcher(triggers: [lCtrlSpec, rShiftSpec, f18Spec])

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.leftControl,
                modifiers: [.control], rawFlags: CGEventFlags.maskControl.rawValue | 0x01, timestamp: 20.0
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.leftControl,
                modifiers: [], rawFlags: 0, timestamp: 20.12
            )), .fireObserved(lCtrlSpec))

            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightShift,
                modifiers: [.shift], rawFlags: CGEventFlags.maskShift.rawValue | 0x04, timestamp: 21.0
            )), .passThrough)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .flagsChanged, keyCode: VirtualKeyCode.rightShift,
                modifiers: [], rawFlags: 0, timestamp: 21.10
            )), .fireObserved(rShiftSpec))

            try checkEqual(matcher.process(KeyEventSample(
                kind: .keyDown, keyCode: VirtualKeyCode.f18, modifiers: [.shift], timestamp: 21.8
            )), .passThrough)
            _ = matcher.process(KeyEventSample(kind: .keyDown, keyCode: 0, modifiers: [.shift], timestamp: 21.95))
            try checkEqual(matcher.process(KeyEventSample(
                kind: .keyDown, keyCode: VirtualKeyCode.f18, modifiers: [.shift], timestamp: 22.0
            )), .fireOwned(f18Spec))
            try checkEqual(matcher.process(KeyEventSample(
                kind: .keyUp, keyCode: VirtualKeyCode.f18, modifiers: [], timestamp: 22.05
            )), .swallowOnly)
            try checkEqual(matcher.process(KeyEventSample(
                kind: .keyDown, keyCode: VirtualKeyCode.f18, modifiers: [.command], timestamp: 22.2
            )), .passThrough)

            let karJSON = """
            {
              "profiles": [{
                "name": "Dev",
                "selected": true,
                "simple_modifications": [
                  { "from": { "key_code": "left_control" }, "to": [{ "key_code": "f18" }] },
                  { "from": { "key_code": "right_shift" }, "to": [{ "key_code": "lang1" }] }
                ]
              }]
            }
            """
            let parsed = KarabinerConfigParser.parse(data: Data(karJSON.utf8))
            try check(parsed.detectedTriggers.contains { $0.keyCode == VirtualKeyCode.f18 })
            try check(parsed.detectedTriggers.contains { $0.keyCode == VirtualKeyCode.lang1Hangul })
        }

        // MARK: 3. HoldGate & SwitchGenerationTracker

        test(suite, "HoldGate preserves strict FIFO order across modifiers and down/up pairs") {
            var gate = HoldGate<String>(maxBufferedEvents: 64)
            let gen = gate.arm(now: 100.0, maxDuration: 0.04)
            try check(gate.enqueueIfArmed("shiftDown", kind: .flagsChanged, keyCode: 56, now: 100.005).buffered)
            try check(gate.enqueueIfArmed("hDown", kind: .keyDown, keyCode: 4, now: 100.010).buffered)
            try check(gate.enqueueIfArmed("hUp", kind: .keyUp, keyCode: 4, now: 100.015).buffered)
            try check(gate.enqueueIfArmed("shiftUp", kind: .flagsChanged, keyCode: 56, now: 100.020).buffered)
            try checkEqual(gate.flushIfGeneration(gen, reason: .completed), ["shiftDown", "hDown", "hUp", "shiftUp"])
            try checkEqual(gate.isArmed, false)
        }

        test(suite, "HoldGate discard preserves orphan keyUps and flagsChanged (zero stuck keys)") {
            var gate = HoldGate<String>(maxBufferedEvents: 64)
            _ = gate.arm(now: 50.0, maxDuration: 0.05)
            _ = gate.enqueueIfArmed("priorKeyUp", kind: .keyUp, keyCode: 11, now: 50.005)
            _ = gate.enqueueIfArmed("aDown", kind: .keyDown, keyCode: 0, now: 50.010)
            _ = gate.enqueueIfArmed("aRepeat", kind: .autoRepeat, keyCode: 0, now: 50.015)
            _ = gate.enqueueIfArmed("aUp", kind: .keyUp, keyCode: 0, now: 50.020)
            _ = gate.enqueueIfArmed("shiftUp", kind: .flagsChanged, keyCode: 56, now: 50.025)

            let safeReleases = gate.flush(reason: .focusChanged, discard: true)
            try checkEqual(safeReleases, ["priorKeyUp", "shiftUp"])
            try checkEqual(gate.count, 0)
        }

        test(suite, "HoldGate ignores stale generations and enforces capacity and deadline auto-flush") {
            var gate = HoldGate<Int>(maxBufferedEvents: 3)
            let gen1 = gate.arm(now: 1.0, maxDuration: 0.05)
            _ = gate.enqueueIfArmed(1, kind: .keyDown, keyCode: 1, now: 1.01)
            let gen2 = gate.arm(now: 1.02, maxDuration: 0.05)
            _ = gate.enqueueIfArmed(2, kind: .keyUp, keyCode: 1, now: 1.03)
            try check(gate.flushIfGeneration(gen1, reason: .timeout) == nil)
            try checkEqual(gate.flushIfGeneration(gen2, reason: .completed), [1, 2])

            _ = gate.arm(now: 10.0, maxDuration: 0.05)
            try check(gate.enqueueIfArmed(1, kind: .keyDown, keyCode: 1, now: 10.01).overflowFlush == nil)
            try check(gate.enqueueIfArmed(2, kind: .keyUp, keyCode: 1, now: 10.02).overflowFlush == nil)
            try checkEqual(gate.enqueueIfArmed(3, kind: .keyDown, keyCode: 2, now: 10.03).overflowFlush, [1, 2, 3])

            _ = gate.arm(now: 20.0, maxDuration: 0.03)
            _ = gate.enqueueIfArmed(10, kind: .keyDown, keyCode: 3, now: 20.01)
            try checkEqual(gate.enqueueIfArmed(11, kind: .keyUp, keyCode: 3, now: 20.04).overflowFlush, [10, 11])
        }

        test(suite, "SwitchGenerationTracker prevents stale async IPC from inverting latest switch") {
            let tracker = SwitchGenerationTracker()
            let ipcQueue = DispatchQueue(label: "com.wmyung.macsuite.test.switch-tracker")
            let stateLock = NSLock()
            var simulatedLang: InputLanguage = .english
            var pid2SentForGen1 = false
            var completedGens: [UInt64] = []

            try checkEqual(tracker.canShortCircuitAlreadyAtTarget(true), true)
            try checkEqual(tracker.canShortCircuitAlreadyAtTarget(false), false)

            let pid1Started = DispatchSemaphore(value: 0)
            let allowPID1Finish = DispatchSemaphore(value: 0)
            let allDone = DispatchSemaphore(value: 0)

            let gen1 = tracker.advance()
            tracker.beginInFlightDirectSwitch()
            ipcQueue.async {
                if tracker.isCurrent(gen1) {
                    pid1Started.signal()
                    _ = allowPID1Finish.wait(timeout: .now() + 2.0)
                    stateLock.lock()
                    simulatedLang = .korean
                    stateLock.unlock()
                }
                if tracker.isCurrent(gen1) {
                    stateLock.lock()
                    pid2SentForGen1 = true
                    stateLock.unlock()
                }
                if tracker.isCurrent(gen1) {
                    stateLock.lock()
                    completedGens.append(gen1)
                    stateLock.unlock()
                }
                tracker.endInFlightDirectSwitch()
            }

            try checkEqual(pid1Started.wait(timeout: .now() + 2.0), .success)
            try checkEqual(tracker.hasInFlightDirectSwitch, true)
            try checkEqual(tracker.canShortCircuitAlreadyAtTarget(true), false)

            let gen2 = tracker.advance()
            try checkEqual(tracker.isCurrent(gen1), false)
            try checkEqual(tracker.isCurrent(gen2), true)

            tracker.beginInFlightDirectSwitch()
            ipcQueue.async {
                if tracker.isCurrent(gen2) {
                    stateLock.lock()
                    simulatedLang = .english
                    completedGens.append(gen2)
                    stateLock.unlock()
                }
                tracker.endInFlightDirectSwitch()
                allDone.signal()
            }

            allowPID1Finish.signal()
            try checkEqual(allDone.wait(timeout: .now() + 2.0), .success)

            stateLock.lock()
            let finalLang = simulatedLang
            let pid2Ran = pid2SentForGen1
            let gens = completedGens
            stateLock.unlock()

            try checkEqual(finalLang, .english)
            try checkEqual(pid2Ran, false)
            try checkEqual(gens, [gen2])
            try checkEqual(tracker.hasInFlightDirectSwitch, false)
            try checkEqual(tracker.canShortCircuitAlreadyAtTarget(true), true)
        }

        test(suite, "InputSwitchPathPolicy prefers direct TSM over fragile TextInputSwitcher pulse and alternates rapid toggles") {
            // Whenever direct TSM is available, always use directTSM (even with 2 sources + hotkey enabled)
            // to bypass macOS TextInputSwitcher target-app vs typing-focus mismatch on Electron/ViewBridge apps.
            try checkEqual(
                InputSwitchPathPolicy.primaryPath(
                    directTSMAvailable: true,
                    allowHotkeyPulse: true,
                    hadInFlightDirect: false,
                    enabledSourceCount: 2,
                    hasPreferredPulseHotkey: true
                ),
                .directTSM
            )
            try checkEqual(
                InputSwitchPathPolicy.primaryPath(
                    directTSMAvailable: true,
                    allowHotkeyPulse: false,
                    hadInFlightDirect: false,
                    enabledSourceCount: 2,
                    hasPreferredPulseHotkey: true
                ),
                .directTSM
            )
            // Only fall back to hotkeyPulse when direct TSM symbols are unavailable and all pulse preconditions hold.
            try checkEqual(
                InputSwitchPathPolicy.primaryPath(
                    directTSMAvailable: false,
                    allowHotkeyPulse: true,
                    hadInFlightDirect: false,
                    enabledSourceCount: 2,
                    hasPreferredPulseHotkey: true
                ),
                .hotkeyPulse
            )
            try checkEqual(
                InputSwitchPathPolicy.primaryPath(
                    directTSMAvailable: false,
                    allowHotkeyPulse: true,
                    hadInFlightDirect: true,
                    enabledSourceCount: 2,
                    hasPreferredPulseHotkey: true
                ),
                .directTSM
            )
            try checkEqual(
                InputSwitchPathPolicy.primaryPath(
                    directTSMAvailable: false,
                    allowHotkeyPulse: true,
                    hadInFlightDirect: false,
                    enabledSourceCount: 3,
                    hasPreferredPulseHotkey: true
                ),
                .directTSM
            )
            // Never pick relative hotkeyPulse when alreadyAtTarget is true (prevents Korean -> English inversion).
            try checkEqual(
                InputSwitchPathPolicy.primaryPath(
                    directTSMAvailable: false,
                    allowHotkeyPulse: true,
                    hadInFlightDirect: false,
                    enabledSourceCount: 2,
                    hasPreferredPulseHotkey: true,
                    alreadyAtTarget: true
                ),
                .directTSM
            )
            try checkEqual(
                InputSwitchPathPolicy.shouldForceDirectResync(forceDirectWhenAtTarget: true, directTSMAvailable: true),
                true
            )
            try checkEqual(
                InputSwitchPathPolicy.shouldForceDirectResync(forceDirectWhenAtTarget: true, directTSMAvailable: false),
                false
            )
            try checkEqual(
                InputSwitchPathPolicy.shouldForceDirectResync(forceDirectWhenAtTarget: false, directTSMAvailable: true),
                false
            )

            // Rapid toggle alternation uses in-flight pendingTarget before stale OS-reported language.
            try checkEqual(
                InputSwitchPathPolicy.nextToggleLanguage(pendingTarget: nil, currentReported: .english),
                .korean
            )
            try checkEqual(
                InputSwitchPathPolicy.nextToggleLanguage(pendingTarget: nil, currentReported: .korean),
                .english
            )
            try checkEqual(
                InputSwitchPathPolicy.nextToggleLanguage(pendingTarget: .korean, currentReported: .english),
                .english
            )
            try checkEqual(
                InputSwitchPathPolicy.nextToggleLanguage(pendingTarget: .english, currentReported: .korean),
                .korean
            )
        }

        // MARK: 4. Remote Resolver, Tailscale, SocketInspector & CSystemBridge

        test(suite, "Tailscale JSON parsing, CLI-less fallback, and IPv4/IPv6/interface validation") {
            let json = """
            {
              "Self": {
                "HostName": "mac-laptop",
                "DNSName": "mac-laptop.example.ts.net.",
                "OS": "macOS",
                "TailscaleIPs": ["100.64.0.20", "fd7a:115c:a1e0::20"],
                "Online": true
              },
              "Peer": {
                "node1": {
                  "HostName": "mac-desk",
                  "DNSName": "mac-desk.example.ts.net.",
                  "OS": "macOS",
                  "TailscaleIPs": ["100.64.0.10", "fd7a:115c:a1e0::10"],
                  "Online": true,
                  "Active": true,
                  "CurAddr": "192.0.2.10:41641",
                  "Relay": "tok"
                },
                "node2": {
                  "HostName": "WIN-DESKTOP",
                  "DNSName": "win-desktop.example.ts.net.",
                  "OS": "windows",
                  "TailscaleIPs": ["100.64.0.30"],
                  "Online": true,
                  "Active": false,
                  "CurAddr": "",
                  "Relay": "tok"
                }
              }
            }
            """
            let snapshot = try unwrap(TailscaleDiscovery.parseStatusJSON(Data(json.utf8)))
            try checkEqual(snapshot.fromCLI, true)
            try checkEqual(snapshot.selfNode?.ipv4, "100.64.0.20")
            try checkEqual(snapshot.peers.first?.hostName, "mac-desk")
            try checkEqual(snapshot.peers.first?.isDirectPath, true)
            try checkEqual(snapshot.macPeers.count, 1)
            try checkEqual(snapshot.desktopPeers.count, 2)
            try check(snapshot.desktopPeers.contains(where: { $0.isWindows && $0.hostName == "WIN-DESKTOP" }))

            let dummyPeer = CryptoIdentity.generateEphemeral()
            let winPeerID = CryptoIdentity.generateEphemeral()
            let trusted = [
                TrustedPeerRecord(deviceID: dummyPeer.deviceID, name: "legacy-peer", publicKeyBase64: dummyPeer.publicKeyBase64, lastKnownIP: "100.64.0.10"),
                TrustedPeerRecord(deviceID: winPeerID.deviceID, name: "win-box", publicKeyBase64: winPeerID.publicKeyBase64, lastKnownIP: "100.64.0.30", os: "windows"),
            ]
            let enriched = TailscaleDiscovery.enrichSnapshot(
                nil,
                localIPs: (ipv4: "100.64.0.99", ipv6: "fd7a:115c:a1e0::99"),
                hostName: "mac-air",
                trustedPeers: trusted
            )
            try checkEqual(enriched.fromCLI, false)
            try checkEqual(enriched.selfNode?.ipv4, "100.64.0.99")
            try checkEqual(enriched.selfNode?.ipv6, "fd7a:115c:a1e0::99")
            try checkEqual(enriched.desktopPeers.count, 2)
            let legacyPeer = try unwrap(enriched.peer(matchingIP: "100.64.0.10"))
            try checkEqual(legacyPeer.hostName, "legacy-peer")
            try checkEqual(legacyPeer.os, "unknown")
            try checkEqual(legacyPeer.isMacOS, false)
            try checkEqual(legacyPeer.osShortLabel, "TailIME")
            let winEnriched = try unwrap(enriched.peer(matchingIP: "100.64.0.30"))
            try checkEqual(winEnriched.isWindows, true)
            try checkEqual(winEnriched.isMacOS, false)

            try check(TailscaleIPValidator.isTailscaleIPv4("100.64.0.10"))
            try check(TailscaleIPValidator.isTailscaleIPv4("100.64.0.1"))
            try check(TailscaleIPValidator.isTailscaleIPv4("100.127.255.254"))
            try check(!TailscaleIPValidator.isTailscaleIPv4("100.63.255.255"))
            try check(!TailscaleIPValidator.isTailscaleIPv4("100.128.0.1"))
            try check(!TailscaleIPValidator.isTailscaleIPv4("192.168.1.10"))
            try check(TailscaleIPValidator.isTailscaleIPv6("fd7a:115c:a1e0::10"))
            try check(!TailscaleIPValidator.isTailscaleIPv6("fe80::1"))
            try check(TailscaleIPValidator.isAllowedInterfaceName("utun4", sourceIP: "100.64.0.10"))
            try check(!TailscaleIPValidator.isAllowedInterfaceName("en0", sourceIP: "100.64.0.10"))
            try check(TailscaleIPValidator.isAllowedInterfaceName("lo0", sourceIP: "127.0.0.1"))
        }

        test(suite, "SocketInspector excludes RustDesk server daemons and listening sockets, normalizes dual-stack IPs") {
            try checkEqual(SocketInspector.normalizeIP("::100.64.0.10"), "100.64.0.10")
            try checkEqual(SocketInspector.normalizeIP("::ffff:100.64.0.10"), "100.64.0.10")
            try checkEqual(SocketInspector.normalizeIP("::FFFF:100.64.0.20"), "100.64.0.20")
            try checkEqual(SocketInspector.normalizeIP("fd7a:115c:a1e0::30"), "fd7a:115c:a1e0::30")
            try checkEqual(SocketInspector.normalizeIP("::1"), "::1")

            let sockets: [ActiveSocketEntry] = [
                ActiveSocketEntry(pid: 1075, isTCP: true, isEstablished: false, isListen: true,
                                  localIP: "0.0.0.0", localPort: 21118, remoteIP: "0.0.0.0", remotePort: 0,
                                  processCommandLine: "/Applications/RustDesk.app/Contents/MacOS/RustDesk --server"),
                ActiveSocketEntry(pid: 1075, isTCP: true, isEstablished: true, isListen: false,
                                  localIP: "::100.64.0.10", localPort: 21118, remoteIP: "::100.64.0.20", remotePort: 59417,
                                  processCommandLine: "/Applications/RustDesk.app/Contents/MacOS/RustDesk --server"),
                ActiveSocketEntry(pid: 2048, isTCP: true, isEstablished: true, isListen: false,
                                  localIP: "::100.64.0.20", localPort: 59417, remoteIP: "::100.64.0.10", remotePort: 21118,
                                  processCommandLine: "/Applications/RustDesk.app/Contents/MacOS/RustDesk"),
                ActiveSocketEntry(pid: 2049, isTCP: true, isEstablished: true, isListen: false,
                                  localIP: "::ffff:100.64.0.20", localPort: 59419, remoteIP: "::ffff:100.64.0.15", remotePort: 21118,
                                  processCommandLine: "/Applications/RustDesk.app/Contents/MacOS/RustDesk"),
                ActiveSocketEntry(pid: 2048, isTCP: true, isEstablished: true, isListen: false,
                                  localIP: "fd7a:115c:a1e0::20", localPort: 59418,
                                  remoteIP: "fd7a:115c:a1e0::30", remotePort: 5900,
                                  processCommandLine: "/System/Library/CoreServices/Applications/Screen Sharing.app/Contents/MacOS/Screen Sharing"),
            ]
            let filtered = SocketInspector.filterClientTailscalePeerIPs(
                sockets: sockets,
                selfIPs: ["100.64.0.20", "fd7a:115c:a1e0::20"]
            )
            try checkEqual(filtered, ["100.64.0.10", "100.64.0.15", "fd7a:115c:a1e0::30"])
        }

        test(suite, "Four-tier remote target resolver and safe fallback policy") {
            let macDesk = TailscalePeer(
                hostName: "mac-desk", dnsName: "mac-desk.example.ts.net.", os: "macOS",
                ipv4: "100.64.0.10", ipv6: nil, online: true, active: true,
                directAddr: "192.0.2.10:41641", relay: "tok"
            )
            let winPC = TailscalePeer(
                hostName: "WIN-DESKTOP", dnsName: "win-desktop.example.ts.net.", os: "windows",
                ipv4: "100.64.0.30", ipv6: nil, online: true, active: false,
                directAddr: "", relay: "tok"
            )
            let snapshot = TailscaleStatusSnapshot(selfNode: nil, peers: [macDesk, winPC])
            var settings = AppSettings()

            let lobbyCtx = RemoteTargetResolver.resolve(
                bundleID: "com.carriez.rustdesk", frontmostPID: 100, windowTitle: "RustDesk",
                activeClientSocketIPs: [], snapshot: snapshot, settings: settings
            )
            try checkEqual(lobbyCtx.isLobbyWindow, true)
            try checkEqual(lobbyCtx.hasActiveRemoteSession, false)

            let winAppLobby = RemoteTargetResolver.resolve(
                bundleID: "com.microsoft.rdc.macos", frontmostPID: 101, windowTitle: "Windows App",
                activeClientSocketIPs: [], snapshot: snapshot, settings: settings
            )
            try checkEqual(winAppLobby.isLobbyWindow, true)
            try checkEqual(winAppLobby.hasActiveRemoteSession, false)

            let winAppSession = RemoteTargetResolver.resolve(
                bundleID: "com.microsoft.rdc.macos", frontmostPID: 101, windowTitle: "WIN-DESKTOP",
                activeClientSocketIPs: ["100.64.0.30"], snapshot: snapshot, settings: settings
            )
            try checkEqual(winAppSession.hasActiveRemoteSession, true)
            try checkEqual(winAppSession.resolvedPeer?.hostName, "WIN-DESKTOP")

            let socketCtx = RemoteTargetResolver.resolve(
                bundleID: "com.carriez.rustdesk", frontmostPID: 100, windowTitle: "123456789",
                activeClientSocketIPs: ["100.64.0.10"], snapshot: snapshot, settings: settings
            )
            try checkEqual(socketCtx.resolvedPeer?.hostName, "mac-desk")
            try checkEqual(socketCtx.resolutionSource, "socket")

            settings.learnedWindowTitles["123456789"] = "100.64.0.10"
            let learnedCtx = RemoteTargetResolver.resolve(
                bundleID: "com.carriez.rustdesk", frontmostPID: 100, windowTitle: "123456789",
                activeClientSocketIPs: ["100.64.0.10", "100.64.0.30"], snapshot: snapshot, settings: settings
            )
            try checkEqual(learnedCtx.resolvedPeer?.hostName, "mac-desk")
            try checkEqual(learnedCtx.resolutionSource, "learned-title")

            try checkEqual(RemoteTargetResolver.resolveFallbackAction(mode: .autoByOS, peer: winPC),
                           .sendModifierTap(keyCode: VirtualKeyCode.rightOption))
            try checkEqual(RemoteTargetResolver.resolveFallbackAction(mode: .autoByOS, peer: macDesk),
                           .passthrough)
        }

        test(suite, "CSystemBridge live helpers, proc_listallpids lookup & loopback UDP authenticated round-trip") {
            var pathBuf = [CChar](repeating: 0, count: 1024)
            try check(tailime_pid_path(getpid(), &pathBuf, Int32(pathBuf.count)))
            let myPath = String(cString: pathBuf)
            try check(!myPath.isEmpty)
            let binaryName = URL(fileURLWithPath: myPath).lastPathComponent

            var foundPids = [pid_t](repeating: 0, count: 16)
            let foundCount = binaryName.withCString { cstr in
                tailime_find_pids_matching_path(cstr, &foundPids, Int32(foundPids.count))
            }
            try check(foundCount >= 1, "tailime_find_pids_matching_path must find running test binary \(binaryName)")
            try check(foundPids.prefix(Int(foundCount)).contains(getpid()), "Own PID must appear in proc_listallpids search")

            var ifBuf = [CChar](repeating: 0, count: 64)
            try check(tailime_interface_name_for_ip("127.0.0.1", &ifBuf, Int32(ifBuf.count)))
            try check(String(cString: ifBuf).hasPrefix("lo"))
            try check(tailime_ipv6_pktinfo_cmsg_type() > 0)

            let rxFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            try check(rxFD >= 0, "Failed to open rx UDP socket")
            defer { close(rxFD) }

            var one: Int32 = 1
            _ = setsockopt(rxFD, IPPROTO_IP, IP_RECVIF, &one, socklen_t(MemoryLayout<Int32>.size))

            var bindAddr = sockaddr_in()
            bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            bindAddr.sin_family = sa_family_t(AF_INET)
            bindAddr.sin_port = 0
            _ = inet_pton(AF_INET, "127.0.0.1", &bindAddr.sin_addr)

            let boundRC = withUnsafePointer(to: &bindAddr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    bind(rxFD, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            try checkEqual(boundRC, 0, "Failed to bind loopback socket")

            var actualAddr = sockaddr_in()
            var actualLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &actualAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    getsockname(rxFD, sa, &actualLen)
                }
            }
            let rxPort = UInt16(bigEndian: actualAddr.sin_port)
            try check(rxPort > 0)

            let txFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            try check(txFD >= 0)
            defer { close(txFD) }

            let macA = CryptoIdentity.generateEphemeral()
            let macB = CryptoIdentity.generateEphemeral()
            let key = try unwrap(macA.derivePeerHMACKey(peerPublicKeyBase64: macB.publicKeyBase64))
            let msg = WireMessage(
                cmd: .set,
                senderDeviceID: macA.deviceID,
                senderName: "mac-laptop",
                bootSessionID: "test-boot",
                seq: 7,
                targetLanguage: .korean
            )
            let rawPacket = try WirePacketCodec.encode(message: msg, key: key, nonce: 123456)

            let sent = rawPacket.withUnsafeBytes { raw -> Int in
                withUnsafePointer(to: &actualAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(txFD, raw.baseAddress!, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            try checkEqual(sent, rawPacket.count)

            var recvBuf = [UInt8](repeating: 0, count: 2048)
            let received = recv(rxFD, &recvBuf, recvBuf.count, 0)
            try checkEqual(received, rawPacket.count)

            let decoded = try WirePacketCodec.decode(data: Data(recvBuf[0..<received])) { sender in
                sender == macA.deviceID ? key : nil
            }
            try checkEqual(decoded.message.cmd, .set)
            try checkEqual(decoded.message.targetLanguage, .korean)
            try checkEqual(decoded.nonce, 123456)
        }

        test(suite, "Live macOS environment read-only smoke test (SymbolicHotkeys + Karabiner)") {
            let hk = SymbolicHotkeysParser.readSystem()
            let kar = KarabinerConfigParser.loadDefault()
            let active = TriggerResolver.resolveActiveTriggers(settings: AppSettings(), systemHotkeys: hk, karabiner: kar)
            try check(!active.isEmpty, "Should auto-detect at least hardware Lang1 or system/Karabiner triggers")
        }

        test(suite, "Per-app auto language switch rules, remote viewer exclusion, and per-app memory") {
            var s = AppSettings()
            s.autoSwitchByAppEnabled = true
            s.rememberLastLanguagePerApp = true

            try checkEqual(
                AppAutoSwitchResolver.targetLanguage(forBundleID: "com.apple.Terminal", settings: s, rememberedByBundle: [:]),
                .english,
                "Terminal defaults to English"
            )
            try checkEqual(
                AppAutoSwitchResolver.targetLanguage(forBundleID: "com.kakao.KakaoTalkMac", settings: s, rememberedByBundle: [:]),
                .korean,
                "KakaoTalk defaults to Korean"
            )
            try check(
                AppAutoSwitchResolver.targetLanguage(forBundleID: "com.carriez.rustdesk", settings: s, rememberedByBundle: ["com.carriez.rustdesk": .korean]) == nil,
                "Remote desktop viewers are excluded from local app auto-switch"
            )
            try checkEqual(
                AppAutoSwitchResolver.targetLanguage(forBundleID: "com.apple.Safari", settings: s, rememberedByBundle: ["com.apple.safari": .korean]),
                .korean,
                "Unlisted app restores remembered language when rememberLastLanguagePerApp is on"
            )
        }

        test(suite, "Cursor indicator CG->Cocoa geometry conversion & screen clamping") {
            let visible = [CGRect(x: 0, y: 0, width: 1440, height: 875)]
            let caretCG = CGRect(x: 500, y: 200, width: 2, height: 18) // top-left CG coords
            let origin = CursorIndicatorGeometry.panelOrigin(
                caretCGFrame: caretCG,
                mouseCocoaLocation: CGPoint(x: 100, y: 100),
                primaryScreenMaxY: 900,
                visibleFrames: visible
            )
            try check(origin.x > 500 && origin.x < 540, "X places badge right next to caret")
            try check(origin.y > 680 && origin.y < 740, "Y converts top-left CG 200 on 900pt screen to Cocoa ~706")

            let edgeOrigin = CursorIndicatorGeometry.panelOrigin(
                caretCGFrame: nil,
                mouseCocoaLocation: CGPoint(x: 1438, y: 870),
                primaryScreenMaxY: 900,
                visibleFrames: visible
            )
            try check(edgeOrigin.x + CursorIndicatorGeometry.panelSize.width <= 1440, "Clamps within right edge")
            try check(edgeOrigin.y + CursorIndicatorGeometry.panelSize.height <= 875, "Clamps within top edge")
        }

        test(suite, "Legacy TailIME Keychain identity import supports explicit overwrite & preserves legacy item") {
            let legacyKey = Curve25519.KeyAgreement.PrivateKey()
            let freshKey = Curve25519.KeyAgreement.PrivateKey()
            var targetStorage: Data? = freshKey.rawRepresentation

            // Default overwriteExisting=false refuses to overwrite a distinct key
            let blocked = CryptoIdentity.importLegacyIdentityWithStore(
                readLegacy: { .found(legacyKey.rawRepresentation) },
                readTarget: { targetStorage.map { .found($0) } ?? .notFound },
                addTarget: { targetStorage = $0; return errSecSuccess },
                updateTarget: { targetStorage = $0; return errSecSuccess },
                overwriteExisting: false
            )
            try check(!blocked.isPersistent && blocked.errorStatus == errSecDuplicateItem,
                      "overwriteExisting=false must reject replacing a distinct key")
            try checkEqual(targetStorage, freshKey.rawRepresentation, "Target key stays untouched when overwriteExisting=false")

            // Explicit overwriteExisting=true replaces auto-generated MacSuite key with legacy TailIME identity
            let imported = CryptoIdentity.importLegacyIdentityWithStore(
                readLegacy: { .found(legacyKey.rawRepresentation) },
                readTarget: { targetStorage.map { .found($0) } ?? .notFound },
                addTarget: { targetStorage = $0; return errSecSuccess },
                updateTarget: { targetStorage = $0; return errSecSuccess },
                overwriteExisting: true
            )
            let expectedID = CryptoIdentity(privateKey: legacyKey).deviceID
            try check(imported.isPersistent && imported.identity?.deviceID == expectedID,
                      "overwriteExisting=true must load the legacy TailIME deviceID")
            try checkEqual(targetStorage, legacyKey.rawRepresentation,
                           "Target Keychain item must hold the imported legacy key bytes")
        }

        test(suite, "SettingsStore legacy mismatch detection, verification clearing & stale IP peer eviction") {
            let mainDomain = "com.vorssaint.tests.tailime.\(UUID().uuidString)"
            let legacyDomain = "com.vorssaint.tests.legacy.\(UUID().uuidString)"
            let mainDefaults = UserDefaults(suiteName: mainDomain)!
            let legacyDefaults = UserDefaults(suiteName: legacyDomain)!
            defer {
                mainDefaults.removePersistentDomain(forName: mainDomain)
                legacyDefaults.removePersistentDomain(forName: legacyDomain)
            }

            let oldKey = CryptoIdentity.generateEphemeral()
            let newKey = CryptoIdentity.generateEphemeral()
            let otherKey = CryptoIdentity.generateEphemeral()
            let legacyPeer = TrustedPeerRecord(
                deviceID: oldKey.deviceID,
                name: "workstation-1",
                publicKeyBase64: oldKey.publicKeyBase64,
                lastKnownIP: "100.64.0.10",
                os: "macOS"
            )
            let encodedLegacy = try JSONEncoder().encode([legacyPeer])
            legacyDefaults.set(encodedLegacy, forKey: "TailIME.TrustedPeers.v1")

            let store = SettingsStore(defaults: mainDefaults, legacyDefaults: legacyDefaults)
            try checkEqual(store.trustedPeers.count, 1, "Migrates legacy trusted peers")
            try check(store.hasLegacyIdentityMismatch,
                      "Detects legacy key mismatch when standalone TailIME peers were migrated without verification")
            try check(!store.hasAnyVerifiedNonLegacyPeer,
                      "No peer has authenticated with MacSuite key yet")

            // Authenticating a DIFFERENT (non-legacy) peer must NOT hide the unverified legacy peer mismatch!
            let otherPeer = TrustedPeerRecord(
                deviceID: otherKey.deviceID,
                name: "windows-box",
                publicKeyBase64: otherKey.publicKeyBase64,
                lastKnownIP: "100.64.0.30",
                os: "windows"
            )
            store.saveTrustedPeer(otherPeer)
            try check(store.hasAnyVerifiedNonLegacyPeer,
                      "Even before verifiedPeerIDs is populated, any non-legacy peer in MacSuite protects against silent overwrite")
            store.markPeerAuthenticated(deviceID: otherKey.deviceID)
            try check(store.hasLegacyIdentityMismatch,
                      "Unrelated non-legacy peer authenticating must NOT clear legacy peer mismatch")
            try check(store.hasAnyVerifiedNonLegacyPeer,
                      "Tracks active MacSuite-key peer so overwrite requires confirmation")

            // Saving a newly paired identity on the same Tailscale IP evicts the stale record
            let rePairedPeer = TrustedPeerRecord(
                deviceID: newKey.deviceID,
                name: "workstation-1",
                publicKeyBase64: newKey.publicKeyBase64,
                lastKnownIP: "100.64.0.10",
                os: "macOS"
            )
            store.saveTrustedPeer(rePairedPeer)
            try checkEqual(store.trustedPeers.count, 2, "Evicts stale deviceID for same Tailscale IP while keeping other peers")
            try checkEqual(store.trustedPeer(matchingIP: "100.64.0.10")?.deviceID, newKey.deviceID,
                           "Lookup by IP unambiguously resolves the newly paired deviceID")
            try check(store.trustedPeer(deviceID: oldKey.deviceID) == nil,
                      "Superseded old deviceID must be removed")
            try check(!store.hasLegacyIdentityMismatch,
                      "Replacing the legacy peer with a newly paired identity clears the legacy mismatch")

            // Test importing legacy identity directly on a fresh store with an unverified legacy peer
            let freshMainDomain = "com.vorssaint.tests.tailime.import.\(UUID().uuidString)"
            let freshMainDefaults = UserDefaults(suiteName: freshMainDomain)!
            defer { freshMainDefaults.removePersistentDomain(forName: freshMainDomain) }
            let store2 = SettingsStore(defaults: freshMainDefaults, legacyDefaults: legacyDefaults)
            try check(store2.hasLegacyIdentityMismatch, "Fresh migrated store reports legacy mismatch")
            store2.markLegacyIdentityImported()
            try check(!store2.hasLegacyIdentityMismatch, "Importing legacy Keychain identity clears mismatch")
            let reloaded = SettingsStore(defaults: freshMainDefaults, legacyDefaults: legacyDefaults)
            try check(!reloaded.hasLegacyIdentityMismatch, "Legacy-imported state persists across relaunch")
        }

        test(suite, "HID recovery strips orphaned TailIME/SuperKey F18-F20 remaps while preserving custom user mappings") {
            let mappings: [[String: NSNumber]] = [
                [
                    TailIMEHIDRecoverySupport.srcKey: NSNumber(value: HIDKeyUsage.rightCommand),
                    TailIMEHIDRecoverySupport.dstKey: NSNumber(value: HIDKeyUsage.f19),
                ],
                [
                    TailIMEHIDRecoverySupport.srcKey: NSNumber(value: HIDKeyUsage.capsLock),
                    TailIMEHIDRecoverySupport.dstKey: NSNumber(value: HIDKeyUsage.f18),
                ],
                // Unrelated custom user remap (CapsLock -> Left Control 0x7000000E0): MUST be preserved!
                [
                    TailIMEHIDRecoverySupport.srcKey: NSNumber(value: HIDKeyUsage.capsLock),
                    TailIMEHIDRecoverySupport.dstKey: NSNumber(value: UInt64(0x7000000E0)),
                ],
            ]

            let stripped = TailIMEHIDRecoverySupport.strippingOrphanedTailIMEMappings(from: mappings)
            try checkEqual(stripped.count, 1, "Removes both orphaned F18/F19 remaps and keeps unrelated remap")
            try checkEqual(stripped[0][TailIMEHIDRecoverySupport.dstKey]?.uint64Value, UInt64(0x7000000E0))

            let fallbackJSON = TailIMEHIDRecoverySupport.buildFallbackHIDUtilJSON(
                from: mappings,
                excludingSource: HIDKeyUsage.rightCommand,
                restoringOriginalDst: nil
            )
            try check(fallbackJSON.contains("\"UserKeyMapping\""), "Fallback hidutil payload is valid JSON")
            try check(!fallbackJSON.contains(String(HIDKeyUsage.f19)), "Fallback excludes remapped F19 target")
            try check(fallbackJSON.contains(String(UInt64(0x7000000E0))), "Fallback preserves unrelated user mapping")
        }

        test(suite, "v1.4.0 CryptoIdentity machine-bound 0600 local store eliminates Keychain prompts & preserves migration") {
            let existingKey = Curve25519.KeyAgreement.PrivateKey()
            let existingID = CryptoIdentity(privateKey: existingKey).deviceID
            var localData: Data? = existingKey.rawRepresentation
            var keychainReadCount = 0

            // 1. When local 0600 file exists, Keychain is NEVER touched!
            let fromLocal = CryptoIdentity.loadOrCreateMacSuiteIdentityWithStore(
                readLocal: { localData.map { .found($0) } ?? .notFound },
                writeLocal: { localData = $0; return true },
                readKeychain: { keychainReadCount += 1; return .accessDenied(errSecAuthFailed) },
                addKeychain: { _ in errSecAuthFailed },
                updateKeychain: { _ in errSecAuthFailed }
            )
            try check(fromLocal.identity?.deviceID == existingID && keychainReadCount == 0,
                      "Loads directly from local file with ZERO Keychain calls")

            // 2. First migration from Keychain copies key to local file preserving deviceID
            localData = nil
            let migrated = CryptoIdentity.loadOrCreateMacSuiteIdentityWithStore(
                readLocal: { localData.map { .found($0) } ?? .notFound },
                writeLocal: { localData = $0; return true },
                readKeychain: { keychainReadCount += 1; return .found(existingKey.rawRepresentation) },
                addKeychain: { _ in errSecDuplicateItem },
                updateKeychain: { _ in errSecSuccess }
            )
            try check(migrated.identity?.deviceID == existingID && localData == existingKey.rawRepresentation,
                      "Migrates unlocked Keychain key transparently into local 0600 file")

            // 3. Brand-new install (no local file, Keychain notFound) writes directly to local file without Keychain
            localData = nil
            var keychainAddCount = 0
            let brandNew = CryptoIdentity.loadOrCreateMacSuiteIdentityWithStore(
                readLocal: { .notFound },
                writeLocal: { localData = $0; return true },
                readKeychain: { .notFound },
                addKeychain: { _ in keychainAddCount += 1; return errSecSuccess },
                updateKeychain: { _ in errSecSuccess }
            )
            try check(brandNew.isPersistent && localData?.count == 32 && keychainAddCount == 0,
                      "Brand-new identity saves directly to local 0600 file without creating brittle Keychain ACL")

            // 4. Locked Keychain item with no local file NEVER overwrites (preserves pairings for user choice)
            let locked = CryptoIdentity.loadOrCreateMacSuiteIdentityWithStore(
                readLocal: { .notFound },
                writeLocal: { _ in true },
                readKeychain: { .accessDenied(errSecAuthFailed) },
                addKeychain: { _ in errSecSuccess },
                updateKeychain: { _ in errSecSuccess }
            )
            try check(!locked.isPersistent && locked.errorStatus == errSecAuthFailed,
                      "Locked Keychain item surfaces .keychainLocked without silent key rotation")

            // 4b. Damaged/unsafe local file with no Keychain backup NEVER silently rotates key!
            var wroteOnCorrupt = false
            let damaged = CryptoIdentity.loadOrCreateMacSuiteIdentityWithStore(
                readLocal: { .corruptOrUnsafe },
                writeLocal: { _ in wroteOnCorrupt = true; return true },
                readKeychain: { .notFound },
                addKeychain: { _ in errSecSuccess },
                updateKeychain: { _ in errSecSuccess }
            )
            try check(!damaged.isPersistent && damaged.errorStatus == errSecDecode && !wroteOnCorrupt,
                      "Damaged/unsafe local file NEVER silently overwrites with a new key when Keychain has no backup")

            // 4c. Damaged local file WITH valid Keychain backup rescues original key and rewrites clean 0600 file
            var rescuedData: Data?
            let rescued = CryptoIdentity.loadOrCreateMacSuiteIdentityWithStore(
                readLocal: { .corruptOrUnsafe },
                writeLocal: { rescuedData = $0; return true },
                readKeychain: { .found(existingKey.rawRepresentation) },
                addKeychain: { _ in errSecDuplicateItem },
                updateKeychain: { _ in errSecSuccess }
            )
            try check(rescued.identity?.deviceID == existingID && rescuedData == existingKey.rawRepresentation,
                      "Damaged local file rescues existing Keychain identity instead of rotating")

            // 5. Real filesystem 0600 atomic write + backup exclusion + machine UUID binding + symlink/perm rejection
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsuite-tailime-id-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }
            let keyFile = tmpDir.appendingPathComponent("tailime-identity.key")
            let hashA = String(repeating: "a", count: 64)
            let hashB = String(repeating: "b", count: 64)

            try check(CryptoIdentity.writeLocalIdentityFile(existingKey.rawRepresentation, to: keyFile, platformUUIDHash: hashA),
                      "Atomic 0600 write succeeds")
            let attrs = try FileManager.default.attributesOfItem(atPath: keyFile.path)
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
            try checkEqual(perms, 0o600, "Identity file has exact 0600 owner-only permissions")
            let vals = try keyFile.resourceValues(forKeys: [.isExcludedFromBackupKey])
            try check(vals.isExcludedFromBackup == true, "Identity file is excluded from Time Machine/iCloud backups")
            try checkEqual(CryptoIdentity.readLocalIdentityFile(at: keyFile, expectedPlatformUUIDHash: hashA),
                           .found(existingKey.rawRepresentation),
                           "Reads back identical key for matching IOPlatformUUID hash")
            try checkEqual(CryptoIdentity.readLocalIdentityFile(at: keyFile, expectedPlatformUUIDHash: hashB),
                           .corruptOrUnsafe,
                           "Rejects identity file copied from another Mac (mismatched IOPlatformUUID)")

            // Loosened permissions (0644) must be rejected
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: keyFile.path)
            try checkEqual(CryptoIdentity.readLocalIdentityFile(at: keyFile, expectedPlatformUUIDHash: hashA),
                           .corruptOrUnsafe,
                           "Rejects identity file with loosened group/other permissions")

            // Symlink at target path must be rejected on read (O_NOFOLLOW)
            let linkFile = tmpDir.appendingPathComponent("symlink.key")
            try FileManager.default.createSymbolicLink(at: linkFile, withDestinationURL: keyFile)
            try checkEqual(CryptoIdentity.readLocalIdentityFile(at: linkFile, expectedPlatformUUIDHash: hashA),
                           .corruptOrUnsafe,
                           "Rejects symlinked identity file via O_NOFOLLOW")
        }

        test(suite, "v1.5.5 TailIME activation recovery, session-tap fallback & menu bar badge visibility") {
            let suiteName = "com.wmyung.macsuite.test.tailime-badge.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let badgeName = "MacSuiteTailIMEBadge"
            defaults.set(true, forKey: DefaultsKey.tailIMEShowMenuBarBadge)
            defaults.set(0, forKey: "NSStatusItem Visible \(badgeName)")
            defaults.set(0, forKey: "NSStatusItem VisibleCC \(badgeName)")
            defaults.set(412.5, forKey: StatusItemPlacementSupport.preferredPositionKey(for: badgeName))

            let snap = PostUpdateMenuBarSnapshot(
                fromVersion: "1.5.4",
                expectedVersion: "1.5.5",
                mainIconWasOnScreen: true,
                mainIconHiddenByChoice: false,
                aiTokenBarWasEnabled: false,
                aiTokenBarWasOnScreen: false,
                mainAutosaveName: StatusItemPlacementSupport.mainAutosaveName,
                mainPreferredPosition: 180,
                aiTokenBarAutosaveName: "MacSuiteAITokenBar",
                aiTokenBarPreferredPosition: nil,
                capturedAt: Date().timeIntervalSince1970
            )
            StatusItemPlacementSupport.prepareForPostUpdateLaunch(snapshot: snap, in: defaults)
            try check(defaults.object(forKey: "NSStatusItem Visible \(badgeName)") == nil,
                      "Clears stale Visible = 0 flag for MacSuiteTailIMEBadge on post-update launch")
            try check(defaults.object(forKey: "NSStatusItem VisibleCC \(badgeName)") == nil,
                      "Clears stale VisibleCC = 0 flag for MacSuiteTailIMEBadge on post-update launch")
            try checkEqual(defaults.double(forKey: StatusItemPlacementSupport.preferredPositionKey(for: badgeName)),
                           412.5,
                           "Preserves user's arranged Preferred Position for MacSuiteTailIMEBadge")

            let svcSource = (try? String(contentsOfFile: "Sources/Vorssaint/Services/TailIME/TailIMEService.swift", encoding: .utf8)) ?? ""
            let tapSource = (try? String(contentsOfFile: "Sources/Vorssaint/Services/TailIME/App/EventTapController.swift", encoding: .utf8)) ?? ""
            let barSource = (try? String(contentsOfFile: "Sources/Vorssaint/Services/TailIME/App/StatusBarController.swift", encoding: .utf8)) ?? ""
            try check(svcSource.contains("if !settingsStore.settings.enabled")
                      && svcSource.contains("tapController.restartIfNeeded()"),
                      "TailIMEService heals migrated AppSettings.enabled split-brain and retries missing HID taps")
            try check(tapSource.contains("if hidTap == nil")
                      && tapSource.contains("return handleHIDEvent(type: type, event: event)")
                      && tapSource.contains("tryAttachHIDTapOnTapThread")
                      && tapSource.contains("leftMouseDown.rawValue"),
                      "EventTapController falls back to session tap with mouse-cancel support and probes HID tap in place without dropping session tap")
            try check(barSource.contains("clearStaleHiddenFlagsIfNeeded")
                      && barSource.contains("item.isVisible = true"),
                      "TailIMEStatusBarController clears stale hidden flags and explicitly sets isVisible = true")
        }

        test(suite, "v1.6.4 Remote Mac Action Bridge wire codec, allowlist validator, presets, rate limiter & backward compatibility") {
            // 1. NormalizedModifiers <-> GlobalShortcutModifiers bit conversion (distinct raw bit positions!)
            let normCtrlCmd: NormalizedModifiers = [.control, .command]
            let gsCtrlCmd = normCtrlCmd.globalShortcutModifiers
            try checkEqual(gsCtrlCmd, [.control, .command], "Control+Command bit mapping must match")
            try checkEqual(NormalizedModifiers(globalShortcutModifiers: gsCtrlCmd), normCtrlCmd)

            let normAll: NormalizedModifiers = [.control, .option, .shift, .command]
            try checkEqual(NormalizedModifiers(globalShortcutModifiers: normAll.globalShortcutModifiers), normAll)

            // 2. Trigger validation: accept safe shortcuts & extra mouse buttons, reject typing letters & left/right clicks
            try check(RemoteActionTrigger.shortcut(keyCode: 123, modifiers: [.control, .command]).isValid, "⌃⌘← valid")
            try check(RemoteActionTrigger.shortcut(keyCode: 124, modifiers: [.control, .command]).isValid, "⌃⌘→ valid")
            try check(RemoteActionTrigger.shortcut(keyCode: 2, modifiers: [.shift, .command]).isValid, "⇧⌘D valid")
            try check(RemoteActionTrigger.shortcut(keyCode: VirtualKeyCode.f18, modifiers: []).isValid, "F18 valid")
            try check(!RemoteActionTrigger.shortcut(keyCode: 0, modifiers: []).isValid, "Plain 'a' must be rejected")
            try check(!RemoteActionTrigger.shortcut(keyCode: 0, modifiers: [.shift]).isValid, "Shift+A capital typing must be rejected")
            try check(!RemoteActionTrigger.shortcut(keyCode: VirtualKeyCode.leftCommand, modifiers: [.command]).isValid, "Bare modifier keyCode must be rejected")
            try check(RemoteActionTrigger.mouseButton(2).isValid, "Middle button valid")
            try check(RemoteActionTrigger.mouseButton(3).isValid, "Back button valid")
            try check(RemoteActionTrigger.mouseButton(4).isValid, "Forward button valid")
            try check(!RemoteActionTrigger.mouseButton(0).isValid, "Left click must be rejected")
            try check(!RemoteActionTrigger.mouseButton(1).isValid, "Right click must be rejected")
            try check(!RemoteActionTrigger.mouseButton(32).isValid, "Out-of-range mouse button must be rejected")

            // 3. Canonical wire token round-trip & strict parser rejection of unsafe/malformed tokens
            let validActions: [RemoteBridgeAction] = [
                .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue),
                .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue),
                .windowLayout(actionRawValue: WindowLayoutAction.nextDisplay.rawValue),
                .closeTabOrWindow,
                .closeWindow,
                .missionControl,
                .mediaControl(kindRawValue: MacSuiteMediaControlKind.playPause.rawValue),
                .zoomDocument(directionRawValue: DocumentZoomDirection.zoomIn.rawValue),
                .sendShortcut(keyCode: 2, modifiers: [.shift, .command]),
            ]
            for action in validActions {
                let token = action.wireToken
                try check(token.utf8.count <= RemoteBridgeAction.maxWireTokenLength)
                try checkEqual(RemoteBridgeAction(wireToken: token), action, "Round-trip for \(token)")
            }
            for badToken in [
                "",
                "shell:rm -rf /",
                "app:com.apple.Terminal",
                "window:nonexistentLayout",
                "ui:logout",
                "media:formatDisk",
                "zoom:unknown",
                "shortcut:0:0",      // unmodified 'a'
                "shortcut:0:8",      // Shift-only 'A'
                "shortcut:2:99",     // out-of-range modifiers
                "window:leftHalf\n", // newline injection
                String(repeating: "a", count: 80),
            ] {
                try check(RemoteBridgeAction(wireToken: badToken) == nil, "Malformed token '\(badToken)' must be rejected")
            }

            // 4. Receiver allowlist validator: default allows UI actions, blocks shortcuts unless opted in
            let leftHalf = RemoteBridgeAction.windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)
            let shiftCmdD = RemoteBridgeAction.sendShortcut(keyCode: 2, modifiers: [.shift, .command])
            try checkEqual(
                RemoteBridgeActionValidator.validate(leftHalf, allowIncomingActions: false, allowIncomingShortcuts: true),
                .failure(.remoteActionsDisabled)
            )
            try checkEqual(
                RemoteBridgeActionValidator.validate(leftHalf, allowIncomingActions: true, allowIncomingShortcuts: false),
                .success(.windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue))
            )
            try checkEqual(
                RemoteBridgeActionValidator.validate(.closeTabOrWindow, allowIncomingActions: true, allowIncomingShortcuts: false),
                .success(.closeWindowOrTab(mode: .closeTabOrWindow))
            )
            try checkEqual(
                RemoteBridgeActionValidator.validate(.missionControl, allowIncomingActions: true, allowIncomingShortcuts: false),
                .success(.missionControl)
            )
            try checkEqual(
                RemoteBridgeActionValidator.validate(shiftCmdD, allowIncomingActions: true, allowIncomingShortcuts: false),
                .failure(.shortcutsDisabled)
            )
            if case let .success(.sendShortcut(storage)) = RemoteBridgeActionValidator.validate(
                shiftCmdD, allowIncomingActions: true, allowIncomingShortcuts: true
            ) {
                let decodedSC = try unwrap(GlobalShortcut(storageValue: storage, requiringModifier: false))
                try checkEqual(decodedSC.keyCode, 2)
                try checkEqual(decodedSC.modifiers, [.shift, .command])
            } else {
                try check(false, "Expected sendShortcut to succeed when allowIncomingShortcuts == true")
            }

            // 5. Presets, RemoteActionMatcher & mergingPreset
            let halves = RemoteActionPresetKind.logiRustDeskWindowHalves.rules
            try checkEqual(
                RemoteActionMatcher.matchShortcut(keyCode: 123, modifiers: [.control, .command], in: halves)?.action,
                .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)
            )
            try checkEqual(
                RemoteActionMatcher.matchShortcut(keyCode: 124, modifiers: [.control, .command], in: halves)?.action,
                .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)
            )
            let mouseMerged = RemoteActionMatcher.mergingPreset(.mouseSideButtonsRemoteWindow, into: halves)
            try checkEqual(mouseMerged.count, 5, "Merging mouse preset preserves shortcut preset rules")
            try checkEqual(
                RemoteActionMatcher.matchMouseButton(4, in: mouseMerged)?.action,
                .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)
            )
            try checkEqual(
                RemoteActionMatcher.matchMouseButton(3, in: mouseMerged)?.action,
                .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)
            )
            try checkEqual(
                RemoteActionMatcher.matchMouseButton(2, in: mouseMerged)?.action,
                .closeTabOrWindow
            )
            var disabledRules = halves
            disabledRules[0].enabled = false
            try check(RemoteActionMatcher.matchShortcut(keyCode: 123, modifiers: [.control, .command], in: disabledRules) == nil)

            // 6. Rate limiter
            var limiter = RemoteActionRateLimiter(maxActionsPerWindow: 3, windowSeconds: 1.0)
            try check(limiter.allow(peerID: "peerA", now: 10.0))
            try check(limiter.allow(peerID: "peerA", now: 10.1))
            try check(limiter.allow(peerID: "peerA", now: 10.2))
            try check(!limiter.allow(peerID: "peerA", now: 10.3), "4th action within 1s must be rate-limited")
            try check(limiter.allow(peerID: "peerB", now: 10.3), "Independent peer has own quota")
            try check(limiter.allow(peerID: "peerA", now: 11.2), "Recovers after sliding window passes")

            // 7. WirePacketCodec authentication & SlidingWindowReplayGuard at-most-once execution for `.execAction`
            let macAir = CryptoIdentity.generateEphemeral()
            let macPro = CryptoIdentity.generateEphemeral()
            let key = try unwrap(macAir.derivePeerHMACKey(peerPublicKeyBase64: macPro.publicKeyBase64))
            let nowMs: UInt64 = 1_760_000_000_000
            let actionMsg = WireMessage(
                cmd: .execAction,
                senderDeviceID: macAir.deviceID,
                senderName: "macbook-air",
                bootSessionID: "boot-air",
                seq: 10,
                version: "1.6.4",
                actionPayload: leftHalf.wireToken
            )
            try checkThrows(WirePacketError.unauthenticatedCommandNotAllowed) {
                _ = try WirePacketCodec.encode(message: actionMsg, key: nil, timestampMs: nowMs)
            }
            let encoded = try WirePacketCodec.encode(message: actionMsg, key: key, timestampMs: nowMs, nonce: 777)
            let decoded = try WirePacketCodec.decode(data: encoded, nowMs: nowMs + 5) { sender in
                sender == macAir.deviceID ? key : nil
            }
            try checkEqual(decoded.authenticated, true)
            try checkEqual(decoded.message.cmd, .execAction)
            try checkEqual(decoded.message.actionPayload, "window:leftHalf")

            var tampered = encoded
            tampered[tampered.count - 4] ^= 0x40
            try checkThrows(WirePacketError.invalidHMAC) {
                _ = try WirePacketCodec.decode(data: tampered, nowMs: nowMs + 5) { _ in key }
            }

            var guardState = SlidingWindowReplayGuard()
            // Concurrent `.state` (seq 11) arriving ahead of `.execAction` (seq 10) must NOT drop `.execAction`!
            try checkEqual(
                guardState.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 11, now: 100.0, isStateMutating: true),
                .accept
            )
            try checkEqual(
                guardState.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 10, now: 100.01, isStateMutating: false),
                .accept
            )
            let ack = WireMessage(
                cmd: .ack,
                senderDeviceID: macPro.deviceID,
                bootSessionID: "boot-pro",
                seq: 1,
                replyToSeq: 10,
                sourceID: "window:leftHalf",
                ok: true,
                via: "action"
            )
            guardState.cacheReply(ack, senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 10)
            try checkEqual(
                guardState.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 10, now: 100.035, isStateMutating: false),
                .duplicate(cachedReply: ack)
            )

            // 8. Fail-closed lock-screen evaluator
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: nil), true)
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: [:]), true)
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": false, "kCGSessionLoginDoneKey": true]), true)
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": true]), true, "Missing kCGSessionLoginDoneKey must fail closed")
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": false]), true)
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true, "CGSSessionScreenIsLocked": true]), true)
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true, "CGSSessionScreenIsLocked": "unexpected"]), true, "Non-Bool lock value must fail closed")
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true, "CGSSessionScreenIsLocked": false]), false)
            try checkEqual(RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true]), false)

            // 9. Persisted cross-restart ExecActionReplayStore: ±15s window, out-of-order bitmap, fail-closed I/O & active-window eviction
            let replayDir = FileManager.default.temporaryDirectory.appendingPathComponent("macsuite-action-replay-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: replayDir) }
            let replayFile = replayDir.appendingPathComponent("exec-action-replay.json")
            let store1 = ExecActionReplayStore(fileURL: replayFile, requirePersistence: true)
            try checkEqual(
                store1.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 11, packetTimestampMs: nowMs - 20_000, nowMs: nowMs),
                .staleTimestamp,
                "Packet older than 15s must be rejected"
            )
            // Out-of-order UDP actions: seq 11 arrives before seq 10 — BOTH must execute once, then duplicates blocked across restart!
            try checkEqual(
                store1.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 11, packetTimestampMs: nowMs - 500, nowMs: nowMs),
                nil,
                "Fresh seq 11 must be accepted"
            )
            try checkEqual(
                store1.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 10, packetTimestampMs: nowMs - 400, nowMs: nowMs + 10),
                nil,
                "Reordered earlier seq 10 within 64-seq bitmap must be accepted"
            )
            // Simulate receiver app restart by loading a fresh store instance from disk!
            let store2 = ExecActionReplayStore(fileURL: replayFile, requirePersistence: true)
            try checkEqual(
                store2.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 10, packetTimestampMs: nowMs + 1_000, nowMs: nowMs + 2_000),
                .replayedAction,
                "Previously executed seq 10 must be rejected even after receiver restart"
            )
            try checkEqual(
                store2.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 11, packetTimestampMs: nowMs + 1_000, nowMs: nowMs + 2_000),
                .replayedAction,
                "Previously executed seq 11 must be rejected even after receiver restart"
            )
            try checkEqual(
                store2.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air", seq: 12, packetTimestampMs: nowMs + 2_000, nowMs: nowMs + 2_500),
                nil,
                "Newer seq 12 after restart must be accepted"
            )
            try checkEqual(
                store2.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-air-2", seq: 1, packetTimestampMs: nowMs + 2_000, nowMs: nowMs + 2_500),
                nil,
                "New sender bootSessionID starts cleanly at seq 1"
            )
            let attrs = try FileManager.default.attributesOfItem(atPath: replayFile.path)
            let perms = (attrs[.posixPermissions] as? Int) ?? 0
            try checkEqual(perms & 0o777, 0o600, "Replay store file must be owner-only 0600")

            // 9b. Fail-closed on corrupt JSON, symlink, unwritable path, missing persistence URL, and active-window exhaustion
            let corruptFile = replayDir.appendingPathComponent("corrupt.json")
            try Data("{not-valid-json".utf8).write(to: corruptFile)
            let corruptStore = ExecActionReplayStore(fileURL: corruptFile, requirePersistence: true)
            try checkEqual(
                corruptStore.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-c", seq: 1, packetTimestampMs: nowMs, nowMs: nowMs),
                .replayStoreUnavailable,
                "Corrupt replay store must fail closed rather than silently resetting"
            )

            let symlinkFile = replayDir.appendingPathComponent("symlink.json")
            try FileManager.default.createSymbolicLink(atPath: symlinkFile.path, withDestinationPath: replayFile.path)
            let symlinkStore = ExecActionReplayStore(fileURL: symlinkFile, requirePersistence: true)
            try checkEqual(
                symlinkStore.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-s", seq: 1, packetTimestampMs: nowMs, nowMs: nowMs),
                .replayStoreUnavailable,
                "Symlink replay store must fail closed"
            )

            let blockedParent = replayDir.appendingPathComponent("regular-file-as-dir")
            try Data("x".utf8).write(to: blockedParent)
            let unwritableStore = ExecActionReplayStore(fileURL: blockedParent.appendingPathComponent("replay.json"), requirePersistence: true)
            try checkEqual(
                unwritableStore.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-u", seq: 1, packetTimestampMs: nowMs, nowMs: nowMs),
                .replayStoreUnavailable,
                "Unwritable replay store must fail closed"
            )

            let missingURLStore = ExecActionReplayStore(fileURL: nil, requirePersistence: true)
            try checkEqual(
                missingURLStore.checkAndRecord(senderDeviceID: macAir.deviceID, bootSessionID: "boot-m", seq: 1, packetTimestampMs: nowMs, nowMs: nowMs),
                .replayStoreUnavailable
            )

            let cappedFile = replayDir.appendingPathComponent("capped.json")
            let cappedStore = ExecActionReplayStore(fileURL: cappedFile, maxEntries: 2, requirePersistence: true)
            try checkEqual(cappedStore.checkAndRecord(senderDeviceID: "p1", bootSessionID: "b1", seq: 1, packetTimestampMs: nowMs, nowMs: nowMs), nil)
            try checkEqual(cappedStore.checkAndRecord(senderDeviceID: "p2", bootSessionID: "b2", seq: 1, packetTimestampMs: nowMs, nowMs: nowMs + 100), nil)
            try checkEqual(
                cappedStore.checkAndRecord(senderDeviceID: "p3", bootSessionID: "b3", seq: 1, packetTimestampMs: nowMs + 200, nowMs: nowMs + 200),
                .replayStoreUnavailable,
                "Must NOT evict active-window replay entries when store is full"
            )
            // After retention window expires, oldest expired entry IS safely evicted!
            let laterMs = nowMs + ExecActionReplayStore.entryRetentionMs + 5_000
            try checkEqual(
                cappedStore.checkAndRecord(senderDeviceID: "p3", bootSessionID: "b3", seq: 1, packetTimestampMs: laterMs, nowMs: laterMs),
                nil,
                "Expired entries outside retention window may be evicted"
            )

            // 10. Backward-compatible AppSettings decoding from legacy JSON (receiver opt-in OFF by default!)
            let legacyJSON = Data(#"{"enabled":true,"remoteSyncEnabled":true}"#.utf8)
            let decodedSettings = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
            try checkEqual(decodedSettings.remoteActionsEnabled, true)
            try checkEqual(decodedSettings.allowIncomingRemoteActions, false)
            try checkEqual(decodedSettings.allowIncomingRemoteShortcuts, false)
            try checkEqual(decodedSettings.remoteActionRules, [])
        }

        test(suite, "v1.6.5 KoreanLayoutHealthPolicy, RemoteStateSyncPolicy, disabled Karabiner rules, and HID-bypassed modifier-tap fallback") {
            // 1. Zombie Korean layout detection
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.ABC"
                ),
                true,
                "2SetKorean with ABC layout is Zombie Korean"
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.US"
                ),
                true
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul"
                ),
                false,
                "2SetKorean with 2SetHangul layout is healthy"
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.inputmethod.Korean.3SetKorean",
                    layoutID: "com.apple.keylayout.3SetHangul"
                ),
                false
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.inputmethod.Korean.390Sebulshik",
                    layoutID: "com.apple.keylayout.ABC"
                ),
                true
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.inputmethod.Korean.GongjinCheongRomaja",
                    layoutID: "com.apple.keylayout.ABC"
                ),
                false,
                "Romaja input modes legitimately use ABC layout"
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: "com.apple.keylayout.ABC",
                    layoutID: "com.apple.keylayout.ABC"
                ),
                false
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(inputSourceID: nil, layoutID: "com.apple.keylayout.ABC"),
                false
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.isZombieKorean(inputSourceID: "com.apple.inputmethod.Korean.2SetKorean", layoutID: nil),
                false
            )

            // 2. RemoteStateSyncPolicy prevents stale `.state` from overwriting in-flight `.set`
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(command: .state, hasPendingSwitchForPeer: true),
                false
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(command: .state, hasPendingSwitchForPeer: false),
                true
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(command: .ack, hasPendingSwitchForPeer: true),
                true
            )

            // 3. KarabinerConfigParser skips disabled complex rules and detects Right Option -> F19
            let karabinerJSON = """
            {
              "profiles": [
                {
                  "name": "Custom",
                  "selected": true,
                  "complex_modifications": {
                    "rules": [
                      {
                        "description": "Disabled old F13 rule",
                        "enabled": false,
                        "manipulators": [
                          {
                            "type": "basic",
                            "from": { "key_code": "right_command" },
                            "to": [{ "key_code": "f13" }]
                          }
                        ]
                      },
                      {
                        "description": "Right Option -> F19",
                        "enabled": true,
                        "manipulators": [
                          {
                            "type": "basic",
                            "from": { "key_code": "right_option" },
                            "to_if_alone": [{ "key_code": "f19" }]
                          },
                          {
                            "type": "basic",
                            "enabled": false,
                            "from": { "key_code": "right_control" },
                            "to": [{ "key_code": "f14" }]
                          }
                        ]
                      }
                    ]
                  }
                }
              ]
            }
            """
            let parsed = KarabinerConfigParser.parse(data: Data(karabinerJSON.utf8))
            let parsedCodes = Set(parsed.detectedTriggers.map(\.keyCode))
            try check(parsedCodes.contains(VirtualKeyCode.f19), "Enabled Right Option -> F19 rule must be detected")
            try check(!parsedCodes.contains(VirtualKeyCode.f13), "Disabled complex rule must be ignored")
            try check(!parsedCodes.contains(VirtualKeyCode.f14), "Disabled manipulator must be ignored")

            // 4. TriggerResolver adds standalone modifier-tap fallback when HID remap is bypassed & Karabiner has no switch rule
            var optSettings = AppSettings()
            optSettings.optionalHIDRemapEnabled = true
            optSettings.optionalHIDSourceUsage = HIDKeyUsage.rightOption
            optSettings.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
            let emptyHotkeys = InputSourceHotkeysSnapshot(
                previousSource: nil,
                nextSource: nil,
                capsLockSwitchesToABC: false,
                fnKeyChangesInputSource: false
            )
            let emptyKarabiner = KarabinerDiscoveryResult(profileName: nil, detectedTriggers: [])
            let bypassed = TriggerResolver.resolveActiveTriggers(
                settings: optSettings,
                systemHotkeys: emptyHotkeys,
                karabiner: emptyKarabiner,
                hidRemapActive: false
            )
            try check(
                bypassed.contains { $0.keyCode == VirtualKeyCode.rightOption && $0.kind == .modifierTap },
                "Right Option modifierTap fallback must activate when HID remap is bypassed and Karabiner has no switch trigger"
            )
            let activeHID = TriggerResolver.resolveActiveTriggers(
                settings: optSettings,
                systemHotkeys: emptyHotkeys,
                karabiner: emptyKarabiner,
                hidRemapActive: true
            )
            try check(
                !activeHID.contains { $0.keyCode == VirtualKeyCode.rightOption && $0.kind == .modifierTap },
                "No duplicate modifierTap fallback needed while physical HID remap is active"
            )
            let withKarabinerF19 = TriggerResolver.resolveActiveTriggers(
                settings: optSettings,
                systemHotkeys: emptyHotkeys,
                karabiner: parsed,
                hidRemapActive: false
            )
            try check(
                withKarabinerF19.contains { $0.keyCode == VirtualKeyCode.f19 },
                "Karabiner F19 trigger must be resolved"
            )
            try check(
                !withKarabinerF19.contains { $0.keyCode == VirtualKeyCode.rightOption && $0.kind == .modifierTap },
                "Do not add modifierTap fallback when Karabiner already provides a switch trigger"
            )

            // 5. Detached KIM_Extension detection (decomposed Jamo like ㅇㅣ ㅊㅐㅌㅣㅇ when layout=2SetHangul is stale from another app)
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.ABC",
                    wasPreviouslyKorean: false,
                    overrideChanged: false,
                    frontmostPID: 5383,
                    verifiedKoreanPID: 5383
                ),
                true
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul",
                    wasPreviouslyKorean: false,
                    overrideChanged: false,
                    frontmostPID: 5383,
                    verifiedKoreanPID: 476
                ),
                true
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul",
                    wasPreviouslyKorean: false,
                    overrideChanged: true,
                    frontmostPID: 5383,
                    verifiedKoreanPID: 476
                ),
                false
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul",
                    wasPreviouslyKorean: false,
                    overrideChanged: false,
                    frontmostPID: 476,
                    verifiedKoreanPID: 476
                ),
                false
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul",
                    wasPreviouslyKorean: true,
                    overrideChanged: false,
                    frontmostPID: 5383,
                    verifiedKoreanPID: 476
                ),
                false
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul",
                    wasPreviouslyKorean: true,
                    overrideChanged: false,
                    frontmostPID: 5383,
                    verifiedKoreanPID: 476,
                    forceVerifyActivation: true
                ),
                true
            )
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.GongjinCheongRomaja",
                    layoutID: "com.apple.keylayout.ABC",
                    wasPreviouslyKorean: false,
                    overrideChanged: false,
                    frontmostPID: 5383,
                    verifiedKoreanPID: 476
                ),
                false
            )

            // 6. RemoteStateSyncPolicy protects in-flight .set from delayed .pong and older out-of-order .ack
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .pong,
                    hasPendingSwitchForPeer: true
                ),
                false
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .pong,
                    hasPendingSwitchForPeer: false
                ),
                true
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .pong,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: 9,
                    latestSwitchSeqForPeer: 11
                ),
                false
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .pong,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: 12,
                    latestSwitchSeqForPeer: 11
                ),
                true
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .ack,
                    hasPendingSwitchForPeer: true,
                    replyToSeq: 10,
                    latestSwitchSeqForPeer: 11
                ),
                false
            )
            // Even after newer seq 11 has already been ACKed and removed from pendingRequests,
            // an older out-of-order ACK for seq 10 must STILL be rejected!
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .ack,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: 10,
                    latestSwitchSeqForPeer: 11
                ),
                false
            )
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .ack,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: 11,
                    latestSwitchSeqForPeer: 11
                ),
                true
            )

            // 7. HoldGate discardOnAutoFlush drops buffered typing on timeout (even if re-armed) while preserving safe releases
            var healGate = HoldGate<String>(maxBufferedEvents: 64)
            _ = healGate.arm(now: 100.0, maxDuration: 0.220, discardOnAutoFlush: true)
            // Re-arming with shorter non-discard gate while already armed must preserve stricter heal protection!
            _ = healGate.arm(now: 100.005, maxDuration: 0.028, discardOnAutoFlush: false)
            try checkEqual(healGate.discardOnAutoFlush, true)
            try check(healGate.deadlineAt >= 100.219, "re-arm must keep longer heal deadline")
            _ = healGate.enqueueIfArmed("priorUp", kind: .keyUp, keyCode: 11, now: 100.010)
            _ = healGate.enqueueIfArmed("aDown", kind: .keyDown, keyCode: 0, now: 100.050)
            try checkEqual(healGate.isArmed, true) // 100.050 < preserved 100.220 deadline
            let timeoutRes = healGate.enqueueIfArmed("bDown", kind: .keyDown, keyCode: 1, now: 100.250)
            try checkEqual(timeoutRes.overflowFlush, ["priorUp"])

            // 8. RemoteSwitchTimingPolicy adapts HoldGate, retries, and settle grace across Direct vs DERP RTTs
            let directHold = RemoteSwitchTimingPolicy.holdDuration(lastRTTMs: 16.0, isDirectPath: true)
            let derpHold = RemoteSwitchTimingPolicy.holdDuration(lastRTTMs: 75.0, isDirectPath: false)
            try check(directHold >= 0.040 && directHold <= 0.060, "direct 16ms hold should stay snappy (~47ms)")
            try check(derpHold >= 0.120 && derpHold <= 0.140, "DERP 75ms hold should cover relay RTT up to 140ms cap")

            let directRetries = RemoteSwitchTimingPolicy.retryDelays(lastRTTMs: 16.0, isDirectPath: true)
            let derpRetries = RemoteSwitchTimingPolicy.retryDelays(lastRTTMs: 75.0, isDirectPath: false)
            try check(directRetries.first >= 0.035 && directRetries.first <= 0.050, "direct first retry ~37ms")
            try check(derpRetries.first >= 0.100 && derpRetries.first <= 0.160, "DERP first retry waits past 1x RTT")
            try check(derpRetries.second > derpRetries.first + 0.090, "DERP second retry fires cleanly after first")

            // 9. RemoteStateSyncPolicy enforces BOTH request-seq AND remote-generated (bootSessionID, remoteSeq) watermarks
            // Case A: `.state` replying to an earlier `.status` sent BEFORE latest `.set` is rejected
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .state,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: 9,
                    latestSwitchSeqForPeer: 11
                ),
                false
            )
            // Case B: Reordered `.set(11)` followed by `.status(12)` where `.status(12)` reached the peer FIRST
            // (peer replied `.state(remoteSeq=50, replyToSeq=12)` BEFORE executing `.set(11)` -> `.ack(remoteSeq=51, replyToSeq=11)`).
            // Once `.ack(remoteSeq=51)` is applied, the delayed `.state(remoteSeq=50, replyToSeq=12)` MUST STILL be rejected
            // even though `replyToSeq (12) > latestSwitchSeq (11)`!
            let wmAfterAck = RemoteLanguageWatermark(bootSessionID: "BOOT-A", remoteSeq: 51)
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .state,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: 12,
                    latestSwitchSeqForPeer: 11,
                    incomingBootSessionID: "BOOT-A",
                    incomingRemoteSeq: 50,
                    lastAppliedWatermark: wmAfterAck
                ),
                false
            )
            // Case C: Delayed unsolicited prior `.state(remoteSeq=49)` arriving after `.ack(remoteSeq=51)` is deterministically rejected
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .state,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: nil,
                    latestSwitchSeqForPeer: 11,
                    incomingBootSessionID: "BOOT-A",
                    incomingRemoteSeq: 49,
                    lastAppliedWatermark: wmAfterAck
                ),
                false
            )
            // Case D: Genuine local switch on remote Mac right after `.ack(remoteSeq=51)` carries `remoteSeq=52 > 51` -> ACCEPTED immediately!
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .state,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: nil,
                    latestSwitchSeqForPeer: 11,
                    incomingBootSessionID: "BOOT-A",
                    incomingRemoteSeq: 52,
                    lastAppliedWatermark: wmAfterAck
                ),
                true
            )
            // Case E: Peer reboot (`bootSessionID` changed to "BOOT-B" with `remoteSeq=1`) resets sequence space -> ACCEPTED!
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyIncomingLanguage(
                    command: .state,
                    hasPendingSwitchForPeer: false,
                    replyToSeq: nil,
                    latestSwitchSeqForPeer: 11,
                    incomingBootSessionID: "BOOT-B",
                    incomingRemoteSeq: 1,
                    lastAppliedWatermark: wmAfterAck
                ),
                true
            )
            // Case F: Deferred `.state(remoteSeq=52)` that overtook `.ack(remoteSeq=51)` while switch was pending
            // MUST be applied once `.ack(remoteSeq=51)` lands!
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyDeferredStateAfterAck(
                    deferredBootSessionID: "BOOT-A",
                    deferredRemoteSeq: 52,
                    deferredReplyToSeq: nil,
                    latestSwitchSeqForPeer: 11,
                    appliedWatermark: wmAfterAck
                ),
                true
            )
            // Case G: Deferred `.state(remoteSeq=50)` emitted BEFORE `.ack(remoteSeq=51)` MUST be discarded once `.ack` lands!
            try checkEqual(
                RemoteStateSyncPolicy.shouldApplyDeferredStateAfterAck(
                    deferredBootSessionID: "BOOT-A",
                    deferredRemoteSeq: 50,
                    deferredReplyToSeq: 12,
                    latestSwitchSeqForPeer: 11,
                    appliedWatermark: wmAfterAck
                ),
                false
            )
        }

        test(suite, "TailscaleDiscovery posix_spawn bounded CLI runner handles normal, timeout, SIGTERM-ignore, truncation, and repeated calls") {
            let okRes = TailscaleDiscovery.runCLISync(
                executable: "/bin/echo",
                arguments: ["hello-tailime"],
                timeout: 2.0,
                captureOutput: true
            )
            try check(okRes != nil, "echo should succeed")
            try checkEqual(okRes?.timedOut, false)
            try checkEqual(okRes?.truncated, false)
            try checkEqual(okRes?.exitCode, 0)
            let outStr = String(data: okRes?.output ?? Data(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try checkEqual(outStr, "hello-tailime")

            // Output exceeding maxOutputBytes must explicitly flag `truncated == true`
            let truncRes = TailscaleDiscovery.runCLISync(
                executable: "/bin/echo",
                arguments: ["0123456789abcdef"],
                timeout: 2.0,
                captureOutput: true,
                maxOutputBytes: 8
            )
            try checkEqual(truncRes?.timedOut, false)
            try checkEqual(truncRes?.truncated, true)
            try checkEqual(truncRes?.output.count, 8)

            // Timed-out child exits cleanly
            let start = ProcessInfo.processInfo.systemUptime
            let timeoutRes = TailscaleDiscovery.runCLISync(
                executable: "/bin/sleep",
                arguments: ["5"],
                timeout: 0.15,
                captureOutput: true
            )
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            try check(timeoutRes != nil, "timed-out sleep returns result tuple")
            try checkEqual(timeoutRes?.timedOut, true)
            try check(elapsed < 1.2, "timed-out subprocess must terminate promptly without blocking utility pool")

            // Child ignoring SIGTERM must be cleanly escalated to SIGKILL and reaped
            let startKill = ProcessInfo.processInfo.systemUptime
            let killRes = TailscaleDiscovery.runCLISync(
                executable: "/bin/sh",
                arguments: ["-c", "trap '' TERM; sleep 10"],
                timeout: 0.12,
                captureOutput: true
            )
            let elapsedKill = ProcessInfo.processInfo.systemUptime - startKill
            try checkEqual(killRes?.timedOut, true)
            try check(elapsedKill < 1.5, "SIGTERM-ignoring subprocess must escalate to SIGKILL and return promptly")

            // Direct child exits immediately while grandchild keeps stdout open past EOF deadline -> must flag `truncated == true`
            let eofRes = TailscaleDiscovery.runCLISync(
                executable: "/bin/sh",
                arguments: ["-c", "echo partial; (sleep 1.2) &"],
                timeout: 2.0,
                captureOutput: true
            )
            try checkEqual(eofRes?.timedOut, false)
            try checkEqual(eofRes?.truncated, true)

            // Repeated invocations must not leak descriptors or stall
            for i in 0..<20 {
                let r = TailscaleDiscovery.runCLISync(
                    executable: "/bin/echo",
                    arguments: ["iter-\(i)"],
                    timeout: 2.0,
                    captureOutput: true
                )
                try checkEqual(r?.exitCode, 0)
                try checkEqual(r?.timedOut, false)
                try checkEqual(r?.truncated, false)
            }
        }

        test(suite, "SecondaryFn key classification cleanly separates typing/modifier keys from Fn/Globe/Nav/F-keys") {
            // Regular typing keys (A=0, D=2, Q=12, Space=49, Return=36, Tab=48, Delete=51, Esc=53)
            for kc: Int64 in [0, 2, 8, 12, 36, 48, 49, 50, 51, 53, 93, 94] {
                try check(VirtualKeyCode.isRegularTypingKey(kc), "keyCode \(kc) must be classified as regular typing key")
                try check(!VirtualKeyCode.navAndLowerFunctionKeys.contains(kc), "keyCode \(kc) must not be in nav/F-key set")
            }
            // Function keys F13..F20, Arrows, Home/End/PgUp/PgDn/ForwardDelete, and all modifiers must NOT be regular typing keys
            for kc: Int64 in [
                VirtualKeyCode.f13, VirtualKeyCode.f16, VirtualKeyCode.f17, VirtualKeyCode.f18, VirtualKeyCode.f20,
                VirtualKeyCode.functionKey, VirtualKeyCode.globe,
                VirtualKeyCode.leftControl, VirtualKeyCode.rightControl,
                VirtualKeyCode.leftOption, VirtualKeyCode.rightOption,
                VirtualKeyCode.leftCommand, VirtualKeyCode.rightCommand,
                VirtualKeyCode.leftShift, VirtualKeyCode.rightShift, VirtualKeyCode.capsLock,
                VirtualKeyCode.lang1Hangul, VirtualKeyCode.lang2Eisu,
                115, 117, 119, 123, 124, 125, 126
            ] {
                try check(!VirtualKeyCode.isRegularTypingKey(kc), "keyCode \(kc) must NOT be classified as regular typing key")
            }
            // Standard modifier set includes Control/Option/Command/Shift/CapsLock, and excludes Fn/Globe
            try check(VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.leftControl))
            try check(VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.rightControl))
            try check(VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.leftOption))
            try check(VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.rightOption))
            try check(VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.leftCommand))
            try check(VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.rightCommand))
            try check(!VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.functionKey))
            try check(!VirtualKeyCode.standardModifierKeys.contains(VirtualKeyCode.globe))
            // Nav & lower F-keys include arrows, Home/End/FwdDel, F1..F12
            for kc: Int64 in [115, 117, 119, 122, 123, 124, 125, 126] {
                try check(VirtualKeyCode.navAndLowerFunctionKeys.contains(kc), "keyCode \(kc) must be in navAndLowerFunctionKeys")
            }

            // Remote Fn hold tracking preserves explicit remote Fn+key across taps
            VirtualKeyCode.setRemoteFnOrGlobeHeld(true)
            try check(VirtualKeyCode.isRemoteFnOrGlobeHeld() && VirtualKeyCode.isAnyFnOrGlobeHeld(),
                      "explicit remote Fn hold must be visible via isAnyFnOrGlobeHeld()")
            VirtualKeyCode.setRemoteFnOrGlobeHeld(false)
            try check(!VirtualKeyCode.isRemoteFnOrGlobeHeld(), "clearing remote Fn hold must reset state")

            // preservedStandardModifiers: keyDown/keyUp unions event + combined + physical and strips SecondaryFn
            let keyDownPreserved = VirtualKeyCode.preservedStandardModifiers(
                eventFlags: [.maskControl, .maskSecondaryFn],
                combinedFlags: [.maskAlternate, .maskSecondaryFn],
                physicalFlags: [.maskShift],
                isModifierTransition: false
            )
            try check(keyDownPreserved.contains(.maskControl), "event Control must be preserved")
            try check(keyDownPreserved.contains(.maskAlternate), "combined Option must be preserved")
            try check(keyDownPreserved.contains(.maskShift), "physical Shift must be preserved")
            try check(!keyDownPreserved.contains(.maskSecondaryFn), "SecondaryFn must always be stripped")

            // preservedStandardModifiers: flagsChanged uses authoritative post-transition eventFlags so releasing Ctrl is not re-latched
            let ctrlReleasePreserved = VirtualKeyCode.preservedStandardModifiers(
                eventFlags: [.maskAlternate, .maskSecondaryFn],
                combinedFlags: [.maskControl, .maskAlternate, .maskSecondaryFn],
                physicalFlags: [.maskControl],
                isModifierTransition: true
            )
            try check(!ctrlReleasePreserved.contains(.maskControl), "released Control in flagsChanged must not be re-latched")
            try check(ctrlReleasePreserved.contains(.maskAlternate), "remaining Option in flagsChanged must be preserved")
            try check(!ctrlReleasePreserved.contains(.maskSecondaryFn), "SecondaryFn must be stripped during flagsChanged")
        }

        test(suite, "v1.25.1 ViewBridge Save/Open panel focus resolution, TSM outcome isolation, and fallback policies") {
            // 1. Excluded system input/chrome ViewBridge helpers vs eligible Save/Open panel targets
            try checkEqual(
                FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: "com.apple.inputmethod.Korean"),
                true,
                "KIM_Extension must never be treated as a user-editable ViewBridge panel"
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: "com.apple.TextInputUI.xpc.CursorUIViewService"),
                true
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: "com.apple.appkit.xpc.ThemeWidgetControlViewService"),
                true
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: "com.apple.appkit.xpc.openAndSavePanelService"),
                false
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isEligibleViewBridgeTarget(
                    hasViewBridgeServiceAttribute: true,
                    bundleID: "com.apple.inputmethod.Korean"
                ),
                false,
                "Excluded helper must remain ineligible even when LaunchServices sets ViewBridgeService"
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isEligibleViewBridgeTarget(
                    hasViewBridgeServiceAttribute: true,
                    bundleID: "com.apple.appkit.xpc.openAndSavePanelService"
                ),
                true
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isEligibleViewBridgeTarget(
                    hasViewBridgeServiceAttribute: false,
                    bundleID: "com.apple.appkit.xpc.openAndSavePanelService"
                ),
                true
            )
            try checkEqual(
                FocusTargetResolutionPolicy.isEligibleViewBridgeTarget(
                    hasViewBridgeServiceAttribute: false,
                    bundleID: "com.microsoft.Word"
                ),
                false
            )

            // 2. Sandboxed host app (Microsoft Word = 46319) with out-of-process Save Panel (openAndSavePanelService = 51200)
            let wordSaveViaLSAndAX = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: 51200,
                axFocusedPID: 51200,
                isAXFocusedEligibleViewBridge: true,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(wordSaveViaLSAndAX.primaryViewBridgePID, 51200)
            try checkEqual(wordSaveViaLSAndAX.candidatePIDs, [51200], "Must target ONLY openAndSavePanelService, never poke blocked parent Word")
            try checkEqual(wordSaveViaLSAndAX.effectivePID, 51200)
            try checkEqual(wordSaveViaLSAndAX.isViewBridgeSheet, true)
            try checkEqual(wordSaveViaLSAndAX.isSelfFocused, false)

            // 3. AX proxied under host app while an active sheet/dialog is corroborated -> still routes to Save Panel
            let wordSaveCorroboratedSheet = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: 51200,
                axFocusedPID: 46319,
                isAXFocusedEligibleViewBridge: false,
                hostSheetCorroboration: .confirmedSheetOrDialog,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(wordSaveCorroboratedSheet.primaryViewBridgePID, 51200)
            try checkEqual(wordSaveCorroboratedSheet.candidatePIDs, [51200])
            try checkEqual(wordSaveCorroboratedSheet.effectivePID, 51200)
            try checkEqual(wordSaveCorroboratedSheet.isViewBridgeSheet, true)

            // 3b. Stale LaunchServices proxy after panel closed (AX focused on host, NO active sheet/dialog) -> must route to host!
            let staleLSProxyIgnored = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: 51200,
                axFocusedPID: 46319,
                isAXFocusedEligibleViewBridge: false,
                hostSheetCorroboration: .confirmedNoSheet,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(staleLSProxyIgnored.primaryViewBridgePID, nil, "Stale LS proxy without an active sheet must never hijack normal host typing")
            try checkEqual(staleLSProxyIgnored.candidatePIDs, [46319])
            try checkEqual(staleLSProxyIgnored.effectivePID, 46319)
            try checkEqual(staleLSProxyIgnored.isViewBridgeSheet, false)

            // 3c. Stale LaunchServices proxy even when AX focused element is nil (or non-host), yet host window probe confirmed NO sheet -> must fail closed to host!
            let staleLSProxyWhenAXNil = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: 51200,
                axFocusedPID: nil,
                isAXFocusedEligibleViewBridge: false,
                hostSheetCorroboration: .confirmedNoSheet,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(staleLSProxyWhenAXNil.primaryViewBridgePID, nil, "Stale LS proxy must be rejected when host window probe confirms no sheet even if AX focused element is nil")
            try checkEqual(staleLSProxyWhenAXNil.candidatePIDs, [46319])
            try checkEqual(staleLSProxyWhenAXNil.isViewBridgeSheet, false)

            // 3d. AX focused element nil AND window probe confirmed sheet (or AX completely unavailable) -> routes to Save Panel
            let saveViaCorroboratedSheetWhenAXNil = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: 51200,
                axFocusedPID: nil,
                isAXFocusedEligibleViewBridge: false,
                hostSheetCorroboration: .confirmedSheetOrDialog,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(saveViaCorroboratedSheetWhenAXNil.primaryViewBridgePID, 51200)
            try checkEqual(saveViaCorroboratedSheetWhenAXNil.isViewBridgeSheet, true)

            let saveViaLSWhenAXCompletelyUnavailable = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: 51200,
                axFocusedPID: nil,
                isAXFocusedEligibleViewBridge: false,
                hostSheetCorroboration: .unavailable,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(saveViaLSWhenAXCompletelyUnavailable.primaryViewBridgePID, 51200)
            try checkEqual(saveViaLSWhenAXCompletelyUnavailable.candidatePIDs, [51200])
            try checkEqual(saveViaLSWhenAXCompletelyUnavailable.isViewBridgeSheet, true)

            // 4. LS proxy absent, yet AX directly resolves openAndSavePanelService
            let saveViaAXOnly = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: nil,
                axFocusedPID: 51200,
                isAXFocusedEligibleViewBridge: true,
                typingFocusPID: 46319,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(saveViaAXOnly.primaryViewBridgePID, 51200)
            try checkEqual(saveViaAXOnly.candidatePIDs, [51200])
            try checkEqual(saveViaAXOnly.isViewBridgeSheet, true)

            // 5. Excluded helper (KIM_Extension=708 / CursorUIViewService=953) must never hijack focus or enter candidatePIDs
            let excludedHelperIgnored = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: nil,
                axFocusedPID: 708,
                isAXFocusedEligibleViewBridge: false,
                isAXFocusedExcludedHelper: true,
                typingFocusPID: 953,
                isTypingFocusEligibleViewBridge: false,
                isTypingFocusExcludedHelper: true,
                keyFocusPID: 46319,
                frontmostPID: 46319,
                selfPID: 2517
            )
            try checkEqual(excludedHelperIgnored.primaryViewBridgePID, nil)
            try checkEqual(excludedHelperIgnored.candidatePIDs, [46319])
            try checkEqual(excludedHelperIgnored.effectivePID, 46319)
            try checkEqual(excludedHelperIgnored.isViewBridgeSheet, false)

            // 6. Regular Electron/Chromium + floating RustDesk --cm caps fan-out to <= 2 PIDs and keeps effectivePID on frontmost app
            let chromeWithRustDesk = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: nil,
                axFocusedPID: 33333,
                isAXFocusedEligibleViewBridge: false,
                typingFocusPID: 44444,
                keyFocusPID: 26747,
                frontmostPID: 1000,
                selfPID: 2517
            )
            try checkEqual(chromeWithRustDesk.primaryViewBridgePID, nil)
            try checkEqual(chromeWithRustDesk.candidatePIDs, [26747, 1000], "Regular-app fan-out stays capped at <= 2 PIDs (120ms <= 160ms budget)")
            try checkEqual(chromeWithRustDesk.effectivePID, 1000, "Floating non-ViewBridge helper must not displace frontmost app's effectivePID")
            try checkEqual(chromeWithRustDesk.isViewBridgeSheet, false)

            // 7. MacSuite itself focused -> selfFocused with empty remote candidatePIDs
            let selfFocused = FocusTargetResolutionPolicy.resolve(
                proxiedViewBridgePID: nil,
                axFocusedPID: 2517,
                isAXFocusedEligibleViewBridge: false,
                typingFocusPID: 2517,
                keyFocusPID: 2517,
                frontmostPID: 2517,
                selfPID: 2517
            )
            try checkEqual(selfFocused.candidatePIDs, [])
            try checkEqual(selfFocused.isSelfFocused, true)
            try checkEqual(selfFocused.effectivePID, 2517)
            try checkEqual(TSMDirectResultPolicy.evaluate(resolved: selfFocused, succeededPIDs: []), .selfFocused)

            // 8. TSMDirectResultPolicy: ViewBridge failure is NEVER masked by parent app success
            try checkEqual(
                TSMDirectResultPolicy.evaluate(resolved: wordSaveViaLSAndAX, succeededPIDs: [46319]),
                .failed,
                "Parent Word succeeding must NEVER mask openAndSavePanelService failure"
            )
            try checkEqual(
                TSMDirectResultPolicy.evaluate(resolved: wordSaveViaLSAndAX, succeededPIDs: [51200]),
                .succeeded
            )
            try checkEqual(
                TSMDirectResultPolicy.evaluate(resolved: chromeWithRustDesk, succeededPIDs: [1000]),
                .succeeded
            )
            try checkEqual(
                TSMDirectResultPolicy.evaluate(resolved: chromeWithRustDesk, succeededPIDs: []),
                .failed
            )

            // 9. TransientHealEligibilityPolicy blocks focus-stealing heal on ViewBridge sheets AND unresolved timeouts
            try checkEqual(
                TransientHealEligibilityPolicy.shouldAttemptTransientHeal(
                    isViewBridgeSheet: true,
                    isSecureInput: false,
                    isScreenLocked: false,
                    allowFromOwner: true
                ),
                false,
                "Must never steal focus from a modal ViewBridge Save/Open sheet"
            )
            try checkEqual(
                TransientHealEligibilityPolicy.shouldAttemptTransientHeal(
                    isViewBridgeSheet: false,
                    isFocusResolutionTimedOut: true,
                    isSecureInput: false,
                    isScreenLocked: false,
                    allowFromOwner: true
                ),
                false,
                "Must never attempt focus-stealing heal when focus-target resolution timed out before ViewBridge check completed"
            )
            try checkEqual(
                TransientHealEligibilityPolicy.shouldAttemptTransientHeal(
                    isViewBridgeSheet: false,
                    isSecureInput: false,
                    isScreenLocked: false,
                    allowFromOwner: true
                ),
                true
            )
            try checkEqual(
                TransientHealEligibilityPolicy.shouldAttemptTransientHeal(
                    isViewBridgeSheet: false,
                    isSecureInput: true,
                    isScreenLocked: false,
                    allowFromOwner: true
                ),
                false
            )
            try checkEqual(
                TransientHealEligibilityPolicy.shouldAttemptTransientHeal(
                    isViewBridgeSheet: false,
                    isSecureInput: false,
                    isScreenLocked: true,
                    allowFromOwner: true
                ),
                false
            )

            // 10. InputSwitchPathPolicy & DirectFallbackPolicy for ViewBridge sheets (both Korean and English!)
            try checkEqual(
                InputSwitchPathPolicy.shouldForceDirectResync(
                    forceDirectWhenAtTarget: false,
                    directTSMAvailable: true,
                    isViewBridgeSheet: true
                ),
                true,
                "Active ViewBridge sheet must never silently short-circuit alreadyAtTarget"
            )
            try checkEqual(
                DirectFallbackPolicy.shouldDeferTISBeforePulse(
                    isKeyboardLayout: true,
                    isViewBridgeSheet: true,
                    canFallbackPulse: true
                ),
                true,
                "English ABC fallback on a ViewBridge sheet must defer TIS so warmed hotkey pulse can run first"
            )
            try checkEqual(
                DirectFallbackPolicy.shouldDeferTISBeforePulse(
                    isKeyboardLayout: true,
                    isViewBridgeSheet: false,
                    canFallbackPulse: true
                ),
                false,
                "Regular app English ABC keeps immediate TIS behavior"
            )
            try checkEqual(
                DirectFallbackPolicy.shouldMirrorKeyboardLayoutImmediatelyAfterDirectSuccess(
                    isKeyboardLayout: true,
                    isViewBridgeSheet: true,
                    canFallbackPulse: true
                ),
                false,
                "ViewBridge English switch waits for panel to update TIS so silent no-ops are caught"
            )
            try checkEqual(
                DirectFallbackPolicy.shouldMirrorKeyboardLayoutImmediatelyAfterDirectSuccess(
                    isKeyboardLayout: true,
                    isViewBridgeSheet: false,
                    canFallbackPulse: true
                ),
                true
            )
            try checkEqual(
                DirectFallbackPolicy.shouldAllowPulseFirstInFallback(
                    directOutcome: .succeeded,
                    isKeyboardLayout: true,
                    isViewBridgeSheet: true,
                    canFallbackPulse: true
                ),
                true,
                "If ViewBridge panel silently ignored direct TSM msg 7, fallback must try warmed hotkey pulse first"
            )
            try checkEqual(
                DirectFallbackPolicy.shouldAllowPulseFirstInFallback(
                    directOutcome: .succeeded,
                    isKeyboardLayout: false,
                    isViewBridgeSheet: false,
                    canFallbackPulse: true
                ),
                false,
                "Regular-app CJK direct success must NOT pulse before absolute TIS fallback (preserves Electron/Chromium parity)"
            )
            try checkEqual(
                DirectFallbackPolicy.shouldAllowPulseFirstInFallback(
                    directOutcome: .failed,
                    isKeyboardLayout: true,
                    isViewBridgeSheet: true,
                    canFallbackPulse: true
                ),
                true
            )
            try checkEqual(
                DirectFallbackPolicy.shouldAllowPulseFirstInFallback(
                    directOutcome: .selfFocused,
                    isKeyboardLayout: false,
                    isViewBridgeSheet: false,
                    canFallbackPulse: true
                ),
                false
            )
            // ViewBridge AND unresolved-timeout direct failure must never be masked by global TIS (BOTH Korean AND English!)
            try checkEqual(
                DirectFallbackPolicy.isKoreanSwitchHealthyAfterViewBridgeFallback(
                    directOutcome: .failed,
                    recoveredViaPulse: false,
                    currentLangIsKorean: true,
                    isZombieKorean: false
                ),
                false,
                "Remote/alreadyAtTarget ViewBridge direct failure must remain unhealthy when no pulse recovered it"
            )
            try checkEqual(
                DirectFallbackPolicy.isSwitchHealthyAfterDirectOutcome(
                    directOutcome: .failed,
                    isViewBridgeSheet: true,
                    isFocusResolutionTimedOut: false,
                    recoveredViaPulse: false,
                    targetMatchesCurrent: true,
                    isKoreanTarget: false,
                    isZombieKorean: false
                ),
                false,
                "English remote .set ViewBridge direct failure must NOT be masked as healthy by global TIS"
            )
            try checkEqual(
                DirectFallbackPolicy.isSwitchHealthyAfterDirectOutcome(
                    directOutcome: .failed,
                    isViewBridgeSheet: false,
                    isFocusResolutionTimedOut: true,
                    recoveredViaPulse: false,
                    targetMatchesCurrent: true,
                    isKoreanTarget: true,
                    isZombieKorean: false
                ),
                false,
                "Unresolved focus-timeout direct failure must NOT be masked as healthy by global TIS"
            )
            try checkEqual(
                DirectFallbackPolicy.isSwitchHealthyAfterDirectOutcome(
                    directOutcome: .failed,
                    isViewBridgeSheet: true,
                    isFocusResolutionTimedOut: false,
                    recoveredViaPulse: true,
                    targetMatchesCurrent: true,
                    isKoreanTarget: false,
                    isZombieKorean: false
                ),
                true,
                "English ViewBridge switch recovered via warmed hotkey pulse is healthy"
            )
            try checkEqual(
                DirectFallbackPolicy.isKoreanSwitchHealthyAfterViewBridgeFallback(
                    directOutcome: .failed,
                    recoveredViaPulse: true,
                    currentLangIsKorean: true,
                    isZombieKorean: false
                ),
                true
            )
            try checkEqual(
                DirectFallbackPolicy.isKoreanSwitchHealthyAfterViewBridgeFallback(
                    directOutcome: .succeeded,
                    recoveredViaPulse: false,
                    currentLangIsKorean: true,
                    isZombieKorean: false
                ),
                true
            )
            try checkEqual(
                DirectFallbackPolicy.isKoreanSwitchHealthyAfterViewBridgeFallback(
                    directOutcome: .succeeded,
                    recoveredViaPulse: false,
                    currentLangIsKorean: true,
                    isZombieKorean: true
                ),
                false
            )
            // Distinct verifiedKoreanPID tracking between Word (46319) and openAndSavePanelService (51200)
            try checkEqual(
                KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                    inputSourceID: "com.apple.inputmethod.Korean.2SetKorean",
                    layoutID: "com.apple.keylayout.2SetHangul",
                    wasPreviouslyKorean: false,
                    overrideChanged: false,
                    frontmostPID: 51200,
                    verifiedKoreanPID: 46319
                ),
                true,
                "Word's verifiedKoreanPID must not falsely verify a distinct openAndSavePanelService PID"
            )
        }
    }
}
