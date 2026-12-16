import Foundation
import Network

/// Receives the OAuth redirect on `http://127.0.0.1:<port>/<path>` while the sign-in sheet
/// (ASWebAuthenticationSession) is open — the redirect URI the SIWC open-source flow requires.
/// After receiving the code it answers with a redirect to `smartcode://oauth/complete`, which
/// closes the authentication session cleanly. Listens on loopback only.
final class LoopbackCallbackServer: @unchecked Sendable {
    let port: UInt16
    let path: String
    private var listener: NWListener?
    private var continuation: CheckedContinuation<URL, Error>?
    private let queue = DispatchQueue(label: "smartcode.oauth.loopback")
    private var finished = false

    init(redirectURI: URL) throws {
        guard redirectURI.scheme == "http", redirectURI.host == "127.0.0.1", let port = redirectURI.port else {
            throw URLError(.unsupportedURL)
        }
        self.port = UInt16(port)
        self.path = redirectURI.path
    }

    func start() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state { self?.finish(.failure(error)) }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func waitForCallback() async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if self.finished { cont.resume(throwing: CancellationError()); return }
                self.continuation = cont
            }
        }
    }

    func stop() {
        queue.async { self.finish(.failure(CancellationError())) }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8),
                  let firstLine = request.components(separatedBy: "\r\n").first else {
                connection.cancel(); return
            }
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2, parts[0] == "GET",
                  let url = URL(string: "http://127.0.0.1:\(self.port)\(parts[1])"), url.path == self.path else {
                Self.respond(connection, status: "404 Not Found", headers: "Content-Length: 0\r\n")
                return
            }
            Self.respond(connection, status: "302 Found", headers: "Location: smartcode://oauth/complete\r\nContent-Length: 0\r\n")
            self.finish(.success(url))
        }
    }

    private static func respond(_ c: NWConnection, status: String, headers: String) {
        let response = "HTTP/1.1 \(status)\r\n\(headers)Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(response.utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        listener?.cancel()
        listener = nil
        continuation?.resume(with: result)
        continuation = nil
    }
}
