// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct AppLockStrings {
    let pageTitle: String
    let subtitle: String
    let hubDescription: String

    let masterSection: String
    let enableToggle: String
    let enableCaption: String
    let lockAllNowButton: String
    let lockAllShortcutLabel: String
    let lockAllShortcutCaption: String
    let shortcutConflictNote: String

    let authCapabilityTouchID: String
    let authCapabilityWatchOrPassword: String
    let authCapabilityPasswordOnly: String
    let authCapabilityUnavailable: String

    let lockedAppsSection: String
    let addAppButton: String
    let quickAddLabel: String
    let emptyAppsMessage: String
    let statusLockedBadge: String
    let statusUnlockedBadge: String
    let lockSingleAppTooltip: String
    let removeAppTooltip: String
    let appNotLockableError: String

    let policySection: String
    let relockPolicyLabel: String
    let policyOnQuit: String
    let policyImmediate: String
    let policyAfterMinutes: String
    let delayMinutesLabel: String
    let minutesSuffix: String
    let relockOnSleepToggle: String
    let relockOnSleepCaption: String
    let hideAppWhileLockedToggle: String
    let hideAppWhileLockedCaption: String
    let autoPromptToggle: String
    let autoPromptCaption: String
    let protectSettingsToggle: String
    let protectSettingsCaption: String

    let shieldTitleFormat: String
    let shieldSubtitle: String
    let shieldUnlockButton: String
    let shieldCancelButton: String
    let shieldQuitAppButton: String
    let authReasonOpenAppFormat: String
    let authReasonSettingsChange: String
    let noticeAllLocked: String
    let noticeAuthCancelled: String
    let privacyNote: String
}

extension FeatureStrings {
    static func appLock(_ language: AppLanguage) -> AppLockStrings {
        switch language {
        case .ko:
            return AppLockStrings(
                pageTitle: "앱 잠금 (Touch ID)",
                subtitle: "iPhone의 Face ID 앱 잠금처럼 지정한 앱을 열거나 전환할 때 화면을 즉시 가리고 Touch ID·Apple Watch·macOS 암호로 보호합니다.",
                hubDescription: "지정한 앱 실행·전환 시 Touch ID·Apple Watch·암호 인증을 요구하고 즉시 블러 쉴드로 화면을 보호합니다.",
                masterSection: "앱 잠금 제어",
                enableToggle: "앱 잠금 활성화",
                enableCaption: "목록에 등록된 앱이 열리거나 앞으로 전환될 때 즉시 전체 화면 블러 쉴드를 띄우고 생체·암호 인증을 요구합니다.",
                lockAllNowButton: "지금 모두 잠그기",
                lockAllShortcutLabel: "지금 모두 잠그기 단축키",
                lockAllShortcutCaption: "자리를 비울 때 단축키 한 번으로 잠금 해제된 모든 앱을 즉시 다시 잠급니다.",
                shortcutConflictNote: "다른 앱과 단축키가 충돌해 등록하지 못했습니다. 다른 키 조합을 선택해 주세요.",
                authCapabilityTouchID: "Touch ID 및 macOS 암호 사용 가능",
                authCapabilityWatchOrPassword: "Apple Watch 및 macOS 암호 사용 가능",
                authCapabilityPasswordOnly: "macOS 로그인 암호 인증 사용 가능",
                authCapabilityUnavailable: "macOS 로그인 암호가 설정되어 있지 않아 인증할 수 없습니다.",
                lockedAppsSection: "잠글 앱 목록",
                addAppButton: "앱 선택…",
                quickAddLabel: "자주 잠그는 앱 빠른 추가",
                emptyAppsMessage: "아직 잠금 대상 앱이 없습니다. 아래에서 앱을 선택하거나 빠른 추가 버튼을 눌러 등록해 주세요.",
                statusLockedBadge: "잠김",
                statusUnlockedBadge: "잠금 해제됨",
                lockSingleAppTooltip: "이 앱을 지금 다시 잠그기",
                removeAppTooltip: "잠금 목록에서 제거",
                appNotLockableError: "시스템 인증 프로세스나 MacSuite 자체는 잠금 대상으로 추가할 수 없습니다.",
                policySection: "재잠금 및 보호 정책",
                relockPolicyLabel: "자동 재잠금 시점",
                policyOnQuit: "앱 종료 시",
                policyImmediate: "다른 앱 전환 즉시",
                policyAfterMinutes: "백그라운드 일정 시간 후",
                delayMinutesLabel: "재잠금 대기 시간",
                minutesSuffix: "분",
                relockOnSleepToggle: "잠자기·화면 잠금 시 즉시 재잠금",
                relockOnSleepCaption: "Mac이 잠자기 모드로 들어가거나 화면이 잠기면 해제된 모든 앱을 즉시 다시 잠급니다.",
                hideAppWhileLockedToggle: "잠금 중 대상 앱 창 숨기기",
                hideAppWhileLockedCaption: "인증 전 Mission Control·앱 전환기에서 앱 내용이 보이지 않도록 즉시 숨깁니다.",
                autoPromptToggle: "잠금 앱 실행 시 자동으로 Touch ID 표시",
                autoPromptCaption: "잠긴 앱을 열면 별도 클릭 없이 바로 Touch ID / 암호 인증 창을 띄웁니다.",
                protectSettingsToggle: "잠금 설정 변경 시에도 인증 요구",
                protectSettingsCaption: "잠금 해제·앱 제거·기능 끄기 시에도 Touch ID 또는 macOS 암호 확인을 거칩니다.",
                shieldTitleFormat: "%@ 잠겨 있음",
                shieldSubtitle: "앱을 열려면 Touch ID, Apple Watch 또는 macOS 암호로 인증해 주세요.",
                shieldUnlockButton: "Touch ID / 암호로 열기",
                shieldCancelButton: "취소하고 돌아가기",
                shieldQuitAppButton: "앱 숨기기",
                authReasonOpenAppFormat: "%@ 앱의 잠금을 해제합니다.",
                authReasonSettingsChange: "MacSuite 앱 잠금 설정을 변경합니다.",
                noticeAllLocked: "등록된 모든 앱을 다시 잠갔습니다.",
                noticeAuthCancelled: "인증이 취소되어 변경하지 않았습니다.",
                privacyNote: "macOS 기본 LocalAuthentication(Touch ID·Apple Watch·로그인 암호)만 사용하며 별도 키체인 프롬프트나 네트워크 전송이 없습니다. 커널 확장이 없는 사용자 영역 프라이버시 보호 기능입니다."
            )
        default:
            return AppLockStrings(
                pageTitle: "App Lock (Touch ID)",
                subtitle: "Protect chosen apps with an instant full-screen privacy shield and native Touch ID, Apple Watch, or macOS password authentication.",
                hubDescription: "Require Touch ID, Apple Watch, or macOS password when opening or switching to selected apps.",
                masterSection: "App Lock Controls",
                enableToggle: "Enable App Lock",
                enableCaption: "Immediately shields all displays and requests biometric or password authentication whenever a protected app launches or activates.",
                lockAllNowButton: "Lock All Now",
                lockAllShortcutLabel: "Lock All Shortcut",
                lockAllShortcutCaption: "Re-lock every unlocked app in one keystroke before stepping away from your Mac.",
                shortcutConflictNote: "Could not register this shortcut due to a conflict. Choose another combination.",
                authCapabilityTouchID: "Touch ID & macOS password ready",
                authCapabilityWatchOrPassword: "Apple Watch & macOS password ready",
                authCapabilityPasswordOnly: "macOS login password ready",
                authCapabilityUnavailable: "No macOS login password or biometrics configured.",
                lockedAppsSection: "Locked Applications",
                addAppButton: "Choose App…",
                quickAddLabel: "Quick-Add Installed Apps",
                emptyAppsMessage: "No apps are locked yet. Pick an app above or click a quick-add button below.",
                statusLockedBadge: "Locked",
                statusUnlockedBadge: "Unlocked",
                lockSingleAppTooltip: "Re-lock this app now",
                removeAppTooltip: "Remove from locked list",
                appNotLockableError: "System authentication processes and MacSuite itself cannot be locked.",
                policySection: "Re-Lock & Shield Policy",
                relockPolicyLabel: "Re-lock automatically",
                policyOnQuit: "When app quits",
                policyImmediate: "Immediately on switch",
                policyAfterMinutes: "After time in background",
                delayMinutesLabel: "Re-lock delay",
                minutesSuffix: "min",
                relockOnSleepToggle: "Re-lock on sleep or screen lock",
                relockOnSleepCaption: "Immediately re-locks all apps whenever your Mac sleeps or locks its screen.",
                hideAppWhileLockedToggle: "Hide app windows while locked",
                hideAppWhileLockedCaption: "Hides the protected app until authenticated so previews do not leak in Mission Control.",
                autoPromptToggle: "Auto-prompt Touch ID on open",
                autoPromptCaption: "Automatically presents the Touch ID / password sheet the moment a locked app activates.",
                protectSettingsToggle: "Require authentication to change settings",
                protectSettingsCaption: "Requires Touch ID or macOS password before removing apps or disabling App Lock.",
                shieldTitleFormat: "%@ is Locked",
                shieldSubtitle: "Authenticate with Touch ID, Apple Watch, or your macOS password to continue.",
                shieldUnlockButton: "Unlock with Touch ID / Password",
                shieldCancelButton: "Cancel & Go Back",
                shieldQuitAppButton: "Hide App",
                authReasonOpenAppFormat: "Unlock %@",
                authReasonSettingsChange: "Change MacSuite App Lock settings",
                noticeAllLocked: "Re-locked all protected apps.",
                noticeAuthCancelled: "Authentication cancelled; no changes were made.",
                privacyNote: "Uses Apple's native LocalAuthentication (Touch ID, Apple Watch, or login password) with zero Keychain prompts and zero network access. Operates in user space without kernel extensions."
            )
        }
    }
}
