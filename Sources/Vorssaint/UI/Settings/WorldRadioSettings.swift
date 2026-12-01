// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

private enum WorldRadioBrowserTab: String, CaseIterable, Identifiable {
    case city, search, favorites
    var id: String { rawValue }
}

/// Interactive 3D Globe + Radio Browser station player (native Swift port of games' World Radio).
struct WorldRadioSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = WorldRadioService.shared

    @AppStorage(DefaultsKey.worldRadioAutoplay) private var autoplay = true
    @AppStorage(DefaultsKey.worldRadioAutoTuneOnSpin) private var autoTuneOnSpin = false
    @StateObject private var globeController = WorldRadioGlobeController()
    @State private var previewPlace: WorldRadioPlace?
    @State private var activeTab: WorldRadioBrowserTab = .city
    @State private var searchQuery = ""

    private var strings: WorldRadioStrings { FeatureStrings.worldRadio(l10n.language) }

    var body: some View {
        let isKo = l10n.language == .ko
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(strings.pageTitle).font(.title2.bold())
                        Text(strings.hubDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !service.places.isEmpty {
                        Text(isKo
                             ? "\(service.places.count.formatted())개 도시 · \(service.stations.count.formatted())개 방송"
                             : "\(service.places.count.formatted()) cities · \(service.stations.count.formatted()) stations")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }

                // Interactive 3D Globe Card
                SettingsCard(title: strings.globeSection) {
                    ZStack(alignment: .topTrailing) {
                        WorldRadioInteractiveGlobeView(
                            geoMap: service.geoMap,
                            places: service.places,
                            selectedPlaceID: service.selectedPlace?.id,
                            autoTuneOnSpin: autoTuneOnSpin,
                            controller: globeController,
                            onPreviewChanged: { place in
                                previewPlace = place
                            },
                            onCityTapped: { tapped in
                                service.selectPlace(tapped, autoplay: autoplay)
                            },
                            onAutoTuneSettled: { settled in
                                service.selectPlace(settled, autoplay: autoplay)
                            }
                        )
                        .frame(height: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        // Top-right globe zoom & random controls
                        VStack(alignment: .trailing, spacing: 6) {
                            Button {
                                service.jumpToRandomCity(autoplay: autoplay)
                                if let p = service.selectedPlace { focusGlobe(on: p, zoom: 2.6) }
                            } label: {
                                Label(strings.randomButton, systemImage: "shuffle")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            HStack(spacing: 4) {
                                Button {
                                    globeController.zoomBy(factor: 1.65)
                                } label: { Image(systemName: "plus") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(isKo ? "확대 (스크롤/핀치 가능)" : "Zoom in (scroll or pinch)")

                                Button {
                                    globeController.zoomBy(factor: 1.0 / 1.65)
                                } label: { Image(systemName: "minus") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(isKo ? "축소" : "Zoom out")

                                Button {
                                    globeController.resetView()
                                } label: { Image(systemName: "globe.asia.australia") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(isKo ? "기본 시점으로" : "Reset globe view")
                            }
                        }
                        .padding(10)

                        // Bottom-center non-intrusive reticle city preview pill (never interrupts playback!)
                        if let hovered = previewPlace, hovered.id != service.selectedPlace?.id {
                            HStack(spacing: 8) {
                                Text("\(WorldRadioSupport.flagEmoji(for: hovered.countryCode)) \(hovered.name)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(isKo ? "방송 \(hovered.stations.count)개" : "\(hovered.stations.count) st.")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.75))
                                Button(isKo ? "이 도시 듣기" : "Tune in") {
                                    focusGlobe(on: hovered, zoom: 2.8)
                                    service.selectPlace(hovered, autoplay: true)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.74), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 10)
                        }

                        if service.isLoadingDirectory {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(isKo ? "전 세계 방송국 불러오는 중…" : "Loading worldwide stations…")
                                    .font(.caption)
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.65), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            .padding(10)
                        }
                    }

                    Text(isKo
                         ? "드래그로 지구본을 돌려도 재생 중인 라디오는 바뀌지 않습니다 · 스크롤/핀치로 확대·축소 · 도시 점 클릭 시 청취"
                         : "Spin freely without changing your current station · Scroll/pinch to zoom · Click any city dot to tune in")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Live Now Playing transport bar
                    nowPlayingBar(isKo: isKo)

                    Divider()

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Toggle(strings.autoplayLabel, isOn: $autoplay)
                                .font(.caption)
                            Toggle(isKo ? "돌릴 때 자동 튜닝" : "Auto-tune on spin", isOn: $autoTuneOnSpin)
                                .font(.caption)
                            Spacer(minLength: 6)
                            sleepTimerAndRefreshControls(isKo: isKo)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Toggle(strings.autoplayLabel, isOn: $autoplay)
                                    .font(.caption)
                                Toggle(isKo ? "돌릴 때 자동 튜닝" : "Auto-tune on spin", isOn: $autoTuneOnSpin)
                                    .font(.caption)
                            }
                            HStack(spacing: 8) {
                                sleepTimerAndRefreshControls(isKo: isKo)
                                Spacer()
                            }
                        }
                    }

                    if let dirErr = service.directoryError {
                        Text(dirErr)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Station Browser Card (City / Search / Favorites)
                SettingsCard {
                    Picker("", selection: $activeTab) {
                        Text(strings.tabCity).tag(WorldRadioBrowserTab.city)
                        Text(strings.tabSearch).tag(WorldRadioBrowserTab.search)
                        Text("\(strings.tabFavorites) (\(service.favorites.count))").tag(WorldRadioBrowserTab.favorites)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Divider()

                    switch activeTab {
                    case .city:
                        cityBrowser(isKo: isKo)
                    case .search:
                        searchBrowser(isKo: isKo)
                    case .favorites:
                        favoritesBrowser(isKo: isKo)
                    }
                }

                Text(strings.attributionNotice)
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
            service.ensureDirectoryLoaded()
            if let p = service.selectedPlace {
                globeController.flyTo(lat: p.lat, lon: p.lon, zoom: nil)
            }
        }
    }

    private func focusGlobe(on place: WorldRadioPlace, zoom: Double? = nil) {
        globeController.flyTo(lat: place.lat, lon: place.lon, zoom: zoom)
    }

    @ViewBuilder
    private func sleepTimerAndRefreshControls(isKo: Bool) -> some View {
        HStack(spacing: 6) {
            Text(strings.sleepTimerLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Menu {
                Button(strings.sleepOff) { service.setSleepTimer(minutes: nil) }
                Button("15m") { service.setSleepTimer(minutes: 15) }
                Button("30m") { service.setSleepTimer(minutes: 30) }
                Button("60m") { service.setSleepTimer(minutes: 60) }
            } label: {
                Text(sleepTimerSummary(isKo: isKo))
                    .font(.caption.monospacedDigit())
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .frame(minWidth: 96)
        }
        Button(strings.refreshButton) {
            service.ensureDirectoryLoaded(forceRefresh: true)
        }
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(service.isLoadingDirectory)
    }

    // MARK: - Now Playing Bar

    private func nowPlayingBar(isKo: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                service.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(service.playbackState.isActive ? Color.accentColor : Color.secondary.opacity(0.2))
                        .frame(width: 34, height: 34)
                    if service.playbackState == .loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: service.playbackState == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(service.playbackState.isActive ? .white : .primary)
                    }
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(service.currentStation?.name ?? (isKo ? "지구본을 돌려 도시를 선택하세요" : "Spin the globe to tune a city"))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)

                if let track = service.nowPlayingTrack, service.playbackState == .playing {
                    Text(track)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                } else if case let .failed(err) = service.playbackState {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else if let s = service.currentStation {
                    let placeText = [service.selectedPlace?.name ?? s.state,
                                     WorldRadioSupport.countryDisplayName(for: s.countryCode, korean: isKo)]
                        .filter { !$0.isEmpty }
                        .joined(separator: ", ")
                    Text("\(WorldRadioSupport.flagEmoji(for: s.countryCode)) \(placeText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if let cur = service.currentStation {
                Button {
                    service.toggleFavorite(cur)
                } label: {
                    Image(systemName: service.isFavorite(cur) ? "heart.fill" : "heart")
                        .foregroundStyle(service.isFavorite(cur) ? .pink : .secondary)
                }
                .buttonStyle(.borderless)

                Button {
                    service.nextStationInPlace(step: 1)
                } label: {
                    Image(systemName: "forward.end.fill")
                }
                .buttonStyle(.borderless)
            }

            HStack(spacing: 4) {
                Button {
                    service.isMuted.toggle()
                } label: {
                    Image(systemName: service.isMuted || service.volume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)

                Slider(value: Binding(
                    get: { Double(service.volume) },
                    set: { service.volume = Float($0); if service.isMuted && $0 > 0 { service.isMuted = false } }
                ), in: 0...1)
                .frame(width: 72)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - City / Search / Favorites Browsers

    private func cityBrowser(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let place = service.selectedPlace {
                HStack(spacing: 8) {
                    Text(WorldRadioSupport.flagEmoji(for: place.countryCode))
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(place.name).font(.headline)
                        Text("\(WorldRadioSupport.countryDisplayName(for: place.countryCode, korean: isKo)) · \(place.stations.count) \(strings.stationsTitle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                VStack(spacing: 4) {
                    ForEach(place.stations.prefix(30)) { station in
                        stationRow(station, place: place, showWhere: false, isKo: isKo)
                    }
                }

                let nearby = WorldRadioSupport.nearbyPlaces(around: place, in: service.places, limit: 6)
                if !nearby.isEmpty {
                    Divider()
                    Text(strings.nearbyTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
                        ForEach(nearby) { np in
                            Button {
                                focusGlobe(on: np)
                                service.selectPlace(np, autoplay: autoplay)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(WorldRadioSupport.flagEmoji(for: np.countryCode))
                                    Text(np.name).lineLimit(1)
                                    Spacer()
                                    Text("\(np.stations.count)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Text(isKo ? "지구본에서 도시를 클릭하거나 검색 탭에서 방송국을 찾아보세요." : "Click a city dot on the globe or switch to Search.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func searchBrowser(isKo: Bool) -> some View {
        let q = WorldRadioSupport.normalizeSearch(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        return VStack(alignment: .leading, spacing: 10) {
            TextField(strings.searchPlaceholder, text: $searchQuery)
                .textFieldStyle(.roundedBorder)

            if q.isEmpty {
                Text(strings.countriesTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 6)], spacing: 6) {
                    ForEach(service.countries.prefix(30)) { country in
                        Button {
                            focusGlobe(on: country.topPlace, zoom: 2.3)
                            service.selectPlace(country.topPlace, autoplay: autoplay)
                            activeTab = .city
                        } label: {
                            HStack(spacing: 6) {
                                Text(WorldRadioSupport.flagEmoji(for: country.countryCode))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(country.displayName).font(.caption.weight(.medium)).lineLimit(1)
                                    Text(country.topPlace.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("\(country.stationCount)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                let matchedCountries = service.countries.filter { $0.searchKey.contains(q) }.prefix(6)
                let matchedStations = service.stations.filter {
                    WorldRadioSupport.normalizeSearch($0.name).contains(q)
                        || WorldRadioSupport.normalizeSearch($0.tags).contains(q)
                        || WorldRadioSupport.normalizeSearch($0.state).contains(q)
                }.prefix(40)

                if !matchedCountries.isEmpty {
                    Text(strings.countriesTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(Array(matchedCountries)) { country in
                            Button {
                                focusGlobe(on: country.topPlace, zoom: 2.4)
                                service.selectPlace(country.topPlace, autoplay: autoplay)
                                activeTab = .city
                            } label: {
                                Text("\(WorldRadioSupport.flagEmoji(for: country.countryCode)) \(country.displayName)")
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !matchedStations.isEmpty {
                    Text(strings.stationsTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    VStack(spacing: 4) {
                        ForEach(Array(matchedStations)) { station in
                            stationRow(station, place: nil, showWhere: true, isKo: isKo)
                        }
                    }
                } else if matchedCountries.isEmpty {
                    Text(isKo ? "일치하는 방송국이 없습니다." : "No matching stations found.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func favoritesBrowser(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if service.favorites.isEmpty {
                Text(strings.emptyFavorites)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(service.favorites) { fav in
                    let isPlaying = service.currentStation?.url == fav.url && service.playbackState.isActive
                    HStack(spacing: 8) {
                        Text(WorldRadioSupport.flagEmoji(for: fav.countryCode))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(fav.name)
                                .font(.callout.weight(isPlaying ? .semibold : .regular))
                                .foregroundStyle(isPlaying ? Color.accentColor : .primary)
                                .lineLimit(1)
                            Text("\(fav.placeName), \(WorldRadioSupport.countryDisplayName(for: fav.countryCode, korean: isKo))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            let station = service.station(forURL: fav.url) ?? WorldRadioStation(
                                name: fav.name, lat: fav.lat, lon: fav.lon,
                                countryCode: fav.countryCode, state: fav.placeName,
                                tags: "", url: fav.url, codec: "", bitrate: 0, isHLS: false, popularity: 0
                            )
                            service.play(station: station)
                            globeController.flyTo(lat: fav.lat, lon: fav.lon, zoom: 2.6)
                        } label: {
                            Image(systemName: isPlaying ? "speaker.wave.2.fill" : "play.fill")
                        }
                        .buttonStyle(.borderless)

                        Button {
                            service.removeFavorite(url: fav.url)
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func stationRow(_ station: WorldRadioStation,
                            place: WorldRadioPlace?,
                            showWhere: Bool,
                            isKo: Bool) -> some View {
        let isCurrent = service.currentStation?.url == station.url
        let isFailed = service.failedStationURLs.contains(station.url)
        return HStack(spacing: 8) {
            Button {
                service.play(station: station, in: place)
                if place == nil {
                    globeController.flyTo(lat: station.lat, lon: station.lon, zoom: 2.6)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isCurrent && service.playbackState == .playing ? "waveform" : "radio")
                        .font(.caption)
                        .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(station.name)
                            .font(.callout.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isFailed ? .secondary : (isCurrent ? Color.accentColor : .primary))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if showWhere {
                                Text("\(WorldRadioSupport.flagEmoji(for: station.countryCode)) \(station.state.isEmpty ? WorldRadioSupport.countryDisplayName(for: station.countryCode, korean: isKo) : station.state)")
                            }
                            if !station.tags.isEmpty {
                                Text(station.tags)
                            }
                            if station.bitrate > 0 {
                                Text("\(station.bitrate)k")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                service.toggleFavorite(station, placeName: place?.name)
            } label: {
                Image(systemName: service.isFavorite(station) ? "heart.fill" : "heart")
                    .font(.caption)
                    .foregroundStyle(service.isFavorite(station) ? .pink : .secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.05))
        )
        .opacity(isFailed ? 0.55 : 1.0)
    }

    private func sleepTimerSummary(isKo: Bool) -> String {
        guard let end = service.sleepTimerEndsAt else { return strings.sleepOff }
        let mins = max(1, Int(ceil(end.timeIntervalSinceNow / 60)))
        return isKo ? "\(mins)분 후" : "\(mins)m"
    }
}
