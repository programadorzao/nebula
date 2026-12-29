import SwiftUI
import AppKit
import WidgetKit

enum ColorSchemeOption: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return L("Escuro")
        case .light: return L("Claro")
        case .system: return L("Igual ao sistema")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

/// Every visually-tunable knob in the app, live and persisted — the "ajustar
/// de forma livre" settings tab reads and writes these directly, and
/// everything that renders with them (App tint, AmbientBackground, the main
/// glass backdrop, icon badges) is an `@EnvironmentObject` away from picking
/// up a change immediately, no relaunch needed.
///
/// Backed by plain `@Published` + manual UserDefaults persistence rather than
/// `@AppStorage`, because `@AppStorage` only participates in SwiftUI's
/// dependency tracking when declared directly on a View — inside an
/// `ObservableObject` it would read/write correctly but never trigger a
/// re-render.
@MainActor
final class ThemeSettings: ObservableObject {
    @Published var accentColor: Color { didSet { persist(accentColor, forKey: Keys.accent); shareAccentWithWidgets() } }
    @Published var colorSchemeOption: ColorSchemeOption { didSet { UserDefaults.standard.set(colorSchemeOption.rawValue, forKey: Keys.scheme) } }

    /// Whether the main content area gets its own translucent glass backdrop
    /// (beyond the ambient blurred background and the small floating
    /// controls that already use real Liquid Glass).
    @Published var glassOnBackground: Bool { didSet { UserDefaults.standard.set(glassOnBackground, forKey: Keys.glassOn) } }
    /// 0...1 — how strongly that backdrop is tinted.
    @Published var glassIntensity: Double { didSet { UserDefaults.standard.set(glassIntensity, forKey: Keys.glassIntensity) } }
    /// 0...1 — how strong/visible the blurred ambient blobs are.
    @Published var ambientIntensity: Double { didSet { UserDefaults.standard.set(ambientIntensity, forKey: Keys.ambient) } }
    /// Real macOS window vibrancy (NSVisualEffectView, blendingMode:
    /// .behindWindow) — lets whatever is actually behind the window (desktop,
    /// other windows) show through, blurred, the way system widgets do. Off
    /// by default is NOT the default: it's on, since that's the real "glass"
    /// look that was asked for, but some people won't want their desktop
    /// peeking through an app window, so it's a toggle, not a given.
    @Published var desktopVibrancy: Bool { didSet { UserDefaults.standard.set(desktopVibrancy, forKey: Keys.desktopVibrancy) } }
    /// 0 (opaco) ... 1 (quase totalmente transparente) — direct, uncapped
    /// control over the base violet layer's opacity, independent of the blob
    /// intensity slider. The earlier version derived this from
    /// `ambientIntensity` with a hard 35% opacity floor, which meant the
    /// background could never get properly see-through. This replaces that.
    @Published var backgroundTransparency: Double { didSet { UserDefaults.standard.set(backgroundTransparency, forKey: Keys.transparency) } }

    /// The single source for every "lighter/darker version of the app's own
    /// color" used around the app — orbs, gradients, glass tints. Before
    /// this, those all read the fixed `Theme.spaceLight/spaceBright/
    /// spaceDeep` trio directly, which is why picking a new color in
    /// Configurações left half the app still violet: every view has to pull
    /// its violet-family colors from *here*, not from a Theme constant, or
    /// it silently won't track a color change again.
    var accentLight: Color { accentColor.shifted(brightness: 0.32) }
    var accentDeep: Color { accentColor.shifted(brightness: -0.45) }
    var accentGradient: LinearGradient {
        LinearGradient(colors: [accentDeep, accentColor], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// For the hero blocks, whose text is always white: a light accent
    /// (amber, pink) is darkened just enough for the text to stay readable.
    var heroGradient: LinearGradient {
        LinearGradient(colors: [accentDeep.adjusted(for: .white, minimum: 6), accentColor.adjusted(for: .white, minimum: 3.4)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    var heroButtonText: Color { accentColor.adjusted(for: .white, minimum: 4.5) }

    /// The accent for small text and thin icons on a card. Same hue, moved
    /// towards white (or black, in the light theme) only when the chosen
    /// color can't be read there.
    var accentText: Color {
        let accent = accentColor, hue = accentHSB.hue, tint = tintAmount
        return Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(accent.adjusted(for: Self.surface(.card, hue: hue, tint: tint, dark: appearance.isDark), minimum: 4.5))
        })
    }

    /// Same reasoning as above, for card/panel backgrounds and sticky section
    /// headers: built from the chosen accent's hue, never fixed. Each has a
    /// dark and a light version, picked by the window's appearance.
    var surfaceDark: Color { surfaceColor(.window) }
    var surfaceCard: Color { surfaceColor(.card) }
    var surfaceCardHover: Color { surfaceColor(.cardHover) }

    enum Surface { case window, card, cardHover }

    private func surfaceColor(_ surface: Surface) -> Color {
        let hue = accentHSB.hue, tint = tintAmount
        return Color(nsColor: NSColor(name: nil) { NSColor(Self.surface(surface, hue: hue, tint: tint, dark: $0.isDark)) })
    }

    static func surface(_ surface: Surface, hue: Double, tint: Double, dark: Bool) -> Color {
        let (saturation, brightness): (Double, Double)
        switch (surface, dark) {
        case (.window, true): (saturation, brightness) = (0.6, 0.13)
        case (.card, true): (saturation, brightness) = (0.55, 0.2)
        case (.cardHover, true): (saturation, brightness) = (0.5, 0.28)
        case (.window, false): (saturation, brightness) = (0.06, 0.95)
        case (.card, false): (saturation, brightness) = (0.015, 1)
        case (.cardHover, false): (saturation, brightness) = (0.08, 0.95)
        }
        return Color(hue: hue, saturation: saturation * tint, brightness: brightness)
    }

    private var accentHSB: (hue: Double, saturation: Double) {
        let ns = NSColor(accentColor).usingColorSpace(.deviceRGB) ?? NSColor(accentColor)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (Double(h), Double(s))
    }

    /// Gray and white have no hue (it reads as 0, red): without this a gray
    /// accent turned every card dark red.
    private var tintAmount: Double { min(1, accentHSB.saturation / 0.35) }

    private enum Keys {
        static let accent = "theme.accentColor"
        static let scheme = "theme.colorScheme"
        static let glassOn = "theme.glassOnBackground"
        static let glassIntensity = "theme.glassIntensity"
        static let ambient = "theme.ambientIntensity"
        static let desktopVibrancy = "theme.desktopVibrancy"
        static let transparency = "theme.backgroundTransparency"
    }

    init() {
        let d = UserDefaults.standard
        accentColor = Self.loadColor(forKey: Keys.accent) ?? Theme.spaceBright
        colorSchemeOption = ColorSchemeOption(rawValue: d.string(forKey: Keys.scheme) ?? "") ?? .dark
        glassOnBackground = d.object(forKey: Keys.glassOn) as? Bool ?? true
        glassIntensity = d.object(forKey: Keys.glassIntensity) as? Double ?? 0.0
        ambientIntensity = d.object(forKey: Keys.ambient) as? Double ?? 0.65
        desktopVibrancy = d.object(forKey: Keys.desktopVibrancy) as? Bool ?? true
        backgroundTransparency = d.object(forKey: Keys.transparency) as? Double ?? 0.56
        shareAccentWithWidgets()
    }

    func resetToDefaults() {
        accentColor = Theme.spaceBright
        colorSchemeOption = .dark
        glassOnBackground = true
        glassIntensity = 0.0
        ambientIntensity = 0.65
        desktopVibrancy = true
        backgroundTransparency = 0.56
    }

    // MARK: - Color <-> UserDefaults

    /// Widgets live in a separate sandboxed process; they follow the theme
    /// only if the accent is mirrored into the shared App Group.
    private func shareAccentWithWidgets() {
        let c = Self.rgba(of: accentColor)
        SharedStore.saveAccent([c.0, c.1, c.2, c.3])
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persist(_ color: Color, forKey key: String) {
        let components = Self.rgba(of: color)
        UserDefaults.standard.set([components.0, components.1, components.2, components.3], forKey: key)
    }

    private static func loadColor(forKey key: String) -> Color? {
        guard let parts = UserDefaults.standard.array(forKey: key) as? [Double], parts.count == 4 else { return nil }
        return Color(red: parts[0], green: parts[1], blue: parts[2], opacity: parts[3])
    }

    private static func rgba(of color: Color) -> (Double, Double, Double, Double) {
        let ns = NSColor(color).usingColorSpace(.deviceRGB) ?? NSColor(color)
        return (Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent), Double(ns.alphaComponent))
    }
}
