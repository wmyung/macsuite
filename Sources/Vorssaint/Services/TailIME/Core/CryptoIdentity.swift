import CryptoKit
import Darwin
import Foundation
import IOKit
import Security

/// Per-device persistent Curve25519 identity backed by macOS Keychain.
/// Derives unique per-peer 256-bit HMAC keys via ECDH + HKDF-SHA256 and a 6-digit SAS code.
public struct CryptoIdentity: Sendable {
    public static let defaultKeychainService = "com.tailime.app.identity"
    public static let macSuiteKeychainService = "com.wmyung.macsuite.tailime.identity"
    public static let defaultKeychainAccount = "curve25519-key-agreement-v1"

    private let privateKeyBytes: Data

    public let publicKeyData: Data
    public let publicKeyBase64: String
    public let deviceID: String

    public init(privateKey: Curve25519.KeyAgreement.PrivateKey) {
        self.privateKeyBytes = privateKey.rawRepresentation
        self.publicKeyData = privateKey.publicKey.rawRepresentation
        self.publicKeyBase64 = publicKeyData.base64EncodedString()
        self.deviceID = Self.computeDeviceID(publicKeyData: publicKeyData)
    }

    public enum KeychainReadOutcome: Equatable, Sendable {
        case found(Data)
        case notFound
        case accessDenied(OSStatus)
    }

    public enum IdentityLoadResult: Sendable {
        case loaded(CryptoIdentity)
        case created(CryptoIdentity)
        case keychainLocked(OSStatus)
        case saveFailed(OSStatus)

        public var identity: CryptoIdentity? {
            switch self {
            case .loaded(let id), .created(let id): return id
            case .keychainLocked, .saveFailed: return nil
            }
        }

        public var isPersistent: Bool {
            identity != nil
        }

        public var errorStatus: OSStatus? {
            switch self {
            case .loaded, .created: return nil
            case .keychainLocked(let st), .saveFailed(let st): return st
            }
        }
    }

    public static func generateEphemeral() -> CryptoIdentity {
        CryptoIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
    }

    /// Loads the persistent Curve25519 identity from Keychain without EVER overwriting an existing item
    /// if Keychain access was denied/cancelled (`errSecAuthFailed`, `errSecUserCanceled`, etc.).
    public static func loadOrCreateDetailed(
        service: String = defaultKeychainService,
        account: String = defaultKeychainAccount
    ) -> IdentityLoadResult {
        loadOrCreateWithStore(
            read: { readKeychainItemDetailed(service: service, account: account) },
            add: { addKeychainItem($0, service: service, account: account) },
            update: { updateKeychainItem($0, service: service, account: account) }
        )
    }

    /// Pure testable state machine backing `loadOrCreateDetailed`.
    public static func loadOrCreateWithStore(
        read: () -> KeychainReadOutcome,
        add: (Data) -> OSStatus,
        update: (Data) -> OSStatus
    ) -> IdentityLoadResult {
        switch read() {
        case .found(let raw):
            if let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) {
                return .loaded(CryptoIdentity(privateKey: key))
            }
            // Read succeeded with corrupted payload -> safely replace with a valid key.
            let repaired = Curve25519.KeyAgreement.PrivateKey()
            let st = update(repaired.rawRepresentation)
            return st == errSecSuccess ? .created(CryptoIdentity(privateKey: repaired)) : .saveFailed(st)

        case .notFound:
            // Only create a brand-new persistent identity when Keychain explicitly reports errSecItemNotFound.
            let fresh = Curve25519.KeyAgreement.PrivateKey()
            let st = add(fresh.rawRepresentation)
            return st == errSecSuccess ? .created(CryptoIdentity(privateKey: fresh)) : .saveFailed(st)

        case .accessDenied(let status):
            // NEVER overwrite or rotate an existing Keychain identity on ACL denial / cancel / lock!
            return .keychainLocked(status)
        }
    }

    public static func loadOrCreateFromKeychain(
        service: String = defaultKeychainService,
        account: String = defaultKeychainAccount
    ) -> CryptoIdentity? {
        loadOrCreateDetailed(service: service, account: account).identity
    }

    public enum LocalFileReadOutcome: Equatable, Sendable {
        case found(Data)
        case notFound
        case corruptOrUnsafe
    }

    private struct LocalIdentityEnvelope: Codable {
        let version: Int
        let platformUUIDHash: String
        let privateKeyBase64: String
    }

    /// Loads or creates MacSuite's TailIME identity using a machine-bound owner-only (`0600`)
    /// local key file first so macOS updates/re-signing never trigger recurring Keychain ACL lockouts.
    /// Existing MacSuite Keychain keys are transparently migrated to the local file on first read
    /// to preserve every existing Tailscale pairing.
    public static func loadOrCreateMacSuiteIdentity(
        service: String = macSuiteKeychainService,
        account: String = defaultKeychainAccount,
        fileURL: URL? = nil
    ) -> IdentityLoadResult {
        let targetURL = fileURL ?? macSuiteIdentityFileURL()
        let dirURL = targetURL.deletingLastPathComponent()
        let platformHash = currentPlatformUUIDHash()
        return withIdentityFileLock(in: dirURL) {
            loadOrCreateMacSuiteIdentityWithStore(
                readLocal: {
                    guard let platformHash else {
                        var st = stat()
                        return Darwin.lstat(targetURL.path, &st) == 0 ? .corruptOrUnsafe : .notFound
                    }
                    return readLocalIdentityFile(at: targetURL, expectedPlatformUUIDHash: platformHash)
                },
                writeLocal: { raw in
                    guard let platformHash else { return false }
                    return writeLocalIdentityFile(raw, to: targetURL, platformUUIDHash: platformHash)
                },
                readKeychain: { readKeychainItemDetailed(service: service, account: account) },
                addKeychain: { addKeychainItem($0, service: service, account: account) },
                updateKeychain: { updateKeychainItem($0, service: service, account: account) }
            )
        } ?? .saveFailed(errSecIO)
    }

    /// Pure testable state machine backing `loadOrCreateMacSuiteIdentity`.
    public static func loadOrCreateMacSuiteIdentityWithStore(
        readLocal: () -> LocalFileReadOutcome,
        writeLocal: (Data) -> Bool,
        readKeychain: () -> KeychainReadOutcome,
        addKeychain: (Data) -> OSStatus,
        updateKeychain: (Data) -> OSStatus
    ) -> IdentityLoadResult {
        // 1. Machine-bound local 0600 key file: zero Keychain prompts once present.
        let localOutcome = readLocal()
        switch localOutcome {
        case .found(let raw):
            if let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) {
                return .loaded(CryptoIdentity(privateKey: key))
            }
            // Corrupted key bytes inside an existing file: never silently rotate below.
        case .notFound, .corruptOrUnsafe:
            break
        }
        let localFileDamaged: Bool = {
            if case .notFound = localOutcome { return false }
            return true
        }()

        // 2. Fall back to existing MacSuite Keychain item (for seamless migration or rescue).
        switch readKeychain() {
        case .found(let raw):
            if let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) {
                // Mirror into local 0600 file so future launches never prompt Keychain again.
                _ = writeLocal(raw)
                return .loaded(CryptoIdentity(privateKey: key))
            }
            if localFileDamaged {
                return .saveFailed(errSecDecode)
            }
            let repaired = Curve25519.KeyAgreement.PrivateKey()
            if writeLocal(repaired.rawRepresentation) {
                _ = updateKeychain(repaired.rawRepresentation)
                return .created(CryptoIdentity(privateKey: repaired))
            }
            let st = updateKeychain(repaired.rawRepresentation)
            return st == errSecSuccess ? .created(CryptoIdentity(privateKey: repaired)) : .saveFailed(st)

        case .notFound:
            // NEVER silently overwrite a damaged/unsafe/mismatched local identity file with a new key!
            // Surface an error so the user explicitly confirms recovery instead of silently losing pairings.
            if localFileDamaged {
                return .saveFailed(errSecDecode)
            }
            let fresh = Curve25519.KeyAgreement.PrivateKey()
            if writeLocal(fresh.rawRepresentation) {
                return .created(CryptoIdentity(privateKey: fresh))
            }
            let st = addKeychain(fresh.rawRepresentation)
            return st == errSecSuccess ? .created(CryptoIdentity(privateKey: fresh)) : .saveFailed(st)

        case .accessDenied(let status):
            // NEVER silently overwrite an existing locked Keychain item (preserves pairings).
            return .keychainLocked(status)
        }
    }

    /// Explicit user-confirmed recovery when an old Keychain ACL is permanently locked or a local
    /// key file is damaged: generates, saves, and verifies a fresh machine-bound `0600` local key
    /// FIRST, and only removes MacSuite's stale Keychain entry after verified persistence succeeds.
    public static func resetToFreshLocalIdentity(
        service: String = macSuiteKeychainService,
        account: String = defaultKeychainAccount,
        fileURL: URL? = nil
    ) -> IdentityLoadResult {
        let targetURL = fileURL ?? macSuiteIdentityFileURL()
        let dirURL = targetURL.deletingLastPathComponent()
        guard let platformHash = currentPlatformUUIDHash() else {
            return .saveFailed(errSecIO)
        }
        return withIdentityFileLock(in: dirURL) {
            let fresh = Curve25519.KeyAgreement.PrivateKey()
            guard writeLocalIdentityFile(fresh.rawRepresentation, to: targetURL, platformUUIDHash: platformHash),
                  readLocalIdentityFile(at: targetURL, expectedPlatformUUIDHash: platformHash) == .found(fresh.rawRepresentation) else {
                return .saveFailed(errSecIO)
            }
            let deleteQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            _ = SecItemDelete(deleteQuery as CFDictionary)
            return .created(CryptoIdentity(privateKey: fresh))
        } ?? .saveFailed(errSecIO)
    }

    /// Reads an existing standalone TailIME Keychain identity (read-only, never mutates it)
    /// and copies it into MacSuite’s machine-bound local identity file (and Keychain best-effort).
    /// Never overwrites an existing MacSuite identity unless `overwriteExisting` is explicitly `true`.
    public static func importLegacyTailIMEIdentity(
        targetService: String = macSuiteKeychainService,
        account: String = defaultKeychainAccount,
        overwriteExisting: Bool = false
    ) -> IdentityLoadResult {
        let fileURL = macSuiteIdentityFileURL()
        let dirURL = fileURL.deletingLastPathComponent()
        let platformHash = currentPlatformUUIDHash()
        return withIdentityFileLock(in: dirURL) {
            switch readKeychainItemDetailed(service: defaultKeychainService, account: account) {
            case .found(let raw):
                guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) else {
                    return .saveFailed(errSecDecode)
                }
                let identity = CryptoIdentity(privateKey: key)
                if !overwriteExisting {
                    if let platformHash,
                       case .found(let localRaw) = readLocalIdentityFile(at: fileURL, expectedPlatformUUIDHash: platformHash) {
                        if localRaw == raw { return .loaded(identity) }
                        return .saveFailed(errSecDuplicateItem)
                    }
                    switch readKeychainItemDetailed(service: targetService, account: account) {
                    case .found(let existingRaw) where existingRaw != raw:
                        return .saveFailed(errSecDuplicateItem)
                    case .accessDenied(let st):
                        return .keychainLocked(st)
                    case .found, .notFound:
                        break
                    }
                }
                if let platformHash, writeLocalIdentityFile(raw, to: fileURL, platformUUIDHash: platformHash) {
                    // Best-effort remove/update MacSuite Keychain copy so stale ACL never lingers.
                    let kcStatus = updateKeychainItem(raw, service: targetService, account: account)
                    if kcStatus != errSecSuccess && kcStatus != errSecItemNotFound {
                        let del: [String: Any] = [
                            kSecClass as String: kSecClassGenericPassword,
                            kSecAttrService as String: targetService,
                            kSecAttrAccount as String: account,
                        ]
                        _ = SecItemDelete(del as CFDictionary)
                    }
                    return .loaded(identity)
                }
                // Fallback to Keychain-only import if local file cannot be written.
                return importLegacyIdentityWithStore(
                    readLegacy: { .found(raw) },
                    readTarget: { readKeychainItemDetailed(service: targetService, account: account) },
                    addTarget: { addKeychainItem($0, service: targetService, account: account) },
                    updateTarget: { updateKeychainItem($0, service: targetService, account: account) },
                    overwriteExisting: overwriteExisting
                )
            case .notFound:
                return .saveFailed(errSecItemNotFound)
            case .accessDenied(let st):
                return .keychainLocked(st)
            }
        } ?? .saveFailed(errSecIO)
    }

    /// Pure testable state machine backing `importLegacyTailIMEIdentity`.
    public static func importLegacyIdentityWithStore(
        readLegacy: () -> KeychainReadOutcome,
        readTarget: () -> KeychainReadOutcome,
        addTarget: (Data) -> OSStatus,
        updateTarget: (Data) -> OSStatus,
        overwriteExisting: Bool
    ) -> IdentityLoadResult {
        switch readLegacy() {
        case .found(let raw):
            guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) else {
                return .saveFailed(errSecDecode)
            }
            let identity = CryptoIdentity(privateKey: key)
            let status: OSStatus
            switch readTarget() {
            case .notFound:
                status = addTarget(raw)
            case .found(let existingRaw):
                if existingRaw == raw {
                    return .loaded(identity)
                }
                guard overwriteExisting else {
                    return .saveFailed(errSecDuplicateItem)
                }
                status = updateTarget(raw)
            case .accessDenied(let st):
                return .keychainLocked(st)
            }
            return status == errSecSuccess ? .loaded(identity) : .saveFailed(status)
        case .notFound:
            return .saveFailed(errSecItemNotFound)
        case .accessDenied(let st):
            return .keychainLocked(st)
        }
    }

    public static func computeDeviceID(publicKeyData: Data) -> String {
        let digest = SHA256.hash(data: publicKeyData)
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public static func deviceID(forPublicKeyBase64 base64: String) -> String? {
        guard let data = Data(base64Encoded: base64), data.count == 32 else { return nil }
        return computeDeviceID(publicKeyData: data)
    }

    /// Derives a deterministic, unique 256-bit HMAC SymmetricKey for a specific peer using X25519 + HKDF-SHA256.
    public func derivePeerHMACKey(peerPublicKeyBase64: String) -> SymmetricKey? {
        guard let peerPubData = Data(base64Encoded: peerPublicKeyBase64),
              peerPubData.count == 32,
              let privKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKeyBytes),
              let peerPub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPubData),
              let shared = try? privKey.sharedSecretFromKeyAgreement(with: peerPub) else {
            return nil
        }
        let peerID = Self.computeDeviceID(publicKeyData: peerPubData)
        let ordered = [deviceID, peerID].sorted().joined(separator: "|")
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("TailIME-HMAC-v1".utf8),
            sharedInfo: Data(ordered.utf8),
            outputByteCount: 32
        )
    }

    /// Derives a human-verifiable 6-digit Short Authentication String (SAS) code ("123-456") identical on both Macs.
    public func confirmationCode(peerPublicKeyBase64: String) -> String? {
        guard let peerPubData = Data(base64Encoded: peerPublicKeyBase64),
              peerPubData.count == 32,
              let privKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKeyBytes),
              let peerPub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPubData),
              let shared = try? privKey.sharedSecretFromKeyAgreement(with: peerPub) else {
            return nil
        }
        let peerID = Self.computeDeviceID(publicKeyData: peerPubData)
        let ordered = [deviceID, peerID].sorted().joined(separator: "|")
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("TailIME-SAS-v1".utf8),
            sharedInfo: Data(ordered.utf8),
            outputByteCount: 4
        )
        let rawVal = key.withUnsafeBytes { buf -> UInt32 in
            buf.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        let code = rawVal % 1_000_000
        return String(format: "%03u-%03u", code / 1000, code % 1000)
    }

    // MARK: - Compact Pairing Token (Copy/Paste or CLI stdin)

    public struct PairingTokenPayload: Codable, Equatable, Sendable {
        public let v: Int
        public let deviceID: String
        public let name: String
        public let publicKeyBase64: String
        public let tailscaleIP: String?
        public let port: UInt16
        public let os: String?

        public init(
            deviceID: String,
            name: String,
            publicKeyBase64: String,
            tailscaleIP: String?,
            port: UInt16,
            os: String? = "macOS"
        ) {
            self.v = 1
            self.deviceID = deviceID
            self.name = name
            self.publicKeyBase64 = publicKeyBase64
            self.tailscaleIP = tailscaleIP
            self.port = port
            self.os = os
        }
    }

    public func exportPairingToken(hostName: String, tailscaleIP: String?, port: UInt16, os: String = "macOS") -> String? {
        let payload = PairingTokenPayload(
            deviceID: deviceID,
            name: hostName,
            publicKeyBase64: publicKeyBase64,
            tailscaleIP: tailscaleIP,
            port: port,
            os: os
        )
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "TKP1:\(b64)"
    }

    public static func decodePairingToken(_ token: String) -> PairingTokenPayload? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("TKP1:") else { return nil }
        var b64 = String(trimmed.dropFirst(5))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem != 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: b64),
              let payload = try? JSONDecoder().decode(PairingTokenPayload.self, from: data),
              payload.v == 1,
              Self.deviceID(forPublicKeyBase64: payload.publicKeyBase64) == payload.deviceID else {
            return nil
        }
        return payload
    }

    // MARK: - Keychain Helpers

    private static func readKeychainItemDetailed(service: String, account: String) -> KeychainReadOutcome {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            if let data = result as? Data {
                return .found(data)
            }
            return .accessDenied(errSecDecode)
        }
        if status == errSecItemNotFound {
            return .notFound
        }
        return .accessDenied(status)
    }

    private static func addKeychainItem(_ data: Data, service: String, account: String) -> OSStatus {
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        return SecItemAdd(item as CFDictionary, nil)
    }

    /// Deletes ONLY MacSuite's own Keychain identity item and local machine-bound identity file
    /// during full uninstall. Never touches the standalone `com.tailime.app.identity` Keychain item.
    @discardableResult
    public static func deleteMacSuiteKeychainIdentity() -> OSStatus {
        let fileURL = macSuiteIdentityFileURL()
        let lockURL = fileURL.deletingLastPathComponent().appendingPathComponent("tailime-identity.lock")
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: lockURL)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: macSuiteKeychainService,
            kSecAttrAccount as String: defaultKeychainAccount,
        ]
        return SecItemDelete(query as CFDictionary)
    }

    // MARK: - Machine-Bound 0600 Local Identity Storage

    public static func macSuiteIdentityFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = (bundleID?.isEmpty == false) ? bundleID! : "com.wmyung.macsuite"
        return appSupport
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent("tailime-identity.key", isDirectory: false)
    }

    public static func currentPlatformUUIDHash() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IOService:/")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let cfUUID = IORegistryEntryCreateCFProperty(
            entry,
            kIOPlatformUUIDKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String else {
            return nil
        }
        let trimmed = cfUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return SHA256.hash(data: Data(trimmed.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func readLocalIdentityFile(
        at url: URL,
        expectedPlatformUUIDHash: String
    ) -> LocalFileReadOutcome {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        if fd < 0 {
            return errno == ENOENT ? .notFound : .corruptOrUnsafe
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == Darwin.getuid(),
              (st.st_mode & 0o077) == 0,
              st.st_size > 0,
              st.st_size <= 4096 else {
            return .corruptOrUnsafe
        }

        let expectedSize = Int(st.st_size)
        var buffer = Data(count: expectedSize)
        var totalRead = 0
        let readOK = buffer.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            while totalRead < expectedSize {
                let n = Darwin.read(fd, base.advanced(by: totalRead), expectedSize - totalRead)
                if n > 0 {
                    totalRead += n
                } else if n == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return totalRead > 0
        }
        guard readOK else { return .corruptOrUnsafe }
        buffer.count = totalRead

        guard let envelope = try? JSONDecoder().decode(LocalIdentityEnvelope.self, from: buffer),
              envelope.version == 1,
              envelope.platformUUIDHash == expectedPlatformUUIDHash,
              let rawKey = Data(base64Encoded: envelope.privateKeyBase64),
              rawKey.count == 32,
              (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawKey)) != nil else {
            return .corruptOrUnsafe
        }
        return .found(rawKey)
    }

    public static func writeLocalIdentityFile(
        _ rawKey: Data,
        to url: URL,
        platformUUIDHash: String
    ) -> Bool {
        guard rawKey.count == 32,
              (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawKey)) != nil else {
            return false
        }
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return false
        }
        var dirStat = stat()
        guard Darwin.lstat(dir.path, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == Darwin.getuid() else {
            return false
        }
        _ = Darwin.chmod(dir.path, 0o700)

        let envelope = LocalIdentityEnvelope(
            version: 1,
            platformUUIDHash: platformUUIDHash,
            privateKeyBase64: rawKey.base64EncodedString()
        )
        guard let encoded = try? JSONEncoder().encode(envelope) else { return false }

        let tempURL = dir.appendingPathComponent(".tailime-identity.\(UUID().uuidString).tmp", isDirectory: false)
        let fd = Darwin.open(tempURL.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }

        var writeOK = false
        encoded.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < encoded.count {
                let n = Darwin.write(fd, base.advanced(by: written), encoded.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return
                }
            }
            writeOK = (Darwin.fsync(fd) == 0)
        }
        let closeOK = (Darwin.close(fd) == 0)
        guard writeOK && closeOK else {
            _ = Darwin.unlink(tempURL.path)
            return false
        }

        var excludedURL = tempURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try excludedURL.setResourceValues(values)
            let verified = try excludedURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
            guard verified.isExcludedFromBackup == true else {
                _ = Darwin.unlink(tempURL.path)
                return false
            }
        } catch {
            _ = Darwin.unlink(tempURL.path)
            return false
        }

        guard Darwin.rename(tempURL.path, url.path) == 0 else {
            _ = Darwin.unlink(tempURL.path)
            return false
        }
        return true
    }

    private static let identityProcessLock = NSLock()

    private static func withIdentityFileLock<T>(in dirURL: URL, _ body: () -> T) -> T? {
        identityProcessLock.lock()
        defer { identityProcessLock.unlock() }
        do {
            try FileManager.default.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return nil
        }
        let lockURL = dirURL.appendingPathComponent("tailime-identity.lock", isDirectory: false)
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var lock = Darwin.flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        lock.l_start = 0
        lock.l_len = 0
        var lockRC: Int32 = -1
        repeat {
            lockRC = Darwin.fcntl(fd, F_SETLKW, &lock)
        } while lockRC == -1 && errno == EINTR
        guard lockRC == 0 else { return nil }

        defer {
            var unlock = Darwin.flock()
            unlock.l_type = Int16(F_UNLCK)
            unlock.l_whence = Int16(SEEK_SET)
            unlock.l_start = 0
            unlock.l_len = 0
            _ = Darwin.fcntl(fd, F_SETLK, &unlock)
        }
        return body()
    }

    private static func updateKeychainItem(_ data: Data, service: String, account: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        return SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }
}
