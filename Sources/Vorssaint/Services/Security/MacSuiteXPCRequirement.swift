// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CryptoKit
import Foundation
import Security

/// Builds an XPC peer code-signing requirement strictly from the current process's
/// own verified signature (never from client-supplied input).
///
/// - Developer ID builds enforce `anchor apple generic` + matching Team ID + peer identifier.
/// - Local self-signed builds enforce matching leaf certificate SHA-1 + peer identifier.
/// - Ad-hoc or unsigned binaries fail closed.
enum MacSuiteXPCRequirement {
    private static let failClosedHash = "0000000000000000000000000000000000000000"

    static func requirement(forIdentifier targetIdentifier: String) -> String {
        guard isSafeToken(targetIdentifier) else {
            return "identifier \"invalid\" and certificate leaf = H\"\(failClosedHash)\""
        }

        var dynamicCode: SecCode?
        guard SecCodeCopySelf([], &dynamicCode) == errSecSuccess,
              let selfCode = dynamicCode else {
            return failClosed(identifier: targetIdentifier)
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess,
              let selfStaticCode = staticCode else {
            return failClosed(identifier: targetIdentifier)
        }

        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(
            selfStaticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &signingInfo
        ) == errSecSuccess,
              let info = signingInfo as? [String: Any] else {
            return failClosed(identifier: targetIdentifier)
        }

        if let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String,
           isSafeToken(teamID),
           hasAppleGenericAnchor(selfStaticCode) {
            return "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\" and identifier \"\(targetIdentifier)\""
        }

        if let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let leaf = certificates.first {
            let data = SecCertificateCopyData(leaf) as Data
            let digest = Insecure.SHA1.hash(data: data)
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            return "identifier \"\(targetIdentifier)\" and certificate leaf = H\"\(hex)\""
        }

        return failClosed(identifier: targetIdentifier)
    }

    /// Returns a requirement matching the current app's certificate anchor/leaf for
    /// self-update verification (without requiring a specific target identifier).
    static func currentSignerClause() -> String? {
        var dynamicCode: SecCode?
        guard SecCodeCopySelf([], &dynamicCode) == errSecSuccess,
              let selfCode = dynamicCode else { return nil }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess,
              let selfStaticCode = staticCode else { return nil }

        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(
            selfStaticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &signingInfo
        ) == errSecSuccess,
              let info = signingInfo as? [String: Any] else { return nil }

        if let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String,
           isSafeToken(teamID),
           hasAppleGenericAnchor(selfStaticCode) {
            return "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
        }

        if let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let leaf = certificates.first {
            let data = SecCertificateCopyData(leaf) as Data
            let digest = Insecure.SHA1.hash(data: data)
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            return "certificate leaf = H\"\(hex)\""
        }

        return nil
    }

    private static func hasAppleGenericAnchor(_ staticCode: SecStaticCode) -> Bool {
        var req: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &req) == errSecSuccess,
              let appleReq = req else {
            return false
        }
        return SecStaticCodeCheckValidity(staticCode, [], appleReq) == errSecSuccess
    }

    private static func failClosed(identifier: String) -> String {
        "identifier \"\(identifier)\" and certificate leaf = H\"\(failClosedHash)\""
    }

    private static func isSafeToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        return token.unicodeScalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "." || scalar == "-" || scalar == "_"
        }
    }
}
