import Foundation
import SmartCodeKit

/// Opens the encrypted instructions of a release build (see `ProtectedRules`): once per app version with the key from the
/// server, afterwards with the copy in the iOS keychain (only this device, readable after the first unlock).
@Observable
@MainActor
final class RulesUnlocker {
    private let sync: SyncService
    private let rules: ProtectedRules
    private let store: KeychainStore
    @ObservationIgnored private var running: Task<Void, Never>?
    /// Why the last attempt failed.
    private(set) var problem: String?

    init(sync: SyncService, rules: ProtectedRules = .shared, store: KeychainStore = KeychainStore(service: "app.smartcode.resources"),
         file: URL? = Bundle.main.url(forResource: "rules", withExtension: "dat")) {
        self.sync = sync
        self.rules = rules
        self.store = store
        guard !rules.isReady else { return }
        if rules.sealedFile == nil, let file, let data = try? Data(contentsOf: file) { try? rules.load(data) }
        if let id = rules.sealedFile?.id, let key = try? store.readNow(id) { try? rules.open(contentKey: key) }
    }

    /// Makes sure the instructions are there; waits at most `seconds`. The request itself goes on in the background.
    @discardableResult
    func ensure(seconds: Double = 8) async -> Bool {
        if rules.isReady { return true }
        guard rules.sealedFile != nil, sync.isSignedIn else { return false }
        if running == nil {
            running = Task { [weak self] in
                await self?.fetch()
                self?.running = nil
            }
        }
        let end = Date().addingTimeInterval(seconds)
        while !rules.isReady, running != nil, Date() < end, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        return rules.isReady
    }

    /// Follows the account: no access or signed out → the key and the texts are gone from this device.
    func follow(_ beta: BetaGate) async {
        guard rules.sealedFile != nil else { return }
        if sync.phase.needsSignIn { return forget() }
        guard let s = beta.status, s.signedIn else { return }
        if s.isPrivileged || s.hasAccess == true { await ensure() } else if s.hasAccess == false { forget() }
    }

    func forget() {
        try? store.deleteAllNow()
        rules.close()
    }

    private func fetch() async {
        guard let f = rules.sealedFile else { return }
        struct Answer: Decodable { var key: Data }
        do {
            let body = try JSONEncoder().encode(["kid": f.kid, "id": f.id, "wrappedKey": f.wrappedKey])
            let answer = try JSONDecoder().decode(Answer.self, from: try await sync.authedData("/v1/resources/unlock", method: "POST", data: body))
            try rules.open(contentKey: answer.key)
            problem = nil
            // Keys of earlier versions are not needed any more.
            try? store.deleteAllNow()
            try? store.writeNow(answer.key, for: f.id)
        } catch let e as SyncService.ServerError where e.status == 404 {
            problem = String(localized: "The SmartCode server is older than this app. Some features stay locked until it is updated.")
        } catch {
            problem = error.localizedDescription
        }
    }
}
