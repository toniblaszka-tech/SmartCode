import Foundation
import Observation
import UIKit
import SmartCodeKit

/// External 3D generations (Meshy, Tripo). They run on the provider's servers, so they continue while
/// SmartCode is in the background or closed; the app stores the task ID and picks the result up later.
@Observable
@MainActor
final class Scene3DJobs {
    /// One per account space (recreated by Scene3DStore.activate).
    static var shared = Scene3DJobs()

    struct Job: Codable, Identifiable, Equatable {
        var id: String { sceneID }
        var sceneID: String
        var title: String
        var provider: Scene3DProviderKind
        var taskID: String
        var prompt: String
        var startedAt: Date
        var state: Scene3DProviderStatus.State
        var progress: Int
        var rawStatus: String
        var error: String?
        var threadID: UUID?
        var finishedAt: Date?
        var lastCheck: Date?
    }

    private(set) var jobs: [String: Job] = [:]
    private var polling: Set<String> = []
    @ObservationIgnored weak var app: AppState?
    private let file: URL

    init() {
        file = Scene3DStore.shared.root.appendingPathComponent("jobs.json")
        if let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Job].self, from: data) {
            jobs = Dictionary(uniqueKeysWithValues: list.map { ($0.sceneID, $0) })
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(Array(jobs.values)) { try? data.write(to: file, options: .atomic) }
    }

    func job(_ sceneID: String) -> Job? { jobs[sceneID] }

    /// Starts a paid generation – only called after the user confirmed it in the card.
    func start(provider: Scene3DProviderKind, prompt: String, image: UIImage?, sceneID: String, title: String, threadID: UUID?) async throws {
        guard let app else { throw Scene3DProviderError.rejected(String(localized: "SmartCode is not ready yet")) }
        guard app.settings.data.scene3DPaidApproved?.contains(provider.rawValue) == true else {
            throw Scene3DProviderError.rejected(String(localized: "Allow paid generations with \(provider.title) in Settings › 3D Studio first."))
        }
        guard let key = try? await app.credentials.readString(provider.keychainKey), !key.isEmpty else { throw Scene3DProviderError.invalidKey(provider.title) }
        var request: URLRequest
        if let image, let png = image.scaledForUpload().pngData() {
            switch provider {
            case .meshy:
                request = Scene3DProviderAPI.createRequest(.meshy, prompt: prompt, imageDataURI: "data:image/png;base64," + png.base64EncodedString(), key: key)
            case .tripo:
                let (data, response) = try await URLSession.shared.data(for: Scene3DProviderAPI.tripoUploadRequest(png: png, key: key))
                let token = try Scene3DProviderAPI.parseTripoUpload(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
                request = Scene3DProviderAPI.createRequest(.tripo, prompt: prompt, tripoFileToken: token, key: key)
            }
        } else {
            request = Scene3DProviderAPI.createRequest(provider, prompt: prompt, key: key)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let taskID = try Scene3DProviderAPI.parseCreate(provider, data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        jobs[sceneID] = Job(sceneID: sceneID, title: title, provider: provider, taskID: taskID, prompt: prompt, startedAt: Date(), state: .pending,
                            progress: 0, rawStatus: "PENDING", threadID: threadID)
        persist()
        poll(sceneID)
    }

    /// Continues polling every unfinished job (after a restart or when the app becomes active).
    func resumeAll() {
        for (id, job) in jobs where job.state == .pending || job.state == .running { poll(id) }
    }

    private func poll(_ sceneID: String) {
        guard !polling.contains(sceneID) else { return }
        polling.insert(sceneID)
        Task {
            defer { polling.remove(sceneID) }
            var failures = 0
            while let job = jobs[sceneID], job.state == .pending || job.state == .running {
                if UIApplication.shared.applicationState == .background { return }   // resumed when the app is active again
                guard let app, let key = try? await app.credentials.readString(job.provider.keychainKey), !key.isEmpty else {
                    update(sceneID) { $0.state = .failed; $0.error = Scene3DProviderError.invalidKey(job.provider.title).localizedDescription }
                    return
                }
                do {
                    let (data, response) = try await URLSession.shared.data(for: Scene3DProviderAPI.pollRequest(job.provider, taskID: job.taskID, key: key))
                    let status = try Scene3DProviderAPI.parsePoll(job.provider, data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
                    failures = 0
                    update(sceneID) { $0.progress = status.progress; $0.rawStatus = status.rawStatus; $0.lastCheck = Date()
                        if status.state != .succeeded { $0.state = status.state; $0.error = status.error } }
                    if status.state == .succeeded {
                        try await finish(sceneID, url: status.modelURL)
                        return
                    }
                    if status.state == .failed { return }
                } catch let e as Scene3DProviderError {
                    update(sceneID) { $0.state = .failed; $0.error = e.localizedDescription }
                    return
                } catch {
                    // Network problem: the provider keeps working; try again with back-off.
                    failures += 1
                    update(sceneID) { $0.error = String(localized: "Connection problem (\(failures)) – the provider keeps working, retrying …") }
                    if failures >= 8 { return }
                }
                try? await Task.sleep(nanoseconds: UInt64(min(30, 4 + failures * 4)) * 1_000_000_000)
            }
        }
    }

    private func finish(_ sceneID: String, url: String?) async throws {
        guard let job = jobs[sceneID] else { return }
        guard let url, let remote = URL(string: url), remote.scheme == "https" else {
            update(sceneID) { $0.state = .failed; $0.error = String(localized: "\(job.provider.title) finished without a GLB file") }
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: remote)
            guard (response as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { throw Scene3DProviderError.server(job.provider.title, (response as? HTTPURLResponse)?.statusCode ?? 0) }
            var result = try Scene3DImporter.load(data, format: .glb, name: sceneID + ".glb")
            result.document.id = sceneID
            result.document.title = job.title
            Scene3DStore.shared.saveImport(result, source: .external, note: "\(job.provider.title): \(job.prompt.prefix(60))")
            update(sceneID) { $0.state = .succeeded; $0.progress = 100; $0.finishedAt = Date(); $0.error = nil }
            if let app, let thread = job.threadID {
                AnswerNotifier.finished(.file, chatTitle: job.title, preview: String(localized: "Your 3D model is ready."), threadID: thread, settings: app.settings.data)
            }
            Haptics.success()
        } catch {
            update(sceneID) { $0.state = .failed; $0.error = error.localizedDescription }
        }
    }

    private func update(_ id: String, _ change: (inout Job) -> Void) {
        guard var j = jobs[id] else { return }
        change(&j)
        jobs[id] = j
        persist()
    }
}

extension UIImage {
    /// At most 2048 px on the long side (upload size, provider limits).
    func scaledForUpload() -> UIImage {
        let maxSide: CGFloat = 2_048
        let s = max(size.width, size.height)
        guard s > maxSide else { return self }
        let f = maxSide / s
        let target = CGSize(width: size.width * f, height: size.height * f)
        return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
