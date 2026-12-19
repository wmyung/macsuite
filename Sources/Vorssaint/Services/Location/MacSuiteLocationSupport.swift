// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct MacSuiteResolvedLocation: Codable, Equatable, Sendable {
    let nameKo: String
    let nameEn: String
    let latitude: Double
    let longitude: Double
    let accuracyMeters: Double?
    let updatedAt: Date
    let timeZoneIdentifier: String?

    init(
        nameKo: String,
        nameEn: String,
        latitude: Double,
        longitude: Double,
        accuracyMeters: Double?,
        updatedAt: Date,
        timeZoneIdentifier: String? = nil
    ) {
        self.nameKo = nameKo
        self.nameEn = nameEn
        self.latitude = latitude
        self.longitude = longitude
        self.accuracyMeters = accuracyMeters
        self.updatedAt = updatedAt
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    func displayName(korean: Bool) -> String {
        let primary = (korean ? nameKo : nameEn).trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty { return primary }
        let fallback = (korean ? nameEn : nameKo).trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty
            ? String(format: "%.2f°, %.2f°", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
            : fallback
    }

    func encode() -> Data? {
        try? JSONEncoder().encode(self)
    }

    static func decode(_ data: Data?) -> MacSuiteResolvedLocation? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(MacSuiteResolvedLocation.self, from: data)
    }
}

enum MacSuiteLocationSupport {
    struct KnownPlace: Equatable, Sendable {
        let id: String
        let nameKo: String
        let nameEn: String
        let latitude: Double
        let longitude: Double
        let radiusKm: Double
    }

    /// Fine-grained Korean & global district gazetteer so coordinates in suburban districts
    /// (e.g. Bundang / Pangyo / Suji / Suwon / Ilsan / Dongtan) never collapse into "Seoul".
    static let knownKoreanDistricts: [KnownPlace] = [
        KnownPlace(id: "bundang", nameKo: "성남 분당", nameEn: "Bundang, Seongnam", latitude: 37.3784, longitude: 127.1145, radiusKm: 12.0),
        KnownPlace(id: "seongnam", nameKo: "성남", nameEn: "Seongnam", latitude: 37.4449, longitude: 127.1388, radiusKm: 10.0),
        KnownPlace(id: "suji", nameKo: "용인 수지", nameEn: "Suji, Yongin", latitude: 37.3221, longitude: 127.0978, radiusKm: 9.0),
        KnownPlace(id: "yongin", nameKo: "용인", nameEn: "Yongin", latitude: 37.2411, longitude: 127.1776, radiusKm: 14.0),
        KnownPlace(id: "suwon", nameKo: "수원", nameEn: "Suwon", latitude: 37.2636, longitude: 127.0286, radiusKm: 12.0),
        KnownPlace(id: "dongtan", nameKo: "화성 동탄", nameEn: "Dongtan, Hwaseong", latitude: 37.2006, longitude: 127.0748, radiusKm: 11.0),
        KnownPlace(id: "anyang", nameKo: "안양 평촌", nameEn: "Anyang", latitude: 37.3943, longitude: 126.9568, radiusKm: 9.0),
        KnownPlace(id: "gwacheon", nameKo: "과천", nameEn: "Gwacheon", latitude: 37.4292, longitude: 126.9876, radiusKm: 6.0),
        KnownPlace(id: "hanam", nameKo: "하남", nameEn: "Hanam", latitude: 37.5393, longitude: 127.2149, radiusKm: 9.0),
        KnownPlace(id: "goyang", nameKo: "고양 일산", nameEn: "Ilsan, Goyang", latitude: 37.6584, longitude: 126.7745, radiusKm: 12.0),
        KnownPlace(id: "bucheon", nameKo: "부천", nameEn: "Bucheon", latitude: 37.5034, longitude: 126.7660, radiusKm: 8.0),
        KnownPlace(id: "songdo", nameKo: "인천 송도", nameEn: "Songdo, Incheon", latitude: 37.3894, longitude: 126.6442, radiusKm: 10.0),
        KnownPlace(id: "incheon", nameKo: "인천", nameEn: "Incheon", latitude: 37.4563, longitude: 126.7052, radiusKm: 14.0),
        KnownPlace(id: "gangnam", nameKo: "서울 강남", nameEn: "Gangnam, Seoul", latitude: 37.5172, longitude: 127.0473, radiusKm: 6.5),
        KnownPlace(id: "songpa", nameKo: "서울 송파", nameEn: "Songpa, Seoul", latitude: 37.5145, longitude: 127.1066, radiusKm: 6.0),
        KnownPlace(id: "seocho", nameKo: "서울 서초", nameEn: "Seocho, Seoul", latitude: 37.4837, longitude: 127.0324, radiusKm: 5.5),
        KnownPlace(id: "mapo", nameKo: "서울 마포", nameEn: "Mapo, Seoul", latitude: 37.5663, longitude: 126.9019, radiusKm: 6.0),
        KnownPlace(id: "seoul", nameKo: "서울", nameEn: "Seoul", latitude: 37.5665, longitude: 126.9780, radiusKm: 14.0),
        KnownPlace(id: "busan", nameKo: "부산", nameEn: "Busan", latitude: 35.1796, longitude: 129.0756, radiusKm: 24.0),
        KnownPlace(id: "daegu", nameKo: "대구", nameEn: "Daegu", latitude: 35.8714, longitude: 128.6014, radiusKm: 20.0),
        KnownPlace(id: "daejeon", nameKo: "대전", nameEn: "Daejeon", latitude: 36.3504, longitude: 127.3845, radiusKm: 18.0),
        KnownPlace(id: "gwangju", nameKo: "광주", nameEn: "Gwangju", latitude: 35.1595, longitude: 126.8526, radiusKm: 18.0),
        KnownPlace(id: "jeju", nameKo: "제주", nameEn: "Jeju", latitude: 33.4996, longitude: 126.5312, radiusKm: 35.0),
        KnownPlace(id: "gangneung", nameKo: "강릉", nameEn: "Gangneung", latitude: 37.7519, longitude: 128.8761, radiusKm: 20.0),
    ]

    static func haversineKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6371.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0)
            * sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
        return r * c
    }

    static func nearestKoreanDistrict(latitude: Double, longitude: Double) -> KnownPlace? {
        var best: (place: KnownPlace, dist: Double)?
        for place in knownKoreanDistricts {
            let d = haversineKm(lat1: latitude, lon1: longitude, lat2: place.latitude, lon2: place.longitude)
            if d <= place.radiusKm {
                if best == nil || d < best!.dist {
                    best = (place, d)
                }
            }
        }
        return best?.place
    }

    /// Formats a Korean CLPlacemark into a concise, accurate district name such as
    /// `"성남 분당"` instead of collapsing Gyeonggi suburbs into `"서울"`.
    static func formatKoreanPlacemark(
        countryCode: String?,
        administrativeArea: String?,
        locality: String?,
        subLocality: String?,
        latitude: Double,
        longitude: Double
    ) -> String {
        let isKorea = (countryCode?.uppercased() == "KR")
            || (latitude >= 33.0 && latitude <= 38.9 && longitude >= 124.5 && longitude <= 131.0)

        let cleanCity = stripKoreanSuffix(locality)
        let cleanSub = stripKoreanSuffix(subLocality)
        let cleanAdmin = stripKoreanSuffix(administrativeArea)

        if isKorea {
            let coordDistrict = nearestKoreanDistrict(latitude: latitude, longitude: longitude)
            // If exact coordinates clearly lie in a suburban Korean district (e.g. Bundang/Suji/Suwon)
            // but the geocoder returned coarse "서울" with no matching sub-district, trust the precise coordinate district!
            if let d = coordDistrict, d.id != "seoul",
               (cleanCity == "서울" || (cleanCity.isEmpty && cleanAdmin == "서울")),
               cleanSub.isEmpty {
                return d.nameKo
            }
            // Prefer exact sub-district (구/동) paired with city (e.g. "성남 분당", "서울 강남", "용인 수지")
            if !cleanCity.isEmpty && !cleanSub.isEmpty && cleanCity != cleanSub {
                return "\(cleanCity) \(cleanSub)"
            }
            // If CLGeocoder returned administrativeArea + subLocality (common for Seoul/Busan/Seongnam)
            if !cleanAdmin.isEmpty && !cleanSub.isEmpty && cleanAdmin != cleanSub && !cleanAdmin.hasSuffix("도") {
                return "\(cleanAdmin) \(cleanSub)"
            }
            if !cleanCity.isEmpty {
                if let d = coordDistrict, d.nameKo.hasPrefix(cleanCity) {
                    return d.nameKo
                }
                return cleanCity
            }
            if let d = coordDistrict {
                return d.nameKo
            }
            if !cleanAdmin.isEmpty {
                return cleanAdmin
            }
        } else {
            if !cleanCity.isEmpty && !cleanSub.isEmpty && cleanCity != cleanSub {
                return "\(cleanCity) \(cleanSub)"
            }
            if !cleanCity.isEmpty { return cleanCity }
            if !cleanAdmin.isEmpty { return cleanAdmin }
        }
        return String(format: "%.2f°, %.2f°", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
    }

    static func formatEnglishPlacemark(
        countryCode: String?,
        administrativeArea: String?,
        locality: String?,
        subLocality: String?,
        latitude: Double,
        longitude: Double
    ) -> String {
        let isKorea = (countryCode?.uppercased() == "KR")
            || (latitude >= 33.0 && latitude <= 38.9 && longitude >= 124.5 && longitude <= 131.0)

        let city = cleanEnglishPlace(locality)
        let sub = cleanEnglishPlace(subLocality)
        let admin = cleanEnglishPlace(administrativeArea)

        if isKorea, let district = nearestKoreanDistrict(latitude: latitude, longitude: longitude),
           district.id != "seoul",
           sub.isEmpty,
           (city.caseInsensitiveCompare("Seoul") == .orderedSame || (city.isEmpty && admin.caseInsensitiveCompare("Seoul") == .orderedSame)) {
            return district.nameEn
        }
        if !sub.isEmpty && !city.isEmpty && sub.caseInsensitiveCompare(city) != .orderedSame {
            return "\(sub), \(city)"
        }
        if isKorea, let district = nearestKoreanDistrict(latitude: latitude, longitude: longitude) {
            if city.isEmpty || district.nameEn.localizedCaseInsensitiveContains(city) {
                return district.nameEn
            }
        }
        if !city.isEmpty { return city }
        if !sub.isEmpty { return sub }
        if !admin.isEmpty { return admin }
        return String(format: "%.2f°, %.2f°", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
    }

    private static func stripKoreanSuffix(_ raw: String?) -> String {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return "" }
        for suffix in ["특별시", "광역시", "특별자치시", "특별자치도"] {
            if s.hasSuffix(suffix) && s.count > suffix.count {
                s = String(s.dropLast(suffix.count))
                return s
            }
        }
        if s.count >= 3 && (s.hasSuffix("시") || s.hasSuffix("구") || s.hasSuffix("군")) {
            s = String(s.dropLast())
        }
        return s
    }

    private static func cleanEnglishPlace(_ raw: String?) -> String {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return "" }
        for suffix in ["-si", "-gu", "-gun", " City", " District"] {
            if s.hasSuffix(suffix) && s.count > suffix.count + 1 {
                s = String(s.dropLast(suffix.count))
                break
            }
        }
        return s
    }
}
