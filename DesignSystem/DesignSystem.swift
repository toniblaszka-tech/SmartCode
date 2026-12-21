import SwiftUI
import UIKit

enum DS {
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 36
    }

    enum Radius {
        static let field: CGFloat = 26
        static let card: CGFloat = 16
        static let bubble: CGFloat = 20
        static let row: CGFloat = 12
        static let small: CGFloat = 8
    }

    static let maxReadableWidth: CGFloat = 760

    /// Calm, Claude-inspired palette: dark grey (not pure black), white text, quiet greys.
    /// Light-mode values keep the same hierarchy. Custom themes override the background.
    enum Palette {
        static let background = dynamic(dark: 0x191919, light: 0xFAF9F7)
        static let sidebar = dynamic(dark: 0x1A1A1A, light: 0xF2F1EE)
        /// Cards, user bubbles, code headers.
        static let surface = dynamic(dark: 0x262626, light: 0xFFFFFF)
        /// Pressed / selected rows, chips.
        static let surfaceRaised = dynamic(dark: 0x2F2F2F, light: 0xEAE8E3)
        static let hairline = Color.primary.opacity(0.08)
        static let textSecondary = dynamic(dark: 0x9C9C9C, light: 0x6B6B6B)
        static let textTertiary = dynamic(dark: 0x6E6E6E, light: 0x9A9A9A)

        static func dynamic(dark: UInt32, light: UInt32) -> Color {
            func ui(_ v: UInt32) -> UIColor {
                UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                        blue: CGFloat(v & 0xFF) / 255, alpha: 1)
            }
            let d = ui(dark), l = ui(light)
            return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? d : l })
        }
    }

    /// One typography system for the whole app.
    /// Interface: SF Pro (the closest native match to Claude's grotesque UI face, which is not
    /// licensed for apps). Answers: New York (Apple's serif, close to Claude's reading serif) via
    /// `.fontDesign(.serif)` when the reading font is on. Code: SF Mono.
    /// No design is fixed in the sans/reading styles, so the reading-font setting can switch them.
    enum Typo {
        static let wordmark = Font.system(size: 26, weight: .regular, design: .serif)
        static let navTitle = Font.system(size: 16, weight: .semibold)
        static let largeTitle = Font.system(size: 26, weight: .medium)
        static let body = Font.system(size: 16, weight: .regular)
        static let row = Font.system(size: 17, weight: .regular)
        static let rowSelected = Font.system(size: 17, weight: .medium)
        static let sectionHeader = Font.system(size: 15, weight: .semibold)
        static let caption = Font.system(size: 12.5, weight: .regular)
        static let label = Font.system(size: 14, weight: .medium)
        static let input = Font.system(size: 17.5, weight: .regular)
        /// AI answers: calm sans by default (as in Claude), serif optional.
        static let reading = Font.system(size: 17, weight: .regular)
        static let readingLineSpacing: CGFloat = 6
        static let h1 = Font.system(size: 21, weight: .semibold)
        static let h2 = Font.system(size: 19, weight: .semibold)
        static let h3 = Font.system(size: 17, weight: .semibold)
        static let code = Font.system(size: 13, weight: .regular, design: .monospaced)
        static let codeSmall = Font.system(size: 12, weight: .medium, design: .monospaced)
    }

    // Motion tokens live in AnimationManager (DS.Motion is an alias there).
}

/// Round icon button on glass (sidebar, settings, toolbar-like controls).
struct GlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 40
    var filled = false
    var accessibilityLabel: String
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(filled ? theme.filledButtonForeground : (theme.textPrimary ?? Color.primary))
                .frame(width: size, height: size)
                .background {
                    if filled {
                        // From the theme: text colour, main colour, or polished chrome (Chromium).
                        Circle().fill(theme.filledButtonStyle)
                    }
                }
                .modifier(OptionalGlassCircle(active: !filled))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct OptionalGlassCircle: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.glassSurface(cornerRadius: 999) } else { content }
    }
}

/// Subtle press feedback (scale) used by custom buttons.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .motion(.quick, value: configuration.isPressed)
    }
}

/// Main call-to-action: solid white pill in dark mode, black in light mode.
struct PrimaryPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Capsule().fill(Color.primary))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .motion(.quick, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryPillButtonStyle {
    static var primaryPill: PrimaryPillButtonStyle { PrimaryPillButtonStyle() }
}

/// Switches keep the theme's accent colour while the rest of the UI uses neutral white/grey.
struct AccentToggleStyle: ToggleStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).tint(tint)
    }
}

/// Haptic feedback that respects the user's setting.
@MainActor
enum Haptics {
    static var enabled = true
    static func tap() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
    /// Very light tick for scrubbing through charts and pickers.
    static func selection() { guard enabled else { return }; UISelectionFeedbackGenerator().selectionChanged() }
    static func warning() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// Liquid Glass on iOS 26+, material fallback below.
struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // Glass only as background: content keeps its exact colours (glassEffect on the
            // content itself makes it vibrant, which turned the white send button grey).
            content.background {
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            }
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        }
    }
}

extension View {
    func glassSurface(cornerRadius: CGFloat = DS.Radius.field) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius))
    }
}

/// Minimal SmartCode mark: code symbol in a rounded square.
struct SmartCodeLogo: View {
    var size: CGFloat = 56
    @Environment(\.appTheme) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            // Same mark in every theme; Chromium gives it a polished chrome finish.
            .fill(theme.isChrome ? AnyShapeStyle(AppTheme.chromeGradient) : AnyShapeStyle(theme.textPrimary ?? Color.primary))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(theme.isChrome ? Color(hex: "050505") : theme.pageBackground)
            )
            .overlay {
                if theme.isChrome {
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75)
                }
            }
            .accessibilityLabel("SmartCode")
    }
}

/// Small capsule label (capabilities, access mode).
struct Tag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .foregroundStyle(.secondary)
    }
}

/// Inline error with retry, used across the app.
struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.s) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button(String(localized: "Retry"), action: retry).font(.subheadline.weight(.semibold))
            }
        }
        .padding(DS.Spacing.m)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }
}

/// Three softly pulsing dots shown while SmartCode is answering.
struct TypingIndicator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = reduceMotion ? 0.6 : max(0, sin(t * 5 - Double(i) * 0.8))
                    Circle()
                        // Chromium: polished chrome dots whose reflection travels across them.
                        .fill(theme.isChrome
                              ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "555960"), Color(hex: "F2F2F2"), Color(hex: "555960")],
                                                             startPoint: UnitPoint(x: wave - 0.5, y: 0), endPoint: UnitPoint(x: wave + 0.5, y: 1)))
                              : AnyShapeStyle(theme.textSecondary))
                        .frame(width: 7, height: 7)
                        .opacity(0.3 + 0.7 * wave)
                        .scaleEffect(0.75 + 0.3 * wave)
                }
            }
            .frame(height: 20)
        }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "SmartCode is answering"))
    }
}
