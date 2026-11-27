// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for the dedicated Tailscale Temporary File Share page (under Files).
struct TailscaleFileShareStrings {
    let pageTitle: String
    let hubDescription: String
    let shareCardTitle: String
    let scopeLabel: String
    let ttlLabel: String
    let oneTimeLabel: String
    let oneTimeCaption: String
    let activeLinksSection: String
    let openTailscalePanelButton: String
    let unlimitedHint: String
}

extension FeatureStrings {
    static func tailscaleFileShare(_ language: AppLanguage) -> TailscaleFileShareStrings {
        switch language {
        case .ko: return .ko
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .de, .fr, .es, .it, .ptBR, .ru, .uk, .tr, .sk, .enUS: return .enUS
        }
    }
}

extension TailscaleFileShareStrings {
    static let enUS = TailscaleFileShareStrings(
        pageTitle: "Temporary File Share",
        hubDescription: "Share any local file or folder instantly with a temporary Tailscale Funnel or Tailnet HTTPS link and QR code, with expiry up to 30 days or unlimited until manually stopped.",
        shareCardTitle: "Share a file or folder",
        scopeLabel: "Share scope",
        ttlLabel: "Link duration",
        oneTimeLabel: "One-time download",
        oneTimeCaption: "Automatically expire the link immediately after the first completed download.",
        activeLinksSection: "Active shared links",
        openTailscalePanelButton: "Open Tailscale Network Panel",
        unlimitedHint: "Unlimited links remain active while MacSuite is running until you manually stop them. Quitting or uninstalling MacSuite always closes the Tailscale route safely."
    )

    static let ko = TailscaleFileShareStrings(
        pageTitle: "파일 임시 공유 (Tailscale)",
        hubDescription: "로컬 파일이나 폴더에 Tailscale Funnel(외부 공개) 또는 Tailnet 전용 HTTPS 임시 주소를 붙여 QR 코드와 함께 즉시 공유합니다. 최대 30일 또는 수동 중지 전까지 무제한으로 유지할 수 있습니다.",
        shareCardTitle: "파일 · 폴더 임시 링크 만들기",
        scopeLabel: "공유 범위",
        ttlLabel: "유지 시간",
        oneTimeLabel: "1회 다운로드 후 자동 만료",
        oneTimeCaption: "첫 번째 다운로드가 완료되면 링크를 즉시 무효화합니다.",
        activeLinksSection: "활성 공유 링크",
        openTailscalePanelButton: "Tailscale 네트워크 패널 열기",
        unlimitedHint: "무제한 링크는 MacSuite가 실행 중인 동안 수동으로 중지할 때까지 계속 유지됩니다. 앱을 종료하거나 삭제하면 Tailscale 공유 경로도 안전하게 닫힙니다."
    )

    static let ja = TailscaleFileShareStrings(
        pageTitle: "一時ファイル共有 (Tailscale)",
        hubDescription: "ローカルのファイルやフォルダに Tailscale Funnel / Tailnet HTTPS の一時リンクと QR コードを作成して共有します。最大30日または手動停止まで無制限に設定できます。",
        shareCardTitle: "ファイル・フォルダを共有",
        scopeLabel: "共有範囲",
        ttlLabel: "有効期限",
        oneTimeLabel: "1回ダウンロードで自動終了",
        oneTimeCaption: "最初のダウンロード完了後にリンクを即時無効化します。",
        activeLinksSection: "アクティブな共有リンク",
        openTailscalePanelButton: "Tailscale ネットワークを開く",
        unlimitedHint: "無制限リンクは MacSuite 起動中、手動で停止するまで維持されます。アプリ終了時に経路も安全に閉じられます。"
    )

    static let zhHans = TailscaleFileShareStrings(
        pageTitle: "临时文件分享 (Tailscale)",
        hubDescription: "使用 Tailscale Funnel 或 Tailnet HTTPS 临时链接与二维码即时分享本地文件或文件夹，最长支持 30 天或手动停止前无限期有效。",
        shareCardTitle: "分享文件或文件夹",
        scopeLabel: "分享范围",
        ttlLabel: "有效时长",
        oneTimeLabel: "仅限下载一次",
        oneTimeCaption: "首次下载完成后立即自动失效。",
        activeLinksSection: "当前活跃链接",
        openTailscalePanelButton: "打开 Tailscale 网络面板",
        unlimitedHint: "无限期链接将在 MacSuite 运行期间一直保持有效，直到手动停止；退出应用时会自动安全关闭路由。"
    )

    static let zhTW = TailscaleFileShareStrings(
        pageTitle: "暫時檔案分享 (Tailscale)",
        hubDescription: "使用 Tailscale Funnel 或 Tailnet HTTPS 暫時連結與 QR Code 即時分享本機檔案或資料夾，最長支援 30 天或手動停止前無期限有效。",
        shareCardTitle: "分享檔案或資料夾",
        scopeLabel: "分享範圍",
        ttlLabel: "有效時長",
        oneTimeLabel: "僅限下載一次",
        oneTimeCaption: "首次下載完成後立即自動失效。",
        activeLinksSection: "目前使用中連結",
        openTailscalePanelButton: "開啟 Tailscale 網路面板",
        unlimitedHint: "無期限連結將在 MacSuite 執行期間持續有效，直到手動停止；結束應用程式時會自動安全關閉路由。"
    )
}
