// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Combine
import CoreGraphics

/// Types a keyboard shortcut when an extra mouse button is pressed. The
/// mapped button's click is the shortcut's alone: the whole gesture is
/// consumed, so the app under the pointer never sees the press it used to
/// get (the Settings caption promises exactly that). Nothing is installed
/// while the feature is off or while no button is mapped. Requires
/// Accessibility for the modifying event tap and the posted keys.
///
/// One button may instead hold and drag for Spaces and Mission Control
/// (issue #1012). That press is only held back, not taken: it becomes the
/// app's ordinary click again the moment the release arrives without the
/// pointer having gone anywhere. Same tap, because the drags it measures are
/// events this one already receives.
final class MouseButtonShortcutService: ObservableObject {
    static let shared = MouseButtonShortcutService()
    /// Marks the press this service hands back to the system, so the tap it
    /// re-enters does not take it straight back. The window gesture tags its
    /// own replayed presses the same way.
    private static let replayedPressMarker: Int64 = 0x564F5253
    /// False while this feature is off, unavailable, untrusted or has no
    /// wheel map, so the side-wheel path lets every wheel event through.
    private(set) static var hasActiveSideWheelInterest = false

    /// True while the tap is up and the mapped buttons actually fire.
    @Published private(set) var isRunning = false
    /// The last extra button or side-wheel direction that arrived while
    /// Settings was asking for one. Nil means nothing has arrived yet.
    @Published private(set) var lastInputSeen: Int64?
    /// The last standard mouse button or side wheel captured while the unified action mapper is listening.
    @Published private(set) var lastCapturedControl: MouseInputControl?
    @Published private(set) var controlRules: [MouseControlRule] = []
    @Published private(set) var retiredLegacyRuleCount = 0
    @Published private(set) var thumbWheelZoom = ThumbWheelZoomSettings()

    /// True while the Settings capture row is listening for a press. The
    /// other button-owning taps (navigation at the HID level, the radial
    /// menu's summoner) read this and let every extra button through, so the
    /// press being captured reaches this service instead of navigating or
    /// opening the wheel. Main thread only, like the taps that read it.
    private(set) static var isCaptureActive = false

    private var mappings: [Int64: GlobalShortcut] = [:]
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapIncludesSideWheel = false
    private var tapIncludesEscapeKey = false
    /// Set only while the Settings capture row is on screen. The tap stays up
    /// during capture even with no mappings yet, so the row can see the press.
    private var isCapturing = false
    private var isCapturingSpacesGesture = false
    private var isCapturingUniversalControl = false
    /// Buttons whose current press was consumed. The Up and Drag of a gesture
    /// must follow its Down: a mapping removed mid-press must not let half a
    /// gesture leak to the app underneath. Only touched from the tap
    /// callback, which runs on the main run loop.
    private var consumedButtons: Set<Int64> = []
    /// Button currently driving a hold-drag Window Move or Window Resize session.
    private var activeWindowDragButton: Int64?
    /// Active HID++ / Bluetooth HID control driving a hold-drag Window Move or Resize session.
    private var activeHIDWindowDragKey: String?
    private var hidDragGlobalMonitor: Any?
    private var hidDragLocalMonitor: Any?
    private var thumbWheelAccumulator = ThumbWheelZoomAccumulator()
    private var hidppDeduplicator = HIDPPEventDeduplicator()
    /// True while the tap only exists to swallow the pending Up of a button
    /// whose Down it consumed; no new press is claimed in this state.
    private var isDraining = false
    /// A tap whose event mask changed is rebuilt after its already-consumed
    /// buttons release. Rebuilding before then would leak unmatched Up events.
    private var restartAfterDrain = false
    /// Timestamp (ns, event clock) of the last touch gesture phase. This keeps
    /// side-wheel capture from claiming a trackpad's phaseless tail.
    private var lastGesturePhaseTimestamp: UInt64?
    private var wantsSideWheelEvents = false
    private var sideWheelGesture = MouseButtonShortcutSupport.SideWheelGestureGate()
    /// The button the Spaces and Mission Control drag is bound to, or nil.
    private var spacesButton: Int64?
    /// The held press being watched for such a drag. Only touched from the tap
    /// callback and from preference changes, both on the main thread.
    private var spacesGesture: SpacesGesturePress?

    /// A press on the bound button while it may still turn out to be a drag.
    /// The copy is what goes back to the app when it never does.
    private struct SpacesGesturePress {
        let button: Int64
        let down: CGEvent
        /// Read once, at the press: a direction flipped halfway through a drag
        /// would send the hand back over Spaces it just left.
        let followsDrag: Bool
        var tracker: MouseSpacesGestureSupport.Tracker
    }

    private init() {
        // A switched-away session cannot keep a filter tap alive just to drain
        // a button: WindowServer would make the session on screen wait for it.
        // Tear down immediately on resign and rebuild from preferences on return.
        SessionActivity.shared.onChange { [weak self] active in
            guard let self else { return }
            if active {
                self.syncWithPreferences()
            } else {
                self.tearDownTap(replayPendingSpacesPress: false)
                LogitechHIDPPService.shared.stopAndRestore()
                HIDControllerInputService.shared.stop()
            }
        }
        LogitechHIDPPService.shared.onDivertedCIDEvent = { [weak self] cid, isDown, deviceName in
            self?.handleLogitechCIDEvent(cid: cid, isDown: isDown, deviceName: deviceName)
        }
        HIDControllerInputService.shared.onButtonEvent = { [weak self] page, usage, isDown, deviceName in
            self?.handleGenericHIDButtonEvent(usagePage: page, usage: usage, isDown: isDown, deviceName: deviceName)
        }
    }

    func saveControlRules(_ rules: [MouseControlRule]) {
        controlRules = rules
        if let data = MouseControlProfileSupport.encodeRules(rules) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.mouseControlRules)
        }
        syncWithPreferences()
    }

    func saveThumbWheelZoom(_ settings: ThumbWheelZoomSettings) {
        thumbWheelZoom = settings
        if let data = MouseControlProfileSupport.encodeThumbZoom(settings) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.mouseThumbWheelZoomSettings)
        }
        syncWithPreferences()
    }

    func applyPreset(_ kind: MouseControlPresetKind) {
        let preset = MouseControlProfileSupport.presetRules(for: kind)
        UserDefaults.standard.set(true, forKey: DefaultsKey.mouseButtonShortcutsEnabled)
        var zoom = thumbWheelZoom
        zoom.enabled = preset.enableThumbZoom
        saveThumbWheelZoom(zoom)
        saveControlRules(preset.rules)
    }

    func setCapturingUniversalControl(_ capturing: Bool) {
        guard isCapturingUniversalControl != capturing else { return }
        isCapturingUniversalControl = capturing
        isCapturing = capturing
        isCapturingSpacesGesture = false
        Self.isCaptureActive = capturing
        lastCapturedControl = nil
        lastInputSeen = nil
        syncWithPreferences()
    }

    func syncWithPreferences() {
        let defaults = UserDefaults.standard
        let enabled = AppFeature.mouseButtonShortcuts.isAvailable
            && defaults.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled)
        // Once v1.5.0 migration has copied legacy `mouseButtonShortcuts` into `mouseControlRules`,
        // treat `controlRules` as the single source of truth so deleting/disabling a migrated rule
        // never ghost-fires from the preserved read-only legacy dictionary.
        if defaults.bool(forKey: DefaultsKey.v150CompanionMigrated) {
            mappings = [:]
        } else {
            mappings = MouseButtonShortcutSupport.decode(
                defaults.dictionary(forKey: DefaultsKey.mouseButtonShortcuts) as? [String: String])
        }
        controlRules = MouseControlProfileSupport.decodeRules(defaults.data(forKey: DefaultsKey.mouseControlRules))
        thumbWheelZoom = MouseControlProfileSupport.decodeThumbZoom(defaults.data(forKey: DefaultsKey.mouseThumbWheelZoomSettings))

        let retiredCount = controlRules.filter { $0.enabled && !$0.control.isStandardMouseControl }.count
        if retiredLegacyRuleCount != retiredCount {
            retiredLegacyRuleCount = retiredCount
        }

        let activeUniversalRules = enabled ? controlRules.filter { $0.enabled && $0.control.isStandardMouseControl } : []
        let hasUniversalSideWheel = activeUniversalRules.contains { $0.control == .sideWheelLeft || $0.control == .sideWheelRight }
        let wantsThumbZoom = enabled && thumbWheelZoom.enabled
        let hasWindowDragRule = activeUniversalRules.contains { $0.action.isHoldDragAction }

        wantsSideWheelEvents = isCapturing || (enabled && (
            mappings[MouseButtonShortcutSupport.sideWheelLeftInput] != nil
            || mappings[MouseButtonShortcutSupport.sideWheelRightInput] != nil
            || hasUniversalSideWheel
            || wantsThumbZoom))
        spacesButton = MouseButtonShortcutSupport.spacesGestureButton()

        // v1.5.0: Retire live Logitech HID++ firmware diversion and raw HID controller takeover
        // so MacSuite never competes with Logi Options+ or vendor drivers.
        LogitechHIDPPService.shared.stopAndRestore()
        HIDControllerInputService.shared.stop()

        let canOwnTap = SessionActivitySupport.tapShouldRun(
            featureWanted: true,
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive
        )
        guard canOwnTap else {
            // Neither a switched-away nor an untrusted session may wait for a
            // future Up. Clear custody and hand the event chain back now.
            tearDownTap(replayPendingSpacesPress: false)
            return
        }
        // A press held for a button that just stopped being the gesture's is
        // owed back to the app, whatever happens to the tap next.
        if let spacesGesture, spacesGesture.button != spacesButton {
            flushSpacesPress(proxy: nil, at: nil)
        }
        let hasAnyCGButtonOrWheel = !mappings.isEmpty
            || activeUniversalRules.contains { $0.control.cgButtonNumber != nil }
            || hasUniversalSideWheel
            || wantsThumbZoom
        let wanted = (enabled && hasAnyCGButtonOrWheel) || isCapturing || spacesButton != nil
        guard wanted else {
            stop()
            return
        }
        // Rebuild tap if window-drag Escape key monitoring requirement changed
        if tap != nil && tapIncludesEscapeKey != hasWindowDragRule && consumedButtons.isEmpty {
            tearDownTap(replayPendingSpacesPress: false)
        }
        // A tap the system disabled (Accessibility revoked and regranted)
        // never revives on its own; rebuild it instead of keeping the corpse.
        if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            tearDownTap(replayPendingSpacesPress: false)
        }
        if isDraining, tap != nil {
            restartAfterDrain = true
            return
        }
        start(includeEscapeKey: hasWindowDragRule)
    }

    /// Force-stops the tap regardless of preferences. Unlike a normal toggle
    /// off, an app/session teardown cannot wait indefinitely for a future Up.
    func suspend() {
        let mayReplayPendingPress = SessionActivity.shared.isActive && AXIsProcessTrusted()
        tearDownTap(replayPendingSpacesPress: mayReplayPendingPress)
        LogitechHIDPPService.shared.stopAndRestore()
        HIDControllerInputService.shared.stop()
    }

    /// Starts and stops reporting which extra button arrives, for the
    /// Settings capture row. Syncs on both edges: the way in may need to
    /// raise the tap before the first mapping exists, and the way out drops
    /// it again when nothing is mapped.
    func setCapturing(_ capturing: Bool, forSpacesGesture: Bool = false) {
        let capturesSpaces = capturing && forSpacesGesture
        guard isCapturing != capturing || isCapturingSpacesGesture != capturesSpaces else { return }
        isCapturing = capturing
        isCapturingSpacesGesture = capturesSpaces
        Self.isCaptureActive = capturing
        lastInputSeen = nil
        syncWithPreferences()
    }

    private func start(includeEscapeKey: Bool = false) {
        if tap != nil, tapIncludesSideWheel != wantsSideWheelEvents {
            if !consumedButtons.isEmpty {
                Self.hasActiveSideWheelInterest = false
                MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
                isDraining = true
                restartAfterDrain = true
                isRunning = false
                return
            }
            tearDownTap()
        }
        guard tap == nil else {
            Self.hasActiveSideWheelInterest = wantsSideWheelEvents
            MouseAppExceptions.shared.setSourceTracking(wantsSideWheelEvents, for: .buttonShortcuts)
            isRunning = true
            return
        }
        guard AXIsProcessTrusted() else {
            Self.hasActiveSideWheelInterest = false
            MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
            isRunning = false
            return
        }
        // The session tap runs after the HID-level navigation tap, which
        // already lets a button this feature claims pass through whole.
        var mask = (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseUp.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseDragged.rawValue)
        if wantsSideWheelEvents {
            mask |= CGEventMask(1) << CGEventType.scrollWheel.rawValue
        }
        if includeEscapeKey {
            mask |= CGEventMask(1) << CGEventType.keyDown.rawValue
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<MouseButtonShortcutService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handle(proxy: proxy, type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            tapIncludesSideWheel = false
            tapIncludesEscapeKey = false
            Self.hasActiveSideWheelInterest = false
            MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
            isRunning = false
            return
        }
        self.tap = tap
        tapIncludesSideWheel = wantsSideWheelEvents
        tapIncludesEscapeKey = includeEscapeKey
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        Self.hasActiveSideWheelInterest = wantsSideWheelEvents
        MouseAppExceptions.shared.setSourceTracking(wantsSideWheelEvents, for: .buttonShortcuts)
        isRunning = true
    }

    private func stop() {
        Self.hasActiveSideWheelInterest = false
        MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
        restartAfterDrain = false
        // A button whose Down this tap consumed must have its Up consumed by
        // the same tap, or the app under the pointer receives half a click.
        // With a claimed button still physically held, the tap stays alive
        // in drain mode until the release arrives (handle() finishes the
        // teardown), instead of dying between the halves. This also covers
        // ending a capture right after the first press.
        if !consumedButtons.isEmpty, tap != nil {
            isDraining = true
            isRunning = false
            return
        }
        tearDownTap()
    }

    private func tearDownTap(replayPendingSpacesPress: Bool = true) {
        Self.hasActiveSideWheelInterest = false
        MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
        // A press still held back has to go back to the app before the tap
        // holding it disappears, or that click is simply lost.
        if replayPendingSpacesPress {
            flushSpacesPress(proxy: nil, at: nil)
        } else {
            spacesGesture = nil
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        tapIncludesSideWheel = false
        tapIncludesEscapeKey = false
        if activeWindowDragButton != nil {
            activeWindowDragButton = nil
            WindowLayoutService.shared.endExternalButtonDrag(cancelled: true, at: .zero)
        }
        endHIDWindowDrag(cancelled: true)
        consumedButtons.removeAll()
        lastGesturePhaseTimestamp = nil
        sideWheelGesture.reset()
        thumbWheelAccumulator.reset()
        isDraining = false
        restartAfterDrain = false
        isRunning = false
    }

    private func handle(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            sideWheelGesture.reset()
            resetUniversalInputState(at: event.location)
            // While the tap was off the rest of that press went straight to
            // the app. Keep custody only for buttons that are still physically
            // held; a released button's Up has already bypassed this tap.
            flushSpacesPress(proxy: nil, at: nil)
            consumedButtons = consumedButtons.filter {
                MouseButtonShortcutSupport.isPressed(
                    $0, pressedButtons: NSEvent.pressedMouseButtons)
            }

            let enabled = AppFeature.mouseButtonShortcuts.isAvailable
                && UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled)
            let wanted = (enabled && !mappings.isEmpty) || isCapturing || spacesButton != nil
                || (enabled && hasActiveUniversalInputRules())
            let shouldRun = SessionActivitySupport.tapShouldRun(
                featureWanted: wanted || !consumedButtons.isEmpty,
                accessibilityGranted: AXIsProcessTrusted(),
                sessionIsActive: SessionActivity.shared.isActive
            )
            if shouldRun, let tap,
               !restartAfterDrain || !consumedButtons.isEmpty {
                if !wanted || restartAfterDrain {
                    isDraining = true
                    isRunning = false
                }
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                // Invalidating a tap from its own callback stack is unsafe.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.tearDownTap(replayPendingSpacesPress: false)
                    self.syncWithPreferences()
                }
            }
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown {
            if handleWindowDragKeyDown(event) { return nil }
            return Unmanaged.passUnretained(event)
        }
        if type == .scrollWheel {
            return handleSideWheel(event)
        }
        // The press this service gave back to the system. Looking at it again
        // would take it right back and never let go.
        if event.getIntegerValueField(.eventSourceUserData) == Self.replayedPressMarker {
            return Unmanaged.passUnretained(event)
        }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)

        if type == .otherMouseDown {
            if isDraining {
                return Unmanaged.passUnretained(event)
            }
            if isCapturing {
                if let capturedResult = handleUniversalCaptureButtonDown(button: button, event: event) {
                    return capturedResult
                }
                let consumesPress = isCapturingSpacesGesture
                    ? MouseSpacesGestureSupport.canBind(button)
                    : MouseButtonShortcutSupport.canMap(button)
                if consumesPress { consumedButtons.insert(button) }
                lastInputSeen = button
                return consumesPress ? nil : Unmanaged.passUnretained(event)
            }
            guard !MouseAppExceptions.shared.excludesActionTarget(.buttonShortcuts, at: event.location) else {
                return Unmanaged.passUnretained(event)
            }
            if RemoteActionMouseClaimState.claimsMouseButton(button) {
                return Unmanaged.passUnretained(event)
            }
            if button == spacesButton {
                return armSpacesGesture(event, button: button)
            }
            if handleUniversalButtonDown(button: button, event: event) {
                return nil
            }
            guard let shortcut = MouseButtonShortcutSupport.firesShortcut(
                for: button,
                isAvailable: AppFeature.mouseButtonShortcuts.isAvailable,
                isEnabled: UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled),
                mappings: mappings,
                claimedByWheel: RadialMenuSupport.claimsMouseButton)
            else { return Unmanaged.passUnretained(event) }
            consumedButtons.insert(button)
            post(shortcut)
            return nil
        }

        if handleWindowDragButtonEvent(type: type, button: button, event: event) {
            return nil
        }

        if let gesture = spacesGesture, gesture.button == button {
            switch type {
            case .otherMouseDragged:
                advanceSpacesGesture(to: event.location)
                return nil
            case .otherMouseUp:
                spacesGesture = nil
                guard gesture.tracker.didFire else {
                    // The pointer never went far enough to mean anything, so
                    // the press was only a click: hand it back first and let
                    // this release close the pair. Below the thresholds this
                    // feature costs the app nothing at all.
                    replaySpacesPress(gesture.down, proxy: proxy, at: event.location)
                    return Unmanaged.passUnretained(event)
                }
                // A press that did fire is already held in consumedButtons,
                // and the release below belongs to it.
            default:
                return nil
            }
        }

        // Up and Drag follow their Down's decision, so a mapping edited
        // mid-press can never split a gesture in half.
        guard consumedButtons.contains(button) else {
            return Unmanaged.passUnretained(event)
        }
        if type == .otherMouseUp {
            consumedButtons.remove(button)
            // The drain existed only for this release; finishing outside the
            // callback keeps the mach port teardown off the tap's own stack.
            if isDraining, consumedButtons.isEmpty {
                let shouldRestart = restartAfterDrain
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isDraining, self.consumedButtons.isEmpty else { return }
                    self.tearDownTap()
                    if shouldRestart {
                        self.syncWithPreferences()
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Spaces and Mission Control drag

    /// Holds the bound button's press back while it may still become a drag.
    /// Without a copy there is nothing to give back, and keeping a press that
    /// can never be returned is worse than not holding it at all. A press
    /// arriving while one is still held means that release never came, so the
    /// stale copy is dropped rather than replayed at a spot the pointer left.
    private func armSpacesGesture(_ event: CGEvent, button: Int64) -> Unmanaged<CGEvent>? {
        guard let down = event.copy() else { return Unmanaged.passUnretained(event) }
        spacesGesture = SpacesGesturePress(
            button: button,
            down: down,
            followsDrag: UserDefaults.standard.bool(forKey: DefaultsKey.mouseSpacesGestureFollowsDrag),
            tracker: .init(origin: event.location))
        return nil
    }

    private func advanceSpacesGesture(to point: CGPoint) {
        guard var gesture = spacesGesture else { return }
        let action = gesture.tracker.advance(to: point,
                                             now: ProcessInfo.processInfo.systemUptime)
        spacesGesture = gesture
        guard let action else { return }
        // The press has done something, so its release belongs here too and
        // the app never receives half a click.
        consumedButtons.insert(gesture.button)
        perform(MouseSpacesGestureSupport.resolved(action, followsDrag: gesture.followsDrag))
    }

    /// Spaces and the overviews are asked for the way the keyboard asks for
    /// them. The window server refuses software-simulated touch gestures, and
    /// the combination it registered for that command is the one thing it
    /// still accepts (issue #1012). A command whose shortcut the user switched
    /// off in System Settings reads as nil, and the gesture stays silent
    /// rather than pressing something else.
    private func perform(_ action: MouseSpacesGestureSupport.Action) {
        let shortcut: SpaceWindowBridge.SpaceShortcut?
        switch action {
        case .spaceLeft: shortcut = SpaceWindowBridge.spaceShortcut(.left)
        case .spaceRight: shortcut = SpaceWindowBridge.spaceShortcut(.right)
        case .missionControl: shortcut = SpaceWindowBridge.overviewShortcut(.missionControl)
        case .appExpose: shortcut = SpaceWindowBridge.overviewShortcut(.appExpose)
        }
        guard let shortcut else { return }
        SpaceWindowBridge.pressSpaceShortcut(shortcut)
    }

    /// Gives up a held press outside the release that would normally close it.
    private func flushSpacesPress(proxy: CGEventTapProxy?, at point: CGPoint?) {
        guard let gesture = spacesGesture else { return }
        spacesGesture = nil
        // Handing the press back only closes into a whole click while a
        // release is still coming. With the button already up, that release
        // reached the app on its own, and the press would be left down with
        // nothing to lift it. A press that already fired owes nothing back.
        guard !gesture.tracker.didFire,
              MouseButtonShortcutSupport.isPressed(
                  gesture.button, pressedButtons: NSEvent.pressedMouseButtons
              ) else { return }
        replaySpacesPress(gesture.down, proxy: proxy, at: point)
    }

    /// Puts a held press back into the stream. It carries the release point
    /// and the current time, so the app reads the pair as one short click on
    /// one element however long the button was held.
    private func replaySpacesPress(_ down: CGEvent, proxy: CGEventTapProxy?, at point: CGPoint?) {
        if let point { down.location = point }
        down.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        down.setIntegerValueField(.eventSourceUserData, value: Self.replayedPressMarker)
        if let proxy {
            // Posted through the tap it is leaving, which places it ahead of
            // the event this callback is about to return.
            down.tapPostEvent(proxy)
        } else {
            down.post(tap: .cgSessionEventTap)
        }
    }

    /// Smooth scrolling, Scroll Direction and linear scrolling all run at the
    /// annotated stage, after this session tap, so a tick taken here never
    /// reaches them.
    private func handleSideWheel(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        if AppSwitcher.shared.scrollNavigationActive {
            return Unmanaged.passUnretained(event)
        }
        guard Self.hasActiveSideWheelInterest,
              !isDraining,
              event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag,
              event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.horizontalRedirectTag,
              let input = sideWheelInput(for: event) else {
            return Unmanaged.passUnretained(event)
        }
        let timestamp = UInt64(event.timestamp)
        if isCapturing {
            guard sideWheelGesture.shouldFire(input, at: timestamp) else { return nil }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCapturing else { return }
                self.lastInputSeen = input
                if self.isCapturingUniversalControl {
                    self.lastCapturedControl = (input == MouseButtonShortcutSupport.sideWheelLeftInput)
                        ? .sideWheelLeft : .sideWheelRight
                }
            }
            return nil
        }
        let sourceProcessID = event.getIntegerValueField(.eventSourceUnixProcessID)
        if MouseAppExceptions.shared.excludesActionTarget(
            .buttonShortcuts, at: event.location, sourceProcessID: sourceProcessID) {
            return Unmanaged.passUnretained(event)
        }

        // Continuous thumb-wheel / horizontal-wheel document & web zoom (suppresses native horizontal scroll)
        if thumbWheelZoom.enabled {
            let wheel = ScrollInverter.directionApplied(to: event)
            let rawH: Double = {
                let pt = Double(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
                if pt != 0 { return pt }
                let fp = wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
                if fp != 0 { return fp * 12.0 }
                return Double(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * 12.0
            }()
            let stepDir = thumbWheelAccumulator.consume(
                horizontalDelta: rawH,
                timestamp: timestamp,
                invertDirection: thumbWheelZoom.invertDirection,
                sensitivity: thumbWheelZoom.sanitizedSensitivity,
                maxStepsPerSecond: thumbWheelZoom.sanitizedMaxStepsPerSecond
            )
            if stepDir != 0 {
                let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                let method = ThumbWheelZoomAccumulator.resolvedMethod(for: bid, settings: thumbWheelZoom)
                DispatchQueue.main.async {
                    ThumbWheelZoomAccumulator.dispatchZoomStep(direction: stepDir, method: method)
                }
            }
            return nil
        }

        // Universal one-shot side-wheel rules
        let control: MouseInputControl = (input == MouseButtonShortcutSupport.sideWheelLeftInput)
            ? .sideWheelLeft : .sideWheelRight
        if let rule = MouseControlProfileSupport.matchRule(
            for: control,
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            deviceName: nil,
            in: controlRules
        ) {
            guard sideWheelGesture.shouldFire(input, at: timestamp) else { return nil }
            let act = rule.action
            DispatchQueue.main.async { MacSuiteInputActionExecutor.execute(act) }
            return nil
        }

        guard let shortcut = mappings[input] else { return Unmanaged.passUnretained(event) }
        guard sideWheelGesture.shouldFire(input, at: timestamp) else { return nil }
        post(shortcut)
        return nil
    }

    // MARK: - Universal Control Tap Helpers

    private func resetUniversalInputState(at point: CGPoint) {
        thumbWheelAccumulator.reset()
        if activeWindowDragButton != nil {
            activeWindowDragButton = nil
            WindowLayoutService.shared.endExternalButtonDrag(cancelled: true, at: point)
        }
    }

    private func hasActiveUniversalInputRules() -> Bool {
        controlRules.contains(where: { $0.enabled && $0.control.isStandardMouseControl }) || thumbWheelZoom.enabled
    }

    private func handleWindowDragKeyDown(_ event: CGEvent) -> Bool {
        guard activeWindowDragButton != nil,
              event.getIntegerValueField(.keyboardEventKeycode) == 53 else {
            return false
        }
        activeWindowDragButton = nil
        WindowLayoutService.shared.endExternalButtonDrag(cancelled: true, at: event.location)
        return true
    }

    private func handleUniversalCaptureButtonDown(button: Int64, event: CGEvent) -> Unmanaged<CGEvent>?? {
        guard isCapturingUniversalControl else { return nil }
        let valid = (button >= 2 && button <= 31)
        if valid {
            consumedButtons.insert(button)
            lastCapturedControl = .mouseButton(button)
        }
        lastInputSeen = button
        return .some(valid ? nil : Unmanaged.passUnretained(event))
    }

    private func handleUniversalButtonDown(button: Int64, event: CGEvent) -> Bool {
        let featureOn = AppFeature.mouseButtonShortcuts.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled)
        guard featureOn,
              !RadialMenuSupport.claimsMouseButton(button),
              let rule = MouseControlProfileSupport.matchRule(
                  for: .mouseButton(button),
                  frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  deviceName: nil,
                  in: controlRules
              ) else {
            return false
        }
        let ts = UInt64(event.timestamp)
        guard hidppDeduplicator.shouldAccept(key: rule.control.dedupKey, at: ts) else {
            consumedButtons.insert(button)
            return true
        }
        consumedButtons.insert(button)
        switch rule.action {
        case let .windowDragMove(target):
            if WindowLayoutService.shared.beginExternalButtonDrag(mode: .move, targetMode: target, at: event.location) {
                activeWindowDragButton = button
            }
        case let .windowDragResize(target):
            if WindowLayoutService.shared.beginExternalButtonDrag(mode: .resize, targetMode: target, at: event.location) {
                activeWindowDragButton = button
            }
        default:
            let act = rule.action
            DispatchQueue.main.async { MacSuiteInputActionExecutor.execute(act) }
        }
        return true
    }

    private func handleWindowDragButtonEvent(type: CGEventType, button: Int64, event: CGEvent) -> Bool {
        guard let dragButton = activeWindowDragButton, dragButton == button else {
            return false
        }
        switch type {
        case .otherMouseDragged:
            WindowLayoutService.shared.updateExternalButtonDrag(to: event.location)
            return true
        case .otherMouseUp:
            activeWindowDragButton = nil
            WindowLayoutService.shared.endExternalButtonDrag(cancelled: false, at: event.location)
            return false
        default:
            return false
        }
    }

    // MARK: - Logitech HID++ & Universal Bluetooth Controller Handlers

    private static func currentQuartzPointerLocation() -> CGPoint {
        if let loc = CGEvent(source: nil)?.location {
            return loc
        }
        let appKit = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: appKit.x, y: primaryHeight - appKit.y)
    }

    private func beginHIDWindowDrag(key: String, mode: WindowLayoutService.ExternalButtonDragMode, target: WindowDragTargetMode) {
        endHIDWindowDrag(cancelled: true)
        let pt = Self.currentQuartzPointerLocation()
        guard WindowLayoutService.shared.beginExternalButtonDrag(mode: mode, targetMode: target, at: pt) else {
            return
        }
        activeHIDWindowDragKey = key
        hidDragGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .keyDown]) { [weak self] event in
            self?.handleHIDDragEvent(event)
        }
        hidDragLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown]) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 && self?.activeHIDWindowDragKey != nil {
                self?.endHIDWindowDrag(cancelled: true)
                return nil
            }
            self?.handleHIDDragEvent(event)
            return event
        }
    }

    private func handleHIDDragEvent(_ event: NSEvent) {
        guard activeHIDWindowDragKey != nil else { return }
        if event.type == .keyDown {
            if event.keyCode == 53 {
                endHIDWindowDrag(cancelled: true)
            }
            return
        }
        WindowLayoutService.shared.updateExternalButtonDrag(to: Self.currentQuartzPointerLocation())
    }

    private func endHIDWindowDrag(cancelled: Bool) {
        if let monitor = hidDragGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            hidDragGlobalMonitor = nil
        }
        if let monitor = hidDragLocalMonitor {
            NSEvent.removeMonitor(monitor)
            hidDragLocalMonitor = nil
        }
        guard activeHIDWindowDragKey != nil else { return }
        activeHIDWindowDragKey = nil
        WindowLayoutService.shared.endExternalButtonDrag(cancelled: cancelled, at: Self.currentQuartzPointerLocation())
    }

    private func handleLogitechCIDEvent(cid: UInt16, isDown: Bool, deviceName: String) {
        let control = MouseInputControl.logitechCID(cid)
        if isCapturingUniversalControl {
            if isDown { lastCapturedControl = control }
            return
        }
        if !isDown, activeHIDWindowDragKey == control.dedupKey {
            endHIDWindowDrag(cancelled: false)
            return
        }
        guard AppFeature.mouseButtonShortcuts.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled),
              let rule = MouseControlProfileSupport.matchRule(
                  for: control,
                  frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  deviceName: deviceName,
                  in: controlRules
              ) else { return }

        if isDown {
            let nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            guard hidppDeduplicator.shouldAccept(key: control.dedupKey, at: nowNs) else { return }
            switch rule.action {
            case let .windowDragMove(target):
                beginHIDWindowDrag(key: control.dedupKey, mode: .move, target: target)
            case let .windowDragResize(target):
                beginHIDWindowDrag(key: control.dedupKey, mode: .resize, target: target)
            default:
                MacSuiteInputActionExecutor.execute(rule.action)
            }
        }
    }

    private func handleGenericHIDButtonEvent(usagePage: UInt32, usage: UInt32, isDown: Bool, deviceName: String) {
        let label = "\(deviceName) #\(usage)"
        let control = MouseInputControl.hidButton(usagePage: usagePage, usage: usage, label: label)
        if isCapturingUniversalControl {
            if isDown { lastCapturedControl = control }
            return
        }
        if !isDown, activeHIDWindowDragKey == control.dedupKey {
            endHIDWindowDrag(cancelled: false)
            return
        }
        guard isDown,
              AppFeature.mouseButtonShortcuts.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled) else { return }
        // Match by exact (usagePage, usage) regardless of label suffix
        let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let matching = controlRules.filter {
            guard $0.enabled, case let .hidButton(p, u, _) = $0.control else { return false }
            return p == usagePage && u == usage
        }
        if let rule = MouseControlProfileSupport.matchRule(
            for: matching.first?.control ?? control,
            frontmostBundleID: bid,
            deviceName: deviceName,
            in: matching
        ) {
            switch rule.action {
            case let .windowDragMove(target):
                beginHIDWindowDrag(key: control.dedupKey, mode: .move, target: target)
            case let .windowDragResize(target):
                beginHIDWindowDrag(key: control.dedupKey, mode: .resize, target: target)
            default:
                MacSuiteInputActionExecutor.execute(rule.action)
            }
        }
    }

    private func sideWheelInput(for event: CGEvent) -> Int64? {
        let traits = ScrollWheelEventTraits(
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            scrollCount: event.getIntegerValueField(.scrollWheelEventScrollCount)
        )
        let timestamp = UInt64(event.timestamp)
        let secondsSinceGesturePhase = lastGesturePhaseTimestamp.map {
            Double(timestamp &- $0) / 1_000_000_000.0
        }
        if traits.momentumPhase != 0 || traits.scrollPhase != 0 {
            lastGesturePhaseTimestamp = timestamp
        }
        guard ScrollWheelSupport.isMouseWheel(
            traits,
            secondsSinceLastGesturePhase: secondsSinceGesturePhase) else { return nil }
        // Scroll Direction's tap used to turn the wheel at the HID stage,
        // ahead of this one, so the directions Settings recorded, and the
        // ones that fired, are the turned ones. Reading the same here keeps
        // every saved shortcut on the direction it had.
        let wheel = ScrollInverter.directionApplied(to: event)
        return MouseButtonShortcutSupport.sideWheelInput(
            isContinuous: traits.isContinuous,
            vertical: (
                line: Double(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                fixedPoint: wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                point: Double(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            ),
            horizontal: (
                line: Double(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2)),
                fixedPoint: wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
                point: Double(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
            )
        )
    }

    /// The shortcut goes out as a virtual key plus the flags a real press of
    /// it carries, nothing more. No keyboardSetUnicodeString: a forced
    /// character string on a shortcut event breaks menu key equivalent
    /// dispatch in the target app, so the combination would arrive and still
    /// do nothing.
    ///
    /// It enters where the keyboard's own presses enter, so every listener on
    /// the way sees the same press a finger would have made. Sent further
    /// along, it would still reach the app in front but stay invisible to
    /// anything watching the keyboard, which is why a shortcut belonging to
    /// the system or to another app did nothing at all (issue #401).
    private func post(_ shortcut: GlobalShortcut) {
        guard shortcut.hasUsableKeyCode else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source,
                                 virtualKey: CGKeyCode(shortcut.keyCode),
                                 keyDown: true),
              let up = CGEvent(keyboardEventSource: source,
                               virtualKey: CGKeyCode(shortcut.keyCode),
                               keyDown: false) else { return }
        let flags = shortcut.syntheticEventFlags
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
