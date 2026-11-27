// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum AIPlaylistEngineChoice: String, CaseIterable, Identifiable, Codable {
    case auto
    case codexCLI
    case claudeCLI
    case appleOnDevice
    case ollama
    case youtubeDirect

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> AIPlaylistEngineChoice {
        guard let raw, let value = AIPlaylistEngineChoice(rawValue: raw) else { return .auto }
        return value
    }

    func label(korean: Bool) -> String {
        switch self {
        case .auto:
            return korean ? "자동 추천 (Codex·Claude → Apple 로컬 → Ollama → YouTube)" : "Auto (Codex/Claude -> Apple On-Device -> Ollama -> YouTube)"
        case .codexCLI:
            return korean ? "Codex CLI 연결" : "Codex CLI"
        case .claudeCLI:
            return korean ? "Claude Code CLI 연결" : "Claude Code CLI"
        case .appleOnDevice:
            return korean ? "Apple 온디바이스 로컬 AI (macOS 26)" : "Apple On-Device AI (macOS 26)"
        case .ollama:
            return korean ? "Ollama 로컬 LLM (localhost)" : "Ollama Local LLM (localhost)"
        case .youtubeDirect:
            return korean ? "YouTube 직접 검색 (AI 없이 빠름)" : "Direct YouTube Search (No LLM)"
        }
    }

    func shortBadge(korean: Bool) -> String {
        switch self {
        case .auto: return korean ? "자동" : "Auto"
        case .codexCLI: return "Codex"
        case .claudeCLI: return "Claude"
        case .appleOnDevice: return "Apple AI"
        case .ollama: return "Ollama"
        case .youtubeDirect: return "YouTube"
        }
    }
}

struct AIPlaylistCuratedSeed: Codable, Equatable {
    let artist: String
    let title: String
    let query: String
    let reason: String?
}

struct AIPlaylistCurationPlan: Equatable {
    let title: String
    let seeds: [AIPlaylistCuratedSeed]
}

struct AIPlaylistTrack: Identifiable, Codable, Equatable {
    let id: String // YouTube video ID
    let title: String
    let artist: String
    let channel: String
    let durationSeconds: Int?
    let thumbnailURL: String?
    let reason: String?

    var watchURLString: String {
        "https://www.youtube.com/watch?v=\(id)"
    }

    var formattedDuration: String? {
        guard let sec = durationSeconds, sec > 0 else { return nil }
        let m = sec / 60
        let s = sec % 60
        return String(format: "%d:%02d", locale: Locale(identifier: "en_US_POSIX"), m, s)
    }
}

struct AIPlaylistSavedList: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let keyword: String
    let engineUsed: String
    let createdAt: Date
    let tracks: [AIPlaylistTrack]
}

struct YouTubeSearchCandidate: Equatable {
    let videoID: String
    let title: String
    let uploader: String
    let durationSeconds: Int?
    let thumbnailURL: String?
}

/// Pure, testable curation prompt builder, strict JSON parser, YouTube candidate scorer/filter,
/// and saved playlist codec for `AIPlaylistService`.
enum AIPlaylistSupport {
    static let maxJSONBytes = 128 * 1024

    static let moodPresetsKo: [String] = [
        "비 오는 밤 재즈",
        "코딩 집중 로파이",
        "신나는 드라이브 K-Pop",
        "잔잔한 새벽 인디 발라드",
        "운동할 때 에너지 팝",
        "카페 어쿠스틱 피아노",
    ]

    static let moodPresetsEn: [String] = [
        "Rainy night jazz",
        "Deep focus coding lo-fi",
        "Upbeat night drive pop",
        "Acoustic coffee shop",
        "High energy workout",
        "Chill city pop classics",
    ]

    static func buildCurationPrompt(keyword: String, count: Int) -> String {
        let clampedCount = min(max(count, 5), 30)
        let cleanKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        Curate a music playlist of exactly \(clampedCount) real, well-known songs matching this keyword/mood: "\(cleanKeyword)".
        Requirements:
        - Output ONLY raw valid JSON (no markdown fences, no commentary, no DJ chatter).
        - Schema: {"title":"Short playlist title","tracks":[{"artist":"Artist Name","title":"Song Title","query":"Artist Name Song Title official audio","reason":"<=8 words"}]}
        - Include ONLY real songs that exist on YouTube. Avoid duplicates, 1-hour mixes, karaoke/MR, and covers.
        - Match the language/style implied by the keyword naturally.
        """
    }

    /// Parses LLM output into a sanitized curation plan. Tolerates fenced JSON or leading/trailing
    /// text around the JSON object, caps size, deduplicates tracks, and never trusts raw URLs.
    static func parseCurationJSON(_ rawText: String, fallbackTitle: String) -> AIPlaylistCurationPlan? {
        guard !rawText.isEmpty, rawText.utf8.count <= maxJSONBytes else { return nil }
        guard let jsonString = extractFirstJSONObject(from: rawText),
              let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTracks = root["tracks"] as? [[String: Any]] else {
            return nil
        }

        let title = (root["title"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (title?.isEmpty == false ? title! : fallbackTitle)

        var seen = Set<String>()
        var seeds: [AIPlaylistCuratedSeed] = []
        for item in rawTracks {
            let artist = sanitizeField(item["artist"] as? String ?? "")
            let songTitle = sanitizeField(item["title"] as? String ?? "")
            guard !songTitle.isEmpty else { continue }
            var query = sanitizeField(item["query"] as? String ?? "")
            // Never accept arbitrary URLs injected by an LLM as a query.
            if query.isEmpty || query.lowercased().contains("http://") || query.lowercased().contains("https://") {
                query = artist.isEmpty ? "\(songTitle) official audio" : "\(artist) \(songTitle) official audio"
            }
            let dedupeKey = "\(artist.lowercased())::\(songTitle.lowercased())"
            guard seen.insert(dedupeKey).inserted else { continue }
            let reason = sanitizeField(item["reason"] as? String ?? "")
            seeds.append(AIPlaylistCuratedSeed(
                artist: artist,
                title: songTitle,
                query: query,
                reason: reason.isEmpty ? nil : reason
            ))
            if seeds.count >= 30 { break }
        }
        guard !seeds.isEmpty else { return nil }
        return AIPlaylistCurationPlan(title: finalTitle, seeds: seeds)
    }

    /// Generates clean direct YouTube search queries when no LLM is used (zero-key fallback).
    static func directYouTubeQueries(for keyword: String, count: Int) -> [String] {
        let trimmed = sanitizeField(keyword)
        guard !trimmed.isEmpty else { return [] }
        let suffixes = [
            "official audio",
            "music playlist",
            "best songs",
            "topic",
        ]
        var queries: [String] = []
        let targetBatches = max(1, min(4, (count + 5) / 6))
        for i in 0..<targetBatches {
            queries.append("\(trimmed) \(suffixes[i % suffixes.count])")
        }
        return queries
    }

    /// Parses newline-delimited or object JSON from `yt-dlp -J --flat-playlist ytsearchN:...`.
    static func parseYTDLPSearchOutput(_ data: Data) -> [YouTubeSearchCandidate] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let entries: [[String: Any]]
        if let list = root["entries"] as? [[String: Any]] {
            entries = list
        } else if root["id"] != nil {
            entries = [root]
        } else {
            return []
        }

        var result: [YouTubeSearchCandidate] = []
        for entry in entries {
            guard let rawID = entry["id"] as? String,
                  isValidYouTubeVideoID(rawID) else { continue }
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }
            let uploader = (entry["uploader"] as? String ?? entry["channel"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let duration: Int? = {
                if let d = entry["duration"] as? Double { return Int(d.rounded()) }
                if let i = entry["duration"] as? Int { return i }
                return nil
            }()
            var thumb = entry["thumbnail"] as? String
            if thumb == nil, let thumbs = entry["thumbnails"] as? [[String: Any]] {
                thumb = thumbs.last?["url"] as? String
            }
            if thumb == nil {
                thumb = "https://i.ytimg.com/vi/\(rawID)/hqdefault.jpg"
            }
            result.append(YouTubeSearchCandidate(
                videoID: rawID,
                title: title,
                uploader: uploader,
                durationSeconds: duration,
                thumbnailURL: thumb
            ))
        }
        return result
    }

    /// Selects the highest-quality music candidate for a curated seed, filtering out
    /// karaoke/MR, covers, 1-hour mixes, shorts, fancams, and reaction videos.
    static func bestCandidate(
        from candidates: [YouTubeSearchCandidate],
        excludingVideoIDs: Set<String>
    ) -> YouTubeSearchCandidate? {
        let filtered = candidates.filter { !excludingVideoIDs.contains($0.videoID) }
        guard !filtered.isEmpty else { return nil }
        return filtered.max { scoreCandidate($0) < scoreCandidate($1) }
    }

    static func scoreCandidate(_ c: YouTubeSearchCandidate) -> Int {
        let lowerTitle = c.title.lowercased()
        let lowerUploader = c.uploader.lowercased()
        var score = 100

        // Duration guard: prefer standard song lengths (1.5m .. 10m), strongly penalize shorts & hour-long mixes.
        if let dur = c.durationSeconds {
            if dur < 60 { score -= 80 }
            else if dur > 900 { score -= 120 } // > 15 minutes (mix/compilation)
            else if dur >= 100 && dur <= 480 { score += 20 }
        }

        // Strongly reward official artist / Topic / VEVO / Official Audio uploads.
        if lowerUploader.hasSuffix("- topic") || lowerUploader.contains("vevo") {
            score += 45
        }
        if lowerTitle.contains("official audio") || lowerTitle.contains("official m/v")
            || lowerTitle.contains("official mv") || lowerTitle.contains("official video") {
            score += 25
        }

        // Penalize non-original / undesirable results.
        let penalties = [
            "karaoke", "mr 제거", "mr제거", "노래방", "금영", "태진", "tj노래방", "instrumental",
            "cover", "커버", "reaction", "리액션", "fancam", "직캠", "1 hour", "1시간", "playlist",
            "플레이리스트", "모음", "full album", "slowed", "sped up", "nightcore", "8d audio", "shorts",
        ]
        for bad in penalties where lowerTitle.contains(bad) {
            score -= 55
        }

        return score
    }

    static func isValidYouTubeVideoID(_ id: String) -> Bool {
        guard id.count >= 8 && id.count <= 20 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "-" || scalar == "_"
        }
    }

    // MARK: - Rolling Local Audio Cache Support

    static let maxCachedAudioFiles = 15
    static let maxCachedAudioBytes: Int64 = 150 * 1024 * 1024
    static let playableAudioExtensions: Set<String> = ["m4a", "mp4", "aac", "mp3", "wav", "caf"]

    struct CachedAudioEntry: Equatable {
        let videoID: String
        let fileURL: URL
        let sizeBytes: Int64
        let modifiedAt: Date
    }

    enum YTDLPAudioErrorKind: Equatable {
        case none
        case outdatedOrChallenge
        case networkOrBlocked
        case unavailable
    }

    /// Returns which cached audio files should be evicted (oldest-first) to stay within
    /// `maxFiles` and `maxBytes`, while never evicting `protectedVideoIDs`.
    static func cacheEvictionCandidates(
        entries: [CachedAudioEntry],
        protectedVideoIDs: Set<String>,
        maxFiles: Int = maxCachedAudioFiles,
        maxBytes: Int64 = maxCachedAudioBytes
    ) -> [URL] {
        let sorted = entries.sorted { $0.modifiedAt < $1.modifiedAt }
        var remainingCount = sorted.count
        var remainingBytes = sorted.reduce(Int64(0)) { $0 + max(0, $1.sizeBytes) }
        guard remainingCount > maxFiles || remainingBytes > maxBytes else { return [] }

        var toDelete: [URL] = []
        for entry in sorted {
            guard remainingCount > maxFiles || remainingBytes > maxBytes else { break }
            if protectedVideoIDs.contains(entry.videoID) { continue }
            toDelete.append(entry.fileURL)
            remainingCount -= 1
            remainingBytes -= max(0, entry.sizeBytes)
        }
        return toDelete
    }

    /// Classifies `yt-dlp` stderr output so the UI can distinguish outdated engine/challenge
    /// errors (offering 1-click yt-dlp update) from unavailable videos or transient network issues.
    static func classifyYTDLPError(_ stderr: String) -> YTDLPAudioErrorKind {
        let lower = stderr.lowercased()
        guard !lower.isEmpty else { return .none }
        let challengeMarkers = [
            "http error 403",
            "403: forbidden",
            "sign in to confirm",
            "js runtime",
            "no supported javascript runtime",
            "nsig extraction failed",
            "sabr",
            "unable to extract",
            "please update yt-dlp",
            "po token",
        ]
        if challengeMarkers.contains(where: { lower.contains($0) }) {
            return .outdatedOrChallenge
        }
        let unavailableMarkers = [
            "video unavailable",
            "private video",
            "members-only",
            "age-restricted",
            "copyright claim",
            "this video is not available",
            "has been removed",
        ]
        if unavailableMarkers.contains(where: { lower.contains($0) }) {
            return .unavailable
        }
        let networkMarkers = [
            "timed out",
            "urlopen error",
            "connection reset",
            "temporary failure in name resolution",
            "ssl:",
            "network is unreachable",
        ]
        if networkMarkers.contains(where: { lower.contains($0) }) {
            return .networkOrBlocked
        }
        return .none
    }

    static func encodeSavedPlaylists(_ lists: [AIPlaylistSavedList]) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(lists)
    }

    static func decodeSavedPlaylists(_ data: Data?) -> [AIPlaylistSavedList] {
        guard let data, !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([AIPlaylistSavedList].self, from: data)) ?? []
    }

    private static func sanitizeField(_ raw: String) -> String {
        let stripped = raw.unicodeScalars
            .filter { $0.value >= 0x20 && $0.value != 0x7F }
        return String(String.UnicodeScalarView(stripped))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(160)
            .description
    }

    /// Extracts the first balanced `{ ... }` JSON object from arbitrary LLM text.
    static func extractFirstJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }
}
