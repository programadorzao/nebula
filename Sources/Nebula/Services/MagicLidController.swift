import AppKit

/// When the MacBook's own screen goes dark and comes back, from the lid's
/// angle alone. Pure, so it can be checked without a lid.
///
/// It takes a few equal answers in a row to change, and coming back needs a
/// bit more opening than going dark, so a lid resting right on the chosen
/// angle never makes the screen flicker.
struct MagicLid: Equatable {
    enum State: Equatable {
        case on
        case dark
        /// Lowered, but the user asked for the screen: it stays on until the
        /// lid is raised and lowered again.
        case keptOn
    }

    static let thresholds = 30...90
    static let defaultThreshold = 60
    /// Extra opening needed to come back.
    static let hysteresis = 8
    /// Practically shut. macOS turns the screen off by itself there.
    static let closedAngle = 5
    /// Readings in a row, at about 4 per second.
    static let readingsToDarken = 3
    static let readingsToLight = 2
    static let failuresToLight = 8

    private(set) var threshold: Int
    private(set) var state = State.on
    private var steady = 0
    private var failures = 0

    init(threshold: Int = defaultThreshold) {
        self.threshold = min(max(threshold, Self.thresholds.lowerBound), Self.thresholds.upperBound)
    }

    /// nil is a failed reading; too many of them bring the screen back, as
    /// nothing would notice the lid being raised.
    mutating func read(_ angle: Int?) {
        guard let angle else {
            failures = min(failures + 1, Self.failuresToLight)
            steady = 0
            if isBlind && state == .dark { state = .on }
            return
        }
        failures = 0
        switch state {
        case .on:
            let lowered = angle < threshold && angle > Self.closedAngle
            steady = lowered ? steady + 1 : 0
            if steady >= Self.readingsToDarken { change(to: .dark) }
        case .dark, .keptOn:
            steady = angle >= threshold + Self.hysteresis ? steady + 1 : 0
            if steady >= Self.readingsToLight { change(to: .on) }
        }
    }

    /// The sensor stopped answering for good.
    var isBlind: Bool { failures >= Self.failuresToLight }

    /// Two clicks or Esc on the black screen.
    mutating func keepOn() {
        if state == .dark { change(to: .keptOn) }
    }

    /// No other screen anymore, or the lid was shut. A "keep it on" is still
    /// good when the screen comes back.
    mutating func screenLost() {
        if state == .dark { change(to: .on) }
        steady = 0
    }

    /// Moving the slider never darkens the screen under the user's eyes: that
    /// takes raising and lowering the lid.
    mutating func setThreshold(_ new: Int) {
        let old = self
        self = MagicLid(threshold: new)
        state = old.state == .on ? .keptOn : old.state
    }

    private mutating func change(to new: State) {
        state = new
        steady = 0
    }
}

/// "Tampa mágica": with another screen connected, lowering the lid darkens
/// the MacBook's own screen and raising it brings it back.
///
/// It lives apart from "Manter acordado": it never starts or ends a session
/// nor changes the chosen screen mode, and doesn't keep the Mac awake. If a
/// session in "Só a externa" also holds the screen dark, the screen comes
/// back only when both let go.
@MainActor
final class MagicLidController: ObservableObject {
    static let shared = MagicLidController()

    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Keys.isOn)
            if isOn != oldValue {
                lid = MagicLid(threshold: lid.threshold)
                update()
            }
        }
    }
    /// The last reading. Live only while watching.
    @Published private(set) var angle: Int?
    @Published private(set) var lid: MagicLid
    @Published private(set) var isWatching = false
    /// nil until someone looks.
    @Published private(set) var sensorState: LidAngleSensor.Availability?

    private let sensor = LidAngleSensor()
    private var timer: DispatchSourceTimer?

    private enum Keys {
        static let isOn = "magicLid.on"
        static let threshold = "magicLid.threshold"
    }

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.bool(forKey: Keys.isOn)
        lid = MagicLid(threshold: defaults.object(forKey: Keys.threshold) as? Int ?? MagicLid.defaultThreshold)
        BuiltInDisplay.shared.onExitRequest[.lid] = { [weak self] in
            self?.lid.keepOn()
            self?.applyScreen()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        // Sleep can take a screen or the sensor away without saying when
        // they are back.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        update()
    }

    var threshold: Int {
        get { lid.threshold }
        set {
            guard newValue != lid.threshold else { return }
            if isWatching { lid.setThreshold(newValue) } else { lid = MagicLid(threshold: newValue) }
            UserDefaults.standard.set(lid.threshold, forKey: Keys.threshold)
        }
    }

    /// One reading, for the screen to know whether the option exists.
    func look() {
        guard !isWatching else { return }
        sensorState = sensor.open()
        angle = sensor.angle()
        sensor.close()
    }

    // MARK: - Watching

    /// Reads the sensor only while there is something to decide.
    private func update() {
        let shouldWatch = isOn && BuiltInDisplay.canBlackOut
        if shouldWatch && timer == nil {
            startWatching()
        } else if !shouldWatch {
            stopWatching()
        } else {
            applyScreen()   // screens moved: the cover has to follow
        }
    }

    private func startWatching() {
        let state = sensor.open()
        sensorState = state
        guard state == .available else { return }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now(), repeating: .milliseconds(250), leeway: .milliseconds(50))
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
        timer = source
        isWatching = true
        source.resume()
    }

    private func stopWatching() {
        timer?.cancel()
        timer = nil
        sensor.close()
        if isWatching { isWatching = false }
        lid.screenLost()
        BuiltInDisplay.shared.restore(for: .lid)
    }

    private func tick() {
        guard BuiltInDisplay.canBlackOut else { return stopWatching() }
        let reading = sensor.angle()
        if let reading, reading != angle { angle = reading }
        var next = lid
        next.read(reading)
        let changed = next.state != lid.state
        if next != lid { lid = next }
        if changed { applyScreen() }
        if lid.isBlind {
            // The device may have been replaced while the Mac slept. If a new
            // one doesn't answer either, wait for the next wake.
            stopWatching()
            startWatching()
        }
    }

    private func applyScreen() {
        if lid.state == .dark {
            BuiltInDisplay.shared.blackOut(for: .lid)
        } else {
            BuiltInDisplay.shared.restore(for: .lid)
        }
    }
}
