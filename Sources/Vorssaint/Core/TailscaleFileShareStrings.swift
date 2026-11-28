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
    let guideTitle: String
    let guidePowerLine: String
    let guideSizeLine: String
    let guideSecurityLine: String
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
        unlimitedHint: "Unlimited links remain active while MacSuite is running until you manually stop them. Quitting or uninstalling MacSuite always closes the Tailscale route safely.",
        guideTitle: "Quick guide: pros, limits & security",
        guidePowerLine: "Power & sleep: Streams directly from this Mac (not uploaded to a cloud). If this Mac shuts down, sleeps, disconnects, or MacSuite quits, downloads stop.",
        guideSizeLine: "Size & speed: No cloud upload wait or hard file size cap (supports resumable downloads); speed depends on your upload bandwidth, and folder/multi-file ZIP bundling needs local disk space.",
        guideSecurityLine: "Security: Uses HTTPS (except LAN HTTP) with unguessable random tokens, expiry, and 1-time download. Public links work for anyone with the URL; use Tailnet-only or 1-time + short TTL for sensitive files."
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
        unlimitedHint: "무제한 링크는 MacSuite가 실행 중인 동안 수동으로 중지할 때까지 계속 유지됩니다. 앱을 종료하거나 삭제하면 Tailscale 공유 경로도 안전하게 닫힙니다.",
        guideTitle: "장단점 · 제한 · 보안 요약",
        guidePowerLine: "전원·잠자기: 클라우드에 올리지 않고 내 Mac에서 직접 전송합니다. 원본 Mac이 꺼지거나 잠자기·네트워크 끊김·MacSuite 종료 시 다운로드가 중단됩니다.",
        guideSizeLine: "용량·속도: 별도 업로드 대기와 파일 용량 제한이 없으며 이어받기를 지원합니다. 단, 전송 속도는 내 업로드 대역폭에 따르며 폴더/다중 파일 자동 ZIP 시 로컬 여유 공간이 필요합니다.",
        guideSecurityLine: "보안: HTTPS 암호화(LAN 제외)와 추측 불가능한 랜덤 토큰·만료·1회 다운로드를 지원합니다. 공개 링크는 주소만 알면 내려받을 수 있으니 민감한 파일은 Tailnet 전용이나 1회·짧은 만료를 권장합니다."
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
        unlimitedHint: "無制限リンクは MacSuite 起動中、手動で停止するまで維持されます。アプリ終了時に経路も安全に閉じられます。",
        guideTitle: "特徴・制限・セキュリティの要点",
        guidePowerLine: "電源・スリープ: クラウドに保存せずこの Mac から直接配信します。Mac の終了・スリープ・回線切断・アプリ終了時はダウンロードできません。",
        guideSizeLine: "容量・速度: アップロード待ちや固定の容量上限はありません(レジューム対応)。速度は上り回線に依存し、フォルダ圧縮時は空き容量が必要です。",
        guideSecurityLine: "セキュリティ: HTTPS(LAN除く)とランダムトークン・期限・1回制限に対応。公開リンクは URL を知る誰でも取得できるため、機密ファイルは Tailnet 専用か1回制限を推奨します。"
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
        unlimitedHint: "无限期链接将在 MacSuite 运行期间一直保持有效，直到手动停止；退出应用时会自动安全关闭路由。",
        guideTitle: "优缺点 · 限制与安全说明",
        guidePowerLine: "电源与休眠: 文件直接从本机 Mac 流式传输(不上传云端)。若 Mac 关机、休眠、断网或退出 MacSuite，下载将中断。",
        guideSizeLine: "容量与速度: 无云端上传等待或固定大小上限(支持断点续传)；速度取决于本机上传带宽，文件夹打包 ZIP 需本机剩余磁盘空间。",
        guideSecurityLine: "安全性: 采用 HTTPS(局域网 HTTP 除外)与不可猜测的随机令牌，支持过期与单次下载。公开链接凭网址即可下载，敏感文件建议仅限 Tailnet 或开启单次下载。"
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
        unlimitedHint: "無期限連結將在 MacSuite 執行期間持續有效，直到手動停止；結束應用程式時會自動安全關閉路由。",
        guideTitle: "優缺點 · 限制與安全說明",
        guidePowerLine: "電源與睡眠: 檔案直接由本機 Mac 串流傳送(不上傳雲端)。若 Mac 關機、睡眠、斷網或結束 MacSuite，下載將中斷。",
        guideSizeLine: "容量與速度: 無雲端上傳等待或固定大小上限(支援續傳)；速度取決於本機上傳頻寬，資料夾自動 ZIP 需本機剩餘空間。",
        guideSecurityLine: "安全性: 採用 HTTPS(區域網路 HTTP 除外)與隨機權杖，支援到期與單次下載。公開連結憑網址即可下載，敏感檔案建議僅限 Tailnet 或單次下載。"
    )
}
