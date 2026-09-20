import Foundation
import IOKit
import IOKit.hid

final class HIDService {
    enum Mode {
        case stopped
        case discovery
        case capture
    }

    var onDeviceAdded: ((HIDDeviceDescriptor) -> Void)?
    var onDeviceRemoved: ((HIDDeviceDescriptor) -> Void)?
    var onInput: ((LearnedInput, Bool) -> Void)?
    var onError: ((String) -> Void)?

    private var manager: IOHIDManager?
    private var devices: [UInt64: HIDDeviceDescriptor] = [:]
    private var pressed = Set<String>()
    private(set) var mode: Mode = .stopped

    func startDiscovery() {
        stop()
        mode = .discovery
        openManager(matches: Self.supportedDeviceMatches, seize: false)
    }

    func startCapture() {
        stop()
        mode = .capture
        openManager(matches: Self.supportedDeviceMatches, seize: true)
    }

    func stop() {
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(
                manager,
                CFRunLoopGetMain(),
                CFRunLoopMode.defaultMode.rawValue
            )
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = nil
        }
        devices.removeAll()
        pressed.removeAll()
        mode = .stopped
    }

    private func openManager(matches: [[String: Any]], seize: Bool) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, Self.deviceAddedCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, Self.deviceRemovedCallback, context)
        IOHIDManagerRegisterInputValueCallback(manager, Self.inputCallback, context)
        IOHIDManagerScheduleWithRunLoop(
            manager,
            CFRunLoopGetMain(),
            CFRunLoopMode.defaultMode.rawValue
        )

        let options = seize
            ? IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
            : IOOptionBits(kIOHIDOptionsTypeNone)

        let result = IOHIDManagerOpen(manager, options)
        guard result == kIOReturnSuccess else {
            onError?("Could not open HID controls (IOKit \(String(format: "0x%08X", result))).")
            stop()
            return
        }
    }

    private func deviceAdded(_ device: IOHIDDevice) {
        let descriptor = Self.describe(device)
        guard HeadsetKind.classify(descriptor) != nil else { return }
        devices[descriptor.registryID] = descriptor

        if case .capture = mode {
            let unsupported = Self.unsupportedConsumerUsages(device)
            if !unsupported.isEmpty {
                let list = unsupported
                    .map { String(format: "0x%X", $0) }
                    .joined(separator: ", ")
                onError?("\(descriptor.displayName) has controls EarKey cannot safely pass through: \(list).")
                return
            }
        }
        onDeviceAdded?(descriptor)
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        let descriptor = Self.describe(device)
        guard devices[descriptor.registryID] != nil else { return }
        devices.removeValue(forKey: descriptor.registryID)
        pressed = pressed.filter { !$0.hasPrefix("\(descriptor.registryID):") }
        onDeviceRemoved?(descriptor)
    }

    private func received(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        guard usagePage == 0x0C, usage != 0 else { return }

        let rawValue = IOHIDValueGetIntegerValue(value)
        guard rawValue == 0 || rawValue == 1 else { return }
        let descriptor = Self.describe(device)
        let control = HIDControl(usagePage: usagePage, usage: usage)
        let key = "\(descriptor.registryID):\(usagePage):\(usage)"
        let isPressed = rawValue != 0
        let isRepeat = isPressed && pressed.contains(key)
        if isPressed { pressed.insert(key) } else { pressed.remove(key) }
        onInput?(LearnedInput(device: descriptor, control: control, isPressed: isPressed), isRepeat)
    }

    private static let deviceAddedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        Unmanaged<HIDService>.fromOpaque(context).takeUnretainedValue().deviceAdded(device)
    }

    private static let deviceRemovedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        Unmanaged<HIDService>.fromOpaque(context).takeUnretainedValue().deviceRemoved(device)
    }

    private static let inputCallback: IOHIDValueCallback = { context, _, _, value in
        guard let context else { return }
        Unmanaged<HIDService>.fromOpaque(context).takeUnretainedValue().received(value)
    }

    private static let consumerControlMatch: [String: Any] = [
        kIOHIDDeviceUsagePageKey as String: 0x0C,
        kIOHIDDeviceUsageKey as String: 0x01,
    ]

    /// These dictionaries are deliberately narrower than a generic consumer-control
    /// match so keyboards, Bluetooth AVRCP devices, and unrelated media controls are
    /// never opened or seized.
    private static let supportedDeviceMatches: [[String: Any]] = {
        var usb = consumerControlMatch
        usb[kIOHIDVendorIDKey as String] = 1452
        usb[kIOHIDProductKey as String] = "EarPods"
        usb[kIOHIDTransportKey as String] = "USB"

        var analog = consumerControlMatch
        analog[kIOHIDManufacturerKey as String] = "Apple"
        analog[kIOHIDProductKey as String] = "Headset"
        analog[kIOHIDTransportKey as String] = "Audio"
        return [usb, analog]
    }()

    private static func describe(_ device: IOHIDDevice) -> HIDDeviceDescriptor {
        var registryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &registryID)
        return HIDDeviceDescriptor(
            vendorID: integerProperty(device, kIOHIDVendorIDKey),
            productID: integerProperty(device, kIOHIDProductIDKey),
            manufacturer: stringProperty(device, kIOHIDManufacturerKey),
            product: stringProperty(device, kIOHIDProductKey),
            transport: stringProperty(device, kIOHIDTransportKey),
            serialNumber: optionalStringProperty(device, kIOHIDSerialNumberKey),
            registryID: registryID
        )
    }

    private static func integerProperty(_ device: IOHIDDevice, _ key: String) -> Int {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
    }

    private static func stringProperty(_ device: IOHIDDevice, _ key: String) -> String {
        IOHIDDeviceGetProperty(device, key as CFString) as? String ?? ""
    }

    private static func optionalStringProperty(_ device: IOHIDDevice, _ key: String) -> String? {
        let value = stringProperty(device, key)
        return value.isEmpty ? nil : value
    }

    private static func unsupportedConsumerUsages(_ device: IOHIDDevice) -> [UInt32] {
        let matching = [kIOHIDElementUsagePageKey as String: 0x0C] as CFDictionary
        guard let elements = IOHIDDeviceCopyMatchingElements(
            device,
            matching,
            IOOptionBits(kIOHIDOptionsTypeNone)
        ) as? [IOHIDElement] else { return [] }

        return Array(Set(elements.compactMap { element in
            let type = IOHIDElementGetType(element)
            guard type != kIOHIDElementTypeCollection else { return nil }
            let usage = IOHIDElementGetUsage(element)
            guard usage != 0, !HIDControl.passthroughUsages.contains(usage) else { return nil }
            return usage
        })).sorted()
    }
}
