import SwiftUI
import UIKit
import SmartCodeKit

// MARK: - Controls (pause / cancel) passed down from the chat

struct ResearchActions {
    var pause: () -> Void
    var resume: () -> Void
    var cancel: () -> Void
}

private struct ResearchActionsKey: EnvironmentKey { static let defaultValue: ResearchActions? = nil }

extension EnvironmentValues {
    var researchActions: ResearchActions? {
        get { self[ResearchActionsKey.self] }
        set { self[ResearchActionsKey.self] = newValue }
    }
}

extension StoredMessage {
    /// DeepSearch state stored with the answer (progress, sources, fact check).
    var research: ResearchProgress? { ResearchStore.decode(researchRaw) }
}

enum ResearchStore {
    private final class Box { let value: ResearchProgress?; init(_ v: ResearchProgress?) { value = v } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 60; return c }()

    static func decode(_ raw: String?) -> ResearchProgress? {
        guard let raw else { return nil }
        if let hit = cache.object(forKey: raw as NSString) { return hit.value }
        let value = ResearchProgress.decode(raw)
        cache.setObject(Box(value), forKey: raw as NSString)
        return value
    }
}

/// Turns `[S3]` citations into tappable links to the original source.
enum ResearchCitations {
    static func linkify(_ text: String, sources: [ResearchSource]) -> String {
        guard !sources.isEmpty, text.contains("[S") else { return text }
        let byID = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.url) })
        guard let regex = try? NSRegularExpression(pattern: #"\[S(\d{1,3})\](?!\()"#) else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let id = Int(ns.substring(with: m.range(at: 1))) ?? 0
            if let url = byID[id], let safe = UIParser.safeURL(url) {
                out += "[\\[\(id)\\]](\(safe.absoluteString.replacingOccurrences(of: ")", with: "%29")))"
            } else {
                out += ns.substring(with: m.range)
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}

// MARK: - Live research card

struct ResearchCard: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.researchActions) private var actions
    let progress: ResearchProgress
    let answerText: String
    let live: Bool
    @State private var expanded = false
    @State private var pauseRequested = false
    @State private var exportFile: ExportFile?

    private var paused: Bool { progress.phase == .paused || pauseRequested }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let failure = progress.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("researchFailure")
            }
            if live && progress.isRunning { liveStats }
            if expanded {
                details
                    .transition(AnimationManager.expandTransition)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hairline))
        .motion(.expand, value: expanded)
        .onChange(of: progress.phase) { _, phase in if phase != .paused && phase != .fetching { pauseRequested = false } }
        .sheet(item: $exportFile) { f in ActivityShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
        .accessibilityIdentifier("researchCard")
    }

    private var header: some View {
        Button {
            Haptics.tap()
            AnimationManager.animate(.expand) { expanded.toggle() }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(theme.surfaceRaised).frame(width: 30, height: 30)
                    if live && progress.isRunning && !paused {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(live && progress.isRunning ? progress.phase.title : summaryTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                        .contentTransition(.opacity)
                    TimelineView(.periodic(from: .now, by: live && progress.isRunning ? 1 : 3_600)) { _ in
                        Text(subtitle).font(.system(size: 12.5)).foregroundStyle(theme.textSecondary).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.textTertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(live ? progress.phase.title : summaryTitle)
    }

    private var icon: String {
        switch progress.phase {
        case .cancelled: return "stop.circle"
        case .failed: return "exclamationmark.triangle"
        case .paused: return "pause.fill"
        default: return progress.mode.icon
        }
    }

    private var summaryTitle: String {
        switch progress.phase {
        case .cancelled: return String(localized: "DeepSearch cancelled")
        case .failed: return String(localized: "DeepSearch failed")
        default:
            if progress.nativeSearch == true { return String(localized: "Deep Research: \(progress.used) sources") }
            return String(localized: "\(progress.mode.title): \(progress.used) sources")
        }
    }

    private var subtitle: String {
        let time = Duration.seconds(progress.elapsed.rounded()).formatted(.time(pattern: .minuteSecond))
        var parts = [time]
        if progress.nativeSearch == true {
            parts.append(progress.searchProviders.first ?? "")
            if progress.used > 0 { parts.append(String(localized: "\(progress.used) sources")) }
        } else {
            parts.append(String(localized: "\(progress.fetched) pages read"))
        }
        if live, progress.isRunning, let eta = progress.etaSeconds, eta > 5, progress.phase == .fetching {
            parts.append(String(localized: "≈ \(Duration.seconds(eta.rounded()).formatted(.time(pattern: .minuteSecond))) left"))
        }
        if progress.runsOnServer { parts.append(String(localized: "Worker Server")) }
        return parts.joined(separator: " · ")
    }

    private var liveStats: some View {
        VStack(alignment: .leading, spacing: 10) {
            if progress.nativeSearch != true {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                stat(String(localized: "Discovered"), progress.discovered)
                stat(String(localized: "Retrieved"), progress.fetched)
                stat(String(localized: "Analysed"), progress.analyzed)
                stat(String(localized: "Searches"), progress.queries)
                stat(String(localized: "Workers"), progress.activeWorkers)
                stat(String(localized: "Sources"), progress.used)
            }
            }
            if !progress.activeAgents.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(progress.activeAgents, id: \.self) { a in
                            Label(a.title, systemImage: a.icon)
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(theme.surfaceRaised, in: Capsule())
                        }
                    }
                }
            }
            providerChips
            if let last = progress.executedQueries?.last {
                Text(String(localized: "Last search: \(last)")).font(.system(size: 12)).foregroundStyle(theme.textSecondary).lineLimit(2)
            }
            if let t = progress.tokens, t > 0 {
                Text(costLine(tokens: t)).font(.system(size: 11.5)).foregroundStyle(theme.textTertiary)
            }
            if let actions {
                HStack(spacing: 8) {
                    Button {
                        Haptics.tap()
                        if paused { pauseRequested = false; actions.resume() } else { pauseRequested = true; actions.pause() }
                    } label: {
                        Label(paused ? String(localized: "Resume") : String(localized: "Pause"), systemImage: paused ? "play.fill" : "pause.fill")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityIdentifier("researchPauseButton")
                    Button(role: .destructive) { Haptics.warning(); actions.cancel() } label: {
                        Label(String(localized: "Cancel"), systemImage: "xmark")
                    }
                    .accessibilityIdentifier("researchCancelButton")
                }
                .font(.system(size: 13, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.primary)
            }
        }
        .transition(.opacity)
    }

    /// Real status per search source (results, no results, key invalid, limit, network, timeout).
    @ViewBuilder
    private var providerChips: some View {
        if let list = progress.providerStatus, !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(list) { p in
                        HStack(spacing: 4) {
                            Circle().fill(color(p.state)).frame(width: 6, height: 6)
                            Text(p.name).font(.system(size: 11.5, weight: .medium))
                            Text(p.state == .ok ? "\(p.hits)" : p.state.title).font(.system(size: 11)).foregroundStyle(theme.textTertiary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(theme.surfaceRaised, in: Capsule())
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func color(_ state: ProviderState) -> Color {
        switch state {
        case .ok: return theme.positive
        case .waiting, .skipped, .noResults: return theme.textTertiary
        default: return theme.negative
        }
    }

    private func costLine(tokens: Int) -> String {
        var s = String(localized: "\(tokens) tokens for planning and checking")
        if let c = progress.costUSD, c > 0 { s += " · ≈ $" + c.formatted(.number.precision(.fractionLength(2...3))) }
        return s
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.formatted()).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
                .motion(.quick, value: value)
            Text(label).font(.system(size: 11)).foregroundStyle(theme.textTertiary)
        }
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            if (!progress.isRunning || !live) && progress.nativeSearch != true {
                Text(String(localized: "\(progress.discovered) discovered · \(progress.fetched) retrieved · \(progress.analyzed) analysed · \(progress.duplicates) duplicates · \(progress.skipped) skipped (robots.txt, type) · \(progress.failed) failed"))
                    .font(.system(size: 12)).foregroundStyle(theme.textSecondary)
            }
            if let note = progress.note {
                Label(note, systemImage: "info.circle").font(.system(size: 12.5)).foregroundStyle(theme.textSecondary)
            }
            if !progress.searchProviders.isEmpty {
                Text(String(localized: "Search: \(progress.searchProviders.joined(separator: ", "))")).font(.system(size: 12)).foregroundStyle(theme.textTertiary)
            }
            if live && progress.isRunning && !progress.current.isEmpty {
                section(String(localized: "Processing now")) {
                    ForEach(progress.current, id: \.self) { url in
                        Text(URL(string: url)?.host.map { $0 + (URL(string: url)?.path ?? "") } ?? url)
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.textSecondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            if !progress.isRunning || !live { providerChips }
            if let queries = progress.executedQueries, !queries.isEmpty {
                section(String(localized: "Searches (\(queries.count))")) {
                    ForEach(Array(queries.suffix(25).enumerated()), id: \.offset) { _, q in
                        Text(q).font(.system(size: 12)).foregroundStyle(theme.textSecondary).lineLimit(2)
                    }
                }
            }
            if !progress.subQuestions.isEmpty {
                section(String(localized: "Research plan")) {
                    ForEach(Array(progress.subQuestions.enumerated()), id: \.offset) { i, q in
                        Text("\(i + 1). \(q)").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !progress.claims.isEmpty {
                section(String(localized: "Fact check")) {
                    ForEach(progress.claims) { c in ClaimRow(claim: c) }
                }
            }
            if !progress.steps.isEmpty {
                section(String(localized: "Steps")) {
                    ForEach(progress.steps.suffix(40)) { s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: s.agent.icon).font(.system(size: 11)).foregroundStyle(theme.textTertiary).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                Text(s.agent.title + " · " + s.at.formatted(date: .omitted, time: .standard))
                                    .font(.system(size: 11)).foregroundStyle(theme.textTertiary)
                            }
                        }
                    }
                }
            }
            if !progress.isRunning || !live {
                exportRow
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.textSecondary).textCase(.uppercase)
            content()
        }
    }

    private var exportRow: some View {
        Menu {
            Button { share(Data(ResearchExport.markdown(progress, answer: answerText).utf8), "md") } label: { Label("Markdown", systemImage: "text.alignleft") }
            Button { if let d = ResearchExport.json(progress, answer: answerText) { share(d, "json") } } label: { Label("JSON", systemImage: "curlybraces") }
            Button { share(Data(UIExport.csv(ResearchExport.sourceTable(progress)).utf8), "csv") } label: { Label(String(localized: "Sources as CSV"), systemImage: "tablecells") }
            Button { share(UIExport.xlsx(ResearchExport.sourceTable(progress), sheetName: String(localized: "Sources")), "xlsx") } label: {
                Label(String(localized: "Sources as Excel"), systemImage: "tablecells.badge.ellipsis")
            }
            Button { if let d = ResearchExport.pdf(progress, answer: answerText, theme: theme) { share(d, "pdf") } } label: {
                Label("PDF", systemImage: "doc.richtext")
            }
            Button { UIPasteboard.general.string = ResearchExport.markdown(progress, answer: answerText); Haptics.tap() } label: {
                Label(String(localized: "Copy"), systemImage: "doc.on.doc")
            }
        } label: {
            Label(String(localized: "Export research"), systemImage: "square.and.arrow.up")
                .font(.system(size: 13, weight: .medium))
        }
    }

    private func share(_ data: Data, _ ext: String) {
        let name = "DeepSearch-" + SourceReview.dayString(progress.startedAt) + "." + ext
        if let url = DynamicExport.write(data, name: name) { exportFile = ExportFile(url: url) }
    }
}

struct ClaimRow: View {
    @Environment(\.appTheme) private var theme
    let claim: ResearchClaim

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(claim.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                let refs = (claim.supporting.map { "S\($0)" } + claim.contradicting.map { "−S\($0)" }).joined(separator: " ")
                Text([statusTitle, refs.isEmpty ? nil : refs, claim.note].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(theme.textTertiary)
            }
        }
    }

    private var symbol: String {
        switch claim.status {
        case .confirmed: return "checkmark.seal.fill"
        case .single: return "1.circle"
        case .disputed: return "exclamationmark.triangle.fill"
        case .outdated: return "clock.arrow.circlepath"
        case .unverified: return "questionmark.circle"
        }
    }

    private var color: Color {
        switch claim.status {
        case .confirmed: return theme.positive
        case .disputed: return theme.negative
        default: return theme.textTertiary
        }
    }

    private var statusTitle: String {
        switch claim.status {
        case .confirmed: return String(localized: "Confirmed")
        case .single: return String(localized: "One source only")
        case .disputed: return String(localized: "Disputed")
        case .outdated: return String(localized: "Possibly outdated")
        case .unverified: return String(localized: "Not verifiable")
        }
    }
}

/// Verified source list under a DeepSearch answer.
struct ResearchSourcesView: View {
    @Environment(\.appTheme) private var theme
    let progress: ResearchProgress
    @State private var showAll = false

    var body: some View {
        let sources = showAll ? progress.sources : Array(progress.sources.prefix(6))
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Sources")).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textSecondary)
            ForEach(sources) { s in
                if let url = UIParser.safeURL(s.url) {
                    SourceLinkRow(number: String(s.id), title: s.title, url: url, publisher: s.publisher, published: s.published,
                                  accessed: SourceReview.dayString(s.accessed),
                                  badge: s.tier.title + (s.corroboration > 0 ? " · " + String(localized: "confirmed by \(s.corroboration) other sites") : " · " + String(localized: "not confirmed elsewhere")))
                }
            }
            if progress.sources.count > sources.count {
                Button(String(localized: "Show all \(progress.sources.count) sources")) { AnimationManager.animate(.expand) { showAll = true } }
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .padding(.top, 4)
        .accessibilityIdentifier("researchSources")
    }
}

// MARK: - Export

enum ResearchExport {
    static func sourceTable(_ p: ResearchProgress) -> UIExport.Tabular {
        UIExport.Tabular(header: ["id", "title", "url", "publisher", "published", "retrieved", "type", "quality", "confirmed by other domains"],
                         rows: p.sources.map { ["S\($0.id)", $0.title, $0.url, $0.publisher, $0.published ?? "", SourceReview.dayString($0.accessed),
                                                $0.tier.rawValue, String(format: "%.2f", $0.quality), String($0.corroboration)] })
    }

    static func markdown(_ p: ResearchProgress, answer: String) -> String {
        var s = "# \(p.question)\n\n\(answer)\n\n## " + String(localized: "Sources") + "\n\n"
        for src in p.sources {
            s += "- [S\(src.id)] [\(src.title)](\(src.url)) – \(src.publisher)"
            if let d = src.published { s += ", " + String(localized: "published \(d)") }
            s += ", " + String(localized: "retrieved \(SourceReview.dayString(src.accessed))") + "\n"
        }
        if !p.claims.isEmpty {
            s += "\n## " + String(localized: "Fact check") + "\n\n"
            for c in p.claims { s += "- **\(c.status.rawValue)**: \(c.text)" + (c.supporting.isEmpty ? "" : " (" + c.supporting.map { "S\($0)" }.joined(separator: ", ") + ")") + "\n" }
        }
        s += "\n_" + String(localized: "\(p.mode.title): \(p.fetched) pages read, \(p.analyzed) analysed, \(p.used) sources used.") + "_\n"
        return s
    }

    static func json(_ p: ResearchProgress, answer: String) -> Data? {
        struct Export: Encodable { var answer: String; var research: ResearchProgress }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return try? e.encode(Export(answer: answer, research: p))
    }

    @MainActor
    static func pdf(_ p: ResearchProgress, answer: String, theme: AppTheme) -> Data? {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(p.question).font(.system(size: 20, weight: .semibold, design: theme.displayDesign))
            MarkdownView(text: ResearchCitations.linkify(answer, sources: p.sources))
            ResearchSourcesView(progress: p)
        }
        return DynamicExport.pdf(view, theme: theme, scheme: .light)
    }
}
