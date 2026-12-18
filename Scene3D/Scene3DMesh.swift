import Foundation
import simd

/// Triangle mesh (indexed). Built on the iPhone from the object description – real geometry,
/// used for rendering and for every export, so what you see is exactly what you export.
public struct Scene3DMesh: Sendable, Equatable {
    public var positions: [SIMD3<Float>] = []
    public var normals: [SIMD3<Float>] = []
    public var uvs: [SIMD2<Float>] = []
    public var indices: [UInt32] = []

    public init() {}
    public init(positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>], indices: [UInt32]) {
        self.positions = positions; self.normals = normals; self.uvs = uvs; self.indices = indices
    }

    public var triangleCount: Int { indices.count / 3 }
    public var isEmpty: Bool { indices.isEmpty }

    /// Axis-aligned bounds (min, max); zero for an empty mesh.
    public var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard var lo = positions.first else { return (.zero, .zero) }
        var hi = lo
        for p in positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        return (lo, hi)
    }

    mutating func append(_ other: Scene3DMesh) {
        let base = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        uvs += other.uvs
        indices += other.indices.map { $0 + base }
    }

    /// Adds a quad (a, b, c, d counter-clockwise seen from outside) with a flat normal.
    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                       uv: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) = ([0, 0], [1, 0], [1, 1], [0, 1])) {
        let n = simd_normalize(simd_cross(b - a, c - a))
        let base = UInt32(positions.count)
        positions += [a, b, c, d]
        normals += [n, n, n, n]
        uvs += [uv.0, uv.1, uv.2, uv.3]
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }

    mutating func triangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
        let n = simd_normalize(simd_cross(b - a, c - a))
        let base = UInt32(positions.count)
        positions += [a, b, c]
        normals += [n, n, n]
        uvs += [[0, 0], [1, 0], [0.5, 1]]
        indices += [base, base + 1, base + 2]
    }

    /// Mesh transformed by a matrix (normals by its inverse transpose).
    public func transformed(_ m: simd_double4x4) -> Scene3DMesh {
        let mf = Scene3DMath.float(m)
        let upper = simd_float3x3(SIMD3(mf.columns.0.x, mf.columns.0.y, mf.columns.0.z),
                                  SIMD3(mf.columns.1.x, mf.columns.1.y, mf.columns.1.z),
                                  SIMD3(mf.columns.2.x, mf.columns.2.y, mf.columns.2.z))
        let nm = upper.determinant != 0 ? upper.inverse.transpose : upper
        var out = self
        out.positions = positions.map { p in let v = mf * SIMD4(p, 1); return SIMD3(v.x, v.y, v.z) }
        out.normals = normals.map { n in let v = nm * n; let l = simd_length(v); return l > 0 ? v / l : v }
        // A mirroring transform flips the winding.
        if upper.determinant < 0 {
            for t in stride(from: 0, to: out.indices.count - 2, by: 3) { out.indices.swapAt(t + 1, t + 2) }
        }
        return out
    }

    /// Smooth vertex normals from the faces (for meshes without normals).
    public mutating func computeNormals() {
        var acc = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for t in stride(from: 0, to: indices.count - 2, by: 3) {
            let (i, j, k) = (Int(indices[t]), Int(indices[t + 1]), Int(indices[t + 2]))
            guard i < positions.count, j < positions.count, k < positions.count else { continue }
            let n = simd_cross(positions[j] - positions[i], positions[k] - positions[i])
            acc[i] += n; acc[j] += n; acc[k] += n
        }
        normals = acc.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
    }

    /// Removes triangles with out-of-range indices and fills missing normals/uvs (imports, AI meshes).
    public mutating func sanitize() {
        let count = UInt32(positions.count)
        var clean: [UInt32] = []
        clean.reserveCapacity(indices.count)
        for t in stride(from: 0, to: indices.count - 2, by: 3) where indices[t] < count && indices[t + 1] < count && indices[t + 2] < count {
            clean += [indices[t], indices[t + 1], indices[t + 2]]
        }
        indices = clean
        if normals.count != positions.count { computeNormals() }
        if uvs.count != positions.count { uvs = [SIMD2<Float>](repeating: .zero, count: positions.count) }
    }

    // MARK: Binary storage (large imported meshes)

    /// "SC3M" · counts · float/uint arrays (little endian).
    public func binary() -> Data {
        var d = Data("SC3M".utf8)
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func f32(_ v: Float) { var x = v.bitPattern.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        u32(UInt32(positions.count)); u32(UInt32(indices.count))
        for p in positions { f32(p.x); f32(p.y); f32(p.z) }
        for n in normals.count == positions.count ? normals : [SIMD3<Float>](repeating: [0, 1, 0], count: positions.count) { f32(n.x); f32(n.y); f32(n.z) }
        for t in uvs.count == positions.count ? uvs : [SIMD2<Float>](repeating: .zero, count: positions.count) { f32(t.x); f32(t.y) }
        for i in indices { u32(i) }
        return d
    }

    public init?(binary d: Data) {
        guard d.count >= 12, d.prefix(4) == Data("SC3M".utf8) else { return nil }
        var offset = 4
        func u32() -> UInt32? {
            guard offset + 4 <= d.count else { return nil }
            let v = d.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            offset += 4
            return UInt32(littleEndian: v)
        }
        func f32() -> Float? { u32().map { Float(bitPattern: $0) } }
        guard let vc = u32(), let ic = u32(), vc < 20_000_000, ic < 60_000_000,
              d.count >= 12 + Int(vc) * 32 + Int(ic) * 4 else { return nil }
        positions.reserveCapacity(Int(vc))
        for _ in 0..<vc { guard let x = f32(), let y = f32(), let z = f32() else { return nil }; positions.append(SIMD3(x, y, z)) }
        for _ in 0..<vc { guard let x = f32(), let y = f32(), let z = f32() else { return nil }; normals.append(SIMD3(x, y, z)) }
        for _ in 0..<vc { guard let x = f32(), let y = f32() else { return nil }; uvs.append(SIMD2(x, y)) }
        for _ in 0..<ic { guard let i = u32() else { return nil }; indices.append(i) }
        sanitize()
    }
}

/// Detail level of curved shapes (segments). Lower = faster on older devices and smaller exports.
public enum Scene3DQuality: String, Codable, Sendable, CaseIterable {
    case low, medium, high
    var segments: Int { switch self { case .low: return 16; case .medium: return 32; case .high: return 64 } }
    public var title: String {
        switch self {
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        }
    }
}

/// Builds the mesh of an object in its local space (before its transform).
public enum Scene3DMeshBuilder {
    /// Upper limit for one object (protects memory and the GPU).
    public static let maxTriangles = 3_000_000

    public static func mesh(for o: Scene3DObject, quality: Scene3DQuality = .medium,
                            external: ((String) -> Scene3DMesh?)? = nil) -> Scene3DMesh {
        let s = o.size ?? []
        func v(_ i: Int, _ d: Double) -> Float { Float(i < s.count && s[i].isFinite && s[i] > 0 ? min(s[i], 10_000) : d) }
        let seg = quality.segments
        switch o.type {
        case .group: return Scene3DMesh()
        case .box: return box(v(0, 1), v(1, 1), v(2, 1))
        case .sphere: return sphere(v(0, 0.5), segments: seg)
        case .cylinder: return cylinder(bottom: v(0, 0.5), top: v(0, 0.5), height: v(1, 1), segments: seg)
        case .cone: return cylinder(bottom: v(0, 0.5), top: s.count > 2 ? Float(max(0, min(s[2], 10_000))) : 0, height: v(1, 1), segments: seg)
        case .plane: return plane(v(0, 1), v(1, 1))
        case .torus: return torus(ring: v(0, 0.5), pipe: v(1, 0.15), segments: seg)
        case .capsule: return capsule(radius: v(0, 0.25), height: v(1, 1), segments: seg)
        case .pyramid: return pyramid(v(0, 1), v(1, 1), v(2, 1))
        case .tube: return tube(outer: v(0, 0.5), inner: min(v(1, 0.4), v(0, 0.5) * 0.99), height: v(2, 1), segments: seg)
        case .extrude: return extrude(o.points ?? [], height: v(0, 1))
        case .lathe: return lathe(o.points ?? [], segments: s.first.map { max(3, min(128, Int($0))) } ?? seg)
        case .mesh:
            if let ref = o.meshRef, let m = external?(ref) { return m }
            return inlineMesh(vertices: o.vertices ?? [], faces: o.faces ?? [])
        }
    }

    // MARK: Primitives (centered on the origin, Y up)

    public static func box(_ w: Float, _ h: Float, _ d: Float) -> Scene3DMesh {
        var m = Scene3DMesh()
        let x = w / 2, y = h / 2, z = d / 2
        m.quad([-x, -y, z], [x, -y, z], [x, y, z], [-x, y, z])      // front +Z
        m.quad([x, -y, -z], [-x, -y, -z], [-x, y, -z], [x, y, -z])  // back
        m.quad([x, -y, z], [x, -y, -z], [x, y, -z], [x, y, z])      // right
        m.quad([-x, -y, -z], [-x, -y, z], [-x, y, z], [-x, y, -z])  // left
        m.quad([-x, y, z], [x, y, z], [x, y, -z], [-x, y, -z])      // top
        m.quad([-x, -y, -z], [x, -y, -z], [x, -y, z], [-x, -y, z])  // bottom
        return m
    }

    public static func plane(_ w: Float, _ d: Float) -> Scene3DMesh {
        var m = Scene3DMesh()
        let x = w / 2, z = d / 2
        m.quad([-x, 0, z], [x, 0, z], [x, 0, -z], [-x, 0, -z])
        return m
    }

    public static func sphere(_ r: Float, segments: Int) -> Scene3DMesh {
        var m = Scene3DMesh()
        let rings = max(4, segments / 2), sectors = max(6, segments)
        for i in 0...rings {
            let v = Float(i) / Float(rings)
            let phi = v * .pi
            for j in 0...sectors {
                let u = Float(j) / Float(sectors)
                let theta = u * 2 * .pi
                let n = SIMD3<Float>(sin(phi) * sin(theta), cos(phi), sin(phi) * cos(theta))
                m.positions.append(n * r); m.normals.append(n); m.uvs.append([u, 1 - v])
            }
        }
        let row = UInt32(sectors + 1)
        for i in 0..<UInt32(rings) {
            for j in 0..<UInt32(sectors) {
                let a = i * row + j, b = a + row
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return m
    }

    /// Cylinder or cone (top radius 0) along Y, with caps.
    public static func cylinder(bottom rb: Float, top rt: Float, height h: Float, segments: Int) -> Scene3DMesh {
        var m = Scene3DMesh()
        let n = max(6, segments), y0 = -h / 2, y1 = h / 2
        let slope = (rb - rt) / max(h, 0.0001)
        for j in 0...n {
            let u = Float(j) / Float(n)
            let a = u * 2 * .pi
            let dir = SIMD3<Float>(sin(a), 0, cos(a))
            let normal = simd_normalize(SIMD3(dir.x, slope, dir.z))
            m.positions += [dir * rb + [0, y0, 0], dir * rt + [0, y1, 0]]
            m.normals += [normal, normal]
            m.uvs += [[u, 0], [u, 1]]
        }
        for j in 0..<UInt32(n) {
            let a = j * 2
            m.indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
        }
        func cap(_ y: Float, _ r: Float, up: Bool) {
            guard r > 0 else { return }
            let center = UInt32(m.positions.count)
            let nrm = SIMD3<Float>(0, up ? 1 : -1, 0)
            m.positions.append([0, y, 0]); m.normals.append(nrm); m.uvs.append([0.5, 0.5])
            for j in 0...n {
                let a = Float(j) / Float(n) * 2 * .pi
                m.positions.append([sin(a) * r, y, cos(a) * r]); m.normals.append(nrm)
                m.uvs.append([0.5 + sin(a) / 2, 0.5 + cos(a) / 2])
            }
            for j in 0..<UInt32(n) {
                let a = center + 1 + j
                m.indices += up ? [center, a, a + 1] : [center, a + 1, a]
            }
        }
        cap(y1, rt, up: true)
        cap(y0, rb, up: false)
        return m
    }

    public static func torus(ring R: Float, pipe r: Float, segments: Int) -> Scene3DMesh {
        var m = Scene3DMesh()
        let n = max(8, segments), k = max(6, segments / 2)
        for i in 0...n {
            let u = Float(i) / Float(n) * 2 * .pi
            let center = SIMD3<Float>(sin(u) * R, 0, cos(u) * R)
            for j in 0...k {
                let v = Float(j) / Float(k) * 2 * .pi
                let dir = SIMD3<Float>(sin(u) * cos(v), sin(v), cos(u) * cos(v))
                m.positions.append(center + dir * r); m.normals.append(dir)
                m.uvs.append([Float(i) / Float(n), Float(j) / Float(k)])
            }
        }
        let row = UInt32(k + 1)
        for i in 0..<UInt32(n) {
            for j in 0..<UInt32(k) {
                let a = i * row + j, b = a + row
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return m
    }

    public static func capsule(radius r: Float, height h: Float, segments: Int) -> Scene3DMesh {
        // Lathe of a stadium profile: total height h (caps included).
        let half = max(0, h / 2 - r)
        var profile: [[Double]] = []
        let steps = max(4, segments / 4)
        for i in 0...steps { let a = -Float.pi / 2 + Float(i) / Float(steps) * .pi / 2; profile.append([Double(cos(a) * r), Double(sin(a) * r - half)]) }
        for i in 0...steps { let a = Float(i) / Float(steps) * .pi / 2; profile.append([Double(cos(a) * r), Double(sin(a) * r + half)]) }
        return lathe(profile, segments: segments)
    }

    public static func pyramid(_ w: Float, _ h: Float, _ d: Float) -> Scene3DMesh {
        var m = Scene3DMesh()
        let x = w / 2, z = d / 2, y0 = -h / 2, apex = SIMD3<Float>(0, h / 2, 0)
        let a = SIMD3<Float>(-x, y0, z), b = SIMD3<Float>(x, y0, z), c = SIMD3<Float>(x, y0, -z), dd = SIMD3<Float>(-x, y0, -z)
        m.triangle(a, b, apex); m.triangle(b, c, apex); m.triangle(c, dd, apex); m.triangle(dd, a, apex)
        m.quad(dd, c, b, a)
        return m
    }

    public static func tube(outer R: Float, inner r: Float, height h: Float, segments: Int) -> Scene3DMesh {
        var m = Scene3DMesh()
        let n = max(6, segments), y0 = -h / 2, y1 = h / 2
        for j in 0..<n {
            let a0 = Float(j) / Float(n) * 2 * .pi, a1 = Float(j + 1) / Float(n) * 2 * .pi
            let d0 = SIMD3<Float>(sin(a0), 0, cos(a0)), d1 = SIMD3<Float>(sin(a1), 0, cos(a1))
            m.quad(d0 * R + [0, y0, 0], d1 * R + [0, y0, 0], d1 * R + [0, y1, 0], d0 * R + [0, y1, 0])   // outer
            m.quad(d1 * r + [0, y0, 0], d0 * r + [0, y0, 0], d0 * r + [0, y1, 0], d1 * r + [0, y1, 0])   // inner
            m.quad(d0 * r + [0, y1, 0], d0 * R + [0, y1, 0], d1 * R + [0, y1, 0], d1 * r + [0, y1, 0])   // top ring
            m.quad(d1 * r + [0, y0, 0], d1 * R + [0, y0, 0], d0 * R + [0, y0, 0], d0 * r + [0, y0, 0])   // bottom ring
        }
        return m
    }

    /// Extrudes a polygon outline (x,z) upwards by `height` (centered on Y). Concave outlines use ear clipping.
    public static func extrude(_ points: [[Double]], height h: Float) -> Scene3DMesh {
        var outline = points.prefix(2_000).compactMap { p -> SIMD2<Float>? in
            guard p.count >= 2, p[0].isFinite, p[1].isFinite else { return nil }
            return SIMD2(Float(p[0]), Float(p[1]))
        }
        if outline.count > 1, outline.first == outline.last { outline.removeLast() }
        guard outline.count >= 3 else { return box(1, h, 1) }
        var m = Scene3DMesh()
        let y0 = -h / 2, y1 = h / 2
        let centroid = outline.reduce(SIMD2<Float>.zero, +) / Float(outline.count)
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let mid = (a + b) / 2 - centroid
            var q = [SIMD3<Float>(a.x, y0, a.y), SIMD3(b.x, y0, b.y), SIMD3(b.x, y1, b.y), SIMD3(a.x, y1, a.y)]
            let n = simd_cross(q[1] - q[0], q[2] - q[0])
            // Walls face away from the shape.
            if n.x * mid.x + n.z * mid.y < 0 { q = [q[1], q[0], q[3], q[2]] }
            m.quad(q[0], q[1], q[2], q[3])
        }
        for t in triangulate(outline) {
            let (a, b, c) = (outline[t.0], outline[t.1], outline[t.2])
            for (y, up) in [(y1, true), (y0, false)] {
                let p0 = SIMD3<Float>(a.x, y, a.y), p1 = SIMD3<Float>(b.x, y, b.y), p2 = SIMD3<Float>(c.x, y, c.y)
                let ny = simd_cross(p1 - p0, p2 - p0).y
                if (ny > 0) == up { m.triangle(p0, p1, p2) } else { m.triangle(p0, p2, p1) }
            }
        }
        return m
    }

    /// Ear clipping for a simple polygon (any orientation). Returns index triples.
    static func triangulate(_ poly: [SIMD2<Float>]) -> [(Int, Int, Int)] {
        var idx = Array(poly.indices)
        var area: Float = 0
        for i in poly.indices { let a = poly[i], b = poly[(i + 1) % poly.count]; area += a.x * b.y - b.x * a.y }
        let ccw = area > 0
        var out: [(Int, Int, Int)] = []
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        func inside(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Bool {
            let d1 = cross(a, b, p), d2 = cross(b, c, p), d3 = cross(c, a, p)
            let neg = d1 < 0 || d2 < 0 || d3 < 0, pos = d1 > 0 || d2 > 0 || d3 > 0
            return !(neg && pos)
        }
        var guardCount = 0
        while idx.count > 3 && guardCount < 10_000 {
            guardCount += 1
            var clipped = false
            for i in idx.indices {
                let i0 = idx[(i + idx.count - 1) % idx.count], i1 = idx[i], i2 = idx[(i + 1) % idx.count]
                let c = cross(poly[i0], poly[i1], poly[i2])
                if ccw ? c <= 0 : c >= 0 { continue }
                if idx.contains(where: { $0 != i0 && $0 != i1 && $0 != i2 && inside(poly[$0], poly[i0], poly[i1], poly[i2]) }) { continue }
                out.append(ccw ? (i0, i1, i2) : (i0, i2, i1))
                idx.remove(at: i)
                clipped = true
                break
            }
            if !clipped { break }
        }
        if idx.count == 3 { out.append(ccw ? (idx[0], idx[1], idx[2]) : (idx[0], idx[2], idx[1])) }
        // Fallback for degenerate input: fan.
        if out.isEmpty { for i in 1..<(poly.count - 1) { out.append((0, i, i + 1)) } }
        return out
    }

    /// Revolves a profile [[radius, y], …] around Y.
    public static func lathe(_ profile: [[Double]], segments: Int) -> Scene3DMesh {
        let pts = profile.prefix(500).compactMap { p -> SIMD2<Float>? in
            guard p.count >= 2, p[0].isFinite, p[1].isFinite else { return nil }
            return SIMD2(Float(max(0, p[0])), Float(p[1]))
        }
        guard pts.count >= 2 else { return sphere(0.5, segments: segments) }
        var m = Scene3DMesh()
        let n = max(6, segments)
        for j in 0...n {
            let a = Float(j) / Float(n) * 2 * .pi
            for (i, p) in pts.enumerated() {
                m.positions.append([sin(a) * p.x, p.y, cos(a) * p.x])
                m.normals.append(.zero)
                m.uvs.append([Float(j) / Float(n), Float(i) / Float(pts.count - 1)])
            }
        }
        let row = UInt32(pts.count)
        for j in 0..<UInt32(n) {
            for i in 0..<UInt32(pts.count - 1) {
                let a = j * row + i, b = a + row
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        m.computeNormals()
        // Orientation: outward normals point away from the axis.
        if let k = m.positions.indices.first(where: { simd_length(SIMD2(m.positions[$0].x, m.positions[$0].z)) > 0.0001 }) {
            let radial = SIMD3<Float>(m.positions[k].x, 0, m.positions[k].z)
            if simd_dot(radial, m.normals[k]) < 0 {
                for t in stride(from: 0, to: m.indices.count - 2, by: 3) { m.indices.swapAt(t + 1, t + 2) }
                m.normals = m.normals.map { -$0 }
            }
        }
        return m
    }

    /// Small meshes written directly by the AI (faces may be polygons; they are fan-triangulated).
    public static func inlineMesh(vertices: [[Double]], faces: [[Int]]) -> Scene3DMesh {
        let verts = vertices.prefix(100_000).map { v -> SIMD3<Float> in
            v.count >= 3 && v[0].isFinite && v[1].isFinite && v[2].isFinite ? SIMD3(Float(v[0]), Float(v[1]), Float(v[2])) : .zero
        }
        var m = Scene3DMesh()
        for f in faces.prefix(200_000) where f.count >= 3 && f.allSatisfy({ $0 >= 0 && $0 < verts.count }) {
            for k in 1..<(f.count - 1) { m.triangle(verts[f[0]], verts[f[k]], verts[f[k + 1]]) }
        }
        return m
    }
}
