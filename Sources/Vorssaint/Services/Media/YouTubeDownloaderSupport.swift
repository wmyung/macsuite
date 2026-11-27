// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum YouTubeDownloadMode: String, CaseIterable, Identifiable {
    case video
    case audio

    var id: String { rawValue }
}

enum YouTubeVideoQuality: String, CaseIterable, Identifiable {
    case best
    case p2160
    case p1080
    case p720
    case p480

    var id: String { rawValue }

    var maxHeight: Int? {
        switch self {
        case .best: return nil
        case .p2160: return 2160
        case .p1080: return 1080
        case .p720: return 720
        case .p480: return 480
        }
    }

    var displayLabel: String {
        switch self {
        case .best: return "Best"
        case .p2160: return "2160p (4K)"
        case .p1080: return "1080p"
        case .p720: return "720p"
        case .p480: return "480p"
        }
    }
}

enum YouTubeAudioFormat: String, CaseIterable, Identifiable {
    case m4a
    case mp3
    case wav

    var id: String { rawValue }

    var displayLabel: String {
        switch self {
        case .m4a: return "M4A"
        case .mp3: return "MP3"
        case .wav: return "WAV"
        }
    }

    /// True when ffmpeg is required to transcode/remux this audio format.
    var requiresFFmpeg: Bool {
        switch self {
        case .m4a: return false
        case .mp3, .wav: return true
        }
    }
}

struct YouTubeDownloadProgress: Equatable {
    let fraction: Double?
    let detail: String
    let playlistIndex: Int?
    let playlistCount: Int?
    let phase: String?

    init(
        fraction: Double?,
        detail: String,
        playlistIndex: Int? = nil,
        playlistCount: Int? = nil,
        phase: String? = nil
    ) {
        self.fraction = fraction
        self.detail = detail
        self.playlistIndex = playlistIndex
        self.playlistCount = playlistCount
        self.phase = phase
    }
}

/// Pure, testable URL validation, checksum parsing, argument construction, and
/// stdout/progress parsing for `YouTubeDownloaderService`. Zero shell invocation.
enum YouTubeDownloaderSupport {
    static let ffmpegSearchPaths: [String] = [
        "/opt/homebrew/bin/ffmpeg",
        "/usr/local/bin/ffmpeg",
    ]

    private static let allowedHosts: Set<String> = [
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "music.youtube.com",
        "youtu.be",
        "www.youtu.be",
    ]

    /// Validates and normalizes a pasted YouTube URL. Rejects leading `-` flags,
    /// control characters, non-HTTP(S) schemes, and non-YouTube hosts.
    static func validatedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }
        guard !trimmed.hasPrefix("-") else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }

        let candidate: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            candidate = trimmed
        } else {
            candidate = "https://" + trimmed
        }

        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host?.lowercased(),
              allowedHosts.contains(host),
              components.user == nil,
              components.password == nil,
              let url = components.url else {
            return nil
        }

        let path = components.path
        if host.hasSuffix("youtu.be") {
            let videoID = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !videoID.isEmpty else { return nil }
            return url
        }

        // Require a real watch/shorts/live/embed/playlist/channel path on youtube.com.
        let loweredPath = path.lowercased()
        let hasQueryV = components.queryItems?.contains(where: { $0.name == "v" && !($0.value ?? "").isEmpty }) == true
        let hasQueryList = components.queryItems?.contains(where: { $0.name == "list" && !($0.value ?? "").isEmpty }) == true
        let validPath = (loweredPath == "/watch" && hasQueryV)
            || (loweredPath == "/playlist" && hasQueryList)
            || loweredPath.hasPrefix("/shorts/")
            || loweredPath.hasPrefix("/live/")
            || loweredPath.hasPrefix("/embed/")
        guard validPath else { return nil }
        return url
    }

    /// Returns `true` when the URL is a dedicated `/playlist?list=...` page (no single `v=` video).
    static func isPlaylistURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let hasList = components.queryItems?.contains(where: { $0.name == "list" && !($0.value ?? "").isEmpty }) == true
        return components.path.lowercased() == "/playlist" && hasList
    }

    /// Returns `true` when any `list=` query parameter is present (either `/playlist` or `/watch?v=...&list=...`).
    static func hasPlaylistParameter(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return components.queryItems?.contains(where: { $0.name == "list" && !($0.value ?? "").isEmpty }) == true
    }

    /// Returns `true` for YouTube auto-generated infinite radio mixes (`list=RD...` except curated `RDCLAK...`).
    static func isAutoMixPlaylistURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let list = components.queryItems?.first(where: { $0.name == "list" })?.value else {
            return false
        }
        return list.hasPrefix("RD") && !list.hasPrefix("RDCLAK")
    }

    /// Builds argv passed directly to `Process` (no shell). Always places `--`
    /// immediately before the validated URL so nothing can be interpreted as a flag.
    static func buildArguments(
        url: URL,
        mode: YouTubeDownloadMode,
        videoQuality: YouTubeVideoQuality,
        audioFormat: YouTubeAudioFormat,
        allowPlaylist: Bool,
        outputDirectory: String,
        ffmpegDirectory: String?
    ) -> [String] {
        // Dedicated `/playlist?list=` links ALWAYS download the full playlist; `/watch?v=...&list=...`
        // follows the user's `allowPlaylist` toggle (capped cleanly so auto-mixes never run forever).
        let effectiveAllowPlaylist = allowPlaylist || isPlaylistURL(url)
        let outputTemplate = effectiveAllowPlaylist
            ? "%(playlist_title,playlist_id).80s/%(playlist_index)03d - %(title).100s [%(id)s].%(ext)s"
            : "%(title).120s [%(id)s].%(ext)s"

        var args: [String] = [
            "--ignore-config",
            "--newline",
            "--no-color",
            "--no-mtime",
            "--restrict-filenames",
            // `--print` implicitly enables `--quiet` in yt-dlp unless `--progress` is explicitly set.
            "--progress",
            "--progress-template",
            "download:MACSUITE_PROG:%(info.playlist_index)s|%(info.n_entries)s|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s",
            "--print", "before_dl:MACSUITE_TITLE:%(title)s",
            "--print", "after_move:MACSUITE_FILE:%(filepath)s",
            "-P", outputDirectory,
            "-o", outputTemplate,
        ]

        if effectiveAllowPlaylist {
            args.append(contentsOf: ["--yes-playlist", "--ignore-errors", "-I", isAutoMixPlaylistURL(url) ? "1:50" : "1:200"])
        } else {
            args.append("--no-playlist")
        }

        if let ffmpegDirectory, !ffmpegDirectory.isEmpty {
            args.append(contentsOf: ["--ffmpeg-location", ffmpegDirectory])
        }

        let hasFFmpeg = (ffmpegDirectory != nil && !(ffmpegDirectory?.isEmpty ?? true))

        switch mode {
        case .video:
            let formatSelector: String
            if hasFFmpeg {
                if let maxH = videoQuality.maxHeight {
                    formatSelector = "bestvideo[height<=\(maxH)][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=\(maxH)]+bestaudio/best[height<=\(maxH)][ext=mp4]/best[height<=\(maxH)]/best"
                } else {
                    formatSelector = "bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best[ext=mp4]/best"
                }
                args.append(contentsOf: ["-f", formatSelector, "--merge-output-format", "mp4"])
            } else {
                // Without ffmpeg, prefer single-file muxed MP4 streams that need no merging.
                if let maxH = videoQuality.maxHeight {
                    formatSelector = "best[height<=\(maxH)][ext=mp4]/best[height<=\(maxH)]/best"
                } else {
                    formatSelector = "best[ext=mp4]/best"
                }
                args.append(contentsOf: ["-f", formatSelector])
            }

        case .audio:
            if hasFFmpeg {
                args.append(contentsOf: [
                    "-f", "bestaudio/best",
                    "-x",
                    "--audio-format", audioFormat.rawValue,
                    "--audio-quality", "0",
                ])
            } else {
                // Without ffmpeg, download native M4A audio stream directly.
                args.append(contentsOf: ["-f", "bestaudio[ext=m4a]/bestaudio/best"])
            }
        }

        args.append("--")
        args.append(url.absoluteString)
        return args
    }

    /// Parses structured `MACSUITE_PROG:index|count|pct|speed|eta` lines, playlist item counters,
    /// post-processing phase transitions, and standard `[download]` progress lines.
    static func parseProgressLine(_ line: String) -> YouTubeDownloadProgress? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("MACSUITE_PROG:") {
            let payload = String(trimmed.dropFirst("MACSUITE_PROG:".count))
            let fields = payload.split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 5 else { return nil }
            let idx = Int(fields[0])
            let count = Int(fields[1])
            let pctRaw = fields[2]
            var fraction: Double?
            if let pctRange = pctRaw.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression),
               let pct = Double(pctRaw[pctRange]) {
                fraction = min(max(pct / 100.0, 0), 1)
            }
            var parts: [String] = []
            if let f = fraction {
                parts.append(String(format: "%.1f%%", locale: Locale(identifier: "en_US_POSIX"), f * 100.0))
            }
            let speed = fields[3]
            if !speed.isEmpty && speed != "NA" && speed != "N/A" && speed != "Unknown B/s" {
                parts.append(speed)
            }
            let eta = fields[4]
            if !eta.isEmpty && eta != "NA" && eta != "N/A" && eta != "Unknown" {
                parts.append("ETA \(eta)")
            }
            let detail = parts.isEmpty ? "다운로드 중…" : parts.joined(separator: " · ")
            return YouTubeDownloadProgress(
                fraction: fraction,
                detail: detail,
                playlistIndex: idx,
                playlistCount: count,
                phase: "download"
            )
        }

        // Playlist progress header emitted by yt-dlp: "[download] Downloading item 3 of 12"
        if trimmed.hasPrefix("[download] Downloading item ") {
            let nums = trimmed.components(separatedBy: CharacterSet.decimalDigits.inverted)
                .compactMap { Int($0) }
            if nums.count >= 2 {
                return YouTubeDownloadProgress(
                    fraction: 0,
                    detail: "\(nums[0]) / \(nums[1])",
                    playlistIndex: nums[0],
                    playlistCount: nums[1],
                    phase: "download"
                )
            }
        }

        if trimmed.hasPrefix("[Merger]") || trimmed.hasPrefix("[ExtractAudio]") || trimmed.hasPrefix("[Fixup") {
            return YouTubeDownloadProgress(
                fraction: 0.99,
                detail: trimmed,
                playlistIndex: nil,
                playlistCount: nil,
                phase: "postprocess"
            )
        }

        guard trimmed.hasPrefix("[download]") else { return nil }
        guard let pctRange = trimmed.range(of: #"[0-9]+(?:\.[0-9]+)?%"#, options: .regularExpression) else {
            return nil
        }
        let pctStr = String(trimmed[pctRange]).dropLast()
        guard let pct = Double(pctStr) else { return nil }
        let clamped = min(max(pct / 100.0, 0), 1)
        let detail = trimmed.replacingOccurrences(of: "[download]", with: "")
            .trimmingCharacters(in: .whitespaces)
        return YouTubeDownloadProgress(fraction: clamped, detail: detail, phase: "download")
    }

    /// Extracts our structured markers (`MACSUITE_TITLE:` / `MACSUITE_FILE:`) from stdout lines.
    static func parseMarker(_ line: String) -> (kind: String, value: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("MACSUITE_TITLE:") {
            return ("title", String(trimmed.dropFirst("MACSUITE_TITLE:".count)))
        }
        if trimmed.hasPrefix("MACSUITE_FILE:") {
            return ("file", String(trimmed.dropFirst("MACSUITE_FILE:".count)))
        }
        return nil
    }

    /// Parses `SHA2-256SUMS` released by `yt-dlp/yt-dlp` and returns the lowercase 64-hex digest
    /// for `assetName` (e.g. `"yt-dlp_macos"`).
    static func expectedSHA256(forAsset assetName: String, inSumsText text: String) -> String? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            let file = String(parts[1]).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if file == assetName,
               hash.count == 64,
               hash.unicodeScalars.allSatisfy({
                   ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f")
               }) {
                return hash
            }
        }
        return nil
    }
}
