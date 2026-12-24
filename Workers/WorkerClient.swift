import Foundation
import Observation
import SmartCodeKit

/// Client for the optional self-hosted SmartCode Worker Server (Backend/).
/// Auth: a server-issued bearer token stored in the Keychain. HTTPS required (except localhost in DEBUG).
@Observable
@MainActor
final class WorkerClient {
    static let tokenKey = "worker.token"
    static let urlDefaultsKey = "smartcode.worker.url"

    struct Health: Decodable, Equatable {
        var status: String
        var version: String
        var queue: QueueStats?
        var research: Bool?
        var researchMaxPages: Int?
        var researchSearchAPIs: [String]?
        var blender: BlenderStatus?
    }

    /// Blender AI worker on the server (written by the worker process).
    struct BlenderStatus: Decodable, Equatable {
        var available: Bool
        var mode: String
        var version: String?
        var networkIsolation: Bool
        var maxSeconds: Int
        var checkedAt: String?
        var error: String?
    }

    /// Whether the connected server can run Blender AI jobs.
    var supportsBlender: Bool { isConnected && health?.queue != nil && health?.blender?.available == true }

    /// Whether the connected server can run DeepSearch crawls.
    var supportsResearch: Bool { isConnected && health?.queue != nil && health?.research == true }
    struct QueueStats: Decodable, Equatable { var waiting: Int; var active: Int; var completed: Int; var failed: Int }

    struct Job: Decodable, Identifiable, Equatable {
        var id: String
        var type: String
        var status: String
        var progress: Double?
        var error: String?
        var result: JobResult?
        var createdAt: String?
    }

    struct JobResult: Decodable, Equatable {
        var exitCode: Int?
        var stdout: String?
        var stderr: String?
        var files: [String]?
    }

    private(set) var health: Health?
    private(set) var lastError: String?
    private(set) var isConnected = false
    private let store: CredentialStore
    private let session = URLSession(configuration: .ephemeral)

    private let defaults: UserDefaults

    init(store: CredentialStore, defaults: UserDefaults = .standard) { self.store = store; self.defaults = defaults }

    var baseURL: URL? {
        guard let raw = defaults.string(forKey: Self.urlDefaultsKey), let url = URL(string: raw) else { return nil }
        return url
    }

    func configure(url: String, token: String) async -> Bool {
        lastError = nil
        guard let parsed = URL(string: url.trimmingCharacters(in: .whitespaces)), let scheme = parsed.scheme else {
            lastError = String(localized: "Invalid URL."); return false
        }
        #if DEBUG
        let allowed = scheme == "https" || parsed.host == "localhost" || parsed.host == "127.0.0.1"
        #else
        let allowed = scheme == "https"
        #endif
        guard allowed else { lastError = String(localized: "The Worker Server must use HTTPS."); return false }
        defaults.set(parsed.absoluteString, forKey: Self.urlDefaultsKey)
        try? await store.writeString(token, for: Self.tokenKey)
        await checkHealth()
        if isConnected { await AuditLog.shared.record("worker.connected", parsed.host ?? "") }
        return isConnected
    }

    func disconnect() async throws {
        try await store.delete(Self.tokenKey)
        defaults.removeObject(forKey: Self.urlDefaultsKey)
        isConnected = false
        health = nil
    }

    func checkHealth() async {
        do {
            health = try await get("/v1/health", as: Health.self)
            isConnected = true
            lastError = nil
        } catch {
            isConnected = false
            lastError = error.localizedDescription
        }
    }

    func jobs() async throws -> [Job] {
        struct List: Decodable { var jobs: [Job] }
        return try await get("/v1/jobs", as: List.self).jobs
    }

    /// Runs commands in an isolated container on the worker (requires explicit user approval in the UI).
    func submitExec(projectFiles: [GeneratedFile], commands: [String], image: String = "node:22-alpine", timeoutSeconds: Int = 300) async throws -> Job {
        let body: [String: Any] = [
            "type": "sandbox.exec",
            "payload": ["image": image, "commands": commands, "timeoutSeconds": timeoutSeconds,
                        "files": projectFiles.map { ["path": $0.path, "content": $0.content] }],
        ]
        return try await send("/v1/jobs", method: "POST", body: body, as: Job.self)
    }

    func job(_ id: String) async throws -> Job { try await get("/v1/jobs/\(id)", as: Job.self) }

    /// Generic job submission (payload is validated by the server).
    func submit(type: String, payload: Any) async throws -> Job {
        try await send("/v1/jobs", method: "POST", body: ["type": type, "payload": payload], as: Job.self)
    }

    /// Raw job JSON (status, error, result) for job types with their own result format.
    func jobData(_ id: String) async throws -> Data {
        let r = try await request("/v1/jobs/\(id)")
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw AIProviderError.http(status: status, message: "Worker error") }
        return data
    }

    /// Downloads a result file of a Blender job (model.glb, model.blend, …).
    func download(job id: String, file name: String) async throws -> Data {
        var r = try await request("/v1/jobs/\(id)/files/\(name)")
        r.timeoutInterval = 300
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw AIProviderError.http(status: status, message: msg ?? "Worker error")
        }
        return data
    }

    func pause(_ id: String) async throws {
        struct OK: Decodable { var ok: Bool }
        _ = try await send("/v1/jobs/\(id)/pause", method: "POST", body: [:], as: OK.self)
    }

    func resume(_ id: String) async throws {
        struct OK: Decodable { var ok: Bool }
        _ = try await send("/v1/jobs/\(id)/resume", method: "POST", body: [:], as: OK.self)
    }

    func cancel(_ id: String) async throws {
        struct OK: Decodable { var ok: Bool }
        _ = try await send("/v1/jobs/\(id)/cancel", method: "POST", body: [:], as: OK.self)
    }

    /// Server-sent progress events for a job.
    func events(for id: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try await self.request("/v1/jobs/\(id)/events")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 3_600
                    let (bytes, response) = try await self.session.bytes(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw AIProviderError.server("events") }
                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        if let e = parser.consume(line) { continuation.yield(e.data) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: HTTP

    private func request(_ path: String) async throws -> URLRequest {
        guard let baseURL else { throw AIProviderError.providerApprovalMissing(String(localized: "Worker Server is not configured")) }
        guard let token = try await store.readString(Self.tokenKey) else { throw AIProviderError.providerApprovalMissing(String(localized: "Worker token missing")) }
        var r = URLRequest(url: baseURL.appendingPathComponent(path))
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue(AppLanguage.current.rawValue, forHTTPHeaderField: "Accept-Language")
        r.timeoutInterval = 30
        return r
    }

    private func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        let r = try await request(path)
        let (data, response) = try await session.data(for: r)
        return try decode(data, response)
    }

    private func send<T: Decodable>(_ path: String, method: String, body: [String: Any], as: T.Type) async throws -> T {
        var r = try await request(path)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: r)
        return try decode(data, response)
    }

    private func decode<T: Decodable>(_ data: Data, _ response: URLResponse) throws -> T {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw AIProviderError.http(status: status, message: msg ?? "Worker error")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
