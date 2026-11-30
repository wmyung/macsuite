// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import Foundation

/// Concise active RAM usage note shown directly under a feature's description
/// during selection (Settings > Features and Onboarding), without heavy/moderate badges.
struct FeatureMemoryProfile: Equatable {
    let summaryKo: String
    let summaryEn: String
    /// True when the feature holds RAM caches or worker processes that MacSuite
    /// automatically releases after idle, sleep, or memory pressure.
    let autoReclaimsWhenIdle: Bool

    func summary(language: AppLanguage) -> String {
        language == .ko ? summaryKo : summaryEn
    }
}

/// Localized copy for active RAM descriptions and the idle-RAM reclamation footer.
enum FeatureResourceStrings {
    static func idleReclaimFooter(language: AppLanguage) -> String {
        if language == .ko {
            return "AI 보이스 워커와 미리보기·이미지 캐시는 일정 시간 사용하지 않거나 잠자기·메모리 부족 시 자동으로 RAM에서 회수됩니다."
        }
        return "Idle AI voice workers and preview/image caches are automatically released from RAM after inactivity, on sleep, or under macOS memory pressure."
    }

    static func autoReclaimTag(language: AppLanguage) -> String {
        language == .ko ? "미사용 시 RAM 자동 회수" : "Auto-frees RAM when idle"
    }
}

extension AppFeature {
    /// Active RAM usage note surfaced in feature descriptions for features that
    /// allocate notable memory while in use. Returns `nil` for lightweight features.
    var activeMemoryProfile: FeatureMemoryProfile? {
        switch self {
        case .aiPlaylistDJ:
            return FeatureMemoryProfile(
                summaryKo: "사용 시 RAM 약 350MB~2.5GB (로컬 보이스 AI 사용 시 · 미사용 3분 또는 정지 30초 후·잠자기·메모리 부족 시 자동 회수)",
                summaryEn: "Active RAM: ~350 MB-2.5 GB with local Voice AI (auto-frees after 3 min idle, 30s stopped, sleep, or memory pressure).",
                autoReclaimsWhenIdle: true
            )
        case .screenRecorder:
            return FeatureMemoryProfile(
                summaryKo: "녹화 시 RAM 약 150~400MB (대기 시 미사용)",
                summaryEn: "Active RAM: ~150-400 MB while recording (none when idle).",
                autoReclaimsWhenIdle: false
            )
        case .mediaTools:
            return FeatureMemoryProfile(
                summaryKo: "변환 시 RAM 약 100~300MB (대기 시 미사용)",
                summaryEn: "Active RAM: ~100-300 MB while converting media (none when idle).",
                autoReclaimsWhenIdle: false
            )
        case .cameraPreview:
            return FeatureMemoryProfile(
                summaryKo: "미리보기 창 열람 시 RAM 약 80~150MB (창을 닫으면 회수)",
                summaryEn: "Active RAM: ~80-150 MB while preview is open (released on close).",
                autoReclaimsWhenIdle: false
            )
        case .youtubeDownloader:
            return FeatureMemoryProfile(
                summaryKo: "다운로드·변환 시 RAM 약 50~150MB (대기 시 미사용)",
                summaryEn: "Active RAM: ~50-150 MB during downloads/conversions (none when idle).",
                autoReclaimsWhenIdle: false
            )
        case .switcher:
            return FeatureMemoryProfile(
                summaryKo: "사용 시 썸네일 캐시 약 64MB 목표 (5분 이상 미사용·잠자기·메모리 부족 시 자동 회수)",
                summaryEn: "Active RAM: ~64 MB thumbnail cache target (auto-frees when idle 5+ min, on sleep, or memory pressure).",
                autoReclaimsWhenIdle: true
            )
        case .dockPreview:
            return FeatureMemoryProfile(
                summaryKo: "사용 시 썸네일 캐시 약 64MB 공유 (5분 이상 미사용·잠자기·메모리 부족 시 자동 회수)",
                summaryEn: "Active RAM: shares ~64 MB thumbnail cache target on hover (auto-frees when idle 5+ min, on sleep, or memory pressure).",
                autoReclaimsWhenIdle: true
            )
        case .tailscaleFileShare:
            return FeatureMemoryProfile(
                summaryKo: "공유 세션 실행 중 RAM 약 35MB (공유 중지 시 회수)",
                summaryEn: "Active RAM: ~35 MB while a share session is running (released when sharing stops).",
                autoReclaimsWhenIdle: false
            )
        case .clipboardHistory:
            return FeatureMemoryProfile(
                summaryKo: "사용 시 이미지 캐시 약 32MB 목표 (창 닫힘 3분 후·잠자기·메모리 부족 시 자동 회수)",
                summaryEn: "Active RAM: ~32 MB image thumbnail cache target (auto-frees 3 min after closing, on sleep, or memory pressure).",
                autoReclaimsWhenIdle: true
            )
        case .notchWatch:
            return FeatureMemoryProfile(
                summaryKo: "감시 영역 활성화 시 RAM 약 15~30MB (중지 시 회수)",
                summaryEn: "Active RAM: ~15-30 MB while watching a screen region (released on stop).",
                autoReclaimsWhenIdle: false
            )
        case .wallpaper:
            return FeatureMemoryProfile(
                summaryKo: "갤러리 열람 시 썸네일 약 24MB 목표 (창 닫힘 90초 후·잠자기·메모리 부족 시 자동 회수)",
                summaryEn: "Active RAM: ~24 MB gallery thumbnail cache target (auto-frees 90s after closing, on sleep, or memory pressure).",
                autoReclaimsWhenIdle: true
            )
        case .skyObservatory:
            return FeatureMemoryProfile(
                summaryKo: "실시간 바탕화면·화면보호기 실행 중 RAM 약 120~250MB (디스플레이당 · 끄거나 잠자기·전체화면 시 자동 일시정지·해제)",
                summaryEn: "Active RAM: ~120-250 MB per display while Live Wallpaper or Screen Saver is running (released when off; auto-paused on sleep or fullscreen).",
                autoReclaimsWhenIdle: true
            )
        case .mixer:
            return FeatureMemoryProfile(
                summaryKo: "앱별 볼륨 조절 시 RAM 약 10~25MB (오디오 탭 미사용 시 최소)",
                summaryEn: "Active RAM: ~10-25 MB while routing active audio apps (minimal when idle).",
                autoReclaimsWhenIdle: false
            )
        case .notchLiveEqualizer:
            return FeatureMemoryProfile(
                summaryKo: "음악 재생 중 RAM 약 10~20MB (재생 중지 시 최소)",
                summaryEn: "Active RAM: ~10-20 MB while music is playing (minimal when idle).",
                autoReclaimsWhenIdle: false
            )
        default:
            return nil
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
