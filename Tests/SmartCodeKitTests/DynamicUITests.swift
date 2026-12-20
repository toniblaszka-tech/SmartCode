import XCTest
@testable import SmartCodeKit

final class DynamicUITests: XCTestCase {

    private func single(_ json: String) -> UIComponent? {
        let parsed = UIParser.parse(json)
        guard parsed.count == 1, case .component(let c) = parsed[0] else { return nil }
        return c
    }

    func testBarChartParsesAndKeepsValues() {
        let c = single(#"{"type":"barChart","title":"Einwohner","unit":"Mio.","data":[{"label":"Berlin","value":3.7},{"label":"Hamburg","value":"1,9"}]}"#)
        guard case .barChart(let b)? = c else { return XCTFail("no bar chart") }
        XCTAssertEqual(b.header.title, "Einwohner")
        XCTAssertEqual(b.data.map(\.value), [3.7, 1.9])
        XCTAssertEqual(b.orientation, .horizontal)
    }

    func testArrayAndComponentsWrapper() {
        let parsed = UIParser.parse(#"{"components":[{"type":"text","markdown":"Hi"},{"type":"pieChart","data":[["A",60],["B",40]]}]}"#)
        XCTAssertEqual(parsed.count, 2)
        guard case .component(.pieChart(let p)) = parsed[1] else { return XCTFail() }
        XCTAssertEqual(p.total, 100)
    }

    func testInvalidJSONFallsBackToText() {
        let parsed = UIParser.parse(#"{"type":"barChart","data":[{"label":"A","value":}]}"#)
        guard case .invalid(let reason, let raw) = parsed.first else { return XCTFail() }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(raw.contains("barChart"))
    }

    func testTrailingCommaIsRepaired() {
        XCTAssertNotNil(single(#"{"type":"checklist","items":[{"text":"A"},{"text":"B"},],}"#))
    }

    func testUnknownTypeAndMissingDataAreRejected() {
        guard case .invalid = UIParser.parse(#"{"type":"hologram"}"#).first else { return XCTFail() }
        guard case .invalid = UIParser.parse(#"{"type":"lineChart","series":[{"name":"x","points":[{"x":"1","y":2}]}]}"#).first else {
            return XCTFail("one point must not be accepted")
        }
        guard case .invalid = UIParser.parse(#"{"type":"pieChart","data":[{"label":"A","value":-3}]}"#).first else { return XCTFail() }
    }

    func testSourcesOnlyAcceptHTTPLinks() {
        let c = single(#"{"type":"sourceCard","sources":[{"title":"Bad","url":"javascript:alert(1)"},{"title":"Good","url":"https://destatis.de/x"}]}"#)
        guard case .sources(let s)? = c else { return XCTFail() }
        XCTAssertEqual(s.sources.map(\.title), ["Good"])
        guard case .invalid = UIParser.parse(#"{"type":"sourceCard","sources":[{"title":"Bad","url":"file:///etc/passwd"}]}"#).first else {
            return XCTFail()
        }
    }

    func testMapValidatesCoordinates() {
        guard case .invalid = UIParser.parse(#"{"type":"map","places":[{"name":"X","lat":95,"lon":10}]}"#).first else { return XCTFail() }
        guard case .map(let m)? = single(#"{"type":"map","places":[{"name":"Berlin","lat":52.52,"lng":13.4}]}"#) else { return XCTFail() }
        XCTAssertEqual(m.places.first?.longitude, 13.4)
    }

    func testTableFromObjectsAndPadding() {
        guard case .table(let t)? = single(#"{"type":"table","rows":[{"Name":"A","Wert":1},{"Name":"B"}]}"#) else { return XCTFail() }
        XCTAssertEqual(t.columns, ["Name", "Wert"])
        XCTAssertEqual(t.rows[1], ["B", ""])
        XCTAssertEqual(t.numericColumns, [1])
    }

    func testCalculatorEvaluatesSafely() {
        let json = #"{"type":"calculator","inputs":[{"id":"price","value":100},{"id":"vat","value":19}],"outputs":[{"id":"gross","label":"Brutto","formula":"price*(1+vat/100)"},{"label":"Doppelt","formula":"gross*2","decimals":0}]}"#
        guard case .calculator(let calc)? = single(json) else { return XCTFail() }
        let r = calc.evaluate(["price": 100, "vat": 19])
        XCTAssertEqual(r[0]!, 119, accuracy: 0.0001)
        XCTAssertEqual(r[1]!, 238, accuracy: 0.0001)
    }

    func testCalculatorRejectsUnknownVariablesAndCode() {
        guard case .invalid = UIParser.parse(#"{"type":"calculator","inputs":[{"id":"a","value":1}],"outputs":[{"formula":"a+b"}]}"#).first else { return XCTFail() }
        guard case .invalid = UIParser.parse(#"{"type":"calculator","inputs":[{"id":"a","value":1}],"outputs":[{"formula":"system(\"rm\")"}]}"#).first else { return XCTFail() }
    }

    func testFormula() throws {
        XCTAssertEqual(try UIFormula("2 + 3 * 4").evaluate([:]), 14)
        XCTAssertEqual(try UIFormula("2^3^2").evaluate([:]), 512)
        XCTAssertEqual(try UIFormula("-x + max(1, 5, 3)").evaluate(["x": 2]), 3)
        XCTAssertEqual(try UIFormula("round(1.23456, 2)").evaluate([:]), 1.23, accuracy: 1e-9)
        XCTAssertEqual(try UIFormula("a*b").variables, ["a", "b"])
        XCTAssertThrowsError(try UIFormula("2 +"))
        XCTAssertThrowsError(try UIFormula("eval(1)"))
        XCTAssertThrowsError(try UIFormula(String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100)))
    }

    func testNumberParsing() {
        XCTAssertEqual(UINumber.parse("1.234,5"), 1234.5)
        XCTAssertEqual(UINumber.parse("1,234.5"), 1234.5)
        XCTAssertEqual(UINumber.parse("12 %"), 12)
        XCTAssertEqual(UINumber.parse("−4"), -4)
        XCTAssertNil(UINumber.parse("Berlin"))
        XCTAssertEqual(UINumber.compact(1_260_000), "1.3M")
    }

    func testCSVEscapingAndFormulaInjectionGuard() {
        let csv = UIExport.csv(.init(header: ["a", "b"], rows: [["x,y", "=HYPERLINK(1)"], ["\"q\"", "-3"]]))
        XCTAssertTrue(csv.contains("\"x,y\""))
        XCTAssertTrue(csv.contains("'=HYPERLINK(1)"))
        XCTAssertTrue(csv.contains("\"\"\"q\"\"\""))
        XCTAssertTrue(csv.contains(",-3"))
    }

    func testXLSXIsZipWithSheet() throws {
        let data = UIExport.xlsx(.init(header: ["Land", "Wert"], rows: [["DE", "83.2"], ["<AT>", "9"]]))
        XCTAssertEqual(Array(data.prefix(2)), [0x50, 0x4B])
        let entries = try ZipReader.read(data)
        let sheet = try XCTUnwrap(entries.first { $0.path == "xl/worksheets/sheet1.xml" })
        let xml = String(decoding: sheet.data, as: UTF8.self)
        XCTAssertTrue(xml.contains("<v>83.2</v>"))
        XCTAssertTrue(xml.contains("&lt;AT&gt;"))
    }

    func testMarkdownExportOfComparison() {
        guard let c = single(#"{"type":"comparison","title":"Tarife","items":["A","B"],"rows":[{"label":"Preis","values":["10 €","12 €"]}],"recommended":"B"}"#),
              case .comparison(let cmp) = c else { return XCTFail() }
        XCTAssertEqual(cmp.highlight, 1)
        let md = UIExport.markdown(c)
        XCTAssertTrue(md.contains("### Tarife"))
        XCTAssertTrue(md.contains("| Preis | 10 € | 12 € |"))
    }

    func testFormMessageOnlyFromTemplate() {
        guard case .form(let f)? = single(#"{"type":"form","fields":[{"id":"city","label":"Stadt"}],"template":"Plane eine Reise nach {city}"}"#) else { return XCTFail() }
        XCTAssertEqual(f.message(values: ["city": "Wien"]), "Plane eine Reise nach Wien")
    }

    func testInstructionsMentionAllTypes() {
        for t in DynamicUI.typeNames where t != "text" {
            XCTAssertTrue(DynamicUI.instructions.contains("\"\(t)\""), t)
        }
    }

    func testThreeDSchemaOnlyWhenRelevant() {
        XCTAssertFalse(DynamicUI.instructionsWithout3D.contains("scene3d"))
        XCTAssertTrue(DynamicUI.instructionsWithout3D.contains("\"barChart\""))
        XCTAssertTrue(DynamicUI.instructionsWith3D.contains("scene3d"))
        XCTAssertLessThan(DynamicUI.instructionsWithout3D.count + 3_000, DynamicUI.instructionsWith3D.count)
        for t in ["Bau mir ein 3D-Haus", "mach den Würfel rot", "Exportiere das als GLB", "Blender Szene mit Licht"] {
            XCTAssertTrue(DynamicUI.mentions3D(t), t)
        }
        for t in ["Hallo", "Was ist die Hauptstadt von Frankreich?", "Schreib mir eine Bewerbung", "Erklär mir Photosynthese"] {
            XCTAssertFalse(DynamicUI.mentions3D(t), t)
        }
    }
}
