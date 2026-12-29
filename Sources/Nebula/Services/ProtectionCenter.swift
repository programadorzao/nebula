import Cocoa
import SwiftUI
import ApplicationServices
import WidgetKit

/// Coordinates the three lock mechanisms behind the four `LockMode`s the UI
/// offers (Teclado, Mouse, Tela, Geral). There is one "unlock everything" —
/// this app never tries to let you unlock just one of several active locks,
/// which would only multiply the ways to get stuck.
///
/// The rule that beats every other: there is always a way out. In every mode
/// Control+Option+Command+Escape works (event tap, hot key and, on the dark
/// screen, its own key monitor), and when there is a time limit a single end
/// date drives both the countdown and the unlock. The decisions themselves
/// are in `LockPlan`.
@MainActor
final class ProtectionCenter: ObservableObject {
    /// One instance for the whole app: a lock started from a widget link
    /// (nebula://lock/…) and the Bloqueios screen must see the same state.
    static let shared = ProtectionCenter()

    @Published private(set) var active: Set<LockComponent> = []
    @Published private(set) var lockedAt: Date?
    /// nil while locked means no time limit.
    @Published private(set) var endsAt: Date?
    /// Ticks while locked; every countdown on screen reads this clock.
    @Published private(set) var now = Date()
    @Published private(set) var secureInputActive = false
    /// Why the last lock didn't start (or was cut short).
    @Published var notice: LockNotice?
    @Published private(set) var hasPermission = AXIsProcessTrusted()

    @Published var autoUnlockEnabled: Bool {
        didSet { UserDefaults.standard.set(autoUnlockEnabled, forKey: Keys.autoUnlock) }
    }
    @Published var autoUnlockSeconds: Double {
        didSet { UserDefaults.standard.set(autoUnlockSeconds, forKey: Keys.seconds) }
    }
    /// Set by `ProtectionView` from `ThemeSettings` whenever the user's
    /// chosen color changes — `LockHUDView` runs in its own `NSPanel`
    /// outside the main window's environment, so this is how it still
    /// tracks the live accent instead of a fixed violet.
    @Published var accentColor: Color = Theme.spaceBright

    private enum Keys {
        static let autoUnlock = "protection.autoUnlock"
        static let seconds = "protection.autoUnlockSeconds"
    }

    private let keyboardTap = KeyboardTapController()
    private let mouseTap = MouseTapController()
    private let hotKey = EmergencyHotKey()
    private let screenDarken = ScreenDarkenController()
    private var hud: LockHUDController?
    private var ticker: Timer?
    private var endSetAt = Date()
    private var activity: NSObjectProtocol?
    private var recordedPermission: Bool?

    var isLocked: Bool { !active.isEmpty }

    var statusText: String {
        guard let lockedAt else { return "" }
        return LockCountdown.status(lockedAt: lockedAt, endsAt: endsAt, now: now)
    }

    var exitText: String { LockPlan.exitText(active, hasTimeLimit: endsAt != nil) }

    private init() {
        let defaults = UserDefaults.standard
        autoUnlockEnabled = defaults.object(forKey: Keys.autoUnlock) as? Bool ?? true
        autoUnlockSeconds = LockPlan.validSeconds(defaults.object(forKey: Keys.seconds) as? Double)

        // Nobody should come back to a Mac that ignores them at the login
        // screen: sleeping, switching user or locking the session unlocks.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.unlockAll() }
            }
        }
        // .deliverImmediately: by default these wait until Nebula is the app
        // in front.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(sessionLocked), name: Notification.Name("com.apple.screenIsLocked"),
            object: nil, suspensionBehavior: .deliverImmediately)
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermission() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHUD() }
        }
    }

    @objc private func sessionLocked() { unlockAll() }

    // MARK: Permission and widgets

    /// Keyboard and mouse locking both need a session `CGEventTap`, which
    /// needs Accessibility trust. Screen darkening is just a window — it
    /// never needs this, so a Tela-only lock works with zero permissions.
    func refreshPermission() {
        let granted = AXIsProcessTrusted()
        if granted != hasPermission { hasPermission = granted }
        if granted, notice == .missingPermission { notice = nil }
        // The lock widget can't check this itself.
        guard recordedPermission != granted else { return }
        recordedPermission = granted
        if SharedStore.accessibilityMissing() == granted {
            SharedStore.saveAccessibilityMissing(!granted)
            WidgetCenter.shared.reloadTimelines(ofKind: "nebula.lock")
        }
    }

    /// Shows macOS's own request, which also puts Nebula in the list in
    /// Ajustes.
    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        refreshPermission()
    }

    /// Called when the window opens: the widgets' links only work once the
    /// secret code exists, so redraw them when it is first created.
    func prepareWidgetLinks() {
        if SharedStore.createLinkCodeIfNeeded() { WidgetCenter.shared.reloadAllTimelines() }
        refreshPermission()
    }

    // MARK: Lock

    func lock(_ mode: LockMode) {
        refreshPermission()
        let adding = mode.components.subtracting(active)
        guard !adding.isEmpty else { return }
        let all = active.union(adding)
        let secureInput = SecureInput.isActive

        notice = LockPlan.refusal(adding: adding, hasPermission: hasPermission, secureInput: secureInput)
        guard notice == nil else { return }

        // The clock and the ways out are up before anything is blocked.
        let start = Date()
        now = start
        endSetAt = start
        endsAt = LockPlan.endDate(components: all, autoUnlock: autoUnlockEnabled, seconds: autoUnlockSeconds,
                                  secureInput: secureInput, current: endsAt, now: start)
        if lockedAt == nil { lockedAt = start }
        startTicking()
        let unlock: () -> Void = { [weak self] in self?.unlockAll() }
        hotKey.start(onPress: unlock)
        if hasPermission, all == [.screen] {
            // Optional here: the hot key and the dark window already listen.
            _ = keyboardTap.start(swallowingKeys: false, onEmergencyUnlock: unlock)
        }

        let failed = LockPlan.run(LockPlan.steps(active: active, adding: adding), start: { step in
            switch step {
            case .keyboard: return keyboardTap.start(swallowingKeys: true, onEmergencyUnlock: unlock)
            case .exitShortcut: return keyboardTap.start(swallowingKeys: false, onEmergencyUnlock: unlock)
            case .mouse: return mouseTap.start()
            case .screen:
                return screenDarken.show(content: { ScreenDarkenContentView(center: self) }, onUnlock: unlock)
            }
        }, undo: { unlockAll() })

        if let failed {
            notice = .failed(failed)
            return
        }
        active = all
        secureInputActive = secureInput
        updateHUD()
    }

    /// Safe to call at any moment, locked or not.
    func unlockAll() {
        mouseTap.stop()
        keyboardTap.stop()
        screenDarken.hide()
        hotKey.stop()
        ticker?.invalidate()
        ticker = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        hud?.hide()
        hud = nil
        guard isLocked || lockedAt != nil else { return }
        active = []
        lockedAt = nil
        endsAt = nil
        secureInputActive = false
    }

    // MARK: Clock

    private func startTicking() {
        guard ticker == nil else { return }
        // Keeps App Nap from slowing the clock while another app is in front.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: L("Bloqueio ativo"))
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // .common: also while a menu is open or a slider is being dragged.
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        guard isLocked else { return }
        now = Date()
        if LockCountdown.isOver(endsAt: endsAt, setAt: endSetAt, now: now) {
            unlockAll()
            return
        }
        guard keyboardTap.isActive || mouseTap.isActive else { return }
        // An event tap whose permission was taken away can freeze input.
        guard AXIsProcessTrusted() else {
            unlockAll()
            refreshPermission()
            notice = .permissionLost
            return
        }
        let secureInput = SecureInput.isActive
        // A password field showed up mid-lock and may hide the combo from us:
        // make sure time still gets the user out.
        if endsAt == nil, LockPlan.needsTimeLimit(active, secureInput: secureInput) {
            endSetAt = now
            endsAt = now.addingTimeInterval(LockPlan.validSeconds(autoUnlockSeconds))
        }
        if secureInput != secureInputActive {
            secureInputActive = secureInput
            updateHUD() // the panel is sized to its text
        }
    }

    /// With the screen dark, the dark windows carry the same information; the
    /// panel would only be hidden behind them.
    private func updateHUD() {
        hud?.hide()
        hud = nil
        guard isLocked, !active.contains(.screen) else { return }
        hud = LockHUDController(center: self)
        hud?.show()
    }
}
