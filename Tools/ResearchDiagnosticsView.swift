import SwiftUI
import Observation
import SmartCodeKit

/// Recent DeepSearch diagnostics (kept on this device, last 10 researches). No credentials are stored:
/// the engine logs provider names, queries, URLs and status codes only.
@Observable
@MainActor
final class ResearchDiagnosticsStore {
    static let shared = ResearchDiagnosticsStore()
    private(set) var runs: [ResearchDiagnostics] = []
    private let file: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        file = base.appendingPathComponent("research-diagnostics.json")
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let saved = try? d.decode([ResearchDiagnostics].self, from: data) { runs = saved }
    }

    func update(_ d: ResearchDiagnostics, final: Bool = false) {
        if let i = runs.firstIndex(where: { $0.id == d.id }) { runs[i] = d } else { runs.insert(d, at: 0) }
        if runs.count > 10 { runs.removeLast(runs.count - 10) }
        if final { save() }
    }

    func clear() { runs = []; save() }

    private func save() {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(runs) { try? data.write(to: file, options: [.atomic, .completeFileProtection]) }
    }
}

struct ResearchDiagnosticsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var checks: [ProviderCheck] = []
    @State private var checking = false

    struct ProviderCheck: Identifiable {
        let id = UUID()
        var name: String
        var state: ProviderState
        var status: Int?
        var hits: Int
        var milliseconds: Int
        var detail: String?
    }

    var body: some View {
        let store = ResearchDiagnosticsStore.shared
        List {
            SCSection {
                Button {
                    Task { await runChecks() }
                } label: {
                    HStack {
                        Label(String(localized: "Check search sources now"), systemImage: "antenna.radiowaves.left.and.right")
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking)
                ForEach(checks) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Image(systemName: c.state == .ok ? "checkmark.circle.fill" : c.state == .noResults ? "circle.dashed" : "xmark.octagon.fill")
                                .foregroundStyle(c.state == .ok ? theme.positive : c.state == .noResults ? theme.textTertiary : theme.negative)
                            Text(c.name).font(.system(size: 15, weight: .medium))
                            Spacer()
                            Text(c.state.title).font(.system(size: 13)).foregroundStyle(theme.textSecondary)
                        }
                        Text([c.status.map { "HTTP \($0)" }, String(localized: "\(c.hits) results"), "\(c.milliseconds) ms"].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(theme.textTertiary)
                        if let d = c.detail { Text(d).font(.system(size: 12)).foregroundStyle(theme.textSecondary) }
                    }
                }
            } header: {
                Text(String(localized: "API connection status"))
            } footer: {
                Text(String(localized: "Sends one real test search (\"Eiffel Tower\") to every active source. Paid search APIs and the AI provider's web search may count this request."))
            }

            if store.runs.isEmpty {
                SCSection { Text(String(localized: "No research yet.")).foregroundStyle(theme.textSecondary) }
            }
            ForEach(store.runs) { run in
                SCSection {
                    NavigationLink { ResearchRunDetailView(run: run) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(run.question).font(.system(size: 15, weight: .medium)).lineLimit(2)
                            Text(summary(run)).font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        }
                    }
                }
            }
            if !store.runs.isEmpty {
                SCSection {
                    Button(String(localized: "Delete diagnostics"), role: .destructive) { store.clear() }
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "DeepSearch diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func summary(_ r: ResearchDiagnostics) -> String {
        let secs = Int((r.finishedAt ?? Date()).timeIntervalSince(r.startedAt))
        let ok = r.fetches.filter(\.ok).count
        return String(localized: "\(r.mode.title) · \(r.queries.count) searches · \(r.found.count) URLs · \(ok) read · \(r.errors.count) errors · \(secs) s")
    }

    private func runChecks() async {
        checking = true
        defer { checking = false }
        checks = []
        let model = app.usableModels.first { $0.capabilities.contains(.webSearch) }
        let list = await ResearchService.providers(settings: app.settings.data, credentials: app.credentials, searchModel: model,
                                                   engine: app.engine, limits: app.settings.data.costLimits, tally: ResearchUsageTally())
        if list.isEmpty {
            checks = [ProviderCheck(name: String(localized: "No search source active"), state: .skipped, status: nil, hits: 0, milliseconds: 0, detail: nil)]
            return
        }
        for p in list {
            let started = Date()
            do {
                let hits = try await p.search(p.role == .scholarly ? "Eiffel Tower engineering" : "Eiffel Tower", language: "en", page: 0)
                checks.append(ProviderCheck(name: p.displayName, state: hits.isEmpty ? .noResults : .ok, status: 200, hits: hits.count,
                                            milliseconds: Int(Date().timeIntervalSince(started) * 1000), detail: hits.first?.url.host))
            } catch {
                let e = SearchError.from(error, provider: p.displayName)
                checks.append(ProviderCheck(name: p.displayName, state: e.state, status: e.httpStatus, hits: 0,
                                            milliseconds: Int(Date().timeIntervalSince(started) * 1000), detail: e.localizedDescription))
            }
        }
    }
}

struct ResearchRunDetailView: View {
    @Environment(\.appTheme) private var theme
    let run: ResearchDiagnostics

    var body: some View {
        List {
            SCSection {
                row(String(localized: "Depth"), run.mode.title)
                row(String(localized: "Duration"), "\(Int((run.finishedAt ?? Date()).timeIntervalSince(run.startedAt))) s")
                row(String(localized: "Tokens"), run.tokens.formatted())
                if run.costUSD > 0 { row(String(localized: "Cost"), "$" + run.costUSD.formatted(.number.precision(.fractionLength(3)))) }
                row(String(localized: "Active agents"), run.activeAgents.map(\.title).joined(separator: ", ").isEmpty ? "–" : run.activeAgents.map(\.title).joined(separator: ", "))
                row(String(localized: "Active workers"), String(run.activeWorkers))
            } header: { Text(run.question) }

            SCSection {
                ForEach(run.providers) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(p.name).font(.system(size: 14, weight: .medium)); Spacer(); Text(p.state.title).font(.system(size: 12.5)).foregroundStyle(theme.textSecondary) }
                        Text(String(localized: "\(p.queries) searches · \(p.hits) results") + (p.lastHTTPStatus.map { " · HTTP \($0)" } ?? ""))
                            .font(.system(size: 12)).foregroundStyle(theme.textTertiary)
                        if let e = p.lastError { Text(e).font(.system(size: 12)).foregroundStyle(theme.negative) }
                    }
                }
            } header: { Text(String(localized: "Search sources")) }

            SCSection {
                ForEach(Array(run.queries.suffix(150).enumerated()), id: \.offset) { _, q in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(q.query + (q.language.map { " [\($0)]" } ?? "")).font(.system(size: 13.5))
                        Text([q.provider, q.httpStatus.map { "HTTP \($0)" }, String(localized: "\(q.hits) results, \(q.newURLs) new"), "\(q.milliseconds) ms"]
                            .compactMap { $0 }.joined(separator: " · ") + (q.error.map { " · " + $0 } ?? ""))
                            .font(.system(size: 11.5)).foregroundStyle(q.error == nil ? theme.textTertiary : theme.negative)
                    }
                }
            } header: { Text(String(localized: "Searches (\(run.queries.count))")) }

            SCSection {
                ForEach(Array(run.fetches.suffix(200).enumerated()), id: \.offset) { _, f in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: f.ok ? "checkmark" : "xmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(f.ok ? theme.positive : theme.negative)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.url).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Text([f.status.map { "HTTP \($0)" }, f.reason, "\(f.milliseconds) ms"].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundStyle(theme.textTertiary)
                        }
                    }
                }
            } header: { Text(String(localized: "Page downloads (\(run.fetches.filter(\.ok).count) of \(run.fetches.count) read)")) }

            SCSection {
                ForEach(Array(run.filtered.suffix(200).enumerated()), id: \.offset) { _, f in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.url).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Text(f.reason).font(.system(size: 11)).foregroundStyle(theme.textTertiary)
                    }
                }
            } header: { Text(String(localized: "Filtered out (\(run.filtered.count))")) }

            SCSection {
                ForEach(Array(run.found.prefix(300).enumerated()), id: \.offset) { _, u in
                    Text(u).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                }
            } header: { Text(String(localized: "Found URLs (\(run.found.count))")) }

            if !run.errors.isEmpty {
                SCSection {
                    ForEach(Array(run.errors.enumerated()), id: \.offset) { _, e in Text(e).font(.system(size: 12.5)).foregroundStyle(theme.negative) }
                } header: { Text(String(localized: "Errors")) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Research details"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(theme.textSecondary).multilineTextAlignment(.trailing) }
    }
}

/// Running and recent background work: task IDs, server job IDs, state, reconnects, reasons, network and backend.
struct BackgroundDiagnosticsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme

    var body: some View {
        let manager = BackgroundTaskManager.shared
        List {
            SCSection {
                row(String(localized: "Network"), NetworkMonitor.shared.isOnline ? String(localized: "online") : String(localized: "offline"))
                row(String(localized: "Worker Server"), app.worker.isConnected ? String(localized: "connected") : String(localized: "not connected"))
                row(String(localized: "Chats streaming now"), String(app.streamingChatCount))
                row(String(localized: "Active background tasks"), String(manager.activeJobs.count))
            } header: { Text(String(localized: "Connection")) }

            if manager.jobs.isEmpty {
                SCSection { Text(String(localized: "No background work yet.")).foregroundStyle(theme.textSecondary) }
            }
            ForEach(manager.jobs) { job in
                SCSection {
                    row(String(localized: "State"), job.state.title)
                    row(String(localized: "Task ID"), job.id.uuidString.prefix(8).lowercased() + "…")
                    if let server = job.serverJobID { row(String(localized: "Server job"), String(server.prefix(18)) + "…") }
                    row(String(localized: "Duration"), "\(Int(job.elapsed)) s")
                    row(String(localized: "Last real event"), String(localized: "\(Int(Date().timeIntervalSince(job.lastActivity))) s ago"))
                    if job.characters > 0 { row(String(localized: "Characters received"), job.characters.formatted()) }
                    if job.discovered > 0 { row(String(localized: "Pages"), "\(job.fetched) / \(job.discovered)") }
                    if job.reconnects > 0 { row(String(localized: "Reconnects"), String(job.reconnects)) }
                    if let reason = job.reason { row(String(localized: "Reason"), reason) }
                } header: {
                    Text(job.title)
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Background tasks"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(theme.textSecondary).multilineTextAlignment(.trailing) }
    }
}
