// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Strings for the Battery Charge Limit feature (Apple Silicon SMC charge protection).
struct BatteryLimitStrings {
    let pageTitle: String
    let hubDescription: String
    let enable: String
    let enableCaption: String
    let targetLimit: String
    let targetLimitCaption: String
    let hysteresis: String
    let hysteresisCaption: String
    let magsafeLED: String
    let magsafeLEDCaption: String
    let topUpButton: String
    let topUpCancelButton: String
    let topUpActive: String
    let forceDischargeButton: String
    let forceDischargeCancelButton: String
    let forceDischargeActive: String
    let forceDischargeSafetyNote: String
    let helperNotInstalled: String
    let helperRequiresApproval: String
    let helperInstallButton: String
    let helperOpenLoginItems: String
    let statusNormal: String
    let statusLimitingFormat: String
    let statusChargingToLimitFormat: String
    let statusTopUp: String
    let statusDischargingFormat: String
    let statusNoBattery: String
    let conflictWarningFormat: String
    var heatProtectionTitle: String = "Heat protection"
    var heatProtectionCaption: String = "Pauses charging when battery temperature exceeds the limit and resumes after cooling by 2°C."
    var scheduledTopUpTitle: String = "Scheduled daily full charge (100%)"
    var scheduledTopUpCaption: String = "Automatically charges to full (100%) at the chosen time and returns to your limit afterward."
    var helperAdminInstallButton: String = "Install with Admin Password"
    var helperAdminInstallPrompt: String = "MacSuite needs administrator permission once to register the battery charge limit helper."
    var helperUnstableLocationMessage: String = "Move MacSuite.app into /Applications first, then enable the battery helper."
    var helperAdminFallbackFailedMessage: String = "Could not register the battery helper. Please confirm the administrator password prompt and try again."
    var helperUpdateAvailableMessage: String = "A newer MacSuite battery helper is available (includes sleep/wake charge-limit fixes). Update it once to apply."
    var helperUpdateButton: String = "Update Helper"
    var preventSleepWhileChargingTitle: String = "Keep awake until charge limit"
    var preventSleepWhileChargingCaption: String = "Prevents idle sleep while plugged in and charging below your limit so SMC locks charging before sleep (does not block lid-close sleep). For best results, turn off macOS Optimized Battery Charging."
}

extension FeatureStrings {
    static func batteryLimit(_ language: AppLanguage) -> BatteryLimitStrings {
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

extension BatteryLimitStrings {
    static let enUS = BatteryLimitStrings(
        pageTitle: "Battery Charge Limit",
        hubDescription: "Caps MacBook charging at 80% (or a custom threshold) via Apple Silicon SMC to protect long-term battery health.",
        enable: "Limit battery charge",
        enableCaption: "Pauses charging at your chosen percentage and keeps working across reboots.",
        targetLimit: "Charge limit",
        targetLimitCaption: "Recommended limit: 80% (ideal when plugged in daily).",
        hysteresis: "Resume margin",
        hysteresisCaption: "Wait for battery to drop by this amount below the cap before charging again.",
        magsafeLED: "Sync MagSafe LED color",
        magsafeLEDCaption: "Shows green when charge is held at the limit and orange while charging.",
        topUpButton: "Top up to 100%",
        topUpCancelButton: "Cancel top up",
        topUpActive: "Charging to 100%, then returning to your limit.",
        forceDischargeButton: "Discharge to limit",
        forceDischargeCancelButton: "Stop discharging",
        forceDischargeActive: "Running on battery until the limit is reached.",
        forceDischargeSafetyNote: "Automatically restores adapter power before sleep or at 15%.",
        helperNotInstalled: "Install the MacSuite battery helper once so SMC charge limits persist safely across reboots.",
        helperRequiresApproval: "Approve the MacSuite battery helper in System Settings › Login Items.",
        helperInstallButton: "Enable Helper",
        helperOpenLoginItems: "Open Login Items",
        statusNormal: "Normal charging",
        statusLimitingFormat: "Charge held at %d%%",
        statusChargingToLimitFormat: "Charging toward %d%%",
        statusTopUp: "Topping up to 100%",
        statusDischargingFormat: "Discharging to %d%%",
        statusNoBattery: "This Mac has no built-in battery.",
        conflictWarningFormat: "Another battery limiter (%@) is present and may conflict with MacSuite."
    )

    static let ko = BatteryLimitStrings(
        pageTitle: "배터리 충전 제한",
        hubDescription: "Apple Silicon SMC 제어로 MacBook 충전을 80%(또는 원하는 비율)로 제한해 배터리 수명을 보호합니다.",
        enable: "배터리 충전 상한 활성화",
        enableCaption: "설정한 비율에 도달하면 충전을 중단하며 재부팅 후에도 유지됩니다.",
        targetLimit: "최대 충전 비율",
        targetLimitCaption: "상시 전원 연결 환경에서는 80% 설정을 권장합니다.",
        hysteresis: "재충전 여유 구간",
        hysteresisCaption: "상한에서 이 값만큼 내려간 뒤 다시 충전을 시작합니다.",
        magsafeLED: "MagSafe LED 색상 동기화",
        magsafeLEDCaption: "상한 유지 시 초록색, 충전 중에는 주황색으로 표시합니다.",
        topUpButton: "이번만 100% 충전",
        topUpCancelButton: "100% 충전 취소",
        topUpActive: "100%까지 충전한 뒤 자동으로 제한 모드로 돌아갑니다.",
        forceDischargeButton: "목표까지 방전",
        forceDischargeCancelButton: "방전 중지",
        forceDischargeActive: "목표 비율에 도달할 때까지 배터리 전원으로 동작합니다.",
        forceDischargeSafetyNote: "잠자기 진입 전이나 배터리 15% 이하에서는 자동으로 어댑터 전원을 복원합니다.",
        helperNotInstalled: "재부팅 후에도 안전하게 충전 제한을 유지하려면 MacSuite 배터리 헬퍼를 1회 등록하세요.",
        helperRequiresApproval: "시스템 설정 › 로그인 항목에서 MacSuite 배터리 헬퍼를 허용해 주세요.",
        helperInstallButton: "헬퍼 활성화",
        helperOpenLoginItems: "로그인 항목 열기",
        statusNormal: "일반 충전 중",
        statusLimitingFormat: "%d%%에서 충전 제한 중",
        statusChargingToLimitFormat: "%d%%까지 충전 중",
        statusTopUp: "100% 임시 충전 중",
        statusDischargingFormat: "%d%%까지 방전 중",
        statusNoBattery: "이 Mac에는 내장 배터리가 없습니다.",
        conflictWarningFormat: "다른 배터리 제한 앱(%@)이 감지되어 MacSuite와 충돌할 수 있습니다.",
        heatProtectionTitle: "열 보호 (고온 시 충전 일시정지)",
        heatProtectionCaption: "배터리 온도가 설정치를 넘으면 충전을 자동 일시정지하고 2°C 내려가면 재개합니다.",
        scheduledTopUpTitle: "예약 100% 충전 (매일)",
        scheduledTopUpCaption: "지정 시각에 자동으로 100% 완충을 시작하고 완료 후 충전 제한으로 복귀합니다.",
        helperAdminInstallButton: "관리자 암호로 직접 등록",
        helperAdminInstallPrompt: "MacSuite 배터리 충전 제한 헬퍼를 시스템에 등록하려면 관리자 암호가 1회 필요합니다.",
        helperUnstableLocationMessage: "MacSuite.app을 응용 프로그램(/Applications) 폴더로 옮긴 뒤 다시 시도해 주세요.",
        helperAdminFallbackFailedMessage: "배터리 헬퍼 등록에 실패했습니다. 관리자 암호 승인 후 다시 시도해 주세요.",
        helperUpdateAvailableMessage: "잠자기·깨우기 충전 제한 안정화가 포함된 최신 배터리 헬퍼가 있습니다. 한 번 업데이트해 적용해 주세요.",
        helperUpdateButton: "헬퍼 업데이트",
        preventSleepWhileChargingTitle: "상한 도달 전까지 자동 잠자기 방지",
        preventSleepWhileChargingCaption: "전원이 연결되어 목표 비율까지 충전되는 동안 자동 잠자기를 막아 상한 도달 후 SMC 차단을 확실히 걸고 잠자기를 허용합니다(덮개 닫기는 막지 않음). macOS ‘최적화된 배터리 충전’은 끄는 것을 권장합니다."
    )

    static let ptBR = BatteryLimitStrings(
        pageTitle: "Limite de carga da bateria",
        hubDescription: "Limita a carga do MacBook a 80% (ou valor personalizado) via SMC no Apple Silicon para preservar a bateria.",
        enable: "Limitar carga da bateria",
        enableCaption: "Pausa o carregamento na porcentagem escolhida e continua ativo após reiniciar.",
        targetLimit: "Limite de carga",
        targetLimitCaption: "Para uso diário na tomada, recomenda-se 80%.",
        hysteresis: "Margem de retomada",
        hysteresisCaption: "Aguarda a bateria cair esta margem abaixo do limite antes de voltar a carregar.",
        magsafeLED: "Sincronizar cor do LED MagSafe",
        magsafeLEDCaption: "Mostra verde quando a carga está limitada e laranja enquanto carrega.",
        topUpButton: "Completar até 100%",
        topUpCancelButton: "Cancelar carga completa",
        topUpActive: "Carregando até 100% antes de voltar ao limite.",
        forceDischargeButton: "Descarregar até o limite",
        forceDischargeCancelButton: "Parar descarga",
        forceDischargeActive: "Usando bateria até atingir o limite.",
        forceDischargeSafetyNote: "Restaura a energia do adaptador antes do repouso ou em 15%.",
        helperNotInstalled: "Ative o auxiliar de bateria do MacSuite uma vez para manter o limite SMC após reinicializações.",
        helperRequiresApproval: "Aprove o auxiliar de bateria do MacSuite em Ajustes do Sistema › Itens de Início.",
        helperInstallButton: "Ativar auxiliar",
        helperOpenLoginItems: "Abrir Itens de Início",
        statusNormal: "Carregamento normal",
        statusLimitingFormat: "Carga mantida em %d%%",
        statusChargingToLimitFormat: "Carregando até %d%%",
        statusTopUp: "Completando até 100%",
        statusDischargingFormat: "Descarregando até %d%%",
        statusNoBattery: "Este Mac não possui bateria interna.",
        conflictWarningFormat: "Outro limitador de bateria (%@) está presente e pode conflitar com o MacSuite."
    )

    static let tr = BatteryLimitStrings(
        pageTitle: "Pil Şarj Sınırı",
        hubDescription: "Pil sağlığını korumak için Apple Silicon SMC üzerinden MacBook şarjını %80 ile (veya özel bir sınırla) kısıtlar.",
        enable: "Pil şarjını sınırla",
        enableCaption: "Seçilen yüzdede şarjı duraklatır ve yeniden başlatmalarda aktif kalır.",
        targetLimit: "Şarj sınırı",
        targetLimitCaption: "Sürekli prizde kullanım için %80 önerilir.",
        hysteresis: "Yeniden şarj payı",
        hysteresisCaption: "Tekrar şarj etmeden önce pilin sınırın bu kadar altına düşmesini bekler.",
        magsafeLED: "MagSafe LED rengini eşitle",
        magsafeLEDCaption: "Sınırda tutulurken yeşil, şarj olurken turuncu gösterir.",
        topUpButton: "%100’e tamamla",
        topUpCancelButton: "Tamamlamayı iptal et",
        topUpActive: "%100’e kadar şarj ediliyor, ardından sınıra dönülecek.",
        forceDischargeButton: "Sınıra kadar boşalt",
        forceDischargeCancelButton: "Boşaltmayı durdur",
        forceDischargeActive: "Sınıra ulaşılana kadar pilden çalışıyor.",
        forceDischargeSafetyNote: "Uyku öncesinde veya %15 seviyesinde adaptör gücünü otomatik geri verir.",
        helperNotInstalled: "SMC sınırının yeniden başlatmalarda sürmesi için MacSuite pil yardımcısını bir kez etkinleştirin.",
        helperRequiresApproval: "Sistem Ayarları › Oturum Açma Öğeleri’nden MacSuite pil yardımcısını onaylayın.",
        helperInstallButton: "Yardımcıyı Etkinleştir",
        helperOpenLoginItems: "Oturum Açma Öğelerini Aç",
        statusNormal: "Normal şarj",
        statusLimitingFormat: "Şarj %d%% seviyesinde tutuluyor",
        statusChargingToLimitFormat: "%d%% hedefine şarj ediliyor",
        statusTopUp: "%100’e tamamlanıyor",
        statusDischargingFormat: "%d%% hedefine boşaltılıyor",
        statusNoBattery: "Bu Mac’te dahili pil yok.",
        conflictWarningFormat: "Başka bir pil sınırlayıcı (%@) algılandı ve MacSuite ile çakışabilir."
    )

    static let ru = BatteryLimitStrings(
        pageTitle: "Ограничение заряда батареи",
        hubDescription: "Ограничивает зарядку MacBook на уровне 80% (или заданном пороге) через SMC Apple Silicon для продления срока службы аккумулятора.",
        enable: "Ограничить заряд батареи",
        enableCaption: "Останавливает зарядку на выбранном проценте и сохраняет режим после перезагрузки.",
        targetLimit: "Предел заряда",
        targetLimitCaption: "Для постоянной работы от сети рекомендуется 80%.",
        hysteresis: "Запас для возобновления",
        hysteresisCaption: "Ждёт снижения заряда на эту величину ниже порога перед повторной зарядкой.",
        magsafeLED: "Синхронизировать индикатор MagSafe",
        magsafeLEDCaption: "Зелёный при удержании порога и оранжевый во время зарядки.",
        topUpButton: "Зарядить до 100%",
        topUpCancelButton: "Отменить дозарядку",
        topUpActive: "Идёт зарядка до 100%, затем вернётся ограничение.",
        forceDischargeButton: "Разрядить до предела",
        forceDischargeCancelButton: "Остановить разрядку",
        forceDischargeActive: "Работа от батареи до достижения порога.",
        forceDischargeSafetyNote: "Автоматически возвращает питание от адаптера перед сном или при 15%.",
        helperNotInstalled: "Установите помощник батареи MacSuite один раз, чтобы ограничение SMC работало после перезагрузки.",
        helperRequiresApproval: "Разрешите помощник батареи MacSuite в Системных настройках › Объекты входа.",
        helperInstallButton: "Включить помощник",
        helperOpenLoginItems: "Открыть Объекты входа",
        statusNormal: "Обычная зарядка",
        statusLimitingFormat: "Заряд удерживается на %d%%",
        statusChargingToLimitFormat: "Зарядка до %d%%",
        statusTopUp: "Дозарядка до 100%",
        statusDischargingFormat: "Разрядка до %d%%",
        statusNoBattery: "В этом Mac нет встроенного аккумулятора.",
        conflictWarningFormat: "Обнаружен другой ограничитель заряда (%@), возможен конфликт с MacSuite."
    )

    static let es = BatteryLimitStrings(
        pageTitle: "Límite de carga de batería",
        hubDescription: "Limita la carga del MacBook al 80% (o a un valor personalizado) mediante SMC en Apple Silicon para cuidar la salud de la batería.",
        enable: "Limitar carga de la batería",
        enableCaption: "Detiene la carga al alcanzar el porcentaje elegido y se mantiene tras reiniciar.",
        targetLimit: "Límite de carga",
        targetLimitCaption: "Para uso diario conectado a la corriente, se recomienda 80%.",
        hysteresis: "Margen de reanudación",
        hysteresisCaption: "Espera a que la batería baje este porcentaje por debajo del límite antes de volver a cargar.",
        magsafeLED: "Sincronizar color del LED MagSafe",
        magsafeLEDCaption: "Muestra verde cuando el límite está activo y naranja mientras carga.",
        topUpButton: "Cargar al 100%",
        topUpCancelButton: "Cancelar carga completa",
        topUpActive: "Cargando al 100% antes de volver al límite.",
        forceDischargeButton: "Descargar hasta el límite",
        forceDischargeCancelButton: "Detener descarga",
        forceDischargeActive: "Usando batería hasta alcanzar el límite.",
        forceDischargeSafetyNote: "Restaura automáticamente el adaptador antes de dormir o al llegar al 15%.",
        helperNotInstalled: "Activa el asistente de batería de MacSuite una vez para mantener el límite SMC tras reiniciar.",
        helperRequiresApproval: "Aprueba el asistente de batería de MacSuite en Ajustes del Sistema › Ítems de inicio.",
        helperInstallButton: "Activar asistente",
        helperOpenLoginItems: "Abrir Ítems de inicio",
        statusNormal: "Carga normal",
        statusLimitingFormat: "Carga mantenida en %d%%",
        statusChargingToLimitFormat: "Cargando hacia %d%%",
        statusTopUp: "Cargando al 100%",
        statusDischargingFormat: "Descargando hasta %d%%",
        statusNoBattery: "Este Mac no tiene batería integrada.",
        conflictWarningFormat: "Se detectó otro limitador de batería (%@) que puede entrar en conflicto con MacSuite."
    )

    static let sk = BatteryLimitStrings(
        pageTitle: "Limit nabíjania batérie",
        hubDescription: "Obmedzí nabíjanie MacBooku na 80% (alebo vlastný limit) cez Apple Silicon SMC na ochranu životnosti batérie.",
        enable: "Obmedziť nabíjanie batérie",
        enableCaption: "Pozastaví nabíjanie na zvolenom percente a zostane aktívne aj po reštarte.",
        targetLimit: "Limit nabíjania",
        targetLimitCaption: "Pre každodenné používanie na nabíjačke sa odporúča 80%.",
        hysteresis: "Rozsah obnovenia",
        hysteresisCaption: "Počká, kým batéria klesne o túto hodnotu pod limit pred opätovným nabíjaním.",
        magsafeLED: "Synchronizovať farbu LED MagSafe",
        magsafeLEDCaption: "Pri držaní limitu svieti na zeleno a pri nabíjaní na oranžovo.",
        topUpButton: "Dobiť na 100%",
        topUpCancelButton: "Zrušiť dobitie",
        topUpActive: "Nabíja sa na 100%, potom sa vráti k limitu.",
        forceDischargeButton: "Vybiť na limit",
        forceDischargeCancelButton: "Zastaviť vybíjanie",
        forceDischargeActive: "Napájanie z batérie až do dosiahnutia limitu.",
        forceDischargeSafetyNote: "Automaticky obnoví napájanie z adaptéra pred spánkom alebo pri 15%.",
        helperNotInstalled: "Povoľte pomocníka batérie MacSuite raz, aby SMC limit fungoval aj po reštarte.",
        helperRequiresApproval: "Schváľte pomocníka batérie MacSuite v Nastaveniach systému › Položky prihlásenia.",
        helperInstallButton: "Povoliť pomocníka",
        helperOpenLoginItems: "Otvoriť Položky prihlásenia",
        statusNormal: "Bežné nabíjanie",
        statusLimitingFormat: "Nabitie udržiavané na %d%%",
        statusChargingToLimitFormat: "Nabíjanie na %d%%",
        statusTopUp: "Dobíjanie na 100%",
        statusDischargingFormat: "Vybíjanie na %d%%",
        statusNoBattery: "Tento Mac nemá vstavanú batériu.",
        conflictWarningFormat: "Je prítomný iný obmedzovač batérie (%@), čo môže spôsobovať konflikt s MacSuite."
    )

    static let de = BatteryLimitStrings(
        pageTitle: "Akku-Ladelimit",
        hubDescription: "Begrenzt das Laden des MacBook per Apple-Silicon-SMC auf 80% (oder einen eigenen Wert), um den Akku langfristig zu schonen.",
        enable: "Akku-Ladung begrenzen",
        enableCaption: "Pausiert das Laden beim gewählten Prozentsatz und bleibt nach Neustarts aktiv.",
        targetLimit: "Ladelimit",
        targetLimitCaption: "Bei dauerhaftem Netzbetrieb werden 80% empfohlen.",
        hysteresis: "Wiederaufnahme-Abstand",
        hysteresisCaption: "Wartet, bis der Akkustand um diesen Wert unter das Limit fällt, bevor erneut geladen wird.",
        magsafeLED: "MagSafe-LED synchronisieren",
        magsafeLEDCaption: "Zeigt Grün am Limit und Orange beim Laden.",
        topUpButton: "Einmal auf 100% laden",
        topUpCancelButton: "Vollladen abbrechen",
        topUpActive: "Lädt auf 100% und kehrt dann zum Limit zurück.",
        forceDischargeButton: "Bis zum Limit entladen",
        forceDischargeCancelButton: "Entladen stoppen",
        forceDischargeActive: "Akkubetrieb bis das Limit erreicht ist.",
        forceDischargeSafetyNote: "Stellt Netzstrom vor dem Ruhezustand oder bei 15% automatisch wieder her.",
        helperNotInstalled: "Aktivieren Sie den MacSuite-Akkuhelfer einmalig, damit SMC-Limits nach Neustarts erhalten bleiben.",
        helperRequiresApproval: "Bestätigen Sie den MacSuite-Akkuhelfer in Systemeinstellungen › Anmeldeobjekte.",
        helperInstallButton: "Helfer aktivieren",
        helperOpenLoginItems: "Anmeldeobjekte öffnen",
        statusNormal: "Normales Laden",
        statusLimitingFormat: "Ladung bei %d%% gehalten",
        statusChargingToLimitFormat: "Lädt bis %d%%",
        statusTopUp: "Lädt auf 100%",
        statusDischargingFormat: "Entlädt bis %d%%",
        statusNoBattery: "Dieser Mac hat keinen eingebauten Akku.",
        conflictWarningFormat: "Ein anderes Akku-Ladelimit-Tool (%@) ist vorhanden und kann mit MacSuite in Konflikt stehen."
    )

    static let fr = BatteryLimitStrings(
        pageTitle: "Limite de charge de la batterie",
        hubDescription: "Plafonne la charge du MacBook à 80% (ou au seuil choisi) via le SMC Apple Silicon pour préserver la batterie.",
        enable: "Limiter la charge de la batterie",
        enableCaption: "Met la charge en pause au pourcentage choisi et reste actif après redémarrage.",
        targetLimit: "Limite de charge",
        targetLimitCaption: "80% recommandé pour une utilisation branchée au quotidien.",
        hysteresis: "Marge de reprise",
        hysteresisCaption: "Attend que la batterie descende de cette marge sous le seuil avant de recharger.",
        magsafeLED: "Synchroniser le voyant MagSafe",
        magsafeLEDCaption: "Affiche du vert lorsque le plafond est atteint et de l’orange en charge.",
        topUpButton: "Charger à 100%",
        topUpCancelButton: "Annuler la charge à 100%",
        topUpActive: "Charge jusqu’à 100%, puis retour automatique à la limite.",
        forceDischargeButton: "Décharger jusqu’à la limite",
        forceDischargeCancelButton: "Arrêter la décharge",
        forceDischargeActive: "Fonctionnement sur batterie jusqu’à la limite.",
        forceDischargeSafetyNote: "Rétablit automatiquement l’alimentation secteur avant la veille ou à 15%.",
        helperNotInstalled: "Activez l’assistant batterie MacSuite une fois pour conserver la limite SMC après redémarrage.",
        helperRequiresApproval: "Autorisez l’assistant batterie MacSuite dans Réglages Système › Ouverture.",
        helperInstallButton: "Activer l’assistant",
        helperOpenLoginItems: "Ouvrir Ouverture",
        statusNormal: "Charge normale",
        statusLimitingFormat: "Charge maintenue à %d%%",
        statusChargingToLimitFormat: "Charge vers %d%%",
        statusTopUp: "Charge vers 100%",
        statusDischargingFormat: "Décharge vers %d%%",
        statusNoBattery: "Ce Mac ne possède pas de batterie intégrée.",
        conflictWarningFormat: "Un autre limiteur de batterie (%@) est présent et peut entrer en conflit avec MacSuite."
    )

    static let it = BatteryLimitStrings(
        pageTitle: "Limite di carica batteria",
        hubDescription: "Limita la carica del MacBook all’80% (o a una soglia personalizzata) tramite SMC Apple Silicon per proteggere la batteria.",
        enable: "Limita la carica della batteria",
        enableCaption: "Interrompe la ricarica alla percentuale scelta e resta attivo dopo il riavvio.",
        targetLimit: "Limite di carica",
        targetLimitCaption: "Per l’uso quotidiano collegato alla corrente è consigliato 80%.",
        hysteresis: "Margine di ripresa",
        hysteresisCaption: "Attende che la batteria scenda di questo margine prima di riprendere la carica.",
        magsafeLED: "Sincronizza colore LED MagSafe",
        magsafeLEDCaption: "Mostra verde al limite di carica e arancione durante la ricarica.",
        topUpButton: "Carica al 100%",
        topUpCancelButton: "Annulla carica al 100%",
        topUpActive: "Ricarica fino al 100%, poi ritorno al limite.",
        forceDischargeButton: "Scarica fino al limite",
        forceDischargeCancelButton: "Ferma scarica",
        forceDischargeActive: "Uso a batteria fino al raggiungimento del limite.",
        forceDischargeSafetyNote: "Ripristina automaticamente l’alimentatore prima dello stop o al 15%.",
        helperNotInstalled: "Abilita l’helper batteria MacSuite una volta per mantenere il limite SMC dopo i riavvii.",
        helperRequiresApproval: "Approva l’helper batteria MacSuite in Impostazioni di Sistema › Elementi login.",
        helperInstallButton: "Abilita Helper",
        helperOpenLoginItems: "Apri Elementi login",
        statusNormal: "Ricarica normale",
        statusLimitingFormat: "Carica mantenuta al %d%%",
        statusChargingToLimitFormat: "Ricarica verso %d%%",
        statusTopUp: "Ricarica verso 100%",
        statusDischargingFormat: "Scarica verso %d%%",
        statusNoBattery: "Questo Mac non ha una batteria integrata.",
        conflictWarningFormat: "Un altro limitatore di batteria (%@) è presente e potrebbe entrare in conflitto con MacSuite."
    )

    static let ja = BatteryLimitStrings(
        pageTitle: "バッテリー充電制限",
        hubDescription: "Apple Silicon の SMC 制御により MacBook の充電を 80%（または任意の値）で止め、バッテリー寿命を守ります。",
        enable: "バッテリー充電の上限を有効にする",
        enableCaption: "指定した割合で充電を一時停止し、再起動後も維持します。",
        targetLimit: "充電上限",
        targetLimitCaption: "常時電源接続では 80% が推奨されます。",
        hysteresis: "再充電の余裕幅",
        hysteresisCaption: "上限からこの分だけ減ってから再び充電を始めます。",
        magsafeLED: "MagSafe LED の色を同期",
        magsafeLEDCaption: "上限維持時は緑、充電中はオレンジを表示します。",
        topUpButton: "一時的に 100% まで充電",
        topUpCancelButton: "100% 充電をキャンセル",
        topUpActive: "100% まで充電後、自動で制限に戻ります。",
        forceDischargeButton: "上限まで放電",
        forceDischargeCancelButton: "放電を停止",
        forceDischargeActive: "上限に達するまでバッテリー駆動にします。",
        forceDischargeSafetyNote: "スリープ前または残量 15% で自動的に電源アダプタを復帰します。",
        helperNotInstalled: "再起動後も安全に SMC 制限を維持するため、MacSuite バッテリーヘルパーを一度有効にしてください。",
        helperRequiresApproval: "システム設定 › ログイン項目で MacSuite バッテリーヘルパーを許可してください。",
        helperInstallButton: "ヘルパーを有効化",
        helperOpenLoginItems: "ログイン項目を開く",
        statusNormal: "通常充電中",
        statusLimitingFormat: "%d%% で充電を制限中",
        statusChargingToLimitFormat: "%d%% に向けて充電中",
        statusTopUp: "100% まで一時充電中",
        statusDischargingFormat: "%d%% まで放電中",
        statusNoBattery: "この Mac には内蔵バッテリーがありません。",
        conflictWarningFormat: "別のバッテリー制限ツール（%@）が検出され、MacSuite と競合する可能性があります。"
    )

    static let zhHans = BatteryLimitStrings(
        pageTitle: "电池充电限制",
        hubDescription: "通过 Apple Silicon SMC 将 MacBook 充电上限设为 80%（或自定义值），保护电池长期健康。",
        enable: "限制电池充电上限",
        enableCaption: "达到设定电量后暂停充电，并在重启后继续生效。",
        targetLimit: "充电上限",
        targetLimitCaption: "日常插电使用建议设为 80%。",
        hysteresis: "恢复充电缓冲",
        hysteresisCaption: "电量低于上限达到此幅度后再重新开始充电。",
        magsafeLED: "同步 MagSafe 指示灯颜色",
        magsafeLEDCaption: "维持上限时显示绿色，充电时显示橙色。",
        topUpButton: "临时充至 100%",
        topUpCancelButton: "取消充满",
        topUpActive: "正在充至 100%，完成后自动恢复上限。",
        forceDischargeButton: "放电至上限",
        forceDischargeCancelButton: "停止放电",
        forceDischargeActive: "正在使用电池供电直至降至上限。",
        forceDischargeSafetyNote: "睡眠前或电量降至 15% 时会自动恢复电源适配器供电。",
        helperNotInstalled: "启用一次 MacSuite 电池助手即可在重启后安全保持 SMC 充电限制。",
        helperRequiresApproval: "请在系统设置 › 登录项中允许 MacSuite 电池助手。",
        helperInstallButton: "启用助手",
        helperOpenLoginItems: "打开登录项",
        statusNormal: "正常充电",
        statusLimitingFormat: "已维持在 %d%%",
        statusChargingToLimitFormat: "正在充至 %d%%",
        statusTopUp: "正在临时充至 100%",
        statusDischargingFormat: "正在放电至 %d%%",
        statusNoBattery: "这台 Mac 没有内置电池。",
        conflictWarningFormat: "检测到其他电池限制工具（%@），可能与 MacSuite 冲突。"
    )

    static let zhTW = BatteryLimitStrings(
        pageTitle: "電池充電限制",
        hubDescription: "透過 Apple Silicon SMC 將 MacBook 充電上限設為 80%（或自訂值），保護電池長期健康。",
        enable: "限制電池充電上限",
        enableCaption: "達到設定電量後暫停充電，並在重新開機後繼續生效。",
        targetLimit: "充電上限",
        targetLimitCaption: "日常插電使用建議設為 80%。",
        hysteresis: "恢復充電緩衝",
        hysteresisCaption: "電量低於上限達此幅度後再重新開始充電。",
        magsafeLED: "同步 MagSafe 指示燈顏色",
        magsafeLEDCaption: "維持上限時顯示綠色，充電時顯示橘色。",
        topUpButton: "暫時充至 100%",
        topUpCancelButton: "取消充滿",
        topUpActive: "正在充至 100%，完成後自動恢復上限。",
        forceDischargeButton: "放電至上限",
        forceDischargeCancelButton: "停止放電",
        forceDischargeActive: "正在使用電池供電直至降至上限。",
        forceDischargeSafetyNote: "睡眠前或電量降至 15% 時會自動恢復電源轉接器供電。",
        helperNotInstalled: "啟用一次 MacSuite 電池輔助程式即可在重新開機後安全維持 SMC 充電限制。",
        helperRequiresApproval: "請在系統設定 › 登入項目中允許 MacSuite 電池輔助程式。",
        helperInstallButton: "啟用輔助程式",
        helperOpenLoginItems: "打開登入項目",
        statusNormal: "正常充電",
        statusLimitingFormat: "已維持在 %d%%",
        statusChargingToLimitFormat: "正在充至 %d%%",
        statusTopUp: "正在暫時充至 100%",
        statusDischargingFormat: "正在放電至 %d%%",
        statusNoBattery: "這台 Mac 沒有內建電池。",
        conflictWarningFormat: "偵測到其他電池限制工具（%@），可能與 MacSuite 衝突。"
    )

    static let zhHK = BatteryLimitStrings(
        pageTitle: "電池充電限制",
        hubDescription: "透過 Apple Silicon SMC 將 MacBook 充電上限設為 80%（或自訂數值），保護電池長遠健康。",
        enable: "限制電池充電上限",
        enableCaption: "達到設定電量後暫停充電，並喺重新開機後繼續生效。",
        targetLimit: "充電上限",
        targetLimitCaption: "日常插電使用建議設為 80%。",
        hysteresis: "恢復充電緩衝",
        hysteresisCaption: "電量低過上限達呢個幅度後先重新開始充電。",
        magsafeLED: "同步 MagSafe 指示燈顏色",
        magsafeLEDCaption: "維持上限時顯示綠色，充電時顯示橙色。",
        topUpButton: "暫時充到 100%",
        topUpCancelButton: "取消充滿",
        topUpActive: "正喺度充到 100%，完成後自動恢復上限。",
        forceDischargeButton: "放電到上限",
        forceDischargeCancelButton: "停止放電",
        forceDischargeActive: "正喺度用電池供電直至降到上限。",
        forceDischargeSafetyNote: "睡眠前或電量降到 15% 時會自動恢復電源適配器供電。",
        helperNotInstalled: "啟用一次 MacSuite 電池助手就可以喺重新開機後安全維持 SMC 充電限制。",
        helperRequiresApproval: "請喺系統設定 › 登入項目入面允許 MacSuite 電池助手。",
        helperInstallButton: "啟用助手",
        helperOpenLoginItems: "打開登入項目",
        statusNormal: "正常充電",
        statusLimitingFormat: "已維持喺 %d%%",
        statusChargingToLimitFormat: "正喺度充到 %d%%",
        statusTopUp: "正喺度暫時充到 100%",
        statusDischargingFormat: "正喺度放電到 %d%%",
        statusNoBattery: "呢部 Mac 冇內置電池。",
        conflictWarningFormat: "偵測到其他電池限制工具（%@），可能同 MacSuite 衝突。"
    )

    static let uk = BatteryLimitStrings(
        pageTitle: "Обмеження заряду батареї",
        hubDescription: "Обмежує заряджання MacBook на рівні 80% (або заданого порога) через SMC Apple Silicon для збереження ресурсу батареї.",
        enable: "Обмежити заряд батареї",
        enableCaption: "Призупиняє заряджання на вибраному відсотку та зберігається після перезавантаження.",
        targetLimit: "Межа заряду",
        targetLimitCaption: "Для щоденної роботи від мережі рекомендовано 80%.",
        hysteresis: "Запас для відновлення",
        hysteresisCaption: "Чекає зниження заряду на цю величину нижче межі перед повторним заряджанням.",
        magsafeLED: "Синхронізувати колір LED MagSafe",
        magsafeLEDCaption: "Зелений при утриманні межі та помаранчевий під час заряджання.",
        topUpButton: "Дозарядити до 100%",
        topUpCancelButton: "Скасувати дозаряджання",
        topUpActive: "Заряджається до 100%, після чого повернеться обмеження.",
        forceDischargeButton: "Розрядити до межі",
        forceDischargeCancelButton: "Зупинити розряджання",
        forceDischargeActive: "Робота від батареї до досягнення межі.",
        forceDischargeSafetyNote: "Автоматично повертає живлення від адаптера перед сном або при 15%.",
        helperNotInstalled: "Увімкніть помічник батареї MacSuite один раз, щоб обмеження SMC працювало після перезавантаження.",
        helperRequiresApproval: "Дозвольте помічник батареї MacSuite у Системних параметрах › Елементи входу.",
        helperInstallButton: "Увімкнути помічник",
        helperOpenLoginItems: "Відкрити Елементи входу",
        statusNormal: "Звичайне заряджання",
        statusLimitingFormat: "Заряд утримується на %d%%",
        statusChargingToLimitFormat: "Заряджання до %d%%",
        statusTopUp: "Дозаряджання до 100%",
        statusDischargingFormat: "Розряджання до %d%%",
        statusNoBattery: "Цей Mac не має вбудованої батареї.",
        conflictWarningFormat: "Виявлено інший обмежувач заряду (%@), можливий конфлікт із MacSuite."
    )
}
