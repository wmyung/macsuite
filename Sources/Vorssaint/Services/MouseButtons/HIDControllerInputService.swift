// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation
import IOKit
import IOKit.hid

/// Universal Bluetooth & USB HID controller / presenter / extra-button monitor.
/// Allows users to assign actions to buttons on ANY Bluetooth mouse, presentation remote,
/// dial/macro controller, or gamepad — without needing Logi Options+ or vendor drivers.
final class HIDControllerInputService: ObservableObject {
    static let shared = HIDControllerInputService()

    struct ConnectedControllerDevice: Identifiable, Equatable, Hashable {
        let id: String
        let name: String
        let vendorID: Int
        let productID: Int
        let transport: String
    }

    @Published private(set) var connectedDevices: [ConnectedControllerDevice] = []

    /// Fired on main thread when a monitored non-standard HID button transitions down (`isDown == true`) or up.
    var onButtonEvent: ((_ usagePage: UInt32, _ usage: UInt32, _ isDown: Bool, _ deviceName: String) -> Void)?

    private struct HeldHIDButton: Hashable {
        let deviceName: String
        let usagePage: UInt32
        let usage: UInt32
    }

    private var hidManager: IOHIDManager?
    private var isListening = false
    private var activeButtons = Set<HeldHIDButton>()

    private init() {}

    func sync(enabled: Bool, captureActive: Bool, hasHIDRules: Bool) {
        let shouldListen = enabled && (captureActive || hasHIDRules)
        if shouldListen {
            startIfNeeded()
        } else {
            stop()
        }
    }

    func refreshDevices() {
        if hidManager == nil {
            let temp = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatchingMultiple(temp, Self.matchingDictionaries as CFArray)
            IOHIDManagerOpen(temp, IOOptionBits(kIOHIDOptionsTypeNone))
            let list = Self.collectDevices(from: temp)
            IOHIDManagerClose(temp, IOOptionBits(kIOHIDOptionsTypeNone))
            DispatchQueue.main.async { self.connectedDevices = list }
        } else if let mgr = hidManager {
            let list = Self.collectDevices(from: mgr)
            DispatchQueue.main.async { self.connectedDevices = list }
        }
    }

    func stop() {
        guard isListening else { return }
        isListening = false
        let held = activeButtons
        activeButtons.removeAll()
        for btn in held {
            onButtonEvent?(btn.usagePage, btn.usage, false, btn.deviceName)
        }
        if let mgr = hidManager {
            hidManager = nil
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }

    private static let matchingDictionaries: [[String: Any]] = [
        [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
         kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Mouse],
        [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
         kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Pointer],
        [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
         kIOHIDDeviceUsageKey as String: kHIDUsage_GD_GamePad],
        [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
         kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Joystick],
        [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
         kIOHIDDeviceUsageKey as String: kHIDUsage_GD_MultiAxisController],
        [kIOHIDDeviceUsagePageKey as String: kHIDPage_Consumer,
         kIOHIDDeviceUsageKey as String: kHIDUsage_Csmr_ConsumerControl],
    ]

    private func startIfNeeded() {
        guard !isListening else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(mgr, Self.matchingDictionaries as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, _ in
            guard let context else { return }
            let svc = Unmanaged<HIDControllerInputService>.fromOpaque(context).takeUnretainedValue()
            svc.refreshDevices()
        }, ctx)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            let svc = Unmanaged<HIDControllerInputService>.fromOpaque(context).takeUnretainedValue()
            let deviceName = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "HID Controller"
            let released = svc.activeButtons.filter { $0.deviceName == deviceName }
            for btn in released {
                svc.activeButtons.remove(btn)
                svc.onButtonEvent?(btn.usagePage, btn.usage, false, btn.deviceName)
            }
            svc.refreshDevices()
        }, ctx)

        IOHIDManagerRegisterInputValueCallback(mgr, { context, _, _, value in
            guard let context else { return }
            let svc = Unmanaged<HIDControllerInputService>.fromOpaque(context).takeUnretainedValue()
            svc.handleInputValue(value)
        }, ctx)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        hidManager = mgr
        isListening = true
        refreshDevices()
    }

    private func handleInputValue(_ value: IOHIDValue) {
        let elem = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(elem)
        let usage = IOHIDElementGetUsage(elem)
        let intVal = IOHIDValueGetIntegerValue(value)

        let device = IOHIDElementGetDevice(elem)
        let isMouseOrPointer = IOHIDDeviceConformsTo(device, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse))
            || IOHIDDeviceConformsTo(device, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Pointer))

        // For standard mice/pointers, CGEventTap already owns Button page 0x09 cleanly.
        // For non-mouse Bluetooth controllers, remotes, and gamepads, accept ALL buttons 1...32 (including 1 & 2)
        // as well as Consumer page 0x0C remote buttons.
        if usagePage == UInt32(kHIDPage_Button) && isMouseOrPointer {
            return
        }
        let isConsumerButton = (usagePage == UInt32(kHIDPage_Consumer) && usage >= 0x20 && usage <= 0x2FF)
        let isControllerButton = (usagePage == UInt32(kHIDPage_Button) && usage >= 1 && usage <= 32)
        guard isConsumerButton || isControllerButton else { return }

        let deviceName = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "HID Controller"

        let held = HeldHIDButton(deviceName: deviceName, usagePage: usagePage, usage: usage)
        let isDown = intVal != 0
        if isDown {
            guard activeButtons.insert(held).inserted else { return }
        } else {
            guard activeButtons.remove(held) != nil else { return }
        }
        onButtonEvent?(usagePage, usage, isDown, deviceName)
    }

    private static func collectDevices(from manager: IOHIDManager) -> [ConnectedControllerDevice] {
        guard let cfSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
        var seen = Set<String>()
        var result: [ConnectedControllerDevice] = []
        for dev in cfSet {
            let name = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? "Pointer / Controller"
            let vendor = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let product = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let transport = (IOHIDDeviceGetProperty(dev, kIOHIDTransportKey as CFString) as? String) ?? "HID"
            let id = "\(vendor):\(product):\(name)"
            guard seen.insert(id).inserted else { continue }
            result.append(ConnectedControllerDevice(
                id: id,
                name: name,
                vendorID: vendor,
                productID: product,
                transport: transport
            ))
        }
        return result.sorted { $0.name < $1.name }
    }
}
