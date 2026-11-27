// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for PDF Page Toolkit & Universal File Format Converter.
struct PDFFileToolsStrings {
    let pageTitle: String
    let hubDescription: String
    let modeSection: String
    let tabMergePDF: String
    let tabSplitEditPDF: String
    let tabPDFImages: String
    let tabFileConverter: String
    let addFilesButton: String
    let clearListButton: String
    let mergeButton: String
    let splitActionLabel: String
    let actionExtract: String
    let actionSplitEvery: String
    let actionDelete: String
    let actionRotate: String
    let pageRangeLabel: String
    let pageRangePlaceholder: String
    let splitEveryLabel: String
    let rotateAngleLabel: String
    let runPDFActionButton: String
    let pdfToImagesSection: String
    let imagesToPDFSection: String
    let imageFormatLabel: String
    let dpiLabel: String
    let exportImagesButton: String
    let createPDFFromImagesButton: String
    let converterSection: String
    let targetFormatLabel: String
    let qualityLabel: String
    let outputFolderLabel: String
    let chooseFolderButton: String
    let openFolderButton: String
    let convertButton: String
    let cancelButton: String
    let recentSection: String
    let emptyRecent: String
    let revealButton: String
    let shareTailscaleButton: String
    let dropHintPDF: String
    let dropHintFiles: String
    let ffmpegNotice: String
}

extension FeatureStrings {
    static func pdfFileTools(_ language: AppLanguage) -> PDFFileToolsStrings {
        switch language {
        case .ko: return .ko
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .de: return .de
        case .fr: return .fr
        case .es: return .es
        case .it: return .it
        case .ptBR: return .ptBR
        case .ru: return .ru
        case .uk: return .uk
        case .tr: return .tr
        case .sk: return .sk
        case .enUS: return .enUS
        }
    }
}

extension PDFFileToolsStrings {
    static let enUS = PDFFileToolsStrings(
        pageTitle: "PDF & File Converter",
        hubDescription: "Merge, split, extract, delete, or rotate PDF pages, convert PDFs to/from images, and batch-convert documents, images, data, and media locally.",
        modeSection: "Workspace",
        tabMergePDF: "Merge PDF",
        tabSplitEditPDF: "Split & Edit",
        tabPDFImages: "PDF ↔ Images",
        tabFileConverter: "File Converter",
        addFilesButton: "Add Files…",
        clearListButton: "Clear",
        mergeButton: "Merge PDFs",
        splitActionLabel: "Operation",
        actionExtract: "Extract pages",
        actionSplitEvery: "Split every N pages",
        actionDelete: "Delete pages",
        actionRotate: "Rotate pages",
        pageRangeLabel: "Page range",
        pageRangePlaceholder: "e.g. 1-3, 5, 8-10 (empty = all)",
        splitEveryLabel: "Pages per file",
        rotateAngleLabel: "Rotation",
        runPDFActionButton: "Apply & Save",
        pdfToImagesSection: "PDF to Images",
        imagesToPDFSection: "Images to PDF",
        imageFormatLabel: "Image format",
        dpiLabel: "Resolution",
        exportImagesButton: "Export Pages as Images",
        createPDFFromImagesButton: "Combine Images to PDF",
        converterSection: "Convert major file formats",
        targetFormatLabel: "Target format",
        qualityLabel: "Image quality",
        outputFolderLabel: "Output folder",
        chooseFolderButton: "Change…",
        openFolderButton: "Open",
        convertButton: "Convert Files",
        cancelButton: "Cancel",
        recentSection: "Recent outputs",
        emptyRecent: "Converted or edited files appear here.",
        revealButton: "Show in Finder",
        shareTailscaleButton: "Tailscale Link",
        dropHintPDF: "Drop PDF files here or click Add Files…",
        dropHintFiles: "Drop images, DOCX, RTF, HTML, Markdown, CSV, JSON, PLIST, or media files here",
        ffmpegNotice: "Documents, PDFs, images, and CSV/JSON/TSV/PLIST convert natively on macOS. Audio/video conversion uses ffmpeg when installed."
    )

    static let ko = PDFFileToolsStrings(
        pageTitle: "PDF 편집 · 파일 변환",
        hubDescription: "PDF 합치기·자르기·페이지 추출/삭제/회전, PDF↔이미지 변환, 그리고 문서·이미지·데이터·미디어 파일 상호 변환을 로컬에서 빠르게 처리합니다.",
        modeSection: "작업 선택",
        tabMergePDF: "PDF 합치기",
        tabSplitEditPDF: "PDF 자르기 · 편집",
        tabPDFImages: "PDF ↔ 이미지",
        tabFileConverter: "파일 변환",
        addFilesButton: "파일 추가…",
        clearListButton: "비우기",
        mergeButton: "PDF 합치기",
        splitActionLabel: "편집 작업",
        actionExtract: "페이지 추출",
        actionSplitEvery: "N페이지씩 분할",
        actionDelete: "페이지 삭제",
        actionRotate: "페이지 회전",
        pageRangeLabel: "페이지 범위",
        pageRangePlaceholder: "예: 1-3, 5, 8-10 (비우면 전체)",
        splitEveryLabel: "분할 단위(쪽)",
        rotateAngleLabel: "회전 각도",
        runPDFActionButton: "적용 및 저장",
        pdfToImagesSection: "PDF → 이미지 내보내기",
        imagesToPDFSection: "이미지 → PDF 합치기",
        imageFormatLabel: "이미지 형식",
        dpiLabel: "해상도",
        exportImagesButton: "이미지로 내보내기",
        createPDFFromImagesButton: "이미지 PDF 만들기",
        converterSection: "주요 파일 상호 변환",
        targetFormatLabel: "변환 대상 형식",
        qualityLabel: "이미지 품질",
        outputFolderLabel: "저장 폴더",
        chooseFolderButton: "변경…",
        openFolderButton: "열기",
        convertButton: "파일 변환 시작",
        cancelButton: "취소",
        recentSection: "최근 생성된 파일",
        emptyRecent: "편집하거나 변환한 파일이 여기에 표시됩니다.",
        revealButton: "Finder에서 보기",
        shareTailscaleButton: "Tailscale 공유",
        dropHintPDF: "PDF 파일을 여기로 끌어다 놓거나 파일 추가를 누르세요",
        dropHintFiles: "이미지, DOCX, RTF, HTML, Markdown, CSV, JSON, PLIST, 영상/음성 파일을 끌어다 놓으세요",
        ffmpegNotice: "PDF·이미지·문서(DOCX/RTF/HTML/MD/TXT)·데이터(CSV/JSON/TSV/PLIST)는 macOS 내장 엔진으로 오프라인 처리됩니다. 영상/음성 변환은 ffmpeg 설치 시 지원됩니다."
    )

    static let ja = PDFFileToolsStrings(
        pageTitle: "PDF 編集・ファイル変換",
        hubDescription: "PDF の結合・分割・抽出・削除・回転、PDF↔画像変換、主要ファイル形式の相互変換をローカルで実行します。",
        modeSection: "ワークスペース",
        tabMergePDF: "PDF 結合",
        tabSplitEditPDF: "分割・編集",
        tabPDFImages: "PDF ↔ 画像",
        tabFileConverter: "ファイル変換",
        addFilesButton: "ファイルを追加…",
        clearListButton: "クリア",
        mergeButton: "PDF を結合",
        splitActionLabel: "操作",
        actionExtract: "ページ抽出",
        actionSplitEvery: "N ページごとに分割",
        actionDelete: "ページ削除",
        actionRotate: "ページ回転",
        pageRangeLabel: "ページ範囲",
        pageRangePlaceholder: "例: 1-3, 5, 8-10",
        splitEveryLabel: "分割ページ数",
        rotateAngleLabel: "回転角度",
        runPDFActionButton: "適用して保存",
        pdfToImagesSection: "PDF を画像に書き出す",
        imagesToPDFSection: "画像を PDF にまとめる",
        imageFormatLabel: "画像形式",
        dpiLabel: "解像度",
        exportImagesButton: "画像として書き出す",
        createPDFFromImagesButton: "画像から PDF を作成",
        converterSection: "主要ファイル形式の相互変換",
        targetFormatLabel: "変換先形式",
        qualityLabel: "画質",
        outputFolderLabel: "出力フォルダ",
        chooseFolderButton: "変更…",
        openFolderButton: "開く",
        convertButton: "変換を開始",
        cancelButton: "キャンセル",
        recentSection: "最近の出力",
        emptyRecent: "変換・編集したファイルがここに表示されます。",
        revealButton: "Finder で表示",
        shareTailscaleButton: "Tailscale 共有",
        dropHintPDF: "PDF ファイルをドロップするか追加をクリック",
        dropHintFiles: "画像・DOCX・RTF・HTML・MD・CSV・JSON・メディアをドロップ",
        ffmpegNotice: "PDF・画像・文書・データは macOS 標準機能で変換されます。動画・音声変換には ffmpeg が必要です。"
    )

    static let zhHans = PDFFileToolsStrings(
        pageTitle: "PDF 编辑与文件转换",
        hubDescription: "本地合并、拆分、提取、删除或旋转 PDF 页面，支持 PDF 与图片互转及常见文档、图片、数据和媒体格式转换。",
        modeSection: "工作区",
        tabMergePDF: "合并 PDF",
        tabSplitEditPDF: "拆分与编辑",
        tabPDFImages: "PDF ↔ 图片",
        tabFileConverter: "文件转换",
        addFilesButton: "添加文件…",
        clearListButton: "清空",
        mergeButton: "合并 PDF",
        splitActionLabel: "操作",
        actionExtract: "提取页面",
        actionSplitEvery: "每 N 页拆分",
        actionDelete: "删除页面",
        actionRotate: "旋转页面",
        pageRangeLabel: "页码范围",
        pageRangePlaceholder: "例如 1-3, 5, 8-10",
        splitEveryLabel: "每份页数",
        rotateAngleLabel: "旋转角度",
        runPDFActionButton: "应用并保存",
        pdfToImagesSection: "PDF 转图片",
        imagesToPDFSection: "图片合并为 PDF",
        imageFormatLabel: "图片格式",
        dpiLabel: "分辨率",
        exportImagesButton: "导出为图片",
        createPDFFromImagesButton: "合成 PDF",
        converterSection: "常见文件格式互转",
        targetFormatLabel: "目标格式",
        qualityLabel: "图片质量",
        outputFolderLabel: "输出文件夹",
        chooseFolderButton: "更改…",
        openFolderButton: "打开",
        convertButton: "开始转换",
        cancelButton: "取消",
        recentSection: "最近输出",
        emptyRecent: "转换或编辑后的文件会显示在这里。",
        revealButton: "在访达中显示",
        shareTailscaleButton: "Tailscale 分享",
        dropHintPDF: "拖放 PDF 文件到此处或点击添加",
        dropHintFiles: "拖放图片、DOCX、RTF、HTML、MD、CSV、JSON 或音视频文件",
        ffmpegNotice: "PDF、图片、文档和数据均使用 macOS 原生能力离线转换；音视频转换需要安装 ffmpeg。"
    )

    static let zhTW = PDFFileToolsStrings(
        pageTitle: "PDF 編輯與檔案轉換",
        hubDescription: "在本機合併、分割、擷取、刪除或旋轉 PDF 頁面，支援 PDF 與圖片互轉及常見文件、圖片、資料與媒體格式轉換。",
        modeSection: "工作區",
        tabMergePDF: "合併 PDF",
        tabSplitEditPDF: "分割與編輯",
        tabPDFImages: "PDF ↔ 圖片",
        tabFileConverter: "檔案轉換",
        addFilesButton: "加入檔案…",
        clearListButton: "清除",
        mergeButton: "合併 PDF",
        splitActionLabel: "操作",
        actionExtract: "擷取頁面",
        actionSplitEvery: "每 N 頁分割",
        actionDelete: "刪除頁面",
        actionRotate: "旋轉頁面",
        pageRangeLabel: "頁碼範圍",
        pageRangePlaceholder: "例如 1-3, 5, 8-10",
        splitEveryLabel: "每檔頁數",
        rotateAngleLabel: "旋轉角度",
        runPDFActionButton: "套用並儲存",
        pdfToImagesSection: "PDF 轉圖片",
        imagesToPDFSection: "圖片合併為 PDF",
        imageFormatLabel: "圖片格式",
        dpiLabel: "解析度",
        exportImagesButton: "匯出為圖片",
        createPDFFromImagesButton: "建立 PDF",
        converterSection: "主要檔案格式互轉",
        targetFormatLabel: "目標格式",
        qualityLabel: "圖片品質",
        outputFolderLabel: "輸出資料夾",
        chooseFolderButton: "變更…",
        openFolderButton: "開啟",
        convertButton: "開始轉換",
        cancelButton: "取消",
        recentSection: "最近輸出",
        emptyRecent: "轉換或編輯後的檔案會顯示在這裡。",
        revealButton: "在 Finder 中顯示",
        shareTailscaleButton: "Tailscale 分享",
        dropHintPDF: "拖放 PDF 檔案到此處或點擊加入",
        dropHintFiles: "拖放圖片、DOCX、RTF、HTML、MD、CSV、JSON 或影音檔案",
        ffmpegNotice: "PDF、圖片、文件與資料皆以 macOS 原生引擎離線轉換；影音轉換需安裝 ffmpeg。"
    )

    static let de = enUS
    static let fr = enUS
    static let es = enUS
    static let it = enUS
    static let ptBR = enUS
    static let ru = enUS
    static let uk = enUS
    static let tr = enUS
    static let sk = enUS
}
