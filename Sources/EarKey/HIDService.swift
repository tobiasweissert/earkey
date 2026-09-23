import Foundation
import IOKit
import IOKit.hid

struct HIDElementIdentity: Hashable {
    var registryID: UInt64
    var cookie: UInt32
}

struct HIDElementValueDescriptor {
    var identity: HIDElementIdentity
    var usagePage: UInt32
    var usage: UInt32
    var isArray: Bool
}

struct HIDDecodedTransition: Equatable {
    var control: HIDControl
    var isPressed: Bool
    var isRepeat: Bool
}

enum HIDValueInterpretationError: Error, Equatable {
    case invalidValue(Int)
    case unsupportedUsage(UInt32)
}

/// Normalizes the two Consumer Control report styles used by wired headsets.
/// Variable elements carry a fixed usage and a 0/1 value. Selector arrays carry
/// the active usage in the value itself, with zero meaning that the slot is empty.
struct HIDValueInterpreter {
    private var pressedVariables = Set<HIDElementIdentity>()
    private var selectedControls: [HIDElementIdentity: HIDControl] = [:]

    mutating func interpret(
        descriptor: HIDElementValueDescriptor,
        rawValue: Int
    ) throws -> [HIDDecodedTransition] {
        guard descriptor.usagePage == 0x0C else { return [] }

        if descriptor.isArray {
            return try interpretSelector(descriptor: descriptor, rawValue: rawValue)
        }

        guard HIDControl.passthroughUsages.contains(descriptor.usage) else {
            throw HIDValueInterpretationError.unsupportedUsage(descriptor.usage)
        }
        guard rawValue == 0 || rawValue == 1 else {
            throw HIDValueInterpretationError.invalidValue(rawValue)
        }

        let control = HIDControl(usagePage: descriptor.usagePage, usage: descriptor.usage)
        if rawValue == 1 {
            let isRepeat = !pressedVariables.insert(descriptor.identity).inserted
            return [HIDDecodedTransition(control: control, isPressed: true, isRepeat: isRepeat)]
        }

        pressedVariables.remove(descriptor.identity)
        return [HIDDecodedTransition(control: control, isPressed: false, isRepeat: false)]
    }

    mutating func clear(registryID: UInt64) {
        pressedVariables = pressedVariables.filter { $0.registryID != registryID }
        selectedControls = selectedControls.filter { $0.key.registryID != registryID }
    }

    mutating func clear() {
        pressedVariables.removeAll()
        selectedControls.removeAll()
    }

    private mutating func interpretSelector(
        descriptor: HIDElementValueDescriptor,
        rawValue: Int
    ) throws -> [HIDDecodedTransition] {
        guard rawValue >= 0, rawValue <= Int(UInt32.max) else {
            throw HIDValueInterpretationError.invalidValue(rawValue)
        }

        let previous = selectedControls[descriptor.identity]
        let next: HIDControl?
        if rawValue == 0 {
            next = nil
        } else {
            let usage = UInt32(rawValue)
            guard HIDControl.passthroughUsages.contains(usage) else {
                throw HIDValueInterpretationError.unsupportedUsage(usage)
            }
            next = HIDControl(usagePage: descriptor.usagePage, usage: usage)
        }

        if previous == next {
            guard let next else { return [] }
            return [HIDDecodedTransition(control: next, isPressed: true, isRepeat: true)]
        }

        var transitions: [HIDDecodedTransition] = []
        if let previous {
            transitions.append(HIDDecodedTransition(
                control: previous,
                isPressed: false,
                isRepeat: false
            ))
        }
        if let next {
            transitions.append(HIDDecodedTransition(
                control: next,
                isPressed: true,
                isRepeat: false
            ))
            selectedControls[descriptor.identity] = next
        } else {
            selectedControls.removeValue(forKey: descriptor.identity)
        }
        return transitions
    }
}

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
    var onCaptureUnavailable: ((HIDDeviceDescriptor, String) -> Void)?

    private var manager: IOHIDManager?
    private var devices: [UInt64: HIDDeviceDescriptor] = [:]
    private var capturedDevices: [UInt64: IOHIDDevice] = [:]
    private var interpreter = HIDValueInterpreter()
    private(set) var mode: Mode = .stopped

    func startDiscovery() {
        stop()
        mode = .discovery
        openManager(matches: Self.supportedDeviceMatches)
    }

    func startCapture() {
        stop()
        mode = .capture
        openManager(matches: Self.supportedDeviceMatches)
    }

    func stop() {
        for device in capturedDevices.values {
            IOHIDDeviceUnscheduleFromRunLoop(
                device,
                CFRunLoopGetMain(),
                CFRunLoopMode.defaultMode.rawValue
            )
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        capturedDevices.removeAll()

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
        interpreter.clear()
        mode = .stopped
    }

    private func openManager(matches: [[String: Any]]) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, Self.deviceAddedCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, Self.deviceRemovedCallback, context)
        IOHIDManagerScheduleWithRunLoop(
            manager,
            CFRunLoopGetMain(),
            CFRunLoopMode.defaultMode.rawValue
        )

        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            onError?("Could not discover HID controls (IOKit \(Self.hex(result))).")
            stop()
            return
        }
    }

    private func deviceAdded(_ discoveryDevice: IOHIDDevice) {
        let descriptor = Self.describe(discoveryDevice)
        guard HeadsetKind.classify(descriptor) != nil,
              devices[descriptor.registryID] == nil
        else { return }

        if case .capture = mode {
            let unsupported = Self.unsupportedVariableConsumerUsages(discoveryDevice)
            if !unsupported.isEmpty {
                let list = unsupported.map { String(format: "0x%X", $0) }.joined(separator: ", ")
                captureUnavailable(
                    descriptor,
                    reason: "This remote exposes controls EarKey cannot safely pass through: \(list)."
                )
                return
            }

            guard let captureDevice = IOHIDDeviceCreate(
                kCFAllocatorDefault,
                IOHIDDeviceGetService(discoveryDevice)
            ) else {
                captureUnavailable(descriptor, reason: "EarKey could not create an exclusive HID connection.")
                return
            }

            let result = IOHIDDeviceOpen(
                captureDevice,
                IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
            )
            guard result == kIOReturnSuccess else {
                captureUnavailable(
                    descriptor,
                    reason: "EarKey could not capture this remote exclusively (IOKit \(Self.hex(result)))."
                )
                return
            }

            let context = Unmanaged.passUnretained(self).toOpaque()
            IOHIDDeviceRegisterInputValueCallback(captureDevice, Self.inputCallback, context)
            IOHIDDeviceScheduleWithRunLoop(
                captureDevice,
                CFRunLoopGetMain(),
                CFRunLoopMode.defaultMode.rawValue
            )
            capturedDevices[descriptor.registryID] = captureDevice
        }

        devices[descriptor.registryID] = descriptor
        onDeviceAdded?(descriptor)
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        let descriptor = Self.describe(device)
        guard let known = devices.removeValue(forKey: descriptor.registryID) else { return }
        closeCapturedDevice(registryID: descriptor.registryID)
        onDeviceRemoved?(known)
    }

    private func received(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        let descriptor = Self.describe(device)
        guard devices[descriptor.registryID] != nil else { return }

        let valueDescriptor = HIDElementValueDescriptor(
            identity: HIDElementIdentity(
                registryID: descriptor.registryID,
                cookie: IOHIDElementGetCookie(element)
            ),
            usagePage: IOHIDElementGetUsagePage(element),
            usage: IOHIDElementGetUsage(element),
            isArray: IOHIDElementIsArray(element)
        )

        do {
            let transitions = try interpreter.interpret(
                descriptor: valueDescriptor,
                rawValue: IOHIDValueGetIntegerValue(value)
            )
            for transition in transitions {
                onInput?(
                    LearnedInput(
                        device: descriptor,
                        control: transition.control,
                        isPressed: transition.isPressed
                    ),
                    transition.isRepeat
                )
            }
        } catch HIDValueInterpretationError.unsupportedUsage(let usage) {
            closeCapturedDevice(registryID: descriptor.registryID)
            onCaptureUnavailable?(
                descriptor,
                "This remote emitted an unsupported Consumer control (\(String(format: "0x%X", usage)))."
            )
        } catch {
            closeCapturedDevice(registryID: descriptor.registryID)
            onCaptureUnavailable?(descriptor, "This remote emitted an invalid HID control value.")
        }
    }

    private func closeCapturedDevice(registryID: UInt64) {
        guard let device = capturedDevices.removeValue(forKey: registryID) else {
            interpreter.clear(registryID: registryID)
            return
        }
        IOHIDDeviceUnscheduleFromRunLoop(
            device,
            CFRunLoopGetMain(),
            CFRunLoopMode.defaultMode.rawValue
        )
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        interpreter.clear(registryID: registryID)
    }

    private func captureUnavailable(_ descriptor: HIDDeviceDescriptor, reason: String) {
        onCaptureUnavailable?(descriptor, reason)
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

    /// Match the standard Consumer Control collection used by wired USB and audio
    /// headsets. The per-device classifier rejects keyboard/trackpad interfaces;
    /// there is intentionally no vendor or product-name allowlist.
    private static let supportedDeviceMatches: [[String: Any]] = {
        var usb = consumerControlMatch
        usb[kIOHIDTransportKey as String] = "USB"

        var audio = consumerControlMatch
        audio[kIOHIDTransportKey as String] = "Audio"
        return [usb, audio]
    }()

    private static func describe(_ device: IOHIDDevice) -> HIDDeviceDescriptor {
        var registryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &registryID)
        let rawLocationID = integerProperty(device, kIOHIDLocationIDKey)
        return HIDDeviceDescriptor(
            vendorID: integerProperty(device, kIOHIDVendorIDKey),
            productID: integerProperty(device, kIOHIDProductIDKey),
            manufacturer: stringProperty(device, kIOHIDManufacturerKey),
            product: stringProperty(device, kIOHIDProductKey),
            transport: stringProperty(device, kIOHIDTransportKey),
            serialNumber: optionalStringProperty(device, kIOHIDSerialNumberKey),
            locationID: rawLocationID == 0 ? nil : UInt64(rawLocationID),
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

    /// Array elements advertise a wildcard usage and carry the selected usage in
    /// each value, so they are validated at runtime by HIDValueInterpreter.
    private static func unsupportedVariableConsumerUsages(_ device: IOHIDDevice) -> [UInt32] {
        let matching = [kIOHIDElementUsagePageKey as String: 0x0C] as CFDictionary
        guard let elements = IOHIDDeviceCopyMatchingElements(
            device,
            matching,
            IOOptionBits(kIOHIDOptionsTypeNone)
        ) as? [IOHIDElement] else { return [] }

        return Array(Set(elements.compactMap { element in
            let type = IOHIDElementGetType(element)
            guard type != kIOHIDElementTypeCollection,
                  !IOHIDElementIsArray(element)
            else { return nil }
            let usage = IOHIDElementGetUsage(element)
            guard usage != 0, !HIDControl.passthroughUsages.contains(usage) else { return nil }
            return usage
        })).sorted()
    }

    private static func hex(_ result: IOReturn) -> String {
        String(format: "0x%08X", UInt32(bitPattern: result))
    }
}
