import Cocoa
import SwiftUI

/// Darkens every connected display with a plain black, borderless window —
/// not sleep, not the lock screen, not a password prompt, just a black
/// surface so a screen can be wiped without seeing (or touching) whatever
/// was on it. No Accessibility permission needed: this is an ordinary
/// window, not an event tap.
@MainActor
final class ScreenDarkenController {
    private var windows: [NSWindow] = []
    private var makeContent: (() -> NSView)?
    private var onUnlock: (() -> Void)?
    private var keyMonitor: Any?
    private var screenObserver: NSObjectProtocol?

    /// Not "has windows": with every display unplugged for a moment there are
    /// none, and it still has to cover the next one that shows up.
    var isActive: Bool { makeContent != nil }

    func show<Content: View>(content: @escaping () -> Content, onUnlock: @escaping () -> Void) -> Bool {
        guard !isActive else { return true }
        guard !NSScreen.screens.isEmpty else { return false }
        makeContent = { ClickThroughHostingView(rootView: AnyView(content())) }
        self.onUnlock = onUnlock

        // The dark windows take the keyboard, so Esc and the emergency combo
        // work here even without the Accessibility permission.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let plainEsc = Int64(event.keyCode) == EmergencyCombo.keyCode
                && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            if plainEsc || EmergencyCombo.matches(keyCode: event.keyCode, modifiers: event.modifierFlags) {
                DispatchQueue.main.async { self.onUnlock?() }
                return nil
            }
            // Other keys would only beep; ⌘ shortcuts (like ⌘Q) still work.
            return event.window is DarkWindow && !event.modifierFlags.contains(.command) ? nil : event
        }
        // Displays plugged in (or rearranged) while dark get covered too.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.coverAllScreens() }
        }

        NSApp.activate()
        coverAllScreens()
        return true
    }

    func hide() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        keyMonitor = nil
        screenObserver = nil
        makeContent = nil
        onUnlock = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    private func coverAllScreens() {
        guard let makeContent else { return }
        let old = windows
        windows = NSScreen.screens.map { screen in
            let window = DarkWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.ignoresMouseEvents = false
            window.contentView = makeContent()
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        windows.first?.makeKey()
        // Only after the new ones are up, so nothing flashes through.
        old.forEach { $0.orderOut(nil) }
    }
}

/// Borderless windows refuse the keyboard by default.
private final class DarkWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// The first click counts even when Nebula isn't the app in front.
final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A black field with the time and the way out at the bottom: small, so the
/// screen stays dark for cleaning, but bright enough to read.
struct ScreenDarkenContentView: View {
    @ObservedObject var center: ProtectionCenter

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                Text(center.statusText)
                    .font(.title3.weight(.semibold).monospacedDigit())
                Text(center.exitText).font(.callout)
                if center.secureInputActive {
                    Text(LockPlan.secureInputWarning).font(.caption)
                }
                if LockPlan.offersButton(center.active) {
                    Button { center.unlockAll() } label: {
                        Label(L("Desbloquear"), systemImage: "lock.open.fill")
                            .font(.callout.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.white.opacity(0.75))
            .multilineTextAlignment(.center)
            .padding(40)
        }
    }
}
