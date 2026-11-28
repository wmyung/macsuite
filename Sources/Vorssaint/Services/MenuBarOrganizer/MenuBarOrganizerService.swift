// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os
import SwiftUI

/// Live hidden menu bar item with its owning app icon and AXUIElement handle.
struct MenuBarHiddenLiveItem: Identifiable {
    let descriptor: MenuBarHiddenItemDescriptor
    let icon: NSImage?
    let element: AXUIElement

    var id: String { descriptor.id }
}

/// Organizes macOS menu bar icons in two modes:
/// - **Normal mode** (zero permissions): uses a collapsible `NSStatusItem` divider (`length = 10_000`)
///   + optional Always-Hidden divider + auto-hide timer + Carbon global shortcut.
/// - **Enhanced mode** (Accessibility only, macOS 14–26 verified): keeps icons hidden in the main
///   menu bar and reveals them in a sleek floating popup bar anchored below the trigger icon,
///   enumerated via `AXExtrasMenuBar` (works on macOS 26 Tahoe where Control Center hosts layer 25).
final class MenuBarOrganizerService: ObservableObject {
    static let shared = MenuBarOrganizerService()

    @Published private(set) var isRunning = false
    @Published private(set) var isExpanded = false
    @Published private(set) var isAlwaysHiddenExpanded = false
    @Published private(set) var isPopupVisible = false
    @Published private(set) var hiddenItems: [MenuBarHiddenLiveItem] = []

    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private var alwaysHiddenItem: NSStatusItem?

    private var popupPanel: NSPanel?
    private var popupDismissMonitor: Any?
    private var popupLocalMonitor: Any?
    private var hoverMonitor: Any?
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var initialSettleWorkItem: DispatchWorkItem?
    private var autoHideTimer: Timer?
    private var pendingAutoHideStart: Date?

    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var screenObserver: NSObjectProtocol?
    private let axQueue = DispatchQueue(label: "com.wmyung.macsuite.menubar-organizer.ax", qos: .userInitiated)
    private var cachedLastExpandedSeparatorX: CGFloat?
    private let generationLock = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    private func bumpGeneration() -> UInt64 {
        generationLock.withLock { g in
            g &+= 1
            return g
        }
    }

    private func currentGeneration() -> UInt64 {
        generationLock.withLock { $0 }
    }

    private static let toggleAutosaveName = "MacSuiteBarOrganizerToggle"
    private static let separatorAutosaveName = "MacSuiteBarOrganizerSeparator"
    private static let alwaysHiddenAutosaveName = "MacSuiteBarOrganizerAlwaysHidden"
    private static let hotKeySignature: OSType = 0x4D42_4F31 // 'MBO1'

    private init() {}

    var isEnabled: Bool {
        AppFeature.menuBarOrganizer.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerEnabled)
    }

    var mode: MenuBarOrganizerMode {
        MenuBarOrganizerMode.sanitized(UserDefaults.standard.string(forKey: DefaultsKey.menuBarOrganizerMode))
    }

    var triggerSymbol: MenuBarOrganizerSymbol {
        MenuBarOrganizerSymbol.sanitized(UserDefaults.standard.string(forKey: DefaultsKey.menuBarOrganizerSymbol))
    }

    var useAlwaysHiddenSection: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerAlwaysHidden)
    }

    var autoHideEnabled: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerAutoHide)
    }

    var autoHideDelay: Double {
        let raw = UserDefaults.standard.double(forKey: DefaultsKey.menuBarOrganizerAutoHideDelay)
        return MenuBarOrganizerLayout.sanitizeAutoHideDelay(raw > 0 ? raw : MenuBarOrganizerLayout.defaultAutoHideSeconds)
    }

    var openOnHover: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerOpenOnHover)
    }

    var launchCollapsed: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerLaunchCollapsed)
    }

    var autoCollapseOnNotchOnly: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerAutoCollapseNotch)
    }

    var autoExpandOnExternalDisplay: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.menuBarOrganizerAutoExpandExternal)
    }

    @Published private(set) var spacingPreset: MenuBarSpacingPreset = MenuBarSpacingStore.currentPreset()
    @Published private(set) var spacingNeedsReloginNote = false

    func applySpacingPreset(_ preset: MenuBarSpacingPreset) {
        if MenuBarSpacingStore.apply(preset: preset) {
            spacingPreset = preset
            spacingNeedsReloginNote = true
            UserDefaults.standard.set(preset.rawValue, forKey: DefaultsKey.menuBarOrganizerSpacingPreset)
        }
    }

    func applyDisplayTopologyRule() {
        guard isRunning else { return }
        let screens = NSScreen.screens
        var hasNotchBuiltIn = false
        var hasExternalDisplay = false
        for screen in screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let id = CGDirectDisplayID(num.uint32Value)
                if CGDisplayIsBuiltin(id) != 0 {
                    if screen.safeAreaInsets.top > 0 { hasNotchBuiltIn = true }
                } else {
                    hasExternalDisplay = true
                }
            }
        }
        switch MenuBarOrganizerLayout.displayAutoAction(
            hasNotchBuiltIn: hasNotchBuiltIn,
            hasExternalDisplay: hasExternalDisplay,
            autoCollapseOnNotchOnly: autoCollapseOnNotchOnly,
            autoExpandOnExternalDisplay: autoExpandOnExternalDisplay
        ) {
        case .collapse:
            collapse(hideAlwaysHidden: true)
        case .expand:
            expand(includeAlwaysHidden: false)
        case .noChange:
            break
        }
    }

    func syncWithPreferences() {
        guard isEnabled else {
            stop()
            return
        }
        if !isRunning {
            start()
        } else {
            syncAlwaysHiddenItem()
            updateStatusIcons()
            syncHoverMonitor()
            registerGlobalHotKey()
        }
    }

    private func start() {
        isRunning = true
        installStatusItems()
        // Start expanded so MacSuite's own status items and AI Token Bar settle
        // into their remembered positions before the 10,000 pt divider collapses.
        expand(includeAlwaysHidden: false)
        syncHoverMonitor()
        registerGlobalHotKey()
        installScreenObserver()
        initialSettleWorkItem?.cancel()
        let settleWork = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            self.initialSettleWorkItem = nil
            if self.launchCollapsed {
                self.collapse(hideAlwaysHidden: true)
            }
            self.applyDisplayTopologyRule()
        }
        initialSettleWorkItem = settleWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: settleWork)
    }

    func stop() {
        _ = bumpGeneration()
        initialSettleWorkItem?.cancel()
        initialSettleWorkItem = nil
        closePopup()
        stopAutoHideTimer()
        removeHoverMonitor()
        unregisterGlobalHotKey()
        removeScreenObserver()

        // Restore normal separator length before removing so no menu bar icons stay stuck.
        separatorItem?.length = MenuBarOrganizerLayout.expandedSeparatorLength
        alwaysHiddenItem?.length = MenuBarOrganizerLayout.expandedSeparatorLength

        if let item = toggleItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = separatorItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = alwaysHiddenItem { NSStatusBar.system.removeStatusItem(item) }
        toggleItem = nil
        separatorItem = nil
        alwaysHiddenItem = nil

        isExpanded = false
        isAlwaysHiddenExpanded = false
        isRunning = false
        hiddenItems = []
    }

    // MARK: - Actions

    func toggle() {
        guard isRunning else { return }
        initialSettleWorkItem?.cancel()
        initialSettleWorkItem = nil
        if mode == .enhanced && AXIsProcessTrusted() {
            if isPopupVisible {
                closePopup()
            } else {
                openEnhancedPopup()
            }
        } else {
            if isExpanded {
                collapse(hideAlwaysHidden: true)
            } else {
                expand(includeAlwaysHidden: false)
            }
        }
    }

    func expand(includeAlwaysHidden: Bool) {
        guard isRunning else { return }
        closePopup()
        isExpanded = true
        separatorItem?.length = MenuBarOrganizerLayout.expandedSeparatorLength
        if includeAlwaysHidden && useAlwaysHiddenSection {
            isAlwaysHiddenExpanded = true
            alwaysHiddenItem?.length = MenuBarOrganizerLayout.expandedSeparatorLength
        }
        updateStatusIcons()
        captureSeparatorReferenceX()
        if autoHideEnabled {
            startAutoHideMonitor()
        }
    }

    /// Expands all hidden sections and clears any stale separator preferred position
    /// so MacSuite's own menu bar icon or AI Token Bar can never stay trapped off-screen.
    func releaseTrappedOwnIcons() {
        guard isRunning else { return }
        initialSettleWorkItem?.cancel()
        initialSettleWorkItem = nil
        expand(includeAlwaysHidden: true)
        stopAutoHideTimer()
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "NSStatusItem Preferred Position \(Self.separatorAutosaveName)")
        defaults.removeObject(forKey: "NSStatusItem Preferred Position \(Self.alwaysHiddenAutosaveName)")
    }

    func collapse(hideAlwaysHidden: Bool = true) {
        guard isRunning else { return }
        stopAutoHideTimer()
        captureSeparatorReferenceX()
        isExpanded = false
        separatorItem?.length = MenuBarOrganizerLayout.hiddenSeparatorLength
        if hideAlwaysHidden {
            isAlwaysHiddenExpanded = false
            alwaysHiddenItem?.length = MenuBarOrganizerLayout.hiddenSeparatorLength
        }
        updateStatusIcons()
    }

    func openEnhancedPopup() {
        guard isRunning else { return }
        guard AXIsProcessTrusted() else {
            // Graceful fallback to Normal inline expand when Accessibility is not granted.
            if isExpanded { collapse() } else { expand(includeAlwaysHidden: false) }
            return
        }
        if isExpanded {
            collapse(hideAlwaysHidden: true)
        }
        let gen = bumpGeneration()
        let anchorFrame = currentTriggerAnchorFrame()
        let separatorX = currentSeparatorCutoffX(fallbackAnchorFrame: anchorFrame)
        refreshHiddenItems(separatorLeftX: separatorX) { [weak self] items in
            guard let self, self.isRunning, self.currentGeneration() == gen else { return }
            self.hiddenItems = items
            self.presentPopupPanel(anchorFrame: anchorFrame)
        }
    }

    func closePopup() {
        _ = bumpGeneration()
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        if let mon = popupDismissMonitor { NSEvent.removeMonitor(mon); popupDismissMonitor = nil }
        if let mon = popupLocalMonitor { NSEvent.removeMonitor(mon); popupLocalMonitor = nil }
        popupPanel?.orderOut(nil)
        popupPanel = nil
        isPopupVisible = false
    }

    /// Invokes a hidden item clicked inside the Enhanced Mode popup bar:
    /// temporarily reveals the hidden menu bar section, waits for layout settlement,
    /// triggers `AXPress` on the live `AXUIElement`, and arms auto-hide.
    func invokeHiddenItem(_ item: MenuBarHiddenLiveItem) {
        closePopup()
        guard isRunning else { return }
        let gen = currentGeneration()
        let wasExpanded = isExpanded
        if !wasExpanded {
            isExpanded = true
            separatorItem?.length = MenuBarOrganizerLayout.expandedSeparatorLength
            updateStatusIcons()
        }

        // Wait briefly for macOS menu bar layout to slide the icon onscreen before clicking.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self, self.isRunning, self.currentGeneration() == gen else { return }
            self.axQueue.async {
                guard self.currentGeneration() == gen else { return }
                let targetElement = self.resolveLiveElement(for: item.descriptor) ?? item.element
                guard self.currentGeneration() == gen else { return }
                let err = AXUIElementPerformAction(targetElement, kAXPressAction as CFString)
                if err != .success {
                    // Fallback: bring owning app to front if its status item is still trapped behind a narrow notch.
                    DispatchQueue.main.async {
                        guard self.isRunning, self.currentGeneration() == gen else { return }
                        if let app = NSRunningApplication(processIdentifier: item.descriptor.pid) {
                            app.activate()
                        }
                    }
                }
            }
            // Arm auto-hide so the icon tucks cleanly back away once the user finishes with its menu.
            self.startAutoHideMonitor(forceEvenIfSettingOff: !self.autoHideEnabled)
        }
    }

    // MARK: - Status Items Setup

    private func installStatusItems() {
        // Create toggle item FIRST so macOS places separator immediately to its left by default.
        let toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        toggle.autosaveName = Self.toggleAutosaveName
        toggle.behavior = []
        toggle.isVisible = true
        if let btn = toggle.button {
            btn.target = self
            btn.action = #selector(triggerClicked(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        toggleItem = toggle

        let sep = NSStatusBar.system.statusItem(withLength: MenuBarOrganizerLayout.expandedSeparatorLength)
        sep.autosaveName = Self.separatorAutosaveName
        sep.behavior = []
        sep.isVisible = true
        if let btn = sep.button {
            btn.image = makeDividerImage(alpha: 0.45)
            btn.image?.isTemplate = true
            btn.isEnabled = false
        }
        separatorItem = sep

        syncAlwaysHiddenItem()
        updateStatusIcons()
    }

    private func syncAlwaysHiddenItem() {
        if useAlwaysHiddenSection {
            if alwaysHiddenItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: MenuBarOrganizerLayout.hiddenSeparatorLength)
                item.autosaveName = Self.alwaysHiddenAutosaveName
                item.behavior = []
                item.isVisible = true
                if let btn = item.button {
                    btn.image = makeDividerImage(alpha: 0.25)
                    btn.image?.isTemplate = true
                    btn.isEnabled = false
                }
                alwaysHiddenItem = item
            }
            alwaysHiddenItem?.length = isAlwaysHiddenExpanded
                ? MenuBarOrganizerLayout.expandedSeparatorLength
                : MenuBarOrganizerLayout.hiddenSeparatorLength
        } else if let item = alwaysHiddenItem {
            item.length = MenuBarOrganizerLayout.expandedSeparatorLength
            NSStatusBar.system.removeStatusItem(item)
            alwaysHiddenItem = nil
            isAlwaysHiddenExpanded = false
        }
    }

    private func updateStatusIcons() {
        guard let btn = toggleItem?.button else { return }
        let symbolName = triggerSymbol.sfSymbolName(expanded: isExpanded || isPopupVisible)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Menu Bar Organizer")?
            .withSymbolConfiguration(config)
        img?.isTemplate = true
        btn.image = img
        btn.toolTip = FeatureStrings.menuBarOrganizer(L10n.shared.language).pageTitle
        if let sepBtn = separatorItem?.button {
            sepBtn.image = isExpanded ? makeDividerImage(alpha: 0.45) : nil
        }
        if let ahBtn = alwaysHiddenItem?.button {
            ahBtn.image = isAlwaysHiddenExpanded ? makeDividerImage(alpha: 0.25) : nil
        }
    }

    private func makeDividerImage(alpha: CGFloat) -> NSImage {
        let size = NSSize(width: 8, height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.withAlphaComponent(alpha).setFill()
            let bar = NSRect(x: rect.midX - 0.75, y: 2, width: 1.5, height: rect.height - 4)
            NSBezierPath(roundedRect: bar, xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    @objc private func triggerClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp || event?.type == .rightMouseDown
            || (event?.modifierFlags.contains(.control) == true)
        let isOptionClick = event?.modifierFlags.contains(.option) == true

        if isRightClick {
            showQuickContextMenu(from: sender)
            return
        }
        if isOptionClick && useAlwaysHiddenSection {
            if isAlwaysHiddenExpanded {
                collapse(hideAlwaysHidden: true)
            } else {
                expand(includeAlwaysHidden: true)
            }
            return
        }
        toggle()
    }

    private func showQuickContextMenu(from button: NSStatusBarButton) {
        closePopup()
        let strings = FeatureStrings.menuBarOrganizer(L10n.shared.language)
        let menu = NSMenu()

        let toggleMenuItem = NSMenuItem(title: strings.toggleNow, action: #selector(menuToggleInline), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        let popupMenuItem = NSMenuItem(title: strings.showEnhancedPopup, action: #selector(menuOpenPopup), keyEquivalent: "")
        popupMenuItem.target = self
        menu.addItem(popupMenuItem)

        menu.addItem(.separator())

        let normalItem = NSMenuItem(title: strings.modeNormal, action: #selector(menuSelectNormalMode), keyEquivalent: "")
        normalItem.state = mode == .normal ? .on : .off
        normalItem.target = self
        menu.addItem(normalItem)

        let enhancedItem = NSMenuItem(title: strings.modeEnhanced, action: #selector(menuSelectEnhancedMode), keyEquivalent: "")
        enhancedItem.state = mode == .enhanced ? .on : .off
        enhancedItem.target = self
        menu.addItem(enhancedItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: L10n.shared.s.settingsTitle, action: #selector(menuOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        if let item = toggleItem {
            item.menu = menu
            button.performClick(nil)
            DispatchQueue.main.async { item.menu = nil }
        }
    }

    @objc private func menuToggleInline() {
        if isExpanded { collapse(hideAlwaysHidden: true) } else { expand(includeAlwaysHidden: false) }
    }

    @objc private func menuOpenPopup() {
        openEnhancedPopup()
    }

    @objc private func menuSelectNormalMode() {
        UserDefaults.standard.set(MenuBarOrganizerMode.normal.rawValue, forKey: DefaultsKey.menuBarOrganizerMode)
        syncWithPreferences()
    }

    @objc private func menuSelectEnhancedMode() {
        UserDefaults.standard.set(MenuBarOrganizerMode.enhanced.rawValue, forKey: DefaultsKey.menuBarOrganizerMode)
        syncWithPreferences()
    }

    @objc private func menuOpenSettings() {
        if let delegate = NSApp.delegate as? AppDelegate {
            delegate.openSettings(to: FeatureSettingsDestination(.menuBarOrganizer))
        }
    }

    // MARK: - AXExtrasMenuBar Enumeration (macOS 14–26 verified)

    private func captureSeparatorReferenceX() {
        if let frame = separatorItem?.button?.window?.frame, frame.width > 0, frame.width < 200 {
            cachedLastExpandedSeparatorX = frame.minX
        } else if let frame = toggleItem?.button?.window?.frame, frame.width > 0 {
            cachedLastExpandedSeparatorX = frame.minX
        }
    }

    private func currentTriggerAnchorFrame() -> CGRect {
        if let frame = toggleItem?.button?.window?.frame, frame.width > 0 {
            return frame
        }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let full = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return CGRect(x: full.maxX - 180, y: full.maxY - 28, width: 28, height: 24)
    }

    private func currentSeparatorCutoffX(fallbackAnchorFrame: CGRect) -> CGFloat {
        if let frame = separatorItem?.button?.window?.frame, frame.width > 0, frame.width < 200 {
            cachedLastExpandedSeparatorX = frame.minX
            return frame.minX
        }
        if let cached = cachedLastExpandedSeparatorX {
            return cached
        }
        return fallbackAnchorFrame.minX
    }

    private func refreshHiddenItems(separatorLeftX: CGFloat,
                                    completion: @escaping ([MenuBarHiddenLiveItem]) -> Void) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            !app.isTerminated && app.processIdentifier != ownPID
        }
        let appRecords: [(pid: pid_t, bundleID: String, name: String, icon: NSImage?)] = apps.map {
            ($0.processIdentifier, $0.bundleIdentifier ?? "", $0.localizedName ?? "", $0.icon)
        }

        axQueue.async {
            var liveByID: [String: (NSImage?, AXUIElement)] = [:]
            var descriptors: [MenuBarHiddenItemDescriptor] = []

            for rec in appRecords {
                let axApp = AXUIElementCreateApplication(rec.pid)
                AXUIElementSetMessagingTimeout(axApp, 0.25)
                var extrasRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(axApp, kAXExtrasMenuBarAttribute as CFString, &extrasRef) == .success,
                      let barRef = extrasRef,
                      CFGetTypeID(barRef) == AXUIElementGetTypeID() else { continue }
                let bar = barRef as! AXUIElement
                var childrenRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                      let children = childrenRef as? [AXUIElement], !children.isEmpty else { continue }

                for (idx, child) in children.enumerated() {
                    let frame = Self.axFrame(of: child)
                    let title = Self.axString(of: child, attr: kAXTitleAttribute)
                    let desc = Self.axString(of: child, attr: kAXDescriptionAttribute)
                    let id = "\(rec.pid):\(idx)"
                    let descriptor = MenuBarHiddenItemDescriptor(
                        id: id,
                        pid: rec.pid,
                        bundleIdentifier: rec.bundleID,
                        appName: rec.name.isEmpty ? rec.bundleID : rec.name,
                        title: title,
                        itemDescription: desc,
                        frame: frame,
                        axIndex: idx
                    )
                    descriptors.append(descriptor)
                    liveByID[id] = (rec.icon, child)
                }
            }

            let filtered = MenuBarOrganizerLayout.filterHiddenItems(
                descriptors,
                separatorLeftX: separatorLeftX,
                ownPID: ownPID
            )
            let result: [MenuBarHiddenLiveItem] = filtered.compactMap { desc in
                guard let pair = liveByID[desc.id] else { return nil }
                return MenuBarHiddenLiveItem(descriptor: desc, icon: pair.0, element: pair.1)
            }
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func resolveLiveElement(for descriptor: MenuBarHiddenItemDescriptor) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(descriptor.pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        var extrasRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXExtrasMenuBarAttribute as CFString, &extrasRef) == .success,
              let barRef = extrasRef,
              CFGetTypeID(barRef) == AXUIElementGetTypeID() else { return nil }
        let bar = barRef as! AXUIElement
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement], !children.isEmpty else { return nil }

        // Prefer matching by stable (title, description) so reordered menu bar items do not press the wrong icon.
        if !descriptor.title.isEmpty || !descriptor.itemDescription.isEmpty {
            if let exact = children.first(where: {
                Self.axString(of: $0, attr: kAXTitleAttribute) == descriptor.title
                    && Self.axString(of: $0, attr: kAXDescriptionAttribute) == descriptor.itemDescription
            }) {
                return exact
            }
        }
        guard children.indices.contains(descriptor.axIndex) else { return nil }
        return children[descriptor.axIndex]
    }

    private static func axFrame(of element: AXUIElement) -> CGRect {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef)
        var pt = CGPoint.zero
        var sz = CGSize.zero
        if let p = posRef, CFGetTypeID(p) == AXValueGetTypeID() {
            AXValueGetValue(p as! AXValue, .cgPoint, &pt)
        }
        if let s = sizeRef, CFGetTypeID(s) == AXValueGetTypeID() {
            AXValueGetValue(s as! AXValue, .cgSize, &sz)
        }
        return CGRect(origin: pt, size: sz)
    }

    private static func axString(of element: AXUIElement, attr: String) -> String {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
              let str = ref as? String else { return "" }
        return str
    }

    // MARK: - Enhanced Floating Popup Bar

    private func presentPopupPanel(anchorFrame: CGRect) {
        closePopup()
        let contentView = MenuBarEnhancedPopupView(
            service: self,
            onSelect: { [weak self] item in self?.invokeHiddenItem(item) },
            onExpandInline: { [weak self] in self?.expand(includeAlwaysHidden: false) },
            onOpenSettings: { [weak self] in
                self?.closePopup()
                if let delegate = NSApp.delegate as? AppDelegate {
                    delegate.openSettings(to: FeatureSettingsDestination(.menuBarOrganizer))
                }
            }
        )
        let hosting = NSHostingView(rootView: contentView)
        let fitting = hosting.fittingSize
        let size = CGSize(width: max(220, min(520, fitting.width)), height: max(48, min(320, fitting.height)))

        let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let fullFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visibleFrame = screen?.visibleFrame ?? fullFrame

        let panelRect = MenuBarOrganizerLayout.popupFrame(
            anchorFrame: anchorFrame,
            contentSize: size,
            screenVisibleFrame: visibleFrame,
            screenFullFrame: fullFrame
        )

        let panel = NSPanel(
            contentRect: panelRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.contentView = hosting
        panel.orderFrontRegardless()

        popupPanel = panel
        isPopupVisible = true
        updateStatusIcons()

        popupDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            let loc = NSEvent.mouseLocation
            if let frame = self.popupPanel?.frame, frame.contains(loc) { return }
            if let trig = self.toggleItem?.button?.window?.frame, trig.contains(loc) { return }
            self.closePopup()
            self.updateStatusIcons()
        }
        popupLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.closePopup()
                self?.updateStatusIcons()
                return nil
            }
            return event
        }
        if autoHideEnabled {
            startAutoHideMonitor()
        }
    }

    // MARK: - Auto-Hide & Hover Monitors

    private func startAutoHideMonitor(forceEvenIfSettingOff: Bool = false) {
        stopAutoHideTimer()
        guard autoHideEnabled || forceEvenIfSettingOff else { return }
        pendingAutoHideStart = nil
        let delay = autoHideDelay
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.isExpanded || self.isPopupVisible else {
                self.stopAutoHideTimer()
                return
            }
            let mouse = NSEvent.mouseLocation
            let screens = NSScreen.screens.map(\.frame)
            let inside = MenuBarOrganizerLayout.pointerInsideInteractiveRegion(
                mouse,
                screenFrames: screens,
                popupFrame: self.popupPanel?.frame
            )
            if inside {
                self.pendingAutoHideStart = nil
            } else {
                let now = Date()
                if let start = self.pendingAutoHideStart {
                    if now.timeIntervalSince(start) >= delay {
                        self.closePopup()
                        self.collapse(hideAlwaysHidden: true)
                    }
                } else {
                    self.pendingAutoHideStart = now
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        autoHideTimer = t
    }

    private func stopAutoHideTimer() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        pendingAutoHideStart = nil
    }

    private func syncHoverMonitor() {
        removeHoverMonitor()
        guard isRunning, mode == .enhanced, openOnHover else { return }
        hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            guard let self, self.isRunning, self.mode == .enhanced, self.openOnHover, !self.isPopupVisible else { return }
            guard let trigFrame = self.toggleItem?.button?.window?.frame else { return }
            let loc = NSEvent.mouseLocation
            if trigFrame.insetBy(dx: -4, dy: -4).contains(loc) {
                if self.hoverDwellWorkItem == nil {
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, !self.isPopupVisible else { return }
                        if let f = self.toggleItem?.button?.window?.frame,
                           f.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
                            self.openEnhancedPopup()
                        }
                        self.hoverDwellWorkItem = nil
                    }
                    self.hoverDwellWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
                }
            } else {
                self.hoverDwellWorkItem?.cancel()
                self.hoverDwellWorkItem = nil
            }
        }
    }

    private func removeHoverMonitor() {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        if let mon = hoverMonitor {
            NSEvent.removeMonitor(mon)
            hoverMonitor = nil
        }
    }

    // MARK: - Carbon Global Shortcut (no Accessibility required)

    private func registerGlobalHotKey() {
        unregisterGlobalHotKey()
        guard isRunning else { return }
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.menuBarOrganizerShortcut) ?? ""
        guard let shortcut = GlobalShortcut(storageValue: raw) else { return }

        if hotKeyHandler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData -> OSStatus in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                if let event {
                    GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                      EventParamType(typeEventHotKeyID), nil,
                                      MemoryLayout<EventHotKeyID>.size, nil, &id)
                }
                guard id.signature == MenuBarOrganizerService.hotKeySignature, id.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let svc = Unmanaged<MenuBarOrganizerService>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { svc.toggle() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandler)
        }
        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: 1)
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(shortcut.carbonKeyCode, shortcut.carbonModifiers, hotKeyID,
                               GetEventDispatcherTarget(), 0, &ref) == noErr {
            hotKeyRef = ref
        }
    }

    private func unregisterGlobalHotKey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func installScreenObserver() {
        removeScreenObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyDisplayTopologyRule()
        }
    }

    private func removeScreenObserver() {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
    }
}

/// Compact floating popup bar UI shown in Enhanced Mode directly beneath the trigger icon.
private struct MenuBarEnhancedPopupView: View {
    @ObservedObject var service: MenuBarOrganizerService
    @ObservedObject private var l10n = L10n.shared
    let onSelect: (MenuBarHiddenLiveItem) -> Void
    let onExpandInline: () -> Void
    let onOpenSettings: () -> Void

    private var strings: MenuBarOrganizerStrings { FeatureStrings.menuBarOrganizer(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if service.hiddenItems.isEmpty {
                Text(strings.noHiddenItems)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 260, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 42, maximum: 76), spacing: 6)], spacing: 6) {
                    ForEach(service.hiddenItems) { item in
                        Button {
                            onSelect(item)
                        } label: {
                            HStack(spacing: 4) {
                                if let icon = item.icon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 18, height: 18)
                                } else {
                                    Image(systemName: "app.fill")
                                        .font(.system(size: 14))
                                }
                                if let badge = item.descriptor.shortBadgeText {
                                    Text(badge)
                                        .font(.system(size: 11, weight: .semibold))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(item.descriptor.displayLabel)
                    }
                }
                .frame(minWidth: 220, maxWidth: 460)
            }

            Divider()

            HStack(spacing: 10) {
                Text(String(format: strings.hiddenCountFormat, service.hiddenItems.count))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(strings.expandInlineAction) { onExpandInline() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        }
        .padding(4)
    }
}
