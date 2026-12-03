// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreFoundation
import Foundation

/// Archive creation formats supported by MacSuite Archive Manager.
enum ArchiveFormat: String, CaseIterable, Identifiable, Codable {
    case zip
    case sevenZ
    case tarGz
    case tarXz
    case tarZst
    case tarBz2
    case tar

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .zip: return "zip"
        case .sevenZ: return "7z"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tarZst: return "tar.zst"
        case .tarBz2: return "tar.bz2"
        case .tar: return "tar"
        }
    }

    var shortLabel: String {
        switch self {
        case .zip: return "ZIP"
        case .sevenZ: return "7Z"
        case .tarGz: return "TAR.GZ"
        case .tarXz: return "TAR.XZ"
        case .tarZst: return "TAR.ZST"
        case .tarBz2: return "TAR.BZ2"
        case .tar: return "TAR"
        }
    }

    var supportsPassword: Bool {
        self == .zip || self == .sevenZ
    }

    var supportsHeaderEncryption: Bool {
        self == .sevenZ
    }

    var supportsSplitVolumes: Bool {
        self == .zip || self == .sevenZ
    }

    var requiresSevenZip: Bool {
        self == .sevenZ
    }
}

enum ArchiveCompressionLevel: String, CaseIterable, Identifiable, Codable {
    case store
    case fast
    case normal
    case maximum

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .store: return korean ? "무압축 (빠름)" : "Store (Fastest)"
        case .fast: return korean ? "빠르게" : "Fast"
        case .normal: return korean ? "보통 (권장)" : "Normal"
        case .maximum: return korean ? "최대 압축" : "Maximum"
        }
    }

    var numericLevel: Int {
        switch self {
        case .store: return 0
        case .fast: return 1
        case .normal: return 6
        case .maximum: return 9
        }
    }
}

enum ArchiveSplitVolumeSize: String, CaseIterable, Identifiable, Codable {
    case none
    case mb10
    case mb25
    case mb100
    case mb700
    case gb4

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .none: return korean ? "분할 안 함" : "Single File"
        case .mb10: return "10 MB"
        case .mb25: return korean ? "25 MB (이메일)" : "25 MB (Email)"
        case .mb100: return "100 MB"
        case .mb700: return "700 MB"
        case .gb4: return "4 GB (FAT32)"
        }
    }

    /// Argument string understood by both `zip -s` and `7zz -v`.
    var cliSizeArgument: String? {
        switch self {
        case .none: return nil
        case .mb10: return "10m"
        case .mb25: return "25m"
        case .mb100: return "100m"
        case .mb700: return "700m"
        case .gb4: return "4095m"
        }
    }
}

enum ArchiveExtractMode: String, CaseIterable, Identifiable, Codable {
    case smartAuto
    case here
    case intoSubfolder

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .smartAuto: return korean ? "스마트 풀기 (자동 폴더)" : "Smart Extract (Auto Folder)"
        case .here: return korean ? "여기에 바로 풀기" : "Extract Here"
        case .intoSubfolder: return korean ? "새 폴더 만들어 풀기" : "Extract to Subfolder"
        }
    }
}

enum ArchiveFilenameEncoding: String, Equatable {
    case ascii
    case utf8
    case unicodeExtra
    case cp949
}

struct ArchiveEntry: Identifiable, Equatable {
    let id: String
    let path: String
    let uncompressedSize: UInt64
    let compressedSize: UInt64
    let isDirectory: Bool
    let isEncrypted: Bool
    let isSymlink: Bool
    let encoding: ArchiveFilenameEncoding

    var displayName: String {
        path.precomposedStringWithCanonicalMapping
    }
}

struct ArchiveInspectionResult: Equatable {
    let archivePath: String
    let entries: [ArchiveEntry]
    let isEncrypted: Bool
    let usesAES: Bool
    let needsCP949: Bool
    let isHeaderEncrypted: Bool
    let totalUncompressedSize: UInt64
    let totalCompressedSize: UInt64

    var archiveURL: URL { URL(fileURLWithPath: archivePath) }

    var formatLabel: String {
        let lower = URL(fileURLWithPath: archivePath).lastPathComponent.lowercased()
        for suffix in ArchiveExtensions.compoundSuffixes where lower.hasSuffix(suffix) {
            return String(suffix.dropFirst()).uppercased()
        }
        let ext = URL(fileURLWithPath: archivePath).pathExtension.uppercased()
        return ext.isEmpty ? "ARCHIVE" : ext
    }
}

enum ArchiveSmartExtractPlan: Equatable {
    case extractDirectly
    case extractIntoSubfolder(String)
}

struct ArchiveToolAvailability: Equatable {
    let bsdtarPath: String?
    let zipPath: String?
    let unzipPath: String?
    let sevenZipPath: String?
    let unarPath: String?
    let lsarPath: String?
    let zstdPath: String?
    let xzPath: String?

    var hasSevenZip: Bool { sevenZipPath != nil }
    var hasUnar: Bool { unarPath != nil }
    var hasZstd: Bool { zstdPath != nil }
    var hasXz: Bool { xzPath != nil }

    static func detect(isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> ArchiveToolAvailability {
        func first(_ candidates: [String]) -> String? {
            candidates.first(where: isExecutable)
        }
        return ArchiveToolAvailability(
            bsdtarPath: first(["/usr/bin/bsdtar", "/usr/bin/tar"]),
            zipPath: first(["/usr/bin/zip"]),
            unzipPath: first(["/usr/bin/unzip"]),
            sevenZipPath: first(["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz", "/opt/homebrew/bin/7z", "/usr/local/bin/7z"]),
            unarPath: first(["/opt/homebrew/bin/unar", "/usr/local/bin/unar"]),
            lsarPath: first(["/opt/homebrew/bin/lsar", "/usr/local/bin/lsar"]),
            zstdPath: first(["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"]),
            xzPath: first(["/opt/homebrew/bin/xz", "/usr/local/bin/xz", "/usr/bin/xz"])
        )
    }
}

enum ArchiveExtensions {
    static let compoundSuffixes: [String] = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lzma", ".tar.z",
        ".7z.001", ".zip.001", ".part1.rar",
    ]

    static let singleExtensions: Set<String> = [
        "zip", "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz", "tzst",
        "gz", "bz2", "xz", "zst", "cpio", "cab", "iso", "xar",
        "cbz", "cbr", "jar", "war", "apk", "epub", "alz", "egg", "lzh",
    ]

    static func isArchiveURL(_ url: URL) -> Bool {
        isArchivePath(url.path)
    }

    static func isArchivePath(_ path: String) -> Bool {
        let lower = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        for suffix in compoundSuffixes where lower.hasSuffix(suffix) {
            return true
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return singleExtensions.contains(ext)
    }

    static func archiveBaseName(for path: String) -> String {
        let filename = URL(fileURLWithPath: path).lastPathComponent
        let lower = filename.lowercased()
        for suffix in compoundSuffixes where lower.hasSuffix(suffix) {
            let trimmed = String(filename.dropLast(suffix.count))
            return trimmed.isEmpty ? "Archive" : trimmed
        }
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        return stem.isEmpty ? "Archive" : stem
    }

    static func isZipLike(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ext == "zip" || ext == "cbz" || ext == "jar" || ext == "war" || ext == "apk" || ext == "epub"
    }

    static func isSingleStreamCompressed(_ path: String) -> Bool {
        let lower = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        for suffix in compoundSuffixes where lower.hasSuffix(suffix) {
            return false
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ext == "gz" || ext == "bz2" || ext == "xz" || ext == "zst"
    }
}

enum ArchiveMacOSJunkFilter {
    static let excludedBasenames: Set<String> = [
        ".DS_Store",
        "__MACOSX",
        ".Spotlight-V100",
        ".Trashes",
        ".fseventsd",
        ".TemporaryItems",
    ]

    static let zipExcludePatterns: [String] = [
        "*.DS_Store",
        "*/.DS_Store",
        "__MACOSX/*",
        "*/__MACOSX/*",
        "._*",
        "*/._*",
        ".Spotlight-V100/*",
        ".Trashes/*",
        ".fseventsd/*",
    ]

    static let tarExcludePatterns: [String] = [
        ".DS_Store",
        "*/.DS_Store",
        "__MACOSX",
        "*/__MACOSX",
        "._*",
        "*/._*",
        ".Spotlight-V100",
        ".Trashes",
        ".fseventsd",
    ]

    static func isJunkEntry(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        for part in parts {
            if excludedBasenames.contains(part) || part.hasPrefix("._") {
                return true
            }
        }
        return false
    }
}

/// Pure extraction security & smart-folder policy (Zip-Slip, zip-bomb, collision-safe naming).
enum ArchiveSecurityPolicy {
    static let maxEntryCount = 50_000
    static let maxAbsoluteUncompressedBytes: UInt64 = 64 * 1024 * 1024 * 1024 // 64 GiB
    static let zipBombRatioThreshold: Double = 200.0
    static let zipBombMinBytesToCheck: UInt64 = 256 * 1024 * 1024 // 256 MiB

    enum SafetyViolation: Error, Equatable {
        case unsafeEntryPath(String)
        case tooManyEntries(Int)
        case zipBombSuspected(uncompressed: UInt64, compressed: UInt64)
        case insufficientDiskSpace(required: UInt64, available: UInt64)

        func message(korean: Bool) -> String {
            switch self {
            case .unsafeEntryPath(let path):
                return korean
                    ? "보안상 안전하지 않은 경로(Zip-Slip)가 포함되어 추출을 차단했습니다: \(path)"
                    : "Blocked unsafe archive path (Zip-Slip traversal): \(path)"
            case .tooManyEntries(let count):
                return korean
                    ? "항목 수(\(count)개)가 안전 한도(\(maxEntryCount)개)를 초과해 차단했습니다."
                    : "Archive entry count (\(count)) exceeds safety limit (\(maxEntryCount))."
            case .zipBombSuspected:
                return korean
                    ? "비정상적으로 높은 압축률(Zip Bomb 의심)이 감지되어 추출을 중단했습니다."
                    : "Abnormally high expansion ratio detected (suspected zip bomb)."
            case .insufficientDiskSpace(let required, let available):
                let reqStr = ByteCountFormatter.string(fromByteCount: Int64(min(required, UInt64(Int64.max))), countStyle: .file)
                let availStr = ByteCountFormatter.string(fromByteCount: Int64(min(available, UInt64(Int64.max))), countStyle: .file)
                return korean
                    ? "디스크 여유 공간이 부족합니다 (필요: \(reqStr), 여유: \(availStr))."
                    : "Not enough free disk space (required: \(reqStr), available: \(availStr))."
            }
        }
    }

    /// Rejects absolute paths, NUL bytes, backslash traversal, drive letters, and `..` components.
    static func isSafeEntryPath(_ rawPath: String) -> Bool {
        guard !rawPath.isEmpty else { return false }
        if rawPath.utf8.contains(0) { return false }
        if rawPath.hasPrefix("/") || rawPath.hasPrefix("\\") { return false }
        // Reject Windows drive prefix like "C:" or "C:\foo".
        if rawPath.count >= 2 {
            let chars = Array(rawPath)
            if chars[0].isLetter && chars[1] == ":" { return false }
        }
        let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        for comp in components {
            if comp == ".." { return false }
        }
        return true
    }

    static func validateEntries(
        _ entries: [ArchiveEntry],
        availableDiskBytes: UInt64? = nil
    ) -> Result<Void, SafetyViolation> {
        if entries.count > maxEntryCount {
            return .failure(.tooManyEntries(entries.count))
        }
        var totalUncompressed: UInt64 = 0
        var totalCompressed: UInt64 = 0
        for entry in entries {
            guard isSafeEntryPath(entry.path) else {
                return .failure(.unsafeEntryPath(entry.path))
            }
            let (uSum, uOverflow) = totalUncompressed.addingReportingOverflow(entry.uncompressedSize)
            if uOverflow || uSum > maxAbsoluteUncompressedBytes {
                return .failure(.zipBombSuspected(uncompressed: maxAbsoluteUncompressedBytes, compressed: totalCompressed))
            }
            totalUncompressed = uSum
            totalCompressed = totalCompressed &+ entry.compressedSize
        }
        if totalUncompressed >= zipBombMinBytesToCheck && totalCompressed > 0 {
            let ratio = Double(totalUncompressed) / Double(totalCompressed)
            if ratio > zipBombRatioThreshold {
                return .failure(.zipBombSuspected(uncompressed: totalUncompressed, compressed: totalCompressed))
            }
        }
        if let available = availableDiskBytes, totalUncompressed > 0 {
            let safeBudget = (available / 10) * 9
            if totalUncompressed > safeBudget {
                return .failure(.insufficientDiskSpace(required: totalUncompressed, available: available))
            }
        }
        return .success(())
    }

    /// Bandizip-style smart extraction decision:
    /// - If all meaningful entries share a single top-level directory or single file, extract directly.
    /// - If multiple top-level items exist (tarbomb), wrap inside a subfolder named after the archive.
    static func smartExtractPlan(entries: [ArchiveEntry], archiveBaseName: String) -> ArchiveSmartExtractPlan {
        var topLevelRoots = Set<String>()
        for entry in entries {
            if ArchiveMacOSJunkFilter.isJunkEntry(entry.path) { continue }
            let trimmed = entry.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !trimmed.isEmpty, trimmed != "." else { continue }
            let first = trimmed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? trimmed
            if first == "." { continue }
            topLevelRoots.insert(first)
            if topLevelRoots.count > 1 {
                return .extractIntoSubfolder(archiveBaseName.isEmpty ? "Archive" : archiveBaseName)
            }
        }
        if topLevelRoots.count == 1 {
            return .extractDirectly
        }
        return .extractIntoSubfolder(archiveBaseName.isEmpty ? "Archive" : archiveBaseName)
    }

    /// Generates a collision-free path using Finder-style `"name 2"`, `"name 3"` suffixes.
    static func uniqueDestinationURL(
        in directory: URL,
        preferredName: String,
        isDirectory: Bool,
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let sanitized = preferredName
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = sanitized.isEmpty ? "Archive" : sanitized
        let candidate = directory.appendingPathComponent(baseName, isDirectory: isDirectory)
        if !exists(candidate) {
            return candidate
        }
        let stem: String
        let extSuffix: String
        if isDirectory {
            stem = baseName
            extSuffix = ""
        } else {
            let lower = baseName.lowercased()
            if let compound = ArchiveExtensions.compoundSuffixes.first(where: { lower.hasSuffix($0) }) {
                stem = String(baseName.dropLast(compound.count))
                extSuffix = String(baseName.suffix(compound.count))
            } else {
                let u = URL(fileURLWithPath: baseName)
                let ext = u.pathExtension
                if !ext.isEmpty {
                    stem = u.deletingPathExtension().lastPathComponent
                    extSuffix = ".\(ext)"
                } else {
                    stem = baseName
                    extSuffix = ""
                }
            }
        }
        for idx in 2...9999 {
            let next = directory.appendingPathComponent("\(stem) \(idx)\(extSuffix)", isDirectory: isDirectory)
            if !exists(next) {
                return next
            }
        }
        return directory.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8))\(extSuffix)", isDirectory: isDirectory)
    }
}

/// Pure-Swift ZIP Central Directory inspector supporting UTF-8, Info-ZIP Unicode Path (`0x7075`),
/// Windows Korean CP949 (`kCFStringEncodingDOSKorean`) detection, encryption/AES flags, and Zip-Slip pre-scan.
enum ArchiveZIPInspector {
    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let cdSignature: UInt32 = 0x0201_4B50
    private static let unicodeExtraHeaderID: UInt16 = 0x7075
    private static let aesExtraHeaderID: UInt16 = 0x9901

    static func inspect(url: URL) -> ArchiveInspectionResult? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let fileSize = fh.seekToEndOfFile()
        guard fileSize >= 22 else { return nil }

        // EOCD can sit up to 65,557 bytes from EOF (22-byte header + 65,535-byte max comment).
        let tailLen = Int(min(fileSize, 65_557))
        fh.seek(toFileOffset: fileSize - UInt64(tailLen))
        let tail = fh.readData(ofLength: tailLen)
        guard let eocdOffsetInTail = findEOCD(in: tail) else { return nil }

        let totalEntries16 = readUInt16LE(tail, at: eocdOffsetInTail + 10)
        let cdSize32 = readUInt32LE(tail, at: eocdOffsetInTail + 12)
        let cdOffset32 = readUInt32LE(tail, at: eocdOffsetInTail + 16)

        // Delegate ZIP64 sentinels to CLI backend (`bsdtar`/`7zz`) so huge archives never misparse.
        if totalEntries16 == 0xFFFF || cdSize32 == 0xFFFF_FFFF || cdOffset32 == 0xFFFF_FFFF {
            return nil
        }
        guard UInt64(cdOffset32) + UInt64(cdSize32) <= fileSize,
              cdSize32 <= 64 * 1024 * 1024 else {
            return nil
        }

        fh.seek(toFileOffset: UInt64(cdOffset32))
        let cdData = fh.readData(ofLength: Int(cdSize32))
        return parseCentralDirectory(cdData, archivePath: url.path)
    }

    static func parseCentralDirectory(_ data: Data, archivePath: String) -> ArchiveInspectionResult? {
        var offset = 0
        var entries: [ArchiveEntry] = []
        var anyEncrypted = false
        var anyAES = false
        var anyCP949 = false
        var totalUncompressed: UInt64 = 0
        var totalCompressed: UInt64 = 0

        while offset + 46 <= data.count {
            guard readUInt32LE(data, at: offset) == cdSignature else { break }
            let versionMadeBy = readUInt16LE(data, at: offset + 4)
            let flags = readUInt16LE(data, at: offset + 8)
            let compressedSize = UInt64(readUInt32LE(data, at: offset + 20))
            let uncompressedSize = UInt64(readUInt32LE(data, at: offset + 24))
            let nameLen = Int(readUInt16LE(data, at: offset + 28))
            let extraLen = Int(readUInt16LE(data, at: offset + 30))
            let commentLen = Int(readUInt16LE(data, at: offset + 32))
            let externalAttrs = readUInt32LE(data, at: offset + 38)

            let nameStart = offset + 46
            let extraStart = nameStart + nameLen
            let nextOffset = extraStart + extraLen + commentLen
            guard nextOffset <= data.count else { return nil }

            let nameBytes = data[nameStart..<extraStart]
            let extraBytes = data[extraStart..<(extraStart + extraLen)]

            let isEncrypted = (flags & 0x0001) != 0
            if isEncrypted { anyEncrypted = true }
            if hasExtraHeader(extraBytes, id: aesExtraHeaderID) { anyAES = true }

            let (decodedName, encoding) = decodeFilename(nameBytes: nameBytes, flags: flags, extraBytes: extraBytes)
            if encoding == .cp949 { anyCP949 = true }

            let isUnixMade = (versionMadeBy >> 8) == 3
            let unixMode = (externalAttrs >> 16) & 0xF000
            let isSymlink = isUnixMade && unixMode == 0xA000
            let isDir = decodedName.hasSuffix("/") || (isUnixMade && unixMode == 0x4000)

            entries.append(ArchiveEntry(
                id: "\(entries.count):\(decodedName)",
                path: decodedName,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                isDirectory: isDir,
                isEncrypted: isEncrypted,
                isSymlink: isSymlink,
                encoding: encoding
            ))
            totalUncompressed = totalUncompressed &+ uncompressedSize
            totalCompressed = totalCompressed &+ compressedSize
            offset = nextOffset
            if entries.count > ArchiveSecurityPolicy.maxEntryCount + 1 { break }
        }

        return ArchiveInspectionResult(
            archivePath: archivePath,
            entries: entries,
            isEncrypted: anyEncrypted,
            usesAES: anyAES,
            needsCP949: anyCP949,
            isHeaderEncrypted: false,
            totalUncompressedSize: totalUncompressed,
            totalCompressedSize: totalCompressed
        )
    }

    /// Filename decoding order:
    /// 1) General-purpose UTF-8 bit 11 (`0x0800`)
    /// 2) Info-ZIP Unicode Path extra field (`0x7075`) with matching CRC32
    /// 3) Pure ASCII / strict UTF-8
    /// 4) Windows Korean CP949 (`kCFStringEncodingDOSKorean` = 0x0422)
    static func decodeFilename(
        nameBytes: Data,
        flags: UInt16,
        extraBytes: Data
    ) -> (String, ArchiveFilenameEncoding) {
        let isPureASCII = nameBytes.allSatisfy { $0 < 0x80 }
        if isPureASCII, let s = String(data: nameBytes, encoding: .utf8) {
            return (s, .ascii)
        }
        if (flags & 0x0800) != 0, let s = String(data: nameBytes, encoding: .utf8) {
            return (s, .utf8)
        }
        if let extraUTF8 = parseInfoZIPUnicodePath(extraBytes: extraBytes, originalNameBytes: nameBytes) {
            return (extraUTF8, .unicodeExtra)
        }
        if let strictUTF8 = String(data: nameBytes, encoding: .utf8) {
            return (strictUTF8, .utf8)
        }
        let cp949Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
        )
        if let korean = String(data: nameBytes, encoding: cp949Encoding) {
            return (korean, .cp949)
        }
        return (String(decoding: nameBytes, as: UTF8.self), .utf8)
    }

    private static func parseInfoZIPUnicodePath(extraBytes: Data, originalNameBytes: Data) -> String? {
        let bytes = Array(extraBytes)
        var i = 0
        while i + 4 <= bytes.count {
            let headerID = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            let dataSize = Int(UInt16(bytes[i + 2]) | (UInt16(bytes[i + 3]) << 8))
            let bodyStart = i + 4
            let bodyEnd = bodyStart + dataSize
            guard bodyEnd <= bytes.count else { break }
            if headerID == unicodeExtraHeaderID, dataSize >= 5 {
                let version = bytes[bodyStart]
                if version == 1 {
                    let expectedCRC = UInt32(bytes[bodyStart + 1])
                        | (UInt32(bytes[bodyStart + 2]) << 8)
                        | (UInt32(bytes[bodyStart + 3]) << 16)
                        | (UInt32(bytes[bodyStart + 4]) << 24)
                    if crc32(originalNameBytes) == expectedCRC {
                        let utf8Slice = Data(bytes[(bodyStart + 5)..<bodyEnd])
                        if let decoded = String(data: utf8Slice, encoding: .utf8) {
                            return decoded
                        }
                    }
                }
            }
            i = bodyEnd
        }
        return nil
    }

    private static func hasExtraHeader(_ extraBytes: Data, id targetID: UInt16) -> Bool {
        let bytes = Array(extraBytes)
        var i = 0
        while i + 4 <= bytes.count {
            let headerID = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            let dataSize = Int(UInt16(bytes[i + 2]) | (UInt16(bytes[i + 3]) << 8))
            let next = i + 4 + dataSize
            guard next <= bytes.count else { break }
            if headerID == targetID { return true }
            i = next
        }
        return false
    }

    private static func findEOCD(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        for offset in stride(from: data.count - 22, through: 0, by: -1) {
            if readUInt32LE(data, at: offset) == eocdSignature {
                let commentLen = Int(readUInt16LE(data, at: offset + 20))
                if offset + 22 + commentLen == data.count {
                    return offset
                }
            }
        }
        return nil
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let b0 = UInt16(data[data.startIndex + offset])
        let b1 = UInt16(data[data.startIndex + offset + 1])
        return b0 | (b1 << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.startIndex + offset])
        let b1 = UInt32(data[data.startIndex + offset + 1])
        let b2 = UInt32(data[data.startIndex + offset + 2])
        let b3 = UInt32(data[data.startIndex + offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// Pure parser for `7zz l -slt` technical listing output, preserving blank-line record boundaries.
enum ArchiveSevenZipSLTParser {
    static func parse(_ output: String, archivePath: String) -> ArchiveInspectionResult {
        var entries: [ArchiveEntry] = []
        var inEntries = false
        var curPath: String?
        var curSize: UInt64 = 0
        var curPacked: UInt64 = 0
        var curIsDir = false
        var curEncrypted = false
        var curIsSymlink = false
        var anyEncrypted = false
        var anyAES = false
        var totalUncompressed: UInt64 = 0
        var totalCompressed: UInt64 = 0

        func flushCurrent() {
            guard let p = curPath, !p.isEmpty else { return }
            entries.append(ArchiveEntry(
                id: "\(entries.count):\(p)",
                path: p,
                uncompressedSize: curSize,
                compressedSize: curPacked,
                isDirectory: curIsDir,
                isEncrypted: curEncrypted,
                isSymlink: curIsSymlink,
                encoding: .utf8
            ))
            totalUncompressed = totalUncompressed &+ curSize
            totalCompressed = totalCompressed &+ curPacked
            curPath = nil
            curSize = 0
            curPacked = 0
            curIsDir = false
            curEncrypted = false
            curIsSymlink = false
        }

        // Preserve empty lines (record separators in `7zz l -slt`)!
        for rawLine in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line == "----------" {
                inEntries = true
                continue
            }
            guard inEntries else { continue }
            if line.isEmpty {
                flushCurrent()
                continue
            }
            if line.hasPrefix("Path = ") {
                if curPath != nil {
                    flushCurrent()
                }
                curPath = String(line.dropFirst(7))
            } else if line.hasPrefix("Size = ") {
                curSize = UInt64(line.dropFirst(7)) ?? 0
            } else if line.hasPrefix("Packed Size = ") {
                curPacked = UInt64(line.dropFirst(14)) ?? 0
            } else if line.hasPrefix("Folder = ") {
                curIsDir = line.dropFirst(9) == "+"
            } else if line.hasPrefix("Encrypted = ") {
                curEncrypted = line.dropFirst(12) == "+"
                if curEncrypted { anyEncrypted = true }
            } else if line.hasPrefix("Method = ") {
                if line.localizedCaseInsensitiveContains("AES") { anyAES = true }
            } else if line.hasPrefix("Symbolic Link = ") {
                curIsSymlink = !line.dropFirst(16).isEmpty
            }
        }
        flushCurrent()

        return ArchiveInspectionResult(
            archivePath: archivePath,
            entries: entries,
            isEncrypted: anyEncrypted,
            usesAES: anyAES,
            needsCP949: false,
            isHeaderEncrypted: false,
            totalUncompressedSize: totalUncompressed,
            totalCompressedSize: totalCompressed
        )
    }
}
