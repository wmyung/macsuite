// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation

enum SudoersSupport {
    enum RuleFilesInspection: Equatable {
        case present
        case absent
        case indeterminate
    }

    /// Inspects candidate sudoers rule paths via `lstat` so a broken symlink counts
    /// as `.present`, `ENOENT`/`ENOTDIR` across every path proves `.absent`, and
    /// permission/traversal errors (`EACCES`, `EPERM`, etc.) yield `.indeterminate`.
    static func inspectRuleFiles(at paths: [String]) -> RuleFilesInspection {
        var allProvenAbsent = true
        for path in paths {
            var st = stat()
            if lstat(path, &st) == 0 {
                return .present
            }
            if errno != ENOENT && errno != ENOTDIR {
                allProvenAbsent = false
            }
        }
        return allProvenAbsent ? .absent : .indeterminate
    }

    /// True when a `pmset -g` report lists lid sleep as disabled.
    static func sleepDisabled(inPmsetOutput output: String) -> Bool {
        output.range(of: #"SleepDisabled\s+1"#, options: .regularExpression) != nil
    }

    /// The closed-lid NOPASSWD rule, granted by uid (`#uid` user spec). A
    /// username would have to be sanitized against sudoers *and* shell
    /// metacharacters — short names on SSO-enrolled Macs can be full email
    /// addresses (#915) — while a uid interpolates as bare digits, which
    /// neither interpreter can read as anything else.
    static func clamshellRule(uid: uid_t) -> String {
        "#\(uid) ALL=(root) NOPASSWD: /usr/bin/pmset disablesleep 1, /usr/bin/pmset disablesleep 0"
    }
}
