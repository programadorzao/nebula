import Foundation
import IOKit.hid

/// The lid's opening, in degrees, from the angle sensor of Apple Silicon
/// MacBooks. Apple doesn't document it, so everything here expects it to be
/// missing or to answer nonsense one day.
///
/// Only this one device is ever opened, and only read: the match below is
/// exact and checked again on the device itself, so no keyboard or other
/// input device can slip in.
@MainActor
final class LidAngleSensor {
    enum Availability: Equatable {
        case available, missing, denied

        /// Why the option isn't there; nil when it is.
        var explanation: String? {
            switch self {
            case .available: return nil
            case .missing: return L("Este Mac não tem o sensor de ângulo da tampa, então esta opção não funciona aqui.")
            case .denied: return L("O macOS não deixou o Nebula ler o sensor da tampa, então esta opção não funciona aqui.")
            }
        }
    }

    private nonisolated static let vendor = 0x05AC, product = 0x8104, usagePage = 0x20, usage = 0x8A
    private nonisolated static let reportID = 1

    private var device: IOHIDDevice?
    // Keeps the device valid while it's in use.
    private var manager: IOHIDManager?

    @discardableResult
    func open() -> Availability {
        if device != nil { return .available }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: Self.vendor, kIOHIDProductIDKey: Self.product,
            kIOHIDDeviceUsagePageKey: Self.usagePage, kIOHIDDeviceUsageKey: Self.usage,
        ] as CFDictionary)
        // The manager itself is never opened: that would open all it matches.
        let found = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []).first { device in
            func number(_ key: String) -> Int? { IOHIDDeviceGetProperty(device, key as CFString) as? Int }
            return Self.isLidSensor(vendor: number(kIOHIDVendorIDKey), product: number(kIOHIDProductIDKey),
                                    usagePage: number(kIOHIDPrimaryUsagePageKey), usage: number(kIOHIDPrimaryUsageKey))
        }
        guard let found else { return .missing }
        switch IOHIDDeviceOpen(found, IOOptionBits(kIOHIDOptionsTypeNone)) {
        case kIOReturnSuccess: break
        case kIOReturnNotPermitted, kIOReturnNotPrivileged: return .denied
        default: return .missing
        }
        self.manager = manager
        device = found
        guard angle() != nil else {
            close()
            return .missing
        }
        return .available
    }

    func close() {
        if let device { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        device = nil
        manager = nil
    }

    /// nil when closed or when the answer makes no sense.
    func angle() -> Int? {
        guard let device else { return nil }
        var report = [UInt8](repeating: 0, count: 8)
        var length = report.count
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(Self.reportID), &report, &length) == kIOReturnSuccess else { return nil }
        return Self.angle(fromReport: Array(report.prefix(max(0, length))))
    }

    nonisolated static func isLidSensor(vendor: Int?, product: Int?, usagePage: Int?, usage: Int?) -> Bool {
        vendor == Self.vendor && product == Self.product && usagePage == Self.usagePage && usage == Self.usage
    }

    /// Byte 0 is the report's number; 1 and 2 are the degrees, low byte first.
    nonisolated static func angle(fromReport report: [UInt8]) -> Int? {
        guard report.count >= 3, report[0] == UInt8(reportID) else { return nil }
        let degrees = Int(report[1]) | Int(report[2]) << 8
        return (0...360).contains(degrees) ? degrees : nil
    }
}
