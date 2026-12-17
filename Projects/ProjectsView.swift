import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import SmartCodeKit

struct ProjectsView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Query(sort: \Project.updatedAt, order: .reverse) private var projects: [Project]
    @State private var newName = ""
    @State private var showNew = false
    let toggleSidebar: () -> Void

    var body: some View {
        List {
            if projects.isEmpty {
                ContentUnavailableView(String(localized: "No projects"), systemImage: "folder",
                                       description: Text("Projects keep chats, files, instructions and memory together."))
                    .listRowBackground(Color.clear)
            } else {
                SCSection {
                    ForEach(projects) { p in
                        NavigationLink { ProjectDetailView(project: p) } label: {
                            HStack(spacing: DS.Spacing.m) {
                                Image(systemName: "folder")
                                    .font(.system(size: 17, weight: .regular))
                                    .foregroundStyle(theme.textSecondary)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(DS.Typo.body)
                                    Text(p.summary.isEmpty ? String(localized: "\(p.files.count) files") : p.summary)
                                        .font(DS.Typo.caption).foregroundStyle(theme.textSecondary).lineLimit(2)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .onDelete { idx in idx.map { projects[$0] }.forEach { context.delete($0) }; try? context.save() }
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Projects"))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button(action: toggleSidebar) { SidebarGlyph() } }
            ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus") } }
        }
        .alert(String(localized: "New project"), isPresented: $showNew) {
            TextField(String(localized: "Name"), text: $newName)
            Button(String(localized: "Create")) {
                let p = Project(name: newName.isEmpty ? String(localized: "Untitled project") : newName)
                p.log(String(localized: "Project created"))
                context.insert(p); try? context.save(); newName = ""
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }
}

struct ProjectDetailView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @Query private var threads: [ChatThread]
    @State private var showImporter = false
    @State private var exportURL: URL?
    @State private var error: String?
    @State private var notice: String?

    init(project: Project) {
        self.project = project
        let id: UUID? = project.id
        _threads = Query(filter: #Predicate<ChatThread> { $0.projectID == id }, sort: \ChatThread.updatedAt, order: .reverse)
    }

    var body: some View {
        Form {
            SCSection(String(localized: "Details")) {
                TextField(String(localized: "Name"), text: $project.name)
                TextField(String(localized: "Description"), text: $project.summary, axis: .vertical)
            }
            SCSection(String(localized: "Instructions")) {
                TextEditor(text: $project.instructions).frame(minHeight: 100)
            }
            SCSection(String(localized: "Project memory")) {
                TextEditor(text: $project.memoryNotes).frame(minHeight: 80)
            }
            SCSection(String(localized: "Chats")) {
                Button { newChat() } label: { Label(String(localized: "New chat in project"), systemImage: "square.and.pencil") }
                ForEach(threads) { t in
                    Button(t.displayTitle) {
                        app.openThread(t.id)
                        app.sidebarDestination = .chats
                    }
                }
            }
            SCSection(String(localized: "Work")) {
                NavigationLink { WorkSessionView(project: project) } label: { Label(String(localized: "Start Work task"), systemImage: "hammer") }
            }
            SCSection(String(localized: "Files")) {
                ForEach(project.files.sorted { $0.path < $1.path }) { f in
                    NavigationLink { FilePreview(file: f) } label: {
                        VStack(alignment: .leading) {
                            Text(f.path).font(.subheadline.monospaced())
                            Text(ByteCountFormatter.string(fromByteCount: Int64(f.content.count), countStyle: .file)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { idx in
                    let sorted = project.files.sorted { $0.path < $1.path }
                    idx.map { sorted[$0] }.forEach { context.delete($0) }
                    try? context.save()
                }
                Button { showImporter = true } label: { Label(String(localized: "Import files or ZIP"), systemImage: "square.and.arrow.down") }
                Button { exportZIP() } label: { Label(String(localized: "Export as ZIP"), systemImage: "doc.zipper") }
                    .disabled(project.files.isEmpty)
                if let exportURL { ShareLink(item: exportURL) { Label(exportURL.lastPathComponent, systemImage: "square.and.arrow.up") } }
                if let notice { Text(notice).foregroundStyle(.secondary).font(.footnote) }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }
            SCSection(String(localized: "Activity")) {
                ForEach(project.activity.reversed(), id: \.self) { a in
                    VStack(alignment: .leading) {
                        Text(a.text).font(.subheadline)
                        Text(a.date.formatted()).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scScreen()
        .navigationTitle(project.name)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            do {
                let r = try ProjectImporter.importURLs(urls, into: project, context: context)
                error = nil
                notice = String(localized: "\(r.added) added, \(r.updated) updated")
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear { project.updatedAt = Date(); try? context.save() }
    }

    private func newChat() {
        let t = ChatThread(selection: app.settings.data.defaultSelection, projectID: project.id)
        context.insert(t)
        try? context.save()
        app.openThread(t.id)
        app.sidebarDestination = .chats
    }

    private func exportZIP() {
        do {
            exportURL = try ProjectArchiver.zip(project: project)
            project.log(String(localized: "Exported ZIP"))
        } catch { self.error = error.localizedDescription }
    }
}

struct FilePreview: View {
    let file: ProjectFile
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(String(data: file.content, encoding: .utf8) ?? String(localized: "Binary file"))
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .padding()
        }
        .scScreen()
        .navigationTitle(file.path)
        .toolbar {
            ShareLink(item: String(data: file.content, encoding: .utf8) ?? "")
        }
    }
}

/// Creates ZIP archives without third-party code: NSFileCoordinator's `.forUploading`
/// option zips a directory.
enum ProjectArchiver {
    static func zip(project: Project) throws -> URL {
        try zip(name: project.name, files: project.files.map { ($0.path, $0.content) })
    }

    static func zip(name: String, files: [(String, Data)]) throws -> URL {
        let fm = FileManager.default
        let safe = name.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ ")).inverted).joined()
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(safe.isEmpty ? "Project" : safe)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, data) in files {
            guard let clean = FileExtractor.sanitize(path) else { continue }
            let url = root.appendingPathComponent(clean)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        var resultURL: URL?
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading, error: &coordError) { zipped in
            let dest = fm.temporaryDirectory.appendingPathComponent("\(root.lastPathComponent).zip")
            try? fm.removeItem(at: dest)
            do { try fm.copyItem(at: zipped, to: dest); resultURL = dest } catch { copyError = error }
        }
        if let coordError { throw coordError }
        if let copyError { throw copyError }
        guard let resultURL else { throw AIProviderError.invalidFile("zip") }
        return resultURL
    }
}
