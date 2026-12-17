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

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            List {
                Section {
                    navRow(String(localized: "New chat"), "square.and.pencil", id: "sidebarNewChat") {
                        app.openThread(nil)
                        app.sidebarDestination = .chats
                    }
                    navRow(String(localized: "Projects"), "folder", id: "sidebarProjects") { app.sidebarDestination = .projects }
                    navRow(String(localized: "Developer Tools"), "wrench.and.screwdriver", id: "sidebarTools") { app.sidebarDestination = .tools }
                }

                let visible = filtered.filter { !$0.isArchived }
                let pinned = visible.filter(\.isPinned)
                if !pinned.isEmpty {
                    Section(String(localized: "Pinned")) { ForEach(pinned) { threadRow($0) } }
                }
                ForEach(DateGroup.allCases, id: \.self) { group in
                    let items = visible.filter { !$0.isPinned && DateGroup(for: $0.updatedAt) == group }
                    if !items.isEmpty {
                        Section(group.title) { ForEach(items) { threadRow($0) } }
                    }
                }
                let archived = filtered.filter(\.isArchived)
                if !archived.isEmpty {
                    Section {
                        DisclosureGroup(String(localized: "Archived (\(archived.count))")) {
                            ForEach(archived) { threadRow($0) }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .themedBackground(theme)
            .refreshable { await app.sync.syncNow() }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: String(localized: "Search chats"))
            .safeAreaInset(edge: .bottom) { profileButton }
            .navigationTitle("SmartCode")
            .navigationBarTitleDisplayMode(.inline)
        }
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

    private func navRow(_ title: String, _ icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button { action(); Haptics.tap(); onSelect() } label: { Label(title, systemImage: icon) }
            .foregroundStyle(.primary)
            .accessibilityIdentifier(id)
    }

    private func threadRow(_ t: ChatThread) -> some View {
        Button {
            app.openThread(t.id)
            app.sidebarDestination = .chats
            onSelect()
        } label: {
            HStack {
                Text(t.displayTitle).lineLimit(1).foregroundStyle(.primary)
                Spacer()
                if t.isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .listRowBackground(app.selectedThreadID == t.id ? Color.secondary.opacity(0.15) : Color.clear)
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

    private var profileButton: some View {
        Button {
            app.showSettings = true
        } label: {
            HStack(spacing: DS.Spacing.m) {
                let name = app.settings.data.profileName
                Circle().fill(Color.primary).frame(width: 34, height: 34)
                    .overlay(Text(name.isEmpty ? "S" : String(name.prefix(1)).uppercased())
                        .font(.subheadline.bold()).foregroundStyle(Color(uiColor: .systemBackground)))
                Text(name.isEmpty ? String(localized: "Profile & Settings") : name).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "gearshape").foregroundStyle(.secondary)
            }
            .padding(DS.Spacing.m)
            .glassSurface(cornerRadius: DS.Radius.card)
            .padding(DS.Spacing.m)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profileButton")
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
