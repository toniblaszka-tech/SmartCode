import Foundation

/// Common protocol all providers implement according to their *actual* capabilities.
/// Adding a provider = new type conforming to this protocol + registration in `ProviderRegistry`.
public protocol AIProvider: Sendable {
    var id: ProviderID { get }

    /// Real connection state. Never simulated.
    func connectionStatus() async -> ConnectionStatus

    /// Models actually available for the connected credentials.
    func availableModels() async throws -> [AIModel]

    /// Streams a response. Cancelling the consuming task cancels the HTTP request.
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error>

    /// Usage information, only when officially exposed by the provider.
    func usageInfo() async -> UsageSnapshot?

    /// Whether `ChatRequest.background` is supported for this model (server-side job that survives app suspension).
    func supportsBackground(_ model: AIModel) -> Bool

    /// Stops a server-side background job (when the user taps Stop).
    func cancelBackground(responseID: String) async
}

public extension AIProvider {
    func supportsBackground(_ model: AIModel) -> Bool { false }
    func cancelBackground(responseID: String) async {}
}

/// Registry of configured provider instances (one per provider + access mode).
public actor ProviderRegistry {
    private var providers: [String: any AIProvider] = [:]

    public init() {}

    public func register(_ provider: any AIProvider, mode: AccessMode) {
        providers[key(provider.id, mode)] = provider
    }

    public func remove(_ id: ProviderID, mode: AccessMode) {
        providers[key(id, mode)] = nil
    }

    public func provider(for model: AIModel) -> (any AIProvider)? {
        providers[key(model.provider, model.accessMode)]
    }

    public func all() -> [any AIProvider] { Array(providers.values) }

    /// Loads models from every usable provider. Failing providers are reported, not hidden.
    public func discoverModels() async -> (models: [AIModel], failures: [ProviderID: String]) {
        var models: [AIModel] = []
        var failures: [ProviderID: String] = [:]
        for provider in providers.values {
            guard await provider.connectionStatus().isUsable else { continue }
            do {
                models += try await provider.availableModels()
            } catch {
                failures[provider.id] = error.localizedDescription
            }
        }
        return (models.sorted { $0.displayName < $1.displayName }, failures)
    }

    private func key(_ id: ProviderID, _ mode: AccessMode) -> String { "\(id.rawValue):\(mode.rawValue)" }
}

/// Abstraction over secure storage (Keychain in the app, in-memory in tests).
public protocol CredentialStore: Sendable {
    func read(_ key: String) async throws -> Data?
    func write(_ data: Data, for key: String) async throws
    func delete(_ key: String) async throws
}

public extension CredentialStore {
    func readString(_ key: String) async throws -> String? {
        guard let d = try await read(key) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    func writeString(_ value: String, for key: String) async throws {
        try await write(Data(value.utf8), for: key)
    }
}
