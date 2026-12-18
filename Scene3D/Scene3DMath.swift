import Foundation
import simd

/// Transform math shared by renderer, exporters and animation (one convention everywhere).
public enum Scene3DMath {
    public static func vector(_ a: [Double]?, default d: SIMD3<Double>) -> SIMD3<Double> {
        guard let a, a.count >= 3, a.prefix(3).allSatisfy({ $0.isFinite }) else {
            if let a, a.count == 1, a[0].isFinite { return SIMD3(repeating: a[0]) }
            return d
        }
        return SIMD3(a[0], a[1], a[2])
    }

    /// Euler degrees → quaternion. Applied Z first, then Y, then X (SceneKit's `eulerAngles` order).
    public static func quaternion(degrees e: SIMD3<Double>) -> simd_quatd {
        let r = e * .pi / 180
        let qx = simd_quatd(angle: r.x, axis: SIMD3(1, 0, 0))
        let qy = simd_quatd(angle: r.y, axis: SIMD3(0, 1, 0))
        let qz = simd_quatd(angle: r.z, axis: SIMD3(0, 0, 1))
        return qx * qy * qz
    }

    /// Quaternion → Euler degrees in the same convention (inverse of `quaternion(degrees:)`).
    public static func eulerDegrees(_ q: simd_quatd) -> SIMD3<Double> {
        let m = simd_double3x3(q)
        // R = Rx · Ry · Rz → m[2][0] (column 2, row 0) = sin(y)
        let sy = max(-1, min(1, m[2][0]))
        let y = asin(sy)
        let x: Double, z: Double
        if abs(sy) < 0.99999 {
            x = atan2(-m[2][1], m[2][2])
            z = atan2(-m[1][0], m[0][0])
        } else {
            x = atan2(m[1][2], m[1][1])
            z = 0
        }
        return SIMD3(x, y, z) * 180 / .pi
    }

    public static func matrix(position: SIMD3<Double>, rotationDegrees: SIMD3<Double>, scale: SIMD3<Double>) -> simd_double4x4 {
        let r = simd_double3x3(quaternion(degrees: rotationDegrees))
        let s = simd_double3x3(diagonal: scale)
        let rs = r * s
        return simd_double4x4(columns: (SIMD4(rs.columns.0, 0), SIMD4(rs.columns.1, 0), SIMD4(rs.columns.2, 0), SIMD4(position, 1)))
    }

    /// Splits an affine matrix into translation, rotation, scale (for imports and exports).
    public static func decompose(_ m: simd_double4x4) -> (position: SIMD3<Double>, rotation: simd_quatd, scale: SIMD3<Double>) {
        let t = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        var c0 = SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        var c1 = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        var c2 = SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        var s = SIMD3(simd_length(c0), simd_length(c1), simd_length(c2))
        if simd_dot(simd_cross(c0, c1), c2) < 0 { s.x = -s.x }
        if s.x != 0 { c0 /= s.x }; if s.y != 0 { c1 /= s.y }; if s.z != 0 { c2 /= s.z }
        let q = simd_quatd(simd_double3x3(columns: (c0, c1, c2)))
        return (t, q, s)
    }

    public static func float(_ m: simd_double4x4) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)))
    }

    public static func double(_ m: simd_float4x4) -> simd_double4x4 {
        simd_double4x4(columns: (SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3)))
    }

    public static func quatf(_ q: simd_quatd) -> simd_quatf { simd_quatf(vector: SIMD4<Float>(q.vector)) }

    /// World matrix of an object (parents included). Cycles are cut.
    public static func worldMatrix(of id: String, in doc: Scene3DDocument, overrides: [String: simd_double4x4] = [:]) -> simd_double4x4 {
        var m = matrix_identity_double4x4
        var current: String? = id
        var visited = Set<String>()
        while let cid = current, visited.insert(cid).inserted, let o = doc.object(cid) {
            m = (overrides[cid] ?? o.localMatrix) * m
            current = o.parent
        }
        return m
    }
}
