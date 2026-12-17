import SwiftUI
import UIKit

/// A colour theme. `nil` colours mean "follow the system" (the default SmartCode look).
struct AppTheme: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// Main colour: send button, prominent buttons.
    var primaryHex: String?
    /// Accent colour: links, toggles, chips, selection, your chat bubbles.
    var accentHex: String
    /// App background. When set, light or dark text is chosen automatically for contrast.
    var backgroundHex: String?
    /// Optional light-mode background: with it, `backgroundHex` is the dark-mode colour and the
    /// theme follows light/dark mode instead of forcing one.
    var backgroundLightHex: String? = nil

    var primary: Color? { primaryHex.map(Color.init(hex:)) }
    var accent: Color { Color(hex: accentHex) }
    var background: Color? {
        guard let dark = backgroundHex else { return nil }
        guard let light = backgroundLightHex else { return Color(hex: dark) }
        let darkUI = UIColor(Color(hex: dark)), lightUI = UIColor(Color(hex: light))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? darkUI : lightUI })
    }
    var isStandard: Bool { id == AppTheme.standard.id }
    /// Calm grey bubbles and surfaces (Standard and Anthracite).
    var usesNeutralSurfaces: Bool { isStandard || id == AppTheme.anthracite.id }

    /// Sidebar: a slightly different dark grey for the default look, otherwise the theme background.
    var sidebarBackground: Color {
        if id == AppTheme.anthracite.id { return DS.Palette.sidebar }
        return background ?? Color(uiColor: .systemBackground)
    }

    /// Your chat bubbles.
    var userBubble: Color {
        usesNeutralSurfaces ? DS.Palette.surfaceRaised : accent.opacity(0.22)
    }

    /// Buttons, icons and links: white/grey in the neutral looks (no blue), accent otherwise.
    var controlTint: Color { usesNeutralSurfaces ? .primary : accent }

    /// Dark text on light backgrounds and vice versa.
    var forcedScheme: ColorScheme? {
        guard let backgroundHex, backgroundLightHex == nil else { return nil }
        return Self.luminance(backgroundHex) < 0.5 ? .dark : .light
    }

    static func luminance(_ hex: String) -> Double {
        let v = UInt64(hex, radix: 16) ?? 0
        func lin(_ c: UInt64) -> Double {
            let x = Double(c) / 255
            return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin((v >> 16) & 0xFF) + 0.7152 * lin((v >> 8) & 0xFF) + 0.0722 * lin(v & 0xFF)
    }

    static let standard = AppTheme(id: "standard", name: String(localized: "Standard"), primaryHex: nil, accentHex: "0A84FF", backgroundHex: nil)

    /// Default look: calm off-black anthracite (no pure black) in dark mode, warm paper in light mode.
    static let anthracite = AppTheme(id: "anthracite", name: String(localized: "Anthracite"), primaryHex: nil,
                                     accentHex: "D97757", backgroundHex: "191919", backgroundLightHex: "FAF9F7")

    static let presets: [AppTheme] = [
        anthracite,
        standard,
        AppTheme(id: "ocean", name: String(localized: "Ocean"), primaryHex: "0A6CFF", accentHex: "19B5FE", backgroundHex: nil),
        AppTheme(id: "forest", name: String(localized: "Forest"), primaryHex: "1E8E4F", accentHex: "34C77B", backgroundHex: nil),
        AppTheme(id: "sunset", name: String(localized: "Sunset"), primaryHex: "F2542D", accentHex: "FF9F1C", backgroundHex: nil),
        AppTheme(id: "lavender", name: String(localized: "Lavender"), primaryHex: "7B5CFA", accentHex: "B388FF", backgroundHex: nil),
        AppTheme(id: "midnight", name: String(localized: "Midnight"), primaryHex: "5E8BFF", accentHex: "8AB4FF", backgroundHex: "0B1020"),
        AppTheme(id: "graphite", name: String(localized: "Graphite"), primaryHex: "E6E6E6", accentHex: "A0A7B4", backgroundHex: "17181B"),
        AppTheme(id: "paper", name: String(localized: "Paper"), primaryHex: "2B2B2B", accentHex: "C2410C", backgroundHex: "F6F1E7"),
    ]

    static let customID = "custom"
}

extension Color {
    /// "RRGGBB" for storing colours picked with ColorPicker.
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Int { max(0, min(255, Int((v * 255).rounded()))) }
        return String(format: "%02X%02X%02X", c(r), c(g), c(b))
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = AppTheme.standard
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension SettingsData {
    /// The active theme (preset or the user's own).
    var theme: AppTheme {
        if themeID == AppTheme.customID, let customTheme { return customTheme }
        return AppTheme.presets.first { $0.id == themeID } ?? .anthracite
    }
}

enum ThemeApplier {
    /// Lists and forms (UIKit-backed) pick up the theme background too.
    @MainActor
    static func applyUIKit(_ theme: AppTheme) {
        let bg = theme.background.map(UIColor.init)
        UICollectionView.appearance().backgroundColor = bg
        UITableView.appearance().backgroundColor = bg
    }
}

extension View {
    /// Theme background for a screen (no change for themes without their own background).
    func themedBackground(_ theme: AppTheme) -> some View {
        modifier(ThemedBackground(theme: theme))
    }
}

private struct ThemedBackground: ViewModifier {
    let theme: AppTheme
    func body(content: Content) -> some View {
        if let bg = theme.background {
            content
                .scrollContentBackground(.hidden)
                .background(bg.ignoresSafeArea())
        } else {
            content
        }
    }
}

// MARK: - Settings page

struct ThemeSettingsSection: View {
    @Environment(AppState.self) private var app
    @State private var customPrimary = Color.blue
    @State private var customAccent = Color.cyan
    @State private var customBackground = Color(hex: "101114")
    @State private var customUsesBackground = false

    var body: some View {
        @Bindable var settings = app.settings
        let current = settings.data.theme
        Section {
            ThemePreview(theme: current)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } header: { Text("Preview") }

        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 12) {
                ForEach(AppTheme.presets) { theme in
                    Button {
                        settings.data.themeID = theme.id
                        Haptics.tap()
                    } label: {
                        ThemeSwatch(theme: theme, selected: current.id == theme.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("theme-\(theme.id)")
                }
            }
            .padding(.vertical, 6)
        } header: { Text("Themes") }

        Section {
            ColorPicker(String(localized: "Main colour"), selection: $customPrimary, supportsOpacity: false)
            ColorPicker(String(localized: "Accent colour"), selection: $customAccent, supportsOpacity: false)
            Toggle(String(localized: "Own background colour"), isOn: $customUsesBackground)
            if customUsesBackground {
                ColorPicker(String(localized: "Background colour"), selection: $customBackground, supportsOpacity: false)
            }
            Button(current.id == AppTheme.customID ? String(localized: "Update my theme") : String(localized: "Use my theme")) {
                settings.data.customTheme = AppTheme(id: AppTheme.customID, name: String(localized: "My theme"),
                                                     primaryHex: customPrimary.hexString, accentHex: customAccent.hexString,
                                                     backgroundHex: customUsesBackground ? customBackground.hexString : nil)
                settings.data.themeID = AppTheme.customID
                Haptics.success()
            }
            .accessibilityIdentifier("useCustomTheme")
        } header: { Text("Create your own") } footer: {
            Text("With your own background, SmartCode picks light or dark text automatically so everything stays readable.")
        }

        Section {
            Button(String(localized: "Reset to standard"), role: .destructive) {
                settings.data.themeID = nil
                Haptics.tap()
            }
            .disabled(settings.data.themeID == nil)
        }
        .onAppear {
            if let c = settings.data.customTheme {
                customPrimary = c.primary ?? .blue
                customAccent = c.accent
                customUsesBackground = c.backgroundHex != nil
                if let bg = c.background { customBackground = bg }
            }
        }
    }
}

struct ThemeSwatch: View {
    let theme: AppTheme
    let selected: Bool
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.background ?? Color(uiColor: .secondarySystemBackground))
                HStack(spacing: 5) {
                    Circle().fill(theme.primary ?? Color.primary).frame(width: 16, height: 16)
                    Circle().fill(theme.accent).frame(width: 16, height: 16)
                }
            }
            .frame(height: 52)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? theme.accent : Color.primary.opacity(0.1), lineWidth: selected ? 2.5 : 1))
            Text(theme.name).font(.caption).lineLimit(1)
        }
    }
}

/// A small chat mock-up in the chosen colours.
struct ThemePreview: View {
    let theme: AppTheme
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 40)
                Text("Build me a login screen")
                    .font(.subheadline)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(theme.userBubble,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Text("Here is a clean SwiftUI login screen with validation.")
                .font(.subheadline)
            HStack(spacing: 8) {
                Label("Explain", systemImage: "sparkles").font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(theme.accent.opacity(0.15), in: Capsule())
                    .foregroundStyle(theme.accent)
                Spacer()
                Toggle("", isOn: .constant(true)).labelsHidden().tint(theme.accent)
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(theme.primary == nil ? Color(uiColor: .systemBackground) : .white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(theme.primary ?? Color.primary))
            }
        }
        .padding(16)
        .background(theme.background ?? Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .modifier(ForcedScheme(scheme: theme.forcedScheme))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .padding(.vertical, 4)
    }
}

private struct ForcedScheme: ViewModifier {
    let scheme: ColorScheme?
    func body(content: Content) -> some View {
        if let scheme { content.environment(\.colorScheme, scheme) } else { content }
    }
}

private struct ReadingSerifKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Elegant serif reading font for answers (Claude-style); code stays monospaced.
    var readingSerif: Bool {
        get { self[ReadingSerifKey.self] }
        set { self[ReadingSerifKey.self] = newValue }
    }
}
