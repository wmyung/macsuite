// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Darwin
import Foundation

/// Active macOS display metadata exposed to the browser Remote Desktop HUD for live switching.
struct TailscaleRemoteDisplayDescriptor: Identifiable, Equatable, Codable {
    let displayID: UInt32
    let name: String
    let width: Int
    let height: Int
    let isMain: Bool
    let isBuiltIn: Bool
    let isVirtual: Bool

    var id: UInt32 { displayID }

    func toJSONDictionary() -> [String: Any] {
        [
            "id": displayID,
            "name": name,
            "width": width,
            "height": height,
            "isMain": isMain,
            "isBuiltIn": isBuiltIn,
            "isVirtual": isVirtual,
        ]
    }
}

/// Binary packet codec for hardware VideoToolbox H.264 frames streamed to WebCodecs (`VideoDecoder`).
/// Header (19 bytes, big-endian):
/// `[0..3] "MSFV" | [4..7] seq | [8..9] width | [10..11] height | [12..15] tsMs | [16] flags | [17..18] avcCLen`
/// followed by optional `avcC` decoder config bytes and AVCC length-prefixed H.264 NAL payload.
enum TailscaleRemoteH264Codec {
    static let headerSize = 19
    static let magic: [UInt8] = [0x4D, 0x53, 0x46, 0x56] // "MSFV"
    static let flagKeyframe: UInt8 = 0x01
    static let flagHasAVCC: UInt8 = 0x02

    struct Header: Equatable {
        let sequence: UInt32
        let width: UInt16
        let height: UInt16
        let timestampMs: UInt32
        let isKeyframe: Bool
        let hasAVCC: Bool
        let avcCLength: UInt16
    }

    /// Builds an ISO/IEC 14496-15 `AVCDecoderConfigurationRecord` (`avcC`) box from raw SPS + PPS NAL units
    /// so browser WebCodecs `VideoDecoder.configure({ codec, description })` initializes without JS NAL parsing.
    static func buildAVCCDescription(sps: Data, pps: Data) -> Data? {
        guard sps.count >= 4, sps.count <= 65_535, !pps.isEmpty, pps.count <= 65_535 else {
            return nil
        }
        let spsBytes = [UInt8](sps)
        var out = Data(capacity: 11 + sps.count + pps.count)
        out.append(0x01) // configurationVersion = 1
        out.append(spsBytes[1]) // AVCProfileIndication
        out.append(spsBytes[2]) // profile_compatibility
        out.append(spsBytes[3]) // AVCLevelIndication
        out.append(0xFF) // lengthSizeMinusOne = 3 (4-byte AVCC NAL lengths)
        out.append(0xE1) // numOfSequenceParameterSets = 1
        out.append(UInt8((sps.count >> 8) & 0xFF))
        out.append(UInt8(sps.count & 0xFF))
        out.append(sps)
        out.append(0x01) // numOfPictureParameterSets = 1
        out.append(UInt8((pps.count >> 8) & 0xFF))
        out.append(UInt8(pps.count & 0xFF))
        out.append(pps)
        return out
    }

    /// Formats the RFC 6381 WebCodecs codec string (e.g. `avc1.640033`) directly from an H.264 SPS NAL unit.
    static func webCodecsCodecString(fromSPS sps: Data) -> String {
        guard sps.count >= 4 else { return "avc1.64002a" }
        let b = [UInt8](sps.prefix(4))
        return String(format: "avc1.%02x%02x%02x", b[1], b[2], b[3])
    }

    static func encodeFrame(
        sequence: UInt32,
        width: UInt16,
        height: UInt16,
        timestampMs: UInt32,
        isKeyframe: Bool,
        avcC: Data?,
        payload: Data
    ) -> Data {
        let avcData = (avcC != nil && (avcC?.count ?? 0) <= Int(UInt16.max)) ? avcC! : Data()
        var flags: UInt8 = 0
        if isKeyframe { flags |= flagKeyframe }
        if !avcData.isEmpty { flags |= flagHasAVCC }
        let avcLen = UInt16(avcData.count)

        var out = Data(capacity: headerSize + avcData.count + payload.count)
        out.append(contentsOf: magic)
        var seqBE = sequence.bigEndian
        var wBE = width.bigEndian
        var hBE = height.bigEndian
        var tsBE = timestampMs.bigEndian
        var avcLenBE = avcLen.bigEndian
        withUnsafeBytes(of: &seqBE) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &wBE) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &hBE) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &tsBE) { out.append(contentsOf: $0) }
        out.append(flags)
        withUnsafeBytes(of: &avcLenBE) { out.append(contentsOf: $0) }
        if !avcData.isEmpty {
            out.append(avcData)
        }
        out.append(payload)
        return out
    }

    static func decodeHeader(_ data: Data) -> Header? {
        guard data.count >= headerSize else { return nil }
        let b = [UInt8](data.prefix(headerSize))
        guard b[0] == magic[0], b[1] == magic[1], b[2] == magic[2], b[3] == magic[3] else {
            return nil
        }
        let seq = (UInt32(b[4]) << 24) | (UInt32(b[5]) << 16) | (UInt32(b[6]) << 8) | UInt32(b[7])
        let w = (UInt16(b[8]) << 8) | UInt16(b[9])
        let h = (UInt16(b[10]) << 8) | UInt16(b[11])
        let ts = (UInt32(b[12]) << 24) | (UInt32(b[13]) << 16) | (UInt32(b[14]) << 8) | UInt32(b[15])
        let flags = b[16]
        let avcLen = (UInt16(b[17]) << 8) | UInt16(b[18])
        guard data.count >= headerSize + Int(avcLen) else { return nil }
        return Header(
            sequence: seq,
            width: w,
            height: h,
            timestampMs: ts,
            isKeyframe: (flags & flagKeyframe) != 0,
            hasAVCC: (flags & flagHasAVCC) != 0,
            avcCLength: avcLen
        )
    }
}

/// Binary packet codec for low-latency system audio streamed over WebSocket to WebAudio.
/// Header (12 bytes, big-endian):
/// `[0..3] "MSFA" | [4..5] sampleRate | [6] channels | [7] reserved | [8..11] tsMs`
/// followed by interleaved little-endian signed 16-bit PCM frames.
enum TailscaleRemoteAudioCodec {
    static let headerSize = 12
    static let magic: [UInt8] = [0x4D, 0x53, 0x46, 0x41] // "MSFA"

    struct Header: Equatable {
        let sampleRate: UInt16
        let channels: UInt8
        let timestampMs: UInt32
    }

    static func encodeAudioFrame(
        sampleRate: UInt16,
        channels: UInt8,
        timestampMs: UInt32,
        pcmInt16: Data
    ) -> Data {
        var out = Data(capacity: headerSize + pcmInt16.count)
        out.append(contentsOf: magic)
        var srBE = sampleRate.bigEndian
        var tsBE = timestampMs.bigEndian
        withUnsafeBytes(of: &srBE) { out.append(contentsOf: $0) }
        out.append(channels)
        out.append(0)
        withUnsafeBytes(of: &tsBE) { out.append(contentsOf: $0) }
        out.append(pcmInt16)
        return out
    }

    static func decodeHeader(_ data: Data) -> Header? {
        guard data.count >= headerSize else { return nil }
        let b = [UInt8](data.prefix(headerSize))
        guard b[0] == magic[0], b[1] == magic[1], b[2] == magic[2], b[3] == magic[3] else {
            return nil
        }
        let sr = (UInt16(b[4]) << 8) | UInt16(b[5])
        let ch = b[6]
        let ts = (UInt32(b[8]) << 24) | (UInt32(b[9]) << 16) | (UInt32(b[10]) << 8) | UInt32(b[11])
        guard sr >= 8000, (ch == 1 || ch == 2) else { return nil }
        return Header(sampleRate: sr, channels: ch, timestampMs: ts)
    }
}

/// Pure browser `KeyboardEvent.code` -> macOS `CGKeyCode` translation, Unicode/Hangul IME text
/// sanitization, and concealed password pasteboard filtering for Remote Desktop sessions.
enum TailscaleRemoteKeyboardSupport {
    private static let browserCodeToMacKeyCode: [String: CGKeyCode] = [
        // Letters (ANSI)
        "KeyA": 0, "KeyS": 1, "KeyD": 2, "KeyF": 3, "KeyH": 4, "KeyG": 5, "KeyZ": 6, "KeyX": 7,
        "KeyC": 8, "KeyV": 9, "KeyB": 11, "KeyQ": 12, "KeyW": 13, "KeyE": 14, "KeyR": 15,
        "KeyY": 16, "KeyT": 17, "KeyO": 31, "KeyU": 32, "KeyI": 34, "KeyP": 35, "KeyL": 37,
        "KeyJ": 38, "KeyK": 40, "KeyN": 45, "KeyM": 46,
        // Digits
        "Digit1": 18, "Digit2": 19, "Digit3": 20, "Digit4": 21, "Digit6": 22, "Digit5": 23,
        "Digit9": 25, "Digit7": 26, "Digit8": 28, "Digit0": 29,
        // Punctuation & symbols
        "Equal": 24, "Minus": 27, "BracketRight": 30, "BracketLeft": 33, "Quote": 39,
        "Semicolon": 41, "Backslash": 42, "Comma": 43, "Slash": 44, "Period": 47, "Backquote": 50,
        // Control / navigation
        "Enter": 36, "Tab": 48, "Space": 49, "Backspace": 51, "Escape": 53,
        "Delete": 117, "Home": 115, "End": 119, "PageUp": 116, "PageDown": 121,
        "ArrowLeft": 123, "ArrowRight": 124, "ArrowDown": 125, "ArrowUp": 126,
        // Modifiers
        "MetaLeft": 55, "MetaRight": 54,
        "ShiftLeft": 56, "ShiftRight": 60,
        "CapsLock": 57,
        "AltLeft": 58, "AltRight": 61,
        "ControlLeft": 59, "ControlRight": 62,
        // Korean / Japanese IME keys
        "Lang1": 104, "Lang2": 102, "KanaMode": 104,
        // Function keys
        "F1": 122, "F2": 120, "F3": 99, "F4": 118, "F5": 96, "F6": 97,
        "F7": 98, "F8": 100, "F9": 101, "F10": 109, "F11": 103, "F12": 111,
        // Numpad
        "Numpad0": 82, "Numpad1": 83, "Numpad2": 84, "Numpad3": 85, "Numpad4": 86,
        "Numpad5": 87, "Numpad6": 88, "Numpad7": 89, "Numpad8": 91, "Numpad9": 92,
        "NumpadDecimal": 65, "NumpadMultiply": 67, "NumpadAdd": 69, "NumpadDivide": 75,
        "NumpadEnter": 76, "NumpadSubtract": 78, "NumpadEqual": 81,
    ]

    static func macOSKeyCode(forBrowserCode code: String) -> CGKeyCode? {
        browserCodeToMacKeyCode[code]
    }

    static func isModifierKeyCode(_ keyCode: CGKeyCode) -> Bool {
        switch keyCode {
        case 54, 55, 56, 57, 58, 59, 60, 61, 62:
            return true
        default:
            return false
        }
    }

    static func eventFlags(meta: Bool, ctrl: Bool, alt: Bool, shift: Bool) -> CGEventFlags {
        var flags: CGEventFlags = []
        if meta { flags.insert(.maskCommand) }
        if ctrl { flags.insert(.maskControl) }
        if alt { flags.insert(.maskAlternate) }
        if shift { flags.insert(.maskShift) }
        return flags
    }

    /// Sanitizes Unicode/Hangul IME text sent from a remote browser before `CGEvent.keyboardSetUnicodeString`.
    static func sanitizeUnicodeInput(_ raw: String, maxUTF16Units: Int = 64) -> String? {
        guard !raw.isEmpty else { return nil }
        let scalars = raw.unicodeScalars.filter { s in
            let v = s.value
            if v == 0x09 || v == 0x0A || v == 0x0D { return true }
            if v < 0x20 || v == 0x7F { return false }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(scalars))
        guard !cleaned.isEmpty else { return nil }
        if cleaned.utf16.count <= maxUTF16Units {
            return cleaned
        }
        var out = ""
        var count = 0
        for ch in cleaned {
            let u = ch.utf16.count
            if count + u > maxUTF16Units { break }
            out.append(ch)
            count += u
        }
        return out.isEmpty ? nil : out
    }

    /// Splits a sanitized string into UTF-16 code-unit chunks of at most `maxUnitsPerChunk`
    /// along `UnicodeScalar` boundaries so astral characters (emoji surrogate pairs) are never split.
    static func utf16Chunks(from text: String, maxUnitsPerChunk: Int = 16) -> [[UInt16]] {
        let cap = max(2, maxUnitsPerChunk)
        var chunks: [[UInt16]] = []
        var current: [UInt16] = []
        current.reserveCapacity(cap)
        for scalar in text.unicodeScalars {
            let units = Array(scalar.utf16)
            if !current.isEmpty && current.count + units.count > cap {
                chunks.append(current)
                current = []
                current.reserveCapacity(cap)
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    /// Detects concealed/transient password manager pasteboard types so secrets are NEVER synced remotely.
    static func isConcealedPasteboardType(_ rawType: String) -> Bool {
        let low = rawType.lowercased()
        return low.contains("nspasteboard.concealedtype")
            || low.contains("nspasteboard.transienttype")
            || low.contains("nspasteboard.autogeneratedtype")
            || low.contains("onepassword")
            || low.contains("transientpasteboardtype")
            || low.contains("bitwarden")
            || low.contains("keepass")
    }
}

/// Safe filename sanitization & destination path helpers for Remote Desktop drag-and-drop file uploads.
enum TailscaleRemoteFileDropSupport {
    static let maxUploadBytes = 50 * 1024 * 1024 // 50 MiB cap per browser upload
    static let maxClipboardBytes = 64 * 1024 // 64 KiB cap for clipboard sync

    static func sanitizeFilename(_ raw: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let leaf = decoded
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .last
            .map(String.init) ?? ""

        let filtered = String(leaf.unicodeScalars.filter { s in
            let v = s.value
            if v < 0x20 || v == 0x7F { return false }
            if s == "/" || s == "\\" || s == ":" { return false }
            return true
        })
        var trimmed = filtered.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix(".") {
            trimmed.removeFirst()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." || trimmed == ".." {
            return "remote-upload.bin"
        }
        if trimmed.count > 120 {
            let ext = (trimmed as NSString).pathExtension
            let base = (trimmed as NSString).deletingPathExtension
            if !ext.isEmpty && ext.count <= 12 {
                let keep = max(1, 120 - ext.count - 1)
                return "\(String(base.prefix(keep))).\(ext)"
            }
            return String(trimmed.prefix(120))
        }
        return trimmed
    }

    static func uniqueDestinationURL(
        filename: String,
        in directory: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        let safe = sanitizeFilename(filename)
        let base = (safe as NSString).deletingPathExtension
        let ext = (safe as NSString).pathExtension
        var candidate = directory.appendingPathComponent(safe, isDirectory: false)
        var counter = 2
        while fileExists(candidate.path) && counter < 10_000 {
            let nextName = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(nextName, isDirectory: false)
            counter += 1
        }
        return candidate
    }
}

/// Pure Wake-on-LAN (Magic Packet, UDP port 9) builder, MAC validator, and saved-target store.
enum TailscaleRemoteWakeOnLAN {
    struct SavedTarget: Identifiable, Codable, Equatable {
        var id: UUID = UUID()
        var name: String
        var macAddress: String
        var broadcastIP: String
    }

    static func normalizeMAC(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isHex: (UnicodeScalar) -> Bool = { s in
            (s >= "0" && s <= "9") || (s >= "a" && s <= "f") || (s >= "A" && s <= "F")
        }
        let hexString: String
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.unicodeScalars.allSatisfy(isHex) }) else {
                return nil
            }
            hexString = parts.joined().uppercased()
        } else if trimmed.contains("-") {
            let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.unicodeScalars.allSatisfy(isHex) }) else {
                return nil
            }
            hexString = parts.joined().uppercased()
        } else if trimmed.contains(".") {
            let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, parts.allSatisfy({ $0.count == 4 && $0.unicodeScalars.allSatisfy(isHex) }) else {
                return nil
            }
            hexString = parts.joined().uppercased()
        } else {
            guard trimmed.count == 12, trimmed.unicodeScalars.allSatisfy(isHex) else {
                return nil
            }
            hexString = trimmed.uppercased()
        }
        guard hexString != "000000000000" && hexString != "FFFFFFFFFFFF" else { return nil }
        var pairs: [String] = []
        pairs.reserveCapacity(6)
        var idx = hexString.startIndex
        for _ in 0..<6 {
            let next = hexString.index(idx, offsetBy: 2)
            pairs.append(String(hexString[idx..<next]))
            idx = next
        }
        return pairs.joined(separator: ":")
    }

    static func macBytes(_ raw: String) -> [UInt8]? {
        guard let normalized = normalizeMAC(raw) else { return nil }
        let parts = normalized.split(separator: ":")
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for p in parts {
            guard let v = UInt8(p, radix: 16) else { return nil }
            bytes.append(v)
        }
        return bytes
    }

    /// Standard 102-byte Wake-on-LAN Magic Packet (`6 × 0xFF` followed by `16 × 6-byte MAC`).
    static func magicPacket(forMAC rawMAC: String) -> Data? {
        guard let mac = macBytes(rawMAC) else { return nil }
        var data = Data(capacity: 102)
        data.append(contentsOf: [UInt8](repeating: 0xFF, count: 6))
        for _ in 0..<16 {
            data.append(contentsOf: mac)
        }
        return data
    }

    static func isValidIPv4(_ raw: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, raw.trimmingCharacters(in: .whitespacesAndNewlines), &addr) == 1
    }

    static func sendMagicPacket(
        macAddress: String,
        broadcastIP: String = "255.255.255.255",
        port: UInt16 = 9
    ) -> Result<String, Error> {
        guard let normalized = normalizeMAC(macAddress),
              let packet = magicPacket(forMAC: normalized) else {
            return .failure(NSError(domain: "TailscaleRemoteWOL", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Invalid MAC address format (expected AA:BB:CC:DD:EE:FF)."
            ]))
        }
        let targetIP = broadcastIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "255.255.255.255"
            : broadcastIP.trimmingCharacters(in: .whitespacesAndNewlines)
        var destAddr = sockaddr_in()
        destAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destAddr.sin_family = sa_family_t(AF_INET)
        destAddr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, targetIP, &destAddr.sin_addr) == 1 else {
            return .failure(NSError(domain: "TailscaleRemoteWOL", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid broadcast IPv4 address."
            ]))
        }

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            return .failure(NSError(domain: "TailscaleRemoteWOL", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to open UDP socket for Wake-on-LAN."
            ]))
        }
        defer { Darwin.close(fd) }

        var enable: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &enable, socklen_t(MemoryLayout<Int32>.size))

        let sent = packet.withUnsafeBytes { rawBuf -> ssize_t in
            guard let base = rawBuf.baseAddress else { return -1 }
            return withUnsafePointer(to: &destAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.sendto(fd, base, packet.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else {
            return .failure(NSError(domain: "TailscaleRemoteWOL", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Failed to transmit Wake-on-LAN UDP packet (errno=\(errno))."
            ]))
        }
        return .success(normalized)
    }

    static func encodeTargets(_ list: [SavedTarget]) -> Data? {
        try? JSONEncoder().encode(list)
    }

    static func decodeTargets(_ data: Data?) -> [SavedTarget] {
        guard let data, !data.isEmpty,
              let decoded = try? JSONDecoder().decode([SavedTarget].self, from: data) else {
            return []
        }
        return decoded.filter { normalizeMAC($0.macAddress) != nil }
    }
}

/// Validates Tailscale MagicDNS certificate domains returned by `tailscale status --json`.
enum TailscaleRemoteCertSupport {
    static func extractCertDomain(fromStatusJSON data: Data) -> String? {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let domains = root["CertDomains"] as? [String] else {
            return nil
        }
        for raw in domains {
            if let valid = validatedTailscaleCertDomain(raw) {
                return valid
            }
        }
        return nil
    }

    static func validatedTailscaleCertDomain(_ raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        guard trimmed.count >= 8, trimmed.count <= 253, trimmed.hasSuffix(".ts.net") else {
            return nil
        }
        let allowed = trimmed.unicodeScalars.allSatisfy { s in
            (s >= "a" && s <= "z") || (s >= "0" && s <= "9") || s == "-" || s == "."
        }
        guard allowed, !trimmed.contains(".."), !trimmed.hasPrefix("-"), !trimmed.hasPrefix(".") else {
            return nil
        }
        return trimmed
    }
}
