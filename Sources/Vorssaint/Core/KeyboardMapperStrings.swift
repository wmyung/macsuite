// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for Keyboard Shortcuts, Per-Keyboard Key Remapper & Easy Korean/English Setup.
struct KeyboardMapperStrings {
    let pageTitle: String
    let hubDescription: String
    let enableLabel: String
    let enableCaption: String
    let tabShortcuts: String
    let tabHIDRemap: String
    let tabKoreanKey: String
    let homeEndLabel: String
    let homeEndCaption: String
    let addShortcutSection: String
    let hidEnableLabel: String
    let hidEnableCaption: String
    let addHIDRuleSection: String
    let restoreHIDButton: String
    let koreanPresetSection: String
    let importKarabinerButton: String
    let openTailIMEButton: String
    let popularTogglesSection: String
    let koreanWonBacktickLabel: String
    let shiftBackspaceDeleteLabel: String
    let backslashDeleteLabel: String
    let fnCmdSwapLabel: String
    let rightCmdKoreanLabel: String
    let capsLockQuickLabel: String
    let externalModifierLabel: String
    let openMouseSettingsButton: String

    init(
        pageTitle: String,
        hubDescription: String,
        enableLabel: String,
        enableCaption: String,
        tabShortcuts: String,
        tabHIDRemap: String,
        tabKoreanKey: String,
        homeEndLabel: String,
        homeEndCaption: String,
        addShortcutSection: String,
        hidEnableLabel: String,
        hidEnableCaption: String,
        addHIDRuleSection: String,
        restoreHIDButton: String,
        koreanPresetSection: String,
        importKarabinerButton: String,
        openTailIMEButton: String,
        popularTogglesSection: String = "Popular Karabiner 1-Click Toggles",
        koreanWonBacktickLabel: String = "Korean Won to Backtick (`)",
        shiftBackspaceDeleteLabel: String = "Shift + Backspace to Forward Delete",
        backslashDeleteLabel: String = "Backslash (\\) to Forward Delete",
        fnCmdSwapLabel: String = "Swap Fn (Globe) and Left Command",
        rightCmdKoreanLabel: String = "Right Command to Korean/English",
        capsLockQuickLabel: String = "Caps Lock Quick Role",
        externalModifierLabel: String = "External Keyboard Modifier Layout",
        openMouseSettingsButton: String = "Open Mouse & Bluetooth Controller Keys"
    ) {
        self.pageTitle = pageTitle
        self.hubDescription = hubDescription
        self.enableLabel = enableLabel
        self.enableCaption = enableCaption
        self.tabShortcuts = tabShortcuts
        self.tabHIDRemap = tabHIDRemap
        self.tabKoreanKey = tabKoreanKey
        self.homeEndLabel = homeEndLabel
        self.homeEndCaption = homeEndCaption
        self.addShortcutSection = addShortcutSection
        self.hidEnableLabel = hidEnableLabel
        self.hidEnableCaption = hidEnableCaption
        self.addHIDRuleSection = addHIDRuleSection
        self.restoreHIDButton = restoreHIDButton
        self.koreanPresetSection = koreanPresetSection
        self.importKarabinerButton = importKarabinerButton
        self.openTailIMEButton = openTailIMEButton
        self.popularTogglesSection = popularTogglesSection
        self.koreanWonBacktickLabel = koreanWonBacktickLabel
        self.shiftBackspaceDeleteLabel = shiftBackspaceDeleteLabel
        self.backslashDeleteLabel = backslashDeleteLabel
        self.fnCmdSwapLabel = fnCmdSwapLabel
        self.rightCmdKoreanLabel = rightCmdKoreanLabel
        self.capsLockQuickLabel = capsLockQuickLabel
        self.externalModifierLabel = externalModifierLabel
        self.openMouseSettingsButton = openMouseSettingsButton
    }
}

extension FeatureStrings {
    static func keyboardMapper(_ language: AppLanguage) -> KeyboardMapperStrings {
        switch language {
        case .ko: return .ko
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .de, .fr, .es, .it, .ptBR, .ru, .uk, .tr, .sk, .enUS: return .enUS
        }
    }
}

extension KeyboardMapperStrings {
    static let enUS = KeyboardMapperStrings(
        pageTitle: "Keyboard Mapper & Shortcuts",
        hubDescription: "Launch any app, folder, or window action with custom global shortcuts, remap keys per physical keyboard (including Fn, Cmd, Ctrl, Opt, Caps Lock, Forward Delete), and configure Korean/English switching in one click without Karabiner.",
        enableLabel: "Enable custom keyboard shortcuts & Home/End",
        enableCaption: "Runs your global app/folder/window shortcut rules and Home/End line navigation.",
        tabShortcuts: "App & Action Shortcuts",
        tabHIDRemap: "Per-Keyboard Key Remap",
        tabKoreanKey: "Korean / English Key",
        homeEndLabel: "Home / End jump to line start & end",
        homeEndCaption: "Maps Home/End to ⌘←/⌘→ and Shift+Home/End to line selection (automatically paused in Terminal apps).",
        addShortcutSection: "Add a global shortcut",
        hidEnableLabel: "Enable per-keyboard key remapping (HID)",
        hidEnableCaption: "Applies global and per-keyboard key swaps natively via macOS HID, auto-restoring on quit, crash, or uninstall.",
        addHIDRuleSection: "Add key remap rule",
        restoreHIDButton: "Restore All Keys",
        koreanPresetSection: "1-Click Korean / English Key Setup",
        importKarabinerButton: "Import from Karabiner…",
        openTailIMEButton: "Advanced TailIME Settings"
    )

    static let ko = KeyboardMapperStrings(
        pageTitle: "키보드 단축키 · 키 변경",
        hubDescription: "Karabiner 없이도 앱·폴더·창 배치·작업을 원하는 단축키로 바로 실행하고, 물리 키보드별 키 변경(Fn·Command·Control·Option·Caps Lock·앞으로 삭제 등)과 한영 전환 키를 원클릭으로 설정합니다.",
        enableLabel: "사용자 단축키 · Home/End 활성화",
        enableCaption: "앱 실행, 폴더 열기, 창 배치 단축키와 Home/End 줄 처음·끝 이동을 활성화합니다.",
        tabShortcuts: "앱 · 작업 단축키",
        tabHIDRemap: "키보드별 키 변경",
        tabKoreanKey: "한영키 간편 설정",
        homeEndLabel: "Home / End 줄 처음·끝 이동",
        homeEndCaption: "Home/End를 ⌘←/⌘→로, Shift+Home/End를 줄 선택으로 변환합니다 (터미널 앱에서는 자동 제외).",
        addShortcutSection: "새 전역 단축키 추가",
        hidEnableLabel: "물리 키보드별 키 변경 (HID) 활성화",
        hidEnableCaption: "전역 기본 규칙과 키보드별 예외(Fn↔⌘, ⌘↔⌃, \\→⌦ 등)를 macOS HID로 적용하며 종료·충돌·삭제 시 자동 원복합니다.",
        addHIDRuleSection: "키 변경 규칙 추가",
        restoreHIDButton: "모든 키 원상 복구",
        koreanPresetSection: "한영 전환 키 원클릭 설정",
        importKarabinerButton: "Karabiner 설정 가져오기…",
        openTailIMEButton: "TailIME 상세 설정",
        popularTogglesSection: "자주 쓰는 카라비너 원클릭 토글",
        koreanWonBacktickLabel: "한글 입력 시 ₩ → 백틱(`) 입력",
        shiftBackspaceDeleteLabel: "Shift + Backspace → 앞으로 삭제 (⌦)",
        backslashDeleteLabel: "\\ (백슬래시) → 앞으로 삭제 (⌦)",
        fnCmdSwapLabel: "Fn(지구본) ↔ 왼쪽 Command 맞바꾸기",
        rightCmdKoreanLabel: "오른쪽 Command → 한/영 전환 (지연 없음)",
        capsLockQuickLabel: "Caps Lock (⇪) 빠른 변경",
        externalModifierLabel: "외장 키보드 하단 보조키 배열 (매직키보드 등)",
        openMouseSettingsButton: "마우스 · 블루투스 컨트롤러 키 설정 열기"
    )

    static let ja = KeyboardMapperStrings(
        pageTitle: "キーボード・ショートカット設定",
        hubDescription: "Karabiner なしでアプリ・フォルダ・ウィンドウ操作のショートカット、キーボード別のキー入れ替え、入力切替キーを簡単に設定できます。",
        enableLabel: "カスタムショートカットと Home/End を有効化",
        enableCaption: "アプリ起動・フォルダ・ウィンドウ操作のグローバルショートカットを有効にします。",
        tabShortcuts: "アプリ・操作",
        tabHIDRemap: "キー入れ替え",
        tabKoreanKey: "韓/英キー設定",
        homeEndLabel: "Home / End で行頭・行末へ移動",
        homeEndCaption: "Home/End を ⌘←/⌘→ に、Shift 併用で行選択に変換します。",
        addShortcutSection: "新しいショートカットを追加",
        hidEnableLabel: "キーボード別キー入れ替え (HID) を有効化",
        hidEnableCaption: "macOS HID でキーを変更し、終了・アンインストール時に自動で元に戻します。",
        addHIDRuleSection: "キー入れ替えルールを追加",
        restoreHIDButton: "すべてのキーを元に戻す",
        koreanPresetSection: "ワンクリック入力切替キー設定",
        importKarabinerButton: "Karabiner から読み込む…",
        openTailIMEButton: "TailIME 詳細設定"
    )

    static let zhHans = KeyboardMapperStrings(
        pageTitle: "键盘快捷键与改键",
        hubDescription: "无需 Karabiner，即可为任意应用、文件夹或窗口操作设置全局快捷键，按物理键盘独立改键，并一键配置韩英切换键。",
        enableLabel: "启用自定义快捷键与 Home/End",
        enableCaption: "启用全局应用/文件夹/窗口快捷键及 Home/End 行首行尾跳转。",
        tabShortcuts: "应用与操作快捷键",
        tabHIDRemap: "按键盘改键",
        tabKoreanKey: "韩/英切换键",
        homeEndLabel: "Home / End 跳转行首与行尾",
        homeEndCaption: "将 Home/End 映射为 ⌘←/⌘→，Shift 组合映射为行选（终端应用自动排除）。",
        addShortcutSection: "添加全局快捷键",
        hidEnableLabel: "启用物理键盘改键 (HID)",
        hidEnableCaption: "通过 macOS HID 应用全局及单键盘改键，退出或卸载时自动还原。",
        addHIDRuleSection: "添加改键规则",
        restoreHIDButton: "还原全部按键",
        koreanPresetSection: "一键设置韩/英切换键",
        importKarabinerButton: "从 Karabiner 导入…",
        openTailIMEButton: "TailIME 高级设置"
    )

    static let zhTW = KeyboardMapperStrings(
        pageTitle: "鍵盤快速鍵與改鍵",
        hubDescription: "無需 Karabiner，即可為任意應用程式、資料夾或視窗操作設定全域快速鍵，依實體鍵盤獨立改鍵，並一鍵設定韓英切換鍵。",
        enableLabel: "啟用自訂快速鍵與 Home/End",
        enableCaption: "啟用全域應用程式/資料夾/視窗快速鍵與 Home/End 行首行尾跳轉。",
        tabShortcuts: "應用程式與操作快速鍵",
        tabHIDRemap: "依鍵盤改鍵",
        tabKoreanKey: "韓/英切換鍵",
        homeEndLabel: "Home / End 跳轉行首與行尾",
        homeEndCaption: "將 Home/End 對應為 ⌘←/⌘→，Shift 組合對應為行選（終端機自動排除）。",
        addShortcutSection: "新增全域快速鍵",
        hidEnableLabel: "啟用實體鍵盤改鍵 (HID)",
        hidEnableCaption: "透過 macOS HID 套用全域與單鍵盤改鍵，結束或解除安裝時自動還原。",
        addHIDRuleSection: "新增改鍵規則",
        restoreHIDButton: "還原全部按鍵",
        koreanPresetSection: "一鍵設定韓/英切換鍵",
        importKarabinerButton: "從 Karabiner 匯入…",
        openTailIMEButton: "TailIME 進階設定"
    )
}
