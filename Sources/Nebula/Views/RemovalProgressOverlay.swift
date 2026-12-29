import SwiftUI

/// The glass "working…" card shown over a channel while files are actually
/// being moved to the Trash or deleted — the animated orb, the current file
/// name, and a real step/total progress bar. Shared so every screen that
/// removes things looks and feels the same.
struct RemovalProgressOverlay: View {
    @EnvironmentObject private var theme: ThemeSettings
    let title: String
    var itemName: String?
    var step: Int
    var total: Int
    /// Shows a Cancelar button when set. Cancel the Task that runs the
    /// removal: `FileRemover` stops before the next item.
    var onCancel: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            ScanningOrbView(size: 76)
            Text(title).font(.title3.bold())

            Text(itemName ?? " ")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.opacity)
                .frame(height: 18)
                .frame(maxWidth: 300)

            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule()
                            .fill(theme.accentColor)
                            .frame(width: geo.size.width * CGFloat(step) / CGFloat(max(total, 1)))
                            .animation(.easeInOut(duration: 0.2), value: step)
                    }
                }
                .frame(height: 6)
                Text(L("\(step) de \(total)")).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 260)

            if let onCancel {
                Button(L("Cancelar"), action: onCancel)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(32)
        .glassEffect(.regular.tint(theme.accentDeep.opacity(0.75)), in: .rect(cornerRadius: Theme.cardCorner))
    }
}

/// Wraps content so it dims/blurs/disables itself and shows the removal
/// overlay on top whenever `isActive` is true — the same "frozen, then a
/// modal appears" problem this fixes is just: nothing told the user work was
/// happening. This makes that impossible to miss.
struct RemovalOverlayModifier: ViewModifier {
    let isActive: Bool
    let title: String
    var itemName: String?
    var step: Int
    var total: Int
    /// Shows a Cancelar button when set. Cancel the Task that runs the
    /// removal: `FileRemover` stops before the next item.
    var onCancel: (() -> Void)?

    func body(content: Content) -> some View {
        ZStack {
            content
                .disabled(isActive)
                .blur(radius: isActive ? 6 : 0)

            if isActive {
                RemovalProgressOverlay(title: title, itemName: itemName, step: step, total: total, onCancel: onCancel)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isActive)
    }
}

extension View {
    func removalOverlay(isActive: Bool, title: String, itemName: String? = nil, step: Int = 0, total: Int = 1, onCancel: (() -> Void)? = nil) -> some View {
        modifier(RemovalOverlayModifier(isActive: isActive, title: title, itemName: itemName, step: step, total: total, onCancel: onCancel))
    }
}
