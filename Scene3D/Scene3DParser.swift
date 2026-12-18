import Foundation
import simd

/// A `scene3d` component: a whole scene, an edit of an earlier scene, or a request to an external generator.
public struct Scene3DBlock: Sendable, Equatable {
    public enum Content: Sendable, Equatable {
        case scene(Scene3DDocument)
        case edit(base: String, ops: [Scene3DOperation])
        case external(Scene3DExternalRequest)
    }
    public var id: String
    public var title: String?
    public var content: Content
    /// Parts that were skipped (shown in the card, never silently dropped).
    public var warnings: [String]
}

/// Realistic model from a specialised provider – only started after the user confirms the cost.
public struct Scene3DExternalRequest: Sendable, Equatable, Codable {
    public var prompt: String
    /// auto, blender, meshy, tripo
    public var provider: String?
    public var imageURL: String?
    /// Change an existing Blender scene (same id) instead of building a new one.
    public var edit: Bool
    public init(prompt: String, provider: String? = nil, imageURL: String? = nil, edit: Bool = false) {
        self.prompt = prompt; self.provider = provider; self.imageURL = imageURL; self.edit = edit
    }
    public var method: Scene3DMethod { Scene3DMethod(rawValue: (provider ?? "auto").lowercased()) ?? .auto }
}

/// One change to an existing scene (AI edits: change only what was asked for).
public enum Scene3DOperation: Sendable, Equatable {
    case add(objects: [Scene3DObject], animations: [Scene3DAnimation], lights: [Scene3DLight])
    case update(id: String, fields: [String: Scene3DJSON])
    case remove(id: String)
    case move(id: String, by: SIMD3<Double>)
    case rotate(id: String, by: SIMD3<Double>)
    case scale(id: String, factor: SIMD3<Double>)
    case duplicate(id: String, newID: String?, offset: SIMD3<Double>)
    case group(ids: [String], id: String, name: String?)
    case rename(id: String, name: String)
    case regenerate(id: String, params: [String: Scene3DValue])
    case animate(Scene3DAnimation)
    case removeAnimation(id: String)
    case light(Scene3DLight)
    case removeLight(id: String)
    case environment([String: Scene3DJSON])
    case camera([String: Scene3DJSON])
    case title(String)
}

/// JSON value kept for partial updates.
public indirect enum Scene3DJSON: Sendable, Equatable {
    case number(Double), string(String), bool(Bool), array([Scene3DJSON]), object([String: Scene3DJSON]), null

    init(_ any: Any) {
        if let s = any as? String { self = .string(s) }
        else if let n = any as? NSNumber { self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue) }
        else if let a = any as? [Any] { self = .array(a.map(Scene3DJSON.init)) }
        else if let d = any as? [String: Any] { self = .object(d.mapValues(Scene3DJSON.init)) }
        else { self = .null }
    }

    var any: Any {
        switch self {
        case .number(let d): return d
        case .string(let s): return s
        case .bool(let b): return b
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        case .null: return NSNull()
        }
    }
}

public enum Scene3DParser {
    public enum Limits {
        public static let objects = 6_000
        public static let animations = 800
        public static let keyframes = 2_000
        public static let lights = 32
    }

    public struct ParseError: Error, Equatable { public let message: String }

    /// Parses a `scene3d` component object (already JSON-decoded).
    public static func block(_ dict: [String: Any]) throws -> Scene3DBlock {
        let id = Scene3DDocument.sanitize(string(dict["id"]) ?? string(dict["sceneId"]) ?? "scene-" + shortHash(dict))
        let title = string(dict["title"]) ?? string(dict["name"])
        var warnings: [String] = []
        if let ext = dict["generate"] as? [String: Any] ?? dict["external"] as? [String: Any] {
            guard let prompt = string(ext["prompt"]), !prompt.isEmpty else { throw ParseError(message: String(localized: "External 3D generation without a prompt")) }
            return Scene3DBlock(id: id, title: title, content: .external(Scene3DExternalRequest(prompt: String(prompt.prefix(4_000)), provider: string(ext["provider"]),
                                                                                            imageURL: string(ext["imageURL"]) ?? string(ext["image"]),
                                                                                            edit: ext["edit"] as? Bool ?? false)),
                                warnings: [])
        }
        if let opsRaw = dict["ops"] as? [Any] ?? dict["operations"] as? [Any] ?? dict["edits"] as? [Any] {
            let base = string(dict["base"]) ?? string(dict["edit"]) ?? id
            var ops: [Scene3DOperation] = []
            for raw in opsRaw.prefix(500) {
                guard let o = raw as? [String: Any] else { continue }
                do { ops.append(contentsOf: try operation(o, warnings: &warnings)) }
                catch let e as ParseError { warnings.append(e.message) }
            }
            guard !ops.isEmpty else { throw ParseError(message: warnings.first ?? String(localized: "The 3D edit contains no valid change")) }
            return Scene3DBlock(id: Scene3DDocument.sanitize(base), title: title, content: .edit(base: Scene3DDocument.sanitize(base), ops: ops), warnings: warnings)
        }
        let sceneDict = dict["scene"] as? [String: Any] ?? dict
        var doc = try document(sceneDict, id: id, title: title ?? "3D", warnings: &warnings)
        if doc.objects.isEmpty { throw ParseError(message: String(localized: "The 3D scene contains no objects")) }
        if doc.lights.isEmpty { doc.lights = defaultLights() }
        return Scene3DBlock(id: id, title: title, content: .scene(doc), warnings: warnings)
    }

    public static func defaultLights() -> [Scene3DLight] {
        [Scene3DLight(id: "sun", kind: .directional, color: "#FFF6E8", intensity: 1, rotation: [-50, 35, 0], castsShadow: true),
         Scene3DLight(id: "fill", kind: .ambient, color: "#DDE6FF", intensity: 0.35)]
    }

    /// Whole scene from loose JSON.
    public static func document(_ d: [String: Any], id: String, title: String, warnings: inout [String]) throws -> Scene3DDocument {
        var doc = Scene3DDocument(id: id, title: string(d["title"]) ?? title)
        let rawObjects = d["objects"] as? [Any] ?? d["children"] as? [Any] ?? d["nodes"] as? [Any] ?? []
        var flat: [[String: Any]] = []
        flatten(rawObjects, parent: nil, into: &flat)
        for o in flat {
            if doc.objects.count >= Limits.objects { warnings.append(String(localized: "Only the first \(Limits.objects) objects are shown")); break }
            do { try add(o, to: &doc, warnings: &warnings) }
            catch let e as ParseError { warnings.append(e.message) }
        }
        for l in (d["lights"] as? [Any] ?? []).prefix(Limits.lights) {
            if let l = l as? [String: Any], let light = light(l, in: doc) { doc.lights.append(light) }
        }
        if let e = d["environment"] as? [String: Any] ?? d["world"] as? [String: Any] { doc.environment = environment(e) }
        else if let sky = string(d["sky"]) { doc.environment.sky = sky }
        if let c = d["camera"] as? [String: Any] { doc.camera = camera(c) }
        for a in (d["animations"] as? [Any] ?? []) {
            if doc.animations.count >= Limits.animations { break }
            if let a = a as? [String: Any] {
                do { doc.animations.append(contentsOf: try animation(a, in: doc)) }
                catch let e as ParseError { warnings.append(e.message) }
            }
        }
        // References to missing parents become top-level objects.
        let ids = Set(doc.objects.map(\.id))
        for i in doc.objects.indices where doc.objects[i].parent.map({ !ids.contains($0) }) ?? false { doc.objects[i].parent = nil }
        removeParentCycles(&doc)
        return doc
    }

    /// Nested "children" arrays become parent references.
    static func flatten(_ list: [Any], parent: String?, into out: inout [[String: Any]]) {
        for item in list {
            guard var o = item as? [String: Any] else { continue }
            if o["parent"] == nil, let parent { o["parent"] = parent }
            let kids = o.removeValue(forKey: "children") as? [Any]
            if kids != nil && o["id"] == nil { o["id"] = "group-\(out.count)" }
            out.append(o)
            if let kids, let pid = string(o["id"]) { flatten(kids, parent: pid, into: &out) }
        }
    }

    /// Adds one object (or the parts of a generator) to the document.
    static func add(_ raw: [String: Any], to doc: inout Scene3DDocument, warnings: inout [String]) throws {
        var o = normalize(raw)
        let rawType = string(raw["type"]) ?? string(raw["shape"]) ?? string(raw["kind"]) ?? "box"
        let typeName = rawType.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        if let gen = Scene3DGenerators.kind(string(raw["generator"]) ?? typeName) {
            let id = doc.uniqueID(string(o["id"]) ?? gen.rawValue)
            // Parameters: "params" or the extra fields of the object itself (e.g. "floors": 3).
            var source = raw["params"] as? [String: Any] ?? [:]
            for (k, v) in raw where source[k] == nil && !["id", "type", "shape", "kind", "generator", "params", "position", "rotation", "scale", "parent", "name", "children"].contains(k) {
                source[k] = v
            }
            let params = source.compactMapValues(value)
            Scene3DGenerators.generate(gen, id: id, name: string(o["name"]), parent: string(o["parent"]),
                                       position: doubles(o["position"]), rotation: doubles(o["rotation"]), scale: doubles(o["scale"]),
                                       params: params, into: &doc)
            return
        }
        guard let shape = shape(typeName) else {
            throw ParseError(message: String(localized: "Unknown 3D object type \"\(typeName)\" skipped"))
        }
        o["type"] = shape.rawValue
        o.removeValue(forKey: "params")
        o.removeValue(forKey: "generator")
        o["id"] = doc.uniqueID(string(o["id"]) ?? string(o["name"]) ?? shape.rawValue)
        guard JSONSerialization.isValidJSONObject(o), let data = try? JSONSerialization.data(withJSONObject: o),
              var object = try? JSONDecoder().decode(Scene3DObject.self, from: data) else {
            throw ParseError(message: String(localized: "Invalid 3D object \"\(string(o["id"]) ?? "")\" skipped"))
        }
        clean(&object)
        doc.objects.append(object)
    }

    static func shape(_ name: String) -> Scene3DShape? {
        let aliases: [String: Scene3DShape] = [
            "cube": .box, "cuboid": .box, "block": .box, "ball": .sphere, "globe": .sphere, "cyl": .cylinder, "disc": .cylinder,
            "disk": .cylinder, "ground": .plane, "floor": .plane, "quad": .plane, "ring": .torus, "donut": .torus, "pipe": .tube,
            "prism": .extrude, "extrusion": .extrude, "polygon": .extrude, "revolve": .lathe, "vase": .lathe, "node": .group,
            "empty": .group, "null": .group, "custom": .mesh, "polyhedron": .mesh,
        ]
        return Scene3DShape(rawValue: name) ?? aliases[name]
    }

    /// Aliases and nested material → flat object fields.
    static func normalize(_ raw: [String: Any]) -> [String: Any] {
        var o = raw
        for (alias, key) in [("shape", "type"), ("kind", "type"), ("pos", "position"), ("location", "position"), ("rot", "rotation"),
                             ("dimensions", "size"), ("colour", "color"), ("metalness", "metallic"), ("alpha", "opacity"),
                             ("emissive", "emission"), ("label", "name")] where o[key] == nil && o[alias] != nil {
            o[key] = o.removeValue(forKey: alias)
        }
        if let m = o.removeValue(forKey: "material") as? [String: Any] {
            for (k, v) in m where o[k] == nil { o[k == "baseColor" ? "color" : k == "metalness" ? "metallic" : k] = v }
        }
        // Single numbers for size/scale, objects {x,y,z} for vectors.
        for key in ["position", "rotation", "scale", "size"] {
            if let n = o[key] as? NSNumber { o[key] = key == "scale" ? [n, n, n] : [n] }
            if let d = o[key] as? [String: Any] { o[key] = ["x", "y", "z"].map { (d[$0] as? NSNumber)?.doubleValue ?? 0 } }
        }
        if o["size"] == nil {
            if let r = o["radius"] as? NSNumber {
                o["size"] = [r.doubleValue, (o["height"] as? NSNumber)?.doubleValue ?? r.doubleValue * 2]
            } else if let w = o["width"] as? NSNumber {
                o["size"] = [w.doubleValue, (o["height"] as? NSNumber)?.doubleValue ?? 1, (o["depth"] as? NSNumber)?.doubleValue ?? 1]
            }
        }
        if let c = o["color"], !(c is String) { o["color"] = colorString(c) }
        if let c = o["emission"], !(c is String) { o["emission"] = colorString(c) }
        // Keep only known keys (unknown ones would make decoding fail).
        let known: Set<String> = ["id", "name", "type", "parent", "size", "position", "rotation", "scale", "color", "metallic", "roughness",
                                  "opacity", "emission", "emissionStrength", "pattern", "patternColor", "patternScale", "texture", "points",
                                  "vertices", "faces", "meshRef", "visible", "layer", "generator", "params"]
        return o.filter { known.contains($0.key) || $0.key == "generator" }
    }

    static func colorString(_ any: Any) -> String? {
        if let a = any as? [NSNumber], a.count >= 3 {
            let v = a.prefix(3).map { $0.doubleValue > 1 ? $0.doubleValue / 255 : $0.doubleValue }
            return Scene3DColor(r: v[0], g: v[1], b: v[2]).hex
        }
        return nil
    }

    /// Clamps values to sane ranges (huge or broken numbers never reach the renderer).
    static func clean(_ o: inout Scene3DObject) {
        func fix(_ a: [Double]?, count: Int, limit: Double) -> [Double]? {
            guard let a else { return nil }
            let v = a.prefix(count).map { $0.isFinite ? max(-limit, min(limit, $0)) : 0 }
            return v.isEmpty ? nil : v
        }
        o.position = fix(o.position, count: 3, limit: 100_000)
        o.rotation = fix(o.rotation, count: 3, limit: 100_000)
        o.scale = fix(o.scale, count: 3, limit: 10_000)
        o.size = fix(o.size, count: 4, limit: 10_000)
        if let n = o.name { o.name = String(n.prefix(120)) }
        if o.color != nil, Scene3DColor(hex: o.color) == nil { o.color = nil }
        if o.vertices.map({ $0.count > 100_000 }) ?? false { o.vertices = Array(o.vertices!.prefix(100_000)) }
        if o.faces.map({ $0.count > 200_000 }) ?? false { o.faces = Array(o.faces!.prefix(200_000)) }
        if o.parent == o.id { o.parent = nil }
    }

    static func removeParentCycles(_ doc: inout Scene3DDocument) {
        for i in doc.objects.indices {
            var seen: Set<String> = [doc.objects[i].id]
            var p = doc.objects[i].parent
            while let pid = p {
                if !seen.insert(pid).inserted { doc.objects[i].parent = nil; break }
                p = doc.object(pid)?.parent
            }
        }
    }

    static func light(_ d: [String: Any], in doc: Scene3DDocument) -> Scene3DLight? {
        let kindName = (string(d["type"]) ?? string(d["kind"]) ?? "directional").lowercased()
        let kind: Scene3DLight.Kind = kindName.contains("point") || kindName.contains("bulb") ? .point
            : kindName.contains("spot") ? .spot : kindName.contains("ambient") || kindName.contains("fill") ? .ambient : .directional
        var l = Scene3DLight(id: string(d["id"]) ?? "light-\(doc.lights.count + 1)", kind: kind, color: string(d["color"]),
                             intensity: number(d["intensity"]).map { max(0, min(50, $0)) }, position: doubles(d["position"]),
                             rotation: doubles(d["rotation"]) ?? doubles(d["direction"]).map(rotation(forDirection:)),
                             castsShadow: d["castsShadow"] as? Bool ?? d["shadow"] as? Bool ?? d["shadows"] as? Bool)
        l.range = number(d["range"])
        l.angle = number(d["angle"])
        return l
    }

    /// Euler degrees that point local -Z along `dir`.
    static func rotation(forDirection dir: [Double]) -> [Double] {
        guard dir.count >= 3 else { return [-45, 30, 0] }
        let v = SIMD3(dir[0], dir[1], dir[2])
        guard simd_length(v) > 0 else { return [-45, 30, 0] }
        let n = simd_normalize(v)
        let pitch = asin(max(-1, min(1, n.y))) * 180 / .pi
        let yaw = atan2(-n.x, -n.z) * 180 / .pi
        return [pitch, yaw, 0]
    }

    static func environment(_ e: [String: Any]) -> Scene3DEnvironment {
        Scene3DEnvironment(sky: string(e["sky"]) ?? string(e["preset"]) ?? string(e["hdri"]), background: string(e["background"]),
                           intensity: number(e["intensity"]).map { max(0, min(10, $0)) }, ground: e["ground"] as? Bool)
    }

    static func camera(_ c: [String: Any]) -> Scene3DCamera {
        Scene3DCamera(position: doubles(c["position"]), target: doubles(c["target"]) ?? doubles(c["lookAt"]),
                      fov: number(c["fov"]).map { max(10, min(120, $0)) }, orthographic: c["orthographic"] as? Bool)
    }

    /// Keyframe animation, or the shorthands "spin" and "orbit".
    static func animation(_ a: [String: Any], in doc: Scene3DDocument) throws -> [Scene3DAnimation] {
        guard let target = string(a["target"]) ?? string(a["object"]) else { throw ParseError(message: String(localized: "Animation without target skipped")) }
        let kind = (string(a["type"]) ?? string(a["kind"]) ?? "").lowercased()
        let id = string(a["id"]) ?? "anim-\(target)-\(doc.animations.count + 1)"
        if kind == "spin" || kind == "rotate" || kind == "orbit" {
            let axis = doubles(a["axis"]).map { SIMD3($0[0], $0[1], $0[2]) } ?? SIMD3(0, 1, 0)
            let base = doc.object(target)?.rotationVector ?? .zero
            return [Scene3DAnimator.spin(id: id, target: target, axis: axis, period: number(a["period"]) ?? number(a["duration"]) ?? 4, base: base)]
        }
        let property = Scene3DAnimation.Property(rawValue: (string(a["property"]) ?? "position").lowercased()) ?? .position
        var keys: [Scene3DKeyframe] = []
        for k in (a["keyframes"] as? [Any] ?? []).prefix(Limits.keyframes) {
            guard let k = k as? [String: Any], let t = number(k["time"]) ?? number(k["t"]),
                  let v = doubles(k["value"]) ?? doubles(k[property.rawValue]), t.isFinite, t >= 0, t <= 3_600 else { continue }
            keys.append(Scene3DKeyframe(time: t, value: v))
        }
        guard keys.count >= 2 else { throw ParseError(message: String(localized: "Animation \"\(id)\" needs at least two keyframes")) }
        let easing = Scene3DAnimation.Easing(rawValue: string(a["easing"]) ?? "") ?? .easeInOut
        return [Scene3DAnimation(id: id, target: target, property: property, keyframes: keys, loop: a["loop"] as? Bool, easing: easing)]
    }

    // MARK: Operations

    static func operation(_ o: [String: Any], warnings: inout [String]) throws -> [Scene3DOperation] {
        let op = (string(o["op"]) ?? string(o["action"]) ?? string(o["type"]) ?? "").lowercased()
        let id = string(o["id"]) ?? string(o["target"]) ?? string(o["object"])
        func need() throws -> String {
            guard let id else { throw ParseError(message: String(localized: "3D edit \"\(op)\" without object id skipped")) }
            return id
        }
        func vector(_ key: String, _ d: SIMD3<Double>) -> SIMD3<Double> { Scene3DMath.vector(doubles(o[key]), default: d) }
        switch op {
        case "add", "create", "insert":
            var temp = Scene3DDocument(id: "temp", title: "")
            var list = (o["objects"] as? [Any]) ?? (o["object"] as? [String: Any]).map { [$0] } ?? []
            if list.isEmpty, o["object"] == nil, o["objects"] == nil { var copy = o; copy.removeValue(forKey: "op"); list = [copy] }
            var flat: [[String: Any]] = []
            flatten(list, parent: nil, into: &flat)
            for item in flat { try? add(item, to: &temp, warnings: &warnings) }
            var anims: [Scene3DAnimation] = temp.animations
            for a in (o["animations"] as? [Any] ?? []) { if let a = a as? [String: Any], let list = try? animation(a, in: temp) { anims += list } }
            guard !temp.objects.isEmpty else { throw ParseError(message: String(localized: "3D edit \"add\" without valid objects skipped")) }
            return [.add(objects: temp.objects, animations: anims, lights: [])]
        case "update", "set", "modify", "change", "material", "color":
            var fields = (o["set"] as? [String: Any]) ?? (o["fields"] as? [String: Any]) ?? o
            for k in ["op", "action", "id", "target", "object"] { fields.removeValue(forKey: k) }
            fields = normalize(fields)
            fields.removeValue(forKey: "id")
            return [.update(id: try need(), fields: fields.mapValues(Scene3DJSON.init))]
        case "remove", "delete":
            return [.remove(id: try need())]
        case "move", "translate":
            return [.move(id: try need(), by: vector("by", vector("offset", .zero)))]
        case "rotate":
            return [.rotate(id: try need(), by: vector("by", .zero))]
        case "scale", "resize":
            if let f = number(o["factor"]) ?? number(o["by"]) { return [.scale(id: try need(), factor: SIMD3(repeating: max(0.001, min(1_000, f))))] }
            return [.scale(id: try need(), factor: vector("factor", vector("by", SIMD3(1, 1, 1))))]
        case "duplicate", "copy", "clone":
            return [.duplicate(id: try need(), newID: string(o["newId"]) ?? string(o["as"]), offset: vector("offset", SIMD3(1, 0, 0)))]
        case "group":
            let ids = (o["ids"] as? [Any] ?? o["objects"] as? [Any] ?? []).compactMap(string)
            guard !ids.isEmpty else { throw ParseError(message: String(localized: "3D edit \"group\" without objects skipped")) }
            return [.group(ids: ids, id: string(o["groupId"]) ?? id ?? "group", name: string(o["name"]))]
        case "rename":
            guard let name = string(o["name"]) else { throw ParseError(message: String(localized: "3D edit \"rename\" without name skipped")) }
            return [.rename(id: try need(), name: name)]
        case "regenerate", "params", "parameters":
            let p = (o["params"] as? [String: Any] ?? [:]).compactMapValues(value)
            return [.regenerate(id: try need(), params: p)]
        case "animate", "animation", "addanimation":
            let dict = o["animation"] as? [String: Any] ?? o
            return try animation(dict, in: Scene3DDocument(id: "temp", title: "")).map { .animate($0) }
        case "removeanimation", "stopanimation":
            return [.removeAnimation(id: try need())]
        case "light", "addlight", "lighting":
            guard let l = light(o["light"] as? [String: Any] ?? o, in: Scene3DDocument(id: "temp", title: "")) else { return [] }
            var light = l
            if let lid = string((o["light"] as? [String: Any])?["id"]) ?? id { light.id = lid }
            return [.light(light)]
        case "removelight":
            return [.removeLight(id: try need())]
        case "environment", "sky", "world":
            var f = o["set"] as? [String: Any] ?? o
            f.removeValue(forKey: "op")
            return [.environment(f.mapValues(Scene3DJSON.init))]
        case "camera":
            var f = o["set"] as? [String: Any] ?? o
            f.removeValue(forKey: "op")
            return [.camera(f.mapValues(Scene3DJSON.init))]
        case "title":
            return string(o["title"]).map { [.title($0)] } ?? []
        default:
            throw ParseError(message: String(localized: "Unknown 3D edit \"\(op)\" skipped"))
        }
    }

    // MARK: Helpers

    static func string(_ a: Any?) -> String? {
        if let s = a as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : String(t.prefix(800)) }
        if let n = a as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
        return nil
    }
    static func number(_ a: Any?) -> Double? {
        if let n = a as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite { return n.doubleValue }
        if let s = a as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }
    static func doubles(_ a: Any?) -> [Double]? {
        if let arr = a as? [Any] {
            let v = arr.compactMap(number)
            return v.count == arr.count && !v.isEmpty ? (v.count == 1 ? [v[0], v[0], v[0]] : v) : nil
        }
        if let d = a as? [String: Any] { return ["x", "y", "z"].map { number(d[$0]) ?? 0 } }
        if let n = number(a) { return [n, n, n] }
        return nil
    }
    static func value(_ a: Any) -> Scene3DValue? {
        if let n = a as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue) }
        if let s = a as? String { return .string(String(s.prefix(200))) }
        return nil
    }
    static func shortHash(_ d: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
        var h: UInt32 = 2166136261
        for b in data.prefix(20_000) { h = (h ^ UInt32(b)) &* 16777619 }
        return String(h, radix: 36)
    }
}
