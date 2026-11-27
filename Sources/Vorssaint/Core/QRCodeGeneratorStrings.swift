// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized copy for the offline QR Code Generator (no em-dashes per localization invariant).
struct QRCodeGeneratorStrings {
    let pageTitle: String
    let hubDescription: String
    let inputSection: String
    let inputPlaceholder: String
    let captionPlaceholder: String
    let pasteButton: String
    let copyImageButton: String
    let savePNGButton: String
    let optionsSection: String
    let correctionLabel: String
    let sizeLabel: String
    let recentSection: String
    let emptyHint: String
    let offlineNotice: String

    static func localized(_ language: AppLanguage) -> QRCodeGeneratorStrings {
        switch language {
        case .ko:
            return QRCodeGeneratorStrings(
                pageTitle: "QR 코드 생성기",
                hubDescription: "링크나 텍스트를 오프라인에서 즉시 고해상도 QR 코드로 만들어 복사하거나 PNG로 저장합니다.",
                inputSection: "링크 또는 텍스트 입력",
                inputPlaceholder: "https://example.com 또는 원하는 텍스트를 입력하세요",
                captionPlaceholder: "하단 라벨 (선택 사항, 예: 회의실 Wi-Fi)",
                pasteButton: "붙여넣기",
                copyImageButton: "QR 이미지 복사",
                savePNGButton: "PNG 저장…",
                optionsSection: "출력 설정",
                correctionLabel: "오류 복원 레벨",
                sizeLabel: "해상도 (px)",
                recentSection: "최근 만든 QR 코드",
                emptyHint: "링크나 텍스트를 입력하면 즉시 QR 코드가 표시됩니다.",
                offlineNotice: "모든 QR 코드는 macOS CoreImage로 로컬에서 오프라인 생성되며 외부 서버로 전송되지 않습니다."
            )
        default:
            return QRCodeGeneratorStrings(
                pageTitle: "QR Code Generator",
                hubDescription: "Turn any link or text into a crisp high-resolution QR code offline, ready to copy or save as PNG.",
                inputSection: "Link or Text",
                inputPlaceholder: "https://example.com or any text",
                captionPlaceholder: "Optional bottom label (e.g. Guest Wi-Fi)",
                pasteButton: "Paste",
                copyImageButton: "Copy QR Image",
                savePNGButton: "Save PNG…",
                optionsSection: "Export Options",
                correctionLabel: "Error Correction",
                sizeLabel: "Resolution (px)",
                recentSection: "Recent QR Codes",
                emptyHint: "Type or paste a link to generate a QR code instantly.",
                offlineNotice: "All QR codes are generated locally offline via macOS CoreImage with zero network calls."
            )
        }
    }
}

extension FeatureStrings {
    static func qrCodeGenerator(_ language: AppLanguage) -> QRCodeGeneratorStrings {
        .localized(language)
    }
}
