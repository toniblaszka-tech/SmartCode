import AuthenticationServices
import UIKit
import SmartCodeKit

/// Presents "Sign in with ChatGPT" in the system browser sheet (ASWebAuthenticationSession —
/// never an embedded WKWebView, as OpenAI requires) and completes the PKCE flow.
@MainActor
final class ChatGPTSignInCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func signIn(client: ChatGPTAuthClient, savedClientID: String?, hostID: String) async throws -> ChatGPTTokenSet {
        let pending = try client.beginAuthorization(savedClientID: savedClientID, hostID: hostID)
        let redirect = client.configuration.redirectURI
        let callbackURL: URL

        if redirect.scheme == "http" {
            // Open-source flow: loopback redirect handled by an in-app listener.
            let server = try LoopbackCallbackServer(redirectURI: redirect)
            try server.start()
            let url = pending.url
            // When the sheet closes (redirect completed or user cancelled), stop the listener
            // shortly after; if no callback arrived by then, waiting fails with cancellation.
            Task { @MainActor in
                _ = try? await self.runSessionReturningURL(url: url, callback: .scheme("smartcode"))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                server.stop()
            }
            do {
                callbackURL = try await server.waitForCallback()
            } catch {
                session?.cancel()
                server.stop()
                throw AIProviderError.cancelled
            }
        } else {
            // Approved partner flow with an HTTPS Universal Link (iOS 17.4+).
            guard let host = redirect.host else { throw AIProviderError.invalidResponse("redirect") }
            callbackURL = try await runSessionReturningURL(url: pending.url, callback: .https(host: host, path: redirect.path))
        }

        return try await client.completeAuthorization(callback: callbackURL, pending: pending)
    }

    enum Callback { case scheme(String), https(host: String, path: String) }

    private func runSessionReturningURL(url: URL, callback: Callback) async throws -> URL {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let handler: ASWebAuthenticationSession.CompletionHandler = { url, error in
                if let url { cont.resume(returning: url) }
                else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { cont.resume(throwing: AIProviderError.cancelled) }
                else { cont.resume(throwing: error ?? AIProviderError.cancelled) }
            }
            let session: ASWebAuthenticationSession
            switch callback {
            case .scheme(let scheme):
                session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme, completionHandler: handler)
            case .https(let host, let path):
                if #available(iOS 17.4, *) {
                    session = ASWebAuthenticationSession(url: url, callback: .https(host: host, path: path), completionHandler: handler)
                } else {
                    cont.resume(throwing: AIProviderError.unsupported("Universal Link callbacks need iOS 17.4"))
                    return
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() { cont.resume(throwing: AIProviderError.unsupported("Could not start sign-in")) }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}
