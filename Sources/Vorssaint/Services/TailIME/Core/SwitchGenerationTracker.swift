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
    /// (i.e. `forceDirectWhenAtTarget` is requested AND runtime TSM Mach IPC symbols are available).
    public static func shouldForceDirectResync(
        forceDirectWhenAtTarget: Bool,
        directTSMAvailable: Bool
    ) -> Bool {
        forceDirectWhenAtTarget && directTSMAvailable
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
