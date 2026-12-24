import CryptoKit
import Foundation

/// SmartCode's internal instructions (agents, DeepSearch, 3D, prompt optimiser, quality check …).
///
/// They are not part of the program code. A release build contains them only as `rules.dat`: sealed with AES-256-GCM and a
/// key that is random for every build. The key is not in the app either – only wrapped with the public key of the SmartCode
/// server, which hands it to accounts with valid access (`Backend/src/resourceKeys.ts`). Development builds and tests read
/// the plain `Protected/rules.json`.
///
/// What this does not do: the instructions travel to the AI provider with every request, so somebody who may use the app
/// can still find them there. They are protected against being read out of the IPA.
public final class ProtectedRules: @unchecked Sendable {
    public enum Key: String, CaseIterable, Sendable {
        case agentCommon, agentManager, agentCoding, agentResearch, agentPlanning, agentReview, agentTesting, agentSecurity, agentWorker, agentPlan
        case errorHelp, projectFiles, answerReview
        case researchPlan, researchFollowUp, researchExpansion, researchFactCheck, researchWebSearch, researchSynthesis, researchSupplement
        case blenderSystem, scene3d, dynamicUI
        case promptRules, promptFast, promptSmart, promptAdvanced, promptFormat
        case chatAnswer, chatCoding, chatTools, serverConnect
    }

    /// The sealed file. `sealed` is nonce, ciphertext and tag, as CryptoKit combines them.
    public struct Sealed: Codable, Sendable, Equatable {
        public let v: Int
        public let id: String
        public let kid: String
        public let wrappedKey: String
        public let sealed: Data
    }

    public enum Problem: Error, Equatable { case unreadable, wrongKey, incomplete }

    public static let shared: ProtectedRules = {
        let rules = ProtectedRules()
        #if DEBUG
        rules.loadDevelopmentCopy()
        #endif
        return rules
    }()

    private let lock = NSLock()
    private var texts: [String: String] = [:]
    private var file: Sealed?

    public init() {}

    /// The text, or an empty one as long as the rules are locked (callers that cannot work without use `require`).
    public static func text(_ key: Key) -> String { shared.text(key) }
    public func text(_ key: Key) -> String { lock.withLock { texts[key.rawValue] ?? "" } }

    public var isReady: Bool { lock.withLock { !texts.isEmpty } }
    /// Set when this app contains the encrypted file.
    public var sealedFile: Sealed? { lock.withLock { file } }

    public struct Locked: LocalizedError {
        public var errorDescription: String? { ProtectedRules.lockedMessage }
    }

    public static func require() throws {
        guard shared.isReady else { throw Locked() }
    }

    public static var lockedMessage: String {
        String(localized: "SmartCode has to unlock this feature once after an update. Check your internet connection and try again.")
    }

    /// Reads `rules.dat` of a release build. The texts stay locked until `open`.
    public func load(_ data: Data) throws {
        guard let f = try? JSONDecoder().decode(Sealed.self, from: data), f.v == 1 else { throw Problem.unreadable }
        lock.withLock { file = f }
    }

    /// Decrypts with the key from the server. GCM also proves that the file was not changed.
    public func open(contentKey: Data) throws {
        guard let f = sealedFile else { throw Problem.unreadable }
        guard contentKey.count == 32 else { throw Problem.wrongKey }
        let plain: Data
        do {
            plain = try AES.GCM.open(AES.GCM.SealedBox(combined: f.sealed), using: SymmetricKey(data: contentKey),
                                     authenticating: Data("smartcode-rules:1:\(f.id)".utf8))
        } catch { throw Problem.wrongKey }
        try use(plain)
    }

    /// Forgets the texts of a sealed file (access ended, signed out).
    public func close() { lock.withLock { if file != nil { texts = [:] } } }

    func use(_ json: Data) throws {
        guard let t = try? JSONDecoder().decode([String: String].self, from: json) else { throw Problem.unreadable }
        guard Key.allCases.allSatisfy({ !(t[$0.rawValue] ?? "").isEmpty }) else { throw Problem.incomplete }
        lock.withLock { texts = t }
    }

    #if DEBUG
    private func loadDevelopmentCopy() {
        var urls = ([Bundle.main] + Bundle.allBundles).flatMap { b in
            [b.url(forResource: "rules", withExtension: "dat"), b.url(forResource: "rules", withExtension: "json")].compactMap { $0 }
        }
        #if SWIFT_PACKAGE
        if let u = Bundle.module.url(forResource: "rules", withExtension: "json") { urls.insert(u, at: 0) }
        #endif
        for u in urls { if let d = try? Data(contentsOf: u), (try? use(d)) != nil { return } }
    }
    #endif
}
