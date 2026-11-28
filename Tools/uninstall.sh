#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

# Cleanly removes MacSuite and every piece of system state it created:
# the fan and battery limit helper daemons, the login item, TCC permissions,
# preferences, saved state, the app's own data folder and (if present) the
# password-free closed-lid sudoers rule. Leaves no dead entries behind.
set -uo pipefail

BUNDLE="com.wmyung.macsuite"
APP="/Applications/MacSuite.app"
LEGACY_APP=""

# A readable domain with a missing key is different from a failed read. Export
# the whole domain first, including an empty dictionary when it does not exist.
spaces_read_domain() {
    local snapshot
    snapshot="$(defaults export "$1" - 2>/dev/null)" || return 1
    /usr/bin/plutil -lint -s - <<< "$snapshot" >/dev/null 2>&1 || return 1
    print -r -- "$snapshot"
}

spaces_recovery_value() {
    local snapshot=$1 key=$2 kind value
    kind="$(/usr/bin/plutil -type "$key" - <<< "$snapshot" 2>/dev/null)" || return 0
    [[ "$kind" == string ]] || return 1
    value="$(/usr/bin/plutil -extract "$key" raw -o - - <<< "$snapshot" 2>/dev/null)" || return 1
    [[ -n "$value" ]] || return 1
    print -r -- "$value"
}

spaces_dock_preference() {
    local snapshot kind value
    snapshot="$(spaces_read_domain com.apple.dock)" || { print unknown; return; }
    kind="$(/usr/bin/plutil -type mru-spaces - <<< "$snapshot" 2>/dev/null)" || return 0
    value="$(/usr/bin/plutil -extract mru-spaces raw -o - - <<< "$snapshot" 2>/dev/null)" \
        || { print unknown; return; }
    case "$kind:$value" in
        bool:false|integer:0) print 0 ;;
        bool:true|integer:1) print 1 ;;
        *) print unknown ;;
    esac
}

spaces_dock_pid() {
    local pids result
    if pids="$(pgrep -x -U "$UID" Dock 2>/dev/null)"; then
        [[ -n "$pids" ]] && print -r -- "${pids%%$'\n'*}" || print unknown
    else
        result=$?
        [[ "$result" == 1 ]] || print unknown
    fi
    return 0
}

# What fixed Space order still owes, from the restore
# marker, the journal of a restart the Dock still owes, the Dock's mru-spaces
# value and the running Dock's process: "stuck" while rearranging is still off,
# "unloaded" while it is back on but the Dock keeps a fixed order until it
# restarts, and nothing when settled. The owed restart counts on its own,
# because the marker is gone once the setting is back. The journal counts only
# while the same Dock process runs and the preference still reads as written:
# a Dock that restarted since has read it, and any other value is a later
# change the Dock applied itself. An "off" marker owes nothing: rearranging was
# already off when the feature turned on, so it is the user's own. An
# inconclusive read is unknown while recovery is recorded, never absent.
spaces_leftover() {
    local owed=$1 journal=$2 preference=$3 dock_pid=$4
    local journal_pid journal_runs journal_wrote reads=""
    [[ ( -z "$owed" || "$owed" == off ) && -z "$journal" ]] && return 0
    case "$owed" in
        ""|absent|on|off) ;;
        *) print unknown; return ;;
    esac
    if [[ "$preference" == unknown || ( -n "$journal" && "$dock_pid" == unknown ) ]]; then
        print unknown
        return
    fi
    read -r journal_pid journal_runs journal_wrote <<< "$journal"
    if [[ -n "$journal" ]]; then
        if [[ "$journal_pid" != <-> || "$journal_runs" != (fixed|rearranging) || -z "$journal_wrote" ]]; then
            print unknown
            return
        fi
        local written
        for written in ${=journal_wrote}; do
            case "$written" in
                absent|on|off) ;;
                *) print unknown; return ;;
            esac
        done
    fi
    case "$preference" in
        0) reads=off ;;
        1) reads=on ;;
        "") reads=absent ;;
        *) print unknown; return ;;
    esac
    if [[ -n "$owed" && "$owed" != off && "$preference" == "0" ]]; then
        print stuck
    elif [[ "$journal_runs" == fixed && "$preference" != "0" && -n "$dock_pid" && "$journal_pid" == "$dock_pid"
            && " $journal_wrote " == *" $reads "* ]]; then
        print unloaded
    fi
}

spaces_removal_state() {
    local owed=$1 journal=$2
    [[ ( -z "$owed" || "$owed" == off ) && -z "$journal" ]] && return 0
    spaces_leftover "$owed" "$journal" "$(spaces_dock_preference)" "$(spaces_dock_pid)"
}

echo "▸ Quitting…"
# Ask MacSuite to quit cleanly first so applicationWillTerminate restores HID
# mappings, Tailscale shares, and system settings before falling back to pkill.
osascript -e "tell application id \"$BUNDLE\" to quit" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6; do
    pgrep -x MacSuite >/dev/null 2>&1 || break
    sleep 0.25
done
pkill -x MacSuite 2>/dev/null || true
sleep 0.4

# Detach from the system from inside whichever bundle still exists: unregisters
# the login item (no BTM tombstone), restores normal sleep and puts back Space
# rearranging.
# The fan helper's registration lives in the system, not in the bundle, so
# deleting the app below cannot reach it. Only the binary can drop it, and the
# check after the loop settles what its absence or failure left behind.
detached=1
ran_app=0
for candidate in "$APP/Contents/MacOS/MacSuite"; do
    if [[ -x "$candidate" ]]; then
        echo "▸ Detaching helper daemons and login item, restoring normal charging, sleep and Space rearranging…"
        ran_app=1
        if "$candidate" --uninstall; then detached=0; fi
        break
    fi
done
# `detached` cannot tell a failed unregister from no binary having run, and the
# second is ordinary: an app trashed by hand, then this script for the rest. It
# also cannot see a daemon that went despite a reported failure. launchctl
# settles both without sudo, and still finds a registration held back for a
# pending fan recovery, which is the one case that must keep warning.
if (( detached )); then
    launchctl print "system/$BUNDLE.fan-control" >/dev/null 2>&1
    fan_rc=$?
    launchctl print "system/$BUNDLE.battery-limit" >/dev/null 2>&1
    batt_rc=$?
    # 113 is "no such service", the only answer that proves absence. Any other
    # failure means launchctl could not tell us, and warning then is the honest
    # side of a check that exists to stop this script claiming what it cannot see.
    (( fan_rc == 113 && batt_rc == 113 )) && detached=0
fi

# Whether the closed-lid feature is the reason sleep is off. Read here because
# the preferences that hold it are deleted a few lines below, and without it a
# check on the setting alone would blame Vorssaint for a `pmset disablesleep 1`
# that somebody else, or the user, had set.
sleep_was_ours=0
[[ "$(defaults read "$BUNDLE" vorssDisabledSleep 2>/dev/null)" == "1" ]] && sleep_was_ours=1

# Whether Space rearranging is still owed back. `--uninstall` clears this
# marker once the setting is back, so one still here means that restore failed
# or never ran (an app trashed by hand). It is read here for the same reason
# as the sleep flag above.
if ! spaces_snapshot="$(spaces_read_domain "$BUNDLE")" \
    || ! spaces_owed="$(spaces_recovery_value "$spaces_snapshot" spacesOrderRestore)" \
    || ! spaces_journal="$(spaces_recovery_value "$spaces_snapshot" spacesOrderRestartPending)"; then
    print -u2 "Could not read Space arrangement recovery. The app and its preferences were kept."
    print -u2 "Try uninstalling again when the preferences can be read."
    exit 1
fi
spaces_before_removal="$(spaces_removal_state "$spaces_owed" "$spaces_journal")"
# Keeping the app only helps while it is still here to try again. An app
# already trashed by hand cannot restore anything, so the removal goes on and
# the warnings below say how to put rearranging back.
if [[ -n "$spaces_before_removal" ]] && (( ran_app )); then
    case "$spaces_before_removal" in
        stuck) print -u2 "Space rearranging has not been restored." ;;
        unloaded) print -u2 "The Dock has not loaded the restored Space arrangement yet." ;;
        *) print -u2 "Could not confirm that Space rearranging was restored." ;;
    esac
    print -u2 "The app and its recovery preferences were kept. Try uninstalling again."
    exit 1
fi

# Remember whether MacSuite customized global menu bar icon spacing, had an
# active TailIME HID undo record, or had an active Tailscale file-share mount
# so we can restore ONLY MacSuite's exact entries even if the app was trashed.
spacing_was_ours=0
spacing_preset="$(defaults read "$BUNDLE" menuBarOrganizerSpacingPreset 2>/dev/null || true)"
if [[ "$spacing_preset" == "compact" || "$spacing_preset" == "tight" ]]; then
    spacing_was_ours=1
fi
tailscale_mount_stuck=0
hid_stuck=0
hid_undo_json=""
unified_hid_undo_b64=""
tailscale_mount_b64=""
if (( ! ran_app )); then
    bundle_export="$(defaults export "$BUNDLE" - 2>/dev/null || true)"
    if [[ -n "$bundle_export" ]]; then
        hid_undo_json="$(/usr/bin/plutil -extract "TailIME\\.HIDUndoRecords\\.v1" json -o - - <<< "$bundle_export" 2>/dev/null || true)"
        unified_hid_undo_b64="$(/usr/bin/plutil -extract "MacSuite\\.UnifiedHIDUndo\\.v1" raw -o - - <<< "$bundle_export" 2>/dev/null || true)"
        tailscale_mount_b64="$(/usr/bin/plutil -extract "tailscaleShareActiveMount" raw -o - - <<< "$bundle_export" 2>/dev/null || true)"
    fi
fi

echo "▸ Resetting permissions (Accessibility, Screen Recording)…"
tccutil reset All "$BUNDLE" >/dev/null 2>&1 || true

# Unregister embedded Finder Sync extension so Finder stops holding the old bundle.
/usr/bin/pluginkit -e ignore -i "$BUNDLE.finder-sync" >/dev/null 2>&1 || true
if [[ -d "$APP/Contents/PlugIns/MacSuiteFinderSync.appex" ]]; then
    /usr/bin/pluginkit -r "$APP/Contents/PlugIns/MacSuiteFinderSync.appex" >/dev/null 2>&1 || true
fi
_finder_ext_exec="$APP/Contents/PlugIns/MacSuiteFinderSync.appex/Contents/MacOS/MacSuiteFinderSync"
for _ext_pid in $(/bin/ps -axo pid=,command= | /usr/bin/awk -v p="$_finder_ext_exec" '{ sub(/^[[:space:]]+/, ""); pid=$1; sub(/^[0-9]+[[:space:]]+/, ""); if ($0 == p || index($0, p " ") == 1) print pid }'); do
    [[ -n "$_ext_pid" ]] && /bin/kill "$_ext_pid" 2>/dev/null || true
done

# Remove ONLY MacSuite's own Keychain identity (never standalone TailIME).
security delete-generic-password -s "com.wmyung.macsuite.tailime.identity" -a "curve25519-key-agreement-v1" >/dev/null 2>&1 || true

# Restore default menu bar icon spacing if MacSuite changed it and `--uninstall` did not run.
if (( spacing_was_ours && ! ran_app )); then
    defaults delete -g NSStatusItemSpacing >/dev/null 2>&1 || true
    defaults delete -g NSStatusItemSelectionPadding >/dev/null 2>&1 || true
fi

# Surgically restore ONLY MacSuite's recorded keyboard HID undo pairs (TailIME + Unified Key Mapper)
# and ONLY MacSuite's recorded Tailscale share mount if the app bundle was already trashed.
if (( ! ran_app )) && [[ -n "$hid_undo_json" || -n "$unified_hid_undo_b64" || -n "$tailscale_mount_b64" ]]; then
    jxa_rc=0
    /usr/bin/osascript -l JavaScript - "$hid_undo_json" "$tailscale_mount_b64" "$unified_hid_undo_b64" <<'JXA_CLEANUP' >/dev/null 2>&1 || jxa_rc=$?
function run(argv) {
    var undoJson = argv[0] || "";
    var mountB64 = argv[1] || "";
    var unifiedB64 = argv[2] || "";
    var app = Application.currentApplication();
    app.includeStandardAdditions = true;

    // 1. Restore only exact recorded TailIME + Unified Key Mapper HID undo pairs (never wipe unrelated remaps).
    var pairs = [];
    if (undoJson.length > 0) {
        var undo = JSON.parse(undoJson);
        if (undo && typeof undo === "object") {
            for (var k in undo) {
                var r = undo[k];
                if (r && r.src && r.dst) {
                    pairs.push({
                        src: Number(r.src),
                        dst: Number(r.dst),
                        orig: (r.orig && r.orig !== "none") ? Number(r.orig) : null
                    });
                }
            }
        }
    }
    if (unifiedB64.length > 0) {
        var uData = $.NSData.alloc.initWithBase64EncodedStringOptions(unifiedB64, 0);
        if (uData) {
            var uStr = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(uData, $.NSUTF8StringEncoding));
            var uRecs = JSON.parse(uStr);
            if (uRecs && typeof uRecs === "object") {
                for (var uk in uRecs) {
                    var rec = uRecs[uk];
                    if (rec && Array.isArray(rec.entries)) {
                        for (var ei = 0; ei < rec.entries.length; ei++) {
                            var ent = rec.entries[ei];
                            if (ent && ent.src && ent.dst) {
                                pairs.push({
                                    src: Number(ent.src),
                                    dst: Number(ent.dst),
                                    orig: (ent.originalDst !== null && ent.originalDst !== undefined) ? Number(ent.originalDst) : null
                                });
                            }
                        }
                    }
                }
            }
        }
    }
    var hidFailed = false;
    var mountFailed = false;
    if (pairs.length > 0) {
        var raw = app.doShellScript("/usr/bin/hidutil property --matching keyboard --get UserKeyMapping");
        var mappingRe = /HIDKeyboardModifierMappingDst\s*=\s*(\d+);[\s\S]*?HIDKeyboardModifierMappingSrc\s*=\s*(\d+);|HIDKeyboardModifierMappingSrc\s*=\s*(\d+);[\s\S]*?HIDKeyboardModifierMappingDst\s*=\s*(\d+);/g;
        var matches = raw.match(/UserKeyMapping:\s*\([\s\S]*?\)/g) || [];
        if (matches.length === 0) {
            hidFailed = true;
        }
        var canonical = null, tables = [];
        for (var i = 0; i < matches.length; i++) {
            var cur = [], m;
            mappingRe.lastIndex = 0;
            while ((m = mappingRe.exec(matches[i])) !== null) {
                var pSrc = m[2] !== undefined ? Number(m[2]) : Number(m[3]);
                var pDst = m[1] !== undefined ? Number(m[1]) : Number(m[4]);
                cur.push({HIDKeyboardModifierMappingSrc: pSrc, HIDKeyboardModifierMappingDst: pDst});
            }
            var filtered = cur.slice(), changed = false;
            for (var j = 0; j < pairs.length; j++) {
                var p = pairs[j];
                var before = filtered.length;
                filtered = filtered.filter(function(e) {
                    return !(e.HIDKeyboardModifierMappingSrc === p.src && e.HIDKeyboardModifierMappingDst === p.dst);
                });
                if (filtered.length !== before) {
                    changed = true;
                    if (p.orig !== null && isFinite(p.orig)) {
                        filtered.push({HIDKeyboardModifierMappingSrc: p.src, HIDKeyboardModifierMappingDst: p.orig});
                    }
                }
            }
            var key = JSON.stringify(filtered);
            if (canonical === null) canonical = key;
            else if (canonical !== key) { tables = []; hidFailed = true; break; }
            tables.push({changed: changed, filtered: filtered});
        }
        if (tables.length > 0 && tables.some(function(t) { return t.changed; })) {
            var task = $.NSTask.alloc.init;
            task.executableURL = $.NSURL.fileURLWithPath("/usr/bin/hidutil");
            task.arguments = ["property", "--matching", "keyboard", "--set", JSON.stringify({UserKeyMapping: tables[0].filtered})];
            task.launchAndReturnError(null);
            task.waitUntilExit;
            if (task.terminationStatus !== 0) { hidFailed = true; }
        }
    }

    // 2. Unmount ONLY the exact Tailscale share mount MacSuite persisted (never touch other ports).
    if (mountB64.length > 0) {
        var nsData = $.NSData.alloc.initWithBase64EncodedStringOptions(mountB64, 0);
        if (nsData) {
            var jsonStr = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(nsData, $.NSUTF8StringEncoding));
            var rec = JSON.parse(jsonStr);
            var sub = (rec.scope === "funnel") ? "funnel" : (rec.scope === "tailnet" ? "serve" : null);
            var port = Number(rec.httpsPort);
            var mpath = rec.mountPath;
            if (sub && (port === 443 || port === 8443 || port === 10000) && mpath === "/macsuite-share") {
                var clis = ["/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"];
                var fm = $.NSFileManager.defaultManager;
                var unmounted = false;
                for (var c = 0; c < clis.length; c++) {
                    if (fm.isExecutableFileAtPath(clis[c])) {
                        var t = $.NSTask.alloc.init;
                        t.executableURL = $.NSURL.fileURLWithPath(clis[c]);
                        t.arguments = [sub, "--https=" + port, "--set-path=" + mpath, "off"];
                        t.launchAndReturnError(null);
                        t.waitUntilExit;
                        if (t.terminationStatus === 0) unmounted = true;
                        break;
                    }
                }
                if (!unmounted) {
                    console.log("TAILSCALE_UNMOUNT_FAILED:" + sub + ":" + port);
                    mountFailed = true;
                }
            }
        }
    }
    if (mountFailed && hidFailed) { $.exit(4); }
    if (mountFailed) { $.exit(2); }
    if (hidFailed) { $.exit(3); }
}
JXA_CLEANUP
    if (( jxa_rc == 2 )); then
        tailscale_mount_stuck=1
    elif (( jxa_rc == 3 )); then
        hid_stuck=1
    elif (( jxa_rc == 4 )); then
        tailscale_mount_stuck=1
        hid_stuck=1
    elif (( jxa_rc != 0 )); then
        hid_stuck=1
    fi
fi

# Also detect if `--uninstall` ran but left `tailscaleShareActiveMount` or HID undo records persisted.
if (( ran_app )) && defaults read "$BUNDLE" tailscaleShareActiveMount >/dev/null 2>&1; then
    tailscale_mount_stuck=1
fi
if (( ran_app )) && { defaults read "$BUNDLE" "TailIME.HIDUndoRecords.v1" >/dev/null 2>&1 \
    || defaults read "$BUNDLE" "MacSuite.UnifiedHIDUndo.v1" >/dev/null 2>&1 \
    || defaults read "$BUNDLE" "MacSuite.LogitechHIDPPDiversion.v1" >/dev/null 2>&1 \
    || [[ "$(defaults read "$BUNDLE" superKeyMappingApplied 2>/dev/null)" == "1" ]]; }; then
    hid_stuck=1
fi
if (( ! ran_app )) && { defaults read "$BUNDLE" "MacSuite.LogitechHIDPPDiversion.v1" >/dev/null 2>&1 \
    || [[ "$(defaults read "$BUNDLE" superKeyMappingApplied 2>/dev/null)" == "1" ]]; }; then
    hid_stuck=1
fi

echo "▸ Removing app, preferences, saved state and stored data (clipboard history, shelf files, share links)…"
rm -rf "$APP" "$LEGACY_APP"
login_agent_stuck=0
LOGIN_AGENT_PLIST="$HOME/Library/LaunchAgents/$BUNDLE.login.plist"
if [[ -e "$LOGIN_AGENT_PLIST" || -L "$LOGIN_AGENT_PLIST" ]]; then
    rm -f "$LOGIN_AGENT_PLIST" 2>/dev/null || true
    launchctl bootout "gui/$UID/$BUNDLE.login" >/dev/null 2>&1 || true
    if [[ -e "$LOGIN_AGENT_PLIST" || -L "$LOGIN_AGENT_PLIST" ]]; then
        login_agent_stuck=1
    fi
fi
defaults delete "$BUNDLE" >/dev/null 2>&1 || true
rm -f "$HOME/Library/Preferences/$BUNDLE.plist"
rm -rf "$HOME/Library/Saved Application State/$BUNDLE.savedState"
# Clipboard history, shelf files, captures and the share delete tokens live
# here; the in-app uninstall takes them, so this path must not keep them.
rm -rf "$HOME/Library/Application Support/$BUNDLE"
rm -rf "$HOME/Library/Caches/$BUNDLE"
# Written by URLSession on the app's behalf, so they exist without the app ever
# naming the path; `defaults delete` does not reach them either.
rm -rf "$HOME/Library/HTTPStorages/$BUNDLE" "$HOME/Library/HTTPStorages/$BUNDLE.binarycookies"
# `defaults delete` does not reach ByHost. The (N) qualifier is load-bearing:
# without it zsh aborts the command on an unmatched pattern, which is the
# ordinary case, and prints an error over a successful uninstall.
rm -f "$HOME/Library/Preferences/ByHost/$BUNDLE".*.plist(N)

# The closed-lid rule under its current name and the two earlier ones, the
# same files the app looks for. Each path is checked on its own. zsh passes an
# unquoted string to a command as a single word, and one `ls` over all three
# fails as soon as any of them is missing.
RULES=(/etc/sudoers.d/macsuite-clamshell)
found_rules=()
for rule in "${RULES[@]}"; do
    [[ -e "$rule" ]] && found_rules+=("$rule")
done
if (( ${#found_rules} )); then
    echo "▸ Removing closed-lid sudoers rule (asks for your admin password)…"
    osascript -e "do shell script \"rm -f $found_rules\" with administrator privileges with prompt \"MacSuite uninstaller\"" || true
fi

# `--uninstall` restores sleep, but it runs before the app has an
# NSApplication and so cannot raise the password dialog the in-app uninstall
# falls back to. A restore that needed one therefore reaches here as a setting
# still switched on. `pmset -g` reads it without sudo, and this is the only
# warning anyone will get: the app that knew the setting was its doing has
# just been removed.
sleep_stuck=0
sleep_unknown=0
if (( sleep_was_ours )); then
    sleep_state="$(pmset -g 2>/dev/null | awk '/SleepDisabled/ { print $2 }')"
    # "0" is the only answer that proves sleep came back, and "1" the only one
    # that proves it did not. Anything else is pmset not answering: it must not
    # pass as success, and it must not be reported as a failed restore either.
    if [[ "$sleep_state" == "1" ]]; then
        sleep_stuck=1
    elif [[ "$sleep_state" != "0" ]]; then
        sleep_unknown=1
    fi
fi

# With the marker gone, nothing will ever put Space rearranging back, so this
# is the only warning anyone will get. Only a 0 proves it is still off: a
# missing key is the system default, which rearranges. This only reads the
# Dock's preference; changing it is left to the user.
spaces_stuck=0
spaces_unloaded=0
spaces_unknown=0
case "$(spaces_removal_state "$spaces_owed" "$spaces_journal")" in
    stuck) spaces_stuck=1 ;;
    unloaded) spaces_unloaded=1 ;;
    unknown) spaces_unknown=1 ;;
esac

if (( detached == 0 && sleep_stuck == 0 && sleep_unknown == 0 && spaces_stuck == 0 && spaces_unloaded == 0 && spaces_unknown == 0 && tailscale_mount_stuck == 0 && hid_stuck == 0 && login_agent_stuck == 0 )); then
    echo "✓ MacSuite fully removed."
    exit 0
fi
if (( login_agent_stuck )); then
    echo "⚠ MacSuite removed, but its fallback login agent plist could not be deleted: $LOGIN_AGENT_PLIST" >&2
fi
if (( hid_stuck )); then
    echo "⚠ MacSuite removed, but one or more recorded keyboard or Logitech HID remappings could not be confirmed restored (e.g. a remapped device was unplugged)." >&2
    echo "  Reboot (and power-cycle a Logitech mouse if needed) or reset keyboard mappings with:" >&2
    echo "  /usr/bin/hidutil property --matching keyboard --set '{\"UserKeyMapping\":[]}'" >&2
fi
if (( tailscale_mount_stuck )); then
    echo "⚠ MacSuite removed, but its Tailscale /macsuite-share mount could not be cleared." >&2
    echo "  Check \`tailscale serve status\` and remove /macsuite-share with:" >&2
    echo "  tailscale funnel --https=<port> --set-path=/macsuite-share off" >&2
fi
if (( detached )); then
    echo "⚠ MacSuite removed, but its helper daemon is still registered with the system." >&2
    echo "  Reinstall MacSuite, then use Settings › Advanced to uninstall from inside the app." >&2
fi
if (( sleep_stuck )); then
    echo "⚠ MacSuite removed, but this Mac still has sleep switched off." >&2
    echo "  Closed-lid mode disabled it, and restoring it needed a password this script could not ask for." >&2
    echo "  Put it back with: sudo pmset disablesleep 0" >&2
fi
if (( sleep_unknown )); then
    echo "⚠ MacSuite removed, but whether sleep came back could not be read." >&2
    echo "  Closed-lid mode had switched it off. Check with: pmset -g | grep SleepDisabled" >&2
    echo "  If that reads 1, put it back with: sudo pmset disablesleep 0" >&2
fi
if (( spaces_stuck )); then
    echo "⚠ MacSuite removed, but Spaces are still kept in a fixed order." >&2
    echo "  Fixed Space order had turned rearranging off, and it was not put back." >&2
    echo "  Turn it back on in System Settings › Desktop & Dock with" >&2
    echo "  \"Automatically rearrange Spaces based on most recent use\"." >&2
fi
if (( spaces_unloaded )); then
    echo "⚠ MacSuite removed, but the Dock still keeps Spaces in a fixed order." >&2
    echo "  Space rearranging was put back on, and the Dock reads it when it restarts." >&2
    echo "  Log out and back in to finish." >&2
fi
if (( spaces_unknown )); then
    print -u2 "MacSuite removed, but whether Space rearranging was restored could not be confirmed."
    print -u2 "Check Automatically rearrange Spaces based on most recent use in System Settings."
fi
exit 1
