import AppKit
import CoreGraphics
import SwiftUI

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: KeyboardShortcut

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        button.toolTip = "Record keyboard shortcut"
        button.onRecord = { [weak coordinator = context.coordinator] value in
            coordinator?.parent.shortcut = value
        }
        button.setShortcut(shortcut)
        return button
    }

    func updateNSView(_ button: RecorderButton, context: Context) {
        context.coordinator.parent = self
        button.setShortcut(shortcut)
    }

    final class Coordinator {
        var parent: ShortcutRecorder

        init(parent: ShortcutRecorder) {
            self.parent = parent
        }
    }
}

final class RecorderButton: NSButton {
    var onRecord: ((KeyboardShortcut) -> Void)?

    private var shortcut = KeyboardShortcut(keyCode: nil, modifiers: [], keyName: nil)
    private var isRecording = false
    private var accumulatedModifiers = Set<ShortcutModifier>()
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var eventTap: RecorderEventTap?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(toggleRecording)
        setButtonType(.momentaryPushIn)
        focusRingType = .default
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
    }

    override var acceptsFirstResponder: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 130, height: 28)
    }

    func setShortcut(_ value: KeyboardShortcut) {
        shortcut = value
        if !isRecording { title = value.displayName }
    }

    @objc private func toggleRecording() {
        if isRecording {
            cancelRecording()
        } else {
            accumulatedModifiers.removeAll()
            isRecording = true
            title = "Press shortcut…"
            toolTip = "Press a key combination; Escape cancels"
            window?.makeFirstResponder(self)
            installKeyMonitor()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Command-based shortcuts are normally routed to menu items before
        // keyDown reaches the first responder. Consume them here while active.
        guard isRecording, event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        handleKeyDown(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        handleKeyDown(event)
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecording else {
            super.flagsChanged(with: event)
            return
        }

        let modifiers = Self.modifiers(from: event.modifierFlags)
        accumulatedModifiers.formUnion(modifiers)
        let symbols = modifiers.map(\.symbol).joined()
        title = symbols.isEmpty ? "Press shortcut…" : symbols

        // A shortcut must include a non-modifier key. Waiting here also avoids
        // accidentally saving only ⌘⌥ if macOS routes a command equivalent
        // through the menu system before the recorder sees its key-down event.
    }

    override func resignFirstResponder() -> Bool {
        if isRecording { cancelRecording() }
        return super.resignFirstResponder()
    }

    private func handleKeyDown(_ event: NSEvent) {
        let modifiers = Self.modifiers(from: event.modifierFlags)
        accumulatedModifiers.formUnion(modifiers)

        if event.keyCode == 53, modifiers.isEmpty {
            cancelRecording()
            return
        }

        finish(KeyboardShortcut(
            keyCode: event.keyCode,
            modifiers: modifiers,
            keyName: Self.keyName(for: event)
        ))
    }

    private func finish(_ value: KeyboardShortcut) {
        removeKeyMonitor()
        isRecording = false
        accumulatedModifiers.removeAll()
        shortcut = value
        title = value.displayName
        toolTip = "Record keyboard shortcut"
        onRecord?(value)
    }

    private func cancelRecording() {
        removeKeyMonitor()
        isRecording = false
        accumulatedModifiers.removeAll()
        title = shortcut.displayName
        toolTip = "Record keyboard shortcut"
    }

    private func installKeyMonitor() {
        removeKeyMonitor()

        // Capture before NSApplication resolves Command-key equivalents (such
        // as ⌘V) through its menus. EarKey already requires Accessibility for
        // posting shortcuts, and this tap exists only while this button records.
        eventTap = RecorderEventTap { [weak self] event in
            guard let self, self.isRecording else { return }
            self.handleKeyDown(event)
        }

        guard eventTap == nil else { return }

        // Fall back to AppKit monitors if an event tap cannot be created.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            self.handleKeyDown(event)
            return nil
        }
        // Accessory apps can briefly lose active-app status while changing their
        // activation policy. Accessibility is already required by EarKey, so this
        // recorder-scoped monitor keeps command chords reliable during that edge.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return }
            self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        eventTap?.stop()
        eventTap = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
        globalKeyMonitor = nil
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> [ShortcutModifier] {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        return ShortcutModifier.allCases.filter { modifier in
            switch modifier {
            case .control: return flags.contains(.control)
            case .option: return flags.contains(.option)
            case .shift: return flags.contains(.shift)
            case .command: return flags.contains(.command)
            case .function: return flags.contains(.function)
            }
        }
    }

    private static func keyName(for event: NSEvent) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
            115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18",
            80: "F19", 90: "F20",
        ]
        return special[event.keyCode]
            ?? event.charactersIgnoringModifiers?.uppercased()
            ?? "Key \(event.keyCode)"
    }
}

private final class RecorderEventTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let handler: (NSEvent) -> Void

    init?(_ handler: @escaping (NSEvent) -> Void) {
        self.handler = handler

        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: recorderEventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return nil
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    deinit {
        stop()
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
    }

    fileprivate func receive(_ event: CGEvent) {
        guard let event = NSEvent(cgEvent: event) else { return }
        handler(event)
    }

    fileprivate func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

private let recorderEventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let recorder = Unmanaged<RecorderEventTap>.fromOpaque(userInfo).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        recorder.reenable()
        return Unmanaged.passUnretained(event)
    }

    guard type == .keyDown else { return Unmanaged.passUnretained(event) }
    recorder.receive(event)
    return nil
}
