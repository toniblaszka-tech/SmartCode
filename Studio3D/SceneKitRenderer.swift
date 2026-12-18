import SceneKit
import UIKit
import SmartCodeKit

/// Blender-like viewport shading modes.
enum Scene3DRenderMode: String, CaseIterable, Identifiable {
    case wireframe, solid, material, realistic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wireframe: return String(localized: "Wireframe")
        case .solid: return String(localized: "Solid")
        case .material: return String(localized: "Material preview")
        case .realistic: return String(localized: "Rendered")
        }
    }
    var symbol: String {
        switch self {
        case .wireframe: return "cube.transparent"
        case .solid: return "cube"
        case .material: return "circle.lefthalf.filled"
        case .realistic: return "sun.max"
        }
    }
}

/// Turns a `Scene3DDocument` into a SceneKit scene (Metal) and keeps it in sync with edits:
/// unchanged objects keep their nodes and geometry, so editing large scenes stays fast.
@MainActor
final class Scene3DSceneBuilder {
    let scene = SCNScene()
    let content = SCNNode()
    let helpers = SCNNode()
    let cameraNode = SCNNode()
    private(set) var nodes: [String: SCNNode] = [:]
    private var geometryKeys: [String: String] = [:]
    private var materialKeys: [String: String] = [:]
    private var lightNodes: [SCNNode] = []
    private var groundNode: SCNNode?
    private(set) var document: Scene3DDocument
    private(set) var mode: Scene3DRenderMode
    var quality: Scene3DQuality
    let sceneID: String
    var showHelpers: Bool { didSet { helpers.isHidden = !showHelpers } }
    private(set) var bounds: (min: SIMD3<Double>, max: SIMD3<Double>) = (SIMD3(-1, -1, -1), SIMD3(1, 1, 1))

    static var patternCache: [String: UIImage] = [:]

    init(document: Scene3DDocument, mode: Scene3DRenderMode = .material, quality: Scene3DQuality = .medium, helpers showHelpers: Bool = true) {
        self.document = document
        self.mode = mode
        self.quality = quality
        self.sceneID = document.id
        self.showHelpers = showHelpers
        scene.rootNode.addChildNode(content)
        scene.rootNode.addChildNode(helpers)
        helpers.isHidden = !showHelpers
        let camera = SCNCamera()
        camera.zNear = 0.01
        camera.zFar = 5_000
        camera.fieldOfView = 45
        cameraNode.camera = camera
        cameraNode.name = "smartcode-camera"
        scene.rootNode.addChildNode(cameraNode)
        update(document, force: true)
        frameCamera(animated: false)
    }

    // MARK: Sync

    func update(_ doc: Scene3DDocument, force: Bool = false) {
        document = doc
        let store = Scene3DStore.shared
        let lookup = store.meshLookup(sceneID)
        let ids = Set(doc.objects.map(\.id))
        for (id, node) in nodes where !ids.contains(id) { node.removeFromParentNode(); nodes[id] = nil; geometryKeys[id] = nil; materialKeys[id] = nil }
        for o in doc.objects {
            let node: SCNNode
            if let existing = nodes[o.id] { node = existing } else {
                node = SCNNode()
                node.name = o.id
                nodes[o.id] = node
            }
            node.simdTransform = Scene3DMath.float(o.localMatrix)
            node.isHidden = !o.isVisible
            if o.type != .group {
                let gk = Self.geometryKey(o, quality: quality)
                if force || geometryKeys[o.id] != gk {
                    var mesh = Scene3DMeshBuilder.mesh(for: o, quality: quality, external: lookup)
                    if mesh.triangleCount > Scene3DMeshBuilder.maxTriangles { mesh = Scene3DMesh() }
                    node.geometry = mesh.isEmpty ? nil : Self.geometry(mesh)
                    geometryKeys[o.id] = gk
                    materialKeys[o.id] = nil
                    // Simpler shapes far away (level of detail) for curved primitives.
                    if quality != .low, [.sphere, .cylinder, .cone, .torus, .capsule].contains(o.type), let g = node.geometry {
                        let low = Self.geometry(Scene3DMeshBuilder.mesh(for: o, quality: .low))
                        g.levelsOfDetail = [SCNLevelOfDetail(geometry: low, screenSpaceRadius: 24)]
                    }
                }
                let mk = Self.materialKey(o, mode: mode)
                if force || materialKeys[o.id] != mk, let g = node.geometry {
                    let mat = material(for: o)
                    g.materials = [mat]
                    g.levelsOfDetail?.forEach { $0.geometry?.materials = [mat] }
                    materialKeys[o.id] = mk
                }
            } else {
                node.geometry = nil
            }
        }
        // Hierarchy.
        for o in doc.objects {
            guard let node = nodes[o.id] else { continue }
            let parent = o.parent.flatMap { nodes[$0] } ?? content
            if node.parent !== parent { node.removeFromParentNode(); parent.addChildNode(node) }
        }
        bounds = Scene3DEditor.bounds(of: doc, quality: .low, external: lookup) ?? (SIMD3(-1, -1, -1), SIMD3(1, 1, 1))
        updateLights()
        updateEnvironment()
        updateHelpers()
    }

    static func geometryKey(_ o: Scene3DObject, quality: Scene3DQuality) -> String {
        var k = "\(o.type.rawValue)|\(o.size ?? [])|\(quality.rawValue)|\(o.meshRef ?? "")"
        if let p = o.points { k += "|\(p.count)|\(p)" }
        if let v = o.vertices { k += "|\(v.count)|\(o.faces?.count ?? 0)|\(v.prefix(4))" }
        return k
    }

    static func materialKey(_ o: Scene3DObject, mode: Scene3DRenderMode) -> String {
        "\(mode.rawValue)|\(o.color ?? "")|\(o.metallic ?? -1)|\(o.roughness ?? -1)|\(o.opacity ?? -1)|\(o.emission ?? "")|\(o.emissionStrength ?? -1)|\(o.pattern ?? "")|\(o.patternColor ?? "")|\(o.patternScale ?? -1)|\(o.texture ?? "")|\(o.type == .plane)"
    }

    func setMode(_ m: Scene3DRenderMode) {
        guard m != mode else { return }
        mode = m
        update(document)
    }

    func setQuality(_ q: Scene3DQuality) {
        guard q != quality else { return }
        quality = q
        update(document, force: true)
    }

    // MARK: Geometry

    static func geometry(_ m: Scene3DMesh) -> SCNGeometry {
        let positions = m.positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let normals = m.normals.withUnsafeBufferPointer { Data(buffer: $0) }
        // SceneKit's texture origin is the top-left corner.
        let uvs = m.uvs.map { SIMD2<Float>($0.x, 1 - $0.y) }.withUnsafeBufferPointer { Data(buffer: $0) }
        let stride3 = MemoryLayout<SIMD3<Float>>.stride, stride2 = MemoryLayout<SIMD2<Float>>.stride
        let v = SCNGeometrySource(data: positions, semantic: .vertex, vectorCount: m.positions.count, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: stride3)
        let n = SCNGeometrySource(data: normals, semantic: .normal, vectorCount: m.normals.count, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: stride3)
        let t = SCNGeometrySource(data: uvs, semantic: .texcoord, vectorCount: m.uvs.count, usesFloatComponents: true,
                                  componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: stride2)
        let indexData = m.indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let e = SCNGeometryElement(data: indexData, primitiveType: .triangles, primitiveCount: m.triangleCount, bytesPerIndex: 4)
        return SCNGeometry(sources: [v, n, t], elements: [e])
    }

    // MARK: Materials

    func material(for o: Scene3DObject) -> SCNMaterial {
        let m = o.material
        let mat = SCNMaterial()
        mat.isDoubleSided = o.type == .plane || m.opacity < 1 || o.type == .mesh
        let color = UIColor(red: m.color.r, green: m.color.g, blue: m.color.b, alpha: 1)
        switch mode {
        case .wireframe:
            mat.lightingModel = .constant
            mat.diffuse.contents = color
            mat.fillMode = .lines
            mat.isDoubleSided = true
        case .solid:
            mat.lightingModel = .lambert
            mat.diffuse.contents = UIColor(white: 0.78, alpha: 1)
            mat.transparency = m.opacity < 1 ? 0.5 : 1
        case .material, .realistic:
            mat.lightingModel = .physicallyBased
            if let tex = m.texture, let data = Scene3DStore.shared.texture(tex, scene: sceneID), let img = UIImage(data: data) {
                mat.diffuse.contents = img
                mat.diffuse.wrapS = .repeat; mat.diffuse.wrapT = .repeat
            } else if let pattern = m.pattern, let img = Self.patternImage(pattern, m) {
                mat.diffuse.contents = img
                mat.diffuse.wrapS = .repeat; mat.diffuse.wrapT = .repeat
                mat.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(m.patternScale), Float(m.patternScale), 1)
            } else {
                mat.diffuse.contents = color
            }
            mat.metalness.contents = NSNumber(value: m.metallic)
            mat.roughness.contents = NSNumber(value: m.roughness)
            if m.opacity < 1 {
                mat.transparency = CGFloat(m.opacity)
                mat.blendMode = .alpha
                mat.writesToDepthBuffer = m.opacity > 0.9
            }
            if let e = m.emission {
                mat.emission.contents = UIColor(red: e.r, green: e.g, blue: e.b, alpha: 1)
                mat.emission.intensity = CGFloat(min(8, m.emissionStrength))
            }
        }
        return mat
    }

    static func patternImage(_ p: Scene3DPattern, _ m: Scene3DMaterial) -> UIImage? {
        let key = "\(p.rawValue)|\(m.color.hex)|\(m.patternColor?.hex ?? "")"
        if let img = patternCache[key] { return img }
        guard let cg = Scene3DTextures.patternImage(p, base: m.color, accent: m.patternColor ?? Scene3DColor(r: m.color.r * 0.6, g: m.color.g * 0.6, b: m.color.b * 0.6)) else { return nil }
        let img = UIImage(cgImage: cg)
        if patternCache.count > 64 { patternCache.removeAll() }
        patternCache[key] = img
        return img
    }

    // MARK: Lights and environment

    private func updateLights() {
        lightNodes.forEach { $0.removeFromParentNode() }
        lightNodes = []
        let span = simd_length(bounds.max - bounds.min)
        for l in document.lights {
            let light = SCNLight()
            let c = Scene3DColor(hex: l.color) ?? Scene3DColor(r: 1, g: 1, b: 1)
            light.color = UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
            let k = l.intensity ?? 1
            switch l.kind {
            case .directional:
                light.type = .directional
                light.intensity = CGFloat(1_000 * k)
                light.castsShadow = (l.castsShadow ?? true) && mode == .realistic
                light.shadowMode = .deferred
                light.shadowSampleCount = 8
                light.shadowRadius = 4
                light.shadowColor = UIColor(white: 0, alpha: 0.45)
                light.automaticallyAdjustsShadowProjection = true
                light.maximumShadowDistance = CGFloat(max(20, span * 2))
            case .point:
                light.type = .omni
                light.intensity = CGFloat(1_000 * k)
                light.attenuationStartDistance = 0
                light.attenuationEndDistance = CGFloat(l.range ?? max(10, span * 1.5))
                light.castsShadow = (l.castsShadow ?? false) && mode == .realistic
            case .spot:
                light.type = .spot
                light.intensity = CGFloat(1_200 * k)
                light.spotOuterAngle = CGFloat(l.angle ?? 45)
                light.spotInnerAngle = CGFloat((l.angle ?? 45) * 0.7)
                light.castsShadow = (l.castsShadow ?? true) && mode == .realistic
            case .ambient:
                light.type = .ambient
                light.intensity = CGFloat(1_000 * k * (mode == .realistic ? 0.5 : 1))
            }
            let node = SCNNode()
            node.light = light
            node.name = "light-" + l.id
            node.simdPosition = SIMD3<Float>(Scene3DMath.vector(l.position, default: .zero))
            node.simdOrientation = Scene3DMath.quatf(Scene3DMath.quaternion(degrees: Scene3DMath.vector(l.rotation, default: SIMD3(-50, 35, 0))))
            scene.rootNode.addChildNode(node)
            lightNodes.append(node)
        }
        if mode == .solid || mode == .wireframe {
            // Neutral studio light for shading modes (like Blender's solid view).
            let head = SCNNode()
            head.light = SCNLight()
            head.light?.type = .directional
            head.light?.intensity = 800
            head.simdOrientation = Scene3DMath.quatf(Scene3DMath.quaternion(degrees: SIMD3(-35, 25, 0)))
            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            amb.light?.intensity = 450
            [head, amb].forEach { scene.rootNode.addChildNode($0); lightNodes.append($0) }
        }
    }

    private func updateEnvironment() {
        let env = document.environment
        let sky = (env.sky ?? "studio").lowercased()
        let usesIBL = mode == .material || mode == .realistic
        scene.lightingEnvironment.contents = usesIBL ? SkyFactory.image(sky) : nil
        scene.lightingEnvironment.intensity = CGFloat((env.intensity ?? 1) * (mode == .realistic ? 1.0 : 1.2))
        if let bg = Scene3DColor(hex: env.background) {
            scene.background.contents = UIColor(red: bg.r, green: bg.g, blue: bg.b, alpha: 1)
        } else if mode == .realistic {
            scene.background.contents = SkyFactory.image(sky)
        } else {
            scene.background.contents = UIColor.clear
        }
        let camera = cameraNode.camera
        camera?.wantsHDR = mode == .realistic || mode == .material
        camera?.bloomIntensity = mode == .realistic ? 0.6 : 0
        camera?.bloomThreshold = 0.9
        camera?.screenSpaceAmbientOcclusionIntensity = mode == .realistic && ProcessInfo.processInfo.thermalState.rawValue < 2 ? 0.8 : 0
        camera?.wantsExposureAdaptation = false
        // Shadow catcher on the ground in rendered mode.
        groundNode?.removeFromParentNode()
        groundNode = nil
        if mode == .realistic, env.ground ?? true {
            let size = CGFloat(max(20, simd_length(bounds.max - bounds.min) * 4))
            let plane = SCNPlane(width: size, height: size)
            let mat = SCNMaterial()
            mat.lightingModel = .shadowOnly
            plane.materials = [mat]
            let g = SCNNode(geometry: plane)
            g.eulerAngles.x = -.pi / 2
            g.simdPosition = SIMD3(Float((bounds.min.x + bounds.max.x) / 2), Float(bounds.min.y) - 0.001, Float((bounds.min.z + bounds.max.z) / 2))
            g.name = "smartcode-ground"
            scene.rootNode.addChildNode(g)
            groundNode = g
        }
    }

    // MARK: Grid and axes

    private func updateHelpers() {
        helpers.childNodes.filter { $0.name == "grid" || $0.name == "axes" }.forEach { $0.removeFromParentNode() }
        let extent = max(4, simd_reduce_max(simd_abs(bounds.max)), simd_reduce_max(simd_abs(bounds.min))) * 1.6
        let step = pow(10, floor(log10(max(0.1, extent / 10))))
        let lines = Int(min(200, (extent / step).rounded(.up)))
        var gridPoints: [SIMD3<Float>] = []
        let e = Float(Double(lines) * step)
        for i in -lines...lines {
            let p = Float(Double(i) * step)
            gridPoints += [SIMD3(p, 0, -e), SIMD3(p, 0, e), SIMD3(-e, 0, p), SIMD3(e, 0, p)]
        }
        let grid = lineNode(gridPoints, color: UIColor.label.withAlphaComponent(0.13))
        grid.name = "grid"
        helpers.addChildNode(grid)
        let axes = SCNNode()
        axes.name = "axes"
        axes.addChildNode(lineNode([SIMD3(-e, 0.0005, 0), SIMD3(e, 0.0005, 0)], color: UIColor.systemRed.withAlphaComponent(0.85)))
        axes.addChildNode(lineNode([SIMD3(0, 0.0005, -e), SIMD3(0, 0.0005, e)], color: UIColor.systemBlue.withAlphaComponent(0.85)))
        axes.addChildNode(lineNode([SIMD3(0, 0, 0), SIMD3(0, Float(step) * 2, 0)], color: UIColor.systemGreen.withAlphaComponent(0.85)))
        helpers.addChildNode(axes)
    }

    func lineNode(_ points: [SIMD3<Float>], color: UIColor) -> SCNNode {
        let source = SCNGeometrySource(vertices: points.map { SCNVector3($0.x, $0.y, $0.z) })
        let indices = (0..<Int32(points.count)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let g = SCNGeometry(sources: [source], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.writesToDepthBuffer = false
        g.materials = [m]
        let node = SCNNode(geometry: g)
        node.categoryBitMask = 4
        return node
    }

    // MARK: Animation and camera

    /// Applies all animations at time t (viewport playback, scrubbing, video export).
    func apply(time t: Double) {
        for (id, matrix) in Scene3DAnimator.overrides(at: t, in: document) { nodes[id]?.simdTransform = Scene3DMath.float(matrix) }
        if document.animations.contains(where: { $0.target == "camera" }) {
            let base = Scene3DAnimator.Pose(position: SIMD3<Double>(cameraNode.simdPosition), rotation: .zero, scale: SIMD3(1, 1, 1))
            let pose = Scene3DAnimator.pose(of: "camera", base: base, at: t, in: document)
            cameraNode.simdPosition = SIMD3<Float>(pose.position)
            cameraNode.simdLook(at: SIMD3<Float>(Scene3DMath.vector(document.camera?.target, default: center)))
        }
    }

    /// Resets animated nodes to their static pose.
    func resetPose() {
        for o in document.objects { nodes[o.id]?.simdTransform = Scene3DMath.float(o.localMatrix) }
    }

    var center: SIMD3<Double> { (bounds.min + bounds.max) / 2 }
    var radius: Double { max(0.05, simd_length(bounds.max - bounds.min) / 2) }

    /// Places the camera so the whole scene is visible (or the scene's own camera).
    func frameCamera(animated: Bool, direction: SIMD3<Double>? = nil) {
        let target: SIMD3<Double>
        let position: SIMD3<Double>
        if direction == nil, let cam = document.camera, let p = cam.position, p.count >= 3 {
            target = Scene3DMath.vector(cam.target, default: center)
            position = SIMD3(p[0], p[1], p[2])
            if let fov = cam.fov { cameraNode.camera?.fieldOfView = CGFloat(fov) }
        } else {
            target = center
            let dir = simd_normalize(direction ?? SIMD3(1, 0.75, 1.3))
            let distance = radius / tan(22.5 * .pi / 180) * 1.15
            position = target + dir * distance
        }
        let camera = cameraNode.camera
        camera?.zNear = max(0.001, radius / 500)
        camera?.zFar = max(100, radius * 60)
        camera?.orthographicScale = radius * 1.2
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        cameraNode.simdPosition = SIMD3<Float>(position)
        cameraNode.simdLook(at: SIMD3<Float>(target), up: direction.map { abs($0.y) > 0.99 } == true ? SIMD3(0, 0, -1) : SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        SCNTransaction.commit()
    }

    /// World transform of an object node (gizmo placement, numeric fields).
    func worldPosition(of id: String) -> SIMD3<Float>? { nodes[id]?.simdWorldPosition }
}

/// Procedural sky images used for image-based lighting and reflections (no downloads).
enum SkyFactory {
    private static var cache: [String: UIImage] = [:]

    static func image(_ preset: String) -> UIImage {
        let key = preset.lowercased()
        if let img = cache[key] { return img }
        let size = CGSize(width: 512, height: 256)
        let colors: [UIColor]
        switch key {
        case "day", "sky", "outdoor", "clear":
            colors = [UIColor(red: 0.30, green: 0.52, blue: 0.86, alpha: 1), UIColor(red: 0.72, green: 0.84, blue: 0.97, alpha: 1), UIColor(red: 0.55, green: 0.55, blue: 0.5, alpha: 1)]
        case "sunset", "dusk", "evening":
            colors = [UIColor(red: 0.18, green: 0.16, blue: 0.38, alpha: 1), UIColor(red: 0.98, green: 0.55, blue: 0.30, alpha: 1), UIColor(red: 0.25, green: 0.18, blue: 0.16, alpha: 1)]
        case "night":
            colors = [UIColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 1), UIColor(red: 0.08, green: 0.10, blue: 0.2, alpha: 1), UIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1)]
        case "space":
            colors = [UIColor(white: 0.01, alpha: 1), UIColor(white: 0.03, alpha: 1), UIColor(white: 0.01, alpha: 1)]
        default:
            colors = [UIColor(white: 0.92, alpha: 1), UIColor(white: 0.78, alpha: 1), UIColor(white: 0.42, alpha: 1)]
        }
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: [0, 0.5, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            if key == "studio" || !["day", "sky", "outdoor", "clear", "sunset", "dusk", "evening", "night", "space"].contains(key) {
                // Two soft boxes give nice highlights on metal.
                cg.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
                cg.fillEllipse(in: CGRect(x: 90, y: 40, width: 90, height: 50))
                cg.fillEllipse(in: CGRect(x: 330, y: 50, width: 70, height: 40))
            }
            if key == "space" || key == "night" {
                var rng = SystemRandomNumberGenerator()
                cg.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
                for _ in 0..<(key == "space" ? 500 : 160) {
                    let s = CGFloat.random(in: 0.5...1.6, using: &rng)
                    cg.fillEllipse(in: CGRect(x: .random(in: 0...size.width, using: &rng), y: .random(in: 0...size.height * (key == "night" ? 0.5 : 1), using: &rng), width: s, height: s))
                }
            }
            if key == "day" || key == "sunset" {
                cg.setFillColor(UIColor(red: 1, green: 0.95, blue: 0.8, alpha: 1).cgColor)
                cg.fillEllipse(in: CGRect(x: 360, y: key == "sunset" ? 118 : 50, width: 24, height: 24))
            }
        }
        cache[key] = img
        return img
    }
}
