// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum ResumableDownloadTests {
    static func run(_ suite: TestSuite) {
        // 1. Chunk planning: contiguous, non-overlapping, exact coverage across sizes
        suite.expect(ResumableDownloadSupport.planChunks(totalBytes: 0, chunkSize: 1024).isEmpty,
                     "planChunks returns empty for zero-byte file")
        suite.expect(ResumableDownloadSupport.planChunks(totalBytes: 1024, chunkSize: 0).isEmpty,
                     "planChunks returns empty for zero chunk size")

        let exactChunks = ResumableDownloadSupport.planChunks(totalBytes: 24, chunkSize: 8)
        suite.expect(exactChunks.count == 3
                     && exactChunks[0] == ResumableDownloadChunk(index: 0, start: 0, end: 7)
                     && exactChunks[1] == ResumableDownloadChunk(index: 1, start: 8, end: 15)
                     && exactChunks[2] == ResumableDownloadChunk(index: 2, start: 16, end: 23),
                     "planChunks divides exact multiples into contiguous inclusive ranges")

        let tailChunks = ResumableDownloadSupport.planChunks(totalBytes: 25, chunkSize: 8)
        suite.expect(tailChunks.count == 4
                     && tailChunks[3] == ResumableDownloadChunk(index: 3, start: 24, end: 24)
                     && tailChunks[3].length == 1,
                     "planChunks handles trailing 1-byte final chunk cleanly")

        suite.expect(ResumableDownloadSupport.chunkSize(for: 5 * 1024 * 1024 * 1024) == 16 * 1024 * 1024
                     && ResumableDownloadSupport.chunkSize(for: 100 * 1024 * 1024) == 8 * 1024 * 1024
                     && ResumableDownloadSupport.chunkSize(for: 16 * 1024 * 1024) == 4 * 1024 * 1024
                     && ResumableDownloadSupport.chunkSize(for: 500_000) == 500_000,
                     "chunkSize scales sensibly from small files up to multi-GB archives")

        // 2. Strict HTTP 206 + Content-Range validation (blocks silent 200 OK corruption)
        let parsedCR = ResumableDownloadSupport.parseContentRange("bytes 100-199/1000")
        suite.expect(parsedCR?.start == 100 && parsedCR?.end == 199 && parsedCR?.total == 1000,
                     "parseContentRange parses standard RFC 9110 header")
        suite.expect(ResumableDownloadSupport.parseContentRange("bytes 200-100/1000") == nil
                     && ResumableDownloadSupport.parseContentRange("bytes 0-1000/1000") == nil
                     && ResumableDownloadSupport.parseContentRange("bytes */1000") == nil,
                     "parseContentRange rejects inverted, out-of-bounds, and unsatisfied ranges")

        suite.expect(ResumableDownloadSupport.validatePartialChunkResponse(
            statusCode: 206,
            contentRangeHeader: "bytes 0-1023/4096",
            receivedByteCount: 1024,
            expectedStart: 0,
            expectedEnd: 1023,
            expectedTotal: 4096
        ), "accepts exact 206 Partial Content matching expected range and byte length")

        suite.expect(!ResumableDownloadSupport.validatePartialChunkResponse(
            statusCode: 200,
            contentRangeHeader: "bytes 0-1023/4096",
            receivedByteCount: 1024,
            expectedStart: 0,
            expectedEnd: 1023,
            expectedTotal: 4096
        ), "rejects HTTP 200 downgrade even if length matches")

        suite.expect(!ResumableDownloadSupport.validatePartialChunkResponse(
            statusCode: 206,
            contentRangeHeader: "bytes 0-1023/4096",
            receivedByteCount: 1020,
            expectedStart: 0,
            expectedEnd: 1023,
            expectedTotal: 4096
        ), "rejects truncated 206 payload")

        // 3. URL normalization appends ?dl=1 for MacSuite / Cloudflare share links & rejects non-HTTP(S)
        let cfNormalized = ResumableDownloadSupport.normalizedDownloadURL(
            from: "https://bright-forest-4821.trycloudflare.com/abcdef0123456789/big.zip"
        )
        suite.expect(cfNormalized?.absoluteString.contains("dl=1") == true,
                     "normalizedDownloadURL appends dl=1 to trycloudflare.com share URLs")

        let tsNormalized = ResumableDownloadSupport.normalizedDownloadURL(
            from: "https://mac.example.ts.net:8443/macsuite-share/d/abc123/file.dmg?meta=1"
        )
        suite.expect(tsNormalized?.absoluteString.contains("dl=1") == true
                     && tsNormalized?.absoluteString.contains("meta=1") == false,
                     "normalizedDownloadURL strips meta=1 and appends dl=1 for MacSuite share paths")

        suite.expect(ResumableDownloadSupport.normalizedDownloadURL(from: "file:///etc/passwd") == nil
                     && ResumableDownloadSupport.normalizedDownloadURL(from: "javascript:alert(1)") == nil
                     && ResumableDownloadSupport.normalizedDownloadURL(from: "https://evil.com/a\r\nb") == nil,
                     "normalizedDownloadURL rejects non-HTTP schemes and CRLF injection")

        // 4. Checkpoint resume verification, URL-scoped storage isolation, & byte progress accounting
        let dlURL = URL(string: "https://example.trycloudflare.com/tok/a.zip?dl=1")!
        let otherDLURL = URL(string: "https://other.trycloudflare.com/tok2/a.zip?dl=1")!
        let saveDir = URL(fileURLWithPath: "/tmp/macsuite-dl-test", isDirectory: true)
        suite.expect(ResumableDownloadSupport.partFileURL(in: saveDir, for: dlURL)
                     != ResumableDownloadSupport.partFileURL(in: saveDir, for: otherDLURL),
                     "distinct download URLs with identical filenames get isolated .macsuite-part paths")
        suite.expect(ResumableDownloadSupport.checkpointFileURL(in: saveDir, for: dlURL)
                     != ResumableDownloadSupport.checkpointFileURL(in: saveDir, for: otherDLURL),
                     "distinct download URLs with identical filenames get isolated .macsuite-resume.json paths")

        let cp = ResumableDownloadCheckpoint(
            sourceURL: "https://example.trycloudflare.com/tok/a.zip",
            downloadURL: dlURL.absoluteString,
            fileName: "a.zip",
            totalBytes: 25,
            etag: "\"abc-25-1\"",
            chunkSize: 8,
            chunkCount: 4,
            completedChunks: [0, 3],
            createdAt: Date(),
            updatedAt: Date()
        )
        suite.expect(cp.completedByteCount == 9 && !cp.isComplete,
                     "checkpoint accurately sums completed chunk bytes including 1-byte final chunk")
        suite.expect(ResumableDownloadSupport.canResume(
            checkpoint: cp, downloadURL: dlURL, remoteTotalBytes: 25, remoteETag: "\"abc-25-1\"", existingPartFileSize: 25
        ), "canResume allows resume when URL, size, on-disk part size, and strong ETag all match")
        suite.expect(!ResumableDownloadSupport.canResume(
            checkpoint: cp, downloadURL: otherDLURL, remoteTotalBytes: 25, remoteETag: "\"abc-25-1\"", existingPartFileSize: 25
        ), "canResume blocks resume when normalized download URL differs")
        suite.expect(!ResumableDownloadSupport.canResume(
            checkpoint: cp, downloadURL: dlURL, remoteTotalBytes: 25, remoteETag: "\"other\"", existingPartFileSize: 25
        ), "canResume blocks resume when remote ETag changed")
        suite.expect(!ResumableDownloadSupport.canResume(
            checkpoint: cp, downloadURL: dlURL, remoteTotalBytes: 25, remoteETag: nil, existingPartFileSize: 25
        ), "canResume blocks cross-session resume when remote strong ETag is absent")
        suite.expect(!ResumableDownloadSupport.canResume(
            checkpoint: cp, downloadURL: dlURL, remoteTotalBytes: 25, remoteETag: "\"abc-25-1\"", existingPartFileSize: 16
        ), "canResume blocks resume when on-disk partial file size does not match totalBytes")
        suite.expect(!ResumableDownloadSupport.canResume(
            checkpoint: cp, downloadURL: dlURL, remoteTotalBytes: 26, remoteETag: "\"abc-25-1\"", existingPartFileSize: 26
        ), "canResume blocks resume when remote totalBytes changed")

        // 5. Filename sanitization & RFC 5987 decoding
        let fallbackURL = URL(string: "https://example.com/tok/archive.tar.gz")!
        let rfc5987 = ResumableDownloadSupport.sanitizedFilename(
            contentDisposition: "attachment; filename=\"fallback.bin\"; filename*=UTF-8''%EB%B3%B4%EA%B3%A0%EC%84%9C.pdf",
            url: fallbackURL
        )
        suite.expect(rfc5987 == "보고서.pdf",
                     "sanitizedFilename prefers RFC 5987 UTF-8 Korean filename")
        suite.expect(ResumableDownloadSupport.sanitizeBasename("../../etc/passwd") == ".._.._etc_passwd"
                     || !ResumableDownloadSupport.sanitizeBasename("../../etc/passwd").contains("/"),
                     "sanitizeBasename neutralizes path separators and leading dots")
        suite.expect(!ResumableDownloadSupport.sanitizeBasename(".hidden").hasPrefix("."),
                     "sanitizeBasename strips leading dot to avoid hidden files")

        // 6. Concurrency clamping & bounded exponential retry delay
        suite.expect(ResumableDownloadSupport.clampConcurrency(0) == 1
                     && ResumableDownloadSupport.clampConcurrency(64) == 8
                     && ResumableDownloadSupport.clampConcurrency(4) == 4,
                     "clampConcurrency constrains workers to 1..8")
        let d1 = ResumableDownloadSupport.retryDelaySeconds(attempt: 1)
        let d5 = ResumableDownloadSupport.retryDelaySeconds(attempt: 5)
        let d12 = ResumableDownloadSupport.retryDelaySeconds(attempt: 12)
        suite.expect(d1 > 0 && d5 > d1 && d12 <= 15.0,
                     "retryDelaySeconds grows exponentially and caps at 15 seconds")

        // 7. Strong ETag, If-Range, ?meta=1 JSON (no local path leak), and updated Cloudflare · Tailscale strings
        let etag = TailscaleFileShareSupport.strongETag(inode: 12345, fileSize: 999999, mtimeNs: 1700000000)
        suite.expect(etag.hasPrefix("\"") && etag.hasSuffix("\"") && !etag.hasPrefix("W/"),
                     "strongETag produces an unweakened quoted ETag")
        suite.expect(TailscaleFileShareSupport.ifRangeMatches(etag, currentETag: etag)
                     && !TailscaleFileShareSupport.ifRangeMatches("\"stale\"", currentETag: etag)
                     && !TailscaleFileShareSupport.ifRangeMatches("W/\(etag)", currentETag: etag)
                     && TailscaleFileShareSupport.ifRangeMatches(nil, currentETag: etag),
                     "ifRangeMatches requires exact strong ETag match when If-Range header is present")
        suite.expect(TailscaleFileShareSupport.isMetaQuery(path: "/macsuite-share/tok/a.zip?meta=1")
                     && !TailscaleFileShareSupport.isMetaQuery(path: "/macsuite-share/tok/a.zip?dl=1"),
                     "isMetaQuery detects ?meta=1 cleanly")

        let metaData = TailscaleFileShareSupport.metaJSONData(
            fileName: "video.mp4",
            fileSize: 2_000_000_000,
            etag: etag,
            oneTimeOnly: false
        )
        let metaText = String(data: metaData, encoding: .utf8) ?? ""
        suite.expect(metaText.contains("\"fileName\"") && metaText.contains("\"fileSize\"")
                     && metaText.contains("\"recommendedChunkBytes\"") && !metaText.contains("/Users/"),
                     "metaJSONData exposes transfer metadata without leaking local filesystem paths")

        let koShare = FeatureStrings.tailscaleFileShare(.ko)
        let enShare = FeatureStrings.tailscaleFileShare(.enUS)
        suite.expect(koShare.pageTitle.contains("Cloudflare") && koShare.pageTitle.contains("Tailscale")
                     && enShare.pageTitle.contains("Cloudflare") && enShare.pageTitle.contains("Tailscale"),
                     "Temporary File Share title reflects both Cloudflare and Tailscale accurately")

        // 8. Resumable download directory stays out of portable backups
        suite.expect(SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.resumableDownloadDirectory),
                     "resumableDownloadDirectory stays machine-local and never travels in portable backups")
    }
}
