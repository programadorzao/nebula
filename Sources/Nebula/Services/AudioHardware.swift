import CoreAudio
import Foundation
import IOKit

/// The sound devices, straight from Core Audio. Needs no permission: it only
/// lists them and changes the same default as Ajustes › Som, and never
/// records. These calls can take a while when a Bluetooth device is
/// connecting, so they never run on the main thread.
enum AudioHardware {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func snapshot() -> AudioSnapshot {
        var result = AudioSnapshot()
        let ids = deviceIDs()
        let lidClosed = isLidClosed()
        for side in AudioSide.allCases {
            let current = number(system, defaultSelector(side)) ?? 0
            result.devices[side] = ids.compactMap { id in
                guard canBeDefault(id, side), let device = describe(id) else { return nil }
                // Apple cuts the built-in microphone off with the lid shut,
                // but it stays in the list.
                if side == .mic, lidClosed, device.uid == "BuiltInMicrophoneDevice" { return nil }
                return device
            }
            if current != 0 { result.current[side] = text(current, kAudioDevicePropertyDeviceUID) }
        }
        return result
    }

    static func setDefault(_ uid: String, for side: AudioSide) -> Bool {
        guard var id = deviceIDs().first(where: { canBeDefault($0, side) && text($0, kAudioDevicePropertyDeviceUID) == uid }) else { return false }
        var address = address(defaultSelector(side))
        return AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id) == noErr
    }

    /// Calls `change` on `queue` when a device comes or goes, or a default
    /// changes, whoever changed it. For the life of the app.
    static func listen(on queue: DispatchQueue, _ change: @escaping () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice,
                         kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyServiceRestarted] {
            var address = address(selector)
            AudioObjectAddPropertyListenerBlock(system, &address, queue) { _, _ in change() }
        }
    }

    // MARK: - Reading

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultSelector(_ side: AudioSide) -> AudioObjectPropertySelector {
        side == .mic ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
    }

    private static func deviceIDs() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = address(selector, scope)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func canBeDefault(_ id: AudioObjectID, _ side: AudioSide) -> Bool {
        let scope = side == .mic ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        return number(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope) == 1
            && number(id, kAudioDevicePropertyDeviceIsAlive) != 0
            && number(id, kAudioDevicePropertyIsHidden) != 1
    }

    private static func describe(_ id: AudioObjectID) -> AudioDevice? {
        guard let uid = text(id, kAudioDevicePropertyDeviceUID), let name = text(id, kAudioObjectPropertyName) else { return nil }
        var kind = kind(number(id, kAudioDevicePropertyTransportType) ?? 0)
        // The headphone jack also says it's built in.
        if kind == .builtIn, uid.contains("Headphone") { kind = .wired }
        return AudioDevice(uid: uid, name: name, kind: kind)
    }

    private static func kind(_ transport: UInt32) -> AudioKind {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        case kAudioDeviceTransportTypeUSB: return .usb
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return .display
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless: return .phone
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeAirPlay: return .network
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return .virtual
        default: return .other
        }
    }

    private static func isLidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }
}
