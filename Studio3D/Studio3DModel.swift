import Foundation
import Observation
import SmartCodeKit

/// State of one open scene (Studio or chat preview): document, selection, tools, undo history.
@Observable
@MainActor
final class Studio3DModel {
    enum Tool: String, CaseIterable, Identifiable {
        case select, move, rotate, scale
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .select: return "cursorarrow"
            case .move: return "arrow.up.and.down.and.arrow.left.and.right"
            case .rotate: return "rotate.3d"
            case .scale: return "arrow.up.left.and.arrow.down.right"
            }
        }
        var title: String {
            switch self {
            case .select: return String(localized: "Select")
            case .move: return String(localized: "Move")
            case .rotate: return String(localized: "Rotate")
            case .scale: return String(localized: "Scale")
            }
        }
    }

    enum CameraView: Equatable { case frame, front, back, top, right, left, perspective }

    let sceneID: String
    let readOnly: Bool
    private(set) var doc: Scene3DDocument
    /// Increases with every change of `doc` (the viewport syncs on it).
    private(set) var revision = 0
    var selection: String? { didSet { if !readOnly, oldValue != selection { Scene3DStore.shared.select(selection, in: sceneID) } } }
    var multiSelection: Set<String> = []
    var multiSelect = false
    var tool: Tool = .select
    var renderMode: Scene3DRenderMode = .material
    var orthographic = false
    var snapping = false
    var playing = false
    var time: Double = 0
    var quality: Scene3DQuality
    var cameraRequest: (view: CameraView, id: Int)?
    var hiddenLayers: Set<String> = []
    private(set) var undoStack: [Scene3DDocument] = []
    private(set) var redoStack: [Scene3DDocument] = []
    private(set) var dirty = false
    private var liveStart: Scene3DDocument?
    var loadedVersion: Int

    init(document: Scene3DDocument, version: Int, readOnly: Bool, quality: Scene3DQuality = .medium) {
        self.sceneID = document.id
        self.doc = document
        self.readOnly = readOnly
        self.loadedVersion = version
        self.quality = quality
        if !readOnly { selection = Scene3DStore.shared.meta(document.id)?.selection }
    }

    var selected: Scene3DObject? { selection.flatMap { doc.object($0) } }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var duration: Double { max(doc.duration, 0) }

    // MARK: Changes (each one undoable)

    func commit(_ change: (inout Scene3DDocument) -> Void) {
        guard !readOnly else { return }
        let before = doc
        var next = doc
        change(&next)
        guard next != before else { return }
        undoStack.append(before)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        set(next)
    }

    /// Live edits during a drag: one undo step for the whole gesture.
    func beginLive() { liveStart = doc }
    func updateLive(_ change: (inout Scene3DDocument) -> Void) {
        guard !readOnly else { return }
        var next = doc
        change(&next)
        doc = next
        revision += 1
    }
    func endLive() {
        guard let start = liveStart else { return }
        liveStart = nil
        if start != doc {
            undoStack.append(start)
            redoStack.removeAll()
            dirty = true
            Scene3DStore.shared.saveWorking(doc)
        }
    }

    /// Unsaved Studio changes from an earlier session (working copy).
    func markDirty() { dirty = true }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(doc)
        set(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(doc)
        set(next)
    }

    private func set(_ next: Scene3DDocument) {
        doc = next
        revision += 1
        dirty = true
        if let s = selection, doc.object(s) == nil { selection = nil }
        Scene3DStore.shared.saveWorking(doc)
    }

    /// Replaces the document without an undo step (new version from the AI, restore).
    func load(_ d: Scene3DDocument, version: Int) {
        doc = d
        loadedVersion = version
        revision += 1
        undoStack.removeAll()
        redoStack.removeAll()
        dirty = false
        if let s = selection, d.object(s) == nil { selection = nil }
    }

    /// Saves the Studio state as a new version (when the Studio closes or on request).
    @discardableResult
    func saveVersion(note: String? = nil) -> Int? {
        guard !readOnly, dirty else { return nil }
        let n = Scene3DStore.shared.save(doc, source: .user, note: note ?? String(localized: "Edited in the 3D Studio"))
        loadedVersion = n
        dirty = false
        return n
    }

    // MARK: Object actions

    func select(_ id: String?) {
        if multiSelect, let id {
            if multiSelection.contains(id) { multiSelection.remove(id) } else { multiSelection.insert(id) }
        }
        selection = id
    }

    func duplicateSelection() {
        guard let id = selection else { return }
        var newID = id
        commit { newID = Scene3DEditor.duplicate(id, newID: nil, offset: SIMD3(0.5, 0, 0.5), in: &$0) }
        selection = newID
    }

    func deleteSelection() {
        let ids = multiSelect && !multiSelection.isEmpty ? Array(multiSelection) : selection.map { [$0] } ?? []
        guard !ids.isEmpty else { return }
        commit { doc in
            for id in ids {
                let sub = Set(doc.subtree(id))
                doc.objects.removeAll { sub.contains($0.id) }
                doc.animations.removeAll { sub.contains($0.target) }
            }
        }
        selection = nil
        multiSelection.removeAll()
    }

    func groupSelection() {
        let ids = Array(multiSelection)
        guard ids.count >= 2 else { return }
        var gid = "group"
        commit { doc in
            gid = doc.uniqueID("group")
            let r = Scene3DEditor.apply([.group(ids: ids, id: gid, name: String(localized: "Group"))], to: doc)
            doc = r.document
        }
        multiSelection.removeAll()
        multiSelect = false
        selection = gid
    }

    func rename(_ id: String, _ name: String) {
        commit { doc in if let i = doc.index(of: id) { doc.objects[i].name = String(name.prefix(120)) } }
    }

    func add(shape: Scene3DShape) {
        var newID = shape.rawValue
        commit { doc in
            newID = doc.uniqueID(shape.rawValue)
            let y: Double = shape == .plane ? 0 : 0.5
            var o = Scene3DObject(id: newID, name: shape.title, type: shape, position: [0, y, 0], color: "#B9C2CC", roughness: 0.45)
            if shape == .extrude { o.points = [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [0, 0.9], [-0.5, 0.5]]; o.size = [1] }
            if shape == .lathe { o.points = [[0, -0.5], [0.35, -0.45], [0.25, 0], [0.4, 0.4], [0.3, 0.5]] }
            if shape == .group { o.position = [0, 0, 0] }
            doc.objects.append(o)
        }
        selection = newID
    }

    func add(generator: Scene3DGenerators.Kind) {
        var newID = generator.rawValue
        commit { doc in
            newID = doc.uniqueID(generator.rawValue)
            // Next to what is already there.
            let b = Scene3DEditor.bounds(of: doc, quality: .low, external: Scene3DStore.shared.meshLookup(sceneID))
            let x = b.map { $0.max.x + 3 } ?? 0
            Scene3DGenerators.generate(generator, id: newID, name: nil, parent: nil, position: doc.objects.isEmpty ? nil : [x, 0, 0], rotation: nil, scale: nil,
                                       params: [:], into: &doc)
        }
        selection = newID
    }

    func addLight(_ kind: Scene3DLight.Kind) {
        commit { doc in
            let id = doc.uniqueID("light")
            doc.lights.append(Scene3DLight(id: id, kind: kind, color: "#FFF4E0", intensity: 1, position: [2, 3, 2], rotation: [-45, 30, 0],
                                           castsShadow: kind != .ambient))
        }
    }

    func requestCamera(_ v: CameraView) { cameraRequest = (v, (cameraRequest?.id ?? 0) + 1) }

    /// Objects hidden by their layer toggle.
    func isHiddenByLayer(_ o: Scene3DObject) -> Bool { o.layer.map { hiddenLayers.contains($0) } ?? false }

    var layers: [String] { Array(Set(doc.objects.compactMap(\.layer))).sorted() }

    /// Document as shown (layer toggles applied without changing the stored scene).
    var displayDocument: Scene3DDocument {
        guard !hiddenLayers.isEmpty else { return doc }
        var d = doc
        for i in d.objects.indices where isHiddenByLayer(d.objects[i]) { d.objects[i].visible = false }
        return d
    }
}
