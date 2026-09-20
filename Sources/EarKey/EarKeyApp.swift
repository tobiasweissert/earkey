import AppKit
import os
import SwiftUI

@main
struct EarKeyApp: App {
    @NSApplicationDelegateAdaptor(EarKeyAppDelegate.self) private var appDelegate
    @StateObject private var controller = AppController()

    var body: some Scene {
        Settings {
            SettingsView(controller: controller)
        }
        .windowResizability(.contentSize)
    }
}

final class EarKeyAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var windowCloseObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: "ch.tobiasweissert.earkey", category: "lifecycle")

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

        // A Settings scene is shown when the user launches EarKey directly.
        // Make that window a real foreground window so all Command shortcuts
        // reach the recorder. Closing it returns EarKey to menu-bar-only mode.
        DispatchQueue.main.async { [weak self] in
            self?.openEarKey()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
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
        // Temporarily become a regular foreground app so Command-based
        // shortcuts are delivered to the recorder instead of the previously
        // active application. Return to menu-bar-only mode when the window closes.
        let changedPolicy = NSApp.setActivationPolicy(.regular)
        logger.debug("Changed to regular activation policy: \(changedPolicy, privacy: .public)")
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.unhide(nil)
            NSApp.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            if let window = NSApp.windows.first(where: {
                $0.canBecomeKey
            }) {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                window.isRestorable = false
                self.observeClose(of: window)
            }
        }
    }

    private func observeClose(of window: NSWindow) {
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            NSApp.setActivationPolicy(.accessory)
            self?.windowCloseObserver = nil
        }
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
            marks.move(to: NSPoint(x: 7.4, y: 12.2))
            marks.line(to: NSPoint(x: 10.6, y: 12.2))
            marks.move(to: NSPoint(x: 9, y: 10.6))
            marks.line(to: NSPoint(x: 9, y: 13.8))
            marks.move(to: NSPoint(x: 7.4, y: 5.8))
            marks.line(to: NSPoint(x: 10.6, y: 5.8))
            marks.stroke()

            NSBezierPath(ovalIn: NSRect(x: 8, y: 8, width: 2, height: 2)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "EarKey"
        return image
    }()
}
