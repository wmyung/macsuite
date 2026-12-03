// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bandizip / Keka-grade Archive Manager workspace embedded inside `PDFFileToolsSettings`.
struct ArchiveManagerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var archiveService = ArchiveManagerService.shared
    @ObservedObject private var pdfService = PDFFileToolsService.shared

    let strings: PDFFileToolsStrings
    let onShareTailscale: (String) -> Void

    // Compress state
    @State private var compressURLs: [URL] = []
    @State private var archiveName: String = ""
    @State private var format: ArchiveFormat = .zip
    @State private var level: ArchiveCompressionLevel = .normal
    @State private var password: String = ""
    @State private var passwordConfirm: String = ""
    @State private var showPassword: Bool = false
    @State private var encryptFilenames: Bool = false
    @State private var splitSize: ArchiveSplitVolumeSize = .none
    @State private var excludeMacOSJunk: Bool = true
    @State private var individualArchives: Bool = false
    @State private var saveBesideSource: Bool = true
    @State private var isDropCompressTargeted: Bool = false

    // Preview & Extract state
    @State private var previewURL: URL?
    @State private var extractPassword: String = ""
    @State private var entrySearchQuery: String = ""
    @State private var selectedEntryPaths: Set<String> = []
    @State private var isDropExtractTargeted: Bool = false
    @State private var copiedBrewHint: Bool = false

    private var isKo: Bool { l10n.language == .ko }

    private var passwordsMismatch: Bool {
        !password.isEmpty && password != passwordConfirm
    }

    private var formatNeedsSevenZip: Bool {
        format == .sevenZ && !archiveService.tools.hasSevenZip
    }

    private var filteredEntries: [ArchiveEntry] {
        guard let info = archiveService.inspectedArchive else { return [] }
        let q = entrySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return info.entries }
        return info.entries.filter { $0.path.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            extractPreviewCard
            compressCard
            engineStatusCard
            archiveStatusBanner
            recentArchivesCard
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            archiveService.refreshTools()
            applyPendingStageRequest()
        }
        .onChange(of: archiveService.pendingStageRequest?.id) { _, _ in
            applyPendingStageRequest()
        }
        .onDisappear {
            password = ""
            passwordConfirm = ""
            extractPassword = ""
        }
    }

    private func applyPendingStageRequest() {
        guard let req = archiveService.pendingStageRequest else { return }
        archiveService.pendingStageRequest = nil
        switch req.kind {
        case .compress:
            compressURLs = req.urls
            archiveName = ""
        case .preview:
            if let first = req.urls.first {
                openArchiveForPreview(first)
            }
        }
    }

    // MARK: - Preview & Extract Card

    private var extractPreviewCard: some View {
        SettingsCard(title: strings.archiveExtractSection) {
            archiveDropZone(
                hint: isKo
                    ? "ZIP · 7Z · RAR · TAR.GZ · TAR.XZ · TAR.ZST 등 압축 파일을 끌어다 놓거나 열기를 누르세요"
                    : "Drop any ZIP, 7Z, RAR, TAR.GZ, TAR.XZ, TAR.ZST archive here or click Open",
                isTargeted: $isDropExtractTargeted
            ) { dropped in
                if let first = dropped.first(where: { ArchiveExtensions.isArchiveURL($0) }) ?? dropped.first {
                    openArchiveForPreview(first)
                }
            }

            HStack(spacing: 8) {
                Button(isKo ? "압축 파일 열기…" : "Open Archive…") {
                    pickItems(allowDirs: false, multiple: false) { urls in
                        if let first = urls.first {
                            openArchiveForPreview(first)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(archiveService.isBusy)

                if previewURL != nil {
                    Button(isKo ? "닫기" : "Close") {
                        previewURL = nil
                        selectedEntryPaths.removeAll()
                        extractPassword = ""
                        entrySearchQuery = ""
                    }
                    .disabled(archiveService.isBusy)
                }
                Spacer()
            }

            if let url = previewURL {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "archivebox.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(url.lastPathComponent)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if let info = archiveService.inspectedArchive, info.archiveURL == url {
                            badgePill(info.formatLabel, tint: .accentColor)
                            if info.isEncrypted {
                                badgePill(info.usesAES ? "AES-256" : (isKo ? "암호 보호" : "Encrypted"), tint: .orange)
                            }
                            if info.needsCP949 {
                                badgePill(isKo ? "CP949 한글 복구" : "CP949 Repaired", tint: .green)
                            }
                        }
                    }

                    if let info = archiveService.inspectedArchive, info.archiveURL == url {
                        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(min(info.totalUncompressedSize, UInt64(Int64.max))), countStyle: .file)
                        Text(isKo
                             ? "총 \(info.entries.count)개 항목 · 해제 후 예상 크기 \(sizeStr)"
                             : "\(info.entries.count) entries · Uncompressed size \(sizeStr)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if info.isEncrypted {
                            HStack(spacing: 8) {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(.orange)
                                SecureField(isKo ? "압축 해제 암호 입력" : "Archive password", text: $extractPassword)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 240)
                                Button(isKo ? "목록 다시 읽기" : "Unlock List") {
                                    inspectLoadedArchive(url)
                                }
                                .controlSize(.small)
                                .disabled(archiveService.isBusy || extractPassword.isEmpty)
                            }
                        }

                        if !info.entries.isEmpty {
                            HStack(spacing: 8) {
                                TextField(isKo ? "파일명 검색…" : "Filter entries…", text: $entrySearchQuery)
                                    .textFieldStyle(.roundedBorder)
                                Button(isKo ? "전체 선택" : "Select All") {
                                    selectedEntryPaths = Set(filteredEntries.filter { !$0.isDirectory }.map(\.path))
                                }
                                .controlSize(.small)
                                Button(isKo ? "선택 해제" : "Clear") {
                                    selectedEntryPaths.removeAll()
                                }
                                .controlSize(.small)
                                .disabled(selectedEntryPaths.isEmpty)
                            }

                            let visible = Array(filteredEntries.prefix(300))
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 3) {
                                    ForEach(visible) { entry in
                                        HStack(spacing: 6) {
                                            if !entry.isDirectory {
                                                Button {
                                                    if selectedEntryPaths.contains(entry.path) {
                                                        selectedEntryPaths.remove(entry.path)
                                                    } else {
                                                        selectedEntryPaths.insert(entry.path)
                                                    }
                                                } label: {
                                                    Image(systemName: selectedEntryPaths.contains(entry.path)
                                                          ? "checkmark.square.fill" : "square")
                                                        .foregroundStyle(selectedEntryPaths.contains(entry.path)
                                                                         ? Color.accentColor : Color.secondary)
                                                }
                                                .buttonStyle(.plain)
                                            } else {
                                                Image(systemName: "folder.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .frame(width: 14)
                                            }

                                            Text(entry.path)
                                                .font(.system(size: 11.5, design: .monospaced))
                                                .lineLimit(1)
                                                .truncationMode(.middle)

                                            Spacer(minLength: 8)

                                            if entry.isEncrypted {
                                                Image(systemName: "lock.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(.orange)
                                            }
                                            if !entry.isDirectory {
                                                Text(ByteCountFormatter.string(
                                                    fromByteCount: Int64(min(entry.uncompressedSize, UInt64(Int64.max))),
                                                    countStyle: .file
                                                ))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                            }
                                        }
                                        .padding(.vertical, 2)
                                        .padding(.horizontal, 6)
                                        .background(
                                            selectedEntryPaths.contains(entry.path)
                                                ? Color.accentColor.opacity(0.08)
                                                : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 4)
                                        )
                                    }
                                    if filteredEntries.count > visible.count {
                                        Text(isKo
                                             ? "외 \(filteredEntries.count - visible.count)개 항목 더 있음 (검색으로 좁혀 보세요)"
                                             : "+ \(filteredEntries.count - visible.count) more entries (use filter to narrow)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .padding(.top, 4)
                                    }
                                }
                                .padding(6)
                            }
                            .frame(maxHeight: 200)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    HStack(spacing: 8) {
                        Button(isKo ? "스마트 압축 풀기" : "Smart Extract") {
                            runExtract(url: url, mode: .smartAuto, toOutputFolder: false, selective: false)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(archiveService.isBusy)

                        Button(isKo ? "여기에 풀기" : "Extract Here") {
                            runExtract(url: url, mode: .here, toOutputFolder: false, selective: false)
                        }
                        .disabled(archiveService.isBusy)

                        Button(isKo ? "저장 폴더에 풀기" : "Extract to Output") {
                            runExtract(url: url, mode: .smartAuto, toOutputFolder: true, selective: false)
                        }
                        .disabled(archiveService.isBusy)

                        if !selectedEntryPaths.isEmpty {
                            Button(isKo ? "선택 \(selectedEntryPaths.count)개만 풀기" : "Extract \(selectedEntryPaths.count) Selected") {
                                runExtract(url: url, mode: .here, toOutputFolder: false, selective: true)
                            }
                            .disabled(archiveService.isBusy)
                        }

                        Spacer()

                        Button(isKo ? "무결성 검사" : "Test") {
                            let pwd = extractPassword.isEmpty ? nil : extractPassword
                            archiveService.testArchive(at: url, password: pwd)
                        }
                        .disabled(archiveService.isBusy)
                    }
                }
            }
        }
    }

    // MARK: - Compress Card

    private var compressCard: some View {
        SettingsCard(title: strings.archiveCompressSection) {
            archiveDropZone(
                hint: isKo
                    ? "압축할 파일이나 폴더를 여러 개 끌어다 놓거나 아래 버튼으로 선택하세요"
                    : "Drop files or folders here to compress, or choose them below",
                isTargeted: $isDropCompressTargeted
            ) { dropped in
                appendUnique(dropped, to: &compressURLs)
            }

            HStack(spacing: 8) {
                Button(isKo ? "파일 · 폴더 추가…" : "Add Files / Folders…") {
                    pickItems(allowDirs: true, multiple: true) { appendUnique($0, to: &compressURLs) }
                }
                .disabled(archiveService.isBusy)
                if !compressURLs.isEmpty {
                    Button(strings.clearListButton) {
                        compressURLs.removeAll()
                        archiveName = ""
                    }
                    .disabled(archiveService.isBusy)
                }
                Spacer()
                if !compressURLs.isEmpty {
                    Text(isKo ? "\(compressURLs.count)개 항목 선택됨" : "\(compressURLs.count) item(s) staged")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !compressURLs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(compressURLs, id: \.path) { url in
                        HStack(spacing: 6) {
                            Image(systemName: isDirectory(url) ? "folder.fill" : "doc.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(url.lastPathComponent)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                compressURLs.removeAll { $0.path == url.path }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    }
                }

                if !individualArchives {
                    HStack(spacing: 8) {
                        Text(isKo ? "압축 파일 이름" : "Archive name")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            isKo ? "비우면 첫 항목 이름으로 자동 지정" : "Auto-named if empty",
                            text: $archiveName
                        )
                        .textFieldStyle(.roundedBorder)
                        Text(".\(format.fileExtension)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            SettingsRow(
                symbol: "doc.zipper",
                title: strings.archiveFormatLabel,
                caption: formatCaption
            ) {
                Picker("", selection: $format) {
                    ForEach(ArchiveFormat.allCases) { fmt in
                        Text(fmt.shortLabel).tag(fmt)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            SettingsRow(
                symbol: "gauge.with.dots.needle.67percent",
                title: strings.archiveLevelLabel,
                caption: isKo ? "속도와 용량 균형을 선택합니다." : "Balance between compression speed and file size."
            ) {
                Picker("", selection: $level) {
                    ForEach(ArchiveCompressionLevel.allCases) { lvl in
                        Text(lvl.label(korean: isKo)).tag(lvl)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            if format.supportsPassword {
                SettingsRow(
                    symbol: "lock.shield",
                    title: strings.archivePasswordLabel,
                    caption: passwordEncryptionCaption
                ) {
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 6) {
                            Group {
                                if showPassword {
                                    TextField(isKo ? "암호 (선택)" : "Password (optional)", text: $password)
                                } else {
                                    SecureField(isKo ? "암호 (선택)" : "Password (optional)", text: $password)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                            }
                            .buttonStyle(.borderless)
                        }
                        if !password.isEmpty {
                            Group {
                                if showPassword {
                                    TextField(isKo ? "암호 확인" : "Confirm password", text: $passwordConfirm)
                                } else {
                                    SecureField(isKo ? "암호 확인" : "Confirm password", text: $passwordConfirm)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            if passwordsMismatch {
                                Text(isKo ? "암호가 서로 일치하지 않습니다." : "Passwords do not match.")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }
                        if format == .sevenZ && !password.isEmpty {
                            Toggle(isKo ? "파일 목록(헤더)도 암호화" : "Encrypt filenames (header)", isOn: $encryptFilenames)
                                .font(.caption)
                        }
                    }
                }
            }

            if format.supportsSplitVolumes {
                SettingsRow(
                    symbol: "rectangle.split.3x1",
                    title: strings.archiveSplitLabel,
                    caption: archiveService.tools.hasSevenZip
                        ? (isKo ? "대용량 파일을 지정 크기로 분할 저장합니다." : "Splits large archives into fixed-size volumes.")
                        : (isKo ? "분할 압축을 사용하려면 7zz(brew install sevenzip)가 필요합니다." : "Split volumes require 7zz (brew install sevenzip).")
                ) {
                    Picker("", selection: $splitSize) {
                        ForEach(ArchiveSplitVolumeSize.allCases) { size in
                            Text(size.label(korean: isKo)).tag(size)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(!archiveService.tools.hasSevenZip)
                }
            }

            SettingsRow(
                symbol: "sparkles",
                title: strings.archiveExcludeJunkLabel,
                caption: isKo
                    ? ".DS_Store, __MACOSX, ._*(AppleDouble) 파일을 자동으로 제외해 Windows에서도 깔끔하게 열립니다."
                    : "Excludes .DS_Store, __MACOSX, and ._* AppleDouble files for clean Windows compatibility."
            ) {
                Toggle("", isOn: $excludeMacOSJunk)
                    .labelsHidden()
            }

            SettingsRow(
                symbol: "square.stack.3d.up",
                title: strings.archiveIndividualLabel,
                caption: isKo
                    ? "여러 항목을 하나의 압축 파일이 아니라 각각 별도의 압축 파일로 만듭니다."
                    : "Creates a separate archive for each selected file or folder."
            ) {
                Toggle("", isOn: $individualArchives)
                    .labelsHidden()
            }

            Divider()

            HStack(spacing: 10) {
                Toggle(isKo ? "원본 파일 옆에 저장" : "Save beside source", isOn: $saveBesideSource)
                    .font(.caption)
                Spacer()
                if archiveService.isBusy {
                    Button(strings.cancelButton) {
                        archiveService.cancelCurrentOperation()
                    }
                }
                Button(isKo ? "압축 시작" : "Compress") {
                    runCompress()
                }
                .buttonStyle(.borderedProminent)
                .disabled(compressURLs.isEmpty || archiveService.isBusy || passwordsMismatch || formatNeedsSevenZip)
            }
        }
    }

    // MARK: - Engine Status & Recent

    private var engineStatusCard: some View {
        let tools = archiveService.tools
        return SettingsCard(title: strings.archiveEngineSection) {
            HStack(spacing: 6) {
                engineBadge("bsdtar (ZIP/TAR/CP949)", available: tools.bsdtarPath != nil)
                engineBadge("zip/unzip", available: tools.zipPath != nil && tools.unzipPath != nil)
                engineBadge("zstd", available: tools.zstdPath != nil)
                engineBadge("7zz (7Z·AES-256·RAR)", available: tools.hasSevenZip)
                engineBadge("unar", available: tools.hasUnar)
                Spacer()
            }
            if !tools.hasSevenZip {
                HStack(spacing: 8) {
                    Text(isKo
                         ? "기본 ZIP(암호 포함)·TAR.GZ·TAR.XZ·TAR.ZST·CP949 복구는 즉시 동작합니다. 7Z 생성·AES-256 ZIP 암호화·RAR5 해제는 `brew install sevenzip` 설치 시 자동 활성화됩니다."
                         : "ZIP (including encrypted), TAR.GZ/XZ/ZST, and CP949 repair work out of the box. Install 7zz (`brew install sevenzip`) to unlock 7Z creation, AES-256 ZIP, and RAR5.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(copiedBrewHint ? (isKo ? "복사됨" : "Copied") : (isKo ? "명령 복사" : "Copy cmd")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("brew install sevenzip", forType: .string)
                        copiedBrewHint = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedBrewHint = false }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var archiveStatusBanner: some View {
        if archiveService.isBusy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(archiveService.progressLabel)
                    .font(.callout)
                Spacer()
                Button(strings.cancelButton) {
                    archiveService.cancelCurrentOperation()
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if let err = archiveService.errorMessage {
            Label(err, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if let status = archiveService.statusMessage {
            Label(status, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var recentArchivesCard: some View {
        if !archiveService.recentResults.isEmpty {
            SettingsCard(title: strings.archiveRecentSection) {
                ForEach(archiveService.recentResults.prefix(6)) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "archivebox")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.summary)
                                .font(.callout)
                                .lineLimit(1)
                            if let first = item.outputPaths.first {
                                Text((first as NSString).abbreviatingWithTildeInPath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        if let first = item.outputPaths.first {
                            Button(strings.revealButton) {
                                NSWorkspace.shared.activateFileViewerSelecting(
                                    item.outputPaths.map { URL(fileURLWithPath: $0) }
                                )
                            }
                            .controlSize(.small)
                            if !isDirectory(URL(fileURLWithPath: first)) {
                                Button(strings.shareTailscaleButton) {
                                    onShareTailscale(first)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func openArchiveForPreview(_ url: URL) {
        previewURL = url
        selectedEntryPaths.removeAll()
        entrySearchQuery = ""
        extractPassword = ""
        inspectLoadedArchive(url)
    }

    private func inspectLoadedArchive(_ url: URL) {
        let pwd = extractPassword.isEmpty ? nil : extractPassword
        archiveService.inspectArchive(at: url, password: pwd)
    }

    private func runExtract(url: URL, mode: ArchiveExtractMode, toOutputFolder: Bool, selective: Bool) {
        let destDir: URL = {
            if toOutputFolder {
                return URL(fileURLWithPath: pdfService.outputDirectory, isDirectory: true)
            }
            let parent = url.deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path) {
                return parent
            }
            return URL(fileURLWithPath: pdfService.outputDirectory, isDirectory: true)
        }()
        let pwd = extractPassword.isEmpty ? nil : extractPassword
        let selected: [String]? = selective ? Array(selectedEntryPaths).sorted() : nil

        archiveService.extractArchive(
            at: url,
            destinationDirectory: destDir,
            mode: mode,
            password: pwd,
            selectedEntryPaths: selected,
            revealInFinder: true
        ) { result in
            if case .failure(.passwordRequired) = result {
                if let entered = archiveService.promptPasswordModal(for: url.lastPathComponent, isRetry: false) {
                    extractPassword = entered
                    runExtract(url: url, mode: mode, toOutputFolder: toOutputFolder, selective: selective)
                }
            } else if case .failure(.wrongPassword) = result {
                if let entered = archiveService.promptPasswordModal(for: url.lastPathComponent, isRetry: true) {
                    extractPassword = entered
                    runExtract(url: url, mode: mode, toOutputFolder: toOutputFolder, selective: selective)
                }
            }
        }
    }

    private func runCompress() {
        guard !compressURLs.isEmpty, !passwordsMismatch, !formatNeedsSevenZip else { return }
        let destDir: URL = {
            if saveBesideSource, let first = compressURLs.first {
                let parent = first.deletingLastPathComponent()
                if FileManager.default.isWritableFile(atPath: parent.path) {
                    return parent
                }
            }
            return URL(fileURLWithPath: pdfService.outputDirectory, isDirectory: true)
        }()
        let pwd: String? = (format.supportsPassword && !password.isEmpty) ? password : nil
        let options = ArchiveCompressOptions(
            format: format,
            level: level,
            excludeMacOSJunk: excludeMacOSJunk,
            splitSize: (format.supportsSplitVolumes && archiveService.tools.hasSevenZip) ? splitSize : .none,
            encryptFilenames: format == .sevenZ && encryptFilenames && pwd != nil,
            individualArchives: individualArchives,
            password: pwd
        )
        let customName = archiveName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Clear ephemeral password from view state immediately after dispatch.
        password = ""
        passwordConfirm = ""
        archiveService.compressItems(
            urls: compressURLs,
            destinationDirectory: destDir,
            archiveName: customName.isEmpty ? nil : customName,
            options: options,
            revealInFinder: true
        )
    }

    // MARK: - Helpers

    private var formatCaption: String {
        if format == .sevenZ && !archiveService.tools.hasSevenZip {
            return isKo
                ? "7Z 생성은 7zz(brew install sevenzip)가 필요합니다."
                : "7Z creation requires 7zz (brew install sevenzip)."
        }
        return isKo
            ? "ZIP은 모든 OS 호환, 7Z는 최고 압축률, TAR.ZST는 초고속 압축에 적합합니다."
            : "ZIP for universal compatibility, 7Z for maximum compression, TAR.ZST for speed."
    }

    private var passwordEncryptionCaption: String {
        if archiveService.tools.hasSevenZip {
            return format == .sevenZ
                ? (isKo ? "AES-256 암호화 (7zz) · 암호는 저장되지 않습니다." : "AES-256 encryption via 7zz. Password is never saved.")
                : (isKo ? "AES-256 ZIP 암호화 (7zz) · 암호는 저장되지 않습니다." : "AES-256 ZIP encryption via 7zz. Password is never saved.")
        }
        return isKo
            ? "ZipCrypto 암호화 (macOS 내장) · AES-256은 `brew install sevenzip`으로 활성화됩니다."
            : "ZipCrypto encryption (macOS built-in). Install 7zz for AES-256."
    }

    private func badgePill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func engineBadge(_ label: String, available: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(available ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(available ? .primary : .secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.08), in: Capsule())
    }

    private func archiveDropZone(
        hint: String,
        isTargeted: Binding<Bool>,
        onDropURLs: @escaping ([URL]) -> Void
    ) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(
                isTargeted.wrappedValue ? Color.accentColor : Color.secondary.opacity(0.35),
                style: StrokeStyle(lineWidth: isTargeted.wrappedValue ? 2 : 1.2, dash: [5, 4])
            )
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isTargeted.wrappedValue ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.04))
            )
            .frame(minHeight: 62)
            .overlay {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc")
                        .foregroundStyle(isTargeted.wrappedValue ? Color.accentColor : Color.secondary)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
            }
            .onDrop(of: [.fileURL], isTargeted: isTargeted) { providers in
                var collected: [URL] = []
                let group = DispatchGroup()
                for provider in providers {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        defer { group.leave() }
                        if let data = item as? Data,
                           let url = URL(dataRepresentation: data, relativeTo: nil) {
                            DispatchQueue.main.async { collected.append(url) }
                        } else if let url = item as? URL {
                            DispatchQueue.main.async { collected.append(url) }
                        }
                    }
                }
                group.notify(queue: .main) {
                    if !collected.isEmpty { onDropURLs(collected) }
                }
                return true
            }
    }

    private func pickItems(allowDirs: Bool, multiple: Bool, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowDirs
        panel.allowsMultipleSelection = multiple
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            completion(panel.urls)
        }
    }

    private func appendUnique(_ urls: [URL], to list: inout [URL]) {
        for url in urls where !list.contains(where: { $0.path == url.path }) {
            list.append(url)
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
