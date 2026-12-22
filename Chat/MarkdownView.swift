import SwiftUI
import UIKit
import SmartCodeKit

/// Block-level Markdown renderer: headings, paragraphs (inline Markdown via AttributedString),
/// lists, quotes, fenced code with syntax highlighting + copy, tables, and display math.
struct MarkdownView: View {
    @Environment(\.appTheme) private var theme
    let text: String
    /// While an answer streams: no caching of partial text and no syntax colouring (keeps the
    /// main thread free, so the app never stalls when you switch apps).
    var streaming = false
    /// Chat messages: native iOS text selection (word, handles across paragraphs, system edit menu).
    /// Off for exports and components (UIKit text does not render into images/PDFs).
    var selectable = false
    @Environment(\.readingSerif) private var readingSerif

    var body: some View {
        let blocks = streaming ? MarkdownParser.parse(text) : MarkdownParser.blocks(text)
        VStack(alignment: .leading, spacing: 14) {
            if selectable {
                let segments = Self.segments(blocks)
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    switch segment {
                    case .text(let group):
                        // Only the paragraph being written changes; everything before it is the same object as last time.
                        SelectableTextView(text: MarkdownAttributed.text(group, style: attributedStyle, keep: !streaming || index < segments.count - 1),
                                           linkColor: UIColor(theme.accent))
                    case .block(let block):
                        MarkdownBlockView(block: block, streaming: streaming).equatable()
                    }
                }
            } else {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    MarkdownBlockView(block: block, streaming: streaming).equatable()
                }
            }
        }
        .font(DS.Typo.reading)
        .lineSpacing(DS.Typo.readingLineSpacing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(WholeTextSelection(enabled: !selectable))
    }

    private var attributedStyle: MarkdownAttributed.Style {
        var st = MarkdownAttributed.Style()
        st.serif = readingSerif
        st.secondary = UIColor(theme.textSecondary)
        st.tertiary = UIColor(theme.textTertiary)
        st.codeBackground = UIColor(theme.surfaceRaised)
        return st
    }

    enum Segment { case text([MarkdownBlock]), block(MarkdownBlock) }

    /// Groups consecutive text blocks so one selection can span them.
    static func segments(_ blocks: [MarkdownBlock]) -> [Segment] {
        var out: [Segment] = []
        var group: [MarkdownBlock] = []
        for b in blocks {
            switch b {
            case .heading, .paragraph, .bullet, .quote, .rule:
                group.append(b)
            default:
                if !group.isEmpty { out.append(.text(group)); group = [] }
                out.append(.block(b))
            }
        }
        if !group.isEmpty { out.append(.text(group)) }
        return out
    }

}

/// One block. Compares equal while its content is the same: while an answer grows, finished tables, code and
/// components above are neither built nor measured again.
private struct MarkdownBlockView: View, Equatable {
    @Environment(\.appTheme) private var theme
    let block: MarkdownBlock
    let streaming: Bool

    nonisolated static func == (a: MarkdownBlockView, b: MarkdownBlockView) -> Bool { a.streaming == b.streaming && a.block == b.block }

    var body: some View {
        switch block {
        case .heading(let level, let t):
            inline(t)
                .font(level == 1 ? DS.Typo.h1 : level == 2 ? DS.Typo.h2 : DS.Typo.h3)
                .lineSpacing(2)
                .padding(.top, level <= 2 ? 6 : 2)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let t):
            inline(t)
        case .bullet(let items, let ordered):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ordered ? "\(i + 1)." : "•")
                            .foregroundStyle(theme.textSecondary)
                            .monospacedDigit()
                            .frame(minWidth: ordered ? 18 : 10, alignment: .trailing)
                        inline(item)
                    }
                }
            }
        case .quote(let t):
            inline(t).foregroundStyle(theme.textSecondary)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.18)).frame(width: 3) }
        case .code(let lang, let code):
            CodeBlockView(language: lang, code: code, highlight: !streaming)
        case .table(let header, let rows):
            TableBlockView(header: header, rows: rows)
        case .math(let expr):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(MathFormatter.prettify(expr)).font(.system(.body, design: .serif).italic())
            }
            .frame(maxWidth: .infinity)
        case .rule:
            Rectangle().fill(theme.hairline).frame(height: 1).padding(.vertical, 4)
        case .ui(let raw):
            DynamicUIBlockView(raw: raw)
        case .uiPending:
            DynamicUIPendingView()
        }
    }

    private func inline(_ s: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attr = try? AttributedString(markdown: MathFormatter.inlineMath(s), options: options) { return Text(attr) }
        return Text(s)
    }
}

private struct WholeTextSelection: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.textSelection(.enabled) } else { content }
    }
}

enum MarkdownBlock: Hashable {
    case heading(Int, String)
    case paragraph(String)
    case bullet([String], ordered: Bool)
    case quote(String)
    case code(String?, String)
    case table([String], [[String]])
    case math(String)
    case rule
    /// A complete ```smartui block (native components).
    case ui(String)
    /// A smartui block that is still streaming.
    case uiPending
}

enum MarkdownParser {
    private final class Box { let blocks: [MarkdownBlock]; init(_ b: [MarkdownBlock]) { blocks = b } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 300; return c }()

    /// Cached: finished messages are parsed once instead of on every render.
    static func blocks(_ text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.blocks }
        let parsed = parse(text)
        cache.setObject(Box(parsed), forKey: key)
        return parsed
    }

    static func parse(_ text: String) -> [MarkdownBlock] {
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
                let closed = i < lines.count
                let lower = lang.lowercased()
                if lower == DynamicUI.fenceLanguage || lower == "smart-ui" {
                    blocks.append(closed ? .ui(code.joined(separator: "\n")) : .uiPending)
                } else {
                    blocks.append(.code(lang.isEmpty ? nil : lang, code.joined(separator: "\n")))
                }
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
        guard t.first?.isNumber == true else { return nil }     // the search below is slow, and runs for every line of a growing answer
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

/// Lets code blocks start a chat action (explain, improve, tests, bugs).
struct CodeActionHandler: Equatable {
    /// The chat it belongs to. The same chat = the same action, so typing does not rebuild every code block.
    let owner: ObjectIdentifier
    static func == (a: CodeActionHandler, b: CodeActionHandler) -> Bool { a.owner == b.owner }
    let run: (CodeAction, String, String?) -> Void
}

private struct CodeActionKey: EnvironmentKey {
    static let defaultValue: CodeActionHandler? = nil
}

extension EnvironmentValues {
    var codeAction: CodeActionHandler? {
        get { self[CodeActionKey.self] }
        set { self[CodeActionKey.self] = newValue }
    }
}

struct CodeBlockView: View {
    let language: String?
    let code: String
    var highlight = true
    @Environment(\.codeAction) private var codeAction
    @State private var copied = false
    @State private var showLineNumbers = false
    @State private var wrap = false
    @State private var preview = false

    private var lang: String { (language ?? "").lowercased() }
    private var canPreview: Bool { ["html", "svg", "xml"].contains(lang) && code.count < 400_000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Spacing.m) {
                Text(language?.isEmpty == false ? language! : "code")
                    .font(.caption.monospaced().weight(.medium))
                    .foregroundStyle(CodeTheme.muted)
                Spacer()
                if canPreview {
                    Button { preview = true } label: { Image(systemName: "play.fill") }
                        .accessibilityLabel(String(localized: "Preview"))
                }
                if let codeAction, highlight {
                    Menu {
                        ForEach(CodeAction.allCases) { action in
                            Button { codeAction.run(action, code, language) } label: { Label(action.title, systemImage: action.icon) }
                        }
                    } label: {
                        Label(String(localized: "Explain"), systemImage: "sparkles").labelStyle(.titleAndIcon)
                    } primaryAction: {
                        codeAction.run(.explain, code, language)
                    }
                    .accessibilityIdentifier("codeExplainButton")
                }
                Menu {
                    Toggle(String(localized: "Line numbers"), isOn: $showLineNumbers)
                    Toggle(String(localized: "Wrap lines"), isOn: $wrap)
                    if highlight, let url = CodeFile.temporaryURL(code: code, language: lang) {
                        ShareLink(item: url) { Label(String(localized: "Save as file"), systemImage: "square.and.arrow.down") }
                    }
                } label: { Image(systemName: "ellipsis") }
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Haptics.tap()
                    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
                } label: {
                    Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .labelStyle(.titleAndIcon)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .font(.caption)
            .foregroundStyle(CodeTheme.muted)
            .buttonStyle(.plain)
            .padding(.horizontal, DS.Spacing.m)
            .padding(.vertical, 9)
            .background(CodeTheme.header)

            Group {
                if wrap {
                    codeText.padding(DS.Spacing.m)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) { codeText.padding(DS.Spacing.m) }
                }
            }
        }
        .background(CodeTheme.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $preview) { CodePreviewSheet(code: code, language: lang) }
    }

    private var codeText: some View {
        HStack(alignment: .top, spacing: DS.Spacing.m) {
            if showLineNumbers {
                Text((1...max(1, code.components(separatedBy: "\n").count)).map(String.init).joined(separator: "\n"))
                    .foregroundStyle(CodeTheme.muted.opacity(0.6))
                    .multilineTextAlignment(.trailing)
            }
            Group {
                if highlight {
                    Text(SyntaxHighlighter.highlight(code, language: language))
                } else {
                    Text(code).foregroundStyle(CodeTheme.text)
                }
            }
            .textSelection(.enabled)
        }
        .font(.system(size: 13, design: .monospaced))
        .lineSpacing(2)
    }
}

/// Dark code theme (like most IDEs and ChatGPT), used in light and dark mode.
enum CodeTheme {
    static let background = Color(red: 0.08, green: 0.09, blue: 0.11)
    static let header = Color(red: 0.12, green: 0.13, blue: 0.16)
    static let muted = Color(white: 0.62)
    static let text = Color(white: 0.9)
    static let keyword = Color(red: 0.99, green: 0.47, blue: 0.66)
    static let string = Color(red: 0.62, green: 0.86, blue: 0.48)
    static let number = Color(red: 0.98, green: 0.72, blue: 0.42)
    static let comment = Color(white: 0.5)
    static let type = Color(red: 0.45, green: 0.82, blue: 0.93)
    static let function = Color(red: 0.55, green: 0.69, blue: 1.0)
}

/// Writes code to a temporary file with a fitting extension (for "Save to Files"/share).
enum CodeFile {
    static let extensions: [String: String] = [
        "swift": "swift", "python": "py", "py": "py", "javascript": "js", "js": "js", "typescript": "ts", "ts": "ts",
        "tsx": "tsx", "jsx": "jsx", "html": "html", "css": "css", "json": "json", "yaml": "yml", "yml": "yml",
        "bash": "sh", "sh": "sh", "shell": "sh", "zsh": "sh", "sql": "sql", "java": "java", "kotlin": "kt", "go": "go",
        "rust": "rs", "c": "c", "cpp": "cpp", "c++": "cpp", "csharp": "cs", "cs": "cs", "ruby": "rb", "php": "php",
        "markdown": "md", "md": "md", "xml": "xml", "svg": "svg", "dockerfile": "Dockerfile", "toml": "toml",
    ]

    static func temporaryURL(code: String, language: String) -> URL? {
        let ext = extensions[language] ?? "txt"
        let name = ext == "Dockerfile" ? "Dockerfile" : "snippet.\(ext)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("code-\(abs(code.hashValue))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard (try? code.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        }
        return url
    }
}

/// Fast, dependency-free highlighter with per-language comments, strings, numbers, types and calls.
/// Results are cached, so long chats scroll smoothly.
enum SyntaxHighlighter {
    private static let cache = NSCache<NSString, NSAttributedStringBox>()

    final class NSAttributedStringBox { let value: AttributedString; init(_ v: AttributedString) { value = v } }

    static let keywords: Set<String> = [
        // Swift / Kotlin / C-family
        "func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "protocol", "extension", "import",
        "for", "in", "while", "repeat", "switch", "case", "default", "break", "continue", "try", "catch", "await", "async",
        "throw", "throws", "public", "private", "internal", "fileprivate", "static", "final", "override", "init", "self",
        "Self", "super", "true", "false", "nil", "null", "undefined", "some", "any", "where", "defer", "do", "is", "as",
        "inout", "mutating", "weak", "unowned", "lazy", "actor", "nonisolated", "typealias", "associatedtype",
        // JS / TS
        "const", "function", "export", "interface", "type", "new", "from", "of", "this", "typeof", "instanceof",
        "implements", "extends", "yield", "delete", "void", "readonly", "keyof", "declare", "namespace",
        // Python
        "def", "lambda", "pass", "raise", "with", "elif", "except", "finally", "global", "nonlocal", "not", "and", "or",
        "None", "True", "False", "print",
        // Go / Rust / Java / C#
        "package", "fn", "pub", "impl", "use", "mod", "match", "loop", "mut", "ref", "go", "chan", "defer", "select",
        "map", "interface", "abstract", "synchronized", "volatile", "namespace", "using", "virtual", "sealed",
        // SQL
        "SELECT", "FROM", "WHERE", "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "BY", "ORDER", "INSERT", "INTO",
        "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "INDEX", "LIMIT", "AND", "OR", "NOT", "AS", "DISTINCT",
    ]

    static func highlight(_ code: String, language: String?) -> AttributedString {
        let key = "\(language ?? "")|\(code)" as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        var result = AttributedString(code)
        result.foregroundColor = CodeTheme.text
        guard code.count < 60_000 else { return result }
        let lang = (language ?? "").lowercased()

        func apply(_ pattern: String, _ color: Color, options: NSRegularExpression.Options = [.anchorsMatchLines], group: Int = 0) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            let ns = code as NSString
            for m in regex.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
                let range = m.range(at: group)
                guard range.location != NSNotFound, let r = Range(range, in: code),
                      let lower = AttributedString.Index(r.lowerBound, within: result),
                      let upper = AttributedString.Index(r.upperBound, within: result) else { continue }
                result[lower..<upper].foregroundColor = color
            }
        }

        if ["html", "xml", "svg"].contains(lang) {
            apply(#"</?[A-Za-z][\w:-]*"#, CodeTheme.keyword)
            apply(#"\s([\w:-]+)="#, CodeTheme.type, group: 1)
            apply(#""[^"]*""#, CodeTheme.string)
            apply(#"<!--[\s\S]*?-->"#, CodeTheme.comment, options: [])
        } else {
            apply(#"\b[A-Z][A-Za-z0-9_]*\b"#, CodeTheme.type)
            apply(#"\b([a-zA-Z_][A-Za-z0-9_]*)\s*\("#, CodeTheme.function, group: 1)
            apply(#"\b(0x[0-9a-fA-F]+|\d+(\.\d+)?)\b"#, CodeTheme.number)
            apply("\\b(" + keywords.sorted().joined(separator: "|") + ")\\b", CodeTheme.keyword)
            apply(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`[^`]*`"#, CodeTheme.string)
            let hashComments = ["python", "py", "bash", "sh", "shell", "zsh", "ruby", "rb", "yaml", "yml", "toml", "dockerfile", "r"].contains(lang)
            let sqlComments = lang == "sql"
            apply(hashComments ? #"#.*$"# : sqlComments ? #"--.*$"# : #"//.*$"#, CodeTheme.comment)
            apply(#"/\*[\s\S]*?\*/"#, CodeTheme.comment, options: [])
        }
        cache.setObject(NSAttributedStringBox(result), forKey: key)
        return result
    }
}

struct TableBlockView: View {
    @Environment(\.appTheme) private var theme
    let header: [String]
    let rows: [[String]]

    private func cell(_ s: String) -> Text {
        Text((try? AttributedString(markdown: s)) ?? AttributedString(s))
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(header.indices, id: \.self) { i in
                        cell(header[i])
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .frame(maxWidth: 280, alignment: .leading)
                    }
                }
                .background(theme.surfaceRaised)
                ForEach(rows.indices, id: \.self) { r in
                    Rectangle().fill(theme.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(rows[r].indices, id: \.self) { c in
                            cell(rows[r][c])
                                .font(.system(size: 14))
                                .lineSpacing(2)
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .frame(maxWidth: 280, alignment: .leading)
                        }
                    }
                }
            }
            .background(theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.hairline))
        }
    }
}
