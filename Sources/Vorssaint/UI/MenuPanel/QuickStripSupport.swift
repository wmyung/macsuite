// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Identifies each quick-control tile in `MacSuiteQuickStrip` so users can choose
/// which frequently used tools appear in the 2-column quick grid and move the rest
/// into the compact overflow menu ("더보기" / "More").
enum QuickStripItemID: String, CaseIterable, Identifiable, Hashable {
    case tailIME
    case bluetoothAudio
    case displayMode
    case tailscaleQuick
    case menuBarOrganizer
    case youtubeDownloader
    case pdfFileTools
    case worldRadio
    case aiPlaylistDJ
    case qrCodeGenerator
    case winampPlayer
    case cloudDriveMount
    case aiTokenBar
    case skyObservatory

    var id: String { rawValue }

    var feature: AppFeature {
        switch self {
        case .tailIME: return .tailIME
        case .bluetoothAudio: return .bluetoothAudio
        case .displayMode: return .displayMode
        case .tailscaleQuick: return .tailscaleQuick
        case .menuBarOrganizer: return .menuBarOrganizer
        case .youtubeDownloader: return .youtubeDownloader
        case .pdfFileTools: return .pdfFileTools
        case .worldRadio: return .worldRadio
        case .aiPlaylistDJ: return .aiPlaylistDJ
        case .qrCodeGenerator: return .qrCodeGenerator
        case .winampPlayer: return .winampPlayer
        case .cloudDriveMount: return .cloudDriveMount
        case .aiTokenBar: return .aiTokenBar
        case .skyObservatory: return .skyObservatory
        }
    }

    var sfSymbol: String {
        switch self {
        case .tailIME: return "character.bubble"
        case .bluetoothAudio: return "airpodspro"
        case .displayMode: return "sparkles.tv"
        case .tailscaleQuick: return "network"
        case .menuBarOrganizer: return "menubar.rectangle"
        case .youtubeDownloader: return "arrow.down.circle.fill"
        case .pdfFileTools: return "doc.on.doc"
        case .worldRadio: return "globe.asia.australia.fill"
        case .aiPlaylistDJ: return "music.note.list"
        case .qrCodeGenerator: return "qrcode"
        case .winampPlayer: return "hifispeaker.2.fill"
        case .cloudDriveMount: return "externaldrive.connected.to.line.below.fill"
        case .aiTokenBar: return "gauge.with.dots.needle.67percent"
        case .skyObservatory: return "moon.stars.fill"
        }
    }

    func label(korean: Bool) -> String {
        switch self {
        case .tailIME: return "TailIME"
        case .bluetoothAudio: return korean ? "블루투스 이어폰" : "BT Audio"
        case .displayMode: return korean ? "디스플레이 · 가상 화면" : "Display & Virtual Screen"
        case .tailscaleQuick: return "Tailscale"
        case .menuBarOrganizer: return korean ? "메뉴바 정리" : "Menu Bar Organizer"
        case .youtubeDownloader: return korean ? "유튜브 저장" : "YouTube Downloader"
        case .pdfFileTools: return korean ? "PDF 편집 · 파일 변환" : "PDF & File Converter"
        case .worldRadio: return korean ? "전세계 라디오" : "World Radio"
        case .aiPlaylistDJ: return korean ? "AI 플레이리스트" : "AI Playlist"
        case .qrCodeGenerator: return korean ? "QR 코드 생성" : "QR Code Generator"
        case .winampPlayer: return korean ? "클래식 오디오 데크" : "Classic Audio Deck"
        case .cloudDriveMount: return korean ? "클라우드 드라이브" : "Cloud Drive"
        case .aiTokenBar: return korean ? "AI 토큰 · 한도 메뉴바" : "AI Token Menu Bar"
        case .skyObservatory: return korean ? "별그대 실시간 하늘" : "3D Sky Observatory"
        }
    }
}

/// Pure, side-effect-free layout & preference helpers for `MacSuiteQuickStrip`.
enum QuickStripSupport {
    /// Decodes a comma-separated preference string into deduplicated valid `QuickStripItemID`s.
    static func decodeIDs(_ raw: String) -> [QuickStripItemID] {
        var seen: Set<QuickStripItemID> = []
        var result: [QuickStripItemID] = []
        for token in raw.split(separator: ",") {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if let item = QuickStripItemID(rawValue: trimmed), seen.insert(item).inserted {
                result.append(item)
            }
        }
        return result
    }

    static func encodeIDs(_ ids: [QuickStripItemID]) -> String {
        var seen: Set<QuickStripItemID> = []
        let unique = ids.filter { seen.insert($0).inserted }
        return unique.map(\.rawValue).joined(separator: ",")
    }

    /// Returns all currently available items sorted by `customOrderRaw` first,
    /// followed by any newly available items in canonical `QuickStripItemID.allCases` order.
    static func orderedAvailableItems(
        available: Set<QuickStripItemID>,
        customOrderRaw: String
    ) -> [QuickStripItemID] {
        var result: [QuickStripItemID] = []
        var seen: Set<QuickStripItemID> = []
        for id in decodeIDs(customOrderRaw) where available.contains(id) {
            if seen.insert(id).inserted {
                result.append(id)
            }
        }
        for id in QuickStripItemID.allCases where available.contains(id) {
            if seen.insert(id).inserted {
                result.append(id)
            }
        }
        return result
    }

    /// Splits available items into `pinned` (shown in the 2-column quick grid)
    /// and `overflow` (accessible via the compact "더보기" / "More" dropdown menu).
    static func partitionItems(
        available: Set<QuickStripItemID>,
        hiddenRaw: String,
        customOrderRaw: String
    ) -> (pinned: [QuickStripItemID], overflow: [QuickStripItemID]) {
        let ordered = orderedAvailableItems(available: available, customOrderRaw: customOrderRaw)
        let hidden = Set(decodeIDs(hiddenRaw))
        let pinned = ordered.filter { !hidden.contains($0) }
        let overflow = ordered.filter { hidden.contains($0) }
        return (pinned, overflow)
    }

    /// Toggles whether `id` is hidden from the quick grid (moved to overflow menu) and returns the updated encoded string.
    static func toggleHidden(_ id: QuickStripItemID, hiddenRaw: String) -> String {
        var hidden = decodeIDs(hiddenRaw)
        if let idx = hidden.firstIndex(of: id) {
            hidden.remove(at: idx)
        } else {
            hidden.append(id)
        }
        return encodeIDs(hidden)
    }

    /// Moves `id` by `delta` (`-1` up, `+1` down) within the ordered list of available items
    /// and returns the updated encoded `customOrderRaw` string (preserving any unavailable entries at the end).
    static func moveItem(
        _ id: QuickStripItemID,
        delta: Int,
        available: Set<QuickStripItemID>,
        customOrderRaw: String
    ) -> String {
        var ordered = orderedAvailableItems(available: available, customOrderRaw: customOrderRaw)
        guard let idx = ordered.firstIndex(of: id) else { return customOrderRaw }
        let target = idx + delta
        guard target >= 0 && target < ordered.count else { return encodeIDs(ordered) }
        ordered.swapAt(idx, target)
        let unavailableTail = decodeIDs(customOrderRaw).filter { !available.contains($0) }
        return encodeIDs(ordered + unavailableTail)
    }

    /// Packs items into 2-column rows (`[[a, b], [c, d], [e]]`) with zero empty slots.
    static func pairRows<T>(_ items: [T]) -> [[T]] {
        var rows: [[T]] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + 2, items.count)
            rows.append(Array(items[idx..<end]))
            idx = end
        }
        return rows
    }
}

/// Core Settings pages that are not backed by a single `AppFeature`, so users can pin
/// literally any Settings menu (General, Features, Monitor, Shortcuts, Advanced, About, etc.)
/// into Favorites as well.
enum QuickStripCorePage: String, CaseIterable, Identifiable, Hashable {
    case general
    case features
    case monitor
    case shortcuts
    case advanced
    case about
    case releaseNotes

    var id: String { rawValue }

    var settingsPage: SettingsPage {
        switch self {
        case .general: return .general
        case .features: return .features
        case .monitor: return .monitor
        case .shortcuts: return .shortcuts
        case .advanced: return .advanced
        case .about: return .about
        case .releaseNotes: return .releaseNotes
        }
    }

    init?(settingsPage: SettingsPage) {
        switch settingsPage {
        case .general: self = .general
        case .features: self = .features
        case .monitor: self = .monitor
        case .shortcuts: self = .shortcuts
        case .advanced: self = .advanced
        case .about: self = .about
        case .releaseNotes: self = .releaseNotes
        default: return nil
        }
    }

    var sfSymbol: String {
        switch self {
        case .general: return "gearshape"
        case .features: return "square.grid.2x2"
        case .monitor: return "waveform.path.ecg"
        case .shortcuts: return "command"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle"
        case .releaseNotes: return "doc.text"
        }
    }

    func label(s: Strings, language: AppLanguage) -> String {
        switch self {
        case .general: return s.tabGeneral
        case .features: return FeatureStrings.hub(language).pageTitle
        case .monitor: return s.tabMonitor
        case .shortcuts: return s.shortcutsPageTitle
        case .advanced: return s.tabAdvanced
        case .about: return s.tabAbout
        case .releaseNotes: return s.tabReleaseNotes
        }
    }
}

/// Universal identifier for ANY menu/feature that can be pinned in MacSuite Favorites:
/// - Any of the 97 `AppFeature` modules (all 14 classic `QuickStripItemID`s share their exact rawValue)
/// - Any focused `SettingsSectionAnchor` (e.g. Menu Bar Icon, Finder Right-Click Menu, Scrolling Capture)
/// - Any top-level `QuickStripCorePage` (General, Features, Monitor, Shortcuts, Advanced, About, Release Notes)
enum QuickStripFavoriteID: Hashable, Identifiable {
    case feature(AppFeature)
    case setting(SettingsSectionAnchor)
    case page(QuickStripCorePage)

    var id: String { storageToken }

    var storageToken: String {
        switch self {
        case .feature(let f): return f.rawValue
        case .setting(let a): return "setting:\(a.rawValue)"
        case .page(let p): return "page:\(p.rawValue)"
        }
    }

    init?(storageToken raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("setting:") {
            let key = String(trimmed.dropFirst("setting:".count))
            guard let anchor = SettingsSectionAnchor(rawValue: key) else { return nil }
            self = .setting(anchor)
            return
        }
        if trimmed.hasPrefix("page:") {
            let key = String(trimmed.dropFirst("page:".count))
            guard let page = QuickStripCorePage(rawValue: key) else { return nil }
            self = .page(page)
            return
        }
        if let feature = AppFeature(rawValue: trimmed) {
            self = .feature(feature)
            return
        }
        return nil
    }

    /// Maps ANY `SettingsSidebarItem.ID` (including `.page(.notch)`, `.feature(...)`, `.setting(...)`, etc.)
    /// into a stable, persistable `QuickStripFavoriteID`.
    static func fromSidebarID(_ id: SettingsSidebarItem.ID) -> QuickStripFavoriteID? {
        switch id {
        case .feature(let f):
            return .feature(f)
        case .setting(let anchor):
            return .setting(anchor)
        case .page(let page):
            if let core = QuickStripCorePage(settingsPage: page) {
                return .page(core)
            }
            if let feature = featureForStandalonePage(page) {
                return .feature(feature)
            }
            return nil
        }
    }

    private static func featureForStandalonePage(_ page: SettingsPage) -> AppFeature? {
        switch page {
        case .notch: return .notch
        case .notchMascot: return .notchMascot
        case .windowLayout: return .windowLayout
        case .autoQuit: return .autoQuit
        case .quitProtection: return .quitWindowProtection
        case .keyDebounce: return .keyboardDebounce
        case .textSnippets: return .textSnippets
        case .superKey: return .superKey
        case .tailIME: return .tailIME
        case .keyboardMapper: return .keyboardMapper
        case .shelf: return .shelf
        case .urlCleaner: return .urlCleaner
        case .tailscaleFileShare: return .tailscaleFileShare
        case .cloudDriveMount: return .cloudDriveMount
        case .qrCodeGenerator: return .qrCodeGenerator
        case .media: return .mediaTools
        case .cleaner: return .cleaner
        case .uninstaller: return .uninstaller
        case .killProcess: return .killProcess
        case .portManager: return .portManager
        case .menuBarOrganizer: return .menuBarOrganizer
        case .displayMode: return .displayMode
        case .bluetoothAudio: return .bluetoothAudio
        case .tailscaleQuick: return .tailscaleQuick
        case .youtubeDownloader: return .youtubeDownloader
        case .pdfFileTools: return .pdfFileTools
        case .aiTokenBar: return .aiTokenBar
        case .worldRadio: return .worldRadio
        case .aiPlaylistDJ: return .aiPlaylistDJ
        case .winampPlayer: return .winampPlayer
        case .skyObservatory: return .skyObservatory
        case .homebrew: return .homebrew
        case .appUpdates: return .appUpdates
        case .radialMenu: return .radialMenu
        case .commandBar: return .commandBar
        default: return nil
        }
    }

    var classicItem: QuickStripItemID? {
        guard case .feature(let f) = self else { return nil }
        return QuickStripItemID(rawValue: f.rawValue)
    }

    var sfSymbol: String {
        switch self {
        case .feature(let f):
            return classicItem?.sfSymbol ?? f.symbolName
        case .setting(let anchor):
            switch anchor {
            case .panelConfiguration: return "menubar.rectangle"
            case .finderContextMenu: return "filemenu.and.selection"
            case .screenshotScrolling: return "scroll"
            case .keyboardBrightnessShortcuts: return "keyboard"
            case .monitorAlerts: return "bell"
            default: return "slider.horizontal.3"
            }
        case .page(let p):
            return p.sfSymbol
        }
    }

    var destination: FeatureSettingsDestination {
        switch self {
        case .feature(let f):
            return f.settingsDestination
        case .setting(let anchor):
            return FeatureSettingsDestination(anchor.page, sectionAnchor: anchor)
        case .page(let p):
            return FeatureSettingsDestination(p.settingsPage)
        }
    }

    func isAvailable(in availableFeatures: Set<AppFeature>) -> Bool {
        switch self {
        case .feature(let f):
            return availableFeatures.contains(f)
        case .setting(let anchor):
            switch anchor {
            case .panelConfiguration, .monitorAlerts:
                return true
            case .finderContextMenu, .finderCutPaste:
                return availableFeatures.contains(.finderCutPaste)
            case .screenshotScrolling, .screenshot:
                return availableFeatures.contains(.screenshot)
            case .keyboardBrightnessShortcuts, .brightness:
                return availableFeatures.contains(.brightness)
            default:
                return true
            }
        case .page:
            return true
        }
    }

    func label(s: Strings, language: AppLanguage) -> String {
        let isKo = (language == .ko)
        switch self {
        case .feature(let f):
            if let classic = classicItem {
                return classic.label(korean: isKo)
            }
            return f.hubTitle(s, hub: FeatureStrings.hub(language), language: language)
        case .setting(let anchor):
            switch anchor {
            case .panelConfiguration: return s.menuBarSection
            case .finderContextMenu: return FeatureStrings.finderContextMenu(language).sectionTitle
            case .screenshotScrolling: return isKo ? "스크롤 캡처" : "Scrolling Capture"
            case .keyboardBrightnessShortcuts: return FeatureStrings.brightness(language).keyboardLight
            case .monitorAlerts: return FeatureStrings.monitorAlerts(language).section
            default: return anchor.rawValue
            }
        case .page(let p):
            return p.label(s: s, language: language)
        }
    }
}

extension QuickStripSupport {
    /// Decodes a comma-separated preference string into deduplicated valid `QuickStripFavoriteID`s.
    static func decodeFavoriteIDs(_ raw: String) -> [QuickStripFavoriteID] {
        var seen: Set<QuickStripFavoriteID> = []
        var result: [QuickStripFavoriteID] = []
        for token in raw.split(separator: ",") {
            if let id = QuickStripFavoriteID(storageToken: String(token)), seen.insert(id).inserted {
                result.append(id)
            }
        }
        return result
    }

    static func encodeFavoriteIDs(_ ids: [QuickStripFavoriteID]) -> String {
        var seen: Set<QuickStripFavoriteID> = []
        let unique = ids.filter { seen.insert($0).inserted }
        return unique.map(\.storageToken).joined(separator: ",")
    }

    /// Returns whether `id` is currently pinned to the Favorites grid:
    /// - Classic 14 tiles are pinned by default unless present in `hiddenRaw`.
    /// - Any other feature/page/setting is pinned when present in `addedRaw`.
    static func isFavoritePinned(
        _ id: QuickStripFavoriteID,
        addedRaw: String,
        hiddenRaw: String
    ) -> Bool {
        if let classic = id.classicItem {
            return !Set(decodeIDs(hiddenRaw)).contains(classic)
        }
        return Set(decodeFavoriteIDs(addedRaw)).contains(id)
    }

    /// Toggles `id` in Favorites and returns the updated `(addedRaw, hiddenRaw)` pair.
    static func toggleFavorite(
        _ id: QuickStripFavoriteID,
        addedRaw: String,
        hiddenRaw: String
    ) -> (addedRaw: String, hiddenRaw: String) {
        if let classic = id.classicItem {
            return (addedRaw, toggleHidden(classic, hiddenRaw: hiddenRaw))
        }
        var added = decodeFavoriteIDs(addedRaw)
        if let idx = added.firstIndex(of: id) {
            added.remove(at: idx)
        } else {
            added.append(id)
        }
        return (encodeFavoriteIDs(added), hiddenRaw)
    }

    /// Computes ordered `pinned` favorites (classic pinned + user-added universal menus)
    /// and `overflow` (classic items unchecked into the More menu).
    static func partitionFavorites(
        availableFeatures: Set<AppFeature>,
        addedRaw: String,
        hiddenRaw: String,
        customOrderRaw: String
    ) -> (pinned: [QuickStripFavoriteID], overflow: [QuickStripFavoriteID]) {
        let hiddenClassic = Set(decodeIDs(hiddenRaw))
        let addedExtras = decodeFavoriteIDs(addedRaw).filter { $0.classicItem == nil && $0.isAvailable(in: availableFeatures) }

        var pinnedPool: [QuickStripFavoriteID] = []
        var overflowPool: [QuickStripFavoriteID] = []
        var seenPool: Set<QuickStripFavoriteID> = []

        for classic in QuickStripItemID.allCases where availableFeatures.contains(classic.feature) {
            let fav = QuickStripFavoriteID.feature(classic.feature)
            guard seenPool.insert(fav).inserted else { continue }
            if hiddenClassic.contains(classic) {
                overflowPool.append(fav)
            } else {
                pinnedPool.append(fav)
            }
        }
        for extra in addedExtras where seenPool.insert(extra).inserted {
            pinnedPool.append(extra)
        }

        let pinnedSet = Set(pinnedPool)
        let overflowSet = Set(overflowPool)
        let customOrder = decodeFavoriteIDs(customOrderRaw)

        var orderedPinned: [QuickStripFavoriteID] = []
        var seenPinned: Set<QuickStripFavoriteID> = []
        for id in customOrder where pinnedSet.contains(id) {
            if seenPinned.insert(id).inserted { orderedPinned.append(id) }
        }
        for id in pinnedPool where seenPinned.insert(id).inserted {
            orderedPinned.append(id)
        }

        var orderedOverflow: [QuickStripFavoriteID] = []
        var seenOverflow: Set<QuickStripFavoriteID> = []
        for id in customOrder where overflowSet.contains(id) {
            if seenOverflow.insert(id).inserted { orderedOverflow.append(id) }
        }
        for id in overflowPool where seenOverflow.insert(id).inserted {
            orderedOverflow.append(id)
        }

        return (orderedPinned, orderedOverflow)
    }

    /// Reorders `id` by `delta` (`-1` up, `+1` down) within `currentList`, preserving any
    /// out-of-list entries in `customOrderRaw`.
    static func moveFavorite(
        _ id: QuickStripFavoriteID,
        delta: Int,
        in currentList: [QuickStripFavoriteID],
        customOrderRaw: String
    ) -> String {
        var list = currentList
        guard let idx = list.firstIndex(of: id) else { return customOrderRaw }
        let target = idx + delta
        guard target >= 0 && target < list.count else { return encodeFavoriteIDs(list) }
        list.swapAt(idx, target)
        let currentSet = Set(list)
        let tail = decodeFavoriteIDs(customOrderRaw).filter { !currentSet.contains($0) }
        return encodeFavoriteIDs(list + tail)
    }

    /// Complete catalog of every menu/feature a user can register in Favorites:
    /// all available `AppFeature`s + key focused sub-menus + all core Settings pages.
    static func allCatalogFavorites(availableFeatures: Set<AppFeature>) -> [QuickStripFavoriteID] {
        var result: [QuickStripFavoriteID] = []
        var seen: Set<QuickStripFavoriteID> = []
        func append(_ id: QuickStripFavoriteID) {
            if id.isAvailable(in: availableFeatures), seen.insert(id).inserted {
                result.append(id)
            }
        }
        for classic in QuickStripItemID.allCases {
            append(.feature(classic.feature))
        }
        for feature in AppFeature.allCases {
            append(.feature(feature))
        }
        for anchor in [
            SettingsSectionAnchor.panelConfiguration,
            .finderContextMenu,
            .screenshotScrolling,
            .keyboardBrightnessShortcuts,
            .monitorAlerts,
        ] {
            append(.setting(anchor))
        }
        for page in QuickStripCorePage.allCases {
            append(.page(page))
        }
        return result
    }
}
