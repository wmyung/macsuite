// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
import IOKit
import IOKit.hid

/// User-space macOS Logitech HID++ 2.0 (`0x1B04` REPROG_CONTROLS_V4) diversion service.
/// Runs exclusively on a dedicated background thread (never blocking CGEventTap).
/// - Each background thread owns an isolated `HIDLoopSession` (`hidManager` + `openDevices`)
///   so rapid start/stop transitions can never race or mutate shared HID state concurrently.
/// - Tracks per-slot (`0x01...0x03` on Bolt/Unifying receivers, `0xFF` on direct devices)
///   feature indices & diverted CIDs independently so multiple paired Logitech devices never collide.
/// - Pauses automatically if Logi Options+ daemon is running so both apps never fight over firmware state.
/// - Persists diverted CIDs for crash recovery and restores synchronously on disable or app quit.
final class LogitechHIDPPService: ObservableObject {
    static let shared = LogitechHIDPPService()

    struct ConnectedLogitechDevice: Identifiable, Equatable {
        let id: String
        let productName: String
        let transport: String
        let supportsHIDPP: Bool
        let reprogFeatureIndex: UInt8?
    }

    @Published private(set) var devices: [ConnectedLogitechDevice] = []
    @Published private(set) var logiOptionsRunning = false
    @Published private(set) var statusNote = ""
    @Published private(set) var divertedCIDs: Set<UInt16> = []

    /// Invoked on the main thread when a diverted Logitech CID is pressed (`isDown == true`) or released (`false`).
    var onDivertedCIDEvent: ((_ cid: UInt16, _ isDown: Bool, _ deviceName: String) -> Void)?

    static let diversionUndoKey = "MacSuite.LogitechHIDPPDiversion.v1"

    private struct PersistedDiversionRecord: Codable, Equatable {
        let productName: String
        let deviceIndex: UInt8
        let featureIndex: UInt8
        var cids: [UInt16]
    }

    private struct SlotState {
        var reprogFeatureIndex: UInt8?
        var currentlyDiverted: Set<UInt16> = []
        var pressedCIDs: Set<UInt16> = []
    }

    private final class OpenDeviceContext {
        let id: String
        let device: IOHIDDevice
        let productName: String
        let transport: String
        let isReceiver: Bool
        var slots: [UInt8: SlotState] = [:]
        let reportBufferCapacity = 64
        let reportBuffer: UnsafeMutablePointer<UInt8>
        var callbackRegistered = false

        init(id: String, device: IOHIDDevice, productName: String, transport: String, isReceiver: Bool) {
            self.id = id
            self.device = device
            self.productName = productName
            self.transport = transport
            self.isReceiver = isReceiver
            self.reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
            self.reportBuffer.initialize(repeating: 0, count: 64)
        }

        var candidateSlotIndices: [UInt8] {
            isReceiver ? [0x01, 0x02, 0x03] : [0xFF]
        }

        func unregisterCallback() {
            guard callbackRegistered else { return }
            callbackRegistered = false
            IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, reportBufferCapacity, nil, nil)
        }

        deinit {
            reportBuffer.deinitialize(count: reportBufferCapacity)
            reportBuffer.deallocate()
        }
    }

    /// Per-thread isolated HID state so stopping a slow thread and launching a new one
    /// can never concurrently mutate `hidManager` or `openDevices`.
    private final class HIDLoopSession {
        weak var owner: LogitechHIDPPService?
        var thread: Thread?
        var runLoop: CFRunLoop?
        var hidManager: IOHIDManager?
        var openDevices: [ObjectIdentifier: OpenDeviceContext] = [:]
        var stopped = false

        init(owner: LogitechHIDPPService) {
            self.owner = owner
        }
    }

    private let lock = NSLock()
    private var desiredDivertedCIDs: Set<UInt16> = []
    private var isEnabled = false
    private var activeSession: HIDLoopSession?
    private var wakeObserver: NSObjectProtocol?

    private init() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.scheduleRequeryAllOnHIDThread()
            }
        }
    }

    static func isLogiOptionsDaemonRunning() -> Bool {
        let running = NSWorkspace.shared.runningApplications
        let logiBundlePrefixes = [
            "com.logi.optionsplus",
            "com.logitech.manager",
            "com.logitech.controlcenter",
        ]
        return running.contains { app in
            guard let bid = app.bundleIdentifier?.lowercased() else { return false }
            return logiBundlePrefixes.contains { bid.hasPrefix($0) }
        }
    }

    func sync(enabled: Bool, desiredCIDs: Set<UInt16>) {
        let logiActive = Self.isLogiOptionsDaemonRunning()
        lock.lock()
        isEnabled = enabled && !desiredCIDs.isEmpty && !logiActive
        desiredDivertedCIDs = desiredCIDs
        let shouldRun = isEnabled
        lock.unlock()

        let isKo = L10n.shared.language == .ko
        DispatchQueue.main.async {
            self.logiOptionsRunning = logiActive
            if logiActive && enabled && !desiredCIDs.isEmpty {
                self.statusNote = isKo
                    ? "Logi Options+가 실행 중입니다. 충돌 방지를 위해 MacSuite HID++ 특수 버튼 전환을 일시 중지했습니다."
                    : "Logi Options+ is running. MacSuite HID++ diversion is paused to avoid fighting over device firmware."
            } else if !shouldRun {
                self.statusNote = ""
            }
        }

        if shouldRun {
            startBackgroundHIDIfNeeded()
            scheduleReapplyOnHIDThread()
        } else {
            stopAndRestore()
        }
    }

    /// Synchronously restores all diverted Logitech CIDs back to firmware defaults and tears down the
    /// active background HID session (bounded by `waitTimeout` so app quit/uninstall never hangs).
    func stopAndRestore(waitTimeout: TimeInterval = 1.5) {
        lock.lock()
        isEnabled = false
        let session = activeSession
        activeSession = nil
        session?.stopped = true
        let rl = session?.runLoop
        let thread = session?.thread
        lock.unlock()

        if let session, let rl {
            if thread === Thread.current {
                restoreAllDevices(in: session)
                tearDownManager(in: session)
                CFRunLoopStop(rl)
            } else {
                let done = DispatchSemaphore(value: 0)
                CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
                    self?.restoreAllDevices(in: session)
                    self?.tearDownManager(in: session)
                    CFRunLoopStop(rl)
                    done.signal()
                }
                CFRunLoopWakeUp(rl)
                _ = done.wait(timeout: .now() + max(0.2, waitTimeout))
            }
        }
        DispatchQueue.main.async {
            self.divertedCIDs = []
            if self.activeSession == nil {
                self.devices = []
            }
        }
    }

    /// Best-effort synchronous recovery for Logitech CIDs left diverted after an unexpected crash or `kill -9`
    /// (retained as a v1.4.0 -> v1.5.0 upgrade recovery shim; skips writing when Logi Options+ owns firmware).
    @discardableResult
    static func recoverPendingAtLaunch() -> Bool {
        let records = loadPersistedRecords()
        guard !records.isEmpty else { return true }
        if isLogiOptionsDaemonRunning() {
            return false
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches: [[String: Any]] = [
            [kIOHIDVendorIDKey as String: LogitechHIDPPSupport.logitechVendorID,
             kIOHIDPrimaryUsagePageKey as String: 0xFF00],
            [kIOHIDVendorIDKey as String: LogitechHIDPPSupport.logitechVendorID,
             kIOHIDPrimaryUsagePageKey as String: 0xFF43],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return false
        }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }

        let connected = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        var remaining: [PersistedDiversionRecord] = []
        for rec in records {
            let matchedDevs = connected.filter { dev in
                let name = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? ""
                return name.caseInsensitiveCompare(rec.productName) == .orderedSame
            }
            guard !matchedDevs.isEmpty else {
                remaining.append(rec)
                continue
            }
            var unsentCIDs: [UInt16] = []
            for cid in rec.cids {
                let pkt = LogitechHIDPPSupport.buildSetCidReportingReport(
                    deviceIndex: rec.deviceIndex,
                    featureIndex: rec.featureIndex,
                    cid: cid,
                    divert: false
                )
                let sentAny = matchedDevs.contains { sendReportSync(pkt, to: $0) }
                if !sentAny {
                    unsentCIDs.append(cid)
                }
            }
            if !unsentCIDs.isEmpty {
                var kept = rec
                kept.cids = unsentCIDs
                remaining.append(kept)
            }
        }
        savePersistedRecords(remaining)
        return remaining.isEmpty
    }

    // MARK: - Background IOHIDManager Thread (Per-Session Isolated)

    private func startBackgroundHIDIfNeeded() {
        lock.lock()
        if activeSession != nil {
            lock.unlock()
            return
        }
        let session = HIDLoopSession(owner: self)
        let thread = Thread { [weak self] in
            self?.runHIDLoop(session: session)
        }
        thread.name = "MacSuite Logitech HID++"
        thread.qualityOfService = .userInitiated
        session.thread = thread
        activeSession = session
        lock.unlock()
        thread.start()
    }

    private func runHIDLoop(session: HIDLoopSession) {
        guard let rl = CFRunLoopGetCurrent() else { return }

        // Guard against stopAndRestore() racing BEFORE this thread even registered its run loop.
        lock.lock()
        guard isEnabled, !session.stopped, activeSession === session else {
            lock.unlock()
            return
        }
        session.runLoop = rl
        lock.unlock()

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches: [[String: Any]] = [
            [kIOHIDVendorIDKey as String: LogitechHIDPPSupport.logitechVendorID,
             kIOHIDPrimaryUsagePageKey as String: 0xFF00],
            [kIOHIDVendorIDKey as String: LogitechHIDPPSupport.logitechVendorID,
             kIOHIDPrimaryUsagePageKey as String: 0xFF43],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)

        let sessionPtr = Unmanaged.passRetained(session).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let sess = Unmanaged<HIDLoopSession>.fromOpaque(context).takeUnretainedValue()
            sess.owner?.deviceMatched(device, in: sess)
        }, sessionPtr)

        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let sess = Unmanaged<HIDLoopSession>.fromOpaque(context).takeUnretainedValue()
            sess.owner?.deviceRemoved(device, in: sess)
        }, sessionPtr)

        IOHIDManagerScheduleWithRunLoop(manager, rl, CFRunLoopMode.defaultMode.rawValue)
        session.hidManager = manager

        // Re-check stop/supersede state RIGHT BEFORE opening HID manager to close the pre-open race window.
        lock.lock()
        let shouldOpen = isEnabled && !session.stopped && activeSession === session
        lock.unlock()
        if shouldOpen {
            IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            lock.lock()
            let stillActive = isEnabled && !session.stopped && activeSession === session
            lock.unlock()
            if stillActive {
                CFRunLoopRun()
            }
        }

        // Ensure complete teardown on exit even if CFRunLoopStop fired externally.
        restoreAllDevices(in: session)
        tearDownManager(in: session)
        Unmanaged<HIDLoopSession>.fromOpaque(sessionPtr).release()

        lock.lock()
        if activeSession === session {
            activeSession = nil
        }
        session.runLoop = nil
        session.thread = nil
        lock.unlock()
    }

    private func scheduleReapplyOnHIDThread() {
        lock.lock()
        let session = activeSession
        let rl = session?.runLoop
        lock.unlock()
        guard let session, let rl else { return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
            self?.reapplyDiversion(in: session)
        }
        CFRunLoopWakeUp(rl)
    }

    private func scheduleRequeryAllOnHIDThread() {
        lock.lock()
        let session = activeSession
        let rl = session?.runLoop
        let active = isEnabled
        lock.unlock()
        guard active, let session, let rl else { return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
            guard let self else { return }
            for ctx in session.openDevices.values {
                for slotIdx in Array(ctx.slots.keys) {
                    ctx.slots[slotIdx]?.currentlyDiverted.removeAll()
                    ctx.slots[slotIdx]?.reprogFeatureIndex = nil
                }
                self.probeReprogFeature(for: ctx, slotIndices: ctx.candidateSlotIndices)
            }
        }
        CFRunLoopWakeUp(rl)
    }

    private func probeReprogFeature(for ctx: OpenDeviceContext, slotIndices: [UInt8]) {
        for idx in slotIndices {
            let query = LogitechHIDPPSupport.buildGetFeatureReport(
                deviceIndex: idx,
                featureID: LogitechHIDPPSupport.reprogControlsV4FeatureID
            )
            _ = Self.sendReportSync(query, to: ctx.device)
        }
    }

    private func deviceMatched(_ device: IOHIDDevice, in session: HIDLoopSession) {
        let key = ObjectIdentifier(device)
        guard session.openDevices[key] == nil else { return }
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Logitech Device"
        let transport = (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String) ?? "USB"
        let isReceiver = product.localizedCaseInsensitiveContains("Receiver")
            || product.localizedCaseInsensitiveContains("Bolt")
            || product.localizedCaseInsensitiveContains("Unifying")

        let ctx = OpenDeviceContext(
            id: "\(product):\(key.hashValue)",
            device: device,
            productName: product,
            transport: transport,
            isReceiver: isReceiver
        )
        session.openDevices[key] = ctx

        let sessPtr = Unmanaged.passUnretained(session).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            device,
            ctx.reportBuffer,
            ctx.reportBufferCapacity,
            { context, _, sender, _, _, report, reportLength in
                guard let context, let sender, reportLength > 0 else { return }
                let sess = Unmanaged<HIDLoopSession>.fromOpaque(context).takeUnretainedValue()
                let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
                let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
                sess.owner?.handleInputReport(device: dev, bytes: bytes, in: sess)
            },
            sessPtr
        )
        ctx.callbackRegistered = true

        probeReprogFeature(for: ctx, slotIndices: ctx.candidateSlotIndices)
        publishDevicesSnapshot(in: session)
    }

    private func deviceRemoved(_ device: IOHIDDevice, in session: HIDLoopSession) {
        let key = ObjectIdentifier(device)
        if let ctx = session.openDevices.removeValue(forKey: key) {
            ctx.unregisterCallback()
            for slot in ctx.slots.values {
                for cid in slot.pressedCIDs {
                    DispatchQueue.main.async { [weak self] in
                        self?.onDivertedCIDEvent?(cid, false, ctx.productName)
                    }
                }
            }
        }
        // Intentionally DO NOT erase persisted diversion records for disconnected devices here;
        // records are removed ONLY when restore reports succeed (recoverPendingAtLaunch / stopAndRestore).
        publishDevicesSnapshot(in: session)
    }

    private func handleInputReport(device: IOHIDDevice, bytes: [UInt8], in session: HIDLoopSession) {
        guard let ctx = session.openDevices[ObjectIdentifier(device)] else { return }

        // 0. Wireless receiver connection notification (HID++ 1.0 sub-ID 0x41):
        // Release any held buttons on link break or reconnect, and reset & re-probe ONLY
        // the specific reconnecting slot (`bytes[1]`) without touching other paired slots.
        if bytes.count >= 5, bytes[0] == LogitechHIDPPSupport.shortReportID, bytes[2] == 0x41 {
            let slotIdx = bytes[1]
            let linkBroken = (bytes[4] & 0x40) != 0
            if ctx.candidateSlotIndices.contains(slotIdx) {
                var slot = ctx.slots[slotIdx] ?? SlotState()
                let stuckCIDs = slot.pressedCIDs
                slot.pressedCIDs.removeAll()
                for cid in stuckCIDs {
                    DispatchQueue.main.async { [weak self] in
                        self?.onDivertedCIDEvent?(cid, false, ctx.productName)
                    }
                }
                if !linkBroken {
                    slot.currentlyDiverted.removeAll()
                    slot.reprogFeatureIndex = nil
                    ctx.slots[slotIdx] = slot
                    probeReprogFeature(for: ctx, slotIndices: [slotIdx])
                } else {
                    ctx.slots[slotIdx] = slot
                }
            }
            return
        }

        // 1. Check Root getFeature response for 0x1B04 independently per slot.
        for slotIdx in ctx.candidateSlotIndices {
            if ctx.slots[slotIdx]?.reprogFeatureIndex == nil,
               let featureIdx = LogitechHIDPPSupport.parseGetFeatureResponse(bytes, expectedDeviceIndex: slotIdx) {
                var slot = ctx.slots[slotIdx] ?? SlotState()
                slot.reprogFeatureIndex = featureIdx
                ctx.slots[slotIdx] = slot
                applyDiversion(for: ctx, slotIndex: slotIdx, in: session)
                publishDevicesSnapshot(in: session)
                return
            }
        }

        // 2. Check divertedButtonsEvent independently for every discovered slot.
        for (slotIdx, var slot) in ctx.slots {
            guard let featureIdx = slot.reprogFeatureIndex,
                  let activeCIDs = LogitechHIDPPSupport.parseDivertedButtonsEvent(
                      bytes,
                      expectedDeviceIndex: slotIdx,
                      reprogFeatureIndex: featureIdx
                  ) else { continue }
            let currentSet = Set(activeCIDs)
            let diff = LogitechHIDPPSupport.cidTransitions(previous: slot.pressedCIDs, current: currentSet)
            slot.pressedCIDs = currentSet
            ctx.slots[slotIdx] = slot
            for cid in diff.pressed {
                DispatchQueue.main.async { [weak self] in
                    self?.onDivertedCIDEvent?(cid, true, ctx.productName)
                }
            }
            for cid in diff.released {
                DispatchQueue.main.async { [weak self] in
                    self?.onDivertedCIDEvent?(cid, false, ctx.productName)
                }
            }
            return
        }
    }

    private func reapplyDiversion(in session: HIDLoopSession) {
        for ctx in session.openDevices.values {
            for slotIdx in Array(ctx.slots.keys) {
                applyDiversion(for: ctx, slotIndex: slotIdx, in: session)
            }
        }
    }

    private func applyDiversion(for ctx: OpenDeviceContext, slotIndex: UInt8, in session: HIDLoopSession) {
        guard var slot = ctx.slots[slotIndex], let featureIdx = slot.reprogFeatureIndex else { return }
        lock.lock()
        let superseded = activeSession != nil && activeSession !== session
        let wanted = (isEnabled && !session.stopped && activeSession === session) ? desiredDivertedCIDs : []
        lock.unlock()
        guard !superseded else { return }

        var updatedDiverted = slot.currentlyDiverted
        for cid in slot.currentlyDiverted.subtracting(wanted) {
            let pkt = LogitechHIDPPSupport.buildSetCidReportingReport(
                deviceIndex: slotIndex,
                featureIndex: featureIdx,
                cid: cid,
                divert: false
            )
            if Self.sendReportSync(pkt, to: ctx.device) {
                updatedDiverted.remove(cid)
            }
        }

        let newlyWanted = wanted.subtracting(updatedDiverted)
        if !newlyWanted.isEmpty {
            Self.upsertPersistedRecord(PersistedDiversionRecord(
                productName: ctx.productName,
                deviceIndex: slotIndex,
                featureIndex: featureIdx,
                cids: updatedDiverted.union(newlyWanted).sorted()
            ))
        }
        for cid in newlyWanted {
            let pkt = LogitechHIDPPSupport.buildSetCidReportingReport(
                deviceIndex: slotIndex,
                featureIndex: featureIdx,
                cid: cid,
                divert: true
            )
            if Self.sendReportSync(pkt, to: ctx.device) {
                updatedDiverted.insert(cid)
            }
        }
        slot.currentlyDiverted = updatedDiverted
        ctx.slots[slotIndex] = slot
        if updatedDiverted.isEmpty {
            Self.removePersistedRecord(productName: ctx.productName, deviceIndex: slotIndex)
        } else {
            Self.upsertPersistedRecord(PersistedDiversionRecord(
                productName: ctx.productName,
                deviceIndex: slotIndex,
                featureIndex: featureIdx,
                cids: updatedDiverted.sorted()
            ))
        }

        let unionDiverted = session.openDevices.values.reduce(into: Set<UInt16>()) { acc, devCtx in
            for s in devCtx.slots.values { acc.formUnion(s.currentlyDiverted) }
        }
        DispatchQueue.main.async {
            self.divertedCIDs = unionDiverted
        }
    }

    private func restoreAllDevices(in session: HIDLoopSession) {
        // Release any held button state locally first so drags/modifiers never stick on teardown.
        for ctx in session.openDevices.values {
            for (slotIdx, var slot) in ctx.slots {
                if !slot.pressedCIDs.isEmpty {
                    let stuck = slot.pressedCIDs
                    slot.pressedCIDs.removeAll()
                    ctx.slots[slotIdx] = slot
                    for cid in stuck {
                        DispatchQueue.main.async { [weak self] in
                            self?.onDivertedCIDEvent?(cid, false, ctx.productName)
                        }
                    }
                }
            }
        }

        // If a newer HIDLoopSession has already started (e.g. rapid stop-timeout -> restart),
        // do NOT send un-divert packets or erase persisted records owned by the active session.
        lock.lock()
        let supersededByNewerSession = activeSession != nil && activeSession !== session
        lock.unlock()
        if supersededByNewerSession {
            return
        }

        for ctx in session.openDevices.values {
            for (slotIdx, var slot) in ctx.slots {
                guard let featureIdx = slot.reprogFeatureIndex else { continue }
                var remainingCIDs = slot.currentlyDiverted
                for cid in slot.currentlyDiverted {
                    let pkt = LogitechHIDPPSupport.buildSetCidReportingReport(
                        deviceIndex: slotIdx,
                        featureIndex: featureIdx,
                        cid: cid,
                        divert: false
                    )
                    if Self.sendReportSync(pkt, to: ctx.device) {
                        remainingCIDs.remove(cid)
                    }
                }
                slot.currentlyDiverted = remainingCIDs
                slot.pressedCIDs.removeAll()
                ctx.slots[slotIdx] = slot
                // Re-check right before mutating persisted records so a concurrent restart is never clobbered.
                lock.lock()
                let supersededNow = activeSession != nil && activeSession !== session
                lock.unlock()
                guard !supersededNow else { return }
                if remainingCIDs.isEmpty {
                    Self.removePersistedRecord(productName: ctx.productName, deviceIndex: slotIdx)
                } else {
                    Self.upsertPersistedRecord(PersistedDiversionRecord(
                        productName: ctx.productName,
                        deviceIndex: slotIdx,
                        featureIndex: featureIdx,
                        cids: remainingCIDs.sorted()
                    ))
                }
            }
        }
    }

    private func tearDownManager(in session: HIDLoopSession) {
        for ctx in session.openDevices.values {
            ctx.unregisterCallback()
        }
        if let manager = session.hidManager {
            session.hidManager = nil
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        // Release contexts (and their report buffers) ONLY AFTER manager is closed and callbacks unregistered.
        session.openDevices.removeAll()
        publishDevicesSnapshot(in: session)
    }

    @discardableResult
    private static func sendReportSync(_ bytes: [UInt8], to device: IOHIDDevice) -> Bool {
        guard !bytes.isEmpty else { return false }
        let reportID = CFIndex(bytes[0])
        return bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return false }
            return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, reportID, base, buf.count) == kIOReturnSuccess
        }
    }

    // MARK: - Persisted Diversion Undo Store

    private static let persistenceLock = NSLock()

    private static func loadPersistedRecords() -> [PersistedDiversionRecord] {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: diversionUndoKey),
              let decoded = try? JSONDecoder().decode([PersistedDiversionRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func savePersistedRecords(_ records: [PersistedDiversionRecord]) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        if records.isEmpty {
            UserDefaults.standard.removeObject(forKey: diversionUndoKey)
        } else if let encoded = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(encoded, forKey: diversionUndoKey)
        }
    }

    private static func upsertPersistedRecord(_ rec: PersistedDiversionRecord) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        var current: [PersistedDiversionRecord] = []
        if let data = UserDefaults.standard.data(forKey: diversionUndoKey),
           let decoded = try? JSONDecoder().decode([PersistedDiversionRecord].self, from: data) {
            current = decoded
        }
        current.removeAll { $0.productName == rec.productName && $0.deviceIndex == rec.deviceIndex }
        if !rec.cids.isEmpty {
            current.append(rec)
        }
        if current.isEmpty {
            UserDefaults.standard.removeObject(forKey: diversionUndoKey)
        } else if let encoded = try? JSONEncoder().encode(current) {
            UserDefaults.standard.set(encoded, forKey: diversionUndoKey)
        }
    }

    private static func removePersistedRecord(productName: String, deviceIndex: UInt8) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: diversionUndoKey),
              var current = try? JSONDecoder().decode([PersistedDiversionRecord].self, from: data) else {
            return
        }
        current.removeAll { $0.productName == productName && $0.deviceIndex == deviceIndex }
        if current.isEmpty {
            UserDefaults.standard.removeObject(forKey: diversionUndoKey)
        } else if let encoded = try? JSONEncoder().encode(current) {
            UserDefaults.standard.set(encoded, forKey: diversionUndoKey)
        }
    }

    private func publishDevicesSnapshot(in session: HIDLoopSession) {
        lock.lock()
        let isCurrent = (activeSession === session)
        lock.unlock()
        guard isCurrent else { return }
        let list = session.openDevices.values.map { ctx in
            let firstIdx = ctx.slots.values.compactMap(\.reprogFeatureIndex).first
            return ConnectedLogitechDevice(
                id: ctx.id,
                productName: ctx.productName,
                transport: ctx.transport,
                supportsHIDPP: firstIdx != nil,
                reprogFeatureIndex: firstIdx
            )
        }
        DispatchQueue.main.async {
            self.devices = list
        }
    }
}
