// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct VoiceDictationStrings {
    let pageTitle: String
    let hubDescription: String
    let subtitle: String
    let enableToggle: String
    let enableCaption: String
    let shortcutLabel: String
    let shortcutConflict: String
    let startNowButton: String
    let stopNowButton: String
    let cancelButton: String
    let recognitionSection: String
    let languageLabel: String
    let onDeviceOnlyToggle: String
    let onDeviceOnlyCaption: String
    let silenceAutoStopLabel: String
    let silenceManualOnly: String
    let polishSection: String
    let polishModeLabel: String
    let deliveryModeLabel: String
    let floatingHUDToggle: String
    let soundFeedbackToggle: String
    let vocabularyLabel: String
    let vocabularyPlaceholder: String
    let vocabularyCaption: String
    let permissionsSection: String
    let micPermissionLabel: String
    let speechPermissionLabel: String
    let accessibilityPermissionLabel: String
    let grantedLabel: String
    let neededLabel: String
    let requestButton: String
    let openSettingsButton: String
    let localAIStatusLabel: String
    let localAIReadyFormat: String
    let localAIUnavailableFallback: String
    let historySection: String
    let historyEmpty: String
    let copyButton: String
    let clearHistoryButton: String
    let hudListening: String
    let hudPolishing: String
    let hudOnDeviceBadge: String
    let hudDoneButton: String
    let noticePastedTitle: String
    let noticeCopiedTitle: String
    let errorMicDenied: String
    let errorSpeechDenied: String
    let errorRecognizerUnavailable: String
    let errorOnDeviceUnavailable: String

    func languageName(_ language: VoiceDictationLanguage, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch language {
        case .auto: return ko ? "자동 (시스템 언어)" : "Automatic (System)"
        case .korean: return ko ? "한국어 (ko-KR)" : "Korean (ko-KR)"
        case .englishUS: return ko ? "영어 (en-US)" : "English (en-US)"
        case .japanese: return ko ? "일본어 (ja-JP)" : "Japanese (ja-JP)"
        case .chineseSimplified: return ko ? "중국어 간체 (zh-CN)" : "Chinese Simplified (zh-CN)"
        }
    }

    func polishModeName(_ mode: VoiceDictationPolishMode, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch mode {
        case .raw: return ko ? "원문 그대로" : "Raw transcript"
        case .cleanFillers: return ko ? "빠른 로컬 정제 (군더더기 제거 · 0ms)" : "Fast local cleanup (remove fillers)"
        case .aiNatural: return ko ? "로컬 AI · 자연스럽게 다듬기" : "Local AI · Natural polish"
        case .aiFormalEmail: return ko ? "로컬 AI · 이메일/문서체" : "Local AI · Formal email / doc"
        case .aiBulletSummary: return ko ? "로컬 AI · 핵심 불릿 정리" : "Local AI · Bullet summary"
        case .aiTranslateEnglish: return ko ? "로컬 AI · 자연스러운 영어 번역" : "Local AI · Translate to English"
        }
    }

    func deliveryModeName(_ mode: VoiceDictationDeliveryMode, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch mode {
        case .autoPaste: return ko ? "커서 위치에 자동 붙여넣기 (클립보드 보존)" : "Auto-paste at cursor (preserve clipboard)"
        case .copyOnly: return ko ? "클립보드에만 복사" : "Copy to clipboard only"
        }
    }

    func silenceLabel(_ seconds: Double, uiLanguage: AppLanguage) -> String {
        if seconds <= 0 { return silenceManualOnly }
        let formatted = seconds.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(seconds))
            : String(format: "%.1f", seconds)
        return uiLanguage == .ko ? "\(formatted)초 침묵 시 자동 완료" : "Auto-stop after \(formatted)s silence"
    }
}

extension FeatureStrings {
    static func voiceDictation(_ language: AppLanguage) -> VoiceDictationStrings {
        switch language {
        case .ko:
            return VoiceDictationStrings(
                pageTitle: "온디바이스 음성 받아쓰기",
                hubDescription: "단축키로 어느 앱에서나 말하면 온디바이스로 받아쓰고 군더더기 제거·로컬 AI 문장 정제 후 커서에 자동 붙여넣기합니다.",
                subtitle: "음성 인식과 문장 정제를 Mac 안에서 로컬로 처리해 클라우드 전송 없이 빠르게 입력합니다.",
                enableToggle: "음성 받아쓰기 단축키 활성화",
                enableCaption: "어느 앱에서나 단축키를 눌러 말하고, 다시 누르거나 잠시 멈추면 정제된 텍스트가 커서 위치에 입력됩니다.",
                shortcutLabel: "받아쓰기 시작 / 완료 단축키",
                shortcutConflict: "다른 앱이 이 단축키를 사용 중입니다.",
                startNowButton: "지금 받아쓰기 시작",
                stopNowButton: "받아쓰기 완료",
                cancelButton: "취소",
                recognitionSection: "음성 인식",
                languageLabel: "인식 언어",
                onDeviceOnlyToggle: "온디바이스 인식 우선 (오프라인)",
                onDeviceOnlyCaption: "지원 언어에서 Apple 온디바이스 음성 인식만 사용해 오디오가 외부로 나가지 않습니다.",
                silenceAutoStopLabel: "자동 종료 대기",
                silenceManualOnly: "수동 종료 (단축키 다시 누름)",
                polishSection: "문장 정제 및 입력",
                polishModeLabel: "정제 스타일",
                deliveryModeLabel: "출력 방식",
                floatingHUDToggle: "받아쓰기 중 실시간 플로팅 HUD 표시",
                soundFeedbackToggle: "시작·완료 효과음 재생",
                vocabularyLabel: "사용자 용어 사전",
                vocabularyPlaceholder: "MacSuite, SwiftUI, TypeScript, Docker",
                vocabularyCaption: "쉼표나 줄바꿈으로 전문 용어·고유명사를 등록하면 철자와 대소문자를 정확히 맞춥니다.",
                permissionsSection: "권한 및 로컬 AI 상태",
                micPermissionLabel: "마이크",
                speechPermissionLabel: "음성 인식",
                accessibilityPermissionLabel: "손쉬운 사용 (자동 붙여넣기)",
                grantedLabel: "허용됨",
                neededLabel: "필요",
                requestButton: "권한 요청",
                openSettingsButton: "시스템 설정 열기",
                localAIStatusLabel: "로컬 AI 정제 엔진",
                localAIReadyFormat: "사용 가능 (%@)",
                localAIUnavailableFallback: "로컬 AI 미감지: 빠른 로컬 규칙 정제로 자동 전환됩니다.",
                historySection: "최근 받아쓰기 기록",
                historyEmpty: "아직 받아쓴 기록이 없습니다. 단축키를 눌러 바로 시작해보세요.",
                copyButton: "복사",
                clearHistoryButton: "기록 비우기",
                hudListening: "듣는 중...",
                hudPolishing: "문장 정제 중...",
                hudOnDeviceBadge: "온디바이스",
                hudDoneButton: "완료",
                noticePastedTitle: "받아쓰기 입력 완료",
                noticeCopiedTitle: "받아쓰기 복사 완료",
                errorMicDenied: "마이크 권한이 필요합니다. 시스템 설정 → 개인정보 보호 및 보안 → 마이크에서 MacSuite를 허용하세요.",
                errorSpeechDenied: "음성 인식 권한이 필요합니다. 시스템 설정 → 개인정보 보호 및 보안 → 음성 인식에서 MacSuite를 허용하세요.",
                errorRecognizerUnavailable: "선택한 언어의 음성 인식기를 현재 사용할 수 없습니다.",
                errorOnDeviceUnavailable: "이 언어의 온디바이스 모델이 설치되어 있지 않습니다. 온디바이스 전용 옵션을 끄거나 macOS 받아쓰기 언어를 내려받으세요."
            )
        default:
            return VoiceDictationStrings(
                pageTitle: "On-Device Voice Dictation",
                hubDescription: "Dictate in any app via a global shortcut with on-device speech recognition, filler removal, local AI polish, and clipboard-safe auto-paste.",
                subtitle: "Transcribes and polishes speech locally on your Mac with zero cloud audio uploads.",
                enableToggle: "Enable Voice Dictation shortcut",
                enableCaption: "Press the shortcut in any app to speak, then press again or pause to insert polished text right at your cursor.",
                shortcutLabel: "Start / Finish Dictation shortcut",
                shortcutConflict: "Another app is already using this shortcut.",
                startNowButton: "Start Dictation Now",
                stopNowButton: "Finish Dictation",
                cancelButton: "Cancel",
                recognitionSection: "Speech Recognition",
                languageLabel: "Recognition language",
                onDeviceOnlyToggle: "Prefer on-device recognition (offline)",
                onDeviceOnlyCaption: "Keeps speech recognition strictly on this Mac whenever the chosen language has an on-device model.",
                silenceAutoStopLabel: "Auto-stop on silence",
                silenceManualOnly: "Manual stop (press shortcut again)",
                polishSection: "Text Polish & Delivery",
                polishModeLabel: "Polish style",
                deliveryModeLabel: "Output mode",
                floatingHUDToggle: "Show live floating dictation HUD",
                soundFeedbackToggle: "Play start and finish sounds",
                vocabularyLabel: "Custom vocabulary",
                vocabularyPlaceholder: "MacSuite, SwiftUI, TypeScript, Docker",
                vocabularyCaption: "Comma- or newline-separated domain terms and proper nouns to preserve exact spelling and casing.",
                permissionsSection: "Permissions & Local AI",
                micPermissionLabel: "Microphone",
                speechPermissionLabel: "Speech Recognition",
                accessibilityPermissionLabel: "Accessibility (Auto-paste)",
                grantedLabel: "Granted",
                neededLabel: "Needed",
                requestButton: "Request",
                openSettingsButton: "Open Settings",
                localAIStatusLabel: "Local AI polish engine",
                localAIReadyFormat: "Ready (%@)",
                localAIUnavailableFallback: "No local AI engine running; falls back to fast offline rule cleanup.",
                historySection: "Recent Dictations",
                historyEmpty: "No recent dictations yet. Press the shortcut to start speaking.",
                copyButton: "Copy",
                clearHistoryButton: "Clear History",
                hudListening: "Listening...",
                hudPolishing: "Polishing text...",
                hudOnDeviceBadge: "On-Device",
                hudDoneButton: "Done",
                noticePastedTitle: "Dictation Inserted",
                noticeCopiedTitle: "Dictation Copied",
                errorMicDenied: "Microphone permission is required. Enable MacSuite in System Settings → Privacy & Security → Microphone.",
                errorSpeechDenied: "Speech Recognition permission is required. Enable MacSuite in System Settings → Privacy & Security → Speech Recognition.",
                errorRecognizerUnavailable: "The speech recognizer for the selected language is currently unavailable.",
                errorOnDeviceUnavailable: "On-device speech model is not installed for this language. Disable on-device-only mode or download the macOS Dictation language."
            )
        }
    }
}
