import AppKit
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

        // Keep recording within EarKey's window. Command equivalents are
        // handled by performKeyEquivalent(_:); this monitor handles other
        // key events before AppKit dispatches them.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            self.handleKeyDown(event)
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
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
