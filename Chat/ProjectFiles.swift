import SwiftUI
import WebKit
import QuickLook
import UniformTypeIdentifiers
import CryptoKit
import SmartCodeKit

/// Writes generated files to disk for ZIP export and live preview.
enum ProjectExport {
    private static let cache = NSCache<NSString, FilesBox>()
    final class FilesBox { let files: [GeneratedFile]; init(_ f: [GeneratedFile]) { files = f } }

    /// Cached file extraction for a finished message.
    static func files(in text: String) -> [GeneratedFile] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.files }
        let files = FileExtractor.extract(from: text)
        cache.setObject(FilesBox(files), forKey: key)
        return files
    }

    static func shouldOffer(_ files: [GeneratedFile]) -> Bool {
        files.count >= 2 || files.contains { $0.path.lowercased().hasSuffix(".html") }
    }

    static func hash(_ files: [GeneratedFile]) -> String {
        var hasher = SHA256()
        for f in files { hasher.update(data: Data(f.path.utf8)); hasher.update(data: Data(f.content.utf8)) }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Project name: shared top-level folder, package.json "name", or "projekt".
    static func name(for files: [GeneratedFile]) -> String {
        let tops = Set(files.compactMap { $0.path.split(separator: "/").count > 1 ? String($0.path.split(separator: "/")[0]) : nil })
        if tops.count == 1, files.allSatisfy({ $0.path.contains("/") }), let only = tops.first { return only }
        if let pkg = files.first(where: { $0.path.hasSuffix("package.json") }),
           let json = try? JSONSerialization.jsonObject(with: Data(pkg.content.utf8)) as? [String: Any],
           let n = json["name"] as? String, !n.isEmpty {
            return n.replacingOccurrences(of: "/", with: "-")
        }
        return String(localized: "project")
    }

    static func zipURL(for files: [GeneratedFile]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exports/\(hash(files))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name(for: files)).zip")
        if !FileManager.default.fileExists(atPath: url.path) {
            let data = ZipArchive.make(files.map { ZipArchive.Entry(path: $0.path, data: Data($0.content.utf8)) })
            try data.write(to: url, options: .atomic)
        }
        return url
    }

    /// Writes the files into a folder and returns (folder, entry HTML file).
    static func previewFolder(for files: [GeneratedFile]) throws -> (URL, URL)? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("previews/\(hash(files))", isDirectory: true)
        for f in files {
            let url = dir.appendingPathComponent(f.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(f.content.utf8).write(to: url, options: .atomic)
        }
        let html = files.map(\.path).filter { $0.lowercased().hasSuffix(".html") }
        let entry = html.first { $0.lowercased() == "index.html" }
            ?? html.first { $0.lowercased().hasSuffix("/index.html") }
            ?? html.sorted { $0.count < $1.count }.first
        guard let entry else { return nil }
        return (dir, dir.appendingPathComponent(entry))
    }

    static func formatSize(_ files: [GeneratedFile]) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(files.reduce(0) { $0 + $1.content.utf8.count }), countStyle: .file)
    }
}

/// Card under an answer that contains a multi-file project: ZIP download, live preview, file browser.
struct ProjectFilesCard: View {
    let files: [GeneratedFile]
    @State private var zipURL: URL?
    @State private var zipError: String?
    @State private var showPreview = false
    @State private var showFiles = false

    private var hasHTML: Bool { files.contains { $0.path.lowercased().hasSuffix(".html") } }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            HStack(spacing: DS.Spacing.m) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(ProjectExport.name(for: files)).font(.subheadline.weight(.semibold))
                    Text(String(localized: "\(files.count) files · \(ProjectExport.formatSize(files))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: DS.Spacing.s) {
                if hasHTML {
                    Button { showPreview = true } label: {
                        Label(String(localized: "Preview"), systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primaryPill)
                }
                if let zipURL {
                    ShareLink(item: zipURL) {
                        Label("ZIP", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("downloadZip")
                }
                Button { showFiles = true } label: {
                    Label(String(localized: "Files"), systemImage: "folder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)
            if let zipError { Text(zipError).font(.caption).foregroundStyle(.red) }
        }
        .padding(DS.Spacing.l)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .task(id: ProjectExport.hash(files)) {
            do { zipURL = try ProjectExport.zipURL(for: files) } catch { zipError = error.localizedDescription }
        }
        .fullScreenCover(isPresented: $showPreview) { ProjectPreviewView(files: files) }
        .sheet(isPresented: $showFiles) { ProjectFilesBrowser(files: files, zipURL: zipURL) }
    }
}

enum FileIcon {
    static func symbol(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm": return "globe"
        case "css", "scss": return "paintbrush"
        case "js", "ts", "jsx", "tsx", "mjs": return "curlybraces"
        case "json", "yml", "yaml", "toml": return "gearshape"
        case "md": return "doc.richtext"
        case "png", "jpg", "jpeg", "svg", "gif", "webp": return "photo"
        case "swift", "py", "go", "rs", "java", "kt", "c", "cpp", "cs", "rb", "php": return "chevron.left.forwardslash.chevron.right"
        default: return "doc.text"
        }
    }
}

struct ProjectFilesBrowser: View {
    let files: [GeneratedFile]
    let zipURL: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(files, id: \.path) { f in
                NavigationLink {
                    ScrollView {
                        CodeBlockView(language: (f.path as NSString).pathExtension, code: f.content)
                            .padding()
                    }
                    .navigationTitle((f.path as NSString).lastPathComponent)
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(f.path, systemImage: FileIcon.symbol(for: f.path)).font(.callout.monospaced())
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Files"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Done")) { dismiss() } }
                if let zipURL {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: zipURL) { Image(systemName: "square.and.arrow.up") }
                    }
                }
            }
        }
    }
}

/// Live preview of a generated website: files are written to a private folder so relative
/// links (CSS, JS, images, other pages) work. No cookies or storage are kept.
struct ProjectPreviewView: View {
    let files: [GeneratedFile]
    @Environment(\.dismiss) private var dismiss
    @State private var target: (URL, URL)?
    @State private var error: String?
    @State private var reloadToken = UUID()
    @State private var desktop = false

    var body: some View {
        NavigationStack {
            Group {
                if let target {
                    FilePreviewWebView(folder: target.0, entry: target.1, desktop: desktop)
                        .id(reloadToken)
                        .ignoresSafeArea(edges: .bottom)
                } else if let error {
                    ContentUnavailableView(String(localized: "Preview unavailable"), systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(String(localized: "Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Done")) { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { desktop.toggle(); reloadToken = UUID() } label: {
                        Image(systemName: desktop ? "iphone" : "desktopcomputer")
                    }
                    .accessibilityLabel(String(localized: "Toggle desktop layout"))
                    Button { reloadToken = UUID() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(String(localized: "Reload"))
                }
            }
        }
        .task {
            do {
                if let t = try ProjectExport.previewFolder(for: files) { target = t }
                else { error = String(localized: "The project has no HTML file.") }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct FilePreviewWebView: UIViewRepresentable {
    let folder: URL
    let entry: URL
    var desktop = false

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.loadFileURL(entry, allowingReadAccessTo: folder)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

// MARK: - File cards (every generated file is a real, downloadable file)

enum GeneratedFileStore {
    /// Writes the file with its real name and extension (kept per content, so it can be reopened later).
    static func url(for file: GeneratedFile) throws -> URL {
        let key = ProjectExport.hash([file])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("files/\(key)", isDirectory: true)
        let name = (file.path as NSString).lastPathComponent
        let url = dir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(file.content.utf8).write(to: url, options: .atomic)
        }
        return url
    }

    static func typeName(for path: String) -> String {
        let ext = (path as NSString).pathExtension
        if let type = UTType(filenameExtension: ext), let desc = type.localizedDescription, !desc.isEmpty { return desc }
        return ext.isEmpty ? String(localized: "File") : ext.uppercased()
    }

    static func canPreview(_ url: URL) -> Bool {
        QLPreviewController.canPreview(url as NSURL)
    }
}

/// One file as a card: name, type, size; tap to preview; download button saves or shares it.
struct FileCardRow: View {
    let file: GeneratedFile
    @State private var url: URL?
    @State private var showPreview = false

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            Button { showPreview = true } label: {
                HStack(spacing: DS.Spacing.m) {
                    Image(systemName: FileIcon.symbol(for: file.path))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text((file.path as NSString).lastPathComponent)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(GeneratedFileStore.typeName(for: file.path)) · \(ByteCountFormatter.string(fromByteCount: Int64(file.content.utf8.count), countStyle: .file))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fileCard-\((file.path as NSString).lastPathComponent)")
            if let url {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(String(localized: "Save to Files"))
                .accessibilityIdentifier("downloadFile")
            }
        }
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .task(id: file.content.hashValue) { url = try? GeneratedFileStore.url(for: file) }
        .sheet(isPresented: $showPreview) { FilePreviewSheet(file: file, url: url) }
    }
}

/// Preview of one file: iOS Quick Look where possible, otherwise the content as code.
struct FilePreviewSheet: View {
    let file: GeneratedFile
    let url: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let url, GeneratedFileStore.canPreview(url) {
                    QuickLookView(url: url).ignoresSafeArea(edges: .bottom)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.Spacing.m) {
                            Label(String(localized: "No preview for this file type – showing the content."), systemImage: "eye.slash")
                                .font(.footnote).foregroundStyle(.secondary)
                            CodeBlockView(language: (file.path as NSString).pathExtension, code: file.content)
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle((file.path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Done")) { dismiss() } }
                if let url {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) { Label(String(localized: "Save to Files"), systemImage: "square.and.arrow.down") }
                    }
                }
            }
        }
    }
}

struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

/// All files of an answer: a project card (ZIP, website preview) for several files, plus one card per file.
struct GeneratedFilesView: View {
    let files: [GeneratedFile]
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            if ProjectExport.shouldOffer(files) {
                ProjectFilesCard(files: files)
            }
            let visible = showAll ? files : Array(files.prefix(6))
            ForEach(visible, id: \.path) { FileCardRow(file: $0) }
            if files.count > 6 {
                Button(showAll ? String(localized: "Show less") : String(localized: "Show all \(files.count) files")) {
                    AnimationManager.animate(.expand) { showAll.toggle() }
                }
                .font(.footnote)
            }
        }
    }
}
