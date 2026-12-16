import Foundation
import Observation

/// A SmartCode plugin: a reusable skill that adds instructions and (optionally) a slash command.
/// Plugins are declarative JSON — they never run code on the device, so importing one is safe.
struct SmartPlugin: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String
    var summary: String
    /// Slash command without the slash, e.g. "review". Optional.
    var command: String?
    /// Instructions added to the system prompt when the command is used (or always, see alwaysOn).
    var instructions: String
    /// Apply to every message while enabled (e.g. "Always use TypeScript strict mode").
    var alwaysOn: Bool
    var category: String
    var version: String
    var author: String

    static let maxInstructionLength = 8_000

    /// Validation for imported plugins.
    func validated() throws -> SmartPlugin {
        var p = self
        p.id = p.id.trimmingCharacters(in: .whitespaces)
        p.name = String(p.name.prefix(60))
        p.summary = String(p.summary.prefix(200))
        p.command = p.command.map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" } }.flatMap { $0.isEmpty ? nil : String($0.prefix(24)) }
        guard !p.id.isEmpty, !p.name.isEmpty, !p.instructions.isEmpty else { throw PluginError.invalid(String(localized: "A plugin needs id, name and instructions.")) }
        guard p.instructions.count <= Self.maxInstructionLength else { throw PluginError.invalid(String(localized: "The plugin instructions are too long.")) }
        if p.icon.isEmpty { p.icon = "puzzlepiece.extension" }
        return p
    }
}

enum PluginError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let m) = self { return m }; return nil }
}

@Observable
@MainActor
final class PluginStore {
    private(set) var installed: [SmartPlugin] = []
    private(set) var enabled: Set<String> = []
    private let url: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("plugins.json")
        load()
    }

    struct Persisted: Codable { var installed: [SmartPlugin]; var enabled: [String] }

    private func load() {
        if let data = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(Persisted.self, from: data) {
            installed = p.installed
            enabled = Set(p.enabled)
        } else {
            // First launch: the coding essentials are ready to use.
            installed = PluginCatalog.all
            enabled = Set(PluginCatalog.all.filter { $0.command != nil }.map(\.id))
            save()
        }
        // New catalog plugins appear automatically; slash commands are ready to use.
        var added = false
        for p in PluginCatalog.all where !installed.contains(where: { $0.id == p.id }) {
            installed.append(p)
            if p.command != nil { enabled.insert(p.id) }
            added = true
        }
        if added { save() }
    }

    private func save() {
        let p = Persisted(installed: installed, enabled: Array(enabled))
        if let data = try? JSONEncoder().encode(p) { try? data.write(to: url, options: [.atomic, .completeFileProtection]) }
    }

    func isEnabled(_ p: SmartPlugin) -> Bool { enabled.contains(p.id) }

    func setEnabled(_ p: SmartPlugin, _ on: Bool) {
        if on { enabled.insert(p.id) } else { enabled.remove(p.id) }
        save()
    }

    func upsert(_ plugin: SmartPlugin) throws {
        let p = try plugin.validated()
        if let i = installed.firstIndex(where: { $0.id == p.id }) { installed[i] = p } else { installed.append(p) }
        enabled.insert(p.id)
        save()
    }

    func remove(_ p: SmartPlugin) {
        installed.removeAll { $0.id == p.id }
        enabled.remove(p.id)
        save()
    }

    /// Imports one plugin or an array of plugins from JSON.
    @discardableResult
    func importJSON(_ data: Data) throws -> Int {
        let decoder = JSONDecoder()
        if let many = try? decoder.decode([SmartPlugin].self, from: data) {
            try many.forEach(upsert)
            return many.count
        }
        let one = try decoder.decode(SmartPlugin.self, from: data)
        try upsert(one)
        return 1
    }

    func importFromURL(_ url: URL) async throws -> Int {
        guard url.scheme == "https" else { throw PluginError.invalid(String(localized: "Only HTTPS links are allowed.")) }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 200_000 else {
            throw PluginError.invalid(String(localized: "The plugin could not be downloaded."))
        }
        return try importJSON(data)
    }

    func exportJSON(_ p: SmartPlugin) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(data: encoder.encode(p), encoding: .utf8)) ?? "{}"
    }

    // MARK: Use in chat

    var commands: [SmartPlugin] { installed.filter { $0.command != nil && enabled.contains($0.id) } }

    func suggestions(for input: String) -> [SmartPlugin] {
        guard input.hasPrefix("/"), !input.contains(" "), !input.contains("\n") else { return [] }
        let q = input.dropFirst().lowercased()
        return commands.filter { q.isEmpty || $0.command!.hasPrefix(q) }.prefix(8).map { $0 }
    }

    /// Instructions for a message: always-on plugins plus the plugin of a leading /command.
    func instructions(for text: String) -> String? {
        var parts = installed.filter { $0.alwaysOn && enabled.contains($0.id) }.map { "[\($0.name)] \($0.instructions)" }
        if text.hasPrefix("/") {
            let cmd = text.dropFirst().prefix { !$0.isWhitespace }.lowercased()
            if let p = commands.first(where: { $0.command == cmd }) {
                parts.append("The user invoked /\(cmd) (\(p.name)). \(p.instructions)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}

/// Built-in plugin gallery, focused on what developers need every day.
enum PluginCatalog {
    static func make(_ id: String, _ name: String, _ icon: String, _ command: String?, _ summary: String,
                     _ instructions: String, alwaysOn: Bool = false, category: String = "Coding") -> SmartPlugin {
        SmartPlugin(id: "smartcode.\(id)", name: name, icon: icon, summary: summary, command: command,
                    instructions: instructions, alwaysOn: alwaysOn, category: category, version: "1.0", author: "SmartCode")
    }

    static let all: [SmartPlugin] = [
        make("website", "Website Builder", "globe", "website", "Complete website as ZIP with live preview.",
             "Build a complete, polished website as a multi-file project: index.html plus css/style.css, js/main.js and further pages if useful, and README.md. Put `File: path` on its own line before every code block. Modern, responsive design (mobile first, CSS grid/flex, custom properties, light/dark), semantic and accessible HTML, meta and Open Graph tags, smooth but subtle animations, realistic content instead of lorem ipsum, no external build step. Ask at most one question first only if the purpose is unclear; otherwise build it directly.", category: "Projects"),
        make("app", "Project Scaffold", "shippingbox", "project", "Full starter project with all files.",
             "Create a complete, runnable starter project for what the user describes (pick a sensible, current stack if none is given). Output every file with a `File: path` line before its code block, including config files, README.md with setup and run commands, and .gitignore. Keep it minimal but production-ready.", category: "Projects"),
        make("review", "Code Review", "checkmark.seal", "review", "Finds bugs, risks and style issues.",
             "Review the code like a senior engineer. List findings ordered by severity (Critical, Major, Minor) with line references, explain why, and give a corrected snippet for each. End with a short verdict."),
        make("fix", "Bug Fixer", "ladybug", "fix", "Finds the root cause and fixes it.",
             "Find the root cause of the bug or error. Explain it in 1–3 sentences, then give the complete fixed code. Mention how to verify the fix."),
        make("explain", "Explain Code", "text.magnifyingglass", "explain", "Explains code step by step.",
             "Explain the code step by step for a developer: purpose, control flow, important details and pitfalls. Use short sections."),
        make("test", "Unit Tests", "testtube.2", "test", "Writes thorough unit tests.",
             "Write complete, runnable unit tests in the idiomatic framework for the language (XCTest/Swift Testing, Jest/Vitest, pytest, JUnit …). Cover happy path, edge cases and errors. Include file names."),
        make("refactor", "Refactor", "arrow.triangle.2.circlepath", "refactor", "Cleaner code, same behaviour.",
             "Refactor for readability and maintainability without changing behaviour. Show the full refactored code and a short list of what changed and why."),
        make("optimize", "Performance", "gauge.with.dots.needle.67percent", "optimize", "Makes code faster and leaner.",
             "Analyse performance (complexity, allocations, I/O, rendering). Propose concrete optimisations with before/after code and expected impact."),
        make("security", "Security Audit", "lock.shield", "security", "Checks for vulnerabilities.",
             "Audit the code for security issues (injection, auth, secrets, unsafe deserialisation, XSS, SSRF, permissions). Rate each finding and give a fix."),
        make("docs", "Documentation", "doc.richtext", "docs", "Writes docs and comments.",
             "Write clear documentation: doc comments for public API in the language's style and a concise README section with usage examples."),
        make("commit", "Commit Message", "arrow.up.doc", "commit", "Conventional commit from a diff.",
             "Write a Conventional Commits message (type(scope): subject ≤ 72 chars, blank line, body with what and why) for the given diff or description. Output only the message in a code block."),
        make("regex", "Regex Builder", "textformat.abc.dottedunderline", "regex", "Builds and explains regex.",
             "Build a regular expression for the request. Give the pattern in a code block, explain each part, list test strings that match and don't match, and note flavour differences (JS, Swift, Python)."),
        make("sql", "SQL Helper", "cylinder.split.1x2", "sql", "Writes and optimises SQL.",
             "Write correct, efficient SQL (state the dialect you assume). Explain indexes that would help and point out N+1 or injection risks."),
        make("api", "API Designer", "point.3.connected.trianglepath.dotted", "api", "Designs REST/GraphQL APIs.",
             "Design the API: endpoints or schema, request/response examples in JSON, status codes, errors, auth and pagination. Keep it consistent and versionable."),
        make("shell", "Shell Command", "terminal", "shell", "The right terminal command.",
             "Give the exact shell command(s) for the task (macOS/Linux bash/zsh unless stated), each in a code block, with a one-line explanation and a warning for destructive commands."),
        make("swiftui", "SwiftUI Expert", "swift", nil, "Modern Swift & SwiftUI style.",
             "When writing Swift, use modern Swift (async/await, Observation, SwiftData where suitable), SwiftUI best practices, accessibility and previews.",
             alwaysOn: true),
        make("typescript", "TypeScript Strict", "chevron.left.forwardslash.chevron.right", nil, "Typed, strict TypeScript.",
             "When writing JavaScript/TypeScript, prefer strict TypeScript with explicit types, no any, ESM modules and modern syntax.",
             alwaysOn: true),
        make("tldr", "TL;DR", "text.badge.minus", "tldr", "Short summary of long text.", "Summarise in at most 5 bullet points, then one sentence with the key takeaway.", category: "Text"),
        make("translate", "Translator", "character.bubble", "translate", "Translates naturally.",
             "Translate the text naturally into the target language the user names (default: English if the text is German, otherwise German). Keep formatting and code unchanged.", category: "Text"),
    ]
}
