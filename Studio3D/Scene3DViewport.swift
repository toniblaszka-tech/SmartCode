import SwiftUI
import SceneKit
import UIKit
import SmartCodeKit

/// Interactive 3D viewport (SceneKit on Metal): orbit with one finger, pan with two, pinch to zoom,
/// tap to select, Blender-like gizmos to move, rotate and scale the selection.
struct Scene3DViewport: UIViewRepresentable {
    let model: Studio3DModel
    var editing = true

    func makeCoordinator() -> Coordinator { Coordinator(model: model, editing: editing) }

    func makeUIView(context: Context) -> SCNView {
        let c = context.coordinator
        let view = SCNView(frame: .zero)
        view.scene = c.builder.scene
        view.pointOfView = c.builder.cameraNode
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        view.defaultCameraController.target = scnVector(c.builder.center)
        view.defaultCameraController.automaticTarget = false
        view.preferredFramesPerSecond = Coordinator.framesPerSecond
        view.rendersContinuously = false
        view.isPlaying = false
        view.accessibilityLabel = String(localized: "3D view of \(model.doc.title)")
        view.accessibilityHint = String(localized: "Drag to rotate, pinch to zoom")
        c.view = view
        if editing {
            let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
            view.addGestureRecognizer(tap)
            let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.dragged(_:)))
            pan.delegate = c
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            // Camera gestures wait until the gizmo gesture has declined (touch not on a handle).
            for g in view.gestureRecognizers ?? [] where g !== pan && g !== tap { g.require(toFail: pan) }
            c.gizmoPan = pan
        }
        c.sync(force: true)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        // Reading these registers observation, so SwiftUI calls this on every relevant change.
        _ = (model.revision, model.renderMode, model.orthographic, model.selection, model.tool, model.playing, model.time,
             model.quality, model.cameraRequest?.id, model.hiddenLayers, model.multiSelection)
        context.coordinator.sync(force: false)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.stop()
        view.scene = nil
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let model: Studio3DModel
        let editing: Bool
        let builder: Scene3DSceneBuilder
        weak var view: SCNView?
        weak var gizmoPan: UIPanGestureRecognizer?
        private var lastRevision = -1
        private var lastMode: Scene3DRenderMode
        private var lastSelection: String?
        private var lastTool: Studio3DModel.Tool?
        private var lastCamera = 0
        private var lastLayers: Set<String> = []
        private var lastTime = -1.0
        private var lastOrtho = false
        private var displayLink: CADisplayLink?
        private var lastTick: CFTimeInterval = 0
        private let gizmo = SCNNode()
        private var highlights: [SCNNode] = []
        private var activeHandle: (axis: Int, kind: Studio3DModel.Tool)?
        private var dragStart: (local: Scene3DObject, parentInverse: simd_double4x4, origin: SIMD3<Float>, screenAxis: CGVector, pixelsPerMeter: Double)?

        static var framesPerSecond: Int {
            ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? 30 : min(120, UIScreen.main.maximumFramesPerSecond)
        }

        init(model: Studio3DModel, editing: Bool) {
            self.model = model
            self.editing = editing
            self.lastMode = model.renderMode
            self.builder = Scene3DSceneBuilder(document: model.displayDocument, mode: model.renderMode, quality: model.quality, helpers: editing)
            super.init()
            gizmo.name = "gizmo"
            gizmo.isHidden = true
            builder.scene.rootNode.addChildNode(gizmo)
            lastRevision = model.revision
        }

        func stop() {
            displayLink?.invalidate()
            displayLink = nil
        }

        // MARK: Sync with the model

        func sync(force: Bool) {
            guard let view else { return }
            if force || model.revision != lastRevision || model.hiddenLayers != lastLayers {
                builder.update(model.displayDocument)
                lastRevision = model.revision
                lastLayers = model.hiddenLayers
                if model.time > 0 { builder.apply(time: model.time) }
                updateSelectionVisuals()
            }
            if model.renderMode != lastMode { builder.setMode(model.renderMode); lastMode = model.renderMode }
            if model.quality != builder.quality { builder.setQuality(model.quality) }
            if model.orthographic != lastOrtho || force {
                lastOrtho = model.orthographic
                builder.cameraNode.camera?.usesOrthographicProjection = model.orthographic
                builder.cameraNode.camera?.orthographicScale = builder.radius * 1.3
            }
            if let req = model.cameraRequest, req.id != lastCamera {
                lastCamera = req.id
                switch req.view {
                case .frame:
                    if let id = model.selection, let node = builder.nodes[id] {
                        let (lo, hi) = node.boundingBox
                        let c = node.convertPosition(SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2), to: nil)
                        view.defaultCameraController.target = c
                        let r = max(0.1, Double(simd_length(SIMD3<Float>(hi) - SIMD3<Float>(lo))))
                        let dir = simd_normalize(builder.cameraNode.simdWorldPosition - SIMD3<Float>(c))
                        SCNTransaction.begin(); SCNTransaction.animationDuration = 0.4
                        builder.cameraNode.simdPosition = SIMD3<Float>(c) + dir * Float(r * 1.8)
                        builder.cameraNode.simdLook(at: SIMD3<Float>(c))
                        SCNTransaction.commit()
                    } else {
                        builder.frameCamera(animated: true, direction: SIMD3(1, 0.75, 1.3))
                        view.defaultCameraController.target = scnVector(builder.center)
                    }
                case .front: builder.frameCamera(animated: true, direction: SIMD3(0, 0, 1)); view.defaultCameraController.target = scnVector(builder.center)
                case .back: builder.frameCamera(animated: true, direction: SIMD3(0, 0, -1)); view.defaultCameraController.target = scnVector(builder.center)
                case .right: builder.frameCamera(animated: true, direction: SIMD3(1, 0, 0)); view.defaultCameraController.target = scnVector(builder.center)
                case .left: builder.frameCamera(animated: true, direction: SIMD3(-1, 0, 0)); view.defaultCameraController.target = scnVector(builder.center)
                case .top: builder.frameCamera(animated: true, direction: SIMD3(0, 1, 0)); view.defaultCameraController.target = scnVector(builder.center)
                case .perspective: builder.frameCamera(animated: true, direction: SIMD3(1, 0.75, 1.3)); view.defaultCameraController.target = scnVector(builder.center)
                }
                Haptics.selection()
            }
            if model.selection != lastSelection || model.tool != lastTool { updateSelectionVisuals() }
            // Playback runs on a display link; scrubbing sets the time directly.
            if model.playing {
                if displayLink == nil { startPlayback() }
            } else {
                if displayLink != nil, !needsGizmoTicks { stop() }
                if model.time != lastTime {
                    lastTime = model.time
                    if model.time == 0 { builder.resetPose(); builder.apply(time: 0) } else { builder.apply(time: model.time) }
                }
                if needsGizmoTicks, displayLink == nil { startTicks() }
            }
            view.rendersContinuously = model.playing
        }

        private var needsGizmoTicks: Bool { editing && model.selection != nil && model.tool != .select }

        private func startPlayback() {
            stop()
            lastTick = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            let fps = Float(Self.framesPerSecond)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, fps), maximum: fps, preferred: fps)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func startTicks() {
            stop()
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        @objc func tick(_ link: CADisplayLink) {
            if model.playing {
                let now = link.timestamp
                let dt = lastTick == 0 ? 0 : now - lastTick
                lastTick = now
                var t = model.time + dt
                let d = model.duration
                if d > 0, t > d, !model.doc.animations.contains(where: { $0.loop ?? false }) { t = 0 }
                if d > 0, t > max(d, 60) { t = 0 }
                model.time = t
                lastTime = t
                builder.apply(time: t)
            }
            updateGizmoScale()
        }

        // MARK: Selection and gizmo

        private func updateSelectionVisuals() {
            lastSelection = model.selection
            lastTool = model.tool
            highlights.forEach { $0.removeFromParentNode() }
            highlights = []
            gizmo.childNodes.forEach { $0.removeFromParentNode() }
            gizmo.isHidden = true
            guard editing else { return }
            let ids = model.multiSelect ? Array(model.multiSelection) : model.selection.map { [$0] } ?? []
            for id in ids {
                guard let node = builder.nodes[id] else { continue }
                let (lo, hi) = node.boundingBox
                let a = SIMD3<Float>(lo), b = SIMD3<Float>(hi)
                guard simd_length(b - a) > 0 else { continue }
                let corners = (0..<8).map { i in SIMD3<Float>(i & 1 == 0 ? a.x : b.x, i & 2 == 0 ? a.y : b.y, i & 4 == 0 ? a.z : b.z) }
                let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
                let box = builder.lineNode(edges.flatMap { [corners[$0.0], corners[$0.1]] }, color: UIColor.systemOrange)
                box.renderingOrder = 900
                box.geometry?.firstMaterial?.readsFromDepthBuffer = false
                box.name = "selection-box"
                node.addChildNode(box)
                highlights.append(box)
            }
            guard let id = model.selection, let node = builder.nodes[id], model.tool != .select else { return }
            gizmo.simdWorldPosition = node.simdWorldPosition
            buildGizmo(model.tool)
            gizmo.isHidden = false
            updateGizmoScale()
        }

        private func buildGizmo(_ tool: Studio3DModel.Tool) {
            let colors: [UIColor] = [.systemRed, .systemGreen, .systemBlue]
            for axis in 0..<3 {
                let handle = SCNNode()
                handle.name = "handle-\(axis)"
                let mat = SCNMaterial()
                mat.lightingModel = .constant
                mat.diffuse.contents = colors[axis]
                mat.readsFromDepthBuffer = false
                switch tool {
                case .move, .scale:
                    let shaft = SCNNode(geometry: SCNCylinder(radius: 0.018, height: 0.8))
                    shaft.position.y = 0.4
                    let tip = SCNNode(geometry: tool == .move ? SCNCone(topRadius: 0, bottomRadius: 0.07, height: 0.2) : SCNBox(width: 0.12, height: 0.12, length: 0.12, chamferRadius: 0.01))
                    tip.position.y = 0.9
                    // Larger invisible target for fingers.
                    let target = SCNNode(geometry: SCNCylinder(radius: 0.12, height: 1.05))
                    target.position.y = 0.52
                    target.opacity = 0.001
                    [shaft, tip, target].forEach { $0.geometry?.materials = [mat]; handle.addChildNode($0) }
                    handle.eulerAngles = axis == 0 ? SCNVector3(0, 0, -Float.pi / 2) : axis == 2 ? SCNVector3(Float.pi / 2, 0, 0) : SCNVector3(0, 0, 0)
                case .rotate:
                    let ring = SCNNode(geometry: SCNTorus(ringRadius: 0.85, pipeRadius: 0.02))
                    let target = SCNNode(geometry: SCNTorus(ringRadius: 0.85, pipeRadius: 0.11))
                    target.opacity = 0.001
                    [ring, target].forEach { $0.geometry?.materials = [mat]; handle.addChildNode($0) }
                    handle.eulerAngles = axis == 0 ? SCNVector3(0, 0, Float.pi / 2) : axis == 2 ? SCNVector3(Float.pi / 2, 0, 0) : SCNVector3(0, 0, 0)
                case .select:
                    break
                }
                handle.enumerateHierarchy { n, _ in n.categoryBitMask = 2; n.renderingOrder = 1_000 }
                gizmo.addChildNode(handle)
            }
            if tool == .scale {
                let center = SCNNode(geometry: SCNSphere(radius: 0.1))
                let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = UIColor.white; m.readsFromDepthBuffer = false
                center.geometry?.materials = [m]
                center.name = "handle-3"
                center.categoryBitMask = 2
                center.renderingOrder = 1_000
                gizmo.addChildNode(center)
            }
        }

        private func updateGizmoScale() {
            guard !gizmo.isHidden, let view, let pov = view.pointOfView else { return }
            if let id = model.selection, let node = builder.nodes[id] { gizmo.simdWorldPosition = node.simdWorldPosition }
            let d = simd_distance(pov.simdWorldPosition, gizmo.simdWorldPosition)
            let s = model.orthographic ? Float(builder.radius) * 0.25 : max(0.02, d * 0.16)
            gizmo.simdScale = SIMD3(repeating: s)
        }

        // MARK: Gestures

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view else { return }
            let p = g.location(in: view)
            let hits = view.hitTest(p, options: [.categoryBitMask: 1, .searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true])
            guard let node = hits.first?.node, let id = objectID(for: node) else {
                if !model.multiSelect { model.select(nil) }
                return
            }
            // Tapping the selected part again selects its group (like walking up the outliner).
            if id == model.selection, let parent = model.doc.object(id)?.parent {
                model.select(parent)
            } else {
                model.select(id)
            }
            Haptics.selection()
        }

        private func objectID(for node: SCNNode) -> String? {
            var n: SCNNode? = node
            while let cur = n {
                if let name = cur.name, model.doc.object(name) != nil { return name }
                n = cur.parent
            }
            return nil
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === gizmoPan, let view, !gizmo.isHidden, model.selection != nil else { return false }
            let p = g.location(in: view)
            let hits = view.hitTest(p, options: [.categoryBitMask: 2, .searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: false])
            for h in hits {
                var n: SCNNode? = h.node
                while let cur = n {
                    if let name = cur.name, name.hasPrefix("handle-"), let axis = Int(name.dropFirst(7)) {
                        activeHandle = (axis, model.tool)
                        return true
                    }
                    n = cur.parent
                }
            }
            return false
        }

        @objc func dragged(_ g: UIPanGestureRecognizer) {
            guard let view, let handle = activeHandle, let id = model.selection, let node = builder.nodes[id] else { return }
            switch g.state {
            case .began:
                guard let object = model.doc.object(id) else { return }
                let parentWorld = object.parent.map { Scene3DMath.worldMatrix(of: $0, in: model.doc) } ?? matrix_identity_double4x4
                let origin = node.simdWorldPosition
                var axisWorld = SIMD3<Float>(0, 0, 0)
                if handle.axis < 3 { axisWorld[handle.axis] = 1 }
                let p0 = view.projectPoint(SCNVector3(origin))
                let p1 = view.projectPoint(SCNVector3(origin + axisWorld * gizmo.simdScale.x))
                let dx = CGFloat(p1.x - p0.x), dy = CGFloat(p1.y - p0.y)
                let len = max(1, (dx * dx + dy * dy).squareRoot())
                dragStart = (object, parentWorld.inverse, origin, CGVector(dx: dx / len, dy: dy / len), Double(len) / Double(gizmo.simdScale.x))
                model.beginLive()
                Haptics.tap()
            case .changed:
                guard let start = dragStart else { return }
                let t = g.translation(in: view)
                let along = Double(t.x * start.screenAxis.dx + t.y * start.screenAxis.dy)
                let meters = along / max(1, start.pixelsPerMeter)
                let i = handle.axis
                model.updateLive { doc in
                    guard let idx = doc.index(of: id) else { return }
                    switch handle.kind {
                    case .move:
                        var axis = SIMD3<Double>(0, 0, 0); axis[i] = 1
                        var amount = meters
                        if model.snapping { amount = (amount / 0.1).rounded() * 0.1 }
                        let worldDelta = SIMD4<Double>(axis * amount, 0)
                        let local = start.parentInverse * worldDelta
                        let p = start.local.positionVector + SIMD3(local.x, local.y, local.z)
                        doc.objects[idx].position = [p.x, p.y, p.z]
                    case .rotate:
                        var degrees = Double(t.x - t.y) * 0.5
                        if model.snapping { degrees = (degrees / 15).rounded() * 15 }
                        var axis = SIMD3<Double>(0, 0, 0); axis[min(i, 2)] = 1
                        let q = simd_quatd(angle: degrees * .pi / 180, axis: axis) * Scene3DMath.quaternion(degrees: start.local.rotationVector)
                        let e = Scene3DMath.eulerDegrees(q)
                        doc.objects[idx].rotation = [e.x, e.y, e.z]
                    case .scale:
                        var s = start.local.scaleVector
                        if i == 3 {
                            let f = max(0.01, 1 - Double(t.y) / 200)
                            s *= model.snapping ? (f / 0.1).rounded() * 0.1 : f
                        } else {
                            var f = max(0.01, 1 + meters / max(0.05, Double(gizmo.simdScale.x)))
                            if model.snapping { f = max(0.1, (f / 0.1).rounded() * 0.1) }
                            s[i] *= f
                        }
                        doc.objects[idx].scale = [s.x, s.y, s.z]
                    case .select:
                        break
                    }
                }
            case .ended, .cancelled, .failed:
                dragStart = nil
                activeHandle = nil
                model.endLive()
            default:
                break
            }
        }
    }
}

/// SceneKit vector from a double-precision vector.
func scnVector(_ v: SIMD3<Double>) -> SCNVector3 { SCNVector3(Float(v.x), Float(v.y), Float(v.z)) }
