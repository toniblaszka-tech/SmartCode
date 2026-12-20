import Foundation

/// Export of components as CSV, Excel (.xlsx), Markdown and JSON. Uses only the validated data.
public enum UIExport {
    public struct Tabular: Sendable, Equatable {
        public var header: [String]
        public var rows: [[String]]
        public init(header: [String], rows: [[String]]) { self.header = header; self.rows = rows }
    }

    /// Table view of a component (nil for components without tabular data).
    public static func tabular(_ c: UIComponent) -> Tabular? {
        switch c {
        case .table(let t): return Tabular(header: t.columns, rows: t.rows)
        case .barChart(let b):
            if b.hasGroups { return Tabular(header: ["label", "group", "value"], rows: b.data.map { [$0.label, $0.group ?? "", num($0.value)] }) }
            return Tabular(header: ["label", "value" + unit(b.unit)], rows: b.data.map { [$0.label, num($0.value)] })
        case .pieChart(let p):
            let total = p.total
            return Tabular(header: ["label", "value" + unit(p.unit), "share %"],
                           rows: p.data.map { [$0.label, num($0.value), total > 0 ? num(($0.value / total * 1000).rounded() / 10) : ""] })
        case .lineChart(let l):
            var rows: [[String]] = []
            for s in l.series { for p in s.points { rows.append([s.name, p.label, num(p.value)]) } }
            return Tabular(header: ["series", l.xLabel ?? "x", (l.yLabel ?? "value") + unit(l.unit)], rows: rows)
        case .statistics(let s): return Tabular(header: ["label", "value", "change", "note"], rows: s.items.map { [$0.label, $0.value, $0.delta ?? "", $0.note ?? ""] })
        case .comparison(let c): return Tabular(header: [""] + c.items, rows: c.rows.map { [$0.label] + $0.values })
        case .timeline(let t): return Tabular(header: ["date", "title", "detail"], rows: t.events.map { [$0.date, $0.title, $0.detail ?? ""] })
        case .map(let m): return Tabular(header: ["name", "latitude", "longitude", "value", "detail"],
                                         rows: m.places.map { [$0.name, num($0.latitude), num($0.longitude), $0.value.map(num) ?? "", $0.detail ?? ""] })
        case .sources(let s): return Tabular(header: ["title", "url", "publisher", "published", "accessed", "quality"],
                                             rows: s.sources.map { [$0.title, $0.url.absoluteString, $0.publisher ?? "", $0.published ?? "", $0.accessed ?? "", $0.quality?.rawValue ?? ""] })
        case .checklist(let c): return Tabular(header: ["item", "done"], rows: c.items.map { [$0.text, $0.checked ? "yes" : "no"] })
        case .progress(let p): return Tabular(header: ["label", "percent"], rows: p.items.map { [$0.label, num(($0.fraction * 1000).rounded() / 10)] })
        case .infoCard(let i): return Tabular(header: ["field", "value"], rows: i.fields.map { [$0.label, $0.value] })
        case .file(let f):
            guard let sheet = f.sheets.first else { return nil }
            return Tabular(header: sheet.columns, rows: sheet.rows)
        case .quiz(let q):
            if q.isFlashcards { return Tabular(header: ["front", "back"], rows: q.cards.map { [$0.front, $0.back] }) }
            return Tabular(header: ["question", "answer", "explanation"],
                           rows: q.questions.map { [$0.question, $0.options[$0.answer], $0.explanation ?? ""] })
        case .text, .calculator, .accordion, .form, .code, .scene3d, .writing: return nil
        }
    }

    private static func unit(_ u: String?) -> String { u.map { " (\($0))" } ?? "" }

    static func num(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        return String(v)
    }

    // MARK: CSV

    public static func csv(_ t: Tabular) -> String {
        func esc(_ s: String) -> String {
            var v = s
            // Spreadsheet formula injection guard.
            if let f = v.first, "=+-@".contains(f), Double(v) == nil { v = "'" + v }
            if v.contains(",") || v.contains("\"") || v.contains("\n") || v.contains("\r") {
                return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return v
        }
        return ([t.header] + t.rows).map { $0.map(esc).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: XLSX (minimal Office Open XML workbook, inline strings, numbers as numbers)

    public static func xlsx(_ t: Tabular, sheetName: String = "SmartCode") -> Data {
        func xml(_ s: String) -> String {
            var out = ""
            for scalar in s.unicodeScalars {
                switch scalar {
                case "&": out += "&amp;"
                case "<": out += "&lt;"
                case ">": out += "&gt;"
                case "\"": out += "&quot;"
                default:
                    // XML 1.0 forbids most control characters.
                    if scalar.value < 0x20 && scalar != "\n" && scalar != "\t" && scalar != "\r" { continue }
                    out.unicodeScalars.append(scalar)
                }
            }
            return out
        }
        func col(_ i: Int) -> String {
            var n = i + 1, s = ""
            while n > 0 { let r = (n - 1) % 26; s = String(Character(UnicodeScalar(UInt8(65 + r)))) + s; n = (n - 1) / 26 }
            return s
        }
        var sheet = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, row) in ([t.header] + t.rows).enumerated() {
            sheet += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() {
                let ref = "\(col(c))\(r + 1)"
                if r > 0, let d = Double(value), d.isFinite, value.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil {
                    sheet += "<c r=\"\(ref)\"><v>\(value)</v></c>"
                } else {
                    sheet += "<c r=\"\(ref)\" t=\"inlineStr\"" + (r == 0 ? " s=\"1\"" : "") + "><is><t xml:space=\"preserve\">\(xml(value))</t></is></c>"
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"
        let name = xml(String(sheetName.filter { !"[]:*?/\\".contains($0) }.prefix(31)))
        let files: [(String, String)] = [
            ("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>"#),
            ("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name=""# + name + #"" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>"#),
            ("xl/styles.xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf/></cellStyleXfs><cellXfs count="2"><xf fontId="0"/><xf fontId="1" applyFont="1"/></cellXfs></styleSheet>"#),
            ("xl/worksheets/sheet1.xml", sheet),
        ]
        return ZipArchive.make(files.map { ZipArchive.Entry(path: $0.0, data: Data($0.1.utf8)) })
    }

    // MARK: Markdown

    public static func markdown(_ c: UIComponent) -> String {
        var out: [String] = []
        let h = c.header
        if let title = h.title { out.append("### \(title)") }
        if let sub = h.subtitle { out.append(sub) }
        switch c {
        case .text(let md): out.append(md)
        case .accordion(let a): for s in a.sections { out.append("**\(s.title)**\n\n\(s.markdown)") }
        case .calculator(let calc):
            let values = Dictionary(uniqueKeysWithValues: calc.inputs.map { ($0.id, $0.value) })
            out.append(calc.inputs.map { "- \($0.label): \(num($0.value))\($0.unit.map { " " + $0 } ?? "")" }.joined(separator: "\n"))
            let results = calc.evaluate(values)
            out.append(zip(calc.outputs, results).map { o, r in "- **\(o.label)** = \(r.map { String(format: "%.\(o.decimals)f", $0) } ?? "–")\(o.unit.map { " " + $0 } ?? "") (`\(o.formula.source)`)" }.joined(separator: "\n"))
        case .form(let f): out.append(f.fields.map { "- \($0.label)" }.joined(separator: "\n"))
        case .code(let code): out.append("```\(code.language ?? "")\n\(code.code)\n```")
        case .sources(let s):
            out.append(s.sources.enumerated().map { i, src in
                "\(i + 1). [\(src.title)](\(src.url.absoluteString))" + [src.publisher, src.published].compactMap { $0 }.map { " – \($0)" }.joined()
            }.joined(separator: "\n"))
        case .checklist(let c): out.append(c.items.map { "- [\($0.checked ? "x" : " ")] \($0.text)" }.joined(separator: "\n"))
        case .writing(let w):
            if let subject = w.subject { out.append("**\(String(localized: "Subject")):** \(subject)") }
            out.append(w.text)
        case .file(let f):
            out.append("📄 \(f.name)")
            if !f.content.isEmpty { out.append(f.content) }
            for sheet in f.sheets { out.append(markdownTable(.init(header: sheet.columns, rows: sheet.rows))) }
        case .quiz(let q) where !q.isFlashcards:
            out.append(q.questions.enumerated().map { i, question in
                "\(i + 1). \(question.question)\n" + question.options.enumerated().map { j, o in "   - \(j == question.answer ? "**\(o)** ✓" : o)" }.joined(separator: "\n")
            }.joined(separator: "\n"))
        default:
            if let t = tabular(c) { out.append(markdownTable(t)) }
        }
        if case .infoCard(let i) = c, let md = i.markdown { out.append(md) }
        if let note = h.footnote { out.append("_\(note)_") }
        return out.joined(separator: "\n\n")
    }

    public static func markdownTable(_ t: Tabular) -> String {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        let head = "| " + t.header.map(cell).joined(separator: " | ") + " |"
        let sep = "|" + t.header.map { _ in " --- " }.joined(separator: "|") + "|"
        let rows = t.rows.map { "| " + $0.map(cell).joined(separator: " | ") + " |" }
        return ([head, sep] + rows).joined(separator: "\n")
    }

    /// File-name friendly title.
    public static func fileName(_ c: UIComponent, ext: String) -> String {
        let base = (c.header.title ?? c.typeName).components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
            .trimmingCharacters(in: .whitespaces)
        return String((base.isEmpty ? "SmartCode" : base).prefix(60)) + "." + ext
    }
}
