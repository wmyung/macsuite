// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for Auto Screen Lock & Lock-Screen Brightness Zeroing.
struct ScreenLockDimmingStrings {
    let cardTitle: String
    let autoLockToggle: String
    let autoLockCaption: String
    let autoLockTimeoutLabel: String
    let lockDimToggle: String
    let lockDimCaption: String
    let lockDimDelayLabel: String
    let restoreModeLabel: String
    let restoreModeAuto: String
    let restoreModeManual: String
    let restoreModeAutoCaption: String
    let restoreModeManualCaption: String
    let restoreNowButton: String
    let delayImmediate: String
    let statusDimmed: String

    func autoLockTimeoutTitle(_ timeout: AutoScreenLockTimeout, language: AppLanguage) -> String {
        let secs = timeout.rawValue
        if language == .ko {
            if secs >= 3600 { return "\(secs / 3600)시간" }
            return "\(secs / 60)분"
        }
        if secs >= 3600 {
            let h = secs / 3600
            return h == 1 ? "1 hour" : "\(h) hours"
        }
        let m = secs / 60
        return m == 1 ? "1 min" : "\(m) min"
    }

    func lockDimDelayTitle(_ delay: LockScreenDimDelay, language: AppLanguage) -> String {
        if delay == .immediate { return delayImmediate }
        let secs = delay.rawValue
        if language == .ko {
            if secs >= 3600 { return "\(secs / 3600)시간" }
            if secs >= 60 { return "\(secs / 60)분" }
            return "\(secs)초"
        }
        if secs >= 3600 {
            let h = secs / 3600
            return h == 1 ? "1 hour" : "\(h) hours"
        }
        if secs >= 60 {
            let m = secs / 60
            return m == 1 ? "1 min" : "\(m) min"
        }
        return "\(secs) sec"
    }
}

extension FeatureStrings {
    static func screenLockDimming(_ language: AppLanguage) -> ScreenLockDimmingStrings {
        if language == .ko {
            return ScreenLockDimmingStrings(
                cardTitle: "자동 화면 잠금 및 잠금 후 밝기 제어",
                autoLockToggle: "일정 시간 후 자동 화면 잠금",
                autoLockCaption: "키보드와 마우스 입력이 설정된 시간 동안 없으면 화면을 자동으로 잠급니다. 화면 녹화나 청소 모드 중에는 잠그지 않습니다.",
                autoLockTimeoutLabel: "자동 잠금 대기 시간",
                lockDimToggle: "화면 잠금 후 밝기 0%로 낮추기",
                lockDimCaption: "화면이 잠긴 뒤 설정된 시간이 지나면 연결된 디스플레이의 밝기를 0%로 낮춥니다. 수동 잠금(⌘⌃Q)에도 동일하게 작동합니다.",
                lockDimDelayLabel: "잠금 후 밝기 0% 대기 시간",
                restoreModeLabel: "밝기 다시 켜기 방식",
                restoreModeAuto: "깨면 자동 복원",
                restoreModeManual: "사람이 직접 켜기 (수동)",
                restoreModeAutoCaption: "마우스를 움직이거나 키를 누르거나 잠금을 해제하면 이전 밝기로 자동으로 돌아옵니다. 잠금을 풀지 않고 다시 자리를 비우면 설정된 시간 뒤 다시 0%로 낮춥니다.",
                restoreModeManualCaption: "화면을 깨우거나 잠금을 해제해도 밝기를 자동으로 올리지 않습니다. 키보드 밝기 키나 제어 센터, MacSuite 슬라이더로 직접 밝기를 켜세요.",
                restoreNowButton: "지금 밝기 복원",
                delayImmediate: "즉시",
                statusDimmed: "잠금 화면 밝기가 0%로 낮아져 있습니다."
            )
        }
        return ScreenLockDimmingStrings(
            cardTitle: "Auto Screen Lock & Lock-Screen Dimming",
            autoLockToggle: "Auto-lock screen after inactivity",
            autoLockCaption: "Automatically locks your Mac after the selected idle period. Skipped while recording or in Cleaning Mode.",
            autoLockTimeoutLabel: "Lock screen after",
            lockDimToggle: "Dim screen brightness to 0% while locked",
            lockDimCaption: "Lowers display brightness to zero when the screen stays locked for the selected time. Works with both automatic and manual locks (⌘⌃Q).",
            lockDimDelayLabel: "Dim after locking",
            restoreModeLabel: "Restore brightness",
            restoreModeAuto: "Auto restore on wake",
            restoreModeManual: "Manual (turn on yourself)",
            restoreModeAutoCaption: "Automatically restores your previous brightness when you move the mouse, press a key, wake the display, or unlock. If left locked again, brightness dims back to zero after the delay.",
            restoreModeManualCaption: "Keeps brightness at zero when waking or unlocking so you can raise it yourself using the brightness keys, Control Center, or MacSuite’s brightness slider.",
            restoreNowButton: "Restore Brightness Now",
            delayImmediate: "Immediately",
            statusDimmed: "Lock-screen brightness is currently dimmed to 0%."
        )
    }
}
