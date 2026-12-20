// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import IOKit

/// Metadata for a single uploaded chunk stored as a Telegram document message.
struct TelegramStorageChunkInfo: Codable, Equatable, Hashable {
    let index: Int
    let fileID: String
    let messageID: Int64
    let byteSize: Int
    let sha256: String
}

/// Self-contained portable manifest describing a single or multi-chunk file stored on Telegram.
/// Contains zero secrets (never stores Bot Token or encryption passphrase).
struct TelegramStorageManifest: Codable, Equatable, Identifiable {
    let version: Int
    let id: String
    let fileName: String
    let originalSize: UInt64
    let originalSHA256: String
    let chunkSize: Int
    let encrypted: Bool
    let kdfSaltBase64: String?
    let uploadedAt: Date
    let chatID: String
    let chunks: [TelegramStorageChunkInfo]
    var manifestMessageID: Int64?
    /// When uploaded to Telegram with encryption enabled, the real filename is AES-256-GCM encrypted
    /// here and `fileName` in the remote copy is replaced with an opaque vault placeholder.
    var encryptedFileNameBase64: String?

    static let currentVersion = 1

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(min(originalSize, UInt64(Int64.max))), countStyle: .file)
    }

    /// Produces a zero-knowledge remote manifest copy where plaintext `fileName` is encrypted
    /// inside `encryptedFileNameBase64` and replaced by an opaque placeholder before uploading to Telegram.
    func redactedForRemoteUpload(key: SymmetricKey) throws -> TelegramStorageManifest {
        guard encrypted else { return self }
        let encName = try TelegramStorageSupport.encryptMetadataString(fileName, key: key, fileID: id, field: "fileName")
        return TelegramStorageManifest(
            version: version,
            id: id,
            fileName: "vault-\(id.prefix(12)).bin",
            originalSize: originalSize,
            originalSHA256: originalSHA256,
            chunkSize: chunkSize,
            encrypted: encrypted,
            kdfSaltBase64: kdfSaltBase64,
            uploadedAt: uploadedAt,
            chatID: chatID,
            chunks: chunks,
            manifestMessageID: manifestMessageID,
            encryptedFileNameBase64: encName
        )
    }
}

/// Discovered Telegram chat/channel candidate returned by `getUpdates`.
struct TelegramStorageDetectedChat: Identifiable, Equatable, Hashable {
    let id: String
    let title: String
    let type: String

    var displayLabel: String {
        "\(title) (\(type) · \(id))"
    }
}

/// Pure, unit-testable helpers for Telegram Bot API chunked cloud storage:
/// strict validation, chunk splitting, AES-256-GCM zero-knowledge chunk encryption,
/// multipart form-data construction, response parsing, and machine-bound 0600 token storage.
enum TelegramStorageSupport {
    /// Default chunk size (18 MiB) safely stays beneath Telegram Bot API's 20 MiB `getFile` download cap
    /// while leaving room for multipart headers and AES-GCM tag overhead.
    static let defaultChunkMB = 18
    static let minChunkMB = 4
    static let maxChunkMB = 19

    static func sanitizedChunkBytes(chunkMB: Int) -> Int {
        let clamped = min(max(chunkMB, minChunkMB), maxChunkMB)
        return clamped * 1024 * 1024
    }

    static func isValidBotToken(_ raw: String) -> Bool {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count >= 30, token.count <= 120 else { return false }
        let parts = token.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let botID = parts[0]
        let secret = parts[1]
        guard botID.count >= 6, botID.count <= 15,
              botID.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            return false
        }
        guard secret.count >= 20, secret.count <= 96,
              secret.unicodeScalars.allSatisfy({ s in
                  (s >= "a" && s <= "z") || (s >= "A" && s <= "Z")
                      || (s >= "0" && s <= "9") || s == "_" || s == "-"
              }) else {
            return false
        }
        return true
    }

    static func isValidChatID(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return false }
        if trimmed.hasPrefix("@") {
            let handle = trimmed.dropFirst()
            guard handle.count >= 4, handle.count <= 32 else { return false }
            return handle.unicodeScalars.allSatisfy { s in
                (s >= "a" && s <= "z") || (s >= "A" && s <= "Z")
                    || (s >= "0" && s <= "9") || s == "_"
            }
        }
        let body = trimmed.hasPrefix("-") ? trimmed.dropFirst() : Substring(trimmed)
        guard body.count >= 5, body.count <= 20 else { return false }
        return body.unicodeScalars.allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    /// Computes exact `(offset, length)` byte slices covering `fileSize`.
    static func chunkRanges(fileSize: UInt64, chunkBytes: Int) -> [(offset: UInt64, length: Int)] {
        guard chunkBytes > 0 else { return [] }
        if fileSize == 0 {
            return [(offset: 0, length: 0)]
        }
        let step = UInt64(chunkBytes)
        var result: [(UInt64, Int)] = []
        var offset: UInt64 = 0
        while offset < fileSize {
            let remaining = fileSize - offset
            let len = Int(min(step, remaining))
            result.append((offset, len))
            offset += UInt64(len)
        }
        return result
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func generateRandomSalt(byteCount: Int = 16) -> Data {
        var bytes = [UInt8](repeating: 0, count: max(16, byteCount))
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
    }

    /// Derives a 256-bit AES key from user passphrase + random salt via CommonCrypto PBKDF2-HMAC-SHA256
    /// (210,000 iterations, OWASP 2023+ recommendation) + HKDF domain separation by fileID.
    /// Fails closed (throws) if PBKDF2 ever returns an error — never downgrades to a weak hash.
    static func deriveVaultKey(passphrase: String, salt: Data, fileID: String) throws -> SymmetricKey {
        let passBytes = Array(passphrase.utf8)
        let saltBytes = Array(salt)
        guard !passBytes.isEmpty, !saltBytes.isEmpty else {
            throw NSError(domain: "TelegramStorage", code: 9, userInfo: [
                NSLocalizedDescriptionKey: "Passphrase and salt must be non-empty for key derivation."
            ])
        }
        var derived = [UInt8](repeating: 0, count: 32)
        let status = passBytes.withUnsafeBytes { passPtr in
            saltBytes.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr.bindMemory(to: Int8.self).baseAddress,
                    passBytes.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress,
                    saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    210_000,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw NSError(domain: "TelegramStorage", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "PBKDF2-HMAC-SHA256 key derivation failed (status \(status))."
            ])
        }
        let ikm = SymmetricKey(data: Data(derived))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data("MacSuite-TelegramStorage-v1:\(fileID)".utf8),
            outputByteCount: 32
        )
    }

    static func encryptMetadataString(_ value: String, key: SymmetricKey, fileID: String, field: String) throws -> String {
        let aad = Data("\(fileID)#meta:\(field)".utf8)
        let sealed = try AES.GCM.seal(Data(value.utf8), using: key, authenticating: aad)
        guard let combined = sealed.combined else {
            throw NSError(domain: "TelegramStorage", code: 12, userInfo: [
                NSLocalizedDescriptionKey: "AES-GCM metadata seal produced empty payload."
            ])
        }
        return combined.base64EncodedString()
    }

    static func decryptMetadataString(_ base64: String, key: SymmetricKey, fileID: String, field: String) throws -> String {
        guard let raw = Data(base64Encoded: base64) else {
            throw NSError(domain: "TelegramStorage", code: 13, userInfo: [
                NSLocalizedDescriptionKey: "Encrypted metadata is not valid Base64."
            ])
        }
        let aad = Data("\(fileID)#meta:\(field)".utf8)
        let box = try AES.GCM.SealedBox(combined: raw)
        let plain = try AES.GCM.open(box, using: key, authenticating: aad)
        return String(decoding: plain, as: UTF8.self)
    }

    /// Encrypts a single chunk with AES-256-GCM binding `fileID` + `chunkIndex` as AAD so chunks
    /// cannot be swapped, truncated, or reordered without detection.
    static func encryptChunk(
        _ plaintext: Data,
        key: SymmetricKey,
        fileID: String,
        chunkIndex: Int
    ) throws -> Data {
        let aad = Data("\(fileID)#\(chunkIndex)".utf8)
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = sealed.combined else {
            throw NSError(domain: "TelegramStorage", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "AES-GCM sealed box produced empty payload."
            ])
        }
        return combined
    }

    static func decryptChunk(
        _ ciphertext: Data,
        key: SymmetricKey,
        fileID: String,
        chunkIndex: Int
    ) throws -> Data {
        let aad = Data("\(fileID)#\(chunkIndex)".utf8)
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: key, authenticating: aad)
    }

    static func sanitizedDownloadFileName(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        let lastSegment = normalized
            .split(separator: "/", omittingEmptySubsequences: true)
            .last
            .map(String.init) ?? ""
        let cleaned = lastSegment
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "telegram-file"
        }
        return cleaned
    }

    static func multipartFormDataBody(
        boundary: String,
        fields: [(name: String, value: String)],
        fileFieldName: String,
        fileName: String,
        mimeType: String = "application/octet-stream",
        fileData: Data
    ) -> Data {
        let safeFileName = sanitizedDownloadFileName(fileName).replacingOccurrences(of: "\"", with: "_")
        var body = Data(capacity: fileData.count + 1024)
        for field in fields {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n".utf8))
            body.append(Data("\(field.value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(safeFileName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    // MARK: - Telegram Bot API JSON Parsers

    static func parseGetMeUsername(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["ok"] as? Bool) == true,
              let result = root["result"] as? [String: Any],
              let username = result["username"] as? String,
              !username.isEmpty else {
            return nil
        }
        return username
    }

    static func parseGetChatTitle(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["ok"] as? Bool) == true,
              let result = root["result"] as? [String: Any] else {
            return nil
        }
        if let title = result["title"] as? String, !title.isEmpty { return title }
        if let username = result["username"] as? String, !username.isEmpty { return "@\(username)" }
        if let first = result["first_name"] as? String, !first.isEmpty { return first }
        return nil
    }

    static func parseDetectedChats(fromGetUpdatesData data: Data) -> [TelegramStorageDetectedChat] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["ok"] as? Bool) == true,
              let updates = root["result"] as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var chats: [TelegramStorageDetectedChat] = []

        func extractChat(_ obj: [String: Any]?) {
            guard let chat = obj,
                  let idNum = chat["id"] as? NSNumber else { return }
            let idStr = String(idNum.int64Value)
            guard seen.insert(idStr).inserted else { return }
            let type = (chat["type"] as? String) ?? "chat"
            let title: String
            if let t = chat["title"] as? String, !t.isEmpty {
                title = t
            } else if let u = chat["username"] as? String, !u.isEmpty {
                title = "@\(u)"
            } else if let f = chat["first_name"] as? String, !f.isEmpty {
                title = f
            } else {
                title = idStr
            }
            chats.append(TelegramStorageDetectedChat(id: idStr, title: title, type: type))
        }

        for update in updates.reversed() {
            if let msg = update["channel_post"] as? [String: Any] {
                extractChat(msg["chat"] as? [String: Any])
            }
            if let msg = update["edited_channel_post"] as? [String: Any] {
                extractChat(msg["chat"] as? [String: Any])
            }
            if let msg = update["message"] as? [String: Any] {
                extractChat(msg["chat"] as? [String: Any])
            }
            if let mem = update["my_chat_member"] as? [String: Any] {
                extractChat(mem["chat"] as? [String: Any])
            }
        }
        return chats
    }

    static func parseSendDocumentResult(from data: Data) -> (fileID: String, messageID: Int64)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["ok"] as? Bool) == true,
              let result = root["result"] as? [String: Any],
              let msgID = (result["message_id"] as? NSNumber)?.int64Value,
              let doc = result["document"] as? [String: Any],
              let fileID = doc["file_id"] as? String,
              !fileID.isEmpty else {
            return nil
        }
        return (fileID, msgID)
    }

    static func parseGetFilePath(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["ok"] as? Bool) == true,
              let result = root["result"] as? [String: Any],
              let filePath = result["file_path"] as? String,
              !filePath.isEmpty,
              !filePath.contains(".."),
              !filePath.contains("://"),
              !filePath.hasPrefix("/") else {
            return nil
        }
        return filePath
    }

    static func parseErrorDescription(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let desc = root["description"] as? String,
              !desc.isEmpty else {
            return nil
        }
        return desc
    }

    static func parseRetryAfterSeconds(from data: Data) -> TimeInterval? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let params = root["parameters"] as? [String: Any],
              let retryAfter = (params["retry_after"] as? NSNumber)?.doubleValue,
              retryAfter > 0 else {
            return nil
        }
        return min(retryAfter, 60.0)
    }
}

/// Machine-bound, owner-only (`0600`) AES-256-GCM token store producing zero Keychain prompts across app updates.
enum TelegramStorageTokenStore {
    static var tokenFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = (bundleID?.isEmpty == false) ? bundleID! : "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent("telegram-storage-bot.enc", isDirectory: false)
    }

    private static func currentPlatformUUIDHash() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IOService:/")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let cfUUID = IORegistryEntryCreateCFProperty(
            entry,
            kIOPlatformUUIDKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String else {
            return nil
        }
        let trimmed = cfUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return SHA256.hash(data: Data(trimmed.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func machineKey() -> SymmetricKey? {
        guard let uuidHash = currentPlatformUUIDHash(), !uuidHash.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data("MacSuite-TelegramBotToken-v1:\(uuidHash)".utf8))
        return SymmetricKey(data: digest)
    }

    static func hasSavedToken(at url: URL = tokenFileURL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    static func saveToken(_ token: String, to url: URL = tokenFileURL) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TelegramStorageSupport.isValidBotToken(trimmed),
              let key = machineKey(),
              let sealed = try? AES.GCM.seal(Data(trimmed.utf8), using: key),
              let combined = sealed.combined else {
            return false
        }
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return false
        }
        let tmp = dir.appendingPathComponent(".tg-token-\(UUID().uuidString)")
        let fd = Darwin.open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let writeOK = combined.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            var written = 0
            while written < combined.count {
                let n = Darwin.write(fd, base.advanced(by: written), combined.count - written)
                if n > 0 { written += n }
                else if errno == EINTR { continue }
                else { return false }
            }
            return Darwin.fsync(fd) == 0
        }
        Darwin.close(fd)
        guard writeOK else {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        if Darwin.rename(tmp.path, url.path) != 0 {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        return true
    }

    static func loadToken(from url: URL = tokenFileURL) -> String? {
        guard let key = machineKey() else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == Darwin.getuid(),
              (st.st_mode & 0o077) == 0,
              st.st_size > 28,
              st.st_size <= 4096 else {
            return nil
        }
        let expected = Int(st.st_size)
        var buf = Data(count: expected)
        let readOK = buf.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            var total = 0
            while total < expected {
                let n = Darwin.read(fd, base.advanced(by: total), expected - total)
                if n > 0 { total += n }
                else if n == 0 { break }
                else if errno == EINTR { continue }
                else { return false }
            }
            return total == expected
        }
        guard readOK,
              let box = try? AES.GCM.SealedBox(combined: buf),
              let plain = try? AES.GCM.open(box, using: key),
              let token = String(data: plain, encoding: .utf8),
              TelegramStorageSupport.isValidBotToken(token) else {
            return nil
        }
        return token
    }

    static func deleteToken(at url: URL = tokenFileURL) {
        try? FileManager.default.removeItem(at: url)
    }
}
