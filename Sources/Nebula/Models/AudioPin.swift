import Foundation

enum AudioSide: String, CaseIterable, Identifiable {
    case mic, output
    var id: String { rawValue }
}

enum AudioKind: String, Codable {
    case builtIn, wired, usb, display, phone, bluetooth, network, virtual, other

    var title: String {
        switch self {
        case .builtIn: return L("Do Mac")
        case .wired: return L("Com fio")
        case .usb: return "USB"
        case .display: return L("Do monitor")
        case .phone: return "iPhone"
        case .bluetooth: return "Bluetooth"
        case .network: return "AirPlay"
        case .virtual: return L("Virtual, criado por um app")
        case .other: return L("Outro")
        }
    }

    func systemImage(_ side: AudioSide) -> String {
        switch self {
        case .builtIn: return "laptopcomputer"
        case .display: return "display"
        case .phone: return "iphone"
        case .bluetooth, .wired: return "headphones"
        case .virtual: return "waveform"
        case .usb, .network, .other: return side == .mic ? "mic" : "hifispeaker"
        }
    }

    /// The order before the user says anything. A Bluetooth microphone comes
    /// late: using it drops the headphones to call quality.
    fileprivate var rank: Int {
        switch self {
        case .builtIn: return 0
        case .wired, .usb: return 1
        case .display, .other: return 2
        case .phone, .network: return 3
        case .bluetooth: return 4
        case .virtual: return 5
        }
    }
}

struct AudioDevice: Codable, Equatable, Identifiable {
    /// Stays the same when the device comes back.
    let uid: String
    var name: String
    var kind: AudioKind
    var id: String { uid }
}

/// What the Mac has right now. A device that both plays and records is in
/// both lists.
struct AudioSnapshot: Equatable {
    var devices: [AudioSide: [AudioDevice]] = [:]
    var current: [AudioSide: String] = [:]

    func device(_ side: AudioSide) -> AudioDevice? { devices[side]?.first { $0.uid == current[side] } }
    func has(_ uid: String, _ side: AudioSide) -> Bool { devices[side]?.contains { $0.uid == uid } ?? false }
}

/// The microphone (or the output) to stick to: a list in order of preference,
/// with the ones that aren't connected too. Pure, so it can be checked
/// without touching the sound of the Mac.
struct AudioPin: Codable, Equatable {
    var isOn = false
    private(set) var list: [AudioDevice] = []

    /// What should be in use, or nil to leave it to macOS. A virtual device is
    /// never a plan B: it's usually silent. It has to be the first choice.
    func target(in available: [AudioDevice], once: String? = nil) -> String? {
        guard isOn else { return nil }
        if let once, available.contains(where: { $0.uid == once }) { return once }
        return list.enumerated().first { index, device in
            (index == 0 || device.kind != .virtual) && available.contains { $0.uid == device.uid }
        }?.element.uid
    }

    /// Adds what is new and keeps up with renamed devices, without ever
    /// changing the order the user chose.
    mutating func meet(_ available: [AudioDevice], current: String?, side: AudioSide) {
        if list.isEmpty {
            func first(_ d: AudioDevice) -> Bool { d.uid == current && d.kind != .virtual && !(side == .mic && d.kind == .bluetooth) }
            list = available.enumerated().sorted {
                (first($0.element) ? -1 : $0.element.kind.rank, $0.offset) < (first($1.element) ? -1 : $1.element.kind.rank, $1.offset)
            }.map(\.element)
            return
        }
        for device in available {
            if let i = list.firstIndex(where: { $0.uid == device.uid }) {
                list[i] = device
            } else if device.kind == .virtual {
                list.append(device)
            } else {
                list.insert(device, at: (list.lastIndex { $0.kind != .virtual } ?? -1) + 1)
            }
        }
    }

    mutating func prefer(_ uid: String) { move(uid) { _ in 0 } }
    mutating func moveUp(_ uid: String) { move(uid) { max(0, $0 - 1) } }
    mutating func forget(_ uid: String) { list.removeAll { $0.uid == uid } }

    private mutating func move(_ uid: String, to place: (Int) -> Int) {
        guard let i = list.firstIndex(where: { $0.uid == uid }) else { return }
        let device = list.remove(at: i)
        list.insert(device, at: place(i))
    }
}

/// Keeps Nebula from fighting forever with another app that also insists.
struct AudioPatience {
    static let tries = 8
    static let window: TimeInterval = 20
    private var times: [Date] = []

    mutating func allows(at now: Date) -> Bool {
        times.removeAll { now.timeIntervalSince($0) > Self.window }
        guard times.count < Self.tries else { return false }
        times.append(now)
        return true
    }
}
