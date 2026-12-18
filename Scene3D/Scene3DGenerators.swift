import Foundation
import simd

/// Procedural generators: complete, editable scenes from a few parameters, made on the iPhone
/// without any paid 3D service. The result is ordinary objects (boxes, cylinders, extrusions …)
/// grouped under one parent that remembers its generator and parameters, so the AI can change
/// e.g. "floors" later without rebuilding the whole scene.
public enum Scene3DGenerators {
    public enum Kind: String, CaseIterable, Sendable {
        case house, datacenter, car, gamingPC = "gamingpc", city, solarSystem = "solarsystem", tree

        public var title: String {
            switch self {
            case .house: return String(localized: "House")
            case .datacenter: return String(localized: "Data center")
            case .car: return String(localized: "Car")
            case .gamingPC: return String(localized: "Gaming PC")
            case .city: return String(localized: "City")
            case .solarSystem: return String(localized: "Solar system")
            case .tree: return String(localized: "Tree")
            }
        }
        public var symbol: String {
            switch self {
            case .house: return "house"
            case .datacenter: return "server.rack"
            case .car: return "car"
            case .gamingPC: return "pc"
            case .city: return "building.2"
            case .solarSystem: return "sun.max"
            case .tree: return "tree"
            }
        }
    }

    public static func kind(_ name: String?) -> Kind? {
        guard let n = name?.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "") else { return nil }
        let aliases: [String: Kind] = [
            "building": .house, "home": .house, "villa": .house, "familyhouse": .house, "einfamilienhaus": .house, "haus": .house,
            "serverroom": .datacenter, "rechenzentrum": .datacenter, "aidatacenter": .datacenter, "serverfarm": .datacenter,
            "vehicle": .car, "auto": .car, "sportscar": .car, "pc": .gamingPC, "computer": .gamingPC, "gamingcomputer": .gamingPC,
            "town": .city, "stadt": .city, "planets": .solarSystem, "sonnensystem": .solarSystem, "baum": .tree,
        ]
        return Kind(rawValue: n) ?? aliases[n]
    }

    /// Reads typed parameters with defaults and limits.
    struct Params {
        let raw: [String: Scene3DValue]
        func number(_ key: String, _ d: Double, _ lo: Double, _ hi: Double) -> Double {
            guard let v = raw[key]?.double, v.isFinite else { return d }
            return max(lo, min(hi, v))
        }
        func int(_ key: String, _ d: Int, _ lo: Int, _ hi: Int) -> Int { Int(number(key, Double(d), Double(lo), Double(hi)).rounded()) }
        func string(_ key: String, _ d: String) -> String { raw[key]?.string ?? d }
        func bool(_ key: String, _ d: Bool) -> Bool { raw[key]?.bool ?? d }
        func color(_ key: String, _ d: String) -> String { Scene3DColor(hex: raw[key]?.string)?.hex ?? d }
    }

    /// Collects the parts of one generated model.
    struct Builder {
        let root: String
        var objects: [Scene3DObject] = []
        var animations: [Scene3DAnimation] = []

        @discardableResult
        mutating func add(_ part: String, _ type: Scene3DShape, _ size: [Double], at p: [Double], rot: [Double]? = nil,
                          color: String = "#CCCCCC", metallic: Double? = nil, roughness: Double? = nil, opacity: Double? = nil,
                          emission: String? = nil, glow: Double? = nil, parent: String? = nil, name: String? = nil,
                          points: [[Double]]? = nil, pattern: String? = nil, patternColor: String? = nil, patternScale: Double? = nil,
                          scale: [Double]? = nil, layer: String? = nil) -> String {
            let id = root + "/" + part
            var o = Scene3DObject(id: id, name: name, type: type, parent: parent.map { root + "/" + $0 } ?? root, size: size.isEmpty ? nil : size,
                                  position: p, rotation: rot, scale: scale, color: color, metallic: metallic, roughness: roughness,
                                  opacity: opacity, emission: emission, emissionStrength: glow)
            o.points = points
            o.pattern = pattern
            o.patternColor = patternColor
            o.patternScale = patternScale
            o.layer = layer
            objects.append(o)
            return id
        }

        mutating func group(_ part: String, at p: [Double], rot: [Double]? = nil, parent: String? = nil, name: String? = nil, layer: String? = nil) -> String {
            add(part, .group, [], at: p, rot: rot, parent: parent, name: name, layer: layer)
        }

        mutating func spin(_ target: String, axis: SIMD3<Double>, period: Double) {
            animations.append(Scene3DAnimator.spin(id: "spin-" + target, target: target, axis: axis, period: period))
        }
    }

    /// Adds a generated model as a group `id` to the document.
    public static func generate(_ kind: Kind, id: String, name: String?, parent: String?, position: [Double]?, rotation: [Double]?,
                                scale: [Double]?, params: [String: Scene3DValue], into doc: inout Scene3DDocument) {
        var group = Scene3DObject(id: id, name: name ?? kind.title, type: .group, parent: parent, position: position, rotation: rotation, scale: scale)
        group.generator = kind.rawValue
        group.params = params
        var b = Builder(root: id)
        let p = Params(raw: params)
        switch kind {
        case .house: house(&b, p)
        case .datacenter: datacenter(&b, p)
        case .car: car(&b, p)
        case .gamingPC: gamingPC(&b, p)
        case .city: city(&b, p)
        case .solarSystem: solarSystem(&b, p)
        case .tree: tree(&b, at: [0, 0, 0], height: p.number("height", 5, 1, 40), parent: nil, part: "tree")
        }
        doc.objects.append(group)
        doc.objects += b.objects
        doc.animations += b.animations
        if kind == .solarSystem, doc.environment.sky == nil { doc.environment.sky = "space" }
        if kind == .solarSystem, !doc.lights.contains(where: { $0.kind == .point }) {
            doc.lights.append(Scene3DLight(id: id + "-sunlight", kind: .point, color: "#FFF1D0", intensity: 4, position: position ?? [0, 0, 0], castsShadow: false))
        }
    }

    /// Rebuilds a generated group with changed parameters (same id, transform and parent).
    @discardableResult
    public static func regenerate(id: String, params: [String: Scene3DValue], in doc: inout Scene3DDocument) -> Bool {
        guard let g = doc.object(id), let kind = kind(g.generator) else { return false }
        var merged = g.params ?? [:]
        for (k, v) in params { merged[k] = v }
        let ids = Set(doc.subtree(id))
        doc.objects.removeAll { ids.contains($0.id) }
        doc.animations.removeAll { ids.contains($0.target) }
        generate(kind, id: id, name: g.name, parent: g.parent, position: g.position, rotation: g.rotation, scale: g.scale, params: merged, into: &doc)
        return true
    }

    // MARK: House

    static func house(_ b: inout Builder, _ p: Params) {
        let floors = p.int("floors", 2, 1, 40)
        let w = p.number("width", 10, 4, 60), d = p.number("depth", 8, 4, 60), fh = p.number("floorHeight", 3, 2.4, 6)
        let style = p.string("style", "modern").lowercased()
        let modern = !style.contains("class") && !style.contains("trad")
        let roof = p.string("roof", modern ? "flat" : "gable").lowercased()
        let wall = p.color("wallColor", p.color("color", modern ? "#EEEDEA" : "#E9DCC7"))
        let roofColor = p.color("roofColor", modern ? "#3A3D42" : "#7A3B2E")
        let frame = p.color("frameColor", modern ? "#2B2D31" : "#F4F1EA")
        let glass = "#9CC3E0"
        let t = 0.25
        let base = 0.3
        b.add("foundation", .box, [w + 0.4, base, d + 0.4], at: [0, base / 2, 0], color: "#8F8F8C", roughness: 0.9, name: String(localized: "Foundation"))
        let perFront = max(1, p.int("windows", Int((w / (modern ? 3.2 : 2.6)).rounded()), 1, 20))
        let perSide = max(1, Int((d / 3.2).rounded()))
        for f in 0..<floors {
            let y0 = base + Double(f) * fh
            let g = b.group("floor-\(f + 1)", at: [0, y0, 0], name: String(localized: "Floor \(f + 1)"), layer: String(localized: "Floors"))
            let part = "floor-\(f + 1)"
            b.add("\(part)/slab", .box, [w, 0.2, d], at: [0, 0.1, 0], color: "#BDB8AE", roughness: 0.8, parent: part, name: String(localized: "Slab"))
            b.add("\(part)/wall-front", .box, [w, fh, t], at: [0, fh / 2, d / 2 - t / 2], color: wall, roughness: 0.85, parent: part, name: String(localized: "Front wall"))
            b.add("\(part)/wall-back", .box, [w, fh, t], at: [0, fh / 2, -d / 2 + t / 2], color: wall, roughness: 0.85, parent: part, name: String(localized: "Back wall"))
            b.add("\(part)/wall-left", .box, [t, fh, d - 2 * t], at: [-w / 2 + t / 2, fh / 2, 0], color: wall, roughness: 0.85, parent: part, name: String(localized: "Left wall"))
            b.add("\(part)/wall-right", .box, [t, fh, d - 2 * t], at: [w / 2 - t / 2, fh / 2, 0], color: wall, roughness: 0.85, parent: part, name: String(localized: "Right wall"))
            let ww = modern ? min(2.4, w / Double(perFront) * 0.7) : 1.2, wh = modern ? fh * 0.62 : 1.4
            for i in 0..<perFront {
                let x = -w / 2 + w / Double(perFront) * (Double(i) + 0.5)
                if f == 0 && i == perFront / 2 {
                    b.add("\(part)/door", .box, [1.1, 2.2, 0.08], at: [x, 1.1, d / 2 + 0.01], color: modern ? "#2B2D31" : "#6B4226", roughness: 0.6,
                          parent: part, name: String(localized: "Front door"))
                    continue
                }
                for (side, z) in [("front", d / 2 + 0.02), ("back", -d / 2 - 0.02)] {
                    b.add("\(part)/window-\(side)-\(i + 1)", .box, [ww, wh, 0.06], at: [x, fh * 0.55, z], color: glass, metallic: 0.2, roughness: 0.05,
                          opacity: 0.55, parent: part, name: String(localized: "Window"), layer: String(localized: "Windows"))
                    b.add("\(part)/frame-\(side)-\(i + 1)", .box, [ww + 0.12, 0.08, 0.1], at: [x, fh * 0.55 - wh / 2 - 0.04, z], color: frame,
                          parent: part, name: String(localized: "Window sill"), layer: String(localized: "Windows"))
                }
            }
            for i in 0..<perSide {
                let z = -d / 2 + d / Double(perSide) * (Double(i) + 0.5)
                for (side, x) in [("left", -w / 2 - 0.02), ("right", w / 2 + 0.02)] {
                    b.add("\(part)/window-\(side)-\(i + 1)", .box, [0.06, modern ? fh * 0.55 : 1.4, modern ? 1.8 : 1.1], at: [x, fh * 0.55, z],
                          color: glass, metallic: 0.2, roughness: 0.05, opacity: 0.55, parent: part, name: String(localized: "Window"), layer: String(localized: "Windows"))
                }
            }
            _ = g
        }
        let top = base + Double(floors) * fh
        if roof.contains("gable") || roof.contains("sattel") || roof.contains("pitch") {
            let rh = p.number("roofHeight", w * 0.32, 1, 20)
            let half = w / 2 + 0.4
            let slope = (half * half + rh * rh).squareRoot()
            let angle = atan(rh / half) * 180 / .pi
            b.add("roof-left", .box, [slope + 0.2, 0.18, d + 0.8], at: [-half / 2, top + rh / 2, 0], rot: [0, 0, angle], color: roofColor,
                  roughness: 0.75, name: String(localized: "Roof"), pattern: "tiles", patternColor: "#5E2B21", patternScale: 4, layer: String(localized: "Roof"))
            b.add("roof-right", .box, [slope + 0.2, 0.18, d + 0.8], at: [half / 2, top + rh / 2, 0], rot: [0, 0, -angle], color: roofColor,
                  roughness: 0.75, name: String(localized: "Roof"), pattern: "tiles", patternColor: "#5E2B21", patternScale: 4, layer: String(localized: "Roof"))
            let tri: [[Double]] = [[-w / 2, 0], [w / 2, 0], [0, rh]]
            for (side, z) in [("front", d / 2 - t / 2), ("back", -d / 2 + t / 2)] {
                b.add("gable-\(side)", .extrude, [t], at: [0, top, z], rot: [-90, 0, 0], color: wall, roughness: 0.85,
                      name: String(localized: "Gable"), points: tri, layer: String(localized: "Roof"))
            }
            b.add("chimney", .box, [0.6, rh * 0.8 + 0.8, 0.6], at: [w * 0.25, top + rh * 0.55, -d * 0.2], color: "#7D5A50", roughness: 0.9,
                  name: String(localized: "Chimney"), layer: String(localized: "Roof"))
        } else {
            b.add("roof", .box, [w + 0.6, 0.3, d + 0.6], at: [0, top + 0.15, 0], color: roofColor, roughness: 0.7, name: String(localized: "Roof"), layer: String(localized: "Roof"))
        }
        if p.bool("garage", false) {
            b.add("garage", .box, [4, 2.8, 6], at: [w / 2 + 2.3, base + 1.4, d / 2 - 3], color: wall, roughness: 0.85, name: String(localized: "Garage"))
            b.add("garage-door", .box, [0.06, 2.3, 2.6], at: [w / 2 + 4.33, base + 1.15, d / 2 - 3], color: "#4A4D52", metallic: 0.5, roughness: 0.4,
                  name: String(localized: "Garage door"))
        }
        if p.bool("lawn", true) {
            b.add("lawn", .plane, [w * 3, d * 3], at: [0, 0.001, 0], color: "#5E8F4E", roughness: 1, name: String(localized: "Lawn"),
                  pattern: "noise", patternColor: "#4F7C41", patternScale: 6, layer: String(localized: "Garden"))
            for (i, pos) in [[-w * 0.9, 0, d * 0.8], [w * 0.95, 0, -d * 0.7], [-w * 1.1, 0, -d * 0.9]].enumerated() {
                tree(&b, at: pos, height: 4.5 + Double(i), parent: nil, part: "tree-\(i + 1)")
            }
        }
    }

    // MARK: Tree

    static func tree(_ b: inout Builder, at pos: [Double], height h: Double, parent: String?, part: String) {
        let g = b.group(part, at: pos, parent: parent, name: String(localized: "Tree"), layer: String(localized: "Garden"))
        _ = g
        b.add("\(part)/trunk", .cylinder, [h * 0.06, h * 0.45], at: [0, h * 0.225, 0], color: "#6B4A32", roughness: 0.95, parent: part, name: String(localized: "Trunk"))
        b.add("\(part)/crown", .sphere, [h * 0.3], at: [0, h * 0.62, 0], color: "#3F7D3A", roughness: 0.9, parent: part, name: String(localized: "Crown"),
              pattern: "noise", patternColor: "#2F6A2C", patternScale: 3)
        b.add("\(part)/crown-top", .sphere, [h * 0.2], at: [h * 0.05, h * 0.85, 0], color: "#4A8C43", roughness: 0.9, parent: part, name: String(localized: "Crown"))
    }

    // MARK: Data center

    static func datacenter(_ b: inout Builder, _ p: Params) {
        let rows = p.int("rows", 4, 1, 24), racks = p.int("racksPerRow", 8, 1, 40)
        let rh = p.number("rackHeight", 2.2, 1, 3)
        let fans = p.bool("fans", true), animate = p.bool("animateFans", p.bool("animate", true))
        let ledColor = p.color("ledColor", "#38F5A8")
        let rackW = 0.6, rackD = 1.2, aisle = 1.4
        let lengthX = Double(racks) * rackW + 4, lengthZ = Double(rows) * (rackD + aisle) + 4
        b.add("floor", .plane, [lengthX + 4, lengthZ + 4], at: [0, 0, 0], color: "#C9CCD1", metallic: 0.1, roughness: 0.6,
              name: String(localized: "Raised floor"), pattern: "tiles", patternColor: "#AEB2B8", patternScale: (lengthX + 4) / 0.6)
        for (side, z) in [("back", -(lengthZ + 4) / 2), ("front", (lengthZ + 4) / 2)] {
            b.add("wall-\(side)", .box, [lengthX + 4, 4, 0.3], at: [0, 2, z], color: "#E4E6EA", roughness: 0.9, name: String(localized: "Wall"),
                  layer: String(localized: "Building"))
        }
        for r in 0..<rows {
            let z = -lengthZ / 2 + 2 + Double(r) * (rackD + aisle) + rackD / 2
            let rowPart = "row-\(r + 1)"
            _ = b.group(rowPart, at: [0, 0, z], name: String(localized: "Rack row \(r + 1)"), layer: String(localized: "Racks"))
            for k in 0..<racks {
                let x = -Double(racks) * rackW / 2 + rackW * (Double(k) + 0.5)
                let rack = "\(rowPart)/rack-\(k + 1)"
                _ = b.group(rack, at: [x, 0, 0], parent: rowPart, name: String(localized: "Rack \(r + 1)-\(k + 1)"))
                b.add("\(rack)/cabinet", .box, [rackW * 0.96, rh, rackD], at: [0, rh / 2, 0], color: "#23272E", metallic: 0.6, roughness: 0.35,
                      parent: rack, name: String(localized: "Cabinet"), pattern: "grid", patternColor: "#15181D", patternScale: 10)
                let face = r % 2 == 0 ? rackD / 2 + 0.005 : -rackD / 2 - 0.005
                for u in 0..<4 {
                    b.add("\(rack)/led-\(u + 1)", .box, [rackW * 0.7, 0.02, 0.01], at: [0, 0.4 + Double(u) * (rh - 0.6) / 3, face],
                          color: ledColor, emission: ledColor, glow: 2.5, parent: rack, name: String(localized: "Status LED"), layer: String(localized: "LEDs"))
                }
                if fans {
                    let fan = "\(rack)/fan"
                    _ = b.group(fan, at: [0, rh + 0.06, 0], parent: rack, name: String(localized: "Fan"), layer: String(localized: "Fans"))
                    b.add("\(fan)/housing", .torus, [0.2, 0.025], at: [0, 0, 0], color: "#3A3F47", metallic: 0.7, roughness: 0.3, parent: fan,
                          name: String(localized: "Fan housing"))
                    let rotor = "\(fan)/rotor"
                    _ = b.group(rotor, at: [0, 0, 0], parent: fan, name: String(localized: "Rotor"))
                    for blade in 0..<5 {
                        b.add("\(rotor)/blade-\(blade + 1)", .box, [0.17, 0.01, 0.05], at: [0, 0, 0], rot: [12, Double(blade) * 72, 0],
                              color: "#8A9099", metallic: 0.5, roughness: 0.4, parent: rotor, name: String(localized: "Blade"))
                    }
                    if animate { b.spin(b.root + "/" + rotor, axis: SIMD3(0, 1, 0), period: 0.6) }
                }
            }
            b.add("\(rowPart)/cable-tray", .box, [Double(racks) * rackW, 0.08, 0.4], at: [0, rh + 0.6, 0], color: "#9AA1AA", metallic: 0.8,
                  roughness: 0.35, parent: rowPart, name: String(localized: "Cable tray"), layer: String(localized: "Cabling"))
        }
        for (side, x) in [("left", -lengthX / 2 - 0.5), ("right", lengthX / 2 + 0.5)] {
            b.add("cooling-\(side)", .box, [1.2, 2.2, 2.5], at: [x, 1.1, 0], color: "#DADDE2", metallic: 0.3, roughness: 0.5,
                  name: String(localized: "Cooling unit"), pattern: "stripes", patternColor: "#B9BEC5", patternScale: 12, layer: String(localized: "Cooling"))
        }
    }

    // MARK: Car

    static func car(_ b: inout Builder, _ p: Params) {
        let style = p.string("style", "sedan").lowercased()
        let paint = p.color("color", "#B3122E")
        let animate = p.bool("animate", false)
        let width = style.contains("suv") ? 1.95 : 1.85
        let profile: [[Double]]
        let glassProfile: [[Double]]
        let wheelR: Double
        if style.contains("sport") || style.contains("futur") {
            profile = [[-2.25, 0.22], [2.3, 0.22], [2.4, 0.5], [1.5, 0.72], [0.45, 1.1], [-0.9, 1.12], [-1.9, 0.82], [-2.3, 0.75]]
            glassProfile = [[0.42, 1.04], [-0.88, 1.06], [-1.6, 0.84], [1.25, 0.76]]
            wheelR = 0.36
        } else if style.contains("suv") {
            profile = [[-2.3, 0.35], [2.3, 0.35], [2.35, 0.95], [1.6, 1.1], [1.0, 1.75], [-2.1, 1.78], [-2.3, 1.2]]
            glassProfile = [[0.98, 1.68], [-1.95, 1.7], [-2.05, 1.22], [1.45, 1.12]]
            wheelR = 0.42
        } else {
            profile = [[-2.25, 0.25], [2.25, 0.25], [2.3, 0.7], [1.3, 0.86], [0.6, 1.36], [-1.0, 1.38], [-1.85, 0.95], [-2.3, 0.86]]
            glassProfile = [[0.58, 1.28], [-0.98, 1.3], [-1.65, 0.96], [1.15, 0.9]]
            wheelR = 0.36
        }
        b.add("body", .extrude, [width], at: [0, 0, 0], rot: [-90, 0, 0], color: paint, metallic: 0.7, roughness: 0.22,
              name: String(localized: "Body"), points: profile, layer: String(localized: "Body"))
        // Side windows: thin glass extrusions just outside the body on both sides.
        for (side, z) in [("left", -width / 2 - 0.006), ("right", width / 2 + 0.006)] {
            b.add("window-\(side)", .extrude, [0.01], at: [0, 0, z], rot: [-90, 0, 0], color: "#16202B", metallic: 0.4, roughness: 0.05,
                  opacity: 0.85, name: String(localized: "Side window"), points: glassProfile, layer: String(localized: "Glass"))
        }
        // Windshield on the front slope of the cabin.
        let a = glassProfile[3], c = glassProfile[0]
        let len = ((a[0] - c[0]) * (a[0] - c[0]) + (a[1] - c[1]) * (a[1] - c[1])).squareRoot()
        let tilt = atan2(c[1] - a[1], a[0] - c[0]) * 180 / .pi
        b.add("windshield", .box, [len, 0.02, width * 0.9], at: [(a[0] + c[0]) / 2 + 0.03, (a[1] + c[1]) / 2 + 0.03, 0], rot: [0, 0, -tilt],
              color: "#16202B", metallic: 0.4, roughness: 0.05, opacity: 0.85, name: String(localized: "Windshield"), layer: String(localized: "Glass"))
        let wx = 1.42, wz = width / 2 - 0.1
        for (i, pos) in [[wx, wheelR, wz], [wx, wheelR, -wz], [-wx, wheelR, wz], [-wx, wheelR, -wz]].enumerated() {
            let wheel = "wheel-\(i + 1)"
            _ = b.group(wheel, at: pos, name: String(localized: "Wheel \(i + 1)"), layer: String(localized: "Wheels"))
            b.add("\(wheel)/tire", .cylinder, [wheelR, 0.25], at: [0, 0, 0], rot: [90, 0, 0], color: "#151515", roughness: 0.95,
                  parent: wheel, name: String(localized: "Tire"))
            b.add("\(wheel)/rim", .cylinder, [wheelR * 0.66, 0.26], at: [0, 0, 0], rot: [90, 0, 0], color: "#C9CDD2", metallic: 1, roughness: 0.25,
                  parent: wheel, name: String(localized: "Rim"))
            for s in 0..<5 {
                b.add("\(wheel)/spoke-\(s + 1)", .box, [wheelR * 1.2, 0.05, 0.27], at: [0, 0, 0], rot: [0, 0, Double(s) * 36],
                      color: "#9EA4AB", metallic: 1, roughness: 0.3, parent: wheel, name: String(localized: "Spoke"))
            }
            if animate { b.spin(b.root + "/" + wheel, axis: SIMD3(0, 0, -1), period: 0.5) }
        }
        let front = profile.map { $0[0] }.max() ?? 2.3, back = profile.map { $0[0] }.min() ?? -2.3
        let lightY = style.contains("suv") ? 0.85 : 0.6
        for (side, z) in [("left", -width * 0.32), ("right", width * 0.32)] {
            b.add("headlight-\(side)", .box, [0.05, 0.1, 0.38], at: [front - 0.06, lightY, z], color: "#FFFFFF", emission: "#FFFFFF", glow: 3,
                  name: String(localized: "Headlight"), layer: String(localized: "Lights"))
            b.add("taillight-\(side)", .box, [0.05, 0.08, 0.42], at: [back + 0.03, lightY + 0.12, z], color: "#B00000", emission: "#FF1A1A", glow: 2.5,
                  name: String(localized: "Tail light"), layer: String(localized: "Lights"))
        }
    }

    // MARK: Gaming PC

    static func gamingPC(_ b: inout Builder, _ p: Params) {
        let caseColor = p.color("color", "#18191C"), rgb = p.color("rgb", "#7B61FF")
        let exploded = p.bool("exploded", false), animateExplode = p.bool("animateExplode", p.bool("animate", false))
        let w = 0.23, h = 0.48, d = 0.47
        func part(_ name: String, _ type: Scene3DShape, _ size: [Double], _ pos: [Double], dir: [Double], rot: [Double]? = nil, color: String,
                  metallic: Double? = nil, roughness: Double? = nil, opacity: Double? = nil, emission: String? = nil, glow: Double? = nil,
                  title: String, layer: String) {
            let spread = exploded ? 0.22 : 0
            let at = [pos[0] + dir[0] * spread, pos[1] + dir[1] * spread, pos[2] + dir[2] * spread]
            let id = b.add(name, type, size, at: at, rot: rot, color: color, metallic: metallic, roughness: roughness, opacity: opacity,
                           emission: emission, glow: glow, name: title, layer: layer)
            if animateExplode, dir != [0, 0, 0] {
                let out = [pos[0] + dir[0] * 0.22, pos[1] + dir[1] * 0.22, pos[2] + dir[2] * 0.22]
                b.animations.append(Scene3DAnimation(id: "explode-" + name, target: id, property: .position,
                                                     keyframes: [Scene3DKeyframe(time: 0, value: pos), Scene3DKeyframe(time: 1.5, value: out),
                                                                 Scene3DKeyframe(time: 3, value: out), Scene3DKeyframe(time: 4.5, value: pos)],
                                                     loop: true, easing: .easeInOut))
            }
        }
        let caseL = String(localized: "Case"), board = String(localized: "Mainboard")
        part("case-bottom", .box, [w, 0.01, d], [0, 0.005, 0], dir: [0, -1, 0], color: caseColor, metallic: 0.6, roughness: 0.35, title: caseL, layer: caseL)
        part("case-top", .box, [w, 0.01, d], [0, h - 0.005, 0], dir: [0, 1, 0], color: caseColor, metallic: 0.6, roughness: 0.35, title: caseL, layer: caseL)
        part("case-back", .box, [w, h, 0.01], [0, h / 2, -d / 2], dir: [0, 0, -1], color: caseColor, metallic: 0.6, roughness: 0.35, title: caseL, layer: caseL)
        part("case-front", .box, [w, h, 0.012], [0, h / 2, d / 2], dir: [0, 0, 1], color: caseColor, metallic: 0.4, roughness: 0.5, title: caseL, layer: caseL)
        part("case-side", .box, [0.01, h, d], [w / 2, h / 2, 0], dir: [1, 0, 0], color: caseColor, metallic: 0.6, roughness: 0.35, title: caseL, layer: caseL)
        part("glass-panel", .box, [0.006, h, d], [-w / 2, h / 2, 0], dir: [-1.6, 0, 0], color: "#AFC8DA", metallic: 0.1, roughness: 0.02,
             opacity: 0.18, title: String(localized: "Tempered glass"), layer: caseL)
        part("mainboard", .box, [0.008, 0.3, 0.3], [w / 2 - 0.02, h * 0.6, -0.03], dir: [0.4, 0, 0], color: "#14281F", roughness: 0.6, title: board, layer: board)
        part("cpu", .box, [0.01, 0.045, 0.045], [w / 2 - 0.028, h * 0.68, -0.05], dir: [0.2, 0.3, 0], color: "#B8BCC2", metallic: 0.9, roughness: 0.3,
             title: "CPU", layer: board)
        part("cooler", .box, [0.1, 0.12, 0.05], [w / 2 - 0.085, h * 0.68, -0.05], dir: [-0.3, 0.6, 0], color: "#9AA0A8", metallic: 0.9, roughness: 0.25,
             title: String(localized: "CPU cooler"), layer: board)
        part("cooler-fan", .torus, [0.05, 0.008], [w / 2 - 0.085, h * 0.68, -0.022], dir: [-0.3, 0.6, 0.3], rot: [90, 0, 0], color: rgb, emission: rgb,
             glow: 2, title: String(localized: "Cooler fan"), layer: board)
        for i in 0..<4 {
            part("ram-\(i + 1)", .box, [0.008, 0.035, 0.13], [w / 2 - 0.03 - Double(i) * 0.012, h * 0.68, 0.06], dir: [-0.2, 0.9, 0.2],
                 color: "#202226", metallic: 0.5, roughness: 0.4, title: "RAM", layer: "RAM")
            part("ram-rgb-\(i + 1)", .box, [0.009, 0.006, 0.13], [w / 2 - 0.03 - Double(i) * 0.012, h * 0.68 + 0.02, 0.06], dir: [-0.2, 0.9, 0.2],
                 color: rgb, emission: rgb, glow: 2.5, title: "RAM RGB", layer: "RAM")
        }
        part("gpu", .box, [0.13, 0.05, 0.3], [w / 2 - 0.085, h * 0.36, 0.0], dir: [-1, -0.2, 0], color: "#2A2C31", metallic: 0.7, roughness: 0.3,
             title: String(localized: "Graphics card"), layer: "GPU")
        for f in 0..<3 {
            part("gpu-fan-\(f + 1)", .torus, [0.038, 0.006], [w / 2 - 0.085, h * 0.36 - 0.027, -0.095 + Double(f) * 0.095], dir: [-1, -0.5, 0],
                 color: rgb, emission: rgb, glow: 1.6, title: String(localized: "GPU fan"), layer: "GPU")
        }
        part("psu", .box, [0.15, 0.085, 0.16], [0, 0.05, -0.13], dir: [0, -1, -0.4], color: "#1E1F22", metallic: 0.5, roughness: 0.45,
             title: String(localized: "Power supply"), layer: String(localized: "Power"))
        part("ssd", .box, [0.004, 0.022, 0.08], [w / 2 - 0.026, h * 0.5, 0.06], dir: [0.6, 0.2, 0.4], color: "#0E0E10", roughness: 0.4,
             title: "SSD", layer: board)
        for f in 0..<3 {
            let y = 0.11 + Double(f) * 0.13
            part("front-fan-\(f + 1)", .torus, [0.055, 0.008], [0, y, d / 2 - 0.03], dir: [0, 0, 1.4], rot: [90, 0, 0], color: rgb, emission: rgb,
                 glow: 2, title: String(localized: "Case fan"), layer: String(localized: "Fans"))
        }
    }

    // MARK: City

    static func city(_ b: inout Builder, _ p: Params) {
        let bx = p.int("blocksX", 5, 1, 14), bz = p.int("blocksZ", 5, 1, 14)
        let maxFloors = p.int("maxFloors", 24, 2, 120)
        var rng = SplitMix(seed: UInt64(p.int("seed", 7, 0, 1_000_000)))
        let block = 30.0, road = 10.0
        let total = Double(max(bx, bz)) * (block + road) + road
        b.add("ground", .plane, [total + 40, total + 40], at: [0, 0, 0], color: "#3B3E44", roughness: 0.95, name: String(localized: "Streets"),
              layer: String(localized: "Ground"))
        let palette = ["#D9D4CB", "#B8C4CF", "#8E9AA6", "#C9B79C", "#E8E4DC", "#6F7F8F", "#A9B5A2"]
        for i in 0..<bx {
            for k in 0..<bz {
                let cx = (Double(i) - Double(bx - 1) / 2) * (block + road), cz = (Double(k) - Double(bz - 1) / 2) * (block + road)
                let part = "block-\(i + 1)-\(k + 1)"
                _ = b.group(part, at: [cx, 0, cz], name: String(localized: "Block \(i + 1)-\(k + 1)"), layer: String(localized: "Blocks"))
                b.add("\(part)/sidewalk", .box, [block, 0.2, block], at: [0, 0.1, 0], color: "#A7A9AD", roughness: 0.9, parent: part, name: String(localized: "Sidewalk"))
                if rng.next() < 0.14 {
                    b.add("\(part)/park", .plane, [block - 2, block - 2], at: [0, 0.21, 0], color: "#5C8E4F", roughness: 1, parent: part, name: String(localized: "Park"),
                          pattern: "noise", patternColor: "#4C7B41", patternScale: 8)
                    for t in 0..<6 {
                        tree(&b, at: [rng.range(-12, 12), 0.2, rng.range(-12, 12)], height: rng.range(4, 8), parent: part, part: "\(part)/tree-\(t + 1)")
                    }
                    continue
                }
                for q in 0..<4 {
                    let ox = (q % 2 == 0 ? -1.0 : 1.0) * block / 4, oz = (q < 2 ? -1.0 : 1.0) * block / 4
                    let centerBias = 1 - min(1, (abs(cx) + abs(cz)) / max(1, total))
                    let floors = max(2, Int(Double(maxFloors) * (0.2 + 0.8 * rng.next() * (0.4 + 0.6 * centerBias))))
                    let hgt = Double(floors) * 3.2
                    let bw = rng.range(9, 13), bd = rng.range(9, 13)
                    let color = palette[Int(rng.next() * Double(palette.count)) % palette.count]
                    b.add("\(part)/building-\(q + 1)", .box, [bw, hgt, bd], at: [ox, 0.2 + hgt / 2, oz], color: color, metallic: 0.25, roughness: 0.55,
                          parent: part, name: String(localized: "Building (\(floors) floors)"), pattern: "grid", patternColor: "#2C3E50",
                          patternScale: max(2, hgt / 3.2), layer: String(localized: "Buildings"))
                }
            }
        }
    }

    // MARK: Solar system

    static func solarSystem(_ b: inout Builder, _ p: Params) {
        let count = p.int("planets", 8, 1, 8)
        let animate = p.bool("animate", true)
        let speed = p.number("speed", 1, 0.05, 20)
        b.add("sun", .sphere, [2.2], at: [0, 0, 0], color: "#FDB813", roughness: 1, emission: "#FFB300", glow: 3, name: String(localized: "Sun"))
        let planets: [(String, String, Double, Double, Double)] = [
            (String(localized: "Mercury"), "#9E9E9E", 0.2, 4, 4), (String(localized: "Venus"), "#E8C27A", 0.38, 5.6, 7),
            (String(localized: "Earth"), "#2E7BCF", 0.4, 7.4, 10), (String(localized: "Mars"), "#C1440E", 0.3, 9.2, 15),
            (String(localized: "Jupiter"), "#D8B48A", 1.05, 12.8, 26), (String(localized: "Saturn"), "#E3C98F", 0.88, 16.6, 34),
            (String(localized: "Uranus"), "#9FE3E8", 0.6, 20, 44), (String(localized: "Neptune"), "#3F66D9", 0.58, 23, 54),
        ]
        for (i, pl) in planets.prefix(count).enumerated() {
            let key = "orbit-\(i + 1)"
            let pivot = b.group(key, at: [0, 0, 0], rot: [0, Double(i) * 47, 0], name: String(localized: "Orbit of \(pl.0)"), layer: String(localized: "Orbits"))
            b.add("path-\(i + 1)", .torus, [pl.3, 0.015], at: [0, 0, 0], color: "#5A6478", opacity: 0.5, name: String(localized: "Orbit path"),
                  layer: String(localized: "Orbits"))
            let planet = b.add("\(key)/planet", .sphere, [pl.2], at: [pl.3, 0, 0], color: pl.1, roughness: 0.8, parent: key, name: pl.0,
                               pattern: i == 4 || i == 5 ? "stripes" : nil, patternColor: i == 4 ? "#B07D56" : i == 5 ? "#C9A86A" : nil, patternScale: 6,
                               layer: String(localized: "Planets"))
            if i == 2 {
                b.add("\(key)/moon", .sphere, [0.11], at: [pl.3 + 0.75, 0.1, 0], color: "#CFCFCF", roughness: 0.9, parent: key, name: String(localized: "Moon"))
            }
            if i == 5 {
                b.add("\(key)/rings", .torus, [pl.2 * 1.9, pl.2 * 0.45], at: [pl.3, 0, 0], rot: [18, 0, 0], color: "#CDB891", roughness: 0.8,
                      opacity: 0.8, parent: key, name: String(localized: "Rings"), scale: [1, 0.06, 1])
            }
            if animate {
                b.animations.append(Scene3DAnimator.spin(id: "orbit-anim-\(i + 1)", target: pivot, axis: SIMD3(0, 1, 0), period: pl.4 / speed,
                                                         base: SIMD3(0, Double(i) * 47, 0)))
                b.spin(planet, axis: SIMD3(0, 1, 0), period: 2.5 / speed)
            }
        }
    }
}

/// Deterministic random numbers (same seed → same city).
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func nextUInt() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func next() -> Double { Double(nextUInt() >> 11) / Double(1 << 53) }
    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * next() }
}
