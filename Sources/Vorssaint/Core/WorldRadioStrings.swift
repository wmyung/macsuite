// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Localized strings for Worldwide Radio (3D Globe + Radio Browser HTTPS stations).
struct WorldRadioStrings {
    let pageTitle: String
    let hubDescription: String
    let globeSection: String
    let randomButton: String
    let refreshButton: String
    let autoplayLabel: String
    let sleepTimerLabel: String
    let sleepOff: String
    let tabCity: String
    let tabSearch: String
    let tabFavorites: String
    let searchPlaceholder: String
    let nearbyTitle: String
    let countriesTitle: String
    let stationsTitle: String
    let emptyFavorites: String
    let attributionNotice: String
}

extension FeatureStrings {
    static func worldRadio(_ language: AppLanguage) -> WorldRadioStrings {
        switch language {
        case .ko: return .ko
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .de, .fr, .es, .it, .ptBR, .ru, .uk, .tr, .sk, .enUS: return .enUS
        }
    }
}

extension WorldRadioStrings {
    static let enUS = WorldRadioStrings(
        pageTitle: "World Radio",
        hubDescription: "Spin the interactive 3D globe or search countries, cities, and genres to stream live HTTPS radio stations from around the world right in MacSuite.",
        globeSection: "Interactive 3D Globe",
        randomButton: "Random City",
        refreshButton: "Refresh",
        autoplayLabel: "Auto-play when tuning a city",
        sleepTimerLabel: "Sleep timer",
        sleepOff: "Off",
        tabCity: "This City",
        tabSearch: "Search",
        tabFavorites: "Favorites",
        searchPlaceholder: "Search country, city, station, or genre (jazz, news, k-pop…)",
        nearbyTitle: "Nearby cities",
        countriesTitle: "Countries",
        stationsTitle: "Stations",
        emptyFavorites: "No favorite stations yet. Click the heart icon on any playing station to save it here.",
        attributionNotice: "Stations: Radio Browser (public HTTPS streams played directly from each station). Map: Natural Earth / world-atlas (ISC License)."
    )

    static let ko = WorldRadioStrings(
        pageTitle: "전세계 라디오",
        hubDescription: "3D 지구본을 돌려 도시 초록 점에 맞추거나 나라·도시·장르를 검색해 전 세계 수만 개 생방송 HTTPS 라디오를 MacSuite에서 바로 들을 수 있습니다.",
        globeSection: "3D 지구본 튜너",
        randomButton: "아무 데나",
        refreshButton: "목록 새로고침",
        autoplayLabel: "도시 선택 시 바로 재생",
        sleepTimerLabel: "취침 타이머",
        sleepOff: "꺼짐",
        tabCity: "현재 도시",
        tabSearch: "검색 · 나라",
        tabFavorites: "즐겨찾기",
        searchPlaceholder: "나라·도시·방송국·장르 검색 (jazz, classical, news, k-pop…)",
        nearbyTitle: "근처 도시",
        countriesTitle: "나라별 인기 도시",
        stationsTitle: "방송국",
        emptyFavorites: "즐겨찾기한 방송이 아직 없습니다. 듣는 방송의 하트(♡)를 눌러 모아 두세요.",
        attributionNotice: "방송 목록: Radio Browser 공개 목록(HTTPS 스트림 직접 재생). 지구본 지도: Natural Earth · world-atlas (ISC License)."
    )

    static let ja = WorldRadioStrings(
        pageTitle: "ワールドラジオ",
        hubDescription: "3D 地球儀を回して都市を選んだり、国・都市・ジャンルから世界中のライブ HTTPS ラジオ局を MacSuite で再生できます。",
        globeSection: "3D 地球儀チューナー",
        randomButton: "ランダム",
        refreshButton: "更新",
        autoplayLabel: "都市選択時に自動再生",
        sleepTimerLabel: "スリープタイマー",
        sleepOff: "オフ",
        tabCity: "この都市",
        tabSearch: "検索・国",
        tabFavorites: "お気に入り",
        searchPlaceholder: "国・都市・局名・ジャンル検索 (jazz, news…)",
        nearbyTitle: "近くの都市",
        countriesTitle: "国",
        stationsTitle: "放送局",
        emptyFavorites: "お気に入りはまだありません。再生中の局のハートを押して保存できます。",
        attributionNotice: "放送局一覧: Radio Browser (HTTPS 直接再生) / 地図: Natural Earth・world-atlas (ISC)."
    )

    static let zhHans = WorldRadioStrings(
        pageTitle: "世界广播电台",
        hubDescription: "旋转交互式 3D 地球仪或按国家、城市、流派搜索，直接在 MacSuite 中收听全球 HTTPS 在线广播电台。",
        globeSection: "3D 地球仪调频",
        randomButton: "随机城市",
        refreshButton: "刷新",
        autoplayLabel: "选定城市时自动播放",
        sleepTimerLabel: "睡眠定时",
        sleepOff: "关闭",
        tabCity: "当前城市",
        tabSearch: "搜索与国家",
        tabFavorites: "收藏夹",
        searchPlaceholder: "搜索国家、城市、电台或流派 (jazz, news…)",
        nearbyTitle: "附近城市",
        countriesTitle: "国家",
        stationsTitle: "电台",
        emptyFavorites: "暂无收藏电台。点击正在播放电台的爱心按钮即可收藏。",
        attributionNotice: "电台目录: Radio Browser (HTTPS 直连播放) · 地图: Natural Earth / world-atlas (ISC)."
    )

    static let zhTW = WorldRadioStrings(
        pageTitle: "世界廣播電台",
        hubDescription: "旋轉互動式 3D 地球儀或依國家、城市、類型搜尋，直接在 MacSuite 中收聽全球 HTTPS 線上廣播電台。",
        globeSection: "3D 地球儀調頻",
        randomButton: "隨機城市",
        refreshButton: "重新整理",
        autoplayLabel: "選定城市時自動播放",
        sleepTimerLabel: "睡眠定時",
        sleepOff: "關閉",
        tabCity: "目前城市",
        tabSearch: "搜尋與國家",
        tabFavorites: "我的最愛",
        searchPlaceholder: "搜尋國家、城市、電台或類型 (jazz, news…)",
        nearbyTitle: "附近城市",
        countriesTitle: "國家",
        stationsTitle: "電台",
        emptyFavorites: "尚未收藏電台。點擊播放中電台的愛心即可收藏。",
        attributionNotice: "電台目錄: Radio Browser (HTTPS 直連播放) · 地圖: Natural Earth / world-atlas (ISC)."
    )
}
