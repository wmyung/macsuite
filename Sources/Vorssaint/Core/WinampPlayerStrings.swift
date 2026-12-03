// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for MacAmp Classic Audio Player (Winamp homage).
struct WinampPlayerStrings {
    let pageTitle: String
    let hubDescription: String
    let playerSection: String
    let equalizerSection: String
    let playlistSection: String
    let openMiniWindowButton: String
    let alwaysOnTopLabel: String
    let addFilesButton: String
    let addFolderButton: String
    let importM3UButton: String
    let exportM3UButton: String
    let clearPlaylistButton: String
    let eqEnableLabel: String
    let eqPresetLabel: String
    let eqPreampLabel: String
}

extension FeatureStrings {
    static func winampPlayer(_ language: AppLanguage) -> WinampPlayerStrings {
        switch language {
        case .ko: return .ko
        default: return .enUS
        }
    }
}

extension WinampPlayerStrings {
    static let ko = WinampPlayerStrings(
        pageTitle: "MacAmp 클래식 MP3 플레이어",
        hubDescription: "옛날 Winamp 감성을 오마주한 레트로 MP3·FLAC·M4A 오디오 플레이어입니다. 실시간 20밴드 스펙트럼 비주얼라이저, 10밴드 그래픽 이퀄라이저, 플레이리스트(M3U)와 분리형 미니 플로팅 창을 지원합니다.",
        playerSection: "클래식 오디오 데크",
        equalizerSection: "10밴드 그래픽 이퀄라이저",
        playlistSection: "재생 목록 (Playlist)",
        openMiniWindowButton: "미니 플로팅 창 열기",
        alwaysOnTopLabel: "미니 창 항상 위에 표시",
        addFilesButton: "음원 추가…",
        addFolderButton: "폴더 추가…",
        importM3UButton: "M3U 불러오기",
        exportM3UButton: "M3U 내보내기",
        clearPlaylistButton: "목록 비우기",
        eqEnableLabel: "이퀄라이저 활성화",
        eqPresetLabel: "EQ 프리셋",
        eqPreampLabel: "프리앰프 (Preamp)"
    )

    static let enUS = WinampPlayerStrings(
        pageTitle: "MacAmp Classic MP3 Player",
        hubDescription: "Retro Winamp-inspired local MP3, FLAC, M4A, and WAV player with a live 20-band FFT spectrum visualizer, 10-band graphic equalizer, M3U playlists, and a detachable floating classic window.",
        playerSection: "Classic Audio Deck",
        equalizerSection: "10-Band Graphic Equalizer",
        playlistSection: "Playlist Editor",
        openMiniWindowButton: "Open Floating Mini Window",
        alwaysOnTopLabel: "Keep mini window always on top",
        addFilesButton: "Add Audio…",
        addFolderButton: "Add Folder…",
        importM3UButton: "Import M3U",
        exportM3UButton: "Export M3U",
        clearPlaylistButton: "Clear",
        eqEnableLabel: "Enable Equalizer",
        eqPresetLabel: "EQ Preset",
        eqPreampLabel: "Preamp"
    )
}
