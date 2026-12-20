import Foundation

/// Which Keychain entries the SmartCode Secure Vault synchronises with the user's account. Mirrors the server's
/// allowlist (Backend/src/vault.ts): API keys, base URLs, search keys, 3D keys and connector tokens.
/// Subscription sign-ins (ChatGPT OAuth), connector OAuth sessions and SmartCode's own session never leave the device.
public enum VaultNames {
    private static let patterns: [String] = [
        #"^[a-z0-9_-]{2,40}\.api\.key$"#,
        #"^[a-z0-9_-]{2,40}\.base\.url$"#,
        #"^research\.search\.[a-z0-9_-]{2,40}$"#,
        #"^scene3d\.[a-z0-9_-]{2,40}\.apikey$"#,
        #"^connector\.[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\.token$"#,
    ]
    private static let blocked = #"(?i)siwc|session|refresh|oauth|smartcode\.sync"#

    public static func isSyncable(_ name: String) -> Bool {
        guard name.count <= 120, name.range(of: blocked, options: .regularExpression) == nil else { return false }
        return patterns.contains { name.range(of: $0, options: .regularExpression) != nil }
    }

    /// All names the app may hold for the given connectors (UUIDs) – used to find keys that exist only locally.
    public static func candidates(connectorIDs: [UUID] = []) -> [String] {
        var names: [String] = []
        for p in ProviderID.allCases {
            names.append(p.apiKeyStorageKey)
            names.append(EndpointURL.storageKey(p))
        }
        names += SearchProviderKind.allCases.map(\.keychainKey)
        names += Scene3DProviderKind.allCases.map(\.keychainKey)
        names += connectorIDs.map { "connector.\($0.uuidString).token" }
        return names.filter(isSyncable)
    }

    /// Readable label for an entry ("OpenAI – API-Schlüssel", "Brave Search", …).
    public static func label(_ name: String) -> String {
        if let p = ProviderID.allCases.first(where: { $0.apiKeyStorageKey == name }) { return String(localized: "\(p.displayName) – API key") }
        if let p = ProviderID.allCases.first(where: { EndpointURL.storageKey($0) == name }) { return String(localized: "\(p.displayName) – Base URL") }
        if let s = SearchProviderKind.allCases.first(where: { $0.keychainKey == name }) { return s.title }
        if let s = Scene3DProviderKind.allCases.first(where: { $0.keychainKey == name }) { return String(localized: "\(s.title) – 3D") }
        if name.hasPrefix("connector.") { return String(localized: "Connector token") }
        return name
    }
}
