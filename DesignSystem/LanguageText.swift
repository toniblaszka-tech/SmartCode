import SwiftUI
import SmartCodeKit

// Texts and dates of the app in the language chosen in the app (SmartCodeKit has its own copy for its texts).
// Same names as in Foundation and SwiftUI, so no call has to remember it.

extension String {
    init(localized key: String.LocalizationValue) {
        self.init(localized: key, table: nil, bundle: AppLanguage.bundle, locale: AppLanguage.locale, comment: nil)
    }
}

extension Text {
    init(_ key: LocalizedStringKey) {
        self.init(key, tableName: nil, bundle: AppLanguage.bundle, comment: nil)
    }
}

extension Date {
    func formatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: AppLanguage.locale))
    }
    func formatted() -> String { formatted(date: .numeric, time: .shortened) }
}

/// The two flags at the start: before signing in and above the terms of use.
struct LanguageSwitch: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            ForEach(AppLanguage.Code.allCases) { code in
                let selected = AppLanguage.current == code
                Button {
                    Haptics.selection()
                    AppLanguage.shared.choose(code)
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: code.flag).font(.title3)
                        Text(verbatim: code.name).font(.subheadline.weight(selected ? .semibold : .regular))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(selected ? theme.selection : .clear))
                    .overlay(Capsule().strokeBorder(theme.text.opacity(selected ? 0.35 : 0.12)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: code.name))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("language-\(code.rawValue)")
            }
        }
        .frame(maxWidth: .infinity)
    }
}
