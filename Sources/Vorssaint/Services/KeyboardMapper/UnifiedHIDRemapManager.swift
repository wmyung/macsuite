// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
import HIDEventSystem
import IOKit
import IOKit.hid

/// Multi-mapping pipe-based crash/kill cleanup guard.
/// If MacSuite exits unexpectedly (`SIGKILL` / crash) while the app binary still exists,
/// execs `MacSuite --unified-hid-cleanup` for per-device IOKit undo restoration.
/// Only if the bundle was deleted while running does it fall back to `hidutil --matching keyboard --set`.
private final class UnifiedHIDCrashGuard {
    private let process: Process
    private let input: FileHandle
    private let finished: DispatchSemaphore
    private var stopped = false

    init?(fallbackJSON: String) {
        guard let executable = Bundle.main.executableURL?.path else { return nil }
        let script = """
        IFS= read -r status
        if [ "$status" = "clean" ]; then exit 0; fi
        if [ -x "$1" ]; then
            exec "$1" "$2"
        fi
        /usr/bin/hidutil property --matching keyboard --set "$3" >/dev/null 2>&1 || true
        """
        let proc = Process()
        let pipe = Pipe()
        let sem = DispatchSemaphore(value: 0)
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script, "sh", executable, UnifiedHIDRemapManager.cleanupArgument, fallbackJSON]
        proc.standardInput = pipe
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch {
            try? pipe.fileHandleForWriting.close()
            return nil
        }
        self.process = proc
        self.input = pipe.fileHandleForWriting
        self.finished = sem
    }

    deinit {
        if !stopped { stop(alreadyRestored: false) }
    }

    func stop(alreadyRestored: Bool) {
        guard !stopped else { return }
        stopped = true
        if alreadyRestored {
            try? input.write(contentsOf: Data("clean\n".utf8))
        }
        try? input.close()
        let timeout: TimeInterval = alreadyRestored ? 0.5 : 3.0
        if finished.wait(timeout: .now() + timeout) != .success {
            process.terminate()
        }
    }
}

/// Coordinates per-keyboard and global `IOHIDServiceClient` key remappings across MacSuite
/// (Custom Key Mapper + TailIME + SuperKey), handling hotplug, sleep/wake re-apply,
/// Karabiner conflict avoidance, and clean crash/uninstall restoration.
final class UnifiedHIDRemapManager: ObservableObject {
    static let shared = UnifiedHIDRemapManager()
    static let cleanupArgument = "--unified-hid-cleanup"

    private static let undoRecordsKey = "MacSuite.UnifiedHIDUndo.v1"
    private static let bootSessionKey = "MacSuite.UnifiedHIDBootSession.v1"

    @Published private(set) var connectedKeyboards: [KeyboardDeviceDescriptor] = []
    @Published private(set) var appliedKeyboardCount = 0
    @Published private(set) var skippedBecauseKarabiner = false
    @Published private(set) var statusMessage = ""
    @Published private(set) var conflicts: [String] = []

    private let defaults = UserDefaults.standard
    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.unified-hid", qos: .userInitiated)
    private var wakeObserver: NSObjectProtocol?
    private var hidManager: IOHIDManager?
    private var hotplugDebounceWork: DispatchWorkItem?
    private var crashGuard: UnifiedHIDCrashGuard?
    private var activeRules: [HIDKeyRemapRule] = []
    private var activeEnabled = false

    private init() {
        clearStaleUndoIfRebooted()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.activeEnabled else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.reconcile(enabled: self.activeEnabled, rules: self.activeRules)
            }
        }
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        stopHotplugMonitor()
        crashGuard?.stop(alreadyRestored: false)
    }

    static func recoverPendingAtLaunch() {
        let mgr = shared
        guard !mgr.loadUndoRecords().isEmpty else { return }
        mgr.restoreAllSync()
    }

    static func runCleanupIfRequestedAndExit() {
        guard CommandLine.arguments.contains(cleanupArgument) else { return }
        let ok = shared.restoreAllSync()
        exit(ok ? EXIT_SUCCESS : EXIT_FAILURE)
    }

    func refreshConnectedKeyboards() {
        workQueue.async { [weak self] in
            let found = Self.enumeratePhysicalKeyboards().map(\.descriptor)
            var seen = Set<String>()
            let unique = found.filter { seen.insert($0.id).inserted }
            DispatchQueue.main.async {
                self?.connectedKeyboards = unique
            }
        }
    }

    func reconcile(enabled: Bool, rules: [HIDKeyRemapRule]) {
        activeEnabled = enabled
        activeRules = rules

        if enabled && !rules.filter(\.enabled).isEmpty {
            startHotplugMonitorIfNeeded()
        } else {
            stopHotplugMonitor()
        }

        workQueue.async { [weak self] in
            self?.reconcileOnQueue(enabled: enabled, rules: rules)
        }
    }

    /// Reverts ONLY `sourceUsage` on every physical keyboard if currently owned by
    /// `UnifiedHIDRemapManager`. Must be called while the caller already holds `HIDCleanupFileLock`
    /// so ownership handoff to TailIME/SuperKey is strictly atomic with zero cross-thread deadlock.
    func releaseSourceWhileHoldingLock(_ sourceUsage: UInt64) {
        var records = loadUndoRecords()
        guard !records.isEmpty else { return }
        let keyboards = Self.enumeratePhysicalKeyboards()
        var changed = false
        for kb in keyboards {
            guard var record = records[kb.registryID] else { continue }
            let matching = record.entries.filter { $0.src == sourceUsage }
            guard !matching.isEmpty else { continue }
            let currentRaw = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
            let currentPairs: [(src: UInt64, dst: UInt64)] = currentRaw.compactMap { entry in
                guard let s = entry[UnifiedHIDRemapSupport.srcKey]?.uint64Value,
                      let d = entry[UnifiedHIDRemapSupport.dstKey]?.uint64Value else { return nil }
                return (s, d)
            }
            let restored = UnifiedHIDRemapSupport.restore(current: currentPairs, undoEntries: matching)
            let serialized: [[String: NSNumber]] = restored.map {
                [
                    UnifiedHIDRemapSupport.srcKey: NSNumber(value: $0.src),
                    UnifiedHIDRemapSupport.dstKey: NSNumber(value: $0.dst),
                ]
            }
            if IOHIDServiceClientSetProperty(kb.service, "UserKeyMapping" as CFString, serialized as CFArray) {
                record.entries.removeAll(where: { $0.src == sourceUsage })
                if record.entries.isEmpty {
                    records.removeValue(forKey: kb.registryID)
                } else {
                    records[kb.registryID] = record
                }
                changed = true
            }
        }
        if changed {
            saveUndoRecords(records)
        }
    }

    /// Synchronous restoration called on `applicationWillTerminate`, bundle deletion, and uninstall.
    @discardableResult
    func restoreAllSync() -> Bool {
        activeEnabled = false
        stopHotplugMonitor()
        var result = true
        workQueue.sync {
            result = self.restoreAllOnQueue()
        }
        return result
    }

    // MARK: - Queue Implementation

    private struct PhysicalKeyboardService {
        let service: IOHIDServiceClient
        let registryID: String
        let descriptor: KeyboardDeviceDescriptor
    }

    private static func enumeratePhysicalKeyboards() -> [PhysicalKeyboardService] {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        return withExtendedLifetime(client) {
            guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
                return []
            }
            var result: [PhysicalKeyboardService] = []
            for service in services {
                guard IOHIDServiceClientConformsTo(service, 1, 6) != 0 else { continue }
                let product = (IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String) ?? ""
                if product.localizedCaseInsensitiveContains("Karabiner")
                    || product.localizedCaseInsensitiveContains("VirtualHID") {
                    continue
                }
                let vendorID = (IOHIDServiceClientCopyProperty(service, "VendorID" as CFString) as? NSNumber)?.intValue
                let productID = (IOHIDServiceClientCopyProperty(service, "ProductID" as CFString) as? NSNumber)?.intValue
                let builtIn = (IOHIDServiceClientCopyProperty(service, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
                let transport = (IOHIDServiceClientCopyProperty(service, "Transport" as CFString) as? String) ?? ""
                let isBuiltIn = builtIn || transport.caseInsensitiveCompare("SPI") == .orderedSame
                    || product.localizedCaseInsensitiveContains("Apple Internal")
                let displayName = product.isEmpty
                    ? (isBuiltIn ? "Built-in Keyboard" : "External Keyboard")
                    : product
                let regID = String(describing: IOHIDServiceClientGetRegistryID(service))
                result.append(PhysicalKeyboardService(
                    service: service,
                    registryID: regID,
                    descriptor: KeyboardDeviceDescriptor(
                        vendorID: vendorID,
                        productID: productID,
                        isBuiltIn: isBuiltIn,
                        productName: displayName
                    )
                ))
            }
            return result
        }
    }

    private func reconcileOnQueue(enabled: Bool, rules: [HIDKeyRemapRule]) {
        let stopAction = HIDCleanupFileLock.withExclusiveLock {
            self.reconcileLocked(enabled: enabled, rules: rules)
        }
        if let stopAction {
            stopAction.guardHandle.stop(alreadyRestored: stopAction.alreadyRestored)
        }
    }

    private func reconcileLocked(enabled: Bool, rules: [HIDKeyRemapRule]) -> (guardHandle: UnifiedHIDCrashGuard, alreadyRestored: Bool)? {
        let isKo = L10n.shared.language == .ko
        let keyboards = Self.enumeratePhysicalKeyboards()
        var seenIDs = Set<String>()
        let uniqueDescriptors = keyboards.map(\.descriptor).filter { seenIDs.insert($0.id).inserted }

        let activeList = rules.filter(\.enabled)
        guard enabled, !activeList.isEmpty else {
            let result = restoreAllLocked()
            DispatchQueue.main.async {
                self.connectedKeyboards = uniqueDescriptors
                self.appliedKeyboardCount = 0
                self.skippedBecauseKarabiner = false
                self.conflicts = []
                self.statusMessage = isKo ? "키보드 리매핑 비활성화됨" : "Keyboard remapping disabled"
            }
            return result.guardToStop.map { ($0, result.allCleared) }
        }

        if HIDRemapper.isKarabinerRunning() {
            let result = restoreAllLocked()
            DispatchQueue.main.async {
                self.connectedKeyboards = uniqueDescriptors
                self.appliedKeyboardCount = 0
                self.skippedBecauseKarabiner = true
                self.conflicts = []
                self.statusMessage = isKo
                    ? "Karabiner-Elements 실행 중: 충돌 방지를 위해 내장 키보드 리매핑을 자동 일시 중지했습니다."
                    : "Karabiner-Elements is running: built-in keyboard remapping is paused to avoid conflicts."
            }
            return result.guardToStop.map { ($0, result.allCleared) }
        }

        // Detect keys currently managed by SuperKey or TailIME HID remapping so we never clobber them.
        var externallyOwnedSources: [UInt64: String] = [:]
        if AppFeature.superKey.isAvailable && defaults.bool(forKey: DefaultsKey.superKeyEnabled) {
            let skSource = SuperKeySource.sanitized(defaults.string(forKey: DefaultsKey.superKeySource))
            externallyOwnedSources[skSource.usage] = "SuperKey"
        }
        if AppFeature.tailIME.isAvailable,
           let undoDict = defaults.dictionary(forKey: "TailIME.HIDUndoRecords.v1") as? [String: [String: String]] {
            for record in undoDict.values {
                if let srcStr = record["src"], let src = UInt64(srcStr) {
                    externallyOwnedSources[src] = "TailIME"
                }
            }
        }

        var undoRecords = loadUndoRecords()
        var appliedCount = 0
        var allConflicts: [String] = []
        var firstBaseline: [(src: UInt64, dst: UInt64)] = []

        for kb in keyboards {
            let reconciled = UnifiedHIDRemapSupport.effectiveTable(for: kb.descriptor, rules: activeList)
            allConflicts.append(contentsOf: reconciled.conflicts)
            var safeDesired = reconciled.desiredMappings
            for (ownedSrc, ownerName) in externallyOwnedSources where safeDesired[ownedSrc] != nil {
                safeDesired.removeValue(forKey: ownedSrc)
                let keyLabel = HIDRemapKey.fromUsage(ownedSrc)?.displayName(korean: isKo)
                    ?? "0x\(String(ownedSrc, radix: 16))"
                let notice = isKo
                    ? "\(keyLabel) 키는 현재 \(ownerName)에서 사용 중이어서 충돌 방지를 위해 건너뛰었습니다."
                    : "\(keyLabel) is currently managed by \(ownerName); skipped to prevent conflicts."
                if !allConflicts.contains(notice) {
                    allConflicts.append(notice)
                }
            }

            let currentRaw = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
            let currentPairs: [(src: UInt64, dst: UInt64)] = currentRaw.compactMap { entry in
                guard let s = entry[UnifiedHIDRemapSupport.srcKey]?.uint64Value,
                      let d = entry[UnifiedHIDRemapSupport.dstKey]?.uint64Value else { return nil }
                return (s, d)
            }

            let prevEntries = undoRecords[kb.registryID]?.entries ?? []
            if firstBaseline.isEmpty {
                firstBaseline = UnifiedHIDRemapSupport.restore(current: currentPairs, undoEntries: prevEntries)
            }

            let delta = UnifiedHIDRemapSupport.applyDelta(
                current: currentPairs,
                previousUndo: prevEntries,
                desired: safeDesired
            )

            // Transactional undo persistence: write union of previous + new undo entries BEFORE touching hardware
            // so a crash or SetProperty failure mid-transition never loses the ability to revert previous mappings.
            var transactionalEntries = prevEntries
            for entry in delta.newUndo where !transactionalEntries.contains(entry) {
                transactionalEntries.append(entry)
            }
            if !transactionalEntries.isEmpty {
                undoRecords[kb.registryID] = HIDDeviceUndoRecord(
                    registryID: kb.registryID,
                    productName: kb.descriptor.productName,
                    device: kb.descriptor,
                    entries: transactionalEntries
                )
                saveUndoRecords(undoRecords)
            }

            let serialized: [[String: NSNumber]] = delta.updated.map {
                [
                    UnifiedHIDRemapSupport.srcKey: NSNumber(value: $0.src),
                    UnifiedHIDRemapSupport.dstKey: NSNumber(value: $0.dst),
                ]
            }
            let wrote = IOHIDServiceClientSetProperty(kb.service, "UserKeyMapping" as CFString, serialized as CFArray)
            let readbackObj = IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString)
            let readbackValid: Bool
            let readbackPairs: [(src: UInt64, dst: UInt64)]
            if let arr = readbackObj as? [[String: NSNumber]] {
                readbackValid = true
                readbackPairs = arr.compactMap { entry in
                    guard let s = entry[UnifiedHIDRemapSupport.srcKey]?.uint64Value,
                          let d = entry[UnifiedHIDRemapSupport.dstKey]?.uint64Value else { return nil }
                    return (s, d)
                }
            } else if readbackObj == nil {
                readbackValid = delta.updated.isEmpty
                readbackPairs = []
            } else {
                readbackValid = false
                readbackPairs = []
            }
            let allUpdatedPresent = delta.updated.allSatisfy { pair in
                readbackPairs.contains(where: { $0.src == pair.src && $0.dst == pair.dst })
            }
            let removedOldGone = prevEntries.allSatisfy { prev in
                delta.updated.contains(where: { $0.src == prev.src && $0.dst == prev.dst })
                    || !readbackPairs.contains(where: { $0.src == prev.src && $0.dst == prev.dst })
            }
            let confirmed = wrote && readbackValid && allUpdatedPresent && removedOldGone

            if confirmed {
                if delta.newUndo.isEmpty {
                    undoRecords.removeValue(forKey: kb.registryID)
                } else {
                    undoRecords[kb.registryID] = HIDDeviceUndoRecord(
                        registryID: kb.registryID,
                        productName: kb.descriptor.productName,
                        device: kb.descriptor,
                        entries: delta.newUndo
                    )
                    appliedCount += 1
                }
            } else if wrote {
                // Hardware write returned success but readback could not confirm every entry:
                // keep the full transactional union (prev + new) so neither state loses undo coverage.
                if !transactionalEntries.isEmpty {
                    undoRecords[kb.registryID] = HIDDeviceUndoRecord(
                        registryID: kb.registryID,
                        productName: kb.descriptor.productName,
                        device: kb.descriptor,
                        entries: transactionalEntries
                    )
                    appliedCount += 1
                }
            } else {
                // Hardware write itself failed; restore persisted undo back to previous confirmed entries.
                if prevEntries.isEmpty {
                    undoRecords.removeValue(forKey: kb.registryID)
                } else {
                    undoRecords[kb.registryID] = HIDDeviceUndoRecord(
                        registryID: kb.registryID,
                        productName: kb.descriptor.productName,
                        device: kb.descriptor,
                        entries: prevEntries
                    )
                }
            }
            saveUndoRecords(undoRecords)
        }

        // Start replacement crash guard BEFORE retiring the previous one.
        // If spawning the new guard fails while mappings are active, keep the existing guard alive.
        // Return any retired guard to be stopped OUTSIDE HIDCleanupFileLock so child cleanup never blocks on our lock.
        let oldGuard = crashGuard
        var stopAction: (guardHandle: UnifiedHIDCrashGuard, alreadyRestored: Bool)?
        if appliedCount > 0 {
            let fallbackJSON = UnifiedHIDRemapSupport.hidutilJSON(for: firstBaseline)
            if let newGuard = UnifiedHIDCrashGuard(fallbackJSON: fallbackJSON) {
                crashGuard = newGuard
                if let oldGuard {
                    stopAction = (oldGuard, true)
                }
            }
        } else if undoRecords.isEmpty {
            crashGuard = nil
            if let oldGuard {
                stopAction = (oldGuard, true)
            }
        }

        DispatchQueue.main.async {
            self.connectedKeyboards = uniqueDescriptors
            self.appliedKeyboardCount = appliedCount
            self.skippedBecauseKarabiner = false
            self.conflicts = allConflicts
            self.statusMessage = appliedCount > 0
                ? (isKo ? "물리 키보드 \(appliedCount)대에 적용됨" : "Applied to \(appliedCount) physical keyboard(s)")
                : (isKo ? "적용된 물리 키보드 없음" : "No matching physical keyboard")
        }
        return stopAction
    }

    @discardableResult
    private func restoreAllOnQueue() -> Bool {
        let result = HIDCleanupFileLock.withExclusiveLock {
            self.restoreAllLocked()
        }
        result.guardToStop?.stop(alreadyRestored: result.allCleared)
        return result.allCleared
    }

    private func restoreAllLocked() -> (allCleared: Bool, guardToStop: UnifiedHIDCrashGuard?) {
        var remaining = loadUndoRecords()
        var allCleared = true

        if !remaining.isEmpty {
            let keyboards = Self.enumeratePhysicalKeyboards()
            // Pass 1: exact registry ID match
            for kb in keyboards {
                guard let record = remaining[kb.registryID] else { continue }
                let currentRaw = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
                let currentPairs: [(src: UInt64, dst: UInt64)] = currentRaw.compactMap { entry in
                    guard let s = entry[UnifiedHIDRemapSupport.srcKey]?.uint64Value,
                          let d = entry[UnifiedHIDRemapSupport.dstKey]?.uint64Value else { return nil }
                    return (s, d)
                }
                let restored = UnifiedHIDRemapSupport.restore(current: currentPairs, undoEntries: record.entries)
                let serialized: [[String: NSNumber]] = restored.map {
                    [
                        UnifiedHIDRemapSupport.srcKey: NSNumber(value: $0.src),
                        UnifiedHIDRemapSupport.dstKey: NSNumber(value: $0.dst),
                    ]
                }
                if IOHIDServiceClientSetProperty(kb.service, "UserKeyMapping" as CFString, serialized as CFArray) {
                    remaining.removeValue(forKey: kb.registryID)
                } else {
                    allCleared = false
                }
            }

            // Pass 2: reconnected keyboard with a new registry ID — ONLY match keyboards that
            // share the exact recorded device identity (vendorID/productID/builtIn/productName).
            // Never apply one keyboard's undo record to a different keyboard, and preserve unconfirmed records.
            if !remaining.isEmpty {
                var matchedRecordKeys: [String] = []
                for (recKey, record) in remaining {
                    let matchingKeyboards = keyboards.filter { kb in
                        if let savedDev = record.device {
                            return savedDev.matches(
                                vendorID: kb.descriptor.vendorID,
                                productID: kb.descriptor.productID,
                                isBuiltIn: kb.descriptor.isBuiltIn,
                                productName: kb.descriptor.productName
                            )
                        }
                        return !record.productName.isEmpty
                            && record.productName.caseInsensitiveCompare(kb.descriptor.productName) == .orderedSame
                    }
                    guard !matchingKeyboards.isEmpty else {
                        allCleared = false
                        continue
                    }
                    var recordRestored = true
                    for kb in matchingKeyboards {
                        let currentRaw = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
                        let currentPairs: [(src: UInt64, dst: UInt64)] = currentRaw.compactMap { entry in
                            guard let s = entry[UnifiedHIDRemapSupport.srcKey]?.uint64Value,
                                  let d = entry[UnifiedHIDRemapSupport.dstKey]?.uint64Value else { return nil }
                            return (s, d)
                        }
                        let restored = UnifiedHIDRemapSupport.restore(current: currentPairs, undoEntries: record.entries)
                        if restored.count != currentPairs.count || !zip(restored, currentPairs).allSatisfy({ $0.0 == $0.1 }) {
                            let serialized: [[String: NSNumber]] = restored.map {
                                [
                                    UnifiedHIDRemapSupport.srcKey: NSNumber(value: $0.src),
                                    UnifiedHIDRemapSupport.dstKey: NSNumber(value: $0.dst),
                                ]
                            }
                            if !IOHIDServiceClientSetProperty(kb.service, "UserKeyMapping" as CFString, serialized as CFArray) {
                                recordRestored = false
                                allCleared = false
                            }
                        }
                    }
                    if recordRestored {
                        matchedRecordKeys.append(recKey)
                    }
                }
                for key in matchedRecordKeys {
                    remaining.removeValue(forKey: key)
                }
            }
            if !remaining.isEmpty {
                allCleared = false
            }
            saveUndoRecords(remaining)
        }

        let guardHandle = crashGuard
        crashGuard = nil
        return (allCleared, guardHandle)
    }

    // MARK: - Hotplug Monitor (IOHIDManager)

    private func startHotplugMonitorIfNeeded() {
        guard hidManager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            let mgr = Unmanaged<UnifiedHIDRemapManager>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                mgr.hotplugDebounceWork?.cancel()
                let work = DispatchWorkItem { [weak mgr] in
                    guard let mgr else { return }
                    mgr.refreshConnectedKeyboards()
                    if mgr.activeEnabled {
                        mgr.reconcile(enabled: mgr.activeEnabled, rules: mgr.activeRules)
                    }
                }
                mgr.hotplugDebounceWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        hidManager = manager
    }

    private func stopHotplugMonitor() {
        hotplugDebounceWork?.cancel()
        hotplugDebounceWork = nil
        guard let manager = hidManager else { return }
        hidManager = nil
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    // MARK: - Undo Persistence

    private func loadUndoRecords() -> [String: HIDDeviceUndoRecord] {
        guard let data = defaults.data(forKey: Self.undoRecordsKey),
              let decoded = try? JSONDecoder().decode([String: HIDDeviceUndoRecord].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveUndoRecords(_ records: [String: HIDDeviceUndoRecord]) {
        if records.isEmpty {
            defaults.removeObject(forKey: Self.undoRecordsKey)
        } else if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Self.undoRecordsKey)
            defaults.set(currentBootSessionID(), forKey: Self.bootSessionKey)
        }
    }

    private func clearStaleUndoIfRebooted() {
        let current = currentBootSessionID()
        let saved = defaults.string(forKey: Self.bootSessionKey)
        if let saved, !saved.isEmpty, saved != current {
            defaults.removeObject(forKey: Self.undoRecordsKey)
            defaults.set(current, forKey: Self.bootSessionKey)
        }
    }

    private func currentBootSessionID() -> String {
        var size = 0
        sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }
}
