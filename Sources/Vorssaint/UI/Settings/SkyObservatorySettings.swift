// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct SkyObservatorySettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = SkyObservatoryService.shared
    @State private var meridian = MeridianObservatoryCoordinator.shared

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
                         ? "10⁻¹⁵ m 입자 안개상자부터 55 km 실제 지형 지평선·살아있는 지구·태양 코로나 타임랩스·4K 심우주까지, 선택한 화면을 모든 모니터(확장 보조 포함)의 바탕화면·잠금화면·화면보호기에 실시간으로 반영합니다."
                         : "From a 10⁻¹⁵ m live cosmic-ray chamber through real 55 km DEM horizons, living Earth with VIIRS clouds, 24h solar corona timelapses, and 4K deep space — applied live across Wallpaper, Lock Screen, and Screen Saver on every display.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                previewAndScaleCard
                unifiedSurfaceCard
                modeSpecificCard
                liveMomentsCard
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
            meridian.syncAppLanguage(l10n.language)
            meridian.startServicesIfNeeded()
            syncCoordinateFields()
        }
        .onChange(of: meridian.settings.state.cityID) { _, _ in
            syncCoordinateFields()
        }
    }

    // MARK: - Live 60fps Metal Preview & Powers-of-Ten Scale Ladder

    private var previewAndScaleCard: some View {
        let mode = meridian.settings.state.mode
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(isKo ? "실시간 60fps Metal 관측소 미리보기" : "Live 60fps Metal Observatory Preview",
                      systemImage: mode.sfSymbol)
                    .font(.headline)
                Spacer()
                Text("\(mode.scaleBadge) · \(isKo ? mode.titleKo : mode.titleEn)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .topTrailing) {
                MeridianObservatoryCompositeView(
                    coordinator: meridian,
                    isInteractive: true,
                    isPausedExternally: false,
                    showHUD: true,
                    isScreenSaver: false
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
                    Image(systemName: "scope")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.title)
                            .font(.callout.weight(.semibold))
                        if let sub = target.subtitle {
                            Text(sub)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        meridian.selectedTarget = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // 7+1 Powers-of-Ten Mode Grid
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(ObservatoryMode.allCases) { item in
                    let selected = (item == mode)
                    Button {
                        service.selectMeridianMode(item, activateAllIfOff: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Image(systemName: item.sfSymbol)
                                    .font(.caption)
                                Text(item.scaleBadge)
                                    .font(.caption2.monospaced().weight(.bold))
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
                    service.setUnifiedObservatoryEnabled(true, mode: mode)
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
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(strings.zoomOutButton)

                Button {
                    var cam = meridian.settings.camera(for: mode)
                    cam.zoom *= 1.18
                    meridian.settings.setCamera(cam, for: mode)
                    meridian.onVisualChange?()
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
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

    // MARK: - Unified Wallpaper, Lock Screen & Screen Saver Card

    private var unifiedSurfaceCard: some View {
        let count = max(1, service.connectedDisplayCount)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(isKo ? "바탕화면 · 잠금화면 · 화면보호기 (모든 모니터)" : "Wallpaper, Lock Screen & Screen Saver (All Displays)",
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
                isKo ? "별그대 관측소 전체 사용 (바탕화면 · 잠금화면 · 화면보호기 · 모든 모니터 일괄 반영)"
                     : "Enable Sky Observatory Everywhere (Wallpaper, Lock Screen & Screen Saver on All Displays)",
                isOn: Binding(
                    get: { service.isUnifiedObservatoryActive },
                    set: { enabled in service.setUnifiedObservatoryEnabled(enabled) }
                )
            )
            .font(.callout.weight(.semibold))

            Divider()

            Toggle(strings.wallpaperEnableToggle, isOn: configBinding(\.wallpaperEnabled))
            Toggle(strings.lockScreenToggle, isOn: configBinding(\.lockScreenEnabled))
            Toggle(strings.screenSaverEnableToggle, isOn: configBinding(\.screenSaverEnabled))

            HStack {
                Text(strings.wallpaperFPSLabel)
                Spacer()
                Picker("", selection: meridianBinding(\.refreshCadence)) {
                    ForEach(RefreshCadence.allCases) { cadence in
                        Text(isKo ? cadence.labelKo : cadence.labelEn).tag(cadence)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }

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

            Toggle(strings.wallpaperPauseFullscreenToggle, isOn: configBinding(\.wallpaperPauseOnFullscreen))
            Toggle(strings.wallpaperHUDToggle, isOn: configBinding(\.wallpaperShowHUD))
            Toggle(strings.screenSaverHUDToggle, isOn: configBinding(\.screenSaverShowHUD))

            Toggle(
                isKo ? "7단계 우주 스케일 자동 순환 (입자멍 → 지평선 → 지구 → 천구 → 태양 → 태양계 → 심우주)"
                     : "Auto-cycle through the 7 Powers-of-Ten cosmic scales",
                isOn: Binding(
                    get: { meridian.settings.state.autoCycleModes },
                    set: { val in
                        meridian.settings.state.autoCycleModes = val
                        meridian.rescheduleGalleryAndCycleTimers()
                    }
                )
            )

            if meridian.settings.state.autoCycleModes {
                HStack {
                    Text(strings.wallpaperCycleIntervalLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { SkyObservatoryPhotoInterval.nearest(to: Int(meridian.settings.state.autoCycleIntervalSeconds)) },
                        set: { val in
                            meridian.settings.state.autoCycleIntervalSeconds = Double(val.rawValue)
                            meridian.rescheduleGalleryAndCycleTimers()
                        }
                    )) {
                        ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                            Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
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
                        service.isCapturingSnapshot
                            ? strings.staticWallpaperApplying
                            : (isKo ? "잠금화면·정지 배경 지금 동기화" : "Sync Lock Screen & Static Now"),
                        systemImage: "camera.aperture"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(service.isCapturingSnapshot)

                Spacer()
            }

            Text(strings.screenSaverDismissHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let status = service.statusMessage, !status.isEmpty {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = service.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Mode-Specific Controls

    private var modeSpecificCard: some View {
        let mode = meridian.settings.state.mode
        return VStack(alignment: .leading, spacing: 12) {
            Label(isKo ? "모드별 세부 설정 (\(mode.titleKo))" : "Mode Controls (\(mode.titleEn))",
                  systemImage: "slider.horizontal.3")
                .font(.headline)

            if mode == .horizon {
                HStack {
                    Text(strings.landscapeLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { meridian.settings.state.terrainStyle },
                        set: { meridian.selectTerrainStyle($0) }
                    )) {
                        ForEach(HorizonTerrainStyle.allCases) { st in
                            Text(isKo ? st.labelKo : st.labelEn).tag(st)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }
                Toggle(isKo ? "산 능선 뒤 Depth-Effect 천문시계 표시" : "Show Depth-Effect Clock behind mountain ridge",
                       isOn: meridianBinding(\.showDepthClock))
            } else if mode == .livingEarth {
                HStack {
                    Text(isKo ? "지구 영상 소스" : "Earth Imagery Source")
                    Spacer()
                    Picker("", selection: Binding(
                        get: { meridian.settings.state.earthSatellite },
                        set: { meridian.selectEarthSatellite($0) }
                    )) {
                        ForEach(LiveEarthSatellite.allCases) { sat in
                            Text(isKo ? sat.titleKo : sat.titleEn).tag(sat)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }
                Toggle(isKo ? "NASA VIIRS 실시간 글로벌 구름층" : "Live NASA VIIRS global cloud layer",
                       isOn: meridianBinding(\.showLiveClouds))
                Toggle(isKo ? "NOAA 실시간 오로라 오발 표시" : "Live NOAA aurora oval",
                       isOn: meridianBinding(\.showLiveAurora))
                Toggle(isKo ? "ISS 국제우주정거장 실시간 궤도 표시" : "Live ISS orbital track",
                       isOn: meridianBinding(\.showISSTrack))
                Toggle(isKo ? "USGS 지진 파동 · NASA EONET 자연재해 표시" : "Live USGS earthquakes & NASA EONET events",
                       isOn: meridianBinding(\.showEarthEvents))
            } else if mode == .liveSun {
                HStack {
                    Text(isKo ? "태양 관측 채널 (SDO / SUVI / CCOR / LASCO)" : "Solar Channel (SDO / SUVI / CCOR / LASCO)")
                    Spacer()
                    Picker("", selection: Binding(
                        get: { meridian.settings.state.solarChannel },
                        set: { meridian.selectSolarChannel($0) }
                    )) {
                        ForEach(LiveSolarChannel.allCases) { ch in
                            Text(isKo ? ch.titleKo : ch.titleEn).tag(ch)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 270)
                }
                Toggle(isKo ? "24시간 실시간 태양 타임랩스 모션" : "24-hour animated solar timelapse motion",
                       isOn: Binding(
                           get: { meridian.settings.state.enableTimelapseMotion },
                           set: { val in
                               meridian.settings.state.enableTimelapseMotion = val
                               Task { await meridian.refreshActiveMediaFrame() }
                           }
                       ))
            } else if mode == .deepSpaceGallery {
                HStack {
                    Text(strings.nasaPhotoIntervalLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { SkyObservatoryPhotoInterval.nearest(to: Int(meridian.settings.state.galleryRotationSeconds)) },
                        set: { val in
                            meridian.settings.state.galleryRotationSeconds = Double(val.rawValue)
                            meridian.rescheduleGalleryAndCycleTimers()
                        }
                    )) {
                        ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                            Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                Toggle(strings.nasaPhotoKenBurnsToggle, isOn: meridianBinding(\.galleryKenBurns))
                HStack(spacing: 8) {
                    Button {
                        meridian.previousGalleryItem()
                    } label: {
                        Label(isKo ? "이전 사진" : "Previous", systemImage: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        meridian.nextGalleryItem()
                    } label: {
                        Label(strings.nasaNextRandomButton, systemImage: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                }
            } else {
                Text(isKo
                     ? "현재 모드(\(mode.titleKo))는 NOAA/NASA/JPL 실시간 천문 데이터와 9,096개 별·88개 별자리 카탈로그로 60fps Metal 셰이더에서 실시간 렌더링됩니다."
                     : "\(mode.titleEn) renders live in 60fps Metal from NOAA/NASA/JPL telemetry and the 9,096-star / 88-constellation catalog.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Right Now Live Cosmic Moments

    private var liveMomentsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(isKo ? "지금 이 순간 (실시간 우주·지구 피드)" : "Right Now (Live Earth & Space Moments)",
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

    // MARK: - Location Card (40 Cities + Custom Lat/Lon)

    private var locationCard: some View {
        let cities = CatalogRepository.shared.cities
        return VStack(alignment: .leading, spacing: 12) {
            Label(strings.locationSection, systemImage: "location.circle")
                .font(.headline)

            HStack {
                Text(strings.cityPresetLabel)
                Spacer()
                Picker("", selection: Binding(
                    get: { meridian.settings.state.cityID },
                    set: { id in
                        if let city = cities.first(where: { $0.id == id }) {
                            meridian.selectCity(city)
                        }
                    }
                )) {
                    ForEach(cities) { city in
                        Text(isKo ? "\(city.ko) (\(city.country))" : "\(city.en) (\(city.country))").tag(city.id)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }

            HStack(spacing: 10) {
                Text(strings.latitudeLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("37.5665", text: $customLatText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)

                Text(strings.longitudeLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("126.9780", text: $customLonText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)

                Spacer()

                Button(strings.applyCustomLocationButton) {
                    applyCustomCoordinates()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Celestial Atlas Layers & Cosmic Soundscape

    private var atlasAndSoundCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(strings.appearanceSection, systemImage: "sparkles")
                .font(.headline)

            Toggle(strings.constellationsToggle, isOn: meridianBinding(\.showConstellationLines))
            Toggle(isKo ? "별자리 이름 표시" : "Show constellation names", isOn: meridianBinding(\.showConstellationLabels))
            Toggle(strings.labelsToggle, isOn: meridianBinding(\.showStarLabels))
            Toggle(isKo ? "계절별 길잡이 별무리 표시 (북두칠성 · 대삼각형)" : "Show seasonal asterisms", isOn: meridianBinding(\.showAsterisms))
            Toggle(isKo ? "심우주 천체 (성운·은하·성단 DSO) 표시" : "Show deep-sky objects (DSO)", isOn: meridianBinding(\.showDSOLabels))
            Toggle(strings.planetsToggle, isOn: meridianBinding(\.showPlanetLabels))
            Toggle(strings.milkyWayToggle, isOn: meridianBinding(\.showMilkyWay))
            Toggle(isKo ? "별빛 대기 반짝임 효과" : "Atmospheric star twinkle", isOn: meridianBinding(\.showAtmosphericTwinkle))
            Toggle(isKo ? "우주 텔레메트리 HUD 카드 표시" : "Show telemetry HUD card", isOn: meridianBinding(\.showTelemetryHUD))

            Divider()

            Toggle(
                isKo ? "우주 사운드스케이프 (실시간 태양풍 소니피케이션)" : "Cosmic Soundscape (Live Solar-Wind Sonification)",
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
                    Spacer()
                    Slider(
                        value: Binding(
                            get: { meridian.settings.state.soundscapeVolume },
                            set: { val in
                                meridian.settings.state.soundscapeVolume = val
                                meridian.applySoundscapeSettings()
                            }
                        ),
                        in: 0.05...1.0
                    )
                    .frame(width: 200)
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

    // MARK: - Bindings & Helpers

    private func configBinding<T: Equatable>(_ keyPath: WritableKeyPath<SkyObservatoryConfig, T>) -> Binding<T> {
        Binding(
            get: { service.config[keyPath: keyPath] },
            set: { newValue in service.updateConfig { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func meridianBinding<T: Equatable>(_ keyPath: WritableKeyPath<MeridianSettings.Snapshot, T>) -> Binding<T> {
        Binding(
            get: { meridian.settings.state[keyPath: keyPath] },
            set: { newValue in
                meridian.settings.state[keyPath: keyPath] = newValue
                meridian.onVisualChange?()
            }
        )
    }

    private func syncCoordinateFields() {
        let city = meridian.settings.currentCity
        let posix = Locale(identifier: "en_US_POSIX")
        customLatText = String(format: "%.4f", locale: posix, city.lat)
        customLonText = String(format: "%.4f", locale: posix, city.lon)
    }

    private func applyCustomCoordinates() {
        guard let lat = Double(customLatText.trimmingCharacters(in: .whitespaces)),
              let lon = Double(customLonText.trimmingCharacters(in: .whitespaces)) else {
            return
        }
        meridian.setCustomCoordinates(lat: lat, lon: lon)
    }
}
