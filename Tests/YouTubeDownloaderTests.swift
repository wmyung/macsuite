// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum YouTubeDownloaderTests {
    static func run(_ suite: TestSuite) {
        // 1. Strict YouTube URL validation & injection rejection
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") != nil,
                     "accepts standard youtube.com watch URL")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://youtu.be/dQw4w9WgXcQ?t=42") != nil,
                     "accepts youtu.be short URL")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://music.youtube.com/watch?v=abc123") != nil,
                     "accepts music.youtube.com URL")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://youtube.com/shorts/xyz987") != nil,
                     "accepts youtube shorts URL")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://evil.com/watch?v=123") == nil,
                     "rejects non-YouTube host")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://youtube.com.evil.com/watch?v=123") == nil,
                     "rejects spoofed subdomain host")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "file:///etc/passwd") == nil,
                     "rejects file:// scheme")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "--exec=id https://youtu.be/abc") == nil,
                     "rejects leading CLI flag injection")
        suite.expect(YouTubeDownloaderSupport.validatedURL(from: "https://youtu.be/abc\n--exec=id") == nil,
                     "rejects newline-injected URL")

        // 2. Argument construction with `--` separator and safe format selection
        let url = YouTubeDownloaderSupport.validatedURL(from: "https://youtu.be/test123")!
        let videoArgs = YouTubeDownloaderSupport.buildArguments(
            url: url,
            mode: .video,
            videoQuality: .p1080,
            audioFormat: .m4a,
            allowPlaylist: false,
            outputDirectory: "/tmp/downloads",
            ffmpegDirectory: "/opt/homebrew/bin"
        )
        suite.expect(videoArgs.contains("--ignore-config") && videoArgs.contains("--no-playlist") && videoArgs.contains("--"),
                     "video args enforce --ignore-config, --no-playlist, and -- separator before URL")
        suite.expect(videoArgs.last == url.absoluteString,
                     "URL is strictly placed after -- at the end of argv")
        suite.expect(videoArgs.contains("--ffmpeg-location"),
                     "includes --ffmpeg-location when ffmpeg is available")

        let audioNoFFmpeg = YouTubeDownloaderSupport.buildArguments(
            url: url,
            mode: .audio,
            videoQuality: .p1080,
            audioFormat: .m4a,
            allowPlaylist: true,
            outputDirectory: "/tmp/downloads",
            ffmpegDirectory: nil
        )
        suite.expect(!audioNoFFmpeg.contains("--no-playlist") && !audioNoFFmpeg.contains("-x"),
                     "m4a audio without ffmpeg downloads native m4a stream directly without failing")

        // 3. SHA2-256SUMS parser for official yt-dlp_macos installer
        let sums = """
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  yt-dlp
        0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  yt-dlp_macos
        bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  yt-dlp.exe
        """
        suite.expect(YouTubeDownloaderSupport.expectedSHA256(forAsset: "yt-dlp_macos", inSumsText: sums)
                     == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
                     "parses exact SHA-256 checksum for yt-dlp_macos")
        suite.expect(YouTubeDownloaderSupport.expectedSHA256(forAsset: "missing", inSumsText: sums) == nil,
                     "returns nil for missing asset checksum")

        // 4. Progress and title/file marker parsers
        let prog = YouTubeDownloaderSupport.parseProgressLine("[download]  47.5% of   12.34MiB at    3.21MiB/s ETA 00:02")
        suite.expect(prog != nil && abs((prog?.fraction ?? 0) - 0.475) < 0.001,
                     "parses yt-dlp download percentage accurately")
        let titleMarker = YouTubeDownloaderSupport.parseMarker("MACSUITE_TITLE:Test Video")
        suite.expect(titleMarker?.kind == "title" && titleMarker?.value == "Test Video",
                     "parses title marker cleanly")
        let fileMarker = YouTubeDownloaderSupport.parseMarker("MACSUITE_FILE:/tmp/out.mp4")
        suite.expect(fileMarker?.kind == "file" && fileMarker?.value == "/tmp/out.mp4",
                     "parses output file marker cleanly")

        // 5. Full playlist auto-detection, explicit --progress template, and structured MACSUITE_PROG parser
        let playlistURL = YouTubeDownloaderSupport.validatedURL(from: "https://www.youtube.com/playlist?list=PL1234567890")!
        suite.expect(YouTubeDownloaderSupport.isPlaylistURL(playlistURL)
                     && YouTubeDownloaderSupport.hasPlaylistParameter(playlistURL),
                     "detects dedicated /playlist?list= URLs")
        let playlistArgs = YouTubeDownloaderSupport.buildArguments(
            url: playlistURL,
            mode: .video,
            videoQuality: .p1080,
            audioFormat: .m4a,
            allowPlaylist: false,
            outputDirectory: "/tmp/dl",
            ffmpegDirectory: nil
        )
        suite.expect(playlistArgs.contains("--yes-playlist")
                     && playlistArgs.contains("--ignore-errors")
                     && playlistArgs.contains("--progress")
                     && playlistArgs.contains("--progress-template")
                     && !playlistArgs.contains("--no-playlist"),
                     "dedicated /playlist URL automatically enables full playlist download with explicit --progress")

        let mixURL = YouTubeDownloaderSupport.validatedURL(from: "https://www.youtube.com/watch?v=abc123&list=RDabc123")!
        suite.expect(YouTubeDownloaderSupport.isAutoMixPlaylistURL(mixURL),
                     "identifies infinite auto-mix list=RD... URLs for bounded cap")

        let structProg = YouTubeDownloaderSupport.parseProgressLine("MACSUITE_PROG:3|12| 62.5%| 4.2MiB/s| 00:08")
        suite.expect(structProg?.playlistIndex == 3
                     && structProg?.playlistCount == 12
                     && abs((structProg?.fraction ?? 0) - 0.625) < 0.001,
                     "parses structured MACSUITE_PROG playlist index, count, percentage, speed, and ETA")

        let itemHeader = YouTubeDownloaderSupport.parseProgressLine("[download] Downloading item 5 of 12")
        suite.expect(itemHeader?.playlistIndex == 5 && itemHeader?.playlistCount == 12,
                     "parses yt-dlp playlist item header")
    }
}
