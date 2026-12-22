import Foundation
import CryptoKit
import SwiftData
import SmartCodeKit

/// Everything besides chats is stored with the SmartCode account as "documents": projects with their files,
/// memory, own agents, work sessions and the personal settings (without consents, device settings or keys).
///
/// - Local first: the data stays on the device; the server keeps a copy for other devices.
/// - Changes are detected by hashing each record; deletions by records that were synced before and are gone.
/// - Pulled records never overwrite a local change that has not been uploaded yet.
/// - Before the very first upload for an account, the local database is backed up.
extension SyncService {
    static let docsCursorKey = "smartcode.sync.docsCursor"

    struct WireDoc: Codable { var kind: String; var id: String; var data: String; var updatedAt: String; var deleted: Bool }
    struct DocChanges: Decodable { var docs: [WireDoc]; var cursor: Int; var hasMore: Bool }

    /// Settings that follow the account. Consents for paid usage, Face ID, notifications, voices, server
    /// addresses and developer options stay per device.
    static let syncedSettingKeys: Set<String> = [
        "profileName", "themeID", "customTheme", "readingSerif", "promptModeRaw", "promptCustomInstructions", "promptConfirm",
        "personalInstructions", "memoryEnabled", "favoriteModelIDs", "defaultSelection", "appearance", "showRoutingExplanation",
        "preferSubscription", "speedBias", "maxParallelAgents", "maxAgentTasks", "costLimits", "reasoningEffortRaw",
        "thinkingByModel", "smartTierRaw", "thinkingOverrides",
        "dynamicUIEnabled", "researchModeRaw", "completedTutorials", "scene3DQuality", "blenderQuality", "blenderRenderQuality",
        "blenderMaxSeconds",
        // Own model IDs and research choices (the keys themselves are in the Secure Vault; paid-usage consents stay per device).
        "customModelIDs", "researchProvider", "researchSearXNGURL", "researchPublicDatabases", "researchArchives",
        "researchModelSearch", "autoWebSearch", "blenderModelID",
    ]

    /// Largest single project file that is synced (bigger ones stay on the device for now).
    static let maxSyncedFileBytes = 3 * 1024 * 1024
    static let kindOrder = ["settings", "project", "projectFile", "memory", "agent", "workSession"]

    // MARK: Hash bookkeeping (per account, on disk)

    private var hashesFile: URL { spaceDirectory.appendingPathComponent("smartcode-sync-docs.json") }
    func loadDocHashes() -> [String: String] {
        (try? Data(contentsOf: hashesFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    func saveDocHashes(_ h: [String: String]) {
        try? FileManager.default.createDirectory(at: hashesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(h) { try? data.write(to: hashesFile, options: .atomic) }
    }
    func forgetDocSync() {
        try? FileManager.default.removeItem(at: hashesFile)
        spaceDefaults.removeObject(forKey: Self.docsCursorKey)
    }

    private static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // MARK: Local records → documents

    private static func date(_ d: Date) -> String { iso.string(from: d) }

    static func projectJSON(_ p: Project) -> String {
        var o: [String: Any] = ["name": p.name, "summary": p.summary, "instructions": p.instructions, "memoryNotes": p.memoryNotes,
                                "createdAt": date(p.createdAt)]
        if let a = p.activityRaw { o["activity"] = a.base64EncodedString() }
        return json(o)
    }
    static func fileJSON(_ f: ProjectFile, projectID: UUID) -> String {
        json(["projectId": projectID.uuidString.lowercased(), "path": f.path, "content": f.content.base64EncodedString(), "updatedAt": date(f.updatedAt)])
    }
    static func memoryJSON(_ m: MemoryItem) -> String { json(["text": m.text, "category": m.category, "createdAt": date(m.createdAt)]) }
    static func agentJSON(_ a: CustomAgent) -> String { json(["definition": a.definitionData.base64EncodedString()]) }
    static func workJSON(_ w: WorkSessionRecord) -> String {
        var o: [String: Any] = ["goal": w.goal, "status": w.statusRaw, "summary": w.summary, "errors": w.errors, "createdAt": date(w.createdAt)]
        if let p = w.projectID { o["projectId"] = p.uuidString.lowercased() }
        if let r = w.resultsData { o["results"] = r.base64EncodedString() }
        if let f = w.filesData { o["files"] = f.base64EncodedString() }
        return json(o)
    }

    /// key "kind:id" → (kind, id, json)
    func localDocs(context: ModelContext) -> [String: (kind: String, id: String, json: String)] {
        var out: [String: (kind: String, id: String, json: String)] = [:]
        func add(_ kind: String, _ id: UUID, _ json: String) { let i = id.uuidString.lowercased(); out["\(kind):\(i)"] = (kind, i, json) }
        for p in (try? context.fetch(FetchDescriptor<Project>())) ?? [] {
            add("project", p.id, Self.projectJSON(p))
            for f in p.files where f.content.count <= Self.maxSyncedFileBytes { add("projectFile", f.id, Self.fileJSON(f, projectID: p.id)) }
        }
        for m in (try? context.fetch(FetchDescriptor<MemoryItem>())) ?? [] { add("memory", m.id, Self.memoryJSON(m)) }
        for a in (try? context.fetch(FetchDescriptor<CustomAgent>())) ?? [] { add("agent", a.id, Self.agentJSON(a)) }
        for w in (try? context.fetch(FetchDescriptor<WorkSessionRecord>())) ?? [] { add("workSession", w.id, Self.workJSON(w)) }
        if let s = settingsDocument() { out["settings:main"] = ("settings", "main", Self.json(s)) }
        return out
    }

    /// The current local JSON of one record (nil = not on this device).
    func localDoc(kind: String, id: String, context: ModelContext) -> String? {
        if kind == "settings" { return settingsDocument().map(Self.json) }
        guard let uuid = UUID(uuidString: id) else { return nil }
        switch kind {
        case "project":
            return (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == uuid })).first).map(Self.projectJSON)
        case "projectFile":
            guard let f = try? context.fetch(FetchDescriptor<ProjectFile>(predicate: #Predicate { $0.id == uuid })).first,
                  let pid = f.project?.id, f.content.count <= Self.maxSyncedFileBytes else { return nil }
            return Self.fileJSON(f, projectID: pid)
        case "memory":
            return (try? context.fetch(FetchDescriptor<MemoryItem>(predicate: #Predicate { $0.id == uuid })).first).map(Self.memoryJSON)
        case "agent":
            return (try? context.fetch(FetchDescriptor<CustomAgent>(predicate: #Predicate { $0.id == uuid })).first).map(Self.agentJSON)
        case "workSession":
            return (try? context.fetch(FetchDescriptor<WorkSessionRecord>(predicate: #Predicate { $0.id == uuid })).first).map(Self.workJSON)
        default:
            return nil
        }
    }

    private func settingsDocument() -> [String: Any]? {
        guard let settings = linkedSettings, let data = try? JSONEncoder().encode(settings.data),
              let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return all.filter { Self.syncedSettingKeys.contains($0.key) }
    }

    // MARK: Push

    func pushDocs(context: ModelContext) async throws {
        var hashes = loadDocHashes()
        let local = localDocs(context: context)
        let now = Self.iso.string(from: Date())
        var changed: [(key: String, doc: WireDoc, hash: String?)] = []
        for (key, entry) in local {
            let h = Self.digest(entry.json)
            if hashes[key] != h { changed.append((key, WireDoc(kind: entry.kind, id: entry.id, data: entry.json, updatedAt: now, deleted: false), h)) }
        }
        // Synced before, gone now → deleted on this device.
        for key in hashes.keys where local[key] == nil {
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            changed.append((key, WireDoc(kind: parts[0], id: parts[1], data: "", updatedAt: now, deleted: true), nil))
        }
        guard !changed.isEmpty else { return }
        changed.sort { (Self.kindOrder.firstIndex(of: $0.doc.kind) ?? 9) < (Self.kindOrder.firstIndex(of: $1.doc.kind) ?? 9) }

        // Batches below the server's body limit.
        var batch: [(key: String, doc: WireDoc, hash: String?)] = []
        var size = 0
        func flush() async throws {
            guard !batch.isEmpty else { return }
            struct Body: Encodable { var docs: [WireDoc] }
            struct R: Decodable { var ok: Bool }
            let body = try JSONEncoder().encode(Body(docs: batch.map(\.doc)))
            _ = try JSONDecoder().decode(R.self, from: try await authedData("/v1/sync/docs/push", method: "POST", data: body))
            for item in batch {
                if let h = item.hash { hashes[item.key] = h } else { hashes.removeValue(forKey: item.key) }
            }
            saveDocHashes(hashes)
            batch.removeAll()
            size = 0
        }
        for item in changed {
            if size + item.doc.data.utf8.count > 6_000_000 || batch.count >= 300 { try await flush() }
            batch.append(item)
            size += item.doc.data.utf8.count
        }
        try await flush()
    }

    // MARK: Pull

    func pullDocs(context: ModelContext) async throws {
        var cursor = spaceDefaults.integer(forKey: Self.docsCursorKey)
        var hashes = loadDocHashes()
        var waitingFiles: [WireDoc] = []
        var more = true
        while more {
            let changes = try JSONDecoder().decode(DocChanges.self, from: try await authedData("/v1/sync/docs?since=\(cursor)"))
            for doc in changes.docs {
                if !apply(doc, context: context, hashes: &hashes) { waitingFiles.append(doc) }
            }
            cursor = changes.cursor
            more = changes.hasMore && !changes.docs.isEmpty
            try? context.save()
            spaceDefaults.set(cursor, forKey: Self.docsCursorKey)
            saveDocHashes(hashes)
        }
        // Files whose project arrived later in the same pull.
        for doc in waitingFiles { _ = apply(doc, context: context, hashes: &hashes) }
        try? context.save()
        saveDocHashes(hashes)
    }

    /// Applies one remote document. Returns false only when it has to wait for its project.
    private func apply(_ doc: WireDoc, context: ModelContext, hashes: inout [String: String]) -> Bool {
        let key = "\(doc.kind):\(doc.id)"
        // A local change that is not uploaded yet wins until it is pushed (newest write wins on the server).
        if let localNow = localDoc(kind: doc.kind, id: doc.id, context: context), let known = hashes[key], Self.digest(localNow) != known { return true }
        guard let uuid = UUID(uuidString: doc.id) ?? (doc.kind == "settings" ? UUID() : nil) else { return true }
        let o = (try? JSONSerialization.jsonObject(with: Data(doc.data.utf8)) as? [String: Any]) ?? [:]
        let date = { (k: String) in (o[k] as? String).flatMap { Self.iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } }
        let b64 = { (k: String) in (o[k] as? String).flatMap { Data(base64Encoded: $0) } }

        switch doc.kind {
        case "settings":
            if !doc.deleted, let settings = linkedSettings, let current = try? JSONEncoder().encode(settings.data),
               var all = try? JSONSerialization.jsonObject(with: current) as? [String: Any] {
                for (k, v) in o where Self.syncedSettingKeys.contains(k) { all[k] = v }
                if let merged = try? JSONSerialization.data(withJSONObject: all),
                   let decoded = try? JSONDecoder().decode(SettingsData.self, from: merged) {
                    settings.data = decoded
                }
            }
        case "project":
            let existing = try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == uuid })).first
            if doc.deleted { if let existing { context.delete(existing) } }
            else {
                let p = existing ?? { let n = Project(name: ""); n.id = uuid; context.insert(n); return n }()
                p.name = o["name"] as? String ?? p.name
                p.summary = o["summary"] as? String ?? ""
                p.instructions = o["instructions"] as? String ?? ""
                p.memoryNotes = o["memoryNotes"] as? String ?? ""
                if let c = date("createdAt") { p.createdAt = c }
                p.activityRaw = b64("activity")
            }
        case "projectFile":
            let existing = try? context.fetch(FetchDescriptor<ProjectFile>(predicate: #Predicate { $0.id == uuid })).first
            if doc.deleted { if let existing { context.delete(existing) } }
            else {
                guard let pid = (o["projectId"] as? String).flatMap(UUID.init(uuidString:)),
                      let project = try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == pid })).first
                else { return false }
                let f = existing ?? { let n = ProjectFile(path: "", content: Data()); n.id = uuid; context.insert(n); return n }()
                f.path = o["path"] as? String ?? f.path
                f.content = b64("content") ?? Data()
                if let u = date("updatedAt") { f.updatedAt = u }
                f.project = project
            }
        case "memory":
            let existing = try? context.fetch(FetchDescriptor<MemoryItem>(predicate: #Predicate { $0.id == uuid })).first
            if doc.deleted { if let existing { context.delete(existing) } }
            else {
                let m = existing ?? { let n = MemoryItem(text: ""); n.id = uuid; context.insert(n); return n }()
                m.text = o["text"] as? String ?? ""
                m.category = o["category"] as? String ?? m.category
                if let c = date("createdAt") { m.createdAt = c }
            }
        case "agent":
            let existing = try? context.fetch(FetchDescriptor<CustomAgent>(predicate: #Predicate { $0.id == uuid })).first
            if doc.deleted { if let existing { context.delete(existing) } }
            else if let data = b64("definition") {
                if let existing { existing.definitionData = data }
                else if let def = try? JSONDecoder().decode(AgentDefinition.self, from: data) {
                    let a = CustomAgent(definition: def)
                    a.id = uuid
                    a.definitionData = data
                    context.insert(a)
                }
            }
        case "workSession":
            let existing = try? context.fetch(FetchDescriptor<WorkSessionRecord>(predicate: #Predicate { $0.id == uuid })).first
            if doc.deleted { if let existing { context.delete(existing) } }
            else {
                let w = existing ?? { let n = WorkSessionRecord(goal: "", projectID: nil); n.id = uuid; context.insert(n); return n }()
                w.goal = o["goal"] as? String ?? ""
                w.statusRaw = o["status"] as? String ?? w.statusRaw
                w.summary = o["summary"] as? String ?? ""
                w.errors = o["errors"] as? [String] ?? []
                w.projectID = (o["projectId"] as? String).flatMap(UUID.init(uuidString:))
                w.resultsData = b64("results")
                w.filesData = b64("files")
                if let c = date("createdAt") { w.createdAt = c }
            }
        default:
            return true
        }
        // Remember what is now on this device, so it is not uploaded again.
        if doc.deleted { hashes.removeValue(forKey: key) }
        else if let after = localDoc(kind: doc.kind, id: doc.id, context: context) { hashes[key] = Self.digest(after) }
        return true
    }

    // MARK: Backup before the first upload

    /// Copies the local database once per account before anything is merged with the server.
    /// Returns false if the backup failed – then nothing is synced.
    func backupBeforeFirstSync(container: ModelContainer?) -> Bool {
        let flag = "smartcode.sync.backupDone.\(email ?? "")"
        guard !spaceDefaults.bool(forKey: flag) else { return true }
        guard let config = container?.configurations.first, !config.isStoredInMemoryOnly,
              FileManager.default.fileExists(atPath: config.url.path) else {
            spaceDefaults.set(true, forKey: flag)   // nothing stored on this device yet
            return true
        }
        let fm = FileManager.default
        let root = spaceDirectory.appendingPathComponent("Backups", isDirectory: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = root.appendingPathComponent("before-sync-\(stamp)", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let src = URL(fileURLWithPath: config.url.path + suffix)
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: dir.appendingPathComponent(src.lastPathComponent)) }
            }
            spaceDefaults.set(true, forKey: flag)
            // Keep the three newest backups.
            let old = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("before-sync-") }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }.dropFirst(3)
            old.forEach { try? fm.removeItem(at: $0) }
            return true
        } catch {
            lastError = String(localized: "The local backup before the first sync failed – nothing was uploaded.")
            return false
        }
    }
}
