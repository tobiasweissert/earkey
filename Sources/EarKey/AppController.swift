import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

@MainActor
final class AppController: ObservableObject {
    @Published var mappings: [MappingRule] = []
    @Published var applicationMappingsEnabled = false
    @Published var applicationProfiles: [ApplicationMappingProfile] = []
    @Published var connectedDevices: [HIDDeviceDescriptor] = []
    @Published var recentEvents: [String] = []
    @Published var canPost = false
    @Published var canListenForMediaKeys = false
    @Published var status: CaptureStatus = .disabled
    @Published var analogConnectionState: AnalogConnectionState = .readyUnknown

    private let hid = HIDService()
    private let usbDevices = USBDeviceMonitor()
    private let mediaKeys = MediaKeyMonitor()
    private let analogMonitor = AnalogJackMonitor()
    private let poster = ShortcutPoster()
    private let defaults = UserDefaults.standard
    private var terminationObserver: NSObjectProtocol?
    private var activeHolds: [ActiveControl: ActiveHold] = [:]
    private var lastSystemPress: [HIDControl: Date] = [:]
    private var lastRoutedPress: [HIDControl: (date: Date, registryID: UInt64)] = [:]
    private var suppressedInputs = Set<ActiveControl>()
    private static let logger = Logger(subsystem: "ch.tobiasweissert.earkey", category: "app")
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private enum Keys {
        static let mappings = "EarKey.mappings"
        static let applicationMappingsEnabled = "EarKey.applicationMappingsEnabled"
        static let applicationProfiles = "EarKey.applicationProfiles"
    }

    private struct ActiveControl: Hashable {
        var registryID: UInt64
        var control: HIDControl
    }

    private struct ActiveHold {
        var mappingID: UUID
        var shortcut: KeyboardShortcut
    }

    init() {
        loadMappings()
        loadApplicationMappings()
        refreshPermissions()
        wireHID()
        wireMediaKeys()
        usbDevices.onDeviceRemoved = { [weak self] device in
            Task { @MainActor in self?.usbDeviceRemoved(device) }
        }
        usbDevices.start()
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

    // Posting shortcuts requires Accessibility; intercepting system-routed media
    // keys requires Input Monitoring. Both are needed for consistent third-party
    // USB headset support.
    var permissionReady: Bool { canPost && canListenForMediaKeys }

    var enabledMappings: [MappingRule] { mappings.filter(\.isEnabled) }

    static let remoteControls = [
        HIDControl.volumeUp,
        HIDControl(usagePage: 0x0C, usage: 0xCD),
        HIDControl.volumeDown,
    ]

    var isUSBHeadsetConnected: Bool {
        USBConnectionResolver.connectedDeviceCount(connectedDevices) > 0
    }

    var isAnalogHeadsetConnected: Bool {
        analogConnectionState == .connected
    }

    var isAnyRemoteConnected: Bool {
        isUSBHeadsetConnected || isAnalogHeadsetConnected
    }

    var connectionSummary: String {
        switch (isUSBHeadsetConnected, analogConnectionState) {
        case (true, .connected): return "USB headset and 3.5 mm headset connected"
        case (true, .readyUnknown): return "USB headset connected • 3.5 mm remote ready"
        case (true, .disconnected): return "USB headset connected"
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
        case .unsupported: return "Unsupported remote"
        case .error: return "Needs attention"
        }
    }

    var statusDetail: String? {
        switch status {
        case .active(let count):
            return count == 0 ? connectionSummary : "\(count) wired remote\(count == 1 ? "" : "s") connected"
        case .unsupported(let message): return message
        case .error(let message): return message
        default: return nil
        }
    }

    var captureIssue: String? {
        switch status {
        case .unsupported(let message), .error(let message): return message
        default: return nil
        }
    }

    func refreshPermissions() {
        canPost = AXIsProcessTrusted() || CGPreflightPostEventAccess()
        canListenForMediaKeys = CGPreflightListenEventAccess()
    }

    func requestAccessibilityPermission() {
        _ = CGRequestPostEventAccess()
        openPrivacySettings(pane: "Privacy_Accessibility")
        refreshPermissionsAfterPrompt()
    }

    func requestInputMonitoringPermission() {
        _ = CGRequestListenEventAccess()
        openPrivacySettings(pane: "Privacy_ListenEvent")
        refreshPermissionsAfterPrompt()
    }

    private func refreshPermissionsAfterPrompt() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.refreshPermissions()
            self?.refreshCapture()
        }
    }

    func openInputMonitoringSettings() {
        openPrivacySettings(pane: "Privacy_ListenEvent")
    }

    private func openPrivacySettings(pane: String) {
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
                control: .volumeUp,
                shortcut: KeyboardShortcut(keyCode: 35, modifiers: [.option, .command], keyName: "P"),
                mode: .oneShot
            )
            setRemoteMapping(
                control: HIDControl(usagePage: 0x0C, usage: 0xCD),
                shortcut: starter.shortcut,
                mode: starter.mode
            )
            setRemoteMapping(
                control: .volumeDown,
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

    func setApplicationMappingsEnabled(_ isEnabled: Bool) {
        applicationMappingsEnabled = isEnabled
        defaults.set(isEnabled, forKey: Keys.applicationMappingsEnabled)
        refreshCapture()
    }

    @discardableResult
    func addApplicationProfile(for applicationURL: URL) -> UUID? {
        guard let bundle = Bundle(url: applicationURL),
              let bundleIdentifier = bundle.bundleIdentifier
        else { return nil }

        if let existing = applicationProfiles.first(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        }) {
            return existing.id
        }

        let applicationName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? applicationURL.deletingPathExtension().lastPathComponent
        let profile = ApplicationMappingProfile(
            bundleIdentifier: bundleIdentifier,
            applicationName: applicationName
        )
        applicationProfiles.append(profile)
        saveApplicationProfiles()
        return profile.id
    }

    func removeApplicationProfile(_ id: UUID) {
        guard let profile = applicationProfiles.first(where: { $0.id == id }) else { return }
        profile.mappings.forEach { poster.release(mappingID: $0.id) }
        applicationProfiles.removeAll { $0.id == id }
        saveApplicationProfiles()
        refreshCapture()
    }

    func applicationProfile(id: UUID) -> ApplicationMappingProfile? {
        applicationProfiles.first { $0.id == id }
    }

    func applicationMapping(profileID: UUID, control: HIDControl) -> MappingRule? {
        applicationProfile(id: profileID)?.mappings.first { $0.control == control }
    }

    func setApplicationMapping(
        profileID: UUID,
        control: HIDControl,
        shortcut: KeyboardShortcut,
        mode: MappingMode
    ) {
        guard let profileIndex = applicationProfiles.firstIndex(where: { $0.id == profileID }) else {
            return
        }

        if shortcut.isEmpty {
            if let rule = applicationMapping(profileID: profileID, control: control) {
                poster.release(mappingID: rule.id)
            }
            applicationProfiles[profileIndex].mappings.removeAll { $0.control == control }
        } else if let mappingIndex = applicationProfiles[profileIndex].mappings.firstIndex(where: {
            $0.control == control
        }) {
            let mappingID = applicationProfiles[profileIndex].mappings[mappingIndex].id
            poster.release(mappingID: mappingID)
            applicationProfiles[profileIndex].mappings[mappingIndex].shortcut = shortcut
            applicationProfiles[profileIndex].mappings[mappingIndex].mode = mode
            applicationProfiles[profileIndex].mappings[mappingIndex].isEnabled = true
        } else {
            applicationProfiles[profileIndex].mappings.append(MappingRule(
                control: control,
                shortcut: shortcut,
                mode: mode
            ))
        }

        saveApplicationProfiles()
        refreshCapture()
    }

    func applyStarterMapping(
        _ starter: StarterMapping,
        to control: HIDControl,
        profileID: UUID
    ) {
        if starter == .keynoteClicker {
            setApplicationMapping(
                profileID: profileID,
                control: .volumeUp,
                shortcut: KeyboardShortcut(keyCode: 35, modifiers: [.option, .command], keyName: "P"),
                mode: .oneShot
            )
            setApplicationMapping(
                profileID: profileID,
                control: HIDControl(usagePage: 0x0C, usage: 0xCD),
                shortcut: starter.shortcut,
                mode: starter.mode
            )
            setApplicationMapping(
                profileID: profileID,
                control: .volumeDown,
                shortcut: KeyboardShortcut(keyCode: 123, modifiers: [], keyName: "←"),
                mode: .oneShot
            )
            return
        }

        setApplicationMapping(
            profileID: profileID,
            control: control,
            shortcut: starter.shortcut,
            mode: starter.mode
        )
    }

    func starterMapping(profileID: UUID, control: HIDControl) -> StarterMapping? {
        guard let rule = applicationMapping(profileID: profileID, control: control) else { return nil }

        if isKeynoteClickerConfigured(profileID: profileID) {
            return .keynoteClicker
        }

        return StarterMapping.allCases.first { starter in
            starter != .keynoteClicker
                && starter.shortcut == rule.shortcut
                && starter.mode == rule.mode
        }
    }

    private func isKeynoteClickerConfigured() -> Bool {
        let expected: [(HIDControl, KeyboardShortcut)] = [
            (
                .volumeUp,
                KeyboardShortcut(keyCode: 35, modifiers: [.option, .command], keyName: "P")
            ),
            (
                HIDControl(usagePage: 0x0C, usage: 0xCD),
                KeyboardShortcut(keyCode: 124, modifiers: [], keyName: "→")
            ),
            (
                .volumeDown,
                KeyboardShortcut(keyCode: 123, modifiers: [], keyName: "←")
            ),
        ]

        return expected.allSatisfy { control, shortcut in
            mapping(for: control)?.shortcut == shortcut
                && mapping(for: control)?.mode == .oneShot
        }
    }

    private func isKeynoteClickerConfigured(profileID: UUID) -> Bool {
        let expected: [(HIDControl, KeyboardShortcut)] = [
            (
                .volumeUp,
                KeyboardShortcut(keyCode: 35, modifiers: [.option, .command], keyName: "P")
            ),
            (
                HIDControl(usagePage: 0x0C, usage: 0xCD),
                KeyboardShortcut(keyCode: 124, modifiers: [], keyName: "→")
            ),
            (
                .volumeDown,
                KeyboardShortcut(keyCode: 123, modifiers: [], keyName: "←")
            ),
        ]

        return expected.allSatisfy { control, shortcut in
            applicationMapping(profileID: profileID, control: control)?.shortcut == shortcut
                && applicationMapping(profileID: profileID, control: control)?.mode == .oneShot
        }
    }

    func restartCapture() {
        refreshPermissions()
        refreshCapture()
    }

    func pollPermissions() {
        let wasAllowed = permissionReady
        refreshPermissions()
        if permissionReady && !wasAllowed { refreshCapture() }
    }

    func shutdown() {
        poster.releaseAll()
        hid.stop()
        usbDevices.stop()
        mediaKeys.stop()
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
        hid.onCaptureUnavailable = { [weak self] device, message in
            Task { @MainActor in
                self?.unsupportedCapture("\(device.displayName): \(message)")
            }
        }
    }

    private func wireMediaKeys() {
        mediaKeys.shouldHandle = { [weak self] control in
            guard let self else { return false }
            let effectiveMappings = ApplicationMappingResolver.effectiveMappings(
                defaults: self.mappings,
                profiles: self.applicationProfiles,
                frontmostBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                isEnabled: self.applicationMappingsEnabled
            )
            return effectiveMappings.contains { $0.isEnabled && $0.control == control }
        }
        mediaKeys.onInput = { [weak self] control, isPressed, isRepeat in
            guard let self else { return }
            _ = self.receiveSystemMediaKey(control, isPressed: isPressed, isRepeat: isRepeat)
        }
        mediaKeys.onUnsupported = { [weak self] control in
            self?.unsupportedCapture(
                "macOS handled \(control.displayName) before EarKey could intercept it. This remote cannot be mapped reliably."
            )
        }
        mediaKeys.onError = { [weak self] message in
            Task { @MainActor in self?.failCapture(message) }
        }
    }

    @discardableResult
    private func receiveSystemMediaKey(
        _ control: HIDControl,
        isPressed: Bool,
        isRepeat: Bool
    ) -> Bool {
        if isPressed, !isRepeat {
            let now = Date()
            if let previous = lastSystemPress[control], now.timeIntervalSince(previous) < 0.75 {
                return false
            }
            lastSystemPress[control] = now
        }

        let device = HIDDeviceDescriptor(
            vendorID: 0,
            productID: 0,
            manufacturer: "System media key",
            product: "USB headset remote",
            transport: "USB",
            serialNumber: nil,
            registryID: 0
        )
        received(
            LearnedInput(device: device, control: control, isPressed: isPressed),
            isRepeat: isRepeat
        )
        return true
    }

    private func refreshCapture() {
        poster.releaseAll()
        activeHolds.removeAll()
        suppressedInputs.removeAll()
        lastRoutedPress.removeAll()
        lastSystemPress.removeAll()
        connectedDevices.removeAll()
        mediaKeys.stop()

        guard permissionReady else {
            status = .needsPermission
            hid.startDiscovery()
            return
        }
        let hasApplicationMappings = applicationMappingsEnabled
            && applicationProfiles.contains { $0.mappings.contains(where: \.isEnabled) }
        guard !enabledMappings.isEmpty || hasApplicationMappings else {
            status = .discovering
            hid.startDiscovery()
            return
        }

        status = .active(0)
        hid.startCapture()
        mediaKeys.start()
        updateActiveStatus()
    }

    private func deviceAdded(_ device: HIDDeviceDescriptor) {
        if case .capture = hid.mode {
            log("Exclusive capture active for \(device.displayName)")
        }
        if !connectedDevices.contains(where: { $0.registryID == device.registryID }) {
            connectedDevices.append(device)
            log("Device connected: \(device.displayName)")
        }
        updateActiveStatus()
    }

    private func deviceRemoved(_ device: HIDDeviceDescriptor) {
        poster.releaseAll()
        activeHolds.removeAll()
        let previousCount = connectedDevices.count
        connectedDevices.removeAll { $0.registryID == device.registryID }
        guard connectedDevices.count != previousCount else { return }
        log("Device disconnected: \(device.displayName)")
        updateActiveStatus()
    }

    private func usbDeviceRemoved(_ device: USBDeviceMonitor.Device) {
        let removed = connectedDevices.filter { $0.locationID == device.locationID }
        guard !removed.isEmpty else { return }

        poster.releaseAll()
        activeHolds.removeAll()
        suppressedInputs = suppressedInputs.filter { activeControl in
            !removed.contains { $0.registryID == activeControl.registryID }
        }
        connectedDevices = USBConnectionResolver.removingDevice(
            at: device.locationID,
            from: connectedDevices
        )
        log("USB removed: \(device.name)")
        updateActiveStatus()
    }

    private func received(_ input: LearnedInput, isRepeat: Bool) {
        let source = HeadsetKind.classify(input.device)?.diagnosticLabel ?? input.device.transport
        log("[\(source)] \(input.control.displayName) \(input.isPressed ? "down" : "up")\(isRepeat ? " (repeat)" : "")")

        guard permissionReady else { return }
        let activeControl = ActiveControl(registryID: input.device.registryID, control: input.control)

        // Some USB headsets produce both a device-level HID value and a system
        // media-key event for one physical press. Keep the first source and
        // suppress the complete down/up pair from the second source.
        if input.isPressed, !isRepeat {
            let now = Date()
            if let previous = lastRoutedPress[input.control],
               previous.registryID != input.device.registryID,
               now.timeIntervalSince(previous.date) < 0.75 {
                suppressedInputs.insert(activeControl)
                log("Deduplicated \(input.control.displayName) from \(source)")
                return
            }
            lastRoutedPress[input.control] = (now, input.device.registryID)
        } else if !input.isPressed, suppressedInputs.remove(activeControl) != nil {
            return
        }

        if !input.isPressed, let activeHold = activeHolds.removeValue(forKey: activeControl) {
            log("Output: \(activeHold.shortcut.displayName) up")
            poster.release(mappingID: activeHold.mappingID)
            return
        }

        let effectiveMappings = ApplicationMappingResolver.effectiveMappings(
            defaults: mappings,
            profiles: applicationProfiles,
            frontmostBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            isEnabled: applicationMappingsEnabled
        )
        guard let action = MappingRouter.action(
            for: input,
            isRepeat: isRepeat,
            mappings: effectiveMappings
        ) else { return }

        switch action {
        case .press(let id, let shortcut):
            log("Output: \(shortcut.displayName) down")
            poster.press(shortcut, for: id)
            activeHolds[activeControl] = ActiveHold(mappingID: id, shortcut: shortcut)
        case .release(let id):
            if let shortcut = effectiveMappings.first(where: { $0.id == id })?.shortcut {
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
        log("Capture error: \(message)")
        status = .error(message)
        DispatchQueue.main.async { [weak self] in
            self?.hid.stop()
            self?.mediaKeys.stop()
        }
    }

    private func unsupportedCapture(_ message: String) {
        poster.releaseAll()
        activeHolds.removeAll()
        log("Unsupported capture: \(message)")
        status = .unsupported(message)
        DispatchQueue.main.async { [weak self] in
            self?.hid.stop()
            self?.mediaKeys.stop()
        }
    }

    private func analogConnectionChanged(_ state: AnalogConnectionState) {
        analogConnectionState = state
        updateActiveStatus()
    }

    private func updateActiveStatus() {
        guard case .active = status else { return }
        let usbCount = USBConnectionResolver.connectedDeviceCount(connectedDevices)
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

    private func loadApplicationMappings() {
        applicationMappingsEnabled = defaults.bool(forKey: Keys.applicationMappingsEnabled)
        guard let data = defaults.data(forKey: Keys.applicationProfiles) else { return }
        do {
            applicationProfiles = try JSONDecoder().decode([ApplicationMappingProfile].self, from: data)
        } catch {
            Self.logger.error(
                "Could not decode saved application mappings: \(error.localizedDescription, privacy: .public)"
            )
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

    private func saveApplicationProfiles() {
        do {
            let data = try JSONEncoder().encode(applicationProfiles)
            defaults.set(data, forKey: Keys.applicationProfiles)
        } catch {
            Self.logger.error(
                "Could not encode application mappings: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

}
