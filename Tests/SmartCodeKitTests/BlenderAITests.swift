import XCTest
@testable import SmartCodeKit

final class BlenderAITests: XCTestCase {
    let all = Scene3DMethodRouter.Availability(blender: true, meshy: true, tripo: true)

    func testTechnicalPromptsGoToBlender() {
        for p in ["A three storey office building with glass facade", "Rechenzentrum mit 20 Server-Racks", "Exploded view of a gearbox",
                  "Parametrisches Regal mit 5 Böden", "PC mit GPU als Explosionsansicht"] {
            XCTAssertEqual(Scene3DMethodRouter.choose(p, available: all).method, .blender, p)
        }
    }

    func testOrganicPromptsGoToMeshyOrTripo() {
        XCTAssertEqual(Scene3DMethodRouter.choose("Photoreal portrait bust of an old woman", available: all).method, .meshy)
        XCTAssertEqual(Scene3DMethodRouter.choose("Ein realistischer Hund", available: .init(blender: true, meshy: false, tripo: true)).method, .tripo)
        // Only Blender available: a stylised version through Blender, with an honest reason.
        let only = Scene3DMethodRouter.choose("A cute dragon", available: .init(blender: true, meshy: false, tripo: false))
        XCTAssertEqual(only.method, .blender)
        XCTAssertTrue(only.reason.contains("Meshy"))
    }

    func testNothingAvailableGivesNoMethod() {
        let c = Scene3DMethodRouter.choose("A house", available: .init(blender: false, meshy: false, tripo: false))
        XCTAssertNil(c.method)
        XCTAssertFalse(c.reason.isEmpty)
        XCTAssertEqual(Scene3DMethodRouter.choose("A house", available: .init(blender: false, meshy: true, tripo: false)).method, .meshy)
    }

    func testExtractScriptAndPlan() {
        let reply = """
        Plan:
        - Ground plate 10 × 10 m
        - 3 floors with windows
        1. Camera orbit

        ```python
        import bpy
        bpy.ops.mesh.primitive_cube_add(size=2)
        ```
        """
        XCTAssertEqual(BlenderPrompts.extractScript(reply), "import bpy\nbpy.ops.mesh.primitive_cube_add(size=2)")
        XCTAssertEqual(BlenderPrompts.extractPlan(reply), ["Ground plate 10 × 10 m", "3 floors with windows", "Camera orbit"])
    }

    func testExtractScriptPicksLargestPythonBlockAndIgnoresOtherLanguages() {
        let reply = "```bash\nimport bpy; rm -rf /\n```\n```python\nimport bpy\n```\n```python\nimport bpy\nimport bmesh\nx = 1\n```"
        XCTAssertEqual(BlenderPrompts.extractScript(reply), "import bpy\nimport bmesh\nx = 1")
        XCTAssertEqual(BlenderPrompts.extractScript("import bpy\nprint(1)"), "import bpy\nprint(1)")
        XCTAssertNil(BlenderPrompts.extractScript("Sorry, I cannot help with that."))
        XCTAssertNil(BlenderPrompts.extractScript("```python\nprint('no blender')\n```"))
    }

    func testPromptsCarryVersionEditContextAndErrors() {
        XCTAssertTrue(BlenderPrompts.system(version: "4.5.11").contains("Blender 4.5.11"))
        let edit = BlenderPrompts.edit(prompt: "add a fourth floor", objectNames: ["Floor 1", "Roof"], previousScript: "import bpy")
        XCTAssertTrue(edit.contains("ALREADY OPEN"))
        XCTAssertTrue(edit.contains("Floor 1, Roof"))
        let fix = BlenderPrompts.fix(error: "KeyError: 'Floor 9'", line: 4, code: "bpy.data.objects['Floor 9']", script: "")
        XCTAssertTrue(fix.contains("Line 4"))
        XCTAssertTrue(fix.contains("KeyError"))
    }

    func testParserReadsMethodAndEdit() throws {
        let dict: [String: Any] = ["type": "scene3d", "id": "house", "generate": ["prompt": "add a floor", "provider": "blender", "edit": true]]
        let block = try Scene3DParser.block(dict)
        guard case .external(let r) = block.content else { return XCTFail("expected external request") }
        XCTAssertEqual(r.method, .blender)
        XCTAssertTrue(r.edit)
        let auto = try Scene3DParser.block(["type": "scene3d", "id": "x", "generate": ["prompt": "a robot arm"]])
        guard case .external(let a) = auto.content else { return XCTFail("expected external request") }
        XCTAssertEqual(a.method, .auto)
        XCTAssertFalse(a.edit)
    }
}
