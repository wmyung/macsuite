// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum TelegramStorageTests {
    static func run(_ suite: TestSuite) {
        // 1. Bot token & Chat ID validation
        suite.expect(TelegramStorageSupport.isValidBotToken("123456789:AAH_abcdefghijklmnopqrstuvwxyz12345"),
                     "accepts standard Telegram BotFather token format")
        suite.expect(!TelegramStorageSupport.isValidBotToken("not-a-token")
                        && !TelegramStorageSupport.isValidBotToken("123456789:short")
                        && !TelegramStorageSupport.isValidBotToken("123456789:bad token with space!"),
                     "rejects malformed Telegram Bot tokens")
        suite.expect(TelegramStorageSupport.isValidChatID("-1001234567890")
                        && TelegramStorageSupport.isValidChatID("987654321")
                        && TelegramStorageSupport.isValidChatID("@my_storage_channel"),
                     "accepts channel ID, user ID, and valid @handle")
        suite.expect(!TelegramStorageSupport.isValidChatID("")
                        && !TelegramStorageSupport.isValidChatID("123")
                        && !TelegramStorageSupport.isValidChatID("@bad/path"),
                     "rejects invalid Chat IDs")

        // 2. Chunk sizing & slicing
        suite.expect(TelegramStorageSupport.sanitizedChunkBytes(chunkMB: 1) == 4 * 1024 * 1024
                        && TelegramStorageSupport.sanitizedChunkBytes(chunkMB: 50) == 19 * 1024 * 1024,
                     "clamps chunk size strictly below Telegram 20 MiB getFile download cap")
        let emptyRanges = TelegramStorageSupport.chunkRanges(fileSize: 0, chunkBytes: 1024)
        suite.expect(emptyRanges.count == 1 && emptyRanges[0].length == 0, "0-byte file produces 1 empty chunk")
        let multiRanges = TelegramStorageSupport.chunkRanges(fileSize: 2500, chunkBytes: 1000)
        suite.expect(multiRanges.count == 3
                        && multiRanges[0] == (0, 1000)
                        && multiRanges[1] == (1000, 1000)
                        && multiRanges[2] == (2000, 500),
                     "splits multi-chunk file with exact offsets and tail length")

        // 3. AES-256-GCM chunk encryption + AAD chunk-index binding + wrong-passphrase rejection + fail-closed KDF
        let salt = TelegramStorageSupport.generateRandomSalt()
        let emptyPassFailed = (try? TelegramStorageSupport.deriveVaultKey(passphrase: "", salt: salt, fileID: "file01")) == nil
        suite.expect(emptyPassFailed, "deriveVaultKey fails closed on empty passphrase")
        if let key = try? TelegramStorageSupport.deriveVaultKey(passphrase: "correct horse battery", salt: salt, fileID: "file01"),
           let wrongKey = try? TelegramStorageSupport.deriveVaultKey(passphrase: "wrong passphrase", salt: salt, fileID: "file01") {
            let plain = Data("MacSuite Telegram E2EE chunk payload 12345".utf8)
            let cipher = try? TelegramStorageSupport.encryptChunk(plain, key: key, fileID: "file01", chunkIndex: 0)
            suite.expect(cipher != nil && cipher != plain, "encryptChunk produces ciphertext distinct from plaintext")
            if let cipher {
                let decrypted = try? TelegramStorageSupport.decryptChunk(cipher, key: key, fileID: "file01", chunkIndex: 0)
                suite.expect(decrypted == plain, "decryptChunk recovers exact original bytes with matching key and index")
                let wrongIndex = try? TelegramStorageSupport.decryptChunk(cipher, key: key, fileID: "file01", chunkIndex: 1)
                suite.expect(wrongIndex == nil, "AAD rejects chunk reordering (index mismatch)")
                let wrongDecrypt = try? TelegramStorageSupport.decryptChunk(cipher, key: wrongKey, fileID: "file01", chunkIndex: 0)
                suite.expect(wrongDecrypt == nil, "rejects wrong decryption passphrase")
            }

            // Encrypted remote manifest redacts plaintext filename and recovers it via AES-256-GCM metadata
            let sampleManifest = TelegramStorageManifest(
                version: 1,
                id: "abcdef1234567890",
                fileName: "top-secret-payroll.pdf",
                originalSize: 1024,
                originalSHA256: "00",
                chunkSize: 18 * 1024 * 1024,
                encrypted: true,
                kdfSaltBase64: salt.base64EncodedString(),
                uploadedAt: Date(),
                chatID: "-1001234567890",
                chunks: [],
                manifestMessageID: nil
            )
            if let redacted = try? sampleManifest.redactedForRemoteUpload(key: key),
               let encoded = try? JSONEncoder().encode(redacted) {
                let jsonStr = String(decoding: encoded, as: UTF8.self)
                suite.expect(!jsonStr.contains("top-secret-payroll.pdf") && redacted.fileName.hasPrefix("vault-"),
                             "encrypted remote manifest hides original filename completely")
                let restoredName = redacted.encryptedFileNameBase64.flatMap {
                    try? TelegramStorageSupport.decryptMetadataString($0, key: key, fileID: sampleManifest.id, field: "fileName")
                }
                let wrongName = redacted.encryptedFileNameBase64.flatMap {
                    try? TelegramStorageSupport.decryptMetadataString($0, key: wrongKey, fileID: sampleManifest.id, field: "fileName")
                }
                suite.expect(restoredName == "top-secret-payroll.pdf" && wrongName == nil,
                             "encrypted remote manifest restores exact filename only with matching key")
            } else {
                suite.expect(false, "redactedForRemoteUpload succeeded for encrypted manifest")
            }
        } else {
            suite.expect(false, "deriveVaultKey succeeded for valid passphrase and salt")
        }

        // 4. Multipart form-data builder & filename sanitization
        suite.expect(TelegramStorageSupport.sanitizedDownloadFileName("../../etc/passwd") == "passwd"
                        && TelegramStorageSupport.sanitizedDownloadFileName("..") == "telegram-file",
                     "sanitizedDownloadFileName strips directory traversal")
        let mp = TelegramStorageSupport.multipartFormDataBody(
            boundary: "TESTBND",
            fields: [("chat_id", "-1001234567890")],
            fileFieldName: "document",
            fileName: "report.pdf",
            fileData: Data("PDFDATA".utf8)
        )
        let mpStr = String(decoding: mp, as: UTF8.self)
        suite.expect(mpStr.contains("--TESTBND\r\n")
                        && mpStr.contains("name=\"chat_id\"\r\n\r\n-1001234567890")
                        && mpStr.contains("filename=\"report.pdf\"")
                        && mpStr.contains("PDFDATA")
                        && mpStr.contains("--TESTBND--\r\n"),
                     "multipartFormDataBody builds valid RFC 7578 body")

        // 5. Telegram Bot API JSON response parsers
        let getMeJSON = Data(#"{"ok":true,"result":{"id":12345,"is_bot":true,"username":"macsuite_vault_bot"}}"#.utf8)
        suite.expect(TelegramStorageSupport.parseGetMeUsername(from: getMeJSON) == "macsuite_vault_bot",
                     "parseGetMeUsername extracts bot username")

        let updatesJSON = Data(#"{"ok":true,"result":[{"update_id":1,"channel_post":{"message_id":5,"chat":{"id":-1009876543210,"title":"My Private Vault","type":"channel"}}},{"update_id":2,"message":{"message_id":6,"chat":{"id":55512345,"first_name":"Alice","type":"private"}}}]}"#.utf8)
        let chats = TelegramStorageSupport.parseDetectedChats(fromGetUpdatesData: updatesJSON)
        suite.expect(chats.count == 2
                        && chats.contains(where: { $0.id == "-1009876543210" && $0.title == "My Private Vault" })
                        && chats.contains(where: { $0.id == "55512345" && $0.title == "Alice" }),
                     "parseDetectedChats discovers both private channels and direct chats")

        let sendDocJSON = Data(#"{"ok":true,"result":{"message_id":77,"document":{"file_id":"BQACAgUAAxkBAAIB"}}}"#.utf8)
        let sent = TelegramStorageSupport.parseSendDocumentResult(from: sendDocJSON)
        suite.expect(sent?.fileID == "BQACAgUAAxkBAAIB" && sent?.messageID == 77,
                     "parseSendDocumentResult extracts file_id and message_id")

        let getFileOK = Data(#"{"ok":true,"result":{"file_path":"documents/file_42.bin"}}"#.utf8)
        let getFileBad = Data(#"{"ok":true,"result":{"file_path":"../etc/passwd"}}"#.utf8)
        suite.expect(TelegramStorageSupport.parseGetFilePath(from: getFileOK) == "documents/file_42.bin"
                        && TelegramStorageSupport.parseGetFilePath(from: getFileBad) == nil,
                     "parseGetFilePath accepts valid Telegram relative paths and rejects traversal")

        let rateLimitJSON = Data(#"{"ok":false,"error_code":429,"description":"Too Many Requests","parameters":{"retry_after":7}}"#.utf8)
        suite.expect(TelegramStorageSupport.parseRetryAfterSeconds(from: rateLimitJSON) == 7.0
                        && TelegramStorageSupport.parseErrorDescription(from: rateLimitJSON) == "Too Many Requests",
                     "parses 429 retry_after and error descriptions cleanly")

        // 6. Machine-bound 0600 encrypted token store round-trip
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("macsuite-tg-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let tokenURL = tmpDir.appendingPathComponent("bot.enc")
        let sampleToken = "987654321:AAH_testSecretTokenForUnitTest12345"
        suite.expect(TelegramStorageTokenStore.saveToken(sampleToken, to: tokenURL),
                     "machine-bound 0600 token store saves valid bot token")
        let rawOnDisk = (try? Data(contentsOf: tokenURL)) ?? Data()
        suite.expect(!String(decoding: rawOnDisk, as: UTF8.self).contains(sampleToken),
                     "bot token is encrypted on disk, never plaintext")
        suite.expect(TelegramStorageTokenStore.loadToken(from: tokenURL) == sampleToken,
                     "machine-bound 0600 token store decrypts exact bot token")
        TelegramStorageTokenStore.deleteToken(at: tokenURL)
        suite.expect(!TelegramStorageTokenStore.hasSavedToken(at: tokenURL),
                     "deleteToken removes token file cleanly")
    }
}
