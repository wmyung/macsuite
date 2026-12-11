// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CryptoKit
import Foundation

/// Curated grouping for built-in Supertonic-3 voice style presets.
enum AIDJVoiceStyleCategory: String, CaseIterable, Identifiable, Codable {
    case radioDJ = "radio_dj"
    case storyHealing = "story_healing"
    case listenerFavorites = "listener_favorites"
    case classicOriginals = "classic_originals"

    var id: String { rawValue }

    func title(korean: Bool) -> String {
        switch self {
        case .radioDJ:
            return korean ? "라디오 DJ 스타일 (8종)" : "Radio DJ Styles (8)"
        case .storyHealing:
            return korean ? "사연 · 스토리텔링 · 힐링 (5종)" : "Storytelling & Healing (5)"
        case .listenerFavorites:
            return korean ? "취향별 매력 보이스 (7종)" : "Listener Favorites (7)"
        case .classicOriginals:
            return korean ? "Supertonic 기본 오리지널 (10종)" : "Supertonic Originals (10)"
        }
    }
}

/// Pure, license-clean Supertonic-3 voice style definition.
///
/// Rather than bundling third-party neural style tensors inside the GPL-3.0-or-later repository,
/// each curated archetype defines an exact per-token unit-hypersphere blend recipe over the user's
/// locally installed Supertonic-3 base styles (`F1`-`F5`, `M1`-`M5`). At runtime or on export,
/// `dj-voice-worker.py` materializes standard Supertonic `.json` style files (`style_ttl`, `style_dp`)
/// directly on the user's Mac.
struct AIDJVoiceStylePreset: Identifiable, Equatable {
    let id: String
    let category: AIDJVoiceStyleCategory
    let isFemale: Bool
    let defaultNameKo: String
    let defaultNameEn: String
    let nameKo: String
    let nameEn: String
    let taglineKo: String
    let taglineEn: String
    let recommendedSpeed: Double
    let ttlWeights: [String: Double]
    let dpWeights: [String: Double]
    let toneHintEn: String

    var isOriginalBase: Bool {
        category == .classicOriginals
    }

    var jsonFileName: String {
        "\(id).json"
    }

    func defaultHostName(korean: Bool) -> String {
        korean ? defaultNameKo : defaultNameEn
    }

    func displayName(korean: Bool) -> String {
        korean ? nameKo : nameEn
    }

    func genderBadge(korean: Bool) -> String {
        if korean {
            return isFemale ? "여성" : "남성"
        }
        return isFemale ? "Female" : "Male"
    }

    func menuLabel(korean: Bool) -> String {
        "\(defaultHostName(korean: korean)) · \(displayName(korean: korean)) (\(genderBadge(korean: korean)))"
    }

    func tagline(korean: Bool) -> String {
        korean ? taglineKo : taglineEn
    }

    /// Deterministic fingerprint of the blend recipe for WAV clip cache invalidation.
    var recipeFingerprint: String {
        let posix = Locale(identifier: "en_US_POSIX")
        let ttlPart = ttlWeights.keys.sorted().map { k in
            "\(k):\(String(format: "%.3f", locale: posix, ttlWeights[k] ?? 0))"
        }.joined(separator: ",")
        let dpPart = dpWeights.keys.sorted().map { k in
            "\(k):\(String(format: "%.3f", locale: posix, dpWeights[k] ?? 0))"
        }.joined(separator: ",")
        return "\(id)|ttl=\(ttlPart)|dp=\(dpPart)"
    }

    /// JSON-serializable recipe dictionary consumed by `Resources/dj-voice-worker.py`.
    func workerRecipePayload() -> [String: Any] {
        [
            "id": id,
            "category": category.rawValue,
            "gender": isFemale ? "female" : "male",
            "default_name_ko": defaultNameKo,
            "default_name_en": defaultNameEn,
            "name_ko": nameKo,
            "name_en": nameEn,
            "description_ko": taglineKo,
            "description_en": taglineEn,
            "recommended_speed": recommendedSpeed,
            "ttl": ttlWeights,
            "dp": dpWeights,
        ]
    }
}

/// One-click two-host radio pairing combining complementary voice styles.
struct AIDJVoiceDuoPreset: Identifiable, Equatable {
    let id: String
    let nameKo: String
    let nameEn: String
    let taglineKo: String
    let taglineEn: String
    let host1PresetID: String
    let host2PresetID: String

    func displayName(korean: Bool) -> String {
        korean ? nameKo : nameEn
    }

    func tagline(korean: Bool) -> String {
        korean ? taglineKo : taglineEn
    }
}

/// Catalog of 30 Supertonic-3 voice styles (20 curated radio/storytelling/taste archetypes + 10 originals)
/// and 6 curated two-host radio duo pairings.
enum AIDJVoiceStyleCatalog {
    static let baseVoices: [String] = [
        "F1", "F2", "F3", "F4", "F5",
        "M1", "M2", "M3", "M4", "M5",
    ]

    static let baseVoiceSet: Set<String> = Set(baseVoices)

    static let presets: [AIDJVoiceStylePreset] = [
        // MARK: - 1. Radio DJ Styles (8)
        AIDJVoiceStylePreset(
            id: "midnight-fm-baritone",
            category: .radioDJ,
            isFemale: false,
            defaultNameKo: "태성",
            defaultNameEn: "Arthur",
            nameKo: "심야 올드팝 중저음 FM",
            nameEn: "Midnight FM Baritone",
            taglineKo: "깊고 여유로운 중저음으로 클래식 팝·록을 풀어내는 정통 심야 FM 스타일",
            taglineEn: "Deep, unhurried late-night FM baritone suited for classic pop and rock",
            recommendedSpeed: 0.95,
            ttlWeights: ["M2": 0.65, "M5": 0.35],
            dpWeights: ["M2": 0.55, "M5": 0.45],
            toneHintEn: "Deep, understated late-night FM host with dry wit and unhurried classic-music storytelling"
        ),
        AIDJVoiceStylePreset(
            id: "dawn-ballad-velvet",
            category: .radioDJ,
            isFemale: true,
            defaultNameKo: "서연",
            defaultNameEn: "Clara",
            nameKo: "새벽 감성 벨벳 알토",
            nameEn: "Dawn Ballad Velvet",
            taglineKo: "따뜻하고 포근한 저음 알토로 새벽 발라드와 사연을 감싸주는 심야 라디오 톤",
            taglineEn: "Warm, velvety low-alto female voice made for 2 AM ballads and quiet essays",
            recommendedSpeed: 0.95,
            ttlWeights: ["F3": 0.65, "F5": 0.35],
            dpWeights: ["F3": 0.70, "F5": 0.30],
            toneHintEn: "Poetic, warm midnight ballad radio host who connects songs gently to quiet emotions"
        ),
        AIDJVoiceStylePreset(
            id: "morning-pop-sparkle",
            category: .radioDJ,
            isFemale: true,
            defaultNameKo: "다솜",
            defaultNameEn: "Hazel",
            nameKo: "상쾌한 모닝 팝 쇼",
            nameEn: "Morning Pop Sparkle",
            taglineKo: "경쾌하고 산뜻한 하이톤과 리듬감으로 출근길 에너지를 깨우는 모닝 쇼 톤",
            taglineEn: "Bright, energetic morning pop host with crisp rhythm and cheerful warmth",
            recommendedSpeed: 1.12,
            ttlWeights: ["F2": 0.65, "F4": 0.35],
            dpWeights: ["F4": 0.60, "F2": 0.40],
            toneHintEn: "Bright, cheerful morning pop radio host with snappy pacing and upbeat encouragement"
        ),
        AIDJVoiceStylePreset(
            id: "drive-time-witty",
            category: .radioDJ,
            isFemale: false,
            defaultNameKo: "태호",
            defaultNameEn: "Liam",
            nameKo: "재치 있는 드라이브 쇼",
            nameEn: "Drive-Time Witty Host",
            taglineKo: "경쾌한 템포와 유쾌한 입담으로 퇴근길 드라이브를 살려주는 남성 진행자 톤",
            taglineEn: "Lively, conversational drive-time male host with brisk tempo and lighthearted charm",
            recommendedSpeed: 1.12,
            ttlWeights: ["M1": 0.60, "M3": 0.25, "M4": 0.15],
            dpWeights: ["M3": 0.55, "M1": 0.45],
            toneHintEn: "Playful, witty drive-time host with natural conversational banter and buoyant energy"
        ),
        AIDJVoiceStylePreset(
            id: "indie-cafe-cozy",
            category: .radioDJ,
            isFemale: true,
            defaultNameKo: "솔아",
            defaultNameEn: "Nora",
            nameKo: "인디 카페 어쿠스틱",
            nameEn: "Indie Cafe Acoustic",
            taglineKo: "포근하고 나긋한 감성으로 어쿠스틱·인디 음악을 들려주는 옥상 라디오 스타일",
            taglineEn: "Soft, intimate acoustic host bringing cozy coffeehouse charm to indie tracks",
            recommendedSpeed: 1.01,
            ttlWeights: ["F5": 0.55, "F2": 0.25, "F3": 0.20],
            dpWeights: ["F5": 0.70, "F2": 0.30],
            toneHintEn: "Cozy, affectionate indie-music radio host with relaxed cafe warmth and personal taste"
        ),
        AIDJVoiceStylePreset(
            id: "indie-stage-tenor",
            category: .radioDJ,
            isFemale: false,
            defaultNameKo: "하람",
            defaultNameEn: "Noah",
            nameKo: "감성 인디 보컬 테너",
            nameEn: "Indie Stage Tenor",
            taglineKo: "맑고 산뜻한 미성 테너로 밴드·어쿠스틱 선율을 소개하는 감성 뮤지션 톤",
            taglineEn: "Clear, expressive melodic tenor with warm indie-band charisma",
            recommendedSpeed: 1.05,
            ttlWeights: ["M1": 0.70, "M4": 0.30],
            dpWeights: ["M1": 0.55, "M4": 0.45],
            toneHintEn: "Expressive, warm musician host who shares genuine affection for melodies and arrangements"
        ),
        AIDJVoiceStylePreset(
            id: "jazz-lounge-chic",
            category: .radioDJ,
            isFemale: true,
            defaultNameKo: "세린",
            defaultNameEn: "Elena",
            nameKo: "시크한 재즈 라운지",
            nameEn: "Chic Jazz Lounge",
            taglineKo: "세련되고 차분한 도시 감각으로 재즈·시티팝을 큐레이션하는 이브닝 라운지 톤",
            taglineEn: "Poised, stylish mid-low female voice tailored for jazz, city pop, and night lounges",
            recommendedSpeed: 1.00,
            ttlWeights: ["F1": 0.50, "F3": 0.35, "F4": 0.15],
            dpWeights: ["F3": 0.50, "F1": 0.50],
            toneHintEn: "Poised, effortlessly stylish lounge music curator with crisp modern elegance"
        ),
        AIDJVoiceStylePreset(
            id: "prime-evening-anchor",
            category: .radioDJ,
            isFemale: false,
            defaultNameKo: "정훈",
            defaultNameEn: "Daniel",
            nameKo: "또렷한 이브닝 뮤직쇼",
            nameEn: "Evening Music Anchor",
            taglineKo: "신뢰감 있고 명료한 발음으로 프라임타임 음악과 배경 이야기를 전하는 진행 톤",
            taglineEn: "Articulate, confident broadcast male voice for clear prime-time music curation",
            recommendedSpeed: 1.06,
            ttlWeights: ["M3": 0.65, "M2": 0.20, "M4": 0.15],
            dpWeights: ["M3": 0.60, "M4": 0.40],
            toneHintEn: "Articulate, trustworthy prime-time music host offering crisp transitions and artist notes"
        ),

        // MARK: - 2. Storytelling & Healing (5)
        AIDJVoiceStylePreset(
            id: "storybook-gentle",
            category: .storyHealing,
            isFemale: true,
            defaultNameKo: "소율",
            defaultNameEn: "Lina",
            nameKo: "동화 · 오디오북 나레이터",
            nameEn: "Gentle Storybook Narrator",
            taglineKo: "맑고 부드러운 숨결로 동화나 청취자 사연을 천천히 읽어주는 낭독 보이스",
            taglineEn: "Tender, luminous female narrator crafted for gentle storytelling and calm reading",
            recommendedSpeed: 0.96,
            ttlWeights: ["F5": 0.70, "F2": 0.20, "F1": 0.10],
            dpWeights: ["F5": 0.80, "F3": 0.20],
            toneHintEn: "Gentle, lyrical storybook narrator who reads listener postcards with fairytale warmth"
        ),
        AIDJVoiceStylePreset(
            id: "warm-sweet-baritone",
            category: .storyHealing,
            isFemale: false,
            defaultNameKo: "도윤",
            defaultNameEn: "Owen",
            nameKo: "다정한 로맨틱 보이스",
            nameEn: "Warm Romantic Voice",
            taglineKo: "부드럽고 예의 바른 미소가 느껴지는 따뜻한 청년 바리톤·테너 톤",
            taglineEn: "Soft, sincere, smiling warm male voice that feels like a kind late-evening companion",
            recommendedSpeed: 1.00,
            ttlWeights: ["M4": 0.65, "M5": 0.35],
            dpWeights: ["M4": 0.60, "M5": 0.40],
            toneHintEn: "Kind, polite, genuinely comforting host who speaks warmly and encourages the listener"
        ),
        AIDJVoiceStylePreset(
            id: "midnight-asmr-bass",
            category: .storyHealing,
            isFemale: false,
            defaultNameKo: "건우",
            defaultNameEn: "Theo",
            nameKo: "고요한 수면 · 힐링 저음",
            nameEn: "Quiet Midnight Soother",
            taglineKo: "잠들기 전 빗소리·로파이와 함께 듣기 좋은 아주 차분한 초저음 힐링 보이스",
            taglineEn: "Ultra-calm, hushed deep baritone designed for late-night rest, rain, and lo-fi",
            recommendedSpeed: 0.90,
            ttlWeights: ["M5": 0.85, "M2": 0.15],
            dpWeights: ["M5": 0.90, "M2": 0.10],
            toneHintEn: "Ultra-calm, minimalist late-night voice using short, peaceful, unhurried sentences"
        ),
        AIDJVoiceStylePreset(
            id: "empathetic-counselor",
            category: .storyHealing,
            isFemale: true,
            defaultNameKo: "은서",
            defaultNameEn: "Grace",
            nameKo: "따뜻한 공감 상담 톤",
            nameEn: "Warm Empathetic Host",
            taglineKo: "또렷하면서도 다정하게 마음을 어루만져 주는 사연 공감 특화 여성 보이스",
            taglineEn: "Balanced, deeply reassuring female voice tailored for heartfelt listener stories",
            recommendedSpeed: 0.98,
            ttlWeights: ["F1": 0.45, "F5": 0.55],
            dpWeights: ["F5": 0.60, "F1": 0.40],
            toneHintEn: "Empathetic, patient host who sincerely validates feelings before introducing a healing song"
        ),
        AIDJVoiceStylePreset(
            id: "calm-booktalk-essay",
            category: .storyHealing,
            isFemale: false,
            defaultNameKo: "인호",
            defaultNameEn: "Julian",
            nameKo: "차분한 북토크 · 에세이",
            nameEn: "Calm Booktalk Essay",
            taglineKo: "지적이고 정갈한 어조로 클래식·피아노·책 이야기를 엮어주는 에세이 진행 톤",
            taglineEn: "Thoughtful, poised male voice for classical music, piano sets, and literary commentary",
            recommendedSpeed: 0.97,
            ttlWeights: ["M2": 0.50, "M3": 0.30, "M5": 0.20],
            dpWeights: ["M2": 0.60, "M5": 0.40],
            toneHintEn: "Thoughtful, literary booktalk host pairing poetic reflections with music context"
        ),

        // MARK: - 3. Listener Favorites (7)
        AIDJVoiceStylePreset(
            id: "bright-idol-charm",
            category: .listenerFavorites,
            isFemale: true,
            defaultNameKo: "세아",
            defaultNameEn: "Tessa",
            nameKo: "상큼한 하이톤 팝스타",
            nameEn: "Bright Pop Star",
            taglineKo: "톡톡 튀는 맑은 하이톤과 세련된 매력으로 팝·케이팝에 잘 어울리는 보이스",
            taglineEn: "Sparkling, charismatic high-bright female voice suited for trendy pop and upbeat sets",
            recommendedSpeed: 1.08,
            ttlWeights: ["F2": 0.75, "F1": 0.25],
            dpWeights: ["F2": 0.55, "F4": 0.45],
            toneHintEn: "Trendy, charming, bright pop host with effortless charisma and playful energy"
        ),
        AIDJVoiceStylePreset(
            id: "crisp-studio-announcer",
            category: .listenerFavorites,
            isFemale: true,
            defaultNameKo: "지혜",
            defaultNameEn: "Claire",
            nameKo: "또렷한 스튜디오 아나운서",
            nameEn: "Crisp Studio Announcer",
            taglineKo: "깔끔하고 정확한 발음으로 오랜 시간 들어도 편안한 표준 스튜디오 여성 톤",
            taglineEn: "Clean, articulate broadcast female voice for crisp and effortless listening",
            recommendedSpeed: 1.05,
            ttlWeights: ["F1": 0.65, "F4": 0.35],
            dpWeights: ["F4": 0.50, "F1": 0.50],
            toneHintEn: "Clear, polished studio music presenter with crisp phrasing and concise track notes"
        ),
        AIDJVoiceStylePreset(
            id: "breezy-campus-friend",
            category: .listenerFavorites,
            isFemale: false,
            defaultNameKo: "준영",
            defaultNameEn: "Leo",
            nameKo: "편안한 캠퍼스 남사친",
            nameEn: "Breezy Friendly Guy",
            taglineKo: "부담 없이 친근하고 담백한 수다처럼 들리는 부드러운 일상 남성 보이스",
            taglineEn: "Relaxed, warm, approachable young male voice with natural everyday warmth",
            recommendedSpeed: 1.08,
            ttlWeights: ["M4": 0.55, "M1": 0.25, "M3": 0.20],
            dpWeights: ["M3": 0.45, "M4": 0.55],
            toneHintEn: "Friendly, down-to-earth companion voice with casual humor and relatable warmth"
        ),
        AIDJVoiceStylePreset(
            id: "classic-cinema-alto",
            category: .listenerFavorites,
            isFemale: true,
            defaultNameKo: "서영",
            defaultNameEn: "Hannah",
            nameKo: "담백한 클래식 시네마",
            nameEn: "Classic Cinema Alto",
            taglineKo: "과장 없이 진솔하고 깊이 있는 울림으로 OST·발라드를 소개하는 영화 해설 톤",
            taglineEn: "Grounded, sincere mid-deep female voice reminiscent of classic film narration",
            recommendedSpeed: 1.00,
            ttlWeights: ["F3": 0.60, "F1": 0.40],
            dpWeights: ["F3": 0.50, "F1": 0.50],
            toneHintEn: "Grounded, sincere, cinematic host who speaks plainly and deeply without exaggeration"
        ),
        AIDJVoiceStylePreset(
            id: "energetic-workout-mc",
            category: .listenerFavorites,
            isFemale: true,
            defaultNameKo: "다은",
            defaultNameEn: "Maya",
            nameKo: "파워풀 운동 · 파티 MC",
            nameEn: "Energetic Workout MC",
            taglineKo: "빠르고 힘 있는 진행으로 러닝·운동·드라이브 텐션을 끌어올리는 에너지 보이스",
            taglineEn: "Punchy, fast-paced confident female host built for workouts, running, and high energy",
            recommendedSpeed: 1.16,
            ttlWeights: ["F4": 0.75, "F2": 0.25],
            dpWeights: ["F4": 0.85, "F2": 0.15],
            toneHintEn: "High-energy, motivating, snappy host keeping momentum bright between tracks"
        ),
        AIDJVoiceStylePreset(
            id: "retro-vinyl-crooner",
            category: .listenerFavorites,
            isFemale: false,
            defaultNameKo: "상우",
            defaultNameEn: "Miles",
            nameKo: "레트로 바이닐 크루너",
            nameEn: "Retro Vinyl Crooner",
            taglineKo: "아날로그 LP 감성에 어울리는 포근하고 그윽한 레트로 남성 크루너 톤",
            taglineEn: "Warm, nostalgic low male voice made for vinyl classics, oldies, and 80s-90s grooves",
            recommendedSpeed: 0.96,
            ttlWeights: ["M2": 0.45, "M4": 0.35, "M5": 0.20],
            dpWeights: ["M5": 0.50, "M4": 0.50],
            toneHintEn: "Nostalgic vinyl-loving host who cherishes analog warmth and timeless classics"
        ),
        AIDJVoiceStylePreset(
            id: "sunny-bossa-breeze",
            category: .listenerFavorites,
            isFemale: true,
            defaultNameKo: "하늘",
            defaultNameEn: "Sora",
            nameKo: "산뜻한 브런치 보사노바",
            nameEn: "Sunny Brunch Breeze",
            taglineKo: "햇살 좋은 주말 브런치와 보사노바·어쿠스틱에 어울리는 가볍고 부드러운 여성 톤",
            taglineEn: "Airy, smiling weekend-brunch female voice suited for bossa nova and sunny afternoons",
            recommendedSpeed: 1.04,
            ttlWeights: ["F2": 0.45, "F5": 0.35, "F1": 0.20],
            dpWeights: ["F2": 0.60, "F5": 0.40],
            toneHintEn: "Lighthearted, breezy weekend-brunch host with sunny imagery and relaxed charm"
        ),

        // MARK: - 4. Classic Supertonic Originals (10)
        AIDJVoiceStylePreset(
            id: "F1",
            category: .classicOriginals,
            isFemale: true,
            defaultNameKo: "윤서",
            defaultNameEn: "Emma",
            nameKo: "F1 맑은 스튜디오 여성",
            nameEn: "F1 Clear Studio Female",
            taglineKo: "Supertonic 기본 프리셋 F1 · 또렷하고 균형 잡힌 중음역 스튜디오 톤",
            taglineEn: "Supertonic original F1 · Clear, balanced mid-range studio female voice",
            recommendedSpeed: 1.05,
            ttlWeights: ["F1": 1.0],
            dpWeights: ["F1": 1.0],
            toneHintEn: "Clear, balanced radio host"
        ),
        AIDJVoiceStylePreset(
            id: "F2",
            category: .classicOriginals,
            isFemale: true,
            defaultNameKo: "채아",
            defaultNameEn: "Zoe",
            nameKo: "F2 밝고 경쾌한 하이톤 여성",
            nameEn: "F2 Bright Cheerful Female",
            taglineKo: "Supertonic 기본 프리셋 F2 · 생동감 있고 밝은 높은 톤",
            taglineEn: "Supertonic original F2 · Bright, lively, expressive youthful female voice",
            recommendedSpeed: 1.05,
            ttlWeights: ["F2": 1.0],
            dpWeights: ["F2": 1.0],
            toneHintEn: "Bright, cheerful radio host"
        ),
        AIDJVoiceStylePreset(
            id: "F3",
            category: .classicOriginals,
            isFemale: true,
            defaultNameKo: "가은",
            defaultNameEn: "Eva",
            nameKo: "F3 차분한 저음 알토 여성",
            nameEn: "F3 Warm Deep Alto Female",
            taglineKo: "Supertonic 기본 프리셋 F3 · 깊고 여유로운 저음 알토 톤",
            taglineEn: "Supertonic original F3 · Deep, calm, unhurried warm alto female voice",
            recommendedSpeed: 1.00,
            ttlWeights: ["F3": 1.0],
            dpWeights: ["F3": 1.0],
            toneHintEn: "Calm, composed radio host"
        ),
        AIDJVoiceStylePreset(
            id: "F4",
            category: .classicOriginals,
            isFemale: true,
            defaultNameKo: "다연",
            defaultNameEn: "Ruby",
            nameKo: "F4 경쾌하고 빠른 진행 여성",
            nameEn: "F4 Crisp Upbeat Female",
            taglineKo: "Supertonic 기본 프리셋 F4 · 자신감 있고 템포감 있는 진행 톤",
            taglineEn: "Supertonic original F4 · Brisk, confident, punchy female presenter voice",
            recommendedSpeed: 1.08,
            ttlWeights: ["F4": 1.0],
            dpWeights: ["F4": 1.0],
            toneHintEn: "Crisp, energetic presenter"
        ),
        AIDJVoiceStylePreset(
            id: "F5",
            category: .classicOriginals,
            isFemale: true,
            defaultNameKo: "하은",
            defaultNameEn: "Lily",
            nameKo: "F5 부드러운 낭독 · 힐링 여성",
            nameEn: "F5 Soft Gentle Female",
            taglineKo: "Supertonic 기본 프리셋 F5 · 다정하고 포근한 오디오북 스타일",
            taglineEn: "Supertonic original F5 · Soft-spoken, gentle, soothing storytelling female voice",
            recommendedSpeed: 0.98,
            ttlWeights: ["F5": 1.0],
            dpWeights: ["F5": 1.0],
            toneHintEn: "Gentle, soothing storyteller"
        ),
        AIDJVoiceStylePreset(
            id: "M1",
            category: .classicOriginals,
            isFemale: false,
            defaultNameKo: "준서",
            defaultNameEn: "Ethan",
            nameKo: "M1 산뜻한 미성 남성",
            nameEn: "M1 Bright Youthful Male",
            taglineKo: "Supertonic 기본 프리셋 M1 · 밝고 친근한 테너 음역 남성 톤",
            taglineEn: "Supertonic original M1 · Bright, crisp, friendly youthful tenor male voice",
            recommendedSpeed: 1.05,
            ttlWeights: ["M1": 1.0],
            dpWeights: ["M1": 1.0],
            toneHintEn: "Lively, friendly radio host"
        ),
        AIDJVoiceStylePreset(
            id: "M2",
            category: .classicOriginals,
            isFemale: false,
            defaultNameKo: "경민",
            defaultNameEn: "Marcus",
            nameKo: "M2 묵직한 정통 중저음 남성",
            nameEn: "M2 Deep Classic Baritone",
            taglineKo: "Supertonic 기본 프리셋 M2 · 묵직하고 안정적인 저음 바리톤 톤",
            taglineEn: "Supertonic original M2 · Deep, resonant, composed baritone male voice",
            recommendedSpeed: 0.98,
            ttlWeights: ["M2": 1.0],
            dpWeights: ["M2": 1.0],
            toneHintEn: "Deep, composed classic radio host"
        ),
        AIDJVoiceStylePreset(
            id: "M3",
            category: .classicOriginals,
            isFemale: false,
            defaultNameKo: "기훈",
            defaultNameEn: "Nathan",
            nameKo: "M3 또렷한 방송 아나운서 남성",
            nameEn: "M3 Crisp Anchor Male",
            taglineKo: "Supertonic 기본 프리셋 M3 · 명료하고 속도감 있는 신뢰형 남성 톤",
            taglineEn: "Supertonic original M3 · Polished, authoritative, brisk broadcast male voice",
            recommendedSpeed: 1.05,
            ttlWeights: ["M3": 1.0],
            dpWeights: ["M3": 1.0],
            toneHintEn: "Articulate, authoritative host"
        ),
        AIDJVoiceStylePreset(
            id: "M4",
            category: .classicOriginals,
            isFemale: false,
            defaultNameKo: "현민",
            defaultNameEn: "Lucas",
            nameKo: "M4 따뜻하고 부드러운 남성",
            nameEn: "M4 Warm Soft Male",
            taglineKo: "Supertonic 기본 프리셋 M4 · 부드럽고 포근한 미드톤 남성 보이스",
            taglineEn: "Supertonic original M4 · Warm, soft-edged, gentle conversational male voice",
            recommendedSpeed: 1.02,
            ttlWeights: ["M4": 1.0],
            dpWeights: ["M4": 1.0],
            toneHintEn: "Warm, friendly companion host"
        ),
        AIDJVoiceStylePreset(
            id: "M5",
            category: .classicOriginals,
            isFemale: false,
            defaultNameKo: "진호",
            defaultNameEn: "Victor",
            nameKo: "M5 그윽한 심야 저음 남성",
            nameEn: "M5 Deep Soothing Male",
            taglineKo: "Supertonic 기본 프리셋 M5 · 낮고 고요하게 감싸주는 심야 낭독 톤",
            taglineEn: "Supertonic original M5 · Ultra-deep, soft-spoken, calming late-night male voice",
            recommendedSpeed: 0.95,
            ttlWeights: ["M5": 1.0],
            dpWeights: ["M5": 1.0],
            toneHintEn: "Soothing, soft-spoken late-night host"
        ),
    ]

    static let duoPresets: [AIDJVoiceDuoPreset] = [
        AIDJVoiceDuoPreset(
            id: "duo-midnight-fm",
            nameKo: "심야 감성 FM 듀오",
            nameEn: "Midnight FM Duo",
            taglineKo: "서연(새벽 감성 벨벳 알토) + 태성(심야 올드팝 중저음 FM)",
            taglineEn: "Clara (Dawn Ballad Velvet) + Arthur (Midnight FM Baritone)",
            host1PresetID: "dawn-ballad-velvet",
            host2PresetID: "midnight-fm-baritone"
        ),
        AIDJVoiceDuoPreset(
            id: "duo-trendy-pop",
            nameKo: "트렌디 팝 · 다정 듀오",
            nameEn: "Trendy Pop & Warm Duo",
            taglineKo: "세아(상큼한 하이톤 팝스타) + 도윤(다정한 로맨틱 보이스)",
            taglineEn: "Tessa (Bright Pop Star) + Owen (Warm Romantic Voice)",
            host1PresetID: "bright-idol-charm",
            host2PresetID: "warm-sweet-baritone"
        ),
        AIDJVoiceDuoPreset(
            id: "duo-cinema-talk",
            nameKo: "시네마 토크 듀오",
            nameEn: "Cinema Talk Duo",
            taglineKo: "서영(담백한 클래식 시네마) + 준영(편안한 캠퍼스 남사친)",
            taglineEn: "Hannah (Classic Cinema Alto) + Leo (Breezy Friendly Guy)",
            host1PresetID: "classic-cinema-alto",
            host2PresetID: "breezy-campus-friend"
        ),
        AIDJVoiceDuoPreset(
            id: "duo-indie-cafe",
            nameKo: "인디 카페 듀오",
            nameEn: "Indie Cafe Duo",
            taglineKo: "솔아(인디 카페 어쿠스틱) + 하람(감성 인디 보컬 테너)",
            taglineEn: "Nora (Indie Cafe Acoustic) + Noah (Indie Stage Tenor)",
            host1PresetID: "indie-cafe-cozy",
            host2PresetID: "indie-stage-tenor"
        ),
        AIDJVoiceDuoPreset(
            id: "duo-morning-drive",
            nameKo: "모닝 · 드라이브 듀오",
            nameEn: "Morning Drive Duo",
            taglineKo: "다솜(상쾌한 모닝 팝 쇼) + 태호(재치 있는 드라이브 쇼)",
            taglineEn: "Hazel (Morning Pop Sparkle) + Liam (Drive-Time Witty Host)",
            host1PresetID: "morning-pop-sparkle",
            host2PresetID: "drive-time-witty"
        ),
        AIDJVoiceDuoPreset(
            id: "duo-story-booktalk",
            nameKo: "동화 · 북토크 듀오",
            nameEn: "Storybook & Booktalk Duo",
            taglineKo: "소율(동화 · 오디오북 나레이터) + 인호(차분한 북토크 · 에세이)",
            taglineEn: "Lina (Gentle Storybook Narrator) + Julian (Calm Booktalk Essay)",
            host1PresetID: "storybook-gentle",
            host2PresetID: "calm-booktalk-essay"
        ),
    ]

    private static let presetsByLowerID: [String: AIDJVoiceStylePreset] = {
        var map: [String: AIDJVoiceStylePreset] = [:]
        for p in presets {
            map[p.id.lowercased()] = p
        }
        return map
    }()

    static func preset(for rawID: String) -> AIDJVoiceStylePreset {
        let key = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let found = presetsByLowerID[key] {
            return found
        }
        return presetsByLowerID["f1"]!
    }

    static func sanitizedPresetID(_ rawID: String) -> String {
        preset(for: rawID).id
    }

    static func presets(in category: AIDJVoiceStyleCategory) -> [AIDJVoiceStylePreset] {
        presets.filter { $0.category == category }
    }

    /// Returns true if `rawName` is blank or one of the generic slot placeholders (`DJ`, `DJ 1`, `DJ 2`).
    static func isGenericPlaceholderHostName(_ rawName: String) -> Bool {
        let normalized = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty || normalized == "dj" || normalized == "dj 1" || normalized == "dj 2"
    }

    /// Computes the host display name after selecting `preset`:
    /// - When `forcePresetDefault` is `true` (explicit user style pick), always adopts the newly selected
    ///   style's built-in host name so the name stays in sync with the chosen voice (while remaining editable).
    /// - Otherwise adopts the preset's built-in name when not customized and preserves custom names.
    static func resolvedDisplayName(
        currentName: String,
        hasCustomDisplayName: Bool,
        for preset: AIDJVoiceStylePreset,
        korean: Bool,
        forcePresetDefault: Bool = false
    ) -> String {
        if forcePresetDefault {
            return preset.defaultHostName(korean: korean)
        }
        let trimmed = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasCustomDisplayName && !trimmed.isEmpty {
            return currentName
        }
        return preset.defaultHostName(korean: korean)
    }

    /// Concise neutral host-style guidance for LLM curation & postcard commentary prompts.
    /// Skips slots overridden by a user-imported external custom style JSON.
    static func toneGuidance(
        for cast: AIDJVoiceCastConfig,
        engine: AIDJVoiceEngineKind,
        assets: AIDJHostLocalAssets? = nil
    ) -> String? {
        guard engine == .supertonic3 else { return nil }
        let host1Overridden = (assets?.customStyleConsent(for: .primary) == true)
            && (assets?.customStyleFilename(for: .primary) != nil)
        let p1 = preset(for: cast.host1.supertonicPreset)
        if cast.duoMode {
            let host2Overridden = (assets?.customStyleConsent(for: .secondary) == true)
                && (assets?.customStyleFilename(for: .secondary) != nil)
            let p2 = preset(for: cast.host2.supertonicPreset)
            var parts: [String] = []
            if !host1Overridden && !p1.isOriginalBase {
                parts.append("Host 1 style: \(p1.toneHintEn).")
            }
            if !host2Overridden && !p2.isOriginalBase {
                parts.append("Host 2 style: \(p2.toneHintEn).")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
        guard !host1Overridden && !p1.isOriginalBase else { return nil }
        return "Host style: \(p1.toneHintEn)."
    }

    /// Full export manifest of all 30 Supertonic-3 voice style recipes for `dj-voice-worker.py`.
    static func exportManifestPayload() -> [[String: Any]] {
        presets.map { $0.workerRecipePayload() }
    }

    /// Deterministic SHA-256 fingerprint over a full lossless sorted-key export manifest
    /// (all preset IDs, host names, style names, descriptions, categories, genders, speeds,
    /// and exact weights) so materialized preset folders automatically refresh on any change.
    static func catalogFingerprint(for manifest: [[String: Any]]) -> String {
        let data = (try? JSONSerialization.data(
            withJSONObject: manifest,
            options: [.sortedKeys]
        )) ?? Data()
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static let catalogFingerprint: String = catalogFingerprint(for: exportManifestPayload())
}
