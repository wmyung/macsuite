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
    let officialGoogleDriveSection: String
    let smbHostLabel: String
    let smbShareLabel: String
    let smbUsernameLabel: String
    let sftpHostPortLabel: String
    let sftpUsernameLabel: String
    let sftpKeyFileLabel: String
    let sftpPasswordLabel: String
    let sftpRemotePathLabel: String
    let webdavURLLabel: String
    let webdavVendorLabel: String
    let webdavUsernameLabel: String
    let webdavPasswordLabel: String
    let s3ProviderLabel: String
    let s3EndpointLabel: String
    let s3BucketRegionLabel: String
    let s3AccessKeyIDLabel: String
    let s3SecretAccessKeyLabel: String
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
        pageTitle: "클라우드 · 네트워크 드라이브",
        hubDescription: "공식 Google Drive(최대 4계정) 바로 열기, Tailscale Mac/NAS 네이티브 SMB(/Volumes), 그리고 SFTP · WebDAV · S3(Cloudflare R2) · Google Drive를 한 곳에서 Finder 로컬 드라이브로 마운트합니다.",
        accountsSection: "연결된 드라이브",
        addAccountSection: "새 드라이브 추가",
        addAccountButton: "Google 계정 추가…",
        openDrivesFolderButton: "드라이브 폴더 열기",
        displayNameLabel: "드라이브 이름",
        readOnlyLabel: "읽기 전용 마운트",
        cacheModeLabel: "VFS 캐시 모드",
        autoMountLabel: "MacSuite 시작 시 자동 연결",
        sharedWithMeLabel: "‘공유 문서함’ 마운트",
        teamDriveLabel: "공유 드라이브 ID (선택)",
        engineSection: "마운트 엔진 상태",
        securityNote: "SMB는 macOS 네이티브 NetFS + 키체인 인증을 사용합니다. SFTP·WebDAV·S3·Google Drive의 비밀번호·API 키·OAuth 토큰은 Keychain 및 암호화된 0600 설정 파일에만 격리 저장되며 명령 인자·로그·백업에 노출되지 않습니다.",
        officialGoogleDriveSection: "공식 Google Drive (권장 · 최대 4계정)",
        smbHostLabel: "호스트 / Tailscale IP",
        smbShareLabel: "공유 폴더명 (필수)",
        smbUsernameLabel: "사용자명 (선택)",
        sftpHostPortLabel: "호스트 / 포트",
        sftpUsernameLabel: "SSH 사용자명",
        sftpKeyFileLabel: "SSH 개인키 파일 (권장)",
        sftpPasswordLabel: "SSH 암호 (선택)",
        sftpRemotePathLabel: "원격 시작 경로 (선택)",
        webdavURLLabel: "WebDAV 서버 주소",
        webdavVendorLabel: "서버 종류",
        webdavUsernameLabel: "사용자명",
        webdavPasswordLabel: "암호 / 앱 비밀번호",
        s3ProviderLabel: "S3 제공자",
        s3EndpointLabel: "Endpoint URL",
        s3BucketRegionLabel: "버킷 이름 & Region",
        s3AccessKeyIDLabel: "Access Key ID",
        s3SecretAccessKeyLabel: "Secret Access Key"
    )

    static let enUS = CloudDriveMountStrings(
        pageTitle: "Cloud & Network Drives",
        hubDescription: "Quick-open Official Google Drive (up to 4 accounts), mount Tailscale Mac/NAS shares via native macOS SMB (/Volumes), and mount SFTP, WebDAV, S3 (Cloudflare R2), or Google Drive locally in Finder.",
        accountsSection: "Connected Drives",
        addAccountSection: "Add New Drive",
        addAccountButton: "Add Google Account…",
        openDrivesFolderButton: "Open Drives Folder",
        displayNameLabel: "Drive name",
        readOnlyLabel: "Read-only mount",
        cacheModeLabel: "VFS cache mode",
        autoMountLabel: "Auto-mount when MacSuite launches",
        sharedWithMeLabel: "Mount ‘Shared with me’",
        teamDriveLabel: "Shared Drive ID (optional)",
        engineSection: "Mount Engine Status",
        securityNote: "SMB uses native macOS NetFS & Keychain. SFTP, WebDAV, S3, and Google Drive secrets are isolated in macOS Keychain and a Keychain-encrypted 0600 rclone.conf, never passed in argv, logged, or exported in backups.",
        officialGoogleDriveSection: "Official Google Drive (Recommended · Up to 4 Accounts)",
        smbHostLabel: "Host / Tailscale IP",
        smbShareLabel: "Share Name (Required)",
        smbUsernameLabel: "Username (Optional)",
        sftpHostPortLabel: "Host & Port",
        sftpUsernameLabel: "SSH Username",
        sftpKeyFileLabel: "SSH Key File (Recommended)",
        sftpPasswordLabel: "SSH Password (Optional)",
        sftpRemotePathLabel: "Remote Path (Optional)",
        webdavURLLabel: "WebDAV Server URL",
        webdavVendorLabel: "WebDAV Vendor",
        webdavUsernameLabel: "Username",
        webdavPasswordLabel: "Password / App Password",
        s3ProviderLabel: "S3 Provider",
        s3EndpointLabel: "Endpoint URL",
        s3BucketRegionLabel: "Bucket & Region",
        s3AccessKeyIDLabel: "Access Key ID",
        s3SecretAccessKeyLabel: "Secret Access Key"
    )
}
