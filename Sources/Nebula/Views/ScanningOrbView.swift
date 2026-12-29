import SwiftUI

/// The animated version of `GlossyOrb` used while a scan is running: a soft
/// breathing pulse on the orb itself, plus a bright arc that spins around it
/// — the same two tricks ("it's alive" + "it's working") used by most
/// progress spinners, just dressed in the app's own violet glass look.
struct ScanningOrbView: View {
    var size: CGFloat = 92

    @State private var pulse = false
    @State private var spin = false

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.22)
                .stroke(
                    AngularGradient(colors: [.white.opacity(0), .white.opacity(0.9)], center: .center),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .frame(width: size + 18, height: size + 18)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 1.6).repeatForever(autoreverses: false), value: spin)

            GlossyOrb(systemImage: "sparkles", size: size)
                .scaleEffect(pulse ? 1.05 : 0.96)
                .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: pulse)
        }
        .onAppear {
            pulse = true
            spin = true
        }
    }
}
