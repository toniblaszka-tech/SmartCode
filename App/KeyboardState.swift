import SwiftUI
import UIKit
import Observation

/// Single source of truth for the software keyboard (visibility, height, animation) and the
/// native "tap outside to dismiss" behaviour.
///
/// Visibility is derived from the keyboard's real end frame (`keyboardWillChangeFrame`), not from a
/// pair of show/hide notifications – those can get out of step (floating or undocked keyboards,
/// hardware keyboards, interactive dismissal), which left the tab bar hidden after the keyboard was gone.
@Observable
@MainActor
final class KeyboardState {
    static let shared = KeyboardState()

    private(set) var isVisible = false
    private(set) var height: CGFloat = 0
    /// Composer area in window coordinates: taps there never dismiss the keyboard (send button, attachments …).
    @ObservationIgnored var composerFrame: CGRect = .zero
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let dismisser = KeyboardDismissGesture()

    private init() {
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let info = KeyboardInfo(note)
                MainActor.assumeIsolated { self?.handle(info) }
            })
        }
    }

    /// Sendable copy of the notification's user info.
    struct KeyboardInfo: Sendable {
        let name: Notification.Name
        let endFrame: CGRect
        let duration: Double
        init(_ note: Notification) {
            name = note.name
            endFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        }
    }

    private func handle(_ info: KeyboardInfo) {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first?.bounds ?? .zero
        var overlap: CGFloat = 0
        if info.name == UIResponder.keyboardWillChangeFrameNotification, !info.endFrame.isEmpty, screen.height > 0 {
            overlap = max(0, screen.maxY - info.endFrame.minY)
            // A floating (undocked) keyboard does not cover the bottom of the screen.
            if info.endFrame.maxY < screen.maxY - 1 { overlap = 0 }
        }
        // Below 100 pt it is only the shortcut bar of a hardware keyboard: the bar stays usable.
        let visible = overlap > 100
        guard visible != isVisible || abs(overlap - height) > 1 else { return }
        // The spring iOS itself uses for the keyboard: tab bar and input field move as one, not on two curves.
        // (UIKit: mass 3, stiffness 1000, critically damped = response 0.344 s.)
        let animation = Animation.spring(response: 0.344, dampingFraction: 1)
        withAnimation(animation) {
            isVisible = visible
            height = visible ? overlap : 0
        }
    }

    /// Ends editing (text stays in the field, nothing else changes).
    static func dismiss() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func install(on window: UIWindow) { dismisser.install(on: window) }
}

/// Window-wide tap recognizer that only *observes* taps: it never cancels or delays touches, so text
/// selection, links, sources, tables, buttons and 3D views keep working exactly as before. A tap on a
/// free spot outside the composer and outside any editable text ends editing.
@MainActor
final class KeyboardDismissGesture: NSObject, UIGestureRecognizerDelegate {
    private weak var installedOn: UIWindow?

    func install(on window: UIWindow) {
        guard installedOn !== window else { return }
        installedOn = window
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.requiresExclusiveTouchType = false
        tap.delegate = self
        tap.name = "SmartCodeKeyboardDismiss"
        window.addGestureRecognizer(tap)
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard KeyboardState.shared.isVisible, g.state == .ended, let window = g.view as? UIWindow else { return }
        let point = g.location(in: window)
        if KeyboardState.shared.composerFrame.contains(point) { return }
        if let hit = window.hitTest(point, with: nil), Self.isEditableText(hit) { return }
        window.endEditing(true)
    }

    /// A tap into another text field moves the focus there instead of closing the keyboard.
    static func isEditableText(_ view: UIView) -> Bool {
        var v: UIView? = view
        var depth = 0
        while let cur = v, depth < 8 {
            if let f = cur as? UITextField, f.isEnabled { return true }
            if let t = cur as? UITextView, t.isEditable { return true }
            if cur is UISearchBar { return true }
            v = cur.superview
            depth += 1
        }
        return false
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { KeyboardState.shared.isVisible }
}

/// Finds the hosting window once and installs the dismiss gesture on it.
struct KeyboardDismissInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> WindowProbe { WindowProbe() }
    func updateUIView(_ view: WindowProbe, context: Context) {}

    final class WindowProbe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            if let window { KeyboardState.shared.install(on: window) }
        }
    }
}

extension View {
    /// Reports this view's frame as the composer area (taps inside never dismiss the keyboard).
    func keyboardComposerArea() -> some View {
        background(GeometryReader { geo in
            Color.clear
                .onAppear { KeyboardState.shared.composerFrame = geo.frame(in: .global) }
                .onChange(of: geo.frame(in: .global)) { _, f in KeyboardState.shared.composerFrame = f }
                .onDisappear { KeyboardState.shared.composerFrame = .zero }
        })
    }
}
