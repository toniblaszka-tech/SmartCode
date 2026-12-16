import Foundation

/// A server-sent event.
public struct SSEEvent: Sendable, Equatable {
    public var event: String?
    public var data: String
}

/// Minimal SSE parser tolerant to transports that drop blank lines
/// (`URLSession.AsyncBytes.lines` does). Both OpenAI's Responses API and
/// Anthropic's Messages API send exactly one `data:` line per event whose JSON
/// payload carries a `type`, so each `data:` line is emitted as its own event.
public struct SSEParser: Sendable {
    private var pendingEvent: String?

    public init() {}

    /// Feeds one line, returns an event when the line completes one.
    public mutating func consume(_ rawLine: String) -> SSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty { pendingEvent = nil; return nil }
        if line.hasPrefix(":") { return nil } // comment / keep-alive
        if line.hasPrefix("event:") {
            pendingEvent = Self.value(of: line, prefix: "event:")
            return nil
        }
        if line.hasPrefix("data:") {
            let data = Self.value(of: line, prefix: "data:")
            let event = SSEEvent(event: pendingEvent, data: data)
            pendingEvent = nil
            return event
        }
        return nil // id:, retry: – not needed
    }

    private static func value(of line: String, prefix: String) -> String {
        var v = line.dropFirst(prefix.count)
        if v.first == " " { v = v.dropFirst() }
        return String(v)
    }
}

/// Tiny helpers for loosely-typed JSON from streaming payloads.
enum JSON {
    static func object(_ string: String) -> [String: Any]? {
        guard let data = string.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func data(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}
