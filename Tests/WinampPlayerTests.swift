// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AVFoundation
import Foundation

enum WinampPlayerTests {
    static func run(_ suite: TestSuite) {
        // 1. 10-band EQ presets, frequency centers, and gain/volume/balance clamping
        suite.expect(WinampEQPreset.bandFrequencies.count == 10 && WinampEQPreset.bandLabels.count == 10,
                     "Classic Audio Deck EQ defines all 10 classic frequency bands")
        for preset in WinampEQPreset.allCases {
            suite.expect(preset.bandGains.count == 10
                         && preset.bandGains.allSatisfy { $0 >= -12.0 && $0 <= 12.0 },
                         "EQ preset \(preset.rawValue) has 10 bounded dB gains")
        }
        suite.expect(WinampPlayerSupport.clampGainDB(99) == 12.0
                     && WinampPlayerSupport.clampGainDB(-99) == -12.0
                     && WinampPlayerSupport.clampGainDB(.nan) == 0.0,
                     "clampGainDB safely clamps out-of-range and NaN values")
        suite.expect(WinampPlayerSupport.clampVolume(2.0) == 1.0
                     && WinampPlayerSupport.clampVolume(-1.0) == 0.0
                     && WinampPlayerSupport.clampBalance(-5.0) == -1.0
                     && WinampPlayerSupport.clampBalance(5.0) == 1.0,
                     "clampVolume and clampBalance bound slider inputs")

        // 2. Clock & marquee formatting
        suite.expect(WinampPlayerSupport.formatClock(0) == "00:00"
                     && WinampPlayerSupport.formatClock(195) == "03:15"
                     && WinampPlayerSupport.formatClock(65, remaining: true) == "-01:05"
                     && WinampPlayerSupport.formatClock(.infinity) == "00:00",
                     "formatClock renders elapsed, remaining, and non-finite durations cleanly")

        let track = WinampTrackItem(
            id: UUID(),
            path: "/Music/track1.mp3",
            title: "Midnight Groove",
            artist: "Retro Synth",
            album: "1998",
            duration: 210,
            bitrateKbps: 320,
            sampleRateHz: 44100,
            channelCount: 2
        )
        let marquee = WinampPlayerSupport.marqueeText(track: track, index: 0, total: 3)
        suite.expect(marquee.contains("1. Retro Synth - Midnight Groove (03:30)"),
                     "marqueeText formats numbered artist-title-duration readout")

        // 3. Playlist navigation (repeat off/all/one + shuffle)
        suite.expect(WinampPlayerSupport.nextTrackIndex(currentIndex: 1, count: 3, repeatMode: .one, shuffle: false, manualSkip: false) == 1,
                     "repeat-one auto-advance stays on current track")
        suite.expect(WinampPlayerSupport.nextTrackIndex(currentIndex: 1, count: 3, repeatMode: .one, shuffle: false, manualSkip: true) == 2,
                     "manual next button advances even during repeat-one")
        suite.expect(WinampPlayerSupport.nextTrackIndex(currentIndex: 2, count: 3, repeatMode: .off, shuffle: false, manualSkip: false) == nil,
                     "repeat-off stops at end of playlist")
        suite.expect(WinampPlayerSupport.nextTrackIndex(currentIndex: 2, count: 3, repeatMode: .all, shuffle: false, manualSkip: false) == 0,
                     "repeat-all wraps to track 0")
        suite.expect(WinampPlayerSupport.nextTrackIndex(currentIndex: 1, count: 4, repeatMode: .all, shuffle: true, manualSkip: true, randomIndex: { _ in 3 }) == 3,
                     "shuffle picks a different valid index")
        suite.expect(WinampPlayerSupport.previousTrackIndex(currentIndex: 0, count: 4, repeatMode: .all) == 3
                     && WinampPlayerSupport.previousTrackIndex(currentIndex: 0, count: 4, repeatMode: .off) == 0,
                     "previousTrackIndex wraps only in repeat-all mode")

        // 4. M3U/M3U8 parsing & export (accepts local audio, rejects remote URLs & unsupported types)
        let baseDir = URL(fileURLWithPath: "/Users/test/Music", isDirectory: true)
        let m3u = """
        #EXTM3U
        #EXTINF:210,Retro Synth - Midnight Groove
        sub/song1.mp3
        /Users/test/Music/song2.flac
        https://evil.example/stream.mp3
        file:///Users/test/Music/song3.m4a
        /Users/test/Music/readme.txt
        sub/song1.mp3
        """
        let parsed = WinampPlayerSupport.parseM3U(m3u, baseDirectory: baseDir)
        suite.expect(parsed.count == 3
                     && parsed[0].path == "/Users/test/Music/sub/song1.mp3"
                     && parsed[1].path == "/Users/test/Music/song2.flac"
                     && parsed[2].path == "/Users/test/Music/song3.m4a",
                     "parseM3U resolves local audio paths, deduplicates, and ignores remote streams & non-audio files")

        let exported = WinampPlayerSupport.exportM3U8(tracks: [track])
        suite.expect(exported.hasPrefix("#EXTM3U\n")
                     && exported.contains("#EXTINF:210,Retro Synth - Midnight Groove")
                     && exported.contains("/Music/track1.mp3"),
                     "exportM3U8 emits valid #EXTM3U playlist entries")

        // 5. Real Accelerate vDSP 20-bar FFT spectrum processor test on a 1 kHz sine wave
        let processor = WinampSpectrumProcessor()
        let sampleCount = WinampSpectrumProcessor.fftSize
        var sineWave = [Float](repeating: 0, count: sampleCount)
        let sampleRate: Float = 44_100
        let freq: Float = 1_000
        for i in 0..<sampleCount {
            sineWave[i] = 0.8 * sinf(2.0 * Float.pi * freq * Float(i) / sampleRate)
        }
        var bars = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
        var peaks = [Float](repeating: 0, count: WinampSpectrumProcessor.bandCount)
        sineWave.withUnsafeBufferPointer { buf in
            processor.process(samples: buf.baseAddress!, count: buf.count, outBars: &bars, outPeaks: &peaks)
        }
        let maxBar = bars.max() ?? 0
        let maxPeak = peaks.max() ?? 0
        suite.expect(bars.count == 20 && peaks.count == 20
                     && maxBar > 0.25 && maxPeak >= maxBar
                     && bars.allSatisfy { $0 >= 0 && $0 <= 1.0 && $0.isFinite },
                     "WinampSpectrumProcessor detects 1 kHz sine wave energy across 20 bounded bars with peak hold")

        // 6. Localization & machine-local backup guards
        for lang in AppLanguage.allCases {
            let s = FeatureStrings.winampPlayer(lang)
            suite.expect(!s.pageTitle.isEmpty && !s.playerSection.isEmpty && !s.equalizerSection.isEmpty,
                         "WinampPlayerStrings localized cleanly for \(lang.rawValue)")
        }
        suite.expect(SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.winampSavedPlaylist)
                     && SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.winampWindowX)
                     && SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.winampWindowY),
                     "machine-local Classic Audio Deck playlist & window coordinates stay out of portable backups")

        // 7. Regression guard: production WinampPlayerSupport.reconnectAudioGraph renders mono 44.1 kHz,
        // stereo 22.05 kHz, mono 16 kHz, and stereo 48 kHz cleanly across a SINGLE reused AVAudioEngine
        // into 48 kHz stereo output (verifying BOTH Left & Right channels) without CoreAudio -10868.
        let sharedEngine = AVAudioEngine()
        let sharedPlayer = AVAudioPlayerNode()
        let sharedEQ = AVAudioUnitEQ(numberOfBands: WinampEQPreset.bandFrequencies.count)
        sharedEngine.attach(sharedPlayer)
        sharedEngine.attach(sharedEQ)
        for (i, freq) in WinampEQPreset.bandFrequencies.enumerated() {
            sharedEQ.bands[i].filterType = .parametric
            sharedEQ.bands[i].frequency = freq
            sharedEQ.bands[i].bandwidth = 1.0
        }
        let outFmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let manualModeOK = (try? sharedEngine.enableManualRenderingMode(.offline, format: outFmt, maximumFrameCount: 2048)) != nil
        suite.expect(manualModeOK, "shared AVAudioEngine enables offline manual rendering mode cleanly")

        let formatCases: [(String, Double, AVAudioChannelCount)] = [
            ("mono-44.1k", 44_100, 1),
            ("stereo-22.05k", 22_050, 2),
            ("mono-16k", 16_000, 1),
            ("stereo-48k", 48_000, 2),
        ]
        for (label, sr, ch) in formatCases {
            var renderOK = false
            do {
                sharedPlayer.stop()
                if sharedEngine.isRunning { sharedEngine.stop() }
                let srcFmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: ch)!
                WinampPlayerSupport.reconnectAudioGraph(
                    engine: sharedEngine,
                    playerNode: sharedPlayer,
                    eqNode: sharedEQ,
                    format: srcFmt,
                    volume: 0.85,
                    balance: 0.0,
                    eqEnabled: true,
                    eqPreampDB: 0.0,
                    eqBandGains: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0]
                )
                try sharedEngine.start()

                let frames = AVAudioFrameCount(sr * 0.25)
                let srcBuf = AVAudioPCMBuffer(pcmFormat: srcFmt, frameCapacity: frames)!
                srcBuf.frameLength = frames
                if let chData = srcBuf.floatChannelData {
                    for c in 0..<Int(ch) {
                        for i in 0..<Int(frames) {
                            chData[c][i] = 0.5 * sinf(2.0 * Float.pi * 440.0 * Float(i) / Float(sr))
                        }
                    }
                }
                sharedPlayer.scheduleBuffer(srcBuf, at: nil, options: [], completionHandler: nil)
                sharedPlayer.play()

                let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 2048)!
                var leftPeak: Float = 0
                var rightPeak: Float = 0
                for _ in 0..<6 {
                    if (try? sharedEngine.renderOffline(2048, to: outBuf)) == .success, let outCh = outBuf.floatChannelData {
                        for i in 0..<Int(outBuf.frameLength) {
                            leftPeak = max(leftPeak, abs(outCh[0][i]))
                            rightPeak = max(rightPeak, abs(outCh[1][i]))
                        }
                    }
                }
                renderOK = leftPeak > 0.1 && rightPeak > 0.1
            } catch {
                renderOK = false
            }
            suite.expect(renderOK, "production reconnectAudioGraph renders \(label) cleanly on BOTH L/R stereo channels")
        }
        sharedPlayer.stop()
        sharedEngine.stop()
    }
}
