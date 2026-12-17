import SwiftUI
import UIKit

/// The single source of truth for motion in SmartCode.
///
/// Every animation in the app comes from one of these tokens, so timing feels the same everywhere:
/// short (150–350 ms), spring-based where something moves, interruptible (SwiftUI springs keep
/// their velocity when retargeted) and frame-rate independent (60/120 Hz ProMotion). With
/// "Reduce Motion" turned on, movement is replaced by short cross-fades.
enum AnimationManager {
    enum Kind {
        /// Sidebar, panels, sheets that slide.
        case drawer
        /// Tab bar highlight and tab content.
        case tab
        /// Small state changes: toggles, chips, buttons, menus.
        case quick
        /// Content that appears (messages, cards, components).
        case appear
        /// Expanding/collapsing sections (steps, research details, accordions).
        case expand
        /// Charts and tables building up.
        case build
        /// Theme / colour changes.
        case theme
        /// Height changes of the composer while typing.
        case resize
        /// Page-level changes (new chat, switching chats, opening a project).
        case page
    }

    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Raw animation for a kind (ignores Reduce Motion; use `animation(_:)` in views).
    static func base(_ kind: Kind) -> Animation {
        switch kind {
        case .drawer: return .spring(response: 0.34, dampingFraction: 0.86)
        case .tab: return .spring(response: 0.3, dampingFraction: 0.84)
        case .quick: return .snappy(duration: 0.2)
        case .appear: return .smooth(duration: 0.28)
        case .expand: return .spring(response: 0.3, dampingFraction: 0.9)
        case .build: return .smooth(duration: 0.35)
        case .theme: return .easeInOut(duration: 0.3)
        case .resize: return .snappy(duration: 0.18)
        case .page: return .smooth(duration: 0.25)
        }
    }

    /// Animation respecting Reduce Motion (a short fade instead of movement).
    static func animation(_ kind: Kind, reduceMotion: Bool = AnimationManager.reduceMotion) -> Animation {
        guard reduceMotion else { return base(kind) }
        switch kind {
        case .theme, .appear, .page: return .easeInOut(duration: 0.2)
        default: return .easeInOut(duration: 0.12)
        }
    }

    /// `withAnimation` with the app's motion tokens.
    @discardableResult
    static func animate<Result>(_ kind: Kind, _ body: () throws -> Result) rethrows -> Result {
        try withAnimation(animation(kind), body)
    }

    // MARK: Transitions

    /// Content swap between tabs: gentle fade with a hint of scale (no slide, no flicker).
    static var tabTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985))
    }

    /// New content (messages, cards): fade + small rise.
    static var appearTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8))
    }

    /// Expanding detail sections.
    static var expandTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.98, anchor: .top))
    }
}

/// Back-compat: older call sites use DS.Motion; they now route through the AnimationManager.
extension DS {
    enum Motion {
        static var spring: Animation { AnimationManager.animation(.drawer) }
        static var quick: Animation { AnimationManager.animation(.quick) }
    }
}

// MARK: - View helpers

private struct SmoothAppear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                guard !shown else { return }
                withAnimation(AnimationManager.animation(.appear, reduceMotion: reduceMotion).delay(delay)) { shown = true }
            }
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let kind: AnimationManager.Kind
    let value: V
    func body(content: Content) -> some View {
        content.animation(AnimationManager.animation(kind, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// Fades and lifts the view in once when it first appears.
    func smoothAppear(delay: Double = 0) -> some View { modifier(SmoothAppear(delay: delay)) }

    /// `.animation(_:value:)` with a motion token (Reduce Motion aware).
    func motion<V: Equatable>(_ kind: AnimationManager.Kind, value: V) -> some View {
        modifier(MotionModifier(kind: kind, value: value))
    }
}
