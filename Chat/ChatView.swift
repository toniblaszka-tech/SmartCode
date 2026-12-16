import SwiftUI
import SwiftData
import SmartCodeKit

struct ChatView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    let threadID: UUID?
    let toggleSidebar: () -> Void
    @State private var vm: ChatViewModel?
    @State private var showModelPicker = false
    @State private var editing: StoredMessage?
    @State private var editText = ""

    var body: some View {
        Group {
            if let vm {
                content(vm)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if vm == nil { vm = ChatViewModel(app: app, context: context, threadID: threadID) }
        }
    }

    @ViewBuilder
    private func content(_ vm: ChatViewModel) -> some View {
        @Bindable var vm = vm
        VStack(spacing: 0) {
            if vm.messages.isEmpty {
                EmptyChatView(hasConnection: app.hasAnyConnection) { suggestion in
                    vm.input = suggestion
                } openSettings: {
                    app.showSettings = true
                }
            } else {
                messageList(vm)
            }
            if let error = vm.errorMessage {
                ErrorBanner(message: error, retry: vm.messages.last?.role == .user ? { vm.errorMessage = nil; vm.regenerate() } : nil)
                    .padding(.horizontal)
                    .padding(.bottom, DS.Spacing.s)
            }
            if let suggestion = vm.modeSuggestion {
                ModeSuggestionView(mode: suggestion.mode, reason: suggestion.reason) {
                    vm.setSelection(suggestion.mode.selection)
                    vm.modeSuggestion = nil
                } dismiss: { vm.modeSuggestion = nil }
                .padding(.horizontal)
                .padding(.bottom, DS.Spacing.s)
            }
            ComposerView(vm: vm, showModelPicker: $showModelPicker)
        }
        .animation(.smooth(duration: 0.35), value: vm.messages.isEmpty)
        .animation(.smooth(duration: 0.25), value: vm.errorMessage)
        .frame(maxWidth: .infinity)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: toggleSidebar) { Image(systemName: "line.3.horizontal") }
                    .accessibilityLabel(String(localized: "Sidebar"))
                    .accessibilityIdentifier("sidebarButton")
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text("SmartCode").font(.headline)
                    if let model = vm.activeModelName {
                        Text(model).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    app.openThread(nil)
                    app.sidebarDestination = .chats
                    Haptics.tap()
                } label: { Image(systemName: "square.and.pencil") }
                .accessibilityLabel(String(localized: "New chat"))
                .accessibilityIdentifier("newChatButton")
            }
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerSheet(selection: vm.selection) { vm.setSelection($0) }
                .presentationDetents([.medium, .large])
        }
        .alert(String(localized: "Send chat to another provider?"),
               isPresented: Binding(get: { vm.providerSwitchRequest != nil }, set: { if !$0 { vm.providerSwitchRequest = nil } }),
               presenting: vm.providerSwitchRequest) { request in
            Button(String(localized: "Continue")) { vm.approveProviderSwitch(request) }
            Button(String(localized: "Cancel"), role: .cancel) { vm.providerSwitchRequest = nil }
        } message: { request in
            Text(String(localized: "This conversation will be sent to \(request.model.provider.displayName) (\(request.model.displayName)) to continue it."))
        }
        .alert(String(localized: "Edit message"), isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField(String(localized: "Message"), text: $editText, axis: .vertical)
            Button(String(localized: "Save & regenerate")) {
                if let editing { vm.edit(editing, newText: editText) }
                editing = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) { editing = nil }
        } message: {
            Text("Later messages in this chat will be replaced.")
        }
    }

    private func messageList(_ vm: ChatViewModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Spacing.xl) {
                    ForEach(vm.messages) { message in
                        MessageView(message: message,
                                    isLast: message.id == vm.messages.last?.id,
                                    showRouting: app.settings.data.showRoutingExplanation,
                                    onRegenerate: { vm.regenerate() },
                                    onEdit: { editText = message.text; editing = message },
                                    onBranch: {
                                        if let id = vm.branch(from: message) { app.openThread(id) }
                                    },
                                    onRemember: { vm.remember(message.text) },
                                    liveStatus: vm.isGenerating && message.id == vm.messages.last?.id ? vm.statusText : nil)
                        .id(message.id)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                removal: .opacity))
                    }
                    if vm.isGenerating && !vm.agentProgress.isEmpty {
                        AgentProgressView(lines: vm.agentProgress)
                    }
                    if vm.isGenerating, vm.messages.last?.role == .user, vm.agentProgress.isEmpty {
                        HStack(spacing: DS.Spacing.s) {
                            TypingIndicator()
                            if let status = vm.statusText { Text(status).font(.footnote).foregroundStyle(.secondary) }
                        }
                            .padding(.leading, DS.Spacing.xs)
                            .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                            .id("typing")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, DS.Spacing.l)
                .padding(.vertical, DS.Spacing.l)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: vm.messages.count)
                .animation(.easeInOut(duration: 0.2), value: vm.isGenerating)
                .frame(maxWidth: DS.maxReadableWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: vm.messages.last?.text) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: vm.messages.count) { _, _ in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: vm.isGenerating) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }
}

extension ExecutionMode {
    var selection: ModelSelection {
        switch self {
        case .chat: return .auto
        case .agent: return .agent
        case .multiAgent: return .multiAgent
        case .work: return .work
        }
    }

    var title: String {
        switch self {
        case .chat: return "Chat"
        case .agent: return "Agent"
        case .multiAgent: return "Multi-Agent"
        case .work: return "Work"
        }
    }
}

struct EmptyChatView: View {
    @Environment(AppState.self) private var app
    let hasConnection: Bool
    let onSuggestion: (String) -> Void
    let openSettings: () -> Void

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = app.settings.data.profileName
        let base: String
        switch hour {
        case 5..<12: base = String(localized: "Good morning")
        case 12..<18: base = String(localized: "Good afternoon")
        default: base = String(localized: "Good evening")
        }
        return name.isEmpty ? base : "\(base), \(name)"
    }

    private let suggestions = [
        String(localized: "Explain this code step by step"),
        String(localized: "Plan a small iOS app"),
        String(localized: "Summarise a PDF for me"),
    ]

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            Spacer()
            SmartCodeLogo(size: 56)
            Text(greeting).font(.title2.weight(.semibold))
            if hasConnection {
                VStack(spacing: DS.Spacing.s) {
                    ForEach(suggestions, id: \.self) { s in
                        Button { onSuggestion(s) } label: {
                            Text(s).font(.subheadline).foregroundStyle(.secondary)
                                .padding(.horizontal, DS.Spacing.l).padding(.vertical, DS.Spacing.s)
                                .glassSurface(cornerRadius: 18)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, DS.Spacing.s)
            } else {
                VStack(spacing: DS.Spacing.s) {
                    Text("Connect an AI account to start.").foregroundStyle(.secondary)
                    Button(String(localized: "Open Settings"), action: openSettings)
                        .buttonStyle(.bordered)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

struct ModeSuggestionView: View {
    let mode: ExecutionMode
    let reason: String
    let accept: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            Image(systemName: "sparkles").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Suggestion: \(mode.title)")).font(.subheadline.weight(.semibold))
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(String(localized: "Use"), action: accept).font(.subheadline.weight(.semibold))
            Button(action: dismiss) { Image(systemName: "xmark").font(.caption) }
                .accessibilityLabel(String(localized: "Dismiss"))
        }
        .padding(DS.Spacing.m)
        .glassSurface(cornerRadius: DS.Radius.card)
    }
}

struct AgentProgressView: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote.monospaced()).foregroundStyle(.secondary)
            }
            ProgressView().padding(.top, DS.Spacing.xs)
        }
        .padding(DS.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }
}
