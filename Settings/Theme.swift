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
    /// The classic iOS system colours (kept as an option, same new layout).
    var isStandard: Bool { id == AppTheme.standard.id }
    var isDefault: Bool { id == AppTheme.anthracite.id }
    /// Calm grey bubbles and surfaces.
    var usesNeutralSurfaces: Bool { isStandard || isDefault }

    // MARK: Design tokens – the single source for colours in every view.

    /// Screen background (chat, lists, settings, sheets).
    var pageBackground: Color {
        if let background { return background }
        return isStandard ? Color(uiColor: .systemBackground) : DS.Palette.background
    }

    /// Sidebar background.
    var sidebarBackground: Color {
        if backgroundHex != nil && !isDefault { return pageBackground }
        return isStandard ? Color(uiColor: .secondarySystemBackground) : DS.Palette.sidebar
    }

    /// Cards and list rows.
    var surface: Color {
        if isStandard { return Color(uiColor: .secondarySystemGroupedBackground) }
        if backgroundHex != nil && !isDefault { return Color.primary.opacity(0.07) }
        return DS.Palette.surface
    }

    /// Pills, selected rows, chips, round buttons, your chat bubbles (neutral looks).
    var surfaceRaised: Color {
        if isStandard { return Color(uiColor: .tertiarySystemFill) }
        if backgroundHex != nil && !isDefault { return Color.primary.opacity(0.11) }
        return DS.Palette.surfaceRaised
    }

    var hairline: Color { Color.primary.opacity(0.08) }
    var textSecondary: Color { isStandard ? Color.secondary : DS.Palette.textSecondary }
    var textTertiary: Color { isStandard ? Color(uiColor: .tertiaryLabel) : DS.Palette.textTertiary }

    /// Your chat bubbles.
    var userBubble: Color {
        usesNeutralSurfaces || primaryHex == nil ? surfaceRaised : accent.opacity(0.22)
    }

    /// Buttons, icons and links: white/grey in the neutral looks (no blue), accent otherwise.
    var controlTint: Color { usesNeutralSurfaces ? .primary : accent }

    /// Switches.
    var toggleTint: Color { isStandard ? .green : accent }

    /// Calm chart colours: the theme accent first, then muted tones that work in light and dark mode.
    var chartPalette: [Color] {
        [accent, Color(hex: "6E8FB3"), Color(hex: "8BA67A"), Color(hex: "C9A15A"), Color(hex: "9A7FB2"),
         Color(hex: "5E9E9B"), Color(hex: "B5776C"), Color(hex: "8A8F98"), Color(hex: "D3B78F"), Color(hex: "6F7FA8")]
    }

    /// Positive / negative trend colours for statistics.
    var positive: Color { Color(hex: "4FA36B") }
    var negative: Color { Color(hex: "D0645A") }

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

    /// Classic iOS colours (id kept for saved settings).
    static let standard = AppTheme(id: "standard", name: String(localized: "iOS System"), primaryHex: nil, accentHex: "0A84FF", backgroundHex: nil)

    /// Default look (Claude-inspired): dark grey #191919 (no pure black), warm white in light mode.
    static let anthracite = AppTheme(id: "anthracite", name: String(localized: "Standard"), primaryHex: nil,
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
        let bg = UIColor(theme.pageBackground)
        UICollectionView.appearance().backgroundColor = bg
        UITableView.appearance().backgroundColor = bg

        // Navigation titles: calm SF Pro for inline titles, elegant serif for large titles.
        let title = UIFont.systemFont(ofSize: 17, weight: .semibold)
        let largeBase = UIFont.systemFont(ofSize: 30, weight: .regular)
        let large = largeBase.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 30) } ?? largeBase
        // Only the fonts – the system keeps its own bar backgrounds (Liquid Glass on iOS 26).
        UINavigationBar.appearance().titleTextAttributes = [.font: title]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: large]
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
        content
            .scrollContentBackground(.hidden)
            .background(theme.pageBackground.ignoresSafeArea())
    }
}

extension View {
    /// Standard screen styling (background, list look) from the current theme.
    func scScreen() -> some View { modifier(SCScreen()) }
}

private struct SCScreen: ViewModifier {
    @Environment(\.appTheme) private var theme
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(theme.pageBackground.ignoresSafeArea())
    }
}

/// `Section` with the theme's row background and calm, sentence-case headers. Same API as `Section`.
struct SCSection<Content: View, Header: View, Footer: View>: View {
    @Environment(\.appTheme) private var theme
    let content: Content
    let header: Header
    let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    var body: some View {
        Section {
            content.listRowBackground(theme.surface)
        } header: {
            header
                .font(DS.Typo.sectionHeader)
                .foregroundStyle(theme.textSecondary)
                .textCase(nil)
        } footer: {
            footer
                .font(DS.Typo.caption)
                .foregroundStyle(theme.textSecondary)
        }
    }
}

extension SCSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension SCSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension SCSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension SCSection where Header == Text, Footer == EmptyView {
    init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(titleKey) }, footer: { EmptyView() })
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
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
        SCSection {
            ThemePreview(theme: current)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } header: { Text("Preview") }

        SCSection {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 12) {
                ForEach(AppTheme.presets) { theme in
                    Button {
                        AnimationManager.animate(.theme) { settings.data.themeID = theme.id }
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

        SCSection {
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

        SCSection {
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
                    .fill(theme.pageBackground)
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

/// A small mock-up of the real new layout (answer, your bubble, composer, tab bar) in the theme.
struct ThemePreview: View {
    let theme: AppTheme
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SidebarGlyph().scaleEffect(0.8)
                    .frame(width: 30, height: 30)
                    .background(theme.surfaceRaised, in: Circle())
                Spacer()
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 30)
                    .background(theme.surfaceRaised, in: Circle())
            }
            HStack {
                Spacer(minLength: 50)
                Text("Build me a login screen")
                    .font(.system(size: 14))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(theme.userBubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Text("Here is a clean SwiftUI login screen with validation.")
                .font(.system(size: 14))
            Text("1 file created, done in 6 s  ›")
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textSecondary)
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 13, weight: .light))
                    .frame(width: 26, height: 26).background(theme.surfaceRaised, in: Circle())
                Text("Ask SmartCode").font(.system(size: 13)).foregroundStyle(theme.textSecondary)
                Spacer()
                Image(systemName: "mic").font(.system(size: 12))
                    .frame(width: 26, height: 26).background(theme.surfaceRaised, in: Circle())
                Image(systemName: "waveform").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.primary == nil ? Color(uiColor: .systemBackground) : .white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(theme.primary ?? Color.primary))
            }
            .padding(5)
            .background(theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.hairline))
            HStack {
                ForEach(["bubble.left.and.bubble.right.fill", "folder", "person.2", "chevron.left.forwardslash.chevron.right", "gearshape"], id: \.self) { icon in
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(icon.hasSuffix(".fill") ? Color.primary : theme.textSecondary)
                        .frame(width: 38, height: 24)
                        .background(icon.hasSuffix(".fill") ? theme.surfaceRaised : .clear, in: Capsule())
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 6) {
                Circle().fill(theme.accent).frame(width: 8, height: 8)
                Text("Accent").font(.system(size: 11)).foregroundStyle(theme.textSecondary)
            }
        }
        .padding(14)
        .background(theme.pageBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .modifier(ForcedScheme(scheme: theme.forcedScheme))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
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
