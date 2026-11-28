// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import ServiceManagement

/// `Vorssaint --uninstall`: cleanly detaches the app from the system
/// before its bundle is removed. It unregisters the fan helper daemon and the
/// login item — so no dead entry lingers in System Settings › General › Login
/// Items — restores normal sleep if a closed-lid session left it disabled, and
/// puts back the Space rearranging setting.
///
/// Used by `Tools/uninstall.sh`. Must run from the installed bundle, since
/// `SMAppService.mainApp` is scoped to the running app's bundle identifier.
enum Uninstaller {
    static func runAndExit() -> Never {
        // The fan helper is a daemon service of its own, so unregistering the
        // main app as a login item never reaches it. Without this its root
        // registration outlives the bundle that carried its executable.
        let fanDetached = FanControlService.restoreAndUnregisterForRemoval()
        print(fanDetached
              ? "UNINSTALL: fan helper daemon unregistered"
              : "UNINSTALL: fan helper daemon still registered")
        let batteryDetached = BatteryLimitService.restoreAndUnregisterForRemoval()
        print(batteryDetached
              ? "UNINSTALL: battery limit helper daemon unregistered"
              : "UNINSTALL: battery limit helper daemon still registered")
        let detached = fanDetached && batteryDetached
        // This runs before `NSApplication.shared` exists, so the password
        // dialog the in-app uninstall falls back to is not available here: it
        // brings the app forward through `NSApp`, which is still nil. Reporting
        // is all this path can do, and `Tools/uninstall.sh` reads the setting
        // back itself rather than trusting the line below.
        if UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) {
            // A probe that did not answer proves nothing. Only a reading
            // that came back, and came back off, clears the restore.
            let probe = Shell.run("/usr/bin/pmset", ["-g"])
            let restored = Sudoers.pmsetDisableSleep(false)
                || (probe.status == 0
                    && !SudoersSupport.sleepDisabled(inPmsetOutput: probe.output))
            print(restored
                  ? "UNINSTALL: normal sleep restored"
                  : "UNINSTALL: sleep is still disabled")
        }
        if SpacesOrderHold.hasPendingRestore {
            print(SpacesOrderHold.restoreForRemoval()
                  ? "UNINSTALL: Space rearranging restored"
                  : "UNINSTALL: Space arrangement restoration could not be confirmed")
        }
        let hidOK = HIDRemapper().restoreAll()
        let unifiedHIDOK = UnifiedHIDRemapManager.shared.restoreAllSync()
        LogitechHIDPPService.shared.stopAndRestore()
        let logiRestored = LogitechHIDPPService.recoverPendingAtLaunch()
        var superKeyClean = true
        if UserDefaults.standard.bool(forKey: DefaultsKey.superKeyEnabled)
            || UserDefaults.standard.bool(forKey: DefaultsKey.superKeyMappingApplied) {
            superKeyClean = SuperKeyMappingGuard.clearAnyOwnedMapping()
            if superKeyClean {
                UserDefaults.standard.set(false, forKey: DefaultsKey.superKeyMappingApplied)
                UserDefaults.standard.removeObject(forKey: DefaultsKey.superKeyMappedSource)
            }
        }
        let hidClean = hidOK && unifiedHIDOK && logiRestored && superKeyClean
        print(hidClean
              ? "UNINSTALL: recorded keyboard & Logitech HID mappings restored"
              : "UNINSTALL: HID mapping restore had remaining entries")
        MouseAccelerationService.recoverPendingAtLaunch()
        if MenuBarSpacingStore.restoreIfManaged() {
            print("UNINSTALL: menu bar icon spacing restored")
        }
        let tailscaleClean = TailscaleFileShareService.cleanupOrphanedMountSync()
        print(tailscaleClean
              ? "UNINSTALL: Tailscale file-share mount clean"
              : "UNINSTALL: Tailscale file-share mount could not be removed")
        _ = CryptoIdentity.deleteMacSuiteKeychainIdentity()
        FinderContextMenuService.unregisterForRemoval()
        let loginClean: Bool
        switch LaunchAtLogin.unregisterAllForRemoval() {
        case .unregistered:
            loginClean = true
            print("UNINSTALL: login item unregistered")
        case .notRegistered:
            loginClean = true
            print("UNINSTALL: login item was not registered")
        case .failed(let reason):
            loginClean = false
            print("UNINSTALL: login item could not be unregistered (\(reason))")
        }
        exit((detached && tailscaleClean && hidClean && loginClean) ? EXIT_SUCCESS : EXIT_FAILURE)
    }
}
