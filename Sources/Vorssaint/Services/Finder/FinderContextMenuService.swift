// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Combine
import Foundation
import ImageIO

/// Manages the embedded `MacSuiteFinderSync.appex` Finder Sync Extension:
/// mirrors user visibility toggles and language into `config.json`, tracks
/// `pluginkit` registration status, and executes HMAC-verified file actions
/// triggered from Finder's right-click `MacSuite >` submenu.
final class FinderContextMenuService: ObservableObject {
    static let shared = FinderContextMenuService()

    typealias ExtensionStatus = FinderContextMenuExtensionStatus

    @Published private(set) var extensionStatus: ExtensionStatus = .notRegistered
    @Published private(set) var isUpdatingRegistration = false

    /// Injected by `AppDelegate` so this service stays decoupled from window lifecycle.
    var onOpenSettingsPage: ((SettingsPage) -> Void)?
    var onOpenUninstaller: ((URL) -> Void)?

    private let workQueue = DispatchQueue(label: "com.wmyung.macsuite.finder-context-menu", qos: .userInitiated)
    private var languageCancellable: AnyCancellable?
    private var featureCancellable: AnyCancellable?
    private var secretCache: Data?
    private var consumedRequestIDs: [String: TimeInterval] = [:]
    private var isStarted = false

    var hostBundleID: String {
        Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite"
    }

    var extensionBundleID: String {
        FinderContextMenuIPC.extensionBundleID(forHostBundleID: hostBundleID)
    }

    var embeddedExtensionURL: URL? {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let appex = plugins.appendingPathComponent("MacSuiteFinderSync.appex", isDirectory: true)
        return FileManager.default.fileExists(atPath: appex.path) ? appex : nil
    }

    var ipcDirectory: URL {
        FinderContextMenuIPC.ipcDirectory(hostBundleID: hostBundleID)
    }

    private init() {}

    // MARK: - Lifecycle

    func start() {
        isStarted = true
        syncConfig()
        languageCancellable = L10n.shared.$language
            .dropFirst()
            .sink { [weak self] _ in
                self?.syncConfig()
            }
        featureCancellable = FeatureRuntime.shared.$revision
            .dropFirst()
            .sink { [weak self] _ in
                self?.syncConfig()
            }
        refreshExtensionStatus(autoRegisterIfEnabled: true)
        drainPendingLaunchRequests()
    }

    func syncConfig() {
        let defaults = UserDefaults.standard
        let config = FinderContextMenuConfig(
            enabled: defaults.bool(forKey: DefaultsKey.finderContextMenuEnabled),
            languageCode: L10n.shared.language.rawValue,
            showArchiveTools: defaults.bool(forKey: DefaultsKey.finderContextMenuShowArchiveTools),
            showShelf: defaults.bool(forKey: DefaultsKey.finderContextMenuShowShelf),
            showFileShare: defaults.bool(forKey: DefaultsKey.finderContextMenuShowFileShare),
            showQuickConvert: defaults.bool(forKey: DefaultsKey.finderContextMenuShowQuickConvert),
            showFileConverter: defaults.bool(forKey: DefaultsKey.finderContextMenuShowFileConverter),
            showPDFTools: defaults.bool(forKey: DefaultsKey.finderContextMenuShowPDFTools),
            showMediaTools: defaults.bool(forKey: DefaultsKey.finderContextMenuShowMediaTools),
            showImageOCR: defaults.bool(forKey: DefaultsKey.finderContextMenuShowImageOCR),
            showAppUninstaller: defaults.bool(forKey: DefaultsKey.finderContextMenuShowAppUninstaller),
            availableShelf: AppFeature.shelf.isAvailable,
            availableFileShare: AppFeature.tailscaleFileShare.isAvailable,
            availablePDFFileTools: AppFeature.pdfFileTools.isAvailable,
            availableMediaTools: AppFeature.mediaTools.isAvailable,
            availableScreenOCR: AppFeature.screenOCR.isAvailable,
            availableUninstaller: AppFeature.uninstaller.isAvailable
        )
        let dir = ipcDirectory
        workQueue.async { [weak self] in
            if self?.secretCache == nil {
                self?.secretCache = FinderContextMenuIPC.loadOrCreateSecret(in: dir)
            }
            try? FinderContextMenuIPC.writeConfig(config, in: dir)
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.finderContextMenuEnabled)
        syncConfig()
        if enabled {
            registerAndEnableExtension()
        } else {
            disableExtension()
        }
    }

    func applyPreset(all: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: DefaultsKey.finderContextMenuShowArchiveTools)
        defaults.set(true, forKey: DefaultsKey.finderContextMenuShowShelf)
        defaults.set(true, forKey: DefaultsKey.finderContextMenuShowFileShare)
        defaults.set(true, forKey: DefaultsKey.finderContextMenuShowQuickConvert)
        defaults.set(all, forKey: DefaultsKey.finderContextMenuShowFileConverter)
        defaults.set(all, forKey: DefaultsKey.finderContextMenuShowPDFTools)
        defaults.set(all, forKey: DefaultsKey.finderContextMenuShowMediaTools)
        defaults.set(all, forKey: DefaultsKey.finderContextMenuShowImageOCR)
        defaults.set(all, forKey: DefaultsKey.finderContextMenuShowAppUninstaller)
        syncConfig()
    }

    // MARK: - pluginkit Status & Management

    static func parsePluginKitStatus(_ output: String, extensionBundleID: String) -> ExtensionStatus {
        FinderContextMenuExtensionStatus.parsePluginKitOutput(output, extensionBundleID: extensionBundleID)
    }

    func refreshExtensionStatus(autoRegisterIfEnabled: Bool = false) {
        guard let appexURL = embeddedExtensionURL else {
            DispatchQueue.main.async { self.extensionStatus = .bundleMissing }
            return
        }
        let extID = extensionBundleID
        let shouldAutoRegister = autoRegisterIfEnabled
            && UserDefaults.standard.bool(forKey: DefaultsKey.finderContextMenuEnabled)
        workQueue.async { [weak self] in
            let current = Self.queryPluginKitStatus(extensionBundleID: extID)
            if current == .notRegistered && shouldAutoRegister {
                _ = Self.runTool("/usr/bin/pluginkit", ["-a", appexURL.path], timeout: 5)
                _ = Self.runTool("/usr/bin/pluginkit", ["-e", "use", "-i", extID], timeout: 5)
                let after = Self.queryPluginKitStatus(extensionBundleID: extID)
                DispatchQueue.main.async { self?.extensionStatus = after }
            } else {
                DispatchQueue.main.async { self?.extensionStatus = current }
            }
        }
    }

    func registerAndEnableExtension() {
        guard let appexURL = embeddedExtensionURL else {
            extensionStatus = .bundleMissing
            return
        }
        let extID = extensionBundleID
        isUpdatingRegistration = true
        syncConfig()
        workQueue.async { [weak self] in
            _ = Self.runTool("/usr/bin/pluginkit", ["-a", appexURL.path], timeout: 5)
            _ = Self.runTool("/usr/bin/pluginkit", ["-e", "use", "-i", extID], timeout: 5)
            // Terminate ONLY this bundle's extension process (exact path match, no regex).
            Self.terminateExtensionProcess(appexURL: appexURL, extensionBundleID: extID)
            let updated = Self.queryPluginKitStatus(extensionBundleID: extID)
            DispatchQueue.main.async {
                self?.extensionStatus = updated
                self?.isUpdatingRegistration = false
            }
        }
    }

    func disableExtension() {
        guard let appexURL = embeddedExtensionURL else { return }
        let extID = extensionBundleID
        isUpdatingRegistration = true
        workQueue.async { [weak self] in
            _ = Self.runTool("/usr/bin/pluginkit", ["-e", "ignore", "-i", extID], timeout: 5)
            Self.terminateExtensionProcess(appexURL: appexURL, extensionBundleID: extID)
            let updated = Self.queryPluginKitStatus(extensionBundleID: extID)
            DispatchQueue.main.async {
                self?.extensionStatus = updated
                self?.isUpdatingRegistration = false
            }
        }
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Synchronous teardown called during full uninstall (`SelfUninstall` / `--uninstall`).
    static func unregisterForRemoval(hostBundleID: String = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite",
                                     bundleURL: URL = Bundle.main.bundleURL) {
        let extID = FinderContextMenuIPC.extensionBundleID(forHostBundleID: hostBundleID)
        let appex = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("PlugIns", isDirectory: true)
            .appendingPathComponent("MacSuiteFinderSync.appex", isDirectory: true)
        _ = runTool("/usr/bin/pluginkit", ["-e", "ignore", "-i", extID], timeout: 4)
        if FileManager.default.fileExists(atPath: appex.path) {
            _ = runTool("/usr/bin/pluginkit", ["-r", appex.path], timeout: 4)
        }
        terminateExtensionProcess(appexURL: appex, extensionBundleID: extID)
        let dir = FinderContextMenuIPC.ipcDirectory(hostBundleID: hostBundleID)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Terminates ONLY running processes whose bundle ID matches `extensionBundleID`
    /// and whose executable path matches `appexURL` verbatim (immune to regex metacharacters
    /// like parentheses in `MacSuite (Developer).app`).
    private static func terminateExtensionProcess(appexURL: URL, extensionBundleID: String) {
        let targetExec = appexURL
            .appendingPathComponent("Contents/MacOS/MacSuiteFinderSync")
            .standardizedFileURL.path
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: extensionBundleID)
        for app in running {
            guard let execPath = app.executableURL?.standardizedFileURL.path,
                  execPath == targetExec else { continue }
            if !app.terminate() {
                app.forceTerminate()
            }
        }
        // Fallback for XPC extension processes not listed in NSRunningApplication:
        // inspect `ps -axo pid=,command=` with exact string prefix match (zero regex).
        let ps = runTool("/bin/ps", ["-axo", "pid=,command="], timeout: 3)
        guard ps.status == 0 else { return }
        for line in ps.output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let spaceIdx = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let pidStr = String(trimmed[..<spaceIdx])
            let cmd = trimmed[spaceIdx...].trimmingCharacters(in: .whitespaces)
            guard cmd == targetExec || cmd.hasPrefix(targetExec + " "),
                  let pid = pid_t(pidStr), pid > 1 else { continue }
            _ = kill(pid, SIGTERM)
        }
    }

    // MARK: - Incoming Doorbell & Cold-Launch Drain

    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        guard let requestID = FinderContextMenuIPC.parseDoorbellRequestID(
            from: url,
            expectedHostBundleID: hostBundleID
        ) else {
            return false
        }
        // If macOS delivered the URL before `start()` wired callbacks, leave the
        // request file intact so `start()` drains it once handlers are ready.
        guard isStarted else { return true }
        let dir = ipcDirectory
        workQueue.async { [weak self] in
            guard let self else { return }
            let secret = self.secretCache ?? FinderContextMenuIPC.readSecret(in: dir)
            self.secretCache = secret
            guard let secret,
                  let request = FinderContextMenuIPC.consumeVerifiedRequest(
                    id: requestID,
                    in: dir,
                    secret: secret,
                    consumedIDs: &self.consumedRequestIDs,
                    maxAge: FinderContextMenuIPC.liveFreshnessSeconds
                  ) else { return }
            DispatchQueue.main.async {
                self.execute(request)
            }
        }
        return true
    }

    private func drainPendingLaunchRequests() {
        let dir = ipcDirectory
        workQueue.async { [weak self] in
            guard let self else { return }
            let secret = self.secretCache ?? FinderContextMenuIPC.loadOrCreateSecret(in: dir)
            self.secretCache = secret
            guard let secret else { return }
            let requests = FinderContextMenuIPC.drainVerifiedRequests(
                in: dir,
                secret: secret,
                consumedIDs: &self.consumedRequestIDs,
                maxAge: FinderContextMenuIPC.launchDrainFreshnessSeconds
            )
            guard !requests.isEmpty else { return }
            DispatchQueue.main.async {
                for request in requests {
                    self.execute(request)
                }
            }
        }
    }

    // MARK: - Action Execution (Main Thread)

    private func execute(_ request: FinderContextMenuRequest) {
        let fm = FileManager.default
        let isKo = L10n.shared.language == .ko
        let urls: [URL] = request.paths.compactMap { rawPath in
            let url = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL
            guard fm.fileExists(atPath: url.path) else { return nil }
            return url
        }
        let missingCount = request.paths.count - urls.count
        if missingCount > 0 {
            let msg = isKo
                ? "선택한 항목 중 \(missingCount)개를 찾을 수 없어 작업을 취소했습니다"
                : "Cancelled: \(missingCount) selected item(s) could not be found"
            QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: msg)
            return
        }
        guard !urls.isEmpty else { return }

        switch request.action {
        case .addToShelf:
            executeAddToShelf(urls: urls, isKo: isKo)

        case .shareFile:
            guard AppFeature.tailscaleFileShare.isAvailable else { return }
            TailscaleFileShareService.shared.stageFilesForShare(urls)
            onOpenSettingsPage?(.tailscaleFileShare)

        case .quickConvert:
            executeQuickConvert(urls: urls, targetFormatRaw: request.targetFormat, isKo: isKo)

        case .openFileConverter:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            let supported = urls.filter { isRegularFile($0) && PDFFileToolsSupport.detectCategory(forExtension: $0.pathExtension) != nil }
            guard !supported.isEmpty else { return }
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .fileConverter, urls: supported, editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .pdfVisualEdit:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            let pdfs = urls.filter { isRegularFile($0) && $0.pathExtension.lowercased() == "pdf" }
            guard !pdfs.isEmpty else { return }
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .visualEditPDF, urls: pdfs, editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .pdfMerge:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            let pdfs = urls.filter { isRegularFile($0) && $0.pathExtension.lowercased() == "pdf" }
            guard pdfs.count >= 2 else { return }
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .mergePDF, urls: pdfs, editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .pdfSplitEdit:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            let pdfs = urls.filter { isRegularFile($0) && $0.pathExtension.lowercased() == "pdf" }
            guard let first = pdfs.first else { return }
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .splitEditPDF, urls: [first], editOperation: .extract
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .pdfToImages:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            let pdfs = urls.filter { isRegularFile($0) && $0.pathExtension.lowercased() == "pdf" }
            guard let first = pdfs.first else { return }
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .pdfImages, urls: [first], editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .imagesToPDF:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            let images = urls.filter { isRegularFile($0) && PDFFileToolsSupport.imageExtensions.contains($0.pathExtension.lowercased()) }
            guard !images.isEmpty else { return }
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .pdfImages, urls: images, editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .mediaCompressImage:
            guard AppFeature.mediaTools.isAvailable else { return }
            let images = urls.filter { isRegularFile($0) && PDFFileToolsSupport.imageExtensions.contains($0.pathExtension.lowercased()) }
            guard !images.isEmpty else { return }
            MediaService.shared.pendingLaunchRequest = MediaWorkspaceLaunchRequest(tool: .imageCompressor, urls: images)
            onOpenSettingsPage?(.media)

        case .mediaCompressVideo:
            guard AppFeature.mediaTools.isAvailable, let video = urls.first(where: { isRegularFile($0) }) else { return }
            MediaService.shared.pendingLaunchRequest = MediaWorkspaceLaunchRequest(tool: .videoCompressor, urls: [video])
            onOpenSettingsPage?(.media)

        case .mediaMakeGIF:
            guard AppFeature.mediaTools.isAvailable, let video = urls.first(where: { isRegularFile($0) }) else { return }
            MediaService.shared.pendingLaunchRequest = MediaWorkspaceLaunchRequest(tool: .gifMaker, urls: [video])
            onOpenSettingsPage?(.media)

        case .imageOCR:
            executeImageOCR(urls: urls, isKo: isKo)

        case .uninstallApp:
            guard AppFeature.uninstaller.isAvailable,
                  let appURL = urls.first,
                  FinderContextMenuPlanner.isEligibleUninstallApp(path: appURL.path) else { return }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: appURL.path, isDirectory: &isDir), isDir.boolValue else { return }
            onOpenUninstaller?(appURL)

        case .archiveSmartExtract:
            executeArchiveExtract(urls: urls, mode: .smartAuto, isKo: isKo)

        case .archiveExtractHere:
            executeArchiveExtract(urls: urls, mode: .here, isKo: isKo)

        case .archivePreview:
            guard AppFeature.pdfFileTools.isAvailable,
                  let first = urls.first(where: { isRegularFile($0) && FinderContextMenuPlanner.isArchivePath($0.path) }) else { return }
            ArchiveManagerService.shared.pendingStageRequest = ArchiveManagerService.ArchiveLaunchRequest(
                kind: .preview, urls: [first]
            )
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .archiveManager, urls: [first], editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .archiveQuickZip:
            executeArchiveQuickZip(urls: urls, individual: false, isKo: isKo)

        case .archiveCompressWithOptions:
            guard AppFeature.pdfFileTools.isAvailable else { return }
            ArchiveManagerService.shared.pendingStageRequest = ArchiveManagerService.ArchiveLaunchRequest(
                kind: .compress, urls: urls
            )
            PDFFileToolsService.shared.pendingLaunchRequest = PDFFileToolsLaunchRequest(
                tab: .archiveManager, urls: urls, editOperation: nil
            )
            onOpenSettingsPage?(.pdfFileTools)

        case .archiveCompressEachZip:
            executeArchiveQuickZip(urls: urls, individual: true, isKo: isKo)
        }
    }

    private func executeAddToShelf(urls: [URL], isKo: Bool) {
        guard AppFeature.shelf.isAvailable else { return }
        if !UserDefaults.standard.bool(forKey: DefaultsKey.shelfEnabled) {
            UserDefaults.standard.set(true, forKey: DefaultsKey.shelfEnabled)
            ShelfService.shared.syncWithPreferences()
        }
        let added = ShelfService.shared.addFiles(urls)
        if added {
            ShelfService.shared.expandDocked()
            let msg = isKo
                ? (urls.count == 1 ? "선반에 담았습니다" : "선반에 \(urls.count)개 항목을 담았습니다")
                : (urls.count == 1 ? "Added to Shelf" : "Added \(urls.count) items to Shelf")
            QuickToolHUD.show(icon: "tray.and.arrow.down.fill", message: msg)
        }
    }

    private func executeQuickConvert(urls: [URL], targetFormatRaw: String?, isKo: Bool) {
        guard AppFeature.pdfFileTools.isAvailable,
              let targetRaw = targetFormatRaw,
              let format = FileConversionFormat(rawValue: targetRaw) else { return }
        let files = urls.filter { isRegularFile($0) && PDFFileToolsSupport.detectCategory(forExtension: $0.pathExtension) != nil }
        guard !files.isEmpty,
              PDFFileToolsSupport.commonTargets(for: files).contains(format) else { return }

        let parentDirs = Set(files.map { $0.deletingLastPathComponent().standardizedFileURL })
        let destOverride: URL? = {
            if parentDirs.count == 1, let only = parentDirs.first,
               FileManager.default.isWritableFile(atPath: only.path) {
                return only
            }
            return nil
        }()

        let label = FinderContextMenuPlanner.formatDisplayLabel(format.rawValue)
        QuickToolHUD.show(
            icon: "arrow.triangle.2.circlepath",
            message: isKo ? "\(label)로 변환 중…" : "Converting to \(label)…"
        )
        PDFFileToolsService.shared.convertFiles(
            urls: files,
            targetFormat: format,
            outputDirectoryOverride: destOverride
        ) { result in
            switch result {
            case .success(let outputPaths):
                let msg = isKo
                    ? "\(outputPaths.count)개 파일 \(label) 변환 완료"
                    : "Converted \(outputPaths.count) file(s) to \(label)"
                QuickToolHUD.show(icon: "checkmark.circle.fill", message: msg)
                let outputURLs = outputPaths.map { URL(fileURLWithPath: $0) }
                if !outputURLs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(outputURLs)
                }
            case .failure(let message):
                QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: message)
            }
        }
    }

    private func executeImageOCR(urls: [URL], isKo: Bool) {
        guard AppFeature.screenOCR.isAvailable,
              let imageURL = urls.first(where: { isRegularFile($0) }) else { return }
        QuickToolHUD.show(
            icon: "text.viewfinder",
            message: isKo ? "텍스트 추출 중…" : "Extracting text…"
        )
        workQueue.async {
            guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                DispatchQueue.main.async {
                    QuickToolHUD.show(
                        icon: "exclamationmark.triangle.fill",
                        message: isKo ? "이미지를 열 수 없습니다" : "Could not read image"
                    )
                }
                return
            }
            DispatchQueue.main.async {
                ScreenTextService.shared.copyText(from: cgImage)
            }
        }
    }

    private func executeArchiveExtract(urls: [URL], mode: ArchiveExtractMode, isKo: Bool) {
        guard AppFeature.pdfFileTools.isAvailable else { return }
        let archives = urls.filter { isRegularFile($0) && FinderContextMenuPlanner.isArchivePath($0.path) }
        guard !archives.isEmpty else { return }

        QuickToolHUD.show(
            icon: "archivebox.fill",
            message: isKo
                ? (archives.count > 1 ? "압축 파일 \(archives.count)개 푸는 중…" : "\(archives[0].lastPathComponent) 압축 푸는 중…")
                : (archives.count > 1 ? "Extracting \(archives.count) archives…" : "Extracting \(archives[0].lastPathComponent)…")
        )

        var allOutputs: [URL] = []

        func extractAt(index: Int, password: String?, attempt: Int) {
            guard index < archives.count else {
                if !allOutputs.isEmpty {
                    let msg = isKo
                        ? "압축 풀기 완료 (\(allOutputs.count)개 항목)"
                        : "Extracted \(allOutputs.count) item(s)"
                    QuickToolHUD.show(icon: "checkmark.circle.fill", message: msg)
                    NSWorkspace.shared.activateFileViewerSelecting(allOutputs)
                }
                return
            }
            let archive = archives[index]
            let parent = archive.deletingLastPathComponent()
            let destDir = FileManager.default.isWritableFile(atPath: parent.path)
                ? parent
                : URL(fileURLWithPath: PDFFileToolsService.shared.outputDirectory, isDirectory: true)

            ArchiveManagerService.shared.extractArchive(
                at: archive,
                destinationDirectory: destDir,
                mode: mode,
                password: password,
                selectedEntryPaths: nil,
                revealInFinder: false
            ) { result in
                switch result {
                case .success(let outputs):
                    allOutputs.append(contentsOf: outputs)
                    extractAt(index: index + 1, password: nil, attempt: 0)
                case .failure(.passwordRequired), .failure(.wrongPassword):
                    guard attempt < 3 else {
                        QuickToolHUD.show(
                            icon: "exclamationmark.triangle.fill",
                            message: isKo ? "암호 입력 횟수를 초과했습니다" : "Too many incorrect password attempts"
                        )
                        return
                    }
                    guard let entered = ArchiveManagerService.shared.promptPasswordModal(
                        for: archive.lastPathComponent,
                        isRetry: attempt > 0
                    ) else {
                        QuickToolHUD.show(
                            icon: "xmark.circle",
                            message: isKo ? "압축 풀기를 취소했습니다" : "Extraction cancelled"
                        )
                        return
                    }
                    extractAt(index: index, password: entered, attempt: attempt + 1)
                case .failure(let err):
                    QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: err.localizedDescription)
                }
            }
        }

        extractAt(index: 0, password: nil, attempt: 0)
    }

    private func executeArchiveQuickZip(urls: [URL], individual: Bool, isKo: Bool) {
        guard AppFeature.pdfFileTools.isAvailable, !urls.isEmpty else { return }
        let parentDirs = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
        let destDir: URL = {
            if parentDirs.count == 1, let only = parentDirs.first,
               FileManager.default.isWritableFile(atPath: only.path) {
                return only
            }
            return URL(fileURLWithPath: PDFFileToolsService.shared.outputDirectory, isDirectory: true)
        }()

        QuickToolHUD.show(
            icon: "doc.zipper",
            message: isKo
                ? (individual ? "\(urls.count)개 항목 개별 ZIP 압축 중…" : "ZIP 압축 중…")
                : (individual ? "Creating \(urls.count) individual ZIP archives…" : "Compressing to ZIP…")
        )
        let options = ArchiveCompressOptions(
            format: .zip,
            level: .normal,
            excludeMacOSJunk: true,
            splitSize: .none,
            encryptFilenames: false,
            individualArchives: individual,
            password: nil
        )
        ArchiveManagerService.shared.compressItems(
            urls: urls,
            destinationDirectory: destDir,
            archiveName: nil,
            options: options,
            revealInFinder: true
        ) { result in
            switch result {
            case .success(let outputs):
                let msg = isKo
                    ? (outputs.count == 1 ? "\(outputs[0].lastPathComponent) 생성 완료" : "ZIP 파일 \(outputs.count)개 생성 완료")
                    : (outputs.count == 1 ? "Created \(outputs[0].lastPathComponent)" : "Created \(outputs.count) ZIP archive(s)")
                QuickToolHUD.show(icon: "checkmark.circle.fill", message: msg)
            case .failure(let err):
                QuickToolHUD.show(icon: "exclamationmark.triangle.fill", message: err.localizedDescription)
            }
        }
    }

    private func isRegularFile(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }

    // MARK: - Subprocess helpers

    private static func queryPluginKitStatus(extensionBundleID: String) -> ExtensionStatus {
        let result = runTool("/usr/bin/pluginkit", ["-m", "-v", "-i", extensionBundleID], timeout: 5)
        guard result.status == 0 else { return .notRegistered }
        return parsePluginKitStatus(result.output, extensionBundleID: extensionBundleID)
    }

    @discardableResult
    private static func runTool(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch {
            return (-1, "")
        }
        if sem.wait(timeout: .now() + timeout) != .success {
            proc.terminate()
            _ = sem.wait(timeout: .now() + 0.5)
            return (-1, "")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}
