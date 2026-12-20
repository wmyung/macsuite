// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CryptoKit
import Foundation

/// Native macOS Telegram Cloud Storage engine integrated into MacSuite's File Transfer system.
/// Uses the official Telegram Bot API (`api.telegram.org`) with automatic 18 MiB chunking
/// (bypassing the 20 MiB `getFile` cap), optional zero-knowledge AES-256-GCM chunk encryption,
/// portable `.mstg.json` manifests, and machine-bound 0600 encrypted token storage (zero Keychain prompts).
final class TelegramStorageService: ObservableObject {
    static let shared = TelegramStorageService()

    struct TransferProgress: Equatable {
        enum Kind: Equatable {
            case uploading
            case downloading
        }
        let kind: Kind
        let fileName: String
        let currentChunk: Int
        let totalChunks: Int
        let detail: String

        var fraction: Double {
            guard totalChunks > 0 else { return 0 }
            return min(1.0, max(0.0, Double(currentChunk) / Double(totalChunks)))
        }
    }

    @Published private(set) var hasSavedToken: Bool = false
    @Published private(set) var botUsername: String = ""
    @Published var chatID: String = "" {
        didSet {
            UserDefaults.standard.set(chatID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: DefaultsKey.telegramStorageChatID)
        }
    }
    @Published private(set) var chatTitle: String = ""
    @Published var chunkSizeMB: Int = TelegramStorageSupport.defaultChunkMB {
        didSet {
            let clamped = min(max(chunkSizeMB, TelegramStorageSupport.minChunkMB), TelegramStorageSupport.maxChunkMB)
            if clamped != chunkSizeMB { chunkSizeMB = clamped }
            UserDefaults.standard.set(clamped, forKey: DefaultsKey.telegramStorageChunkMB)
        }
    }
    @Published var encryptByDefault: Bool = false {
        didSet {
            UserDefaults.standard.set(encryptByDefault, forKey: DefaultsKey.telegramStorageEncryptByDefault)
        }
    }

    @Published private(set) var detectedChats: [TelegramStorageDetectedChat] = []
    @Published private(set) var items: [TelegramStorageManifest] = []
    @Published private(set) var isTestingConnection: Bool = false
    @Published private(set) var isDetectingChats: Bool = false
    @Published private(set) var activeTransfer: TransferProgress?
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastError: String?

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.telegram-storage.work", qos: .userInitiated)
    private let cancelLock = NSLock()
    private var cancelRequested = false
    private var activeTask: URLSessionTask?

    private init() {
        let d = UserDefaults.standard
        hasSavedToken = TelegramStorageTokenStore.hasSavedToken()
        botUsername = d.string(forKey: DefaultsKey.telegramStorageBotUsername) ?? ""
        chatID = d.string(forKey: DefaultsKey.telegramStorageChatID) ?? ""
        chatTitle = d.string(forKey: DefaultsKey.telegramStorageChatTitle) ?? ""
        let savedChunk = d.integer(forKey: DefaultsKey.telegramStorageChunkMB)
        chunkSizeMB = savedChunk >= TelegramStorageSupport.minChunkMB
            ? min(savedChunk, TelegramStorageSupport.maxChunkMB)
            : TelegramStorageSupport.defaultChunkMB
        encryptByDefault = d.bool(forKey: DefaultsKey.telegramStorageEncryptByDefault)
        loadCatalog()
    }

    // MARK: - Credentials & Setup

    var isConfigured: Bool {
        hasSavedToken && TelegramStorageSupport.isValidChatID(chatID)
    }

    func saveBotToken(_ rawToken: String) -> Bool {
        let isKo = L10n.shared.language == .ko
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TelegramStorageSupport.isValidBotToken(trimmed) else {
            lastError = isKo
                ? "올바른 Telegram Bot Token 형식이 아닙니다 (@BotFather에서 발급받은 123456:ABC... 형식)."
                : "Invalid Telegram Bot Token format (expected 123456:ABC... from @BotFather)."
            return false
        }
        guard TelegramStorageTokenStore.saveToken(trimmed) else {
            lastError = isKo
                ? "봇 토큰을 로컬 보안 파일에 저장하지 못했습니다."
                : "Could not save bot token to local encrypted storage."
            return false
        }
        hasSavedToken = true
        lastError = nil
        lastMessage = isKo
            ? "Bot Token을 이 Mac 전용 보안 파일(0600)에 암호화 저장했습니다."
            : "Saved Bot Token encrypted in local machine-bound 0600 storage."
        testConnection()
        return true
    }

    func clearBotToken() {
        TelegramStorageTokenStore.deleteToken()
        hasSavedToken = false
        botUsername = ""
        chatTitle = ""
        detectedChats = []
        UserDefaults.standard.set("", forKey: DefaultsKey.telegramStorageBotUsername)
        UserDefaults.standard.set("", forKey: DefaultsKey.telegramStorageChatTitle)
        lastError = nil
        lastMessage = L10n.shared.language == .ko ? "저장된 Bot Token을 삭제했습니다." : "Removed saved Bot Token."
    }

    func selectDetectedChat(_ chat: TelegramStorageDetectedChat) {
        chatID = chat.id
        chatTitle = chat.title
        UserDefaults.standard.set(chat.title, forKey: DefaultsKey.telegramStorageChatTitle)
        lastError = nil
    }

    func testConnection() {
        let isKo = L10n.shared.language == .ko
        guard let token = TelegramStorageTokenStore.loadToken() else {
            hasSavedToken = false
            lastError = isKo ? "먼저 @BotFather에서 받은 Bot Token을 저장해 주세요." : "Save your @BotFather Bot Token first."
            return
        }
        let targetChat = chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        isTestingConnection = true
        lastError = nil

        workQueue.async { [weak self] in
            guard let self else { return }
            let meRes = self.telegramAPIGet(token: token, method: "getMe", queryItems: [], timeout: 12)
            guard case .success(let meData) = meRes,
                  let username = TelegramStorageSupport.parseGetMeUsername(from: meData) else {
                let errMsg: String
                if case .failure(let err) = meRes {
                    errMsg = Self.redactToken(err.localizedDescription, token: token)
                } else {
                    errMsg = isKo ? "Bot Token 인증(getMe)에 실패했습니다." : "Bot Token verification (getMe) failed."
                }
                DispatchQueue.main.async {
                    self.isTestingConnection = false
                    self.lastError = errMsg
                }
                return
            }

            var resolvedTitle = ""
            var chatWarning: String?
            if TelegramStorageSupport.isValidChatID(targetChat) {
                let chatRes = self.telegramAPIGet(
                    token: token,
                    method: "getChat",
                    queryItems: [URLQueryItem(name: "chat_id", value: targetChat)],
                    timeout: 12
                )
                if case .success(let chatData) = chatRes,
                   let title = TelegramStorageSupport.parseGetChatTitle(from: chatData) {
                    resolvedTitle = title
                } else if case .failure(let err) = chatRes {
                    chatWarning = Self.redactToken(err.localizedDescription, token: token)
                }
            }

            DispatchQueue.main.async {
                self.isTestingConnection = false
                self.botUsername = username
                UserDefaults.standard.set(username, forKey: DefaultsKey.telegramStorageBotUsername)
                if !resolvedTitle.isEmpty {
                    self.chatTitle = resolvedTitle
                    UserDefaults.standard.set(resolvedTitle, forKey: DefaultsKey.telegramStorageChatTitle)
                }
                if let chatWarning {
                    self.lastError = isKo
                        ? "봇(@\(username)) 연결 성공, 단 저장 채널 확인 실패: \(chatWarning). 봇을 채널 관리자로 추가했는지 확인해 주세요."
                        : "Bot @\(username) verified, but channel check failed: \(chatWarning). Ensure the bot is an admin."
                } else if !resolvedTitle.isEmpty {
                    self.lastError = nil
                    self.lastMessage = isKo
                        ? "연결 확인 완료 · 봇 @\(username) → 저장소 ‘\(resolvedTitle)’"
                        : "Connected · Bot @\(username) → Vault ‘\(resolvedTitle)’"
                } else {
                    self.lastError = nil
                    self.lastMessage = isKo
                        ? "봇 @\(username) 인증 성공! 이제 저장 채널에 메시지를 1개 보낸 뒤 ‘채널 자동 감지’를 눌러 주세요."
                        : "Bot @\(username) verified! Send one message in your private channel, then click Auto-Detect."
                }
            }
        }
    }

    func detectChatsFromUpdates() {
        let isKo = L10n.shared.language == .ko
        guard let token = TelegramStorageTokenStore.loadToken() else {
            lastError = isKo ? "먼저 Bot Token을 저장해 주세요." : "Save your Bot Token first."
            return
        }
        isDetectingChats = true
        lastError = nil
        workQueue.async { [weak self] in
            guard let self else { return }
            let res = self.telegramAPIGet(
                token: token,
                method: "getUpdates",
                queryItems: [URLQueryItem(name: "limit", value: "50")],
                timeout: 12
            )
            DispatchQueue.main.async {
                self.isDetectingChats = false
                switch res {
                case .success(let data):
                    let chats = TelegramStorageSupport.parseDetectedChats(fromGetUpdatesData: data)
                    self.detectedChats = chats
                    if let first = chats.first {
                        if self.chatID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.selectDetectedChat(first)
                        }
                        self.lastMessage = isKo
                            ? "최근 활동 채널/채팅 \(chats.count)개를 감지했습니다."
                            : "Detected \(chats.count) recent chat(s)/channel(s)."
                    } else {
                        self.lastError = isKo
                            ? "감지된 채팅이 없습니다. 비공개 채널에 봇을 관리자로 추가하고 테스트 메시지를 1개 보낸 뒤 다시 시도해 주세요."
                            : "No recent chats found. Add your bot as admin in a private channel, post one message, and retry."
                    }
                case .failure(let err):
                    self.lastError = Self.redactToken(err.localizedDescription, token: token)
                }
            }
        }
    }

    // MARK: - Upload (Chunked + Optional AES-256-GCM E2EE)

    func uploadFile(url: URL, passphrase: String? = nil) {
        let isKo = L10n.shared.language == .ko
        guard activeTransfer == nil else {
            lastError = isKo ? "이미 전송 작업이 진행 중입니다." : "Another transfer is already in progress."
            return
        }
        guard let token = TelegramStorageTokenStore.loadToken() else {
            lastError = isKo ? "먼저 Telegram Bot Token을 설정해 주세요." : "Configure your Telegram Bot Token first."
            return
        }
        let targetChat = chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TelegramStorageSupport.isValidChatID(targetChat) else {
            lastError = isKo ? "저장할 Telegram 채널/채팅 ID를 먼저 설정해 주세요." : "Set a valid Telegram Chat/Channel ID first."
            return
        }

        let trimmedPass = passphrase?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shouldEncrypt = !trimmedPass.isEmpty
        let chunkBytes = TelegramStorageSupport.sanitizedChunkBytes(chunkMB: chunkSizeMB)

        resetCancelFlag()
        lastError = nil
        lastMessage = nil
        let initialName = url.lastPathComponent
        activeTransfer = TransferProgress(
            kind: .uploading,
            fileName: initialName,
            currentChunk: 0,
            totalChunks: 1,
            detail: isKo ? "파일 준비 중…" : "Preparing file…"
        )

        workQueue.async { [weak self] in
            guard let self else { return }
            self.performUpload(
                sourceURL: url,
                token: token,
                chatID: targetChat,
                chunkBytes: chunkBytes,
                passphrase: shouldEncrypt ? trimmedPass : nil,
                isKo: isKo
            )
        }
    }

    private func performUpload(
        sourceURL: URL,
        token: String,
        chatID: String,
        chunkBytes: Int,
        passphrase: String?,
        isKo: Bool
    ) {
        let fm = FileManager.default
        var tempArchiveURL: URL?
        defer {
            if let tmp = tempArchiveURL {
                try? fm.removeItem(at: tmp)
            }
        }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            finishTransferWithError(isKo ? "파일을 찾을 수 없습니다." : "File not found.")
            return
        }

        let uploadURL: URL
        let displayName: String
        if isDir.boolValue {
            updateProgress(kind: .uploading, fileName: sourceURL.lastPathComponent, current: 0, total: 1,
                           detail: isKo ? "폴더를 ZIP으로 묶는 중…" : "Archiving folder to ZIP…")
            let tmpZip = fm.temporaryDirectory.appendingPathComponent("macsuite-tg-\(UUID().uuidString).zip")
            tempArchiveURL = tmpZip
            let res = BoundedProcessRunner.run(
                "/usr/bin/ditto",
                ["-c", "-k", "--sequesterRsrc", "--keepParent", sourceURL.path, tmpZip.path],
                timeout: 180.0,
                maxOutputBytes: 16 * 1024
            )
            guard res.status == 0, fm.fileExists(atPath: tmpZip.path) else {
                finishTransferWithError(isKo ? "폴더 ZIP 압축에 실패했습니다." : "Failed to archive folder to ZIP.")
                return
            }
            uploadURL = tmpZip
            displayName = "\(sourceURL.lastPathComponent).zip"
        } else {
            uploadURL = sourceURL
            displayName = sourceURL.lastPathComponent
        }

        guard let attrs = try? fm.attributesOfItem(atPath: uploadURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value else {
            finishTransferWithError(isKo ? "파일 크기를 읽지 못했습니다." : "Could not read file size.")
            return
        }
        if fileSize == 0 && passphrase == nil {
            finishTransferWithError(isKo
                ? "0바이트 빈 파일은 텔레그램 Bot API에서 업로드할 수 없습니다."
                : "Empty (0-byte) files cannot be uploaded via Telegram Bot API.")
            return
        }

        let ranges = TelegramStorageSupport.chunkRanges(fileSize: fileSize, chunkBytes: chunkBytes)
        let totalChunks = max(1, ranges.count)
        let fileID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let salt = passphrase != nil ? TelegramStorageSupport.generateRandomSalt() : nil
        let vaultKey: SymmetricKey?
        if let pass = passphrase, let salt {
            do {
                vaultKey = try TelegramStorageSupport.deriveVaultKey(passphrase: pass, salt: salt, fileID: fileID)
            } catch {
                finishTransferWithError(isKo ? "암호화 키 생성에 실패했습니다." : "Failed to derive encryption key.")
                return
            }
        } else {
            vaultKey = nil
        }

        guard let fh = try? FileHandle(forReadingFrom: uploadURL) else {
            finishTransferWithError(isKo ? "파일을 열 수 없습니다." : "Could not open file for reading.")
            return
        }
        defer { try? fh.close() }

        var fullHasher = SHA256()
        var uploadedChunks: [TelegramStorageChunkInfo] = []

        for (idx, slice) in ranges.enumerated() {
            if isCancelled() {
                finishTransferWithError(isKo ? "업로드가 취소되었습니다." : "Upload cancelled.")
                return
            }
            updateProgress(
                kind: .uploading,
                fileName: displayName,
                current: idx,
                total: totalChunks,
                detail: isKo
                    ? "조각 \(idx + 1)/\(totalChunks) 업로드 중…"
                    : "Uploading chunk \(idx + 1)/\(totalChunks)…"
            )

            let rawChunk: Data
            if slice.length == 0 {
                rawChunk = Data()
            } else {
                do {
                    try fh.seek(toOffset: slice.offset)
                    rawChunk = try fh.read(upToCount: slice.length) ?? Data()
                } catch {
                    finishTransferWithError(error.localizedDescription)
                    return
                }
            }
            fullHasher.update(data: rawChunk)

            let payloadToSend: Data
            if let vaultKey {
                do {
                    payloadToSend = try TelegramStorageSupport.encryptChunk(
                        rawChunk,
                        key: vaultKey,
                        fileID: fileID,
                        chunkIndex: idx
                    )
                } catch {
                    finishTransferWithError(error.localizedDescription)
                    return
                }
            } else {
                payloadToSend = rawChunk
            }

            let partName: String
            let caption: String
            if vaultKey != nil {
                // Opaque filename/caption for encrypted chunks so original filename is not leaked in chunk messages
                partName = "vault-\(fileID.prefix(12)).\(String(format: "%04d", idx + 1))of\(String(format: "%04d", totalChunks)).enc"
                caption = "MacSuite Encrypted Chunk \(idx + 1)/\(totalChunks) [\(fileID.prefix(8))]"
            } else if totalChunks == 1 {
                partName = displayName
                caption = "MacSuite Vault · \(displayName)"
            } else {
                partName = "\(displayName).\(String(format: "%04d", idx + 1))of\(String(format: "%04d", totalChunks)).part"
                caption = "MacSuite Chunk \(idx + 1)/\(totalChunks) · \(displayName) [\(fileID.prefix(8))]"
            }

            let uploadRes = sendDocumentWithRetry(
                token: token,
                chatID: chatID,
                fileName: partName,
                caption: caption,
                fileData: payloadToSend
            )
            switch uploadRes {
            case .success(let info):
                uploadedChunks.append(TelegramStorageChunkInfo(
                    index: idx,
                    fileID: info.fileID,
                    messageID: info.messageID,
                    byteSize: payloadToSend.count,
                    sha256: TelegramStorageSupport.sha256Hex(payloadToSend)
                ))
            case .failure(let err):
                finishTransferWithError(Self.redactToken(err.localizedDescription, token: token))
                return
            }
        }

        let originalSHA = fullHasher.finalize().map { String(format: "%02x", $0) }.joined()
        var manifest = TelegramStorageManifest(
            version: TelegramStorageManifest.currentVersion,
            id: fileID,
            fileName: displayName,
            originalSize: fileSize,
            originalSHA256: originalSHA,
            chunkSize: chunkBytes,
            encrypted: vaultKey != nil,
            kdfSaltBase64: salt?.base64EncodedString(),
            uploadedAt: Date(),
            chatID: chatID,
            chunks: uploadedChunks,
            manifestMessageID: nil
        )

        // Upload portable `.mstg.json` manifest to Telegram so the file can be restored from any Mac.
        var manifestUploadFailed = false
        if totalChunks > 1 || manifest.encrypted {
            updateProgress(
                kind: .uploading,
                fileName: displayName,
                current: totalChunks,
                total: totalChunks,
                detail: isKo ? "복원용 매니페스트(.mstg.json) 저장 중…" : "Uploading restore manifest (.mstg.json)…"
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let remoteManifest: TelegramStorageManifest?
            if let key = vaultKey {
                remoteManifest = try? manifest.redactedForRemoteUpload(key: key)
            } else {
                remoteManifest = manifest
            }
            if let remoteManifest, let manifestData = try? encoder.encode(remoteManifest) {
                let manName = manifest.encrypted ? "vault-\(fileID.prefix(12)).mstg.json" : "\(displayName).mstg.json"
                let manCaption = manifest.encrypted
                    ? "MacSuite Encrypted Manifest [\(fileID.prefix(8))] (\(totalChunks) parts)"
                    : "MacSuite Manifest · \(displayName) (\(manifest.formattedSize), \(totalChunks) parts)"
                let manRes = sendDocumentWithRetry(
                    token: token,
                    chatID: chatID,
                    fileName: manName,
                    caption: manCaption,
                    fileData: manifestData
                )
                if case .success(let info) = manRes {
                    manifest.manifestMessageID = info.messageID
                } else {
                    manifestUploadFailed = true
                }
            } else {
                manifestUploadFailed = true
            }
        }

        DispatchQueue.main.async {
            self.items.insert(manifest, at: 0)
            self.saveCatalog()
            self.activeTransfer = nil
            if manifestUploadFailed {
                self.lastError = isKo
                    ? "파일 조각은 업로드되어 이 Mac 목록에 저장되었지만, 텔레그램 복원 매니페스트(.mstg.json) 첨부에 실패했습니다. 다른 Mac에서도 복원하려면 목록의 ‘매니페스트’ 버튼으로 로컬 백업을 저장해 두세요."
                    : "All file chunks were uploaded and saved locally, but uploading the remote restore manifest (.mstg.json) failed. Use the Manifest button to export a local backup if you need to restore on another Mac."
                self.lastMessage = nil
            } else {
                self.lastError = nil
                self.lastMessage = isKo
                    ? "‘\(displayName)’ (\(manifest.formattedSize), \(totalChunks)조각\(manifest.encrypted ? " · AES-256 암호화" : "")) 텔레그램 저장 완료!"
                    : "Uploaded ‘\(displayName)’ (\(manifest.formattedSize), \(totalChunks) chunk(s)\(manifest.encrypted ? " · E2EE" : "")) to Telegram!"
            }
        }
    }

    // MARK: - Download & Reassemble with SHA-256 Integrity Check

    func downloadItem(_ item: TelegramStorageManifest, toDirectory destinationDir: URL, passphrase: String? = nil) {
        let isKo = L10n.shared.language == .ko
        guard activeTransfer == nil else {
            lastError = isKo ? "이미 전송 작업이 진행 중입니다." : "Another transfer is already in progress."
            return
        }
        guard let token = TelegramStorageTokenStore.loadToken() else {
            lastError = isKo ? "먼저 Telegram Bot Token을 설정해 주세요." : "Configure your Telegram Bot Token first."
            return
        }
        if item.encrypted && (passphrase?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            lastError = isKo ? "암호화된 파일입니다. 복호화 암호를 입력해 주세요." : "Encrypted file: enter the decryption passphrase."
            return
        }

        resetCancelFlag()
        lastError = nil
        lastMessage = nil
        activeTransfer = TransferProgress(
            kind: .downloading,
            fileName: item.fileName,
            currentChunk: 0,
            totalChunks: max(1, item.chunks.count),
            detail: isKo ? "텔레그램에서 파일 내려받는 중…" : "Downloading from Telegram…"
        )

        workQueue.async { [weak self] in
            self?.performDownload(item: item, token: token, destinationDir: destinationDir, passphrase: passphrase, isKo: isKo)
        }
    }

    private func performDownload(
        item: TelegramStorageManifest,
        token: String,
        destinationDir: URL,
        passphrase: String?,
        isKo: Bool
    ) {
        let vaultKey: SymmetricKey?
        var resolvedFileName = item.fileName
        if item.encrypted {
            guard let saltB64 = item.kdfSaltBase64,
                  let salt = Data(base64Encoded: saltB64),
                  let pass = passphrase?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !pass.isEmpty else {
                finishTransferWithError(isKo ? "복호화 키 정보가 누락되었습니다." : "Missing encryption metadata or passphrase.")
                return
            }
            let derived: SymmetricKey
            do {
                derived = try TelegramStorageSupport.deriveVaultKey(passphrase: pass, salt: salt, fileID: item.id)
            } catch {
                finishTransferWithError(isKo ? "복호화 키 생성에 실패했습니다." : "Failed to derive decryption key.")
                return
            }
            vaultKey = derived
            if let encName = item.encryptedFileNameBase64, !encName.isEmpty {
                do {
                    let decryptedName = try TelegramStorageSupport.decryptMetadataString(
                        encName,
                        key: derived,
                        fileID: item.id,
                        field: "fileName"
                    )
                    if !decryptedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        resolvedFileName = decryptedName
                    }
                } catch {
                    finishTransferWithError(isKo ? "복호화 암호가 일치하지 않습니다." : "Decryption passphrase does not match.")
                    return
                }
            }
        } else {
            vaultKey = nil
        }

        let fm = FileManager.default
        let safeName = TelegramStorageSupport.sanitizedDownloadFileName(resolvedFileName)
        let tempOutURL = destinationDir.appendingPathComponent(".\(safeName).\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: tempOutURL) }

        guard fm.createFile(atPath: tempOutURL.path, contents: nil),
              let outHandle = try? FileHandle(forWritingTo: tempOutURL) else {
            finishTransferWithError(isKo ? "저장 폴더에 임시 파일을 생성할 수 없습니다." : "Could not create temp file in destination folder.")
            return
        }
        defer { try? outHandle.close() }

        let orderedChunks = item.chunks.sorted { $0.index < $1.index }
        var fullHasher = SHA256()

        for (i, chunk) in orderedChunks.enumerated() {
            if isCancelled() {
                finishTransferWithError(isKo ? "다운로드가 취소되었습니다." : "Download cancelled.")
                return
            }
            updateProgress(
                kind: .downloading,
                fileName: item.fileName,
                current: i,
                total: orderedChunks.count,
                detail: isKo
                    ? "조각 \(i + 1)/\(orderedChunks.count) 다운로드 중…"
                    : "Downloading chunk \(i + 1)/\(orderedChunks.count)…"
            )

            let pathRes = telegramAPIGet(
                token: token,
                method: "getFile",
                queryItems: [URLQueryItem(name: "file_id", value: chunk.fileID)],
                timeout: 20
            )
            guard case .success(let pathData) = pathRes,
                  let filePath = TelegramStorageSupport.parseGetFilePath(from: pathData) else {
                let msg: String
                if case .failure(let err) = pathRes {
                    msg = Self.redactToken(err.localizedDescription, token: token)
                } else {
                    msg = isKo ? "조각 \(i + 1) 파일 경로 조회(getFile)에 실패했습니다." : "Failed to resolve chunk \(i + 1) path."
                }
                finishTransferWithError(msg)
                return
            }

            let dlRes = downloadTelegramFile(token: token, filePath: filePath, timeout: 120)
            guard case .success(let chunkBytes) = dlRes else {
                if case .failure(let err) = dlRes {
                    finishTransferWithError(Self.redactToken(err.localizedDescription, token: token))
                }
                return
            }

            if !chunk.sha256.isEmpty && TelegramStorageSupport.sha256Hex(chunkBytes) != chunk.sha256 {
                finishTransferWithError(isKo
                    ? "조각 \(i + 1) 무결성 검증(SHA-256)에 실패했습니다."
                    : "Chunk \(i + 1) SHA-256 integrity mismatch.")
                return
            }

            let plainChunk: Data
            if let vaultKey {
                do {
                    plainChunk = try TelegramStorageSupport.decryptChunk(
                        chunkBytes,
                        key: vaultKey,
                        fileID: item.id,
                        chunkIndex: chunk.index
                    )
                } catch {
                    finishTransferWithError(isKo
                        ? "복호화에 실패했습니다. 암호가 올바른지 확인해 주세요."
                        : "Decryption failed. Check your passphrase.")
                    return
                }
            } else {
                plainChunk = chunkBytes
            }

            fullHasher.update(data: plainChunk)
            do {
                try outHandle.write(contentsOf: plainChunk)
            } catch {
                finishTransferWithError(error.localizedDescription)
                return
            }
        }

        try? outHandle.synchronize()
        try? outHandle.close()

        let finalSHA = fullHasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard finalSHA == item.originalSHA256 else {
            finishTransferWithError(isKo
                ? "병합된 파일의 최종 SHA-256 무결성 검증에 실패했습니다."
                : "Final reassembled file SHA-256 verification failed.")
            return
        }

        let finalURL = Self.uniqueDestinationURL(in: destinationDir, fileName: safeName)
        do {
            try fm.moveItem(at: tempOutURL, to: finalURL)
        } catch {
            finishTransferWithError(error.localizedDescription)
            return
        }

        DispatchQueue.main.async {
            self.activeTransfer = nil
            self.lastError = nil
            self.lastMessage = isKo
                ? "‘\(finalURL.lastPathComponent)’ 복원 및 SHA-256 무결성 검증 완료!"
                : "Restored ‘\(finalURL.lastPathComponent)’ with verified SHA-256!"
            NSWorkspace.shared.activateFileViewerSelecting([finalURL])
        }
    }

    // MARK: - Portable Manifest Import / Export & Deletion

    func importManifestFile(url: URL) {
        let isKo = L10n.shared.language == .ko
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let manifest = try? decoder.decode(TelegramStorageManifest.self, from: data),
              !manifest.id.isEmpty,
              !manifest.chunks.isEmpty,
              TelegramStorageSupport.isValidChatID(manifest.chatID) else {
            lastError = isKo
                ? "유효한 MacSuite 텔레그램 매니페스트(.mstg.json) 파일이 아닙니다."
                : "Not a valid MacSuite Telegram manifest (.mstg.json) file."
            return
        }
        items.removeAll { $0.id == manifest.id }
        items.insert(manifest, at: 0)
        saveCatalog()
        lastError = nil
        lastMessage = isKo
            ? "매니페스트 ‘\(manifest.fileName)’을 불러왔습니다. 바로 내려받을 수 있습니다."
            : "Imported manifest ‘\(manifest.fileName)’. Ready to download."
    }

    func exportManifest(_ item: TelegramStorageManifest) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(item) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(TelegramStorageSupport.sanitizedDownloadFileName(item.fileName)).mstg.json"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let dest = panel.url {
            try? data.write(to: dest, options: .atomic)
        }
    }

    func deleteItem(_ item: TelegramStorageManifest, alsoDeleteRemote: Bool) {
        items.removeAll { $0.id == item.id }
        saveCatalog()
        let configuredChat = chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard alsoDeleteRemote,
              TelegramStorageSupport.isValidChatID(item.chatID),
              item.chatID == configuredChat,
              let token = TelegramStorageTokenStore.loadToken() else {
            return
        }
        workQueue.async { [weak self] in
            guard let self else { return }
            var msgIDs = item.chunks.map(\.messageID).filter { $0 > 0 }
            if let manID = item.manifestMessageID, manID > 0 {
                msgIDs.append(manID)
            }
            for mid in msgIDs {
                _ = self.telegramAPIGet(
                    token: token,
                    method: "deleteMessage",
                    queryItems: [
                        URLQueryItem(name: "chat_id", value: item.chatID),
                        URLQueryItem(name: "message_id", value: String(mid)),
                    ],
                    timeout: 8
                )
            }
        }
    }

    func cancelActiveTransfer() {
        cancelLock.lock()
        cancelRequested = true
        let task = activeTask
        cancelLock.unlock()
        task?.cancel()
    }

    // MARK: - HTTP Transport (Strict api.telegram.org, Ephemeral Session, 429 Backoff)

    private func sendDocumentWithRetry(
        token: String,
        chatID: String,
        fileName: String,
        caption: String,
        fileData: Data
    ) -> Result<(fileID: String, messageID: Int64), Error> {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/sendDocument") else {
            return .failure(NSError(domain: "TelegramStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid Bot API URL."]))
        }
        let boundary = "MacSuiteTG-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let body = TelegramStorageSupport.multipartFormDataBody(
            boundary: boundary,
            fields: [
                ("chat_id", chatID),
                ("caption", caption),
                ("disable_notification", "true"),
            ],
            fileFieldName: "document",
            fileName: fileName,
            fileData: fileData
        )

        for attempt in 1...4 {
            if isCancelled() {
                return .failure(NSError(domain: "TelegramStorage", code: 99, userInfo: [NSLocalizedDescriptionKey: "Cancelled."]))
            }
            var req = URLRequest(url: url, timeoutInterval: 150)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body

            let res = performSyncRequest(req, timeout: 155)
            switch res {
            case .success(let (data, statusCode)):
                if statusCode == 200, let parsed = TelegramStorageSupport.parseSendDocumentResult(from: data) {
                    return .success(parsed)
                }
                if statusCode == 429, attempt < 4 {
                    let waitSecs = TelegramStorageSupport.parseRetryAfterSeconds(from: data) ?? Double(attempt * 3)
                    sleepInterruptibly(seconds: waitSecs + 0.5)
                    continue
                }
                let desc = TelegramStorageSupport.parseErrorDescription(from: data) ?? "HTTP \(statusCode)"
                return .failure(NSError(domain: "TelegramStorage", code: statusCode, userInfo: [NSLocalizedDescriptionKey: desc]))
            case .failure(let err):
                if attempt < 3 && !isCancelled() {
                    sleepInterruptibly(seconds: Double(attempt * 2))
                    continue
                }
                return .failure(err)
            }
        }
        return .failure(NSError(domain: "TelegramStorage", code: 500, userInfo: [NSLocalizedDescriptionKey: "Telegram upload retries exhausted."]))
    }

    private func sleepInterruptibly(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        while Date() < deadline && !isCancelled() {
            Thread.sleep(forTimeInterval: min(0.25, max(0.02, deadline.timeIntervalSinceNow)))
        }
    }

    private func telegramAPIGet(
        token: String,
        method: String,
        queryItems: [URLQueryItem],
        timeout: TimeInterval
    ) -> Result<Data, Error> {
        var comps = URLComponents(string: "https://api.telegram.org/bot\(token)/\(method)")
        if !queryItems.isEmpty {
            comps?.queryItems = queryItems
        }
        guard let url = comps?.url else {
            return .failure(NSError(domain: "TelegramStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid Bot API URL."]))
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        switch performSyncRequest(req, timeout: timeout + 4) {
        case .success(let (data, statusCode)):
            if statusCode == 200 {
                return .success(data)
            }
            let desc = TelegramStorageSupport.parseErrorDescription(from: data) ?? "HTTP \(statusCode)"
            return .failure(NSError(domain: "TelegramStorage", code: statusCode, userInfo: [NSLocalizedDescriptionKey: desc]))
        case .failure(let err):
            return .failure(err)
        }
    }

    private func downloadTelegramFile(token: String, filePath: String, timeout: TimeInterval) -> Result<Data, Error> {
        guard let encodedPath = filePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(encodedPath)") else {
            return .failure(NSError(domain: "TelegramStorage", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid Telegram file path."]))
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        switch performSyncRequest(req, timeout: timeout + 5) {
        case .success(let (data, statusCode)):
            if statusCode == 200 {
                return .success(data)
            }
            return .failure(NSError(domain: "TelegramStorage", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "Download HTTP \(statusCode)"]))
        case .failure(let err):
            return .failure(err)
        }
    }

    private func performSyncRequest(_ req: URLRequest, timeout: TimeInterval) -> Result<(Data, Int), Error> {
        let sem = DispatchSemaphore(value: 0)
        let outcomeLock = NSLock()
        var outcome: Result<(Data, Int), Error> = .failure(NSError(domain: "TelegramStorage", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "Request timed out."
        ]))
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        let delegate = TelegramOnlyRedirectDelegate()
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            let result: Result<(Data, Int), Error>
            if let err {
                result = .failure(err)
            } else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                result = .success((data ?? Data(), code))
            }
            outcomeLock.lock()
            outcome = result
            outcomeLock.unlock()
        }
        let alreadyCancelled: Bool = {
            cancelLock.lock()
            defer { cancelLock.unlock() }
            if cancelRequested { return true }
            activeTask = task
            return false
        }()
        if alreadyCancelled {
            return .failure(NSError(domain: "TelegramStorage", code: 99, userInfo: [NSLocalizedDescriptionKey: "Cancelled."]))
        }
        task.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        cancelLock.lock()
        if activeTask === task { activeTask = nil }
        cancelLock.unlock()
        outcomeLock.lock()
        let finalOutcome = outcome
        outcomeLock.unlock()
        return finalOutcome
    }

    // MARK: - Local Catalog Persistence

    private static var catalogURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = (bundleID?.isEmpty == false) ? bundleID! : "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent("telegram-storage-catalog.json", isDirectory: false)
    }

    private func loadCatalog() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: Self.catalogURL),
              let decoded = try? decoder.decode([TelegramStorageManifest].self, from: data) else {
            return
        }
        items = decoded
    }

    private func saveCatalog() {
        let dir = Self.catalogURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: Self.catalogURL, options: .atomic)
        }
    }

    // MARK: - Helpers

    private func resetCancelFlag() {
        cancelLock.lock()
        cancelRequested = false
        cancelLock.unlock()
    }

    private func isCancelled() -> Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelRequested
    }

    private func updateProgress(kind: TransferProgress.Kind, fileName: String, current: Int, total: Int, detail: String) {
        DispatchQueue.main.async {
            self.activeTransfer = TransferProgress(
                kind: kind,
                fileName: fileName,
                currentChunk: current,
                totalChunks: total,
                detail: detail
            )
        }
    }

    private func finishTransferWithError(_ message: String) {
        DispatchQueue.main.async {
            self.activeTransfer = nil
            self.lastError = message
        }
    }

    private static func redactToken(_ text: String, token: String) -> String {
        guard !token.isEmpty else { return text }
        return text.replacingOccurrences(of: token, with: "<bot-token>")
    }

    private static func uniqueDestinationURL(in dir: URL, fileName: String) -> URL {
        let fm = FileManager.default
        let baseURL = dir.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: baseURL.path) {
            return baseURL
        }
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension
        for idx in 1...999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let candidate = dir.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return dir.appendingPathComponent("\(UUID().uuidString)-\(fileName)")
    }
}

private final class TelegramOnlyRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Never allow redirects carrying Bot Token paths to leave api.telegram.org.
        completionHandler(nil)
    }
}
