import AppKit
import os
import SwiftUI

@main
@MainActor
final class EarKeyAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let controller = AppController()

    private static var retainedDelegate: EarKeyAppDelegate?
    private var statusItem: NSStatusItem?
    private var settingsWindowController: NSWindowController?
    private let logger = Logger(subsystem: "ch.tobiasweissert.earkey", category: "lifecycle")

    static func main() {
        let application = NSApplication.shared
        let delegate = EarKeyAppDelegate()
        retainedDelegate = delegate
        application.delegate = delegate
        application.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = RemoteStatusIcon.templateImage
            button.imagePosition = .imageOnly
            button.toolTip = "Open EarKey"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        // Show the settings window when the user launches EarKey directly.
        // It becomes a regular foreground window so Command shortcuts reach the
        // recorder. Closing it returns EarKey to menu-bar-only mode.
        openEarKey()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        if !flag { openEarKey() }
        return true
    }

    @objc private func statusItemClicked(_ button: NSStatusBarButton) {
        guard let event = NSApp.currentEvent, event.type == .rightMouseUp else {
            openEarKey()
            return
        }

        let menu = NSMenu()
        let closeItem = NSMenuItem(
            title: "Close EarKey",
            action: #selector(closeEarKey),
            keyEquivalent: ""
        )
        closeItem.target = self
        menu.addItem(closeItem)

        // Let NSStatusItem position the menu beneath the icon. A context-menu
        // popup is anchored to the pointer instead, which visibly offsets this
        // compact, single-item menu.
        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func closeEarKey() {
        NSApp.terminate(nil)
    }

    @objc private func openEarKey() {
        logger.info("Opening EarKey settings")
        // Temporarily become a regular foreground app so Command-based
        // shortcuts are delivered to the recorder instead of the previously
        // active application. Return to menu-bar-only mode when the window closes.
        let changedPolicy = NSApp.setActivationPolicy(.regular)
        logger.debug("Changed to regular activation policy: \(changedPolicy, privacy: .public)")

        let windowController = makeSettingsWindowControllerIfNeeded()
        logger.info("EarKey settings window is ready")
        windowController.showWindow(nil)
        NSApp.unhide(nil)
        NSApp.activate()
        NSRunningApplication.current.activate(options: [.activateAllWindows])

        if let window = windowController.window {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    private func makeSettingsWindowControllerIfNeeded() -> NSWindowController {
        if let settingsWindowController { return settingsWindowController }

        let contentView = SettingsView(controller: controller)
        let window = NSWindow(contentViewController: NSHostingController(rootView: contentView))
        window.title = "EarKey"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 560, height: 375))
        window.center()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self

        let windowController = NSWindowController(window: window)
        settingsWindowController = windowController
        return windowController
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

private enum RemoteStatusIcon {
    static let templateImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let cable = NSBezierPath()
            cable.lineWidth = 1.5
            cable.lineCapStyle = .round
            cable.move(to: NSPoint(x: 9, y: 0))
            cable.line(to: NSPoint(x: 9, y: 3.5))
            cable.move(to: NSPoint(x: 9, y: 14.5))
            cable.line(to: NSPoint(x: 9, y: 18))
            cable.stroke()

            let body = NSBezierPath(
                roundedRect: NSRect(x: 5.5, y: 3, width: 7, height: 12),
                xRadius: 2.5,
                yRadius: 2.5
            )
            body.lineWidth = 1.25
            body.stroke()

            let marks = NSBezierPath()
            marks.lineWidth = 1
            marks.lineCapStyle = .round
            marks.move(to: NSPoint(x: 7.4, y: 11.2))
            marks.line(to: NSPoint(x: 10.6, y: 11.2))
            marks.move(to: NSPoint(x: 9, y: 9.7))
            marks.line(to: NSPoint(x: 9, y: 12.7))
            marks.move(to: NSPoint(x: 7.4, y: 6.8))
            marks.line(to: NSPoint(x: 10.6, y: 6.8))
            marks.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "EarKey"
        return image
    }()
}
