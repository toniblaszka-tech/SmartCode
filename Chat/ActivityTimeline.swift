import SwiftUI
import SmartCodeKit

extension StoredMessage {
    /// Steps, working time and outcome of this answer (stored with the message, synced with the account).
    var workLog: WorkLog? {
        get { WorkLogCache.decode(activityRaw) }
        set { activityRaw = newValue?.encoded(); activitySynced = nil }
    }
    var activity: [ActivityEntry] { workLog?.steps ?? [] }

    /// The app ended while this answer was written: not failed, it goes on from here.
    func markCutOff() {
        isComplete = true
        interruptedAt = interruptedAt ?? Date()
        if var log = workLog, log.endedAt == nil {
            log.close(.interrupted, now: log.aliveAt)
            workLog = log
        }
    }
}

/// Rows are drawn again and again while scrolling; each summary is decoded once.
private enum WorkLogCache {
    private final class Box { let value: WorkLog?; init(_ v: WorkLog?) { value = v } }
    private static let cache: NSCache<NSData, Box> = { let c = NSCache<NSData, Box>(); c.countLimit = 60; return c }()
    static func decode(_ data: Data?) -> WorkLog? {
        guard let data else { return nil }
        if let hit = cache.object(forKey: data as NSData) { return hit.value }
        let value = WorkLog.decode(data)
        cache.setObject(Box(value), forKey: data as NSData)
        return value
    }
}

// MARK: - Words

extension ActivityEntry {
    /// The line in the summary: what is being done, what was done, or what was to be done.
    var displayTitle: String {
        guard let stage else { return title }
        switch current {
        case .running, .approval: return liveTitle
        case .done: return doneTitle(stage)
        case .waiting, .failed, .cancelled: return plainTitle(stage)
        }
    }

    /// Present tense, also the status line above the answer.
    var liveTitle: String {
        switch stage {
        case .prompt: return key == "optimise" ? String(localized: "Improving your prompt…") : String(localized: "Analysing your request…")
        case .model: return String(localized: "Choosing a suitable model…")
        case .think: return String(localized: "Thinking it through…")
        case .search: return String(localized: "Researching on the web…")
        case .research: return key.flatMap(ResearchPhase.init(rawValue:))?.workTitles.live ?? String(localized: "Researching on the web…")
        case .plan: return String(localized: "Planning the tasks…")
        case .summary: return String(localized: "Combining the results…")
        case .check: return String(localized: "Checking the results…")
        case .reconnect: return String(localized: "Restoring the connection…")
        case .write:
            switch key {
            case nil: return String(localized: "Preparing the answer…")
            case "code": return String(localized: "Writing code…")
            case "file": return String(localized: "Creating a file…")
            default: return String(localized: "Writing the answer…")
            }
        case .tool: return title + "…"
        case .agent, .file, .level, .context, .sources, .note, nil: return title
        }
    }

    private func doneTitle(_ stage: Stage) -> String {
        switch stage {
        case .prompt: return key == "optimise" ? String(localized: "Request analysed and improved") : String(localized: "Request analysed")
        case .model: return String(localized: "Suitable model chosen")
        case .level: return String(localized: "Thinking level applied")
        case .context: return String(localized: "Relevant context loaded")
        case .think: return String(localized: "Thought it through")
        case .search: return String(localized: "Web search done")
        case .research: return key.flatMap(ResearchPhase.init(rawValue:))?.workTitles.done ?? String(localized: "Web search done")
        case .sources: return String(localized: "Sources evaluated")
        case .plan: return String(localized: "Tasks planned")
        case .summary: return String(localized: "Results combined")
        case .check: return String(localized: "Results checked")
        case .write: return String(localized: "Answer written")
        case .reconnect: return String(localized: "Connection restored")
        case .file: return String(localized: "File created")
        case .agent, .tool, .note: return title
        }
    }

    private func plainTitle(_ stage: Stage) -> String {
        switch stage {
        case .prompt: return String(localized: "Analyse the request")
        case .model: return String(localized: "Choose a model")
        case .think: return String(localized: "Think it through")
        case .search: return String(localized: "Search the web")
        case .research: return key.flatMap(ResearchPhase.init(rawValue:))?.title ?? String(localized: "Search the web")
        case .plan: return String(localized: "Plan the tasks")
        case .summary: return String(localized: "Combine the results")
        case .check: return String(localized: "Check the results")
        case .write: return String(localized: "Write the answer")
        case .reconnect: return String(localized: "Restore the connection")
        default: return doneTitle(stage)
        }
    }

    /// Second, quieter part of the line.
    var displayNote: String? {
        switch current {
        case .approval: return String(localized: "Waiting for your approval")
        case .waiting: return note ?? String(localized: "Waiting")
        case .cancelled: return String(localized: "Cancelled")
        default: return stage == .file ? title : note
        }
    }

    fileprivate var stateName: String {
        switch current {
        case .waiting: return String(localized: "Waiting")
        case .running: return String(localized: "In progress")
        case .done: return String(localized: "Completed")
        case .failed: return String(localized: "Failed")
        case .cancelled: return String(localized: "Cancelled")
        case .approval: return String(localized: "Waiting for your approval")
        }
    }

    /// Tools and files open a page with details.
    var hasDetails: Bool { stage != .agent && (kind == .file || (kind == .tool && detail?.isEmpty == false)) }
}

extension ResearchPhase {
    /// What the summary says while and after a phase.
    var workTitles: (live: String, done: String) {
        switch self {
        case .planning: return (String(localized: "Planning the research…"), String(localized: "Research prepared"))
        case .searching: return (String(localized: "Researching on the web…"), String(localized: "Web search done"))
        case .fetching: return (String(localized: "Reading pages…"), String(localized: "Pages read"))
        case .analyzing: return (String(localized: "Evaluating sources…"), String(localized: "Contents evaluated"))
        case .factChecking: return (String(localized: "Checking facts…"), String(localized: "Facts checked"))
        default: return (title, title)
        }
    }
}

extension WorkLog {
    /// The one status line while the work runs.
    var statusTitle: String {
        guard let step = currentStep else {
            if steps.last(where: { $0.stage == .research })?.current == .waiting { return String(localized: "Paused") }
            return String(localized: "Preparing the answer…")
        }
        if step.current == .approval { return String(localized: "Waiting for your approval") }
        if step.stage == .agent {
            let a = agents
            return a.total > 1 ? String(localized: "Coordinating AI agents… \(a.done) of \(a.total)") : String(localized: "An AI agent is working…")
        }
        return step.liveTitle
    }

    /// The line after the work.
    var resultTitle: String {
        // Never closed: the app was ended meanwhile.
        guard endedAt != nil else { return String(localized: "Interrupted after \(Self.spoken(elapsed(at: aliveAt)))") }
        let time = Self.spoken(elapsed())
        switch outcome {
        case .done, nil: return String(localized: "Completed in \(time)")
        case .failed: return String(localized: "Failed after \(time)")
        case .cancelled: return String(localized: "Cancelled after \(time)")
        case .interrupted: return String(localized: "Interrupted after \(time)")
        }
    }

    /// "24 seconds", "2 minutes, 5 seconds".
    static func spoken(_ t: TimeInterval, locale: Locale = .current) -> String {
        Duration.seconds(max(1, t.rounded())).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }
    /// "0:24", "1:02:05".
    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

// MARK: - The line in the chat

/// Above each answer: one quiet line while the AI works, "Completed in 24 seconds" afterwards. Tapping it opens the
/// summary in place. The line keeps its position from sending to the finished answer, so nothing moves when the work ends.
struct WorkLine: View {
    let vm: ChatViewModel
    /// nil until the answer exists.
    let message: StoredMessage?
    let live: Bool
    let scroll: ChatScroll
    @State private var expanded = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-summary")
    /// Scrolled out at the top: changes of its height must not move the text on the screen.
    @State private var geometry = Geometry(height: 0, above: false)
    @State private var anchor = ScrollAnchor.Box()

    private struct Geometry: Equatable { var height: CGFloat; var above: Bool }

    private var log: WorkLog? {
        if live { return vm.work }
        guard let message, message.isAlive else { return nil }
        return message.workLog
    }

    var body: some View {
        if let log {
            VStack(alignment: .leading, spacing: 0) {
                WorkHeader(log: log, live: live, expanded: expanded, onToggle: toggle, onCancel: { vm.stop() })
                if expanded {
                    WorkSummary(log: log, live: live, message: message, answerText: { live ? vm.currentAnswerText : message?.text ?? "" })
                        .padding(.top, 6)
                        .transition(AnimationManager.expandTransition)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .background(ScrollAnchor(box: anchor))
            .onGeometryChange(for: Geometry.self) { p in
                Geometry(height: p.size.height.rounded(), above: p.frame(in: .scrollView).maxY < 0)
            } action: { new in
                let old = geometry
                geometry = new
                if old.above, new.above, old.height > 0, new.height != old.height { scroll.shift(by: new.height - old.height) }
            }
            .onChange(of: live) { _, live in
                guard !live, expanded else { return }
                if geometry.above { expanded = false } else { AnimationManager.animate(.expand) { expanded = false } }
            }
        }
    }

    private func toggle() {
        Haptics.tap()
        scroll.hold(revealing: expanded ? nil : anchor.view)
        AnimationManager.animate(.expand) { expanded.toggle() }
    }
}

private struct WorkHeader: View {
    @Environment(\.appTheme) private var theme
    let log: WorkLog
    let live: Bool
    let expanded: Bool
    let onToggle: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onToggle) {
                HStack(spacing: 8) {
                    WorkMark(state: mark)
                    WorkStatusText(text: live ? log.statusTitle : log.resultTitle, live: live)
                        .foregroundStyle(theme.textSecondary)
                    if live {
                        TimelineView(.periodic(from: log.startedAt, by: 1)) { context in
                            Text(WorkLog.clock(log.elapsed(at: context.date)))
                                .monospacedDigit()
                                .foregroundStyle(theme.textTertiary)
                        }
                        .accessibilityIdentifier("workingTimer")
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.textTertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.system(size: 14.5))
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(expanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
            .accessibilityHint(String(localized: "Shows the summary of the work"))
            .accessibilityIdentifier(live ? "workingStatus" : "summaryChip")
            Spacer(minLength: 0)
            if live {
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(theme.surfaceRaised, in: Circle())
                        .frame(width: 40, height: 32, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Cancel"))
                .accessibilityIdentifier("cancelWorkButton")
            }
        }
    }

    private var mark: ActivityEntry.State {
        if live { return log.currentStep?.current == .approval ? .approval : log.currentStep == nil && log.steps.last?.current == .waiting ? .waiting : .running }
        guard log.endedAt != nil else { return .waiting }
        switch log.outcome {
        case .done, nil: return .done
        case .failed: return .failed
        case .cancelled: return .cancelled
        case .interrupted: return .waiting
        }
    }
}

/// Shows each status for at least half a second: steps that follow each other faster would only flicker. The work itself never waits.
private struct WorkStatusText: View {
    let text: String
    let live: Bool
    @State private var shown: String?
    @State private var changedAt = Date.distantPast
    private static let shortest: TimeInterval = 0.5

    var body: some View {
        Text(live ? shown ?? text : text)
            .lineLimit(1)
            .truncationMode(.tail)
            .contentTransition(.opacity)
            .motion(.quick, value: live ? shown ?? text : text)
            .task(id: text) {
                let wait = Self.shortest - Date().timeIntervalSince(changedAt)
                if shown != nil, wait > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    if Task.isCancelled { return }
                }
                guard shown != text else { return }
                shown = text
                changedAt = Date()
            }
    }
}

/// The symbol of a state, all in the colours of the theme.
struct WorkMark: View {
    @Environment(\.appTheme) private var theme
    let state: ActivityEntry.State
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            switch state {
            case .running: WorkSpinner().transition(.opacity)
            case .done: symbol("checkmark", theme.markTint)
            case .failed: symbol("exclamationmark.circle", theme.negative)
            case .cancelled: symbol("minus.circle", theme.textTertiary)
            case .approval: symbol("hand.raised", theme.attention)
            case .waiting: symbol("clock", theme.textTertiary)
            }
        }
        .frame(width: size, height: size)
        .motion(.quick, value: state)
        .accessibilityHidden(true)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.78, weight: .semibold))
            .foregroundStyle(color)
            .transition(.opacity)
    }
}

/// A thin arc that turns calmly; with Reduce Motion it stands still and only breathes.
private struct WorkSpinner: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : nil)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().stroke(theme.text.opacity(0.12), lineWidth: 1.8)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(theme.isChrome ? AnyShapeStyle(AppTheme.chromeTextGradient) : AnyShapeStyle(theme.markTint),
                            style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(reduceMotion ? -90 : (t / 1.1).truncatingRemainder(dividingBy: 1) * 360))
                    .opacity(reduceMotion ? 0.6 + 0.4 * sin(t * 2) : 1)
            }
            .padding(1.5)
        }
    }
}

// MARK: - Summary

/// "Summary" inside the chat: every step in order.
private struct WorkSummary: View {
    @Environment(\.appTheme) private var theme
    let log: WorkLog
    let live: Bool
    let message: StoredMessage?
    let answerText: () -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Summary")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.text)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            WorkTimeline(steps: log.steps, answerText: answerText)
            // Numbers, pause and resume of a running DeepSearch.
            if live, let message, message.isAlive, let research = message.research, research.collectsSources {
                ResearchCard(progress: research, answerText: "", live: true)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(theme.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workSummary")
    }
}

extension ResearchProgress {
    /// Before the answer is written: the research shows in the working line and its summary only.
    var collectsSources: Bool { isRunning && phase != .synthesizing }
}

struct WorkTimeline: View {
    let steps: [ActivityEntry]
    let answerText: () -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                let row = WorkStepRow(step: step, isFirst: step.id == steps.first?.id, isLast: step.id == steps.last?.id)
                if step.hasDetails {
                    NavigationLink { ActivityDetailView(entry: step, answerText: answerText()) } label: { row }
                        .buttonStyle(.plain)
                } else {
                    row
                }
            }
        }
    }
}

/// One step: symbol on a thin line, what was done, short facts, time.
private struct WorkStepRow: View {
    @Environment(\.appTheme) private var theme
    let step: ActivityEntry
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    line(hidden: isFirst).frame(height: 7)
                    Color.clear.frame(height: 18)
                    line(hidden: isLast).frame(maxHeight: .infinity)
                }
                WorkMark(state: step.current, size: 14).padding(.top, 9)
            }
            .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(step.displayTitle)
                        .font(.system(size: 14))
                        .foregroundStyle(titleColor)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                    Spacer(minLength: 4)
                    if let s = step.seconds, s >= 1, step.current != .waiting {
                        Text(WorkLog.clock(s.rounded())).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.textTertiary)
                    }
                    if step.hasDetails {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.textTertiary)
                    }
                }
                if let note = step.displayNote {
                    Text(note)
                        .font(.system(size: 12.5))
                        .foregroundStyle(step.current == .approval ? theme.attention : theme.textSecondary)
                        .lineLimit(2)
                }
                if step.current == .failed, step.kind != .tool || step.stage == .agent, let reason = step.detail {
                    Text(reason)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.negative)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 7)
        }
        .fixedSize(horizontal: false, vertical: true)
        .motion(.quick, value: step.current)
        .smoothAppear()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.stateName)
        .accessibilityIdentifier("workStep")
    }

    private var titleColor: Color {
        switch step.current {
        case .waiting, .cancelled: return theme.textSecondary
        default: return theme.text
        }
    }

    private func line(hidden: Bool) -> some View {
        Rectangle().fill(hidden ? Color.clear : theme.text.opacity(0.14)).frame(width: 1)
    }
}

// MARK: - Side panel and menu

/// The same summary as its own page. Live while the prompt runs (the log comes from the view model).
struct ActivitySummaryView: View {
    let log: () -> WorkLog?
    /// Answer text, to open files that the AI wrote.
    let answerText: () -> String
    var showsCloseButton = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .themedBackground(theme)
                .navigationTitle(String(localized: "Summary"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if showsCloseButton {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { dismiss() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(theme.text)
                                    .frame(width: 32, height: 32)
                                    .background(theme.surfaceRaised, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Close"))
                            .accessibilityIdentifier("closeSummary")
                        }
                    }
                }
        }
    }

    @ViewBuilder private var content: some View {
        if let log = log(), !log.steps.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    WorkTimeline(steps: log.steps, answerText: answerText)
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                }
                .onChange(of: log.steps.count) { _, _ in
                    guard log.endedAt == nil, let last = log.steps.last?.id else { return }
                    AnimationManager.animate(.expand) { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        } else {
            ContentUnavailableView(String(localized: "No steps yet"), systemImage: "list.bullet",
                                   description: Text("Steps appear here while the AI works on a prompt."))
        }
    }
}

/// Details of one step: tool arguments and result, or the file preview.
struct ActivityDetailView: View {
    @Environment(\.appTheme) private var theme
    let entry: ActivityEntry
    let answerText: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.l) {
                Label(entry.date.formatted(date: .omitted, time: .standard), systemImage: "clock")
                    .font(.caption).foregroundStyle(theme.textSecondary)
                switch entry.kind {
                case .file:
                    if let path = entry.path, let file = ProjectExport.files(in: answerText).first(where: { $0.path == path }) {
                        FileCardRow(file: file)
                        CodeBlockView(language: (path as NSString).pathExtension, code: file.content)
                    } else {
                        Text(entry.path ?? entry.title).font(.callout.monospaced())
                        Text("The file is still being written.").font(.footnote).foregroundStyle(theme.textSecondary)
                    }
                default:
                    if let detail = entry.detail, !detail.isEmpty {
                        CodeBlockView(language: "json", code: detail)
                    } else {
                        Text("No further details.").foregroundStyle(theme.textSecondary)
                    }
                }
            }
            .padding()
        }
        .themedBackground(theme)
        .navigationTitle(entry.kind == .file ? ((entry.path ?? entry.title) as NSString).lastPathComponent : entry.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
