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

    // v1.5.5 Dual-Engine Local Voice DJ & Listener Postcard
    let voiceDJSection: String
    let voiceEngineLabel: String
    let voiceDuoModeLabel: String
    let voiceOpeningIntroLabel: String
    let voiceBetweenTracksLabel: String
    let voiceHost1Label: String
    let voiceHost2Label: String
    let voiceStyleCatalogLabel: String
    let postcardSection: String
    let postcardNicknamePlaceholder: String
    let postcardStoryPlaceholder: String
    let postcardSongPlaceholder: String
    let postcardQueueButton: String
    let postcardPlayNowButton: String
    let continueSetPlaceholder: String
    let continueSetButton: String
    let skipDJTalkButton: String
    let crisisHelpTitle: String
    let crisisHelpBody: String
    var djHostingPromptTitle: String = "DJ hosting style prompt"
    var djHostingPromptCaption: String = "Guide the DJ’s tone, speech style, length, or commentary focus in a short prompt. Applies to upcoming playlists, added tracks, and listener postcards."
    var djHostingPromptPlaceholder: String = "e.g. Host like a calm late-night FM show and include a quick story behind each song…"
    var djHostingPromptExamplesLabel: String = "Examples"
    var djHostingPromptClearButton: String = "Reset"
    var djModeToggleLabel: String = "AI DJ hosting"
    var djModeOffCaption: String = "Plays curated music directly without DJ commentary, voice, or postcards."
    var djModeOnCaption: String = "Enables DJ intros, track commentary, local Voice DJ, and listener postcards."
    var voiceCommentaryIntervalLabel: String = "Commentary interval"
    var voiceCommentaryIntervalCaption: String = "Summarize recent tracks and introduce the next track every X songs."
    var directURLSection: String = "Play or add YouTube URL"
    var directURLPlaceholder: String = "Paste a YouTube video or playlist URL (https://youtu.be/... or playlist?list=...)"
    var directURLPlayNowButton: String = "Play in background"
    var directURLAddButton: String = "Add to playlist"
    var voiceDateWeatherLabel: String = "Date & weather between tracks"
    var voiceDateWeatherCaption: String = "Naturally weaves today’s date and current local weather into DJ transitions."
    var voiceStarNewsLabel: String = "Star News (tonight’s constellations)"
    var voiceWeatherCityLabel: String = "Weather & night-sky city"
    var playStarNewsNowButton: String = "Play Star News now"
    var favoritesFoldersSection: String = "Liked Songs & Folders"
    var listenTogetherSection: String = "Listen Together (Live URL Share)"
    var listenTogetherTransportLabel: String = "Live link transport"
    var listenTogetherAllowRequestsLabel: String = "Allow friend postcards & song requests"
    var listenTogetherStartButton: String = "Start Live Link"
    var listenTogetherStopButton: String = "End Live"
    var listenTogetherCopyURLButton: String = "Copy Live URL"
    var listenTogetherRotateButton: String = "New Link"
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
        pageTitle: "AI YouTube Playlist DJ",
        hubDescription: "Curate continuous YouTube music playlists with Codex, Claude, Apple On-Device AI, Ollama, or keyless YouTube InnerTube search, with optional on-device Voice DJ commentary (Supertonic-3 or OmniVoice 0.6B) and listener story postcards.",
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
        noticeCaption: "Coordinates automatically with World Radio so audio never overlaps. Local DJ voice models (Supertonic under BigScience Open RAIL-M; OmniVoice under Apache-2.0) and user-supplied voice samples stay strictly on this Mac. Use only in compliance with applicable copyright laws and third-party platform terms of service.",
        voiceDJSection: "Local Voice DJ (Supertonic-3 / OmniVoice 0.6B)",
        voiceEngineLabel: "Voice engine",
        voiceDuoModeLabel: "Two-host radio mode (DJ 1 & DJ 2)",
        voiceOpeningIntroLabel: "Opening welcome intro",
        voiceBetweenTracksLabel: "Track-to-track DJ commentary",
        voiceHost1Label: "DJ 1 profile",
        voiceHost2Label: "DJ 2 profile",
        voiceStyleCatalogLabel: "Voice style JSON pack (30 styles)",
        postcardSection: "Listener story postcard",
        postcardNicknamePlaceholder: "Nickname (optional)",
        postcardStoryPlaceholder: "Share a short story, mood, or moment for the DJ to read on air…",
        postcardSongPlaceholder: "Requested song (optional; AI picks one if left blank)",
        postcardQueueButton: "Queue after current track",
        postcardPlayNowButton: "Read now",
        continueSetPlaceholder: "Optional direction (e.g. slightly calmer, more acoustic)…",
        continueSetButton: "Add 10 more",
        skipDJTalkButton: "Skip talk",
        crisisHelpTitle: "Support resources available 24/7",
        crisisHelpBody: "If you are going through a difficult time or having thoughts of self-harm, please reach out right away. In the US/Canada call or text 988 (Suicide & Crisis Lifeline); in Korea call 109 (24/7 free). You do not have to carry this alone."
    )

    static let ko = AIPlaylistStrings(
        pageTitle: "AI 유튜브 플레이리스트 DJ",
        hubDescription: "키워드·분위기·사연을 입력하면 Codex·Claude·Apple 로컬 AI·Ollama가 맞춤 선곡하고 YouTube InnerTube 정밀 매칭으로 연속 재생합니다. 원할 때 로컬 보이스 DJ(Supertonic-3 · OmniVoice 0.6B)로 곡 소개와 사연 읽기를 함께 즐길 수 있습니다.",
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
        noticeCaption: "전세계 라디오와 자동으로 겹치지 않도록 전환됩니다. 로컬 보이스 모델(Supertonic: BigScience Open RAIL-M, OmniVoice: Apache-2.0)과 사용자가 등록한 목소리 샘플은 이 Mac 내부에만 저장됩니다. 외부 미디어 재생 시 저작권법 및 해당 플랫폼 이용약관 준수 책임은 사용자에게 있습니다.",
        voiceDJSection: "로컬 보이스 DJ (Supertonic-3 · OmniVoice 0.6B)",
        voiceEngineLabel: "음성 합성 엔진",
        voiceDuoModeLabel: "2인 진행 모드 (DJ 1 · DJ 2)",
        voiceOpeningIntroLabel: "첫 곡 시작 전 오프닝 멘트",
        voiceBetweenTracksLabel: "곡 사이 DJ 소개 멘트",
        voiceHost1Label: "DJ 1 설정",
        voiceHost2Label: "DJ 2 설정",
        voiceStyleCatalogLabel: "보이스 스타일 JSON 모음 (30종)",
        postcardSection: "사연 엽서 보내기",
        postcardNicknamePlaceholder: "닉네임 (선택)",
        postcardStoryPlaceholder: "오늘의 기분이나 DJ가 읽어주었으면 하는 짧은 사연을 적어주세요…",
        postcardSongPlaceholder: "신청곡 (선택 · 비워두면 AI가 사연에 맞는 곡을 선곡합니다)",
        postcardQueueButton: "다음 곡 전에 소개",
        postcardPlayNowButton: "지금 바로 읽기",
        continueSetPlaceholder: "이어서 추가할 방향 (선택 · 예: 조금 더 잔잔하게, 90년대 위주)…",
        continueSetButton: "10곡 더 고르기",
        skipDJTalkButton: "멘트 건너뛰기",
        crisisHelpTitle: "24시간 도움받을 수 있는 곳",
        crisisHelpBody: "지금 마음이 많이 힘드시거나 혼자 감당하기 어려운 순간이라면, 자살예방 상담전화 109번(24시간 무료)이나 정신건강 상담전화 1577-0199로 바로 연락해 보세요. 해외에서는 988 또는 현지 긴급 상담전화를 이용하실 수 있습니다.",
        djHostingPromptTitle: "DJ 진행 방식 프롬프트",
        djHostingPromptCaption: "오프닝, 곡 소개, 사연 반응의 말투·길이·해설 포인트를 간단한 프롬프트로 지시합니다. 다음 선곡·추가 곡·사연부터 바로 반영됩니다.",
        djHostingPromptPlaceholder: "예: 심야 라디오처럼 차분하고 시적으로 진행하고, 곡의 탄생 배경을 한 문장씩 곁들여줘…",
        djHostingPromptExamplesLabel: "진행 방식 예시",
        djHostingPromptClearButton: "초기화",
        djModeToggleLabel: "AI DJ 진행 사용",
        djModeOffCaption: "DJ 멘트·음성·사연 없이 선곡된 음악만 바로 재생합니다.",
        djModeOnCaption: "오프닝 멘트·곡 사이 소개·로컬 보이스 DJ·청취자 사연 기능을 함께 사용합니다.",
        voiceCommentaryIntervalLabel: "DJ 멘트 주기",
        voiceCommentaryIntervalCaption: "매 곡마다 말하지 않고, 설정한 곡 수마다 직전 곡들을 정리해 다음 곡과 함께 소개합니다.",
        directURLSection: "유튜브 주소 바로 재생 · 재생목록 추가",
        directURLPlaceholder: "유튜브 영상 또는 재생목록 주소 붙여넣기 (https://youtu.be/... / playlist?list=...)",
        directURLPlayNowButton: "백그라운드 바로 재생",
        directURLAddButton: "재생목록에 추가",
        voiceDateWeatherLabel: "곡 사이 날짜·날씨 안내",
        voiceDateWeatherCaption: "곡 사이에 오늘 날짜와 현재 날씨·기온 멘트를 자연스럽게 들려줍니다.",
        voiceStarNewsLabel: "별그대소식 (오늘의 밤하늘 별자리)",
        voiceWeatherCityLabel: "날씨·밤하늘 기준 도시",
        playStarNewsNowButton: "별그대소식 지금 듣기",
        favoritesFoldersSection: "하트 표시한 곡 · 분류 폴더",
        listenTogetherSection: "함께 듣기 (라이브 URL 공유)",
        listenTogetherTransportLabel: "공유 링크 방식",
        listenTogetherAllowRequestsLabel: "친구 사연 · 신청곡 받기",
        listenTogetherStartButton: "라이브 링크 만들기",
        listenTogetherStopButton: "방송 종료",
        listenTogetherCopyURLButton: "링크 복사",
        listenTogetherRotateButton: "새 링크 발급"
    )
}
