import SwiftUI

// The pieces every screen is built from. A screen that needs a card, a hero,
// a usage bar or an empty state takes it from here, so they all look alike
// and a change of style happens in one place.

// MARK: - Page

/// The scrolling column of a screen: one width and one spacing everywhere.
struct ChannelPage<Content: View>: View {
    var spacing: CGFloat = 18
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .frame(maxWidth: 980, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
        }
    }
}

struct SectionTitle: View {
    let text: String
    let info: InfoText?
    init(_ text: String, info: InfoText? = nil) {
        self.text = text
        self.info = info
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let info { InfoButton(info: info) }
        }
    }
}

// MARK: - Cards

/// The background of a card: the theme's surface, a faint light from above
/// and a hairline edge that separates it from the wash behind the window.
struct CardSurface: View {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var scheme
    var highlighted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
        shape
            .fill(highlighted ? theme.surfaceCardHover : theme.surfaceCard)
            .overlay {
                shape.fill(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.05 : 0), .clear], startPoint: .top, endPoint: .center))
            }
            .overlay {
                shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.09 : 0.1), lineWidth: 1)
            }
    }
}

extension View {
    func nebulaCard(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CardSurface())
    }

    /// The strip at the bottom of a list, with the total and the action.
    func actionBar() -> some View { modifier(ActionBar()) }

    /// The bar over a group of rows that stays put while they scroll.
    /// Opaque: rows pass right under it.
    func pinnedHeader() -> some View { modifier(PinnedHeader()) }
}

struct ActionBar: ViewModifier {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var scheme

    /// `--render` can't draw glass, and one glass strip blanks the whole picture.
    static var flat = false

    func body(content: Content) -> some View {
        let tint = scheme == .dark ? theme.accentDeep.opacity(0.45) : theme.accentColor.opacity(0.1)
        let padded = content.padding(.horizontal, 20).padding(.vertical, 14)
        if Self.flat {
            padded.background(tint)
        } else {
            padded.glassEffect(.regular.tint(tint), in: .rect)
        }
    }
}

private struct PinnedHeader: ViewModifier {
    @EnvironmentObject private var theme: ThemeSettings

    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surfaceCard)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
            .accessibilityAddTraits(.isHeader)
    }
}

/// A card that is a button: lifts a little under the pointer.
struct CardButtonStyle: ButtonStyle {
    var padding: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        CardButtonBody(configuration: configuration, padding: padding)
    }

    private struct CardButtonBody: View {
        let configuration: Configuration
        let padding: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .padding(padding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(CardSurface(highlighted: isHovering && isEnabled))
                .contentShape(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
                .opacity(isEnabled ? 1 : 0.55)
                .animation(.easeOut(duration: 0.15), value: isHovering)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { isHovering = $0 }
        }
    }
}

/// Something the user should know, inside the page and not in an alert.
struct NoticeCard<Actions: View>: View {
    let systemImage: String
    var tint: Color = .orange
    let title: String
    var detail: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.title3).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(detail == nil ? .regular : .semibold))
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            actions
        }
        .nebulaCard(padding: 14)
    }
}

extension NoticeCard where Actions == EmptyView {
    init(systemImage: String, tint: Color = .orange, title: String, detail: String? = nil) {
        self.init(systemImage: systemImage, tint: tint, title: title, detail: detail) { EmptyView() }
    }
}

// MARK: - Hero

/// The one strong block at the top of a screen: what is going on right now.
/// Always white on the accent, in both themes.
struct HeroCard<Icon: View, Trailing: View>: View {
    let eyebrow: String
    /// A `Text`, so it can also be a running countdown.
    let title: Text
    let details: [String]
    var info: InfoText?
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 20) {
            icon
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(eyebrow.uppercased())
                        .font(.caption.weight(.semibold))
                        .tracking(1.4)
                        .foregroundStyle(.white.opacity(0.75))
                    if let info { InfoButton(info: info, color: .white.opacity(0.75)) }
                }
                title
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                ForEach(details, id: \.self) {
                    Text($0).font(.callout).foregroundStyle(.white.opacity(0.88))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            trailing
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NebulaBackdrop())
    }
}

extension HeroCard {
    init(eyebrow: String, title: String, details: [String], info: InfoText? = nil, @ViewBuilder icon: () -> Icon, @ViewBuilder trailing: () -> Trailing) {
        self.init(eyebrow: eyebrow, title: Text(title), details: details, info: info, icon: icon, trailing: trailing)
    }
}

/// The app's name, drawn: two soft clouds and a few stars over the accent.
/// Still on purpose, so it costs nothing after the first frame.
struct NebulaBackdrop: View {
    @EnvironmentObject private var theme: ThemeSettings

    var body: some View {
        Canvas { context, size in
            func cloud(_ x: Double, _ y: Double, _ radius: Double, _ color: Color) {
                let center = CGPoint(x: size.width * x, y: size.height * y)
                let r = size.width * radius
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r * 0.6, width: r * 2, height: r * 1.2)),
                    with: .radialGradient(Gradient(colors: [color, color.opacity(0)]), center: center, startRadius: 0, endRadius: r)
                )
            }
            cloud(0.72, 0.1, 0.34, theme.accentLight.opacity(0.35))
            cloud(0.5, 1.1, 0.4, theme.accentDeep.opacity(0.55))

            var random = SeededRandom(seed: 7)
            for _ in 0..<46 {
                // Fewer on the left, where the text is.
                let x = 0.3 + 0.7 * random.next(), y = random.next(), r = 0.5 + 1.1 * random.next()
                let rect = CGRect(x: size.width * x, y: size.height * y, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.15 + 0.45 * random.next())))
            }
        }
        .background(theme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCorner + 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardCorner + 4, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// The same stars on every redraw and every launch.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    /// 0..<1
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 33) / Double(1 << 31)
    }
}

/// White button for the hero, where the accent would vanish into itself.
struct HeroButtonStyle: ButtonStyle {
    var prominent = true
    @EnvironmentObject private var theme: ThemeSettings

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(prominent ? theme.heroButtonText : .white)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(.white.opacity(prominent ? (configuration.isPressed ? 0.8 : 0.96) : (configuration.isPressed ? 0.28 : 0.16)), in: Capsule())
            .overlay { if !prominent { Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1) } }
            .contentShape(Capsule())
    }
}

// MARK: - Usage

/// How full something is. Drawn here because the system bar turns gray as
/// soon as the window isn't the one in front.
struct UsageBar: View {
    @EnvironmentObject private var theme: ThemeSettings
    /// 0...1, the used part.
    let fraction: Double
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(LinearGradient(colors: [theme.accentColor, theme.accentLight], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.4), value: fraction)
        .accessibilityElement()
        .accessibilityLabel(L("Espaço usado"))
        .accessibilityValue("\(Int((fraction * 100).rounded()))%")
    }
}

struct UsageRing: View {
    @EnvironmentObject private var theme: ThemeSettings
    let fraction: Double
    var size: CGFloat = 92

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: size * 0.11)
            Circle()
                .trim(from: 0, to: min(1, max(0.01, fraction)))
                .stroke(
                    LinearGradient(colors: [theme.accentLight, theme.accentColor], startPoint: .top, endPoint: .bottom),
                    style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: size * 0.24, weight: .bold, design: .rounded).monospacedDigit())
                Text(L("usado")).font(.system(size: max(9, size * 0.11))).foregroundStyle(.secondary)
            }
        }
        .padding(size * 0.055)
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.5), value: fraction)
        .accessibilityElement()
        .accessibilityLabel(L("Espaço usado"))
        .accessibilityValue("\(Int((fraction * 100).rounded()))%")
    }
}

// MARK: - Small pieces

/// A word of state next to a title: "ligado", "app aberto".
struct StatusPill: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

struct EmptyState<Actions: View>: View {
    let systemImage: String
    let title: String
    var message: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            GlossyOrb(systemImage: systemImage, size: 76)
            Text(title).font(.title3.bold())
            if let message, !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }
            actions
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyState where Actions == EmptyView {
    init(systemImage: String, title: String, message: String? = nil) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}
