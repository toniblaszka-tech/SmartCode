import SwiftUI
import SmartCodeKit

/// One step of a running prompt: a status update, a tool call (>_) or a file the AI writes.
struct ActivityEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case update, tool, file }
    var id = UUID()
    var kind: Kind
    var title: String
    var detail: String?
    var path: String?
    var failed = false
    var date = Date()
}

extension StoredMessage {
    var activity: [ActivityEntry] {
        get { activityRaw.flatMap { try? JSONDecoder().decode([ActivityEntry].self, from: $0) } ?? [] }
        set { activityRaw = newValue.isEmpty ? nil : try? JSONEncoder().encode(Array(newValue.suffix(300))) }
    }
}

// MARK: - Rows

/// A timeline row: icon column with a thin connecting line, text, chevron for details.
struct ActivityRow: View {
    let entry: ActivityEntry
    let isFirst: Bool
    let isLast: Bool
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .top) {
                // Thin vertical connection between the entries.
                VStack(spacing: 0) {
                    Rectangle().fill(isFirst ? Color.clear : Color.primary.opacity(0.14)).frame(width: 1, height: 11)
                    Rectangle().fill(isLast ? Color.clear : Color.primary.opacity(0.14)).frame(width: 1).frame(maxHeight: .infinity)
                }
                icon.padding(.top, 2)
            }
            .frame(width: 24)

            HStack(spacing: 6) {
                Text(entry.title)
                    .font(entry.kind == .update ? (compact ? Font.footnote : Font.subheadline)
                                                : (compact ? Font.footnote : Font.subheadline).monospaced())
                    .foregroundStyle(entry.failed ? Color.red : (entry.kind == .update ? Color.primary.opacity(0.85) : .primary))
                    .lineLimit(entry.kind == .update ? 3 : 1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if entry.kind != .update {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, compact ? 5 : 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch entry.kind {
        case .update:
            Circle().fill(Color.secondary.opacity(0.7)).frame(width: 6, height: 6).padding(.top, 5)
        case .tool:
            Text(">_")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(entry.failed ? Color.red : .secondary)
                .frame(width: 20, height: 16)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        case .file:
            Image(systemName: "doc.text")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 16)
        }
    }
}

// MARK: - Live (in the chat while a prompt runs)

/// The newest steps under "AI is working…"; tap to open the full summary.
struct LiveActivityView: View {
    let entries: [ActivityEntry]
    let onOpen: () -> Void

    var body: some View {
        let recent = Array(entries.suffix(4))
        if !recent.isEmpty {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
                        ActivityRow(entry: entry, isFirst: index == 0 && entries.count <= 4, isLast: index == recent.count - 1, compact: true)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                    if entries.count > 4 {
                        Text("All \(entries.count) steps")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 36)
                            .padding(.top, 2)
                    }
                }
                .motion(.appear, value: entries.count)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("liveActivity")
        }
    }
}

/// Compact, expandable steps under a finished answer (tools, files, status).
struct ActivityDisclosure: View {
    @Environment(\.appTheme) private var theme
    let entries: [ActivityEntry]
    let answerText: String
    let openFull: () -> Void
    @State private var expanded = false

    /// One readable line, e.g. "2 files created, 3 tool calls, done in 14 s".
    static func summary(_ entries: [ActivityEntry]) -> String {
        let files = entries.filter { $0.kind == .file }.count
        let tools = entries.filter { $0.kind == .tool }.count
        var parts: [String] = []
        if files == 1 { parts.append(String(localized: "1 file created")) }
        else if files > 1 { parts.append(String(localized: "\(files) files created")) }
        if tools == 1 { parts.append(String(localized: "1 tool call")) }
        else if tools > 1 { parts.append(String(localized: "\(tools) tool calls")) }
        if let last = entries.last(where: { $0.kind == .update })?.title { parts.append(last) }
        return parts.isEmpty ? String(localized: "\(entries.count) steps") : parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                AnimationManager.animate(.expand) { expanded.toggle() }
                Haptics.tap()
            } label: {
                HStack(spacing: 8) {
                    Text(Self.summary(entries))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(theme.textSecondary)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("summaryChip")

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if entry.kind == .update {
                            ActivityRow(entry: entry, isFirst: index == 0, isLast: index == entries.count - 1, compact: true)
                        } else {
                            NavigationLink {
                                ActivityDetailView(entry: entry, answerText: answerText)
                            } label: {
                                ActivityRow(entry: entry, isFirst: index == 0, isLast: index == entries.count - 1, compact: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Button(String(localized: "Open summary"), action: openFull)
                        .font(DS.Typo.caption)
                        .foregroundStyle(theme.textSecondary)
                        .padding(.leading, 36)
                        .padding(.top, 4)
                }
                .padding(.top, 4)
                .transition(AnimationManager.expandTransition)
            }
        }
    }
}

/// Row under a finished answer: "Summary · 7 steps ›".
struct SummaryChip: View {
    let count: Int
    let onOpen: () -> Void
    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.below.rectangle")
                Text("Summary · \(count) steps")
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("summaryChip")
    }
}

// MARK: - Sheet

/// Full timeline with details. Live while the prompt runs (entries come from the view model).
struct ActivitySummaryView: View {
    let entries: () -> [ActivityEntry]
    /// Answer text, to open files that the AI wrote.
    let answerText: () -> String
    var isLive: () -> Bool = { false }
    var showsCloseButton = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(String(localized: "Summary"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if showsCloseButton {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { dismiss() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 32, height: 32)
                                    .background(Color.primary.opacity(0.08), in: Circle())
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
        let list = entries()
        if list.isEmpty {
            ContentUnavailableView(String(localized: "No steps yet"), systemImage: "list.bullet",
                                   description: Text("Steps appear here while the AI works on a prompt."))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                            row(entry, isFirst: index == 0, isLast: index == list.count - 1 && !isLive())
                                .id(entry.id)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if isLive() {
                            HStack(spacing: 12) {
                                ProgressView().controlSize(.mini).frame(width: 24)
                                Text("Working…").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                            .id("live-end")
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .motion(.appear, value: list.count)
                }
                .onChange(of: list.count) { _, _ in
                    withAnimation(AnimationManager.animation(.expand)) {
                        if isLive() { proxy.scrollTo("live-end", anchor: .bottom) }
                        else if let last = list.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ entry: ActivityEntry, isFirst: Bool, isLast: Bool) -> some View {
        if entry.kind == .update {
            ActivityRow(entry: entry, isFirst: isFirst, isLast: isLast)
        } else {
            NavigationLink {
                ActivityDetailView(entry: entry, answerText: answerText())
            } label: {
                ActivityRow(entry: entry, isFirst: isFirst, isLast: isLast)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Details of one step: tool arguments and result, or the file preview.
struct ActivityDetailView: View {
    let entry: ActivityEntry
    let answerText: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.l) {
                Label(entry.date.formatted(date: .omitted, time: .standard), systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
                switch entry.kind {
                case .file:
                    if let path = entry.path, let file = ProjectExport.files(in: answerText).first(where: { $0.path == path }) {
                        FileCardRow(file: file)
                        CodeBlockView(language: (path as NSString).pathExtension, code: file.content)
                    } else {
                        Text(entry.path ?? entry.title).font(.callout.monospaced())
                        Text("The file is still being written.").font(.footnote).foregroundStyle(.secondary)
                    }
                default:
                    if let detail = entry.detail, !detail.isEmpty {
                        CodeBlockView(language: "json", code: detail)
                    } else {
                        Text("No further details.").foregroundStyle(.secondary)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(entry.kind == .file ? ((entry.path ?? entry.title) as NSString).lastPathComponent : entry.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
