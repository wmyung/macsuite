// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Accelerate
import AVFoundation
import Foundation

enum WinampRepeatMode: String, CaseIterable, Identifiable, Codable {
    case off
    case all
    case one

    var id: String { rawValue }

    var next: WinampRepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    func label(korean: Bool) -> String {
        switch self {
        case .off: return korean ? "반복 끔" : "Repeat Off"
        case .all: return korean ? "전체 반복" : "Repeat All"
        case .one: return korean ? "한 곡 반복" : "Repeat One"
        }
    }
}

enum WinampEQPreset: String, CaseIterable, Identifiable, Codable {
    case flat
    case rock
    case pop
    case jazz
    case classical
    case bassBoost
    case vocal
    case club
    case techno
    case soft
    case laptop
    case custom

    var id: String { rawValue }

    /// Standard classic 10-band center frequencies (Hz).
    static let bandFrequencies: [Float] = [
        60, 170, 310, 600, 1_000, 3_000, 6_000, 12_000, 14_000, 16_000,
    ]

    static let bandLabels: [String] = [
        "60", "170", "310", "600", "1K", "3K", "6K", "12K", "14K", "16K",
    ]

    /// Default 10-band gain values in dB (`-12.0 ... +12.0`).
    var bandGains: [Float] {
        switch self {
        case .flat, .custom: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .rock:          return [5, 3, -3, -5, -2, 2, 5, 6, 6, 6]
        case .pop:           return [-1, 3, 4, 4, 3, 0, -1, -1, -1, -1]
        case .jazz:          return [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]
        case .classical:     return [0, 0, 0, 0, 0, 0, -4, -4, -4, -6]
        case .bassBoost:     return [7, 6, 4, 2, 0, 0, 0, 0, 0, 0]
        case .vocal:         return [-2, -2, 0, 3, 5, 4, 2, 0, -1, -2]
        case .club:          return [0, 0, 4, 3, 3, 3, 2, 0, 0, 0]
        case .techno:        return [5, 4, 0, -3, -2, 0, 5, 6, 6, 5]
        case .soft:          return [3, 1, 0, -1, 0, 2, 5, 6, 7, 7]
        case .laptop:        return [3, 6, 3, -2, -1, 1, 3, 5, 7, 8]
        }
    }

    func label(korean: Bool) -> String {
        switch self {
        case .flat: return korean ? "플랫 (기본)" : "Flat"
        case .rock: return "Rock"
        case .pop: return "Pop"
        case .jazz: return "Jazz"
        case .classical: return "Classical"
        case .bassBoost: return korean ? "베이스 부스트" : "Bass Boost"
        case .vocal: return korean ? "보컬 강조" : "Vocal"
        case .club: return "Club"
        case .techno: return "Techno"
        case .soft: return "Soft"
        case .laptop: return korean ? "노트북 스피커" : "Laptop Speakers"
        case .custom: return korean ? "사용자 지정" : "Custom"
        }
    }
}

struct WinampTrackItem: Identifiable, Codable, Equatable {
    let id: UUID
    let path: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var bitrateKbps: Int
    var sampleRateHz: Int
    var channelCount: Int

    var url: URL { URL(fileURLWithPath: path) }

    var displayTitle: String {
        if !artist.isEmpty && !title.isEmpty {
            return "\(artist) - \(title)"
        }
        if !title.isEmpty { return title }
        return url.deletingPathExtension().lastPathComponent
    }
}

/// Pure, testable playlist navigation, M3U/M3U8 parsing, formatting, and EQ helpers for Classic Audio Deck.
enum WinampPlayerSupport {
    static let supportedAudioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "caf", "alac", "mp4",
    ]

    static func isSupportedAudioURL(_ url: URL) -> Bool {
        supportedAudioExtensions.contains(url.pathExtension.lowercased())
    }

    static func clampGainDB(_ value: Float) -> Float {
        max(-12.0, min(12.0, value.isFinite ? value : 0.0))
    }

    static func clampBalance(_ value: Float) -> Float {
        max(-1.0, min(1.0, value.isFinite ? value : 0.0))
    }

    static func clampVolume(_ value: Float) -> Float {
        max(0.0, min(1.0, value.isFinite ? value : 0.8))
    }

    static func formatClock(_ seconds: TimeInterval, remaining: Bool = false) -> String {
        guard seconds.isFinite else { return "00:00" }
        let clamped = max(0, Int(seconds.rounded(.down)))
        let mins = clamped / 60
        let secs = clamped % 60
        let prefix = remaining ? "-" : ""
        return String(format: "%@%02d:%02d", prefix, min(999, mins), secs)
    }

    static func marqueeText(track: WinampTrackItem?, index: Int?, total: Int) -> String {
        guard let track else {
            return "CLASSIC AUDIO DECK  ***  DROP MP3 / FLAC / FOLDER TO PLAY  ***  "
        }
        let num = (index ?? 0) + 1
        let dur = formatClock(track.duration)
        return "\(num). \(track.displayTitle) (\(dur))  ***  "
    }

    /// Computes next track index honoring repeat mode and shuffle flag.
    static func nextTrackIndex(
        currentIndex: Int?,
        count: Int,
        repeatMode: WinampRepeatMode,
        shuffle: Bool,
        manualSkip: Bool,
        randomIndex: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> Int? {
        guard count > 0 else { return nil }
        guard let current = currentIndex, current >= 0, current < count else {
            return 0
        }
        if !manualSkip && repeatMode == .one {
            return current
        }
        if shuffle && count > 1 {
            for _ in 0..<6 {
                let candidate = randomIndex(count)
                if candidate != current && candidate >= 0 && candidate < count {
                    return candidate
                }
            }
            return (current + 1) % count
        }
        let next = current + 1
        if next < count {
            return next
        }
        return (repeatMode == .all || (manualSkip && repeatMode == .one)) ? 0 : nil
    }

    static func previousTrackIndex(
        currentIndex: Int?,
        count: Int,
        repeatMode: WinampRepeatMode
    ) -> Int? {
        guard count > 0 else { return nil }
        guard let current = currentIndex, current >= 0, current < count else {
            return 0
        }
        if current > 0 {
            return current - 1
        }
        return repeatMode == .all ? (count - 1) : 0
    }

    /// Parses an M3U / M3U8 playlist resolving relative paths safely against the playlist folder.
    static func parseM3U(_ text: String, baseDirectory: URL) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.contains("\0") { continue }
            // Ignore remote HTTP/RTSP streams; Classic Audio Deck plays local audio files cleanly.
            let lower = line.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("rtsp://") {
                continue
            }
            let url: URL
            if lower.hasPrefix("file://"), let parsed = URL(string: line), parsed.isFileURL {
                url = parsed.standardizedFileURL
            } else if line.hasPrefix("/") {
                url = URL(fileURLWithPath: line).standardizedFileURL
            } else {
                url = baseDirectory.appendingPathComponent(line).standardizedFileURL
            }
            if isSupportedAudioURL(url) && seen.insert(url.path).inserted {
                result.append(url)
            }
        }
        return result
    }

    /// Exports tracks to a standard `#EXTM3U` UTF-8 playlist file.
    static func exportM3U8(tracks: [WinampTrackItem]) -> String {
        var lines: [String] = ["#EXTM3U"]
        for t in tracks {
            let secs = max(0, Int(t.duration.rounded()))
            lines.append("#EXTINF:\(secs),\(t.displayTitle)")
            lines.append(t.path)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Reconnects `playerNode -> eqNode -> mainMixerNode` with matching formats so `AVAudioUnitEQ`
    /// never fails with `kAudioUnitErr_FormatNotSupported (-10868)` on mono or non-48 kHz tracks,
    /// while `mainMixerNode` handles sample-rate conversion and mono-to-stereo upmixing.
    static func reconnectAudioGraph(
        engine: AVAudioEngine,
        playerNode: AVAudioPlayerNode,
        eqNode: AVAudioUnitEQ,
        format: AVAudioFormat?,
        volume: Float,
        balance: Float,
        eqEnabled: Bool,
        eqPreampDB: Float,
        eqBandGains: [Float]
    ) {
        engine.reset()
        engine.disconnectNodeInput(eqNode)
        engine.disconnectNodeInput(engine.mainMixerNode)
        if let format, format.channelCount > 2 {
            // Multi-channel (>2ch) files bypass the stereo/mono EQ directly into the mixer.
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
        } else {
            engine.connect(playerNode, to: eqNode, format: format)
            engine.connect(eqNode, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = clampVolume(volume)
        playerNode.pan = clampBalance(balance)
        applyEQParameters(
            eqNode: eqNode,
            eqEnabled: eqEnabled,
            eqPreampDB: eqPreampDB,
            eqBandGains: eqBandGains,
            sampleRate: format?.sampleRate ?? 44_100
        )
        engine.prepare()
    }

    /// Applies 10-band EQ gains and bypasses any band above Nyquist (`sampleRate * 0.48`).
    static func applyEQParameters(
        eqNode: AVAudioUnitEQ,
        eqEnabled: Bool,
        eqPreampDB: Float,
        eqBandGains: [Float],
        sampleRate: Double
    ) {
        let sr = sampleRate > 0 ? sampleRate : 44_100
        let nyquistGuard = Float(sr) * 0.48
        eqNode.bypass = !eqEnabled
        eqNode.globalGain = eqEnabled ? clampGainDB(eqPreampDB) : 0
        for idx in 0..<min(eqNode.bands.count, eqBandGains.count) {
            let band = eqNode.bands[idx]
            band.gain = clampGainDB(eqBandGains[idx])
            band.bypass = (band.frequency >= nyquistGuard)
        }
    }
}

/// Zero-allocation realtime 20-bar FFT spectrum analyzer using Accelerate `vDSP_DFT`.
/// Pre-allocates all FFT setups, Hann window, and scratch buffers once in `init`.
final class WinampSpectrumProcessor {
    static let bandCount = 20
    static let fftSize = 512

    private let dftSetup: vDSP_DFT_Setup?
    private var hannWindow: [Float]
    private var realIn: [Float]
    private var imagIn: [Float]
    private var realOut: [Float]
    private var imagOut: [Float]
    private var magnitudes: [Float]
    private let binRanges: [(Int, Int)]

    private var smoothedBars: [Float]
    private var peakHolds: [Float]
    private var peakVelocities: [Float]

    init() {
        let n = Self.fftSize
        self.dftSetup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD)
        self.hannWindow = [Float](repeating: 0, count: n)
        vDSP_hann_window(&self.hannWindow, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        self.realIn = [Float](repeating: 0, count: n)
        self.imagIn = [Float](repeating: 0, count: n)
        self.realOut = [Float](repeating: 0, count: n)
        self.imagOut = [Float](repeating: 0, count: n)
        self.magnitudes = [Float](repeating: 0, count: n / 2)
        self.smoothedBars = [Float](repeating: 0, count: Self.bandCount)
        self.peakHolds = [Float](repeating: 0, count: Self.bandCount)
        self.peakVelocities = [Float](repeating: 0, count: Self.bandCount)

        // Log-spaced frequency bin edges from bin 1..255 across 20 classic analyzer bars.
        var ranges: [(Int, Int)] = []
        let maxBin = Double(n / 2 - 1)
        for i in 0..<Self.bandCount {
            let f0 = pow(maxBin, Double(i) / Double(Self.bandCount))
            let f1 = pow(maxBin, Double(i + 1) / Double(Self.bandCount))
            let lo = max(1, min(n / 2 - 1, Int(floor(f0))))
            let hi = max(lo, min(n / 2 - 1, Int(ceil(f1))))
            ranges.append((lo, hi))
        }
        self.binRanges = ranges
    }

    deinit {
        if let setup = dftSetup {
            vDSP_DFT_DestroySetup(setup)
        }
    }

    /// Processes PCM mono samples in-place with zero heap allocations and outputs 20 normalized bars + peaks.
    func process(samples: UnsafePointer<Float>, count: Int, outBars: inout [Float], outPeaks: inout [Float]) {
        guard let setup = dftSetup, count > 0 else { return }
        let n = Self.fftSize
        let copyCount = min(n, count)
        for i in 0..<copyCount {
            realIn[i] = samples[i] * hannWindow[i]
        }
        if copyCount < n {
            for i in copyCount..<n { realIn[i] = 0 }
        }
        for i in 0..<n { imagIn[i] = 0 }

        vDSP_DFT_Execute(setup, realIn, imagIn, &realOut, &imagOut)

        let half = n / 2
        let scale: Float = 1.0 / Float(n)
        for k in 0..<half {
            let re = realOut[k]
            let im = imagOut[k]
            magnitudes[k] = sqrtf(re * re + im * im) * scale
        }

        for b in 0..<Self.bandCount {
            let (lo, hi) = binRanges[b]
            var peakMag: Float = 0
            for k in lo...hi {
                if magnitudes[k] > peakMag { peakMag = magnitudes[k] }
            }
            // Convert linear magnitude to perceptual dB scale (-58 dB .. -4 dB -> 0 .. 1).
            let db = 20.0 * log10f(max(peakMag, 1e-6))
            let normalized = max(0.0, min(1.0, (db + 58.0) / 54.0))

            if normalized >= smoothedBars[b] {
                smoothedBars[b] = normalized
            } else {
                smoothedBars[b] = max(0.0, smoothedBars[b] - 0.08)
            }

            if smoothedBars[b] >= peakHolds[b] {
                peakHolds[b] = smoothedBars[b]
                peakVelocities[b] = 0.0
            } else {
                peakVelocities[b] += 0.006
                peakHolds[b] = max(smoothedBars[b], peakHolds[b] - peakVelocities[b])
            }
            if b < outBars.count { outBars[b] = smoothedBars[b] }
            if b < outPeaks.count { outPeaks[b] = peakHolds[b] }
        }
    }

    func reset() {
        for i in 0..<Self.bandCount {
            smoothedBars[i] = 0
            peakHolds[i] = 0
            peakVelocities[i] = 0
        }
    }
}
