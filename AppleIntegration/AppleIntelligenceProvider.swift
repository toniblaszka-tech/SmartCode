import Foundation
import SmartCodeKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple Intelligence as a provider: Apple's on-device foundation model (iOS 26+ on eligible devices).
/// No API key, no cost, and nothing leaves the iPhone. Small context window (about 4,000 tokens),
/// text only – good for quick questions, offline use and trying the app without any account.
enum AppleIntelligence {
    static let slug = "apple-on-device"
    static let enabledKey = "apple.intelligence.enabled"

    /// The user can switch it off in Settings › AI Providers (default: on when available).
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// True when this iOS version has the framework (the device may still be ineligible).
    static var isSupportedOS: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    static func makeProvider() -> (any AIProvider)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleIntelligenceProvider() }
        #endif
        return nil
    }

    /// Status text for the settings page, also on older iOS versions.
    static func statusText() async -> String {
        guard let provider = makeProvider() else { return String(localized: "Needs iOS 26 or later.") }
        switch await provider.connectionStatus() {
        case .connected: return String(localized: "Ready – runs on this iPhone")
        case .unavailable(let reason): return reason
        case .error(let e): return e
        default: return String(localized: "Not available")
        }
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct AppleIntelligenceProvider: AIProvider {
    let id: ProviderID = .apple

    var model: AIModel {
        CapabilityRegistry.shared.model(slug: AppleIntelligence.slug, displayName: "Apple Intelligence",
                                        provider: .apple, accessMode: .subscription)
    }

    func connectionStatus() async -> ConnectionStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .connected(accountLabel: String(localized: "On this iPhone"))
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .unavailable(reason: String(localized: "This device does not support Apple Intelligence."))
            case .appleIntelligenceNotEnabled:
                return .unavailable(reason: String(localized: "Turn on Apple Intelligence in the iOS Settings app."))
            case .modelNotReady:
                return .unavailable(reason: String(localized: "Apple Intelligence is still downloading. Try again later."))
            @unknown default:
                return .unavailable(reason: String(localized: "Apple Intelligence is not available right now."))
            }
        @unknown default:
            return .unavailable(reason: String(localized: "Apple Intelligence is not available right now."))
        }
    }

    func availableModels() async throws -> [AIModel] {
        SystemLanguageModel.default.isAvailable ? [model] : []
    }

    func usageInfo() async -> UsageSnapshot? { nil }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let (instructions, prompt) = Self.compose(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard SystemLanguageModel.default.isAvailable else {
                        throw AIProviderError.unsupported(String(localized: "Apple Intelligence is not available on this device right now."))
                    }
                    let session = LanguageModelSession(instructions: instructions)
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: prompt) {
                        if Task.isCancelled { break }
                        let text = snapshot.content
                        if text.hasPrefix(sent), text.count > sent.count {
                            continuation.yield(.textDelta(String(text.dropFirst(sent.count))))
                            sent = text
                        }
                    }
                    continuation.yield(.completed(stopReason: nil))
                    continuation.finish()
                } catch let error as LanguageModelSession.GenerationError {
                    continuation.finish(throwing: AIProviderError.unsupported(Self.describe(error)))
                } catch is CancellationError {
                    continuation.finish(throwing: AIProviderError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Fits the conversation into the small on-device context window (text only).
    static func compose(_ request: ChatRequest) -> (String, String) {
        func text(_ m: ChatMessage) -> String {
            m.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined(separator: "\n")
        }
        func clip(_ s: String, _ n: Int) -> String { s.count <= n ? s : String(s.prefix(n)) + " …" }
        let base = "You are SmartCode, a helpful assistant for programming. Answer in the user's language, concisely, with Markdown code blocks for code."
        let instructions = base + (request.systemPrompt.map { "\n\n" + clip($0, 1_200) } ?? "")
        var messages = request.messages.filter { !text($0).isEmpty }
        guard let last = messages.popLast() else { return (instructions, "") }
        var history: [String] = []
        var budget = 4_500
        for m in messages.reversed() {
            let line = "\(m.role == .user ? "User" : "Assistant"): \(clip(text(m), 1_000))"
            if line.count > budget { break }
            budget -= line.count
            history.insert(line, at: 0)
        }
        let question = clip(text(last), 4_000)
        let prompt = history.isEmpty ? question : "Conversation so far:\n" + history.joined(separator: "\n") + "\n\nUser: " + question
        return (instructions, prompt)
    }

    static func describe(_ error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .exceededContextWindowSize:
            return String(localized: "Too long for Apple Intelligence on the device. Start a new chat or use a cloud model.")
        case .guardrailViolation:
            return String(localized: "Apple Intelligence declined this request.")
        case .unsupportedLanguageOrLocale:
            return String(localized: "Apple Intelligence does not support this language yet.")
        case .assetsUnavailable:
            return String(localized: "Apple Intelligence is still downloading. Try again later.")
        default:
            return String(localized: "Apple Intelligence could not answer.")
        }
    }
}
#endif
