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
    @State private var pendingRemovalAccount: CloudDriveAccount?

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
                    Button(strings.openDrivesFolderButton) {
                        service.openMountsRootInFinder()
                    }
                    .controlSize(.small)
                }

                if let err = service.errorMessage {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                } else if let msg = service.statusMessage {
                    Label(msg, systemImage: "info.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.accentColor)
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
        }
    }

    private func accountRow(_ account: CloudDriveAccount) -> some View {
        let state = service.states[account.id] ?? .disconnected
        let quota = service.quotas[account.id]
        let mountPreview = "~/\(CloudDriveMountSupport.defaultMountsFolderName)/\(account.mountFolderName)"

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
                    Text("\(mountPreview) · \(statusLabel(state))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    if state.isMounted {
                        Button(isKo ? "Finder 열기" : "Open") {
                            service.openAccountInFinder(account)
                        }
                        .controlSize(.small)
                        Button(isKo ? "연결 해제" : "Unmount") {
                            service.unmount(accountID: account.id)
                        }
                        .controlSize(.small)
                    } else if state == .connecting || state == .unmounting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(isKo ? "연결" : "Mount") {
                            service.mount(accountID: account.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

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

            if case .error(let msg) = state {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                    ? "전체 캐시(2GB 상한)는 영상·PDF·오피스 편집 호환성이 가장 높습니다."
                    : "Full cache (2 GB cap) gives best compatibility for apps, PDFs, and media."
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
                         ? "대용량 전송이 잦을 때 개인 Google Cloud OAuth ID를 넣으면 공유 한도 제한을 피할 수 있습니다. (암호화된 rclone.conf에만 저장)"
                         : "Optional custom Google Cloud OAuth credentials avoid shared rate limits (stored encrypted inside rclone.conf only).")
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
                        displayName = ""
                        teamDriveID = ""
                        customClientID = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.rclonePath == nil)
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
                         ? (isKo ? "rclone + macOS 내장 NFS 엔진 준비됨" : "rclone + macOS native NFS engine ready")
                         : (isKo ? "rclone 설치 필요 (macFUSE 불필요)" : "rclone required (no macFUSE kext needed)"))
                        .font(.callout.weight(.medium))
                    if let path = service.rclonePath {
                        Text(path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(isKo
                             ? "터미널에서 `brew install rclone` 한 줄만 실행하면 Apple Silicon에서 커널 확장 없이 바로 동작합니다."
                             : "Install via `brew install rclone` — works natively on Apple Silicon with zero kernel extensions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if service.rclonePath == nil {
                    Button(copiedBrewCmd ? (isKo ? "복사됨" : "Copied") : (isKo ? "설치 명령 복사" : "Copy cmd")) {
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
        case .connecting, .unmounting: return .accentColor
        case .disconnected: return .secondary.opacity(0.45)
        case .error: return .orange
        }
    }

    private func statusLabel(_ state: CloudDriveConnectionState) -> String {
        switch state {
        case .connected: return isKo ? "연결됨" : "Mounted"
        case .connecting: return isKo ? "연결 중…" : "Mounting…"
        case .unmounting: return isKo ? "해제 중…" : "Unmounting…"
        case .disconnected: return isKo ? "연결 끊김" : "Disconnected"
        case .error: return isKo ? "오류" : "Error"
        }
    }
}
