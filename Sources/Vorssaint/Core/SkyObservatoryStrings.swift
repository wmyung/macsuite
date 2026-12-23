// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct SkyObservatoryStrings {
    let pageTitle: String
    let hubDescription: String
    let subtitle: String
    let previewSection: String
    let previewHint: String
    let previewCameraSyncedNote: String
    let zoomInButton: String
    let zoomOutButton: String
    let resetViewButton: String
    let wallpaperSection: String
    let wallpaperEnableToggle: String
    let wallpaperModeLabel: String
    let wallpaperAllDisplaysToggle: String
    let wallpaperFPSLabel: String
    var wallpaperCycleIntervalLabel: String = "View cycle interval"
    let wallpaperPauseFullscreenToggle: String
    let wallpaperHUDToggle: String
    var lockScreenToggle: String = "Show Sky Observatory on Lock Screen"
    var lockScreenCaption: String = "Automatically syncs a high-resolution image of your current Sky Observatory 3D sky or NASA photo to the macOS Lock Screen wallpaper."
    let applyStaticWallpaperButton: String
    let applyNASAPhotoStaticButton: String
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
    let nasaGallerySection: String
    let nasaPhotoIntervalLabel: String
    let nasaPhotoCaptionToggle: String
    let nasaPhotoKenBurnsToggle: String
    let nasaNextRandomButton: String
    let nasaOpenSourceButton: String
    let nasaLoadingPhoto: String
    let nasaCatalogSummaryFormat: String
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
    let commandNextNASAPhoto: String
    let chipStatusRunning: String
    let chipStatusReady: String
    let modeGround: String
    let modeSpace: String
    let modeEarth: String
    let modeCycle: String
    let modeNASAPhoto: String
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
        case .nasaPhoto: return modeNASAPhoto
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
        let secs = timeout.rawValue
        if secs >= 3600 {
            let hours = secs / 3600
            if language == .ko {
                return "\(hours)시간"
            }
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        let mins = secs / 60
        return language == .ko ? "\(mins)분" : "\(mins) min"
    }

    func photoIntervalLabel(_ interval: SkyObservatoryPhotoInterval, language: AppLanguage) -> String {
        let secs = interval.rawValue
        if secs < 60 {
            return language == .ko ? "\(secs)초마다" : "Every \(secs) sec"
        }
        if secs < 3600 {
            let mins = secs / 60
            return language == .ko ? "\(mins)분마다" : "Every \(mins) min"
        }
        let hours = secs / 3600
        if language == .ko {
            return "\(hours)시간마다"
        }
        return hours == 1 ? "Every 1 hour" : "Every \(hours) hours"
    }

    func fpsLabel(_ fps: SkyObservatoryFPS, language: AppLanguage) -> String {
        let isKo = (language == .ko)
        switch fps {
        case .fluid: return isKo ? "60 fps (최고)" : "60 fps (Fluid)"
        case .smooth: return isKo ? "30 fps (부드러움)" : "30 fps (Smooth)"
        case .balanced: return isKo ? "24 fps (균형)" : "24 fps (Balanced)"
        case .powerSaver: return isKo ? "15 fps (절전)" : "15 fps (Power saver)"
        case .everyOneMinute: return isKo ? "1분마다 (초절전)" : "Every 1 min (Ultra low power)"
        case .everyFiveMinutes: return isKo ? "5분마다 (초절전)" : "Every 5 min (Ultra low power)"
        case .everyTenMinutes: return isKo ? "10분마다 (초절전)" : "Every 10 min (Ultra low power)"
        case .everyFifteenMinutes: return isKo ? "15분마다 (초절전)" : "Every 15 min (Ultra low power)"
        case .everyThirtyMinutes: return isKo ? "30분마다 (초절전)" : "Every 30 min (Ultra low power)"
        case .everyOneHour: return isKo ? "1시간마다 (초절전)" : "Every 1 hour (Ultra low power)"
        case .everySixHours: return isKo ? "6시간마다 (초절전)" : "Every 6 hours (Ultra low power)"
        case .everyTwentyFourHours: return isKo ? "24시간마다 (초절전)" : "Every 24 hours (Ultra low power)"
        }
    }
}

extension FeatureStrings {
    static func skyObservatory(_ language: AppLanguage) -> SkyObservatoryStrings {
        if language == .ko {
            return SkyObservatoryStrings(
                pageTitle: "별그대 실시간 하늘",
                hubDescription: "별그대 관측소 3D 천문 엔진(천구·지구·땅에서 보는 하늘)과 NASA/웹/허블 천문 사진 랜덤 갤러리를 바탕화면과 화면보호기로 표시합니다.",
                subtitle: "9,096개의 별·은하수·행성·달의 위상과 NASA 지구의 실시간 밤낮, 그리고 NASA/제임스 웹/허블 천문 사진을 바탕화면과 화면보호기로 즐길 수 있습니다.",
                previewSection: "실시간 3D · NASA 사진 미리보기",
                previewHint: "미리보기 화면을 드래그해 시점을 돌리고 스크롤 또는 버튼으로 확대·축소하면 바탕화면과 화면보호기에 그대로 저장됩니다.",
                previewCameraSyncedNote: "현재 확대·시점이 바탕화면·화면보호기에 자동 저장됩니다.",
                zoomInButton: "확대",
                zoomOutButton: "축소",
                resetViewButton: "시점 초기화",
                wallpaperSection: "실시간 바탕화면",
                wallpaperEnableToggle: "실시간 하늘 바탕화면 사용",
                wallpaperModeLabel: "바탕화면 보기 모드",
                wallpaperAllDisplaysToggle: "모든 디스플레이 자동 적용 (확장·보조 포함)",
                wallpaperFPSLabel: "바탕화면 갱신 주기 (프레임 속도)",
                wallpaperCycleIntervalLabel: "바탕화면 전환 간격",
                wallpaperPauseFullscreenToggle: "전체화면 앱 사용 시 자동 일시정지",
                wallpaperHUDToggle: "바탕화면에 시계·관측 정보 표시",
                lockScreenToggle: "잠금화면에도 별그대 화면 표시",
                lockScreenCaption: "현재 별그대 3D 하늘·지구 또는 NASA 사진을 고해상도 배경으로 자동 동기화해 macOS 잠금화면에 표시합니다.",
                applyStaticWallpaperButton: "현재 시점을 정지 바탕화면으로 적용",
                applyNASAPhotoStaticButton: "현재 NASA 사진을 정지 바탕화면으로 적용",
                staticWallpaperApplying: "바탕화면 이미지 준비 중…",
                staticWallpaperSuccess: "현재 이미지를 macOS 정지 바탕화면으로 적용했습니다.",
                staticWallpaperFailed: "정지 바탕화면 적용에 실패했습니다.",
                screenSaverSection: "실시간 화면보호기",
                screenSaverEnableToggle: "유휴 시 실시간 하늘 화면보호기 시작",
                screenSaverModeLabel: "화면보호기 보기 모드",
                screenSaverIdleLabel: "자동 시작 대기 시간",
                screenSaverFPSLabel: "화면보호기 프레임 속도",
                screenSaverHUDToggle: "화면보호기에 시계·관측 정보 표시",
                startScreenSaverButton: "지금 화면보호기 미리보기",
                screenSaverDismissHint: "화면보호기가 켜진 상태에서 키 입력이나 마우스 클릭·이동 시 즉시 해제됩니다.",
                nasaGallerySection: "NASA 천문 사진 랜덤 갤러리",
                nasaPhotoIntervalLabel: "랜덤 사진 전환 간격",
                nasaPhotoCaptionToggle: "천체 이름·망원경 출처 자막 표시",
                nasaPhotoKenBurnsToggle: "부드러운 슬로우 줌 효과 (Ken Burns)",
                nasaNextRandomButton: "다음 랜덤 NASA 사진",
                nasaOpenSourceButton: "공식 원본 페이지",
                nasaLoadingPhoto: "NASA 고화질 천문 사진을 불러오는 중…",
                nasaCatalogSummaryFormat: "선별된 NASA · 제임스 웹 · 허블 · 카시니 공식 천문 사진 %d점 (로컬 캐시 자동 관리)",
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
                autoDriftToggle: "부드러운 자동 카메라 회전 (바탕화면·화면보호기)",
                groundDirectionLabel: "바라보는 방향 (땅 모드)",
                altitudeLabel: "고도 각도",
                fovLabel: "시야각 (FOV)",
                attributionFooter: "별그대 관측소 3D 천문 엔진 기반 · Yale Bright Star Catalog, IAU, Stellarium, GeoNames, NASA Blue/Black Marble, NASA LRO, ESA/Gaia/DPAC 및 NASA·ESA/Webb·Hubble 공식 공개 천문 사진을 사용합니다.",
                commandStartScreenSaver: "별그대 실시간 하늘 화면보호기 시작",
                commandToggleWallpaper: "별그대 실시간 하늘 바탕화면 켜기/끄기",
                commandNextNASAPhoto: "다음 랜덤 NASA 천문 사진으로 변경",
                chipStatusRunning: "실시간 표시 중",
                chipStatusReady: "대기 중",
                modeGround: "땅에서 보는 하늘",
                modeSpace: "천구",
                modeEarth: "지구",
                modeCycle: "자동 순환 (하늘·지구·천구)",
                modeNASAPhoto: "NASA 천문 사진 (랜덤)",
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
            hubDescription: "Real-time 3D celestial sphere, Earth, ground sky, and random curated NASA/JWST/Hubble astronomy photo live desktop wallpaper and screen saver.",
            subtitle: "Renders 9,096 stars, Milky Way, planets, lunar phases, real-time day/night Earth offline in 3D, plus curated NASA, Webb, and Hubble space photography.",
            previewSection: "Live 3D & NASA Photo Preview",
            previewHint: "Drag inside the preview to orbit or pan and scroll or use buttons to zoom. Your exact view is saved for both wallpaper and screen saver.",
            previewCameraSyncedNote: "Zoom and camera angle are synced automatically to wallpaper and screen saver.",
            zoomInButton: "Zoom In",
            zoomOutButton: "Zoom Out",
            resetViewButton: "Reset View",
            wallpaperSection: "Live Desktop Wallpaper",
            wallpaperEnableToggle: "Enable live sky desktop wallpaper",
            wallpaperModeLabel: "Wallpaper view mode",
            wallpaperAllDisplaysToggle: "Applied to all displays (including extended)",
            wallpaperFPSLabel: "Wallpaper frame rate",
            wallpaperPauseFullscreenToggle: "Pause automatically behind fullscreen apps",
            wallpaperHUDToggle: "Show clock and observatory info on wallpaper",
            applyStaticWallpaperButton: "Capture & Apply Current View as Static Wallpaper",
            applyNASAPhotoStaticButton: "Apply Current NASA Photo as Static Wallpaper",
            staticWallpaperApplying: "Preparing wallpaper image…",
            staticWallpaperSuccess: "Applied current sky image as your macOS static wallpaper.",
            staticWallpaperFailed: "Could not prepare or apply the static wallpaper image.",
            screenSaverSection: "Live Screen Saver",
            screenSaverEnableToggle: "Start live sky screen saver when idle",
            screenSaverModeLabel: "Screen saver view mode",
            screenSaverIdleLabel: "Start after inactivity",
            screenSaverFPSLabel: "Screen saver frame rate",
            screenSaverHUDToggle: "Show clock and observatory HUD",
            startScreenSaverButton: "Preview Screen Saver Now",
            screenSaverDismissHint: "Any key press, click, or mouse movement immediately dismisses the screen saver.",
            nasaGallerySection: "NASA Random Space Photo Gallery",
            nasaPhotoIntervalLabel: "Random photo rotation interval",
            nasaPhotoCaptionToggle: "Show object title and telescope credit",
            nasaPhotoKenBurnsToggle: "Gentle slow zoom motion (Ken Burns)",
            nasaNextRandomButton: "Next Random NASA Photo",
            nasaOpenSourceButton: "Official Source",
            nasaLoadingPhoto: "Loading high-resolution NASA astronomy photo…",
            nasaCatalogSummaryFormat: "%d curated official NASA, James Webb, Hubble, and Cassini space photographs (bounded local disk cache)",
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
            autoDriftToggle: "Gentle automatic camera drift (wallpaper & screen saver)",
            groundDirectionLabel: "Compass direction (Ground)",
            altitudeLabel: "Altitude angle",
            fovLabel: "Field of view (FOV)",
            attributionFooter: "Powered by the Sky Observatory 3D engine with open scientific data (Yale Bright Star Catalog, IAU, Stellarium, GeoNames, NASA Blue/Black Marble, NASA LRO, ESA/Gaia/DPAC) and curated NASA, ESA/Webb, and Hubble public imagery.",
            commandStartScreenSaver: "Start Sky Observatory Screen Saver",
            commandToggleWallpaper: "Toggle Sky Observatory Live Wallpaper",
            commandNextNASAPhoto: "Switch to Next Random NASA Space Photo",
            chipStatusRunning: "Live active",
            chipStatusReady: "Standby",
            modeGround: "Ground Sky",
            modeSpace: "Celestial Sphere",
            modeEarth: "Live Earth",
            modeCycle: "Auto Cycle (Sky, Earth, Sphere)",
            modeNASAPhoto: "NASA Space Photos (Random)",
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
