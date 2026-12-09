// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Pure helpers for the self-update installer: the shell script text, the
/// quoting for its elevated (admin) variant and the parsing of the result
/// marker the script leaves behind. No AppKit, so the unit tests cover the
/// quoting and the script's failure-reporting contract.
enum UpdateInstallerSupport {
    /// Marker the script writes before each fallible step (write-ahead, so
    /// the marker names the failing step even if the script dies mid-way)
    /// and replaces with "ok" once the new bundle is in place.
    static func installFailureCode(fromMarker marker: String) -> String? {
        let trimmed = marker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("fail") else { return nil }
        return trimmed
    }

    /// The installer: waits for the app to exit, verifies and mounts the DMG,
    /// stages and verifies the new bundle, swaps it in and relaunches.
    /// Arguments: $1 app path, $2 dmg path, $3 pid to wait for,
    /// $4 result marker path, $5 uid to relaunch as (used when running as
    /// root, where a plain `open` could launch the app as root), $6 expected
    /// version from the trusted release tag.
    static func installerScript(signerClause: String? = nil) -> String {
        let clause = signerClause ?? MacSuiteXPCRequirement.currentSignerClause()
            ?? "certificate leaf = H\"0000000000000000000000000000000000000000\""
        let dmgVerifyReq = clause
        let appVerifyReq = "identifier \"com.wmyung.macsuite\" and \(clause)"
        // Developer ID builds enforce Apple Gatekeeper (`spctl`) in addition to
        // codesign. Persistent self-signed builds (`MacSuite Local Signing`) are
        // not Apple-notarized, so `spctl` would always reject them even when both
        // the DMG and staged app cryptographically match the exact leaf cert SHA-1
        // of the running app. Fail-closed builds still fail `codesign -R` above.
        let requireGatekeeper = clause.contains("anchor apple generic") ? "1" : "0"
        return """
        #!/bin/sh
        APP="$1"; DMG="$2"; PID="$3"; RESULT="$4"; ASUSER="$5"; EXPECTED_VERSION="$6"
        SCRIPT="$0"
        # Write-ahead markers go to a progress file; only a FINISHED run
        # promotes it to the real marker. The app may relaunch while this
        # script is still mid-install, and a transient step must not be
        # reported as a failure.
        running_as_root() { [ "$(/usr/bin/id -u)" = "0" ]; }
        note() {
            if running_as_root; then
                [ -n "$ASUSER" ] || return 1
                # The marker directory belongs to the user. Drop privileges
                # before opening it so a replaced path cannot make root follow
                # a symlink while the administrator prompt is on screen.
                /usr/bin/sudo -n -u "#$ASUSER" /bin/sh -c \
                    '/bin/echo "$1" > "$2.progress"' marker "$1" "$RESULT" 2>/dev/null
                return
            fi
            /bin/echo "$1" > "$RESULT.progress" 2>/dev/null
        }
        finalize() {
            if running_as_root; then
                [ -n "$ASUSER" ] || return 1
                /usr/bin/sudo -n -u "#$ASUSER" /bin/mv -f \
                    "$RESULT.progress" "$RESULT" 2>/dev/null
                return
            fi
            /bin/mv -f "$RESULT.progress" "$RESULT" 2>/dev/null
        }
        cleanup_script() { case "$SCRIPT" in /*) /bin/rm -f "$SCRIPT";; esac; }
        run_pluginkit() {
            if running_as_root && [ -n "$ASUSER" ]; then
                case "$#" in
                    2) /usr/bin/sudo -n -u "#$ASUSER" /usr/bin/pluginkit "$1" "$2" 2>/dev/null ;;
                    3) /usr/bin/sudo -n -u "#$ASUSER" /usr/bin/pluginkit "$1" "$2" "$3" 2>/dev/null ;;
                    4) /usr/bin/sudo -n -u "#$ASUSER" /usr/bin/pluginkit "$1" "$2" "$3" "$4" 2>/dev/null ;;
                    6) /usr/bin/sudo -n -u "#$ASUSER" /usr/bin/pluginkit "$1" "$2" "$3" "$4" "$5" "$6" 2>/dev/null ;;
                    *) return 1 ;;
                esac
            else
                case "$#" in
                    2) /usr/bin/pluginkit "$1" "$2" 2>/dev/null ;;
                    3) /usr/bin/pluginkit "$1" "$2" "$3" 2>/dev/null ;;
                    4) /usr/bin/pluginkit "$1" "$2" "$3" "$4" 2>/dev/null ;;
                    6) /usr/bin/pluginkit "$1" "$2" "$3" "$4" "$5" "$6" 2>/dev/null ;;
                    *) return 1 ;;
                esac
            fi
        }
        kill_ext_exec() {
            [ -n "$1" ] || return 0
            for ext_pid in $(/bin/ps -ww -axo pid=,command= | /usr/bin/awk -v p="$1" '{ sub(/^[[:space:]]+/, ""); pid=$1; sub(/^[0-9]+[[:space:]]+/, ""); if ($0 == p || index($0, p " ") == 1) print pid }'); do
                [ -n "$ext_pid" ] && /bin/kill "$ext_pid" 2>/dev/null || true
            done
        }
        FINDER_EXT_WAS_ACTIVE=0
        FINDER_EXT_PAUSED=0
        FINDER_EXT_RESTORED=0
        FINDER_EXT_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/Info.plist" 2>/dev/null || echo 'com.wmyung.macsuite.finder-sync')"
        pause_finder_ext() {
            [ -x /usr/bin/pluginkit ] || return 0
            # Fail closed: only pause FinderSync if pluginkit query succeeds so we never lose its enabled state.
            if PK_BEFORE="$(run_pluginkit -m -v -A -D -i "$FINDER_EXT_ID")"; then
                if printf '%s\\n' "$PK_BEFORE" | /usr/bin/grep -Eq '^[[:space:]]*[+][[:space:]]'; then
                    FINDER_EXT_WAS_ACTIVE=1
                fi
                run_pluginkit -e ignore -i "$FINDER_EXT_ID" >/dev/null || true
                FINDER_EXT_PAUSED=1
                kill_ext_exec "$APP/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync"
            fi
        }
        register_bundle() {
            LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            if [ -x "$LSREG" ]; then
                if running_as_root && [ -n "$ASUSER" ]; then
                    /usr/bin/sudo -n -u "#$ASUSER" "$LSREG" -f "$1" >/dev/null 2>&1 || true
                else
                    "$LSREG" -f "$1" >/dev/null 2>&1 || true
                fi
            fi
            FINDER_EXT="$1/Contents/PlugIns/MacSuiteFinderSync.appex"
            FINDER_EXT_EXEC="$FINDER_EXT/Contents/MacOS/MacSuiteFinderSync"
            if [ -d "$FINDER_EXT" ] && [ -x /usr/bin/pluginkit ]; then
                NEW_EXT_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$FINDER_EXT/Contents/Info.plist" 2>/dev/null || echo "$FINDER_EXT_ID")"
                if PK_LIST="$(run_pluginkit -m -v -A -D -i "$NEW_EXT_ID")"; then
                    if [ "$FINDER_EXT_PAUSED" = "0" ]; then
                        if printf '%s\\n' "$PK_LIST" | /usr/bin/grep -Eq '^[[:space:]]*[+][[:space:]]'; then
                            FINDER_EXT_WAS_ACTIVE=1
                        fi
                    fi
                    run_pluginkit -e ignore -i "$NEW_EXT_ID" >/dev/null || true
                    # Unregister any stale duplicate paths (mounted DMG, .update-new, .update-old) and terminate their processes.
                    printf '%s\\n' "$PK_LIST" | /usr/bin/awk -F'\\t' -v keep="$FINDER_EXT" '{ p=$NF; gsub(/^[[:space:]]+|[[:space:]]+$/, "", p); if (substr(p, 1, 1) == "/" && p != keep) print p }' | while IFS= read -r stale_ext; do
                        if [ -n "$stale_ext" ]; then
                            run_pluginkit -r "$stale_ext" >/dev/null || true
                            kill_ext_exec "$stale_ext/Contents/MacOS/MacSuiteFinderSync"
                        fi
                    done
                    kill_ext_exec "$FINDER_EXT_EXEC"
                    w=0
                    while [ "$w" -lt 10 ]; do
                        REMAINING="$(/bin/ps -ww -axo pid=,command= | /usr/bin/awk -v p="$FINDER_EXT_EXEC" '{ sub(/^[[:space:]]+/, ""); pid=$1; sub(/^[0-9]+[[:space:]]+/, ""); if ($0 == p || index($0, p " ") == 1) print pid }')"
                        [ -z "$REMAINING" ] && break
                        /bin/sleep 0.1
                        w=$((w + 1))
                    done
                    if run_pluginkit -a "$FINDER_EXT" >/dev/null; then
                        if [ "$FINDER_EXT_WAS_ACTIVE" = "1" ]; then
                            run_pluginkit -e use -i "$NEW_EXT_ID" >/dev/null && FINDER_EXT_RESTORED=1 || true
                        else
                            FINDER_EXT_RESTORED=1
                        fi
                    fi
                fi
            fi
        }
        relaunch() {
            if [ "$FINDER_EXT_WAS_ACTIVE" = "1" ] && [ "$FINDER_EXT_RESTORED" = "0" ] && [ -x /usr/bin/pluginkit ]; then
                run_pluginkit -e use -i "$FINDER_EXT_ID" >/dev/null && FINDER_EXT_RESTORED=1 || true
            fi
            if [ -n "$ASUSER" ] && [ "$(/usr/bin/id -u)" = "0" ]; then
                /bin/launchctl asuser "$ASUSER" /usr/bin/open -g "$1" && return
            fi
            /usr/bin/open -g "$1"
        }
        while kill -0 "$PID" 2>/dev/null; do sleep 0.3; done
        pause_finder_ext
        note fail-tempdir
        DMG_WORK="$(/usr/bin/mktemp -d)" || { /bin/rm -f "$DMG"; finalize; relaunch "$APP"; cleanup_script; exit 1; }
        /bin/chmod 700 "$DMG_WORK" 2>/dev/null || true
        SAFE_DMG="$DMG_WORK/update.dmg"
        if ! /bin/cp "$DMG" "$SAFE_DMG" 2>/dev/null; then
            /bin/rm -rf "$DMG_WORK"
            /bin/rm -f "$DMG"
            finalize
            relaunch "$APP"
            cleanup_script
            exit 1
        fi
        note fail-dmg-verify
        DMG_VERIFY_REQ='\(dmgVerifyReq)'
        if ! /usr/bin/codesign -v --strict -R="$DMG_VERIFY_REQ" "$SAFE_DMG" 2>/dev/null; then
            /bin/rm -rf "$DMG_WORK"
            /bin/rm -f "$DMG"
            finalize
            relaunch "$APP"
            cleanup_script
            exit 1
        fi
        note fail-tempdir
        MNT="$(/usr/bin/mktemp -d)" || { /bin/rm -rf "$DMG_WORK"; /bin/rm -f "$DMG"; finalize; relaunch "$APP"; cleanup_script; exit 1; }
        note fail-mount
        if ! /usr/bin/hdiutil attach "$SAFE_DMG" -nobrowse -quiet -mountpoint "$MNT"; then
            /bin/rmdir "$MNT" 2>/dev/null
            /bin/rm -rf "$DMG_WORK"
            /bin/rm -f "$DMG"
            finalize
            relaunch "$APP"
            cleanup_script
            exit 1
        fi
        SRC="$(/usr/bin/find "$MNT" -maxdepth 1 -name '*.app' -print -quit)"
        LAUNCH="$APP"
        EXPECTED_NAME="$(/usr/bin/basename "$APP")"
        SRC_NAME=""
        [ -n "$SRC" ] && SRC_NAME="$(/usr/bin/basename "$SRC")"
        if [ -z "$SRC" ] || { [ "$SRC_NAME" != "MacSuite.app" ] && [ "$SRC_NAME" != "$EXPECTED_NAME" ]; }; then
            note fail-no-app-in-dmg
        else
            # Install under the verified MacSuite bundle name in the same folder.
            DIR="$(/usr/bin/dirname "$APP")"
            NAME="$SRC_NAME"
            DEST="$DIR/$NAME"
            # Stage the full copy FIRST; the old app is only removed after the
            # copy completed, so a failure mid-copy never leaves the user with no
            # app at all. The staging name is hidden: Spotlight recognizes the
            # copy as an app bundle whatever its suffix, and when the swap lands
            # while that copy is still being indexed, the installed app keeps
            # showing up in search as "Vorssaint.app.update-new".
            STAGE="$DIR/.$NAME.update-new"
            # A copy an earlier build left behind under the visible name is the
            # same leftover, still indexed; it goes with this one.
            /bin/rm -rf "$STAGE" "$DEST.update-new"
            note fail-copy
            if /usr/bin/ditto "$SRC" "$STAGE"; then
                # Clear ALL xattrs (quarantine + FinderInfo the DMG round-trip
                # adds): FinderInfo breaks strict signature verification.
                /usr/bin/xattr -cr "$STAGE" 2>/dev/null
                note fail-version
                BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$STAGE/Contents/Info.plist" 2>/dev/null)"
                if [ "$BUNDLE_VERSION" = "$EXPECTED_VERSION" ]; then
                    # Developer ID builds require Apple Gatekeeper (`spctl`) unless
                    # the user disabled Gatekeeper. Persistent self-signed builds rely
                    # on strict leaf-certificate codesign pinning on both DMG and app.
                    REQUIRE_GATEKEEPER=\(requireGatekeeper)
                    GATEKEEPER_OK=0
                    if [ "$REQUIRE_GATEKEEPER" = "0" ]; then
                        GATEKEEPER_OK=1
                    elif /usr/sbin/spctl --status 2>/dev/null | /usr/bin/grep -q disabled; then
                        GATEKEEPER_OK=1
                    elif /usr/sbin/spctl -a -t exec "$STAGE" >/dev/null 2>&1; then
                        GATEKEEPER_OK=1
                    fi
                    VERIFY_REQ='\(appVerifyReq)'
                    note fail-verify
                    if /usr/bin/codesign -v --deep --strict -R="$VERIFY_REQ" "$STAGE" 2>/dev/null \
                        && [ "$GATEKEEPER_OK" = 1 ]; then
                        note fail-swap
                        # The backup name is unique per run: after an elevated
                        # install the old bundle is root-owned, a later user-run
                        # cannot delete that backup, and reusing a fixed name
                        # would make the NEXT swap fail on it. Strays from
                        # earlier runs are swept best-effort (an elevated run
                        # clears even the root-owned ones).
                        BACKUP_NAME="$NAME.update-old.$PID"
                        BACKUP="$DEST.update-old.$PID"
                        /bin/rm -rf "$DEST".update-old "$DEST".update-old.* 2>/dev/null
                        SWAPPED=0
                        # Prefer APFS atomic directory replacement via NSFileManager.replaceItemAtURL
                        # so /Applications/MacSuite.app never vanishes mid-update (preserving macOS 26
                        # ControlCenter menu bar placement/visibility and LaunchServices continuity).
                        if [ -d "$DEST" ] && [ ! -L "$DEST" ]; then
                            if /usr/bin/osascript -l JavaScript - "$DEST" "$STAGE" "$BACKUP_NAME" <<'JXA_SWAP' >/dev/null 2>&1
        ObjC.import("Foundation");
        function run(argv) {
            var fm = $.NSFileManager.defaultManager;
            var dst = $.NSURL.fileURLWithPath(argv[0]);
            var src = $.NSURL.fileURLWithPath(argv[1]);
            var err = Ref();
            var ok = fm.replaceItemAtURLWithItemAtURLBackupItemNameOptionsResultingItemURLError(
                dst, src, argv[2], 0, null, err
            );
            if (!ok) { $.exit(1); }
        }
        JXA_SWAP
                            then
                                SWAPPED=1
                            fi
                        fi
                        if [ "$SWAPPED" = "0" ]; then
                            if { [ ! -d "$DEST" ] || /bin/mv "$DEST" "$BACKUP"; } \
                                && /bin/mv "$STAGE" "$DEST"; then
                                SWAPPED=1
                            fi
                        fi
                        if [ "$SWAPPED" = "1" ]; then
                            LAUNCH="$DEST"
                            note ok
                            # Installed as root: hand the bundle to the user, or
                            # the next user-path update cannot replace it.
                            if [ "$(/usr/bin/id -u)" = "0" ] && [ -n "$ASUSER" ]; then
                                /usr/sbin/chown -R "$ASUSER" "$DEST" 2>/dev/null
                            fi
                            /bin/rm -rf "$BACKUP"
                            # If the bundle was renamed, remove the old-named one.
                            # This happens only after the new bundle is in place.
                            [ "$DEST" != "$APP" ] && /bin/rm -rf "$APP"
                        else
                            [ -d "$BACKUP" ] && [ ! -d "$DEST" ] && /bin/mv "$BACKUP" "$DEST"
                        fi
                    fi
                fi
            fi
            /bin/rm -rf "$STAGE"
        fi
        /usr/bin/hdiutil detach "$MNT" -quiet 2>/dev/null \
            || /usr/bin/hdiutil detach "$MNT" -force -quiet 2>/dev/null \
            || true
        /bin/rmdir "$MNT" 2>/dev/null
        /bin/rm -rf "$DMG_WORK"
        /bin/rm -f "$DMG"
        # Re-register FinderSync ONLY after DMG is detached and $STAGE/$BACKUP are deleted
        # so pkd/Finder never discovers or duplicates extension proxies from temporary paths.
        if [ "$LAUNCH" = "$DEST" ] && [ -d "$LAUNCH" ]; then
            register_bundle "$LAUNCH"
            /bin/sleep 0.3
        fi
        finalize
        relaunch "$LAUNCH"
        cleanup_script
        """
    }

    /// Single-quotes a string for POSIX sh, closing and reopening the quote
    /// around every embedded single quote (same scheme as
    /// HomebrewSupport.shellQuote, minus its bare-word fast path).
    static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The shell command run with admin rights when the app's folder is not
    /// writable by the current user. The whole installer travels inline (no
    /// script file that another process could rewrite before root runs it)
    /// and is started in its own session (`DetachedProcess`) so the prompt
    /// returns immediately and the installer outlives the app it replaces.
    static func elevatedInstallCommand(appPath: String,
                                       dmgPath: String,
                                       pid: Int32,
                                       resultPath: String,
                                       uid: uid_t,
                                       expectedVersion: String) -> String {
        let script = shellSingleQuoted(installerScript())
        let args = [appPath, dmgPath, "\(pid)", resultPath, "\(uid)", expectedVersion]
            .map(shellSingleQuoted)
            .joined(separator: " ")
        return DetachedProcess.detachedShellCommand(
            quotedArgv: "/bin/sh -c \(script) macsuite-installer \(args)")
    }

    /// Whether the next install attempt should go straight through the admin
    /// prompt: a previous run failed at the copy or swap step, which is what
    /// missing write permission looks like from inside the installer. Other
    /// codes (bad mount, failed verification) are not permission problems, so
    /// elevating would just add a password prompt to the same failure.
    static func shouldForceAdminInstall(afterFailureCode code: String?) -> Bool {
        code == "fail-copy" || code == "fail-swap"
    }

    /// Human-readable explanation for an installer failure marker so failed
    /// in-place updates surface clearly in the UI instead of looping silently.
    static func failureReason(for code: String, language: AppLanguage) -> String {
        let isKo = language == .ko
        switch code {
        case "fail-dmg-verify":
            return isKo
                ? "다운로드한 업데이트 DMG의 서명 검증에 실패했습니다."
                : "Signature verification failed for the downloaded update DMG."
        case "fail-verify":
            return isKo
                ? "새 앱 번들의 코드 서명 또는 Gatekeeper 검증에 실패했습니다."
                : "Code signature or Gatekeeper verification failed for the new app bundle."
        case "fail-copy", "fail-swap":
            return isKo
                ? "응용 프로그램 폴더 쓰기 권한이 부족하거나 기존 앱이 사용 중입니다."
                : "Missing write permission in Applications or the existing app bundle is busy."
        case "fail-mount":
            return isKo
                ? "업데이트 DMG 디스크 이미지를 마운트할 수 없습니다."
                : "Could not mount the update DMG disk image."
        case "fail-version":
            return isKo
                ? "다운로드한 앱 버전이 릴리스 버전과 일치하지 않습니다."
                : "The downloaded app version did not match the release tag."
        case "fail-no-app-in-dmg":
            return isKo
                ? "업데이트 DMG 안에서 MacSuite.app을 찾을 수 없습니다."
                : "MacSuite.app was not found inside the update DMG."
        default:
            return isKo
                ? "업데이트 설치 중 오류가 발생했습니다."
                : "An error occurred while installing the update."
        }
    }

    /// Whether a new download fraction crossed into the next whole percent,
    /// so the published state changes ~100 times per download instead of on
    /// every URLSession callback. The first known fraction always counts.
    static func progressStepAdvanced(from current: Double?, to fraction: Double) -> Bool {
        guard let current else { return true }
        return Int(fraction * 100) > Int(current * 100)
    }

    /// Absolute ceiling for an update download. Releases are DMGs of roughly
    /// ten megabytes, so this is far above any real asset and only exists to
    /// stop a response that never ends.
    static let downloadCeilingBytes: Int64 = 200 * 1024 * 1024

    /// How many bytes the download may write before it is abandoned. The
    /// release lists the asset's exact size, so that is the bound whenever it
    /// looks sane; an absent or absurd size falls back to the ceiling.
    static func downloadByteLimit(expectedBytes: Int64?,
                                  ceiling: Int64 = downloadCeilingBytes) -> Int64 {
        guard let expectedBytes, expectedBytes > 0, expectedBytes <= ceiling else {
            return ceiling
        }
        return expectedBytes
    }

    /// Whether a finished download may be handed to the installer. The
    /// signature check still decides what gets installed; this only refuses
    /// bodies that cannot be the asset before they are handed to the installer
    /// and mounted.
    static func downloadIsUsable(status: Int,
                                 receivedBytes: Int64,
                                 expectedBytes: Int64?,
                                 ceiling: Int64 = downloadCeilingBytes) -> Bool {
        guard status == 200, receivedBytes > 0, receivedBytes <= ceiling else { return false }
        guard let expectedBytes, expectedBytes > 0 else { return true }
        return receivedBytes == expectedBytes
    }

    /// True when the app cannot be updated in place at all: running from the
    /// randomized read-only mount Gatekeeper uses for translocated apps, or
    /// from any other read-only volume (the mounted DMG). External writable
    /// volumes are fine, so this asks the file system instead of guessing
    /// from the path.
    static func runsFromImmutableLocation(appPath: String,
                                          volumeIsReadOnly: (String) -> Bool) -> Bool {
        appPath.contains("/AppTranslocation/") || volumeIsReadOnly(appPath)
    }
}
