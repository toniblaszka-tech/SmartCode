import Foundation

/// Testable HTTP abstraction. Production uses URLSession; tests inject a stub.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Line-oriented streaming body for SSE.
    func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse)
}

public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = URLSessionTransport.sharedSession) {
        self.session = session
    }

    /// One long-lived session for all AI traffic: keeps connections warm, never
    /// shares cookies, and allows very long streaming answers.
    public static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 60 * 60
        config.httpMaximumConnectionsPerHost = 6
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIProviderError.invalidResponse("No HTTP response")
            }
            return (data, http)
        } catch let error as URLError {
            throw Self.map(error)
        } catch {
            throw Self.mapOther(error)
        }
    }

    public func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        } catch {
            throw Self.mapOther(error)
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
                    continuation.finish(throwing: Self.mapOther(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (stream, http)
    }

    static func map(_ error: URLError) -> AIProviderError {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return .offline
        case .cancelled:
            return .cancelled
        default:
            // Includes networkConnectionLost (-1005): iOS reports it when a reused
            // connection was closed by the server or the app was suspended.
            return .network(error.localizedDescription)
        }
    }

    /// Socket errors (e.g. "Software caused connection abort" after the app was
    /// suspended) are network errors too.
    static func mapOther(_ error: Error) -> Error {
        if error is AIProviderError || error is CancellationError { return error }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain || ns.domain == NSURLErrorDomain || ns.domain == "kCFErrorDomainCFNetwork" {
            return AIProviderError.network(ns.localizedDescription)
        }
        return error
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
