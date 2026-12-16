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
    }

    static let maxReadableWidth: CGFloat = 760
}

/// Haptic feedback that respects the user's setting.
@MainActor
enum Haptics {
    static var enabled = true
    static func tap() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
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

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color.primary)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .systemBackground))
            )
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
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = max(0, sin(t * 5 - Double(i) * 0.8))
                    Circle()
                        .fill(Color.secondary)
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
