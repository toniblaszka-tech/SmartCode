import Foundation

extension DynamicUI {
    /// System-prompt section that teaches any model the smartui protocol.
    /// Kept compact (~700 tokens) because it is sent with every request where it is enabled.
    public static var instructions: String { ProtectedRules.text(.dynamicUI) + "\n" + scene3DLine }

    private static let scene3DLine = #"{"type":"scene3d",…} interactive 3D models and scenes – see the 3D section."#

    /// Dynamic UI without any 3D part: sent when the conversation has nothing to do with 3D, so ~1,100 tokens of
    /// 3D schema don't distract the model from ordinary questions.
    public static var instructionsWithout3D: String {
        instructions.replacingOccurrences(of: "\n" + scene3DLine, with: "")
    }

    /// Dynamic UI plus the 3D section (sent when the conversation is about 3D or already contains a 3D scene).
    public static var instructionsWith3D: String { instructions + "\n\n" + Scene3DParser.instructions }

    /// Whether a message is about 3D (models, scenes, Blender, 3D file formats, animation of objects).
    public static func mentions3D(_ text: String) -> Bool {
        let t = " " + text.lowercased() + " "
        let words = ["3d", "3-d", "blender", ".blend", "fbx", "glb", "gltf", "usdz", " stl", " mesh", "szene", "scene",
                     "animier", "animat", "render", "modellier", "modelier", "modeling", "modelling", "sculpt", "studio",
                     "würfel", "kugel", "zylinder", "cube", "sphere", "cylinder", "geometrie", "geometry", "low poly", "lowpoly",
                     "polygon", "rechenzentrum", "datacenter", "data center", "sonnensystem", "solar system", "gaming-pc", "gaming pc"]
        return words.contains { t.contains($0) }
    }
}
