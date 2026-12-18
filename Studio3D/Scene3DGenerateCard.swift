import SwiftUI
import PhotosUI
import SmartCodeKit

/// A 3D generation request in the chat: choose the method (Auto, Blender AI, Meshy, Tripo) and – for
/// Blender AI – the model that controls Blender. Nothing runs before the user taps start; the card then
/// shows only real progress (model output, Blender's own phases, provider status).
struct Scene3DGenerateCard: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppState.self) private var app
    let block: Scene3DBlock
    let request: Scene3DExternalRequest
    let key: String
    @State private var method: Scene3DMethod = .auto
    @State private var modelID: String?
    @State private var quality = "standard"
    @State private var starting = false
    @State private var error: String?
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var studio: Scene3DCardView.StudioPresentation?
    @State private var exports = Scene3DExportState()
    private var blender: BlenderJobs { BlenderJobs.shared }
    private var external: Scene3DJobs { Scene3DJobs.shared }

    private var availability: Scene3DMethodRouter.Availability {
        let approved = app.settings.data.scene3DPaidApproved ?? []
        return .init(blender: app.worker.supportsBlender, meshy: approved.contains("meshy"), tripo: approved.contains("tripo"))
    }

    private var recommendation: Scene3DMethodRouter.Choice { Scene3DMethodRouter.choose(request.prompt, available: availability) }

    /// The method that will actually run.
    private var effective: Scene3DMethod? {
        if request.edit { return .blender }
        return method == .auto ? recommendation.method : method
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(block.title ?? String(localized: "3D model"), systemImage: request.edit ? "wand.and.stars" : "cube.transparent.fill")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                if request.edit { Text(String(localized: "Change")).font(.caption.weight(.semibold)).foregroundStyle(theme.textSecondary) }
            }
            Text(request.prompt).font(.callout).foregroundStyle(theme.textSecondary).lineLimit(5)
            if let job = blender.job(key) {
                BlenderJobView(job: job, studio: $studio, exports: exports)
            } else if let job = external.job(block.id) {
                externalJobView(job)
            } else {
                setup
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red) }
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear {
            method = request.method
            modelID = app.settings.data.blenderModelID
            quality = app.settings.data.blenderQuality ?? "standard"
        }
        .onChange(of: photo) { _, item in
            Task { if let data = try? await item?.loadTransferable(type: Data.self) { image = UIImage(data: data) } }
        }
        .fullScreenCover(item: $studio) { p in Studio3DView(sceneID: p.sceneID, viewerMode: p.viewer) }
        .sheet(item: Binding(get: { exports.shareURL }, set: { exports.shareURL = $0 })) { f in ActivityShareSheet(items: [f.url]) }
        .task {
            blender.app = app
            external.app = app
            blender.resumeAll()
            external.resumeAll()
        }
    }

    // MARK: Setup (before anything runs)

    @ViewBuilder
    private var setup: some View {
        if !request.edit {
            Picker(String(localized: "Method"), selection: $method) {
                ForEach(Scene3DMethod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("scene3dMethodPicker")
            if method == .auto {
                Label(recommendation.method.map { m in String(localized: "Auto picks \(m.title)") } ?? String(localized: "Auto"), systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                Text(recommendation.reason).font(.caption).foregroundStyle(theme.textSecondary)
            }
        }
        switch effective {
        case .blender?:
            blenderSetup
        case .meshy?, .tripo?:
            paidSetup(effective?.provider ?? .meshy)
        default:
            Text(recommendation.reason).font(.caption).foregroundStyle(.orange)
        }
    }

    private var blenderSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = app.worker.health?.blender, status.available {
                let version = status.version ?? ""
                let host = app.worker.baseURL?.host ?? "Worker Server"
                Label(String(localized: "Blender \(version) on \(host)"), systemImage: "checkmark.seal")
                    .font(.caption).foregroundStyle(theme.textSecondary)
            } else {
                Label(String(localized: "No Blender worker connected (Settings › Worker Server)."), systemImage: "xmark.octagon")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Text(String(localized: "Model")).font(.footnote)
                Spacer()
                Menu {
                    Button { modelID = nil } label: { Label(String(localized: "Auto"), systemImage: modelID == nil ? "checkmark" : "sparkles") }
                    ForEach(blender.scriptModels, id: \.id) { m in
                        Button { modelID = m.id } label: {
                            Label("\(m.displayName) · \(m.provider.displayName)" + (m.accessMode == .api ? " (API)" : ""), systemImage: modelID == m.id ? "checkmark" : "cpu")
                        }
                    }
                } label: {
                    Text(blender.scriptModels.first { $0.id == modelID }?.displayName ?? String(localized: "Auto")).font(.footnote.weight(.semibold))
                }
                .accessibilityIdentifier("blenderModelPicker")
            }
            Picker(String(localized: "Quality"), selection: $quality) {
                Text(String(localized: "Draft")).tag("draft")
                Text(String(localized: "Standard")).tag("standard")
                Text(String(localized: "High")).tag("high")
            }
            .pickerStyle(.segmented)
            Text(costText).font(.caption).foregroundStyle(theme.textSecondary)
            HStack {
                Spacer()
                Button { startBlender() } label: {
                    if starting { ProgressView() } else {
                        Text(request.edit ? String(localized: "Run change in Blender") : String(localized: "Create with Blender")).fontWeight(.semibold)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(starting || !app.worker.supportsBlender)
                .accessibilityIdentifier("startBlenderButton")
            }
        }
    }

    /// Honest cost line: subscription vs. API key (estimate) vs. server time.
    private var costText: String {
        let model = blender.scriptModels.first { $0.id == modelID }
        var parts: [String] = []
        if let model {
            if let range = blender.estimatedCost(model: model, edit: request.edit) {
                parts.append(String(format: String(localized: "AI calls with your API key: about $%.3f – $%.3f (up to 3 attempts)"), range.lowerBound, range.upperBound))
            } else {
                let provider = model.provider.displayName
                parts.append(String(localized: "AI calls through your \(provider) subscription (no extra cost per call)"))
            }
        } else {
            parts.append(String(localized: "Auto chooses among the models you allowed; API models are billed per call"))
        }
        parts.append(String(localized: "Blender itself is free; it uses computing time on your server."))
        return parts.joined(separator: ". ")
    }

    private func paidSetup(_ provider: Scene3DProviderKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(provider.costNote).font(.caption).foregroundStyle(theme.textSecondary)
            if app.settings.data.scene3DPaidApproved?.contains(provider.rawValue) != true {
                Label(String(localized: "Allow \(provider.title) and add your key in Settings › 3D Studio."), systemImage: "lock")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(image == nil ? String(localized: "Use a photo (image to 3D)") : String(localized: "Photo selected"), systemImage: "photo").font(.footnote)
                }
                Spacer()
                Button { startPaid(provider) } label: {
                    if starting { ProgressView() } else { Text(String(localized: "Generate (paid)")).fontWeight(.semibold) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(starting || app.settings.data.scene3DPaidApproved?.contains(provider.rawValue) != true)
            }
        }
    }

    private func startBlender() {
        starting = true
        error = nil
        Task {
            defer { starting = false }
            do {
                blender.app = app
                try await blender.start(key: key, sceneID: block.id, title: block.title ?? String(request.prompt.prefix(60)), prompt: request.prompt,
                                        edit: request.edit, modelID: modelID, quality: quality, threadID: app.selectedThreadID)
                Haptics.success()
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
        }
    }

    private func startPaid(_ provider: Scene3DProviderKind) {
        starting = true
        error = nil
        Task {
            defer { starting = false }
            do {
                external.app = app
                try await external.start(provider: provider, prompt: request.prompt, image: image, sceneID: block.id,
                                         title: block.title ?? request.prompt, threadID: app.selectedThreadID)
                Haptics.success()
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
        }
    }

    // MARK: Meshy / Tripo progress

    @ViewBuilder
    private func externalJobView(_ job: Scene3DJobs.Job) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch job.state {
            case .pending, .running:
                ProgressView(value: Double(job.progress), total: 100)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let seconds = Int(Date().timeIntervalSince(job.startedAt))
                    Text("\(job.provider.title): \(job.rawStatus.lowercased()) · \(job.progress) % · \(seconds) s")
                        .font(.caption.monospacedDigit()).foregroundStyle(theme.textSecondary)
                }
                let providerTitle = job.provider.title
                Text(String(localized: "Runs on \(providerTitle)'s servers and continues while SmartCode is closed."))
                    .font(.caption2).foregroundStyle(theme.textTertiary)
                if let e = job.error { Text(e).font(.caption2).foregroundStyle(.orange) }
            case .succeeded:
                let providerTitle = job.provider.title
                let seconds = Int((job.finishedAt ?? Date()).timeIntervalSince(job.startedAt))
                ResultPreview(sceneID: job.sceneID, caption: String(localized: "Generated by \(providerTitle) in \(seconds) s"),
                              studio: $studio, exports: exports)
            case .failed:
                Label(job.error ?? String(localized: "Generation failed"), systemImage: "xmark.octagon").font(.footnote).foregroundStyle(.red)
            }
        }
    }
}

/// Live state of a Blender AI run: every step with its real time, the script, attempts and the result.
struct BlenderJobView: View {
    @Environment(\.appTheme) private var theme
    let job: BlenderJobs.Job
    @Binding var studio: Scene3DCardView.StudioPresentation?
    let exports: Scene3DExportState
    @State private var showScript = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "cube.transparent").foregroundStyle(theme.textSecondary)
                let attempt = job.attempt
                Text("Blender AI · \(job.modelName)" + (attempt > 1 ? " · " + String(localized: "attempt \(attempt)") : ""))
                    .font(.caption.weight(.semibold))
                Spacer()
                if job.phase.isActive {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text("\(Int(Date().timeIntervalSince(job.startedAt))) s").font(.caption.monospacedDigit()).foregroundStyle(theme.textTertiary)
                    }
                }
            }
            if job.phase.isActive {
                if let p = job.progress, job.phase == .running {
                    ProgressView(value: p)
                } else {
                    ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(currentLine).font(.caption).foregroundStyle(theme.textSecondary)
            }
            if !job.plan.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(job.plan, id: \.self) { Text("• " + $0).font(.caption2).foregroundStyle(theme.textSecondary) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(job.steps.suffix(12)) { s in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: s.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 10)).foregroundStyle(s.failed ? Color.orange : Color.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).font(.caption2.weight(.medium))
                            if let d = s.detail { Text(d).font(.caption2).foregroundStyle(theme.textTertiary).lineLimit(3) }
                        }
                        Spacer()
                        Text(s.date.formatted(date: .omitted, time: .standard)).font(.system(size: 9).monospacedDigit()).foregroundStyle(theme.textTertiary)
                    }
                }
            }
            switch job.phase {
            case .succeeded:
                let seconds = Int((job.finishedAt ?? Date()).timeIntervalSince(job.startedAt))
                ResultPreview(sceneID: job.sceneID, caption: "Blender \(job.blenderVersion ?? "") · \(seconds) s"
                              + (job.costUSD > 0 ? String(format: " · $%.3f", job.costUSD) : "") + " · \(job.tokens) Tokens",
                              studio: $studio, exports: exports)
            case .failed:
                Label(job.error ?? String(localized: "Failed"), systemImage: "xmark.octagon").font(.footnote).foregroundStyle(.red)
            case .interrupted:
                HStack {
                    Text(job.error ?? String(localized: "Interrupted")).font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button(String(localized: "Continue")) { BlenderJobs.shared.continueInterrupted(job.id) }.font(.footnote.weight(.semibold))
                }
            default:
                EmptyView()
            }
            HStack {
                if job.script != nil { Button(showScript ? String(localized: "Hide script") : String(localized: "Show script")) { showScript.toggle() }.font(.caption) }
                Spacer()
                if job.phase.isActive { Button(String(localized: "Cancel"), role: .destructive) { BlenderJobs.shared.cancel(job.id) }.font(.caption) }
            }
            if showScript, let script = job.script { CodeBlockView(language: "python", code: script) }
        }
    }

    private var currentLine: String {
        switch job.phase {
        case .writing:
            let name = job.modelName
            let lines = job.scriptLines
            return lines > 0 ? String(localized: "\(name) writes the script · \(lines) lines so far") : String(localized: "\(name) plans the scene …")
        case .submitting: return String(localized: "Sending to Blender …")
        case .running: return [job.workerPhase.map(BlenderJobs.title), job.workerDetail].compactMap { $0 }.joined(separator: " · ")
        case .importing: return String(localized: "Loading the model into SmartCode …")
        default: return ""
        }
    }
}

/// The generated model: interactive viewer, Studio, downloads (incl. the original .blend).
struct ResultPreview: View {
    @Environment(\.appTheme) private var theme
    let sceneID: String
    let caption: String
    @Binding var studio: Scene3DCardView.StudioPresentation?
    let exports: Scene3DExportState

    @State private var model: Studio3DModel?

    var body: some View {
        Group {
            if let model {
                VStack(alignment: .leading, spacing: 8) {
                    Scene3DViewport(model: model, editing: false)
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityIdentifier("blenderResultViewport")
                    HStack(spacing: 14) {
                        Text(caption).font(.caption).foregroundStyle(theme.textSecondary).lineLimit(2)
                        Spacer()
                        Button { studio = .init(sceneID: sceneID, viewer: true) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                            .accessibilityLabel(String(localized: "Full screen"))
                        Button { studio = .init(sceneID: sceneID, viewer: false) } label: { Image(systemName: "slider.horizontal.3") }
                            .accessibilityLabel(String(localized: "Open in 3D Studio"))
                        Scene3DExportMenu(doc: model.doc, mode: .realistic, state: exports)
                    }
                }
            }
        }
        .task(id: Scene3DStore.shared.latestVersion(sceneID)) {
            guard let doc = Scene3DStore.shared.latest(sceneID) else { return }
            model = Studio3DModel(document: doc, version: Scene3DStore.shared.latestVersion(sceneID), readOnly: true)
        }
    }
}
