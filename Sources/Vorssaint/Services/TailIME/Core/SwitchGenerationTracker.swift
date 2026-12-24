import Foundation

/// Thread-safe generation & in-flight direct-IPC tracker for asynchronous input-source switching.
///
/// Guarantees two invariants across the main thread and the off-main TSM IPC serial queue:
/// 1. Any queued TSM IPC send checks `isCurrent(gen)` before executing so superseded requests abort immediately.
/// 2. While an earlier direct TSM IPC is still in-flight (`hasInFlightDirectSwitch == true`), a newer switch
///    to the *currently reported* language (e.g., EN -> in-flight KO -> EN) is NEVER short-circuited and NEVER
///    downgraded to a relative hotkey toggle — it queues its deterministic absolute target behind the in-flight
///    IPC on the same serial queue so the final OS state strictly matches the latest request.
public final class SwitchGenerationTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var _generation: UInt64 = 0
    private var _inFlightDirectCount: Int = 0

    public init() {}

    @discardableResult
    public func advance() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        _generation &+= 1
        return _generation
    }

    public var currentGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return _generation
    }

    public func isCurrent(_ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return _generation == gen
    }

    public func beginInFlightDirectSwitch() {
        lock.lock()
        _inFlightDirectCount += 1
        lock.unlock()
    }

    public func endInFlightDirectSwitch() {
        lock.lock()
        _inFlightDirectCount = max(0, _inFlightDirectCount - 1)
        lock.unlock()
    }

    public var hasInFlightDirectSwitch: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _inFlightDirectCount > 0
    }

    /// Returns true ONLY when the currently reported source already matches the target AND
    /// no older direct TSM IPC is in-flight that could still change the source away from target.
    public func canShortCircuitAlreadyAtTarget(_ alreadyMatches: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return alreadyMatches && _inFlightDirectCount == 0
    }
}

/// Primary execution path selected for deterministic language switching.
public enum InputSwitchExecutionPath: Equatable, Sendable {
    case directTSM
    case hotkeyPulse
}

/// Pure, testable decision logic for TailIME input source switching.
public enum InputSwitchPathPolicy {
    /// Prefers direct per-process TSM Mach IPC (`com.apple.tsm.portname`, message ID 7) whenever
    /// available because macOS `TextInputSwitcher` hotkey pulses (`F18` / `Ctrl+Space`) are slower
    /// (20-35ms vs 4-9ms) and can enter a persistent `target app and typing focus mismatch` state
    /// on Electron/Chromium/ViewBridge apps where global TIS flips but `KIM_Extension` never activates.
    /// Never selects a relative `.hotkeyPulse` toggle when `alreadyAtTarget` is true.
    public static func primaryPath(
        directTSMAvailable: Bool,
        allowHotkeyPulse: Bool,
        hadInFlightDirect: Bool,
        enabledSourceCount: Int,
        hasPreferredPulseHotkey: Bool,
        alreadyAtTarget: Bool = false
    ) -> InputSwitchExecutionPath {
        if directTSMAvailable {
            return .directTSM
        }
        if allowHotkeyPulse && !alreadyAtTarget && !hadInFlightDirect && enabledSourceCount == 2 && hasPreferredPulseHotkey {
            return .hotkeyPulse
        }
        return .directTSM
    }

    /// Returns true only when forcing a direct TSM resync is safe and meaningful
    /// (i.e. `forceDirectWhenAtTarget` or an active out-of-process ViewBridge sheet is detected
    /// AND runtime TSM Mach IPC symbols are available).
    public static func shouldForceDirectResync(
        forceDirectWhenAtTarget: Bool,
        directTSMAvailable: Bool,
        isViewBridgeSheet: Bool = false
    ) -> Bool {
        (forceDirectWhenAtTarget || isViewBridgeSheet) && directTSMAvailable
    }

    /// Computes the next toggle target language while respecting any in-flight switch target so
    /// rapid double-taps always alternate deterministically instead of issuing duplicate switches.
    public static func nextToggleLanguage(
        pendingTarget: InputLanguage?,
        currentReported: InputLanguage?
    ) -> InputLanguage {
        let effective = pendingTarget ?? currentReported ?? .english
        return (effective == .korean) ? .english : .korean
    }
}

/// Outcome of a direct per-process TSM Mach IPC (`com.apple.tsm.portname`, msg ID 7) switch.
public enum TSMDirectOutcome: Equatable, Sendable {
    case succeeded
    case selfFocused
    case failed
}

/// Resolved target process set for direct TSM input-source switching.
public struct ResolvedFocusTargets: Equatable, Sendable {
    /// Non-nil when an out-of-process ViewBridge XPC panel (e.g. `openAndSavePanelService`)
    /// is actively receiving keyboard focus.
    public let primaryViewBridgePID: Int32?
    /// Ordered, deduplicated remote (non-self) PIDs to target with TSM msg ID 7.
    public let candidatePIDs: [Int32]
    /// Effective PID owning keyboard typing focus (distinct from the host app PID during ViewBridge sheets).
    public let effectivePID: Int32
    /// True when keyboard focus is inside an out-of-process ViewBridge sheet/panel.
    public let isViewBridgeSheet: Bool
    /// True when no remote PID is targeted and the current process itself holds focus.
    public let isSelfFocused: Bool

    public init(
        primaryViewBridgePID: Int32?,
        candidatePIDs: [Int32],
        effectivePID: Int32,
        isViewBridgeSheet: Bool,
        isSelfFocused: Bool
    ) {
        self.primaryViewBridgePID = primaryViewBridgePID
        self.candidatePIDs = candidatePIDs
        self.effectivePID = effectivePID
        self.isViewBridgeSheet = isViewBridgeSheet
        self.isSelfFocused = isSelfFocused
    }
}

/// Result of off-main Accessibility inspection of the host app's focused/main windows to
/// corroborate whether a LaunchServices `ViewBridgeMostRecentlyProxiedKeyboardEventsForViewService`
/// attribute reflects an actually open sheet/dialog rather than a stale proxy entry.
public enum HostSheetCorroboration: Equatable, Sendable {
    /// AX confirmed the host app currently presents an active sheet, dialog, or modal window.
    case confirmedSheetOrDialog
    /// AX inspected the host app's window(s) and confirmed no sheet/dialog/modal is open.
    case confirmedNoSheet
    /// AX is untrusted or could not inspect the host app's windows.
    case unavailable
}

/// Pure focus-target resolution policy for out-of-process ViewBridge panels (`NSSavePanel` /
/// `NSOpenPanel` / `com.apple.appkit.xpc.openAndSavePanelService`) as well as regular,
/// Electron/Chromium, and floating remote-control toolbar apps.
public enum FocusTargetResolutionPolicy {
    /// Returns true when a bundle ID belongs to a non-editable macOS input-method or window-chrome
    /// ViewBridge helper (e.g. `KIM_Extension`, `CursorUIViewService`, `ThemeWidgetControlViewService`)
    /// that must never be mistaken for an editable Save/Open panel target.
    public static func isExcludedViewBridgeHelper(bundleID: String?) -> Bool {
        guard let lower = bundleID?.lowercased(), !lower.isEmpty else { return false }
        if lower.hasPrefix("com.apple.inputmethod.") { return true }
        if lower.hasPrefix("com.apple.textinputui.") { return true }
        if lower == "com.apple.textinputswitcher" || lower == "com.apple.textinputmenuagent" { return true }
        if lower.contains("themewidgetcontrolviewservice") { return true }
        if lower.contains("cursoruiviewservice") { return true }
        return false
    }

    /// Returns true when a process is an eligible out-of-process ViewBridge/XPC panel target
    /// (such as `com.apple.appkit.xpc.openAndSavePanelService` or `com.apple.sharing.ShareSheetUI`).
    public static func isEligibleViewBridgeTarget(
        hasViewBridgeServiceAttribute: Bool,
        bundleID: String?
    ) -> Bool {
        if isExcludedViewBridgeHelper(bundleID: bundleID) {
            return false
        }
        if hasViewBridgeServiceAttribute {
            return true
        }
        guard let lower = bundleID?.lowercased(), !lower.isEmpty else { return false }
        return lower == "com.apple.appkit.xpc.openandsavepanelservice"
            || lower.hasPrefix("com.apple.appkit.xpc.")
    }

    /// Resolves the ordered TSM target PIDs, effective typing PID, and ViewBridge sheet status
    /// from LaunchServices (`ViewBridgeMostRecentlyProxiedKeyboardEventsForViewService`),
    /// Accessibility (`kAXFocusedUIElementAttribute` + `HostSheetCorroboration`),
    /// SkyLight (`SLPSGetTypingFocusProcess`), Carbon (`CPSGetKeyFocusProcess`), and AppKit (`frontmostApplication`).
    public static func resolve(
        proxiedViewBridgePID: Int32?,
        axFocusedPID: Int32?,
        isAXFocusedEligibleViewBridge: Bool,
        isAXFocusedExcludedHelper: Bool = false,
        hostSheetCorroboration: HostSheetCorroboration = .unavailable,
        typingFocusPID: Int32?,
        isTypingFocusEligibleViewBridge: Bool = false,
        isTypingFocusExcludedHelper: Bool = false,
        keyFocusPID: Int32?,
        frontmostPID: Int32?,
        selfPID: Int32
    ) -> ResolvedFocusTargets {
        func normalize(_ pid: Int32?) -> Int32? {
            guard let pid, pid > 0 else { return nil }
            return pid
        }

        let normProxied = normalize(proxiedViewBridgePID)
        let normAX = isAXFocusedExcludedHelper ? nil : normalize(axFocusedPID)
        let normTyping = isTypingFocusExcludedHelper ? nil : normalize(typingFocusPID)
        let normKey = normalize(keyFocusPID)
        let normFront = normalize(frontmostPID)

        // Guard against stale LaunchServices `ViewBridgeMostRecentlyProxiedKeyboardEventsForViewService`:
        // - `.confirmedSheetOrDialog`: always corroborated (even if AX wrapped focus under host or returned nil).
        // - `.confirmedNoSheet`: always rejected (blocks stale proxy even when AX focused element is nil or elsewhere).
        // - `.unavailable`: accepted ONLY when AX returned no conflicting non-ViewBridge focused element (normAX == nil),
        //   matching Apple TextInputMenuAgent when Accessibility is unavailable.
        let proxiedCorroborated: Bool
        switch hostSheetCorroboration {
        case .confirmedSheetOrDialog:
            proxiedCorroborated = true
        case .confirmedNoSheet:
            proxiedCorroborated = false
        case .unavailable:
            proxiedCorroborated = (normAX == nil)
        }

        // Out-of-process ViewBridge sheet/panel target (e.g. sandboxed app -> openAndSavePanelService).
        // Prefer an eligible AX-focused ViewBridge service (handles nested panels), then corroborated
        // LaunchServices keyboard-proxy attribution, then SkyLight typing focus.
        let primaryVB: Int32?
        if let ax = normAX, isAXFocusedEligibleViewBridge, ax != selfPID, ax != normFront {
            primaryVB = ax
        } else if let proxied = normProxied, proxiedCorroborated, proxied != selfPID, proxied != normFront {
            primaryVB = proxied
        } else if let typing = normTyping, isTypingFocusEligibleViewBridge, typing != selfPID, typing != normFront {
            primaryVB = typing
        } else {
            primaryVB = nil
        }

        if let vbPID = primaryVB {
            // Target ONLY the active ViewBridge XPC service; never poke the modal-blocked host app
            // behind a Save/Open sheet (which can steal KIM_Extension focus or mask a panel failure).
            return ResolvedFocusTargets(
                primaryViewBridgePID: vbPID,
                candidatePIDs: [vbPID],
                effectivePID: vbPID,
                isViewBridgeSheet: true,
                isSelfFocused: false
            )
        }

        // For regular non-ViewBridge apps, cap fan-out to <= 2 PIDs ([keyFocusPID ?? typingFocusPID, frontmostPID])
        // so worst-case IPC (2 x 60ms = 120ms) always stays safely within the 160ms hard-cap and never pokes
        // unrelated renderer/WebContent helpers while preserving Electron + floating RustDesk --cm multi-PID coverage.
        var allPIDs: [Int32] = []
        let primaryRegularPID = normKey ?? normTyping ?? normAX
        for pid in [primaryRegularPID, normFront] {
            if let pid, !allPIDs.contains(pid) {
                allPIDs.append(pid)
            }
        }
        let remotePIDs = allPIDs.filter { $0 != selfPID }
        if remotePIDs.isEmpty {
            let selfFocused = allPIDs.contains(selfPID)
            return ResolvedFocusTargets(
                primaryViewBridgePID: nil,
                candidatePIDs: [],
                effectivePID: selfFocused ? selfPID : 0,
                isViewBridgeSheet: false,
                isSelfFocused: selfFocused
            )
        }

        // Keep effectivePID anchored on frontmostPID for regular non-ViewBridge apps so floating
        // remote-control bars (e.g. RustDesk --cm) never displace the app's verifiedKoreanPID tracking.
        let effectivePID: Int32
        if let front = normFront, front != selfPID {
            effectivePID = front
        } else {
            effectivePID = remotePIDs[0]
        }

        return ResolvedFocusTargets(
            primaryViewBridgePID: nil,
            candidatePIDs: remotePIDs,
            effectivePID: effectivePID,
            isViewBridgeSheet: false,
            isSelfFocused: false
        )
    }
}

/// Pure outcome evaluator for direct TSM IPC across one or more candidate PIDs.
public enum TSMDirectResultPolicy {
    public static func evaluate(
        resolved: ResolvedFocusTargets,
        succeededPIDs: Set<Int32>
    ) -> TSMDirectOutcome {
        if resolved.isSelfFocused && resolved.candidatePIDs.isEmpty {
            return .selfFocused
        }
        if let vbPID = resolved.primaryViewBridgePID {
            // Never let a parent host app mask failure of the active ViewBridge panel.
            return succeededPIDs.contains(vbPID) ? .succeeded : .failed
        }
        return succeededPIDs.isEmpty ? .failed : .succeeded
    }
}

/// Pure eligibility guard for offscreen focus-bounce Zombie-Korean self-healing.
public enum TransientHealEligibilityPolicy {
    /// Out-of-process ViewBridge sheets (`NSSavePanel` / `NSOpenPanel` / `ShareSheetUI`) and switches
    /// whose focus-target resolution timed out (so ViewBridge status is unknown) must NEVER undergo
    /// focus-stealing transient heal because activating MacSuite and re-activating the host app yanks
    /// focus away from modal XPC sheets and breaks ViewBridge keyboard proxying.
    public static func shouldAttemptTransientHeal(
        isViewBridgeSheet: Bool,
        isFocusResolutionTimedOut: Bool = false,
        isSecureInput: Bool,
        isScreenLocked: Bool,
        allowFromOwner: Bool
    ) -> Bool {
        !isViewBridgeSheet && !isFocusResolutionTimedOut && !isSecureInput && !isScreenLocked && allowFromOwner
    }
}

/// Pure fallback ordering policy deciding when to defer `TISSelectInputSource` and prefer a warmed
/// native Symbolic Hotkey pulse over bare global TIS selection.
public enum DirectFallbackPolicy {
    public static func shouldDeferTISBeforePulse(
        isKeyboardLayout: Bool,
        isViewBridgeSheet: Bool,
        canFallbackPulse: Bool
    ) -> Bool {
        guard canFallbackPulse else { return false }
        return !isKeyboardLayout || isViewBridgeSheet
    }

    public static func shouldMirrorKeyboardLayoutImmediatelyAfterDirectSuccess(
        isKeyboardLayout: Bool,
        isViewBridgeSheet: Bool,
        canFallbackPulse: Bool
    ) -> Bool {
        guard isKeyboardLayout else { return false }
        return !(isViewBridgeSheet && canFallbackPulse)
    }

    public static func shouldAllowPulseFirstInFallback(
        directOutcome: TSMDirectOutcome,
        isKeyboardLayout: Bool,
        isViewBridgeSheet: Bool,
        canFallbackPulse: Bool
    ) -> Bool {
        guard canFallbackPulse else { return false }
        switch directOutcome {
        case .selfFocused:
            return false
        case .failed:
            return !isKeyboardLayout || isViewBridgeSheet
        case .succeeded:
            // Preserve regular-app CJK direct-TSM -> TIS fallback ordering (never pulse before TIS on
            // Electron/Chromium), while still allowing ViewBridge sheets to recover from silent no-ops.
            return isViewBridgeSheet
        }
    }

    /// Evaluates whether a switch (Korean OR English) can be reported healthy after ViewBridge
    /// or unresolved-timeout direct TSM handling.
    /// Prevents a pre-existing global TIS state (e.g. remote `.set` with `alreadyAtTarget == true`
    /// or a bare `TISSelectInputSource` mirror) from masking a failed direct TSM switch to an
    /// out-of-process ViewBridge panel or a timed-out unresolved focus lookup when no hotkey pulse
    /// recovered it.
    public static func isSwitchHealthyAfterDirectOutcome(
        directOutcome: TSMDirectOutcome,
        isViewBridgeSheet: Bool,
        isFocusResolutionTimedOut: Bool,
        recoveredViaPulse: Bool,
        targetMatchesCurrent: Bool,
        isKoreanTarget: Bool,
        isZombieKorean: Bool
    ) -> Bool {
        guard targetMatchesCurrent else { return false }
        if isKoreanTarget && isZombieKorean {
            return false
        }
        if (isViewBridgeSheet || isFocusResolutionTimedOut)
            && directOutcome == .failed
            && !recoveredViaPulse {
            return false
        }
        return true
    }

    /// Convenience wrapper for Korean ViewBridge fallback health checks.
    public static func isKoreanSwitchHealthyAfterViewBridgeFallback(
        directOutcome: TSMDirectOutcome,
        recoveredViaPulse: Bool,
        currentLangIsKorean: Bool,
        isZombieKorean: Bool
    ) -> Bool {
        isSwitchHealthyAfterDirectOutcome(
            directOutcome: directOutcome,
            isViewBridgeSheet: true,
            isFocusResolutionTimedOut: false,
            recoveredViaPulse: recoveredViaPulse,
            targetMatchesCurrent: currentLangIsKorean,
            isKoreanTarget: true,
            isZombieKorean: isZombieKorean
        )
    }
}

/// Pure detector for macOS "Zombie Korean" states where `TISCopyCurrentKeyboardInputSource()`
/// reports a Hangul input mode (`2SetKorean`, `3SetKorean`, `390Sebulshik`), while
/// `TISCopyCurrentKeyboardLayoutInputSource()` remains stuck on a Latin layout (`ABC`/`US`),
/// causing `KIM_Extension` to receive ASCII characters and pass them through as English.
public enum KoreanLayoutHealthPolicy {
    /// Returns true for Apple Korean input modes that require `KIM_Extension` to override
    /// the active keyboard layout to a Hangul layout (`*Hangul`).
    /// Romaja modes (`GongjinCheongRomaja`, `HNCRomaja`) legitimately keep a Latin layout.
    public static func requiresHangulKeyboardLayout(sourceID: String?) -> Bool {
        guard let id = sourceID?.lowercased(), !id.isEmpty else { return false }
        guard id.hasPrefix("com.apple.inputmethod.korean.") else { return false }
        return !id.contains("romaja")
    }

    /// Returns true when the reported input source is a Hangul-layout Korean mode,
    /// yet the active keyboard layout is still a non-Hangul layout (e.g., `com.apple.keylayout.ABC`).
    public static func isZombieKorean(inputSourceID: String?, layoutID: String?) -> Bool {
        guard requiresHangulKeyboardLayout(sourceID: inputSourceID) else { return false }
        guard let layout = layoutID?.lowercased(), !layout.isEmpty else { return false }
        return !layout.contains("hangul") && !layout.contains("korean")
    }

    /// Returns true when switching to a Hangul-layout Korean mode requires transient focus healing:
    /// 1. Zombie Korean layout (`tis=2SetKorean` while `layout=ABC/US`, causing English output), OR
    /// 2. Detached `KIM_Extension` after an app switch (`(!wasPreviouslyKorean || forceVerifyActivation)`,
    ///    `frontmostPID != verifiedKoreanPID`, and `AppleKeyboardLayoutOverridePasteboard.changeCount`
    ///    did NOT advance — e.g. another app left `layout=2SetHangul` in the global override pasteboard
    ///    while an Electron/Chromium app never activated `KIM_Extension`, causing raw Compatibility Jamo).
    public static func needsKoreanActivationHeal(
        inputSourceID: String?,
        layoutID: String?,
        wasPreviouslyKorean: Bool,
        overrideChanged: Bool,
        frontmostPID: Int32,
        verifiedKoreanPID: Int32,
        forceVerifyActivation: Bool = false
    ) -> Bool {
        guard requiresHangulKeyboardLayout(sourceID: inputSourceID) else { return false }
        if isZombieKorean(inputSourceID: inputSourceID, layoutID: layoutID) {
            return true
        }
        if (!wasPreviouslyKorean || forceVerifyActivation)
            && !overrideChanged
            && frontmostPID > 0
            && frontmostPID != verifiedKoreanPID {
            return true
        }
        return false
    }
}

/// Pure adaptive timing policy for remote Tailscale UDP switches across both low-latency
/// direct WireGuard paths (e.g. ~8-20ms RTT) and higher-latency DERP relays (e.g. ~60-120ms RTT).
public enum RemoteSwitchTimingPolicy {
    /// Default RTT assumption (ms) before the first measured ping/ACK completes.
    public static func effectiveRTTSeconds(lastRTTMs: Double?, isDirectPath: Bool) -> TimeInterval {
        let ms = lastRTTMs ?? (isDirectPath ? 12.0 : 65.0)
        return max(0.002, min(0.500, ms / 1000.0))
    }

    /// Adaptive HoldGate buffer cap while waiting for remote `.ack`.
    /// Flushes immediately on `.ack` arrival; cap protects initial keystrokes even over DERP.
    public static func holdDuration(lastRTTMs: Double?, isDirectPath: Bool) -> TimeInterval {
        let rttSec = effectiveRTTSeconds(lastRTTMs: lastRTTMs, isDirectPath: isDirectPath)
        if isDirectPath {
            return min(0.080, max(0.025, rttSec * 2.0 + 0.015))
        }
        return min(0.140, max(0.060, rttSec * 1.5 + 0.030))
    }

    /// Adaptive two-stage idempotent retry schedule for `.set` packets:
    /// - `first`: waits past 1× RTT so healthy DERP paths do not fire premature duplicates.
    /// - `second`: provides a real post-RTT recovery retry if a DERP packet drops or jitters.
    public static func retryDelays(lastRTTMs: Double?, isDirectPath: Bool) -> (first: TimeInterval, second: TimeInterval) {
        let rttSec = effectiveRTTSeconds(lastRTTMs: lastRTTMs, isDirectPath: isDirectPath)
        let first = min(0.160, max(0.035, rttSec * 1.35 + 0.015))
        let secondGap = min(0.220, max(0.090, rttSec * 1.5))
        return (first: first, second: first + secondGap)
    }
}

/// Monotonic remote-generated sequence watermark per peer boot session.
/// Every `.ack`, `.pong`, and `.state` emitted by the remote Mac carries its own strictly
/// increasing `seq` within `bootSessionID`, allowing deterministic stale-packet rejection even
/// when `.status` and `.set` reorder on the network in either direction.
public struct RemoteLanguageWatermark: Equatable, Sendable {
    public let bootSessionID: String
    public let remoteSeq: UInt64

    public init(bootSessionID: String, remoteSeq: UInt64) {
        self.bootSessionID = bootSessionID
        self.remoteSeq = remoteSeq
    }

    public func isOlder(bootSessionID incomingBoot: String, remoteSeq incomingSeq: UInt64) -> Bool {
        guard !incomingBoot.isEmpty, incomingSeq > 0 else { return false }
        guard incomingBoot == bootSessionID else { return false } // Peer rebooted -> new sequence space
        return incomingSeq < remoteSeq
    }
}

/// Pure sender-side synchronization guard preventing unsolicited `.state`, delayed `.pong`,
/// or older out-of-order `.ack` packets from overwriting an optimistic or newer language target
/// (both while a newer `.set`/`.expectSet` is in flight and after a newer `.ack` has already completed).
public enum RemoteStateSyncPolicy {
    public static func shouldApplyIncomingLanguage(
        command: WireCommand,
        hasPendingSwitchForPeer: Bool,
        replyToSeq: UInt64? = nil,
        latestSwitchSeqForPeer: UInt64? = nil,
        incomingBootSessionID: String? = nil,
        incomingRemoteSeq: UInt64? = nil,
        lastAppliedWatermark: RemoteLanguageWatermark? = nil
    ) -> Bool {
        // Reject any packet generated on the remote peer BEFORE a strictly newer state
        // from the same remote boot session that we have already applied (handles both
        // delayed prior `.state` broadcasts and reordered `.set` / `.status` replies!).
        if let wm = lastAppliedWatermark,
           let boot = incomingBootSessionID,
           let rSeq = incomingRemoteSeq,
           wm.isOlder(bootSessionID: boot, remoteSeq: rSeq) {
            return false
        }

        switch command {
        case .state:
            if hasPendingSwitchForPeer {
                return false
            }
            // A `.state` replying to an earlier `.status` query sent BEFORE our latest `.set`
            // must never overwrite the newer switch result even if it arrives after the `.ack`!
            if let latest = latestSwitchSeqForPeer, let reply = replyToSeq, reply < latest {
                return false
            }
            return true
        case .pong:
            if hasPendingSwitchForPeer {
                return false
            }
            // Outbound `.ping` and `.set`/`.expectSet` share a monotonic `seq` counter;
            // a `.pong` replying to a `.ping` sent BEFORE our latest `.set` must never
            // overwrite the newer switch result even if it arrives after the `.ack`!
            if let latest = latestSwitchSeqForPeer, let reply = replyToSeq, reply < latest {
                return false
            }
            return true
        case .ack:
            if let latest = latestSwitchSeqForPeer {
                guard let reply = replyToSeq else { return false }
                return reply >= latest
            }
            return true
        default:
            return !hasPendingSwitchForPeer
        }
    }

    /// Evaluates a `.state` packet that arrived while a `.set`/`.expectSet` was still pending,
    /// once the pending switch's `.ack` has been applied and its remote watermark recorded.
    /// Returns `true` ONLY when the deferred `.state` is strictly newer than the applied `.ack`
    /// (e.g. a genuine remote local switch `.state(seq=52)` that overtook `.ack(seq=51)` on the wire).
    public static func shouldApplyDeferredStateAfterAck(
        deferredBootSessionID: String,
        deferredRemoteSeq: UInt64,
        deferredReplyToSeq: UInt64?,
        latestSwitchSeqForPeer: UInt64?,
        appliedWatermark: RemoteLanguageWatermark?
    ) -> Bool {
        if let latest = latestSwitchSeqForPeer, let reply = deferredReplyToSeq, reply < latest {
            return false
        }
        guard let wm = appliedWatermark else {
            return true
        }
        guard !deferredBootSessionID.isEmpty, deferredRemoteSeq > 0 else {
            return false
        }
        if deferredBootSessionID != wm.bootSessionID {
            return true
        }
        return deferredRemoteSeq > wm.remoteSeq
    }
}
