import SwiftUI
import SwiftData

/// The chat list. The query reports every change in the database, also each piece of a streaming answer; the list below is
/// only built again when chats are added, removed or change their order (titles, pins … update their rows by themselves).
struct SidebarView: View {
    @Query(sort: \ChatThread.updatedAt, order: .reverse) private var threads: [ChatThread]
    let onSelect: () -> Void

    var body: some View {
        SidebarContent(key: threads.map(\.id), threads: threads, onSelect: onSelect).equatable()
    }
}

private struct SidebarContent: View, Equatable {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    let key: [UUID]
    let threads: [ChatThread]
    nonisolated static func == (a: SidebarContent, b: SidebarContent) -> Bool { a.key == b.key }
    @State private var search = ""
    @Environment(\.appTheme) private var theme
    @State private var renaming: ChatThread?
    @State private var renameText = ""
    @State private var deleting: ChatThread?
    @State private var sharing: SharedItem?
    let onSelect: () -> Void

    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var app = app
        if SmartCodeApp.isUITestingShared { UITestDiagnostics.sidebarRenders += 1 }
        return VStack(spacing: 0) {
            // Wordmark top left.
            HStack {
                Text("SmartCode")
                    .font(theme.wordmarkFont)
                    .foregroundStyle(theme.wordmarkStyle)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 10)

            List {
                let visible = filtered.filter { !$0.isArchived }
                let pinned = visible.filter(\.isPinned)
                if !pinned.isEmpty {
                    Section { ForEach(pinned) { threadRow($0) } } header: { header(String(localized: "Pinned")) }
                }
                let recents = visible.filter { !$0.isPinned }
                // Like Claude: the latest chats, then "More". Searching or "Show all" lists everything.
                let limit = (showAllChats || !search.isEmpty) ? recents.count : 8
                Section {
                    if recents.isEmpty && pinned.isEmpty {
                        Text(search.isEmpty ? String(localized: "No chats yet") : String(localized: "No results"))
                            .font(DS.Typo.row)
                            .foregroundStyle(theme.textTertiary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 16))
                    }
                    ForEach(recents.prefix(limit)) { threadRow($0) }
                    if recents.count > 8 && search.isEmpty {
                        Button {
                            AnimationManager.animate(.expand) { showAllChats.toggle() }
                        } label: {
                            Text(showAllChats ? String(localized: "Show less") : String(localized: "Show all \(recents.count) chats"))
                                .font(DS.Typo.label)
                                .foregroundStyle(theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 16))
                    }
                } header: { header(String(localized: "Recents")) }

                moreSection(archivedCount: filtered.filter(\.isArchived).count)

                if showArchived {
                    let archived = filtered.filter(\.isArchived)
                    Section {
                        ForEach(archived) { threadRow($0) }
                    } header: { header(String(localized: "Archived")) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 46)
            .refreshable { await app.sync.syncNow() }

            bottomBar
        }
        .background(theme.sidebarBackground.ignoresSafeArea())
        .sheet(item: $sharing) { ActivityShareSheet(items: [$0.content]) }
        .alert(String(localized: "Rename chat"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(String(localized: "Title"), text: $renameText)
            Button(String(localized: "Save")) {
                renaming?.title = renameText.trimmingCharacters(in: .whitespaces)
                try? context.save()
                renaming = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) { renaming = nil }
        }
        .confirmationDialog(String(localized: "Delete chat?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(String(localized: "Delete"), role: .destructive) {
                if let d = deleting {
                    if app.selectedThreadID == d.id { app.openThread(nil) }
                    app.discardChat(d.id)
                    DeletedRecord.track(d, in: context)
                    context.delete(d)
                    try? context.save()
                }
                deleting = nil
            }
        } message: { Text("This cannot be undone.") }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(DS.Typo.sectionHeader)
            .foregroundStyle(theme.textSecondary)
            .textCase(nil)
            .padding(.leading, 8)
            .padding(.bottom, 2)
    }

    @State private var showAllChats = false
    @State private var showArchived = false

    /// Projects, tools and the other areas, below the recent chats (like Claude's "More").
    @ViewBuilder private func moreSection(archivedCount: Int) -> some View {
        Section {
            navRow(String(localized: "Projects"), "folder", id: "sidebarProjects", selected: app.sidebarDestination == .projects) {
                app.sidebarDestination = .projects
            }
            navRow(String(localized: "Agents"), "person.2", id: "sidebarAgents", selected: app.sidebarDestination == .agents) {
                app.sidebarDestination = .agents
            }
            navRow(String(localized: "Scheduled work"), "clock", id: "sidebarWork", selected: app.sidebarDestination == .work) {
                app.sidebarDestination = .work
            }
            navRow(String(localized: "Developer Tools"), "chevron.left.forwardslash.chevron.right", id: "sidebarTools",
                   selected: app.sidebarDestination == .tools) {
                app.sidebarDestination = .tools
            }
            navRow(String(localized: "Plugins"), "powerplug", id: "sidebarPlugins", selected: false) {
                app.sidebarDestination = .settings
            }
            if archivedCount > 0 {
                Button {
                    AnimationManager.animate(.expand) { showArchived.toggle() }
                    Haptics.tap()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "archivebox").font(.system(size: 19, weight: .regular)).frame(width: 26)
                        Text("Archived (\(archivedCount))").font(DS.Typo.row)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .rotationEffect(.degrees(showArchived ? 90 : 0))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .foregroundStyle(.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 20))
            }
        } header: { header(String(localized: "More")).padding(.top, 14) }
    }

    /// Bottom: round settings button, search field, white "new chat" button.
    private var bottomBar: some View {
        HStack(spacing: 12) {
            GlassCircleButton(systemImage: "gearshape", size: 46, accessibilityLabel: String(localized: "Settings")) {
                app.showSettings = true
            }
            .accessibilityIdentifier("profileButton")

            HStack(spacing: 8) {
                TextField(String(localized: "Search"), text: $search)
                    .font(.system(size: 17, weight: .regular))
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("sidebarSearch")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Clear search"))
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            .glassSurface(cornerRadius: 23)

            GlassCircleButton(systemImage: "square.and.pencil", size: 46, filled: true, accessibilityLabel: String(localized: "New chat")) {
                app.openThread(nil)
                app.sidebarDestination = .chats
                searchFocused = false
                onSelect()
            }
            .accessibilityIdentifier("sidebarNewChat")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    /// Search over titles and message contents.
    private var filtered: [ChatThread] {
        let q = search.trimmingCharacters(in: .whitespaces)
        // A chat that was just deleted must not be read any more (SwiftData crashes); it leaves the list with the next query result.
        let threads = self.threads.filter { !$0.isDeleted && $0.modelContext != nil }
        guard !q.isEmpty else { return threads }
        // Titles always; full-text search from 3 characters on (keeps typing fast in long histories).
        return threads.filter { t in
            t.displayTitle.localizedCaseInsensitiveContains(q)
                || (q.count >= 3 && t.messages.contains { $0.text.localizedCaseInsensitiveContains(q) })
        }
    }

    private func navRow(_ title: String, _ icon: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { action(); Haptics.tap(); onSelect() } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 26)
                Text(title).font(DS.Typo.row).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(rowBackground(selected))
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 20))
        .accessibilityIdentifier(id)
    }

    /// Subtle rounded highlight for the selected row.
    private func rowBackground(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(selected ? AnyShapeStyle(theme.isChrome ? AppTheme.brushedMetal : LinearGradient(colors: [theme.surfaceRaised], startPoint: .top, endPoint: .bottom))
                           : AnyShapeStyle(Color.clear))
            .overlay {
                // Chromium: a fine chrome edge on the selected chat.
                if selected && theme.isChrome {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(AppTheme.chromeGradient.opacity(0.7), lineWidth: 0.75)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 1)
    }

    private func threadRow(_ t: ChatThread) -> some View {
        let selected = app.selectedThreadID == t.id && app.sidebarDestination == .chats
        return Button {
            app.openThread(t.id)
            app.sidebarDestination = .chats
            Haptics.tap()
            onSelect()
        } label: {
            HStack(spacing: 8) {
                Text(t.displayTitle)
                    .font(DS.Typo.row)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                ChatActivityBadge(threadID: t.id)
                if t.isPinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(theme.textTertiary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(ChatActivityBadge.label(BackgroundTaskManager.shared.chatActivity[t.id]))
        .listRowBackground(rowBackground(selected))
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 20))
        .contextMenu { menu(for: t) }
        .swipeActions(edge: .trailing) {
            // Own colours: the app-wide tint is white/black in neutral themes, which made the actions invisible.
            Button(role: .destructive) { deleting = t } label: { Label(String(localized: "Delete"), systemImage: "trash") }
                .tint(.red)
            Button { t.isArchived.toggle(); try? context.save() } label: {
                Label(t.isArchived ? String(localized: "Unarchive") : String(localized: "Archive"), systemImage: "archivebox")
            }
            .tint(.indigo)
        }
        .swipeActions(edge: .leading) {
            Button { t.isPinned.toggle(); try? context.save() } label: { Label(String(localized: "Pin"), systemImage: "pin") }.tint(.orange)
        }
    }

    @ViewBuilder
    private func menu(for t: ChatThread) -> some View {
        Button { renameText = t.title; renaming = t } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
        Button { t.isPinned.toggle(); try? context.save() } label: {
            Label(t.isPinned ? String(localized: "Unpin") : String(localized: "Pin"), systemImage: t.isPinned ? "pin.slash" : "pin")
        }
        Button { t.isArchived.toggle(); try? context.save() } label: {
            Label(t.isArchived ? String(localized: "Unarchive") : String(localized: "Archive"), systemImage: "archivebox")
        }
        // Built when tapped. A ShareLink wants its content up front: every row then depended on the text of its chat, and each
        // piece of a streaming answer rebuilt this list and wrote every chat to a file.
        Button { sharing = SharedItem(ChatExporter.markdown(t)) } label: { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
        Button { sharing = (try? ChatExporter.fileURL(for: t)).map(SharedItem.init) } label: {
            Label(String(localized: "Export as Markdown"), systemImage: "doc.text")
        }
        Divider()
        Button(role: .destructive) { deleting = t } label: { Label(String(localized: "Delete"), systemImage: "trash") }
    }

}

enum DateGroup: CaseIterable {
    case today, yesterday, lastWeek, older

    init(for date: Date, calendar: Calendar = .current) {
        if calendar.isDateInToday(date) { self = .today }
        else if calendar.isDateInYesterday(date) { self = .yesterday }
        else if let d = calendar.date(byAdding: .day, value: -7, to: Date()), date >= d { self = .lastWeek }
        else { self = .older }
    }

    var title: String {
        switch self {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .lastWeek: return String(localized: "Previous 7 days")
        case .older: return String(localized: "Older")
        }
    }
}

/// Small live status next to a chat title: comes only from the real work of that chat (BackgroundTaskManager –
/// answers, DeepSearch, agents, server-side jobs resumed after a restart), never from a timer.
/// Its own view, so a status change redraws only this badge, not the chat list.
struct ChatActivityBadge: View {
    let threadID: UUID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appTheme) private var theme

    var body: some View {
        let state = BackgroundTaskManager.shared.chatActivity[threadID]
        ZStack {
            switch state {
            case .queued:
                Image(systemName: "clock").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textTertiary)
            case .working:
                if reduceMotion {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(theme.textSecondary)
                } else {
                    ProgressView().controlSize(.mini).tint(theme.textSecondary)
                }
            case .research:
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            case .approval:
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)).foregroundStyle(.orange)
            case .unread:
                Circle().fill(Color.blue).frame(width: 8, height: 8)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.red)
            case nil:
                EmptyView()
            }
        }
        .frame(width: state == nil ? 0 : 16, height: 16)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: state)
        .accessibilityHidden(true)   // read out as the row's value (see threadRow)
    }

    static func label(_ state: BackgroundTaskManager.ChatActivity?) -> String {
        switch state {
        case .queued: return String(localized: "Waiting")
        case .working: return String(localized: "Working")
        case .research: return String(localized: "Researching")
        case .approval: return String(localized: "Needs your approval")
        case .unread: return String(localized: "New answer")
        case .failed: return String(localized: "Failed")
        case nil: return ""
        }
    }
}

