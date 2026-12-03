// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct TailscaleQuickStrings {
    let pageTitle: String
    let hubDescription: String
    let refreshButton: String
    let selfDeviceSection: String
    let notConnected: String
    let exitNodeLabel: String
    let exitNodeNone: String
    let defaultSSHUserLabel: String
    let peersSection: String
    let noPeers: String
    let copyIPButton: String
    let sshButton: String
    let screenShareButton: String
    let pingButton: String
    let onlineBadge: String
    let offlineBadge: String
    var fileShareSection: String = "Temporary File Share (Tailscale URL)"
    var fileShareScopeLabel: String = "Share scope"
    var fileShareScopeFunnel: String = "Public internet (Funnel)"
    var fileShareScopeTailnet: String = "Tailnet only (Serve)"
    var fileShareTTLLabel: String = "Link expiry"
    var fileShareOneTimeLabel: String = "One-time download"
    var fileShareOneTimeCaption: String = "Automatically expires the link right after the first completed download."
    var fileShareChooseButton: String = "Choose File or Folder…"
    var fileShareDropHint: String = "Drop any file or folder here to create a temporary download link (Cloudflare, Tailscale, or LAN)"
    var fileShareCopyLinkButton: String = "Copy Link"
    var fileShareQRButton: String = "QR"
    var fileShareRevokeButton: String = "Stop"
    var fileShareStopAllButton: String = "Stop All"
    var fileShareEmpty: String = "No active temporary links. Links stop automatically on expiry or app quit."
    var rustDeskButton: String = "RustDesk"
    var remotePrivacySection: String = "Remote Privacy Helper (RustDesk & Screen Sharing)"
    var remotePrivacyRustDeskReadyFormat: String = "RustDesk %@ detected (built-in macOS Privacy Mode supported)"
    var remotePrivacyRustDeskOlderFormat: String = "RustDesk %@ detected (update to 1.4+ for built-in macOS Privacy Mode)"
    var remotePrivacyRustDeskMissing: String = "RustDesk is not installed. Install RustDesk 1.4+ to use built-in Privacy Mode over Tailscale."
    var remotePrivacyRustDeskGuide: String = "On the host Mac, enable Direct IP Access in RustDesk Security settings, connect via Tailscale IP, then turn on Privacy Mode from the viewer toolbar."
    var remotePrivacyScreenShareGuide: String = "Between Apple Silicon Macs, macOS Screen Sharing High Performance mode also creates an isolated virtual display."
    var remotePrivacyRestoreCaption: String = "Safe recovery if an abrupt RustDesk Privacy Mode disconnect ever leaves your display dimmed (ColorSync gamma reset only, zero input lockout risk)."
    var remotePrivacyRestoreButton: String = "Restore Display Gamma"
    var remotePrivacyCopySSHRestoreButton: String = "Copy SSH Recovery Command"
    var remotePrivacyOpenRustDeskButton: String = "Open RustDesk"
}

extension FeatureStrings {
    static func tailscaleQuick(_ language: AppLanguage) -> TailscaleQuickStrings {
        switch language {
        case .ko:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale 퀵 패널",
                hubDescription: "Tailscale 피어 상태 확인, IP 원클릭 복사, SSH·화면 공유 빠른 연결, 지연시간(Ping) 측정 및 Exit Node 전환을 한 곳에서 처리합니다.",
                refreshButton: "새로고침",
                selfDeviceSection: "내 Tailscale 기기",
                notConnected: "Tailscale 연결이 감지되지 않았습니다.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "사용 안 함 (직접 연결)",
                defaultSSHUserLabel: "기본 SSH 사용자 (비우면 현재 계정)",
                peersSection: "Tailnet 기기 목록",
                noPeers: "표시할 Tailscale 피어가 없습니다.",
                copyIPButton: "IP 복사",
                sshButton: "SSH",
                screenShareButton: "화면 공유",
                pingButton: "Ping",
                onlineBadge: "온라인",
                offlineBadge: "오프라인",
                fileShareSection: "파일 임시 공유 (Cloudflare · Tailscale)",
                fileShareScopeLabel: "공유 범위",
                fileShareScopeFunnel: "외부 사람 포함 공개 (Funnel)",
                fileShareScopeTailnet: "내 Tailnet 전용 (Serve)",
                fileShareTTLLabel: "링크 자동 만료",
                fileShareOneTimeLabel: "1회 다운로드 후 자동 만료",
                fileShareOneTimeCaption: "상대방이 파일을 1번 다운로드하면 임시 주소가 즉시 닫힙니다.",
                fileShareChooseButton: "파일·폴더 선택…",
                fileShareDropHint: "파일이나 폴더를 여기로 끌어다 놓으면 선택한 공유 범위(Cloudflare · Tailscale · LAN)의 임시 다운로드 링크가 생성됩니다",
                fileShareCopyLinkButton: "링크 복사",
                fileShareQRButton: "QR",
                fileShareRevokeButton: "중지",
                fileShareStopAllButton: "모두 중지",
                fileShareEmpty: "활성화된 임시 공유 링크가 없습니다. 만료되거나 앱을 종료하면 주소가 자동으로 닫힙니다.",
                rustDeskButton: "RustDesk",
                remotePrivacySection: "원격 프라이버시 도우미 (RustDesk · 화면 공유)",
                remotePrivacyRustDeskReadyFormat: "RustDesk %@ 감지됨 (macOS 내장 프라이버시 모드 지원)",
                remotePrivacyRustDeskOlderFormat: "RustDesk %@ 감지됨 (macOS 내장 프라이버시 모드는 1.4+에서 지원)",
                remotePrivacyRustDeskMissing: "RustDesk가 설치되어 있지 않습니다. RustDesk 1.4+를 설치하면 Tailscale IP로 내장 프라이버시 모드를 바로 쓸 수 있습니다.",
                remotePrivacyRustDeskGuide: "원격 대상 Mac의 RustDesk 보안 설정에서 ‘직접 IP 접근 허용’을 켠 뒤 위 목록의 RustDesk 버튼으로 연결하고, 뷰어 상단 툴바의 프라이버시 모드를 켜면 기기 앞 화면을 가린 채 원격 조종할 수 있습니다.",
                remotePrivacyScreenShareGuide: "Apple Silicon Mac끼리는 macOS 화면 공유의 ‘고성능 모드’를 사용해 물리 모니터와 분리된 가상 디스플레이로 작업할 수도 있습니다.",
                remotePrivacyRestoreCaption: "RustDesk 프라이버시 모드 연결이 비정상 종료되어 화면 감마가 어둡게 남았을 때 안전하게 복구합니다 (ColorSync 감마 초기화만 수행, 로컬 입력 잠금 위험 없음).",
                remotePrivacyRestoreButton: "화면 감마 안전 복구",
                remotePrivacyCopySSHRestoreButton: "SSH 복구 명령 복사",
                remotePrivacyOpenRustDeskButton: "RustDesk 열기"
            )
        case .ja:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale クイックパネル",
                hubDescription: "Tailscale ピアの状態確認、IPコピー、SSH／画面共有のワンクリック接続、Ping 計測、Exit Node 切替を行います。",
                refreshButton: "更新",
                selfDeviceSection: "この Mac の Tailscale",
                notConnected: "Tailscale 接続が検出されませんでした。",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "なし（直接接続）",
                defaultSSHUserLabel: "既定の SSH ユーザー（空欄で現在のユーザー）",
                peersSection: "Tailnet デバイス",
                noPeers: "表示する Tailscale ピアがありません。",
                copyIPButton: "IP コピー",
                sshButton: "SSH",
                screenShareButton: "画面共有",
                pingButton: "Ping",
                onlineBadge: "オンライン",
                offlineBadge: "オフライン"
            )
        case .zhHans:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale 快捷面板",
                hubDescription: "查看 Tailscale 节点状态、一键复制 IP、快速发起 SSH 与屏幕共享、测试 Ping 并切换 Exit Node。",
                refreshButton: "刷新",
                selfDeviceSection: "本机 Tailscale",
                notConnected: "未检测到 Tailscale 连接。",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "不使用（直连）",
                defaultSSHUserLabel: "默认 SSH 用户名（留空使用当前用户）",
                peersSection: "Tailnet 设备列表",
                noPeers: "没有可显示的 Tailscale 节点。",
                copyIPButton: "复制 IP",
                sshButton: "SSH",
                screenShareButton: "屏幕共享",
                pingButton: "Ping",
                onlineBadge: "在线",
                offlineBadge: "离线"
            )
        case .zhTW, .zhHK:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale 快速面板",
                hubDescription: "檢視 Tailscale 節點狀態、一鍵複製 IP、快速開啟 SSH 與螢幕共享、測試 Ping 並切換 Exit Node。",
                refreshButton: "重新整理",
                selfDeviceSection: "本機 Tailscale",
                notConnected: "未偵測到 Tailscale 連線。",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "不使用（直接連線）",
                defaultSSHUserLabel: "預設 SSH 使用者（留空則用目前帳號）",
                peersSection: "Tailnet 裝置清單",
                noPeers: "沒有可顯示的 Tailscale 節點。",
                copyIPButton: "複製 IP",
                sshButton: "SSH",
                screenShareButton: "螢幕共享",
                pingButton: "Ping",
                onlineBadge: "線上",
                offlineBadge: "離線"
            )
        case .de:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale-Schnellpanel",
                hubDescription: "Tailscale-Peers prüfen, IPs kopieren, SSH und Bildschirmfreigabe starten, Ping messen und Exit Nodes wechseln.",
                refreshButton: "Aktualisieren",
                selfDeviceSection: "Dieses Tailscale-Gerät",
                notConnected: "Keine Tailscale-Verbindung erkannt.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Keiner (Direkt)",
                defaultSSHUserLabel: "Standard-SSH-Benutzer (leer = aktuell)",
                peersSection: "Tailnet-Geräte",
                noPeers: "Keine Tailscale-Peers gefunden.",
                copyIPButton: "IP kopieren",
                sshButton: "SSH",
                screenShareButton: "Bildschirm",
                pingButton: "Ping",
                onlineBadge: "Online",
                offlineBadge: "Offline"
            )
        case .fr:
            return TailscaleQuickStrings(
                pageTitle: "Panneau rapide Tailscale",
                hubDescription: "Affichez les pairs Tailscale, copiez les IP, lancez SSH ou le partage d’écran, mesurez le ping et changez d’Exit Node.",
                refreshButton: "Actualiser",
                selfDeviceSection: "Cet appareil Tailscale",
                notConnected: "Aucune connexion Tailscale détectée.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Aucun (Direct)",
                defaultSSHUserLabel: "Utilisateur SSH par défaut (vide = actuel)",
                peersSection: "Appareils du Tailnet",
                noPeers: "Aucun pair Tailscale à afficher.",
                copyIPButton: "Copier IP",
                sshButton: "SSH",
                screenShareButton: "Écran",
                pingButton: "Ping",
                onlineBadge: "En ligne",
                offlineBadge: "Hors ligne"
            )
        case .es:
            return TailscaleQuickStrings(
                pageTitle: "Panel rápido de Tailscale",
                hubDescription: "Consulta pares de Tailscale, copia IP, abre SSH o pantalla compartida, mide ping y cambia de Exit Node.",
                refreshButton: "Actualizar",
                selfDeviceSection: "Este dispositivo Tailscale",
                notConnected: "No se detectó conexión de Tailscale.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Ninguno (Directo)",
                defaultSSHUserLabel: "Usuario SSH predeterminado (vacío = actual)",
                peersSection: "Dispositivos Tailnet",
                noPeers: "No hay pares de Tailscale para mostrar.",
                copyIPButton: "Copiar IP",
                sshButton: "SSH",
                screenShareButton: "Pantalla",
                pingButton: "Ping",
                onlineBadge: "En línea",
                offlineBadge: "Desconectado"
            )
        case .ptBR:
            return TailscaleQuickStrings(
                pageTitle: "Painel rápido do Tailscale",
                hubDescription: "Veja pares do Tailscale, copie IPs, abra SSH ou compartilhamento de tela, meça ping e troque o Exit Node.",
                refreshButton: "Atualizar",
                selfDeviceSection: "Este dispositivo Tailscale",
                notConnected: "Nenhuma conexão Tailscale detectada.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Nenhum (Direto)",
                defaultSSHUserLabel: "Usuário SSH padrão (vazio = atual)",
                peersSection: "Dispositivos Tailnet",
                noPeers: "Nenhum par Tailscale para exibir.",
                copyIPButton: "Copiar IP",
                sshButton: "SSH",
                screenShareButton: "Tela",
                pingButton: "Ping",
                onlineBadge: "Online",
                offlineBadge: "Offline"
            )
        case .it:
            return TailscaleQuickStrings(
                pageTitle: "Pannello rapido Tailscale",
                hubDescription: "Controlla i peer Tailscale, copia IP, avvia SSH o condivisione schermo, esegui ping e cambia Exit Node.",
                refreshButton: "Aggiorna",
                selfDeviceSection: "Questo dispositivo Tailscale",
                notConnected: "Nessuna connessione Tailscale rilevata.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Nessuno (Diretto)",
                defaultSSHUserLabel: "Utente SSH predefinito (vuoto = attuale)",
                peersSection: "Dispositivi Tailnet",
                noPeers: "Nessun peer Tailscale da mostrare.",
                copyIPButton: "Copia IP",
                sshButton: "SSH",
                screenShareButton: "Schermo",
                pingButton: "Ping",
                onlineBadge: "Online",
                offlineBadge: "Offline"
            )
        case .ru:
            return TailscaleQuickStrings(
                pageTitle: "Быстрая панель Tailscale",
                hubDescription: "Статус узлов Tailscale, копирование IP, быстрый запуск SSH и общего экрана, ping и переключение Exit Node.",
                refreshButton: "Обновить",
                selfDeviceSection: "Это устройство Tailscale",
                notConnected: "Подключение Tailscale не обнаружено.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Нет (напрямую)",
                defaultSSHUserLabel: "SSH-пользователь (пусто = текущий)",
                peersSection: "Устройства Tailnet",
                noPeers: "Узлы Tailscale не найдены.",
                copyIPButton: "Копировать IP",
                sshButton: "SSH",
                screenShareButton: "Экран",
                pingButton: "Ping",
                onlineBadge: "Онлайн",
                offlineBadge: "Офлайн"
            )
        case .uk:
            return TailscaleQuickStrings(
                pageTitle: "Швидка панель Tailscale",
                hubDescription: "Статус вузлів Tailscale, копіювання IP, швидкий SSH і спільний екран, ping та перемикання Exit Node.",
                refreshButton: "Оновити",
                selfDeviceSection: "Цей пристрій Tailscale",
                notConnected: "Підключення Tailscale не виявлено.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Немає (напряму)",
                defaultSSHUserLabel: "SSH-користувач (порожньо = поточний)",
                peersSection: "Пристрої Tailnet",
                noPeers: "Вузлів Tailscale не знайдено.",
                copyIPButton: "Копіювати IP",
                sshButton: "SSH",
                screenShareButton: "Екран",
                pingButton: "Ping",
                onlineBadge: "Онлайн",
                offlineBadge: "Офлайн"
            )
        case .tr:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale Hızlı Panel",
                hubDescription: "Tailscale eşlerini görüntüleyin, IP kopyalayın, SSH ve Ekran Paylaşımı açın, ping ölçün ve Exit Node değiştirin.",
                refreshButton: "Yenile",
                selfDeviceSection: "Bu Tailscale Aygıtı",
                notConnected: "Tailscale bağlantısı algılanmadı.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Yok (Doğrudan)",
                defaultSSHUserLabel: "Varsayılan SSH kullanıcısı (boş = geçerli)",
                peersSection: "Tailnet Aygıtları",
                noPeers: "Gösterilecek Tailscale eşi yok.",
                copyIPButton: "IP Kopyala",
                sshButton: "SSH",
                screenShareButton: "Ekran",
                pingButton: "Ping",
                onlineBadge: "Çevrimiçi",
                offlineBadge: "Çevrimdışı"
            )
        case .sk:
            return TailscaleQuickStrings(
                pageTitle: "Rýchly panel Tailscale",
                hubDescription: "Stav zariadení Tailscale, kopírovanie IP, rýchle SSH a zdieľanie obrazovky, ping a prepínanie Exit Node.",
                refreshButton: "Obnoviť",
                selfDeviceSection: "Toto zariadenie Tailscale",
                notConnected: "Pripojenie Tailscale sa nenašlo.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "Žiadny (Priamo)",
                defaultSSHUserLabel: "Predvolený SSH používateľ (prázdne = aktuálny)",
                peersSection: "Zariadenia Tailnet",
                noPeers: "Žiadne Tailscale zariadenia na zobrazenie.",
                copyIPButton: "Kopírovať IP",
                sshButton: "SSH",
                screenShareButton: "Obrazovka",
                pingButton: "Ping",
                onlineBadge: "Online",
                offlineBadge: "Offline"
            )
        case .enUS:
            return TailscaleQuickStrings(
                pageTitle: "Tailscale Quick Panel",
                hubDescription: "Inspect Tailscale peers, copy IPs in one click, open SSH or Screen Sharing, run quick pings, and switch Exit Nodes.",
                refreshButton: "Refresh",
                selfDeviceSection: "This Tailscale Device",
                notConnected: "No active Tailscale connection detected.",
                exitNodeLabel: "Exit Node",
                exitNodeNone: "None (Direct)",
                defaultSSHUserLabel: "Default SSH user (blank = current user)",
                peersSection: "Tailnet Devices",
                noPeers: "No Tailscale peers found.",
                copyIPButton: "Copy IP",
                sshButton: "SSH",
                screenShareButton: "Screen Share",
                pingButton: "Ping",
                onlineBadge: "Online",
                offlineBadge: "Offline"
            )
        }
    }
}
