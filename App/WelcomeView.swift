import SwiftUI

/// App start without a signed-in account: SmartCode needs a SmartCode account (sign in or register).
struct WelcomeView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.xl) {
                LanguageSwitch().padding(.top, DS.Spacing.l)
                Spacer(minLength: DS.Spacing.l)
                SmartCodeAuthView(onFinished: finish)
                Spacer(minLength: 40)
            }
            .padding(.horizontal, DS.Spacing.xl)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("loginScreen")
    }

    private func finish() {
        Haptics.success()
        app.settings.data.hasCompletedOnboarding = true
    }
}
