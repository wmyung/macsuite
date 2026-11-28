// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Darwin
import Foundation

/// Unit, contract, and live-subprocess verification for sleep/wake resilience:
/// SIGPIPE immunity, hardened bundle-deletion watchdog, detached keep-alive
/// guardian, bounded lifecycle breadcrumb logs, and MacBook notch occlusion.
enum AppLifecycleTests {
    static func run(_ suite: TestSuite) {
        // MARK: - BundleWatchdogPolicy arming rules

        suite.expect(
            BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: "/Applications/MacSuite.app",
                volumeIsReadOnly: { _ in false }
            ),
            "watchdog arms for a writable /Applications/MacSuite.app install"
        )
        suite.expect(
            !BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: "/private/var/folders/xx/yy/T/AppTranslocation/UUID/d/MacSuite.app",
                volumeIsReadOnly: { _ in false }
            ),
            "watchdog refuses to arm from an App Translocation path"
        )
        suite.expect(
            !BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: "/Volumes/MacSuite/MacSuite.app",
                volumeIsReadOnly: { _ in false }
            ),
            "watchdog refuses to arm from a mounted /Volumes/ path"
        )
        suite.expect(
            !BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: "/Applications/MacSuite.app",
                volumeIsReadOnly: { _ in true }
            ),
            "watchdog refuses to arm on a read-only volume"
        )
        suite.expect(
            !BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: "/",
                volumeIsReadOnly: { _ in false }
            ) && !BundleWatchdogPolicy.shouldArmWatchdog(
                bundlePath: "/Applications/MacSuite",
                volumeIsReadOnly: { _ in false }
            ),
            "watchdog refuses non-app or root paths"
        )

        // MARK: - BundleWatchdogPolicy probe classification

        suite.expect(
            BundleWatchdogPolicy.evaluateProbe(
                bundleExists: true,
                bundleErrno: 0,
                executableExists: true,
                executableErrno: 0,
                parentExists: true
            ) == .present,
            "existing bundle classifies as present"
        )
        suite.expect(
            BundleWatchdogPolicy.evaluateProbe(
                bundleExists: false,
                bundleErrno: ENOENT,
                executableExists: false,
                executableErrno: ENOENT,
                parentExists: true
            ) == .confirmedMissing,
            "ENOENT on both bundle and executable with live parent classifies as confirmedMissing"
        )
        suite.expect(
            BundleWatchdogPolicy.evaluateProbe(
                bundleExists: false,
                bundleErrno: EACCES,
                executableExists: false,
                executableErrno: EACCES,
                parentExists: true
            ) == .transientOrUnmounted
                && BundleWatchdogPolicy.evaluateProbe(
                    bundleExists: false,
                    bundleErrno: EBUSY,
                    executableExists: false,
                    executableErrno: ENOENT,
                    parentExists: true
                ) == .transientOrUnmounted
                && BundleWatchdogPolicy.evaluateProbe(
                    bundleExists: false,
                    bundleErrno: ENOENT,
                    executableExists: false,
                    executableErrno: ENOENT,
                    parentExists: false
                ) == .transientOrUnmounted
                && BundleWatchdogPolicy.evaluateProbe(
                    bundleExists: false,
                    bundleErrno: ENOENT,
                    executableExists: true,
                    executableErrno: 0,
                    parentExists: true
                ) == .transientOrUnmounted,
            "transient errors, missing parent directory, or live executable never classify as confirmedMissing"
        )

        // MARK: - BundleWatchdogPolicy sleep/wake state machine

        var state = BundleWatchdogPolicy.WatchdogState()
        suite.expect(
            !state.step(probe: .confirmedMissing, now: 100, isInstallingUpdate: false),
            "first confirmed miss does not terminate"
        )
        suite.expect(
            !state.step(probe: .confirmedMissing, now: 103, isInstallingUpdate: false),
            "second confirmed miss does not terminate (requires 3)"
        )
        // Sleep resets streak and blocks ticks during system sleep.
        state.noteSystemWillSleep()
        suite.expect(state.consecutiveMisses == 0 && state.systemSleeping,
                     "system sleep clears watchdog miss streak")
        // A stray screensDidWake during active system sleep must NOT clear systemSleeping.
        state.noteScreensDidWake(now: 105)
        suite.expect(state.systemSleeping,
                     "screensDidWake alone does not prematurely clear systemSleeping")
        suite.expect(
            !state.step(probe: .confirmedMissing, now: 106, isInstallingUpdate: false)
                && !state.step(probe: .confirmedMissing, now: 125, isInstallingUpdate: false)
                && !state.step(probe: .confirmedMissing, now: 130, isInstallingUpdate: false),
            "watchdog never fires while systemSleeping even past a stray screen-wake grace"
        )
        // System wake clears systemSleeping and arms 15s grace window.
        state.noteSystemDidWake(now: 200)
        suite.expect(
            !state.systemSleeping
                && !state.step(probe: .confirmedMissing, now: 205, isInstallingUpdate: false)
                && !state.step(probe: .confirmedMissing, now: 210, isInstallingUpdate: false)
                && !state.step(probe: .confirmedMissing, now: 214.9, isInstallingUpdate: false),
            "watchdog suppresses misses during the 15s post-wake grace window"
        )
        // A follow-up screensDidWake refreshes grace without sticking in sleep.
        state.noteScreensDidWake(now: 214)
        suite.expect(
            !state.systemSleeping
                && !state.step(probe: .confirmedMissing, now: 228, isInstallingUpdate: false),
            "follow-up screensDidWake refreshes wake grace without entering sleep"
        )
        // Transient error resets streak after grace.
        suite.expect(!state.step(probe: .confirmedMissing, now: 230, isInstallingUpdate: false),
                     "miss 1 after wake grace")
        suite.expect(!state.step(probe: .confirmedMissing, now: 233, isInstallingUpdate: false),
                     "miss 2 after wake grace")
        suite.expect(!state.step(probe: .transientOrUnmounted, now: 236, isInstallingUpdate: false),
                     "transient error resets consecutive miss streak")
        suite.expect(state.consecutiveMisses == 0,
                     "streak returns to zero after transient error")
        // Installing update resets streak.
        suite.expect(!state.step(probe: .confirmedMissing, now: 239, isInstallingUpdate: false),
                     "miss 1 before update")
        suite.expect(!state.step(probe: .confirmedMissing, now: 242, isInstallingUpdate: true),
                     "active update suppresses watchdog and resets streak")
        suite.expect(state.consecutiveMisses == 0,
                     "streak returns to zero during update")
        // Three consecutive confirmed misses outside sleep/grace/update fire.
        suite.expect(!state.step(probe: .confirmedMissing, now: 245, isInstallingUpdate: false),
                     "miss 1/3")
        suite.expect(!state.step(probe: .confirmedMissing, now: 248, isInstallingUpdate: false),
                     "miss 2/3")
        suite.expect(state.step(probe: .confirmedMissing, now: 251, isInstallingUpdate: false),
                     "miss 3/3 fires termination")

        // MARK: - KeepAliveGuardianPolicy

        suite.expect(
            KeepAliveGuardianPolicy.shouldArmGuardian(
                enabled: true,
                isDeveloperBuild: false,
                bundlePath: "/Applications/MacSuite.app",
                executablePath: "/Applications/MacSuite.app/Contents/MacOS/MacSuite",
                volumeIsReadOnly: { _ in false }
            ),
            "keep-alive guardian arms for enabled release install in /Applications"
        )
        suite.expect(
            !KeepAliveGuardianPolicy.shouldArmGuardian(
                enabled: false,
                isDeveloperBuild: false,
                bundlePath: "/Applications/MacSuite.app",
                executablePath: "/Applications/MacSuite.app/Contents/MacOS/MacSuite",
                volumeIsReadOnly: { _ in false }
            ) && !KeepAliveGuardianPolicy.shouldArmGuardian(
                enabled: true,
                isDeveloperBuild: true,
                bundlePath: "/Applications/MacSuite (Developer).app",
                executablePath: "/Applications/MacSuite (Developer).app/Contents/MacOS/MacSuiteDeveloper",
                volumeIsReadOnly: { _ in false }
            ) && !KeepAliveGuardianPolicy.shouldArmGuardian(
                enabled: true,
                isDeveloperBuild: false,
                bundlePath: "/Volumes/MacSuite/MacSuite.app",
                executablePath: "/Volumes/MacSuite/MacSuite.app/Contents/MacOS/MacSuite",
                volumeIsReadOnly: { _ in false }
            ) && !KeepAliveGuardianPolicy.shouldArmGuardian(
                enabled: true,
                isDeveloperBuild: false,
                bundlePath: "/private/var/folders/x/y/T/AppTranslocation/123/d/MacSuite.app",
                executablePath: "/private/var/folders/x/y/T/AppTranslocation/123/d/MacSuite.app/Contents/MacOS/MacSuite",
                volumeIsReadOnly: { _ in false }
            ),
            "keep-alive guardian stays off when disabled, in dev builds, on DMG/Volumes, or translocated"
        )

        let guardianScript = KeepAliveGuardianPolicy.guardianScript()
        suite.expect(
            guardianScript.contains("trap 'STOP=1; release_lock; exit 0' INT TERM HUP")
                && guardianScript.contains("[ \"$status\" = \"clean\" ] && exit 0")
                && guardianScript.contains("loginwindow")
                && guardianScript.contains("/dev/console")
                && guardianScript.contains("wait_for_active_console")
                && guardianScript.contains("acquire_budget_lock")
                && guardianScript.contains("$LOCK_DIR/pid")
                && guardianScript.contains("consume_restart_budget || exit 0")
                && guardianScript.contains("/usr/bin/open -g \"$APP\"")
                && !guardianScript.contains("exec \"$EXEC\""),
            "guardian script honors SIGTERM/clean-quit/loginwindow/patient-console/pid-locked-fail-closed-budget rules and launches via open -g"
        )

        // MARK: - LifecycleLogSupport

        let cleanLog = """
        2026-11-28T01:00:00Z launch pid=100 ver=1.5.1
        2026-11-28T01:05:00Z heartbeat foot_mb=62
        2026-11-28T01:10:00Z will_terminate
        """
        let uncleanLog = """
        2026-11-28T01:00:00Z launch pid=100 ver=1.5.1
        2026-11-28T01:05:00Z will_sleep foot_mb=64
        2026-11-28T02:00:00Z did_wake foot_mb=66
        2026-11-28T02:00:12Z keepalive_relaunch old_pid=100 recent=1
        """
        suite.expect(!LifecycleLogSupport.previousRunWasUnclean(in: ""),
                     "empty lifecycle log is not unclean")
        suite.expect(!LifecycleLogSupport.previousRunWasUnclean(in: cleanLog),
                     "log ending with will_terminate is clean")
        suite.expect(LifecycleLogSupport.previousRunWasUnclean(in: uncleanLog),
                     "log ending with did_wake + keepalive_relaunch (no will_terminate) is detected as unclean")
        let relaunchedThenDied = """
        2026-11-28T02:00:12Z keepalive_relaunch old_pid=100 recent=1
        2026-11-28T02:00:14Z launch pid=200 prev_unclean=true prev_event=2026-11-28T02:00:12Z keepalive_relaunch old_pid=100 recent=1
        """
        suite.expect(LifecycleLogSupport.previousRunWasUnclean(in: relaunchedThenDied),
                     "launch line whose prev_event mentions keepalive_relaunch is still recognized as an app event")
        suite.expect(LifecycleLogSupport.lastEventSummary(in: cleanLog) == "2026-11-28T01:10:00Z will_terminate",
                     "lastEventSummary reads final non-empty line")
        let longLog = (0..<200).map { "2026-11-28T00:00:00Z heartbeat seq=\($0)\n" }.joined()
        let trimmed = LifecycleLogSupport.trimmedLogContent(longLog, maxBytes: 256)
        suite.expect(trimmed.utf8.count <= 256 && trimmed.contains("seq=199") && !trimmed.contains("seq=0\n"),
                     "trimmedLogContent keeps newest complete lines within byte budget")
        let koreanLog = (0..<60).map { "2026-11-28T00:00:00Z launch 경로=/응용프로그램/맥수트-\($0).app\n" }.joined()
        let trimmedKorean = LifecycleLogSupport.trimmedLogContent(koreanLog, maxBytes: 200)
        suite.expect(trimmedKorean.utf8.count <= 200 && trimmedKorean.contains("맥수트-59.app") && !trimmedKorean.contains("\u{FFFD}"),
                     "trimmedLogContent preserves UTF-8 character boundaries for multi-byte Korean paths")

        // MARK: - MacBook notch occlusion detection

        let notchedScreen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rightOfNotch = CGRect(x: 840, y: 945, width: 672, height: 37)
        let visibleIcon = CGRect(x: 1120, y: 948, width: 28, height: 24)
        let notchOccludedIcon = CGRect(x: 780, y: 948, width: 28, height: 24)
        suite.expect(
            !StatusItemPlacementSupport.isOccludedByNotch(
                visibleIcon,
                screenFrame: notchedScreen,
                auxiliaryTopRight: rightOfNotch
            ),
            "icon inside auxiliaryTopRightArea is not notch-occluded"
        )
        suite.expect(
            StatusItemPlacementSupport.isOccludedByNotch(
                notchOccludedIcon,
                screenFrame: notchedScreen,
                auxiliaryTopRight: rightOfNotch
            ),
            "icon pushed left of auxiliaryTopRightArea is flagged as notch-occluded"
        )
        suite.expect(
            !StatusItemPlacementSupport.isOccludedByNotch(
                notchOccludedIcon,
                screenFrame: notchedScreen,
                auxiliaryTopRight: nil
            ),
            "non-notched display (nil auxiliaryTopRight) never flags notch occlusion"
        )

        // MARK: - Live behavioral tests: SIGPIPE immunity & DetachedProcess.spawnWithStdinPipe

        do {
            // 1) Detached child closes stdin immediately; parent writes with F_SETNOSIGPIPE
            //    and must receive EPIPE gracefully instead of dying from SIGPIPE.
            let (pid, writeFD) = try DetachedProcess.spawnWithStdinPipe("/bin/sh", ["-c", "exit 0"])
            var status: Int32 = 0
            for _ in 0..<40 {
                let waited = waitpid(pid, &status, WNOHANG)
                if waited == pid { break }
                usleep(25_000)
            }
            let payload = Array("clean\n".utf8)
            let written = payload.withUnsafeBytes { raw in
                Darwin.write(writeFD, raw.baseAddress!, payload.count)
            }
            let writeErr = errno
            Darwin.close(writeFD)
            suite.expect(written == -1 && writeErr == EPIPE,
                         "writing to exited detached child returns EPIPE instead of SIGPIPE-killing the process")

            // 2) Detached child waits on stdin and writes marker only if it does NOT receive "clean".
            let markerURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsuite-guardian-clean-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: markerURL) }
            let cleanScript = """
            IFS= read -r status
            [ "$status" = "clean" ] && exit 0
            echo "unexpected:$status" > "$1"
            """
            let (cleanPID, cleanFD) = try DetachedProcess.spawnWithStdinPipe(
                "/bin/sh", ["-c", cleanScript, "macsuite-test-guardian", markerURL.path]
            )
            let cleanData = Array("clean\n".utf8)
            let cleanWritten = cleanData.withUnsafeBytes { raw in
                Darwin.write(cleanFD, raw.baseAddress!, cleanData.count)
            }
            Darwin.close(cleanFD)
            var cleanStatus: Int32 = -1
            var reaped = false
            for _ in 0..<40 {
                let waited = waitpid(cleanPID, &cleanStatus, WNOHANG)
                if waited == cleanPID { reaped = true; break }
                usleep(25_000)
            }
            suite.expect(
                cleanWritten == cleanData.count
                    && reaped
                    && !FileManager.default.fileExists(atPath: markerURL.path),
                "detached pipe guardian exits cleanly without triggering recovery when given 'clean'"
            )
        } catch {
            suite.expect(false, "DetachedProcess.spawnWithStdinPipe live test failed: \(error)")
        }

        // MARK: - Source & Info.plist contract checks

        let mainSource = (try? String(contentsOfFile: "Sources/Vorssaint/main.swift", encoding: .utf8)) ?? ""
        suite.expect(mainSource.contains("signal(SIGPIPE, SIG_IGN)"),
                     "main.swift ignores SIGPIPE process-wide at startup")

        let infoPlist = NSDictionary(contentsOfFile: "Resources/Info.plist") as? [String: Any]
        suite.expect(
            (infoPlist?["NSSupportsAutomaticTermination"] as? Bool) == false
                && (infoPlist?["NSSupportsSuddenTermination"] as? Bool) == false
                && infoPlist?["NSAppSleepDisabled"] == nil,
            "Info.plist disables automatic/sudden termination without setting battery-costly NSAppSleepDisabled"
        )

        let appDelegateSource = (try? String(contentsOfFile: "Sources/Vorssaint/App/AppDelegate.swift", encoding: .utf8)) ?? ""
        let watchdogBody = appDelegateSource
            .components(separatedBy: "private func startBundleDeletionWatchdog()")
            .dropFirst().first?
            .components(separatedBy: "private func stopBundleDeletionWatchdog()")
            .first ?? ""
        suite.expect(
            !watchdogBody.isEmpty
                && !watchdogBody.contains("SMAppService.mainApp.unregister()")
                && watchdogBody.contains("BundleWatchdogPolicy.shouldArmWatchdog")
                && watchdogBody.contains("AppKeepAliveGuardian.shared.disarmCleanly()"),
            "bundle deletion watchdog uses hardened policy, disarms keep-alive guardian, and never unregisters login item"
        )
        suite.expect(
            appDelegateSource.contains("disableAutomaticTermination")
                && appDelegateSource.contains("disableSuddenTermination")
                && appDelegateSource.contains("applicationShouldTerminateAfterLastWindowClosed")
                && appDelegateSource.contains("AppKeepAliveGuardian.shared.disarmCleanly()")
                && !appDelegateSource.contains(".latencyCritical"),
            "AppDelegate disables automatic/sudden termination without battery-costly .latencyCritical and disarms guardian on quit"
        )

        let selfUninstallSource = (try? String(contentsOfFile: "Sources/Vorssaint/Services/SelfUninstall.swift", encoding: .utf8)) ?? ""
        suite.expect(selfUninstallSource.contains("AppKeepAliveGuardian.shared.disarmCleanly()"),
                     "SelfUninstall disarms the keep-alive guardian before quitting")

        let lifecycleMonitorSource = (try? String(contentsOfFile: "Sources/Vorssaint/Services/AppLifecycleMonitor.swift", encoding: .utf8)) ?? ""
        suite.expect(
            lifecycleMonitorSource.contains("waitpid(childPID, &status, WNOHANG)")
                && lifecycleMonitorSource.contains("DispatchSource.makeProcessSource")
                && lifecycleMonitorSource.contains("flock(lockFD, LOCK_EX)")
                && !lifecycleMonitorSource.contains("Darwin.kill(childPID, 0)"),
            "AppKeepAliveGuardian uses waitpid + DispatchSourceProcess (not kill(pid, 0)) and AppLifecycleMonitor uses flock"
        )

        for guardFile in [
            "Sources/Vorssaint/Services/TailIME/App/TailIMEHIDMappingGuard.swift",
            "Sources/Vorssaint/Services/Network/TailscaleFileShareService.swift",
            "Sources/Vorssaint/Services/SuperKey/SuperKeyMappingGuard.swift",
            "Sources/Vorssaint/Services/MouseAcceleration/MouseAccelerationGuard.swift",
            "Sources/Vorssaint/Services/KeyboardMapper/UnifiedHIDRemapManager.swift",
        ] {
            let src = (try? String(contentsOfFile: guardFile, encoding: .utf8)) ?? ""
            suite.expect(src.contains("F_SETNOSIGPIPE"),
                         "\(guardFile) sets F_SETNOSIGPIPE on its guard pipe write descriptor")
        }

        // MARK: - IOHIDEventSystemClient lifetime & sleep/wake UAF regression contracts

        let unifiedHIDSource = (try? String(
            contentsOfFile: "Sources/Vorssaint/Services/KeyboardMapper/UnifiedHIDRemapManager.swift",
            encoding: .utf8
        )) ?? ""
        let unifiedInitBody = unifiedHIDSource
            .components(separatedBy: "    private init() {")
            .dropFirst().first?
            .components(separatedBy: "    private func scheduleReconcileRetries()")
            .first ?? ""
        suite.expect(
            !unifiedHIDSource.contains("enumeratePhysicalKeyboards()")
                && unifiedHIDSource.contains("withPhysicalKeyboards<T>")
                && unifiedHIDSource.contains("let client: IOHIDEventSystemClient")
                && unifiedHIDSource.contains("withExtendedLifetime(client)")
                && unifiedHIDSource.contains("guard UserDefaults.standard.data(forKey: undoRecordsKey) != nil else { return }")
                && !unifiedInitBody.contains("didWakeNotification"),
            "UnifiedHIDRemapManager retains IOHIDEventSystemClient across all service calls, skips instantiation without undo records, and never registers didWakeNotification in init()"
        )

        let mouseRecoverySource = (try? String(
            contentsOfFile: "Sources/Vorssaint/Services/MouseAcceleration/MouseAccelerationRecovery.swift",
            encoding: .utf8
        )) ?? ""
        let mouseServiceSource = (try? String(
            contentsOfFile: "Sources/Vorssaint/Services/MouseAcceleration/MouseAccelerationService.swift",
            encoding: .utf8
        )) ?? ""
        suite.expect(
            mouseRecoverySource.contains("withExtendedLifetime(client)")
                && mouseServiceSource.contains("withExtendedLifetime(client)"),
            "MouseAccelerationRecovery and MouseAccelerationService keep IOHIDEventSystemClient alive across all IOHIDServiceClient property calls"
        )

        // MARK: - Launch at Login fallback cleanup alignment

        let launchAtLoginSource = (try? String(
            contentsOfFile: "Sources/Vorssaint/Services/LaunchAtLogin.swift",
            encoding: .utf8
        )) ?? ""
        let uninstallerSource = (try? String(
            contentsOfFile: "Sources/Vorssaint/Support/Uninstaller.swift",
            encoding: .utf8
        )) ?? ""
        let uninstallScriptSource = (try? String(
            contentsOfFile: "Tools/uninstall.sh",
            encoding: .utf8
        )) ?? ""
        suite.expect(
            selfUninstallSource.contains("LaunchAtLogin.unregisterAllForRemoval()")
                && uninstallerSource.contains("LaunchAtLogin.unregisterAllForRemoval()")
                && uninstallerSource.contains("loginClean")
                && launchAtLoginSource.contains("operationQueue.sync")
                && uninstallScriptSource.contains("Library/LaunchAgents/$BUNDLE.login.plist")
                && uninstallScriptSource.contains("login_agent_stuck"),
            "SelfUninstall, Uninstaller (--uninstall), LaunchAtLogin removal serialization, and Tools/uninstall.sh all remove and verify fallback LaunchAgent cleanup"
        )

        for language in AppLanguage.allCases {
            let strings = FeatureStrings.generalSettings(language)
            suite.expect(!strings.keepAliveTitle.isEmpty && !strings.keepAliveCaption.isEmpty && !strings.keepAliveCaption.contains("—"),
                         "\(language.rawValue) has clean localized keep-alive title and caption")
        }
    }
}
