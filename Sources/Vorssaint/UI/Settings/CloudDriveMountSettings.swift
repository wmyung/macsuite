// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Unified Cloud & Network Drive Settings page:
/// - Official Google Drive for Desktop quick hub (recommended for <=4 Google accounts)
/// - Native macOS SMB (Tailscale Mac/NAS -> `/Volumes`)
/// - Multi-protocol rclone local NFS mounts: SFTP (Mac Pro/VM/servers), WebDAV (NAS/cloud), S3 (Cloudflare R2/AWS/MinIO), and Google Drive (with reusable personal OAuth defaults).
struct CloudDriveMountSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = CloudDriveMountService.shared
    @ObservedObject private var tailscale = TailscaleQuickService.shared

    @State private var selectedProvider: CloudDriveProvider = .smb

    // Shared / common draft fields
    @State private var displayName: String = ""
    @State private var readOnly: Bool = false
    @State private var cacheMode: CloudDriveCacheMode = .full
    @State private var autoMount: Bool = true

    // SMB draft fields
    @State private var smbHost: String = ""
    @State private var smbShare: String = ""
    @State private var smbUsername: String = ""

    // SFTP draft fields
    @State private var sftpHost: String = ""
    @State private var sftpPort: String = "22"
    @State private var sftpUsername: String = NSUserName()
    @State private var sftpKeyFile: String = "~/.ssh/id_ed25519"
    @State private var sftpPassword: String = ""
    @State private var sftpRemotePath: String = ""

    // WebDAV draft fields
    @State private var webdavURL: String = ""
    @State private var webdavVendor: CloudDriveWebDAVVendor = .other
    @State private var webdavUsername: String = ""
    @State private var webdavPassword: String = ""

    // S3 / Cloudflare R2 draft fields
    @State private var s3Provider: CloudDriveS3Provider = .cloudflare
    @State private var s3Endpoint: String = ""
    @State private var s3Region: String = "auto"
    @State private var s3Bucket: String = ""
    @State private var s3AccessKeyID: String = ""
    @State private var s3SecretAccessKey: String = ""

    // Google Drive draft fields
    @State private var sharedWithMe: Bool = false
    @State private var teamDriveID: String = ""
    @State private var showAdvancedOAuth: Bool = true
    @State private var customClientID: String = ""
    @State private var customClientSecret: String = ""

    // UI transient state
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
                headerBar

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

                officialGoogleDriveCard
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
            if customClientID.isEmpty && !service.savedGoogleClientID.isEmpty {
                customClientID = service.savedGoogleClientID
            }
        }
        .onChange(of: service.lastAddedAccountID) { _, newID in
            guard newID != nil else { return }
            clearDraftForms()
        }
        .onDisappear {
            sftpPassword = ""
            webdavPassword = ""
            s3AccessKeyID = ""
            s3SecretAccessKey = ""
            customClientSecret = ""
        }
    }

    private func clearDraftForms() {
        displayName = ""
        smbHost = ""
        smbShare = ""
        smbUsername = ""
        sftpHost = ""
        sftpPort = "22"
        sftpPassword = ""
        sftpRemotePath = ""
        webdavURL = ""
        webdavUsername = ""
        webdavPassword = ""
        s3Endpoint = ""
        s3Bucket = ""
        s3AccessKeyID = ""
        s3SecretAccessKey = ""
        teamDriveID = ""
        customClientSecret = ""
    }

    // MARK: - Header

    private var headerBar: some View {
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
    }

    // MARK: - Official Google Drive for Desktop Hub (Recommended for <=4 accounts)

    private var officialGoogleDriveCard: some View {
        SettingsCard(title: isKo ? "공식 Google Drive (권장 · 최대 4계정)" : "Official Google Drive (Recommended · Up to 4 Accounts)") {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isKo
                         ? "Apple File Provider 네이티브 연동 — 403 로그인 차단·잠자기 끊김 없음"
                         : "Native Apple File Provider — zero 403 rate limits and seamless sleep/wake")
                        .font(.callout.weight(.medium))
                    Text(isKo
                         ? "Google Drive 4계정 이하는 공식 앱으로 연결해 두면 가장 안정적이며, 여기서 감지된 계정은 MacSuite 즐겨찾기에서도 원클릭으로 Finder에서 열 수 있습니다."
                         : "For up to 4 Google accounts, Google Drive for Desktop is the most reliable option. Connected drives appear here and in MacSuite Favorites for 1-click Finder access.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button {
                        service.refreshOfficialGoogleDrives()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help(isKo ? "공식 Google Drive 목록 새로고침" : "Refresh Official Google Drives")

                    if service.isOfficialGoogleDriveInstalled {
                        Button(isKo ? "Google Drive 열기" : "Open Google Drive") {
                            service.openOfficialGoogleDriveApp()
                        }
                        .controlSize(.small)
                    } else {
                        Button(isKo ? "공식 앱 다운로드" : "Download Official App") {
                            service.openOfficialGoogleDriveDownload()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }

            if !service.officialGoogleDrives.isEmpty {
                Divider()
                VStack(spacing: 6) {
                    ForEach(service.officialGoogleDrives) { drive in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                            Image(systemName: "icloud.fill")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(drive.label)
                                    .font(.callout.weight(.medium))
                                Text(drive.url.path)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button(isKo ? "Finder 열기" : "Open in Finder") {
                                service.openOfficialGoogleDrive(drive)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            } else if service.isOfficialGoogleDriveInstalled {
                Text(isKo
                     ? "Google Drive 앱이 설치되어 있습니다. 앱에서 Google 계정(최대 4개)을 로그인한 뒤 새로고침을 누르면 여기에 바로 표시됩니다."
                     : "Google Drive is installed. Sign in to up to 4 Google accounts in the app, then refresh to see them here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Connected Accounts Card (SMB / SFTP / WebDAV / S3 / Google Drive)

    private var accountsListCard: some View {
        SettingsCard(title: strings.accountsSection) {
            if service.accounts.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.plus")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(isKo
                         ? "등록된 네트워크·클라우드 드라이브가 없습니다. 아래에서 Tailscale SMB, SFTP(Mac Pro/VM/서버), WebDAV(NAS), S3(Cloudflare R2) 등을 추가해 보세요."
                         : "No custom drives configured yet. Add Tailscale SMB, SFTP, WebDAV, S3 (Cloudflare R2), or Google Drive below.")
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
                     ? "팁: 연결된 드라이브와 공식 Google Drive는 상단 메뉴바 즐겨찾기 탭에서도 바로 열 수 있습니다. SMB는 /Volumes 및 Finder 사이드바 ‘위치’에 자동 표시됩니다."
                     : "Tip: Open connected drives and Official Google Drives anytime from the Menu Bar Favorites tab. Native SMB mounts appear directly in /Volumes and Finder Sidebar Locations.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func accountRow(_ account: CloudDriveAccount) -> some View {
        let state = service.states[account.id] ?? .disconnected
        let quota = service.quotas[account.id]
        let liveURL = service.activeMountPoints[account.id]
        let mountPreview: String = {
            if let liveURL {
                return liveURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            }
            if account.provider == .smb {
                return account.endpointSummary.isEmpty ? "smb://\(account.smbHost)" : account.endpointSummary
            }
            return "~/\(CloudDriveMountSupport.defaultMountsFolderName)/\(account.mountFolderName)"
        }()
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
                        pillBadge(account.provider.shortBadge(korean: isKo), tint: providerTint(account.provider))
                        if account.readOnly {
                            pillBadge(isKo ? "읽기 전용" : "Read-Only", tint: .orange)
                        }
                        if account.autoMount {
                            pillBadge(isKo ? "자동 연결" : "Auto", tint: .accentColor)
                        }
                        if account.provider == .googleDrive && account.sharedWithMe {
                            pillBadge(isKo ? "공유 문서함" : "Shared", tint: .purple)
                        }
                    }
                    HStack(spacing: 5) {
                        Button {
                            if state.isMounted {
                                service.openAccountInFinder(account)
                            } else if account.provider.usesRclone {
                                service.openMountsRootInFinder()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: account.provider == .smb ? "externaldrive.connected.to.line.below" : "folder")
                                    .font(.system(size: 10))
                                Text(mountPreview)
                                    .underline(state.isMounted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .font(.caption)
                            .foregroundStyle(state.isMounted ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isKo ? "클릭해 Finder에서 열기" : "Click to open in Finder")

                        if state.isMounted || account.provider.usesRclone {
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
                        }

                        Text("· \(statusLabel(state))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !account.endpointSummary.isEmpty && account.provider.usesRclone {
                        Text(account.endpointSummary)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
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
                        if service.activeMountPoints[account.id] != nil {
                            Button(isKo ? "연결 해제" : "Unmount") {
                                service.unmount(accountID: account.id)
                            }
                            .controlSize(.small)
                        }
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
                    .help(isKo ? "드라이브 삭제" : "Remove Drive")
                    .confirmationDialog(
                        isKo ? "‘\(account.displayName)’ 드라이브를 목록에서 삭제할까요?" : "Remove ‘\(account.displayName)’ from Cloud Drives?",
                        isPresented: Binding(
                            get: { pendingRemovalAccount?.id == account.id },
                            set: { if !$0 { pendingRemovalAccount = nil } }
                        ),
                        titleVisibility: .visible
                    ) {
                        Button(isKo ? "연결 해제 및 삭제" : "Unmount & Remove", role: .destructive) {
                            service.removeAccount(accountID: account.id)
                            pendingRemovalAccount = nil
                        }
                        Button(isKo ? "취소" : "Cancel", role: .cancel) {
                            pendingRemovalAccount = nil
                        }
                    } message: {
                        Text(isKo
                             ? "원격 서버/클라우드의 원본 파일은 삭제되지 않으며, MacSuite의 마운트 설정과 저장된 로컬 자격 증명만 제거됩니다."
                             : "Your remote files are untouched. Only the local mount entry and saved MacSuite credentials are removed.")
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
                    if needsReauth && account.provider == .googleDrive {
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

            if account.provider.usesRclone {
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
            }

            HStack(spacing: 14) {
                if account.provider.usesRclone {
                    Toggle(isKo ? "읽기 전용" : "Read-Only", isOn: Binding(
                        get: { account.readOnly },
                        set: { newVal in
                            var updated = account
                            updated.readOnly = newVal
                            service.updateAccount(updated)
                        }
                    ))
                }
                Toggle(isKo ? "자동 연결" : "Auto-Mount", isOn: Binding(
                    get: { account.autoMount },
                    set: { newVal in
                        var updated = account
                        updated.autoMount = newVal
                        service.updateAccount(updated)
                    }
                ))
                if account.provider == .googleDrive {
                    Toggle(isKo ? "공유 문서함" : "Shared", isOn: Binding(
                        get: { account.sharedWithMe },
                        set: { newVal in
                            var updated = account
                            updated.sharedWithMe = newVal
                            service.updateAccount(updated)
                        }
                    ))
                }
            }
            .font(.caption)

            if account.provider.usesRclone {
                HStack(spacing: 8) {
                    if account.provider == .googleDrive {
                        Button(isKo ? "Google 재인증" : "Re-authenticate") {
                            service.reauthorizeAccount(accountID: account.id)
                        }
                        .controlSize(.small)
                        .disabled(service.isAuthorizing)
                    }

                    if account.provider.supportsQuota {
                        Button(isKo ? "용량 새로고침" : "Refresh Quota") {
                            service.refreshQuota(accountID: account.id)
                        }
                        .controlSize(.small)
                    }

                    Button(isKo ? "캐시 비우기" : "Clear Cache") {
                        service.clearAccountCache(accountID: account.id)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Add New Drive Card (Multi-Protocol Pill Selector)

    private var addAccountCard: some View {
        SettingsCard(title: strings.addAccountSection) {
            // Pure SwiftUI pill bar (avoids macOS 26 SystemSegmentedControl ObservationRegistrar leak).
            HStack(spacing: 6) {
                ForEach(CloudDriveProvider.allCases) { provider in
                    let active = (selectedProvider == provider)
                    Button {
                        selectedProvider = provider
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: provider.sfSymbol)
                                .font(.system(size: 10.5))
                            Text(provider.tabLabel(korean: isKo))
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(active ? Color.white : .primary)
                        .background(
                            active ? Color.accentColor : Color.secondary.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            switch selectedProvider {
            case .smb:
                addSMBForm
            case .sftp:
                addSFTPForm
            case .webdav:
                addWebDAVForm
            case .s3:
                addS3Form
            case .googleDrive:
                addGoogleDriveForm
            }
        }
    }

    // MARK: - Tailscale Peer Quick Picker (Shared by SMB & SFTP)

    @ViewBuilder
    private func tailscalePeerQuickPicker(onSelect: @escaping (_ host: String, _ name: String) -> Void) -> some View {
        let onlinePeers = tailscale.snapshot.peers.filter { $0.online && $0.preferredIP != nil }
        if !onlinePeers.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(isKo ? "Tailscale 온라인 기기 빠른 선택" : "Quick-Select Online Tailscale Peer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(onlinePeers) { peer in
                            if let ip = peer.preferredIP {
                                Button {
                                    onSelect(ip, peer.shortDNSName)
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle().fill(Color.green).frame(width: 6, height: 6)
                                        Text(peer.shortDNSName)
                                            .font(.caption.weight(.medium))
                                        Text(ip)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.09), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - SMB Form (Native macOS NetFS)

    private var addSMBForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isKo
                 ? "macOS 내장 SMB(NetFS)로 Mac Pro·NAS 공유 폴더를 /Volumes에 마운트합니다. rclone·OAuth 없이 최고 속도로 동작하며 Finder 사이드바 ‘위치’에 자동 표시됩니다."
                 : "Mounts Mac Pro / NAS shares natively into /Volumes via macOS NetFS & Keychain — zero rclone, zero OAuth limits, native Finder Sidebar Locations.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            tailscalePeerQuickPicker { ip, name in
                smbHost = ip
                if displayName.isEmpty { displayName = name }
            }

            SettingsRow(
                symbol: "network",
                title: isKo ? "호스트 / Tailscale IP" : "Host / Tailscale IP",
                caption: isKo ? "예: 100.92.212.68 (Mac Pro) 또는 nas.local" : "e.g. 100.92.212.68 or nas.local"
            ) {
                TextField("100.92.212.68", text: $smbHost)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "folder.badge.person.crop",
                title: isKo ? "공유 폴더명 (필수)" : "Share Name (Required)",
                caption: isKo ? "예: hongisu, Public, Data — 이름을 모르면 아래 ‘공유 목록 보기’로 Finder에서 확인할 수 있습니다." : "e.g. hongisu, Public, Data — click ‘Browse Shares’ below if unsure."
            ) {
                TextField(isKo ? "예: hongisu" : "e.g. Data", text: $smbShare)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "person",
                title: isKo ? "사용자명 (선택)" : "Username (Optional)",
                caption: isKo ? "암호는 최초 연결 시 macOS 키체인 팝업에서 안전하게 입력·저장됩니다." : "Password is requested & saved natively by macOS Keychain on first connect."
            ) {
                TextField(isKo ? "예: hongisu" : "e.g. user", text: $smbUsername)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "externaldrive",
                title: strings.displayNameLabel,
                caption: isKo ? "MacSuite 목록과 즐겨찾기에 표시될 이름" : "Display name in MacSuite & Favorites"
            ) {
                TextField(isKo ? "예: Mac Pro 파일" : "e.g. Mac Pro Files", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "bolt.horizontal",
                title: strings.autoMountLabel,
                caption: isKo ? "MacSuite 실행 시 이 SMB 공유를 자동으로 연결합니다." : "Automatically mounts this SMB share when MacSuite starts."
            ) {
                Toggle("", isOn: $autoMount).labelsHidden()
            }

            Divider()
            HStack(spacing: 8) {
                Button(isKo ? "Finder에서 공유 목록 보기" : "Browse Shares in Finder") {
                    service.openSMBShareBrowserInFinder(host: smbHost, username: smbUsername)
                }
                .controlSize(.small)
                .disabled(smbHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()
                Button(isKo ? "SMB 연결 및 추가" : "Connect & Add SMB") {
                    service.addSMBShare(
                        displayName: displayName,
                        host: smbHost,
                        share: smbShare,
                        username: smbUsername,
                        autoMount: autoMount
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(smbHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || smbShare.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - SFTP Form (Mac Pro / VM / Linux Server)

    private var addSFTPForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isKo
                 ? "Tailscale로 연결된 Mac Pro · VM · Linux 서버를 SSH 키(~/.ssh/id_ed25519) 또는 암호로 마운트합니다. 보안을 위해 ~/.ssh/known_hosts 호스트 키 검증이 자동 적용됩니다."
                 : "Mount Mac Pro, VM, or Linux servers over SFTP using SSH key (~/.ssh/id_ed25519) or Keychain password. Enforces ~/.ssh/known_hosts host-key verification.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            tailscalePeerQuickPicker { ip, name in
                sftpHost = ip
                if displayName.isEmpty { displayName = "\(name) SFTP" }
            }

            SettingsRow(
                symbol: "externaldrive",
                title: strings.displayNameLabel,
                caption: isKo ? "Finder ~/CloudDrives/ 아래에 표시될 이름" : "Folder name under ~/CloudDrives/"
            ) {
                TextField(isKo ? "예: VM 서버" : "e.g. VM Server", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "network",
                title: isKo ? "호스트 / 포트" : "Host & Port",
                caption: isKo ? "Tailscale IP 또는 도메인과 SSH 포트(기본 22)" : "Tailscale IP or hostname and SSH port (default 22)"
            ) {
                HStack(spacing: 6) {
                    TextField("100.96.114.23", text: $sftpHost)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 158)
                    TextField("22", text: $sftpPort)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                }
            }

            SettingsRow(
                symbol: "person",
                title: isKo ? "SSH 사용자명" : "SSH Username",
                caption: isKo ? "예: hongisu, ubuntu, root" : "e.g. hongisu, ubuntu, root"
            ) {
                TextField("ubuntu", text: $sftpUsername)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "key",
                title: isKo ? "SSH 개인키 파일 (권장)" : "SSH Key File (Recommended)",
                caption: isKo ? "비밀번호 없이 SSH 키로 안전하게 연결합니다." : "Passwordless auth using your SSH private key."
            ) {
                HStack(spacing: 6) {
                    TextField("~/.ssh/id_ed25519", text: $sftpKeyFile)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 156)
                    Button(isKo ? "선택…" : "Browse…") {
                        pickSSHKeyFile()
                    }
                    .controlSize(.small)
                }
            }

            SettingsRow(
                symbol: "lock.rectangle",
                title: isKo ? "SSH 암호 (선택)" : "SSH Password (Optional)",
                caption: isKo ? "키 대신 암호 로그인 시에만 입력 (Keychain 암호화 저장)" : "Only if not using SSH key (stored encrypted in Keychain)"
            ) {
                SecureField(isKo ? "비워두면 SSH 키 사용" : "Leave empty for SSH key", text: $sftpPassword)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "folder",
                title: isKo ? "원격 시작 경로 (선택)" : "Remote Path (Optional)",
                caption: isKo ? "예: /home/ubuntu 또는 /Users/hongisu (비우면 홈 디렉터리)" : "e.g. /home/ubuntu or /Users/hongisu (empty = home)"
            ) {
                TextField("/home/ubuntu", text: $sftpRemotePath)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            commonRcloneOptionRows

            Divider()
            HStack {
                Spacer()
                Button(isKo ? "SFTP 드라이브 추가" : "Add SFTP Drive") {
                    let passCopy = sftpPassword
                    sftpPassword = ""
                    service.addSFTPAccount(
                        displayName: displayName,
                        host: sftpHost,
                        port: sftpPort,
                        username: sftpUsername,
                        keyFilePath: sftpKeyFile,
                        password: passCopy,
                        remotePath: sftpRemotePath,
                        readOnly: readOnly,
                        cacheMode: cacheMode,
                        autoMount: autoMount
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.rclonePath == nil || service.isInstallingRclone || service.isAuthorizing
                          || sftpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || sftpUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - WebDAV Form (Synology NAS / Nextcloud / Koofr / pCloud)

    private var addWebDAVForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isKo
                 ? "Synology NAS, Nextcloud, Koofr, pCloud 등 WebDAV 서버를 로컬 드라이브로 연결합니다. (외부 서버는 HTTPS 필수, Tailscale/로컬 NAS는 HTTP 허용)"
                 : "Mount Synology NAS, Nextcloud, Koofr, or pCloud over WebDAV (HTTPS required for public hosts; HTTP allowed on Tailscale/LAN).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SettingsRow(
                symbol: "externaldrive",
                title: strings.displayNameLabel,
                caption: isKo ? "Finder ~/CloudDrives/ 아래에 표시될 이름" : "Folder name under ~/CloudDrives/"
            ) {
                TextField(isKo ? "예: 시놀로지 NAS" : "e.g. Synology NAS", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "link",
                title: isKo ? "WebDAV 서버 주소" : "WebDAV Server URL",
                caption: isKo ? "예: https://nas.example.com:5006 또는 http://100.x.y.z:5005" : "e.g. https://nas.example.com:5006"
            ) {
                TextField("https://nas.example.com:5006", text: $webdavURL)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }

            SettingsRow(
                symbol: "server.rack",
                title: isKo ? "서버 종류" : "WebDAV Vendor",
                caption: isKo ? "Synology·Koofr·pCloud는 ‘일반 WebDAV’를 선택하세요." : "Choose Generic WebDAV for Synology, Koofr, and pCloud."
            ) {
                Picker("", selection: $webdavVendor) {
                    ForEach(CloudDriveWebDAVVendor.allCases) { v in
                        Text(v.label(korean: isKo)).tag(v)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }

            SettingsRow(
                symbol: "person",
                title: isKo ? "사용자명" : "Username",
                caption: isKo ? "WebDAV 계정 아이디" : "WebDAV account username"
            ) {
                TextField("username", text: $webdavUsername)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            SettingsRow(
                symbol: "lock.rectangle",
                title: isKo ? "암호 / 앱 비밀번호" : "Password / App Password",
                caption: isKo ? "Keychain에만 암호화 저장되며 설정·로그에 남지 않습니다." : "Stored encrypted in Keychain only."
            ) {
                SecureField("••••••••", text: $webdavPassword)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            commonRcloneOptionRows

            Divider()
            HStack {
                Spacer()
                Button(isKo ? "WebDAV 드라이브 추가" : "Add WebDAV Drive") {
                    let passCopy = webdavPassword
                    webdavPassword = ""
                    service.addWebDAVAccount(
                        displayName: displayName,
                        url: webdavURL,
                        vendor: webdavVendor,
                        username: webdavUsername,
                        password: passCopy,
                        readOnly: readOnly,
                        cacheMode: cacheMode,
                        autoMount: autoMount
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.rclonePath == nil || service.isInstallingRclone || service.isAuthorizing
                          || webdavURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - S3 Form (Cloudflare R2 / AWS / MinIO / B2)

    private var addS3Form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isKo
                 ? "Cloudflare R2(무료 10GB · 트래픽 무료), AWS S3, MinIO, Backblaze B2 등을 로컬 드라이브로 연결합니다. OAuth 만료나 로그인 속도 제한이 전혀 없습니다."
                 : "Mount Cloudflare R2 (10 GB free, zero egress fees), AWS S3, MinIO, or Backblaze B2 locally — zero OAuth rate limits or token expiry.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SettingsRow(
                symbol: "cloud",
                title: isKo ? "S3 제공자" : "S3 Provider",
                caption: isKo ? "Cloudflare R2 선택 시 Region ‘auto’와 R2 호환 옵션이 자동 적용됩니다." : "Cloudflare R2 automatically sets region ‘auto’ and R2 compatibility."
            ) {
                Picker("", selection: $s3Provider) {
                    ForEach(CloudDriveS3Provider.allCases) { p in
                        Text(p.label(korean: isKo)).tag(p)
                    }
                }
                .labelsHidden()
                .frame(width: 230)
                .onChange(of: s3Provider) { _, newProvider in
                    s3Region = newProvider.defaultRegion
                }
            }

            SettingsRow(
                symbol: "externaldrive",
                title: strings.displayNameLabel,
                caption: isKo ? "Finder ~/CloudDrives/ 아래에 표시될 이름" : "Folder name under ~/CloudDrives/"
            ) {
                TextField(isKo ? "예: Cloudflare R2" : "e.g. Cloudflare R2", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 230)
            }

            SettingsRow(
                symbol: "link",
                title: isKo ? "Endpoint URL" : "Endpoint URL",
                caption: s3Provider == .cloudflare
                    ? (isKo ? "Cloudflare 대시보드 R2 › S3 API 주소 (https://<account_id>.r2.cloudflarestorage.com)" : "From Cloudflare R2 dashboard: https://<account_id>.r2.cloudflarestorage.com")
                    : (isKo ? "AWS S3는 비워둘 수 있으며, MinIO/기타 S3는 전체 HTTPS 주소 입력" : "Optional for AWS S3; required for MinIO / S3-compatible hosts")
            ) {
                TextField(
                    s3Provider == .cloudflare ? "https://<account_id>.r2.cloudflarestorage.com" : "https://s3.example.com",
                    text: $s3Endpoint
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
            }

            SettingsRow(
                symbol: "tray.full",
                title: isKo ? "버킷 이름 & Region" : "Bucket & Region",
                caption: isKo ? "버킷을 입력하면 해당 버킷 내부로 바로 마운트됩니다(비우면 전체 버킷 목록)." : "Optional bucket mounts directly inside that bucket (empty = all buckets)."
            ) {
                HStack(spacing: 6) {
                    TextField(isKo ? "버킷 이름 (선택)" : "Bucket (optional)", text: $s3Bucket)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    TextField("auto", text: $s3Region)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
            }

            SettingsRow(
                symbol: "key",
                title: "Access Key ID",
                caption: isKo ? "Keychain에만 안전하게 저장됩니다." : "Stored securely in macOS Keychain only."
            ) {
                TextField("Access Key ID", text: $s3AccessKeyID)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }

            SettingsRow(
                symbol: "lock.shield",
                title: "Secret Access Key",
                caption: isKo ? "Keychain에만 안전하게 저장됩니다." : "Stored securely in macOS Keychain only."
            ) {
                SecureField("Secret Access Key", text: $s3SecretAccessKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }

            commonRcloneOptionRows

            Divider()
            HStack {
                Spacer()
                Button(isKo ? "S3 / R2 드라이브 추가" : "Add S3 / R2 Drive") {
                    let keyIDCopy = s3AccessKeyID
                    let secretCopy = s3SecretAccessKey
                    s3AccessKeyID = ""
                    s3SecretAccessKey = ""
                    service.addS3Account(
                        displayName: displayName,
                        s3Provider: s3Provider,
                        endpoint: s3Endpoint,
                        region: s3Region,
                        bucket: s3Bucket,
                        accessKeyID: keyIDCopy,
                        secretAccessKey: secretCopy,
                        readOnly: readOnly,
                        cacheMode: cacheMode,
                        autoMount: autoMount
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.rclonePath == nil || service.isInstallingRclone || service.isAuthorizing
                          || s3AccessKeyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || s3SecretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || (s3Provider != .aws && s3Endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
    }

    // MARK: - Google Drive (rclone) Form with Reusable Personal OAuth Default

    private var addGoogleDriveForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text(isKo
                     ? "Google 4계정 이하는 상단 ‘공식 Google Drive’가 가장 안정적입니다. 5계정 이상을 rclone으로 연결할 때는 공용 OAuth 403 차단을 피하기 위해 아래 개인 Google OAuth Client ID를 1회 저장해 두세요."
                     : "For <=4 accounts, Official Google Drive above is most reliable. For 5+ accounts via rclone, save your own personal Google OAuth Client ID once below to avoid shared 403 rate limits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            SettingsRow(
                symbol: "externaldrive",
                title: strings.displayNameLabel,
                caption: isKo
                    ? "Finder의 ~/CloudDrives/ 아래에 표시될 드라이브 이름 (예: 개인 구글드라이브, 연구실)"
                    : "Drive folder name shown in Finder under ~/CloudDrives/"
            ) {
                TextField(isKo ? "예: 개인 구글드라이브" : "e.g. Personal Drive", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            commonRcloneOptionRows

            SettingsRow(
                symbol: "person.2",
                title: strings.sharedWithMeLabel,
                caption: isKo
                    ? "내 드라이브 대신 ‘나와 공유된 문서함’을 마운트합니다."
                    : "Mounts Google Drive’s ‘Shared with me’ view instead of My Drive."
            ) {
                Toggle("", isOn: $sharedWithMe).labelsHidden()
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
                isKo ? "개인 Google OAuth Client ID/Secret (403 차단 방지 · 1회 저장)" : "Personal Google OAuth Client ID/Secret (Prevents 403 · Save Once)",
                isExpanded: $showAdvancedOAuth
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(isKo
                         ? "Google Cloud Console에서 ‘Google Drive API’ 활성화 → OAuth 동의 화면 ‘프로덕션 게시’ → 데스크톱 앱 Client ID/Secret을 1회 저장하면 모든 계정에 자동 적용됩니다."
                         : "Enable Google Drive API in Google Cloud Console → publish OAuth consent screen to Production → create Desktop OAuth Client ID/Secret and save once for all accounts.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TextField("Client ID", text: $customClientID)
                            .textFieldStyle(.roundedBorder)
                        SecureField(service.hasSavedGoogleClientSecret ? (isKo ? "Keychain에 저장됨 (변경 시 입력)" : "Saved in Keychain") : "Client Secret", text: $customClientSecret)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 8) {
                        Button(isKo ? "기본값으로 저장" : "Save as Default") {
                            let sec = customClientSecret
                            customClientSecret = ""
                            service.saveGlobalGoogleOAuth(clientID: customClientID, clientSecret: sec)
                        }
                        .controlSize(.small)
                        .disabled(customClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if !service.savedGoogleClientID.isEmpty || service.hasSavedGoogleClientSecret {
                            Button(isKo ? "저장값 삭제" : "Clear Default") {
                                service.clearGlobalGoogleOAuth()
                                customClientID = ""
                                customClientSecret = ""
                            }
                            .controlSize(.small)
                        }

                        Spacer()
                        Button(isKo ? "Google Cloud Console 열기" : "Open Google Cloud Console") {
                            if let url = URL(string: "https://console.cloud.google.com/apis/credentials") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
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

    @ViewBuilder
    private var commonRcloneOptionRows: some View {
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
                ? "실수로 원격 파일을 삭제하거나 덮어쓰지 않도록 읽기 전용으로 마운트합니다."
                : "Prevents accidental edits or deletions on the remote drive."
        ) {
            Toggle("", isOn: $readOnly).labelsHidden()
        }

        SettingsRow(
            symbol: "bolt.horizontal",
            title: strings.autoMountLabel,
            caption: isKo
                ? "MacSuite 실행 시 이 드라이브를 자동으로 연결합니다."
                : "Automatically mounts this drive whenever MacSuite starts."
        ) {
            Toggle("", isOn: $autoMount).labelsHidden()
        }
    }

    private func pickSSHKeyFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let sshDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
        if FileManager.default.fileExists(atPath: sshDir.path) {
            panel.directoryURL = sshDir
        }
        if panel.runModal() == .OK, let url = panel.url {
            sftpKeyFile = url.path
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
                         ? (isKo ? "macOS 네이티브 SMB(NetFS) + rclone NFS(SFTP·WebDAV·S3·GDrive) 준비됨" : "Native macOS SMB (NetFS) + rclone NFS (SFTP/WebDAV/S3/GDrive) ready")
                         : (isKo ? "SMB · 공식 Google Drive는 바로 사용 가능 (SFTP·WebDAV·S3용 rclone 설치 필요)" : "SMB & Official Google Drive ready (install rclone for SFTP/WebDAV/S3)"))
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

    private func providerTint(_ provider: CloudDriveProvider) -> Color {
        switch provider {
        case .smb: return .blue
        case .sftp: return .teal
        case .webdav: return .indigo
        case .s3: return .orange
        case .googleDrive: return .green
        }
    }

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
