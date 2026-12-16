// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct SkyObservatorySettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = SkyObservatoryService.shared
    @StateObject private var previewBridge = SkyObservatoryPreviewBridge()

    @State private var previewMode: SkyObservatoryViewMode = .earth
    @State private var customLatText = ""
    @State private var customLonText = ""

    private var strings: SkyObservatoryStrings {
        FeatureStrings.skyObservatory(l10n.language)
    }

    var body: some View {
        let isKo = l10n.language == .ko
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                previewCard(isKo: isKo)
                wallpaperCard(isKo: isKo)
                screenSaverCard(isKo: isKo)
                nasaGalleryCard(isKo: isKo)
                locationCard(isKo: isKo)
                appearanceCard(isKo: isKo)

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
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            previewMode = service.config.wallpaperMode == .cycle ? .earth : service.config.wallpaperMode
            syncCoordinateFields()
            if previewMode == .nasaPhoto || service.config.wallpaperMode == .nasaPhoto || service.config.screenSaverMode == .nasaPhoto {
                service.ensureInitialNASAPhotoLoaded()
            }
        }
        .onChange(of: service.config.location) { _, _ in
            syncCoordinateFields()
        }
        .onChange(of: previewMode) { _, newMode in
            if newMode == .nasaPhoto {
                service.ensureInitialNASAPhotoLoaded()
            }
        }
    }

    // MARK: - Live 3D & NASA Photo Preview Card

    private func previewCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(strings.previewSection, systemImage: previewMode.symbolName)
                    .font(.headline)
                Spacer()
                Text(previewMode == .nasaPhoto
                     ? (service.currentNASAPhoto?.credit ?? "NASA")
                     : service.config.location.displayName(language: l10n.language))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .topTrailing) {
                if previewMode == .nasaPhoto {
                    nasaPreviewSurface(isKo: isKo)
                } else {
                    SkyObservatoryPreviewView(
                        config: service.config,
                        mode: previewMode,
                        language: l10n.language,
                        bridge: previewBridge,
                        onCameraChange: { update in
                            service.applyPreviewCamera(update)
                        }
                    )
                }
            }
            .frame(height: 270)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                Text(strings.modeLabel(previewMode))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(10)
            }

            HStack(spacing: 6) {
                ForEach([SkyObservatoryViewMode.ground, .earth, .space, .nasaPhoto]) { mode in
                    Button {
                        previewMode = mode
                    } label: {
                        Label(shortPreviewTabLabel(mode, isKo: isKo), systemImage: mode.symbolName)
                            .font(.callout.weight(previewMode == mode ? .semibold : .regular))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(previewMode == mode ? .accentColor : .secondary)
                }
            }

            if previewMode == .nasaPhoto {
                HStack(spacing: 8) {
                    Button {
                        service.nextRandomNASAPhoto()
                    } label: {
                        Label(strings.nasaNextRandomButton, systemImage: "shuffle")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.isLoadingNASAPhoto)

                    if let sourceURL = service.currentNASAPhoto?.validatedSourceURL {
                        Button {
                            NSWorkspace.shared.open(sourceURL)
                        } label: {
                            Label(strings.nasaOpenSourceButton, systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()

                    Text(String(format: strings.nasaCatalogSummaryFormat, locale: l10n.language == .ko ? Locale(identifier: "ko_KR") : Locale(identifier: "en_US"), service.nasaCatalogCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 8) {
                    Text(cameraReadout(for: previewMode, isKo: isKo))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        previewBridge.zoomOut()
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(strings.zoomOutButton)

                    Button {
                        previewBridge.zoomIn()
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(strings.zoomInButton)

                    Button(strings.resetViewButton) {
                        service.resetCamera(for: previewMode)
                        previewBridge.resetCamera(for: previewMode)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Text(strings.previewHint)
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

    private func nasaPreviewSurface(isKo: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.008, green: 0.016, blue: 0.039)

            if let image = service.currentNASAImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(strings.nasaLoadingPhoto)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            LinearGradient(
                colors: [Color.black.opacity(0.75), Color.black.opacity(0.18), .clear],
                startPoint: .bottom,
                endPoint: .top
            )
            .frame(height: 110)

            if let photo = service.currentNASAPhoto {
                VStack(alignment: .leading, spacing: 3) {
                    Text(photo.displayTitle(language: l10n.language))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if !photo.catalogId.isEmpty {
                            Text("✦ \(photo.catalogId)")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.cyan.opacity(0.42), in: Capsule())
                        }

                        Text(photo.credit)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.75), in: Capsule())

                        if let dist = SkyObservatoryNASACatalog.formattedDistance(photo.distanceLy, language: l10n.language) {
                            Text(dist)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                        }

                        let sub = photo.displaySubtitle(language: l10n.language)
                        if !sub.isEmpty && sub != photo.displayTitle(language: l10n.language) {
                            Text(sub)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private func shortPreviewTabLabel(_ mode: SkyObservatoryViewMode, isKo: Bool) -> String {
        switch mode {
        case .ground: return isKo ? "땅의 하늘" : "Ground"
        case .earth: return isKo ? "지구" : "Earth"
        case .space: return isKo ? "천구" : "Sphere"
        case .nasaPhoto: return isKo ? "NASA 사진" : "NASA Photos"
        case .cycle: return strings.modeCycle
        }
    }

    private func cameraReadout(for mode: SkyObservatoryViewMode, isKo: Bool) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        switch mode {
        case .ground:
            let az = Int(service.config.azimuth.rounded())
            let alt = Int(service.config.altitude.rounded())
            let fov = Int(service.config.fov.rounded())
            return isKo
                ? "저장된 시점 · 방위 \(az)° · 고도 \(alt)° · 시야각 \(fov)°"
                : "Saved view · Az \(az)° · Alt \(alt)° · FOV \(fov)°"
        case .earth:
            let dist = String(format: "%.2f", locale: posix, service.config.earthDistance)
            let zoomRatio = String(format: "%.1f", locale: posix, SkyObservatoryConfig.defaultEarthDistance / max(service.config.earthDistance, 0.1))
            return isKo
                ? "저장된 지구 확대 · \(zoomRatio)× (거리 \(dist))"
                : "Saved Earth zoom · \(zoomRatio)× (dist \(dist))"
        case .space:
            let dist = String(format: "%.1f", locale: posix, service.config.spaceDistance)
            let zoomRatio = String(format: "%.1f", locale: posix, SkyObservatoryConfig.defaultSpaceDistance / max(service.config.spaceDistance, 0.1))
            return isKo
                ? "저장된 천구 확대 · \(zoomRatio)× (거리 \(dist))"
                : "Saved Sphere zoom · \(zoomRatio)× (dist \(dist))"
        case .cycle, .nasaPhoto:
            return strings.previewCameraSyncedNote
        }
    }

    // MARK: - Live Desktop Wallpaper Card

    private func wallpaperCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(strings.wallpaperSection, systemImage: "macwindow.on.rectangle")
                    .font(.headline)
                Spacer()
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

            Toggle(strings.wallpaperEnableToggle, isOn: binding(\.wallpaperEnabled))

            HStack {
                Text(strings.wallpaperModeLabel)
                Spacer()
                Picker("", selection: binding(\.wallpaperMode)) {
                    ForEach(SkyObservatoryViewMode.allCases) { mode in
                        Text(strings.modeLabel(mode)).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }

            if service.config.wallpaperMode == .cycle {
                HStack {
                    Text(strings.wallpaperCycleIntervalLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { SkyObservatoryPhotoInterval.nearest(to: service.config.cycleIntervalSeconds) },
                        set: { newVal in service.updateConfig { $0.cycleIntervalSeconds = newVal.rawValue } }
                    )) {
                        ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                            Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            } else if service.config.wallpaperMode == .nasaPhoto {
                HStack {
                    Text(strings.nasaPhotoIntervalLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { SkyObservatoryPhotoInterval(rawValue: service.config.nasaPhotoIntervalSeconds) ?? .fiveMinutes },
                        set: { newVal in service.updateConfig { $0.nasaPhotoIntervalSeconds = newVal.rawValue } }
                    )) {
                        ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                            Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }

            HStack(spacing: 8) {
                Label(strings.wallpaperAllDisplaysToggle, systemImage: "display.2")
                    .font(.callout)
                Spacer()
                let count = max(1, service.connectedDisplayCount)
                Text(isKo ? "현재 \(count)대 적용" : "\(count) display\(count == 1 ? "" : "s")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            if !service.config.wallpaperMode.isNASAPhotoMode {
                HStack {
                    Text(strings.wallpaperFPSLabel)
                    Spacer()
                    Picker("", selection: binding(\.wallpaperFPS)) {
                        ForEach(SkyObservatoryFPS.allCases) { fps in
                            Text(strings.fpsLabel(fps, language: l10n.language)).tag(fps)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
            }

            Toggle(strings.wallpaperPauseFullscreenToggle, isOn: binding(\.wallpaperPauseOnFullscreen))
            Toggle(strings.wallpaperHUDToggle, isOn: binding(\.wallpaperShowHUD))

            VStack(alignment: .leading, spacing: 4) {
                Toggle(strings.lockScreenToggle, isOn: binding(\.lockScreenEnabled))
                Text(strings.lockScreenCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    service.applyCurrentSkyAsStaticWallpaper(mode: previewMode)
                } label: {
                    Label(
                        service.isCapturingSnapshot
                            ? strings.staticWallpaperApplying
                            : (previewMode == .nasaPhoto ? strings.applyNASAPhotoStaticButton : strings.applyStaticWallpaperButton),
                        systemImage: previewMode == .nasaPhoto ? "photo.badge.checkmark" : "camera.aperture"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(service.isCapturingSnapshot)

                Spacer()
            }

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

    // MARK: - Live Screen Saver Card

    private func screenSaverCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(strings.screenSaverSection, systemImage: "sparkles.tv")
                .font(.headline)

            Toggle(strings.screenSaverEnableToggle, isOn: binding(\.screenSaverEnabled))

            HStack {
                Text(strings.screenSaverModeLabel)
                Spacer()
                Picker("", selection: binding(\.screenSaverMode)) {
                    ForEach(SkyObservatoryViewMode.allCases) { mode in
                        Text(strings.modeLabel(mode)).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }

            if service.config.screenSaverMode == .cycle {
                HStack {
                    Text(strings.wallpaperCycleIntervalLabel)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { SkyObservatoryPhotoInterval.nearest(to: service.config.cycleIntervalSeconds) },
                        set: { newVal in service.updateConfig { $0.cycleIntervalSeconds = newVal.rawValue } }
                    )) {
                        ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                            Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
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

            if !service.config.screenSaverMode.isNASAPhotoMode {
                HStack {
                    Text(strings.screenSaverFPSLabel)
                    Spacer()
                    Picker("", selection: binding(\.screenSaverFPS)) {
                        ForEach(SkyObservatoryFPS.allCases) { fps in
                            Text(strings.fpsLabel(fps, language: l10n.language)).tag(fps)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
            }

            Toggle(strings.screenSaverHUDToggle, isOn: binding(\.screenSaverShowHUD))

            Divider()

            HStack(spacing: 12) {
                Button {
                    service.startScreenSaver(preview: true)
                } label: {
                    Label(strings.startScreenSaverButton, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)

                Text(strings.screenSaverDismissHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - NASA Random Space Photo Gallery Card

    private func nasaGalleryCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(strings.nasaGallerySection, systemImage: "photo.stack.fill")
                .font(.headline)

            Text(String(format: strings.nasaCatalogSummaryFormat, locale: isKo ? Locale(identifier: "ko_KR") : Locale(identifier: "en_US"), service.nasaCatalogCount))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Text(strings.nasaPhotoIntervalLabel)
                Spacer()
                Picker("", selection: Binding(
                    get: { SkyObservatoryPhotoInterval(rawValue: service.config.nasaPhotoIntervalSeconds) ?? .fiveMinutes },
                    set: { newVal in service.updateConfig { $0.nasaPhotoIntervalSeconds = newVal.rawValue } }
                )) {
                    ForEach(SkyObservatoryPhotoInterval.allCases) { interval in
                        Text(strings.photoIntervalLabel(interval, language: l10n.language)).tag(interval)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
            }

            Toggle(strings.nasaPhotoCaptionToggle, isOn: binding(\.nasaPhotoShowCaption))
            Toggle(strings.nasaPhotoKenBurnsToggle, isOn: binding(\.nasaPhotoKenBurns))

            Divider()

            HStack(spacing: 10) {
                Button {
                    service.nextRandomNASAPhoto()
                } label: {
                    Label(strings.nasaNextRandomButton, systemImage: "shuffle")
                }
                .buttonStyle(.bordered)
                .disabled(service.isLoadingNASAPhoto)

                Button {
                    service.applyCurrentSkyAsStaticWallpaper(mode: .nasaPhoto)
                } label: {
                    Label(strings.applyNASAPhotoStaticButton, systemImage: "photo.badge.checkmark")
                }
                .buttonStyle(.bordered)
                .disabled(service.isCapturingSnapshot)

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

    // MARK: - Location Card

    private func locationCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(strings.locationSection, systemImage: "location.circle")
                .font(.headline)

            HStack {
                Text(strings.cityPresetLabel)
                Spacer()
                Picker("", selection: Binding(
                    get: {
                        SkyObservatoryLocation.presets.contains(where: { $0.id == service.config.location.id })
                            ? service.config.location.id
                            : "custom"
                    },
                    set: { selectedID in
                        if let preset = SkyObservatoryLocation.presets.first(where: { $0.id == selectedID }) {
                            service.updateConfig { $0.location = preset }
                        }
                    }
                )) {
                    ForEach(SkyObservatoryLocation.presets) { preset in
                        Text(preset.displayName(language: l10n.language)).tag(preset.id)
                    }
                    if !SkyObservatoryLocation.presets.contains(where: { $0.id == service.config.location.id }) {
                        Text(service.config.location.displayName(language: l10n.language)).tag("custom")
                    }
                }
                .labelsHidden()
                .frame(width: 200)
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

    // MARK: - Appearance Card

    private func appearanceCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(strings.appearanceSection, systemImage: "slider.horizontal.3")
                .font(.headline)

            HStack {
                Text(strings.landscapeLabel)
                Spacer()
                Picker("", selection: binding(\.landscape)) {
                    ForEach(SkyObservatoryLandscape.allCases) { land in
                        Text(strings.landscapeLabel(land)).tag(land)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            HStack {
                Text(strings.lightPollutionLabel)
                Spacer()
                Picker("", selection: binding(\.lightPollution)) {
                    ForEach(SkyObservatoryLightPollution.allCases) { lp in
                        Text(strings.lightPollutionLabel(lp)).tag(lp)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            HStack {
                Text(strings.groundDirectionLabel)
                Spacer()
                HStack(spacing: 6) {
                    directionButton(strings.dirNorth, az: 0)
                    directionButton(strings.dirEast, az: 90)
                    directionButton(strings.dirSouth, az: 180)
                    directionButton(strings.dirWest, az: 270)
                }
            }

            HStack {
                Text(strings.altitudeLabel)
                Spacer()
                Slider(value: binding(\.altitude), in: 0...75, step: 1)
                    .frame(width: 180)
                Text("\(Int(service.config.altitude.rounded()))°")
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
            }

            HStack {
                Text(strings.fovLabel)
                Spacer()
                Slider(value: binding(\.fov), in: 22...115, step: 1)
                    .frame(width: 180)
                Text("\(Int(service.config.fov.rounded()))°")
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
            }

            Divider()

            Toggle(strings.constellationsToggle, isOn: binding(\.showConstellations))
            Toggle(strings.labelsToggle, isOn: binding(\.showLabels))
            Toggle(strings.milkyWayToggle, isOn: binding(\.showMilkyWay))
            Toggle(strings.atmosphereToggle, isOn: binding(\.showAtmosphere))
            Toggle(strings.planetsToggle, isOn: binding(\.showPlanets))
            Toggle(strings.horizonToggle, isOn: binding(\.showHorizon))
            Toggle(strings.observerMarkerToggle, isOn: binding(\.showObserverMarker))
            Toggle(strings.autoDriftToggle, isOn: binding(\.autoDrift))
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func directionButton(_ title: String, az: Double) -> some View {
        let selected = abs(service.config.azimuth - az) < 1.0
        return Button(title) {
            service.updateConfig { $0.azimuth = az }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(selected ? .accentColor : .secondary)
    }

    private func binding<T: Equatable>(_ keyPath: WritableKeyPath<SkyObservatoryConfig, T>) -> Binding<T> {
        Binding(
            get: { service.config[keyPath: keyPath] },
            set: { newValue in service.updateConfig { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func syncCoordinateFields() {
        let posix = Locale(identifier: "en_US_POSIX")
        customLatText = String(format: "%.4f", locale: posix, service.config.location.latitude)
        customLonText = String(format: "%.4f", locale: posix, service.config.location.longitude)
    }

    private func applyCustomCoordinates() {
        guard let lat = Double(customLatText.trimmingCharacters(in: .whitespaces)),
              let lon = Double(customLonText.trimmingCharacters(in: .whitespaces)) else {
            return
        }
        let custom = SkyObservatoryLocation.custom(name: "", latitude: lat, longitude: lon)
        service.updateConfig { $0.location = custom }
    }
}
