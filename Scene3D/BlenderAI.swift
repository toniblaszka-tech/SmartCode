import Foundation

/// How a 3D model is generated.
public enum Scene3DMethod: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto, blender, meshy, tripo

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .blender: return "Blender AI"
        case .meshy: return "Meshy"
        case .tripo: return "Tripo"
        }
    }
    public var provider: Scene3DProviderKind? { self == .meshy ? .meshy : self == .tripo ? .tripo : nil }
}

/// Auto selection of the generation method: Blender AI for architecture, technology, machines,
/// parametric models and exploded views; Meshy/Tripo for organic and photorealistic characters –
/// limited to what is really available (worker connected, keys and consent present).
public enum Scene3DMethodRouter {
    public struct Availability: Sendable, Equatable {
        public var blender: Bool
        public var meshy: Bool
        public var tripo: Bool
        public init(blender: Bool, meshy: Bool, tripo: Bool) { self.blender = blender; self.meshy = meshy; self.tripo = tripo }
    }

    public struct Choice: Sendable, Equatable {
        public var method: Scene3DMethod?
        public var reason: String
    }

    static let organic = [
        "person", "people", "human", "man ", "woman", "child", "character", "figure", "face", "portrait", "body", "hand",
        "animal", "dog", "cat", "horse", "bird", "fish", "lion", "tiger", "bear", "creature", "monster", "dragon", "dinosaur",
        "sculpture", "statue", "bust", "organic", "photoreal", "realistic skin", "fur", "hair", "plush", "toy figure",
        "mensch", "menschen", "frau", "mann ", "kind ", "figur", "charakter", "gesicht", "körper", "tier", "hund", "katze",
        "pferd", "vogel", "fisch", "löwe", "bär", "kreatur", "monster", "drache", "dinosaurier", "skulptur", "statue",
        "büste", "fotorealistisch", "fell", "haare", "plüsch",
    ]
    static let technical = [
        "house", "building", "architecture", "floor", "room", "office", "data center", "datacenter", "server", "rack",
        "machine", "engine", "motor", "gear", "robot arm", "pc", "computer", "gpu", "cpu", "component", "exploded",
        "assembly", "bridge", "tower", "city", "street", "car", "vehicle", "furniture", "table", "chair", "shelf", "kitchen",
        "parametric", "technical", "mechanical", "factory", "warehouse", "drone", "rocket", "satellite", "solar",
        "haus", "gebäude", "architektur", "stockwerk", "raum", "büro", "rechenzentrum", "maschine", "motor", "zahnrad",
        "roboterarm", "komponente", "explosion", "baugruppe", "brücke", "turm", "stadt", "straße", "auto", "fahrzeug",
        "möbel", "tisch", "stuhl", "regal", "küche", "parametrisch", "technisch", "mechanisch", "fabrik", "halle",
        "rakete", "satellit", "sonnensystem",
    ]

    public static func isOrganic(_ prompt: String) -> Bool {
        let p = " " + prompt.lowercased() + " "
        let o = organic.filter { p.contains($0) }.count
        let t = technical.filter { p.contains($0) }.count
        return o > 0 && o >= t
    }

    public static func choose(_ prompt: String, available a: Availability) -> Choice {
        if isOrganic(prompt) {
            if a.meshy { return Choice(method: .meshy, reason: String(localized: "Organic or photorealistic subject – a specialised 3D AI gives better shapes and textures.")) }
            if a.tripo { return Choice(method: .tripo, reason: String(localized: "Organic or photorealistic subject – a specialised 3D AI gives better shapes and textures.")) }
            if a.blender { return Choice(method: .blender, reason: String(localized: "Organic subject, but no Meshy/Tripo key is set up – Blender AI builds a stylised version.")) }
        } else {
            if a.blender { return Choice(method: .blender, reason: String(localized: "Technical, architectural or parametric model – Blender AI builds exact, editable geometry.")) }
            if a.meshy { return Choice(method: .meshy, reason: String(localized: "No Blender worker connected – Meshy generates the model.")) }
            if a.tripo { return Choice(method: .tripo, reason: String(localized: "No Blender worker connected – Tripo generates the model.")) }
        }
        return Choice(method: nil, reason: String(localized: "No generator available: connect a Worker Server with Blender (Settings › Worker Server) or add a Meshy/Tripo key."))
    }
}

/// Prompts for the model that writes Blender scripts, and the script extraction from its reply.
public enum BlenderPrompts {
    public static func system(version: String?) -> String { systemTemplate.replacingOccurrences(of: "{VERSION}", with: version ?? "4.5") }

    static let systemTemplate = """
    You are SmartCode's Blender AI. You write ONE complete Python script for Blender {VERSION} (bpy) that builds the \
    requested 3D scene. The script runs headless on a server; it is checked before it runs.
    Rules (scripts breaking them are rejected):
    - Allowed imports only: bpy, bmesh, mathutils, math, random, colorsys, itertools, functools. No os, sys, files, network.
    - Never use: open, eval, exec, getattr/setattr, attributes starting with "_", bpy.ops.wm / render / export_* / \
    import_* / image / file / script, filepath, bpy.app, bpy.utils, bpy.data.texts, bpy.data.libraries, .load(), str.format.
    - Do not save, export or render – SmartCode does that. Do not delete or rename existing objects unless asked.
    Modelling:
    - Real geometry: meshes via bpy.ops.mesh.primitive_* or bmesh / from_pydata; modifiers (bevel, array, solidify, \
    mirror, boolean) are fine. Units are meters, Z is up. Give every object a clear English name, e.g. "Floor 2", \
    "Window 1.3", "GPU Fan 2". Group parts with parents or collections.
    - Every visible object gets a material: Principled BSDF with Base Color, Metallic, Roughness (and Emission or \
    Transmission/Alpha for lights and glass). Procedural textures via shader nodes are welcome.
    - Add lights (sun/area) and one camera framing the model (scene.camera) when it helps.
    - Animations: keyframe_insert on objects (location/rotation_euler/scale) or the camera; set scene.frame_start/frame_end.
    - Keep it efficient: at most ~500k triangles, reuse meshes (linked duplicates) for repeated parts.
    Answer: first 2–5 short bullet points with the plan, then the full script in one ```python block. Nothing after it.
    """

    public static func generate(prompt: String) -> String {
        "Build this 3D model or scene in Blender:\n\n\(prompt)"
    }

    /// Edit of an existing scene: the .blend is already open; the script changes only what is asked.
    public static func edit(prompt: String, objectNames: [String], previousScript: String?) -> String {
        var s = """
        The existing Blender scene is ALREADY OPEN (it was built by an earlier script). Write a script that changes ONLY \
        what is asked, working on the existing objects by name – do not rebuild or clear the scene.

        Requested change: \(prompt)

        Objects in the scene (\(objectNames.count)): \(objectNames.prefix(300).joined(separator: ", "))
        """
        if let previousScript, !previousScript.isEmpty {
            s += "\n\nThe script that built the current state (for reference, do not run it again):\n```python\n\(previousScript.prefix(40_000))\n```"
        }
        return s
    }

    /// Feedback after a failed run so the model fixes its own script.
    public static func fix(error: String, line: Int?, code: String?, script: String) -> String {
        var s = "Blender rejected or failed to run the script.\nError: \(error)"
        if let line, line > 0 { s += "\nLine \(line): \(code ?? "")" }
        s += "\n\nReturn the complete corrected script in one ```python block (keep everything that worked)."
        _ = script
        return s
    }

    /// The Python script from a model reply (the largest ```python block, or the whole text if it is code).
    public static func extractScript(_ reply: String) -> String? {
        var blocks: [String] = []
        let parts = reply.components(separatedBy: "```")
        if parts.count >= 3 {
            var i = 1
            while i < parts.count {
                var block = parts[i]
                if let nl = block.firstIndex(of: "\n") {
                    let lang = block[..<nl].trimmingCharacters(in: .whitespaces).lowercased()
                    if lang.isEmpty || ["python", "py", "python3", "bpy"].contains(lang) { block = String(block[block.index(after: nl)...]) }
                    else { i += 2; continue }
                }
                blocks.append(block)
                i += 2
            }
        }
        if let best = blocks.max(by: { $0.count < $1.count }), best.contains("bpy") { return best.trimmingCharacters(in: .whitespacesAndNewlines) }
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("import bpy") ? trimmed : nil
    }

    /// The bullet points before the script (shown as "plan").
    public static func extractPlan(_ reply: String) -> [String] {
        let head = reply.components(separatedBy: "```").first ?? ""
        return head.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("-") || $0.hasPrefix("•") || $0.hasPrefix("*") || ($0.first?.isNumber ?? false) }
            .map { line -> String in
                var l = Substring(line)
                if l.first?.isNumber == true { l = l.drop { $0.isNumber }; if l.first == "." || l.first == ")" { l = l.dropFirst() } }
                return String(l).trimmingCharacters(in: CharacterSet(charactersIn: "-•* ")).trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
            .prefix(8).map { String($0) }
    }
}
