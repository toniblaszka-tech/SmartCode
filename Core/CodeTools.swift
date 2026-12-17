import Foundation

// MARK: - Line diff

/// Line-based diff with hunks that can be accepted one by one.
public struct LineDiff: Sendable {
    public enum Op: Equatable, Sendable {
        case equal(String), delete(String), insert(String)
    }

    public struct Hunk: Identifiable, Sendable {
        public let id: Int
        /// Range in `ops` (only deletes and inserts).
        public let range: Range<Int>
        /// 1-based line number in the original file where the change starts.
        public let oldLine: Int
        public let removed: [String]
        public let added: [String]
    }

    public let ops: [Op]
    public let hunks: [Hunk]

    public var addedLines: Int { hunks.reduce(0) { $0 + $1.added.count } }
    public var removedLines: Int { hunks.reduce(0) { $0 + $1.removed.count } }
    public var isEmpty: Bool { hunks.isEmpty }

    public init(old: String, new: String) {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        let ops = Self.diff(a, b)
        self.ops = ops
        var hunks: [Hunk] = []
        var i = 0
        var oldLine = 1
        while i < ops.count {
            if case .equal = ops[i] { oldLine += 1; i += 1; continue }
            let start = i
            let startLine = oldLine
            var removed: [String] = [], added: [String] = []
            while i < ops.count {
                switch ops[i] {
                case .equal: break
                case .delete(let l): removed.append(l); oldLine += 1; i += 1; continue
                case .insert(let l): added.append(l); i += 1; continue
                }
                break
            }
            hunks.append(Hunk(id: hunks.count, range: start..<i, oldLine: startLine, removed: removed, added: added))
        }
        self.hunks = hunks
    }

    /// Builds the result keeping only the accepted hunks (others keep the original lines).
    public func apply(accepted: Set<Int>) -> String {
        var out: [String] = []
        var hunkAt: [Int: Hunk] = [:]
        for h in hunks { hunkAt[h.range.lowerBound] = h }
        var i = 0
        while i < ops.count {
            if let h = hunkAt[i] {
                if accepted.contains(h.id) { out.append(contentsOf: h.added) } else { out.append(contentsOf: h.removed) }
                i = h.range.upperBound
                continue
            }
            if case .equal(let l) = ops[i] { out.append(l) }
            i += 1
        }
        return out.joined(separator: "\n")
    }

    /// LCS diff after trimming the common prefix and suffix. Very large middles become one change.
    static func diff(_ a: [String], _ b: [String]) -> [Op] {
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let am = Array(a[prefix..<(a.count - suffix)])
        let bm = Array(b[prefix..<(b.count - suffix)])
        var ops: [Op] = a[..<prefix].map { .equal($0) }
        let n = am.count, m = bm.count
        if n == 0 {
            ops += bm.map { .insert($0) }
        } else if m == 0 {
            ops += am.map { .delete($0) }
        } else if n * m > 4_000_000 {
            ops += am.map { .delete($0) } + bm.map { .insert($0) }
        } else {
            // dp[i][j] = LCS length of am[i...] and bm[j...]
            var dp = [Int32](repeating: 0, count: (n + 1) * (m + 1))
            let w = m + 1
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    dp[i * w + j] = am[i] == bm[j] ? dp[(i + 1) * w + j + 1] + 1 : max(dp[(i + 1) * w + j], dp[i * w + j + 1])
                }
            }
            var i = 0, j = 0
            while i < n, j < m {
                if am[i] == bm[j] { ops.append(.equal(am[i])); i += 1; j += 1 }
                else if dp[(i + 1) * w + j] >= dp[i * w + j + 1] { ops.append(.delete(am[i])); i += 1 }
                else { ops.append(.insert(bm[j])); j += 1 }
            }
            while i < n { ops.append(.delete(am[i])); i += 1 }
            while j < m { ops.append(.insert(bm[j])); j += 1 }
        }
        ops += a[(a.count - suffix)...].map { .equal($0) }
        return ops
    }
}

// MARK: - Error detection

/// Recognises pasted error messages, stack traces and failing build output.
public enum ErrorDetector {
    static let strong = [
        "Traceback (most recent call last)", "Exception in thread", "panic:", "npm ERR!", "fatal error:", "Fatal error:",
        "Uncaught ", "EXC_BAD_ACCESS", "Segmentation fault", "Unhandled Exception", "UnhandledPromiseRejection",
        "error[E", "BUILD FAILED", "Build failed", "** BUILD FAILED **", "Compilation failed", "FAILED (failures=",
        "Thread 1:", "NullPointerException", "Stack trace:", "stack backtrace:", "Caused by:", "Process finished with exit code 1",
    ]
    static let weak = [
        "Error:", "error:", "ERROR", "Exception", "TypeError", "ReferenceError", "SyntaxError", "ValueError", "KeyError",
        "AttributeError", "ImportError", "ModuleNotFoundError", "IndexError", "NameError", "undefined is not", "is not defined",
        "Cannot find", "cannot find", "not found", "No such file", "failed", "Failed", "denied", "warning:", "exit code",
        "line ", "Unexpected token", "Cannot read properties", "is not a function", "expected", "invalid", "Invalid",
    ]
    static let frame = try! NSRegularExpression(pattern: #"(^\s+at .+[:(]\d+)|(File ".+", line \d+)|(\.(swift|js|ts|tsx|py|java|kt|go|rs|c|cpp|cs|rb|php):\d+(:\d+)?)"#,
                                               options: [.anchorsMatchLines])

    public static func looksLikeError(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 15 else { return false }
        if strong.contains(where: t.contains) { return true }
        let frames = frame.numberOfMatches(in: t, range: NSRange(t.startIndex..., in: t))
        if frames >= 1 && weak.contains(where: t.contains) { return true }
        if frames >= 2 { return true }
        let hits = weak.filter { t.contains($0) }.count
        let lines = t.split(separator: "\n").count
        return hits >= 3 || (hits >= 2 && lines >= 2)
    }

    /// Instructions added when the user asks for help with an error.
    public static let helpInstructions = """
    The user pasted an error. Answer in this structure, in the user's language:
    1. **Cause** – what the error means and the most likely reason, in one or two plain sentences.
    2. **Fix** – the concrete solution with corrected code (complete, ready to paste) or exact commands.
    3. **Why it works** – one short explanation.
    4. **Prevent it** – one tip, only if useful.
    If information is missing to be sure, say which file or output you need, but still give the most likely fix.
    """
}

// MARK: - Project context

/// Chooses which project files the AI sees, within a size budget.
public enum ProjectContextBuilder {
    public struct File: Sendable {
        public var path: String
        public var text: String?     // nil = binary
        public init(path: String, text: String?) { self.path = path; self.text = text }
    }

    public struct Result: Sendable {
        public var prompt: String
        public var included: [String]
        public var omitted: [String]
        public var characters: Int
    }

    static let keyFiles: Set<String> = ["package.json", "Package.swift", "requirements.txt", "pyproject.toml", "Cargo.toml",
                                        "go.mod", "README.md", "readme.md", "index.html", "pubspec.yaml", "build.gradle",
                                        "build.gradle.kts", "composer.json", "Gemfile", "tsconfig.json", "vite.config.ts",
                                        "next.config.js", "Dockerfile", "project.yml", "main.py", "app.py"]
    static func isNoise(_ path: String) -> Bool {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "Podfile.lock", "Cargo.lock", "poetry.lock", "composer.lock"].contains(name)
            || name.hasSuffix(".min.js") || name.hasSuffix(".min.css") || name.hasSuffix(".map") || name.hasSuffix(".svg")
    }

    public static func build(projectName: String, files: [File], query: String, budgetCharacters: Int) -> Result {
        let sortedPaths = files.map(\.path).sorted()
        var tree = sortedPaths.prefix(400).joined(separator: "\n")
        if sortedPaths.count > 400 { tree += "\n… (\(sortedPaths.count - 400) more)" }

        let q = query.lowercased()
        let words = Set(q.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init).filter { $0.count >= 4 })
        func score(_ f: File) -> Int {
            guard let text = f.text, !isNoise(f.path) else { return Int.min }
            let path = f.path.lowercased()
            let name = (path.split(separator: "/").last.map(String.init) ?? path)
            var s = 0
            if q.contains(path) || q.contains(name) { s += 1_000 }
            if let stem = name.split(separator: ".").first, stem.count >= 3, words.contains(String(stem)) { s += 300 }
            if keyFiles.contains(f.path.split(separator: "/").last.map(String.init) ?? "") { s += 60 }
            let lower = text.lowercased()
            for w in words where lower.contains(w) || path.contains(w) { s += 25 }
            s -= min(40, text.count / 4_000)          // prefer small files
            s -= f.path.split(separator: "/").count * 2  // prefer shallow files
            return s
        }

        var budget = max(0, budgetCharacters - tree.count - 600)
        var included: [String] = [], omitted: [String] = []
        var blocks: [String] = []
        let ranked = files.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }
        for (f, s) in ranked {
            guard let text = f.text, s != Int.min else { omitted.append(f.path); continue }
            let maxPerFile = 60_000
            var body = text
            var note = ""
            if body.count > maxPerFile { body = String(body.prefix(maxPerFile)); note = " truncated=\"true\"" }
            let block = "<file path=\"\(f.path)\"\(note)>\n\(body)\n</file>"
            if block.count <= budget {
                blocks.append(block)
                included.append(f.path)
                budget -= block.count
            } else {
                omitted.append(f.path)
            }
        }
        var prompt = """
        This chat belongs to the project "\(projectName)". Its files (paths relative to the project root):
        \(tree)

        """
        if !blocks.isEmpty { prompt += "Contents of the most relevant files:\n" + blocks.joined(separator: "\n\n") + "\n\n" }
        if !omitted.isEmpty {
            prompt += "Not included for size (ask the user if you need one): \(omitted.prefix(40).joined(separator: ", "))\n\n"
        }
        prompt += """
        Use these files as the source of truth. When you change or add project files, output every changed file \
        COMPLETELY (not just the changed lines), each in its own fenced code block preceded by a line `File: <path>` \
        using the exact project path. The user reviews and accepts the changes one by one.
        """
        return Result(prompt: prompt, included: included, omitted: omitted, characters: prompt.count)
    }
}

// MARK: - Attachment support

/// Which attachment types a model can actually read (so the app can say so instead of silently dropping them).
public enum AttachmentSupport {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case image, pdf, text
    }

    public static func kinds(in parts: [ContentPart]) -> Set<Kind> {
        var kinds = Set<Kind>()
        for part in parts {
            switch part {
            case .image: kinds.insert(.image)
            case .file(_, _, let mime): kinds.insert(mime == "application/pdf" ? .pdf : .text)
            default: break
            }
        }
        return kinds
    }

    public static func canRead(_ kind: Kind, model: AIModel) -> Bool {
        switch kind {
        case .text: return true
        case .image: return model.capabilities.contains(.vision)
        case .pdf: return (model.provider == .openAI || model.provider == .anthropic) && model.capabilities.contains(.vision)
        }
    }

    public static func unsupported(_ parts: [ContentPart], model: AIModel) -> [Kind] {
        kinds(in: parts).filter { !canRead($0, model: model) }.sorted { $0.rawValue < $1.rawValue }
    }

    public static func names(_ kinds: [Kind]) -> String {
        kinds.map { kind -> String in
            switch kind {
            case .image: return String(localized: "images")
            case .pdf: return String(localized: "PDFs")
            case .text: return String(localized: "text files")
            }
        }.joined(separator: " & ")
    }

    /// A short, friendly explanation, or nil when everything can be read.
    public static func message(_ kinds: [Kind], model: AIModel) -> String? {
        guard !kinds.isEmpty else { return nil }
        let names = names(kinds)
        return String(localized: "\(model.displayName) can't read \(names). Choose another model (e.g. ChatGPT or Claude) or remove the attachment.")
    }
}
