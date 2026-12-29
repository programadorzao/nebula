import SwiftUI
import AppKit

/// Keeps the window's titlebar 100% standard/default (whatever the system
/// draws — no tinting, no transparency, no fullSizeContentView, no custom
/// toolbar). Every attempt at customizing that strip (transparent + tinted,
/// transparent + content-underneath, an empty toolbar item to force safe-area
/// reservation) caused a *different* layout bug each time: content escaping
/// above the window's real top edge, text overlapping the traffic lights,
/// or the reverse (nothing reserving space at all). None of those were
/// guesses that paid off, so this stops guessing: the titlebar looks like
/// an ordinary macOS titlebar, which is reliable precisely because it's the
/// one part of this nobody has to hand-tune.
///
/// The one thing this keeps is `isOpaque = false` — required for
/// `DesktopVibrancyView`'s real desktop vibrancy in the *content* area
/// (below the titlebar, which is unambiguous, ordinary window layout).
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            // titleVisibility is deliberately left at its default (.visible)
            // now: each channel sets its own navigationTitle (channelToolbar
            // in Theme.swift), which the system draws in this exact spot —
            // hiding it would just leave the toolbar blank again.
            //
            // The large empty strip above every channel's own header (same
            // height as the gap above "Início" in the sidebar) is the system
            // reserving room for a big toolbar title we never show (no
            // `.navigationTitle` exists anywhere). `.unifiedCompact` is a
            // plain, documented AppKit toolbar style — unlike
            // titlebarAppearsTransparent/fullSizeContentView, it only picks a
            // shorter built-in toolbar height, it doesn't change how content
            // is laid out or require fighting SwiftUI for control of it.
            window.toolbarStyle = .unifiedCompact
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    /// Attach once, anywhere in the window's view tree (it only needs to
    /// find the hosting NSWindow once).
    func transparentTitlebar() -> some View {
        background(WindowConfigurator().frame(width: 0, height: 0))
    }
}
