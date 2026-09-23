import Foundation
import IOKit

/// Observes the physical USB service so connection state does not have to wait
/// for IOHIDManager to tear down a seized Consumer Control interface.
final class USBDeviceMonitor {
    struct Device: Equatable {
        var registryID: UInt64
        var locationID: UInt64
        var name: String
    }

    var onDeviceRemoved: ((Device) -> Void)?

    private var notificationPort: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = 0
    private var terminatedIterator: io_iterator_t = 0
    private var devices: [UInt64: Device] = [:]

    deinit {
        stop()
    }

    func start() {
        stop()

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port
        IONotificationPortSetDispatchQueue(port, .main)

        let context = Unmanaged.passUnretained(self).toOpaque()
        let matchedResult = IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            IOServiceMatching("IOUSBHostDevice"),
            Self.matchedCallback,
            context,
            &matchedIterator
        )
        guard matchedResult == kIOReturnSuccess else {
            stop()
            return
        }
        drainMatched(matchedIterator)

        let terminatedResult = IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            IOServiceMatching("IOUSBHostDevice"),
            Self.terminatedCallback,
            context,
            &terminatedIterator
        )
        guard terminatedResult == kIOReturnSuccess else {
            stop()
            return
        }
        drainTerminated(terminatedIterator, notify: false)
    }

    func stop() {
        if matchedIterator != 0 {
            IOObjectRelease(matchedIterator)
            matchedIterator = 0
        }
        if terminatedIterator != 0 {
            IOObjectRelease(terminatedIterator)
            terminatedIterator = 0
        }
        if let notificationPort {
            IONotificationPortDestroy(notificationPort)
            self.notificationPort = nil
        }
        devices.removeAll()
    }

    private func drainMatched(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let device = Self.describe(service) else { continue }
            devices[device.registryID] = device
        }
    }

    private func drainTerminated(_ iterator: io_iterator_t, notify: Bool = true) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var registryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &registryID)
            let device = devices.removeValue(forKey: registryID) ?? Self.describe(service)
            if notify, let device {
                onDeviceRemoved?(device)
            }
        }
    }

    private static func describe(_ service: io_service_t) -> Device? {
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &registryID) == kIOReturnSuccess,
              let location = property(service, key: "locationID") as? NSNumber
        else { return nil }
        let name = property(service, key: "USB Product Name") as? String ?? "USB device"
        return Device(
            registryID: registryID,
            locationID: location.uint64Value,
            name: name
        )
    }

    private static func property(_ service: io_service_t, key: String) -> Any? {
        IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
    }

    private static let matchedCallback: IOServiceMatchingCallback = { context, iterator in
        guard let context else { return }
        Unmanaged<USBDeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            .drainMatched(iterator)
    }

    private static let terminatedCallback: IOServiceMatchingCallback = { context, iterator in
        guard let context else { return }
        Unmanaged<USBDeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            .drainTerminated(iterator)
    }
}
