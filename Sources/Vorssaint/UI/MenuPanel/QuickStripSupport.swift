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
        case .winampPlayer: return korean ? "MacAmp 플레이어" : "MacAmp Player"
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
