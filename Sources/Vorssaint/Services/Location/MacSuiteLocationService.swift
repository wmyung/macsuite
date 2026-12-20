// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Combine
import CoreLocation
import Foundation

final class MacSuiteLocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = MacSuiteLocationService()

    @Published private(set) var isDetecting: Bool = false
    @Published private(set) var lastResolved: MacSuiteResolvedLocation?
    @Published private(set) var statusMessage: String?
    @Published private(set) var permissionDenied: Bool = false

    private let manager = CLLocationManager()
    private var activeGeocoderKo: CLGeocoder?
    private var activeGeocoderEn: CLGeocoder?
    private var timeoutWork: DispatchWorkItem?
    private var onResolvedCallbacks: [(MacSuiteResolvedLocation) -> Void] = []
    private var requestGeneration: UInt64 = 0
    private var acceptedGeneration: UInt64 = 0

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        lastResolved = MacSuiteResolvedLocation.decode(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistCustomLocation)
        )
    }

    var isAuthorized: Bool {
        let status = manager.authorizationStatus
        return status == .authorizedAlways || status == .authorized
    }

    /// Detects the Mac's precise location via CoreLocation + dual-locale reverse geocoding,
    /// then synchronizes Sky Observatory, Meridian Engine, and AI Playlist DJ cleanly.
    func cancelPendingDetection() {
        let work = {
            self.requestGeneration &+= 1
            self.manager.stopUpdatingLocation()
            self.activeGeocoderKo?.cancelGeocode()
            self.activeGeocoderEn?.cancelGeocode()
            self.activeGeocoderKo = nil
            self.activeGeocoderEn = nil
            self.timeoutWork?.cancel()
            self.timeoutWork = nil
            self.isDetecting = false
            self.onResolvedCallbacks.removeAll()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func detectCurrentLocation(applyGlobally: Bool = true, completion: ((MacSuiteResolvedLocation) -> Void)? = nil) {
        let run = {
            let status = self.manager.authorizationStatus
            if status == .denied || status == .restricted {
                self.requestGeneration &+= 1
                self.permissionDenied = true
                self.isDetecting = false
                self.onResolvedCallbacks.removeAll()
                let isKo = L10n.shared.language == .ko
                self.statusMessage = isKo
                    ? "macOS 위치 서비스 권한이 꺼져 있습니다. 시스템 설정 → 개인정보 보호 및 보안 → 위치 서비스에서 MacSuite를 허용하세요."
                    : "macOS Location Services permission is off. Enable MacSuite in System Settings → Privacy & Security → Location Services."
                return
            }

            if let completion {
                self.onResolvedCallbacks.append(completion)
            }
            self.requestGeneration &+= 1
            let activeGen = self.requestGeneration
            self.permissionDenied = false
            self.isDetecting = true
            let isKo = L10n.shared.language == .ko
            self.statusMessage = isKo ? "정밀 위치 확인 중…" : "Detecting precise location…"

            if status == .notDetermined {
                self.manager.requestWhenInUseAuthorization()
            }
            self.manager.requestLocation()

            self.timeoutWork?.cancel()
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.isDetecting, self.requestGeneration == activeGen else { return }
                self.requestGeneration &+= 1
                self.manager.stopUpdatingLocation()
                self.activeGeocoderKo?.cancelGeocode()
                self.activeGeocoderEn?.cancelGeocode()
                self.activeGeocoderKo = nil
                self.activeGeocoderEn = nil
                self.isDetecting = false
                let ko = L10n.shared.language == .ko
                self.statusMessage = ko
                    ? "위치 응답이 지연되었습니다. Wi-Fi와 위치 서비스가 켜져 있는지 확인한 뒤 다시 시도하세요."
                    : "Location request timed out. Check Wi-Fi and Location Services and try again."
                self.onResolvedCallbacks.removeAll()
            }
            self.timeoutWork = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 14.0, execute: timeout)
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
    }

    /// Synchronizes a manual city or coordinate choice across Sky Observatory, Meridian Engine, and AI Playlist DJ,
    /// cancelling any in-flight CoreLocation callback so late responses never overwrite the user's choice.
    func applyManualSelection(
        nameKo: String,
        nameEn: String,
        latitude: Double,
        longitude: Double,
        timeZoneIdentifier: String? = nil
    ) {
        cancelPendingDetection()
        let resolved = MacSuiteResolvedLocation(
            nameKo: nameKo,
            nameEn: nameEn,
            latitude: latitude,
            longitude: longitude,
            accuracyMeters: nil,
            updatedAt: Date(),
            timeZoneIdentifier: timeZoneIdentifier
        )
        lastResolved = resolved
        if let data = resolved.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistCustomLocation)
        }
        AIDJVoiceService.shared.castConfig.weatherCityID = "detected"
    }

    /// Quietly refreshes location on launch ONLY if the user has already granted CoreLocation permission
    /// and has never customized their location away from the factory default Seoul preset.
    func autoDetectIfAuthorizedAndDefault() {
        guard isAuthorized else { return }
        let skyLoc = SkyObservatoryService.shared.config.location
        guard skyLoc.id == "seoul", lastResolved == nil else { return }
        detectCurrentLocation(applyGlobally: true)
    }

    func openLocationPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        DispatchQueue.main.async {
            if status == .denied || status == .restricted {
                self.permissionDenied = true
                if self.isDetecting {
                    self.isDetecting = false
                    self.timeoutWork?.cancel()
                    let isKo = L10n.shared.language == .ko
                    self.statusMessage = isKo
                        ? "위치 권한이 거부되었습니다. 시스템 설정에서 허용하거나 도시를 직접 선택하세요."
                        : "Location permission was denied. Enable it in System Settings or select a city manually."
                    self.onResolvedCallbacks.removeAll()
                }
            } else if status == .authorizedAlways || status == .authorized {
                self.permissionDenied = false
                if self.isDetecting {
                    manager.requestLocation()
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let capturedGen: UInt64
        if Thread.isMainThread {
            guard isDetecting, acceptedGeneration != requestGeneration else { return }
            acceptedGeneration = requestGeneration
            capturedGen = requestGeneration
        } else {
            var gen: UInt64 = 0
            var accepted = false
            DispatchQueue.main.sync {
                if self.isDetecting && self.acceptedGeneration != self.requestGeneration {
                    self.acceptedGeneration = self.requestGeneration
                    gen = self.requestGeneration
                    accepted = true
                }
            }
            guard accepted else { return }
            capturedGen = gen
        }
        let lat = loc.coordinate.latitude
        let lon = loc.coordinate.longitude
        let acc = loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil

        // Dual-locale reverse geocoding so both Korean ("성남 분당") and English ("Bundang, Seongnam") are accurate.
        let geoKo = CLGeocoder()
        let geoEn = CLGeocoder()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isDetecting, self.requestGeneration == capturedGen else { return }
            self.activeGeocoderKo?.cancelGeocode()
            self.activeGeocoderEn?.cancelGeocode()
            self.activeGeocoderKo = geoKo
            self.activeGeocoderEn = geoEn
        }
        geoKo.reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "ko_KR")) { [weak self] marksKo, _ in
            let pmKo = marksKo?.first
            let nameKo = MacSuiteLocationSupport.formatKoreanPlacemark(
                countryCode: pmKo?.isoCountryCode,
                administrativeArea: pmKo?.administrativeArea,
                locality: pmKo?.locality,
                subLocality: pmKo?.subLocality,
                latitude: lat,
                longitude: lon
            )
            geoEn.reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "en_US")) { [weak self] marksEn, _ in
                let pmEn = marksEn?.first ?? pmKo
                let nameEn = MacSuiteLocationSupport.formatEnglishPlacemark(
                    countryCode: pmEn?.isoCountryCode,
                    administrativeArea: pmEn?.administrativeArea,
                    locality: pmEn?.locality,
                    subLocality: pmEn?.subLocality,
                    latitude: lat,
                    longitude: lon
                )
                let tzID = pmKo?.timeZone?.identifier ?? pmEn?.timeZone?.identifier ?? TimeZone.current.identifier
                let resolved = MacSuiteResolvedLocation(
                    nameKo: nameKo,
                    nameEn: nameEn,
                    latitude: lat,
                    longitude: lon,
                    accuracyMeters: acc,
                    updatedAt: Date(),
                    timeZoneIdentifier: tzID
                )
                DispatchQueue.main.async {
                    guard let self, self.isDetecting, self.requestGeneration == capturedGen else { return }
                    self.finishResolution(resolved)
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async {
            guard self.isDetecting else { return }
            let status = manager.authorizationStatus
            if status == .notDetermined { return }
            self.timeoutWork?.cancel()
            self.isDetecting = false
            let isKo = L10n.shared.language == .ko
            if status == .denied || status == .restricted {
                self.permissionDenied = true
                self.statusMessage = isKo
                    ? "위치 권한이 거부되었습니다. 시스템 설정 → 개인정보 보호 및 보안 → 위치 서비스에서 허용하세요."
                    : "Location permission denied. Enable it in System Settings → Privacy & Security → Location Services."
            } else {
                self.statusMessage = isKo
                    ? "현재 위치를 가져오지 못했습니다. Wi-Fi 연결 상태를 확인하거나 도시를 선택하세요."
                    : "Could not read current location. Check Wi-Fi or choose a city manually."
            }
            self.onResolvedCallbacks.removeAll()
        }
    }

    private func finishResolution(_ resolved: MacSuiteResolvedLocation) {
        timeoutWork?.cancel()
        isDetecting = false
        permissionDenied = false
        lastResolved = resolved

        if let data = resolved.encode() {
            UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistCustomLocation)
        }

        // 1. Sync SkyObservatoryConfig
        let skyLoc = SkyObservatoryLocation(
            id: "detected",
            nameKo: resolved.nameKo,
            nameEn: resolved.nameEn,
            latitude: resolved.latitude,
            longitude: resolved.longitude,
            timeZoneIdentifier: resolved.timeZoneIdentifier
        )
        SkyObservatoryService.shared.updateConfig { cfg in
            cfg.location = skyLoc
        }

        // 2. Sync Meridian Engine coordinates + display names
        MainActor.assumeIsolated {
            MeridianObservatoryCoordinator.shared.setCustomCoordinates(
                lat: resolved.latitude,
                lon: resolved.longitude,
                nameKo: resolved.nameKo,
                nameEn: resolved.nameEn,
                timeZoneIdentifier: resolved.timeZoneIdentifier
            )
        }

        // 3. Sync AI Playlist DJ weather & Star News city
        AIDJVoiceService.shared.castConfig.weatherCityID = "detected"

        let isKo = L10n.shared.language == .ko
        let accText: String
        if let acc = resolved.accuracyMeters {
            accText = acc < 1000
                ? String(format: " (±%.0fm)", acc)
                : String(format: " (±%.1fkm)", acc / 1000.0)
        } else {
            accText = ""
        }
        statusMessage = isKo
            ? "감지된 위치: \(resolved.nameKo)\(accText)"
            : "Detected: \(resolved.nameEn)\(accText)"

        let callbacks = onResolvedCallbacks
        onResolvedCallbacks.removeAll()
        for cb in callbacks { cb(resolved) }
    }
}
