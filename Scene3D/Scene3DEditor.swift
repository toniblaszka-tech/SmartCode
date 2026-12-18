import Foundation
import simd

/// Applies edits to a scene. Only the named objects change – the rest of the scene stays as it is,
/// so "make the car black" does not rebuild the car.
public enum Scene3DEditor {
    public struct Result: Sendable {
        public var document: Scene3DDocument
        public var applied: Int
        public var warnings: [String]
    }

    public static func apply(_ ops: [Scene3DOperation], to source: Scene3DDocument) -> Result {
        var doc = source
        var applied = 0
        var warnings: [String] = []
        func missing(_ id: String) { warnings.append(String(localized: "Object \"\(id)\" does not exist – edit skipped")) }
        for op in ops {
            switch op {
            case .add(let objects, let animations, let lights):
                var renames: [String: String] = [:]
                for var o in objects where doc.objects.count < Scene3DParser.Limits.objects {
                    let newID = doc.object(o.id) == nil ? o.id : doc.uniqueID(o.id)
                    if newID != o.id { renames[o.id] = newID; o.id = newID }
                    if let p = o.parent { o.parent = renames[p] ?? p }
                    if let p = o.parent, doc.object(p) == nil, !objects.contains(where: { $0.id == p }) { o.parent = nil }
                    doc.objects.append(o)
                }
                for var a in animations { a.target = renames[a.target] ?? a.target; a.id = doc.uniqueID(a.id); doc.animations.append(a) }
                doc.lights += lights
                applied += 1
            case .update(let id, let fields):
                guard let i = doc.index(of: id) else { missing(id); continue }
                if let updated = merge(doc.objects[i], fields) { doc.objects[i] = updated; applied += 1 }
                else { warnings.append(String(localized: "Invalid values for \"\(id)\" – edit skipped")) }
            case .remove(let id):
                if let i = doc.lights.firstIndex(where: { $0.id == id }) { doc.lights.remove(at: i); applied += 1; continue }
                guard doc.object(id) != nil else { missing(id); continue }
                let ids = Set(doc.subtree(id))
                doc.objects.removeAll { ids.contains($0.id) }
                doc.animations.removeAll { ids.contains($0.target) }
                applied += 1
            case .move(let id, let by):
                guard let i = doc.index(of: id) else { missing(id); continue }
                let p = doc.objects[i].positionVector + by
                doc.objects[i].position = [p.x, p.y, p.z]
                applied += 1
            case .rotate(let id, let by):
                guard let i = doc.index(of: id) else { missing(id); continue }
                let r = doc.objects[i].rotationVector + by
                doc.objects[i].rotation = [r.x, r.y, r.z]
                applied += 1
            case .scale(let id, let factor):
                guard let i = doc.index(of: id) else { missing(id); continue }
                let s = doc.objects[i].scaleVector * simd_clamp(factor, SIMD3(repeating: 0.001), SIMD3(repeating: 1_000))
                doc.objects[i].scale = [s.x, s.y, s.z]
                // Animated scale follows the new size.
                for k in doc.animations.indices where doc.animations[k].target == id && doc.animations[k].property == .scale {
                    for f in doc.animations[k].keyframes.indices {
                        let v = doc.animations[k].keyframes[f].value
                        if v.count >= 3 { doc.animations[k].keyframes[f].value = [v[0] * factor.x, v[1] * factor.y, v[2] * factor.z] }
                    }
                }
                applied += 1
            case .duplicate(let id, let newID, let offset):
                guard doc.object(id) != nil else { missing(id); continue }
                duplicate(id, newID: newID, offset: offset, in: &doc)
                applied += 1
            case .group(let ids, let gid, let name):
                let existing = ids.filter { doc.object($0) != nil }
                guard !existing.isEmpty else { warnings.append(String(localized: "Nothing to group")); continue }
                let groupID = doc.uniqueID(gid)
                let commonParent = doc.object(existing[0])?.parent
                doc.objects.append(Scene3DObject(id: groupID, name: name ?? String(localized: "Group"), type: .group, parent: commonParent))
                for id in existing { if let i = doc.index(of: id) { doc.objects[i].parent = groupID } }
                applied += 1
            case .rename(let id, let name):
                guard let i = doc.index(of: id) else { missing(id); continue }
                doc.objects[i].name = String(name.prefix(120))
                applied += 1
            case .regenerate(let id, let params):
                if Scene3DGenerators.regenerate(id: id, params: params, in: &doc) { applied += 1 }
                else { warnings.append(String(localized: "\"\(id)\" was not made by a generator – parameters cannot be changed")) }
            case .animate(var a):
                guard a.target == "camera" || doc.object(a.target) != nil else { missing(a.target); continue }
                if let i = doc.animations.firstIndex(where: { $0.id == a.id }) { doc.animations[i] = a }
                else {
                    // A new animation of the same property replaces the old one.
                    doc.animations.removeAll { $0.target == a.target && $0.property == a.property }
                    a.id = doc.uniqueID(a.id)
                    doc.animations.append(a)
                }
                applied += 1
            case .removeAnimation(let id):
                let before = doc.animations.count
                doc.animations.removeAll { $0.id == id || $0.target == id }
                if doc.animations.count < before { applied += 1 } else { missing(id) }
            case .light(let l):
                if let i = doc.lights.firstIndex(where: { $0.id == l.id }) { doc.lights[i] = l } else if doc.lights.count < Scene3DParser.Limits.lights { doc.lights.append(l) }
                applied += 1
            case .removeLight(let id):
                let before = doc.lights.count
                doc.lights.removeAll { $0.id == id }
                if doc.lights.count < before { applied += 1 } else { missing(id) }
            case .environment(let f):
                let e = Scene3DParser.environment(f.mapValues(\.any))
                if let sky = e.sky { doc.environment.sky = sky }
                if let bg = e.background { doc.environment.background = bg }
                if let i = e.intensity { doc.environment.intensity = i }
                if let g = e.ground { doc.environment.ground = g }
                applied += 1
            case .camera(let f):
                let c = Scene3DParser.camera(f.mapValues(\.any))
                var cam = doc.camera ?? Scene3DCamera()
                if let p = c.position { cam.position = p }
                if let t = c.target { cam.target = t }
                if let fov = c.fov { cam.fov = fov }
                if let o = c.orthographic { cam.orthographic = o }
                doc.camera = cam
                applied += 1
            case .title(let t):
                doc.title = String(t.prefix(120))
                applied += 1
            }
        }
        return Result(document: doc, applied: applied, warnings: warnings)
    }

    /// Partial update of an object through its JSON form (unknown keys are ignored).
    static func merge(_ o: Scene3DObject, _ fields: [String: Scene3DJSON]) -> Scene3DObject? {
        guard let data = try? JSONEncoder().encode(o), var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        for (k, v) in fields {
            if case .null = v { dict.removeValue(forKey: k) } else { dict[k] = v.any }
        }
        dict["id"] = o.id
        dict["type"] = (dict["type"] as? String).flatMap { Scene3DParser.shape($0.lowercased())?.rawValue } ?? o.type.rawValue
        guard JSONSerialization.isValidJSONObject(dict), let out = try? JSONSerialization.data(withJSONObject: dict),
              var updated = try? JSONDecoder().decode(Scene3DObject.self, from: out) else { return nil }
        Scene3DParser.clean(&updated)
        return updated
    }

    /// Copies an object with its children and animations.
    @discardableResult
    public static func duplicate(_ id: String, newID: String?, offset: SIMD3<Double>, in doc: inout Scene3DDocument) -> String {
        let ids = doc.subtree(id)
        var map: [String: String] = [:]
        for old in ids { map[old] = doc.uniqueID(old == id ? (newID ?? old + "-copy") : old + "-copy") ; doc.objects.append(Scene3DObject(id: map[old]!, type: .group)) }
        doc.objects.removeLast(ids.count)
        for old in ids {
            guard var copy = doc.object(old) else { continue }
            copy.id = map[old]!
            if old == id {
                let p = copy.positionVector + offset
                copy.position = [p.x, p.y, p.z]
                if let n = copy.name { copy.name = n + " " + String(localized: "(copy)") }
            } else if let p = copy.parent { copy.parent = map[p] ?? p }
            doc.objects.append(copy)
        }
        for a in doc.animations where map[a.target] != nil {
            var c = a
            c.target = map[a.target]!
            c.id = doc.uniqueID(a.id + "-copy")
            doc.animations.append(c)
        }
        return map[id] ?? id
    }

    /// Bounding box of the whole scene in world space (for camera framing and AR size).
    public static func bounds(of doc: Scene3DDocument, quality: Scene3DQuality = .low, external: ((String) -> Scene3DMesh?)? = nil) -> (min: SIMD3<Double>, max: SIMD3<Double>)? {
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for o in doc.objects where o.type != .group && o.isVisible {
            let m = Scene3DMeshBuilder.mesh(for: o, quality: quality, external: external)
            let (a, b) = m.bounds
            let w = Scene3DMath.worldMatrix(of: o.id, in: doc)
            for x in [a.x, b.x] { for y in [a.y, b.y] { for z in [a.z, b.z] {
                let p = w * SIMD4(Double(x), Double(y), Double(z), 1)
                lo = simd_min(lo, SIMD3(p.x, p.y, p.z)); hi = simd_max(hi, SIMD3(p.x, p.y, p.z))
            } } }
        }
        return lo.x.isFinite ? (lo, hi) : nil
    }

    public static func triangleCount(_ doc: Scene3DDocument, quality: Scene3DQuality = .medium, external: ((String) -> Scene3DMesh?)? = nil) -> Int {
        doc.objects.reduce(0) { $0 + ($1.type == .group ? 0 : Scene3DMeshBuilder.mesh(for: $1, quality: quality, external: external).triangleCount) }
    }
}
