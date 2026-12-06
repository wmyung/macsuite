// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// RaiDrive-style Multi-Account Google Drive local mount Settings page.
struct CloudDriveMountSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = CloudDriveMountService.shared

    @State private var displayName: String = ""
    @State private var readOnly: Bool = false
    @State private var cacheMode: CloudDriveCacheMode = .full
    @State private var autoMount: Bool = true
    @State private var sharedWithMe: Bool = false
    @State private var teamDriveID: String = ""
    @State private var showAdvancedOAuth: Bool = false
    @State private var customClientID: String = ""
    @State private var customClientSecret: String = ""
    @State private var copiedBrewCmd: Bool = false
    @State private var copiedPathAccountID: UUID?
    @State private var pendingRemovalAccount: CloudDriveAccount?
    @State private var editingAccountID: UUID?
    @State private var editDraftName: String = ""
    @State private var editDraftTeamDriveID: String = ""

    private var strings: CloudDriveMountStrings { FeatureStrings.cloudDriveMount(l10n.language) }
    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(strings.pageTitle).font(.title2.bold())
                        Text(strings.hubDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Button(isKo ? "사이드바용 위치 보기" : "Reveal for Sidebar") {
                            service.revealMountsRootInFinder()
                        }
                        .controlSize(.small)
                        .help(isKo
                              ? "Finder에서 CloudDrives 폴더를 선택해 엽니다. ⌃⌘T를 누르거나 사이드바 즐겨찾기로 드래그해 고정하세요."
                              : "Reveals ~/CloudDrives in Finder. Press ⌃⌘T or drag it to Finder Sidebar Favorites.")

                        Button(strings.openDrivesFolderButton) {
                            service.openMountsRootInFinder()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                if let err = service.errorMessage {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                } else if let msg = service.statusMessage {
                    HStack(spacing: 10) {
                        Label(msg, systemImage: "info.circle.fill")
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        if let url = service.lastMountedURL {
                            Button(isKo ? "Finder로 열기" : "Open in Finder") {
                                service.openURLInFinder(url)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                accountsListCard
                addAccountCard
                engineStatusCard

                Text(strings.securityNote)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshEnvironment()
        }
        .onChange(of: service.lastAddedAccountID) { _, newID in
            guard newID != nil else { return }
            displayName = ""
            teamDriveID = ""
            customClientID = ""
            customClientSecret = ""
        }
        .onDisappear {
            customClientSecret = ""
        }
    }

    // MARK: - Connected Accounts Card

    private var accountsListCard: some View {
        SettingsCard(title: strings.accountsSection) {
            if service.accounts.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.plus")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(isKo
                         ? "연결된 Google Drive 계정이 없습니다. 아래에서 여러 Google 계정을 추가하면 ~/CloudDrives 아래에 각각 로컬 드라이브로 마운트됩니다."
                         : "No Google Drive accounts added yet. Add multiple Google accounts below to mount each as a native Finder drive under ~/CloudDrives.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 10) {
                    ForEach(service.accounts) { account in
                        accountRow(account)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    Toggle(isKo ? "연결 시 Finder 자동 열기" : "Open Finder on Connect", isOn: $service.openFinderOnConnect)
                    Toggle(isKo ? "바탕화면에 바로가기 표시" : "Show Desktop Shortcuts", isOn: $service.showDesktopShortcuts)
                }
                .font(.caption)

                Text(isKo
                     ? "팁: 연결된 드라이브는 상단 메뉴바 MacSuite 패널에서도 바로 열 수 있습니다. Finder 사이드바에 고정하려면 ‘사이드바용 위치 보기’ 클릭 후 ⌃⌘T를 누르세요."
                     : "Tip: Open connected drives anytime from the MacSuite menu bar panel, or click ‘Reveal for Sidebar’ and press ⌃⌘T in Finder to pin ~/CloudDrives.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func accountRow(_ account: CloudDriveAccount) -> some View {
        let state = service.states[account.id] ?? .disconnected
        let quota = service.quotas[account.id]
        let liveFolder = service.activeMountPoints[account.id]?.lastPathComponent ?? account.mountFolderName
        let mountPreview = "~/\(CloudDriveMountSupport.defaultMountsFolderName)/\(liveFolder)"
        let isEditing = (editingAccountID == account.id)
        let isReauthing = (service.isAuthorizing && service.reauthorizingAccountID == account.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor(state))
                    .frame(width: 9, height: 9)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.callout.weight(.semibold))
                        if account.readOnly {
                            pillBadge(isKo ? "읽기 전용" : "Read-Only", tint: .orange)
                        }
                        if account.autoMount {
                            pillBadge(isKo ? "자동 연결" : "Auto", tint: .accentColor)
                        }
                        if account.sharedWithMe {
                            pillBadge(isKo ? "공유 문서함" : "Shared", tint: .purple)
                        }
                    }
                    HStack(spacing: 5) {
                        Button {
                            if state.isMounted {
                                service.openAccountInFinder(account)
                            } else {
                                service.openMountsRootInFinder()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "folder")
                                    .font(.system(size: 10))
                                Text(mountPreview)
                                    .underline(state.isMounted)
                            }
                            .font(.caption)
                            .foregroundStyle(state.isMounted ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isKo ? "클릭해 Finder에서 열기" : "Click to open in Finder")

                        Button {
                            _ = service.copyMountPathToClipboard(for: account)
                            copiedPathAccountID = account.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                if copiedPathAccountID == account.id {
                                    copiedPathAccountID = nil
                                }
                            }
                        } label: {
                            Image(systemName: copiedPathAccountID == account.id ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5))
                                .foregroundStyle(copiedPathAccountID == account.id ? Color.green : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isKo ? "전체 경로 복사" : "Copy full path")

                        Text("· \(statusLabel(state))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    if state.isMounted {
                        Button(isKo ? "Finder 열기" : "Open") {
                            service.openAccountInFinder(account)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button(isKo ? "연결 해제" : "Unmount") {
                            service.unmount(accountID: account.id)
                        }
                        .controlSize(.small)
                    } else if state.isBusy || isReauthing {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(isKo ? "연결" : "Mount") {
                            service.mount(accountID: account.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Button {
                        if isEditing {
                            editingAccountID = nil
                        } else {
                            editingAccountID = account.id
                            editDraftName = account.displayName
                            editDraftTeamDriveID = account.teamDriveID
                        }
                    } label: {
                        Image(systemName: isEditing ? "chevron.up.circle.fill" : "slider.horizontal.3")
                            .foregroundStyle(isEditing ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(isKo ? "드라이브 설정 편집" : "Edit Drive Options")

                    Button {
                        pendingRemovalAccount = account
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(isKo ? "계정 삭제" : "Remove Account")
                    .confirmationDialog(
                        isKo ? "‘\(account.displayName)’ 계정을 연결 목록에서 삭제할까요?" : "Remove ‘\(account.displayName)’ from Cloud Drives?",
                        isPresented: Binding(
                            get: { pendingRemovalAccount?.id == account.id },
                            set: { if !$0 { pendingRemovalAccount = nil } }
                        ),
                        titleVisibility: .visible
                    ) {
                        Button(isKo ? "연결 해제 및 계정 삭제" : "Unmount & Remove", role: .destructive) {
                            service.removeAccount(accountID: account.id)
                            pendingRemovalAccount = nil
                        }
                        Button(isKo ? "취소" : "Cancel", role: .cancel) {
                            pendingRemovalAccount = nil
                        }
                    } message: {
                        Text(isKo
                             ? "Google Drive 원본 파일은 삭제되지 않으며, MacSuite의 마운트 연결과 로컬 인증 정보만 제거됩니다."
                             : "Your Google Drive files are untouched. Only the local mount entry and MacSuite OAuth token are removed.")
                    }
                }
            }

            if let quota, !quota.summary(korean: isKo).isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if let frac = quota.usedFraction {
                        ProgressView(value: frac)
                            .progressViewStyle(.linear)
                            .tint(frac > 0.9 ? .red : .accentColor)
                    }
                    Text(quota.summary(korean: isKo))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if case .error(let msg, let needsReauth) = state {
                HStack(alignment: .center, spacing: 8) {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if needsReauth {
                        Button(isKo ? "Google 재인증" : "Re-authenticate") {
                            service.reauthorizeAccount(accountID: account.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(service.isAuthorizing)
                    }
                }
            }

            if isEditing {
                Divider()
                accountOptionsEditor(account)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func accountOptionsEditor(_ account: CloudDriveAccount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(strings.displayNameLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                TextField("", text: $editDraftName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 190)
                Button(isKo ? "이름 적용" : "Apply") {
                    var updated = account
                    updated.displayName = editDraftName
                    updated.teamDriveID = editDraftTeamDriveID
                    service.updateAccount(updated)
                }
                .controlSize(.small)
                .disabled(editDraftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                Text(strings.cacheModeLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { account.cacheMode },
                    set: { newVal in
                        var updated = account
                        updated.cacheMode = newVal
                        service.updateAccount(updated)
                    }
                )) {
                    ForEach(CloudDriveCacheMode.allCases) { m in
                        Text(m.label(korean: isKo)).tag(m)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 210)
            }

            HStack(spacing: 14) {
                Toggle(isKo ? "읽기 전용" : "Read-Only", isOn: Binding(
                    get: { account.readOnly },
                    set: { newVal in
                        var updated = account
                        updated.readOnly = newVal
                        service.updateAccount(updated)
                    }
                ))
                Toggle(isKo ? "자동 연결" : "Auto-Mount", isOn: Binding(
                    get: { account.autoMount },
                    set: { newVal in
                        var updated = account
                        updated.autoMount = newVal
                        service.updateAccount(updated)
                    }
                ))
                Toggle(isKo ? "공유 문서함" : "Shared", isOn: Binding(
                    get: { account.sharedWithMe },
                    set: { newVal in
                        var updated = account
                        updated.sharedWithMe = newVal
                        service.updateAccount(updated)
                    }
                ))
            }
            .font(.caption)

            HStack(spacing: 8) {
                Button(isKo ? "Google 재인증" : "Re-authenticate") {
                    service.reauthorizeAccount(accountID: account.id)
                }
                .controlSize(.small)
                .disabled(service.isAuthorizing)

                Button(isKo ? "용량 새로고침" : "Refresh Quota") {
                    service.refreshQuota(accountID: account.id)
                }
                .controlSize(.small)

                Button(isKo ? "캐시 비우기" : "Clear Cache") {
                    service.clearAccountCache(accountID: account.id)
                }
                .controlSize(.small)
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Add New Google Drive Account Card

    private var addAccountCard: some View {
        SettingsCard(title: strings.addAccountSection) {
            SettingsRow(
                symbol: "externaldrive",
                title: strings.displayNameLabel,
                caption: isKo
                    ? "Finder의 ~/CloudDrives/ 아래에 표시될 드라이브 이름입니다. (예: 개인 구글드라이브, 연구실)"
                    : "Drive folder name shown in Finder under ~/CloudDrives/ (e.g. Personal Drive, Work Drive)."
            ) {
                TextField(isKo ? "예: 개인 구글드라이브" : "e.g. Personal Drive", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "internaldrive",
                title: strings.cacheModeLabel,
                caption: isKo
                    ? "전체 캐시(4GB 상한 · 디스크 NFS 핸들 캐시)는 영상·MP3·PDF·오피스 편집 호환성이 가장 높습니다."
                    : "Full cache (4 GB cap + disk NFS handle cache) gives best compatibility for media, PDFs, and apps."
            ) {
                Picker("", selection: $cacheMode) {
                    ForEach(CloudDriveCacheMode.allCases) { m in
                        Text(m.label(korean: isKo)).tag(m)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }

            SettingsRow(
                symbol: "lock",
                title: strings.readOnlyLabel,
                caption: isKo
                    ? "실수로 클라우드 파일을 삭제하거나 덮어쓰지 않도록 읽기 전용으로 마운트합니다."
                    : "Prevents accidental edits or deletions on Google Drive."
            ) {
                Toggle("", isOn: $readOnly)
                    .labelsHidden()
            }

            SettingsRow(
                symbol: "bolt.horizontal",
                title: strings.autoMountLabel,
                caption: isKo
                    ? "MacSuite 실행 시 이 Google Drive를 자동으로 연결합니다."
                    : "Automatically mounts this Google Drive whenever MacSuite starts."
            ) {
                Toggle("", isOn: $autoMount)
                    .labelsHidden()
            }

            SettingsRow(
                symbol: "person.2",
                title: strings.sharedWithMeLabel,
                caption: isKo
                    ? "내 드라이브 대신 ‘나와 공유된 문서함’을 마운트합니다."
                    : "Mounts Google Drive’s ‘Shared with me’ view instead of My Drive."
            ) {
                Toggle("", isOn: $sharedWithMe)
                    .labelsHidden()
            }

            SettingsRow(
                symbol: "building.2",
                title: strings.teamDriveLabel,
                caption: isKo
                    ? "Google Workspace 공유 드라이브를 마운트할 때만 ID를 입력하세요."
                    : "Optional: enter a Google Workspace Shared Drive ID."
            ) {
                TextField(isKo ? "비우면 내 드라이브" : "Empty = My Drive", text: $teamDriveID)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }

            DisclosureGroup(
                isKo ? "고급: 개인 Google OAuth Client ID/Secret (선택)" : "Advanced: Custom Google OAuth Client ID/Secret (Optional)",
                isExpanded: $showAdvancedOAuth
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isKo
                         ? "대용량 전송이 잦을 때 개인 Google Cloud OAuth ID를 넣으면 공유 한도 제한을 피할 수 있습니다. (암호화된 rclone.conf 및 Keychain에만 저장)"
                         : "Optional custom Google Cloud OAuth credentials avoid shared rate limits (stored encrypted inside rclone.conf & Keychain only).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("Client ID", text: $customClientID)
                            .textFieldStyle(.roundedBorder)
                        SecureField("Client Secret", text: $customClientSecret)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)

            Divider()

            HStack {
                if service.isAuthorizing {
                    ProgressView().controlSize(.small)
                    Text(isKo ? "브라우저에서 Google 로그인 대기 중…" : "Waiting for Google browser sign-in…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(isKo ? "취소" : "Cancel") {
                        service.cancelAuthorization()
                    }
                    .controlSize(.small)
                } else {
                    Spacer()
                    Button(strings.addAccountButton) {
                        let secretCopy = customClientSecret
                        customClientSecret = ""
                        service.addGoogleDriveAccount(
                            displayName: displayName,
                            readOnly: readOnly,
                            cacheMode: cacheMode,
                            autoMount: autoMount,
                            sharedWithMe: sharedWithMe,
                            teamDriveID: teamDriveID,
                            customClientID: customClientID,
                            customClientSecret: secretCopy
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.rclonePath == nil || service.isInstallingRclone)
                }
            }
        }
    }

    // MARK: - Engine Status Card

    private var engineStatusCard: some View {
        SettingsCard(title: strings.engineSection) {
            HStack(spacing: 8) {
                Circle()
                    .fill(service.rclonePath != nil ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.rclonePath != nil
                         ? (isKo ? "rclone + macOS 내장 NFS 엔진 준비됨 (절전/네트워크 자동 복구 활성)" : "rclone + macOS native NFS engine ready (wake & network auto-recovery active)")
                         : (isKo ? "rclone 설치 필요 (macFUSE·Homebrew 불필요)" : "rclone required (no macFUSE or Homebrew needed)"))
                        .font(.callout.weight(.medium))
                    if let path = service.rclonePath {
                        let ver = service.rcloneVersion.map { " · \($0)" } ?? ""
                        Text("\(path)\(ver)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(isKo
                             ? "‘자동 설치’를 누르면 공식 rclone 바이너리를 SHA-256 검증 후 안전하게 설치합니다. (또는 `brew install rclone`)"
                             : "Click ‘Install Automatically’ to fetch & SHA-256 verify official rclone (or run `brew install rclone`).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if service.rclonePath == nil {
                    if service.isInstallingRclone {
                        ProgressView().controlSize(.small)
                    } else {
                        HStack(spacing: 6) {
                            Button(isKo ? "rclone 자동 설치" : "Install Automatically") {
                                service.installRcloneAutomatically()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button(copiedBrewCmd ? (isKo ? "복사됨" : "Copied") : (isKo ? "brew 복사" : "Copy brew")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("brew install rclone", forType: .string)
                                copiedBrewCmd = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedBrewCmd = false }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func pillBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func statusColor(_ state: CloudDriveConnectionState) -> Color {
        switch state {
        case .connected: return .green
        case .connecting, .reconnecting, .unmounting: return .accentColor
        case .disconnected: return .secondary.opacity(0.45)
        case .error: return .orange
        }
    }

    private func statusLabel(_ state: CloudDriveConnectionState) -> String {
        switch state {
        case .connected: return isKo ? "연결됨" : "Mounted"
        case .connecting: return isKo ? "연결 중…" : "Mounting…"
        case .reconnecting(let attempt, let maxAttempts):
            return isKo ? "재연결 중… (\(attempt)/\(maxAttempts))" : "Reconnecting… (\(attempt)/\(maxAttempts))"
        case .unmounting: return isKo ? "해제 중…" : "Unmounting…"
        case .disconnected: return isKo ? "연결 끊김" : "Disconnected"
        case .error(_, let needsReauth):
            return needsReauth ? (isKo ? "재인증 필요" : "Re-auth needed") : (isKo ? "오류" : "Error")
        }
    }
}
