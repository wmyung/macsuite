// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CSystemBridge
import Darwin
import Foundation
import Security

/// RaiDrive-style Multi-Account Google Drive local mount service using macOS native NFS
/// (`rclone nfsmount` — zero macFUSE kext, zero sudo, Apple Silicon native) with isolated
/// Keychain-encrypted `rclone.conf`, stale-mount recovery via `getfsstat`, and live quota reporting.
final class CloudDriveMountService: ObservableObject {
    static let shared = CloudDriveMountService()

    @Published private(set) var rclonePath: String?
    @Published private(set) var accounts: [CloudDriveAccount] = []
    @Published private(set) var states: [UUID: CloudDriveConnectionState] = [:]
    @Published private(set) var quotas: [UUID: CloudDriveQuota] = [:]
    @Published private(set) var isAuthorizing: Bool = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.cloud-drive.work", qos: .userInitiated)
    private let lock = NSLock()
    private var mountedProcesses: [UUID: Process] = [:]
    private var lockedStates: [UUID: CloudDriveConnectionState] = [:]
    private var lockedAccounts: [CloudDriveAccount] = []
    private var activeAuthProcess: Process?
    private var authCancelled: Bool = false
    private var isStarted: Bool = false

    private static let keychainService = "com.wmyung.macsuite.cloud-drive"
    private static let keychainAccount = "rclone-config-passphrase"

    var mountsRootDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(CloudDriveMountSupport.defaultMountsFolderName, isDirectory: true)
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

    private init() {
        loadSavedAccounts()
        rclonePath = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory)
    }

    private var managedBinDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        refreshEnvironment()
        let saved = accounts
        workQueue.async { [weak self] in
            guard let self else { return }
            self.cleanupOrphanedMountsSync()
            for acc in saved where acc.autoMount {
                self.mountSync(account: acc)
            }
        }
    }

    func stop() {
        isStarted = false
        cancelAuthorization()
        unmountAllSynchronously(timeoutSeconds: 6.0)
    }

    func refreshEnvironment() {
        let found = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory)
        if rclonePath != found {
            rclonePath = found
        }
    }

    func openMountsRootInFinder() {
        ensureMountsRootExists()
        NSWorkspace.shared.open(mountsRootDirectory)
    }

    func openAccountInFinder(_ account: CloudDriveAccount) {
        guard let mp = CloudDriveMountSupport.mountPointURL(
            forFolderName: account.mountFolderName,
            baseDirectory: mountsRootDirectory
        ) else { return }
        NSWorkspace.shared.open(mp)
    }

    // MARK: - Add Google Drive Account (Serialized Browser OAuth)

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
        guard let rcloneBin = rclonePath else {
            errorMessage = isKo
                ? "rclone이 설치되어 있지 않습니다. 터미널에서 `brew install rclone`을 실행한 뒤 다시 시도해 주세요."
                : "rclone is not installed. Run `brew install rclone` and try again."
            return
        }
        guard !isAuthorizing else {
            errorMessage = isKo
                ? "이미 다른 Google 계정 로그인이 진행 중입니다."
                : "Another Google sign-in is already in progress."
            return
        }

        let cleanDisplay = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDisplay = cleanDisplay.isEmpty ? (isKo ? "Google Drive" : "Google Drive") : cleanDisplay
        let existingNames = Set(accounts.map(\.mountFolderName))
        let folderName = CloudDriveMountSupport.uniqueMountFolderName(finalDisplay, existingNames: existingNames)
        let accountID = UUID()
        let remoteName = CloudDriveMountSupport.makeRemoteName(id: accountID)
        let cleanTeamID = CloudDriveMountSupport.sanitizeTeamDriveID(teamDriveID)

        isAuthorizing = true
        errorMessage = nil
        statusMessage = isKo
            ? "브라우저가 열리면 Google 계정 로그인과 권한 허용을 완료해 주세요…"
            : "Complete Google sign-in and consent in your browser…"

        workQueue.async { [weak self] in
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
                customClientID: customClientID
            ) else {
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.errorMessage = isKo ? "유효하지 않은 계정 이름입니다." : "Invalid account parameters."
                }
                return
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: rcloneBin)
            proc.arguments = args
            if let secret = customClientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
                // Persist optional custom client_secret in Keychain so subsequent nfsmount / about token refreshes succeed.
                self.saveCustomClientSecret(secret, forRemote: remoteName)
            }
            var env = self.rcloneEnvironment(passphrase: configPass, remoteName: remoteName)
            if let secret = customClientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
                // Pass custom client_secret strictly via environment variable, never argv.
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
                Self.terminateProcessCleanly(proc)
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
                // Clean up any partial remote entry if cancelled mid-way.
                self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: configPass)
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = isKo ? "Google 계정 추가를 취소했습니다." : "Google account sign-in cancelled."
                }
                return
            }

            guard proc.terminationStatus == 0 else {
                let safeErr = CloudDriveMountSupport.redactSecrets(from: rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
                let shortErr = safeErr.split(whereSeparator: \.isNewline).last.map(String.init) ?? "exit \(proc.terminationStatus)"
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    self.errorMessage = isKo
                        ? "Google 로그인에 실패했습니다: \(shortErr)"
                        : "Google sign-in failed: \(shortErr)"
                }
                return
            }

            // Harden permissions (0600) and verify config encryption with Keychain passphrase.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.rcloneConfigURL.path)
            guard self.ensureConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: configPass) else {
                let deletedWithPass = self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: configPass)
                let deletedPlain = deletedWithPass ? true : self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: remoteName, passphrase: nil)
                var cleanedUp = deletedWithPass || deletedPlain
                if !cleanedUp && self.lock.withLock({ self.lockedAccounts.isEmpty }) {
                    // No other accounts exist; remove the unencrypted config file directly so tokens never remain.
                    cleanedUp = (try? FileManager.default.removeItem(at: self.rcloneConfigURL)) != nil
                }
                DispatchQueue.main.async {
                    self.isAuthorizing = false
                    self.statusMessage = nil
                    if cleanedUp {
                        self.errorMessage = isKo
                            ? "rclone 설정 파일 Keychain 암호화에 실패해 계정 추가를 중단하고 임시 인증 정보를 정리했습니다."
                            : "Failed to encrypt rclone config with Keychain passphrase; aborted and cleaned up credentials."
                    } else {
                        self.errorMessage = isKo
                            ? "rclone 설정 파일 Keychain 암호화 및 임시 원격 정리에 실패했습니다. 설정 폴더(\(self.rcloneConfigURL.path))를 확인해 주세요."
                            : "Failed to encrypt rclone config and could not confirm cleanup; inspect \(self.rcloneConfigURL.path)."
                    }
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
                self.isAuthorizing = false
                self.statusMessage = isKo
                    ? "‘\(finalDisplay)’ 계정이 추가되었습니다. 드라이브를 마운트합니다…"
                    : "Added ‘\(finalDisplay)’. Mounting drive…"
            }

            self.mountSync(account: newAccount)
        }
    }

    func cancelAuthorization() {
        let proc: Process? = lock.withLock {
            authCancelled = true
            return activeAuthProcess
        }
        if let proc {
            Self.terminateProcessCleanly(proc)
        }
    }

    // MARK: - Mount / Unmount / Remove

    func mount(accountID: UUID) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        errorMessage = nil
        workQueue.async { [weak self] in
            self?.mountSync(account: acc)
        }
    }

    func unmount(accountID: UUID) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        workQueue.async { [weak self] in
            self?.unmountSync(account: acc)
        }
    }

    func updateAccount(_ updated: CloudDriveAccount) {
        guard let idx = accounts.firstIndex(where: { $0.id == updated.id }) else { return }
        let wasMounted = states[updated.id]?.isMounted == true
        let oldAcc = accounts[idx]
        accounts[idx] = updated
        persistAccounts()
        if wasMounted {
            workQueue.async { [weak self] in
                guard let self else { return }
                self.unmountSync(account: oldAcc)
                self.mountSync(account: updated)
            }
        }
    }

    func removeAccount(accountID: UUID) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        accounts.removeAll { $0.id == accountID }
        states.removeValue(forKey: accountID)
        quotas.removeValue(forKey: accountID)
        persistAccounts()

        workQueue.async { [weak self] in
            guard let self else { return }
            self.unmountSync(account: acc)
            if let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: self.managedBinDirectory) {
                let pass = self.loadExistingConfigPassphrase()
                self.deleteRemoteFromConfigSync(rcloneBin: rcloneBin, remoteName: acc.remoteName, passphrase: pass)
            }
            self.deleteCustomClientSecret(forRemote: acc.remoteName)
            if let mp = CloudDriveMountSupport.mountPointURL(
                forFolderName: acc.mountFolderName,
                baseDirectory: self.mountsRootDirectory
            ) {
                // Use POSIX rmdir so non-empty folders containing user files are NEVER deleted.
                if !self.isPathNFSMounted(mp.path) {
                    _ = Darwin.rmdir(mp.path)
                }
            }
        }
    }

    func refreshQuota(accountID: UUID) {
        guard let acc = accounts.first(where: { $0.id == accountID }) else { return }
        workQueue.async { [weak self] in
            self?.fetchQuotaSync(account: acc)
        }
    }

    // MARK: - Synchronous Worker Internals (workQueue only)

    private func mountSync(account: CloudDriveAccount) {
        let isKo = L10n.shared.language == .ko
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else {
            setState(.error(isKo ? "rclone을 찾을 수 없습니다." : "rclone binary not found."), for: account.id)
            return
        }
        let alreadyRunning = lock.withLock { mountedProcesses[account.id]?.isRunning == true }
        if alreadyRunning { return }

        ensureMountsRootExists()
        guard let mountPoint = CloudDriveMountSupport.mountPointURL(
            forFolderName: account.mountFolderName,
            baseDirectory: mountsRootDirectory
        ) else {
            setState(.error(isKo ? "유효하지 않은 마운트 경로입니다." : "Invalid mountpoint path."), for: account.id)
            return
        }

        setState(.connecting, for: account.id)

        // If a stale mount is sitting on this mountpoint, unmount it cleanly first.
        if isPathNFSMounted(mountPoint.path) {
            unmountPathSync(mountPoint.path)
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: mountPoint.path, isDirectory: &isDir) {
            guard isDir.boolValue else {
                setState(.error(isKo ? "동일한 이름의 파일이 마운트 경로에 있습니다." : "A non-directory file exists at the mount path."), for: account.id)
                return
            }
        } else {
            do {
                try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            } catch {
                setState(.error(error.localizedDescription), for: account.id)
                return
            }
        }

        let cacheDir = vfsCacheRootDirectory.appendingPathComponent(account.remoteName, isDirectory: true)
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        guard let args = CloudDriveMountSupport.nfsmountArguments(
            configPath: rcloneConfigURL.path,
            remoteName: account.remoteName,
            mountPoint: mountPoint,
            cacheDir: cacheDir,
            readOnly: account.readOnly,
            cacheMode: account.cacheMode,
            sharedWithMe: account.sharedWithMe,
            teamDriveID: account.teamDriveID
        ) else {
            setState(.error(isKo ? "마운트 인자 생성에 실패했습니다." : "Invalid mount arguments."), for: account.id)
            return
        }

        let pass = loadExistingConfigPassphrase()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = args
        proc.environment = rcloneEnvironment(passphrase: pass, remoteName: account.remoteName)
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        // Continuously drain stderr into a bounded 8 KiB tail buffer so a long-running rclone
        // mount can never fill the 64 KiB pipe buffer and stall Finder / the NFS server.
        let errBufLock = NSLock()
        var errTail = Data()
        let maxErrBytes = 8192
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
            }
        }

        proc.terminationHandler = { [weak self] finished in
            errPipe.fileHandleForReading.readabilityHandler = nil
            let finalChunk = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
            try? errPipe.fileHandleForReading.close()
            let rawErr: String = errBufLock.withLock {
                if !finalChunk.isEmpty {
                    errTail.append(finalChunk)
                    if errTail.count > maxErrBytes {
                        errTail.removeFirst(errTail.count - maxErrBytes)
                    }
                }
                return String(data: errTail, encoding: .utf8) ?? ""
            }
            guard let self else { return }
            let wasTracked: Bool = self.lock.withLock {
                if self.mountedProcesses[account.id] === finished {
                    self.mountedProcesses.removeValue(forKey: account.id)
                    return true
                }
                return false
            }
            guard wasTracked else { return }
            if finished.terminationStatus == 0 {
                self.setState(.disconnected, for: account.id)
            } else {
                let safe = CloudDriveMountSupport.redactSecrets(from: rawErr)
                    .split(whereSeparator: \.isNewline).last.map(String.init)
                    ?? (isKo ? "연결이 끊어졌습니다 (코드 \(finished.terminationStatus))" : "Disconnected (exit \(finished.terminationStatus))")
                self.setState(.error(safe), for: account.id)
            }
        }

        do {
            try proc.run()
        } catch {
            errPipe.fileHandleForReading.readabilityHandler = nil
            try? errPipe.fileHandleForReading.close()
            setState(.error(error.localizedDescription), for: account.id)
            return
        }

        lock.withLock {
            mountedProcesses[account.id] = proc
        }

        // Wait up to 12 seconds for macOS native NFS mount to come online.
        let deadline = Date().addingTimeInterval(12.0)
        var mounted = false
        while Date() < deadline {
            if !proc.isRunning { break }
            if isPathNFSMounted(mountPoint.path) {
                mounted = true
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }

        if mounted {
            setState(.connected, for: account.id)
            DispatchQueue.main.async {
                self.statusMessage = isKo
                    ? "‘\(account.displayName)’ 드라이브가 \(mountPoint.path)에 연결되었습니다."
                    : "Mounted ‘\(account.displayName)’ at \(mountPoint.path)."
            }
            fetchQuotaSync(account: account)
        } else {
            if proc.isRunning {
                Self.terminateProcessCleanly(proc)
            }
            lock.withLock {
                if mountedProcesses[account.id] === proc {
                    mountedProcesses.removeValue(forKey: account.id)
                }
            }
            let currentState = lock.withLock { lockedStates[account.id] }
            if case .error = currentState {
                // Already recorded specific error from terminationHandler
            } else {
                setState(.error(isKo ? "NFS 마운트 시간 초과 — Google 인증 또는 네트워크를 확인해 주세요." : "NFS mount timed out. Check Google authorization or network."), for: account.id)
            }
        }
    }

    private func unmountSync(account: CloudDriveAccount) {
        setState(.unmounting, for: account.id)
        let proc: Process? = lock.withLock {
            mountedProcesses.removeValue(forKey: account.id)
        }
        if let mp = CloudDriveMountSupport.mountPointURL(
            forFolderName: account.mountFolderName,
            baseDirectory: mountsRootDirectory
        ), isPathNFSMounted(mp.path) {
            unmountPathSync(mp.path)
        }
        if let proc, proc.isRunning {
            Self.terminateProcessCleanly(proc)
        }
        setState(.disconnected, for: account.id)
    }

    private func unmountAllSynchronously(timeoutSeconds: TimeInterval) {
        let sem = DispatchSemaphore(value: 0)
        workQueue.async { [weak self] in
            defer { sem.signal() }
            guard let self else { return }
            let (pairs, currentAccounts): ([(UUID, Process)], [CloudDriveAccount]) = self.lock.withLock {
                let copy = Array(self.mountedProcesses)
                self.mountedProcesses.removeAll()
                return (copy, self.lockedAccounts)
            }
            for acc in currentAccounts {
                if let mp = CloudDriveMountSupport.mountPointURL(
                    forFolderName: acc.mountFolderName,
                    baseDirectory: self.mountsRootDirectory
                ), self.isPathNFSMounted(mp.path) {
                    self.unmountPathSync(mp.path)
                }
            }
            for (_, proc) in pairs where proc.isRunning {
                Self.terminateProcessCleanly(proc)
            }
        }
        _ = sem.wait(timeout: .now() + timeoutSeconds)
    }

    /// Scans `getfsstat` on startup to clean up only MacSuite-owned orphaned NFS mounts under
    /// `~/CloudDrives/*` left behind after an abrupt crash or power loss so Finder never hangs on stale mounts.
    private func cleanupOrphanedMountsSync() {
        let rootPath = mountsRootDirectory.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let currentUID = getuid()
        let knownMountPaths: Set<String> = Set(
            lock.withLock { lockedAccounts }.compactMap { acc in
                CloudDriveMountSupport.mountPointURL(
                    forFolderName: acc.mountFolderName,
                    baseDirectory: mountsRootDirectory
                )?.resolvingSymlinksInPath().standardizedFileURL.path
            }
        )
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
            let canonicalMntOn = URL(fileURLWithPath: mntOn).resolvingSymlinksInPath().standardizedFileURL.path
            let isMacSuiteLoopbackNFS = fsType == "nfs"
                && mntFrom.hasPrefix("localhost:")
                && mntOn.hasPrefix(prefix)
                && (knownMountPaths.contains(canonicalMntOn) || mntFrom.contains("gdrive_"))
            if isMacSuiteLoopbackNFS {
                unmountPathSync(mntOn)
            }
        }
    }

    private func isPathNFSMounted(_ path: String) -> Bool {
        var st = statfs()
        guard statfs(path, &st) == 0 else { return false }
        let fsType = withUnsafePointer(to: st.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        let mntOn = withUnsafePointer(to: st.f_mntonname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        let targetCanonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let mntCanonical = URL(fileURLWithPath: mntOn).resolvingSymlinksInPath().standardizedFileURL.path
        return fsType == "nfs" && mntCanonical == targetCanonical
    }

    private func unmountPathSync(_ path: String) {
        let r1 = TailscaleDiscovery.runCLISync(executable: "/sbin/umount", arguments: [path], timeout: 3.0, captureOutput: false)
        if r1?.exitCode == 0 && !isPathNFSMounted(path) { return }
        _ = TailscaleDiscovery.runCLISync(executable: "/usr/sbin/diskutil", arguments: ["unmount", "force", path], timeout: 4.0, captureOutput: false)
    }

    private func fetchQuotaSync(account: CloudDriveAccount) {
        guard let rcloneBin = CloudDriveMountSupport.resolveRclonePath(managedBinDir: managedBinDirectory) else { return }
        let pass = loadExistingConfigPassphrase()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneBin)
        proc.arguments = ["about", "\(account.remoteName):", "--json", "--config", rcloneConfigURL.path]
        proc.environment = rcloneEnvironment(passphrase: pass, remoteName: account.remoteName)
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch { return }
        guard sem.wait(timeout: .now() + 10) == .success, proc.terminationStatus == 0 else {
            Self.terminateProcessCleanly(proc)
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
        proc.arguments = ["config", "delete", remoteName, "--config", rcloneConfigURL.path]
        proc.environment = rcloneEnvironment(passphrase: passphrase)
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        guard (try? proc.run()) != nil,
              sem.wait(timeout: .now() + 5) == .success else {
            Self.terminateProcessCleanly(proc)
            return false
        }
        return proc.terminationStatus == 0
    }

    // MARK: - Keychain-Encrypted rclone.conf Helpers

    private func rcloneEnvironment(passphrase: String?, remoteName: String? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if let passphrase, !passphrase.isEmpty {
            env["RCLONE_CONFIG_PASS"] = passphrase
        }
        if let remoteName, let secret = loadCustomClientSecret(forRemote: remoteName), !secret.isEmpty {
            env["RCLONE_CONFIG_\(remoteName.uppercased())_CLIENT_SECRET"] = secret
        }
        return env
    }

    private func saveCustomClientSecret(_ secret: String, forRemote remoteName: String) {
        let acct = "client-secret-\(remoteName)"
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: acct,
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: acct,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(secret.utf8),
        ]
        _ = SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func loadCustomClientSecret(forRemote remoteName: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: "client-secret-\(remoteName)",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    private func deleteCustomClientSecret(forRemote remoteName: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: "client-secret-\(remoteName)",
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func checkConfigEncryptedSync(rcloneBin: String, passphrase: String) -> Bool {
        let checkProc = Process()
        checkProc.executableURL = URL(fileURLWithPath: rcloneBin)
        checkProc.arguments = ["config", "encryption", "check", "--config", rcloneConfigURL.path]
        checkProc.environment = rcloneEnvironment(passphrase: passphrase)
        checkProc.standardOutput = FileHandle.nullDevice
        checkProc.standardError = FileHandle.nullDevice
        let checkSem = DispatchSemaphore(value: 0)
        checkProc.terminationHandler = { _ in checkSem.signal() }
        guard (try? checkProc.run()) != nil,
              checkSem.wait(timeout: .now() + 5) == .success else {
            Self.terminateProcessCleanly(checkProc)
            return false
        }
        return checkProc.terminationStatus == 0
    }

    private func ensureConfigEncryptedSync(rcloneBin: String, passphrase: String) -> Bool {
        guard FileManager.default.fileExists(atPath: rcloneConfigURL.path) else { return false }
        if checkConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: passphrase) {
            return true
        }

        // Encrypt using rclone's built-in --password-command reading the Keychain passphrase
        // strictly from the child process environment (zero passphrase in argv, zero PTY timing races).
        let encProc = Process()
        encProc.executableURL = URL(fileURLWithPath: rcloneBin)
        encProc.arguments = [
            "config", "encryption", "set",
            "--config", rcloneConfigURL.path,
            "--password-command", "/usr/bin/printenv RCLONE_CONFIG_PASS",
        ]
        encProc.environment = rcloneEnvironment(passphrase: passphrase)
        encProc.standardOutput = FileHandle.nullDevice
        encProc.standardError = FileHandle.nullDevice
        let encSem = DispatchSemaphore(value: 0)
        encProc.terminationHandler = { _ in encSem.signal() }
        guard (try? encProc.run()) != nil,
              encSem.wait(timeout: .now() + 10) == .success else {
            Self.terminateProcessCleanly(encProc)
            return false
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: rcloneConfigURL.path)
        guard encProc.terminationStatus == 0 else { return false }
        return checkConfigEncryptedSync(rcloneBin: rcloneBin, passphrase: passphrase)
    }

    private func loadExistingConfigPassphrase() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    private func loadOrCreateConfigPassphrase() -> String? {
        if let existing = loadExistingConfigPassphrase() {
            return existing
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
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(generated.utf8),
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecSuccess {
            return generated
        }
        if status == errSecDuplicateItem {
            // Never return an unstored generated passphrase; re-read the existing Keychain item or fail closed.
            return loadExistingConfigPassphrase()
        }
        return nil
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
        // Prevent macOS Spotlight from mass-indexing mounted Google Drives.
        let noIndex = mountsRootDirectory.appendingPathComponent(".metadata_never_index")
        if !fm.fileExists(atPath: noIndex.path) {
            fm.createFile(atPath: noIndex.path, contents: Data())
        }
    }

    private static func terminateProcessCleanly(_ proc: Process) {
        guard proc.isRunning else { return }
        let pid = proc.processIdentifier
        proc.terminate()
        let deadline = Date().addingTimeInterval(1.5)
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
