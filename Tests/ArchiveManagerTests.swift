// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CSystemBridge
import Darwin
import Foundation

enum ArchiveManagerTests {
    static func run(_ suite: TestSuite) {
        // 1. Archive extension & stripped base name detection
        suite.expect(ArchiveExtensions.isArchiveURL(URL(fileURLWithPath: "/tmp/docs.zip")), "detects .zip")
        suite.expect(ArchiveExtensions.isArchiveURL(URL(fileURLWithPath: "/tmp/backup.tar.gz")), "detects .tar.gz")
        suite.expect(ArchiveExtensions.isArchiveURL(URL(fileURLWithPath: "/tmp/data.tar.zst")), "detects .tar.zst")
        suite.expect(ArchiveExtensions.isArchiveURL(URL(fileURLWithPath: "/tmp/split.7z.001")), "detects .7z.001")
        suite.expect(ArchiveExtensions.isArchiveURL(URL(fileURLWithPath: "/tmp/movie.part01.rar")), "detects .part01.rar")
        suite.expect(!ArchiveExtensions.isArchiveURL(URL(fileURLWithPath: "/tmp/photo.png")), "rejects non-archive .png")

        suite.expect(ArchiveExtensions.archiveBaseName(for: "/tmp/report.tar.gz") == "report",
                     "strips compound .tar.gz extension")
        suite.expect(ArchiveExtensions.archiveBaseName(for: "/tmp/photos.7z.001") == "photos",
                     "strips compound .7z.001 extension")
        suite.expect(ArchiveExtensions.archiveBaseName(for: "/tmp/한글문서.zip") == "한글문서",
                     "preserves Korean stem on .zip")

        // 2. macOS metadata junk filter
        suite.expect(ArchiveMacOSJunkFilter.isJunkEntry(".DS_Store"), "filters root .DS_Store")
        suite.expect(ArchiveMacOSJunkFilter.isJunkEntry("folder/.DS_Store"), "filters nested .DS_Store")
        suite.expect(ArchiveMacOSJunkFilter.isJunkEntry("__MACOSX/folder/._file.txt"), "filters __MACOSX subtree")
        suite.expect(ArchiveMacOSJunkFilter.isJunkEntry("docs/._report.pdf"), "filters AppleDouble ._* files")
        suite.expect(!ArchiveMacOSJunkFilter.isJunkEntry("docs/보고서.pdf"), "keeps real Korean files")

        // 3. Zip-Slip / path traversal defense
        suite.expect(ArchiveSecurityPolicy.isSafeEntryPath("folder/file.txt"),
                     "accepts clean relative path")
        suite.expect(ArchiveSecurityPolicy.isSafeEntryPath("docs/한글.hwp"),
                     "accepts Korean relative path")
        suite.expect(!ArchiveSecurityPolicy.isSafeEntryPath("../evil.sh"),
                     "rejects leading ../ traversal")
        suite.expect(!ArchiveSecurityPolicy.isSafeEntryPath("a/../../etc/passwd"),
                     "rejects nested .. traversal")
        suite.expect(!ArchiveSecurityPolicy.isSafeEntryPath("/etc/passwd"),
                     "rejects absolute path")
        suite.expect(!ArchiveSecurityPolicy.isSafeEntryPath("good\0evil.txt"),
                     "rejects NUL byte in entry path")

        // 4. Zip-bomb & count cap validation
        func makeEntry(_ path: String, comp: UInt64 = 100, uncomp: UInt64 = 500) -> ArchiveEntry {
            ArchiveEntry(id: path, path: path, uncompressedSize: uncomp, compressedSize: comp,
                         isDirectory: path.hasSuffix("/"), isEncrypted: false, isSymlink: false, encoding: .utf8)
        }
        func isSuccess(_ r: Result<Void, ArchiveSecurityPolicy.SafetyViolation>) -> Bool {
            if case .success = r { return true }
            return false
        }
        suite.expect(isSuccess(ArchiveSecurityPolicy.validateEntries([makeEntry("a.txt", comp: 1000, uncomp: 5000)], availableDiskBytes: nil)),
                     "normal archive passes limits")
        suite.expect(!isSuccess(ArchiveSecurityPolicy.validateEntries([makeEntry("../evil.sh")], availableDiskBytes: nil)),
                     "Zip-Slip entry rejected")
        suite.expect(!isSuccess(ArchiveSecurityPolicy.validateEntries([makeEntry("bomb.bin", comp: 1_000_000, uncomp: 400_000_000)], availableDiskBytes: nil)),
                     "400x zip-bomb ratio above 256 MiB rejected")
        suite.expect(!isSuccess(ArchiveSecurityPolicy.validateEntries([makeEntry("big.bin", comp: 10_000_000, uncomp: 20_000_000)], availableDiskBytes: 15_000_000)),
                     "insufficient disk space budget rejected")

        // 5. Bandizip-style Smart Extract planning
        suite.expect(
            ArchiveSecurityPolicy.smartExtractPlan(
                entries: [makeEntry("Project/a.txt"), makeEntry("Project/sub/b.txt"), makeEntry("__MACOSX/._Project")],
                archiveBaseName: "Project"
            ) == .extractDirectly,
            "single top-level folder (ignoring __MACOSX) extracts directly without nesting"
        )
        suite.expect(
            ArchiveSecurityPolicy.smartExtractPlan(
                entries: [makeEntry("readme.txt")],
                archiveBaseName: "readme"
            ) == .extractDirectly,
            "single top-level file extracts directly"
        )
        suite.expect(
            ArchiveSecurityPolicy.smartExtractPlan(
                entries: [makeEntry("a.txt"), makeEntry("b.txt"), makeEntry("c.txt")],
                archiveBaseName: "bundle"
            ) == .extractIntoSubfolder("bundle"),
            "multiple loose top-level files extract into a named subfolder"
        )

        // 6. Collision-safe unique destination naming
        let existing: Set<String> = ["/tmp/archive.zip", "/tmp/archive 2.zip"]
        let nextDest = ArchiveSecurityPolicy.uniqueDestinationURL(
            in: URL(fileURLWithPath: "/tmp", isDirectory: true),
            preferredName: "archive.zip",
            isDirectory: false,
            exists: { existing.contains($0.path) }
        )
        suite.expect(nextDest.lastPathComponent == "archive 3.zip",
                     "uniqueDestinationURL increments Finder-style suffix cleanly on collision")

        // 7. Pure-Swift ZIP Central Directory inspector: UTF-8, CP949 Korean, Info-ZIP 0x7075, Encrypted AES
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-archive-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cp949CF = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
        )
        let koreanCP949Bytes = "보고서.txt".data(using: String.Encoding(rawValue: cp949CF)) ?? Data()
        let syntheticZIP = buildSyntheticZIP(entries: [
            // CP949 Korean entry (flag bit 11 clear)
            SyntheticZIPEntry(nameBytes: koreanCP949Bytes, flags: 0x0000, extra: Data(), uncompressedSize: 42),
            // UTF-8 entry (flag bit 11 set) + encrypted bit 0 + AES extra 0x9901
            SyntheticZIPEntry(nameBytes: Data("secret/문서.pdf".utf8), flags: 0x0801, extra: Data([0x01, 0x99, 0x07, 0x00, 0x02, 0x00, 0x41, 0x45, 0x03, 0x08, 0x00]), uncompressedSize: 1024),
        ])
        let syntheticURL = tmpDir.appendingPathComponent("korean-mixed.zip")
        try? syntheticZIP.write(to: syntheticURL)

        if let info = ArchiveZIPInspector.inspect(url: syntheticURL) {
            suite.expect(info.entries.count == 2, "pure-Swift ZIP inspector parses both entries")
            suite.expect(info.needsCP949, "detects Windows Korean CP949 filename")
            suite.expect(info.entries[0].path == "보고서.txt", "decodes CP949 Korean filename accurately")
            suite.expect(info.entries[1].path == "secret/문서.pdf" && info.entries[1].isEncrypted && info.isEncrypted,
                         "decodes UTF-8 entry and detects encryption flag")
            suite.expect(info.usesAES, "detects AES-256 0x9901 extra field")
        } else {
            suite.expect(false, "pure-Swift ZIP inspector failed to parse synthetic ZIP")
        }

        // 8. CSystemBridge macsuite_wipe_memory zeroes sensitive buffers
        var secretBuf: [UInt8] = Array("TopSecretPass123!".utf8)
        secretBuf.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                macsuite_wipe_memory(base, raw.count)
            }
        }
        suite.expect(secretBuf.allSatisfy { $0 == 0 }, "macsuite_wipe_memory securely zeroes all bytes")

        // 9. End-to-end PTY password-protected ZIP round-trip via macsuite_pty_run_with_password
        //    (verifies zero passwords in argv/env, wrong-password rejection, and exact extraction)
        let tools = ArchiveToolAvailability.detect()
        if let zipBin = tools.zipPath, let unzipBin = tools.unzipPath {
            let payloadFile = tmpDir.appendingPathComponent("hello.txt")
            let expectedText = "MacSuite v1.7.0 PTY Encrypted Archive Test — 한글 테스트!"
            try? expectedText.write(to: payloadFile, atomically: true, encoding: .utf8)

            let encZip = tmpDir.appendingPathComponent("encrypted.zip")
            let testPass = "M@cSuite#2026!"

            let zipRes = runPTYHelper(
                executable: zipBin,
                args: ["-q", "-e", encZip.path, "hello.txt"],
                workingDir: tmpDir.path,
                password: testPass,
                maxPrompts: 2
            )
            suite.expect(zipRes.exit_code == 0 && FileManager.default.fileExists(atPath: encZip.path),
                         "PTY /usr/bin/zip -e creates encrypted ZIP without password in argv")

            if let encInfo = ArchiveZIPInspector.inspect(url: encZip) {
                suite.expect(encInfo.isEncrypted && encInfo.entries.first?.path == "hello.txt",
                             "created encrypted ZIP is confirmed encrypted by ZIP inspector")
            }

            let wrongDir = tmpDir.appendingPathComponent("out-wrong", isDirectory: true)
            try? FileManager.default.createDirectory(at: wrongDir, withIntermediateDirectories: true)
            let wrongRes = runPTYHelper(
                executable: unzipBin,
                args: ["-o", encZip.path, "-d", wrongDir.path],
                workingDir: nil,
                password: "WrongPassword999",
                maxPrompts: 1
            )
            suite.expect(wrongRes.exit_code != 0 || wrongRes.wrong_password_detected,
                         "PTY /usr/bin/unzip rejects wrong password cleanly")

            let okDir = tmpDir.appendingPathComponent("out-ok", isDirectory: true)
            try? FileManager.default.createDirectory(at: okDir, withIntermediateDirectories: true)
            let okRes = runPTYHelper(
                executable: unzipBin,
                args: ["-o", encZip.path, "-d", okDir.path],
                workingDir: nil,
                password: testPass,
                maxPrompts: 1
            )
            let extractedText = try? String(contentsOf: okDir.appendingPathComponent("hello.txt"), encoding: .utf8)
            suite.expect(okRes.exit_code == 0 && extractedText == expectedText,
                         "PTY /usr/bin/unzip extracts exact original bytes with correct password")
        }

        // 10. Multi-entry 7-Zip `-slt` technical listing parser (preserves blank-line separators)
        let sampleSLT = """
        Listing archive: /tmp/multi.7z
        ----------
        Path = ../evil.sh
        Size = 100
        Packed Size = 50
        Folder = -
        Encrypted = +
        Method = LZMA2:12 7zAES:19

        Path = safe/doc.txt
        Size = 200
        Packed Size = 80
        Folder = -
        Encrypted = +
        Method = LZMA2:12 7zAES:19

        Path = safe/sub
        Size = 0
        Packed Size = 0
        Folder = +
        Encrypted = -
        """
        let parsedSLT = ArchiveSevenZipSLTParser.parse(sampleSLT, archivePath: "/tmp/multi.7z")
        suite.expect(parsedSLT.entries.count == 3
                        && parsedSLT.entries[0].path == "../evil.sh"
                        && parsedSLT.entries[1].path == "safe/doc.txt"
                        && parsedSLT.entries[2].isDirectory
                        && parsedSLT.totalUncompressedSize == 300
                        && parsedSLT.isEncrypted
                        && parsedSLT.usesAES,
                     "7-Zip -slt parser preserves every entry separated by blank lines so early unsafe entries are never missed")
        suite.expect(!isSuccess(ArchiveSecurityPolicy.validateEntries(parsedSLT.entries, availableDiskBytes: nil)),
                     "unsafe first entry from multi-entry 7-Zip -slt listing is caught by pre-flight security check")
    }

    // MARK: - Synthetic ZIP Builder & PTY Helper

    private struct SyntheticZIPEntry {
        let nameBytes: Data
        let flags: UInt16
        let extra: Data
        let uncompressedSize: UInt32
    }

    private static func buildSyntheticZIP(entries: [SyntheticZIPEntry]) -> Data {
        var out = Data()
        var cd = Data()
        var localOffsets: [UInt32] = []

        func appendU16(_ d: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }

        // Local file headers (minimal empty payload)
        for e in entries {
            localOffsets.append(UInt32(out.count))
            appendU32(&out, 0x0403_4B50)
            appendU16(&out, 20)
            appendU16(&out, e.flags)
            appendU16(&out, 0)
            appendU16(&out, 0)
            appendU16(&out, 0)
            appendU32(&out, 0)
            appendU32(&out, 0)
            appendU32(&out, e.uncompressedSize)
            appendU16(&out, UInt16(e.nameBytes.count))
            appendU16(&out, UInt16(e.extra.count))
            out.append(e.nameBytes)
            out.append(e.extra)
        }

        let cdOffset = UInt32(out.count)
        for (idx, e) in entries.enumerated() {
            appendU32(&cd, 0x0201_4B50)
            appendU16(&cd, 20)
            appendU16(&cd, 20)
            appendU16(&cd, e.flags)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU32(&cd, 0)
            appendU32(&cd, 0)
            appendU32(&cd, e.uncompressedSize)
            appendU16(&cd, UInt16(e.nameBytes.count))
            appendU16(&cd, UInt16(e.extra.count))
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU32(&cd, 0)
            appendU32(&cd, localOffsets[idx])
            cd.append(e.nameBytes)
            cd.append(e.extra)
        }
        out.append(cd)

        // End of Central Directory (EOCD)
        appendU32(&out, 0x0605_4B50)
        appendU16(&out, 0)
        appendU16(&out, 0)
        appendU16(&out, UInt16(entries.count))
        appendU16(&out, UInt16(entries.count))
        appendU32(&out, UInt32(cd.count))
        appendU32(&out, cdOffset)
        appendU16(&out, 0)
        return out
    }

    private static func runPTYHelper(
        executable: String,
        args: [String],
        workingDir: String?,
        password: String,
        maxPrompts: Int32
    ) -> MacSuitePTYRunResult {
        var cArgs: [UnsafeMutablePointer<CChar>?] = ([executable] + args).map { strdup($0) }
        cArgs.append(nil)
        defer {
            for p in cArgs where p != nil { free(p) }
        }
        var pwdBytes = Array(password.utf8)
        defer {
            pwdBytes.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { macsuite_wipe_memory(base, raw.count) }
            }
        }
        var outBuf = [CChar](repeating: 0, count: 16_384)
        return executable.withCString { cExec in
            let invoke: (UnsafePointer<CChar>?) -> MacSuitePTYRunResult = { cDir in
                pwdBytes.withUnsafeBufferPointer { pwdPtr in
                    outBuf.withUnsafeMutableBufferPointer { outPtr in
                        macsuite_pty_run_with_password(
                            cExec,
                            &cArgs,
                            cDir,
                            pwdPtr.baseAddress,
                            pwdPtr.count,
                            maxPrompts,
                            15_000,
                            nil,
                            outPtr.baseAddress,
                            Int32(outPtr.count)
                        )
                    }
                }
            }
            if let workingDir {
                return workingDir.withCString { invoke($0) }
            }
            return invoke(nil)
        }
    }
}
