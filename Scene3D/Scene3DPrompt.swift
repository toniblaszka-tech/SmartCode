import Foundation

extension Scene3DParser {
    /// System-prompt section that teaches any model to build and edit real 3D scenes (~500 tokens).
    public static var instructions: String { ProtectedRules.text(.scene3d) }
}
