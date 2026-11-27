// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Carbon.HIToolbox
import Foundation

struct KeyboardShortcutRule: Codable, Equatable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var shortcutStorage: String
    /// Matches Karabiner's `optional: ["any"]` so pressing extra modifiers still triggers the rule.
    var optionalAnyModifiers: Bool
    var action: MacSuiteInputAction
    var enabled: Bool

    init(id: UUID = UUID(),
         name: String,
         shortcut: GlobalShortcut,
         optionalAnyModifiers: Bool = false,
         action: MacSuiteInputAction,
         enabled: Bool = true) {
        self.id = id
        self.name = name
        self.shortcutStorage = shortcut.storageValue
        self.optionalAnyModifiers = optionalAnyModifiers
        self.action = action
        self.enabled = enabled
    }

    var shortcut: GlobalShortcut? {
        GlobalShortcut(storageValue: shortcutStorage, requiringModifier: false)
    }

    /// Evaluates whether an incoming key event satisfies this rule's keyCode & modifier criteria.
    func matches(keyCode: Int64, modifiers: GlobalShortcutModifiers) -> Bool {
        guard enabled, let sc = shortcut, sc.keyCode == keyCode else { return false }
        if optionalAnyModifiers {
            return modifiers.isSuperset(of: sc.modifiers)
        }
        return modifiers == sc.modifiers
    }
}

enum KarabinerImportItemStatus: Equatable {
    case ready
    case conflict(String)
    case unsupported(String)
}

struct KarabinerImportShortcutItem: Identifiable, Equatable {
    let id = UUID()
    let ruleDescription: String
    let shortcutRule: KeyboardShortcutRule?
    let status: KarabinerImportItemStatus
    var selected: Bool
}

struct KarabinerImportHIDItem: Identifiable, Equatable {
    let id = UUID()
    let scopeLabel: String
    let hidRule: HIDKeyRemapRule?
    let status: KarabinerImportItemStatus
    var selected: Bool
}

struct KarabinerImportPreview: Equatable {
    let profileName: String
    let shortcutItems: [KarabinerImportShortcutItem]
    let hidItems: [KarabinerImportHIDItem]
    let enablesHomeEndNavigation: Bool
    let detectedKoreanTriggers: [TriggerSpec]
    let karabinerIsRunning: Bool
}

/// Strictly read-only parser for `~/.config/karabiner/karabiner.json`.
/// Never modifies `karabiner.json` and NEVER executes any `shell_command` while analyzing.
enum KarabinerImportSupport {
    static let defaultConfigPath = (NSHomeDirectory() as NSString)
        .appendingPathComponent(".config/karabiner/karabiner.json")

    static func loadDefault(karabinerRunning: Bool = false) -> KarabinerImportPreview? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: defaultConfigPath)) else {
            return nil
        }
        return parse(data: data, karabinerRunning: karabinerRunning)
    }

    static func load(at url: URL, karabinerRunning: Bool = false) -> KarabinerImportPreview? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension.lowercased() == "zip" || isZIPData(data) {
            return parseZIP(data: data, karabinerRunning: karabinerRunning)
        }
        return parse(data: data, karabinerRunning: karabinerRunning)
    }

    /// Reads a Karabiner `.zip` backup strictly in-memory via `InMemoryZIPReader` (zero disk extraction),
    /// preferring the primary `karabiner.json` entry over `automatic_backups/` or copies.
    static func parseZIP(data: Data, karabinerRunning: Bool = false) -> KarabinerImportPreview? {
        guard let entries = try? InMemoryZIPReader.listEntries(in: data) else { return nil }
        let jsonEntries = entries.filter { entry in
            !entry.name.hasSuffix("/")
                && !entry.name.hasPrefix("__MACOSX/")
                && entry.name.lowercased().hasSuffix(".json")
        }
        guard !jsonEntries.isEmpty else { return nil }

        // Prefer exact basename `karabiner.json` outside `automatic_backups/`, shortest path first.
        let ranked = jsonEntries.sorted { lhs, rhs in
            func score(_ name: String) -> (Int, Int, String) {
                let lower = name.lowercased()
                let base = (lower as NSString).lastPathComponent
                let inBackup = lower.contains("automatic_backups/") ? 1 : 0
                let exactName = (base == "karabiner.json") ? 0 : 1
                return (exactName * 2 + inBackup, name.count, name)
            }
            return score(lhs.name) < score(rhs.name)
        }

        for candidate in ranked {
            if let entryData = try? InMemoryZIPReader.readEntry(candidate, from: data),
               let preview = parse(data: entryData, karabinerRunning: karabinerRunning) {
                return preview
            }
        }
        return nil
    }

    private static func isZIPData(_ data: Data) -> Bool {
        data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B && data[2] == 0x03 && data[3] == 0x04
    }

    /// Built-in generalized productivity preset inspired by power-user Karabiner setups
    /// (zero personal paths — uses `~/Desktop` and standard macOS app names/bundle IDs).
    static func builtInRecommendedPreset(karabinerRunning: Bool = false,
                                         isInstalledApp: (String, String) -> Bool = { _, _ in true }) -> KarabinerImportPreview {
        // Scope Fn <-> Left Command strictly to Built-in Keyboard so external Magic Keyboards
        // never have their Left Command turned into Fn (breaking all Cmd shortcuts on external keyboards).
        let hidItems: [KarabinerImportHIDItem] = [
            KarabinerImportHIDItem(
                scopeLabel: "Built-in Keyboard",
                hidRule: HIDKeyRemapRule(device: .builtInOnly, from: .fnGlobe, to: .leftCommand, enabled: true),
                status: .ready,
                selected: true
            ),
            KarabinerImportHIDItem(
                scopeLabel: "Built-in Keyboard",
                hidRule: HIDKeyRemapRule(device: .builtInOnly, from: .leftCommand, to: .fnGlobe, enabled: true),
                status: .ready,
                selected: true
            ),
            KarabinerImportHIDItem(
                scopeLabel: "Global",
                hidRule: HIDKeyRemapRule(device: nil, from: .backslash, to: .forwardDelete, enabled: true),
                status: .ready,
                selected: true
            ),
            KarabinerImportHIDItem(
                scopeLabel: "Global",
                hidRule: HIDKeyRemapRule(device: nil, from: .rightCommand, to: .f18, enabled: true),
                status: .ready,
                selected: true
            ),
        ]

        let systemShortcuts: [(String, GlobalShortcut, Bool, MacSuiteInputAction)] = [
            ("Terminal 새 창 (⇧⌘T)", GlobalShortcut(keyCode: Int64(kVK_ANSI_T), modifiers: [.command, .shift]), true, .appCommand(kind: .newTerminalWindow)),
            ("새 텍스트 문서 (⇧⌘E)", GlobalShortcut(keyCode: Int64(kVK_ANSI_E), modifiers: [.command, .shift]), true, .appCommand(kind: .newTextEditorDocument)),
            ("데스크탑 폴더 열기 (⇧⌘D)", GlobalShortcut(keyCode: Int64(kVK_ANSI_D), modifiers: [.command, .shift]), true, .openFolder(path: "~/Desktop", displayName: "Desktop")),
            ("시스템 설정 (⌃⇧⌘S)", GlobalShortcut(keyCode: Int64(kVK_ANSI_S), modifiers: [.command, .shift, .control]), true, .openApp(bundleID: "com.apple.systempreferences", appName: "System Settings", toggleHide: false)),
            ("활동 모니터 (⌃⇧⌘⌫)", GlobalShortcut(keyCode: Int64(kVK_Delete), modifiers: [.command, .shift, .control]), true, .openApp(bundleID: "com.apple.ActivityMonitor", appName: "Activity Monitor", toggleHide: false)),
        ]

        let optionalApps: [(String, GlobalShortcut, Bool, String, String)] = [
            ("ChatGPT (⌃⇧⌘C)", GlobalShortcut(keyCode: Int64(kVK_ANSI_C), modifiers: [.command, .shift, .control]), false, "com.openai.chat", "ChatGPT"),
            ("Obsidian (⇧⌘O)", GlobalShortcut(keyCode: Int64(kVK_ANSI_O), modifiers: [.command, .shift]), false, "md.obsidian", "Obsidian"),
            ("Naver Whale (⇧⌘W)", GlobalShortcut(keyCode: Int64(kVK_ANSI_W), modifiers: [.command, .shift]), true, "com.naver.Whale", "Whale"),
            ("KakaoTalk (⇧⌘K)", GlobalShortcut(keyCode: Int64(kVK_ANSI_K), modifiers: [.command, .shift]), true, "com.kakao.KakaoTalkMac", "KakaoTalk"),
            ("Telegram (⌃⇧⌘T)", GlobalShortcut(keyCode: Int64(kVK_ANSI_T), modifiers: [.command, .shift, .control]), true, "ru.keepcoder.Telegram", "Telegram"),
            ("Microsoft Word (⌃⇧⌘W)", GlobalShortcut(keyCode: Int64(kVK_ANSI_W), modifiers: [.command, .shift, .control]), true, "com.microsoft.Word", "Microsoft Word"),
            ("Microsoft Excel (⌃⇧⌘X)", GlobalShortcut(keyCode: Int64(kVK_ANSI_X), modifiers: [.command, .shift, .control]), true, "com.microsoft.Excel", "Microsoft Excel"),
            ("Microsoft PowerPoint (⌃⇧⌘P)", GlobalShortcut(keyCode: Int64(kVK_ANSI_P), modifiers: [.command, .shift, .control]), true, "com.microsoft.Powerpoint", "Microsoft PowerPoint"),
            ("Cyberduck (⌃⇧⌘D)", GlobalShortcut(keyCode: Int64(kVK_ANSI_D), modifiers: [.command, .shift, .control]), false, "ch.sudo.cyberduck", "Cyberduck"),
            ("TeamViewer (⌃⇧⌘V)", GlobalShortcut(keyCode: Int64(kVK_ANSI_V), modifiers: [.command, .shift, .control]), false, "com.teamviewer.TeamViewer", "TeamViewer"),
            ("Opera (⌃⇧⌘O)", GlobalShortcut(keyCode: Int64(kVK_ANSI_O), modifiers: [.command, .shift, .control]), true, "com.operasoftware.Opera", "Opera"),
            ("Paintbrush (⇧⌘P)", GlobalShortcut(keyCode: Int64(kVK_ANSI_P), modifiers: [.command, .shift]), true, "com.soggywaffles.Paintbrush", "Paintbrush"),
        ]

        var shortcutItems: [KarabinerImportShortcutItem] = systemShortcuts.map { title, sc, optAny, action in
            KarabinerImportShortcutItem(
                ruleDescription: title,
                shortcutRule: KeyboardShortcutRule(name: title, shortcut: sc, optionalAnyModifiers: optAny, action: action, enabled: true),
                status: .ready,
                selected: true
            )
        }
        for (title, sc, optAny, bundleID, appName) in optionalApps {
            let installed = isInstalledApp(bundleID, appName)
            shortcutItems.append(KarabinerImportShortcutItem(
                ruleDescription: installed ? title : "\(title) (미설치)",
                shortcutRule: KeyboardShortcutRule(
                    name: title,
                    shortcut: sc,
                    optionalAnyModifiers: optAny,
                    action: .openApp(bundleID: bundleID, appName: appName, toggleHide: false),
                    enabled: true
                ),
                status: .ready,
                selected: installed
            ))
        }

        return KarabinerImportPreview(
            profileName: "MacSuite Recommended Productivity Preset",
            shortcutItems: shortcutItems,
            hidItems: hidItems,
            enablesHomeEndNavigation: true,
            detectedKoreanTriggers: [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)],
            karabinerIsRunning: karabinerRunning
        )
    }

    static func parse(data: Data, karabinerRunning: Bool = false) -> KarabinerImportPreview? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = root["profiles"] as? [[String: Any]],
              !profiles.isEmpty else {
            return nil
        }

        let profile = profiles.first(where: { ($0["selected"] as? Bool) == true }) ?? profiles[0]
        let profileName = (profile["name"] as? String) ?? "Default"

        var hidItems: [KarabinerImportHIDItem] = []
        var shortcutItems: [KarabinerImportShortcutItem] = []
        var enablesHomeEnd = false
        var seenShortcutCombos: [String: String] = [:]

        // 1. Global simple_modifications
        var globalHasFnRemap = false
        if let simples = profile["simple_modifications"] as? [[String: Any]] {
            for mod in simples {
                let parsed = parseSimpleModification(mod, device: nil, scopeLabel: "Global")
                if parsed.hidRule?.from == .fnGlobe { globalHasFnRemap = true }
                hidItems.append(parsed)
            }
        }

        // 2. Per-device simple_modifications
        if let devices = profile["devices"] as? [[String: Any]] {
            for dev in devices {
                if (dev["ignore"] as? Bool) == true { continue }
                guard let simples = dev["simple_modifications"] as? [[String: Any]], !simples.isEmpty else { continue }
                let ids = dev["identifiers"] as? [String: Any]
                let vendorID = (ids?["vendor_id"] as? NSNumber)?.intValue
                let productID = (ids?["product_id"] as? NSNumber)?.intValue
                let isBuiltIn = (ids?["is_built_in_keyboard"] as? Bool) ?? false
                if !isBuiltIn && (vendorID == nil || productID == nil) {
                    for _ in simples {
                        hidItems.append(KarabinerImportHIDItem(
                            scopeLabel: "External (no VID/PID)",
                            hidRule: nil,
                            status: .unsupported("장치 VID/PID 식별자가 없는 규칙 (다른 외장 키보드 오적용 방지를 위해 건너뜀)"),
                            selected: false
                        ))
                    }
                    continue
                }
                let label: String = {
                    if isBuiltIn { return "Built-in Keyboard" }
                    if let v = vendorID, let p = productID {
                        return String(format: "Keyboard (%04X:%04X)", v, p)
                    }
                    return "External Keyboard"
                }()
                let descriptor = isBuiltIn && vendorID == nil && productID == nil
                    ? KeyboardDeviceDescriptor.builtInOnly
                    : KeyboardDeviceDescriptor(
                        vendorID: vendorID,
                        productID: productID,
                        isBuiltIn: isBuiltIn,
                        productName: label
                    )
                var deviceRemapsFn = false
                var deviceRemapsLeftCmd = false
                for mod in simples {
                    let item = parseSimpleModification(mod, device: descriptor, scopeLabel: label)
                    if item.hidRule?.from == .fnGlobe { deviceRemapsFn = true }
                    if item.hidRule?.from == .leftCommand { deviceRemapsLeftCmd = true }
                    hidItems.append(item)
                }
                // In Karabiner, per-device simple_modifications replace global rules for that keyboard.
                // If an external keyboard overrides left_command without remapping fn, emit an explicit
                // fn -> fn identity rule so global fn -> left_command does not leak onto that external keyboard.
                if globalHasFnRemap && !isBuiltIn && deviceRemapsLeftCmd && !deviceRemapsFn {
                    hidItems.append(KarabinerImportHIDItem(
                        scopeLabel: label,
                        hidRule: HIDKeyRemapRule(device: descriptor, from: .fnGlobe, to: .fnGlobe, enabled: true),
                        status: .ready,
                        selected: true
                    ))
                }
            }
        }

        // 3. Complex modifications
        if let complex = profile["complex_modifications"] as? [String: Any],
           let rules = complex["rules"] as? [[String: Any]] {
            for rule in rules {
                let desc = (rule["description"] as? String) ?? "Complex Rule"
                guard let manipulators = rule["manipulators"] as? [[String: Any]] else { continue }

                for manip in manipulators {
                    if let conditions = manip["conditions"] as? [[String: Any]], !conditions.isEmpty {
                        shortcutItems.append(KarabinerImportShortcutItem(
                            ruleDescription: desc,
                            shortcutRule: nil,
                            status: .unsupported("App/variable conditions are not auto-imported"),
                            selected: false
                        ))
                        continue
                    }

                    guard let from = manip["from"] as? [String: Any] else { continue }
                    guard let fromKey = (from["key_code"] as? String)?.lowercased() else {
                        let unsupportedKind: String
                        if from["simultaneous"] != nil { unsupportedKind = "Simultaneous chord trigger" }
                        else if from["pointing_button"] != nil { unsupportedKind = "Pointing button trigger" }
                        else if from["consumer_key_code"] != nil { unsupportedKind = "Consumer media key trigger" }
                        else { unsupportedKind = "Unsupported non-key trigger" }
                        shortcutItems.append(KarabinerImportShortcutItem(
                            ruleDescription: desc,
                            shortcutRule: nil,
                            status: .unsupported(unsupportedKind),
                            selected: false
                        ))
                        continue
                    }

                    // Detect Home / End line-navigation manipulators
                    if fromKey == "home" || fromKey == "end" {
                        enablesHomeEnd = true
                        continue
                    }

                    let modsDict = from["modifiers"] as? [String: Any]
                    let mandatory = (modsDict?["mandatory"] as? [String]) ?? []
                    let optional = (modsDict?["optional"] as? [String]) ?? []
                    let optionalAny = optional.contains { $0.lowercased() == "any" }

                    guard let parsedShortcut = buildShortcut(keyName: fromKey, mandatoryModifiers: mandatory) else {
                        shortcutItems.append(KarabinerImportShortcutItem(
                            ruleDescription: desc,
                            shortcutRule: nil,
                            status: .unsupported("Unsupported trigger or modifier: \(mandatory.joined(separator: "+")) \(fromKey)"),
                            selected: false
                        ))
                        continue
                    }

                    guard let toList = manip["to"] as? [[String: Any]], let firstTo = toList.first else { continue }

                    if let swFunc = firstTo["software_function"] as? [String: Any],
                       let openApp = swFunc["open_application"] as? [String: Any] {
                        let bundleID = (openApp["bundle_identifier"] as? String) ?? ""
                        let filePath = (openApp["file_path"] as? String) ?? ""
                        let appName: String = {
                            if !filePath.isEmpty {
                                return ((filePath as NSString).lastPathComponent as NSString).deletingPathExtension
                            }
                            return bundleID.split(separator: ".").last.map(String.init) ?? desc
                        }()
                        if !bundleID.isEmpty || !filePath.isEmpty {
                            let action = MacSuiteInputAction.openApp(bundleID: bundleID, appName: appName, toggleHide: false)
                            let comboKey = parsedShortcut.storageValue
                            let status: KarabinerImportItemStatus
                            let shouldSelect: Bool
                            if let prior = seenShortcutCombos[comboKey] {
                                status = .conflict("Same key as ‘\(prior)’ (\(optionalAny ? "optional: any" : "exact"))")
                                shouldSelect = false
                            } else {
                                seenShortcutCombos[comboKey] = desc
                                status = .ready
                                shouldSelect = true
                            }
                            let itemRule = KeyboardShortcutRule(
                                name: desc,
                                shortcut: parsedShortcut,
                                optionalAnyModifiers: optionalAny,
                                action: action,
                                enabled: true
                            )
                            shortcutItems.append(KarabinerImportShortcutItem(
                                ruleDescription: desc,
                                shortcutRule: itemRule,
                                status: status,
                                selected: shouldSelect
                            ))
                        }
                    } else if let shell = firstTo["shell_command"] as? String {
                        if let action = parseShellCommand(shell) {
                            let comboKey = parsedShortcut.storageValue
                            let status: KarabinerImportItemStatus
                            let shouldSelect: Bool
                            if let prior = seenShortcutCombos[comboKey] {
                                status = .conflict("Same key as ‘\(prior)’ (\(optionalAny ? "optional: any" : "exact"))")
                                shouldSelect = false
                            } else {
                                seenShortcutCombos[comboKey] = desc
                                status = .ready
                                shouldSelect = true
                            }
                            let itemRule = KeyboardShortcutRule(
                                name: desc,
                                shortcut: parsedShortcut,
                                optionalAnyModifiers: optionalAny,
                                action: action,
                                enabled: true
                            )
                            shortcutItems.append(KarabinerImportShortcutItem(
                                ruleDescription: desc,
                                shortcutRule: itemRule,
                                status: status,
                                selected: shouldSelect
                            ))
                        } else {
                            shortcutItems.append(KarabinerImportShortcutItem(
                                ruleDescription: desc,
                                shortcutRule: nil,
                                status: .unsupported("Custom shell command requires manual review"),
                                selected: false
                            ))
                        }
                    } else if firstTo["select_input_source"] != nil {
                        // Covered by Korean/English discovery below.
                        continue
                    } else if let toKeyName = (firstTo["key_code"] as? String)?.lowercased() {
                        let toMods = (firstTo["modifiers"] as? [String]) ?? []
                        if let targetSC = buildShortcut(keyName: toKeyName, mandatoryModifiers: toMods) {
                            let comboKey = parsedShortcut.storageValue
                            let status: KarabinerImportItemStatus = seenShortcutCombos[comboKey] != nil
                                ? .conflict("Overlaps with ‘\(seenShortcutCombos[comboKey]!)’")
                                : .ready
                            if seenShortcutCombos[comboKey] == nil { seenShortcutCombos[comboKey] = desc }
                            let itemRule = KeyboardShortcutRule(
                                name: desc,
                                shortcut: parsedShortcut,
                                optionalAnyModifiers: optionalAny,
                                action: .sendShortcut(storageValue: targetSC.storageValue),
                                enabled: true
                            )
                            shortcutItems.append(KarabinerImportShortcutItem(
                                ruleDescription: desc,
                                shortcutRule: itemRule,
                                status: status,
                                selected: status == .ready
                            ))
                        }
                    }
                }
            }
        }

        let koreanDiscovery = KarabinerConfigParser.parse(data: data)
        return KarabinerImportPreview(
            profileName: profileName,
            shortcutItems: shortcutItems,
            hidItems: hidItems,
            enablesHomeEndNavigation: enablesHomeEnd,
            detectedKoreanTriggers: koreanDiscovery.detectedTriggers,
            karabinerIsRunning: karabinerRunning
        )
    }

    private static func parseSimpleModification(_ mod: [String: Any],
                                                device: KeyboardDeviceDescriptor?,
                                                scopeLabel: String) -> KarabinerImportHIDItem {
        let fromDict = mod["from"] as? [String: Any]
        let fromName = extractKeyName(fromDict) ?? "?"

        let toDict: [String: Any]? = {
            if let arr = mod["to"] as? [[String: Any]] { return arr.first }
            return mod["to"] as? [String: Any]
        }()
        let toName = extractKeyName(toDict) ?? "?"

        guard let fromKey = HIDRemapKey.fromKarabinerName(fromName),
              let toKey = HIDRemapKey.fromKarabinerName(toName) else {
            return KarabinerImportHIDItem(
                scopeLabel: scopeLabel,
                hidRule: nil,
                status: .unsupported("\(fromName) → \(toName)"),
                selected: false
            )
        }
        return KarabinerImportHIDItem(
            scopeLabel: scopeLabel,
            hidRule: HIDKeyRemapRule(device: device, from: fromKey, to: toKey, enabled: true),
            status: .ready,
            selected: true
        )
    }

    private static func extractKeyName(_ dict: [String: Any]?) -> String? {
        guard let dict else { return nil }
        return (dict["key_code"] as? String)
            ?? (dict["apple_vendor_top_case_key_code"] as? String)
            ?? (dict["consumer_key_code"] as? String)
    }

    /// Parses safe, known Karabiner `shell_command` patterns strictly as data (never executing them):
    /// `open -a "App"`, `open ~/Folder` / `open "/path"`, or Terminal/CotEditor new window/document scripts.
    static func parseShellCommand(_ command: String) -> MacSuiteInputAction? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Known AppleScript app commands
        if trimmed.contains("osascript") {
            if trimmed.localizedCaseInsensitiveContains("Terminal") && trimmed.localizedCaseInsensitiveContains("do script") {
                return .appCommand(kind: .newTerminalWindow)
            }
            if (trimmed.localizedCaseInsensitiveContains("CotEditor") || trimmed.localizedCaseInsensitiveContains("TextEdit"))
                && trimmed.localizedCaseInsensitiveContains("make new document") {
                return .appCommand(kind: .newTextEditorDocument)
            }
            if trimmed.localizedCaseInsensitiveContains("Finder") && trimmed.localizedCaseInsensitiveContains("make new Finder window") {
                return .appCommand(kind: .newFinderWindow)
            }
            return nil
        }

        // Disallow shell chaining / pipes / subshells for safety.
        let unsafeTokens = [";", "&&", "||", "|", "`", "$(", ">", "<"]
        if unsafeTokens.contains(where: { trimmed.contains($0) }) {
            return nil
        }

        // Pattern: `open -a 'App Name'` or `open -a "App Name"` or `open -a AppName`
        if trimmed.hasPrefix("open -a ") {
            let rest = String(trimmed.dropFirst("open -a ".count)).trimmingCharacters(in: .whitespaces)
            let appName = unquote(rest)
            guard !appName.isEmpty else { return nil }
            let resolvedBundle = resolveBundleID(forAppName: appName) ?? ""
            return .openApp(bundleID: resolvedBundle, appName: appName, toggleHide: false)
        }

        // Pattern: `open ~/Desktop` or `open "/Users/.../Folder"`
        if trimmed.hasPrefix("open ") {
            let rest = String(trimmed.dropFirst("open ".count)).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("-") { return nil }
            let path = unquote(rest)
            guard path.hasPrefix("/") || path.hasPrefix("~") else { return nil }
            let display = (path as NSString).lastPathComponent
            return .openFolder(path: path, displayName: display)
        }

        return nil
    }

    private static func unquote(_ s: String) -> String {
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")),
           s.count >= 2 {
            return String(s.dropFirst().dropLast())
        }
        return s.replacingOccurrences(of: "\\ ", with: " ")
    }

    private static func resolveBundleID(forAppName name: String) -> String? {
        let appFile = name.hasSuffix(".app") ? name : "\(name).app"
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
        for dir in dirs {
            let full = (dir as NSString).appendingPathComponent(appFile)
            if let bundle = Bundle(path: full), let id = bundle.bundleIdentifier {
                return id
            }
        }
        return nil
    }

    static func buildShortcut(keyName: String, mandatoryModifiers: [String]) -> GlobalShortcut? {
        guard let keyCode = keyCode(forKarabinerKeyName: keyName) else { return nil }
        var mods: GlobalShortcutModifiers = []
        for raw in mandatoryModifiers {
            let m = raw.lowercased()
            if m == "command" || m == "left_command" || m == "right_command"
                || m == "gui" || m == "left_gui" || m == "right_gui" {
                mods.insert(.command)
            } else if m == "control" || m == "left_control" || m == "right_control" {
                mods.insert(.control)
            } else if m == "option" || m == "left_option" || m == "right_option"
                || m == "alt" || m == "left_alt" || m == "right_alt" {
                mods.insert(.option)
            } else if m == "shift" || m == "left_shift" || m == "right_shift" {
                mods.insert(.shift)
            } else {
                // Reject unknown mandatory modifiers (`fn`, `caps_lock`, `any`) rather than
                // silently widening `fn+cmd+h` into `cmd+h`.
                return nil
            }
        }
        let sc = GlobalShortcut(keyCode: keyCode, modifiers: mods)
        return (mods.isEmpty ? sc.hasPrintableKey : sc.isValid) ? sc : nil
    }

    static func keyCode(forKarabinerKeyName name: String) -> Int64? {
        switch name.lowercased() {
        case "a": return Int64(kVK_ANSI_A)
        case "b": return Int64(kVK_ANSI_B)
        case "c": return Int64(kVK_ANSI_C)
        case "d": return Int64(kVK_ANSI_D)
        case "e": return Int64(kVK_ANSI_E)
        case "f": return Int64(kVK_ANSI_F)
        case "g": return Int64(kVK_ANSI_G)
        case "h": return Int64(kVK_ANSI_H)
        case "i": return Int64(kVK_ANSI_I)
        case "j": return Int64(kVK_ANSI_J)
        case "k": return Int64(kVK_ANSI_K)
        case "l": return Int64(kVK_ANSI_L)
        case "m": return Int64(kVK_ANSI_M)
        case "n": return Int64(kVK_ANSI_N)
        case "o": return Int64(kVK_ANSI_O)
        case "p": return Int64(kVK_ANSI_P)
        case "q": return Int64(kVK_ANSI_Q)
        case "r": return Int64(kVK_ANSI_R)
        case "s": return Int64(kVK_ANSI_S)
        case "t": return Int64(kVK_ANSI_T)
        case "u": return Int64(kVK_ANSI_U)
        case "v": return Int64(kVK_ANSI_V)
        case "w": return Int64(kVK_ANSI_W)
        case "x": return Int64(kVK_ANSI_X)
        case "y": return Int64(kVK_ANSI_Y)
        case "z": return Int64(kVK_ANSI_Z)
        case "0": return Int64(kVK_ANSI_0)
        case "1": return Int64(kVK_ANSI_1)
        case "2": return Int64(kVK_ANSI_2)
        case "3": return Int64(kVK_ANSI_3)
        case "4": return Int64(kVK_ANSI_4)
        case "5": return Int64(kVK_ANSI_5)
        case "6": return Int64(kVK_ANSI_6)
        case "7": return Int64(kVK_ANSI_7)
        case "8": return Int64(kVK_ANSI_8)
        case "9": return Int64(kVK_ANSI_9)
        case "spacebar", "space": return Int64(kVK_Space)
        case "return_or_enter", "return": return Int64(kVK_Return)
        case "tab": return Int64(kVK_Tab)
        case "escape": return Int64(kVK_Escape)
        case "delete_or_backspace": return Int64(kVK_Delete)
        case "delete_forward": return Int64(kVK_ForwardDelete)
        case "left_arrow": return Int64(kVK_LeftArrow)
        case "right_arrow": return Int64(kVK_RightArrow)
        case "up_arrow": return Int64(kVK_UpArrow)
        case "down_arrow": return Int64(kVK_DownArrow)
        case "hyphen", "minus": return Int64(kVK_ANSI_Minus)
        case "equal_sign", "equal": return Int64(kVK_ANSI_Equal)
        case "open_bracket": return Int64(kVK_ANSI_LeftBracket)
        case "close_bracket": return Int64(kVK_ANSI_RightBracket)
        case "backslash": return Int64(kVK_ANSI_Backslash)
        case "semicolon": return Int64(kVK_ANSI_Semicolon)
        case "quote": return Int64(kVK_ANSI_Quote)
        case "grave_accent_and_tilde": return Int64(kVK_ANSI_Grave)
        case "comma": return Int64(kVK_ANSI_Comma)
        case "period": return Int64(kVK_ANSI_Period)
        case "slash": return Int64(kVK_ANSI_Slash)
        case "home": return Int64(kVK_Home)
        case "end": return Int64(kVK_End)
        default:
            return VirtualKeyCode.fromKarabinerKeyName(name)
        }
    }
}
