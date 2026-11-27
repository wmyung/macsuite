// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreAudio
import Foundation
import IOBluetooth
import IOKit
import os

/// Universal Bluetooth earphone/headphone quick-connect and microphone-lock service.
/// Supports AirPods AND all standard third-party Bluetooth audio devices (Sony, Bose,
/// Galaxy Buds, Beats, Sennheiser, etc.) via IOBluetooth + CoreAudio.
final class BluetoothAudioService: NSObject, ObservableObject {
    static let shared = BluetoothAudioService()

    @Published private(set) var devices: [BluetoothAudioDeviceInfo] = []
    @Published private(set) var nonBluetoothMics: [AudioInputCandidate] = []
    @Published private(set) var currentInputName: String = ""
    @Published private(set) var currentInputIsBluetooth = false
    @Published private(set) var busyAddresses: Set<String> = []
    @Published private(set) var statusMessage: String?

    private let btQueue = DispatchQueue(label: "com.wmyung.macsuite.bluetooth-audio.bt", qos: .userInitiated)
    private let halQueue = DispatchQueue(label: "com.wmyung.macsuite.bluetooth-audio.hal", qos: .userInitiated)
    private var connectNotification: IOBluetoothUserNotification?
    private var registeredAudioSelectors: [AudioObjectPropertySelector] = []
    private let runningLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    private var isStarted: Bool {
        runningLock.withLock { $0 }
    }

    private override init() {
        super.init()
    }

    var micLockEnabled: Bool {
        AppFeature.bluetoothAudio.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.bluetoothAudioMicLock)
    }

    var setOutputOnConnect: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.bluetoothAudioSwitchOutput)
    }

    var preferredMicUID: String {
        UserDefaults.standard.string(forKey: DefaultsKey.bluetoothAudioPreferredMicUID) ?? ""
    }

    var favoriteAddress: String {
        (UserDefaults.standard.string(forKey: DefaultsKey.bluetoothAudioFavoriteAddress) ?? "").lowercased()
    }

    func syncWithPreferences() {
        if AppFeature.bluetoothAudio.isAvailable {
            start()
        } else {
            stop()
        }
    }

    func start() {
        let shouldInstall = runningLock.withLock { state -> Bool in
            if state { return false }
            state = true
            return true
        }
        if shouldInstall {
            connectNotification = IOBluetoothDevice.register(
                forConnectNotifications: self,
                selector: #selector(handleBluetoothConnect(_:device:))
            )
            installAudioListeners()
        }
        refresh()
        if micLockEnabled {
            enforceMicLockIfNeeded()
        }
    }

    func stop() {
        let wasRunning = runningLock.withLock { state -> Bool in
            guard state else { return false }
            state = false
            return true
        }
        guard wasRunning else { return }
        connectNotification?.unregister()
        connectNotification = nil
        removeAudioListeners()
        devices = []
        nonBluetoothMics = []
        busyAddresses = []
    }

    func isFavorite(_ device: BluetoothAudioDeviceInfo) -> Bool {
        !favoriteAddress.isEmpty && device.address.lowercased() == favoriteAddress
    }

    func toggleFavorite(_ device: BluetoothAudioDeviceInfo) {
        let lower = device.address.lowercased()
        if favoriteAddress == lower {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.bluetoothAudioFavoriteAddress)
        } else {
            UserDefaults.standard.set(lower, forKey: DefaultsKey.bluetoothAudioFavoriteAddress)
        }
        refresh()
    }

    func refresh() {
        let fav = favoriteAddress
        btQueue.async { [weak self] in
            let btList = Self.discoverPairedAudioDevices(favoriteAddress: fav)
            let inputs = Self.readAudioInputCandidates()
            let cur = inputs.first(where: \.isCurrentDefault)
            DispatchQueue.main.async {
                guard let self, self.isStarted else { return }
                self.devices = btList
                self.nonBluetoothMics = inputs.filter { !$0.isBluetooth }
                self.currentInputName = cur?.name ?? ""
                self.currentInputIsBluetooth = cur?.isBluetooth ?? false
            }
        }
    }

    func toggleConnection(for device: BluetoothAudioDeviceInfo) {
        let key = device.id
        guard !busyAddresses.contains(key) else { return }
        busyAddresses.insert(key)
        statusMessage = nil

        let shouldSwitchOutput = setOutputOnConnect
        let shouldLockMic = micLockEnabled
        let targetName = device.name
        let address = device.address
        let wantDisconnect = device.isConnected

        btQueue.async { [weak self] in
            guard let btDevice = IOBluetoothDevice(addressString: address) else {
                DispatchQueue.main.async {
                    self?.busyAddresses.remove(key)
                    self?.statusMessage = "Bluetooth device handle unavailable."
                }
                return
            }

            let status: IOReturn
            if wantDisconnect {
                status = btDevice.closeConnection()
            } else {
                status = btDevice.openConnection(nil, withPageTimeout: 8000, authenticationRequired: false)
            }

            if !wantDisconnect && status == kIOReturnSuccess {
                // Allow CoreAudio ~0.8s to register the newly connected A2DP output/input endpoints.
                Thread.sleep(forTimeInterval: 0.8)
                if shouldSwitchOutput {
                    Self.selectDefaultOutputMatching(deviceName: targetName)
                }
                if shouldLockMic {
                    self?.halQueue.async { [weak self] in
                        self?.enforceMicLockOnHALQueue()
                    }
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busyAddresses.remove(key)
                if status != kIOReturnSuccess {
                    self.statusMessage = wantDisconnect
                        ? "Failed to disconnect \(targetName) (\(status))."
                        : "Could not connect to \(targetName) — ensure it is powered on and nearby."
                }
                self.refresh()
            }
        }
    }

    func enforceMicLockIfNeeded() {
        guard isStarted, micLockEnabled else { return }
        // Respect AudioPriority if it is explicitly steering input devices.
        if AppFeature.audioPriority.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.audioPriorityInputEnabled) {
            return
        }
        halQueue.async { [weak self] in
            self?.enforceMicLockOnHALQueue()
        }
    }

    // MARK: - Bluetooth & CoreAudio Notifications

    @objc private func handleBluetoothConnect(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        guard isStarted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refresh()
            self?.enforceMicLockIfNeeded()
        }
    }

    private static let audioListenerProc: AudioObjectPropertyListenerProc = { _, _, _, clientData in
        guard let clientData else { return noErr }
        let service = Unmanaged<BluetoothAudioService>.fromOpaque(clientData).takeUnretainedValue()
        service.handleCoreAudioChange()
        return noErr
    }

    private func handleCoreAudioChange() {
        guard isStarted else { return }
        if micLockEnabled {
            halQueue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.enforceMicLockOnHALQueue()
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
        }
    }

    private func installAudioListeners() {
        guard registeredAudioSelectors.isEmpty else { return }
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var addr = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &addr, Self.audioListenerProc, refCon) == noErr {
                registeredAudioSelectors.append(selector)
            }
        }
    }

    private func removeAudioListeners() {
        guard !registeredAudioSelectors.isEmpty else { return }
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        for selector in registeredAudioSelectors {
            var addr = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &addr, Self.audioListenerProc, refCon)
        }
        registeredAudioSelectors.removeAll()
    }

    // MARK: - Discovery & CoreAudio Routing

    private func enforceMicLockOnHALQueue() {
        guard isStarted, micLockEnabled else { return }
        if AppFeature.audioPriority.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.audioPriorityInputEnabled) {
            return
        }
        let candidates = Self.readAudioInputCandidates()
        guard let current = candidates.first(where: \.isCurrentDefault),
              current.isBluetooth else {
            return
        }
        let pref = preferredMicUID
        guard let target = BluetoothAudioClassifier.targetLockedInput(candidates: candidates, preferredUID: pref),
              let targetID = Self.audioDeviceID(forUID: target.uid) else {
            return
        }
        var id = targetID
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioObjectID>.size),
            &id
        )
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
        }
    }

    private static func discoverPairedAudioDevices(favoriteAddress: String) -> [BluetoothAudioDeviceInfo] {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        let batteryByAddr = readBluetoothBatteryByAddress()
        var result: [BluetoothAudioDeviceInfo] = []

        for dev in paired {
            guard let addr = dev.addressString, !addr.isEmpty else { continue }
            let name = dev.name ?? addr
            let major = UInt32(dev.deviceClassMajor)
            let minor = UInt32(dev.deviceClassMinor)
            let services = (dev.services as? [IOBluetoothSDPServiceRecord]) ?? []
            let hasAudioSvc = services.contains { rec in
                let sname = (rec.getServiceName() ?? "").lowercased()
                return sname.contains("audio") || sname.contains("headset") || sname.contains("handsfree")
                    || sname.contains("a2dp") || sname.contains("avrcp")
            }
            guard BluetoothAudioClassifier.isAudioDevice(
                majorClass: major,
                minorClass: minor,
                name: name,
                hasAudioService: hasAudioSvc
            ) else { continue }

            let normalizedAddr = addr.lowercased().replacingOccurrences(of: ":", with: "-")
            let battery = batteryByAddr[normalizedAddr]
            result.append(BluetoothAudioDeviceInfo(
                address: addr,
                name: name,
                isConnected: dev.isConnected(),
                kind: BluetoothAudioClassifier.classifyKind(minorClass: minor, name: name),
                batteryPercent: battery
            ))
        }

        return result.sorted { lhs, rhs in
            let lFav = !favoriteAddress.isEmpty && lhs.address.lowercased() == favoriteAddress
            let rFav = !favoriteAddress.isEmpty && rhs.address.lowercased() == favoriteAddress
            if lFav != rFav { return lFav && !rFav }
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected && !rhs.isConnected }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func readBluetoothBatteryByAddress() -> [String: Int] {
        var map: [String: Int] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else {
            return map
        }
        defer { IOObjectRelease(iterator) }
        while case let svc = IOIteratorNext(iterator), svc != 0 {
            defer { IOObjectRelease(svc) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(svc, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = propsRef?.takeRetainedValue() as? [String: Any],
                  let addr = props["DeviceAddress"] as? String,
                  let pct = props["BatteryPercent"] as? Int,
                  (0...100).contains(pct) else { continue }
            map[addr.lowercased().replacingOccurrences(of: ":", with: "-")] = pct
        }
        return map
    }

    private static func readAudioInputCandidates() -> [AudioInputCandidate] {
        let defaultID = defaultAudioDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)
        var result: [AudioInputCandidate] = []
        for devID in allAudioDeviceIDs() {
            guard deviceHasStreams(devID, scope: kAudioDevicePropertyScopeInput) else { continue }
            guard let uid = deviceStringProperty(devID, selector: kAudioDevicePropertyDeviceUID),
                  let name = deviceStringProperty(devID, selector: kAudioObjectPropertyName) else { continue }
            let transport = deviceTransportType(devID)
            let isBT = (transport == kAudioDeviceTransportTypeBluetooth
                        || transport == kAudioDeviceTransportTypeBluetoothLE)
            let isBuiltIn = (transport == kAudioDeviceTransportTypeBuiltIn)
            result.append(AudioInputCandidate(
                uid: uid,
                name: name,
                isBuiltIn: isBuiltIn,
                isBluetooth: isBT,
                isCurrentDefault: devID == defaultID
            ))
        }
        return result.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn && !rhs.isBuiltIn }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func selectDefaultOutputMatching(deviceName: String) {
        let lowerTarget = deviceName.lowercased()
        var btOutputs: [(id: AudioObjectID, lowerName: String)] = []
        for devID in allAudioDeviceIDs() {
            guard deviceHasStreams(devID, scope: kAudioDevicePropertyScopeOutput) else { continue }
            guard let name = deviceStringProperty(devID, selector: kAudioObjectPropertyName) else { continue }
            let transport = deviceTransportType(devID)
            let isBT = (transport == kAudioDeviceTransportTypeBluetooth
                        || transport == kAudioDeviceTransportTypeBluetoothLE)
            guard isBT else { continue }
            btOutputs.append((devID, name.lowercased()))
        }
        let chosen = btOutputs.first(where: { $0.lowerName == lowerTarget })
            ?? btOutputs.first(where: { $0.lowerName.contains(lowerTarget) || lowerTarget.contains($0.lowerName) })
        guard let matched = chosen else { return }
        var id = matched.id
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioObjectID>.size),
            &id
        )
    }

    private static func audioDeviceID(forUID targetUID: String) -> AudioObjectID? {
        allAudioDeviceIDs().first { deviceStringProperty($0, selector: kAudioDevicePropertyDeviceUID) == targetUID }
    }

    private static func allAudioDeviceIDs() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    private static func defaultAudioDeviceID(selector: AudioObjectPropertySelector) -> AudioObjectID {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else {
            return 0
        }
        return id
    }

    private static func deviceHasStreams(_ deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr && size > 0
    }

    private static func deviceTransportType(_ deviceID: AudioObjectID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport)
        return transport
    }

    private static func deviceStringProperty(_ deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &cfStr) == noErr,
              let value = cfStr?.takeRetainedValue() else {
            return nil
        }
        return value as String
    }
}
