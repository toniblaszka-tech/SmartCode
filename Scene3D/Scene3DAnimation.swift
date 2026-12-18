import Foundation
import simd

/// Evaluates keyframe animations at a point in time. Used by the viewport (playback, scrubbing),
/// the MP4 export and the glTF/USD exporters, so all show the same motion.
public enum Scene3DAnimator {
    public struct Pose: Sendable, Equatable {
        public var position: SIMD3<Double>
        public var rotation: SIMD3<Double>
        public var scale: SIMD3<Double>
        public init(position: SIMD3<Double>, rotation: SIMD3<Double>, scale: SIMD3<Double>) {
            self.position = position; self.rotation = rotation; self.scale = scale
        }
    }

    /// Local pose of `target` (object id or "camera") at time `t`, starting from `base`.
    public static func pose(of target: String, base: Pose, at t: Double, in doc: Scene3DDocument) -> Pose {
        var p = base
        for a in doc.animations where a.target == target {
            guard let v = value(a, at: t) else { continue }
            switch a.property {
            case .position: p.position = v
            case .rotation: p.rotation = v
            case .scale: p.scale = v
            }
        }
        return p
    }

    public static func basePose(_ o: Scene3DObject) -> Pose {
        Pose(position: o.positionVector, rotation: o.rotationVector, scale: o.scaleVector)
    }

    /// Local matrices of all animated objects at time t (others keep their static transform).
    public static func overrides(at t: Double, in doc: Scene3DDocument) -> [String: simd_double4x4] {
        var out: [String: simd_double4x4] = [:]
        for target in Set(doc.animations.map(\.target)) {
            guard let o = doc.object(target) else { continue }
            let p = pose(of: target, base: basePose(o), at: t, in: doc)
            out[target] = Scene3DMath.matrix(position: p.position, rotationDegrees: p.rotation, scale: p.scale)
        }
        return out
    }

    /// Interpolated value of one animation, nil when it has no usable keyframes.
    public static func value(_ a: Scene3DAnimation, at time: Double) -> SIMD3<Double>? {
        let keys = a.keyframes.filter { $0.time.isFinite && $0.value.count >= 3 }.sorted { $0.time < $1.time }
        guard let first = keys.first, let last = keys.last else { return nil }
        var t = time
        let span = last.time - first.time
        if a.loop ?? false, span > 0 { t = first.time + (t - first.time).truncatingRemainder(dividingBy: span); if t < first.time { t += span } }
        if t <= first.time { return vec(first.value) }
        if t >= last.time { return vec(last.value) }
        guard let i = keys.firstIndex(where: { $0.time > t }), i > 0 else { return vec(last.value) }
        let k0 = keys[i - 1], k1 = keys[i]
        var f = (t - k0.time) / max(1e-9, k1.time - k0.time)
        if a.easing == .easeInOut { f = f * f * (3 - 2 * f) }
        return vec(k0.value) + (vec(k1.value) - vec(k0.value)) * f
    }

    static func vec(_ v: [Double]) -> SIMD3<Double> { SIMD3(v[0], v[1], v[2]) }

    /// Times at which exporters sample an animation (keyframes plus regular steps for eased curves).
    public static func sampleTimes(_ a: Scene3DAnimation, fps: Double = 24) -> [Double] {
        let keys = a.keyframes.map(\.time).filter { $0.isFinite }.sorted()
        guard let first = keys.first, let last = keys.last else { return [] }
        if a.easing != .easeInOut && a.property != .rotation { return Array(Set(keys)).sorted() }
        var out: [Double] = []
        var t = first
        while t < last { out.append(t); t += 1 / fps }
        out.append(last)
        return out
    }

    // MARK: Building blocks the AI and the Studio use

    /// Endless rotation about one axis (fans, wheels, planets).
    public static func spin(id: String, target: String, axis: SIMD3<Double>, period: Double, base: SIMD3<Double> = .zero) -> Scene3DAnimation {
        let p = max(0.1, period)
        let end = base + axis * 360
        return Scene3DAnimation(id: id, target: target, property: .rotation,
                                keyframes: [Scene3DKeyframe(time: 0, value: [base.x, base.y, base.z]),
                                            Scene3DKeyframe(time: p, value: [end.x, end.y, end.z])],
                                loop: true, easing: .linear)
    }
}
