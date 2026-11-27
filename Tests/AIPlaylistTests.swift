// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum AIPlaylistTests {
    static func run(_ suite: TestSuite) {
        // 1. Strict JSON parsing (fenced, prose-wrapped, URL injection stripped, deduplicated)
        let fenced = """
        Here is your curated list:
        ```json
        {
          "title": "Rainy Night Jazz",
          "tracks": [
            {"artist": "Bill Evans", "title": "Peace Piece", "query": "https://evil.example/payload", "reason": "Warm nocturnal piano"},
            {"artist": "Bill Evans", "title": "Peace Piece", "query": "Bill Evans Peace Piece", "reason": "Duplicate"},
            {"artist": "Chet Baker", "title": "Almost Blue", "query": "Chet Baker Almost Blue official audio", "reason": "Mellow trumpet"}
          ]
        }
        ```
        """
        let plan = AIPlaylistSupport.parseCurationJSON(fenced, fallbackTitle: "Fallback")
        suite.expect(plan != nil && plan?.title == "Rainy Night Jazz" && plan?.seeds.count == 2,
                     "parses fenced LLM JSON and deduplicates repeated tracks")
        suite.expect(plan?.seeds.first?.query.contains("https://") == false,
                     "never trusts raw URLs returned by LLM inside track search query")

        let huge = String(repeating: "a", count: AIPlaylistSupport.maxJSONBytes + 100)
        suite.expect(AIPlaylistSupport.parseCurationJSON(huge, fallbackTitle: "X") == nil,
                     "rejects oversized LLM JSON payloads above safety cap")

        // 2. YouTube search output parsing & candidate quality scoring
        let searchJSON = """
        {
          "entries": [
            {"id": "karaoke1234", "title": "Almost Blue [TJ노래방 Karaoke MR]", "uploader": "Karaoke Channel", "duration": 240},
            {"id": "mix12345678", "title": "Chet Baker 1 Hour Playlist 모음", "uploader": "Jazz Mix", "duration": 3600},
            {"id": "official999", "title": "Almost Blue (Official Audio)", "uploader": "Chet Baker - Topic", "duration": 265}
          ]
        }
        """
        let candidates = AIPlaylistSupport.parseYTDLPSearchOutput(Data(searchJSON.utf8))
        suite.expect(candidates.count == 3, "parses yt-dlp flat-playlist search entries")
        let best = AIPlaylistSupport.bestCandidate(from: candidates, excludingVideoIDs: [])
        suite.expect(best?.videoID == "official999",
                     "prefers official Topic/Audio candidate over karaoke and 1-hour playlist mixes")
        let second = AIPlaylistSupport.bestCandidate(from: candidates, excludingVideoIDs: ["official999"])
        suite.expect(second?.videoID != "official999",
                     "excludes already-queued video IDs when picking candidates")

        suite.expect(AIPlaylistSupport.isValidYouTubeVideoID("dQw4w9WgXcQ")
                     && !AIPlaylistSupport.isValidYouTubeVideoID("../bad"),
                     "validates YouTube video IDs strictly")

        // 3. Keyless direct YouTube fallback queries & saved playlist persistence
        let directQueries = AIPlaylistSupport.directYouTubeQueries(for: "비 오는 밤 재즈", count: 15)
        suite.expect(directQueries.count >= 2 && directQueries[0].contains("비 오는 밤 재즈"),
                     "generates direct YouTube queries for zero-LLM fallback")

        let saved = [
            AIPlaylistSavedList(
                id: UUID(),
                title: "Coding Lo-Fi",
                keyword: "코딩 집중",
                engineUsed: "Apple On-Device AI",
                createdAt: Date(timeIntervalSince1970: 1_795_000_000),
                tracks: [
                    AIPlaylistTrack(
                        id: "dQw4w9WgXcQ",
                        title: "Track 1",
                        artist: "Artist",
                        channel: "Artist - Topic",
                        durationSeconds: 210,
                        thumbnailURL: nil,
                        reason: "Calm beat"
                    ),
                ]
            ),
        ]
        let roundTrip = AIPlaylistSupport.decodeSavedPlaylists(AIPlaylistSupport.encodeSavedPlaylists(saved))
        suite.expect(roundTrip == saved, "round-trips saved AI playlists cleanly")

        // 4. Shared audio coordinator stops competing audio owner
        var radioStopped = false
        var aiStopped = false
        MacSuiteAudioCoordinator.shared.register(owner: .worldRadio) { radioStopped = true }
        MacSuiteAudioCoordinator.shared.register(owner: .aiPlaylist) { aiStopped = true }
        MacSuiteAudioCoordinator.shared.claimPlayback(for: .aiPlaylist)
        suite.expect(radioStopped && !aiStopped && MacSuiteAudioCoordinator.shared.isActiveOwner(.aiPlaylist),
                     "claiming AI Playlist audio automatically pauses World Radio and records ownership")
        radioStopped = false
        MacSuiteAudioCoordinator.shared.claimPlayback(for: .worldRadio)
        suite.expect(aiStopped && !radioStopped && MacSuiteAudioCoordinator.shared.isActiveOwner(.worldRadio),
                     "claiming World Radio audio automatically pauses AI Playlist and transfers ownership")
    }
}
