// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

/// Relative system resource impact shown when selecting features in the Feature Hub
/// and Onboarding picker so users can recognize heavy/moderate features upfront.
enum FeatureResourceTier: String, CaseIterable, Equatable {
    /// Heavy local AI models, live screen/camera capture, or heavy media transcoding.
    case high
    /// Real-time audio taps, periodic screen watching, or multi-megabyte preview caches.
    case moderate
    /// Event-driven or low-frequency lightweight utilities.
    case light

    var showsSelectionBadge: Bool {
        self != .light
    }

    var symbolName: String {
        switch self {
        case .high: return "flame.fill"
        case .moderate: return "gauge.medium"
        case .light: return "leaf"
        }
    }

    func badgeLabel(language: AppLanguage) -> String {
        switch (self, language == .ko) {
        case (.high, true): return "고부담"
        case (.high, false): return "HIGH LOAD"
        case (.moderate, true): return "중부담"
        case (.moderate, false): return "MODERATE"
        case (.light, true): return "저부담"
        case (.light, false): return "LIGHT"
        }
    }
}

/// Concise, user-facing resource profile for an `AppFeature`.
struct FeatureResourceImpact: Equatable {
    let tier: FeatureResourceTier
    let summaryKo: String
    let summaryEn: String
    /// True when the feature holds RAM caches or worker processes that MacSuite
    /// automatically unloads/reclaims after idle, sleep, or memory pressure.
    let autoReclaimsWhenIdle: Bool

    static let light = FeatureResourceImpact(
        tier: .light,
        summaryKo: "평소 RAM·CPU 부담이 매우 낮습니다.",
        summaryEn: "Minimal RAM and CPU overhead.",
        autoReclaimsWhenIdle: false
    )

    func summary(language: AppLanguage) -> String {
        language == .ko ? summaryKo : summaryEn
    }
}

/// Localized copy for resource badges and the automatic idle-RAM reclamation footer.
enum FeatureResourceStrings {
    static func idleReclaimFooter(language: AppLanguage) -> String {
        if language == .ko {
            return "고부담·중부담 기능의 AI 보이스 워커와 미리보기·이미지 캐시는 일정 시간 사용하지 않거나 잠자기·메모리 부족 시 자동으로 RAM에서 해제됩니다."
        }
        return "High and moderate load features automatically release idle AI voice workers and preview/image caches after inactivity, on sleep, or under macOS memory pressure."
    }

    static func autoReclaimTag(language: AppLanguage) -> String {
        language == .ko ? "미사용 시 RAM 자동 회수" : "Auto-frees RAM when idle"
    }
}

extension AppFeature {
    /// Resource impact profile surfaced during feature selection (Feature Hub & Onboarding).
    var resourceImpact: FeatureResourceImpact {
        switch self {
        // MARK: High load (local AI voice models, live capture/encoding, heavy transcoding)
        case .aiPlaylistDJ:
            return FeatureResourceImpact(
                tier: .high,
                summaryKo: "로컬 보이스 AI 사용 시 RAM 350MB~2.5GB · 디스크 450MB~1.8GB (미사용 3분 또는 정지 30초 후 워커 자동 언로드)",
                summaryEn: "Optional local Voice AI uses 350 MB to 2.5 GB RAM and 450 MB to 1.8 GB disk (auto-unloads after 3 min idle or 30s stopped).",
                autoReclaimsWhenIdle: true
            )
        case .screenRecorder:
            return FeatureResourceImpact(
                tier: .high,
                summaryKo: "녹화 중 CPU·GPU 15~40%+ · RAM 150~400MB 사용 (녹화하지 않을 때는 0)",
                summaryEn: "Uses 15-40%+ CPU/GPU and 150-400 MB RAM while recording (zero overhead when idle).",
                autoReclaimsWhenIdle: false
            )
        case .cameraPreview:
            return FeatureResourceImpact(
                tier: .high,
                summaryKo: "미리보기 창을 연 동안 실시간 웹캠 스트림 RAM 80~150MB · 배터리 소모 증가 (창을 닫으면 즉시 해제)",
                summaryEn: "Live camera preview uses 80-150 MB RAM and extra battery while open (released immediately on close).",
                autoReclaimsWhenIdle: false
            )
        case .youtubeDownloader:
            return FeatureResourceImpact(
                tier: .high,
                summaryKo: "다운로드·변환 실행 중 yt-dlp/ffmpeg CPU 스파이크 및 저장 파일 용량 사용 (대기 시 0)",
                summaryEn: "Spikes CPU and disk via yt-dlp/ffmpeg during downloads (zero overhead when idle).",
                autoReclaimsWhenIdle: false
            )
        case .mediaTools:
            return FeatureResourceImpact(
                tier: .high,
                summaryKo: "영상 압축·GIF 변환 실행 중 CPU·RAM 100~300MB 스파이크 (대기 시 0)",
                summaryEn: "Spikes CPU and 100-300 MB RAM while compressing video or building GIFs (zero overhead when idle).",
                autoReclaimsWhenIdle: false
            )

        // MARK: Moderate load (real-time audio taps, screen watching, multi-MB thumbnail caches, tunnel)
        case .mixer:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "앱별 볼륨 조절 시 실시간 CoreAudio 탭으로 소량 CPU(1~3%) 사용",
                summaryEn: "Uses a real-time CoreAudio process tap (~1-3% CPU) while controlling active audio apps.",
                autoReclaimsWhenIdle: false
            )
        case .notchLiveEqualizer:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "음악 재생 중 실시간 오디오 레벨 탭과 애니메이션으로 CPU·배터리 소량 증가",
                summaryEn: "Streams live audio levels and equalizer animation during playback (small CPU/battery increase).",
                autoReclaimsWhenIdle: false
            )
        case .notchWatch:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "감시 영역 활성화 시 1~2초마다 화면 변화를 캡처해 확인",
                summaryEn: "Captures the watched screen region every 1-2 seconds while a watch is active.",
                autoReclaimsWhenIdle: false
            )
        case .switcher:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "창 미리보기 썸네일 캐시 최대 64MB 사용 (5분 이상 미사용·잠자기·메모리 부족 시 자동 해제)",
                summaryEn: "Caches window thumbnails up to 64 MB RAM (auto-evicted when idle 5+ min, on sleep, or memory pressure).",
                autoReclaimsWhenIdle: true
            )
        case .dockPreview:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "Dock 호버 시 창 미리보기 캡처 · 썸네일 캐시 공유 (5분 이상 미사용·잠자기 시 자동 해제)",
                summaryEn: "Captures window previews on Dock hover sharing the 64 MB thumbnail cache (auto-evicted when idle 5+ min).",
                autoReclaimsWhenIdle: true
            )
        case .clipboardHistory:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "0.8초 클립보드 감시 + 이미지 썸네일 캐시 최대 32MB (창 닫힘 3분 후·잠자기 시 자동 해제)",
                summaryEn: "Polls clipboard every 0.8s with up to 32 MB image thumbnail cache (auto-cleared 3 min after closing panel).",
                autoReclaimsWhenIdle: true
            )
        case .wallpaper:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "갤러리 열람 시 썸네일 최대 24MB 캐시 (패널 닫힘 90초 후·잠자기 시 자동 해제)",
                summaryEn: "Caches gallery thumbnails up to 24 MB while browsing (auto-cleared 90s after closing panel).",
                autoReclaimsWhenIdle: true
            )
        case .tailscaleFileShare:
            return FeatureResourceImpact(
                tier: .moderate,
                summaryKo: "공유 세션 실행 중 로컬 서버 + cloudflared(~35MB RAM) · 다중 파일 시 임시 ZIP 사용",
                summaryEn: "Runs local HTTP server + cloudflared (~35 MB RAM) and temp ZIP staging while sharing is active.",
                autoReclaimsWhenIdle: false
            )

        // MARK: Lightweight features
        default:
            return .light
        }
    }
}

/// Pure, testable thresholds and eviction logic for automatic idle RAM reclamation.
enum IdleMemoryReclaimPolicy {
    /// Unload persistent Python AI voice worker (Supertonic-3 / OmniVoice 0.6B) after 3 minutes idle.
    static let voiceWorkerIdleSeconds: TimeInterval = 180
    /// Unload persistent Python AI voice worker 30 seconds after explicit playback stop.
    static let voiceWorkerStoppedGraceSeconds: TimeInterval = 30
    /// Evict untouched Switcher / Dock Preview window thumbnails after 5 minutes idle.
    static let windowPreviewIdleSeconds: TimeInterval = 300
    /// Clear decoded Clipboard History image thumbnails 3 minutes after panel closes.
    static let clipboardImageCacheIdleSeconds: TimeInterval = 180
    /// Clear Wallpaper gallery thumbnails 90 seconds after gallery closes.
    static let wallpaperThumbCacheIdleSeconds: TimeInterval = 90
    /// Periodic low-frequency idle sweep cadence (12 wakeups/hour, ~0% CPU).
    static let periodicSweepIntervalSeconds: TimeInterval = 300
    static let periodicSweepToleranceSeconds: TimeInterval = 60

    static func shouldReclaim(
        lastActivityUptime: TimeInterval,
        nowUptime: TimeInterval,
        idleThreshold: TimeInterval,
        isActivelyInUse: Bool
    ) -> Bool {
        guard !isActivelyInUse, lastActivityUptime > 0, idleThreshold > 0 else { return false }
        let elapsed = nowUptime - lastActivityUptime
        return elapsed.isFinite && elapsed >= idleThreshold
    }

    static func staleWindowIDs(
        lastTouched: [CGWindowID: TimeInterval],
        nowUptime: TimeInterval,
        maxAge: TimeInterval = windowPreviewIdleSeconds
    ) -> [CGWindowID] {
        guard maxAge > 0 else { return Array(lastTouched.keys) }
        return lastTouched.compactMap { id, touched in
            let age = nowUptime - touched
            return (age.isFinite && age >= maxAge) ? id : nil
        }
    }
}
