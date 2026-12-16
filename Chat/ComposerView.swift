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
    @FocusState private var focused: Bool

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
            }

            TextField(String(localized: "Message SmartCode"), text: $vm.input, axis: .vertical)
                .lineLimit(1...8)
                .focused($focused)
                .submitLabel(.return)
                .accessibilityIdentifier("composerField")

            HStack(spacing: DS.Spacing.m) {
                Menu {
                    Button { showPhotoPicker = true } label: { Label(String(localized: "Photos"), systemImage: "photo.on.rectangle") }
                    Button { showCamera = true } label: { Label(String(localized: "Camera"), systemImage: "camera") }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button { showFileImporter = true } label: { Label(String(localized: "Files"), systemImage: "folder") }
                } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 32, height: 32)
                }
                .accessibilityLabel(String(localized: "Add attachment"))

                Button { showModelPicker = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: vm.selection.icon)
                        Text(vm.selectionTitle).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("modelPickerButton")

                Spacer()

                Button {
                    Task { await speech.toggle { vm.input = $0 } }
                } label: {
                    Image(systemName: speech.isRecording ? "waveform.circle.fill" : "mic")
                        .font(.body.weight(.medium))
                        .symbolEffect(.pulse, isActive: speech.isRecording)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(String(localized: "Dictate"))

                if vm.isGenerating {
                    Button { vm.stop(); Haptics.tap() } label: {
                        Image(systemName: "stop.fill").font(.caption.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(Color.primary, in: Circle())
                            .foregroundStyle(Color(uiColor: .systemBackground))
                    }
                    .accessibilityLabel(String(localized: "Stop"))
                    .accessibilityIdentifier("stopButton")
                } else {
                    Button { speech.stop(); vm.send() } label: {
                        Image(systemName: "arrow.up").font(.body.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(vm.canSend ? Color.primary : Color.secondary.opacity(0.3), in: Circle())
                            .foregroundStyle(Color(uiColor: .systemBackground))
                    }
                    .disabled(!vm.canSend)
                    .accessibilityLabel(String(localized: "Send"))
                    .accessibilityIdentifier("sendButton")
                }
            }
            .foregroundStyle(.primary)
            if let speechError = speech.errorMessage {
                Text(speechError).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DS.Spacing.l)
        .padding(.vertical, DS.Spacing.m)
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
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let jpeg = image.downscaled(maxDimension: 2048).jpegData(compressionQuality: 0.85) { vm.addImage(jpeg) }
            }
            .ignoresSafeArea()
        }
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
