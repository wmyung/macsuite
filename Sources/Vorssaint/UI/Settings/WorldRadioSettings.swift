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
    @State private var globeLat: Double = 35.0
    @State private var globeLon: Double = 127.0
    @State private var globeZoom: Double = 1.25
    @State private var dragStartLat: Double?
    @State private var dragStartLon: Double?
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
                        globeCanvas
                            .frame(height: 310)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        // Top-right globe zoom & random controls
                        VStack(spacing: 6) {
                            Button {
                                service.jumpToRandomCity(autoplay: autoplay)
                                if let p = service.selectedPlace { focusGlobe(on: p, zoom: max(globeZoom, 2.2)) }
                            } label: {
                                Label(strings.randomButton, systemImage: "shuffle")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            HStack(spacing: 4) {
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        globeZoom = min(8.0, globeZoom * 1.35)
                                    }
                                } label: { Image(systemName: "plus") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        globeZoom = max(0.85, globeZoom / 1.35)
                                    }
                                } label: { Image(systemName: "minus") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(10)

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

                    // Live Now Playing transport bar
                    nowPlayingBar(isKo: isKo)

                    Divider()

                    HStack(spacing: 14) {
                        Toggle(strings.autoplayLabel, isOn: $autoplay)
                            .font(.caption)
                        Spacer()
                        HStack(spacing: 6) {
                            Text(strings.sleepTimerLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                            .frame(width: 96)
                        }
                        Button(strings.refreshButton) {
                            service.ensureDirectoryLoaded(forceRefresh: true)
                        }
                        .controlSize(.small)
                        .disabled(service.isLoadingDirectory)
                    }

                    if let dirErr = service.directoryError {
                        Text(dirErr)
                            .font(.caption)
                            .foregroundStyle(.orange)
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
        .toggleStyle(.switch)
        .onAppear {
            service.ensureDirectoryLoaded()
            if let p = service.selectedPlace {
                globeLat = p.lat
                globeLon = p.lon
            }
        }
    }

    // MARK: - 3D Orthographic Globe Canvas

    private var globeCanvas: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.43 * globeZoom

            Canvas { context, canvasSize in
                // Deep night sky backdrop
                let bg = Gradient(colors: [
                    Color(red: 0.02, green: 0.04, blue: 0.08),
                    Color(red: 0.04, green: 0.08, blue: 0.15),
                ])
                context.fill(
                    Path(CGRect(origin: .zero, size: canvasSize)),
                    with: .linearGradient(bg, startPoint: .zero, endPoint: CGPoint(x: 0, y: canvasSize.height))
                )

                // Subtle deterministic starfield
                for i in 0..<72 {
                    let sx = CGFloat((i * 197 + 41) % max(1, Int(canvasSize.width)))
                    let sy = CGFloat((i * 113 + 29) % max(1, Int(canvasSize.height)))
                    let starSize: CGFloat = (i % 5 == 0) ? 1.8 : 1.1
                    context.fill(
                        Path(ellipseIn: CGRect(x: sx, y: sy, width: starSize, height: starSize)),
                        with: .color(.white.opacity(i % 3 == 0 ? 0.55 : 0.28))
                    )
                }

                let globeRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                let globePath = Path(ellipseIn: globeRect)

                // Ocean sphere gradient + atmospheric rim
                let ocean = Gradient(colors: [
                    Color(red: 0.06, green: 0.15, blue: 0.28),
                    Color(red: 0.03, green: 0.09, blue: 0.18),
                ])
                context.fill(
                    globePath,
                    with: .radialGradient(ocean,
                                          center: CGPoint(x: center.x - radius * 0.25, y: center.y - radius * 0.25),
                                          startRadius: 4,
                                          endRadius: radius * 1.15)
                )
                context.stroke(globePath, with: .color(Color.cyan.opacity(0.38)), lineWidth: 1.4)

                // Landmasses & country borders clipped to globe sphere
                var clipped = context
                clipped.clip(to: globePath)
                let basis = WorldRadioGlobeBasis(latDeg: globeLat, lonDeg: globeLon)

                if let map = service.geoMap {
                    var landPath = Path()
                    for ring in map.landRings {
                        var started = false
                        for v in ring {
                            if let pt = basis.project(ux: v.x, uy: v.y, uz: v.z, center: center, radius: radius) {
                                if !started {
                                    landPath.move(to: pt)
                                    started = true
                                } else {
                                    landPath.addLine(to: pt)
                                }
                            } else {
                                started = false
                            }
                        }
                    }
                    clipped.fill(landPath, with: .color(Color(red: 0.11, green: 0.24, blue: 0.22)))
                    clipped.stroke(landPath, with: .color(Color(red: 0.22, green: 0.48, blue: 0.40).opacity(0.65)), lineWidth: 0.7)

                    var borderPath = Path()
                    for ring in map.borderRings {
                        var started = false
                        for v in ring {
                            if let pt = basis.project(ux: v.x, uy: v.y, uz: v.z, center: center, radius: radius) {
                                if !started {
                                    borderPath.move(to: pt)
                                    started = true
                                } else {
                                    borderPath.addLine(to: pt)
                                }
                            } else {
                                started = false
                            }
                        }
                    }
                    clipped.stroke(borderPath, with: .color(.white.opacity(0.14)), lineWidth: 0.5)
                }

                // Glowing emerald city dots
                let selectedID = service.selectedPlace?.id
                for place in service.places {
                    guard let pt = basis.project(ux: place.ux, uy: place.uy, uz: place.uz, center: center, radius: radius) else {
                        continue
                    }
                    let isSelected = (place.id == selectedID)
                    let dotR: CGFloat = isSelected
                        ? 5.0
                        : min(4.2, max(1.9, CGFloat(1.6 + log2(Double(place.stations.count + 1)) * 0.55)))
                    let dotRect = CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2)
                    if isSelected {
                        clipped.fill(
                            Path(ellipseIn: dotRect.insetBy(dx: -4, dy: -4)),
                            with: .color(Color.yellow.opacity(0.32))
                        )
                        clipped.fill(Path(ellipseIn: dotRect), with: .color(.yellow))
                    } else {
                        clipped.fill(Path(ellipseIn: dotRect), with: .color(Color(red: 0.22, green: 0.94, blue: 0.56).opacity(0.88)))
                    }
                }

                // Center tuning reticle
                let reticle = Path(ellipseIn: CGRect(x: center.x - 13, y: center.y - 13, width: 26, height: 26))
                context.stroke(reticle, with: .color(.white.opacity(0.8)), lineWidth: 1.2)
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)),
                    with: .color(.white.opacity(0.9))
                )
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartLat == nil {
                            dragStartLat = globeLat
                            dragStartLon = globeLon
                        }
                        guard let startLat = dragStartLat, let startLon = dragStartLon else { return }
                        let scale = 90.0 / max(radius, 80.0)
                        globeLon = startLon - Double(value.translation.width) * scale
                        globeLat = min(82.0, max(-82.0, startLat + Double(value.translation.height) * scale))
                    }
                    .onEnded { value in
                        defer {
                            dragStartLat = nil
                            dragStartLon = nil
                        }
                        let dist = hypot(value.translation.width, value.translation.height)
                        if dist < 5 {
                            // Direct tap on a visible city dot
                            if let tapped = hitTestPlace(at: value.location, center: center, radius: radius) {
                                focusGlobe(on: tapped, zoom: max(globeZoom, 2.0))
                                service.selectPlace(tapped, autoplay: autoplay)
                            }
                        } else {
                            // Snap to city nearest the center reticle
                            let tolerance = max(2.5, 14.0 / globeZoom)
                            if let nearest = WorldRadioSupport.nearestPlace(
                                toLat: globeLat,
                                lon: globeLon,
                                in: service.places,
                                maxAngleDeg: tolerance
                            ) {
                                service.selectPlace(nearest, autoplay: autoplay)
                            }
                        }
                    }
            )
        }
    }

    private func hitTestPlace(at point: CGPoint, center: CGPoint, radius: Double) -> WorldRadioPlace? {
        let basis = WorldRadioGlobeBasis(latDeg: globeLat, lonDeg: globeLon)
        var best: WorldRadioPlace?
        var bestDist = 18.0
        for place in service.places {
            guard let pt = basis.project(ux: place.ux, uy: place.uy, uz: place.uz, center: center, radius: radius) else {
                continue
            }
            let d = hypot(Double(pt.x - point.x), Double(pt.y - point.y))
            if d < bestDist {
                bestDist = d
                best = place
            }
        }
        return best
    }

    private func focusGlobe(on place: WorldRadioPlace, zoom: Double? = nil) {
        withAnimation(.easeInOut(duration: 0.25)) {
            globeLat = place.lat
            globeLon = place.lon
            if let zoom { globeZoom = min(8.0, max(0.85, zoom)) }
        }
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
                            globeLat = fav.lat
                            globeLon = fav.lon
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
                    globeLat = station.lat
                    globeLon = station.lon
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
