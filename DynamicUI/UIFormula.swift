import Foundation

/// Safe arithmetic for interactive calculators. Supports numbers, variables, + - * / ^ %,
/// parentheses and a fixed set of math functions. Nothing else is possible: no code is executed.
public struct UIFormula: Sendable, Equatable, CustomStringConvertible {
    public indirect enum Node: Sendable, Equatable {
        case number(Double)
        case variable(String)
        case unary(Character, Node)
        case binary(Character, Node, Node)
        case call(String, [Node])
    }

    public enum FormulaError: Error, Equatable {
        case syntax(String)
        case unknownVariable(String)
        case unknownFunction(String)
        case tooComplex
    }

    public static let functions: Set<String> = ["min", "max", "round", "abs", "sqrt", "pow", "log", "ln", "exp", "floor", "ceil", "log10"]

    public let source: String
    public let root: Node
    public var description: String { source }

    public init(_ source: String) throws {
        guard source.count <= 500 else { throw FormulaError.tooComplex }
        var p = Parser(Array(source))
        let node = try p.expression()
        p.skipSpaces()
        guard p.atEnd else { throw FormulaError.syntax(String(localized: "Unexpected character in formula")) }
        guard p.nodeCount <= 400 else { throw FormulaError.tooComplex }
        self.source = source
        self.root = node
    }

    /// Variables referenced by the formula.
    public var variables: Set<String> {
        var out = Set<String>()
        func walk(_ n: Node) {
            switch n {
            case .number: break
            case .variable(let v): out.insert(v)
            case .unary(_, let a): walk(a)
            case .binary(_, let a, let b): walk(a); walk(b)
            case .call(_, let args): args.forEach(walk)
            }
        }
        walk(root)
        return out
    }

    public func evaluate(_ vars: [String: Double]) throws -> Double {
        try Self.eval(root, vars)
    }

    private static func eval(_ n: Node, _ vars: [String: Double]) throws -> Double {
        switch n {
        case .number(let d): return d
        case .variable(let v):
            guard let d = vars[v] else { throw FormulaError.unknownVariable(v) }
            return d
        case .unary(let op, let a):
            let x = try eval(a, vars)
            return op == "-" ? -x : x
        case .binary(let op, let a, let b):
            let x = try eval(a, vars), y = try eval(b, vars)
            switch op {
            case "+": return x + y
            case "-": return x - y
            case "*": return x * y
            case "/": return x / y
            case "%": return x.truncatingRemainder(dividingBy: y)
            case "^": return pow(x, y)
            default: throw FormulaError.syntax(String(op))
            }
        case .call(let name, let args):
            let v = try args.map { try eval($0, vars) }
            func need(_ n: Int) throws { if v.count != n { throw FormulaError.syntax(name) } }
            switch name {
            case "min": guard let m = v.min() else { throw FormulaError.syntax(name) }; return m
            case "max": guard let m = v.max() else { throw FormulaError.syntax(name) }; return m
            case "round":
                if v.count == 2 { let f = pow(10, v[1].rounded()); return (v[0] * f).rounded() / f }
                try need(1); return v[0].rounded()
            case "abs": try need(1); return abs(v[0])
            case "sqrt": try need(1); return v[0].squareRoot()
            case "pow": try need(2); return pow(v[0], v[1])
            case "log", "ln": try need(1); return Foundation.log(v[0])
            case "log10": try need(1); return Foundation.log10(v[0])
            case "exp": try need(1); return Foundation.exp(v[0])
            case "floor": try need(1); return v[0].rounded(.down)
            case "ceil": try need(1); return v[0].rounded(.up)
            default: throw FormulaError.unknownFunction(name)
            }
        }
    }

    // Recursive-descent parser: expr = term (('+'|'-') term)*, term = power (('*'|'/'|'%') power)*,
    // power = unary ('^' power)?, unary = ('-'|'+') unary | primary.
    private struct Parser {
        let chars: [Character]
        var i = 0
        var nodeCount = 0
        var depth = 0
        init(_ chars: [Character]) { self.chars = chars }

        var atEnd: Bool { i >= chars.count }
        mutating func skipSpaces() { while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 } }
        mutating func peek() -> Character? { skipSpaces(); return i < chars.count ? chars[i] : nil }

        mutating func node(_ n: Node) -> Node { nodeCount += 1; return n }

        mutating func expression() throws -> Node {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { throw FormulaError.tooComplex }
            var lhs = try term()
            while let c = peek(), c == "+" || c == "-" {
                i += 1
                lhs = node(.binary(c, lhs, try term()))
            }
            return lhs
        }

        mutating func term() throws -> Node {
            var lhs = try power()
            while let c = peek(), c == "*" || c == "/" || c == "%" || c == "×" || c == "÷" {
                i += 1
                let op: Character = c == "×" ? "*" : c == "÷" ? "/" : c
                lhs = node(.binary(op, lhs, try power()))
            }
            return lhs
        }

        mutating func power() throws -> Node {
            let base = try unary()
            if peek() == "^" { i += 1; return node(.binary("^", base, try power())) }
            return base
        }

        mutating func unary() throws -> Node {
            if let c = peek(), c == "-" || c == "+" || c == "−" {
                i += 1
                return node(.unary(c == "+" ? "+" : "-", try unary()))
            }
            return try primary()
        }

        mutating func primary() throws -> Node {
            guard let c = peek() else { throw FormulaError.syntax(String(localized: "Formula ends too early")) }
            if c == "(" {
                i += 1
                let e = try expression()
                guard peek() == ")" else { throw FormulaError.syntax(String(localized: "Missing closing parenthesis")) }
                i += 1
                return e
            }
            if c.isNumber || c == "." {
                var s = ""
                while i < chars.count, chars[i].isNumber || chars[i] == "." { s.append(chars[i]); i += 1 }
                if i < chars.count, chars[i] == "e" || chars[i] == "E",
                   i + 1 < chars.count, chars[i + 1].isNumber || chars[i + 1] == "-" || chars[i + 1] == "+" {
                    s.append("e"); i += 1
                    if chars[i] == "-" || chars[i] == "+" { s.append(chars[i]); i += 1 }
                    while i < chars.count, chars[i].isNumber { s.append(chars[i]); i += 1 }
                }
                guard let d = Double(s) else { throw FormulaError.syntax(s) }
                return node(.number(d))
            }
            if c.isLetter || c == "_" {
                var s = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" { s.append(chars[i]); i += 1 }
                if peek() == "(" {
                    let name = s.lowercased()
                    guard UIFormula.functions.contains(name) else { throw FormulaError.unknownFunction(s) }
                    i += 1
                    var args: [Node] = []
                    if peek() != ")" {
                        args.append(try expression())
                        while peek() == "," || peek() == ";" { i += 1; args.append(try expression()) }
                    }
                    guard peek() == ")" else { throw FormulaError.syntax(String(localized: "Missing closing parenthesis")) }
                    i += 1
                    return node(.call(name, args))
                }
                if s.lowercased() == "pi" { return node(.number(Double.pi)) }
                return node(.variable(s))
            }
            throw FormulaError.syntax(String(c))
        }
    }
}
