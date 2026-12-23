// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreMedia
import CoreVideo
import Foundation
import Network
import Security
import VideoToolbox

/// Clean-room hardware-accelerated Apple VideoToolbox H.264 low-latency encoder for Remote Desktop.
/// Configured strictly for real-time streaming (zero B-frame reordering, High Profile, on-demand IDR
/// keyframes, AVCC length-prefixed NAL payloads + ISO 14496-15 `avcC` config box for browser WebCodecs).
final class TailscaleRemoteH264Encoder {
    typealias EncodedHandler = (_ sequence: UInt32, _ width: Int, _ height: Int, _ timestampMs: UInt32, _ isKeyframe: Bool, _ avcC: Data?, _ payload: Data) -> Void

    private var session: VTCompressionSession?
    private var callbackBox: CallbackBox?
    private var callbackBoxPtr: UnsafeMutableRawPointer?
    private var configuredWidth: Int = 0
    private var configuredHeight: Int = 0
    private var configuredBitrate: Int = 0
    private var configuredFPS: Int = 60
    private var needsKeyframe: Bool = true
    private var nextPTSMs: Int64 = 0
    private var onEncoded: EncodedHandler

    /// Retained refcon box owned across the entire VTCompressionSession lifetime so the VideoToolbox
    /// callback never dereferences an unretained or deallocated encoder instance.
    private final class CallbackBox {
        let lock = NSLock()
        var alive: Bool = true
        var cachedAVCC: Data?
        var consecutiveAsyncFailures: Int = 0
        let onEncoded: EncodedHandler

        init(onEncoded: @escaping EncodedHandler) {
            self.onEncoded = onEncoded
        }

        func markDead() {
            lock.withLock {
                alive = false
                cachedAVCC = nil
            }
        }
    }

    private final class FrameContext {
        let sequence: UInt32
        let width: Int
        let height: Int
        let timestampMs: UInt32

        init(sequence: UInt32, width: Int, height: Int, timestampMs: UInt32) {
            self.sequence = sequence
            self.width = width
            self.height = height
            self.timestampMs = timestampMs
        }
    }

    init(onEncoded: @escaping EncodedHandler) {
        self.onEncoded = onEncoded
    }

    deinit {
        invalidate()
    }

    func requestKeyframe() {
        needsKeyframe = true
    }

    var asyncFailureCount: Int {
        guard let box = callbackBox else { return 0 }
        return box.lock.withLock { box.consecutiveAsyncFailures }
    }

    func invalidate() {
        callbackBox?.markDead()
        if let s = session {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
            session = nil
        }
        if let ptr = callbackBoxPtr {
            Unmanaged<CallbackBox>.fromOpaque(ptr).release()
            callbackBoxPtr = nil
        }
        callbackBox = nil
        configuredWidth = 0
        configuredHeight = 0
        configuredBitrate = 0
        needsKeyframe = true
    }

    /// Encodes a single `CVPixelBuffer` synchronously or asynchronously on the caller's serial `encodeQueue`.
    /// Returns `true` if submitted to VideoToolbox, `false` if session creation/encoding failed (caller can fall back to JPEG).
    func encode(
        pixelBuffer: CVPixelBuffer,
        sequence: UInt32,
        timestampMs: UInt32,
        bitrateBps: Int,
        targetFPS: Int
    ) -> Bool {
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        guard w >= 16, h >= 16 else { return false }

        if session == nil || configuredWidth != w || configuredHeight != h
            || configuredBitrate != bitrateBps || configuredFPS != targetFPS {
            guard recreateSession(width: w, height: h, bitrateBps: bitrateBps, targetFPS: targetFPS) else {
                return false
            }
        }
        guard let activeSession = session else { return false }

        var frameProps: CFDictionary?
        if needsKeyframe {
            frameProps = [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue as Any] as CFDictionary
            needsKeyframe = false
        }

        let ptsStepMs = max(Int64(1), Int64((1000.0 / Double(max(1, targetFPS))).rounded()))
        nextPTSMs += ptsStepMs
        let pts = CMTime(value: nextPTSMs, timescale: 1000)
        let dur = CMTime(value: 1, timescale: CMTimeScale(max(1, targetFPS)))
        let ctx = FrameContext(sequence: sequence, width: w, height: h, timestampMs: timestampMs)
        let retainedCtx = Unmanaged.passRetained(ctx).toOpaque()

        var infoFlags = VTEncodeInfoFlags()
        let status = VTCompressionSessionEncodeFrame(
            activeSession,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: dur,
            frameProperties: frameProps,
            sourceFrameRefcon: retainedCtx,
            infoFlagsOut: &infoFlags
        )
        if status != noErr {
            Unmanaged<FrameContext>.fromOpaque(retainedCtx).release()
            invalidate()
            return false
        }
        return true
    }

    private func recreateSession(width: Int, height: Int, bitrateBps: Int, targetFPS: Int) -> Bool {
        invalidate()

        let encoderSpec: CFDictionary = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanTrue as Any,
        ] as CFDictionary

        var newSession: VTCompressionSession?
        let box = CallbackBox(onEncoded: onEncoded)
        let retainedBoxPtr = Unmanaged.passRetained(box).toOpaque()
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: encoderSpec,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: Self.compressionOutputCallback,
            refcon: retainedBoxPtr,
            compressionSessionOut: &newSession
        )
        guard status == noErr, let s = newSession else {
            Unmanaged<CallbackBox>.fromOpaque(retainedBoxPtr).release()
            return false
        }

        let clampedBitrate = max(1_000_000, min(40_000_000, bitrateBps))
        let clampedFPS = max(15, min(120, targetFPS))

        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: clampedFPS))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: clampedFPS * 2))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 2.0))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: clampedBitrate))
        let dataRateLimits: [NSNumber] = [NSNumber(value: Int(Double(clampedBitrate) * 1.5 / 8.0)), NSNumber(value: 1)]
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: dataRateLimits as CFArray)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue)
        VTCompressionSessionPrepareToEncodeFrames(s)

        self.session = s
        self.callbackBox = box
        self.callbackBoxPtr = retainedBoxPtr
        self.configuredWidth = width
        self.configuredHeight = height
        self.configuredBitrate = bitrateBps
        self.configuredFPS = targetFPS
        self.needsKeyframe = true
        return true
    }

    private static let compressionOutputCallback: VTCompressionOutputCallback = { outputCallbackRefCon, sourceFrameRefCon, status, _, sampleBuffer in
        guard let sourceFrameRefCon else { return }
        let ctx = Unmanaged<FrameContext>.fromOpaque(sourceFrameRefCon).takeRetainedValue()
        guard let outputCallbackRefCon else { return }
        let box = Unmanaged<CallbackBox>.fromOpaque(outputCallbackRefCon).takeUnretainedValue()
        guard status == noErr else {
            box.lock.withLock {
                if box.alive {
                    box.consecutiveAsyncFailures += 1
                }
            }
            return
        }
        guard let sampleBuffer, CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }
        let alive = box.lock.withLock { box.alive }
        guard alive else { return }
        TailscaleRemoteH264Encoder.handleEncodedSampleBuffer(sampleBuffer, ctx: ctx, box: box)
    }

    private static func handleEncodedSampleBuffer(_ sampleBuffer: CMSampleBuffer, ctx: FrameContext, box: CallbackBox) {
        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyframe = !notSync
        }

        var avcCToSend: Data?
        if isKeyframe {
            if let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
               let avcC = Self.extractAVCC(from: fmtDesc) {
                box.lock.withLock { box.cachedAVCC = avcC }
                avcCToSend = avcC
            } else {
                avcCToSend = box.lock.withLock { box.cachedAVCC }
            }
        }

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        let totalLength = CMBlockBufferGetDataLength(blockBuffer)
        guard totalLength > 0 else { return }
        var payload = Data(count: totalLength)
        let copyStatus: OSStatus = payload.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: totalLength,
                destination: base
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return }

        let stillAlive: Bool = box.lock.withLock {
            guard box.alive else { return false }
            box.consecutiveAsyncFailures = 0
            return true
        }
        guard stillAlive else { return }
        box.onEncoded(ctx.sequence, ctx.width, ctx.height, ctx.timestampMs, isKeyframe, avcCToSend, payload)
    }

    private static func extractAVCC(from fmtDesc: CMFormatDescription) -> Data? {
        var spsPtr: UnsafePointer<UInt8>?
        var spsSize = 0
        var ppsPtr: UnsafePointer<UInt8>?
        var ppsSize = 0
        var paramCount = 0
        let s1 = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            fmtDesc, parameterSetIndex: 0,
            parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsSize,
            parameterSetCountOut: &paramCount, nalUnitHeaderLengthOut: nil
        )
        let s2 = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            fmtDesc, parameterSetIndex: 1,
            parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsSize,
            parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
        )
        guard s1 == noErr, s2 == noErr, let spsPtr, let ppsPtr, spsSize >= 4, ppsSize >= 1 else {
            return nil
        }
        let sps = Data(bytes: spsPtr, count: spsSize)
        let pps = Data(bytes: ppsPtr, count: ppsSize)
        return TailscaleRemoteH264Codec.buildAVCCDescription(sps: sps, pps: pps)
    }
}

/// Loads or refreshes a trusted Tailscale Let's Encrypt certificate (`*.ts.net`) for HTTPS/WSS
/// Remote Desktop sessions so browsers enter a real `SecureContext` (unlocking WebCodecs 60-120fps
/// hardware H.264, `navigator.clipboard`, and WakeLock) with ZERO macOS Keychain prompts.
enum TailscaleRemoteTLSManager {
    final class LoadedIdentity {
        let domain: String
        let nwIdentity: sec_identity_t
        private var ephemeralKeychain: SecKeychain?
        private let ephemeralKeychainURL: URL

        init(domain: String, nwIdentity: sec_identity_t, ephemeralKeychain: SecKeychain, ephemeralKeychainURL: URL) {
            self.domain = domain
            self.nwIdentity = nwIdentity
            self.ephemeralKeychain = ephemeralKeychain
            self.ephemeralKeychainURL = ephemeralKeychainURL
        }

        deinit {
            if let kc = ephemeralKeychain {
                SecKeychainDelete(kc)
                ephemeralKeychain = nil
            }
            try? FileManager.default.removeItem(at: ephemeralKeychainURL)
        }
    }

    private static var certsDirectoryURL: URL {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSup
            .appendingPathComponent("MacSuite", isDirectory: true)
            .appendingPathComponent("remote-certs", isDirectory: true)
    }

    /// Resolves this Mac's Tailscale MagicDNS cert domain (if HTTPS certificates are enabled on the tailnet),
    /// refreshes cached PEM files if older than 30 days, and imports an ephemeral PKCS#12 into an isolated
    /// per-session keychain (NEVER touching login.keychain-db -> ZERO macOS Keychain prompts).
    static func loadTailscaleTLSIdentitySync() -> LoadedIdentity? {
        guard let tsBin = TailscaleDiscovery.findBinary() else { return nil }
        let statusRes = BoundedProcessRunner.run(tsBin, ["status", "--json"], timeout: 3.0, maxOutputBytes: 512 * 1024)
        guard statusRes.status == 0,
              let domain = TailscaleRemoteCertSupport.extractCertDomain(fromStatusJSON: statusRes.output) else {
            return nil
        }

        let dir = certsDirectoryURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        } catch {
            return nil
        }

        // Remove any leftover ephemeral session keychains from an unexpected termination.
        if let existing = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in existing where item.lastPathComponent.hasPrefix("session-") || item.lastPathComponent.hasPrefix("tmp-") {
                try? fm.removeItem(at: item)
            }
        }

        let certURL = dir.appendingPathComponent("\(domain).crt", isDirectory: false)
        let keyURL = dir.appendingPathComponent("\(domain).key", isDirectory: false)

        let needsFetch: Bool = {
            guard fm.fileExists(atPath: certURL.path), fm.fileExists(atPath: keyURL.path),
                  let attrs = try? fm.attributesOfItem(atPath: certURL.path),
                  let mod = attrs[.modificationDate] as? Date else {
                return true
            }
            return Date().timeIntervalSince(mod) > (30.0 * 86_400.0)
        }()

        if needsFetch {
            let certRes = BoundedProcessRunner.run(
                tsBin,
                ["cert", "--cert-file", certURL.path, "--key-file", keyURL.path, domain],
                timeout: 18.0,
                maxOutputBytes: 32 * 1024
            )
            guard certRes.status == 0 else { return nil }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: certURL.path)
        }

        guard fm.fileExists(atPath: certURL.path), fm.fileExists(atPath: keyURL.path) else {
            return nil
        }

        let ephemeralPass = TailscaleDisplaySecurity.generateSessionToken()
        let p12URL = dir.appendingPathComponent("tmp-\(UUID().uuidString).p12", isDirectory: false)
        defer { try? fm.removeItem(at: p12URL) }
        guard fm.createFile(atPath: p12URL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            return nil
        }

        // Pass ephemeral passphrase via 0600 temp file so it never appears in ps/argv.
        let passFileURL = dir.appendingPathComponent("tmp-\(UUID().uuidString).pass", isDirectory: false)
        defer { try? fm.removeItem(at: passFileURL) }
        guard fm.createFile(atPath: passFileURL.path, contents: Data(ephemeralPass.utf8), attributes: [.posixPermissions: 0o600]) else {
            return nil
        }

        let p12Res = BoundedProcessRunner.run(
            "/usr/bin/openssl",
            [
                "pkcs12", "-export",
                "-inkey", keyURL.path,
                "-in", certURL.path,
                "-out", p12URL.path,
                "-passout", "file:\(passFileURL.path)",
            ],
            timeout: 5.0,
            maxOutputBytes: 16 * 1024
        )
        guard p12Res.status == 0, let p12Data = try? Data(contentsOf: p12URL), !p12Data.isEmpty else {
            return nil
        }

        let kcURL = dir.appendingPathComponent("session-\(UUID().uuidString).keychain-db", isDirectory: false)
        var ephemeralKC: SecKeychain?
        let createStatus = ephemeralPass.withCString { cPass in
            SecKeychainCreate(kcURL.path, UInt32(ephemeralPass.utf8.count), cPass, false, nil, &ephemeralKC)
        }
        guard createStatus == errSecSuccess, let kc = ephemeralKC else {
            try? fm.removeItem(at: kcURL)
            return nil
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kcURL.path)

        var items: CFArray?
        let importStatus = SecPKCS12Import(
            p12Data as CFData,
            [
                kSecImportExportPassphrase as String: ephemeralPass,
                kSecImportExportKeychain as String: kc,
            ] as CFDictionary,
            &items
        )
        guard importStatus == errSecSuccess,
              let dictArray = items as? [[String: Any]],
              let first = dictArray.first,
              let rawIdentity = first[kSecImportItemIdentity as String] else {
            SecKeychainDelete(kc)
            try? fm.removeItem(at: kcURL)
            return nil
        }
        let secIdentity = rawIdentity as! SecIdentity
        guard let nwIdentity = sec_identity_create(secIdentity) else {
            SecKeychainDelete(kc)
            try? fm.removeItem(at: kcURL)
            return nil
        }
        return LoadedIdentity(
            domain: domain,
            nwIdentity: nwIdentity,
            ephemeralKeychain: kc,
            ephemeralKeychainURL: kcURL
        )
    }

    static func makeTLSOptions(identity: sec_identity_t) -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        return tls
    }
}
