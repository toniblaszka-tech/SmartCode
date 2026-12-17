import SwiftUI
import SwiftData

struct SidebarView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \ChatThread.updatedAt, order: .reverse) private var threads: [ChatThread]
    @State private var search = ""
    @Environment(\.appTheme) private var theme
    @State private var renaming: ChatThread?
    @State private var renameText = ""
    @State private var deleting: ChatThread?
    let onSelect: () -> Void

    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            // Wordmark top left.
            HStack {
                Text("SmartCode")
                    .font(DS.Typo.wordmark)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 14)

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
                            .foregroundStyle(DS.Palette.textTertiary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 16))
                    }
                    ForEach(recents.prefix(limit)) { threadRow($0) }
                    if recents.count > 8 && search.isEmpty {
                        Button {
                            withAnimation(DS.Motion.spring) { showAllChats.toggle() }
                        } label: {
                            Text(showAllChats ? String(localized: "Show less") : String(localized: "Show all \(recents.count) chats"))
                                .font(DS.Typo.label)
                                .foregroundStyle(DS.Palette.textSecondary)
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
            .foregroundStyle(DS.Palette.textSecondary)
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
                    withAnimation(DS.Motion.spring) { showArchived.toggle() }
                    Haptics.tap()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "archivebox").font(.system(size: 19, weight: .regular)).frame(width: 26)
                        Text("Archived (\(archivedCount))").font(DS.Typo.row)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .rotationEffect(.degrees(showArchived ? 90 : 0))
                            .foregroundStyle(DS.Palette.textTertiary)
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
            GlassCircleButton(systemImage: "gearshape", size: 50, accessibilityLabel: String(localized: "Settings")) {
                app.showSettings = true
            }
            .accessibilityIdentifier("profileButton")

            HStack(spacing: 8) {
                TextField(String(localized: "Search"), text: $search)
                    .font(.system(size: 18, weight: .regular))
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("sidebarSearch")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(DS.Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Clear search"))
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            .glassSurface(cornerRadius: 25)

            GlassCircleButton(systemImage: "square.and.pencil", size: 50, filled: true, accessibilityLabel: String(localized: "New chat")) {
                app.openThread(nil)
                app.sidebarDestination = .chats
                searchFocused = false
                onSelect()
            }
            .accessibilityIdentifier("sidebarNewChat")
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    /// Search over titles and message contents.
    private var filtered: [ChatThread] {
        let q = search.trimmingCharacters(in: .whitespaces)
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
            .fill(selected ? DS.Palette.surfaceRaised : Color.clear)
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
                if t.isPinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(DS.Palette.textTertiary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(rowBackground(selected))
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 20))
        .contextMenu { menu(for: t) }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { deleting = t } label: { Label(String(localized: "Delete"), systemImage: "trash") }
            Button { t.isArchived.toggle(); try? context.save() } label: { Label(String(localized: "Archive"), systemImage: "archivebox") }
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
        ShareLink(item: ChatExporter.markdown(t)) { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
        if let url = try? ChatExporter.fileURL(for: t) {
            ShareLink(item: url) { Label(String(localized: "Export as Markdown"), systemImage: "doc.text") }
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
