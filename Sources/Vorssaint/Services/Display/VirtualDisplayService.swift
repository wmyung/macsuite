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
    @Published private(set) var disconnectOnSleepEnabled: Bool = true
    @Published private(set) var isTemporarilyDisconnected: Bool = false
    @Published private(set) var isSuspendedForSleep: Bool = false
    @Published private(set) var mirroredPhysicalDisplayID: CGDirectDisplayID?
    @Published private(set) var mirroredPhysicalMonitorKey: String = ""
    @Published private(set) var mirroredPhysicalDisplayName: String = ""
    @Published private(set) var mirroredNativeWidth: Int = 0
    @Published private(set) var mirroredNativeHeight: Int = 0

    var isHiDPIMirroringActive: Bool {
        isActive && mirroredPhysicalDisplayID != nil
    }

    var mirrorScaleSteps: [VirtualDisplayHiDPIScaleStep] {
        guard mirroredNativeWidth > 0, mirroredNativeHeight > 0 else { return [] }
        let maxW = Int(activeMaxPixelTier?.maxPixelsWide ?? 7680)
        let maxH = Int(activeMaxPixelTier?.maxPixelsHigh ?? 4320)
        return VirtualDisplayHiDPIMirrorSupport.scaleSteps(
            nativePixelWidth: mirroredNativeWidth,
            nativePixelHeight: mirroredNativeHeight,
            maxBackingWidth: maxW,
            maxBackingHeight: maxH
        )
    }

    private struct MirrorRollbackBaseline {
        let previousActivationMode: VirtualDisplayActivationMode
        let previousConfirmedSpec: TargetSpec
        let previousMirrorKey: String
        let previousMirrorName: String
        let previousMirrorNativeWidth: Int
        let previousMirrorNativeHeight: Int
    }

    private struct PendingMirrorAttachment {
        let physicalDisplayID: CGDirectDisplayID
        let monitorKey: String
        let displayName: String
        let nativeWidth: Int
        let nativeHeight: Int
        let requireConfirmationHUD: Bool
    }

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
        /// Optional physical monitor to mirror onto this virtual display once modes materialize.
        let mirrorAttachment: PendingMirrorAttachment?
        /// Extra required resolutions (e.g., aspect-matched HiDPI scale steps) to include in the mode table.
        let extraRequiredResolutions: [VirtualDisplayCustomResolution]
    }

    private var handle: MacSuiteVirtualDisplayRef?
    private var activeToken: UInt64 = 0
    private var isStarted: Bool = false
    private var isReconfigCallbackRegistered: Bool = false
    private var willSleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var reconcileWorkItem: DispatchWorkItem?
    private var settleWorkItem: DispatchWorkItem?
    private var recoveryWorkItem: DispatchWorkItem?
    private var selfMutationSuppressUntil: Date = .distantPast
    private var recoveryPolicy = VirtualDisplayRecoveryPolicy()
    private var lifecycleState = VirtualDisplayLifecycleState()
    private var unconfirmedMirrorBaseline: MirrorRollbackBaseline?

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
        if willSleepObserver == nil {
            willSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleWillSleep()
            }
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleDidWake()
            }
        }
        reconcileNow()
    }

    func stop() {
        guard isStarted || handle != nil || mirroredPhysicalDisplayID != nil else { return }
        isStarted = false
        lifecycleState = VirtualDisplayLifecycleState()
        isSuspendedForSleep = false
        isTemporarilyDisconnected = false
        unconfirmedMirrorBaseline = nil
        cancelPendingTimers()
        if isReconfigCallbackRegistered {
            CGDisplayRemoveReconfigurationCallback(Self.reconfigurationTrampoline, nil)
            isReconfigCallbackRegistered = false
        }
        if let obs = willSleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            willSleepObserver = nil
        }
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        teardownHandle(forceOnUnmirrorFailure: true)
        setTransitioning(false)
    }

    private func handleWillSleep() {
        guard isStarted, isSupported else { return }
        if unconfirmedMirrorBaseline != nil {
            // Discard any unconfirmed 15s trial mirror before sleep so wake never persists it silently.
            _ = restoreMirrorRollbackBaseline(physicalDisplayID: mirroredPhysicalDisplayID)
        }
        guard lifecycleState.beginSleep(
            disconnectOnSleepEnabled: disconnectOnSleepEnabled,
            isActive: isActive || handle != nil,
            isMirrored: mirroredPhysicalDisplayID != nil
        ) else {
            return
        }
        cancelPendingTimers()
        isSuspendedForSleep = lifecycleState.isSuspendedForSleep
        teardownHandle(forceOnUnmirrorFailure: true)
        setTransitioning(false)
    }

    private func handleDidWake() {
        guard isStarted, isSupported else { return }
        reconcileWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.resumeFromWakeAndReconcile()
        }
        reconcileWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeReconcileDelaySeconds, execute: item)
    }

    private func resumeFromWakeAndReconcile() {
        reconcileWorkItem = nil
        guard isStarted, isSupported else { return }
        let shouldReconcile = lifecycleState.finishWake(activationMode: activationMode)
        isSuspendedForSleep = lifecycleState.isSuspendedForSleep
        if shouldReconcile {
            reconcileNow()
        }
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
        if mode == .off {
            lifecycleState = VirtualDisplayLifecycleState()
            isTemporarilyDisconnected = false
            isSuspendedForSleep = false
            unconfirmedMirrorBaseline = nil
            clearSavedMirrorPreferences()
        } else {
            lifecycleState.isTemporarilyDisconnected = false
            isTemporarilyDisconnected = false
        }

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

    /// Selects a recently confirmed virtual display resolution favorite under 15-second rollback protection.
    func selectRecentFavorite(_ favorite: DisplayModeRecentFavorite, activateIfOff: Bool = false) {
        guard !isTransitioning, favorite.isValid else { return }
        applyOrStageResolution(
            width: favorite.logicalWidth,
            height: favorite.logicalHeight,
            hiDPI: favorite.isHiDPI,
            hz: targetHz,
            activateIfOff: activateIfOff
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
            isRecoveryFallback: false,
            mirrorAttachment: nil,
            extraRequiredResolutions: []
        )
        activateVirtualDisplay(context: context)
    }

    // MARK: - Sleep/Wake Protection, Quick Disconnect & HiDPI Mirroring

    func setDisconnectOnSleep(_ enabled: Bool) {
        if disconnectOnSleepEnabled != enabled {
            disconnectOnSleepEnabled = enabled
        }
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.virtualDisplayDisconnectOnSleep)
    }

    /// Instantly disconnects or reconnects the virtual display (and any active HiDPI mirror)
    /// without erasing saved resolution, mode, or mirror preferences.
    func toggleTemporaryDisconnect() {
        let isKo = L10n.shared.language == .ko
        guard isSupported, !isTransitioning, activationMode != .off else { return }
        lastError = nil
        statusNote = nil
        if isTemporarilyDisconnected {
            lifecycleState.isTemporarilyDisconnected = false
            lifecycleState.isSuspendedForSleep = false
            isTemporarilyDisconnected = false
            isSuspendedForSleep = false
            reconcileNow()
            statusNote = isKo ? "가상 디스플레이를 다시 연결했습니다." : "Reconnected virtual display."
        } else {
            if unconfirmedMirrorBaseline != nil {
                guard restoreMirrorRollbackBaseline(physicalDisplayID: mirroredPhysicalDisplayID) else {
                    lastError = isKo
                        ? "미확정 미러링을 되돌리지 못해 가상 디스플레이 분리를 취소했습니다."
                        : "Could not revert the unconfirmed mirror trial; cancelled virtual display disconnect."
                    return
                }
            }
            if !breakMirroringSilently() {
                lastError = isKo
                    ? "물리 모니터의 미러링 해제에 실패해 가상 디스플레이 분리를 취소했습니다."
                    : "Could not unmirror the physical display; cancelled virtual display disconnect to keep the screen safe."
                return
            }
            lifecycleState.isTemporarilyDisconnected = true
            lifecycleState.isSuspendedForSleep = false
            isTemporarilyDisconnected = true
            isSuspendedForSleep = false
            cancelPendingTimers()
            teardownHandle(forceOnUnmirrorFailure: false)
            setTransitioning(false)
            DisplayModeService.shared.refresh()
            statusNote = isKo
                ? "가상 디스플레이를 일시 분리했습니다. 설정은 유지됩니다."
                : "Virtual display paused. Your configuration is preserved."
        }
    }

    /// Creates/reconfigures the virtual display with aspect-ratio-matched HiDPI modes for a physical
    /// monitor and mirrors the physical monitor onto the virtual display under 15-second rollback HUD.
    func enableHiDPIMirroring(
        for physicalDisplayID: CGDirectDisplayID,
        displayName: String,
        nativePixelWidth: Int,
        nativePixelHeight: Int
    ) {
        let isKo = L10n.shared.language == .ko
        guard isSupported else {
            lastError = isKo
                ? "이 macOS 버전에서는 가상 디스플레이 API를 사용할 수 없습니다."
                : "Virtual display API is unavailable on this macOS version."
            return
        }
        guard !isTransitioning else { return }
        lastError = nil
        statusNote = nil

        // Never overwrite or drop an un-revertible pending display rollback slot.
        guard DisplayModeService.shared.revertPendingRevertIfOtherDisplay(nil) else {
            lastError = isKo
                ? "이전 화면 변경을 되돌리지 못해 HiDPI 미러링을 시작할 수 없습니다."
                : "Could not revert a prior pending display change; cancelled HiDPI mirroring."
            return
        }

        let snapshots = Self.captureDisplaySnapshots()
        guard let physSnap = snapshots.first(where: { $0.displayID == physicalDisplayID }),
              VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay(physSnap, activeVirtualDisplayID: activeDisplayID) else {
            lastError = isKo
                ? "선택한 모니터는 HiDPI 미러링 대상으로 사용할 수 없습니다."
                : "Selected display cannot be mirrored onto the virtual display."
            return
        }

        let steps = VirtualDisplayHiDPIMirrorSupport.scaleSteps(
            nativePixelWidth: nativePixelWidth,
            nativePixelHeight: nativePixelHeight
        )
        guard let defaultStep = VirtualDisplayHiDPIMirrorSupport.defaultScaleStep(
            nativePixelWidth: nativePixelWidth,
            nativePixelHeight: nativePixelHeight
        ) else {
            lastError = isKo
                ? "이 모니터의 네이티브 해상도(\(nativePixelWidth)×\(nativePixelHeight))에 맞는 HiDPI 모드를 계산할 수 없습니다."
                : "Could not compute HiDPI scale modes for \(nativePixelWidth)×\(nativePixelHeight)."
            return
        }

        // Preserve complete pre-mirror baseline in memory ONLY; persist nothing until user clicks Keep.
        unconfirmedMirrorBaseline = MirrorRollbackBaseline(
            previousActivationMode: activationMode,
            previousConfirmedSpec: confirmedTargetSpec,
            previousMirrorKey: mirroredPhysicalMonitorKey,
            previousMirrorName: mirroredPhysicalDisplayName,
            previousMirrorNativeWidth: mirroredNativeWidth,
            previousMirrorNativeHeight: mirroredNativeHeight
        )

        let monitorKey = DisplayModeService.stableMonitorKey(for: physicalDisplayID)
        let extraResolutions = steps.map { VirtualDisplayCustomResolution(width: $0.width, height: $0.height) }
        let attachment = PendingMirrorAttachment(
            physicalDisplayID: physicalDisplayID,
            monitorKey: monitorKey,
            displayName: displayName,
            nativeWidth: nativePixelWidth,
            nativeHeight: nativePixelHeight,
            requireConfirmationHUD: true
        )

        lifecycleState.isTemporarilyDisconnected = false
        lifecycleState.isSuspendedForSleep = false
        isTemporarilyDisconnected = false
        isSuspendedForSleep = false
        if activationMode != .alwaysOn {
            activationMode = .alwaysOn
        }
        if !isStarted && AppFeature.displayMode.isAvailable {
            isStarted = true
            installSystemObserversIfNeeded()
        }

        let context = CreationContext(
            desired: TargetSpec(width: defaultStep.width, height: defaultStep.height, hiDPI: true, hz: 60),
            rollbackTarget: nil,
            previousCustomResolutions: nil,
            isRecoveryFallback: false,
            mirrorAttachment: attachment,
            extraRequiredResolutions: extraResolutions
        )
        activateVirtualDisplay(context: context)
    }

    /// Switches the crisp HiDPI scaling step (e.g. 100%, 85%, 75%, 67%, 50%) while mirroring.
    func applyHiDPIMirrorScaleStep(_ step: VirtualDisplayHiDPIScaleStep) {
        guard isActive, !isTransitioning else { return }
        applyOrStageResolution(
            width: step.width,
            height: step.height,
            hiDPI: step.hiDPI,
            hz: targetHz,
            activateIfOff: false
        )
    }

    /// Breaks active HiDPI mirroring cleanly and restores the physical display to standalone mode.
    func disableHiDPIMirroring() {
        let isKo = L10n.shared.language == .ko
        lastError = nil
        // Break mirroring FIRST before clearing rollback baseline or pending HUD slot.
        guard breakMirroringSilently() else {
            lastError = isKo
                ? "외장 모니터의 HiDPI 미러링을 해제하지 못했습니다. 다시 시도하거나 시스템 설정 › 디스플레이에서 해제해 주세요."
                : "Could not unmirror the external display. Try again or disable mirroring in System Settings › Displays."
            DisplayModeService.shared.refresh()
            return
        }
        unconfirmedMirrorBaseline = nil
        if let activeID = activeDisplayID {
            DisplayModeService.shared.clearPendingRevertIfTargeting(activeID)
        }
        clearSavedMirrorPreferences()
        DisplayModeService.shared.refresh()
        statusNote = isKo
            ? "외장 모니터 HiDPI 미러링을 해제했습니다."
            : "Disabled external monitor HiDPI mirroring."
    }

    /// Called by `DisplayModeService.keepPendingMode()` when the user confirms a newly mirrored HiDPI setup.
    func confirmHiDPIMirroring() {
        unconfirmedMirrorBaseline = nil
        UserDefaults.standard.set(activationMode.rawValue, forKey: DefaultsKey.virtualDisplayActivationMode)
        persistSavedMirrorPreferences()
        if let id = activeDisplayID,
           let cur = DisplayModeService.shared.displays.first(where: { $0.displayID == id })?.currentMode {
            saveConfirmedTargetPreferences(
                width: cur.logicalWidth,
                height: cur.logicalHeight,
                hiDPI: cur.isHiDPI,
                hz: cur.roundedHz
            )
        }
        statusNote = nil
        lastError = nil
    }

    /// Called by `DisplayModeService` when the 15-second HiDPI mirror confirmation expires or is cancelled.
    @discardableResult
    func revertUnconfirmedHiDPIMirroring(physicalDisplayID: CGDirectDisplayID) -> Bool {
        return restoreMirrorRollbackBaseline(physicalDisplayID: physicalDisplayID)
    }

    @discardableResult
    private func restoreMirrorRollbackBaseline(physicalDisplayID: CGDirectDisplayID?) -> Bool {
        var unmirrored = true
        if let physID = physicalDisplayID, CGDisplayMirrorsDisplay(physID) != kCGNullDirectDisplay {
            unmirrored = commitMirrorConfiguration(physicalDisplayID: physID, masterDisplayID: kCGNullDirectDisplay)
            if !unmirrored {
                unmirrored = commitMirrorConfiguration(physicalDisplayID: physID, masterDisplayID: kCGNullDirectDisplay)
            }
        }
        if !unmirrored {
            return false
        }
        mirroredPhysicalDisplayID = nil

        guard let baseline = unconfirmedMirrorBaseline else {
            clearSavedMirrorPreferences()
            revertStagedTargetToConfirmedPreferences()
            DisplayModeService.shared.refresh()
            return true
        }

        let snapshots = Self.captureDisplaySnapshots()
        let hasPhysical = VirtualDisplayDetector.hasPhysicalDisplay(in: snapshots, activeVirtualDisplayID: activeDisplayID)
        let shouldKeepVirtual = lifecycleState.allowsActivation(
            activationMode: baseline.previousActivationMode,
            hasPhysicalDisplay: hasPhysical
        )

        if !shouldKeepVirtual {
            guard teardownHandle(forceOnUnmirrorFailure: false) else {
                return false
            }
        } else if let liveID = activeDisplayID, isCurrentHandleOnline() {
            // Virtual display was already active before the trial mirror: restore its real mode on screen.
            let modes = usableModes(for: liveID)
            let directApplied: Bool
            if let match = VirtualDisplayModeMatcher.match(
                width: baseline.previousConfirmedSpec.width,
                height: baseline.previousConfirmedSpec.height,
                preferHiDPI: baseline.previousConfirmedSpec.hiDPI,
                preferHz: baseline.previousConfirmedSpec.hz,
                in: modes
            ), !match.hadFallback {
                directApplied = DisplayModeService.shared.applyVirtualModeSilently(match.mode, to: liveID)
            } else {
                directApplied = false
            }
            if !directApplied {
                let restoreCtx = CreationContext(
                    desired: baseline.previousConfirmedSpec,
                    rollbackTarget: nil,
                    previousCustomResolutions: nil,
                    isRecoveryFallback: true,
                    mirrorAttachment: nil,
                    extraRequiredResolutions: []
                )
                activateVirtualDisplay(context: restoreCtx)
            }
        }

        // Commit restored baseline state only after unmirror + screen restoration succeeded.
        unconfirmedMirrorBaseline = nil
        activationMode = baseline.previousActivationMode
        UserDefaults.standard.set(baseline.previousActivationMode.rawValue, forKey: DefaultsKey.virtualDisplayActivationMode)
        mirroredPhysicalMonitorKey = baseline.previousMirrorKey
        mirroredPhysicalDisplayName = baseline.previousMirrorName
        mirroredNativeWidth = baseline.previousMirrorNativeWidth
        mirroredNativeHeight = baseline.previousMirrorNativeHeight
        persistSavedMirrorPreferences()
        confirmedTargetSpec = baseline.previousConfirmedSpec
        targetWidth = baseline.previousConfirmedSpec.width
        targetHeight = baseline.previousConfirmedSpec.height
        targetHiDPI = baseline.previousConfirmedSpec.hiDPI
        targetHz = baseline.previousConfirmedSpec.hz
        if shouldKeepVirtual && (activeDisplayID == nil || !isCurrentHandleOnline()) {
            reconcileNow()
        }
        DisplayModeService.shared.refresh()
        return true
    }

    private func installSystemObserversIfNeeded() {
        if !isReconfigCallbackRegistered {
            let err = CGDisplayRegisterReconfigurationCallback(Self.reconfigurationTrampoline, nil)
            isReconfigCallbackRegistered = (err == .success)
        }
        if willSleepObserver == nil {
            willSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleWillSleep()
            }
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleDidWake()
            }
        }
    }

    @discardableResult
    private func commitMirrorConfiguration(
        physicalDisplayID: CGDirectDisplayID,
        masterDisplayID: CGDirectDisplayID
    ) -> Bool {
        selfMutationSuppressUntil = Date().addingTimeInterval(1.5)
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        let err = CGConfigureDisplayMirrorOfDisplay(config, physicalDisplayID, masterDisplayID)
        guard err == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, .forSession) == .success
    }

    /// Breaks any active mirror relationship pointing to our virtual display before tearing down
    /// the virtual display handle so physical monitors are never orphaned or left blank.
    /// Keeps `mirroredPhysicalDisplayID` intact if macOS fails to unmirror a target.
    @discardableResult
    private func breakMirroringSilently() -> Bool {
        var failedTarget: CGDirectDisplayID?
        let snapshots = Self.captureDisplaySnapshots()
        var targets: Set<CGDirectDisplayID> = []
        if let known = mirroredPhysicalDisplayID {
            targets.insert(known)
        }
        if let activeID = activeDisplayID {
            for snap in snapshots where VirtualDisplayHiDPIMirrorSupport.isMirroredToVirtual(snap, activeVirtualDisplayID: activeID) {
                targets.insert(snap.displayID)
            }
        }
        for physID in targets {
            if CGDisplayMirrorsDisplay(physID) != kCGNullDirectDisplay {
                var ok = commitMirrorConfiguration(physicalDisplayID: physID, masterDisplayID: kCGNullDirectDisplay)
                if !ok {
                    ok = commitMirrorConfiguration(physicalDisplayID: physID, masterDisplayID: kCGNullDirectDisplay)
                }
                if !ok && CGDisplayMirrorsDisplay(physID) != kCGNullDirectDisplay {
                    failedTarget = physID
                }
            }
        }
        if let failedTarget {
            mirroredPhysicalDisplayID = failedTarget
            return false
        }
        if mirroredPhysicalDisplayID != nil {
            mirroredPhysicalDisplayID = nil
        }
        return true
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
        // Sync live mirrored state if the physical display was unplugged or unmirrored in System Settings.
        if let knownPhys = mirroredPhysicalDisplayID, !isTransitioning, Date() >= selfMutationSuppressUntil {
            let stillMirrored = snapshots.contains {
                $0.displayID == knownPhys
                    && VirtualDisplayHiDPIMirrorSupport.isMirroredToVirtual($0, activeVirtualDisplayID: activeDisplayID)
            }
            if !stillMirrored {
                mirroredPhysicalDisplayID = nil
            }
        }
        guard !lifecycleState.isSuspendedForSleep else { return }
        let hasPhysical = physCount > 0
        let shouldBeActive = lifecycleState.allowsActivation(
            activationMode: activationMode,
            hasPhysicalDisplay: hasPhysical
        )

        if !shouldBeActive {
            if handle != nil || isActive || isTransitioning {
                teardownHandle(forceOnUnmirrorFailure: false)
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
            } else if !isTransitioning,
                      mirroredPhysicalDisplayID == nil,
                      unconfirmedMirrorBaseline == nil,
                      !mirroredPhysicalMonitorKey.isEmpty,
                      mirroredNativeWidth > 0,
                      mirroredNativeHeight > 0,
                      let liveID = activeDisplayID,
                      let matchedPhys = snapshots.first(where: {
                          VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay($0, activeVirtualDisplayID: liveID)
                              && DisplayModeService.stableMonitorKey(for: $0.displayID) == mirroredPhysicalMonitorKey
                      }) {
                // Saved physical monitor came back online while our virtual display was already running:
                // verify a matching HiDPI mode is active and re-attach mirroring cleanly.
                let maxW = Int(activeMaxPixelTier?.maxPixelsWide ?? 7680)
                let maxH = Int(activeMaxPixelTier?.maxPixelsHigh ?? 4320)
                let liveModes = usableModes(for: liveID)
                let desiredStep = VirtualDisplayHiDPIMirrorSupport.defaultScaleStep(
                    nativePixelWidth: mirroredNativeWidth,
                    nativePixelHeight: mirroredNativeHeight,
                    maxBackingWidth: maxW,
                    maxBackingHeight: maxH
                )
                if let desiredStep {
                    if let match = VirtualDisplayModeMatcher.match(
                        width: desiredStep.width,
                        height: desiredStep.height,
                        preferHiDPI: true,
                        preferHz: targetHz,
                        in: liveModes
                    ), match.mode.isHiDPI {
                        // HiDPI mode is already exposed on the live display: apply and attach without recreating.
                        if DisplayModeService.shared.applyVirtualModeSilently(match.mode, to: liveID),
                           commitMirrorConfiguration(physicalDisplayID: matchedPhys.displayID, masterDisplayID: liveID) {
                            mirroredPhysicalDisplayID = matchedPhys.displayID
                            DisplayModeService.shared.refresh()
                        }
                    } else {
                        // Active virtual display lacks the saved monitor's HiDPI modes: recreate with full scale table.
                        let steps = VirtualDisplayHiDPIMirrorSupport.scaleSteps(
                            nativePixelWidth: mirroredNativeWidth,
                            nativePixelHeight: mirroredNativeHeight,
                            maxBackingWidth: maxW,
                            maxBackingHeight: maxH
                        )
                        let reattachCtx = CreationContext(
                            desired: TargetSpec(width: desiredStep.width, height: desiredStep.height, hiDPI: true, hz: targetHz),
                            rollbackTarget: nil,
                            previousCustomResolutions: nil,
                            isRecoveryFallback: false,
                            mirrorAttachment: PendingMirrorAttachment(
                                physicalDisplayID: matchedPhys.displayID,
                                monitorKey: mirroredPhysicalMonitorKey,
                                displayName: mirroredPhysicalDisplayName.isEmpty ? "External Display" : mirroredPhysicalDisplayName,
                                nativeWidth: mirroredNativeWidth,
                                nativeHeight: mirroredNativeHeight,
                                requireConfirmationHUD: false
                            ),
                            extraRequiredResolutions: steps.map { VirtualDisplayCustomResolution(width: $0.width, height: $0.height) }
                        )
                        activateVirtualDisplay(context: reattachCtx)
                    }
                }
            }
            return
        }

        // Need to create the virtual display. If a saved HiDPI mirror target is online,
        // automatically re-attach it seamlessly (e.g. after wake or reconnect).
        var autoMirror: PendingMirrorAttachment?
        var extraMirrorResolutions: [VirtualDisplayCustomResolution] = []
        if !mirroredPhysicalMonitorKey.isEmpty,
           mirroredNativeWidth > 0,
           mirroredNativeHeight > 0,
           let matchedPhys = snapshots.first(where: {
               VirtualDisplayHiDPIMirrorSupport.canMirrorPhysicalDisplay($0, activeVirtualDisplayID: nil)
                   && DisplayModeService.stableMonitorKey(for: $0.displayID) == mirroredPhysicalMonitorKey
           }) {
            let steps = VirtualDisplayHiDPIMirrorSupport.scaleSteps(
                nativePixelWidth: mirroredNativeWidth,
                nativePixelHeight: mirroredNativeHeight
            )
            extraMirrorResolutions = steps.map { VirtualDisplayCustomResolution(width: $0.width, height: $0.height) }
            autoMirror = PendingMirrorAttachment(
                physicalDisplayID: matchedPhys.displayID,
                monitorKey: mirroredPhysicalMonitorKey,
                displayName: mirroredPhysicalDisplayName.isEmpty ? "External Display" : mirroredPhysicalDisplayName,
                nativeWidth: mirroredNativeWidth,
                nativeHeight: mirroredNativeHeight,
                requireConfirmationHUD: false
            )
        }

        let context: CreationContext
        if let staged = pendingUnconfirmedTarget {
            context = CreationContext(
                desired: staged,
                rollbackTarget: .safeFallback,
                previousCustomResolutions: nil,
                isRecoveryFallback: false,
                mirrorAttachment: autoMirror,
                extraRequiredResolutions: extraMirrorResolutions
            )
        } else {
            context = CreationContext(
                desired: confirmedTargetSpec,
                rollbackTarget: nil,
                previousCustomResolutions: nil,
                isRecoveryFallback: false,
                mirrorAttachment: autoMirror,
                extraRequiredResolutions: extraMirrorResolutions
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
        // Sync live mirrored state if the physical display was unplugged or unmirrored in System Settings.
        if let knownPhys = mirroredPhysicalDisplayID, !isTransitioning, Date() >= selfMutationSuppressUntil {
            let stillMirrored = snapshots.contains {
                $0.displayID == knownPhys
                    && VirtualDisplayHiDPIMirrorSupport.isMirroredToVirtual($0, activeVirtualDisplayID: activeDisplayID)
            }
            if !stillMirrored {
                mirroredPhysicalDisplayID = nil
            }
        }
        guard !lifecycleState.isTemporarilyDisconnected && !lifecycleState.isSuspendedForSleep else { return }
        if let delay = VirtualDisplayReconcileScheduler.delayForTopologyEvent(
            activationMode: activationMode,
            now: Date(),
            suppressUntil: selfMutationSuppressUntil,
            isHandleOnline: handle != nil && isCurrentHandleOnline(),
            headlessHysteresis: Self.headlessHysteresisSeconds
        ) {
            scheduleReconcile(delay: delay)
        } else if !mirroredPhysicalMonitorKey.isEmpty,
                  mirroredPhysicalDisplayID == nil,
                  unconfirmedMirrorBaseline == nil,
                  Date() >= selfMutationSuppressUntil {
            // Re-check for a saved physical monitor returning online while virtual display is already running.
            scheduleReconcile(delay: 1.5)
        }
    }

    private static let terminationTrampoline: MacSuiteVirtualDisplayTerminationCallback = { token, displayID in
        DispatchQueue.main.async {
            VirtualDisplayService.shared.handleUnexpectedTermination(token: token, displayID: displayID)
        }
    }

    private func handleUnexpectedTermination(token: UInt64, displayID: UInt32) {
        guard isStarted, token == activeToken, activationMode != .off else { return }
        teardownHandle(forceOnUnmirrorFailure: true)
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
        guard teardownHandle(forceOnUnmirrorFailure: false) else {
            setTransitioning(false)
            return
        }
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
        // Always include the rollback baseline, tier-fitting mirror steps, and desired resolution
        // in the recreated mode table.
        var requiredResolutions: [VirtualDisplayCustomResolution] = [
            VirtualDisplayCustomResolution(width: context.desired.width, height: context.desired.height)
        ] + context.extraRequiredResolutions
        if let mirror = context.mirrorAttachment {
            let tierSteps = VirtualDisplayHiDPIMirrorSupport.scaleSteps(
                nativePixelWidth: mirror.nativeWidth,
                nativePixelHeight: mirror.nativeHeight,
                maxBackingWidth: Int(tier.maxPixelsWide),
                maxBackingHeight: Int(tier.maxPixelsHigh)
            )
            requiredResolutions.append(contentsOf: tierSteps.map {
                VirtualDisplayCustomResolution(width: $0.width, height: $0.height)
            })
        }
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
            var appliedHiDPIVerified = false
            if let mirror = context.mirrorAttachment {
                // For HiDPI mirroring, strictly select a tier-fitting 2× HiDPI mode and refuse to
                // mirror onto a non-HiDPI 1x fallback mode.
                let maxW = Int(activeMaxPixelTier?.maxPixelsWide ?? 7680)
                let maxH = Int(activeMaxPixelTier?.maxPixelsHigh ?? 4320)
                let tierStep = VirtualDisplayHiDPIMirrorSupport.defaultScaleStep(
                    nativePixelWidth: mirror.nativeWidth,
                    nativePixelHeight: mirror.nativeHeight,
                    maxBackingWidth: maxW,
                    maxBackingHeight: maxH
                )
                let targetW = tierStep?.width ?? context.desired.width
                let targetH = tierStep?.height ?? context.desired.height
                if let hiDPIMatch = VirtualDisplayModeMatcher.match(
                    width: targetW,
                    height: targetH,
                    preferHiDPI: true,
                    preferHz: context.desired.hz,
                    in: modes
                ), hiDPIMatch.mode.isHiDPI,
                   DisplayModeService.shared.applyVirtualModeSilently(hiDPIMatch.mode, to: displayID) {
                    appliedSuccessfully = true
                    appliedHiDPIVerified = true
                    statusNote = hiDPIMatch.fallbackNote(korean: isKo)
                    if !context.isRecoveryFallback && !mirror.requireConfirmationHUD {
                        saveConfirmedTargetPreferences(
                            width: hiDPIMatch.mode.logicalWidth,
                            height: hiDPIMatch.mode.logicalHeight,
                            hiDPI: hiDPIMatch.mode.isHiDPI,
                            hz: hiDPIMatch.mode.roundedHz
                        )
                    }
                }
            } else if let rollback = context.rollbackTarget {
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
                    if !context.isRecoveryFallback && context.mirrorAttachment?.requireConfirmationHUD != true {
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

            // Attach requested HiDPI mirroring ONLY after a verified 2× HiDPI mode is live.
            if let mirror = context.mirrorAttachment {
                if appliedHiDPIVerified,
                   commitMirrorConfiguration(physicalDisplayID: mirror.physicalDisplayID, masterDisplayID: displayID) {
                    mirroredPhysicalDisplayID = mirror.physicalDisplayID
                    mirroredPhysicalMonitorKey = mirror.monitorKey
                    mirroredPhysicalDisplayName = mirror.displayName
                    mirroredNativeWidth = mirror.nativeWidth
                    mirroredNativeHeight = mirror.nativeHeight
                    if mirror.requireConfirmationHUD {
                        let registered = DisplayModeService.shared.registerHiDPIMirrorRollback(
                            physicalDisplayID: mirror.physicalDisplayID,
                            virtualDisplayID: displayID,
                            displayName: isKo ? "\(mirror.displayName) · HiDPI 미러링" : "\(mirror.displayName) · HiDPI Mirror",
                            previousSummary: isKo ? "단독 모니터" : "standalone display"
                        )
                        if !registered {
                            let rolledBack = restoreMirrorRollbackBaseline(physicalDisplayID: mirror.physicalDisplayID)
                            lastError = rolledBack
                                ? (isKo
                                    ? "안전 확인 타이머를 등록할 수 없어 HiDPI 미러링을 취소했습니다."
                                    : "Could not arm rollback confirmation; cancelled HiDPI mirroring.")
                                : (isKo
                                    ? "안전 확인 타이머 등록 및 자동 미러링 해제에 실패했습니다. 위의 '미러링 해제' 버튼을 눌러 주세요."
                                    : "Could not arm rollback or auto-unmirror. Click 'Unmirror' above to restore standalone display.")
                            setTransitioning(false)
                            DisplayModeService.shared.refresh()
                            return
                        }
                    } else {
                        persistSavedMirrorPreferences()
                    }
                    statusNote = isKo
                        ? "\(mirror.displayName)에 HiDPI 미러링이 적용되었습니다."
                        : "HiDPI mirroring is active on \(mirror.displayName)."
                } else {
                    lastError = isKo
                        ? "\(mirror.displayName)에 HiDPI 미러링을 연결하지 못했습니다."
                        : "macOS rejected mirroring \(mirror.displayName) onto the virtual display."
                    if mirror.requireConfirmationHUD {
                        _ = restoreMirrorRollbackBaseline(physicalDisplayID: mirror.physicalDisplayID)
                    }
                }
            }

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

        // If an unconfirmed HiDPI mirror creation failed across all tiers, restore the full pre-mirror baseline.
        if let mirror = context.mirrorAttachment, mirror.requireConfirmationHUD {
            _ = restoreMirrorRollbackBaseline(physicalDisplayID: mirror.physicalDisplayID)
            setTransitioning(false)
            lastError = isKo
                ? "\(mirror.displayName)용 2× HiDPI 가상 디스플레이 생성에 실패하여 원래 설정으로 복원했습니다."
                : "Failed to create a 2× HiDPI virtual display for \(mirror.displayName); restored previous settings."
            return
        }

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
                isRecoveryFallback: true,
                mirrorAttachment: nil,
                extraRequiredResolutions: []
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

    @discardableResult
    private func teardownHandle(forceOnUnmirrorFailure: Bool = false) -> Bool {
        settleWorkItem?.cancel()
        settleWorkItem = nil
        needsInitialModeApply = false
        activeCreationContext = nil
        activeToken &+= 1
        // Always unmirror any physical display BEFORE destroying the CGVirtualDisplay handle
        // so physical monitors never get stuck orphaned or blank.
        let unmirrored = breakMirroringSilently()
        if !unmirrored && !forceOnUnmirrorFailure {
            let isKo = L10n.shared.language == .ko
            lastError = isKo
                ? "외장 모니터 미러링 해제에 실패해 가상 화면을 안전하게 유지했습니다."
                : "Could not unmirror the external monitor; kept the virtual display alive to protect the screen."
            return false
        }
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
        return true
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

        let sleepProtect = defaults.object(forKey: DefaultsKey.virtualDisplayDisconnectOnSleep) as? Bool ?? true
        if disconnectOnSleepEnabled != sleepProtect { disconnectOnSleepEnabled = sleepProtect }

        let savedMirrorKey = defaults.string(forKey: DefaultsKey.virtualDisplayMirrorMonitorKey) ?? ""
        if mirroredPhysicalMonitorKey != savedMirrorKey { mirroredPhysicalMonitorKey = savedMirrorKey }
        let savedMirrorName = defaults.string(forKey: DefaultsKey.virtualDisplayMirrorMonitorName) ?? ""
        if mirroredPhysicalDisplayName != savedMirrorName { mirroredPhysicalDisplayName = savedMirrorName }
        let savedNativeW = defaults.integer(forKey: DefaultsKey.virtualDisplayMirrorNativeWidth)
        let savedNativeH = defaults.integer(forKey: DefaultsKey.virtualDisplayMirrorNativeHeight)
        if mirroredNativeWidth != savedNativeW { mirroredNativeWidth = savedNativeW }
        if mirroredNativeHeight != savedNativeH { mirroredNativeHeight = savedNativeH }
    }

    private func persistSavedMirrorPreferences() {
        let defaults = UserDefaults.standard
        defaults.set(mirroredPhysicalMonitorKey, forKey: DefaultsKey.virtualDisplayMirrorMonitorKey)
        defaults.set(mirroredPhysicalDisplayName, forKey: DefaultsKey.virtualDisplayMirrorMonitorName)
        defaults.set(mirroredNativeWidth, forKey: DefaultsKey.virtualDisplayMirrorNativeWidth)
        defaults.set(mirroredNativeHeight, forKey: DefaultsKey.virtualDisplayMirrorNativeHeight)
    }

    private func clearSavedMirrorPreferences() {
        mirroredPhysicalDisplayID = nil
        mirroredPhysicalMonitorKey = ""
        mirroredPhysicalDisplayName = ""
        mirroredNativeWidth = 0
        mirroredNativeHeight = 0
        let defaults = UserDefaults.standard
        defaults.set("", forKey: DefaultsKey.virtualDisplayMirrorMonitorKey)
        defaults.set("", forKey: DefaultsKey.virtualDisplayMirrorMonitorName)
        defaults.set(0, forKey: DefaultsKey.virtualDisplayMirrorNativeWidth)
        defaults.set(0, forKey: DefaultsKey.virtualDisplayMirrorNativeHeight)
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
