// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for PDF Page Toolkit & Universal File Format Converter.
struct PDFFileToolsStrings {
    let pageTitle: String
    let hubDescription: String
    let modeSection: String
    let tabVisualEditPDF: String
    let tabChapterSplitPDF: String
    let tabMergePDF: String
    let tabSplitEditPDF: String
    let tabPDFImages: String
    let tabFileConverter: String
    let tabArchiveManager: String
    let archiveCompressSection: String
    let archiveExtractSection: String
    let archiveFormatLabel: String
    let archiveLevelLabel: String
    let archivePasswordLabel: String
    let archiveSplitLabel: String
    let archiveExcludeJunkLabel: String
    let archiveIndividualLabel: String
    let archiveEngineSection: String
    let converterEnginesSection: String
    let archiveRecentSection: String
    let visualOpenButton: String
    let visualAppendButton: String
    let visualSaveButton: String
    let visualExtractSelectedButton: String
    let visualUndoButton: String
    let visualRedoButton: String
    let visualReverseButton: String
    let visualSelectAllButton: String
    let visualClearSelectionButton: String
    let visualDeleteSelectedButton: String
    let visualRotateSelectedButton: String
    let visualEmptyHint: String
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

struct PDFChapterSplitStrings {
    let heroCardTitle: String
    let documentToolsCardTitle: String
    let pageBrowserCardTitle: String
    let chaptersExportCardTitle: String
}

extension FeatureStrings {
    static func pdfChapterSplit(_ language: AppLanguage) -> PDFChapterSplitStrings {
        switch language {
        case .ko: return .ko
        default: return .enUS
        }
    }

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

extension PDFChapterSplitStrings {
    static let ko = PDFChapterSplitStrings(
        heroCardTitle: "PDF 챕터별 분할",
        documentToolsCardTitle: "문서 분석 및 자동 분할 도구",
        pageBrowserCardTitle: "페이지 미리보기 · 직접 챕터 나누기",
        chaptersExportCardTitle: "챕터 목록 및 저장"
    )

    static let enUS = PDFChapterSplitStrings(
        heroCardTitle: "Split PDF by Chapters",
        documentToolsCardTitle: "Document & Auto-Split Tools",
        pageBrowserCardTitle: "Visual Page Browser & Split Picker",
        chaptersExportCardTitle: "Chapters & Export"
    )
}

extension PDFFileToolsStrings {
    static let enUS = PDFFileToolsStrings(
        pageTitle: "PDF, File & Archive Tools",
        hubDescription: "Visually edit PDF pages, split PDFs by chapters/bookmarks, convert HWP/documents/images/media, and compress or extract ZIP/7Z/TAR/RAR archives with password protection and Korean CP949 filename repair.",
        modeSection: "Workspace",
        tabVisualEditPDF: "Visual Pages",
        tabChapterSplitPDF: "Chapter Split",
        tabMergePDF: "Merge PDF",
        tabSplitEditPDF: "Split & Range",
        tabPDFImages: "PDF ↔ Images",
        tabFileConverter: "File Converter",
        tabArchiveManager: "Archive Manager",
        archiveCompressSection: "Compress Files & Folders",
        archiveExtractSection: "Preview & Extract Archive",
        archiveFormatLabel: "Archive format",
        archiveLevelLabel: "Compression level",
        archivePasswordLabel: "Archive password",
        archiveSplitLabel: "Split volumes",
        archiveExcludeJunkLabel: "Exclude macOS metadata",
        archiveIndividualLabel: "Separate archive per item",
        archiveEngineSection: "Archive Engines",
        converterEnginesSection: "Layout-Preserving Document Engines (Offline)",
        archiveRecentSection: "Recent Archive Tasks",
        visualOpenButton: "Open PDF…",
        visualAppendButton: "+ Insert PDF…",
        visualSaveButton: "Save Edited PDF",
        visualExtractSelectedButton: "Extract Selected",
        visualUndoButton: "Undo",
        visualRedoButton: "Redo",
        visualReverseButton: "Reverse",
        visualSelectAllButton: "Select All",
        visualClearSelectionButton: "Deselect",
        visualDeleteSelectedButton: "Delete Selected",
        visualRotateSelectedButton: "Rotate Selected",
        visualEmptyHint: "Drop a PDF here or click Open PDF… to preview, drag to reorder, rotate, duplicate, insert, or delete pages visually.",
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
        pageTitle: "PDF · 파일 변환 · 압축 관리",
        hubDescription: "PDF 페이지 미리보기 편집·챕터별 분할(목차·북마크), HWP·문서·이미지·미디어 상호 변환과 함께 Keka·반디집처럼 암호 압축, 스마트 풀기, 미리보기 선택 해제, 한글 CP949 깨짐 복구를 로컬에서 처리합니다.",
        modeSection: "작업 선택",
        tabVisualEditPDF: "페이지 미리보기 편집",
        tabChapterSplitPDF: "챕터별 분할",
        tabMergePDF: "PDF 합치기",
        tabSplitEditPDF: "범위 분할 · 자르기",
        tabPDFImages: "PDF ↔ 이미지",
        tabFileConverter: "파일 변환",
        tabArchiveManager: "압축 관리",
        archiveCompressSection: "파일 · 폴더 압축하기",
        archiveExtractSection: "압축 파일 미리보기 · 풀기",
        archiveFormatLabel: "압축 형식",
        archiveLevelLabel: "압축률",
        archivePasswordLabel: "압축 암호",
        archiveSplitLabel: "분할 압축",
        archiveExcludeJunkLabel: "macOS 메타파일 제외",
        archiveIndividualLabel: "항목별 개별 압축",
        archiveEngineSection: "압축 엔진 상태",
        converterEnginesSection: "문서 서식 보존 변환 엔진 (오프라인)",
        archiveRecentSection: "최근 압축 · 해제 작업",
        visualOpenButton: "PDF 열기…",
        visualAppendButton: "+ PDF 페이지 추가…",
        visualSaveButton: "편집본 PDF 저장",
        visualExtractSelectedButton: "선택 페이지만 추출",
        visualUndoButton: "실행 취소",
        visualRedoButton: "다시 실행",
        visualReverseButton: "순서 뒤집기",
        visualSelectAllButton: "전체 선택",
        visualClearSelectionButton: "선택 해제",
        visualDeleteSelectedButton: "선택 삭제",
        visualRotateSelectedButton: "선택 회전",
        visualEmptyHint: "PDF 파일을 여기로 끌어다 놓거나 ‘PDF 열기…’를 눌러 페이지를 미리보기로 보면서 드래그 배열 변경·삭제·회전·추가를 해 보세요.",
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
        hubDescription: "PDF ページをプレビューしながらドラッグ並び替え・削除・回転・結合し、PDF↔画像変換や主要ファイル変換をローカルで実行します。",
        modeSection: "ワークスペース",
        tabVisualEditPDF: "プレビュー編集",
        tabChapterSplitPDF: "章ごとに分割",
        tabMergePDF: "PDF 結合",
        tabSplitEditPDF: "範囲分割・編集",
        tabPDFImages: "PDF ↔ 画像",
        tabFileConverter: "ファイル変換",
        tabArchiveManager: "圧縮・解凍",
        archiveCompressSection: "ファイル・フォルダを圧縮",
        archiveExtractSection: "アーカイブのプレビュー・解凍",
        archiveFormatLabel: "圧縮形式",
        archiveLevelLabel: "圧縮率",
        archivePasswordLabel: "パスワード保護",
        archiveSplitLabel: "分割ボリューム",
        archiveExcludeJunkLabel: "macOS 不要ファイルを除外",
        archiveIndividualLabel: "項目ごとに個別圧縮",
        archiveEngineSection: "圧縮エンジン",
        converterEnginesSection: "書式保持ドキュメント変換エンジン (オフライン)",
        archiveRecentSection: "最近の圧縮・解凍",
        visualOpenButton: "PDF を開く…",
        visualAppendButton: "+ PDF を追加…",
        visualSaveButton: "編集済み PDF を保存",
        visualExtractSelectedButton: "選択ページを抽出",
        visualUndoButton: "元に戻す",
        visualRedoButton: "やり直す",
        visualReverseButton: "順序を反転",
        visualSelectAllButton: "すべて選択",
        visualClearSelectionButton: "選択解除",
        visualDeleteSelectedButton: "選択を削除",
        visualRotateSelectedButton: "選択を回転",
        visualEmptyHint: "PDF をドロップするか開いて、プレビューを見ながらページの並び替え・削除・回転ができます。",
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
        hubDescription: "通过页面预览拖拽重排、删除、旋转和合并 PDF 页面，支持 PDF 与图片互转及常见文档、图片、数据和媒体格式转换。",
        modeSection: "工作区",
        tabVisualEditPDF: "页面预览编辑",
        tabChapterSplitPDF: "按章节拆分",
        tabMergePDF: "合并 PDF",
        tabSplitEditPDF: "范围拆分",
        tabPDFImages: "PDF ↔ 图片",
        tabFileConverter: "文件转换",
        tabArchiveManager: "压缩与解压",
        archiveCompressSection: "压缩文件与文件夹",
        archiveExtractSection: "预览与解压归档",
        archiveFormatLabel: "压缩格式",
        archiveLevelLabel: "压缩级别",
        archivePasswordLabel: "压缩密码",
        archiveSplitLabel: "分卷压缩",
        archiveExcludeJunkLabel: "排除 macOS 元数据",
        archiveIndividualLabel: "逐项单独压缩",
        archiveEngineSection: "压缩引擎状态",
        converterEnginesSection: "保留格式文档转换引擎（离线）",
        archiveRecentSection: "最近归档任务",
        visualOpenButton: "打开 PDF…",
        visualAppendButton: "+ 插入 PDF…",
        visualSaveButton: "保存编辑后的 PDF",
        visualExtractSelectedButton: "提取所选页面",
        visualUndoButton: "撤销",
        visualRedoButton: "重做",
        visualReverseButton: "反转顺序",
        visualSelectAllButton: "全选",
        visualClearSelectionButton: "取消选择",
        visualDeleteSelectedButton: "删除所选",
        visualRotateSelectedButton: "旋转所选",
        visualEmptyHint: "拖放 PDF 到此处或点击“打开 PDF…”，预览并拖拽重排、旋转或删除页面。",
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
        hubDescription: "透過頁面預覽拖曳重排、刪除、旋轉與合併 PDF 頁面，支援 PDF 與圖片互轉及常見文件、圖片、資料與媒體格式轉換。",
        modeSection: "工作區",
        tabVisualEditPDF: "頁面預覽編輯",
        tabChapterSplitPDF: "依章節分割",
        tabMergePDF: "合併 PDF",
        tabSplitEditPDF: "範圍分割",
        tabPDFImages: "PDF ↔ 圖片",
        tabFileConverter: "檔案轉換",
        tabArchiveManager: "壓縮與解壓",
        archiveCompressSection: "壓縮檔案與資料夾",
        archiveExtractSection: "預覽與解壓封存檔",
        archiveFormatLabel: "壓縮格式",
        archiveLevelLabel: "壓縮等級",
        archivePasswordLabel: "壓縮密碼",
        archiveSplitLabel: "分割壓縮",
        archiveExcludeJunkLabel: "排除 macOS 中繼資料",
        archiveIndividualLabel: "逐項單獨壓縮",
        archiveEngineSection: "壓縮引擎狀態",
        converterEnginesSection: "保留格式文件轉換引擎（離線）",
        archiveRecentSection: "最近封存作業",
        visualOpenButton: "開啟 PDF…",
        visualAppendButton: "+ 插入 PDF…",
        visualSaveButton: "儲存編輯後的 PDF",
        visualExtractSelectedButton: "擷取所選頁面",
        visualUndoButton: "復原",
        visualRedoButton: "重做",
        visualReverseButton: "反轉順序",
        visualSelectAllButton: "全選",
        visualClearSelectionButton: "取消選取",
        visualDeleteSelectedButton: "刪除所選",
        visualRotateSelectedButton: "旋轉所選",
        visualEmptyHint: "拖放 PDF 到此處或點擊「開啟 PDF…」，預覽並拖曳重排、旋轉或刪除頁面。",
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
