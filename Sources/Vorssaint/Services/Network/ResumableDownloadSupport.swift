// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CryptoKit
import Foundation

struct ResumableDownloadChunk: Equatable, Hashable {
    let index: Int
    let start: UInt64
    let end: UInt64

    var length: UInt64 {
        end >= start ? (end - start + 1) : 0
    }
}

struct ResumableDownloadCheckpoint: Codable, Equatable {
    let sourceURL: String
    let downloadURL: String
    let fileName: String
    let totalBytes: UInt64
    let etag: String?
    let chunkSize: UInt64
    let chunkCount: Int
    var completedChunks: [Int]
    let createdAt: Date
    var updatedAt: Date

    var completedByteCount: UInt64 {
        guard totalBytes > 0, chunkSize > 0, chunkCount > 0 else { return 0 }
        var total: UInt64 = 0
        for idx in Set(completedChunks) where idx >= 0 && idx < chunkCount {
            let start = UInt64(idx) * chunkSize
            let end = min(totalBytes - 1, start + chunkSize - 1)
            if end >= start {
                total &+= (end - start + 1)
            }
        }
        return min(total, totalBytes)
    }

    var isComplete: Bool {
        chunkCount > 0 && Set(completedChunks.filter { $0 >= 0 && $0 < chunkCount }).count == chunkCount
    }
}

/// Pure, unit-testable planner, response validator, and filename sanitizer for
/// MacSuite's multi-connection segmented resumable large-file downloader.
enum ResumableDownloadSupport {
    static let minConcurrency = 1
    static let maxConcurrency = 8
    static let defaultConcurrency = 4
    static let maxRetriesPerChunk = 12
    static let partFileSuffix = ".macsuite-part"
    static let checkpointFileSuffix = ".macsuite-resume.json"

    static func clampConcurrency(_ raw: Int) -> Int {
        max(minConcurrency, min(maxConcurrency, raw))
    }

    /// Chooses chunk size balancing Cloudflare Quick Tunnel resilience and low checkpoint overhead.
    static func chunkSize(for totalBytes: UInt64) -> UInt64 {
        if totalBytes >= 4 * 1024 * 1024 * 1024 { return 16 * 1024 * 1024 }
        if totalBytes >= 64 * 1024 * 1024 { return 8 * 1024 * 1024 }
        if totalBytes >= 8 * 1024 * 1024 { return 4 * 1024 * 1024 }
        return max(1, totalBytes)
    }

    /// Divides `totalBytes` into contiguous, non-overlapping inclusive byte chunks.
    static func planChunks(totalBytes: UInt64, chunkSize: UInt64) -> [ResumableDownloadChunk] {
        guard totalBytes > 0, chunkSize > 0 else { return [] }
        var chunks: [ResumableDownloadChunk] = []
        var offset: UInt64 = 0
        var idx = 0
        while offset < totalBytes {
            let end = min(totalBytes - 1, offset &+ chunkSize &- 1)
            chunks.append(ResumableDownloadChunk(index: idx, start: offset, end: end))
            idx += 1
            if end == totalBytes - 1 { break }
            offset = end &+ 1
        }
        return chunks
    }

    /// Validates a user-pasted HTTP/HTTPS share or file URL and appends `dl=1` when pointing
    /// at a MacSuite share landing URL (`/macsuite-share/d/...` or `/d/...`) so raw binary bytes
    /// (with HTTP Range support) are requested directly.
    static func normalizedDownloadURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0 == "\0" || $0 == "\r" || $0 == "\n" }),
              var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        let path = comps.path
        let looksLikeMacSuiteShare = path.contains("/macsuite-share/d/")
            || path.hasPrefix("/d/")
            || host.lowercased().hasSuffix(".trycloudflare.com")
        if looksLikeMacSuiteShare {
            var items = comps.queryItems ?? []
            items.removeAll { $0.name == "meta" }
            if !items.contains(where: { $0.name == "dl" || $0.name == "download" }) {
                items.append(URLQueryItem(name: "dl", value: "1"))
            }
            comps.queryItems = items
        }
        return comps.url
    }

    /// Parses RFC 9110 `Content-Range: bytes <start>-<end>/<total>`.
    static func parseContentRange(_ header: String?) -> (start: UInt64, end: UInt64, total: UInt64)? {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("bytes ") else { return nil }
        let spec = String(raw.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        let slashParts = spec.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard slashParts.count == 2,
              let total = UInt64(slashParts[1]), total > 0 else { return nil }
        let rangeParts = slashParts[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard rangeParts.count == 2,
              let start = UInt64(rangeParts[0]),
              let end = UInt64(rangeParts[1]),
              start <= end, end < total else { return nil }
        return (start, end, total)
    }

    /// Strictly requires HTTP 206 Partial Content with an exact `Content-Range` match and exact byte length.
    /// Rejects silent HTTP 200 downgrades from intermediaries that would otherwise corrupt the target file.
    static func validatePartialChunkResponse(
        statusCode: Int,
        contentRangeHeader: String?,
        receivedByteCount: Int,
        expectedStart: UInt64,
        expectedEnd: UInt64,
        expectedTotal: UInt64
    ) -> Bool {
        guard statusCode == 206,
              let parsed = parseContentRange(contentRangeHeader),
              parsed.start == expectedStart,
              parsed.end == expectedEnd,
              parsed.total == expectedTotal else {
            return false
        }
        let expectedLen = expectedEnd - expectedStart + 1
        return UInt64(max(0, receivedByteCount)) == expectedLen
    }

    /// Deterministic, URL-scoped storage prefix so two distinct URLs that resolve to the same
    /// server filename never overwrite each other's partial file or checkpoint, while the same URL
    /// cleanly finds its partial state across pauses and app restarts.
    static func transferStorageKey(for downloadURL: URL) -> String {
        let digest = SHA256.hash(data: Data(downloadURL.absoluteString.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return ".macsuite-dl-\(hex)"
    }

    static func partFileURL(in directory: URL, for downloadURL: URL) -> URL {
        directory.appendingPathComponent(transferStorageKey(for: downloadURL) + partFileSuffix, isDirectory: false)
    }

    static func checkpointFileURL(in directory: URL, for downloadURL: URL) -> URL {
        directory.appendingPathComponent(transferStorageKey(for: downloadURL) + checkpointFileSuffix, isDirectory: false)
    }

    static func isStrongETag(_ etag: String?) -> Bool {
        guard let raw = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        return !raw.hasPrefix("W/") && !raw.hasPrefix("w/")
    }

    /// Checks whether an existing checkpoint and on-disk `.macsuite-part` file can safely resume
    /// against the current remote resource. Requires identical normalized URL, identical total byte
    /// length, exact on-disk part file size, and an identical strong `ETag` so bytes from mutated
    /// or different files are never mixed.
    static func canResume(checkpoint: ResumableDownloadCheckpoint,
                          downloadURL: URL,
                          remoteTotalBytes: UInt64,
                          remoteETag: String?,
                          existingPartFileSize: UInt64?) -> Bool {
        guard checkpoint.downloadURL == downloadURL.absoluteString,
              checkpoint.totalBytes == remoteTotalBytes,
              checkpoint.totalBytes > 0,
              checkpoint.chunkSize > 0,
              checkpoint.chunkCount > 0,
              existingPartFileSize == remoteTotalBytes,
              isStrongETag(checkpoint.etag),
              isStrongETag(remoteETag),
              checkpoint.etag == remoteETag else {
            return false
        }
        return true
    }

    /// Extracts and sanitizes a safe basename from `Content-Disposition` or fallback URL path.
    static func sanitizedFilename(contentDisposition: String?, url: URL) -> String {
        if let cd = contentDisposition {
            // Prefer RFC 5987 filename*=UTF-8''...
            if let range = cd.range(of: "filename*=", options: .caseInsensitive) {
                let tail = String(cd[range.upperBound...])
                    .split(separator: ";", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? ""
                if let sep = tail.range(of: "''") {
                    let encoded = String(tail[sep.upperBound...])
                    if let decoded = encoded.removingPercentEncoding, !decoded.isEmpty {
                        return sanitizeBasename(decoded)
                    }
                }
            }
            if let range = cd.range(of: "filename=", options: .caseInsensitive) {
                let raw = String(cd[range.upperBound...])
                    .split(separator: ";", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? ""
                if !raw.isEmpty {
                    return sanitizeBasename(raw)
                }
            }
        }
        let candidate = url.lastPathComponent
        if !candidate.isEmpty && candidate != "/" && candidate != "d" {
            return sanitizeBasename(candidate)
        }
        return "macsuite-download.bin"
    }

    static func sanitizeBasename(_ raw: String) -> String {
        var name = raw.precomposedStringWithCanonicalMapping
        name = name.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") {
            name.removeFirst()
        }
        if name.isEmpty || name == "." || name == ".." {
            return "macsuite-download.bin"
        }
        if name.count > 200 {
            let ext = (name as NSString).pathExtension
            if !ext.isEmpty && ext.count <= 16 {
                let stem = String((name as NSString).deletingPathExtension.prefix(180))
                return "\(stem).\(ext)"
            }
            return String(name.prefix(200))
        }
        return name
    }

    /// Bounded exponential backoff delay for transient chunk network / Cloudflare proxy errors.
    static func retryDelaySeconds(attempt: Int) -> TimeInterval {
        let clamped = max(1, min(12, attempt))
        return min(15.0, 0.75 * pow(1.6, Double(clamped - 1)))
    }
}
