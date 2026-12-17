// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AVFoundation
import Foundation
import os

/// 100% offline, copyright-free procedural cosmic soundscape synthesizer powered by AVAudioEngine.
/// Dynamically sonifies live NOAA RTSW solar wind velocity and Kp geomagnetic activity into
/// calm harmonic drones and gentle observatory night breeze without any external audio files.
public final class CosmicSoundscapeEngine: @unchecked Sendable {
    public static let shared = CosmicSoundscapeEngine()

    private struct SynthState {
        var enabled: Bool = false
        var volume: Float = 0.32
        var solarWindSpeed: Float = 400.0
        var kpIndex: Float = 2.0
        var sonifySolarWind: Bool = true
        var phase1: Double = 0
        var phase2: Double = 0
        var phase3: Double = 0
        var lfoPhase: Double = 0
        var pinkB0: Float = 0
        var pinkB1: Float = 0
        var pinkB2: Float = 0
        var noiseSeed: UInt32 = 0x13579BDF
        var fadeGain: Float = 0
    }

    private let lock = OSAllocatedUnfairLock(initialState: SynthState())
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var sleepTimer: Timer?

    private init() {}

    public func updateTelemetry(solarWindKmS: Double, kpIndex: Double) {
        lock.withLock { st in
            st.solarWindSpeed = Float(max(220, min(1200, solarWindKmS)))
            st.kpIndex = Float(max(0, min(9, kpIndex)))
        }
    }

    @MainActor
    public func configure(enabled: Bool, volume: Float, sonifySolarWind: Bool, sleepMinutes: Int) {
        lock.withLock { st in
            st.enabled = enabled
            st.volume = max(0, min(1, volume))
            st.sonifySolarWind = sonifySolarWind
        }

        sleepTimer?.invalidate()
        sleepTimer = nil

        if enabled {
            startEngineIfNeeded()
            if sleepMinutes > 0 {
                sleepTimer = Timer.scheduledTimer(withTimeInterval: Double(sleepMinutes) * 60.0, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        self?.stop()
                    }
                }
            }
        } else {
            stop()
        }
    }

    @MainActor
    public func stop() {
        lock.withLock { $0.enabled = false }
        engine?.stop()
        engine = nil
        sourceNode = nil
    }

    @MainActor
    private func startEngineIfNeeded() {
        guard engine == nil else { return }
        let eng = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let sr = format.sampleRate
        let stateLock = self.lock

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let left = abl[0].mData?.assumingMemoryBound(to: Float.self)
            let right = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil

            let count = Int(frameCount)
            var st = stateLock.withLock { $0 }

            let targetGain: Float = st.enabled ? st.volume : 0.0
            // Base harmonic triad shifted subtly by live solar wind velocity (55 Hz .. 74 Hz)
            let windNorm = st.sonifySolarWind ? Double((st.solarWindSpeed - 300.0) / 500.0) : 0.2
            let clampedWind = max(0.0, min(1.0, windNorm))
            let f1 = 55.0 + clampedWind * 14.0
            let f2 = f1 * 1.4983 // Pure fifth
            let f3 = f1 * 2.0000 // Octave shimmer
            let kpShimmer = st.sonifySolarWind ? (0.04 + 0.025 * Double(st.kpIndex)) : 0.05

            let inc1 = 2.0 * Double.pi * f1 / sr
            let inc2 = 2.0 * Double.pi * f2 / sr
            let inc3 = 2.0 * Double.pi * f3 / sr
            let lfoInc = 2.0 * Double.pi * 0.085 / sr

            for i in 0..<count {
                st.fadeGain += (targetGain - st.fadeGain) * 0.0005

                st.phase1 += inc1
                st.phase2 += inc2
                st.phase3 += inc3
                st.lfoPhase += lfoInc
                if st.phase1 > 6.283185307 { st.phase1 -= 6.283185307 }
                if st.phase2 > 6.283185307 { st.phase2 -= 6.283185307 }
                if st.phase3 > 6.283185307 { st.phase3 -= 6.283185307 }
                if st.lfoPhase > 6.283185307 { st.lfoPhase -= 6.283185307 }

                let breath = 0.72 + 0.28 * sin(st.lfoPhase)
                let drone = (sin(st.phase1) * 0.42 + sin(st.phase2) * 0.24 + sin(st.phase3) * kpShimmer) * breath

                // Fast xorshift32 -> soft 3-pole pink night-air breeze (zero heap allocation in render thread)
                st.noiseSeed ^= st.noiseSeed << 13
                st.noiseSeed ^= st.noiseSeed >> 17
                st.noiseSeed ^= st.noiseSeed << 5
                let white = (Float(Int32(bitPattern: st.noiseSeed)) / Float(Int32.max)) * 0.08
                st.pinkB0 = 0.997 * st.pinkB0 + white * 0.029
                st.pinkB1 = 0.985 * st.pinkB1 + white * 0.032
                st.pinkB2 = 0.950 * st.pinkB2 + white * 0.048
                let breeze = (st.pinkB0 + st.pinkB1 + st.pinkB2) * 0.45

                left?[i] = (Float(drone) + breeze) * st.fadeGain * 0.45
                right?[i] = (Float(drone * 0.96) + breeze * 1.04) * st.fadeGain * 0.45
            }

            let finalState = st
            stateLock.withLock { cur in
                cur.phase1 = finalState.phase1
                cur.phase2 = finalState.phase2
                cur.phase3 = finalState.phase3
                cur.lfoPhase = finalState.lfoPhase
                cur.pinkB0 = finalState.pinkB0
                cur.pinkB1 = finalState.pinkB1
                cur.pinkB2 = finalState.pinkB2
                cur.noiseSeed = finalState.noiseSeed
                cur.fadeGain = finalState.fadeGain
            }
            return noErr
        }

        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        do {
            try eng.start()
            self.engine = eng
            self.sourceNode = node
        } catch {
            self.engine = nil
            self.sourceNode = nil
        }
    }
}
