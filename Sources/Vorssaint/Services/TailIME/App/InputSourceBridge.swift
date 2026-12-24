import AppKit
import ApplicationServices
import Carbon
import CSystemBridge
import Foundation
import os

/// Background-only warm-up manager for `com.apple.TextInputSwitcher` (fixes macOS 26+ first-press drop
/// when jetsam terminates TextInputSwitcher while idle). Never blocks the CGEventTap thread.
final class InputSwitcherWaker {
    private let queue = DispatchQueue(label: "com.tailime.inputswitcher-waker", qos: .utility)
    private let lock = NSLock()
    private var _isRunning = false
    private var lastKickstartAt: TimeInterval = 0
    private var isWarmLoopActive = false
    private var needsUrgentKickstart = false
    private var backgroundPollUntil: TimeInterval = 0
    private var nextWaiterID: UInt64 = 0
    private var pendingWaiters: [UInt64: (timer: DispatchWorkItem, completion: (Bool) -> Void)] = [:]

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRunning
    }

    var isMacOS26OrLater: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        )
    }

    func checkAndWarmAsync(force: Bool = false) {
        queue.async { [weak self] in
            self?.triggerBackgroundWarm(force: force)
        }
    }

    /// Ensures `com.apple.TextInputSwitcher` is alive before posting a fallback native hotkey pulse.
    /// - Fast path (already running): invokes `completion(true)` synchronously with 0ms delay.
    /// - Cold path (jetsam-killed on macOS 26+): kickstarts `TextInputSwitcher` non-blockingly off-main
    ///   and guards the waiter with an independent main-queue deadline timer so completion is bounded
    ///   on the main run loop by `timeout` even if `queue` or `launchctl` stalls.
    func ensureWarmAsync(timeout: TimeInterval = 0.180, completion: @escaping (Bool) -> Void) {
        if tailime_mach_service_exists("com.apple.inputswitcher.running") {
            lock.lock()
            _isRunning = true
            lock.unlock()
            completion(true)
            return
        }
        guard isMacOS26OrLater && tailime_mach_service_exists("com.apple.inputswitcher.startup") else {
            lock.lock()
            _isRunning = false
            lock.unlock()
            completion(false)
            return
        }

        let clampedTimeout = max(0.02, timeout)
        let waiterID: UInt64
        lock.lock()
        nextWaiterID &+= 1
        waiterID = nextWaiterID
        lock.unlock()

        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var expiredCompletion: ((Bool) -> Void)?
            self.lock.lock()
            if let entry = self.pendingWaiters.removeValue(forKey: waiterID) {
                expiredCompletion = entry.completion
            }
            self.lock.unlock()
            expiredCompletion?(false)
        }

        let shouldStartLoop: Bool
        lock.lock()
        _isRunning = false
        needsUrgentKickstart = true
        pendingWaiters[waiterID] = (timer: timeoutWork, completion: completion)
        if isWarmLoopActive {
            shouldStartLoop = false
        } else {
            isWarmLoopActive = true
            shouldStartLoop = true
        }
        lock.unlock()

        DispatchQueue.main.asyncAfter(deadline: .now() + clampedTimeout, execute: timeoutWork)

        if shouldStartLoop {
            queue.async { [weak self] in
                self?.runCoalescedWarmLoop(kickstartCooldown: 1.5)
            }
        }
    }

    private func triggerBackgroundWarm(force: Bool) {
        if tailime_mach_service_exists("com.apple.inputswitcher.running") {
            lock.lock()
            _isRunning = true
            lock.unlock()
            return
        }
        guard isMacOS26OrLater && tailime_mach_service_exists("com.apple.inputswitcher.startup") else {
            lock.lock()
            _isRunning = false
            lock.unlock()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let shouldStartLoop: Bool
        lock.lock()
        _isRunning = false
        backgroundPollUntil = max(backgroundPollUntil, now + 0.40)
        if force {
            needsUrgentKickstart = true
        }
        if isWarmLoopActive {
            shouldStartLoop = false
        } else {
            isWarmLoopActive = true
            shouldStartLoop = true
        }
        lock.unlock()

        if shouldStartLoop {
            runCoalescedWarmLoop(kickstartCooldown: force ? 1.5 : 10.0)
        }
    }

    private func kickstartIfAllowed(cooldown: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let shouldKick = (now - lastKickstartAt) >= cooldown
        if shouldKick {
            lastKickstartAt = now
        }
        lock.unlock()
        guard shouldKick else { return }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["kickstart", "gui/\(getuid())/com.apple.TextInputSwitcher"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            // Reap off the warm-waiter loop so waiter deadlines and early Mach port detection
            // never stall on `launchctl`'s CLI teardown.
            DispatchQueue.global(qos: .background).async {
                task.waitUntilExit()
            }
        } catch {
            // Best-effort kickstart; independent main-queue timers expire waiters cleanly at deadline.
        }
    }

    private func runCoalescedWarmLoop(kickstartCooldown: TimeInterval) {
        lock.lock()
        let urgentAtStart = needsUrgentKickstart
        needsUrgentKickstart = false
        lock.unlock()
        kickstartIfAllowed(cooldown: urgentAtStart ? 1.5 : kickstartCooldown)

        while true {
            let running = tailime_mach_service_exists("com.apple.inputswitcher.running")
            let now = ProcessInfo.processInfo.systemUptime
            var toNotify: [(DispatchWorkItem, (Bool) -> Void)] = []
            var keepLooping = true
            var urgentKick = false

            lock.lock()
            if running {
                _isRunning = true
                toNotify = pendingWaiters.values.map { ($0.timer, $0.completion) }
                pendingWaiters.removeAll()
                backgroundPollUntil = 0
                needsUrgentKickstart = false
                isWarmLoopActive = false
                keepLooping = false
            } else if pendingWaiters.isEmpty && now >= backgroundPollUntil {
                needsUrgentKickstart = false
                isWarmLoopActive = false
                keepLooping = false
            } else if needsUrgentKickstart {
                needsUrgentKickstart = false
                urgentKick = true
            }
            lock.unlock()

            if !toNotify.isEmpty {
                DispatchQueue.main.async {
                    for (timer, callback) in toNotify {
                        timer.cancel()
                        callback(true)
                    }
                }
            }
            if !keepLooping {
                return
            }
            if urgentKick {
                kickstartIfAllowed(cooldown: 1.5)
            }
            usleep(8_000)
        }
    }
}

/// Runtime-resolved TSM port helper (benchmarked from `laishulu/macism`, extended with ViewBridge
/// out-of-process Save/Open panel targeting mirroring Apple's `TextInputMenuAgent`).
/// Sends message ID 7 directly to the active typing process's `com.apple.tsm.portname`,
/// including out-of-process `com.apple.appkit.xpc.openAndSavePanelService` ViewBridge sheets.
enum TSMDirectBridge {
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let ipcQueue = DispatchQueue(label: "com.tailime.tsm-direct", qos: .userInteractive)
    private static let kLSDefaultSessionID: Int32 = -2

    private static let coreServicesHandle = dlopen(
        "/System/Library/Frameworks/CoreServices.framework/CoreServices",
        RTLD_LAZY
    )
    private static let skyLightHandle = dlopen(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        RTLD_LAZY
    )

    private typealias KeyFocusFn = @convention(c) (
        UnsafeMutablePointer<ProcessSerialNumber>,
        UnsafeMutablePointer<DarwinBoolean>
    ) -> Int32
    private typealias PSNToPIDFn = @convention(c) (
        UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>
    ) -> OSStatus
    private typealias RemotePortFn = @convention(c) (
        CFAllocator?, CFString, pid_t
    ) -> Unmanaged<CFMessagePort>?
    private typealias FlattenFn = @convention(c) (
        TISInputSource, UnsafeMutablePointer<Unmanaged<AnyObject>?>
    ) -> DarwinBoolean
    private typealias LSASNCreateWithPidFn = @convention(c) (
        CFAllocator?, pid_t
    ) -> Unmanaged<CFTypeRef>?
    private typealias LSCopyAppInfoItemFn = @convention(c) (
        Int32, CFTypeRef, CFString
    ) -> Unmanaged<CFTypeRef>?
    private typealias SLSMainConnectionIDFn = @convention(c) () -> Int32
    private typealias SLPSGetTypingFocusProcessFn = @convention(c) () -> pid_t

    private static func sym<T>(_ name: String, _: T.Type, handle: UnsafeMutableRawPointer? = rtldDefault) -> T? {
        guard let ptr = dlsym(handle, name) else { return nil }
        return unsafeBitCast(ptr, to: T.self)
    }

    private static let keyFocusFn: KeyFocusFn? = sym("CPSGetKeyFocusProcess", KeyFocusFn.self)
    private static let psnToPIDFn: PSNToPIDFn? = sym("GetProcessPID", PSNToPIDFn.self)
    private static let remotePortFn: RemotePortFn? = sym("CFMessagePortCreatePerProcessRemote", RemotePortFn.self)
    private static let flattenFn: FlattenFn? = sym("_CreateFlattenedInputSource", FlattenFn.self)
    private static let lsASNCreateWithPidFn: LSASNCreateWithPidFn? = coreServicesHandle.flatMap {
        sym("_LSASNCreateWithPid", LSASNCreateWithPidFn.self, handle: $0)
    }
    private static let lsCopyAppInfoItemFn: LSCopyAppInfoItemFn? = coreServicesHandle.flatMap {
        sym("_LSCopyApplicationInformationItem", LSCopyAppInfoItemFn.self, handle: $0)
    }
    private static let slsMainConnectionIDFn: SLSMainConnectionIDFn? = skyLightHandle.flatMap {
        sym("SLSMainConnectionID", SLSMainConnectionIDFn.self, handle: $0)
    }
    private static let slpsGetTypingFocusProcessFn: SLPSGetTypingFocusProcessFn? = skyLightHandle.flatMap {
        sym("SLPSGetTypingFocusProcess", SLPSGetTypingFocusProcessFn.self, handle: $0)
    }
    private static let ensureSkyLightConnectionOnce: Bool = {
        _ = slsMainConnectionIDFn?()
        return true
    }()

    private struct LSProcessMeta {
        let hasViewBridgeService: Bool
        let bundleID: String?
        let proxiedViewBridgePID: pid_t?
    }

    private static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    private static func launchServicesMeta(forPID pid: pid_t, selfPID: pid_t) -> LSProcessMeta {
        guard pid > 0,
              let createASN = lsASNCreateWithPidFn,
              let copyItem = lsCopyAppInfoItemFn,
              let asn = createASN(nil, pid)?.takeRetainedValue() else {
            return LSProcessMeta(hasViewBridgeService: false, bundleID: nil, proxiedViewBridgePID: nil)
        }
        let hasVB = copyItem(kLSDefaultSessionID, asn, "ViewBridgeService" as CFString)?.takeRetainedValue() != nil
        let bundleID = copyItem(kLSDefaultSessionID, asn, "CFBundleIdentifier" as CFString)?.takeRetainedValue() as? String

        var proxiedPID: pid_t?
        if let proxiedASN = copyItem(
            kLSDefaultSessionID,
            asn,
            "ViewBridgeMostRecentlyProxiedKeyboardEventsForViewService" as CFString
        )?.takeRetainedValue() {
            let servicePID = (copyItem(kLSDefaultSessionID, proxiedASN, "pid" as CFString)?.takeRetainedValue() as? NSNumber)?.int32Value ?? 0
            let serviceBundle = copyItem(kLSDefaultSessionID, proxiedASN, "CFBundleIdentifier" as CFString)?.takeRetainedValue() as? String
            if servicePID > 0,
               servicePID != selfPID,
               servicePID != pid,
               isProcessAlive(servicePID),
               !FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: serviceBundle) {
                proxiedPID = servicePID
            }
        }
        return LSProcessMeta(hasViewBridgeService: hasVB, bundleID: bundleID, proxiedViewBridgePID: proxiedPID)
    }

    private static func currentKeyFocusPID() -> pid_t? {
        guard let keyFocus = keyFocusFn, let psnToPID = psnToPIDFn else { return nil }
        var psn = ProcessSerialNumber()
        var ignored: DarwinBoolean = false
        var pid: pid_t = -1
        if keyFocus(&psn, &ignored) == 0, psnToPID(&psn, &pid) == noErr, isProcessAlive(pid) {
            return pid
        }
        return nil
    }

    private static func currentTypingFocusPID() -> pid_t? {
        _ = ensureSkyLightConnectionOnce
        guard let fn = slpsGetTypingFocusProcessFn else { return nil }
        let pid = fn()
        return isProcessAlive(pid) ? pid : nil
    }

    private static func currentAXFocusedPIDOffMain() -> pid_t? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.015)
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard err == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeDowncast(focusedRef, to: AXUIElement.self)
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, isProcessAlive(pid) else { return nil }
        return pid
    }

    /// Corroborates whether `hostPID` currently displays an active sheet, dialog, or modal window.
    /// Called off-main ONLY when LaunchServices reports a proxied ViewBridge service so stale proxy
    /// entries are rejected even if `kAXFocusedUIElementAttribute` returned nil, hostPID, or another PID.
    /// Sets an explicit 15ms messaging timeout on BOTH `appElem` and every retrieved window element.
    private static func hostSheetCorroborationOffMain(hostPID: pid_t) -> HostSheetCorroboration {
        guard hostPID > 0, AXIsProcessTrusted() else { return .unavailable }
        let appElem = AXUIElementCreateApplication(hostPID)
        AXUIElementSetMessagingTimeout(appElem, 0.015)

        func windowIndicatesSheetOrDialog(_ win: AXUIElement) -> Bool {
            AXUIElementSetMessagingTimeout(win, 0.015)
            var sheetsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, "AXSheets" as CFString, &sheetsRef) == .success,
               let sheets = sheetsRef as? [Any], !sheets.isEmpty {
                return true
            }
            var roleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXRoleAttribute as CFString, &roleRef) == .success,
               let role = roleRef as? String, role == "AXSheet" {
                return true
            }
            var subroleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               let subrole = subroleRef as? String,
               subrole == (kAXDialogSubrole as String)
                   || subrole == (kAXSystemDialogSubrole as String)
                   || subrole == "AXSheet" {
                return true
            }
            var modalRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXModalAttribute as CFString, &modalRef) == .success,
               let isModal = modalRef as? Bool, isModal {
                return true
            }
            return false
        }

        var inspectedAnyWindow = false
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, attr as CFString, &winRef) == .success,
               let winRef, CFGetTypeID(winRef) == AXUIElementGetTypeID() {
                inspectedAnyWindow = true
                let win = unsafeDowncast(winRef, to: AXUIElement.self)
                if windowIndicatesSheetOrDialog(win) {
                    return .confirmedSheetOrDialog
                }
            }
        }
        return inspectedAnyWindow ? .confirmedNoSheet : .unavailable
    }

    /// LaunchServices check for an active out-of-process ViewBridge keyboard proxy
    /// (such as `com.apple.appkit.xpc.openAndSavePanelService`) hosted by `hostPID`.
    /// Called only on the `alreadyAtTarget` fast-path guard so normal toggles incur zero main-thread LS IPC.
    static func quickViewBridgeServicePID(forHostPID hostPID: pid_t) -> pid_t {
        guard hostPID > 0 else { return 0 }
        return launchServicesMeta(forPID: hostPID, selfPID: getpid()).proxiedViewBridgePID ?? 0
    }

    private static func resolveFocusTargetsOffMain(
        frontmostPID: pid_t?,
        keyFocusPID: pid_t?,
        selfPID: pid_t
    ) -> ResolvedFocusTargets {
        let typingPID = currentTypingFocusPID()
        let axPID = currentAXFocusedPIDOffMain()

        // Query LaunchServices' authoritative ViewBridge keyboard proxy across host candidates.
        var proxiedVBPID: pid_t?
        var hostCandidates: [pid_t] = []
        for pid in [typingPID, keyFocusPID, frontmostPID] {
            if let pid, pid > 0, !hostCandidates.contains(pid) {
                hostCandidates.append(pid)
            }
        }
        var metaCache: [pid_t: LSProcessMeta] = [:]
        func cachedMeta(for pid: pid_t) -> LSProcessMeta {
            if let existing = metaCache[pid] { return existing }
            let fetched = launchServicesMeta(forPID: pid, selfPID: selfPID)
            metaCache[pid] = fetched
            return fetched
        }
        var proxiedHostPID: pid_t?
        for host in hostCandidates {
            if let vb = cachedMeta(for: host).proxiedViewBridgePID {
                proxiedVBPID = vb
                proxiedHostPID = host
                break
            }
        }

        // Only inspect AX / SkyLight PIDs in LaunchServices when they differ from frontmostPID.
        var isAXEligibleVB = false
        var isAXExcluded = false
        if let ax = axPID, ax != selfPID, ax != frontmostPID {
            let meta = cachedMeta(for: ax)
            isAXExcluded = FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: meta.bundleID)
            isAXEligibleVB = FocusTargetResolutionPolicy.isEligibleViewBridgeTarget(
                hasViewBridgeServiceAttribute: meta.hasViewBridgeService,
                bundleID: meta.bundleID
            )
        }

        var isTypingEligibleVB = false
        var isTypingExcluded = false
        if let tp = typingPID, tp != selfPID, tp != frontmostPID {
            let meta = cachedMeta(for: tp)
            isTypingExcluded = FocusTargetResolutionPolicy.isExcludedViewBridgeHelper(bundleID: meta.bundleID)
            isTypingEligibleVB = FocusTargetResolutionPolicy.isEligibleViewBridgeTarget(
                hasViewBridgeServiceAttribute: meta.hasViewBridgeService,
                bundleID: meta.bundleID
            )
        }

        // Corroborate a LaunchServices proxy with bounded off-main AX window inspection whenever a proxy
        // is present and AX did not already directly identify an eligible ViewBridge service process.
        var sheetCorroboration: HostSheetCorroboration = .unavailable
        if proxiedVBPID != nil && !isAXEligibleVB {
            let hostToProbe = frontmostPID ?? proxiedHostPID ?? 0
            if hostToProbe > 0 {
                sheetCorroboration = hostSheetCorroborationOffMain(hostPID: hostToProbe)
            }
        }

        return FocusTargetResolutionPolicy.resolve(
            proxiedViewBridgePID: proxiedVBPID,
            axFocusedPID: axPID,
            isAXFocusedEligibleViewBridge: isAXEligibleVB,
            isAXFocusedExcludedHelper: isAXExcluded,
            hostSheetCorroboration: sheetCorroboration,
            typingFocusPID: typingPID,
            isTypingFocusEligibleViewBridge: isTypingEligibleVB,
            isTypingFocusExcludedHelper: isTypingExcluded,
            keyFocusPID: keyFocusPID,
            frontmostPID: frontmostPID,
            selfPID: selfPID
        )
    }

    /// Returns true when the private TSM per-process port symbols resolved successfully at runtime.
    static var isAvailable: Bool {
        remotePortFn != nil && flattenFn != nil
    }

    private static func sendSelectRequest(_ data: CFData, toPID pid: pid_t, remotePort: RemotePortFn) -> Bool {
        guard let port = remotePort(nil, "com.apple.tsm.portname" as CFString, pid)?.takeRetainedValue() else {
            return false
        }
        var reply: Unmanaged<CFData>?
        // 20ms send + 40ms receive CFMessagePortSendRequest API timeouts (<= 60ms budget per PID; typical reply 4-9ms).
        let status = CFMessagePortSendRequest(
            port, 7, data, 0.02, 0.04, CFRunLoopMode.defaultMode.rawValue, &reply
        )
        guard status == kCFMessagePortSuccess else { return false }

        if let replyData = reply?.takeRetainedValue(),
           let dict = CFPropertyListCreateWithData(nil, replyData, 0, nil, nil)?.takeRetainedValue() as? [String: Any],
           let error = dict["tsmInputModeReplyToServerErrorKey"] as? Int,
           error != 0 {
            return false
        }
        return true
    }

    typealias DirectOutcome = TSMDirectOutcome

    struct DirectResult: Equatable, Sendable {
        let outcome: DirectOutcome
        let effectivePID: pid_t
        let isViewBridgeSheet: Bool
    }

    /// Asynchronously asks the currently focused app (or out-of-process ViewBridge Save/Open panel)
    /// to switch directly to `source` via `com.apple.tsm.portname`.
    /// All Carbon/AppKit work (`TISInputSource`, `_CreateFlattenedInputSource`, `NSWorkspace`) runs on
    /// the calling main thread, while AX/LaunchServices/SkyLight focus resolution and `CFMessagePortSendRequest`
    /// IPC run off-main on a `.userInteractive` serial queue. `isCurrent` is polled before each send so
    /// superseded or timed-out switches abort immediately instead of inverting a newer switch request.
    static func selectInFocusedAppAsync(
        _ source: TISInputSource,
        isCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping (DirectResult) -> Void
    ) {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let fallbackEffective = frontPID ?? 0
        guard let remotePort = remotePortFn,
              let flatten = flattenFn else {
            completion(DirectResult(outcome: .failed, effectivePID: fallbackEffective, isViewBridgeSheet: false))
            return
        }

        let selfPID = getpid()
        let keyPID = currentKeyFocusPID()

        var flatRef: Unmanaged<AnyObject>?
        guard flatten(source, &flatRef).boolValue,
              let flat = flatRef?.takeRetainedValue() else {
            completion(DirectResult(outcome: .failed, effectivePID: fallbackEffective, isViewBridgeSheet: false))
            return
        }

        let request = ["tsmInputSourceSelectedInpSrcKey": flat] as CFDictionary
        guard let cfData = CFPropertyListCreateData(nil, request, .xmlFormat_v1_0, 0, nil)?.takeRetainedValue() else {
            completion(DirectResult(outcome: .failed, effectivePID: fallbackEffective, isViewBridgeSheet: false))
            return
        }
        let payload = cfData as Data

        ipcQueue.async {
            guard isCurrent() else {
                DispatchQueue.main.async {
                    completion(DirectResult(outcome: .failed, effectivePID: fallbackEffective, isViewBridgeSheet: false))
                }
                return
            }

            let resolved = resolveFocusTargetsOffMain(
                frontmostPID: frontPID,
                keyFocusPID: keyPID,
                selfPID: selfPID
            )
            guard !resolved.candidatePIDs.isEmpty else {
                let outcome = TSMDirectResultPolicy.evaluate(resolved: resolved, succeededPIDs: [])
                DispatchQueue.main.async {
                    completion(DirectResult(
                        outcome: outcome,
                        effectivePID: resolved.effectivePID,
                        isViewBridgeSheet: resolved.isViewBridgeSheet
                    ))
                }
                return
            }

            let bridged = payload as CFData
            var succeededPIDs = Set<Int32>()
            for pid in resolved.candidatePIDs {
                guard isCurrent() else { break }
                if sendSelectRequest(bridged, toPID: pid, remotePort: remotePort) {
                    succeededPIDs.insert(pid)
                }
            }
            let outcome = TSMDirectResultPolicy.evaluate(resolved: resolved, succeededPIDs: succeededPIDs)
            DispatchQueue.main.async {
                completion(DirectResult(
                    outcome: outcome,
                    effectivePID: resolved.effectivePID,
                    isViewBridgeSheet: resolved.isViewBridgeSheet
                ))
            }
        }
    }
}

struct InputSourceInfo: Equatable {
    let id: String
    let localizedName: String
    let language: InputLanguage
    let isKeyboardLayout: Bool
}

/// Invisible 1x1 `NSTextView` subclass used solely to trigger `KIM_Extension` `Activate Server`
/// during offscreen Zombie/Detached Korean self-healing. Silently drops any stray key/text events
/// as defense-in-depth behind `HoldGate` so typing can never accumulate in the hidden window.
private final class SilentHealTextView: NSTextView {
    override func keyDown(with event: NSEvent) {}
    override func insertText(_ string: Any, replacementRange: NSRange) {}
    override func doCommand(by selector: Selector) {}
}

/// Ultra-snappy local input source engine.
/// Combines:
/// 1. Native Symbolic Hotkey 60/61 atomic `keyDown+keyUp` pulse (`CGEventSource(.privateState)`) on local apps
///    for zero-delay Hangul syllable commit & switching
/// 2. Background `TextInputSwitcher` keep-warm on macOS 26+
/// 3. Verification via `kTISNotifySelectedKeyboardInputSourceChanged` with automatic fallback to `TSMDirectBridge` / `TISSelectInputSource`
/// 4. Safe direct TIS/TSM switching (NEVER firing global hotkey pulses) when a Remote Desktop client is focused!
final class LocalSwitchEngine {
    let syntheticMarker: Int64
    let switcherWaker = InputSwitcherWaker()

    private struct PendingSwitch {
        let gen: UInt64
        let targetLang: InputLanguage?
        let wasPreviouslyKorean: Bool
        let overrideCountBefore: Int
        var effectiveFocusPID: pid_t
        var isViewBridgeSheet: Bool
        var directOutcome: TSMDirectOutcome?
        var focusResolutionTimedOut: Bool
        var recoveredViaPulse: Bool
        let forceVerifyActivation: Bool
        let completion: ((InputSourceInfo?) -> Void)?
    }

    private var lastPulseAt: TimeInterval = 0
    private let minPulseInterval: TimeInterval = 0.025 // 25ms coalescing guard
    private var hotkeysSnapshot: InputSourceHotkeysSnapshot
    private var lastKoreanSourceID: String?
    private var lastEnglishSourceID: String?
    private var pendingVerificationWork: DispatchWorkItem?
    private var pendingSwitchCompletion: PendingSwitch?
    private let generationTracker = SwitchGenerationTracker()
    private let layoutOverridePasteboard = NSPasteboard(name: NSPasteboard.Name("AppleKeyboardLayoutOverridePasteboard"))
    private var lastObservedOverrideCount: Int = 0
    private var verifiedKoreanPID: pid_t = 0
    private var lastResolvedHostPID: pid_t = 0
    private var lastResolvedEffectivePID: pid_t = 0
    private(set) var lastKoreanSwitchHealthy: Bool = true
    private(set) var lastSwitchHealthy: Bool = true
    private var transientHealWindow: NSWindow?
    private var transientHealTextView: NSTextView?
    private var transientHealPrevFront: NSRunningApplication?
    private var transientHealGen: UInt64 = 0
    private var isPerformingTransientHeal = false
    private var lastTransientHealAt: TimeInterval = 0

    var hasPendingSwitch: Bool {
        pendingSwitchCompletion != nil || isPerformingTransientHeal
    }

    var onInputSourceChanged: ((InputSourceInfo) -> Void)?
    /// Called right before transient offscreen focus handoff so the owner can suppress
    /// `AppAutoSwitch` and synchronously extend HID/Session HoldGates past the heal duration.
    /// Must return `true` only once HoldGates are confirmed armed; returning `false` aborts the heal
    /// before any hidden window is activated.
    var onWillPerformTransientHeal: ((String) -> Bool)?
    /// Called when transient offscreen focus handoff finishes or aborts (`discardBuffered == true`
    /// when the user switched to a third app mid-heal so buffered typing never leaks into it).
    var onDidFinishTransientHeal: ((Bool) -> Void)?
    /// Optional predicate returning `false` when transient focus handoff must not run
    /// (e.g. while focused on a Remote Desktop viewer session).
    var shouldAllowTransientHeal: (() -> Bool)?

    init(syntheticMarker: Int64) {
        self.syntheticMarker = syntheticMarker
        self.hotkeysSnapshot = SymbolicHotkeysParser.readSystem()
        self.lastObservedOverrideCount = layoutOverridePasteboard.changeCount
        refreshSourceMemory()
        switcherWaker.checkAndWarmAsync(force: true)
    }

    var currentHotkeys: InputSourceHotkeysSnapshot {
        hotkeysSnapshot
    }

    func reloadSystemHotkeys() -> InputSourceHotkeysSnapshot {
        hotkeysSnapshot = SymbolicHotkeysParser.readSystem()
        return hotkeysSnapshot
    }

    private var inputSourceObserver: NSObjectProtocol?
    private var workspaceActivateObserver: NSObjectProtocol?

    func startObservingInputSourceNotifications() {
        stopObservingInputSourceNotifications()
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemInputSourceNotification()
        }
        workspaceActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let self,
                  let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            if self.isPerformingTransientHeal {
                // If the user explicitly switched to a third app mid-heal, abort immediately
                // without stealing focus back to the previous app!
                if pid != getpid(), pid != self.transientHealPrevFront?.processIdentifier {
                    let abortedGen = self.transientHealGen
                    self.verifiedKoreanPID = 0
                    self.lastKoreanSwitchHealthy = false
                    self.cancelActiveTransientHealIfNeeded(restoreFocus: false, discardBuffered: true)
                    self.completePendingSwitch(expectedGeneration: abortedGen, info: self.currentInputSource())
                }
                return
            }
            if pid != getpid(), pid != self.verifiedKoreanPID {
                self.verifiedKoreanPID = 0
            }
            if pid != getpid() {
                self.lastResolvedHostPID = 0
                self.lastResolvedEffectivePID = 0
            }
        }
    }

    func stopObservingInputSourceNotifications() {
        if let obs = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            inputSourceObserver = nil
        }
        if let obs = workspaceActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            workspaceActivateObserver = nil
        }
        cancelActiveTransientHealIfNeeded(restoreFocus: true, discardBuffered: false)
    }

    private func cancelActiveTransientHealIfNeeded(restoreFocus: Bool = true, discardBuffered: Bool = false) {
        guard isPerformingTransientHeal else { return }
        isPerformingTransientHeal = false
        transientHealGen = 0
        transientHealWindow?.makeFirstResponder(nil)
        transientHealWindow?.orderOut(nil)
        let restoreTarget = transientHealPrevFront
        transientHealPrevFront = nil
        if restoreFocus,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            restoreTarget?.activate(options: [])
        }
        onDidFinishTransientHeal?(discardBuffered)
    }

    private func completePendingSwitch(expectedGeneration gen: UInt64, info: InputSourceInfo?) {
        guard generationTracker.isCurrent(gen),
              let pending = pendingSwitchCompletion,
              pending.gen == gen else {
            return
        }
        pendingSwitchCompletion = nil
        pendingVerificationWork?.cancel()
        pendingVerificationWork = nil
        pending.completion?(info)
    }

    private func handleSystemInputSourceNotification() {
        // Never resolve pending switches, flush HoldGate, or record foreground app state
        // while the invisible offscreen Zombie-Korean heal window is active.
        guard !isPerformingTransientHeal else { return }
        guard let info = currentInputSource() else { return }
        rememberSource(info)
        let currentOverrideCount = layoutOverridePasteboard.changeCount
        let overrideAdvancedExternally = (currentOverrideCount != lastObservedOverrideCount)
        lastObservedOverrideCount = currentOverrideCount
        let pendingBlocksExternalHealth: Bool
        if let pending = pendingSwitchCompletion, generationTracker.isCurrent(pending.gen) {
            pendingBlocksExternalHealth = (pending.isViewBridgeSheet || pending.focusResolutionTimedOut)
                && pending.directOutcome == .failed
                && !pending.recoveredViaPulse
        } else {
            pendingBlocksExternalHealth = false
        }

        if overrideAdvancedExternally,
           !pendingBlocksExternalHealth,
           info.language == .korean,
           !KoreanLayoutHealthPolicy.isZombieKorean(inputSourceID: info.id, layoutID: currentKeyboardLayoutID()) {
            let effectivePID: pid_t
            if let pending = pendingSwitchCompletion,
               generationTracker.isCurrent(pending.gen),
               pending.effectiveFocusPID > 0 {
                effectivePID = pending.effectiveFocusPID
            } else if let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier, frontPID > 0 {
                effectivePID = (lastResolvedHostPID == frontPID && lastResolvedEffectivePID > 0)
                    ? lastResolvedEffectivePID
                    : frontPID
            } else {
                effectivePID = 0
            }
            if effectivePID > 0 && effectivePID != getpid() {
                verifiedKoreanPID = effectivePID
            }
        }
        if let pending = pendingSwitchCompletion,
           generationTracker.isCurrent(pending.gen) {
            if pendingBlocksExternalHealth {
                return
            }
            let ready: Bool
            if let targetLang = pending.targetLang {
                ready = isSourceHealthyForPending(
                    info,
                    targetLang: targetLang,
                    wasPreviouslyKorean: pending.wasPreviouslyKorean,
                    overrideCountBefore: pending.overrideCountBefore,
                    effectiveFocusPID: pending.effectiveFocusPID,
                    forceVerifyActivation: pending.forceVerifyActivation
                )
            } else {
                ready = !KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: info.id,
                    layoutID: currentKeyboardLayoutID()
                )
            }
            if ready {
                lastSwitchHealthy = true
                if pending.targetLang == .korean || info.language == .korean {
                    lastKoreanSwitchHealthy = true
                }
                completePendingSwitch(expectedGeneration: pending.gen, info: info)
            } else {
                // Pending switch is still settling or in Zombie/Detached Korean state awaiting self-heal;
                // hold off on `onInputSourceChanged` so HoldGate does not flush prematurely.
                return
            }
        }
        onInputSourceChanged?(info)
    }

    private func rememberSource(_ info: InputSourceInfo) {
        switch info.language {
        case .korean: lastKoreanSourceID = info.id
        case .english: lastEnglishSourceID = info.id
        case .other: break
        }
    }

    func refreshSourceMemory() {
        if let cur = currentInputSource() {
            rememberSource(cur)
        }
    }

    func currentInputSource() -> InputSourceInfo? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return describe(src)
    }

    func currentKeyboardLayoutID() -> String? {
        guard let layout = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return stringProperty(layout, kTISPropertyInputSourceID)
    }

    var isCurrentSourceZombieKorean: Bool {
        KoreanLayoutHealthPolicy.isZombieKorean(
            inputSourceID: currentInputSource()?.id,
            layoutID: currentKeyboardLayoutID()
        )
    }

    private func isSourceHealthyForTarget(_ info: InputSourceInfo?, targetLang: InputLanguage) -> Bool {
        guard let info, info.language == targetLang else { return false }
        if targetLang == .korean {
            return !KoreanLayoutHealthPolicy.isZombieKorean(
                inputSourceID: info.id,
                layoutID: currentKeyboardLayoutID()
            )
        }
        return true
    }

    private func isSourceHealthyForPending(
        _ info: InputSourceInfo?,
        targetLang: InputLanguage,
        wasPreviouslyKorean: Bool,
        overrideCountBefore: Int,
        effectiveFocusPID: pid_t,
        forceVerifyActivation: Bool
    ) -> Bool {
        guard let info, info.language == targetLang else { return false }
        guard targetLang == .korean else { return true }
        let overrideChanged = (layoutOverridePasteboard.changeCount != overrideCountBefore)
        let needsHeal = KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
            inputSourceID: info.id,
            layoutID: currentKeyboardLayoutID(),
            wasPreviouslyKorean: wasPreviouslyKorean,
            overrideChanged: overrideChanged,
            frontmostPID: effectiveFocusPID,
            verifiedKoreanPID: verifiedKoreanPID,
            forceVerifyActivation: forceVerifyActivation
        )
        if !needsHeal && overrideChanged && effectiveFocusPID > 0 && effectiveFocusPID != getpid() {
            verifiedKoreanPID = effectiveFocusPID
        }
        return !needsHeal
    }

    func enabledKeyboardSources() -> [InputSourceInfo] {
        selectableKeyboardTISSources().compactMap(describe)
    }

    /// Toggles between Korean and English using the fastest reliable path for local typing.
    /// Must be invoked on main thread.
    @discardableResult
    func toggleKoreanEnglish(allowHotkeyPulse: Bool = true, completion: ((InputSourceInfo?) -> Void)? = nil) -> InputLanguage {
        let pendingTarget: InputLanguage?
        if let pending = pendingSwitchCompletion, generationTracker.isCurrent(pending.gen) {
            pendingTarget = pending.targetLang
        } else {
            pendingTarget = nil
        }
        let current = currentInputSource()
        let targetLang = InputSwitchPathPolicy.nextToggleLanguage(
            pendingTarget: pendingTarget,
            currentReported: current?.language
        )
        switchTo(language: targetLang, allowHotkeyPulse: allowHotkeyPulse, completion: completion)
        return targetLang
    }

    /// Preserves macOS's exact native "previous input source" semantics when 3+ input sources are enabled
    /// and the user pressed their native macOS Symbolic Hotkey 60 locally — just firing on keyDown instead of keyUp!
    func pulseNativePreviousSource(completion: ((InputSourceInfo?) -> Void)? = nil) {
        let gen = generationTracker.advance()
        cancelActiveTransientHealIfNeeded()
        pendingVerificationWork?.cancel()
        pendingVerificationWork = nil
        pendingSwitchCompletion = nil

        guard let hotkey = hotkeysSnapshot.preferredPulseHotkey else {
            completion?(currentInputSource())
            return
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let overrideBefore = layoutOverridePasteboard.changeCount
        pendingSwitchCompletion = PendingSwitch(
            gen: gen,
            targetLang: nil,
            wasPreviouslyKorean: KoreanLayoutHealthPolicy.requiresHangulKeyboardLayout(sourceID: currentInputSource()?.id),
            overrideCountBefore: overrideBefore,
            effectiveFocusPID: frontPID,
            isViewBridgeSheet: false,
            directOutcome: nil,
            focusResolutionTimedOut: false,
            recoveredViaPulse: false,
            forceVerifyActivation: false,
            completion: completion
        )
        switcherWaker.ensureWarmAsync(timeout: 0.180) { [weak self] _ in
            guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
            _ = self.postSyntheticHotkeyPulse(hotkey)
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.completePendingSwitch(expectedGeneration: gen, info: self.currentInputSource())
            }
            self.pendingVerificationWork?.cancel()
            self.pendingVerificationWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: work)
        }
    }

    /// Deterministically switches to an absolute target language (`.korean` or `.english`).
    /// Never double-toggles when already on the target language, and always cancels any stale
    /// delayed verification from an earlier switch BEFORE returning.
    ///
    /// Prefers direct per-process TSM IPC (`TSMDirectBridge` -> `com.apple.tsm.portname`, msg ID 7)
    /// targeting out-of-process ViewBridge panels (`openAndSavePanelService`) when active, with
    /// warm-guaranteed `TextInputSwitcher` hotkey pulse fallback and non-disruptive sheet handling.
    func switchTo(
        language targetLang: InputLanguage,
        allowHotkeyPulse: Bool = true,
        forceDirectWhenAtTarget: Bool = false,
        completion: ((InputSourceInfo?) -> Void)? = nil
    ) {
        // Always invalidate any earlier in-flight verification first so rapid toggling never reverts!
        let gen = generationTracker.advance()
        cancelActiveTransientHealIfNeeded()
        pendingVerificationWork?.cancel()
        pendingVerificationWork = nil
        pendingSwitchCompletion = nil

        let current = currentInputSource()
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let wasPreviouslyKorean = KoreanLayoutHealthPolicy.requiresHangulKeyboardLayout(sourceID: current?.id)
        let overrideCountBefore = layoutOverridePasteboard.changeCount
        lastObservedOverrideCount = overrideCountBefore
        lastSwitchHealthy = true
        if targetLang != .korean {
            lastKoreanSwitchHealthy = true
        }

        let hadInFlightDirect = generationTracker.hasInFlightDirectSwitch
        let directAvailable = TSMDirectBridge.isAvailable
        let alreadyAtTarget = isSourceHealthyForTarget(current, targetLang: targetLang)
        // Check LaunchServices for an active ViewBridge proxy on the main thread ONLY when we would
        // otherwise short-circuit `alreadyAtTarget` (normal toggles have `alreadyAtTarget == false`, so
        // they perform 0 main-thread LS/AX IPC and resolve everything off-main on `ipcQueue`).
        let quickVB: pid_t = (alreadyAtTarget && !forceDirectWhenAtTarget && directAvailable)
            ? TSMDirectBridge.quickViewBridgeServicePID(forHostPID: frontPID)
            : 0
        var activeEffectivePID: pid_t = (quickVB > 0) ? quickVB : frontPID
        var activeIsViewBridge: Bool = (quickVB > 0)
        var lastDirectOutcome: TSMDirectOutcome = .succeeded
        var focusResolutionTimedOut = false
        var recoveredViaPulse = false
        let shouldForceDirect = InputSwitchPathPolicy.shouldForceDirectResync(
            forceDirectWhenAtTarget: forceDirectWhenAtTarget,
            directTSMAvailable: directAvailable,
            isViewBridgeSheet: activeIsViewBridge
        )
        let needsInitialHeal = (targetLang == .korean)
            && !activeIsViewBridge
            && current?.language == .korean
            && KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                inputSourceID: current?.id,
                layoutID: currentKeyboardLayoutID(),
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideChanged: false,
                frontmostPID: activeEffectivePID,
                verifiedKoreanPID: verifiedKoreanPID,
                forceVerifyActivation: forceDirectWhenAtTarget
            )
        if let current,
           !shouldForceDirect,
           !needsInitialHeal,
           generationTracker.canShortCircuitAlreadyAtTarget(alreadyAtTarget) {
            lastSwitchHealthy = true
            if targetLang == .korean {
                lastKoreanSwitchHealthy = true
            }
            completion?(current)
            return
        }

        guard let targetTIS = resolveTargetTISSource(for: targetLang) else {
            lastSwitchHealthy = false
            if targetLang == .korean {
                lastKoreanSwitchHealthy = false
            }
            completion?(current)
            return
        }

        let syncPendingOutcomeState: () -> Void = { [weak self] in
            guard let self, var updated = self.pendingSwitchCompletion, updated.gen == gen else { return }
            updated.effectiveFocusPID = activeEffectivePID
            updated.isViewBridgeSheet = activeIsViewBridge
            updated.directOutcome = lastDirectOutcome
            updated.focusResolutionTimedOut = focusResolutionTimedOut
            updated.recoveredViaPulse = recoveredViaPulse
            self.pendingSwitchCompletion = updated
        }

        let isHealthyNow: (InputSourceInfo?) -> Bool = { [weak self] info in
            guard let self else { return false }
            if (activeIsViewBridge || focusResolutionTimedOut) && lastDirectOutcome == .failed && !recoveredViaPulse {
                // Never let an already-matching global TIS state mask a failed ViewBridge or timed-out unresolved direct switch.
                self.lastSwitchHealthy = false
                if targetLang == .korean {
                    self.lastKoreanSwitchHealthy = false
                }
                return false
            }
            let healthy = self.isSourceHealthyForPending(
                info,
                targetLang: targetLang,
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideCountBefore: overrideCountBefore,
                effectiveFocusPID: activeEffectivePID,
                forceVerifyActivation: forceDirectWhenAtTarget
            )
            if healthy {
                self.lastSwitchHealthy = true
                if targetLang == .korean {
                    self.lastKoreanSwitchHealthy = true
                }
            }
            return healthy
        }
        let needsHealNow: (InputSourceInfo?) -> Bool = { [weak self] info in
            guard let self, targetLang == .korean, info?.language == .korean else { return false }
            if (activeIsViewBridge || focusResolutionTimedOut) && lastDirectOutcome == .failed && !recoveredViaPulse {
                return true
            }
            return !self.isSourceHealthyForPending(
                info,
                targetLang: .korean,
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideCountBefore: overrideCountBefore,
                effectiveFocusPID: activeEffectivePID,
                forceVerifyActivation: forceDirectWhenAtTarget
            )
        }
        let computeFinalSwitchHealth: (InputSourceInfo?) -> Bool = { [weak self] info in
            guard let self else { return false }
            if activeIsViewBridge || focusResolutionTimedOut {
                return DirectFallbackPolicy.isSwitchHealthyAfterDirectOutcome(
                    directOutcome: lastDirectOutcome,
                    isViewBridgeSheet: activeIsViewBridge,
                    isFocusResolutionTimedOut: focusResolutionTimedOut,
                    recoveredViaPulse: recoveredViaPulse,
                    targetMatchesCurrent: info?.language == targetLang,
                    isKoreanTarget: targetLang == .korean,
                    isZombieKorean: self.isCurrentSourceZombieKorean
                )
            }
            return isHealthyNow(info)
        }
        let finishOrHealKorean: (InputSourceInfo?) -> Void = { [weak self] info in
            guard let self else { return }
            if activeIsViewBridge || focusResolutionTimedOut {
                // Never run focus-stealing transient heal on an out-of-process ViewBridge Save/Open sheet
                // or when focus-target resolution timed out before ViewBridge status was confirmed.
                let ok = computeFinalSwitchHealth(info)
                self.lastSwitchHealthy = ok
                self.lastKoreanSwitchHealthy = ok
                self.completePendingSwitch(expectedGeneration: gen, info: info)
                if let info { self.onInputSourceChanged?(info) }
                return
            }
            self.healZombieKoreanViaTransientFocus(
                targetTIS: targetTIS,
                expectedGeneration: gen,
                isViewBridgeSheet: activeIsViewBridge,
                isFocusResolutionTimedOut: focusResolutionTimedOut
            )
        }

        let enabledList = selectableKeyboardTISSources()
        let primaryPath = InputSwitchPathPolicy.primaryPath(
            directTSMAvailable: directAvailable,
            allowHotkeyPulse: allowHotkeyPulse,
            hadInFlightDirect: hadInFlightDirect,
            enabledSourceCount: enabledList.count,
            hasPreferredPulseHotkey: hotkeysSnapshot.preferredPulseHotkey != nil,
            alreadyAtTarget: alreadyAtTarget
        )

        if primaryPath == .hotkeyPulse, let hotkey = hotkeysSnapshot.preferredPulseHotkey {
            // Fallback path when runtime TSM symbols are unavailable.
            pendingSwitchCompletion = PendingSwitch(
                gen: gen,
                targetLang: targetLang,
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideCountBefore: overrideCountBefore,
                effectiveFocusPID: activeEffectivePID,
                isViewBridgeSheet: activeIsViewBridge,
                directOutcome: nil,
                focusResolutionTimedOut: false,
                recoveredViaPulse: false,
                forceVerifyActivation: forceDirectWhenAtTarget,
                completion: completion
            )
            switcherWaker.ensureWarmAsync(timeout: 0.180) { [weak self] _ in
                guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                let runDirectTISAfterPulseFailure: () -> Void = {
                    _ = TISSelectInputSource(targetTIS)
                    let afterTISWork = DispatchWorkItem { [weak self] in
                        guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                        let afterInfo = self.currentInputSource()
                        if needsHealNow(afterInfo) {
                            finishOrHealKorean(afterInfo)
                            return
                        }
                        let ok = computeFinalSwitchHealth(afterInfo)
                        self.lastSwitchHealthy = ok
                        if targetLang == .korean {
                            self.lastKoreanSwitchHealthy = ok
                        }
                        self.completePendingSwitch(expectedGeneration: gen, info: afterInfo)
                    }
                    self.pendingVerificationWork?.cancel()
                    self.pendingVerificationWork = afterTISWork
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: afterTISWork)
                }
                if self.postSyntheticHotkeyPulse(hotkey) {
                    let verify = DispatchWorkItem { [weak self] in
                        guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                        let nowInfo = self.currentInputSource()
                        if isHealthyNow(nowInfo) {
                            self.completePendingSwitch(expectedGeneration: gen, info: nowInfo)
                            return
                        }
                        if needsHealNow(nowInfo) {
                            finishOrHealKorean(nowInfo)
                            return
                        }
                        runDirectTISAfterPulseFailure()
                    }
                    self.pendingVerificationWork?.cancel()
                    self.pendingVerificationWork = verify
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.150, execute: verify)
                } else {
                    runDirectTISAfterPulseFailure()
                }
            }
            return
        }

        // Primary deterministic direct TSM path (`com.apple.tsm.portname`, msg ID 7) with
        // out-of-process ViewBridge targeting, warm-guaranteed native hotkey pulse fallback,
        // `TISSelectInputSource`, and Zombie/Detached Korean transient focus self-healing (regular apps only).
        pendingSwitchCompletion = PendingSwitch(
            gen: gen,
            targetLang: targetLang,
            wasPreviouslyKorean: wasPreviouslyKorean,
            overrideCountBefore: overrideCountBefore,
            effectiveFocusPID: activeEffectivePID,
            isViewBridgeSheet: activeIsViewBridge,
            directOutcome: nil,
            focusResolutionTimedOut: false,
            recoveredViaPulse: false,
            forceVerifyActivation: forceDirectWhenAtTarget,
            completion: completion
        )
        let isKeyboardLayout = (describe(targetTIS)?.isKeyboardLayout == true)
        let canFallbackPulse = allowHotkeyPulse
            && !alreadyAtTarget
            && enabledList.count == 2
            && hotkeysSnapshot.preferredPulseHotkey != nil
        let timedOut = OSAllocatedUnfairLock<Bool>(initialState: false)
        var fallbackStarted = false

        let scheduleFallbackWork: (TimeInterval, @escaping () -> Void) -> Void = { [weak self] delay, block in
            guard let self else { return }
            let work = DispatchWorkItem(block: block)
            self.pendingVerificationWork?.cancel()
            self.pendingVerificationWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        let finalizeAndComplete: (InputSourceInfo?) -> Void = { [weak self] info in
            guard let self else { return }
            let ok = computeFinalSwitchHealth(info)
            self.lastSwitchHealthy = ok
            if targetLang == .korean {
                self.lastKoreanSwitchHealthy = ok
            }
            self.completePendingSwitch(expectedGeneration: gen, info: info)
        }

        let runTISFallback: (_ allowTrailingPulse: Bool) -> Void = { [weak self] allowTrailingPulse in
            guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
            _ = TISSelectInputSource(targetTIS)
            scheduleFallbackWork(0.015) { [weak self] in
                guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                let afterTIS = self.currentInputSource()
                if needsHealNow(afterTIS) {
                    finishOrHealKorean(afterTIS)
                    return
                }
                if allowTrailingPulse,
                   afterTIS?.language != targetLang,
                   canFallbackPulse,
                   let hotkey = self.hotkeysSnapshot.preferredPulseHotkey {
                    self.switcherWaker.ensureWarmAsync(timeout: 0.180) { [weak self] _ in
                        guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                        let freshInfo = self.currentInputSource()
                        if isHealthyNow(freshInfo) {
                            self.completePendingSwitch(expectedGeneration: gen, info: freshInfo)
                            return
                        }
                        if needsHealNow(freshInfo) {
                            finishOrHealKorean(freshInfo)
                            return
                        }
                        if freshInfo?.language != targetLang && self.postSyntheticHotkeyPulse(hotkey) {
                            scheduleFallbackWork(0.035) { [weak self] in
                                guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                                let finalAfterPulse = self.currentInputSource()
                                if finalAfterPulse?.language == targetLang {
                                    recoveredViaPulse = true
                                    syncPendingOutcomeState()
                                }
                                if needsHealNow(finalAfterPulse) {
                                    finishOrHealKorean(finalAfterPulse)
                                    return
                                }
                                finalizeAndComplete(finalAfterPulse)
                            }
                            return
                        }
                        finalizeAndComplete(freshInfo)
                    }
                    return
                }
                finalizeAndComplete(afterTIS)
            }
        }

        let finishWithFallback: (_ allowPulseFirst: Bool) -> Void = { [weak self] allowPulseFirst in
            guard let self,
                  !fallbackStarted,
                  self.generationTracker.isCurrent(gen),
                  self.pendingSwitchCompletion?.gen == gen else { return }
            fallbackStarted = true
            self.pendingVerificationWork?.cancel()
            self.pendingVerificationWork = nil

            let nowInfo = self.currentInputSource()
            if isHealthyNow(nowInfo) {
                self.completePendingSwitch(expectedGeneration: gen, info: nowInfo)
                return
            }
            if needsHealNow(nowInfo) {
                finishOrHealKorean(nowInfo)
                return
            }

            if allowPulseFirst,
               canFallbackPulse,
               nowInfo?.language != targetLang,
               let hotkey = self.hotkeysSnapshot.preferredPulseHotkey {
                self.switcherWaker.ensureWarmAsync(timeout: 0.180) { [weak self] _ in
                    guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                    let freshInfo = self.currentInputSource()
                    if isHealthyNow(freshInfo) {
                        self.completePendingSwitch(expectedGeneration: gen, info: freshInfo)
                        return
                    }
                    if needsHealNow(freshInfo) {
                        finishOrHealKorean(freshInfo)
                        return
                    }
                    if freshInfo?.language == targetLang {
                        finalizeAndComplete(freshInfo)
                        return
                    }
                    if self.postSyntheticHotkeyPulse(hotkey) {
                        scheduleFallbackWork(0.050) { [weak self] in
                            guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                            let afterPulse = self.currentInputSource()
                            if afterPulse?.language == targetLang {
                                recoveredViaPulse = true
                                syncPendingOutcomeState()
                            }
                            if isHealthyNow(afterPulse) {
                                self.completePendingSwitch(expectedGeneration: gen, info: afterPulse)
                                return
                            }
                            if needsHealNow(afterPulse) {
                                finishOrHealKorean(afterPulse)
                                return
                            }
                            runTISFallback(false)
                        }
                        return
                    }
                    runTISFallback(false)
                }
                return
            }

            runTISFallback(true)
        }

        // Bounded 160ms hard-cap timer guarantees completion even if a busy helper stalls the off-main TSM IPC queue.
        // Marks `timedOut = true` and `focusResolutionTimedOut = true` so we fail safe: never run focus-stealing
        // transient heal on an unresolved app/sheet and never mask a timed-out direct switch as healthy.
        let hardCap = DispatchWorkItem {
            timedOut.withLock { $0 = true }
            lastDirectOutcome = .failed
            focusResolutionTimedOut = true
            syncPendingOutcomeState()
            let allowPulseOnTimeout = DirectFallbackPolicy.shouldAllowPulseFirstInFallback(
                directOutcome: .failed,
                isKeyboardLayout: isKeyboardLayout,
                isViewBridgeSheet: activeIsViewBridge,
                canFallbackPulse: canFallbackPulse
            )
            finishWithFallback(allowPulseOnTimeout)
        }
        pendingVerificationWork = hardCap
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.160, execute: hardCap)

        selectDirectly(
            targetTIS,
            expectedGeneration: gen,
            canFallbackPulse: canFallbackPulse,
            abortedFlag: timedOut
        ) { [weak self] result in
            guard let self,
                  self.generationTracker.isCurrent(gen),
                  !timedOut.withLock({ $0 }),
                  self.pendingSwitchCompletion?.gen == gen else { return }

            lastDirectOutcome = result.outcome
            if result.effectivePID > 0 {
                activeEffectivePID = result.effectivePID
                self.lastResolvedHostPID = frontPID
                self.lastResolvedEffectivePID = result.effectivePID
            }
            activeIsViewBridge = result.isViewBridgeSheet
            syncPendingOutcomeState()

            let allowPulseFirst = DirectFallbackPolicy.shouldAllowPulseFirstInFallback(
                directOutcome: result.outcome,
                isKeyboardLayout: isKeyboardLayout,
                isViewBridgeSheet: activeIsViewBridge,
                canFallbackPulse: canFallbackPulse
            )

            if result.outcome == .failed && allowPulseFirst {
                // Direct TSM failed (on CJK or an out-of-process ViewBridge sheet):
                // wake TextInputSwitcher and try the native hotkey pulse before touching global TIS.
                finishWithFallback(true)
                return
            }

            if result.outcome == .failed && activeIsViewBridge {
                // Direct TSM failed on a ViewBridge sheet and hotkey pulse cannot run (e.g. alreadyAtTarget):
                // complete with accurate unhealthy status rather than letting global TIS mask failure.
                finishWithFallback(false)
                return
            }

            if isHealthyNow(self.currentInputSource()) {
                // Direct TSM IPC (or in-process self-focused TIS) already landed on healthy targetLang (~4-12ms).
                finishWithFallback(false)
                return
            }
            // Wait briefly for macOS TIS / KIM_Extension Overriding keyboard before running fallback or heal.
            self.pendingVerificationWork?.cancel()
            let directFallback = DispatchWorkItem {
                finishWithFallback(allowPulseFirst)
            }
            self.pendingVerificationWork = directFallback
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: directFallback)
        }
    }

    /// Self-heals macOS "Zombie Korean" (`tis=com.apple.inputmethod.Korean.*` while `layout=ABC/US`
    /// because Electron/Chromium skipped `KIM_Extension`'s `Activate Server` + `Overriding keyboard`).
    /// Runs ONLY when `isCurrentSourceZombieKorean` (or detached KIM_Extension) is confirmed true on
    /// a regular non-ViewBridge app, using an invisible 1x1 offscreen `NSWindow`/`NSTextView` focus
    /// handoff (~44ms) that forces `KIM_Extension` to override the layout to `*Hangul`.
    private func canSafelyContinueTransientHeal(
        isViewBridgeSheet: Bool = false,
        isFocusResolutionTimedOut: Bool = false
    ) -> Bool {
        let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any]
        return TransientHealEligibilityPolicy.shouldAttemptTransientHeal(
            isViewBridgeSheet: isViewBridgeSheet,
            isFocusResolutionTimedOut: isFocusResolutionTimedOut,
            isSecureInput: IsSecureEventInputEnabled(),
            isScreenLocked: RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: sessionDict),
            allowFromOwner: shouldAllowTransientHeal?() ?? true
        )
    }

    private func healZombieKoreanViaTransientFocus(
        targetTIS: TISInputSource,
        expectedGeneration gen: UInt64,
        isViewBridgeSheet: Bool = false,
        isFocusResolutionTimedOut: Bool = false
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard canSafelyContinueTransientHeal(
                  isViewBridgeSheet: isViewBridgeSheet,
                  isFocusResolutionTimedOut: isFocusResolutionTimedOut
              ),
              !isPerformingTransientHeal,
              (now - lastTransientHealAt) >= 0.45,
              let prevFront = NSWorkspace.shared.frontmostApplication,
              prevFront.processIdentifier != getpid(),
              prevFront.activationPolicy == .regular else {
            lastSwitchHealthy = false
            lastKoreanSwitchHealthy = false
            let cur = currentInputSource()
            completePendingSwitch(expectedGeneration: gen, info: cur)
            if let cur { onInputSourceChanged?(cur) }
            return
        }

        guard onWillPerformTransientHeal?(prevFront.bundleIdentifier ?? "") ?? false else {
            lastKoreanSwitchHealthy = false
            let cur = currentInputSource()
            completePendingSwitch(expectedGeneration: gen, info: cur)
            if let cur { onInputSourceChanged?(cur) }
            return
        }

        let overrideBeforeHeal = layoutOverridePasteboard.changeCount
        isPerformingTransientHeal = true
        transientHealGen = gen
        transientHealPrevFront = prevFront
        lastTransientHealAt = now

        let win: NSWindow
        let textView: NSTextView
        if let existingWin = transientHealWindow, let existingTV = transientHealTextView {
            win = existingWin
            textView = existingTV
        } else {
            let newWin = NSWindow(
                contentRect: NSRect(x: -10000, y: -10000, width: 1, height: 1),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            newWin.alphaValue = 0
            newWin.isOpaque = false
            newWin.backgroundColor = .clear
            newWin.hasShadow = false
            newWin.ignoresMouseEvents = true
            newWin.isReleasedWhenClosed = false
            newWin.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            let tv = SilentHealTextView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
            newWin.contentView = tv
            transientHealWindow = newWin
            transientHealTextView = tv
            win = newWin
            textView = tv
        }

        win.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.022) { [weak self] in
            guard let self else {
                win.orderOut(nil)
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                    prevFront.activate(options: [])
                }
                return
            }
            guard self.isPerformingTransientHeal,
                  self.transientHealGen == gen,
                  self.generationTracker.isCurrent(gen) else {
                return
            }
            let ownFront = (NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid())
            guard self.canSafelyContinueTransientHeal(), ownFront else {
                self.lastKoreanSwitchHealthy = false
                let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any]
                let safeToRestore = ownFront
                    && !RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: sessionDict)
                    && (self.shouldAllowTransientHeal?() ?? true)
                self.cancelActiveTransientHealIfNeeded(restoreFocus: safeToRestore, discardBuffered: true)
                self.completePendingSwitch(expectedGeneration: gen, info: self.currentInputSource())
                return
            }
            _ = TISSelectInputSource(targetTIS)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.022) { [weak self] in
                guard let self else {
                    win.orderOut(nil)
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                        prevFront.activate(options: [])
                    }
                    return
                }
                guard self.isPerformingTransientHeal,
                      self.transientHealGen == gen,
                      self.generationTracker.isCurrent(gen) else {
                    return
                }
                win.makeFirstResponder(nil)
                win.orderOut(nil)
                let ownFrontNow = (NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid())
                let stillSafe = self.canSafelyContinueTransientHeal()
                let restoreTarget = self.transientHealPrevFront ?? prevFront
                guard stillSafe, ownFrontNow else {
                    self.isPerformingTransientHeal = false
                    self.transientHealGen = 0
                    self.transientHealPrevFront = nil
                    self.lastKoreanSwitchHealthy = false
                    let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any]
                    if ownFrontNow,
                       !RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: sessionDict),
                       (self.shouldAllowTransientHeal?() ?? true) {
                        restoreTarget.activate(options: [])
                    }
                    self.onDidFinishTransientHeal?(true)
                    self.completePendingSwitch(expectedGeneration: gen, info: self.currentInputSource())
                    return
                }
                // Keep `transientHealPrevFront` intact through the 50ms settle window so
                // `workspaceActivateObserver` recognizes `restoreTarget` re-activating as expected
                // while still immediately aborting if the user activates a 3rd app!
                restoreTarget.activate(options: [])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.050) { [weak self] in
                    guard let self,
                          self.isPerformingTransientHeal,
                          self.transientHealGen == gen else { return }
                    self.isPerformingTransientHeal = false
                    self.transientHealGen = 0
                    self.transientHealPrevFront = nil
                    let restoredFront = (NSWorkspace.shared.frontmostApplication?.processIdentifier == restoreTarget.processIdentifier)
                    self.onDidFinishTransientHeal?(!restoredFront)
                    guard self.generationTracker.isCurrent(gen) else { return }
                    let finalInfo = self.currentInputSource()
                    let overrideNow = self.layoutOverridePasteboard.changeCount
                    let overrideAdvanced = (overrideNow != overrideBeforeHeal)
                    self.lastObservedOverrideCount = overrideNow
                    let healedOK = (finalInfo?.language == .korean)
                        && !self.isCurrentSourceZombieKorean
                        && overrideAdvanced
                        && restoredFront
                    self.lastKoreanSwitchHealthy = healedOK
                    if healedOK {
                        self.verifiedKoreanPID = restoreTarget.processIdentifier
                    }
                    self.completePendingSwitch(expectedGeneration: gen, info: finalInfo)
                    if let finalInfo {
                        self.rememberSource(finalInfo)
                        self.onInputSourceChanged?(finalInfo)
                    }
                }
            }
        }
    }

    /// Switches directly to a specific input source ID (used when restoring a saved local input source).
    func switchToSourceID(_ sourceID: String, allowHotkeyPulse: Bool = false) {
        let gen = generationTracker.advance()
        cancelActiveTransientHealIfNeeded()
        pendingVerificationWork?.cancel()
        pendingVerificationWork = nil
        pendingSwitchCompletion = nil

        let hadInFlightDirect = generationTracker.hasInFlightDirectSwitch
        let alreadyAtTarget = (currentInputSource()?.id == sourceID)
        if generationTracker.canShortCircuitAlreadyAtTarget(alreadyAtTarget) {
            return
        }
        let list = selectableKeyboardTISSources()
        guard let target = list.first(where: { stringProperty($0, kTISPropertyInputSourceID) == sourceID }) else { return }
        let path = InputSwitchPathPolicy.primaryPath(
            directTSMAvailable: TSMDirectBridge.isAvailable,
            allowHotkeyPulse: allowHotkeyPulse,
            hadInFlightDirect: hadInFlightDirect,
            enabledSourceCount: list.count,
            hasPreferredPulseHotkey: hotkeysSnapshot.preferredPulseHotkey != nil,
            alreadyAtTarget: alreadyAtTarget
        )
        if path == .hotkeyPulse, let hotkey = hotkeysSnapshot.preferredPulseHotkey {
            switcherWaker.ensureWarmAsync(timeout: 0.180) { [weak self] _ in
                guard let self, self.generationTracker.isCurrent(gen) else { return }
                _ = self.postSyntheticHotkeyPulse(hotkey)
            }
            return
        }
        selectDirectly(target, expectedGeneration: gen, canFallbackPulse: false)
    }

    private func selectDirectly(
        _ source: TISInputSource,
        expectedGeneration gen: UInt64,
        canFallbackPulse: Bool = false,
        abortedFlag: OSAllocatedUnfairLock<Bool>? = nil,
        completion: ((TSMDirectBridge.DirectResult) -> Void)? = nil
    ) {
        let isKeyboardLayout = (describe(source)?.isKeyboardLayout == true)
        let tracker = generationTracker
        tracker.beginInFlightDirectSwitch()
        let stillActive: @Sendable () -> Bool = {
            guard tracker.isCurrent(gen) else { return false }
            if let abortedFlag, abortedFlag.withLock({ $0 }) { return false }
            return true
        }
        // First try TSMDirectBridge off-main (direct per-process TSM IPC, including ViewBridge XPC panels)
        TSMDirectBridge.selectInFocusedAppAsync(source, isCurrent: stillActive) { [weak self] result in
            tracker.endInFlightDirectSwitch()
            guard self != nil, stillActive() else { return }
            switch result.outcome {
            case .succeeded:
                if DirectFallbackPolicy.shouldMirrorKeyboardLayoutImmediatelyAfterDirectSuccess(
                    isKeyboardLayout: isKeyboardLayout,
                    isViewBridgeSheet: result.isViewBridgeSheet,
                    canFallbackPulse: canFallbackPulse
                ) {
                    // Mirror plain keyboard layouts on regular apps so menu bar stays in sync immediately
                    _ = TISSelectInputSource(source)
                }
            case .selfFocused:
                // MacSuite itself is focused: in-process TISSelectInputSource activates directly
                _ = TISSelectInputSource(source)
            case .failed:
                let deferTIS = DirectFallbackPolicy.shouldDeferTISBeforePulse(
                    isKeyboardLayout: isKeyboardLayout,
                    isViewBridgeSheet: result.isViewBridgeSheet,
                    canFallbackPulse: canFallbackPulse
                )
                if !deferTIS {
                    _ = TISSelectInputSource(source)
                }
            }
            completion?(result)
        }
    }

    /// Emits an atomic `keyDown + keyUp` synthetic pulse using a clean `.privateState` event source
    /// so physically held Shift/Cmd/Opt modifiers never leak into the shortcut.
    @discardableResult
    private func postSyntheticHotkeyPulse(_ hotkey: SymbolicHotkeySpec) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPulseAt >= minPulseInterval else { return false }
        lastPulseAt = now

        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(hotkey.keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(hotkey.keyCode), keyDown: false) else {
            return false
        }

        // Preserve hardware Caps Lock state while enforcing exact hotkey modifier flags on keyDown ONLY.
        // CRITICAL: On keyUp, restore ONLY live physically held modifiers from `.hidSystemState` (NEVER `.maskSecondaryFn`
        // or synthetic unheld modifiers), and post to `.cgSessionEventTap` so macOS WindowServer never latches Globe/Fn
        // or Ctrl/Cmd/Opt/Shift while still preserving real physical holds (e.g. holding Ctrl across Ctrl+Space)!
        let physicalFlags = VirtualKeyCode.currentPhysicalModifierFlags()
        var downFlags = hotkey.syntheticPulseFlags
        if physicalFlags.contains(.maskAlphaShift) {
            downFlags.insert(.maskAlphaShift)
        }

        down.flags = downFlags
        up.flags = physicalFlags
        for ev in [down, up] {
            ev.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
            ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
        }

        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
        if downFlags.contains(.maskSecondaryFn) {
            _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(preserving: physicalFlags, syntheticMarker: syntheticMarker)
        }
        return true
    }

    private func resolveTargetTISSource(for language: InputLanguage) -> TISInputSource? {
        let sources = selectableKeyboardTISSources()
        switch language {
        case .korean:
            if let preferred = lastKoreanSourceID,
               let match = sources.first(where: { stringProperty($0, kTISPropertyInputSourceID) == preferred }) {
                return match
            }
            return sources.first { describe($0)?.language == .korean }
        case .english, .other:
            if let preferred = lastEnglishSourceID,
               let match = sources.first(where: { stringProperty($0, kTISPropertyInputSourceID) == preferred }) {
                return match
            }
            if let abc = sources.first(where: { stringProperty($0, kTISPropertyInputSourceID) == "com.apple.keylayout.ABC" }) {
                return abc
            }
            if let us = sources.first(where: { stringProperty($0, kTISPropertyInputSourceID) == "com.apple.keylayout.US" }) {
                return us
            }
            return sources.first { describe($0)?.language == .english }
        }
    }

    private func selectableKeyboardTISSources() -> [TISInputSource] {
        let filter = [
            kTISPropertyInputSourceIsEnabled as String: true,
            kTISPropertyInputSourceIsSelectCapable as String: true,
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
        ] as CFDictionary
        return (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
    }

    private func describe(_ source: TISInputSource) -> InputSourceInfo? {
        guard let id = stringProperty(source, kTISPropertyInputSourceID) else { return nil }
        let name = stringProperty(source, kTISPropertyLocalizedName) ?? id
        let type = stringProperty(source, kTISPropertyInputSourceType) ?? ""
        let langs: [String]
        if let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) {
            langs = (Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String]) ?? []
        } else {
            langs = []
        }
        return InputSourceInfo(
            id: id,
            localizedName: name,
            language: InputLanguage.classify(sourceID: id, languages: langs),
            isKeyboardLayout: type == (kTISTypeKeyboardLayout as String)
        )
    }

    private func stringProperty(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
}
