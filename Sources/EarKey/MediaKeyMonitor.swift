import AppKit
import CoreGraphics
import IOKit.hidsystem

struct MediaKeyPressTracker {
    private var pressed = Set<HIDControl>()

    mutating func keyDown(_ control: HIDControl) {
        pressed.insert(control)
    }

    mutating func keyUp(_ control: HIDControl) -> Bool {
        pressed.remove(control) != nil
    }

    mutating func clear() {
        pressed.removeAll()
    }
}

/// Receives media keys that macOS routes through the HID system rather than a
/// per-device Consumer Control interface (common with USB-C audio adapters).
final class MediaKeyMonitor {
    var shouldHandle: ((HIDControl) -> Bool)?
    var onInput: ((HIDControl, Bool, Bool) -> Void)?
    var onUnsupported: ((HIDControl) -> Void)?
    var onError: ((String) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var wakeObserver: NSObjectProtocol?
    private var pressTracker = MediaKeyPressTracker()
    // AppKit exposes this as NSEvent.EventType.systemDefined; CoreGraphics does
    // not name it, but it is the documented Quartz event value 14.
    private static let systemDefined = CGEventType(rawValue: 14)!

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1) << Self.systemDefined.rawValue
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            // Intercept at the HID tap. A session tap can observe a media key
            // after the system media handler has already dispatched it to Music.
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.callback,
            userInfo: context
        ) else {
            onError?("Could not create the media-key event tap. Re-enable EarKey in Accessibility and Input Monitoring, then restart it.")
            return false
        }

        self.tap = tap
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            self.tap = nil
            onError?("Could not create the media-key run-loop source.")
            return false
        }
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.enableTap()
        }
        return true
    }

    func stop() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        pressTracker.clear()
        self.source = nil
        self.tap = nil
    }

    private func enableTap() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func receive(_ event: CGEvent) -> Bool {
        guard let event = NSEvent(cgEvent: event), event.subtype.rawValue == 8 else { return false }
        let data = event.data1
        let keyType = Int32((data & 0xFFFF0000) >> 16)
        let state = (data & 0xFF00) >> 8
        let isRepeat = (data & 0x1) != 0
        guard let control = Self.controls[keyType], shouldHandle?(control) == true else { return false }

        if state == 0x0A {
            pressTracker.keyDown(control)
            DispatchQueue.main.async { [weak self] in
                self?.onInput?(control, true, isRepeat)
            }
            return true
        }

        if state == 0x0B {
            let hadDown = pressTracker.keyUp(control)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // If mediaremoted consumed key-down first, Spotify or a browser
                // may already have acted. Never also fire EarKey's shortcut.
                guard hadDown else {
                    self.onUnsupported?(control)
                    return
                }
                self.onInput?(control, false, false)
            }
            return true
        }

        return false
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let monitor = Unmanaged<MediaKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            monitor.enableTap()
            return Unmanaged.passUnretained(event)
        }
        guard type == MediaKeyMonitor.systemDefined else {
            return Unmanaged.passUnretained(event)
        }
        return monitor.receive(event) ? nil : Unmanaged.passUnretained(event)
    }

    private static let controls: [Int32: HIDControl] = [
        NX_KEYTYPE_SOUND_UP: .volumeUp,
        NX_KEYTYPE_SOUND_DOWN: .volumeDown,
        NX_KEYTYPE_PLAY: HIDControl(usagePage: 0x0C, usage: 0xCD),
        NX_KEYTYPE_NEXT: HIDControl(usagePage: 0x0C, usage: 0xB5),
        NX_KEYTYPE_PREVIOUS: HIDControl(usagePage: 0x0C, usage: 0xB6),
    ]
}
