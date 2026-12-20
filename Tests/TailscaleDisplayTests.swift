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
        let manifest = String(data: TailscaleDisplayWebClient.manifestJSON(hostName: "MacPro"), encoding: .utf8) ?? ""
        suite.expect(manifest.contains("\"display\": \"standalone\""),
                     "PWA manifest declares standalone fullscreen mode")
    }
}
