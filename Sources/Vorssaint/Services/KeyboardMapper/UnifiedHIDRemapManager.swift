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
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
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

struct KeyboardHIDDiagnostic: Identifiable, Equatable {
    var id: String { descriptor.id }
    let descriptor: KeyboardDeviceDescriptor
    let transport: String
    let appliedMappingsCount: Int
    let systemModifierPairsCount: Int
    let activeSummary: String
}

/// Coordinates per-keyboard and global `IOHIDServiceClient` key remappings across MacSuite
/// (Custom Key Mapper + TailIME + SuperKey), handling event-driven IOKit attach/wake re-apply
/// (without triggering Input Monitoring prompts), Karabiner conflict avoidance, and clean crash/uninstall restoration.
final class UnifiedHIDRemapManager: ObservableObject {
    static let shared = UnifiedHIDRemapManager()
    static let cleanupArgument = "--unified-hid-cleanup"

    private static let undoRecordsKey = "MacSuite.UnifiedHIDUndo.v1"
    private static let bootSessionKey = "MacSuite.UnifiedHIDBootSession.v1"

    @Published private(set) var connectedKeyboards: [KeyboardDeviceDescriptor] = []
    @Published private(set) var deviceDiagnostics: [KeyboardHIDDiagnostic] = []
    @Published private(set) var appliedKeyboardCount = 0
    @Published private(set) var skippedBecauseKarabiner = false
    @Published private(set) var statusMessage = ""
    @Published private(set) var conflicts: [String] = []
    @Published private(set) var systemModifierWarnings: [String] = []

    private let defaults = UserDefaults.standard
    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.unified-hid", qos: .userInitiated)
    private var wakeObserver: NSObjectProtocol?
    private var ioNotifyPort: IONotificationPortRef?
    private var ioAddedIterator: io_iterator_t = 0
    private var ioRemovedIterator: io_iterator_t = 0
    private var hotplugDebounceWork: DispatchWorkItem?
    private var hotplugFollowupWork: DispatchWorkItem?
    private var crashGuard: UnifiedHIDCrashGuard?
    private var activeRules: [HIDKeyRemapRule] = []
    private var activeEnabled = false

    private init() {
        clearStaleUndoIfRebooted()
    }

    private func scheduleReconcileRetries() {
        hotplugDebounceWork?.cancel()
        hotplugFollowupWork?.cancel()
        guard activeEnabled else { return }
        let first = DispatchWorkItem { [weak self] in
            guard let self, self.activeEnabled else { return }
            self.reconcile(enabled: self.activeEnabled, rules: self.activeRules)
        }
        let second = DispatchWorkItem { [weak self] in
            guard let self, self.activeEnabled else { return }
            self.reconcile(enabled: self.activeEnabled, rules: self.activeRules)
        }
        hotplugDebounceWork = first
        hotplugFollowupWork = second
        // Bluetooth Magic Keyboards often attach their IOHIDEventService 1.5-2.5s after wake/connect.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: first)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: second)
    }

    deinit {
        stopHotplugMonitor()
        crashGuard?.stop(alreadyRestored: false)
    }

    static func recoverPendingAtLaunch() {
        // Fast path: do not instantiate `shared` (or register wake observers / IOKit clients)
        // when no persisted undo records exist from a previous run.
        guard UserDefaults.standard.data(forKey: undoRecordsKey) != nil else { return }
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
            let isKo = L10n.shared.language == .ko
            let (unique, diags, warnings) = Self.withPhysicalKeyboards { services -> ([KeyboardDeviceDescriptor], [KeyboardHIDDiagnostic], [String]) in
                var seen = Set<String>()
                var unique: [KeyboardDeviceDescriptor] = []
                var diags: [KeyboardHIDDiagnostic] = []
                var warnings: [String] = []
                for kb in services {
                    if seen.insert(kb.descriptor.id).inserted {
                        unique.append(kb.descriptor)
                        let currentRaw = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
                        let summary = currentRaw.compactMap { entry -> String? in
                            guard let s = entry[UnifiedHIDRemapSupport.srcKey]?.uint64Value,
                                  let d = entry[UnifiedHIDRemapSupport.dstKey]?.uint64Value else { return nil }
                            let f = HIDRemapKey.fromUsage(s)?.displayName(korean: isKo) ?? "0x\(String(s, radix: 16))"
                            let t = HIDRemapKey.fromUsage(d)?.displayName(korean: isKo) ?? "0x\(String(d, radix: 16))"
                            return "\(f)→\(t)"
                        }.joined(separator: ", ")
                        diags.append(KeyboardHIDDiagnostic(
                            descriptor: kb.descriptor,
                            transport: kb.transport,
                            appliedMappingsCount: currentRaw.count,
                            systemModifierPairsCount: kb.systemModifierPairsCount,
                            activeSummary: summary
                        ))
                        if kb.systemModifierPairsCount > 0 {
                            warnings.append(isKo
                                ? "\(kb.descriptor.productName)에 macOS 시스템 설정 보조키 변경(\(kb.systemModifierPairsCount)개)이 활성화되어 있습니다."
                                : "\(kb.descriptor.productName) has \(kb.systemModifierPairsCount) macOS System Settings modifier remap(s).")
                        }
                    }
                }
                return (unique, diags, warnings)
            }
            DispatchQueue.main.async {
                self?.connectedKeyboards = unique
                self?.deviceDiagnostics = diags
                if self?.activeEnabled == false {
                    self?.systemModifierWarnings = warnings
                }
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
        var changed = false
        Self.withPhysicalKeyboards { keyboards in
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
        // IOHIDServiceClient holds an unretained back-pointer to its owning
        // IOHIDEventSystemClient (and its internal os_unfair_lock). Retaining
        // `client` here AND extending its lifetime across `withPhysicalKeyboards`
        // guarantees no service property call can ever race with client deallocation.
        let client: IOHIDEventSystemClient
        let service: IOHIDServiceClient
        let registryID: String
        let descriptor: KeyboardDeviceDescriptor
        let transport: String
        let systemModifierPairsCount: Int
    }

    private static func withPhysicalKeyboards<T>(_ body: ([PhysicalKeyboardService]) -> T) -> T {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        return withExtendedLifetime(client) {
            guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
                return body([])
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
                let isBuiltIn = builtIn
                    || transport.caseInsensitiveCompare("SPI") == .orderedSame
                    || transport.caseInsensitiveCompare("FIFO") == .orderedSame
                    || product.localizedCaseInsensitiveContains("Apple Internal")
                let displayName = product.isEmpty
                    ? (isBuiltIn ? "Built-in Keyboard" : "External Keyboard")
                    : product
                let regID = String(describing: IOHIDServiceClientGetRegistryID(service))
                let sysPairs = (IOHIDServiceClientCopyProperty(service, "HIDKeyboardModifierMappingPairs" as CFString) as? [Any])?.count ?? 0
                result.append(PhysicalKeyboardService(
                    client: client,
                    service: service,
                    registryID: regID,
                    descriptor: KeyboardDeviceDescriptor(
                        vendorID: vendorID,
                        productID: productID,
                        isBuiltIn: isBuiltIn,
                        productName: displayName
                    ),
                    transport: transport.isEmpty ? (isBuiltIn ? "Internal" : "HID") : transport,
                    systemModifierPairsCount: sysPairs
                ))
            }
            return body(result)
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
        return Self.withPhysicalKeyboards { keyboards in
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
            var sysWarnings: [String] = []
            var diagnostics: [KeyboardHIDDiagnostic] = []
            var firstBaseline: [(src: UInt64, dst: UInt64)] = []

            for kb in keyboards {
                let reconciled = UnifiedHIDRemapSupport.effectiveTable(for: kb.descriptor, rules: activeList)
                allConflicts.append(contentsOf: reconciled.conflicts)
                if kb.systemModifierPairsCount > 0 {
                    let warn = isKo
                        ? "\(kb.descriptor.productName)에 macOS 시스템 설정 보조키 변경(\(kb.systemModifierPairsCount)개)이 설정되어 있어 이중 변경될 수 있습니다."
                        : "\(kb.descriptor.productName) has \(kb.systemModifierPairsCount) macOS System Settings modifier remap(s) that may stack with MacSuite."
                    if !sysWarnings.contains(warn) { sysWarnings.append(warn) }
                }
                if !kb.descriptor.isBuiltIn,
                   reconciled.desiredMappings[HIDRemapKey.leftCommand.hidUsage] == HIDRemapKey.fnGlobe.hidUsage {
                    let warn = isKo
                        ? "주의: 외장 키보드(\(kb.descriptor.productName))에서 왼쪽 ⌘가 Fn으로 변경되어 ⌘ 단축키가 동작하지 않을 수 있습니다. '내장 키보드만' 범위를 권장합니다."
                        : "Warning: External keyboard (\(kb.descriptor.productName)) maps Left ⌘ to Fn, which may disable ⌘ shortcuts. Use 'Built-in Only' scope."
                    if !sysWarnings.contains(warn) { sysWarnings.append(warn) }
                }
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

                // Idempotency check: skip SetProperty if hardware already holds the exact desired table.
                let sortedCurrent = currentPairs.sorted { ($0.src, $0.dst) < ($1.src, $1.dst) }
                let sortedUpdated = delta.updated.sorted { ($0.src, $0.dst) < ($1.src, $1.dst) }
                let alreadyIdentical = sortedCurrent.count == sortedUpdated.count
                    && zip(sortedCurrent, sortedUpdated).allSatisfy { $0.0 == $0.1 }

                let confirmed: Bool
                let wrote: Bool
                var transactionalEntries = prevEntries
                for entry in delta.newUndo where !transactionalEntries.contains(entry) {
                    transactionalEntries.append(entry)
                }

                if alreadyIdentical {
                    wrote = true
                    confirmed = true
                } else {
                    // Transactional undo persistence: write union of previous + new undo entries BEFORE touching hardware
                    // so a crash or SetProperty failure mid-transition never loses the ability to revert previous mappings.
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
                    wrote = IOHIDServiceClientSetProperty(kb.service, "UserKeyMapping" as CFString, serialized as CFArray)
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
                    confirmed = wrote && readbackValid && allUpdatedPresent && removedOldGone
                }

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

                let pairSummary = safeDesired.keys.sorted().map { src -> String in
                    let dst = safeDesired[src] ?? src
                    let fromLbl = HIDRemapKey.fromUsage(src)?.displayName(korean: isKo) ?? "0x\(String(src, radix: 16))"
                    let toLbl = HIDRemapKey.fromUsage(dst)?.displayName(korean: isKo) ?? "0x\(String(dst, radix: 16))"
                    return "\(fromLbl)→\(toLbl)"
                }.joined(separator: ", ")
                diagnostics.append(KeyboardHIDDiagnostic(
                    descriptor: kb.descriptor,
                    transport: kb.transport,
                    appliedMappingsCount: safeDesired.count,
                    systemModifierPairsCount: kb.systemModifierPairsCount,
                    activeSummary: pairSummary
                ))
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
                self.deviceDiagnostics = diagnostics
                self.appliedKeyboardCount = appliedCount
                self.skippedBecauseKarabiner = false
                self.conflicts = allConflicts
                self.systemModifierWarnings = sysWarnings
                self.statusMessage = appliedCount > 0
                    ? (isKo ? "물리 키보드 \(appliedCount)대에 적용됨" : "Applied to \(appliedCount) physical keyboard(s)")
                    : (isKo ? "적용된 물리 키보드 없음" : "No matching physical keyboard")
            }
            return stopAction
        }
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
            Self.withPhysicalKeyboards { keyboards in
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

    // MARK: - Event-Driven Hotplug Monitor (IOServiceAddMatchingNotification — zero Input Monitoring prompt)

    private static func drainIOIterator(_ iterator: io_iterator_t) {
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            IOObjectRelease(service)
        }
    }

    private func startHotplugMonitorIfNeeded() {
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.activeEnabled else { return }
                self.scheduleReconcileRetries()
            }
        }
        guard ioNotifyPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let onChange: IOServiceMatchingCallback = { refcon, iterator in
            UnifiedHIDRemapManager.drainIOIterator(iterator)
            guard let refcon else { return }
            let mgr = Unmanaged<UnifiedHIDRemapManager>.fromOpaque(refcon).takeUnretainedValue()
            mgr.scheduleReconcileRetries()
        }

        var addedIter: io_iterator_t = 0
        if let matchAdd = IOServiceMatching("IOHIDEventService"),
           IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matchAdd, onChange, ctx, &addedIter) == KERN_SUCCESS {
            Self.drainIOIterator(addedIter)
            ioAddedIterator = addedIter
        }

        var removedIter: io_iterator_t = 0
        if let matchRem = IOServiceMatching("IOHIDEventService"),
           IOServiceAddMatchingNotification(port, kIOTerminatedNotification, matchRem, onChange, ctx, &removedIter) == KERN_SUCCESS {
            Self.drainIOIterator(removedIter)
            ioRemovedIterator = removedIter
        }

        ioNotifyPort = port
    }

    private func stopHotplugMonitor() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        hotplugDebounceWork?.cancel()
        hotplugDebounceWork = nil
        hotplugFollowupWork?.cancel()
        hotplugFollowupWork = nil
        if ioAddedIterator != 0 {
            IOObjectRelease(ioAddedIterator)
            ioAddedIterator = 0
        }
        if ioRemovedIterator != 0 {
            IOObjectRelease(ioRemovedIterator)
            ioRemovedIterator = 0
        }
        if let port = ioNotifyPort {
            IONotificationPortDestroy(port)
            ioNotifyPort = nil
        }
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
