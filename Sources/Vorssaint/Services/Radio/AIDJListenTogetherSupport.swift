// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import Security

/// Transport mode for AI Playlist DJ Live Listen-Together rooms.
enum AIDJListenTogetherTransport: String, CaseIterable, Identifiable, Codable {
    case cloudflareQuickTunnel
    case localWiFi

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> AIDJListenTogetherTransport {
        raw.flatMap(Self.init(rawValue:)) ?? .cloudflareQuickTunnel
    }

    func label(korean: Bool) -> String {
        switch self {
        case .cloudflareQuickTunnel:
            return korean ? "Cloudflare 공개 URL (어디서나 접속)" : "Cloudflare Public URL (Anywhere)"
        case .localWiFi:
            return korean ? "같은 Wi-Fi (로컬 네트워크)" : "Same Wi-Fi (Local LAN)"
        }
    }
}

struct AIDJListenTogetherMediaTrackSummary: Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let durationSeconds: Int?
}

struct AIDJListenTogetherReaction: Codable, Equatable, Identifiable {
    let id: UInt64
    let emoji: String
    let sender: String
    let timestampMs: Int64
}

struct AIDJListenTogetherBroadcastState: Codable, Equatable {
    var mediaRevision: UInt64
    var mediaKind: String // "music", "dj", "idle"
    var isPlaying: Bool
    /// Current playback position relative to the active clip/track (`0...durationSeconds`).
    var positionSeconds: Double
    /// Byte-stream time offset inside the underlying audio file (non-zero for YouTube chapter tracks).
    var fileOffsetSeconds: Double
    var durationSeconds: Double
    /// Host wall-clock UTC timestamp (milliseconds) when `positionSeconds` was captured.
    var stateTimestampMs: Int64
    var playlistTitle: String
    var trackTitle: String
    var trackArtist: String
    var thumbnailURL: String
    var djSpeaker: String
    var djSubtitle: String
    var upNext: [AIDJListenTogetherMediaTrackSummary]
    var allowFriendRequests: Bool
    var roomTitle: String

    static func idle(roomTitle: String = "MacSuite AI Radio", allowFriendRequests: Bool = true) -> AIDJListenTogetherBroadcastState {
        AIDJListenTogetherBroadcastState(
            mediaRevision: 0,
            mediaKind: "idle",
            isPlaying: false,
            positionSeconds: 0,
            fileOffsetSeconds: 0,
            durationSeconds: 0,
            stateTimestampMs: Int64(Date().timeIntervalSince1970 * 1000.0),
            playlistTitle: "",
            trackTitle: "",
            trackArtist: "",
            thumbnailURL: "",
            djSpeaker: "",
            djSubtitle: "",
            upNext: [],
            allowFriendRequests: allowFriendRequests,
            roomTitle: roomTitle
        )
    }
}

struct AIDJListenTogetherStatePayload: Codable, Equatable {
    let serverNowMs: Int64
    let listenerCount: Int
    let state: AIDJListenTogetherBroadcastState
    let recentReactions: [AIDJListenTogetherReaction]
}

/// Pure, unit-testable HTTP routing, Range parsing, rate limiting, security validation,
/// and self-contained HTML5 synchronized web player for AI DJ Listen-Together rooms.
enum AIDJListenTogetherSupport {
    static let maxListeners = 20
    static let listenerTTLSeconds: TimeInterval = 18.0
    static let maxPOSTBodyBytes = 4 * 1024
    static let allowedReactionEmojis: Set<String> = ["♥", "🔥", "✨", "👏", "🌙", "🎵"]

    struct ByteRange: Equatable {
        let start: Int64
        let end: Int64
        var length: Int64 { max(0, end - start + 1) }
    }

    enum Route: Equatable {
        case playerPage
        case state(clientID: String?)
        case media(revision: UInt64)
        case react
        case request
        case unauthorized
        case notFound
    }

    static func generateRoomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count, !a.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    static func shareURLString(baseURL: URL, roomToken: String) -> String {
        let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "\(base)/r/\(roomToken)"
    }

    static func mimeType(forFileExtension rawExt: String) -> String {
        switch rawExt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "m4a", "mp4", "aac": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "webm": return "audio/webm"
        case "ogg", "opus": return "audio/ogg"
        case "flac": return "audio/flac"
        default: return "application/octet-stream"
        }
    }

    /// Strict RFC 7233 single byte-range parser (`bytes=start-end`, `bytes=start-`, `bytes=-suffix`).
    /// Returns `nil` for invalid, reversed, multi-range, or out-of-bounds ranges.
    static func parseByteRangeHeader(_ header: String?, totalSize: Int64) -> ByteRange? {
        guard totalSize > 0, let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        guard lower.hasPrefix("bytes=") else { return nil }
        let spec = String(lower.dropFirst("bytes=".count)).trimmingCharacters(in: .whitespaces)
        guard !spec.contains(",") else { return nil }
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let startStr = String(parts[0]).trimmingCharacters(in: .whitespaces)
        let endStr = String(parts[1]).trimmingCharacters(in: .whitespaces)

        if startStr.isEmpty {
            // Suffix byte range: `bytes=-N`
            guard let suffix = Int64(endStr), suffix > 0 else { return nil }
            let length = min(suffix, totalSize)
            return ByteRange(start: totalSize - length, end: totalSize - 1)
        }

        guard let start = Int64(startStr), start >= 0, start < totalSize else { return nil }
        if endStr.isEmpty {
            return ByteRange(start: start, end: totalSize - 1)
        }
        guard let rawEnd = Int64(endStr), rawEnd >= start else { return nil }
        let clampedEnd = min(rawEnd, totalSize - 1)
        return ByteRange(start: start, end: clampedEnd)
    }

    static func sanitizeClientID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4, trimmed.count <= 48 else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ s in
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") || (s >= "0" && s <= "9") || s == "-" || s == "_"
        }) else {
            return nil
        }
        return trimmed
    }

    static func parseRoute(method: String, target: String, expectedToken: String) -> Route {
        let upperMethod = method.uppercased()
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let pathOnly = String(parts[0])
        let query = parts.count > 1 ? String(parts[1]) : ""

        let segments = pathOnly.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard segments.count >= 2, segments[0] == "r" else {
            return .notFound
        }
        guard constantTimeEquals(segments[1], expectedToken) else {
            return .unauthorized
        }

        let sub = Array(segments.dropFirst(2))
        if sub.isEmpty {
            return (upperMethod == "GET" || upperMethod == "HEAD") ? .playerPage : .notFound
        }
        if sub.count == 1 && sub[0] == "state" && upperMethod == "GET" {
            var cid: String?
            for pair in query.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 && kv[0] == "cid" {
                    cid = sanitizeClientID(String(kv[1]).removingPercentEncoding ?? String(kv[1]))
                    break
                }
            }
            return .state(clientID: cid)
        }
        if sub.count == 2 && sub[0] == "media", (upperMethod == "GET" || upperMethod == "HEAD"),
           let rev = UInt64(sub[1]) {
            return .media(revision: rev)
        }
        if sub.count == 1 && sub[0] == "react" && upperMethod == "POST" {
            return .react
        }
        if sub.count == 1 && sub[0] == "request" && upperMethod == "POST" {
            return .request
        }
        return .notFound
    }

    static func sanitizedThumbnailURL(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              (host == "i.ytimg.com" || host == "img.youtube.com") else {
            return ""
        }
        return url.absoluteString
    }

    static func parseReactionBody(_ data: Data) -> (emoji: String, sender: String)? {
        guard !data.isEmpty, data.count <= maxPOSTBodyBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let emoji = (root["emoji"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              allowedReactionEmojis.contains(emoji) else {
            return nil
        }
        let rawSender = (root["sender"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeSender = String(rawSender.filter { !$0.isNewline }.prefix(24))
        return (emoji, safeSender)
    }

    static func parseFriendRequestBody(_ data: Data) -> (nickname: String, story: String, song: String)? {
        guard !data.isEmpty, data.count <= maxPOSTBodyBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let nick = String(((root["nickname"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isNewline }
            .prefix(28))
        let story = String(((root["story"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(260))
        let song = String(((root["song"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isNewline }
            .prefix(100))
        guard !story.isEmpty || !song.isEmpty else { return nil }
        let effectiveStory = story.isEmpty ? "신청곡 부탁드려요: \(song)" : story
        return (nick.isEmpty ? "친구" : nick, effectiveStory, song)
    }

    /// Sliding-window rate limiter per client key for `/react` and `/request`.
    struct SlidingRateLimiter {
        let maxEvents: Int
        let windowSeconds: TimeInterval
        private var hitsByKey: [String: [Date]] = [:]

        init(maxEvents: Int, windowSeconds: TimeInterval) {
            self.maxEvents = max(1, maxEvents)
            self.windowSeconds = max(1, windowSeconds)
        }

        mutating func allow(key: String, now: Date = Date()) -> Bool {
            let cutoff = now.addingTimeInterval(-windowSeconds)
            var list = (hitsByKey[key] ?? []).filter { $0 >= cutoff }
            if list.count >= maxEvents {
                hitsByKey[key] = list
                return false
            }
            list.append(now)
            hitsByKey[key] = list
            if hitsByKey.count > 128 {
                hitsByKey = hitsByKey.filter { _, dates in dates.contains(where: { $0 >= cutoff }) }
            }
            return true
        }
    }

    /// Generates a cryptographically random 128-bit base64 nonce for per-response strict CSP (`script-src 'nonce-...'`).
    static func generateCSPNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return Data(bytes).base64EncodedString()
        }
        return Data((UUID().uuidString.replacingOccurrences(of: "-", with: "")).utf8).base64EncodedString()
    }

    /// Self-contained responsive HTML5 synchronized web player (zero external CDN scripts, XSS-safe DOM updates).
    static func renderPlayerHTML(roomToken: String, korean: Bool, scriptNonce: String = "") -> String {
        let escapedToken = roomToken
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
        let safeNonce = String(scriptNonce.filter { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "/" || ch == "=" || ch == "-" || ch == "_")
        })
        let scriptOpenTag = safeNonce.isEmpty ? "<script>" : "<script nonce=\"\(safeNonce)\">"
        let langAttr = korean ? "ko" : "en"
        let titleText = korean ? "AI 라디오 함께 듣기" : "AI Radio Live Listen Together"
        let joinTitle = korean ? "실시간 방송에 참여하세요" : "Join the Live Radio Stream"
        let joinSub = korean
            ? "호스트와 똑같은 타이밍으로 음악과 AI DJ 목소리를 함께 들을 수 있어요."
            : "Listen to the exact same song and AI DJ commentary in real-time sync."
        let joinBtn = korean ? "같이 듣기 시작" : "Tap to Join Live"
        let liveBadge = korean ? "실시간 방송 중" : "ON AIR"
        let resyncBtn = korean ? "싱크 맞추기" : "Re-Sync"
        let upNextTitle = korean ? "다음 재생 예정" : "Up Next"
        let requestTitle = korean ? "DJ에게 사연 · 신청곡 보내기" : "Send Postcard / Song Request"
        let nickPh = korean ? "닉네임 (예: 민수)" : "Your nickname"
        let songPh = korean ? "신청곡 (선택 · 예: Coldplay - Yellow)" : "Requested song (optional)"
        let storyPh = korean ? "DJ가 읽어줬으면 하는 짧은 인사나 사연을 적어주세요" : "Write a short note or shoutout for the DJ…"
        let sendBtn = korean ? "DJ에게 보내기" : "Send to DJ"
        let waitingTrack = korean ? "방송 준비 중…" : "Waiting for host playback…"

        return """
        <!doctype html>
        <html lang="\(langAttr)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <title>\(titleText)</title>
        <style>
        :root{color-scheme:dark;--bg:#0b0e17;--card:rgba(255,255,255,.06);--border:rgba(255,255,255,.12);--accent:#63a4ff;--accent2:#b388ff;--text:#f5f7ff;--muted:rgba(235,240,255,.65)}
        *{box-sizing:border-box}
        body{margin:0;min-height:100vh;font-family:-apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo","Pretendard","Segoe UI",Roboto,sans-serif;background:radial-gradient(circle at 18% 12%,rgba(99,164,255,.22),transparent 42%),radial-gradient(circle at 85% 82%,rgba(179,136,255,.2),transparent 46%),var(--bg);color:var(--text);display:flex;justify-content:center;padding:18px 14px 40px}
        .wrap{width:100%;max-width:460px;display:flex;flex-direction:column;gap:14px;position:relative}
        .card{background:var(--card);border:1px solid var(--border);border-radius:20px;padding:18px;backdrop-filter:blur(22px);-webkit-backdrop-filter:blur(22px);box-shadow:0 18px 44px rgba(0,0,0,.38)}
        .top{display:flex;align-items:center;justify-content:space-between;gap:10px}
        .pill{display:inline-flex;align-items:center;gap:6px;padding:5px 10px;border-radius:999px;font-size:12px;font-weight:700;background:rgba(255,75,92,.18);color:#ff7b89;border:1px solid rgba(255,95,112,.35)}
        .dot{width:8px;height:8px;border-radius:50%;background:#ff4b5c;box-shadow:0 0 10px #ff4b5c;animation:pulse 1.6s infinite}
        @keyframes pulse{0%,100%{opacity:1;transform:scale(1)}50%{opacity:.45;transform:scale(.82)}}
        .listeners{font-size:12px;color:var(--muted);font-weight:600}
        .hero{display:flex;flex-direction:column;align-items:center;text-align:center;gap:14px;margin-top:14px}
        .artWrap{width:210px;height:210px;border-radius:22px;overflow:hidden;background:linear-gradient(135deg,#1d2747,#312352);border:1px solid rgba(255,255,255,.15);display:flex;align-items:center;justify-content:center;position:relative;box-shadow:0 16px 36px rgba(0,0,0,.45)}
        .artWrap img{width:100%;height:100%;object-fit:cover;display:none}
        .artFallback{font-size:56px;opacity:.85}
        .trackTitle{font-size:20px;font-weight:800;line-height:1.25;margin:0;word-break:keep-all}
        .trackArtist{font-size:14px;color:var(--muted);margin:4px 0 0}
        .playlistTag{font-size:11px;color:var(--accent);font-weight:600;margin-top:2px}
        .djBox{width:100%;display:none;text-align:left;background:linear-gradient(135deg,rgba(99,164,255,.16),rgba(179,136,255,.16));border:1px solid rgba(130,175,255,.35);border-radius:14px;padding:12px 14px}
        .djBox.show{display:block}
        .djName{font-size:12px;font-weight:800;color:#9fc5ff;margin-bottom:4px}
        .djText{font-size:14px;line-height:1.5;color:#fff}
        .barWrap{width:100%;margin-top:6px}
        .bar{width:100%;height:6px;border-radius:999px;background:rgba(255,255,255,.12);overflow:hidden}
        .barFill{height:100%;width:0%;background:linear-gradient(90deg,var(--accent),var(--accent2));border-radius:999px;transition:width .35s linear}
        .times{display:flex;justify-content:space-between;font-size:11px;color:var(--muted);margin-top:6px;font-variant-numeric:tabular-nums}
        .controls{display:flex;align-items:center;justify-content:space-between;gap:10px;width:100%;margin-top:8px}
        .volWrap{display:flex;align-items:center;gap:8px;flex:1}
        input[type=range]{flex:1;accent-color:var(--accent)}
        button{font:inherit;cursor:pointer;border:none;border-radius:12px;padding:9px 14px;font-weight:700;color:#fff;background:rgba(255,255,255,.12);transition:transform .12s,background .15s}
        button:active{transform:scale(.96)}
        .btnPrimary{background:linear-gradient(135deg,#3b82f6,#7c3aed);padding:13px 22px;font-size:16px;border-radius:14px;box-shadow:0 10px 24px rgba(80,115,255,.35)}
        .syncStatus{font-size:11px;color:var(--muted);text-align:center;margin-top:4px}
        .reactRow{display:flex;justify-content:space-between;gap:6px}
        .reactBtn{flex:1;padding:10px 0;font-size:18px;background:rgba(255,255,255,.07);border:1px solid var(--border);border-radius:12px}
        .reactBtn:hover{background:rgba(255,255,255,.14)}
        .floatLayer{position:fixed;inset:0;pointer-events:none;overflow:hidden;z-index:20}
        .floater{position:absolute;bottom:90px;font-size:28px;animation:rise 2.4s ease-out forwards;filter:drop-shadow(0 4px 10px rgba(0,0,0,.5))}
        @keyframes rise{0%{opacity:0;transform:translateY(0) scale(.7)}15%{opacity:1;transform:translateY(-30px) scale(1.1)}100%{opacity:0;transform:translateY(-260px) scale(.95)}}
        .sectionTitle{font-size:13px;font-weight:700;color:var(--muted);margin:0 0 10px}
        .upList{display:flex;flex-direction:column;gap:8px}
        .upItem{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:8px 10px;border-radius:10px;background:rgba(255,255,255,.04);font-size:13px}
        .upSub{font-size:11px;color:var(--muted)}
        .field{width:100%;background:rgba(0,0,0,.28);border:1px solid var(--border);color:#fff;border-radius:11px;padding:10px 12px;font:inherit;font-size:13px;margin-bottom:8px}
        textarea.field{resize:vertical;min-height:68px}
        .reqStatus{font-size:12px;color:#86efac;margin-top:6px;min-height:16px}
        .overlay{position:fixed;inset:0;background:rgba(8,11,20,.88);backdrop-filter:blur(18px);-webkit-backdrop-filter:blur(18px);display:flex;align-items:center;justify-content:center;padding:24px;z-index:30}
        .overlay.hidden{display:none}
        .joinCard{max-width:360px;width:100%;text-align:center;background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.16);border-radius:24px;padding:28px 22px}
        .joinCard h1{font-size:21px;margin:10px 0 8px}
        .joinCard p{font-size:14px;color:var(--muted);line-height:1.5;margin:0 0 22px}
        </style>
        </head>
        <body>
        <div class="floatLayer" id="floatLayer"></div>
        <div class="overlay" id="joinOverlay">
          <div class="joinCard">
            <div style="font-size:42px">📻</div>
            <h1>\(joinTitle)</h1>
            <p>\(joinSub)</p>
            <button class="btnPrimary" id="joinBtn">\(joinBtn)</button>
          </div>
        </div>
        <div class="wrap">
          <div class="card">
            <div class="top">
              <span class="pill"><span class="dot"></span><span id="liveBadge">\(liveBadge)</span></span>
              <span class="listeners" id="listenerCount">—</span>
            </div>
            <div class="hero">
              <div class="artWrap">
                <img id="artImg" alt="">
                <span class="artFallback" id="artFallback">🎵</span>
              </div>
              <div>
                <h2 class="trackTitle" id="trackTitle">\(waitingTrack)</h2>
                <div class="trackArtist" id="trackArtist"></div>
                <div class="playlistTag" id="playlistTag"></div>
              </div>
              <div class="djBox" id="djBox">
                <div class="djName" id="djName"></div>
                <div class="djText" id="djText"></div>
              </div>
              <div class="barWrap">
                <div class="bar"><div class="barFill" id="barFill"></div></div>
                <div class="times"><span id="curTime">0:00</span><span id="durTime">0:00</span></div>
              </div>
              <div class="controls">
                <div class="volWrap">
                  <button id="muteBtn" aria-label="Mute">🔊</button>
                  <input id="volSlider" type="range" min="0" max="1" step="0.02" value="0.9">
                </div>
                <button id="resyncBtn">\(resyncBtn)</button>
              </div>
              <div class="syncStatus" id="syncStatus"></div>
            </div>
          </div>

          <div class="card">
            <div class="reactRow" id="reactRow">
              <button class="reactBtn" data-e="♥">♥</button>
              <button class="reactBtn" data-e="🔥">🔥</button>
              <button class="reactBtn" data-e="✨">✨</button>
              <button class="reactBtn" data-e="👏">👏</button>
              <button class="reactBtn" data-e="🌙">🌙</button>
              <button class="reactBtn" data-e="🎵">🎵</button>
            </div>
          </div>

          <div class="card" id="upNextCard" style="display:none">
            <div class="sectionTitle">\(upNextTitle)</div>
            <div class="upList" id="upList"></div>
          </div>

          <div class="card" id="requestCard" style="display:none">
            <div class="sectionTitle">\(requestTitle)</div>
            <input class="field" id="reqNick" maxlength="28" placeholder="\(nickPh)">
            <input class="field" id="reqSong" maxlength="100" placeholder="\(songPh)">
            <textarea class="field" id="reqStory" maxlength="260" placeholder="\(storyPh)"></textarea>
            <button class="btnPrimary" style="width:100%;padding:11px;font-size:14px" id="reqSendBtn">\(sendBtn)</button>
            <div class="reqStatus" id="reqStatus"></div>
          </div>
        </div>

        <audio id="player" playsinline preload="auto"></audio>

        \(scriptOpenTag)
        (function(){
          const TOKEN = "\(escapedToken)";
          const IS_KO = \(korean ? "true" : "false");
          const BASE = "/r/" + TOKEN;
          const CID = (crypto && crypto.randomUUID ? crypto.randomUUID().replace(/-/g,"").slice(0,16) : ("c" + Math.random().toString(36).slice(2,14)));
          const audio = document.getElementById("player");
          const joinOverlay = document.getElementById("joinOverlay");
          const joinBtn = document.getElementById("joinBtn");
          const liveBadge = document.getElementById("liveBadge");
          const listenerCount = document.getElementById("listenerCount");
          const artImg = document.getElementById("artImg");
          const artFallback = document.getElementById("artFallback");
          const trackTitle = document.getElementById("trackTitle");
          const trackArtist = document.getElementById("trackArtist");
          const playlistTag = document.getElementById("playlistTag");
          const djBox = document.getElementById("djBox");
          const djName = document.getElementById("djName");
          const djText = document.getElementById("djText");
          const barFill = document.getElementById("barFill");
          const curTime = document.getElementById("curTime");
          const durTime = document.getElementById("durTime");
          const syncStatus = document.getElementById("syncStatus");
          const volSlider = document.getElementById("volSlider");
          const muteBtn = document.getElementById("muteBtn");
          const resyncBtn = document.getElementById("resyncBtn");
          const upNextCard = document.getElementById("upNextCard");
          const upList = document.getElementById("upList");
          const requestCard = document.getElementById("requestCard");
          const reqNick = document.getElementById("reqNick");
          const reqSong = document.getElementById("reqSong");
          const reqStory = document.getElementById("reqStory");
          const reqSendBtn = document.getElementById("reqSendBtn");
          const reqStatus = document.getElementById("reqStatus");
          const floatLayer = document.getElementById("floatLayer");

          let joined = false;
          let loadedRev = 0;
          let endedRev = 0;
          let endedPollPending = false;
          let latestState = null;
          let clockOffsetMs = 0;
          let hasClockOffset = false;
          let lastReactionId = 0;
          let pendingSeek = null;

          function fmt(sec){
            if (!isFinite(sec) || sec < 0) sec = 0;
            const s = Math.floor(sec);
            return Math.floor(s/60) + ":" + String(s%60).padStart(2,"0");
          }
          function spawnEmoji(em){
            const el = document.createElement("div");
            el.className = "floater";
            el.textContent = em;
            el.style.left = (16 + Math.random()*68) + "%";
            floatLayer.appendChild(el);
            setTimeout(()=>el.remove(), 2500);
          }
          function serverNowMs(){
            return Date.now() + clockOffsetMs;
          }
          function computeTargetPos(st){
            if (!st) return {rel:0, abs:0};
            const elapsed = st.isPlaying ? Math.max(0, (serverNowMs() - st.stateTimestampMs)/1000) : 0;
            const rawRel = Math.max(0, (st.positionSeconds || 0) + elapsed);
            const dur = Math.max(0, st.durationSeconds || 0);
            const rel = dur > 0 ? Math.min(rawRel, Math.max(0, dur - 0.12)) : rawRel;
            const abs = Math.max(0, (st.fileOffsetSeconds || 0) + rel);
            return {rel, abs};
          }
          function applyAudioSync(forceSnap){
            if (!joined || !latestState) return;
            const st = latestState;
            if (!st.mediaRevision || st.mediaKind === "idle") {
              if (!audio.paused) audio.pause();
              return;
            }
            const target = computeTargetPos(st);
            if (loadedRev !== st.mediaRevision) {
              loadedRev = st.mediaRevision;
              endedRev = 0;
              endedPollPending = false;
              pendingSeek = target.abs;
              audio.src = BASE + "/media/" + st.mediaRevision;
              audio.load();
              if (st.isPlaying) {
                audio.play().catch(()=>{});
              }
              return;
            }
            if (st.isPlaying) {
              // Never replay an ended DJ clip, finished track, or completed YouTube chapter
              // (including chapter 1 starting at offset 0 inside a longer multi-chapter file)
              // for the same revision unless the host explicitly sought backwards.
              const dur = Math.max(0, st.durationSeconds || 0);
              const isSubClip = st.mediaKind === "music" && dur > 0 && (st.fileOffsetSeconds > 0 || (isFinite(audio.duration) && audio.duration > dur + 2.0));
              const chapterEnd = isSubClip ? ((st.fileOffsetSeconds || 0) + dur) : 0;
              const atChapterBoundary = chapterEnd > 0 && audio.currentTime >= chapterEnd - 0.15;
              const hostAtTail = (st.mediaKind === "dj") || (dur > 0 && target.rel >= Math.max(0, dur - 1.2));
              if ((audio.ended || endedRev === st.mediaRevision || atChapterBoundary) && hostAtTail) {
                if (!audio.paused) audio.pause();
                syncStatus.textContent = IS_KO ? "다음 구간 동기화 대기 중…" : "Waiting for next segment…";
                return;
              }
              if (endedRev === st.mediaRevision && !hostAtTail) {
                endedRev = 0;
              }
              if (audio.paused && !audio.ended && audio.readyState >= 2) {
                audio.play().catch(()=>{});
              }
              if (audio.readyState >= 2) {
                const drift = Math.abs(audio.currentTime - target.abs);
                const tol = (st.mediaKind === "dj") ? 0.75 : 1.25;
                if (forceSnap || drift > tol) {
                  try { audio.currentTime = target.abs; } catch(_){}
                }
                syncStatus.textContent = (IS_KO ? "실시간 동기화 · 오차 " : "Live Sync · drift ") + drift.toFixed(2) + "s";
              }
            } else {
              if (!audio.paused) audio.pause();
              if (audio.readyState >= 2 && Math.abs(audio.currentTime - target.abs) > 0.5) {
                try { audio.currentTime = target.abs; } catch(_){}
              }
              syncStatus.textContent = IS_KO ? "호스트가 일시정지함" : "Paused by host";
            }
          }
          audio.addEventListener("loadedmetadata", ()=>{
            if (pendingSeek !== null) {
              const target = computeTargetPos(latestState);
              try { audio.currentTime = target.abs; } catch(_){}
              pendingSeek = null;
            }
            if (joined && latestState && latestState.isPlaying && !audio.ended) {
              audio.play().catch(()=>{});
            }
          });
          audio.addEventListener("ended", ()=>{
            endedRev = loadedRev;
            if (!endedPollPending) {
              endedPollPending = true;
              setTimeout(()=>{
                endedPollPending = false;
                pollState();
              }, 260);
            }
          });

          function renderUI(payload){
            const st = payload.state;
            latestState = st;
            listenerCount.textContent = IS_KO
              ? ("현재 " + payload.listenerCount + "명 함께 듣는 중")
              : (payload.listenerCount + " listening live");

            if (st.mediaKind === "dj") {
              liveBadge.textContent = IS_KO ? "DJ 멘트 방송 중" : "DJ ON AIR";
              djBox.classList.add("show");
              djName.textContent = "🎙️ " + (st.djSpeaker || "AI DJ");
              djText.textContent = st.djSubtitle || "";
            } else if (st.mediaKind === "music") {
              liveBadge.textContent = st.isPlaying ? (IS_KO ? "실시간 방송 중" : "ON AIR") : (IS_KO ? "일시정지" : "PAUSED");
              djBox.classList.remove("show");
            } else {
              liveBadge.textContent = IS_KO ? "대기 중" : "STANDBY";
              djBox.classList.remove("show");
            }

            trackTitle.textContent = st.trackTitle || (st.mediaKind === "dj" ? (st.djSpeaker || "AI DJ") : "\(waitingTrack)");
            trackArtist.textContent = st.trackArtist || "";
            playlistTag.textContent = st.playlistTitle ? ("♫ " + st.playlistTitle) : "";

            if (st.thumbnailURL && artImg.src !== st.thumbnailURL) {
              artImg.src = st.thumbnailURL;
              artImg.style.display = "block";
              artFallback.style.display = "none";
            } else if (!st.thumbnailURL) {
              artImg.style.display = "none";
              artFallback.style.display = "block";
              artFallback.textContent = st.mediaKind === "dj" ? "🎙️" : "🎵";
            }

            if (Array.isArray(st.upNext) && st.upNext.length > 0) {
              upNextCard.style.display = "block";
              upList.textContent = "";
              st.upNext.forEach((t, i)=>{
                const row = document.createElement("div");
                row.className = "upItem";
                const left = document.createElement("div");
                const tt = document.createElement("div");
                tt.textContent = (i+1) + ". " + (t.title || "");
                const ta = document.createElement("div");
                ta.className = "upSub";
                ta.textContent = t.artist || "";
                left.appendChild(tt);
                left.appendChild(ta);
                row.appendChild(left);
                upList.appendChild(row);
              });
            } else {
              upNextCard.style.display = "none";
            }

            requestCard.style.display = st.allowFriendRequests ? "block" : "none";

            if (Array.isArray(payload.recentReactions)) {
              payload.recentReactions.forEach(r=>{
                if (r.id > lastReactionId) {
                  lastReactionId = r.id;
                  spawnEmoji(r.emoji);
                }
              });
            }
          }

          async function pollState(){
            const t0 = Date.now();
            try {
              const res = await fetch(BASE + "/state?cid=" + encodeURIComponent(CID), {cache:"no-store"});
              if (res.status === 401 || res.status === 404) {
                syncStatus.textContent = IS_KO ? "호스트가 라이브 방송을 종료했습니다." : "Host ended this live session.";
                if (!audio.paused) audio.pause();
                return;
              }
              if (!res.ok) return;
              const data = await res.json();
              const t1 = Date.now();
              const rtt = Math.max(0, t1 - t0);
              const sampleOffset = (data.serverNowMs + rtt/2) - t1;
              clockOffsetMs = hasClockOffset ? (clockOffsetMs * 0.7 + sampleOffset * 0.3) : sampleOffset;
              hasClockOffset = true;
              renderUI(data);
              applyAudioSync(false);
            } catch(_){}
          }

          function checkChapterBoundary(){
            if (!joined || !latestState || latestState.mediaKind !== "music" || audio.paused) return;
            const dur = Math.max(0, latestState.durationSeconds || 0);
            if (dur <= 0) return;
            const isSubClip = latestState.fileOffsetSeconds > 0 || (isFinite(audio.duration) && audio.duration > dur + 2.0);
            if (!isSubClip) return;
            const chapterEnd = (latestState.fileOffsetSeconds || 0) + dur;
            if (audio.currentTime >= chapterEnd - 0.15) {
              endedRev = loadedRev;
              audio.pause();
              if (!endedPollPending) {
                endedPollPending = true;
                setTimeout(()=>{
                  endedPollPending = false;
                  pollState();
                }, 220);
              }
            }
          }
          audio.addEventListener("timeupdate", checkChapterBoundary);
          setInterval(()=>{
            if (!latestState) return;
            const target = computeTargetPos(latestState);
            const dur = Math.max(0, latestState.durationSeconds || 0);
            curTime.textContent = fmt(target.rel);
            durTime.textContent = fmt(dur);
            barFill.style.width = dur > 0 ? (Math.min(100, (target.rel / dur) * 100) + "%") : "0%";
            checkChapterBoundary();
          }, 250);

          joinBtn.addEventListener("click", async ()=>{
            joined = true;
            audio.volume = parseFloat(volSlider.value || "0.9");
            joinOverlay.classList.add("hidden");
            await pollState();
            applyAudioSync(true);
          });
          resyncBtn.addEventListener("click", async ()=>{
            await pollState();
            applyAudioSync(true);
          });
          volSlider.addEventListener("input", ()=>{
            audio.volume = parseFloat(volSlider.value);
            audio.muted = (audio.volume === 0);
            muteBtn.textContent = audio.muted ? "🔇" : "🔊";
          });
          muteBtn.addEventListener("click", ()=>{
            audio.muted = !audio.muted;
            muteBtn.textContent = audio.muted ? "🔇" : "🔊";
          });

          document.getElementById("reactRow").addEventListener("click", async (ev)=>{
            const btn = ev.target.closest("button[data-e]");
            if (!btn) return;
            const em = btn.getAttribute("data-e");
            try {
              await fetch(BASE + "/react", {
                method:"POST",
                headers:{"Content-Type":"application/json"},
                body:JSON.stringify({emoji:em, sender:(reqNick.value||"").trim()})
              });
            } catch(_){}
          });

          reqSendBtn.addEventListener("click", async ()=>{
            const story = (reqStory.value || "").trim();
            const song = (reqSong.value || "").trim();
            if (!story && !song) return;
            reqSendBtn.disabled = true;
            reqStatus.textContent = IS_KO ? "전송 중…" : "Sending…";
            try {
              const res = await fetch(BASE + "/request", {
                method:"POST",
                headers:{"Content-Type":"application/json"},
                body:JSON.stringify({nickname:(reqNick.value||"").trim(), story, song})
              });
              const payload = await res.json().catch(()=>({}));
              if (res.ok && payload.ok !== false) {
                reqStory.value = "";
                reqSong.value = "";
                reqStatus.textContent = IS_KO ? "DJ 사연함에 전달됐어요! 곧 방송에서 소개됩니다." : "Sent to the DJ postcard queue!";
              } else if (payload && typeof payload.message === "string" && payload.message.length > 0) {
                reqStatus.textContent = payload.message;
              } else {
                reqStatus.textContent = IS_KO ? "잠시 후 다시 시도해 주세요." : "Please try again shortly.";
              }
            } catch(_) {
              reqStatus.textContent = IS_KO ? "전송에 실패했습니다." : "Failed to send.";
            } finally {
              reqSendBtn.disabled = false;
            }
          });

          pollState();
          setInterval(pollState, 1400);
        })();
        </script>
        </body>
        </html>
        """
    }
}
