import AppKit
import CoreGraphics
import IOKit.hidsystem

@MainActor
final class ShortcutPoster {
    private var active: [UUID: KeyboardShortcut] = [:]
    private var repeatTimers: [UUID: Timer] = [:]
    // A real HID-system event source is important here. Events built with a nil
    // source can be accepted by CGEventPost but never enter the normal keyboard
    // stream on recent macOS releases.
    private let eventSource = CGEventSource(stateID: .hidSystemState)

    func press(_ shortcut: KeyboardShortcut, for mappingID: UUID) {
        guard !shortcut.isEmpty, active[mappingID] == nil else { return }
        active[mappingID] = shortcut
        postDown(shortcut)
        startRepeat(for: shortcut, mappingID: mappingID)
    }

    func release(mappingID: UUID) {
        stopRepeat(mappingID: mappingID)
        guard let shortcut = active.removeValue(forKey: mappingID) else { return }
        postUp(shortcut)
    }

    func oneShot(_ shortcut: KeyboardShortcut) {
        guard !shortcut.isEmpty else { return }
        postDown(shortcut)
        // A zero-duration down/up pair can be coalesced away by WindowServer.
        // Match the short, observable key press used by the working VDIType
        // typing engine on this Mac.
        Thread.sleep(forTimeInterval: 0.015)
        postUp(shortcut)
    }

    func releaseAll() {
        repeatTimers.values.forEach { $0.invalidate() }
        repeatTimers.removeAll()
        let shortcuts = active.values
        active.removeAll()
        shortcuts.forEach(postUp)
    }

    func passThrough(_ control: HIDControl, isPressed: Bool, isRepeat: Bool) {
        guard control.usagePage == 0x0C,
              let keyType = Self.nxKeyTypes[control.usage]
        else { return }
        postSystemKey(keyType, isPressed: isPressed, isRepeat: isRepeat)
    }

    private func postDown(_ shortcut: KeyboardShortcut) {
        ShortcutSequence.keyDownEvents(for: shortcut).forEach(post)
    }

    private func postUp(_ shortcut: KeyboardShortcut) {
        ShortcutSequence.keyUpEvents(for: shortcut).forEach(post)
    }

    private func post(_ stroke: SynthesizedKeyEvent) {
        let flags = stroke.activeModifiers.reduce(into: CGEventFlags()) {
            $0.formUnion($1.eventFlag)
        }
        postKeyboard(
            keyCode: CGKeyCode(stroke.keyCode),
            down: stroke.isDown,
            flags: flags,
            isRepeat: false
        )
    }

    private func postKeyboard(
        keyCode: CGKeyCode,
        down: Bool,
        flags: CGEventFlags,
        isRepeat: Bool
    ) {
        guard let event = CGEvent(
            keyboardEventSource: eventSource,
            virtualKey: keyCode,
            keyDown: down
        ) else {
            return
        }
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        // Post at the HID event tap so the shortcut follows the same path as a
        // physical keyboard event. Session-tap injection is no longer reliably
        // delivered to the foreground app on recent macOS releases.
        event.post(tap: .cghidEventTap)
    }

    private func startRepeat(for shortcut: KeyboardShortcut, mappingID: UUID) {
        guard shortcut.keyCode != nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.postRepeat(shortcut, mappingID: mappingID)
            }
        }
        timer.fireDate = Date(timeIntervalSinceNow: 0.45)
        RunLoop.main.add(timer, forMode: .common)
        repeatTimers[mappingID] = timer
    }

    private func stopRepeat(mappingID: UUID) {
        repeatTimers.removeValue(forKey: mappingID)?.invalidate()
    }

    private func postRepeat(_ shortcut: KeyboardShortcut, mappingID: UUID) {
        guard active[mappingID] == shortcut, let keyCode = shortcut.keyCode else {
            stopRepeat(mappingID: mappingID)
            return
        }
        let flags = shortcut.modifiers.reduce(into: CGEventFlags()) {
            $0.formUnion($1.eventFlag)
        }
        postKeyboard(
            keyCode: CGKeyCode(keyCode),
            down: true,
            flags: flags,
            isRepeat: true
        )
    }

    private func postSystemKey(_ keyType: Int32, isPressed: Bool, isRepeat: Bool) {
        let state = isPressed ? 0x0A : 0x0B
        let repeatBit = isRepeat ? 1 : 0
        let data1 = Int((keyType << 16) | Int32(state << 8) | Int32(repeatBit))
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )?.cgEvent else { return }
        event.post(tap: .cghidEventTap)
    }

    private static let nxKeyTypes: [UInt32: Int32] = [
        0xB0: NX_KEYTYPE_PLAY,
        0xB1: NX_KEYTYPE_PLAY,
        0xB3: NX_KEYTYPE_FAST,
        0xB4: NX_KEYTYPE_REWIND,
        0xB5: NX_KEYTYPE_NEXT,
        0xB6: NX_KEYTYPE_PREVIOUS,
        0xB7: NX_KEYTYPE_PLAY,
        0xCD: NX_KEYTYPE_PLAY,
        0xE2: NX_KEYTYPE_MUTE,
        0xE9: NX_KEYTYPE_SOUND_DOWN,
        0xEA: NX_KEYTYPE_SOUND_UP,
    ]
}

private extension ShortcutModifier {
    var eventFlag: CGEventFlags {
        switch self {
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .shift: return .maskShift
        case .command: return .maskCommand
        case .function: return .maskSecondaryFn
        }
    }
}
