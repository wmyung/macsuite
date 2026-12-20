// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Telegram Cloud Storage card embedded inside MacSuite's File Transfer Settings page:
/// turns any private Telegram channel into a permanent chunked + optional AES-256-GCM encrypted file vault
/// (complements live Cloudflare/Tailscale streaming because files remain downloadable even when this Mac sleeps).
struct TelegramStorageCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var storage = TelegramStorageService.shared

    @State private var tokenInput: String = ""
    @State private var passphraseInput: String = ""
    @State private var showSetupPanel: Bool = false
    @State private var downloadPromptItem: TelegramStorageManifest?
    @State private var downloadPassphrase: String = ""
    @State private var pendingDeleteItem: TelegramStorageManifest?

    private var isKo: Bool { l10n.language == .ko }
    private var strings: TailscaleFileShareStrings { FeatureStrings.tailscaleFileShare(l10n.language) }

    var body: some View {
        SettingsCard(title: strings.telegramSectionTitle) {
            VStack(alignment: .leading, spacing: 12) {
                headerStatusRow

                if showSetupPanel || !storage.isConfigured {
                    setupPanel
                }

                if storage.isConfigured {
                    uploadDropZone
                }

                if let transfer = storage.activeTransfer {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("\(transfer.fileName) · \(transfer.detail)")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(isKo ? "취소" : "Cancel") {
                                storage.cancelActiveTransfer()
                            }
                            .controlSize(.mini)
                        }
                        ProgressView(value: transfer.fraction)
                            .progressViewStyle(.linear)
                    }
                    .padding(9)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                if let err = storage.lastError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                } else if let msg = storage.lastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                }

                if !storage.items.isEmpty {
                    Divider()
                    vaultItemsList
                }
            }
        }
        .sheet(item: $downloadPromptItem) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text(isKo ? "암호화된 텔레그램 파일 복원" : "Decrypt Telegram File")
                    .font(.headline)
                Text(item.fileName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                SecureField(isKo ? "업로드 시 사용한 암호 입력" : "Enter encryption passphrase", text: $downloadPassphrase)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button(isKo ? "취소" : "Cancel") {
                        downloadPromptItem = nil
                        downloadPassphrase = ""
                    }
                    Button(isKo ? "복원 및 저장…" : "Decrypt & Save…") {
                        let pass = downloadPassphrase
                        let target = item
                        downloadPromptItem = nil
                        downloadPassphrase = ""
                        chooseFolderAndDownload(item: target, passphrase: pass)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(downloadPassphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .frame(width: 380)
        }
        .alert(
            isKo ? "텔레그램 보관 파일 삭제" : "Delete Stored Telegram File",
            isPresented: Binding(
                get: { pendingDeleteItem != nil },
                set: { if !$0 { pendingDeleteItem = nil } }
            ),
            presenting: pendingDeleteItem
        ) { item in
            Button(isKo ? "목록에서만 제거" : "Remove from List Only") {
                storage.deleteItem(item, alsoDeleteRemote: false)
                pendingDeleteItem = nil
            }
            Button(isKo ? "텔레그램 메시지까지 삭제" : "Delete from List & Telegram", role: .destructive) {
                storage.deleteItem(item, alsoDeleteRemote: true)
                pendingDeleteItem = nil
            }
            Button(isKo ? "취소" : "Cancel", role: .cancel) {
                pendingDeleteItem = nil
            }
        } message: { item in
            Text(isKo
                 ? "‘\(item.fileName)’ 항목을 어떻게 삭제할까요?"
                 : "How would you like to remove ‘\(item.fileName)’?")
        }
    }

    private var headerStatusRow: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(storage.isConfigured ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(storage.isConfigured
                     ? (isKo
                        ? "텔레그램 저장소 연결됨\(storage.botUsername.isEmpty ? "" : " (@\(storage.botUsername))")\(storage.chatTitle.isEmpty ? "" : " → \(storage.chatTitle)")"
                        : "Telegram Vault Ready\(storage.botUsername.isEmpty ? "" : " (@\(storage.botUsername))")")
                     : (isKo ? "내 비공개 텔레그램 채널을 영구 파일 저장소로 사용" : "Use your private Telegram channel as permanent chunked storage"))
                    .font(.callout.weight(.semibold))
                Text(isKo
                     ? "Mac이 꺼져도 언제든 다른 기기에서 복원 가능 · 18MB 자동 분할(SHA-256 무결성) · 선택적 AES-256 암호화"
                     : "Stays downloadable even when this Mac sleeps · 18 MiB auto-chunking with SHA-256 verification · Optional AES-256-GCM")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(isKo ? "매니페스트 불러오기…" : "Import Manifest…") {
                chooseManifestToImport()
            }
            .controlSize(.small)

            Button(showSetupPanel ? (isKo ? "설정 닫기" : "Hide Setup") : (isKo ? "봇 설정" : "Bot Setup")) {
                showSetupPanel.toggle()
            }
            .controlSize(.small)
        }
    }

    private var setupPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isKo
                 ? "1) Telegram @BotFather에서 봇 생성 후 Token 입력 → 2) 비공개 채널을 만들고 봇을 관리자로 추가 → 3) 채널에 아무 글이나 1개 보낸 뒤 ‘채널 자동 감지’ 클릭"
                 : "1) Create a bot via @BotFather & paste token → 2) Add bot as admin in a private channel → 3) Post 1 message & click Auto-Detect")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                SecureField(
                    storage.hasSavedToken
                        ? (isKo ? "보안 저장됨 (변경 시 새 Bot Token 입력)" : "Saved encrypted (enter new token to replace)")
                        : "123456789:AAH...",
                    text: $tokenInput
                )
                .textFieldStyle(.roundedBorder)

                Button(isKo ? "토큰 저장" : "Save Token") {
                    if storage.saveBotToken(tokenInput) {
                        tokenInput = ""
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if storage.hasSavedToken {
                    Button(isKo ? "삭제" : "Clear") {
                        storage.clearBotToken()
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                TextField(isKo ? "저장 채널/채팅 ID (예: -1001234567890)" : "Channel/Chat ID (e.g. -1001234567890)", text: $storage.chatID)
                    .textFieldStyle(.roundedBorder)

                Button(storage.isDetectingChats ? (isKo ? "감지 중…" : "Detecting…") : (isKo ? "채널 자동 감지" : "Auto-Detect")) {
                    storage.detectChatsFromUpdates()
                }
                .controlSize(.small)
                .disabled(!storage.hasSavedToken || storage.isDetectingChats)

                Button(storage.isTestingConnection ? (isKo ? "확인 중…" : "Testing…") : (isKo ? "연결 테스트" : "Test")) {
                    storage.testConnection()
                }
                .controlSize(.small)
                .disabled(!storage.hasSavedToken || storage.isTestingConnection)
            }

            if !storage.detectedChats.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isKo ? "감지된 채널/채팅 (클릭해 선택):" : "Detected chats (click to select):")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach(storage.detectedChats.prefix(5)) { chat in
                        Button {
                            storage.selectDetectedChat(chat)
                        } label: {
                            HStack {
                                Image(systemName: storage.chatID == chat.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(storage.chatID == chat.id ? Color.accentColor : .secondary)
                                Text(chat.displayLabel)
                                    .font(.caption)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 12) {
                Toggle(strings.telegramEncryptToggle, isOn: $storage.encryptByDefault)
                    .font(.caption)
                Spacer()
                HStack(spacing: 6) {
                    Text(isKo ? "분할 크기" : "Chunk")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $storage.chunkSizeMB) {
                        ForEach([8, 12, 16, 18], id: \.self) { mb in
                            Text("\(mb) MB").tag(mb)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 82)
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var uploadDropZone: some View {
        VStack(alignment: .leading, spacing: 8) {
            if storage.encryptByDefault {
                SecureField(
                    isKo ? "AES-256 암호화 비밀번호 입력 (복원 시 필요 · 텔레그램에 저장되지 않음)" : "AES-256 passphrase (needed to decrypt; never sent to Telegram)",
                    text: $passphraseInput
                )
                .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 8) {
                Image(systemName: "paperplane.fill")
                    .foregroundStyle(Color.accentColor)
                Text(isKo
                     ? "파일이나 폴더를 여기에 끌어놓거나 선택하면 18MB 단위로 분할해 내 텔레그램 채널에 영구 백업합니다."
                     : "Drop any file or folder here (or click Upload) to split into 18 MiB chunks and store on Telegram.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(isKo ? "파일 올리기…" : "Upload File…") {
                    chooseFileToUpload()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(storage.activeTransfer != nil || (storage.encryptByDefault && passphraseInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(Color.accentColor.opacity(0.45))
            )
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard storage.activeTransfer == nil, let first = providers.first else { return false }
                let pass = storage.encryptByDefault ? passphraseInput : nil
                if storage.encryptByDefault && (pass?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                    return false
                }
                _ = first.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    DispatchQueue.main.async {
                        storage.uploadFile(url: url, passphrase: pass)
                    }
                }
                return true
            }
        }
    }

    private var vaultItemsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isKo ? "텔레그램 보관 파일 (\(storage.items.count))" : "Stored on Telegram (\(storage.items.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(storage.items.prefix(12)) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.encrypted ? "lock.doc.fill" : "doc.fill")
                        .foregroundStyle(item.encrypted ? Color.purple : Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.fileName)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(item.formattedSize)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if item.chunks.count > 1 {
                                Text(isKo ? "\(item.chunks.count)조각" : "\(item.chunks.count) parts")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                            if item.encrypted {
                                Text("AES-256")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.purple.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.purple)
                            }
                        }
                        Text(item.uploadedAt, style: .date)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()

                    Button(isKo ? "내려받기" : "Restore") {
                        if item.encrypted {
                            downloadPassphrase = ""
                            downloadPromptItem = item
                        } else {
                            chooseFolderAndDownload(item: item, passphrase: nil)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(storage.activeTransfer != nil)

                    Button(isKo ? "매니페스트" : "Manifest") {
                        storage.exportManifest(item)
                    }
                    .controlSize(.small)

                    Button {
                        pendingDeleteItem = item
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help(isKo ? "목록 및 텔레그램 메시지 삭제" : "Delete from list and Telegram")
                }
                .padding(8)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func chooseFileToUpload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let pass = storage.encryptByDefault ? passphraseInput : nil
            storage.uploadFile(url: url, passphrase: pass)
        }
    }

    private func chooseFolderAndDownload(item: TelegramStorageManifest, passphrase: String?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = isKo ? "여기에 복원" : "Restore Here"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let dir = panel.url {
            storage.downloadItem(item, toDirectory: dir, passphrase: passphrase)
        }
    }

    private func chooseManifestToImport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            storage.importManifestFile(url: url)
        }
    }
}
