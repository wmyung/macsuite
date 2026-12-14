import AppKit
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
            self?.checkAndWarmSync(force: force)
        }
    }

    private func checkAndWarmSync(force: Bool) {
        let running = tailime_mach_service_exists("com.apple.inputswitcher.running")
        lock.lock()
        _isRunning = running
        let now = ProcessInfo.processInfo.systemUptime
        let shouldKick = !running && isMacOS26OrLater
            && tailime_mach_service_exists("com.apple.inputswitcher.startup")
            && (force || now - lastKickstartAt >= 10.0)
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
        try? task.run()
        task.waitUntilExit()

        // Poll briefly on background queue so status reflects warm state
        for _ in 0..<40 {
            if tailime_mach_service_exists("com.apple.inputswitcher.running") {
                lock.lock()
                _isRunning = true
                lock.unlock()
                return
            }
            usleep(10_000)
        }
    }
}

/// Runtime-resolved TSM port helper (benchmarked from `laishulu/macism`).
/// Sends message ID 7 directly to the key-focused process's `com.apple.tsm.portname`,
/// avoiding the notorious macOS Carbon TIS bug where CJK sources update the menu bar
/// without updating the focused app's input context.
enum TSMDirectBridge {
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let ipcQueue = DispatchQueue(label: "com.tailime.tsm-direct", qos: .userInteractive)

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

    private static func sym<T>(_ name: String, _: T.Type) -> T? {
        dlsym(rtldDefault, name).map { unsafeBitCast($0, to: T.self) }
    }

    private static func candidateFocusPIDs() -> [pid_t] {
        var pids: [pid_t] = []
        if let keyFocus = sym("CPSGetKeyFocusProcess", KeyFocusFn.self),
           let psnToPID = sym("GetProcessPID", PSNToPIDFn.self) {
            var psn = ProcessSerialNumber()
            var ignored: DarwinBoolean = false
            var pid: pid_t = -1
            if keyFocus(&psn, &ignored) == 0, psnToPID(&psn, &pid) == noErr, pid > 0 {
                pids.append(pid)
            }
        }
        // Fallback / complement: if CPSGetKeyFocusProcess failed or returned a floating helper
        // (e.g. RustDesk --cm) while an Electron/AppKit app is actually frontmost, include frontmostApplication PID!
        if let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontPID > 0,
           !pids.contains(frontPID) {
            pids.append(frontPID)
        }
        return pids
    }

    /// Returns true when the private TSM per-process port symbols resolved successfully at runtime.
    static var isAvailable: Bool {
        sym("CFMessagePortCreatePerProcessRemote", RemotePortFn.self) != nil
            && sym("_CreateFlattenedInputSource", FlattenFn.self) != nil
    }

    /// Returns true when `CPSGetKeyFocusProcess` and `NSWorkspace.shared.frontmostApplication`
    /// report different PIDs (e.g. a floating `RustDesk --cm` connection bar over a frontmost
    /// Electron/Chromium app), which can cause `TextInputSwitcher` to log
    /// `target app and typing focus mismatch` and skip activating `KIM_Extension`.
    static func hasFocusMismatch() -> Bool {
        candidateFocusPIDs().count > 1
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

    enum DirectOutcome: Equatable {
        case succeeded
        case selfFocused
        case failed
    }

    /// Asynchronously asks the currently focused app(s) to switch directly to `source` via `com.apple.tsm.portname`.
    /// All Carbon/AppKit work (`TISInputSource`, `_CreateFlattenedInputSource`, `NSWorkspace`) executes on the
    /// calling main thread, while the `CFMessagePortSendRequest` IPC runs off-main on a `.userInteractive` serial
    /// queue with a bounded 60ms timeout per PID. `isCurrent` is polled before each per-PID send so superseded
    /// or timed-out switches abort immediately instead of inverting a newer switch request.
    static func selectInFocusedAppAsync(
        _ source: TISInputSource,
        isCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping (DirectOutcome) -> Void
    ) {
        guard let remotePort = sym("CFMessagePortCreatePerProcessRemote", RemotePortFn.self),
              let flatten = sym("_CreateFlattenedInputSource", FlattenFn.self) else {
            completion(.failed)
            return
        }

        let selfPID = getpid()
        let allPIDs = candidateFocusPIDs()
        let remotePIDs = allPIDs.filter { $0 != selfPID }
        if remotePIDs.isEmpty {
            // When MacSuite itself is the focused process, skip remote Mach IPC to self and let
            // caller invoke `TISSelectInputSource` directly on the main thread (works in-process).
            completion(allPIDs.contains(selfPID) ? .selfFocused : .failed)
            return
        }

        var flatRef: Unmanaged<AnyObject>?
        guard flatten(source, &flatRef).boolValue,
              let flat = flatRef?.takeRetainedValue() else {
            completion(.failed)
            return
        }

        let request = ["tsmInputSourceSelectedInpSrcKey": flat] as CFDictionary
        guard let cfData = CFPropertyListCreateData(nil, request, .xmlFormat_v1_0, 0, nil)?.takeRetainedValue() else {
            completion(.failed)
            return
        }
        let payload = cfData as Data

        ipcQueue.async {
            let bridged = payload as CFData
            var anySucceeded = false
            for pid in remotePIDs {
                guard isCurrent() else { break }
                if sendSelectRequest(bridged, toPID: pid, remotePort: remotePort) {
                    anySucceeded = true
                }
            }
            DispatchQueue.main.async {
                completion(anySucceeded ? .succeeded : .failed)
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
        let frontmostPID: pid_t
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
    private(set) var lastKoreanSwitchHealthy: Bool = true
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
        if overrideAdvancedExternally,
           info.language == .korean,
           !KoreanLayoutHealthPolicy.isZombieKorean(inputSourceID: info.id, layoutID: currentKeyboardLayoutID()),
           let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontPID > 0, frontPID != getpid() {
            verifiedKoreanPID = frontPID
        }
        if let pending = pendingSwitchCompletion,
           generationTracker.isCurrent(pending.gen) {
            let ready: Bool
            if let targetLang = pending.targetLang {
                ready = isSourceHealthyForPending(
                    info,
                    targetLang: targetLang,
                    wasPreviouslyKorean: pending.wasPreviouslyKorean,
                    overrideCountBefore: pending.overrideCountBefore,
                    frontmostPID: pending.frontmostPID,
                    forceVerifyActivation: pending.forceVerifyActivation
                )
            } else {
                ready = !KoreanLayoutHealthPolicy.isZombieKorean(
                    inputSourceID: info.id,
                    layoutID: currentKeyboardLayoutID()
                )
            }
            if ready {
                lastKoreanSwitchHealthy = true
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
        frontmostPID: pid_t,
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
            frontmostPID: frontmostPID,
            verifiedKoreanPID: verifiedKoreanPID,
            forceVerifyActivation: forceVerifyActivation
        )
        if !needsHeal && overrideChanged && frontmostPID > 0 && frontmostPID != getpid() {
            verifiedKoreanPID = frontmostPID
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
        if !switcherWaker.isRunning {
            switcherWaker.checkAndWarmAsync(force: false)
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let overrideBefore = layoutOverridePasteboard.changeCount
        pendingSwitchCompletion = PendingSwitch(
            gen: gen,
            targetLang: nil,
            wasPreviouslyKorean: KoreanLayoutHealthPolicy.requiresHangulKeyboardLayout(sourceID: currentInputSource()?.id),
            overrideCountBefore: overrideBefore,
            frontmostPID: frontPID,
            forceVerifyActivation: false,
            completion: completion
        )
        _ = postSyntheticHotkeyPulse(hotkey)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.completePendingSwitch(expectedGeneration: gen, info: self.currentInputSource())
        }
        pendingVerificationWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: work)
    }

    /// Deterministically switches to an absolute target language (`.korean` or `.english`).
    /// Never double-toggles when already on the target language, and always cancels any stale
    /// delayed verification from an earlier switch BEFORE returning.
    ///
    /// Prefers direct per-process TSM IPC (`TSMDirectBridge` -> `com.apple.tsm.portname`, msg ID 7)
    /// over macOS `TextInputSwitcher` hotkey pulses (`F18` / `Ctrl+Space`) because direct TSM is both
    /// 3-4x faster (4-9ms vs 20-35ms) and immune to macOS `TextInputSwitcher`'s persistent
    /// `target app and typing focus mismatch` bug on Electron/Chromium/ViewBridge apps.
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
        if targetLang != .korean {
            lastKoreanSwitchHealthy = true
        }

        let hadInFlightDirect = generationTracker.hasInFlightDirectSwitch
        let directAvailable = TSMDirectBridge.isAvailable
        let alreadyAtTarget = isSourceHealthyForTarget(current, targetLang: targetLang)
        let shouldForceDirect = InputSwitchPathPolicy.shouldForceDirectResync(
            forceDirectWhenAtTarget: forceDirectWhenAtTarget,
            directTSMAvailable: directAvailable
        )
        let needsInitialHeal = (targetLang == .korean)
            && current?.language == .korean
            && KoreanLayoutHealthPolicy.needsKoreanActivationHeal(
                inputSourceID: current?.id,
                layoutID: currentKeyboardLayoutID(),
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideChanged: false,
                frontmostPID: frontPID,
                verifiedKoreanPID: verifiedKoreanPID,
                forceVerifyActivation: forceDirectWhenAtTarget
            )
        if let current,
           !shouldForceDirect,
           !needsInitialHeal,
           generationTracker.canShortCircuitAlreadyAtTarget(alreadyAtTarget) {
            if targetLang == .korean {
                lastKoreanSwitchHealthy = true
            }
            completion?(current)
            return
        }

        guard let targetTIS = resolveTargetTISSource(for: targetLang) else {
            if targetLang == .korean {
                lastKoreanSwitchHealthy = false
            }
            completion?(current)
            return
        }

        let isHealthyNow: (InputSourceInfo?) -> Bool = { [weak self] info in
            guard let self else { return false }
            let healthy = self.isSourceHealthyForPending(
                info,
                targetLang: targetLang,
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideCountBefore: overrideCountBefore,
                frontmostPID: frontPID,
                forceVerifyActivation: forceDirectWhenAtTarget
            )
            if targetLang == .korean && healthy {
                self.lastKoreanSwitchHealthy = true
            }
            return healthy
        }
        let needsHealNow: (InputSourceInfo?) -> Bool = { [weak self] info in
            guard let self, targetLang == .korean, info?.language == .korean else { return false }
            return !self.isSourceHealthyForPending(
                info,
                targetLang: .korean,
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideCountBefore: overrideCountBefore,
                frontmostPID: frontPID,
                forceVerifyActivation: forceDirectWhenAtTarget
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
            if !switcherWaker.isRunning {
                switcherWaker.checkAndWarmAsync(force: false)
            }
            pendingSwitchCompletion = PendingSwitch(
                gen: gen,
                targetLang: targetLang,
                wasPreviouslyKorean: wasPreviouslyKorean,
                overrideCountBefore: overrideCountBefore,
                frontmostPID: frontPID,
                forceVerifyActivation: forceDirectWhenAtTarget,
                completion: completion
            )
            if postSyntheticHotkeyPulse(hotkey) {
                let verify = DispatchWorkItem { [weak self] in
                    guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                    let nowInfo = self.currentInputSource()
                    if isHealthyNow(nowInfo) {
                        self.completePendingSwitch(expectedGeneration: gen, info: nowInfo)
                        return
                    }
                    if needsHealNow(nowInfo) {
                        self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                        return
                    }
                    _ = TISSelectInputSource(targetTIS)
                    let afterTISWork = DispatchWorkItem { [weak self] in
                        guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                        let afterInfo = self.currentInputSource()
                        if needsHealNow(afterInfo) {
                            self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                            return
                        }
                        if targetLang == .korean {
                            self.lastKoreanSwitchHealthy = isHealthyNow(afterInfo)
                        }
                        self.completePendingSwitch(expectedGeneration: gen, info: afterInfo)
                    }
                    self.pendingVerificationWork = afterTISWork
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: afterTISWork)
                }
                pendingVerificationWork = verify
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.150, execute: verify)
                return
            }
            pendingSwitchCompletion = nil
        }

        // Primary deterministic direct TSM path (`com.apple.tsm.portname`, msg ID 7) with
        // `TISSelectInputSource` + optional hotkey pulse + Zombie/Detached Korean transient focus self-healing.
        pendingSwitchCompletion = PendingSwitch(
            gen: gen,
            targetLang: targetLang,
            wasPreviouslyKorean: wasPreviouslyKorean,
            overrideCountBefore: overrideCountBefore,
            frontmostPID: frontPID,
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

        let finishWithFallback: (_ allowPulseFirst: Bool) -> Void = { [weak self] allowPulseFirst in
            guard let self,
                  !fallbackStarted,
                  self.generationTracker.isCurrent(gen),
                  self.pendingSwitchCompletion?.gen == gen else { return }
            fallbackStarted = true
            self.pendingVerificationWork?.cancel()
            self.pendingVerificationWork = nil

            let nowInfo = self.currentInputSource()
            if !allowPulseFirst && isHealthyNow(nowInfo) {
                self.completePendingSwitch(expectedGeneration: gen, info: nowInfo)
                return
            }
            if !allowPulseFirst && needsHealNow(nowInfo) {
                self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                return
            }

            if allowPulseFirst,
               canFallbackPulse,
               nowInfo?.language != targetLang,
               let hotkey = self.hotkeysSnapshot.preferredPulseHotkey {
                if !self.switcherWaker.isRunning {
                    self.switcherWaker.checkAndWarmAsync(force: false)
                }
                if self.postSyntheticHotkeyPulse(hotkey) {
                    scheduleFallbackWork(0.050) { [weak self] in
                        guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                        let afterPulse = self.currentInputSource()
                        if isHealthyNow(afterPulse) {
                            self.completePendingSwitch(expectedGeneration: gen, info: afterPulse)
                            return
                        }
                        if needsHealNow(afterPulse) {
                            self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                            return
                        }
                        _ = TISSelectInputSource(targetTIS)
                        scheduleFallbackWork(0.015) { [weak self] in
                            guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                            let afterTIS = self.currentInputSource()
                            if needsHealNow(afterTIS) {
                                self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                                return
                            }
                            if targetLang == .korean {
                                self.lastKoreanSwitchHealthy = isHealthyNow(afterTIS)
                            }
                            self.completePendingSwitch(expectedGeneration: gen, info: afterTIS)
                        }
                    }
                    return
                }
            }

            _ = TISSelectInputSource(targetTIS)
            scheduleFallbackWork(0.015) { [weak self] in
                guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                let afterTIS = self.currentInputSource()
                if needsHealNow(afterTIS) {
                    self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                    return
                }
                if afterTIS?.language != targetLang,
                   canFallbackPulse,
                   let hotkey = self.hotkeysSnapshot.preferredPulseHotkey {
                    if !self.switcherWaker.isRunning {
                        self.switcherWaker.checkAndWarmAsync(force: false)
                    }
                    if self.postSyntheticHotkeyPulse(hotkey) {
                        scheduleFallbackWork(0.035) { [weak self] in
                            guard let self, self.generationTracker.isCurrent(gen), self.pendingSwitchCompletion?.gen == gen else { return }
                            let finalAfterPulse = self.currentInputSource()
                            if needsHealNow(finalAfterPulse) {
                                self.healZombieKoreanViaTransientFocus(targetTIS: targetTIS, expectedGeneration: gen)
                                return
                            }
                            if targetLang == .korean {
                                self.lastKoreanSwitchHealthy = isHealthyNow(finalAfterPulse)
                            }
                            self.completePendingSwitch(expectedGeneration: gen, info: finalAfterPulse)
                        }
                        return
                    }
                }
                if targetLang == .korean {
                    self.lastKoreanSwitchHealthy = isHealthyNow(afterTIS)
                }
                self.completePendingSwitch(expectedGeneration: gen, info: afterTIS)
            }
        }

        // When direct TSM fails on a non-TSM external app while switching to a CJK input method (not keyboard layout),
        // defer `TISSelectInputSource` so we can try the hotkey pulse first without prematurely flipping global TIS.
        let deferTISOnFailure = !isKeyboardLayout && canFallbackPulse

        // Bounded 140ms hard-cap timer guarantees completion even if a busy helper stalls the off-main TSM IPC queue.
        // Marks `timedOut = true` first so any queued IPC work for `gen` aborts instead of executing late out of order.
        let hardCap = DispatchWorkItem {
            timedOut.withLock { $0 = true }
            finishWithFallback(deferTISOnFailure)
        }
        pendingVerificationWork = hardCap
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.140, execute: hardCap)

        selectDirectly(
            targetTIS,
            expectedGeneration: gen,
            deferTISOnFailure: deferTISOnFailure,
            abortedFlag: timedOut
        ) { [weak self] outcome in
            guard let self,
                  self.generationTracker.isCurrent(gen),
                  !timedOut.withLock({ $0 }),
                  self.pendingSwitchCompletion != nil else { return }

            if outcome == .failed && deferTISOnFailure {
                // Direct TSM failed on a non-TSM app for CJK: fall back to hotkey pulse before touching global TIS.
                finishWithFallback(true)
                return
            }

            if isHealthyNow(self.currentInputSource()) {
                // Direct TSM IPC (or in-process self-focused TIS) already landed on healthy targetLang (~4-9ms).
                finishWithFallback(false)
                return
            }
            // Wait briefly for macOS TIS / KIM_Extension Overriding keyboard before running fallback or Zombie/Detached Korean heal.
            self.pendingVerificationWork?.cancel()
            let directFallback = DispatchWorkItem {
                finishWithFallback(false)
            }
            self.pendingVerificationWork = directFallback
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: directFallback)
        }
    }

    /// Self-heals macOS "Zombie Korean" (`tis=com.apple.inputmethod.Korean.*` while `layout=ABC/US`
    /// because Electron/Chromium/ViewBridge skipped `KIM_Extension`'s `Activate Server` + `Overriding keyboard`).
    /// Runs ONLY when `isCurrentSourceZombieKorean` is confirmed true, using an invisible 1x1 offscreen
    /// `NSWindow`/`NSTextView` focus handoff (~44ms) that forces `KIM_Extension` to override the layout to
    /// `*Hangul` and refreshes the frontmost app's IMK XPC session.
    private func canSafelyContinueTransientHeal() -> Bool {
        let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any]
        return !IsSecureEventInputEnabled()
            && !RemoteActionScreenLockEvaluator.isLockedOrUnavailable(sessionDict: sessionDict)
            && (shouldAllowTransientHeal?() ?? true)
    }

    private func healZombieKoreanViaTransientFocus(
        targetTIS: TISInputSource,
        expectedGeneration gen: UInt64
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard canSafelyContinueTransientHeal(),
              !isPerformingTransientHeal,
              (now - lastTransientHealAt) >= 0.45,
              let prevFront = NSWorkspace.shared.frontmostApplication,
              prevFront.processIdentifier != getpid(),
              prevFront.activationPolicy == .regular else {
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
            _ = postSyntheticHotkeyPulse(hotkey)
            return
        }
        selectDirectly(target, expectedGeneration: gen)
    }

    private func selectDirectly(
        _ source: TISInputSource,
        expectedGeneration gen: UInt64,
        deferTISOnFailure: Bool = false,
        abortedFlag: OSAllocatedUnfairLock<Bool>? = nil,
        completion: ((TSMDirectBridge.DirectOutcome) -> Void)? = nil
    ) {
        let isKeyboardLayout = (describe(source)?.isKeyboardLayout == true)
        let tracker = generationTracker
        tracker.beginInFlightDirectSwitch()
        let stillActive: @Sendable () -> Bool = {
            guard tracker.isCurrent(gen) else { return false }
            if let abortedFlag, abortedFlag.withLock({ $0 }) { return false }
            return true
        }
        // First try TSMDirectBridge off-main (macism trick — reliably activates Korean 2-Set in focused app(s))
        TSMDirectBridge.selectInFocusedAppAsync(source, isCurrent: stillActive) { [weak self] outcome in
            tracker.endInFlightDirectSwitch()
            guard self != nil, stillActive() else { return }
            switch outcome {
            case .succeeded:
                if isKeyboardLayout {
                    // Mirror plain keyboard layouts so menu bar stays in sync immediately
                    _ = TISSelectInputSource(source)
                }
            case .selfFocused:
                // MacSuite itself is focused: in-process TISSelectInputSource activates directly
                _ = TISSelectInputSource(source)
            case .failed:
                if !deferTISOnFailure || isKeyboardLayout {
                    _ = TISSelectInputSource(source)
                }
            }
            completion?(outcome)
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
