// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import AVFoundation
import CryptoKit
import Darwin
import Foundation

/// Manages the dual-engine local AI DJ voice runtime (Supertonic-3 + OmniVoice 0.6B):
/// isolated per-engine Python venvs and model caches under Application Support, 1-click
/// install/uninstall, single-worker warm subprocess lifecycle, local voice sample import via
/// `/usr/bin/afconvert`, explicit consent enforcement, and RMS loudness matching.
final class AIDJVoiceService: ObservableObject {
    static let shared = AIDJVoiceService()

    struct EngineStatus: Equatable {
        var supertonicInstalled: Bool = false
        var omnivoiceInstalled: Bool = false
        var supertonicDiskBytes: Int64 = 0
        var omnivoiceDiskBytes: Int64 = 0
        var installerAvailable: Bool = false
        var installerLabel: String = ""
    }

    enum VoiceError: Error, LocalizedError {
        case engineOff
        case engineNotInstalled(AIDJVoiceEngineKind)
        case unsupportedArchitecture
        case workerUnavailable(String)
        case synthesisFailed(String)
        case invalidSample(String)

        var errorDescription: String? {
            switch self {
            case .engineOff: return "DJ 음성 엔진이 꺼져 있습니다."
            case .engineNotInstalled(let kind): return "\(kind.shortBadge(korean: true)) 음성 엔진이 아직 설치되지 않았습니다."
            case .unsupportedArchitecture: return "OmniVoice 0.6B는 Apple Silicon(arm64) 네이티브 환경에서만 지원됩니다."
            case .workerUnavailable(let msg): return msg
            case .synthesisFailed(let msg): return msg
            case .invalidSample(let msg): return msg
            }
        }
    }

    struct VoiceSynthesisSnapshot {
        let engine: AIDJVoiceEngineKind
        let cast: AIDJVoiceCastConfig
        let assets: AIDJHostLocalAssets
        let isReady: Bool
        let fingerprint: String
    }

    @Published private(set) var status = EngineStatus() {
        didSet { updateSnapshotLocked() }
    }
    @Published private(set) var installingEngine: AIDJVoiceEngineKind?
    @Published private(set) var installProgressText: String = ""
    @Published private(set) var lastError: String?
    @Published private(set) var lastNotice: String?
    @Published private(set) var previewingSlot: AIDJHostSlot?
    @Published private(set) var isExportingStyles: Bool = false

    @Published var engineKind: AIDJVoiceEngineKind {
        didSet {
            UserDefaults.standard.set(engineKind.rawValue, forKey: DefaultsKey.aiPlaylistDJVoiceEngine)
            if engineKind == .supertonic3 && oldValue != .supertonic3 {
                adoptDefaultStyleNamesIfGeneric()
            }
            updateSnapshotLocked()
            if engineKind != oldValue {
                workerQueue.async { [weak self] in
                    self?.stopWorkerLocked()
                }
            }
        }
    }

    @Published var castConfig: AIDJVoiceCastConfig {
        didSet {
            if let data = AIDJVoiceSupport.encodeCastConfig(castConfig) {
                UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistDJCastConfig)
            }
            updateSnapshotLocked()
        }
    }

    @Published var localAssets: AIDJHostLocalAssets {
        didSet {
            if let data = AIDJVoiceSupport.encodeLocalAssets(localAssets) {
                UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistDJLocalAssets)
            }
            updateSnapshotLocked()
        }
    }

    // MARK: - Paths & Architecture

    static var isNativeAppleSilicon: Bool {
        #if arch(arm64)
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 {
            return translated == 0
        }
        return true
        #else
        return false
        #endif
    }

    private static var bundleFolderName: String {
        let id = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id?.isEmpty == false) ? id! : "com.wmyung.macsuite"
    }

    static var baseSupportDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent(bundleFolderName, isDirectory: true)
            .appendingPathComponent("dj-voice", isDirectory: true)
    }

    static var voiceClipCacheDirectoryURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Caches", isDirectory: true)
        return caches
            .appendingPathComponent(bundleFolderName, isDirectory: true)
            .appendingPathComponent("ai-playlist-dj-voice", isDirectory: true)
    }

    static var samplesDirectoryURL: URL {
        baseSupportDirectoryURL.appendingPathComponent("samples", isDirectory: true)
    }

    static var stylesDirectoryURL: URL {
        baseSupportDirectoryURL.appendingPathComponent("styles", isDirectory: true)
    }

    static var presetStylesDirectoryURL: URL {
        stylesDirectoryURL.appendingPathComponent("presets", isDirectory: true)
    }

    static func venvDirectoryURL(for engine: AIDJVoiceEngineKind) -> URL {
        let name = (engine == .omnivoice) ? "venv-omnivoice" : "venv-supertonic"
        return baseSupportDirectoryURL.appendingPathComponent(name, isDirectory: true)
    }

    static func cacheDirectoryURL(for engine: AIDJVoiceEngineKind) -> URL {
        let name = (engine == .omnivoice) ? "cache-omnivoice" : "cache-supertonic"
        return baseSupportDirectoryURL.appendingPathComponent(name, isDirectory: true)
    }

    static func venvPythonURL(for engine: AIDJVoiceEngineKind) -> URL {
        venvDirectoryURL(for: engine).appendingPathComponent("bin/python3", isDirectory: false)
    }

    static func workerScriptURL() -> URL? {
        if let res = Bundle.main.url(forResource: "dj-voice-worker", withExtension: "py"),
           FileManager.default.fileExists(atPath: res.path) {
            return res
        }
        // Development/non-bundled fallback next to repository Resources
        let fallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/dj-voice-worker.py")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return nil
    }

    static func cleanupStaleVoiceClipCacheOnLaunch() {
        try? FileManager.default.removeItem(at: voiceClipCacheDirectoryURL)
    }

    // MARK: - Private Runtime State

    private let probeQueue = DispatchQueue(label: "com.wmyung.macsuite.dj-voice.probe", qos: .utility)
    private let installQueue = DispatchQueue(label: "com.wmyung.macsuite.dj-voice.install", qos: .userInitiated)
    private let workerQueue = DispatchQueue(label: "com.wmyung.macsuite.dj-voice.worker", qos: .userInitiated)
    private let snapshotLock = NSLock()
    private var cachedSnapshot = VoiceSynthesisSnapshot(
        engine: .off,
        cast: .default,
        assets: .empty,
        isReady: false,
        fingerprint: ""
    )
    private let installLock = NSLock()
    private var activeInstallProcess: Process?
    private var installCancelled = false

    private let workerProcessLock = NSLock()
    private var workerProcess: Process?
    private var workerEngine: AIDJVoiceEngineKind?
    private var workerStdin: FileHandle?
    private var workerStdout: FileHandle?
    private var workerStderr: FileHandle?
    private var workerReady = false
    private let replyLock = NSLock()
    private var pendingReplies: [String: (semaphore: DispatchSemaphore, payload: [String: Any]?)] = [:]
    private var startupSemaphore: DispatchSemaphore?
    private var startupPayload: [String: Any]?
    private var recentStderrLines: [String] = []
    private var previewPlayer: AVAudioPlayer?

    private init() {
        let loadedEngine = AIDJVoiceEngineKind.sanitized(
            UserDefaults.standard.string(forKey: DefaultsKey.aiPlaylistDJVoiceEngine)
        )
        var loadedCast = AIDJVoiceSupport.decodeCastConfig(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistDJCastConfig)
        )
        if loadedEngine == .supertonic3 {
            let migrated = Self.adoptingDefaultStyleNamesIfGeneric(loadedCast, korean: L10n.shared.language == .ko)
            if migrated != loadedCast {
                loadedCast = migrated
                if let data = AIDJVoiceSupport.encodeCastConfig(loadedCast) {
                    UserDefaults.standard.set(data, forKey: DefaultsKey.aiPlaylistDJCastConfig)
                }
            }
        }
        self.engineKind = loadedEngine
        self.castConfig = loadedCast
        self.localAssets = AIDJVoiceSupport.decodeLocalAssets(
            UserDefaults.standard.data(forKey: DefaultsKey.aiPlaylistDJLocalAssets)
        )
        updateSnapshotLocked()
    }

    private func updateSnapshotLocked() {
        let ready: Bool
        switch engineKind {
        case .off: ready = false
        case .supertonic3: ready = status.supertonicInstalled
        case .omnivoice: ready = Self.isNativeAppleSilicon && status.omnivoiceInstalled
        }
        let fp = "\(engineKind.rawValue)|\(castConfig.cacheFingerprint)|\(localAssets.cacheFingerprint)"
        let next = VoiceSynthesisSnapshot(
            engine: engineKind,
            cast: castConfig,
            assets: localAssets,
            isReady: ready,
            fingerprint: fp
        )
        snapshotLock.lock()
        cachedSnapshot = next
        snapshotLock.unlock()
    }

    func synthesisSnapshot() -> VoiceSynthesisSnapshot {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        return cachedSnapshot
    }

    var isSelectedEngineReady: Bool {
        synthesisSnapshot().isReady
    }

    func activeFingerprint() -> String {
        synthesisSnapshot().fingerprint
    }

    static func resolvedSampleURL(for slot: AIDJHostSlot, assets: AIDJHostLocalAssets) -> URL? {
        guard let name = assets.sampleFilename(for: slot) else { return nil }
        let url = samplesDirectoryURL.appendingPathComponent(name, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func resolvedCustomStyleURL(for slot: AIDJHostSlot, assets: AIDJHostLocalAssets) -> URL? {
        guard let name = assets.customStyleFilename(for: slot) else { return nil }
        let url = stylesDirectoryURL.appendingPathComponent(name, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func sampleURL(for slot: AIDJHostSlot) -> URL? {
        Self.resolvedSampleURL(for: slot, assets: synthesisSnapshot().assets)
    }

    func customStyleURL(for slot: AIDJHostSlot) -> URL? {
        Self.resolvedCustomStyleURL(for: slot, assets: synthesisSnapshot().assets)
    }

    // MARK: - Probe & Disk Usage

    func refreshStatus() {
        probeQueue.async { [weak self] in
            guard let self else { return }
            let superInstalled = Self.probeEngineInstalled(.supertonic3)
            let omniInstalled = Self.isNativeAppleSilicon && Self.probeEngineInstalled(.omnivoice)
            let superBytes = Self.directorySize(Self.venvDirectoryURL(for: .supertonic3))
                + Self.directorySize(Self.cacheDirectoryURL(for: .supertonic3))
                + Self.directorySize(Self.presetStylesDirectoryURL)
            let omniBytes = Self.directorySize(Self.venvDirectoryURL(for: .omnivoice))
                + Self.directorySize(Self.cacheDirectoryURL(for: .omnivoice))
            let installer = Self.findPythonInstaller()
            let next = EngineStatus(
                supertonicInstalled: superInstalled,
                omnivoiceInstalled: omniInstalled,
                supertonicDiskBytes: superBytes,
                omnivoiceDiskBytes: omniBytes,
                installerAvailable: installer != nil,
                installerLabel: installer?.label ?? ""
            )
            DispatchQueue.main.async {
                self.status = next
            }
        }
    }

    private static func probeEngineInstalled(_ engine: AIDJVoiceEngineKind) -> Bool {
        let py = venvPythonURL(for: engine)
        guard FileManager.default.isExecutableFile(atPath: py.path) else { return false }
        let mod = (engine == .omnivoice) ? "mlx_audio.tts.models.omnivoice" : "supertonic"
        let res = BoundedProcessRunner.runInNewSession(
            py.path,
            ["-c", "import \(mod)"],
            timeout: 8,
            maxOutputBytes: 4096,
            environment: engineEnvironment(for: engine)
        )
        return !res.timedOut && res.status == 0
    }

    private struct PythonInstaller {
        let kind: Kind
        let path: String
        let label: String

        enum Kind {
            case uv
            case python3
        }
    }

    private static func findPythonInstaller() -> PythonInstaller? {
        let home = NSHomeDirectory()
        let uvCandidates = [
            "\(home)/.local/bin/uv",
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
        ]
        for p in uvCandidates where FileManager.default.isExecutableFile(atPath: p) {
            return PythonInstaller(kind: .uv, path: p, label: "uv")
        }
        let pyCandidates = [
            "/opt/homebrew/bin/python3.12",
            "/opt/homebrew/bin/python3.13",
            "/opt/homebrew/bin/python3.11",
            "/usr/local/bin/python3.12",
            "/usr/local/bin/python3.13",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]
        for p in pyCandidates where FileManager.default.isExecutableFile(atPath: p) {
            let check = BoundedProcessRunner.runInNewSession(
                p,
                ["-c", "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)"],
                timeout: 4,
                maxOutputBytes: 1024,
                environment: baseProcessEnvironment()
            )
            if !check.timedOut && check.status == 0 {
                return PythonInstaller(kind: .python3, path: p, label: URL(fileURLWithPath: p).lastPathComponent)
            }
        }
        return nil
    }

    // MARK: - 1-Click Install / Remove Engine

    func installEngine(_ engine: AIDJVoiceEngineKind) {
        guard engine != .off else { return }
        if engine == .omnivoice && !Self.isNativeAppleSilicon {
            lastError = VoiceError.unsupportedArchitecture.localizedDescription
            return
        }
        guard installingEngine == nil else { return }

        let isKo = L10n.shared.language == .ko
        installingEngine = engine
        lastError = nil
        lastNotice = nil
        installProgressText = isKo
            ? "\(engine.shortBadge(korean: true)) 설치 환경 준비 중…"
            : "Preparing \(engine.shortBadge(korean: false)) environment…"

        installLock.lock()
        installCancelled = false
        installLock.unlock()

        installQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.performEngineInstall(engine, korean: isKo)
                DispatchQueue.main.async {
                    self.installingEngine = nil
                    self.installProgressText = ""
                    self.lastError = nil
                    self.lastNotice = isKo
                        ? "\(engine.shortBadge(korean: true)) 설치가 완료되었습니다."
                        : "\(engine.shortBadge(korean: false)) is installed and ready."
                    if self.engineKind == .off {
                        self.engineKind = engine
                    }
                    self.refreshStatus()
                }
            } catch {
                let cancelled = self.isInstallCancelled()
                DispatchQueue.main.async {
                    self.installingEngine = nil
                    self.installProgressText = ""
                    if !cancelled {
                        self.lastError = error.localizedDescription
                    }
                    self.refreshStatus()
                }
            }
        }
    }

    func cancelInstall() {
        installLock.lock()
        installCancelled = true
        let proc = activeInstallProcess
        activeInstallProcess = nil
        installLock.unlock()
        proc?.terminate()
    }

    func uninstallEngine(_ engine: AIDJVoiceEngineKind) {
        guard engine != .off, installingEngine == nil else { return }
        let isKo = L10n.shared.language == .ko
        workerQueue.async { [weak self] in
            guard let self else { return }
            if self.workerEngine == engine {
                self.stopWorkerLocked()
            }
            try? FileManager.default.removeItem(at: Self.venvDirectoryURL(for: engine))
            try? FileManager.default.removeItem(at: Self.cacheDirectoryURL(for: engine))
            if engine == .supertonic3 {
                try? FileManager.default.removeItem(at: Self.presetStylesDirectoryURL)
            }
            DispatchQueue.main.async {
                if self.engineKind == engine {
                    self.engineKind = .off
                }
                self.lastError = nil
                self.lastNotice = isKo
                    ? "\(engine.shortBadge(korean: true)) 엔진과 모델 캐시를 삭제했습니다."
                    : "Removed \(engine.shortBadge(korean: false)) runtime and cached weights."
                self.refreshStatus()
            }
        }
    }

    private func isInstallCancelled() -> Bool {
        installLock.lock()
        defer { installLock.unlock() }
        return installCancelled
    }

    private func setInstallProgress(_ text: String) {
        DispatchQueue.main.async {
            self.installProgressText = text
        }
    }

    private func performEngineInstall(_ engine: AIDJVoiceEngineKind, korean: Bool) throws {
        guard let installer = Self.findPythonInstaller() else {
            throw VoiceError.workerUnavailable(korean
                ? "Python 3.11+ 또는 uv가 필요합니다. 터미널에서 `brew install uv` 또는 `brew install python@3.12` 설치 후 다시 시도해 주세요."
                : "Python 3.11+ or uv is required. Install `brew install uv` or `brew install python@3.12` and retry.")
        }

        try Self.ensurePrivateDirectories()
        let venvDir = Self.venvDirectoryURL(for: engine)
        let cacheDir = Self.cacheDirectoryURL(for: engine)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let env = Self.engineEnvironment(for: engine)

        let pyURL = Self.venvPythonURL(for: engine)
        if !FileManager.default.isExecutableFile(atPath: pyURL.path) {
            setInstallProgress(korean
                ? "격리된 Python 가상환경 생성 중 (\(installer.label))…"
                : "Creating isolated Python environment (\(installer.label))…")
            if installer.kind == .uv {
                try runInstallCommand(installer.path, ["venv", "--python", "3.12", venvDir.path], env: env, timeout: 180)
            } else {
                try runInstallCommand(installer.path, ["-m", "venv", venvDir.path], env: env, timeout: 120)
            }
        }
        if isInstallCancelled() { throw VoiceError.workerUnavailable("설치가 취소되었습니다.") }

        let packages: [String] = (engine == .omnivoice)
            ? ["mlx-audio", "numpy", "soundfile", "transformers"]
            : ["supertonic", "numpy", "soundfile"]

        setInstallProgress(korean
            ? "\(engine.shortBadge(korean: true)) 패키지 설치 중…"
            : "Installing \(engine.shortBadge(korean: false)) packages…")
        if installer.kind == .uv {
            try runInstallCommand(installer.path, ["pip", "install", "--python", pyURL.path] + packages, env: env, timeout: 420)
        } else {
            try runInstallCommand(pyURL.path, ["-m", "pip", "install", "--upgrade"] + packages, env: env, timeout: 420)
        }
        if isInstallCancelled() { throw VoiceError.workerUnavailable("설치가 취소되었습니다.") }

        // Pre-download model weights into engine-isolated cache directory
        setInstallProgress(korean
            ? "\(engine.shortBadge(korean: true)) 음성 모델 다운로드 중 (최초 1회)…"
            : "Downloading \(engine.shortBadge(korean: false)) weights (one-time)…")
        if engine == .supertonic3 {
            try runInstallCommand(
                pyURL.path,
                ["-c", "from supertonic import TTS; TTS(auto_download=True); print('ok')"],
                env: env,
                timeout: 420
            )
        } else {
            try runInstallCommand(
                pyURL.path,
                ["-c", "from huggingface_hub import snapshot_download; snapshot_download('mlx-community/OmniVoice-bf16'); print('ok')"],
                env: env,
                timeout: 600
            )
        }
    }

    private func runInstallCommand(
        _ execPath: String,
        _ args: [String],
        env: [String: String],
        timeout: TimeInterval
    ) throws {
        if isInstallCancelled() {
            throw VoiceError.workerUnavailable("설치가 취소되었습니다.")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: execPath)
        proc.arguments = args
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice

        let outLock = NSLock()
        var tail = ""
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            let text = String(decoding: chunk, as: UTF8.self)
            outLock.lock()
            tail.append(text)
            if tail.count > 4000 {
                tail = String(tail.suffix(4000))
            }
            outLock.unlock()
        }

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }

        installLock.lock()
        if installCancelled {
            installLock.unlock()
            pipe.fileHandleForReading.readabilityHandler = nil
            throw VoiceError.workerUnavailable("설치가 취소되었습니다.")
        }
        activeInstallProcess = proc
        installLock.unlock()

        try proc.run()
        let timedOut = (sem.wait(timeout: .now() + timeout) == .timedOut)
        if timedOut {
            proc.terminate()
            _ = sem.wait(timeout: .now() + 2)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        try? pipe.fileHandleForReading.close()

        installLock.lock()
        if activeInstallProcess === proc { activeInstallProcess = nil }
        installLock.unlock()

        if isInstallCancelled() {
            throw VoiceError.workerUnavailable("설치가 취소되었습니다.")
        }
        if timedOut {
            throw VoiceError.workerUnavailable("설치 시간이 초과되었습니다. 네트워크 상태를 확인하고 다시 시도해 주세요.")
        }
        if proc.terminationStatus != 0 {
            outLock.lock()
            let snippet = tail.split(whereSeparator: \.isNewline).suffix(3).joined(separator: " | ")
            outLock.unlock()
            throw VoiceError.workerUnavailable("설치 명령이 실패했습니다(코드 \(proc.terminationStatus)): \(snippet)")
        }
    }

    // MARK: - User Voice Sample & Custom Style Import (Zero-Shell afconvert)

    func importVoiceSample(
        from sourceURL: URL,
        for slot: AIDJHostSlot,
        completion: @escaping (Result<Double, Error>) -> Void
    ) {
        let isKo = L10n.shared.language == .ko
        probeQueue.async { [weak self] in
            guard let self else { return }
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
                let fileType = attrs[.type] as? FileAttributeType
                guard fileType == .typeRegular else {
                    throw VoiceError.invalidSample(isKo ? "일반 오디오 파일만 선택할 수 있습니다." : "Please select a regular audio file.")
                }
                let sizeBytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                guard sizeBytes > 512 && sizeBytes <= 50 * 1024 * 1024 else {
                    throw VoiceError.invalidSample(isKo ? "오디오 파일 크기는 50MB 이하여야 합니다." : "Audio sample must be under 50 MB.")
                }

                try Self.ensurePrivateDirectories()
                let tempURL = Self.samplesDirectoryURL.appendingPathComponent("host\(slot.rawValue + 1)-sample.tmp.\(UUID().uuidString).wav", isDirectory: false)
                defer { try? FileManager.default.removeItem(at: tempURL) }

                let convert = BoundedProcessRunner.runInNewSession(
                    "/usr/bin/afconvert",
                    ["-f", "WAVE", "-d", "LEI16@24000", "-c", "1", sourceURL.path, tempURL.path],
                    timeout: 25,
                    maxOutputBytes: 16 * 1024,
                    environment: Self.baseProcessEnvironment()
                )
                guard !convert.timedOut, convert.status == 0,
                      FileManager.default.fileExists(atPath: tempURL.path) else {
                    throw VoiceError.invalidSample(isKo
                        ? "오디오 파일을 변환하지 못했습니다. WAV, M4A, MP3, AIFF 파일을 사용해 주세요."
                        : "Could not convert audio file. Please choose WAV, M4A, MP3, or AIFF.")
                }

                let audioFile = try AVAudioFile(forReading: tempURL)
                let duration = Double(audioFile.length) / max(audioFile.processingFormat.sampleRate, 1)
                guard duration >= 2.0 && duration <= 45.0 else {
                    let durText = String(format: "%.1f", locale: Locale.current, duration)
                    throw VoiceError.invalidSample(isKo
                        ? "목소리 샘플 길이는 2초~45초 사이(권장 5~20초)여야 합니다. (현재 \(durText)초)"
                        : "Voice sample duration must be between 2s and 45s (5-20s recommended; got \(durText)s).")
                }

                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
                let wavBytes = try Data(contentsOf: tempURL, options: .mappedIfSafe)
                let contentHash = SHA256.hash(data: wavBytes).prefix(16).map { String(format: "%02x", $0) }.joined()
                // Unique immutable content-addressed filename so concurrent imports or in-flight snapshots
                // never collide on the same path or reuse an older consent/cache entry.
                let nonce = String(UUID().uuidString.prefix(6)).lowercased()
                let fileName = "host\(slot.rawValue + 1)-sample-\(contentHash.prefix(8))-\(nonce).wav"
                let finalURL = Self.samplesDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
                try FileManager.default.moveItem(at: tempURL, to: finalURL)

                let durText = String(format: "%.1f", locale: Locale.current, duration)
                DispatchQueue.main.async {
                    let oldName = self.localAssets.sampleFilename(for: slot)
                    // Replacing a sample ALWAYS clears prior consent so the new file requires fresh confirmation.
                    self.localAssets.replaceSample(filename: fileName, contentHash: contentHash, for: slot)
                    if let oldName, oldName != fileName {
                        let oldURL = Self.samplesDirectoryURL.appendingPathComponent(oldName, isDirectory: false)
                        try? FileManager.default.removeItem(at: oldURL)
                    }
                    self.lastError = nil
                    self.lastNotice = isKo
                        ? "DJ \(slot.rawValue + 1) 목소리 샘플을 로컬에 저장했습니다 (\(durText)초). 사용하려면 아래 동의 확인란을 체크해 주세요."
                        : "Saved DJ \(slot.rawValue + 1) voice sample locally (\(durText)s). Check the consent confirmation below to activate it."
                    completion(.success(duration))
                }
            } catch {
                DispatchQueue.main.async {
                    self.lastError = error.localizedDescription
                    completion(.failure(error))
                }
            }
        }
    }

    func removeVoiceSample(for slot: AIDJHostSlot) {
        if let url = sampleURL(for: slot) {
            try? FileManager.default.removeItem(at: url)
        }
        localAssets.replaceSample(filename: nil, contentHash: "", for: slot)
        lastNotice = L10n.shared.language == .ko
            ? "DJ \(slot.rawValue + 1) 로컬 목소리 샘플을 삭제했습니다."
            : "Deleted DJ \(slot.rawValue + 1) local voice sample."
    }

    func importCustomStyleJSON(
        from sourceURL: URL,
        for slot: AIDJHostSlot,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let isKo = L10n.shared.language == .ko
        probeQueue.async { [weak self] in
            guard let self else { return }
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
                let fileType = attrs[.type] as? FileAttributeType
                let sizeBytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                guard fileType == .typeRegular, sizeBytes > 16 && sizeBytes <= 5 * 1024 * 1024 else {
                    throw VoiceError.invalidSample(isKo
                        ? "유효한 Supertonic 스타일 JSON 파일(5MB 이하)이 아닙니다."
                        : "Invalid Supertonic style JSON file (must be valid JSON <= 5 MB).")
                }
                let data = try Data(contentsOf: sourceURL)
                guard AIDJVoiceSupport.validateSupertonicStyleJSON(data) else {
                    throw VoiceError.invalidSample(isKo
                        ? "유효한 Supertonic-3 스타일 JSON 파일이 아닙니다 (style_ttl [1,50,256] · style_dp [1,8,16] 숫자 배열 필요)."
                        : "Invalid Supertonic-3 style JSON file (requires finite numeric style_ttl [1,50,256] and style_dp [1,8,16]).")
                }
                let contentHash = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
                try Self.ensurePrivateDirectories()
                let nonce = String(UUID().uuidString.prefix(6)).lowercased()
                let fileName = "host\(slot.rawValue + 1)-style-\(contentHash.prefix(8))-\(nonce).json"
                let finalURL = Self.stylesDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
                let tempURL = Self.stylesDirectoryURL.appendingPathComponent("host\(slot.rawValue + 1)-style.tmp.\(UUID().uuidString).json", isDirectory: false)
                defer { try? FileManager.default.removeItem(at: tempURL) }
                try data.write(to: tempURL, options: [.atomic])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
                try FileManager.default.moveItem(at: tempURL, to: finalURL)

                DispatchQueue.main.async {
                    let oldName = self.localAssets.customStyleFilename(for: slot)
                    // Replacing a custom style ALWAYS resets its per-asset consent attestation.
                    self.localAssets.replaceCustomStyle(filename: fileName, contentHash: contentHash, for: slot)
                    if let oldName, oldName != fileName {
                        let oldURL = Self.stylesDirectoryURL.appendingPathComponent(oldName, isDirectory: false)
                        try? FileManager.default.removeItem(at: oldURL)
                    }
                    self.lastError = nil
                    self.lastNotice = isKo
                        ? "DJ \(slot.rawValue + 1) Supertonic 스타일 JSON을 로컬에 저장했습니다. 사용하려면 아래 동의 확인란을 체크해 주세요."
                        : "Saved DJ \(slot.rawValue + 1) Supertonic style JSON locally. Check the consent confirmation below to activate it."
                    completion(.success(()))
                }
            } catch {
                DispatchQueue.main.async {
                    self.lastError = error.localizedDescription
                    completion(.failure(error))
                }
            }
        }
    }

    func removeCustomStyle(for slot: AIDJHostSlot) {
        if let url = customStyleURL(for: slot) {
            try? FileManager.default.removeItem(at: url)
        }
        localAssets.replaceCustomStyle(filename: nil, contentHash: "", for: slot)
        lastNotice = L10n.shared.language == .ko
            ? "DJ \(slot.rawValue + 1) 커스텀 스타일 JSON을 삭제했습니다."
            : "Removed DJ \(slot.rawValue + 1) custom style JSON."
    }

    // MARK: - Built-in Voice Style Catalog & Standalone JSON Export

    private static func adoptingDefaultStyleNamesIfGeneric(_ cast: AIDJVoiceCastConfig, korean: Bool) -> AIDJVoiceCastConfig {
        var next = cast
        for slot in AIDJHostSlot.allCases {
            var p = next.profile(for: slot)
            if !p.hasCustomDisplayName && AIDJVoiceStyleCatalog.isGenericPlaceholderHostName(p.displayName) {
                p.displayName = p.resolvedStylePreset.defaultHostName(korean: korean)
                next.setProfile(p, for: slot)
            }
        }
        return next
    }

    private func adoptDefaultStyleNamesIfGeneric() {
        let next = Self.adoptingDefaultStyleNamesIfGeneric(castConfig, korean: L10n.shared.language == .ko)
        if next != castConfig {
            castConfig = next
        }
    }

    func updateHostDisplayName(_ newName: String, for slot: AIDJHostSlot) {
        var profile = castConfig.profile(for: slot)
        profile.displayName = newName
        profile.hasCustomDisplayName = !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        castConfig.setProfile(profile, for: slot)
    }

    func applyStylePreset(_ presetID: String, for slot: AIDJHostSlot) {
        let isKo = L10n.shared.language == .ko
        let preset = AIDJVoiceStyleCatalog.preset(for: presetID)
        var profile = castConfig.profile(for: slot)
        profile.supertonicPreset = preset.id
        profile.speed = preset.recommendedSpeed
        profile.displayName = AIDJVoiceStyleCatalog.resolvedDisplayName(
            currentName: profile.displayName,
            hasCustomDisplayName: profile.hasCustomDisplayName,
            for: preset,
            korean: isKo
        )
        castConfig.setProfile(profile, for: slot)
    }

    func resetHostNameToStyleDefault(for slot: AIDJHostSlot) {
        let isKo = L10n.shared.language == .ko
        var profile = castConfig.profile(for: slot)
        profile.hasCustomDisplayName = false
        profile.displayName = profile.resolvedStylePreset.defaultHostName(korean: isKo)
        castConfig.setProfile(profile, for: slot)
    }

    func applyDuoPreset(_ duo: AIDJVoiceDuoPreset) {
        let isKo = L10n.shared.language == .ko
        let p1 = AIDJVoiceStyleCatalog.preset(for: duo.host1PresetID)
        let p2 = AIDJVoiceStyleCatalog.preset(for: duo.host2PresetID)
        var next = castConfig
        next.duoMode = true
        next.host1.supertonicPreset = p1.id
        next.host1.speed = p1.recommendedSpeed
        next.host1.displayName = AIDJVoiceStyleCatalog.resolvedDisplayName(
            currentName: next.host1.displayName,
            hasCustomDisplayName: next.host1.hasCustomDisplayName,
            for: p1,
            korean: isKo
        )
        next.host2.supertonicPreset = p2.id
        next.host2.speed = p2.recommendedSpeed
        next.host2.displayName = AIDJVoiceStyleCatalog.resolvedDisplayName(
            currentName: next.host2.displayName,
            hasCustomDisplayName: next.host2.hasCustomDisplayName,
            for: p2,
            korean: isKo
        )
        castConfig = next
        lastError = nil
        lastNotice = isKo
            ? "\(duo.nameKo) 조합을 적용했습니다 (\(p1.defaultNameKo)·\(p1.nameKo) / \(p2.defaultNameKo)·\(p2.nameKo))."
            : "Applied \(duo.nameEn) (\(p1.defaultNameEn) · \(p1.nameEn) / \(p2.defaultNameEn) · \(p2.nameEn))."
    }

    /// Returns a collision-free subfolder URL inside `parentURL` (`MacSuite-Voice-Styles`,
    /// `MacSuite-Voice-Styles-2`, ...) so user exports never overwrite existing files.
    static func uniqueStyleExportFolderURL(inside parentURL: URL) -> URL {
        let fm = FileManager.default
        let baseName = "MacSuite-Voice-Styles"
        let first = parentURL.appendingPathComponent(baseName, isDirectory: true)
        if !fm.fileExists(atPath: first.path) {
            return first
        }
        for idx in 2...999 {
            let candidate = parentURL.appendingPathComponent("\(baseName)-\(idx)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return parentURL.appendingPathComponent("\(baseName)-\(String(UUID().uuidString.prefix(8)).lowercased())", isDirectory: true)
    }

    /// Verifies that every expected preset JSON file AND a fresh `catalog-index.json` matching
    /// `AIDJVoiceStyleCatalog.catalogFingerprint` exist in `dir`.
    static func presetStylesFolderIsCompleteAndCurrent(at dir: URL) -> Bool {
        let fm = FileManager.default
        let indexURL = dir.appendingPathComponent("catalog-index.json", isDirectory: false)
        guard let indexData = try? Data(contentsOf: indexURL),
              let indexObj = try? JSONSerialization.jsonObject(with: indexData) as? [String: Any],
              (indexObj["catalog_fingerprint"] as? String) == AIDJVoiceStyleCatalog.catalogFingerprint else {
            return false
        }
        for preset in AIDJVoiceStyleCatalog.presets {
            let fileURL = dir.appendingPathComponent(preset.jsonFileName, isDirectory: false)
            guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular else {
                return false
            }
        }
        return true
    }

    /// Exports all 30 built-in Supertonic-3 voice styles (20 curated radio/storytelling/taste blends
    /// + 10 originals) as standalone Supertonic-compatible `.json` files plus `catalog-index.json`.
    func exportBuiltInStyleJSONs(
        to folderURL: URL,
        privateDirectory: Bool = false,
        allowOverwrite: Bool = false,
        revealInFinder: Bool = true,
        completion: ((Result<Int, Error>) -> Void)? = nil
    ) {
        guard !isExportingStyles else { return }
        let isKo = L10n.shared.language == .ko
        guard FileManager.default.isExecutableFile(atPath: Self.venvPythonURL(for: .supertonic3).path) else {
            let err = VoiceError.engineNotInstalled(.supertonic3)
            lastError = err.localizedDescription
            completion?(.failure(err))
            return
        }

        isExportingStyles = true
        lastError = nil
        lastNotice = isKo
            ? "Supertonic-3 보이스 스타일 JSON 30종을 생성하는 중…"
            : "Generating 30 Supertonic-3 voice style JSON files…"

        let stylesPayload = AIDJVoiceStyleCatalog.exportManifestPayload()
        let catalogFP = AIDJVoiceStyleCatalog.catalogFingerprint
        workerQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.ensureWorkerRunningLocked(engine: .supertonic3)
                let reqID = UUID().uuidString
                let req: [String: Any] = [
                    "id": reqID,
                    "cmd": "export_styles",
                    "output_dir": folderURL.path,
                    "private": privateDirectory,
                    "allow_overwrite": allowOverwrite,
                    "catalog_fingerprint": catalogFP,
                    "styles": stylesPayload,
                ]
                let reply = try self.sendWorkerRequestLocked(reqID: reqID, payload: req, timeout: 60)
                guard (reply["ok"] as? Bool) == true else {
                    let msg = (reply["error"] as? String) ?? (isKo ? "스타일 JSON 내보내기에 실패했습니다." : "Failed to export voice style JSON files.")
                    throw VoiceError.synthesisFailed(msg)
                }
                let count = (reply["count"] as? Int) ?? AIDJVoiceStyleCatalog.presets.count
                DispatchQueue.main.async {
                    self.isExportingStyles = false
                    self.lastError = nil
                    self.lastNotice = isKo
                        ? "\(folderURL.lastPathComponent) 폴더에 Supertonic-3 보이스 스타일 JSON \(count)종과 catalog-index.json을 저장했습니다."
                        : "Exported \(count) Supertonic-3 voice style JSON files and catalog-index.json to \(folderURL.lastPathComponent)."
                    if revealInFinder {
                        NSWorkspace.shared.open(folderURL)
                    }
                    if privateDirectory {
                        self.refreshStatus()
                    }
                    completion?(.success(count))
                }
            } catch {
                DispatchQueue.main.async {
                    self.isExportingStyles = false
                    self.lastError = error.localizedDescription
                    completion?(.failure(error))
                }
            }
        }
    }

    func openOrMaterializePresetStylesFolder() {
        let dir = Self.presetStylesDirectoryURL
        try? Self.ensurePrivateDirectories()
        if !Self.presetStylesFolderIsCompleteAndCurrent(at: dir) {
            if FileManager.default.isExecutableFile(atPath: Self.venvPythonURL(for: .supertonic3).path) {
                exportBuiltInStyleJSONs(to: dir, privateDirectory: true, allowOverwrite: true, revealInFinder: true)
            } else {
                lastError = VoiceError.engineNotInstalled(.supertonic3).localizedDescription
            }
        } else {
            NSWorkspace.shared.open(dir)
        }
    }

    // MARK: - Synthesis & Preview

    func synthesizeClip(
        _ clip: AIDJSpeechClip,
        snapshot explicitSnapshot: VoiceSynthesisSnapshot? = nil,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        let snap = explicitSnapshot ?? synthesisSnapshot()
        let refSampleURL = Self.resolvedSampleURL(for: clip.hostSlot, assets: snap.assets)
        let styleURL = Self.resolvedCustomStyleURL(for: clip.hostSlot, assets: snap.assets)

        workerQueue.async { [weak self] in
            guard let self else { return }
            do {
                let url = try self.synthesizeClipSync(
                    clip: clip,
                    engine: snap.engine,
                    cast: snap.cast,
                    assets: snap.assets,
                    refSampleURL: refSampleURL,
                    customStyleURL: styleURL
                )
                completion(.success(url))
            } catch {
                completion(.failure(error))
            }
        }
    }

    /// Synchronously synthesizes a clip on the serialized worker queue (must only be called off the main thread).
    /// Respects full worker startup + synthesis timeouts without a mismatched outer semaphore race.
    func synthesizeClipBlocking(
        _ clip: AIDJSpeechClip,
        snapshot explicitSnapshot: VoiceSynthesisSnapshot? = nil
    ) throws -> URL {
        let snap = explicitSnapshot ?? synthesisSnapshot()
        let refSampleURL = Self.resolvedSampleURL(for: clip.hostSlot, assets: snap.assets)
        let styleURL = Self.resolvedCustomStyleURL(for: clip.hostSlot, assets: snap.assets)
        return try workerQueue.sync {
            try self.synthesizeClipSync(
                clip: clip,
                engine: snap.engine,
                cast: snap.cast,
                assets: snap.assets,
                refSampleURL: refSampleURL,
                customStyleURL: styleURL
            )
        }
    }

    func synthesizeClipSync(
        clip: AIDJSpeechClip,
        engine: AIDJVoiceEngineKind,
        cast: AIDJVoiceCastConfig,
        assets: AIDJHostLocalAssets,
        refSampleURL: URL?,
        customStyleURL: URL?
    ) throws -> URL {
        guard engine != .off else { throw VoiceError.engineOff }
        if engine == .omnivoice && !Self.isNativeAppleSilicon {
            throw VoiceError.unsupportedArchitecture
        }
        let pyURL = Self.venvPythonURL(for: engine)
        guard FileManager.default.isExecutableFile(atPath: pyURL.path) else {
            throw VoiceError.engineNotInstalled(engine)
        }
        guard !clip.spokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceError.synthesisFailed("음성 텍스트가 비어 있습니다.")
        }

        let profile = cast.profile(for: clip.hostSlot)
        let stylePreset = profile.resolvedStylePreset
        let useConsentSample = assets.sampleConsent(for: clip.hostSlot) && (refSampleURL != nil)
        let useConsentStyle = assets.customStyleConsent(for: clip.hostSlot) && (customStyleURL != nil)
        let refPath = (engine == .omnivoice && useConsentSample) ? (refSampleURL?.path ?? "") : ""
        let refHash = (engine == .omnivoice && useConsentSample) ? assets.sampleHash(for: clip.hostSlot) : ""
        let refText = (engine == .omnivoice && useConsentSample) ? assets.transcript(for: clip.hostSlot) : ""
        let stylePath = (engine == .supertonic3 && useConsentStyle) ? (customStyleURL?.path ?? "") : ""
        let styleHash = (engine == .supertonic3 && useConsentStyle) ? assets.customStyleHash(for: clip.hostSlot) : ""

        let cacheKeyRaw = [
            engine.rawValue,
            clip.lang,
            clip.spokenText,
            stylePreset.recipeFingerprint,
            String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), profile.clampedSpeed),
            refPath,
            refHash,
            refText,
            stylePath,
            styleHash,
        ].joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(cacheKeyRaw.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()

        let cacheDir = Self.voiceClipCacheDirectoryURL
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let outURL = cacheDir.appendingPathComponent("dj-\(digest).wav", isDirectory: false)
        if FileManager.default.fileExists(atPath: outURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: outURL.path),
           let sz = attrs[.size] as? NSNumber,
           sz.int64Value > 1024 {
            return outURL
        }

        try ensureWorkerRunningLocked(engine: engine)
        let reqID = UUID().uuidString
        var req: [String: Any] = [
            "id": reqID,
            "cmd": "synthesize",
            "text": clip.spokenText,
            "lang": clip.lang,
            "output_path": outURL.path,
            "speed": profile.clampedSpeed,
        ]
        if engine == .supertonic3 {
            req["preset"] = stylePreset.id
            req["steps"] = 8
            if !stylePath.isEmpty {
                req["custom_style_path"] = stylePath
            } else {
                req["style_recipe"] = stylePreset.workerRecipePayload()
                req["materialize_path"] = Self.presetStylesDirectoryURL
                    .appendingPathComponent(stylePreset.jsonFileName, isDirectory: false)
                    .path
            }
        } else {
            req["steps"] = 16
            if !refPath.isEmpty {
                req["ref_audio_path"] = refPath
                if !refText.isEmpty {
                    req["ref_text"] = refText
                }
            }
        }

        let reply = try sendWorkerRequestLocked(reqID: reqID, payload: req, timeout: 90)
        guard (reply["ok"] as? Bool) == true,
              FileManager.default.fileExists(atPath: outURL.path) else {
            let errText = (reply["error"] as? String) ?? "음성 합성에 실패했습니다."
            throw VoiceError.synthesisFailed(errText)
        }
        Self.pruneVoiceClipCache(in: cacheDir, maxFiles: 36)
        return outURL
    }

    func speakPreview(for slot: AIDJHostSlot, volume: Float = 0.85) {
        guard engineKind != .off else { return }
        let isKo = L10n.shared.language == .ko
        let name = castConfig.profile(for: slot).effectiveDisplayName(
            for: slot,
            korean: isKo,
            useStyleFallback: engineKind == .supertonic3
        )
        let sampleText = isKo
            ? "안녕하세요, \(name)입니다. 오늘 분위기에 딱 맞는 음악으로 함께할게요."
            : "Hello, I'm \(name). Welcome to your curated music session."
        let clip = AIDJSpeechClip(
            hostSlot: slot,
            hostName: name,
            text: sampleText,
            spokenText: AIDJVoiceSupport.sanitizeForTTS(sampleText, korean: isKo),
            lang: isKo ? "ko" : "en"
        )
        previewingSlot = slot
        lastError = nil

        synthesizeClip(clip) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.previewingSlot = nil
                switch result {
                case .success(let wavURL):
                    do {
                        self.previewPlayer?.stop()
                        let player = try AVAudioPlayer(contentsOf: wavURL)
                        let gain = Self.measuredPlaybackGain(for: wavURL)
                        player.volume = min(1.0, max(0.0, volume * gain))
                        player.play()
                        self.previewPlayer = player
                    } catch {
                        self.lastError = error.localizedDescription
                    }
                case .failure(let err):
                    self.lastError = err.localizedDescription
                }
            }
        }
    }

    func stopPreview() {
        previewPlayer?.stop()
        previewPlayer = nil
        previewingSlot = nil
    }

    /// Computes a gentle playback volume multiplier so TTS speech clips sit evenly with streamed music.
    static func measuredPlaybackGain(for wavURL: URL) -> Float {
        guard let file = try? AVAudioFile(forReading: wavURL) else { return 1.0 }
        let format = file.processingFormat
        let frameCap = AVAudioFrameCount(min(file.length, Int64(format.sampleRate * 12)))
        guard frameCap > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCap) else {
            return 1.0
        }
        do {
            try file.read(into: buf, frameCount: frameCap)
        } catch {
            return 1.0
        }
        guard let ch = buf.floatChannelData?[0] else { return 1.0 }
        let count = Int(buf.frameLength)
        guard count > 0 else { return 1.0 }
        var sumSq: Double = 0
        for i in 0..<count {
            let v = Double(ch[i])
            sumSq += v * v
        }
        let rms = sqrt(sumSq / Double(count))
        guard rms > 0.002 else { return 1.0 }
        // Target ~ -14 dBFS RMS (~0.20)
        let targetRMS = 0.20
        return Float(min(max(targetRMS / rms, 0.45), 1.65))
    }

    // MARK: - Persistent Worker Subprocess Lifecycle

    /// Non-blocking termination safe to call from main thread on quit/disable/uninstall:
    /// signals the active worker immediately under `workerProcessLock` so an in-flight
    /// synthesis never stalls app termination, and wakes any blocked waiters immediately.
    func stopWorkerSync() {
        stopPreview()
        workerProcessLock.lock()
        let stdin = workerStdin
        let stdout = workerStdout
        let stderr = workerStderr
        let proc = workerProcess
        workerStdin = nil
        workerStdout = nil
        workerStderr = nil
        workerProcess = nil
        workerReady = false
        workerEngine = nil
        workerProcessLock.unlock()

        if let stdin {
            let quitPayload = Data("{\"id\":\"quit\",\"cmd\":\"quit\"}\n".utf8)
            try? stdin.write(contentsOf: quitPayload)
            try? stdin.close()
        }
        stdout?.readabilityHandler = nil
        try? stdout?.close()
        stderr?.readabilityHandler = nil
        try? stderr?.close()
        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            proc.terminate()
            let deadline = Date().addingTimeInterval(0.35)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.03)
            }
            if proc.isRunning && pid > 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
        failAllPendingReplies()
    }

    private func ensureWorkerRunningLocked(engine: AIDJVoiceEngineKind) throws {
        workerProcessLock.lock()
        let alreadyRunning = (workerProcess?.isRunning == true) && workerReady && (workerEngine == engine)
        workerProcessLock.unlock()
        if alreadyRunning {
            return
        }
        stopWorkerLocked()

        guard let scriptURL = Self.workerScriptURL() else {
            throw VoiceError.workerUnavailable("dj-voice-worker.py 리소스를 찾을 수 없습니다.")
        }
        guard let engineArg = engine.workerArgName else {
            throw VoiceError.engineOff
        }
        let pyURL = Self.venvPythonURL(for: engine)
        guard FileManager.default.isExecutableFile(atPath: pyURL.path) else {
            throw VoiceError.engineNotInstalled(engine)
        }

        try Self.ensurePrivateDirectories()
        let proc = Process()
        proc.executableURL = pyURL
        proc.arguments = [scriptURL.path, "--engine", engineArg]
        proc.environment = Self.engineEnvironment(for: engine)

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let startSem = DispatchSemaphore(value: 0)
        replyLock.lock()
        startupSemaphore = startSem
        startupPayload = nil
        recentStderrLines.removeAll()
        pendingReplies.removeAll()
        replyLock.unlock()

        // Drain stderr continuously so verbose ML logs can never fill pipe buffers.
        let stderrHandle = stderrPipe.fileHandleForReading
        stderrHandle.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else {
                h.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.split(whereSeparator: \.isNewline).map { String($0.prefix(220)) }
            self?.replyLock.lock()
            self?.recentStderrLines.append(contentsOf: lines)
            if let count = self?.recentStderrLines.count, count > 24 {
                self?.recentStderrLines.removeFirst(count - 24)
            }
            self?.replyLock.unlock()
        }

        // Read newline-delimited JSON replies from stdout
        let stdoutHandle = stdoutPipe.fileHandleForReading
        let lineBufferLock = NSLock()
        var lineBuffer = Data()
        stdoutHandle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil
                self?.failAllPendingReplies()
                return
            }
            lineBufferLock.lock()
            lineBuffer.append(chunk)
            var extracted: [Data] = []
            while let nl = lineBuffer.firstIndex(of: 0x0A) {
                let line = Data(lineBuffer[..<nl])
                lineBuffer.removeSubrange(...nl)
                if !line.isEmpty { extracted.append(line) }
            }
            lineBufferLock.unlock()
            for line in extracted {
                self?.handleWorkerReplyLine(line)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            self?.failAllPendingReplies()
        }

        try proc.run()
        workerProcessLock.lock()
        workerProcess = proc
        workerEngine = engine
        workerStdin = stdinPipe.fileHandleForWriting
        workerStdout = stdoutHandle
        workerStderr = stderrHandle
        workerReady = false
        workerProcessLock.unlock()

        let waitTimeout: TimeInterval = (engine == .omnivoice) ? 120 : 60
        if startSem.wait(timeout: .now() + waitTimeout) == .timedOut {
            stopWorkerLocked()
            throw VoiceError.workerUnavailable("음성 엔진 로딩 시간이 초과되었습니다.")
        }

        replyLock.lock()
        let readyInfo = startupPayload
        let stderrTail = recentStderrLines.suffix(3).joined(separator: " | ")
        startupSemaphore = nil
        replyLock.unlock()

        guard let readyInfo, (readyInfo["ready"] as? Bool) == true else {
            let reason = (readyInfo?["error"] as? String) ?? (stderrTail.isEmpty ? "음성 워커 초기화에 실패했습니다." : stderrTail)
            stopWorkerLocked()
            throw VoiceError.workerUnavailable(reason)
        }
        workerProcessLock.lock()
        if workerProcess === proc {
            workerReady = true
        }
        workerProcessLock.unlock()
    }

    private func handleWorkerReplyLine(_ lineData: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { return }
        replyLock.lock()
        if obj["ready"] != nil, let sem = startupSemaphore {
            startupPayload = obj
            startupSemaphore = nil
            replyLock.unlock()
            sem.signal()
            return
        }
        if let id = obj["id"] as? String, var entry = pendingReplies[id] {
            entry.payload = obj
            pendingReplies[id] = entry
            replyLock.unlock()
            entry.semaphore.signal()
            return
        }
        replyLock.unlock()
    }

    private func failAllPendingReplies() {
        replyLock.lock()
        let startSem = startupSemaphore
        startupSemaphore = nil
        let pending = pendingReplies
        pendingReplies.removeAll()
        replyLock.unlock()

        startSem?.signal()
        for (_, entry) in pending {
            entry.semaphore.signal()
        }
    }

    private func sendWorkerRequestLocked(
        reqID: String,
        payload: [String: Any],
        timeout: TimeInterval
    ) throws -> [String: Any] {
        workerProcessLock.lock()
        let stdin = workerStdin
        let proc = workerProcess
        workerProcessLock.unlock()
        guard let stdin, let proc, proc.isRunning else {
            throw VoiceError.workerUnavailable("음성 워커가 실행 중이지 않습니다.")
        }
        let encoded = try JSONSerialization.data(withJSONObject: payload)
        var lineData = encoded
        lineData.append(0x0A)

        let sem = DispatchSemaphore(value: 0)
        replyLock.lock()
        pendingReplies[reqID] = (sem, nil)
        replyLock.unlock()

        do {
            try stdin.write(contentsOf: lineData)
        } catch {
            replyLock.lock()
            pendingReplies.removeValue(forKey: reqID)
            replyLock.unlock()
            stopWorkerLocked()
            throw VoiceError.workerUnavailable("음성 워커로 요청을 전달하지 못했습니다.")
        }

        let timedOut = (sem.wait(timeout: .now() + timeout) == .timedOut)
        replyLock.lock()
        let result = pendingReplies.removeValue(forKey: reqID)?.payload
        replyLock.unlock()

        if timedOut {
            stopWorkerLocked()
            throw VoiceError.synthesisFailed("음성 합성 시간이 초과되었습니다.")
        }
        guard let result else {
            stopWorkerLocked()
            throw VoiceError.workerUnavailable("음성 워커가 예기치 않게 종료되었습니다.")
        }
        return result
    }

    private func stopWorkerLocked() {
        workerProcessLock.lock()
        let stdin = workerStdin
        let stdout = workerStdout
        let stderr = workerStderr
        let proc = workerProcess
        workerStdin = nil
        workerStdout = nil
        workerStderr = nil
        workerProcess = nil
        workerReady = false
        workerEngine = nil
        workerProcessLock.unlock()

        if let stdin {
            let quitPayload = Data("{\"id\":\"quit\",\"cmd\":\"quit\"}\n".utf8)
            try? stdin.write(contentsOf: quitPayload)
            try? stdin.close()
        }
        stdout?.readabilityHandler = nil
        try? stdout?.close()
        stderr?.readabilityHandler = nil
        try? stderr?.close()

        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            let deadline = Date().addingTimeInterval(0.8)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                proc.terminate()
                let termDeadline = Date().addingTimeInterval(0.6)
                while proc.isRunning && Date() < termDeadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning && pid > 0 {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
        }
        failAllPendingReplies()
    }

    // MARK: - Helpers

    private static func ensurePrivateDirectories() throws {
        let fm = FileManager.default
        for dir in [baseSupportDirectoryURL, samplesDirectoryURL, stylesDirectoryURL, presetStylesDirectoryURL] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
    }

    private static func baseProcessEnvironment() -> [String: String] {
        let home = NSHomeDirectory()
        return [
            "PATH": "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": home,
            "LANG": "en_US.UTF-8",
            "PYTHONUNBUFFERED": "1",
        ]
    }

    private static func engineEnvironment(for engine: AIDJVoiceEngineKind) -> [String: String] {
        var env = baseProcessEnvironment()
        let cache = cacheDirectoryURL(for: engine).path
        env["HF_HOME"] = "\(cache)/hf"
        env["HUGGINGFACE_HUB_CACHE"] = "\(cache)/hf/hub"
        env["XDG_CACHE_HOME"] = "\(cache)/xdg"
        env["SUPERTONIC_CACHE_DIR"] = "\(cache)/supertonic"
        env["TOKENIZERS_PARALLELISM"] = "false"
        return env
    }

    private static func pruneVoiceClipCache(in dir: URL, maxFiles: Int) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), urls.count > maxFiles else { return }
        let sorted = urls.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        for url in sorted.prefix(urls.count - maxFiles) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func directorySize(_ dir: URL) -> Int64 {
        guard FileManager.default.fileExists(atPath: dir.path),
              let enumerator = FileManager.default.enumerator(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsPackageDescendants]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               vals.isRegularFile == true {
                total += Int64(vals.fileSize ?? 0)
            }
        }
        return total
    }
}
