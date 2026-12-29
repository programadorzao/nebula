import SwiftUI
import AppKit

/// Nebula's own visual identity: a deep-to-bright violet, used consistently
/// across the whole app (sidebar, buttons, badges, Home hero, Discover) in
/// place of the system default blue.
enum Theme {
    /// The violet palette — same tones used in the Discover "galaxy" view,
    /// now the app's main identity everywhere, not just that one screen.
    static let spaceDeep = Color(hex: 0x2B0E6D)
    static let spaceBright = Color(hex: 0x7724FD)
    static let spaceLight = Color(hex: 0xB2A5FF)

    static let spaceGradient = LinearGradient(
        colors: [spaceDeep, spaceBright],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let accentStart = spaceDeep
    static let accentEnd = spaceBright
    static let accent = spaceBright
    static let gradient = spaceGradient

    static let cardCorner: CGFloat = 14
    static let controlCorner: CGFloat = 10
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// This color with its HSB brightness shifted by `delta` (clamped to
    /// 0...1), hue/saturation kept — the simplest way to get a lighter or
    /// darker shade of whatever color the user picked in Configurações,
    /// instead of a second fixed color that doesn't relate to it at all.
    func shifted(brightness delta: Double) -> Color {
        let ns = NSColor(self).usingColorSpace(.deviceRGB) ?? NSColor(self)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let newB = min(1, max(0, b + delta))
        return Color(hue: Double(h), saturation: Double(s), brightness: Double(newB), opacity: Double(a))
    }

    /// WCAG relative luminance (0 = black, 1 = white).
    var luminance: Double {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(self)
        func lin(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(ns.redComponent) + 0.7152 * lin(ns.greenComponent) + 0.0722 * lin(ns.blueComponent)
    }

    /// WCAG contrast ratio, 1...21.
    func contrast(with other: Color) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This color, moved step by step away from `other` until the contrast
    /// reaches `minimum`. Unchanged when it is already enough.
    func adjusted(for other: Color, minimum: Double) -> Color {
        let target: NSColor = other.luminance > 0.3 ? .black : .white
        let own = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(self)
        for step in 0...20 {
            guard let mixed = own.blended(withFraction: Double(step) / 20, of: target) else { break }
            if Color(nsColor: mixed).contrast(with: other) >= minimum { return Color(nsColor: mixed) }
        }
        return Color(nsColor: target)
    }

    /// Text/icon color that stays readable on top of this fill: white on
    /// dark/saturated fills, near-black on light ones (yellow, lime, salmon…
    /// which a light accent like orange or pink turns into).
    var readableForeground: Color {
        luminance > 0.25 ? Color.black.opacity(0.82) : .white
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// Puts a channel's title/subtitle and trailing actions into the window's
/// own native toolbar instead of a second, duplicate header drawn in the
/// page content below it — the same place Finder/Mail/Notes put theirs, so
/// the toolbar's already-reserved height carries real content instead of
/// sitting empty above each screen's own title (which is what "a useless
/// empty strip above every screen" turned out to be).
///
/// The title goes through real `navigationTitle`/`navigationSubtitle`, not a
/// custom view in a `.principal` `ToolbarItem` — macOS 26 wraps a custom
/// toolbar view in its own glass "pill" background automatically, which read
/// as an odd floating button around plain title text. The system's own
/// title rendering doesn't get that treatment. This used to conflict with
/// `titleVisibility = .hidden` (TransparentTitlebar.swift) because that was
/// hiding a system title that duplicated each channel's own in-content
/// header; now that the header is gone, there's nothing left to duplicate,
/// so that override is gone too.
extension View {
    func channelToolbar<Trailing: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        navigationTitle(title)
            .navigationSubtitle(subtitle ?? "")
            .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                trailing()
            }
        }
    }

    func channelToolbar(title: String, subtitle: String? = nil) -> some View {
        channelToolbar(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A small rounded icon badge, used in the sidebar and on Home cards so every
/// channel has a consistent, colorful visual anchor. Adds a soft top-left
/// highlight over the gradient fill for a glossy, slightly-3D feel instead of
/// a flat tinted square.
struct IconBadge: View {
    @EnvironmentObject private var theme: ThemeSettings
    let systemImage: String
    var size: CGFloat = 26
    /// nil picks up the user's chosen accent color from Configurações/Tema, live.
    var tint: Color?

    var body: some View {
        let effectiveTint = tint ?? theme.accentColor
        let corner = size * 0.28
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [effectiveTint.opacity(0.85), theme.accentDeep],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                // Glossy highlight: a soft bright ellipse in the top-left,
                // fading out — the same trick that makes an icon read as a
                // glass/glossy bubble instead of a flat color chip.
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [.white.opacity(0.55), .white.opacity(0)],
                            center: .init(x: 0.3, y: 0.22),
                            startRadius: 0,
                            endRadius: size * 0.75
                        )
                    )
            }
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            }
            .frame(width: size, height: size)
    }
}

/// A big glossy circular "orb" icon — the glass-bubble look used for a
/// channel's hero (Home, Discover's empty state) instead of the small square
/// IconBadge. Radial violet fill, a bright top-left highlight, a soft ring,
/// and an outer glow so it reads as a lit sphere rather than a flat disc.
struct GlossyOrb: View {
    @EnvironmentObject private var theme: ThemeSettings
    let systemImage: String
    var size: CGFloat = 96

    var body: some View {
        let accent = theme.accentColor
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [theme.accentLight, accent, theme.accentDeep],
                        center: .init(x: 0.35, y: 0.3),
                        startRadius: 1,
                        endRadius: size * 0.75
                    )
                )
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white.opacity(0.65), .white.opacity(0)],
                        center: .init(x: 0.32, y: 0.26),
                        startRadius: 0,
                        endRadius: size * 0.42
                    )
                )
            Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1.5)
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        }
        .frame(width: size, height: size)
        .shadow(color: accent.opacity(0.55), radius: size * 0.22, y: size * 0.08)
    }
}
