import SwiftUI

/// First launch: sign in or create a SmartCode account, or continue without an account.
struct WelcomeView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.xl) {
                Spacer(minLength: 40)
                SmartCodeAuthView(onFinished: finish)
                Button(String(localized: "Continue without account")) { finish() }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("continueWithoutAccount")
                Spacer(minLength: 40)
            }
            .padding(.horizontal, DS.Spacing.xl)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func finish() {
        Haptics.success()
        app.settings.data.hasCompletedOnboarding = true
    }
}
