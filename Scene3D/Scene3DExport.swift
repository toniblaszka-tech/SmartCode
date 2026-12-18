import Foundation
import simd

/// File exports of a scene: GLB / glTF (Blender, Unity, Unreal, web), OBJ + MTL, STL (3D printing),
/// USDA (USD). USDZ, images and videos are made by the app (SceneKit). All formats come from the
/// same meshes the viewport shows.
public enum Scene3DExporter {
    public struct Options: Sendable {
        public var quality: Scene3DQuality = .high
        /// Time of the pose for static formats (OBJ, STL).
        public var time: Double = 0
        /// STL for 3D printers: meters → millimeters.
        public var millimeters = false
        public var includeAnimations = true
        public init() {}
    }

    public typealias MeshLookup = (String) -> Scene3DMesh?
    public typealias TextureLookup = (String) -> Data?

    struct Part {
        let object: Scene3DObject
        let mesh: Scene3DMesh
    }

    static func visibleIDs(_ doc: Scene3DDocument) -> Set<String> {
        var hidden = Set<String>()
        for o in doc.objects where !o.isVisible { hidden.formUnion(doc.subtree(o.id)) }
        return Set(doc.objects.map(\.id)).subtracting(hidden)
    }

    // MARK: OBJ

    /// Returns the files (scene.obj, scene.mtl and texture files).
    public static func obj(_ doc: Scene3DDocument, name: String, options: Options = Options(), meshes: MeshLookup? = nil,
                           textures: TextureLookup? = nil) -> [(String, Data)] {
        let visible = visibleIDs(doc)
        let overrides = Scene3DAnimator.overrides(at: options.time, in: doc)
        var obj = "# SmartCode 3D export\nmtllib \(name).mtl\n"
        var mtl = "# SmartCode materials\n"
        var files: [(String, Data)] = []
        var offset = 1
        for (i, o) in doc.objects.enumerated() where o.type != .group && visible.contains(o.id) {
            let mesh = Scene3DMeshBuilder.mesh(for: o, quality: options.quality, external: meshes)
                .transformed(Scene3DMath.worldMatrix(of: o.id, in: doc, overrides: overrides))
            guard !mesh.isEmpty else { continue }
            let mat = "mat\(i)"
            let m = o.material
            mtl += "newmtl \(mat)\nKd \(f(m.color.r)) \(f(m.color.g)) \(f(m.color.b))\nKs \(f(m.metallic)) \(f(m.metallic)) \(f(m.metallic))\n"
            mtl += "Ns \(f((1 - m.roughness) * 900 + 10))\nd \(f(m.opacity))\nillum 2\n"
            if let e = m.emission { mtl += "Ke \(f(e.r * m.emissionStrength)) \(f(e.g * m.emissionStrength)) \(f(e.b * m.emissionStrength))\n" }
            mtl += "Pr \(f(m.roughness))\nPm \(f(m.metallic))\n"
            if let tex = m.texture, let data = textures?(tex) { files.append((tex, data)); mtl += "map_Kd \(tex)\n" }
            else if let png = Scene3DTextures.patternPNG(m) { let file = "\(mat)_pattern.png"; files.append((file, png)); mtl += "map_Kd \(file)\n" }
            mtl += "\n"
            obj += "o \(o.displayName.replacingOccurrences(of: " ", with: "_"))\nusemtl \(mat)\n"
            var lines: [String] = []
            lines.reserveCapacity(mesh.positions.count * 3)
            for p in mesh.positions { lines.append("v \(f(Double(p.x))) \(f(Double(p.y))) \(f(Double(p.z)))") }
            for t in mesh.uvs { lines.append("vt \(f(Double(t.x))) \(f(Double(t.y)))") }
            for n in mesh.normals { lines.append("vn \(f(Double(n.x))) \(f(Double(n.y))) \(f(Double(n.z)))") }
            for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                let a = Int(mesh.indices[t]) + offset, b = Int(mesh.indices[t + 1]) + offset, c = Int(mesh.indices[t + 2]) + offset
                lines.append("f \(a)/\(a)/\(a) \(b)/\(b)/\(b) \(c)/\(c)/\(c)")
            }
            obj += lines.joined(separator: "\n") + "\n"
            offset += mesh.positions.count
        }
        return [("\(name).obj", Data(obj.utf8)), ("\(name).mtl", Data(mtl.utf8))] + files
    }

    static func f(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let r = (v * 1_000_000).rounded() / 1_000_000
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    // MARK: STL

    /// Binary STL of the whole scene (world coordinates, one solid).
    public static func stl(_ doc: Scene3DDocument, options: Options = Options(), meshes: MeshLookup? = nil) -> Data {
        let visible = visibleIDs(doc)
        let overrides = Scene3DAnimator.overrides(at: options.time, in: doc)
        let k: Float = options.millimeters ? 1_000 : 1
        var tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        for o in doc.objects where o.type != .group && visible.contains(o.id) {
            let mesh = Scene3DMeshBuilder.mesh(for: o, quality: options.quality, external: meshes)
                .transformed(Scene3DMath.worldMatrix(of: o.id, in: doc, overrides: overrides))
            for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                let a = mesh.positions[Int(mesh.indices[t])] * k, b = mesh.positions[Int(mesh.indices[t + 1])] * k, c = mesh.positions[Int(mesh.indices[t + 2])] * k
                let cr = simd_cross(b - a, c - a)
                let n = simd_length(cr) > 0 ? simd_normalize(cr) : SIMD3<Float>(0, 0, 1)
                tris.append((n, a, b, c))
            }
        }
        var d = Data(count: 80)
        d.replaceSubrange(0..<17, with: Data("SmartCode 3D STL".utf8) + Data([0]))
        var count = UInt32(tris.count).littleEndian
        withUnsafeBytes(of: &count) { d.append(contentsOf: $0) }
        d.reserveCapacity(84 + tris.count * 50)
        for t in tris {
            for v in [t.0, t.1, t.2, t.3] {
                for c in [v.x, v.y, v.z] { var x = c.bitPattern.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
            }
            d.append(contentsOf: [0, 0])
        }
        return d
    }

    // MARK: glTF / GLB

    /// Binary glTF 2.0 with hierarchy, PBR materials, textures and keyframe animations.
    public static func glb(_ doc: Scene3DDocument, options: Options = Options(), meshes: MeshLookup? = nil, textures: TextureLookup? = nil) -> Data {
        let (json, bin) = gltfParts(doc, options: options, meshes: meshes, textures: textures, embedBuffer: false)
        var jsonData = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data("{}".utf8)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }
        var binData = bin
        while binData.count % 4 != 0 { binData.append(0) }
        var out = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        u32(0x46546C67); u32(2); u32(UInt32(12 + 8 + jsonData.count + (binData.isEmpty ? 0 : 8 + binData.count)))
        u32(UInt32(jsonData.count)); u32(0x4E4F534A); out.append(jsonData)
        if !binData.isEmpty { u32(UInt32(binData.count)); u32(0x004E4942); out.append(binData) }
        return out
    }

    /// Text glTF with the buffer embedded as a data URI (one file).
    public static func gltf(_ doc: Scene3DDocument, options: Options = Options(), meshes: MeshLookup? = nil, textures: TextureLookup? = nil) -> Data {
        let (json, _) = gltfParts(doc, options: options, meshes: meshes, textures: textures, embedBuffer: true)
        return (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])) ?? Data()
    }

    static func gltfParts(_ doc: Scene3DDocument, options: Options, meshes: MeshLookup?, textures: TextureLookup?, embedBuffer: Bool) -> ([String: Any], Data) {
        let visible = visibleIDs(doc)
        var bin = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var gMeshes: [[String: Any]] = []
        var materials: [[String: Any]] = []
        var images: [[String: Any]] = []
        var gTextures: [[String: Any]] = []
        var nodes: [[String: Any]] = []
        var extensionsUsed = Set<String>()
        var nodeIndex: [String: Int] = [:]
        var textureIndex: [String: Int] = [:]

        func align() { while bin.count % 4 != 0 { bin.append(0) } }
        func view(_ data: Data, target: Int?) -> Int {
            align()
            var v: [String: Any] = ["buffer": 0, "byteOffset": bin.count, "byteLength": data.count]
            if let target { v["target"] = target }
            bin.append(data)
            bufferViews.append(v)
            return bufferViews.count - 1
        }
        func floats(_ values: [Float]) -> Data { values.withUnsafeBufferPointer { Data(buffer: $0) } }
        func accessor(_ data: Data, count: Int, type: String, component: Int, target: Int?, minMax: ([Float], [Float])? = nil) -> Int {
            var a: [String: Any] = ["bufferView": view(data, target: target), "count": count, "type": type, "componentType": component]
            if let (lo, hi) = minMax { a["min"] = lo.map(Double.init); a["max"] = hi.map(Double.init) }
            accessors.append(a)
            return accessors.count - 1
        }
        func texture(_ key: String, _ data: Data) -> Int {
            if let i = textureIndex[key] { return i }
            let mime = Scene3DTextures.isPNG(data) ? "image/png" : "image/jpeg"
            images.append(["bufferView": view(data, target: nil), "mimeType": mime, "name": key])
            gTextures.append(["source": images.count - 1])
            textureIndex[key] = gTextures.count - 1
            return gTextures.count - 1
        }

        // Nodes in document order; children reference their parents.
        let ordered = doc.objects.filter { visible.contains($0.id) }
        for o in ordered { nodeIndex[o.id] = nodeIndex.count }
        for o in ordered {
            let q = Scene3DMath.quaternion(degrees: o.rotationVector)
            let p = o.positionVector, s = o.scaleVector
            var node: [String: Any] = ["name": o.displayName, "translation": [p.x, p.y, p.z], "rotation": [q.imag.x, q.imag.y, q.imag.z, q.real],
                                       "scale": [s.x, s.y, s.z]]
            if o.type != .group {
                let mesh = Scene3DMeshBuilder.mesh(for: o, quality: options.quality, external: meshes)
                if !mesh.isEmpty {
                    let (lo, hi) = mesh.bounds
                    let pos = accessor(floats(mesh.positions.flatMap { [$0.x, $0.y, $0.z] }), count: mesh.positions.count, type: "VEC3", component: 5126,
                                       target: 34962, minMax: ([lo.x, lo.y, lo.z], [hi.x, hi.y, hi.z]))
                    let nrm = accessor(floats(mesh.normals.flatMap { [$0.x, $0.y, $0.z] }), count: mesh.normals.count, type: "VEC3", component: 5126, target: 34962)
                    let uv = accessor(floats(mesh.uvs.flatMap { [$0.x, 1 - $0.y] }), count: mesh.uvs.count, type: "VEC2", component: 5126, target: 34962)
                    let idx = accessor(mesh.indices.withUnsafeBufferPointer { Data(buffer: $0) }, count: mesh.indices.count, type: "SCALAR", component: 5125, target: 34963)
                    let m = o.material
                    var pbr: [String: Any] = [
                        "baseColorFactor": [Scene3DTextures.linear(m.color.r), Scene3DTextures.linear(m.color.g), Scene3DTextures.linear(m.color.b), m.opacity],
                        "metallicFactor": m.metallic, "roughnessFactor": m.roughness,
                    ]
                    if let key = m.texture, let data = textures?(key) {
                        pbr["baseColorTexture"] = ["index": texture(key, data)]
                        pbr["baseColorFactor"] = [1, 1, 1, m.opacity]
                    } else if let png = Scene3DTextures.patternPNG(m) {
                        pbr["baseColorTexture"] = ["index": texture("pattern-\(o.id)", png)]
                        pbr["baseColorFactor"] = [1, 1, 1, m.opacity]
                    }
                    var material: [String: Any] = ["name": o.displayName, "pbrMetallicRoughness": pbr, "doubleSided": o.type == .plane || m.opacity < 1]
                    if m.opacity < 0.999 { material["alphaMode"] = "BLEND" }
                    if let e = m.emission {
                        material["emissiveFactor"] = [Scene3DTextures.linear(e.r), Scene3DTextures.linear(e.g), Scene3DTextures.linear(e.b)]
                        if m.emissionStrength > 1 {
                            material["extensions"] = ["KHR_materials_emissive_strength": ["emissiveStrength": m.emissionStrength]]
                            extensionsUsed.insert("KHR_materials_emissive_strength")
                        }
                    }
                    materials.append(material)
                    gMeshes.append(["name": o.displayName, "primitives": [["attributes": ["POSITION": pos, "NORMAL": nrm, "TEXCOORD_0": uv],
                                                                            "indices": idx, "material": materials.count - 1, "mode": 4]]])
                    node["mesh"] = gMeshes.count - 1
                }
            }
            let kids = ordered.filter { $0.parent == o.id }.compactMap { nodeIndex[$0.id] }
            if !kids.isEmpty { node["children"] = kids }
            nodes.append(node)
        }
        let roots = ordered.filter { $0.parent.map { nodeIndex[$0] == nil } ?? true }.compactMap { nodeIndex[$0.id] }

        // Animations: one glTF animation with a channel per animated property.
        var channels: [[String: Any]] = []
        var samplers: [[String: Any]] = []
        if options.includeAnimations {
            for a in doc.animations {
                guard let node = nodeIndex[a.target], let o = doc.object(a.target) else { continue }
                let times = Scene3DAnimator.sampleTimes(a)
                guard times.count >= 2 else { continue }
                var values: [Float] = []
                let base = Scene3DAnimator.basePose(o)
                for t in times {
                    let v = Scene3DAnimator.value(a, at: t) ?? (a.property == .position ? base.position : a.property == .rotation ? base.rotation : base.scale)
                    if a.property == .rotation {
                        let q = Scene3DMath.quaternion(degrees: v)
                        values += [Float(q.imag.x), Float(q.imag.y), Float(q.imag.z), Float(q.real)]
                    } else {
                        values += [Float(v.x), Float(v.y), Float(v.z)]
                    }
                }
                let ft = times.map(Float.init)
                let input = accessor(floats(ft), count: ft.count, type: "SCALAR", component: 5126, target: nil, minMax: ([ft.first!], [ft.last!]))
                let output = accessor(floats(values), count: times.count, type: a.property == .rotation ? "VEC4" : "VEC3", component: 5126, target: nil)
                samplers.append(["input": input, "output": output, "interpolation": "LINEAR"])
                let path = a.property == .position ? "translation" : a.property == .rotation ? "rotation" : "scale"
                channels.append(["sampler": samplers.count - 1, "target": ["node": node, "path": path]])
            }
        }

        align()
        var buffer: [String: Any] = ["byteLength": bin.count]
        if embedBuffer { buffer["uri"] = "data:application/octet-stream;base64," + bin.base64EncodedString() }
        var json: [String: Any] = [
            "asset": ["version": "2.0", "generator": "SmartCode 3D Studio"],
            "scene": 0,
            "scenes": [["name": doc.title, "nodes": roots]],
            "nodes": nodes,
        ]
        if !gMeshes.isEmpty { json["meshes"] = gMeshes; json["materials"] = materials }
        if !accessors.isEmpty { json["accessors"] = accessors; json["bufferViews"] = bufferViews; json["buffers"] = [buffer] }
        if !images.isEmpty { json["images"] = images; json["textures"] = gTextures; json["samplers"] = [["magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497]] }
        if !gTextures.isEmpty { json["textures"] = gTextures.map { var t = $0; t["sampler"] = 0; return t } }
        if !channels.isEmpty { json["animations"] = [["name": "SmartCode", "channels": channels, "samplers": samplers]] }
        if !extensionsUsed.isEmpty { json["extensionsUsed"] = Array(extensionsUsed).sorted() }
        return (json, bin)
    }

    // MARK: USD (text)

    /// USDA with hierarchy, UsdPreviewSurface materials and animated transforms (time samples).
    public static func usda(_ doc: Scene3DDocument, options: Options = Options(), meshes: MeshLookup? = nil) -> Data {
        let visible = visibleIDs(doc)
        let fps = 24.0
        let end = max(0, doc.duration)
        var names: [String: String] = [:]
        var used = Set<String>(["Root", "Materials"])
        for o in doc.objects where visible.contains(o.id) {
            var base = String(o.id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_" })
            if base.first.map({ $0.isNumber }) ?? true { base = "n_" + base }
            var n = base
            var k = 2
            while used.contains(n) { n = "\(base)_\(k)"; k += 1 }
            used.insert(n)
            names[o.id] = n
        }
        var out = "#usda 1.0\n(\n    defaultPrim = \"Root\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n"
        if end > 0 && options.includeAnimations {
            out += "    startTimeCode = 0\n    endTimeCode = \(Int((end * fps).rounded()))\n    timeCodesPerSecond = \(Int(fps))\n"
        }
        out += "    doc = \"SmartCode 3D Studio\"\n)\n\ndef Xform \"Root\"\n{\n"
        var materialDefs = ""
        func vec(_ v: SIMD3<Double>) -> String { "(\(f(v.x)), \(f(v.y)), \(f(v.z)))" }
        func xform(_ o: Scene3DObject, indent: String) -> String {
            let q = Scene3DMath.quaternion(degrees: o.rotationVector)
            var s = "\(indent)double3 xformOp:translate = \(vec(o.positionVector))\n"
            s += "\(indent)quatf xformOp:orient = (\(f(q.real)), \(f(q.imag.x)), \(f(q.imag.y)), \(f(q.imag.z)))\n"
            s += "\(indent)float3 xformOp:scale = \(vec(o.scaleVector))\n"
            if options.includeAnimations {
                for a in doc.animations where a.target == o.id {
                    let times = Scene3DAnimator.sampleTimes(a, fps: fps)
                    guard times.count >= 2 else { continue }
                    let samples = times.map { t -> String in
                        let v = Scene3DAnimator.value(a, at: t) ?? .zero
                        let code = f((t * fps).rounded())
                        switch a.property {
                        case .position: return "\(code): \(vec(v))"
                        case .scale: return "\(code): \(vec(v))"
                        case .rotation:
                            let q = Scene3DMath.quaternion(degrees: v)
                            return "\(code): (\(f(q.real)), \(f(q.imag.x)), \(f(q.imag.y)), \(f(q.imag.z)))"
                        }
                    }.joined(separator: ", ")
                    let attr = a.property == .position ? "double3 xformOp:translate" : a.property == .rotation ? "quatf xformOp:orient" : "float3 xformOp:scale"
                    s += "\(indent)\(attr).timeSamples = { \(samples) }\n"
                }
            }
            s += "\(indent)uniform token[] xformOpOrder = [\"xformOp:translate\", \"xformOp:orient\", \"xformOp:scale\"]\n"
            return s
        }
        func prim(_ o: Scene3DObject, depth: Int) -> String {
            guard let name = names[o.id] else { return "" }
            let ind = String(repeating: "    ", count: depth)
            var s = ""
            let mesh = o.type == .group ? Scene3DMesh() : Scene3DMeshBuilder.mesh(for: o, quality: options.quality, external: meshes)
            if mesh.isEmpty {
                s += "\(ind)def Xform \"\(name)\"\n\(ind){\n" + xform(o, indent: ind + "    ")
            } else {
                // Xform carries the transform, the Mesh child the geometry.
                s += "\(ind)def Xform \"\(name)\"\n\(ind){\n" + xform(o, indent: ind + "    ")
                let mi = ind + "    "
                s += "\(mi)def Mesh \"geometry\" (\n\(mi)    prepend apiSchemas = [\"MaterialBindingAPI\"]\n\(mi))\n\(mi){\n"
                let pts = mesh.positions.map { "(\(f(Double($0.x))), \(f(Double($0.y))), \(f(Double($0.z))))" }.joined(separator: ", ")
                let nrm = mesh.normals.map { "(\(f(Double($0.x))), \(f(Double($0.y))), \(f(Double($0.z))))" }.joined(separator: ", ")
                let st = mesh.uvs.map { "(\(f(Double($0.x))), \(f(Double($0.y))))" }.joined(separator: ", ")
                let counts = [String](repeating: "3", count: mesh.triangleCount).joined(separator: ", ")
                let idx = mesh.indices.map { String($0) }.joined(separator: ", ")
                let (lo, hi) = mesh.bounds
                s += "\(mi)    float3[] extent = [(\(f(Double(lo.x))), \(f(Double(lo.y))), \(f(Double(lo.z)))), (\(f(Double(hi.x))), \(f(Double(hi.y))), \(f(Double(hi.z))))]\n"
                s += "\(mi)    int[] faceVertexCounts = [\(counts)]\n\(mi)    int[] faceVertexIndices = [\(idx)]\n"
                s += "\(mi)    point3f[] points = [\(pts)]\n\(mi)    normal3f[] normals = [\(nrm)] (\n\(mi)        interpolation = \"vertex\"\n\(mi)    )\n"
                s += "\(mi)    texCoord2f[] primvars:st = [\(st)] (\n\(mi)        interpolation = \"vertex\"\n\(mi)    )\n"
                s += "\(mi)    uniform token subdivisionScheme = \"none\"\n"
                if o.material.opacity < 1 || o.type == .plane { s += "\(mi)    uniform bool doubleSided = 1\n" }
                s += "\(mi)    rel material:binding = </Root/Materials/M_\(name)>\n\(mi)}\n"
                let m = o.material
                let e = m.emission.map { (Scene3DTextures.linear($0.r) * min(m.emissionStrength, 4), Scene3DTextures.linear($0.g) * min(m.emissionStrength, 4),
                                          Scene3DTextures.linear($0.b) * min(m.emissionStrength, 4)) } ?? (0, 0, 0)
                materialDefs += """
                        def Material "M_\(name)"
                        {
                            token outputs:surface.connect = </Root/Materials/M_\(name)/Surface.outputs:surface>
                            def Shader "Surface"
                            {
                                uniform token info:id = "UsdPreviewSurface"
                                color3f inputs:diffuseColor = (\(f(Scene3DTextures.linear(m.color.r))), \(f(Scene3DTextures.linear(m.color.g))), \(f(Scene3DTextures.linear(m.color.b))))
                                float inputs:metallic = \(f(m.metallic))
                                float inputs:roughness = \(f(m.roughness))
                                float inputs:opacity = \(f(m.opacity))
                                color3f inputs:emissiveColor = (\(f(e.0)), \(f(e.1)), \(f(e.2)))
                                token outputs:surface
                            }
                        }

                """
            }
            for child in doc.objects where child.parent == o.id && visible.contains(child.id) { s += prim(child, depth: depth + 1) }
            s += "\(ind)}\n"
            return s
        }
        for o in doc.objects where (o.parent == nil || !visible.contains(o.parent!)) && visible.contains(o.id) { out += prim(o, depth: 1) }
        out += "    def Scope \"Materials\"\n    {\n" + materialDefs + "    }\n}\n"
        return Data(out.utf8)
    }
}
