import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import SmartCodeKit

struct ComposerView: View {
    @Environment(\.appTheme) private var theme
    @Bindable var vm: ChatViewModel
    @Binding var showModelPicker: Bool
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    /// The same file picker serves attachments and project imports (SwiftUI allows one per view).
    @State private var importsIntoProject = false
    @State private var showCamera = false
    @State private var speech = SpeechRecognizer()
    @State private var showVoiceMode = false
    @FocusState private var focused: Bool
    @Environment(AppState.self) private var app
    @State private var showConnectors = false

    private var effortBinding: Binding<String> {
        Binding(get: { app.settings.data.reasoningEffortRaw ?? "auto" },
                set: { app.settings.data.reasoningEffortRaw = $0 == "auto" ? nil : $0; Haptics.tap() })
    }

    /// DeepSearch depth (page numbers are upper limits, not targets).
    @ViewBuilder
    private var researchModePicker: some View {
        ForEach(ResearchMode.allCases) { mode in
            Button {
                app.settings.data.researchMode = mode
                if vm.selection != .deepResearch { vm.setSelection(.deepResearch) }
                Haptics.tap()
            } label: {
                Label(mode == .auto ? String(localized: "Auto (by question)") : String(localized: "\(mode.title) · up to \(mode.pageCap) pages"),
                      systemImage: app.settings.data.researchMode == mode ? "checkmark" : mode.icon)
            }
        }
    }

    @ViewBuilder private var effortPicker: some View {
        Picker(String(localized: "Thinking"), selection: effortBinding) {
            Label("Auto", systemImage: "sparkles").tag("auto")
            ForEach(ReasoningEffort.allCases, id: \.rawValue) { e in
                Label(e.title, systemImage: e.icon).tag(e.rawValue)
            }
        }
    }

    @ViewBuilder private var connectorToggles: some View {
        ForEach(app.connectors.connected) { c in
            Toggle(isOn: Binding(get: { c.enabled }, set: { v in app.connectors.update(c.id) { $0.enabled = v } })) {
                Label(c.name, systemImage: c.icon)
            }
        }
        Button { showConnectors = true } label: {
            Label(String(localized: "Manage connectors…"), systemImage: "point.3.connected.trianglepath.dotted")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            if !vm.pendingAttachments.isEmpty || !vm.analysingFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Array(vm.analysingFiles.enumerated()), id: \.offset) { _, name in
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(name).lineLimit(1)
                                    Text(String(localized: "Analysing…")).foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                        ForEach(vm.pendingAttachments) { a in
                            HStack(spacing: 6) {
                                if case .image(let data, _) = a.part, let ui = UIImage(data: data) {
                                    Image(uiImage: ui)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 30, height: 30)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                } else {
                                    Image(systemName: a.symbol ?? (a.name.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "doc"))
                                }
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(a.name).lineLimit(1)
                                    if let detail = a.detail {
                                        Text(detail).lineLimit(1).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: 220, alignment: .leading)
                                Button { vm.pendingAttachments.removeAll { $0.id == a.id } } label: { Image(systemName: "xmark.circle.fill") }
                                    .accessibilityLabel(String(localized: "Remove attachment"))
                            }
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, DS.Spacing.s)
            }

            if let warning = vm.attachmentWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, DS.Spacing.s)
                    .accessibilityIdentifier("attachmentWarning")
            }

            // Slash commands from plugins: type "/" to see them.
            let suggestions = app.plugins.suggestions(for: vm.input)
            if !suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(suggestions) { p in
                        Button {
                            vm.input = "/\(p.command ?? "") "
                            Haptics.tap()
                        } label: {
                            HStack(spacing: DS.Spacing.m) {
                                Image(systemName: p.icon).frame(width: 22)
                                Text("/\(p.command ?? "")").font(.body.monospaced().weight(.medium))
                                Text(p.summary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, DS.Spacing.m)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Status chips (project, error help, Deep Research, effort, connectors) – quiet, above the field.
                let effort = app.settings.data.reasoningEffortRaw.flatMap(ReasoningEffort.init(rawValue:))
                let active = app.connectors.connected.filter(\.enabled)
                let project = vm.project
                let errorDetected = vm.errorHelpNext || (vm.input.count >= 15 && ErrorDetector.looksLikeError(String(vm.input.prefix(5_000))))
                // Only what matters right now; effort and connectors show as a dot on the + button.
                if vm.selection == .deepResearch || project != nil || errorDetected {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if errorDetected {
                                Button { vm.errorHelpNext.toggle() } label: {
                                    ComposerChip(title: vm.errorHelpNext ? String(localized: "Error help")
                                                                         : String(localized: "Error detected · cause & fix"),
                                                 icon: "stethoscope", tint: .orange)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("errorHelpChip")
                            }
                            if let project {
                                Menu {
                                    Button { importsIntoProject = true; showFileImporter = true } label: {
                                        Label(String(localized: "Add project files or ZIP"), systemImage: "doc.zipper")
                                    }
                                    Button {
                                        app.sidebarDestination = .projects
                                    } label: { Label(String(localized: "Open project"), systemImage: "folder") }
                                } label: {
                                    ComposerChip(title: project.files.isEmpty ? project.name
                                                                              : String(localized: "\(project.name) · \(project.files.count) files"),
                                                 icon: "folder.fill", tint: theme.textSecondary)
                                }
                                .accessibilityIdentifier("projectChip")
                            }
                            if vm.selection == .deepResearch {
                                Menu { researchModePicker } label: {
                                    ComposerChip(title: "DeepSearch · " + app.settings.data.researchMode.title,
                                                 icon: app.settings.data.researchMode.icon, tint: theme.textSecondary)
                                }
                                .accessibilityIdentifier("researchModeChip")
                            }

                        }
                    }
                    .padding(.horizontal, 4)
                }

            // One clean row like Claude: [+] Ask SmartCode … [mic] [send / voice]
            HStack(alignment: .bottom, spacing: DS.Spacing.s) {
                Menu {
                    Button { showPhotoPicker = true } label: { Label(String(localized: "Photos"), systemImage: "photo.on.rectangle") }
                    Button { showCamera = true } label: { Label(String(localized: "Camera"), systemImage: "camera") }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button { importsIntoProject = false; showFileImporter = true } label: { Label(String(localized: "Files"), systemImage: "folder") }
                    Button { importsIntoProject = true; showFileImporter = true } label: {
                        Label(String(localized: "Add project files or ZIP"), systemImage: "doc.zipper")
                    }
                    Button {
                        vm.errorHelpNext = true
                        focused = true
                    } label: { Label(String(localized: "Error help"), systemImage: "stethoscope") }
                    Divider()
                    Menu {
                        Button {
                            AnimationManager.animate(.quick) { vm.setSelection(vm.selection == .deepResearch ? .auto : .deepResearch) }
                        } label: {
                            Label(vm.selection == .deepResearch ? String(localized: "Turn off DeepSearch") : String(localized: "Turn on DeepSearch"),
                                  systemImage: vm.selection == .deepResearch ? "xmark" : "globe.europe.africa")
                        }
                        Divider()
                        researchModePicker
                    } label: {
                        Label("DeepSearch", systemImage: vm.selection == .deepResearch ? "checkmark" : "globe.europe.africa")
                    }
                    .accessibilityIdentifier("deepSearchMenu")
                    Menu {
                        effortPicker
                    } label: {
                        Label(String(localized: "Thinking effort"), systemImage: "brain")
                    }
                    Menu {
                        connectorToggles
                    } label: {
                        Label(String(localized: "Connectors"), systemImage: "point.3.connected.trianglepath.dotted")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(theme.surfaceRaised))
                        .overlay(alignment: .topTrailing) {
                            // Thinking effort or connectors are active (details in the + menu).
                            if effort != nil || !active.isEmpty {
                                Circle().fill(theme.accent).frame(width: 7, height: 7)
                                    .accessibilityLabel(String(localized: "Options active"))
                            }
                        }
                }
                .accessibilityLabel(String(localized: "Add attachment"))
                .accessibilityIdentifier("composerPlus")

                TextField(vm.errorHelpNext ? String(localized: "Paste the error message (and the code)…") : String(localized: "Ask SmartCode"),
                          text: $vm.input, axis: .vertical)
                    .font(DS.Typo.input)
                    .lineLimit(1...8)
                    // Grows smoothly line by line (value changes only at line breaks, so typing stays instant).
                    .motion(.resize, value: min(8, vm.input.reduce(1) { $1 == "\n" ? $0 + 1 : $0 } + vm.input.count / 34))
                    .focused($focused)
                    .padding(.vertical, 6)
                    .padding(.leading, 2)
                    .accessibilityIdentifier("composerField")

                if vm.input.isEmpty && !vm.isGenerating {
                    Button {
                        Task { await speech.toggle { vm.input = $0 } }
                    } label: {
                        Image(systemName: speech.isRecording ? "waveform" : "mic")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(.primary)
                            .symbolEffect(.variableColor.iterative, isActive: speech.isRecording)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(theme.surfaceRaised))
                    }
                    .accessibilityLabel(String(localized: "Dictate"))
                    .transition(.scale.combined(with: .opacity))
                }

                SendButton(isGenerating: vm.isGenerating, canSend: vm.canSend,
                           onVoiceMode: { speech.stop(); showVoiceMode = true }) {
                    if vm.isGenerating {
                        vm.stop()
                    } else {
                        speech.stop()
                        vm.send()
                    }
                    Haptics.tap()
                }
            }
            .foregroundStyle(.primary)
            .motion(.quick, value: vm.input.isEmpty)
            .motion(.quick, value: vm.input.hasPrefix("/"))
            if let speechError = speech.errorMessage {
                Text(speechError).font(.caption).foregroundStyle(.secondary).padding(.horizontal, DS.Spacing.s)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 5)
        .glassSurface(cornerRadius: 22)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(theme.hairline).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 4)
        .padding(.horizontal, DS.Spacing.m)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .motion(.resize, value: vm.pendingAttachments.count)
        // Drag and drop (iPad, iPhone with Files open side by side): any file or folder.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            files.forEach(vm.addFile(url:))
            return !files.isEmpty
        }
        .frame(maxWidth: DS.maxReadableWidth + 40)
        .frame(maxWidth: .infinity)
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 5, matching: .images)
        .onChange(of: photoItems) { _, items in
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = UIImage(data: data)?.downscaled(maxDimension: 2048).jpegData(compressionQuality: 0.85) {
                        vm.addImage(jpeg)
                    }
                }
                photoItems = []
            }
        }
        .onChange(of: vm.projectImportRequested) { _, requested in
            guard requested else { return }
            vm.projectImportRequested = false
            importsIntoProject = true
            showFileImporter = true
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: importsIntoProject ? [.zip, .item] : [.item, .folder],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            if importsIntoProject { vm.importProjectFiles(urls) } else { urls.forEach(vm.addFile(url:)) }
        }
        .sheet(isPresented: $showConnectors) {
            NavigationStack {
                ConnectorsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { showConnectors = false } }
                    }
            }
        }
        .fullScreenCover(isPresented: $showVoiceMode) {
            VoiceModeView(vm: vm)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let jpeg = image.downscaled(maxDimension: 2048).jpegData(compressionQuality: 0.85) { vm.addImage(jpeg) }
            }
            .ignoresSafeArea()
        }
    }
}

/// Send/stop button: grey while empty, turns solid (white in dark mode) as soon as there is
/// something to send, and morphs into a stop button while a response is generated.
struct SendButton: View {
    let isGenerating: Bool
    let canSend: Bool
    var onVoiceMode: (() -> Void)? = nil
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var active: Bool { isGenerating || canSend }
    /// Like ChatGPT: with an empty field the button starts voice mode.
    private var showsVoice: Bool { !active && onVoiceMode != nil }
    /// Solid white in dark mode, solid black in light mode — never tinted.
    @Environment(\.appTheme) private var theme
    /// Send/voice button from the theme (main colour, text colour, or chrome in Chromium).
    private var fill: AnyShapeStyle {
        if theme.isChrome || theme.textPrimary != nil { return theme.filledButtonStyle }
        return AnyShapeStyle(theme.primary ?? (scheme == .dark ? .white : .black))
    }
    private var glyph: Color {
        if theme.isChrome || theme.textPrimary != nil { return theme.filledButtonForeground }
        if let hex = theme.primaryHex { return AppTheme.luminance(hex) > 0.5 ? .black : .white }
        return scheme == .dark ? .black : .white
    }

    private var symbol: String {
        if isGenerating { return "stop.fill" }
        if showsVoice { return "waveform" }
        return "arrow.up"
    }

    var body: some View {
        Button {
            if showsVoice { onVoiceMode?() } else { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: isGenerating ? 12 : 15, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(active || showsVoice ? glyph : Color.secondary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(active || showsVoice ? fill : AnyShapeStyle(Color.secondary.opacity(0.18))))
                .scaleEffect(active || showsVoice ? 1 : 0.9)
                .compositingGroup()
        }
        .buttonStyle(.plain)
        .disabled(!active && !showsVoice)
        .motion(.quick, value: active)
        .motion(.quick, value: isGenerating)
        .accessibilityLabel(isGenerating ? String(localized: "Stop") : showsVoice ? String(localized: "Voice mode") : String(localized: "Send"))
        .accessibilityIdentifier(isGenerating ? "stopButton" : showsVoice ? "voiceModeButton" : "sendButton")
    }
}

extension ContentPart {
    var isImage: Bool { if case .image = self { return true } else { return false } }
}

extension ModelSelection {
    var icon: String {
        switch self {
        case .auto: return "sparkles"
        case .model: return "cpu"
        case .agent: return "person.crop.circle.badge.checkmark"
        case .multiAgent: return "person.3"
        case .work: return "hammer"
        case .deepResearch: return "globe.europe.africa"
        }
    }
}

extension UIImage {
    func downscaled(maxDimension: CGFloat) -> UIImage {
        let largest = max(size.width, size.height)
        guard largest > maxDimension else { return self }
        let scale = maxDimension / largest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: newSize).image { _ in draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}


struct ComposerChip: View {
    let title: String
    let icon: String
    let tint: Color
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(title).foregroundStyle(.primary.opacity(0.85))
        }
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.primary.opacity(0.07), in: Capsule())
    }
}

extension ReasoningEffort {
    var title: String {
        switch self {
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        case .xhigh: return String(localized: "Extra high")
        case .max: return String(localized: "Max")
        }
    }
    var icon: String {
        switch self {
        case .low: return "hare"
        case .medium: return "brain"
        case .high: return "brain.head.profile"
        case .xhigh: return "bolt"
        case .max: return "flame"
        }
    }
}
