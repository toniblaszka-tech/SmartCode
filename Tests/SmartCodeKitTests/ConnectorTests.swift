import XCTest
@testable import SmartCodeKit

/// Transport whose answers are computed per request (for multi-step protocol tests).
final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    struct Response { var status: Int; var headers: [String: String] = [:]; var body: String }
    let handler: (URLRequest, [String: Any]) -> Response
    private(set) var requests: [URLRequest] = []
    private let lock = NSLock()

    init(_ handler: @escaping (URLRequest, [String: Any]) -> Response) { self.handler = handler }

    private func respond(_ request: URLRequest) -> (Response, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let r = handler(request, body)
        return (r, HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: nil, headerFields: r.headers)!)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (r, http) = respond(request)
        return (Data(r.body.utf8), http)
    }

    func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
        let (r, http) = respond(request)
        let lines = r.body.components(separatedBy: "\n")
        return (AsyncThrowingStream { c in lines.forEach { c.yield($0) }; c.finish() }, http)
    }

    var all: [URLRequest] { lock.withLock { requests } }
}

private let toolsJSON = #"{"tools":[{"name":"search_repos","description":"Search","inputSchema":{"type":"object","properties":{"q":{"type":"string"}}},"annotations":{"readOnlyHint":true}},{"name":"create_issue","inputSchema":{"type":"object","properties":{"region":{"type":"string","x-mcp-header":"Region"}}}}]}"#

final class MCPClientTests: XCTestCase {
    let endpoint = URL(string: "https://mcp.example.com/mcp")!

    func testModernServerListsToolsWithMetaAndHeaders() async throws {
        let transport = ScriptedTransport { req, body in
            let params = body["params"] as? [String: Any]
            let meta = params?["_meta"] as? [String: Any]
            XCTAssertEqual(meta?["io.modelcontextprotocol/protocolVersion"] as? String, "2026-07-28")
            XCTAssertEqual(req.value(forHTTPHeaderField: "MCP-Protocol-Version"), "2026-07-28")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Mcp-Method"), body["method"] as? String)
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
            if body["method"] as? String == "tools/call" {
                XCTAssertEqual(req.value(forHTTPHeaderField: "Mcp-Name"), "create_issue")
                XCTAssertEqual(req.value(forHTTPHeaderField: "Mcp-Param-Region"), "eu west")  // has space inside → plain is fine
                return .init(status: 200, headers: ["Content-Type": "application/json"],
                             body: #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"created #7"}]}}"#)
            }
            return .init(status: 200, headers: ["Content-Type": "application/json"],
                         body: #"{"jsonrpc":"2.0","id":1,"result":"# + toolsJSON + "}")
        }
        let client = MCPClient(endpoint: endpoint, transport: transport) { "tok" }
        let tools = try await client.listTools()
        XCTAssertEqual(tools.map(\.name), ["search_repos", "create_issue"])
        XCTAssertTrue(tools[0].readOnly)
        XCTAssertFalse(tools[1].readOnly)
        XCTAssertEqual(tools[1].headerParams.first?.header, "Region")
        let result = try await client.callTool(name: "create_issue", argumentsJSON: #"{"region":"eu west"}"#)
        XCTAssertEqual(result, MCPToolResult(text: "created #7", isError: false))
    }

    func testSSEResponseSkipsNotifications() async throws {
        let transport = ScriptedTransport { _, body in
            let id = body["id"] as? Int ?? 0
            return .init(status: 200, headers: ["Content-Type": "text/event-stream"], body: """
            event: message
            data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":1}}

            data: {"jsonrpc":"2.0","id":\(id),"result":\(toolsJSON)}

            """)
        }
        let client = MCPClient(endpoint: endpoint, transport: transport) { nil }
        let tools = try await client.listTools()
        XCTAssertEqual(tools.count, 2)
    }

    func testFallsBackToLegacyInitializeWithSession() async throws {
        var initialized = false
        let transport = ScriptedTransport { req, body in
            let method = body["method"] as? String
            if method == "initialize" {
                initialized = true
                return .init(status: 200, headers: ["Content-Type": "application/json", "Mcp-Session-Id": "s-1"],
                             body: #"{"jsonrpc":"2.0","id":\#(body["id"] as? Int ?? 0),"result":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
            }
            if method == "notifications/initialized" { return .init(status: 202, body: "") }
            guard initialized else {
                // Legacy server: rejects the modern request without a modern JSON-RPC error.
                return .init(status: 400, headers: ["Content-Type": "application/json"],
                             body: #"{"jsonrpc":"2.0","id":null,"error":{"code":-32000,"message":"Bad Request: No valid session ID provided"}}"#)
            }
            XCTAssertEqual(req.value(forHTTPHeaderField: "Mcp-Session-Id"), "s-1")
            XCTAssertEqual(req.value(forHTTPHeaderField: "MCP-Protocol-Version"), "2025-06-18")
            return .init(status: 200, headers: ["Content-Type": "application/json"],
                         body: #"{"jsonrpc":"2.0","id":\#(body["id"] as? Int ?? 0),"result":\#(toolsJSON)}"#)
        }
        let client = MCPClient(endpoint: endpoint, transport: transport) { nil }
        let tools = try await client.listTools()
        XCTAssertEqual(tools.count, 2)
        XCTAssertTrue(initialized)
    }

    func testUnauthorizedCarriesChallenge() async {
        let transport = ScriptedTransport { _, _ in
            .init(status: 401, headers: ["WWW-Authenticate": #"Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource", scope="read write""#], body: "")
        }
        let client = MCPClient(endpoint: endpoint, transport: transport) { nil }
        do {
            _ = try await client.listTools()
            XCTFail("expected auth error")
        } catch MCPError.authorizationRequired(let challenge) {
            XCTAssertEqual(challenge.resourceMetadata?.absoluteString, "https://mcp.example.com/.well-known/oauth-protected-resource")
            XCTAssertEqual(challenge.scope, "read write")
        } catch {
            XCTFail("\(error)")
        }
    }

    func testHeaderEncodingAndInvalidHeaderToolIsRejected() {
        XCTAssertEqual(MCPClient.headerString("us-west1"), "us-west1")
        XCTAssertEqual(MCPClient.headerString("Hello, 世界"), "=?base64?SGVsbG8sIOS4lueVjA==?=")
        XCTAssertEqual(MCPClient.headerString(" padded "), "=?base64?IHBhZGRlZCA=?=")
        XCTAssertEqual(MCPClient.headerString(true), "true")
        let bad: [String: Any] = ["name": "x", "inputSchema": ["type": "object", "properties": ["n": ["type": "number", "x-mcp-header": "N"]]]]
        XCTAssertNil(MCPClient.parseTool(bad))
    }

    func testFlattenResult() {
        let r = MCPClient.flatten(["content": [["type": "text", "text": "a"], ["type": "image", "data": "x"]], "isError": true])
        XCTAssertEqual(r.text, "a\n\n[image omitted]")
        XCTAssertTrue(r.isError)
    }

    /// Talks to real public MCP servers. Runs only when LIVE_MCP=1 (set in CI).
    func testLivePublicServers() async throws {
        guard ProcessInfo.processInfo.environment["LIVE_MCP"] == "1" else { throw XCTSkip("LIVE_MCP not set") }
        for url in ["https://mcp.deepwiki.com/mcp", "https://mcp.context7.com/mcp"] {
            let client = MCPClient(endpoint: URL(string: url)!) { nil }
            let tools = try await client.listTools()
            print("LIVE \(url): \(tools.count) tools: \(tools.map(\.name).joined(separator: ", "))")
            XCTAssertFalse(tools.isEmpty, url)
        }
        let deepwiki = MCPClient(endpoint: URL(string: "https://mcp.deepwiki.com/mcp")!) { nil }
        let tools = try await deepwiki.listTools()
        if let structure = tools.first(where: { $0.name.contains("structure") }) {
            let r = try await deepwiki.callTool(name: structure.name, argumentsJSON: #"{"repoName":"modelcontextprotocol/modelcontextprotocol"}"#)
            print("LIVE call \(structure.name): error=\(r.isError) \(r.text.prefix(200))")
            XCTAssertFalse(r.text.isEmpty)
        }
        // OAuth discovery against a real server that requires sign-in (no browser step).
        do {
            let client = try await MCPOAuth.prepare(endpoint: URL(string: "https://mcp.linear.app/mcp")!, challenge: nil)
            print("LIVE oauth linear: issuer=\(client.server.issuer) registered=\(!client.clientID.isEmpty) resource=\(client.resource)")
            XCTAssertNotNil(try? MCPOAuth.begin(client))
        } catch {
            print("LIVE oauth linear failed: \(error.localizedDescription)")
        }
    }
}

final class MCPOAuthTests: XCTestCase {
    func testChallengeParsing() {
        let c = MCPAuthChallenge.parse(#"Bearer error="insufficient_scope", scope="files:write", resource_metadata="https://a.b/.well-known/oauth-protected-resource""#)
        XCTAssertEqual(c.error, "insufficient_scope")
        XCTAssertEqual(c.scope, "files:write")
        XCTAssertEqual(c.resourceMetadata?.host, "a.b")
    }

    func testWellKnownOrder() {
        let urls = MCPOAuth.wellKnown("oauth-protected-resource", for: URL(string: "https://x.com/public/mcp")!)
        XCTAssertEqual(urls.map(\.absoluteString), ["https://x.com/.well-known/oauth-protected-resource/public/mcp",
                                                    "https://x.com/.well-known/oauth-protected-resource"])
        let asURLs = MCPOAuth.authorizationServerMetadataURLs(issuer: URL(string: "https://auth.x.com/tenant1")!)
        XCTAssertEqual(asURLs.first?.absoluteString, "https://auth.x.com/.well-known/oauth-authorization-server/tenant1")
        XCTAssertEqual(asURLs.last?.absoluteString, "https://auth.x.com/tenant1/.well-known/openid-configuration")
    }

    func testFullFlowWithDynamicRegistration() async throws {
        let transport = ScriptedTransport { req, body in
            let path = req.url!.path
            if path == "/.well-known/oauth-protected-resource/mcp" {
                return .init(status: 200, body: #"{"resource":"https://mcp.x.com/mcp","authorization_servers":["https://auth.x.com"],"scopes_supported":["read"]}"#)
            }
            if path == "/.well-known/oauth-authorization-server" {
                return .init(status: 200, body: #"{"issuer":"https://auth.x.com","authorization_endpoint":"https://auth.x.com/authorize","token_endpoint":"https://auth.x.com/token","registration_endpoint":"https://auth.x.com/register","code_challenge_methods_supported":["S256"],"scopes_supported":["read","offline_access"]}"#)
            }
            if path == "/register" {
                XCTAssertEqual((body["redirect_uris"] as? [String])?.first, "smartcode://oauth/mcp")
                return .init(status: 201, body: #"{"client_id":"cid-1"}"#)
            }
            if path == "/token" {
                let form = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
                XCTAssertTrue(form.contains("code_verifier="))
                XCTAssertTrue(form.contains("resource=https%3A%2F%2Fmcp.x.com%2Fmcp"))
                return .init(status: 200, body: #"{"access_token":"at","refresh_token":"rt","expires_in":3600}"#)
            }
            return .init(status: 404, body: "")
        }
        let client = try await MCPOAuth.prepare(endpoint: URL(string: "https://mcp.x.com/mcp")!, challenge: nil, transport: transport)
        XCTAssertEqual(client.clientID, "cid-1")
        XCTAssertEqual(client.scope, "read offline_access")
        let pending = try MCPOAuth.begin(client)
        let items = URLComponents(url: pending.url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "resource" }?.value, "https://mcp.x.com/mcp")
        XCTAssertEqual(items.first { $0.name == "code_challenge_method" }?.value, "S256")

        let bad = URL(string: "smartcode://oauth/mcp?code=c&state=wrong")!
        do { _ = try await MCPOAuth.complete(callback: bad, pending: pending, transport: transport); XCTFail() } catch {}

        let good = URL(string: "smartcode://oauth/mcp?code=c&state=\(pending.state)&iss=https://auth.x.com")!
        let tokens = try await MCPOAuth.complete(callback: good, pending: pending, transport: transport)
        XCTAssertEqual(tokens.accessToken, "at")
        XCTAssertEqual(tokens.refreshToken, "rt")
        XCTAssertFalse(tokens.needsRefresh)

        let mixUp = URL(string: "smartcode://oauth/mcp?code=c&state=\(pending.state)&iss=https://evil.com")!
        do { _ = try await MCPOAuth.complete(callback: mixUp, pending: pending, transport: transport); XCTFail() } catch {}
    }
}

final class ZipArchiveTests: XCTestCase {
    func testCRC32KnownValue() {
        XCTAssertEqual(ZipArchive.crc32(Data("123456789".utf8)), 0xCBF43926)
    }

    func testArchiveIsValid() throws {
        let html = String(repeating: "<p>Hello SmartCode</p>\n", count: 200)
        let zip = ZipArchive.make([.init(path: "site/index.html", data: Data(html.utf8)),
                                   .init(path: "site/css/style.css", data: Data("body{margin:0}".utf8)),
                                   .init(path: "site/ü.txt", data: Data())])
        XCTAssertEqual(zip.prefix(4), Data([0x50, 0x4B, 0x03, 0x04]))
        XCTAssertLessThan(zip.count, html.utf8.count)   // deflate worked
        #if os(macOS)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("t.zip")
        try zip.write(to: file)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-o", file.path, "-d", dir.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("site/index.html")), html)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("site/css/style.css")), "body{margin:0}")
        #endif
    }
}

final class ProjectFileExtractionTests: XCTestCase {
    func testRecognisesCommonLabelStyles() {
        let text = """
        Here is your site.

        **index.html**
        ```html
        <h1>Hi</h1>
        ```

        ### `css/style.css`
        ```css
        h1 { color: red; }
        ```

        ```js title="js/main.js"
        console.log(1)
        ```

        ```python
        # File: tools/run.py
        print("x")
        ```

        File: README.md
        ````markdown
        # Demo
        ```bash
        open index.html
        ```
        ````

        ```bash
        npm install
        ```
        """
        let files = FileExtractor.extract(from: text)
        XCTAssertEqual(files.map(\.path), ["index.html", "css/style.css", "js/main.js", "tools/run.py", "README.md"])
        XCTAssertEqual(files[3].content, "print(\"x\")\n")
        XCTAssertTrue(files[4].content.contains("```bash"))
    }

    func testIgnoresProseBeforeBlock() {
        let text = "Run this command:\n```bash\nls\n```"
        XCTAssertTrue(FileExtractor.extract(from: text).isEmpty)
    }
}

final class ReasoningSupportTests: XCTestCase {
    func testOpenAIMapping() {
        XCTAssertEqual(ReasoningSupport.openAI(.max, slug: "gpt-6.3-astra"), .max)
        XCTAssertEqual(ReasoningSupport.openAI(.max, slug: "gpt-5.2"), .xhigh)
        XCTAssertEqual(ReasoningSupport.openAI(.xhigh, slug: "gpt-5"), .high)
        XCTAssertEqual(ReasoningSupport.openAI(.low, slug: "o3-mini"), .low)
        XCTAssertNil(ReasoningSupport.openAI(.high, slug: "gpt-4.1"))
    }

    func testAnthropicMapping() {
        XCTAssertEqual(ReasoningSupport.anthropic(.xhigh, slug: "claude-opus-5-5"), .xhigh)
        XCTAssertEqual(ReasoningSupport.anthropic(.xhigh, slug: "claude-sonnet-4-6"), .high)
        XCTAssertNil(ReasoningSupport.anthropic(.high, slug: "claude-sonnet-4-5-20250929"))
        XCTAssertNil(ReasoningSupport.anthropic(.high, slug: "claude-3-7-sonnet-20250219"))
        XCTAssertEqual(ReasoningSupport.claudeVersion("claude-fable-5-2")?.major, 5)
    }

    func testEffortRejectionDetection() {
        XCTAssertTrue(ReasoningSupport.isEffortRejection(status: 400, body: #"{"error":{"message":"Unsupported value: 'max' for reasoning.effort"}}"#))
        XCTAssertFalse(ReasoningSupport.isEffortRejection(status: 401, body: "effort"))
        XCTAssertEqual(ReasoningEffort.max.lower, .xhigh)
    }
}

final class ToolTurnEncodingTests: XCTestCase {
    let call = ToolCall(id: "call_1", name: "github__search", argumentsJSON: #"{"q":"x"}"#)

    func history() -> [ChatMessage] {
        [ChatMessage(role: .user, text: "find x"),
         ChatMessage(role: .assistant, parts: [.opaque(provider: "anthropic", json: #"{"type":"thinking","thinking":"t","signature":"s"}"#),
                                               .opaque(provider: "openai", json: #"{"type":"reasoning","id":"rs_1","encrypted_content":"e","summary":[]}"#),
                                               .text("Looking"), .toolUse(call)]),
         ChatMessage(role: .tool, parts: [.toolResult(callID: "call_1", name: "github__search", output: "found", isError: false)])]
    }

    func testAnthropicKeepsThinkingFirstAndToolResult() {
        let model = AIModel.test("claude-opus-5-5", .anthropic, .api)
        let body = AnthropicProvider.messagesBody(ChatRequest(model: model, messages: history(), reasoningEffort: .high))
        let messages = body["messages"] as! [[String: Any]]
        XCTAssertEqual(messages.map { $0["role"] as! String }, ["user", "assistant", "user"])
        let assistant = messages[1]["content"] as! [[String: Any]]
        XCTAssertEqual(assistant.map { $0["type"] as! String }, ["thinking", "text", "tool_use"])
        let result = (messages[2]["content"] as! [[String: Any]])[0]
        XCTAssertEqual(result["type"] as? String, "tool_result")
        XCTAssertEqual(result["tool_use_id"] as? String, "call_1")
        XCTAssertEqual((body["output_config"] as? [String: Any])?["effort"] as? String, "high")
    }

    func testOpenAIFunctionItems() {
        let model = AIModel.test("gpt-6.3-astra", .openAI, .subscription)
        let body = OpenAIProvider.responsesBody(ChatRequest(model: model, messages: history(), reasoningEffort: .max,
                                                            tools: [ToolDefinition(name: "github__search", description: "d", inputSchemaJSON: #"{"type":"object"}"#)]))
        let input = body["input"] as! [[String: Any]]
        let kinds = input.map { ($0["type"] as? String) ?? ($0["role"] as? String ?? "?") }
        XCTAssertEqual(kinds, ["user", "reasoning", "assistant", "function_call", "function_call_output"])
        XCTAssertEqual((body["reasoning"] as? [String: Any])?["effort"] as? String, "max")
        XCTAssertEqual(body["include"] as? [String], ["reasoning.encrypted_content"])
    }

    func testCompatibleToolMessages() {
        let model = AIModel.test("deepseek-chat", .deepseek, .api)
        let body = CompatibleProvider.body(ChatRequest(model: model, messages: history(),
                                                       tools: [ToolDefinition(name: "github__search", description: "d", inputSchemaJSON: #"{"type":"object"}"#)]))
        let messages = body["messages"] as! [[String: Any]]
        XCTAssertEqual(messages.map { $0["role"] as! String }, ["user", "assistant", "tool"])
        XCTAssertNotNil(messages[1]["tool_calls"])
        XCTAssertEqual(messages[2]["tool_call_id"] as? String, "call_1")
        XCTAssertNotNil(body["tools"])
    }
}
