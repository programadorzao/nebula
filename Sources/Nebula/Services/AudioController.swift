import AppKit
import WidgetKit

/// "Áudio": keeps the microphone and the output the user chose, putting them
/// back when macOS moves to a headset that has just connected.
@MainActor
final class AudioController: ObservableObject {
    static let shared = AudioController()

    /// The last time it had to step in.
    struct Fix: Equatable {
        let from: String
        let to: String
        let at: Date
    }

    @Published private(set) var snapshot = AudioSnapshot()
    @Published private(set) var pins: [AudioSide: AudioPin] = [:]
    /// "Só desta vez": until that device leaves, the user goes back or the
    /// app quits.
    @Published private(set) var once: [AudioSide: String] = [:]
    @Published private(set) var fixes: [AudioSide: Fix] = [:]
    /// Another app kept changing it back.
    @Published private(set) var gaveUp: Set<AudioSide> = []

    private var patience: [AudioSide: AudioPatience] = [:]
    private let queue = DispatchQueue(label: "local.nebula.audio", qos: .userInitiated)
    private var isReading = false
    private var readAgain = false

    private init() {
        for side in AudioSide.allCases {
            pins[side] = UserDefaults.standard.data(forKey: Self.key(side)).flatMap { try? JSONDecoder().decode(AudioPin.self, from: $0) } ?? AudioPin()
        }
        AudioHardware.listen(on: queue) { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        // The lid takes the built-in microphone away without a word from
        // Core Audio, and it always moves the screens.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { AudioController.shared.answerWidget() } }
        }, AudioRequest.signal, nil, .deliverImmediately)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard var board = SharedStore.audioBoard() else { return }
                board.appIsOpen = false
                Self.share(board)
            }
        }
        refresh()
    }

    func pin(_ side: AudioSide) -> AudioPin { pins[side] ?? AudioPin() }

    /// The one the list asks for, whatever is in use for now.
    func usual(_ side: AudioSide) -> String? { pin(side).target(in: snapshot.devices[side] ?? []) }

    // MARK: - What the user asks

    func setOn(_ on: Bool, _ side: AudioSide) {
        once[side] = nil
        fixes[side] = nil
        change(side) { $0.isOn = on }
    }

    func prefer(_ uid: String, _ side: AudioSide) {
        once[side] = nil
        change(side) { $0.prefer(uid) }
    }

    func moveUp(_ uid: String, _ side: AudioSide) { change(side) { $0.moveUp(uid) } }
    func forget(_ uid: String, _ side: AudioSide) { change(side) { $0.forget(uid) } }

    /// Without a fixed one it just changes; with one, it's only for now.
    func use(_ uid: String, _ side: AudioSide) {
        tryAgain(side)
        if pin(side).isOn {
            once[side] = uid == usual(side) ? nil : uid
            enforce(side)
        } else {
            set(uid, side)
        }
    }

    func endOnce(_ side: AudioSide) {
        once[side] = nil
        tryAgain(side)
        enforce(side)
    }

    /// The headset's microphone is on: fixes the Mac's own.
    func pinBuiltInMic() {
        guard let mac = snapshot.devices[.mic]?.first(where: { $0.kind == .builtIn }) else { return }
        once[.mic] = nil
        change(.mic) { $0.prefer(mac.uid); $0.isOn = true }
    }

    func insist(_ side: AudioSide) {
        tryAgain(side)
        enforce(side)
    }

    private func change(_ side: AudioSide, _ edit: (inout AudioPin) -> Void) {
        var pin = pin(side)
        edit(&pin)
        save(pin, side)
        shareWithWidgets()
        tryAgain(side)
        enforce(side)
    }

    private func tryAgain(_ side: AudioSide) {
        patience[side] = nil
        gaveUp.remove(side)
    }

    private static func key(_ side: AudioSide) -> String { "audio.\(side.rawValue)" }

    private func save(_ pin: AudioPin, _ side: AudioSide) {
        guard pin != pins[side] else { return }
        pins[side] = pin
        if let data = try? JSONEncoder().encode(pin) { UserDefaults.standard.set(data, forKey: Self.key(side)) }
    }

    // MARK: - Widgets

    /// A click on a widget is the same as choosing in the menu bar.
    private func answerWidget() {
        guard let request = SharedStore.audioRequest() else { return }
        SharedStore.saveAudioRequest(nil)   // also tells the widget the app is here
        guard request.isFresh(now: Date()), let side = AudioSide(rawValue: request.side), snapshot.has(request.uid, side) else { return }
        use(request.uid, side)
    }

    private func shareWithWidgets() {
        Self.share(AudioBoard(snapshot: snapshot, pins: pins))
    }

    private static func share(_ board: AudioBoard) {
        guard board != SharedStore.audioBoard() else { return }
        SharedStore.saveAudioBoard(board)
        for kind in ["nebula.mic", "nebula.output", "nebula.audio"] { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }

    // MARK: - Watching

    private func refresh() {
        // A headset connecting says so several times in a row.
        guard !isReading else { readAgain = true; return }
        isReading = true
        queue.async { [weak self] in
            let new = AudioHardware.snapshot()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(new) } }
        }
    }

    private func receive(_ new: AudioSnapshot) {
        isReading = false
        let old = snapshot
        if new != old { snapshot = new }
        for side in AudioSide.allCases {
            let available = new.devices[side] ?? []
            var pin = pin(side)
            pin.meet(available, current: new.current[side], side: side)
            save(pin, side)
            if let uid = once[side], !new.has(uid, side) { once[side] = nil }
            if new.devices[side] != old.devices[side] { tryAgain(side) }

            let target = pin.target(in: available, once: once[side])
            if let target, old.current[side] == target, new.current[side] != target,
               let from = new.device(side)?.name, let to = available.first(where: { $0.uid == target })?.name {
                fixes[side] = Fix(from: from, to: to, at: Date())
            }
            enforce(side)
        }
        shareWithWidgets()
        if readAgain { readAgain = false; refresh() }
    }

    private func enforce(_ side: AudioSide) {
        guard let target = pin(side).target(in: snapshot.devices[side] ?? [], once: once[side]),
              target != snapshot.current[side], !gaveUp.contains(side) else { return }
        guard patience[side, default: AudioPatience()].allows(at: Date()) else {
            gaveUp.insert(side)
            return
        }
        set(target, side)
    }

    private func set(_ uid: String, _ side: AudioSide) {
        // Drawing the screens or checking them never touches the real sound.
        guard SharedStore.suiteInUse == SharedStore.suiteName else { return }
        queue.async { [weak self] in
            _ = AudioHardware.setDefault(uid, for: side)
            // Core Audio says when it changed. This is for when it didn't: a
            // headset may refuse while it is still connecting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { MainActor.assumeIsolated { self?.refresh() } }
        }
    }
}
