import XCTest
@testable import EarKey

final class ModelTests: XCTestCase {
    private let device = HIDDeviceDescriptor(
        vendorID: 1452,
        productID: 42,
        manufacturer: "Apple",
        product: "EarPods",
        transport: "USB",
        serialNumber: nil,
        registryID: 1
    )
    private let control = HIDControl(usagePage: 0x0C, usage: 0xCD)
    private let shortcut = KeyboardShortcut(
        keyCode: nil,
        modifiers: [.function],
        keyName: nil
    )

    private var analogDevice: HIDDeviceDescriptor {
        HIDDeviceDescriptor(
            vendorID: 0,
            productID: 0,
            manufacturer: "Apple",
            product: "Headset",
            transport: "Audio",
            serialNumber: nil,
            registryID: 2
        )
    }

    func testFingerprintIgnoresRegistryIDWhenNoSerialExists() {
        var reconnected = device
        reconnected.registryID = 999
        XCTAssertTrue(device.matches(reconnected))
    }

    func testFingerprintUsesSerialWhenAvailable() {
        var first = device
        first.serialNumber = "one"
        var second = first
        second.serialNumber = "two"
        XCTAssertFalse(first.matches(second))
    }

    func testUSBConnectionCountsMultipleInterfacesAtOneLocationOnce() {
        var firstInterface = device
        firstInterface.locationID = 0x1100000
        var secondInterface = firstInterface
        secondInterface.registryID = 999

        XCTAssertEqual(
            USBConnectionResolver.connectedDeviceCount([firstInterface, secondInterface]),
            1
        )
    }

    func testUSBConnectionCountsDifferentPhysicalLocationsSeparately() {
        var firstDevice = device
        firstDevice.locationID = 0x1100000
        var secondDevice = firstDevice
        secondDevice.locationID = 0x1200000
        secondDevice.registryID = 999

        XCTAssertEqual(
            USBConnectionResolver.connectedDeviceCount([firstDevice, secondDevice]),
            2
        )
    }

    func testGenericUSBAudioCountsAsConnected() {
        var genericAudio = device
        genericAudio.vendorID = 0x0BDA
        genericAudio.productID = 0x482A
        genericAudio.manufacturer = "Generic"
        genericAudio.product = "USB Audio"
        genericAudio.locationID = 0x113000

        XCTAssertEqual(USBConnectionResolver.connectedDeviceCount([genericAudio]), 1)
        XCTAssertEqual(USBConnectionResolver.connectedDeviceCount([]), 0)
    }

    func testUSBRemovalDropsOnlyInterfacesAtRemovedLocation() {
        var firstInterface = device
        firstInterface.locationID = 0x1100000
        var secondInterface = firstInterface
        secondInterface.registryID = 999
        var otherDevice = device
        otherDevice.locationID = 0x1200000
        otherDevice.registryID = 1_000

        XCTAssertEqual(
            USBConnectionResolver.removingDevice(
                at: 0x1100000,
                from: [firstInterface, secondInterface, otherDevice]
            ),
            [otherDevice]
        )
    }

    func testModifierOnlyShortcutDisplay() {
        XCTAssertEqual(shortcut.displayName, "fn")
        XCTAssertFalse(shortcut.isEmpty)
    }

    func testVolumeControlsUseStandardConsumerUsages() {
        XCTAssertEqual(HIDControl.volumeUp.usage, 0xE9)
        XCTAssertEqual(HIDControl.volumeUp.displayName, "Volume Up")
        XCTAssertEqual(HIDControl.volumeDown.usage, 0xEA)
        XCTAssertEqual(HIDControl.volumeDown.displayName, "Volume Down")
    }

    func testMappingRoundTrip() throws {
        let original = MappingRule(
            control: control,
            shortcut: shortcut,
            mode: .holdThrough
        )
        let data = try JSONEncoder().encode([original])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"device\""))
        let decoded = try JSONDecoder().decode([MappingRule].self, from: data)
        XCTAssertEqual(decoded, [original])
    }

    func testApplicationProfileRoundTrip() throws {
        let profile = ApplicationMappingProfile(
            bundleIdentifier: "com.google.Chrome",
            applicationName: "Google Chrome",
            mappings: [rule(mode: .oneShot)]
        )

        let data = try JSONEncoder().encode([profile])
        let decoded = try JSONDecoder().decode([ApplicationMappingProfile].self, from: data)

        XCTAssertEqual(decoded, [profile])
    }

    func testApplicationMappingsOverrideOnlyConfiguredControls() {
        let volumeUp = HIDControl.volumeUp
        let defaultCenter = rule(mode: .holdThrough)
        let defaultVolume = MappingRule(
            control: volumeUp,
            shortcut: StarterMapping.appleDictation.shortcut,
            mode: .oneShot
        )
        let chromeCenter = MappingRule(
            control: control,
            shortcut: StarterMapping.googleMeetMute.shortcut,
            mode: .oneShot
        )
        let profile = ApplicationMappingProfile(
            bundleIdentifier: "com.google.Chrome",
            applicationName: "Google Chrome",
            mappings: [chromeCenter]
        )

        let resolved = ApplicationMappingResolver.effectiveMappings(
            defaults: [defaultCenter, defaultVolume],
            profiles: [profile],
            frontmostBundleIdentifier: "com.google.Chrome",
            isEnabled: true
        )

        XCTAssertEqual(resolved.first(where: { $0.control == control }), chromeCenter)
        XCTAssertEqual(resolved.first(where: { $0.control == volumeUp }), defaultVolume)
        XCTAssertFalse(resolved.contains(defaultCenter))
    }

    func testApplicationMappingsUseDefaultsWhenDisabledOrAppDoesNotMatch() {
        let defaultRule = rule(mode: .holdThrough)
        let teamsRule = MappingRule(
            control: control,
            shortcut: StarterMapping.teamsMute.shortcut,
            mode: .oneShot
        )
        let profile = ApplicationMappingProfile(
            bundleIdentifier: "com.microsoft.teams2",
            applicationName: "Microsoft Teams",
            mappings: [teamsRule]
        )

        XCTAssertEqual(
            ApplicationMappingResolver.effectiveMappings(
                defaults: [defaultRule],
                profiles: [profile],
                frontmostBundleIdentifier: "com.google.Chrome",
                isEnabled: true
            ),
            [defaultRule]
        )
        XCTAssertEqual(
            ApplicationMappingResolver.effectiveMappings(
                defaults: [defaultRule],
                profiles: [profile],
                frontmostBundleIdentifier: "com.microsoft.teams2",
                isEnabled: false
            ),
            [defaultRule]
        )
    }

    func testDisabledApplicationRuleDoesNotReplaceDefault() {
        let defaultRule = rule(mode: .holdThrough)
        var disabledRule = MappingRule(
            control: control,
            shortcut: StarterMapping.googleMeetMute.shortcut,
            mode: .oneShot
        )
        disabledRule.isEnabled = false
        let profile = ApplicationMappingProfile(
            bundleIdentifier: "com.google.Chrome",
            applicationName: "Google Chrome",
            mappings: [disabledRule]
        )

        XCTAssertEqual(
            ApplicationMappingResolver.effectiveMappings(
                defaults: [defaultRule],
                profiles: [profile],
                frontmostBundleIdentifier: "com.google.Chrome",
                isEnabled: true
            ),
            [defaultRule]
        )
    }

    func testSupportedHeadsetClassificationAcceptsGenericUSBConsumerControls() {
        XCTAssertEqual(HeadsetKind.classify(device), .usbEarPods)
        XCTAssertEqual(HeadsetKind.classify(analogDevice), .analogJack)

        var keyboard = device
        keyboard.product = "Internal Keyboard / Trackpad"
        XCTAssertNil(HeadsetKind.classify(keyboard))

        var bluetooth = device
        bluetooth.transport = "Bluetooth"
        XCTAssertNil(HeadsetKind.classify(bluetooth))

        var thirdPartyConsumerControl = device
        thirdPartyConsumerControl.vendorID = 1234
        XCTAssertEqual(HeadsetKind.classify(thirdPartyConsumerControl), .usbHeadset)

        var thirdPartyAudioRemote = analogDevice
        thirdPartyAudioRemote.manufacturer = "Generic"
        thirdPartyAudioRemote.product = "Inline Remote"
        XCTAssertEqual(HeadsetKind.classify(thirdPartyAudioRemote), .analogJack)
    }

    func testOneMappingRoutesBothSupportedTransports() {
        let mapping = rule(mode: .oneShot)
        for source in [device, analogDevice] {
            let input = LearnedInput(device: source, control: control, isPressed: true)
            XCTAssertEqual(
                MappingRouter.action(for: input, isRepeat: false, mappings: [mapping]),
                .oneShot(shortcut)
            )
        }
    }

    func testUnsupportedDeviceIsNeverRoutedOrPassedThrough() {
        var keyboard = device
        keyboard.product = "Internal Keyboard / Trackpad"
        let input = LearnedInput(device: keyboard, control: control, isPressed: true)
        XCTAssertNil(MappingRouter.action(for: input, isRepeat: false, mappings: [rule(mode: .oneShot)]))
    }

    func testLegacyMappingDecodesWithoutDeviceFieldInNewModel() throws {
        struct LegacyMapping: Encodable {
            var id: UUID
            var device: HIDDeviceDescriptor
            var control: HIDControl
            var shortcut: KeyboardShortcut
            var mode: MappingMode
            var isEnabled: Bool
        }

        let id = UUID()
        let legacy = LegacyMapping(
            id: id,
            device: device,
            control: control,
            shortcut: shortcut,
            mode: .holdThrough,
            isEnabled: false
        )
        let decoded = try JSONDecoder().decode(
            [MappingRule].self,
            from: JSONEncoder().encode([legacy])
        )
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].id, id)
        XCTAssertEqual(decoded[0].control, control)
        XCTAssertEqual(decoded[0].shortcut, shortcut)
        XCTAssertEqual(decoded[0].mode, .holdThrough)
        XCTAssertFalse(decoded[0].isEnabled)
    }

    func testAnalogJackStatePrefersDirectDetection() {
        XCTAssertEqual(
            AnalogJackStateResolver.resolve(jackIsConnected: true, activeOutputName: "Internal Speakers"),
            .connected
        )
        XCTAssertEqual(
            AnalogJackStateResolver.resolve(jackIsConnected: false, activeOutputName: "Headphones"),
            .disconnected
        )
    }

    func testAnalogJackStateFallsBackToOutputName() {
        XCTAssertEqual(
            AnalogJackStateResolver.resolve(jackIsConnected: nil, activeOutputName: "External Headphones"),
            .connected
        )
        XCTAssertEqual(
            AnalogJackStateResolver.resolve(jackIsConnected: nil, activeOutputName: "MacBook Pro Speakers"),
            .disconnected
        )
    }

    func testAnalogJackStateIsReadyWhenDetectionIsUnavailable() {
        XCTAssertEqual(
            AnalogJackStateResolver.resolve(jackIsConnected: nil, activeOutputName: nil),
            .readyUnknown
        )
        XCTAssertEqual(
            AnalogJackStateResolver.resolve(jackIsConnected: nil, activeOutputName: "Unknown Output"),
            .readyUnknown
        )
    }

    func testVariableHIDValueProducesBalancedTransitionsAndRepeat() throws {
        var interpreter = HIDValueInterpreter()
        let descriptor = hidDescriptor(usage: 0xCD, isArray: false)

        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 1), [
            HIDDecodedTransition(control: control, isPressed: true, isRepeat: false),
        ])
        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 1), [
            HIDDecodedTransition(control: control, isPressed: true, isRepeat: true),
        ])
        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 0), [
            HIDDecodedTransition(control: control, isPressed: false, isRepeat: false),
        ])
    }

    func testSelectorArrayUsesRawValueAsConsumerUsage() throws {
        var interpreter = HIDValueInterpreter()
        let descriptor = hidDescriptor(usage: UInt32.max, isArray: true)

        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 0xCD), [
            HIDDecodedTransition(control: control, isPressed: true, isRepeat: false),
        ])
        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 0xCD), [
            HIDDecodedTransition(control: control, isPressed: true, isRepeat: true),
        ])
        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 0), [
            HIDDecodedTransition(control: control, isPressed: false, isRepeat: false),
        ])
    }

    func testSelectorArrayReleasesOldUsageBeforeSelectingNewUsage() throws {
        var interpreter = HIDValueInterpreter()
        let descriptor = hidDescriptor(usage: UInt32.max, isArray: true)
        let volumeUp = HIDControl.volumeUp
        _ = try interpreter.interpret(descriptor: descriptor, rawValue: 0xCD)

        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 0xE9), [
            HIDDecodedTransition(control: control, isPressed: false, isRepeat: false),
            HIDDecodedTransition(control: volumeUp, isPressed: true, isRepeat: false),
        ])
    }

    func testSelectorArrayTracksSlotsIndependently() throws {
        var interpreter = HIDValueInterpreter()
        let first = hidDescriptor(cookie: 9, usage: UInt32.max, isArray: true)
        let second = hidDescriptor(cookie: 10, usage: UInt32.max, isArray: true)
        let volumeDown = HIDControl.volumeDown

        _ = try interpreter.interpret(descriptor: first, rawValue: 0xCD)
        XCTAssertEqual(try interpreter.interpret(descriptor: second, rawValue: 0xEA), [
            HIDDecodedTransition(control: volumeDown, isPressed: true, isRepeat: false),
        ])
        XCTAssertEqual(try interpreter.interpret(descriptor: first, rawValue: 0), [
            HIDDecodedTransition(control: control, isPressed: false, isRepeat: false),
        ])
    }

    func testHIDInterpreterRejectsUnknownConsumerUsage() {
        var interpreter = HIDValueInterpreter()
        let descriptor = hidDescriptor(usage: UInt32.max, isArray: true)

        XCTAssertThrowsError(try interpreter.interpret(descriptor: descriptor, rawValue: 0x123)) {
            XCTAssertEqual($0 as? HIDValueInterpretationError, .unsupportedUsage(0x123))
        }
    }

    func testHIDInterpreterIgnoresOtherUsagePages() throws {
        var interpreter = HIDValueInterpreter()
        var descriptor = hidDescriptor(usage: 0xCD, isArray: false)
        descriptor.usagePage = 0x0B

        XCTAssertEqual(try interpreter.interpret(descriptor: descriptor, rawValue: 1), [])
    }

    func testSystemMediaKeyTrackerRequiresPairedDownBeforeUp() {
        var tracker = MediaKeyPressTracker()

        XCTAssertFalse(tracker.keyUp(control))
        tracker.keyDown(control)
        XCTAssertTrue(tracker.keyUp(control))
        XCTAssertFalse(tracker.keyUp(control))
    }

    func testSystemMediaKeyTrackerClearsStateOnStop() {
        var tracker = MediaKeyPressTracker()
        tracker.keyDown(control)
        tracker.clear()

        XCTAssertFalse(tracker.keyUp(control))
    }

    func testHoldThroughRoutesDownAndUpButIgnoresRepeat() {
        let rule = rule(mode: .holdThrough)
        let down = LearnedInput(device: device, control: control, isPressed: true)
        let up = LearnedInput(device: device, control: control, isPressed: false)

        XCTAssertEqual(
            MappingRouter.action(for: down, isRepeat: false, mappings: [rule]),
            .press(rule.id, shortcut)
        )
        XCTAssertNil(MappingRouter.action(for: down, isRepeat: true, mappings: [rule]))
        XCTAssertEqual(
            MappingRouter.action(for: up, isRepeat: false, mappings: [rule]),
            .release(rule.id)
        )
    }

    func testOneShotRoutesOnlyInitialDown() {
        let rule = rule(mode: .oneShot)
        let down = LearnedInput(device: device, control: control, isPressed: true)
        let up = LearnedInput(device: device, control: control, isPressed: false)

        XCTAssertEqual(
            MappingRouter.action(for: down, isRepeat: false, mappings: [rule]),
            .oneShot(shortcut)
        )
        XCTAssertNil(MappingRouter.action(for: down, isRepeat: true, mappings: [rule]))
        XCTAssertNil(MappingRouter.action(for: up, isRepeat: false, mappings: [rule]))
    }

    func testUnmappedAndDisabledControlsPassThrough() {
        let input = LearnedInput(device: device, control: control, isPressed: true)
        var disabled = rule(mode: .holdThrough)
        disabled.isEnabled = false

        XCTAssertEqual(
            MappingRouter.action(for: input, isRepeat: false, mappings: []),
            .passThrough(control, isPressed: true, isRepeat: false)
        )
        XCTAssertEqual(
            MappingRouter.action(for: input, isRepeat: false, mappings: [disabled]),
            .passThrough(control, isPressed: true, isRepeat: false)
        )
    }

    func testShortcutEventOrderingAndFlags() {
        let chord = KeyboardShortcut(
            keyCode: 49,
            modifiers: [.control, .option],
            keyName: "Space"
        )
        XCTAssertEqual(ShortcutSequence.keyDownEvents(for: chord), [
            SynthesizedKeyEvent(keyCode: 59, isDown: true, activeModifiers: [.control]),
            SynthesizedKeyEvent(keyCode: 58, isDown: true, activeModifiers: [.control, .option]),
            SynthesizedKeyEvent(keyCode: 49, isDown: true, activeModifiers: [.control, .option]),
        ])
        XCTAssertEqual(ShortcutSequence.keyUpEvents(for: chord), [
            SynthesizedKeyEvent(keyCode: 49, isDown: false, activeModifiers: [.control, .option]),
            SynthesizedKeyEvent(keyCode: 58, isDown: false, activeModifiers: [.control]),
            SynthesizedKeyEvent(keyCode: 59, isDown: false, activeModifiers: []),
        ])
    }

    func testModifierOnlySequenceHasBalancedEvents() {
        XCTAssertEqual(ShortcutSequence.keyDownEvents(for: shortcut), [
            SynthesizedKeyEvent(keyCode: 63, isDown: true, activeModifiers: [.function]),
        ])
        XCTAssertEqual(ShortcutSequence.keyUpEvents(for: shortcut), [
            SynthesizedKeyEvent(keyCode: 63, isDown: false, activeModifiers: []),
        ])
    }

    func testStarterMappingsUseExpectedCenterButtonShortcuts() {
        XCTAssertEqual(StarterMapping.wisprFlow.shortcut, shortcut)
        XCTAssertEqual(StarterMapping.wisprFlow.mode, .holdThrough)
        XCTAssertEqual(StarterMapping.teamsMute.shortcut.displayName, "⌘⇧M")
        XCTAssertEqual(StarterMapping.teamsMute.mode, .oneShot)
        XCTAssertEqual(StarterMapping.googleMeetMute.shortcut.displayName, "⌘D")
        XCTAssertEqual(StarterMapping.googleMeetMute.mode, .oneShot)
        XCTAssertEqual(StarterMapping.appleDictation.shortcut.displayName, "fnD")
        XCTAssertEqual(StarterMapping.appleDictation.mode, .oneShot)
        XCTAssertEqual(StarterMapping.cursorVoicePrompt.shortcut.displayName, "⌃⌥V")
        XCTAssertEqual(StarterMapping.cursorVoicePrompt.mode, .holdThrough)
        XCTAssertEqual(StarterMapping.keynoteClicker.shortcut.displayName, "→")
    }

    private func rule(mode: MappingMode) -> MappingRule {
        MappingRule(
            control: control,
            shortcut: shortcut,
            mode: mode
        )
    }

    private func hidDescriptor(
        cookie: UInt32 = 9,
        usage: UInt32,
        isArray: Bool
    ) -> HIDElementValueDescriptor {
        HIDElementValueDescriptor(
            identity: HIDElementIdentity(registryID: device.registryID, cookie: cookie),
            usagePage: 0x0C,
            usage: usage,
            isArray: isArray
        )
    }
}
