import Foundation
import AppKit
import IOKit.pwr_mgt
import WidgetKit

/// "Manter acordado": the same thing `caffeinate` does, done in-process with
/// a power assertion instead of a child process. No admin prompt, and the
/// system drops the assertion by itself if the Nebula quits or crashes —
/// so the Mac can never get stuck awake because of a forgotten timer.
@MainActor
final class AwakeController: ObservableObject {
    static let shared = AwakeController()

    /// The session asked for here. May be past its end for an instant (see
    /// `isActive`); read it through the properties below.
    @Published private(set) var session: AwakeSession? { didSet { if session != oldValue { shareWithWidget() } } }
    @Published var screenMode: AwakeScreenMode {
        didSet {
            UserDefaults.standard.set(screenMode.rawValue, forKey: Keys.screenMode)
            guard isActive else { return }
            session?.screenMode = screenMode
            reassert()
        }
    }
    @Published var lowBattery: LowBatteryRule {
        didSet {
            UserDefaults.standard.set(lowBattery.enabled, forKey: Keys.lowBatteryEnabled)
            UserDefaults.standard.set(lowBattery.percent, forKey: Keys.lowBatteryPercent)
            checkBattery()
        }
    }
    /// Something the user should know: why the session ended by itself, or
    /// why it didn't start.
    @Published private(set) var notice: String? { didSet { noticeIsGoodNews = false } }
    /// What the user was waiting for ended: nothing to worry about.
    @Published private(set) var noticeIsGoodNews = false
    /// "E depois", for the session that waits for a process. Not saved: a Mac
    /// that goes to sleep by itself has to be asked for each time.
    @Published var afterProcess = AwakeAfter.nothing
    /// Whether the end of such a session also becomes a system notification.
    @Published private(set) var notifiesWhenDone: Bool
    /// macOS said no to notifications.
    @Published private(set) var notificationsDenied = false
    /// The minutes after a scheduled wake, held by the wake daemon and not by
    /// this app. Kept apart from `isActive`, which is only about `session`.
    @Published private(set) var scheduledWake: ScheduledWake?
    /// Whether "Só a externa" can work right now (lid open + another screen).
    @Published private(set) var externalScreenAvailable = BuiltInDisplay.canBlackOut

    let hasBattery = PowerSourceMonitor.battery() != nil

    private var assertionID: IOPMAssertionID = 0
    private var timer: DispatchSourceTimer?
    private var wakeExit: DispatchSourceProcess?
    private let powerSource = PowerSourceMonitor()
    private let watcher = ProcessWatcher()
    private let sleepCountdown = SleepCountdown()

    private enum Keys {
        static let display = "awake.keepDisplayOn"   // before screenMode existed
        static let screenMode = "awake.screenMode"
        static let lowBatteryEnabled = "awake.lowBattery.enabled"
        static let lowBatteryPercent = "awake.lowBattery.percent"
        static let notifiesWhenDone = "awake.untilDone.notify"
    }

    // MARK: - What the session is right now

    /// Asks the clock, not a flag: right after the Mac wakes the end may
    /// have passed with nobody around to notice.
    var isActive: Bool { session.map { !$0.isOver(at: Date()) } ?? false }
    /// nil while active means "sem limite".
    var endsAt: Date? { isActive ? session?.endsAt : nil }
    var label: String? { isActive ? session?.label : nil }
    var choice: AwakeSession.Choice? { isActive ? session?.choice : nil }
    /// What the session waits for, in "Acordado até terminar".
    var process: WatchedProcess? { isActive ? session?.process : nil }

    // MARK: - Setup

    private init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.screenMode), let mode = AwakeScreenMode(rawValue: raw) {
            screenMode = mode
        } else {
            let keepOn = defaults.object(forKey: Keys.display) as? Bool ?? true
            screenMode = keepOn ? .allOn : .mayTurnOff
        }
        lowBattery = LowBatteryRule(
            enabled: defaults.object(forKey: Keys.lowBatteryEnabled) as? Bool ?? true,
            percent: defaults.object(forKey: Keys.lowBatteryPercent) as? Int ?? 20
        )

        notifiesWhenDone = defaults.bool(forKey: Keys.notifiesWhenDone)

        // Touching it also puts back a brightness a crash may have left at zero.
        BuiltInDisplay.shared.onExitRequest[.session] = { [weak self] in self?.screenMode = .allOn }
        // Starts watching the lid at launch when the option is on.
        _ = MagicLidController.shared
        powerSource.start { [weak self] in self?.checkBattery() }

        // Screen plugged/unplugged or lid closed: "Só a externa" must never
        // leave the Mac with nothing but a black screen.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screensChanged() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshScheduledWake() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.macWoke() }
        }
        // A fresh launch never holds an assertion — clear whatever a previous
        // run left in the widget's copy of the state.
        shareWithWidget()
        // Quitting drops the assertion (the system does that); tell the widget too.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BuiltInDisplay.shared.restoreForEveryone() }
            SharedStore.saveAwake(active: false, endsAt: nil)
            WidgetCenter.shared.reloadTimelines(ofKind: "nebula.awake")
        }
        refreshScheduledWake()
    }

    private func shareWithWidget() {
        SharedStore.saveAwake(active: isActive, endsAt: endsAt)
        WidgetCenter.shared.reloadTimelines(ofKind: "nebula.awake")
    }

    // MARK: - Start and stop

    /// `minutes == nil` keeps the Mac awake until `stop()`. `label` says what
    /// asked for the session when it wasn't the user directly.
    func start(minutes: Int?, label: String? = nil) {
        begin(AwakeSession.lasting(minutes: minutes, from: Date(), screenMode: screenMode, label: label))
    }

    /// Does nothing if `date` has already passed.
    func start(until date: Date, label: String? = nil) {
        begin(AwakeSession.until(date, from: Date(), screenMode: screenMode, label: label))
    }

    /// "Acordado até terminar". Says so instead of starting when the process
    /// is already gone.
    func start(untilDone process: WatchedProcess, maxMinutes: Int? = nil) {
        guard ProcessTable.isRunning(process) else {
            notice = L("Não comecei: o \(process.name) já tinha \(process.isApp ? L("fechado") : L("terminado")).")
            return
        }
        begin(AwakeSession.waiting(for: process, maxMinutes: maxMinutes, from: Date(), screenMode: screenMode))
    }

    /// Makes the current session end by `date`, still waiting for whatever it
    /// was waiting for.
    func end(by date: Date) {
        guard isActive, let session, session.process != nil else { return start(until: date, label: label) }
        guard date > Date() else { return }
        self.session?.endsAt = min(date, session.endsAt ?? date)
        armTimer(for: self.session?.endsAt)
    }

    func stop() {
        timer?.cancel()
        timer = nil
        watcher.stop()
        sleepCountdown.cancel()
        release()
        BuiltInDisplay.shared.restore(for: .session)
        session = nil
        afterProcess = .nothing
    }

    func dismissNotice() { notice = nil }

    private func begin(_ new: AwakeSession?) {
        guard let new else { return }
        // Otherwise the session would start and end at the next battery reading.
        let battery = PowerSourceMonitor.battery()
        if lowBattery.shouldStop(battery), let battery {
            stop()
            notice = L("Não comecei: a bateria está em \(battery.percent)% e o limite é \(lowBattery.percent)%. Ligue na tomada ou mude o limite abaixo.")
            return
        }
        notice = nil
        watcher.stop()
        sleepCountdown.cancel()
        if new.process == nil { afterProcess = .nothing }
        session = new
        reassert()
        guard assertionID != 0 else {
            stop()
            notice = L("O macOS não deixou manter o Mac acordado. Tente de novo.")
            return
        }
        armTimer(for: new.endsAt)
        if let process = new.process {
            watcher.watch(process) { [weak self] in self?.endIfOver(processEnded: true) }
        }
    }

    /// A wall-clock timer: an ordinary one stands still while the Mac sleeps
    /// and would end the session late.
    private func armTimer(for end: Date?) {
        timer?.cancel()
        timer = nil
        guard let end else { return }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(wallDeadline: .now() + max(0, end.timeIntervalSinceNow))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.endIfOver() }
        }
        source.resume()
        timer = source
    }

    /// `justWoke`: someone has just opened the Mac, so "e depois" (screens
    /// off, sleep) would only get in the way.
    private func endIfOver(processEnded: Bool = false, justWoke: Bool = false) {
        guard let session else { return }
        let running = !processEnded && (session.process.map(ProcessTable.isRunning) ?? true)
        guard let ending = session.ending(at: Date(), processRunning: running) else {
            // Fired a hair early, or the clock was changed.
            armTimer(for: session.endsAt)
            return
        }
        let after = justWoke ? .nothing : afterProcess.action(after: ending)
        stop()
        guard let process = session.process else { return }
        report(process.notice(for: ending, at: Date()), goodNews: ending == .processEnded)
        switch after {
        case .nothing: break
        case .screensOff: turnScreensOffNow()
        case .sleep:
            sleepCountdown.start(reason: L("O \(process.name) \(process.isApp ? L("fechou") : L("terminou"))."),
                                 keepsDisplayOn: session.screenMode != .mayTurnOff)
        }
    }

    /// The end of a session that waited for a process.
    private func report(_ text: String, goodNews: Bool) {
        notice = text
        noticeIsGoodNews = goodNews
        NSApp.requestUserAttention(.informationalRequest)
        if notifiesWhenDone { AwakeNotifier.shared.send(text) }
    }

    /// Asks macOS for permission only here, when the user turns this on.
    func setNotifiesWhenDone(_ on: Bool) {
        notifiesWhenDone = on
        notificationsDenied = false
        UserDefaults.standard.set(on, forKey: Keys.notifiesWhenDone)
        guard on else { return }
        Task {
            guard await !AwakeNotifier.shared.askPermission() else { return }
            notifiesWhenDone = false
            notificationsDenied = true
            UserDefaults.standard.set(false, forKey: Keys.notifiesWhenDone)
        }
    }

    private func macWoke() async {
        // A countdown from before the Mac slept: it already did.
        sleepCountdown.cancel()
        endIfOver(justWoke: true)
        // The wake daemon starts a few seconds after the Mac does.
        for wait in [0, 3, 10, 30] {
            try? await Task.sleep(for: .seconds(wait))
            refreshScheduledWake()
            if scheduledWake != nil { return }
        }
    }

    // MARK: - Battery

    private func checkBattery() {
        guard isActive, let battery = PowerSourceMonitor.battery(), lowBattery.shouldStop(battery) else { return }
        let process = self.process
        stop()
        let text = L("Parei de manter o Mac acordado: a bateria chegou a \(battery.percent)% (limite de \(lowBattery.percent)%).")
        if let process {
            return report(L("\(text) O \(process.name) ainda não \(process.isApp ? L("fechou") : L("terminou"))."), goodNews: false)
        }
        notice = text
        NSApp.requestUserAttention(.informationalRequest)
    }

    // MARK: - The minutes after a scheduled wake

    func refreshScheduledWake() {
        let found = ScheduledWakeFinder.find()
        guard found != scheduledWake else { return }
        scheduledWake = found
        wakeExit?.cancel()
        wakeExit = nil
        guard let found else { return }
        let source = DispatchSource.makeProcessSource(identifier: found.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.refreshScheduledWake() }
        }
        source.resume()
        wakeExit = source
    }

    func endScheduledWake() {
        guard let scheduledWake else { return }
        // If it's already gone there's nothing to end; either way, look again.
        ScheduledWakeFinder.end(scheduledWake)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            refreshScheduledWake()
        }
    }

    // MARK: - Screens

    /// The screens go dark now; the Mac stays awake.
    func turnScreensOffNow() {
        Task.detached { ShellRunner.run("/usr/bin/pmset", ["displaysleepnow"]) }
    }

    private func screensChanged() {
        externalScreenAvailable = BuiltInDisplay.canBlackOut
        applyScreens()
    }

    private func applyScreens() {
        if isActive && screenMode == .externalOnly && BuiltInDisplay.canBlackOut {
            BuiltInDisplay.shared.blackOut(for: .session)
        } else {
            BuiltInDisplay.shared.restore(for: .session)
        }
    }

    private func reassert() {
        release()
        // Display assertion also keeps the system awake; the system-only one
        // lets the screen turn off while downloads, renders etc. keep running.
        // "Só a externa" needs the display assertion too, or the external
        // screen would go to sleep.
        let type = (screenMode == .mayTurnOff ? kIOPMAssertionTypePreventUserIdleSystemSleep
                                              : kIOPMAssertionTypePreventUserIdleDisplaySleep) as CFString
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Nebula: Manter acordado" as CFString, &id)
        assertionID = result == kIOReturnSuccess ? id : 0
        applyScreens()
    }

    private func release() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
    }
}
