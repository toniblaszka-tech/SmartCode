import XCTest
@testable import SmartCodeKit

final class FileInspectorTests: XCTestCase {

    private func zip(_ files: [(String, String)]) -> Data {
        ZipArchive.make(files.map { ZipArchive.Entry(path: $0.0, data: Data($0.1.utf8)) })
    }

    func testAnyTextFileIsTextWhateverTheExtension() {
        XCTAssertTrue(FileInspector.isText(Data("public class A { }".utf8)))
        XCTAssertFalse(FileInspector.isText(Data([0x41, 0x00, 0x42])))
        let report = FileInspector.inspect(name: "Program.cs", data: Data("class Program { static void Main() {} }".utf8))
        XCTAssertTrue(report.kind.hasPrefix("Text"))
        XCTAssertTrue(report.text.contains("static void Main"))
        XCTAssertTrue(report.text.contains("NOT executed"))
        XCTAssertTrue(report.text.contains("SHA-256: "))
    }

    func testZipProjectIsListedWithContents() {
        let data = zip([("my-app/package.json", #"{"name":"demo","dependencies":{"express":"^4"}}"#),
                        ("my-app/src/index.js", "console.log('hello from index')"),
                        ("my-app/README.md", "# Demo"),
                        ("my-app/node_modules/x/index.js", "ignored")])
        let report = FileInspector.inspect(name: "my-app.zip", data: data)
        XCTAssertEqual(report.kind, "ZIP archive")
        XCTAssertTrue(report.text.contains("Node.js"), report.text)
        XCTAssertTrue(report.text.contains("--- my-app/package.json ---"), report.text)
        XCTAssertTrue(report.text.contains("hello from index"))
        XCTAssertFalse(report.text.contains("--- my-app/node_modules/x/index.js ---"))
        XCTAssertTrue(report.text.contains("src/"))
        // package.json (manifest) comes before the source file.
        let manifest = report.text.range(of: "--- my-app/package.json ---")!.lowerBound
        let source = report.text.range(of: "--- my-app/src/index.js ---")!.lowerBound
        XCTAssertLessThan(manifest, source)
    }

    func testPathTraversalEntriesAreFlaggedNotRead() {
        let data = zip([("../../etc/evil.sh", "rm -rf /"), ("ok.txt", "fine")])
        let report = FileInspector.inspect(name: "x.zip", data: data)
        XCTAssertTrue(report.text.contains("unsafe paths"), report.text)
        XCTAssertFalse(report.text.contains("rm -rf /"))
        XCTAssertTrue(report.text.contains("fine"))
    }

    func testListingDoesNotDecompress() throws {
        let big = String(repeating: "a", count: 3_000_000)
        let data = zip([("big.txt", big)])
        let listing = try ZipReader.list(data)
        XCTAssertEqual(listing.count, 1)
        XCTAssertEqual(listing[0].size, 3_000_000)
        XCTAssertLessThan(listing[0].compressedSize, 100_000)
        // Above the ratio guard: refused instead of inflated.
        XCTAssertThrowsError(try ZipReader.extract(data, listing[0]))
        XCTAssertThrowsError(try ZipReader.extract(data, listing[0], maxBytes: 10))
        // A normal entry is extracted exactly.
        let small = zip([("a.txt", "hello")])
        let entry = try ZipReader.list(small)[0]
        XCTAssertEqual(String(decoding: try ZipReader.extract(small, entry), as: UTF8.self), "hello")
    }

    func testIPAMetadata() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.example.demo</string>
        <key>CFBundleShortVersionString</key><string>2.1</string>
        <key>MinimumOSVersion</key><string>17.0</string>
        <key>NSCameraUsageDescription</key><string>Scan documents</string>
        </dict></plist>
        """
        let data = zip([("Payload/Demo.app/Info.plist", plist), ("Payload/Demo.app/Demo", "binary"),
                        ("Payload/Demo.app/Frameworks/Lib.framework/Lib", "x")])
        let report = FileInspector.inspect(name: "Demo.ipa", data: data)
        XCTAssertEqual(report.kind, "iOS app (IPA)")
        XCTAssertTrue(report.text.contains("CFBundleIdentifier: com.example.demo"), report.text)
        XCTAssertTrue(report.text.contains("MinimumOSVersion: 17.0"))
        XCTAssertTrue(report.text.contains("NSCameraUsageDescription: Scan documents"))
        XCTAssertTrue(report.text.contains("Lib.framework"))
        XCTAssertTrue(report.text.contains("unsigned IPA"))
    }

    func testAndroidApkStructure() {
        let data = zip([("AndroidManifest.xml", "\u{3}\u{0}binary"), ("classes.dex", "dex"), ("classes2.dex", "dex"),
                        ("lib/arm64-v8a/libflutter.so", "so"), ("lib/armeabi-v7a/libflutter.so", "so")])
        let report = FileInspector.inspect(name: "app.apk", data: data)
        XCTAssertEqual(report.kind, "Android app (APK)")
        XCTAssertTrue(report.text.contains("DEX files (compiled code): 2"))
        XCTAssertTrue(report.text.contains("arm64-v8a, armeabi-v7a"))
        XCTAssertTrue(report.text.contains("Flutter"))
    }

    func testWordAndExcelText() {
        let docx = zip([("[Content_Types].xml", "<Types/>"),
                        ("word/document.xml", "<w:document><w:body><w:p><w:r><w:t>Hallo Welt</w:t></w:r></w:p><w:p><w:r><w:t>Zweite &amp; letzte Zeile</w:t></w:r></w:p></w:body></w:document>")])
        let word = FileInspector.inspect(name: "Brief.docx", data: docx)
        XCTAssertEqual(word.kind, "Word document (DOCX)")
        XCTAssertTrue(word.text.contains("Hallo Welt\nZweite & letzte Zeile"), word.text)

        let xlsx = zip([("xl/workbook.xml", #"<workbook><sheets><sheet name="Umsatz" sheetId="1"/></sheets></workbook>"#),
                        ("xl/sharedStrings.xml", "<sst><si><t>Name</t></si><si><t>Betrag</t></si><si><t>Anna</t></si></sst>"),
                        ("xl/worksheets/sheet1.xml", #"<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>42.5</v></c></row></sheetData></worksheet>"#)])
        let excel = FileInspector.inspect(name: "Umsatz.xlsx", data: xlsx)
        XCTAssertEqual(excel.kind, "Excel workbook (XLSX)")
        XCTAssertTrue(excel.text.contains("Sheets: Umsatz"))
        XCTAssertTrue(excel.text.contains("Name\tBetrag\nAnna\t42.5"), excel.text)
    }

    /// A minimal, valid PE32+ header (x64, GUI) with a version string – nothing executable.
    private func makePE() -> Data {
        var b = [UInt8](repeating: 0, count: 0x600)
        func put16(_ o: Int, _ v: Int) { b[o] = UInt8(v & 0xFF); b[o + 1] = UInt8(v >> 8 & 0xFF) }
        func put32(_ o: Int, _ v: Int) { for i in 0..<4 { b[o + i] = UInt8(v >> (8 * i) & 0xFF) } }
        b[0] = 0x4D; b[1] = 0x5A
        put32(0x3C, 0x80)
        b[0x80] = 0x50; b[0x81] = 0x45
        let coff = 0x84
        put16(coff, 0x8664); put16(coff + 2, 1); put32(coff + 4, 1_700_000_000); put16(coff + 16, 240); put16(coff + 18, 0x22)
        let opt = coff + 20
        put16(opt, 0x20B); put16(opt + 68, 2)
        let section = opt + 240
        for (i, c) in ".text".utf8.enumerated() { b[section + i] = c }
        put32(section + 8, 0x200); put32(section + 12, 0x1000); put32(section + 16, 0x200); put32(section + 20, 0x200)
        var o = 0x400
        for u in "ProductName".utf16 { put16(o, Int(u)); o += 2 }
        o += 4  // terminator + padding
        for u in "Demo App".utf16 { put16(o, Int(u)); o += 2 }
        return Data(b)
    }

    func testWindowsExecutableHeader() {
        let report = FileInspector.inspect(name: "Demo.exe", data: makePE())
        XCTAssertTrue(report.kind.contains("x64"), report.kind)
        XCTAssertTrue(report.kind.contains("GUI"), report.kind)
        XCTAssertTrue(report.text.contains("PE32+"))
        XCTAssertTrue(report.text.contains("ProductName: Demo App"), report.text)
        XCTAssertTrue(report.text.contains("Sections: .text"))
        XCTAssertTrue(report.text.contains("not signed"))
    }

    func testELFHeader() {
        var b = [UInt8](repeating: 0, count: 64)
        b[0] = 0x7F; b[1] = 0x45; b[2] = 0x4C; b[3] = 0x46; b[4] = 2; b[5] = 1; b[16] = 2; b[18] = 0xB7
        let report = FileInspector.inspect(name: "server", data: Data(b))
        XCTAssertTrue(report.kind.contains("ARM64"), report.kind)
        XCTAssertTrue(report.kind.contains("executable"))
    }

    func testGzipWithStoredBlock() {
        let payload = Array("hello gzip".utf8)
        var g: [UInt8] = [0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3]
        g += [0x01, UInt8(payload.count), 0, ~UInt8(payload.count), 0xFF] + payload
        let crc = ZipArchive.crc32(Data(payload))
        for i in 0..<4 { g.append(UInt8(crc >> (8 * UInt32(i)) & 0xFF)) }
        g += [UInt8(payload.count), 0, 0, 0]
        XCTAssertEqual(FileInspector.gunzip(Data(g), maxOutput: 1_000).map { String(decoding: $0, as: UTF8.self) }, "hello gzip")
        let report = FileInspector.inspect(name: "notes.txt.gz", data: Data(g))
        XCTAssertTrue(report.text.contains("hello gzip"), report.text)
    }

    func testGLBSummary() {
        var json = Array(#"{"asset":{"version":"2.0","generator":"Blender"},"meshes":[{"name":"Cube"}],"nodes":[{},{}]}"#.utf8)
        while json.count % 4 != 0 { json.append(0x20) }
        var b: [UInt8] = Array("glTF".utf8) + [2, 0, 0, 0]
        let total = 12 + 8 + json.count
        b += [UInt8(total & 0xFF), UInt8(total >> 8), 0, 0]
        b += [UInt8(json.count & 0xFF), UInt8(json.count >> 8), 0, 0] + Array("JSON".utf8) + json
        let report = FileInspector.inspect(name: "model.glb", data: Data(b))
        XCTAssertEqual(report.kind, "glTF binary 3D model (GLB)")
        XCTAssertTrue(report.text.contains("meshes: 1"))
        XCTAssertTrue(report.text.contains("nodes: 2"))
        XCTAssertTrue(report.text.contains("Cube"))
    }

    func testUnknownBinaryGetsMagicAndStrings() {
        var b: [UInt8] = [0x00, 0x13, 0x37, 0x00]
        b += Array("SomeReadableIdentifier".utf8) + [0, 0]
        let report = FileInspector.inspect(name: "blob.bin", data: Data(b))
        XCTAssertEqual(report.kind, "Unknown binary format")
        XCTAssertTrue(report.text.contains("Magic bytes: 00 13 37 00"))
        XCTAssertTrue(report.text.contains("SomeReadableIdentifier"))
    }

    func testReportRespectsBudget() {
        let text = String(repeating: "line of code\n", count: 50_000)
        let report = FileInspector.inspect(name: "huge.log", data: Data(text.utf8), budget: 10_000)
        XCTAssertLessThanOrEqual(report.text.count, 10_100)
    }

    func testTreeIsIndentedAndLimited() {
        let tree = FileInspector.tree(["src/a.swift", "src/b/c.swift", "README.md"], maxLines: 50)
        XCTAssertEqual(tree, "src/\n  b/\n    c.swift\n  a.swift\nREADME.md\n")
        let many = FileInspector.tree((0..<500).map { "f\($0).txt" }, maxLines: 10)
        XCTAssertTrue(many.contains("500 files in total"))
    }

    func testFolderReport() {
        let files = [ZipArchive.Entry(path: "Cargo.toml", data: Data("[package]\nname = \"tool\"".utf8)),
                     ZipArchive.Entry(path: "src/main.rs", data: Data("fn main() { println!(\"hi\"); }".utf8))]
        let report = FileInspector.inspectFolder(name: "tool", files: files)
        XCTAssertEqual(report.kind, "Folder (2 files)")
        XCTAssertTrue(report.text.contains("Rust (Cargo)"))
        XCTAssertTrue(report.text.contains("fn main()"))
    }
}
