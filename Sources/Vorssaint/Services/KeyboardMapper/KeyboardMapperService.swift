// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import CoreGraphics
import CSystemBridge
import Foundation

/// Global keyboard shortcut launcher, reliable CGEventTap popular toggles (Home/End, Korean ₩→`,
/// Shift+Backspace→⌦), Karabiner-Elements Companion rule generator (never mutating `karabiner.json`),
/// and standalone 1-click Korean/English key setup via TailIME (works with or without Karabiner).
///
/// Reliability architecture:
/// - Exact modifier-bearing launcher rules are registered via Carbon `RegisterEventHotKey` (works without
///   Accessibility permission, never times out, and works even under Secure Input). Registration conflicts
///   (`status != noErr`) are surfaced per rule.
/// - Remaining rules (`optional: any`, bare keys, Carbon-declined combos) + in-place key edits (Home/End,
///   Korean `₩` -> backtick, Shift+Backspace -> Forward Delete) run on a dedicated high-priority background
///   `CGEventTap` thread with an immutable pre-parsed rule snapshot, cached frontmost app & Korean input source,
///   in-place keyDown/keyUp editing (preserving auto-repeat), and wake/watchdog re-arming.
/// - Low-level hardware key swaps (`Fn↔⌘`, `\→⌦`, external modifier layout, `Caps Lock→Esc/Ctrl`) are
///   delegated to Karabiner-Elements via standard Complex Modification asset JSON rather than fragile
///   user-space `UserKeyMapping`, while TailIME keeps standalone Korean/English key remapping working
///   even when Karabiner-Elements is not installed.
final class KeyboardMapperService: ObservableObject {
    static let shared = KeyboardMapperService()

    private static let syntheticEventMarker: Int64 = 0x564F5253
    private static let carbonHotKeySignature: OSType = 0x4D53_4B4D // 'MSKM'

    @Published private(set) var shortcutRules: [KeyboardShortcutRule] = []
    @Published private(set) var hidRules: [HIDKeyRemapRule] = []
    @Published private(set) var isTapRunning = false
    @Published private(set) var tapIsHIDLevel = false
    @Published private(set) var carbonRegisteredCount = 0
    @Published private(set) var carbonFailedRuleIDs: Set<UUID> = []
    @Published private(set) var karabinerSelection = KarabinerCompanionSelection()
    @Published private(set) var karabinerStatus: KarabinerCompanionStatus = .empty
    @Published private(set) var detectedUtilities: [DetectedInputUtility] = []
    @Published private(set) var lastStatusNote: String?
    @Published var isDiagnosticTesting = false {
        didSet {
            stateLock.lock()
            snapshot.diagnosticTesting = isDiagnosticTesting
            stateLock.unlock()
            if !isDiagnosticTesting {
                lastDiagnosticEvent = nil
            }
            syncWithPreferences()
        }
    }
    @Published private(set) var lastDiagnosticEvent: String?

    private let defaults = UserDefaults.standard
    private let stateLock = NSLock()
    private var lastDispatchedAction: MacSuiteInputAction?
    private var lastDispatchedSource: String?
    private var lastDispatchedRuleID: UUID?
    private var lastDispatchedUptime: TimeInterval = 0

    // Immutable snapshot read by the dedicated CGEventTap thread under `stateLock`.
    private struct TapSnapshot {
        var tapRules: [CompiledShortcutRule] = []
        var homeEndEnabled = false
        var koreanWonToBacktickEnabled = false
        var shiftBackspaceForwardDeleteEnabled = false
        var frontmostBundleID: String?
        var isKoreanInputSource = false
        var diagnosticTesting = false
        var tapIsHID = false
    }
    private var snapshot = TapSnapshot()

    // Dedicated CGEventTap background thread state (protected by `tapLifecycleLock`).
    private let tapLifecycleLock = NSLock()
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var tapPort: CFMachPort?
    private var tapShouldRun = false

    // Accessed ONLY on the dedicated tap thread.
    private var consumedKeyCodes = Set<Int64>()
    private var activeInPlaceEdits: [Int64: InPlaceKeyEdit] = [:]

    // Carbon RegisterEventHotKey state (main thread only).
    private var carbonEventHandler: EventHandlerRef?
    private var carbonHotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var carbonActionsByID: [UInt32: (ruleID: UUID, action: MacSuiteInputAction)] = [:]

    private var watchdogTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var inputSourceObserver: NSObjectProtocol?

    private init() {
        loadFromDefaults()
        refreshCachedFrontmostApp()
        refreshCachedKoreanInputSource()
        refreshCompanionEnvironment()
        installObservers()
        SessionActivity.shared.onChange { [weak self] active in
            guard let self else { return }
            if active {
                self.syncWithPreferences()
            } else {
                self.stopTapThread()
            }
        }
    }

    deinit {
        watchdogTimer?.invalidate()
        unregisterAllCarbonHotKeys()
        stopTapThread()
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
        }
    }

    func syncWithPreferences() {
        loadFromDefaults()
        let available = AppFeature.keyboardMapper.isAvailable
        let mapperEnabled = available && defaults.bool(forKey: DefaultsKey.keyboardMapperEnabled)
        let homeEnd = mapperEnabled && defaults.bool(forKey: DefaultsKey.keyboardMapperHomeEndEnabled)
        let wonBacktick = mapperEnabled && defaults.bool(forKey: DefaultsKey.keyboardMapperKoreanWonToBacktick)
        let shiftBS = mapperEnabled && defaults.bool(forKey: DefaultsKey.keyboardMapperShiftBackspaceForwardDelete)

        // v1.5.0: General per-keyboard HID remapping is retired in favor of Karabiner-Elements Companion.
        // Only restore any pending v1.4.0 recovery records on launch/uninstall; never write new general HID maps.
        refreshCompanionEnvironment()

        // 1. Register base combos of ALL modifier-bearing non-key-synthesizing rules with Carbon RegisterEventHotKey
        //    so shortcuts stay 100% reliable across all keyboards (including external Bluetooth Magic Keyboards
        //    and under Secure Input when CGEventTap pauses).
        let enabledRules = mapperEnabled ? shortcutRules.filter(\.enabled) : []
        let carbonClaimedIDs = syncCarbonHotKeys(rules: enabledRules)

        // 2. Compile ALL enabled rules (marking Carbon-registered base combos with `handledByCarbon: true`)
        //    so the background .cghidEventTap evaluates unified specificity order BEFORE WindowServer/Carbon
        //    (preventing double-fires), and .cgSessionEventTap fallback passes exact Carbon combos through.
        let allCompiled = enabledRules.compactMap { rule in
            CompiledShortcutRule(rule: rule, handledByCarbon: carbonClaimedIDs.contains(rule.id))
        }

        stateLock.lock()
        snapshot.tapRules = allCompiled
        snapshot.homeEndEnabled = homeEnd
        snapshot.koreanWonToBacktickEnabled = wonBacktick
        snapshot.shiftBackspaceForwardDeleteEnabled = shiftBS
        snapshot.diagnosticTesting = isDiagnosticTesting
        stateLock.unlock()

        let wantsTap = (mapperEnabled && (!allCompiled.isEmpty || homeEnd || wonBacktick || shiftBS)) || isDiagnosticTesting
        let canOwnTap = SessionActivitySupport.tapShouldRun(
            featureWanted: wantsTap,
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive
        )
        if canOwnTap {
            startTapThreadIfNeeded()
            startWatchdogIfNeeded()
        } else {
            stopWatchdog()
            stopTapThread()
        }
    }

    func suspend() {
        stopWatchdog()
        unregisterAllCarbonHotKeys()
        stopTapThread()
        UnifiedHIDRemapManager.shared.restoreAllSync()
    }

    // MARK: - Rule CRUD

    func addShortcutRule(_ rule: KeyboardShortcutRule) {
        shortcutRules.append(rule)
        saveShortcutRules()
        if !defaults.bool(forKey: DefaultsKey.keyboardMapperEnabled) {
            defaults.set(true, forKey: DefaultsKey.keyboardMapperEnabled)
        }
        syncWithPreferences()
    }

    func updateShortcutRule(_ rule: KeyboardShortcutRule) {
        if let idx = shortcutRules.firstIndex(where: { $0.id == rule.id }) {
            shortcutRules[idx] = rule
            saveShortcutRules()
            if rule.enabled && !defaults.bool(forKey: DefaultsKey.keyboardMapperEnabled) {
                defaults.set(true, forKey: DefaultsKey.keyboardMapperEnabled)
            }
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

    // MARK: - Popular 1-Click Karabiner Toggles (HID-backed)

    var isBackslashForwardDeleteEnabled: Bool {
        defaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled)
            && hidRules.contains(where: { $0.device == nil && $0.from == .backslash && $0.to == .forwardDelete && $0.enabled })
    }

    func setBackslashForwardDelete(_ on: Bool) {
        setGlobalHIDPair(from: .backslash, to: .forwardDelete, enabled: on)
    }

    var fnCommandSwapScope: FnCommandSwapScope {
        guard defaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled) else { return .off }
        let hasGlobal = hidRules.contains(where: { $0.device == nil && $0.from == .fnGlobe && $0.to == .leftCommand && $0.enabled })
            && hidRules.contains(where: { $0.device == nil && $0.from == .leftCommand && $0.to == .fnGlobe && $0.enabled })
        if hasGlobal { return .allKeyboards }
        let hasBuiltIn = hidRules.contains(where: { $0.device?.isBuiltInWildcard == true && $0.from == .fnGlobe && $0.to == .leftCommand && $0.enabled })
            && hidRules.contains(where: { $0.device?.isBuiltInWildcard == true && $0.from == .leftCommand && $0.to == .fnGlobe && $0.enabled })
        return hasBuiltIn ? .builtInOnly : .off
    }

    func setFnCommandSwapScope(_ scope: FnCommandSwapScope) {
        hidRules.removeAll {
            ($0.device == nil || $0.device?.isBuiltInWildcard == true)
                && (($0.from == .fnGlobe && $0.to == .leftCommand) || ($0.from == .leftCommand && $0.to == .fnGlobe))
        }
        switch scope {
        case .off:
            break
        case .builtInOnly:
            hidRules.append(HIDKeyRemapRule(device: .builtInOnly, from: .fnGlobe, to: .leftCommand, enabled: true))
            hidRules.append(HIDKeyRemapRule(device: .builtInOnly, from: .leftCommand, to: .fnGlobe, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        case .allKeyboards:
            hidRules.append(HIDKeyRemapRule(device: nil, from: .fnGlobe, to: .leftCommand, enabled: true))
            hidRules.append(HIDKeyRemapRule(device: nil, from: .leftCommand, to: .fnGlobe, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        }
        saveHIDRules()
        syncWithPreferences()
    }

    var isFnLeftCommandSwapEnabled: Bool {
        fnCommandSwapScope != .off
    }

    func setFnLeftCommandSwap(_ on: Bool) {
        setFnCommandSwapScope(on ? .builtInOnly : .off)
    }

    var externalModifierPreset: ExternalModifierPreset {
        guard defaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled) else { return .standard }
        let extRules = hidRules.filter { $0.enabled && $0.device?.isExternalWildcard == true }
        let ctrlToCmd = extRules.contains { $0.from == .leftControl && $0.to == .leftCommand }
        let optToCtrl = extRules.contains { $0.from == .leftOption && $0.to == .leftControl }
        let cmdToOpt = extRules.contains { $0.from == .leftCommand && $0.to == .leftOption }
        if ctrlToCmd && optToCtrl && cmdToOpt {
            return .controlToCommandCycle
        }
        let cmdToCtrl = extRules.contains { $0.from == .leftCommand && $0.to == .leftControl }
        if ctrlToCmd && cmdToCtrl {
            return .swapControlCommand
        }
        return .standard
    }

    func setExternalModifierPreset(_ preset: ExternalModifierPreset) {
        hidRules.removeAll {
            $0.device?.isExternalWildcard == true
                && ($0.from == .leftControl || $0.from == .leftOption || $0.from == .leftCommand)
        }
        switch preset {
        case .standard:
            break
        case .controlToCommandCycle:
            hidRules.append(HIDKeyRemapRule(device: .externalOnly, from: .leftControl, to: .leftCommand, enabled: true))
            hidRules.append(HIDKeyRemapRule(device: .externalOnly, from: .leftOption, to: .leftControl, enabled: true))
            hidRules.append(HIDKeyRemapRule(device: .externalOnly, from: .leftCommand, to: .leftOption, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        case .swapControlCommand:
            hidRules.append(HIDKeyRemapRule(device: .externalOnly, from: .leftControl, to: .leftCommand, enabled: true))
            hidRules.append(HIDKeyRemapRule(device: .externalOnly, from: .leftCommand, to: .leftControl, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        }
        saveHIDRules()
        syncWithPreferences()
    }

    var capsLockQuickMode: CapsLockQuickMode {
        let tail = TailIMEService.shared.settings
        if defaults.bool(forKey: DefaultsKey.tailIMEEnabled)
            && tail.optionalHIDRemapEnabled
            && tail.optionalHIDSourceUsage == HIDKeyUsage.capsLock {
            return .koreanEnglish
        }
        if defaults.bool(forKey: DefaultsKey.keyboardMapperHIDEnabled) {
            if hidRules.contains(where: { $0.device == nil && $0.from == .capsLock && $0.to == .escape && $0.enabled }) {
                return .escape
            }
            if hidRules.contains(where: { $0.device == nil && $0.from == .capsLock && $0.to == .leftControl && $0.enabled }) {
                return .leftControl
            }
        }
        return .standard
    }

    func setCapsLockQuickMode(_ mode: CapsLockQuickMode) {
        hidRules.removeAll { $0.device == nil && $0.from == .capsLock }
        let tail = TailIMEService.shared
        if mode != .koreanEnglish,
           tail.settings.optionalHIDRemapEnabled,
           tail.settings.optionalHIDSourceUsage == HIDKeyUsage.capsLock {
            tail.updateSettings { $0.optionalHIDRemapEnabled = false }
            tail.syncWithPreferences()
        }
        switch mode {
        case .standard:
            saveHIDRules()
            syncWithPreferences()
        case .escape:
            hidRules.append(HIDKeyRemapRule(device: nil, from: .capsLock, to: .escape, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
            saveHIDRules()
            syncWithPreferences()
        case .leftControl:
            hidRules.append(HIDKeyRemapRule(device: nil, from: .capsLock, to: .leftControl, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
            saveHIDRules()
            syncWithPreferences()
        case .koreanEnglish:
            saveHIDRules()
            applyKoreanEnglishPreset(.capsLock)
            syncWithPreferences()
        }
    }

    var isRightCommandKoreanEnabled: Bool {
        let tail = TailIMEService.shared.settings
        return defaults.bool(forKey: DefaultsKey.tailIMEEnabled)
            && tail.optionalHIDRemapEnabled
            && tail.optionalHIDSourceUsage == HIDKeyUsage.rightCommand
    }

    func setRightCommandKorean(_ on: Bool) {
        if on {
            applyKoreanEnglishPreset(.rightCommand)
        } else {
            let tail = TailIMEService.shared
            if tail.settings.optionalHIDSourceUsage == HIDKeyUsage.rightCommand {
                tail.updateSettings { $0.optionalHIDRemapEnabled = false }
                tail.syncWithPreferences()
            }
        }
        syncWithPreferences()
    }

    private func setGlobalHIDPair(from: HIDRemapKey, to: HIDRemapKey, enabled on: Bool) {
        hidRules.removeAll { $0.device == nil && $0.from == from }
        if on {
            hidRules.append(HIDKeyRemapRule(device: nil, from: from, to: to, enabled: true))
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHIDEnabled)
        }
        saveHIDRules()
        syncWithPreferences()
    }

    // MARK: - Karabiner-Elements Companion Rules (v1.5.0)

    func refreshCompanionEnvironment() {
        let karabinerRunning = HIDRemapper.isKarabinerRunning()
        let standaloneTailIME = tailime_mach_service_exists(LocalControlServer.portName)
            && !TailIMEService.shared.isRunning
        let runningBundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let status = KarabinerCompanionSupport.loadCurrentStatus(karabinerRunning: karabinerRunning)
        let utils = KarabinerCompanionSupport.classifyKeyboardUtilities(
            runningBundleIDs: runningBundles,
            karabinerRunning: karabinerRunning,
            standaloneTailIMERunning: standaloneTailIME
        )
        let apply = { [weak self] in
            self?.karabinerStatus = status
            self?.detectedUtilities = utils
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func updateKarabinerSelection(_ mutate: (inout KarabinerCompanionSelection) -> Void) {
        var next = karabinerSelection
        mutate(&next)
        // Mutual exclusion: Caps Lock Karabiner role cannot coexist with TailIME Caps Lock Korean/English key.
        if next.capsLockRole != .standard {
            let tail = TailIMEService.shared
            if tail.settings.optionalHIDRemapEnabled && tail.settings.optionalHIDSourceUsage == HIDKeyUsage.capsLock {
                tail.updateSettings { $0.optionalHIDRemapEnabled = false }
                tail.syncWithPreferences()
            }
        }
        karabinerSelection = next
        saveKarabinerSelection()
    }

    func exportAndImportToKarabiner() {
        let isKo = L10n.shared.language == .ko
        guard karabinerSelection.hasAnySelected else {
            lastStatusNote = isKo
                ? "먼저 Karabiner에 추가할 인기 토글 규칙을 하나 이상 켜 주세요."
                : "Enable at least one popular toggle rule before importing into Karabiner."
            return
        }
        do {
            let assetURL = try KarabinerCompanionSupport.writeAssetFile(selection: karabinerSelection)
            refreshCompanionEnvironment()
            if KarabinerCompanionSupport.isKarabinerAppInstalled,
               let deepLink = KarabinerCompanionSupport.karabinerImportURL(forAssetURL: assetURL) {
                NSWorkspace.shared.open(deepLink)
                lastStatusNote = isKo
                    ? "규칙 파일(\(karabinerSelection.selectedCount)개)을 저장하고 Karabiner-Elements 가져오기 창을 열었습니다. Karabiner에서 'Import' 후 원하는 규칙을 활성화하세요."
                    : "Saved \(karabinerSelection.selectedCount) rule(s) and opened Karabiner-Elements import. Click 'Import' in Karabiner and enable the rules."
            } else {
                lastStatusNote = isKo
                    ? "규칙 파일(\(karabinerSelection.selectedCount)개)을 \(assetURL.lastPathComponent)에 저장했습니다. Karabiner-Elements 설치 후 Complex Modifications에서 불러올 수 있습니다."
                    : "Saved \(karabinerSelection.selectedCount) rule(s) to \(assetURL.lastPathComponent). Install Karabiner-Elements to enable them."
            }
        } catch {
            lastStatusNote = isKo
                ? "Karabiner 규칙 파일 생성 실패: \(error.localizedDescription)"
                : "Failed to write Karabiner rule file: \(error.localizedDescription)"
        }
    }

    func exportKarabinerAsset(to url: URL) {
        let isKo = L10n.shared.language == .ko
        do {
            let saved = try KarabinerCompanionSupport.writeAssetFile(selection: karabinerSelection, toPath: url.path)
            lastStatusNote = isKo
                ? "Karabiner 규칙 JSON을 저장했습니다: \(saved.lastPathComponent)"
                : "Exported Karabiner rules JSON: \(saved.lastPathComponent)"
        } catch {
            lastStatusNote = isKo
                ? "JSON 저장 실패: \(error.localizedDescription)"
                : "Failed to export JSON: \(error.localizedDescription)"
        }
    }

    // MARK: - 1-Click Korean/English Trigger Presets (Works WITH or WITHOUT Karabiner)

    func applyKoreanEnglishPreset(_ preset: KoreanEnglishQuickPreset) {
        let isKo = L10n.shared.language == .ko
        let tail = TailIMEService.shared
        let karabinerRunning = HIDRemapper.isKarabinerRunning()

        // Explicitly install & enable TailIME through FeatureRuntime when user clicks a preset.
        FeatureRuntime.shared.setAvailable([.tailIME], true)
        defaults.set(true, forKey: DefaultsKey.tailIMEEnabled)

        if preset == .capsLock && karabinerSelection.capsLockRole != .standard {
            karabinerSelection.capsLockRole = .standard
            saveKarabinerSelection()
        }

        switch preset {
        case .rightCommand:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = true
                s.optionalHIDSourceUsage = HIDKeyUsage.rightCommand
                s.optionalHIDTargetKeyCode = VirtualKeyCode.f18
            }
            if karabinerRunning && !karabinerSelection.rightCommandToF18 {
                karabinerSelection.rightCommandToF18 = true
                saveKarabinerSelection()
            }
            lastStatusNote = karabinerRunning
                ? (isKo
                    ? "Karabiner 실행 중: 오른쪽 ⌘ 단독 탭 + F18 모두 자동 인식됩니다. (아래에서 Karabiner 규칙을 불러오면 하드웨어 레벨로 연동됩니다.)"
                    : "Karabiner is running: Right ⌘ tap fallback and F18 are both active automatically (or import the Karabiner rule below).")
                : (isKo
                    ? "Karabiner 없이 오른쪽 Command → 한영 전환을 적용했습니다 (잠자기·외장 키보드 재연결 시 자동 유지)."
                    : "Applied Right Command -> Korean/English without Karabiner (auto-restores across sleep & keyboard reconnects).")

        case .capsLock:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = true
                s.optionalHIDSourceUsage = HIDKeyUsage.capsLock
                s.optionalHIDTargetKeyCode = VirtualKeyCode.f18
            }
            refreshCompanionEnvironment()
            let activeKarabinerCaps = karabinerStatus.hasAnyCapsLockRemap
                || karabinerStatus.appliedRuleIDs.contains(.capsLockToEscape)
                || karabinerStatus.appliedRuleIDs.contains(.capsLockToLeftControl)
            if karabinerRunning && activeKarabinerCaps {
                lastStatusNote = isKo
                    ? "주의: Karabiner-Elements에 이미 Caps Lock → Esc/Control 규칙이 활성화되어 있습니다. Caps Lock 한영키를 쓰려면 Karabiner에서 해당 규칙을 먼저 꺼 주세요."
                    : "Warning: Karabiner-Elements currently maps Caps Lock to Escape/Control. Disable that rule in Karabiner first."
            } else {
                lastStatusNote = karabinerRunning
                    ? (isKo ? "Karabiner 실행 중: TailIME을 F18 수신으로 설정했습니다 (Karabiner에서 Caps Lock → F18 설정 필요)." : "Karabiner running: TailIME set to F18 (map Caps Lock -> F18 in Karabiner).")
                    : (isKo ? "Karabiner 없이 Caps Lock → 한영 전환을 적용했습니다." : "Applied Caps Lock -> Korean/English without Karabiner.")
            }

        case .rightOption:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = true
                s.optionalHIDSourceUsage = HIDKeyUsage.rightOption
                s.optionalHIDTargetKeyCode = VirtualKeyCode.f18
            }
            lastStatusNote = karabinerRunning
                ? (isKo ? "Karabiner 실행 중: 오른쪽 Option 단독 탭 + F18/F19 모두 자동 인식됩니다." : "Karabiner running: Right Option tap fallback and F18/F19 are active automatically.")
                : (isKo ? "Karabiner 없이 오른쪽 Option → 한영 전환을 적용했습니다." : "Applied Right Option -> Korean/English without Karabiner.")

        case .shiftSpace:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.space, modifiers: [.shift], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = false
            }
            lastStatusNote = isKo ? "Shift + Space 한영 전환 설정이 적용되었습니다 (Karabiner 유무와 무관하게 즉시 동작)." : "Applied Shift + Space Korean/English switching."

        case .controlSpace:
            tail.updateSettings { s in
                s.userTriggers = [TriggerSpec(keyCode: VirtualKeyCode.space, modifiers: [.control], kind: .ownedKey, origin: .userPreset)]
                s.optionalHIDRemapEnabled = false
            }
            lastStatusNote = isKo ? "Control + Space 한영 전환 설정이 적용되었습니다 (Karabiner 유무와 무관하게 즉시 동작)." : "Applied Control + Space Korean/English switching."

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
        FeatureRuntime.shared.sync([.tailIME])
        tail.syncWithPreferences()
        refreshCompanionEnvironment()
    }

    // MARK: - Karabiner Read-Only Shortcut Import Application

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
        let hasRightCmdToF18 = importedHID.contains {
            $0.device == nil && $0.from == .rightCommand && ($0.to == .f18 || $0.to == .f19)
        }
        saveShortcutRules()
        defaults.set(true, forKey: DefaultsKey.keyboardMapperEnabled)
        if enableHomeEnd {
            defaults.set(true, forKey: DefaultsKey.keyboardMapperHomeEndEnabled)
        }
        if hasRightCmdToF18 {
            // Ensure TailIME listens for F18 when importing a Karabiner setup that sends F18 for Korean/English.
            let tail = TailIMEService.shared
            FeatureRuntime.shared.setAvailable([.tailIME], true)
            defaults.set(true, forKey: DefaultsKey.tailIMEEnabled)
            if !tail.settings.userTriggers.contains(where: { $0.keyCode == VirtualKeyCode.f18 }) {
                tail.updateSettings { s in
                    s.userTriggers.append(TriggerSpec(keyCode: VirtualKeyCode.f18, modifiers: [], kind: .ownedKey, origin: .karabiner))
                }
            }
            FeatureRuntime.shared.sync([.tailIME])
            tail.syncWithPreferences()
        }
        syncWithPreferences()
        lastStatusNote = L10n.shared.language == .ko
            ? "단축키 \(addedShortcuts)개를 가져왔습니다 (저수준 키 변경은 Karabiner-Elements가 담당합니다)."
            : "Imported \(addedShortcuts) shortcut(s) (low-level key remaps stay managed by Karabiner-Elements)."
    }

    // MARK: - Carbon RegisterEventHotKey (Primary Engine for Exact Modifier Shortcuts)

    private func syncCarbonHotKeys(rules: [KeyboardShortcutRule]) -> Set<UUID> {
        unregisterAllCarbonHotKeys()
        var claimedIDs = Set<UUID>()
        guard !rules.isEmpty else {
            carbonRegisteredCount = 0
            return claimedIDs
        }

        if carbonEventHandler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData -> OSStatus in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                if let event {
                    GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                      EventParamType(typeEventHotKeyID), nil,
                                      MemoryLayout<EventHotKeyID>.size, nil, &hkID)
                }
                guard hkID.signature == KeyboardMapperService.carbonHotKeySignature else {
                    return OSStatus(eventNotHandledErr)
                }
                let svc = Unmanaged<KeyboardMapperService>.fromOpaque(userData).takeUnretainedValue()
                guard let entry = svc.carbonActionsByID[hkID.id] else {
                    return OSStatus(eventNotHandledErr)
                }
                DispatchQueue.main.async {
                    if !ShortcutCapture.isCapturing {
                        svc.dispatchMatchedAction(entry.action, ruleID: entry.ruleID, source: "Carbon")
                    }
                }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &carbonEventHandler)
        }

        // Register base combos of ALL modifier-bearing non-.sendShortcut rules via Carbon
        // (deduplicated so exact rules beat optional-any rules on the same base combo).
        // When .cghidEventTap is running, tap intercepts BEFORE Carbon; under Secure Input or
        // when tap is paused, Carbon seamlessly fires the base combo across ALL keyboards!
        let carbonRules = KeyboardMapperSupport.carbonBaseFallbackRules(from: rules)
        var failedIDs = Set<UUID>()
        var nextID: UInt32 = 1
        for rule in carbonRules {
            guard let sc = rule.shortcut else { continue }
            let id = nextID
            nextID &+= 1
            let hkID = EventHotKeyID(signature: Self.carbonHotKeySignature, id: id)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(sc.carbonKeyCode, sc.carbonModifiers, hkID, GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref {
                carbonHotKeyRefs[id] = ref
                carbonActionsByID[id] = (ruleID: rule.id, action: rule.action)
                claimedIDs.insert(rule.id)
            } else {
                failedIDs.insert(rule.id)
            }
        }
        carbonRegisteredCount = claimedIDs.count
        carbonFailedRuleIDs = failedIDs
        return claimedIDs
    }

    private func dispatchMatchedAction(_ action: MacSuiteInputAction, ruleID: UUID, source: String) {
        let now = ProcessInfo.processInfo.systemUptime
        // Deduplicate ONLY cross-path double firing (e.g., CGEventTap + Carbon firing for the exact
        // same physical shortcut press). Rapid deliberate repeats on the same path or distinct rules always execute.
        if lastDispatchedRuleID == ruleID,
           lastDispatchedAction == action,
           lastDispatchedSource != source,
           (now - lastDispatchedUptime) < 0.08 {
            return
        }
        lastDispatchedRuleID = ruleID
        lastDispatchedAction = action
        lastDispatchedSource = source
        lastDispatchedUptime = now
        if isDiagnosticTesting {
            lastDiagnosticEvent = "[\(source)] ✓ \(action.displayLabel(language: L10n.shared.language))"
        }
        MacSuiteInputActionExecutor.execute(action)
    }

    private func unregisterAllCarbonHotKeys() {
        for ref in carbonHotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        carbonHotKeyRefs.removeAll()
        carbonActionsByID.removeAll()
        carbonRegisteredCount = 0
        carbonFailedRuleIDs = []
    }

    // MARK: - Dedicated Background CGEventTap Thread

    private func startTapThreadIfNeeded() {
        tapLifecycleLock.lock()
        tapShouldRun = true
        if tapThread != nil {
            if let port = tapPort, !CGEvent.tapIsEnabled(tap: port) {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            tapLifecycleLock.unlock()
            return
        }
        let thread = Thread { [weak self] in
            self?.runTapLoop()
        }
        thread.name = "MacSuite KeyboardMapper Tap"
        thread.qualityOfService = .userInteractive
        tapThread = thread
        tapLifecycleLock.unlock()
        thread.start()
    }

    private func stopTapThread() {
        tapLifecycleLock.lock()
        tapShouldRun = false
        let rl = tapRunLoop
        let port = tapPort
        tapLifecycleLock.unlock()

        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let rl {
            CFRunLoopStop(rl)
        }
        DispatchQueue.main.async {
            self.isTapRunning = false
            self.tapIsHIDLevel = false
        }
    }

    private func runTapLoop() {
        guard let rl = CFRunLoopGetCurrent() else { return }
        tapLifecycleLock.lock()
        guard tapShouldRun else {
            tapThread = nil
            tapLifecycleLock.unlock()
            return
        }
        tapRunLoop = rl
        tapLifecycleLock.unlock()

        guard AXIsProcessTrusted() else {
            cleanupTapThreadState(didRunLoop: false)
            return
        }

        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
            | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
        let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let svc = Unmanaged<KeyboardMapperService>.fromOpaque(userInfo).takeUnretainedValue()
            return svc.handleEventOnTapThread(type: type, event: event)
        }
        let userPtr = Unmanaged.passUnretained(self).toOpaque()
        var usedHIDTap = true
        let createdTap: CFMachPort?
        if let hidTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: userPtr
        ) {
            createdTap = hidTap
            usedHIDTap = true
        } else {
            usedHIDTap = false
            createdTap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: tapCallback,
                userInfo: userPtr
            )
        }
        guard let newTap = createdTap else {
            cleanupTapThreadState(didRunLoop: false)
            return
        }

        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        tapLifecycleLock.lock()
        if !tapShouldRun {
            tapLifecycleLock.unlock()
            CFMachPortInvalidate(newTap)
            cleanupTapThreadState(didRunLoop: false)
            return
        }
        tapPort = newTap
        tapLifecycleLock.unlock()

        stateLock.lock()
        snapshot.tapIsHID = usedHIDTap
        stateLock.unlock()

        CFRunLoopAddSource(rl, src, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        DispatchQueue.main.async {
            self.isTapRunning = true
            self.tapIsHIDLevel = usedHIDTap
        }

        CFRunLoopRun()

        CGEvent.tapEnable(tap: newTap, enable: false)
        if let src {
            CFRunLoopRemoveSource(rl, src, .commonModes)
        }
        CFMachPortInvalidate(newTap)
        consumedKeyCodes.removeAll()
        activeInPlaceEdits.removeAll()
        VirtualKeyCode.setRemoteFnOrGlobeHeld(false)
        cleanupTapThreadState(didRunLoop: true)
    }

    private func cleanupTapThreadState(didRunLoop: Bool) {
        tapLifecycleLock.lock()
        tapPort = nil
        tapRunLoop = nil
        tapThread = nil
        tapLifecycleLock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isTapRunning = false
            guard didRunLoop else { return }
            // Re-check live `tapShouldRun` on main under lock so disabling the feature cannot be undone.
            self.tapLifecycleLock.lock()
            let stillWanted = self.tapShouldRun && self.tapThread == nil
            self.tapLifecycleLock.unlock()
            if stillWanted {
                self.startTapThreadIfNeeded()
            }
        }
    }

    private func handleEventOnTapThread(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            consumedKeyCodes.removeAll()
            activeInPlaceEdits.removeAll()
            VirtualKeyCode.setRemoteFnOrGlobeHeld(false)
            tapLifecycleLock.lock()
            let port = tapPort
            let shouldRun = tapShouldRun
            tapLifecycleLock.unlock()
            if shouldRun, let port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if ShortcutCapture.isCapturing { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        // Track explicit Fn/Globe modifier transitions even when TailIME is disabled, and guard
        // against phantom macOS 26 `SecondaryFn` (`0x800000`) latches on regular typing keys.
        if type == .flagsChanged {
            if keyCode == VirtualKeyCode.functionKey || keyCode == VirtualKeyCode.globe {
                VirtualKeyCode.setRemoteFnOrGlobeHeld(event.flags.contains(.maskSecondaryFn))
            }
            return Unmanaged.passUnretained(event)
        }
        if (type == .keyDown || type == .keyUp),
           event.flags.contains(.maskSecondaryFn),
           VirtualKeyCode.isRegularTypingKey(keyCode),
           !VirtualKeyCode.isAnyFnOrGlobeHeld() {
            event.flags.remove(.maskSecondaryFn)
            _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(
                preserving: event.flags,
                isModifierTransition: false,
                syntheticMarker: Self.syntheticEventMarker
            )
        }

        if type == .keyUp {
            if consumedKeyCodes.remove(keyCode) != nil {
                return nil
            }
            if let edit = activeInPlaceEdits.removeValue(forKey: keyCode) {
                event.setIntegerValueField(.keyboardEventKeycode, value: edit.keyCode)
                event.flags = edit.flags
                return Unmanaged.passUnretained(event)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        // Swallow auto-repeat keyDowns for any launcher shortcut whose initial press was consumed.
        if isRepeat && consumedKeyCodes.contains(keyCode) {
            return nil
        }

        // Snapshot immutable state under lock (fast, zero I/O, zero allocations).
        stateLock.lock()
        let snap = snapshot
        stateLock.unlock()

        let rawFlags = event.flags
        let modifiers = GlobalShortcutModifiers(cgFlags: rawFlags)

        // 1. Custom shortcut rules (ignore key auto-repeat for launchers/actions)
        if !isRepeat,
           let matched = KeyboardMapperSupport.matchCompiledRule(
               keyCode: keyCode,
               modifiers: modifiers,
               rules: snap.tapRules
           ) {
            // On .cgSessionEventTap fallback, WindowServer already dispatches exact Carbon combos before session tap,
            // so pass exact Carbon-owned base combos through untouched to prevent double firing.
            // On .cghidEventTap (primary), we run BEFORE WindowServer/Carbon, so consuming here guarantees
            // exact once-only execution across ALL keyboards (while Carbon covers Secure Input automatically).
            if !snap.tapIsHID && matched.handledByCarbon && modifiers == matched.modifiers {
                return Unmanaged.passUnretained(event)
            }
            consumedKeyCodes.insert(keyCode)
            let action = matched.action
            let ruleID = matched.id
            let sourceLabel = snap.tapIsHID ? "HID Tap" : "Session Tap"
            DispatchQueue.main.async {
                self.dispatchMatchedAction(action, ruleID: ruleID, source: sourceLabel)
            }
            return nil
        }

        if !isRepeat && snap.diagnosticTesting {
            let fnHeld = rawFlags.contains(.maskSecondaryFn)
            let caps = modifiers.keyCaps.joined() + (fnHeld ? "🌐" : "")
            let keyLabel = GlobalShortcut(keyCode: keyCode, modifiers: modifiers).displayString
            let tapName = snap.tapIsHID ? "HID Tap" : "Session Tap"
            DispatchQueue.main.async {
                self.lastDiagnosticEvent = "[\(tapName)] keyCode=\(keyCode) (\(keyLabel)\(caps.isEmpty ? "" : " · \(caps)"))"
            }
        }

        // 2. In-place key edits (Home/End, Korean ₩ -> backtick, Shift+Backspace -> Forward Delete)
        // Editing the event in place preserves native macOS key auto-repeat and avoids double-typing.
        if let edit = KeyboardMapperSupport.translateInPlaceKeyEdit(
            keyCode: keyCode,
            rawFlags: rawFlags,
            homeEndEnabled: snap.homeEndEnabled,
            koreanWonToBacktickEnabled: snap.koreanWonToBacktickEnabled,
            isKoreanInputSource: snap.isKoreanInputSource,
            shiftBackspaceForwardDeleteEnabled: snap.shiftBackspaceForwardDeleteEnabled,
            frontmostBundleID: snap.frontmostBundleID
        ) {
            activeInPlaceEdits[keyCode] = edit
            event.setIntegerValueField(.keyboardEventKeycode, value: edit.keyCode)
            event.flags = edit.flags
            return Unmanaged.passUnretained(event)
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Observers & Watchdog

    private func installObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.setCachedFrontmostBundleID(app?.bundleIdentifier)
            }
        )
        for wakeName in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(
                wsCenter.addObserver(forName: wakeName, object: nil, queue: .main) { [weak self] _ in
                    self?.syncWithPreferences()
                }
            )
        }
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshCachedKoreanInputSource()
        }
    }

    private func refreshCachedFrontmostApp() {
        setCachedFrontmostBundleID(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    private func setCachedFrontmostBundleID(_ bundleID: String?) {
        stateLock.lock()
        snapshot.frontmostBundleID = bundleID
        stateLock.unlock()
    }

    private func refreshCachedKoreanInputSource() {
        let isKorean: Bool = {
            guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
                  let rawPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else {
                return false
            }
            let id = Unmanaged<CFString>.fromOpaque(rawPtr).takeUnretainedValue() as String
            let lower = id.lowercased()
            return lower.contains("korean") || lower.contains("hangul") || lower.contains("2set") || lower.contains("3set")
        }()
        stateLock.lock()
        snapshot.isKoreanInputSource = isKorean
        stateLock.unlock()
    }

    private func startWatchdogIfNeeded() {
        guard watchdogTimer == nil else { return }
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tapLifecycleLock.lock()
            let shouldRun = self.tapShouldRun
            let port = self.tapPort
            let hasThread = self.tapThread != nil
            self.tapLifecycleLock.unlock()
            guard shouldRun else { return }
            if let port {
                if !CGEvent.tapIsEnabled(tap: port) {
                    CGEvent.tapEnable(tap: port, enable: true)
                }
            } else if !hasThread && AXIsProcessTrusted() {
                self.startTapThreadIfNeeded()
            }
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    private func stopWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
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
        if let data = defaults.data(forKey: DefaultsKey.karabinerCompanionSelection),
           let decoded = try? JSONDecoder().decode(KarabinerCompanionSelection.self, from: data) {
            karabinerSelection = decoded
        } else {
            karabinerSelection = KarabinerCompanionSelection()
        }
    }

    private func saveKarabinerSelection() {
        if let data = try? JSONEncoder().encode(karabinerSelection) {
            defaults.set(data, forKey: DefaultsKey.karabinerCompanionSelection)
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
