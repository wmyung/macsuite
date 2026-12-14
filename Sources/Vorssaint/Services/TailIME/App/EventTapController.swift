import AppKit
import CoreGraphics
import CSystemBridge
import Foundation
import os

/// Immutable state snapshot read atomically by the O(µs) CGEventTap callback.
struct TapRuntimeSnapshot: Sendable {
    var enabled: Bool = true
    var paused: Bool = false
    var activeTriggers: [TriggerSpec] = []
    var carrierPair: CarrierPair = CarrierPair()
    var remoteContext: ActiveRemoteContext = ActiveRemoteContext()
    var hasActivePairedController: Bool = false // True ONLY after HMAC-authenticated session activity from a paired peer
    var localIsKorean: Bool = false
    var localHoldGateEnabled: Bool = true
    var remoteDirectHoldDuration: TimeInterval = 0 // Precomputed adaptive UDP hold cap (>0 only on Direct UDP)
    var remoteNextInBandCarrierKeyCode: Int64 = 0  // >0 when ready to inject in-band carrier synchronously in tap!
    var remoteUnpairedPassthrough: Bool = false    // True when remote peer is unpaired and fallback == .passthrough
    var swapBackquoteInKorean: Bool = false
    var escapeToEnglish: Bool = false
    var isRecordingTrigger: Bool = false
    var diagnosticsMonitorOpen: Bool = false
    var remoteActionsEnabled: Bool = true
    var hasPairedRemoteActionTarget: Bool = false
    var remoteActionRules: [RemoteActionRule] = []
}

/// High-priority dedicated-thread dual CGEventTap controller:
/// - HID tap (`.cghidEventTap`): catches local physical/Karabiner keys BEFORE RustDesk/ScreenSharing session taps,
///   synchronously arms FIFO `holdGate` on trigger so zero keys slip past before switching!
/// - Session tap (`.cgSessionEventTap`): catches remote-daemon-injected in-band carrier keys (F16/F17/F20)
///   ONLY when an authenticated paired controller is active, synchronously arms `sessionHoldGate` so characters
///   arriving right after the carrier wait for the remote switch, and suppresses leaked raw triggers!
final class EventTapController {
    let syntheticMarker: Int64

    private let snapshotLock = OSAllocatedUnfairLock<TapRuntimeSnapshot>(initialState: TapRuntimeSnapshot())

    // Owned exclusively by the dedicated tap thread's CFRunLoop (zero lock contention on hot path!)
    private var matcher = TriggerMatcher()
    private var holdGate = HoldGate<CGEvent>(maxBufferedEvents: 64)
    private var holdGateTimer: DispatchSourceTimer?
    private var sessionHoldGate = HoldGate<CGEvent>(maxBufferedEvents: 64)
    private var sessionHoldTimer: DispatchSourceTimer?
    private let holdTimerQueue = DispatchQueue(label: "com.tailime.holdgate-timer", qos: .userInteractive)
    private var pidNameCache: [Int64: String] = [:]
    private var recordingPendingMod: (keyCode: Int64, downAt: TimeInterval)?
    private var lastTriggerListSignature: [String] = []
    private var swallowedRemoteActionKeys: Set<Int64> = []
    private var swallowedRemoteMouseButtons: Set<Int64> = []
    private var sessionSwallowedRemoteActionKeys: Set<Int64> = []
    private var sessionSwallowedRemoteMouseButtons: Set<Int64> = []
    private static let macSuiteSyntheticMarker: Int64 = 0x564F5253

    private struct LifecycleState: @unchecked Sendable {
        var active: Bool = false
        var runLoop: CFRunLoop?
        var generation: UInt64 = 0
        var stopRequested: Bool = false
        var hidTapCreated: Bool = false
        var sessionTapCreated: Bool = false
        var lastRestartAttemptAt: TimeInterval = 0
    }
    private let lifecycleLock = OSAllocatedUnfairLock<LifecycleState>(initialState: LifecycleState())
    private let threadStopGate = DispatchSemaphore(value: 1)
    private var hidTap: CFMachPort?
    private var sessionTap: CFMachPort?
    private var hidSource: CFRunLoopSource?
    private var sessionSource: CFRunLoopSource?

    private let actionQueue = DispatchQueue(label: "com.tailime.tap-actions", qos: .userInteractive)

    // Callbacks delivered asynchronously off the tap thread (never blocking the callback!)
    var onLocalTriggerFired: ((TriggerSpec, Bool, UInt64, Bool) -> Void)?                       // (spec, isOwned, holdGen, fromSessionTap)
    var onRemoteTriggerFired: ((TriggerSpec, Bool, ActiveRemoteContext, UInt64, Int64) -> Void)? // (spec, isOwned, ctx, holdGen, injectedCarrierKeyCode)
    var onRemoteActionTriggered: ((RemoteActionRule, ActiveRemoteContext) -> Void)?             // (rule, ctx)
    var onInBandCarrierReceived: ((InputLanguage, String, UInt64) -> Void)?                // (targetLang, injector, sessionHoldGen)
    var onInBandProbeReceived: ((String, TimeInterval) -> Void)?                           // (injector, uptime)
    var onEscapeToEnglish: (() -> Void)?
    var onRecordedTrigger: ((TriggerSpec) -> Void)?
    var onDiagnosticEvent: ((String) -> Void)?
    var onTapStatusChanged: ((Bool, Bool) -> Void)?

    init(syntheticMarker: Int64) {
        self.syntheticMarker = syntheticMarker
    }

    deinit {
        stop()
    }

    func updateSnapshot(_ mutate: (inout TapRuntimeSnapshot) -> Void) {
        snapshotLock.withLock { mutate(&$0) }
    }

    func currentSnapshot() -> TapRuntimeSnapshot {
        snapshotLock.withLock { $0 }
    }

    func start() {
        let maybeGen: UInt64? = lifecycleLock.withLock { state in
            guard !state.active else { return nil }
            state.active = true
            state.generation &+= 1
            state.stopRequested = false
            state.hidTapCreated = false
            state.sessionTapCreated = false
            return state.generation
        }
        guard let gen = maybeGen else { return }
        let thread = Thread { [weak self] in
            self?.runTapLoop(generation: gen)
        }
        thread.name = "com.wmyung.macsuite.tailime.eventtap"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Attempts to recover `.cghidEventTap` without interrupting an already working `.cgSessionEventTap`.
    /// - If neither tap is running (or `force == true`), restarts the tap thread cleanly.
    /// - If `.cgSessionEventTap` is already running as fallback while `.cghidEventTap` is missing,
    ///   probes `.cghidEventTap` directly on the live tap run loop (throttled every 6s) so session-tap
    ///   switching never experiences periodic drop-outs.
    func restartIfNeeded(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        enum Action {
            case none
            case startFresh
            case fullRestart
            case attachHIDInPlace(CFRunLoop, UInt64)
        }
        let action: Action = lifecycleLock.withLock { state in
            if !state.active {
                state.lastRestartAttemptAt = now
                return .startFresh
            }
            if state.hidTapCreated && !force {
                return .none
            }
            if force {
                state.lastRestartAttemptAt = now
                return .fullRestart
            }
            if (now - state.lastRestartAttemptAt) < 6.0 {
                return .none
            }
            state.lastRestartAttemptAt = now
            if state.sessionTapCreated, let rl = state.runLoop {
                return .attachHIDInPlace(rl, state.generation)
            }
            return .fullRestart
        }

        switch action {
        case .none:
            return
        case .startFresh:
            start()
        case .fullRestart:
            stop()
            start()
        case let .attachHIDInPlace(rl, gen):
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                self?.tryAttachHIDTapOnTapThread(runLoop: rl, generation: gen)
            }
            CFRunLoopWakeUp(rl)
        }
    }

    private func makeHIDTap() -> CFMachPort? {
        let mask: CGEventMask =
            (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (CGEventMask(1) << CGEventType.keyUp.rawValue) |
            (CGEventMask(1) << CGEventType.flagsChanged.rawValue) |
            (CGEventMask(1) << CGEventType.leftMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.rightMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.otherMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.otherMouseUp.rawValue) |
            (CGEventMask(1) << CGEventType.otherMouseDragged.rawValue)
        let info = Unmanaged.passUnretained(self).toOpaque()
        return CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<EventTapController>.fromOpaque(userInfo).takeUnretainedValue()
                return owner.handleHIDEvent(type: type, event: event)
            },
            userInfo: info
        )
    }

    private func tryAttachHIDTapOnTapThread(runLoop: CFRunLoop, generation: UInt64) {
        guard hidTap == nil else { return }
        let stillValid = lifecycleLock.withLock { $0.generation == generation && !$0.stopRequested }
        guard stillValid else { return }

        guard let created = makeHIDTap() else {
            return
        }
        hidTap = created
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        hidSource = src
        CFRunLoopAddSource(runLoop, src, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        let sessOK = sessionTap != nil
        lifecycleLock.withLock { state in
            if state.generation == generation {
                state.hidTapCreated = true
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.onTapStatusChanged?(true, sessOK)
        }
    }

    func stop() {
        flushHoldGateAsync(reason: .terminating, discard: false)
        flushSessionHoldGateAsync(reason: .terminating, discard: false)
        let rl: CFRunLoop? = lifecycleLock.withLock { state in
            state.stopRequested = true
            state.active = false
            let current = state.runLoop
            state.runLoop = nil
            return current
        }
        if let rl {
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                self?.teardownTapsOnTapThread(runLoop: rl)
                CFRunLoopStop(rl)
            }
            CFRunLoopWakeUp(rl)
        }
    }

    /// Synchronously arms/extends BOTH HID and Session HoldGates on the high-priority tap thread
    /// before a brief offscreen Zombie-Korean focus heal so buffered typing NEVER expires and leaks
    /// into the invisible offscreen `NSTextView`. Returns `nil` if the tap run loop is unavailable
    /// or did not confirm arming within 25ms (cancelling any late arm so no orphan gate is left).
    /// Heal gates also discard buffered typing on timeout so a stalled main queue can never replay
    /// keystrokes into the hidden window.
    func armHoldGatesForTransientHeal(maxDuration: TimeInterval) -> (hidGen: UInt64, sessionGen: UInt64)? {
        guard let rl = lifecycleLock.withLock({ $0.runLoop }) else { return nil }
        struct ArmState {
            var cancelled = false
            var gens: (UInt64, UInt64)?
        }
        let stateBox = OSAllocatedUnfairLock<ArmState>(initialState: ArmState())
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            defer { done.signal() }
            guard let self else { return }
            if stateBox.withLock({ $0.cancelled }) { return }
            guard self.hidTap != nil || self.sessionTap != nil else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let hGen = self.armHoldGateOnTapThread(maxDuration: maxDuration, now: now, discardOnTimeout: true)
            let sGen = self.armSessionHoldGateOnTapThread(maxDuration: maxDuration, now: now, discardOnTimeout: true)
            let lateCancelled = stateBox.withLock { st -> Bool in
                if st.cancelled { return true }
                st.gens = (hGen, sGen)
                return false
            }
            if lateCancelled {
                if let drained = self.holdGate.flushIfGeneration(hGen, reason: .completed, discard: false) {
                    self.cancelHoldTimer()
                    self.repostEvents(drained, tap: .cghidEventTap)
                }
                if let drained = self.sessionHoldGate.flushIfGeneration(sGen, reason: .completed, discard: false) {
                    self.cancelSessionHoldTimer()
                    self.repostEvents(drained, tap: .cgSessionEventTap)
                }
            }
        }
        CFRunLoopWakeUp(rl)
        let waitResult = done.wait(timeout: .now() + 0.025)
        let outcome: (confirmed: (UInt64, UInt64)?, rollback: (UInt64, UInt64)?) = stateBox.withLock { st in
            if waitResult != .success {
                st.cancelled = true
                return (nil, st.gens)
            }
            return (st.gens, nil)
        }
        if let rollback = outcome.rollback {
            flushHoldGateAsync(reason: .completed, expectedGeneration: rollback.0, discard: false)
            flushSessionHoldGateAsync(reason: .completed, expectedGeneration: rollback.1, discard: false)
        }
        return outcome.confirmed
    }

    func flushHoldGateAsync(
        reason: HoldGate<CGEvent>.FlushReason,
        expectedGeneration: UInt64? = nil,
        discard: Bool = false
    ) {
        guard let rl = lifecycleLock.withLock({ $0.runLoop }) else { return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self else { return }
            let events: [CGEvent]
            if let expectedGeneration {
                guard let drained = self.holdGate.flushIfGeneration(expectedGeneration, reason: reason, discard: discard) else {
                    return
                }
                events = drained
            } else {
                events = self.holdGate.flush(reason: reason, discard: discard)
            }
            self.cancelHoldTimer()
            self.repostEvents(events, tap: .cghidEventTap)
        }
        CFRunLoopWakeUp(rl)
    }

    func flushSessionHoldGateAsync(
        reason: HoldGate<CGEvent>.FlushReason,
        expectedGeneration: UInt64? = nil,
        discard: Bool = false
    ) {
        guard let rl = lifecycleLock.withLock({ $0.runLoop }) else { return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self else { return }
            let events: [CGEvent]
            if let expectedGeneration {
                guard let drained = self.sessionHoldGate.flushIfGeneration(expectedGeneration, reason: reason, discard: discard) else {
                    return
                }
                events = drained
            } else {
                events = self.sessionHoldGate.flush(reason: reason, discard: discard)
            }
            self.cancelSessionHoldTimer()
            self.repostEvents(events, tap: .cgSessionEventTap)
        }
        CFRunLoopWakeUp(rl)
    }

    /// Injects a clean in-band carrier key (e.g. F16/F17/F20) into `.cghidEventTap` so it enters
    /// the focused remote desktop client in exact FIFO order with the user's typing.
    /// Never sets `.maskSecondaryFn` so macOS WindowServer never latches Globe/Fn into modifier state!
    func injectInBandCarrier(keyCode: Int64) {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else {
            return
        }
        let physicalFlags = VirtualKeyCode.currentPhysicalModifierFlags()
        let capsOnly: CGEventFlags = physicalFlags.contains(.maskAlphaShift) ? [.maskAlphaShift] : []
        down.flags = capsOnly
        up.flags = physicalFlags
        for ev in [down, up] {
            ev.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
            ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    /// Injects a fallback key or modifier tap for remote machines that do NOT run TailIME.
    /// If `action == .passthrough` and an owned trigger had been swallowed, re-injects `originalSpec`.
    func injectFallbackAction(_ action: FallbackResolvedAction, originalSpec: TriggerSpec? = nil) {
        guard let source = CGEventSource(stateID: .privateState) else { return }
        let physicalFlags = VirtualKeyCode.currentPhysicalModifierFlags()
        let capsFlags: CGEventFlags = physicalFlags.contains(.maskAlphaShift) ? [.maskAlphaShift] : []
        switch action {
        case .passthrough:
            if let spec = originalSpec, spec.kind == .ownedKey {
                injectFallbackAction(.sendKey(keyCode: spec.keyCode, modifiers: spec.modifiers), originalSpec: nil)
            }
            return
        case .sendKey(let keyCode, let modifiers):
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else {
                return
            }
            // Never insert `.maskSecondaryFn` on synthetic `.cghidEventTap` function-key events:
            // macOS 26 WindowServer latches `SecondaryFn` (`0x800000`) when posted at HID level,
            // breaking Control/Option shortcuts and turning Q/D into Quick Note / Dictation.
            let downFlags = modifiers.cgEventFlags.union(capsFlags)
            down.flags = downFlags
            up.flags = physicalFlags
            for ev in [down, up] {
                ev.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
                ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        case .sendModifierTap(let keyCode):
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else {
                return
            }
            down.type = .flagsChanged
            up.type = .flagsChanged
            if keyCode == VirtualKeyCode.rightOption {
                down.flags = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40).union(capsFlags)
            } else if keyCode == VirtualKeyCode.rightCommand {
                down.flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10).union(capsFlags)
            } else if keyCode == VirtualKeyCode.rightControl {
                down.flags = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x2000).union(capsFlags)
            }
            up.flags = physicalFlags
            for ev in [down, up] {
                ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Dedicated Tap Thread

    private func runTapLoop(generation: UInt64) {
        // Serialize tap thread lifetimes so an exiting previous thread always finishes
        // tearing down its taps/matcher/holdGate before a rapid restart touches them.
        threadStopGate.wait()
        defer { threadStopGate.signal() }

        guard let rl = CFRunLoopGetCurrent() else { return }
        let shouldContinue = lifecycleLock.withLock { state -> Bool in
            guard state.generation == generation && !state.stopRequested else { return false }
            state.runLoop = rl
            return true
        }
        guard shouldContinue else { return }

        let info = Unmanaged.passUnretained(self).toOpaque()

        // Tap A: HID-level tap for local physical/Karabiner keys (ahead of all session taps!)
        hidTap = makeHIDTap()

        if let hidTap {
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, hidTap, 0)
            hidSource = src
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: hidTap, enable: true)
        }

        // Tap B: Session-level tap for remote-server-injected carrier keys, FIFO session hold,
        // anti-leak, and seamless local keyboard/mouse-cancel fallback when `.cghidEventTap` is unavailable.
        let sessionMask: CGEventMask =
            (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (CGEventMask(1) << CGEventType.keyUp.rawValue) |
            (CGEventMask(1) << CGEventType.flagsChanged.rawValue) |
            (CGEventMask(1) << CGEventType.leftMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.rightMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.otherMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.otherMouseUp.rawValue) |
            (CGEventMask(1) << CGEventType.otherMouseDragged.rawValue)

        sessionTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: sessionMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<EventTapController>.fromOpaque(userInfo).takeUnretainedValue()
                return owner.handleSessionEvent(type: type, event: event)
            },
            userInfo: info
        )

        if let sessionTap {
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, sessionTap, 0)
            sessionSource = src
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: sessionTap, enable: true)
        }

        let stillActive = lifecycleLock.withLock { $0.generation == generation && !$0.stopRequested }
        guard stillActive else {
            teardownTapsOnTapThread(runLoop: rl)
            return
        }

        let hidOK = hidTap != nil
        let sessOK = sessionTap != nil
        lifecycleLock.withLock { state in
            if state.generation == generation {
                state.hidTapCreated = hidOK
                state.sessionTapCreated = sessOK
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.onTapStatusChanged?(hidOK, sessOK)
        }

        if hidOK || sessOK {
            CFRunLoopRun()
        }
        teardownTapsOnTapThread(runLoop: rl)
        lifecycleLock.withLock { state in
            if state.generation == generation {
                state.runLoop = nil
                state.active = false
                state.hidTapCreated = false
                state.sessionTapCreated = false
            }
        }
    }

    private func teardownTapsOnTapThread(runLoop: CFRunLoop?) {
        cancelHoldTimer()
        cancelSessionHoldTimer()
        repostEvents(holdGate.flush(reason: .terminating, discard: false), tap: .cghidEventTap)
        repostEvents(sessionHoldGate.flush(reason: .terminating, discard: false), tap: .cgSessionEventTap)
        matcher.resetGates()
        swallowedRemoteActionKeys.removeAll()
        swallowedRemoteMouseButtons.removeAll()
        sessionSwallowedRemoteActionKeys.removeAll()
        sessionSwallowedRemoteMouseButtons.removeAll()
        VirtualKeyCode.setRemoteFnOrGlobeHeld(false)

        if let rl = runLoop {
            if let src = hidSource { CFRunLoopRemoveSource(rl, src, .commonModes) }
            if let src = sessionSource { CFRunLoopRemoveSource(rl, src, .commonModes) }
        }
        if let tap = hidTap { CFMachPortInvalidate(tap) }
        if let tap = sessionTap { CFMachPortInvalidate(tap) }
        hidSource = nil
        sessionSource = nil
        hidTap = nil
        sessionTap = nil
    }

    // MARK: - HID Tap Callback (Strictly O(µs), Non-Blocking!)

    private func handleHIDEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let hidTap { CGEvent.tapEnable(tap: hidTap, enable: true) }
            matcher.resetGates()
            swallowedRemoteActionKeys.removeAll()
            swallowedRemoteMouseButtons.removeAll()
            VirtualKeyCode.setRemoteFnOrGlobeHeld(false)
            let drained = holdGate.flush(reason: .tapDisabled, discard: false)
            cancelHoldTimer()
            repostEvents(drained, tap: .cghidEventTap)
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker {
            return Unmanaged.passUnretained(event)
        }

        // Always drain matching Drag/Up, autorepeat KeyDown, or KeyUp for any already-swallowed remote
        // action gesture BEFORE `isRecordingTrigger` or `!snap.enabled || snap.paused` early returns so
        // held keys/buttons never leak or stick.
        if type == .otherMouseDragged || type == .otherMouseUp {
            let btn = event.getIntegerValueField(.mouseEventButtonNumber)
            if swallowedRemoteMouseButtons.contains(btn) {
                if type == .otherMouseUp {
                    swallowedRemoteMouseButtons.remove(btn)
                }
                return nil
            }
        } else if type == .keyUp {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            if swallowedRemoteActionKeys.remove(kc) != nil {
                return nil
            }
        } else if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            if swallowedRemoteActionKeys.contains(kc) {
                return nil
            }
        }

        let snap = currentSnapshot()
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let mods = NormalizedModifiers(cgFlags: event.flags)
        let now = ProcessInfo.processInfo.systemUptime

        if snap.diagnosticsMonitorOpen && (type == .keyDown || type == .flagsChanged) {
            let srcPID = event.getIntegerValueField(.eventSourceUnixProcessID)
            let kindStr = (type == .keyDown) ? "keyDown" : "flagsChanged"
            let label = VirtualKeyCode.displayName(for: keyCode)
            let msg = "[HID] \(kindStr) code=\(keyCode) (\(label)) mods=\(mods.displayPrefix.isEmpty ? "none" : mods.displayPrefix) srcPID=\(srcPID)"
            actionQueue.async { [weak self] in self?.onDiagnosticEvent?(msg) }
        }

        if snap.isRecordingTrigger {
            return handleRecordingEvent(type: type, keyCode: keyCode, mods: mods, rawFlags: event.flags.rawValue, now: now, event: event)
        }

        guard snap.enabled && !snap.paused else {
            if holdGate.isArmed {
                let drained = holdGate.flush(reason: .manualReset, discard: false)
                cancelHoldTimer()
                repostEvents(drained, tap: .cghidEventTap)
            }
            return Unmanaged.passUnretained(event)
        }

        let srcPID = event.getIntegerValueField(.eventSourceUnixProcessID)
        let isRemoteHostEvent = (srcPID != 0) && isRemoteHostServerPID(srcPID)

        if type == .flagsChanged && (keyCode == VirtualKeyCode.functionKey || keyCode == VirtualKeyCode.globe) {
            VirtualKeyCode.setRemoteFnOrGlobeHeld(event.flags.contains(.maskSecondaryFn))
        } else if !VirtualKeyCode.isAnyFnOrGlobeHeld() {
            // 1. Prevent macOS 26 WindowServer from latching `SecondaryFn` (`0x800000`) when a remote
            //    desktop server (e.g. RustDesk) injects `nil`-source `F13..F20` carrier/trigger events.
            if isRemoteHostEvent
                && (type == .keyDown || type == .keyUp)
                && VirtualKeyCode.functionKeys.contains(keyCode)
                && event.flags.contains(.maskSecondaryFn) {
                event.flags.remove(.maskSecondaryFn)
            }
            // 2. Self-heal any phantom `.maskSecondaryFn` already latched on regular typing keys or
            //    standard modifier transitions (`Control`, `Option`, `Command`, `Shift`, `CapsLock`)
            //    so Ctrl/Opt shortcuts never break and `Q`/`D` never summon Notes/Dictation.
            if event.flags.contains(.maskSecondaryFn)
                && (((type == .keyDown || type == .keyUp) && VirtualKeyCode.isRegularTypingKey(keyCode))
                    || (type == .flagsChanged && VirtualKeyCode.standardModifierKeys.contains(keyCode))) {
                event.flags.remove(.maskSecondaryFn)
                _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(
                    preserving: event.flags,
                    isModifierTransition: type == .flagsChanged,
                    syntheticMarker: syntheticMarker
                )
            }
            // 3. After remote-injected Arrows/Home/End/PageUp/PageDown/ForwardDelete/F1..F12 keyUp,
            //    check briefly afterward and unlatch `SecondaryFn` if WindowServer latched it
            //    (`clearLatchedSecondaryFnIfUnheld` re-checks `isAnyFnOrGlobeHeld()` at execution time).
            if isRemoteHostEvent && type == .keyUp && VirtualKeyCode.navAndLowerFunctionKeys.contains(keyCode) {
                let marker = syntheticMarker
                actionQueue.asyncAfter(deadline: .now() + 0.008) {
                    _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(syntheticMarker: marker)
                }
            }
        }

        if isRemoteHostEvent {
            return Unmanaged.passUnretained(event)
        }

        let sig = snap.activeTriggers.map(\.id)
        if sig != lastTriggerListSignature {
            matcher.updateTriggers(snap.activeTriggers)
            lastTriggerListSignature = sig
        }

        // Non-swallowed extra mouse drags/releases pass through untouched.
        if type == .otherMouseDragged || type == .otherMouseUp {
            return Unmanaged.passUnretained(event)
        }

        // Mouse click cancels pending modifier taps and discards buffered keyDowns
        // while STILL emitting any safe release events (orphan keyUps / flagsChanged) so nothing sticks!
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            _ = matcher.process(KeyEventSample(kind: .mouseDown, keyCode: 0, timestamp: now))
            if holdGate.isArmed {
                let safeReleases = holdGate.flush(reason: .focusChanged, discard: true)
                cancelHoldTimer()
                repostEvents(safeReleases, tap: .cghidEventTap)
            }
            if type == .otherMouseDown,
               event.getIntegerValueField(.eventSourceUserData) != Self.macSuiteSyntheticMarker,
               snap.remoteActionsEnabled,
               snap.hasPairedRemoteActionTarget,
               snap.remoteContext.hasActiveRemoteSession {
                let btn = event.getIntegerValueField(.mouseEventButtonNumber)
                if let rule = RemoteActionMatcher.matchMouseButton(btn, in: snap.remoteActionRules) {
                    swallowedRemoteMouseButtons.insert(btn)
                    actionQueue.async { [weak self] in
                        self?.onRemoteActionTriggered?(rule, snap.remoteContext)
                    }
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        let sampleKind: KeyEventSample.Kind
        switch type {
        case .keyDown: sampleKind = .keyDown
        case .keyUp: sampleKind = .keyUp
        case .flagsChanged: sampleKind = .flagsChanged
        default: return Unmanaged.passUnretained(event)
        }

        let repeated = (type == .keyDown) && (event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        let physDown: Bool? = (type == .flagsChanged && keyCode == VirtualKeyCode.capsLock)
            ? CGEventSource.keyState(.hidSystemState, key: CGKeyCode(VirtualKeyCode.capsLock))
            : nil
        let sample = KeyEventSample(
            kind: sampleKind,
            keyCode: keyCode,
            modifiers: mods,
            rawFlags: event.flags.rawValue,
            isAutoRepeat: repeated,
            isKeyPhysicallyDown: physDown,
            timestamp: now
        )

        let decision = matcher.process(sample)

        switch decision {
        case .swallowOnly:
            return nil

        case .fireOwned(let spec):
            if snap.remoteContext.hasActiveRemoteSession {
                if snap.remoteUnpairedPassthrough {
                    matcher.releaseSwallowed(spec.keyCode)
                    return Unmanaged.passUnretained(event)
                }
                var holdGen: UInt64 = 0
                var injectedCarrier: Int64 = 0
                if snap.remoteNextInBandCarrierKeyCode != 0 {
                    // Synchronously inject in-band carrier BEFORE returning from HID tap so zero subsequent keys overtake it!
                    injectedCarrier = snap.remoteNextInBandCarrierKeyCode
                    injectInBandCarrier(keyCode: injectedCarrier)
                    // Optimistically alternate next carrier on tap thread for rapid double-taps
                    let nextKey = (injectedCarrier == snap.carrierPair.koreanKeyCode)
                        ? snap.carrierPair.englishKeyCode
                        : snap.carrierPair.koreanKeyCode
                    updateSnapshot { s in
                        if s.remoteNextInBandCarrierKeyCode == injectedCarrier {
                            s.remoteNextInBandCarrierKeyCode = nextKey
                        }
                    }
                } else if snap.remoteDirectHoldDuration > 0 {
                    holdGen = armHoldGateOnTapThread(maxDuration: snap.remoteDirectHoldDuration, now: now)
                }
                actionQueue.async { [weak self] in
                    self?.onRemoteTriggerFired?(spec, true, snap.remoteContext, holdGen, injectedCarrier)
                }
            } else {
                var holdGen: UInt64 = 0
                if snap.localHoldGateEnabled {
                    holdGen = armHoldGateOnTapThread(maxDuration: 0.028, now: now)
                }
                actionQueue.async { [weak self] in
                    self?.onLocalTriggerFired?(spec, true, holdGen, false)
                }
            }
            return nil

        case .fireObserved(let spec):
            if snap.remoteContext.hasActiveRemoteSession {
                var holdGen: UInt64 = 0
                var injectedCarrier: Int64 = 0
                if !snap.remoteUnpairedPassthrough {
                    if snap.remoteNextInBandCarrierKeyCode != 0 {
                        injectedCarrier = snap.remoteNextInBandCarrierKeyCode
                        injectInBandCarrier(keyCode: injectedCarrier)
                        let nextKey = (injectedCarrier == snap.carrierPair.koreanKeyCode)
                            ? snap.carrierPair.englishKeyCode
                            : snap.carrierPair.koreanKeyCode
                        updateSnapshot { s in
                            if s.remoteNextInBandCarrierKeyCode == injectedCarrier {
                                s.remoteNextInBandCarrierKeyCode = nextKey
                            }
                        }
                    } else if snap.remoteDirectHoldDuration > 0 {
                        holdGen = armHoldGateOnTapThread(maxDuration: snap.remoteDirectHoldDuration, now: now)
                    }
                }
                actionQueue.async { [weak self] in
                    self?.onRemoteTriggerFired?(spec, false, snap.remoteContext, holdGen, injectedCarrier)
                }
            } else if spec.kind == .modifierTap {
                var holdGen: UInt64 = 0
                if snap.localHoldGateEnabled {
                    holdGen = armHoldGateOnTapThread(maxDuration: 0.028, now: now)
                }
                actionQueue.async { [weak self] in
                    self?.onLocalTriggerFired?(spec, false, holdGen, false)
                }
            }
            return Unmanaged.passUnretained(event)

        case .passThrough:
            break
        }

        // Remote Mac Action Bridge (keyboard shortcuts intercepted ONLY while controlling a paired remote Mac)
        if type == .keyUp, swallowedRemoteActionKeys.remove(keyCode) != nil {
            return nil
        }
        if type == .keyDown,
           event.getIntegerValueField(.eventSourceUserData) != Self.macSuiteSyntheticMarker {
            if repeated && swallowedRemoteActionKeys.contains(keyCode) {
                return nil
            }
            if !repeated,
               snap.remoteActionsEnabled,
               snap.hasPairedRemoteActionTarget,
               snap.remoteContext.hasActiveRemoteSession,
               let rule = RemoteActionMatcher.matchShortcut(keyCode: keyCode, modifiers: mods, in: snap.remoteActionRules) {
                swallowedRemoteActionKeys.insert(keyCode)
                actionQueue.async { [weak self] in
                    self?.onRemoteActionTriggered?(rule, snap.remoteContext)
                }
                return nil
            }
        }

        // Optional local conveniences (only when NOT controlling a remote desktop session)
        if !snap.remoteContext.hasActiveRemoteSession {
            if snap.escapeToEnglish,
               type == .keyDown,
               !repeated,
               keyCode == VirtualKeyCode.escape,
               mods.isEmpty,
               snap.localIsKorean {
                actionQueue.async { [weak self] in self?.onEscapeToEnglish?() }
            }

            if snap.swapBackquoteInKorean,
               snap.localIsKorean,
               (type == .keyDown || type == .keyUp),
               keyCode == VirtualKeyCode.grave,
               mods.isEmpty {
                var backtick: UniChar = 0x0060
                event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &backtick)
            }
        }

        // Strict FIFO HoldGate: while armed, buffer ALL keyDown/keyUp/repeat/flagsChanged with metadata!
        if holdGate.isArmed, let copy = event.copy() {
            let holdKind = holdGateKind(for: type, repeated: repeated)
            let (buffered, overflow) = holdGate.enqueueIfArmed(copy, kind: holdKind, keyCode: keyCode, now: now)
            if let overflow {
                cancelHoldTimer()
                repostEvents(overflow, tap: .cghidEventTap)
            }
            if buffered {
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Session Tap Callback (Remote Host Receiver: Authenticated In-Band Carriers + FIFO Hold + Anti-Leak)

    private func handleSessionEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let sessionTap { CGEvent.tapEnable(tap: sessionTap, enable: true) }
            sessionSwallowedRemoteActionKeys.removeAll()
            sessionSwallowedRemoteMouseButtons.removeAll()
            VirtualKeyCode.setRemoteFnOrGlobeHeld(false)
            let drained = sessionHoldGate.flush(reason: .tapDisabled, discard: false)
            cancelSessionHoldTimer()
            repostEvents(drained, tap: .cgSessionEventTap)
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker {
            return Unmanaged.passUnretained(event)
        }

        // Always drain matching Drag/Up, autorepeat KeyDown, or KeyUp for any already-swallowed session
        // remote action gesture BEFORE `!snap.enabled || snap.paused` or `isRecordingTrigger` early returns.
        if type == .otherMouseDragged || type == .otherMouseUp {
            let btn = event.getIntegerValueField(.mouseEventButtonNumber)
            if sessionSwallowedRemoteMouseButtons.contains(btn) {
                if type == .otherMouseUp {
                    sessionSwallowedRemoteMouseButtons.remove(btn)
                }
                return nil
            }
            if hidTap == nil && swallowedRemoteMouseButtons.contains(btn) {
                if type == .otherMouseUp {
                    swallowedRemoteMouseButtons.remove(btn)
                }
                return nil
            }
        } else if type == .keyUp {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            if sessionSwallowedRemoteActionKeys.remove(kc) != nil {
                return nil
            }
            if hidTap == nil && swallowedRemoteActionKeys.remove(kc) != nil {
                return nil
            }
        } else if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            if sessionSwallowedRemoteActionKeys.contains(kc) {
                return nil
            }
            if hidTap == nil && swallowedRemoteActionKeys.contains(kc) {
                return nil
            }
        }

        let snap = currentSnapshot()
        guard snap.enabled && !snap.paused else {
            if sessionHoldGate.isArmed {
                let drained = sessionHoldGate.flush(reason: .manualReset, discard: false)
                cancelSessionHoldTimer()
                repostEvents(drained, tap: .cgSessionEventTap)
            }
            return Unmanaged.passUnretained(event)
        }

        let srcPID = event.getIntegerValueField(.eventSourceUnixProcessID)
        let injectorName = (srcPID != 0) ? processName(for: srcPID) : ""
        let isRemoteServer = (srcPID != 0) && isRemoteHostServerName(injectorName)

        // Fallback when `.cghidEventTap` is unavailable (e.g. Accessibility granted but Input Monitoring
        // not yet granted on macOS 15/26): handle both local/Karabiner keyboard triggers AND mouse-click
        // modifier/hold-gate cancellation on the session tap so switching keeps working smoothly!
        if !isRemoteServer {
            if hidTap == nil {
                return handleHIDEvent(type: type, event: event)
            }
            // Also catch synthetic shortcuts/buttons injected directly at `.cgSessionEventTap`
            // (e.g. Logi Options+ app-specific profiles posting `⌃⌘←`/`⌃⌘→` directly to session tap).
            if !snap.isRecordingTrigger,
               event.getIntegerValueField(.eventSourceUserData) != Self.macSuiteSyntheticMarker {
                if handleSessionRemoteActionEvent(type: type, event: event, snap: snap) {
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            || type == .otherMouseUp || type == .otherMouseDragged {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged && (keyCode == VirtualKeyCode.functionKey || keyCode == VirtualKeyCode.globe) {
            VirtualKeyCode.setRemoteFnOrGlobeHeld(event.flags.contains(.maskSecondaryFn))
        } else if !VirtualKeyCode.isAnyFnOrGlobeHeld() {
            if event.flags.contains(.maskSecondaryFn),
               (((type == .keyDown || type == .keyUp) && VirtualKeyCode.isRegularTypingKey(keyCode))
                   || (type == .flagsChanged && VirtualKeyCode.standardModifierKeys.contains(keyCode))) {
                event.flags.remove(.maskSecondaryFn)
                _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(
                    preserving: event.flags,
                    isModifierTransition: type == .flagsChanged,
                    syntheticMarker: syntheticMarker
                )
            }
            if hidTap == nil && type == .keyUp && VirtualKeyCode.navAndLowerFunctionKeys.contains(keyCode) {
                let marker = syntheticMarker
                actionQueue.asyncAfter(deadline: .now() + 0.008) {
                    _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(syntheticMarker: marker)
                }
            }
        }
        let mods = NormalizedModifiers(cgFlags: event.flags)
        let now = ProcessInfo.processInfo.systemUptime
        let repeated = (type == .keyDown) && (event.getIntegerValueField(.keyboardEventAutorepeat) != 0)

        if snap.diagnosticsMonitorOpen && type == .keyDown {
            let msg = "[SESSION] Remote-injected keyDown code=\(keyCode) (\(VirtualKeyCode.displayName(for: keyCode))) from \(injectorName) (pid \(srcPID)) paired=\(snap.hasActivePairedController)"
            actionQueue.async { [weak self] in self?.onDiagnosticEvent?(msg) }
        }

        // Security gate: ONLY trust in-band carrier / probe F-keys when an HMAC-authenticated paired controller is active!
        if snap.hasActivePairedController {
            // 1. In-Band Probe Carrier (default F20)
            if (type == .keyDown || type == .keyUp) && keyCode == snap.carrierPair.probeKeyCode && mods.isEmpty {
                if type == .keyDown && !repeated {
                    actionQueue.async { [weak self] in
                        self?.onInBandProbeReceived?(injectorName, now)
                    }
                } else if type == .keyUp {
                    _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(syntheticMarker: syntheticMarker)
                }
                return nil
            }

            // 2. In-Band Language Carrier (default F16 = Korean, F17 = English)
            if (type == .keyDown || type == .keyUp) && mods.isEmpty, let targetLang = snap.carrierPair.language(for: keyCode) {
                if type == .keyDown && !repeated {
                    // Synchronously arm sessionHoldGate so characters right behind the carrier wait for the switch!
                    let sessionGen = armSessionHoldGateOnTapThread(maxDuration: 0.032, now: now)
                    actionQueue.async { [weak self] in
                        self?.onInBandCarrierReceived?(targetLang, injectorName, sessionGen)
                    }
                } else if type == .keyUp {
                    _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(syntheticMarker: syntheticMarker)
                }
                return nil
            }

            // 3. Anti-Leak Guard: suppress leaked raw triggers (e.g. F18) from the paired controller
            if type == .keyDown || type == .keyUp {
                let isOwnedTrigger = snap.activeTriggers.contains {
                    $0.kind == .ownedKey && $0.keyCode == keyCode && $0.modifiers == mods
                }
                if isOwnedTrigger {
                    if type == .keyUp {
                        _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(syntheticMarker: syntheticMarker)
                    }
                    return nil
                }
            }
        } else {
            // Unpaired client (e.g. Windows PC or Mac without TailIME): allow recognized Hangul/trigger keys to switch locally
            if type == .keyDown && !repeated {
                let matchesTrigger = snap.activeTriggers.first {
                    $0.kind == .ownedKey && $0.keyCode == keyCode && $0.modifiers == mods
                }
                if let spec = matchesTrigger {
                    let sessionGen = armSessionHoldGateOnTapThread(maxDuration: 0.028, now: now)
                    actionQueue.async { [weak self] in
                        self?.onLocalTriggerFired?(spec, true, sessionGen, true)
                    }
                    return nil
                }
            } else if type == .keyUp {
                let matchesTrigger = snap.activeTriggers.contains {
                    $0.kind == .ownedKey && $0.keyCode == keyCode && $0.modifiers == mods
                }
                if matchesTrigger {
                    _ = VirtualKeyCode.clearLatchedSecondaryFnIfUnheld(syntheticMarker: syntheticMarker)
                    return nil
                }
            }
        }

        // Strict FIFO sessionHoldGate: hold remote-injected keys arriving right after a carrier until switch lands!
        if sessionHoldGate.isArmed, let copy = event.copy() {
            let holdKind = holdGateKind(for: type, repeated: repeated)
            let (buffered, overflow) = sessionHoldGate.enqueueIfArmed(copy, kind: holdKind, keyCode: keyCode, now: now)
            if let overflow {
                cancelSessionHoldTimer()
                repostEvents(overflow, tap: .cgSessionEventTap)
            }
            if buffered {
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Key Recording Helper

    private func handleRecordingEvent(
        type: CGEventType,
        keyCode: Int64,
        mods: NormalizedModifiers,
        rawFlags: UInt64,
        now: TimeInterval,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .keyDown {
            recordingPendingMod = nil
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            if keyCode == VirtualKeyCode.escape && mods.isEmpty {
                updateSnapshot { $0.isRecordingTrigger = false }
                return nil
            }
            let spec = TriggerSpec(keyCode: keyCode, modifiers: mods, kind: .ownedKey, origin: .userRecorded)
            updateSnapshot { $0.isRecordingTrigger = false }
            DispatchQueue.main.async { [weak self] in
                self?.onRecordedTrigger?(spec)
            }
            return nil
        }
        if type == .keyUp {
            return nil
        }
        if type == .flagsChanged {
            if VirtualKeyCode.standaloneModifierTapKeys.contains(keyCode) {
                let singleModPressed = mods.rawValue.nonzeroBitCount == 1
                if singleModPressed {
                    recordingPendingMod = (keyCode, now)
                } else if mods.isEmpty, let pending = recordingPendingMod, pending.keyCode == keyCode, now - pending.downAt < 0.5 {
                    recordingPendingMod = nil
                    let spec = TriggerSpec(keyCode: keyCode, modifiers: [], kind: .modifierTap, origin: .userRecorded)
                    updateSnapshot { $0.isRecordingTrigger = false }
                    DispatchQueue.main.async { [weak self] in
                        self?.onRecordedTrigger?(spec)
                    }
                } else {
                    recordingPendingMod = nil
                }
            }
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: - HoldGate Helpers (Always called on tap thread)

    private func armHoldGateOnTapThread(
        maxDuration: TimeInterval,
        now: TimeInterval,
        discardOnTimeout: Bool = false
    ) -> UInt64 {
        let gen = holdGate.arm(now: now, maxDuration: maxDuration, discardOnAutoFlush: discardOnTimeout)
        let effectiveDelay = max(0.005, holdGate.deadlineAt - now)
        scheduleHoldTimeout(generation: gen, delay: effectiveDelay, discardOnTimeout: holdGate.discardOnAutoFlush)
        return gen
    }

    private func armSessionHoldGateOnTapThread(
        maxDuration: TimeInterval,
        now: TimeInterval,
        discardOnTimeout: Bool = false
    ) -> UInt64 {
        let gen = sessionHoldGate.arm(now: now, maxDuration: maxDuration, discardOnAutoFlush: discardOnTimeout)
        let effectiveDelay = max(0.005, sessionHoldGate.deadlineAt - now)
        scheduleSessionHoldTimeout(generation: gen, delay: effectiveDelay, discardOnTimeout: sessionHoldGate.discardOnAutoFlush)
        return gen
    }

    private func scheduleHoldTimeout(generation: UInt64, delay: TimeInterval, discardOnTimeout: Bool = false) {
        cancelHoldTimer()
        let timer = DispatchSource.makeTimerSource(queue: holdTimerQueue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            self?.flushHoldGateAsync(reason: .timeout, expectedGeneration: generation, discard: discardOnTimeout)
        }
        timer.resume()
        holdGateTimer = timer
    }

    private func cancelHoldTimer() {
        holdGateTimer?.cancel()
        holdGateTimer = nil
    }

    private func scheduleSessionHoldTimeout(generation: UInt64, delay: TimeInterval, discardOnTimeout: Bool = false) {
        cancelSessionHoldTimer()
        let timer = DispatchSource.makeTimerSource(queue: holdTimerQueue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            self?.flushSessionHoldGateAsync(reason: .timeout, expectedGeneration: generation, discard: discardOnTimeout)
        }
        timer.resume()
        sessionHoldTimer = timer
    }

    private func cancelSessionHoldTimer() {
        sessionHoldTimer?.cancel()
        sessionHoldTimer = nil
    }

    private func holdGateKind(for type: CGEventType, repeated: Bool) -> HoldGateEventKind {
        switch type {
        case .keyDown: return repeated ? .autoRepeat : .keyDown
        case .keyUp: return .keyUp
        default: return .flagsChanged
        }
    }

    private func repostEvents(_ events: [CGEvent], tap: CGEventTapLocation) {
        guard !events.isEmpty else { return }
        let effectiveTap: CGEventTapLocation = (tap == .cghidEventTap && hidTap == nil)
            ? .cgSessionEventTap
            : tap
        for ev in events {
            ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            ev.post(tap: effectiveTap)
        }
    }

    private func handleSessionRemoteActionEvent(type: CGEventType, event: CGEvent, snap: TapRuntimeSnapshot) -> Bool {
        switch type {
        case .otherMouseDragged, .otherMouseUp:
            let btn = event.getIntegerValueField(.mouseEventButtonNumber)
            if sessionSwallowedRemoteMouseButtons.contains(btn) {
                if type == .otherMouseUp {
                    sessionSwallowedRemoteMouseButtons.remove(btn)
                }
                return true
            }
            return false

        case .otherMouseDown:
            guard snap.remoteActionsEnabled,
                  snap.hasPairedRemoteActionTarget,
                  snap.remoteContext.hasActiveRemoteSession else {
                return false
            }
            let btn = event.getIntegerValueField(.mouseEventButtonNumber)
            if let rule = RemoteActionMatcher.matchMouseButton(btn, in: snap.remoteActionRules) {
                sessionSwallowedRemoteMouseButtons.insert(btn)
                actionQueue.async { [weak self] in
                    self?.onRemoteActionTriggered?(rule, snap.remoteContext)
                }
                return true
            }
            return false

        case .keyUp:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            return sessionSwallowedRemoteActionKeys.remove(keyCode) != nil

        case .keyDown:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if repeated && sessionSwallowedRemoteActionKeys.contains(keyCode) {
                return true
            }
            guard !repeated,
                  snap.remoteActionsEnabled,
                  snap.hasPairedRemoteActionTarget,
                  snap.remoteContext.hasActiveRemoteSession else {
                return false
            }
            let mods = NormalizedModifiers(cgFlags: event.flags)
            if let rule = RemoteActionMatcher.matchShortcut(keyCode: keyCode, modifiers: mods, in: snap.remoteActionRules) {
                sessionSwallowedRemoteActionKeys.insert(keyCode)
                actionQueue.async { [weak self] in
                    self?.onRemoteActionTriggered?(rule, snap.remoteContext)
                }
                return true
            }
            return false

        default:
            return false
        }
    }

    // MARK: - Process Name Lookup (Cached)

    private func processName(for pid: Int64) -> String {
        if let cached = pidNameCache[pid] { return cached }
        var buf = [CChar](repeating: 0, count: 1024)
        let name: String
        if tailime_pid_path(pid_t(pid), &buf, Int32(buf.count)) {
            let path = String(cString: buf)
            name = (path as NSString).lastPathComponent
        } else {
            name = ""
        }
        if pidNameCache.count > 128 {
            pidNameCache.removeAll(keepingCapacity: true)
        }
        pidNameCache[pid] = name
        return name
    }

    private func isRemoteHostServerPID(_ pid: Int64) -> Bool {
        isRemoteHostServerName(processName(for: pid))
    }

    private func isRemoteHostServerName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return RemoteViewerCatalog.hostServerProcessNames.contains { lower.contains($0) }
    }
}
