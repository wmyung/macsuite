// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Radio city preset used for keyless Open-Meteo local weather and "별그대소식" night-sky calculations.
struct AIDJWeatherCity: Identifiable, Codable, Equatable {
    let id: String
    let nameKo: String
    let nameEn: String
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String

    func displayName(korean: Bool) -> String {
        korean ? nameKo : nameEn
    }

    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? .current
    }

    static let seoul = AIDJWeatherCity(
        id: "seoul", nameKo: "서울", nameEn: "Seoul",
        latitude: 37.5665, longitude: 126.9780, timeZoneIdentifier: "Asia/Seoul"
    )
    static let bundang = AIDJWeatherCity(
        id: "bundang", nameKo: "성남 분당", nameEn: "Bundang",
        latitude: 37.3784, longitude: 127.1145, timeZoneIdentifier: "Asia/Seoul"
    )
    static let suji = AIDJWeatherCity(
        id: "suji", nameKo: "용인 수지", nameEn: "Suji, Yongin",
        latitude: 37.3221, longitude: 127.0978, timeZoneIdentifier: "Asia/Seoul"
    )
    static let suwon = AIDJWeatherCity(
        id: "suwon", nameKo: "수원", nameEn: "Suwon",
        latitude: 37.2636, longitude: 127.0286, timeZoneIdentifier: "Asia/Seoul"
    )
    static let goyang = AIDJWeatherCity(
        id: "goyang", nameKo: "고양 일산", nameEn: "Ilsan, Goyang",
        latitude: 37.6584, longitude: 126.7745, timeZoneIdentifier: "Asia/Seoul"
    )
    static let incheon = AIDJWeatherCity(
        id: "incheon", nameKo: "인천", nameEn: "Incheon",
        latitude: 37.4563, longitude: 126.7052, timeZoneIdentifier: "Asia/Seoul"
    )
    static let busan = AIDJWeatherCity(
        id: "busan", nameKo: "부산", nameEn: "Busan",
        latitude: 35.1796, longitude: 129.0756, timeZoneIdentifier: "Asia/Seoul"
    )
    static let daegu = AIDJWeatherCity(
        id: "daegu", nameKo: "대구", nameEn: "Daegu",
        latitude: 35.8714, longitude: 128.6014, timeZoneIdentifier: "Asia/Seoul"
    )
    static let daejeon = AIDJWeatherCity(
        id: "daejeon", nameKo: "대전", nameEn: "Daejeon",
        latitude: 36.3504, longitude: 127.3845, timeZoneIdentifier: "Asia/Seoul"
    )
    static let gwangju = AIDJWeatherCity(
        id: "gwangju", nameKo: "광주", nameEn: "Gwangju",
        latitude: 35.1595, longitude: 126.8526, timeZoneIdentifier: "Asia/Seoul"
    )
    static let jeju = AIDJWeatherCity(
        id: "jeju", nameKo: "제주", nameEn: "Jeju",
        latitude: 33.4996, longitude: 126.5312, timeZoneIdentifier: "Asia/Seoul"
    )
    static let tokyo = AIDJWeatherCity(
        id: "tokyo", nameKo: "도쿄", nameEn: "Tokyo",
        latitude: 35.6762, longitude: 139.6503, timeZoneIdentifier: "Asia/Tokyo"
    )
    static let newYork = AIDJWeatherCity(
        id: "new_york", nameKo: "뉴욕", nameEn: "New York",
        latitude: 40.7128, longitude: -74.0060, timeZoneIdentifier: "America/New_York"
    )
    static let london = AIDJWeatherCity(
        id: "london", nameKo: "런던", nameEn: "London",
        latitude: 51.5072, longitude: -0.1276, timeZoneIdentifier: "Europe/London"
    )

    static let presets: [AIDJWeatherCity] = [
        .seoul, .bundang, .suji, .suwon, .goyang, .incheon, .busan, .daegu, .daejeon, .gwangju, .jeju,
        .tokyo, .newYork, .london,
    ]

    static func validatedTimeZoneIdentifier(_ raw: String?, latitude: Double, longitude: Double) -> String {
        if let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           (raw.contains("/") || raw == "UTC"),
           TimeZone(identifier: raw) != nil {
            return raw
        }
        if MacSuiteLocationSupport.nearestKoreanDistrict(latitude: latitude, longitude: longitude) != nil {
            return "Asia/Seoul"
        }
        return TimeZone.current.identifier
    }

    static func resolved(id: String?) -> AIDJWeatherCity {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if trimmed == "detected",
           let custom = MacSuiteResolvedLocation.decode(UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistCustomLocation)) {
            return AIDJWeatherCity(
                id: "detected",
                nameKo: custom.nameKo,
                nameEn: custom.nameEn,
                latitude: custom.latitude,
                longitude: custom.longitude,
                timeZoneIdentifier: validatedTimeZoneIdentifier(
                    custom.timeZoneIdentifier,
                    latitude: custom.latitude,
                    longitude: custom.longitude
                )
            )
        }
        if !trimmed.isEmpty, let match = presets.first(where: { $0.id == trimmed }) {
            return match
        }
        // If user has previously detected an exact location and hasn't explicitly chosen another preset, honor it!
        if trimmed.isEmpty,
           let custom = MacSuiteResolvedLocation.decode(UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistCustomLocation)) {
            return AIDJWeatherCity(
                id: "detected",
                nameKo: custom.nameKo,
                nameEn: custom.nameEn,
                latitude: custom.latitude,
                longitude: custom.longitude,
                timeZoneIdentifier: validatedTimeZoneIdentifier(
                    custom.timeZoneIdentifier,
                    latitude: custom.latitude,
                    longitude: custom.longitude
                )
            )
        }
        return .seoul
    }
}

struct AIDJWeatherReading: Equatable {
    let temperatureC: Double
    let weatherCode: Int
    let fetchedAt: Date
}

enum AIDJRadioCornerKind: Equatable {
    case none
    case dateWeather
    case starNews
}

struct AIDJStarConstellationView: Equatable {
    let nameKo: String
    let nameEn: String
    let brightestStarKo: String
    let brightestStarEn: String
    let storyKo: String
    let storyEn: String
    let directionKo: String
    let directionEn: String
    let altitudeDeg: Double
    let magnitude: Double
}

struct AIDJStarMeteorShowerView: Equatable {
    let nameKo: String
    let nameEn: String
    let radiantKo: String
    let radiantEn: String
    let daysToPeak: Int
    let zhr: Int
}

struct AIDJStarNewsFact: Equatable {
    let city: AIDJWeatherCity
    let moonPhaseKo: String
    let moonPhaseEn: String
    let moonIlluminationPercent: Int
    let daysToFullMoon: Double
    let featuredConstellation: AIDJStarConstellationView
    let secondaryConstellation: AIDJStarConstellationView?
    let activeShower: AIDJStarMeteorShowerView?
    let asterismKo: String?
    let asterismEn: String?
}

/// Pure, testable radio corner logic for:
/// 1. Date & Weather inter-track commentary (modeled after `dj_mood.py`'s `_day_talk` + Open-Meteo).
/// 2. "별그대소식" (오늘의 밤하늘 별자리 이야기) real-sky astronomical calculator & script builder.
enum AIDJRadioCornerSupport {
    static let maxWeatherResponseBytes = 64 * 1024
    static let allowedWeatherHost = "api.open-meteo.com"
    /// Number of completed songs after which the once-daily "별그대소식" corner plays.
    static let starNewsTriggerTrackCount = 7

    // MARK: - Scheduling

    /// Returns a stable `YYYY-MM-DD` calendar key in the given time zone for once-daily corner gating.
    static func dayKey(for date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    /// Returns `true` when the once-per-day "별그대소식" corner should play after 7 completed songs.
    static func shouldTriggerDailyStarNews(
        completedTracks: Int,
        lastStarNewsDay: String?,
        date: Date,
        cast: AIDJVoiceCastConfig
    ) -> Bool {
        guard cast.speakStarNews, completedTracks >= starNewsTriggerTrackCount else {
            return false
        }
        let today = dayKey(for: date, timeZone: cast.resolvedWeatherCity.timeZone)
        return lastStarNewsDay != today
    }

    /// Decides which special radio corner (if any) accompanies a given inter-track DJ transition slot.
    /// - "별그대소식" runs strictly once per calendar day once `completedTracks >= 7`.
    /// - Date & Weather runs periodically on slots `0, 4, 8...` when enabled.
    static func cornerForTransition(
        talkSlot: Int,
        cast: AIDJVoiceCastConfig,
        completedTracks: Int = 0,
        lastStarNewsDay: String? = nil,
        date: Date = Date()
    ) -> AIDJRadioCornerKind {
        if shouldTriggerDailyStarNews(
            completedTracks: completedTracks,
            lastStarNewsDay: lastStarNewsDay,
            date: date,
            cast: cast
        ) {
            return .starNews
        }
        guard cast.speakDateAndWeather else { return .none }
        let slot = max(0, talkSlot)
        return (slot % 4 == 0) ? .dateWeather : .none
    }

    // MARK: - Korean Phonetic Helpers (TTS-safe)

    private static let koDigits = ["영", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구"]

    /// Converts an integer into natural Sino-Korean pronunciation for TTS models
    /// (e.g. `7 -> "칠"`, `12 -> "십이"`, `-3 -> "영하 삼"`, `24 -> "이십사"`).
    static func koreanSinoNumber(_ value: Int) -> String {
        if value < 0 {
            return "영하 " + koreanSinoNumber(-value)
        }
        if value == 0 { return "영" }
        var n = value
        var out = ""
        for (unit, name) in [(1000, "천"), (100, "백"), (10, "십")] {
            let q = n / unit
            n %= unit
            if q > 0 {
                out += (q == 1 ? "" : koDigits[q]) + name
            }
        }
        if n > 0 {
            out += koDigits[n]
        }
        return out
    }

    /// Selects a Korean particle based on whether the last Hangul syllable has a final consonant (받침).
    static func koreanParticle(_ word: String, consonant: String, vowel: String) -> String {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scalar = trimmed.unicodeScalars.last else { return trimmed + vowel }
        let v = scalar.value
        guard v >= 0xAC00 && v <= 0xD7A3 else { return trimmed + vowel }
        let hasBatchim = ((v - 0xAC00) % 28) != 0
        return trimmed + (hasBatchim ? consonant : vowel)
    }

    static func koreanWeekdayName(_ weekday: Int) -> String {
        // Calendar weekday: 1 = Sun, 2 = Mon, ..., 7 = Sat
        switch weekday {
        case 1: return "일요일"
        case 2: return "월요일"
        case 3: return "화요일"
        case 4: return "수요일"
        case 5: return "목요일"
        case 6: return "금요일"
        case 7: return "토요일"
        default: return "오늘"
        }
    }

    static func englishWeekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "Sunday"
        case 2: return "Monday"
        case 3: return "Tuesday"
        case 4: return "Wednesday"
        case 5: return "Thursday"
        case 6: return "Friday"
        case 7: return "Saturday"
        default: return "today"
        }
    }

    static func englishMonthName(_ month: Int) -> String {
        let names = [
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December",
        ]
        guard month >= 1 && month <= 12 else { return "" }
        return names[month - 1]
    }

    // MARK: - Open-Meteo Weather URL & Parser

    static func coarseCoordinate(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        let clamped = min(maxVal, max(minVal, value.isFinite ? value : 0))
        return (clamped * 5.0).rounded() / 5.0
    }

    static func openMeteoURL(for city: AIDJWeatherCity) -> URL? {
        // Snap external weather queries to a coarse 0.2 deg (~20 km) grid matching Info.plist privacy disclosure.
        let coarseLat = coarseCoordinate(city.latitude, min: -90, max: 90)
        let coarseLon = coarseCoordinate(city.longitude, min: -180, max: 180)
        let tzParam = (city.timeZoneIdentifier.contains("/") || city.timeZoneIdentifier == "UTC")
            ? city.timeZoneIdentifier
            : "auto"
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = allowedWeatherHost
        comps.path = "/v1/forecast"
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), coarseLat)),
            URLQueryItem(name: "longitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), coarseLon)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: tzParam),
        ]
        return comps.url
    }

    static func parseOpenMeteoJSON(_ data: Data, now: Date = Date()) -> AIDJWeatherReading? {
        guard !data.isEmpty, data.count <= maxWeatherResponseBytes else { return nil }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let tempNum = current["temperature_2m"] as? NSNumber,
              let codeNum = current["weather_code"] as? NSNumber else {
            return nil
        }
        let temp = tempNum.doubleValue
        guard temp.isFinite, temp >= -80, temp <= 70 else { return nil }
        return AIDJWeatherReading(
            temperatureC: temp,
            weatherCode: codeNum.intValue,
            fetchedAt: now
        )
    }

    static func koreanSkyPhrase(for code: Int) -> String {
        switch code {
        case 0: return "맑고"
        case 1, 2: return "구름이 조금 있고"
        case 3: return "흐리고"
        case 45, 48: return "안개가 끼고"
        case 51...57: return "이슬비가 내리고"
        case 61...67, 80...82: return "비가 내리고"
        case 71...77, 85...86: return "눈이 오고"
        case 95...99: return "천둥 번개가 치고"
        default: return ""
        }
    }

    static func englishSkyPhrase(for code: Int) -> String {
        switch code {
        case 0: return "clear skies"
        case 1, 2: return "partly cloudy skies"
        case 3: return "overcast skies"
        case 45, 48: return "foggy weather"
        case 51...57: return "light drizzle"
        case 61...67, 80...82: return "rain"
        case 71...77, 85...86: return "snow"
        case 95...99: return "thunderstorms"
        default: return "calm skies"
        }
    }

    // MARK: - Date & Weather Radio Briefing

    /// Builds a warm, TTS-safe date and local weather inter-track commentary pair.
    /// Gracefully omits weather if offline/unavailable while still announcing today's date and mood.
    static func buildDateWeatherBriefing(
        date: Date = Date(),
        city: AIDJWeatherCity,
        weather: AIDJWeatherReading?,
        korean: Bool,
        variantSeed: Int = 0
    ) -> (display: String, spoken: String) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = city.timeZone
        let comps = cal.dateComponents([.month, .day, .weekday, .hour], from: date)
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let weekday = comps.weekday ?? 1
        let hour = comps.hour ?? 12

        if korean {
            let dow = koreanWeekdayName(weekday)
            let part: String
            switch hour {
            case 0...5: part = "새벽"
            case 6...10: part = "아침"
            case 11...13: part = "점심"
            case 14...17: part = "오후"
            case 18...21: part = "저녁"
            default: part = "밤"
            }

            let headDisplay = (variantSeed % 2 == 0)
                ? "오늘은 \(month)월 \(day)일 \(dow)이에요."
                : "\(month)월 \(day)일 \(dow), \(part) 시간 함께하고 계세요."
            let headSpoken = (variantSeed % 2 == 0)
                ? "오늘은 \(koreanSinoNumber(month))월 \(koreanSinoNumber(day))일 \(dow)이에요."
                : "\(koreanSinoNumber(month))월 \(koreanSinoNumber(day))일 \(dow), \(part) 시간 함께하고 계세요."

            guard let weather else {
                let tail = (variantSeed % 2 == 0)
                    ? "오늘 하루도 음악과 함께 편안하게 보내세요."
                    : "어디에 계시든 이 노래들이 좋은 친구가 되면 좋겠어요."
                return ("\(headDisplay) \(tail)", "\(headSpoken) \(tail)")
            }

            let roundedTemp = Int(weather.temperatureC.rounded())
            let sky = koreanSkyPhrase(for: weather.weatherCode)
            let cityWithTopic = koreanParticle(city.nameKo, consonant: "은", vowel: "는")
            let skyPrefix = sky.isEmpty ? "" : "\(sky) "
            let lineDisplay = "지금 \(cityWithTopic) \(skyPrefix)기온이 \(roundedTemp)도 정도예요."
            let lineSpoken = "지금 \(cityWithTopic) \(skyPrefix)기온이 \(koreanSinoNumber(roundedTemp)) 도 정도예요."

            let tip: String
            if sky.contains("비") || sky.contains("눈") {
                tip = "길이 미끄러울 수 있으니 외출하실 때 조심히 다니세요."
            } else if roundedTemp <= 5 {
                tip = "꽤 쌀쌀하니까 옷 따뜻하게 챙겨 입으세요."
            } else if roundedTemp >= 28 {
                tip = "많이 덥네요. 물 자주 드시고 시원하게 보내세요."
            } else if part == "저녁" || part == "밤" || part == "새벽" {
                tip = "오늘 하루도 정말 수고 많으셨어요."
            } else {
                tip = (variantSeed % 2 == 0)
                    ? "노래 듣기 딱 좋은 날씨네요."
                    : "창문 밖 풍경이랑 이 노래들이 잘 어울릴 것 같아요."
            }
            return ("\(headDisplay) \(lineDisplay) \(tip)", "\(headSpoken) \(lineSpoken) \(tip)")
        } else {
            let dow = englishWeekdayName(weekday)
            let monthName = englishMonthName(month)
            let head = "Today is \(dow), \(monthName) \(day)."
            guard let weather else {
                return (
                    "\(head) Hope these songs keep you great company today.",
                    "\(head) Hope these songs keep you great company today."
                )
            }
            let roundedTemp = Int(weather.temperatureC.rounded())
            let sky = englishSkyPhrase(for: weather.weatherCode)
            let tip: String
            if sky.contains("rain") || sky.contains("snow") || sky.contains("thunder") {
                tip = "Take it easy if you're heading outside."
            } else if roundedTemp <= 5 {
                tip = "It's pretty chilly out there, so stay warm."
            } else if roundedTemp >= 28 {
                tip = "Stay cool and hydrated today."
            } else {
                tip = "Great weather to unwind with some music."
            }
            let full = "\(head) In \(city.nameEn) right now, it's \(roundedTemp) degrees with \(sky). \(tip)"
            return (full, full)
        }
    }

    // MARK: - "별그대소식" Real Astronomical Night-Sky Engine

    private struct ConstellationCatalogEntry {
        let nameKo: String
        let nameEn: String
        let raHours: Double     // Right Ascension in hours (0...24)
        let decDeg: Double      // Declination in degrees (-90...90)
        let brightestStarKo: String
        let brightestStarEn: String
        let magnitude: Double
        let storyKo: String
        let storyEn: String
    }

    private struct MeteorShowerEntry {
        let nameKo: String
        let nameEn: String
        let radiantKo: String
        let radiantEn: String
        let startMonth: Int
        let startDay: Int
        let peakMonth: Int
        let peakDay: Int
        let endMonth: Int
        let endDay: Int
        let zhr: Int
    }

    private static let constellationCatalog: [ConstellationCatalogEntry] = [
        ConstellationCatalogEntry(
            nameKo: "오리온자리", nameEn: "Orion",
            raHours: 5.55, decDeg: 1.0,
            brightestStarKo: "붉은 별 베텔게우스와 푸른 별 리겔", brightestStarEn: "Betelgeuse and Rigel",
            magnitude: 0.12,
            storyKo: "나란히 선 삼태성 허리띠 덕분에 겨울 밤하늘에서 가장 먼저 눈길이 가는 사냥꾼 별자리예요.",
            storyEn: "Easy to spot by its three-star belt, watching over the winter sky."
        ),
        ConstellationCatalogEntry(
            nameKo: "큰개자리", nameEn: "Canis Major",
            raHours: 6.75, decDeg: -16.7,
            brightestStarKo: "밤하늘에서 가장 밝은 별 시리우스", brightestStarEn: "Sirius, the brightest star in the night sky",
            magnitude: -1.46,
            storyKo: "오리온의 발치 아래에서 청백색으로 또렷하게 반짝이는 시리우스를 품고 있어요.",
            storyEn: "Home to brilliant blue-white Sirius shining below Orion's belt."
        ),
        ConstellationCatalogEntry(
            nameKo: "황소자리", nameEn: "Taurus",
            raHours: 4.60, decDeg: 16.5,
            brightestStarKo: "주황빛 알데바란과 좀생이별 플레이아데스 성단", brightestStarEn: "Aldebaran and the Pleiades star cluster",
            magnitude: 0.85,
            storyKo: "작은 국자 모양으로 오밀조밀 모인 푸른 별 무리, 좀생이별을 찾는 재미가 쏠쏠해요.",
            storyEn: "Carrying warm orange Aldebaran and the delicate blue Pleiades cluster."
        ),
        ConstellationCatalogEntry(
            nameKo: "쌍둥이자리", nameEn: "Gemini",
            raHours: 7.55, decDeg: 28.0,
            brightestStarKo: "카스토르와 폴룩스", brightestStarEn: "Castor and Pollux",
            magnitude: 1.14,
            storyKo: "사이가 각별했던 두 형제 별이 나란히 떠서 밤하늘을 다정하게 지켜보고 있어요.",
            storyEn: "Marked by the twin stars Castor and Pollux glowing side by side."
        ),
        ConstellationCatalogEntry(
            nameKo: "마차부자리", nameEn: "Auriga",
            raHours: 5.28, decDeg: 46.0,
            brightestStarKo: "따뜻한 황금빛 카펠라", brightestStarEn: "golden Capella",
            magnitude: 0.08,
            storyKo: "오각형 모양의 별자리 끝에서 카펠라가 부드러운 금빛으로 빛나고 있어요.",
            storyEn: "A neat pentagon of stars anchored by warm golden Capella."
        ),
        ConstellationCatalogEntry(
            nameKo: "카시오페이아자리", nameEn: "Cassiopeia",
            raHours: 1.0, decDeg: 60.0,
            brightestStarKo: "다섯 개의 밝은 별", brightestStarEn: "its iconic five bright stars",
            magnitude: 2.20,
            storyKo: "북쪽 하늘에서 또렷한 더블유 모양을 그리며 사계절 내내 길잡이가 되어 주는 별자리예요.",
            storyEn: "Tracing its unmistakable W shape across the northern sky."
        ),
        ConstellationCatalogEntry(
            nameKo: "사자자리", nameEn: "Leo",
            raHours: 10.14, decDeg: 12.0,
            brightestStarKo: "사자의 심장 레굴루스", brightestStarEn: "Regulus, the lion's heart",
            magnitude: 1.35,
            storyKo: "거꾸로 된 물음표 모양의 갈기가 인상적이라 봄이 왔음을 알리는 대표적인 별자리예요.",
            storyEn: "Recognizable by its backwards question-mark sickle ushering in spring."
        ),
        ConstellationCatalogEntry(
            nameKo: "목동자리", nameEn: "Boötes",
            raHours: 14.26, decDeg: 19.2,
            brightestStarKo: "주황빛으로 빛나는 아크투루스", brightestStarEn: "warm orange Arcturus",
            magnitude: -0.05,
            storyKo: "북두칠성 손잡이의 곡선을 따라 내려가면 가장 먼저 만나는 밝은 별 아크투루스의 고향이에요.",
            storyEn: "Follow the arc of the Big Dipper's handle straight to bright Arcturus."
        ),
        ConstellationCatalogEntry(
            nameKo: "처녀자리", nameEn: "Virgo",
            raHours: 13.42, decDeg: -11.2,
            brightestStarKo: "청백색 진주 같은 스피카", brightestStarEn: "blue-white Spica",
            magnitude: 0.97,
            storyKo: "보리 이삭을 뜻하는 스피카가 밤하늘에서 맑고 깨끗한 푸른빛을 내고 있어요.",
            storyEn: "Anchored by crisp blue-white Spica along the great spring curve."
        ),
        ConstellationCatalogEntry(
            nameKo: "큰곰자리", nameEn: "Ursa Major",
            raHours: 11.8, decDeg: 55.0,
            brightestStarKo: "일곱 개의 북두칠성", brightestStarEn: "the seven stars of the Big Dipper",
            magnitude: 1.77,
            storyKo: "국자 모양 북두칠성이 북쪽 하늘을 천천히 돌며 북극성의 방향을 알려 주고 있어요.",
            storyEn: "The familiar Big Dipper gently pointing the way to Polaris."
        ),
        ConstellationCatalogEntry(
            nameKo: "거문고자리", nameEn: "Lyra",
            raHours: 18.62, decDeg: 38.8,
            brightestStarKo: "직녀성으로 불리는 베가", brightestStarEn: "Vega",
            magnitude: 0.03,
            storyKo: "은하수 서쪽에서 푸른빛으로 빛나는 직녀성 베가가 여름밤의 운치를 더해 줘요.",
            storyEn: "Home to dazzling Vega, shimmering near the edge of the Milky Way."
        ),
        ConstellationCatalogEntry(
            nameKo: "백조자리", nameEn: "Cygnus",
            raHours: 20.69, decDeg: 45.3,
            brightestStarKo: "꼬리별 데네브", brightestStarEn: "Deneb",
            magnitude: 1.25,
            storyKo: "은하수 한가운데서 커다란 십자가 날개를 활짝 펼치고 날아가는 백조의 모습이에요.",
            storyEn: "Spreading its wide northern cross wings right down the Milky Way."
        ),
        ConstellationCatalogEntry(
            nameKo: "독수리자리", nameEn: "Aquila",
            raHours: 19.85, decDeg: 8.9,
            brightestStarKo: "견우성 알타이르", brightestStarEn: "Altair",
            magnitude: 0.77,
            storyKo: "은하수 건너편 직녀성 베가를 마주 보며 반짝이는 견우성 알타이르가 자리하고 있어요.",
            storyEn: "Bearing bright Altair across the Milky Way from Vega."
        ),
        ConstellationCatalogEntry(
            nameKo: "전갈자리", nameEn: "Scorpius",
            raHours: 16.49, decDeg: -26.4,
            brightestStarKo: "붉게 타오르는 안타레스", brightestStarEn: "fiery red Antares",
            magnitude: 0.96,
            storyKo: "남쪽 하늘 낮게 굽은 꼬리와 붉은 심장별 안타레스가 여름밤의 정취를 깊게 물들여요.",
            storyEn: "Sweeping low across the southern sky around red supergiant Antares."
        ),
        ConstellationCatalogEntry(
            nameKo: "페가수스자리", nameEn: "Pegasus",
            raHours: 23.05, decDeg: 15.2,
            brightestStarKo: "가을철 대사각형의 네 별", brightestStarEn: "the Great Square of Autumn",
            magnitude: 2.39,
            storyKo: "가을밤 하늘 한가운데 커다란 사각형을 그려 두어 주변 별자리를 찾는 멋진 기준점이 돼요.",
            storyEn: "Forming the calm Great Square that anchors the autumn sky."
        ),
        ConstellationCatalogEntry(
            nameKo: "안드로메다자리", nameEn: "Andromeda",
            raHours: 0.71, decDeg: 41.3,
            brightestStarKo: "알페라츠와 안드로메다 은하", brightestStarEn: "Alpheratz and the Andromeda Galaxy",
            magnitude: 2.06,
            storyKo: "맑고 어두운 밤에는 우리 은하에서 가장 가까운 이웃, 안드로메다 은하의 아스라한 빛을 품고 있어요.",
            storyEn: "Holding our nearest major spiral neighbor, the Andromeda Galaxy."
        ),
        ConstellationCatalogEntry(
            nameKo: "페르세우스자리", nameEn: "Perseus",
            raHours: 3.41, decDeg: 49.9,
            brightestStarKo: "미르파크와 밝기가 변하는 알골", brightestStarEn: "Mirfak and the winking star Algol",
            magnitude: 1.79,
            storyKo: "은하수가 흘러가는 북동쪽 하늘에서 고대 신화의 영웅 이야기가 별빛으로 이어지고 있어요.",
            storyEn: "Stretching along the Milky Way with bright Mirfak and variable Algol."
        ),
    ]

    private static let meteorShowers: [MeteorShowerEntry] = [
        MeteorShowerEntry(nameKo: "사분의자리 유성우", nameEn: "Quadrantid meteor shower", radiantKo: "목동자리 부근", radiantEn: "Boötes", startMonth: 1, startDay: 1, peakMonth: 1, peakDay: 4, endMonth: 1, endDay: 7, zhr: 80),
        MeteorShowerEntry(nameKo: "거문고자리 유성우", nameEn: "Lyrid meteor shower", radiantKo: "거문고자리", radiantEn: "Lyra", startMonth: 4, startDay: 16, peakMonth: 4, peakDay: 22, endMonth: 4, endDay: 25, zhr: 18),
        MeteorShowerEntry(nameKo: "페르세우스자리 유성우", nameEn: "Perseid meteor shower", radiantKo: "페르세우스자리", radiantEn: "Perseus", startMonth: 7, startDay: 25, peakMonth: 8, peakDay: 13, endMonth: 8, endDay: 20, zhr: 100),
        MeteorShowerEntry(nameKo: "오리온자리 유성우", nameEn: "Orionid meteor shower", radiantKo: "오리온자리", radiantEn: "Orion", startMonth: 10, startDay: 15, peakMonth: 10, peakDay: 21, endMonth: 10, endDay: 27, zhr: 20),
        MeteorShowerEntry(nameKo: "사자자리 유성우", nameEn: "Leonid meteor shower", radiantKo: "사자자리", radiantEn: "Leo", startMonth: 11, startDay: 12, peakMonth: 11, peakDay: 17, endMonth: 11, endDay: 21, zhr: 15),
        MeteorShowerEntry(nameKo: "쌍둥이자리 유성우", nameEn: "Geminid meteor shower", radiantKo: "쌍둥이자리", radiantEn: "Gemini", startMonth: 12, startDay: 7, peakMonth: 12, peakDay: 14, endMonth: 12, endDay: 18, zhr: 120),
    ]

    /// Computes tonight's real astronomical night-sky facts (moon phase, visible constellations at 21:00
    /// local time with real altitude & compass direction, seasonal asterisms, and active meteor showers).
    static func computeStarNews(
        date: Date = Date(),
        city: AIDJWeatherCity = .seoul
    ) -> AIDJStarNewsFact {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = city.timeZone
        var comps = cal.dateComponents([.year, .month, .day], from: date)
        comps.hour = 21
        comps.minute = 0
        comps.second = 0
        let night9PM = cal.date(from: comps) ?? date

        // 1. Julian Date & Moon Phase (Meeus synodic month)
        let jd = night9PM.timeIntervalSince1970 / 86400.0 + 2440587.5
        let synodicMonth = 29.530588853
        let knownNewMoonJD = 2451550.09766 // 2000-01-06 18:14 UTC
        var lunarAge = (jd - knownNewMoonJD).truncatingRemainder(dividingBy: synodicMonth)
        if lunarAge < 0 { lunarAge += synodicMonth }
        let phaseFraction = lunarAge / synodicMonth
        let illumFraction = 0.5 * (1.0 - cos(2.0 * Double.pi * phaseFraction))
        let illumPercent = min(100, max(0, Int((illumFraction * 100.0).rounded())))
        let halfCycle = synodicMonth * 0.5
        var daysToFull = halfCycle - lunarAge
        if daysToFull < -0.5 { daysToFull += synodicMonth }
        daysToFull = max(0, daysToFull)

        let (moonKo, moonEn): (String, String) = {
            switch lunarAge {
            case ..<1.2, 28.3...: return ("삭에 가까운 그믐달", "new moon")
            case 1.2..<6.2: return ("초승달", "waxing crescent moon")
            case 6.2..<8.6: return ("상현달", "first quarter moon")
            case 8.6..<13.5: return ("차오르는 달", "waxing gibbous moon")
            case 13.5..<16.1: return ("보름달", "full moon")
            case 16.1..<21.0: return ("기우는 달", "waning gibbous moon")
            case 21.0..<23.4: return ("하현달", "last quarter moon")
            default: return ("그믐달", "waning crescent moon")
            }
        }()

        // 2. Local Sidereal Time at 21:00 local time (degrees)
        let dJ2000 = jd - 2451545.0
        var gmstDeg = (280.46061837 + 360.98564736629 * dJ2000).truncatingRemainder(dividingBy: 360.0)
        if gmstDeg < 0 { gmstDeg += 360.0 }
        var lstDeg = (gmstDeg + city.longitude).truncatingRemainder(dividingBy: 360.0)
        if lstDeg < 0 { lstDeg += 360.0 }

        let latRad = city.latitude * Double.pi / 180.0
        let sinLat = sin(latRad)
        let cosLat = cos(latRad)

        func altAz(raHours: Double, decDeg: Double) -> (alt: Double, az: Double) {
            let raDeg = raHours * 15.0
            let haRad = (lstDeg - raDeg) * Double.pi / 180.0
            let decRad = decDeg * Double.pi / 180.0
            let sinAlt = max(-1.0, min(1.0, sin(decRad) * sinLat + cos(decRad) * cosLat * cos(haRad)))
            let altRad = asin(sinAlt)
            let cosAlt = max(1e-6, cos(altRad))
            let cosAz = max(-1.0, min(1.0, (sin(decRad) - sinAlt * sinLat) / (cosAlt * cosLat)))
            var azDeg = acos(cosAz) * 180.0 / Double.pi
            if sin(haRad) > 0 {
                azDeg = 360.0 - azDeg
            }
            return (altRad * 180.0 / Double.pi, azDeg)
        }

        func compassDirection(_ az: Double, alt: Double) -> (ko: String, en: String) {
            if alt >= 72 {
                return ("머리 위 높은 하늘", "high overhead")
            }
            let dirsKo = ["북쪽", "북동쪽", "동쪽", "남동쪽", "남쪽", "남서쪽", "서쪽", "북서쪽"]
            let dirsEn = ["northern", "northeastern", "eastern", "southeastern", "southern", "southwestern", "western", "northwestern"]
            let idx = Int(((az.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0) / 45.0).rounded()) % 8
            if alt >= 50 {
                return ("\(dirsKo[idx]) 높은 하늘", "high in the \(dirsEn[idx]) sky")
            }
            return ("\(dirsKo[idx]) 하늘", "in the \(dirsEn[idx]) sky")
        }

        // Rank visible constellations at 21:00 (prefer high-altitude bright seasonal constellations)
        let visible: [AIDJStarConstellationView] = constellationCatalog.compactMap { entry in
            let pos = altAz(raHours: entry.raHours, decDeg: entry.decDeg)
            guard pos.alt >= 22.0 else { return nil }
            let dir = compassDirection(pos.az, alt: pos.alt)
            return AIDJStarConstellationView(
                nameKo: entry.nameKo,
                nameEn: entry.nameEn,
                brightestStarKo: entry.brightestStarKo,
                brightestStarEn: entry.brightestStarEn,
                storyKo: entry.storyKo,
                storyEn: entry.storyEn,
                directionKo: dir.ko,
                directionEn: dir.en,
                altitudeDeg: pos.alt,
                magnitude: entry.magnitude
            )
        }.sorted { lhs, rhs in
            // Balance altitude prominence and star brightness
            let lScore = lhs.altitudeDeg * 0.45 - lhs.magnitude * 14.0
            let rScore = rhs.altitudeDeg * 0.45 - rhs.magnitude * 14.0
            return lScore > rScore
        }

        // Rotate deterministically by day-of-year among top 4 visible constellations so daily broadcasts feel fresh
        let dayOfYear = cal.ordinality(of: .day, in: .year, for: date) ?? 1
        let topPool = Array(visible.prefix(4))
        let featured: AIDJStarConstellationView
        let secondary: AIDJStarConstellationView?
        if !topPool.isEmpty {
            let pickIdx = dayOfYear % topPool.count
            featured = topPool[pickIdx]
            secondary = topPool.count > 1 ? topPool[(pickIdx + 1) % topPool.count] : nil
        } else {
            let fallback = constellationCatalog[0]
            featured = AIDJStarConstellationView(
                nameKo: fallback.nameKo, nameEn: fallback.nameEn,
                brightestStarKo: fallback.brightestStarKo, brightestStarEn: fallback.brightestStarEn,
                storyKo: fallback.storyKo, storyEn: fallback.storyEn,
                directionKo: "남쪽 하늘", directionEn: "in the southern sky",
                altitudeDeg: 45, magnitude: fallback.magnitude
            )
            secondary = nil
        }

        // 3. Seasonal asterism visibility check at 21:00
        let asterismChecks: [(ko: String, en: String, ra: Double, dec: Double)] = [
            ("겨울철 대삼각형", "the Winter Triangle", 6.5, 5.0),
            ("봄철 대곡선", "the Spring Great Curve", 13.8, 12.0),
            ("여름철 대삼각형", "the Summer Triangle", 19.7, 31.0),
            ("가을철 대사각형", "the Great Square of Pegasus", 23.4, 20.0),
        ]
        let visibleAsterism = asterismChecks
            .map { ($0.ko, $0.en, altAz(raHours: $0.ra, decDeg: $0.dec).alt) }
            .filter { $0.2 >= 28.0 }
            .max(by: { $0.2 < $1.2 })

        // 4. Active meteor shower check
        let year = comps.year ?? 2026
        let todayDay = cal.date(from: DateComponents(year: year, month: comps.month, day: comps.day)) ?? date
        var matchedShower: AIDJStarMeteorShowerView?
        for s in meteorShowers {
            guard let startDate = cal.date(from: DateComponents(year: year, month: s.startMonth, day: s.startDay)),
                  let endDate = cal.date(from: DateComponents(year: year, month: s.endMonth, day: s.endDay)),
                  let peakDate = cal.date(from: DateComponents(year: year, month: s.peakMonth, day: s.peakDay)) else {
                continue
            }
            if todayDay >= startDate && todayDay <= endDate {
                let daysToPeak = Int((peakDate.timeIntervalSince(todayDay) / 86400.0).rounded())
                matchedShower = AIDJStarMeteorShowerView(
                    nameKo: s.nameKo, nameEn: s.nameEn,
                    radiantKo: s.radiantKo, radiantEn: s.radiantEn,
                    daysToPeak: daysToPeak, zhr: s.zhr
                )
                break
            }
        }

        return AIDJStarNewsFact(
            city: city,
            moonPhaseKo: moonKo,
            moonPhaseEn: moonEn,
            moonIlluminationPercent: illumPercent,
            daysToFullMoon: daysToFull,
            featuredConstellation: featured,
            secondaryConstellation: secondary,
            activeShower: matchedShower,
            asterismKo: visibleAsterism?.0,
            asterismEn: visibleAsterism?.1
        )
    }

    /// Builds warm, poetic, TTS-safe "별그대소식 (오늘의 밤하늘)" DJ radio corner clips.
    /// In two-host mode (`cast.duoMode == true`), generates a natural multi-turn dialogue between both DJs.
    static func buildStarNewsClips(
        fact: AIDJStarNewsFact,
        cast: AIDJVoiceCastConfig,
        korean: Bool,
        useStyleFallback: Bool = true,
        nextTrack: AIPlaylistTrack? = nil
    ) -> [AIDJSpeechClip] {
        let lang = korean ? "ko" : "en"
        let host1 = cast.host1.effectiveDisplayName(for: .primary, korean: korean, useStyleFallback: useStyleFallback)
        let host2 = cast.host2.effectiveDisplayName(for: .secondary, korean: korean, useStyleFallback: useStyleFallback)
        let star = fact.featuredConstellation

        let nextTrackLeadDisplay: String
        let nextTrackLeadSpoken: String
        if let nextTrack {
            let da = AIDJVoiceSupport.cleanDisplayArtist(for: nextTrack)
            let dt = AIDJVoiceSupport.cleanDisplayTitle(for: nextTrack)
            let sa = AIDJVoiceSupport.spokenArtist(for: nextTrack, korean: korean)
            let st = AIDJVoiceSupport.spokenTitle(for: nextTrack, korean: korean)
            if korean {
                let dispSong = da.isEmpty ? AIDJVoiceSupport.koreanCopula(dt) : "\(da)의 \(AIDJVoiceSupport.koreanCopula(dt))"
                nextTrackLeadDisplay = "별빛과 잘 어울리는 다음 곡은 \(dispSong)."
                nextTrackLeadSpoken = AIDJVoiceSupport.formatKoreanSpokenSongClause(
                    artist: sa,
                    title: st,
                    leadPrefix: "별빛과 잘 어울리는 다음 곡은"
                )
            } else {
                let dispSong = da.isEmpty ? dt : "\(dt) by \(da)"
                let spkSong = sa.isEmpty ? st : "\(st) by \(sa)"
                nextTrackLeadDisplay = "Continuing our night-sky set with \(dispSong)."
                nextTrackLeadSpoken = "Continuing our night-sky set with \(spkSong)."
            }
        } else {
            nextTrackLeadDisplay = korean
                ? "하늘이 맑다면 오늘 밤 잠깐 올려다보세요. 다음 노래 이어 갈게요."
                : "If the sky is clear tonight, take a quiet moment to look up. Let's keep the music going."
            nextTrackLeadSpoken = nextTrackLeadDisplay
        }

        if korean {
            let sceneLine = "오늘 밤 아홉 시쯤 \(star.directionKo)을 올려다보시면 \(koreanParticle(star.nameKo, consonant: "이", vowel: "가")) 환하게 빛나고 있어요. \(star.storyKo)"

            let skyExtraLine: String
            if let shower = fact.activeShower {
                let whenText: String
                if abs(shower.daysToPeak) <= 1 {
                    whenText = "바로 오늘 밤 무렵이 가장 많이 떨어지는 극대 시기예요."
                } else if shower.daysToPeak > 1 {
                    whenText = "극대까지 \(koreanSinoNumber(shower.daysToPeak))일 정도 남아 있어서 밤하늘을 지켜보기 좋은 때예요."
                } else {
                    whenText = "극대는 조금 지났지만 고요한 밤에 가끔 별똥별이 스쳐 지나가요."
                }
                let moonNote = fact.moonIlluminationPercent >= 65
                    ? "달빛이 조금 밝은 편이지만 \(shower.radiantKo) 쪽 어두운 하늘을 천천히 바라보시면 좋아요."
                    : "오늘은 \(fact.moonPhaseKo)이라 달빛 방해가 적어서 별을 보기에 참 좋아요."
                skyExtraLine = "요즘은 \(shower.nameKo) 활동 기간이기도 해요. \(whenText) \(moonNote)"
            } else if let asterism = fact.asterismKo {
                let fullSoon = fact.daysToFullMoon <= 2.5
                    ? "며칠 안에 둥근 보름달도 만나실 수 있어요."
                    : "오늘은 \(koreanParticle(fact.moonPhaseKo, consonant: "이", vowel: "가")) 밤하늘에 잔잔하게 떠 있어요."
                skyExtraLine = "\(star.brightestStarKo) 주변으로 \(asterism)도 함께 그려져요. \(fullSoon)"
            } else {
                skyExtraLine = "\(star.brightestStarKo) 빛이 참 고운 밤이에요. 오늘은 \(koreanParticle(fact.moonPhaseKo, consonant: "과", vowel: "와")) 함께 밤하늘이 차분하게 열려 있어요."
            }

            func starSpoken(_ text: String) -> String {
                // Add subtle natural spaces for compound titles and long Greek/Latin constellation
                // loanwords (spokenText only, preserving standard Korean orthography in display text)
                // so neural/ONNX G2P pronounces every foreign syllable crisply without slurring.
                var spaced = text.replacingOccurrences(of: "별그대소식", with: "별그대 소식")
                let constellationSpacing: [(String, String)] = [
                    ("카시오페이아자리", "카시오페이아 자리"),
                    ("안드로메다자리", "안드로메다 자리"),
                    ("페르세우스자리", "페르세우스 자리"),
                    ("페가수스자리", "페가수스 자리"),
                    ("오리온자리", "오리온 자리"),
                    ("베텔게우스", "베텔 게우스"),
                    ("플레이아데스", "플레이 아데스"),
                    ("알데바란", "알데 바란"),
                    ("아크투루스", "아크 투루스"),
                ]
                for (from, to) in constellationSpacing {
                    spaced = spaced.replacingOccurrences(of: from, with: to)
                }
                return AIDJVoiceSupport.sanitizeForTTS(spaced, korean: true)
            }

            if cast.duoMode {
                let turn1 = "지금부터는 하루 한 번 찾아오는 별그대소식, 오늘의 밤하늘 시간이에요. \(host2) 씨, 오늘 밤에는 어떤 별자리를 먼저 찾아보면 좋을까요?"
                let turn2 = sceneLine
                let turn3 = "와, \(star.brightestStarKo) 이야기만 들어도 오늘 밤 하늘이 궁금해지네요. 달 모양이나 다른 볼거리도 함께 보일까요?"
                let turn4 = "네, \(skyExtraLine)"
                let turn5Display = nextTrack != nil
                    ? "하늘이 맑다면 잠깐 고개를 들어 보시면 참 좋겠어요. \(nextTrackLeadDisplay)"
                    : nextTrackLeadDisplay
                let turn5Spoken = nextTrack != nil
                    ? "하늘이 맑다면 잠깐 고개를 들어 보시면 참 좋겠어요. \(nextTrackLeadSpoken)"
                    : nextTrackLeadSpoken
                return [
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: turn1,
                        spokenText: starSpoken(turn1),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .secondary,
                        hostName: host2,
                        text: turn2,
                        spokenText: starSpoken(turn2),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: turn3,
                        spokenText: starSpoken(turn3),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .secondary,
                        hostName: host2,
                        text: turn4,
                        spokenText: starSpoken(turn4),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: turn5Display,
                        spokenText: starSpoken(turn5Spoken),
                        lang: lang,
                        isStarNews: true
                    ),
                ]
            } else {
                // Split solo Star News into 3 concise clips (each ~45-65 Korean chars) so neither
                // Supertonic-3 nor OmniVoice 0.6B drifts or babbles at the end of long astronomy passages.
                let introLine = "\(host1)의 별그대소식, 오늘의 밤하늘 코너입니다. 오늘 밤 아홉 시쯤 \(star.directionKo)을 올려다보시면 \(koreanParticle(star.nameKo, consonant: "이", vowel: "가")) 환하게 빛나고 있어요."
                let middleLine = "\(star.storyKo) \(skyExtraLine)"
                let outroDisplay = nextTrack != nil
                    ? "하늘이 맑다면 잠깐 고개를 들어 보세요. \(nextTrackLeadDisplay)"
                    : nextTrackLeadDisplay
                let outroSpoken = nextTrack != nil
                    ? "하늘이 맑다면 잠깐 고개를 들어 보세요. \(nextTrackLeadSpoken)"
                    : nextTrackLeadSpoken
                return [
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: introLine,
                        spokenText: starSpoken(introLine),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: middleLine,
                        spokenText: starSpoken(middleLine),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: outroDisplay,
                        spokenText: starSpoken(outroSpoken),
                        lang: lang,
                        isStarNews: true
                    ),
                ]
            }
        } else {
            let sceneLine = "Around nine tonight, look \(star.directionEn) to spot \(star.nameEn). \(star.storyEn)"
            let extraLine: String
            if let shower = fact.activeShower {
                extraLine = "The \(shower.nameEn) is also active near \(shower.radiantEn), under a \(fact.moonPhaseEn)."
            } else if let asterism = fact.asterismEn {
                extraLine = "Nearby, \(asterism) shines above under tonight's \(fact.moonPhaseEn)."
            } else {
                extraLine = "Tonight's sky features a gentle \(fact.moonPhaseEn) alongside \(star.brightestStarEn)."
            }
            if cast.duoMode {
                let turn1 = "Time for our daily Star News, tonight's night-sky corner. \(host2), what should we look for first in tonight's sky?"
                let turn2 = sceneLine
                let turn3 = "That makes me want to step outside and spot \(star.brightestStarEn). How is the moonlight looking tonight?"
                let turn4 = extraLine
                let turn5Display = nextTrackLeadDisplay
                let turn5Spoken = nextTrackLeadSpoken
                return [
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: turn1,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(turn1, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .secondary,
                        hostName: host2,
                        text: turn2,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(turn2, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: turn3,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(turn3, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .secondary,
                        hostName: host2,
                        text: turn4,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(turn4, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: turn5Display,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(turn5Spoken, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                ]
            } else {
                let cornerTitle = "Welcome to \(host1)'s Star News, tonight's night-sky corner."
                let line1 = "\(cornerTitle) \(sceneLine)"
                let line2 = "\(extraLine) \(nextTrackLeadDisplay)"
                let line2Spoken = "\(extraLine) \(nextTrackLeadSpoken)"
                return [
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: line1,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(line1, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                    AIDJSpeechClip(
                        hostSlot: .primary,
                        hostName: host1,
                        text: line2,
                        spokenText: AIDJVoiceSupport.sanitizeForTTS(line2Spoken, korean: false),
                        lang: lang,
                        isStarNews: true
                    ),
                ]
            }
        }
    }
}

/// Keyless, cached Open-Meteo weather fetcher (strict HTTPS allowlist, no redirects, true streaming 64 KB cap,
/// lock-protected completion, 20-minute positive cache, 5-minute negative cache, non-blocking fallback).
final class AIDJWeatherFetcher {
    static let shared = AIDJWeatherFetcher()

    private let lock = NSLock()
    private var cache: [String: (fetchedAt: Date, reading: AIDJWeatherReading?)] = [:]

    private init() {}

    private final class BoundedWeatherRequestDelegate: NSObject, URLSessionDataDelegate {
        private let maxBytes: Int
        private let resultLock = NSLock()
        private let sem = DispatchSemaphore(value: 0)
        private var buffer = Data()
        private var overflowed = false
        private var statusOK = false
        private var finished = false
        private var parsedResult: AIDJWeatherReading?

        init(maxBytes: Int) {
            self.maxBytes = maxBytes
            super.init()
        }

        func waitForReading(timeout: TimeInterval) -> AIDJWeatherReading? {
            _ = sem.wait(timeout: .now() + timeout)
            resultLock.lock()
            defer { resultLock.unlock() }
            return parsedResult
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // Strictly reject redirects so requests never leave api.open-meteo.com.
            completionHandler(nil)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                completionHandler(.cancel)
                return
            }
            if http.expectedContentLength > Int64(maxBytes) {
                resultLock.lock()
                overflowed = true
                resultLock.unlock()
                completionHandler(.cancel)
                return
            }
            resultLock.lock()
            statusOK = true
            resultLock.unlock()
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            resultLock.lock()
            let exceeds = (buffer.count + data.count > maxBytes)
            if exceeds {
                overflowed = true
                buffer.removeAll(keepingCapacity: false)
                resultLock.unlock()
                dataTask.cancel()
                return
            }
            buffer.append(data)
            resultLock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            resultLock.lock()
            let shouldSignal = !finished
            finished = true
            if error == nil && statusOK && !overflowed {
                parsedResult = AIDJRadioCornerSupport.parseOpenMeteoJSON(buffer, now: Date())
            }
            buffer.removeAll(keepingCapacity: false)
            resultLock.unlock()
            if shouldSignal {
                sem.signal()
            }
        }
    }

    func fetchSync(for city: AIDJWeatherCity, timeout: TimeInterval = 3.5) -> AIDJWeatherReading? {
        let coarseLat = AIDJRadioCornerSupport.coarseCoordinate(city.latitude, min: -90, max: 90)
        let coarseLon = AIDJRadioCornerSupport.coarseCoordinate(city.longitude, min: -180, max: 180)
        let cacheKey = "\(city.id)@\(String(format: "%.1f,%.1f", locale: Locale(identifier: "en_US_POSIX"), coarseLat, coarseLon))"
        let now = Date()
        lock.lock()
        if let entry = cache[cacheKey] {
            let ttl: TimeInterval = (entry.reading != nil) ? 1200 : 300
            if now.timeIntervalSince(entry.fetchedAt) < ttl {
                lock.unlock()
                return entry.reading
            }
        }
        lock.unlock()

        guard let url = AIDJRadioCornerSupport.openMeteoURL(for: city),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == AIDJRadioCornerSupport.allowedWeatherHost else {
            return nil
        }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        req.setValue("MacSuite-AIDJ/1.0", forHTTPHeaderField: "User-Agent")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 0.5
        let delegate = BoundedWeatherRequestDelegate(maxBytes: AIDJRadioCornerSupport.maxWeatherResponseBytes)
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: req)
        task.resume()
        let parsed = delegate.waitForReading(timeout: timeout + 0.8)

        lock.lock()
        cache[cacheKey] = (Date(), parsed)
        lock.unlock()
        return parsed
    }
}
