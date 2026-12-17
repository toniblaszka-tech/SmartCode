import SwiftUI

/// Start animation with the original SmartCode logo (the app icon artwork, unchanged).
/// Theme background → logo fades in and grows slightly → hands over to the app with a soft
/// fade/scale. About one second, shown only on a cold start, quieter with "Reduce Motion".
/// The app initialises in the background meanwhile (no artificial waiting).
struct SplashView: View {
    let background: Color
    let onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoVisible = false
    @State private var leaving = false

    static let logoSize: CGFloat = 104

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            Image("BrandLogo")
                .resizable()
                .interpolation(.high)
                .frame(width: Self.logoSize, height: Self.logoSize)
                .clipShape(RoundedRectangle(cornerRadius: Self.logoSize * 0.2237, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                .opacity(logoVisible ? 1 : 0)
                .scaleEffect(reduceMotion ? 1 : (leaving ? 1.06 : (logoVisible ? 1 : 0.86)))
                .accessibilityLabel("SmartCode")
        }
        .opacity(leaving ? 0 : 1)
        .allowsHitTesting(!leaving)
        .task {
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.25)) { logoVisible = true }
                try? await Task.sleep(nanoseconds: 450_000_000)
                withAnimation(.easeInOut(duration: 0.25)) { leaving = true }
                try? await Task.sleep(nanoseconds: 250_000_000)
            } else {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { logoVisible = true }
                try? await Task.sleep(nanoseconds: 620_000_000)
                withAnimation(.easeInOut(duration: 0.35)) { leaving = true }
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            onFinish()
        }
    }
}
