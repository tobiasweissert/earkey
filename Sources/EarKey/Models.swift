import CoreGraphics
import Foundation

struct HIDDeviceDescriptor: Codable, Hashable, Identifiable {
    var vendorID: Int
    var productID: Int
    var manufacturer: String
    var product: String
    var transport: String
    var serialNumber: String?
    var locationID: UInt64? = nil
    var registryID: UInt64

    var id: String {
        if let serialNumber, !serialNumber.isEmpty {
            return "\(vendorID):\(productID):\(serialNumber):\(transport)"
        }
        return "\(vendorID):\(productID):\(manufacturer):\(product):\(transport)"
    }

    var displayName: String {
        if !product.isEmpty { return product }
        if !manufacturer.isEmpty { return "\(manufacturer) HID device" }
        return "HID device"
    }

    /// Multiple HID interfaces from one USB accessory share a location ID but
    /// have different registry IDs. Use the location to count the accessory once.
    var physicalConnectionID: String {
        if let locationID, locationID != 0 {
            return "\(vendorID):\(productID):\(locationID):\(transport)"
        }
        return "\(id):\(registryID)"
    }

    func matches(_ other: HIDDeviceDescriptor) -> Bool {
        guard vendorID == other.vendorID,
              productID == other.productID,
              manufacturer == other.manufacturer,
              product == other.product,
              transport == other.transport
        else { return false }

        if let serialNumber, !serialNumber.isEmpty {
            return serialNumber == other.serialNumber
        }
        return true
    }
}

enum USBConnectionResolver {
    static func connectedDeviceCount(_ devices: [HIDDeviceDescriptor]) -> Int {
        Set(devices.compactMap { device in
            switch HeadsetKind.classify(device) {
            case .usbEarPods, .usbHeadset: return device.physicalConnectionID
            default: return nil
            }
        }).count
    }

    static func removingDevice(
        at locationID: UInt64,
        from devices: [HIDDeviceDescriptor]
    ) -> [HIDDeviceDescriptor] {
        devices.filter { $0.locationID != locationID }
    }
}

enum HeadsetKind: String, Codable, CaseIterable {
    case usbEarPods
    case usbHeadset
    case analogJack

    var diagnosticLabel: String {
        switch self {
        case .usbEarPods: return "USB-C"
        case .usbHeadset: return "USB"
        case .analogJack: return "3.5 mm"
        }
    }

    static func classify(_ device: HIDDeviceDescriptor) -> HeadsetKind? {
        if device.transport.caseInsensitiveCompare("USB") == .orderedSame,
           device.vendorID == 1452,
           device.product.caseInsensitiveCompare("EarPods") == .orderedSame {
            return .usbEarPods
        }

        // HIDService only delivers Consumer Control devices.  Accept generic USB
        // headset/remotes here, while keeping keyboard and trackpad interfaces out.
        if device.transport.caseInsensitiveCompare("USB") == .orderedSame,
           !device.product.localizedCaseInsensitiveContains("keyboard"),
           !device.product.localizedCaseInsensitiveContains("trackpad") {
            return .usbHeadset
        }

        if device.transport.caseInsensitiveCompare("Audio") == .orderedSame,
           device.manufacturer.caseInsensitiveCompare("Apple") == .orderedSame,
           device.product.caseInsensitiveCompare("Headset") == .orderedSame {
            return .analogJack
        }

        if device.transport.caseInsensitiveCompare("Audio") == .orderedSame,
           !device.product.localizedCaseInsensitiveContains("keyboard"),
           !device.product.localizedCaseInsensitiveContains("trackpad") {
            return .analogJack
        }

        return nil
    }
}

enum AnalogConnectionState: Equatable {
    case connected
    case disconnected
    case readyUnknown
}

enum AnalogJackStateResolver {
    static func resolve(
        jackIsConnected: Bool?,
        activeOutputName: String?
    ) -> AnalogConnectionState {
        if let jackIsConnected {
            return jackIsConnected ? .connected : .disconnected
        }

        guard let normalized = activeOutputName?.lowercased(), !normalized.isEmpty else {
            return .readyUnknown
        }
        if normalized.contains("headphone") || normalized.contains("headset") {
            return .connected
        }
        if normalized.contains("speaker") || normalized.contains("internal") {
            return .disconnected
        }
        return .readyUnknown
    }
}

struct HIDControl: Codable, Hashable {
    var usagePage: UInt32
    var usage: UInt32

    static let volumeUp = HIDControl(usagePage: 0x0C, usage: 0xE9)
    static let volumeDown = HIDControl(usagePage: 0x0C, usage: 0xEA)

    var displayName: String {
        guard usagePage == 0x0C else {
            return String(format: "Usage 0x%X:0x%X", usagePage, usage)
        }
        return Self.consumerNames[usage]
            ?? String(format: "Consumer control 0x%X", usage)
    }

    static let consumerNames: [UInt32: String] = [
        0xB0: "Play",
        0xB1: "Pause",
        0xB2: "Record",
        0xB3: "Fast Forward",
        0xB4: "Rewind",
        0xB5: "Next Track",
        0xB6: "Previous Track",
        0xB7: "Stop",
        0xCD: "Play / Pause",
        0xCF: "Voice Command",
        0xE2: "Mute",
        0xE9: "Volume Up",
        0xEA: "Volume Down",
    ]

    static let passthroughUsages: Set<UInt32> = [
        0xB0, 0xB1, 0xB3, 0xB4, 0xB5, 0xB6, 0xCD, 0xCF, 0xE2, 0xE9, 0xEA,
    ]
}

enum ShortcutModifier: String, Codable, CaseIterable, Hashable {
    case control
    case option
    case shift
    case command
    case function

    var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        case .function: return "fn"
        }
    }

    var keyCode: CGKeyCode {
        switch self {
        case .control: return 59
        case .option: return 58
        case .shift: return 56
        case .command: return 55
        case .function: return 63
        }
    }
}

struct KeyboardShortcut: Codable, Hashable {
    var keyCode: UInt16?
    var modifiers: [ShortcutModifier]
    var keyName: String?

    var isEmpty: Bool { keyCode == nil && modifiers.isEmpty }

    var displayName: String {
        let modifierText = modifiers.map(\.symbol).joined()
        if let keyName { return modifierText + keyName }
        return modifierText.isEmpty ? "Not set" : modifierText
    }
}

enum MappingMode: String, Codable, CaseIterable, Identifiable {
    case holdThrough
    case oneShot

    var id: String { rawValue }
    var label: String { self == .holdThrough ? "Hold-through" : "One-shot" }
    var help: String {
        self == .holdThrough
            ? "Hold the shortcut for as long as the headset button is held."
            : "Send one complete shortcut when the headset button is pressed."
    }
}

enum StarterMapping: CaseIterable, Hashable, Identifiable {
    case wisprFlow
    case teamsMute
    case googleMeetMute
    case appleDictation
    case cursorVoicePrompt
    case keynoteClicker

    var id: Self { self }

    var title: String {
        switch self {
        case .wisprFlow: return "Wispr Flow"
        case .teamsMute: return "Mute Teams"
        case .googleMeetMute: return "Mute Google Meet"
        case .appleDictation: return "Apple Dictation"
        case .cursorVoicePrompt: return "Cursor / VS Code"
        case .keynoteClicker: return "Keynote Clicker"
        }
    }

    var detail: String {
        switch self {
        case .wisprFlow: return "fn"
        case .teamsMute: return "⌘⇧M"
        case .googleMeetMute: return "⌘D"
        case .appleDictation: return "fn D"
        case .cursorVoicePrompt: return "⌃⌥V"
        case .keynoteClicker: return "All 3 buttons"
        }
    }

    var shortcut: KeyboardShortcut {
        switch self {
        case .wisprFlow:
            return KeyboardShortcut(keyCode: nil, modifiers: [.function], keyName: nil)
        case .teamsMute:
            return KeyboardShortcut(keyCode: 46, modifiers: [.command, .shift], keyName: "M")
        case .googleMeetMute:
            return KeyboardShortcut(keyCode: 2, modifiers: [.command], keyName: "D")
        case .appleDictation:
            return KeyboardShortcut(keyCode: 2, modifiers: [.function], keyName: "D")
        case .cursorVoicePrompt:
            return KeyboardShortcut(keyCode: 9, modifiers: [.control, .option], keyName: "V")
        case .keynoteClicker:
            return KeyboardShortcut(keyCode: 124, modifiers: [], keyName: "→")
        }
    }

    var mode: MappingMode {
        switch self {
        case .wisprFlow, .cursorVoicePrompt: return .holdThrough
        default: return .oneShot
        }
    }
}

struct MappingRule: Codable, Hashable, Identifiable {
    var id = UUID()
    var control: HIDControl
    var shortcut: KeyboardShortcut
    var mode: MappingMode
    var isEnabled = true
}

struct ApplicationMappingProfile: Codable, Hashable, Identifiable {
    var id = UUID()
    var bundleIdentifier: String
    var applicationName: String
    var mappings: [MappingRule] = []
}

enum ApplicationMappingResolver {
    static func effectiveMappings(
        defaults: [MappingRule],
        profiles: [ApplicationMappingProfile],
        frontmostBundleIdentifier: String?,
        isEnabled: Bool
    ) -> [MappingRule] {
        let enabledDefaults = defaults.filter(\.isEnabled)
        guard isEnabled,
              let frontmostBundleIdentifier,
              let profile = profiles.first(where: {
                  $0.bundleIdentifier.caseInsensitiveCompare(frontmostBundleIdentifier) == .orderedSame
              })
        else {
            return enabledDefaults
        }

        let overrides = profile.mappings.filter(\.isEnabled)
        let overriddenControls = Set(overrides.map(\.control))
        return overrides + enabledDefaults.filter { !overriddenControls.contains($0.control) }
    }
}

struct LearnedInput: Hashable {
    var device: HIDDeviceDescriptor
    var control: HIDControl
    var isPressed: Bool
}

enum CaptureStatus: Equatable {
    case disabled
    case needsPermission
    case discovering
    case active(Int)
    case unsupported(String)
    case error(String)
}

enum RoutedAction: Equatable {
    case press(UUID, KeyboardShortcut)
    case release(UUID)
    case oneShot(KeyboardShortcut)
    case passThrough(HIDControl, isPressed: Bool, isRepeat: Bool)
}

enum MappingRouter {
    static func action(
        for input: LearnedInput,
        isRepeat: Bool,
        mappings: [MappingRule]
    ) -> RoutedAction? {
        guard HeadsetKind.classify(input.device) != nil else { return nil }
        let rule = mappings.first {
            $0.isEnabled && $0.control == input.control
        }
        guard let rule else {
            return .passThrough(input.control, isPressed: input.isPressed, isRepeat: isRepeat)
        }

        switch rule.mode {
        case .holdThrough:
            if input.isPressed {
                return isRepeat ? nil : .press(rule.id, rule.shortcut)
            }
            return .release(rule.id)
        case .oneShot:
            return input.isPressed && !isRepeat ? .oneShot(rule.shortcut) : nil
        }
    }
}

struct SynthesizedKeyEvent: Equatable {
    var keyCode: UInt16
    var isDown: Bool
    var activeModifiers: Set<ShortcutModifier>
}

enum ShortcutSequence {
    static func keyDownEvents(for shortcut: KeyboardShortcut) -> [SynthesizedKeyEvent] {
        var active = Set<ShortcutModifier>()
        var events: [SynthesizedKeyEvent] = []
        for modifier in shortcut.modifiers {
            active.insert(modifier)
            events.append(SynthesizedKeyEvent(
                keyCode: UInt16(modifier.keyCode),
                isDown: true,
                activeModifiers: active
            ))
        }
        if let keyCode = shortcut.keyCode {
            events.append(SynthesizedKeyEvent(
                keyCode: keyCode,
                isDown: true,
                activeModifiers: active
            ))
        }
        return events
    }

    static func keyUpEvents(for shortcut: KeyboardShortcut) -> [SynthesizedKeyEvent] {
        var active = Set(shortcut.modifiers)
        var events: [SynthesizedKeyEvent] = []
        if let keyCode = shortcut.keyCode {
            events.append(SynthesizedKeyEvent(
                keyCode: keyCode,
                isDown: false,
                activeModifiers: active
            ))
        }
        for modifier in shortcut.modifiers.reversed() {
            active.remove(modifier)
            events.append(SynthesizedKeyEvent(
                keyCode: UInt16(modifier.keyCode),
                isDown: false,
                activeModifiers: active
            ))
        }
        return events
    }
}
