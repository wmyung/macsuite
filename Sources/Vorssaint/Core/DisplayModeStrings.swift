// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct DisplayModeStrings {
    let pageTitle: String
    let hubDescription: String
    let refreshButton: String
    let noDisplays: String
    let builtInTag: String
    let externalTag: String
    let virtualTag: String
    let hiDPILabel: String
    let standardLabel: String
    let refreshRateLabel: String
    let resolutionLabel: String
    let showStandardModes: String
    let revertBannerFormat: String
    let keepButton: String
    let revertNowButton: String
    let rotationLabel: String
    let virtualActivationModeLabel: String
    let virtualHiDPILabel: String
    let virtualRefreshRateLabel: String
    let virtualSleepProtectLabel: String
    let virtualHiDPIMirrorLabel: String
    let tailscaleDisplaySectionTitle: String
    let tailscaleDisplayConnectionModeLabel: String
    let tailscaleDisplayModeLabel: String
    let tailscaleDisplayOrientationLabel: String
    let tailscaleDisplayPresetLabel: String
    let tailscaleDisplayPlacementLabel: String
    let tailscaleDisplayQualityLabel: String
    let tailscaleDisplayRemoteInputLabel: String
    let tailscaleDisplayUSBAutoConnectLabel: String
    let tailscaleRemoteHTTPSLabel: String
    let tailscaleRemoteAudioLabel: String
    let tailscaleRemoteClipboardLabel: String
    let tailscaleRemoteWOLLabel: String

    init(
        pageTitle: String,
        hubDescription: String,
        refreshButton: String,
        noDisplays: String,
        builtInTag: String,
        externalTag: String,
        virtualTag: String = "Virtual",
        hiDPILabel: String,
        standardLabel: String,
        refreshRateLabel: String,
        resolutionLabel: String,
        showStandardModes: String,
        revertBannerFormat: String,
        keepButton: String,
        revertNowButton: String,
        rotationLabel: String = "Screen rotation",
        virtualActivationModeLabel: String = "Virtual Display Mode",
        virtualHiDPILabel: String = "HiDPI (Retina 2× Scaling)",
        virtualRefreshRateLabel: String = "Virtual Refresh Rate",
        virtualSleepProtectLabel: String = "Disconnect on Sleep & Reconnect on Wake",
        virtualHiDPIMirrorLabel: String = "Crisp HiDPI Mirroring",
        tailscaleDisplaySectionTitle: String = "Remote Desktop & Secondary Monitor (Tailscale · Wi-Fi · USB)",
        tailscaleDisplayConnectionModeLabel: String = "Connection Transport",
        tailscaleDisplayModeLabel: String = "Display Mode",
        tailscaleDisplayOrientationLabel: String = "Orientation",
        tailscaleDisplayPresetLabel: String = "Device / Resolution Preset",
        tailscaleDisplayPlacementLabel: String = "Monitor Position",
        tailscaleDisplayQualityLabel: String = "Stream Quality",
        tailscaleDisplayRemoteInputLabel: String = "Allow Remote Control (Mouse, Keyboard, Touch & Stylus)",
        tailscaleDisplayUSBAutoConnectLabel: String = "Auto-Connect Android Tablet over USB",
        tailscaleRemoteHTTPSLabel: String = "Tailscale HTTPS (Hardware 60–120fps H.264)",
        tailscaleRemoteAudioLabel: String = "Stream Mac System Audio",
        tailscaleRemoteClipboardLabel: String = "Bidirectional Clipboard Sync",
        tailscaleRemoteWOLLabel: String = "Wake-on-LAN (Wake Sleeping Devices)"
    ) {
        self.pageTitle = pageTitle
        self.hubDescription = hubDescription
        self.refreshButton = refreshButton
        self.noDisplays = noDisplays
        self.builtInTag = builtInTag
        self.externalTag = externalTag
        self.virtualTag = virtualTag
        self.hiDPILabel = hiDPILabel
        self.standardLabel = standardLabel
        self.refreshRateLabel = refreshRateLabel
        self.resolutionLabel = resolutionLabel
        self.showStandardModes = showStandardModes
        self.revertBannerFormat = revertBannerFormat
        self.keepButton = keepButton
        self.revertNowButton = revertNowButton
        self.rotationLabel = rotationLabel
        self.virtualActivationModeLabel = virtualActivationModeLabel
        self.virtualHiDPILabel = virtualHiDPILabel
        self.virtualRefreshRateLabel = virtualRefreshRateLabel
        self.virtualSleepProtectLabel = virtualSleepProtectLabel
        self.virtualHiDPIMirrorLabel = virtualHiDPIMirrorLabel
        self.tailscaleDisplaySectionTitle = tailscaleDisplaySectionTitle
        self.tailscaleDisplayConnectionModeLabel = tailscaleDisplayConnectionModeLabel
        self.tailscaleDisplayModeLabel = tailscaleDisplayModeLabel
        self.tailscaleDisplayOrientationLabel = tailscaleDisplayOrientationLabel
        self.tailscaleDisplayPresetLabel = tailscaleDisplayPresetLabel
        self.tailscaleDisplayPlacementLabel = tailscaleDisplayPlacementLabel
        self.tailscaleDisplayQualityLabel = tailscaleDisplayQualityLabel
        self.tailscaleDisplayRemoteInputLabel = tailscaleDisplayRemoteInputLabel
        self.tailscaleDisplayUSBAutoConnectLabel = tailscaleDisplayUSBAutoConnectLabel
        self.tailscaleRemoteHTTPSLabel = tailscaleRemoteHTTPSLabel
        self.tailscaleRemoteAudioLabel = tailscaleRemoteAudioLabel
        self.tailscaleRemoteClipboardLabel = tailscaleRemoteClipboardLabel
        self.tailscaleRemoteWOLLabel = tailscaleRemoteWOLLabel
    }
}

extension FeatureStrings {
    static func displayMode(_ language: AppLanguage) -> DisplayModeStrings {
        switch language {
        case .ko:
            return DisplayModeStrings(
                pageTitle: "디스플레이 해상도 · HiDPI",
                hubDescription: "내장 및 외장 모니터의 HiDPI 스케일링, 해상도, 주사율(Hz)을 빠르게 전환합니다. 15초 자동 복구 안전장치를 지원합니다.",
                refreshButton: "새로고침",
                noDisplays: "활성 디스플레이를 찾지 못했습니다.",
                builtInTag: "내장",
                externalTag: "외장",
                virtualTag: "가상",
                hiDPILabel: "HiDPI",
                standardLabel: "일반",
                refreshRateLabel: "주사율",
                resolutionLabel: "해상도",
                showStandardModes: "비-HiDPI(일반) 해상도도 표시",
                revertBannerFormat: "새 디스플레이 설정을 유지할까요? %d초 후 자동으로 이전 해상도로 복구됩니다.",
                keepButton: "유지",
                revertNowButton: "지금 복구",
                rotationLabel: "화면 회전",
                virtualActivationModeLabel: "가상 디스플레이 동작 방식",
                virtualHiDPILabel: "HiDPI (Retina 2× 선명하게)",
                virtualRefreshRateLabel: "가상 디스플레이 주사율",
                virtualSleepProtectLabel: "잠자기 시 자동 분리 · 깨어나면 재연결",
                virtualHiDPIMirrorLabel: "선명한 HiDPI 미러링",
                tailscaleDisplaySectionTitle: "원격 데스크톱 · 보조 모니터 (Tailscale · Wi-Fi · USB)",
                tailscaleDisplayConnectionModeLabel: "연결 방식",
                tailscaleDisplayModeLabel: "화면 모드",
                tailscaleDisplayOrientationLabel: "화면 방향",
                tailscaleDisplayPresetLabel: "기기 · 해상도 프리셋",
                tailscaleDisplayPlacementLabel: "보조 모니터 배치 위치",
                tailscaleDisplayQualityLabel: "전송 화질 · 프레임",
                tailscaleDisplayRemoteInputLabel: "원격 제어 허용 (마우스 · 키보드 · 터치 · 펜)",
                tailscaleDisplayUSBAutoConnectLabel: "USB 태블릿 연결 시 자동 시작",
                tailscaleRemoteHTTPSLabel: "Tailscale HTTPS 자동 암호화 (하드웨어 H.264)",
                tailscaleRemoteAudioLabel: "Mac 시스템 오디오 함께 전송",
                tailscaleRemoteClipboardLabel: "양방향 클립보드 동기화",
                tailscaleRemoteWOLLabel: "Wake-on-LAN (잠든 기기 원격 깨우기)"
            )
        case .ja:
            return DisplayModeStrings(
                pageTitle: "ディスプレイ解像度・HiDPI",
                hubDescription: "内蔵および外部ディスプレイの HiDPI スケーリング、解像度、リフレッシュレートを素早く切り替えます（15秒自動復元付き）。",
                refreshButton: "更新",
                noDisplays: "アクティブなディスプレイが見つかりません。",
                builtInTag: "内蔵",
                externalTag: "外部",
                hiDPILabel: "HiDPI",
                standardLabel: "標準",
                refreshRateLabel: "リフレッシュレート",
                resolutionLabel: "解像度",
                showStandardModes: "標準（非HiDPI）解像度も表示",
                revertBannerFormat: "新しいディスプレイ設定を維持しますか？ %d秒後に自動復元されます。",
                keepButton: "維持",
                revertNowButton: "今すぐ復元"
            )
        case .zhHans:
            return DisplayModeStrings(
                pageTitle: "显示器分辨率与 HiDPI",
                hubDescription: "快速切换内置与外接显示器的 HiDPI 缩放、分辨率和刷新率，支持 15 秒自动恢复安全保护。",
                refreshButton: "刷新",
                noDisplays: "未检测到活动显示器。",
                builtInTag: "内置",
                externalTag: "外接",
                hiDPILabel: "HiDPI",
                standardLabel: "标准",
                refreshRateLabel: "刷新率",
                resolutionLabel: "分辨率",
                showStandardModes: "同时显示非 HiDPI 标准分辨率",
                revertBannerFormat: "保留新的显示设置？%d 秒后将自动恢复原分辨率。",
                keepButton: "保留",
                revertNowButton: "立即恢复"
            )
        case .zhTW, .zhHK:
            return DisplayModeStrings(
                pageTitle: "顯示器解析度與 HiDPI",
                hubDescription: "快速切換內建與外接顯示器的 HiDPI 縮放、解析度與更新率，支援 15 秒自動還原安全保護。",
                refreshButton: "重新整理",
                noDisplays: "未偵測到作用中的顯示器。",
                builtInTag: "內建",
                externalTag: "外接",
                hiDPILabel: "HiDPI",
                standardLabel: "標準",
                refreshRateLabel: "更新率",
                resolutionLabel: "解析度",
                showStandardModes: "同時顯示非 HiDPI 標準解析度",
                revertBannerFormat: "保留新的顯示設定？%d 秒後將自動還原原解析度。",
                keepButton: "保留",
                revertNowButton: "立即還原"
            )
        case .de:
            return DisplayModeStrings(
                pageTitle: "Auflösung & HiDPI",
                hubDescription: "HiDPI-Skalierung, Auflösung und Bildwiederholrate für interne und externe Displays schnell wechseln – mit 15-s-Rückfallschutz.",
                refreshButton: "Aktualisieren",
                noDisplays: "Keine aktiven Displays gefunden.",
                builtInTag: "Intern",
                externalTag: "Extern",
                hiDPILabel: "HiDPI",
                standardLabel: "Standard",
                refreshRateLabel: "Bildwiederholrate",
                resolutionLabel: "Auflösung",
                showStandardModes: "Auch Nicht-HiDPI-Modi anzeigen",
                revertBannerFormat: "Neue Anzeigeeinstellung behalten? Automatische Rückkehr in %d s.",
                keepButton: "Behalten",
                revertNowButton: "Zurücksetzen"
            )
        case .fr:
            return DisplayModeStrings(
                pageTitle: "Résolution et HiDPI",
                hubDescription: "Changez rapidement l’échelle HiDPI, la résolution et la fréquence des écrans internes et externes avec retour auto en 15 s.",
                refreshButton: "Actualiser",
                noDisplays: "Aucun écran actif détecté.",
                builtInTag: "Intégré",
                externalTag: "Externe",
                hiDPILabel: "HiDPI",
                standardLabel: "Standard",
                refreshRateLabel: "Fréquence",
                resolutionLabel: "Résolution",
                showStandardModes: "Afficher aussi les résolutions standard",
                revertBannerFormat: "Conserver ce mode ? Retour automatique dans %d s.",
                keepButton: "Conserver",
                revertNowButton: "Rétablir"
            )
        case .es:
            return DisplayModeStrings(
                pageTitle: "Resolución y HiDPI",
                hubDescription: "Cambia rápidamente escalado HiDPI, resolución y frecuencia en pantallas integradas y externas con reversión automática de 15 s.",
                refreshButton: "Actualizar",
                noDisplays: "No se encontraron pantallas activas.",
                builtInTag: "Integrada",
                externalTag: "Externa",
                hiDPILabel: "HiDPI",
                standardLabel: "Estándar",
                refreshRateLabel: "Frecuencia",
                resolutionLabel: "Resolución",
                showStandardModes: "Mostrar también modos estándar",
                revertBannerFormat: "¿Mantener esta resolución? Se revertirá automáticamente en %d s.",
                keepButton: "Mantener",
                revertNowButton: "Revertir ahora"
            )
        case .ptBR:
            return DisplayModeStrings(
                pageTitle: "Resolução e HiDPI",
                hubDescription: "Alterne rapidamente escala HiDPI, resolução e taxa de atualização em monitores internos e externos com reversão automática de 15 s.",
                refreshButton: "Atualizar",
                noDisplays: "Nenhum monitor ativo encontrado.",
                builtInTag: "Integrado",
                externalTag: "Externo",
                hiDPILabel: "HiDPI",
                standardLabel: "Padrão",
                refreshRateLabel: "Taxa de atualização",
                resolutionLabel: "Resolução",
                showStandardModes: "Mostrar também modos padrão",
                revertBannerFormat: "Manter nova resolução? Reversão automática em %d s.",
                keepButton: "Manter",
                revertNowButton: "Reverter agora"
            )
        case .it:
            return DisplayModeStrings(
                pageTitle: "Risoluzione e HiDPI",
                hubDescription: "Cambia rapidamente scala HiDPI, risoluzione e frequenza per display interni ed esterni con ripristino automatico in 15 s.",
                refreshButton: "Aggiorna",
                noDisplays: "Nessun display attivo trovato.",
                builtInTag: "Integrato",
                externalTag: "Esterno",
                hiDPILabel: "HiDPI",
                standardLabel: "Standard",
                refreshRateLabel: "Frequenza",
                resolutionLabel: "Risoluzione",
                showStandardModes: "Mostra anche risoluzioni standard",
                revertBannerFormat: "Mantenere questa risoluzione? Ripristino automatico tra %d s.",
                keepButton: "Mantieni",
                revertNowButton: "Ripristina"
            )
        case .ru:
            return DisplayModeStrings(
                pageTitle: "Разрешение и HiDPI",
                hubDescription: "Быстрое переключение HiDPI, разрешения и частоты обновления для встроенных и внешних мониторов с автооткатом за 15 с.",
                refreshButton: "Обновить",
                noDisplays: "Активные дисплеи не найдены.",
                builtInTag: "Встроенный",
                externalTag: "Внешний",
                hiDPILabel: "HiDPI",
                standardLabel: "Обычный",
                refreshRateLabel: "Частота",
                resolutionLabel: "Разрешение",
                showStandardModes: "Показывать обычные (не HiDPI) режимы",
                revertBannerFormat: "Сохранить режим дисплея? Автовозврат через %d с.",
                keepButton: "Сохранить",
                revertNowButton: "Вернуть"
            )
        case .uk:
            return DisplayModeStrings(
                pageTitle: "Роздільна здатність і HiDPI",
                hubDescription: "Швидке перемикання HiDPI, роздільної здатності та частоти оновлення для моніторів з автовідкатом за 15 с.",
                refreshButton: "Оновити",
                noDisplays: "Активних дисплеїв не знайдено.",
                builtInTag: "Вбудований",
                externalTag: "Зовнішній",
                hiDPILabel: "HiDPI",
                standardLabel: "Звичайний",
                refreshRateLabel: "Частота",
                resolutionLabel: "Роздільна здатність",
                showStandardModes: "Показувати звичайні (не HiDPI) режими",
                revertBannerFormat: "Зберегти режим дисплея? Автоповернення через %d с.",
                keepButton: "Зберегти",
                revertNowButton: "Повернути"
            )
        case .tr:
            return DisplayModeStrings(
                pageTitle: "Çözünürlük ve HiDPI",
                hubDescription: "Dahili ve harici ekranlarda HiDPI ölçekleme, çözünürlük ve yenileme hızını 15 sn otomatik geri alma güvencesiyle değiştirin.",
                refreshButton: "Yenile",
                noDisplays: "Etkin ekran bulunamadı.",
                builtInTag: "Dahili",
                externalTag: "Harici",
                hiDPILabel: "HiDPI",
                standardLabel: "Standart",
                refreshRateLabel: "Yenileme Hızı",
                resolutionLabel: "Çözünürlük",
                showStandardModes: "HiDPI olmayan standart modları da göster",
                revertBannerFormat: "Yeni ekran ayarı korunsun mu? %d sn içinde otomatik geri alınır.",
                keepButton: "Koru",
                revertNowButton: "Şimdi Geri Al"
            )
        case .sk:
            return DisplayModeStrings(
                pageTitle: "Rozlíšenie a HiDPI",
                hubDescription: "Rýchle prepínanie HiDPI, rozlíšenia a obnovovacej frekvencie interných aj externých displejov s 15 s automatickým vrátením.",
                refreshButton: "Obnoviť",
                noDisplays: "Nenašli sa žiadne aktívne displeje.",
                builtInTag: "Interný",
                externalTag: "Externý",
                hiDPILabel: "HiDPI",
                standardLabel: "Štandardné",
                refreshRateLabel: "Frekvencia",
                resolutionLabel: "Rozlíšenie",
                showStandardModes: "Zobraziť aj štandardné (nie HiDPI) režimy",
                revertBannerFormat: "Ponechať toto nastavenie? Automatický návrat o %d s.",
                keepButton: "Ponechať",
                revertNowButton: "Vrátiť teraz"
            )
        case .enUS:
            return DisplayModeStrings(
                pageTitle: "Display Resolution & HiDPI",
                hubDescription: "Quickly switch HiDPI scaling, resolution, and refresh rate (Hz) on built-in and external displays with a 15-second auto-revert safety guard.",
                refreshButton: "Refresh",
                noDisplays: "No active displays found.",
                builtInTag: "Built-in",
                externalTag: "External",
                hiDPILabel: "HiDPI",
                standardLabel: "Standard",
                refreshRateLabel: "Refresh Rate",
                resolutionLabel: "Resolution",
                showStandardModes: "Also show non-HiDPI standard resolutions",
                revertBannerFormat: "Keep this display mode? Automatically reverting in %d s.",
                keepButton: "Keep",
                revertNowButton: "Revert Now"
            )
        }
    }
}
