// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import CoreGraphics
import Foundation

/// All-in-one keyboard shortcut launcher, Home/End navigator, per-keyboard HID key remapper,
/// and 1-click Korean/English trigger coordinator (Karabiner-Elements replacement for everyday setups).
final class KeyboardMapperService: ObservableObject {
    static let shared = KeyboardMapperService()

    private static let syntheticEventMarker: Int64 = 0x564F5253

    @Published private(set) var shortcutRules: [KeyboardShortcutRule] = []
    @Published private(set) var hidRules: [HIDKeyRemapRule] = []
    @Published private(set) var isTapRunning = false
    @Published private(set) var lastStatusNote: String?

    private let defaults = UserDefaults.standard
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var activeRulesSnapshot: [KeyboardShortcutRule] = []
    private var homeEndEnabled = false
    /// KeyCodes whose initial `keyDown` was swallowed, so auto-repeats and the matching `keyUp`
    /// never leak through to the focused app.
    private var consumedKeyCodes = Set<Int64>()

    private init() {
        loadFromDefaults()
        SessionActivity.shared.onChange { [weak self] active in
            guard let self else { return }
            if active {
                self.syncWithPreferences()
            } else {
                self.tearDownTap()
            }
        }
    }

    func syncWithPreferences() {
        loadFromDefaults()
        let available = AppFeature.keyboardMapper.isAvailable
        let mapperEnabled = available && defaults.bool(forKey: DefaultsKey.keyboardMapperEnabled)
        let hidEnabled = available && defaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled)
        homeEndEnabled = mapperEnabled && defaults.bool(forKey: DefaultsKey.keyboardMapperHomeEndEnabled)
        activeRulesSnapshot = mapperEnabled ? shortcutRules.filter(\.enabled) : []

        // Sync per-keyboard HID remapping through the unified coordinator.
        UnifiedHIDRemapManager.shared.reconcile(enabled: hidEnabled, rules: hidRules)

        let wantsTap = mapperEnabled && (!activeRulesSnapshot.isEmpty || homeEndEnabled)
        let canOwnTap = SessionActivitySupport.tapShouldRun(
            featureWanted: wantsTap,
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive
        )
        guard canOwnTap else {
            tearDownTap()
            return
        }
        if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            tearDownTap()
        }
        startTapIfNeeded()
    }

    func suspend() {
        tearDownTap()
        UnifiedHIDRemapManager.shared.restoreAllSync()
    }

    // MARK: - Rule CRUD

    func addShortcutRule(_ rule: KeyboardShortcutRule) {
        shortcutRules.append(rule)
        saveShortcutRules()
        syncWithPreferences()
    }

    func updateShortcutRule(_ rule: KeyboardShortcutRule) {
        if let idx = shortcutRules.firstIndex(where: { $0.id == rule.id }) {
            shortcutRules[idx] = rule
            saveShortcutRules()
            syncWithPreferences()
        }
    }

    func removeShortcutRule(id: UUID) {
        shortcutRules.removeAll(where: { $0.id == id })
        saveShortcutRules()
        syncWithPreferences()
    }

    func addHIDRule(_ rule: HIDKeyRemapRule) {
        hidRules.append(rule)
        saveHIDRules()
        if !defaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled) {
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        }
        syncWithPreferences()
    }

    func updateHIDRule(_ rule: HIDKeyRemapRule) {
        if let idx = hidRules.firstIndex(where: { $0.id == rule.id }) {
            hidRules[idx] = rule
            saveHIDRules()
            syncWithPreferences()
        }
    }

    func removeHIDRule(id: UUID) {
        hidRules.removeAll(where: { $0.id == id })
        saveHIDRules()
        syncWithPreferences()
    }

    func restoreAllHIDKeys() {
        defaults.set(false, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        UnifiedHIDRemapManager.shared.restoreAllSync()
        lastStatusNote = L10n.shared.language == .ko
            ? "모든 물리 키보드 키 매핑을 원래 상태로 복구했습니다."
            : "Restored all physical keyboards to their original key mappings."
    }

    // MARK: - 1-Click Korean/English Trigger Presets

    func applyKoreanEnglishPreset(_ preset: KoreanEnglishQuickPreset) {
        let isKo = L10n.shared.language == .ko
        let tail = TailIMEService.shared
        let karabinerRunning = HIDRemapper.isKarabinerRunning()

        // Ensure TailIME is enabled.
        defaults.set(true, forKey: DefaultsKey.tailIMEEnabled)

        switch preset {
        case .rightCommand:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = !karabinerRunning
                s.optionalHIDSourceUsage = HIDKeyUsage.rightCommand
                s.optionalHIDTargetKeyCode = VirtualKeyCode.f18
            }
            lastStatusNote = karabinerRunning
                ? (isKo ? "Karabiner 실행 중: TailIME을 F18 수신으로 설정했습니다." : "Karabiner running: TailIME set to listen for F18.")
                : (isKo ? "오른쪽 Command → 한영 전환 설정이 적용되었습니다." : "Applied Right Command Korean/English switching.")

        case .capsLock:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = !karabinerRunning
                s.optionalHIDSourceUsage = HIDKeyUsage.capsLock
                s.optionalHIDTargetKeyCode = VirtualKeyCode.f18
            }
            lastStatusNote = isKo ? "Caps Lock → 한영 전환 설정이 적용되었습니다." : "Applied Caps Lock Korean/English switching."

        case .rightOption:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = !karabinerRunning
                s.optionalHIDSourceUsage = HIDKeyUsage.rightOption
                s.optionalHIDTargetKeyCode = VirtualKeyCode.f18
            }
            lastStatusNote = isKo ? "오른쪽 Option → 한영 전환 설정이 적용되었습니다." : "Applied Right Option Korean/English switching."

        case .shiftSpace:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.space, modifiers: [.shift], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = false
            }
            lastStatusNote = isKo ? "Shift + Space 한영 전환 설정이 적용되었습니다." : "Applied Shift + Space Korean/English switching."

        case .controlSpace:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.space, modifiers: [.control], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = false
            }
            lastStatusNote = isKo ? "Control + Space 한영 전환 설정이 적용되었습니다." : "Applied Control + Space Korean/English switching."

        case .f18External:
            tail.updateSettings { s in
                s.userTriggers = [
                    TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .karabiner),
                    TriggerSpec(keyCode: VirtualKeyCode.f19, modifiers: [], kind: .ownedKey, origin: .karabiner),
                ]
                s.optionalHIDRemapEnabled = false
            }
            lastStatusNote = isKo ? "F18/F19 외부 한영 트리거 수신 모드가 적용되었습니다." : "Applied F18/F19 external trigger mode."
        }
        tail.syncWithPreferences()
    }

    // MARK: - Karabiner Import Application

    func applyKarabinerImport(shortcuts: [KeyboardShortcutRule],
                              hidRules importedHID: [HIDKeyRemapRule],
                              enableHomeEnd: Bool) {
        var addedShortcuts = 0
        for rule in shortcuts {
            if !shortcutRules.contains(where: { $0.shortcutStorage == rule.shortcutStorage && $0.action == rule.action }) {
                shortcutRules.append(rule)
                addedShortcuts += 1
            }
        }
        var addedHID = 0
        for h in importedHID {
            if !hidRules.contains(where: { $0.device == h.device && $0.from == h.from && $0.to == h.to }) {
                hidRules.append(h)
                addedHID += 1
            }
        }
        saveShortcutRules()
        saveHIDRules()
        defaults.set(true, forKey: DefaultsKey.keyboardMapperEnabled)
        if enableHomeEnd {
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHomeEndEnabled)
        }
        if addedHID > 0 && !HIDRemapper.isKarabinerRunning() {
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        }
        syncWithPreferences()
        lastStatusNote = L10n.shared.language == .ko
            ? "Karabiner에서 단축키 \(addedShortcuts)개, 키 매핑 \(addedHID)개를 가져왔습니다."
            : "Imported \(addedShortcuts) shortcut(s) and \(addedHID) key mapping(s) from Karabiner."
    }

    // MARK: - CGEventTap

    private func startTapIfNeeded() {
        guard tap == nil else {
            isTapRunning = true
            return
        }
        guard AXIsProcessTrusted() else {
            isTapRunning = false
            return
        }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let svc = Unmanaged<KeyboardMapperService>.fromOpaque(userInfo).takeUnretainedValue()
                return svc.handleEvent(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            isTapRunning = false
            return
        }
        tap = newTap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        runLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        isTapRunning = true
    }

    private func tearDownTap() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        consumedKeyCodes.removeAll()
        isTapRunning = false
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            consumedKeyCodes.removeAll()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // Never intercept while recording a shortcut or for our own synthetic events.
        if ShortcutCapture.isCapturing { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        if type == .keyUp {
            if consumedKeyCodes.remove(keyCode) != nil {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        // Swallow auto-repeat keyDowns for any key whose initial press was already consumed.
        if isRepeat && consumedKeyCodes.contains(keyCode) {
            return nil
        }

        let modifiers = GlobalShortcutModifiers(cgFlags: event.flags)

        // 1. Custom shortcut rules (ignore key auto-repeat for launchers/actions)
        if !isRepeat,
           let matched = KeyboardMapperSupport.matchShortcutRule(
               keyCode: keyCode,
               modifiers: modifiers,
               rules: activeRulesSnapshot
           ) {
            consumedKeyCodes.insert(keyCode)
            let action = matched.action
            DispatchQueue.main.async {
                MacSuiteInputActionExecutor.execute(action)
            }
            return nil
        }

        // 2. Home / End (+ Shift) line-start / line-end translation
        if homeEndEnabled,
           let translated = KeyboardMapperSupport.translateHomeEnd(
               keyCode: keyCode,
               modifiers: modifiers,
               frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
           ) {
            consumedKeyCodes.insert(keyCode)
            MacSuiteInputActionExecutor.postKeyCombo(keyCode: translated.keyCode, flags: translated.flags)
            return nil
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Persistence

    private func loadFromDefaults() {
        if let data = defaults.data(forKey: DefaultsKey.keyboardMapperShortcutRules),
           let decoded = try? JSONDecoder().decode([KeyboardShortcutRule].self, from: data) {
            shortcutRules = decoded
        } else {
            shortcutRules = []
        }
        if let data = defaults.data(forKey: DefaultsKey.keyboardMapperHIDRules),
           let decoded = try? JSONDecoder().decode([HIDKeyRemapRule].self, from: data) {
            hidRules = decoded
        } else {
            hidRules = []
        }
    }

    private func saveShortcutRules() {
        if let data = try? JSONEncoder().encode(shortcutRules) {
            defaults.set(data, forKey: DefaultsKey.keyboardMapperShortcutRules)
        }
    }

    private func saveHIDRules() {
        if let data = try? JSONEncoder().encode(hidRules) {
            defaults.set(data, forKey: DefaultsKey.keyboardMapperHIDRules)
        }
    }
}
