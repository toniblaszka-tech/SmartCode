import Foundation

/// User-facing, localizable errors. Every case maps to a clear message and a retry hint.
public enum AIProviderError: Error, LocalizedError, Sendable, Equatable {
    case notConnected(ProviderID)
    case sessionExpired(ProviderID)
    case modelUnavailable(String)
    case usageLimitReached(String?)
    case apiCostsNotApproved(ProviderID)
    case budgetExceeded(String)
    case providerApprovalMissing(String)
    case offline
    case network(String)
    case http(status: Int, message: String)
    case server(String)
    case invalidResponse(String)
    case invalidFile(String)
    case cancelled
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected(let p):
            return String(localized: "No \(p.displayName) account is connected.")
        case .sessionExpired(let p):
            return String(localized: "Your \(p.displayName) sign-in has expired. Please sign in again.")
        case .modelUnavailable(let m):
            return String(localized: "The model \(m) is currently not available.")
        case .usageLimitReached(let detail):
            return detail ?? String(localized: "The usage limit has been reached.")
        case .apiCostsNotApproved(let p):
            return String(localized: "Paid \(p.displayName) API usage is turned off. Enable it in Settings › API Connections.")
        case .budgetExceeded(let d):
            return String(localized: "Cost limit reached: \(d)")
        case .providerApprovalMissing(let d):
            return String(localized: "Provider approval missing: \(d)")
        case .offline:
            return String(localized: "No internet connection.")
        case .network(let d):
            return String(localized: "Network error: \(d)")
        case .http(let status, let message):
            return "HTTP \(status): \(message)"
        case .server(let d):
            return String(localized: "Server error: \(d)")
        case .invalidResponse(let d):
            return String(localized: "Unexpected response: \(d)")
        case .invalidFile(let d):
            return String(localized: "Invalid file: \(d)")
        case .cancelled:
            return String(localized: "The response was cancelled.")
        case .unsupported(let d):
            return String(localized: "Not supported: \(d)")
        }
    }

    /// Short-lived problems (lost connection, timeout, overloaded server) where the
    /// same request usually succeeds a moment later.
    public var isTransient: Bool {
        switch self {
        case .offline, .network, .server:
            return true
        case .http(let status, _):
            return status == 408 || status == 409 || status == 425 || status == 502 || status == 503 || status == 504 || status == 529
        default:
            return false
        }
    }

    /// Whether the Fallback Manager may try another model.
    public var isRetryableWithOtherModel: Bool {
        switch self {
        case .modelUnavailable, .usageLimitReached, .server, .network:
            return true
        case .http(let status, _):
            return status == 429 || status >= 500
        default:
            return false
        }
    }
}
