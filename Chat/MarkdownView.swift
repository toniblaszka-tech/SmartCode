import SwiftUI
import UIKit

/// Block-level Markdown renderer: headings, paragraphs (inline Markdown via AttributedString),
/// lists, quotes, fenced code with syntax highlighting + copy, tables, and display math.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            ForEach(Array(MarkdownParser.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let t):
            inline(t).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
        case .paragraph(let t):
            inline(t)
        case .bullet(let items, let ordered):
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s) {
                        Text(ordered ? "\(i + 1)." : "•").foregroundStyle(.secondary)
                        inline(item)
                    }
                }
            }
        case .quote(let t):
            inline(t).foregroundStyle(.secondary)
                .padding(.leading, DS.Spacing.m)
                .overlay(alignment: .leading) { Rectangle().fill(.tertiary).frame(width: 3) }
        case .code(let lang, let code):
            CodeBlockView(language: lang, code: code)
        case .table(let header, let rows):
            TableBlockView(header: header, rows: rows)
        case .math(let expr):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(MathFormatter.prettify(expr)).font(.system(.body, design: .serif).italic())
            }
            .frame(maxWidth: .infinity)
        case .rule:
            Divider()
        }
    }

    private func inline(_ s: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attr = try? AttributedString(markdown: MathFormatter.inlineMath(s), options: options) { return Text(attr) }
        return Text(s)
    }
}

enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullet([String], ordered: Bool)
    case quote(String)
    case code(String?, String)
    case table([String], [[String]])
    case math(String)
    case rule
}

enum MarkdownParser {
    static func blocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        var paragraph: [String] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }

        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                flush()
                let lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
                blocks.append(.code(lang.isEmpty ? nil : lang, code.joined(separator: "\n")))
                i += 1
                continue
            }
            if t.hasPrefix("$$") {
                flush()
                var expr = String(t.dropFirst(2))
                if expr.hasSuffix("$$") { expr = String(expr.dropLast(2)) }
                else {
                    i += 1
                    while i < lines.count && !lines[i].contains("$$") { expr += "\n" + lines[i]; i += 1 }
                    if i < lines.count { expr += "\n" + lines[i].replacingOccurrences(of: "$$", with: "") }
                }
                blocks.append(.math(expr.trimmingCharacters(in: .whitespacesAndNewlines)))
                i += 1
                continue
            }
            if t.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].contains("---") {
                flush()
                let header = cells(t)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i])); i += 1
                }
                blocks.append(.table(header, rows))
                continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if t == "---" || t == "***" { flush(); blocks.append(.rule); i += 1; continue }
            if let level = headingLevel(t) {
                flush()
                blocks.append(.heading(level, String(t.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
                i += 1
                continue
            }
            if t.hasPrefix(">") {
                flush()
                blocks.append(.quote(String(t.dropFirst()).trimmingCharacters(in: .whitespaces)))
                i += 1
                continue
            }
            if case let (item, ordered)? = listItem(t) {
                flush()
                var items = [item]
                i += 1
                while i < lines.count, case let (next, o)? = listItem(lines[i].trimmingCharacters(in: .whitespaces)), o == ordered {
                    items.append(next); i += 1
                }
                blocks.append(.bullet(items, ordered: ordered))
                continue
            }
            paragraph.append(line)
            i += 1
        }
        flush()
        return blocks
    }

    static func headingLevel(_ t: String) -> Int? {
        let hashes = t.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), t.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    static func listItem(_ t: String) -> (String, Bool)? {
        if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("• ") { return (String(t.dropFirst(2)), false) }
        if let r = t.range(of: #"^\d+[\.\)]\s"#, options: .regularExpression) { return (String(t[r.upperBound...]), true) }
        return nil
    }

    static func cells(_ line: String) -> [String] {
        line.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "|"))
            .components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// Lightweight readability for LaTeX (no full TeX engine on iOS without third-party code).
enum MathFormatter {
    static let symbols: [String: String] = [
        "\\alpha": "α", "\\beta": "β", "\\gamma": "γ", "\\delta": "δ", "\\pi": "π", "\\theta": "θ", "\\lambda": "λ",
        "\\mu": "μ", "\\sigma": "σ", "\\Sigma": "Σ", "\\sum": "∑", "\\int": "∫", "\\infty": "∞", "\\sqrt": "√",
        "\\leq": "≤", "\\geq": "≥", "\\neq": "≠", "\\approx": "≈", "\\cdot": "·", "\\times": "×", "\\pm": "±",
        "\\rightarrow": "→", "\\to": "→", "\\in": "∈", "\\partial": "∂", "\\Delta": "Δ", "\\left": "", "\\right": "",
    ]

    static func prettify(_ s: String) -> String {
        var out = s
        for (k, v) in symbols.sorted(by: { $0.key.count > $1.key.count }) { out = out.replacingOccurrences(of: k, with: v) }
        out = out.replacingOccurrences(of: #"\\frac\{([^{}]*)\}\{([^{}]*)\}"#, with: "($1)/($2)", options: .regularExpression)
        out = out.replacingOccurrences(of: "^{2}", with: "²").replacingOccurrences(of: "^2", with: "²")
        out = out.replacingOccurrences(of: "^{3}", with: "³").replacingOccurrences(of: "^3", with: "³")
        return out.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
    }

    /// Replaces inline `$…$` and `\\(…\\)` math with prettified italic text.
    static func inlineMath(_ s: String) -> String {
        guard s.contains("$") || s.contains("\\(") else { return s }
        var out = s
        for pattern in [#"\\\((.+?)\\\)"#, #"(?<![\$\\])\$([^\$\n]+)\$(?!\$)"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = out as NSString
            var result = ""
            var last = 0
            for m in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                result += "*" + prettify(ns.substring(with: m.range(at: 1))) + "*"
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        return out
    }
}

struct CodeBlockView: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code").font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Haptics.tap()
                    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
                } label: {
                    Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, DS.Spacing.m)
            .padding(.vertical, DS.Spacing.s)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                Text(SyntaxHighlighter.highlight(code, language: language))
                    .font(.system(.footnote, design: .monospaced))
                    .padding(DS.Spacing.m)
            }
        }
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Small, dependency-free highlighter: keywords, strings, comments, numbers.
enum SyntaxHighlighter {
    static let keywords: Set<String> = [
        "func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "protocol", "extension",
        "import", "for", "in", "while", "switch", "case", "default", "try", "await", "async", "throw", "throws",
        "public", "private", "static", "self", "true", "false", "nil", "null", "def", "const", "function",
        "export", "interface", "type", "new", "from", "package", "fn", "pub", "impl", "use", "match", "None", "True", "False",
    ]

    static func highlight(_ code: String, language: String?) -> AttributedString {
        var result = AttributedString(code)
        guard code.count < 40_000 else { return result }
        func apply(_ pattern: String, _ color: Color) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return }
            let ns = code as NSString
            for m in regex.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
                guard let r = Range(m.range, in: code),
                      let lower = AttributedString.Index(r.lowerBound, within: result),
                      let upper = AttributedString.Index(r.upperBound, within: result) else { continue }
                result[lower..<upper].foregroundColor = color
            }
        }
        apply(#"\b\d+(\.\d+)?\b"#, .orange)
        apply("\\b(" + keywords.joined(separator: "|") + ")\\b", .pink)
        apply(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'"#, .green)
        apply(#"(//|#).*$"#, .gray)
        return result
    }
}

struct TableBlockView: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: DS.Spacing.l, verticalSpacing: DS.Spacing.s) {
                GridRow { ForEach(header.indices, id: \.self) { Text(header[$0]).font(.subheadline.bold()) } }
                Divider()
                ForEach(rows.indices, id: \.self) { r in
                    GridRow {
                        ForEach(rows[r].indices, id: \.self) { c in Text((try? AttributedString(markdown: rows[r][c])) ?? AttributedString(rows[r][c])).font(.subheadline) }
                    }
                }
            }
            .padding(DS.Spacing.m)
        }
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
