import Foundation

/// Rules for Smart Memory: only explicit, user-approved items; no credentials or payment data.
enum MemoryPolicy {
    static let maxLength = 500

    /// Returns a trimmed item, or nil if it looks like sensitive data that must not be stored.
    static func sanitize(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if Redactor.redact(trimmed) != trimmed { return nil }                       // keys, tokens, passwords
        if trimmed.range(of: #"\b(?:\d[ -]?){13,19}\b"#, options: .regularExpression) != nil { return nil } // card numbers
        if trimmed.range(of: #"\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}\b"#, options: .regularExpression) != nil { return nil } // IBAN
        return String(trimmed.prefix(maxLength))
    }
}
