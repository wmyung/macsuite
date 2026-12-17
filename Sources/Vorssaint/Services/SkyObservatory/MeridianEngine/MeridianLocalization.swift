// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Global 10-language localization covering >95% of Mac App Store revenue markets,
/// plus automatic macOS system locale detection (`system`).
public enum MeridianLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system = "system"
    case en     = "en"
    case ko     = "ko"
    case ja     = "ja"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case es     = "es"
    case fr     = "fr"
    case de     = "de"
    case ptBR   = "pt-BR"
    case it     = "it"

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .system: return "Auto (System)"
        case .en:     return "English"
        case .ko:     return "한국어"
        case .ja:     return "日本語"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .es:     return "Español"
        case .fr:     return "Français"
        case .de:     return "Deutsch"
        case .ptBR:   return "Português"
        case .it:     return "Italiano"
        }
    }

    public var shortCode: String {
        switch self {
        case .system: return resolved.shortCode
        case .en:     return "EN"
        case .ko:     return "KO"
        case .ja:     return "JA"
        case .zhHans: return "简中"
        case .zhHant: return "繁中"
        case .es:     return "ES"
        case .fr:     return "FR"
        case .de:     return "DE"
        case .ptBR:   return "PT"
        case .it:     return "IT"
        }
    }

    public var resolved: MeridianLanguage {
        guard self == .system else { return self }
        for pref in Locale.preferredLanguages {
            let lower = pref.lowercased()
            if lower.hasPrefix("ko") { return .ko }
            if lower.hasPrefix("ja") { return .ja }
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") { return .zhHant }
            if lower.hasPrefix("zh") { return .zhHans }
            if lower.hasPrefix("es") { return .es }
            if lower.hasPrefix("fr") { return .fr }
            if lower.hasPrefix("de") { return .de }
            if lower.hasPrefix("pt") { return .ptBR }
            if lower.hasPrefix("it") { return .it }
            if lower.hasPrefix("en") { return .en }
        }
        return .en
    }
}

public enum MeridianL10nKey: String, Sendable {
    case appSubtitle
    case tabObservatory
    case tabTelemetry
    case tabWallpaper
    case tabProCredits
    case sectionModes
    case enableLiveWallpaper
    case stopLiveWallpaper
    case screensaver
    case searchSky
    case searchPlaceholder
    case now
    case tonightsSky
    case syncLockScreen
    case export4KPoster
    case close
    case liveTelemetryTitle
    case liveTelemetrySubtitle
    case syncNow
    case metricKp
    case metricSolarWind
    case metricFlare
    case metricISS
    case upcomingAsteroids
    case upcomingISSPasses
    case activeSpaceAlerts
    case wallpaperSettingsTitle
    case displaysPowerCard
    case toggleLiveWallpaper
    case toggleAllDisplays
    case toggleFullscreenPause
    case toggleThermalThrottle
    case refreshCadence
    case resourceFootprintHint
    case horizonLayersCard
    case horizonTerrain
    case layerStars
    case layerConLines
    case layerConNames
    case layerAsterisms
    case layerDSO
    case layerMilkyWay
    case layerAurora
    case layerISS
    case layerTwinkle
    case layerRedNight
    case lightPollution
    case labelDensity
    case soundscapeCard
    case toggleSoundscape
    case toggleSolarSonify
    case volume
    case sleepTimer
    case off
    case proSubtitle
    case proActive
    case tierMonthly
    case tierYearly
    case tierLifetime
    case tierMonthlySub
    case tierYearlySub
    case tierLifetimeSub
    case choosePlan
    case restorePurchases
    case creditsTitle
    case nonAffiliationNotice
    case openStudio
    case quit
    case languageLabel
    case sun
    case moon
    case issName
    case fireball
    case tierYearlyNoTrial
    case privacyPolicy
    case termsOfUse
    case subscriptionLegalNotice
    case proRequiredNotice
    case emptyAsteroids
    case emptyISSPasses
    case emptyAlerts
    case zenDrift
    case exitZenDrift
    case pinToWallpaper
    case livePulseTab
    case tonightTab
    case layerDepthClock
    case layerLiveClouds
    case layerEarthEvents
    case toggleTimelapse
    case toggleCosmicAlerts
    case unitPerMonth
    case unitPerYear
    case autoJourney
    case pinnedNotice
    case liveEarthPulseCard
    case particleChamberCaption
}

public enum MeridianL10n {
    public static func t(_ key: MeridianL10nKey, lang: MeridianLanguage) -> String {
        let r = lang.resolved
        return table[key]?[r] ?? table[key]?[.en] ?? key.rawValue
    }

    public static func modeTitle(_ mode: ObservatoryMode, lang: MeridianLanguage) -> String {
        switch (mode, lang.resolved) {
        case (.particleChamber, .ko): return "입자 관측 · 우주선"
        case (.particleChamber, .ja): return "粒子チャンバー"
        case (.particleChamber, .zhHans): return "宇宙粒子室"
        case (.particleChamber, .zhHant): return "宇宙粒子室"
        case (.particleChamber, .es): return "Pulso Cuántico"
        case (.particleChamber, .fr): return "Chambre à Particules"
        case (.particleChamber, .de): return "Teilchenkammer"
        case (.particleChamber, .ptBR): return "Pulso Quântico"
        case (.particleChamber, .it): return "Camera a Particelle"
        case (.particleChamber, _): return "Particle Pulse"

        case (.horizon, .ko): return "지평선 하늘"
        case (.horizon, .ja): return "地平線天文台"
        case (.horizon, .zhHans): return "地平线天文台"
        case (.horizon, .zhHant): return "地平線天文台"
        case (.horizon, .es): return "Horizonte"
        case (.horizon, .fr): return "Horizon"
        case (.horizon, .de): return "Horizont"
        case (.horizon, .ptBR): return "Horizonte"
        case (.horizon, .it): return "Orizzonte"
        case (.horizon, _): return "Horizon"

        case (.livingEarth, .ko): return "살아있는 지구"
        case (.livingEarth, .ja): return "リアルタイム地球"
        case (.livingEarth, .zhHans): return "实时地球"
        case (.livingEarth, .zhHant): return "即時地球"
        case (.livingEarth, .es): return "Tierra Viva"
        case (.livingEarth, .fr): return "Terre Vivante"
        case (.livingEarth, .de): return "Lebendige Erde"
        case (.livingEarth, .ptBR): return "Terra Viva"
        case (.livingEarth, .it): return "Terra Viva"
        case (.livingEarth, _): return "Living Earth"

        case (.celestialSphere, .ko): return "천구"
        case (.celestialSphere, .ja): return "天球儀"
        case (.celestialSphere, .zhHans): return "天球仪"
        case (.celestialSphere, .zhHant): return "天球儀"
        case (.celestialSphere, .es): return "Esfera Celeste"
        case (.celestialSphere, .fr): return "Sphère Céleste"
        case (.celestialSphere, .de): return "Himmelskugel"
        case (.celestialSphere, .ptBR): return "Esfera Celeste"
        case (.celestialSphere, .it): return "Sfera Celeste"
        case (.celestialSphere, _): return "Celestial Sphere"

        case (.solarSystem, .ko): return "태양계 오러리"
        case (.solarSystem, .ja): return "太陽系オーラリー"
        case (.solarSystem, .zhHans): return "太阳系仪"
        case (.solarSystem, .zhHant): return "太陽系儀"
        case (.solarSystem, .es): return "Sistema Solar"
        case (.solarSystem, .fr): return "Système Solaire"
        case (.solarSystem, .de): return "Sonnensystem"
        case (.solarSystem, .ptBR): return "Sistema Solar"
        case (.solarSystem, .it): return "Sistema Solare"
        case (.solarSystem, _): return "Solar System"

        case (.liveSun, .ko): return "실시간 태양"
        case (.liveSun, .ja): return "リアルタイム太陽"
        case (.liveSun, .zhHans): return "实时太阳"
        case (.liveSun, .zhHant): return "即時太陽"
        case (.liveSun, .es): return "Sol en Vivo"
        case (.liveSun, .fr): return "Soleil en Direct"
        case (.liveSun, .de): return "Live-Sonne"
        case (.liveSun, .ptBR): return "Sol ao Vivo"
        case (.liveSun, .it): return "Sole in Diretta"
        case (.liveSun, _): return "Live Sun"

        case (.deepSpaceGallery, .ko): return "딥스카이 갤러리"
        case (.deepSpaceGallery, .ja): return "ディープスペース"
        case (.deepSpaceGallery, .zhHans): return "深空画廊"
        case (.deepSpaceGallery, .zhHant): return "深空畫廊"
        case (.deepSpaceGallery, .es): return "Espacio Profundo"
        case (.deepSpaceGallery, .fr): return "Ciel Profond"
        case (.deepSpaceGallery, .de): return "Deep Space"
        case (.deepSpaceGallery, .ptBR): return "Espaço Profundo"
        case (.deepSpaceGallery, .it): return "Spazio Profondo"
        case (.deepSpaceGallery, _): return "Deep Space"

        case (.retroTerminal, .ko): return "레트로 성도"
        case (.retroTerminal, .ja): return "レトロ星図"
        case (.retroTerminal, .zhHans): return "复古星图"
        case (.retroTerminal, .zhHant): return "復古星圖"
        case (.retroTerminal, .es): return "Atlas CRT"
        case (.retroTerminal, .fr): return "Atlas CRT"
        case (.retroTerminal, .de): return "CRT-Sternkarte"
        case (.retroTerminal, .ptBR): return "Atlas CRT"
        case (.retroTerminal, .it): return "Atlante CRT"
        case (.retroTerminal, _): return "CRT Atlas"
        }
    }

    public static func statusLabel(_ status: FeedHealthStatus, lang: MeridianLanguage) -> String {
        switch (status, lang.resolved) {
        case (.live, .ko): return "실시간"
        case (.live, .ja): return "ライブ"
        case (.live, .zhHans), (.live, .zhHant): return "实时"
        case (.live, .es): return "EN VIVO"
        case (.live, .fr): return "DIRECT"
        case (.live, .de): return "LIVE"
        case (.live, .ptBR): return "AO VIVO"
        case (.live, .it): return "LIVE"
        case (.live, _): return "LIVE"

        case (.cached, .ko): return "캐시됨"
        case (.cached, .ja): return "キャッシュ"
        case (.cached, .zhHans): return "已缓存"
        case (.cached, .zhHant): return "已快取"
        case (.cached, .es): return "CACHÉ"
        case (.cached, .fr): return "CACHE"
        case (.cached, .de): return "CACHE"
        case (.cached, .ptBR): return "CACHE"
        case (.cached, .it): return "CACHE"
        case (.cached, _): return "CACHED"

        case (.stale, .ko): return "지연됨"
        case (.stale, .ja): return "遅延"
        case (.stale, .zhHans): return "已过期"
        case (.stale, .zhHant): return "已過期"
        case (.stale, .es): return "DESACTUAL."
        case (.stale, .fr): return "ANCIEN"
        case (.stale, .de): return "VERALTET"
        case (.stale, .ptBR): return "ANTIGO"
        case (.stale, .it): return "DATATO"
        case (.stale, _): return "STALE"

        case (.offline, .ko): return "오프라인 계산"
        case (.offline, .ja): return "オフライン計算"
        case (.offline, .zhHans): return "离线计算"
        case (.offline, .zhHant): return "離線計算"
        case (.offline, .es): return "SIM. LOCAL"
        case (.offline, .fr): return "HORS LIGNE"
        case (.offline, .de): return "OFFLINE"
        case (.offline, .ptBR): return "OFFLINE"
        case (.offline, .it): return "OFFLINE"
        case (.offline, _): return "OFFLINE SIM"
        }
    }

    public static func planetName(_ planet: PlanetID, lang: MeridianLanguage) -> String {
        switch (planet, lang.resolved) {
        case (.mercury, .ko): return "수성"
        case (.mercury, .ja), (.mercury, .zhHans), (.mercury, .zhHant): return "水星"
        case (.mercury, .es), (.mercury, .ptBR): return "Mercúrio"
        case (.mercury, .fr): return "Mercure"
        case (.mercury, .de): return "Merkur"
        case (.mercury, .it): return "Mercurio"
        case (.mercury, _): return "Mercury"

        case (.venus, .ko): return "금성"
        case (.venus, .ja), (.venus, .zhHans), (.venus, .zhHant): return "金星"
        case (.venus, .fr): return "Vénus"
        case (.venus, .ptBR): return "Vênus"
        case (.venus, .it): return "Venere"
        case (.venus, _): return "Venus"

        case (.mars, .ko): return "화성"
        case (.mars, .ja), (.mars, .zhHans), (.mars, .zhHant): return "火星"
        case (.mars, .es), (.mars, .ptBR), (.mars, .it): return "Marte"
        case (.mars, _): return "Mars"

        case (.jupiter, .ko): return "목성"
        case (.jupiter, .ja), (.jupiter, .zhHans), (.jupiter, .zhHant): return "木星"
        case (.jupiter, .es), (.jupiter, .ptBR): return "Júpiter"
        case (.jupiter, .it): return "Giove"
        case (.jupiter, _): return "Jupiter"

        case (.saturn, .ko): return "토성"
        case (.saturn, .ja), (.saturn, .zhHans), (.saturn, .zhHant): return "土星"
        case (.saturn, .es), (.saturn, .ptBR), (.saturn, .it): return "Saturno"
        case (.saturn, .fr): return "Saturne"
        case (.saturn, _): return "Saturn"

        case (.uranus, .ko): return "천왕성"
        case (.uranus, .ja), (.uranus, .zhHans), (.uranus, .zhHant): return "天王星"
        case (.uranus, .es), (.uranus, .ptBR), (.uranus, .it): return "Urano"
        case (.uranus, _): return "Uranus"

        case (.neptune, .ko): return "해왕성"
        case (.neptune, .ja), (.neptune, .zhHans), (.neptune, .zhHant): return "海王星"
        case (.neptune, .es): return "Neptuno"
        case (.neptune, .de): return "Neptun"
        case (.neptune, .ptBR): return "Netuno"
        case (.neptune, .it): return "Nettuno"
        case (.neptune, _): return "Neptune"

        case (.pluto, .ko): return "명왕성"
        case (.pluto, .ja), (.pluto, .zhHans), (.pluto, .zhHant): return "冥王星"
        case (.pluto, .es): return "Plutón"
        case (.pluto, .fr): return "Pluton"
        case (.pluto, .ptBR): return "Plutão"
        case (.pluto, .it): return "Plutone"
        case (.pluto, _): return "Pluto"
        }
    }

    public static func cadenceLabel(_ c: RefreshCadence, lang: MeridianLanguage) -> String {
        switch lang.resolved {
        case .ko: return c.labelKo
        case .ja:
            switch c {
            case .fps60: return "60 FPS（滑らか）"
            case .fps30: return "30 FPS（バランス）"
            case .fps15: return "15 FPS（省電力）"
            case .every1m: return "1分ごと（超省電力）"
            case .every5m: return "5分ごと"
            case .every10m: return "10分ごと"
            case .every15m: return "15分ごと"
            case .every30m: return "30分ごと"
            case .every1h: return "1時間ごと"
            case .every6h: return "6時間ごと"
            case .daily24h: return "24時間ごと"
            }
        case .zhHans:
            switch c {
            case .fps60: return "60 FPS（流畅）"
            case .fps30: return "30 FPS（均衡）"
            case .fps15: return "15 FPS（省电）"
            case .every1m: return "每1分钟（超低功耗）"
            case .every5m: return "每5分钟"
            case .every10m: return "每10分钟"
            case .every15m: return "每15分钟"
            case .every30m: return "每30分钟"
            case .every1h: return "每1小时"
            case .every6h: return "每6小时"
            case .daily24h: return "每24小时"
            }
        case .zhHant:
            switch c {
            case .fps60: return "60 FPS（流暢）"
            case .fps30: return "30 FPS（均衡）"
            case .fps15: return "15 FPS（省電）"
            case .every1m: return "每1分鐘（超低功耗）"
            case .every5m: return "每5分鐘"
            case .every10m: return "每10分鐘"
            case .every15m: return "每15分鐘"
            case .every30m: return "每30分鐘"
            case .every1h: return "每1小時"
            case .every6h: return "每6小時"
            case .daily24h: return "每24小時"
            }
        case .es:
            switch c {
            case .fps60: return "60 FPS (Fluido)"
            case .fps30: return "30 FPS (Equilibrado)"
            case .fps15: return "15 FPS (Bajo consumo)"
            case .every1m: return "Cada 1 min (Ultra ahorro)"
            case .every5m: return "Cada 5 min"
            case .every10m: return "Cada 10 min"
            case .every15m: return "Cada 15 min"
            case .every30m: return "Cada 30 min"
            case .every1h: return "Cada 1 hora"
            case .every6h: return "Cada 6 horas"
            case .daily24h: return "Cada 24 horas"
            }
        case .fr:
            switch c {
            case .fps60: return "60 FPS (Fluide)"
            case .fps30: return "30 FPS (Équilibré)"
            case .fps15: return "15 FPS (Éco)"
            case .every1m: return "Toutes les 1 min (Ultra-éco)"
            case .every5m: return "Toutes les 5 min"
            case .every10m: return "Toutes les 10 min"
            case .every15m: return "Toutes les 15 min"
            case .every30m: return "Toutes les 30 min"
            case .every1h: return "Toutes les heures"
            case .every6h: return "Toutes les 6 h"
            case .daily24h: return "Toutes les 24 h"
            }
        case .de:
            switch c {
            case .fps60: return "60 FPS (Flüssig)"
            case .fps30: return "30 FPS (Ausgewogen)"
            case .fps15: return "15 FPS (Energiesparen)"
            case .every1m: return "Alle 1 Min. (Ultra-Sparmodus)"
            case .every5m: return "Alle 5 Min."
            case .every10m: return "Alle 10 Min."
            case .every15m: return "Alle 15 Min."
            case .every30m: return "Alle 30 Min."
            case .every1h: return "Stündlich"
            case .every6h: return "Alle 6 Stunden"
            case .daily24h: return "Alle 24 Stunden"
            }
        case .ptBR:
            switch c {
            case .fps60: return "60 FPS (Fluido)"
            case .fps30: return "30 FPS (Equilibrado)"
            case .fps15: return "15 FPS (Econômico)"
            case .every1m: return "A cada 1 min (Ultra-econ.)"
            case .every5m: return "A cada 5 min"
            case .every10m: return "A cada 10 min"
            case .every15m: return "A cada 15 min"
            case .every30m: return "A cada 30 min"
            case .every1h: return "A cada 1 hora"
            case .every6h: return "A cada 6 horas"
            case .daily24h: return "A cada 24 horas"
            }
        case .it:
            switch c {
            case .fps60: return "60 FPS (Fluido)"
            case .fps30: return "30 FPS (Bilanciato)"
            case .fps15: return "15 FPS (Risparmio)"
            case .every1m: return "Ogni 1 min (Ultra-risparmio)"
            case .every5m: return "Ogni 5 min"
            case .every10m: return "Ogni 10 min"
            case .every15m: return "Ogni 15 min"
            case .every30m: return "Ogni 30 min"
            case .every1h: return "Ogni ora"
            case .every6h: return "Ogni 6 ore"
            case .daily24h: return "Ogni 24 ore"
            }
        default:
            return c.labelEn
        }
    }

    public static func terrainStyleLabel(_ st: HorizonTerrainStyle, lang: MeridianLanguage) -> String {
        switch (st, lang.resolved) {
        case (.realDEM, .ko): return "실제 55 km 지형 (Copernicus DEM)"
        case (.realDEM, .ja): return "実地形 55 km (Copernicus DEM)"
        case (.realDEM, .zhHans): return "真实 55 km 地形 (Copernicus DEM)"
        case (.realDEM, .zhHant): return "真實 55 km 地形 (Copernicus DEM)"
        case (.realDEM, .es): return "Relieve real 55 km (Copernicus DEM)"
        case (.realDEM, .fr): return "Relief réel 55 km (Copernicus DEM)"
        case (.realDEM, .de): return "Echtes 55-km-Gelände (Copernicus DEM)"
        case (.realDEM, .ptBR): return "Relevo real 55 km (Copernicus DEM)"
        case (.realDEM, .it): return "Rilievo reale 55 km (Copernicus DEM)"
        case (.realDEM, _): return "Real 55 km Terrain (Copernicus DEM)"

        case (.mountains, .ko): return "산 능선 (오프라인)"
        case (.mountains, .ja): return "山脈シルエット"
        case (.mountains, .zhHans): return "山脉轮廓"
        case (.mountains, .zhHant): return "山脈輪廓"
        case (.mountains, .es): return "Cordillera"
        case (.mountains, .fr): return "Crêtes montagneuses"
        case (.mountains, .de): return "Bergkämme"
        case (.mountains, .ptBR): return "Montanhas"
        case (.mountains, .it): return "Crinali montuosi"
        case (.mountains, _): return "Mountain Ridges"

        case (.city, .ko): return "도시 실루엣"
        case (.city, .ja): return "都市スカイライン"
        case (.city, .zhHans): return "城市天际线"
        case (.city, .zhHant): return "城市天際線"
        case (.city, .es): return "Silueta urbana"
        case (.city, .fr): return "Horizon urbain"
        case (.city, .de): return "Stadtsilhouette"
        case (.city, .ptBR): return "Horizonte urbano"
        case (.city, .it): return "Profilo urbano"
        case (.city, _): return "City Skyline"

        case (.sea, .ko): return "수평선 바다"
        case (.sea, .ja): return "水平線（海）"
        case (.sea, .zhHans): return "海平面"
        case (.sea, .zhHant): return "海平面"
        case (.sea, .es): return "Mar abierto"
        case (.sea, .fr): return "Océan ouvert"
        case (.sea, .de): return "Offenes Meer"
        case (.sea, .ptBR): return "Mar aberto"
        case (.sea, .it): return "Mare aperto"
        case (.sea, _): return "Open Ocean"

        case (.none, .ko): return "지평선 숨김"
        case (.none, .ja): return "非表示"
        case (.none, .zhHans): return "隐藏"
        case (.none, .zhHant): return "隱藏"
        case (.none, .es): return "Oculto"
        case (.none, .fr): return "Masqué"
        case (.none, .de): return "Ausgeblendet"
        case (.none, .ptBR): return "Oculto"
        case (.none, .it): return "Nascosto"
        case (.none, _): return "Hidden"
        }
    }

    public static func solarChannelLabel(_ ch: LiveSolarChannel, lang: MeridianLanguage) -> String {
        switch (ch, lang.resolved) {
        case (_, .ko): return ch.titleKo
        case (.sdoAIA171, .ja): return "NASA SDO · 171 Å 黄金コロナ"
        case (.sdoAIA193, .ja): return "NASA SDO · 193 Å コロナホール"
        case (.sdoAIA304, .ja): return "NASA SDO · 304 Å プロミネンス"
        case (.noaaSUVI195, .ja): return "NOAA GOES-19 · SUVI 195 Å"
        case (.noaaCCOR2, .ja): return "NOAA SWFO-L1 · CCOR-2 コロナグラフ"
        case (.noaaCCOR1, .ja): return "NOAA GOES-19 · CCOR-1 コロナグラフ"
        case (.sohoLASCOC3, .ja): return "SOHO · LASCO C3 コロナグラフ"
        case (.sdoAIA171, .zhHans), (.sdoAIA171, .zhHant): return "NASA SDO · 171 Å 日冕环"
        case (.sdoAIA193, .zhHans), (.sdoAIA193, .zhHant): return "NASA SDO · 193 Å 冕洞"
        case (.sdoAIA304, .zhHans), (.sdoAIA304, .zhHant): return "NASA SDO · 304 Å 日珥"
        case (.noaaCCOR2, .zhHans), (.noaaCCOR2, .zhHant): return "NOAA SWFO-L1 · CCOR-2 日冕仪"
        case (.noaaCCOR1, .zhHans), (.noaaCCOR1, .zhHant): return "NOAA GOES-19 · CCOR-1 日冕仪"
        default: return ch.titleEn
        }
    }

    public static func earthSatelliteLabel(_ sat: LiveEarthSatellite, lang: MeridianLanguage) -> String {
        switch (sat, lang.resolved) {
        case (_, .ko): return sat.titleKo
        case (.composite3D, .ja): return "3D リアルタイム地球 + オーロラ・ISS"
        case (.goes19East, .ja): return "NOAA GOES-19 地球全円盤（米州）"
        case (.goes18West, .ja): return "NOAA GOES-18 地球全円盤（太平洋）"
        case (.dscovrEPIC, .ja): return "NASA DSCOVR EPIC（L1 昼間地球）"
        case (.composite3D, .zhHans): return "3D 实时地球 + 极光与 ISS"
        case (.composite3D, .zhHant): return "3D 即時地球 + 極光與 ISS"
        case (.composite3D, .de): return "3D Lebendige Erde + Polarlicht & ISS"
        case (.composite3D, .fr): return "Terre 3D + Aurores & ISS"
        case (.composite3D, .es): return "Tierra 3D + Aurora e ISS"
        case (.composite3D, .ptBR): return "Terra 3D + Aurora e ISS"
        case (.composite3D, .it): return "Terra 3D + Aurora e ISS"
        default: return sat.titleEn
        }
    }

    private static let table: [MeridianL10nKey: [MeridianLanguage: String]] = [
        .appSubtitle: [
            .en: "Live Cosmos Observatory",
            .ko: "실시간 천문 관측소 · 배경화면",
            .ja: "リアルタイム天文台・壁紙",
            .zhHans: "实时天文台 · 动态壁纸",
            .zhHant: "即時天文台 · 動態桌布",
            .es: "Observatorio Cósmico en Vivo",
            .fr: "Observatoire Cosmique en Direct",
            .de: "Live-Kosmos-Observatorium",
            .ptBR: "Observatório Cósmico ao Vivo",
            .it: "Osservatorio Cosmico dal Vivo",
        ],
        .tabObservatory: [
            .en: "Observatory", .ko: "관측소", .ja: "天文台", .zhHans: "天文台", .zhHant: "天文台",
            .es: "Observatorio", .fr: "Observatoire", .de: "Observatorium", .ptBR: "Observatório", .it: "Osservatorio",
        ],
        .tabTelemetry: [
            .en: "Live Telemetry", .ko: "실시간 우주 데이터", .ja: "宇宙気象データ", .zhHans: "实时空间数据", .zhHant: "即時太空數據",
            .es: "Telemetría en Vivo", .fr: "Télémétrie Live", .de: "Live-Telemetrie", .ptBR: "Telemetria ao Vivo", .it: "Telemetria Live",
        ],
        .tabWallpaper: [
            .en: "Wallpaper & Audio", .ko: "배경화면 · 사운드", .ja: "壁紙・サウンド", .zhHans: "壁纸与音频", .zhHant: "桌布與音效",
            .es: "Fondo y Audio", .fr: "Fond d'écran & Audio", .de: "Hintergrund & Audio", .ptBR: "Papel de Parede & Áudio", .it: "Sfondo e Audio",
        ],
        .tabProCredits: [
            .en: "Pro & Credits", .ko: "Pro · 출처", .ja: "Pro・クレジット", .zhHans: "Pro 与鸣谢", .zhHant: "Pro 與致謝",
            .es: "Pro y Créditos", .fr: "Pro & Crédits", .de: "Pro & Quellen", .ptBR: "Pro e Créditos", .it: "Pro e Crediti",
        ],
        .sectionModes: [
            .en: "OBSERVATORY MODES", .ko: "관측 모드", .ja: "観測モード", .zhHans: "观测模式", .zhHant: "觀測模式",
            .es: "MODOS DE OBSERVACIÓN", .fr: "MODES D'OBSERVATION", .de: "BEOBACHTUNGSMODI", .ptBR: "MODOS DE OBSERVAÇÃO", .it: "MODALITÀ OSSERVAZIONE",
        ],
        .enableLiveWallpaper: [
            .en: "Enable Live Wallpaper", .ko: "라이브 배경화면 적용", .ja: "ライブ壁紙を有効化", .zhHans: "启用动态壁纸", .zhHant: "啟用動態桌布",
            .es: "Activar Fondo Vivo", .fr: "Activer le fond animé", .de: "Live-Hintergrund starten", .ptBR: "Ativar Papel de Parede", .it: "Attiva Sfondo Live",
        ],
        .stopLiveWallpaper: [
            .en: "Stop Live Wallpaper", .ko: "라이브 배경화면 중지", .ja: "ライブ壁紙を停止", .zhHans: "停止动态壁纸", .zhHant: "停止動態桌布",
            .es: "Detener Fondo Vivo", .fr: "Arrêter le fond animé", .de: "Live-Hintergrund stoppen", .ptBR: "Parar Papel de Parede", .it: "Ferma Sfondo Live",
        ],
        .screensaver: [
            .en: "Screensaver", .ko: "스크린세이버", .ja: "スクリーンセーバー", .zhHans: "屏保模式", .zhHant: "螢幕保護",
            .es: "Salvapantallas", .fr: "Économiseur", .de: "Bildschirmschoner", .ptBR: "Protetor de Tela", .it: "Salvaschermo",
        ],
        .searchSky: [
            .en: "Search Sky", .ko: "천체 검색", .ja: "天体検索", .zhHans: "搜索天体", .zhHant: "搜尋天體",
            .es: "Buscar Cielo", .fr: "Chercher", .de: "Himmel suchen", .ptBR: "Buscar Céu", .it: "Cerca Cielo",
        ],
        .searchPlaceholder: [
            .en: "Search star, constellation, M31, Saturn…",
            .ko: "별·별자리·메시에·행성 검색 (예: 오리온, M31, 시리우스)",
            .ja: "恒星・星座・M31・惑星を検索…",
            .zhHans: "搜索恒星、星座、M31、行星…",
            .zhHant: "搜尋恆星、星座、M31、行星…",
            .es: "Buscar estrella, constelación, M31, Saturno…",
            .fr: "Chercher étoile, constellation, M31, Saturne…",
            .de: "Stern, Sternbild, M31, Saturn suchen…",
            .ptBR: "Buscar estrela, constelação, M31, Saturno…",
            .it: "Cerca stella, costellazione, M31, Saturno…",
        ],
        .now: [
            .en: "NOW", .ko: "지금", .ja: "現在", .zhHans: "现在", .zhHant: "現在",
            .es: "AHORA", .fr: "MAINT.", .de: "JETZT", .ptBR: "AGORA", .it: "ORA",
        ],
        .tonightsSky: [
            .en: "Tonight's Sky", .ko: "오늘 밤의 하늘", .ja: "今夜の星空", .zhHans: "今晚星空", .zhHant: "今晚星空",
            .es: "El Cielo de Hoy", .fr: "Le Ciel de ce Soir", .de: "Himmel heute Nacht", .ptBR: "O Céu de Hoje", .it: "Il Cielo di Stasera",
        ],
        .syncLockScreen: [
            .en: "Apply Static Desktop Wallpaper", .ko: "정적 데스크톱 배경화면 적용", .ja: "静止画デスクトップ壁紙を適用", .zhHans: "应用静态桌面壁纸", .zhHant: "套用靜態桌面桌布",
            .es: "Aplicar Fondo Estático", .fr: "Appliquer en fond statique", .de: "Statisches Hintergrundbild setzen", .ptBR: "Aplicar Fundo Estático", .it: "Applica Sfondo Statico",
        ],
        .export4KPoster: [
            .en: "Export Share Poster", .ko: "천문 포스터 카드 저장", .ja: "天体ポスターを保存", .zhHans: "导出星空海报", .zhHant: "匯出星空海報",
            .es: "Exportar Póster", .fr: "Exporter Affiche", .de: "Poster exportieren", .ptBR: "Exportar Pôster", .it: "Esporta Poster",
        ],
        .close: [
            .en: "Close", .ko: "닫기", .ja: "閉じる", .zhHans: "关闭", .zhHant: "關閉",
            .es: "Cerrar", .fr: "Fermer", .de: "Schließen", .ptBR: "Fechar", .it: "Chiudi",
        ],
        .liveTelemetryTitle: [
            .en: "Live Space Observatory Telemetry", .ko: "실시간 우주 관측 텔레메트리", .ja: "リアルタイム宇宙観測テレメトリ",
            .zhHans: "实时空间观测遥测", .zhHant: "即時太空觀測遙測", .es: "Telemetría Espacial en Vivo",
            .fr: "Télémétrie Spatiale en Direct", .de: "Live-Weltraumtelemetrie", .ptBR: "Telemetria Espacial ao Vivo", .it: "Telemetria Spaziale Live",
        ],
        .liveTelemetrySubtitle: [
            .en: "Official Public Domain feeds from NOAA SWPC, NASA SDO/ISS, and NASA/JPL CNEOS",
            .ko: "NOAA SWPC · NASA SDO/ISS · NASA/JPL CNEOS 공식 퍼블릭 도메인 피드",
            .ja: "NOAA SWPC・NASA SDO/ISS・NASA/JPL CNEOS 公式パブリックドメインデータ",
            .zhHans: "来自 NOAA SWPC、NASA SDO/ISS 与 NASA/JPL CNEOS 的官方公有领域数据",
            .zhHant: "來自 NOAA SWPC、NASA SDO/ISS 與 NASA/JPL CNEOS 的官方公有領域數據",
            .es: "Datos oficiales de dominio público de NOAA SWPC, NASA SDO/ISS y NASA/JPL CNEOS",
            .fr: "Flux officiels du domaine public : NOAA SWPC, NASA SDO/ISS et NASA/JPL CNEOS",
            .de: "Offizielle Public-Domain-Daten von NOAA SWPC, NASA SDO/ISS und NASA/JPL CNEOS",
            .ptBR: "Dados oficiais de domínio público da NOAA SWPC, NASA SDO/ISS e NASA/JPL CNEOS",
            .it: "Feed ufficiali di pubblico dominio da NOAA SWPC, NASA SDO/ISS e NASA/JPL CNEOS",
        ],
        .syncNow: [
            .en: "Sync Now", .ko: "지금 동기화", .ja: "今すぐ更新", .zhHans: "立即同步", .zhHant: "立即同步",
            .es: "Sincronizar", .fr: "Actualiser", .de: "Aktualisieren", .ptBR: "Sincronizar", .it: "Aggiorna",
        ],
        .metricKp: [
            .en: "PLANETARY Kp", .ko: "지자기 Kp 지수", .ja: "地磁気 Kp 指数", .zhHans: "地磁 Kp 指数", .zhHant: "地磁 Kp 指數",
            .es: "ÍNDICE Kp", .fr: "INDICE Kp", .de: "PLANETARER Kp", .ptBR: "ÍNDICE Kp", .it: "INDICE Kp",
        ],
        .metricSolarWind: [
            .en: "SOLAR WIND (RTSW)", .ko: "실시간 태양풍 속도", .ja: "太陽風速度 (RTSW)", .zhHans: "实时太阳风 (RTSW)", .zhHant: "即時太陽風 (RTSW)",
            .es: "VIENTO SOLAR", .fr: "VENT SOLAIRE", .de: "SONNENWIND", .ptBR: "VENTO SOLAR", .it: "VENTO SOLARE",
        ],
        .metricFlare: [
            .en: "GOES X-RAY FLARE", .ko: "최신 X-ray 플레어", .ja: "太陽フレア (X線)", .zhHans: "GOES X射线耀斑", .zhHant: "GOES X射線閃焰",
            .es: "LLAMARADA SOLAR", .fr: "ÉRUPTION SOLAIRE", .de: "SONNENFLARE", .ptBR: "ERUPÇÃO SOLAR", .it: "BRILLAMENTO SOLARE",
        ],
        .metricISS: [
            .en: "ISS LIVE ORBIT", .ko: "국제우주정거장 (ISS)", .ja: "国際宇宙ステーション", .zhHans: "国际空间站实时轨道", .zhHant: "國際太空站即時軌道",
            .es: "ÓRBITA ISS", .fr: "ORBITE ISS", .de: "ISS-ORBIT LIVE", .ptBR: "ÓRBITA DA ISS", .it: "ORBITA ISS",
        ],
        .upcomingAsteroids: [
            .en: "Upcoming Near-Earth Asteroid Flybys (NASA/JPL CAD)",
            .ko: "다가오는 근지구 소행성 근접 통과 (NASA/JPL CAD)",
            .ja: "接近予定の地球近傍小惑星 (NASA/JPL CAD)",
            .zhHans: "近期近地小行星飞掠 (NASA/JPL CAD)",
            .zhHant: "近期近地小行星飛掠 (NASA/JPL CAD)",
            .es: "Próximos Asteroides Cercanos (NASA/JPL CAD)",
            .fr: "Astéroïdes géocroiseurs proches (NASA/JPL CAD)",
            .de: "Nahe Erdnahe Asteroiden (NASA/JPL CAD)",
            .ptBR: "Asteroides Próximos da Terra (NASA/JPL CAD)",
            .it: "Asteroidi Vicini alla Terra (NASA/JPL CAD)",
        ],
        .upcomingISSPasses: [
            .en: "Next 24h ISS Overhead Passes & JPL Fireballs",
            .ko: "향후 24시간 ISS 상공 통과 & JPL 화구 관측",
            .ja: "今後24時間のISS通過予測＆JPL火球観測",
            .zhHans: "未来24小时 ISS 过境与 JPL 火流星",
            .zhHant: "未來24小時 ISS 過境與 JPL 火流星",
            .es: "Pasos de la ISS (24 h) y Bólidos JPL",
            .fr: "Passages ISS (24 h) & Bolides JPL",
            .de: "ISS-Überflüge (24 h) & JPL-Feuerkugeln",
            .ptBR: "Passagens da ISS (24 h) e Bólidos JPL",
            .it: "Passaggi ISS (24 h) e Bolidi JPL",
        ],
        .activeSpaceAlerts: [
            .en: "NOAA SWPC Active Space Weather Alerts",
            .ko: "NOAA SWPC 실시간 우주날씨 경보",
            .ja: "NOAA SWPC 宇宙天気警報",
            .zhHans: "NOAA SWPC 实时空间天气警报",
            .zhHant: "NOAA SWPC 即時太空天氣警報",
            .es: "Alertas de Clima Espacial NOAA SWPC",
            .fr: "Alertes Météo Spatiale NOAA SWPC",
            .de: "NOAA SWPC Weltraumwetter-Warnungen",
            .ptBR: "Alertas de Clima Espacial NOAA SWPC",
            .it: "Allerte Meteo Spaziale NOAA SWPC",
        ],
        .wallpaperSettingsTitle: [
            .en: "Wallpaper, Power, Sky Layers & Soundscape",
            .ko: "배경화면 · 에너지 · 천문 레이어 · 우주 사운드",
            .ja: "壁紙・省電力・天体レイヤー・サウンド",
            .zhHans: "壁纸、能耗、星图图层与宇宙声景",
            .zhHant: "桌布、能耗、星圖圖層與宇宙聲景",
            .es: "Fondo, Energía, Capas del Cielo y Sonido",
            .fr: "Fond d'écran, Énergie, Calques & Ambiance",
            .de: "Hintergrund, Energie, Himmelsebenen & Klang",
            .ptBR: "Papel de Parede, Energia, Camadas e Som",
            .it: "Sfondo, Energia, Livelli Celesti e Suono",
        ],
        .displaysPowerCard: [
            .en: "Displays & Energy Discipline", .ko: "디스플레이 & 초절전 엔진", .ja: "ディスプレイと省電力エンジン",
            .zhHans: "显示器与节能引擎", .zhHant: "顯示器與節能引擎", .es: "Pantallas y Eficiencia Energética",
            .fr: "Écrans & Gestion d'Énergie", .de: "Displays & Energiemanagement", .ptBR: "Monitores e Eficiência Energética", .it: "Schermi e Gestione Energia",
        ],
        .toggleLiveWallpaper: [
            .en: "Enable Live Metal Desktop Wallpaper", .ko: "실시간 Metal 데스크톱 배경화면 활성화", .ja: "Metal ライブデスクトップ壁紙を有効にする",
            .zhHans: "启用 Metal 实时桌面壁纸", .zhHant: "啟用 Metal 即時桌面桌布", .es: "Activar Fondo de Escritorio Metal en Vivo",
            .fr: "Activer le fond d'écran Metal en direct", .de: "Live-Metal-Schreibtischhintergrund aktivieren",
            .ptBR: "Ativar Papel de Parede Metal ao Vivo", .it: "Attiva Sfondo Scrivania Metal Live",
        ],
        .toggleAllDisplays: [
            .en: "Cover All Displays (Built-in + External)", .ko: "모든 모니터 커버 (내장 + 외장 + 확장 디스플레이)", .ja: "全ディスプレイに対応（内蔵＋外部）",
            .zhHans: "覆盖全部显示器（内置 + 外接）", .zhHant: "覆蓋全部顯示器（內建 + 外接）", .es: "Cubrir todas las pantallas (integrada + externas)",
            .fr: "Couvrir tous les écrans (intégré + externes)", .de: "Alle Displays abdecken (integriert + extern)",
            .ptBR: "Cobrir todos os monitores (interno + externos)", .it: "Copri tutti gli schermi (integrato + esterni)",
        ],
        .toggleFullscreenPause: [
            .en: "Auto-Pause Per Display When Occluded by Fullscreen App", .ko: "모니터별 전체화면 앱 실행 시 자동 일시정지",
            .ja: "フルスクリーンアプリ起動時に画面ごとに自動一時停止", .zhHans: "全屏应用遮挡时按显示器自动暂停", .zhHant: "全螢幕應用遮擋時依顯示器自動暫停",
            .es: "Pausar por pantalla ante apps en pantalla completa", .fr: "Pause auto par écran en plein écran",
            .de: "Pro Display bei Vollbild-App pausieren", .ptBR: "Pausar por monitor com apps em tela cheia", .it: "Pausa per schermo con app a tutto schermo",
        ],
        .toggleThermalThrottle: [
            .en: "Auto-Throttle on Low Power Mode & Thermal State", .ko: "저전력 모드·발열 시 초절전 자동 스로틀",
            .ja: "低電力モード・発熱時に自動スロットル", .zhHans: "低电量或发热时自动降频节能", .zhHant: "低電量或發熱時自動降頻節能",
            .es: "Ahorro automático en Modo Bajo Consumo", .fr: "Réduction auto en mode économie d'énergie",
            .de: "Automatische Drosselung im Stromsparmodus", .ptBR: "Economia automática no Modo Pouca Energia", .it: "Riduzione automatica in Risparmio Energetico",
        ],
        .refreshCadence: [
            .en: "Refresh Cadence", .ko: "렌더링 주기", .ja: "更新間隔", .zhHans: "刷新频率", .zhHant: "更新頻率",
            .es: "Frecuencia de actualización", .fr: "Fréquence de rafraîchissement", .de: "Aktualisierungsrate", .ptBR: "Taxa de atualização", .it: "Frequenza di aggiornamento",
        ],
        .resourceFootprintHint: [
            .en: "Expected footprint: ~40–65 MB RAM with shared GPU textures; periodic modes (1m–24h) idle near 0% CPU.",
            .ko: "예상 리소스: 공유 Metal GPU 텍스처 사용으로 약 40–65 MB RAM; 1분–24시간 주기 선택 시 유휴 CPU 0%에 근접합니다.",
            .ja: "メモリ目安: 共有Metalテクスチャにより約40〜65MB。1分〜24時間モードでは待機時CPU使用率ほぼ0%。",
            .zhHans: "预计占用：共享 Metal GPU 纹理约 40–65 MB 内存；1分钟–24小时周期模式待机 CPU 接近 0%。",
            .zhHant: "預計佔用：共享 Metal GPU 紋理約 40–65 MB 記憶體；1分鐘–24小時週期模式待機 CPU 接近 0%。",
            .es: "Consumo estimado: ~40–65 MB RAM con texturas GPU compartidas; modos periódicos (1m–24h) casi 0% CPU.",
            .fr: "Empreinte estimée : ~40–65 Mo RAM ; les modes périodiques (1m–24h) consomment ~0 % CPU au repos.",
            .de: "Ressourcenbedarf: ~40–65 MB RAM; periodische Modi (1m–24h) verbrauchen im Leerlauf nahezu 0 % CPU.",
            .ptBR: "Consumo estimado: ~40–65 MB RAM; modos periódicos (1m–24h) consomem quase 0% de CPU.",
            .it: "Impronta stimata: ~40–65 MB RAM; le modalità periodiche (1m–24h) usano quasi lo 0% di CPU.",
        ],
        .horizonLayersCard: [
            .en: "Terrain Horizon & Observatory Atlas Layers", .ko: "지평선 지형 & Observatory Atlas 레이어", .ja: "実地形地平線・天体アトラス表示",
            .zhHans: "地形地平线与星图图层", .zhHant: "地形地平線與星圖圖層", .es: "Horizonte Real y Capas del Atlas",
            .fr: "Horizon Topographique & Calques", .de: "Geländehorizont & Himmelsatlas", .ptBR: "Horizonte Real e Camadas do Atlas", .it: "Orizzonte Reale e Livelli Atlante",
        ],
        .horizonTerrain: [
            .en: "Horizon Terrain", .ko: "지평선 스타일", .ja: "地平線スタイル", .zhHans: "地平线样式", .zhHant: "地平線樣式",
            .es: "Terreno del Horizonte", .fr: "Relief de l'horizon", .de: "Horizont-Gelände", .ptBR: "Relevo do Horizonte", .it: "Terreno Orizzonte",
        ],
        .layerStars: [
            .en: "Star Names & Metadata", .ko: "별 이름·등급·광년", .ja: "恒星名・等級・距離", .zhHans: "恒星名称与星等", .zhHant: "恆星名稱與星等",
            .es: "Nombres de Estrellas", .fr: "Noms des Étoiles", .de: "Sternnamen & Helligkeit", .ptBR: "Nomes de Estrelas", .it: "Nomi delle Stelle",
        ],
        .layerConLines: [
            .en: "88 Constellation Lines", .ko: "88개 별자리 선", .ja: "88星座線", .zhHans: "88星座连线", .zhHant: "88星座連線",
            .es: "88 Líneas de Constelaciones", .fr: "88 Lignes de Constellations", .de: "88 Sternbildlinien", .ptBR: "88 Linhas de Constelações", .it: "88 Linee Costellazioni",
        ],
        .layerConNames: [
            .en: "Constellation Names", .ko: "88개 별자리 이름", .ja: "星座名", .zhHans: "星座名称", .zhHant: "星座名稱",
            .es: "Nombres de Constelaciones", .fr: "Noms des Constellations", .de: "Sternbildnamen", .ptBR: "Nomes de Constelações", .it: "Nomi Costellazioni",
        ],
        .layerAsterisms: [
            .en: "Seasonal Asterisms", .ko: "계절 성군 (북두칠성 등)", .ja: "季節のアステリズム", .zhHans: "季节星群", .zhHant: "季節星群",
            .es: "Asterismos Estacionales", .fr: "Astérismes Saisonniers", .de: "Jahreszeiten-Asterismen", .ptBR: "Asterismos Sazonais", .it: "Asterismi Stagionali",
        ],
        .layerDSO: [
            .en: "Deep-Sky Objects (M/NGC)", .ko: "딥스카이 (메시에·성운)", .ja: "メシエ・深宇宙天体", .zhHans: "梅西耶与深空天体", .zhHant: "梅西耶與深空天體",
            .es: "Objetos de Cielo Profundo", .fr: "Objets du Ciel Profond", .de: "Deep-Sky-Objekte", .ptBR: "Objetos do Céu Profundo", .it: "Oggetti del Cielo Profondo",
        ],
        .layerMilkyWay: [
            .en: "Galactic Milky Way", .ko: "은하수 (은하좌표 프로시저럴)", .ja: "天の川（銀河座標描画）", .zhHans: "银河带", .zhHant: "銀河帶",
            .es: "Vía Láctea Galáctica", .fr: "Voie Lactée", .de: "Milchstraße", .ptBR: "Via Láctea", .it: "Via Lattea",
        ],
        .layerAurora: [
            .en: "Live NOAA Aurora", .ko: "실시간 NOAA 오로라", .ja: "リアルタイム NOAA オーロラ", .zhHans: "实时 NOAA 极光", .zhHant: "即時 NOAA 極光",
            .es: "Aurora NOAA en Vivo", .fr: "Aurores NOAA en Direct", .de: "Live-NOAA-Polarlicht", .ptBR: "Aurora NOAA ao Vivo", .it: "Aurora NOAA Live",
        ],
        .layerISS: [
            .en: "Live ISS Marker", .ko: "실시간 ISS 궤도 마커", .ja: "リアルタイム ISS 軌道", .zhHans: "实时 ISS 轨道标记", .zhHant: "即時 ISS 軌道標記",
            .es: "Marcador ISS en Vivo", .fr: "Position ISS en Direct", .de: "Live-ISS-Position", .ptBR: "Posição da ISS ao Vivo", .it: "Posizione ISS Live",
        ],
        .layerTwinkle: [
            .en: "Atmospheric Twinkle", .ko: "별 반짝임 (대기 섬광)", .ja: "大気のきらめき", .zhHans: "大气星光闪烁", .zhHant: "大氣星光閃爍",
            .es: "Centelleo Atmosférico", .fr: "Scintillement Stellaire", .de: "Atmosphärisches Funkeln", .ptBR: "Cintilação Atmosférica", .it: "Scintillio Atmosferico",
        ],
        .layerRedNight: [
            .en: "Red Night-Vision Filter", .ko: "적색 야간 시력 보호", .ja: "赤色暗順応フィルター", .zhHans: "红光夜视护眼模式", .zhHant: "紅光夜視護眼模式",
            .es: "Filtro Visión Nocturna Roja", .fr: "Filtre Vision Nocturne Rouge", .de: "Rotlicht-Nachtsichtfilter", .ptBR: "Filtro Visão Noturna Vermelha", .it: "Filtro Visione Notturna Rosso",
        ],
        .lightPollution: [
            .en: "Light Pollution", .ko: "하늘 광공해", .ja: "光害レベル", .zhHans: "光污染程度", .zhHant: "光害程度",
            .es: "Contaminación Lumínica", .fr: "Pollution Lumineuse", .de: "Lichtverschmutzung", .ptBR: "Poluição Luminosa", .it: "Inquinamento Luminoso",
        ],
        .labelDensity: [
            .en: "Atlas Label Density", .ko: "천체 라벨 밀도", .ja: "ラベル表示密度", .zhHans: "星图标注密度", .zhHant: "星圖標註密度",
            .es: "Densidad de Etiquetas", .fr: "Densité des Étiquettes", .de: "Beschriftungsdichte", .ptBR: "Densidade de Rótulos", .it: "Densità Etichette",
        ],
        .soundscapeCard: [
            .en: "Cosmic Soundscape (100% Offline Procedural Synth)", .ko: "우주 사운드스케이프 (100% 오프라인 DSP 합성)", .ja: "宇宙サウンドスケープ（オフライン合成）",
            .zhHans: "宇宙环境声景（100% 离线合成）", .zhHant: "宇宙環境聲景（100% 離線合成）", .es: "Paisaje Sonoro Cósmico (Síntesis Offline)",
            .fr: "Paysage Sonore Cosmique (Synthèse Locale)", .de: "Kosmische Klanglandschaft (Offline-Synthese)",
            .ptBR: "Paisagem Sonora Cósmica (Síntese Offline)", .it: "Paesaggio Sonoro Cosmico (Sintesi Offline)",
        ],
        .toggleSoundscape: [
            .en: "Play Cosmic Ambient Soundscape", .ko: "우주 앰비언트 사운드 재생", .ja: "宇宙アンビエントを再生", .zhHans: "播放宇宙环境音效", .zhHant: "播放宇宙環境音效",
            .es: "Reproducir Sonido Cósmico", .fr: "Lire l'ambiance cosmique", .de: "Kosmischen Klang abspielen", .ptBR: "Tocar Som Cósmico", .it: "Riproduci Suono Cosmico",
        ],
        .toggleSolarSonify: [
            .en: "Sonify Live NOAA Solar Wind & Kp Index", .ko: "실시간 NOAA 태양풍·Kp 소니피케이션 연동", .ja: "リアルタイム太陽風・Kp指数を音響化",
            .zhHans: "实时 NOAA 太阳风与 Kp 指数声化", .zhHant: "即時 NOAA 太陽風與 Kp 指數聲化", .es: "Sonificar Viento Solar y Kp en Vivo",
            .fr: "Sonifier le Vent Solaire & Kp en Direct", .de: "Live-Sonnenwind & Kp sonifizieren", .ptBR: "Sonificar Vento Solar e Kp ao Vivo", .it: "Sonifica Vento Solare e Kp Live",
        ],
        .volume: [
            .en: "Volume", .ko: "음량", .ja: "音量", .zhHans: "音量", .zhHant: "音量",
            .es: "Volumen", .fr: "Volume", .de: "Lautstärke", .ptBR: "Volume", .it: "Volume",
        ],
        .sleepTimer: [
            .en: "Sleep Timer", .ko: "수면 타이머", .ja: "スリープタイマー", .zhHans: "睡眠定时", .zhHant: "睡眠定時",
            .es: "Temporizador", .fr: "Minuterie", .de: "Schlaf-Timer", .ptBR: "Temporizador", .it: "Timer Spegnimento",
        ],
        .off: [
            .en: "Off", .ko: "꺼짐", .ja: "オフ", .zhHans: "关闭", .zhHant: "關閉",
            .es: "Apagado", .fr: "Désactivé", .de: "Aus", .ptBR: "Desligado", .it: "Spento",
        ],
        .proSubtitle: [
            .en: "Live solar coronagraphs (CCOR-2/SDO), 55 km real terrain horizons, multi-display sync, 4K lock screen & cosmic soundscape.",
            .ko: "실시간 태양 코로나그래프(CCOR-2·SDO), 55 km 실지형 지평선, 전 모니터 동기화, 4K 잠금화면 & 우주 사운드스케이프.",
            .ja: "リアルタイム太陽コロナグラフ(CCOR-2/SDO)、55km実地形地平線、マルチディスプレイ同期、4Kロック画面＆宇宙サウンド。",
            .zhHans: "实时太阳日冕仪 (CCOR-2/SDO)、55公里真实地形地平线、多屏同步、4K 锁屏与宇宙声景。",
            .zhHant: "即時太陽日冕儀 (CCOR-2/SDO)、55公里真實地形地平線、多螢幕同步、4K 鎖定畫面與宇宙聲景。",
            .es: "Coronógrafos solares en vivo (CCOR-2/SDO), horizonte real de 55 km, multimonitor, bloqueo 4K y sonido cósmico.",
            .fr: "Coronographes solaires live (CCOR-2/SDO), horizon réel 55 km, multi-écrans, verrouillage 4K et son cosmique.",
            .de: "Live-Koronagrafen (CCOR-2/SDO), echter 55-km-Horizont, Multi-Display, 4K-Sperrbildschirm & kosmischer Klang.",
            .ptBR: "Coronógrafos solares ao vivo (CCOR-2/SDO), horizonte real de 55 km, múltiplos monitores, 4K e som cósmico.",
            .it: "Coronografi solari live (CCOR-2/SDO), orizzonte reale 55 km, multi-monitor, blocco 4K e suono cosmico.",
        ],
        .proActive: [
            .en: "PRO ACTIVE", .ko: "Pro 활성화됨", .ja: "Pro 有効", .zhHans: "Pro 已激活", .zhHant: "Pro 已啟用",
            .es: "PRO ACTIVO", .fr: "PRO ACTIF", .de: "PRO AKTIV", .ptBR: "PRO ATIVO", .it: "PRO ATTIVO",
        ],
        .tierMonthly: [
            .en: "Monthly", .ko: "월간", .ja: "月額プラン", .zhHans: "按月订阅", .zhHant: "月費方案",
            .es: "Mensual", .fr: "Mensuel", .de: "Monatlich", .ptBR: "Mensal", .it: "Mensile",
        ],
        .tierYearly: [
            .en: "Yearly (7-Day Free Trial)", .ko: "연간 (추천 · 7일 무료체험)", .ja: "年額（7日間無料トライアル）",
            .zhHans: "年度订阅（7天免费试用）", .zhHant: "年費方案（7天免費試用）", .es: "Anual (7 días gratis)",
            .fr: "Annuel (Essai gratuit 7 j)", .de: "Jährlich (7 Tage gratis)", .ptBR: "Anual (7 dias grátis)", .it: "Annuale (7 giorni gratis)",
        ],
        .tierLifetime: [
            .en: "Lifetime", .ko: "평생 소장", .ja: "買い切り（永久版）", .zhHans: "终身买断", .zhHant: "終身買斷",
            .es: "De por vida", .fr: "À vie", .de: "Lebenslang", .ptBR: "Vitalício", .it: "A vita",
        ],
        .tierMonthlySub: [
            .en: "Cancel anytime", .ko: "언제든 해지 가능", .ja: "いつでもキャンセル可能", .zhHans: "随时可取消", .zhHant: "隨時可取消",
            .es: "Cancela cuando quieras", .fr: "Annulable à tout moment", .de: "Jederzeit kündbar", .ptBR: "Cancele quando quiser", .it: "Disdici quando vuoi",
        ],
        .tierYearlySub: [
            .en: "Save 48% · Live alerts & updates", .ko: "월간 대비 48% 할인 · 실시간 경보 포함", .ja: "48%お得・宇宙気象アラート対応",
            .zhHans: "立省 48% · 含实时空间预警", .zhHant: "現省 48% · 含即時太空預警", .es: "Ahorra 48% · Alertas en vivo",
            .fr: "Économisez 48 % · Alertes live", .de: "48 % sparen · Live-Warnungen", .ptBR: "Economize 48% · Alertas ao vivo", .it: "Risparmia 48% · Allerte live",
        ],
        .tierLifetimeSub: [
            .en: "One-time purchase · Family Sharing", .ko: "1회 결제 영구 사용 · 가족 공유", .ja: "1回払い・ファミリー共有対応",
            .zhHans: "一次付费永久使用 · 家庭共享", .zhHant: "一次付費永久使用 · 家人共享", .es: "Pago único · En Familia",
            .fr: "Achat unique · Partage familial", .de: "Einmalzahlung · Familienfreigabe", .ptBR: "Pagamento único · Compart. Familiar", .it: "Acquisto unico · In famiglia",
        ],
        .choosePlan: [
            .en: "Continue", .ko: "선택하기", .ja: "続ける", .zhHans: "继续", .zhHant: "繼續",
            .es: "Continuar", .fr: "Continuer", .de: "Fortfahren", .ptBR: "Continuar", .it: "Continua",
        ],
        .restorePurchases: [
            .en: "Restore Purchases", .ko: "구매 복원", .ja: "購入を復元", .zhHans: "恢复购买", .zhHant: "恢復購買",
            .es: "Restaurar Compras", .fr: "Restaurer les achats", .de: "Käufe wiederherstellen", .ptBR: "Restaurar Compras", .it: "Ripristina Acquisti",
        ],
        .creditsTitle: [
            .en: "Data Provenance, Attribution & Licensing", .ko: "데이터 출처 및 라이선스 고지 (Zero-Copyleft & Zero-NC)",
            .ja: "データ出典・著作権・ライセンス表記", .zhHans: "数据来源与开源/公有领域许可声明", .zhHant: "數據來源與公有領域授權聲明",
            .es: "Fuentes de Datos, Atribución y Licencias", .fr: "Sources des Données, Crédits & Licences",
            .de: "Datenquellen, Urheberrecht & Lizenzen", .ptBR: "Fontes de Dados, Créditos e Licenças", .it: "Fonti Dati, Crediti e Licenze",
        ],
        .nonAffiliationNotice: [
            .en: "Not affiliated with, endorsed by, or sponsored by NASA, NOAA, JPL, ESA, or the IAU.",
            .ko: "Meridian Sky는 독립 앱이며 NASA, NOAA, JPL, ESA, IAU와 제휴·후원·승인 관계가 없습니다.",
            .ja: "Meridian Skyは独立系アプリであり、NASA・NOAA・JPL・ESA・IAUとの提携・承認関係はありません。",
            .zhHans: "Meridian Sky 为独立应用，与 NASA、NOAA、JPL、ESA 或 IAU 无任何隶属或背书关系。",
            .zhHant: "Meridian Sky 為獨立應用，與 NASA、NOAA、JPL、ESA 或 IAU 無任何隸屬或背書關係。",
            .es: "No afiliado ni respaldado por NASA, NOAA, JPL, ESA ni la UAI.",
            .fr: "Non affilié à, ni approuvé par la NASA, la NOAA, le JPL, l'ESA ou l'UAI.",
            .de: "Nicht verbunden mit oder unterstützt von NASA, NOAA, JPL, ESA oder IAU.",
            .ptBR: "Não afiliado nem endossado pela NASA, NOAA, JPL, ESA ou IAU.",
            .it: "Non affiliato né approvato da NASA, NOAA, JPL, ESA o IAU.",
        ],
        .openStudio: [
            .en: "Open Studio", .ko: "관측소 스튜디오 열기", .ja: "スタジオを開く", .zhHans: "打开天文台", .zhHant: "開啟天文台",
            .es: "Abrir Estudio", .fr: "Ouvrir le Studio", .de: "Studio öffnen", .ptBR: "Abrir Estúdio", .it: "Apri Studio",
        ],
        .quit: [
            .en: "Quit", .ko: "종료", .ja: "終了", .zhHans: "退出", .zhHant: "結束",
            .es: "Salir", .fr: "Quitter", .de: "Beenden", .ptBR: "Sair", .it: "Esci",
        ],
        .languageLabel: [
            .en: "Language", .ko: "언어", .ja: "言語", .zhHans: "语言", .zhHant: "語言",
            .es: "Idioma", .fr: "Langue", .de: "Sprache", .ptBR: "Idioma", .it: "Lingua",
        ],
        .sun: [
            .en: "Sun", .ko: "태양", .ja: "太陽", .zhHans: "太阳", .zhHant: "太陽",
            .es: "Sol", .fr: "Soleil", .de: "Sonne", .ptBR: "Sol", .it: "Sole",
        ],
        .moon: [
            .en: "Moon", .ko: "달", .ja: "月", .zhHans: "月球", .zhHant: "月球",
            .es: "Luna", .fr: "Lune", .de: "Mond", .ptBR: "Lua", .it: "Luna",
        ],
        .issName: [
            .en: "ISS", .ko: "국제우주정거장", .ja: "国際宇宙ステーション", .zhHans: "国际空间站", .zhHant: "國際太空站",
            .es: "ISS", .fr: "ISS", .de: "ISS", .ptBR: "ISS", .it: "ISS",
        ],
        .fireball: [
            .en: "Fireball", .ko: "화구 관측", .ja: "火球観測", .zhHans: "火流星", .zhHant: "火流星",
            .es: "Bólido", .fr: "Bolide", .de: "Feuerkugel", .ptBR: "Bólido", .it: "Bolide",
        ],
        .tierYearlyNoTrial: [
            .en: "Yearly (Best Value)", .ko: "연간 (추천)", .ja: "年額プラン（お得）", .zhHans: "年度订阅（推荐）", .zhHant: "年費方案（推薦）",
            .es: "Anual (Mejor valor)", .fr: "Annuel (Meilleure offre)", .de: "Jährlich (Empfohlen)", .ptBR: "Anual (Melhor valor)", .it: "Annuale (Consigliato)",
        ],
        .privacyPolicy: [
            .en: "Privacy Policy", .ko: "개인정보처리방침", .ja: "プライバシーポリシー", .zhHans: "隐私政策", .zhHant: "隱私權政策",
            .es: "Política de Privacidad", .fr: "Politique de confidentialité", .de: "Datenschutz", .ptBR: "Política de Privacidade", .it: "Informativa Privacy",
        ],
        .termsOfUse: [
            .en: "Terms of Use (EULA)", .ko: "이용약관 (EULA)", .ja: "利用規約 (EULA)", .zhHans: "使用条款 (EULA)", .zhHant: "使用條款 (EULA)",
            .es: "Términos de Uso (EULA)", .fr: "Conditions d'utilisation (EULA)", .de: "Nutzungsbedingungen (EULA)", .ptBR: "Termos de Uso (EULA)", .it: "Termini d'Uso (EULA)",
        ],
        .subscriptionLegalNotice: [
            .en: "Subscriptions auto-renew unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in App Store Account Settings.",
            .ko: "구독은 현재 기간 종료 최소 24시간 전에 해지하지 않으면 자동 갱신됩니다. App Store 계정 설정에서 언제든 관리·해지할 수 있습니다.",
            .ja: "サブスクリプションは期間終了の24時間前までにキャンセルしない限り自動更新されます。App Storeアカウント設定でいつでも管理できます。",
            .zhHans: "订阅将自动续订，除非在当前周期结束前至少24小时在 App Store 账户设置中取消。",
            .zhHant: "訂閱將自動續訂，除非於目前週期結束前至少24小時在 App Store 帳號設定中取消。",
            .es: "Las suscripciones se renuevan automáticamente salvo cancelación 24 h antes del vencimiento en los ajustes de tu cuenta de App Store.",
            .fr: "L'abonnement se renouvelle automatiquement sauf résiliation 24 h avant l'échéance dans les réglages de votre compte App Store.",
            .de: "Abonnements verlängern sich automatisch, sofern sie nicht mindestens 24 Stunden vor Ablauf in den App-Store-Einstellungen gekündigt werden.",
            .ptBR: "As assinaturas renovam automaticamente salvo cancelamento 24 h antes do término nos ajustes da conta App Store.",
            .it: "Gli abbonamenti si rinnovano automaticamente salvo disdetta 24 ore prima della scadenza nelle impostazioni dell'account App Store.",
        ],
        .proRequiredNotice: [
            .en: "Meridian Sky Pro unlocks live coronagraphs (CCOR-2/LASCO), GOES/EPIC satellite Earth, 55 km DEM terrain, multi-display sync, soundscape, and 4K export.",
            .ko: "이 기능은 Meridian Sky Pro에서 사용할 수 있습니다 (CCOR-2 코로나그래프, GOES 전구 지구, 55 km 실지형, 전 모니터, 4K 내보내기, 사운드스케이프).",
            .ja: "この機能は Meridian Sky Pro で利用できます（CCOR-2・GOES地球・55km実地形・マルチ画面・4K出力・サウンド）。",
            .zhHans: "此功能需 Meridian Sky Pro 解锁（CCOR-2 日冕仪、GOES 实时地球、55公里实景地形、多屏、4K导出与声景）。",
            .zhHant: "此功能需 Meridian Sky Pro 解鎖（CCOR-2 日冕儀、GOES 即時地球、55公里實景地形、多螢幕、4K匯出與聲景）。",
            .es: "Esta función requiere Meridian Sky Pro (coronógrafos CCOR-2, Tierra GOES, relieve 55 km, multimonitor, 4K y sonido).",
            .fr: "Fonction réservée à Meridian Sky Pro (coronographes CCOR-2, Terre GOES, relief 55 km, multi-écrans, 4K et son).",
            .de: "Erfordert Meridian Sky Pro (CCOR-2-Koronagrafen, GOES-Erde, 55-km-Gelände, Multi-Display, 4K & Klang).",
            .ptBR: "Este recurso requer Meridian Sky Pro (coronógrafos CCOR-2, Terra GOES, relevo 55 km, multimonitor, 4K e som).",
            .it: "Questa funzione richiede Meridian Sky Pro (coronografi CCOR-2, Terra GOES, rilievo 55 km, multi-monitor, 4K e suono).",
        ],
        .emptyAsteroids: [
            .en: "No near-Earth asteroid flybys within 0.05 AU loaded yet.", .ko: "동기화 대기 중이거나 0.05 AU 이내 통과 예정 소행성이 없습니다.",
            .ja: "0.05 AU 以内の接近小惑星データはまだ読み込まれていません。", .zhHans: "尚未加载 0.05 AU 内的近地小行星数据。", .zhHant: "尚未載入 0.05 AU 內的近地小行星數據。",
            .es: "Sin asteroides cercanos (<0,05 UA) cargados aún.", .fr: "Aucun astéroïde proche (<0,05 UA) chargé.",
            .de: "Noch keine erdnahen Asteroiden (<0,05 AE) geladen.", .ptBR: "Nenhum asteroide próximo (<0,05 UA) carregado.", .it: "Nessun asteroide vicino (<0,05 UA) caricato.",
        ],
        .emptyISSPasses: [
            .en: "No overhead ISS passes above 12° in the next 24 hours.", .ko: "향후 24시간 내 고도 12° 이상 ISS 통과가 없습니다.",
            .ja: "今後24時間に仰角12°以上のISS通過はありません。", .zhHans: "未来24小时内无高于12°的 ISS 过境。", .zhHant: "未來24小時內無高於12°的 ISS 過境。",
            .es: "Sin pasos de la ISS >12° en las próximas 24 horas.", .fr: "Aucun passage ISS >12° dans les prochaines 24 h.",
            .de: "Keine ISS-Überflüge >12° in den nächsten 24 Stunden.", .ptBR: "Sem passagens da ISS >12° nas próximas 24 horas.", .it: "Nessun passaggio ISS >12° nelle prossime 24 ore.",
        ],
        .emptyAlerts: [
            .en: "No active NOAA space weather alerts loaded.", .ko: "현재 활성 NOAA 우주날씨 경보가 없거나 오프라인 상태입니다.",
            .ja: "現在有効な NOAA 宇宙天気警報はありません。", .zhHans: "当前无活跃的 NOAA 空间天气警报。", .zhHant: "目前無活躍的 NOAA 太空天氣警報。",
            .es: "Sin alertas activas de clima espacial NOAA.", .fr: "Aucune alerte météo spatiale NOAA active.",
            .de: "Keine aktiven NOAA-Weltraumwetterwarnungen.", .ptBR: "Nenhum alerta ativo de clima espacial NOAA.", .it: "Nessuna allerta meteo spaziale NOAA attiva.",
        ],
        .zenDrift: [
            .en: "Zen Drift", .ko: "몰입 관측", .ja: "没入観測", .zhHans: "沉浸观测", .zhHant: "沉浸觀測",
            .es: "Modo Contemplar", .fr: "Mode Contemplation", .de: "Zen-Modus", .ptBR: "Modo Contemplar", .it: "Modalità Zen",
        ],
        .exitZenDrift: [
            .en: "Exit Zen", .ko: "스튜디오로", .ja: "終了", .zhHans: "退出沉浸", .zhHant: "退出沉浸",
            .es: "Salir", .fr: "Quitter", .de: "Beenden", .ptBR: "Sair", .it: "Esci",
        ],
        .pinToWallpaper: [
            .en: "Pin This View to Wallpaper", .ko: "이 감동 그대로 바탕화면으로", .ja: "この景色を壁紙に設定", .zhHans: "将此刻设为动态壁纸", .zhHant: "將此刻設為動態桌布",
            .es: "Fijar como Fondo en Vivo", .fr: "Appliquer en Fond d'Écran", .de: "Als Live-Hintergrund setzen", .ptBR: "Fixar como Papel de Parede", .it: "Imposta come Sfondo Live",
        ],
        .livePulseTab: [
            .en: "Right Now", .ko: "지금 이 순간", .ja: "いま世界で", .zhHans: "此刻发生", .zhHant: "此刻發生",
            .es: "Ahora Mismo", .fr: "En Ce Moment", .de: "Gerade Jetzt", .ptBR: "Agora Mesmo", .it: "Proprio Ora",
        ],
        .tonightTab: [
            .en: "Tonight", .ko: "오늘 밤 하늘", .ja: "今夜の空", .zhHans: "今夜星空", .zhHant: "今夜星空",
            .es: "Esta Noche", .fr: "Ce Soir", .de: "Heute Nacht", .ptBR: "Hoje à Noite", .it: "Stasera",
        ],
        .layerDepthClock: [
            .en: "Depth-Effect Ridge Clock", .ko: "산 능선 깊이감 시계", .ja: "稜線デプス時計", .zhHans: "山脊景深时钟", .zhHant: "山脊景深時鐘",
            .es: "Reloj con Profundidad", .fr: "Horloge Profondeur", .de: "Tiefeneffekt-Uhr", .ptBR: "Relógio com Profundidade", .it: "Orologio Profondità",
        ],
        .layerLiveClouds: [
            .en: "NASA VIIRS Live Clouds", .ko: "NASA 실시간 지구 구름", .ja: "NASA リアルタイム雲", .zhHans: "NASA 实时全球云层", .zhHant: "NASA 即時全球雲層",
            .es: "Nubes en Vivo NASA", .fr: "Nuages en Direct NASA", .de: "NASA Live-Wolken", .ptBR: "Nuvens ao Vivo NASA", .it: "Nuvole Live NASA",
        ],
        .layerEarthEvents: [
            .en: "USGS Quakes & EONET Pulse", .ko: "실시간 지진·화산·태풍", .ja: "リアルタイム地震・火山", .zhHans: "实时地震与自然现象", .zhHant: "即時地震與自然現象",
            .es: "Sismos USGS y EONET", .fr: "Séismes USGS & EONET", .de: "USGS-Beben & EONET", .ptBR: "Sismos USGS e EONET", .it: "Terremoti USGS & EONET",
        ],
        .toggleTimelapse: [
            .en: "24h Live Timelapse Motion (Sun & GOES)", .ko: "24시간 실시간 타임랩스 재생 (태양·지구 구름)", .ja: "24時間タイムラプス再生", .zhHans: "24小时实时延时播放（太阳/云层）", .zhHant: "24小時即時縮時播放（太陽/雲層）",
            .es: "Timelapse en Vivo 24 h", .fr: "Timelapse 24 h en Direct", .de: "24h-Live-Zeitraffer", .ptBR: "Timelapse 24 h ao Vivo", .it: "Timelapse Live 24 h",
        ],
        .toggleCosmicAlerts: [
            .en: "macOS Alerts (Aurora, Flare, ISS, M6+ Quake)", .ko: "macOS 실시간 알림 (오로라·플레어·ISS·강진)", .ja: "macOS 通知（オーロラ・ISS・地震）", .zhHans: "macOS 实时通知（极光/耀斑/ISS/强震）", .zhHant: "macOS 即時通知（極光/閃焰/ISS/強震）",
            .es: "Alertas macOS (Aurora, ISS, Sismos)", .fr: "Alertes macOS (Aurores, ISS, Séismes)", .de: "macOS-Hinweise (Polarlicht, ISS, Beben)", .ptBR: "Alertas macOS (Aurora, ISS, Sismos)", .it: "Avvisi macOS (Aurora, ISS, Sismi)",
        ],
        .unitPerMonth: [
            .en: "/ mo", .ko: "/ 월", .ja: "/ 月", .zhHans: "/ 月", .zhHant: "/ 月",
            .es: "/ mes", .fr: "/ mois", .de: "/ Mon.", .ptBR: "/ mês", .it: "/ mese",
        ],
        .unitPerYear: [
            .en: "/ yr", .ko: "/ 년", .ja: "/ 年", .zhHans: "/ 年", .zhHant: "/ 年",
            .es: "/ año", .fr: "/ an", .de: "/ Jahr", .ptBR: "/ ano", .it: "/ anno",
        ],
        .autoJourney: [
            .en: "Auto Scale Journey", .ko: "자동 스케일 여행", .ja: "自動スケール巡回", .zhHans: "自动尺度巡游", .zhHant: "自動尺度巡遊",
            .es: "Viaje Automático", .fr: "Voyage Automatique", .de: "Auto-Reise", .ptBR: "Jornada Automática", .it: "Viaggio Automatico",
        ],
        .pinnedNotice: [
            .en: "Pinned to your live desktop wallpaper.", .ko: "지금 보고 계신 감동 그대로 라이브 바탕화면에 적용되었습니다.",
            .ja: "現在の景色をライブ壁紙に設定しました。", .zhHans: "已将此刻画面设为您的动态壁纸。", .zhHant: "已將此刻畫面設為您的動態桌布。",
            .es: "Fijado en tu fondo de pantalla en vivo.", .fr: "Épinglé sur votre fond d'écran en direct.",
            .de: "Als Live-Hintergrundbild übernommen.", .ptBR: "Fixado no seu papel de parede ao vivo.", .it: "Fissato come sfondo live.",
        ],
        .liveEarthPulseCard: [
            .en: "Live Earth Crust & Biosphere (USGS · NASA EONET)", .ko: "실시간 지구 지각 & 자연 현상 (USGS · NASA EONET)",
            .ja: "リアルタイム地球地殻・自然現象", .zhHans: "实时地球地壳与自然事件", .zhHant: "即時地球地殼與自然事件",
            .es: "Pulso Terrestre en Vivo (USGS · EONET)", .fr: "Pouls Terrestre en Direct (USGS · EONET)",
            .de: "Live-Erdpuls (USGS · NASA EONET)", .ptBR: "Pulso Terrestre ao Vivo (USGS · EONET)", .it: "Impulso Terrestre Live (USGS · EONET)",
        ],
        .particleChamberCaption: [
            .en: "Live NOAA GOES Subatomic Flux · ~65B solar neutrinos/cm²/s", .ko: "NOAA GOES 실시간 우주입자 · 매초 손끝을 스치는 태양 중성미자 650억 개",
            .ja: "NOAA GOES リアルタイム宇宙粒子 · 毎秒650億個の太陽ニュートリノ", .zhHans: "NOAA GOES 实时高能粒子 · 每秒650亿太阳中微子穿过指尖", .zhHant: "NOAA GOES 即時高能粒子 · 每秒650億太陽微中子穿過指尖",
            .es: "Flujo Subatómico GOES en Vivo · ~65B neutrinos solares/cm²/s", .fr: "Flux Subatomique GOES en Direct · ~65 Md neutrinos/cm²/s",
            .de: "Live NOAA GOES Teilchenfluss · ~65 Mrd. Neutrinos/cm²/s", .ptBR: "Fluxo Subatômico GOES ao Vivo · ~65 bi neutrinos/cm²/s", .it: "Flusso Subatomico GOES Live · ~65 mld neutrini/cm²/s",
        ],
    ]
}
