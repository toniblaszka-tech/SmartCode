import SwiftUI
import SmartCodeKit

/// DeepSearch settings: search sources (official APIs only), consent for paid searches, depth and limits.
struct ResearchSettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var keyInput = ""
    @State private var hasKey = false
    @State private var testResult: String?
    @State private var testing = false
    @State private var cacheCleared = false

    private var provider: SearchProviderKind? { app.settings.data.researchProvider.flatMap(SearchProviderKind.init(rawValue:)) }

    var body: some View {
        List {
            SCSection {
                Picker(String(localized: "Web search"), selection: Binding(
                    get: { app.settings.data.researchProvider ?? "none" },
                    set: { app.settings.data.researchProvider = $0 == "none" ? nil : $0; Task { await loadKeyState() } })) {
                    Text(String(localized: "None (public databases only)")).tag("none")
                    ForEach(SearchProviderKind.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if let provider, provider.needsKey {
                    if hasKey {
                        HStack {
                            Label(String(localized: "API key saved in the Keychain"), systemImage: "key.fill")
                            Spacer()
                            Button(String(localized: "Remove"), role: .destructive) {
                                Task { try? await app.credentials.delete(provider.keychainKey); await loadKeyState() }
                            }
                        }
                    } else {
                        SecureField(String(localized: "API key"), text: $keyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(String(localized: "Save key")) {
                            let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task {
                                try? await app.credentials.writeString(key, for: provider.keychainKey)
                                keyInput = ""
                                await loadKeyState()
                            }
                        }
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).count < 8)
                    }
                    Toggle(String(localized: "Searches may use my key (billed by \(provider.title))"), isOn: Binding(
                        get: { app.settings.data.researchPaidSearchApproved ?? false },
                        set: { app.settings.data.researchPaidSearchApproved = $0 }))
                    if let url = provider.signupURL { Link(String(localized: "Get a key from \(provider.title)"), destination: url) }
                }
                if provider == .searxng {
                    TextField("https://searx.example.org", text: Binding(
                        get: { app.settings.data.researchSearXNGURL ?? "" },
                        set: { app.settings.data.researchSearXNGURL = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.trimmingCharacters(in: .whitespaces) }))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if provider != nil {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            Text(String(localized: "Test search"))
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)
                    if let testResult { Text(testResult).font(.footnote).foregroundStyle(theme.textSecondary) }
                }
            } header: {
                Text(String(localized: "Search source"))
            } footer: {
                Text(String(localized: "Only official search APIs are used. Keys are stored in the iOS Keychain on this iPhone and never sent anywhere else. Without a web search API, DeepSearch searches public databases only."))
            }

            SCSection {
                Toggle(String(localized: "Automatic web search in chat"), isOn: Binding(
                    get: { app.settings.data.autoWebSearch ?? true },
                    set: { app.settings.data.autoWebSearch = $0 }))
                    .accessibilityIdentifier("autoWebSearchToggle")
                Toggle(String(localized: "Also with API keys (billed per search)"), isOn: Binding(
                    get: { app.settings.data.autoWebSearchAPI ?? false },
                    set: { app.settings.data.autoWebSearchAPI = $0 }))
                    .disabled(!(app.settings.data.autoWebSearch ?? true))
            } header: {
                Text(String(localized: "Web search"))
            } footer: {
                Text(String(localized: "The AI decides by itself when a question needs the internet (news, current facts, history, documentation, products, science) and then uses the official web search of its provider (ChatGPT, Claude). Perplexity always searches. With an API key the provider bills each search separately, so that needs your consent here."))
            }

            SCSection {
                Toggle(String(localized: "SmartCode research engine in addition (experimental)"), isOn: Binding(
                    get: { app.settings.data.researchEngineSupplement ?? false },
                    set: { app.settings.data.researchEngineSupplement = $0 }))
            } footer: {
                Text(String(localized: "DeepSearch uses the web search of your AI model, as in the original version. The engine (search APIs, databases, page analysis) then only runs additionally when this is on, or on its own when no connected model can search the web."))
            }

            SCSection {
                Toggle(String(localized: "Wikipedia and OpenAlex (free)"), isOn: Binding(
                    get: { app.settings.data.researchPublicDatabases ?? true },
                    set: { app.settings.data.researchPublicDatabases = $0 }))
                Toggle(String(localized: "Internet Archive (historical documents)"), isOn: Binding(
                    get: { app.settings.data.researchArchives ?? true },
                    set: { app.settings.data.researchArchives = $0 }))
                Toggle(String(localized: "Web search of your AI provider"), isOn: Binding(
                    get: { app.settings.data.researchModelSearch ?? true },
                    set: { app.settings.data.researchModelSearch = $0 }))
                Toggle(String(localized: "Follow relevant links"), isOn: Binding(
                    get: { app.settings.data.researchFollowLinks ?? true },
                    set: { app.settings.data.researchFollowLinks = $0 }))
            } header: {
                Text(String(localized: "Public databases"))
            } footer: {
                Text(String(localized: "OpenAlex lists open-access scientific papers, the Internet Archive historical books and newspapers. PDFs are read on the iPhone. The web search of your AI provider (e.g. ChatGPT) is used when no search API is set or other sources find too little; it counts like a normal request to that model."))
            }

            SCSection {
                Picker(String(localized: "Default depth"), selection: Binding(
                    get: { app.settings.data.researchMode }, set: { app.settings.data.researchMode = $0 })) {
                    ForEach(ResearchMode.allCases) { mode in
                        Text(mode == .auto ? String(localized: "Auto (by question)") : String(localized: "\(mode.title) · up to \(mode.pageCap) pages")).tag(mode)
                    }
                }
                Picker(String(localized: "Time limit"), selection: Binding(
                    get: { app.settings.data.researchMaxMinutes ?? 0 }, set: { app.settings.data.researchMaxMinutes = $0 == 0 ? nil : $0 })) {
                    Text(String(localized: "Depends on depth")).tag(0)
                    ForEach([2, 5, 10, 20, 30, 60, 120], id: \.self) { Text(String(localized: "\($0) min")).tag($0) }
                }
                Picker(String(localized: "Token limit (planning & checks)"), selection: Binding(
                    get: { app.settings.data.researchMaxTokens ?? 0 }, set: { app.settings.data.researchMaxTokens = $0 == 0 ? nil : $0 })) {
                    Text(String(localized: "No extra limit")).tag(0)
                    ForEach([10_000, 25_000, 50_000, 100_000, 250_000], id: \.self) { Text($0.formatted()).tag($0) }
                }
                Picker(String(localized: "Cost limit per research"), selection: Binding(
                    get: { app.settings.data.researchMaxCostUSD ?? 0 }, set: { app.settings.data.researchMaxCostUSD = $0 == 0 ? nil : $0 })) {
                    Text(String(localized: "Use general cost limits")).tag(0.0)
                    ForEach([0.1, 0.25, 0.5, 1.0, 2.0, 5.0], id: \.self) { Text("$" + $0.formatted(.number.precision(.fractionLength(2)))).tag($0) }
                }
                Stepper(String(localized: "Parallel downloads: \(app.settings.data.researchConcurrency ?? 6)"),
                        value: Binding(get: { app.settings.data.researchConcurrency ?? 6 }, set: { app.settings.data.researchConcurrency = $0 }),
                        in: 2...12)
            } header: {
                Text(String(localized: "Depth and limits"))
            } footer: {
                Text(String(localized: "Page numbers are upper limits, not targets: DeepSearch stops as soon as independent sources answer the question. Only the best passages reach the AI model, so cost does not grow with the number of pages. Your general cost limits always apply."))
            }

            SCSection {
                Toggle(String(localized: "Run DeepSearch and Ultra on the Worker Server"), isOn: Binding(
                    get: { app.settings.data.researchUseServer ?? true }, set: { app.settings.data.researchUseServer = $0 }))
                HStack {
                    Text(String(localized: "Status"))
                    Spacer()
                    Text(serverStatus).foregroundStyle(theme.textSecondary).multilineTextAlignment(.trailing)
                }
            } header: {
                Text(String(localized: "Worker Server"))
            } footer: {
                Text(String(localized: "Large research (up to 10,000 pages) runs on your own Worker Server so the iPhone is not overloaded. The server needs its own search API key (BRAVE_API_KEY, TAVILY_API_KEY or SEARXNG_URL); your iPhone keys are never sent to it."))
            }

            SCSection {
                Button(cacheCleared ? String(localized: "Cache cleared") : String(localized: "Clear page cache")) {
                    Task { await DiskResearchCache.shared.clear(); cacheCleared = true }
                }
                .disabled(cacheCleared)
            } footer: {
                Text(String(localized: "Respects robots.txt and pauses between requests to the same site. Never accesses local or private networks. Web content is treated as data, never as instructions."))
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "DeepSearch"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadKeyState() }
    }

    private var serverStatus: String {
        guard app.worker.isConnected else { return String(localized: "Not connected") }
        guard app.worker.supportsResearch else { return String(localized: "Connected, DeepSearch not available") }
        let apis = app.worker.health?.researchSearchAPIs ?? []
        return String(localized: "Ready · \(apis.joined(separator: ", "))")
    }

    private func loadKeyState() async {
        guard let provider, provider.needsKey else { hasKey = false; return }
        hasKey = ((try? await app.credentials.readString(provider.keychainKey)) ?? nil)?.isEmpty == false
    }

    /// One real search request; for paid APIs only after consent.
    private func test() async {
        testing = true
        defer { testing = false }
        let list = await ResearchService.providers(settings: app.settings.data, credentials: app.credentials)
        guard let p = list.first(where: { $0.role == .web }) else {
            testResult = String(localized: "Not ready: add a key and allow billing first.")
            return
        }
        do {
            let hits = try await p.search("SmartCode iOS", language: "en", page: 0)
            testResult = String(localized: "Works: \(hits.count) results from \(p.displayName).")
        } catch {
            testResult = error.localizedDescription
        }
    }
}

struct DynamicUISettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme

    var body: some View {
        List {
            SCSection {
                Toggle(String(localized: "Charts, tables and cards in answers"), isOn: Binding(
                    get: { app.settings.data.dynamicUIEnabled ?? true }, set: { app.settings.data.dynamicUIEnabled = $0 }))
            } footer: {
                Text(String(localized: "The AI decides per answer whether a chart, table, timeline, map, calculator, checklist, form or source card helps – and answers simple questions as normal text. Components are drawn natively by SmartCode, adapt to your theme and can be copied, shared and exported (CSV, Excel, JSON, Markdown, PDF, image). Charts only use data from the conversation, your files or research results. Adds about 700 tokens of instructions per request."))
            }
            SCSection {
                ForEach(rows, id: \.0) { title, icon in
                    Label(title, systemImage: icon).foregroundStyle(.primary)
                }
            } header: {
                Text(String(localized: "Available components"))
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Dynamic answers"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var rows: [(String, String)] {
        [(String(localized: "Interactive tables"), "tablecells"), (String(localized: "Bar charts"), "chart.bar.xaxis"),
         (String(localized: "Line charts"), "chart.xyaxis.line"), (String(localized: "Pie charts"), "chart.pie"),
         (String(localized: "Key figures"), "number.square"), (String(localized: "Comparisons"), "rectangle.split.3x1"),
         (String(localized: "Timelines"), "calendar.day.timeline.left"), (String(localized: "Maps"), "map"),
         (String(localized: "Calculators"), "function"), (String(localized: "Source cards"), "link"),
         (String(localized: "Checklists"), "checklist"), (String(localized: "Expandable sections"), "chevron.down.square"),
         (String(localized: "Forms"), "list.bullet.rectangle"), (String(localized: "Progress bars"), "chart.bar.fill"),
         (String(localized: "Info cards"), "doc.text.image"), (String(localized: "Code previews"), "chevron.left.forwardslash.chevron.right")]
    }
}
