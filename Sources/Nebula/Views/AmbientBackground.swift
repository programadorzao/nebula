import SwiftUI

/// A few soft, blurred color blobs behind the whole window. On their own
/// they're barely a gradient — their job is to give the Liquid Glass panels
/// in front of them (sidebar, cards, hero) something colorful and alive to
/// refract, the way glass over a blurred photo does in the reference look.
/// The accent color and overall intensity come from the user's own
/// Configurações/Tema settings, live.
struct AmbientBackground: View {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var scheme

    private var intensity: Double { theme.ambientIntensity }
    private var accent: Color { theme.accentColor }

    /// Direct, uncapped: 1 (fully opaque violet) down to 0 (nearly pure
    /// desktop vibrancy, barely any wash). No floor — if the person drags
    /// this all the way, they get exactly that.
    private var baseOpacity: Double {
        theme.desktopVibrancy ? (1 - theme.backgroundTransparency) : 1.0
    }

    /// The blobs have their own slider, so they never vanish just because the
    /// base layer is see-through. Lighter in the light theme, where the same
    /// strength would be a stain.
    private var blobStrength: Double {
        intensity * max(baseOpacity, 0.4) * (scheme == .dark ? 1 : 0.4)
    }

    var body: some View {
        ZStack {
            theme.surfaceDark.opacity(baseOpacity)

            Circle()
                .fill(accent.opacity(0.55 * blobStrength))
                .frame(width: 520, height: 520)
                .blur(radius: 140)
                .offset(x: -260, y: -220)

            Circle()
                .fill(theme.accentLight.opacity(0.35 * blobStrength))
                .frame(width: 420, height: 420)
                .blur(radius: 130)
                .offset(x: 320, y: -160)

            Circle()
                .fill((scheme == .dark ? theme.accentDeep : accent).opacity(0.9 * blobStrength))
                .frame(width: 600, height: 600)
                .blur(radius: 150)
                .offset(x: 120, y: 320)
        }
        .animation(.easeInOut(duration: 0.3), value: intensity)
        .animation(.easeInOut(duration: 0.3), value: accent)
        .animation(.easeInOut(duration: 0.2), value: baseOpacity)
    }
}
