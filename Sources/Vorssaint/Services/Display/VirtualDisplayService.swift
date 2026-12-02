// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import CoreGraphics
import CSystemBridge
import Foundation

/// Single source of truth for MacSuite's software Virtual Display (`CGVirtualDisplay`).
/// Enables headless Macs (no HDMI/DP dummy plug, no powered-on monitor) to stream ultrawide,
/// super-ultrawide, MacBook 16:10, 16:9, HiDPI, and custom resolutions over RustDesk / VNC.
final class VirtualDisplayService: ObservableObject {
    static let shared = VirtualDisplayService()

    let isSupported: Bool = macsuite_virtual_display_is_supported()

    @Published private(set) var activationMode: VirtualDisplayActivationMode = .off
    @Published private(set) var isActive: Bool = false
    @Published private(set) var activeDisplayID: CGDirectDisplayID?
    @Published private(set) var activeMaxPixelTier: VirtualDisplayMaxPixelTier?
    @Published private(set) var physicalDisplayCount: Int = 0
    @Published private(set) var targetWidth: Int = VirtualDisplayPresetCatalog.defaultWidth
    @Published private(set) var targetHeight: Int = VirtualDisplayPresetCatalog.defaultHeight
    @Published private(set) var targetHiDPI: Bool = VirtualDisplayPresetCatalog.defaultHiDPI
    @Published private(set) var targetHz: Int = VirtualDisplayPresetCatalog.defaultHz
    @Published private(set) var customResolutions: [VirtualDisplayCustomResolution] = []
    @Published private(set) var lastError: String?
    @Published private(set) var statusNote: String?
    @Published private(set) var isTransitioning: Bool = false

    private struct TargetSpec: Equatable {
        let width: Int
        let height: Int
        let hiDPI: Bool
        let hz: Int

        static let safeFallback = TargetSpec(
            width: VirtualDisplayPresetCatalog.safeFallbackWidth,
            height: VirtualDisplayPresetCatalog.safeFallbackHeight,
            hiDPI: false,
            hz: 60
        )
    }

    private struct CreationContext {
        let desired: TargetSpec
        /// When non-nil, the applied mode enters a 15-second rollback countdown reverting to this mode.
        let rollbackTarget: TargetSpec?
        /// Saved custom resolution list prior to a newly added custom resolution, used to restore if recreate fails.
        let previousCustomResolutions: [VirtualDisplayCustomResolution]?
        /// Prevents infinite recursion if restoring the previous virtual display also fails.
        let isRecoveryFallback: Bool
    }

    private var handle: MacSuiteVirtualDisplayRef?
    private var activeToken: UInt64 = 0
    private var isStarted: Bool = false
    private var isReconfigCallbackRegistered: Bool = false
    private var wakeObserver: NSObjectProtocol?
    private var reconcileWorkItem: DispatchWorkItem?
    private var settleWorkItem: DispatchWorkItem?
    private var recoveryWorkItem: DispatchWorkItem?
    private var selfMutationSuppressUntil: Date = .distantPast
    private var recoveryPolicy = VirtualDisplayRecoveryPolicy()

    /// Last user-confirmed resolution persisted in UserDefaults. Never overwritten by staged or
    /// unconfirmed trial selections, guaranteeing safe recovery and rollback baselines.
    private var confirmedTargetSpec: TargetSpec = TargetSpec(
        width: VirtualDisplayPresetCatalog.defaultWidth,
        height: VirtualDisplayPresetCatalog.defaultHeight,
        hiDPI: VirtualDisplayPresetCatalog.defaultHiDPI,
        hz: VirtualDisplayPresetCatalog.defaultHz
    )
    /// Tracks a user-picked resolution selected while the virtual display was inactive.
    /// Applied under 15-second rollback protection on first activation and persisted only after Keep.
    private var pendingUnconfirmedTarget: TargetSpec?
    /// Tracks whether the live handle still needs its initial post-creation mode commit.
    private var needsInitialModeApply: Bool = false
    private var activeCreationContext: CreationContext?

    /// Hysteresis delay for automatic physical-monitor/headless transitions to avoid wake flapping.
    private static let headlessHysteresisSeconds: TimeInterval = 3.0
    private static let wakeReconcileDelaySeconds: TimeInterval = 3.5

    private init() {
        loadPreferences()
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        loadPreferences()
        guard isSupported else { return }

        if !isReconfigCallbackRegistered {
            let err = CGDisplayRegisterReconfigurationCallback(Self.reconfigurationTrampoline, nil)
            isReconfigCallbackRegistered = (err == .success)
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleReconcile(delay: Self.wakeReconcileDelaySeconds)
            }
        }
        reconcileNow()
    }

    func stop() {
        guard isStarted || handle != nil else { return }
        isStarted = false
        cancelPendingTimers()
        if isReconfigCallbackRegistered {
            CGDisplayRemoveReconfigurationCallback(Self.reconfigurationTrampoline, nil)
            isReconfigCallbackRegistered = false
        }
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        teardownHandle()
        setTransitioning(false)
    }

    // MARK: - User Actions

    func setActivationMode(_ mode: VirtualDisplayActivationMode) {
        let isKo = L10n.shared.language == .ko
        guard isSupported else {
            lastError = isKo
                ? "이 macOS 버전에서는 가상 디스플레이 API를 사용할 수 없습니다."
                : "Virtual display API is unavailable on this macOS version."
            return
        }
        lastError = nil
        statusNote = nil
        recoveryPolicy.reset()
        // Only cancel scheduled reconcile/recovery timers; preserve in-flight settle if handle stays needed.
        reconcileWorkItem?.cancel()
        reconcileWorkItem = nil
        recoveryWorkItem?.cancel()
        recoveryWorkItem = nil

        if activationMode != mode {
            activationMode = mode
        }
        UserDefaults.standard.set(mode.rawValue, forKey: DefaultsKey.virtualDisplayActivationMode)

        if !isStarted && AppFeature.displayMode.isAvailable {
            start()
            return
        }
        reconcileNow()
    }

    /// Selects a built-in preset. When active, applies immediately under 15-second rollback
    /// protection (floating confirmation HUD). When inactive, stages as pending target to be
    /// applied under 15-second rollback on first activation.
    func selectPreset(_ preset: VirtualDisplayPreset, hiDPI: Bool? = nil, hz: Int? = nil) {
        let desiredHiDPI = hiDPI ?? preset.defaultHiDPI
        let desiredHz = hz ?? targetHz
        applyOrStageResolution(
            width: preset.width,
            height: preset.height,
            hiDPI: desiredHiDPI,
            hz: desiredHz,
            activateIfOff: false
        )
    }

    /// Quick-strip helper: selects a preset and, if virtual display is currently Off, automatically
    /// enables `.autoWhenHeadless` (or `.alwaysOn` if a physical display is present) and applies
    /// the preset under 15-second rollback protection back to safe 1920×1080.
    func quickSelectPreset(_ preset: VirtualDisplayPreset) {
        guard !isTransitioning else { return }
        applyOrStageResolution(
            width: preset.width,
            height: preset.height,
            hiDPI: preset.defaultHiDPI,
            hz: targetHz,
            activateIfOff: true
        )
    }

    private func liveOrTargetSpec() -> TargetSpec {
        if let id = activeDisplayID,
           let cur = DisplayModeService.shared.displays.first(where: { $0.displayID == id })?.currentMode {
            return TargetSpec(
                width: cur.logicalWidth,
                height: cur.logicalHeight,
                hiDPI: cur.isHiDPI,
                hz: cur.roundedHz
            )
        }
        return TargetSpec(width: targetWidth, height: targetHeight, hiDPI: targetHiDPI, hz: targetHz)
    }

    func setHiDPI(_ enabled: Bool) {
        let cur = liveOrTargetSpec()
        guard enabled != cur.hiDPI || !isActive else { return }
        applyOrStageResolution(
            width: cur.width,
            height: cur.height,
            hiDPI: enabled,
            hz: cur.hz,
            activateIfOff: false
        )
    }

    func setRefreshRate(_ hz: Int) {
        let normalized = hz >= 100 ? 120 : 60
        let cur = liveOrTargetSpec()
        guard normalized != cur.hz || !isActive else { return }
        applyOrStageResolution(
            width: cur.width,
            height: cur.height,
            hiDPI: cur.hiDPI,
            hz: normalized,
            activateIfOff: false
        )
    }

    /// Validates, saves, and applies a custom resolution. Recreates the virtual display cleanly
    /// only if the requested custom size is not already exposed in the live mode table, with full
    /// automatic recovery back to the prior display if recreation fails.
    func addAndApplyCustomResolution(widthText: String, heightText: String) -> Bool {
        let isKo = L10n.shared.language == .ko
        guard !isTransitioning else { return false }
        lastError = nil
        statusNote = nil
        switch VirtualDisplayCustomResolution.validate(widthText: widthText, heightText: heightText) {
        case .failure(let err):
            lastError = err.message(korean: isKo)
            return false
        case .success(let valid):
            let previousList = customResolutions
            var updated = customResolutions
            if !updated.contains(valid) {
                if updated.count >= VirtualDisplayCustomResolution.maxSavedCount {
                    lastError = isKo
                        ? "사용자 지정 해상도는 최대 \(VirtualDisplayCustomResolution.maxSavedCount)개까지 저장할 수 있습니다."
                        : "You can save up to \(VirtualDisplayCustomResolution.maxSavedCount) custom resolutions."
                    return false
                }
                updated.append(valid)
                customResolutions = VirtualDisplayCustomResolution.deduplicated(updated)
                persistCustomResolutions()
            }
            applyCustomResolution(valid, previousListForRecovery: previousList)
            return true
        }
    }

    func applyCustomResolution(
        _ custom: VirtualDisplayCustomResolution,
        previousListForRecovery: [VirtualDisplayCustomResolution]? = nil
    ) {
        let isKo = L10n.shared.language == .ko
        guard !isTransitioning else { return }
        lastError = nil
        statusNote = nil

        guard isActive, let displayID = activeDisplayID else {
            stageUnconfirmedTarget(TargetSpec(width: custom.width, height: custom.height, hiDPI: false, hz: 60))
            statusNote = isKo
                ? "가상 디스플레이 활성화 시 \(custom.resolutionLabel) (15초 확인 보호)로 전환됩니다."
                : "\(custom.resolutionLabel) will apply with 15s rollback protection when activated."
            return
        }

        // Fast path: if the mode already exists in the live display, switch directly without recreate.
        let liveModes = usableModes(for: displayID)
        if let match = VirtualDisplayModeMatcher.match(
            width: custom.width,
            height: custom.height,
            preferHiDPI: targetHiDPI,
            preferHz: targetHz,
            in: liveModes
        ) {
            statusNote = match.fallbackNote(korean: isKo)
            DisplayModeService.shared.refresh()
            DisplayModeService.shared.applyMode(match.mode, to: displayID, showFloatingHUD: true)
            return
        }

        // Slow path: custom resolution is newly added and requires virtual display recreation.
        // First revert any pending trial change on OTHER displays so we never drop an unrelated rollback.
        guard DisplayModeService.shared.revertPendingRevertIfOtherDisplay(displayID) else {
            lastError = isKo
                ? "다른 모니터의 이전 화면 변경을 되돌리지 못해 사용자 지정 해상도 적용을 취소했습니다."
                : "Could not revert a pending change on another monitor; cancelled custom resolution recreate."
            return
        }

        // Always roll back to the last confirmed working mode if a trial countdown is currently active
        // on this virtual display, so an unconfirmed trial mode can never become the recovery baseline.
        let priorSpec = DisplayModeService.shared.hasPendingRevert(for: displayID)
            ? confirmedTargetSpec
            : liveOrTargetSpec()
        let context = CreationContext(
            desired: TargetSpec(width: custom.width, height: custom.height, hiDPI: false, hz: 60),
            rollbackTarget: priorSpec,
            previousCustomResolutions: previousListForRecovery ?? customResolutions,
            isRecoveryFallback: false
        )
        activateVirtualDisplay(context: context)
    }

    func removeCustomResolution(_ custom: VirtualDisplayCustomResolution) {
        guard !isTransitioning else { return }
        let filtered = customResolutions.filter { $0 != custom }
        guard filtered != customResolutions else { return }
        customResolutions = filtered
        persistCustomResolutions()
    }

    func makeVirtualDisplayMain() {
        let isKo = L10n.shared.language == .ko
        lastError = nil
        guard isActive, let displayID = activeDisplayID else {
            lastError = isKo
                ? "가상 디스플레이가 활성화되어 있지 않습니다."
                : "Virtual display is not active."
            return
        }
        if CGDisplayIsMain(displayID) != 0 {
            statusNote = isKo
                ? "이미 가상 디스플레이가 주 디스플레이입니다."
                : "Virtual display is already the main display."
            return
        }
        DisplayModeService.shared.makeDisplayMainWithRollback(
            displayID: displayID,
            displayName: VirtualDisplayIdentity.displayName
        )
    }

    func resetToSafeDefault() {
        applyOrStageResolution(
            width: VirtualDisplayPresetCatalog.safeFallbackWidth,
            height: VirtualDisplayPresetCatalog.safeFallbackHeight,
            hiDPI: false,
            hz: 60,
            activateIfOff: false
        )
    }

    /// Called by `DisplayModeService.keepPendingMode()` when a trial mode on the virtual display
    /// is confirmed by the user, persisting it cleanly in MacSuite preferences.
    func confirmAppliedMode(width: Int, height: Int, isHiDPI: Bool, hz: Int) {
        pendingUnconfirmedTarget = nil
        saveConfirmedTargetPreferences(width: width, height: height, hiDPI: isHiDPI, hz: hz)
        statusNote = nil
        lastError = nil
    }

    /// Called by `DisplayModeService` when a trial mode on the virtual display is reverted,
    /// discarding any staged unconfirmed target and restoring confirmed preferences in memory.
    func revertStagedTargetToConfirmedPreferences() {
        pendingUnconfirmedTarget = nil
        loadPreferences()
    }

    func isVirtualDisplayID(_ displayID: CGDirectDisplayID) -> Bool {
        if let activeDisplayID, activeDisplayID == displayID {
            return true
        }
        return VirtualDisplayIdentity.isMacSuiteVirtualDisplay(
            vendor: CGDisplayVendorNumber(displayID),
            model: CGDisplayModelNumber(displayID),
            serial: CGDisplaySerialNumber(displayID)
        )
    }

    // MARK: - Reconciliation & Topology Observation

    func reconcileNow() {
        reconcileWorkItem?.cancel()
        reconcileWorkItem = nil
        guard isSupported else { return }

        let snapshots = Self.captureDisplaySnapshots()
        let physCount = VirtualDisplayDetector.physicalDisplayCount(
            in: snapshots,
            activeVirtualDisplayID: activeDisplayID
        )
        if physicalDisplayCount != physCount {
            physicalDisplayCount = physCount
        }
        let hasPhysical = physCount > 0

        let shouldBeActive: Bool
        switch activationMode {
        case .off:
            shouldBeActive = false
        case .alwaysOn:
            shouldBeActive = true
        case .autoWhenHeadless:
            shouldBeActive = !hasPhysical
        }

        if !shouldBeActive {
            if handle != nil || isActive || isTransitioning {
                teardownHandle()
                setTransitioning(false)
                DisplayModeService.shared.refresh()
            }
            return
        }

        // Virtual display should be active.
        if handle != nil && isCurrentHandleOnline() {
            // If an earlier creation is still awaiting its initial mode commit, ensure settle keeps running
            // (and never leave isTransitioning stuck true without an active settle timer).
            if needsInitialModeApply, let id = activeDisplayID, let ctx = activeCreationContext {
                if settleWorkItem == nil {
                    setTransitioning(true)
                    waitForModesAndApplyTarget(
                        token: activeToken,
                        displayID: id,
                        tierIndex: activeMaxPixelTier.flatMap { VirtualDisplayMaxPixelTier.fallbackTiers.firstIndex(of: $0) } ?? 0,
                        attempt: 0,
                        context: ctx
                    )
                }
            } else if isTransitioning && settleWorkItem == nil {
                setTransitioning(false)
            }
            return
        }

        // Need to create the virtual display. If user staged an unconfirmed target while inactive,
        // apply it under 15-second rollback protection targeting safe 1920x1080.
        let context: CreationContext
        if let staged = pendingUnconfirmedTarget {
            context = CreationContext(
                desired: staged,
                rollbackTarget: .safeFallback,
                previousCustomResolutions: nil,
                isRecoveryFallback: false
            )
        } else {
            context = CreationContext(
                desired: confirmedTargetSpec,
                rollbackTarget: nil,
                previousCustomResolutions: nil,
                isRecoveryFallback: false
            )
        }
        activateVirtualDisplay(context: context)
    }

    private func scheduleReconcile(delay: TimeInterval) {
        reconcileWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.reconcileNow()
        }
        reconcileWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private static let reconfigurationTrampoline: CGDisplayReconfigurationCallBack = { _, flags, _ in
        // Ignore begin-transaction notifications; only react once WindowServer commits topology changes.
        if flags.contains(.beginConfigurationFlag) { return }
        let topologyFlags: CGDisplayChangeSummaryFlags = [
            .addFlag, .removeFlag, .enabledFlag, .disabledFlag,
            .mirrorFlag, .unMirrorFlag, .setMainFlag
        ]
        guard !flags.intersection(topologyFlags).isEmpty else { return }
        DispatchQueue.main.async {
            VirtualDisplayService.shared.handleDisplayReconfiguration()
        }
    }

    private func handleDisplayReconfiguration() {
        guard isStarted, isSupported else { return }
        let snapshots = Self.captureDisplaySnapshots()
        let physCount = VirtualDisplayDetector.physicalDisplayCount(
            in: snapshots,
            activeVirtualDisplayID: activeDisplayID
        )
        if physicalDisplayCount != physCount {
            physicalDisplayCount = physCount
        }
        if let delay = VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: activationMode,
            now: Date(),
            suppressUntil: selfMutationSuppressUntil,
            isHandleOnline: handle != nil && isCurrentHandleOnline(),
            headlessHysteresis: Self.headlessHysteresisSeconds
        ) {
            scheduleReconcile(delay: delay)
        }
    }

    private static let terminationTrampoline: MacSuiteVirtualDisplayTerminationCallback = { token, displayID in
        DispatchQueue.main.async {
            VirtualDisplayService.shared.handleUnexpectedTermination(token: token, displayID: displayID)
        }
    }

    private func handleUnexpectedTermination(token: UInt64, displayID: UInt32) {
        guard isStarted, token == activeToken, activationMode != .off else { return }
        teardownHandle()
        setTransitioning(false)
        DisplayModeService.shared.refresh()

        let isKo = L10n.shared.language == .ko
        if let delay = recoveryPolicy.recordTermination(at: Date()) {
            statusNote = isKo
                ? "가상 디스플레이가 WindowServer에 의해 종료되어 \(Int(delay))초 후 자동 복구합니다."
                : "Virtual display ended by WindowServer; recovering in \(Int(delay))s."
            recoveryWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.reconcileNow()
            }
            recoveryWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        } else {
            activationMode = .off
            UserDefaults.standard.set(VirtualDisplayActivationMode.off.rawValue, forKey: DefaultsKey.virtualDisplayActivationMode)
            statusNote = nil
            lastError = isKo
                ? "WindowServer가 가상 디스플레이를 반복 종료하여 안전을 위해 자동 비활성화했습니다 (ID \(displayID))."
                : "WindowServer repeatedly terminated the virtual display; disabled automatically for safety (ID \(displayID))."
        }
    }

    // MARK: - Creation & Mode Application

    private func applyOrStageResolution(
        width: Int,
        height: Int,
        hiDPI: Bool,
        hz: Int,
        activateIfOff: Bool
    ) {
        let isKo = L10n.shared.language == .ko
        lastError = nil
        statusNote = nil

        if !isActive {
            let staged = TargetSpec(width: width, height: height, hiDPI: hiDPI, hz: hz)
            stageUnconfirmedTarget(staged)
            if activateIfOff && activationMode == .off {
                let snapshots = Self.captureDisplaySnapshots()
                let hasPhysical = VirtualDisplayDetector.hasPhysicalDisplay(
                    in: snapshots,
                    activeVirtualDisplayID: nil
                )
                setActivationMode(hasPhysical ? .alwaysOn : .autoWhenHeadless)
                return
            }
            statusNote = isKo
                ? "활성화 시 \(width)×\(height) \(hiDPI ? "HiDPI" : "1x") · \(hz)Hz (15초 확인 보호)로 적용됩니다."
                : "Will apply \(width)×\(height) \(hiDPI ? "HiDPI" : "1x") · \(hz)Hz with 15s rollback on activation."
            return
        }

        guard let displayID = activeDisplayID else { return }
        let modes = usableModes(for: displayID)
        guard let match = VirtualDisplayModeMatcher.match(
            width: width,
            height: height,
            preferHiDPI: hiDPI,
            preferHz: hz,
            in: modes
        ) else {
            lastError = isKo
                ? "\(width)×\(height) 해상도는 현재 Mac GPU 파이프 한도에서 사용할 수 없습니다."
                : "\(width)×\(height) is not available under this Mac's display pipe limit."
            return
        }

        statusNote = match.fallbackNote(korean: isKo)
        DisplayModeService.shared.refresh()
        DisplayModeService.shared.applyMode(match.mode, to: displayID, showFloatingHUD: true)
    }

    private func activateVirtualDisplay(context: CreationContext) {
        guard isSupported else { return }
        settleWorkItem?.cancel()
        settleWorkItem = nil
        teardownHandle()
        activeCreationContext = context
        needsInitialModeApply = true
        setTransitioning(true)
        if !context.isRecoveryFallback {
            lastError = nil
        }

        attemptCreateTier(tierIndex: 0, context: context)
    }

    private func attemptCreateTier(tierIndex: Int, context: CreationContext) {
        let tiers = VirtualDisplayMaxPixelTier.fallbackTiers
        let isKo = L10n.shared.language == .ko
        guard tierIndex < tiers.count else {
            handleTotalCreationFailure(context: context, isKo: isKo)
            return
        }

        let tier = tiers[tierIndex]
        // Always include the rollback baseline and desired resolution in the recreated mode table
        // even if a previously confirmed custom resolution was just deleted from saved presets.
        var requiredResolutions: [VirtualDisplayCustomResolution] = [
            VirtualDisplayCustomResolution(width: context.desired.width, height: context.desired.height)
        ]
        if let rollback = context.rollbackTarget {
            requiredResolutions.append(
                VirtualDisplayCustomResolution(width: rollback.width, height: rollback.height)
            )
        }
        let specs = VirtualDisplayPresetCatalog.modeSpecs(
            for: tier,
            customResolutions: customResolutions,
            extraRequiredResolutions: requiredResolutions
        )
        guard !specs.isEmpty else {
            attemptCreateTier(tierIndex: tierIndex + 1, context: context)
            return
        }

        let cSpecs: [MacSuiteVirtualDisplayModeSpec] = specs.map {
            MacSuiteVirtualDisplayModeSpec(width: $0.width, height: $0.height, refresh_rate: $0.refreshRate)
        }

        activeToken &+= 1
        let token = activeToken
        selfMutationSuppressUntil = Date().addingTimeInterval(1.5)

        var createdID: UInt32 = 0
        let createdRef: MacSuiteVirtualDisplayRef? = VirtualDisplayIdentity.displayName.withCString { namePtr in
            cSpecs.withUnsafeBufferPointer { buf in
                var config = MacSuiteVirtualDisplayConfig(
                    name: namePtr,
                    vendor_id: VirtualDisplayIdentity.vendorID,
                    product_id: VirtualDisplayIdentity.productID,
                    serial_number: VirtualDisplayIdentity.serialNumber,
                    max_pixels_wide: tier.maxPixelsWide,
                    max_pixels_high: tier.maxPixelsHigh,
                    width_mm: 600.0,
                    height_mm: 340.0,
                    hi_dpi: true,
                    rotation: 0,
                    modes: buf.baseAddress,
                    mode_count: Int32(buf.count)
                )
                return macsuite_virtual_display_create(&config, Self.terminationTrampoline, token, &createdID)
            }
        }

        guard let ref = createdRef, createdID != 0 else {
            attemptCreateTier(tierIndex: tierIndex + 1, context: context)
            return
        }

        handle = ref
        activeDisplayID = CGDirectDisplayID(createdID)
        activeMaxPixelTier = tier
        isActive = true
        needsInitialModeApply = true

        waitForModesAndApplyTarget(
            token: token,
            displayID: CGDirectDisplayID(createdID),
            tierIndex: tierIndex,
            attempt: 0,
            context: context
        )
    }

    private func waitForModesAndApplyTarget(
        token: UInt64,
        displayID: CGDirectDisplayID,
        tierIndex: Int,
        attempt: Int,
        context: CreationContext
    ) {
        guard token == activeToken, handle != nil else { return }

        let modes = usableModes(for: displayID)
        if !modes.isEmpty {
            let isKo = L10n.shared.language == .ko
            let desiredMatch = VirtualDisplayModeMatcher.match(
                width: context.desired.width,
                height: context.desired.height,
                preferHiDPI: context.desired.hiDPI,
                preferHz: context.desired.hz,
                in: modes
            )
            let safeMatch = VirtualDisplayModeMatcher.match(
                width: TargetSpec.safeFallback.width,
                height: TargetSpec.safeFallback.height,
                preferHiDPI: false,
                preferHz: 60,
                in: modes
            )

            DisplayModeService.shared.refresh()

            var appliedSuccessfully = false
            if let rollback = context.rollbackTarget {
                if let chosen = desiredMatch {
                    let rollbackMode = VirtualDisplayModeMatcher.bestMatch(
                        width: rollback.width,
                        height: rollback.height,
                        preferHiDPI: rollback.hiDPI,
                        preferHz: rollback.hz,
                        in: modes
                    ) ?? safeMatch?.mode

                    if let rollbackMode,
                       DisplayModeService.shared.applyVirtualModeWithExplicitRollback(
                           chosen.mode,
                           rollbackTo: rollbackMode,
                           displayID: displayID
                       ) {
                        appliedSuccessfully = true
                        statusNote = chosen.fallbackNote(korean: isKo)
                    }
                }

                if !appliedSuccessfully {
                    if context.previousCustomResolutions != nil {
                        // Custom recreate failed to expose or safely apply the requested mode:
                        // restore the previous custom list and previously working display explicitly.
                        teardownHandle()
                        handleTotalCreationFailure(context: context, isKo: isKo)
                        return
                    }
                    // Staged first activation from Off: revert staged target and fall back cleanly to safe 1080p.
                    revertStagedTargetToConfirmedPreferences()
                    if let safe = safeMatch,
                       DisplayModeService.shared.applyVirtualModeSilently(safe.mode, to: displayID) {
                        appliedSuccessfully = true
                        lastError = isKo
                            ? "\(context.desired.width)×\(context.desired.height) 적용에 실패하여 안전 해상도(\(safe.mode.shortSummary))로 전환했습니다."
                            : "Failed to apply \(context.desired.width)×\(context.desired.height); started at safe fallback (\(safe.mode.shortSummary))."
                    }
                }
            } else {
                if let chosen = desiredMatch,
                   DisplayModeService.shared.applyVirtualModeSilently(chosen.mode, to: displayID) {
                    appliedSuccessfully = true
                    statusNote = chosen.fallbackNote(korean: isKo)
                    if !context.isRecoveryFallback {
                        saveConfirmedTargetPreferences(
                            width: chosen.mode.logicalWidth,
                            height: chosen.mode.logicalHeight,
                            hiDPI: chosen.mode.isHiDPI,
                            hz: chosen.mode.roundedHz
                        )
                    }
                } else if let safe = safeMatch,
                          DisplayModeService.shared.applyVirtualModeSilently(safe.mode, to: displayID) {
                    appliedSuccessfully = true
                    statusNote = isKo
                        ? "요청한 해상도를 적용할 수 없어 안전 해상도(\(safe.mode.shortSummary))로 시작했습니다."
                        : "Requested resolution could not be applied; started at safe fallback (\(safe.mode.shortSummary))."
                }
            }

            if !appliedSuccessfully {
                // Never leave WindowServer on an unverified initial 8K mode; fall back to next lower tier.
                teardownHandle()
                attemptCreateTier(tierIndex: tierIndex + 1, context: context)
                return
            }

            needsInitialModeApply = false
            activeCreationContext = nil
            pendingUnconfirmedTarget = nil
            settleWorkItem = nil
            selfMutationSuppressUntil = Date().addingTimeInterval(0.8)
            setTransitioning(false)
            DisplayModeService.shared.refresh()
            return
        }

        if attempt >= 30 {
            // WindowServer failed to materialize modes on this pixel tier; try the next lower tier.
            teardownHandle()
            attemptCreateTier(tierIndex: tierIndex + 1, context: context)
            return
        }

        let item = DispatchWorkItem { [weak self] in
            self?.waitForModesAndApplyTarget(
                token: token,
                displayID: displayID,
                tierIndex: tierIndex,
                attempt: attempt + 1,
                context: context
            )
        }
        settleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: item)
    }

    private func handleTotalCreationFailure(context: CreationContext, isKo: Bool) {
        needsInitialModeApply = false
        activeCreationContext = nil

        // If a custom resolution recreate failed, automatically restore the previously working
        // virtual display so a headless RustDesk user never loses their screen.
        if !context.isRecoveryFallback, let rollback = context.rollbackTarget {
            if let previousList = context.previousCustomResolutions {
                customResolutions = previousList
                persistCustomResolutions()
            }
            lastError = isKo
                ? "\(context.desired.width)×\(context.desired.height) 구성에 실패하여 이전 가상 디스플레이(\(rollback.width)×\(rollback.height))로 자동 복구합니다."
                : "Failed to configure \(context.desired.width)×\(context.desired.height); restoring previous virtual display (\(rollback.width)×\(rollback.height))."
            let recoveryContext = CreationContext(
                desired: rollback,
                rollbackTarget: nil,
                previousCustomResolutions: nil,
                isRecoveryFallback: true
            )
            activateVirtualDisplay(context: recoveryContext)
            return
        }

        setTransitioning(false)
        lastError = isKo
            ? "가상 디스플레이를 생성하지 못했습니다. macOS가 모든 해상도 단계를 거부했습니다."
            : "Failed to create virtual display across all supported pixel tiers."
        DisplayModeService.shared.refresh()
    }

    private func teardownHandle() {
        settleWorkItem?.cancel()
        settleWorkItem = nil
        needsInitialModeApply = false
        activeCreationContext = nil
        activeToken &+= 1
        if let dyingID = activeDisplayID {
            let hadPendingTrial = DisplayModeService.shared.hasPendingRevert(for: dyingID)
            DisplayModeService.shared.clearPendingRevertIfTargeting(dyingID)
            if hadPendingTrial {
                // Discard any unconfirmed staged resolution so a subsequent reactivation
                // never promotes an unconfirmed trial into a silent default.
                revertStagedTargetToConfirmedPreferences()
            }
        }
        if let existing = handle {
            selfMutationSuppressUntil = Date().addingTimeInterval(1.2)
            handle = nil
            macsuite_virtual_display_destroy(existing)
        }
        if isActive { isActive = false }
        if activeDisplayID != nil { activeDisplayID = nil }
        if activeMaxPixelTier != nil { activeMaxPixelTier = nil }
    }

    private func cancelPendingTimers() {
        reconcileWorkItem?.cancel()
        reconcileWorkItem = nil
        settleWorkItem?.cancel()
        settleWorkItem = nil
        recoveryWorkItem?.cancel()
        recoveryWorkItem = nil
    }

    private func setTransitioning(_ value: Bool) {
        if isTransitioning != value {
            isTransitioning = value
        }
    }

    private func isCurrentHandleOnline() -> Bool {
        guard let id = activeDisplayID else { return false }
        return CGDisplayIsOnline(id) != 0 && CGDisplayIsActive(id) != 0
    }

    private func usableModes(for displayID: CGDirectDisplayID) -> [DisplayModeDescriptor] {
        let options: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any] as CFDictionary
        guard let rawModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return []
        }
        let kDisplayModeNativeFlag: UInt32 = 0x0200_0000
        let descs: [DisplayModeDescriptor] = rawModes.compactMap { mode in
            guard mode.isUsableForDesktopGUI() else { return nil }
            return DisplayModeDescriptor(
                logicalWidth: mode.width,
                logicalHeight: mode.height,
                pixelWidth: mode.pixelWidth,
                pixelHeight: mode.pixelHeight,
                refreshRateHz: mode.refreshRate,
                isNative: (mode.ioFlags & kDisplayModeNativeFlag) != 0,
                ioModeID: mode.ioDisplayModeID
            )
        }
        return DisplayModeCatalog.deduplicateAndSort(descs, includeStandard: true)
    }

    static func captureDisplaySnapshots() -> [DisplayIdentitySnapshot] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else {
            return []
        }
        var result: [DisplayIdentitySnapshot] = []
        result.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let id = ids[i]
            result.append(DisplayIdentitySnapshot(
                displayID: id,
                vendorID: CGDisplayVendorNumber(id),
                modelID: CGDisplayModelNumber(id),
                serialNumber: CGDisplaySerialNumber(id),
                isActive: CGDisplayIsActive(id) != 0,
                isAsleep: CGDisplayIsAsleep(id) != 0,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                mirrorsDisplayID: CGDisplayMirrorsDisplay(id)
            ))
        }
        return result
    }

    // MARK: - Persistence

    private func loadPreferences() {
        let defaults = UserDefaults.standard
        let rawMode = defaults.string(forKey: DefaultsKey.virtualDisplayActivationMode) ?? "off"
        let parsedMode = VirtualDisplayActivationMode(rawValue: rawMode) ?? .off
        if activationMode != parsedMode { activationMode = parsedMode }

        let w = defaults.integer(forKey: DefaultsKey.virtualDisplayTargetWidth)
        let h = defaults.integer(forKey: DefaultsKey.virtualDisplayTargetHeight)
        let validW = (w >= VirtualDisplayCustomResolution.minWidth && w <= VirtualDisplayCustomResolution.maxWidth)
            ? w : VirtualDisplayPresetCatalog.defaultWidth
        let validH = (h >= VirtualDisplayCustomResolution.minHeight && h <= VirtualDisplayCustomResolution.maxHeight)
            ? h : VirtualDisplayPresetCatalog.defaultHeight
        if targetWidth != validW { targetWidth = validW }
        if targetHeight != validH { targetHeight = validH }

        let hiDPI = defaults.bool(forKey: DefaultsKey.virtualDisplayTargetHiDPI)
        if targetHiDPI != hiDPI { targetHiDPI = hiDPI }

        let hz = defaults.integer(forKey: DefaultsKey.virtualDisplayTargetHz)
        let validHz = hz >= 100 ? 120 : 60
        if targetHz != validHz { targetHz = validHz }

        confirmedTargetSpec = TargetSpec(width: validW, height: validH, hiDPI: hiDPI, hz: validHz)

        let decodedCustom = VirtualDisplayCustomResolution.decodeList(
            defaults.string(forKey: DefaultsKey.virtualDisplayCustomResolutions)
        )
        if customResolutions != decodedCustom { customResolutions = decodedCustom }
    }

    private func stageUnconfirmedTarget(_ spec: TargetSpec) {
        pendingUnconfirmedTarget = spec
        if targetWidth != spec.width { targetWidth = spec.width }
        if targetHeight != spec.height { targetHeight = spec.height }
        if targetHiDPI != spec.hiDPI { targetHiDPI = spec.hiDPI }
        if targetHz != spec.hz { targetHz = spec.hz }
    }

    private func saveConfirmedTargetPreferences(width: Int, height: Int, hiDPI: Bool, hz: Int) {
        confirmedTargetSpec = TargetSpec(width: width, height: height, hiDPI: hiDPI, hz: hz)
        if targetWidth != width { targetWidth = width }
        if targetHeight != height { targetHeight = height }
        if targetHiDPI != hiDPI { targetHiDPI = hiDPI }
        if targetHz != hz { targetHz = hz }
        let defaults = UserDefaults.standard
        defaults.set(width, forKey: DefaultsKey.virtualDisplayTargetWidth)
        defaults.set(height, forKey: DefaultsKey.virtualDisplayTargetHeight)
        defaults.set(hiDPI, forKey: DefaultsKey.virtualDisplayTargetHiDPI)
        defaults.set(hz, forKey: DefaultsKey.virtualDisplayTargetHz)
    }

    private func persistCustomResolutions() {
        UserDefaults.standard.set(
            VirtualDisplayCustomResolution.encodeList(customResolutions),
            forKey: DefaultsKey.virtualDisplayCustomResolutions
        )
    }
}
