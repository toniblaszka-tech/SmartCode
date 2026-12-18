import Foundation
import simd

/// Imports GLB / glTF, OBJ (+MTL) and STL into an editable scene. USD/USDZ are read by the app
/// (Model I/O). Files are treated as untrusted data: sizes are limited and broken data is rejected.
public enum Scene3DImporter {
    public static let maxFileBytes = 200 * 1_024 * 1_024
    public static let maxTriangles = 3_000_000

    public struct Result: Sendable {
        public var document: Scene3DDocument
        /// meshRef → mesh (stored as binary next to the scene).
        public var meshes: [String: Scene3DMesh]
        /// texture file name → image data.
        public var textures: [String: Data]
        public var warnings: [String]
        public init(document: Scene3DDocument, meshes: [String: Scene3DMesh], textures: [String: Data], warnings: [String]) {
            self.document = document; self.meshes = meshes; self.textures = textures; self.warnings = warnings
        }
    }

    public struct ImportError: Error, LocalizedError, Equatable {
        public let message: String
        public init(message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    public enum Format: String, CaseIterable, Sendable {
        case glb, gltf, obj, stl
        public static func from(fileExtension ext: String) -> Format? { Format(rawValue: ext.lowercased()) }
    }

    /// `normalizeUnits`: guess millimeters/centimeters for very large models (STL/OBJ from CAD). Off for files known to be in meters (Blender).
    public static func load(_ data: Data, format: Format, name: String, companions: [String: Data] = [:], normalizeUnits shouldNormalize: Bool = true) throws -> Result {
        guard data.count <= maxFileBytes else { throw ImportError(message: String(localized: "The file is larger than 200 MB")) }
        guard !data.isEmpty else { throw ImportError(message: String(localized: "The file is empty")) }
        var result: Result
        switch format {
        case .glb, .gltf: result = try gltf(data, name: name, companions: companions)
        case .obj: result = try obj(data, name: name, mtl: companions.first { $0.key.lowercased().hasSuffix(".mtl") }?.value, companions: companions)
        case .stl: result = try stl(data, name: name)
        }
        let triangles = result.meshes.values.reduce(0) { $0 + $1.triangleCount }
        guard triangles <= maxTriangles else {
            throw ImportError(message: String(localized: "The model has \(triangles) triangles – the limit on the iPhone is \(maxTriangles)."))
        }
        guard triangles > 0 else { throw ImportError(message: String(localized: "The file contains no triangles")) }
        result.textures = result.textures.mapValues { Scene3DTextures.limited($0) }
        if shouldNormalize { normalizeUnits(&result) }
        return result
    }

    /// Very large models are probably in millimeters or centimeters (common for STL/OBJ): scaled to meters.
    static func normalizeUnits(_ r: inout Result) {
        guard let root = r.document.objects.first(where: { $0.parent == nil }) else { return }
        var hi: Float = 0
        for m in r.meshes.values { let b = m.bounds; hi = max(hi, simd_reduce_max(simd_abs(b.max)), simd_reduce_max(simd_abs(b.min))) }
        let factor: Double? = hi > 200 ? 0.001 : hi > 20 ? 0.01 : nil
        guard let factor, let i = r.document.index(of: root.id) else { return }
        let s = r.document.objects[i].scaleVector * factor
        r.document.objects[i].scale = [s.x, s.y, s.z]
        r.warnings.append(factor == 0.001 ? String(localized: "Very large dimensions: treated as millimeters and scaled to meters")
                                          : String(localized: "Large dimensions: treated as centimeters and scaled to meters"))
    }

    static func baseID(_ name: String) -> String {
        Scene3DDocument.sanitize((name as NSString).deletingPathExtension.lowercased().replacingOccurrences(of: " ", with: "-"))
    }

    // MARK: STL

    public static func stl(_ data: Data, name: String) throws -> Result {
        var mesh = Scene3DMesh()
        let count = data.count >= 84 ? Int(data.subdata(in: 80..<84).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) : -1
        if count >= 0, data.count == 84 + count * 50 {
            mesh.positions.reserveCapacity(count * 3)
            func float(_ o: Int) -> Float { Float(bitPattern: data.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) }
            for t in 0..<count {
                let o = 84 + t * 50
                var n = SIMD3(float(o), float(o + 4), float(o + 8))
                let a = SIMD3(float(o + 12), float(o + 16), float(o + 20)), b = SIMD3(float(o + 24), float(o + 28), float(o + 32)),
                    c = SIMD3(float(o + 36), float(o + 40), float(o + 44))
                if !(simd_length(n) > 0.5) { let cr = simd_cross(b - a, c - a); n = simd_length(cr) > 0 ? simd_normalize(cr) : [0, 1, 0] }
                let base = UInt32(mesh.positions.count)
                mesh.positions += [a, b, c]; mesh.normals += [n, n, n]; mesh.uvs += [.zero, .zero, .zero]
                mesh.indices += [base, base + 1, base + 2]
            }
        } else {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1), text.contains("vertex") else {
                throw ImportError(message: String(localized: "Not a valid STL file"))
            }
            var verts: [SIMD3<Float>] = []
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard parts.first == "vertex", parts.count >= 4, let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) else { continue }
                verts.append(SIMD3(x, y, z))
                if verts.count == 3 {
                    let cr = simd_cross(verts[1] - verts[0], verts[2] - verts[0])
                    let n = simd_length(cr) > 0 ? simd_normalize(cr) : SIMD3<Float>(0, 1, 0)
                    let base = UInt32(mesh.positions.count)
                    mesh.positions += verts; mesh.normals += [n, n, n]; mesh.uvs += [.zero, .zero, .zero]
                    mesh.indices += [base, base + 1, base + 2]
                    verts.removeAll(keepingCapacity: true)
                }
            }
        }
        guard mesh.positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw ImportError(message: String(localized: "The STL file contains invalid numbers")) }
        // STL is usually Z-up (CAD): rotate to Y-up.
        let id = baseID(name)
        var doc = Scene3DDocument(id: id, title: (name as NSString).deletingPathExtension)
        doc.objects.append(Scene3DObject(id: id, name: doc.title, type: .group, rotation: [-90, 0, 0]))
        var part = Scene3DObject(id: id + "/mesh", name: doc.title, type: .mesh, parent: id, color: "#B8BEC6", metallic: 0.1, roughness: 0.6)
        part.meshRef = id + "-mesh.bin"
        doc.objects.append(part)
        doc.lights = Scene3DParser.defaultLights()
        return Result(document: doc, meshes: [part.meshRef!: mesh], textures: [:], warnings: [String(localized: "STL has no colors; a neutral material was applied")])
    }

    // MARK: OBJ

    public static func obj(_ data: Data, name: String, mtl: Data?, companions: [String: Data]) throws -> Result {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError(message: String(localized: "Not a valid OBJ file"))
        }
        struct Mat { var color = "#C8C8C8"; var opacity = 1.0; var emission: String?; var texture: String?; var metallic: Double?; var roughness: Double? }
        var materials: [String: Mat] = [:]
        if let mtl, let mtext = String(data: mtl, encoding: .utf8) {
            var current: String?
            for line in mtext.split(whereSeparator: \.isNewline) {
                let p = line.split(separator: " ", omittingEmptySubsequences: true)
                guard let key = p.first else { continue }
                if key == "newmtl", p.count > 1 { current = String(p[1]); materials[current!] = Mat() }
                guard let c = current else { continue }
                let nums = p.dropFirst().compactMap { Double($0) }
                switch key {
                case "Kd" where nums.count >= 3: materials[c]?.color = Scene3DColor(r: nums[0], g: nums[1], b: nums[2]).hex
                case "d" where !nums.isEmpty: materials[c]?.opacity = nums[0]
                case "Tr" where !nums.isEmpty: materials[c]?.opacity = 1 - nums[0]
                case "Ke" where nums.count >= 3 && nums.prefix(3).contains(where: { $0 > 0 }): materials[c]?.emission = Scene3DColor(r: nums[0], g: nums[1], b: nums[2]).hex
                case "Pm" where !nums.isEmpty: materials[c]?.metallic = nums[0]
                case "Pr" where !nums.isEmpty: materials[c]?.roughness = nums[0]
                case "map_Kd" where p.count > 1: materials[c]?.texture = String(p.last!)
                default: break
                }
            }
        }
        var v: [SIMD3<Float>] = [], vt: [SIMD2<Float>] = [], vn: [SIMD3<Float>] = []
        struct Group { var name: String; var material: String?; var mesh = Scene3DMesh(); var map: [String: UInt32] = [:] }
        var groups: [Group] = [Group(name: "mesh")]
        var groupName = "mesh"
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.isEmpty { continue }
            let p = line.split(separator: " ", omittingEmptySubsequences: true)
            switch p[0] {
            case "v" where p.count >= 4:
                v.append(SIMD3(Float(p[1]) ?? 0, Float(p[2]) ?? 0, Float(p[3]) ?? 0))
            case "vt" where p.count >= 3:
                vt.append(SIMD2(Float(p[1]) ?? 0, Float(p[2]) ?? 0))
            case "vn" where p.count >= 4:
                vn.append(SIMD3(Float(p[1]) ?? 0, Float(p[2]) ?? 0, Float(p[3]) ?? 0))
            case "o", "g":
                groupName = p.count > 1 ? p.dropFirst().joined(separator: " ") : "mesh"
                groups.append(Group(name: groupName, material: groups.last?.material))
            case "usemtl" where p.count > 1:
                if groups.last!.mesh.isEmpty { groups[groups.count - 1].material = String(p[1]) }
                else { groups.append(Group(name: groupName, material: String(p[1]))) }
            case "f" where p.count >= 4:
                var face: [UInt32] = []
                for token in p.dropFirst() {
                    let idx = token.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
                    func resolve(_ i: Int?, _ count: Int) -> Int? {
                        guard let i else { return nil }
                        let r = i < 0 ? count + i : i - 1
                        return r >= 0 && r < count ? r : nil
                    }
                    guard let pi = resolve(idx.first ?? nil, v.count) else { continue }
                    let ti = idx.count > 1 ? resolve(idx[1], vt.count) : nil
                    let ni = idx.count > 2 ? resolve(idx[2], vn.count) : nil
                    let key = "\(pi)/\(ti ?? -1)/\(ni ?? -1)"
                    let gi = groups.count - 1
                    if let existing = groups[gi].map[key] { face.append(existing) }
                    else {
                        // In-place mutation (no copy of the growing arrays per vertex).
                        let n = UInt32(groups[gi].mesh.positions.count)
                        groups[gi].mesh.positions.append(v[pi])
                        groups[gi].mesh.uvs.append(ti.map { vt[$0] } ?? .zero)
                        groups[gi].mesh.normals.append(ni.map { vn[$0] } ?? .zero)
                        groups[gi].map[key] = n
                        face.append(n)
                    }
                }
                if face.count >= 3 { for k in 1..<(face.count - 1) { groups[groups.count - 1].mesh.indices += [face[0], face[k], face[k + 1]] } }
            default: break
            }
        }
        let id = baseID(name)
        var doc = Scene3DDocument(id: id, title: (name as NSString).deletingPathExtension)
        doc.objects.append(Scene3DObject(id: id, name: doc.title, type: .group))
        var meshes: [String: Scene3DMesh] = [:]
        var textures: [String: Data] = [:]
        var warnings: [String] = []
        for (i, g) in groups.enumerated() where !g.mesh.isEmpty {
            var mesh = g.mesh
            if mesh.normals.contains(where: { $0 == .zero }) { mesh.computeNormals() }
            mesh.sanitize()
            let mat = g.material.flatMap { materials[$0] } ?? Mat()
            var o = Scene3DObject(id: "\(id)/part-\(i)", name: g.name, type: .mesh, parent: id, color: mat.color, metallic: mat.metallic,
                                  roughness: mat.roughness, opacity: mat.opacity < 1 ? mat.opacity : nil, emission: mat.emission)
            o.meshRef = "\(id)-part-\(i).bin"
            if let tex = mat.texture {
                let file = (tex as NSString).lastPathComponent
                if let data = companions.first(where: { ($0.key as NSString).lastPathComponent.lowercased() == file.lowercased() })?.value {
                    textures[file] = data; o.texture = file; o.color = "#FFFFFF"
                } else { warnings.append(String(localized: "Texture \(file) was not included and is missing")) }
            }
            meshes[o.meshRef!] = mesh
            doc.objects.append(o)
        }
        if mtl == nil && text.contains("mtllib") { warnings.append(String(localized: "The material file (.mtl) was not included – default colors are used")) }
        doc.lights = Scene3DParser.defaultLights()
        return Result(document: doc, meshes: meshes, textures: textures, warnings: warnings)
    }

    // MARK: glTF / GLB

    public static func gltf(_ data: Data, name: String, companions: [String: Data] = [:]) throws -> Result {
        var jsonData = data
        var bin: Data?
        if data.count >= 12, data.prefix(4) == Data("glTF".utf8) {
            func u32(_ o: Int) -> Int { Int(data.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) }
            var offset = 12
            jsonData = Data()
            while offset + 8 <= data.count {
                let len = u32(offset), type = u32(offset + 4)
                guard len >= 0, offset + 8 + len <= data.count else { throw ImportError(message: String(localized: "The GLB file is damaged")) }
                let chunk = data.subdata(in: offset + 8..<offset + 8 + len)
                if type == 0x4E4F534A { jsonData = chunk } else if type == 0x004E4942 { bin = chunk }
                offset += 8 + len
            }
        }
        guard let json = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] else {
            throw ImportError(message: String(localized: "Not a valid glTF file"))
        }
        var warnings: [String] = []
        // Buffers
        var buffers: [Data] = []
        for (i, b) in (json["buffers"] as? [[String: Any]] ?? []).enumerated() {
            if let uri = b["uri"] as? String {
                if uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ","), let d = Data(base64Encoded: String(uri[uri.index(after: comma)...])) { buffers.append(d) }
                else if let d = companions[(uri as NSString).lastPathComponent] { buffers.append(d) }
                else { throw ImportError(message: String(localized: "The glTF file refers to the external file \(uri), which was not included. Use GLB instead.")) }
            } else if i == 0, let bin { buffers.append(bin) }
            else { buffers.append(Data()) }
        }
        let views = json["bufferViews"] as? [[String: Any]] ?? []
        let accessorList = json["accessors"] as? [[String: Any]] ?? []

        func int(_ a: Any?) -> Int? { (a as? NSNumber)?.intValue }
        func viewData(_ index: Int) -> (Data, stride: Int)? {
            guard index < views.count, let b = int(views[index]["buffer"]), b < buffers.count else { return nil }
            let off = int(views[index]["byteOffset"]) ?? 0, len = int(views[index]["byteLength"]) ?? 0
            guard off >= 0, len >= 0, off + len <= buffers[b].count else { return nil }
            return (buffers[b].subdata(in: off..<off + len), int(views[index]["byteStride"]) ?? 0)
        }
        /// Reads an accessor as floats (components per element) – handles stride and normalized integers.
        func read(_ index: Int?) -> (values: [Float], components: Int)? {
            guard let index, index < accessorList.count else { return nil }
            let a = accessorList[index]
            guard let count = int(a["count"]), count >= 0, count <= 30_000_000, let type = a["type"] as? String, let comp = int(a["componentType"]) else { return nil }
            let n = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16][type] ?? 1
            let size = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][comp] ?? 4
            guard let vi = int(a["bufferView"]), let (d, strideRaw) = viewData(vi) else { return count == 0 ? ([], n) : nil }
            let base = int(a["byteOffset"]) ?? 0
            let stride = strideRaw > 0 ? strideRaw : n * size
            let normalized = a["normalized"] as? Bool ?? false
            guard count == 0 || base + (count - 1) * stride + n * size <= d.count else { return nil }
            var out = [Float](repeating: 0, count: count * n)
            d.withUnsafeBytes { raw in
                for e in 0..<count {
                    for c in 0..<n {
                        let o = base + e * stride + c * size
                        let v: Float
                        switch comp {
                        case 5126: v = Float(bitPattern: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian)
                        case 5125: v = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian)
                        case 5123: let u = raw.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian; v = normalized ? Float(u) / 65_535 : Float(u)
                        case 5122: let s = Int16(bitPattern: raw.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian); v = normalized ? max(-1, Float(s) / 32_767) : Float(s)
                        case 5121: let u = raw.load(fromByteOffset: o, as: UInt8.self); v = normalized ? Float(u) / 255 : Float(u)
                        case 5120: let s = raw.load(fromByteOffset: o, as: Int8.self); v = normalized ? max(-1, Float(s) / 127) : Float(s)
                        default: v = 0
                        }
                        out[e * n + c] = v
                    }
                }
            }
            return (out, n)
        }

        // Textures (base color only).
        let images = json["images"] as? [[String: Any]] ?? []
        let textureList = json["textures"] as? [[String: Any]] ?? []
        var textureFiles: [String: Data] = [:]
        func textureFile(_ texIndex: Int) -> String? {
            guard texIndex < textureList.count, let src = int(textureList[texIndex]["source"]), src < images.count else { return nil }
            let img = images[src]
            var bytes: Data?
            if let bv = int(img["bufferView"]) { bytes = viewData(bv)?.0 }
            else if let uri = img["uri"] as? String {
                if uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") { bytes = Data(base64Encoded: String(uri[uri.index(after: comma)...])) }
                else { bytes = companions[(uri as NSString).lastPathComponent] }
            }
            guard let bytes, !bytes.isEmpty else { return nil }
            let file = "\(baseID(name))-tex-\(src).\(Scene3DTextures.isPNG(bytes) ? "png" : "jpg")"
            textureFiles[file] = bytes
            return file
        }

        let materialList = json["materials"] as? [[String: Any]] ?? []
        let meshList = json["meshes"] as? [[String: Any]] ?? []
        let nodeList = json["nodes"] as? [[String: Any]] ?? []
        let id = baseID(name)
        var doc = Scene3DDocument(id: id, title: (name as NSString).deletingPathExtension)
        doc.objects.append(Scene3DObject(id: id, name: doc.title, type: .group))
        var meshes: [String: Scene3DMesh] = [:]
        var nodeIDs: [Int: String] = [:]

        func addNode(_ index: Int, parent: String, depth: Int) {
            guard index < nodeList.count, depth < 64, nodeIDs[index] == nil else { return }
            let n = nodeList[index]
            let nid = doc.uniqueID("\(id)/" + ((n["name"] as? String).map(Scene3DDocument.sanitize) ?? "node-\(index)"))
            nodeIDs[index] = nid
            var o = Scene3DObject(id: nid, name: n["name"] as? String, type: .group, parent: parent)
            var position = SIMD3<Double>.zero, rotation = simd_quatd(real: 1, imag: .zero), scale = SIMD3<Double>(1, 1, 1)
            if let m = (n["matrix"] as? [NSNumber])?.map(\.doubleValue), m.count == 16 {
                let mat = simd_double4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]), SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
                (position, rotation, scale) = Scene3DMath.decompose(mat)
            } else {
                if let t = (n["translation"] as? [NSNumber])?.map(\.doubleValue), t.count == 3 { position = SIMD3(t[0], t[1], t[2]) }
                if let r = (n["rotation"] as? [NSNumber])?.map(\.doubleValue), r.count == 4 { rotation = simd_quatd(ix: r[0], iy: r[1], iz: r[2], r: r[3]) }
                if let s = (n["scale"] as? [NSNumber])?.map(\.doubleValue), s.count == 3 { scale = SIMD3(s[0], s[1], s[2]) }
            }
            let e = Scene3DMath.eulerDegrees(rotation.normalized)
            if position != .zero { o.position = [position.x, position.y, position.z] }
            if e != .zero { o.rotation = [e.x, e.y, e.z] }
            if scale != SIMD3(1, 1, 1) { o.scale = [scale.x, scale.y, scale.z] }
            doc.objects.append(o)
            if let mi = int(n["mesh"]), mi < meshList.count {
                for (pi, prim) in (meshList[mi]["primitives"] as? [[String: Any]] ?? []).enumerated() {
                    let mode = int(prim["mode"]) ?? 4
                    guard [4, 5, 6].contains(mode), let attrs = prim["attributes"] as? [String: Any],
                          let pos = read(int(attrs["POSITION"])), pos.components == 3 else {
                        warnings.append(String(localized: "A part with unsupported geometry (points or lines) was skipped")); continue
                    }
                    var mesh = Scene3DMesh()
                    let vc = pos.values.count / 3
                    mesh.positions = (0..<vc).map { SIMD3(pos.values[$0 * 3], pos.values[$0 * 3 + 1], pos.values[$0 * 3 + 2]) }
                    if let nr = read(int(attrs["NORMAL"])), nr.components == 3, nr.values.count == vc * 3 {
                        mesh.normals = (0..<vc).map { SIMD3(nr.values[$0 * 3], nr.values[$0 * 3 + 1], nr.values[$0 * 3 + 2]) }
                    }
                    if let uv = read(int(attrs["TEXCOORD_0"])), uv.components == 2, uv.values.count == vc * 2 {
                        mesh.uvs = (0..<vc).map { SIMD2(uv.values[$0 * 2], 1 - uv.values[$0 * 2 + 1]) }
                    }
                    var idx: [UInt32] = read(int(prim["indices"])).map { $0.values.map { UInt32(max(0, $0)) } } ?? (0..<UInt32(vc)).map { $0 }
                    if mode == 5 { var t: [UInt32] = []; for k in 0..<max(0, idx.count - 2) { t += k % 2 == 0 ? [idx[k], idx[k + 1], idx[k + 2]] : [idx[k + 1], idx[k], idx[k + 2]] }; idx = t }
                    if mode == 6 { var t: [UInt32] = []; for k in 1..<max(1, idx.count - 1) { t += [idx[0], idx[k], idx[k + 1]] }; idx = t }
                    mesh.indices = idx
                    mesh.sanitize()
                    guard !mesh.isEmpty else { continue }
                    let ref = "\(Scene3DDocument.sanitize(nid).replacingOccurrences(of: "/", with: "-"))-\(pi).bin"
                    var part = Scene3DObject(id: doc.uniqueID(nid + "/mesh-\(pi)"), name: (meshList[mi]["name"] as? String) ?? o.name, type: .mesh, parent: nid)
                    part.meshRef = ref
                    if let matIndex = int(prim["material"]), matIndex < materialList.count {
                        let mat = materialList[matIndex]
                        let pbr = mat["pbrMetallicRoughness"] as? [String: Any] ?? [:]
                        if let f = (pbr["baseColorFactor"] as? [NSNumber])?.map(\.doubleValue), f.count >= 4 {
                            part.color = Scene3DColor(r: Scene3DTextures.srgb(f[0]), g: Scene3DTextures.srgb(f[1]), b: Scene3DTextures.srgb(f[2])).hex
                            if f[3] < 0.999 || (mat["alphaMode"] as? String) == "BLEND" { part.opacity = f[3] }
                        }
                        part.metallic = (pbr["metallicFactor"] as? NSNumber)?.doubleValue ?? 1
                        part.roughness = (pbr["roughnessFactor"] as? NSNumber)?.doubleValue ?? 1
                        if let e = (mat["emissiveFactor"] as? [NSNumber])?.map(\.doubleValue), e.count >= 3, e.contains(where: { $0 > 0 }) {
                            part.emission = Scene3DColor(r: Scene3DTextures.srgb(e[0]), g: Scene3DTextures.srgb(e[1]), b: Scene3DTextures.srgb(e[2])).hex
                            if let s = ((mat["extensions"] as? [String: Any])?["KHR_materials_emissive_strength"] as? [String: Any])?["emissiveStrength"] as? NSNumber {
                                part.emissionStrength = s.doubleValue
                            }
                        }
                        if let tex = (pbr["baseColorTexture"] as? [String: Any]).flatMap({ int($0["index"]) }), let file = textureFile(tex) {
                            part.texture = file
                        }
                    }
                    meshes[ref] = mesh
                    doc.objects.append(part)
                }
            }
            for c in (n["children"] as? [NSNumber] ?? []).map(\.intValue) { addNode(c, parent: nid, depth: depth + 1) }
        }
        let scenes = json["scenes"] as? [[String: Any]] ?? []
        let sceneIndex = int(json["scene"]) ?? 0
        var roots = (sceneIndex < scenes.count ? scenes[sceneIndex]["nodes"] as? [NSNumber] : nil)?.map(\.intValue) ?? []
        if roots.isEmpty {
            let children = Set(nodeList.flatMap { ($0["children"] as? [NSNumber] ?? []).map(\.intValue) })
            roots = nodeList.indices.filter { !children.contains($0) }
        }
        for r in roots { addNode(r, parent: id, depth: 0) }

        // Animations (translation, rotation, scale) of the first clip.
        if let anim = (json["animations"] as? [[String: Any]])?.first {
            let samplers = anim["samplers"] as? [[String: Any]] ?? []
            for (ci, ch) in (anim["channels"] as? [[String: Any]] ?? []).enumerated() {
                guard let target = ch["target"] as? [String: Any], let node = int(target["node"]), let oid = nodeIDs[node],
                      let path = target["path"] as? String, let si = int(ch["sampler"]), si < samplers.count,
                      let input = read(int(samplers[si]["input"])), let output = read(int(samplers[si]["output"])) else { continue }
                let times = input.values.map(Double.init)
                var keys: [Scene3DKeyframe] = []
                var lastEuler: SIMD3<Double>?
                for (k, t) in times.enumerated() where t.isFinite {
                    switch path {
                    case "translation", "scale":
                        guard output.components == 3, (k + 1) * 3 <= output.values.count else { continue }
                        keys.append(Scene3DKeyframe(time: t, value: (0..<3).map { Double(output.values[k * 3 + $0]) }))
                    case "rotation":
                        guard output.components == 4, (k + 1) * 4 <= output.values.count else { continue }
                        let q = simd_quatd(ix: Double(output.values[k * 4]), iy: Double(output.values[k * 4 + 1]), iz: Double(output.values[k * 4 + 2]),
                                           r: Double(output.values[k * 4 + 3])).normalized
                        var e = Scene3DMath.eulerDegrees(q)
                        // Unwrap so interpolation takes the short way.
                        if let last = lastEuler { for c in 0..<3 { while e[c] - last[c] > 180 { e[c] -= 360 }; while e[c] - last[c] < -180 { e[c] += 360 } } }
                        lastEuler = e
                        keys.append(Scene3DKeyframe(time: t, value: [e.x, e.y, e.z]))
                    default: continue
                    }
                }
                guard keys.count >= 2, doc.animations.count < Scene3DParser.Limits.animations else { continue }
                let property: Scene3DAnimation.Property = path == "translation" ? .position : path == "rotation" ? .rotation : .scale
                doc.animations.append(Scene3DAnimation(id: "\(id)-anim-\(ci)", target: oid, property: property, keyframes: Array(keys.prefix(Scene3DParser.Limits.keyframes)),
                                                       loop: true, easing: .linear))
            }
        }
        if json["skins"] != nil { warnings.append(String(localized: "Skeleton animation (rigging) is not supported; the model is shown in its rest pose")) }
        doc.lights = Scene3DParser.defaultLights()
        return Result(document: doc, meshes: meshes, textures: textureFiles, warnings: warnings)
    }
}
