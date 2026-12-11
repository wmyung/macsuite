// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct FinderContextMenuStrings {
    let sidebarTitle: String
    let pageIntro: String
    let sectionTitle: String
    let enableLabel: String
    let caption: String
    let statusActive: String
    let statusDisabledBySystem: String
    let statusNotRegistered: String
    let statusUnavailable: String
    let registerButton: String
    let openSystemSettingsButton: String
    let itemsSectionTitle: String
    let presetAllButton: String
    let presetMinimalButton: String
    let flattenSubmenuLabel: String
    let flattenSubmenuCaption: String
    let showCopyPathLabel: String
    let showCopyPathCaption: String
    let topLevelCopyPathLabel: String
    let topLevelCopyPathCaption: String
    let showArchiveToolsLabel: String
    let showArchiveToolsCaption: String
    let showShelfLabel: String
    let showShelfCaption: String
    let showFileShareLabel: String
    let showFileShareCaption: String
    let showQuickConvertLabel: String
    let showQuickConvertCaption: String
    let showFileConverterLabel: String
    let showFileConverterCaption: String
    let showPDFToolsLabel: String
    let showPDFToolsCaption: String
    let showMediaToolsLabel: String
    let showMediaToolsCaption: String
    let showImageOCRLabel: String
    let showImageOCRCaption: String
    let showAppUninstallerLabel: String
    let showAppUninstallerCaption: String
    let systemSettingsHint: String
}

extension FeatureStrings {
    static func finderContextMenu(_ language: AppLanguage) -> FinderContextMenuStrings {
        switch language {
        case .ko: return .ko
        default: return .enUS
        }
    }
}

extension FinderContextMenuStrings {
    static let ko = FinderContextMenuStrings(
        sidebarTitle: "Finder 우클릭 메뉴",
        pageIntro: "Finder 우클릭 MacSuite 메뉴(절대 경로 복사, ZIP·7Z 압축, 임시 전송, 빠른 변환, PDF, OCR, 앱 제거, 선반)와 ⌘X/⌘V 잘라내기, F2 이름 바꾸기를 한곳에서 관리합니다.",
        sectionTitle: "Finder 우클릭 메뉴 (MacSuite >)",
        enableLabel: "Finder 우클릭 메뉴에 MacSuite 항목 표시",
        caption: "Finder나 바탕화면에서 파일·폴더를 우클릭하면 선택한 형식에 맞는 MacSuite 기능만 자동으로 모아서 보여줍니다.",
        statusActive: "Finder 확장이 활성화되어 있습니다.",
        statusDisabledBySystem: "시스템 설정에서 MacSuite Finder 확장이 꺼져 있습니다.",
        statusNotRegistered: "Finder 확장이 아직 등록되지 않았습니다.",
        statusUnavailable: "이 빌드에는 Finder 확장 번들이 포함되어 있지 않습니다.",
        registerButton: "확장 활성화 · 다시 등록",
        openSystemSettingsButton: "시스템 설정 열기",
        itemsSectionTitle: "우클릭 메뉴에 표시할 항목",
        presetAllButton: "전체 선택",
        presetMinimalButton: "핵심만 (경로 · 압축 · 선반 · 전송 · 변환)",
        flattenSubmenuLabel: "모든 항목을 우클릭 최상위에 바로 표시 (하위 메뉴 없음)",
        flattenSubmenuCaption: "MacSuite 하위 메뉴에 들어가지 않고 우클릭 메뉴에서 바로 선택할 수 있습니다.",
        showCopyPathLabel: "절대 경로 복사",
        showCopyPathCaption: "즉시 실행: 선택한 파일·폴더(여러 개는 줄바꿈 구분) 또는 빈 공간 우클릭 시 현재 폴더의 POSIX 절대 경로를 클립보드에 복사합니다.",
        topLevelCopyPathLabel: "우클릭 최상위에 바로 표시 (하위 메뉴 없이)",
        topLevelCopyPathCaption: "켜면 MacSuite 하위 메뉴에 들어가지 않고 우클릭 즉시 ‘절대 경로 복사’를 누를 수 있습니다.",
        showArchiveToolsLabel: "압축 관리 (스마트 풀기 · ZIP · 암호 압축)",
        showArchiveToolsCaption: "즉시 실행 / 창 열기: 파일·폴더를 빠르게 ZIP 압축하거나 암호·분할·7Z 설정으로 압축하고, 압축 파일을 스마트 풀기·미리보기 합니다.",
        showShelfLabel: "선반에 담기",
        showShelfCaption: "즉시 실행: 선택한 파일·폴더를 MacSuite 선반에 바로 담습니다.",
        showFileShareLabel: "임시 파일 전송",
        showFileShareCaption: "창 열기: 선택한 파일·폴더가 미리 채워진 임시 파일 공유 창을 엽니다.",
        showQuickConvertLabel: "빠른 원클릭 변환",
        showQuickConvertCaption: "즉시 실행: 문서·HWP·이미지·데이터·미디어를 대표 형식(PDF·PNG·JPG·JSON 등)으로 원본 옆에 바로 변환합니다.",
        showFileConverterLabel: "파일 변환기에서 열기",
        showFileConverterCaption: "창 열기: 지원 파일을 파일 변환기 탭에 미리 채워 엽니다.",
        showPDFToolsLabel: "PDF 도구 (편집 · 병합 · 분할 · 이미지)",
        showPDFToolsCaption: "창 열기: PDF나 여러 이미지를 선택한 경우 해당 PDF 도구 탭으로 바로 엽니다.",
        showMediaToolsLabel: "미디어 압축 및 GIF 만들기",
        showMediaToolsCaption: "창 열기: 이미지·동영상 압축과 GIF 만들기를 선택한 파일로 바로 엽니다.",
        showImageOCRLabel: "이미지 텍스트 추출 (OCR)",
        showImageOCRCaption: "즉시 실행: 이미지 안의 글자를 인식해 클립보드에 바로 복사합니다.",
        showAppUninstallerLabel: "앱(.app) 완전 제거",
        showAppUninstallerCaption: "창 열기: .app 번들을 우클릭하면 MacSuite 앱 완전 제거 창으로 바로 엽니다.",
        systemSettingsHint: "메뉴가 보이지 않으면 ‘확장 활성화 · 다시 등록’을 누르거나 시스템 설정 › 일반 › 로그인 항목 및 확장 프로그램 › 파일 제공자(Finder 확장)에서 MacSuite를 켜 주세요."
    )

    static let enUS = FinderContextMenuStrings(
        sidebarTitle: "Finder Right-Click Menu",
        pageIntro: "Manage the Finder right-click MacSuite menu (copy absolute path, ZIP/7Z archive, file share, quick convert, PDF, OCR, uninstall, shelf), ⌘X/⌘V cut & paste, and F2 rename in one place.",
        sectionTitle: "Finder right-click menu (MacSuite >)",
        enableLabel: "Show MacSuite items in Finder right-click menu",
        caption: "Right-clicking files or folders in Finder or on the Desktop reveals MacSuite actions tailored to the selected file types.",
        statusActive: "Finder extension is active.",
        statusDisabledBySystem: "The MacSuite Finder extension is turned off in System Settings.",
        statusNotRegistered: "Finder extension is not registered yet.",
        statusUnavailable: "This build does not include the Finder extension bundle.",
        registerButton: "Enable & Re-register",
        openSystemSettingsButton: "Open System Settings",
        itemsSectionTitle: "Actions shown in the menu",
        presetAllButton: "Select All",
        presetMinimalButton: "Essentials Only",
        flattenSubmenuLabel: "Show all actions directly in right-click menu (no submenu)",
        flattenSubmenuCaption: "Places enabled MacSuite actions at the top level of Finder’s right-click menu without hovering a submenu.",
        showCopyPathLabel: "Copy Absolute Path",
        showCopyPathCaption: "Immediate: copies POSIX absolute paths of selected files/folders (newline-separated) or the current folder when right-clicking empty space.",
        topLevelCopyPathLabel: "Pin directly to top-level right-click menu",
        topLevelCopyPathCaption: "When on, ‘Copy Absolute Path’ appears directly in Finder’s right-click menu without entering the MacSuite submenu.",
        showArchiveToolsLabel: "Archive Tools (Smart Extract, Quick ZIP, Encrypted Archive)",
        showArchiveToolsCaption: "Immediate / Opens window: smart-extract or preview archives, quick-ZIP selections, or configure password/7Z/split archive options.",
        showShelfLabel: "Add to Shelf",
        showShelfCaption: "Immediate: drops selected files or folders straight into the MacSuite Shelf.",
        showFileShareLabel: "Share File Link",
        showFileShareCaption: "Opens window: stages selected items in Temporary File Share ready to review and share.",
        showQuickConvertLabel: "Quick 1-Click Convert",
        showQuickConvertCaption: "Immediate: converts documents, HWP, images, data, or media to popular formats beside the source file without overwriting.",
        showFileConverterLabel: "Open in File Converter",
        showFileConverterCaption: "Opens window: pre-loads supported files into the File Converter tab.",
        showPDFToolsLabel: "PDF Tools (Edit, Merge, Split, Images)",
        showPDFToolsCaption: "Opens window: opens the matching PDF tool tab with your selected PDFs or images.",
        showMediaToolsLabel: "Media Compress & GIF Maker",
        showMediaToolsCaption: "Opens window: opens Image/Video Compressor or GIF Maker pre-loaded with your selection.",
        showImageOCRLabel: "Extract Text from Image (OCR)",
        showImageOCRCaption: "Immediate: recognizes text in the selected image and copies it to the clipboard.",
        showAppUninstallerLabel: "Uninstall App (.app)",
        showAppUninstallerCaption: "Opens window: reviews the selected .app bundle in MacSuite App Uninstaller.",
        systemSettingsHint: "If the submenu does not appear, click ‘Enable & Re-register’ or turn on MacSuite under System Settings › General › Login Items & Extensions › Finder Extensions."
    )
}
