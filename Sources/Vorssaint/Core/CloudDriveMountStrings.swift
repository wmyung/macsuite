// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for RaiDrive-style Multi-Account Google Drive Local Mount.
struct CloudDriveMountStrings {
    let pageTitle: String
    let hubDescription: String
    let accountsSection: String
    let addAccountSection: String
    let addAccountButton: String
    let openDrivesFolderButton: String
    let displayNameLabel: String
    let readOnlyLabel: String
    let cacheModeLabel: String
    let autoMountLabel: String
    let sharedWithMeLabel: String
    let teamDriveLabel: String
    let engineSection: String
    let securityNote: String
}

extension FeatureStrings {
    static func cloudDriveMount(_ language: AppLanguage) -> CloudDriveMountStrings {
        switch language {
        case .ko: return .ko
        default: return .enUS
        }
    }
}

extension CloudDriveMountStrings {
    static let ko = CloudDriveMountStrings(
        pageTitle: "클라우드 드라이브 마운트 (Google Drive)",
        hubDescription: "RaiDrive처럼 여러 Google Drive 계정을 Finder의 로컬 드라이브(~/CloudDrives)로 마운트해 바로 열고 편집합니다. Apple Silicon에서 macFUSE 커널 확장 없이 macOS 내장 NFS로 안전하게 동작합니다.",
        accountsSection: "연결된 Google Drive 계정",
        addAccountSection: "새 Google Drive 계정 추가",
        addAccountButton: "Google 계정 추가…",
        openDrivesFolderButton: "드라이브 폴더 열기",
        displayNameLabel: "드라이브 이름",
        readOnlyLabel: "읽기 전용 마운트",
        cacheModeLabel: "VFS 캐시 모드",
        autoMountLabel: "MacSuite 시작 시 자동 연결",
        sharedWithMeLabel: "‘공유 문서함’ 마운트",
        teamDriveLabel: "공유 드라이브 ID (선택)",
        engineSection: "마운트 엔진 상태",
        securityNote: "OAuth 토큰은 MacSuite 전용 0600 설정 파일에 Keychain 암호화로 격리 저장되며 로그나 설정 백업에 포함되지 않습니다. macOS 내장 localhost NFS를 사용하므로 공용(다중 사용자) Mac에서는 개인 계정에서만 사용해 주세요."
    )

    static let enUS = CloudDriveMountStrings(
        pageTitle: "Cloud Drive Mount (Google Drive)",
        hubDescription: "Mount multiple Google Drive accounts as native local drives in Finder (~/CloudDrives), inspired by RaiDrive, using macOS native NFS with zero macFUSE kernel extensions.",
        accountsSection: "Connected Google Drive Accounts",
        addAccountSection: "Add Google Drive Account",
        addAccountButton: "Add Google Account…",
        openDrivesFolderButton: "Open Drives Folder",
        displayNameLabel: "Drive name",
        readOnlyLabel: "Read-only mount",
        cacheModeLabel: "VFS cache mode",
        autoMountLabel: "Auto-mount when MacSuite launches",
        sharedWithMeLabel: "Mount ‘Shared with me’",
        teamDriveLabel: "Shared Drive ID (optional)",
        engineSection: "Mount Engine Status",
        securityNote: "OAuth tokens are isolated in a Keychain-encrypted 0600 MacSuite config file and never exported in backups or logs. Because macOS native NFS binds to localhost, use only on trusted single-user accounts."
    )
}
