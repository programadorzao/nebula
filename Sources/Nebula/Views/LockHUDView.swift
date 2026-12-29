import SwiftUI
import AppKit

/// The floating, always-on-top indicator shown system-wide while anything is
/// locked — so there's a visible "it's locked" even if Nebula's own window
/// is elsewhere or hidden. A separate NSPanel, not a Nebula window, since it
/// has to float above everything and survive the main window being closed.
///
/// Only used while the screen isn't dark: the dark windows show the same
/// information themselves. The "Desbloquear" button is left out when the
/// mouse is blocked, since no click could reach it.
@MainActor
final class LockHUDController {
    private weak var center: ProtectionCenter?
    private var panel: NSPanel?

    init(center: ProtectionCenter) {
        self.center = center
    }

    func show() {
        guard let center else { return }
        let hosting = ClickThroughHostingView(rootView: LockHUDView(center: center))
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)

        let panel = NSPanel(
            contentRect: hosting.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver // above full-screen apps and other panels
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = hosting

        if let screenFrame = NSScreen.main?.frame {
            let origin = NSPoint(x: screenFrame.midX - size.width / 2, y: screenFrame.midY - size.height / 2)
            panel.setFrameOrigin(origin)
        }

        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Renders in its own `NSPanel`, outside Nebula's main window hierarchy, so
/// it never receives the `.environmentObject(themeSettings)` injected at the
/// app root — `center.accentColor` (set by `ProtectionView` whenever the
/// chosen color changes, see `ProtectionCenter`) is how it still picks up
/// the user's live color instead of a fixed violet that stopped matching
/// whatever was picked in Configurações.
struct LockHUDView: View {
    @ObservedObject var center: ProtectionCenter

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [center.accentColor.shifted(brightness: 0.32), center.accentColor, center.accentColor.shifted(brightness: -0.45)],
                            center: .init(x: 0.35, y: 0.3),
                            startRadius: 1,
                            endRadius: 54
                        )
                    )
                Image(systemName: "lock.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 72, height: 72)
            .shadow(color: center.accentColor.opacity(0.5), radius: 16, y: 6)

            Text(LockPlan.title(center.active)).font(.title3.bold())
            Text(center.statusText).font(.title3.monospacedDigit())
            Text(center.exitText)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            if center.secureInputActive {
                Text(LockPlan.secureInputWarning)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if LockPlan.offersButton(center.active) {
                Button { center.unlockAll() } label: {
                    Text(L("Desbloquear")).foregroundStyle(.black.opacity(0.85))
                }
                .buttonStyle(.glassProminent)
                .tint(.white)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 340)
        // A dark base under the glass: white text stays readable over any
        // wallpaper and any accent color.
        .background(.black.opacity(0.55), in: .rect(cornerRadius: Theme.cardCorner))
        .glassEffect(.regular.tint(center.accentColor.shifted(brightness: -0.6).opacity(0.85)), in: .rect(cornerRadius: Theme.cardCorner))
    }
}
