// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct SkyObservatorySettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = SkyObservatoryService.shared
    @ObservedObject private var locationService = MacSuiteLocationService.shared
    @State private var meridian = MeridianObservatoryCoordinator.shared
    @StateObject private var classicPreviewBridge = SkyObservatoryPreviewBridge()

    @State private var previewEngine: SkyObservatoryEngine = .meridian
    @State private var classicPreviewMode: SkyObservatoryViewMode = .earth
    @State private var customLatText = ""
    @State private var customLonText = ""

    private var strings: SkyObservatoryStrings {
        FeatureStrings.skyObservatory(l10n.language)
    }

    private var isKo: Bool {
        l10n.language == .ko
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(isKo
                         ? "네이티브 60fps Metal 천문 관측소(55 km 실제 지형·실시간 지구 구름·태양 코로나·심우주)와 클래식 별그대 3D·NASA 우주 사진 갤러리를 모두 사용할 수 있으며, 바탕화면·화면보호기·잠금화면 각각의 화면과 변경 주기, 시계 폰트를 독립적으로 세밀하게 조절할 수 있습니다."
                         : "Use both the native 60fps Metal Observatory (55 km DEM terrain, live Earth clouds, solar corona, deep space) and the original Classic 3D Sky & curated NASA Photo gallery, with independent per-surface cadences and crisp Retina clock controls.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                previewAndModeCard
                perSurfaceScheduleCard
                clockTypographyCard
                opticsAndTimeCard
                modeSpecificCard
                liveMomentsCard
                earthTelemetryCard
                locationCard
                atlasAndSoundCard

                if let profile = AppFeature.skyObservatory.activeMemoryProfile {
                    Text(profile.summary(language: l10n.language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(strings.attributionFooter)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            previewEngine = service.config.wallpaperEngine
            classicPreviewMode = service.config.wallpaperMode
            meridian.syncAppLanguage(l10n.language)
            meridian.startServicesIfNeeded()
            if classicPreviewMode == .nasaPhoto {
                service.ensureInitialNASAPhotoLoaded()
            }
            syncCoordinateFields()
        }
        .onChange(of: meridian.settings.state.cityID) { _, _ in
            syncCoordinateFields()
        }
    }

    // MARK: - 1. Interactive Preview (Meridian 60fps Metal + Classic 3D & NASA Photos)

    private var previewAndModeCard: some View {
        let mode = meridian.settings.state.mode
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    previewEngine == .meridian
                        ? (isKo ? "실시간 60fps Metal 관측소 미리보기" : "Live 60fps Metal Observatory Preview")
                        : (isKo ? "클래식 별그대 3D · NASA 사진 미리보기" : "Classic 3D Sky & NASA Photos Preview"),
                    systemImage: previewEngine == .meridian ? mode.sfSymbol : classicPreviewMode.symbolName
                )
                .font(.headline)
                Spacer()
                Picker("", selection: $previewEngine) {
                    Text(isKo ? "60fps Metal 관측소" : "60fps Metal").tag(SkyObservatoryEngine.meridian)
                    Text(isKo ? "클래식 3D · NASA 사진" : "Classic 3D · NASA").tag(SkyObservatoryEngine.classic)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 280)
            }

            if previewEngine == .meridian {
                meridianPreviewSection(mode: mode)
            } else {
                classicPreviewSection
            }

            Text(strings.previewHint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func meridianPreviewSection(mode: ObservatoryMode) -> some View {
        ZStack(alignment: .topTrailing) {
            MeridianObservatoryCompositeView(
                coordinator: meridian,
                isInteractive: true,
                isPausedExternally: false,
                showHUD: true,
                isScreenSaver: false,
                clockOptions: service.config.clockRenderOptions(enabled: service.config.wallpaperShowClock)
            )
        }
        .frame(height: 310)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if meridian.isMediaLoading || meridian.isTerrainLoading || meridian.isRefreshingFeeds {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(isKo ? "실시간 데이터 수신 중" : "Syncing live feed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(10)
            }
        }

        if let target = meridian.selectedTarget {
            HStack(spacing: 10) {
                Image(systemName: "scope").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.title).font(.callout.weight(.semibold))
                    if let sub = target.subtitle {
                        Text(sub).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { meridian.selectedTarget = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(ObservatoryMode.allCases) { item in
                let selected = (item == mode)
                Button {
                    service.selectMeridianMode(item, activateAllIfOff: false)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Image(systemName: item.sfSymbol).font(.caption)
                            Text(item.scaleBadge).font(.caption2.monospaced().weight(.bold))
                        }
                        Text(isKo ? item.titleKo : item.titleEn)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(selected ? .accentColor : .secondary)
            }
        }

        HStack(spacing: 8) {
            Button {
                service.setUnifiedObservatoryEnabled(true, engine: .meridian, mode: mode)
            } label: {
                Label(
                    isKo ? "이 화면으로 바탕화면·잠금화면·화면보호기 전체 적용" : "Apply to Wallpaper, Lock Screen & Screen Saver",
                    systemImage: "sparkles.tv"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            Button {
                var cam = meridian.settings.camera(for: mode)
                cam.zoom *= 0.84
                meridian.settings.setCamera(cam, for: mode)
                meridian.onVisualChange?()
            } label: { Image(systemName: "minus.magnifyingglass") }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(strings.zoomOutButton)

            Button {
                var cam = meridian.settings.camera(for: mode)
                cam.zoom *= 1.18
                meridian.settings.setCamera(cam, for: mode)
                meridian.onVisualChange?()
            } label: { Image(systemName: "plus.magnifyingglass") }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(strings.zoomInButton)

            Button(strings.resetViewButton) {
                meridian.settings.resetCamera(for: mode)
                meridian.onVisualChange?()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var classicPreviewSection: some View {
        ZStack {
            if classicPreviewMode == .nasaPhoto {
                if let img = service.currentNASAImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    ZStack {
                        Color(red: 0.01, green: 0.02, blue: 0.05)
                        VStack(spacing: 8) {
                            ProgressView()
                            Text(isKo ? "NASA 우주 사진을 불러오는 중…" : "Loading curated NASA astronomy photo…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                SkyObservatoryPreviewView(
                    config: service.config,
                    mode: classicPreviewMode,
                    language: l10n.language,
                    bridge: classicPreviewBridge,
                    onCameraChange: { update in
                        service.applyPreviewCamera(update)
                    }
                )
            }

            if service.config.wallpaperShowClock {
                let tz = MeridianMetalHub.timeZone(forCityID: service.config.location.id, lonDeg: service.config.location.longitude)
                SkyObservatoryVectorClockOverlay(
                    options: service.config.clockRenderOptions(enabled: true),
                    cityName: service.config.location.displayName(language: l10n.language),
                    timeZone: tz,
                    languageCode: l10n.language.rawValue,
                    isKorean: isKo,
                    isPaused: false
                )
            }
        }
        .frame(height: 310)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )

        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            ForEach(SkyObservatoryViewMode.allCases) { item in
                let selected = (item == classicPreviewMode)
                Button {
                    classicPreviewMode = item
                    if item == .nasaPhoto {
                        service.ensureInitialNASAPhotoLoaded()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbolName).font(.caption)
                        Text(classicModeTitle(item))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(selected ? .accentColor : .secondary)
            }
        }

        HStack(spacing: 8) {
            Button {
                service.setUnifiedObservatoryEnabled(true, engine: .classic, classicMode: classicPreviewMode)
            } label: {
                Label(
                    isKo ? "이 클래식 화면으로 바탕화면·잠금화면·화면보호기 전체 적용" : "Apply Classic View to Wallpaper, Lock Screen & Screen Saver",
                    systemImage: "sparkles.tv"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            if classicPreviewMode == .nasaPhoto {
                Button {
                    service.nextRandomNASAPhoto()
                } label: {
                    Label(isKo ? "다음 NASA 사진" : "Next NASA Photo", systemImage: "shuffle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button {
                    classicPreviewBridge.zoomOut()
                } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    classicPreviewBridge.zoomIn()
                } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(strings.resetViewButton) {
                    service.resetCamera(for: classicPreviewMode)
                    classicPreviewBridge.resetCamera(for: classicPreviewMode)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - 2. Independent Per-Surface Controls (Wallpaper / Screen Saver / Lock Screen)

    private var perSurfaceScheduleCard: some View {
        let count = max(1, service.connectedDisplayCount)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(isKo ? "바탕화면 · 화면보호기 · 잠금화면 개별 설정 (모든 모니터)" : "Wallpaper, Screen Saver & Lock Screen (All Displays)",
                      systemImage: "display.2")
                    .font(.headline)
                Spacer()
                Text(isKo ? "현재 \(count)대 적용" : "\(count) display\(count == 1 ? "" : "s")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                if service.isWallpaperRunning {
                    Text(service.isWallpaperPaused
                         ? (isKo ? "일시정지됨" : "Paused")
                         : strings.chipStatusRunning)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(service.isWallpaperPaused ? .orange : .green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (service.isWallpaperPaused ? Color.orange : Color.green).opacity(0.14),
                            in: Capsule()
                        )
                }
            }

            Toggle(
                isKo ? "별그대 관측소 전체 사용 (바탕화면 · 잠금화면 · 화면보호기 일괄 켜기/끄기)"
                     : "Enable Sky Observatory Everywhere (Wallpaper, Lock Screen & Screen Saver)",
                isOn: Binding(
                    get: { service.isUnifiedObservatoryActive },
                    set: { enabled in
                        service.setUnifiedObservatoryEnabled(
                            enabled,
                            engine: previewEngine,
                            mode: previewEngine == .meridian ? meridian.settings.state.mode : nil,
                            classicMode: previewEngine == .classic ? classicPreviewMode : nil
                        )
                    }
                )
            )
            .font(.callout.weight(.semibold))

            Divider()

            // A. Desktop Live Wallpaper
            VStack(alignment: .leading, spacing: 8) {
                Label(isKo ? "라이브 바탕화면" : "Live Desktop Wallpaper", systemImage: "macwindow")
                    .font(.subheadline.weight(.semibold))
                Toggle(strings.wallpaperEnableToggle, isOn: configBinding(\.wallpaperEnabled))

                HStack {
                    Text(isKo ? "바탕화면 엔진 · 화면" : "Wallpaper Engine & View")
                    Spacer()
                    Picker("", selection: configBinding(\.wallpaperEngine)) {
                        Text("Metal").tag(SkyObservatoryEngine.meridian)
                        Text(isKo ? "클래식" : "Classic").tag(SkyObservatoryEngine.classic)
                    }
                    .labelsHidden()
                    .frame(width: 96)

                    if service.config.wallpaperEngine == .meridian {
                        meridianModePicker(selection: meridianModeBinding(\.wallpaperMeridianModeRaw))
                    } else {
                        classicModePicker(selection: configBinding(\.wallpaperMode))
                    }
                }

                HStack {
                    Text(isKo ? "바탕화면 새로고침 주기" : "Wallpaper Refresh Cadence")
                    Spacer()
                    fpsPicker(selection: configBinding(\.wallpaperFPS))
                }

                if service.config.wallpaperEngine == .meridian {
                    Toggle(
                        isKo ? "바탕화면 모드 자동 순환" : "Auto-cycle Wallpaper Modes",
                        isOn: configBinding(\.wallpaperCycleEnabled)
                    )
                    if service.config.wallpaperCycleEnabled {
                        HStack {
                            Text(isKo ? "바탕화면 화면 변경 주기" : "Wallpaper Mode Change Interval")
                            Spacer()
                            intervalPicker(selection: Binding(
                                get: { SkyObservatoryPhotoInterval.nearest(to: service.config.wallpaperCycleIntervalSeconds) },
                                set: { val in service.updateConfig { $0.wallpaperCycleIntervalSeconds = val.rawValue } }
                            ))
                        }
                    }
                } else if service.config.wallpaperMode == .nasaPhoto {
                    HStack {
                        Text(isKo ? "NASA 우주 사진 변경 주기" : "NASA Photo Change Interval")
                        Spacer()
                        intervalPicker(selection: Binding(
                            get: { SkyObservatoryPhotoInterval.nearest(to: service.config.nasaPhotoIntervalSeconds) },
                            set: { val in service.updateConfig { $0.nasaPhotoIntervalSeconds = val.rawValue } }
                        ))
                    }
                } else if service.config.wallpaperMode == .cycle {
                    HStack {
                        Text(isKo ? "클래식 3D 자동 순환 주기" : "Classic 3D Cycle Interval")
                        Spacer()
                        intervalPicker(selection: Binding(
                            get: { SkyObservatoryPhotoInterval.nearest(to: service.config.cycleIntervalSeconds) },
                            set: { val in service.updateConfig { $0.cycleIntervalSeconds = val.rawValue } }
                        ))
                    }
                }

                HStack(spacing: 16) {
                    Toggle(isKo ? "시계 표시" : "Show Clock", isOn: configBinding(\.wallpaperShowClock))
                    Toggle(isKo ? "정보 HUD" : "Show HUD", isOn: configBinding(\.wallpaperShowHUD))
                }
                Toggle(strings.wallpaperPauseFullscreenToggle, isOn: configBinding(\.wallpaperPauseOnFullscreen))
            }

            Divider()

            // B. Live Screen Saver
            VStack(alignment: .leading, spacing: 8) {
                Label(isKo ? "라이브 화면보호기 (스크린세이버)" : "Live Screen Saver", systemImage: "moon.stars")
                    .font(.subheadline.weight(.semibold))
                Toggle(strings.screenSaverEnableToggle, isOn: configBinding(\.screenSaverEnabled))

                HStack {
                    Text(strings.screenSaverIdleLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { SkyObservatoryIdleTimeout(rawValue: service.config.screenSaverIdleSeconds) ?? .fiveMinutes },
                        set: { newVal in service.updateConfig { $0.screenSaverIdleSeconds = newVal.rawValue } }
                    )) {
                        ForEach(SkyObservatoryIdleTimeout.allCases) { timeout in
                            Text(strings.idleLabel(timeout, language: l10n.language)).tag(timeout)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text(isKo ? "화면보호기 엔진 · 화면" : "Screen Saver Engine & View")
                    Spacer()
                    Picker("", selection: configBinding(\.screenSaverEngine)) {
                        Text("Metal").tag(SkyObservatoryEngine.meridian)
                        Text(isKo ? "클래식" : "Classic").tag(SkyObservatoryEngine.classic)
                    }
                    .labelsHidden()
                    .frame(width: 96)

                    if service.config.screenSaverEngine == .meridian {
                        meridianModePicker(selection: meridianModeBinding(\.screenSaverMeridianModeRaw))
                    } else {
                        classicModePicker(selection: configBinding(\.screenSaverMode))
                    }
                }

                HStack {
                    Text(isKo ? "화면보호기 새로고침 주기" : "Screen Saver Refresh Cadence")
                    Spacer()
                    fpsPicker(selection: configBinding(\.screenSaverFPS))
                }

                if service.config.screenSaverEngine == .meridian {
                    Toggle(
                        isKo ? "화면보호기 모드 자동 순환" : "Auto-cycle Screen Saver Modes",
                        isOn: configBinding(\.screenSaverCycleEnabled)
                    )
                    if service.config.screenSaverCycleEnabled {
                        HStack {
                            Text(isKo ? "화면보호기 화면 변경 주기" : "Screen Saver Change Interval")
                            Spacer()
                            intervalPicker(selection: Binding(
                                get: { SkyObservatoryPhotoInterval.nearest(to: service.config.screenSaverCycleIntervalSeconds) },
                                set: { val in service.updateConfig { $0.screenSaverCycleIntervalSeconds = val.rawValue } }
                            ))
                        }
                    }
                }

                HStack(spacing: 16) {
                    Toggle(isKo ? "시계 표시" : "Show Clock", isOn: configBinding(\.screenSaverShowClock))
                    Toggle(isKo ? "정보 HUD" : "Show HUD", isOn: configBinding(\.screenSaverShowHUD))
                }
            }

            Divider()

            // C. Lock Screen & Static Wallpaper Sync
            VStack(alignment: .leading, spacing: 8) {
                Label(isKo ? "잠금화면 · 정적 바탕화면 동기화 (모니터별 해상도 자동 맞춤)" : "Lock Screen & Static Wallpaper Sync (Per-Display Native Aspect)",
                      systemImage: "lock.display")
                    .font(.subheadline.weight(.semibold))
                Toggle(strings.lockScreenToggle, isOn: configBinding(\.lockScreenEnabled))

                HStack {
                    Text(isKo ? "잠금화면 엔진 · 화면" : "Lock Screen Engine & View")
                    Spacer()
                    Picker("", selection: configBinding(\.lockScreenEngine)) {
                        Text("Metal").tag(SkyObservatoryEngine.meridian)
                        Text(isKo ? "클래식" : "Classic").tag(SkyObservatoryEngine.classic)
                    }
                    .labelsHidden()
                    .frame(width: 96)

                    if service.config.lockScreenEngine == .meridian {
                        meridianModePicker(selection: meridianModeBinding(\.lockScreenMeridianModeRaw))
                    } else {
                        classicModePicker(selection: Binding(
                            get: { service.config.lockScreenClassicMode ?? service.config.wallpaperMode },
                            set: { val in service.updateConfig { $0.lockScreenClassicMode = val } }
                        ))
                    }
                }

                HStack {
                    Text(isKo ? "잠금화면 변경 주기" : "Lock Screen Change Interval")
                    Spacer()
                    Picker("", selection: Binding(
                        get: {
                            let secs = service.config.lockScreenSyncIntervalSecondsOverride
                                ?? Int(service.config.lockScreenSyncIntervalSeconds().rounded())
                            return SkyObservatoryLockScreenInterval.nearest(to: secs)
                        },
                        set: { val in
                            service.updateConfig { $0.lockScreenSyncIntervalSecondsOverride = val.rawValue }
                        }
                    )) {
                        ForEach(SkyObservatoryLockScreenInterval.allCases) { item in
                            Text(lockIntervalLabel(item)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Toggle(
                    isKo ? "잠금화면 변경 시마다 다음 화면·사진으로 자동 전환" : "Advance to next mode/photo on each Lock Screen refresh",
                    isOn: configBinding(\.lockScreenAutoCycle)
                )
                HStack(spacing: 6) {
                    Image(systemName: "clock.badge.xmark")
                        .foregroundStyle(.secondary)
                    Text(isKo
                         ? "잠금화면에서는 macOS 기본 시계와 겹치지 않도록 관측소 시계를 자동으로 숨깁니다."
                         : "The observatory clock is automatically hidden on Lock Screen snapshots so it never overlaps macOS’s native Lock Screen clock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    service.startScreenSaver(preview: true)
                } label: {
                    Label(strings.startScreenSaverButton, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    service.applyCurrentSkyAsStaticWallpaper(silent: false)
                } label: {
                    Label(
                        isKo ? "잠금화면·바탕화면 지금 적용" : "Sync Lock Screen & Wallpaper Now",
                        systemImage: "photo.on.rectangle.angled"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(service.isCapturingSnapshot)
            }

            if let msg = service.statusMessage, !msg.isEmpty {
                Text(msg).font(.caption).foregroundStyle(.secondary)
            }
            if let err = service.lastError, !err.isEmpty {
                Text(err).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 3. Crisp Retina Vector Clock Settings (Independent of Sky Refresh Cadence)

    private var clockTypographyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(isKo ? "시계 폰트 · 표시 설정 (Retina 벡터 · 실시간 독립 동작)" : "Clock Typography & Display (Retina Vector · Real-Time)",
                  systemImage: "clock.badge.checkmark")
                .font(.headline)

            Text(isKo
                 ? "시계는 배경 화면 새로고침 주기(5분·1시간·24시간 등)와 별개로 실제 시간에 맞춰 매초 부드럽게 갱신되며, 와이드 모니터에서도 늘어나거나 계단 현상 없이 선명하게 렌더링됩니다."
                 : "The vector clock always ticks in real time regardless of slow background refresh intervals (5m, 1h, 24h) and renders crisply at native Retina scale with zero stretching on ultrawide displays.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(isKo ? "시계 위치 · 스타일" : "Clock Style")
                Spacer()
                Picker("", selection: configBinding(\.clockStyle)) {
                    Text(isKo ? "깊이감 산맥 시계" : "Depth Behind Mountains").tag(SkyObservatoryClockStyle.depth)
                    Text(isKo ? "중앙 플로팅" : "Center Floating").tag(SkyObservatoryClockStyle.center)
                    Text(isKo ? "상단 중앙" : "Top Center").tag(SkyObservatoryClockStyle.top)
                    Text(isKo ? "우측 하단 미니멀" : "Bottom-Right Minimal").tag(SkyObservatoryClockStyle.corner)
                }
                .labelsHidden()
                .frame(width: 195)
            }

            HStack {
                Text(isKo ? "폰트 서체" : "Font Design")
                Spacer()
                Picker("", selection: configBinding(\.clockFontDesign)) {
                    Text(isKo ? "기본 (SF Pro)" : "Default (SF Pro)").tag(SkyObservatoryClockFontDesign.default)
                    Text(isKo ? "둥근체 (Rounded)" : "Rounded").tag(SkyObservatoryClockFontDesign.rounded)
                    Text(isKo ? "세리프 (Serif)" : "Serif").tag(SkyObservatoryClockFontDesign.serif)
                    Text(isKo ? "고정폭 (Mono)" : "Monospaced").tag(SkyObservatoryClockFontDesign.monospaced)
                }
                .labelsHidden()
                .frame(width: 195)
            }

            HStack {
                Text(isKo ? "폰트 굵기" : "Font Weight")
                Spacer()
                Picker("", selection: configBinding(\.clockFontWeight)) {
                    Text(isKo ? "아주 가늘게" : "Ultra Light").tag(SkyObservatoryClockFontWeight.ultraLight)
                    Text(isKo ? "가늘게" : "Thin").tag(SkyObservatoryClockFontWeight.thin)
                    Text(isKo ? "보통" : "Regular").tag(SkyObservatoryClockFontWeight.regular)
                    Text(isKo ? "굵게" : "Semibold").tag(SkyObservatoryClockFontWeight.semibold)
                }
                .labelsHidden()
                .frame(width: 195)
            }

            HStack(spacing: 16) {
                Toggle(isKo ? "24시간 표시" : "24-Hour Format", isOn: configBinding(\.clockUse24Hour))
                Toggle(isKo ? "초(:ss) 표시" : "Show Seconds", isOn: configBinding(\.clockShowSeconds))
                Toggle(isKo ? "날짜·도시 표시" : "Show Date & City", isOn: configBinding(\.clockShowDate))
            }

            HStack {
                Text(isKo ? "시계 크기 (\(Int((service.config.clockScale * 100).rounded()))%)" : "Clock Size (\(Int((service.config.clockScale * 100).rounded()))%)")
                Spacer()
                Slider(value: configBinding(\.clockScale), in: 0.6...1.5, step: 0.05)
                    .frame(width: 210)
            }

            HStack {
                Text(isKo ? "시계 투명도 (\(Int((service.config.clockOpacity * 100).rounded()))%)" : "Clock Opacity (\(Int((service.config.clockOpacity * 100).rounded()))%)")
                Spacer()
                Slider(value: configBinding(\.clockOpacity), in: 0.35...1.0, step: 0.05)
                    .frame(width: 210)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 4. Wide-Angle Optics, Brightness & Time Travel

    private var opticsAndTimeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(isKo ? "와이드 화각 · 밝기 · 시간 여행" : "Wide-Angle Optics, Brightness & Time Travel",
                  systemImage: "camera.aperture")
                .font(.headline)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isKo ? "지평선 시야각 (FOV): \(Int(meridian.settings.state.horizonFovDeg.rounded()))°"
                              : "Horizon Field of View: \(Int(meridian.settings.state.horizonFovDeg.rounded()))°")
                    Text(isKo ? "와이드 모니터에서는 늘어지지 않고 가로로 더 넓은 밤하늘과 별자리를 표시합니다."
                              : "Wider monitors expand horizontally to reveal more sky without stretching.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Slider(value: meridianBinding(\.horizonFovDeg), in: 42...105, step: 1)
                    .frame(width: 190)
            }

            HStack {
                Text(isKo ? "별 밝기 (\(Int((meridian.settings.state.starBrightness * 100).rounded()))%)"
                          : "Star Brightness (\(Int((meridian.settings.state.starBrightness * 100).rounded()))%)")
                Spacer()
                Slider(value: meridianBinding(\.starBrightness), in: 0.5...1.8, step: 0.05)
                    .frame(width: 190)
            }

            HStack {
                Text(isKo ? "천체 라벨 밀도 (\(Int((meridian.settings.state.labelDensity * 100).rounded()))%)"
                          : "Atlas Label Density (\(Int((meridian.settings.state.labelDensity * 100).rounded()))%)")
                Spacer()
                Slider(value: meridianBinding(\.labelDensity), in: 0.25...1.5, step: 0.05)
                    .frame(width: 190)
            }

            HStack {
                Text(isKo ? "광공해 수준 (\(Int((meridian.settings.state.lightPollutionLevel * 100).rounded()))%)"
                          : "Light Pollution (\(Int((meridian.settings.state.lightPollutionLevel * 100).rounded()))%)")
                Spacer()
                Slider(value: meridianBinding(\.lightPollutionLevel), in: 0.0...1.0, step: 0.05)
                    .frame(width: 190)
            }

            Divider()

            HStack(spacing: 8) {
                Text(isKo ? "시간 제어" : "Time Machine")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button(isKo ? "-1일" : "-1d") { meridian.settings.shiftTime(by: -86400); meridian.recomputeDerivedAstronomy() }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(isKo ? "-1시간" : "-1h") { meridian.settings.shiftTime(by: -3600); meridian.recomputeDerivedAstronomy() }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(meridian.settings.state.isTimePaused ? (isKo ? "재생" : "Resume") : (isKo ? "정지" : "Pause")) {
                    meridian.settings.toggleTimePaused()
                }
                .buttonStyle(.bordered).controlSize(.small)
                Button(isKo ? "+1시간" : "+1h") { meridian.settings.shiftTime(by: 3600); meridian.recomputeDerivedAstronomy() }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(isKo ? "+1일" : "+1d") { meridian.settings.shiftTime(by: 86400); meridian.recomputeDerivedAstronomy() }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(isKo ? "지금" : "Live") { meridian.settings.jumpToNow(); meridian.recomputeDerivedAstronomy() }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }

            HStack {
                Text(isKo ? "시간 흐름 배속" : "Time Speed Multiplier")
                Spacer()
                Picker("", selection: meridianBinding(\.timeSpeedMultiplier)) {
                    Text("1× (실시간)").tag(1.0)
                    Text("10×").tag(10.0)
                    Text("60× (1초=1분)").tag(60.0)
                    Text("600×").tag(600.0)
                    Text("3600× (1초=1시간)").tag(3600.0)
                }
                .labelsHidden()
                .frame(width: 170)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 5. Mode-Specific Controls (Metal + Classic 3D / NASA Photos)

    private var modeSpecificCard: some View {
        let mode = meridian.settings.state.mode
        return VStack(alignment: .leading, spacing: 12) {
            Label(
                previewEngine == .meridian
                    ? (isKo ? "Metal 관측소 세부 옵션 · \(mode.titleKo)" : "Metal Observatory Options · \(mode.titleEn)")
                    : (isKo ? "클래식 별그대 3D · NASA 사진 세부 옵션" : "Classic 3D & NASA Photo Options"),
                systemImage: "slider.horizontal.3"
            )
            .font(.headline)

            if previewEngine == .meridian {
                switch mode {
                case .horizon:
                    HStack {
                        Text(isKo ? "지평선 지형" : "Horizon Terrain")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { meridian.settings.state.terrainStyle },
                            set: { val in
                                meridian.settings.state.terrainStyle = val
                                Task { await meridian.refreshTerrainForCurrentCity() }
                            }
                        )) {
                            ForEach(HorizonTerrainStyle.allCases) { style in
                                Text(isKo ? style.labelKo : style.labelEn).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }
                    Toggle(isKo ? "대기 별 반짝임 (Twinkle)" : "Atmospheric Star Twinkle", isOn: meridianBinding(\.showAtmosphericTwinkle))

                case .livingEarth, .celestialSphere:
                    if mode == .livingEarth {
                        HStack {
                            Text(isKo ? "지구 영상 소스" : "Earth Feed Source")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { meridian.settings.state.earthSatellite },
                                set: { val in meridian.selectEarthSatellite(val) }
                            )) {
                                ForEach(LiveEarthSatellite.allCases) { sat in
                                    Text(isKo ? sat.titleKo : sat.titleEn).tag(sat)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }
                    }
                    Toggle(isKo ? "실시간 NASA VIIRS 구름 레이어" : "Live NASA VIIRS Cloud Layer", isOn: meridianBinding(\.showLiveClouds))
                    Toggle(isKo ? "실시간 NOAA OVATION 오로라" : "Live NOAA OVATION Aurora", isOn: meridianBinding(\.showLiveAurora))
                    Toggle(isKo ? "실시간 국제우주정거장 (ISS) 위치" : "Live ISS Orbital Marker", isOn: meridianBinding(\.showISSTrack))
                    Toggle(isKo ? "실시간 USGS 지진 · NASA EONET 폭풍/화산" : "Live USGS Earthquakes & EONET Events", isOn: meridianBinding(\.showEarthEvents))
                    Toggle(isKo ? "24시간 위성 타임랩스 모션" : "24h Satellite Timelapse Motion", isOn: Binding(
                        get: { meridian.settings.state.enableTimelapseMotion },
                        set: { val in
                            meridian.settings.state.enableTimelapseMotion = val
                            Task { await meridian.refreshActiveMediaFrame(includeTimelapse: val) }
                        }
                    ))

                case .liveSun:
                    HStack {
                        Text(isKo ? "태양 관측 채널" : "Solar Observatory Channel")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { meridian.settings.state.solarChannel },
                            set: { val in meridian.selectSolarChannel(val) }
                        )) {
                            ForEach(LiveSolarChannel.allCases) { ch in
                                Text(isKo ? ch.titleKo : ch.titleEn).tag(ch)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }
                    Toggle(isKo ? "24시간 태양 코로나 타임랩스 재생" : "24h Solar Corona Timelapse", isOn: Binding(
                        get: { meridian.settings.state.enableTimelapseMotion },
                        set: { val in
                            meridian.settings.state.enableTimelapseMotion = val
                            Task { await meridian.refreshActiveMediaFrame(includeTimelapse: val) }
                        }
                    ))

                case .deepSpaceGallery:
                    HStack {
                        let items = CatalogRepository.shared.gallery
                        let idx = items.isEmpty ? 0 : (abs(meridian.settings.state.galleryIndex) % items.count)
                        let current = items.isEmpty ? nil : items[idx]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(current.map { isKo ? $0.titleKo : $0.titleEn } ?? "Hubble / JWST")
                                .font(.callout.weight(.semibold))
                            if let current {
                                Text("\(current.telescope) · \(current.constellation)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button { meridian.nextGalleryItem() } label: {
                            Label(isKo ? "다음 우주 작품" : "Next Artwork", systemImage: "forward.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Toggle(isKo ? "부드러운 Ken Burns 패닝" : "Gentle Ken Burns Drift", isOn: meridianBinding(\.galleryKenBurns))
                    HStack {
                        Text(isKo ? "심우주 갤러리 자동 전환 주기" : "Gallery Auto-Advance Interval")
                        Spacer()
                        intervalPicker(selection: Binding(
                            get: { SkyObservatoryPhotoInterval.nearest(to: Int(meridian.settings.state.galleryRotationSeconds)) },
                            set: { val in
                                meridian.settings.state.galleryRotationSeconds = Double(val.rawValue)
                                meridian.rescheduleGalleryAndCycleTimers()
                            }
                        ))
                    }

                case .particleChamber, .solarSystem, .retroTerminal:
                    Text(isKo
                         ? "실시간 NOAA GOES 태양 입자 · JPL 소행성 근접 · 행성 궤도 데이터가 5분마다 자동 갱신됩니다."
                         : "Live NOAA GOES energetic particles, JPL close approaches, and planetary ephemeris refresh automatically every 5 minutes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                // Classic 별그대 3D & Curated NASA Space Photo Options
                HStack {
                    Text(strings.landscapeLabel)
                    Spacer()
                    Picker("", selection: configBinding(\.landscape)) {
                        Text(isKo ? "산 능선" : "Hills").tag(SkyObservatoryLandscape.hills)
                        Text(isKo ? "도시 스카이라인" : "City").tag(SkyObservatoryLandscape.city)
                        Text(isKo ? "바다 수평선" : "Sea").tag(SkyObservatoryLandscape.sea)
                        Text(isKo ? "없음" : "None").tag(SkyObservatoryLandscape.none)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                HStack {
                    Text(strings.lightPollutionLabel)
                    Spacer()
                    Picker("", selection: configBinding(\.lightPollution)) {
                        Text(isKo ? "시골 (맑은 밤하늘)" : "Rural").tag(SkyObservatoryLightPollution.rural)
                        Text(isKo ? "교외" : "Suburb").tag(SkyObservatoryLightPollution.suburb)
                        Text(isKo ? "도심" : "City").tag(SkyObservatoryLightPollution.city)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                HStack(spacing: 16) {
                    Toggle(strings.constellationsToggle, isOn: configBinding(\.showConstellations))
                    Toggle(strings.labelsToggle, isOn: configBinding(\.showLabels))
                }
                HStack(spacing: 16) {
                    Toggle(strings.milkyWayToggle, isOn: configBinding(\.showMilkyWay))
                    Toggle(strings.planetsToggle, isOn: configBinding(\.showPlanets))
                }
                HStack(spacing: 16) {
                    Toggle(strings.atmosphereToggle, isOn: configBinding(\.showAtmosphere))
                    Toggle(strings.horizonToggle, isOn: configBinding(\.showHorizon))
                }
                HStack(spacing: 16) {
                    Toggle(strings.observerMarkerToggle, isOn: configBinding(\.showObserverMarker))
                    Toggle(strings.autoDriftToggle, isOn: configBinding(\.autoDrift))
                }

                Divider()
                HStack(spacing: 16) {
                    Toggle(isKo ? "NASA 사진 캡션 표시" : "Show NASA Photo Caption", isOn: configBinding(\.nasaPhotoShowCaption))
                    Toggle(isKo ? "NASA 사진 Ken Burns 모션" : "NASA Photo Ken Burns Motion", isOn: configBinding(\.nasaPhotoKenBurns))
                }
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 6. Live Moments Feed

    private var liveMomentsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(isKo ? "지금 이 순간 (실시간 천문 하이라이트)" : "Live Cosmos Right Now",
                      systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await meridian.refreshAllLiveData() }
                } label: {
                    Label(isKo ? "새로고침" : "Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(meridian.isRefreshingFeeds)
            }

            if meridian.liveWorldMoments.isEmpty {
                Text(isKo ? "실시간 NOAA/NASA/USGS 천문 데이터를 불러오는 중…" : "Loading live NOAA/NASA/USGS telemetry…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(meridian.liveWorldMoments.prefix(4)) { moment in
                    Button {
                        previewEngine = .meridian
                        meridian.focusOnMoment(moment)
                    } label: {
                        HStack(spacing: 10) {
                            Text(moment.scaleLabel)
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(isKo ? moment.titleKo : moment.titleEn)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(isKo ? moment.detailKo : moment.detailEn)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.right.circle")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 7. Location Card (40 Cities + Custom Lat/Lon)

    private var locationCard: some View {
        let cities = CatalogRepository.shared.cities
        let activeCity = meridian.settings.currentCity
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(strings.locationSection, systemImage: "location.north.circle.fill")
                    .font(.headline)
                Spacer()
                Button {
                    locationService.detectCurrentLocation(applyGlobally: true) { _ in
                        syncCoordinateFields()
                    }
                } label: {
                    if locationService.isDetecting {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(isKo ? "위치 확인 중…" : "Detecting…")
                        }
                    } else {
                        Label(isKo ? "현재 위치 자동 감지" : "Detect Current Location", systemImage: "location.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(locationService.isDetecting)
            }

            HStack(spacing: 8) {
                Text(isKo ? "현재 표시 지역:" : "Active Location:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(isKo ? activeCity.ko : activeCity.en)
                    .font(.caption.weight(.semibold))
                Text(String(format: "(%.4f°, %.4f°)", activeCity.lat, activeCity.lon))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let msg = locationService.statusMessage {
                HStack(spacing: 8) {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(locationService.permissionDenied ? .orange : .secondary)
                    if locationService.permissionDenied {
                        Spacer()
                        Button(isKo ? "위치 권한 열기" : "Location Settings") {
                            locationService.openLocationPrivacySettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            HStack {
                Text(strings.cityPresetLabel)
                Spacer()
                Picker("", selection: Binding(
                    get: { meridian.settings.state.useCustomCoords ? "custom" : meridian.settings.state.cityID },
                    set: { id in
                        if id == "custom" {
                            meridian.settings.state.useCustomCoords = true
                        } else if let c = cities.first(where: { $0.id == id }) {
                            locationService.applyManualSelection(
                                nameKo: c.ko,
                                nameEn: c.en,
                                latitude: c.lat,
                                longitude: c.lon,
                                timeZoneIdentifier: MeridianMetalHub.timeZone(forCityID: c.id, lonDeg: c.lon).identifier
                            )
                            meridian.selectCity(c)
                            service.updateConfig {
                                $0.location = SkyObservatoryLocation(
                                    id: c.id, nameKo: c.ko, nameEn: c.en,
                                    latitude: c.lat, longitude: c.lon
                                )
                            }
                            syncCoordinateFields()
                        }
                    }
                )) {
                    ForEach(cities) { city in
                        Text(isKo ? "\(city.ko) (\(city.country))" : "\(city.en) (\(city.country))")
                            .tag(city.id)
                    }
                    Text(isKo ? "감지됨 / 사용자 좌표 (\(activeCity.ko))" : "Detected / Custom (\(activeCity.en))").tag("custom")
                }
                .labelsHidden()
                .frame(width: 240)
            }

            HStack(spacing: 10) {
                Text(strings.latitudeLabel).font(.caption).foregroundStyle(.secondary)
                TextField("37.3784", text: $customLatText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                Text(strings.longitudeLabel).font(.caption).foregroundStyle(.secondary)
                TextField("127.1145", text: $customLonText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                Button(strings.applyCustomLocationButton) {
                    applyCustomCoordinates()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 7.5. Living Earth — Atmosphere, Clouds & Global Intelligence Layers

    private var earthTelemetryCard: some View {
        let gt = meridian.liveBundle.globalTelemetry
        let eqCount = meridian.liveBundle.earthquakes.count
        let disasterTotal = meridian.liveBundle.naturalEvents.count + gt.totalDisastersCount
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    isKo ? "살아있는 지구 · 대기·구름·글로벌 실시간 관측" : "Living Earth · Atmosphere, Clouds & Global Telemetry",
                    systemImage: "globe.asia.australia.fill"
                )
                .font(.headline)
                Spacer()
                Button {
                    Task { await meridian.refreshAllLiveData() }
                } label: {
                    if meridian.isRefreshingFeeds {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label(isKo ? "실시간 갱신" : "Refresh Feeds", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(meridian.isRefreshingFeeds)
            }

            // Live Global Pulse Dashboard counters
            HStack(spacing: 8) {
                telemetryStatPill(
                    "✈",
                    label: isKo ? "항공기" : "Flights",
                    valueText: "\(gt.totalFlightsCount)",
                    tint: gt.flightsLiveOK ? .cyan : .secondary
                )
                telemetryStatPill(
                    "⚓",
                    label: gt.aisLiveOK ? (isKo ? "실시간 AIS" : "Live AIS") : (isKo ? "주요 항로" : "Sea Lanes"),
                    valueText: gt.aisLiveOK ? "\(gt.liveAISVesselsCount)+\(gt.maritimeCorridorsCount)" : "\(gt.maritimeCorridorsCount)",
                    tint: gt.aisLiveOK ? .mint : .secondary
                )
                telemetryStatPill(
                    "⚠",
                    label: isKo ? "분쟁·위기" : "Conflicts",
                    valueText: "\(gt.totalConflictsCount)",
                    tint: gt.conflictsLiveOK ? .red : .secondary
                )
                telemetryStatPill(
                    "🌋",
                    label: isKo ? "재난" : "Disasters",
                    valueText: "\(disasterTotal)",
                    tint: gt.disastersLiveOK ? .orange : .secondary
                )
                telemetryStatPill(
                    "●",
                    label: isKo ? "지진" : "Quakes",
                    valueText: "\(eqCount)",
                    tint: .yellow
                )
            }

            Divider()

            HStack(spacing: 16) {
                Toggle(isKo ? "지구 대기권 산란·림 글로우" : "Atmosphere Scattering & Rim Glow", isOn: meridianBinding(\.showEarthAtmosphere))
                Toggle(isKo ? "실시간 위성·시차 구름층" : "Live Satellite & Parallax Clouds", isOn: meridianBinding(\.showLiveClouds))
            }
            HStack(spacing: 16) {
                Toggle(isKo ? "실시간 항공기 · 군용기 (ADS-B)" : "Live Flights & Military (ADS-B)", isOn: meridianBinding(\.showEarthFlights))
                Toggle(isKo ? "해상 선박 · 주요 항로 (AIS)" : "Maritime Vessels & Lanes (AIS)", isOn: meridianBinding(\.showEarthShips))
            }
            HStack(spacing: 16) {
                Toggle(isKo ? "글로벌 분쟁 · 위기 경보" : "Global Conflict & Crisis Alerts", isOn: meridianBinding(\.showEarthConflicts))
                Toggle(isKo ? "지진·산불·화산·태풍 (USGS/GDACS/EONET)" : "Quakes, Wildfires & Storms", isOn: meridianBinding(\.showEarthEvents))
            }

            HStack {
                Text(isKo ? "지구 관측 센서 필터" : "Earth Visual Sensor Mode")
                Spacer()
                Picker("", selection: meridianBinding(\.earthSensorMode)) {
                    ForEach(EarthSensorMode.allCases) { mode in
                        Text(isKo ? mode.labelKo : mode.labelEn).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 420)
            }

            Text(isKo
                 ? "데이터 출처(API 키 불필요): NASA GIBS VIIRS 구름 · NOAA OVATION 오로라 · USGS 지진 · NASA EONET · UN GDACS 재난 · ADSB.lol/OpenSky 항공 · Digitraffic AIS 해상 · BBC/Al Jazeera 글로벌 분쟁 RSS"
                 : "Keyless open feeds: NASA GIBS VIIRS Clouds · NOAA OVATION · USGS Quakes · NASA EONET · UN GDACS · ADSB.lol/OpenSky Flights · Digitraffic AIS · BBC/Al Jazeera Conflict RSS")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func telemetryStatPill(_ icon: String, label: String, valueText: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(icon).font(.caption2)
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(valueText).font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tint.opacity(0.10), in: Capsule())
    }

    // MARK: - 8. Celestial Atlas Layers & Cosmic Soundscape

    private var atlasAndSoundCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(isKo ? "천체 아틀라스 레이어 · 사운드스케이프" : "Celestial Atlas Layers & Cosmic Soundscape",
                  systemImage: "sparkles")
                .font(.headline)

            HStack(spacing: 16) {
                Toggle(isKo ? "별 이름·분광색" : "Star Names", isOn: meridianBinding(\.showStarLabels))
                Toggle(isKo ? "별자리 선" : "Constellation Lines", isOn: meridianBinding(\.showConstellationLines))
            }
            HStack(spacing: 16) {
                Toggle(isKo ? "별자리 이름" : "Constellation Labels", isOn: meridianBinding(\.showConstellationLabels))
                Toggle(isKo ? "성단·성운·은하 (DSO)" : "Deep-Sky Objects (DSO)", isOn: meridianBinding(\.showDSOLabels))
            }
            HStack(spacing: 16) {
                Toggle(isKo ? "계절 성군 (대삼각형 등)" : "Seasonal Asterisms", isOn: meridianBinding(\.showAsterisms))
                Toggle(isKo ? "은하수" : "Milky Way", isOn: meridianBinding(\.showMilkyWay))
            }
            HStack(spacing: 16) {
                Toggle(isKo ? "행성·태양·달 라벨" : "Planet Labels", isOn: meridianBinding(\.showPlanetLabels))
                Toggle(isKo ? "야간 적색 시력 보호" : "Red Night Vision", isOn: meridianBinding(\.redNightVision))
            }

            Divider()

            Toggle(
                isKo ? "코스믹 사운드스케이프 (실시간 태양풍·자기폭풍 반응 앰비언트)" : "Cosmic Soundscape (Solar Wind Reactive Ambient)",
                isOn: Binding(
                    get: { meridian.settings.state.soundscapeEnabled },
                    set: { val in
                        meridian.settings.state.soundscapeEnabled = val
                        meridian.applySoundscapeSettings()
                    }
                )
            )

            if meridian.settings.state.soundscapeEnabled {
                HStack {
                    Text(isKo ? "음량" : "Volume")
                    Slider(
                        value: Binding(
                            get: { Double(meridian.settings.state.soundscapeVolume) },
                            set: { val in
                                meridian.settings.state.soundscapeVolume = Float(val)
                                meridian.applySoundscapeSettings()
                            }
                        ),
                        in: 0.05...1.0
                    )
                    .frame(width: 220)
                }
                Toggle(
                    isKo ? "태양풍 속도 음향화" : "Solar Wind Sonification",
                    isOn: Binding(
                        get: { meridian.settings.state.solarWindSonification },
                        set: { val in
                            meridian.settings.state.solarWindSonification = val
                            meridian.applySoundscapeSettings()
                        }
                    )
                )
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Reusable Pickers & Helpers

    private func meridianModePicker(selection: Binding<String>) -> some View {
        Picker("", selection: selection) {
            Text(isKo ? "미리보기와 동일" : "Same as Preview").tag("")
            ForEach(ObservatoryMode.allCases) { m in
                Text("\(m.scaleBadge) · \(isKo ? m.titleKo : m.titleEn)").tag(m.rawValue)
            }
        }
        .labelsHidden()
        .frame(width: 215)
    }

    private func classicModePicker(selection: Binding<SkyObservatoryViewMode>) -> some View {
        Picker("", selection: selection) {
            ForEach(SkyObservatoryViewMode.allCases) { m in
                Text(classicModeTitle(m)).tag(m)
            }
        }
        .labelsHidden()
        .frame(width: 215)
    }

    private func fpsPicker(selection: Binding<SkyObservatoryFPS>) -> some View {
        Picker("", selection: selection) {
            ForEach(SkyObservatoryFPS.allCases) { fps in
                Text(strings.fpsLabel(fps, language: l10n.language)).tag(fps)
            }
        }
        .labelsHidden()
        .frame(width: 215)
    }

    private func intervalPicker(selection: Binding<SkyObservatoryPhotoInterval>) -> some View {
        Picker("", selection: selection) {
            ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
            }
        }
        .labelsHidden()
        .frame(width: 175)
    }

    private func classicModeTitle(_ mode: SkyObservatoryViewMode) -> String {
        switch mode {
        case .ground:    return isKo ? "땅에서 본 하늘" : "Ground Sky"
        case .earth:     return isKo ? "지구 3D" : "Earth 3D"
        case .space:     return isKo ? "천구 3D" : "Celestial 3D"
        case .cycle:     return isKo ? "자동 순환" : "Auto Cycle"
        case .nasaPhoto: return isKo ? "NASA 사진" : "NASA Photos"
        }
    }

    private func lockIntervalLabel(_ item: SkyObservatoryLockScreenInterval) -> String {
        switch item {
        case .manual:          return isKo ? "수동 적용만" : "Manual Only"
        case .oneMinute:       return isKo ? "1분마다" : "Every 1 min"
        case .fiveMinutes:     return isKo ? "5분마다" : "Every 5 min"
        case .tenMinutes:      return isKo ? "10분마다" : "Every 10 min"
        case .fifteenMinutes:  return isKo ? "15분마다" : "Every 15 min"
        case .thirtyMinutes:   return isKo ? "30분마다" : "Every 30 min"
        case .oneHour:         return isKo ? "1시간마다" : "Every 1 hour"
        case .threeHours:      return isKo ? "3시간마다" : "Every 3 hours"
        case .sixHours:        return isKo ? "6시간마다" : "Every 6 hours"
        case .twelveHours:     return isKo ? "12시간마다" : "Every 12 hours"
        case .twentyFourHours: return isKo ? "24시간마다" : "Every 24 hours"
        }
    }

    private func configBinding<T: Equatable>(_ keyPath: WritableKeyPath<SkyObservatoryConfig, T>) -> Binding<T> {
        Binding(
            get: { service.config[keyPath: keyPath] },
            set: { newVal in
                service.updateConfig { cfg in
                    cfg[keyPath: keyPath] = newVal
                }
            }
        )
    }

    private func meridianModeBinding(_ keyPath: WritableKeyPath<SkyObservatoryConfig, String?>) -> Binding<String> {
        Binding(
            get: { service.config[keyPath: keyPath] ?? "" },
            set: { newVal in
                service.updateConfig { cfg in
                    cfg[keyPath: keyPath] = newVal.isEmpty ? nil : newVal
                }
            }
        )
    }

    private func meridianBinding<T: Equatable>(_ keyPath: WritableKeyPath<MeridianSettings.Snapshot, T>) -> Binding<T> {
        Binding(
            get: { meridian.settings.state[keyPath: keyPath] },
            set: { newVal in
                meridian.settings.state[keyPath: keyPath] = newVal
                meridian.onVisualChange?()
            }
        )
    }

    private func syncCoordinateFields() {
        let c = meridian.settings.currentCity
        customLatText = String(format: "%.4f", c.lat)
        customLonText = String(format: "%.4f", c.lon)
    }

    private func applyCustomCoordinates() {
        guard let lat = Double(customLatText.trimmingCharacters(in: .whitespaces)),
              let lon = Double(customLonText.trimmingCharacters(in: .whitespaces)),
              lat.isFinite, lon.isFinite else { return }
        let clampedLat = SkyObservatoryLocation.clampedLatitude(lat)
        let clampedLon = SkyObservatoryLocation.clampedLongitude(lon)
        let district = MacSuiteLocationSupport.nearestKoreanDistrict(latitude: clampedLat, longitude: clampedLon)
        let nameKo = district?.nameKo ?? String(format: "%.2f°, %.2f°", clampedLat, clampedLon)
        let nameEn = district?.nameEn ?? String(format: "%.2f°, %.2f°", clampedLat, clampedLon)
        locationService.applyManualSelection(
            nameKo: nameKo,
            nameEn: nameEn,
            latitude: clampedLat,
            longitude: clampedLon,
            timeZoneIdentifier: district != nil ? "Asia/Seoul" : nil
        )
        meridian.setCustomCoordinates(
            lat: clampedLat,
            lon: clampedLon,
            nameKo: district?.nameKo,
            nameEn: district?.nameEn,
            timeZoneIdentifier: district != nil ? "Asia/Seoul" : nil
        )
        service.updateConfig {
            if let d = district {
                $0.location = SkyObservatoryLocation(
                    id: d.id,
                    nameKo: d.nameKo,
                    nameEn: d.nameEn,
                    latitude: clampedLat,
                    longitude: clampedLon,
                    timeZoneIdentifier: "Asia/Seoul"
                )
            } else {
                $0.location = SkyObservatoryLocation.custom(name: "", latitude: clampedLat, longitude: clampedLon)
            }
        }
        syncCoordinateFields()
    }
}
