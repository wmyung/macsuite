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
    let pushToTalkLabel: String
    let pushToTalkCaption: String
    let startNowButton: String
    let stopNowButton: String
    let cancelButton: String
    let recognitionSection: String
    let languageLabel: String
    let speechEngineLabel: String
    let speechEngineCaption: String
    let onDeviceOnlyToggle: String
    let onDeviceOnlyCaption: String
    let silenceAutoStopLabel: String
    let silenceManualOnly: String
    let autoDuckMediaToggle: String
    let autoDuckMediaCaption: String
    let polishSection: String
    let polishModeLabel: String
    let deliveryModeLabel: String
    let speakToEditToggle: String
    let speakToEditCaption: String
    let surroundingContextToggle: String
    let surroundingContextCaption: String
    let voiceDraftCommandsToggle: String
    let voiceDraftCommandsCaption: String
    let autoFormatListsToggle: String
    let floatingHUDToggle: String
    let soundFeedbackToggle: String
    let vocabularyLabel: String
    let vocabularyPlaceholder: String
    let vocabularyCaption: String
    let snippetsLabel: String
    let snippetsPlaceholder: String
    let snippetsCaption: String
    let preferredModelLabel: String
    let preferredModelPlaceholder: String
    let customEndpointLabel: String
    let customEndpointPlaceholder: String
    let customEndpointCaption: String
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
    let statsSection: String
    let historySection: String
    let historyEmpty: String
    let copyButton: String
    let learnCorrectionButton: String
    let clearHistoryButton: String
    let hudListening: String
    let hudHoldToTalk: String
    let hudPolishing: String
    let hudOnDeviceBadge: String
    let hudSpeakToEditFormat: String
    let hudDoneButton: String
    let noticePastedTitle: String
    let noticeCopiedTitle: String
    let errorMicDenied: String
    let errorSpeechDenied: String
    let errorRecognizerUnavailable: String
    let errorOnDeviceUnavailable: String
    let errorSpeakToEditNoAI: String

    func languageName(_ language: VoiceDictationLanguage, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch language {
        case .auto: return ko ? "자동 (시스템 언어)" : "Automatic (System)"
        case .korean: return ko ? "한국어 (ko-KR)" : "Korean (ko-KR)"
        case .englishUS: return ko ? "영어 (en-US)" : "English (en-US)"
        case .japanese: return ko ? "일본어 (ja-JP)" : "Japanese (ja-JP)"
        case .chineseSimplified: return ko ? "중국어 간체 (zh-CN)" : "Chinese Simplified (zh-CN)"
        case .spanish: return ko ? "스페인어 (es-ES)" : "Spanish (es-ES)"
        case .french: return ko ? "프랑스어 (fr-FR)" : "French (fr-FR)"
        case .german: return ko ? "독일어 (de-DE)" : "German (de-DE)"
        }
    }

    func speechEngineName(_ engine: VoiceDictationSpeechEngine, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch engine {
        case .auto: return ko ? "자동 (macOS 26 SpeechAnalyzer 우선)" : "Auto (macOS 26 SpeechAnalyzer first)"
        case .appleSpeechAnalyzer: return ko ? "Apple SpeechAnalyzer (고정밀·무제한)" : "Apple SpeechAnalyzer (High-accuracy, unlimited)"
        case .legacySFSpeech: return ko ? "Apple SFSpeechRecognizer (호환 모드)" : "Apple SFSpeechRecognizer (Legacy)"
        }
    }

    func pushToTalkName(_ key: VoiceDictationPushToTalkKey, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch key {
        case .off: return ko ? "사용 안 함 (단축키 토글만)" : "Off (Shortcut Toggle Only)"
        case .rightOption: return ko ? "오른쪽 Option (⌥) 누르고 말하기 · 권장" : "Right Option (⌥) Hold-to-Talk · Recommended"
        case .fnGlobe: return ko ? "Fn / 🌐 키 누르고 말하기" : "Fn / 🌐 Hold-to-Talk"
        case .rightCommand: return ko ? "오른쪽 Command (⌘) 누르고 말하기" : "Right Command (⌘) Hold-to-Talk"
        }
    }

    func polishModeName(_ mode: VoiceDictationPolishMode, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch mode {
        case .raw: return ko ? "원문 그대로" : "Raw transcript"
        case .cleanFillers: return ko ? "빠른 로컬 정제 (군더더기·정정 제거 · 0ms)" : "Fast local cleanup (fillers & self-corrections)"
        case .aiAutoByApp: return ko ? "로컬 AI · 앱/웹 자동 톤 (Gmail/Slack/코드)" : "Local AI · Auto tone by app/web (Gmail/Slack/Code)"
        case .aiNatural: return ko ? "로컬 AI · 자연스럽게 다듬기" : "Local AI · Natural polish"
        case .aiFormalEmail: return ko ? "로컬 AI · 이메일/문서체" : "Local AI · Formal email / doc"
        case .aiBulletSummary: return ko ? "로컬 AI · 핵심 불릿 정리" : "Local AI · Bullet summary"
        case .aiCodePrompt: return ko ? "로컬 AI · 개발/AI 프롬프트 정리" : "Local AI · Developer / AI prompt"
        case .aiTranslateEnglish: return ko ? "로컬 AI · 자연스러운 영어 번역" : "Local AI · Translate to English"
        case .aiTranslateKorean: return ko ? "로컬 AI · 자연스러운 한국어 번역" : "Local AI · Translate to Korean"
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
                hubDescription: "오른쪽 Option 누르고 말하기 또는 단축키로 어느 앱·웹에서나 온디바이스로 받아쓰고, 앱/문맥 맞춤 AI 정제·선택 텍스트 음성 편집·개인 사전 학습까지 로컬로 처리합니다.",
                subtitle: "클라우드 전송 없이 Apple SpeechAnalyzer와 로컬 AI로 말더듬·중간 정정 제거, Gmail/Slack/코드 톤 자동 조절, 음성 스니펫과 초안 작성을 제공합니다.",
                enableToggle: "음성 받아쓰기 활성화",
                enableCaption: "켜면 단축키와 누르고 말하기(Push-to-Talk)로 어느 앱에서나 즉시 받아쓸 수 있습니다.",
                shortcutLabel: "토글 단축키",
                shortcutConflict: "다른 앱이 이 단축키를 사용 중입니다.",
                pushToTalkLabel: "누르고 말하기 (Push-to-Talk)",
                pushToTalkCaption: "키를 꾹 누른 채 말하고 떼면 즉시 붙여넣기됩니다. 빠르게 두 번 누르면 핸즈프리 연속 모드로 전환됩니다.",
                startNowButton: "지금 받아쓰기 시작",
                stopNowButton: "받아쓰기 완료",
                cancelButton: "취소",
                recognitionSection: "음성 인식",
                languageLabel: "인식 언어",
                speechEngineLabel: "음성 인식 엔진",
                speechEngineCaption: "macOS 26에서는 고정밀·무제한 Apple SpeechAnalyzer를 우선 사용하고, 미지원 환경에서는 SFSpeechRecognizer로 자동 전환합니다.",
                onDeviceOnlyToggle: "온디바이스 인식 우선 (오프라인)",
                onDeviceOnlyCaption: "지원 언어에서 Apple 온디바이스 음성 인식만 사용해 오디오가 외부로 나가지 않습니다.",
                silenceAutoStopLabel: "핸즈프리 자동 종료 대기",
                silenceManualOnly: "수동 종료 (단축키 다시 누름)",
                autoDuckMediaToggle: "말하는 동안 배경 소리 자동 음소거",
                autoDuckMediaCaption: "받아쓰는 동안 재생 중인 음악·영상 소리를 잠시 음소거해 인식률을 높이고, 종료 시 원래대로 복원합니다.",
                polishSection: "문장 정제 · 문맥 인식 · 개인 사전",
                polishModeLabel: "정제 스타일",
                deliveryModeLabel: "출력 방식",
                speakToEditToggle: "선택한 텍스트 음성 편집 (Speak-to-Edit)",
                speakToEditCaption: "텍스트를 드래그해 선택한 상태에서 말하면 ‘더 정중하게’, ‘영어로 번역해줘’, ‘3줄 요약’ 같은 지시로 선택 문장을 바로 교체합니다.",
                surroundingContextToggle: "커서 앞 문맥 자동 참고 (로컬 전용)",
                surroundingContextCaption: "커서 직전 문장을 로컬에서만 참고해 존댓말·문체·용어를 자연스럽게 이어갑니다. 비밀번호 입력란은 항상 제외됩니다.",
                voiceDraftCommandsToggle: "음성 초안 작성 명령 (초안 써줘 · Ask:)",
                voiceDraftCommandsCaption: "‘초안 써줘 …’, ‘메일 초안 작성해줘 …’, ‘Ask: …’로 시작하면 받아쓰기 대신 바로 붙여넣을 초안을 생성합니다.",
                autoFormatListsToggle: "말로 한 번호 목록 자동 정리 (첫째/둘째)",
                floatingHUDToggle: "받아쓰기 중 실시간 플로팅 HUD 표시",
                soundFeedbackToggle: "시작·완료 효과음 재생",
                vocabularyLabel: "개인 용어 사전 및 발음 교정 규칙",
                vocabularyPlaceholder: "MacSuite, SwiftUI, 클로드 코드 => Claude Code, 테일스케일 => Tailscale",
                vocabularyCaption: "쉼표나 줄바꿈으로 전문 용어 또는 ‘오인식 => 정답’ 규칙을 등록하세요. 아래 기록에서 수정 학습도 가능합니다.",
                snippetsLabel: "음성 스니펫 (말로 짧은 구문 자동 확장)",
                snippetsPlaceholder: "내 이메일 => name@example.com",
                snippetsCaption: "한 줄에 하나씩 ‘호출어 => 확장 텍스트’ 형식으로 등록하면 해당 구문을 말할 때 자동으로 치환됩니다.",
                preferredModelLabel: "선호 로컬 Ollama 모델 (선택)",
                preferredModelPlaceholder: "비워 두면 VRAM 상주 최적 모델 자동 선택 (예: gemma4:latest)",
                customEndpointLabel: "사용자 로컬 OpenAI 호환 서버 URL (선택)",
                customEndpointPlaceholder: "http://127.0.0.1:1234/v1 (LM Studio / llama.cpp / MLX)",
                customEndpointCaption: "보안을 위해 127.0.0.1 / localhost 주소만 허용되며 외부 클라우드로 전송되지 않습니다.",
                permissionsSection: "권한 및 로컬 AI 엔진",
                micPermissionLabel: "마이크 권한",
                speechPermissionLabel: "음성 인식 권한",
                accessibilityPermissionLabel: "손쉬운 사용 권한 (자동 붙여넣기·문맥 읽기)",
                grantedLabel: "허용됨",
                neededLabel: "권한 필요",
                requestButton: "권한 요청",
                openSettingsButton: "시스템 설정",
                localAIStatusLabel: "로컬 AI 정제 엔진",
                localAIReadyFormat: "사용 가능 (%@)",
                localAIUnavailableFallback: "감지된 로컬 AI 없음 (빠른 로컬 정제로 동작)",
                statsSection: "음성 입력 효율 요약",
                historySection: "최근 받아쓰기 기록 · 수정 학습",
                historyEmpty: "아직 받아쓰기 기록이 없습니다. 오른쪽 Option을 꾹 누르거나 단축키를 눌러 시작해 보세요.",
                copyButton: "복사",
                learnCorrectionButton: "수정·학습",
                clearHistoryButton: "기록 비우기",
                hudListening: "듣는 중",
                hudHoldToTalk: "누르고 말하는 중 (떼면 입력)",
                hudPolishing: "문장 다듬는 중…",
                hudOnDeviceBadge: "온디바이스",
                hudSpeakToEditFormat: "선택 편집 (%d자)",
                hudDoneButton: "완료",
                noticePastedTitle: "받아쓰기 내용을 커서 위치에 입력했습니다.",
                noticeCopiedTitle: "받아쓰기 내용을 클립보드에 복사했습니다.",
                errorMicDenied: "마이크 권한이 거부되었습니다. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 MacSuite를 허용해 주세요.",
                errorSpeechDenied: "음성 인식 권한이 거부되었습니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 MacSuite를 허용해 주세요.",
                errorRecognizerUnavailable: "현재 선택한 언어의 음성 인식기를 사용할 수 없습니다.",
                errorOnDeviceUnavailable: "선택한 언어의 온디바이스 음성 모델이 설치되어 있지 않습니다. 시스템 설정 > 키보드 > 받아쓰기에서 언어를 내려받거나 온디바이스 우선 옵션을 해제해 주세요.",
                errorSpeakToEditNoAI: "선택 텍스트 음성 편집을 적용할 로컬 AI(Ollama 또는 Apple Intelligence)가 감지되지 않아 원문을 그대로 유지했습니다."
            )
        default:
            return VoiceDictationStrings(
                pageTitle: "On-Device Voice Dictation",
                hubDescription: "Hold Right Option or press your shortcut in any app or browser tab for private on-device dictation with app/web-aware AI polish, Speak-to-Edit, snippets, and personal dictionary learning.",
                subtitle: "Fully local voice typing using Apple SpeechAnalyzer and on-device AI with filler & self-correction removal, browser context detection, and zero cloud audio upload.",
                enableToggle: "Enable voice dictation",
                enableCaption: "Use Push-to-Talk or the global toggle shortcut in any app to dictate and auto-paste.",
                shortcutLabel: "Toggle shortcut",
                shortcutConflict: "Another app is already using this shortcut.",
                pushToTalkLabel: "Hold-to-Talk (Push-to-Talk)",
                pushToTalkCaption: "Hold the key while speaking and release to paste immediately. Double-tap quickly for hands-free mode.",
                startNowButton: "Start Dictating Now",
                stopNowButton: "Finish Dictation",
                cancelButton: "Cancel",
                recognitionSection: "Speech Recognition",
                languageLabel: "Recognition language",
                speechEngineLabel: "Speech engine",
                speechEngineCaption: "Prefers macOS 26 SpeechAnalyzer (high-accuracy, unlimited duration) and automatically falls back to SFSpeechRecognizer when needed.",
                onDeviceOnlyToggle: "Prefer on-device recognition (offline)",
                onDeviceOnlyCaption: "Keeps audio strictly on this Mac when an offline Apple speech model is installed.",
                silenceAutoStopLabel: "Hands-free auto-stop silence",
                silenceManualOnly: "Manual stop only",
                autoDuckMediaToggle: "Auto-mute background audio while listening",
                autoDuckMediaCaption: "Temporarily mutes output audio during dictation so music never bleeds into your mic, then restores automatically.",
                polishSection: "Polishing, Context & Personal Dictionary",
                polishModeLabel: "Polish style",
                deliveryModeLabel: "Delivery mode",
                speakToEditToggle: "Speak-to-Edit selected text",
                speakToEditCaption: "Highlight any text and speak an instruction such as make this more polite or translate to English to replace it directly.",
                surroundingContextToggle: "Read preceding cursor context (local only)",
                surroundingContextCaption: "Reads up to 280 chars before the cursor locally to match tone and continuation. Password fields are always skipped.",
                voiceDraftCommandsToggle: "Voice draft commands (Draft: / Ask:)",
                voiceDraftCommandsCaption: "Start with Draft: or Ask: (or Korean equivalents) to generate paste-ready text instead of literal transcription.",
                autoFormatListsToggle: "Auto-format spoken numbered lists (First/Second)",
                floatingHUDToggle: "Show floating live HUD while listening",
                soundFeedbackToggle: "Play start and completion sounds",
                vocabularyLabel: "Personal dictionary & pronunciation rules",
                vocabularyPlaceholder: "MacSuite, SwiftUI, tail scale => Tailscale",
                vocabularyCaption: "Comma- or newline-separated domain terms or wrong => canonical rules. You can also learn rules from History below.",
                snippetsLabel: "Voice snippets (spoken text expansion)",
                snippetsPlaceholder: "my email => name@example.com",
                snippetsCaption: "One trigger => expansion per line; speaking the trigger expands it automatically.",
                preferredModelLabel: "Preferred local Ollama model (optional)",
                preferredModelPlaceholder: "Leave empty to auto-pick best VRAM-loaded model (e.g., gemma4:latest)",
                customEndpointLabel: "Custom local OpenAI-compatible URL (optional)",
                customEndpointPlaceholder: "http://127.0.0.1:1234/v1 (LM Studio / llama.cpp / MLX)",
                customEndpointCaption: "Strictly restricted to loopback (127.0.0.1 / localhost) for privacy.",
                permissionsSection: "Permissions & Local AI Engine",
                micPermissionLabel: "Microphone access",
                speechPermissionLabel: "Speech Recognition access",
                accessibilityPermissionLabel: "Accessibility access (auto-paste & context)",
                grantedLabel: "Granted",
                neededLabel: "Permission needed",
                requestButton: "Request",
                openSettingsButton: "System Settings",
                localAIStatusLabel: "Local AI polishing engine",
                localAIReadyFormat: "Ready (%@)",
                localAIUnavailableFallback: "No local AI detected (using fast rule-based cleanup)",
                statsSection: "Dictation Productivity",
                historySection: "Recent Dictations & Correction Learning",
                historyEmpty: "No dictations yet. Hold Right Option or press the shortcut to start speaking.",
                copyButton: "Copy",
                learnCorrectionButton: "Edit & Learn",
                clearHistoryButton: "Clear History",
                hudListening: "Listening",
                hudHoldToTalk: "Hold-to-Talk (release to paste)",
                hudPolishing: "Polishing…",
                hudOnDeviceBadge: "On-Device",
                hudSpeakToEditFormat: "Edit Selection (%d chars)",
                hudDoneButton: "Done",
                noticePastedTitle: "Dictated text inserted at cursor.",
                noticeCopiedTitle: "Dictated text copied to clipboard.",
                errorMicDenied: "Microphone access is denied. Allow MacSuite in System Settings > Privacy & Security > Microphone.",
                errorSpeechDenied: "Speech Recognition access is denied. Allow MacSuite in System Settings > Privacy & Security > Speech Recognition.",
                errorRecognizerUnavailable: "Speech recognizer is unavailable for the selected language.",
                errorOnDeviceUnavailable: "No offline Apple speech model is installed for this language. Download it in System Settings > Keyboard > Dictation or disable on-device-only mode.",
                errorSpeakToEditNoAI: "No local AI engine (Ollama or Apple Intelligence) was available to apply Speak-to-Edit; your selected text was left unchanged."
            )
        }
    }
}
