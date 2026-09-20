import AppKit
import CoreGraphics
import Foundation
import os

@MainActor
final class AppController: ObservableObject {
    @Published var mappings: [MappingRule] = []
    @Published var connectedDevices: [HIDDeviceDescriptor] = []
    @Published var recentEvents: [String] = []
    @Published var canPost = false
    @Published var status: CaptureStatus = .disabled
    @Published var analogConnectionState: AnalogConnectionState = .readyUnknown

    private let hid = HIDService()
    private let analogMonitor = AnalogJackMonitor()
    private let poster = ShortcutPoster()
    private let defaults = UserDefaults.standard
    private var terminationObserver: NSObjectProtocol?
    private static let logger = Logger(subsystem: "ch.tobiasweissert.earkey", category: "app")
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private enum Keys {
        static let mappings = "EarKey.mappings"
    }

    init() {
        loadMappings()
        refreshPermissions()
        wireHID()
        analogMonitor.onStateChange = { [weak self] state in
            self?.analogConnectionChanged(state)
        }
        analogMonitor.start()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
        refreshCapture()
    }

    deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    // Headset-class HID devices are not protected keyboard devices, so reading
    // them does not require Input Monitoring. Posting the replacement shortcut
    // still requires Accessibility/event-posting permission.
    var permissionReady: Bool { canPost }

    var enabledMappings: [MappingRule] { mappings.filter(\.isEnabled) }

    static let remoteControls = [
        HIDControl(usagePage: 0x0C, usage: 0xEA),
        HIDControl(usagePage: 0x0C, usage: 0xCD),
        HIDControl(usagePage: 0x0C, usage: 0xE9),
    ]

    var isUSBEarPodsConnected: Bool {
        connectedDevices.contains { HeadsetKind.classify($0) == .usbEarPods }
    }

    var isAnalogHeadsetConnected: Bool {
        analogConnectionState == .connected
    }

    var isAnyRemoteConnected: Bool {
        isUSBEarPodsConnected || isAnalogHeadsetConnected
    }

    var connectionSummary: String {
        switch (isUSBEarPodsConnected, analogConnectionState) {
        case (true, .connected): return "USB-C EarPods and 3.5 mm headset connected"
        case (true, .readyUnknown): return "USB-C EarPods connected • 3.5 mm remote ready"
        case (true, .disconnected): return "USB-C EarPods connected"
        case (false, .connected): return "3.5 mm headset connected"
        case (false, .readyUnknown): return "3.5 mm remote ready"
        case (false, .disconnected): return "Wired remote not connected"
        }
    }

    var statusTitle: String {
        switch status {
        case .disabled: return "Paused"
        case .needsPermission: return "Permissions needed"
        case .discovering: return "Waiting for setup"
        case .active(let count): return count == 0 ? "Waiting for headset" : "Active"
        case .error: return "Needs attention"
        }
    }

    var statusDetail: String? {
        switch status {
        case .active(let count):
            return count == 0 ? connectionSummary : "\(count) wired remote\(count == 1 ? "" : "s") connected"
        case .error(let message): return message
        default: return nil
        }
    }

    func refreshPermissions() {
        canPost = CGPreflightPostEventAccess()
    }

    func requestPermissions() {
        _ = CGRequestPostEventAccess()
        openPrivacySettings(inputMonitoring: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.refreshPermissions()
            self?.refreshCapture()
        }
    }

    func openPrivacySettings(inputMonitoring: Bool) {
        let pane = inputMonitoring ? "Privacy_ListenEvent" : "Privacy_Accessibility"
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func updateMapping(_ rule: MappingRule) {
        guard let index = mappings.firstIndex(where: { $0.id == rule.id }) else { return }
        poster.release(mappingID: rule.id)
        mappings[index] = rule
        saveMappings()
        refreshCapture()
    }

    func mapping(for control: HIDControl) -> MappingRule? {
        mappings.first { $0.control == control }
    }

    func setRemoteMapping(
        control: HIDControl,
        shortcut: KeyboardShortcut,
        mode: MappingMode
    ) {
        if shortcut.isEmpty {
            if let existing = mapping(for: control) { removeMapping(existing.id) }
            return
        }

        if var existing = mapping(for: control) {
            existing.shortcut = shortcut
            existing.mode = mode
            existing.isEnabled = true
            updateMapping(existing)
        } else {
            mappings.append(MappingRule(
                control: control,
                shortcut: shortcut,
                mode: mode
            ))
            saveMappings()
            refreshCapture()
        }
    }

    func applyStarterMapping(_ starter: StarterMapping, to control: HIDControl) {
        if starter == .keynoteClicker {
            setRemoteMapping(
                control: HIDControl(usagePage: 0x0C, usage: 0xEA),
                shortcut: KeyboardShortcut(keyCode: 35, modifiers: [.option, .command], keyName: "P"),
                mode: .oneShot
            )
            setRemoteMapping(
                control: HIDControl(usagePage: 0x0C, usage: 0xCD),
                shortcut: starter.shortcut,
                mode: starter.mode
            )
            setRemoteMapping(
                control: HIDControl(usagePage: 0x0C, usage: 0xE9),
                shortcut: KeyboardShortcut(keyCode: 123, modifiers: [], keyName: "←"),
                mode: .oneShot
            )
            return
        }

        setRemoteMapping(
            control: control,
            shortcut: starter.shortcut,
            mode: starter.mode
        )
    }

    func starterMapping(for control: HIDControl) -> StarterMapping? {
        guard let rule = mapping(for: control) else { return nil }

        if isKeynoteClickerConfigured() {
            return .keynoteClicker
        }

        return StarterMapping.allCases.first { starter in
            starter != .keynoteClicker
                && starter.shortcut == rule.shortcut
                && starter.mode == rule.mode
        }
    }

    func removeMapping(_ id: UUID) {
        poster.release(mappingID: id)
        mappings.removeAll { $0.id == id }
        saveMappings()
        refreshCapture()
    }

    private func isKeynoteClickerConfigured() -> Bool {
        let expected: [(HIDControl, KeyboardShortcut)] = [
            (
                HIDControl(usagePage: 0x0C, usage: 0xEA),
                KeyboardShortcut(keyCode: 35, modifiers: [.option, .command], keyName: "P")
            ),
            (
                HIDControl(usagePage: 0x0C, usage: 0xCD),
                KeyboardShortcut(keyCode: 124, modifiers: [], keyName: "→")
            ),
            (
                HIDControl(usagePage: 0x0C, usage: 0xE9),
                KeyboardShortcut(keyCode: 123, modifiers: [], keyName: "←")
            ),
        ]

        return expected.allSatisfy { control, shortcut in
            mapping(for: control)?.shortcut == shortcut
                && mapping(for: control)?.mode == .oneShot
        }
    }

    func restartCapture() {
        refreshPermissions()
        refreshCapture()
    }

    func pollPermissions() {
        let wasAllowed = canPost
        refreshPermissions()
        if canPost && !wasAllowed { refreshCapture() }
    }

    func shutdown() {
        poster.releaseAll()
        hid.stop()
        analogMonitor.stop()
    }

    private func wireHID() {
        hid.onDeviceAdded = { [weak self] device in
            Task { @MainActor in self?.deviceAdded(device) }
        }
        hid.onDeviceRemoved = { [weak self] device in
            Task { @MainActor in self?.deviceRemoved(device) }
        }
        hid.onInput = { [weak self] input, repeatEvent in
            Task { @MainActor in self?.received(input, isRepeat: repeatEvent) }
        }
        hid.onError = { [weak self] message in
            Task { @MainActor in self?.failCapture(message) }
        }
    }

    private func refreshCapture() {
        poster.releaseAll()
        connectedDevices.removeAll()

        guard permissionReady else {
            status = .needsPermission
            hid.startDiscovery()
            return
        }
        guard !enabledMappings.isEmpty else {
            status = .discovering
            hid.startDiscovery()
            return
        }

        status = .active(0)
        hid.startCapture()
        updateActiveStatus()
    }

    private func deviceAdded(_ device: HIDDeviceDescriptor) {
        if !connectedDevices.contains(where: { $0.registryID == device.registryID }) {
            connectedDevices.append(device)
        }

        let sameFingerprint = connectedDevices.filter { $0.id == device.id }
        if sameFingerprint.count > 1 {
            failCapture("Multiple identical \(device.displayName) devices are connected. Disconnect one device.")
            return
        }
        updateActiveStatus()
    }

    private func deviceRemoved(_ device: HIDDeviceDescriptor) {
        poster.releaseAll()
        connectedDevices.removeAll { $0.registryID == device.registryID }
        updateActiveStatus()
    }

    private func received(_ input: LearnedInput, isRepeat: Bool) {
        let source = HeadsetKind.classify(input.device)?.diagnosticLabel ?? input.device.transport
        log("[\(source)] \(input.control.displayName) \(input.isPressed ? "down" : "up")\(isRepeat ? " (repeat)" : "")")

        guard permissionReady else { return }
        guard let action = MappingRouter.action(
            for: input,
            isRepeat: isRepeat,
            mappings: enabledMappings
        ) else { return }

        switch action {
        case .press(let id, let shortcut):
            log("Output: \(shortcut.displayName) down")
            poster.press(shortcut, for: id)
        case .release(let id):
            if let shortcut = mappings.first(where: { $0.id == id })?.shortcut {
                log("Output: \(shortcut.displayName) up")
            }
            poster.release(mappingID: id)
        case .oneShot(let shortcut):
            log("Output: \(shortcut.displayName) tap")
            poster.oneShot(shortcut)
        case .passThrough(let control, let pressed, let repeatEvent):
            log("Pass through: \(control.displayName) \(pressed ? "down" : "up")")
            poster.passThrough(control, isPressed: pressed, isRepeat: repeatEvent)
        }
    }

    private func failCapture(_ message: String) {
        poster.releaseAll()
        status = .error(message)
        DispatchQueue.main.async { [weak self] in self?.hid.stop() }
    }

    private func analogConnectionChanged(_ state: AnalogConnectionState) {
        analogConnectionState = state
        updateActiveStatus()
    }

    private func updateActiveStatus() {
        guard case .active = status else { return }
        let usbCount = connectedDevices.filter {
            HeadsetKind.classify($0) == .usbEarPods
        }.count
        let analogCount = analogConnectionState == .connected ? 1 : 0
        status = .active(usbCount + analogCount)
    }

    private func log(_ message: String) {
        Self.logger.debug("\(message, privacy: .public)")
        recentEvents.insert("\(Self.timestampFormatter.string(from: Date()))  \(message)", at: 0)
        if recentEvents.count > 30 { recentEvents.removeLast(recentEvents.count - 30) }
    }

    private func loadMappings() {
        guard let data = defaults.data(forKey: Keys.mappings) else { return }
        do {
            mappings = try JSONDecoder().decode([MappingRule].self, from: data)
        } catch {
            Self.logger.error("Could not decode saved mappings: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func saveMappings() {
        do {
            let data = try JSONEncoder().encode(mappings)
            defaults.set(data, forKey: Keys.mappings)
        } catch {
            Self.logger.error("Could not encode mappings: \(error.localizedDescription, privacy: .public)")
        }
    }

}
