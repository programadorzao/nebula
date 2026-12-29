import AppKit
import CoreGraphics

/// "Só a tela externa": blacks out the MacBook's own screen while an
/// external one keeps working.
///
/// There's no public API to switch the built-in panel off, so this does two
/// things that together look like "off": the backlight goes to zero through
/// DisplayServices (a private framework — looked up at runtime, so if a
/// future macOS removes it we just skip that half), and a black window
/// covers that screen so nothing shows even if some light is left.
///
/// The previous brightness is also saved to disk: if the Nebula crashes
/// while the screen is dark, the next launch puts it back.
@MainActor
final class BuiltInDisplay {
    static let shared = BuiltInDisplay()

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let getBrightness: GetBrightness?
    private let setBrightness: SetBrightness?
    private var overlay: NSWindow?
    private static let savedKey = "awake.savedBuiltInBrightness"

    /// Who wants the screen dark. It comes back when nobody does, so the
    /// lid never undoes what a session asked for, nor the other way around.
    enum Holder: Hashable {
        /// "Manter acordado" with "Só a externa".
        case session
        /// "Tampa mágica".
        case lid
    }

    private var holders: Set<Holder> = []
    private(set) var isBlackedOut = false

    /// Two clicks or Esc on the black screen: the way back when nothing else
    /// is at hand. Only those holding the screen dark are asked to let go.
    var onExitRequest: [Holder: () -> Void] = [:]

    private init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        getBrightness = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
            .map { unsafeBitCast($0, to: GetBrightness.self) }
        setBrightness = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
            .map { unsafeBitCast($0, to: SetBrightness.self) }
        restoreLeftoverBrightness()

        // A Nebula window that shows up on the dark screen later on (out of
        // the Dock, or leaving full screen) would be lost under the cover.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveWindowsAway() }
            }
        }
    }

    // MARK: Which screens are there

    private static func activeDisplays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static var builtInID: CGDirectDisplayID? {
        activeDisplays().first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// Only makes sense with the lid open *and* another screen to look at —
    /// blacking out the only screen would leave the Mac unusable.
    static var canBlackOut: Bool {
        let displays = activeDisplays()
        return displays.contains { CGDisplayIsBuiltin($0) != 0 } && displays.contains { CGDisplayIsBuiltin($0) == 0 }
    }

    // MARK: On / off

    func blackOut(for holder: Holder) {
        guard Self.canBlackOut, let id = Self.builtInID else { return }
        holders.insert(holder)
        if isBlackedOut {
            moveWindowsAway()
        } else {
            var current: Float = 0
            if let getBrightness, getBrightness(id, &current) == 0, current > 0.01 {
                UserDefaults.standard.set(current, forKey: Self.savedKey)
            }
            isBlackedOut = true
            moveWindowsAway()
            _ = setBrightness?(id, 0)
        }
        showOverlay(on: id)
    }

    func restore(for holder: Holder) {
        holders.remove(holder)
        if holders.isEmpty { restore() }
    }

    /// Whoever is holding it: for when the app is quitting.
    func restoreForEveryone() {
        holders = []
        restore()
    }

    private func restore() {
        overlay?.orderOut(nil)
        overlay = nil
        if isBlackedOut { restoreLeftoverBrightness() }
        isBlackedOut = false
    }

    // MARK: Nebula's own windows

    /// Off the screen that goes dark, or the button that brings it back
    /// would be under the cover.
    private func moveWindowsAway() {
        guard isBlackedOut, let id = Self.builtInID, let dark = Self.screen(id),
              let target = NSScreen.screens.first(where: { $0 != dark }) else { return }
        // Only ordinary windows: the lock's own covers belong where they are.
        for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled)
            && window.sheetParent == nil && window.screen == dark {
            if window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)   // moved when it finishes leaving
            } else {
                window.setFrame(Self.relocated(window.frame, from: dark.visibleFrame, to: target.visibleFrame), display: true)
            }
        }
    }

    /// Same relative place on the other screen, shrunk only if it doesn't fit.
    nonisolated static func relocated(_ frame: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
        let width = min(frame.width, new.width), height = min(frame.height, new.height)
        func place(_ origin: CGFloat, _ size: CGFloat, _ oldMin: CGFloat, _ oldSize: CGFloat, _ newMin: CGFloat, _ newSize: CGFloat, _ fitted: CGFloat) -> CGFloat {
            let slack = oldSize - size
            let fraction = slack > 0 ? min(1, max(0, (origin - oldMin) / slack)) : 0.5
            return newMin + (newSize - fitted) * fraction
        }
        return CGRect(x: place(frame.minX, frame.width, old.minX, old.width, new.minX, new.width, width),
                      y: place(frame.minY, frame.height, old.minY, old.height, new.minY, new.height, height),
                      width: width, height: height)
    }

    /// A screen something can be shown on: never the one that is dark.
    var litScreen: NSScreen? {
        let dark = isBlackedOut ? Self.builtInID.flatMap(Self.screen) : nil
        if let main = NSScreen.main, main != dark { return main }
        return NSScreen.screens.first { $0 != dark }
    }

    private static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    private func restoreLeftoverBrightness() {
        guard let saved = UserDefaults.standard.object(forKey: Self.savedKey) as? Float else { return }
        if let id = Self.builtInID ?? Self.onlineBuiltInID() {
            _ = setBrightness?(id, saved)
        }
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
    }

    private static func onlineBuiltInID() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private func showOverlay(on id: CGDirectDisplayID) {
        guard let screen = Self.screen(id) else { return }

        let window = overlay ?? {
            let w = BlackoutWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.backgroundColor = .black
            w.isOpaque = true
            w.hasShadow = false
            w.level = .screenSaver
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            let view = BlackoutView()
            view.onExit = { [weak self] in
                guard let self else { return }
                for holder in self.holders { self.onExitRequest[holder]?() }
            }
            w.contentView = view
            w.makeFirstResponder(view)
            return w
        }()
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        overlay = window
    }
}

/// Borderless windows refuse the keyboard by default, and Esc needs it.
private final class BlackoutWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class BlackoutView: NSView {
    var onExit: () -> Void = {}

    override var acceptsFirstResponder: Bool { true }
    /// So the first click counts even with another app in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { exit() } else { window?.makeKey() }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { exit() }   // Esc
    }

    /// Next turn of the run loop: this closes the window the event is in.
    private func exit() {
        DispatchQueue.main.async { [onExit] in onExit() }
    }
}
