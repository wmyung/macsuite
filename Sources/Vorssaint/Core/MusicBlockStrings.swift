// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Strings for the enhanced Music app blocker (always-block noTunes mode and media-key mode).
struct MusicBlockStrings {
    let modeLabel: String
    let modeAlwaysBlock: String
    let modeAlwaysBlockCaption: String
    let modeMediaKeysOnly: String
    let modeMediaKeysOnlyCaption: String
    let pauseToggle: String
    let pauseCaption: String
    let statusBlockingAll: String
    let statusPaused: String
}

extension FeatureStrings {
    static func musicBlock(_ language: AppLanguage) -> MusicBlockStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .tr: return .tr
        case .ru: return .ru
        case .es: return .es
        case .sk: return .sk
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        case .uk: return .uk
        }
    }
}

extension MusicBlockStrings {
    static let enUS = MusicBlockStrings(
        modeLabel: "Blocking mode",
        modeAlwaysBlock: "Always block (noTunes)",
        modeAlwaysBlockCaption: "Immediately prevents Apple Music and iTunes from opening automatically, including when Bluetooth earphones connect. Requires no extra permission.",
        modeMediaKeysOnly: "Media keys only",
        modeMediaKeysOnlyCaption: "Blocks launches only right after a keyboard media key press. Requires Accessibility.",
        pauseToggle: "Temporarily allow Apple Music",
        pauseCaption: "Pause blocking when you want to open Apple Music intentionally.",
        statusBlockingAll: "Blocking all Apple Music and iTunes launches",
        statusPaused: "Blocking paused"
    )

    static let ptBR = MusicBlockStrings(
        modeLabel: "Modo de bloqueio",
        modeAlwaysBlock: "Bloquear sempre (noTunes)",
        modeAlwaysBlockCaption: "Impede imediatamente que Apple Music e iTunes abram sozinhos, inclusive ao conectar fones Bluetooth. Não exige permissão extra.",
        modeMediaKeysOnly: "Somente teclas de mídia",
        modeMediaKeysOnlyCaption: "Bloqueia apenas após pressionar uma tecla de mídia do teclado. Requer Acessibilidade.",
        pauseToggle: "Permitir Apple Music temporariamente",
        pauseCaption: "Pausa o bloqueio quando você quiser abrir o Apple Music de propósito.",
        statusBlockingAll: "Bloqueando toda abertura de Apple Music e iTunes",
        statusPaused: "Bloqueio em pausa"
    )

    static let tr = MusicBlockStrings(
        modeLabel: "Engelleme modu",
        modeAlwaysBlock: "Her zaman engelle (noTunes)",
        modeAlwaysBlockCaption: "Bluetooth kulaklık bağlandığında bile Apple Music ve iTunes uygulamasının kendiliğinden açılmasını anında engeller. Ek izin gerekmez.",
        modeMediaKeysOnly: "Yalnızca medya tuşları",
        modeMediaKeysOnlyCaption: "Yalnızca klavye medya tuşuna basıldıktan hemen sonra engeller. Erişilebilirlik gerekir.",
        pauseToggle: "Apple Music’e geçici olarak izin ver",
        pauseCaption: "Apple Music’i bilerek açmak istediğinizde engellemeyi duraklatır.",
        statusBlockingAll: "Tüm Apple Music ve iTunes açılışları engelleniyor",
        statusPaused: "Engelleme duraklatıldı"
    )

    static let ru = MusicBlockStrings(
        modeLabel: "Режим блокировки",
        modeAlwaysBlock: "Блокировать всегда (noTunes)",
        modeAlwaysBlockCaption: "Сразу прерывает автоматический запуск Apple Music и iTunes, включая подключение Bluetooth-наушников. Дополнительные права не требуются.",
        modeMediaKeysOnly: "Только медиа-клавиши",
        modeMediaKeysOnlyCaption: "Блокирует запуск только после нажатия медиа-клавиши на клавиатуре. Требуется Универсальный доступ.",
        pauseToggle: "Временно разрешить Apple Music",
        pauseCaption: "Приостановите блокировку, если хотите открыть Apple Music вручную.",
        statusBlockingAll: "Блокируются все запуски Apple Music и iTunes",
        statusPaused: "Блокировка на паузе"
    )

    static let es = MusicBlockStrings(
        modeLabel: "Modo de bloqueo",
        modeAlwaysBlock: "Bloquear siempre (noTunes)",
        modeAlwaysBlockCaption: "Impide al instante que Apple Music e iTunes se abran solos, incluso al conectar auriculares Bluetooth. No requiere permisos adicionales.",
        modeMediaKeysOnly: "Solo teclas multimedia",
        modeMediaKeysOnlyCaption: "Bloquea el inicio solo justo después de pulsar una tecla multimedia. Requiere Accesibilidad.",
        pauseToggle: "Permitir Apple Music temporalmente",
        pauseCaption: "Pausa el bloqueo cuando quieras abrir Apple Music a propósito.",
        statusBlockingAll: "Bloqueando todos los inicios de Apple Music e iTunes",
        statusPaused: "Bloqueo en pausa"
    )

    static let sk = MusicBlockStrings(
        modeLabel: "Režim blokovania",
        modeAlwaysBlock: "Vždy blokovať (noTunes)",
        modeAlwaysBlockCaption: "Okamžite zabráni automatickému spusteniu Apple Music a iTunes vrátane pripojenia Bluetooth slúchadiel. Nevyžaduje žiadne ďalšie povolenie.",
        modeMediaKeysOnly: "Iba mediálne klávesy",
        modeMediaKeysOnlyCaption: "Blokuje spustenie iba hneď po stlačení mediálneho klávesu. Vyžaduje Prístupnosť.",
        pauseToggle: "Dočasne povoliť Apple Music",
        pauseCaption: "Pozastaví blokovanie, keď chcete Apple Music otvoriť zámerne.",
        statusBlockingAll: "Blokujú sa všetky spustenia Apple Music a iTunes",
        statusPaused: "Blokovanie pozastavené"
    )

    static let de = MusicBlockStrings(
        modeLabel: "Blockiermodus",
        modeAlwaysBlock: "Immer blockieren (noTunes)",
        modeAlwaysBlockCaption: "Verhindert sofort das automatische Öffnen von Apple Music und iTunes, auch beim Verbinden von Bluetooth-Kopfhörern. Keine zusätzliche Berechtigung nötig.",
        modeMediaKeysOnly: "Nur Medientasten",
        modeMediaKeysOnlyCaption: "Blockiert den Start nur direkt nach dem Drücken einer Medientaste. Erfordert Bedienungshilfen.",
        pauseToggle: "Apple Music vorübergehend erlauben",
        pauseCaption: "Pausiert die Blockierung, wenn Sie Apple Music absichtlich öffnen möchten.",
        statusBlockingAll: "Alle Starts von Apple Music und iTunes werden blockiert",
        statusPaused: "Blockierung pausiert"
    )

    static let fr = MusicBlockStrings(
        modeLabel: "Mode de blocage",
        modeAlwaysBlock: "Toujours bloquer (noTunes)",
        modeAlwaysBlockCaption: "Empêche immédiatement Apple Music et iTunes de s’ouvrir automatiquement, y compris lors de la connexion d’écouteurs Bluetooth. Aucune autorisation supplémentaire requise.",
        modeMediaKeysOnly: "Touches multimédias uniquement",
        modeMediaKeysOnlyCaption: "Bloque l’ouverture uniquement après l’appui sur une touche multimédia. Nécessite Accessibilité.",
        pauseToggle: "Autoriser Apple Music temporairement",
        pauseCaption: "Met le blocage en pause lorsque vous souhaitez ouvrir Apple Music volontairement.",
        statusBlockingAll: "Blocage de toutes les ouvertures d’Apple Music et iTunes",
        statusPaused: "Blocage en pause"
    )

    static let it = MusicBlockStrings(
        modeLabel: "Modalità di blocco",
        modeAlwaysBlock: "Blocca sempre (noTunes)",
        modeAlwaysBlockCaption: "Impedisce subito ad Apple Music e iTunes di aprirsi da soli, anche alla connessione di auricolari Bluetooth. Non richiede permessi aggiuntivi.",
        modeMediaKeysOnly: "Solo tasti multimediali",
        modeMediaKeysOnlyCaption: "Blocca l’avvio solo subito dopo la pressione di un tasto multimediale. Richiede Accessibilità.",
        pauseToggle: "Consenti Apple Music temporaneamente",
        pauseCaption: "Metti in pausa il blocco quando vuoi aprire Apple Music intenzionalmente.",
        statusBlockingAll: "Blocco attivo per tutti gli avvii di Apple Music e iTunes",
        statusPaused: "Blocco in pausa"
    )

    static let ja = MusicBlockStrings(
        modeLabel: "ブロックモード",
        modeAlwaysBlock: "常にブロック (noTunes)",
        modeAlwaysBlockCaption: "Bluetoothイヤホン接続時を含め、Apple MusicとiTunesの自動起動を即座に防ぎます。追加の権限は不要です。",
        modeMediaKeysOnly: "メディアキーのみ",
        modeMediaKeysOnlyCaption: "キーボードのメディアキーを押した直後の起動だけをブロックします。アクセシビリティが必要です。",
        pauseToggle: "Apple Musicを一時的に許可",
        pauseCaption: "Apple Musicを手動で開きたいときにブロックを一時停止します。",
        statusBlockingAll: "Apple MusicとiTunesの自動起動をブロック中",
        statusPaused: "ブロックを一時停止中"
    )

    static let ko = MusicBlockStrings(
        modeLabel: "차단 모드",
        modeAlwaysBlock: "항상 차단 (noTunes)",
        modeAlwaysBlockCaption: "블루투스 이어폰 연결이나 재생 버튼 등으로 Apple Music과 iTunes가 자동으로 열리지 않도록 즉시 차단합니다. 별도 권한이 필요 없습니다.",
        modeMediaKeysOnly: "미디어 키만 차단",
        modeMediaKeysOnlyCaption: "키보드 미디어 키를 누른 직후의 실행만 차단합니다. 손쉬운 사용 권한이 필요합니다.",
        pauseToggle: "Apple Music 일시 허용",
        pauseCaption: "Apple Music을 직접 실행해야 할 때 차단을 잠시 멈춥니다.",
        statusBlockingAll: "Apple Music 및 iTunes 자동 실행 차단 중",
        statusPaused: "차단 일시 중지됨"
    )

    static let zhHans = MusicBlockStrings(
        modeLabel: "拦截模式",
        modeAlwaysBlock: "始终拦截 (noTunes)",
        modeAlwaysBlockCaption: "立即阻止 Apple Music 和 iTunes 自动打开，包括连接蓝牙耳机时。无需额外权限。",
        modeMediaKeysOnly: "仅限媒体键",
        modeMediaKeysOnlyCaption: "仅在按下键盘媒体键后立即拦截启动。需要辅助功能权限。",
        pauseToggle: "暂时允许 Apple Music",
        pauseCaption: "当你想手动打开 Apple Music 时暂停拦截。",
        statusBlockingAll: "正在拦截所有 Apple Music 和 iTunes 启动",
        statusPaused: "拦截已暂停"
    )

    static let zhTW = MusicBlockStrings(
        modeLabel: "攔截模式",
        modeAlwaysBlock: "一律攔截 (noTunes)",
        modeAlwaysBlockCaption: "立即防止 Apple Music 與 iTunes 自動開啟，包含連接藍牙耳機時。無需額外權限。",
        modeMediaKeysOnly: "僅限媒體鍵",
        modeMediaKeysOnlyCaption: "僅在按下鍵盤媒體鍵後立即攔截啟動。需要輔助使用權限。",
        pauseToggle: "暫時允許 Apple Music",
        pauseCaption: "當你想手動開啟 Apple Music 時暫停攔截。",
        statusBlockingAll: "正在攔截所有 Apple Music 與 iTunes 啟動",
        statusPaused: "攔截已暫停"
    )

    static let zhHK = MusicBlockStrings(
        modeLabel: "攔截模式",
        modeAlwaysBlock: "一律攔截 (noTunes)",
        modeAlwaysBlockCaption: "即時防止 Apple Music 同 iTunes 自動開啟，包括連接藍牙耳機時。無需額外權限。",
        modeMediaKeysOnly: "僅限媒體鍵",
        modeMediaKeysOnlyCaption: "只會喺按下鍵盤媒體鍵之後即時攔截啟動。需要輔助使用權限。",
        pauseToggle: "暫時允許 Apple Music",
        pauseCaption: "當你想手動開啟 Apple Music 時暫停攔截。",
        statusBlockingAll: "正喺度攔截所有 Apple Music 同 iTunes 啟動",
        statusPaused: "攔截已暫停"
    )

    static let uk = MusicBlockStrings(
        modeLabel: "Режим блокування",
        modeAlwaysBlock: "Блокувати завжди (noTunes)",
        modeAlwaysBlockCaption: "Одразу зупиняє автоматичний запуск Apple Music та iTunes, зокрема під час підключення Bluetooth-навушників. Додаткові дозволи не потрібні.",
        modeMediaKeysOnly: "Лише медіаклавіші",
        modeMediaKeysOnlyCaption: "Блокує запуск лише після натискання медіаклавіші на клавіатурі. Потрібен Доступність.",
        pauseToggle: "Тимчасово дозволити Apple Music",
        pauseCaption: "Призупиніть блокування, коли хочете відкрити Apple Music навмисно.",
        statusBlockingAll: "Блокуються всі запуски Apple Music та iTunes",
        statusPaused: "Блокування призупинено"
    )
}
