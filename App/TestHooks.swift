#if DEBUG
import Foundation
import SwiftData
import SwiftUI
import UIKit
import SmartCodeKit

// Automated tests only (debug builds). Nothing in this file is part of the released app; CI checks the IPA for it.

/// Launch arguments of the session tests:
/// `-session-test` runs the real app start (real account space, real gate) against a small server inside the app;
/// `-session-seed` signs a test account in first; the access token is always expired when the app starts.
/// `-session-offline`, `-session-slow`, `-session-revoked`, `-session-locked` choose the situation.
enum TestHooks {
    static let arguments = ProcessInfo.processInfo.arguments
    static let sessionTest = arguments.contains("-session-test")
    static var streamDemo: Bool { arguments.contains("-stream-demo") }

    /// `-auto-send`: sends by itself and prints the measurement every second, so nothing outside slows the app down
    /// (`xcrun simctl launch --console`). `-auto-keyboard` opens and closes the keyboard meanwhile.
    @MainActor static func autoSend(_ app: AppState, context: ModelContext) {
        guard arguments.contains("-auto-send") else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let vm = app.chatViewModel(threadID: app.selectedThreadID, context: context)
            vm.input = "Kurze Frage"
            vm.send()
            for second in 1...26 {
                if arguments.contains("-auto-keyboard"), second % 3 == 0 {
                    if KeyboardState.shared.isVisible { KeyboardState.dismiss() } else { ScrollProbe.focusComposer() }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                print("PROBE \(second) live=\(vm.isGenerating) text=\(vm.currentAnswerText.count) kb=\(KeyboardState.shared.isVisible) \(ScrollProbe.shared.summary)")
                fflush(stdout)
            }
            print("PROBE end")
            fflush(stdout)
        }
    }

    /// `-switch-chats`: starts an answer in three chats and keeps switching between them while all are being written.
    @MainActor static func switchChats(_ app: AppState, context: ModelContext) {
        guard arguments.contains("-switch-chats") else { return }
        Task { @MainActor in
            let all = ((try? context.fetch(FetchDescriptor<ChatThread>())) ?? []).filter { !$0.messages.isEmpty }.prefix(3)
            for t in all {
                // Sample chats of another provider would (rightly) ask before their content goes to this one.
                t.consentedProviders.insert(.openAI)
                app.openThread(t.id)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let vm = app.chatViewModel(threadID: t.id, context: context)
                vm.input = "Frage in \(t.title)"
                vm.send()
            }
            for i in 0..<12 {
                app.openThread(all[all.startIndex + i % all.count].id)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            UITestDiagnostics.shared.probe = {
                let done = all.filter { t in
                    let vm = app.chatViewModel(threadID: t.id, context: context)
                    return !vm.isGenerating && vm.messages.last?.text.hasSuffix("Streaming-Ende erreicht.") == true
                }.count
                return "switched=\(all.count) done=\(done)"
            }
            for t in all {
                let vm = app.chatViewModel(threadID: t.id, context: context)
                print("PROBE chat \(t.title) shown=\(app.selectedThreadID == t.id) live=\(vm.isGenerating) messages=\(vm.messages.count) text=\(vm.messages.last?.text.count ?? -1) error=\(vm.errorMessage ?? vm.messages.last?.errorMessage ?? "-")")
            }
            print("PROBE \(ScrollProbe.shared.summary)")
            print("PROBE end")
            fflush(stdout)
        }
    }

    /// Runs before any state exists.
    static func prepare() {
        guard sessionTest else { return }
        SessionTestServer.situation = arguments.contains("-session-offline") ? .offline : arguments.contains("-session-slow") ? .slow
            : arguments.contains("-session-revoked") ? .revoked : .normal
        SyncService.testProtocol = SessionTestServer.self
        guard arguments.contains("-session-seed") else { return }
        SessionTestServer.seed(store: FileCredentialStore.session)
    }
}

/// Credentials in a file: the Keychain is not available in unsigned simulator builds.
final class FileCredentialStore: CredentialStore, @unchecked Sendable {
    static let session = FileCredentialStore(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("test-session.json"))
    private let url: URL
    private let lock = NSLock()
    init(_ url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    private func load() -> [String: Data] { (try? JSONDecoder().decode([String: Data].self, from: Data(contentsOf: url))) ?? [:] }
    func set(_ data: Data?, _ key: String) {
        lock.withLock { var all = load(); all[key] = data; try? JSONEncoder().encode(all).write(to: url, options: .atomic) }
    }
    func get(_ key: String) -> Data? { lock.withLock { load()[key] } }
    func read(_ key: String) async throws -> Data? { get(key) }
    func write(_ data: Data, for key: String) async throws { set(data, key) }
    func delete(_ key: String) async throws { set(nil, key) }
}

/// Answers the account requests like the SmartCode server does (token rotation included), without a network.
final class SessionTestServer: URLProtocol {
    enum Situation { case normal, offline, slow, revoked }
    nonisolated(unsafe) static var situation = Situation.normal
    /// Valid access token of this process. nil at launch: every stored access token has expired by then.
    nonisolated(unsafe) static var access: String?
    /// The refresh token the server accepts next.
    nonisolated(unsafe) static var refresh: String? { didSet { UserDefaults.standard.set(refresh, forKey: refreshKey) } }
    nonisolated(unsafe) static var refreshCount = 0
    nonisolated(unsafe) static var log: [String] = []
    /// Behaviour of servers before December 22, 2026: an expired token looks like "nobody is signed in" on /v1/beta/status.
    nonisolated(unsafe) static var oldBetaStatus = true
    static let refreshKey = "test.server.refresh"
    private static let lock = NSLock()

    static let profile = #"{"id":"11111111-2222-4333-8444-555555555555","email":"tester@example.org","username":"tester","emailVerified":true,"createdAt":"2026-12-01T10:00:00.000Z","locale":"de","avatarUpdatedAt":null,"twoFactor":false}"#

    static func seed(store: FileCredentialStore) {
        let d = UserDefaults.standard
        d.set("https://session-test.invalid", forKey: "smartcode.sync.url")
        d.set("tester@example.org", forKey: "smartcode.sync.email")
        d.set(Data(profile.utf8), forKey: "smartcode.account.profile")
        d.removeObject(forKey: "smartcode.beta.status.v1")
        refresh = "scr_seed"
        store.set(Data("scs_expired".utf8), SyncService.tokenKey)
        store.set(Data("scr_seed".utf8), SyncService.refreshKey)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let work = { [self] in
            if Self.situation == .offline { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
            let (status, body) = Self.lock.withLock { Self.answer(request, body: Self.body(of: request)) }
            let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + (Self.situation == .slow ? 4 : 0.05), execute: work)
    }

    private static func body(of r: URLRequest) -> Data {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return Data() }
        s.open(); defer { s.close() }
        var out = Data(); var buffer = [UInt8](repeating: 0, count: 65_536)
        while true { let n = s.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; out.append(buffer, count: n) }
        return out
    }

    private static func answer(_ r: URLRequest, body: Data) -> (Int, String) {
        let path = r.url?.path ?? ""
        log.append("\(r.httpMethod ?? "GET") \(path)")
        let bearer = r.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
        let valid = bearer != nil && bearer == access
        if refresh == nil { refresh = UserDefaults.standard.string(forKey: refreshKey) }
        switch path {
        case "/v1/auth/status":
            return (200, #"{"registration":"open","emailVerification":true,"passwordReset":true,"providers":{"apple":false,"google":true,"passkeys":false,"github":true,"discord":true}}"#)
        case "/v1/auth/refresh":
            let sent = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["refreshToken"] as? String
            guard situation != .revoked, let sent, sent == refresh else { return (401, #"{"error":"session expired","reason":"expired"}"#) }
            refreshCount += 1
            access = "scs_\(UUID().uuidString)"
            refresh = "scr_\(UUID().uuidString)"
            let expires = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
            return (200, #"{"token":"\#(access!)","expiresAt":"\#(expires)","refreshToken":"\#(refresh!)","user":\#(profile)}"#)
        case "/v1/beta/status":
            let base = #""phase":"active","betaRequired":true,"maintenance":{"enabled":false,"message":"","until":null},"versions":{"minimum":null,"recommended":null,"latest":null,"notes":"","critical":false},"termsVersion":1"#
            if !valid {
                return bearer != nil && !oldBetaStatus ? (401, #"{"error":"session expired","reason":"expired"}"#) : (200, "{\(base),\"signedIn\":false}")
            }
            return (200, "{\(base),\"signedIn\":true,\"role\":\"owner\",\"access\":{\"status\":\"active\",\"expiresAt\":null,\"grantedAt\":null,\"label\":\"owner\"},\"hasAccess\":true,\"features\":{},\"limits\":{\"jobsPerDay\":50,\"parallelJobs\":2},\"termsAccepted\":true}")
        case "/v1/auth/logout": return (200, #"{"ok":true}"#)
        default: break
        }
        guard valid else { return (401, #"{"error":"unauthorized"}"#) }
        switch path {
        case "/v1/me": return (200, profile)
        case "/v1/sync/push": return (200, #"{"ok":true}"#)
        case "/v1/sync/changes": return (200, #"{"threads":[],"messages":[],"cursor":1,"hasMore":false}"#)
        case "/v1/sync/docs/push": return (200, #"{"ok":true}"#)
        case "/v1/sync/docs": return (200, #"{"docs":[],"cursor":1,"hasMore":false}"#)
        case "/v1/vault/secrets", "/v1/vault": return (200, #"{"items":[],"unreadable":0}"#)
        default: return (404, #"{"error":"not found"}"#)
        }
    }
}

// MARK: - Streaming answers without an AI provider

/// Streams a long, varied answer (headings, lists, a table, code, native components) at a realistic speed.
struct StreamDemoProvider: AIProvider {
    /// Model and thinking level of the last real request.
    @MainActor static var sent = "-"
    var id: ProviderID { .openAI }
    func connectionStatus() async -> ConnectionStatus { .connected(accountLabel: "Test") }
    func availableModels() async throws -> [AIModel] {
        // One model with thinking levels and one without; `-demo-model <slug>` selects one of them at launch.
        [CapabilityRegistry.shared.model(slug: "gpt-5", displayName: "Test-Modell", provider: .openAI, accessMode: .subscription),
         CapabilityRegistry.shared.model(slug: "gpt-4.1", displayName: "Test-Modell ohne Stufen", provider: .openAI, accessMode: .subscription)]
    }
    func usageInfo() async -> UsageSnapshot? { nil }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let short = (request.maxOutputTokens ?? 8_000) < 8_000   // helper requests (titles, prompt check)
        if !short {
            let level = request.model.thinkingLevel(for: request.reasoningEffort)?.rawValue ?? "-"
            Task { @MainActor in Self.sent = "\(request.model.slug)/\(level)" }
        }
        return AsyncThrowingStream { c in
            let task = Task {
                let has = TestHooks.arguments.contains
                let question = request.messages.last?.parts.compactMap { if case .text(let t) = $0 { t } else { nil } }.joined() ?? ""
                // `-demo-agents`: a plan with two agent tasks that depend on each other, then their short results.
                if has("-demo-agents"), question.contains("Your task (") {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    if Task.isCancelled { c.finish(throwing: CancellationError()); return }
                    c.yield(.textDelta(question.contains("Your task (Plan)") ? #"{"goal":"g","tasks":[{"id":"t1","agentRole":"planning","title":"Aufbau planen","instructions":"a","dependsOn":[]},{"id":"t2","agentRole":"coding","title":"Seite bauen","instructions":"b","dependsOn":["t1"]}]}"# : "Ergebnis des Agenten."))
                    c.yield(.completed(stopReason: "stop")); c.finish(); return
                }
                if short { c.yield(.textDelta("OK")); c.yield(.completed(stopReason: "stop")); c.finish(); return }
                // `-demo-think`: a pause before the first text. `-demo-search`: the events of a native web search. `-demo-fail`: an error.
                if has("-demo-think") { try? await Task.sleep(nanoseconds: 14_000_000_000) }
                if has("-demo-search") {
                    c.yield(.status(String(localized: "Searching the web…")))
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
                if Task.isCancelled { c.finish(throwing: CancellationError()); return }
                if has("-demo-fail") { c.finish(throwing: AIProviderError.usageLimitReached("Test-Limit erreicht.")); return }
                var rest = Substring(Self.answer)
                while !rest.isEmpty {
                    if Task.isCancelled { c.finish(throwing: CancellationError()); return }
                    c.yield(.textDelta(String(rest.prefix(14))))
                    rest = rest.dropFirst(14)
                    try? await Task.sleep(nanoseconds: has("-stream-slow") ? 1_500_000_000 : has("-stream-long") ? 70_000_000 : 25_000_000)
                }
                if has("-demo-search") {
                    c.yield(.sources([SourceRef(title: "Eins", url: "https://example.org/1"), SourceRef(title: "Zwei", url: "https://example.org/2")]))
                }
                c.yield(.completed(stopReason: "stop"))
                c.finish()
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    static let answer: String = {
        let section = { (n: Int) in """
        ## Abschnitt \(n)

        Dies ist ein längerer Absatz mit **fettem Text**, `Code` und genug Wörtern, damit er auf dem iPhone über mehrere Zeilen läuft und die Antwort dabei gleichmäßig wächst.

        - erster Punkt mit etwas Text
        - zweiter Punkt, der ein wenig länger ist und deshalb umbricht
        - dritter Punkt

        ```swift
        struct Beispiel\(n): View {
            @State private var wert = 0
            var body: some View {
                Text("Wert \\(wert)")
                    .onTapGesture { wert += 1 }
            }
        }
        ```

        | Name | Wert |
        |---|---|
        | Alpha | \(n) |
        | Beta | \(n * 2) |


        """ }
        let count = ProcessInfo.processInfo.arguments.contains("-stream-long") ? 30 : 7
        // A native component in the middle of the answer (placeholder while it streams, then the finished chart).
        let ui = """
        ```smartui
        {"type":"calculator","title":"Sparplan (Testdaten)","inputs":[{"id":"monthly","label":"Monatlich","value":100,"min":0,"max":1000,"step":10,"unit":"€"},{"id":"years","label":"Jahre","value":20,"min":1,"max":40,"step":1}],"outputs":[{"label":"Eingezahlt","formula":"monthly*years*12","unit":"€","decimals":0}],"chart":{"variable":"year","from":"0","to":"years","step":1,"style":"area","xLabel":"Jahr","unit":"€","series":[{"name":"Eingezahlt","formula":"monthly*12*year"}]}}
        ```


        """
        return "Hier ist die Antwort.\n\n" + section(1) + ui + (2...count).map(section).joined(separator: "\n") + "\nStreaming-Ende erreicht."
    }()
}

// MARK: - Scroll measurement

/// Watches the real scroll view of the chat on every display frame and counts what a person would see as jumping:
/// changes of direction and upward jumps while nobody touches the screen.
@MainActor
final class ScrollProbe: NSObject {
    static let shared = ScrollProbe()
    private weak var scroll: UIScrollView?
    private var link: CADisplayLink?
    private var last: CGFloat?
    private var extreme: CGFloat = 0
    private var direction = 0
    private(set) var reversals = 0
    private(set) var largestUp: CGFloat = 0
    private(set) var travelUp: CGFloat = 0
    /// Largest move and largest change of the content height between two frames without a touch.
    private(set) var jump: CGFloat = 0
    private(set) var swing: CGFloat = 0
    private var lastHeight: CGFloat?
    /// Frames later than 0.1 s after the one before: the main thread was busy (also when the test reads the screen).
    private(set) var gaps = 0
    private var lastTime: CFTimeInterval = 0
    private var frames = 0
    private var longest: CFTimeInterval = 0
    /// Rows of the chat built since the message was sent.
    static var rows = 0
    static var lists = 0
    private static var keys: [UUID: [AnyHashable]] = [:]
    /// Which part of a row's key changed (m l g r p), n = first time, s = nothing: the row itself was made again.
    private static var why: [String: Int] = [:]
    static func built(_ id: UUID, key: [AnyHashable]) {
        rows += 1
        let old = keys[id]
        keys[id] = key
        var changed = ""
        if let old {
            let names: [String] = ["m", "l", "g", "r", "p"]
            for i in names.indices where old[i] != key[i] { changed += names[i] }
            if changed.isEmpty { changed = "s" }
        } else {
            changed = "n"
        }
        let count: Int = why[changed] ?? 0
        why[changed] = count + 1
    }
    private var ignoreUntil: CFTimeInterval = 0
    /// Largest distance to the newest text while following.
    private(set) var worst: CGFloat = 0

    func attach(_ s: UIScrollView) {
        guard scroll !== s else { return }
        scroll = s
        reset()
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    func reset() { last = nil; direction = 0; reversals = 0; largestUp = 0; travelUp = 0; jump = 0; swing = 0; lastHeight = nil; gaps = 0; worst = 0; lastTime = 0; ignoreUntil = 0; frames = 0; longest = 0; Self.rows = 0; UITestDiagnostics.sidebarRenders = 0; UITestDiagnostics.chatRenders = 0 }

    static func focusComposer() {
        func find(_ v: UIView) -> UIView? {
            if (v as? UITextField)?.isEnabled == true || (v as? UITextView)?.isEditable == true { return v }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        for s in UIApplication.shared.connectedScenes { for w in (s as? UIWindowScene)?.windows ?? [] { if let f = find(w) { f.becomeFirstResponder(); return } } }
    }

    static func distance(_ s: UIScrollView) -> CGFloat {
        s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height - s.contentOffset.y
    }

    @objc private func tick() {
        guard let s = scroll, s.window != nil else { return }
        let y = s.contentOffset.y
        let now = CACurrentMediaTime()
        // After such a gap the text of the whole pause arrives at once; that says nothing about the scrolling.
        frames += 1
        if lastTime > 0 { longest = max(longest, now - lastTime) }
        if lastTime > 0, now - lastTime > 0.1 { gaps += 1; ignoreUntil = now + 0.6 }
        lastTime = now
        let measuresSpeed = now >= ignoreUntil
        if measuresSpeed { worst = max(worst, abs(Self.distance(s))) }
        defer { last = y; lastHeight = s.contentSize.height }
        if measuresSpeed, let h = lastHeight { swing = max(swing, abs(s.contentSize.height - h)) }
        guard let l = last, !s.isTracking, !s.isDecelerating else { extreme = y; direction = 0; return }
        // Up and down counts always, also right after a gap.
        if measuresSpeed { jump = max(jump, abs(y - l)) }
        if y < l { largestUp = max(largestUp, l - y); travelUp += l - y }
        // A change of direction counts once the content moved 6 pt the other way.
        if direction >= 0 {
            if y > extreme { extreme = y; direction = 1 } else if extreme - y > 6 { if direction == 1 { reversals += 1 }; direction = -1; extreme = y }
        } else {
            if y < extreme { extreme = y } else if y - extreme > 6 { reversals += 1; direction = 1; extreme = y }
        }
    }

    var summary: String {
        guard let s = scroll else { return "scroll=none" }
        let reasons: [String] = Self.why.keys.sorted().map { $0 + "=" + String(Self.why[$0] ?? 0) }
        let why = "lists:\(Self.lists),why:" + reasons.joined(separator: "/")
        return "scroll=rev:\(reversals),up:\(Int(largestUp)),upsum:\(Int(travelUp)),jump:\(Int(jump)),swing:\(Int(swing)),worst:\(Int(worst)),gaps:\(gaps),frames:\(frames),longest:\(Int(longest * 1000)),rows:\(Self.rows),\(why),side:\(UITestDiagnostics.sidebarRenders),chat:\(UITestDiagnostics.chatRenders),dist:\(Int(Self.distance(s))),off:\(Int(s.contentOffset.y)),h:\(Int(s.contentSize.height))"
    }
}

/// Placed inside the chat's scroll content; finds the enclosing scroll view.
struct ScrollProbeView: UIViewRepresentable {
    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var v: UIView? = superview
            while let cur = v { if let s = cur as? UIScrollView { ScrollProbe.shared.attach(s); return }; v = cur.superview }
        }
    }
    func makeUIView(context: Context) -> Finder { let f = Finder(); f.isUserInteractionEnabled = false; return f }
    func updateUIView(_ v: Finder, context: Context) {}
}
#endif
