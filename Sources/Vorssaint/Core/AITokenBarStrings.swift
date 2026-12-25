// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for the Menu Bar AI Token & Usage Bar (Codex / Claude / Cursor / OpenCode / Copilot).
struct AITokenBarStrings {
    let pageTitle: String
    let hubDescription: String
    let enableLabel: String
    let enableCaption: String
    let appearanceSection: String
    let styleLabel: String
    let styleBars: String
    let stylePercent: String
    let styleTokens: String
    let styleCompact: String
    let limitDisplayLabel: String
    let limitRemaining: String
    let limitUsed: String
    let limitFocusLabel: String
    let providersSection: String
    let refreshButton: String
    let openSettingsButton: String
    let sessionWindowLabel: String
    let weeklyWindowLabel: String
    let todayTokensLabel: String
    let todayCostLabel: String
    let activeNowLabel: String
    let noDataCaption: String
    let resetsInPrefix: String
    let privacyNotice: String
}

extension FeatureStrings {
    static func aiTokenBar(_ language: AppLanguage) -> AITokenBarStrings {
        switch language {
        case .ko: return .ko
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .de, .fr, .es, .it, .ptBR, .ru, .uk, .tr, .sk, .enUS: return .enUS
        }
    }
}

extension AITokenBarStrings {
    static let enUS = AITokenBarStrings(
        pageTitle: "AI Token Menu Bar",
        hubDescription: "Show live Claude, Codex, Cursor, OpenCode, and GitHub Copilot quota gauges, reset timers, and daily token usage right in your macOS menu bar without needing Notch Bar.",
        enableLabel: "Show AI token & quota bar in menu bar",
        enableCaption: "Displays live provider gauges or percentages directly in the menu bar with a detailed breakdown popover.",
        appearanceSection: "Menu bar appearance",
        styleLabel: "Display style",
        styleBars: "Dual quota bars",
        stylePercent: "Provider percentages",
        styleTokens: "Today’s tokens & cost",
        styleCompact: "Compact (most used + reset)",
        limitDisplayLabel: "Quota numbers",
        limitRemaining: "Remaining %",
        limitUsed: "Used %",
        limitFocusLabel: "Primary window",
        providersSection: "Tracked AI tools",
        refreshButton: "Refresh",
        openSettingsButton: "Settings…",
        sessionWindowLabel: "Session (5h)",
        weeklyWindowLabel: "Weekly (7d)",
        todayTokensLabel: "Today tokens",
        todayCostLabel: "Est. value",
        activeNowLabel: "Active",
        noDataCaption: "No local Claude, Codex, Cursor, OpenCode, or Copilot session logs found yet.",
        resetsInPrefix: "Resets in",
        privacyNotice: "Strictly offline local mode: reads only local session logs and desktop app history files on this Mac. Never accesses Keychain OAuth tokens, browser cookies, or background LLM account polling."
    )

    static let ko = AITokenBarStrings(
        pageTitle: "AI 토큰 · 한도 메뉴바",
        hubDescription: "Claude, Codex, Cursor, OpenCode, GitHub Copilot의 5시간 세션·주간 한도 게이지, 초기화 카운트다운, 오늘 토큰 사용량을 macOS 메뉴바에 실시간 표시합니다 (노치 바 없이도 독립 작동).",
        enableLabel: "메뉴바에 AI 토큰 · 한도 표시",
        enableCaption: "메뉴바에 실시간 이중 게이지 바 또는 퍼센트를 띄우고 클릭 시 상세 사용량 팝오버를 엽니다.",
        appearanceSection: "메뉴바 표시 방식",
        styleLabel: "표시 스타일",
        styleBars: "이중 게이지 바",
        stylePercent: "도구별 퍼센트",
        styleTokens: "오늘 토큰 · 예상 비용",
        styleCompact: "간단 표시 (가장 임박한 한도 + 초기화)",
        limitDisplayLabel: "한도 표기",
        limitRemaining: "남은 비율 %",
        limitUsed: "사용 비율 %",
        limitFocusLabel: "우선 표시 구간",
        providersSection: "추적할 AI 도구",
        refreshButton: "새로고침",
        openSettingsButton: "설정…",
        sessionWindowLabel: "5시간 세션",
        weeklyWindowLabel: "주간 (7일)",
        todayTokensLabel: "오늘 토큰",
        todayCostLabel: "예상 가치",
        activeNowLabel: "작업 중",
        noDataCaption: "아직 이 Mac에서 감지된 Claude·Codex·Cursor·OpenCode·Copilot 로그가 없습니다.",
        resetsInPrefix: "초기화까지",
        privacyNotice: "완전 로컬 오프라인 안전 모드: 이 Mac의 로컬 세션 로그와 공식 데스크톱 앱이 저장한 로컬 기록 파일만 읽습니다. 키체인 OAuth 토큰·브라우저 쿠키 접근이나 외부 LLM 계정 백그라운드 폴링을 절대 수행하지 않습니다."
    )

    static let ja = AITokenBarStrings(
        pageTitle: "AI トークンメニューバー",
        hubDescription: "Claude・Codex・Cursor・OpenCode・GitHub Copilot の利用枠ゲージ、リセットまでの時間、本日のトークン数をメニューバーにリアルタイム表示します。",
        enableLabel: "メニューバーに AI トークン状況を表示",
        enableCaption: "メニューバーにゲージや割合を表示し、クリックで詳細ポップオーバーを開きます。",
        appearanceSection: "メニューバー表示",
        styleLabel: "表示スタイル",
        styleBars: "デュアルゲージバー",
        stylePercent: "プロバイダ別パーセント",
        styleTokens: "本日のトークン・コスト",
        styleCompact: "コンパクト（最接近枠 + リセット）",
        limitDisplayLabel: "割合の表示",
        limitRemaining: "残り %",
        limitUsed: "使用済み %",
        limitFocusLabel: "優先ウィンドウ",
        providersSection: "監視する AI ツール",
        refreshButton: "更新",
        openSettingsButton: "設定…",
        sessionWindowLabel: "セッション (5時間)",
        weeklyWindowLabel: "週間 (7日)",
        todayTokensLabel: "本日のトークン",
        todayCostLabel: "推定コスト",
        activeNowLabel: "稼働中",
        noDataCaption: "ローカルの AI セッションログがまだ検出されていません。",
        resetsInPrefix: "リセットまで",
        privacyNotice: "完全ローカル安全モード: この Mac 上のローカルログと公式デスクトップアプリの履歴ファイルのみを読み取り、キーチェーン OAuth トークン・Cookie 読み取りやバックグラウンド API ポーリングは一切行いません。"
    )

    static let zhHans = AITokenBarStrings(
        pageTitle: "AI Token 菜单栏",
        hubDescription: "在 macOS 菜单栏实时显示 Claude、Codex、Cursor、OpenCode 和 GitHub Copilot 的额度进度条、重置倒计时和今日 Token 用量。",
        enableLabel: "在菜单栏显示 AI Token 与额度",
        enableCaption: "在菜单栏展示实时进度条或百分比，点击可查看各工具详细用量。",
        appearanceSection: "菜单栏外观",
        styleLabel: "显示样式",
        styleBars: "双层进度条",
        stylePercent: "各工具百分比",
        styleTokens: "今日 Token 与费用",
        styleCompact: "精简模式（最紧张额度 + 重置时间）",
        limitDisplayLabel: "额度数值",
        limitRemaining: "剩余 %",
        limitUsed: "已用 %",
        limitFocusLabel: "优先窗口",
        providersSection: "监控的 AI 工具",
        refreshButton: "刷新",
        openSettingsButton: "设置…",
        sessionWindowLabel: "5 小时会话",
        weeklyWindowLabel: "每周 (7 天)",
        todayTokensLabel: "今日 Token",
        todayCostLabel: "估算费用",
        activeNowLabel: "运行中",
        noDataCaption: "尚未检测到本地 Claude、Codex、Cursor、OpenCode 或 Copilot 会话记录。",
        resetsInPrefix: "重置倒计时",
        privacyNotice: "纯本地离线安全模式：仅读取本机本地会话日志与官方桌面应用本地记录，绝不读取钥匙串 OAuth 令牌、浏览器 Cookie 或在后台轮询外部 LLM 账号接口。"
    )

    static let zhTW = AITokenBarStrings(
        pageTitle: "AI Token 選單列",
        hubDescription: "在 macOS 選單列即時顯示 Claude、Codex、Cursor、OpenCode 與 GitHub Copilot 的額度進度條、重置倒數與今日 Token 用量。",
        enableLabel: "在選單列顯示 AI Token 與額度",
        enableCaption: "在選單列顯示即時進度條或百分比，點擊可檢視各工具詳細用量。",
        appearanceSection: "選單列外觀",
        styleLabel: "顯示樣式",
        styleBars: "雙層進度條",
        stylePercent: "各工具百分比",
        styleTokens: "今日 Token 與費用",
        styleCompact: "精簡模式（最緊迫額度 + 重置時間）",
        limitDisplayLabel: "額度數值",
        limitRemaining: "剩餘 %",
        limitUsed: "已用 %",
        limitFocusLabel: "優先視窗",
        providersSection: "監控的 AI 工具",
        refreshButton: "重新整理",
        openSettingsButton: "設定…",
        sessionWindowLabel: "5 小時工作階段",
        weeklyWindowLabel: "每週 (7 天)",
        todayTokensLabel: "今日 Token",
        todayCostLabel: "估算費用",
        activeNowLabel: "執行中",
        noDataCaption: "尚未偵測到本機 Claude、Codex、Cursor、OpenCode 或 Copilot 工作階段記錄。",
        resetsInPrefix: "重置倒數",
        privacyNotice: "純本機離線安全模式：僅讀取本機工作階段記錄與官方桌面應用本機紀錄，絕不讀取鑰匙圈 OAuth 權杖、瀏覽器 Cookie 或在背景輪詢外部 LLM 帳號介面。"
    )
}
