import SwiftUI
import AppKit

/// The real macOS window-vibrancy material — an `NSVisualEffectView` with
/// `blendingMode = .behindWindow`, which samples whatever is actually behind
/// the window on screen (the desktop, other windows) and blurs/darkens it
/// live, the same mechanism Notification Center widgets, Control Center and
/// Terminal use. This is different from (and sits *under*) `AmbientBackground`
/// and the in-content `glassEffect()` calls, which only ever sample what
/// Nebula itself draws inside its own window — neither of those can reveal
/// the real desktop, because nothing in SwiftUI reaches outside the window.
/// Requires the hosting window to be non-opaque with a clear backgroundColor
/// (set by `transparentTitlebar()`), otherwise this renders but shows nothing.
struct DesktopVibrancyView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}
