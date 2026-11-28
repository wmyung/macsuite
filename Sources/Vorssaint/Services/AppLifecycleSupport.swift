// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Darwin
import Foundation

/// Pure lifecycle policy helpers for sleep/wake resilience, safe bundle-deletion
/// detection, detached keep-alive guardianship, and bounded diagnostic logs.
/// No AppKit dependency so every branch is exercised directly by unit tests.
enum BundleWatchdogPolicy {
    /// Consecutive confirmed `ENOENT` probes required before terminating.
    static let requiredConsecutiveMisses = 3
    /// Grace window after wake during which filesystem/mount jitter is ignored.
    static let wakeGraceSeconds: TimeInterval = 15.0

    enum MissingProbeResult: Equatable {
        case present
        case confirmedMissing
        case transientOrUnmounted
    }

    /// Only arm the bundle-deletion watchdog for permanent, writable installs.
    /// Translocated downloads (`/AppTranslocation/`), mounted disk images or
    /// external volumes (`/Volumes/`), and read-only locations can vanish across
    /// sleep/wake and must never trigger self-termination.
    static func shouldArmWatchdog(
        bundlePath: String,
        volumeIsReadOnly: (String) -> Bool
    ) -> Bool {
        guard bundlePath.hasSuffix(".app"),
              bundlePath != "/",
              !bundlePath.contains("/AppTranslocation/"),
              !bundlePath.hasPrefix("/Volumes/"),
              !UpdateInstallerSupport.runsFromImmutableLocation(
                appPath: bundlePath,
                volumeIsReadOnly: volumeIsReadOnly
              )
        else { return false }
        return true
    }

    /// Pure classifier for POSIX `lstat`/`stat` results. Only treats a bundle as
    /// deleted when BOTH the `.app` directory and its main executable report
    /// `ENOENT` while the parent directory (e.g. `/Applications`) is still present.
    static func evaluateProbe(
        bundleExists: Bool,
        bundleErrno: Int32,
        executableExists: Bool,
        executableErrno: Int32,
        parentExists: Bool
    ) -> MissingProbeResult {
        if bundleExists {
            return .present
        }
        if bundleErrno == ENOENT,
           !executableExists,
           executableErrno == ENOENT,
           parentExists {
            return .confirmedMissing
        }
        return .transientOrUnmounted
    }

    /// Live POSIX `lstat`/`stat` probe against the filesystem.
    static func probeBundleMissing(bundlePath: String, executablePath: String) -> MissingProbeResult {
        var bundleStat = stat()
        let bundleOK = lstat(bundlePath, &bundleStat) == 0
        let bundleErr = bundleOK ? 0 : errno

        var execStat = stat()
        let execOK = !executablePath.isEmpty && lstat(executablePath, &execStat) == 0
        let execErr = execOK ? 0 : errno

        let parentPath = (bundlePath as NSString).deletingLastPathComponent
        var parentStat = stat()
        let parentOK = !parentPath.isEmpty && stat(parentPath, &parentStat) == 0

        return evaluateProbe(
            bundleExists: bundleOK,
            bundleErrno: bundleErr,
            executableExists: execOK,
            executableErrno: execErr,
            parentExists: parentOK
        )
    }

    /// Stateful tick machine for sleep/wake-safe deletion confirmation.
    ///
    /// Tracks system sleep strictly via `willSleepNotification` / `didWakeNotification`
    /// and refreshes a post-wake grace window on both system wake and display wake.
    /// Display sleep alone never sets `systemSleeping`, so an unpaired display-sleep
    /// notification during clamshell/monitor changes can never permanently pause the
    /// watchdog, and a display wake cannot prematurely clear an active system sleep.
    struct WatchdogState: Equatable {
        private(set) var systemSleeping = false
        private(set) var wakeGraceUntil: TimeInterval = 0
        private(set) var consecutiveMisses = 0

        mutating func noteSystemWillSleep() {
            systemSleeping = true
            consecutiveMisses = 0
        }

        mutating func noteSystemDidWake(now: TimeInterval) {
            systemSleeping = false
            consecutiveMisses = 0
            wakeGraceUntil = max(wakeGraceUntil, now + BundleWatchdogPolicy.wakeGraceSeconds)
        }

        mutating func noteScreensDidWake(now: TimeInterval) {
            consecutiveMisses = 0
            wakeGraceUntil = max(wakeGraceUntil, now + BundleWatchdogPolicy.wakeGraceSeconds)
        }

        /// Processes one watchdog tick. Returns `true` only when the bundle is
        /// confirmed missing for `requiredConsecutiveMisses` consecutive ticks
        /// outside system sleep, outside the post-wake grace window, and outside updates.
        mutating func step(
            probe: MissingProbeResult,
            now: TimeInterval,
            isInstallingUpdate: Bool
        ) -> Bool {
            guard !isInstallingUpdate, !systemSleeping, now >= wakeGraceUntil else {
                consecutiveMisses = 0
                return false
            }
            switch probe {
            case .present, .transientOrUnmounted:
                consecutiveMisses = 0
                return false
            case .confirmedMissing:
                consecutiveMisses += 1
                return consecutiveMisses >= BundleWatchdogPolicy.requiredConsecutiveMisses
            }
        }
    }
}

/// Pure policy & POSIX `/bin/sh` script generator for the detached keep-alive
/// guardian that relaunches MacSuite in the background if the process exits
/// unexpectedly (crash, `SIGKILL`, etc.), while never interfering with clean
/// quits, updates, uninstalls, logouts, shutdowns, or crash loops.
enum KeepAliveGuardianPolicy {
    static let maxRestartsInWindow = 4
    static let restartWindowSeconds = 300
    static let processTag = "macsuite-keepalive-guardian"

    /// Only arm on enabled, non-developer, permanent writable `.app` installs.
    static func shouldArmGuardian(
        enabled: Bool,
        isDeveloperBuild: Bool,
        bundlePath: String,
        executablePath: String,
        volumeIsReadOnly: (String) -> Bool
    ) -> Bool {
        guard enabled,
              !isDeveloperBuild,
              !executablePath.isEmpty,
              BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: bundlePath,
                volumeIsReadOnly: volumeIsReadOnly
              )
        else { return false }
        return true
    }

    /// Detached guardian script passed to `/bin/sh -c <script> macsuite-keepalive-guardian <args...>`.
    /// Positional arguments:
    /// - `$1`: canonical `.app` bundle path (e.g. `/Applications/MacSuite.app`)
    /// - `$2`: executable path inside bundle (`.../Contents/MacOS/MacSuite`)
    /// - `$3`: parent PID
    /// - `$4`: restart-timestamps budget file path
    /// - `$5`: lifecycle log file path
    /// - `$6`: user UID string
    /// - `$7`: executable basename (`MacSuite`)
    static func guardianScript() -> String {
        """
        APP="$1"; EXEC="$2"; PARENT_PID="$3"; RESTART_LOG="$4"; LIFECYCLE_LOG="$5"; UID_STR="$6"; PROC_NAME="$7"
        STOP=0
        LOCK_DIR="$RESTART_LOG.lock"
        LOCK_HELD=0
        release_lock() {
            if [ "$LOCK_HELD" = "1" ]; then
                OWNER="$(/bin/cat "$LOCK_DIR/pid" 2>/dev/null || echo "")"
                if [ -z "$OWNER" ] || [ "$OWNER" = "$$" ]; then
                    /bin/rm -f "$LOCK_DIR/pid" 2>/dev/null || true
                    /bin/rmdir "$LOCK_DIR" 2>/dev/null || true
                fi
                LOCK_HELD=0
            fi
        }
        trap 'STOP=1; release_lock; exit 0' INT TERM HUP
        trap 'release_lock' EXIT

        IFS= read -r status
        [ "$STOP" = "1" ] && exit 0
        [ "$status" = "clean" ] && exit 0

        # Wait for the dead parent PID to finish exiting (bounded 10s, interruptible).
        w=0
        while /bin/kill -0 "$PARENT_PID" 2>/dev/null && [ "$w" -lt 20 ]; do
            [ "$STOP" = "1" ] && exit 0
            /bin/sleep 0.5
            w=$((w + 1))
        done

        # Settle for 8s in 1s interruptible steps so logout/shutdown SIGTERM aborts
        # immediately and HID/Tailscale crash-cleanup helpers finish first.
        s=0
        while [ "$s" -lt 8 ]; do
            [ "$STOP" = "1" ] && exit 0
            /bin/sleep 1
            s=$((s + 1))
        done
        [ "$STOP" = "1" ] && exit 0

        session_ready_for_relaunch() {
            [ "$STOP" = "1" ] && return 1
            /usr/bin/pgrep -u "$UID_STR" -x loginwindow >/dev/null 2>&1 || return 1
            [ -d "$APP" ] && [ -x "$EXEC" ] || return 1
            /usr/bin/pgrep -u "$UID_STR" -x "$PROC_NAME" >/dev/null 2>&1 && return 1
            return 0
        }

        acquire_budget_lock() {
            LOG_DIR="$(/usr/bin/dirname "$RESTART_LOG")"
            /bin/mkdir -p "$LOG_DIR" 2>/dev/null || return 1
            /bin/chmod 700 "$LOG_DIR" 2>/dev/null || true
            attempts=0
            while [ "$attempts" -lt 25 ]; do
                [ "$STOP" = "1" ] && return 1
                if /bin/mkdir "$LOCK_DIR" 2>/dev/null; then
                    LOCK_HELD=1
                    echo "$$" > "$LOCK_DIR/pid" 2>/dev/null || true
                    return 0
                fi
                # Reclaim stale lock ONLY when its recorded owner PID is dead (or absent after >60s).
                OWNER="$(/bin/cat "$LOCK_DIR/pid" 2>/dev/null || echo "")"
                case "$OWNER" in
                    ''|*[!0-9]*)
                        LOCK_MTIME="$(/usr/bin/stat -f %m "$LOCK_DIR" 2>/dev/null || echo 0)"
                        case "$LOCK_MTIME" in
                            ''|*[!0-9]*) LOCK_MTIME=0 ;;
                        esac
                        NOW_LOCK="$(/bin/date +%s)"
                        if [ "$LOCK_MTIME" -gt 0 ] && [ $((NOW_LOCK - LOCK_MTIME)) -gt 60 ]; then
                            /bin/rm -f "$LOCK_DIR/pid" 2>/dev/null || true
                            /bin/rmdir "$LOCK_DIR" 2>/dev/null || true
                        fi
                        ;;
                    *)
                        if ! /bin/kill -0 "$OWNER" 2>/dev/null; then
                            /bin/rm -f "$LOCK_DIR/pid" 2>/dev/null || true
                            /bin/rmdir "$LOCK_DIR" 2>/dev/null || true
                        fi
                        ;;
                esac
                /bin/sleep 0.2
                attempts=$((attempts + 1))
            done
            return 1
        }

        # Fail-closed crash-loop budget: at most \(maxRestartsInWindow) auto-restarts in \(restartWindowSeconds)s.
        # If the budget file cannot be locked, written, or atomically moved, abort instead of looping.
        consume_restart_budget() {
            acquire_budget_lock || return 1
            NOW="$(/bin/date +%s)"
            CUTOFF=$((NOW - \(restartWindowSeconds)))
            RECENT=0
            TMP_LOG="$RESTART_LOG.tmp.$$"
            if ! : > "$TMP_LOG" 2>/dev/null; then
                release_lock
                return 1
            fi
            /bin/chmod 600 "$TMP_LOG" 2>/dev/null || true
            if [ -f "$RESTART_LOG" ]; then
                while IFS= read -r ts; do
                    case "$ts" in
                        ''|*[!0-9]*) continue ;;
                    esac
                    if [ "$ts" -ge "$CUTOFF" ]; then
                        if ! echo "$ts" >> "$TMP_LOG" 2>/dev/null; then
                            /bin/rm -f "$TMP_LOG" 2>/dev/null || true
                            release_lock
                            return 1
                        fi
                        RECENT=$((RECENT + 1))
                    fi
                done < "$RESTART_LOG"
            fi
            if [ "$RECENT" -ge \(maxRestartsInWindow) ]; then
                /bin/mv -f "$TMP_LOG" "$RESTART_LOG" 2>/dev/null || /bin/rm -f "$TMP_LOG" 2>/dev/null || true
                echo "$(/bin/date -u +%Y-%m-%dT%H:%M:%SZ) keepalive_budget_exhausted recent=$RECENT" >> "$LIFECYCLE_LOG" 2>/dev/null || true
                release_lock
                return 1
            fi
            if ! echo "$NOW" >> "$TMP_LOG" 2>/dev/null || ! /bin/mv -f "$TMP_LOG" "$RESTART_LOG" 2>/dev/null; then
                /bin/rm -f "$TMP_LOG" 2>/dev/null || true
                release_lock
                return 1
            fi
            echo "$(/bin/date -u +%Y-%m-%dT%H:%M:%SZ) keepalive_relaunch old_pid=$PARENT_PID recent=$((RECENT + 1))" >> "$LIFECYCLE_LOG" 2>/dev/null || true
            release_lock
            return 0
        }

        wait_for_active_console() {
            fast_checks=0
            while true; do
                session_ready_for_relaunch || return 1
                CONSOLE_UID="$(/usr/bin/stat -f %u /dev/console 2>/dev/null || echo "")"
                if [ "$CONSOLE_UID" = "$UID_STR" ]; then
                    return 0
                fi
                # Patiently wait while the user's GUI session is still alive (Fast User Switch
                # or prolonged DarkWake): 2s cadence for 30s, then 10s (near-zero CPU/IO).
                if [ "$fast_checks" -lt 15 ]; then
                    /bin/sleep 2
                    fast_checks=$((fast_checks + 1))
                else
                    w10=0
                    while [ "$w10" -lt 10 ]; do
                        [ "$STOP" = "1" ] && return 1
                        /bin/sleep 1
                        w10=$((w10 + 1))
                    done
                fi
            done
        }

        # Always launch via LaunchServices (`open -g`) using the canonical `.app` bundle
        # so TCC responsible-process attribution stays on MacSuite.app. If `open -g`
        # succeeds (exit 0), exit immediately so a clean manual Quit of the freshly
        # launched instance is never overridden; only retry once if `open -g` itself fails.
        wait_for_active_console || exit 0
        session_ready_for_relaunch || exit 0
        consume_restart_budget || exit 0
        if /usr/bin/open -g "$APP" >/dev/null 2>&1; then
            exit 0
        fi
        r=0
        while [ "$r" -lt 5 ]; do
            [ "$STOP" = "1" ] && exit 0
            /bin/sleep 1
            r=$((r + 1))
        done
        wait_for_active_console || exit 0
        session_ready_for_relaunch || exit 0
        consume_restart_budget || exit 0
        /usr/bin/open -g "$APP" >/dev/null 2>&1 || true
        """
    }
}

/// Pure helpers for bounded lifecycle breadcrumb log rotation and unclean-exit analysis.
enum LifecycleLogSupport {
    static let maxLogBytes = 65_536

    /// Keeps the trailing complete newline-delimited entries fitting within `maxBytes`.
    /// Slices on raw UTF-8 bytes and aligns past the first `\n` (`0x0A`), so multi-byte
    /// characters (e.g. Korean paths) never break boundaries or exceed `maxBytes`.
    static func trimmedLogContent(_ content: String, maxBytes: Int = maxLogBytes) -> String {
        guard maxBytes > 0 else { return "" }
        let bytes = Array(content.utf8)
        guard bytes.count > maxBytes else { return content }
        let tail = Array(bytes.suffix(maxBytes))
        if let newlineIndex = tail.firstIndex(of: UInt8(ascii: "\n")) {
            let nextIndex = newlineIndex + 1
            return nextIndex < tail.count ? String(decoding: tail[nextIndex...], as: UTF8.self) : ""
        }
        var startIndex = 0
        while startIndex < tail.count && (tail[startIndex] & 0xC0) == 0x80 {
            startIndex += 1
        }
        return startIndex < tail.count ? String(decoding: tail[startIndex...], as: UTF8.self) : ""
    }

    /// Returns the last non-empty log line, trimmed of whitespace.
    static func lastEventSummary(in logContent: String) -> String? {
        logContent
            .split(whereSeparator: \.isNewline)
            .reversed()
            .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Returns `true` when prior lifecycle history exists and its last app-emitted
    /// event was NOT a clean `will_terminate` (ignoring guardian lines emitted after death).
    static func previousRunWasUnclean(in logContent: String) -> Bool {
        let lines = logContent
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        func eventToken(in line: String) -> String {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            return parts.count >= 2 ? String(parts[1]) : ""
        }
        guard let lastAppLine = lines.reversed().first(where: { line in
            let token = eventToken(in: line)
            return token != "keepalive_relaunch" && token != "keepalive_budget_exhausted"
        }) else {
            return false
        }
        return eventToken(in: lastAppLine) != "will_terminate"
    }
}
