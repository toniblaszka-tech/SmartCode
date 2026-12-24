import SwiftUI

/// Terms of use of the closed beta. The same text is in Documentation/BETA_TERMS.md.
/// Changing the meaning of a point: raise `version` here and TERMS_VERSION in Backend/src/betaStore.ts, so everyone is asked again.
/// Details the operator has not provided are marked as missing – nothing is invented.
struct BetaTermsText: View {
    static let version = 2
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Text("As of December 23, 2026 · Version 2").font(.caption).foregroundStyle(theme.textSecondary)
            point(1, String(localized: "What the beta is for"), String(localized: "SmartCode is currently a free, closed beta. It exists so that invited people can test the app and report problems. There is no entitlement to certain features, constant availability or a later release."))
            point(2, String(localized: "Taking part"), String(localized: "You need a personal invitation and must be at least 16 years old, or have your parents' consent. Do not pass on your code or your account. You can stop at any time and delete your account in Settings › Account."))
            point(3, String(localized: "Test version"), String(localized: "The app contains errors. Features can change, fail or disappear, and data can be lost. Keep your own copies of important work and do not use the beta for anything that depends on it working."))
            point(4, String(localized: "AI answers"), String(localized: "Answers can be wrong or outdated. Check them before you rely on them. They do not replace legal, medical or financial advice. Your messages go to the AI provider you choose; its terms apply as well."))
            point(5, String(localized: "Costs"), String(localized: "The beta itself costs nothing. If you use your own API keys or subscriptions, you pay their provider directly. SmartCode only shows estimates."))
            point(6, String(localized: "Fair use"), String(localized: "No illegal content, no attacks on SmartCode or other systems, no bypassing of limits. Only connect servers and accounts you are allowed to use. You are responsible for what you enter and create."))
            point(7, String(localized: "Feedback"), String(localized: "Feedback is voluntary and only sent when you send it. It may be used free of charge to improve SmartCode."))
            point(8, String(localized: "Your data"), String(localized: "Your account, synced chats and projects are stored on the SmartCode server, API keys only encrypted. The SmartCode team does not read private chats. If you lose access, the owner can create a one-time link for a new password or e-mail address; nobody sees your password. You can export or delete your data in Settings › Account at any time."))
            point(9, String(localized: "Suspension and end"), String(localized: "Access can be suspended for misuse or for security reasons. The beta can end at any time. If possible, this is announced in the app early enough to export your data."))
            point(10, String(localized: "Liability"), String(localized: "Liability is unlimited for intent and gross negligence, for injury to life, body or health, under the Product Liability Act, and where a defect was concealed or a guarantee was given. For slight negligence, liability only exists if an essential obligation was breached, limited to the damage that is typical and foreseeable. Otherwise it is excluded."))
            point(11, String(localized: "Changes and law"), String(localized: "New terms only apply after you agree to them in the app. German law applies. Mandatory consumer protection of the country you live in remains unaffected."))
            point(12, String(localized: "Operator and contact"), String(localized: "Not yet provided by the operator. Name, address and contact will be added here before a public release."))
        }
    }

    private func point(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.m) {
            Text(verbatim: "\(n)").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(theme.accent).frame(width: 24, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle((theme.textPrimary ?? Color.primary).opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The terms to read at any time (Settings, registration).
struct BetaTermsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.l) {
                LanguageSwitch()
                BetaTermsText()
                NavigationLink(String(localized: "How SmartCode handles data")) { PrivacySecurityView() }.font(.footnote)
            }
            .padding(DS.Spacing.xl)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scScreen()
        .navigationTitle(String(localized: "Terms of use"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("betaTermsView")
    }
}
