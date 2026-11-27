// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Compression
import Foundation

/// Pure-Swift, zero-disk in-memory ZIP archive reader & bounded raw-DEFLATE decoder.
/// Reused by both the Karabiner `.zip` backup importer and the `.hwpx` document converter.
/// Never extracts anything to disk (immune to zip-slip), rejects encrypted/ZIP64 entries,
/// and enforces strict streaming caps on entry count, output bytes, and compression ratio.
enum InMemoryZIPReader {
    enum ZIPError: Error, Equatable, LocalizedError {
        case invalidArchive
        case unsupportedZIP64
        case encryptedEntry(String)
        case unsupportedCompressionMethod(UInt16)
        case unsafeEntryPath(String)
        case entryLimitExceeded
        case sizeLimitExceeded
        case compressionRatioExceeded
        case decompressionFailed

        var errorDescription: String? {
            switch self {
            case .invalidArchive: return "Invalid or corrupted ZIP archive."
            case .unsupportedZIP64: return "ZIP64 archives are not supported."
            case .encryptedEntry(let name): return "Encrypted ZIP entry is not supported: \(name)"
            case .unsupportedCompressionMethod(let m): return "Unsupported ZIP compression method (\(m))."
            case .unsafeEntryPath(let name): return "Unsafe path in ZIP archive: \(name)"
            case .entryLimitExceeded: return "ZIP archive contains too many entries."
            case .sizeLimitExceeded: return "ZIP archive exceeds maximum allowed uncompressed size."
            case .compressionRatioExceeded: return "ZIP archive compression ratio exceeds safety limit."
            case .decompressionFailed: return "Failed to decompress ZIP entry."
            }
        }
    }

    struct EntryInfo: Equatable {
        let name: String
        let compressionMethod: UInt16
        let flags: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    struct Limits {
        let maxEntries: Int
        let maxEntryBytes: Int
        let maxTotalBytes: Int
        let maxCompressionRatio: Double

        static let `default` = Limits(
            maxEntries: 1024,
            maxEntryBytes: 25 * 1024 * 1024,
            maxTotalBytes: 50 * 1024 * 1024,
            maxCompressionRatio: 100.0
        )
    }

    /// Validates that an entry path inside a ZIP archive is clean and cannot traverse directories.
    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("\\"),
              !path.contains("\0"),
              !path.contains("\\") else {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for part in parts {
            if part == ".." { return false }
        }
        return true
    }

    /// Lists all entries from the ZIP Central Directory without inflating payload data.
    static func listEntries(in data: Data, limits: Limits = .default) throws -> [EntryInfo] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZIPError.invalidArchive }

        // Locate End of Central Directory record (0x06054b50) scanning backward up to 65,557 bytes.
        let minOffset = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var pos = bytes.count - 22
        while pos >= minOffset {
            if readUInt32LE(bytes, at: pos) == 0x0605_4b50 {
                let commentLen = Int(readUInt16LE(bytes, at: pos + 20))
                if pos + 22 + commentLen == bytes.count {
                    eocdOffset = pos
                    break
                }
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else { throw ZIPError.invalidArchive }

        let diskEntries = readUInt16LE(bytes, at: eocd + 8)
        let totalEntries = readUInt16LE(bytes, at: eocd + 10)
        let cdSize = readUInt32LE(bytes, at: eocd + 12)
        let cdOffset = readUInt32LE(bytes, at: eocd + 16)

        if diskEntries == 0xFFFF || totalEntries == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF {
            throw ZIPError.unsupportedZIP64
        }
        guard Int(totalEntries) <= limits.maxEntries else {
            throw ZIPError.entryLimitExceeded
        }

        let cdStart = Int(cdOffset)
        let cdEnd = cdStart + Int(cdSize)
        guard cdStart >= 0, cdEnd <= bytes.count, cdStart <= cdEnd else {
            throw ZIPError.invalidArchive
        }

        var entries: [EntryInfo] = []
        entries.reserveCapacity(Int(totalEntries))
        var cursor = cdStart
        for _ in 0..<Int(totalEntries) {
            guard cursor + 46 <= cdEnd,
                  readUInt32LE(bytes, at: cursor) == 0x0201_4b50 else {
                throw ZIPError.invalidArchive
            }
            let flags = readUInt16LE(bytes, at: cursor + 8)
            let method = readUInt16LE(bytes, at: cursor + 10)
            let compSize32 = readUInt32LE(bytes, at: cursor + 20)
            let uncompSize32 = readUInt32LE(bytes, at: cursor + 24)
            let nameLen = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16LE(bytes, at: cursor + 32))
            let localOffset32 = readUInt32LE(bytes, at: cursor + 42)

            if compSize32 == 0xFFFF_FFFF || uncompSize32 == 0xFFFF_FFFF || localOffset32 == 0xFFFF_FFFF {
                throw ZIPError.unsupportedZIP64
            }

            let nameStart = cursor + 46
            let nextCursor = nameStart + nameLen + extraLen + commentLen
            guard nextCursor <= cdEnd else { throw ZIPError.invalidArchive }

            let nameData = Data(bytes[nameStart..<(nameStart + nameLen)])
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .macOSRoman)
                ?? ""
            guard isSafeRelativePath(name) else {
                throw ZIPError.unsafeEntryPath(name)
            }
            if (flags & 0x0001) != 0 {
                throw ZIPError.encryptedEntry(name)
            }

            entries.append(EntryInfo(
                name: name,
                compressionMethod: method,
                flags: flags,
                compressedSize: Int(compSize32),
                uncompressedSize: Int(uncompSize32),
                localHeaderOffset: Int(localOffset32)
            ))
            cursor = nextCursor
        }
        return entries
    }

    /// Reads and inflates a single entry from `data` with streaming size & ratio enforcement.
    static func readEntry(_ entry: EntryInfo,
                          from data: Data,
                          limits: Limits = .default) throws -> Data {
        if (entry.flags & 0x0001) != 0 {
            throw ZIPError.encryptedEntry(entry.name)
        }
        guard entry.uncompressedSize <= limits.maxEntryBytes else {
            throw ZIPError.sizeLimitExceeded
        }

        let bytes = [UInt8](data)
        let lh = entry.localHeaderOffset
        guard lh >= 0, lh + 30 <= bytes.count,
              readUInt32LE(bytes, at: lh) == 0x0403_4b50 else {
            throw ZIPError.invalidArchive
        }
        let localNameLen = Int(readUInt16LE(bytes, at: lh + 26))
        let localExtraLen = Int(readUInt16LE(bytes, at: lh + 28))
        let payloadStart = lh + 30 + localNameLen + localExtraLen
        let payloadEnd = payloadStart + entry.compressedSize
        guard payloadStart >= 0, payloadEnd <= bytes.count, payloadStart <= payloadEnd else {
            throw ZIPError.invalidArchive
        }

        let payload = Data(bytes[payloadStart..<payloadEnd])
        switch entry.compressionMethod {
        case 0: // Stored
            guard payload.count <= limits.maxEntryBytes else {
                throw ZIPError.sizeLimitExceeded
            }
            return payload
        case 8: // Deflate (raw RFC 1951)
            return try inflateRawDeflate(
                payload,
                maxOutputBytes: limits.maxEntryBytes,
                maxCompressionRatio: limits.maxCompressionRatio
            )
        default:
            throw ZIPError.unsupportedCompressionMethod(entry.compressionMethod)
        }
    }

    /// Reads multiple matching entries while enforcing cumulative `maxTotalBytes`.
    static func readEntries(in data: Data,
                            limits: Limits = .default,
                            where predicate: (EntryInfo) -> Bool) throws -> [String: Data] {
        let all = try listEntries(in: data, limits: limits)
        var result: [String: Data] = [:]
        var totalDecoded = 0
        for entry in all where !entry.name.hasSuffix("/") && predicate(entry) {
            let remainingBudget = limits.maxTotalBytes - totalDecoded
            guard remainingBudget > 0 else { throw ZIPError.sizeLimitExceeded }
            let entryLimits = Limits(
                maxEntries: limits.maxEntries,
                maxEntryBytes: min(limits.maxEntryBytes, remainingBudget),
                maxTotalBytes: limits.maxTotalBytes,
                maxCompressionRatio: limits.maxCompressionRatio
            )
            let decoded = try readEntry(entry, from: data, limits: entryLimits)
            totalDecoded += decoded.count
            guard totalDecoded <= limits.maxTotalBytes else { throw ZIPError.sizeLimitExceeded }
            result[entry.name] = decoded
        }
        return result
    }

    /// Streaming bounded raw-DEFLATE (`COMPRESSION_ZLIB`) decompressor shared by ZIP and HWP v5.
    /// Does NOT trust any declared uncompressed size header; aborts immediately on byte/ratio cap.
    static func inflateRawDeflate(_ compressed: Data,
                                  maxOutputBytes: Int,
                                  maxCompressionRatio: Double = 100.0) throws -> Data {
        if compressed.isEmpty { return Data() }
        let dummyDst = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        let dummySrc = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer {
            dummyDst.deallocate()
            dummySrc.deallocate()
        }
        var stream = compression_stream(
            dst_ptr: dummyDst,
            dst_size: 0,
            src_ptr: UnsafePointer(dummySrc),
            src_size: 0,
            state: nil
        )
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZIPError.decompressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 16_384
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { outBuffer.deallocate() }

        var output = Data()
        let compressedCount = max(1, compressed.count)

        try compressed.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.src_ptr = base
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = outBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        throw ZIPError.sizeLimitExceeded
                    }
                    output.append(outBuffer, count: produced)
                    // Enforce compression ratio cap once output exceeds 64 KB to allow normal tiny files.
                    if output.count > 65_536 && Double(output.count) / Double(compressedCount) > maxCompressionRatio {
                        throw ZIPError.compressionRatioExceeded
                    }
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.src_size == 0 {
                        throw ZIPError.decompressionFailed
                    }
                    continue
                case COMPRESSION_STATUS_END:
                    return
                default:
                    throw ZIPError.decompressionFailed
                }
            }
        }
        return output
    }

    private static func readUInt16LE(_ b: [UInt8], at i: Int) -> UInt16 {
        UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }

    private static func readUInt32LE(_ b: [UInt8], at i: Int) -> UInt32 {
        UInt32(b[i])
            | (UInt32(b[i + 1]) << 8)
            | (UInt32(b[i + 2]) << 16)
            | (UInt32(b[i + 3]) << 24)
    }
}
