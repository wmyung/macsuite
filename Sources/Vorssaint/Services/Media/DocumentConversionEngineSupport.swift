// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Document conversion engines modeled after top open-source local converters
/// (`KnifeLemon/Filee`, `edwardkim/rhwp`, `jgm/pandoc`, `LibreOffice`, `ArtifexSoftware/pdf2docx`).
enum DocumentConversionEngine: String, CaseIterable, Identifiable, Equatable {
    case rhwp
    case libreOffice
    case pandoc
    case pdf2docx
    case markitdown
    case pdftotext
    case webKit
    case textutil
    case builtIn

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .rhwp: return "rhwp"
        case .libreOffice: return "LibreOffice"
        case .pandoc: return "Pandoc"
        case .pdf2docx: return "pdf2docx"
        case .markitdown: return "MarkItDown"
        case .pdftotext: return "pdftotext"
        case .webKit: return "WebKit"
        case .textutil: return "textutil"
        case .builtIn: return "MacSuite"
        }
    }

    func roleSummary(isKo: Bool) -> String {
        switch self {
        case .rhwp:
            return isKo
                ? "HWP·HWPX 전문 조판 엔진 (표·병합셀·수식·이미지 보존 PDF/HWPX/MD 및 PDF→HWPX)"
                : "Native Rust HWP/HWPX typesetting engine (preserves tables, equations & images)"
        case .libreOffice:
            return isKo
                ? "DOC·DOCX·PPTX·XLSX·ODT·PDF 원본 레이아웃·표·이미지 보존 변환"
                : "Full Office suite layout-preserving engine (DOC/DOCX/PPTX/XLSX/ODT/PDF)"
        case .pandoc:
            return isKo
                ? "Markdown·DOCX·HTML·RTF·ODT 제목·표·목록·코드 구조 보존 변환"
                : "Structural markup converter preserving headings, tables, lists & links"
        case .pdf2docx:
            return isKo
                ? "PDF → DOCX 표·다단·이미지 고정밀 레이아웃 복원 (PyMuPDF 기반)"
                : "Geometry-inferred PDF to editable DOCX layout & table recovery"
        case .markitdown:
            return isKo
                ? "PDF·오피스 문서 → 구조화 Markdown 변환"
                : "Structured office & PDF to Markdown extraction"
        case .pdftotext:
            return isKo
                ? "PDF 레이아웃 정렬 텍스트 추출 (Poppler)"
                : "Poppler layout-preserving PDF text extraction"
        case .webKit:
            return isKo
                ? "macOS 내장 HTML·Markdown A4 페이지네이션 PDF 렌더러 (오프라인)"
                : "Built-in offline macOS WebKit paginated A4 HTML/Markdown PDF engine"
        case .textutil:
            return isKo
                ? "macOS 기본 문서 변환 폴백"
                : "macOS basic document fallback"
        case .builtIn:
            return isKo
                ? "MacSuite 내장 오프라인 파서"
                : "MacSuite built-in offline parser"
        }
    }
}

enum DocumentConversionFidelity: String, Equatable {
    case high
    case standard
    case basic

    func label(isKo: Bool) -> String {
        switch self {
        case .high:
            return isKo ? "고품질 서식 보존" : "High-fidelity layout"
        case .standard:
            return isKo ? "구조 · 표 보존" : "Structure & tables preserved"
        case .basic:
            return isKo ? "기본 서식 (엔진 설치 권장)" : "Basic formatting (engine recommended)"
        }
    }
}

/// Pinned official GitHub Release metadata for `edwardkim/rhwp` (MIT license).
enum RhwpReleaseSpec {
    static let version = "0.9.2"
    static let downloadURLString =
        "https://github.com/edwardkim/rhwp/releases/download/v0.9.2/rhwp-v0.9.2-macos-aarch64.tar.gz"
    static let pinnedSHA256 =
        "16057b0cfb504b7e920280830f0362e46e1973202089dba25c83174f9978d738"
    static let approximateSizeLabel = "28 MB"
    static let pdf2DocxVersion = "0.5.13"

    static func managedEnginesRoot(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent(hostBundleID, isDirectory: true)
            .appendingPathComponent("engines", isDirectory: true)
    }

    static func managedRhwpDirectory(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        managedEnginesRoot(hostBundleID: hostBundleID).appendingPathComponent("rhwp", isDirectory: true)
    }

    static func managedRhwpBinaryURL(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        managedRhwpDirectory(hostBundleID: hostBundleID).appendingPathComponent("rhwp", isDirectory: false)
    }

    static func managedPdf2DocxDirectory(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        managedEnginesRoot(hostBundleID: hostBundleID).appendingPathComponent("pdf2docx", isDirectory: true)
    }

    static func managedPdf2DocxBinaryURL(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        managedPdf2DocxDirectory(hostBundleID: hostBundleID)
            .appendingPathComponent(".venv/bin/pdf2docx", isDirectory: false)
    }
}

/// Pinned official The Document Foundation macOS Apple Silicon release metadata for LibreOffice (MPL-2.0).
enum LibreOfficeReleaseSpec {
    static let version = "26.2.7"
    static let downloadURLString =
        "https://download.documentfoundation.org/libreoffice/stable/26.2.7/mac/aarch64/LibreOffice_26.2.7_MacOS_aarch64.dmg"
    static let pinnedSHA256 =
        "58601808ae2b919c82dc7c4d6a26389de0e167f344ca48e5b6c9189218eb95ae"
    static let approximateSizeLabel = "284 MB"

    static func managedAppURL(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        RhwpReleaseSpec.managedEnginesRoot(hostBundleID: hostBundleID)
            .appendingPathComponent("LibreOffice.app", isDirectory: true)
    }

    static func managedSofficeBinaryURL(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite") -> URL {
        managedAppURL(hostBundleID: hostBundleID)
            .appendingPathComponent("Contents/MacOS/soffice", isDirectory: false)
    }
}

/// Snapshot of available conversion engines on the local Mac (both MacSuite-managed and system/Homebrew).
struct DocumentEngineAvailability: Equatable {
    var rhwpPath: String?
    var libreOfficePath: String?
    var hasLibreOfficeH2Orestart: Bool = false
    var pandocPath: String?
    var pdf2docxPath: String?
    var markitdownPath: String?
    var pdftotextPath: String?
    var uvPath: String?
    var python3Path: String?

    var hasRhwp: Bool { rhwpPath != nil }
    var hasLibreOffice: Bool { libreOfficePath != nil }
    var hasPandoc: Bool { pandocPath != nil }
    var hasPdf2Docx: Bool { pdf2docxPath != nil }
    var hasMarkitdown: Bool { markitdownPath != nil }
    var hasPdftotext: Bool { pdftotextPath != nil }
    var canInstallPdf2Docx: Bool { uvPath != nil || python3Path != nil }

    static func detect(
        hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite",
        homeDirectory: String = NSHomeDirectory(),
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> DocumentEngineAvailability {
        let managedRhwp = RhwpReleaseSpec.managedRhwpBinaryURL(hostBundleID: hostBundleID).path
        let managedLibreOffice = LibreOfficeReleaseSpec.managedSofficeBinaryURL(hostBundleID: hostBundleID).path
        let managedPdf2Docx = RhwpReleaseSpec.managedPdf2DocxBinaryURL(hostBundleID: hostBundleID).path

        let rhwpCandidates = [
            managedRhwp,
            "/opt/homebrew/bin/rhwp",
            "/usr/local/bin/rhwp",
            "\(homeDirectory)/.cargo/bin/rhwp",
            "\(homeDirectory)/.local/bin/rhwp",
        ]
        let libreOfficeCandidates = [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            managedLibreOffice,
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice",
        ]
        let pandocCandidates = [
            "/opt/homebrew/bin/pandoc",
            "/usr/local/bin/pandoc",
            "\(homeDirectory)/.local/bin/pandoc",
        ]
        let pdf2docxCandidates = [
            managedPdf2Docx,
            "/opt/homebrew/bin/pdf2docx",
            "/usr/local/bin/pdf2docx",
            "\(homeDirectory)/.local/bin/pdf2docx",
        ]
        let markitdownCandidates = [
            "/opt/homebrew/bin/markitdown",
            "/usr/local/bin/markitdown",
            "\(homeDirectory)/.local/bin/markitdown",
        ]
        let pdftotextCandidates = [
            "/opt/homebrew/bin/pdftotext",
            "/usr/local/bin/pdftotext",
        ]
        let uvCandidates = [
            "\(homeDirectory)/.local/bin/uv",
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
        ]
        let python3Candidates = [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]

        let loPath = libreOfficeCandidates.first(where: isExecutable)
        let hasH2O: Bool = {
            guard loPath != nil else { return false }
            let userExtDir = "\(homeDirectory)/Library/Application Support/LibreOffice/4/user/uno_packages/cache/uno_packages"
            if fileExists(userExtDir),
               let enumerator = FileManager.default.enumerator(atPath: userExtDir) {
                for case let item as String in enumerator {
                    if item.lowercased().contains("h2orestart") {
                        return true
                    }
                }
            }
            let sharedExtDir = "/Applications/LibreOffice.app/Contents/Resources/extensions"
            if fileExists(sharedExtDir),
               let entries = try? FileManager.default.contentsOfDirectory(atPath: sharedExtDir),
               entries.contains(where: { $0.lowercased().contains("h2orestart") }) {
                return true
            }
            return false
        }()

        return DocumentEngineAvailability(
            rhwpPath: rhwpCandidates.first(where: isExecutable),
            libreOfficePath: loPath,
            hasLibreOfficeH2Orestart: hasH2O,
            pandocPath: pandocCandidates.first(where: isExecutable),
            pdf2docxPath: pdf2docxCandidates.first(where: isExecutable),
            markitdownPath: markitdownCandidates.first(where: isExecutable),
            pdftotextPath: pdftotextCandidates.first(where: isExecutable),
            uvPath: uvCandidates.first(where: isExecutable),
            python3Path: python3Candidates.first(where: isExecutable)
        )
    }
}

/// One concrete execution step in a single- or multi-step conversion pipeline.
enum DocumentConversionStep: Equatable {
    case directCopy
    case rhwpExportPDF
    case rhwpExportPDFDirect
    case rhwpExportHWPX
    case rhwpConvertToHWP
    case rhwpExportMarkdown
    case rhwpExportText
    case rhwpImportPDF(target: FileConversionFormat) // .hwpx or .hwp
    case libreOfficeConvert(targetFilter: String, inFilter: String?)
    case pandocConvert(fromFormat: String?, toFormat: String, standalone: Bool, embedResources: Bool)
    case pdf2docxConvert
    case markitdownConvert
    case pdftotextLayout
    case webKitHTMLToPDF
    case builtInMarkdownToHTML
    case builtInHTMLToMarkdown
    case builtInHWPExtract(target: FileConversionFormat) // .html, .md, .txt
    case builtInPDFStructuredExtract(target: FileConversionFormat) // .html, .md, .txt
    case builtInPlainTextToHTML
    case textutilConvert(format: String)
}

/// Planned conversion pipeline with fidelity metadata and user-facing engine badge.
struct DocumentConversionRoute: Equatable {
    let steps: [DocumentConversionStep]
    let primaryEngine: DocumentConversionEngine
    let engineSummary: String
    let fidelity: DocumentConversionFidelity
    let recommendedEngine: DocumentConversionEngine?
    let unsupportedReasonKo: String?
    let unsupportedReasonEn: String?

    var isSupported: Bool { !steps.isEmpty && unsupportedReasonKo == nil }

    /// Returns `true` when the missing recommended engine can be automatically downloaded and installed
    /// by MacSuite on demand so print-exact conversion works with zero manual setup.
    func canAutoInstallRecommendedEngine(with engines: DocumentEngineAvailability) -> Bool {
        guard let rec = recommendedEngine else { return false }
        switch rec {
        case .rhwp, .libreOffice:
            return true
        case .pdf2docx:
            return engines.canInstallPdf2Docx
        default:
            return false
        }
    }

    func unsupportedMessage(isKo: Bool) -> String? {
        isKo ? unsupportedReasonKo : unsupportedReasonEn
    }
}

/// Pure, unit-testable multi-engine document conversion route planner.
/// Picks the highest-fidelity layout-preserving route automatically based on available engines,
/// inspired by `KnifeLemon/Filee`'s RoutePlanner and `edwardkim/rhwp`.
enum DocumentConversionRouter {
    static let officeWordExtensions: Set<String> = ["doc", "docx", "rtf", "odt"]
    static let officePresentationExtensions: Set<String> = ["pptx", "ppt", "odp"]
    static let officeSpreadsheetExtensions: Set<String> = ["xlsx", "xls", "ods"]

    static func planRoute(
        sourceExtension rawExt: String,
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        let ext = rawExt.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))

        // 1. HWP / HWPX
        if ext == "hwp" || ext == "hwpx" {
            return planHWP(ext: ext, target: target, engines: engines)
        }

        // 2. PDF -> editable documents / markup
        if ext == "pdf" {
            return planFromPDF(target: target, engines: engines)
        }

        // 3. Markdown
        if ext == "md" || ext == "markdown" {
            return planFromMarkdown(target: target, engines: engines)
        }

        // 4. HTML
        if ext == "html" || ext == "htm" {
            return planFromHTML(target: target, engines: engines)
        }

        // 5. Plain text
        if ext == "txt" {
            return planFromPlainText(target: target, engines: engines)
        }

        // 6. Presentations & Spreadsheets (PPTX/PPT/ODP/XLSX/XLS/ODS)
        if officePresentationExtensions.contains(ext) || officeSpreadsheetExtensions.contains(ext) {
            return planFromOfficeDeckOrSheet(ext: ext, target: target, engines: engines)
        }

        // 7. Word / Rich Text / OpenDocument (DOC, DOCX, RTF, ODT)
        if officeWordExtensions.contains(ext) {
            return planFromOfficeWord(ext: ext, target: target, engines: engines)
        }

        return unsupported(
            ko: "지원하지 않는 문서 변환 경로입니다 (\(ext.uppercased()) → \(target.displayLabel)).",
            en: "Unsupported document conversion route (\(ext.uppercased()) -> \(target.displayLabel))."
        )
    }

    // MARK: - HWP / HWPX Routes

    private static func planHWP(
        ext: String,
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        switch target {
        case .pdf:
            if engines.hasRhwp {
                return DocumentConversionRoute(
                    steps: [.rhwpExportPDF],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice && engines.hasLibreOfficeH2Orestart {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "pdf", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice (H2Orestart)",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            // Never silently degrade HWP/HWPX → PDF into stripped plain-text HTML.
            // MacSuite automatically installs `rhwp` on demand to preserve exact print layout, tables, and text.
            return unsupported(
                ko: "HWP/HWPX 문서를 인쇄 모양·표·서식 그대로 PDF로 변환하려면 rhwp 엔진이 필요합니다. 변환 시 자동으로 설치됩니다.",
                en: "Print-exact HWP/HWPX to PDF conversion requires the rhwp engine (auto-installed on demand).",
                recommended: .rhwp
            )

        case .hwpx:
            if ext == "hwpx" {
                return directCopyRoute()
            }
            if engines.hasRhwp {
                return DocumentConversionRoute(
                    steps: [.rhwpExportHWPX],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "HWP → HWPX 변환에는 rhwp 엔진이 필요합니다. 아래 ‘변환 엔진’에서 원클릭으로 설치해 주세요.",
                en: "HWP to HWPX conversion requires the rhwp engine. Install it in 1 click under Conversion Engines below.",
                recommended: .rhwp
            )

        case .hwp:
            if engines.hasRhwp {
                return DocumentConversionRoute(
                    steps: [.rhwpConvertToHWP],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "HWP5 변환에는 rhwp 엔진이 필요합니다. 아래 ‘변환 엔진’에서 원클릭으로 설치해 주세요.",
                en: "Converting to HWP requires the rhwp engine. Install it in 1 click under Conversion Engines below.",
                recommended: .rhwp
            )

        case .docx:
            if engines.hasLibreOffice && engines.hasLibreOfficeH2Orestart {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "docx", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice (H2Orestart)",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasRhwp && engines.hasPdf2Docx {
                return DocumentConversionRoute(
                    steps: [.rhwpExportPDF, .pdf2docxConvert],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp → pdf2docx",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasRhwp && engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.rhwpExportPDF, .libreOfficeConvert(targetFilter: "docx", inFilter: "writer_pdf_import")],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp → LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if !engines.hasRhwp {
                return unsupported(
                    ko: "HWP/HWPX → DOCX 서식 보존 변환에는 rhwp 엔진이 필요합니다. 변환 시 자동으로 설치됩니다.",
                    en: "Layout-preserving HWP/HWPX to DOCX conversion requires rhwp (auto-installed on demand).",
                    recommended: .rhwp
                )
            }
            let nextEngine: DocumentConversionEngine = engines.canInstallPdf2Docx ? .pdf2docx : .libreOffice
            return unsupported(
                ko: "HWP/HWPX → DOCX 레이아웃 복원에는 \(nextEngine.shortLabel) 엔진이 필요합니다. 변환 시 자동으로 설치됩니다.",
                en: "HWP/HWPX to DOCX layout recovery requires \(nextEngine.shortLabel) (auto-installed on demand).",
                recommended: nextEngine
            )

        case .odt:
            if engines.hasLibreOffice && engines.hasLibreOfficeH2Orestart {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "odt", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice (H2Orestart)",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasRhwp && engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.rhwpExportMarkdown, .pandocConvert(fromFormat: "gfm", toFormat: "odt", standalone: true, embedResources: false)],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp → Pandoc",
                    fidelity: .standard,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.builtInHWPExtract(target: .html), .libreOfficeConvert(targetFilter: "odt", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "MacSuite → LibreOffice",
                    fidelity: .basic,
                    recommendedEngine: .rhwp,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "ODT 변환에는 LibreOffice 또는 Pandoc이 필요합니다.",
                en: "ODT conversion requires LibreOffice or Pandoc.",
                recommended: .libreOffice
            )

        case .md:
            if engines.hasRhwp {
                return DocumentConversionRoute(
                    steps: [.rhwpExportMarkdown],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInHWPExtract(target: .md)],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .standard,
                recommendedEngine: .rhwp,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .html:
            if engines.hasLibreOffice && engines.hasLibreOfficeH2Orestart {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "html", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice (H2Orestart)",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasRhwp && engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.rhwpExportMarkdown, .pandocConvert(fromFormat: "gfm", toFormat: "html5", standalone: true, embedResources: true)],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp → Pandoc",
                    fidelity: .standard,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInHWPExtract(target: .html)],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .standard,
                recommendedEngine: .rhwp,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .rtf:
            if engines.hasLibreOffice && engines.hasLibreOfficeH2Orestart {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "rtf", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice (H2Orestart)",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasRhwp && engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.rhwpExportMarkdown, .pandocConvert(fromFormat: "gfm", toFormat: "rtf", standalone: true, embedResources: false)],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp → Pandoc",
                    fidelity: .standard,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInHWPExtract(target: .html), .textutilConvert(format: "rtf")],
                primaryEngine: .textutil,
                engineSummary: "MacSuite → textutil",
                fidelity: .basic,
                recommendedEngine: .rhwp,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .txt:
            if engines.hasRhwp {
                return DocumentConversionRoute(
                    steps: [.rhwpExportText],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInHWPExtract(target: .txt)],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        default:
            return unsupported(
                ko: "HWP 문서는 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "HWP documents cannot be converted to \(target.displayLabel)."
            )
        }
    }

    // MARK: - PDF -> Editable Documents

    private static func planFromPDF(
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        switch target {
        case .docx:
            if engines.hasPdf2Docx {
                return DocumentConversionRoute(
                    steps: [.pdf2docxConvert],
                    primaryEngine: .pdf2docx,
                    engineSummary: "pdf2docx",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "docx", inFilter: "writer_pdf_import")],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: .pdf2docx,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "PDF → DOCX 레이아웃 보존 변환에는 pdf2docx 또는 LibreOffice가 필요합니다. 아래 ‘변환 엔진’에서 설치해 주세요.",
                en: "Layout-preserving PDF to DOCX conversion requires pdf2docx or LibreOffice. Install one under Conversion Engines below.",
                recommended: .pdf2docx
            )

        case .hwpx, .hwp:
            if engines.hasRhwp {
                return DocumentConversionRoute(
                    steps: [.rhwpImportPDF(target: target)],
                    primaryEngine: .rhwp,
                    engineSummary: "rhwp",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "PDF → \(target.displayLabel) 변환에는 rhwp 엔진이 필요합니다. 아래 ‘변환 엔진’에서 원클릭으로 설치해 주세요.",
                en: "PDF to \(target.displayLabel) conversion requires the rhwp engine. Install it in 1 click under Conversion Engines below.",
                recommended: .rhwp
            )

        case .odt:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "odt", inFilter: "writer_pdf_import")],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "PDF → ODT 변환에는 LibreOffice가 필요합니다.",
                en: "PDF to ODT conversion requires LibreOffice.",
                recommended: .libreOffice
            )

        case .html:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "html", inFilter: "writer_pdf_import")],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInPDFStructuredExtract(target: .html)],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite PDFKit",
                fidelity: .standard,
                recommendedEngine: .libreOffice,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .rtf:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "rtf", inFilter: "writer_pdf_import")],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInPDFStructuredExtract(target: .html), .textutilConvert(format: "rtf")],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite → textutil",
                fidelity: .standard,
                recommendedEngine: .libreOffice,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .md:
            if engines.hasMarkitdown {
                return DocumentConversionRoute(
                    steps: [.markitdownConvert],
                    primaryEngine: .markitdown,
                    engineSummary: "MarkItDown",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasPdf2Docx && engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pdf2docxConvert, .pandocConvert(fromFormat: "docx", toFormat: "gfm", standalone: false, embedResources: false)],
                    primaryEngine: .pdf2docx,
                    engineSummary: "pdf2docx → Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice && engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [
                        .libreOfficeConvert(targetFilter: "docx", inFilter: "writer_pdf_import"),
                        .pandocConvert(fromFormat: "docx", toFormat: "gfm", standalone: false, embedResources: false),
                    ],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice → Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInPDFStructuredExtract(target: .md)],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite PDFKit",
                fidelity: .standard,
                recommendedEngine: .libreOffice,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .txt:
            if engines.hasPdftotext {
                return DocumentConversionRoute(
                    steps: [.pdftotextLayout],
                    primaryEngine: .pdftotext,
                    engineSummary: "pdftotext",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInPDFStructuredExtract(target: .txt)],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite PDFKit",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        default:
            return unsupported(
                ko: "PDF는 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "PDF cannot be converted to \(target.displayLabel)."
            )
        }
    }

    // MARK: - Office Word / RTF / ODT Routes

    private static func planFromOfficeWord(
        ext: String,
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        if (ext == "docx" && target == .docx)
            || (ext == "rtf" && target == .rtf)
            || (ext == "odt" && target == .odt) {
            return directCopyRoute()
        }

        let pandocFrom: String? = {
            switch ext {
            case "docx": return "docx"
            case "odt": return "odt"
            case "rtf": return "rtf"
            default: return nil // legacy binary .doc is not read directly by Pandoc
            }
        }()

        switch target {
        case .pdf:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "pdf", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            // Never silently degrade DOCX/DOC/RTF/ODT → PDF through textutil or Pandoc HTML (which breaks
            // page layout, margins, headers/footers, and complex tables). Auto-install LibreOffice instead.
            return unsupported(
                ko: "\(ext.uppercased()) 문서를 인쇄 모양·표·서식 그대로 PDF로 변환하려면 LibreOffice 엔진이 필요합니다. 변환 시 자동으로 설치됩니다.",
                en: "Print-exact \(ext.uppercased()) to PDF conversion requires LibreOffice (auto-installed on demand).",
                recommended: .libreOffice
            )

        case .docx, .rtf, .odt:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: target.rawValue, inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if let from = pandocFrom, engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: from, toFormat: target.rawValue, standalone: true, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if target != .odt && ext != "odt" {
                return DocumentConversionRoute(
                    steps: [.textutilConvert(format: target.rawValue)],
                    primaryEngine: .textutil,
                    engineSummary: "textutil",
                    fidelity: .basic,
                    recommendedEngine: .libreOffice,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "\(ext.uppercased()) → \(target.displayLabel) 변환에는 LibreOffice가 필요합니다.",
                en: "Converting \(ext.uppercased()) to \(target.displayLabel) requires LibreOffice.",
                recommended: .libreOffice
            )

        case .html:
            if let from = pandocFrom, engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: from, toFormat: "html5", standalone: true, embedResources: true)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "html", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if ext != "odt" {
                return DocumentConversionRoute(
                    steps: [.textutilConvert(format: "html")],
                    primaryEngine: .textutil,
                    engineSummary: "textutil",
                    fidelity: .basic,
                    recommendedEngine: .pandoc,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "ODT → HTML 변환에는 LibreOffice 또는 Pandoc이 필요합니다.",
                en: "ODT to HTML conversion requires LibreOffice or Pandoc.",
                recommended: .libreOffice
            )

        case .md:
            if let from = pandocFrom, engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: from, toFormat: "gfm", standalone: false, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if ext == "doc", engines.hasLibreOffice, engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [
                        .libreOfficeConvert(targetFilter: "docx", inFilter: nil),
                        .pandocConvert(fromFormat: "docx", toFormat: "gfm", standalone: false, embedResources: false),
                    ],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice → Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasMarkitdown && ext == "docx" {
                return DocumentConversionRoute(
                    steps: [.markitdownConvert],
                    primaryEngine: .markitdown,
                    engineSummary: "MarkItDown",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "html", inFilter: nil), .builtInHTMLToMarkdown],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice → MacSuite",
                    fidelity: .standard,
                    recommendedEngine: .pandoc,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if ext != "odt" {
                return DocumentConversionRoute(
                    steps: [.textutilConvert(format: "html"), .builtInHTMLToMarkdown],
                    primaryEngine: .builtIn,
                    engineSummary: "textutil → MacSuite",
                    fidelity: .standard,
                    recommendedEngine: .pandoc,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "ODT → Markdown 변환에는 Pandoc 또는 LibreOffice가 필요합니다.",
                en: "ODT to Markdown conversion requires Pandoc or LibreOffice.",
                recommended: .pandoc
            )

        case .hwpx:
            guard engines.hasRhwp else {
                return unsupported(
                    ko: "HWPX 생성에는 rhwp 엔진이 필요합니다. 아래 ‘변환 엔진’에서 원클릭으로 설치해 주세요.",
                    en: "Creating HWPX files requires the rhwp engine. Install it in 1 click under Conversion Engines below.",
                    recommended: .rhwp
                )
            }
            let toPDF = planFromOfficeWord(ext: ext, target: .pdf, engines: engines)
            guard toPDF.isSupported else { return toPDF }
            return DocumentConversionRoute(
                steps: toPDF.steps + [.rhwpImportPDF(target: .hwpx)],
                primaryEngine: .rhwp,
                engineSummary: "\(toPDF.engineSummary) → rhwp",
                fidelity: toPDF.fidelity,
                recommendedEngine: toPDF.recommendedEngine,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        case .txt:
            if let from = pandocFrom, engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: from, toFormat: "plain", standalone: false, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "txt", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.textutilConvert(format: "txt")],
                primaryEngine: .textutil,
                engineSummary: "textutil",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )

        default:
            return unsupported(
                ko: "\(ext.uppercased()) 문서는 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "\(ext.uppercased()) cannot be converted to \(target.displayLabel)."
            )
        }
    }

    // MARK: - Office Presentations & Spreadsheets (PPTX/PPT/ODP/XLSX/XLS/ODS)

    private static func planFromOfficeDeckOrSheet(
        ext: String,
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        switch target {
        case .pdf:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "pdf", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "\(ext.uppercased()) → PDF 레이아웃 변환에는 LibreOffice가 필요합니다 (`brew install --cask libreoffice`).",
                en: "Converting \(ext.uppercased()) to PDF requires LibreOffice (`brew install --cask libreoffice`).",
                recommended: .libreOffice
            )

        case .html:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "html", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "\(ext.uppercased()) → HTML 변환에는 LibreOffice가 필요합니다.",
                en: "Converting \(ext.uppercased()) to HTML requires LibreOffice.",
                recommended: .libreOffice
            )

        case .md:
            if engines.hasMarkitdown {
                return DocumentConversionRoute(
                    steps: [.markitdownConvert],
                    primaryEngine: .markitdown,
                    engineSummary: "MarkItDown",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                let step2: DocumentConversionStep = engines.hasPandoc
                    ? .pandocConvert(fromFormat: "html", toFormat: "gfm", standalone: false, embedResources: false)
                    : .builtInHTMLToMarkdown
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "html", inFilter: nil), step2],
                    primaryEngine: .libreOffice,
                    engineSummary: engines.hasPandoc ? "LibreOffice → Pandoc" : "LibreOffice → MacSuite",
                    fidelity: .standard,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "\(ext.uppercased()) → Markdown 변환에는 LibreOffice 또는 MarkItDown이 필요합니다.",
                en: "Converting \(ext.uppercased()) to Markdown requires LibreOffice or MarkItDown.",
                recommended: .libreOffice
            )

        case .csv:
            guard officeSpreadsheetExtensions.contains(ext) else {
                return unsupported(
                    ko: "CSV 변환은 스프레드시트(XLSX/XLS/ODS)에서만 지원됩니다.",
                    en: "CSV conversion is only supported for spreadsheets (XLSX/XLS/ODS)."
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "csv", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "\(ext.uppercased()) → CSV 변환에는 LibreOffice가 필요합니다.",
                en: "Converting \(ext.uppercased()) to CSV requires LibreOffice.",
                recommended: .libreOffice
            )

        case .txt:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: "txt", inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .standard,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "\(ext.uppercased()) → TXT 변환에는 LibreOffice가 필요합니다.",
                en: "Converting \(ext.uppercased()) to TXT requires LibreOffice.",
                recommended: .libreOffice
            )

        default:
            return unsupported(
                ko: "\(ext.uppercased()) 문서는 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "\(ext.uppercased()) cannot be converted to \(target.displayLabel)."
            )
        }
    }

    // MARK: - Markdown / HTML / Plain Text Routes

    private static func planFromMarkdown(
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        switch target {
        case .md:
            return directCopyRoute()
        case .txt:
            return DocumentConversionRoute(
                steps: [.directCopy],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .high,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .html:
            if engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: "gfm", toFormat: "html5", standalone: true, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInMarkdownToHTML],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .high,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .pdf:
            if engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [
                        .pandocConvert(fromFormat: "gfm", toFormat: "html5", standalone: true, embedResources: false),
                        .webKitHTMLToPDF,
                    ],
                    primaryEngine: .webKit,
                    engineSummary: "Pandoc → WebKit",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInMarkdownToHTML, .webKitHTMLToPDF],
                primaryEngine: .webKit,
                engineSummary: "MacSuite → WebKit",
                fidelity: .high,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .docx, .rtf, .odt:
            if engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: "gfm", toFormat: target.rawValue, standalone: true, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.builtInMarkdownToHTML, .libreOfficeConvert(targetFilter: target.rawValue, inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "MacSuite → LibreOffice",
                    fidelity: .standard,
                    recommendedEngine: .pandoc,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if target != .odt {
                return DocumentConversionRoute(
                    steps: [.builtInMarkdownToHTML, .textutilConvert(format: target.rawValue)],
                    primaryEngine: .textutil,
                    engineSummary: "MacSuite → textutil",
                    fidelity: .standard,
                    recommendedEngine: .pandoc,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "Markdown → ODT 변환에는 Pandoc 또는 LibreOffice가 필요합니다.",
                en: "Markdown to ODT conversion requires Pandoc or LibreOffice.",
                recommended: .pandoc
            )
        case .hwpx:
            guard engines.hasRhwp else {
                return unsupported(
                    ko: "Markdown → HWPX 변환에는 rhwp 엔진이 필요합니다.",
                    en: "Markdown to HWPX conversion requires the rhwp engine.",
                    recommended: .rhwp
                )
            }
            let toPDF = planFromMarkdown(target: .pdf, engines: engines)
            return DocumentConversionRoute(
                steps: toPDF.steps + [.rhwpImportPDF(target: .hwpx)],
                primaryEngine: .rhwp,
                engineSummary: "\(toPDF.engineSummary) → rhwp",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        default:
            return unsupported(
                ko: "Markdown은 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "Markdown cannot be converted to \(target.displayLabel)."
            )
        }
    }

    private static func planFromHTML(
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        switch target {
        case .html:
            return directCopyRoute()
        case .pdf:
            return DocumentConversionRoute(
                steps: [.webKitHTMLToPDF],
                primaryEngine: .webKit,
                engineSummary: "WebKit",
                fidelity: .high,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .md:
            if engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: "html", toFormat: "gfm", standalone: false, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInHTMLToMarkdown],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .standard,
                recommendedEngine: .pandoc,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .docx, .rtf, .odt:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: target.rawValue, inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if engines.hasPandoc {
                return DocumentConversionRoute(
                    steps: [.pandocConvert(fromFormat: "html", toFormat: target.rawValue, standalone: true, embedResources: false)],
                    primaryEngine: .pandoc,
                    engineSummary: "Pandoc",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if target != .odt {
                return DocumentConversionRoute(
                    steps: [.textutilConvert(format: target.rawValue)],
                    primaryEngine: .textutil,
                    engineSummary: "textutil",
                    fidelity: .basic,
                    recommendedEngine: .libreOffice,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "HTML → ODT 변환에는 LibreOffice 또는 Pandoc이 필요합니다.",
                en: "HTML to ODT conversion requires LibreOffice or Pandoc.",
                recommended: .libreOffice
            )
        case .hwpx:
            guard engines.hasRhwp else {
                return unsupported(
                    ko: "HTML → HWPX 변환에는 rhwp 엔진이 필요합니다.",
                    en: "HTML to HWPX conversion requires the rhwp engine.",
                    recommended: .rhwp
                )
            }
            return DocumentConversionRoute(
                steps: [.webKitHTMLToPDF, .rhwpImportPDF(target: .hwpx)],
                primaryEngine: .rhwp,
                engineSummary: "WebKit → rhwp",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .txt:
            return DocumentConversionRoute(
                steps: [.textutilConvert(format: "txt")],
                primaryEngine: .textutil,
                engineSummary: "textutil",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        default:
            return unsupported(
                ko: "HTML은 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "HTML cannot be converted to \(target.displayLabel)."
            )
        }
    }

    private static func planFromPlainText(
        target: FileConversionFormat,
        engines: DocumentEngineAvailability
    ) -> DocumentConversionRoute {
        switch target {
        case .txt, .md:
            return directCopyRoute()
        case .pdf:
            return DocumentConversionRoute(
                steps: [.builtInPlainTextToHTML, .webKitHTMLToPDF],
                primaryEngine: .webKit,
                engineSummary: "MacSuite → WebKit",
                fidelity: .high,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .html:
            return DocumentConversionRoute(
                steps: [.builtInPlainTextToHTML],
                primaryEngine: .builtIn,
                engineSummary: "MacSuite",
                fidelity: .high,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        case .docx, .rtf, .odt:
            if engines.hasLibreOffice {
                return DocumentConversionRoute(
                    steps: [.libreOfficeConvert(targetFilter: target.rawValue, inFilter: nil)],
                    primaryEngine: .libreOffice,
                    engineSummary: "LibreOffice",
                    fidelity: .high,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            if target != .odt {
                return DocumentConversionRoute(
                    steps: [.textutilConvert(format: target.rawValue)],
                    primaryEngine: .textutil,
                    engineSummary: "textutil",
                    fidelity: .standard,
                    recommendedEngine: nil,
                    unsupportedReasonKo: nil,
                    unsupportedReasonEn: nil
                )
            }
            return unsupported(
                ko: "TXT → ODT 변환에는 LibreOffice가 필요합니다.",
                en: "TXT to ODT conversion requires LibreOffice.",
                recommended: .libreOffice
            )
        case .hwpx:
            guard engines.hasRhwp else {
                return unsupported(
                    ko: "TXT → HWPX 변환에는 rhwp 엔진이 필요합니다.",
                    en: "TXT to HWPX conversion requires the rhwp engine.",
                    recommended: .rhwp
                )
            }
            return DocumentConversionRoute(
                steps: [.builtInPlainTextToHTML, .webKitHTMLToPDF, .rhwpImportPDF(target: .hwpx)],
                primaryEngine: .rhwp,
                engineSummary: "WebKit → rhwp",
                fidelity: .standard,
                recommendedEngine: nil,
                unsupportedReasonKo: nil,
                unsupportedReasonEn: nil
            )
        default:
            return unsupported(
                ko: "TXT는 \(target.displayLabel) 형식으로 변환할 수 없습니다.",
                en: "TXT cannot be converted to \(target.displayLabel)."
            )
        }
    }

    private static func directCopyRoute() -> DocumentConversionRoute {
        DocumentConversionRoute(
            steps: [.directCopy],
            primaryEngine: .builtIn,
            engineSummary: "MacSuite",
            fidelity: .high,
            recommendedEngine: nil,
            unsupportedReasonKo: nil,
            unsupportedReasonEn: nil
        )
    }

    private static func unsupported(
        ko: String,
        en: String,
        recommended: DocumentConversionEngine? = nil
    ) -> DocumentConversionRoute {
        DocumentConversionRoute(
            steps: [],
            primaryEngine: recommended ?? .builtIn,
            engineSummary: recommended?.shortLabel ?? "MacSuite",
            fidelity: .basic,
            recommendedEngine: recommended,
            unsupportedReasonKo: ko,
            unsupportedReasonEn: en
        )
    }

    // MARK: - Print CSS Injection Helper for WebKit A4 PDF

    static let printA4CSS = """
    <style data-macsuite-print="1">
    @page { size: A4; margin: 16mm; }
    body { font-family: -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Malgun Gothic", "Noto Sans KR", sans-serif; line-height: 1.65; color: #1c1c1e; font-size: 11.5pt; word-break: keep-all; overflow-wrap: break-word; }
    h1, h2, h3, h4 { page-break-after: avoid; break-after: avoid; margin-top: 1.2em; margin-bottom: 0.45em; }
    table { border-collapse: collapse; width: 100%; margin: 10px 0; font-size: 10pt; }
    thead { display: table-header-group; }
    tr, img, pre, blockquote { page-break-inside: avoid; break-inside: avoid; }
    th, td { border: 1px solid #c7c7cc; padding: 6px 8px; vertical-align: top; }
    th { background: #f2f2f7; font-weight: 600; text-align: left; }
    pre { background: #f5f5f7; padding: 10px 12px; border-radius: 6px; white-space: pre-wrap; font-family: Menlo, Monaco, monospace; font-size: 9.5pt; }
    code { background: #f2f2f7; padding: 1px 4px; border-radius: 4px; font-family: Menlo, Monaco, monospace; font-size: 9.5pt; }
    pre code { background: transparent; padding: 0; }
    blockquote { border-left: 3px solid #c7c7cc; margin: 8px 0; padding: 2px 12px; color: #48484a; }
    img { max-width: 100%; height: auto; }
    </style>
    """

    /// Ensures an HTML document has clean A4 print typography and table styling without overwriting existing custom styles.
    static func injectPrintCSSIfNeeded(into html: String) -> String {
        if html.contains("data-macsuite-print=\"1\"") || html.contains("@page") {
            return html
        }
        if let headEnd = html.range(of: "</head>", options: .caseInsensitive) {
            var copy = html
            copy.insert(contentsOf: "\n" + printA4CSS + "\n", at: headEnd.lowerBound)
            return copy
        }
        return """
        <!doctype html>
        <html lang="ko">
        <head><meta charset="utf-8">\(printA4CSS)</head>
        <body>\(html)</body>
        </html>
        """
    }
}
