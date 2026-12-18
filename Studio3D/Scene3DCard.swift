import SwiftUI
import PhotosUI
import SmartCodeKit

/// A `scene3d` block in a chat answer: interactive 3D preview with play/pause, full screen,
/// Studio, AR and downloads – plus what was really done to build it.
struct Scene3DCardView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppState.self) private var app
    let component: UIScene3D
    let raw: String
    @State private var resolved: Scene3DStore.Resolved?
    @State private var failure: String?
    @State private var model: Studio3DModel?
    @State private var studio: StudioPresentation?
    @State private var exports = Scene3DExportState()
    @State private var triangles = 0
    @Namespace private var zoom

    struct StudioPresentation: Identifiable { let id = UUID(); let sceneID: String; let viewer: Bool }

    /// Stable across launches (Swift's hashValue is not), so a block always maps to the same version.
    private var key: String { Scene3DCardView.stableKey(raw) }

    static func stableKey(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 36) + "-" + String(s.utf8.count)
    }

    var body: some View {
        Group {
            switch component.block.content {
            case .external(let request):
                Scene3DExternalCard(block: component.block, request: request)
            default:
                sceneCard
            }
        }
        .task(id: key) { resolve() }
    }

    private var sceneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ZStack(alignment: .bottomTrailing) {
                if let model {
                    Scene3DViewport(model: model, editing: false)
                        .frame(height: 290)
                        .background(theme.surfaceRaised.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .modifier(ZoomSource(id: model.sceneID, namespace: zoom))
                        .accessibilityIdentifier("scene3dViewport")
                } else if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 290)
                }
                if let model { controls(model) }
            }
            if let r = resolved { buildInfo(r) }
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .fullScreenCover(item: $studio) { p in
            Studio3DView(sceneID: p.sceneID, viewerMode: p.viewer)
                .modifier(ZoomDestination(id: p.sceneID, namespace: zoom))
        }
        .sheet(item: Binding(get: { exports.shareURL }, set: { exports.shareURL = $0 })) { f in ActivityShareSheet(items: [f.url]) }
        .fullScreenCover(item: Binding(get: { exports.arURL }, set: { exports.arURL = $0 })) { f in
            Scene3DARPreview(url: f.url).ignoresSafeArea()
        }
        .alert(String(localized: "Export failed"), isPresented: Binding(get: { exports.error != nil }, set: { if !$0 { exports.error = nil } })) {
            Button("OK") { exports.error = nil }
        } message: { Text(exports.error ?? "") }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(component.header.title ?? resolved?.document.title ?? "3D")
                    .font(.system(size: 16, weight: .semibold))
                if let r = resolved {
                    Text(String(localized: "Version \(r.version)") + (r.latest > r.version ? " · " + String(localized: "newer version \(r.latest) in the Studio") : ""))
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            Spacer()
            Image(systemName: "cube.transparent").foregroundStyle(theme.textTertiary)
        }
    }

    private func controls(_ model: Studio3DModel) -> some View {
        HStack(spacing: 14) {
            if model.duration > 0 {
                Button { model.playing.toggle(); Haptics.tap() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(model.playing ? String(localized: "Pause animation") : String(localized: "Play animation"))
            }
            Button { studio = StudioPresentation(sceneID: model.sceneID, viewer: true) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .accessibilityLabel(String(localized: "Full screen"))
            Button { studio = StudioPresentation(sceneID: model.sceneID, viewer: false) } label: { Image(systemName: "slider.horizontal.3") }
                .accessibilityLabel(String(localized: "Open in 3D Studio"))
                .accessibilityIdentifier("openStudioButton")
            if Scene3DARPreview.isSupported {
                Button { exports.openAR(model.doc) } label: { Image(systemName: "arkit") }
                    .accessibilityLabel(String(localized: "View in AR"))
            }
            Scene3DExportMenu(doc: model.doc, mode: .realistic, state: exports)
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassSurface(cornerRadius: 18)
        .padding(10)
    }

    /// Real numbers of what was built (no simulated progress).
    private func buildInfo(_ r: Scene3DStore.Resolved) -> some View {
        let doc = r.document
        let tris = triangles
        let generators = Set(doc.objects.compactMap(\.generator))
        var parts = [String(localized: "\(doc.objects.filter { $0.type != .group }.count) objects"),
                     String(localized: "\(tris) triangles"),
                     String(localized: "\(doc.animations.count) animations")]
        if !generators.isEmpty { parts.append(String(localized: "procedural: \(generators.sorted().joined(separator: ", "))")) }
        parts.append(String(localized: "built on the iPhone in \(r.milliseconds) ms, no external service"))
        return VStack(alignment: .leading, spacing: 4) {
            Text(parts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
            ForEach(r.warnings.prefix(4), id: \.self) { w in
                Label(w, systemImage: "exclamationmark.circle").font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    private func resolve() {
        let threadID = app.selectedThreadID
        switch Scene3DStore.shared.resolve(component.block, key: key, threadID: threadID) {
        case .success(let r):
            resolved = r
            triangles = Scene3DEditor.triangleCount(r.document, quality: .medium, external: Scene3DStore.shared.meshLookup(r.document.id))
            if let model { model.load(r.document, version: r.version) }
            else { model = Studio3DModel(document: r.document, version: r.version, readOnly: true, quality: .medium) }
        case .failure(let e):
            failure = e.message
        }
    }
}

/// Zoom transition from the card into the Studio (iOS 18+); plain cover below.
struct ZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.matchedTransitionSource(id: id, in: namespace) } else { content }
    }
}

struct ZoomDestination: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.navigationTransition(.zoom(sourceID: id, in: namespace)) } else { content }
    }
}

/// External generation (Meshy / Tripo): shows the cost first, starts only on tap, then the provider's real progress.
struct Scene3DExternalCard: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppState.self) private var app
    let block: Scene3DBlock
    let request: Scene3DExternalRequest
    @State private var provider: Scene3DProviderKind = .meshy
    @State private var starting = false
    @State private var error: String?
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var studio: Scene3DCardView.StudioPresentation?
    private var jobs: Scene3DJobs { Scene3DJobs.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(block.title ?? String(localized: "Realistic 3D model"), systemImage: "cube.transparent.fill")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
            }
            Text(request.prompt).font(.callout).foregroundStyle(theme.textSecondary).lineLimit(4)
            if let job = jobs.job(block.id) {
                jobView(job)
            } else {
                Picker(String(localized: "Service"), selection: $provider) {
                    ForEach(Scene3DProviderKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(provider.costNote).font(.caption).foregroundStyle(theme.textSecondary)
                if app.settings.data.scene3DPaidApproved?.contains(provider.rawValue) != true {
                    Label(String(localized: "Allow \(provider.title) and add your key in Settings › 3D Studio."), systemImage: "lock")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(image == nil ? String(localized: "Use a photo (image to 3D)") : String(localized: "Photo selected"), systemImage: "photo")
                            .font(.footnote)
                    }
                    Spacer()
                    Button {
                        start()
                    } label: {
                        if starting { ProgressView() } else { Text(String(localized: "Generate (paid)")).fontWeight(.semibold) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(starting || app.settings.data.scene3DPaidApproved?.contains(provider.rawValue) != true)
                }
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red) }
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onChange(of: photo) { _, item in
            Task { if let data = try? await item?.loadTransferable(type: Data.self) { image = UIImage(data: data) } }
        }
        .fullScreenCover(item: $studio) { p in Studio3DView(sceneID: p.sceneID, viewerMode: p.viewer) }
        .task { jobs.app = app; jobs.resumeAll() }
    }

    @ViewBuilder
    private func jobView(_ job: Scene3DJobs.Job) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch job.state {
            case .pending, .running:
                ProgressView(value: Double(job.progress), total: 100)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(String(localized: "\(job.provider.title): \(job.rawStatus.lowercased()) · \(job.progress) % · \(Int(Date().timeIntervalSince(job.startedAt))) s"))
                        .font(.caption.monospacedDigit()).foregroundStyle(theme.textSecondary)
                }
                Text(String(localized: "Runs on \(job.provider.title)'s servers and continues while SmartCode is closed."))
                    .font(.caption2).foregroundStyle(theme.textTertiary)
                if let e = job.error { Text(e).font(.caption2).foregroundStyle(.orange) }
            case .succeeded:
                if let doc = Scene3DStore.shared.latest(job.sceneID) {
                    Scene3DViewport(model: Studio3DModel(document: doc, version: Scene3DStore.shared.latestVersion(job.sceneID), readOnly: true), editing: false)
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    HStack {
                        Text(String(localized: "Generated by \(job.provider.title) in \(Int((job.finishedAt ?? Date()).timeIntervalSince(job.startedAt))) s"))
                            .font(.caption).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Button(String(localized: "Open in 3D Studio")) { studio = .init(sceneID: job.sceneID, viewer: false) }
                            .font(.footnote.weight(.semibold))
                    }
                }
            case .failed:
                Label(job.error ?? String(localized: "Generation failed"), systemImage: "xmark.octagon").font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private func start() {
        starting = true
        error = nil
        Task {
            defer { starting = false }
            do {
                jobs.app = app
                try await jobs.start(provider: provider, prompt: request.prompt, image: image, sceneID: block.id, title: block.title ?? request.prompt,
                                     threadID: app.selectedThreadID)
                Haptics.success()
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
        }
    }
}

/// Still image of a scene for image/PDF exports of a chat answer (rendered offscreen with Metal).
struct Scene3DStaticImage: View {
    let block: Scene3DBlock
    let raw: String

    var body: some View {
        if let doc = document, let image = try? Scene3DFiles.render(doc, size: CGSize(width: 900, height: 600), mode: .material) {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            Label(block.title ?? "3D", systemImage: "cube.transparent")
        }
    }

    private var document: Scene3DDocument? {
        if case .scene(let d) = block.content { return Scene3DStore.shared.latest(d.id) ?? d }
        if case .edit(let base, _) = block.content { return Scene3DStore.shared.latest(base) }
        return Scene3DStore.shared.latest(block.id)
    }
}
