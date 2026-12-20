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
    let downloadSectionTitle: String
    let downloadURLLabel: String
    let downloadFolderLabel: String
    let downloadConcurrencyLabel: String
    let telegramSectionTitle: String
    let telegramEncryptToggle: String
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
        pageTitle: "Temporary File Share (Cloudflare · Tailscale)",
        hubDescription: "Share any local file or folder instantly with a temporary HTTPS link and QR code via Cloudflare Quick Tunnel (recommended), Tailscale Funnel/Tailnet, or LAN, with chunked, auto-resuming downloads for huge files.",
        shareCardTitle: "Share a file or folder",
        scopeLabel: "Share scope",
        ttlLabel: "Link duration",
        oneTimeLabel: "One-time download",
        oneTimeCaption: "Automatically expire the link immediately after the first completed download.",
        activeLinksSection: "Active shared links",
        openTailscalePanelButton: "Open Tailscale Network Panel",
        unlimitedHint: "Unlimited links remain active while MacSuite is running until you manually stop them. Quitting or uninstalling MacSuite always closes Cloudflare and Tailscale routes safely.",
        guideTitle: "Quick guide: pros, limits & security",
        guidePowerLine: "Power & sleep: Streams directly from this Mac (not uploaded to a cloud). If this Mac shuts down, sleeps, disconnects, or MacSuite quits, downloads pause until restarted.",
        guideSizeLine: "Size & stability: No cloud upload wait or file size cap. Supports HTTP Range, ETag verification, parallel chunked downloads, and automatic resume after network drops.",
        guideSecurityLine: "Security: Uses HTTPS (except LAN HTTP) with unguessable random tokens, expiry, and 1-time download. Public links work for anyone with the URL; use Tailnet-only or 1-time + short TTL for sensitive files.",
        downloadSectionTitle: "Receive File (Chunked · Resumable Download)",
        downloadURLLabel: "Share / Download URL",
        downloadFolderLabel: "Save folder",
        downloadConcurrencyLabel: "Parallel streams",
        telegramSectionTitle: "Telegram Cloud Storage (Chunked · Optional E2EE)",
        telegramEncryptToggle: "Encrypt uploads with AES-256-GCM"
    )

    static let ko = TailscaleFileShareStrings(
        pageTitle: "파일 임시 공유 (Cloudflare · Tailscale)",
        hubDescription: "로컬 파일이나 폴더에 Cloudflare 공개 HTTPS(추천) · Tailscale Funnel/Tailnet · 같은 Wi-Fi LAN 임시 주소와 QR 코드를 즉시 생성합니다. 대용량 파일도 분할·이어받기로 끝까지 안정적으로 내려받을 수 있습니다.",
        shareCardTitle: "파일 · 폴더 임시 링크 만들기",
        scopeLabel: "공유 범위",
        ttlLabel: "유지 시간",
        oneTimeLabel: "1회 다운로드 후 자동 만료",
        oneTimeCaption: "첫 번째 다운로드가 완료되면 링크를 즉시 무효화합니다.",
        activeLinksSection: "활성 공유 링크",
        openTailscalePanelButton: "Tailscale 네트워크 패널 열기",
        unlimitedHint: "무제한 링크는 MacSuite가 실행 중인 동안 수동으로 중지할 때까지 계속 유지됩니다. 앱을 종료하거나 삭제하면 Cloudflare·Tailscale 공유 경로도 안전하게 닫힙니다.",
        guideTitle: "장단점 · 제한 · 보안 요약",
        guidePowerLine: "전원·잠자기: 클라우드에 올리지 않고 내 Mac에서 직접 전송합니다. 원본 Mac이 꺼지거나 잠자기·네트워크 끊김·MacSuite 종료 시 다운로드가 중단됩니다.",
        guideSizeLine: "용량·안정성: 별도 업로드 대기나 용량 제한이 없으며 HTTP Range·ETag 검증·병렬 분할 다운로드·실패 시 자동 이어받기를 지원합니다. 폴더/다중 파일 자동 ZIP 시 로컬 여유 공간이 필요합니다.",
        guideSecurityLine: "보안: HTTPS 암호화(LAN 제외)와 추측 불가능한 랜덤 토큰·만료·1회 다운로드를 지원합니다. 공개 링크는 주소만 알면 내려받을 수 있으니 민감한 파일은 Tailnet 전용이나 1회·짧은 만료를 권장합니다.",
        downloadSectionTitle: "공유 링크 받기 (대용량 분할 · 이어받기)",
        downloadURLLabel: "공유 · 다운로드 주소",
        downloadFolderLabel: "저장 폴더",
        downloadConcurrencyLabel: "병렬 분할 수",
        telegramSectionTitle: "텔레그램 클라우드 저장소 (대용량 분할 · AES-256 암호화)",
        telegramEncryptToggle: "업로드 시 AES-256-GCM 암호화 사용"
    )

    static let ja = TailscaleFileShareStrings(
        pageTitle: "一時ファイル共有 (Cloudflare · Tailscale)",
        hubDescription: "ローカルのファイルやフォルダに Cloudflare 公開 HTTPS（推奨）・Tailscale Funnel / Tailnet・LAN の一時リンクと QR コードを作成し、大容量ファイルも分割・レジュームで安定受信できます。",
        shareCardTitle: "ファイル・フォルダを共有",
        scopeLabel: "共有範囲",
        ttlLabel: "有効期限",
        oneTimeLabel: "1回ダウンロードで自動終了",
        oneTimeCaption: "最初のダウンロード完了後にリンクを即時無効化します。",
        activeLinksSection: "アクティブな共有リンク",
        openTailscalePanelButton: "Tailscale ネットワークを開く",
        unlimitedHint: "無制限リンクは MacSuite 起動中、手動で停止するまで維持されます。アプリ終了時に Cloudflare・Tailscale 経路も安全に閉じられます。",
        guideTitle: "特徴・制限・セキュリティの要点",
        guidePowerLine: "電源・スリープ: クラウドに保存せずこの Mac から直接配信します。Mac の終了・スリープ・回線切断・アプリ終了時はダウンロードできません。",
        guideSizeLine: "容量・速度: アップロード待ちや固定の容量上限はありません(分割・レジューム対応)。速度は上り回線に依存し、フォルダ圧縮時は空き容量が必要です。",
        guideSecurityLine: "セキュリティ: HTTPS(LAN除く)とランダムトークン・期限・1回制限に対応。公開リンクは URL を知る誰でも取得できるため、機密ファイルは Tailnet 専用か1回制限を推奨します。",
        downloadSectionTitle: "リンクから受信 (分割・レジューム)",
        downloadURLLabel: "共有 / ダウンロード URL",
        downloadFolderLabel: "保存先フォルダ",
        downloadConcurrencyLabel: "並列ストリーム数",
        telegramSectionTitle: "Telegram クラウドストレージ (分割・AES-256 暗号化)",
        telegramEncryptToggle: "アップロード時に AES-256-GCM 暗号化を使用"
    )

    static let zhHans = TailscaleFileShareStrings(
        pageTitle: "临时文件分享 (Cloudflare · Tailscale)",
        hubDescription: "使用 Cloudflare 公开 HTTPS（推荐）、Tailscale Funnel / Tailnet 或局域网即时生成临时链接与二维码，支持大文件分块并行与断点续传下载。",
        shareCardTitle: "分享文件或文件夹",
        scopeLabel: "分享范围",
        ttlLabel: "有效时长",
        oneTimeLabel: "仅限下载一次",
        oneTimeCaption: "首次下载完成后立即自动失效。",
        activeLinksSection: "当前活跃链接",
        openTailscalePanelButton: "打开 Tailscale 网络面板",
        unlimitedHint: "无限期链接将在 MacSuite 运行期间一直保持有效，直到手动停止；退出应用时会自动安全关闭 Cloudflare 与 Tailscale 路由。",
        guideTitle: "优缺点 · 限制与安全说明",
        guidePowerLine: "电源与休眠: 文件直接从本机 Mac 流式传输(不上传云端)。若 Mac 关机、休眠、断网或退出 MacSuite，下载将中断。",
        guideSizeLine: "容量与稳定性: 无云端上传等待或固定大小上限，支持分块并行与断点续传；文件夹打包 ZIP 需本机剩余磁盘空间。",
        guideSecurityLine: "安全性: 采用 HTTPS(局域网 HTTP 除外)与不可猜测的随机令牌，支持过期与单次下载。公开链接凭网址即可下载，敏感文件建议仅限 Tailnet 或开启单次下载。",
        downloadSectionTitle: "接收文件 (分块 · 断点续传)",
        downloadURLLabel: "分享 / 下载链接",
        downloadFolderLabel: "保存文件夹",
        downloadConcurrencyLabel: "并行分段数",
        telegramSectionTitle: "Telegram 云存储 (分块 · 可选 AES-256 加密)",
        telegramEncryptToggle: "上传时启用 AES-256-GCM 加密"
    )

    static let zhTW = TailscaleFileShareStrings(
        pageTitle: "暫時檔案分享 (Cloudflare · Tailscale)",
        hubDescription: "透過 Cloudflare 公開 HTTPS（推薦）、Tailscale Funnel / Tailnet 或區域網路即時建立暫時連結與 QR Code，並支援大檔分塊與斷點續傳下載。",
        shareCardTitle: "分享檔案或資料夾",
        scopeLabel: "分享範圍",
        ttlLabel: "有效時長",
        oneTimeLabel: "僅限下載一次",
        oneTimeCaption: "首次下載完成後立即自動失效。",
        activeLinksSection: "目前使用中連結",
        openTailscalePanelButton: "開啟 Tailscale 網路面板",
        unlimitedHint: "無期限連結將在 MacSuite 執行期間持續有效，直到手動停止；結束應用程式時會自動安全關閉 Cloudflare 與 Tailscale 路由。",
        guideTitle: "優缺點 · 限制與安全說明",
        guidePowerLine: "電源與睡眠: 檔案直接由本機 Mac 串流傳送(不上傳雲端)。若 Mac 關機、睡眠、斷網或結束 MacSuite，下載將中斷。",
        guideSizeLine: "容量與穩定性: 無雲端上傳等待或固定大小上限，支援分塊並行與續傳；資料夾自動 ZIP 需本機剩餘空間。",
        guideSecurityLine: "安全性: 採用 HTTPS(區域網路 HTTP 除外)與隨機權杖，支援到期與單次下載。公開連結憑網址即可下載，敏感檔案建議僅限 Tailnet 或單次下載。",
        downloadSectionTitle: "接收檔案 (分塊 · 斷點續傳)",
        downloadURLLabel: "分享 / 下載連結",
        downloadFolderLabel: "儲存資料夾",
        downloadConcurrencyLabel: "並行分段數",
        telegramSectionTitle: "Telegram 雲端儲存 (分塊 · 選用 AES-256 加密)",
        telegramEncryptToggle: "上傳時啟用 AES-256-GCM 加密"
    )
}
