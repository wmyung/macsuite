// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CryptoKit
import CSystemBridge
import Darwin
import Foundation
import NetFS
import Network
import Security

/// Rejects any non-HTTPS or untrusted-host redirect hop during official `rclone` archive downloads.
private final class TrustedRcloneDownloadDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let nextURL = request.url, CloudDriveMountSupport.isTrustedRcloneDownloadURL(nextURL) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}

/// RaiDrive-style Multi-Account Google Drive local mount service using macOS native NFS
/// (`rclone nfsmount` — zero macFUSE kext, zero sudo, Apple Silicon native) with isolated
/// Keychain-encrypted `rclone.conf`, non-blocking `getfsstat` mount verification, disk-backed
/// NFS handle cache, per-account serial FIFO queues, sleep/wake & network recovery, bounded
/// auto-reconnect, dirty-VFS data-loss protection, in-place OAuth re-authentication, and
/// SHA-256-verified 1-click `rclone` installation.
final class CloudDriveMountService: ObservableObject {
    static let shared = CloudDriveMountService()

    @Published private(set) var rclonePath: String?
    @Published private(set) var rcloneVersion: String?
    @Published private(set) var isInstallingRclone: Bool = false
    @Published private(set) var isOfficialGoogleDriveInstalled: Bool = false
    @Published private(set) var officialGoogleDriveAppURL: URL?
    @Published private(set) var officialGoogleDrives: [OfficialGoogleDriveItem] = []
    @Published private(set) var savedGoogleClientID: String = ""
    @Published private(set) var hasSavedGoogleClientSecret: Bool = false
    @Published private(set) var accounts: [CloudDriveAccount] = []
    @Published private(set) var states: [UUID: CloudDriveConnectionState] = [:]
    @Published private(set) var activeMountPoints: [UUID: URL] = [:]
    @Published private(set) var quotas: [UUID: CloudDriveQuota] = [:]
    @Published private(set) var isAuthorizing: Bool = false
    @Published private(set) var reauthorizingAccountID: UUID?
    @Published private(set) var lastAddedAccountID: UUID?
    @Published private(set) var lastMountedURL: URL?
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published var openFinderOnConnect: Bool {
        didSet {
            UserDefaults.standard.set(openFinderOnConnect, forKey: DefaultsKey.cloudDriveOpenFinderOnConnect)
        }
    }
    @Published var showDesktopShortcuts: Bool {
        didSet {
            UserDefaults.standard.set(showDesktopShortcuts, forKey: DefaultsKey.cloudDriveShowDesktopShortcuts)
            let newVal = showDesktopShortcuts
            lock.withLock {
                lockedShowDesktopShortcuts = newVal
                if newVal { desktopShortcutsEverEnabled = true }
            }
            scheduleDesktopShortcutReconcile()
        }
    }

    /// Dedicated queues so OAuth browser waits, quota queries, and different accounts never block each other.
    private let authQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.auth", qos: .userInitiated)
    private let mountQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.mount", qos: .userInitiated, attributes: .concurrent)
    private let quotaQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.quota", qos: .utility)
    private let monitorQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.monitor", qos: .utility)
    /// Strict serial queue for all Desktop shortcut operations so toggles and mount/unmount transitions never race.
    private let desktopShortcutQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.desktop-shortcuts", qos: .utility)

    private let lock = NSLock()
    /// Strict per-account serial FIFO queues so unmount/update/remove/reauth wait cleanly for any in-flight mount
    /// instead of silently skipping, while separate accounts mount/unmount concurrently.
    private var accountQueues: [UUID: DispatchQueue] = [:]
    private enum MountCheckState {
        case mounted
        case notMounted
        case unknown
    }

    private var mountedProcesses: [UUID: Process] = [:]
    private var mountedAt: [UUID: Date] = [:]
    private var lockedActiveMountPoints: [UUID: URL] = [:]
    private var lockedDesktopShortcuts: [UUID: String] = [:]
    private var lockedShowDesktopShortcuts: Bool = false
    private var desktopShortcutsEverEnabled: Bool = false
    private var ebusyBlockedAt: [String: Date] = [:]
    private var intentionalUnmountIDs: Set<UUID> = []
    private var reconnectAttempts: [UUID: Int] = [:]
    private var pendingReconnectItems: [UUID: DispatchWorkItem] = [:]
    private var offlineRecoverableIDs: Set<UUID> = []
    private var lockedStates: [UUID: CloudDriveConnectionState] = [:]
    private var lockedAccounts: [CloudDriveAccount] = []
    private var activeAuthProcess: Process?
    private var authCancelled: Bool = false
    private var isStarted: Bool = false
    private var lifecycleGeneration: UInt64 = 0

    private var watchdogTimer: DispatchSourceTimer?
    private var activeMountActivityToken: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private var wasNetworkOffline: Bool = false
    private var accountsMountedBeforeSleep: Set<UUID> = []
    private var sleepSuspendedIDs: Set<UUID> = []
    private var pendingWakeWorkItem: DispatchWorkItem?
    private var isSystemSleeping: Bool = false
    private var sleepEpoch: UInt64 = 0

    private static let keychainService = "com.wmyung.macsuite.cloud-drive"
    private static let vaultKeychainAccount = "cloud-drive-vault-v1"
    private static let legacyPassphraseAccount = "rclone-config-passphrase"
    private static let legacyGlobalGoogleSecretAccount = "global-google-oauth-client-secret"
    private static let legacyRemoteSecretKeys = ["pass", "access_key_id", "secret_access_key"]
    private static let desktopShortcutXattrName = "com.wmyung.macsuite.cloud-drive-shortcut"
    private static let desktopShortcutXattrValue = "1"

    /// Serializes all Keychain vault access & in-memory caching so concurrent auto-mounts
    /// never race into duplicate Keychain prompts.
    private let vaultQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.vault", qos: .userInitiated)
    private var cachedVault: CloudDriveSecretVault?
    private var skippedConflictingLegacyAccounts: Set<String> = []

    private enum KeychainReadOutcome<T> {
        case found(T)
        case notFound
        case accessDenied(OSStatus)
        case corrupt
    }

    var mountsRootDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(CloudDriveMountSupport.defaultMountsFolderName, isDirectory: true)
    }

    private var desktopDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)
    }

    private var configDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("CloudDrive", isDirectory: true)
    }

    private var rcloneConfigURL: URL {
        configDirectory.appendingPathComponent("rclone.conf", isDirectory: false)
    }

    private var vfsCacheRootDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return caches
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("CloudDriveVFS", isDirectory: true)
    }

    private var nfsHandleCacheRootDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return caches
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("CloudDriveNFSHandles", isDirectory: true)
    }

    private var managedBinDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.cloudDriveOpenFinderOnConnect) != nil {
            self.openFinderOnConnect = defaults.bool(forKey: DefaultsKey.cloudDriveOpenFinderOnConnect)
        } else {
            self.openFinderOnConnect = true
        }
        let showDesk = defaults.bool(forKey: DefaultsKey.cloudDriveShowDesktopShortcuts)
        self.showDesktopShortcuts = showDesk
        self.lockedShowDesktopShortcuts = showDesk
        self.desktopShortcutsEverEnabled = showDesk
        self.savedGoogleClientID = defaults.string(forKey: DefaultsKey.cloudDriveGoogleClientID) ?? ""
        if defaults.object(forKey: DefaultsKey.cloudDriveHasGoogleClientSecret) != nil {
            self.hasSavedGoogleClientSecret = defaults.bool(forKey: DefaultsKey.cloudDriveHasGoogleClientSecret)
        } else {
            // Prompt-free Keychain attribute check so launching MacSuite NEVER triggers a Keychain dialog.
            let hasLegacy = keychainItemExistsWithoutPrompt(account: Self.legacyGlobalGoogleSecretAccount)
            let hasVaultWithClientID = !self.savedGoogleClientID.isEmpty
                && keychainItemExistsWithoutPrompt(account: Self.vaultKeychainAccount)
            self.hasSavedGoogleClientSecret = hasLegacy || hasVaultWithClientID
        }
        loadSavedAccounts()
        refreshOfficialGoogleDrives()
        let found = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory)
        rclonePath = found
        if let found {
            probeRcloneVersionAsync(path: found)
        }
    }

    deinit {
        stopSystemObservers()
        if let token = lock.withLock({ () -> NSObjectProtocol? in
            let t = activeMountActivityToken
            activeMountActivityToken = nil
            return t
        }) {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    private func serialQueue(for accountID: UUID) -> DispatchQueue {
        lock.withLock {
            if let existing = accountQueues[accountID] {
                return existing
            }
            let q = DispatchQueue(
                label: "com.wmyung.macsuite.cloud-drive.acct.\(accountID.uuidString.prefix(8))",
                qos: .userInitiated,
                target: mountQueue
            )
            accountQueues[accountID] = q
            return q
        }
    }

    // MARK: - Lifecycle

    func start() {
        let gen: UInt64? = lock.withLock {
            guard !isStarted else { return nil }
            isStarted = true
            lifecycleGeneration &+= 1
            // Clear prior stop()-era intentional unmounts so toggling the feature off and back on auto-mounts cleanly.
            intentionalUnmountIDs.removeAll()
            return lifecycleGeneration
        }
        guard let gen else { return }
        refreshEnvironment()
        installSystemObservers()
        let saved = lock.withLock { lockedAccounts }
        mountQueue.async { [weak self] in
            guard let self else { return }
            guard self.isLifecycleCurrent(gen) else { return }
            self.cleanupOrphanedMountsSync()
            for acc in saved where acc.autoMount {
                self.serialQueue(for: acc.id).async { [weak self] in
                    self?.mountSync(account: acc, isAutoReconnect: false, expectedGeneration: gen)
                }
            }
        }
    }

    func stop() {
        let shouldUnmount: Bool = lock.withLock {
            let prev = isStarted
            isStarted = false
            lifecycleGeneration &+= 1
            for (_, item) in pendingReconnectItems { item.cancel() }
            pendingReconnectItems.removeAll()
            pendingWakeWorkItem?.cancel()
            pendingWakeWorkItem = nil
            reconnectAttempts.removeAll()
            offlineRecoverableIDs.removeAll()
            accountsMountedBeforeSleep.removeAll()
            sleepSuspendedIDs.removeAll()
            return prev || !mountedProcesses.isEmpty || !lockedActiveMountPoints.isEmpty
        }
        stopSystemObservers()
        cancelAuthorization()
        if shouldUnmount {
            unmountAllSynchronously(timeoutSeconds: 6.0)
        }
        stopWatchdog()
    }

    private func isLifecycleCurrent(_ expectedGeneration: UInt64?) -> Bool {
        lock.withLock {
            guard isStarted else { return false }
            if let expected = expectedGeneration {
                return lifecycleGeneration == expected
            }
            return true
        }
    }

    func refreshEnvironment() {
        refreshOfficialGoogleDrives()
        let found = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory)
        DispatchQueue.main.async {
            if self.rclonePath != found {
                self.rclonePath = found
            }
            if found == nil {
                self.rcloneVersion = nil
            }
        }
        if let found {
            probeRcloneVersionAsync(path: found)
        }
    }

    // MARK: - Official Google Drive for Desktop Integration & Saved Personal OAuth

    private static func locateOfficialGoogleDriveAppURL() -> URL? {
        let fm = FileManager.default
        let candidates = [
            URL(fileURLWithPath: "/Applications/Google Drive.app", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Google Drive.app", isDirectory: true),
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    func refreshOfficialGoogleDrives() {
        quotaQueue.async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let detectedAppURL = Self.locateOfficialGoogleDriveAppURL()
            let cloudStorageDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage", isDirectory: true)
            var discovered: [OfficialGoogleDriveItem] = []
            if let entries = try? fm.contentsOfDirectory(atPath: cloudStorageDir.path) {
                for entry in entries.sorted() {
                    guard let label = CloudDriveMountSupport.parseOfficialGoogleDriveLabel(folderName: entry) else { continue }
                    let folderURL = cloudStorageDir.appendingPathComponent(entry, isDirectory: true)
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    discovered.append(OfficialGoogleDriveItem(id: folderURL.path, label: label, url: folderURL))
                }
            }
            DispatchQueue.main.async {
                self.officialGoogleDriveAppURL = detectedAppURL
                self.isOfficialGoogleDriveInstalled = (detectedAppURL != nil) || !discovered.isEmpty
                self.officialGoogleDrives = discovered
            }
        }
    }

    func openOfficialGoogleDriveApp() {
        if let appURL = officialGoogleDriveAppURL ?? Self.locateOfficialGoogleDriveAppURL() {
            NSWorkspace.shared.open(appURL)
        } else {
            openOfficialGoogleDriveDownload()
        }
    }

    func openOfficialGoogleDriveDownload() {
        if let url = URL(string: "https://www.google.com/drive/download/") {
            NSWorkspace.shared.open(url)
        }
    }

    func openOfficialGoogleDrive(_ item: OfficialGoogleDriveItem) {
        NSWorkspace.shared.open(item.url)
    }

    func saveGlobalGoogleOAuth(clientID: String, clientSecret: String) {
        let isKo = L10n.shared.language == .ko
        let cleanID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !cleanID.hasPrefix("-") else {
            errorMessage = isKo ? "유효한 Google OAuth Client ID를 입력해 주세요." : "Enter a valid Google OAuth Client ID."
            return
        }
        let existingSecret = loadGlobalGoogleClientSecret()
        let isChangingID = cleanID != savedGoogleClientID
        if cleanSecret.isEmpty && (isChangingID || existingSecret == nil || existingSecret?.isEmpty == true) {
            errorMessage = isKo
                ? "Google OAuth Client ID와 쌍을 이루는 Client Secret도 함께 입력해 주세요."
                : "Enter the matching Google OAuth Client Secret for this Client ID."
            return
        }
        if !cleanSecret.isEmpty {
            guard saveGlobalGoogleClientSecret(cleanSecret) else {
                errorMessage = isKo ? "Client Secret을 Keychain에 저장하지 못했습니다." : "Could not save Client Secret to Keychain."
                return
            }
        }
        UserDefaults.standard.set(cleanID, forKey: DefaultsKey.cloudDriveGoogleClientID)
        savedGoogleClientID = cleanID
        hasSavedGoogleClientSecret = (loadGlobalGoogleClientSecret() != nil)
        errorMessage = nil
        statusMessage = isKo
            ? "개인 Google OAuth 기본값을 저장했습니다. 앞으로 추가하는 모든 Google Drive 계정에 자동 적용됩니다."
            : "Saved default personal Google OAuth credentials for all new Google Drive accounts."
    }

    func clearGlobalGoogleOAuth() {
        let isKo = L10n.shared.language == .ko
        UserDefaults.standard.removeObject(forKey: DefaultsKey.cloudDriveGoogleClientID)
        deleteGlobalGoogleClientSecret()
        savedGoogleClientID = ""
        hasSavedGoogleClientSecret = false
        statusMessage = isKo ? "저장된 개인 Google OAuth 기본값을 삭제했습니다." : "Cleared saved personal Google OAuth defaults."
    }

    private func probeRcloneVersionAsync(path: String) {
        quotaQueue.async { [weak self] in
            guard let self else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = ["version"]
            proc.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            let sem = DispatchSemaphore(value: 0)
            proc.terminationHandler = { _ in sem.signal() }
            guard (try? proc.run()) != nil, sem.wait(timeout: .now() + 4.0) == .success else {
                Self.terminateProcessCleanly(proc, graceSeconds: 1.0)
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            try? pipe.fileHandleForReading.close()
            if proc.terminationStatus == 0,
               let firstLine = String(data: data, encoding: .utf8)?
                .split(whereSeparator: \.isNewline)
                .first
                .map({ String($0).trimmingCharacters(in: .whitespacesAndNewlines) }),
               firstLine.hasPrefix("rclone ") {
                DispatchQueue.main.async {
                    if self.rclonePath == path {
                        self.rcloneVersion = firstLine
                    }
                }
            }
        }
    }

    func openMountsRootInFinder() {
        ensureMountsRootExists()
        NSWorkspace.shared.open(mountsRootDirectory)
    }

    func revealMountsRootInFinder() {
        ensureMountsRootExists()
        NSWorkspace.shared.activateFileViewerSelecting([mountsRootDirectory])
    }

    func openURLInFinder(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func openAccountInFinder(_ account: CloudDriveAccount) {
        guard let mp = effectiveMountPoint(for: account) else { return }
        NSWorkspace.shared.open(mp)
    }

    func copyMountPathToClipboard(for account: CloudDriveAccount) -> String? {
        guard let mp = effectiveMountPoint(for: account) else { return nil }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(mp.path, forType: .string)
        return mp.path
    }

    /// Schedules a strictly serialized reconciliation of `~/Desktop/<DriveName>` symlinks against live state.
    /// Never touches `~/Desktop` at all if the user has never enabled Desktop shortcuts (zero spurious TCC prompts).
    private func scheduleDesktopShortcutReconcile() {
        let shouldWork: Bool = lock.withLock {
            lockedShowDesktopShortcuts || desktopShortcutsEverEnabled || !lockedDesktopShortcuts.isEmpty
        }
        guard shouldWork else { return }
        desktopShortcutQueue.async { [weak self] in
            self?.reconcileDesktopShortcutsSync()
        }
    }

    /// Reconciles `~/Desktop` symlinks on `desktopShortcutQueue` using live state under `lock`,
    /// directory-fd (`O_DIRECTORY`) + `O_SYMLINK | O_NOFOLLOW` descriptor checks, and an explicit
    /// MacSuite ownership xattr (`com.wmyung.macsuite.cloud-drive-shortcut = "1"`) so user files
    /// and user-created symlinks on Desktop are NEVER overwritten or deleted.
    private func reconcileDesktopShortcutsSync() {
        let (enabled, everEnabled, candidateMounted, trackedMap, accountsSnap): (
            Bool, Bool, [(UUID, URL, CloudDriveProvider)], [UUID: String], [CloudDriveAccount]
        ) = lock.withLock {
            let accountsByID = Dictionary(uniqueKeysWithValues: lockedAccounts.map { ($0.id, $0) })
            var mounted: [(UUID, URL, CloudDriveProvider)] = []
            for (id, url) in lockedActiveMountPoints {
                guard lockedStates[id]?.isMounted == true,
                      let acc = accountsByID[id] else { continue }
                if acc.provider == .smb {
                    mounted.append((id, url, .smb))
                } else if mountedProcesses[id]?.isRunning == true {
                    mounted.append((id, url, acc.provider))
                }
            }
            return (lockedShowDesktopShortcuts, desktopShortcutsEverEnabled, mounted, lockedDesktopShortcuts, lockedAccounts)
        }
        guard enabled || everEnabled || !trackedMap.isEmpty else { return }

        let smbMountedPaths: Set<String>? = candidateMounted.contains(where: { $0.2 == .smb })
            ? currentMountedSMBPaths()
            : nil
        var liveMounted: [UUID: URL] = [:]
        for (id, url, provider) in candidateMounted {
            guard CloudDriveMountSupport.isSafeDesktopShortcutTarget(url.path, mountsRoot: mountsRootDirectory.path) else {
                continue
            }
            if provider == .smb {
                let normLower = CloudDriveMountSupport.canonicalNormalizedPath(url.path).lowercased()
                guard smbMountedPaths?.contains(normLower) == true else { continue }
            }
            liveMounted[id] = url
        }

        let dirFD = open(desktopDirectory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard dirFD >= 0 else { return }
        defer { close(dirFD) }

        if !enabled {
            for (id, name) in trackedMap {
                removeOwnedDesktopSymlink(named: name, inDirFD: dirFD)
                lock.withLock { _ = lockedDesktopShortcuts.removeValue(forKey: id) }
            }
            // Also clean any MacSuite-xattr-tagged shortcut left from a prior session.
            for acc in accountsSnap {
                var names = [acc.mountFolderName]
                names.append(contentsOf: CloudDriveMountSupport.fallbackFolderNames(for: acc.mountFolderName))
                if acc.provider == .smb && !acc.smbShare.isEmpty {
                    names.append(acc.smbShare)
                }
                for name in names {
                    removeOwnedDesktopSymlink(named: name, inDirFD: dirFD)
                }
            }
            return
        }

        // Remove tracked shortcuts for accounts that disconnected or changed mount folder name.
        for (id, oldName) in trackedMap {
            let desiredName = liveMounted[id].flatMap {
                CloudDriveMountSupport.desktopShortcutURL(forMountPoint: $0, desktopDirectory: desktopDirectory)?.lastPathComponent
            }
            if desiredName != oldName {
                removeOwnedDesktopSymlink(named: oldName, inDirFD: dirFD)
                lock.withLock {
                    if lockedDesktopShortcuts[id] == oldName {
                        lockedDesktopShortcuts.removeValue(forKey: id)
                    }
                }
            }
        }

        // Ensure owned symlinks exist for all currently mounted accounts.
        for (id, mp) in liveMounted {
            guard let linkName = CloudDriveMountSupport.desktopShortcutURL(
                forMountPoint: mp,
                desktopDirectory: desktopDirectory
            )?.lastPathComponent else { continue }
            if ensureOwnedDesktopSymlink(named: linkName, targetPath: mp.path, inDirFD: dirFD) {
                lock.withLock { lockedDesktopShortcuts[id] = linkName }
            }
        }
    }

    private func isOwnedDesktopSymlink(fd: Int32, named name: String, inDirFD dirFD: Int32, outTarget: inout String?) -> Bool {
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK else {
            return false
        }
        var xattrBuf = [CChar](repeating: 0, count: 16)
        let xlen = fgetxattr(fd, Self.desktopShortcutXattrName, &xattrBuf, xattrBuf.count, 0, 0)
        guard xlen == Self.desktopShortcutXattrValue.utf8.count else {
            return false
        }
        let xval = String(bytes: xattrBuf.prefix(Int(xlen)).map { UInt8(bitPattern: $0) }, encoding: .utf8)
        guard xval == Self.desktopShortcutXattrValue else {
            return false
        }
        var linkBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = readlinkat(dirFD, name, &linkBuf, linkBuf.count - 1)
        guard n > 0 else { return false }
        linkBuf[n] = 0
        let target = String(cString: linkBuf)
        guard CloudDriveMountSupport.isSafeDesktopShortcutTarget(target, mountsRoot: mountsRootDirectory.path) else {
            return false
        }
        outTarget = target
        return true
    }

    private func stampDesktopShortcutXattr(named name: String, inDirFD dirFD: Int32) -> Bool {
        let linkFD = openat(dirFD, name, O_SYMLINK | O_NOFOLLOW | O_CLOEXEC)
        guard linkFD >= 0 else { return false }
        defer { close(linkFD) }
        var st = stat()
        guard fstat(linkFD, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK else { return false }
        let valBytes = Array(Self.desktopShortcutXattrValue.utf8)
        return valBytes.withUnsafeBytes { raw in
            fsetxattr(linkFD, Self.desktopShortcutXattrName, raw.baseAddress, raw.count, 0, 0) == 0
        }
    }

    private func ensureOwnedDesktopSymlink(named name: String, targetPath: String, inDirFD dirFD: Int32) -> Bool {
        let existingFD = openat(dirFD, name, O_SYMLINK | O_NOFOLLOW | O_CLOEXEC)
        if existingFD >= 0 {
            defer { close(existingFD) }
            var existingSt = stat()
            guard fstat(existingFD, &existingSt) == 0 else { return false }
            var existingTarget: String?
            guard isOwnedDesktopSymlink(fd: existingFD, named: name, inDirFD: dirFD, outTarget: &existingTarget) else {
                // Existing entry is a user file, folder, or user-created symlink: never overwrite it.
                return false
            }
            if let existingTarget,
               CloudDriveMountSupport.canonicalNormalizedPath(existingTarget) == CloudDriveMountSupport.canonicalNormalizedPath(targetPath) {
                return true
            }
            // Atomically replace owned symlink via a pre-tagged temp symlink + inode re-check + renameat.
            let tmpName = ".macsuite-shortcut.\(UUID().uuidString)"
            guard symlinkat(targetPath, dirFD, tmpName) == 0 else { return false }
            guard stampDesktopShortcutXattr(named: tmpName, inDirFD: dirFD) else {
                _ = unlinkat(dirFD, tmpName, 0)
                return false
            }
            var curSt = stat()
            guard fstatat(dirFD, name, &curSt, AT_SYMLINK_NOFOLLOW) == 0,
                  curSt.st_dev == existingSt.st_dev,
                  curSt.st_ino == existingSt.st_ino else {
                _ = unlinkat(dirFD, tmpName, 0)
                return false
            }
            if renameat(dirFD, tmpName, dirFD, name) != 0 {
                _ = unlinkat(dirFD, tmpName, 0)
                return false
            }
            return true
        }
        guard errno == ENOENT else { return false }
        // Create temp symlink -> stamp ownership xattr FIRST -> publish atomically with RENAME_EXCL
        // so it NEVER overwrites any user file created concurrently and NEVER exposes an untagged symlink.
        let tmpName = ".macsuite-shortcut.\(UUID().uuidString)"
        guard symlinkat(targetPath, dirFD, tmpName) == 0 else { return false }
        guard stampDesktopShortcutXattr(named: tmpName, inDirFD: dirFD) else {
            _ = unlinkat(dirFD, tmpName, 0)
            return false
        }
        if renameatx_np(dirFD, tmpName, dirFD, name, UInt32(RENAME_EXCL)) != 0 {
            _ = unlinkat(dirFD, tmpName, 0)
            return false
        }
        return true
    }

    private func removeOwnedDesktopSymlink(named name: String, inDirFD dirFD: Int32) {
        let linkFD = openat(dirFD, name, O_SYMLINK | O_NOFOLLOW | O_CLOEXEC)
        guard linkFD >= 0 else { return }
        defer { close(linkFD) }
        var fdSt = stat()
        guard fstat(linkFD, &fdSt) == 0 else { return }
        var target: String?
        guard isOwnedDesktopSymlink(fd: linkFD, named: name, inDirFD: dirFD, outTarget: &target) else {
            return
        }
        // Re-verify the directory entry still refers to the exact same inode before unlinking.
        var curSt = stat()
        guard fstatat(dirFD, name, &curSt, AT_SYMLINK_NOFOLLOW) == 0,
              curSt.st_dev == fdSt.st_dev,
              curSt.st_ino == fdSt.st_ino else {
            return
        }
        _ = unlinkat(dirFD, name, 0)
    }

    private func effectiveMountPoint(for account: CloudDriveAccount) -> URL? {
        if let active = lock.withLock({ lockedActiveMountPoints[account.id] }) {
            return active
        }
        guard account.provider.usesRclone else { return nil }
        return CloudDriveMountSupport.mountPointURL(
            forFolderName: account.mountFolderName,
            baseDirectory: mountsRootDirectory
        )
    }

    private func setActiveMountPoint(_ url: URL?, for id: UUID) {
        lock.withLock {
            if let url {
                lockedActiveMountPoints[id] = url
            } else {
                lockedActiveMountPoints.removeValue(forKey: id)
            }
        }
        DispatchQueue.main.async {
            if let url {
                self.activeMountPoints[id] = url
            } else {
                self.activeMountPoints.removeValue(forKey: id)
            }
        }
    }

    // MARK: - 1-Click Verified rclone Auto-Installer (HTTPS + Trusted Redirect + SHA-256 + Entry Check)

    func installRcloneAutomatically() {
        let isKo = L10n.shared.language == .ko
        guard !isInstallingRclone else { return }
        isInstallingRclone = true
        errorMessage = nil
        statusMessage = isKo
            ? "공식 rclone(Apple Silicon) 최신 버전을 확인하고 안전하게 내려받는 중…"
            : "Checking and downloading official rclone (Apple Silicon)…"

        authQueue.async { [weak self] in
            guard let self else { return }
            do {
                let installedPath = try self.downloadAndInstallRcloneSync()
                DispatchQueue.main.async {
                    self.isInstallingRclone = false
                    self.rclonePath = installedPath
                    self.errorMessage = nil
                    self.statusMessage = isKo
                        ? "rclone 설치 및 HTTPS/SHA-256 무결성 검증이 완료되었습니다."
                        : "rclone installed and verified via HTTPS & SHA-256."
                }
                self.probeRcloneVersionAsync(path: installedPath)
            } catch {
                DispatchQueue.main.async {
                    self.isInstallingRclone = false
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "rclone 자동 설치에 실패했습니다: \(error.localizedDescription)"
                        : "Automatic rclone install failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func downloadAndInstallRcloneSync() throws -> String {
        let isKo = L10n.shared.language == .ko
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        let delegate = TrustedRcloneDownloadDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        func fetchData(_ urlString: String) throws -> Data {
            guard let url = URL(string: urlString), CloudDriveMountSupport.isTrustedRcloneDownloadURL(url) else {
                throw NSError(domain: "CloudDrive", code: 1, userInfo: [NSLocalizedDescriptionKey: "Untrusted download URL"])
            }
            var resultData: Data?
            var resultError: Error?
            var statusCode = 0
            let sem = DispatchSemaphore(value: 0)
            let task = session.dataTask(with: url) { data, resp, err in
                if let http = resp as? HTTPURLResponse {
                    statusCode = http.statusCode
                    if let finalURL = http.url, !CloudDriveMountSupport.isTrustedRcloneDownloadURL(finalURL) {
                        resultError = NSError(domain: "CloudDrive", code: 2, userInfo: [NSLocalizedDescriptionKey: "Untrusted redirect blocked"])
                        sem.signal()
                        return
                    }
                }
                resultData = data
                resultError = err
                sem.signal()
            }
            task.resume()
            guard sem.wait(timeout: .now() + 90) == .success else {
                task.cancel()
                throw NSError(domain: "CloudDrive", code: 3, userInfo: [NSLocalizedDescriptionKey: isKo ? "다운로드 시간 초과" : "Download timed out"])
            }
            if let resultError { throw resultError }
            guard (200...299).contains(statusCode), let data = resultData else {
                throw NSError(domain: "CloudDrive", code: 4, userInfo: [NSLocalizedDescriptionKey: "HTTP \(statusCode)"])
            }
            return data
        }

        let verData = try fetchData("https://downloads.rclone.org/version.txt")
        guard let verText = String(data: verData, encoding: .utf8),
              let version = CloudDriveMountSupport.parseRcloneVersionText(verText) else {
            throw NSError(domain: "CloudDrive", code: 5, userInfo: [NSLocalizedDescriptionKey: isKo ? "rclone 버전 정보 해석 실패" : "Failed to parse rclone version"])
        }

        let archSuffix: String
        #if arch(arm64)
        archSuffix = "osx-arm64"
        #else
        archSuffix = "osx-amd64"
        #endif
        let rootFolder = "rclone-\(version)-\(archSuffix)"
        let zipFilename = "\(rootFolder).zip"

        let sumsData = try fetchData("https://downloads.rclone.org/\(version)/SHA256SUMS")
        guard let sumsText = String(data: sumsData, encoding: .utf8),
              let expectedHash = CloudDriveMountSupport.parseRcloneSHA256Sums(sumsText, filename: zipFilename) else {
            throw NSError(domain: "CloudDrive", code: 6, userInfo: [NSLocalizedDescriptionKey: isKo ? "SHA256SUMS 체크섬을 찾을 수 없습니다" : "Checksum not found in SHA256SUMS"])
        }

        let zipData = try fetchData("https://downloads.rclone.org/\(version)/\(zipFilename)")
        let digest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedHash else {
            throw NSError(domain: "CloudDrive", code: 7, userInfo: [NSLocalizedDescriptionKey: isKo ? "SHA-256 무결성 검증 실패" : "SHA-256 checksum mismatch"])
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("macsuite-rclone-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tempDir) }

        let zipURL = tempDir.appendingPathComponent(zipFilename)
        try zipData.write(to: zipURL, options: .atomic)

        // Inspect archive members before extraction so traversal / unexpected entries are rejected upfront.
        let listRes = TailscaleDiscovery.runCLISync(
            executable: "/usr/bin/zipinfo",
            arguments: ["-1", zipURL.path],
            timeout: 15.0,
            captureOutput: true
        )
        let listText = listRes.flatMap { String(data: $0.output, encoding: .utf8) } ?? ""
        let entries = listText.split(whereSeparator: \.isNewline).map(String.init)
        guard let listRes, listRes.exitCode == 0, !listRes.timedOut, !listRes.truncated,
              CloudDriveMountSupport.areRcloneArchiveEntriesSafe(entries, expectedRootFolder: rootFolder) else {
            throw NSError(domain: "CloudDrive", code: 8, userInfo: [NSLocalizedDescriptionKey: isKo ? "압축 파일 구조 검증 실패" : "Archive structure validation failed"])
        }

        let extractDir = tempDir.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let unzipRes = TailscaleDiscovery.runCLISync(
            executable: "/usr/bin/ditto",
            arguments: ["-x", "-k", zipURL.path, extractDir.path],
            timeout: 30.0,
            captureOutput: false
        )
        guard unzipRes?.exitCode == 0 else {
            throw NSError(domain: "CloudDrive", code: 9, userInfo: [NSLocalizedDescriptionKey: isKo ? "압축 해제 실패" : "Failed to extract rclone archive"])
        }

        // Verify every path component under extractDir is a real directory/regular file (zero symlinks).
        let extractedFolder = extractDir.appendingPathComponent(rootFolder, isDirectory: true)
        var folderSt = stat()
        guard lstat(extractedFolder.path, &folderSt) == 0, (folderSt.st_mode & S_IFMT) == S_IFDIR else {
            throw NSError(domain: "CloudDrive", code: 10, userInfo: [NSLocalizedDescriptionKey: isKo ? "추출 폴더 검증 실패" : "Extracted folder validation failed"])
        }
        let extractedBin = extractedFolder.appendingPathComponent("rclone")
        var binSt = stat()
        guard lstat(extractedBin.path, &binSt) == 0, (binSt.st_mode & S_IFMT) == S_IFREG else {
            throw NSError(domain: "CloudDrive", code: 11, userInfo: [NSLocalizedDescriptionKey: isKo ? "추출된 rclone 바이너리가 유효하지 않습니다" : "Extracted rclone binary invalid"])
        }

        // Verify Mach-O magic before setting executable bit or running.
        if let fh = try? FileHandle(forReadingFrom: extractedBin) {
            let magic = (try? fh.read(upToCount: 4)) ?? Data()
            try? fh.close()
            let validMagics: Set<Data> = [
                Data([0xCF, 0xFA, 0xED, 0xFE]), // MH_MAGIC_64
                Data([0xFE, 0xED, 0xFA, 0xCF]),
                Data([0xCA, 0xFE, 0xBA, 0xBE]), // FAT_MAGIC
                Data([0xBE, 0xBA, 0xFE, 0xCA]),
            ]
            guard validMagics.contains(magic) else {
                throw NSError(domain: "CloudDrive", code: 12, userInfo: [NSLocalizedDescriptionKey: isKo ? "유효한 macOS 실행 파일이 아닙니다" : "Not a valid macOS Mach-O executable"])
            }
        } else {
            throw NSError(domain: "CloudDrive", code: 12, userInfo: [NSLocalizedDescriptionKey: "Cannot read extracted binary"])
        }

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: extractedBin.path)
        _ = removexattr(extractedBin.path, "com.apple.quarantine", XATTR_NOFOLLOW)

        let verifyProc = Process()
        verifyProc.executableURL = extractedBin
        verifyProc.arguments = ["version"]
        verifyProc.standardInput = FileHandle.nullDevice
        verifyProc.standardOutput = FileHandle.nullDevice
        verifyProc.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        verifyProc.terminationHandler = { _ in sem.signal() }
        try verifyProc.run()
        guard sem.wait(timeout: .now() + 8.0) == .success, verifyProc.terminationStatus == 0 else {
            Self.terminateProcessCleanly(verifyProc, graceSeconds: 1.0)
            throw NSError(domain: "CloudDrive", code: 13, userInfo: [NSLocalizedDescriptionKey: isKo ? "rclone 바이너리 실행 검증 실패" : "rclone binary verification failed"])
        }

        try fm.createDirectory(at: managedBinDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let targetBin = managedBinDirectory.appendingPathComponent("rclone")
        let stagingBin = managedBinDirectory.appendingPathComponent("rclone.tmp.\(UUID().uuidString)")
        try fm.copyItem(at: extractedBin, to: stagingBin)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagingBin.path)
        _ = removexattr(stagingBin.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        if rename(stagingBin.path, targetBin.path) != 0 {
            let errNo = errno
            try? fm.removeItem(at: stagingBin)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errNo))
        }
        return targetBin.path
    }

    // MARK: - Add & Re-Authenticate Google Drive Account (Dedicated authQueue)

    func addGoogleDriveAccount(
        displayName: String,
        readOnly: Bool,
        cacheMode: CloudDriveCacheMode,
        autoMount: Bool,
        sharedWithMe: Bool,
        teamDriveID: String,
        customClientID: String? = nil,
        customClientSecret: String? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        refreshEnvironment()
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            errorMessage = isKo
                ? "rclone이 설치되어 있지 않습니다. 아래 ‘rclone 자동 설치’ 버튼을 눌러 설치해 주세요."
                : "rclone is not installed. Click ‘Install Automatically’ below."
            return
        }
        guard !isAuthorizing else {
            errorMessage = isKo
                ? "이미 다른 Google 계정 로그인이 진행 중입니다."
                : "Another Google sign-in is already in progress."
            return
        }

        let cleanDisplay = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDisplay = cleanDisplay.isEmpty ? "Google Drive" : cleanDisplay
        let existingNames = Set(accounts.map(\.mountFolderName))
        let folderName = CloudDriveMountSupport.uniqueMountFolderName(finalDisplay, existingNames: existingNames)
        let accountID = UUID()
        let remoteName = CloudDriveMountSupport.makeRemoteName(id: accountID, provider: .googleDrive)
        let cleanTeamID = CloudDriveMountSupport.sanitizeTeamDriveID(teamDriveID)

        // Reuse saved personal Google OAuth Client ID & Keychain Secret when explicit fields are blank
        // OR when the explicit Client ID matches the saved default (typical when Settings pre-fills the ID).
        let effectiveClientID: String?
        let effectiveClientSecret: String?
        switch CloudDriveMountSupport.resolveGoogleOAuthCredentials(
            explicitID: customClientID,
            explicitSecret: customClientSecret,
            savedID: savedGoogleClientID,
            savedSecret: loadGlobalGoogleClientSecret()
        ) {
        case .resolved(let cid, let csec):
            effectiveClientID = cid
            effectiveClientSecret = csec
        case .missingMatchingSecret:
            errorMessage = isKo
                ? "입력한 Google OAuth Client ID에 해당하는 Client Secret을 함께 입력해 주세요."
                : "Enter the matching Client Secret for the specified Google OAuth Client ID."
            return
        case .missingClientID:
            errorMessage = isKo
                ? "Google OAuth Client Secret과 함께 Client ID도 입력해 주세요."
                : "Enter the Google OAuth Client ID along with the Client Secret."
            return
        }

        isAuthorizing = true
        reauthorizingAccountID = nil
        errorMessage = nil
        statusMessage = isKo
            ? "브라우저가 열리면 Google 계정 로그인과 권한 허용을 완료해 주세요…"
            : "Complete Google sign-in and consent in your browser…"

        authQueue.async { [weak self] in
            guard let self else { return }
            self.ensureConfigDirectoryExists()
            guard let configPass = self.loadOrCreateConfigPassphrase() else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "Keychain 암호화 키를 생성할 수 없어 OAuth 저장을 중단했습니다."
                        : "Could not create Keychain encryption passphrase; aborted OAuth setup."
                }
                return
            }

            guard let args = CloudDriveMountSupport.configCreateArguments(
                configPath: self.rcloneConfigURL.path,
                remoteName: remoteName,
                teamDriveID: cleanTeamID,
                customClientID: effectiveClientID
            ) else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.errorMessage = isKo ? "유효하지 않은 계정 이름입니다." : "Invalid account parameters."
                }
                return
            }

            let trimmedSecret = effectiveClientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let secret = trimmedSecret, !secret.isEmpty {
                guard self.saveCustomClientSecret(secret, forRemote: remoteName) else {
                    DispatchQueue.main.async {
                        self.isAuthorizing = false
                        self.statusMessage = nil
                        self.errorMessage = isKo
                            ? "개인 OAuth Client Secret을 Keychain에 저장하지 못해 계정 추가를 중단했습니다."
                            : "Could not save custom OAuth Client Secret to Keychain; aborted setup."
                    }
                    return
                }
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: rcloneBin)
            proc.arguments = args
            proc.standardInput = FileHandle.nullDevice
            var env = self.rcloneEnvironment(passphrase: configPass, remoteName: remoteName)
            if let secret = trimmedSecret, !secret.isEmpty {
                env["RCLONE_CONFIG_\(remoteName.uppercased())_CLIENT_SECRET"] = secret
            }
            proc.environment = env
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = outPipe

            let sem = DispatchSemaphore(value: 0)
            proc.terminationHandler = { _ in sem.signal() }

            self.lock.withLock {
                self.authCancelled = false
                self.activeAuthProcess = proc
            }

            do {
                try proc.run()
            } catch {
                self.lock.withLock { self.activeAuthProcess = nil }
                self.deleteCustomClientSecret(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.errorMessage = error.localizedDescription
                }
                return
            }

            let waitResult = sem.wait(timeout: .now() + 180)
            let wasCancelled = self.lock.withLock { () -> Bool in
                self.activeAuthProcess = nil
                return self.authCancelled
            }

            if waitResult != .success {
                Self.terminateProcessCleanly(proc, graceSeconds: 1.5)
                self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: configPass)
                self.deleteCustomClientSecret(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "Google 로그인 시간이 초과되었습니다(3분). 다시 시도해 주세요."
                        : "Google sign-in timed out after 3 minutes."
                }
                return
            }

            let rawOutput = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try? outPipe.fileHandleForReading.close()

            if wasCancelled {
                self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: configPass)
                self.deleteCustomClientSecret(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = isKo ? "Google 계정 추가를 취소했습니다." : "Google account sign-in cancelled."
                }
                return
            }

            guard proc.terminationStatus == 0 else {
                self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: configPass)
                self.deleteCustomClientSecret(forRemote: remoteName)
                let classified = CloudDriveMountSupport.classifyRcloneError(rawOutput, exitCode: proc.terminationStatus, korean: isKo)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "Google 로그인에 실패했습니다: \(classified.message)"
                        : "Google sign-in failed: \(classified.message)"
                }
                return
            }

            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.rcloneConfigURL.path)
            guard self.ensureConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: configPass) else {
                let deletedWithPass = self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: configPass)
                let deletedPlain = deletedWithPass ? true : self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: nil)
                var cleanedUp = deletedWithPass || deletedPlain
                if !cleanedUp && self.lock.withLock({ self.lockedAccounts.isEmpty }) {
                    cleanedUp = (try? FileManager.default.removeItem(at: self.rcloneConfigURL)) != nil
                }
                self.deleteCustomClientSecret(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = cleanedUp
                        ? (isKo ? "rclone 설정 파일 Keychain 암호화에 실패해 계정 추가를 중단하고 임시 인증 정보를 정리했습니다." : "Failed to encrypt rclone config with Keychain passphrase; aborted and cleaned up credentials.")
                        : (isKo ? "rclone 설정 파일 Keychain 암호화 및 임시 원격 정리에 실패했습니다. 설정 폴더(\(self.rcloneConfigURL.path))를 확인해 주세요." : "Failed to encrypt rclone config and could not confirm cleanup; inspect \(self.rcloneConfigURL.path).")
                }
                return
            }

            let newAccount = CloudDriveAccount(
                id: accountID,
                remoteName: remoteName,
                displayName: finalDisplay,
                mountFolderName: folderName,
                readOnly: readOnly,
                cacheMode: cacheMode,
                autoMount: autoMount,
                sharedWithMe: sharedWithMe,
                teamDriveID: cleanTeamID,
                createdAt: Date()
            )

            DispatchQueue.main.async {
                self.accounts.append(newAccount)
                self.persistAccounts()
                self.lastAddedAccountID = accountID
                self.isAuthorizing = false
                self.statusMessage = isKo
                    ? "‘\(finalDisplay)’ 계정이 추가되었습니다. 드라이브를 마운트합니다…"
                    : "Added ‘\(finalDisplay)’. Mounting drive…"
            }

            let currentGen = self.lock.withLock { self.isStarted ? self.lifecycleGeneration : nil }
            self.serialQueue(for: newAccount.id).async { [weak self] in
                self?.mountSync(account: newAccount, isAutoReconnect: false, expectedGeneration: currentGen, openFinderOnSuccess: true)
            }
        }
    }

    // MARK: - Add Native macOS SMB (Tailscale / NAS) & Multi-Protocol rclone Accounts (SFTP / WebDAV / S3)

    /// Opens Finder's native SMB share browser (`smb://[user@]host`) so users can inspect available share names
    /// without adding an unmanaged account to the hub.
    func openSMBShareBrowserInFinder(host: String, username: String = "") {
        let isKo = L10n.shared.language == .ko
        guard let smbURL = CloudDriveMountSupport.buildSMBURL(host: host, share: "", username: username) else {
            errorMessage = isKo
                ? "유효한 SMB 호스트(예: nas.local 또는 192.168.1.10)를 입력해 주세요."
                : "Enter a valid SMB host (e.g. nas.local or 192.168.1.10)."
            return
        }
        errorMessage = nil
        statusMessage = isKo
            ? "Finder에서 ‘\(smbURL.host ?? host)’ SMB 공유 목록을 열었습니다. 공유 폴더명을 확인해 아래에 입력해 주세요."
            : "Opened Finder SMB browser for ‘\(smbURL.host ?? host)’. Enter the share folder name below to manage it in MacSuite."
        NSWorkspace.shared.open(smbURL)
    }

    /// Adds a native macOS SMB share (zero rclone, mounts into `/Volumes/<share>` via Apple `NetFS` & macOS Keychain).
    func addSMBShare(
        displayName: String,
        host: String,
        share: String,
        username: String,
        autoMount: Bool
    ) {
        let isKo = L10n.shared.language == .ko
        let cleanShare = share.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanShare.isEmpty else {
            errorMessage = isKo
                ? "SMB 공유 폴더 이름을 입력해 주세요. (예: Public, Data)"
                : "Enter an SMB share name (e.g. Public, Data)."
            return
        }
        guard let cleanHost = CloudDriveMountSupport.sanitizeHost(host),
              CloudDriveMountSupport.buildSMBURL(host: cleanHost, share: cleanShare, username: username) != nil else {
            errorMessage = isKo
                ? "유효한 SMB 호스트(예: nas.local 또는 192.168.1.10)와 공유 이름을 입력해 주세요."
                : "Enter a valid SMB host (e.g. nas.local or 192.168.1.10) and share name."
            return
        }
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDisplay = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = "\(cleanHost) · \(cleanShare)"
        let finalDisplay = cleanDisplay.isEmpty ? fallbackName : cleanDisplay
        let existingNames = Set(accounts.map(\.mountFolderName))
        let folderName = CloudDriveMountSupport.uniqueMountFolderName(finalDisplay, existingNames: existingNames)
        let accountID = UUID()
        let remoteName = CloudDriveMountSupport.makeRemoteName(id: accountID, provider: .smb)
        let summary = "smb://\(cleanHost)/\(cleanShare)"

        let newAccount = CloudDriveAccount(
            id: accountID,
            remoteName: remoteName,
            displayName: finalDisplay,
            mountFolderName: folderName,
            readOnly: false,
            cacheMode: .full,
            autoMount: autoMount,
            sharedWithMe: false,
            teamDriveID: "",
            createdAt: Date(),
            provider: .smb,
            remoteSubpath: "",
            smbHost: cleanHost,
            smbShare: cleanShare,
            smbUsername: cleanUser,
            endpointSummary: summary
        )

        accounts.append(newAccount)
        persistAccounts()
        lastAddedAccountID = accountID
        errorMessage = nil
        statusMessage = isKo
            ? "‘\(finalDisplay)’ SMB 드라이브를 추가했습니다. 연결을 시도합니다…"
            : "Added SMB share ‘\(finalDisplay)’. Connecting…"

        let currentGen = lock.withLock { isStarted ? lifecycleGeneration : nil }
        serialQueue(for: newAccount.id).async { [weak self] in
            self?.mountSync(account: newAccount, isAutoReconnect: false, expectedGeneration: currentGen, openFinderOnSuccess: true)
        }
    }

    /// Adds an SFTP server (Mac Pro / VM / Linux / NAS) using SSH key file (recommended) or Keychain-stored password.
    func addSFTPAccount(
        displayName: String,
        host: String,
        port: String,
        username: String,
        keyFilePath: String,
        password: String,
        remotePath: String,
        readOnly: Bool,
        cacheMode: CloudDriveCacheMode,
        autoMount: Bool
    ) {
        let isKo = L10n.shared.language == .ko
        refreshEnvironment()
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            errorMessage = isKo ? "rclone이 설치되어 있지 않습니다. 아래 ‘rclone 자동 설치’ 버튼을 눌러 주세요." : "rclone is not installed. Click ‘Install Automatically’ below."
            return
        }
        guard !isAuthorizing else {
            errorMessage = isKo ? "다른 드라이브 설정 작업이 진행 중입니다." : "Another drive setup is already in progress."
            return
        }
        guard let cleanHost = CloudDriveMountSupport.sanitizeHost(host),
              let cleanPort = CloudDriveMountSupport.sanitizePort(port, defaultPort: 22) else {
            errorMessage = isKo ? "유효한 SFTP 호스트와 포트(1~65535)를 입력해 주세요." : "Enter a valid SFTP host and port (1–65535)."
            return
        }
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty else {
            errorMessage = isKo ? "SFTP 사용자명을 입력해 주세요." : "Enter an SFTP username."
            return
        }
        let cleanKey = keyFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPass = password
        guard !cleanKey.isEmpty || !cleanPass.isEmpty else {
            errorMessage = isKo ? "SSH 키 파일 경로(예: ~/.ssh/id_ed25519) 또는 암호 중 하나를 입력해 주세요." : "Provide either an SSH key file path or a password."
            return
        }

        let cleanDisplay = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDisplay = cleanDisplay.isEmpty ? "\(cleanUser)@\(cleanHost)" : cleanDisplay
        let existingNames = Set(accounts.map(\.mountFolderName))
        let folderName = CloudDriveMountSupport.uniqueMountFolderName(finalDisplay, existingNames: existingNames)
        let accountID = UUID()
        let remoteName = CloudDriveMountSupport.makeRemoteName(id: accountID, provider: .sftp)
        guard let cleanRemotePath = CloudDriveMountSupport.validateOptionalRemoteSubpath(remotePath, preserveLeadingSlash: true) else {
            errorMessage = isKo
                ? "유효하지 않은 SFTP 시작 경로입니다. ‘..’, 제어 문자, ‘:’, ‘\\’는 사용할 수 없습니다."
                : "Invalid SFTP remote path. Traversal (‘..’), control characters, ‘:’, and ‘\\’ are not allowed."
            return
        }
        let summary = "\(cleanUser)@\(cleanHost):\(cleanPort)" + (cleanRemotePath.isEmpty ? "" : cleanRemotePath)

        guard let args = CloudDriveMountSupport.configCreateSFTPArguments(
            configPath: rcloneConfigURL.path,
            remoteName: remoteName,
            host: cleanHost,
            port: cleanPort,
            username: cleanUser,
            keyFilePath: cleanKey
        ) else {
            errorMessage = isKo ? "유효하지 않은 SFTP 설정입니다." : "Invalid SFTP parameters."
            return
        }

        isAuthorizing = true
        reauthorizingAccountID = nil
        errorMessage = nil
        statusMessage = isKo ? "SFTP 드라이브를 구성하는 중…" : "Configuring SFTP drive…"

        authQueue.async { [weak self] in
            guard let self else { return }
            self.ensureConfigDirectoryExists()
            guard let configPass = self.loadOrCreateConfigPassphrase() else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo ? "Keychain 암호화 키 생성에 실패했습니다." : "Failed to create Keychain encryption passphrase."
                }
                return
            }

            if !cleanPass.isEmpty {
                guard let obscured = self.obscurePasswordSync(rcloneBin: rcloneBin, plaintext: cleanPass),
                      self.saveRemoteSecret(obscured, key: "pass", forRemote: remoteName) else {
                    DispatchQueue.main.async {
                        self.isAuthorizing = false
                        self.statusMessage = nil
                        self.errorMessage = isKo ? "SFTP 암호를 Keychain에 안전하게 저장하지 못했습니다." : "Could not securely store SFTP password in Keychain."
                    }
                    return
                }
            }

            let createErr = self.runNonInteractiveConfigCreateSync(rcloneBin: rcloneBin, args: args, passphrase: configPass, remoteName: remoteName, korean: isKo)
            if let createErr {
                self.deleteAllRemoteSecrets(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = createErr
                }
                return
            }

            let newAccount = CloudDriveAccount(
                id: accountID,
                remoteName: remoteName,
                displayName: finalDisplay,
                mountFolderName: folderName,
                readOnly: readOnly,
                cacheMode: cacheMode,
                autoMount: autoMount,
                sharedWithMe: false,
                teamDriveID: "",
                createdAt: Date(),
                provider: .sftp,
                remoteSubpath: cleanRemotePath,
                endpointSummary: summary
            )

            DispatchQueue.main.async {
                self.accounts.append(newAccount)
                self.persistAccounts()
                self.lastAddedAccountID = accountID
                self.isAuthorizing = false
                self.statusMessage = isKo ? "‘\(finalDisplay)’ SFTP 드라이브를 연결합니다…" : "Mounting SFTP drive ‘\(finalDisplay)’…"
            }

            let currentGen = self.lock.withLock { self.isStarted ? self.lifecycleGeneration : nil }
            self.serialQueue(for: newAccount.id).async { [weak self] in
                self?.mountSync(account: newAccount, isAutoReconnect: false, expectedGeneration: currentGen, openFinderOnSuccess: true)
            }
        }
    }

    /// Adds a WebDAV drive (Synology NAS / Nextcloud / Koofr / pCloud / etc.) with Keychain-stored obscured password.
    func addWebDAVAccount(
        displayName: String,
        url: String,
        vendor: CloudDriveWebDAVVendor,
        username: String,
        password: String,
        readOnly: Bool,
        cacheMode: CloudDriveCacheMode,
        autoMount: Bool
    ) {
        let isKo = L10n.shared.language == .ko
        refreshEnvironment()
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            errorMessage = isKo ? "rclone이 설치되어 있지 않습니다. 아래 ‘rclone 자동 설치’ 버튼을 눌러 주세요." : "rclone is not installed. Click ‘Install Automatically’ below."
            return
        }
        guard !isAuthorizing else {
            errorMessage = isKo ? "다른 드라이브 설정 작업이 진행 중입니다." : "Another drive setup is already in progress."
            return
        }
        guard let validURL = CloudDriveMountSupport.validateWebDAVURL(url) else {
            errorMessage = isKo
                ? "유효한 WebDAV 주소를 입력해 주세요. (외부 서버는 https:// 필수, Tailscale/로컬 NAS만 http:// 허용)"
                : "Enter a valid WebDAV URL (https:// required for public hosts; http:// allowed only on Tailscale/LAN)."
            return
        }
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDisplay = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDisplay = cleanDisplay.isEmpty ? (validURL.host ?? "WebDAV") : cleanDisplay
        let existingNames = Set(accounts.map(\.mountFolderName))
        let folderName = CloudDriveMountSupport.uniqueMountFolderName(finalDisplay, existingNames: existingNames)
        let accountID = UUID()
        let remoteName = CloudDriveMountSupport.makeRemoteName(id: accountID, provider: .webdav)

        guard let args = CloudDriveMountSupport.configCreateWebDAVArguments(
            configPath: rcloneConfigURL.path,
            remoteName: remoteName,
            url: validURL.absoluteString,
            vendor: vendor,
            username: cleanUser
        ) else {
            errorMessage = isKo ? "유효하지 않은 WebDAV 설정입니다." : "Invalid WebDAV parameters."
            return
        }

        isAuthorizing = true
        reauthorizingAccountID = nil
        errorMessage = nil
        statusMessage = isKo ? "WebDAV 드라이브를 구성하는 중…" : "Configuring WebDAV drive…"

        authQueue.async { [weak self] in
            guard let self else { return }
            self.ensureConfigDirectoryExists()
            guard let configPass = self.loadOrCreateConfigPassphrase() else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo ? "Keychain 암호화 키 생성에 실패했습니다." : "Failed to create Keychain encryption passphrase."
                }
                return
            }

            if !password.isEmpty {
                guard let obscured = self.obscurePasswordSync(rcloneBin: rcloneBin, plaintext: password),
                      self.saveRemoteSecret(obscured, key: "pass", forRemote: remoteName) else {
                    DispatchQueue.main.async {
                        self.isAuthorizing = false
                        self.statusMessage = nil
                        self.errorMessage = isKo ? "WebDAV 암호를 Keychain에 안전하게 저장하지 못했습니다." : "Could not securely store WebDAV password in Keychain."
                    }
                    return
                }
            }

            let createErr = self.runNonInteractiveConfigCreateSync(rcloneBin: rcloneBin, args: args, passphrase: configPass, remoteName: remoteName, korean: isKo)
            if let createErr {
                self.deleteAllRemoteSecrets(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = createErr
                }
                return
            }

            let newAccount = CloudDriveAccount(
                id: accountID,
                remoteName: remoteName,
                displayName: finalDisplay,
                mountFolderName: folderName,
                readOnly: readOnly,
                cacheMode: cacheMode,
                autoMount: autoMount,
                sharedWithMe: false,
                teamDriveID: "",
                createdAt: Date(),
                provider: .webdav,
                remoteSubpath: "",
                endpointSummary: validURL.host ?? validURL.absoluteString
            )

            DispatchQueue.main.async {
                self.accounts.append(newAccount)
                self.persistAccounts()
                self.lastAddedAccountID = accountID
                self.isAuthorizing = false
                self.statusMessage = isKo ? "‘\(finalDisplay)’ WebDAV 드라이브를 연결합니다…" : "Mounting WebDAV drive ‘\(finalDisplay)’…"
            }

            let currentGen = self.lock.withLock { self.isStarted ? self.lifecycleGeneration : nil }
            self.serialQueue(for: newAccount.id).async { [weak self] in
                self?.mountSync(account: newAccount, isAutoReconnect: false, expectedGeneration: currentGen, openFinderOnSuccess: true)
            }
        }
    }

    /// Adds an S3 / Cloudflare R2 / MinIO bucket or root mount with Access Key & Secret stored strictly in Keychain.
    func addS3Account(
        displayName: String,
        s3Provider: CloudDriveS3Provider,
        endpoint: String,
        region: String,
        bucket: String,
        accessKeyID: String,
        secretAccessKey: String,
        readOnly: Bool,
        cacheMode: CloudDriveCacheMode,
        autoMount: Bool
    ) {
        let isKo = L10n.shared.language == .ko
        refreshEnvironment()
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            errorMessage = isKo ? "rclone이 설치되어 있지 않습니다. 아래 ‘rclone 자동 설치’ 버튼을 눌러 주세요." : "rclone is not installed. Click ‘Install Automatically’ below."
            return
        }
        guard !isAuthorizing else {
            errorMessage = isKo ? "다른 드라이브 설정 작업이 진행 중입니다." : "Another drive setup is already in progress."
            return
        }
        let cleanKeyID = accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecret = secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKeyID.isEmpty, !cleanSecret.isEmpty else {
            errorMessage = isKo ? "Access Key ID와 Secret Access Key를 모두 입력해 주세요." : "Enter both Access Key ID and Secret Access Key."
            return
        }
        guard let cleanEndpoint = CloudDriveMountSupport.validateS3EndpointURL(endpoint, provider: s3Provider) else {
            errorMessage = isKo
                ? "유효한 S3 Endpoint 주소를 입력해 주세요. (예: https://<account_id>.r2.cloudflarestorage.com)"
                : "Enter a valid S3 Endpoint URL (e.g. https://<account_id>.r2.cloudflarestorage.com)."
            return
        }
        guard let cleanBucket = CloudDriveMountSupport.validateOptionalRemoteSubpath(bucket, preserveLeadingSlash: false) else {
            errorMessage = isKo
                ? "유효하지 않은 S3/R2 버킷 또는 경로입니다. ‘..’, 제어 문자, ‘:’, ‘\\’는 사용할 수 없습니다."
                : "Invalid S3/R2 bucket or subpath. Traversal (‘..’), control characters, ‘:’, and ‘\\’ are not allowed."
            return
        }
        let cleanDisplay = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = cleanBucket.isEmpty ? s3Provider.label(korean: isKo) : cleanBucket
        let finalDisplay = cleanDisplay.isEmpty ? fallbackName : cleanDisplay
        let existingNames = Set(accounts.map(\.mountFolderName))
        let folderName = CloudDriveMountSupport.uniqueMountFolderName(finalDisplay, existingNames: existingNames)
        let accountID = UUID()
        let remoteName = CloudDriveMountSupport.makeRemoteName(id: accountID, provider: .s3)
        let summary = cleanBucket.isEmpty ? s3Provider.label(korean: isKo) : "\(s3Provider.label(korean: isKo)) · \(cleanBucket)"

        guard let args = CloudDriveMountSupport.configCreateS3Arguments(
            configPath: rcloneConfigURL.path,
            remoteName: remoteName,
            provider: s3Provider,
            endpoint: cleanEndpoint,
            region: region
        ) else {
            errorMessage = isKo ? "유효하지 않은 S3/R2 설정입니다." : "Invalid S3/R2 parameters."
            return
        }

        isAuthorizing = true
        reauthorizingAccountID = nil
        errorMessage = nil
        statusMessage = isKo ? "S3/R2 드라이브를 구성하는 중…" : "Configuring S3/R2 drive…"

        authQueue.async { [weak self] in
            guard let self else { return }
            self.ensureConfigDirectoryExists()
            guard let configPass = self.loadOrCreateConfigPassphrase() else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo ? "Keychain 암호화 키 생성에 실패했습니다." : "Failed to create Keychain encryption passphrase."
                }
                return
            }

            guard self.saveRemoteSecret(cleanKeyID, key: "access_key_id", forRemote: remoteName),
                  self.saveRemoteSecret(cleanSecret, key: "secret_access_key", forRemote: remoteName) else {
                self.deleteAllRemoteSecrets(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo ? "S3 키를 Keychain에 안전하게 저장하지 못했습니다." : "Could not securely store S3 keys in Keychain."
                }
                return
            }

            let createErr = self.runNonInteractiveConfigCreateSync(rcloneBin: rcloneBin, args: args, passphrase: configPass, remoteName: remoteName, korean: isKo)
            if let createErr {
                self.deleteAllRemoteSecrets(forRemote: remoteName)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = createErr
                }
                return
            }

            let newAccount = CloudDriveAccount(
                id: accountID,
                remoteName: remoteName,
                displayName: finalDisplay,
                mountFolderName: folderName,
                readOnly: readOnly,
                cacheMode: cacheMode,
                autoMount: autoMount,
                sharedWithMe: false,
                teamDriveID: "",
                createdAt: Date(),
                provider: .s3,
                remoteSubpath: cleanBucket,
                endpointSummary: summary
            )

            DispatchQueue.main.async {
                self.accounts.append(newAccount)
                self.persistAccounts()
                self.lastAddedAccountID = accountID
                self.isAuthorizing = false
                self.statusMessage = isKo ? "‘\(finalDisplay)’ S3/R2 드라이브를 연결합니다…" : "Mounting S3/R2 drive ‘\(finalDisplay)’…"
            }

            let currentGen = self.lock.withLock { self.isStarted ? self.lifecycleGeneration : nil }
            self.serialQueue(for: newAccount.id).async { [weak self] in
                self?.mountSync(account: newAccount, isAutoReconnect: false, expectedGeneration: currentGen, openFinderOnSuccess: true)
            }
        }
    }

    private func runNonInteractiveConfigCreateSync(
        rcloneBin: String,
        args: [String],
        passphrase: String,
        remoteName: String,
        korean isKo: Bool
    ) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        proc.environment = rcloneEnvironment(passphrase: passphrase, remoteName: remoteName)
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = outPipe
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch {
            return error.localizedDescription
        }
        guard sem.wait(timeout: .now() + 20) == .success else {
            Self.terminateProcessCleanly(proc, graceSeconds: 1.5)
            _ = deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: passphrase)
            return isKo ? "rclone 설정 생성 시간 초과" : "Timed out creating rclone remote config."
        }
        let rawOutput = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        try? outPipe.fileHandleForReading.close()
        guard proc.terminationStatus == 0 else {
            _ = deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: passphrase)
            return CloudDriveMountSupport.classifyRcloneError(rawOutput, exitCode: proc.terminationStatus, korean: isKo).message
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: rcloneConfigURL.path)
        guard ensureConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: passphrase) else {
            _ = deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: passphrase)
            return isKo ? "rclone 설정 파일 Keychain 암호화에 실패했습니다." : "Failed to encrypt rclone config with Keychain passphrase."
        }
        return nil
    }

    /// Re-authenticates an existing account's OAuth token in place via `rclone config reconnect`
    /// without losing display name, mount folder, or preferences.
    func reauthorizeAccount(accountID: UUID) {
        let isKo = L10n.shared.language == .ko
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            errorMessage = isKo ? "rclone이 설치되어 있지 않습니다." : "rclone is not installed."
            return
        }
        guard !isAuthorizing else {
            errorMessage = isKo ? "이미 다른 Google 계정 인증이 진행 중입니다." : "Another Google sign-in is already in progress."
            return
        }

        isAuthorizing = true
        reauthorizingAccountID = accountID
        errorMessage = nil
        statusMessage = isKo
            ? "브라우저에서 ‘\(acc.displayName)’ 계정의 Google 재인증을 완료해 주세요…"
            : "Complete Google re-authentication for ‘\(acc.displayName)’ in your browser…"

        authQueue.async { [weak self] in
            guard let self else { return }
            // Wait for per-account serial unmount to finish before rewriting OAuth token.
            let unmounted = self.serialQueue(for: acc.id).sync { () -> Bool in
                self.lock.withLock {
                    self.cancelPendingReconnectLocked(for: acc.id)
                    _ = self.intentionalUnmountIDs.insert(acc.id)
                }
                return self.unmountSync(account: acc)
            }
            guard unmounted else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "기존 마운트 해제에 실패해 재인증을 중단했습니다."
                        : "Could not unmount existing drive before re-authentication."
                }
                return
            }

            let configPass = self.loadOrCreateConfigPassphrase()
            guard let args = CloudDriveMountSupport.configReconnectArguments(
                configPath: self.rcloneConfigURL.path,
                remoteName: acc.remoteName
            ) else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                }
                return
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: rcloneBin)
            proc.arguments = args
            proc.standardInput = FileHandle.nullDevice
            proc.environment = self.rcloneEnvironment(passphrase: configPass, remoteName: acc.remoteName)
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = outPipe

            let sem = DispatchSemaphore(value: 0)
            proc.terminationHandler = { _ in sem.signal() }

            self.lock.withLock {
                self.authCancelled = false
                self.activeAuthProcess = proc
            }

            do {
                try proc.run()
            } catch {
                self.lock.withLock { self.activeAuthProcess = nil }
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                    self.errorMessage = error.localizedDescription
                }
                return
            }

            let waitResult = sem.wait(timeout: .now() + 180)
            let wasCancelled = self.lock.withLock { () -> Bool in
                self.activeAuthProcess = nil
                return self.authCancelled
            }

            if waitResult != .success {
                Self.terminateProcessCleanly(proc, graceSeconds: 1.5)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                    self.statusMessage = nil
                    self.errorMessage = isKo ? "재인증 시간이 초과되었습니다(3분)." : "Re-authentication timed out after 3 minutes."
                }
                return
            }

            let rawOutput = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try? outPipe.fileHandleForReading.close()

            if wasCancelled {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                    self.statusMessage = isKo ? "재인증을 취소했습니다." : "Re-authentication cancelled."
                }
                return
            }

            guard proc.terminationStatus == 0 else {
                let classified = CloudDriveMountSupport.classifyRcloneError(rawOutput, exitCode: proc.terminationStatus, korean: isKo)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                    self.statusMessage = nil
                    self.errorMessage = isKo ? "재인증 실패: \(classified.message)" : "Re-authentication failed: \(classified.message)"
                }
                return
            }

            if let configPass {
                _ = self.ensureConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: configPass)
            }
            self.serialQueue(for: acc.id).async { [weak self] in
                guard let self else { return }
                let (latestAcc, currentGen): (CloudDriveAccount?, UInt64?) = self.lock.withLock {
                    guard let live = self.lockedAccounts.first(where: { $0.id == acc.id }) else {
                        return (nil, nil)
                    }
                    self.intentionalUnmountIDs.remove(live.id)
                    self.reconnectAttempts[live.id] = 0
                    return (live, self.isStarted ? self.lifecycleGeneration : nil)
                }
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.reauthorizingAccountID = nil
                    if let latestAcc {
                        self.statusMessage = isKo
                            ? "‘\(latestAcc.displayName)’ 재인증 완료. 드라이브를 다시 연결합니다…"
                            : "Re-authenticated ‘\(latestAcc.displayName)’. Re-mounting drive…"
                    }
                }
                guard let latestAcc else { return }
                self.mountSync(account: latestAcc, isAutoReconnect: false, expectedGeneration: currentGen, openFinderOnSuccess: true)
            }
        }
    }

    func cancelAuthorization() {
        let proc: Process? = lock.withLock {
            authCancelled = true
            return activeAuthProcess
        }
        if let proc {
            Self.terminateProcessCleanly(proc, graceSeconds: 1.5)
        }
    }

    // MARK: - Mount / Unmount / Update / Safe Cache Clear / Remove

    func mount(accountID: UUID, openFinderOnSuccess: Bool = true) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        errorMessage = nil
        let gen: UInt64? = lock.withLock {
            cancelPendingReconnectLocked(for: accountID)
            reconnectAttempts[accountID] = 0
            offlineRecoverableIDs.remove(accountID)
            intentionalUnmountIDs.remove(accountID)
            return isStarted ? lifecycleGeneration : nil
        }
        serialQueue(for: accountID).async { [weak self] in
            self?.mountSync(account: acc, isAutoReconnect: false, expectedGeneration: gen, openFinderOnSuccess: openFinderOnSuccess)
        }
    }

    func unmount(accountID: UUID) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        lock.withLock {
            cancelPendingReconnectLocked(for: accountID)
            reconnectAttempts[accountID] = 0
            offlineRecoverableIDs.remove(accountID)
            accountsMountedBeforeSleep.remove(accountID)
            sleepSuspendedIDs.remove(accountID)
            _ = intentionalUnmountIDs.insert(accountID)
        }
        serialQueue(for: accountID).async { [weak self] in
            _ = self?.unmountSync(account: acc)
        }
    }

    func updateAccount(_ updated: CloudDriveAccount) {
        guard let idx = accounts.firstIndex(where: { $0.id == updated.id }) else { return }
        let oldAcc = accounts[idx]
        var normalized = updated
        let cleanDisplay = updated.displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.displayName = cleanDisplay.isEmpty ? oldAcc.displayName : cleanDisplay
        normalized.teamDriveID = CloudDriveMountSupport.sanitizeTeamDriveID(updated.teamDriveID)

        if normalized.displayName != oldAcc.displayName {
            let otherNames = Set(accounts.filter { $0.id != updated.id }.map(\.mountFolderName))
            normalized.mountFolderName = CloudDriveMountSupport.uniqueMountFolderName(normalized.displayName, existingNames: otherNames)
        }

        let (wasMounted, gen): (Bool, UInt64?) = lock.withLock {
            let active = mountedProcesses[updated.id]?.isRunning == true || lockedStates[updated.id]?.isMounted == true
            return (active, isStarted ? lifecycleGeneration : nil)
        }
        accounts[idx] = normalized
        persistAccounts()

        let needsRemount = oldAcc.displayName != normalized.displayName
            || oldAcc.mountFolderName != normalized.mountFolderName
            || oldAcc.readOnly != normalized.readOnly
            || oldAcc.cacheMode != normalized.cacheMode
            || oldAcc.sharedWithMe != normalized.sharedWithMe
            || oldAcc.teamDriveID != normalized.teamDriveID

        if wasMounted && needsRemount {
            serialQueue(for: updated.id).async { [weak self] in
                guard let self else { return }
                self.lock.withLock { _ = self.intentionalUnmountIDs.insert(oldAcc.id) }
                let unmounted = self.unmountSync(account: oldAcc)
                guard unmounted else {
                    let isKo = L10n.shared.language == .ko
                    self.setState(.error(isKo ? "기존 마운트 해제에 실패해 설정을 다시 적용하지 못했습니다." : "Could not unmount existing drive to apply updated settings."), for: normalized.id)
                    return
                }
                if oldAcc.mountFolderName != normalized.mountFolderName,
                   let oldMP = CloudDriveMountSupport.mountPointURL(forFolderName: oldAcc.mountFolderName, baseDirectory: self.mountsRootDirectory),
                   !self.isPathNFSMountedNonBlocking(oldMP.path) {
                    self.sweepHarmlessMountPointArtifacts(at: oldMP)
                    _ = Darwin.rmdir(oldMP.path)
                }
                self.lock.withLock { _ = self.intentionalUnmountIDs.remove(normalized.id) }
                self.mountSync(account: normalized, isAutoReconnect: false, expectedGeneration: gen)
            }
        }
    }

    func clearAccountCache(accountID: UUID) {
        let isKo = L10n.shared.language == .ko
        guard let targetAcc = accounts.first(where: { $0.id == accountID }), targetAcc.provider.usesRclone else { return }
        serialQueue(for: accountID).async { [weak self] in
            guard let self else { return }
            let (liveAcc, wasMounted, gen): (CloudDriveAccount?, Bool, UInt64?) = self.lock.withLock {
                guard let acc = self.lockedAccounts.first(where: { $0.id == accountID }) else {
                    return (nil, false, nil)
                }
                let mp = CloudDriveMountSupport.mountPointURL(forFolderName: acc.mountFolderName, baseDirectory: self.mountsRootDirectory)
                let active = (self.mountedProcesses[accountID]?.isRunning == true)
                    || (mp.map { self.isPathNFSMountedNonBlocking($0.path) } ?? false)
                return (acc, active, self.isStarted ? self.lifecycleGeneration : nil)
            }
            guard let acc = liveAcc else { return }

            if wasMounted {
                self.lock.withLock { _ = self.intentionalUnmountIDs.insert(accountID) }
                let unmounted = self.unmountSync(account: acc)
                guard unmounted else {
                    DispatchQueue.main.async {
                        self.errorMessage = isKo
                            ? "드라이브를 안전하게 해제하지 못해 캐시 정리를 중단했습니다."
                            : "Aborted cache cleanup because the drive did not unmount cleanly."
                    }
                    return
                }
            }

            let fm = FileManager.default
            let vfsDir = self.vfsCacheRootDirectory.appendingPathComponent(acc.remoteName, isDirectory: true)
            let nfsDir = self.nfsHandleCacheRootDirectory.appendingPathComponent(acc.remoteName, isDirectory: true)

            // Always safe to clear NFS handle cache; NEVER delete VFS cache if unuploaded dirty writes exist!
            try? fm.removeItem(at: nfsDir)
            if self.hasDirtyVFSCacheEntries(at: vfsDir) {
                DispatchQueue.main.async {
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "‘\(acc.displayName)’ 캐시에 아직 Google Drive로 업로드되지 않은 파일이 남아 있어 VFS 캐시를 보존했습니다. 연결 후 업로드가 끝난 뒤 다시 시도해 주세요."
                        : "Preserved VFS cache for ‘\(acc.displayName)’ because unuploaded writes are still pending. Reconnect to finish uploading first."
                }
            } else {
                try? fm.removeItem(at: vfsDir)
                DispatchQueue.main.async {
                    self.errorMessage = nil
                    self.statusMessage = isKo
                        ? "‘\(acc.displayName)’ 로컬 VFS·NFS 캐시를 안전하게 정리했습니다."
                        : "Safely cleared local VFS & NFS cache for ‘\(acc.displayName)’."
                }
            }

            if wasMounted {
                self.lock.withLock { _ = self.intentionalUnmountIDs.remove(accountID) }
                self.mountSync(account: acc, isAutoReconnect: false, expectedGeneration: gen)
            }
        }
    }

    func removeAccount(accountID: UUID) {
        let isKo = L10n.shared.language == .ko
        guard accounts.contains(where: { $0.id == accountID }) else { return }

        lock.withLock {
            cancelPendingReconnectLocked(for: accountID)
            reconnectAttempts.removeValue(forKey: accountID)
            offlineRecoverableIDs.remove(accountID)
            _ = intentionalUnmountIDs.insert(accountID)
        }

        serialQueue(for: accountID).async { [weak self] in
            guard let self else { return }
            guard let acc = self.lock.withLock({ self.lockedAccounts.first(where: { $0.id == accountID }) }) else { return }

            let unmounted = self.unmountSync(account: acc)
            guard unmounted else {
                DispatchQueue.main.async {
                    self.errorMessage = isKo
                        ? "‘\(acc.displayName)’ 드라이브가 사용 중이어서 계정을 삭제하지 않았습니다. 열린 파일을 닫고 다시 시도해 주세요."
                        : "Could not remove ‘\(acc.displayName)’ because the drive is busy. Close open files and retry."
                }
                return
            }

            if acc.provider.usesRclone {
                let fm = FileManager.default
                let vfsDir = self.vfsCacheRootDirectory.appendingPathComponent(acc.remoteName, isDirectory: true)
                let nfsDir = self.nfsHandleCacheRootDirectory.appendingPathComponent(acc.remoteName, isDirectory: true)

                // Fail-closed: never discard credentials if unuploaded dirty VFS files still need this remote to finish uploading.
                if self.hasDirtyVFSCacheEntries(at: vfsDir) {
                    DispatchQueue.main.async {
                        self.statusMessage = nil
                        self.errorMessage = isKo
                            ? "‘\(acc.displayName)’ 캐시에 아직 업로드되지 않은 파일이 남아 있어 계정과 인증 정보를 삭제하지 않았습니다. 다시 연결해 업로드를 마친 뒤 삭제해 주세요."
                            : "Kept ‘\(acc.displayName)’ and its credentials because unuploaded VFS writes remain. Reconnect to finish uploading before removing."
                    }
                    return
                }

                let configExists = fm.fileExists(atPath: self.rcloneConfigURL.path)
                if configExists {
                    guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: self.managedBinDirectory) else {
                        DispatchQueue.main.async {
                            self.errorMessage = isKo
                                ? "rclone을 찾을 수 없어 설정 파일의 인증 정보를 제거하지 못했습니다. rclone 설치 후 다시 삭제해 주세요."
                                : "Cannot remove remote credentials from rclone.conf because rclone binary was not found."
                        }
                        return
                    }
                    let pass = self.loadExistingConfigPassphrase()
                    guard self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: acc.remoteName, passphrase: pass) else {
                        DispatchQueue.main.async {
                            self.errorMessage = isKo
                                ? "rclone 설정 파일에서 ‘\(acc.displayName)’ 인증 정보를 제거하지 못했습니다. 다시 시도해 주세요."
                                : "Failed to remove ‘\(acc.displayName)’ remote from rclone.conf. Please retry."
                        }
                        return
                    }
                }
                self.deleteAllRemoteSecrets(forRemote: acc.remoteName)
                try? fm.removeItem(at: nfsDir)
                try? fm.removeItem(at: vfsDir)

                if let mp = CloudDriveMountSupport.mountPointURL(
                    forFolderName: acc.mountFolderName,
                    baseDirectory: self.mountsRootDirectory
                ), !self.isPathNFSMountedNonBlocking(mp.path) {
                    self.sweepHarmlessMountPointArtifacts(at: mp)
                    _ = Darwin.rmdir(mp.path)
                }
            }

            // Update lockedAccounts synchronously BEFORE releasing accountQueues so concurrent reauth/mount cannot see a deleted account.
            self.lock.withLock {
                self.lockedAccounts.removeAll { $0.id == accountID }
                self.lockedStates.removeValue(forKey: accountID)
                _ = self.accountQueues.removeValue(forKey: accountID)
            }
            self.scheduleDesktopShortcutReconcile()
            DispatchQueue.main.async {
                self.accounts.removeAll { $0.id == accountID }
                self.states.removeValue(forKey: accountID)
                self.quotas.removeValue(forKey: accountID)
                self.lastMountedURL = nil
                self.persistAccounts()
                self.statusMessage = isKo
                    ? "‘\(acc.displayName)’ 계정을 안전하게 삭제했습니다."
                    : "Safely removed ‘\(acc.displayName)’."
            }
        }
    }

    func refreshQuota(accountID: UUID) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        quotaQueue.async { [weak self] in
            self?.fetchQuotaSync(account: acc)
        }
    }

    // MARK: - Synchronous Per-Account Mount / Unmount Internals (Per-Account Serial Queue)

    private func mountSync(
        account: CloudDriveAccount,
        isAutoReconnect: Bool,
        expectedGeneration: UInt64?,
        openFinderOnSuccess: Bool = false,
        silentStatusBanner: Bool = false,
        ebusyRetryCount: Int = 0
    ) {
        if account.provider == .smb {
            mountSMBSync(
                account: account,
                expectedGeneration: expectedGeneration,
                openFinderOnSuccess: openFinderOnSuccess,
                silentStatusBanner: silentStatusBanner
            )
            return
        }
        let isKo = L10n.shared.language == .ko

        // Check lifecycle & already-running state before doing any work.
        let canProceed: Bool = lock.withLock {
            if let expected = expectedGeneration, (!isStarted || lifecycleGeneration != expected) {
                return false
            }
            if intentionalUnmountIDs.contains(account.id) {
                return false
            }
            if isSystemSleeping {
                accountsMountedBeforeSleep.insert(account.id)
                sleepSuspendedIDs.insert(account.id)
                return false
            }
            if mountedProcesses[account.id]?.isRunning == true {
                return false
            }
            return true
        }
        guard canProceed else { return }

        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            setState(.error(isKo ? "rclone을 찾을 수 없습니다." : "rclone binary not found."), for: account.id)
            return
        }

        ensureMountsRootExists()
        guard let preferredMP = CloudDriveMountSupport.mountPointURL(
            forFolderName: account.mountFolderName,
            baseDirectory: mountsRootDirectory
        ) else {
            setState(.error(isKo ? "유효하지 않은 마운트 경로입니다." : "Invalid mountpoint path."), for: account.id)
            return
        }

        if !isAutoReconnect {
            setState(.connecting, for: account.id)
        }

        // Step 1: Clean up any prior active fallback path AND any stale NFS mount on the preferred path
        // via `/sbin/umount` -> `/sbin/umount -f` BEFORE terminating any orphan rclone process.
        if let prevActive = lock.withLock({ lockedActiveMountPoints[account.id] }),
           prevActive.path != preferredMP.path {
            let prevState = mountCheckState(prevActive.path)
            if prevState == .mounted {
                unmountPathSync(prevActive.path)
            }
            if mountCheckState(prevActive.path) != .notMounted {
                setState(.error(isKo
                    ? "이전 대체 마운트 경로(\(prevActive.lastPathComponent))가 아직 사용 중이어서 새 연결을 시작할 수 없습니다."
                    : "Previous fallback mount ‘\(prevActive.lastPathComponent)’ is still busy; cannot start a new mount."), for: account.id)
                return
            }
            setActiveMountPoint(nil, for: account.id)
        }
        let preferredNormLower = CloudDriveMountSupport.canonicalNormalizedPath(preferredMP.path).lowercased()
        let preferredOwnedByOther: Bool = lock.withLock {
            lockedActiveMountPoints.contains { (otherID, otherURL) in
                otherID != account.id
                    && CloudDriveMountSupport.canonicalNormalizedPath(otherURL.path).lowercased() == preferredNormLower
            }
        }
        if !preferredOwnedByOther && mountCheckState(preferredMP.path) == .mounted {
            unmountPathSync(preferredMP.path)
            if mountCheckState(preferredMP.path) == .notMounted {
                // Brief settle so macOS kernel finishes draining the old NFS vnode before remounting.
                Thread.sleep(forTimeInterval: 0.15)
            }
        }

        // Step 2: Atomically select & reserve an unmounted, non-colliding mountpoint under `lock`
        // (case-insensitive for macOS APFS) excluding kernel-wedged EBUSY paths and other accounts' paths.
        var mountPoint = preferredMP
        var usedFallbackMount = false
        guard let liveMountedLower = currentMountedNFSPaths() else {
            setState(.error(isKo ? "시스템 마운트 목록(getfsstat)을 조회하지 못했습니다. 잠시 후 다시 시도해 주세요." : "Could not inspect system mount table (getfsstat). Please retry."), for: account.id)
            return
        }
        let now = Date()
        let reserved: (url: URL, usedFallback: Bool)? = lock.withLock {
            // Expire previously blocked EBUSY paths once they are no longer mounted and cooldown elapsed.
            ebusyBlockedAt = ebusyBlockedAt.filter { (path, blockedSince) in
                liveMountedLower.contains(path) || now.timeIntervalSince(blockedSince) < CloudDriveMountSupport.ebusyBlockExpirySeconds
            }
            var reservedByOthers: Set<String> = []
            for other in lockedAccounts where other.id != account.id {
                if let otherPrimary = CloudDriveMountSupport.mountPointURL(forFolderName: other.mountFolderName, baseDirectory: mountsRootDirectory) {
                    reservedByOthers.insert(CloudDriveMountSupport.canonicalNormalizedPath(otherPrimary.path).lowercased())
                }
                if let otherActive = lockedActiveMountPoints[other.id] {
                    reservedByOthers.insert(CloudDriveMountSupport.canonicalNormalizedPath(otherActive.path).lowercased())
                }
            }
            let primaryBlocked = liveMountedLower.contains(preferredNormLower)
                || reservedByOthers.contains(preferredNormLower)
                || ebusyBlockedAt[preferredNormLower] != nil
            if !primaryBlocked {
                lockedActiveMountPoints[account.id] = preferredMP
                return (preferredMP, false)
            }
            guard let fallback = CloudDriveMountSupport.resolveAvailableMountPoint(
                preferredFolderName: account.mountFolderName,
                baseDirectory: mountsRootDirectory,
                isBlocked: { candidate in
                    let normLower = CloudDriveMountSupport.canonicalNormalizedPath(candidate.path).lowercased()
                    if liveMountedLower.contains(normLower)
                        || reservedByOthers.contains(normLower)
                        || self.ebusyBlockedAt[normLower] != nil {
                        return true
                    }
                    return self.hasBlockingLocalItem(at: candidate)
                }
            ) else {
                return nil
            }
            lockedActiveMountPoints[account.id] = fallback.url
            return fallback
        }
        guard let reserved else {
            setState(.error(isKo
                ? "이전 비정상 종료로 마운트 경로(\(preferredMP.lastPathComponent))가 macOS 커널에 잠겨 있습니다. Mac을 재시동한 뒤 다시 연결해 주세요."
                : "Mount path ‘\(preferredMP.lastPathComponent)’ is locked by macOS kernel from an earlier crash. Restart your Mac to release it."), for: account.id)
            return
        }
        mountPoint = reserved.url
        usedFallbackMount = reserved.usedFallback

        // Prepare empty mountpoint directory (reject symlinks, unlink only regular harmless metadata files).
        if let prepError = prepareEmptyMountPoint(at: mountPoint, korean: isKo) {
            setActiveMountPoint(nil, for: account.id)
            setState(.error(prepError), for: account.id)
            return
        }

        let fm = FileManager.default
        let cacheDir = vfsCacheRootDirectory.appendingPathComponent(account.remoteName, isDirectory: true)
        let nfsCacheDir = nfsHandleCacheRootDirectory.appendingPathComponent(account.remoteName, isDirectory: true)
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: nfsCacheDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        guard let args = CloudDriveMountSupport.nfsmountArguments(
            configPath: rcloneConfigURL.path,
            remoteName: account.remoteName,
            mountPoint: mountPoint,
            cacheDir: cacheDir,
            readOnly: account.readOnly,
            cacheMode: account.cacheMode,
            sharedWithMe: account.sharedWithMe,
            teamDriveID: account.teamDriveID,
            nfsCacheDir: nfsCacheDir,
            volumeName: mountPoint.lastPathComponent,
            provider: account.provider,
            remoteSubpath: account.remoteSubpath
        ) else {
            setState(.error(isKo ? "마운트 인자 생성에 실패했습니다." : "Invalid mount arguments."), for: account.id)
            return
        }

        let pass = loadExistingConfigPassphrase()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        proc.environment = rcloneEnvironment(passphrase: pass, remoteName: account.remoteName)
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        // Bounded 16 KiB rolling stderr buffer so rclone can NEVER block on a full pipe.
        let errBufLock = NSLock()
        var errTail = Data()
        let maxErrBytes = 16384
        var nfsServerStarted = false
        var startupPhaseCompleted = false
        var processHasExited = false
        var classifiedExit: CloudDriveClassifiedError?
        let terminationDoneSem = DispatchSemaphore(value: 0)

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            errBufLock.withLock {
                errTail.append(chunk)
                if errTail.count > maxErrBytes {
                    errTail.removeFirst(errTail.count - maxErrBytes)
                }
                if !nfsServerStarted,
                   let str = String(data: errTail, encoding: .utf8),
                   str.contains("NFS Server running at") {
                    nfsServerStarted = true
                }
            }
        }

        proc.terminationHandler = { [weak self] finished in
            errPipe.fileHandleForReading.readabilityHandler = nil
            let finalChunk = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
            try? errPipe.fileHandleForReading.close()
            let (rawErr, postStartup): (String, Bool) = errBufLock.withLock {
                processHasExited = true
                if !finalChunk.isEmpty {
                    errTail.append(finalChunk)
                    if errTail.count > maxErrBytes {
                        errTail.removeFirst(errTail.count - maxErrBytes)
                    }
                }
                return (String(data: errTail, encoding: .utf8) ?? "", startupPhaseCompleted)
            }
            let classified = CloudDriveMountSupport.classifyRcloneError(
                rawErr,
                exitCode: finished.terminationStatus,
                korean: L10n.shared.language == .ko
            )
            errBufLock.withLock { classifiedExit = classified }
            terminationDoneSem.signal()

            guard let self else { return }
            let (wasTracked, wasIntentional, wasStable, stillExists): (Bool, Bool, Bool, Bool) = self.lock.withLock {
                let tracked = (self.mountedProcesses[account.id] === finished)
                if tracked {
                    self.mountedProcesses.removeValue(forKey: account.id)
                }
                let startAt = self.mountedAt.removeValue(forKey: account.id)
                let stable = startAt.map { Date().timeIntervalSince($0) >= CloudDriveMountSupport.stableConnectionResetSeconds } ?? false
                let intentional = self.intentionalUnmountIDs.contains(account.id)
                let exists = self.lockedAccounts.contains(where: { $0.id == account.id })
                return (tracked, intentional, stable, exists)
            }
            self.reconcileWatchdog()

            // During the 15s startup phase, mountSync owns all state transitions & retry scheduling.
            guard postStartup, wasTracked, stillExists else { return }

            self.scheduleDesktopShortcutReconcile()
            if wasIntentional || finished.terminationStatus == 0 {
                self.setState(.disconnected, for: account.id)
                return
            }

            if classified.needsReauth {
                self.lock.withLock {
                    self.reconnectAttempts[account.id] = 0
                    self.offlineRecoverableIDs.remove(account.id)
                }
                self.setState(.error(classified.message, needsReauth: true), for: account.id)
                return
            }

            self.scheduleAutoReconnectIfEligible(
                account: account,
                classified: classified,
                resetBackoff: wasStable
            )
        }

        // Register BEFORE proc.run() under lock after re-verifying lifecycle generation & sleep state so stop()/sleep & terminationHandler never race.
        let registered: Bool = lock.withLock {
            if let expected = expectedGeneration, (!isStarted || lifecycleGeneration != expected) {
                return false
            }
            if intentionalUnmountIDs.contains(account.id) {
                return false
            }
            if isSystemSleeping {
                accountsMountedBeforeSleep.insert(account.id)
                sleepSuspendedIDs.insert(account.id)
                return false
            }
            mountedProcesses[account.id] = proc
            return true
        }
        guard registered else {
            setActiveMountPoint(nil, for: account.id)
            errPipe.fileHandleForReading.readabilityHandler = nil
            try? errPipe.fileHandleForReading.close()
            return
        }

        do {
            try proc.run()
        } catch {
            lock.withLock {
                if mountedProcesses[account.id] === proc {
                    mountedProcesses.removeValue(forKey: account.id)
                }
            }
            setActiveMountPoint(nil, for: account.id)
            errPipe.fileHandleForReading.readabilityHandler = nil
            try? errPipe.fileHandleForReading.close()
            setState(.error(error.localizedDescription), for: account.id)
            return
        }

        // Re-check lifecycle generation & sleep state right after proc.run() in case stop() or sleep ran concurrently during launch.
        let abortedAtLaunch: Bool = lock.withLock {
            let staleGen = expectedGeneration.map { !isStarted || lifecycleGeneration != $0 } ?? false
            return staleGen || isSystemSleeping || intentionalUnmountIDs.contains(account.id)
        }
        if abortedAtLaunch {
            if mountCheckState(mountPoint.path) == .mounted {
                unmountPathSync(mountPoint.path)
            }
            if mountCheckState(mountPoint.path) == .notMounted {
                Self.terminateProcessCleanly(proc, graceSeconds: 1.5)
                lock.withLock {
                    if mountedProcesses[account.id] === proc {
                        mountedProcesses.removeValue(forKey: account.id)
                    }
                }
                setActiveMountPoint(nil, for: account.id)
            }
            return
        }

        // Wait up to 15 seconds for BOTH the new rclone NFS server banner AND confirmed `.mounted` state
        // (never treating `.unknown` getfsstat failures as mounted!).
        let deadline = Date().addingTimeInterval(15.0)
        var mounted = false
        while Date() < deadline {
            if let expected = expectedGeneration, !isLifecycleCurrent(expected) { break }
            if lock.withLock({ isSystemSleeping || intentionalUnmountIDs.contains(account.id) }) { break }
            if !proc.isRunning { break }
            let serverReady = errBufLock.withLock { nfsServerStarted }
            if serverReady && mountCheckState(mountPoint.path) == .mounted {
                Thread.sleep(forTimeInterval: 0.25)
                if proc.isRunning && mountCheckState(mountPoint.path) == .mounted {
                    mounted = true
                    break
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }

        if mounted {
            let abortedDuringMount: Bool = lock.withLock {
                let stopped = expectedGeneration.map { !isStarted || lifecycleGeneration != $0 } ?? false
                return stopped || isSystemSleeping || intentionalUnmountIDs.contains(account.id)
            }
            if abortedDuringMount {
                if mountCheckState(mountPoint.path) == .mounted {
                    unmountPathSync(mountPoint.path)
                }
                if mountCheckState(mountPoint.path) == .notMounted {
                    Self.terminateProcessCleanly(proc, graceSeconds: 2.0)
                    lock.withLock {
                        if mountedProcesses[account.id] === proc {
                            mountedProcesses.removeValue(forKey: account.id)
                        }
                        mountedAt.removeValue(forKey: account.id)
                    }
                    setActiveMountPoint(nil, for: account.id)
                    setState(.disconnected, for: account.id)
                }
                return
            }

            // Record connected metadata BEFORE opening post-startup handoff so terminationHandler
            // can never race ahead and have its error/reconnecting state overwritten by .connected.
            setActiveMountPoint(mountPoint, for: account.id)
            lock.withLock {
                mountedAt[account.id] = Date()
                offlineRecoverableIDs.remove(account.id)
                if !isAutoReconnect {
                    reconnectAttempts[account.id] = 0
                }
            }
            setState(.connected, for: account.id)

            let stillAliveForHandoff: Bool = errBufLock.withLock {
                if processHasExited || !proc.isRunning {
                    return false
                }
                startupPhaseCompleted = true
                return true
            }
            if !stillAliveForHandoff {
                lock.withLock { _ = mountedAt.removeValue(forKey: account.id) }
                mounted = false
            }
        }

        if mounted {
            reconcileWatchdog()
            scheduleDesktopShortcutReconcile()
            let shouldOpenFinder = openFinderOnSuccess
                && (UserDefaults.standard.object(forKey: DefaultsKey.cloudDriveOpenFinderOnConnect) as? Bool ?? true)
            DispatchQueue.main.async {
                self.errorMessage = nil
                self.lastMountedURL = mountPoint
                if !silentStatusBanner {
                    if usedFallbackMount {
                        self.statusMessage = isKo
                            ? "이전 폴더가 macOS에 잠겨 있어 ‘\(account.displayName)’ 드라이브를 \(mountPoint.path)에 안전하게 연결했습니다."
                            : "Previous folder was locked by macOS; mounted ‘\(account.displayName)’ cleanly at \(mountPoint.path)."
                    } else {
                        self.statusMessage = isKo
                            ? "‘\(account.displayName)’ 드라이브가 \(mountPoint.path)에 연결되었습니다."
                            : "Mounted ‘\(account.displayName)’ at \(mountPoint.path)."
                    }
                }
                if shouldOpenFinder {
                    NSWorkspace.shared.open(mountPoint)
                }
            }
            if account.provider.supportsQuota {
                quotaQueue.async { [weak self] in
                    self?.fetchQuotaSync(account: account)
                }
            }
        } else {
            let timedOutWhileRunning = proc.isRunning
            // Always unmount BEFORE terminating rclone; NEVER kill rclone if the mount failed to detach!
            if mountCheckState(mountPoint.path) == .mounted {
                unmountPathSync(mountPoint.path)
            }
            let postCheckState = mountCheckState(mountPoint.path)
            let detachedCleanly = (postCheckState == .notMounted)
            if timedOutWhileRunning && detachedCleanly {
                Self.terminateProcessCleanly(proc, graceSeconds: 2.0)
            }
            if detachedCleanly || !proc.isRunning {
                _ = terminationDoneSem.wait(timeout: .now() + 1.5)
            }

            let (parsedError, rawSnapshot): (CloudDriveClassifiedError?, String) = errBufLock.withLock {
                (classifiedExit, String(data: errTail, encoding: .utf8) ?? "")
            }

            let finalError: CloudDriveClassifiedError
            if !timedOutWhileRunning, let parsedError {
                finalError = parsedError
            } else if !rawSnapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let code: Int32 = proc.isRunning ? -1 : proc.terminationStatus
                finalError = CloudDriveMountSupport.classifyRcloneError(rawSnapshot, exitCode: code, korean: isKo)
            } else {
                finalError = CloudDriveClassifiedError(
                    message: isKo
                        ? "NFS 마운트 시간 초과 — 네트워크 상태 또는 Google 인증을 확인해 주세요."
                        : "NFS mount timed out. Check network or Google authorization.",
                    needsReauth: false,
                    isTransientNetwork: true
                )
            }

            // Only untrack if the mount is confirmed `.notMounted`, OR if our own `rclone` already exited
            // specifically with `EBUSY (16)` (proving it never mounted onto this pre-wedged path) and `getfsstat`
            // is healthy (`!= .unknown`). Never untrack on `.unknown` or while a mount we started may still be active.
            let failedToMountPreWedged = finalError.isMountPointBusy && !proc.isRunning && postCheckState != .unknown
            let canUntrack = (detachedCleanly || failedToMountPreWedged) && !proc.isRunning
            if canUntrack {
                lock.withLock {
                    if mountedProcesses[account.id] === proc {
                        mountedProcesses.removeValue(forKey: account.id)
                    }
                    mountedAt.removeValue(forKey: account.id)
                }
                setActiveMountPoint(nil, for: account.id)
            }
            reconcileWatchdog()
            scheduleDesktopShortcutReconcile()

            let aborted: Bool = lock.withLock {
                let stopped = expectedGeneration.map { !isStarted || lifecycleGeneration != $0 } ?? false
                return stopped || isSystemSleeping || intentionalUnmountIDs.contains(account.id)
            }
            if aborted {
                if detachedCleanly {
                    setState(.disconnected, for: account.id)
                }
                return
            }

            if finalError.isMountPointBusy {
                let blockedLower = CloudDriveMountSupport.canonicalNormalizedPath(mountPoint.path).lowercased()
                lock.withLock { ebusyBlockedAt[blockedLower] = Date() }
                // Automatically recover onto the next clean sibling folder (`<name> (2)`) within the
                // same click (up to 2 automatic retries) so users never hit a manual EBUSY 16 failure.
                if canUntrack && ebusyRetryCount < 2 {
                    Thread.sleep(forTimeInterval: 0.2)
                    mountSync(
                        account: account,
                        isAutoReconnect: isAutoReconnect,
                        expectedGeneration: expectedGeneration,
                        openFinderOnSuccess: openFinderOnSuccess,
                        silentStatusBanner: silentStatusBanner,
                        ebusyRetryCount: ebusyRetryCount + 1
                    )
                    return
                }
            }

            if finalError.needsReauth {
                lock.withLock {
                    reconnectAttempts[account.id] = 0
                    offlineRecoverableIDs.remove(account.id)
                }
                setState(.error(finalError.message, needsReauth: true), for: account.id)
            } else if finalError.isTransientNetwork {
                scheduleAutoReconnectIfEligible(account: account, classified: finalError, resetBackoff: false)
            } else {
                setState(.error(finalError.message, needsReauth: false), for: account.id)
            }
        }
    }

    /// Mounts a native macOS SMB share via Apple's `NetFS.framework` (`NetFSMountURLSync`) directly into
    /// `/Volumes/<share>` (appearing natively in Finder Sidebar Locations with automatic macOS Keychain auth).
    private func mountSMBSync(
        account: CloudDriveAccount,
        expectedGeneration: UInt64?,
        openFinderOnSuccess: Bool,
        silentStatusBanner: Bool
    ) {
        let isKo = L10n.shared.language == .ko
        let (canProceed, capturedGeneration, capturedSleepEpoch): (Bool, UInt64, UInt64) = lock.withLock {
            let gen = lifecycleGeneration
            let epoch = sleepEpoch
            if let expected = expectedGeneration, (!isStarted || gen != expected) {
                return (false, gen, epoch)
            }
            if intentionalUnmountIDs.contains(account.id) || isSystemSleeping {
                return (false, gen, epoch)
            }
            if !lockedAccounts.contains(where: { $0.id == account.id }) {
                return (false, gen, epoch)
            }
            return (true, gen, epoch)
        }
        guard canProceed else { return }

        guard !account.smbShare.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setState(.error(isKo ? "SMB 공유 폴더 이름이 비어 있습니다. 공유 폴더명을 포함해 다시 추가해 주세요." : "SMB share name is missing. Re-add the share with a specific folder name."), for: account.id)
            return
        }

        guard let smbURL = CloudDriveMountSupport.buildSMBURL(
            host: account.smbHost,
            share: account.smbShare,
            username: account.smbUsername
        ) else {
            setState(.error(isKo ? "유효하지 않은 SMB 주소입니다." : "Invalid SMB share URL."), for: account.id)
            return
        }

        // If already mounted and still present in /Volumes, reuse cleanly.
        if let existing = lock.withLock({ lockedActiveMountPoints[account.id] }),
           let smbMounted = currentMountedSMBPaths(),
           smbMounted.contains(CloudDriveMountSupport.canonicalNormalizedPath(existing.path).lowercased()) {
            setState(.connected, for: account.id)
            if openFinderOnSuccess && (UserDefaults.standard.object(forKey: DefaultsKey.cloudDriveOpenFinderOnConnect) as? Bool ?? true) {
                DispatchQueue.main.async { NSWorkspace.shared.open(existing) }
            }
            return
        }

        setState(.connecting, for: account.id)

        let openOpts: NSMutableDictionary = [
            kNAUIOptionKey: kNAUIOptionAllowUI,
        ]
        let mountOpts: NSMutableDictionary = [
            kNetFSAllowSubMountsKey: true,
        ]
        var mountPointsRef: Unmanaged<CFArray>?
        let status = NetFSMountURLSync(
            smbURL as CFURL,
            nil,
            account.smbUsername.isEmpty ? nil : account.smbUsername as CFString,
            nil,
            openOpts,
            mountOpts,
            &mountPointsRef
        )
        let mountedArray = mountPointsRef?.takeRetainedValue() as? [Any] ?? []
        let mountedURL: URL? = mountedArray.compactMap { item -> URL? in
            if let path = item as? String { return URL(fileURLWithPath: path, isDirectory: true) }
            if let url = item as? URL { return url }
            return nil
        }.first

        if status == 0, let mountedURL {
            // Atomically re-check lifecycle, cancel/unmount, removal, and sleep state AFTER NetFS returns
            // so an in-flight SMB mount can never resurrect after stop(), sleep, disconnect, or account removal.
            let (committed, accountStillPresent): (Bool, Bool) = lock.withLock {
                let present = lockedAccounts.contains(where: { $0.id == account.id })
                let expectedOK = expectedGeneration.map { isStarted && lifecycleGeneration == $0 } ?? true
                let valid = present
                    && expectedOK
                    && lifecycleGeneration == capturedGeneration
                    && sleepEpoch == capturedSleepEpoch
                    && !intentionalUnmountIDs.contains(account.id)
                    && !isSystemSleeping
                if valid {
                    lockedActiveMountPoints[account.id] = mountedURL
                    mountedAt[account.id] = Date()
                    lockedStates[account.id] = .connected
                }
                return (valid, present)
            }

            if !committed {
                let normLower = CloudDriveMountSupport.canonicalNormalizedPath(mountedURL.path).lowercased()
                let r1 = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: [mountedURL.path], timeout: 3.0, captureOutput: false)
                if r1?.exitCode != 0 {
                    _ = TailscaleDiscovery.runCLISync(executable: "/usr/sbin/diskutil", arguments: ["unmount", mountedURL.path], timeout: 4.0, captureOutput: false)
                }
                let confirmedDetached = currentMountedSMBPaths().map { !$0.contains(normLower) } ?? false
                if accountStillPresent {
                    if confirmedDetached {
                        setActiveMountPoint(nil, for: account.id)
                        setState(.disconnected, for: account.id)
                    } else {
                        // Keep tracking the live mount so the user/Hub can explicitly unmount it.
                        setActiveMountPoint(mountedURL, for: account.id)
                        setState(.error(isKo ? "취소된 SMB 마운트(\(mountedURL.lastPathComponent))가 사용 중이어서 자동 해제하지 못했습니다. ‘연결 해제’를 눌러 정리해 주세요." : "Cancelled SMB mount ‘\(mountedURL.lastPathComponent)’ is still busy; click Disconnect to unmount."), for: account.id)
                    }
                    scheduleDesktopShortcutReconcile()
                }
                return
            }

            DispatchQueue.main.async {
                self.activeMountPoints[account.id] = mountedURL
                self.states[account.id] = .connected
            }
            scheduleDesktopShortcutReconcile()
            reconcileWatchdog()
            let shouldOpenFinder = openFinderOnSuccess
                && (UserDefaults.standard.object(forKey: DefaultsKey.cloudDriveOpenFinderOnConnect) as? Bool ?? true)
            DispatchQueue.main.async {
                self.errorMessage = nil
                self.lastMountedURL = mountedURL
                if !silentStatusBanner {
                    self.statusMessage = isKo
                        ? "‘\(account.displayName)’ SMB 드라이브가 \(mountedURL.path)에 연결되었습니다."
                        : "Mounted SMB drive ‘\(account.displayName)’ at \(mountedURL.path)."
                }
                if shouldOpenFinder {
                    NSWorkspace.shared.open(mountedURL)
                }
            }
        } else if status == Int32(ECANCELED) || status == -128 {
            setState(.disconnected, for: account.id)
        } else {
            let msg: String = {
                switch status {
                case Int32(EAUTH), Int32(EACCES), Int32(EPERM):
                    return isKo ? "SMB 인증에 실패했습니다. 사용자명·암호 및 macOS 파일 공유 설정을 확인해 주세요." : "SMB authentication failed. Check username, password, and File Sharing settings."
                case Int32(EHOSTUNREACH), Int32(ENETUNREACH), Int32(ETIMEDOUT), Int32(ECONNREFUSED):
                    return isKo ? "SMB 서버(\(account.smbHost))에 연결할 수 없습니다. Tailscale 연결 및 파일 공유(SMB) 활성화 여부를 확인해 주세요." : "Cannot reach SMB host ‘\(account.smbHost)’. Check Tailscale and File Sharing (SMB)."
                case Int32(ENOENT):
                    return isKo ? "공유 폴더 ‘\(account.smbShare)’를 찾을 수 없습니다." : "SMB share ‘\(account.smbShare)’ was not found."
                case Int32(EEXIST):
                    return isKo ? "공유 폴더 ‘\(account.smbShare)’가 이미 Finder에 마운트되어 있습니다. Finder에서 먼저 추출하거나 그대로 사용해 주세요." : "SMB share ‘\(account.smbShare)’ is already mounted in Finder. Eject it in Finder first or use the existing volume."
                default:
                    return isKo ? "SMB 마운트 실패 (오류 코드 \(status))" : "SMB mount failed (error \(status))"
                }
            }()
            setState(.error(msg, needsReauth: false), for: account.id)
        }
    }

    @discardableResult
    private func unmountSMBSync(account: CloudDriveAccount) -> Bool {
        let isKo = L10n.shared.language == .ko
        setState(.unmounting, for: account.id)
        guard let mp = lock.withLock({ lockedActiveMountPoints[account.id] }) else {
            setState(.disconnected, for: account.id)
            return true
        }
        let normLower = CloudDriveMountSupport.canonicalNormalizedPath(mp.path).lowercased()
        let beforePaths = currentMountedSMBPaths()
        if beforePaths == nil || beforePaths?.contains(normLower) == true {
            let r1 = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: [mp.path], timeout: 3.0, captureOutput: false)
            if r1?.exitCode != 0 {
                _ = TailscaleDiscovery.runCLISync(executable: "/usr/sbin/diskutil", arguments: ["unmount", mp.path], timeout: 4.0, captureOutput: false)
            }
        }
        guard let afterPaths = currentMountedSMBPaths() else {
            setState(.error(isKo ? "SMB 마운트 상태를 확인할 수 없어 해제를 보류했습니다. 잠시 후 다시 시도해 주세요." : "Could not verify SMB mount table after unmount; please retry."), for: account.id)
            return false
        }
        if afterPaths.contains(normLower) {
            setState(.error(isKo ? "SMB 드라이브가 사용 중이어서 해제할 수 없습니다. 열린 파일을 닫고 다시 시도해 주세요." : "SMB drive is busy. Close open files and retry."), for: account.id)
            return false
        }
        _ = lock.withLock { mountedAt.removeValue(forKey: account.id) }
        setActiveMountPoint(nil, for: account.id)
        setState(.disconnected, for: account.id)
        scheduleDesktopShortcutReconcile()
        reconcileWatchdog()
        return true
    }

    @discardableResult
    private func unmountSync(account: CloudDriveAccount) -> Bool {
        if account.provider == .smb {
            return unmountSMBSync(account: account)
        }
        setState(.unmounting, for: account.id)
        let proc: Process? = lock.withLock { mountedProcesses[account.id] }
        let mp = effectiveMountPoint(for: account)

        // CRITICAL macOS NFS rule: ALWAYS unmount (`/sbin/umount` -> `/sbin/umount -f`)
        // WHILE rclone is STILL ALIVE AND STILL TRACKED! If `umount -f` fails, NEVER kill rclone
        // (killing rclone while still mounted wedges the macOS kernel NFS mount into EIO/EBUSY 16).
        if let mp, isPathNFSMountedNonBlocking(mp.path) {
            unmountPathSync(mp.path)
        }

        let stillMounted = mp.map { isPathNFSMountedNonBlocking($0.path) } ?? false
        if stillMounted {
            let isKo = L10n.shared.language == .ko
            setState(.error(isKo ? "드라이브가 사용 중이어서 해제할 수 없습니다. 열린 파일을 닫고 다시 시도해 주세요." : "Drive is busy and could not be unmounted. Close open files and retry."), for: account.id)
            return false
        }

        // Mount is confirmed detached: now safely remove tracking and terminate rclone.
        lock.withLock {
            mountedAt.removeValue(forKey: account.id)
            if let proc, mountedProcesses[account.id] === proc {
                mountedProcesses.removeValue(forKey: account.id)
            }
        }
        reconcileWatchdog()

        if let proc, proc.isRunning {
            Self.terminateProcessCleanly(proc, graceSeconds: 2.0)
        }

        if proc?.isRunning != true {
            setActiveMountPoint(nil, for: account.id)
            setState(.disconnected, for: account.id)
            scheduleDesktopShortcutReconcile()
            return true
        }
        let isKo = L10n.shared.language == .ko
        setState(.error(isKo ? "rclone 프로세스가 정상 종료되지 않았습니다. 다시 시도해 주세요." : "rclone process did not exit cleanly. Please retry."), for: account.id)
        return false
    }

    private func unmountAllSynchronously(
        timeoutSeconds: TimeInterval,
        onlyAccountIDs: Set<UUID>? = nil,
        expectedSleepEpoch: UInt64? = nil
    ) {
        let (pairs, currentAccounts, activeMap): ([(UUID, Process)], [CloudDriveAccount], [UUID: URL]) = lock.withLock {
            let targetAccounts: [CloudDriveAccount]
            if let onlyAccountIDs {
                targetAccounts = lockedAccounts.filter { onlyAccountIDs.contains($0.id) }
            } else {
                targetAccounts = lockedAccounts
            }
            for acc in targetAccounts { intentionalUnmountIDs.insert(acc.id) }
            return (Array(mountedProcesses), targetAccounts, lockedActiveMountPoints)
        }

        let softTimeout = min(1.5, max(0.6, timeoutSeconds * 0.35))
        let forceTimeout = min(2.0, max(0.8, timeoutSeconds * 0.45))
        let termGrace = min(1.5, max(0.4, timeoutSeconds * 0.2))
        let group = DispatchGroup()
        let procByID = Dictionary(uniqueKeysWithValues: pairs)

        for acc in currentAccounts {
            // Native macOS SMB shares handle sleep/wake natively; only detach them on explicit stop() (expectedSleepEpoch == nil).
            if acc.provider == .smb {
                guard expectedSleepEpoch == nil,
                      let smbMP = activeMap[acc.id] else { continue }
                group.enter()
                mountQueue.async { [weak self] in
                    defer { group.leave() }
                    guard let self else { return }
                    let normLower = CloudDriveMountSupport.canonicalNormalizedPath(smbMP.path).lowercased()
                    let beforePaths = self.currentMountedSMBPaths()
                    if beforePaths == nil || beforePaths?.contains(normLower) == true {
                        _ = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: [smbMP.path], timeout: softTimeout, captureOutput: false)
                    }
                    if let afterPaths = self.currentMountedSMBPaths(), !afterPaths.contains(normLower) {
                        _ = self.lock.withLock { self.mountedAt.removeValue(forKey: acc.id) }
                        self.setActiveMountPoint(nil, for: acc.id)
                        self.setState(.disconnected, for: acc.id)
                        self.scheduleDesktopShortcutReconcile()
                    }
                }
                continue
            }
            let proc = procByID[acc.id]
            let mp = activeMap[acc.id] ?? CloudDriveMountSupport.mountPointURL(
                forFolderName: acc.mountFolderName,
                baseDirectory: mountsRootDirectory
            )
            let check = mp.map { mountCheckState($0.path) } ?? .notMounted
            guard proc != nil || check == .mounted else { continue }

            group.enter()
            mountQueue.async { [weak self] in
                defer { group.leave() }
                guard let self else { return }
                if let expectedSleepEpoch, self.lock.withLock({ self.sleepEpoch != expectedSleepEpoch }) {
                    return
                }
                // Unmount WHILE rclone is still alive (`umount` -> `umount -f`), then ONLY terminate & untrack if confirmed detached.
                if let mp, self.mountCheckState(mp.path) == .mounted {
                    let r1 = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: [mp.path], timeout: softTimeout, captureOutput: false)
                    if r1?.exitCode != 0 || self.mountCheckState(mp.path) != .notMounted {
                        if let expectedSleepEpoch, self.lock.withLock({ self.sleepEpoch != expectedSleepEpoch }) {
                            return
                        }
                        _ = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: ["-f", mp.path], timeout: forceTimeout, captureOutput: false)
                    }
                }
                if let expectedSleepEpoch, self.lock.withLock({ self.sleepEpoch != expectedSleepEpoch }) {
                    return
                }
                let detached = mp.map { self.mountCheckState($0.path) == .notMounted } ?? true
                if detached {
                    self.lock.withLock {
                        if let proc, self.mountedProcesses[acc.id] === proc {
                            self.mountedProcesses.removeValue(forKey: acc.id)
                        }
                        self.mountedAt.removeValue(forKey: acc.id)
                    }
                    self.setActiveMountPoint(nil, for: acc.id)
                    if let proc, proc.isRunning {
                        Self.terminateProcessCleanly(proc, graceSeconds: termGrace)
                    }
                    self.setState(.disconnected, for: acc.id)
                }
            }
        }

        _ = group.wait(timeout: .now() + timeoutSeconds)
        let shouldCleanDesktop: Bool = lock.withLock {
            lockedShowDesktopShortcuts || desktopShortcutsEverEnabled || !lockedDesktopShortcuts.isEmpty
        }
        if shouldCleanDesktop {
            desktopShortcutQueue.sync {
                self.reconcileDesktopShortcutsSync()
            }
        }
    }

    // MARK: - Health Watchdog, Sleep/Wake & Network Recovery

    private func installSystemObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        if sleepObserver == nil {
            sleepObserver = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                let (sleepTargets, epoch): (Set<UUID>, UInt64) = self.lock.withLock {
                    guard self.isStarted else { return ([], self.sleepEpoch) }
                    self.isSystemSleeping = true
                    self.sleepEpoch &+= 1
                    self.pendingWakeWorkItem?.cancel()
                    self.pendingWakeWorkItem = nil
                    let pendingReconnectIDs = Set(self.pendingReconnectItems.keys)
                    for (_, item) in self.pendingReconnectItems { item.cancel() }
                    self.pendingReconnectItems.removeAll()
                    let active = Set(self.mountedProcesses.keys)
                    let rcloneIDs = Set(self.lockedAccounts.filter { $0.provider.usesRclone }.map(\.id))
                    let busyIDs = Set(self.lockedStates.compactMap { ($0.value.isBusy && rcloneIDs.contains($0.key)) ? $0.key : nil })
                    // Preserve active, in-flight, pending-reconnect, offline-recoverable, and prior wake-pending IDs across rapid re-sleep.
                    let combined = active
                        .union(busyIDs)
                        .union(pendingReconnectIDs)
                        .union(self.offlineRecoverableIDs)
                        .union(self.sleepSuspendedIDs)
                        .union(self.accountsMountedBeforeSleep)
                        .subtracting(self.intentionalUnmountIDs)
                    self.accountsMountedBeforeSleep = combined
                    self.sleepSuspendedIDs = combined
                    return (active.union(busyIDs), self.sleepEpoch)
                }
                // CRITICAL for macOS laptops: cleanly unmount localhost NFS BEFORE sleep freezes
                // user-space `rclone` (~15 ms per drive). Otherwise macOS kernel NFS hits a stalled
                // localhost socket during sleep/DarkWake and KernelEventAgent pops up
                // "서버 연결이 중단되었습니다." ("There was a problem connecting to the server").
                if !sleepTargets.isEmpty {
                    self.unmountAllSynchronously(timeoutSeconds: 2.5, onlyAccountIDs: sleepTargets, expectedSleepEpoch: epoch)
                    self.reconcileWatchdog()
                }
            }
        }
        if wakeObserver == nil {
            wakeObserver = nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                let wakeItem = DispatchWorkItem { [weak self] in
                    self?.recoverAfterWakeOrNetworkChange(fromWake: true)
                }
                self.lock.withLock {
                    self.isSystemSleeping = false
                    self.sleepEpoch &+= 1
                    self.pendingWakeWorkItem?.cancel()
                    self.pendingWakeWorkItem = wakeItem
                    self.intentionalUnmountIDs.subtract(self.sleepSuspendedIDs)
                    self.accountsMountedBeforeSleep.formUnion(self.sleepSuspendedIDs)
                    self.sleepSuspendedIDs.removeAll()
                }
                self.monitorQueue.asyncAfter(deadline: .now() + 3.0, execute: wakeItem)
            }
        }
        if pathMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                let online = (path.status == .satisfied)
                let transitionedToOnline: Bool = self.lock.withLock {
                    let prevOffline = self.wasNetworkOffline
                    self.wasNetworkOffline = !online
                    return prevOffline && online
                }
                if transitionedToOnline {
                    self.monitorQueue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                        self?.recoverAfterWakeOrNetworkChange(fromWake: false)
                    }
                }
            }
            monitor.start(queue: monitorQueue)
            pathMonitor = monitor
        }
    }

    private func stopSystemObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        if let obs = sleepObserver { nc.removeObserver(obs); sleepObserver = nil }
        if let obs = wakeObserver { nc.removeObserver(obs); wakeObserver = nil }
        if let monitor = pathMonitor {
            monitor.cancel()
            pathMonitor = nil
        }
    }

    private func updateAppNapExemption(hasMounts: Bool) {
        if hasMounts {
            let needsToken = lock.withLock { activeMountActivityToken == nil }
            guard needsToken else { return }
            // Prevent macOS App Nap from throttling MacSuite / child `rclone` NFS servers
            // while allowing normal system idle sleep (zero wake-lock).
            let token = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled, .automaticTerminationDisabled],
                reason: "Serving active Cloud Drive local NFS mounts"
            )
            let duplicateToEnd: NSObjectProtocol? = lock.withLock {
                guard !mountedProcesses.isEmpty, activeMountActivityToken == nil else {
                    return token
                }
                activeMountActivityToken = token
                return nil
            }
            if let duplicateToEnd {
                ProcessInfo.processInfo.endActivity(duplicateToEnd)
            }
        } else {
            let existing: NSObjectProtocol? = lock.withLock {
                let t = activeMountActivityToken
                activeMountActivityToken = nil
                return t
            }
            if let existing {
                ProcessInfo.processInfo.endActivity(existing)
            }
        }
    }

    private func reconcileWatchdog() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            let (hasNFSMounts, hasAnyMount): (Bool, Bool) = self.lock.withLock {
                let nfsActive = !self.mountedProcesses.isEmpty
                let smbActive = self.lockedAccounts.contains { $0.provider == .smb && self.lockedStates[$0.id]?.isMounted == true }
                return (nfsActive, nfsActive || smbActive)
            }
            // App Nap exemption is only needed for localhost rclone NFS servers (not kernel SMB).
            self.updateAppNapExemption(hasMounts: hasNFSMounts)
            if hasAnyMount && self.watchdogTimer == nil {
                let timer = DispatchSource.makeTimerSource(queue: self.monitorQueue)
                timer.schedule(deadline: .now() + 15.0, repeating: 15.0, leeway: .seconds(2))
                timer.setEventHandler { [weak self] in
                    self?.runHealthCheckTick()
                }
                timer.resume()
                self.watchdogTimer = timer
            } else if !hasAnyMount, let timer = self.watchdogTimer {
                timer.cancel()
                self.watchdogTimer = nil
            }
        }
    }

    private func stopWatchdog() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.watchdogTimer?.cancel()
            self.watchdogTimer = nil
            let hasMounts = self.lock.withLock { !self.mountedProcesses.isEmpty }
            self.updateAppNapExemption(hasMounts: hasMounts)
        }
    }

    /// 100% non-blocking periodic check: detects external Finder ejects or dropped NFS/SMB mounts immediately.
    private func runHealthCheckTick() {
        guard let mountedPaths = currentMountedNFSPaths() else { return }
        let smbMountedPaths = currentMountedSMBPaths()
        let (nfsSnapshot, smbSnapshot): ([(CloudDriveAccount, Process)], [(CloudDriveAccount, URL)]) = lock.withLock {
            let nfs: [(CloudDriveAccount, Process)] = lockedAccounts.compactMap { acc in
                guard acc.provider.usesRclone, let proc = mountedProcesses[acc.id] else { return nil }
                return (acc, proc)
            }
            let smb: [(CloudDriveAccount, URL)] = lockedAccounts.compactMap { acc in
                guard acc.provider == .smb,
                      lockedStates[acc.id]?.isMounted == true,
                      let url = lockedActiveMountPoints[acc.id] else { return nil }
                return (acc, url)
            }
            return (nfs, smb)
        }
        guard !nfsSnapshot.isEmpty || !smbSnapshot.isEmpty else {
            reconcileWatchdog()
            return
        }

        if let smbMountedPaths {
            var smbEjectedAny = false
            for (acc, mp) in smbSnapshot {
                let normPathLower = CloudDriveMountSupport.canonicalNormalizedPath(mp.path).lowercased()
                if !smbMountedPaths.contains(normPathLower) {
                    _ = lock.withLock { mountedAt.removeValue(forKey: acc.id) }
                    setActiveMountPoint(nil, for: acc.id)
                    setState(.disconnected, for: acc.id)
                    smbEjectedAny = true
                }
            }
            if smbEjectedAny {
                scheduleDesktopShortcutReconcile()
            }
        }

        for (acc, proc) in nfsSnapshot {
            guard let mp = effectiveMountPoint(for: acc) else { continue }
            let normPathLower = CloudDriveMountSupport.canonicalNormalizedPath(mp.path).lowercased()
            let isStillMounted = mountedPaths.contains(normPathLower)
            let connectedSince = lock.withLock { mountedAt[acc.id] }

            // Never touch mounts that are still in their startup window (mountedAt not yet recorded).
            guard let since = connectedSince else { continue }
            let elapsed = Date().timeIntervalSince(since)

            if isStillMounted && proc.isRunning,
               elapsed >= CloudDriveMountSupport.stableConnectionResetSeconds {
                lock.withLock { reconnectAttempts[acc.id] = 0 }
            }

            if !isStillMounted && proc.isRunning && elapsed > 5.0 {
                lock.withLock {
                    if mountedProcesses[acc.id] === proc {
                        mountedProcesses.removeValue(forKey: acc.id)
                    }
                    mountedAt.removeValue(forKey: acc.id)
                }
                setActiveMountPoint(nil, for: acc.id)
                Self.terminateProcessCleanly(proc, graceSeconds: 2.0)
                setState(.disconnected, for: acc.id)
                scheduleDesktopShortcutReconcile()
            }
        }
        reconcileWatchdog()
    }

    private func recoverAfterWakeOrNetworkChange(fromWake: Bool) {
        guard let liveMountedPaths = currentMountedNFSPaths() else { return }
        let (gen, candidates): (UInt64?, [CloudDriveAccount]) = lock.withLock {
            guard isStarted, !isSystemSleeping else { return (nil, []) }
            if fromWake { pendingWakeWorkItem = nil }
            let targetIDs = fromWake ? accountsMountedBeforeSleep.union(offlineRecoverableIDs) : offlineRecoverableIDs
            let list = lockedAccounts.filter { acc in
                targetIDs.contains(acc.id) && !intentionalUnmountIDs.contains(acc.id)
            }
            if fromWake {
                // Clear stale EBUSY blocks for paths no longer mounted so accounts return cleanly to their primary folder.
                ebusyBlockedAt = ebusyBlockedAt.filter { liveMountedPaths.contains($0.key) }
            }
            return (lifecycleGeneration, list)
        }
        guard let gen, !candidates.isEmpty else { return }

        for acc in candidates {
            let isRunning = lock.withLock { mountedProcesses[acc.id]?.isRunning == true }
            let mp = effectiveMountPoint(for: acc)
            let isMounted = mp.map { liveMountedPaths.contains(CloudDriveMountSupport.canonicalNormalizedPath($0.path).lowercased()) } ?? false
            if isRunning && isMounted {
                if fromWake { lock.withLock { _ = accountsMountedBeforeSleep.remove(acc.id) } }
                continue
            }
            serialQueue(for: acc.id).async { [weak self] in
                guard let self, self.isLifecycleCurrent(gen) else { return }
                let sleepingNow = self.lock.withLock { self.isSystemSleeping }
                guard !sleepingNow else { return }
                if fromWake { self.lock.withLock { _ = self.accountsMountedBeforeSleep.remove(acc.id) } }
                if isRunning || isMounted {
                    self.lock.withLock { _ = self.intentionalUnmountIDs.insert(acc.id) }
                    _ = self.unmountSync(account: acc)
                    self.lock.withLock { _ = self.intentionalUnmountIDs.remove(acc.id) }
                }
                self.lock.withLock { self.reconnectAttempts[acc.id] = 0 }
                self.mountSync(account: acc, isAutoReconnect: false, expectedGeneration: gen, openFinderOnSuccess: false, silentStatusBanner: true)
            }
        }
    }

    private func scheduleAutoReconnectIfEligible(
        account: CloudDriveAccount,
        classified: CloudDriveClassifiedError,
        resetBackoff: Bool
    ) {
        let decision: (attempt: Int, shouldRetry: Bool, gen: UInt64) = lock.withLock {
            guard isStarted,
                  !intentionalUnmountIDs.contains(account.id),
                  lockedAccounts.contains(where: { $0.id == account.id }) else {
                return (0, false, lifecycleGeneration)
            }
            let nextAttempt = (resetBackoff ? 0 : (reconnectAttempts[account.id] ?? 0)) + 1
            if nextAttempt > CloudDriveMountSupport.maxAutoReconnectAttempts {
                if classified.isTransientNetwork {
                    offlineRecoverableIDs.insert(account.id)
                }
                return (nextAttempt, false, lifecycleGeneration)
            }
            reconnectAttempts[account.id] = nextAttempt
            cancelPendingReconnectLocked(for: account.id)
            return (nextAttempt, true, lifecycleGeneration)
        }

        guard decision.shouldRetry else {
            setState(.error(classified.message, needsReauth: classified.needsReauth), for: account.id)
            return
        }

        let delay = CloudDriveMountSupport.reconnectBackoffSeconds(attempt: decision.attempt)
        setState(.reconnecting(attempt: decision.attempt, maxAttempts: CloudDriveMountSupport.maxAutoReconnectAttempts), for: account.id)

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let latestAcc: CloudDriveAccount? = self.lock.withLock {
                self.pendingReconnectItems.removeValue(forKey: account.id)
                guard self.isStarted,
                      self.lifecycleGeneration == decision.gen,
                      !self.intentionalUnmountIDs.contains(account.id) else { return nil }
                return self.lockedAccounts.first(where: { $0.id == account.id })
            }
            guard let latestAcc else { return }
            self.mountSync(account: latestAcc, isAutoReconnect: true, expectedGeneration: decision.gen, openFinderOnSuccess: false, silentStatusBanner: true)
        }
        lock.withLock { pendingReconnectItems[account.id] = item }
        serialQueue(for: account.id).asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelPendingReconnectLocked(for id: UUID) {
        pendingReconnectItems.removeValue(forKey: id)?.cancel()
    }

    // MARK: - Dirty VFS Cache Check, Non-Blocking getfsstat & Safe Mountpoint Prep

    /// Scans rclone's `vfsMeta` directory strictly fail-closed for any JSON metadata entry with
    /// `"Dirty": true` (or any stat/enumeration/read failure) so MacSuite NEVER deletes pending uploads.
    private func hasDirtyVFSCacheEntries(at vfsDir: URL) -> Bool {
        let fm = FileManager.default
        let metaRoot = vfsDir.appendingPathComponent("vfsMeta", isDirectory: true)
        var rootSt = stat()
        if lstat(metaRoot.path, &rootSt) != 0 {
            return errno != ENOENT // Only missing directory is clean; permission/I/O errors fail closed.
        }
        guard (rootSt.st_mode & S_IFMT) == S_IFDIR else {
            return true
        }
        var enumerationFailed = false
        guard let enumerator = fm.enumerator(
            at: metaRoot,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, _ in
                enumerationFailed = true
                return false
            }
        ) else {
            return true
        }
        for case let fileURL as URL in enumerator {
            if enumerationFailed { return true }
            var st = stat()
            guard lstat(fileURL.path, &st) == 0 else { return true }
            let ftype = st.st_mode & S_IFMT
            if ftype == S_IFDIR { continue }
            guard ftype == S_IFREG else { return true }
            guard let data = try? Data(contentsOf: fileURL) else { return true }
            if CloudDriveMountSupport.isVFSMetaDirty(data) {
                return true
            }
        }
        return enumerationFailed
    }

    private func currentMountedNFSPaths() -> Set<String>? {
        currentMountedPaths(matchingFSType: "nfs")
    }

    private func currentMountedSMBPaths() -> Set<String>? {
        currentMountedPaths(matchingFSType: "smbfs")
    }

    private func currentMountedPaths(matchingFSType targetType: String) -> Set<String>? {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count >= 0 else { return nil }
        if count == 0 { return [] }
        var stats = Array<Darwin.statfs>(repeating: Darwin.statfs(), count: Int(count) + 8)
        let actual = stats.withUnsafeMutableBufferPointer { buf in
            getfsstat(buf.baseAddress, Int32(buf.count * MemoryLayout<Darwin.statfs>.stride), MNT_NOWAIT)
        }
        guard actual >= 0 else { return nil }
        var mounted: Set<String> = []
        for i in 0..<Int(actual) {
            let fsType = withUnsafePointer(to: stats[i].f_fstypename) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
            }
            guard fsType == targetType else { continue }
            let mntOn = withUnsafePointer(to: stats[i].f_mntonname) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            mounted.insert(CloudDriveMountSupport.canonicalNormalizedPath(mntOn).lowercased())
        }
        return mounted
    }

    private func mountCheckState(_ path: String) -> MountCheckState {
        let targetLower = CloudDriveMountSupport.canonicalNormalizedPath(path).lowercased()
        guard let mounted = currentMountedNFSPaths() else { return .unknown }
        return mounted.contains(targetLower) ? .mounted : .notMounted
    }

    private func isPathNFSMountedNonBlocking(_ path: String) -> Bool {
        // Fail-closed helper for cleanup/delete guards: treat .unknown as mounted/busy.
        mountCheckState(path) != .notMounted
    }

    /// Scans `getfsstat(..., MNT_NOWAIT)` on startup to clean up ONLY MacSuite-owned orphaned
    /// loopback NFS mounts directly under `~/CloudDrives/` belonging to known accounts (including fallback names) or `gdrive_` exports.
    /// Skips any mount still actively tracked by a running `rclone` process in this session.
    private func cleanupOrphanedMountsSync() {
        let rootPath = mountsRootDirectory.path
        let currentUID = getuid()
        let (knownMountPaths, activeTrackedPaths): (Set<String>, Set<String>) = lock.withLock {
            var known: Set<String> = []
            for acc in lockedAccounts {
                if let baseMP = CloudDriveMountSupport.mountPointURL(forFolderName: acc.mountFolderName, baseDirectory: mountsRootDirectory) {
                    known.insert(CloudDriveMountSupport.canonicalNormalizedPath(baseMP.path).lowercased())
                }
                for fbName in CloudDriveMountSupport.fallbackFolderNames(for: acc.mountFolderName) {
                    if let fbMP = CloudDriveMountSupport.mountPointURL(forFolderName: fbName, baseDirectory: mountsRootDirectory) {
                        known.insert(CloudDriveMountSupport.canonicalNormalizedPath(fbMP.path).lowercased())
                    }
                }
            }
            var tracked: Set<String> = []
            for (accID, url) in lockedActiveMountPoints where mountedProcesses[accID]?.isRunning == true {
                tracked.insert(CloudDriveMountSupport.canonicalNormalizedPath(url.path).lowercased())
            }
            return (known, tracked)
        }
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return }
        var stats = Array<Darwin.statfs>(repeating: Darwin.statfs(), count: Int(count) + 8)
        let actual = stats.withUnsafeMutableBufferPointer { buf in
            getfsstat(buf.baseAddress, Int32(buf.count * MemoryLayout<Darwin.statfs>.stride), MNT_NOWAIT)
        }
        guard actual > 0 else { return }
        for i in 0..<Int(actual) {
            guard stats[i].f_owner == currentUID else { continue }
            let fsType = withUnsafePointer(to: stats[i].f_fstypename) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
            }
            let mntOn = withUnsafePointer(to: stats[i].f_mntonname) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let mntFrom = withUnsafePointer(to: stats[i].f_mntfromname) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let normMntOnLower = CloudDriveMountSupport.canonicalNormalizedPath(mntOn).lowercased()
            guard !activeTrackedPaths.contains(normMntOnLower) else { continue }
            let ownedByMacSuite = knownMountPaths.contains(normMntOnLower)
                || CloudDriveMountSupport.isMacSuiteRemoteExport(mntFrom)
            if ownedByMacSuite && CloudDriveMountSupport.isLoopbackNFSMount(
                fsType: fsType,
                mntFrom: mntFrom,
                mntOn: mntOn,
                mountsRoot: rootPath
            ) {
                unmountPathSync(mntOn)
            }
        }
    }

    /// Unlinks ONLY `lstat`-verified regular files whose names are in the harmless Finder metadata whitelist.
    /// Never follows symlinks and never recursively deletes directories.
    private func sweepHarmlessMountPointArtifacts(at mountPoint: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: mountPoint.path) else { return }
        for entry in entries where CloudDriveMountSupport.isHarmlessMountPointArtifact(entry) {
            let candidatePath = mountPoint.appendingPathComponent(entry).path
            var st = stat()
            if lstat(candidatePath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                _ = Darwin.unlink(candidatePath)
            }
        }
    }

    private func prepareEmptyMountPoint(at mountPoint: URL, korean: Bool) -> String? {
        let fm = FileManager.default
        var st = stat()
        if lstat(mountPoint.path, &st) == 0 {
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFLNK {
                return korean
                    ? "마운트 경로가 심볼릭 링크이므로 보안상 마운트를 중단했습니다."
                    : "Mount path is a symbolic link; refusing to mount for safety."
            }
            guard fileType == S_IFDIR else {
                return korean ? "동일한 이름의 파일이 마운트 경로에 있습니다." : "A non-directory file exists at the mount path."
            }
            sweepHarmlessMountPointArtifacts(at: mountPoint)
            if let remaining = try? fm.contentsOfDirectory(atPath: mountPoint.path), !remaining.isEmpty {
                return korean
                    ? "마운트 폴더(\(mountPoint.lastPathComponent))에 기존 항목 \(remaining.count)개가 남아 있어 마운트를 중단했습니다. 해당 폴더를 비운 뒤 다시 시도해 주세요."
                    : "Mount folder ‘\(mountPoint.lastPathComponent)’ contains \(remaining.count) local item(s). Move them out before mounting."
            }
            return nil
        }
        do {
            try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func hasBlockingLocalItem(at mountPoint: URL) -> Bool {
        var st = stat()
        guard lstat(mountPoint.path, &st) == 0 else { return false }
        let fileType = st.st_mode & S_IFMT
        if fileType != S_IFDIR { return true }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: mountPoint.path)) ?? []
        return entries.contains { !CloudDriveMountSupport.isHarmlessMountPointArtifact($0) }
    }

    /// Unmounts a macOS NFS mountpoint via `/sbin/umount` -> `/sbin/umount -f` (NEVER `diskutil unmount force`,
    /// which hangs indefinitely on busy NFS mounts!). Only if the mount is confirmed detached does it terminate
    /// any verified orphan `rclone nfsmount` process targeting that exact path.
    private func unmountPathSync(_ path: String) {
        let r1 = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: [path], timeout: 2.0, captureOutput: false)
        if r1?.exitCode != 0 || isPathNFSMountedNonBlocking(path) {
            _ = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: ["-f", path], timeout: 3.0, captureOutput: false)
        }
        // Only terminate orphan rclone AFTER confirming the kernel mount is detached!
        if !isPathNFSMountedNonBlocking(path) {
            terminateOrphanRcloneForMountPoint(path)
        }
    }

    /// Finds and cleanly terminates any orphaned `rclone nfsmount` process (not tracked in `mountedProcesses`)
    /// serving `mountPointPath` using exact path-boundary matching on untruncated `ps -ww` output.
    private func terminateOrphanRcloneForMountPoint(_ mountPointPath: String) {
        let trackedPIDs: Set<Int32> = lock.withLock {
            Set(mountedProcesses.values.filter(\.isRunning).map(\.processIdentifier))
        }
        guard let psRes = TailscaleDiscovery.runCLISync(
            executable: "/bin/ps",
            arguments: ["-ww", "-ax", "-o", "pid=,command="],
            timeout: 2.0,
            captureOutput: true
        ), psRes.exitCode == 0, let text = String(data: psRes.output, encoding: .utf8) else {
            return
        }
        let configPath = rcloneConfigURL.path
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2,
                  let pid = Int32(parts[0]),
                  pid > 1,
                  !trackedPIDs.contains(pid) else { continue }
            let cmd = String(parts[1])
            guard CloudDriveMountSupport.commandLineMatchesRcloneNFSMount(
                cmd,
                configPath: configPath,
                mountPointPath: mountPointPath
            ) else { continue }
            _ = kill(pid, SIGTERM)
        }
    }

    private func fetchQuotaSync(account: CloudDriveAccount) {
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else { return }
        let pass = loadExistingConfigPassphrase()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = ["about", "\(account.remoteName):", "--json", "--config", rcloneConfigURL.path, "--ask-password=false", "--timeout", "15s"]
        proc.standardInput = FileHandle.nullDevice
        proc.environment = rcloneEnvironment(passphrase: pass, remoteName: account.remoteName)
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch { return }
        guard sem.wait(timeout: .now() + 15) == .success, proc.terminationStatus == 0 else {
            Self.terminateProcessCleanly(proc, graceSeconds: 1.0)
            return
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        try? pipe.fileHandleForReading.close()
        if let q = CloudDriveMountSupport.parseQuotaJSON(data) {
            DispatchQueue.main.async {
                self.quotas[account.id] = q
            }
        }
    }

    @discardableResult
    private func deleteRemoteFromConfigSync(rcloneBin: String, remoteName: String, passphrase: String?) -> Bool {
        guard CloudDriveMountSupport.isValidRemoteName(remoteName),
              FileManager.default.fileExists(atPath: rcloneConfigURL.path) else { return true }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = ["config", "delete", remoteName, "--config", rcloneConfigURL.path, "--ask-password=false"]
        proc.standardInput = FileHandle.nullDevice
        proc.environment = rcloneEnvironment(passphrase: passphrase)
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        guard (try? proc.run()) != nil,
              sem.wait(timeout: .now() + 5) == .success else {
            Self.terminateProcessCleanly(proc, graceSeconds: 1.0)
            return false
        }
        return proc.terminationStatus == 0
    }

    // MARK: - Keychain-Encrypted rclone.conf & Per-Remote Secret Helpers

    /// Obscures a plaintext password via `rclone obscure -` over stdin pipe (NEVER via `argv`).
    private func obscurePasswordSync(rcloneBin: String, plaintext: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = ["obscure", "-"]
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch { return nil }
        if let data = "\(plaintext)\n".data(using: .utf8) {
            inPipe.fileHandleForWriting.write(data)
        }
        try? inPipe.fileHandleForWriting.close()
        guard sem.wait(timeout: .now() + 5.0) == .success, proc.terminationStatus == 0 else {
            Self.terminateProcessCleanly(proc, graceSeconds: 1.0)
            return nil
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        try? outPipe.fileHandleForReading.close()
        let obscured = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return obscured.isEmpty ? nil : obscured
    }

    private func rcloneEnvironment(passphrase: String?, remoteName: String? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("RCLONE_") }
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = existingPath.isEmpty
            ? CloudDriveMountSupport.safeCLIPath
            : "\(CloudDriveMountSupport.safeCLIPath):\(existingPath)"
        if let passphrase, !passphrase.isEmpty {
            env["RCLONE_CONFIG_PASS"] = passphrase
        }
        if let remoteName {
            let prefix = "RCLONE_CONFIG_\(remoteName.uppercased())_"
            if let vault = loadVault(additionalRemoteNames: [remoteName]) {
                if let secret = vault.customClientSecret(forRemote: remoteName) {
                    env["\(prefix)CLIENT_SECRET"] = secret
                }
                if let obscuredPass = vault.remoteSecret(key: "pass", forRemote: remoteName) {
                    env["\(prefix)PASS"] = obscuredPass
                }
                if let accessKey = vault.remoteSecret(key: "access_key_id", forRemote: remoteName) {
                    env["\(prefix)ACCESS_KEY_ID"] = accessKey
                }
                if let secretKey = vault.remoteSecret(key: "secret_access_key", forRemote: remoteName) {
                    env["\(prefix)SECRET_ACCESS_KEY"] = secretKey
                }
            }
        }
        return env
    }

    // MARK: - Unified Single-Item Keychain Vault (At Most 1 Prompt Per App Update)

    /// Checks whether a Keychain item exists using `kSecReturnAttributes` (NO `kSecReturnData`),
    /// which reads public metadata only and NEVER prompts the user for Keychain access.
    private func keychainItemExistsWithoutPrompt(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private func readRawKeychainData(account: String) -> KeychainReadOutcome<Data> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound {
            return .notFound
        }
        guard status == errSecSuccess else {
            return .accessDenied(status)
        }
        guard let data = out as? Data else {
            return .corrupt
        }
        return .found(data)
    }

    private func readLegacyKeychainString(account: String) -> KeychainReadOutcome<String> {
        switch readRawKeychainData(account: account) {
        case .found(let data):
            guard let str = String(data: data, encoding: .utf8), !str.isEmpty else {
                return .corrupt
            }
            return .found(str)
        case .notFound:
            return .notFound
        case .accessDenied(let status):
            return .accessDenied(status)
        case .corrupt:
            return .corrupt
        }
    }

    private func deleteKeychainAccount(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func writeVaultToKeychainRaw(_ vault: CloudDriveSecretVault) -> Bool {
        guard let data = vault.encode() else { return false }
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.vaultKeychainAccount,
        ]
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.keychainService,
                kSecAttrAccount as String: Self.vaultKeychainAccount,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                kSecValueData as String: data,
            ]
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    /// Discovers any remaining legacy split Keychain accounts via prompt-free attribute checks ONLY.
    private func existingLegacyAccounts(additionalRemoteNames: [String]) -> (
        hasPassphrase: Bool,
        hasGlobalGoogle: Bool,
        customClientRemotes: [String],
        remoteSecretPairs: [(remote: String, key: String)]
    ) {
        let savedRemotes = lock.withLock { lockedAccounts.map(\.remoteName) }
        var seen = Set<String>()
        var allRemotes: [String] = []
        for name in savedRemotes + additionalRemoteNames where !name.isEmpty {
            if seen.insert(name).inserted {
                allRemotes.append(name)
            }
        }
        let hasPass = !skippedConflictingLegacyAccounts.contains(Self.legacyPassphraseAccount)
            && keychainItemExistsWithoutPrompt(account: Self.legacyPassphraseAccount)
        let hasGlobal = !skippedConflictingLegacyAccounts.contains(Self.legacyGlobalGoogleSecretAccount)
            && keychainItemExistsWithoutPrompt(account: Self.legacyGlobalGoogleSecretAccount)
        var customRemotes: [String] = []
        var secretPairs: [(remote: String, key: String)] = []
        for remote in allRemotes {
            let clientAcct = "client-secret-\(remote)"
            if !skippedConflictingLegacyAccounts.contains(clientAcct)
                && keychainItemExistsWithoutPrompt(account: clientAcct) {
                customRemotes.append(remote)
            }
            for key in Self.legacyRemoteSecretKeys {
                let secretAcct = "remote-\(remote)-\(key)"
                if !skippedConflictingLegacyAccounts.contains(secretAcct)
                    && keychainItemExistsWithoutPrompt(account: secretAcct) {
                    secretPairs.append((remote: remote, key: key))
                }
            }
        }
        return (hasPass, hasGlobal, customRemotes, secretPairs)
    }

    private func loadVaultOnQueue(additionalRemoteNames: [String] = []) -> KeychainReadOutcome<CloudDriveSecretVault> {
        let legacy = existingLegacyAccounts(additionalRemoteNames: additionalRemoteNames)
        let anyLegacyExists = legacy.hasPassphrase
            || legacy.hasGlobalGoogle
            || !legacy.customClientRemotes.isEmpty
            || !legacy.remoteSecretPairs.isEmpty

        if let cached = cachedVault, !anyLegacyExists {
            return .found(cached)
        }

        var baseVault: CloudDriveSecretVault
        let hadExistingVault: Bool
        if let cached = cachedVault {
            baseVault = cached
            hadExistingVault = true
        } else {
            switch readRawKeychainData(account: Self.vaultKeychainAccount) {
            case .found(let data):
                guard let decoded = CloudDriveSecretVault.decode(data) else {
                    return .corrupt
                }
                baseVault = decoded
                hadExistingVault = true
            case .notFound:
                baseVault = CloudDriveSecretVault()
                hadExistingVault = false
            case .accessDenied(let status):
                // Fail closed: never overwrite or replace a vault when Keychain access is denied/cancelled.
                return .accessDenied(status)
            case .corrupt:
                return .corrupt
            }
        }

        if anyLegacyExists {
            var legacyVault = CloudDriveSecretVault()

            if legacy.hasPassphrase {
                switch readLegacyKeychainString(account: Self.legacyPassphraseAccount) {
                case .found(let val):
                    legacyVault.configPassphrase = val
                case .accessDenied(let status):
                    return .accessDenied(status)
                case .corrupt:
                    // Fail closed: never ignore a corrupt legacy passphrase and risk generating a replacement.
                    return .corrupt
                case .notFound:
                    break
                }
            }
            if legacy.hasGlobalGoogle {
                switch readLegacyKeychainString(account: Self.legacyGlobalGoogleSecretAccount) {
                case .found(let val):
                    legacyVault.globalGoogleClientSecret = val
                case .accessDenied(let status):
                    return .accessDenied(status)
                case .corrupt:
                    return .corrupt
                case .notFound:
                    break
                }
            }
            for remote in legacy.customClientRemotes {
                let acct = "client-secret-\(remote)"
                switch readLegacyKeychainString(account: acct) {
                case .found(let val):
                    legacyVault.setCustomClientSecret(val, forRemote: remote)
                case .accessDenied(let status):
                    return .accessDenied(status)
                case .corrupt:
                    return .corrupt
                case .notFound:
                    break
                }
            }
            for pair in legacy.remoteSecretPairs {
                let acct = "remote-\(pair.remote)-\(pair.key)"
                switch readLegacyKeychainString(account: acct) {
                case .found(let val):
                    legacyVault.setRemoteSecret(val, key: pair.key, forRemote: pair.remote)
                case .accessDenied(let status):
                    return .accessDenied(status)
                case .corrupt:
                    return .corrupt
                case .notFound:
                    break
                }
            }

            let mergedChanges = baseVault.mergeMissing(from: legacyVault)
            if !baseVault.isEmpty && (!hadExistingVault || mergedChanges) {
                guard writeVaultToKeychainRaw(baseVault),
                      case .found(let readBackData) = readRawKeychainData(account: Self.vaultKeychainAccount),
                      CloudDriveSecretVault.decode(readBackData) == baseVault else {
                    // Fail closed: keep all legacy items untouched if unified vault write or read-back verification fails.
                    return .accessDenied(errSecIO)
                }
            }
            // Delete ONLY legacy accounts whose exact values are verified present in `baseVault`
            // (never deleting a legacy item whose value conflicts with an existing vault value).
            if !baseVault.isEmpty {
                let safeToDelete = Set(baseVault.deletableLegacyAccounts(
                    from: legacyVault,
                    passphraseAccount: Self.legacyPassphraseAccount,
                    globalGoogleAccount: Self.legacyGlobalGoogleSecretAccount
                ))
                for acct in safeToDelete {
                    deleteKeychainAccount(acct)
                }
                // Record any intentionally preserved conflicting legacy accounts so they are not re-read in this session.
                var inspectedAccounts: [String] = []
                if legacy.hasPassphrase { inspectedAccounts.append(Self.legacyPassphraseAccount) }
                if legacy.hasGlobalGoogle { inspectedAccounts.append(Self.legacyGlobalGoogleSecretAccount) }
                for remote in legacy.customClientRemotes { inspectedAccounts.append("client-secret-\(remote)") }
                for pair in legacy.remoteSecretPairs { inspectedAccounts.append("remote-\(pair.remote)-\(pair.key)") }
                for acct in inspectedAccounts where !safeToDelete.contains(acct) {
                    skippedConflictingLegacyAccounts.insert(acct)
                }
            }
            if baseVault.globalGoogleClientSecret != nil {
                UserDefaults.standard.set(true, forKey: DefaultsKey.cloudDriveHasGoogleClientSecret)
            }
            cachedVault = baseVault
            return .found(baseVault)
        }

        if hadExistingVault {
            cachedVault = baseVault
            return .found(baseVault)
        }
        return .notFound
    }

    private func loadVault(additionalRemoteNames: [String] = []) -> CloudDriveSecretVault? {
        vaultQueue.sync {
            if case .found(let vault) = loadVaultOnQueue(additionalRemoteNames: additionalRemoteNames) {
                return vault
            }
            return nil
        }
    }

    private func mutateVault(
        additionalRemoteNames: [String] = [],
        _ mutate: (inout CloudDriveSecretVault) -> Void
    ) -> Bool {
        vaultQueue.sync {
            var vault: CloudDriveSecretVault
            let wasNotFound: Bool
            switch loadVaultOnQueue(additionalRemoteNames: additionalRemoteNames) {
            case .found(let existing):
                vault = existing
                wasNotFound = false
            case .notFound:
                vault = CloudDriveSecretVault()
                wasNotFound = true
            case .accessDenied, .corrupt:
                // Fail closed: never clobber an existing locked or unreadable vault.
                return false
            }
            mutate(&vault)
            if wasNotFound && vault.isEmpty {
                // Do not create an empty Keychain item when deleting from a non-existent vault.
                UserDefaults.standard.set(false, forKey: DefaultsKey.cloudDriveHasGoogleClientSecret)
                return true
            }
            guard writeVaultToKeychainRaw(vault) else { return false }
            cachedVault = vault
            UserDefaults.standard.set(
                !(vault.globalGoogleClientSecret?.isEmpty ?? true),
                forKey: DefaultsKey.cloudDriveHasGoogleClientSecret
            )
            return true
        }
    }

    private func saveRemoteSecret(_ value: String, key: String, forRemote remoteName: String) -> Bool {
        mutateVault(additionalRemoteNames: [remoteName]) { vault in
            vault.setRemoteSecret(value, key: key, forRemote: remoteName)
        }
    }

    private func loadRemoteSecret(key: String, forRemote remoteName: String) -> String? {
        loadVault(additionalRemoteNames: [remoteName])?.remoteSecret(key: key, forRemote: remoteName)
    }

    private func deleteAllRemoteSecrets(forRemote remoteName: String) {
        let updated = mutateVault(additionalRemoteNames: [remoteName]) { vault in
            vault.removeAllSecrets(forRemote: remoteName)
        }
        guard updated else { return }
        // Clean up any residual legacy split accounts ONLY after verified vault update.
        deleteKeychainAccount("client-secret-\(remoteName)")
        for key in Self.legacyRemoteSecretKeys {
            deleteKeychainAccount("remote-\(remoteName)-\(key)")
        }
    }

    private func saveGlobalGoogleClientSecret(_ secret: String) -> Bool {
        mutateVault { vault in
            vault.globalGoogleClientSecret = secret
        }
    }

    private func loadGlobalGoogleClientSecret() -> String? {
        guard let str = loadVault()?.globalGoogleClientSecret, !str.isEmpty else { return nil }
        return str
    }

    private func deleteGlobalGoogleClientSecret() {
        let updated = mutateVault { vault in
            vault.globalGoogleClientSecret = nil
        }
        if updated {
            deleteKeychainAccount(Self.legacyGlobalGoogleSecretAccount)
            UserDefaults.standard.set(false, forKey: DefaultsKey.cloudDriveHasGoogleClientSecret)
        }
    }

    private func saveCustomClientSecret(_ secret: String, forRemote remoteName: String) -> Bool {
        mutateVault(additionalRemoteNames: [remoteName]) { vault in
            vault.setCustomClientSecret(secret, forRemote: remoteName)
        }
    }

    private func loadCustomClientSecret(forRemote remoteName: String) -> String? {
        loadVault(additionalRemoteNames: [remoteName])?.customClientSecret(forRemote: remoteName)
    }

    private func deleteCustomClientSecret(forRemote remoteName: String) {
        let updated = mutateVault(additionalRemoteNames: [remoteName]) { vault in
            vault.setCustomClientSecret(nil, forRemote: remoteName)
        }
        guard updated else { return }
        deleteKeychainAccount("client-secret-\(remoteName)")
    }

    private func checkConfigEncryptedSync(rcloneBin: String, passphrase: String) -> Bool {
        let checkProc = Process()
        checkProc.executableURL = URL(fileURLWithPath: rcloneBin)
        checkProc.arguments = ["config", "encryption", "check", "--config", rcloneConfigURL.path, "--ask-password=false"]
        checkProc.standardInput = FileHandle.nullDevice
        checkProc.environment = rcloneEnvironment(passphrase: passphrase)
        checkProc.standardOutput = FileHandle.nullDevice
        checkProc.standardError = FileHandle.nullDevice
        let checkSem = DispatchSemaphore(value: 0)
        checkProc.terminationHandler = { _ in checkSem.signal() }
        guard (try? checkProc.run()) != nil,
              checkSem.wait(timeout: .now() + 5) == .success else {
            Self.terminateProcessCleanly(checkProc, graceSeconds: 1.0)
            return false
        }
        return checkProc.terminationStatus == 0
    }

    private func ensureConfigEncryptedSync(rcloneBin: String, passphrase: String) -> Bool {
        guard FileManager.default.fileExists(atPath: rcloneConfigURL.path) else { return false }
        if checkConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: passphrase) {
            return true
        }

        let encProc = Process()
        encProc.executableURL = URL(fileURLWithPath: rcloneBin)
        encProc.arguments = [
            "config", "encryption", "set",
            "--config", rcloneConfigURL.path,
            "--password-command", "/usr/bin/printenv RCLONE_CONFIG_PASS",
        ]
        encProc.standardInput = FileHandle.nullDevice
        encProc.environment = rcloneEnvironment(passphrase: passphrase)
        encProc.standardOutput = FileHandle.nullDevice
        encProc.standardError = FileHandle.nullDevice
        let encSem = DispatchSemaphore(value: 0)
        encProc.terminationHandler = { _ in encSem.signal() }
        guard (try? encProc.run()) != nil,
              encSem.wait(timeout: .now() + 10) == .success else {
            Self.terminateProcessCleanly(encProc, graceSeconds: 1.0)
            return false
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: rcloneConfigURL.path)
        guard encProc.terminationStatus == 0 else { return false }
        return checkConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: passphrase)
    }

    private func loadExistingConfigPassphrase() -> String? {
        guard let str = loadVault()?.configPassphrase, !str.isEmpty else { return nil }
        return str
    }

    private func loadOrCreateConfigPassphrase() -> String? {
        vaultQueue.sync {
            var vault: CloudDriveSecretVault
            switch loadVaultOnQueue() {
            case .found(let existing):
                if let pass = existing.configPassphrase, !pass.isEmpty {
                    return pass
                }
                vault = existing
            case .notFound:
                vault = CloudDriveSecretVault()
            case .accessDenied, .corrupt:
                // Fail closed: never generate a replacement passphrase when the existing vault is locked.
                return nil
            }
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                return nil
            }
            let generated = Data(bytes)
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            vault.configPassphrase = generated
            guard writeVaultToKeychainRaw(vault) else {
                return nil
            }
            cachedVault = vault
            return generated
        }
    }

    // MARK: - Filesystem & State Helpers

    private func ensureConfigDirectoryExists() {
        try? FileManager.default.createDirectory(
            at: configDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func ensureMountsRootExists() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: mountsRootDirectory.path) {
            try? fm.createDirectory(at: mountsRootDirectory, withIntermediateDirectories: true)
        }
        let noIndex = mountsRootDirectory.appendingPathComponent(".metadata_never_index")
        if !fm.fileExists(atPath: noIndex.path) {
            fm.createFile(atPath: noIndex.path, contents: Data())
        }
    }

    private static func terminateProcessCleanly(_ proc: Process, graceSeconds: TimeInterval = 2.0) {
        guard proc.isRunning else { return }
        let pid = proc.processIdentifier
        proc.terminate()
        let deadline = Date().addingTimeInterval(graceSeconds)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning && pid > 1 {
            _ = kill(pid, SIGKILL)
        }
    }

    private func setState(_ newState: CloudDriveConnectionState, for id: UUID) {
        lock.withLock {
            lockedStates[id] = newState
        }
        DispatchQueue.main.async {
            self.states[id] = newState
            if case .error = newState {
                // Never leave a stale blue "Mounted" banner contradicting a newly surfaced error.
                self.statusMessage = nil
                self.lastMountedURL = nil
            }
        }
    }

    private func loadSavedAccounts() {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.cloudDriveAccounts),
              let decoded = try? JSONDecoder().decode([CloudDriveAccount].self, from: data) else {
            return
        }
        accounts = decoded
        lock.withLock { lockedAccounts = decoded }
    }

    private func persistAccounts() {
        let snapshot = accounts
        lock.withLock { lockedAccounts = snapshot }
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.cloudDriveAccounts)
        }
    }
}
