import Foundation
import Observation
import SmartCodeKit

/// Blender AI: a connected model (ChatGPT, Claude, Gemini …) writes a bpy script, the Blender worker on the
/// user's server runs it headless, errors go back to the model (up to 3 attempts), and the exported GLB
/// becomes an editable scene version in SmartCode. The .blend of every version is kept for Blender desktop
/// and for later edits, which continue from that file instead of rebuilding the model.
@Observable
@MainActor
final class BlenderJobs {
    /// One per account space (recreated by Scene3DStore.activate).
    static var shared = BlenderJobs()
    static let maxAttempts = 3

    enum Phase: String, Codable {
        case writing, submitting, running, importing, succeeded, failed, cancelled, interrupted
        var isActive: Bool { [.writing, .submitting, .running, .importing].contains(self) }
    }

    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        var date: Date
        var title: String
        var detail: String?
        var failed = false
    }

    struct Job: Codable, Identifiable, Equatable {
        var id: String               // stable key of the chat block
        var sceneID: String
        var title: String
        var prompt: String
        var edit: Bool
        var modelID: String?
        var modelName: String
        var quality: String
        var startedAt: Date
        var phase: Phase
        var steps: [Step] = []
        var attempt = 1
        var plan: [String] = []
        var script: String?
        var scriptLines = 0
        var workerJobID: String?
        var workerPhase: String?
        var workerDetail: String?
        var progress: Double?
        var error: String?
        var resultVersion: Int?
        var tokens = 0
        var costUSD = 0.0
        var threadID: UUID?
        var finishedAt: Date?
        /// The server no longer had the base .blend: send SmartCode's copy instead.
        var sendLocalBase = false
        var blenderVersion: String?
        /// Conversation with the script model (for fixes): alternating user/assistant texts.
        var conversation: [String] = []
    }

    /// Blender data per scene version (for edits and Blender-side exports).
    struct VersionInfo: Codable, Equatable {
        var version: Int
        var workerJobID: String
        var blendFile: String?
        var script: String
        var modelName: String
        var blenderVersion: String?
        var objectNames: [String]
        var date: Date
    }

    private(set) var jobs: [String: Job] = [:]
    @ObservationIgnored weak var app: AppState?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    private let file: URL

    init() {
        file = Scene3DStore.shared.root.appendingPathComponent("blender-jobs.json")
        if let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Job].self, from: data) {
            jobs = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(Array(jobs.values)) { try? data.write(to: file, options: .atomic) }
    }

    private func update(_ key: String, _ change: (inout Job) -> Void) {
        guard var j = jobs[key] else { return }
        change(&j)
        jobs[key] = j
        persist()
    }

    private func step(_ key: String, _ title: String, _ detail: String? = nil, failed: Bool = false) {
        update(key) { $0.steps.append(Step(date: Date(), title: title, detail: detail, failed: failed)) }
    }

    // MARK: Scene info

    private func infoURL(_ sceneID: String) -> URL { Scene3DStore.shared.folder(sceneID).appendingPathComponent("blender.json") }

    func versions(_ sceneID: String) -> [VersionInfo] {
        guard let data = try? Data(contentsOf: infoURL(sceneID)) else { return [] }
        return (try? JSONDecoder().decode([VersionInfo].self, from: data)) ?? []
    }

    /// Blender data of the newest version that has a .blend (edits continue from it).
    func latestInfo(_ sceneID: String) -> VersionInfo? { versions(sceneID).max { $0.version < $1.version } }

    private func saveInfo(_ info: VersionInfo, sceneID: String) {
        var list = versions(sceneID).filter { $0.version != info.version }
        list.append(info)
        try? FileManager.default.createDirectory(at: Scene3DStore.shared.folder(sceneID), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: infoURL(sceneID), options: .atomic) }
    }

    func blendURL(_ sceneID: String, info: VersionInfo) -> URL? {
        guard let name = info.blendFile else { return nil }
        let url = Scene3DStore.shared.folder(sceneID).appendingPathComponent("assets/" + name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Availability, models, cost

    var workerReady: Bool { app?.worker.supportsBlender ?? false }

    /// Models that may write scripts (no on-device model; API models only with consent).
    var scriptModels: [AIModel] {
        guard let app else { return [] }
        let approved = app.settings.data.apiApproved
        return app.usableModels.filter { $0.provider != .apple && ($0.accessMode == .subscription || approved.contains($0.provider)) }
    }

    func resolveModel(_ id: String?, prompt: String) async throws -> AIModel {
        guard let app else { throw Scene3DProviderError.rejected(String(localized: "SmartCode is not ready yet")) }
        if let id, let m = scriptModels.first(where: { $0.id == id }) { return m }
        let candidates = scriptModels
        guard !candidates.isEmpty else { throw Scene3DProviderError.rejected(String(localized: "No AI model is connected that may be used for Blender scripts.")) }
        // Auto: the router picks by task (Python coding), complexity, cost and availability.
        let plan = try await app.engine.plan(messages: [ChatMessage(role: .user, text: "Write a Python bpy script for Blender:\n" + prompt)],
                                             candidates: candidates, preferences: app.settings.routingPreferences)
        return plan.decision.model
    }

    /// Estimated AI cost for one run (up to three attempts) – nil for subscriptions (no extra cost per call).
    func estimatedCost(model: AIModel, edit: Bool) -> ClosedRange<Double>? {
        guard model.accessMode == .api else { return nil }
        let input = BlenderPrompts.system(version: nil).count / 4 + (edit ? 6_000 : 300)
        let one = CostManager().estimateCost(model: model, inputTokens: input, outputTokens: 5_000)
        let three = CostManager().estimateCost(model: model, inputTokens: input * 3 + 10_000, outputTokens: 15_000)
        return one...max(one, three)
    }

    // MARK: Run

    func job(_ key: String) -> Job? { jobs[key] }

    func start(key: String, sceneID: String, title: String, prompt: String, edit: Bool, modelID: String?, quality: String, threadID: UUID?) async throws {
        guard let app else { throw Scene3DProviderError.rejected(String(localized: "SmartCode is not ready yet")) }
        guard app.worker.supportsBlender else {
            throw Scene3DProviderError.rejected(String(localized: "No Blender worker is connected. Set up a Worker Server with Blender (Settings › Worker Server)."))
        }
        if edit, latestInfo(sceneID) == nil {
            throw Scene3DProviderError.rejected(String(localized: "This scene was not built with Blender AI, so there is no Blender file to continue from."))
        }
        let model = try await resolveModel(modelID, prompt: prompt)
        let modelName = model.displayName
        jobs[key] = Job(id: key, sceneID: sceneID, title: title, prompt: prompt, edit: edit, modelID: model.id, modelName: model.displayName,
                        quality: quality, startedAt: Date(), phase: .writing, threadID: threadID, blenderVersion: app.worker.health?.blender?.version)
        persist()
        step(key, String(localized: "Analysing the request"), String(localized: "Model: \(modelName)") + (modelID == nil ? " (Auto)" : ""))
        run(key, from: .writing)
    }

    func cancel(_ key: String) {
        tasks[key]?.cancel()
        tasks[key] = nil
        if let id = jobs[key]?.workerJobID { Task { try? await app?.worker.cancel(id) } }
        update(key) { $0.phase = .cancelled; $0.finishedAt = Date() }
        step(key, String(localized: "Cancelled by you"))
    }

    /// After a restart: jobs waiting for the server continue; an interrupted script step waits for the user
    /// (a new AI call could cost money).
    func resumeAll() {
        for (key, job) in jobs where tasks[key] == nil {
            switch job.phase {
            case .submitting, .running, .importing:
                if job.workerJobID != nil { run(key, from: .running) } else { update(key) { $0.phase = .interrupted } }
            case .writing:
                update(key) { $0.phase = .interrupted }
            default: break
            }
        }
    }

    func continueInterrupted(_ key: String) {
        guard let job = jobs[key], job.phase == .interrupted else { return }
        update(key) { $0.phase = job.workerJobID != nil ? .running : .writing }
        step(key, String(localized: "Continued"))
        run(key, from: job.workerJobID != nil ? .running : .writing)
    }

    private func run(_ key: String, from start: Phase) {
        tasks[key]?.cancel()
        tasks[key] = Task { [weak self] in
            await self?.drive(key, from: start)
            self?.tasks[key] = nil
        }
    }

    private func drive(_ key: String, from start: Phase) async {
        var phase = start
        while let job = jobs[key], job.phase.isActive {
            do {
                switch phase {
                case .writing:
                    try await writeScript(key)
                    phase = .submitting
                case .submitting:
                    try await submit(key)
                    phase = .running
                case .running:
                    let outcome = try await follow(key)
                    switch outcome {
                    case .completed: phase = .importing
                    case .scriptError(let message, let line, let code):
                        let attempt = jobs[key]?.attempt ?? 1
                        let lineText = line.map { n in " (" + String(localized: "line \(n)") + ")" } ?? ""
                        step(key, String(localized: "Blender reported an error"), message + lineText, failed: true)
                        guard attempt < Self.maxAttempts else {
                            finishFailed(key, String(localized: "The script still failed after \(attempt) attempts: \(message)"))
                            return
                        }
                        let script = jobs[key]?.script ?? ""
                        update(key) {
                            $0.attempt += 1
                            $0.workerJobID = nil
                            $0.phase = .writing
                            $0.conversation.append(BlenderPrompts.fix(error: message, line: line, code: code, script: script))
                        }
                        let next = attempt + 1
                        step(key, String(localized: "Attempt \(next): the AI corrects the script"))
                        phase = .writing
                    case .failed(let message):
                        if let job = jobs[key], job.edit, !job.sendLocalBase, message.contains("baseBlend"),
                           let info = latestInfo(job.sceneID), blendURL(job.sceneID, info: info) != nil {
                            step(key, String(localized: "The server no longer had the Blender file – sending SmartCode's copy"))
                            update(key) { $0.sendLocalBase = true; $0.workerJobID = nil; $0.phase = .submitting }
                            phase = .submitting
                        } else {
                            finishFailed(key, message)
                            return
                        }
                    }
                case .importing:
                    try await importResult(key)
                    return
                default:
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                // Network/app interruptions are not final: the server keeps the job.
                if Self.isTransient(error) {
                    update(key) { $0.phase = .interrupted; $0.error = error.localizedDescription }
                    step(key, String(localized: "Connection interrupted – continues when you tap \"Continue\""), error.localizedDescription, failed: true)
                } else {
                    finishFailed(key, error.localizedDescription)
                }
                return
            }
        }
    }

    /// Network loss or app suspension – not a failure of the job.
    static func isTransient(_ error: Error) -> Bool {
        if error is URLError { return true }
        guard let e = error as? AIProviderError else { return false }
        switch e {
        case .network, .cancelled: return true
        default: return false
        }
    }

    private func finishFailed(_ key: String, _ message: String) {
        update(key) { $0.phase = .failed; $0.error = message; $0.finishedAt = Date() }
        step(key, String(localized: "Failed"), message, failed: true)
    }

    // MARK: 1. The model writes the script

    private func writeScript(_ key: String) async throws {
        guard let app, var job = jobs[key] else { return }
        await app.rules.ensure()
        try ProtectedRules.require()
        guard let model = scriptModels.first(where: { $0.id == job.modelID }) else {
            let name = job.modelName
            throw Scene3DProviderError.rejected(String(localized: "The model \(name) is no longer available."))
        }
        if job.conversation.isEmpty {
            let info = job.edit ? latestInfo(job.sceneID) : nil
            job.conversation = [job.edit ? BlenderPrompts.edit(prompt: job.prompt, objectNames: info?.objectNames ?? [], previousScript: info?.script)
                                         : BlenderPrompts.generate(prompt: job.prompt)]
            update(key) { $0.conversation = job.conversation }
        }
        step(key, job.attempt == 1 ? String(localized: "Planning the scene and writing the Blender script") : String(localized: "Writing the corrected script"))
        var messages: [ChatMessage] = []
        for (i, text) in job.conversation.enumerated() { messages.append(ChatMessage(role: i % 2 == 0 ? .user : .assistant, text: text)) }
        let request = ChatRequest(model: model, messages: messages, systemPrompt: BlenderPrompts.system(version: job.blenderVersion),
                                  maxOutputTokens: 16_000, reasoningEffort: model.capabilities.contains(.reasoning) ? .medium : nil)
        let collector = TextCollector()
        let lines = LineCounter()
        let result = try await app.engine.execute(request, decision: nil, limits: app.settings.data.costLimits, agentName: "Blender AI", kind: .coding,
                                                  onEvent: { [weak self] event in
            if case .textDelta(let t) = event {
                await collector.append(t)
                if let n = await lines.add(t) {
                    await MainActor.run { self?.update(key) { $0.scriptLines = n } }
                }
            }
        })
        try Task.checkCancellation()
        let reply = await collector.text
        let cost = result.model.accessMode == .api
            ? CostManager().estimateCost(model: result.model, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens) : 0
        update(key) {
            $0.conversation.append(reply)
            $0.tokens += result.usage.inputTokens + result.usage.outputTokens
            $0.costUSD += cost
        }
        guard let script = BlenderPrompts.extractScript(reply) else {
            throw Scene3DProviderError.rejected(String(localized: "The model answered without a Blender script."))
        }
        let plan = BlenderPrompts.extractPlan(reply)
        update(key) { $0.script = script; $0.scriptLines = script.split(separator: "\n").count; if !plan.isEmpty { $0.plan = plan } }
        let lineCount = script.split(separator: "\n").count
        let outTokens = result.usage.outputTokens
        step(key, String(localized: "Script written"), String(localized: "\(lineCount) lines · \(outTokens) tokens"))
    }

    // MARK: 2. The worker runs it

    private func submit(_ key: String) async throws {
        guard let app, let job = jobs[key], let script = job.script else { return }
        var payload: [String: Any] = ["script": script, "exports": ["glb", "blend"], "quality": job.quality,
                                      "timeoutSeconds": min(1_800, app.settings.data.blenderMaxSeconds ?? 600)]
        if job.edit, let info = latestInfo(job.sceneID) {
            if job.sendLocalBase, let local = blendURL(job.sceneID, info: info), let data = try? Data(contentsOf: local) {
                payload["baseBlend"] = data.base64EncodedString()
            } else {
                payload["baseJobId"] = info.workerJobID
            }
        }
        step(key, String(localized: "Sending the script to Blender"), app.worker.baseURL?.host)
        let created = try await app.worker.submit(type: "blender.run", payload: payload)
        update(key) { $0.workerJobID = created.id; $0.phase = .running; $0.progress = 0 }
    }

    enum Outcome { case completed, scriptError(String, Int?, String?), failed(String) }

    private struct ErrorInfo: Decodable { var kind: String?; var message: String?; var line: Int?; var code: String? }
    private struct ResultInfo: Decodable {
        struct File: Decodable { var name: String; var format: String; var bytes: Int }
        var ok: Bool?
        var files: [File]?
        var warnings: [String]?
        var stats: Stats?
        var error: ErrorInfo?
        var blenderVersion: String?
        struct Stats: Decodable { var objects: Int?; var triangles: Int?; var materials: Int?; var animatedObjects: Int?; var names: [String]? }
    }
    private struct JobInfo: Decodable { var status: String; var error: String?; var result: ResultInfo? }

    /// Follows the server job through its real events (SSE), with polling as fallback.
    private func follow(_ key: String) async throws -> Outcome {
        guard let app, let id = jobs[key]?.workerJobID else { return .failed(String(localized: "No server job")) }
        do {
            for try await raw in app.worker.events(for: id) {
                try Task.checkCancellation()
                guard let data = raw.data(using: .utf8), let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let kind = e["kind"] as? String, let d = e["data"] as? [String: Any] else { continue }
                if kind == "blender", let phase = d["phase"] as? String {
                    let detail = d["detail"] as? String
                    let progress = (d["progress"] as? NSNumber)?.doubleValue
                    let previous = jobs[key]?.workerPhase
                    update(key) { $0.workerPhase = phase; $0.workerDetail = detail; if let progress { $0.progress = progress } }
                    if phase != previous, phase != "rendering" || previous != "rendering" { step(key, Self.title(phase), detail) }
                } else if kind == "status", let status = d["status"] as? String, ["completed", "failed", "cancelled"].contains(status) {
                    break
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // SSE dropped (network, background): the server job continues – poll instead.
        }
        while true {
            try Task.checkCancellation()
            let job = try JSONDecoder().decode(JobInfo.self, from: try await app.worker.jobData(id))
            switch job.status {
            case "completed":
                if let r = job.result { rememberResult(key, r) }
                return .completed
            case "failed":
                if let r = job.result { rememberResult(key, r) }
                if let e = job.result?.error, let kind = e.kind, ["validation", "python", "empty", "too_complex", "invalid"].contains(kind) {
                    return .scriptError(e.message ?? kind, e.line, e.code)
                }
                return .failed(job.result?.error?.message ?? job.error ?? String(localized: "Blender failed"))
            case "cancelled":
                return .failed(String(localized: "The server job was cancelled"))
            default:
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func rememberResult(_ key: String, _ r: ResultInfo) {
        update(key) { if let v = r.blenderVersion { $0.blenderVersion = v } }
        for w in r.warnings ?? [] { step(key, String(localized: "Note from Blender"), w) }
        pendingResults[key] = r
    }

    @ObservationIgnored private var pendingResults: [String: ResultInfo] = [:]

    static func title(_ phase: String) -> String {
        switch phase {
        case "queued": return String(localized: "Waiting for a free Blender slot")
        case "validating": return String(localized: "Checking the script")
        case "running": return String(localized: "Blender runs the script")
        case "inspecting": return String(localized: "Checking the model")
        case "geometry": return String(localized: "Geometry created")
        case "materials": return String(localized: "Materials created")
        case "animation": return String(localized: "Animations checked")
        case "exporting": return String(localized: "Exporting")
        case "rendering": return String(localized: "Rendering")
        case "done": return String(localized: "Blender finished")
        case "failed": return String(localized: "Blender reported an error")
        default: return phase
        }
    }

    // MARK: 3. Import into SmartCode

    private func importResult(_ key: String) async throws {
        guard let app, let job = jobs[key], let id = job.workerJobID else { return }
        update(key) { $0.phase = .importing }
        step(key, String(localized: "Loading the model into SmartCode"))
        let glb = try await app.worker.download(job: id, file: "model.glb")
        let blend = try? await app.worker.download(job: id, file: "model.blend")
        var result = try Scene3DImporter.load(glb, format: .glb, name: job.sceneID + ".glb", normalizeUnits: false)
        result.document.id = job.sceneID
        result.document.title = job.title
        let version = Scene3DStore.shared.saveImport(result, source: .blender, note: (job.edit ? String(localized: "Blender edit: ") : "Blender AI: ") + String(job.prompt.prefix(60)))
        var blendName: String?
        if let blend {
            blendName = "blender-v\(version).blend"
            let url = Scene3DStore.shared.folder(job.sceneID).appendingPathComponent("assets/" + blendName!)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? blend.write(to: url, options: .atomic)
        }
        let stats = pendingResults[key]?.stats
        saveInfo(VersionInfo(version: version, workerJobID: id, blendFile: blendName, script: job.script ?? "", modelName: job.modelName,
                             blenderVersion: job.blenderVersion, objectNames: stats?.names ?? [], date: Date()), sceneID: job.sceneID)
        pendingResults[key] = nil
        let tris = result.meshes.values.reduce(0) { $0 + $1.triangleCount }
        update(key) { $0.phase = .succeeded; $0.resultVersion = version; $0.finishedAt = Date(); $0.progress = 1; $0.error = nil }
        let objectCount = stats?.objects ?? result.document.objects.count
        let materialCount = stats?.materials ?? 0
        step(key, String(localized: "Done – version \(version)"), String(localized: "\(objectCount) objects · \(tris) triangles · \(materialCount) materials"))
        if let thread = job.threadID {
            AnswerNotifier.finished(.file, chatTitle: job.title, preview: String(localized: "Your Blender model is ready."), threadID: thread, settings: app.settings.data)
        }
        Haptics.success()
    }

    // MARK: Blender-side exports (BLEND, FBX, USDZ, Cycles renders)

    /// Exports or renders a version on the server from its .blend; progress reports real frames.
    func exportOnServer(sceneID: String, format: String, quality: String, progress: @escaping (Double) -> Void) async throws -> URL {
        guard let app, let info = latestInfo(sceneID) else { throw Scene3DProviderError.rejected(String(localized: "No Blender file for this scene")) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("blender-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let title = Scene3DStore.shared.meta(sceneID)?.title ?? sceneID
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " ._-"))
        let base = String(String.UnicodeScalarView(title.unicodeScalars.map { allowed.contains($0) ? $0 : "_" })).prefix(80).description
        if format == "blend", let local = blendURL(sceneID, info: info) {
            let target = dir.appendingPathComponent(base + ".blend")
            try FileManager.default.copyItem(at: local, to: target)
            return target
        }
        var payload: [String: Any] = ["script": "", "exports": [format], "quality": quality, "timeoutSeconds": min(1_800, app.settings.data.blenderMaxSeconds ?? 900)]
        payload["baseJobId"] = info.workerJobID
        var created = try await app.worker.submit(type: "blender.run", payload: payload)
        var retried = false
        while true {
            try Task.checkCancellation()
            let data = try await app.worker.jobData(created.id)
            let job = try JSONDecoder().decode(JobInfo.self, from: data)
            if job.status == "completed" { break }
            if job.status == "failed" || job.status == "cancelled" {
                let message = job.result?.error?.message ?? job.error ?? String(localized: "Blender failed")
                // The server file expired: send SmartCode's copy of the .blend once.
                if !retried, message.contains("baseBlend"), let local = blendURL(sceneID, info: info), let blend = try? Data(contentsOf: local) {
                    retried = true
                    payload["baseJobId"] = nil
                    payload["baseBlend"] = blend.base64EncodedString()
                    created = try await app.worker.submit(type: "blender.run", payload: payload)
                    continue
                }
                throw Scene3DProviderError.rejected(message)
            }
            if let p = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let value = (p["progress"] as? NSNumber)?.doubleValue { progress(value) }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        let name = ["png": "render.png", "mp4": "animation.mp4", "obj": "model.obj"][format] ?? "model.\(format)"
        let data = try await app.worker.download(job: created.id, file: name)
        let ext = (name as NSString).pathExtension
        let target = dir.appendingPathComponent(base + "." + ext)
        try data.write(to: target, options: .atomic)
        return target
    }
}

/// Counts lines of streamed text (live "script: N lines" without timers).
private actor LineCounter {
    private var count = 0
    private var reported = 0
    func add(_ text: String) -> Int? {
        count += text.filter { $0 == "\n" }.count
        guard count - reported >= 5 else { return nil }
        reported = count
        return count
    }
}
