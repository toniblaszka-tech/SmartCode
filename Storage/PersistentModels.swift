import Foundation
import SwiftData
import SmartCodeKit

/// Local-first storage (SwiftData, on-device, file protection by iOS Data Protection).

@Model
final class ChatThread {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var isArchived: Bool
    var projectID: UUID?
    /// "auto", "model:<id>", "agent", "multiAgent", "work"
    var selectionRaw: String
    /// Providers the user consented to send this chat's history to (comma separated).
    var consentedProvidersRaw: String
    /// Hash of the synced fields at the last successful sync (nil = never synced).
    var syncHash: String? = nil
    @Relationship(deleteRule: .cascade, inverse: \StoredMessage.thread)
    var messages: [StoredMessage] = []

    init(title: String = "", selection: String = "auto", projectID: UUID? = nil) {
        self.id = UUID()
        self.title = title
        self.createdAt = Date()
        self.updatedAt = Date()
        self.isPinned = false
        self.isArchived = false
        self.projectID = projectID
        self.selectionRaw = selection
        self.consentedProvidersRaw = ""
    }

    /// Messages in order; skips objects SwiftData is about to delete (prevents crashes in views).
    var sortedMessages: [StoredMessage] {
        guard !isDeleted, modelContext != nil else { return [] }
        return messages.filter(\.isAlive).sorted { $0.createdAt < $1.createdAt }
    }

    var consentedProviders: Set<ProviderID> {
        get { Set(consentedProvidersRaw.split(separator: ",").compactMap { ProviderID(rawValue: String($0)) }) }
        set { consentedProvidersRaw = newValue.map(\.rawValue).sorted().joined(separator: ",") }
    }

    var displayTitle: String { title.isEmpty ? String(localized: "New chat") : title }
}

@Model
final class StoredMessage {
    @Attribute(.unique) var id: UUID
    var roleRaw: String
    var text: String
    /// Encoded non-text parts (images, files). Kept local.
    @Attribute(.externalStorage) var attachmentsData: Data?
    var modelName: String?
    var providerRaw: String?
    var routingReason: String?
    var errorMessage: String?
    var isComplete: Bool
    var createdAt: Date
    var syncHash: String? = nil
    /// Set when the answer was cut off (lost connection, app suspended). Resumed automatically.
    var interruptedAt: Date? = nil
    /// JSON `SendReport`: what was sent to which provider for this answer.
    var sentInfoRaw: Data? = nil
    /// JSON `PromptOptimization` for user messages (Prompt Intelligence).
    var promptInfoRaw: Data? = nil
    /// JSON `WorkLog` (before December 23, 2026: `[ActivityEntry]`): steps, time and outcome of the work on this answer.
    var activityRaw: Data? = nil
    /// The server has this work log (nil = not yet, or it does not store them).
    var activitySynced: Bool? = nil
    /// JSON `ResearchProgress`: DeepSearch progress, sources and fact check of this answer.
    var researchRaw: String? = nil
    /// JSON `ResponseCheckpoint` of a provider-side background job (task ID + last event) while it runs.
    var backgroundCheckpointRaw: String? = nil
    /// Model ID of that background job.
    var backgroundModelID: String? = nil
    var thread: ChatThread?

    /// Safe to read in views even while SwiftData deletes the object.
    var isAlive: Bool { !isDeleted && modelContext != nil }

    init(role: MessageRole, text: String, attachments: [ContentPart] = [], modelName: String? = nil, provider: ProviderID? = nil) {
        self.id = UUID()
        self.roleRaw = role.rawValue
        self.text = text
        self.attachmentsData = attachments.isEmpty ? nil : try? JSONEncoder().encode(attachments)
        self.modelName = modelName
        self.providerRaw = provider?.rawValue
        self.isComplete = role != .assistant
        self.createdAt = Date()
    }

    var role: MessageRole { MessageRole(rawValue: roleRaw) ?? .user }
    var provider: ProviderID? { providerRaw.flatMap(ProviderID.init(rawValue:)) }

    var attachments: [ContentPart] {
        guard let attachmentsData else { return [] }
        return (try? JSONDecoder().decode([ContentPart].self, from: attachmentsData)) ?? []
    }

    var asChatMessage: ChatMessage {
        ChatMessage(id: id, role: role, parts: (text.isEmpty ? [] : [.text(text)]) + attachments, createdAt: createdAt)
    }
}

@Model
final class Project {
    @Attribute(.unique) var id: UUID
    var name: String
    var summary: String
    var instructions: String
    var memoryNotes: String
    var createdAt: Date
    var updatedAt: Date
    var activityRaw: Data?
    @Relationship(deleteRule: .cascade, inverse: \ProjectFile.project)
    var files: [ProjectFile] = []

    init(name: String, summary: String = "") {
        self.id = UUID()
        self.name = name
        self.summary = summary
        self.instructions = ""
        self.memoryNotes = ""
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    struct Activity: Codable, Hashable { var date: Date; var text: String }

    var activity: [Activity] {
        get { activityRaw.flatMap { try? JSONDecoder().decode([Activity].self, from: $0) } ?? [] }
        set { activityRaw = try? JSONEncoder().encode(Array(newValue.suffix(300))) }
    }

    func log(_ text: String) {
        activity.append(Activity(date: Date(), text: text))
        updatedAt = Date()
    }
}

@Model
final class ProjectFile {
    @Attribute(.unique) var id: UUID
    var path: String
    @Attribute(.externalStorage) var content: Data
    var updatedAt: Date
    var project: Project?

    init(path: String, content: Data) {
        self.id = UUID()
        self.path = path
        self.content = content
        self.updatedAt = Date()
    }
}

@Model
final class MemoryItem {
    @Attribute(.unique) var id: UUID
    var text: String
    var category: String
    var createdAt: Date

    init(text: String, category: String = "preference") {
        self.id = UUID()
        self.text = text
        self.category = category
        self.createdAt = Date()
    }
}

@Model
final class CustomAgent {
    @Attribute(.unique) var id: UUID
    var definitionData: Data

    init(definition: AgentDefinition) {
        self.id = definition.id
        self.definitionData = (try? JSONEncoder().encode(definition)) ?? Data()
    }

    var definition: AgentDefinition? {
        get { try? JSONDecoder().decode(AgentDefinition.self, from: definitionData) }
        set { if let newValue, let d = try? JSONEncoder().encode(newValue) { definitionData = d } }
    }
}

@Model
final class WorkSessionRecord {
    @Attribute(.unique) var id: UUID
    var goal: String
    var statusRaw: String
    var projectID: UUID?
    var resultsData: Data?
    var filesData: Data?
    var summary: String
    var errors: [String]
    var createdAt: Date

    init(goal: String, projectID: UUID?) {
        self.id = UUID()
        self.goal = goal
        self.statusRaw = "planning"
        self.projectID = projectID
        self.summary = ""
        self.errors = []
        self.createdAt = Date()
    }

    var results: [AgentResult] {
        get { resultsData.flatMap { try? JSONDecoder().decode([AgentResult].self, from: $0) } ?? [] }
        set { resultsData = try? JSONEncoder().encode(newValue) }
    }

    var files: [GeneratedFile] {
        get { filesData.flatMap { try? JSONDecoder().decode([GeneratedFile].self, from: $0) } ?? [] }
        set { filesData = try? JSONEncoder().encode(newValue) }
    }
}

/// Remembers local deletions until they were sent to the SmartCode server.
@Model
final class DeletedRecord {
    @Attribute(.unique) var id: UUID
    var kind: String          // "thread" | "message"
    var threadID: UUID?
    var deletedAt: Date

    init(id: UUID, kind: String, threadID: UUID? = nil) {
        self.id = id
        self.kind = kind
        self.threadID = threadID
        self.deletedAt = Date()
    }

    /// Call before deleting a thread so other devices delete it too.
    static func track(_ thread: ChatThread, in context: ModelContext) {
        guard thread.syncHash != nil else { return } // never synced: nothing to delete remotely
        context.insert(DeletedRecord(id: thread.id, kind: "thread"))
    }

    static func track(_ message: StoredMessage, in context: ModelContext) {
        guard message.syncHash != nil else { return }
        context.insert(DeletedRecord(id: message.id, kind: "message", threadID: message.thread?.id))
    }
}

enum Persistence {
    static let schema = Schema([ChatThread.self, StoredMessage.self, Project.self, ProjectFile.self,
                                MemoryItem.self, CustomAgent.self, WorkSessionRecord.self, DeletedRecord.self])

    static func makeContainer(inMemory: Bool) -> ModelContainer {
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            // A broken store must not brick the app: fall back to memory and report.
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try! ModelContainer(for: schema, configurations: fallback)
        }
    }
}

/// Markdown export of a chat.
enum ChatExporter {
    static func markdown(_ thread: ChatThread) -> String {
        var out = "# \(thread.displayTitle)\n\n"
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        for m in thread.sortedMessages where m.role != .system {
            let who = m.role == .user ? String(localized: "You") : (m.modelName ?? "SmartCode")
            out += "**\(who)** · \(f.string(from: m.createdAt))\n\n\(m.text)\n\n"
        }
        return out
    }

    static func fileURL(for thread: ChatThread) throws -> URL {
        let safe = thread.displayTitle.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "Chat" : safe).md")
        try markdown(thread).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
