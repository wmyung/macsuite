// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Fixed virtual display hardware identifiers so macOS preserves display identity,
/// Space assignments, and window arrangement across relaunches and wake cycles.
enum VirtualDisplayIdentity {
    static let vendorID: UInt32 = 0x4D53        // 'MS' (MacSuite)
    static let productID: UInt32 = 0x5644       // 'VD' (Virtual Display)
    static let serialNumber: UInt32 = 0x4D53_0001
    static let displayName = "MacSuite Virtual Display"

    /// Distinct identity for the Tailscale Extended Secondary Monitor so WindowServer
    /// never merges arrangement/preferences with the primary headless virtual display.
    static let extendedProductID: UInt32 = 0x5645 // 'VE' (Virtual Extended)
    static let extendedSerialNumber: UInt32 = 0x4D53_0002
    static let extendedDisplayName = "MacSuite Extended Display"

    /// macOS WindowServer's built-in headless placeholder display ('unkn' / 'virt').
    static let headlessPlaceholderVendor: UInt32 = 0x756E_6B6E // 'unkn'
    static let headlessPlaceholderModel: UInt32 = 0x7669_7274  // 'virt'

    static func isPrimaryVirtualDisplay(vendor: UInt32, model: UInt32, serial: UInt32) -> Bool {
        vendor == vendorID && model == productID && (serial == serialNumber || serial == 0)
    }

    static func isExtendedVirtualDisplay(vendor: UInt32, model: UInt32, serial: UInt32) -> Bool {
        vendor == vendorID && model == extendedProductID && (serial == extendedSerialNumber || serial == 0)
    }

    static func isMacSuiteVirtualDisplay(vendor: UInt32, model: UInt32, serial: UInt32) -> Bool {
        isPrimaryVirtualDisplay(vendor: vendor, model: model, serial: serial)
            || isExtendedVirtualDisplay(vendor: vendor, model: model, serial: serial)
    }

    static func isHeadlessPlaceholder(vendor: UInt32, model: UInt32) -> Bool {
        vendor == headlessPlaceholderVendor && model == headlessPlaceholderModel
    }
}

enum VirtualDisplayActivationMode: String, CaseIterable, Identifiable, Codable {
    case off
    case autoWhenHeadless
    case alwaysOn

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .off:
            return korean ? "꺼짐" : "Off"
        case .autoWhenHeadless:
            return korean ? "모니터 없을 때 자동" : "Auto (Headless)"
        case .alwaysOn:
            return korean ? "항상 켜기" : "Always On"
        }
    }

    func caption(korean: Bool) -> String {
        switch self {
        case .off:
            return korean
                ? "가상 디스플레이를 생성하지 않습니다."
                : "Virtual display is disabled."
        case .autoWhenHeadless:
            return korean
                ? "물리 모니터가 꺼져 있거나 연결되지 않았을 때만 자동으로 가상 화면을 켭니다. 모니터를 켜면 자동으로 정리됩니다."
                : "Automatically activates only when no physical monitor is powered on, and steps aside when a real display connects."
        case .alwaysOn:
            return korean
                ? "물리 모니터 연결 여부와 상관없이 가상 디스플레이를 유지합니다. 전원을 꺼도 신호가 남는 HDMI 모니터 환경에 유용합니다."
                : "Keeps the virtual display active even if a physical monitor reports EDID while powered off."
        }
    }
}

enum VirtualDisplayAspectCategory: String, CaseIterable, Identifiable, Codable {
    case ultrawide21x9
    case superUltrawide32x9
    case standard16x9
    case macBook16x10
    case productivity
    case custom

    var id: String { rawValue }

    func label(korean: Bool) -> String {
        switch self {
        case .ultrawide21x9:
            return korean ? "21:9 와이드" : "21:9 Wide"
        case .superUltrawide32x9:
            return korean ? "32:9 초와이드" : "32:9 Super"
        case .standard16x9:
            return korean ? "16:9 표준" : "16:9"
        case .macBook16x10:
            return korean ? "16:10 맥북" : "16:10 MacBook"
        case .productivity:
            return korean ? "4:3 · 3:2 · 세로" : "4:3 / 3:2 / Tall"
        case .custom:
            return korean ? "사용자 지정" : "Custom"
        }
    }
}

struct VirtualDisplayPreset: Identifiable, Equatable, Hashable {
    let width: Int
    let height: Int
    let defaultHiDPI: Bool
    let category: VirtualDisplayAspectCategory
    let titleKo: String
    let titleEn: String

    var id: String { "\(width)x\(height)" }

    var resolutionLabel: String { "\(width) × \(height)" }

    func subtitle(korean: Bool) -> String {
        korean ? titleKo : titleEn
    }

    func backingPixels(hiDPI: Bool) -> (width: Int, height: Int) {
        hiDPI ? (width * 2, height * 2) : (width, height)
    }

    /// Backing widths above 4096 px can exceed common H.264 hardware encoder limits
    /// and add bandwidth overhead over remote desktop sessions like RustDesk.
    func isHeavyForRemote(hiDPI: Bool) -> Bool {
        let px = backingPixels(hiDPI: hiDPI)
        return px.width > 4096 || px.height > 2560
    }
}

struct VirtualDisplayCustomResolution: Codable, Equatable, Hashable, Identifiable {
    let width: Int
    let height: Int

    var id: String { "\(width)x\(height)" }
    var resolutionLabel: String { "\(width) × \(height)" }

    static let minWidth = 800
    static let maxWidth = 7680
    static let minHeight = 500
    static let maxHeight = 4320
    static let maxSavedCount = 16

    enum ValidationError: Error, Equatable {
        case invalidNumbers
        case outOfRange
        case oddWidth

        func message(korean: Bool) -> String {
            switch self {
            case .invalidNumbers:
                return korean ? "가로와 세로에 정수를 입력해 주세요." : "Enter integer values for width and height."
            case .outOfRange:
                return korean
                    ? "해상도는 가로 \(minWidth)~\(maxWidth), 세로 \(minHeight)~\(maxHeight) 범위여야 합니다."
                    : "Resolution must be within \(minWidth)–\(maxWidth) × \(minHeight)–\(maxHeight)."
            case .oddWidth:
                return korean
                    ? "원격 영상 인코더 호환성을 위해 가로 픽셀은 짝수여야 합니다."
                    : "Width must be an even number for remote video encoder compatibility."
            }
        }
    }

    static func validate(widthText: String, heightText: String) -> Result<VirtualDisplayCustomResolution, ValidationError> {
        let trimmedW = widthText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedH = heightText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let w = Int(trimmedW), let h = Int(trimmedH) else {
            return .failure(.invalidNumbers)
        }
        return validate(width: w, height: h)
    }

    static func validate(width: Int, height: Int) -> Result<VirtualDisplayCustomResolution, ValidationError> {
        guard width >= minWidth, width <= maxWidth, height >= minHeight, height <= maxHeight else {
            return .failure(.outOfRange)
        }
        guard width % 2 == 0 else {
            return .failure(.oddWidth)
        }
        return .success(VirtualDisplayCustomResolution(width: width, height: height))
    }

    static func encodeList(_ items: [VirtualDisplayCustomResolution]) -> String {
        let sanitized = deduplicated(items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(sanitized),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    static func decodeList(_ raw: String?) -> [VirtualDisplayCustomResolution] {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([VirtualDisplayCustomResolution].self, from: data) else {
            return []
        }
        return deduplicated(decoded)
    }

    static func deduplicated(_ items: [VirtualDisplayCustomResolution]) -> [VirtualDisplayCustomResolution] {
        var seen = Set<String>()
        var result: [VirtualDisplayCustomResolution] = []
        for item in items {
            guard case .success(let valid) = validate(width: item.width, height: item.height) else { continue }
            if seen.insert(valid.id).inserted {
                result.append(valid)
                if result.count >= maxSavedCount { break }
            }
        }
        return result
    }
}

struct VirtualDisplayModeSpecInput: Equatable, Hashable {
    let width: UInt32
    let height: UInt32
    let refreshRate: Double
}

struct VirtualDisplayMaxPixelTier: Equatable {
    let maxPixelsWide: UInt32
    let maxPixelsHigh: UInt32

    /// Ordered from highest Apple Silicon DCP capability down to safe 4K fallback.
    static let fallbackTiers: [VirtualDisplayMaxPixelTier] = [
        VirtualDisplayMaxPixelTier(maxPixelsWide: 7680, maxPixelsHigh: 4320),
        VirtualDisplayMaxPixelTier(maxPixelsWide: 6016, maxPixelsHigh: 3384),
        VirtualDisplayMaxPixelTier(maxPixelsWide: 5120, maxPixelsHigh: 2880),
        VirtualDisplayMaxPixelTier(maxPixelsWide: 3840, maxPixelsHigh: 2160),
    ]
}

enum VirtualDisplayPresetCatalog {
    static let defaultWidth = 2560
    static let defaultHeight = 1440
    static let defaultHiDPI = false
    static let defaultHz = 60

    /// Safe universally supported fallback resolution when recovery is needed.
    static let safeFallbackWidth = 1920
    static let safeFallbackHeight = 1080

    static let allPresets: [VirtualDisplayPreset] = [
        // 21:9 Ultrawide (complete macOS 29"/34"/38"/40" ladder)
        VirtualDisplayPreset(width: 5120, height: 2160, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "40\" 5K2K 초고해상도", titleEn: "40\" 5K2K Ultra-Res"),
        VirtualDisplayPreset(width: 4096, height: 1728, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "21:9 4K 와이드", titleEn: "21:9 4K Wide"),
        VirtualDisplayPreset(width: 3840, height: 1600, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "38\" WQHD+ · 넓은 작업공간", titleEn: "38\" WQHD+ · Wide Workspace"),
        VirtualDisplayPreset(width: 3440, height: 1440, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "34\" UWQHD · 원격 최적", titleEn: "34\" UWQHD · Remote Optimal"),
        VirtualDisplayPreset(width: 3360, height: 1440, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "21:9 넓게 스케일", titleEn: "21:9 Scaled More Space"),
        VirtualDisplayPreset(width: 3008, height: 1260, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "21:9 중간 스케일", titleEn: "21:9 Medium Scale"),
        VirtualDisplayPreset(width: 2560, height: 1080, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "29\" UW-FHD · 빠른 전송", titleEn: "29\" UW-FHD · Fast Stream"),
        VirtualDisplayPreset(width: 2304, height: 960, defaultHiDPI: false, category: .ultrawide21x9,
                             titleKo: "21:9 큰 글씨", titleEn: "21:9 Larger Text"),
        VirtualDisplayPreset(width: 1920, height: 800, defaultHiDPI: true, category: .ultrawide21x9,
                             titleKo: "38\" Retina 큰 글씨", titleEn: "38\" Retina Larger Text"),
        VirtualDisplayPreset(width: 1720, height: 720, defaultHiDPI: true, category: .ultrawide21x9,
                             titleKo: "34\" Retina 큰 글씨", titleEn: "34\" Retina Larger Text"),

        // 32:9 Super-Ultrawide (complete macOS 49" DQHD 5120x1440 scaling ladder)
        VirtualDisplayPreset(width: 5120, height: 1440, defaultHiDPI: false, category: .superUltrawide32x9,
                             titleKo: "49\" DQHD 기본 (1x)", titleEn: "49\" DQHD Native (1x)"),
        VirtualDisplayPreset(width: 4608, height: 1296, defaultHiDPI: false, category: .superUltrawide32x9,
                             titleKo: "32:9 아주 넓게", titleEn: "32:9 Extra Wide"),
        VirtualDisplayPreset(width: 4096, height: 1152, defaultHiDPI: false, category: .superUltrawide32x9,
                             titleKo: "32:9 넓게", titleEn: "32:9 Wide"),
        VirtualDisplayPreset(width: 3840, height: 1080, defaultHiDPI: false, category: .superUltrawide32x9,
                             titleKo: "49\" DFHD · 듀얼 FHD", titleEn: "49\" DFHD · Dual FHD"),
        VirtualDisplayPreset(width: 3360, height: 946, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 넓게", titleEn: "32:9 Retina More Space"),
        VirtualDisplayPreset(width: 3200, height: 900, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 중간", titleEn: "32:9 Retina Medium"),
        VirtualDisplayPreset(width: 3008, height: 846, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 추천", titleEn: "32:9 Retina Recommended"),
        VirtualDisplayPreset(width: 2560, height: 720, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 기본 큰 글씨", titleEn: "32:9 Retina Larger"),
        VirtualDisplayPreset(width: 2304, height: 648, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 더 크게", titleEn: "32:9 Retina Large"),
        VirtualDisplayPreset(width: 2048, height: 576, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 아주 크게", titleEn: "32:9 Retina Extra Large"),
        VirtualDisplayPreset(width: 1920, height: 540, defaultHiDPI: true, category: .superUltrawide32x9,
                             titleKo: "32:9 Retina 최대 글씨", titleEn: "32:9 Retina Largest"),

        // 16:9 Standard Wide (complete macOS 6K/5K/4K -> 960x540 ladder)
        VirtualDisplayPreset(width: 6016, height: 3384, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "6K Pro Display XDR", titleEn: "6K Pro Display XDR"),
        VirtualDisplayPreset(width: 5120, height: 2880, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "5K Studio Display", titleEn: "5K Studio Display"),
        VirtualDisplayPreset(width: 3840, height: 2160, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "4K UHD 네이티브", titleEn: "4K UHD Native"),
        VirtualDisplayPreset(width: 3360, height: 1890, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "16:9 넓게 스케일", titleEn: "16:9 Scaled More Space"),
        VirtualDisplayPreset(width: 3200, height: 1800, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "QHD+ 16:9", titleEn: "QHD+ 16:9"),
        VirtualDisplayPreset(width: 3008, height: 1692, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "16:9 고밀도 (6K 1/2 크기)", titleEn: "16:9 Dense (Half 6K Size)"),
        VirtualDisplayPreset(width: 2560, height: 1440, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "27\" QHD · 기본 권장", titleEn: "27\" QHD · Recommended"),
        VirtualDisplayPreset(width: 2304, height: 1296, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "16:9 중간 스케일", titleEn: "16:9 Medium Scale"),
        VirtualDisplayPreset(width: 2048, height: 1152, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "2K 16:9", titleEn: "2K 16:9"),
        VirtualDisplayPreset(width: 1920, height: 1080, defaultHiDPI: true, category: .standard16x9,
                             titleKo: "FHD / 4K Retina", titleEn: "FHD / 4K Retina"),
        VirtualDisplayPreset(width: 1600, height: 900, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "HD+ 큰 글씨", titleEn: "HD+ Larger Text"),
        VirtualDisplayPreset(width: 1440, height: 810, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "16:9 더 큰 글씨", titleEn: "16:9 Large Text"),
        VirtualDisplayPreset(width: 1280, height: 720, defaultHiDPI: false, category: .standard16x9,
                             titleKo: "HD 초저대역", titleEn: "HD Low Bandwidth"),
        VirtualDisplayPreset(width: 960, height: 540, defaultHiDPI: true, category: .standard16x9,
                             titleKo: "FHD 2x 최대 글씨", titleEn: "FHD 2x Largest Text"),

        // 16:10 MacBook Ratios (complete MacBook Air / Pro + classic 16:10 ladder)
        VirtualDisplayPreset(width: 3360, height: 2100, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 초고해상도", titleEn: "16:10 Ultra-Res"),
        VirtualDisplayPreset(width: 2880, height: 1800, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 고해상도", titleEn: "16:10 High-Res"),
        VirtualDisplayPreset(width: 2560, height: 1600, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 WQXGA", titleEn: "16:10 WQXGA"),
        VirtualDisplayPreset(width: 2304, height: 1440, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 넓게", titleEn: "16:10 More Space"),
        VirtualDisplayPreset(width: 2048, height: 1280, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 중간", titleEn: "16:10 Medium"),
        VirtualDisplayPreset(width: 1920, height: 1200, defaultHiDPI: true, category: .macBook16x10,
                             titleKo: "16:10 WUXGA Retina", titleEn: "16:10 WUXGA Retina"),
        VirtualDisplayPreset(width: 1728, height: 1117, defaultHiDPI: true, category: .macBook16x10,
                             titleKo: "MacBook Pro 16\" 비율", titleEn: "MacBook Pro 16\" Fit"),
        VirtualDisplayPreset(width: 1710, height: 1107, defaultHiDPI: true, category: .macBook16x10,
                             titleKo: "MacBook Air 15\" 비율", titleEn: "MacBook Air 15\" Fit"),
        VirtualDisplayPreset(width: 1680, height: 1050, defaultHiDPI: true, category: .macBook16x10,
                             titleKo: "MacBook 16:10 넓게", titleEn: "MacBook 16:10 Classic"),
        VirtualDisplayPreset(width: 1512, height: 982, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "MacBook Pro 14\" 비율", titleEn: "MacBook Pro 14\" Fit"),
        VirtualDisplayPreset(width: 1470, height: 956, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "MacBook Air 13\" 비율", titleEn: "MacBook Air 13\" Fit"),
        VirtualDisplayPreset(width: 1440, height: 900, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 표준", titleEn: "16:10 Standard"),
        VirtualDisplayPreset(width: 1280, height: 800, defaultHiDPI: false, category: .macBook16x10,
                             titleKo: "16:10 큰 글씨", titleEn: "16:10 Larger Text"),
        VirtualDisplayPreset(width: 840, height: 525, defaultHiDPI: true, category: .macBook16x10,
                             titleKo: "16:10 Retina 최대 글씨", titleEn: "16:10 Retina Largest"),

        // 3:2, 4:3, 5:4 & Portrait (complete macOS classic & vertical modes)
        VirtualDisplayPreset(width: 3000, height: 2000, defaultHiDPI: false, category: .productivity,
                             titleKo: "3:2 와이드 작업용", titleEn: "3:2 Productivity"),
        VirtualDisplayPreset(width: 2160, height: 1440, defaultHiDPI: false, category: .productivity,
                             titleKo: "3:2 컴팩트", titleEn: "3:2 Compact"),
        VirtualDisplayPreset(width: 1600, height: 1200, defaultHiDPI: false, category: .productivity,
                             titleKo: "4:3 UXGA", titleEn: "4:3 UXGA"),
        VirtualDisplayPreset(width: 1344, height: 1008, defaultHiDPI: false, category: .productivity,
                             titleKo: "4:3 스케일", titleEn: "4:3 Scaled"),
        VirtualDisplayPreset(width: 1280, height: 1024, defaultHiDPI: false, category: .productivity,
                             titleKo: "5:4 SXGA", titleEn: "5:4 SXGA"),
        VirtualDisplayPreset(width: 1280, height: 960, defaultHiDPI: false, category: .productivity,
                             titleKo: "4:3 클래식", titleEn: "4:3 Classic"),
        VirtualDisplayPreset(width: 1152, height: 864, defaultHiDPI: false, category: .productivity,
                             titleKo: "4:3 XGA+", titleEn: "4:3 XGA+"),
        VirtualDisplayPreset(width: 1024, height: 768, defaultHiDPI: false, category: .productivity,
                             titleKo: "4:3 XGA", titleEn: "4:3 XGA"),
        VirtualDisplayPreset(width: 800, height: 600, defaultHiDPI: true, category: .productivity,
                             titleKo: "4:3 SVGA", titleEn: "4:3 SVGA"),
        VirtualDisplayPreset(width: 2160, height: 3840, defaultHiDPI: false, category: .productivity,
                             titleKo: "세로 4K (9:16)", titleEn: "Portrait 4K (9:16)"),
        VirtualDisplayPreset(width: 1440, height: 2560, defaultHiDPI: false, category: .productivity,
                             titleKo: "세로 QHD (9:16)", titleEn: "Portrait QHD (9:16)"),
        VirtualDisplayPreset(width: 1080, height: 1920, defaultHiDPI: false, category: .productivity,
                             titleKo: "세로 FHD (9:16)", titleEn: "Portrait FHD (9:16)"),
    ]

    /// Compact curated subset surfaced directly in the menu bar Quick Strip menu.
    static let quickMenuPresetIDs: [String] = [
        "5120x1440",
        "3840x1080",
        "3360x946",
        "3008x846",
        "2560x720",
        "3440x1440",
        "3840x1600",
        "2560x1080",
        "2560x1440",
        "1920x1080",
        "3840x2160",
        "1728x1117",
        "1710x1107",
        "2560x1600",
    ]

    static var quickMenuPresets: [VirtualDisplayPreset] {
        let byID = Dictionary(uniqueKeysWithValues: allPresets.map { ($0.id, $0) })
        return quickMenuPresetIDs.compactMap { byID[$0] }
    }

    static func presets(in category: VirtualDisplayAspectCategory) -> [VirtualDisplayPreset] {
        allPresets.filter { $0.category == category }
    }

    static func preset(width: Int, height: Int) -> VirtualDisplayPreset? {
        allPresets.first { $0.width == width && $0.height == height }
    }

    /// Popular modes that also expose a 120 Hz timing option for LAN / high-refresh displays.
    private static let highRefreshIDs: Set<String> = [
        "1920x1080",
        "2560x1440",
        "2560x1600",
        "2560x1080",
        "3440x1440",
        "3840x1600",
        "3840x2160",
        "5120x1440",
        "3840x1080",
        "3360x946",
        "3200x900",
        "3008x846",
        "1728x1117",
    ]

    /// Builds a deduplicated mode list clamped to the given hardware pixel tier.
    static func modeSpecs(
        for tier: VirtualDisplayMaxPixelTier,
        customResolutions: [VirtualDisplayCustomResolution],
        extraRequiredResolutions: [VirtualDisplayCustomResolution] = []
    ) -> [VirtualDisplayModeSpecInput] {
        var seen = Set<String>()
        var result: [VirtualDisplayModeSpecInput] = []

        func appendIfFits(width: Int, height: Int, hz: Double) {
            guard width >= VirtualDisplayCustomResolution.minWidth,
                  height >= VirtualDisplayCustomResolution.minHeight,
                  UInt32(width) <= tier.maxPixelsWide,
                  UInt32(height) <= tier.maxPixelsHigh else { return }
            let key = "\(width)x\(height)@\(Int(hz.rounded()))"
            if seen.insert(key).inserted {
                result.append(VirtualDisplayModeSpecInput(
                    width: UInt32(width),
                    height: UInt32(height),
                    refreshRate: hz
                ))
            }
        }

        for preset in allPresets {
            appendIfFits(width: preset.width, height: preset.height, hz: 60.0)
            if highRefreshIDs.contains(preset.id) {
                appendIfFits(width: preset.width, height: preset.height, hz: 120.0)
            }
        }
        for custom in VirtualDisplayCustomResolution.deduplicated(customResolutions) {
            appendIfFits(width: custom.width, height: custom.height, hz: 60.0)
        }
        for required in extraRequiredResolutions {
            guard case .success(let valid) = VirtualDisplayCustomResolution.validate(
                width: required.width, height: required.height
            ) else { continue }
            appendIfFits(width: valid.width, height: valid.height, hz: 60.0)
        }
        return result
    }
}

/// Pure, hardware-independent snapshot of a CoreGraphics online display for headless detection.
struct DisplayIdentitySnapshot: Equatable {
    let displayID: UInt32
    let vendorID: UInt32
    let modelID: UInt32
    let serialNumber: UInt32
    let isActive: Bool
    let isAsleep: Bool
    let isBuiltIn: Bool
    /// Mirror master displayID (`kCGNullDirectDisplay == 0` when not mirroring another display).
    let mirrorsDisplayID: UInt32

    var isMirrorSlave: Bool {
        mirrorsDisplayID != 0 && mirrorsDisplayID != displayID
    }
}

/// Pure headless detector that distinguishes real physical monitors from MacSuite's own virtual
/// display and macOS WindowServer's `unkn`/`virt` headless fallback placeholder.
enum VirtualDisplayDetector {
    static func isPhysicalDisplay(
        _ snapshot: DisplayIdentitySnapshot,
        activeVirtualDisplayID: UInt32?
    ) -> Bool {
        guard snapshot.isActive, !snapshot.isAsleep else { return false }
        if snapshot.isMirrorSlave { return false }
        if let activeVirtualDisplayID, snapshot.displayID == activeVirtualDisplayID {
            return false
        }
        if VirtualDisplayIdentity.isMacSuiteVirtualDisplay(
            vendor: snapshot.vendorID,
            model: snapshot.modelID,
            serial: snapshot.serialNumber
        ) {
            return false
        }
        if VirtualDisplayIdentity.isHeadlessPlaceholder(
            vendor: snapshot.vendorID,
            model: snapshot.modelID
        ) {
            return false
        }
        return true
    }

    static func hasPhysicalDisplay(
        in snapshots: [DisplayIdentitySnapshot],
        activeVirtualDisplayID: UInt32?
    ) -> Bool {
        snapshots.contains { isPhysicalDisplay($0, activeVirtualDisplayID: activeVirtualDisplayID) }
    }

    static func physicalDisplayCount(
        in snapshots: [DisplayIdentitySnapshot],
        activeVirtualDisplayID: UInt32?
    ) -> Int {
        snapshots.filter { isPhysicalDisplay($0, activeVirtualDisplayID: activeVirtualDisplayID) }.count
    }
}

/// Pure selector matching a requested `(width, height, preferHiDPI, preferHz)` against live usable modes.
struct VirtualDisplayModeMatchResult: Equatable {
    let mode: DisplayModeDescriptor
    let exactHiDPI: Bool
    let exactHz: Bool

    var hadFallback: Bool { !exactHiDPI || !exactHz }

    func fallbackNote(korean: Bool) -> String? {
        guard hadFallback else { return nil }
        let actualScale = mode.isHiDPI ? "HiDPI" : "1x"
        if korean {
            return "요청한 배율/주사율이 지원되지 않아 \(mode.logicalWidth)×\(mode.logicalHeight) \(actualScale) · \(mode.roundedHz)Hz로 전환합니다."
        }
        return "Requested scale/Hz unavailable; switching to \(mode.logicalWidth)×\(mode.logicalHeight) \(actualScale) · \(mode.roundedHz)Hz."
    }
}

enum VirtualDisplayModeMatcher {
    static func match(
        width: Int,
        height: Int,
        preferHiDPI: Bool,
        preferHz: Int,
        in modes: [DisplayModeDescriptor]
    ) -> VirtualDisplayModeMatchResult? {
        guard let mode = bestMatch(
            width: width,
            height: height,
            preferHiDPI: preferHiDPI,
            preferHz: preferHz,
            in: modes
        ) else {
            return nil
        }
        return VirtualDisplayModeMatchResult(
            mode: mode,
            exactHiDPI: mode.isHiDPI == preferHiDPI,
            exactHz: mode.roundedHz == preferHz
        )
    }

    static func bestMatch(
        width: Int,
        height: Int,
        preferHiDPI: Bool,
        preferHz: Int,
        in modes: [DisplayModeDescriptor]
    ) -> DisplayModeDescriptor? {
        let sameSize = modes.filter { $0.logicalWidth == width && $0.logicalHeight == height }
        guard !sameSize.isEmpty else { return nil }

        let hiDPIMatched = sameSize.filter { $0.isHiDPI == preferHiDPI }
        let pool = hiDPIMatched.isEmpty ? sameSize : hiDPIMatched

        if let exactHz = pool.first(where: { $0.roundedHz == preferHz }) {
            return exactHz
        }
        return pool.min { lhs, rhs in
            let dl = abs(lhs.roundedHz - preferHz)
            let dr = abs(rhs.roundedHz - preferHz)
            if dl != dr { return dl < dr }
            return lhs.roundedHz > rhs.roundedHz
        }
    }
}

/// Pure scheduling policy for display-topology reconfiguration events.
/// Ensures topology changes occurring during self-mutation suppression are never lost.
enum VirtualDisplayReconcileScheduler {
    static func delayForTopologyEvent(
        activationMode: VirtualDisplayActivationMode,
        now: Date,
        suppressUntil: Date,
        isHandleOnline: Bool,
        headlessHysteresis: TimeInterval = 3.0
    ) -> TimeInterval? {
        let remainingSuppression = max(0.0, suppressUntil.timeIntervalSince(now))
        switch activationMode {
        case .off:
            return nil
        case .autoWhenHeadless:
            return remainingSuppression + headlessHysteresis
        case .alwaysOn:
            if remainingSuppression > 0 {
                return remainingSuppression + 1.0
            }
            return isHandleOnline ? nil : 1.5
        }
    }
}

/// Bounded exponential-backoff recovery gate for unexpected WindowServer virtual display terminations.
/// Prevents infinite crash/recreate loops if WindowServer rejects the virtual display repeatedly.
struct VirtualDisplayRecoveryPolicy: Equatable {
    static let windowSeconds: TimeInterval = 60.0
    static let backoffSchedule: [TimeInterval] = [1.0, 3.0, 8.0]

    private(set) var recentTerminations: [Date] = []

    mutating func recordTermination(at now: Date) -> TimeInterval? {
        let cutoff = now.addingTimeInterval(-Self.windowSeconds)
        recentTerminations.removeAll { $0 < cutoff }
        let attemptIndex = recentTerminations.count
        guard attemptIndex < Self.backoffSchedule.count else {
            return nil
        }
        recentTerminations.append(now)
        return Self.backoffSchedule[attemptIndex]
    }

    mutating func reset() {
        recentTerminations.removeAll()
    }
}

/// Crisp HiDPI logical resolution step computed for mirroring a physical external monitor
/// onto MacSuite's virtual display (`2×` backing pixels smoothly scaled onto the physical panel).
struct VirtualDisplayHiDPIScaleStep: Identifiable, Equatable, Hashable {
    let percent: Int
    let width: Int
    let height: Int
    let hiDPI: Bool

    var id: String { "\(percent)-\(width)x\(height)-\(hiDPI ? "2x" : "1x")" }
    var backingWidth: Int { hiDPI ? width * 2 : width }
    var backingHeight: Int { hiDPI ? height * 2 : height }
    var resolutionLabel: String { "\(width)×\(height)" }
    var percentLabel: String { "\(percent)%" }
}

/// Pure helpers for aspect-ratio-matched HiDPI mirroring of physical external monitors
/// onto the software virtual display.
enum VirtualDisplayHiDPIMirrorSupport {
    static let standardPercentages: [Int] = [100, 85, 75, 67, 50]

    /// Computes even-pixel, aspect-ratio-preserving HiDPI logical scale steps for a physical
    /// monitor with native pixel dimensions `(nativePixelWidth, nativePixelHeight)`.
    static func scaleSteps(
        nativePixelWidth: Int,
        nativePixelHeight: Int,
        maxBackingWidth: Int = 7680,
        maxBackingHeight: Int = 4320
    ) -> [VirtualDisplayHiDPIScaleStep] {
        guard nativePixelWidth >= VirtualDisplayCustomResolution.minWidth,
              nativePixelHeight >= VirtualDisplayCustomResolution.minHeight,
              maxBackingWidth >= VirtualDisplayCustomResolution.minWidth * 2,
              maxBackingHeight >= VirtualDisplayCustomResolution.minHeight * 2 else {
            return []
        }

        var steps: [VirtualDisplayHiDPIScaleStep] = []
        var seenSizes: Set<String> = []

        for pct in standardPercentages {
            let rawW = Double(nativePixelWidth) * Double(pct) / 100.0
            let rawH = Double(nativePixelHeight) * Double(pct) / 100.0
            // Snap to even pixel dimensions so CoreGraphics HiDPI modes and encoders stay aligned.
            let w = Int((rawW / 2.0).rounded()) * 2
            let h = Int((rawH / 2.0).rounded()) * 2
            guard w >= VirtualDisplayCustomResolution.minWidth,
                  h >= VirtualDisplayCustomResolution.minHeight,
                  w <= VirtualDisplayCustomResolution.maxWidth,
                  h <= VirtualDisplayCustomResolution.maxHeight,
                  w * 2 <= maxBackingWidth,
                  h * 2 <= maxBackingHeight else {
                continue
            }
            let key = "\(w)x\(h)"
            if seenSizes.insert(key).inserted {
                steps.append(VirtualDisplayHiDPIScaleStep(
                    percent: pct,
                    width: w,
                    height: h,
                    hiDPI: true
                ))
            }
        }

        // If native dimensions are ultra-high (e.g. 5K/6K where 100% 2x exceeds maxBacking),
        // steps still include 75%/67%/50% HiDPI options automatically.
        return steps
    }

    /// Selects the sharpest default HiDPI step for a physical monitor.
    /// Prefers 100% native logical size at 2× HiDPI when within pipe limits (giving crisp
    /// 2× HiDPI text at full native workspace area on 1080p, 1440p, and 3440×1440 monitors),
    /// otherwise selects the highest-resolution HiDPI step that fits.
    static func defaultScaleStep(
        nativePixelWidth: Int,
        nativePixelHeight: Int,
        maxBackingWidth: Int = 7680,
        maxBackingHeight: Int = 4320
    ) -> VirtualDisplayHiDPIScaleStep? {
        let steps = scaleSteps(
            nativePixelWidth: nativePixelWidth,
            nativePixelHeight: nativePixelHeight,
            maxBackingWidth: maxBackingWidth,
            maxBackingHeight: maxBackingHeight
        )
        return steps.first(where: { $0.percent == 100 }) ?? steps.first
    }

    /// Returns whether a display snapshot represents a valid physical monitor that may be
    /// mirrored onto MacSuite's virtual display (never mirrors a virtual display or placeholder).
    static func canMirrorPhysicalDisplay(
        _ snapshot: DisplayIdentitySnapshot,
        activeVirtualDisplayID: UInt32?
    ) -> Bool {
        guard snapshot.isActive, !snapshot.isAsleep else { return false }
        if let activeVirtualDisplayID, snapshot.displayID == activeVirtualDisplayID {
            return false
        }
        if VirtualDisplayIdentity.isMacSuiteVirtualDisplay(
            vendor: snapshot.vendorID,
            model: snapshot.modelID,
            serial: snapshot.serialNumber
        ) {
            return false
        }
        if VirtualDisplayIdentity.isHeadlessPlaceholder(
            vendor: snapshot.vendorID,
            model: snapshot.modelID
        ) {
            return false
        }
        return true
    }

    /// True when `snapshot` is currently mirroring our active virtual display.
    static func isMirroredToVirtual(
        _ snapshot: DisplayIdentitySnapshot,
        activeVirtualDisplayID: UInt32?
    ) -> Bool {
        guard let activeVirtualDisplayID, activeVirtualDisplayID != 0 else { return false }
        return snapshot.mirrorsDisplayID == activeVirtualDisplayID
            && snapshot.displayID != activeVirtualDisplayID
    }
}

/// Pure sleep/wake lifecycle policy preventing macOS CGVirtualDisplay black screens,
/// frozen mirror sets, and scrambled window layouts across Mac sleep/wake cycles.
enum VirtualDisplaySleepPolicy {
    static func shouldDisconnectOnSleep(
        disconnectOnSleepEnabled: Bool,
        isActive: Bool,
        isMirrored: Bool
    ) -> Bool {
        guard isActive || isMirrored else { return false }
        // Always disconnect mirrored virtual displays when sleep protection is enabled
        // (and any active virtual display when enabled).
        return disconnectOnSleepEnabled
    }

    static func shouldReconnectOnWake(
        suspendedForSleep: Bool,
        activationMode: VirtualDisplayActivationMode,
        temporarilyDisconnected: Bool
    ) -> Bool {
        guard suspendedForSleep, !temporarilyDisconnected else { return false }
        return activationMode != .off
    }
}

/// Pure, testable state machine for sleep/wake suspension and user pause transitions.
struct VirtualDisplayLifecycleState: Equatable {
    var isSuspendedForSleep: Bool = false
    var isTemporarilyDisconnected: Bool = false

    mutating func beginSleep(disconnectOnSleepEnabled: Bool, isActive: Bool, isMirrored: Bool) -> Bool {
        guard VirtualDisplaySleepPolicy.shouldDisconnectOnSleep(
            disconnectOnSleepEnabled: disconnectOnSleepEnabled,
            isActive: isActive,
            isMirrored: isMirrored
        ) else {
            return false
        }
        isSuspendedForSleep = true
        return true
    }

    /// Invoked after the wake settle timer fires: always clears `isSuspendedForSleep`
    /// and returns whether `reconcileNow()` should run to restore the virtual display/mirror.
    mutating func finishWake(activationMode: VirtualDisplayActivationMode) -> Bool {
        let shouldRestore = VirtualDisplaySleepPolicy.shouldReconnectOnWake(
            suspendedForSleep: isSuspendedForSleep,
            activationMode: activationMode,
            temporarilyDisconnected: isTemporarilyDisconnected
        )
        isSuspendedForSleep = false
        return shouldRestore || (!isTemporarilyDisconnected && activationMode != .off)
    }

    func allowsActivation(activationMode: VirtualDisplayActivationMode, hasPhysicalDisplay: Bool) -> Bool {
        guard !isSuspendedForSleep, !isTemporarilyDisconnected else { return false }
        switch activationMode {
        case .off: return false
        case .alwaysOn: return true
        case .autoWhenHeadless: return !hasPhysicalDisplay
        }
    }
}
