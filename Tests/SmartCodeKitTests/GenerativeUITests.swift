import XCTest
@testable import SmartCodeKit

final class GenerativeUITests: XCTestCase {
    private func single(_ json: String) -> UIComponent? {
        guard case .component(let c)? = UIParser.parse(json).first else { return nil }
        return c
    }

    private func reason(_ json: String) -> String? {
        if case .invalid(let reason, _)? = UIParser.parse(json).first { return reason }
        return nil
    }

    // MARK: File

    func testFileComponentIsValidatedAndNamedSafely() {
        guard case .file(let f)? = single(##"{"type":"file","name":"../../Lebens/lauf.pdf","format":"pdf","content":"# Max\n\n- Swift"}"##) else { return XCTFail() }
        XCTAssertEqual(f.format, .pdf)
        XCTAssertFalse(f.name.contains("/"))
        XCTAssertTrue(f.name.hasSuffix(".pdf"))
        XCTAssertEqual(UIFile.safeName("Bericht.final.docx", title: nil, format: .docx), "Bericht.final.docx")
        XCTAssertEqual(UIFile.safeName("Notes", title: nil, format: .md), "Notes.md")
        XCTAssertEqual(UIFile.safeName("Mr. Smith", title: nil, format: .txt), "Mr. Smith.txt")
        XCTAssertEqual(UIFile.safeName(nil, title: "Rechnung 42", format: .xlsx), "Rechnung 42.xlsx")
        XCTAssertNotNil(reason(#"{"type":"file","name":"a.exe","format":"exe","content":"x"}"#))
        XCTAssertNotNil(reason(#"{"type":"file","name":"a.json","format":"json","content":"{not json"}"#))
        XCTAssertNotNil(reason(#"{"type":"file","name":"a.xlsx","format":"xlsx"}"#))
        // Format from the name, aliases.
        guard case .file(let g)? = single(#"{"type":"file","name":"Plan.docx","content":"Text"}"#) else { return XCTFail() }
        XCTAssertEqual(g.format, .docx)
        guard case .file(let h)? = single(#"{"type":"file","name":"T","format":"Excel","sheets":[{"name":"A","columns":["x"],"rows":[[1]]}]}"#) else { return XCTFail() }
        XCTAssertEqual(h.format, .xlsx)
        XCTAssertEqual(h.name, "T.xlsx")
    }

    func testWordFileIsWellFormedAndReadable() throws {
        let markdown = """
        # Lebenslauf
        ## Erfahrung
        - **iOS-Entwickler** bei Firma & Co
        1. Erster Punkt
        Normaler Absatz mit *kursiv* und `code`.

        | Jahr | Station |
        |---|---|
        | 2024 | SmartCode |
        """
        let data = UIFileBuilder.docx(markdown: markdown, title: "CV")
        print("LIVE-FILE docx " + data.base64EncodedString())   // checked with python-docx outside the CI
        let listing = try ZipReader.list(data)
        let paths = Set(listing.map(\.path))
        for required in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/_rels/document.xml.rels"] {
            XCTAssertTrue(paths.contains(required), required)
        }
        for entry in listing {
            let xml = try ZipReader.extract(data, entry)
            XCTAssertTrue(XMLParser(data: xml).parse(), "\(entry.path) is not well-formed XML")
        }
        let document = String(decoding: try ZipReader.extract(data, listing.first { $0.path == "word/document.xml" }!), as: UTF8.self)
        XCTAssertTrue(document.contains(#"<w:pStyle w:val="Heading1"/>"#))
        XCTAssertTrue(document.contains("<w:tbl>"))
        XCTAssertTrue(document.contains("Firma &amp; Co"))
        // Our own analyser reads the text back.
        let report = FileInspector.inspect(name: "CV.docx", data: data)
        XCTAssertEqual(report.kind, "Word document (DOCX)")
        XCTAssertTrue(report.text.contains("Lebenslauf"), report.text)
        XCTAssertTrue(report.text.contains("SmartCode"))
    }

    func testExcelWithSeveralSheets() throws {
        let file = UIFile(header: UIHeader(title: "Budget"), name: "Budget.xlsx", format: .xlsx, content: "",
                          sheets: [.init(name: "Einnahmen", columns: ["Monat", "Betrag"], rows: [["Jan", "100"], ["Feb", "250.5"]]),
                                   .init(name: "Ausgaben", columns: ["Monat", "Betrag"], rows: [["Jan", "80"]])])
        let data = try UIFileBuilder.build(file)
        print("LIVE-FILE xlsx " + data.base64EncodedString())   // checked with openpyxl outside the CI
        let listing = try ZipReader.list(data)
        let paths = Set(listing.map(\.path))
        XCTAssertTrue(paths.contains("xl/worksheets/sheet1.xml"))
        XCTAssertTrue(paths.contains("xl/worksheets/sheet2.xml"))
        for entry in listing { XCTAssertTrue(XMLParser(data: try ZipReader.extract(data, entry)).parse(), entry.path) }
        let report = FileInspector.inspect(name: "Budget.xlsx", data: data)
        XCTAssertTrue(report.text.contains("Sheets: Einnahmen, Ausgaben"), report.text)
        XCTAssertTrue(report.text.contains("Feb"))
        let types = String(decoding: try ZipReader.extract(data, listing.first { $0.path == "[Content_Types].xml" }!), as: UTF8.self)
        XCTAssertTrue(types.contains("/xl/worksheets/sheet2.xml"))
        XCTAssertEqual(types.components(separatedBy: "/xl/worksheets/sheet1.xml").count, 2, "sheet1 declared exactly once")
    }

    func testTextFormatsAndHTML() throws {
        let csv = UIFile(header: UIHeader(), name: "a.csv", format: .csv, content: "", sheets: [.init(name: "S", columns: ["a", "b"], rows: [["1", "x,y"]])])
        XCTAssertEqual(String(decoding: try UIFileBuilder.build(csv), as: UTF8.self).components(separatedBy: "\r\n").first, "a,b")
        let html = UIFile(header: UIHeader(title: "Seite"), name: "s.html", format: .html, content: "# Hallo\n\n<script>alert(1)</script>", sheets: [])
        let out = String(decoding: try UIFileBuilder.build(html), as: UTF8.self)
        XCTAssertTrue(out.contains("<h1>Hallo</h1>"))
        XCTAssertFalse(out.contains("<script>"), "Markdown content is escaped")
        XCTAssertThrowsError(try UIFileBuilder.build(UIFile(header: UIHeader(), name: "x.pdf", format: .pdf, content: "x", sheets: [])))
        XCTAssertTrue(UIFileBuilder.pdfHTML(UIFile(header: UIHeader(), name: "x.pdf", format: .pdf, content: "**fett**", sheets: [])).contains("<strong>fett</strong>"))
    }

    func testMarkdownHTML() {
        let html = MarkdownHTML.render("# T\n\nEins\nZwei\n\n- a\n- b\n\n1. x\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n[Link](https://example.com) [bad](javascript:alert(1))")
        XCTAssertTrue(html.contains("<h1>T</h1>"))
        XCTAssertTrue(html.contains("<p>Eins<br>Zwei</p>"))
        XCTAssertTrue(html.contains("<ul><li>a</li><li>b</li></ul>"))
        XCTAssertTrue(html.contains("<ol><li>x</li></ol>"))
        XCTAssertTrue(html.contains("<th>A</th>"))
        XCTAssertTrue(html.contains(#"<a href="https://example.com">Link</a>"#))
        XCTAssertFalse(html.contains("href=\"javascript"))
    }

    // MARK: Writing, quiz

    func testWritingBlock() {
        guard case .writing(let w)? = single(#"{"type":"email","to":"chef@firma.de","subject":"Urlaub","text":"Hallo,\nich möchte …"}"#) else { return XCTFail() }
        XCTAssertEqual(w.kind, .email)
        XCTAssertEqual(w.subject, "Urlaub")
        XCTAssertEqual(w.recipient, "chef@firma.de")
        XCTAssertNotNil(reason(#"{"type":"writing","text":"  "}"#))
        XCTAssertTrue(UIExport.markdown(.writing(w)).contains("ich möchte"))
    }

    func testQuizAndFlashcards() {
        guard case .quiz(let q)? = single(#"{"type":"quiz","questions":[{"question":"2+2?","options":["3","4"],"answer":1},{"question":"Hauptstadt?","options":["Berlin","Paris"],"answer":"Berlin"},{"question":"X?","options":["a","b","c"],"answer":"C"}]}"#) else { return XCTFail() }
        XCTAssertEqual(q.questions.map(\.answer), [1, 0, 2])
        XCTAssertFalse(q.isFlashcards)
        XCTAssertNotNil(reason(#"{"type":"quiz","questions":[{"question":"?","options":["a","b"],"answer":5}]}"#))
        guard case .quiz(let cards)? = single(#"{"type":"flashcards","cards":[{"front":"Hund","back":"dog"}]}"#) else { return XCTFail() }
        XCTAssertTrue(cards.isFlashcards)
        XCTAssertEqual(UIExport.tabular(.quiz(cards))?.rows, [["Hund", "dog"]])
    }

    // MARK: Calculator chart, area chart

    func testSavingsPlanCalculatorWithLiveChart() {
        let json = #"""
        {"type":"calculator","title":"ETF-Sparplan","inputs":[{"id":"monthly","label":"Monatlich","value":100,"min":0,"max":1000},
         {"id":"rate","label":"Rendite","value":6,"unit":"%"},{"id":"years","label":"Jahre","value":20,"min":1,"max":40}],
         "outputs":[{"id":"r","label":"Monatszins","formula":"rate/100/12","decimals":6},
                    {"id":"final","label":"Endwert","formula":"monthly*((1+r)^(years*12)-1)/r","unit":"€"}],
         "chart":{"variable":"year","from":"0","to":"years","step":1,"style":"area","series":[
            {"name":"Depot","formula":"monthly*((1+r)^(year*12)-1)/r"},{"name":"Eingezahlt","formula":"monthly*12*year"}]}}
        """#
        guard case .calculator(let c)? = single(json) else { return XCTFail(String(describing: UIParser.parse(json))) }
        let chart = try! XCTUnwrap(c.chart)
        XCTAssertEqual(chart.style, .area)
        let values = c.variables(["monthly": 100, "rate": 6, "years": 20])
        let series = chart.points(values)
        XCTAssertEqual(series.count, 2)
        XCTAssertEqual(series[0].points.count, 21)
        XCTAssertEqual(series[1].points.last!.y, 24_000, accuracy: 0.001)
        XCTAssertEqual(series[0].points.last!.y, c.evaluate(["monthly": 100, "rate": 6, "years": 20])[1]!, accuracy: 0.01)
        XCTAssertGreaterThan(series[0].points.last!.y, 46_000)
        // Moving a slider changes the chart without any request.
        let shorter = chart.points(c.variables(["monthly": 100, "rate": 6, "years": 10]))
        XCTAssertEqual(shorter[0].points.count, 11)
        // Unknown variables are rejected.
        XCTAssertNotNil(reason(#"{"type":"calculator","inputs":[{"id":"a","value":1}],"outputs":[{"label":"x","formula":"a"}],"chart":{"variable":"t","series":[{"name":"s","formula":"b*t"}]}}"#))
        // At most 400 points.
        let many = chart.points(c.variables(["monthly": 1, "rate": 5, "years": 100_000]))
        XCTAssertEqual(many[0].points.count, UICalculatorChart.maxPoints)
    }

    func testAreaChart() {
        guard case .lineChart(let l)? = single(#"{"type":"areaChart","series":[{"name":"A","points":[{"x":"1","y":1},{"x":"2","y":3}]}]}"#) else { return XCTFail() }
        XCTAssertTrue(l.area)
        guard case .lineChart(let plain)? = single(#"{"type":"lineChart","series":[{"name":"A","points":[{"x":"1","y":1},{"x":"2","y":3}]}]}"#) else { return XCTFail() }
        XCTAssertFalse(plain.area)
    }

    func testInstructionsDescribeNewComponents() {
        for t in ["\"file\"", "\"writing\"", "\"quiz\"", "\"areaChart\"", "\"chart\""] {
            XCTAssertTrue(DynamicUI.instructions.contains(t), t)
        }
    }
}
