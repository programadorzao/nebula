import Foundation

/// What the audio widgets show, written by the app. The widgets can't change
/// the sound themselves: they leave an `AudioRequest` and tell the app.
///
/// Compiled into both the app and the widget extension — Foundation only.
struct AudioBoard: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        let device: AudioDevice
        let inUse: Bool
        /// The one it goes back to by itself.
        let pinned: Bool
        var id: String { device.uid }
    }

    var mic: [Item] = []
    var output: [Item] = []
    /// Nothing happens on a click while the app is closed.
    var appIsOpen = false

    init() {}

    init(snapshot: AudioSnapshot, pins: [AudioSide: AudioPin]) {
        func items(_ side: AudioSide) -> [Item] {
            let available = snapshot.devices[side] ?? [], pin = pins[side] ?? AudioPin()
            let usual = pin.target(in: available)
            // In the order of the list, which has every device already met.
            let known = pin.list.compactMap { listed in available.first { $0.uid == listed.uid } }
            return (known + available.filter { device in !known.contains { $0.uid == device.uid } })
                .map { Item(device: $0, inUse: $0.uid == snapshot.current[side], pinned: $0.uid == usual) }
        }
        mic = items(.mic)
        output = items(.output)
        appIsOpen = true
    }

    func items(_ side: AudioSide) -> [Item] { side == .mic ? mic : output }

    /// The first ones that fit, always with the one in use among them.
    func items(_ side: AudioSide, fitting count: Int) -> [Item] {
        let all = items(side), first = Array(all.prefix(count))
        guard let current = all.first(where: \.inUse), !first.contains(current) else { return first }
        return first.dropLast() + [current]
    }
}

/// A click on a widget.
struct AudioRequest: Codable, Equatable {
    /// An `AudioSide`.
    let side: String
    let uid: String
    let at: Date

    /// An old one, from when the app was closed, must not change the sound
    /// out of the blue when it opens.
    func isFresh(now: Date) -> Bool { abs(now.timeIntervalSince(at)) < 5 }

    /// Carries nothing: it only tells the app to look at the store, where
    /// just the app and its widgets can write.
    static let signal = "local.nebula.audio.request" as CFString

    static func send() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(signal), nil, nil, true)
    }
}
