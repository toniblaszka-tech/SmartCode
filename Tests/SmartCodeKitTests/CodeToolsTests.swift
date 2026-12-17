import XCTest
@testable import SmartCodeKit

final class CodeToolsTests: XCTestCase {
    func testDiffHunksAndPartialApply() {
        let old = "a\nb\nc\nd\ne"
        let new = "a\nB\nc\nd\ne\nf"
        let diff = LineDiff(old: old, new: new)
        XCTAssertEqual(diff.hunks.count, 2)
        XCTAssertEqual(diff.hunks[0].removed, ["b"])
        XCTAssertEqual(diff.hunks[0].added, ["B"])
        XCTAssertEqual(diff.hunks[0].oldLine, 2)
        XCTAssertEqual(diff.apply(accepted: [0, 1]), new)
        XCTAssertEqual(diff.apply(accepted: []), old)
        XCTAssertEqual(diff.apply(accepted: [1]), "a\nb\nc\nd\ne\nf")
        XCTAssertEqual(diff.apply(accepted: [0]), "a\nB\nc\nd\ne")
    }

    func testDiffIdenticalAndNewFile() {
        XCTAssertTrue(LineDiff(old: "x\ny", new: "x\ny").isEmpty)
        let created = LineDiff(old: "", new: "one\ntwo")
        XCTAssertEqual(created.apply(accepted: Set(created.hunks.map(\.id))), "one\ntwo")
    }

    func testZipRoundTripStripsRootAndIgnoresJunk() throws {
        let data = ZipArchive.make([
            .init(path: "my-app/index.html", data: Data(String(repeating: "<p>hi</p>\n", count: 50).utf8)),
            .init(path: "my-app/src/app.js", data: Data("console.log(1)".utf8)),
            .init(path: "my-app/node_modules/x/index.js", data: Data("junk".utf8)),
            .init(path: "__MACOSX/my-app/._index.html", data: Data("junk".utf8)),
        ])
        let files = try ZipReader.read(data)
        XCTAssertEqual(Set(files.map(\.path)), ["index.html", "src/app.js"])
        XCTAssertEqual(String(decoding: files.first { $0.path == "index.html" }!.data, as: UTF8.self),
                       String(repeating: "<p>hi</p>\n", count: 50))
    }

    func testZipRejectsTraversalAndGarbage() throws {
        let data = ZipArchive.make([.init(path: "../evil.sh", data: Data("rm".utf8)), .init(path: "ok.txt", data: Data("ok".utf8))])
        XCTAssertEqual(try ZipReader.read(data).map(\.path), ["ok.txt"])
        XCTAssertThrowsError(try ZipReader.read(Data("hello world, not a zip file".utf8)))
    }

    func testErrorDetection() {
        XCTAssertTrue(ErrorDetector.looksLikeError("""
        Traceback (most recent call last):
          File "main.py", line 3, in <module>
        ZeroDivisionError: division by zero
        """))
        XCTAssertTrue(ErrorDetector.looksLikeError("TypeError: Cannot read properties of undefined (reading 'map')\n    at App (App.jsx:12:18)"))
        XCTAssertTrue(ErrorDetector.looksLikeError("main.swift:4:9: error: cannot find 'foo' in scope"))
        XCTAssertFalse(ErrorDetector.looksLikeError("Was ist ein TypeError in JavaScript?"))
        XCTAssertFalse(ErrorDetector.looksLikeError("Schreib mir eine Funktion, die eine Liste sortiert."))
    }

    func testProjectContextPrefersMentionedFilesAndRespectsBudget() {
        let files = [
            ProjectContextBuilder.File(path: "src/cart.js", text: "export function total(items) { return 0 }"),
            ProjectContextBuilder.File(path: "src/huge.js", text: String(repeating: "x", count: 50_000)),
            ProjectContextBuilder.File(path: "package-lock.json", text: "{}"),
            ProjectContextBuilder.File(path: "logo.png", text: nil),
        ]
        let r = ProjectContextBuilder.build(projectName: "Shop", files: files, query: "Fix the total in cart.js", budgetCharacters: 5_000)
        XCTAssertEqual(r.included.first, "src/cart.js")
        XCTAssertTrue(r.omitted.contains("src/huge.js"))
        XCTAssertFalse(r.included.contains("package-lock.json"))
        XCTAssertTrue(r.prompt.contains("File: <path>"))
        XCTAssertLessThan(r.characters, 6_000)
    }
}

final class AttachmentSupportTests: XCTestCase {
    func testPDFOnlyForOpenAIAndAnthropic() {
        let pdf: [ContentPart] = [.file(name: "a.pdf", data: Data(), mimeType: "application/pdf")]
        let claude = AIModel.test("claude-sonnet-4-5", .anthropic, .api)
        let deepseek = AIModel.test("deepseek-chat", .deepseek, .api)
        XCTAssertTrue(AttachmentSupport.unsupported(pdf, model: claude).isEmpty)
        XCTAssertEqual(AttachmentSupport.unsupported(pdf, model: deepseek), [.pdf])
        XCTAssertNotNil(AttachmentSupport.message([.pdf], model: deepseek))
    }

    func testTextFilesAlwaysWork() {
        let txt: [ContentPart] = [.file(name: "a.swift", data: Data("x".utf8), mimeType: "text/plain")]
        XCTAssertTrue(AttachmentSupport.unsupported(txt, model: AIModel.test("deepseek-chat", .deepseek, .api)).isEmpty)
    }
}
