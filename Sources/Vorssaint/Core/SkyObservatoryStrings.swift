// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct SkyObservatoryStrings {
    let pageTitle: String
    let hubDescription: String
    let subtitle: String
    let previewSection: String
    let previewHint: String
    let wallpaperSection: String
    let wallpaperEnableToggle: String
    let wallpaperModeLabel: String
    let wallpaperAllDisplaysToggle: String
    let wallpaperFPSLabel: String
    let wallpaperPauseFullscreenToggle: String
    let wallpaperHUDToggle: String
    let applyStaticWallpaperButton: String
    let staticWallpaperApplying: String
    let staticWallpaperSuccess: String
    let staticWallpaperFailed: String
    let screenSaverSection: String
    let screenSaverEnableToggle: String
    let screenSaverModeLabel: String
    let screenSaverIdleLabel: String
    let screenSaverFPSLabel: String
    let screenSaverHUDToggle: String
    let startScreenSaverButton: String
    let screenSaverDismissHint: String
    let locationSection: String
    let cityPresetLabel: String
    let latitudeLabel: String
    let longitudeLabel: String
    let applyCustomLocationButton: String
    let appearanceSection: String
    let landscapeLabel: String
    let lightPollutionLabel: String
    let constellationsToggle: String
    let labelsToggle: String
    let milkyWayToggle: String
    let atmosphereToggle: String
    let planetsToggle: String
    let horizonToggle: String
    let observerMarkerToggle: String
    let autoDriftToggle: String
    let groundDirectionLabel: String
    let altitudeLabel: String
    let fovLabel: String
    let attributionFooter: String
    let commandStartScreenSaver: String
    let commandToggleWallpaper: String
    let chipStatusRunning: String
    let chipStatusReady: String
    let modeGround: String
    let modeSpace: String
    let modeEarth: String
    let modeCycle: String
    let landscapeHills: String
    let landscapeCity: String
    let landscapeSea: String
    let landscapeNone: String
    let lpRural: String
    let lpSuburb: String
    let lpCity: String
    let dirSouth: String
    let dirNorth: String
    let dirEast: String
    let dirWest: String
    let idleOff: String

    func modeLabel(_ mode: SkyObservatoryViewMode) -> String {
        switch mode {
        case .ground: return modeGround
        case .space: return modeSpace
        case .earth: return modeEarth
        case .cycle: return modeCycle
        }
    }

    func landscapeLabel(_ landscape: SkyObservatoryLandscape) -> String {
        switch landscape {
        case .hills: return landscapeHills
        case .city: return landscapeCity
        case .sea: return landscapeSea
        case .none: return landscapeNone
        }
    }

    func lightPollutionLabel(_ lp: SkyObservatoryLightPollution) -> String {
        switch lp {
        case .rural: return lpRural
        case .suburb: return lpSuburb
        case .city: return lpCity
        }
    }

    func idleLabel(_ timeout: SkyObservatoryIdleTimeout, language: AppLanguage) -> String {
        if timeout == .off { return idleOff }
        let mins = timeout.rawValue / 60
        return language == .ko ? "\(mins)분" : "\(mins) min"
    }

    func fpsLabel(_ fps: SkyObservatoryFPS, language: AppLanguage) -> String {
        switch fps {
        case .powerSaver: return language == .ko ? "15 fps (절전)" : "15 fps (Power saver)"
        case .balanced: return language == .ko ? "24 fps (균형)" : "24 fps (Balanced)"
        case .smooth: return language == .ko ? "30 fps (부드러움)" : "30 fps (Smooth)"
        case .fluid: return language == .ko ? "60 fps (최고)" : "60 fps (Fluid)"
        }
    }
}

extension FeatureStrings {
    static func skyObservatory(_ language: AppLanguage) -> SkyObservatoryStrings {
        if language == .ko {
            return SkyObservatoryStrings(
                pageTitle: "별그대 실시간 하늘",
                hubDescription: "별그대 관측소 3D 천문 엔진으로 천구·지구·땅에서 보는 실시간 하늘을 바탕화면과 화면보호기로 표시합니다.",
                subtitle: "9,096개의 별·은하수·행성·달의 위상과 NASA 지구의 실시간 밤낮을 오프라인 3D로 렌더링합니다.",
                previewSection: "실시간 3D 미리보기",
                previewHint: "미리보기 화면을 드래그해 시점을 돌리거나 스크롤해 확대·축소할 수 있습니다.",
                wallpaperSection: "실시간 바탕화면",
                wallpaperEnableToggle: "실시간 하늘 바탕화면 사용",
                wallpaperModeLabel: "바탕화면 보기 모드",
                wallpaperAllDisplaysToggle: "모든 디스플레이에 표시",
                wallpaperFPSLabel: "바탕화면 프레임 속도",
                wallpaperPauseFullscreenToggle: "전체화면 앱 사용 시 자동 일시정지",
                wallpaperHUDToggle: "바탕화면에 시계·관측 위치 표시",
                applyStaticWallpaperButton: "현재 하늘을 정지 바탕화면으로 적용",
                staticWallpaperApplying: "현재 하늘 스냅샷 생성 중…",
                staticWallpaperSuccess: "현재 실시간 하늘을 macOS 정지 바탕화면으로 적용했습니다.",
                staticWallpaperFailed: "정지 바탕화면 스냅샷 적용에 실패했습니다.",
                screenSaverSection: "실시간 화면보호기",
                screenSaverEnableToggle: "유휴 시 실시간 하늘 화면보호기 시작",
                screenSaverModeLabel: "화면보호기 보기 모드",
                screenSaverIdleLabel: "자동 시작 대기 시간",
                screenSaverFPSLabel: "화면보호기 프레임 속도",
                screenSaverHUDToggle: "화면보호기에 시계·관측 위치 표시",
                startScreenSaverButton: "지금 화면보호기 미리보기",
                screenSaverDismissHint: "화면보호기가 켜진 상태에서 키 입력이나 마우스 클릭·이동 시 즉시 해제됩니다.",
                locationSection: "관측 위치",
                cityPresetLabel: "주요 도시 프리셋",
                latitudeLabel: "위도",
                longitudeLabel: "경도",
                applyCustomLocationButton: "좌표 적용",
                appearanceSection: "하늘·지구 표시 설정",
                landscapeLabel: "지평선 풍경 (땅 모드)",
                lightPollutionLabel: "광해 수준 (별 밝기)",
                constellationsToggle: "별자리 연결선 표시",
                labelsToggle: "별·행성·별자리 이름 표시",
                milkyWayToggle: "은하수 표시",
                atmosphereToggle: "대기·실시간 낮밤 하늘 효과",
                planetsToggle: "행성 표시",
                horizonToggle: "지평선 가림 및 실루엣 표시",
                observerMarkerToggle: "지구 위 관측 위치 표시",
                autoDriftToggle: "부드러운 자동 카메라 회전",
                groundDirectionLabel: "바라보는 방향 (땅 모드)",
                altitudeLabel: "고도 각도",
                fovLabel: "시야각 (FOV)",
                attributionFooter: "별그대 관측소 3D 천문 엔진 기반 · Yale Bright Star Catalog, IAU, Stellarium, GeoNames, NASA Blue/Black Marble, NASA LRO, ESA Gaia 공개 과학 데이터를 100% 오프라인으로 사용합니다.",
                commandStartScreenSaver: "별그대 실시간 하늘 화면보호기 시작",
                commandToggleWallpaper: "별그대 실시간 하늘 바탕화면 켜기/끄기",
                chipStatusRunning: "실시간 표시 중",
                chipStatusReady: "대기 중",
                modeGround: "땅에서 보는 하늘",
                modeSpace: "천구",
                modeEarth: "지구",
                modeCycle: "자동 순환 (하늘·지구·천구)",
                landscapeHills: "산과 숲",
                landscapeCity: "도시 야경",
                landscapeSea: "바다 수평선",
                landscapeNone: "풍경 없음",
                lpRural: "시골 (가장 선명)",
                lpSuburb: "교외 (균형)",
                lpCity: "도심 (밝은 하늘)",
                dirSouth: "남쪽",
                dirNorth: "북쪽",
                dirEast: "동쪽",
                dirWest: "서쪽",
                idleOff: "끄기"
            )
        }
        return SkyObservatoryStrings(
            pageTitle: "Sky Observatory",
            hubDescription: "Real-time 3D celestial sphere, Earth, and ground sky live desktop wallpaper and screen saver powered by the Observatory engine.",
            subtitle: "Renders 9,096 stars, Milky Way, planets, lunar phases, and NASA real-time day/night Earth fully offline in 3D.",
            previewSection: "Live 3D Preview",
            previewHint: "Drag inside the preview to orbit or pan, and scroll to zoom.",
            wallpaperSection: "Live Desktop Wallpaper",
            wallpaperEnableToggle: "Enable live sky desktop wallpaper",
            wallpaperModeLabel: "Wallpaper view mode",
            wallpaperAllDisplaysToggle: "Show on all displays",
            wallpaperFPSLabel: "Wallpaper frame rate",
            wallpaperPauseFullscreenToggle: "Pause automatically behind fullscreen apps",
            wallpaperHUDToggle: "Show clock and location on wallpaper",
            applyStaticWallpaperButton: "Capture & Apply Static Wallpaper",
            staticWallpaperApplying: "Capturing live sky snapshot…",
            staticWallpaperSuccess: "Applied current sky snapshot as your macOS static wallpaper.",
            staticWallpaperFailed: "Could not capture or apply the sky wallpaper snapshot.",
            screenSaverSection: "Live Screen Saver",
            screenSaverEnableToggle: "Start live sky screen saver when idle",
            screenSaverModeLabel: "Screen saver view mode",
            screenSaverIdleLabel: "Start after inactivity",
            screenSaverFPSLabel: "Screen saver frame rate",
            screenSaverHUDToggle: "Show clock and location HUD",
            startScreenSaverButton: "Preview Screen Saver Now",
            screenSaverDismissHint: "Any key press, click, or mouse movement immediately dismisses the screen saver.",
            locationSection: "Observer Location",
            cityPresetLabel: "City preset",
            latitudeLabel: "Latitude",
            longitudeLabel: "Longitude",
            applyCustomLocationButton: "Apply Coordinates",
            appearanceSection: "Sky & Earth Layers",
            landscapeLabel: "Horizon landscape (Ground)",
            lightPollutionLabel: "Light pollution",
            constellationsToggle: "Show constellation lines",
            labelsToggle: "Show star, planet, and constellation labels",
            milkyWayToggle: "Show Milky Way",
            atmosphereToggle: "Real-time atmosphere & day/night sky",
            planetsToggle: "Show planets",
            horizonToggle: "Show horizon mask & silhouette",
            observerMarkerToggle: "Show observer pin on Earth",
            autoDriftToggle: "Gentle automatic camera drift",
            groundDirectionLabel: "Compass direction (Ground)",
            altitudeLabel: "Altitude angle",
            fovLabel: "Field of view (FOV)",
            attributionFooter: "Powered by the Sky Observatory 3D engine with offline open scientific data: Yale Bright Star Catalog, IAU, Stellarium, GeoNames, NASA Blue/Black Marble, NASA LRO, and ESA Gaia.",
            commandStartScreenSaver: "Start Sky Observatory Screen Saver",
            commandToggleWallpaper: "Toggle Sky Observatory Live Wallpaper",
            chipStatusRunning: "Live active",
            chipStatusReady: "Standby",
            modeGround: "Ground Sky",
            modeSpace: "Celestial Sphere",
            modeEarth: "Live Earth",
            modeCycle: "Auto Cycle (Sky, Earth, Sphere)",
            landscapeHills: "Hills & Trees",
            landscapeCity: "City Skyline",
            landscapeSea: "Ocean Horizon",
            landscapeNone: "None",
            lpRural: "Rural (Darkest)",
            lpSuburb: "Suburban (Balanced)",
            lpCity: "Urban (City Glow)",
            dirSouth: "South",
            dirNorth: "North",
            dirEast: "East",
            dirWest: "West",
            idleOff: "Off"
        )
    }
}
