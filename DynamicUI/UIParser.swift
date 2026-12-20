import Foundation

/// Validates `smartui` blocks. Each component is checked against the schema (required fields,
/// types, sizes, finite numbers, http(s) links, coordinate ranges, safe formulas). Invalid parts
/// become `.invalid` with a reason so the app can show a text fallback instead.
public enum UIParser {
    public enum Limits {
        public static let rows = 500
        public static let columns = 30
        public static let points = 2_000
        public static let series = 12
        public static let slices = 24
        public static let items = 200
        public static let text = 20_000
        public static let cell = 2_000
        public static let componentsPerBlock = 12
    }

    /// Parses one fenced block. Never throws: problems become `.invalid` entries.
    public static func parse(_ raw: String) -> [UIParsed] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [.invalid(reason: String(localized: "Empty component"), raw: raw)] }
        guard trimmed.utf8.count <= DynamicUI.maxBlockBytes else {
            return [.invalid(reason: String(localized: "Component data is too large"), raw: String(trimmed.prefix(2_000)))]
        }
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: Data(Self.repairJSON(trimmed).utf8), options: [.fragmentsAllowed])
        } catch {
            return [.invalid(reason: String(localized: "Invalid JSON"), raw: trimmed)]
        }
        var objects: [Any]
        if let array = json as? [Any] {
            objects = array
        } else if let dict = json as? [String: Any], let list = dict["components"] as? [Any] {
            objects = list
        } else {
            objects = [json]
        }
        if objects.count > Limits.componentsPerBlock { objects = Array(objects.prefix(Limits.componentsPerBlock)) }
        return objects.map { item in
            guard let dict = item as? [String: Any] else {
                return .invalid(reason: String(localized: "A component must be a JSON object"), raw: describe(item))
            }
            do { return .component(try component(Obj(dict))) }
            catch let e as ValidationError { return .invalid(reason: e.message, raw: describe(dict)) }
            catch { return .invalid(reason: error.localizedDescription, raw: describe(dict)) }
        }
    }

    /// Removes trailing commas and code-fence remnants models sometimes produce.
    static func repairJSON(_ s: String) -> String {
        var t = s
        if t.hasPrefix("json\n") { t = String(t.dropFirst(5)) }
        t = t.replacingOccurrences(of: #",\s*([\]}])"#, with: "$1", options: .regularExpression)
        return t
    }

    static func describe(_ any: Any) -> String {
        guard JSONSerialization.isValidJSONObject(any),
              let data = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return String(describing: any) }
        return s
    }

    struct ValidationError: Error { let message: String }

    static func fail(_ message: String) -> ValidationError { ValidationError(message: message) }

    // MARK: Component dispatch

    static func component(_ o: Obj) throws -> UIComponent {
        let type = (o.string("type") ?? o.string("component") ?? "").lowercased()
            .replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        let header = UIHeader(title: o.string("title"), subtitle: o.string("subtitle") ?? o.string("description"),
                              footnote: o.string("footnote") ?? o.string("source") ?? o.string("note"))
        switch type {
        case "text", "markdown":
            guard let md = o.string("markdown") ?? o.string("text") ?? o.string("content"), !md.isEmpty else {
                throw fail(String(localized: "Text component without text"))
            }
            return .text(String(md.prefix(Limits.text)))
        case "table", "datatable":
            return .table(try table(o, header))
        case "barchart", "bar", "histogram", "horizontalbarchart", "verticalbarchart":
            var orientation: UIBarChart.Orientation = type == "verticalbarchart" ? .vertical : .horizontal
            if let raw = o.string("orientation")?.lowercased(), let v = UIBarChart.Orientation(rawValue: raw) { orientation = v }
            let data = try points(o.array("data") ?? o.array("bars") ?? o.array("values"), max: 200)
            return .barChart(UIBarChart(header: header, orientation: orientation, unit: o.string("unit"), data: data))
        case "linechart", "line", "areachart", "area":
            var chart = try lineChart(o, header)
            chart.area = type == "areachart" || type == "area" || o.string("style")?.lowercased() == "area"
            return .lineChart(chart)
        case "file", "download", "attachment", "generatedfile":
            return .file(try file(o, header))
        case "writing", "writingblock", "email", "mail", "draft", "letter", "editor":
            return .writing(try writing(o, header, type: type))
        case "quiz", "flashcards", "flashcard", "cards", "learningcards":
            return .quiz(try quiz(o, header, type: type))
        case "piechart", "pie", "donut", "donutchart":
            let data = try points(o.array("data") ?? o.array("slices"), max: Limits.slices)
            guard data.allSatisfy({ $0.value >= 0 }) else { throw fail(String(localized: "Pie chart values must not be negative")) }
            guard data.contains(where: { $0.value > 0 }) else { throw fail(String(localized: "Pie chart needs at least one positive value")) }
            return .pieChart(UIPieChart(header: header, unit: o.string("unit"), data: data))
        case "statisticcard", "statistics", "stats", "kpi", "metrics", "statistic":
            return .statistics(try statistics(o, header))
        case "comparison", "comparisontable", "productcomparison":
            return .comparison(try comparison(o, header))
        case "timeline":
            let events = try (o.array("events") ?? o.array("items") ?? []).prefix(Limits.items).map { any -> UITimelineEvent in
                let e = try obj(any)
                guard let date = e.string("date") ?? e.string("time") ?? e.string("year"),
                      let title = e.string("title") ?? e.string("event") else {
                    throw fail(String(localized: "Timeline events need a date and a title"))
                }
                return UITimelineEvent(date: date, title: title, detail: e.string("detail") ?? e.string("description"))
            }
            guard !events.isEmpty else { throw fail(String(localized: "Timeline without events")) }
            return .timeline(UITimeline(header: header, events: Array(events)))
        case "map", "geomap":
            let places = try (o.array("places") ?? o.array("markers") ?? o.array("locations") ?? []).prefix(Limits.items).map { any -> UIPlace in
                let p = try obj(any)
                guard let name = p.string("name") ?? p.string("title"),
                      let lat = p.double("lat") ?? p.double("latitude"),
                      let lon = p.double("lon") ?? p.double("lng") ?? p.double("longitude") else {
                    throw fail(String(localized: "Map places need a name, latitude and longitude"))
                }
                guard (-90...90).contains(lat), (-180...180).contains(lon) else {
                    throw fail(String(localized: "Coordinates out of range"))
                }
                return UIPlace(name: name, latitude: lat, longitude: lon, detail: p.string("detail") ?? p.string("description"), value: p.double("value"))
            }
            guard !places.isEmpty else { throw fail(String(localized: "Map without places")) }
            return .map(UIMap(header: header, unit: o.string("unit"), places: Array(places)))
        case "calculator", "calc":
            return .calculator(try calculator(o, header))
        case "sourcecard", "sources", "source", "citations", "references":
            return .sources(try sources(o, header))
        case "checklist", "todo", "tasks":
            let items = try (o.array("items") ?? []).prefix(Limits.items).map { any -> UIChecklist.Item in
                if let s = any as? String { return .init(text: s, checked: false) }
                let i = try obj(any)
                guard let text = i.string("text") ?? i.string("title") ?? i.string("label") else {
                    throw fail(String(localized: "Checklist items need text"))
                }
                return .init(text: text, checked: i.bool("checked") ?? i.bool("done") ?? false)
            }
            guard !items.isEmpty else { throw fail(String(localized: "Checklist without items")) }
            return .checklist(UIChecklist(header: header, items: Array(items)))
        case "accordion", "collapsible", "details", "expandable":
            let sections = try (o.array("sections") ?? o.array("items") ?? []).prefix(60).map { any -> UIAccordion.Section in
                let s = try obj(any)
                guard let title = s.string("title") ?? s.string("label") else { throw fail(String(localized: "Sections need a title")) }
                return .init(title: title, markdown: String((s.string("markdown") ?? s.string("content") ?? s.string("text") ?? "").prefix(Limits.text)))
            }
            guard !sections.isEmpty else { throw fail(String(localized: "Accordion without sections")) }
            return .accordion(UIAccordion(header: header, sections: Array(sections)))
        case "form", "input":
            return .form(try form(o, header))
        case "progress", "progressbar", "progressbars":
            let items = try (o.array("items") ?? o.array("data") ?? []).prefix(60).map { any -> UIProgressItem in
                let i = try obj(any)
                guard let label = i.string("label") ?? i.string("title"), let value = i.double("value") ?? i.double("progress") else {
                    throw fail(String(localized: "Progress items need a label and a value"))
                }
                let total = i.double("total") ?? i.double("max")
                let fraction: Double
                if let total, total > 0 { fraction = value / total }
                else if value > 1 { fraction = value / 100 }
                else { fraction = value }
                return UIProgressItem(label: label, fraction: min(1, max(0, fraction)), valueText: i.string("valueText") ?? i.string("text"))
            }
            guard !items.isEmpty else { throw fail(String(localized: "Progress without items")) }
            return .progress(UIProgressList(header: header, items: Array(items)))
        case "infocard", "card", "info", "document", "factsheet":
            guard header.title != nil else { throw fail(String(localized: "Info cards need a title")) }
            let fields = try (o.array("fields") ?? o.array("facts") ?? []).prefix(40).map { any -> UIInfoCard.Field in
                let f = try obj(any)
                guard let label = f.string("label") ?? f.string("name"), let value = f.string("value") else {
                    throw fail(String(localized: "Card fields need a label and a value"))
                }
                return .init(label: label, value: value)
            }
            let md = (o.string("markdown") ?? o.string("body") ?? o.string("text")).map { String($0.prefix(Limits.text)) }
            guard !fields.isEmpty || md?.isEmpty == false else { throw fail(String(localized: "Info card without content")) }
            return .infoCard(UIInfoCard(header: header, badge: o.string("badge"), fields: Array(fields), markdown: md))
        case "code", "codepreview", "snippet":
            guard let code = o.string("code"), !code.isEmpty else { throw fail(String(localized: "Code component without code")) }
            return .code(UICode(header: header, language: o.string("language") ?? o.string("lang"), code: String(code.prefix(200_000))))
        case "scene3d", "3d", "model3d", "3dmodel", "scene", "3dscene":
            do { return .scene3d(UIScene3D(header: header, block: try Scene3DParser.block(o.dict))) }
            catch let e as Scene3DParser.ParseError { throw fail(e.message) }
        case "":
            throw fail(String(localized: "Component type missing"))
        default:
            throw fail(String(localized: "Unknown component type \"\(type)\""))
        }
    }

    // MARK: Individual components

    static func table(_ o: Obj, _ header: UIHeader) throws -> UITable {
        var columns = (o.array("columns") ?? o.array("headers") ?? o.array("header") ?? []).compactMap { any -> String? in
            if let s = any as? String { return s }
            return (any as? [String: Any]).flatMap { Obj($0).string("title") ?? Obj($0).string("label") ?? Obj($0).string("name") }
        }
        let rawRows = o.array("rows") ?? o.array("data") ?? []
        var rows: [[String]] = []
        for any in rawRows.prefix(Limits.rows) {
            if let list = any as? [Any] {
                rows.append(list.prefix(Limits.columns).map { cellText($0) })
            } else if let dict = any as? [String: Any] {
                if columns.isEmpty { columns = dict.keys.sorted() }
                rows.append(columns.map { cellText(dict[$0] ?? "") })
            } else {
                throw fail(String(localized: "Table rows must be lists or objects"))
            }
        }
        columns = Array(columns.prefix(Limits.columns))
        guard !columns.isEmpty else { throw fail(String(localized: "Table without columns")) }
        guard !rows.isEmpty else { throw fail(String(localized: "Table without rows")) }
        rows = rows.map { r in r.count >= columns.count ? Array(r.prefix(columns.count)) : r + Array(repeating: "", count: columns.count - r.count) }
        return UITable(header: header, columns: columns, rows: rows)
    }

    static func lineChart(_ o: Obj, _ header: UIHeader) throws -> UILineChart {
        var series: [UILineSeries] = []
        if let list = o.array("series") {
            for any in list.prefix(Limits.series) {
                let s = try obj(any)
                let pts = try points(s.array("points") ?? s.array("data") ?? s.array("values"), max: Limits.points, xKey: true)
                series.append(UILineSeries(name: s.string("name") ?? s.string("label") ?? String(localized: "Series \(series.count + 1)"), points: pts))
            }
        } else {
            let pts = try points(o.array("points") ?? o.array("data"), max: Limits.points, xKey: true)
            series.append(UILineSeries(name: o.string("seriesName") ?? header.title ?? "", points: pts))
        }
        guard !series.isEmpty, series.contains(where: { $0.points.count >= 2 }) else {
            throw fail(String(localized: "Line charts need at least two points"))
        }
        return UILineChart(header: header, unit: o.string("unit"), xLabel: o.string("xLabel") ?? o.string("xAxis"),
                           yLabel: o.string("yLabel") ?? o.string("yAxis"), series: series)
    }

    static func statistics(_ o: Obj, _ header: UIHeader) throws -> UIStatistics {
        var list = o.array("items") ?? o.array("stats") ?? o.array("metrics")
        if list == nil, o.string("value") != nil || o.double("value") != nil { list = [o.dict] }
        let items = try (list ?? []).prefix(24).map { any -> UIStatistic in
            let s = try obj(any)
            guard let label = s.string("label") ?? s.string("name") ?? s.string("title"),
                  let value = s.string("value") else { throw fail(String(localized: "Statistics need a label and a value")) }
            var trend = s.string("trend").flatMap { UIStatistic.Trend(rawValue: $0.lowercased()) }
            let delta = s.string("delta") ?? s.string("change")
            if trend == nil, let d = delta?.trimmingCharacters(in: .whitespaces) {
                trend = d.hasPrefix("-") || d.hasPrefix("−") ? .down : d.hasPrefix("+") ? .up : nil
            }
            return UIStatistic(label: label, value: value, delta: delta, trend: trend, note: s.string("note") ?? s.string("description"))
        }
        guard !items.isEmpty else { throw fail(String(localized: "Statistics without values")) }
        return UIStatistics(header: header, items: Array(items))
    }

    static func comparison(_ o: Obj, _ header: UIHeader) throws -> UIComparison {
        let items = (o.array("items") ?? o.array("columns") ?? o.array("products") ?? o.array("options") ?? []).prefix(8).compactMap { any -> String? in
            if let s = any as? String { return s }
            return (any as? [String: Any]).flatMap { Obj($0).string("name") ?? Obj($0).string("title") }
        }
        guard items.count >= 2 else { throw fail(String(localized: "A comparison needs at least two items")) }
        let rows = try (o.array("rows") ?? o.array("criteria") ?? o.array("features") ?? []).prefix(80).map { any -> UIComparison.Row in
            let r = try obj(any)
            guard let label = r.string("label") ?? r.string("criterion") ?? r.string("feature") ?? r.string("name") else {
                throw fail(String(localized: "Comparison rows need a label"))
            }
            let values = (r.array("values") ?? []).map(cellText)
            return .init(label: label, values: Array(values.prefix(items.count)) + Array(repeating: "", count: max(0, items.count - values.count)))
        }
        guard !rows.isEmpty else { throw fail(String(localized: "Comparison without rows")) }
        var highlight = o.int("highlight") ?? o.int("recommended")
        if highlight == nil, let name = o.string("recommended") ?? o.string("winner") { highlight = items.firstIndex(of: name) }
        if let h = highlight, !items.indices.contains(h) { highlight = nil }
        return UIComparison(header: header, items: Array(items), rows: Array(rows), highlight: highlight)
    }

    static func calculator(_ o: Obj, _ header: UIHeader) throws -> UICalculator {
        let inputs = try (o.array("inputs") ?? o.array("variables") ?? []).prefix(16).map { any -> UICalculator.Input in
            let i = try obj(any)
            guard let id = i.string("id") ?? i.string("name"), id.range(of: #"^[A-Za-z_][A-Za-z0-9_]{0,40}$"#, options: .regularExpression) != nil else {
                throw fail(String(localized: "Calculator inputs need an id made of letters, digits or _"))
            }
            let value = i.double("value") ?? i.double("default") ?? 0
            return .init(id: id, label: i.string("label") ?? id, value: value, min: i.double("min"), max: i.double("max"),
                         step: i.double("step"), unit: i.string("unit"))
        }
        guard !inputs.isEmpty else { throw fail(String(localized: "Calculator without inputs")) }
        var known = Set(inputs.map(\.id))
        guard known.count == inputs.count else { throw fail(String(localized: "Calculator input ids must be unique")) }
        var outputs: [UICalculator.Output] = []
        for any in (o.array("outputs") ?? o.array("results") ?? []).prefix(12) {
            let out = try obj(any)
            guard let source = out.string("formula") ?? out.string("expression") else {
                throw fail(String(localized: "Calculator outputs need a formula"))
            }
            let formula: UIFormula
            do { formula = try UIFormula(source) } catch { throw fail(String(localized: "Invalid formula: \(source)")) }
            let unknown = formula.variables.subtracting(known)
            guard unknown.isEmpty else {
                throw fail(String(localized: "Formula uses unknown values: \(unknown.sorted().joined(separator: ", "))"))
            }
            let id = out.string("id")
            if let id { known.insert(id) }
            outputs.append(.init(id: id, label: out.string("label") ?? source, formula: formula, unit: out.string("unit"),
                                 decimals: max(0, min(8, out.int("decimals") ?? 2))))
        }
        guard !outputs.isEmpty else { throw fail(String(localized: "Calculator without results")) }
        let chart = try calculatorChart(o, known: known)
        return UICalculator(header: header, inputs: Array(inputs), outputs: outputs, chart: chart)
    }

    static func sources(_ o: Obj, _ header: UIHeader) throws -> UISources {
        var list = o.array("sources") ?? o.array("items") ?? o.array("links")
        if list == nil, o.string("url") != nil { list = [o.dict] }
        let parsed = (list ?? []).prefix(Limits.items).compactMap { any -> UISource? in
            guard let d = any as? [String: Any] else { return nil }
            let s = Obj(d)
            guard let raw = s.string("url") ?? s.string("link"), let url = safeURL(raw) else { return nil }
            let title = s.string("title") ?? s.string("name") ?? url.host ?? raw
            return UISource(id: s.string("id"), title: title, url: url, publisher: s.string("publisher") ?? s.string("site") ?? url.host,
                            published: s.string("published") ?? s.string("date"), accessed: s.string("accessed") ?? s.string("retrieved"),
                            quality: s.string("quality").flatMap { UISource.Quality(rawValue: $0.lowercased()) },
                            note: s.string("note") ?? s.string("snippet"))
        }
        guard !parsed.isEmpty else { throw fail(String(localized: "No valid source links (http/https)")) }
        return UISources(header: header, sources: Array(parsed))
    }

    static func form(_ o: Obj, _ header: UIHeader) throws -> UIForm {
        let fields = try (o.array("fields") ?? []).prefix(20).map { any -> UIForm.Field in
            let f = try obj(any)
            guard let id = f.string("id") ?? f.string("name") else { throw fail(String(localized: "Form fields need an id")) }
            let kind = UIForm.Kind(rawValue: (f.string("kind") ?? f.string("type") ?? "text").lowercased()) ?? .text
            let options = (f.array("options") ?? []).prefix(30).map(cellText)
            if kind == .choice && options.isEmpty { throw fail(String(localized: "Choice fields need options")) }
            return .init(id: id, label: f.string("label") ?? id, kind: kind, options: Array(options),
                         placeholder: f.string("placeholder"), required: f.bool("required") ?? false)
        }
        guard !fields.isEmpty else { throw fail(String(localized: "Form without fields")) }
        return UIForm(header: header, fields: Array(fields), submitLabel: o.string("submitLabel") ?? o.string("submit"),
                      template: o.string("template") ?? o.string("prompt"))
    }

    /// Data points from `[{label, value}]`, `[[label, value]]` or `{label: value}`.
    static func points(_ list: [Any]?, max: Int, xKey: Bool = false) throws -> [UIDataPoint] {
        guard let list, !list.isEmpty else { throw fail(String(localized: "Chart without data")) }
        var out: [UIDataPoint] = []
        for any in list.prefix(max) {
            if let pair = any as? [Any], pair.count >= 2, let v = number(pair[1]) {
                out.append(UIDataPoint(label: cellText(pair[0]), value: v))
                continue
            }
            let p = try obj(any)
            let label = (xKey ? (p.string("x") ?? p.string("date") ?? p.string("label")) : (p.string("label") ?? p.string("name") ?? p.string("x") ?? p.string("category")))
            guard let label, let value = p.double("value") ?? p.double("y") ?? p.double("count") ?? p.double("amount") else {
                throw fail(String(localized: "Data points need a label and a numeric value"))
            }
            out.append(UIDataPoint(label: label, value: value, group: p.string("group") ?? p.string("series"), note: p.string("note")))
        }
        guard !out.isEmpty else { throw fail(String(localized: "Chart without data")) }
        return out
    }

    // MARK: Helpers

    static func obj(_ any: Any) throws -> Obj {
        guard let d = any as? [String: Any] else { throw fail(String(localized: "Expected a JSON object")) }
        return Obj(d)
    }

    static func number(_ any: Any) -> Double? {
        if let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let s = any as? String { return UINumber.parse(s) }
        return nil
    }

    static func cellText(_ any: Any) -> String {
        if let s = any as? String { return String(s.prefix(Limits.cell)) }
        if let n = any as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "✓" : "—" }
            let d = n.doubleValue
            return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
        }
        if any is NSNull { return "" }
        return String(String(describing: any).prefix(Limits.cell))
    }

    /// Only absolute http(s) links with a host; no javascript:, data:, file: or app schemes.
    public static func safeURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Lenient accessor over a JSON object.
    struct Obj {
        let dict: [String: Any]
        init(_ d: [String: Any]) { dict = d }

        func string(_ key: String) -> String? {
            guard let v = dict[key] else { return nil }
            if let s = v as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : String(t.prefix(Limits.text)) }
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return UIParser.cellText(n) }
            return nil
        }
        func double(_ key: String) -> Double? { dict[key].flatMap(UIParser.number) }
        func int(_ key: String) -> Int? { double(key).flatMap { $0.isFinite && abs($0) < 1e9 ? Int($0) : nil } }
        func bool(_ key: String) -> Bool? {
            if let b = dict[key] as? Bool { return b }
            if let s = dict[key] as? String { return ["true", "yes", "1", "ja"].contains(s.lowercased()) }
            return nil
        }
        func array(_ key: String) -> [Any]? {
            if let a = dict[key] as? [Any] { return a }
            // {"A": 3, "B": 5} → [[A,3],[B,5]] for charts written as maps.
            if let d = dict[key] as? [String: Any], !d.isEmpty, d.values.allSatisfy({ UIParser.number($0) != nil }) {
                return d.keys.sorted().map { [$0, d[$0]!] as [Any] }
            }
            return nil
        }
    }
}
