import Foundation

/// Manages persistence for `AppSettings` and per-peer `TrustedPeerRecord`s, plus watches
/// `~/.config/karabiner` directory (not just the file, since Karabiner replaces karabiner.json atomically).
final class SettingsStore {
    private static let settingsKey = "TailIME.AppSettings.v1"
    private static let trustedPeersKey = "TailIME.TrustedPeers.v1"
    private static let legacyIdentityImportedKey = "TailIME.LegacyIdentityImported.v1"
    private static let verifiedPeerIDsKey = "TailIME.VerifiedPeerIDs.v1"

    private let defaults: UserDefaults
    private let legacyDefaults: UserDefaults?
    private let lock = NSLock()

    private var _settings: AppSettings
    private var _trustedPeers: [String: TrustedPeerRecord] // deviceID -> record
    private var _legacyIdentityImported: Bool
    private var _verifiedPeerIDs: Set<String>

    private var karabinerDirFD: Int32 = -1
    private var karabinerWatcher: DispatchSourceFileSystemObject?

    var onSettingsChanged: ((AppSettings) -> Void)?
    var onTrustedPeersChanged: (([TrustedPeerRecord]) -> Void)?
    var onKarabinerConfigChanged: (() -> Void)?

    init(defaults: UserDefaults = .standard,
         legacyDefaults: UserDefaults? = UserDefaults(suiteName: "com.tailime.app")) {
        self.defaults = defaults
        self.legacyDefaults = legacyDefaults
        self._legacyIdentityImported = defaults.bool(forKey: Self.legacyIdentityImportedKey)
        self._verifiedPeerIDs = Set(defaults.stringArray(forKey: Self.verifiedPeerIDsKey) ?? [])

        if let data = defaults.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self._settings = decoded
        } else if let legacyData = legacyDefaults?.data(forKey: Self.settingsKey),
                  let decoded = try? JSONDecoder().decode(AppSettings.self, from: legacyData) {
            self._settings = decoded
            defaults.set(legacyData, forKey: Self.settingsKey)
        } else {
            self._settings = AppSettings()
        }

        if let data = defaults.data(forKey: Self.trustedPeersKey),
           let list = try? JSONDecoder().decode([TrustedPeerRecord].self, from: data) {
            self._trustedPeers = Dictionary(uniqueKeysWithValues: list.map { ($0.deviceID, $0) })
        } else if let legacyData = legacyDefaults?.data(forKey: Self.trustedPeersKey),
                  let list = try? JSONDecoder().decode([TrustedPeerRecord].self, from: legacyData) {
            self._trustedPeers = Dictionary(uniqueKeysWithValues: list.map { ($0.deviceID, $0) })
            defaults.set(legacyData, forKey: Self.trustedPeersKey)
        } else {
            self._trustedPeers = [:]
        }
    }

    private func readLegacyTrustedPeers() -> [TrustedPeerRecord] {
        guard let legacyData = legacyDefaults?.data(forKey: Self.trustedPeersKey),
              let legacyList = try? JSONDecoder().decode([TrustedPeerRecord].self, from: legacyData) else {
            return []
        }
        return legacyList
    }

    /// True when at least one peer imported from standalone TailIME (`com.tailime.app`)
    /// is still in MacSuite's trusted peer list and has never authenticated with MacSuite's
    /// current Keychain identity (and the legacy TailIME Keychain identity has not been imported).
    var hasLegacyIdentityMismatch: Bool {
        lock.lock()
        let imported = _legacyIdentityImported
        let currentIDs = Set(_trustedPeers.keys)
        let verifiedIDs = _verifiedPeerIDs
        lock.unlock()
        guard !imported, !currentIDs.isEmpty else { return false }
        let legacyIDs = Set(readLegacyTrustedPeers().map(\.deviceID))
        let unverifiedLegacyPeers = currentIDs.intersection(legacyIDs).subtracting(verifiedIDs)
        return !unverifiedLegacyPeers.isEmpty
    }

    /// True if any currently trusted peer either authenticated with MacSuite's current
    /// (non-legacy) identity OR was added independently of standalone TailIME (meaning
    /// an existing MacSuite installation paired it before `verifiedPeerIDs` existed).
    var hasAnyVerifiedNonLegacyPeer: Bool {
        lock.lock()
        let imported = _legacyIdentityImported
        let currentIDs = Set(_trustedPeers.keys)
        let verifiedIDs = _verifiedPeerIDs
        lock.unlock()
        guard !imported, !currentIDs.isEmpty else { return false }
        if !currentIDs.intersection(verifiedIDs).isEmpty { return true }
        let legacyIDs = Set(readLegacyTrustedPeers().map(\.deviceID))
        return !currentIDs.subtracting(legacyIDs).isEmpty
    }

    func markPeerAuthenticated(deviceID: String) {
        guard !deviceID.isEmpty else { return }
        lock.lock()
        let inserted = _verifiedPeerIDs.insert(deviceID).inserted
        let snapshot = Array(_verifiedPeerIDs)
        lock.unlock()
        if inserted {
            defaults.set(snapshot, forKey: Self.verifiedPeerIDsKey)
        }
    }

    func markLegacyIdentityImported() {
        lock.lock()
        _legacyIdentityImported = true
        _verifiedPeerIDs.removeAll()
        lock.unlock()
        defaults.set(true, forKey: Self.legacyIdentityImportedKey)
        defaults.removeObject(forKey: Self.verifiedPeerIDsKey)
    }

    deinit {
        stopWatchingKarabinerDirectory()
    }

    var settings: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return _settings
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        let updated: AppSettings
        lock.lock()
        mutate(&_settings)
        updated = _settings
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: Self.settingsKey)
        }
        lock.unlock()
        onSettingsChanged?(updated)
    }

    var trustedPeers: [TrustedPeerRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Array(_trustedPeers.values).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func trustedPeer(deviceID: String) -> TrustedPeerRecord? {
        lock.lock()
        defer { lock.unlock() }
        return _trustedPeers[deviceID]
    }

    func trustedPeer(matchingIP ip: String) -> TrustedPeerRecord? {
        let lower = ip.lowercased()
        lock.lock()
        defer { lock.unlock() }
        return _trustedPeers.values.first { $0.lastKnownIP?.lowercased() == lower }
    }

    func saveTrustedPeer(_ record: TrustedPeerRecord) {
        let list: [TrustedPeerRecord]
        lock.lock()
        // If re-pairing a node that rotated its Curve25519 identity on the same Tailscale IP,
        // evict the superseded stale record so `trustedPeer(matchingIP:)` never picks a dead key.
        if let rawIP = record.lastKnownIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           TailscaleIPValidator.isTailscaleIP(rawIP) {
            let normalizedIP = rawIP.lowercased()
            let staleIDs = _trustedPeers.compactMap { id, existing -> String? in
                guard id != record.deviceID,
                      existing.lastKnownIP?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedIP else {
                    return nil
                }
                return id
            }
            var removedAnyVerified = false
            for staleID in staleIDs {
                _trustedPeers.removeValue(forKey: staleID)
                if _verifiedPeerIDs.remove(staleID) != nil {
                    removedAnyVerified = true
                }
            }
            if removedAnyVerified {
                defaults.set(Array(_verifiedPeerIDs), forKey: Self.verifiedPeerIDsKey)
            }
        }
        _trustedPeers[record.deviceID] = record
        list = Array(_trustedPeers.values)
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Self.trustedPeersKey)
        }
        lock.unlock()
        onTrustedPeersChanged?(list)
    }

    func removeTrustedPeer(deviceID: String) {
        let list: [TrustedPeerRecord]
        lock.lock()
        _trustedPeers.removeValue(forKey: deviceID)
        let removedVerified = _verifiedPeerIDs.remove(deviceID) != nil
        let verifiedSnapshot = Array(_verifiedPeerIDs)
        list = Array(_trustedPeers.values)
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Self.trustedPeersKey)
        }
        if removedVerified {
            defaults.set(verifiedSnapshot, forKey: Self.verifiedPeerIDsKey)
        }
        lock.unlock()
        onTrustedPeersChanged?(list)
    }

    func updateTrustedPeerIP(deviceID: String, ip: String, os: String? = nil) {
        lock.lock()
        guard var existing = _trustedPeers[deviceID] else {
            lock.unlock()
            return
        }
        var changed = false
        if !ip.isEmpty && existing.lastKnownIP != ip {
            existing.lastKnownIP = ip
            changed = true
        }
        if let os, !os.isEmpty, os.lowercased() != "unknown", existing.os != os {
            existing.os = os
            changed = true
        }
        guard changed else {
            lock.unlock()
            return
        }
        _trustedPeers[deviceID] = existing
        let list = Array(_trustedPeers.values)
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Self.trustedPeersKey)
        }
        lock.unlock()
        onTrustedPeersChanged?(list)
    }

    var isWatchingKarabinerDirectory: Bool {
        karabinerWatcher != nil
    }

    /// Ensures the `~/.config/karabiner` directory watcher is attached once the directory exists
    /// (e.g. if Karabiner-Elements was installed after MacSuite launched). Returns true when newly attached.
    @discardableResult
    func ensureKarabinerDirectoryWatcherStarted() -> Bool {
        guard karabinerWatcher == nil else { return false }
        let dirPath = KarabinerConfigParser.defaultConfigDirectory
        guard FileManager.default.fileExists(atPath: dirPath) else { return false }
        startWatchingKarabinerDirectory()
        return karabinerWatcher != nil
    }

    /// Watches `~/.config/karabiner` directory for atomic rewrites of `karabiner.json`.
    func startWatchingKarabinerDirectory() {
        stopWatchingKarabinerDirectory()
        let dirPath = KarabinerConfigParser.defaultConfigDirectory
        let fd = open(dirPath, O_EVTONLY)
        guard fd >= 0 else { return }
        karabinerDirFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            // Debounce slightly for atomic replace completion
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
                self?.onKarabinerConfigChanged?()
            }
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.karabinerDirFD, fd >= 0 {
                close(fd)
                self?.karabinerDirFD = -1
            }
        }
        source.resume()
        karabinerWatcher = source
    }

    func stopWatchingKarabinerDirectory() {
        karabinerWatcher?.cancel()
        karabinerWatcher = nil
    }
}
