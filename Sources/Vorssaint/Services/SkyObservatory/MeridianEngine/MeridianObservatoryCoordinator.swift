// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Drives MacSuite’s upgraded native 60fps Metal Sky Observatory engine
/// (Powers-of-Ten 10^-15 m Particle Pulse through 10^26 m Deep Universe + CRT Atlas,
/// live NOAA/NASA/USGS/JPL telemetry, real 55 km Copernicus DEM terrain, 24h solar/satellite
/// timelapses, live VIIRS clouds, and cosmic soundscape) with all capabilities unlocked.
@MainActor
@Observable
final class MeridianObservatoryCoordinator {
    static let shared = MeridianObservatoryCoordinator()

    var settings = MeridianSettings.shared
    let metalHub = MeridianMetalHub.shared

    private(set) var liveBundle = LiveCosmosBundle()
    private(set) var currentTerrain: TerrainHorizonProfile
    private(set) var isTerrainLoading: Bool = false
    private(set) var currentLiveFrame: FetchedLiveFrame?
    private(set) var timelapseFrameCount: Int = 0
    private(set) var isMediaLoading: Bool = false
    private(set) var issPosition: ISSLivePosition
    private(set) var issPasses: [ISSPassPrediction] = []
    private(set) var tonightBriefing: TonightBriefingReport
    private(set) var liveWorldMoments: [LiveWorldMoment] = []
    private(set) var isRefreshingFeeds: Bool = false
    private(set) var powerRevision: Int = 0
    private(set) var isRunningServices: Bool = false

    var selectedTarget: AtlasProjectedLabel?

    /// Called on MainActor whenever visual state (mode, media frame, terrain, camera, city, toggles) changes
    /// so SkyObservatoryService can keep Lock Screen + all monitors automatically synced.
    var onVisualChange: (() -> Void)?

    private var feedRefreshTimer: Timer?
    private var tickTimer: Timer?
    private var galleryTimer: Timer?
    private var autoCycleTimer: Timer?
    private var startupTask: Task<Void, Never>?
    private var terrainTask: Task<Void, Never>?
    private var mediaTask: Task<Void, Never>?
    private var cloudTask: Task<Void, Never>?
    private var activeRefreshTask: Task<Void, Never>?
    private var serviceGeneration: Int = 0
    private var terrainGeneration: Int = 0
    private var mediaGeneration: Int = 0
    private var lastMediaSelectionKey: String = ""
    private var lastCloudFetchDate: Date?
    private var thermalObserver: NSObjectProtocol?
    private var powerObserver: NSObjectProtocol?

    private init() {
        let city = MeridianSettings.shared.currentCity
        let now = MeridianSettings.shared.effectiveDate
        let initTerrain = TerrainHorizonProfile.procedural(latDeg: city.lat, lonDeg: city.lon)
        self.currentTerrain = initTerrain
        self.issPosition = ISSOrbitPropagator.position(at: now, vectors: [], observerLatDeg: city.lat, observerLonDeg: city.lon)
        let initCustomTZ = MeridianSettings.shared.state.useCustomCoords
            ? MeridianSettings.shared.state.customTimeZoneID
            : nil
        self.tonightBriefing = TonightBriefingEngine.build(
            date: now,
            city: city,
            spaceWeather: nil,
            issPasses: [],
            closeApproaches: [],
            timeZoneIdentifier: initCustomTZ
        )
        self.liveWorldMoments = LiveCosmosBundle().buildLiveWorldMoments(city: city, issPos: self.issPosition, nextPass: nil)
        metalHub.updateTerrainProfile(initTerrain)
    }

    func syncAppLanguage(_ appLanguage: AppLanguage) {
        let mapped: MeridianLanguage
        switch appLanguage {
        case .ko: mapped = .ko
        case .ja: mapped = .ja
        case .zhHans: mapped = .zhHans
        case .zhTW, .zhHK: mapped = .zhHant
        case .es: mapped = .es
        case .fr: mapped = .fr
        case .de: mapped = .de
        case .ptBR: mapped = .ptBR
        case .it: mapped = .it
        default: mapped = .en
        }
        if settings.state.language != mapped {
            settings.state.language = mapped
        }
    }

    func startServicesIfNeeded() {
        syncAppLanguage(L10n.shared.language)
        guard !isRunningServices else { return }
        isRunningServices = true
        serviceGeneration &+= 1
        let gen = serviceGeneration

        startupTask?.cancel()
        startupTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.isRunningServices, self.serviceGeneration == gen else { return }
            await self.refreshAllLiveData()
            guard !Task.isCancelled, self.isRunningServices, self.serviceGeneration == gen else { return }
            await self.refreshTerrainForCurrentCity()
            guard !Task.isCancelled, self.isRunningServices, self.serviceGeneration == gen else { return }
            await self.refreshActiveMediaFrame()
            guard !Task.isCancelled, self.isRunningServices, self.serviceGeneration == gen else { return }
            self.refreshLiveEarthCloudsIfNeeded()
            self.applySoundscapeSettings()
        }

        feedRefreshTimer?.invalidate()
        feedRefreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunningServices, self.serviceGeneration == gen else { return }
                await self.refreshAllLiveData()
                guard !Task.isCancelled, self.isRunningServices, self.serviceGeneration == gen else { return }
                await self.refreshActiveMediaFrame()
                guard !Task.isCancelled, self.isRunningServices, self.serviceGeneration == gen else { return }
                self.refreshLiveEarthCloudsIfNeeded()
            }
        }

        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onSecondTick()
            }
        }

        let nc = NotificationCenter.default
        if thermalObserver == nil {
            thermalObserver = nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.powerRevision &+= 1 }
            }
        }
        if powerObserver == nil {
            powerObserver = nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.powerRevision &+= 1 }
            }
        }

        rescheduleGalleryAndCycleTimers()
    }

    func stopServices() {
        isRunningServices = false
        serviceGeneration &+= 1
        startupTask?.cancel()
        startupTask = nil
        feedRefreshTimer?.invalidate()
        feedRefreshTimer = nil
        tickTimer?.invalidate()
        tickTimer = nil
        galleryTimer?.invalidate()
        galleryTimer = nil
        autoCycleTimer?.invalidate()
        autoCycleTimer = nil
        terrainTask?.cancel()
        terrainTask = nil
        mediaTask?.cancel()
        mediaTask = nil
        cloudTask?.cancel()
        cloudTask = nil
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
            self.thermalObserver = nil
        }
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
            self.powerObserver = nil
        }
        CosmicSoundscapeEngine.shared.configure(enabled: false, volume: 0, sonifySolarWind: false, sleepMinutes: 0)
    }

    private func onSecondTick() {
        if !settings.state.isTimePaused && abs(settings.state.timeSpeedMultiplier - 1.0) > 0.01 {
            settings.state.timeOffsetSeconds += (settings.state.timeSpeedMultiplier - 1.0)
        }
        let city = settings.currentCity
        issPosition = ISSOrbitPropagator.position(
            at: settings.effectiveDate,
            vectors: liveBundle.issVectors,
            observerLatDeg: city.lat,
            observerLonDeg: city.lon
        )
    }

    func refreshAllLiveData() async {
        if let existing = activeRefreshTask {
            await existing.value
            return
        }
        isRefreshingFeeds = true
        let task = Task { @MainActor in
            defer {
                self.isRefreshingFeeds = false
                self.activeRefreshTask = nil
            }
            let city = self.settings.currentCity
            async let spaceTask = LiveSpaceFeedService.shared.refreshAll()
            async let globalTask = GlobalEarthTelemetryService.shared.fetchGlobalBundle(
                observerLat: city.lat,
                observerLon: city.lon,
                includeRegionalFlights: self.settings.state.showEarthFlights
            )
            var fetched = await spaceTask
            let globalTelemetry = await globalTask
            guard !Task.isCancelled else { return }
            fetched.globalTelemetry = globalTelemetry
            self.liveBundle = fetched
            self.metalHub.updateAuroraGrid(fetched.spaceWeather.auroraGrid)
            CosmicSoundscapeEngine.shared.updateTelemetry(
                solarWindKmS: fetched.spaceWeather.solarWindSpeedKmS,
                kpIndex: fetched.spaceWeather.kpIndex
            )
            self.recomputeDerivedAstronomy()
            if self.settings.state.mode == .livingEarth || self.settings.state.mode == .celestialSphere {
                self.onVisualChange?()
            }
        }
        activeRefreshTask = task
        await task.value
    }

    func refreshLiveEarthCloudsIfNeeded() {
        if let last = lastCloudFetchDate, Date().timeIntervalSince(last) < 21600 {
            return
        }
        cloudTask?.cancel()
        cloudTask = Task { @MainActor in
            if let liveClouds = await LiveImageryService.shared.fetchLiveGlobalEarthClouds(),
               !Task.isCancelled {
                self.metalHub.updateLiveEarthCloudImage(liveClouds)
                self.lastCloudFetchDate = Date()
                if self.settings.state.mode == .livingEarth {
                    self.onVisualChange?()
                }
            }
        }
    }

    func recomputeDerivedAstronomy() {
        let city = settings.currentCity
        let now = settings.effectiveDate
        issPosition = ISSOrbitPropagator.position(
            at: now,
            vectors: liveBundle.issVectors,
            observerLatDeg: city.lat,
            observerLonDeg: city.lon
        )
        issPasses = ISSOrbitPropagator.upcomingPasses(
            from: Date(),
            vectors: liveBundle.issVectors,
            observerLatDeg: city.lat,
            observerLonDeg: city.lon
        )
        tonightBriefing = TonightBriefingEngine.build(
            date: now,
            city: city,
            spaceWeather: liveBundle.spaceWeather,
            issPasses: issPasses,
            closeApproaches: liveBundle.closeApproaches,
            timeZoneIdentifier: settings.state.useCustomCoords ? settings.state.customTimeZoneID : nil
        )
        liveWorldMoments = liveBundle.buildLiveWorldMoments(
            city: city,
            issPos: issPosition,
            nextPass: issPasses.first
        )
    }

    func refreshTerrainForCurrentCity() async {
        terrainTask?.cancel()
        terrainGeneration &+= 1
        let gen = terrainGeneration
        let city = settings.currentCity
        let style = settings.state.terrainStyle
        let expectedCityID = city.id

        switch style {
        case .none:
            isTerrainLoading = false
            onVisualChange?()
            return
        case .mountains, .city, .sea:
            isTerrainLoading = false
            let p = TerrainHorizonProfile.procedural(latDeg: city.lat, lonDeg: city.lon, style: style.rawValue)
            currentTerrain = p
            metalHub.updateTerrainProfile(p)
            onVisualChange?()
        case .realDEM:
            isTerrainLoading = true
            let task = Task { @MainActor in
                defer {
                    if self.terrainGeneration == gen {
                        self.isTerrainLoading = false
                    }
                }
                let profile = await RealTerrainHorizonEngine.shared.horizonProfile(latDeg: city.lat, lonDeg: city.lon)
                guard !Task.isCancelled,
                      self.terrainGeneration == gen,
                      self.settings.currentCity.id == expectedCityID,
                      self.settings.state.terrainStyle == .realDEM else {
                    return
                }
                self.currentTerrain = profile
                self.metalHub.updateTerrainProfile(profile)
                self.onVisualChange?()
            }
            terrainTask = task
            await task.value
        }
    }

    func refreshActiveMediaFrame(includeTimelapse: Bool = true) async {
        mediaTask?.cancel()
        mediaGeneration &+= 1
        let gen = mediaGeneration
        let mode = settings.state.mode
        let solarCh = settings.state.solarChannel
        let earthSat = settings.state.earthSatellite
        let galIdx = settings.state.galleryIndex

        let selectionKey = "\(mode.rawValue)|\(solarCh.rawValue)|\(earthSat.rawValue)|\(galIdx)"
        let selectionChanged = (selectionKey != lastMediaSelectionKey)
        lastMediaSelectionKey = selectionKey

        if selectionChanged {
            currentLiveFrame = nil
            timelapseFrameCount = 0
            metalHub.updateLiveMediaImage(nil)
        }

        let needsMedia = (mode == .liveSun) || (mode == .deepSpaceGallery) || (mode == .livingEarth && earthSat != .composite3D)
        guard needsMedia else {
            currentLiveFrame = nil
            timelapseFrameCount = 0
            metalHub.updateLiveMediaImage(nil)
            isMediaLoading = false
            return
        }

        isMediaLoading = true
        let wantTimelapse = includeTimelapse && settings.state.enableTimelapseMotion
        let task = Task { @MainActor in
            defer {
                if self.mediaGeneration == gen {
                    self.isMediaLoading = false
                }
            }
            let fetched: FetchedLiveFrame?
            switch mode {
            case .liveSun:
                fetched = await LiveImageryService.shared.fetchSolarFrame(channel: solarCh)
            case .livingEarth where earthSat != .composite3D:
                fetched = await LiveImageryService.shared.fetchEarthSatelliteFrame(satellite: earthSat)
            case .deepSpaceGallery:
                let items = CatalogRepository.shared.gallery
                if items.isEmpty {
                    fetched = nil
                } else {
                    let idx = abs(galIdx) % items.count
                    fetched = await LiveImageryService.shared.fetchGalleryImage(item: items[idx])
                }
            default:
                fetched = nil
            }

            guard !Task.isCancelled,
                  self.mediaGeneration == gen,
                  self.settings.state.mode == mode,
                  self.settings.state.solarChannel == solarCh,
                  self.settings.state.earthSatellite == earthSat,
                  self.settings.state.galleryIndex == galIdx else {
                return
            }

            if let fetched {
                if !wantTimelapse || self.timelapseFrameCount == 0 {
                    self.currentLiveFrame = fetched
                }
                self.metalHub.updateLiveMediaImage(fetched.image)
                self.onVisualChange?()
            }

            if wantTimelapse && (mode == .liveSun || (mode == .livingEarth && (earthSat == .goes19East || earthSat == .goes18West))) {
                let seq: [CGImage]
                var tlCaption: String?
                var tlCredit: String?
                if mode == .liveSun {
                    if let tl = await LiveImageryService.shared.fetchSolarTimelapse(channel: solarCh, maxFrames: 10) {
                        seq = tl.frames
                        tlCaption = tl.caption
                        tlCredit = tl.credit
                    } else {
                        seq = []
                    }
                } else {
                    seq = await LiveImageryService.shared.fetchEarthSatelliteTimelapseFrames(satellite: earthSat, maxFrames: 8)
                }
                guard !Task.isCancelled,
                      self.mediaGeneration == gen,
                      self.settings.state.mode == mode,
                      self.settings.state.solarChannel == solarCh,
                      self.settings.state.earthSatellite == earthSat else {
                    return
                }
                if seq.count >= 2, let representative = fetched?.image ?? seq.last {
                    self.metalHub.updateTimelapseImages(seq)
                    self.timelapseFrameCount = seq.count
                    self.currentLiveFrame = FetchedLiveFrame(
                        image: representative,
                        timelapseFrames: seq,
                        health: fetched?.health ?? .live,
                        timestamp: fetched?.timestamp ?? Date(),
                        caption: tlCaption ?? fetched?.caption ?? (mode == .liveSun ? solarCh.titleEn : earthSat.titleEn),
                        credit: tlCredit ?? fetched?.credit ?? (mode == .liveSun ? solarCh.creditLine : "NOAA/NESDIS · US Gov Public Domain")
                    )
                } else {
                    self.metalHub.updateTimelapseImages([])
                    self.timelapseFrameCount = 0
                    if let fetched {
                        self.currentLiveFrame = fetched
                    }
                }
            } else {
                self.metalHub.updateTimelapseImages([])
                self.timelapseFrameCount = 0
            }
        }
        mediaTask = task
        await task.value
    }

    func selectMode(_ mode: ObservatoryMode) {
        startServicesIfNeeded()
        settings.state.mode = mode
        selectedTarget = nil
        onVisualChange?()
        Task { await refreshActiveMediaFrame() }
    }

    func stepScale(delta: Int) {
        let journey: [ObservatoryMode] = [
            .particleChamber, .horizon, .livingEarth, .celestialSphere, .liveSun, .solarSystem, .deepSpaceGallery
        ]
        if let idx = journey.firstIndex(of: settings.state.mode) {
            let next = (idx + delta + journey.count) % journey.count
            selectMode(journey[next])
        } else {
            selectMode(.horizon)
        }
    }

    func selectCity(_ city: CityEntry) {
        settings.state.useCustomCoords = false
        settings.state.cityID = city.id
        recomputeDerivedAstronomy()
        onVisualChange?()
        Task { await refreshTerrainForCurrentCity() }
    }

    func setCustomCoordinates(
        lat: Double,
        lon: Double,
        nameKo: String? = nil,
        nameEn: String? = nil,
        timeZoneIdentifier: String? = nil
    ) {
        let safeLat = max(-89.9, min(89.9, lat))
        let safeLon = max(-180.0, min(180.0, lon))
        let district = MacSuiteLocationSupport.nearestKoreanDistrict(latitude: safeLat, longitude: safeLon)
        settings.state.customLatDeg = safeLat
        settings.state.customLonDeg = safeLon
        settings.state.customNameKo = nameKo?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? nameKo!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (district?.nameKo ?? "")
        settings.state.customNameEn = nameEn?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? nameEn!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (district?.nameEn ?? "")
        settings.state.customTimeZoneID = timeZoneIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (district != nil ? "Asia/Seoul" : "")
        settings.state.useCustomCoords = true
        recomputeDerivedAstronomy()
        onVisualChange?()
        Task { await refreshTerrainForCurrentCity() }
    }

    func selectTerrainStyle(_ style: HorizonTerrainStyle) {
        settings.state.terrainStyle = style
        Task { await refreshTerrainForCurrentCity() }
    }

    func selectSolarChannel(_ ch: LiveSolarChannel) {
        settings.state.solarChannel = ch
        onVisualChange?()
        Task { await refreshActiveMediaFrame() }
    }

    func selectEarthSatellite(_ sat: LiveEarthSatellite) {
        settings.state.earthSatellite = sat
        onVisualChange?()
        Task { await refreshActiveMediaFrame() }
    }

    func focusOnEarth(latDeg: Double, lonDeg: Double, zoom: Double = 1.15) {
        settings.state.earthSatellite = .composite3D
        settings.state.mode = .livingEarth
        selectedTarget = nil
        let cam = CameraState(yawDeg: -lonDeg, pitchDeg: max(-74.0, min(74.0, latDeg)), zoom: zoom)
        settings.setCamera(cam, for: .livingEarth)
        onVisualChange?()
        Task { await refreshActiveMediaFrame() }
    }

    func focusOnMoment(_ moment: LiveWorldMoment) {
        startServicesIfNeeded()
        if let lat = moment.targetLatDeg, let lon = moment.targetLonDeg, moment.targetMode == .livingEarth {
            focusOnEarth(latDeg: lat, lonDeg: lon)
        } else if let ra = moment.targetRADeg, let dec = moment.targetDecDeg {
            slewCamera(toRA: ra, decDeg: dec, mode: moment.targetMode)
        } else {
            selectMode(moment.targetMode)
        }
    }

    func slewCamera(toRA raDeg: Double, decDeg: Double, mode: ObservatoryMode = .horizon) {
        settings.state.mode = mode
        let city = settings.currentCity
        let jd = EphemerisEngine.julianDate(from: settings.effectiveDate)
        let horiz = EphemerisEngine.equatorialToHorizontal(raDeg: raDeg, decDeg: decDeg, jdUT: jd, latDeg: city.lat, lonDeg: city.lon)
        var cam = settings.camera(for: mode)
        cam.yawDeg = horiz.azDeg
        cam.pitchDeg = max(6.0, min(80.0, horiz.altDeg))
        settings.setCamera(cam, for: mode)
        onVisualChange?()
    }

    func nextGalleryItem() {
        let count = max(1, CatalogRepository.shared.gallery.count)
        settings.state.galleryIndex = (settings.state.galleryIndex + 1) % count
        onVisualChange?()
        Task { await refreshActiveMediaFrame() }
    }

    func previousGalleryItem() {
        let count = max(1, CatalogRepository.shared.gallery.count)
        settings.state.galleryIndex = (settings.state.galleryIndex - 1 + count) % count
        onVisualChange?()
        Task { await refreshActiveMediaFrame() }
    }

    func applySoundscapeSettings() {
        CosmicSoundscapeEngine.shared.configure(
            enabled: settings.state.soundscapeEnabled,
            volume: settings.state.soundscapeVolume,
            sonifySolarWind: settings.state.solarWindSonification,
            sleepMinutes: settings.state.sleepTimerMinutes
        )
    }

    func rescheduleGalleryAndCycleTimers() {
        galleryTimer?.invalidate()
        galleryTimer = Timer.scheduledTimer(withTimeInterval: max(15, settings.state.galleryRotationSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunningServices, self.settings.state.mode == .deepSpaceGallery else { return }
                self.nextGalleryItem()
            }
        }

        autoCycleTimer?.invalidate()
        if settings.state.autoCycleModes {
            autoCycleTimer = Timer.scheduledTimer(withTimeInterval: max(25, settings.state.autoCycleIntervalSeconds), repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isRunningServices else { return }
                    self.stepScale(delta: 1)
                }
            }
        }
    }

    /// Renders the exact current (or surface-overridden) Metal observatory scene into a
    /// display-native Retina CGImage suitable for macOS Lock Screen & all-monitor static wallpaper.
    func renderCurrentSnapshotImage(
        pixelWidth: Int,
        pixelHeight: Int,
        overrideMode: ObservatoryMode? = nil,
        clockOptions: SkyObservatoryClockRenderOptions? = nil,
        includePosterFooter: Bool = false
    ) -> CGImage? {
        var s = settings.state
        if let overrideMode {
            s.mode = overrideMode
        }
        return metalHub.renderOffscreenSnapshot(
            pixelWidth: max(640, pixelWidth),
            pixelHeight: max(360, pixelHeight),
            settings: s,
            camera: settings.camera(for: s.mode),
            city: settings.currentCity,
            date: settings.effectiveDate,
            terrain: currentTerrain,
            liveBundle: liveBundle,
            issPosition: issPosition,
            includePosterFooter: includePosterFooter,
            customCreditLine: currentLiveFrame?.credit,
            elapsedTime: 18.0,
            clockOptions: clockOptions
        )
    }
}
