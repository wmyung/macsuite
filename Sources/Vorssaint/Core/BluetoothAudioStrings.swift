// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct BluetoothAudioStrings {
    let pageTitle: String
    let hubDescription: String
    let refreshButton: String
    let pairedDevicesSection: String
    let noPairedDevices: String
    let connectButton: String
    let disconnectButton: String
    let connectedBadge: String
    let disconnectedBadge: String
    let micLockSection: String
    let micLockToggle: String
    let micLockCaption: String
    let preferredMicLabel: String
    let builtInMicAuto: String
    let setOutputOnConnect: String
    let setOutputOnConnectCaption: String
    let favoriteHint: String
}

extension FeatureStrings {
    static func bluetoothAudio(_ language: AppLanguage) -> BluetoothAudioStrings {
        switch language {
        case .ko:
            return BluetoothAudioStrings(
                pageTitle: "블루투스 이어폰 · 마이크 고정",
                hubDescription: "AirPods뿐 아니라 Sony·Bose·Galaxy Buds·Beats 등 모든 블루투스 이어폰과 헤드폰을 원클릭으로 연결하고, 연결 시 Mac 내장 마이크로 자동 고정해 음질 저하(SCO 전환)를 방지합니다.",
                refreshButton: "새로고침",
                pairedDevicesSection: "페어링된 블루투스 오디오 기기",
                noPairedDevices: "페어링된 블루투스 이어폰·헤드폰이 없습니다. 시스템 설정 › Bluetooth에서 먼저 페어링하세요.",
                connectButton: "연결",
                disconnectButton: "연결 해제",
                connectedBadge: "연결됨",
                disconnectedBadge: "연결 안 됨",
                micLockSection: "음질 보호 (마이크 자동 고정)",
                micLockToggle: "블루투스 이어폰 연결 시 마이크 자동 고정",
                micLockCaption: "모든 블루투스 이어폰·헤드폰 연결 시 macOS가 블루투스 마이크(저음질 통화 코덱)로 전환하는 것을 막고 지정 마이크를 유지합니다.",
                preferredMicLabel: "고정할 마이크",
                builtInMicAuto: "자동 (Mac 내장 마이크)",
                setOutputOnConnect: "연결 시 자동으로 사운드 출력 전환",
                setOutputOnConnectCaption: "원클릭 연결 후 해당 이어폰을 기본 오디오 출력 장치로 자동 선택합니다.",
                favoriteHint: "별표(★) 기기는 메뉴 패널 상단에 우선 표시됩니다."
            )
        case .ja:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth イヤホン・マイク固定",
                hubDescription: "AirPods だけでなく Sony・Bose・Galaxy Buds など全ての Bluetooth イヤホン／ヘッドホンをワンクリック接続し、マイクを内蔵マイクに固定して音質劣化を防ぎます。",
                refreshButton: "更新",
                pairedDevicesSection: "ペアリング済み Bluetooth オーディオ",
                noPairedDevices: "ペアリング済みの Bluetooth オーディオ機器が見つかりません。",
                connectButton: "接続",
                disconnectButton: "切断",
                connectedBadge: "接続済み",
                disconnectedBadge: "未接続",
                micLockSection: "高音質保護（マイク自動固定）",
                micLockToggle: "Bluetooth 接続時にマイクを自動固定",
                micLockCaption: "通話コーデック（SCO）への切替による音質低下を防ぎ、指定マイクを維持します。",
                preferredMicLabel: "固定するマイク",
                builtInMicAuto: "自動（Mac 内蔵マイク）",
                setOutputOnConnect: "接続時に自動で出力先を切替",
                setOutputOnConnectCaption: "接続したイヤホンをデフォルトの音声出力に設定します。",
                favoriteHint: "★ の機器はメニューパネルに優先表示されます。"
            )
        case .zhHans:
            return BluetoothAudioStrings(
                pageTitle: "蓝牙耳机与麦克风锁定",
                hubDescription: "一键连接 AirPods 以及 Sony、Bose、Galaxy Buds 等任意蓝牙耳机，并在连接时自动锁定 Mac 麦克风以防止切换为低音质通话编码。",
                refreshButton: "刷新",
                pairedDevicesSection: "已配对的蓝牙音频设备",
                noPairedDevices: "未找到已配对的蓝牙耳机或音箱。",
                connectButton: "连接",
                disconnectButton: "断开",
                connectedBadge: "已连接",
                disconnectedBadge: "未连接",
                micLockSection: "音质保护（麦克风锁定）",
                micLockToggle: "蓝牙耳机连接时自动锁定麦克风",
                micLockCaption: "阻止 macOS 将输入切换为蓝牙麦克风，保持高音质立体声输出。",
                preferredMicLabel: "锁定麦克风",
                builtInMicAuto: "自动（Mac 内置麦克风）",
                setOutputOnConnect: "连接后自动设为默认输出",
                setOutputOnConnectCaption: "一键连接后自动将音频输出切换到该耳机。",
                favoriteHint: "标星（★）设备将优先显示在菜单面板中。"
            )
        case .zhTW, .zhHK:
            return BluetoothAudioStrings(
                pageTitle: "藍牙耳機與麥克風鎖定",
                hubDescription: "一鍵連接 AirPods 及 Sony、Bose、Galaxy Buds 等所有藍牙耳機，並在連線時自動鎖定 Mac 麥克風以防止音質下降。",
                refreshButton: "重新整理",
                pairedDevicesSection: "已配對的藍牙音訊裝置",
                noPairedDevices: "找不到已配對的藍牙耳機或喇叭。",
                connectButton: "連線",
                disconnectButton: "中斷連線",
                connectedBadge: "已連線",
                disconnectedBadge: "未連線",
                micLockSection: "音質保護（麥克風鎖定）",
                micLockToggle: "藍牙耳機連線時自動鎖定麥克風",
                micLockCaption: "防止 macOS 切換至藍牙麥克風造成低音質單聲道輸出。",
                preferredMicLabel: "鎖定麥克風",
                builtInMicAuto: "自動（Mac 內建麥克風）",
                setOutputOnConnect: "連線時自動切換聲音輸出",
                setOutputOnConnectCaption: "一鍵連線後自動將預設音訊輸出切換至該耳機。",
                favoriteHint: "星號（★）裝置會優先顯示於選單面板。"
            )
        case .de:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth-Audio & Mikrofon-Sperre",
                hubDescription: "Verbindet AirPods sowie beliebige Bluetooth-Kopfhörer (Sony, Bose, Buds usw.) mit einem Klick und sperrt das Mikrofon gegen SCO-Qualitätsverlust.",
                refreshButton: "Aktualisieren",
                pairedDevicesSection: "Gekoppelte Bluetooth-Audiogeräte",
                noPairedDevices: "Keine gekoppelten Bluetooth-Audiogeräte gefunden.",
                connectButton: "Verbinden",
                disconnectButton: "Trennen",
                connectedBadge: "Verbunden",
                disconnectedBadge: "Getrennt",
                micLockSection: "Klangschutz (Mikrofon-Sperre)",
                micLockToggle: "Mikrofon bei Bluetooth-Audio automatisch sperren",
                micLockCaption: "Verhindert, dass macOS auf das Bluetooth-Mikrofon umschaltet und die Klangqualität senkt.",
                preferredMicLabel: "Bevorzugtes Mikrofon",
                builtInMicAuto: "Automatisch (Integriertes Mikrofon)",
                setOutputOnConnect: "Beim Verbinden als Ausgabe wählen",
                setOutputOnConnectCaption: "Setzt das verbundene Gerät automatisch als Standardausgabe.",
                favoriteHint: "Geräte mit Stern (★) erscheinen im Menüpanel ganz oben."
            )
        case .fr:
            return BluetoothAudioStrings(
                pageTitle: "Audio Bluetooth et verrou micro",
                hubDescription: "Connectez en un clic AirPods et tout écouteur Bluetooth (Sony, Bose, Buds…) tout en verrouillant le micro Mac pour éviter la baisse de qualité SCO.",
                refreshButton: "Actualiser",
                pairedDevicesSection: "Appareils audio Bluetooth jumelés",
                noPairedDevices: "Aucun appareil audio Bluetooth jumelé trouvé.",
                connectButton: "Connecter",
                disconnectButton: "Déconnecter",
                connectedBadge: "Connecté",
                disconnectedBadge: "Déconnecté",
                micLockSection: "Protection audio (Verrouillage micro)",
                micLockToggle: "Verrouiller le micro lors d’une connexion Bluetooth",
                micLockCaption: "Empêche macOS de basculer sur le micro Bluetooth afin de garder un son stéréo HD.",
                preferredMicLabel: "Microphone préféré",
                builtInMicAuto: "Automatique (Micro intégré)",
                setOutputOnConnect: "Définir comme sortie à la connexion",
                setOutputOnConnectCaption: "Bascule automatiquement la sortie audio sur l’appareil connecté.",
                favoriteHint: "Les appareils favoris (★) apparaissent en haut du panneau."
            )
        case .es:
            return BluetoothAudioStrings(
                pageTitle: "Audio Bluetooth y bloqueo de micrófono",
                hubDescription: "Conecta con un clic AirPods y cualquier auricular Bluetooth (Sony, Bose, Buds…) y bloquea el micrófono del Mac para evitar pérdida de calidad SCO.",
                refreshButton: "Actualizar",
                pairedDevicesSection: "Dispositivos de audio Bluetooth enlazados",
                noPairedDevices: "No se encontraron dispositivos de audio Bluetooth enlazados.",
                connectButton: "Conectar",
                disconnectButton: "Desconectar",
                connectedBadge: "Conectado",
                disconnectedBadge: "Desconectado",
                micLockSection: "Protección de calidad (Bloqueo de micrófono)",
                micLockToggle: "Bloquear micrófono al conectar audio Bluetooth",
                micLockCaption: "Evita que macOS cambie al micrófono Bluetooth y degrade el audio estéreo.",
                preferredMicLabel: "Micrófono preferido",
                builtInMicAuto: "Automático (Micrófono integrado)",
                setOutputOnConnect: "Cambiar salida de audio al conectar",
                setOutputOnConnectCaption: "Selecciona automáticamente el dispositivo como salida predeterminada.",
                favoriteHint: "Los favoritos (★) se muestran primero en el panel del menú."
            )
        case .ptBR:
            return BluetoothAudioStrings(
                pageTitle: "Áudio Bluetooth e trava de microfone",
                hubDescription: "Conecte com um clique AirPods e qualquer fone Bluetooth (Sony, Bose, Buds…) e trave o microfone do Mac para evitar queda de qualidade SCO.",
                refreshButton: "Atualizar",
                pairedDevicesSection: "Dispositivos de áudio Bluetooth pareados",
                noPairedDevices: "Nenhum dispositivo de áudio Bluetooth pareado encontrado.",
                connectButton: "Conectar",
                disconnectButton: "Desconectar",
                connectedBadge: "Conectado",
                disconnectedBadge: "Desconectado",
                micLockSection: "Proteção de qualidade (Trava de microfone)",
                micLockToggle: "Travar microfone ao conectar fone Bluetooth",
                micLockCaption: "Impede que o macOS troque para o microfone Bluetooth e reduza a qualidade do áudio.",
                preferredMicLabel: "Microfone preferido",
                builtInMicAuto: "Automático (Microfone integrado)",
                setOutputOnConnect: "Alternar saída de áudio ao conectar",
                setOutputOnConnectCaption: "Define automaticamente o fone conectado como saída padrão.",
                favoriteHint: "Favoritos (★) aparecem primeiro no painel do menu."
            )
        case .it:
            return BluetoothAudioStrings(
                pageTitle: "Audio Bluetooth e blocco microfono",
                hubDescription: "Connetti con un clic AirPods e qualsiasi cuffia Bluetooth (Sony, Bose, Buds…) bloccando il microfono del Mac per evitare il calo qualità SCO.",
                refreshButton: "Aggiorna",
                pairedDevicesSection: "Dispositivi audio Bluetooth abbinati",
                noPairedDevices: "Nessun dispositivo audio Bluetooth abbinato trovato.",
                connectButton: "Connetti",
                disconnectButton: "Disconnetti",
                connectedBadge: "Connesso",
                disconnectedBadge: "Disconnesso",
                micLockSection: "Protezione qualità (Blocco microfono)",
                micLockToggle: "Blocca microfono alla connessione Bluetooth",
                micLockCaption: "Impedisce a macOS di passare al microfono Bluetooth degradando l’audio stereo.",
                preferredMicLabel: "Microfono preferito",
                builtInMicAuto: "Automatico (Microfono integrato)",
                setOutputOnConnect: "Imposta come uscita alla connessione",
                setOutputOnConnectCaption: "Seleziona automaticamente il dispositivo come uscita predefinita.",
                favoriteHint: "I preferiti (★) vengono mostrati per primi nel pannello."
            )
        case .ru:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth-аудио и фиксация микрофона",
                hubDescription: "Подключайте AirPods и любые Bluetooth-наушники (Sony, Bose, Buds и др.) в один клик и фиксируйте микрофон Mac для сохранения качества звука.",
                refreshButton: "Обновить",
                pairedDevicesSection: "Сопряжённые Bluetooth-аудиоустройства",
                noPairedDevices: "Сопряжённые Bluetooth-наушники не найдены.",
                connectButton: "Подключить",
                disconnectButton: "Отключить",
                connectedBadge: "Подключено",
                disconnectedBadge: "Отключено",
                micLockSection: "Защита качества (Фиксация микрофона)",
                micLockToggle: "Фиксировать микрофон при подключении Bluetooth",
                micLockCaption: "Запрещает macOS переключаться на Bluetooth-микрофон и снижать качество звука.",
                preferredMicLabel: "Предпочитаемый микрофон",
                builtInMicAuto: "Авто (встроенный микрофон Mac)",
                setOutputOnConnect: "Переключать вывод при подключении",
                setOutputOnConnectCaption: "Автоматически выбирает подключённые наушники как основной вывод.",
                favoriteHint: "Избранные устройства (★) показываются вверху панели."
            )
        case .uk:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth-аудіо та фіксація мікрофона",
                hubDescription: "Підключайте AirPods і будь-які Bluetooth-навушники в один клік та фіксуйте мікрофон Mac, щоб уникнути погіршення якості звуку.",
                refreshButton: "Оновити",
                pairedDevicesSection: "Спарені Bluetooth-аудіопристрої",
                noPairedDevices: "Спарених Bluetooth-навушників не знайдено.",
                connectButton: "Підключити",
                disconnectButton: "Відключити",
                connectedBadge: "Підключено",
                disconnectedBadge: "Відключено",
                micLockSection: "Захист якості (Фіксація мікрофона)",
                micLockToggle: "Фіксувати мікрофон при підключенні Bluetooth",
                micLockCaption: "Запобігає перемиканню macOS на Bluetooth-мікрофон зі зниженням якості звуку.",
                preferredMicLabel: "Бажаний мікрофон",
                builtInMicAuto: "Авто (вбудований мікрофон Mac)",
                setOutputOnConnect: "Перемикати вивід при підключенні",
                setOutputOnConnectCaption: "Автоматично обирає підключений пристрій як основний вивід.",
                favoriteHint: "Обрані пристрої (★) відображаються першими в панелі."
            )
        case .tr:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth Ses ve Mikrofon Kilidi",
                hubDescription: "AirPods ve tüm Bluetooth kulaklıkları (Sony, Bose, Buds vb.) tek tıkla bağlayın ve SCO ses düşüşünü önlemek için Mac mikrofonunu sabitleyin.",
                refreshButton: "Yenile",
                pairedDevicesSection: "Eşleştirilmiş Bluetooth Ses Aygıtları",
                noPairedDevices: "Eşleştirilmiş Bluetooth kulaklık bulunamadı.",
                connectButton: "Bağlan",
                disconnectButton: "Bağlantıyı Kes",
                connectedBadge: "Bağlı",
                disconnectedBadge: "Bağlı Değil",
                micLockSection: "Ses Kalitesi Koruması (Mikrofon Kilidi)",
                micLockToggle: "Bluetooth kulaklık bağlanınca mikrofonu kilitle",
                micLockCaption: "macOS’in düşük kaliteli Bluetooth mikrofonuna geçmesini engelleyerek stereo kaliteyi korur.",
                preferredMicLabel: "Tercih Edilen Mikrofon",
                builtInMicAuto: "Otomatik (Dahili Mac Mikrofonu)",
                setOutputOnConnect: "Bağlanınca ses çıkışını otomatik değiştir",
                setOutputOnConnectCaption: "Bağlanan kulaklığı otomatik olarak varsayılan çıkış yapar.",
                favoriteHint: "Yıldızlı (★) aygıtlar menü panelinde öncelikli görünür."
            )
        case .sk:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth audio a zámok mikrofónu",
                hubDescription: "Pripojte jedným kliknutím AirPods aj akékoľvek Bluetooth slúchadlá (Sony, Bose, Buds…) a uzamknite mikrofón Macu proti zníženiu kvality zvuku.",
                refreshButton: "Obnoviť",
                pairedDevicesSection: "Spárované Bluetooth audio zariadenia",
                noPairedDevices: "Nenašli sa žiadne spárované Bluetooth audio zariadenia.",
                connectButton: "Pripojiť",
                disconnectButton: "Odpojiť",
                connectedBadge: "Pripojené",
                disconnectedBadge: "Odpojené",
                micLockSection: "Ochrana kvality (Zámok mikrofónu)",
                micLockToggle: "Uzamknúť mikrofón pri pripojení Bluetooth",
                micLockCaption: "Zabráni macOS prepnúť na Bluetooth mikrofón a znížiť kvalitu stereo zvuku.",
                preferredMicLabel: "Preferovaný mikrofón",
                builtInMicAuto: "Automaticky (Vstavaný mikrofón)",
                setOutputOnConnect: "Prepnúť výstup po pripojení",
                setOutputOnConnectCaption: "Po pripojení automaticky nastaví slúchadlá ako predvolený výstup.",
                favoriteHint: "Obľúbené zariadenia (★) sa zobrazia navrchu panela."
            )
        case .enUS:
            return BluetoothAudioStrings(
                pageTitle: "Bluetooth Earphones & Mic Lock",
                hubDescription: "One-click connect/disconnect for AirPods and any standard Bluetooth earphones or headphones (Sony, Bose, Galaxy Buds, Beats, etc.), with automatic Mac microphone lock to prevent SCO audio quality drops.",
                refreshButton: "Refresh",
                pairedDevicesSection: "Paired Bluetooth Audio Devices",
                noPairedDevices: "No paired Bluetooth earphones or headphones found. Pair them first in System Settings › Bluetooth.",
                connectButton: "Connect",
                disconnectButton: "Disconnect",
                connectedBadge: "Connected",
                disconnectedBadge: "Not Connected",
                micLockSection: "Audio Quality Guard (Mic Lock)",
                micLockToggle: "Lock microphone when Bluetooth earphones connect",
                micLockCaption: "Prevents macOS from switching input to the Bluetooth headset mic (low-bitrate SCO/HFP codec) across AirPods and all third-party Bluetooth earphones.",
                preferredMicLabel: "Locked Microphone",
                builtInMicAuto: "Automatic (Mac Built-in Microphone)",
                setOutputOnConnect: "Switch sound output on connect",
                setOutputOnConnectCaption: "Automatically sets the connected Bluetooth earphone as the default audio output.",
                favoriteHint: "Starred (★) devices appear first in the menu bar panel."
            )
        }
    }
}
