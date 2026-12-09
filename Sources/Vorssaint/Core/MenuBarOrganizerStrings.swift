// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

/// Strings for the Menu Bar Organizer feature (Normal inline mode and Enhanced floating popup bar).
struct MenuBarOrganizerStrings {
    let pageTitle: String
    let hubDescription: String
    let enable: String
    let enableCaption: String
    let modeLabel: String
    let modeNormal: String
    let modeNormalCaption: String
    let modeEnhanced: String
    let modeEnhancedCaption: String
    let triggerSymbol: String
    let triggerSymbolCaption: String
    let alwaysHiddenSection: String
    let alwaysHiddenCaption: String
    let autoHideToggle: String
    let autoHideCaption: String
    let autoHideDelay: String
    let openOnHover: String
    let openOnHoverCaption: String
    let launchCollapsed: String
    let launchCollapsedCaption: String
    let toggleNow: String
    let showEnhancedPopup: String
    let noHiddenItems: String
    let enhancedPermissionCaption: String
    let expandInlineAction: String
    let hiddenCountFormat: String
    var notchDisplaySection: String = "Notch spacing & display auto-rules"
    var iconSpacingTitle: String = "Menu bar icon spacing"
    var iconSpacingCaption: String = "Adjusts macOS NSStatusItemSpacing so more icons fit beside the notch."
    var autoCollapseNotchTitle: String = "Auto-collapse on notch-only display"
    var autoCollapseNotchCaption: String = "Automatically collapses the menu bar when only a notched built-in display is connected."
    var autoExpandExternalTitle: String = "Auto-expand on external display"
    var autoExpandExternalCaption: String = "Automatically expands hidden icons whenever an external monitor is connected."
}

extension FeatureStrings {
    static func menuBarOrganizer(_ language: AppLanguage) -> MenuBarOrganizerStrings {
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

extension MenuBarOrganizerStrings {
    static let enUS = MenuBarOrganizerStrings(
        pageTitle: "Menu Bar Organizer",
        hubDescription: "Like Bartender or Ice, hide crowded menu bar icons behind a collapsible divider with ⌘-drag or view them in an Enhanced Mode floating popup bar.",
        enable: "Organize menu bar icons",
        enableCaption: "Command-drag icons to the left of the divider in the menu bar to hide them.",
        modeLabel: "Display mode",
        modeNormal: "Normal mode (inline)",
        modeNormalCaption: "Expands and collapses hidden icons directly inside the menu bar. Requires no extra permission.",
        modeEnhanced: "Enhanced mode (floating bar)",
        modeEnhancedCaption: "Keeps the menu bar clean and reveals hidden icons in a compact floating popup bar below the trigger icon.",
        triggerSymbol: "Trigger icon",
        triggerSymbolCaption: "Choose the symbol shown in the menu bar to reveal hidden icons.",
        alwaysHiddenSection: "Always-hidden section",
        alwaysHiddenCaption: "Adds a second divider for rarely used icons. Option-click the trigger icon to reveal them.",
        autoHideToggle: "Auto-hide after leaving menu bar",
        autoHideCaption: "Automatically hides revealed icons after the pointer moves away from the menu bar.",
        autoHideDelay: "Auto-hide delay",
        openOnHover: "Open popup on hover",
        openOnHoverCaption: "In Enhanced mode, hovering over the trigger icon opens the floating bar automatically.",
        launchCollapsed: "Start collapsed on launch",
        launchCollapsedCaption: "Hides icons automatically whenever MacSuite starts.",
        toggleNow: "Toggle hidden icons",
        showEnhancedPopup: "Show floating bar",
        noHiddenItems: "No hidden menu bar icons detected. Command-drag icons to the left of the divider.",
        enhancedPermissionCaption: "Enhanced mode uses Accessibility to list and click hidden menu bar items. Without it, clicking falls back to Normal mode.",
        expandInlineAction: "Expand in menu bar",
        hiddenCountFormat: "%d hidden"
    )

    static let ko = MenuBarOrganizerStrings(
        pageTitle: "메뉴바 아이콘 정리",
        hubDescription: "바텐더(Bartender)·Ice처럼 복잡한 메뉴바 아이콘을 ⌘+드래그로 구분자 뒤로 숨기거나 인핸스드 모드 플로팅 팝업 바로 깔끔하게 정리해 보여줍니다.",
        enable: "메뉴바 아이콘 정리 활성화",
        enableCaption: "메뉴바에서 Command 키를 누른 채 아이콘을 구분자 왼쪽으로 드래그해 숨깁니다.",
        modeLabel: "표시 모드",
        modeNormal: "노멀 모드 (메뉴바 확장)",
        modeNormalCaption: "메뉴바 안에서 숨겨진 아이콘을 바로 펼치거나 접습니다. 별도 권한이 필요 없습니다.",
        modeEnhanced: "인핸스드 모드 (플로팅 팝업 바)",
        modeEnhancedCaption: "메뉴바에는 아이콘을 숨긴 채 유지하고 트리거 아이콘 아래 작은 팝업 바로 모아 보여줍니다.",
        triggerSymbol: "트리거 아이콘",
        triggerSymbolCaption: "숨긴 아이콘을 여닫는 메뉴바 심벌을 선택합니다.",
        alwaysHiddenSection: "항상 숨김 구역 사용",
        alwaysHiddenCaption: "거의 쓰지 않는 아이콘용 보조 구분자를 추가합니다. Option+클릭으로 확인할 수 있습니다.",
        autoHideToggle: "메뉴바 이탈 시 자동 숨김",
        autoHideCaption: "마우스 커서가 메뉴바를 떠나면 지정한 시간 후 자동으로 아이콘을 다시 숨깁니다.",
        autoHideDelay: "자동 숨김 대기 시간",
        openOnHover: "마우스 호버로 팝업 열기",
        openOnHoverCaption: "인핸스드 모드에서 트리거 아이콘 위에 커서를 올리면 팝업 바가 자동으로 열립니다.",
        launchCollapsed: "실행 시 숨김 상태로 시작",
        launchCollapsedCaption: "MacSuite가 시작될 때 아이콘을 자동으로 숨깁니다.",
        toggleNow: "숨긴 아이콘 토글",
        showEnhancedPopup: "플로팅 팝업 바 열기",
        noHiddenItems: "숨겨진 메뉴바 아이콘이 없습니다. Command 키를 누른 채 아이콘을 구분자 왼쪽으로 옮겨 보세요.",
        enhancedPermissionCaption: "인핸스드 모드에서 숨긴 메뉴바 아이콘을 목록화하고 클릭하려면 손쉬운 사용 권한이 필요합니다. 미허용 시 노멀 모드로 동작합니다.",
        expandInlineAction: "메뉴바에 펼치기",
        hiddenCountFormat: "숨김 %d개",
        notchDisplaySection: "노치 대응 · 아이콘 간격 & 디스플레이 규칙",
        iconSpacingTitle: "메뉴바 아이콘 간격",
        iconSpacingCaption: "노치 환경에서 더 많은 아이콘이 보이도록 macOS 메뉴바 간격을 조절합니다.",
        autoCollapseNotchTitle: "노치 내장 화면 단독 사용 시 자동 접기",
        autoCollapseNotchCaption: "외장 모니터를 분리해 노치 화면만 남으면 메뉴바를 자동으로 접습니다.",
        autoExpandExternalTitle: "외장 모니터 연결 시 자동 펼치기",
        autoExpandExternalCaption: "넓은 외장 모니터가 연결되면 숨긴 아이콘을 자동으로 펼칩니다."
    )

    static let ptBR = MenuBarOrganizerStrings(
        pageTitle: "Organizador da barra de menus",
        hubDescription: "Oculta ícones da barra de menus atrás de um divisor recolhível ou de uma barra flutuante no Modo Aprimorado.",
        enable: "Organizar ícones da barra de menus",
        enableCaption: "Arraste ícones com Command para a esquerda do divisor para ocultá-los.",
        modeLabel: "Modo de exibição",
        modeNormal: "Modo normal (na barra)",
        modeNormalCaption: "Expande e recolhe os ícones ocultos direto na barra de menus. Não exige permissão extra.",
        modeEnhanced: "Modo aprimorado (barra flutuante)",
        modeEnhancedCaption: "Mantém a barra de menus limpa e mostra os ícones ocultos em um painel flutuante compacto.",
        triggerSymbol: "Ícone de acionamento",
        triggerSymbolCaption: "Escolha o símbolo exibido na barra de menus para revelar os ícones ocultos.",
        alwaysHiddenSection: "Seção sempre oculta",
        alwaysHiddenCaption: "Adiciona um segundo divisor para ícones pouco usados. Clique com Option para revelá-los.",
        autoHideToggle: "Ocultar automaticamente ao sair da barra",
        autoHideCaption: "Oculta os ícones revelados depois que o cursor sai da barra de menus.",
        autoHideDelay: "Atraso para ocultar",
        openOnHover: "Abrir painel ao passar o mouse",
        openOnHoverCaption: "No Modo Aprimorado, passar o cursor sobre o ícone abre a barra flutuante.",
        launchCollapsed: "Iniciar recolhido",
        launchCollapsedCaption: "Oculta os ícones automaticamente ao iniciar o MacSuite.",
        toggleNow: "Alternar ícones ocultos",
        showEnhancedPopup: "Mostrar barra flutuante",
        noHiddenItems: "Nenhum ícone oculto encontrado. Arraste ícones com Command para a esquerda do divisor.",
        enhancedPermissionCaption: "O Modo Aprimorado usa Acessibilidade para listar e clicar nos ícones ocultos. Sem ela, usa o Modo Normal.",
        expandInlineAction: "Expandir na barra",
        hiddenCountFormat: "%d ocultos"
    )

    static let tr = MenuBarOrganizerStrings(
        pageTitle: "Menü Çubuğu Düzenleyici",
        hubDescription: "Kalabalık menü çubuğu simgelerini daraltılabilir ayırıcı veya Gelişmiş Mod açılır çubuğu arkasına gizler.",
        enable: "Menü çubuğu simgelerini düzenle",
        enableCaption: "Simgeleri gizlemek için Command tuşuna basılı tutarak ayırıcının soluna sürükleyin.",
        modeLabel: "Görünüm modu",
        modeNormal: "Normal mod (satır içi)",
        modeNormalCaption: "Gizli simgeleri doğrudan menü çubuğunda açar ve kapatır. Ek izin gerekmez.",
        modeEnhanced: "Gelişmiş mod (yüzen çubuk)",
        modeEnhancedCaption: "Menü çubuğunu temiz tutar ve gizli simgeleri tetikleyici altında kompakt açılır çubukta gösterir.",
        triggerSymbol: "Tetikleyici simgesi",
        triggerSymbolCaption: "Gizli simgeleri açmak için menü çubuğunda gösterilecek sembolü seçin.",
        alwaysHiddenSection: "Her zaman gizli bölüm",
        alwaysHiddenCaption: "Nadiren kullanılan simgeler için ikinci bir ayırıcı ekler. Option ile tıklayarak gösterin.",
        autoHideToggle: "Menü çubuğundan ayrılınca otomatik gizle",
        autoHideCaption: "İmleç menü çubuğundan ayrıldıktan sonra simgeleri otomatik gizler.",
        autoHideDelay: "Otomatik gizleme gecikmesi",
        openOnHover: "Üzerine gelince açılır çubuğu aç",
        openOnHoverCaption: "Gelişmiş modda imleci simge üzerine getirince açılır çubuk otomatik açılır.",
        launchCollapsed: "Başlangıçta gizli başlat",
        launchCollapsedCaption: "MacSuite açıldığında simgeleri otomatik olarak gizler.",
        toggleNow: "Gizli simgeleri aç/kapat",
        showEnhancedPopup: "Yüzen çubuğu göster",
        noHiddenItems: "Gizli menü çubuğu simgesi bulunamadı. Simgeleri Command ile ayırıcının soluna sürükleyin.",
        enhancedPermissionCaption: "Gelişmiş mod gizli öğeleri listelemek ve tıklamak için Erişilebilirlik kullanır. İzin yoksa Normal moda geçer.",
        expandInlineAction: "Menü çubuğunda genişlet",
        hiddenCountFormat: "%d gizli"
    )

    static let ru = MenuBarOrganizerStrings(
        pageTitle: "Организатор строки меню",
        hubDescription: "Скрывает лишние значки строки меню за разделителем или во всплывающей панели расширенного режима.",
        enable: "Упорядочивать значки строки меню",
        enableCaption: "Перетаскивайте значки с клавишей Command влево от разделителя, чтобы скрыть их.",
        modeLabel: "Режим отображения",
        modeNormal: "Обычный режим (в строке)",
        modeNormalCaption: "Раскрывает и скрывает значки прямо в строке меню. Дополнительные права не требуются.",
        modeEnhanced: "Расширенный режим (всплывающая панель)",
        modeEnhancedCaption: "Оставляет строку меню чистой и показывает скрытые значки в компактной всплывающей панели.",
        triggerSymbol: "Значок переключения",
        triggerSymbolCaption: "Выберите символ в строке меню для показа скрытых значков.",
        alwaysHiddenSection: "Всегда скрытый раздел",
        alwaysHiddenCaption: "Добавляет второй разделитель для редких значков. Нажмите с Option, чтобы открыть.",
        autoHideToggle: "Автоскрытие после ухода курсора",
        autoHideCaption: "Автоматически скрывает значки после того, как курсор покидает строку меню.",
        autoHideDelay: "Задержка автоскрытия",
        openOnHover: "Открывать панель при наведении",
        openOnHoverCaption: "В расширенном режиме наведение на значок автоматически открывает всплывающую панель.",
        launchCollapsed: "Скрывать при запуске",
        launchCollapsedCaption: "Автоматически сворачивает значки при старте MacSuite.",
        toggleNow: "Переключить скрытые значки",
        showEnhancedPopup: "Показать всплывающую панель",
        noHiddenItems: "Скрытые значки не найдены. Перетащите их с Command влево от разделителя.",
        enhancedPermissionCaption: "Расширенный режим использует Универсальный доступ для списка и нажатия скрытых значков. Без него используется обычный режим.",
        expandInlineAction: "Раскрыть в строке меню",
        hiddenCountFormat: "Скрыто: %d"
    )

    static let es = MenuBarOrganizerStrings(
        pageTitle: "Organizador de barra de menús",
        hubDescription: "Oculta iconos de la barra de menús tras un separador plegable o en una barra flotante del Modo Mejorado.",
        enable: "Organizar iconos de la barra de menús",
        enableCaption: "Arrastra iconos con Command a la izquierda del separador para ocultarlos.",
        modeLabel: "Modo de visualización",
        modeNormal: "Modo normal (en línea)",
        modeNormalCaption: "Expande y contrae los iconos ocultos directamente en la barra de menús. Sin permisos extra.",
        modeEnhanced: "Modo mejorado (barra flotante)",
        modeEnhancedCaption: "Mantiene limpia la barra de menús y muestra los iconos ocultos en una barra flotante compacta.",
        triggerSymbol: "Icono activador",
        triggerSymbolCaption: "Elige el símbolo mostrado en la barra de menús para revelar iconos ocultos.",
        alwaysHiddenSection: "Sección siempre oculta",
        alwaysHiddenCaption: "Añade un segundo separador para iconos poco usados. Haz Option+clic para mostrarlos.",
        autoHideToggle: "Ocultar automáticamente al salir",
        autoHideCaption: "Oculta los iconos revelados cuando el cursor sale de la barra de menús.",
        autoHideDelay: "Retardo de autoocultado",
        openOnHover: "Abrir barra flotante al pasar el cursor",
        openOnHoverCaption: "En Modo Mejorado, pasar el cursor sobre el icono abre la barra flotante.",
        launchCollapsed: "Iniciar contraído",
        launchCollapsedCaption: "Oculta los iconos automáticamente cuando arranca MacSuite.",
        toggleNow: "Alternar iconos ocultos",
        showEnhancedPopup: "Mostrar barra flotante",
        noHiddenItems: "No se detectaron iconos ocultos. Arrastra iconos con Command a la izquierda del separador.",
        enhancedPermissionCaption: "El Modo Mejorado usa Accesibilidad para listar y pulsar iconos ocultos. Sin permiso, usa el Modo Normal.",
        expandInlineAction: "Expandir en la barra",
        hiddenCountFormat: "%d ocultos"
    )

    static let sk = MenuBarOrganizerStrings(
        pageTitle: "Organizér lišty ponúk",
        hubDescription: "Skryje preplnené ikony lišty ponúk za oddeľovač alebo do plávajúceho panela v rozšírenom režime.",
        enable: "Organizovať ikony lišty ponúk",
        enableCaption: "Potiahnite ikony s klávesom Command vľavo od oddeľovača, aby sa skryli.",
        modeLabel: "Režim zobrazenia",
        modeNormal: "Normálny režim (v lište)",
        modeNormalCaption: "Rozbalí a zbalí skryté ikony priamo v lište ponúk. Nevyžaduje žiadne ďalšie povolenie.",
        modeEnhanced: "Rozšírený režim (plávajúci panel)",
        modeEnhancedCaption: "Udržuje lištu ponúk čistú a zobrazuje skryté ikony v kompaktnom plávajúcom paneli.",
        triggerSymbol: "Ikona spúšťača",
        triggerSymbolCaption: "Vyberte symbol v lište ponúk na zobrazenie skrytých ikon.",
        alwaysHiddenSection: "Vždy skrytá sekcia",
        alwaysHiddenCaption: "Pridá druhý oddeľovač pre zriedkavo používané ikony. Zobrazíte ich Option+kliknutím.",
        autoHideToggle: "Automaticky skryť po opustení lišty",
        autoHideCaption: "Automaticky skryje ikony po odchode kurzora z lišty ponúk.",
        autoHideDelay: "Oneskorenie automatického skrytia",
        openOnHover: "Otvoriť panel pri prejdení kurzorom",
        openOnHoverCaption: "V rozšírenom režime prejdenie na ikonu automaticky otvorí plávajúci panel.",
        launchCollapsed: "Spustiť zbalené",
        launchCollapsedCaption: "Automaticky skryje ikony pri spustení MacSuite.",
        toggleNow: "Prepnúť skryté ikony",
        showEnhancedPopup: "Zobraziť plávajúci panel",
        noHiddenItems: "Nenašli sa žiadne skryté ikony. Potiahnite ikony s Command vľavo od oddeľovača.",
        enhancedPermissionCaption: "Rozšírený režim používa Prístupnosť na zoznam a klikanie skrytých položiek. Bez nej prejde do normálneho režimu.",
        expandInlineAction: "Rozbaliť v lište",
        hiddenCountFormat: "%d skrytých"
    )

    static let de = MenuBarOrganizerStrings(
        pageTitle: "Menüleisten-Organisator",
        hubDescription: "Verbirgt volle Menüleisten-Symbole hinter einem Trenner oder in einer schwebenden Leiste im Erweiterten Modus.",
        enable: "Menüleisten-Symbole organisieren",
        enableCaption: "Ziehen Sie Symbole mit gedrückter Command-Taste links neben den Trenner, um sie auszublenden.",
        modeLabel: "Anzeigemodus",
        modeNormal: "Normaler Modus (in der Leiste)",
        modeNormalCaption: "Blendet versteckte Symbole direkt in der Menüleiste ein und aus. Keine zusätzliche Berechtigung nötig.",
        modeEnhanced: "Erweiterter Modus (schwebende Leiste)",
        modeEnhancedCaption: "Hält die Menüleiste sauber und zeigt versteckte Symbole in einer kompakten schwebenden Leiste.",
        triggerSymbol: "Auslösesymbol",
        triggerSymbolCaption: "Wählen Sie das Symbol in der Menüleiste zum Anzeigen versteckter Symbole.",
        alwaysHiddenSection: "Immer ausgeblendeter Bereich",
        alwaysHiddenCaption: "Fügt einen zweiten Trenner für selten genutzte Symbole hinzu. Mit Option-Klick sichtbar.",
        autoHideToggle: "Beim Verlassen automatisch ausblenden",
        autoHideCaption: "Blendet angezeigte Symbole automatisch aus, wenn der Zeiger die Menüleiste verlässt.",
        autoHideDelay: "Verzögerung beim Ausblenden",
        openOnHover: "Schwebende Leiste bei Hover öffnen",
        openOnHoverCaption: "Im Erweiterten Modus öffnet das Zeigen auf das Symbol die Leiste automatisch.",
        launchCollapsed: "Beim Start ausgeblendet starten",
        launchCollapsedCaption: "Verbirgt Symbole automatisch beim Start von MacSuite.",
        toggleNow: "Versteckte Symbole umschalten",
        showEnhancedPopup: "Schwebende Leiste anzeigen",
        noHiddenItems: "Keine versteckten Symbole gefunden. Ziehen Sie Symbole mit Command links neben den Trenner.",
        enhancedPermissionCaption: "Der Erweiterte Modus nutzt Bedienungshilfen zum Auflisten und Klicken versteckter Einträge. Ohne sie gilt der Normale Modus.",
        expandInlineAction: "In Menüleiste erweitern",
        hiddenCountFormat: "%d versteckt"
    )

    static let fr = MenuBarOrganizerStrings(
        pageTitle: "Organisateur de barre des menus",
        hubDescription: "Masque les icônes de la barre des menus derrière un séparateur ou dans une barre flottante en Mode Amélioré.",
        enable: "Organiser les icônes de la barre des menus",
        enableCaption: "Faites glisser les icônes avec Command à gauche du séparateur pour les masquer.",
        modeLabel: "Mode d’affichage",
        modeNormal: "Mode normal (intégré)",
        modeNormalCaption: "Déplie et replie les icônes masquées directement dans la barre des menus. Aucune autorisation requise.",
        modeEnhanced: "Mode amélioré (barre flottante)",
        modeEnhancedCaption: "Garde la barre des menus épurée et affiche les icônes masquées dans une barre flottante compacte.",
        triggerSymbol: "Icône déclencheur",
        triggerSymbolCaption: "Choisissez le symbole affiché dans la barre des menus pour révéler les icônes masquées.",
        alwaysHiddenSection: "Section toujours masquée",
        alwaysHiddenCaption: "Ajoute un second séparateur pour les icônes rares. Option+clic pour les révéler.",
        autoHideToggle: "Masquer automatiquement en quittant la barre",
        autoHideCaption: "Masque automatiquement les icônes une fois le pointeur sorti de la barre des menus.",
        autoHideDelay: "Délai de masquage",
        openOnHover: "Ouvrir le panneau au survol",
        openOnHoverCaption: "En Mode Amélioré, survoler le déclencheur ouvre la barre flottante.",
        launchCollapsed: "Démarrer replié",
        launchCollapsedCaption: "Masque les icônes automatiquement au lancement de MacSuite.",
        toggleNow: "Afficher ou masquer les icônes",
        showEnhancedPopup: "Afficher la barre flottante",
        noHiddenItems: "Aucune icône masquée détectée. Glissez des icônes avec Command à gauche du séparateur.",
        enhancedPermissionCaption: "Le Mode Amélioré utilise Accessibilité pour lister et cliquer les icônes masquées. Sans elle, le Mode Normal s’applique.",
        expandInlineAction: "Déplier dans la barre",
        hiddenCountFormat: "%d masquées"
    )

    static let it = MenuBarOrganizerStrings(
        pageTitle: "Organizzatore barra dei menu",
        hubDescription: "Nasconde le icone della barra dei menu dietro un divisore richiudibile o in una barra flottante in Modalità Avanzata.",
        enable: "Organizza icone della barra dei menu",
        enableCaption: "Trascina le icone con Command a sinistra del divisore per nasconderle.",
        modeLabel: "Modalità di visualizzazione",
        modeNormal: "Modalità normale (nella barra)",
        modeNormalCaption: "Espande e richiude le icone nascoste direttamente nella barra dei menu. Non richiede permessi extra.",
        modeEnhanced: "Modalità avanzata (barra flottante)",
        modeEnhancedCaption: "Mantiene pulita la barra dei menu e mostra le icone nascoste in una barra flottante compatta.",
        triggerSymbol: "Icona di attivazione",
        triggerSymbolCaption: "Scegli il simbolo nella barra dei menu per mostrare le icone nascoste.",
        alwaysHiddenSection: "Sezione sempre nascosta",
        alwaysHiddenCaption: "Aggiunge un secondo divisore per icone usate di rado. Usa Option+clic per mostrarle.",
        autoHideToggle: "Nascondi automaticamente all’uscita",
        autoHideCaption: "Nasconde automaticamente le icone quando il puntatore lascia la barra dei menu.",
        autoHideDelay: "Ritardo nascondimento",
        openOnHover: "Apri barra flottante al passaggio",
        openOnHoverCaption: "In Modalità Avanzata, il passaggio del mouse apre automaticamente la barra flottante.",
        launchCollapsed: "Avvia richiuso",
        launchCollapsedCaption: "Nasconde automaticamente le icone all’avvio di MacSuite.",
        toggleNow: "Mostra/nascondi icone",
        showEnhancedPopup: "Mostra barra flottante",
        noHiddenItems: "Nessuna icona nascosta trovata. Trascina le icone con Command a sinistra del divisore.",
        enhancedPermissionCaption: "La Modalità Avanzata usa Accessibilità per elencare e cliccare le icone nascoste. Senza permesso usa la Modalità Normale.",
        expandInlineAction: "Espandi nella barra",
        hiddenCountFormat: "%d nascoste"
    )

    static let ja = MenuBarOrganizerStrings(
        pageTitle: "メニューバー整理",
        hubDescription: "増えたメニューバーアイコンを仕切りの後ろに隠したり、エンハンスドモードのフローティングバーで表示したりできます。",
        enable: "メニューバーアイコンを整理する",
        enableCaption: "Command キーを押しながらアイコンを仕切りの左へドラッグして隠します。",
        modeLabel: "表示モード",
        modeNormal: "ノーマルモード（メニューバー展開）",
        modeNormalCaption: "隠したアイコンをメニューバー内でそのまま展開・収納します。追加権限は不要です。",
        modeEnhanced: "エンハンスドモード（ポップアップバー）",
        modeEnhancedCaption: "メニューバーをすっきり保ち、隠したアイコンをトリガー下のフローティングバーにまとめて表示します。",
        triggerSymbol: "トリガーアイコン",
        triggerSymbolCaption: "隠したアイコンを開閉するメニューバーシンボルを選びます。",
        alwaysHiddenSection: "常に隠すセクション",
        alwaysHiddenCaption: "あまり使わないアイコン用の補助仕切りを追加します。Option+クリックで表示します。",
        autoHideToggle: "メニューバーを離れたら自動で隠す",
        autoHideCaption: "ポインタがメニューバーから離れたあと自動で収納します。",
        autoHideDelay: "自動収納までの時間",
        openOnHover: "ホバーでポップアップを開く",
        openOnHoverCaption: "エンハンスドモードでトリガーにカーソルを合わせると自動でポップアップバーを開きます。",
        launchCollapsed: "起動時は隠した状態にする",
        launchCollapsedCaption: "MacSuite の起動時にアイコンを自動で収納します。",
        toggleNow: "隠したアイコンを切り替え",
        showEnhancedPopup: "ポップアップバーを表示",
        noHiddenItems: "隠したアイコンが見つかりません。Command を押しながら仕切りの左へ移動してください。",
        enhancedPermissionCaption: "エンハンスドモードで隠した項目を一覧表示・クリックするにはアクセシビリティが必要です。未許可時はノーマルモードで動作します。",
        expandInlineAction: "メニューバーに展開",
        hiddenCountFormat: "%d 件非表示"
    )

    static let zhHans = MenuBarOrganizerStrings(
        pageTitle: "菜单栏图标整理",
        hubDescription: "将拥挤的菜单栏图标隐藏到分隔符后，或通过增强模式的悬浮弹出栏统一查看与点击。",
        enable: "整理菜单栏图标",
        enableCaption: "按住 Command 键将图标拖到分隔符左侧即可隐藏。",
        modeLabel: "显示模式",
        modeNormal: "普通模式（菜单栏内展开）",
        modeNormalCaption: "直接在菜单栏内展开或收起隐藏图标，无需额外权限。",
        modeEnhanced: "增强模式（悬浮弹出栏）",
        modeEnhancedCaption: "保持菜单栏简洁，点击触发图标后在其下方以紧凑悬浮栏显示隐藏图标。",
        triggerSymbol: "触发图标",
        triggerSymbolCaption: "选择用于展开或收起隐藏图标的菜单栏符号。",
        alwaysHiddenSection: "始终隐藏区域",
        alwaysHiddenCaption: "增加第二个分隔符用于极少使用的图标，按住 Option 点击触发图标可显示。",
        autoHideToggle: "离开菜单栏后自动隐藏",
        autoHideCaption: "指针移出菜单栏并在等待设定时间后自动收起图标。",
        autoHideDelay: "自动隐藏延迟",
        openOnHover: "悬停时打开悬浮栏",
        openOnHoverCaption: "在增强模式下，将光标悬停在触发图标上即可自动打开悬浮栏。",
        launchCollapsed: "启动时自动收起",
        launchCollapsedCaption: "MacSuite 启动时默认隐藏菜单栏图标。",
        toggleNow: "切换隐藏图标",
        showEnhancedPopup: "打开悬浮弹出栏",
        noHiddenItems: "未检测到隐藏的菜单栏图标。请按住 Command 键将图标拖到分隔符左侧。",
        enhancedPermissionCaption: "增强模式需要辅助功能权限以读取和点击隐藏图标。未授权时将自动回退到普通模式。",
        expandInlineAction: "在菜单栏中展开",
        hiddenCountFormat: "已隐藏 %d 个"
    )

    static let zhTW = MenuBarOrganizerStrings(
        pageTitle: "選單列圖示整理",
        hubDescription: "將擁擠的選單列圖示隱藏在分隔線後方，或透過增強模式的懸浮彈出列統一查看與點擊。",
        enable: "整理選單列圖示",
        enableCaption: "按住 Command 鍵將圖示拖到分隔線左側即可隱藏。",
        modeLabel: "顯示模式",
        modeNormal: "一般模式（選單列內展開）",
        modeNormalCaption: "直接在選單列內展開或收合隱藏圖示，無需額外權限。",
        modeEnhanced: "增強模式（懸浮彈出列）",
        modeEnhancedCaption: "保持選單列簡潔，點擊觸發圖示後於下方以精巧懸浮列顯示隱藏圖示。",
        triggerSymbol: "觸發圖示",
        triggerSymbolCaption: "選擇用於顯示或隱藏圖示的選單列符號。",
        alwaysHiddenSection: "永遠隱藏區域",
        alwaysHiddenCaption: "加入第二個分隔線存放極少使用的圖示，按住 Option 點擊即可顯示。",
        autoHideToggle: "離開選單列後自動隱藏",
        autoHideCaption: "游標移出選單列並經過設定時間後自動收合圖示。",
        autoHideDelay: "自動隱藏延遲",
        openOnHover: "懸停時開啟懸浮列",
        openOnHoverCaption: "在增強模式下，將游標停留在觸發圖示上即可自動開啟懸浮列。",
        launchCollapsed: "啟動時自動收合",
        launchCollapsedCaption: "MacSuite 啟動時預設隱藏選單列圖示。",
        toggleNow: "切換隱藏圖示",
        showEnhancedPopup: "開啟懸浮彈出列",
        noHiddenItems: "未偵測到隱藏的選單列圖示。請按住 Command 鍵將圖示拖到分隔線左側。",
        enhancedPermissionCaption: "增強模式需要輔助使用權限以列出與點擊隱藏圖示。未授權時會自動改用一般模式。",
        expandInlineAction: "在選單列中展開",
        hiddenCountFormat: "已隱藏 %d 個"
    )

    static let zhHK = MenuBarOrganizerStrings(
        pageTitle: "選單列圖示整理",
        hubDescription: "將擠逼嘅選單列圖示收埋喺分隔線後面，或者透過增強模式嘅懸浮彈出列統一檢視同點擊。",
        enable: "整理選單列圖示",
        enableCaption: "撳住 Command 鍵將圖示拖去分隔線左邊就可以隱藏。",
        modeLabel: "顯示模式",
        modeNormal: "一般模式（選單列內展開）",
        modeNormalCaption: "直接喺選單列內展開或者收埋隱藏圖示，唔需要額外權限。",
        modeEnhanced: "增強模式（懸浮彈出列）",
        modeEnhancedCaption: "保持選單列簡潔，點擊觸發圖示後喺下方用輕巧懸浮列顯示隱藏圖示。",
        triggerSymbol: "觸發圖示",
        triggerSymbolCaption: "揀選用嚟顯示或收埋圖示嘅選單列符號。",
        alwaysHiddenSection: "永遠隱藏區域",
        alwaysHiddenCaption: "加入第二個分隔線放極少用嘅圖示，撳住 Option 點擊就可以顯示。",
        autoHideToggle: "離開選單列後自動隱藏",
        autoHideCaption: "游標移出選單列並過咗設定時間後自動收埋圖示。",
        autoHideDelay: "自動隱藏延遲",
        openOnHover: "懸停時打開懸浮列",
        openOnHoverCaption: "喺增強模式下，將游標停喺觸發圖示上就會自動打開懸浮列。",
        launchCollapsed: "啟動時自動收埋",
        launchCollapsedCaption: "MacSuite 啟動時預設隱藏選單列圖示。",
        toggleNow: "切換隱藏圖示",
        showEnhancedPopup: "打開懸浮彈出列",
        noHiddenItems: "未偵測到隱藏嘅選單列圖示。請撳住 Command 鍵將圖示拖去分隔線左邊。",
        enhancedPermissionCaption: "增強模式需要輔助使用權限去列出同點擊隱藏圖示。未授權時會自動轉用一般模式。",
        expandInlineAction: "喺選單列展開",
        hiddenCountFormat: "已隱藏 %d 個"
    )

    static let uk = MenuBarOrganizerStrings(
        pageTitle: "Організатор рядка меню",
        hubDescription: "Ховає зайві значки рядка меню за роздільником або у спливній панелі розширеного режиму.",
        enable: "Упорядковувати значки рядка меню",
        enableCaption: "Перетягніть значки з клавішею Command ліворуч від роздільника, щоб приховати їх.",
        modeLabel: "Режим відображення",
        modeNormal: "Звичайний режим (у рядку)",
        modeNormalCaption: "Розгортає та згортає приховані значки прямо в рядку меню. Додаткові дозволи не потрібні.",
        modeEnhanced: "Розширений режим (спливна панель)",
        modeEnhancedCaption: "Залишає рядок меню чистим і показує приховані значки у компактній спливній панелі.",
        triggerSymbol: "Значок перемикача",
        triggerSymbolCaption: "Виберіть символ у рядку меню для показу прихованих значків.",
        alwaysHiddenSection: "Завжди прихований розділ",
        alwaysHiddenCaption: "Додає другий роздільник для рідкісних значків. Натисніть із Option, щоб відкрити.",
        autoHideToggle: "Автоприховування після виходу курсора",
        autoHideCaption: "Автоматично ховає значки після того, як курсор покидає рядок меню.",
        autoHideDelay: "Затримка автоприховування",
        openOnHover: "Відкривати панель при наведенні",
        openOnHoverCaption: "У розширеному режимі наведення на значок автоматично відкриває спливну панель.",
        launchCollapsed: "Згортати при запуску",
        launchCollapsedCaption: "Автоматично ховає значки під час запуску MacSuite.",
        toggleNow: "Перемкнути приховані значки",
        showEnhancedPopup: "Показати спливну панель",
        noHiddenItems: "Прихованих значків не знайдено. Перетягніть їх із Command ліворуч від роздільника.",
        enhancedPermissionCaption: "Розширений режим використовує Доступність для списку та натискання прихованих значків. Без неї діє звичайний режим.",
        expandInlineAction: "Розгорнути в рядку меню",
        hiddenCountFormat: "Приховано: %d"
    )
}
