import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import SmartCodeKit

struct ComposerView: View {
    @Bindable var vm: ChatViewModel
    @Binding var showModelPicker: Bool
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var showCamera = false
    @State private var speech = SpeechRecognizer()
    @State private var showVoiceMode = false
    @FocusState private var focused: Bool
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            if !vm.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(vm.pendingAttachments) { a in
                            HStack(spacing: 4) {
                                Image(systemName: a.part.isImage ? "photo" : "doc")
                                Text(a.name).lineLimit(1)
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

            // One clean row like ChatGPT: [+] text … [mic] [send / voice]
            HStack(alignment: .bottom, spacing: DS.Spacing.s) {
                Menu {
                    Button { showPhotoPicker = true } label: { Label(String(localized: "Photos"), systemImage: "photo.on.rectangle") }
                    Button { showCamera = true } label: { Label(String(localized: "Camera"), systemImage: "camera") }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button { showFileImporter = true } label: { Label(String(localized: "Files"), systemImage: "folder") }
                    Divider()
                    Button { vm.setSelection(vm.selection == .deepResearch ? .auto : .deepResearch) } label: {
                        Label("Deep Research", systemImage: vm.selection == .deepResearch ? "checkmark" : "globe.europe.africa")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(String(localized: "Add attachment"))

                VStack(alignment: .leading, spacing: 2) {
                    if vm.selection == .deepResearch {
                        Label("Deep Research", systemImage: "globe.europe.africa")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.blue)
                    }
                    TextField(String(localized: "Ask anything"), text: $vm.input, axis: .vertical)
                        .lineLimit(1...8)
                        .focused($focused)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("composerField")
                }

                if vm.input.isEmpty && !vm.isGenerating {
                    Button {
                        Task { await speech.toggle { vm.input = $0 } }
                    } label: {
                        Image(systemName: speech.isRecording ? "waveform" : "mic")
                            .font(.system(size: 17, weight: .medium))
                            .symbolEffect(.variableColor.iterative, isActive: speech.isRecording)
                            .frame(width: 36, height: 36)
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
            .animation(.snappy(duration: 0.2), value: vm.input.isEmpty)
            .animation(.snappy(duration: 0.2), value: vm.input.hasPrefix("/"))
            if let speechError = speech.errorMessage {
                Text(speechError).font(.caption).foregroundStyle(.secondary).padding(.horizontal, DS.Spacing.s)
            }
        }
        .padding(.horizontal, DS.Spacing.s)
        .padding(.vertical, DS.Spacing.s)
        .glassSurface(cornerRadius: DS.Radius.field)
        .padding(.horizontal, DS.Spacing.m)
        .padding(.bottom, DS.Spacing.s)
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
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.pdf, .plainText, .sourceCode, .json, .commaSeparatedText, .text],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach(vm.addFile(url:)) }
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
    private var fill: Color { scheme == .dark ? .white : .black }
    private var glyph: Color { scheme == .dark ? .black : .white }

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
                .font(.system(size: isGenerating ? 13 : 16, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(active || showsVoice ? glyph : Color.secondary)
                .frame(width: 36, height: 36)
                .background(Circle().fill(active || showsVoice ? fill : Color.secondary.opacity(0.18)))
                .scaleEffect(active || showsVoice ? 1 : 0.9)
                .compositingGroup()
        }
        .buttonStyle(.plain)
        .disabled(!active && !showsVoice)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: active)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isGenerating)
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
