import Foundation

// MARK: - File cards

/// A file the AI created. The model sends the content; SmartCode builds the real file on the device
/// (PDF, Word, Excel, CSV, Markdown, HTML, JSON, SVG, text) – nothing is downloaded or invented.
public struct UIFile: Sendable, Equatable {
    public enum Format: String, Sendable, CaseIterable {
        case pdf, docx, xlsx, csv, md, txt, html, json, svg

        public var displayName: String {
            switch self {
            case .pdf: return "PDF"
            case .docx: return "Word"
            case .xlsx: return "Excel"
            case .csv: return "CSV"
            case .md: return "Markdown"
            case .txt: return String(localized: "Text")
            case .html: return "HTML"
            case .json: return "JSON"
            case .svg: return "SVG"
            }
        }
        /// Formats whose source text the user can edit directly.
        public var editableAsText: Bool { self != .xlsx }
        public var mimeType: String {
            switch self {
            case .pdf: return "application/pdf"
            case .docx: return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            case .xlsx: return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            case .csv: return "text/csv"
            case .md: return "text/markdown"
            case .txt: return "text/plain"
            case .html: return "text/html"
            case .json: return "application/json"
            case .svg: return "image/svg+xml"
            }
        }
    }
    public struct Sheet: Sendable, Equatable {
        public var name: String
        public var columns: [String]
        public var rows: [[String]]
    }
    public var header: UIHeader
    /// Safe file name including the extension, e.g. "Lebenslauf.pdf".
    public var name: String
    public var format: Format
    /// Markdown for PDF/Word, raw text for the other text formats.
    public var content: String
    /// Excel/CSV data (also allowed for PDF/Word: rendered as tables after the text).
    public var sheets: [Sheet]

    /// A safe name: no folders, no control characters, max. 100 characters, extension matching the format.
    public static func safeName(_ raw: String?, title: String?, format: Format) -> String {
        var base = (raw ?? title ?? "SmartCode").components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\0").union(.controlCharacters)).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasPrefix(".") { base.removeFirst() }
        let ext = "." + format.rawValue
        if base.lowercased().hasSuffix(ext) { base = String(base.dropLast(ext.count)) }
        else if let dot = base.lastIndex(of: "."), base.distance(from: dot, to: base.endIndex) <= 6,
                base[dot...].dropFirst().allSatisfy({ $0.isLetter || $0.isNumber }), base[dot...].count > 1 { base = String(base[..<dot]) }
        base = String(base.prefix(100)).trimmingCharacters(in: .whitespaces)
        return (base.isEmpty ? "SmartCode" : base) + ext
    }
}

// MARK: - Writing blocks

/// Text the user will send or reuse (e-mail, letter, application, message, prompt …), shown in an editor.
public struct UIWriting: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable { case email, letter, application, message, post, prompt, document }
    public var header: UIHeader
    public var kind: Kind
    public var subject: String?
    public var recipient: String?
    public var text: String
}

// MARK: - Quiz and flashcards

public struct UIQuiz: Sendable, Equatable {
    public struct Question: Sendable, Equatable {
        public var question: String
        public var options: [String]
        public var answer: Int
        public var explanation: String?
    }
    public struct Card: Sendable, Equatable { public var front: String; public var back: String }
    public var header: UIHeader
    public var questions: [Question]
    public var cards: [Card]
    public var isFlashcards: Bool { questions.isEmpty }
}

// MARK: - Calculator chart

/// A chart computed from the calculator's inputs: every series is a formula of the inputs and the x variable.
/// Recomputed on the device whenever a value changes – no new AI request.
public struct UICalculatorChart: Sendable, Equatable {
    public enum Style: String, Sendable { case line, area, bar }
    public struct Series: Sendable, Equatable { public var name: String; public var formula: UIFormula }
    /// The x variable usable in the series formulas (e.g. "year").
    public var variable: String
    public var from: UIFormula
    public var to: UIFormula
    public var step: Double
    public var series: [Series]
    public var style: Style
    public var xLabel: String?
    public var unit: String?

    public static let maxPoints = 400

    /// Points per series for the current values (non-finite results are skipped).
    public func points(_ values: [String: Double]) -> [(name: String, points: [(x: Double, y: Double)])] {
        guard let start = try? from.evaluate(values), let end = try? to.evaluate(values),
              start.isFinite, end.isFinite, step > 0, end >= start else { return [] }
        let count = min(Self.maxPoints, Int(((end - start) / step).rounded(.down)) + 1)
        return series.map { s in
            var pts: [(x: Double, y: Double)] = []
            for i in 0..<max(0, count) {
                let x = start + Double(i) * step
                var vars = values
                vars[variable] = x
                if let y = try? s.formula.evaluate(vars), y.isFinite { pts.append((x, y)) }
            }
            return (s.name, pts)
        }
    }
}

// MARK: - Parsing

extension UIParser {
    static func file(_ o: Obj, _ header: UIHeader) throws -> UIFile {
        let rawName = o.string("name") ?? o.string("filename") ?? o.string("fileName")
        var formatRaw = (o.string("format") ?? o.string("fileType") ?? "").lowercased().replacingOccurrences(of: ".", with: "")
        if formatRaw.isEmpty, let rawName { formatRaw = (rawName as NSString).pathExtension.lowercased() }
        let aliases = ["word": "docx", "doc": "docx", "excel": "xlsx", "xls": "xlsx", "markdown": "md", "text": "txt", "htm": "html"]
        formatRaw = aliases[formatRaw] ?? formatRaw
        guard let format = UIFile.Format(rawValue: formatRaw) else {
            throw fail(String(localized: "Unsupported file format: \(formatRaw.isEmpty ? "–" : formatRaw)"))
        }
        var sheets: [UIFile.Sheet] = []
        for any in (o.array("sheets") ?? []).prefix(10) {
            let s = try obj(any)
            let columns = (s.array("columns") ?? s.array("header") ?? []).prefix(Limits.columns).map(cellText)
            let rows = (s.array("rows") ?? []).prefix(5_000).map { row in ((row as? [Any]) ?? [row]).prefix(Limits.columns).map(cellText) }
            sheets.append(.init(name: String((s.string("name") ?? "Sheet\(sheets.count + 1)").prefix(31)), columns: Array(columns), rows: rows))
        }
        if sheets.isEmpty, let columns = o.array("columns"), let rows = o.array("rows") {
            sheets.append(.init(name: "Sheet1", columns: columns.prefix(Limits.columns).map(cellText),
                                rows: rows.prefix(5_000).map { row in ((row as? [Any]) ?? [row]).prefix(Limits.columns).map(cellText) }))
        }
        let content = (o.dict["content"] as? String) ?? (o.dict["markdown"] as? String) ?? (o.dict["text"] as? String) ?? ""
        guard content.utf8.count <= 200_000 else { throw fail(String(localized: "File content is too large")) }
        if format == .xlsx || format == .csv {
            guard !sheets.isEmpty || !content.isEmpty else { throw fail(String(localized: "Spreadsheet files need sheets with rows")) }
        } else {
            guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !sheets.isEmpty else {
                throw fail(String(localized: "File without content"))
            }
        }
        if format == .json, !content.isEmpty, (try? JSONSerialization.jsonObject(with: Data(content.utf8), options: [.fragmentsAllowed])) == nil {
            throw fail(String(localized: "The JSON file content is not valid JSON"))
        }
        return UIFile(header: header, name: UIFile.safeName(rawName, title: header.title, format: format), format: format,
                      content: content, sheets: sheets)
    }

    static func writing(_ o: Obj, _ header: UIHeader, type: String) throws -> UIWriting {
        let text = (o.dict["text"] as? String) ?? (o.dict["body"] as? String) ?? (o.dict["content"] as? String) ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw fail(String(localized: "Writing block without text")) }
        guard text.utf8.count <= 100_000 else { throw fail(String(localized: "File content is too large")) }
        var kind = UIWriting.Kind(rawValue: (o.string("kind") ?? o.string("style") ?? "").lowercased()) ?? .document
        if type == "email" || type == "mail" { kind = .email }
        return UIWriting(header: header, kind: kind, subject: o.string("subject"), recipient: o.string("to") ?? o.string("recipient"), text: text)
    }

    static func quiz(_ o: Obj, _ header: UIHeader, type: String) throws -> UIQuiz {
        var questions: [UIQuiz.Question] = []
        for any in (o.array("questions") ?? []).prefix(50) {
            let q = try obj(any)
            guard let text = q.string("question") ?? q.string("q") else { throw fail(String(localized: "Quiz question without text")) }
            let options = (q.array("options") ?? q.array("answers") ?? []).prefix(8).map(cellText).filter { !$0.isEmpty }
            guard options.count >= 2 else { throw fail(String(localized: "Quiz questions need at least two options")) }
            var answer = q.int("answer") ?? q.int("correct") ?? -1
            if answer < 0, let s = q.string("answer") ?? q.string("correct") {
                if let i = options.firstIndex(of: s) { answer = i }
                else if s.count == 1, let letter = s.uppercased().unicodeScalars.first, ("A"..."H").contains(Character(letter)) {
                    answer = Int(letter.value) - 65
                }
            }
            guard options.indices.contains(answer) else { throw fail(String(localized: "Quiz answer must point to one of the options")) }
            questions.append(.init(question: text, options: options, answer: answer, explanation: q.string("explanation")))
        }
        var cards: [UIQuiz.Card] = []
        if questions.isEmpty {
            for any in (o.array("cards") ?? o.array("flashcards") ?? []).prefix(100) {
                let c = try obj(any)
                guard let front = c.string("front") ?? c.string("term") ?? c.string("question"),
                      let back = c.string("back") ?? c.string("definition") ?? c.string("answer") else {
                    throw fail(String(localized: "Flashcards need a front and a back"))
                }
                cards.append(.init(front: front, back: back))
            }
        }
        guard !questions.isEmpty || !cards.isEmpty else { throw fail(String(localized: "Quiz without questions or cards")) }
        return UIQuiz(header: header, questions: questions, cards: cards)
    }

    /// Optional chart of a calculator; formulas may use inputs, output ids and the x variable.
    static func calculatorChart(_ o: Obj, known: Set<String>) throws -> UICalculatorChart? {
        guard let any = o.dict["chart"] else { return nil }
        let c = try obj(any)
        let variable = c.string("variable") ?? c.string("x") ?? "x"
        guard variable.range(of: #"^[A-Za-z_][A-Za-z0-9_]{0,40}$"#, options: .regularExpression) != nil else {
            throw fail(String(localized: "Calculator inputs need an id made of letters, digits or _"))
        }
        func formula(_ key: String, default value: String) throws -> UIFormula {
            let source = c.string(key) ?? value
            let f: UIFormula
            do { f = try UIFormula(source) } catch { throw fail(String(localized: "Invalid formula: \(source)")) }
            let unknown = f.variables.subtracting(known)
            guard unknown.isEmpty else { throw fail(String(localized: "Formula uses unknown values: \(unknown.sorted().joined(separator: ", "))")) }
            return f
        }
        let from = try formula("from", default: "0")
        let to = try formula("to", default: "10")
        let step = c.double("step") ?? 1
        guard step > 0 else { throw fail(String(localized: "The chart step must be positive")) }
        var series: [UICalculatorChart.Series] = []
        for item in (c.array("series") ?? []).prefix(6) {
            let s = try obj(item)
            guard let source = s.string("formula") ?? s.string("y") else { throw fail(String(localized: "Calculator outputs need a formula")) }
            let f: UIFormula
            do { f = try UIFormula(source) } catch { throw fail(String(localized: "Invalid formula: \(source)")) }
            let unknown = f.variables.subtracting(known.union([variable]))
            guard unknown.isEmpty else { throw fail(String(localized: "Formula uses unknown values: \(unknown.sorted().joined(separator: ", "))")) }
            series.append(.init(name: s.string("name") ?? s.string("label") ?? source, formula: f))
        }
        guard !series.isEmpty else { throw fail(String(localized: "Calculator chart without series")) }
        let style = UICalculatorChart.Style(rawValue: (c.string("style") ?? c.string("type") ?? "line").lowercased()) ?? .line
        return UICalculatorChart(variable: variable, from: from, to: to, step: step, series: series, style: style,
                                 xLabel: c.string("xLabel") ?? c.string("label"), unit: c.string("unit"))
    }
}

// MARK: - Building the real files

public enum UIFileBuilder {
    public enum BuildError: Error, Equatable { case needsDevice }

    /// The file's bytes. PDF is rendered by the app (UIKit), every other format here.
    public static func build(_ file: UIFile) throws -> Data {
        switch file.format {
        case .pdf: throw BuildError.needsDevice
        case .docx: return docx(markdown: file.content, sheets: file.sheets, title: file.header.title)
        case .xlsx:
            let sheets = file.sheets.isEmpty ? [csvSheet(file.content)] : file.sheets
            return xlsx(sheets)
        case .csv:
            if let sheet = file.sheets.first { return Data(UIExport.csv(.init(header: sheet.columns, rows: sheet.rows)).utf8) }
            return Data(file.content.utf8)
        case .md, .txt, .json, .svg:
            return Data(file.content.utf8)
        case .html:
            let content = file.content
            if content.range(of: "<html", options: .caseInsensitive) != nil { return Data(content.utf8) }
            return Data(MarkdownHTML.document(title: file.header.title ?? file.name, body: MarkdownHTML.render(content)).utf8)
        }
    }

    /// HTML for the PDF renderer (Markdown plus tables of the sheets).
    public static func pdfHTML(_ file: UIFile) -> String {
        var body = MarkdownHTML.render(file.content)
        for sheet in file.sheets { body += MarkdownHTML.table(header: sheet.columns, rows: sheet.rows) }
        return MarkdownHTML.document(title: file.header.title ?? file.name, body: body)
    }

    static func csvSheet(_ csv: String) -> UIFile.Sheet {
        let lines = csv.split(whereSeparator: \.isNewline).map(String.init)
        let sep: Character = (lines.first?.filter { $0 == ";" }.count ?? 0) > (lines.first?.filter { $0 == "," }.count ?? 0) ? ";" : ","
        let rows = lines.map { $0.split(separator: sep, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) } }
        return UIFile.Sheet(name: "Sheet1", columns: rows.first ?? [], rows: Array(rows.dropFirst()))
    }

    // MARK: Excel (several sheets)

    public static func xlsx(_ sheets: [UIFile.Sheet]) -> Data {
        guard sheets.count > 1 else {
            let s = sheets.first ?? UIFile.Sheet(name: "Sheet1", columns: [], rows: [])
            return UIExport.xlsx(.init(header: s.columns, rows: s.rows), sheetName: s.name)
        }
        // Several sheets: build each one with the single-sheet writer and merge the worksheet parts.
        var entries: [String: Data] = [:]
        var sheetXML: [Data] = []
        for s in sheets {
            let single = UIExport.xlsx(.init(header: s.columns, rows: s.rows), sheetName: s.name)
            guard let list = try? ZipReader.list(single) else { continue }
            for e in list where !e.isDirectory {
                guard let data = try? ZipReader.extract(single, e) else { continue }
                if e.path == "xl/worksheets/sheet1.xml" { sheetXML.append(data) } else if entries[e.path] == nil { entries[e.path] = data }
            }
        }
        func esc(_ s: String) -> String { MarkdownHTML.escape(s) }
        let names = sheets.prefix(sheetXML.count).enumerated().map { i, s -> (Int, String) in
            let clean = String(s.name.filter { !"[]:*?/\\".contains($0) }.prefix(31))
            return (i + 1, esc(clean.isEmpty ? "Sheet\(i + 1)" : clean))
        }
        entries["xl/workbook.xml"] = Data(("""
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>
        """ + names.map { #"<sheet name="\#($0.1)" sheetId="\#($0.0)" r:id="rId\#($0.0)"/>"# }.joined() + "</sheets></workbook>").utf8)
        entries["xl/_rels/workbook.xml.rels"] = Data(("""
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        """ + names.map { #"<Relationship Id="rId\#($0.0)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet\#($0.0).xml"/>"# }.joined()
            + #"<Relationship Id="rId\#(names.count + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>"#
            + "</Relationships>").utf8)
        if let types = entries["[Content_Types].xml"].map({ String(decoding: $0, as: UTF8.self) }) {
            let sheetTypes = names.map { #"<Override PartName="/xl/worksheets/sheet\#($0.0).xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>"# }.joined()
            let cleaned = types.replacingOccurrences(of: #"<Override PartName="/xl/worksheets/sheet1.xml"[^>]*/>"#, with: "", options: .regularExpression)
            entries["[Content_Types].xml"] = Data(cleaned.replacingOccurrences(of: "</Types>", with: sheetTypes + "</Types>").utf8)
        }
        for (i, xml) in sheetXML.enumerated() { entries["xl/worksheets/sheet\(i + 1).xml"] = xml }
        let order = ["[Content_Types].xml"] + entries.keys.filter { $0 != "[Content_Types].xml" }.sorted()
        return ZipArchive.make(order.compactMap { path in entries[path].map { ZipArchive.Entry(path: path, data: $0) } })
    }

    // MARK: Word (.docx) from Markdown

    public static func docx(markdown: String, sheets: [UIFile.Sheet] = [], title: String? = nil) -> Data {
        var body = ""
        var tableLines: [String] = []
        func flushTable() {
            guard !tableLines.isEmpty else { return }
            let rows = tableLines.map { line -> [String] in
                var t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("|") { t.removeFirst() }
                if t.hasSuffix("|") { t.removeLast() }
                return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            }.filter { !$0.allSatisfy { $0.range(of: #"^:?-{2,}:?$"#, options: .regularExpression) != nil } }
            if let head = rows.first { body += docxTable(header: head, rows: Array(rows.dropFirst())) }
            tableLines = []
        }
        var inCode = false
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { flushTable(); inCode.toggle(); continue }
            if inCode { body += paragraph(runs: [run(raw, mono: true)]); continue }
            if line.hasPrefix("|") { tableLines.append(line); continue }
            flushTable()
            if line.isEmpty { continue }
            if let level = headingLevel(line) {
                body += paragraph(runs: inlineRuns(String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)), style: "Heading\(level)")
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                body += paragraph(runs: [run("•\t")] + inlineRuns(String(line.dropFirst(2))), style: "ListParagraph")
            } else if let m = line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) {
                body += paragraph(runs: [run(String(line[m]).trimmingCharacters(in: .whitespaces) + "\t")] + inlineRuns(String(line[m.upperBound...])),
                                  style: "ListParagraph")
            } else if line.hasPrefix("> ") {
                body += paragraph(runs: inlineRuns(String(line.dropFirst(2))), style: "Quote")
            } else if line == "---" || line == "***" {
                body += #"<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" w:color="BBBBBB"/></w:pBdr></w:pPr></w:p>"#
            } else {
                body += paragraph(runs: inlineRuns(line))
            }
        }
        flushTable()
        for sheet in sheets { body += docxTable(header: sheet.columns, rows: sheet.rows) }

        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1418" w:right="1418" w:bottom="1134" w:left="1418" w:header="709" w:footer="709" w:gutter="0"/></w:sectPr></w:body></w:document>
        """
        let styles = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/><w:sz w:val="22"/><w:lang w:val="de-DE"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
        <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="240" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="36"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="200" w:after="80"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="28"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="160" w:after="60"/><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:sz w:val="24"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:pPr><w:tabs><w:tab w:val="left" w:pos="360"/></w:tabs><w:spacing w:after="60"/><w:ind w:left="360" w:hanging="360"/></w:pPr></w:style>
        <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:ind w:left="567"/></w:pPr><w:rPr><w:i/><w:color w:val="555555"/></w:rPr></w:style>
        <w:style w:type="table" w:styleId="Grid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:color="BFBFBF"/><w:left w:val="single" w:sz="4" w:color="BFBFBF"/><w:bottom w:val="single" w:sz="4" w:color="BFBFBF"/><w:right w:val="single" w:sz="4" w:color="BFBFBF"/><w:insideH w:val="single" w:sz="4" w:color="BFBFBF"/><w:insideV w:val="single" w:sz="4" w:color="BFBFBF"/></w:tblBorders><w:tblCellMar><w:left w:w="100" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>
        </w:styles>
        """
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
        """
        let docRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
        """
        let core = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>\(MarkdownHTML.escape(title ?? ""))</dc:title><dc:creator>SmartCode</dc:creator></cp:coreProperties>
        """
        return ZipArchive.make([
            .init(path: "[Content_Types].xml", data: Data(contentTypes.utf8)),
            .init(path: "_rels/.rels", data: Data(rels.utf8)),
            .init(path: "docProps/core.xml", data: Data(core.utf8)),
            .init(path: "word/document.xml", data: Data(document.utf8)),
            .init(path: "word/styles.xml", data: Data(styles.utf8)),
            .init(path: "word/_rels/document.xml.rels", data: Data(docRels.utf8)),
        ])
    }

    static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return min(3, hashes)
    }

    static func run(_ text: String, bold: Bool = false, italic: Bool = false, mono: Bool = false) -> String {
        var props = ""
        if bold { props += "<w:b/>" }
        if italic { props += "<w:i/>" }
        if mono { props += #"<w:rFonts w:ascii="Menlo" w:hAnsi="Menlo"/><w:sz w:val="19"/>"# }
        let parts = text.components(separatedBy: "\t").map { #"<w:t xml:space="preserve">\#(MarkdownHTML.escape($0))</w:t>"# }
        return "<w:r>" + (props.isEmpty ? "" : "<w:rPr>\(props)</w:rPr>") + parts.joined(separator: "<w:tab/>") + "</w:r>"
    }

    static func paragraph(runs: [String], style: String? = nil) -> String {
        "<w:p>" + (style.map { #"<w:pPr><w:pStyle w:val="\#($0)"/></w:pPr>"# } ?? "") + runs.joined() + "</w:p>"
    }

    /// **bold**, *italic* / _italic_ and `code` inside a line.
    static func inlineRuns(_ text: String) -> [String] {
        var runs: [String] = []
        var buffer = ""
        var bold = false, italic = false, code = false
        var chars = Array(text)
        // Links [text](url) keep their text.
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) {
            let ns = text as NSString
            chars = Array(regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "$1"))
        }
        func flush() { if !buffer.isEmpty { runs.append(run(buffer, bold: bold, italic: italic, mono: code)); buffer = "" } }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "`" { flush(); code.toggle(); i += 1; continue }
            if !code, c == "*", i + 1 < chars.count, chars[i + 1] == "*" { flush(); bold.toggle(); i += 2; continue }
            if !code, c == "*" || (c == "_" && (i == 0 || chars[i - 1] == " " || (i + 1 < chars.count && chars[i + 1] == " ") || i + 1 == chars.count)) {
                flush(); italic.toggle(); i += 1; continue
            }
            buffer.append(c)
            i += 1
        }
        flush()
        return runs
    }

    static func docxTable(header: [String], rows: [[String]]) -> String {
        func cell(_ text: String, bold: Bool) -> String {
            "<w:tc><w:tcPr><w:tcW w:w=\"0\" w:type=\"auto\"/>" + (bold ? #"<w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/>"# : "") + "</w:tcPr>"
                + paragraph(runs: bold ? [run(text, bold: true)] : inlineRuns(text)) + "</w:tc>"
        }
        let width = max(header.count, rows.map(\.count).max() ?? 0)
        guard width > 0 else { return "" }
        func padded(_ r: [String]) -> [String] { r + Array(repeating: "", count: max(0, width - r.count)) }
        var xml = #"<w:tbl><w:tblPr><w:tblStyle w:val="Grid"/><w:tblW w:w="5000" w:type="pct"/></w:tblPr><w:tblGrid>"#
        xml += String(repeating: "<w:gridCol/>", count: width) + "</w:tblGrid>"
        if !header.isEmpty { xml += "<w:tr>" + padded(header).map { cell($0, bold: true) }.joined() + "</w:tr>" }
        for r in rows.prefix(5_000) { xml += "<w:tr>" + padded(Array(r.prefix(width))).map { cell($0, bold: false) }.joined() + "</w:tr>" }
        return xml + "</w:tbl>" + paragraph(runs: [])
    }
}

// MARK: - Markdown → HTML (for PDF and HTML files)

public enum MarkdownHTML {
    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    public static func document(title: String, body: String) -> String {
        """
        <!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title><style>
        body{font-family:-apple-system,"Helvetica Neue",Arial,sans-serif;font-size:11pt;line-height:1.45;color:#1d1d1f;margin:0;padding:0}
        h1{font-size:20pt;margin:0 0 10pt}h2{font-size:15pt;margin:16pt 0 6pt}h3{font-size:12.5pt;margin:12pt 0 4pt}
        p{margin:0 0 7pt}ul,ol{margin:0 0 8pt 18pt;padding:0}li{margin:0 0 3pt}blockquote{margin:0 0 8pt;padding-left:10pt;border-left:3px solid #ccc;color:#555}
        table{border-collapse:collapse;width:100%;margin:6pt 0 10pt;font-size:10pt}th,td{border:1px solid #c8c8c8;padding:4pt 6pt;text-align:left;vertical-align:top}th{background:#f2f2f2}
        code{font-family:Menlo,monospace;font-size:9.5pt;background:#f4f4f4;padding:0 2pt}pre{font-family:Menlo,monospace;font-size:9pt;background:#f6f6f6;padding:6pt;white-space:pre-wrap}
        hr{border:0;border-top:1px solid #ddd;margin:10pt 0}a{color:#0a58ca;text-decoration:none}
        </style></head><body>\(body)</body></html>
        """
    }

    public static func table(header: [String], rows: [[String]]) -> String {
        var html = "<table>"
        if !header.isEmpty { html += "<tr>" + header.map { "<th>\(inline($0))</th>" }.joined() + "</tr>" }
        for r in rows.prefix(5_000) { html += "<tr>" + r.map { "<td>\(inline($0))</td>" }.joined() + "</tr>" }
        return html + "</table>"
    }

    /// Block-level Markdown: headings, paragraphs, lists, quotes, code blocks, tables, rules.
    public static func render(_ markdown: String) -> String {
        var html = ""
        var paragraph: [String] = []
        var list: (ordered: Bool, items: [String])?
        var table: [String] = []
        var code: [String]?
        func flushParagraph() { if !paragraph.isEmpty { html += "<p>" + paragraph.map(inline).joined(separator: "<br>") + "</p>"; paragraph = [] } }
        func flushList() {
            if let l = list { html += (l.ordered ? "<ol>" : "<ul>") + l.items.map { "<li>\(inline($0))</li>" }.joined() + (l.ordered ? "</ol>" : "</ul>"); list = nil }
        }
        func flushTable() {
            guard !table.isEmpty else { return }
            let rows = table.map { line -> [String] in
                var t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("|") { t.removeFirst() }
                if t.hasSuffix("|") { t.removeLast() }
                return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            }.filter { !$0.allSatisfy { $0.range(of: #"^:?-{2,}:?$"#, options: .regularExpression) != nil } }
            html += Self.table(header: rows.first ?? [], rows: Array(rows.dropFirst()))
            table = []
        }
        func flushAll() { flushParagraph(); flushList(); flushTable() }
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { html += "<pre>" + escape(c.joined(separator: "\n")) + "</pre>"; code = nil } else { flushAll(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.hasPrefix("|") { flushParagraph(); flushList(); table.append(line); continue }
            flushTable()
            if line.isEmpty { flushParagraph(); flushList(); continue }
            if let level = UIFileBuilder.headingLevel(line) {
                flushAll()
                let hashes = line.prefix { $0 == "#" }.count
                html += "<h\(level)>" + inline(String(line.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)) + "</h\(level)>"
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flushParagraph()
                if list?.ordered == true { flushList() }
                list = (false, (list?.items ?? []) + [String(line.dropFirst(2))])
            } else if let m = line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) {
                flushParagraph()
                if list?.ordered == false { flushList() }
                list = (true, (list?.items ?? []) + [String(line[m.upperBound...])])
            } else if line.hasPrefix("> ") {
                flushAll(); html += "<blockquote>" + inline(String(line.dropFirst(2))) + "</blockquote>"
            } else if line == "---" || line == "***" {
                flushAll(); html += "<hr>"
            } else {
                flushList()
                paragraph.append(line)
            }
        }
        if let c = code { html += "<pre>" + escape(c.joined(separator: "\n")) + "</pre>" }
        flushAll()
        return html
    }

    /// Inline Markdown on escaped text: **bold**, *italic*, `code`, [links](https://…) (http/https/mailto only).
    public static func inline(_ text: String) -> String {
        var s = escape(text)
        func replace(_ pattern: String, _ template: String) {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        replace(#"`([^`]+)`"#, "<code>$1</code>")
        replace(#"\*\*([^*]+)\*\*"#, "<strong>$1</strong>")
        replace(#"(^|[^*])\*([^*\s][^*]*)\*"#, "$1<em>$2</em>")
        replace(#"\[([^\]]+)\]\(((?:https?|mailto):[^)\s]+)\)"#, "<a href=\"$2\">$1</a>")
        return s
    }
}
