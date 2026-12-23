// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

enum TailscaleDisplayTests {
    static func run(_ suite: TestSuite) {
        // 1. Distinct virtual display identity & headless detector exclusion
        suite.expect(VirtualDisplayIdentity.productID != VirtualDisplayIdentity.extendedProductID
                        && VirtualDisplayIdentity.serialNumber != VirtualDisplayIdentity.extendedSerialNumber,
                     "extended virtual display uses distinct productID and serialNumber from primary virtual display")
        suite.expect(VirtualDisplayIdentity.isMacSuiteVirtualDisplay(
            vendor: VirtualDisplayIdentity.vendorID,
            model: VirtualDisplayIdentity.extendedProductID,
            serial: VirtualDisplayIdentity.extendedSerialNumber
        ), "extended virtual display is recognized as MacSuite virtual display")

        let extSnap = DisplayIdentitySnapshot(
            displayID: 99,
            vendorID: VirtualDisplayIdentity.vendorID,
            modelID: VirtualDisplayIdentity.extendedProductID,
            serialNumber: VirtualDisplayIdentity.extendedSerialNumber,
            isActive: true,
            isAsleep: false,
            isBuiltIn: false,
            mirrorsDisplayID: 0
        )
        suite.expect(!VirtualDisplayDetector.isPhysicalDisplay(extSnap, activeVirtualDisplayID: 42),
                     "headless detector never mistakes Tailscale Extended Display for a physical monitor")

        // 2. Placement origin geometry
        let primary = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let extSize = CGSize(width: 1366, height: 1024)
        suite.expect(
            TailscaleDisplayGeometry.extendedOrigin(extendedSize: extSize, primaryBounds: primary, placement: .right)
                == CGPoint(x: 2560, y: 208),
            "right placement attaches flush to primary.maxX and vertically centers"
        )
        suite.expect(
            TailscaleDisplayGeometry.extendedOrigin(extendedSize: extSize, primaryBounds: primary, placement: .left)
                == CGPoint(x: -1366, y: 208),
            "left placement attaches flush to primary.minX - width"
        )
        suite.expect(
            TailscaleDisplayGeometry.extendedOrigin(extendedSize: extSize, primaryBounds: primary, placement: .above)
                == CGPoint(x: 597, y: -1024),
            "above placement attaches flush above primary.minY"
        )
        suite.expect(
            TailscaleDisplayGeometry.extendedOrigin(extendedSize: extSize, primaryBounds: primary, placement: .below)
                == CGPoint(x: 597, y: 1440),
            "below placement attaches flush below primary.maxY"
        )

        // 3. Viewport normalization & encode sizing
        let norm = TailscaleDisplayGeometry.normalizedViewportResolution(viewportWidth: 1195, viewportHeight: 835)
        suite.expect(norm?.width == 1194 && norm?.height == 834,
                     "odd viewport dimensions normalize down to even pixels")
        suite.expect(TailscaleDisplayGeometry.normalizedViewportResolution(viewportWidth: 200, viewportHeight: 200) == nil,
                     "tiny viewport rejected")
        let encodeDims = TailscaleDisplayGeometry.streamEncodeDimensions(
            displayWidth: 2560,
            displayHeight: 1440,
            clientPixelWidth: 1280,
            clientPixelHeight: 720,
            maxLongEdge: 1920
        )
        suite.expect(encodeDims.width == 1280 && encodeDims.height == 720,
                     "stream encode dimensions respect client viewport cap without wasted bandwidth")

        // 4. Tailscale CGNAT / IPv6 ULA / loopback peer allowlist
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "100.64.0.1"), "allows lower CGNAT bound")
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "100.64.0.10"), "allows Tailscale IPv4")
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "100.127.255.254"), "allows upper CGNAT bound")
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "127.0.0.1"), "allows IPv4 loopback")
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "::1"), "allows IPv6 loopback")
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "fd7a:115c:a1e0::1234"), "allows Tailscale IPv6 ULA")
        suite.expect(TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "::ffff:100.64.0.20"), "allows IPv4-mapped Tailscale IP")
        suite.expect(!TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "100.63.255.255"), "rejects below CGNAT")
        suite.expect(!TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "100.128.0.1"), "rejects above CGNAT")
        suite.expect(!TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "192.168.1.42"), "rejects LAN RFC1918")
        suite.expect(!TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "10.0.0.5"), "rejects 10.0.0.0/8")
        suite.expect(!TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "8.8.8.8"), "rejects public IP")
        suite.expect(!TailscaleDisplaySecurity.isAllowedTailscalePeer(address: "fe80::1%en0"), "rejects link-local IPv6")

        // 5. DNS rebinding Host guard & CSWSH Origin guard
        suite.expect(TailscaleDisplaySecurity.isValidHostHeader("100.64.0.10:54321", expectedHost: "100.64.0.10", expectedPort: 54321),
                     "accepts exact expected Host:port")
        suite.expect(!TailscaleDisplaySecurity.isValidHostHeader("evil.attacker.com:54321", expectedHost: "100.64.0.10", expectedPort: 54321),
                     "rejects DNS rebinding Host header")
        suite.expect(TailscaleDisplaySecurity.isValidWebSocketOrigin("http://100.64.0.10:54321", expectedHost: "100.64.0.10", expectedHTTPPort: 54321),
                     "accepts matching WS Origin")
        suite.expect(!TailscaleDisplaySecurity.isValidWebSocketOrigin("https://evil.example", expectedHost: "100.64.0.10", expectedHTTPPort: 54321),
                     "rejects cross-site WebSocket Origin")
        suite.expect(!TailscaleDisplaySecurity.isValidWebSocketOrigin(nil, expectedHost: "100.64.0.10", expectedHTTPPort: 54321),
                     "rejects missing WebSocket Origin")

        // 6. Session token generation & constant-time compare
        let t1 = TailscaleDisplaySecurity.generateSessionToken()
        let t2 = TailscaleDisplaySecurity.generateSessionToken()
        suite.expect(t1.count == 22 && t1 != t2 && !t1.contains("+") && !t1.contains("/") && !t1.contains("="),
                     "128-bit session token is URL-safe base64url and unique")
        suite.expect(TailscaleDisplaySecurity.constantTimeEqual(t1, t1)
                        && !TailscaleDisplaySecurity.constantTimeEqual(t1, t2)
                        && !TailscaleDisplaySecurity.constantTimeEqual("", ""),
                     "constantTimeEqual matches identical non-empty tokens and rejects mismatches")
        let url = TailscaleDisplaySecurity.connectionURLString(tailscaleIP: "100.64.0.10", httpPort: 54321, token: t1)
        suite.expect(url.contains("/#t=\(t1)") && !url.contains("?t="),
                     "connection URL carries token strictly in URL fragment (#t=), never query string")

        // 7. Rate limiter lockout & recovery
        var limiter = TailscaleDisplayRateLimiter(maxFailuresPerWindow: 3, windowSeconds: 60, lockoutSeconds: 60)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        suite.expect(!limiter.recordFailure(ip: "100.70.1.1", now: t0), "1st failure not locked")
        suite.expect(!limiter.recordFailure(ip: "100.70.1.1", now: t0.addingTimeInterval(1)), "2nd failure not locked")
        suite.expect(limiter.recordFailure(ip: "100.70.1.1", now: t0.addingTimeInterval(2)), "3rd failure triggers lockout")
        suite.expect(limiter.isLockedOut(ip: "100.70.1.1", now: t0.addingTimeInterval(30)), "locked out during cooldown")
        suite.expect(!limiter.isLockedOut(ip: "100.70.1.1", now: t0.addingTimeInterval(65)), "unlocks after cooldown")

        // 8. Android 16:10 presets, portrait orientation, multi-transport allowlist & ADB USB support
        let ultraLand = TailscaleDisplayPreset.androidTab16x10Ultra.dimensions(orientation: .landscape)
        let ultraPort = TailscaleDisplayPreset.androidTab16x10Ultra.dimensions(orientation: .portrait)
        suite.expect(ultraLand.width == 2944 && ultraLand.height == 1840
                        && ultraPort.width == 1840 && ultraPort.height == 2944,
                     "Android 16:10 tablet preset supports both landscape and portrait dimensions")
        suite.expect(TailscaleDisplaySecurity.isAllowedPeer(address: "192.168.1.55", mode: .localWiFi)
                        && TailscaleDisplaySecurity.isAllowedPeer(address: "10.0.1.8", mode: .localWiFi)
                        && !TailscaleDisplaySecurity.isAllowedPeer(address: "8.8.8.8", mode: .localWiFi),
                     "localWiFi mode permits RFC1918 private LAN peers and rejects public internet IPs")
        suite.expect(TailscaleDisplaySecurity.isAllowedPeer(address: "127.0.0.1", mode: .usbAndroid)
                        && !TailscaleDisplaySecurity.isAllowedPeer(address: "192.168.1.55", mode: .usbAndroid)
                        && !TailscaleDisplaySecurity.isAllowedPeer(address: "100.64.0.10", mode: .usbAndroid),
                     "usbAndroid mode strictly allows loopback only")

        let adbSample = """
        List of devices attached
        R52W901ABCD            device usb:1-1 product:gts9p model:SM_X810 transport_id:2
        FA79A1A00123           unauthorized usb:1-2 transport_id:3
        """
        let parsedUSB = TailscaleDisplayADBSupport.parseDevicesOutput(adbSample)
        suite.expect(parsedUSB.count == 2
                        && parsedUSB[0].serial == "R52W901ABCD"
                        && parsedUSB[0].isAuthorized
                        && parsedUSB[0].displayName == "SM X810"
                        && parsedUSB[1].isUnauthorized,
                     "ADB devices -l output parses authorized and unauthorized Android tablets cleanly")
        suite.expect(TailscaleDisplayADBSupport.reverseArguments(serial: "R52W901ABCD", port: 54321) == ["-s", "R52W901ABCD", "reverse", "tcp:54321", "tcp:54321"],
                     "ADB reverse arguments generated safely without shell interpolation")
        suite.expect(TailscaleDisplayADBSupport.reverseArguments(serial: "bad;rm -rf /", port: 54321) == nil,
                     "ADB serial validator rejects shell metacharacters")
        suite.expect(TailscaleDisplayADBSupport.launchBrowserArguments(serial: "R52W901ABCD", urlString: "http://127.0.0.1:54321/#t=abc123") != nil
                        && TailscaleDisplayADBSupport.launchBrowserArguments(serial: "R52W901ABCD", urlString: "https://evil.example/#t=abc") == nil,
                     "ADB viewer launch strictly restricts URL to local 127.0.0.1 HTTP")
        let viewerHTML = String(decoding: TailscaleDisplayWebClient.indexHTML(wsPort: 54322, hostName: "Mac", displayWidth: 1920, displayHeight: 1200), as: UTF8.self)
        suite.expect(viewerHTML.contains("wakeLock") && viewerHTML.contains("cycleQuality") && viewerHTML.contains("rotBtn"),
                     "Embedded tablet web viewer includes WakeLock, orientation rotate, and quick quality controls")

        // 8. Global CG coordinate clamping strictly inside extended display bounds
        let extBounds = CGRect(x: 2560, y: 208, width: 1366, height: 1024)
        let clampedMin = TailscaleDisplayInputMapper.clampedGlobalPoint(normalizedX: -0.5, normalizedY: -0.5, displayBounds: extBounds)
        let clampedMax = TailscaleDisplayInputMapper.clampedGlobalPoint(normalizedX: 1.5, normalizedY: 2.0, displayBounds: extBounds)
        let nanPt = TailscaleDisplayInputMapper.clampedGlobalPoint(normalizedX: .nan, normalizedY: 0.5, displayBounds: extBounds)
        let emptyPt = TailscaleDisplayInputMapper.clampedGlobalPoint(normalizedX: 0.5, normalizedY: 0.5, displayBounds: .zero)
        suite.expect(clampedMin == CGPoint(x: 2560, y: 208)
                        && clampedMax == CGPoint(x: 3925, y: 1231)
                        && nanPt == nil
                        && emptyPt == nil,
                     "remote input coordinates are strictly clamped inside extended display bounds and reject NaN/empty")

        // 9. Binary frame header codec round-trip
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let packet = TailscaleDisplayFrameCodec.encodeFrame(
            sequence: 42, width: 1366, height: 1024, timestampMs: 123_456, jpegPayload: fakeJPEG
        )
        let header = TailscaleDisplayFrameCodec.decodeHeader(packet)
        suite.expect(header == TailscaleDisplayFrameCodec.Header(sequence: 42, width: 1366, height: 1024, timestampMs: 123_456)
                        && packet.dropFirst(TailscaleDisplayFrameCodec.headerSize) == fakeJPEG,
                     "binary frame header encodes and decodes cleanly")
        suite.expect(TailscaleDisplayFrameCodec.decodeHeader(Data([0, 1, 2, 3])) == nil,
                     "short/invalid frame header rejected")

        // 10. Embedded HTML5/PWA viewer safety checks
        let html = String(data: TailscaleDisplayWebClient.indexHTML(
            wsPort: 54322, hostName: "MacPro <Test>", displayWidth: 1366, displayHeight: 1024
        ), encoding: .utf8) ?? ""
        suite.expect(html.contains("#t=")
                        && html.contains("history.replaceState")
                        && html.contains("createImageBitmap")
                        && html.contains("bmp.close()")
                        && html.contains("touch-action:none")
                        && html.contains("MacPro &lt;Test&gt;")
                        && !html.contains("MacPro <Test>"),
                     "embedded web viewer uses #t= fragment auth, replaceState, bitmap.close(), touch-action:none, and escapes hostname")
        let manifestData = TailscaleDisplayWebClient.manifestJSON(hostName: "MacPro")
        let manifestObj = (try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any]) ?? [:]
        suite.expect((manifestObj["display"] as? String) == "standalone"
                        && (manifestObj["start_url"] as? String) == "/",
                     "PWA manifest declares standalone fullscreen mode")

        // 11. Remote Desktop mode, 120fps Maxxing tier, TLS/CSP security helpers
        suite.expect(TailscaleDisplayMode.sanitized("remoteDesktop") == .remoteDesktop
                     && TailscaleDisplayQuality.maxxing.h264TargetFPS == 120
                     && TailscaleDisplayQuality.maxxing.h264BitrateBps >= 20_000_000,
                     "Remote Desktop mode and 120fps hardware H.264 Maxxing profile configured")
        let nonce1 = TailscaleDisplaySecurity.generateCSPNonce()
        let nonce2 = TailscaleDisplaySecurity.generateCSPNonce()
        suite.expect(nonce1.count >= 20 && nonce1 != nonce2,
                     "per-response CSP script nonce is random and unique")
        suite.expect(TailscaleDisplaySecurity.isValidHostHeader("mac.tail123.ts.net:54321", expectedHosts: ["mac.tail123.ts.net", "100.64.0.10"], expectedPort: 54321)
                     && TailscaleDisplaySecurity.isValidWebSocketOrigin("https://mac.tail123.ts.net:54321", expectedHosts: ["mac.tail123.ts.net", "100.64.0.10"], expectedHTTPPort: 54321, useTLS: true)
                     && !TailscaleDisplaySecurity.isValidWebSocketOrigin("http://mac.tail123.ts.net:54321", expectedHosts: ["mac.tail123.ts.net"], expectedHTTPPort: 54321, useTLS: true),
                     "TLS Host and WebSocket Origin checks accept matching *.ts.net HTTPS origins and reject scheme downgrade")
        let tlsURL = TailscaleDisplaySecurity.connectionURLString(host: "mac.tail123.ts.net", httpPort: 54321, token: t1, useTLS: true)
        suite.expect(tlsURL == "https://mac.tail123.ts.net:54321/#t=\(t1)",
                     "TLS connection URL uses https:// and fragment token")

        // 12. Hardware H.264 (MSFV) & System Audio (MSFA) binary codecs
        let fakeSPS = Data([0x67, 0x64, 0x00, 0x33, 0xAC, 0xD9])
        let fakePPS = Data([0x68, 0xEE, 0x3C, 0x80])
        let avcC = TailscaleRemoteH264Codec.buildAVCCDescription(sps: fakeSPS, pps: fakePPS)
        suite.expect(avcC != nil && avcC!.count == 11 + fakeSPS.count + fakePPS.count
                     && TailscaleRemoteH264Codec.webCodecsCodecString(fromSPS: fakeSPS) == "avc1.640033",
                     "avcC box and RFC 6381 WebCodecs codec string built accurately from SPS/PPS")
        let fakeNAL = Data([0x00, 0x00, 0x00, 0x04, 0x65, 0x88, 0x80, 0x40])
        let h264Packet = TailscaleRemoteH264Codec.encodeFrame(
            sequence: 7, width: 1920, height: 1080, timestampMs: 99_001,
            isKeyframe: true, avcC: avcC, payload: fakeNAL
        )
        let h264Hdr = TailscaleRemoteH264Codec.decodeHeader(h264Packet)
        suite.expect(h264Hdr == TailscaleRemoteH264Codec.Header(
            sequence: 7, width: 1920, height: 1080, timestampMs: 99_001,
            isKeyframe: true, hasAVCC: true, avcCLength: UInt16(avcC!.count)
        ) && h264Packet.dropFirst(TailscaleRemoteH264Codec.headerSize + avcC!.count) == fakeNAL,
                     "MSFV H.264 packet header, avcC prefix, and NAL payload round-trip cleanly")

        let fakePCM = Data([0x01, 0x00, 0xFF, 0x7F, 0x00, 0x80, 0x02, 0x00])
        let audioPkt = TailscaleRemoteAudioCodec.encodeAudioFrame(sampleRate: 24_000, channels: 2, timestampMs: 55_123, pcmInt16: fakePCM)
        let audioHdr = TailscaleRemoteAudioCodec.decodeHeader(audioPkt)
        suite.expect(audioHdr == TailscaleRemoteAudioCodec.Header(sampleRate: 24_000, channels: 2, timestampMs: 55_123)
                     && audioPkt.dropFirst(TailscaleRemoteAudioCodec.headerSize) == fakePCM
                     && TailscaleRemoteAudioCodec.decodeHeader(Data("BAD!".utf8)) == nil,
                     "MSFA audio packet header and PCM payload round-trip cleanly")

        // 13. Keyboard translation, Hangul IME sanitization & concealed pasteboard guard
        suite.expect(TailscaleRemoteKeyboardSupport.macOSKeyCode(forBrowserCode: "KeyA") == 0
                     && TailscaleRemoteKeyboardSupport.macOSKeyCode(forBrowserCode: "Enter") == 36
                     && TailscaleRemoteKeyboardSupport.macOSKeyCode(forBrowserCode: "Lang1") == 104
                     && TailscaleRemoteKeyboardSupport.macOSKeyCode(forBrowserCode: "MetaLeft") == 55
                     && TailscaleRemoteKeyboardSupport.isModifierKeyCode(55)
                     && !TailscaleRemoteKeyboardSupport.isModifierKeyCode(0),
                     "browser KeyboardEvent.code maps accurately to macOS CGKeyCode including modifiers and Lang1")
        let flags = TailscaleRemoteKeyboardSupport.eventFlags(meta: true, ctrl: false, alt: true, shift: true)
        suite.expect(flags.contains(.maskCommand) && !flags.contains(.maskControl)
                     && flags.contains(.maskAlternate) && flags.contains(.maskShift),
                     "modifier flags build cleanly")
        suite.expect(TailscaleRemoteKeyboardSupport.sanitizeUnicodeInput("안녕\u{0000}하세요\u{0007}!") == "안녕하세요!"
                     && TailscaleRemoteKeyboardSupport.sanitizeUnicodeInput("\u{0000}\u{0001}") == nil,
                     "Unicode/Hangul IME text sanitizer strips control bytes while preserving Korean")
        suite.expect(TailscaleRemoteKeyboardSupport.isConcealedPasteboardType("org.nspasteboard.ConcealedType")
                     && TailscaleRemoteKeyboardSupport.isConcealedPasteboardType("org.nspasteboard.TransientType")
                     && TailscaleRemoteKeyboardSupport.isConcealedPasteboardType("com.agilebits.onepassword")
                     && !TailscaleRemoteKeyboardSupport.isConcealedPasteboardType("public.utf8-plain-text"),
                     "concealed password-manager pasteboard types are blocked from remote clipboard sync")

        // 14. File drop filename sanitization & collision-safe naming
        suite.expect(TailscaleRemoteFileDropSupport.sanitizeFilename("../../etc/passwd") == "passwd"
                     && TailscaleRemoteFileDropSupport.sanitizeFilename("%2e%2e%2fsecret.txt") == "secret.txt"
                     && TailscaleRemoteFileDropSupport.sanitizeFilename("...hidden") == "hidden"
                     && TailscaleRemoteFileDropSupport.sanitizeFilename("///") == "remote-upload.bin",
                     "remote file drop blocks path traversal, percent-encoded slashes, and dotfiles")
        let fakeDir = URL(fileURLWithPath: "/tmp/ms-drop-test", isDirectory: true)
        let uDest = TailscaleRemoteFileDropSupport.uniqueDestinationURL(
            filename: "report.pdf",
            in: fakeDir,
            fileExists: { $0.hasSuffix("/report.pdf") || $0.hasSuffix("/report (2).pdf") }
        )
        suite.expect(uDest.lastPathComponent == "report (3).pdf",
                     "uniqueDestinationURL increments filename cleanly without overwriting existing files")

        // 15. Wake-on-LAN Magic Packet & saved target codec
        suite.expect(TailscaleRemoteWakeOnLAN.normalizeMAC("aa-bb-cc-dd-ee-ff") == "AA:BB:CC:DD:EE:FF"
                     && TailscaleRemoteWakeOnLAN.normalizeMAC("00:00:00:00:00:00") == nil
                     && TailscaleRemoteWakeOnLAN.normalizeMAC("FF:FF:FF:FF:FF:FF") == nil
                     && TailscaleRemoteWakeOnLAN.normalizeMAC("not-a-mac") == nil,
                     "Wake-on-LAN MAC validator normalizes valid MACs and rejects zero/broadcast/malformed input")
        let magic = TailscaleRemoteWakeOnLAN.magicPacket(forMAC: "AA:BB:CC:DD:EE:FF")
        suite.expect(magic != nil && magic!.count == 102
                     && Array(magic!.prefix(6)) == [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
                     && Array(magic![6..<12]) == [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
                     && Array(magic!.suffix(6)) == [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF],
                     "Wake-on-LAN builds exact 102-byte Magic Packet (6xFF + 16xMAC)")
        let savedWOL = [TailscaleRemoteWakeOnLAN.SavedTarget(name: "Studio Mac", macAddress: "AA:BB:CC:DD:EE:FF", broadcastIP: "192.168.1.255")]
        let wolEncoded = TailscaleRemoteWakeOnLAN.encodeTargets(savedWOL)
        suite.expect(TailscaleRemoteWakeOnLAN.decodeTargets(wolEncoded) == savedWOL,
                     "Wake-on-LAN saved targets round-trip through JSON")

        // 16. Tailscale CertDomains extractor & Remote Desktop Web Client checks
        let tsStatusSample = Data("{\"CertDomains\":[\"mac-pro-1.tail1234.ts.net.\"]}".utf8)
        let tsBadSample = Data("{\"CertDomains\":[\"../evil.ts.net\",\"example.com\"]}".utf8)
        suite.expect(TailscaleRemoteCertSupport.extractCertDomain(fromStatusJSON: tsStatusSample) == "mac-pro-1.tail1234.ts.net"
                     && TailscaleRemoteCertSupport.extractCertDomain(fromStatusJSON: tsBadSample) == nil,
                     "Tailscale CertDomains parser extracts valid *.ts.net hostname and rejects unsafe domains")
        let remoteHTML = String(decoding: TailscaleDisplayWebClient.indexHTML(
            wsPort: 54322, hostName: "MacPro", displayWidth: 1920, displayHeight: 1080,
            scriptNonce: "TESTNONCE123", useTLS: true
        ), as: UTF8.self)
        suite.expect(remoteHTML.contains("<script nonce=\"TESTNONCE123\">")
                     && remoteHTML.contains("VideoDecoder")
                     && remoteHTML.contains("AudioContext")
                     && remoteHTML.contains("wss://")
                     && remoteHTML.contains("/upload")
                     && remoteHTML.contains("switchDisplay")
                     && remoteHTML.contains("clip_set")
                     && remoteHTML.contains("trackpadMode")
                     && remoteHTML.contains("releaseAllClientKeys"),
                     "upgraded web client embeds CSP script nonce, WebCodecs VideoDecoder, WebAudio, wss://, upload, display switch, clipboard, trackpad, and key release")

        // 17. Hardening checks: bounded JSON integer parsers, surrogate-safe UTF-16 chunking, strict MAC format, JS string injection defense
        suite.expect(TailscaleDisplaySecurity.parseBoundedInt(1e100, min: 0, max: 16_384) == 16_384
                     && TailscaleDisplaySecurity.parseBoundedInt(-1e100, min: 0, max: 16_384) == 0
                     && TailscaleDisplaySecurity.parseBoundedInt(Double.nan, min: 0, max: 16_384) == nil
                     && TailscaleDisplaySecurity.parseBoundedInt(Double.infinity, min: 0, max: 16_384) == nil
                     && TailscaleDisplaySecurity.parseBoundedInt(true, min: 0, max: 16_384) == nil
                     && TailscaleDisplaySecurity.parseExactUInt32(4_294_967_296) == nil
                     && TailscaleDisplaySecurity.parseExactUInt32(-1) == nil
                     && TailscaleDisplaySecurity.parseExactUInt32(42) == 42
                     && TailscaleDisplaySecurity.parseBoundedDouble(Double.nan, min: 1.0, max: 4.0) == nil
                     && TailscaleDisplaySecurity.parseBoundedDouble(2.5, min: 1.0, max: 4.0) == 2.5,
                     "bounded JSON number parsers reject NaN/Infinity/overflow without trapping")

        if let jsonObj = try? JSONSerialization.jsonObject(
            with: Data("{\"vw\":1e100,\"seq\":4294967296,\"okSeq\":123,\"zero\":0,\"one\":1,\"neg\":-1,\"flagT\":true,\"flagF\":false}".utf8)
        ) as? [String: Any] {
            suite.expect(TailscaleDisplaySecurity.parseBoundedInt(jsonObj["vw"], min: 0, max: 16_384) == 16_384
                         && TailscaleDisplaySecurity.parseBoundedInt(jsonObj["zero"], min: -120, max: 120) == 0
                         && TailscaleDisplaySecurity.parseBoundedInt(jsonObj["one"], min: -120, max: 120) == 1
                         && TailscaleDisplaySecurity.parseBoundedInt(jsonObj["neg"], min: -120, max: 120) == -1
                         && TailscaleDisplaySecurity.parseExactUInt32(jsonObj["zero"]) == 0
                         && TailscaleDisplaySecurity.parseExactUInt32(jsonObj["one"]) == 1
                         && TailscaleDisplaySecurity.parseExactUInt32(jsonObj["seq"]) == nil
                         && TailscaleDisplaySecurity.parseExactUInt32(jsonObj["okSeq"]) == 123
                         && TailscaleDisplaySecurity.parseBoundedDouble(jsonObj["one"], min: 1.0, max: 4.0) == 1.0
                         && TailscaleDisplaySecurity.parseBoundedInt(jsonObj["flagT"], min: 0, max: 10) == nil
                         && TailscaleDisplaySecurity.parseBoundedInt(jsonObj["flagF"], min: 0, max: 10) == nil
                         && TailscaleDisplaySecurity.parseExactUInt32(jsonObj["flagT"]) == nil
                         && TailscaleDisplaySecurity.parseExactUInt32(jsonObj["flagF"]) == nil,
                         "JSONSerialization-decoded 0/1/-1 numbers succeed while overflow numbers and true/false booleans are rejected without trapping")
        } else {
            suite.expect(false, "JSONSerialization test payload should decode")
        }

        let ctrlManifestData = TailscaleDisplayWebClient.manifestJSON(hostName: "Mac\n\t\"Test\\Name")
        let ctrlManifestObj = try? JSONSerialization.jsonObject(with: ctrlManifestData) as? [String: Any]
        suite.expect((ctrlManifestObj?["display"] as? String) == "standalone",
                     "manifestJSON produces valid JSON even when hostname contains quotes, backslashes, or control characters")

        let emojiText = "가나다라마바사아자차카타파하😀🚀🎉✨끝"
        let chunks = TailscaleRemoteKeyboardSupport.utf16Chunks(from: emojiText, maxUnitsPerChunk: 16)
        let rejoined = chunks.map { String(utf16CodeUnits: $0, count: $0.count) }.joined()
        suite.expect(chunks.count >= 2
                     && chunks.allSatisfy { $0.count <= 16 }
                     && rejoined == emojiText,
                     "UTF-16 chunker splits on UnicodeScalar boundaries without bisecting emoji surrogate pairs")

        suite.expect(TailscaleRemoteWakeOnLAN.normalizeMAC("AAA:BBB:CCC:DDD") == nil
                     && TailscaleRemoteWakeOnLAN.normalizeMAC("AA:BB-CC:DD:EE:FF") == nil
                     && TailscaleRemoteWakeOnLAN.normalizeMAC("aabb.ccdd.eeff") == "AA:BB:CC:DD:EE:FF"
                     && TailscaleRemoteWakeOnLAN.normalizeMAC("aabbccddeeff") == "AA:BB:CC:DD:EE:FF",
                     "Wake-on-LAN MAC parser enforces standard 6x2, 3x4, or 12-hex grouping")

        let hostileHTML = String(decoding: TailscaleDisplayWebClient.indexHTML(
            wsPort: 54322, hostName: "Hong's MacBook <Pro> \\ </script>", displayWidth: 1920, displayHeight: 1080,
            scriptNonce: "N1", useTLS: true
        ), as: UTF8.self)
        let scriptStart = hostileHTML.range(of: "<script nonce=\"N1\">")!.upperBound
        let scriptBody = String(hostileHTML[scriptStart...])
        suite.expect(hostileHTML.contains("name=\"ms-host\" content=\"Hong&#39;s MacBook &lt;Pro&gt; \\ &lt;/script&gt;\"")
                     && !scriptBody.contains("Hong's")
                     && !scriptBody.contains("Hong&#39;s"),
                     "hostname with apostrophe or script tags is safely placed in meta tag and never interpolated into JS")
    }
}
