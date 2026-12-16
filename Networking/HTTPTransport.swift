import Foundation

/// Testable HTTP abstraction. Production uses URLSession; tests inject a stub.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Line-oriented streaming body for SSE.
    func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse)
}

public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIProviderError.invalidResponse("No HTTP response")
            }
            return (data, http)
        } catch let error as URLError {
            throw Self.map(error)
        }
    }

    public func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw AIProviderError.invalidResponse("No HTTP response")
        }
        // Note: AsyncBytes.lines drops empty lines. The SSE parser is written so it
        // does not depend on blank-line event boundaries (see SSEParser).
        let stream = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines {
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: AIProviderError.cancelled)
                } catch let error as URLError {
                    continuation.finish(throwing: error.code == .cancelled ? AIProviderError.cancelled : Self.map(error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (stream, http)
    }

    static func map(_ error: URLError) -> AIProviderError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return .offline
        case .cancelled:
            return .cancelled
        default:
            return .network(error.localizedDescription)
        }
    }
}

extension HTTPTransport {
    /// Collects an error body from a failed streaming response for a meaningful message.
    func collectBody(_ lines: AsyncThrowingStream<String, Error>, limit: Int = 8_192) async -> String {
        var body = ""
        do {
            for try await line in lines {
                body += line
                if body.count > limit { break }
            }
        } catch {}
        return body
    }
}
