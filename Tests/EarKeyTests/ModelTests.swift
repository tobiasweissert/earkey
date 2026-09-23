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

    func testModifierOnlyShortcutDisplay() {
        XCTAssertEqual(shortcut.displayName, "fn")
        XCTAssertFalse(shortcut.isEmpty)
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
        let volumeUp = HIDControl(usagePage: 0x0C, usage: 0xEA)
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
}
