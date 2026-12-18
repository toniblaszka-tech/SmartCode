import SwiftUI
import CryptoKit
import UIKit

/// Small everyday developer tools that work offline, without any AI call.
struct DevToolsView: View {
    @Environment(\.appTheme) private var theme
    var toggleSidebar: (() -> Void)? = nil

    enum Tool: String, CaseIterable, Identifiable {
        case json, base64, url, jwt, hash, uuid, time, regex, diff, textCase, color
        var id: String { rawValue }

        var title: String {
            switch self {
            case .json: return String(localized: "JSON Formatter")
            case .base64: return "Base64"
            case .url: return String(localized: "URL Encode")
            case .jwt: return String(localized: "JWT Decoder")
            case .hash: return String(localized: "Hash (SHA/MD5)")
            case .uuid: return String(localized: "UUID Generator")
            case .time: return String(localized: "Unix Timestamp")
            case .regex: return String(localized: "Regex Tester")
            case .diff: return String(localized: "Text Diff")
            case .textCase: return String(localized: "Case Converter")
            case .color: return String(localized: "Color Converter")
            }
        }

        var icon: String {
            switch self {
            case .json: return "curlybraces"
            case .base64: return "64.circle"
            case .url: return "link"
            case .jwt: return "key.horizontal"
            case .hash: return "number"
            case .uuid: return "barcode"
            case .time: return "clock"
            case .regex: return "textformat.abc.dottedunderline"
            case .diff: return "plus.forwardslash.minus"
            case .textCase: return "textformat"
            case .color: return "paintpalette"
            }
        }
    }

    var body: some View {
        List {
            SCSection {
                ForEach(Tool.allCases) { tool in
                    NavigationLink { destination(tool) } label: {
                        HStack(spacing: DS.Spacing.m) {
                            Image(systemName: tool.icon)
                                .font(.system(size: 17, weight: .regular))
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 26)
                            Text(tool.title).font(DS.Typo.body)
                        }
                    }
                }
            } footer: {
                Text("Work offline – nothing is sent to an AI.")
            }
            SCSection {
                NavigationLink { Studio3DLibraryView() } label: {
                    HStack(spacing: DS.Spacing.m) {
                        Image(systemName: "cube.transparent")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 26)
                        Text(String(localized: "3D Studio")).font(DS.Typo.body)
                    }
                }
                .accessibilityIdentifier("studio3DLink")
            } footer: {
                Text(String(localized: "Create, import, edit and export 3D models and animations."))
            }
            SCSection {
                NavigationLink { ResearchDiagnosticsView() } label: {
                    HStack(spacing: DS.Spacing.m) {
                        Image(systemName: "stethoscope")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 26)
                        Text(String(localized: "DeepSearch diagnostics")).font(DS.Typo.body)
                    }
                }
                .accessibilityIdentifier("researchDiagnosticsLink")
                NavigationLink { BackgroundDiagnosticsView() } label: {
                    HStack(spacing: DS.Spacing.m) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 26)
                        Text(String(localized: "Background tasks")).font(DS.Typo.body)
                    }
                }
            } footer: {
                Text(String(localized: "Search sources, queries, status codes, read and filtered pages of recent research. API keys never appear here."))
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Developer Tools"))
        .toolbar {
            if let toggleSidebar {
                ToolbarItem(placement: .topBarLeading) { Button(action: toggleSidebar) { SidebarGlyph() } }
            }
        }
    }

    @ViewBuilder
    private func destination(_ tool: Tool) -> some View {
        switch tool {
        case .json: JSONTool()
        case .base64: TransformTool(title: tool.title, a: String(localized: "Encode"), b: String(localized: "Decode"),
                                    fa: { Data($0.utf8).base64EncodedString() },
                                    fb: { Data(base64Encoded: $0.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { String(data: $0, encoding: .utf8) } ?? String(localized: "Invalid Base64") })
        case .url: TransformTool(title: tool.title, a: String(localized: "Encode"), b: String(localized: "Decode"),
                                 fa: { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? $0 },
                                 fb: { $0.removingPercentEncoding ?? $0 })
        case .jwt: TransformTool(title: tool.title, a: String(localized: "Decode"), b: nil, fa: DevTools.decodeJWT, fb: nil)
        case .hash: HashTool()
        case .uuid: UUIDTool()
        case .time: TimestampTool()
        case .regex: RegexTool()
        case .diff: DiffTool()
        case .textCase: CaseTool()
        case .color: ColorTool()
        }
    }
}

extension CharacterSet {
    static let urlQueryValueAllowed: CharacterSet = {
        var s = CharacterSet.alphanumerics
        s.insert(charactersIn: "-._~")
        return s
    }()
}

enum DevTools {
    static func prettyJSON(_ text: String, minify: Bool = false) -> Result<String, Error> {
        Result {
            let obj = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
            let opts: JSONSerialization.WritingOptions = minify ? [.withoutEscapingSlashes] : [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return String(data: try JSONSerialization.data(withJSONObject: obj, options: opts), encoding: .utf8) ?? ""
        }
    }

    static func decodeJWT(_ token: String) -> String {
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count >= 2 else { return String(localized: "Not a JWT (expected header.payload.signature)") }
        func decode(_ s: Substring) -> String {
            var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while b.count % 4 != 0 { b += "=" }
            guard let d = Data(base64Encoded: b), let t = String(data: d, encoding: .utf8) else { return "?" }
            return (try? prettyJSON(t).get()) ?? t
        }
        var out = "Header\n\(decode(parts[0]))\n\nPayload\n\(decode(parts[1]))"
        if let exp = (try? JSONSerialization.jsonObject(with: Data(decode(parts[1]).utf8)) as? [String: Any])?["exp"] as? Double {
            let date = Date(timeIntervalSince1970: exp)
            out += "\n\n" + String(localized: "Expires: \(date.formatted(date: .abbreviated, time: .standard))") + (date < Date() ? " ⚠︎" : "")
        }
        return out + "\n\n" + String(localized: "The signature is not verified.")
    }

    static func words(_ s: String) -> [String] {
        var result: [String] = []
        var current = ""
        for ch in s {
            if ch == "_" || ch == "-" || ch == " " || ch == "." {
                if !current.isEmpty { result.append(current); current = "" }
            } else if ch.isUppercase, let last = current.last, last.isLowercase {
                result.append(current); current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.map { $0.lowercased() }
    }
}

// MARK: - Building blocks

struct ToolOutput: View {
    let text: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            Text(text.isEmpty ? " " : text)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !text.isEmpty {
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                    Haptics.tap()
                } label: { Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                .font(.footnote)
            }
        }
    }
}

struct CodeInput: View {
    let title: String
    @Binding var text: String
    var body: some View {
        TextField(title, text: $text, axis: .vertical)
            .font(.callout.monospaced())
            .lineLimit(3...12)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

struct TransformTool: View {
    let title: String
    let a: String
    let b: String?
    let fa: (String) -> String
    let fb: ((String) -> String)?
    @State private var input = ""
    @State private var output = ""

    var body: some View {
        Form {
            SCSection(String(localized: "Input")) { CodeInput(title: String(localized: "Paste text"), text: $input) }
            SCSection {
                HStack {
                    Button(a) { output = fa(input) }.buttonStyle(.primaryPill)
                    if let b, let fb { Button(b) { output = fb(input) }.buttonStyle(.bordered) }
                }
            }
            SCSection(String(localized: "Result")) { ToolOutput(text: output) }
        }
        .scScreen()
        .navigationTitle(title)
    }
}

struct JSONTool: View {
    @State private var input = ""
    @State private var output = ""
    @State private var error: String?
    var body: some View {
        Form {
            SCSection(String(localized: "Input")) { CodeInput(title: "{ \"key\": \"value\" }", text: $input) }
            SCSection {
                HStack {
                    Button(String(localized: "Format")) { run(minify: false) }.buttonStyle(.primaryPill)
                    Button(String(localized: "Minify")) { run(minify: true) }.buttonStyle(.bordered)
                }
            }
            if let error {
                SCSection { Label(error, systemImage: "xmark.octagon").foregroundStyle(.red).font(.footnote) }
            }
            SCSection(String(localized: "Result")) { ToolOutput(text: output) }
        }
        .scScreen()
        .navigationTitle("JSON")
    }

    private func run(minify: Bool) {
        switch DevTools.prettyJSON(input, minify: minify) {
        case .success(let s): output = s; error = nil
        case .failure(let e): output = ""; error = (e as NSError).userInfo["NSDebugDescription"] as? String ?? e.localizedDescription
        }
    }
}

struct HashTool: View {
    @State private var input = ""
    var body: some View {
        let data = Data(input.utf8)
        func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }
        return Form {
            SCSection(String(localized: "Input")) { CodeInput(title: String(localized: "Text"), text: $input) }
            SCSection("SHA-256") { ToolOutput(text: input.isEmpty ? "" : hex(SHA256.hash(data: data))) }
            SCSection("SHA-512") { ToolOutput(text: input.isEmpty ? "" : hex(SHA512.hash(data: data))) }
            SCSection("SHA-1") { ToolOutput(text: input.isEmpty ? "" : hex(Insecure.SHA1.hash(data: data))) }
            SCSection("MD5") { ToolOutput(text: input.isEmpty ? "" : hex(Insecure.MD5.hash(data: data))) }
        }
        .scScreen()
        .navigationTitle(String(localized: "Hash"))
    }
}

struct UUIDTool: View {
    @State private var count = 5
    @State private var lowercase = true
    @State private var uuids: [String] = []
    var body: some View {
        Form {
            SCSection {
                Stepper(String(localized: "Count: \(count)"), value: $count, in: 1...50)
                Toggle(String(localized: "Lowercase"), isOn: $lowercase)
                Button(String(localized: "Generate")) {
                    uuids = (0..<count).map { _ in lowercase ? UUID().uuidString.lowercased() : UUID().uuidString }
                    Haptics.tap()
                }
            }
            SCSection { ToolOutput(text: uuids.joined(separator: "\n")) }
        }
        .scScreen()
        .navigationTitle("UUID")
        .onAppear { if uuids.isEmpty { uuids = (0..<count).map { _ in UUID().uuidString.lowercased() } } }
    }
}

struct TimestampTool: View {
    @State private var input = String(Int(Date().timeIntervalSince1970))
    @State private var date = Date()
    var body: some View {
        let seconds: Double? = Double(input.trimmingCharacters(in: .whitespaces)).map { $0 > 10_000_000_000 ? $0 / 1000 : $0 }
        return Form {
            SCSection(String(localized: "Unix timestamp → date")) {
                TextField("1735689600", text: $input).keyboardType(.numberPad).font(.body.monospaced())
                if let seconds {
                    let d = Date(timeIntervalSince1970: seconds)
                    ToolOutput(text: "\(d.formatted(date: .complete, time: .standard))\n\(ISO8601DateFormatter().string(from: d))")
                }
                Button(String(localized: "Now")) { input = String(Int(Date().timeIntervalSince1970)) }
            }
            SCSection(String(localized: "Date → Unix timestamp")) {
                DatePicker(String(localized: "Date"), selection: $date)
                ToolOutput(text: "\(Int(date.timeIntervalSince1970))\n\(Int(date.timeIntervalSince1970 * 1000)) ms")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Timestamp"))
    }
}

struct RegexTool: View {
    @State private var pattern = #"\b\w+@\w+\.\w+\b"#
    @State private var text = "Contact: hello@smartcode.app, team@example.com"
    @State private var caseInsensitive = false
    @State private var multiline = false

    var body: some View {
        let result = evaluate()
        return Form {
            SCSection(String(localized: "Pattern")) {
                TextField("regex", text: $pattern).font(.body.monospaced())
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle(String(localized: "Ignore case (i)"), isOn: $caseInsensitive)
                Toggle(String(localized: "Multiline (m)"), isOn: $multiline)
            }
            SCSection(String(localized: "Test text")) { CodeInput(title: String(localized: "Text"), text: $text) }
            SCSection(String(localized: "Matches")) {
                switch result {
                case .failure(let e):
                    Label(e.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red).font(.footnote)
                case .success(let (highlighted, matches)):
                    Text(highlighted).font(.callout.monospaced())
                    Text(String(localized: "\(matches.count) matches")).font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(matches.enumerated()), id: \.offset) { i, groups in
                        VStack(alignment: .leading) {
                            Text("#\(i + 1): \(groups[0])").font(.footnote.monospaced())
                            ForEach(1..<max(groups.count, 1), id: \.self) { g in
                                Text("  $\(g): \(groups[g])").font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .scScreen()
        .navigationTitle("Regex")
    }

    private func evaluate() -> Result<(AttributedString, [[String]]), Error> {
        Result {
            var opts: NSRegularExpression.Options = []
            if caseInsensitive { opts.insert(.caseInsensitive) }
            if multiline { opts.insert(.anchorsMatchLines) }
            let regex = try NSRegularExpression(pattern: pattern, options: opts)
            let ns = text as NSString
            var attributed = AttributedString(text)
            var groups: [[String]] = []
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).prefix(200) {
                groups.append((0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) })
                if let r = Range(m.range, in: text), let lo = AttributedString.Index(r.lowerBound, within: attributed),
                   let hi = AttributedString.Index(r.upperBound, within: attributed) {
                    attributed[lo..<hi].backgroundColor = .yellow.opacity(0.45)
                }
            }
            return (attributed, groups)
        }
    }
}

struct DiffTool: View {
    @State private var left = ""
    @State private var right = ""
    var body: some View {
        let a = left.components(separatedBy: "\n"), b = right.components(separatedBy: "\n")
        let diff = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return Form {
            SCSection(String(localized: "Original")) { CodeInput(title: String(localized: "Text A"), text: $left) }
            SCSection(String(localized: "Changed")) { CodeInput(title: String(localized: "Text B"), text: $right) }
            SCSection(String(localized: "Differences")) {
                if left.isEmpty && right.isEmpty { Text("—").foregroundStyle(.secondary) }
                ForEach(Array(a.enumerated()), id: \.offset) { i, line in
                    if removed.contains(i) { Text("− " + line).font(.footnote.monospaced()).foregroundStyle(.red) }
                }
                ForEach(Array(b.enumerated()), id: \.offset) { i, line in
                    if inserted.contains(i) { Text("+ " + line).font(.footnote.monospaced()).foregroundStyle(.green) }
                }
                if !(left.isEmpty && right.isEmpty) && removed.isEmpty && inserted.isEmpty {
                    Label(String(localized: "Identical"), systemImage: "checkmark").foregroundStyle(.green)
                }
            }
        }
        .scScreen()
        .navigationTitle("Diff")
    }
}

struct CaseTool: View {
    @State private var input = "user profile image url"
    var body: some View {
        let w = DevTools.words(input)
        let cap = w.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let rows: [(String, String)] = [
            ("camelCase", (w.first ?? "") + cap.dropFirst().joined()),
            ("PascalCase", cap.joined()),
            ("snake_case", w.joined(separator: "_")),
            ("SCREAMING_CASE", w.joined(separator: "_").uppercased()),
            ("kebab-case", w.joined(separator: "-")),
            ("Title Case", cap.joined(separator: " ")),
        ]
        return Form {
            SCSection(String(localized: "Input")) { CodeInput(title: String(localized: "Text"), text: $input) }
            SCSection {
                ForEach(rows, id: \.0) { name, value in
                    Button { UIPasteboard.general.string = value; Haptics.tap() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.caption).foregroundStyle(.secondary)
                            Text(value).font(.body.monospaced()).foregroundStyle(.primary)
                        }
                    }
                }
            } footer: { Text("Tap to copy.") }
            SCSection(String(localized: "Counts")) {
                LabeledContent(String(localized: "Characters"), value: "\(input.count)")
                LabeledContent(String(localized: "Words"), value: "\(input.split { $0.isWhitespace }.count)")
                LabeledContent(String(localized: "Lines"), value: "\(input.components(separatedBy: "\n").count)")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Case"))
    }
}

struct ColorTool: View {
    @State private var color = Color.blue
    @State private var hex = "#007AFF"
    var body: some View {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = Int(round(r * 255)), gi = Int(round(g * 255)), bi = Int(round(b * 255))
        let hexValue = String(format: "#%02X%02X%02X", max(0, min(255, ri)), max(0, min(255, gi)), max(0, min(255, bi)))
        return Form {
            SCSection {
                RoundedRectangle(cornerRadius: 14).fill(color).frame(height: 80)
                ColorPicker(String(localized: "Pick color"), selection: $color, supportsOpacity: false)
                HStack {
                    TextField("#RRGGBB", text: $hex).font(.body.monospaced())
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button(String(localized: "Apply")) {
                        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                        if clean.count == 6, UInt64(clean, radix: 16) != nil { color = Color(hex: clean) }
                    }
                }
            }
            SCSection(String(localized: "Values")) {
                ToolOutput(text: """
                HEX   \(hexValue)
                RGB   rgb(\(ri), \(gi), \(bi))
                Swift Color(red: \(String(format: "%.3f", r)), green: \(String(format: "%.3f", g)), blue: \(String(format: "%.3f", b)))
                CSS   \(hexValue.lowercased())
                """)
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Color"))
    }
}
