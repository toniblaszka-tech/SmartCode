import Foundation

/// SmartCode Dynamic UI protocol ("smartui").
///
/// Models embed native components in normal Markdown answers as fenced code blocks with the
/// language `smartui`. The block holds one JSON object (`{"type": "barChart", ...}`), an array of
/// objects, or `{"components": [...]}`. Every block is validated here before anything is drawn;
/// invalid data never crashes the chat but falls back to readable text. Nothing in a block is
/// ever executed: calculator formulas are parsed by `UIFormula` (arithmetic only).
public enum DynamicUI {
    public static let fenceLanguage = "smartui"
    public static let maxBlockBytes = 250_000

    /// Component type names accepted in `type` (aliases map to the same component).
    public static let typeNames: [String] = [
        "text", "table", "barChart", "lineChart", "pieChart", "statisticCard", "comparison", "timeline",
        "map", "calculator", "sourceCard", "checklist", "accordion", "form", "progress", "infoCard", "code", "scene3d",
        "areaChart", "file", "writing", "quiz",
    ]
}

// MARK: - Component model

public struct UIHeader: Sendable, Equatable {
    public var title: String?
    public var subtitle: String?
    /// Short note under the component, e.g. "Source: Destatis, 2024".
    public var footnote: String?
    public init(title: String? = nil, subtitle: String? = nil, footnote: String? = nil) {
        self.title = title; self.subtitle = subtitle; self.footnote = footnote
    }
}

public struct UITable: Sendable, Equatable {
    public var header: UIHeader
    public var columns: [String]
    public var rows: [[String]]
    /// Columns whose cells are all numbers (sorted numerically, right-aligned).
    public var numericColumns: Set<Int> {
        Set(columns.indices.filter { c in
            let cells = rows.compactMap { c < $0.count ? $0[c] : nil }.filter { !$0.isEmpty }
            return !cells.isEmpty && cells.allSatisfy { UINumber.parse($0) != nil }
        })
    }
}

public struct UIDataPoint: Sendable, Equatable {
    public var label: String
    public var value: Double
    public var group: String?
    public var note: String?
    public init(label: String, value: Double, group: String? = nil, note: String? = nil) {
        self.label = label; self.value = value; self.group = group; self.note = note
    }
}

public struct UIBarChart: Sendable, Equatable {
    public enum Orientation: String, Sendable { case horizontal, vertical }
    public var header: UIHeader
    public var orientation: Orientation
    public var unit: String?
    public var data: [UIDataPoint]
    public var hasGroups: Bool { data.contains { $0.group != nil } }
}

public struct UILineSeries: Sendable, Equatable {
    public var name: String
    public var points: [UIDataPoint]   // label = x value as written by the model
}

public struct UILineChart: Sendable, Equatable {
    public var header: UIHeader
    public var unit: String?
    public var xLabel: String?
    public var yLabel: String?
    public var series: [UILineSeries]
    /// Filled area under the lines (areaChart).
    public var area: Bool = false
    /// Union of x labels in first-seen order (shared categorical axis).
    public var xValues: [String] {
        var seen = Set<String>(); var out: [String] = []
        for s in series { for p in s.points where seen.insert(p.label).inserted { out.append(p.label) } }
        return out
    }
}

public struct UIPieChart: Sendable, Equatable {
    public var header: UIHeader
    public var unit: String?
    public var data: [UIDataPoint]
    public var total: Double { data.reduce(0) { $0 + $1.value } }
}

public struct UIStatistic: Sendable, Equatable {
    public enum Trend: String, Sendable { case up, down, neutral }
    public var label: String
    public var value: String
    public var delta: String?
    public var trend: Trend?
    public var note: String?
}

public struct UIStatistics: Sendable, Equatable {
    public var header: UIHeader
    public var items: [UIStatistic]
}

public struct UIComparison: Sendable, Equatable {
    public struct Row: Sendable, Equatable { public var label: String; public var values: [String] }
    public var header: UIHeader
    public var items: [String]
    public var rows: [Row]
    public var highlight: Int?
}

public struct UITimelineEvent: Sendable, Equatable {
    public var date: String
    public var title: String
    public var detail: String?
}

public struct UITimeline: Sendable, Equatable {
    public var header: UIHeader
    public var events: [UITimelineEvent]
}

public struct UIPlace: Sendable, Equatable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var detail: String?
    public var value: Double?
}

public struct UIMap: Sendable, Equatable {
    public var header: UIHeader
    public var unit: String?
    public var places: [UIPlace]
}

public struct UICalculator: Sendable, Equatable {
    public struct Input: Sendable, Equatable {
        public var id: String
        public var label: String
        public var value: Double
        public var min: Double?
        public var max: Double?
        public var step: Double?
        public var unit: String?
    }
    public struct Output: Sendable, Equatable {
        public var id: String?
        public var label: String
        public var formula: UIFormula
        public var unit: String?
        public var decimals: Int
    }
    public var header: UIHeader
    public var inputs: [Input]
    public var outputs: [Output]
    /// Optional chart recomputed from the inputs (savings plans, loans, growth …).
    public var chart: UICalculatorChart? = nil

    /// Current values of inputs plus results of outputs with an id (for the chart formulas).
    public func variables(_ values: [String: Double]) -> [String: Double] {
        var vars = values
        for (o, r) in zip(outputs, evaluate(values)) { if let id = o.id, let r { vars[id] = r } }
        return vars
    }

    /// Evaluates all outputs in order; later outputs may use earlier output ids.
    public func evaluate(_ values: [String: Double]) -> [Double?] {
        var vars = values
        var results: [Double?] = []
        for o in outputs {
            let v = try? o.formula.evaluate(vars)
            let finite = v.flatMap { $0.isFinite ? $0 : nil }
            results.append(finite)
            if let id = o.id, let finite { vars[id] = finite }
        }
        return results
    }
}

public struct UISource: Sendable, Equatable {
    public enum Quality: String, Sendable { case high, medium, low }
    public var id: String?
    public var title: String
    public var url: URL
    public var publisher: String?
    public var published: String?
    public var accessed: String?
    public var quality: Quality?
    public var note: String?
}

public struct UISources: Sendable, Equatable {
    public var header: UIHeader
    public var sources: [UISource]
}

public struct UIChecklist: Sendable, Equatable {
    public struct Item: Sendable, Equatable { public var text: String; public var checked: Bool }
    public var header: UIHeader
    public var items: [Item]
}

public struct UIAccordion: Sendable, Equatable {
    public struct Section: Sendable, Equatable { public var title: String; public var markdown: String }
    public var header: UIHeader
    public var sections: [Section]
}

public struct UIForm: Sendable, Equatable {
    public enum Kind: String, Sendable { case text, number, choice, toggle, date }
    public struct Field: Sendable, Equatable {
        public var id: String
        public var label: String
        public var kind: Kind
        public var options: [String]
        public var placeholder: String?
        public var required: Bool
    }
    public var header: UIHeader
    public var fields: [Field]
    public var submitLabel: String?
    /// Message sent to the chat when the user taps submit; `{id}` is replaced by the field value.
    public var template: String?

    /// Builds the chat message for the given values (only ever sent after the user taps submit).
    public func message(values: [String: String]) -> String {
        if let template, !template.isEmpty {
            var out = template
            for f in fields { out = out.replacingOccurrences(of: "{\(f.id)}", with: values[f.id] ?? "") }
            return out
        }
        let lines = fields.map { "- \($0.label): \(values[$0.id].flatMap { $0.isEmpty ? nil : $0 } ?? "–")" }
        return ([header.title ?? ""] + lines).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public struct UIProgressItem: Sendable, Equatable {
    public var label: String
    public var fraction: Double
    public var valueText: String?
}

public struct UIProgressList: Sendable, Equatable {
    public var header: UIHeader
    public var items: [UIProgressItem]
}

public struct UIInfoCard: Sendable, Equatable {
    public struct Field: Sendable, Equatable { public var label: String; public var value: String }
    public var header: UIHeader
    public var badge: String?
    public var fields: [Field]
    public var markdown: String?
}

public struct UICode: Sendable, Equatable {
    public var header: UIHeader
    public var language: String?
    public var code: String
}

public enum UIComponent: Sendable, Equatable {
    case text(String)
    case table(UITable)
    case barChart(UIBarChart)
    case lineChart(UILineChart)
    case pieChart(UIPieChart)
    case statistics(UIStatistics)
    case comparison(UIComparison)
    case timeline(UITimeline)
    case map(UIMap)
    case calculator(UICalculator)
    case sources(UISources)
    case checklist(UIChecklist)
    case accordion(UIAccordion)
    case form(UIForm)
    case progress(UIProgressList)
    case infoCard(UIInfoCard)
    case code(UICode)
    case scene3d(UIScene3D)
    case file(UIFile)
    case writing(UIWriting)
    case quiz(UIQuiz)

    public var typeName: String {
        switch self {
        case .text: return "text"
        case .table: return "table"
        case .barChart: return "barChart"
        case .lineChart: return "lineChart"
        case .pieChart: return "pieChart"
        case .statistics: return "statisticCard"
        case .comparison: return "comparison"
        case .timeline: return "timeline"
        case .map: return "map"
        case .calculator: return "calculator"
        case .sources: return "sourceCard"
        case .checklist: return "checklist"
        case .accordion: return "accordion"
        case .form: return "form"
        case .progress: return "progress"
        case .infoCard: return "infoCard"
        case .code: return "code"
        case .scene3d: return "scene3d"
        case .file: return "file"
        case .writing: return "writing"
        case .quiz: return "quiz"
        }
    }

    public var header: UIHeader {
        switch self {
        case .text: return UIHeader()
        case .table(let c): return c.header
        case .barChart(let c): return c.header
        case .lineChart(let c): return c.header
        case .pieChart(let c): return c.header
        case .statistics(let c): return c.header
        case .comparison(let c): return c.header
        case .timeline(let c): return c.header
        case .map(let c): return c.header
        case .calculator(let c): return c.header
        case .sources(let c): return c.header
        case .checklist(let c): return c.header
        case .accordion(let c): return c.header
        case .form(let c): return c.header
        case .progress(let c): return c.header
        case .infoCard(let c): return c.header
        case .code(let c): return c.header
        case .scene3d(let c): return c.header
        case .file(let c): return c.header
        case .writing(let c): return c.header
        case .quiz(let c): return c.header
        }
    }
}

/// Interactive 3D model or scene (see `Scene3DParser`).
public struct UIScene3D: Sendable, Equatable {
    public var header: UIHeader
    public var block: Scene3DBlock
}

/// One parsed element of a `smartui` block: a valid component or a readable fallback.
public enum UIParsed: Sendable, Equatable {
    case component(UIComponent)
    case invalid(reason: String, raw: String)
}

// MARK: - Numbers

public enum UINumber {
    /// Parses "1234.5", "1,234.5", "1.234,5", "12 %", "€ 3.50", "-4". Returns nil for text.
    public static func parse(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 40 else { return nil }
        for sym in ["%", "€", "$", "£", "¥", "\u{00A0}", " ", "'", "+"] { t = t.replacingOccurrences(of: sym, with: "") }
        t = t.replacingOccurrences(of: "−", with: "-")
        let dots = t.filter { $0 == "." }.count, commas = t.filter { $0 == "," }.count
        if dots > 0 && commas > 0 {
            // The later separator is the decimal mark.
            if let d = t.lastIndex(of: "."), let c = t.lastIndex(of: ","), c > d {
                t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                t = t.replacingOccurrences(of: ",", with: "")
            }
        } else if commas == 1 {
            t = t.replacingOccurrences(of: ",", with: ".")
        } else if commas > 1 {
            t = t.replacingOccurrences(of: ",", with: "")
        } else if dots > 1 {
            t = t.replacingOccurrences(of: ".", with: "")
        }
        guard t.range(of: #"^-?\d+(\.\d+)?([eE][-+]?\d+)?$"#, options: .regularExpression) != nil else { return nil }
        return Double(t).flatMap { $0.isFinite ? $0 : nil }
    }

    /// Compact display: 1234567 → "1.2M", 0.25 → "0.25".
    public static func compact(_ v: Double, decimals: Int = 1) -> String {
        let a = abs(v)
        func f(_ x: Double, _ suffix: String) -> String {
            let s = String(format: "%.\(decimals)f", x)
            let trimmed = s.contains(".") ? s.replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) : s
            return trimmed + suffix
        }
        if a >= 1_000_000_000 { return f(v / 1_000_000_000, "B") }
        if a >= 1_000_000 { return f(v / 1_000_000, "M") }
        if a >= 10_000 { return f(v / 1_000, "K") }
        if a == a.rounded() { return String(Int64(v)) }
        return f(v, "")
    }
}
