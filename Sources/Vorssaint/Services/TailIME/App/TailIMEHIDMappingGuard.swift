// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Darwin
import Foundation

/// Crash-, kill-, and app-deletion-safe HID recovery guard for TailIME's optional
/// physical keyboard remapper (`IOHIDServiceClient` `UserKeyMapping`).
///
/// Uses a kernel-managed pipe owned by MacSuite:
/// - On normal stop/quit, `HIDRemapper.restoreAll()` restores per-device via IOKit
///   first and writes `"clean\n"` before closing the pipe so the guard exits quietly.
/// - On crash, `kill -9`, Force Quit, or unexpected termination, the kernel closes
///   the pipe with EOF (`status != "clean"`). If the app binary still exists, the
///   guard `exec`s `MacSuite --tailime-hid-cleanup`, which restores ONLY MacSuite's
///   recorded undo entries via IOKit (never falling through to global overwrites).
/// - ONLY if the app bundle was physically deleted from disk while running
///   (`! [ -x "$1" ]`), the guard surgically removes ONLY the exact `(src, dst)`
///   pair MacSuite applied (preserving all unrelated user key remappings).
enum TailIMEHIDMappingGuard {
    static let cleanupArgument = "--tailime-hid-cleanup"
    private static let commandTimeout: TimeInterval = 5

    /// Inline JXA helper invoked ONLY when the app binary itself has been deleted
    /// from disk. Parses `hidutil property --matching keyboard --get UserKeyMapping`,
    /// verifies all keyboard tables match, strips ONLY the exact `(src, dst)` pair
    /// (restoring `orig` if provided), and writes back via `/usr/bin/hidutil`.
    static let surgicalDeletedBinaryJXA = """
    function run(argv) {
        var src = Number(argv[0]);
        var dst = Number(argv[1]);
        var orig = argv.length > 2 && argv[2] !== "" ? Number(argv[2]) : null;
        if (!isFinite(src) || !isFinite(dst)) return;
        var app = Application.currentApplication();
        app.includeStandardAdditions = true;
        var raw = app.doShellScript("/usr/bin/hidutil property --matching keyboard --get UserKeyMapping");
        var blocks = raw.split(/Services:/);
        var mappingRe = /HIDKeyboardModifierMappingDst\\s*=\\s*(\\d+);[\\s\\S]*?HIDKeyboardModifierMappingSrc\\s*=\\s*(\\d+);|HIDKeyboardModifierMappingSrc\\s*=\\s*(\\d+);[\\s\\S]*?HIDKeyboardModifierMappingDst\\s*=\\s*(\\d+);/g;
        var canonical = null;
        var tables = [];
        var matches = raw.match(/UserKeyMapping:\\s*\\([\\s\\S]*?\\)/g) || [];
        for (var i = 0; i < matches.length; i++) {
            var pairs = [];
            var m;
            mappingRe.lastIndex = 0;
            while ((m = mappingRe.exec(matches[i])) !== null) {
                var pSrc = m[2] !== undefined ? Number(m[2]) : Number(m[3]);
                var pDst = m[1] !== undefined ? Number(m[1]) : Number(m[4]);
                pairs.push({HIDKeyboardModifierMappingSrc: pSrc, HIDKeyboardModifierMappingDst: pDst});
            }
            var filtered = pairs.filter(function(p) {
                return !(p.HIDKeyboardModifierMappingSrc === src && p.HIDKeyboardModifierMappingDst === dst);
            });
            var matched = (filtered.length !== pairs.length);
            if (matched && orig !== null && isFinite(orig)) {
                filtered.push({HIDKeyboardModifierMappingSrc: src, HIDKeyboardModifierMappingDst: orig});
            }
            var key = JSON.stringify(filtered);
            if (canonical === null) canonical = key;
            else if (canonical !== key) return; // Never overwrite inconsistent per-keyboard tables.
            tables.push({hadMatch: matched, filtered: filtered});
        }
        var anyMatched = tables.some(function(t) { return t.hadMatch; });
        if (!anyMatched || tables.length === 0) return;
        var payload = JSON.stringify({UserKeyMapping: tables[0].filtered});
        var task = $.NSTask.alloc.init;
        task.executableURL = $.NSURL.fileURLWithPath("/usr/bin/hidutil");
        task.arguments = ["property", "--matching", "keyboard", "--set", payload];
        task.launchAndReturnError(null);
        task.waitUntilExit;
    }
    """

    final class Handle {
        let sourceUsage: UInt64
        let targetUsage: UInt64

        private let process: Process
        private let input: FileHandle
        private let finished: DispatchSemaphore
        private var stopped = false

        fileprivate init?(sourceUsage: UInt64, targetUsage: UInt64, originalDst: UInt64?) {
            guard let executable = Bundle.main.executableURL?.path else { return nil }
            let script = """
            IFS= read -r status
            if [ "$status" = "clean" ]; then exit 0; fi
            if [ -x "$1" ]; then
                exec "$1" "$2"
            fi
            exec /usr/bin/osascript -l JavaScript -e "$3" "$4" "$5" "$6"
            """

            let process = Process()
            let inputPipe = Pipe()
            _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            let finished = DispatchSemaphore(value: 0)
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [
                "-c",
                script,
                "sh",
                executable,
                cleanupArgument,
                TailIMEHIDMappingGuard.surgicalDeletedBinaryJXA,
                String(sourceUsage),
                String(targetUsage),
                originalDst.map(String.init) ?? "",
            ]
            process.standardInput = inputPipe
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in finished.signal() }

            do {
                try process.run()
            } catch {
                try? inputPipe.fileHandleForWriting.close()
                return nil
            }

            self.sourceUsage = sourceUsage
            self.targetUsage = targetUsage
            self.process = process
            self.input = inputPipe.fileHandleForWriting
            self.finished = finished
        }

        deinit {
            if !stopped {
                stop(alreadyRestored: false)
            }
        }

        /// Stops the guard. Pass `alreadyRestored: true` only when `HIDRemapper`
        /// has already restored every keyboard mapping in-process; pass `false`
        /// to trigger the guard's bounded recovery pass.
        @discardableResult
        func stop(alreadyRestored: Bool) -> Bool {
            guard !stopped else { return true }
            stopped = true
            if alreadyRestored {
                try? input.write(contentsOf: Data("clean\n".utf8))
            }
            try? input.close()
            let timeout = alreadyRestored ? 1.5 : (TailIMEHIDMappingGuard.commandTimeout + 1)
            var didFinish = finished.wait(timeout: .now() + timeout) == .success
            if !didFinish {
                process.terminate()
                didFinish = finished.wait(timeout: .now() + 0.5) == .success
            }
            if !didFinish {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 0.5)
            }
            return didFinish && process.terminationStatus == EXIT_SUCCESS
        }
    }

    static func start(sourceUsage: UInt64, targetUsage: UInt64, originalDst: UInt64?) -> Handle? {
        Handle(sourceUsage: sourceUsage, targetUsage: targetUsage, originalDst: originalDst)
    }

    /// Runs before `NSApplication` is created when the waiting guard observes
    /// that its parent exited unexpectedly. Strictly restores ONLY MacSuite's
    /// recorded undo entries via IOKit.
    static func runIfRequestedAndExit() {
        guard CommandLine.arguments.contains(cleanupArgument) else { return }
        let remapper = HIDRemapper()
        let ok = remapper.restoreAll(includeOrphanedTailIMEFallback: false)
        exit(ok ? EXIT_SUCCESS : EXIT_FAILURE)
    }
}
