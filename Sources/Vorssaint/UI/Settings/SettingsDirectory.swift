// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Only values that change which controls exist belong in the search cache key.
struct SettingsSearchState: Equatable {
    struct Hardware: Equatable {
        let battery, notchedDisplay, plainDisplay, keyboardLight, bluetoothSleep, brightnessOSD: Bool
    }

    let hardware: Hardware
    let bars, batteryRest, capsule, customSize, minimalMascot, groupsMinimizedWindows: Bool
    private let switches: Set<String>

    init(defaults: UserDefaults, hardware: Hardware) {
        self.hardware = hardware
        bars = defaults.string(forKey: DefaultsKey.menuBarMetricAppearance) == "bars"
        batteryRest = defaults.string(forKey: DefaultsKey.notchIdleContent) == NotchIdleContent.battery.rawValue
        capsule = defaults.string(forKey: DefaultsKey.notchSilhouette) != NotchSilhouette.notch.rawValue
        customSize = defaults.string(forKey: DefaultsKey.notchSize) == NotchSize.custom.rawValue
        minimalMascot = (NotchMascotStyle(rawValue: defaults.string(forKey: DefaultsKey.notchMascotStyle) ?? "")
            ?? .minimal) == .minimal
        groupsMinimizedWindows = (defaults.string(forKey: DefaultsKey.switcherMinimizedPlacement)
            ?? WindowSwitchMinimizedPlacement.normal.rawValue) != WindowSwitchMinimizedPlacement.normal.rawValue
        switches = Set([
            DefaultsKey.clamshellPreferred, DefaultsKey.keepAwakeMouseJiggleEnabled, DefaultsKey.brightnessControlEnabled,
            DefaultsKey.displayVolumeEnabled, DefaultsKey.displayVolumeKeysEnabled,
            DefaultsKey.bluetoothSleepEnabled, DefaultsKey.dockPreviewEnabled, DefaultsKey.switcherSimpleMode,
            DefaultsKey.switcherIconRowMode, DefaultsKey.notchLyricsEnabled, DefaultsKey.notchShelf,
            DefaultsKey.notchClipboardWindow, DefaultsKey.notchLowBatteryTint, DefaultsKey.notchLowBatteryEarly,
            DefaultsKey.notchHideInFullscreen, DefaultsKey.notchHoverInFullscreen, DefaultsKey.notchOpenOnHover,
            DefaultsKey.notchHideUntilHover, DefaultsKey.notchHoverExpands, DefaultsKey.notchAgentsClaude,
            DefaultsKey.notchAgentsLiveActivity, DefaultsKey.notchAgentsFinishAlert, DefaultsKey.notchAgentsLimitAlert,
            DefaultsKey.notchCommandBar, DefaultsKey.notchMascotVisits, DefaultsKey.monitorAlertCPU,
            DefaultsKey.monitorAlertCPUTemperature, DefaultsKey.monitorAlertDisk,
            DefaultsKey.monitorAlertBattery, DefaultsKey.monitorAlertBatteryTemperature,
        ].filter { defaults.bool(forKey: $0) })
    }

    func on(_ key: String) -> Bool { switches.contains(key) }
}

extension SettingsSearchState {
    static var current: Self {
        Self(defaults: .standard, hardware: Hardware(
            battery: PowerSampler.hasInternalBattery, notchedDisplay: NotchSupport.hasNotchedDisplay,
            plainDisplay: NotchSupport.hasDisplayWithoutNotch, keyboardLight: BrightnessService.keyboardLightIsSupported,
            bluetoothSleep: BluetoothSleepService.isSupported,
            brightnessOSD: AppFeature.brightness.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.brightnessControlEnabled)
                && BrightnessService.shared.brightnessOSDSupported))
    }
}

/// One Settings page as the sidebar and the command bar present it.
struct SettingsDirectoryItem: Identifiable {
    let page: SettingsPage
    let title: String
    let icon: String
    let terms: [SettingsSearchTerms]
    var id: SettingsPage { page }

    init(page: SettingsPage, title: String, icon: String,
         keywords: [String] = [],
         featureKeywords: [(feature: AppFeature, titles: [String])] = [],
         terms: [SettingsSearchTerms] = []) {
        self.page = page
        self.title = title
        self.icon = icon
        self.terms = [SettingsSearchTerms(keywords)]
            + featureKeywords.map { SettingsSearchTerms($0.titles, feature: $0.feature) } + terms
    }
}

/// The single map of the Settings window: sections, pages, icons and search
/// keywords. The sidebar draws its tool list from these pages; the command bar
/// searches them. One list, so a page added here is findable everywhere.
enum SettingsDirectory {
    /// Shared pages whose tools cover the page without a separate overview row.
    private static let toolOnlyPages: Set<SettingsPage> = [
        .energy, .mouse, .switcher, .dock, .clipboard, .cutPaste, .quickTools, .screenshot,
    ]

    /// Keep the directory's destinations, but show the most useful groups
    /// first and separate everyday controls from the longer tool list.
    static func sidebarSections(_ s: Strings,
                                language: AppLanguage,
                                superKeySource: SuperKeySource = SuperKeyService.shared.source,
                                isAvailable: (AppFeature) -> Bool) -> [SettingsSidebarSection] {
        let hub = FeatureStrings.hub(language)
        let grouped: [SettingsSidebarSection] = sections(
            s, language: language, superKeySource: superKeySource,
            state: .current
        ).enumerated().compactMap { index, section -> SettingsSidebarSection? in
                let items = section.items.flatMap { pageItem -> [SettingsSidebarItem] in
                    var rows = SettingsSidebarSupport.items(
                        page: pageItem.page, title: pageItem.title, icon: pageItem.icon,
                        preferredFeatures: pageItem.terms.compactMap(\.feature),
                        includePage: !toolOnlyPages.contains(pageItem.page),
                        isAvailable: isAvailable) { feature in
                            if feature == .clipboardHistory {
                                return FeatureStrings.commandBar(language).sourceClipboard
                            }
                            return feature.hubTitle(s, hub: hub, language: language)
                        }
                    if pageItem.page == .screenshot {
                        rows = SettingsSidebarSupport.screenshotRows(rows, language: language)
                    }
                    if pageItem.page == .general {
                        rows.insert(SettingsSidebarItem(
                            id: .setting(.panelConfiguration),
                            destination: FeatureSettingsDestination(
                                .general, sectionAnchor: .panelConfiguration),
                            title: s.menuBarSection, icon: "menubar.rectangle"), at: 1)
                    }
                    if pageItem.page == .shortcuts, isAvailable(.brightness),
                       BrightnessService.keyboardLightIsSupported {
                        let destination = FeatureSettingsDestination(
                            .shortcuts, sectionAnchor: .keyboardBrightnessShortcuts)
                        rows.append(SettingsSidebarItem(
                            id: .setting(.keyboardBrightnessShortcuts), destination: destination,
                            title: FeatureStrings.brightness(language).keyboardLight,
                            icon: "keyboard"))
                    }
                    return rows
                }
                guard !items.isEmpty else { return nil }
                return SettingsSidebarSection(id: index, title: section.title, items: items)
            }
        guard let essentials = grouped.first(where: { $0.id == 0 }) else { return grouped }
        let categories = FeatureStrings.settingsCategories(language)
        // Monitor keeps its tool rows, such as Fan Control, beside it.
        let core = essentials.items.filter { item in
            switch item.id {
            case .page(.general), .page(.features),
                 .setting(.panelConfiguration): return true
            default: return item.destination.page == .monitor
            }
        }
        // The companion lives in the island, and its settings in a tab of the
        // island's page rather than a row of their own.
        let islandPages: Set<SettingsSidebarItem.ID> = [.page(.notch)]
        let island = grouped.first(where: { $0.id == 4 })?.items.filter {
            islandPages.contains($0.id)
        } ?? []
        let sound: [SettingsSidebarItem] = essentials.items.filter { item in
            item.destination.page == .general
                && item.destination.sectionAnchor != nil
                && item.destination.sectionAnchor != .panelConfiguration
        }
        let energy: [SettingsSidebarItem] = essentials.items.filter {
            $0.destination.page == .energy
        }
        func rows(_ id: Int) -> [SettingsSidebarItem] {
            grouped.first(where: { $0.id == id })?.items ?? []
        }
        let byGroup = SettingsSidebarSupport.featureGroupRows(
            windowsControls: rows(1), utilities: rows(4).filter {
                !islandPages.contains($0.id) && $0.id != .page(.notchMascot)
            })
        let featured = [
            SettingsSidebarSection(id: 0, title: categories.essentials,
                                   items: Array(core.prefix(3)) + island + Array(core.dropFirst(3))),
            SettingsSidebarSection(id: 4, title: categories.utilities, items: byGroup.utilities),
            SettingsSidebarSection(id: 6, title: hub.groupSound, items: sound + byGroup.sound),
            SettingsSidebarSection(id: 7, title: hub.groupEnergyDisplay, items: energy),
            SettingsSidebarSection(id: 1, title: hub.groupWindowsDock, items: byGroup.windowsDock),
            SettingsSidebarSection(id: 8, title: hub.groupMouseKeyboard, items: byGroup.mouseKeyboard),
            SettingsSidebarSection(id: 2, title: categories.files, items: rows(2) + byGroup.files),
        ]
        let remaining = grouped.filter { ![0, 1, 2, 4].contains($0.id) }
        return [featured[0]] + featured.dropFirst().filter { !$0.items.isEmpty } + remaining
    }

    static func sidebarItems(_ s: Strings,
                             language: AppLanguage,
                             superKeySource: SuperKeySource = SuperKeyService.shared.source,
                             isAvailable: (AppFeature) -> Bool) -> [SettingsSidebarItem] {
        sidebarSections(s, language: language, superKeySource: superKeySource,
                        isAvailable: isAvailable).flatMap(\.items)
    }

    /// Destination-aware rows for focused Settings and Command Bar search.
    static func searchItems(_ s: Strings,
                            language: AppLanguage,
                             superKeySource: SuperKeySource = SuperKeyService.shared.source,
                             state: SettingsSearchState = .current) -> [SettingsSearchItem] {
        let pageItems = sections(s, language: language, superKeySource: superKeySource,
                                 state: state)
            .flatMap(\.items).map { item in
                SettingsSearchItem(id: .page(item.page),
                                   destination: FeatureSettingsDestination(item.page),
                                   title: item.title,
                                   icon: item.icon,
                                   terms: item.terms)
            }
        let hub = FeatureStrings.hub(language)
        let enHub = FeatureStrings.hub(.enUS)
        let koHub = FeatureStrings.hub(.ko)
        let featureItems = SettingsSearchSupport.featureItems(
            language: language,
            title: { feature in
                feature.hubTitle(s, hub: hub, language: language)
            },
            discoveryKeywords: { feature in
                FeatureDiscoverySupport.discoveryKeywords(for: feature, language: language) + [
                    feature.hubTitle(.enUS, hub: enHub, language: .enUS),
                    feature.hubTitle(.ko, hub: koHub, language: .ko),
                ]
            })
        var items = SettingsSearchSupport.combinedItems(pageItems: pageItems,
                                                        featureItems: featureItems)
        let finderContextMenu = FeatureStrings.finderContextMenu(language)
        items.append(SettingsSearchItem(
            id: .setting(.finderContextMenu),
            destination: FeatureSettingsDestination(
                .cutPaste, sectionAnchor: .finderContextMenu),
            title: finderContextMenu.sectionTitle,
            icon: "filemenu.and.selection",
            keywords: [
                finderContextMenu.enableLabel,
                finderContextMenu.flattenSubmenuLabel,
                finderContextMenu.showCopyPathLabel,
                finderContextMenu.topLevelCopyPathLabel,
                finderContextMenu.showArchiveToolsLabel,
                finderContextMenu.showShelfLabel,
                finderContextMenu.showFileShareLabel,
                finderContextMenu.showQuickConvertLabel,
                finderContextMenu.showFileConverterLabel,
                finderContextMenu.showPDFToolsLabel,
                finderContextMenu.showMediaToolsLabel,
                finderContextMenu.showImageOCRLabel,
                finderContextMenu.showAppUninstallerLabel,
            ],
            discoveryKeywords: FeatureDiscoverySupport.finderContextMenuDiscoveryKeywords,
            feature: .finderCutPaste))
        items.append(SettingsSearchItem(
            id: .setting(.panelConfiguration),
            destination: FeatureSettingsDestination(
                .general, sectionAnchor: .panelConfiguration),
            title: s.menuBarSection, icon: "menubar.rectangle",
            keywords: [s.showMenuBarIcon, FeatureStrings.generalSettings(language).menuBarIconTitle,
                       FeatureStrings.generalSettings(language).iconMissingTitle, "SF Symbols"]))
        items.append(SettingsSearchSupport.scrollingScreenshotItem(language: language))
        let alerts = FeatureStrings.monitorAlerts(language)
        items.append(SettingsSearchItem(
            id: .setting(.monitorAlerts), destination: FeatureSettingsDestination(.monitor, sectionAnchor: .monitorAlerts),
            title: alerts.section, icon: "bell", keywords: [alerts.cooldown], terms: [
                .init([alerts.cpu, alerts.cpuTemperature], feature: .monitorCPU),
                .init([alerts.cpuThreshold], feature: .monitorCPU, when: state.on(DefaultsKey.monitorAlertCPU)),
                .init([alerts.cpuTemperatureThreshold], feature: .monitorCPU, when: state.on(DefaultsKey.monitorAlertCPUTemperature)),
                .init([alerts.memory], feature: .monitorMemory),
                .init([alerts.disk], feature: .monitorDisk),
                .init([alerts.diskThreshold], feature: .monitorDisk, when: state.on(DefaultsKey.monitorAlertDisk)),
                .init([alerts.battery, alerts.batteryTemperature], feature: .monitorPower, when: state.hardware.battery),
                .init([alerts.batteryThreshold], feature: .monitorPower,
                      when: state.hardware.battery && state.on(DefaultsKey.monitorAlertBattery)),
                .init([alerts.batteryTemperatureThreshold], feature: .monitorPower,
                      when: state.hardware.battery && state.on(DefaultsKey.monitorAlertBatteryTemperature)),
            ]))
        if state.hardware.keyboardLight {
            items.append(SettingsSearchSupport.keyboardBrightnessShortcutItem(language: language))
        }
        return items
    }

    static func sections(_ s: Strings,
                         language: AppLanguage,
                         superKeySource: SuperKeySource = SuperKeyService.shared.source,
                         state: SettingsSearchState)
        -> [(title: String, items: [SettingsDirectoryItem])] {
        let categories = FeatureStrings.settingsCategories(language)
        let quitProtection = FeatureStrings.quitProtection(language)
        let batteryLimit = FeatureStrings.batteryLimit(language)
        let menuBarOrganizer = FeatureStrings.menuBarOrganizer(language)
        let tailIME = FeatureStrings.tailIME(language)
        let displayMode = FeatureStrings.displayMode(language)
        let bluetoothAudio = FeatureStrings.bluetoothAudio(language)
        let tailscaleQuick = FeatureStrings.tailscaleQuick(language)
        let tailscaleFileShare = FeatureStrings.tailscaleFileShare(language)
        let cloudDriveMount = FeatureStrings.cloudDriveMount(language)
        let qrCodeGenerator = FeatureStrings.qrCodeGenerator(language)
        let youtubeDownloader = FeatureStrings.youtubeDownloader(language)
        let pdfFileTools = FeatureStrings.pdfFileTools(language)
        let pdfChapterSplit = FeatureStrings.pdfChapterSplit(language)
        let aiTokenBar = FeatureStrings.aiTokenBar(language)
        let worldRadio = FeatureStrings.worldRadio(language)
        let aiPlaylistDJ = FeatureStrings.aiPlaylistDJ(language)
        let winampPlayer = FeatureStrings.winampPlayer(language)
        let skyObservatory = FeatureStrings.skyObservatory(language)
        let voiceDictation = FeatureStrings.voiceDictation(language)
        let presentationTools = FeatureStrings.presentationTools(language)
        let appLock = FeatureStrings.appLock(language)
        let deskHub = FeatureStrings.deskHub(language)
        let wifiOptimizer = FeatureStrings.wifiOptimizer(language)
        let devCache = FeatureStrings.devCache(language)
        let keyboardMapper = FeatureStrings.keyboardMapper(language)
        let brightness = FeatureStrings.brightness(language)
        let bluetooth = FeatureStrings.bluetoothSleep(language)
        let barStyle = FeatureStrings.menuBarAppearance(language)
        let previews = FeatureStrings.windowPreviewExclusions(language)
        let notch = FeatureStrings.notch(language)
        let notchEditor = FeatureStrings.notchEditor(language)
        let notchMusic = FeatureStrings.notchMusicExtras(language)
        let notchCalendar = FeatureStrings.notchCalendar(language)
        let notchAgents = FeatureStrings.notchAgents(language)
        let notchLowBattery = NotchLowBatteryStrings.localized(language)
        var liquidGlass: [String] = []
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            liquidGlass = [FeatureStrings.appearance(language).liquidGlass,
                           FeatureStrings.generalSettings(language).liquidGlassOtherWindows]
        }
#endif
        let mascot = FeatureStrings.notchMascot(language)
        let activities = FeatureStrings.notchActivities(language)
        let lockScreen = FeatureStrings.notchLockScreen(language)
        let hover = state.on(DefaultsKey.notchOpenOnHover)
        let hideFullscreen = state.on(DefaultsKey.notchHideInFullscreen)
        let hoverDelay = hover || (hideFullscreen && state.on(DefaultsKey.notchHoverInFullscreen))
        let batteryRest = state.hardware.battery && state.batteryRest
        let tintedBattery = batteryRest && state.on(DefaultsKey.notchLowBatteryTint)
        let islandTerms: [SettingsSearchTerms] = [
            .init([notchEditor.layout, notch.size, notch.translucentBackground, notch.showOutline], notch: .layout),
            .init([notch.width, notch.maximumHeight], notch: .layout, when: state.customSize),
            .init([notch.cameraFit, notch.hideMenuBarGap, notch.width, notch.height],
                  notch: .layout, when: state.hardware.notchedDisplay),
            .init([notch.withoutNotch], notch: .layout, when: state.hardware.plainDisplay),
            .init([notch.capsuleFit, notch.width, notch.height, notch.fromTop],
                  notch: .layout, when: state.hardware.plainDisplay && state.capsule),
            .init([activities.keepAwakeActivity], notch: .module(.controls)),
            .init([notch.playingMusic, notchMusic.includeOtherPlayers, notchMusic.showVolume, notchMusic.preferredPlayer,
                   notchMusic.enableLyrics, notchMusic.browserCovers, notchMusic.enableQueue, notchMusic.liveEqualizer,
                   "music"], notch: .module(.music)),
            .init([notchMusic.online], feature: .notchLyrics, notch: .module(.music), when: state.on(DefaultsKey.notchLyricsEnabled)),
            .init([notchCalendar.countdown, notchCalendar.countdownLead, notchCalendar.timeLeft, notchCalendar.weekNumbers],
                  feature: .notchCalendar, notch: .module(.calendar)),
            .init([FeatureStrings.notchNotifications(language).hideSystemBanner], feature: .notchNotifications, notch: .module(.notifications)),
            .init([activities.soundEnabled, activities.hideTimerCountdown], feature: .notchTimer, notch: .module(.timer)),
            .init([notch.dragReveal], feature: .shelf, notch: .module(.files), when: state.on(DefaultsKey.notchShelf)),
            .init([notch.clipboardActivity, "clipboard"], feature: .clipboardHistory, notch: .module(.clipboard)),
            .init([FeatureStrings.notchClipboardSize(language).entrySize], feature: .clipboardHistory,
                  notch: .module(.clipboard), when: state.on(DefaultsKey.notchClipboardWindow)),
            .init(["camera"], feature: .cameraPreview, notch: .module(.camera)),
            .init([notchAgents.title, "Claude", "Codex", "OpenCode", "GitHub Copilot", "Cursor", "AI", "tokens", notchAgents.resetsCard,
                   notchAgents.limitsAs, notchAgents.limitFocus, notchAgents.liveActivity, notchAgents.finishAlert,
                   notchAgents.limitAlert, notchAgents.budget, notchAgents.priceUpdates], feature: .notchAgents, notch: .module(.agents)),
            .init([notchAgents.readout], feature: .notchAgents, notch: .module(.agents), when: state.on(DefaultsKey.notchAgentsLiveActivity)),
            .init([notchAgents.finishAfter], feature: .notchAgents, notch: .module(.agents), when: state.on(DefaultsKey.notchAgentsFinishAlert)),
            .init([notchAgents.limitAt], feature: .notchAgents, notch: .module(.agents), when: state.on(DefaultsKey.notchAgentsLimitAlert)),
            .init([FeatureStrings.claudeAccount(language).title], feature: .notchAgents,
                  notch: .module(.agents), when: state.on(DefaultsKey.notchAgentsClaude)),
            .init([notchEditor.activity, notchEditor.resting, notch.coverMenus, notchEditor.feedback, notch.inputSource,
                   notch.newTrack, lockScreen.title, lockScreen.sounds, lockScreen.show], notch: .activity),
            .init([notchLowBattery.title], feature: .monitorPower, notch: .activity, when: batteryRest),
            .init([notchLowBattery.threshold, notchLowBattery.early, notchLowBattery.menuBar],
                  feature: .monitorPower, notch: .activity, when: tintedBattery),
            .init([notchLowBattery.earlyThreshold], feature: .monitorPower, notch: .activity,
                  when: tintedBattery && state.on(DefaultsKey.notchLowBatteryEarly)),
            .init([notchEditor.behavior, notchEditor.opening, s.quickToolShortcutToggle,
                   FeatureStrings.notchGestures(language).title, notch.hapticFeedback, notchEditor.reopening,
                   notchEditor.openActivity, notch.display, notch.hideInFullscreen, notchEditor.destinations,
                   notch.panel, notch.tools, notch.files, notch.captures, notchEditor.privacy, notch.showInCaptures,
                   notchEditor.excludedAppsTitle, "exclude", "hide app", "표시 제외", "제외 앱",
                   notchEditor.hideMenuBarIcon], notch: .behavior),
            .init([notchEditor.hiddenShowsActivity], notch: .behavior, when: hover && state.on(DefaultsKey.notchHideUntilHover)),
            .init([notchEditor.activationTime], notch: .behavior, when: hoverDelay),
            .init([notchEditor.closeTime], notch: .behavior, when: hoverDelay && state.on(DefaultsKey.notchHoverExpands)),
            .init([notch.hoverInFullscreen], notch: .behavior, when: hideFullscreen),
        ] + [AppFeature.screenshot, .screenRecorder, .screenOCR, .colorPicker].map {
            SettingsSearchTerms([notch.captureActivity], feature: $0, notch: .module(.captures))
        }
        return [
            (categories.essentials, [
                SettingsDirectoryItem(page: .general, title: s.tabGeneral, icon: "gearshape",
                                       keywords: [s.launchAtLogin,
                                                  FeatureStrings.generalSettings(language).keepAliveTitle,
                                                  s.languageLabel,
                                                  FeatureStrings.appearance(language).label,
                                                  FeatureStrings.appearance(language).dark] + liquidGlass,
                                       // The first title of each feature places its sidebar row,
                                       // so these follow the sidebar's order.
                                       featureKeywords: [
                                        (.musicBlock, [s.musicBlockTitle, s.musicBlockSection,
                                                       FeatureStrings.musicBlock(language).modeLabel,
                                                       FeatureStrings.musicBlock(language).pauseToggle,
                                                       "Apple Music", "iTunes"]),
                                        (.mixer, [s.mixerSection]),
                                        (.soundOutputSwitcher, [s.soundOutputSwitcherTitle]),
                                        (.audioPriority, [s.audioPrioritySection]),
                                        (.keepAwake, [s.globalHotkeySection, s.hotkeyToggle]),
                                       ]),
                // Searching any feature name lands here even when the feature
                // is hidden, so the hub is always the way back.
                SettingsDirectoryItem(page: .features, title: FeatureStrings.hub(language).pageTitle,
                                       icon: "square.grid.2x2",
                                       featureKeywords: AppFeature.allCases.map {
                                        ($0, [$0.hubTitle(s, hub: FeatureStrings.hub(language), language: language)])
                                       }),
                SettingsDirectoryItem(page: .energy, title: s.tabEnergy, icon: "bolt.fill",
                                       featureKeywords: [
                                        (.keepAwake, [s.keepAwakeTitle, s.clamshellTitle,
                                                      s.defaultDurationLabel, s.showCountdown,
                                                      s.keepAwakeActiveIconLabel,
                                                      s.keepAwakeActiveIconCoffee,
                                                      s.keepAwakeActiveIconEye,
                                                      FeatureStrings.keepAwakeAutomation(language)
                                                        .externalDisplayToggle,
                                                      FeatureStrings.keepAwakeAutomation(language)
                                                        .powerToggle,
                                                      FeatureStrings.keepAwakeAutomation(language)
                                                        .pauseWhenLockedToggle,
                                                      FeatureStrings.keepAwakeDisplaySleep(language)
                                                        .allowDisplaySleep,
                                                      s.keepAwakeOptions, s.keepAwakeAutoStart,
                                                      s.keepAwakeRightClickToggle, s.keepAwakeMouseJiggle]),
                                        (.batteryLimit, [batteryLimit.pageTitle, batteryLimit.enable,
                                                         batteryLimit.targetLimit, batteryLimit.hysteresis,
                                                         batteryLimit.magsafeLED, batteryLimit.preventSleepWhileChargingTitle,
                                                         batteryLimit.heatProtectionTitle,
                                                         batteryLimit.scheduledTopUpTitle, "80%", "SMC", "MagSafe"]),
                                        (.brightness, [brightness.pageTitle, brightness.enable,
                                                       FeatureStrings.screenLockDimming(language).cardTitle,
                                                       FeatureStrings.screenLockDimming(language).autoLockToggle,
                                                       FeatureStrings.screenLockDimming(language).autoLockTimeoutLabel,
                                                       FeatureStrings.screenLockDimming(language).lockDimToggle,
                                                       FeatureStrings.screenLockDimming(language).lockDimDelayLabel,
                                                       FeatureStrings.screenLockDimming(language).restoreModeLabel,
                                                       FeatureStrings.screenLockDimming(language).restoreModeAuto,
                                                       FeatureStrings.screenLockDimming(language).restoreModeManual,
                                                       "화면 잠금", "자동 잠금", "밝기 0", "잠금 화면"]),
                                        (.extraBrightness, [s.extraBrightnessName]),
                                        (.bluetoothSleep, [bluetooth.pageTitle]),
                                       ], terms: [
                                        .init([s.dimScreenOnLidCloseTitle], feature: .keepAwake,
                                              when: state.on(DefaultsKey.clamshellPreferred)),
                                        .init([s.keepAwakeMouseJiggleInterval], feature: .keepAwake,
                                              when: state.on(DefaultsKey.keepAwakeMouseJiggleEnabled)),
                                        .init([s.batteryDisableBelow], feature: .keepAwake, when: state.hardware.battery),
                                        .init([brightness.keyStep, brightness.keyStepHalf, brightness.keyStepQuarter,
                                               brightness.keysToggle, brightness.displayBrightnessShortcuts, brightness.volumeToggle],
                                              feature: .brightness, when: state.on(DefaultsKey.brightnessControlEnabled)),
                                        .init([brightness.volumeKeysToggle], feature: .brightness,
                                              when: state.on(DefaultsKey.brightnessControlEnabled) && state.on(DefaultsKey.displayVolumeEnabled)),
                                        .init([brightness.speakersStep, brightness.speakersMinimum, brightness.speakersMaximum],
                                              feature: .brightness, when: state.on(DefaultsKey.brightnessControlEnabled)
                                                && state.on(DefaultsKey.displayVolumeEnabled) && state.on(DefaultsKey.displayVolumeKeysEnabled)),
                                        .init([brightness.osdToggle], feature: .brightness,
                                              when: state.hardware.brightnessOSD && state.on(DefaultsKey.brightnessControlEnabled)),
                                        .init([bluetooth.enable], feature: .bluetoothSleep, when: state.hardware.bluetoothSleep),
                                        .init([bluetooth.restoreToggle], feature: .bluetoothSleep,
                                              when: state.hardware.bluetoothSleep && state.on(DefaultsKey.bluetoothSleepEnabled)),
                                       ]),
                SettingsDirectoryItem(page: .monitor, title: s.tabMonitor, icon: "chart.line.uptrend.xyaxis",
                                       keywords: [s.menuBarSpacingLabel, s.menuBarHideIconToggle, barStyle.label,
                                                  barStyle.bars, barStyle.values, s.monitorSeparateMenuBarMetrics,
                                                  s.monitorIntervalLabel, s.temperatures, GraphScaleStrings.localized(language).title],
                                       featureKeywords: [
                                        (.monitorMemory, [s.monitorMemoryPressureDot, s.monitorMemoryMetricLabel]),
                                        (.monitorNetwork, [FeatureStrings.monitorLayout(language).networkSpeedUnit]),
                                        (.fanControl, [FeatureStrings.fanControl(language).menuBarTitle]),
                                       ], terms: [
                                        .init([s.monitorCombineTemperatures], when: !state.bars),
                                        .init([barStyle.customize, barStyle.normalColor, barStyle.mediumColor, barStyle.highColor,
                                               barStyle.mediumFrom, barStyle.highFrom], when: state.bars),
                                       ]),
            ]),
            (categories.windowsControls, [
                SettingsDirectoryItem(page: .mouse, title: s.tabMouse, icon: "computermouse",
                                       featureKeywords: [
                                        // The scrolling card shows while either of its features is on.
                                        (.scrollInverter, [s.invertMouseScroll, s.invertVerticalScroll,
                                                           s.invertHorizontalScroll, s.scrollSection]),
                                        (.scrollHorizontal, [s.scrollHorizontalName,
                                                            s.scrollHorizontalModifierLabel, s.scrollSection]),
                                        (.scrollZoom, [s.zoomSection, s.pinchZoom]),
                                        (.middleClick, [s.middleClickTapPicker, s.middleClickEnable]),
                                        (.focusFollowsMouse, [s.focusFollowsMouseName,
                                                              s.focusFollowsMouseDelay,
                                                              s.focusFollowsMouseRaise,
                                                              s.focusFollowsMouseWaitForStop]),
                                        (.smoothScroll, [s.smoothScrollName]),
                                        (.linearScroll, [s.linearScrollName, s.linearScrollLinesLabel]),
                                        (.scrollSpeed, [s.scrollSpeedName, s.scrollSpeedMultiplierLabel]),
                                        (.mouseAcceleration, [s.mouseAccelerationName]),
                                        (.mouseNavigation, [s.mouseNavigationEnable, s.mouseNavigationSection]),
                                        (.mouseButtonShortcuts,
                                         [FeatureStrings.mouseButtons(language).pageTitle,
                                          FeatureStrings.mouseButtons(language).sideWheelLeftName,
                                          FeatureStrings.mouseButtons(language).sideWheelRightName,
                                          FeatureStrings.mouseExceptions(language).listTitle,
                                          FeatureStrings.mouseButtons(language).enableLabel,
                                          FeatureStrings.mouseButtons(language).spacesEnableLabel]),
                                        (.mouseClickDebounce,
                                         [FeatureStrings.mouseClickDebounce(language).title,
                                          FeatureStrings.mouseClickDebounce(language).windowLabel,
                                          "debounce"]),
                                       ]),
                SettingsDirectoryItem(page: .switcher, title: s.tabSwitcher, icon: "rectangle.on.rectangle",
                                       featureKeywords: [
                                        (.switcher, [s.switcherEnable, s.switcherInstantSelection,
                                                     s.switcherIgnoreHoverSelection,
                                                     FeatureStrings.switcherShortcuts(language).allWindows,
                                                     s.switcherWindowlessApps,
                                                     s.switcherMaxColumns,
                                                     FeatureStrings.switcherAppRules(language).listTitle,
                                                     FeatureStrings.switcherAppRules(language)
                                                        .showWithoutWindows,
                                                     FeatureStrings.switcherAppRules(language).windowsOnly,
                                                     FeatureStrings.switcherAppRules(language).hidden,
                                                     s.switcherTakeOverSystemShortcuts, s.keepAwakeOptions,
                                                     s.switcherAppearanceDelay, s.switcherSearchPin,
                                                     s.switcherMergeTabs, s.switcherShowFullscreenWindows,
                                                     s.switcherMinimizedPlacementLabel,
                                                     s.switcherScreenPlacementLabel, s.switcherCurrentDisplayOnly,
                                                     s.switcherCurrentSpaceOnly,
                                                     previews.sectionTitle, s.minimalWindowPreviews,
                                                     previews.listTitle]),
                                       ], terms: [
                                        .init([s.switcherTreatHiddenAppsLikeMinimized], feature: .switcher,
                                              when: state.groupsMinimizedWindows),
                                        .init([s.switcherShowShortcutHints], feature: .switcher,
                                              when: state.on(DefaultsKey.switcherSimpleMode) || state.on(DefaultsKey.switcherIconRowMode)),
                                       ]),
                SettingsDirectoryItem(page: .dock, title: FeatureStrings.settingsPages(language).dockTitle,
                                       icon: "dock.rectangle",
                                       featureKeywords: [
                                        (.dockPreview, [s.dockPreviewName, s.dockPreviewEnable, previews.sectionTitle,
                                                        s.minimalWindowPreviews, previews.listTitle]),
                                        (.dockClick, [FeatureStrings.hub(language).titleDockClick,
                                                      s.dockClickMinimize, s.dockClickHide,
                                                      s.dockClickCycleWindows]),
                                        (.spacesOrder, [s.spacesOrderName]),
                                       ], terms: [
                                        .init([s.dockPreviewOpenDelay, s.dockPreviewBackgroundOpacity,
                                               s.dockPreviewQuitAppOnClose, s.dockPreviewKeepDockVisible,
                                               s.dockPreviewOrderByCreation, s.switcherCurrentSpaceOnly], feature: .dockPreview,
                                              when: state.on(DefaultsKey.dockPreviewEnabled)),
                                       ]),
                SettingsDirectoryItem(page: .windowLayout,
                                      title: FeatureStrings.windowLayout(language).title,
                                      icon: "rectangle.3.group",
                                      keywords: [WindowStageManagerStrings.localized(language).title, "Stage Manager"],
                                      featureKeywords: [
                                        (.windowLayout, [s.dockClickCycleWindows,
                                                         FeatureStrings.windowLayout(language).edgeSnapEnable,
                                                         WindowEdgeSnapRestoreStrings.localized(language).title,
                                                         FeatureStrings.windowLayout(language).gestureEnable,
                                                         FeatureStrings.windowLayout(language).gestureResize,
                                                         FeatureStrings.windowLayoutIgnoredApps(language).listTitle]),
                                        (.windowMaximizer,
                                         [s.windowMaximizeName,
                                          FeatureStrings.windowMaximizerExclusions(language).listTitle]),
                                      ]),
                SettingsDirectoryItem(page: .autoQuit, title: s.autoQuitName, icon: "xmark.rectangle",
                                      keywords: [s.autoQuitEnable,
                                                 FeatureStrings.autoQuitDockApps(language).listTitle,
                                                 FeatureStrings.autoQuitDockApps(language).caption]),
                SettingsDirectoryItem(page: .quitProtection,
                                      title: quitProtection.name,
                                      icon: "shield.lefthalf.filled",
                                      keywords: [quitProtection.description, "⌘Q", "⌘W",
                                                 quitProtection.hold, quitProtection.doublePress,
                                                 quitProtection.extraModifier]),
            ]),
            (categories.files, [
                SettingsDirectoryItem(page: .clipboard, title: FeatureStrings.clipboard(language).title,
                                       icon: "doc.on.clipboard",
                                       featureKeywords: [
                                        (.clipboardHistory, [FeatureStrings.clipboard(language).limit,
                                                             FeatureStrings.clipboardRetention(language).title,
                                                             FeatureStrings.clipboard(language).historyLayout,
                                                             FeatureStrings.clipboard(language).skipSensitive,
                                                             FeatureStrings.clipboard(language).pasteImageAsFile,
                                                             FeatureStrings.clipboard(language).autoClearEnable,
                                                             FeatureStrings.clipboard(language).autoClearOnSleep,
                                                             FeatureStrings.clipboard(language)
                                                                .autoClearOnDisplaySleep,
                                                             FeatureStrings.clipboard(language)
                                                                .autoClearOnScreenLock,
                                                             FeatureStrings.clipboardIgnoredApps(language)
                                                                .listTitle]),
                                        (.pastePlain, [s.pastePlainName]),
                                       ]),
                SettingsDirectoryItem(page: .cutPaste,
                                       title: FeatureStrings.finderRename(language).pageTitle,
                                       icon: "filemenu.and.selection",
                                       featureKeywords: [
                                        (.finderCutPaste, [s.cutPasteName, s.cutPasteEnable]),
                                        (.finderRename,
                                         [FeatureStrings.finderRename(language).enableLabel]),
                                       ]),
                SettingsDirectoryItem(page: .shelf, title: s.shelfName, icon: "tray.full",
                                      keywords: [s.shelfEnable, s.shelfDropZoneToggle, s.shelfEdgeToggle,
                                                 s.shelfClearOnClose, s.shelfShortcutFinderSelection,
                                                 FeatureStrings.notch(language).title,
                                                 FeatureStrings.notchEditor(language).separate]),
                SettingsDirectoryItem(page: .media, title: s.mediaName, icon: "photo.on.rectangle.angled",
                                      keywords: ["PDF", "GIF", "PNG", "JPEG", "convert", "resize", "watermark",
                                                 "rename", "profile", "fit", "fill", "crop",
                                                 s.mediaStartConvertPDF, s.ocrName]),
                SettingsDirectoryItem(page: .tailscaleFileShare,
                                      title: tailscaleFileShare.pageTitle,
                                      icon: "link.badge.plus",
                                      keywords: [tailscaleFileShare.shareCardTitle,
                                                 tailscaleFileShare.scopeLabel,
                                                 tailscaleFileShare.ttlLabel,
                                                 tailscaleFileShare.oneTimeLabel,
                                                 tailscaleFileShare.activeLinksSection,
                                                 tailscaleFileShare.downloadSectionTitle,
                                                 tailscaleFileShare.downloadURLLabel,
                                                 tailscaleFileShare.downloadFolderLabel,
                                                 tailscaleFileShare.downloadConcurrencyLabel,
                                                 tailscaleFileShare.telegramSectionTitle,
                                                 tailscaleFileShare.telegramEncryptToggle,
                                                 "Cloudflare", "Tailscale", "Funnel", "Serve", "LAN", "QR",
                                                 "Telegram", "Telegram Storage", "Telegram Cloud", "BotFather", "AES-256", "Encrypt uploads with AES-256-GCM",
                                                 "텔레그램", "텔레그램 저장소", "텔레그램 클라우드", "업로드 시 AES-256-GCM 암호화 사용", "매니페스트",
                                                 "파일 공유", "임시 파일 전송", "파일 전송", "임시 공유", "임시 주소", "임시 링크", "무제한",
                                                 "분할 다운로드", "이어받기", "대용량", "Resumable", "Chunked"]),
                SettingsDirectoryItem(page: .cloudDriveMount,
                                      title: cloudDriveMount.pageTitle,
                                      icon: "externaldrive.connected.to.line.below.fill",
                                      keywords: [cloudDriveMount.accountsSection,
                                                 cloudDriveMount.addAccountSection,
                                                 cloudDriveMount.displayNameLabel,
                                                 cloudDriveMount.cacheModeLabel,
                                                 cloudDriveMount.readOnlyLabel,
                                                 cloudDriveMount.autoMountLabel,
                                                 cloudDriveMount.sharedWithMeLabel,
                                                 cloudDriveMount.teamDriveLabel,
                                                 cloudDriveMount.engineSection,
                                                 cloudDriveMount.officialGoogleDriveSection,
                                                 cloudDriveMount.smbHostLabel,
                                                 cloudDriveMount.smbShareLabel,
                                                 cloudDriveMount.smbUsernameLabel,
                                                 cloudDriveMount.sftpHostPortLabel,
                                                 cloudDriveMount.sftpUsernameLabel,
                                                 cloudDriveMount.sftpKeyFileLabel,
                                                 cloudDriveMount.sftpPasswordLabel,
                                                 cloudDriveMount.sftpRemotePathLabel,
                                                 cloudDriveMount.webdavURLLabel,
                                                 cloudDriveMount.webdavVendorLabel,
                                                 cloudDriveMount.webdavUsernameLabel,
                                                 cloudDriveMount.webdavPasswordLabel,
                                                 cloudDriveMount.s3ProviderLabel,
                                                 cloudDriveMount.s3EndpointLabel,
                                                 cloudDriveMount.s3BucketRegionLabel,
                                                 cloudDriveMount.s3AccessKeyIDLabel,
                                                 cloudDriveMount.s3SecretAccessKeyLabel,
                                                 "Google Drive", "Cloud Drive", "rclone", "NFS", "Mount",
                                                 "SMB", "SFTP", "WebDAV", "S3", "Cloudflare R2", "R2", "NAS", "Tailscale",
                                                 "구글드라이브", "구글 드라이브", "클라우드 드라이브", "네트워크 드라이브", "로컬 드라이브", "마운트", "다중 계정"]),
                SettingsDirectoryItem(page: .qrCodeGenerator,
                                      title: qrCodeGenerator.pageTitle,
                                      icon: "qrcode",
                                      keywords: [qrCodeGenerator.inputSection,
                                                 qrCodeGenerator.copyImageButton,
                                                 qrCodeGenerator.savePNGButton,
                                                 qrCodeGenerator.optionsSection,
                                                 qrCodeGenerator.correctionLabel,
                                                 qrCodeGenerator.sizeLabel,
                                                 qrCodeGenerator.recentSection,
                                                 "QR", "QR Code", "URL", "Link", "PNG", "큐알", "QR코드", "링크"]),
            ]),
            // Everything about the apps installed on the Mac lives together:
            // what is out of date, what is junk and what should go.
            (categories.appManagement, [
                SettingsDirectoryItem(page: .appUpdates,
                                      title: FeatureStrings.appUpdates(language).pageTitle,
                                      icon: "arrow.down.app",
                                      keywords: [FeatureStrings.appUpdates(language).checkNow,
                                                 FeatureStrings.appUpdates(language).frequencyLabel,
                                                 FeatureStrings.appUpdates(language).appStoreBadge,
                                                 s.homebrewName]),
                SettingsDirectoryItem(page: .cleaner, title: s.cleanerName, icon: "sparkles",
                                      keywords: [s.cleanerScheduleTitle,
                                                 devCache.tabTitle,
                                                 devCache.introTitle,
                                                 "Xcode", "DerivedData", "node_modules", ".venv", "conda", "pip", "uv",
                                                 "HuggingFace", "Ollama", "Docker", "Cargo", "Homebrew",
                                                 "개발자 캐시", "딥 캐시", "AI 모델 캐시", "디스크 정리",
                                                 FeatureStrings.whatsAppDownloads(language).title,
                                                 FeatureStrings.whatsAppDownloads(language).automatic,
                                                 FeatureStrings.whatsAppDownloads(language).fileTypes]),
                SettingsDirectoryItem(page: .homebrew, title: s.homebrewName, icon: "shippingbox"),
                SettingsDirectoryItem(page: .uninstaller, title: s.uninstallerName, icon: "trash",
                                      keywords: [s.uninstallerCommandBarToggle, s.uninstallerWatchTrashToggle]),
                SettingsDirectoryItem(page: .killProcess,
                                      title: FeatureStrings.killProcess(language).pageTitle,
                                      icon: "xmark.octagon",
                                      keywords: ["force quit", "process", "cpu", "memory", "kill"]),
                SettingsDirectoryItem(page: .portManager,
                                      title: FeatureStrings.portManager(language).title,
                                      icon: "network",
                                      keywords: ["port", "ports", "listening", "socket", "PID", "kill port"]),
            ]),
            (categories.utilities, [
                SettingsDirectoryItem(page: .notch,
                                      title: notch.title,
                                      icon: "macbook",
                                      keywords: [notch.description, "notch"], terms: islandTerms),
                SettingsDirectoryItem(page: .notchMascot, title: mascot.title,
                                      icon: AppFeature.notchMascot.symbolName, keywords: mascot.searchKeywords,
                                      terms: [
                                        .init([mascot.shape], when: state.minimalMascot),
                                        .init([mascot.side], when: state.hardware.notchedDisplay || !state.capsule),
                                        .init([mascot.frequency], when: state.on(DefaultsKey.notchMascotVisits)),
                                        .init([mascot.opensAs], feature: .commandBar, when: state.on(DefaultsKey.notchCommandBar)),
                                      ]),
                SettingsDirectoryItem(page: .commandBar,
                                      title: FeatureStrings.commandBar(language).pageTitle,
                                      icon: "command",
                                      keywords: [FeatureStrings.commandBar(language).openButton,
                                                 FeatureStrings.commandBar(language).searchPlaceholder,
                                                 FeatureStrings.commandBar(language).appCenterTitle,
                                                 FeatureStrings.commandBar(language).appAliasLabel]),
                SettingsDirectoryItem(page: .quickTools, title: s.quickToolsTab, icon: "wand.and.rays",
                                       featureKeywords: [
                                        (.quickLauncher, [s.launcherName]),
                                        (.micMute, [s.micMuteName, s.micMuteFollowCallAppsToggle, s.micMuteMenuBarToggle]),
                                        (.quickToggles, [FeatureStrings.quickToggles(language).pageTitle,
                                                         FeatureStrings.quickToggles(language)
                                                            .darkModeToDark,
                                                         FeatureStrings.quickToggles(language)
                                                            .emptyTrashTitle,
                                                         FeatureStrings.brightness(language)
                                                            .keyboardLight]),
                                        (.quitApps, [s.quitAppsName,
                                                     FeatureStrings.quickToggles(language).quitAllTitle,
                                                     FeatureStrings.quickToggles(language).quitOthersTitle,
                                                     FeatureStrings.quickToggles(language).exceptionsTitle]),
                                        (.cameraPreview,
                                         [FeatureStrings.cameraPreview(language).pageTitle]),
                                        (.wallpaper,
                                         [FeatureStrings.wallpaper(language).pageTitle]),
                                        (.scratchpad, [FeatureStrings.scratchpad(language).pageTitle]),
                                        (.cleaningMode, [s.cleaningMenuItem, s.cleaningKeepScreenVisibleToggle]),
                                       ]),
                SettingsDirectoryItem(page: .screenshot,
                                       title: FeatureStrings.screenshot(language).screenCaptureTitle,
                                       icon: "camera.viewfinder",
                                       featureKeywords: SettingsSearchSupport
                                        .screenCaptureFeatureKeywords(s, language: language)),
                SettingsDirectoryItem(page: .urlCleaner, title: s.urlCleanerName, icon: "link"),
                SettingsDirectoryItem(page: .keyDebounce, title: s.keyDebounceName, icon: "keyboard"),
                SettingsDirectoryItem(page: .superKey,
                                      title: FeatureStrings.superKey(language).pageTitle,
                                      icon: superKeySource.systemImage,
                                      keywords: SuperKeySource.allCases.map {
                                          FeatureStrings.superKey(language).sourceLabel($0)
                                      }),
                SettingsDirectoryItem(page: .textSnippets,
                                      title: FeatureStrings.snippets(language).pageTitle,
                                      icon: "text.append",
                                      keywords: [FeatureStrings.snippets(language).triggerLabel,
                                                 FeatureStrings.snippets(language).addButton,
                                                 FeatureStrings.snippets(language).soundPickerLabel,
                                                 FeatureStrings.snippets(language).soundToggle]),
                SettingsDirectoryItem(page: .radialMenu,
                                      title: FeatureStrings.radialMenu(language).pageTitle,
                                      icon: "circle.grid.cross",
                                      keywords: [FeatureStrings.radialMenu(language).addButton,
                                                 FeatureStrings.radialMenu(language).kindApp,
                                                 FeatureStrings.radialMenu(language).kindMedia,
                                                 FeatureStrings.radialMenu(language).kindSubmenu,
                                                 FeatureStrings.radialMenu(language).mouseTriggerRequirement]),
                SettingsDirectoryItem(page: .menuBarOrganizer,
                                      title: menuBarOrganizer.pageTitle,
                                      icon: "menubar.rectangle",
                                      keywords: [menuBarOrganizer.enable,
                                                 menuBarOrganizer.modeLabel,
                                                 menuBarOrganizer.modeNormal,
                                                 menuBarOrganizer.modeEnhanced,
                                                 menuBarOrganizer.triggerSymbol,
                                                 menuBarOrganizer.alwaysHiddenSection,
                                                 menuBarOrganizer.autoHideToggle,
                                                 menuBarOrganizer.openOnHover,
                                                 menuBarOrganizer.launchCollapsed,
                                                 menuBarOrganizer.notchDisplaySection,
                                                 menuBarOrganizer.iconSpacingTitle,
                                                 menuBarOrganizer.autoCollapseNotchTitle,
                                                 menuBarOrganizer.autoExpandExternalTitle,
                                                 "Enhanced Mode", "Menu Bar",
                                                 "NSStatusItemSpacing", "Notch",
                                                 "숨김", "아이콘 숨기기", "메뉴바", "메뉴바 숨기기", "메뉴바 정리",
                                                 "인핸스드", "노치", "아이콘 간격"]),
                SettingsDirectoryItem(page: .displayMode,
                                      title: displayMode.pageTitle,
                                      icon: "sparkles.tv",
                                      keywords: [displayMode.hiDPILabel,
                                                 displayMode.resolutionLabel,
                                                 displayMode.refreshRateLabel,
                                                 displayMode.rotationLabel,
                                                 displayMode.showStandardModes,
                                                 displayMode.virtualActivationModeLabel,
                                                 displayMode.virtualHiDPILabel,
                                                 displayMode.virtualRefreshRateLabel,
                                                 displayMode.virtualSleepProtectLabel,
                                                 displayMode.virtualHiDPIMirrorLabel,
                                                 displayMode.tailscaleDisplaySectionTitle,
                                                 displayMode.tailscaleDisplayConnectionModeLabel,
                                                 displayMode.tailscaleDisplayModeLabel,
                                                 displayMode.tailscaleDisplayOrientationLabel,
                                                 displayMode.tailscaleDisplayPresetLabel,
                                                 displayMode.tailscaleDisplayPlacementLabel,
                                                 displayMode.tailscaleDisplayQualityLabel,
                                                 displayMode.tailscaleDisplayRemoteInputLabel,
                                                 displayMode.tailscaleDisplayUSBAutoConnectLabel,
                                                 displayMode.tailscaleRemoteHTTPSLabel,
                                                 displayMode.tailscaleRemoteAudioLabel,
                                                 displayMode.tailscaleRemoteClipboardLabel,
                                                 displayMode.tailscaleRemoteWOLLabel,
                                                 "HiDPI", "Hz", "Retina", "External Display",
                                                 "Virtual Display", "Dummy Plug", "Headless", "Ultrawide", "HiDPI Mirror", "Mirroring", "Sleep Reconnect",
                                                 "21:9", "32:9", "RustDesk",
                                                 "Remote Desktop", "WebCodecs", "H.264", "120fps", "Wake-on-LAN", "WOL", "Audio Stream", "File Drop",
                                                 "원격 데스크톱", "원격 제어", "브라우저 원격", "오디오 전송", "클립보드 동기화", "파일 드롭", "잠든 기기 깨우기",
                                                 "가상 디스플레이", "HiDPI 미러링", "미러링", "잠자기 분리", "더미 플러그", "울트라와이드", "와이드",
                                                 "보조 모니터", "확장 모니터", "태블릿 모니터", "안드로이드 태블릿", "USB 모니터", "ADB", "화면 복제", "가로 세로",
                                                 "아이패드", "아이폰", "iPad", "iPhone", "Secondary Display", "Tablet Monitor", "Tailscale", "Wi-Fi", "QR", "Windows", "Android"]),
                SettingsDirectoryItem(page: .bluetoothAudio,
                                      title: bluetoothAudio.pageTitle,
                                      icon: "airpodspro",
                                      keywords: [bluetoothAudio.pairedDevicesSection,
                                                 bluetoothAudio.micLockSection,
                                                 bluetoothAudio.micLockToggle,
                                                 bluetoothAudio.preferredMicLabel,
                                                 bluetoothAudio.setOutputOnConnect,
                                                 "Bluetooth", "Earphones", "Headphones", "SCO", "Mic Lock"]),
                SettingsDirectoryItem(page: .tailscaleQuick,
                                      title: tailscaleQuick.pageTitle,
                                      icon: "point.3.connected.trianglepath.dotted",
                                      keywords: [tailscaleQuick.fileShareSection,
                                                 tailscaleQuick.fileShareScopeLabel,
                                                 tailscaleQuick.fileShareTTLLabel,
                                                 tailscaleQuick.fileShareOneTimeLabel,
                                                 tailscaleFileShare.shareCardTitle,
                                                 tailscaleFileShare.scopeLabel,
                                                 tailscaleFileShare.ttlLabel,
                                                 tailscaleFileShare.oneTimeLabel,
                                                 tailscaleQuick.selfDeviceSection,
                                                 tailscaleQuick.exitNodeLabel,
                                                 tailscaleQuick.defaultSSHUserLabel,
                                                 tailscaleQuick.peersSection,
                                                 tailscaleQuick.remotePrivacySection,
                                                 tailscaleQuick.sshButton,
                                                 tailscaleQuick.screenShareButton,
                                                 tailscaleQuick.rustDeskButton,
                                                 "Tailscale", "Exit Node", "SSH", "VNC", "Ping", "RustDesk",
                                                 "Remote Desktop", "원격 데스크톱", "원격 제어", "브라우저 원격", "Wake-on-LAN", "WOL",
                                                 "Privacy Mode", "프라이버시 모드", "화면 감마 복구",
                                                 "Funnel", "Serve", "파일 공유", "임시 주소", "임시 링크", "공유 링크"]),
                SettingsDirectoryItem(page: .youtubeDownloader,
                                      title: youtubeDownloader.pageTitle,
                                      icon: "arrow.down.circle.fill",
                                      keywords: [youtubeDownloader.urlSection,
                                                 youtubeDownloader.modeLabel,
                                                 youtubeDownloader.qualityLabel,
                                                 youtubeDownloader.audioFormatLabel,
                                                 youtubeDownloader.playlistToggle,
                                                 youtubeDownloader.saveFolderLabel,
                                                 youtubeDownloader.engineSection,
                                                 youtubeDownloader.ytdlpLabel,
                                                 youtubeDownloader.ffmpegLabel,
                                                 youtubeDownloader.recentSection,
                                                 "YouTube", "유튜브", "다운로드", "영상", "음성",
                                                 "오디오", "MP3", "MP4", "M4A", "yt-dlp"]),
                SettingsDirectoryItem(page: .pdfFileTools,
                                      title: pdfFileTools.pageTitle,
                                      icon: "doc.on.doc",
                                      keywords: [pdfFileTools.modeSection,
                                                 pdfFileTools.outputFolderLabel,
                                                 pdfFileTools.tabVisualEditPDF,
                                                 pdfFileTools.tabChapterSplitPDF,
                                                 pdfChapterSplit.heroCardTitle,
                                                 pdfChapterSplit.documentToolsCardTitle,
                                                 pdfChapterSplit.pageBrowserCardTitle,
                                                 pdfChapterSplit.chaptersExportCardTitle,
                                                 pdfFileTools.tabMergePDF,
                                                 pdfFileTools.tabSplitEditPDF,
                                                 pdfFileTools.splitActionLabel,
                                                 pdfFileTools.splitEveryLabel,
                                                 pdfFileTools.pageRangeLabel,
                                                 pdfFileTools.rotateAngleLabel,
                                                 pdfFileTools.pdfToImagesSection,
                                                 pdfFileTools.imageFormatLabel,
                                                 pdfFileTools.dpiLabel,
                                                 pdfFileTools.imagesToPDFSection,
                                                 pdfFileTools.converterSection,
                                                 pdfFileTools.converterEnginesSection,
                                                 pdfFileTools.targetFormatLabel,
                                                 pdfFileTools.qualityLabel,
                                                 pdfFileTools.tabArchiveManager,
                                                 pdfFileTools.archiveCompressSection,
                                                 pdfFileTools.archiveExtractSection,
                                                 pdfFileTools.archiveFormatLabel,
                                                 pdfFileTools.archiveLevelLabel,
                                                 pdfFileTools.archivePasswordLabel,
                                                 pdfFileTools.archiveSplitLabel,
                                                 pdfFileTools.archiveExcludeJunkLabel,
                                                 pdfFileTools.archiveIndividualLabel,
                                                 pdfFileTools.archiveEngineSection,
                                                 pdfFileTools.archiveRecentSection,
                                                 pdfFileTools.recentSection,
                                                 "PDF", "합치기", "병합", "자르기", "분할", "추출",
                                                 "챕터", "챕터 분할", "북마크", "목차", "Chapter", "Bookmark", "TOC",
                                                 "미리보기", "배열", "순서 변경",
                                                 "회전", "파일 변환", "HWP", "HWPX", "한글", "DOCX", "RTF", "HTML", "Markdown",
                                                 "PNG", "JPG", "HEIC", "CSV", "JSON", "TSV", "PLIST", "MP3", "MP4",
                                                 "압축", "압축 풀기", "해제", "암호 압축", "ZIP", "7Z", "RAR", "TAR", "ZST",
                                                 "CP949", "Archive", "Unzip"]),
                SettingsDirectoryItem(page: .aiTokenBar,
                                      title: aiTokenBar.pageTitle,
                                      icon: "gauge.with.dots.needle.67percent",
                                      keywords: [aiTokenBar.enableLabel,
                                                 aiTokenBar.appearanceSection,
                                                 aiTokenBar.styleLabel,
                                                 aiTokenBar.limitDisplayLabel,
                                                 aiTokenBar.limitFocusLabel,
                                                 aiTokenBar.providersSection,
                                                 "Claude", "Codex", "Cursor", "OpenCode", "Copilot",
                                                 "AI", "토큰", "한도", "메뉴바", "코덱스", "클로드"]),
                SettingsDirectoryItem(page: .worldRadio,
                                      title: worldRadio.pageTitle,
                                      icon: "globe.asia.australia.fill",
                                      keywords: [worldRadio.globeSection,
                                                 worldRadio.randomButton,
                                                 worldRadio.autoplayLabel,
                                                 worldRadio.sleepTimerLabel,
                                                 worldRadio.tabCity,
                                                 worldRadio.tabSearch,
                                                 worldRadio.tabFavorites,
                                                 "Radio", "World Radio", "Radio Browser", "FM", "지구본", "전세계 라디오", "라디오"]),
                SettingsDirectoryItem(page: .aiPlaylistDJ,
                                      title: aiPlaylistDJ.pageTitle,
                                      icon: "music.note.list",
                                      keywords: [aiPlaylistDJ.keywordSection,
                                                 aiPlaylistDJ.engineLabel,
                                                 aiPlaylistDJ.ollamaModelLabel,
                                                 aiPlaylistDJ.trackCountLabel,
                                                 aiPlaylistDJ.nowPlayingSection,
                                                 aiPlaylistDJ.djModeToggleLabel,
                                                 aiPlaylistDJ.voiceDJSection,
                                                 aiPlaylistDJ.djHostingPromptTitle,
                                                 aiPlaylistDJ.voiceEngineLabel,
                                                 aiPlaylistDJ.voiceDuoModeLabel,
                                                 aiPlaylistDJ.voiceOpeningIntroLabel,
                                                 aiPlaylistDJ.voiceBetweenTracksLabel,
                                                 aiPlaylistDJ.voiceCommentaryIntervalLabel,
                                                 aiPlaylistDJ.voiceDateWeatherLabel,
                                                 aiPlaylistDJ.voiceStarNewsLabel,
                                                 aiPlaylistDJ.voiceWeatherCityLabel,
                                                 aiPlaylistDJ.directURLSection,
                                                 aiPlaylistDJ.voiceHost1Label,
                                                 aiPlaylistDJ.voiceHost2Label,
                                                 aiPlaylistDJ.voiceStyleCatalogLabel,
                                                 aiPlaylistDJ.postcardSection,
                                                 aiPlaylistDJ.queueSection,
                                                 aiPlaylistDJ.favoritesFoldersSection,
                                                 aiPlaylistDJ.listenTogetherSection,
                                                 aiPlaylistDJ.listenTogetherTransportLabel,
                                                 aiPlaylistDJ.listenTogetherAllowRequestsLabel,
                                                 aiPlaylistDJ.savedSection,
                                                 "Listen Together", "Live Radio", "Cloudflare", "함께 듣기", "같이 듣기", "라이브 URL", "실시간 공유",
                                                 "Liked Songs", "Favorites", "Folders", "하트", "좋아요", "분류 폴더",
                                                 "YouTube", "Playlist", "AI", "Music", "DJ", "Voice", "Supertonic", "OmniVoice", "Postcard",
                                                 "Style JSON", "Voice Style", "Radio DJ",
                                                 "Codex", "Claude", "Ollama", "Apple Intelligence",
                                                 "유튜브", "플레이리스트", "재생목록", "음악", "선곡", "보이스", "사연", "디제이",
                                                 "보이스 스타일", "스타일 JSON", "목소리", "라디오 DJ"]),
                SettingsDirectoryItem(page: .winampPlayer,
                                      title: winampPlayer.pageTitle,
                                      icon: "hifispeaker.2.fill",
                                      keywords: [winampPlayer.playerSection,
                                                 winampPlayer.alwaysOnTopLabel,
                                                 winampPlayer.equalizerSection,
                                                 winampPlayer.eqEnableLabel,
                                                 winampPlayer.eqPresetLabel,
                                                 winampPlayer.eqPreampLabel,
                                                 winampPlayer.playlistSection,
                                                 "Audio Deck", "Classic Audio Deck", "MP3", "FLAC", "M4A", "WAV", "M3U", "EQ", "Equalizer", "Spectrum",
                                                 "음악 플레이어", "MP3 플레이어", "클래식 플레이어", "이퀄라이저", "스펙트럼", "재생목록"]),
                SettingsDirectoryItem(page: .skyObservatory,
                                      title: skyObservatory.pageTitle,
                                      icon: "moon.stars.fill",
                                      keywords: [skyObservatory.previewSection,
                                                 skyObservatory.wallpaperSection,
                                                 skyObservatory.screenSaverSection,
                                                 skyObservatory.locationSection,
                                                 skyObservatory.appearanceSection,
                                                 skyObservatory.modeGround,
                                                 skyObservatory.modeSpace,
                                                 skyObservatory.modeEarth,
                                                 skyObservatory.modeCycle,
                                                 skyObservatory.modeNASAPhoto,
                                                 skyObservatory.nasaGallerySection,
                                                 skyObservatory.nasaPhotoIntervalLabel,
                                                 skyObservatory.wallpaperCycleIntervalLabel,
                                                 skyObservatory.nasaNextRandomButton,
                                                 skyObservatory.lockScreenToggle,
                                                 skyObservatory.applyStaticWallpaperButton,
                                                 skyObservatory.startScreenSaverButton,
                                                 "Sky Observatory", "Live Wallpaper", "Lock Screen", "Screen Saver", "Celestial Sphere", "Earth", "Stars", "Milky Way",
                                                 "NASA", "JWST", "James Webb", "Hubble", "Nebula", "Galaxy", "Space Photo",
                                                 "별그대", "별그대 관측소", "천구", "지구", "실시간 하늘", "바탕화면", "잠금화면", "화면보호기", "별자리", "은하수",
                                                 "나사", "제임스 웹", "허블", "천문 사진", "랜덤 사진"]),
                SettingsDirectoryItem(page: .voiceDictation,
                                      title: voiceDictation.pageTitle,
                                      icon: "waveform.and.mic",
                                      keywords: [voiceDictation.enableToggle,
                                                 voiceDictation.pushToTalkLabel,
                                                 voiceDictation.recognitionSection,
                                                 voiceDictation.speechEngineLabel,
                                                 voiceDictation.polishSection,
                                                 voiceDictation.permissionsSection,
                                                 voiceDictation.statsSection,
                                                 voiceDictation.historySection,
                                                 voiceDictation.vocabularyLabel,
                                                 voiceDictation.snippetsLabel,
                                                 voiceDictation.onDeviceOnlyToggle,
                                                 voiceDictation.autoDuckMediaToggle,
                                                 voiceDictation.speakToEditToggle,
                                                 voiceDictation.surroundingContextToggle,
                                                 voiceDictation.voiceDraftCommandsToggle,
                                                 voiceDictation.autoFormatListsToggle,
                                                 voiceDictation.floatingHUDToggle,
                                                 voiceDictation.soundFeedbackToggle,
                                                 "Voice Dictation", "Speech to Text", "On-Device", "SpeechAnalyzer",
                                                 "Push to Talk", "Speak to Edit", "Snippets", "Personal Dictionary",
                                                 "AI Polish", "Auto Paste", "Microphone",
                                                 "음성 받아쓰기", "받아쓰기", "음성 입력", "온디바이스", "누르고 말하기", "선택 편집", "음성 스니펫", "개인 사전", "AI 정제", "군더더기 제거", "자동 붙여넣기"]),
                SettingsDirectoryItem(page: .presentationTools,
                                      title: presentationTools.pageTitle,
                                      icon: "pencil.tip.crop.circle",
                                      keywords: [presentationTools.liveControlsSection,
                                                 presentationTools.drawSettingsSection,
                                                 presentationTools.spotlightSettingsSection,
                                                 presentationTools.focusDimSettingsSection,
                                                 presentationTools.drawModeTitle,
                                                 presentationTools.spotlightModeTitle,
                                                 presentationTools.focusDimModeTitle,
                                                 presentationTools.fadeInkToggle,
                                                 "Presentation", "Screen Annotation", "Live Draw", "Highlighter", "Laser Pointer",
                                                 "Cursor Spotlight", "Window Focus Dim",
                                                 "발표 도구", "화면 판서", "실시간 판서", "형광펜", "화살표", "커서 스포트라이트",
                                                 "스포트라이트", "비활성 창 디밍", "집중 모드"]),
                SettingsDirectoryItem(page: .appLock,
                                      title: appLock.pageTitle,
                                      icon: "lock.shield.fill",
                                      keywords: [appLock.masterSection,
                                                 appLock.lockedAppsSection,
                                                 appLock.policySection,
                                                 appLock.lockAllNowButton,
                                                 "App Lock", "Touch ID", "Face ID", "Apple Watch", "Password", "Biometric", "Privacy Shield",
                                                 "앱 잠금", "지문인식", "지문", "비밀번호", "암호 잠금", "앱 보호", "프라이버시"]),
                SettingsDirectoryItem(page: .deskHub,
                                      title: deskHub.pageTitle,
                                      icon: "macbook.and.iphone",
                                      keywords: [deskHub.masterSection,
                                                 deskHub.connectionSection,
                                                 deskHub.devicesSection,
                                                 deskHub.dropSection,
                                                 deskHub.capabilitiesSection,
                                                 "Desk Hub", "Browser Companion", "QR Pairing", "PIN", "Clipboard Sync",
                                                 "File Drop", "Remote Trackpad", "Remote Keyboard", "Media Remote", "PWA",
                                                 "데스크 허브", "무설치 웹", "스마트폰 연결", "폰 연결", "클립보드 공유",
                                                 "파일 드롭", "원격 트랙패드", "원격 키보드", "미디어 리모컨", "화면 잠금"]),
                SettingsDirectoryItem(page: .wifiOptimizer,
                                      title: wifiOptimizer.pageTitle,
                                      icon: "wifi.router",
                                      keywords: [wifiOptimizer.statusSection,
                                                 wifiOptimizer.guardSection,
                                                 wifiOptimizer.dnsSection,
                                                 wifiOptimizer.scannerSection,
                                                 wifiOptimizer.enableGuardToggle,
                                                 wifiOptimizer.autoRoamToggle,
                                                 wifiOptimizer.preferHigherBandToggle,
                                                 wifiOptimizer.captiveHelperToggle,
                                                 wifiOptimizer.autoHealToggle,
                                                 wifiOptimizer.optimizeNowButton,
                                                 wifiOptimizer.benchmarkDNSButton,
                                                 wifiOptimizer.scanNetworksButton,
                                                 "Wi-Fi", "WiFi", "Optimizer", "Roaming", "Captive Portal", "DNS", "Channel",
                                                 "와이파이", "연결 최적화", "약신호 로밍", "캡티브 포털", "DNS 속도", "채널 스캔", "연결 복구"]),
                SettingsDirectoryItem(page: .keyboardMapper,
                                      title: keyboardMapper.pageTitle,
                                      icon: "keyboard.badge.ellipsis",
                                      keywords: [keyboardMapper.popularTogglesSection,
                                                 keyboardMapper.enableLabel,
                                                 keyboardMapper.homeEndLabel,
                                                 keyboardMapper.koreanWonBacktickLabel,
                                                 keyboardMapper.shiftBackspaceDeleteLabel,
                                                 keyboardMapper.backslashDeleteLabel,
                                                 keyboardMapper.fnCmdSwapLabel,
                                                 keyboardMapper.externalModifierLabel,
                                                 keyboardMapper.rightCmdKoreanLabel,
                                                 keyboardMapper.capsLockQuickLabel,
                                                 keyboardMapper.addShortcutSection,
                                                 keyboardMapper.hidEnableLabel,
                                                 keyboardMapper.addHIDRuleSection,
                                                 keyboardMapper.koreanPresetSection,
                                                 "Karabiner", "카라비너", "단축키", "키 변경", "한영키", "Fn", "Home", "End", "F18", "F19"]),
                SettingsDirectoryItem(page: .tailIME,
                                      title: tailIME.pageTitle,
                                      icon: "character.bubble",
                                      keywords: [tailIME.enable,
                                                 tailIME.showMenuBarBadge,
                                                 tailIME.pauseToggle,
                                                 tailIME.cursorIndicatorTitle,
                                                 tailIME.appAutoSwitchSection,
                                                 tailIME.appAutoSwitchTitle,
                                                 tailIME.rememberPerAppTitle,
                                                 tailIME.showLocalHUD,
                                                 tailIME.localHoldGate,
                                                 tailIME.escapeToEnglish,
                                                 tailIME.swapBackquote,
                                                 tailIME.autoABCOnRemote,
                                                 tailIME.triggersSection,
                                                 tailIME.karabinerStatus,
                                                 tailIME.hidRemapToggle,
                                                 tailIME.remoteSection,
                                                 tailIME.importLegacyIdentityButton,
                                                 tailIME.directIPLabel,
                                                 tailIME.remoteActionsSection,
                                                 tailIME.remoteActionsEnableToggle,
                                                 tailIME.remoteActionsAllowIncomingToggle,
                                                 tailIME.remoteActionsAllowShortcutsToggle,
                                                 tailIME.diagnosticsSection,
                                                 "TailIME", "Tailscale", "RustDesk", "Logi Options+", "원격 액션"]),
            ]),
            (categories.app, [
                SettingsDirectoryItem(page: .shortcuts, title: s.shortcutsPageTitle, icon: "command"),
                SettingsDirectoryItem(page: .advanced, title: s.tabAdvanced, icon: "wrench.and.screwdriver"),
                SettingsDirectoryItem(page: .about, title: s.tabAbout, icon: "info.circle",
                                      keywords: [s.reviewIntro, s.reviewHighlights]),
                SettingsDirectoryItem(page: .releaseNotes, title: s.tabReleaseNotes, icon: "sparkles"),
            ]),
        ]
    }
}
