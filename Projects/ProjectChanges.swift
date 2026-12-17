import SwiftUI
import SwiftData
import SmartCodeKit

// MARK: - Import

/// Imports single files and whole ZIP archives into a project.
enum ProjectImporter {
    struct Outcome { var added = 0; var updated = 0; var skipped = 0 }

    @MainActor
    static func importURLs(_ urls: [URL], into project: Project, context: ModelContext) throws -> Outcome {
        var outcome = Outcome()
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            if url.pathExtension.lowercased() == "zip" {
                for entry in try ZipReader.read(data) {
                    upsert(path: entry.path, data: entry.data, into: project, context: context, outcome: &outcome)
                }
                project.log(String(localized: "Imported \(url.lastPathComponent)"))
            } else {
                guard data.count <= 8 * 1024 * 1024 else { outcome.skipped += 1; continue }
                guard let path = FileExtractor.sanitize(url.lastPathComponent) else { outcome.skipped += 1; continue }
                upsert(path: path, data: data, into: project, context: context, outcome: &outcome)
                project.log(String(localized: "Imported \(path)"))
            }
        }
        project.updatedAt = Date()
        try context.save()
        return outcome
    }

    @MainActor
    static func upsert(path: String, data: Data, into project: Project, context: ModelContext, outcome: inout Outcome) {
        if let existing = project.files.first(where: { $0.path == path }) {
            if existing.content != data {
                existing.content = data
                existing.updatedAt = Date()
                outcome.updated += 1
            }
        } else {
            let file = ProjectFile(path: path, content: data)
            file.project = project
            context.insert(file)
            outcome.added += 1
        }
    }

    /// A readable project name from a file or ZIP name ("my-shop.zip" → "my-shop").
    static func projectName(for urls: [URL]) -> String {
        guard let first = urls.first else { return String(localized: "New project") }
        let name = first.deletingPathExtension().lastPathComponent
        return name.isEmpty ? String(localized: "New project") : name
    }
}

// MARK: - Proposed changes

/// A file the AI proposed in an answer, compared with the project.
struct ProposedChange: Identifiable {
    var id: String { path }
    let path: String
    let proposed: String
    let original: String?
    let diff: LineDiff

    var isNew: Bool { original == nil }
    var isApplied: Bool { diff.isEmpty }

    private final class Box { let value: [ProposedChange]; init(_ v: [ProposedChange]) { value = v } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 40; return c }()

    /// Cached per answer and project state (diffs of large files are not recomputed on every render).
    @MainActor
    static func changes(in text: String, project: Project) -> [ProposedChange] {
        let key = "\(project.id)|\(project.updatedAt.timeIntervalSince1970)|\(project.files.count)|\(text.hashValue)" as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let value = compute(in: text, project: project)
        cache.setObject(Box(value), forKey: key)
        return value
    }

    @MainActor
    private static func compute(in text: String, project: Project) -> [ProposedChange] {
        let files = ProjectExport.files(in: text)
        guard !files.isEmpty else { return [] }
        let existing = Dictionary(project.files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return files.compactMap { f in
            let original = existing[f.path].flatMap { String(data: $0.content, encoding: .utf8) }
            if existing[f.path] != nil && original == nil { return nil }   // binary file: never overwrite from text
            let proposed = matchTrailingNewline(f.content, like: original)
            return ProposedChange(path: f.path, proposed: proposed, original: original,
                                  diff: LineDiff(old: original ?? "", new: proposed))
        }
    }

    /// The extractor always ends files with a newline; keep the project's own convention.
    static func matchTrailingNewline(_ text: String, like original: String?) -> String {
        guard let original, !original.hasSuffix("\n"), text.hasSuffix("\n") else { return text }
        return String(text.dropLast())
    }

    @MainActor
    func apply(hunks accepted: Set<Int>, to project: Project, context: ModelContext) {
        let result = original == nil && accepted.count == diff.hunks.count ? proposed : diff.apply(accepted: accepted)
        if let file = project.files.first(where: { $0.path == path }) {
            file.content = Data(result.utf8)
            file.updatedAt = Date()
        } else {
            let file = ProjectFile(path: path, content: Data(result.utf8))
            file.project = project
            context.insert(file)
        }
        project.log(isNew ? String(localized: "Added \(path)") : String(localized: "Changed \(path)"))
        try? context.save()
    }
}

/// Card under an answer in a project chat: the proposed file changes, to review and accept one by one.
struct ProjectChangesCard: View {
    @Environment(\.modelContext) private var context
    let text: String
    @Bindable var project: Project
    @State private var reviewing: ProposedChange?
    @State private var refresh = 0

    var body: some View {
        let changes = ProposedChange.changes(in: text, project: project)
        let pending = changes.filter { !$0.isApplied }
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label(pending.isEmpty ? String(localized: "All changes applied")
                                          : String(localized: "\(pending.count) proposed changes"),
                          systemImage: pending.isEmpty ? "checkmark.circle.fill" : "doc.badge.gearshape")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(pending.isEmpty ? .green : .primary)
                    Spacer()
                    if pending.count > 1 {
                        Button(String(localized: "Apply all")) {
                            for c in pending { c.apply(hunks: Set(c.diff.hunks.map(\.id)), to: project, context: context) }
                            refresh += 1
                            Haptics.success()
                        }
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("applyAllChanges")
                    }
                }
                .padding(DS.Spacing.m)
                Divider()
                ForEach(changes) { change in
                    Button { reviewing = change } label: {
                        HStack(spacing: DS.Spacing.s) {
                            Image(systemName: change.isApplied ? "checkmark.circle.fill" : (change.isNew ? "plus.square" : "pencil"))
                                .foregroundStyle(change.isApplied ? .green : .secondary)
                                .frame(width: 20)
                            Text(change.path).font(.footnote.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if change.isApplied {
                                Text("Applied").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("+\(change.diff.addedLines)").font(.caption.monospaced()).foregroundStyle(.green)
                                Text("−\(change.diff.removedLines)").font(.caption.monospaced()).foregroundStyle(.red)
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, DS.Spacing.m)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(change.isApplied)
                }
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .id(refresh)
            .sheet(item: $reviewing) { change in
                DiffReviewView(change: change) { accepted in
                    change.apply(hunks: accepted, to: project, context: context)
                    refresh += 1
                    Haptics.success()
                }
            }
        }
    }
}

/// Shows one file's changes as hunks; each hunk can be accepted or skipped.
struct DiffReviewView: View {
    let change: ProposedChange
    let onApply: (Set<Int>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var accepted: Set<Int>

    init(change: ProposedChange, onApply: @escaping (Set<Int>) -> Void) {
        self.change = change
        self.onApply = onApply
        _accepted = State(initialValue: Set(change.diff.hunks.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Spacing.m) {
                    if change.isNew {
                        Label(String(localized: "New file"), systemImage: "plus.square").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(change.diff.hunks) { hunk in
                        hunkView(hunk)
                    }
                }
                .padding()
            }
            .navigationTitle(change.path.split(separator: "/").last.map(String.init) ?? change.path)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(accepted.count == change.diff.hunks.count ? String(localized: "Apply")
                                                                     : String(localized: "Apply \(accepted.count)")) {
                        onApply(accepted)
                        dismiss()
                    }
                    .disabled(accepted.isEmpty)
                    .accessibilityIdentifier("applyChanges")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Text(change.path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(accepted.isEmpty ? String(localized: "Select all") : String(localized: "Select none")) {
                        accepted = accepted.isEmpty ? Set(change.diff.hunks.map(\.id)) : []
                    }
                    .font(.footnote)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
    }

    private func hunkView(_ hunk: LineDiff.Hunk) -> some View {
        let on = accepted.contains(hunk.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if on { accepted.remove(hunk.id) } else { accepted.insert(hunk.id) }
                Haptics.tap()
            } label: {
                HStack {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Color.accentColor : .secondary)
                    Text(change.isNew ? String(localized: "Content") : String(localized: "Line \(hunk.oldLine)"))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(on ? String(localized: "Accept") : String(localized: "Skip"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, DS.Spacing.m)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(hunk.removed.prefix(400).enumerated()), id: \.offset) { _, line in
                    diffLine("−", line, color: .red)
                }
                ForEach(Array(hunk.added.prefix(400).enumerated()), id: \.offset) { _, line in
                    diffLine("+", line, color: .green)
                }
                if hunk.removed.count > 400 || hunk.added.count > 400 {
                    Text("…").font(.caption).foregroundStyle(.secondary).padding(.horizontal, DS.Spacing.m)
                }
            }
            .padding(.bottom, 6)
        }
        .background(CodeTheme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(on ? Color.accentColor.opacity(0.6) : Color.white.opacity(0.06), lineWidth: on ? 1.5 : 1))
        .opacity(on ? 1 : 0.55)
        .environment(\.colorScheme, .dark)
    }

    private func diffLine(_ sign: String, _ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(sign).foregroundStyle(color)
            Text(text.isEmpty ? " " : text).foregroundStyle(CodeTheme.text)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14))
    }
}
