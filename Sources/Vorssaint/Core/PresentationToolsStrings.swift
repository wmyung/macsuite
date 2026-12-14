// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct PresentationToolsStrings {
    let pageTitle: String
    let hubDescription: String
    let subtitle: String
    let enableToggle: String
    let enableCaption: String
    let liveControlsSection: String
    let drawModeTitle: String
    let drawModeCaption: String
    let drawShortcutLabel: String
    let spotlightModeTitle: String
    let spotlightModeCaption: String
    let spotlightShortcutLabel: String
    let focusDimModeTitle: String
    let focusDimModeCaption: String
    let focusDimShortcutLabel: String
    let shortcutConflict: String
    let drawSettingsSection: String
    let defaultToolLabel: String
    let defaultColorLabel: String
    let strokeWidthLabel: String
    let fadeInkToggle: String
    let fadeInkCaption: String
    let fadeDurationLabel: String
    let spotlightSettingsSection: String
    let spotlightRadiusLabel: String
    let spotlightOpacityLabel: String
    let spotlightRingToggle: String
    let spotlightClickRippleToggle: String
    let focusDimSettingsSection: String
    let focusDimOpacityLabel: String
    let focusDimScopeLabel: String
    let focusDimScopeActiveWindow: String
    let focusDimScopeActiveApp: String
    let toolbarClear: String
    let toolbarUndo: String
    let toolbarFadeInk: String
    let toolbarPassThrough: String
    let toolbarExit: String
    let activeBadge: String
    let stopAllButton: String

    func toolName(_ tool: PresentationDrawTool, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch tool {
        case .pen: return ko ? "펜" : "Pen"
        case .highlighter: return ko ? "형광펜" : "Highlighter"
        case .arrow: return ko ? "화살표" : "Arrow"
        case .rectangle: return ko ? "사각형" : "Rectangle"
        case .ellipse: return ko ? "원" : "Ellipse"
        }
    }
}

extension FeatureStrings {
    static func presentationTools(_ language: AppLanguage) -> PresentationToolsStrings {
        switch language {
        case .ko:
            return PresentationToolsStrings(
                pageTitle: "발표·집중 화면 도구",
                hubDescription: "화면 위 실시간 판서(펜·형광펜·화살표·사라짐 잉크), 커서 스포트라이트, 비활성 창 자동 디밍으로 발표와 집중력을 높입니다.",
                subtitle: "화면공유·강의·문서 검토 중 단축키 하나로 즉시 켜고 끌 수 있는 라이브 오버레이 도구입니다.",
                enableToggle: "발표·집중 도구 단축키 활성화",
                enableCaption: "각 도구는 독립 단축키로 즉시 토글할 수 있으며, 꺼져 있을 때는 CPU·메모리를 사용하지 않습니다.",
                liveControlsSection: "라이브 토글 및 단축키",
                drawModeTitle: "실시간 화면 판서",
                drawModeCaption: "현재 화면 위에 펜·형광펜·화살표·도형을 바로 그립니다 (ESC로 종료).",
                drawShortcutLabel: "화면 판서 단축키",
                spotlightModeTitle: "커서 스포트라이트",
                spotlightModeCaption: "마우스 주변만 밝게 비추고 배경을 어둡게 눌러 청중의 시선을 집중시킵니다.",
                spotlightShortcutLabel: "스포트라이트 단축키",
                focusDimModeTitle: "비활성 창 자동 디밍 (집중 모드)",
                focusDimModeCaption: "현재 작업 중인 창만 선명하게 남기고 뒤쪽 비활성 창을 부드럽게 어둡게 처리합니다.",
                focusDimShortcutLabel: "창 집중 디밍 단축키",
                shortcutConflict: "다른 앱이 이 단축키를 사용 중입니다.",
                drawSettingsSection: "실시간 판서 옵션",
                defaultToolLabel: "기본 그리기 도구",
                defaultColorLabel: "기본 색상",
                strokeWidthLabel: "선 굵기",
                fadeInkToggle: "자동 사라짐 잉크 (레이저 포인터 스타일)",
                fadeInkCaption: "그린 선이 지정 시간 뒤에 부드럽게 사라져 발표 흐름을 방해하지 않습니다.",
                fadeDurationLabel: "사라짐 시간",
                spotlightSettingsSection: "커서 스포트라이트 옵션",
                spotlightRadiusLabel: "스포트라이트 반경",
                spotlightOpacityLabel: "배경 어둡기",
                spotlightRingToggle: "스포트라이트 테두리 링 표시",
                spotlightClickRippleToggle: "클릭 시 파동 강조 효과",
                focusDimSettingsSection: "비활성 창 집중 디밍 옵션",
                focusDimOpacityLabel: "배경 어둡기",
                focusDimScopeLabel: "밝게 유지할 범위",
                focusDimScopeActiveWindow: "현재 활성 창만",
                focusDimScopeActiveApp: "현재 활성 앱의 모든 창",
                toolbarClear: "지우기",
                toolbarUndo: "실행 취소",
                toolbarFadeInk: "자동 사라짐",
                toolbarPassThrough: "클릭 통과",
                toolbarExit: "종료 (ESC)",
                activeBadge: "실행 중",
                stopAllButton: "모든 오버레이 끄기"
            )
        default:
            return PresentationToolsStrings(
                pageTitle: "Presentation & Focus Tools",
                hubDescription: "Live on-screen annotation (pen, highlighter, arrow, fading ink), cursor spotlight, and automatic inactive-window dimming for presentations and deep focus.",
                subtitle: "Lightweight live overlays toggled on demand by global shortcuts for screen sharing, talks, and focused reading.",
                enableToggle: "Enable Presentation & Focus shortcuts",
                enableCaption: "Each overlay toggles independently via its own shortcut and uses zero CPU when off.",
                liveControlsSection: "Live Controls & Shortcuts",
                drawModeTitle: "Live Screen Annotation",
                drawModeCaption: "Draw freely over any screen with pen, highlighter, arrows, and shapes (ESC to exit).",
                drawShortcutLabel: "Screen Annotation shortcut",
                spotlightModeTitle: "Cursor Spotlight",
                spotlightModeCaption: "Dims the screen around your cursor so viewers immediately follow your pointer.",
                spotlightShortcutLabel: "Cursor Spotlight shortcut",
                focusDimModeTitle: "Inactive Window Dimming (Focus Mode)",
                focusDimModeCaption: "Softly dims everything behind your frontmost active window to reduce visual clutter.",
                focusDimShortcutLabel: "Window Focus Dim shortcut",
                shortcutConflict: "Another app is already using this shortcut.",
                drawSettingsSection: "Screen Annotation Options",
                defaultToolLabel: "Default tool",
                defaultColorLabel: "Default ink color",
                strokeWidthLabel: "Stroke width",
                fadeInkToggle: "Auto-fade ink (laser pointer style)",
                fadeInkCaption: "Strokes gently fade away after a few seconds so your slides stay uncluttered.",
                fadeDurationLabel: "Fade duration",
                spotlightSettingsSection: "Cursor Spotlight Options",
                spotlightRadiusLabel: "Spotlight radius",
                spotlightOpacityLabel: "Backdrop dim opacity",
                spotlightRingToggle: "Show luminous spotlight border",
                spotlightClickRippleToggle: "Highlight mouse clicks with ripple",
                focusDimSettingsSection: "Window Focus Dim Options",
                focusDimOpacityLabel: "Backdrop dim opacity",
                focusDimScopeLabel: "Keep bright",
                focusDimScopeActiveWindow: "Active window only",
                focusDimScopeActiveApp: "All windows of active app",
                toolbarClear: "Clear",
                toolbarUndo: "Undo",
                toolbarFadeInk: "Fade Ink",
                toolbarPassThrough: "Click-Through",
                toolbarExit: "Exit (ESC)",
                activeBadge: "Active",
                stopAllButton: "Turn Off All Overlays"
            )
        }
    }
}
