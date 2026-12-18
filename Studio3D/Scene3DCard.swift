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
                Scene3DGenerateCard(block: component.block, request: request, key: key)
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
