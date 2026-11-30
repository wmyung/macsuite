// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

struct SkyObservatorySettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = SkyObservatoryService.shared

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
        .toggleStyle(.switch)
        .onAppear {
            previewMode = service.config.wallpaperMode == .cycle ? .earth : service.config.wallpaperMode
            syncCoordinateFields()
        }
        .onChange(of: service.config.location) { _, _ in
            syncCoordinateFields()
        }
    }

    // MARK: - Live 3D Preview Card

    private func previewCard(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(strings.previewSection, systemImage: "moon.stars.fill")
                    .font(.headline)
                Spacer()
                Text(service.config.location.displayName(language: l10n.language))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .topTrailing) {
                SkyObservatoryPreviewView(
                    config: service.config,
                    mode: previewMode,
                    language: l10n.language
                )
                .frame(height: 270)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )

                Text(strings.modeLabel(previewMode))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(10)
            }

            HStack(spacing: 8) {
                ForEach([SkyObservatoryViewMode.ground, .earth, .space]) { mode in
                    Button {
                        previewMode = mode
                    } label: {
                        Label(strings.modeLabel(mode), systemImage: mode.symbolName)
                            .font(.callout.weight(previewMode == mode ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(previewMode == mode ? .accentColor : .secondary)
                }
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

            Toggle(strings.wallpaperAllDisplaysToggle, isOn: binding(\.wallpaperAllDisplays))

            HStack {
                Text(strings.wallpaperFPSLabel)
                Spacer()
                Picker("", selection: binding(\.wallpaperFPS)) {
                    ForEach(SkyObservatoryFPS.allCases) { fps in
                        Text(strings.fpsLabel(fps, language: l10n.language)).tag(fps)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            Toggle(strings.wallpaperPauseFullscreenToggle, isOn: binding(\.wallpaperPauseOnFullscreen))
            Toggle(strings.wallpaperHUDToggle, isOn: binding(\.wallpaperShowHUD))

            Divider()

            HStack(spacing: 10) {
                Button {
                    service.applyCurrentSkyAsStaticWallpaper(mode: previewMode)
                } label: {
                    Label(
                        service.isCapturingSnapshot ? strings.staticWallpaperApplying : strings.applyStaticWallpaperButton,
                        systemImage: "camera.aperture"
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
                Text(strings.screenSaverFPSLabel)
                Spacer()
                Picker("", selection: binding(\.screenSaverFPS)) {
                    ForEach(SkyObservatoryFPS.allCases) { fps in
                        Text(strings.fpsLabel(fps, language: l10n.language)).tag(fps)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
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
                Slider(value: binding(\.fov), in: 35...105, step: 1)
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
