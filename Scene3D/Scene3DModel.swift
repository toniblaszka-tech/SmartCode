import Foundation
import simd

/// SmartCode 3D scene document.
///
/// One format for everything: what the AI writes (in a `smartui` block of type `scene3d`), what the
/// 3D Studio edits, what is stored as a version and what the exporters read. Units are meters,
/// +Y is up, rotations are Euler angles in degrees (applied Z, then Y, then X – like SceneKit).
/// Real geometry only: every object is a mesh built by `Scene3DMeshBuilder` (or imported data).
public struct Scene3DDocument: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var objects: [Scene3DObject]
    public var lights: [Scene3DLight]
    public var environment: Scene3DEnvironment
    public var camera: Scene3DCamera?
    public var animations: [Scene3DAnimation]

    public init(id: String, title: String, objects: [Scene3DObject] = [], lights: [Scene3DLight] = [],
                environment: Scene3DEnvironment = Scene3DEnvironment(), camera: Scene3DCamera? = nil,
                animations: [Scene3DAnimation] = []) {
        self.id = id; self.title = title; self.objects = objects; self.lights = lights
        self.environment = environment; self.camera = camera; self.animations = animations
    }

    enum CodingKeys: String, CodingKey { case id, title, objects, lights, environment, camera, animations }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "scene"
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "3D"
        objects = try c.decodeIfPresent([Scene3DObject].self, forKey: .objects) ?? []
        lights = try c.decodeIfPresent([Scene3DLight].self, forKey: .lights) ?? []
        environment = try c.decodeIfPresent(Scene3DEnvironment.self, forKey: .environment) ?? Scene3DEnvironment()
        camera = try c.decodeIfPresent(Scene3DCamera.self, forKey: .camera)
        animations = try c.decodeIfPresent([Scene3DAnimation].self, forKey: .animations) ?? []
    }

    // MARK: Queries

    public func object(_ id: String) -> Scene3DObject? { objects.first { $0.id == id } }
    public func index(of id: String) -> Int? { objects.firstIndex { $0.id == id } }
    public func children(of id: String?) -> [Scene3DObject] { objects.filter { $0.parent == id } }

    /// The object and all of its descendants.
    public func subtree(_ id: String) -> [String] {
        var out = [id]
        var i = 0
        while i < out.count {
            out += objects.filter { $0.parent == out[i] }.map(\.id)
            i += 1
        }
        return out
    }

    /// Length of the longest animation (seconds), 0 without animations.
    public var duration: Double {
        animations.map { $0.keyframes.map(\.time).max() ?? 0 }.max() ?? 0
    }

    /// Unique id derived from `base` that is not used yet.
    public func uniqueID(_ base: String) -> String {
        let cleaned = Scene3DDocument.sanitize(base)
        var candidate = cleaned
        var n = 2
        let used = Set(objects.map(\.id) + lights.map(\.id) + animations.map(\.id))
        while used.contains(candidate) { candidate = "\(cleaned)-\(n)"; n += 1 }
        return candidate
    }

    public static func sanitize(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_/."))
        let t = String(s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }).prefix(60)
        return t.isEmpty ? "object" : String(t)
    }

    /// Compact JSON (sorted keys) – stored versions and the AI context.
    public func encoded(pretty: Bool = false) -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted] : [.sortedKeys]
        return (try? enc.encode(self)) ?? Data()
    }

    public static func decode(_ data: Data) -> Scene3DDocument? { try? JSONDecoder().decode(Scene3DDocument.self, from: data) }
}

/// Shapes the mesh builder can make. `group` has no geometry (it only carries a transform and children).
public enum Scene3DShape: String, Codable, Sendable, CaseIterable {
    case group, box, sphere, cylinder, cone, plane, torus, capsule, pyramid, tube, extrude, lathe, mesh

    public var title: String {
        switch self {
        case .group: return String(localized: "Group")
        case .box: return String(localized: "Box")
        case .sphere: return String(localized: "Sphere")
        case .cylinder: return String(localized: "Cylinder")
        case .cone: return String(localized: "Cone")
        case .plane: return String(localized: "Plane")
        case .torus: return String(localized: "Torus")
        case .capsule: return String(localized: "Capsule")
        case .pyramid: return String(localized: "Pyramid")
        case .tube: return String(localized: "Tube")
        case .extrude: return String(localized: "Extrusion")
        case .lathe: return String(localized: "Lathe")
        case .mesh: return String(localized: "Mesh")
        }
    }
}

/// One object. Flat fields so models can write it easily; nil means "default".
public struct Scene3DObject: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String?
    public var type: Scene3DShape
    public var parent: String?
    /// box/pyramid [w,h,d] · sphere [r] · cylinder/capsule [r,h] · cone [rBottom,h,rTop] · plane [w,d]
    /// torus [ring radius, pipe radius] · tube [outer r, inner r, h] · extrude [height] · lathe [segments]
    public var size: [Double]?
    public var position: [Double]?
    public var rotation: [Double]?
    public var scale: [Double]?
    // Material (PBR)
    public var color: String?
    public var metallic: Double?
    public var roughness: Double?
    public var opacity: Double?
    public var emission: String?
    public var emissionStrength: Double?
    /// Procedural texture: checker, stripes, bricks, grid, noise, wood, tiles.
    public var pattern: String?
    public var patternColor: String?
    public var patternScale: Double?
    /// Image texture stored next to the scene (imports, external generators).
    public var texture: String?
    // Geometry data
    /// Polygon outline [[x,z], …] for `extrude`, profile [[radius,y], …] for `lathe`.
    public var points: [[Double]]?
    /// Inline mesh (small AI-made meshes): vertices [[x,y,z]] and faces [[i,j,k(,l…)]].
    public var vertices: [[Double]]?
    public var faces: [[Int]]?
    /// Large meshes (imports) live in a binary file next to the scene.
    public var meshRef: String?
    // Organisation
    public var visible: Bool?
    public var layer: String?
    /// Procedural origin of a group, so it can be regenerated with new parameters.
    public var generator: String?
    public var params: [String: Scene3DValue]?

    public init(id: String, name: String? = nil, type: Scene3DShape, parent: String? = nil, size: [Double]? = nil,
                position: [Double]? = nil, rotation: [Double]? = nil, scale: [Double]? = nil, color: String? = nil,
                metallic: Double? = nil, roughness: Double? = nil, opacity: Double? = nil, emission: String? = nil,
                emissionStrength: Double? = nil) {
        self.id = id; self.name = name; self.type = type; self.parent = parent; self.size = size
        self.position = position; self.rotation = rotation; self.scale = scale; self.color = color
        self.metallic = metallic; self.roughness = roughness; self.opacity = opacity
        self.emission = emission; self.emissionStrength = emissionStrength
    }

    public var displayName: String { name ?? id }
    public var isVisible: Bool { visible ?? true }
    public var positionVector: SIMD3<Double> { Scene3DMath.vector(position, default: .zero) }
    public var rotationVector: SIMD3<Double> { Scene3DMath.vector(rotation, default: .zero) }
    public var scaleVector: SIMD3<Double> { Scene3DMath.vector(scale, default: SIMD3(1, 1, 1)) }

    public var material: Scene3DMaterial {
        Scene3DMaterial(color: Scene3DColor(hex: color) ?? Scene3DColor(r: 0.8, g: 0.8, b: 0.82),
                        metallic: min(1, max(0, metallic ?? 0)), roughness: min(1, max(0.02, roughness ?? 0.5)),
                        opacity: min(1, max(0.02, opacity ?? 1)),
                        emission: Scene3DColor(hex: emission), emissionStrength: max(0, emissionStrength ?? 1),
                        pattern: pattern.flatMap(Scene3DPattern.init(rawValue:)),
                        patternColor: Scene3DColor(hex: patternColor), patternScale: max(0.01, patternScale ?? 1), texture: texture)
    }

    /// Local transform matrix (translation · rotation · scale).
    public var localMatrix: simd_double4x4 {
        Scene3DMath.matrix(position: positionVector, rotationDegrees: rotationVector, scale: scaleVector)
    }
}

/// Numbers, strings and flags in generator parameters.
public enum Scene3DValue: Codable, Sendable, Equatable {
    case number(Double)
    case string(String)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else { self = .string(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .bool(let b): try c.encode(b)
        }
    }

    public var double: Double? {
        switch self {
        case .number(let d): return d
        case .string(let s): return Double(s)
        case .bool(let b): return b ? 1 : 0
        }
    }
    public var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let d): return d == d.rounded() ? String(Int(d)) : String(d)
        case .bool(let b): return b ? "true" : "false"
        }
    }
    public var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let d): return d != 0
        case .string(let s): return ["true", "yes", "1", "ja"].contains(s.lowercased())
        }
    }
}

public enum Scene3DPattern: String, Codable, Sendable, CaseIterable {
    case checker, stripes, bricks, grid, noise, wood, tiles
}

public struct Scene3DColor: Codable, Sendable, Equatable, Hashable {
    public var r: Double, g: Double, b: Double

    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    /// "#RRGGBB", "RRGGBB", "#RGB" or a few color names.
    public init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
        if let named = Scene3DColor.names[s] { s = named }
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xFF) / 255; g = Double((v >> 8) & 0xFF) / 255; b = Double(v & 0xFF) / 255
    }

    public var hex: String {
        String(format: "#%02X%02X%02X", Int((min(1, max(0, r)) * 255).rounded()), Int((min(1, max(0, g)) * 255).rounded()),
               Int((min(1, max(0, b)) * 255).rounded()))
    }

    static let names: [String: String] = [
        "black": "#111111", "schwarz": "#111111", "white": "#F5F5F5", "weiß": "#F5F5F5", "weiss": "#F5F5F5",
        "red": "#D7263D", "rot": "#D7263D", "green": "#2E9E5B", "grün": "#2E9E5B", "blue": "#2D6CDF", "blau": "#2D6CDF",
        "yellow": "#F2C94C", "gelb": "#F2C94C", "orange": "#F2994A", "gray": "#8E8E93", "grey": "#8E8E93", "grau": "#8E8E93",
        "silver": "#C0C0C8", "silber": "#C0C0C8", "gold": "#D4AF37", "brown": "#8B5A2B", "braun": "#8B5A2B",
        "purple": "#8E44AD", "lila": "#8E44AD", "pink": "#E91E63", "cyan": "#22C3E6", "glass": "#A8D8F0",
    ]
}

public struct Scene3DMaterial: Sendable, Equatable {
    public var color: Scene3DColor
    public var metallic: Double
    public var roughness: Double
    public var opacity: Double
    public var emission: Scene3DColor?
    public var emissionStrength: Double
    public var pattern: Scene3DPattern?
    public var patternColor: Scene3DColor?
    public var patternScale: Double
    public var texture: String?
}

public struct Scene3DLight: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case directional, point, spot, ambient }
    public var id: String
    public var kind: Kind
    public var color: String?
    /// Relative strength, 1 = normal daylight / bulb.
    public var intensity: Double?
    public var position: [Double]?
    /// Euler degrees; directional and spot lights shine along their local -Z.
    public var rotation: [Double]?
    public var castsShadow: Bool?
    public var range: Double?
    public var angle: Double?

    public init(id: String, kind: Kind, color: String? = nil, intensity: Double? = nil, position: [Double]? = nil,
                rotation: [Double]? = nil, castsShadow: Bool? = nil) {
        self.id = id; self.kind = kind; self.color = color; self.intensity = intensity
        self.position = position; self.rotation = rotation; self.castsShadow = castsShadow
    }
}

public struct Scene3DEnvironment: Codable, Sendable, Equatable {
    /// studio, day, sunset, night, space, none
    public var sky: String?
    public var background: String?
    public var intensity: Double?
    public var ground: Bool?
    public init(sky: String? = nil, background: String? = nil, intensity: Double? = nil, ground: Bool? = nil) {
        self.sky = sky; self.background = background; self.intensity = intensity; self.ground = ground
    }
}

public struct Scene3DCamera: Codable, Sendable, Equatable {
    public var position: [Double]?
    public var target: [Double]?
    public var fov: Double?
    public var orthographic: Bool?
    public init(position: [Double]? = nil, target: [Double]? = nil, fov: Double? = nil, orthographic: Bool? = nil) {
        self.position = position; self.target = target; self.fov = fov; self.orthographic = orthographic
    }
}

/// Keyframe animation of one object (or "camera") property.
public struct Scene3DAnimation: Codable, Sendable, Equatable, Identifiable {
    public enum Property: String, Codable, Sendable, CaseIterable { case position, rotation, scale }
    public enum Easing: String, Codable, Sendable { case linear, easeInOut }
    public var id: String
    public var target: String
    public var property: Property
    public var keyframes: [Scene3DKeyframe]
    public var loop: Bool?
    public var easing: Easing?

    public init(id: String, target: String, property: Property, keyframes: [Scene3DKeyframe], loop: Bool? = nil, easing: Easing? = nil) {
        self.id = id; self.target = target; self.property = property; self.keyframes = keyframes; self.loop = loop; self.easing = easing
    }
}

public struct Scene3DKeyframe: Codable, Sendable, Equatable {
    public var time: Double
    public var value: [Double]
    public init(time: Double, value: [Double]) { self.time = time; self.value = value }
}
