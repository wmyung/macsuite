// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import FinderSync
import Foundation

@objc(MacSuiteFinderSync)
final class MacSuiteFinderSync: FIFinderSync {
    private let hostBundleID: String
    private let ipcDir: URL

    override init() {
        let extID = Bundle.main.bundleIdentifier ?? "com.wmyung.macsuite.finder-sync"
        let hostID = FinderContextMenuIPC.hostBundleID(forExtensionBundleID: extID)
        self.hostBundleID = hostID
        self.ipcDir = FinderContextMenuIPC.ipcDirectory(hostBundleID: hostID)
        super.init()

        // Observing "/" enables the context submenu across Desktop, Home,
        // Downloads, Documents, /Applications, and mounted /Volumes.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override var toolbarItemName: String { "MacSuite" }

    override var toolbarItemToolTip: String { "MacSuite" }

    override var toolbarItemImage: NSImage {
        loadMacSuiteMenuIcon() ?? NSImage(named: NSImage.actionTemplateName) ?? NSImage()
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems
            || menuKind == .contextualMenuForContainer
            || menuKind == .toolbarItemMenu else {
            return nil
        }

        let urls = currentSelectedURLs(for: menuKind)
        guard !urls.isEmpty else { return nil }

        let config = currentConfig()
        guard config.enabled else { return nil }

        let paths = urls.map(\.path)
        if menuKind == .toolbarItemMenu {
            let entries = FinderContextMenuPlanner.entries(forPaths: paths, config: config)
            guard !entries.isEmpty else { return nil }
            let toolbarMenu = NSMenu(title: "MacSuite")
            toolbarMenu.autoenablesItems = false
            appendEntries(entries, to: toolbarMenu)
            return toolbarMenu
        }

        let layout = FinderContextMenuPlanner.layout(
            forPaths: paths,
            config: config,
            isContainerBackground: menuKind == .contextualMenuForContainer
        )
        guard !layout.isEmpty else { return nil }

        let rootMenu = NSMenu(title: "MacSuite")
        rootMenu.autoenablesItems = false
        if !layout.topLevelEntries.isEmpty {
            appendEntries(layout.topLevelEntries, to: rootMenu)
        }
        if !layout.submenuEntries.isEmpty {
            let subMenu = NSMenu(title: "MacSuite")
            subMenu.autoenablesItems = false
            appendEntries(layout.submenuEntries, to: subMenu)
            let topItem = NSMenuItem(title: "MacSuite", action: nil, keyEquivalent: "")
            topItem.isEnabled = true
            topItem.image = loadMacSuiteMenuIcon()
            topItem.submenu = subMenu
            rootMenu.addItem(topItem)
        }
        return rootMenu
    }

    private func appendEntries(_ entries: [FinderContextMenuEntry], to menu: NSMenu) {
        var lastGroup: Int?
        for entry in entries {
            if let prev = lastGroup, prev != entry.group {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(
                title: entry.title,
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            item.tag = entry.tag
            item.target = self
            item.isEnabled = true
            if let symbol = NSImage(systemSymbolName: entry.symbolName, accessibilityDescription: nil) {
                let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
                item.image = symbol.withSymbolConfiguration(symbolConfig) ?? symbol
            }
            menu.addItem(item)
            lastGroup = entry.group
        }
    }

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        guard let decoded = FinderContextMenuTag.decode(tag: sender.tag) else { return }
        let urls: [URL]
        if sender.tag == FinderContextMenuTag.copyContainerPath {
            urls = currentSelectedURLs(for: .contextualMenuForContainer)
        } else {
            urls = currentSelectedURLs(for: .toolbarItemMenu)
        }
        guard !urls.isEmpty else { return }
        let paths = urls.map(\.path)

        guard let secret = FinderContextMenuIPC.readSecret(in: ipcDir) else {
            // Host app has not initialized FinderSync IPC yet; launch host cleanly
            // (without stealing focus for immediate background actions) and dispatch
            // the signed request once the host initializes its IPC secret.
            let activatesHost = !decoded.action.isImmediateBackgroundAction
            wakeHostAndDispatch(
                action: decoded.action,
                targetFormat: decoded.targetFormat,
                paths: paths,
                activatesHost: activatesHost
            )
            return
        }

        dispatchSignedRequest(
            action: decoded.action,
            targetFormat: decoded.targetFormat,
            paths: paths,
            secret: secret
        )
    }

    private func dispatchSignedRequest(
        action: FinderContextActionKind,
        targetFormat: String?,
        paths: [String],
        secret: Data
    ) {
        let requestID = UUID().uuidString
        guard let request = FinderContextMenuIPC.signRequest(
            id: requestID,
            action: action,
            targetFormat: targetFormat,
            paths: paths,
            timestamp: Date().timeIntervalSince1970,
            secret: secret
        ) else { return }
        do {
            try FinderContextMenuIPC.writeSignedRequest(request, in: ipcDir)
        } catch {
            return
        }

        ringHostDoorbell(
            requestID: requestID,
            activatesHost: !action.isImmediateBackgroundAction
        )
    }

    private func currentSelectedURLs(for menuKind: FIMenuKind) -> [URL] {
        let controller = FIFinderSyncController.default()
        if menuKind == .contextualMenuForContainer {
            if let targeted = controller.targetedURL(), targeted.isFileURL {
                return [targeted]
            }
            return []
        }
        if let selected = controller.selectedItemURLs(), !selected.isEmpty {
            return selected.filter(\.isFileURL)
        }
        if menuKind == .toolbarItemMenu, let targeted = controller.targetedURL(), targeted.isFileURL {
            return [targeted]
        }
        return []
    }

    private func currentConfig() -> FinderContextMenuConfig {
        if let cfg = FinderContextMenuIPC.readConfig(in: ipcDir) {
            return cfg
        }
        var fallback = FinderContextMenuConfig()
        fallback.languageCode = Locale.preferredLanguages.first ?? "en"
        return fallback
    }

    private func ringHostDoorbell(requestID: String, activatesHost: Bool) {
        guard let doorbell = FinderContextMenuIPC.doorbellURL(
            hostBundleID: hostBundleID,
            requestID: requestID
        ) else { return }
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = activatesHost
        openConfig.hidesOthers = false
        NSWorkspace.shared.open(doorbell, configuration: openConfig) { _, _ in }
    }

    private func wakeHostAndDispatch(
        action: FinderContextActionKind,
        targetFormat: String?,
        paths: [String],
        activatesHost: Bool
    ) {
        let hostAppURL = Bundle.main.bundleURL
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // MacSuite.app
        guard hostAppURL.pathExtension.lowercased() == "app" else { return }
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = activatesHost
        openConfig.hidesOthers = false
        let ipcDir = self.ipcDir
        NSWorkspace.shared.openApplication(at: hostAppURL, configuration: openConfig) { [weak self] _, error in
            guard error == nil, let self else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                for _ in 0..<25 {
                    if let secret = FinderContextMenuIPC.readSecret(in: ipcDir) {
                        self.dispatchSignedRequest(
                            action: action,
                            targetFormat: targetFormat,
                            paths: paths,
                            secret: secret
                        )
                        return
                    }
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
        }
    }

    private func loadMacSuiteMenuIcon() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: 16, height: 16)
        img.isTemplate = true
        return img
    }
}
