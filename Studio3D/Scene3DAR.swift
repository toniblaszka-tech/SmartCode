import SwiftUI
import QuickLook
import ARKit
import RealityKit
import SmartCodeKit

/// AR preview through Apple's AR Quick Look (RealityKit + ARKit): place the model on a surface, move,
/// rotate and scale it, and see it at its real size (scene units are meters).
struct Scene3DARPreview: UIViewControllerRepresentable {
    let url: URL

    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            let item = ARQuickLookPreviewItem(fileAt: url)
            item.allowsContentScaling = true
            return item
        }
    }
}

/// Export / AR actions shared by the chat card and the Studio.
@MainActor
@Observable
final class Scene3DExportState {
    var busy: Scene3DExportFormat?
    var progress: Double = 0
    var shareURL: ExportFile?
    var arURL: ExportFile?
    var error: String?

    func export(_ doc: Scene3DDocument, _ format: Scene3DExportFormat, mode: Scene3DRenderMode) {
        guard busy == nil else { return }
        busy = format
        progress = 0
        Task {
            defer { busy = nil }
            do {
                let url = try await Scene3DFiles.export(doc, format: format, renderMode: mode) { [weak self] p in self?.progress = p }
                shareURL = ExportFile(url: url)
                Haptics.success()
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
        }
    }

    /// Files made by Blender on the server (original .blend, FBX, Blender USDZ, Cycles renders).
    func exportBlender(sceneID: String, format: String, quality: String) {
        guard busy == nil else { return }
        busy = format == "mp4" ? .mp4 : format == "png" ? .png : .glb
        progress = 0
        Task {
            defer { busy = nil }
            do {
                let url = try await BlenderJobs.shared.exportOnServer(sceneID: sceneID, format: format, quality: quality) { [weak self] p in
                    Task { @MainActor in self?.progress = p }
                }
                shareURL = ExportFile(url: url)
                Haptics.success()
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
        }
    }

    func openAR(_ doc: Scene3DDocument) {
        guard busy == nil else { return }
        busy = .usdz
        Task {
            defer { busy = nil }
            do { arURL = ExportFile(url: try await Scene3DFiles.export(doc, format: .usdz)) }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct Scene3DExportMenu: View {
    let doc: Scene3DDocument
    let mode: Scene3DRenderMode
    let state: Scene3DExportState

    var body: some View {
        Menu {
            Section(String(localized: "3D model")) {
                ForEach([Scene3DExportFormat.glb, .usdz, .obj, .stl, .usda, .gltf]) { f in
                    Button { state.export(doc, f, mode: mode) } label: { Label(f.title, systemImage: f.symbol) }
                }
            }
            Section(String(localized: "Render")) {
                ForEach([Scene3DExportFormat.png, .jpeg, .mp4]) { f in
                    Button { state.export(doc, f, mode: mode) } label: { Label(f.title, systemImage: f.symbol) }
                }
            }
            if BlenderJobs.shared.latestInfo(doc.id) != nil {
                Section(String(localized: "Blender (your server)")) {
                    let quality = UserDefaultsQuality.render
                    Button { state.exportBlender(sceneID: doc.id, format: "blend", quality: quality) } label: { Label(String(localized: "Original .blend for Blender desktop"), systemImage: "doc") }
                    Button { state.exportBlender(sceneID: doc.id, format: "fbx", quality: quality) } label: { Label("FBX", systemImage: "cube") }
                    Button { state.exportBlender(sceneID: doc.id, format: "usdz", quality: quality) } label: { Label(String(localized: "USDZ (Blender)"), systemImage: "arkit") }
                    Button { state.exportBlender(sceneID: doc.id, format: "png", quality: quality) } label: { Label(String(localized: "Cycles render (PNG)"), systemImage: "photo") }
                    Button { state.exportBlender(sceneID: doc.id, format: "mp4", quality: quality) } label: { Label(String(localized: "Cycles animation (MP4)"), systemImage: "film") }
                }
            }
        } label: {
            if let busy = state.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    if busy == .mp4 { Text("\(Int(state.progress * 100)) %").font(.caption.monospacedDigit()) }
                }
            } else {
                Image(systemName: "square.and.arrow.down")
            }
        }
        .accessibilityLabel(String(localized: "Download or share"))
        .disabled(state.busy != nil)
    }
}

/// Render quality for Blender exports (Settings › 3D Studio › Blender AI).
enum UserDefaultsQuality {
    @MainActor static var render: String { BlenderJobs.shared.app?.settings.data.blenderRenderQuality ?? "standard" }
}
