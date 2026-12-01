// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Carbon.HIToolbox
import Darwin
import Foundation
import os

extension NormalizedModifiers {
    var globalShortcutModifiers: GlobalShortcutModifiers {
        var out: GlobalShortcutModifiers = []
        if contains(.control) { out.insert(.control) }
        if contains(.option) { out.insert(.option) }
        if contains(.shift) { out.insert(.shift) }
        if contains(.command) { out.insert(.command) }
        return out
    }

    init(globalShortcutModifiers: GlobalShortcutModifiers) {
        var out: NormalizedModifiers = []
        if globalShortcutModifiers.contains(.control) { out.insert(.control) }
        if globalShortcutModifiers.contains(.option) { out.insert(.option) }
        if globalShortcutModifiers.contains(.shift) { out.insert(.shift) }
        if globalShortcutModifiers.contains(.command) { out.insert(.command) }
        self = out
    }
}

/// Local trigger intercepted ONLY while a remote desktop viewer (RustDesk, Screen Sharing, VNC, etc.)
/// is focused on a paired macOS MacSuite peer.
public enum RemoteActionTrigger: Codable, Hashable, Sendable {
    case shortcut(keyCode: Int64, modifiers: NormalizedModifiers)
    case mouseButton(Int64) // 2 = Middle/Wheel click, 3 = Back (Btn 4), 4 = Forward (Btn 5), 5...31 = Extra

    /// True when the trigger is safe to intercept (never hijacks plain letters, Shift-only capitals, or left/right click).
    public var isValid: Bool {
        switch self {
        case let .shortcut(keyCode, modifiers):
            guard (0...127).contains(keyCode),
                  !VirtualKeyCode.allModifierKeys.contains(keyCode) else {
                return false
            }
            let gs = GlobalShortcut(keyCode: keyCode, modifiers: modifiers.globalShortcutModifiers)
            return gs.isValid
        case let .mouseButton(button):
            return (2...31).contains(button)
        }
    }

    public var mouseButtonNumber: Int64? {
        guard case let .mouseButton(button) = self else { return nil }
        return button
    }

    public func displayLabel(korean: Bool) -> String {
        switch self {
        case let .shortcut(keyCode, modifiers):
            let gs = GlobalShortcut(keyCode: keyCode, modifiers: modifiers.globalShortcutModifiers)
            return gs.displayString
        case let .mouseButton(button):
            switch button {
            case 2: return korean ? "휠 클릭 (버튼 3)" : "Middle Click (Button 3)"
            case 3: return korean ? "뒤로 버튼 (버튼 4)" : "Back Button (Button 4)"
            case 4: return korean ? "앞으로 버튼 (버튼 5)" : "Forward Button (Button 5)"
            default: return korean ? "마우스 버튼 \(button + 1)" : "Mouse Button \(button + 1)"
            }
        }
    }
}

/// Strictly whitelisted UI actions permitted across paired MacSuite Macs over Tailscale UDP.
/// Never executes shell commands, AppleScripts, or arbitrary filesystem paths.
public enum RemoteBridgeAction: Codable, Hashable, Sendable {
    case windowLayout(actionRawValue: String)
    case closeTabOrWindow
    case closeWindow
    case missionControl
    case mediaControl(kindRawValue: String)
    case zoomDocument(directionRawValue: String)
    case sendShortcut(keyCode: Int64, modifiers: NormalizedModifiers)

    public static let maxWireTokenLength = 64

    /// Compact canonical wire token embedded in `WireMessage.actionPayload` (fits in a single MTU).
    public var wireToken: String {
        switch self {
        case let .windowLayout(raw):
            return "window:\(raw)"
        case .closeTabOrWindow:
            return "ui:closeTab"
        case .closeWindow:
            return "ui:closeWindow"
        case .missionControl:
            return "ui:missionControl"
        case let .mediaControl(raw):
            return "media:\(raw)"
        case let .zoomDocument(raw):
            return "zoom:\(raw)"
        case let .sendShortcut(keyCode, modifiers):
            return "shortcut:\(keyCode):\(modifiers.rawValue & 0x0F)"
        }
    }

    /// Parses a canonical wire token strictly, rejecting oversized, malformed, or out-of-range tokens.
    public init?(wireToken: String) {
        guard !wireToken.isEmpty,
              wireToken.utf8.count <= Self.maxWireTokenLength,
              !wireToken.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        let parts = wireToken.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        switch parts[0] {
        case "window":
            guard parts.count == 2 else { return nil }
            let raw = String(parts[1])
            guard WindowLayoutAction(rawValue: raw) != nil else { return nil }
            self = .windowLayout(actionRawValue: raw)
        case "ui":
            guard parts.count == 2 else { return nil }
            switch parts[1] {
            case "closeTab": self = .closeTabOrWindow
            case "closeWindow": self = .closeWindow
            case "missionControl": self = .missionControl
            default: return nil
            }
        case "media":
            guard parts.count == 2 else { return nil }
            let raw = String(parts[1])
            guard MacSuiteMediaControlKind(rawValue: raw) != nil else { return nil }
            self = .mediaControl(kindRawValue: raw)
        case "zoom":
            guard parts.count == 2 else { return nil }
            let raw = String(parts[1])
            guard DocumentZoomDirection(rawValue: raw) != nil else { return nil }
            self = .zoomDocument(directionRawValue: raw)
        case "shortcut":
            guard parts.count == 3,
                  let keyCode = Int64(parts[1]),
                  let rawMods = UInt64(parts[2]),
                  rawMods <= 0x0F else {
                return nil
            }
            let mods = NormalizedModifiers(rawValue: rawMods)
            guard RemoteActionTrigger.shortcut(keyCode: keyCode, modifiers: mods).isValid else {
                return nil
            }
            self = .sendShortcut(keyCode: keyCode, modifiers: mods)
        default:
            return nil
        }
    }

    public var shortBadge: String {
        switch self {
        case let .windowLayout(raw):
            switch WindowLayoutAction(rawValue: raw) {
            case .leftHalf, .leftThird, .leftTwoThirds, .leftQuarter: return "◧"
            case .rightHalf, .rightThird, .rightTwoThirds, .rightQuarter: return "◨"
            case .topHalf, .topThird, .topTwoThirds, .topQuarter: return "⬒"
            case .bottomHalf, .bottomThird, .bottomTwoThirds, .bottomQuarter: return "⬓"
            case .maximize, .marginMaximize, .fullScreen: return "⤢"
            case .center, .centerHalf, .centerThird, .centerTwoThirds: return "▣"
            case .restore: return "↺"
            case .nextDisplay, .previousDisplay: return "⇄"
            default: return "⊞"
            }
        case .closeTabOrWindow, .closeWindow:
            return "✕"
        case .missionControl:
            return "⊞"
        case .mediaControl:
            return "⏯"
        case .zoomDocument:
            return "⊕"
        case .sendShortcut:
            return "⌘"
        }
    }

    func displayLabel(language: AppLanguage) -> String {
        let isKo = language == .ko
        switch self {
        case let .windowLayout(raw):
            if let action = WindowLayoutAction(rawValue: raw) {
                let title = action.title(FeatureStrings.windowLayout(language))
                return isKo ? "원격 창 배치: \(title)" : "Remote Window: \(title)"
            }
            return isKo ? "원격 창 배치" : "Remote Window Layout"
        case .closeTabOrWindow:
            return isKo ? "원격 탭 / 창 닫기 (⌘W)" : "Remote Close Tab / Window (⌘W)"
        case .closeWindow:
            return isKo ? "원격 창 전체 닫기 (⇧⌘W)" : "Remote Close Window (⇧⌘W)"
        case .missionControl:
            return isKo ? "원격 Mission Control" : "Remote Mission Control"
        case let .mediaControl(raw):
            if let kind = MacSuiteMediaControlKind(rawValue: raw) {
                return (isKo ? "원격 " : "Remote ") + MacSuiteInputAction.mediaControl(kind: kind).displayLabel(language: language)
            }
            return isKo ? "원격 미디어 제어" : "Remote Media Control"
        case let .zoomDocument(raw):
            if let dir = DocumentZoomDirection(rawValue: raw) {
                return (isKo ? "원격 " : "Remote ") + MacSuiteInputAction.zoomDocument(direction: dir).displayLabel(language: language)
            }
            return isKo ? "원격 문서 확대/축소" : "Remote Zoom"
        case let .sendShortcut(keyCode, modifiers):
            let gs = GlobalShortcut(keyCode: keyCode, modifiers: modifiers.globalShortcutModifiers)
            return isKo ? "원격 단축키: \(gs.displayString)" : "Remote Shortcut: \(gs.displayString)"
        }
    }
}

public enum RemoteActionRejectReason: String, Error, Equatable, Sendable {
    case remoteActionsDisabled = "remote-actions-disabled"
    case shortcutsDisabled = "shortcuts-disabled"
    case screenLocked = "screen-locked"
    case rateLimited = "rate-limited"
    case staleTimestamp = "stale-timestamp"
    case replayedAction = "replayed-action"
    case replayStoreUnavailable = "replay-store-unavailable"
    case timeout = "timeout"
    case invalidAction = "invalid-action"
    case missingAccessibility = "missing-accessibility"
    case noWindow = "no-window"
    case noRestore = "no-restore"
    case executionFailed = "execution-failed"

    public func localizedFailureMessage(korean: Bool) -> String {
        switch self {
        case .remoteActionsDisabled:
            return korean ? "상대 Mac 원격 액션 수신 꺼짐" : "Remote actions disabled on peer"
        case .shortcutsDisabled:
            return korean ? "상대 Mac 원격 단축키 허용 필요" : "Enable remote shortcuts on peer"
        case .screenLocked:
            return korean ? "상대 Mac 화면 잠김" : "Peer screen is locked"
        case .rateLimited:
            return korean ? "원격 액션 속도 제한" : "Remote action rate limited"
        case .staleTimestamp:
            return korean ? "원격 액션 시간 만료 (시계 확인)" : "Remote action expired (check clocks)"
        case .replayedAction:
            return korean ? "중복 원격 액션 차단됨" : "Duplicate remote action blocked"
        case .replayStoreUnavailable:
            return korean ? "원격 Mac 재생 방지 저장소 오류로 차단됨" : "Blocked: peer replay store unavailable"
        case .timeout:
            return korean ? "상대 Mac 응답 시간 초과" : "Remote action timed out"
        case .invalidAction:
            return korean ? "허용되지 않은 원격 액션" : "Disallowed remote action"
        case .missingAccessibility:
            return korean ? "상대 Mac 손쉬운 사용 권한 필요" : "Peer needs Accessibility access"
        case .noWindow:
            return korean ? "상대 Mac에 이동할 창 없음" : "No movable window on peer"
        case .noRestore:
            return korean ? "상대 Mac 복원할 이전 위치 없음" : "No prior frame to restore on peer"
        case .executionFailed:
            return korean ? "상대 Mac 액션 실행 실패" : "Remote action failed on peer"
        }
    }
}

/// Pure receiver-side allowlist validator mapping a wire `RemoteBridgeAction` to a safe native `MacSuiteInputAction`.
enum RemoteBridgeActionValidator {
    static func validate(
        _ action: RemoteBridgeAction,
        allowIncomingActions: Bool,
        allowIncomingShortcuts: Bool
    ) -> Result<MacSuiteInputAction, RemoteActionRejectReason> {
        guard allowIncomingActions else {
            return .failure(.remoteActionsDisabled)
        }
        switch action {
        case let .windowLayout(raw):
            guard WindowLayoutAction(rawValue: raw) != nil else {
                return .failure(.invalidAction)
            }
            return .success(.windowLayout(actionRawValue: raw))

        case .closeTabOrWindow:
            return .success(.closeWindowOrTab(mode: .closeTabOrWindow))

        case .closeWindow:
            return .success(.closeWindowOrTab(mode: .closeWindow))

        case .missionControl:
            return .success(.missionControl)

        case let .mediaControl(raw):
            guard let kind = MacSuiteMediaControlKind(rawValue: raw) else {
                return .failure(.invalidAction)
            }
            return .success(.mediaControl(kind: kind))

        case let .zoomDocument(raw):
            guard let dir = DocumentZoomDirection(rawValue: raw) else {
                return .failure(.invalidAction)
            }
            return .success(.zoomDocument(direction: dir))

        case let .sendShortcut(keyCode, modifiers):
            guard allowIncomingShortcuts else {
                return .failure(.shortcutsDisabled)
            }
            guard RemoteActionTrigger.shortcut(keyCode: keyCode, modifiers: modifiers).isValid else {
                return .failure(.invalidAction)
            }
            let gs = GlobalShortcut(keyCode: keyCode, modifiers: modifiers.globalShortcutModifiers)
            return .success(.sendShortcut(storageValue: gs.storageValue))
        }
    }
}

/// User-configured rule mapping a local keyboard shortcut or mouse button to a remote Mac action
/// while a remote desktop session (RustDesk, Screen Sharing, VNC, etc.) is focused.
public struct RemoteActionRule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var trigger: RemoteActionTrigger
    public var action: RemoteBridgeAction
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        trigger: RemoteActionTrigger,
        action: RemoteBridgeAction,
        enabled: Bool = true
    ) {
        self.id = id
        self.trigger = trigger
        self.action = action
        self.enabled = enabled
    }
}

public enum RemoteActionPresetKind: String, CaseIterable, Identifiable, Sendable {
    case logiRustDeskWindowHalves
    case logiRustDeskWindowSuite
    case mouseSideButtonsRemoteWindow

    public var id: String { rawValue }

    public var rules: [RemoteActionRule] {
        switch self {
        case .logiRustDeskWindowHalves:
            return [
                RemoteActionRule(
                    trigger: .shortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .command]),
                    action: .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)
                ),
                RemoteActionRule(
                    trigger: .shortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .command]),
                    action: .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)
                ),
            ]
        case .logiRustDeskWindowSuite:
            return [
                RemoteActionRule(
                    trigger: .shortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [.control, .command]),
                    action: .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)
                ),
                RemoteActionRule(
                    trigger: .shortcut(keyCode: Int64(kVK_RightArrow), modifiers: [.control, .command]),
                    action: .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)
                ),
                RemoteActionRule(
                    trigger: .shortcut(keyCode: Int64(kVK_UpArrow), modifiers: [.control, .command]),
                    action: .windowLayout(actionRawValue: WindowLayoutAction.maximize.rawValue)
                ),
                RemoteActionRule(
                    trigger: .shortcut(keyCode: Int64(kVK_DownArrow), modifiers: [.control, .command]),
                    action: .windowLayout(actionRawValue: WindowLayoutAction.restore.rawValue)
                ),
            ]
        case .mouseSideButtonsRemoteWindow:
            return [
                RemoteActionRule(
                    trigger: .mouseButton(4), // Forward side button -> Left Half (matches Logi Options+ ergonomic layout)
                    action: .windowLayout(actionRawValue: WindowLayoutAction.leftHalf.rawValue)
                ),
                RemoteActionRule(
                    trigger: .mouseButton(3), // Back side button -> Right Half
                    action: .windowLayout(actionRawValue: WindowLayoutAction.rightHalf.rawValue)
                ),
                RemoteActionRule(
                    trigger: .mouseButton(2), // Wheel click -> Close tab/window on remote Mac (never closes local RustDesk!)
                    action: .closeTabOrWindow
                ),
            ]
        }
    }
}

/// Fast O(N) pure trigger matcher invoked on the dedicated CGEventTap thread.
public enum RemoteActionMatcher {
    public static func matchShortcut(
        keyCode: Int64,
        modifiers: NormalizedModifiers,
        in rules: [RemoteActionRule]
    ) -> RemoteActionRule? {
        for rule in rules where rule.enabled {
            guard case let .shortcut(ruleKey, ruleMods) = rule.trigger,
                  rule.trigger.isValid else { continue }
            if ruleKey == keyCode && ruleMods == modifiers {
                return rule
            }
        }
        return nil
    }

    public static func matchMouseButton(
        _ button: Int64,
        in rules: [RemoteActionRule]
    ) -> RemoteActionRule? {
        for rule in rules where rule.enabled {
            guard case let .mouseButton(ruleBtn) = rule.trigger,
                  rule.trigger.isValid else { continue }
            if ruleBtn == button {
                return rule
            }
        }
        return nil
    }

    /// Merges preset rules into existing rules by replacing matching triggers while preserving other rules.
    public static func mergingPreset(_ preset: RemoteActionPresetKind, into existing: [RemoteActionRule]) -> [RemoteActionRule] {
        var result = existing
        for newRule in preset.rules {
            if let idx = result.firstIndex(where: { $0.trigger == newRule.trigger }) {
                result[idx].action = newRule.action
                result[idx].enabled = true
            } else {
                result.append(newRule)
            }
        }
        return result
    }
}

/// Per-peer sliding-window rate limiter preventing stuck repeats or runaway loops from flooding a remote Mac.
public struct RemoteActionRateLimiter: Sendable {
    public let maxActionsPerWindow: Int
    public let windowSeconds: TimeInterval
    private var timestampsByPeer: [String: [TimeInterval]] = [:]

    public init(maxActionsPerWindow: Int = 12, windowSeconds: TimeInterval = 1.0) {
        self.maxActionsPerWindow = max(1, maxActionsPerWindow)
        self.windowSeconds = max(0.1, windowSeconds)
    }

    public mutating func allow(peerID: String, now: TimeInterval) -> Bool {
        if timestampsByPeer.count > 32 {
            timestampsByPeer = timestampsByPeer.compactMapValues { stamps in
                let kept = stamps.filter { now - $0 < windowSeconds }
                return kept.isEmpty ? nil : kept
            }
        }
        let recent = (timestampsByPeer[peerID] ?? []).filter { now - $0 < windowSeconds }
        if recent.count >= maxActionsPerWindow {
            timestampsByPeer[peerID] = recent
            return false
        }
        timestampsByPeer[peerID] = recent + [now]
        return true
    }

    public mutating func reset() {
        timestampsByPeer.removeAll()
    }
}

/// Fast O(ns) atomic registry of extra mouse buttons currently claimed by an active remote Mac
/// action rule (only non-empty while TailIME is running, unpaused, and focused on a paired Mac
/// remote desktop session). Shared safely across `TailIMEService`, `MouseNavigationService`,
/// and `MouseButtonShortcutService` without coupling those services.
public enum RemoteActionMouseClaimState {
    private static let claimedButtonsLock = OSAllocatedUnfairLock<Set<Int64>>(initialState: [])

    public static func claimsMouseButton(_ button: Int64) -> Bool {
        claimedButtonsLock.withLock { $0.contains(button) }
    }

    public static func updateClaimedButtons(_ buttons: Set<Int64>) {
        claimedButtonsLock.withLock { $0 = buttons }
    }
}

/// Fail-closed evaluator for macOS console session lock state (`CGSessionCopyCurrentDictionary`).
/// Returns `true` (blocked/locked) whenever session info is missing, off-console, login is incomplete,
/// or `CGSSessionScreenIsLocked` is true or a non-Bool unexpected value.
/// (On unlocked macOS console sessions, `kCGSSessionOnConsoleKey == 1`, `kCGSessionLoginDoneKey == 1`,
/// and `CGSSessionScreenIsLocked` is omitted by WindowServer until locked.)
public enum RemoteActionScreenLockEvaluator {
    public static func isLockedOrUnavailable(sessionDict: [String: Any]?) -> Bool {
        guard let dict = sessionDict else { return true }
        guard let onConsole = dict["kCGSSessionOnConsoleKey"] as? Bool, onConsole else {
            return true
        }
        guard let loginDone = dict["kCGSessionLoginDoneKey"] as? Bool, loginDone else {
            return true
        }
        if let rawLocked = dict["CGSSessionScreenIsLocked"] {
            guard let locked = rawLocked as? Bool else {
                return true
            }
            if locked {
                return true
            }
        }
        return false
    }
}

/// Persisted cross-restart replay protection + tight freshness window (±15s) for `.execAction`.
/// Stores a 64-bit sliding replay bitmap + `lastSeenMs` per `(senderDeviceID, bootSessionID)` atomically
/// (mode `0600` from creation via `O_CREAT|O_EXCL|O_NOFOLLOW`, `fsync` + `rename`) so:
/// - Out-of-order UDP actions within a 64-sequence window still execute once,
/// - Captured packets cannot replay after receiver restart,
/// - Corrupt/symlinked stores or persistence failures fail CLOSED (never silently allowing replays), and
/// - Active-window sessions are never evicted.
public final class ExecActionReplayStore {
    public static let maxFreshnessSkewMs: UInt64 = 15_000
    public static let entryRetentionMs: UInt64 = 90_000 // > 2 * maxFreshnessSkewMs
    public static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("com.wmyung.macsuite/TailIME/exec-action-replay.json")
    }

    private struct SessionState: Codable, Equatable {
        var maxSeq: UInt64
        var bitmap: UInt64
        var lastSeenMs: UInt64
    }

    private let fileURL: URL?
    private let maxEntries: Int
    private var entries: [String: SessionState] = [:]
    private var storeUnavailable: Bool = false

    public init(fileURL: URL? = nil, maxEntries: Int = 64, requirePersistence: Bool = false) {
        self.fileURL = fileURL
        self.maxEntries = max(1, maxEntries)
        if let fileURL {
            switch Self.load(from: fileURL) {
            case let .success(loaded):
                self.entries = loaded
                self.storeUnavailable = false
            case .failure:
                self.entries = [:]
                self.storeUnavailable = true
            }
        } else if requirePersistence {
            self.storeUnavailable = true
        }
    }

    /// Evaluates freshness (±15s) and cross-restart 64-bit sliding replay protection and
    /// durably persists the updated state synchronously before returning `nil` (accepted).
    /// Any store corruption, symlink, capacity exhaustion by active sessions, or disk write failure fails closed.
    public func checkAndRecord(
        senderDeviceID: String,
        bootSessionID: String,
        seq: UInt64,
        packetTimestampMs: UInt64,
        nowMs: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)
    ) -> RemoteActionRejectReason? {
        let diff = nowMs >= packetTimestampMs ? (nowMs - packetTimestampMs) : (packetTimestampMs - nowMs)
        guard diff <= Self.maxFreshnessSkewMs else {
            return .staleTimestamp
        }
        guard seq > 0 else {
            return .replayedAction
        }
        guard !storeUnavailable else {
            return .replayStoreUnavailable
        }

        let key = "\(senderDeviceID)#\(bootSessionID)"
        let previousEntries = entries

        var updated: SessionState
        if var existing = entries[key] {
            if seq > existing.maxSeq {
                let shift = seq - existing.maxSeq
                existing.bitmap = (shift >= 64) ? 1 : ((existing.bitmap << shift) | 1)
                existing.maxSeq = seq
            } else {
                let delta = existing.maxSeq - seq
                guard delta < 64 else {
                    return .replayedAction
                }
                let mask: UInt64 = 1 << delta
                guard (existing.bitmap & mask) == 0 else {
                    return .replayedAction
                }
                existing.bitmap |= mask
            }
            existing.lastSeenMs = max(existing.lastSeenMs, nowMs)
            updated = existing
        } else {
            // First prune entries strictly older than the retention window (well past ±15s skew).
            entries = entries.filter { _, state in
                nowMs <= state.lastSeenMs || (nowMs - state.lastSeenMs) <= Self.entryRetentionMs
            }
            if entries.count >= maxEntries {
                // Evict the oldest entry ONLY if it is outside the active freshness window (2 * maxFreshnessSkewMs).
                let activeCutoff = nowMs > (Self.maxFreshnessSkewMs * 2) ? (nowMs - Self.maxFreshnessSkewMs * 2) : 0
                if let oldest = entries.min(by: { $0.value.lastSeenMs < $1.value.lastSeenMs }),
                   oldest.value.lastSeenMs < activeCutoff {
                    entries.removeValue(forKey: oldest.key)
                } else {
                    entries = previousEntries
                    return .replayStoreUnavailable
                }
            }
            updated = SessionState(maxSeq: seq, bitmap: 1, lastSeenMs: nowMs)
        }

        entries[key] = updated
        if !persist() {
            entries = previousEntries
            return .replayStoreUnavailable
        }
        return nil
    }

    private func persist() -> Bool {
        guard let fileURL else { return true }
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()

        // Reject symlinked target file or parent directory via lstat (catches broken symlinks too).
        if Self.isSymlink(atPath: dir.path) || Self.isSymlink(atPath: fileURL.path) {
            return false
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return false
        }
        if Self.isSymlink(atPath: dir.path) || Self.isSymlink(atPath: fileURL.path) {
            return false
        }
        guard let data = try? JSONEncoder().encode(entries) else {
            return false
        }

        let tmpURL = dir.appendingPathComponent(".exec-action-replay-\(UUID().uuidString).tmp")
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }

        var writeOK = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let written = write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                remaining -= written
                offset += written
            }
            return true
        }
        if writeOK {
            writeOK = (fchmod(fd, 0o600) == 0) && (fsync(fd) == 0)
        }
        let closeOK = (close(fd) == 0)
        guard writeOK && closeOK else {
            _ = unlink(tmpURL.path)
            return false
        }
        guard rename(tmpURL.path, fileURL.path) == 0 else {
            _ = unlink(tmpURL.path)
            return false
        }
        // Durably flush the parent directory entry after rename so sudden power loss cannot revert it.
        let dirFD = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard dirFD >= 0 else { return false }
        let dirSyncOK = (fsync(dirFD) == 0)
        let dirCloseOK = (close(dirFD) == 0)
        return dirSyncOK && dirCloseOK
    }

    private enum LoadError: Error {
        case symlink
        case unreadable
        case corrupt
    }

    private static func isSymlink(atPath path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private static func load(from url: URL) -> Result<[String: SessionState], LoadError> {
        var st = stat()
        if lstat(url.path, &st) != 0 {
            if errno == ENOENT {
                return .success([:])
            }
            return .failure(.unreadable)
        }
        guard (st.st_mode & S_IFMT) != S_IFLNK else {
            return .failure(.symlink)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            return .failure(.unreadable)
        }
        guard let data = try? Data(contentsOf: url) else {
            return .failure(.unreadable)
        }
        if let decoded = try? JSONDecoder().decode([String: SessionState].self, from: data) {
            return .success(decoded)
        }
        // Reject corrupted / unrecognized format fail-closed rather than silently wiping replay state.
        return .failure(.corrupt)
    }
}
