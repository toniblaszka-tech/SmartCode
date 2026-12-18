import SwiftUI
import SmartCodeKit

/// 3D Studio start page (Developer Tools): all scenes on this iPhone, new empty scene, import.
struct Studio3DLibraryView: View {
    @Environment(\.appTheme) private var theme
    @State private var scenes: [Scene3DStore.Meta] = []
    @State private var open: Scene3DCardView.StudioPresentation?
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        List {
            SCSection {
                Button { newScene() } label: { Label(String(localized: "New empty scene"), systemImage: "plus") }
                Button { importing = true } label: { Label(String(localized: "Import 3D file"), systemImage: "square.and.arrow.down") }
                    .accessibilityIdentifier("import3DButton")
            } footer: {
                Text(String(localized: "Import GLB, glTF, OBJ (+MTL, textures), STL, USDZ, USD or PLY. FBX is not supported on iOS; BLEND needs Blender on a server."))
            }
            SCSection(String(localized: "Scenes")) {
                if scenes.isEmpty {
                    Text(String(localized: "No scenes yet. Ask the AI in a chat, e.g. \"Create a modern family house\".")).foregroundStyle(theme.textSecondary)
                }
                ForEach(scenes, id: \.id) { s in
                    Button { open = .init(sceneID: s.id, viewer: false) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).foregroundStyle(.primary)
                            Text(String(localized: "\(s.versions.count) versions") + " · " + s.updated.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(theme.textSecondary)
                        }
                    }
                }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(theme.textSecondary) }
        }
        .scScreen()
        .navigationTitle(String(localized: "3D Studio"))
        .onAppear { scenes = Scene3DStore.shared.allScenes() }
        .fullScreenCover(item: $open, onDismiss: { scenes = Scene3DStore.shared.allScenes() }) { p in Studio3DView(sceneID: p.sceneID, viewerMode: p.viewer) }
        .fileImporter(isPresented: $importing, allowedContentTypes: Scene3DFiles.importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                do {
                    let r = try Scene3DFiles.importFiles(urls)
                    message = r.warnings.isEmpty ? nil : r.warnings.joined(separator: "\n")
                    scenes = Scene3DStore.shared.allScenes()
                    open = .init(sceneID: r.id, viewer: false)
                    Haptics.success()
                } catch {
                    message = error.localizedDescription
                    Haptics.warning()
                }
            case .failure(let e):
                message = e.localizedDescription
            }
        }
    }

    private func newScene() {
        let id = "scene-" + String(Int(Date().timeIntervalSince1970), radix: 36)
        var doc = Scene3DDocument(id: id, title: String(localized: "New scene"))
        doc.lights = Scene3DParser.defaultLights()
        doc.objects = [Scene3DObject(id: "cube", name: String(localized: "Box"), type: .box, position: [0, 0.5, 0], color: "#B9C2CC", roughness: 0.45)]
        Scene3DStore.shared.save(doc, source: .user, note: String(localized: "New scene"))
        scenes = Scene3DStore.shared.allScenes()
        open = .init(sceneID: id, viewer: false)
    }
}

/// Settings › 3D Studio: detail level and the optional paid 3D services (own keys, explicit consent).
struct Studio3DSettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var keyInput: [Scene3DProviderKind: String] = [:]
    @State private var hasKey: [Scene3DProviderKind: Bool] = [:]

    var body: some View {
        List {
            SCSection {
                Picker(String(localized: "Detail of curved shapes"), selection: Binding(
                    get: { Scene3DQuality(rawValue: app.settings.data.scene3DQuality ?? "") ?? .medium },
                    set: { app.settings.data.scene3DQuality = $0.rawValue })) {
                    ForEach(Scene3DQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text(String(localized: "Simple and procedural models (houses, cars, data centers, cities …) are built on the iPhone for free. Lower detail saves battery on large scenes."))
            }
            ForEach(Scene3DProviderKind.allCases) { p in
                SCSection {
                    if hasKey[p] == true {
                        HStack {
                            Label(String(localized: "API key saved in the Keychain"), systemImage: "key.fill")
                            Spacer()
                            Button(String(localized: "Remove"), role: .destructive) { Task { try? await app.credentials.delete(p.keychainKey); await load() } }
                        }
                    } else {
                        SecureField(String(localized: "API key"), text: Binding(get: { keyInput[p] ?? "" }, set: { keyInput[p] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button(String(localized: "Save key")) {
                            let key = (keyInput[p] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            Task { try? await app.credentials.writeString(key, for: p.keychainKey); keyInput[p] = ""; await load() }
                        }
                        .disabled((keyInput[p] ?? "").trimmingCharacters(in: .whitespaces).count < 8)
                    }
                    Toggle(String(localized: "Generations may use my key (paid)"), isOn: Binding(
                        get: { app.settings.data.scene3DPaidApproved?.contains(p.rawValue) ?? false },
                        set: { on in
                            var list = Set(app.settings.data.scene3DPaidApproved ?? [])
                            if on { list.insert(p.rawValue) } else { list.remove(p.rawValue) }
                            app.settings.data.scene3DPaidApproved = Array(list).sorted()
                        }))
                    Link(String(localized: "Get a key from \(p.title)"), destination: p.signupURL)
                } header: {
                    Text(p.title)
                } footer: {
                    Text(p.costNote + " " + String(localized: "Each generation is started only when you tap \"Generate (paid)\" in the chat."))
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "3D Studio"))
        .task { await load() }
    }

    private func load() async {
        for p in Scene3DProviderKind.allCases {
            let key = try? await app.credentials.readString(p.keychainKey)
            hasKey[p] = !(key ?? "").isEmpty
        }
    }
}
