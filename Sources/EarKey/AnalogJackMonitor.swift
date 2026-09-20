import CoreAudio
import Foundation

@MainActor
final class AnalogJackMonitor {
    var onStateChange: ((AnalogConnectionState) -> Void)?

    private var timer: Timer?
    private var lastState: AnalogConnectionState?

    func start() {
        stop()
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        let snapshot = Self.snapshot()
        let state = AnalogJackStateResolver.resolve(
            jackIsConnected: snapshot.jackIsConnected,
            activeOutputName: snapshot.activeOutputName
        )
        guard state != lastState else { return }
        lastState = state
        onStateChange?(state)
    }

    private static func snapshot() -> (jackIsConnected: Bool?, activeOutputName: String?) {
        let devices = audioDevices().filter(isBuiltIn)
        var jackValues: [Bool] = []
        var sourceNames: [String] = []

        for device in devices {
            for scope in [kAudioObjectPropertyScopeOutput, kAudioObjectPropertyScopeInput] {
                if let value = uint32Property(
                    object: device,
                    selector: kAudioDevicePropertyJackIsConnected,
                    scope: scope
                ) {
                    jackValues.append(value != 0)
                }
            }
            if let name = activeDataSourceName(device: device), !name.isEmpty {
                sourceNames.append(name)
            }
        }

        let directState: Bool?
        if jackValues.contains(true) {
            directState = true
        } else if !jackValues.isEmpty {
            directState = false
        } else {
            directState = nil
        }
        let usefulName = sourceNames.first {
            let value = $0.lowercased()
            return value.contains("headphone")
                || value.contains("headset")
                || value.contains("speaker")
                || value.contains("internal")
        }
        return (directState, usefulName)
    }

    private static func audioDevices() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ) == noErr else { return [] }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var devices = Array(repeating: AudioObjectID(0), count: count)
        let status = devices.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &size,
                buffer.baseAddress!
            )
        }
        guard status == noErr else { return [] }
        return devices
    }

    private static func isBuiltIn(_ device: AudioObjectID) -> Bool {
        uint32Property(
            object: device,
            selector: kAudioDevicePropertyTransportType,
            scope: kAudioObjectPropertyScopeGlobal
        ) == kAudioDeviceTransportTypeBuiltIn
    }

    private static func activeDataSourceName(device: AudioObjectID) -> String? {
        guard var sourceID = uint32Property(
            object: device,
            selector: kAudioDevicePropertyDataSource,
            scope: kAudioObjectPropertyScopeOutput
        ) else { return nil }

        var name: Unmanaged<CFString>?
        var translation = withUnsafeMutablePointer(to: &sourceID) { sourcePointer in
            withUnsafeMutablePointer(to: &name) { namePointer in
                AudioValueTranslation(
                    mInputData: sourcePointer,
                    mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: namePointer,
                    mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                )
            }
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSourceNameForIDCFString,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
        guard AudioObjectGetPropertyData(
            device,
            &address,
            0,
            nil,
            &size,
            &translation
        ) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func uint32Property(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(
            object,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr else { return nil }
        return value
    }
}
