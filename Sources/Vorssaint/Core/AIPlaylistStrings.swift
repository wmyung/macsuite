// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct AIPlaylistStrings {
    let pageTitle: String
    let hubDescription: String
    let keywordSection: String
    let keywordPlaceholder: String
    let generateButton: String
    let stopGeneratingButton: String
    let engineLabel: String
    let ollamaModelLabel: String
    let trackCountLabel: String
    let nowPlayingSection: String
    let queueSection: String
    let savedSection: String
    let savePlaylistButton: String
    let openOnYouTubeButton: String
    let sendToDownloaderButton: String
    let emptyQueueHint: String
    let emptySavedHint: String
    let noticeCaption: String
}

extension FeatureStrings {
    static func aiPlaylistDJ(_ language: AppLanguage) -> AIPlaylistStrings {
        switch language {
        case .ko: return .ko
        default: return .en
        }
    }
}

private extension AIPlaylistStrings {
    static let en = AIPlaylistStrings(
        pageTitle: "AI YouTube Playlist",
        hubDescription: "Type any mood, artist, or activity keyword to curate and stream a continuous YouTube music playlist using on-device Apple AI, Codex CLI, Claude CLI, Ollama, or direct YouTube search.",
        keywordSection: "Create playlist from keyword",
        keywordPlaceholder: "e.g. rainy night jazz, deep focus lo-fi, 90s Korean ballad",
        generateButton: "Create & Play",
        stopGeneratingButton: "Cancel",
        engineLabel: "Curation engine",
        ollamaModelLabel: "Ollama model",
        trackCountLabel: "Tracks",
        nowPlayingSection: "Now playing",
        queueSection: "Playlist queue",
        savedSection: "Saved playlists",
        savePlaylistButton: "Save playlist",
        openOnYouTubeButton: "Open in YouTube",
        sendToDownloaderButton: "Download",
        emptyQueueHint: "Enter a keyword above or click a mood chip to generate a playlist and start playing immediately.",
        emptySavedHint: "No saved playlists yet.",
        noticeCaption: "Streams YouTube audio directly without DJ voice chatter. Uses your installed yt-dlp binary and automatically pauses World Radio while playing."
    )

    static let ko = AIPlaylistStrings(
        pageTitle: "AI 유튜브 플레이리스트",
        hubDescription: "키워드·분위기·상황을 입력하면 로컬 AI(Apple 온디바이스·Ollama) 또는 Codex·Claude CLI가 맞춤 곡을 선곡하고 유튜브에서 바로 연속 재생합니다.",
        keywordSection: "키워드로 플레이리스트 만들기",
        keywordPlaceholder: "예: 비 오는 밤 재즈, 코딩 집중 로파이, 2000년대 드라이브 발라드",
        generateButton: "생성하고 재생",
        stopGeneratingButton: "취소",
        engineLabel: "선곡 AI 엔진",
        ollamaModelLabel: "Ollama 모델",
        trackCountLabel: "곡 수",
        nowPlayingSection: "지금 재생 중",
        queueSection: "재생 목록",
        savedSection: "저장된 플레이리스트",
        savePlaylistButton: "목록 저장",
        openOnYouTubeButton: "유튜브 열기",
        sendToDownloaderButton: "다운로드",
        emptyQueueHint: "위 입력창에 키워드를 입력하거나 추천 분위기 칩을 클릭하면 즉시 재생목록을 만들고 첫 곡부터 재생합니다.",
        emptySavedHint: "저장된 플레이리스트가 아직 없습니다.",
        noticeCaption: "불필요한 디제잉·음성 멘트 없이 선곡된 유튜브 음악만 깔끔하게 연속 재생합니다. 전세계 라디오와 자동으로 겹치지 않도록 전환됩니다."
    )
}
