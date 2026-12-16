import Foundation

// MARK: - Public types

/// A tool offered by a connected MCP server.
public struct MCPTool: Codable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var title: String?
    public var description: String
    public var inputSchemaJSON: String
    /// From the server's `readOnlyHint` annotation. Tools without it are treated as writing.
    public var readOnly: Bool
    public var destructive: Bool
    /// `x-mcp-header` mappings (property path → header name), mirrored into `Mcp-Param-*` headers.
    public var headerParams: [HeaderParam]

    public struct HeaderParam: Codable, Sendable, Hashable {
        public var path: [String]
        public var header: String
    }

    public var displayName: String { title ?? name }

    public init(name: String, title: String? = nil, description: String, inputSchemaJSON: String,
                readOnly: Bool, destructive: Bool, headerParams: [HeaderParam] = []) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchemaJSON = inputSchemaJSON
        self.readOnly = readOnly
        self.destructive = destructive
        self.headerParams = headerParams
    }
}

public struct MCPToolResult: Sendable, Equatable {
    public var text: String
    public var isError: Bool
    public init(text: String, isError: Bool) {
        self.text = text
        self.isError = isError
    }
}

/// Parsed `WWW-Authenticate: Bearer …` challenge (RFC 6750 / RFC 9728).
public struct MCPAuthChallenge: Sendable, Equatable {
    public var resourceMetadata: URL?
    public var scope: String?
    public var error: String?

    public init(resourceMetadata: URL? = nil, scope: String? = nil, error: String? = nil) {
        self.resourceMetadata = resourceMetadata
        self.scope = scope
        self.error = error
    }

    public static func parse(_ header: String?) -> MCPAuthChallenge {
        guard let header else { return MCPAuthChallenge() }
        var values: [String: String] = [:]
        // key="value" or key=token pairs
        let pattern = #"([A-Za-z_]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s,]+))"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = header as NSString
            for m in regex.matches(in: header, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: m.range(at: 1)).lowercased()
                let value = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ns.substring(with: m.range(at: 3))
                values[key] = value
            }
        }
        return MCPAuthChallenge(resourceMetadata: values["resource_metadata"].flatMap(URL.init(string:)),
                                scope: values["scope"], error: values["error"])
    }
}

public enum MCPError: Error, LocalizedError, Sendable, Equatable {
    case authorizationRequired(MCPAuthChallenge)
    case http(Int, String)
    case rpc(Int, String)
    case invalidResponse(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .authorizationRequired: return String(localized: "Sign-in required for this connector.")
        case .http(let code, let msg): return "HTTP \(code): \(msg)"
        case .rpc(_, let msg): return msg
        case .invalidResponse(let msg): return String(localized: "Unexpected server response: \(msg)")
        case .unsupported(let msg): return msg
        }
    }
}

// MARK: - Client

/// Model Context Protocol client for the Streamable HTTP transport.
///
/// Dual-era (per the 2026-07-28 spec's backward-compatibility rules): it first sends a
/// modern stateless request (per-request `_meta`, `Mcp-Method`/`Mcp-Name` headers) and
/// falls back to the legacy `initialize` handshake (2025-xx versions, `Mcp-Session-Id`)
/// when the server answers 400/404/405 without a recognized modern JSON-RPC error.
public actor MCPClient {
    public static let modernVersion = "2026-07-28"
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    static let modernErrorCodes: Set<Int> = [-32022, -32020, -32021, -32601, -32602, -32603]

    enum Era: Equatable {
        case unknown
        case modern(String)
        case legacy(version: String, session: String?)
    }

    public nonisolated let endpoint: URL
    private let transport: HTTPTransport
    private let token: @Sendable () async throws -> String?
    private let clientVersion: String
    private var era: Era = .unknown
    private var nextID = 1
    private var toolsByName: [String: MCPTool] = [:]

    public init(endpoint: URL,
                transport: HTTPTransport = URLSessionTransport(),
                clientVersion: String = "1.0",
                token: @escaping @Sendable () async throws -> String?) {
        self.endpoint = endpoint
        self.transport = transport
        self.clientVersion = clientVersion
        self.token = token
    }

    // MARK: API

    /// All tools (follows pagination, max. 20 pages). Invalid `x-mcp-header` tools are dropped.
    public func listTools() async throws -> [MCPTool] {
        var tools: [MCPTool] = []
        var cursor: String?
        for _ in 0..<20 {
            var params: [String: Any] = [:]
            if let cursor { params["cursor"] = cursor }
            let result = try await request(method: "tools/list", params: params)
            for raw in result["tools"] as? [[String: Any]] ?? [] {
                if let tool = Self.parseTool(raw) { tools.append(tool) }
            }
            cursor = result["nextCursor"] as? String
            if cursor == nil || cursor?.isEmpty == true { break }
        }
        toolsByName = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return tools
    }

    public func callTool(name: String, argumentsJSON: String) async throws -> MCPToolResult {
        let args = JSON.object(argumentsJSON) ?? [:]
        var headers: [String: String] = [:]
        if let tool = toolsByName[name] {
            for param in tool.headerParams {
                if let value = Self.value(at: param.path, in: args), let encoded = Self.headerString(value) {
                    headers["Mcp-Param-\(param.header)"] = encoded
                }
            }
        }
        let result = try await request(method: "tools/call", params: ["name": name, "arguments": args],
                                       nameHeader: name, extraHeaders: headers)
        if result["inputRequests"] != nil || result["resultType"] as? String == "input_required" {
            return MCPToolResult(text: "This tool needs interactive input, which SmartCode does not support yet.", isError: true)
        }
        return Self.flatten(result)
    }

    // MARK: JSON-RPC

    private func request(method: String, params: [String: Any], nameHeader: String? = nil,
                         extraHeaders: [String: String] = [:]) async throws -> [String: Any] {
        switch era {
        case .legacy:
            return try await legacyRequest(method: method, params: params, nameHeader: nameHeader, extraHeaders: extraHeaders)
        case .unknown, .modern:
            var version = Self.modernVersion
            if case .modern(let v) = era { version = v }
            for _ in 0..<3 {
                let outcome = try await post(method: method, params: modernParams(params, version: version),
                                             version: version, session: nil, nameHeader: nameHeader, extraHeaders: extraHeaders)
                switch outcome {
                case .result(let result, _):
                    era = .modern(version)
                    return result
                case .rpcError(let code, let message, let data, let status):
                    if code == -32022, let supported = (data?["supported"] as? [String]) {
                        // Modern server, other version: pick one we speak.
                        if let modern = supported.first(where: { $0 >= Self.modernVersion }), modern != version {
                            version = modern; continue
                        }
                        if let legacy = Self.legacyVersions.first(where: { supported.contains($0) }) {
                            era = .legacy(version: legacy, session: nil)
                            initialized = false
                            return try await legacyRequest(method: method, params: params, nameHeader: nameHeader, extraHeaders: extraHeaders)
                        }
                        throw MCPError.unsupported(String(localized: "This server uses an MCP version SmartCode doesn't support yet."))
                    }
                    if era == .unknown, [400, 404, 405].contains(status), !Self.modernErrorCodes.contains(code) {
                        return try await fallBackToLegacy(method: method, params: params, nameHeader: nameHeader, extraHeaders: extraHeaders)
                    }
                    if code == -32601 { throw MCPError.unsupported(String(localized: "The server does not support \(method).")) }
                    throw MCPError.rpc(code, message)
                case .notJSONRPC(let status, let body):
                    if era == .unknown, [400, 404, 405, 406, 415].contains(status) {
                        return try await fallBackToLegacy(method: method, params: params, nameHeader: nameHeader, extraHeaders: extraHeaders)
                    }
                    throw MCPError.http(status, String(body.prefix(300)))
                }
            }
            throw MCPError.unsupported(String(localized: "Protocol version negotiation failed."))
        }
    }

    private func fallBackToLegacy(method: String, params: [String: Any], nameHeader: String?,
                                  extraHeaders: [String: String]) async throws -> [String: Any] {
        era = .legacy(version: Self.legacyVersions[0], session: nil)
        initialized = false
        return try await legacyRequest(method: method, params: params, nameHeader: nameHeader, extraHeaders: extraHeaders)
    }

    private func initializeLegacy() async throws {
        guard case .legacy(let requested, _) = era else { return }
        let params: [String: Any] = [
            "protocolVersion": requested,
            "capabilities": [String: Any](),
            "clientInfo": ["name": "SmartCode", "version": clientVersion],
        ]
        let outcome = try await post(method: "initialize", params: params, version: requested, session: nil, nameHeader: nil, extraHeaders: [:])
        switch outcome {
        case .result(let result, let session):
            let version = result["protocolVersion"] as? String ?? requested
            era = .legacy(version: version, session: session)
            initialized = true
            _ = try? await post(method: "notifications/initialized", params: nil, version: version, session: session,
                                nameHeader: nil, extraHeaders: [:], isNotification: true)
        case .rpcError(_, let message, _, _):
            throw MCPError.rpc(-1, message)
        case .notJSONRPC(let status, let body):
            throw MCPError.http(status, String(body.prefix(300)))
        }
    }

    private func legacyRequest(method: String, params: [String: Any], nameHeader: String?,
                               extraHeaders: [String: String], retried: Bool = false) async throws -> [String: Any] {
        if !initialized { try await initializeLegacy() }
        guard case .legacy(let version, let session) = era else { throw MCPError.invalidResponse("state") }
        let outcome = try await post(method: method, params: params, version: version, session: session,
                                     nameHeader: nameHeader, extraHeaders: extraHeaders)
        switch outcome {
        case .result(let result, _):
            return result
        case .rpcError(let code, let message, _, _):
            throw MCPError.rpc(code, message)
        case .notJSONRPC(let status, let body):
            if status == 404, session != nil, !retried {
                // Session expired: start a new one once.
                era = .legacy(version: version, session: nil)
                initialized = false
                return try await legacyRequest(method: method, params: params, nameHeader: nameHeader, extraHeaders: extraHeaders, retried: true)
            }
            throw MCPError.http(status, String(body.prefix(300)))
        }
    }

    private var initialized = false

    private func modernParams(_ params: [String: Any], version: String) -> [String: Any] {
        var p = params
        var meta = p["_meta"] as? [String: Any] ?? [:]
        meta["io.modelcontextprotocol/protocolVersion"] = version
        meta["io.modelcontextprotocol/clientInfo"] = ["name": "SmartCode", "version": clientVersion]
        meta["io.modelcontextprotocol/clientCapabilities"] = [String: Any]()
        p["_meta"] = meta
        return p
    }

    enum Outcome {
        case result([String: Any], session: String?)
        case rpcError(code: Int, message: String, data: [String: Any]?, status: Int)
        case notJSONRPC(status: Int, body: String)
    }

    private func post(method: String, params: [String: Any]?, version: String, session: String?,
                      nameHeader: String?, extraHeaders: [String: String], isNotification: Bool = false) async throws -> Outcome {
        let id = nextID
        nextID += 1
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params { body["params"] = params }
        if !isNotification { body["id"] = id }

        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = method == "tools/call" ? 300 : 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        urlRequest.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        urlRequest.setValue(method, forHTTPHeaderField: "Mcp-Method")
        if let nameHeader { urlRequest.setValue(Self.headerString(nameHeader) ?? nameHeader, forHTTPHeaderField: "Mcp-Name") }
        if let session { urlRequest.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        for (k, v) in extraHeaders { urlRequest.setValue(v, forHTTPHeaderField: k) }
        if let token = try await token(), !token.isEmpty {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try JSON.data(body)

        let (lines, response) = try await transport.lines(for: urlRequest)
        let status = response.statusCode
        if status == 401 || (status == 403 && (response.value(forHTTPHeaderField: "WWW-Authenticate") ?? "").contains("insufficient_scope")) {
            _ = await transport.collectBody(lines, limit: 2_000)
            throw MCPError.authorizationRequired(MCPAuthChallenge.parse(response.value(forHTTPHeaderField: "WWW-Authenticate")))
        }
        let newSession = response.value(forHTTPHeaderField: "Mcp-Session-Id") ?? session
        if isNotification {
            _ = await transport.collectBody(lines, limit: 2_000)
            return .result([:], session: newSession)
        }
        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()

        var message: [String: Any]?
        if contentType.contains("text/event-stream") {
            var parser = SSEParser()
            var dataBuffer = ""
            for try await line in lines {
                try Task.checkCancellation()
                guard let event = parser.consume(line) else { continue }
                dataBuffer = event.data
                guard let json = JSON.object(dataBuffer) else { continue }
                // Skip request-scoped notifications (progress, logging); wait for our response.
                if (json["id"] as? Int) == id || (json["id"] as? String) == String(id) { message = json; break }
            }
        } else {
            let text = await transport.collectBody(lines, limit: 4_000_000)
            message = JSON.object(text)
            if message == nil {
                return .notJSONRPC(status: status, body: text)
            }
        }
        guard let message else {
            return .notJSONRPC(status: status, body: "")
        }
        if let error = message["error"] as? [String: Any] {
            return .rpcError(code: error["code"] as? Int ?? 0, message: error["message"] as? String ?? "error",
                             data: error["data"] as? [String: Any], status: status)
        }
        guard (200..<300).contains(status) else {
            return .notJSONRPC(status: status, body: "")
        }
        return .result(message["result"] as? [String: Any] ?? [:], session: newSession)
    }

    // MARK: Parsing helpers

    static func parseTool(_ raw: [String: Any]) -> MCPTool? {
        guard let name = raw["name"] as? String, !name.isEmpty else { return nil }
        let schema = raw["inputSchema"] as? [String: Any] ?? ["type": "object", "properties": [String: Any]()]
        guard let headers = headerParams(in: schema) else { return nil } // invalid x-mcp-header → reject tool
        let annotations = raw["annotations"] as? [String: Any]
        let schemaJSON = (try? JSON.data(schema)).flatMap { String(data: $0, encoding: .utf8) } ?? #"{"type":"object"}"#
        return MCPTool(name: name,
                       title: raw["title"] as? String ?? annotations?["title"] as? String,
                       description: String((raw["description"] as? String ?? "").prefix(1_500)),
                       inputSchemaJSON: schemaJSON,
                       readOnly: annotations?["readOnlyHint"] as? Bool ?? false,
                       destructive: annotations?["destructiveHint"] as? Bool ?? !(annotations?["readOnlyHint"] as? Bool ?? false),
                       headerParams: headers)
    }

    /// Collects `x-mcp-header` annotations reachable via `properties` only. Nil = invalid schema.
    static func headerParams(in schema: [String: Any]) -> [MCPTool.HeaderParam]? {
        var result: [MCPTool.HeaderParam] = []
        var seen = Set<String>()
        let tchar = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~").union(.alphanumerics)
        func walk(_ node: [String: Any], path: [String]) -> Bool {
            for (key, value) in node["properties"] as? [String: Any] ?? [:] {
                guard let prop = value as? [String: Any] else { continue }
                if let header = prop["x-mcp-header"] {
                    guard let h = header as? String, !h.isEmpty,
                          h.unicodeScalars.allSatisfy({ $0.isASCII && tchar.contains($0) }),
                          seen.insert(h.lowercased()).inserted,
                          ["string", "integer", "boolean"].contains(prop["type"] as? String ?? "") else { return false }
                    result.append(.init(path: path + [key], header: h))
                }
                if !walk(prop, path: path + [key]) { return false }
            }
            return true
        }
        return walk(schema, path: []) ? result : nil
    }

    static func value(at path: [String], in object: [String: Any]) -> Any? {
        var current: Any? = object
        for key in path { current = (current as? [String: Any])?[key] }
        if current is NSNull { return nil }
        return current
    }

    /// Header value encoding incl. the `=?base64?…?=` sentinel for unsafe values.
    static func headerString(_ value: Any) -> String? {
        let s: String
        switch value {
        case let b as Bool: s = b ? "true" : "false"
        case let i as Int: s = String(i)
        case let str as String: s = str
        case let n as NSNumber: s = n.stringValue
        default: return nil
        }
        let safe = s.unicodeScalars.allSatisfy { ($0.value >= 0x20 && $0.value <= 0x7E) || $0 == "\t" }
            && s.trimmingCharacters(in: .whitespaces) == s
            && !(s.hasPrefix("=?base64?") && s.hasSuffix("?="))
        return safe ? s : "=?base64?\(Data(s.utf8).base64EncodedString())?="
    }

    /// Turns a CallToolResult into text for the model (max. ~60k characters).
    static func flatten(_ result: [String: Any]) -> MCPToolResult {
        var pieces: [String] = []
        for item in result["content"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "text":
                if let t = item["text"] as? String { pieces.append(t) }
            case "resource":
                let r = item["resource"] as? [String: Any]
                if let t = r?["text"] as? String { pieces.append(t) }
                else if let uri = r?["uri"] as? String { pieces.append("[resource] \(uri)") }
            case "resource_link":
                pieces.append("[link] \(item["name"] as? String ?? "") \(item["uri"] as? String ?? "")")
            case "image":
                pieces.append("[image omitted]")
            case "audio":
                pieces.append("[audio omitted]")
            default:
                break
            }
        }
        if pieces.isEmpty, let structured = result["structuredContent"],
           let data = try? JSON.data(structured), let text = String(data: data, encoding: .utf8) {
            pieces.append(text)
        }
        var text = pieces.joined(separator: "\n\n")
        if text.count > 60_000 { text = String(text.prefix(60_000)) + "\n…[truncated]" }
        return MCPToolResult(text: text.isEmpty ? "(empty result)" : text, isError: result["isError"] as? Bool ?? false)
    }
}
