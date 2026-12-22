import SwiftUI

/// UI tests only: measures how late the main thread runs (a busy or blocked main thread delays every tap)
/// and how often the root view is rebuilt. Shown as an invisible accessibility label the tests can read.
@Observable
@MainActor
final class UITestDiagnostics {
    static let shared = UITestDiagnostics()
    /// Updated once per second: "lagMax=…ms rootRenders=…/s".
    private(set) var summary = "starting"
    @ObservationIgnored nonisolated(unsafe) static var rootRenders = 0
    /// Built since the last message was sent: nothing of this may follow the text of a streaming answer.
    @ObservationIgnored nonisolated(unsafe) static var sidebarRenders = 0
    @ObservationIgnored nonisolated(unsafe) static var chatRenders = 0
    @ObservationIgnored private var maxLag: Double = 0
    @ObservationIgnored private var started = false
    /// Extra state for the label (theme in use), set by the test seed.
    @ObservationIgnored var probe: (() -> String)?

    #if DEBUG
    private var scroll: String { " " + ScrollProbe.shared.summary + " sent=" + StreamDemoProvider.sent }
    #else
    private var scroll: String { "" }
    #endif

    func start() {
        guard !started else { return }
        started = true
        tick(expected: CACurrentMediaTime() + 0.25)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                let s = UITestDiagnostics.shared
                s.summary = "lagMax=\(Int(s.maxLag * 1000))ms rootRenders=\(UITestDiagnostics.rootRenders)/s" + (s.probe.map { " " + $0() } ?? "") + s.scroll
                s.maxLag = 0
                UITestDiagnostics.rootRenders = 0
            }
        }
    }

    private func tick(expected: CFTimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            let now = CACurrentMediaTime()
            guard let self else { return }
            self.maxLag = max(self.maxLag, now - expected)
            self.tick(expected: now + 0.25)
        }
    }
}

/// The readable label (its own view, so updating it never rebuilds the root view).
struct UITestDiagnosticsLabel: View {
    var body: some View {
        Text(UITestDiagnostics.shared.summary)
            .font(.system(size: 1))
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityIdentifier("uiDiagnostics")
            .accessibilityLabel(UITestDiagnostics.shared.summary)
            .onAppear { UITestDiagnostics.shared.start() }
    }
}
