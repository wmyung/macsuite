import CSystemBridge
import Foundation
import HIDEventSystem
import IOKit

/// Optional physical-keyboard-only HID remapper for users WITHOUT Karabiner-Elements.
/// Disabled by default. Automatically refuses to run if Karabiner-Elements is active,
/// explicitly excludes Karabiner virtual keyboards, persists undo records before touching hardware,
/// and restores cleanly on disable/quit/reboot recovery.
final class HIDRemapper {
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"
    private static let undoRecordsKey = "TailIME.HIDUndoRecords.v1"
    private static let bootSessionKey = "TailIME.HIDUndoBootSession.v1"

    private let defaults: UserDefaults
    private var mappingGuard: TailIMEHIDMappingGuard.Handle?

    /// Source modifier usages that TailIME or SuperKey may remap to F18/F19/F20.
    static let knownSourceUsages: Set<UInt64> = [
        HIDKeyUsage.capsLock,
        HIDKeyUsage.rightCommand,
        HIDKeyUsage.rightOption,
        HIDKeyUsage.rightControl,
    ]

    /// Destination F-key usages used by TailIME (F18/F19/F20) and SuperKey (F18).
    static let knownTargetUsages: Set<UInt64> = [
        HIDKeyUsage.f18,
        HIDKeyUsage.f19,
        HIDKeyUsage.f20,
    ]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        clearStaleUndoIfRebooted()
    }

    deinit {
        if mappingGuard != nil {
            restoreAll()
        }
    }

    /// Restores any orphaned HID remap left behind by an earlier crash within the
    /// same boot session when TailIME HID remapping is not currently enabled.
    static func recoverPendingAtLaunch(defaults: UserDefaults = .standard) {
        let remapper = HIDRemapper(defaults: defaults)
        guard !remapper.loadUndoRecords().isEmpty else { return }
        remapper.restoreAll()
    }

    /// Builds a valid `/usr/bin/hidutil --set` JSON payload representing the
    /// keyboard `UserKeyMapping` table with TailIME's remapping excluded.
    static func buildFallbackHIDUtilJSON(from mappings: [[String: NSNumber]],
                                         excludingSource: UInt64? = nil,
                                         restoringOriginalDst: UInt64? = nil) -> String {
        TailIMEHIDRecoverySupport.buildFallbackHIDUtilJSON(
            from: mappings,
            excludingSource: excludingSource,
            restoringOriginalDst: restoringOriginalDst
        )
    }

    /// Returns true if Karabiner-Elements daemon is currently running on this Mac.
    static func isKarabinerRunning() -> Bool {
        var pids = [pid_t](repeating: 0, count: 16)
        for needle in ["Karabiner-Core-Service", "karabiner_grabber", "Karabiner-VirtualHIDDevice-Daemon"] {
            let count = needle.withCString { cstr in
                tailime_find_pids_matching_path(cstr, &pids, Int32(pids.count))
            }
            if count > 0 { return true }
        }
        return false
    }

    struct ReconcileStatus: Equatable {
        let appliedCount: Int
        let skippedBecauseKarabiner: Bool
        let message: String
    }

    @discardableResult
    func reconcile(enabled: Bool, sourceUsage: UInt64, targetKeyCode: Int64) -> ReconcileStatus {
        guard enabled else {
            restoreAll()
            return ReconcileStatus(appliedCount: 0, skippedBecauseKarabiner: false, message: "비활성화됨")
        }
        if Self.isKarabinerRunning() {
            restoreAll()
            return ReconcileStatus(
                appliedCount: 0,
                skippedBecauseKarabiner: true,
                message: "Karabiner-Elements 실행 중이므로 충돌 방지를 위해 내장 HID 리매핑이 자동 비활성화되었습니다."
            )
        }
        if AppFeature.superKey.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.superKeyEnabled) {
            restoreAll()
            return ReconcileStatus(
                appliedCount: 0,
                skippedBecauseKarabiner: true,
                message: "MacSuite Super Key가 활성화되어 충돌 방지를 위해 TailIME 내장 HID 리매핑이 자동 비활성화되었습니다."
            )
        }
        guard let targetUsage = HIDKeyUsage.usage(forFKeyCode: targetKeyCode) else {
            return ReconcileStatus(appliedCount: 0, skippedBecauseKarabiner: false, message: "지원하지 않는 대상 F-key입니다.")
        }

        // Hold the cross-process HID lock across BOTH releasing any Unified Keyboard Mapper ownership
        // AND reading TailIME's baseline + writing F18 so no concurrent wake/hotplug reconcile can race in between.
        let (status, guardToStop) = HIDCleanupFileLock.withExclusiveLock { () -> (ReconcileStatus, TailIMEHIDMappingGuard.Handle?) in
            UnifiedHIDRemapManager.shared.releaseSourceWhileHoldingLock(sourceUsage)
            return reconcileLocked(sourceUsage: sourceUsage, targetUsage: targetUsage)
        }
        _ = guardToStop?.stop(alreadyRestored: true)
        return status
    }

    private func reconcileLocked(sourceUsage: UInt64, targetUsage: UInt64) -> (ReconcileStatus, TailIMEHIDMappingGuard.Handle?) {

        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        return withExtendedLifetime(client) { () -> (ReconcileStatus, TailIMEHIDMappingGuard.Handle?) in
            guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
                return (ReconcileStatus(appliedCount: 0, skippedBecauseKarabiner: false, message: "키보드 목록을 읽을 수 없습니다."), nil)
            }

            var undoRecords = loadUndoRecords()
            var applied = 0
            var firstOrigDst: UInt64?

            for service in services {
                guard IOHIDServiceClientConformsTo(service, 1, 6) != 0 else { continue }
                let product = (IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String) ?? ""
                if product.localizedCaseInsensitiveContains("Karabiner")
                    || product.localizedCaseInsensitiveContains("VirtualHID") {
                    continue
                }
                let vendorID = (IOHIDServiceClientCopyProperty(service, "VendorID" as CFString) as? NSNumber)?.intValue
                let productID = (IOHIDServiceClientCopyProperty(service, "ProductID" as CFString) as? NSNumber)?.intValue
                let builtInProp = (IOHIDServiceClientCopyProperty(service, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
                let transport = (IOHIDServiceClientCopyProperty(service, "Transport" as CFString) as? String) ?? ""
                let isBuiltIn = builtInProp
                    || transport.caseInsensitiveCompare("FIFO") == .orderedSame
                    || transport.caseInsensitiveCompare("SPI") == .orderedSame
                    || product.localizedCaseInsensitiveContains("Apple Internal")

                let regID = String(describing: IOHIDServiceClientGetRegistryID(service))
                var current = (IOHIDServiceClientCopyProperty(service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []

                // If a previous mapping with different source or target exists on this device, restore it first.
                if let existing = undoRecords[regID],
                   let prevSrc = UInt64(existing["src"] ?? ""),
                   let prevDst = UInt64(existing["dst"] ?? ""),
                   (prevSrc != sourceUsage || prevDst != targetUsage) {
                    var reverted = current.filter {
                        !($0[Self.srcKey]?.uint64Value == prevSrc && $0[Self.dstKey]?.uint64Value == prevDst)
                    }
                    if let origStr = existing["orig"], origStr != "none", let origDst = UInt64(origStr) {
                        reverted.append([Self.srcKey: NSNumber(value: prevSrc), Self.dstKey: NSNumber(value: origDst)])
                    }
                    if IOHIDServiceClientSetProperty(service, "UserKeyMapping" as CFString, reverted as CFArray) {
                        current = reverted
                        undoRecords.removeValue(forKey: regID)
                        saveUndoRecords(undoRecords)
                    } else {
                        continue
                    }
                }

                if undoRecords[regID] == nil {
                    let originalDst = current.first(where: { $0[Self.srcKey]?.uint64Value == sourceUsage })?[Self.dstKey]?.uint64Value
                    var entry: [String: String] = [
                        "src": String(sourceUsage),
                        "dst": String(targetUsage),
                        "orig": originalDst.map(String.init) ?? "none",
                        "product": product,
                        "builtIn": isBuiltIn ? "1" : "0",
                    ]
                    if let vendorID { entry["vendorID"] = String(vendorID) }
                    if let productID { entry["productID"] = String(productID) }
                    undoRecords[regID] = entry
                    saveUndoRecords(undoRecords)
                }

                if firstOrigDst == nil {
                    firstOrigDst = undoRecords[regID]?["orig"].flatMap { $0 == "none" ? nil : UInt64($0) }
                }

                var updated = current.filter { $0[Self.srcKey]?.uint64Value != sourceUsage }
                updated.append([
                    Self.srcKey: NSNumber(value: sourceUsage),
                    Self.dstKey: NSNumber(value: targetUsage),
                ])

                if IOHIDServiceClientSetProperty(service, "UserKeyMapping" as CFString, updated as CFArray) {
                    applied += 1
                }
            }

            var guardToStop: TailIMEHIDMappingGuard.Handle?
            if applied > 0 {
                if let existingGuard = mappingGuard,
                   (existingGuard.sourceUsage != sourceUsage || existingGuard.targetUsage != targetUsage) {
                    mappingGuard = nil
                    guardToStop = existingGuard
                }
                if mappingGuard == nil {
                    mappingGuard = TailIMEHIDMappingGuard.start(
                        sourceUsage: sourceUsage,
                        targetUsage: targetUsage,
                        originalDst: firstOrigDst
                    )
                }
            } else if undoRecords.isEmpty, let guardHandle = mappingGuard {
                mappingGuard = nil
                guardToStop = guardHandle
            }

            return (
                ReconcileStatus(
                    appliedCount: applied,
                    skippedBecauseKarabiner: false,
                    message: applied > 0 ? "물리 키보드 \(applied)대에 적용됨" : "적용할 물리 키보드 없음"
                ),
                guardToStop
            )
        }
    }

    @discardableResult
    func restoreAll(includeOrphanedTailIMEFallback: Bool = false) -> Bool {
        let (allCleared, guardToStop) = HIDCleanupFileLock.withExclusiveLock {
            restoreAllLocked(includeOrphanedTailIMEFallback: includeOrphanedTailIMEFallback)
        }
        _ = guardToStop?.stop(alreadyRestored: allCleared)
        return allCleared
    }

    private func restoreAllLocked(includeOrphanedTailIMEFallback: Bool = false) -> (Bool, TailIMEHIDMappingGuard.Handle?) {
        let records = loadUndoRecords()
        var remaining = records
        var allCleared = true

        if !records.isEmpty || includeOrphanedTailIMEFallback {
            let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
            withExtendedLifetime(client) {
                guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
                    if !records.isEmpty { allCleared = false }
                    return
                }

                // Pass 1: exact per-device undo by IOKit registry ID.
                for service in services {
                    let regID = String(describing: IOHIDServiceClientGetRegistryID(service))
                    guard let rec = remaining[regID],
                          let src = UInt64(rec["src"] ?? ""),
                          let dst = UInt64(rec["dst"] ?? "") else { continue }

                    let current = (IOHIDServiceClientCopyProperty(service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
                    let hasOurMapping = current.contains {
                        $0[Self.srcKey]?.uint64Value == src && $0[Self.dstKey]?.uint64Value == dst
                    }
                    guard hasOurMapping else {
                        remaining.removeValue(forKey: regID)
                        continue
                    }
                    var restored = current.filter {
                        !($0[Self.srcKey]?.uint64Value == src && $0[Self.dstKey]?.uint64Value == dst)
                    }
                    if let origStr = rec["orig"], origStr != "none", let origDst = UInt64(origStr) {
                        restored.append([Self.srcKey: NSNumber(value: src), Self.dstKey: NSNumber(value: origDst)])
                    }
                    if IOHIDServiceClientSetProperty(service, "UserKeyMapping" as CFString, restored as CFArray) {
                        remaining.removeValue(forKey: regID)
                    } else {
                        allCleared = false
                    }
                }

                // Pass 2: if a keyboard reconnected with a new registry ID (e.g. Bluetooth sleep/wake
                // or USB replug), match ONLY physical keyboards sharing the recorded device identity
                // (vendorID/productID/builtIn/productName). Never apply one keyboard's record to another
                // keyboard, and preserve records whose device is currently disconnected.
                if !remaining.isEmpty {
                    struct CandidateKeyboard {
                        let service: IOHIDServiceClient
                        let vendorID: Int?
                        let productID: Int?
                        let isBuiltIn: Bool
                        let productName: String
                    }
                    var physicalKeyboards: [CandidateKeyboard] = []
                    for service in services {
                        guard IOHIDServiceClientConformsTo(service, 1, 6) != 0 else { continue }
                        let product = (IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String) ?? ""
                        if product.localizedCaseInsensitiveContains("Karabiner")
                            || product.localizedCaseInsensitiveContains("VirtualHID") {
                            continue
                        }
                        let vendorID = (IOHIDServiceClientCopyProperty(service, "VendorID" as CFString) as? NSNumber)?.intValue
                        let productID = (IOHIDServiceClientCopyProperty(service, "ProductID" as CFString) as? NSNumber)?.intValue
                        let builtInProp = (IOHIDServiceClientCopyProperty(service, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
                        let transport = (IOHIDServiceClientCopyProperty(service, "Transport" as CFString) as? String) ?? ""
                        let isBuiltIn = builtInProp
                            || transport.caseInsensitiveCompare("FIFO") == .orderedSame
                            || transport.caseInsensitiveCompare("SPI") == .orderedSame
                            || product.localizedCaseInsensitiveContains("Apple Internal")
                        physicalKeyboards.append(CandidateKeyboard(
                            service: service,
                            vendorID: vendorID,
                            productID: productID,
                            isBuiltIn: isBuiltIn,
                            productName: product
                        ))
                    }

                    var matchedRecordKeys: [String] = []
                    for (recKey, rec) in remaining {
                        guard let src = UInt64(rec["src"] ?? ""),
                              let dst = UInt64(rec["dst"] ?? "") else {
                            matchedRecordKeys.append(recKey)
                            continue
                        }
                        let orig = rec["orig"].flatMap { $0 == "none" ? nil : UInt64($0) }
                        let hasIdentity = rec["vendorID"] != nil || rec["productID"] != nil
                            || !(rec["product"] ?? "").isEmpty || rec["builtIn"] != nil

                        let matching: [CandidateKeyboard]
                        if hasIdentity {
                            let savedDesc = KeyboardDeviceDescriptor(
                                vendorID: rec["vendorID"].flatMap(Int.init),
                                productID: rec["productID"].flatMap(Int.init),
                                isBuiltIn: rec["builtIn"] == "1",
                                productName: rec["product"] ?? ""
                            )
                            matching = physicalKeyboards.filter { kb in
                                savedDesc.matches(
                                    vendorID: kb.vendorID,
                                    productID: kb.productID,
                                    isBuiltIn: kb.isBuiltIn,
                                    productName: kb.productName
                                )
                            }
                        } else {
                            // Legacy pre-v1.2.0 record without saved device identity: match only keyboards
                            // that actually carry the exact `(src, dst)` mapping.
                            matching = physicalKeyboards.filter { kb in
                                let current = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
                                return current.contains {
                                    $0[Self.srcKey]?.uint64Value == src && $0[Self.dstKey]?.uint64Value == dst
                                }
                            }
                        }

                        guard !matching.isEmpty else {
                            allCleared = false
                            continue
                        }

                        var recordRestored = true
                        for kb in matching {
                            var current = (IOHIDServiceClientCopyProperty(kb.service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
                            let hasPair = current.contains {
                                $0[Self.srcKey]?.uint64Value == src && $0[Self.dstKey]?.uint64Value == dst
                            }
                            guard hasPair else { continue }
                            current.removeAll {
                                $0[Self.srcKey]?.uint64Value == src && $0[Self.dstKey]?.uint64Value == dst
                            }
                            if let orig {
                                current.append([Self.srcKey: NSNumber(value: src), Self.dstKey: NSNumber(value: orig)])
                            }
                            if !IOHIDServiceClientSetProperty(kb.service, "UserKeyMapping" as CFString, current as CFArray) {
                                recordRestored = false
                                allCleared = false
                            }
                        }
                        if recordRestored {
                            matchedRecordKeys.append(recKey)
                        }
                    }
                    for key in matchedRecordKeys {
                        remaining.removeValue(forKey: key)
                    }
                    if !remaining.isEmpty {
                        allCleared = false
                    }
                }

                // Pass 3 (optional): purge any lingering orphaned TailIME F18/F19/F20 remappings
                // left behind by an earlier uninstalled/crashed TailIME or MacSuite session.
                if includeOrphanedTailIMEFallback {
                    _ = purgeOrphanedTailIMEMappings(in: services)
                }
            }
        }

        if remaining.isEmpty {
            defaults.removeObject(forKey: Self.undoRecordsKey)
        } else {
            saveUndoRecords(remaining)
        }

        let guardHandle = mappingGuard
        mappingGuard = nil
        return (remaining.isEmpty && allCleared, guardHandle)
    }

    /// Removes recorded undo entries AND any orphaned TailIME/SuperKey F18/F19/F20
    /// modifier remappings from physical keyboards, preserving all unrelated user mappings.
    /// Returns the number of physical keyboard services cleaned.
    @discardableResult
    func restoreAllAndPurgeOrphanedTailIMEMappings() -> Int {
        _ = restoreAll(includeOrphanedTailIMEFallback: false)
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        return withExtendedLifetime(client) { () -> Int in
            guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
                return 0
            }
            return purgeOrphanedTailIMEMappings(in: services)
        }
    }

    /// Pure filter used by orphan recovery and unit tests: strips only known
    /// TailIME/SuperKey modifier-to-F18/F19/F20 mappings while preserving all others.
    static func strippingOrphanedTailIMEMappings(from mappings: [[String: NSNumber]]) -> [[String: NSNumber]] {
        TailIMEHIDRecoverySupport.strippingOrphanedTailIMEMappings(from: mappings)
    }

    private func purgeOrphanedTailIMEMappings(in services: [IOHIDServiceClient]) -> Int {
        var cleaned = 0
        for service in services {
            guard IOHIDServiceClientConformsTo(service, 1, 6) != 0 else { continue }
            let product = (IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String) ?? ""
            if product.localizedCaseInsensitiveContains("Karabiner")
                || product.localizedCaseInsensitiveContains("VirtualHID") {
                continue
            }
            let current = (IOHIDServiceClientCopyProperty(service, "UserKeyMapping" as CFString) as? [[String: NSNumber]]) ?? []
            guard !current.isEmpty else { continue }
            let filtered = Self.strippingOrphanedTailIMEMappings(from: current)
            guard filtered.count != current.count else { continue }
            if IOHIDServiceClientSetProperty(service, "UserKeyMapping" as CFString, filtered as CFArray) {
                cleaned += 1
            }
        }
        return cleaned
    }

    private func loadUndoRecords() -> [String: [String: String]] {
        (defaults.dictionary(forKey: Self.undoRecordsKey) as? [String: [String: String]]) ?? [:]
    }

    private func saveUndoRecords(_ records: [String: [String: String]]) {
        defaults.set(records, forKey: Self.undoRecordsKey)
    }

    private func clearStaleUndoIfRebooted() {
        guard let boot = Self.currentBootSessionUUID() else { return }
        if defaults.string(forKey: Self.bootSessionKey) != boot {
            defaults.removeObject(forKey: Self.undoRecordsKey)
            defaults.set(boot, forKey: Self.bootSessionKey)
        }
    }

    static func currentBootSessionUUID() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }
}
