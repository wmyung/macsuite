// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Carbon.HIToolbox
import Foundation

enum KeyboardMapperTests {
    static func run(_ suite: TestSuite) {
        // 1. Unified HID reconciliation: Global + Per-Device override + Identity cancellation + Conflict detection
        let builtIn = KeyboardDeviceDescriptor(vendorID: 0x05AC, productID: 0x0281, isBuiltIn: true, productName: "Apple Internal Keyboard")
        let external = KeyboardDeviceDescriptor(vendorID: 0x1234, productID: 0x5678, isBuiltIn: false, productName: "External Mechanical Keyboard")

        let rules: [HIDKeyRemapRule] = [
            HIDKeyRemapRule(device: nil, from: .fnGlobe, to: .leftControl),
            HIDKeyRemapRule(device: nil, from: .backslash, to: .forwardDelete),
            // Cancel backslash remap specifically on the external keyboard via identity mapping
            HIDKeyRemapRule(device: external, from: .backslash, to: .backslash),
            // Override Fn -> Left Option specifically on built-in keyboard
            HIDKeyRemapRule(device: builtIn, from: .fnGlobe, to: .leftOption),
        ]

        let builtInTable = UnifiedHIDRemapSupport.effectiveTable(
            for: builtIn,
            rules: rules,
            tailIMEMapping: (src: HIDRemapKey.rightCommand.hidUsage, dst: HIDRemapKey.f18.hidUsage)
        )
        suite.expect(builtInTable.desiredMappings[HIDRemapKey.fnGlobe.hidUsage] == HIDRemapKey.leftOption.hidUsage,
                     "per-device rule overrides global rule for Fn/Globe on built-in keyboard")
        suite.expect(builtInTable.desiredMappings[HIDRemapKey.backslash.hidUsage] == HIDRemapKey.forwardDelete.hidUsage,
                     "global rule applies to built-in keyboard when not overridden")
        suite.expect(builtInTable.desiredMappings[HIDRemapKey.rightCommand.hidUsage] == HIDRemapKey.f18.hidUsage,
                     "TailIME mapping composes alongside custom rules without collision")

        let externalTable = UnifiedHIDRemapSupport.effectiveTable(for: external, rules: rules)
        suite.expect(externalTable.desiredMappings[HIDRemapKey.fnGlobe.hidUsage] == HIDRemapKey.leftControl.hidUsage,
                     "external keyboard receives global Fn -> Left Control rule")
        suite.expect(externalTable.desiredMappings[HIDRemapKey.backslash.hidUsage] == nil,
                     "per-device identity rule cancels global backslash remap on external keyboard")

        // 2. Delta apply & surgical restore strictly preserve unrelated user HID mappings
        let userCustomPair: (src: UInt64, dst: UInt64) = (HIDRemapKey.capsLock.hidUsage, HIDRemapKey.escape.hidUsage)
        let delta = UnifiedHIDRemapSupport.applyDelta(
            current: [userCustomPair],
            previousUndo: [],
            desired: [HIDRemapKey.fnGlobe.hidUsage: HIDRemapKey.leftControl.hidUsage]
        )
        suite.expect(delta.updated.count == 2 && delta.newUndo.count == 1 && delta.newUndo[0].originalDst == nil,
                     "applyDelta appends desired rule while keeping unrelated user mapping")

        let restored = UnifiedHIDRemapSupport.restore(current: delta.updated, undoEntries: delta.newUndo)
        suite.expect(restored.count == 1 && restored[0] == userCustomPair,
                     "restore removes only MacSuite's entry and leaves unrelated user CapsLock->Escape intact")

        // 3. Shortcut rule matching (exact beats optionalAnyModifiers) & Home/End translation
        let exactRule = KeyboardShortcutRule(
            name: "Exact",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_D), modifiers: [.control, .shift]),
            optionalAnyModifiers: false,
            action: .openFolder(path: "~/Desktop", displayName: "Desktop")
        )
        let wildcardRule = KeyboardShortcutRule(
            name: "Wildcard",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_D), modifiers: [.control]),
            optionalAnyModifiers: true,
            action: .openFolder(path: "~/Downloads", displayName: "Downloads")
        )
        let matchedExact = KeyboardMapperSupport.matchShortcutRule(
            keyCode: Int64(kVK_ANSI_D),
            modifiers: [.control, .shift],
            rules: [wildcardRule, exactRule]
        )
        let matchedWildcard = KeyboardMapperSupport.matchShortcutRule(
            keyCode: Int64(kVK_ANSI_D),
            modifiers: [.control, .option],
            rules: [wildcardRule, exactRule]
        )
        suite.expect(matchedExact?.id == exactRule.id, "exact modifier rule takes precedence over optionalAnyModifiers rule")
        suite.expect(matchedWildcard?.id == wildcardRule.id, "optionalAnyModifiers rule matches when extra modifiers are held")

        let homeNote = KeyboardMapperSupport.translateHomeEnd(keyCode: Int64(kVK_Home), modifiers: [], frontmostBundleID: "com.apple.Notes")
        let shiftEndNote = KeyboardMapperSupport.translateHomeEnd(keyCode: Int64(kVK_End), modifiers: [.shift], frontmostBundleID: "com.apple.Notes")
        let homeTerm = KeyboardMapperSupport.translateHomeEnd(keyCode: Int64(kVK_Home), modifiers: [], frontmostBundleID: "com.apple.Terminal")
        suite.expect(homeNote?.keyCode == CGKeyCode(kVK_LeftArrow) && homeNote?.flags == .maskCommand,
                     "Home translates to Cmd+Left in ordinary apps")
        suite.expect(shiftEndNote?.keyCode == CGKeyCode(kVK_RightArrow) && shiftEndNote?.flags == [.maskCommand, .maskShift],
                     "Shift+End translates to Shift+Cmd+Right for line selection")
        suite.expect(homeTerm == nil, "Home/End passes through unchanged in Terminal")

        // 4. Read-only Karabiner JSON parser (apps, folders, Home/End, HID rules, duplicate conflicts, shell safety)
        let sampleKarabinerJSON = """
        {
          "profiles": [
            {
              "name": "Sample",
              "selected": true,
              "simple_modifications": [
                { "from": { "key_code": "backslash" }, "to": [{ "key_code": "delete_forward" }] }
              ],
              "devices": [
                {
                  "identifiers": { "vendor_id": 1452, "product_id": 641, "is_built_in_keyboard": true },
                  "simple_modifications": [
                    { "from": { "apple_vendor_top_case_key_code": "keyboard_fn" }, "to": [{ "key_code": "left_control" }] }
                  ]
                }
              ],
              "complex_modifications": {
                "rules": [
                  {
                    "description": "Open Safari",
                    "manipulators": [
                      {
                        "type": "basic",
                        "from": { "key_code": "s", "modifiers": { "mandatory": ["option", "command"], "optional": ["any"] } },
                        "to": [{ "shell_command": "open -a 'Safari'" }]
                      }
                    ]
                  },
                  {
                    "description": "Open Downloads",
                    "manipulators": [
                      {
                        "type": "basic",
                        "from": { "key_code": "d", "modifiers": { "mandatory": ["option", "command"] } },
                        "to": [{ "shell_command": "open ~/Downloads" }]
                      }
                    ]
                  },
                  {
                    "description": "Unsafe Shell",
                    "manipulators": [
                      {
                        "type": "basic",
                        "from": { "key_code": "x", "modifiers": { "mandatory": ["option", "command"] } },
                        "to": [{ "shell_command": "rm -rf /tmp/evil; echo pwned" }]
                      }
                    ]
                  },
                  {
                    "description": "Home to Line Start",
                    "manipulators": [
                      {
                        "type": "basic",
                        "from": { "key_code": "home" },
                        "to": [{ "key_code": "left_arrow", "modifiers": ["left_command"] }]
                      }
                    ]
                  }
                ]
              }
            }
          ]
        }
        """.data(using: .utf8)!

        guard let preview = KarabinerImportSupport.parse(data: sampleKarabinerJSON, karabinerRunning: false) else {
            suite.expect(false, "KarabinerImportSupport parsed valid sample karabiner.json")
            return
        }
        suite.expect(preview.hidItems.count == 2 && preview.hidItems.allSatisfy({ $0.status == .ready }),
                     "parses both global and per-device simple_modifications including Apple Fn/Globe")
        suite.expect(preview.enablesHomeEndNavigation,
                     "detects Home/End line navigation manipulator")
        let safariItem = preview.shortcutItems.first(where: { $0.ruleDescription == "Open Safari" })
        let unsafeItem = preview.shortcutItems.first(where: { $0.ruleDescription == "Unsafe Shell" })
        suite.expect(safariItem?.shortcutRule?.optionalAnyModifiers == true,
                     "imports open -a app rule preserving optional:any modifier flag")
        if case .unsupported = unsafeItem?.status {
            suite.expect(unsafeItem?.selected == false && unsafeItem?.shortcutRule == nil,
                         "rejects arbitrary shell_command without executing it")
        } else {
            suite.expect(false, "arbitrary shell_command must be marked unsupported")
        }

        // 5. Specificity ordering, placeholder device matching, software_function.open_application,
        //    Korean Won -> backtick, Shift+Backspace -> Forward Delete, and built-in Recommended Preset
        let ctrlShiftCmdW = KeyboardShortcutRule(
            name: "CtrlShiftCmdW",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_W), modifiers: [.control, .shift, .command]),
            optionalAnyModifiers: true,
            action: .openFolder(path: "~/Desktop", displayName: "Desktop")
        )
        let shiftCmdW = KeyboardShortcutRule(
            name: "ShiftCmdW",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_W), modifiers: [.shift, .command]),
            optionalAnyModifiers: true,
            action: .openFolder(path: "~/Downloads", displayName: "Downloads")
        )
        let matchedSpecific = KeyboardMapperSupport.matchShortcutRule(
            keyCode: Int64(kVK_ANSI_W),
            modifiers: [.control, .shift, .command],
            rules: [shiftCmdW, ctrlShiftCmdW]
        )
        suite.expect(matchedSpecific?.id == ctrlShiftCmdW.id,
                     "more specific modifier combination beats shorter optionalAnyModifiers rule")

        let importedPlaceholder = KeyboardDeviceDescriptor(vendorID: 0x05AC, productID: 0x0281, isBuiltIn: true, productName: "Imported Device 0x05AC:0x0281")
        suite.expect(importedPlaceholder.matches(vendorID: builtIn.vendorID, productID: builtIn.productID, isBuiltIn: builtIn.isBuiltIn, productName: builtIn.productName),
                     "imported Karabiner placeholder device matches real hardware by vendor/product/isBuiltIn")

        let wonEdit = KeyboardMapperSupport.translateInPlaceKeyEdit(
            keyCode: Int64(kVK_ANSI_Grave),
            rawFlags: [],
            homeEndEnabled: false,
            koreanWonToBacktickEnabled: true,
            isKoreanInputSource: true,
            shiftBackspaceForwardDeleteEnabled: false,
            frontmostBundleID: "com.apple.Notes"
        )
        let wonOptEdit = KeyboardMapperSupport.translateInPlaceKeyEdit(
            keyCode: Int64(kVK_ANSI_Grave),
            rawFlags: .maskAlternate,
            homeEndEnabled: false,
            koreanWonToBacktickEnabled: true,
            isKoreanInputSource: true,
            shiftBackspaceForwardDeleteEnabled: false,
            frontmostBundleID: "com.apple.Notes"
        )
        let wonEnglish = KeyboardMapperSupport.translateInPlaceKeyEdit(
            keyCode: Int64(kVK_ANSI_Grave),
            rawFlags: [],
            homeEndEnabled: false,
            koreanWonToBacktickEnabled: true,
            isKoreanInputSource: false,
            shiftBackspaceForwardDeleteEnabled: false,
            frontmostBundleID: "com.apple.Notes"
        )
        suite.expect(wonEdit?.flags.contains(.maskAlternate) == true
                     && wonOptEdit?.flags.contains(.maskAlternate) == false
                     && wonEnglish == nil,
                     "Korean Won -> backtick swaps Option flag on keyCode 50 only in Korean IME")

        let shiftBsEdit = KeyboardMapperSupport.translateInPlaceKeyEdit(
            keyCode: Int64(kVK_Delete),
            rawFlags: .maskShift,
            homeEndEnabled: false,
            koreanWonToBacktickEnabled: false,
            isKoreanInputSource: false,
            shiftBackspaceForwardDeleteEnabled: true,
            frontmostBundleID: "com.apple.Notes"
        )
        suite.expect(shiftBsEdit?.keyCode == Int64(kVK_ForwardDelete) && shiftBsEdit?.flags.contains(.maskShift) == false,
                     "Shift+Backspace translates cleanly to Forward Delete")

        let preset = KarabinerImportSupport.builtInRecommendedPreset()
        suite.expect(preset.enablesHomeEndNavigation && !preset.hidItems.isEmpty && !preset.shortcutItems.isEmpty,
                     "built-in Recommended Productivity Preset contains generalized HID & shortcut rules")
        suite.expect(!preset.shortcutItems.contains(where: { item in
            if case let .openFolder(path, _) = item.shortcutRule?.action {
                return path.contains("/Users/")
            }
            return false
        }), "built-in Recommended Preset contains zero hardcoded personal /Users paths")

        // 6. Carbon eligibility (.sendShortcut stays on CGEventTap to prevent infinite loops)
        //    and unified Carbon-vs-optional:any specificity ordering
        let sendShortcutRule = KeyboardShortcutRule(
            name: "Remap A->B",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_A), modifiers: [.command]),
            optionalAnyModifiers: false,
            action: .sendShortcut(storageValue: "command:11")
        )
        let exactLaunchRule = KeyboardShortcutRule(
            name: "Exact Cmd+Shift+W",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_W), modifiers: [.shift, .command]),
            optionalAnyModifiers: false,
            action: .openFolder(path: "~/Desktop", displayName: "Desktop")
        )
        let wildcardCmdW = KeyboardShortcutRule(
            name: "Wildcard Cmd+W",
            shortcut: GlobalShortcut(keyCode: Int64(kVK_ANSI_W), modifiers: [.command]),
            optionalAnyModifiers: true,
            action: .openFolder(path: "~/Downloads", displayName: "Downloads")
        )
        suite.expect(!KeyboardMapperSupport.canUseCarbonHotKey(rule: sendShortcutRule)
                     && KeyboardMapperSupport.canUseCarbonHotKey(rule: exactLaunchRule)
                     && !KeyboardMapperSupport.canUseCarbonHotKey(rule: wildcardCmdW),
                     "Carbon hotkey registration excludes .sendShortcut and optional:any rules")

        let compiledMix = [
            CompiledShortcutRule(rule: wildcardCmdW, handledByCarbon: false)!,
            CompiledShortcutRule(rule: exactLaunchRule, handledByCarbon: true)!,
        ]
        let winShiftCmdW = KeyboardMapperSupport.matchCompiledRule(
            keyCode: Int64(kVK_ANSI_W),
            modifiers: [.shift, .command],
            rules: compiledMix
        )
        suite.expect(winShiftCmdW?.id == exactLaunchRule.id && winShiftCmdW?.handledByCarbon == true,
                     "exact Carbon-handled rule beats optional:any tap rule so tap passes it through to Carbon")

        // 7. v1.4.0 External Magic Keyboard protection: Apple DualTransport (0x05AC USB <-> 0x004C BT),
        //    built-in vs external specificity ordering, Carbon base fallback for optionalAnyModifiers,
        //    and Karabiner external device identity suppression
        let magicBT = KeyboardDeviceDescriptor(vendorID: 0x004C, productID: 0x029F, isBuiltIn: false, productName: "Magic Keyboard")
        let magicUSB = KeyboardDeviceDescriptor(vendorID: 0x05AC, productID: 0x029F, isBuiltIn: false, productName: "Magic Keyboard")
        suite.expect(magicBT.matches(vendorID: magicUSB.vendorID, productID: magicUSB.productID, isBuiltIn: false, productName: "Magic Keyboard"),
                     "Apple DualTransport Magic Keyboard matches across USB (0x05AC) and Bluetooth (0x004C)")
        suite.expect(KeyboardDeviceDescriptor.builtInOnly.matches(vendorID: builtIn.vendorID, productID: builtIn.productID, isBuiltIn: true, productName: builtIn.productName)
                     && !KeyboardDeviceDescriptor.builtInOnly.matches(vendorID: magicBT.vendorID, productID: magicBT.productID, isBuiltIn: false, productName: magicBT.productName),
                     "builtInOnly descriptor matches built-in keyboard and never leaks to external Magic Keyboard")
        suite.expect(KeyboardDeviceDescriptor.externalOnly.matches(vendorID: magicBT.vendorID, productID: magicBT.productID, isBuiltIn: false, productName: magicBT.productName)
                     && !KeyboardDeviceDescriptor.externalOnly.matches(vendorID: builtIn.vendorID, productID: builtIn.productID, isBuiltIn: true, productName: builtIn.productName),
                     "externalOnly descriptor matches external keyboards and never alters built-in keyboard")
        let nonWildcardNilIDs = KeyboardDeviceDescriptor(vendorID: nil, productID: nil, isBuiltIn: false, productName: "External Keyboard")
        suite.expect(!nonWildcardNilIDs.matches(vendorID: magicBT.vendorID, productID: magicBT.productID, isBuiltIn: false, productName: magicBT.productName),
                     "non-wildcard external descriptor with nil VID/PID never accidentally matches arbitrary external keyboards")

        let scopedRules = [
            HIDKeyRemapRule(device: nil, from: .fnGlobe, to: .leftCommand),
            HIDKeyRemapRule(device: .externalOnly, from: .fnGlobe, to: .fnGlobe),
            HIDKeyRemapRule(device: .externalOnly, from: .leftControl, to: .leftCommand),
            HIDKeyRemapRule(device: .builtInOnly, from: .leftCommand, to: .fnGlobe),
        ]
        let magicTable = UnifiedHIDRemapSupport.effectiveTable(for: magicBT, rules: scopedRules)
        let scopedBuiltInTable = UnifiedHIDRemapSupport.effectiveTable(for: builtIn, rules: scopedRules)
        suite.expect(magicTable.desiredMappings[HIDRemapKey.fnGlobe.hidUsage] == nil
                     && magicTable.desiredMappings[HIDRemapKey.leftControl.hidUsage] == HIDRemapKey.leftCommand.hidUsage
                     && magicTable.desiredMappings[HIDRemapKey.leftCommand.hidUsage] == nil,
                     "externalOnly identity override suppresses global fn->leftCommand on Magic Keyboard while applying external remap")
        suite.expect(scopedBuiltInTable.desiredMappings[HIDRemapKey.fnGlobe.hidUsage] == HIDRemapKey.leftCommand.hidUsage
                     && scopedBuiltInTable.desiredMappings[HIDRemapKey.leftCommand.hidUsage] == HIDRemapKey.fnGlobe.hidUsage
                     && scopedBuiltInTable.desiredMappings[HIDRemapKey.leftControl.hidUsage] == nil,
                     "builtInOnly rule swaps Fn/Cmd on MacBook keyboard without picking up external-only rules")

        let fnSwapPresetItems = preset.hidItems.filter { $0.hidRule?.from == .fnGlobe || $0.hidRule?.from == .leftCommand }
        suite.expect(!fnSwapPresetItems.isEmpty && fnSwapPresetItems.allSatisfy { $0.hidRule?.device == .builtInOnly },
                     "built-in Recommended Preset scopes Fn <-> Left Cmd strictly to builtInOnly")

        suite.expect(KeyboardMapperSupport.canUseCarbonBaseFallback(rule: wildcardCmdW)
                     && KeyboardMapperSupport.canUseCarbonBaseFallback(rule: exactLaunchRule)
                     && !KeyboardMapperSupport.canUseCarbonBaseFallback(rule: sendShortcutRule),
                     "Carbon base fallback registers optional:any non-.sendShortcut rules for Secure Input / non-AX resilience")

        // 8. v1.5.0 Karabiner-Elements Companion rule generation, read-only status inspection,
        //    symlink-preserving asset writes, and running-utility classification
        var selection = KarabinerCompanionSelection()
        selection.builtInFnCommandSwap = true
        selection.backslashToForwardDelete = true
        selection.externalModifierLayout = .pcSwapCtrlCmd
        selection.capsLockRole = .escape
        selection.rightCommandToF18 = true
        suite.expect(selection.selectedCount == 5 && selection.hasAnySelected,
                     "companion selection tracks all 5 chosen Karabiner popular toggle rules")

        let assetData = KarabinerCompanionSupport.serializeAssetJSON(for: selection)
        let assetJSON = assetData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let compactJSON = assetJSON.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        suite.expect(compactJSON.contains("\"apple_vendor_top_case_key_code\":\"keyboard_fn\"")
                     && compactJSON.contains("\"is_built_in_keyboard\":true")
                     && compactJSON.contains("\"is_keyboard\":true")
                     && compactJSON.contains("\"vendor_id\":1452")
                     && compactJSON.contains("\"vendor_id\":76")
                     && compactJSON.contains("\"optional\":[\"any\"]")
                     && !assetJSON.contains("\\/"),
                     "Karabiner companion JSON uses apple_vendor_top_case_key_code, real booleans, vendor exclusions, optional:any, and unescaped slashes")

        // Verify symlink-preserving asset write and karabiner:// import deep link encoding
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("macsuite-karabiner-test-\(UUID().uuidString)")
        let realDir = tmpRoot.appendingPathComponent("real-assets")
        let linkDir = tmpRoot.appendingPathComponent("linked-assets")
        try? fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: linkDir, withDestinationURL: realDir)
        defer { try? fm.removeItem(at: tmpRoot) }

        let targetPath = linkDir.appendingPathComponent("macsuite-popular-toggles.json").path
        let writtenURL = try? KarabinerCompanionSupport.writeAssetFile(selection: selection, toPath: targetPath)
        let symlinkStillLink = (try? fm.destinationOfSymbolicLink(atPath: linkDir.path)) != nil
        suite.expect(writtenURL != nil && symlinkStillLink && fm.fileExists(atPath: realDir.appendingPathComponent("macsuite-popular-toggles.json").path),
                     "writeAssetFile resolves parent symlinks without replacing symlinked dotfiles directories")

        if let writtenURL {
            let importURL = KarabinerCompanionSupport.karabinerImportURL(forAssetURL: writtenURL)
            suite.expect(importURL?.scheme == "karabiner"
                         && importURL?.host == "karabiner"
                         && importURL?.path == "/assets/complex_modifications/import"
                         && (importURL?.absoluteString.contains("macsuite-popular-toggles.json") == true),
                         "karabinerImportURL builds valid karabiner:// complex_modifications import deep link")
        }

        // Refusing to overwrite karabiner.json (directly AND via symlink targeting karabiner.json)
        let protectedPath = realDir.appendingPathComponent("karabiner.json").path
        let symlinkToProtected = realDir.appendingPathComponent("alias-rules.json")
        try? fm.createSymbolicLink(at: symlinkToProtected, withDestinationURL: URL(fileURLWithPath: protectedPath))
        var refusedOverwrite = false
        var refusedSymlinkOverwrite = false
        do {
            _ = try KarabinerCompanionSupport.writeAssetFile(selection: selection, toPath: protectedPath)
        } catch {
            refusedOverwrite = true
        }
        do {
            _ = try KarabinerCompanionSupport.writeAssetFile(selection: selection, toPath: symlinkToProtected.path)
        } catch {
            refusedSymlinkOverwrite = true
        }
        suite.expect(refusedOverwrite && refusedSymlinkOverwrite && !fm.fileExists(atPath: protectedPath),
                     "writeAssetFile refuses to overwrite karabiner.json directly or via symlink")

        // Read-only karabiner.json inspection requires real manipulators (rejects empty-manipulator description spoof),
        // ignores device-only simple_modifications for global applied badges, and distinguishes unreadable JSON.
        let inspectJSON = """
        {
          "profiles": [
            {
              "name": "Default",
              "selected": true,
              "simple_modifications": [
                { "from": { "apple_vendor_top_case_key_code": "keyboard_fn" }, "to": [{ "key_code": "left_command" }] }
              ],
              "devices": [
                {
                  "identifiers": { "vendor_id": 1452, "product_id": 641 },
                  "simple_modifications": [
                    { "from": { "key_code": "caps_lock" }, "to": [{ "key_code": "escape" }] }
                  ]
                }
              ],
              "complex_modifications": {
                "rules": [
                  {
                    "description": "[MacSuite] Backslash (\\\\) -> Forward Delete (ANSI)",
                    "manipulators": [
                      { "type": "basic", "from": { "key_code": "backslash" }, "to": [{ "key_code": "delete_forward" }] }
                    ]
                  },
                  {
                    "description": "[MacSuite] Caps Lock -> Left Control",
                    "manipulators": []
                  },
                  {
                    "description": "User Korean Key",
                    "manipulators": [
                      { "type": "basic", "from": { "key_code": "right_command" }, "to": [{ "key_code": "f18" }] }
                    ]
                  }
                ]
              }
            }
          ]
        }
        """.data(using: .utf8)!
        let inspected = KarabinerCompanionSupport.inspectKarabinerConfig(data: inspectJSON)
        let badInspect = KarabinerCompanionSupport.inspectKarabinerConfig(data: Data("not-json".utf8))
        suite.expect(inspected.parsed
                     && !badInspect.parsed
                     && inspected.hasSimpleFnOrCmd
                     && inspected.hasAnyCapsLockRemap
                     && inspected.applied.contains(.backslashToForwardDelete)
                     && inspected.applied.contains(.rightCommandToF18)
                     && !inspected.applied.contains(.capsLockToEscape)
                     && !inspected.applied.contains(.capsLockToLeftControl),
                     "read-only karabiner.json inspector verifies manipulators, flags per-device Caps Lock overlap, and distinguishes unreadable config")

        let kbUtils = KarabinerCompanionSupport.classifyKeyboardUtilities(
            runningBundleIDs: ["com.raycast.macos", "com.apple.Safari"],
            karabinerRunning: true,
            standaloneTailIMERunning: true
        )
        suite.expect(kbUtils.count == 3
                     && kbUtils.contains(where: { $0.name == "Karabiner-Elements" && $0.role == .companion })
                     && kbUtils.contains(where: { $0.name == "TailIME (단독 앱)" && $0.role == .conflict })
                     && kbUtils.contains(where: { $0.name == "Raycast" && $0.role == .conflict }),
                     "keyboard utility classifier surfaces only active companion and conflicting apps")

        let mouseUtils = KarabinerCompanionSupport.classifyMouseUtilities(
            runningBundleIDs: ["com.logi.optionsplus", "com.lujjjh.LinearMouse"]
        )
        suite.expect(mouseUtils.count == 2
                     && mouseUtils.contains(where: { $0.name == "Logi Options+" && $0.role == .companion })
                     && mouseUtils.contains(where: { $0.name == "LinearMouse" && $0.role == .conflict }),
                     "mouse utility classifier treats Logi Options+ as companion and LinearMouse as conflict")
    }
}
