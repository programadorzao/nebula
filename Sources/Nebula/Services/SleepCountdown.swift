import SwiftUI
import IOKit.pwr_mgt

/// The minute before "dormir o Mac": a small panel above everything, because
/// the Nebula's window may be closed or behind others, with a way out.
@MainActor
final class SleepCountdown {
    enum Step: Equatable { case wait, sleep, missed }

    nonisolated static let seconds: TimeInterval = 60

    private var sleepsAt: Date?
    private var timer: Timer?
    private var panel: NSPanel?
    private var assertionID: IOPMAssertionID = 0

    /// The Mac may have slept in the middle of the countdown. Then it already
    /// did what was asked, and must not sleep again on whoever woke it.
    nonisolated static func step(sleepsAt: Date, now: Date) -> Step {
        if now < sleepsAt { return .wait }
        return now.timeIntervalSince(sleepsAt) < 5 ? .sleep : .missed
    }

    func start(reason: String, keepsDisplayOn: Bool) {
        cancel()
        let end = Date().addingTimeInterval(Self.seconds)
        sleepsAt = end
        // The session is over, but nothing should sleep before the minute is
        // up, or there would be no time to cancel.
        let type = (keepsDisplayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        if IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                       "Nebula: contagem para dormir" as CFString, &assertionID) != kIOReturnSuccess { assertionID = 0 }
        show(reason: reason, until: end)
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        sleepsAt = nil
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        if assertionID != 0 { IOPMAssertionRelease(assertionID) }
        assertionID = 0
    }

    private func tick() {
        guard let sleepsAt else { return }
        switch Self.step(sleepsAt: sleepsAt, now: Date()) {
        case .wait: break
        case .missed: cancel()
        case .sleep:
            cancel()
            Task.detached { ShellRunner.run("/usr/bin/pmset", ["sleepnow"]) }
        }
    }

    private func show(reason: String, until end: Date) {
        let hosting = ClickThroughHostingView(rootView: SleepCountdownView(reason: reason, end: end) { [weak self] in self?.cancel() })
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        let panel = NSPanel(contentRect: hosting.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = hosting
        if let frame = BuiltInDisplay.shared.litScreen?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - hosting.frame.width / 2, y: frame.midY - hosting.frame.height / 2))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

private struct SleepCountdownView: View {
    let reason: String
    let end: Date
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "moon.zzz.fill").font(.system(size: 30, weight: .semibold))
            Text(reason).font(.callout)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(L("O Mac vai dormir em \(max(0, Int(end.timeIntervalSince(context.date).rounded(.up)))) s"))
                    .font(.title3.bold().monospacedDigit())
            }
            Button(action: onCancel) {
                Text(L("Não dormir")).foregroundStyle(.black.opacity(0.85))
            }
            .buttonStyle(.glassProminent)
            .tint(.white)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 340)
        // Same look as the lock's panel.
        .background(.black.opacity(0.55), in: .rect(cornerRadius: Theme.cardCorner))
        .glassEffect(.regular.tint(Theme.accentStart.opacity(0.85)), in: .rect(cornerRadius: Theme.cardCorner))
    }
}
