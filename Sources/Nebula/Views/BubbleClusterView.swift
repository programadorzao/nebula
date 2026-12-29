import SwiftUI

/// A "galaxy" style storage visualization: the heaviest folder sits in the
/// center, the next few orbit around it, each sized by its share of space
/// (radius ∝ √size, so area stays proportional to bytes). Own layout, own
/// math — no code or artwork borrowed from any reference.
struct BubbleClusterView: View {
    @EnvironmentObject private var theme: ThemeSettings
    let nodes: [LensNode]
    let open: (LensNode) -> Void

    var body: some View {
        GeometryReader { geo in
            let bubbles = Self.layout(for: nodes, in: geo.size)
            ZStack {
                ForEach(bubbles) { bubble in
                    bubbleView(bubble)
                        .contentShape(Circle())
                        .contentShape(.focusEffect, Circle())
                        .onTapGesture { open(bubble.node) }
                        .help(L("Abrir \(bubble.node.name) (\(ByteFormat.string(bubble.node.size)))"))
                        // Not a Button: those only take keyboard focus when
                        // the user turned that on for the whole system.
                        .focusable()
                        .onKeyPress(keys: [.return, .space]) { _ in open(bubble.node); return .handled }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(bubble.node.name), \(ByteFormat.string(bubble.node.size))")
                        .accessibilityHint(L("Abre a pasta"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open(bubble.node) }
                        .position(
                            x: geo.size.width / 2 + bubble.offset.x,
                            y: geo.size.height / 2 + bubble.offset.y
                        )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func bubbleView(_ bubble: LaidOutBubble) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [theme.accentLight.adjusted(for: .white, minimum: 2.4), theme.accentColor.adjusted(for: .white, minimum: 3.4), theme.accentDeep],
                    center: .init(x: 0.35, y: 0.3),
                    startRadius: 1,
                    endRadius: bubble.radius * 1.6
                )
            )
            .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
            .frame(width: bubble.radius * 2, height: bubble.radius * 2)
            .overlay {
                if bubble.radius > 22 {
                    VStack(spacing: 2) {
                        Text(bubble.node.name)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(ByteFormat.string(bubble.node.size))
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(width: bubble.radius * 1.5)
                }
            }
            .shadow(color: theme.accentDeep.opacity(0.5), radius: 6, y: 3)
    }

    // MARK: - Layout

    struct LaidOutBubble: Identifiable {
        let id: LensNode.ID
        let node: LensNode
        let radius: CGFloat
        let offset: CGPoint
    }

    /// Places the largest node at the center and distributes up to 6 more
    /// around it at golden-angle increments, then uniformly scales everything
    /// down if it would overflow the available canvas.
    static func layout(for nodes: [LensNode], in size: CGSize) -> [LaidOutBubble] {
        let top = Array(nodes.sorted { $0.size > $1.size }.prefix(7))
        guard let largest = top.first, largest.size > 0 else { return [] }

        let baseDim = min(size.width, size.height)
        let maxSize = Double(largest.size)

        func radius(for value: Int64) -> CGFloat {
            let fraction = max(0, sqrt(Double(value) / maxSize))
            let normalized = 0.15 + 0.30 * CGFloat(fraction)
            return normalized * baseDim
        }

        var bubbles: [LaidOutBubble] = []
        let centerRadius = radius(for: largest.size)
        bubbles.append(LaidOutBubble(id: largest.id, node: largest, radius: centerRadius, offset: .zero))

        let remaining = Array(top.dropFirst())
        let count = remaining.count
        for (index, node) in remaining.enumerated() {
            let r = radius(for: node.size)
            let angle: Double = count > 0 ? (Double(index) * (2 * Double.pi / Double(count))) - .pi / 2 : 0
            let distance = Double(centerRadius + r + 8)
            let offset = CGPoint(x: Foundation.cos(angle) * distance, y: Foundation.sin(angle) * distance)
            bubbles.append(LaidOutBubble(id: node.id, node: node, radius: r, offset: offset))
        }

        let halfExtent = bubbles.map { max(abs($0.offset.x), abs($0.offset.y)) + $0.radius }.max() ?? 1
        let available = baseDim / 2
        guard halfExtent > available else { return bubbles }

        let scale = available / halfExtent
        return bubbles.map {
            LaidOutBubble(
                id: $0.id,
                node: $0.node,
                radius: $0.radius * scale,
                offset: CGPoint(x: $0.offset.x * scale, y: $0.offset.y * scale)
            )
        }
    }
}
