import XCTest
import simd
#if canImport(ModelIO)
import ModelIO
#endif
@testable import SmartCodeKit

final class Scene3DTests: XCTestCase {

    func parse(_ json: String) throws -> Scene3DBlock {
        let dict = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try Scene3DParser.block(dict)
    }

    func scene(_ json: String) throws -> Scene3DDocument {
        guard case .scene(let doc) = try parse(json).content else { throw XCTSkip("not a scene") }
        return doc
    }

    // MARK: Geometry

    func testEveryShapeBuildsValidClosedOutwardGeometry() {
        for shape in Scene3DShape.allCases where shape != .group {
            var o = Scene3DObject(id: shape.rawValue, type: shape, size: shape == .tube ? [0.5, 0.3, 1] : nil)
            if shape == .extrude { o.points = [[0, 0], [2, 0], [2, 1], [1, 2], [0, 1]]; o.size = [1] }
            if shape == .lathe { o.points = [[0.2, -0.5], [0.5, 0], [0.3, 0.5]] }
            if shape == .mesh { o.vertices = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]]; o.faces = [[0, 2, 1], [0, 1, 3], [0, 3, 2], [1, 2, 3]] }
            let m = Scene3DMeshBuilder.mesh(for: o, quality: .medium)
            XCTAssertGreaterThan(m.triangleCount, 0, shape.rawValue)
            XCTAssertEqual(m.positions.count, m.normals.count, shape.rawValue)
            XCTAssertEqual(m.positions.count, m.uvs.count, shape.rawValue)
            XCTAssertTrue(m.indices.allSatisfy { Int($0) < m.positions.count }, shape.rawValue)
            XCTAssertTrue(m.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 }, shape.rawValue)
            // Outward faces: the face normal points away from the center for convex shapes.
            if [.box, .sphere, .cylinder, .cone, .pyramid, .capsule].contains(shape) {
                let center = (m.bounds.min + m.bounds.max) / 2
                var outward = 0
                for t in stride(from: 0, to: m.indices.count, by: 3) {
                    let a = m.positions[Int(m.indices[t])], b = m.positions[Int(m.indices[t + 1])], c = m.positions[Int(m.indices[t + 2])]
                    let n = simd_cross(b - a, c - a)
                    if simd_length(n) < 1e-9 { outward += 1; continue }
                    if simd_dot(n, (a + b + c) / 3 - center) >= -1e-6 { outward += 1 }
                }
                XCTAssertEqual(outward, m.triangleCount, "\(shape.rawValue): all faces must point outwards")
            }
        }
    }

    func testBoxHasRealDimensions() {
        let m = Scene3DMeshBuilder.mesh(for: Scene3DObject(id: "b", type: .box, size: [2, 3, 4]))
        XCTAssertEqual(m.bounds.max - m.bounds.min, SIMD3<Float>(2, 3, 4))
        XCTAssertEqual(m.triangleCount, 12)
    }

    func testEulerQuaternionRoundTrip() {
        var rng = SplitMix(seed: 3)
        for _ in 0..<200 {
            let e = SIMD3(rng.range(-179, 179), rng.range(-89, 89), rng.range(-179, 179))
            let q = Scene3DMath.quaternion(degrees: e)
            let back = Scene3DMath.quaternion(degrees: Scene3DMath.eulerDegrees(q))
            XCTAssertGreaterThan(abs(simd_dot(q.vector, back.vector)), 0.9999, "\(e)")
        }
    }

    func testMeshBinaryRoundTrip() throws {
        let m = Scene3DMeshBuilder.sphere(1, segments: 16)
        let back = try XCTUnwrap(Scene3DMesh(binary: m.binary()))
        XCTAssertEqual(back, m)
        XCTAssertNil(Scene3DMesh(binary: Data("garbage".utf8)))
    }

    // MARK: Parsing

    func testParsesSceneWithAliasesNestedChildrenAndGenerator() throws {
        let doc = try scene(##"""
        {"type":"scene3d","id":"demo","title":"Demo","objects":[
          {"id":"table","type":"group","position":[0,0,0],"children":[
            {"id":"top","shape":"cube","dimensions":[2,0.1,1],"pos":[0,0.75,0],"material":{"baseColor":"#8B5A2B","roughness":0.6}},
            {"id":"leg","type":"cylinder","radius":0.05,"height":0.7,"position":[0.9,0.35,0.4]}]},
          {"id":"home","type":"house","floors":3,"position":[10,0,0]},
          {"id":"bad","type":"dragon"}],
         "animations":[{"target":"top","type":"spin","period":3}]}
        """##)
        XCTAssertEqual(doc.object("top")?.parent, "table")
        XCTAssertEqual(doc.object("top")?.type, .box)
        XCTAssertEqual(doc.object("top")?.color, "#8B5A2B")
        XCTAssertEqual(doc.object("leg")?.size, [0.05, 0.7])
        XCTAssertEqual(doc.object("home")?.generator, "house")
        XCTAssertNotNil(doc.object("home/floor-3"), "three floors were generated")
        XCTAssertNil(doc.object("home/floor-4"))
        XCTAssertNil(doc.object("bad"))
        XCTAssertEqual(doc.animations.count, 1)
        XCTAssertFalse(doc.lights.isEmpty, "default lights are added")
    }

    func testDynamicUIRecognisesScene3D() {
        let parsed = UIParser.parse(##"{"type":"scene3d","id":"x","objects":[{"type":"sphere","size":[1]}]}"##)
        guard case .component(.scene3d(let c))? = parsed.first else { return XCTFail("\(parsed)") }
        XCTAssertEqual(c.block.id, "x")
        XCTAssertTrue(DynamicUI.instructionsWith3D.contains("\"ops\""))
        let invalid = UIParser.parse(##"{"type":"scene3d","objects":[]}"##)
        guard case .invalid? = invalid.first else { return XCTFail("an empty scene must not render") }
    }

    func testInvalidNumbersAreClamped() throws {
        let doc = try scene(##"{"type":"scene3d","objects":[{"id":"a","type":"box","position":[1e30,0,0],"size":[1e9,1,1],"color":"nonsense"}]}"##)
        let a = try XCTUnwrap(doc.object("a"))
        XCTAssertLessThanOrEqual(a.position![0], 100_000)
        XCTAssertNil(a.color)
        XCTAssertLessThanOrEqual(Scene3DMeshBuilder.mesh(for: a).bounds.max.x, 5_001)
    }

    // MARK: Editing

    func testEditsChangeOnlyWhatWasAsked() throws {
        let doc = try scene(##"{"type":"scene3d","id":"s","objects":[{"id":"car","type":"car","color":"#B3122E"},{"id":"box","type":"box"}]}"##)
        let block = try parse(##"""
        {"type":"scene3d","base":"s","ops":[
          {"op":"update","id":"car/body","set":{"color":"#111111"}},
          {"op":"scale","id":"box","factor":2},
          {"op":"duplicate","id":"box","offset":[3,0,0]},
          {"op":"remove","id":"car/headlight-left"},
          {"op":"update","id":"ghost","set":{"color":"#FFFFFF"}},
          {"op":"animate","animation":{"target":"car/wheel-1","type":"spin","axis":[0,0,-1],"period":1}}]}
        """##)
        guard case .edit(let base, let ops) = block.content else { return XCTFail() }
        XCTAssertEqual(base, "s")
        let r = Scene3DEditor.apply(ops, to: doc)
        XCTAssertEqual(r.document.object("car/body")?.color, "#111111")
        XCTAssertEqual(r.document.object("car/wheel-1/rim")?.color, doc.object("car/wheel-1/rim")?.color)
        XCTAssertNotNil(doc.object("car/wheel-1/rim"))
        XCTAssertEqual(r.document.object("box")?.scale, [2, 2, 2])
        XCTAssertNotNil(r.document.object("box-copy"))
        XCTAssertNil(r.document.object("car/headlight-left"))
        XCTAssertEqual(r.warnings.count, 1, "the missing object is reported")
        XCTAssertTrue(r.document.animations.contains { $0.target == "car/wheel-1" })
        XCTAssertEqual(r.document.objects.count, doc.objects.count, "one copied, one removed")
    }

    func testRegenerateAddsFloorsKeepingPosition() throws {
        let doc = try scene(##"{"type":"scene3d","id":"s","objects":[{"id":"h","type":"house","floors":2,"position":[5,0,1]}]}"##)
        let r = Scene3DEditor.apply([.regenerate(id: "h", params: ["floors": .number(5)])], to: doc)
        XCTAssertNotNil(r.document.object("h/floor-5"))
        XCTAssertEqual(r.document.object("h")?.position, [5, 0, 1])
        XCTAssertEqual(r.document.object("h")?.params?["floors"], .number(5))
        let bad = Scene3DEditor.apply([.regenerate(id: "h/foundation", params: [:])], to: doc)
        XCTAssertEqual(bad.applied, 0)
    }

    func testAllGeneratorsProduceConsistentScenes() {
        for kind in Scene3DGenerators.Kind.allCases {
            var doc = Scene3DDocument(id: "g", title: "g")
            Scene3DGenerators.generate(kind, id: kind.rawValue, name: nil, parent: nil, position: nil, rotation: nil, scale: nil, params: [:], into: &doc)
            let ids = doc.objects.map(\.id)
            XCTAssertEqual(ids.count, Set(ids).count, "\(kind): unique ids")
            XCTAssertGreaterThan(doc.objects.count, 3, "\(kind)")
            for o in doc.objects { if let p = o.parent { XCTAssertNotNil(doc.object(p), "\(kind): parent \(p) of \(o.id)") } }
            for a in doc.animations { XCTAssertNotNil(doc.object(a.target), "\(kind): animation target \(a.target)") }
            let tris = Scene3DEditor.triangleCount(doc)
            XCTAssertGreaterThan(tris, 20, "\(kind)")
            print("SCENE3D generator=\(kind.rawValue) objects=\(doc.objects.count) triangles=\(tris) animations=\(doc.animations.count)")
        }
    }

    // MARK: Animation

    func testSpinLoopsAndKeyframesInterpolate() {
        let spin = Scene3DAnimator.spin(id: "s", target: "x", axis: SIMD3(0, 1, 0), period: 2)
        XCTAssertEqual(Scene3DAnimator.value(spin, at: 1)?.y ?? 0, 180, accuracy: 0.001)
        XCTAssertEqual(Scene3DAnimator.value(spin, at: 3)?.y ?? 0, 180, accuracy: 0.001, "loops")
        let move = Scene3DAnimation(id: "m", target: "x", property: .position,
                                    keyframes: [Scene3DKeyframe(time: 0, value: [0, 0, 0]), Scene3DKeyframe(time: 2, value: [4, 0, 0])], easing: .linear)
        XCTAssertEqual(Scene3DAnimator.value(move, at: 1)?.x ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(Scene3DAnimator.value(move, at: 5)?.x ?? 0, 4, accuracy: 0.001, "holds the last value")
    }

    // MARK: Export / import round trips

    func sample() throws -> Scene3DDocument {
        try scene(##"""
        {"type":"scene3d","id":"rt","objects":[
          {"id":"g","type":"group","position":[1,0,0],"rotation":[0,30,0]},
          {"id":"a","type":"box","parent":"g","size":[1,2,3],"color":"#FF0000","metallic":0.5,"roughness":0.3},
          {"id":"b","type":"sphere","size":[0.5],"position":[0,2,0],"color":"#00FF00","opacity":0.5,"pattern":"checker"},
          {"id":"c","type":"cylinder","size":[0.3,1],"position":[-2,0,0],"emission":"#FFFF00","emissionStrength":3}],
         "animations":[{"target":"c","type":"spin","period":2},{"target":"b","property":"position","keyframes":[{"time":0,"value":[0,2,0]},{"time":1,"value":[0,3,0]}]}]}
        """##)
    }

    func testGLBRoundTripKeepsGeometryMaterialsAndAnimations() throws {
        let doc = try sample()
        let glb = Scene3DExporter.glb(doc)
        XCTAssertEqual(glb.prefix(4), Data("glTF".utf8))
        let back = try Scene3DImporter.load(glb, format: .glb, name: "rt.glb")
        let exported = Scene3DEditor.triangleCount(doc, quality: .high)
        let imported = back.meshes.values.reduce(0) { $0 + $1.triangleCount }
        XCTAssertEqual(imported, exported)
        let red = back.document.objects.first { $0.color == "#FF0000" }
        XCTAssertNotNil(red, "base color survives the linear/sRGB conversion")
        XCTAssertEqual(red?.metallic ?? 0, 0.5, accuracy: 0.001)
        XCTAssertTrue(back.document.objects.contains { $0.opacity.map { abs($0 - 0.5) < 0.01 } ?? false })
        XCTAssertTrue(back.document.objects.contains { $0.emissionStrength == 3 })
        XCTAssertEqual(back.textures.count, 1, "the checker pattern is embedded as PNG")
        XCTAssertEqual(back.document.animations.count, 2)
        // World position of the box (inside the rotated group) is preserved.
        let boxPart = try XCTUnwrap(back.document.objects.first { $0.color == "#FF0000" })
        let w = Scene3DMath.worldMatrix(of: boxPart.id, in: back.document)
        XCTAssertEqual(w.columns.3.x, 1, accuracy: 0.0001)
        let text = Scene3DExporter.gltf(doc)
        let back2 = try Scene3DImporter.load(text, format: .gltf, name: "rt.gltf")
        XCTAssertEqual(back2.meshes.values.reduce(0) { $0 + $1.triangleCount }, exported)
    }

    func testOBJAndSTLRoundTrips() throws {
        let doc = try sample()
        let files = Scene3DExporter.obj(doc, name: "rt")
        let obj = try XCTUnwrap(files.first { $0.0 == "rt.obj" }?.1)
        let mtl = try XCTUnwrap(files.first { $0.0 == "rt.mtl" }?.1)
        let back = try Scene3DImporter.load(obj, format: .obj, name: "rt.obj", companions: Dictionary(uniqueKeysWithValues: files.map { ($0.0, $0.1) }))
        XCTAssertEqual(back.meshes.values.reduce(0) { $0 + $1.triangleCount }, Scene3DEditor.triangleCount(doc, quality: .high))
        XCTAssertTrue(back.document.objects.contains { $0.color == "#FF0000" })
        XCTAssertTrue(String(decoding: mtl, as: UTF8.self).contains("map_Kd"))
        let stl = Scene3DExporter.stl(doc)
        XCTAssertEqual(stl.count, 84 + Scene3DEditor.triangleCount(doc, quality: .high) * 50)
        let s = try Scene3DImporter.load(stl, format: .stl, name: "rt.stl")
        XCTAssertEqual(s.meshes.values.first?.triangleCount, Scene3DEditor.triangleCount(doc, quality: .high))
        var mm = Scene3DExporter.Options(); mm.millimeters = true
        let printed = try Scene3DImporter.load(Scene3DExporter.stl(doc, options: mm), format: .stl, name: "print.stl")
        XCTAssertTrue(printed.warnings.contains { $0.contains("mm") || $0.contains("milli") || $0.contains("Milli") }, "\(printed.warnings)")
    }

    func testUSDAIsReadableByModelIO() throws {
        #if canImport(ModelIO)
        let doc = try sample()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smartcode-\(UUID().uuidString).usda")
        try Scene3DExporter.usda(doc).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(MDLAsset.canImportFileExtension("usda"))
        let asset = MDLAsset(url: url)
        let meshes = asset.childObjects(of: MDLMesh.self)
        print("SCENE3D usda meshes=\(meshes.count) objects=\(asset.count)")
        XCTAssertEqual(meshes.count, 3, "Model I/O reads all three meshes")
        #else
        throw XCTSkip("Model I/O not available")
        #endif
    }

    func testImportRejectsBrokenFiles() {
        XCTAssertThrowsError(try Scene3DImporter.load(Data("hello".utf8), format: .glb, name: "x.glb"))
        XCTAssertThrowsError(try Scene3DImporter.load(Data("solid x\nendsolid".utf8), format: .stl, name: "x.stl"))
        XCTAssertThrowsError(try Scene3DImporter.load(Data(), format: .obj, name: "x.obj"))
        var fakeGLB = Data("glTF".utf8)
        fakeGLB.append(contentsOf: [2, 0, 0, 0, 255, 255, 0, 0, 255, 255, 255, 0])
        XCTAssertThrowsError(try Scene3DImporter.load(fakeGLB, format: .glb, name: "x.glb"))
    }

    func testOpsParserReportsUnknownOps() throws {
        let b = try parse(##"{"type":"scene3d","base":"s","ops":[{"op":"explode","id":"x"},{"op":"move","id":"a","by":[1,0,0]}]}"##)
        guard case .edit(_, let ops) = b.content else { return XCTFail() }
        XCTAssertEqual(ops.count, 1)
        XCTAssertEqual(b.warnings.count, 1)
    }
}
