import Foundation
@testable import SmartCodeKit

// Test doubles. These exist ONLY in the test target and are never shipped.

final class StubTransport: HTTPTransport, @unchecked Sendable {
    struct Reply { var status: Int; var body: String }
    var replies: [String: Reply] = [:]          // key: URL path suffix
    var streamLines: [String] = []
    var streamStatus = 200
    private(set) var requests: [URLRequest] = []
    private let lock = NSLock()

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let path = request.url!.path
        let reply = replies.first { path.hasSuffix($0.key) }?.value ?? Reply(status: 404, body: "{}")
        return (Data(reply.body.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!)
    }

    func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let lines = streamLines
        let stream = AsyncThrowingStream<String, Error> { c in
            for l in lines { c.yield(l) }
            c.finish()
        }
        return (stream, HTTPURLResponse(url: request.url!, statusCode: streamStatus, httpVersion: nil, headerFields: nil)!)
    }

    var lastRequest: URLRequest? { lock.withLock { requests.last } }
}

actor InMemoryCredentialStore: CredentialStore {
    var values: [String: Data] = [:]
    func read(_ key: String) async throws -> Data? { values[key] }
    func write(_ data: Data, for key: String) async throws { values[key] = data }
    func delete(_ key: String) async throws { values[key] = nil }
}

struct FixedConsent: APIConsentChecking {
    var approved: Set<ProviderID>
    func isAPIUsageApproved(for provider: ProviderID) async -> Bool { approved.contains(provider) }
}

struct StubVerifier: IDTokenVerifier {
    func verify(_ jwt: String, audience: String, nonce: String?) async throws -> IDTokenClaims {
        IDTokenClaims(subject: "user-123", email: "test@example.com", name: "Test")
    }
}

func collect(_ stream: AsyncThrowingStream<StreamEvent, Error>) async throws -> [StreamEvent] {
    var events: [StreamEvent] = []
    for try await e in stream { events.append(e) }
    return events
}

extension AIModel {
    static func test(_ slug: String, _ provider: ProviderID, _ mode: AccessMode, registry: CapabilityRegistry = .shared) -> AIModel {
        registry.model(slug: slug, displayName: slug, provider: provider, accessMode: mode)
    }
}
