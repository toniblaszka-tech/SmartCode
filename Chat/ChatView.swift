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
    @State private var atBottom = true
    @Query(sort: \Project.updatedAt, order: .reverse) private var projects: [Project]

    var body: some View {
        Group {
            if let vm {
                content(vm)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if vm == nil { vm = app.chatViewModel(threadID: threadID, context: context) }
        }
    }

    @ViewBuilder
    private func content(_ vm: ChatViewModel) -> some View {
        @Bindable var vm = vm
        VStack(spacing: 0) {
            if vm.messages.isEmpty {
                EmptyChatView(hasConnection: app.hasAnyConnection) { suggestion, errorHelp in
                    vm.input = suggestion
                    vm.errorHelpNext = errorHelp
                } openSettings: {
                    app.showSettings = true
                }
            } else {
                messageList(vm)
            }
            if let notice = vm.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, DS.Spacing.m)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.1), in: Capsule())
                    .padding(.bottom, DS.Spacing.s)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !NetworkMonitor.shared.isOnline {
                OfflineBanner(resumes: vm.interruptedReply != nil || vm.isGenerating)
                    .padding(.horizontal)
                    .padding(.bottom, DS.Spacing.s)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error = vm.errorMessage {
                ErrorBanner(message: error, retry: vm.messages.last?.role == .user ? { vm.errorMessage = nil; vm.regenerate() } : nil)
                    .padding(.horizontal)
                    .padding(.bottom, DS.Spacing.s)
            }
            ComposerView(vm: vm, showModelPicker: $showModelPicker)
        }
        .animation(.smooth(duration: 0.35), value: vm.messages.isEmpty)
        .animation(.smooth(duration: 0.25), value: vm.errorMessage)
        .animation(.smooth(duration: 0.3), value: NetworkMonitor.shared.isOnline)
        .onChange(of: vm.input) { _, _ in vm.saveDraft() }
        .environment(\.codeAction, CodeActionHandler { action, code, language in
            vm.runCodeAction(action, code: code, language: language)
        })
        .onChange(of: vm.notice) { _, new in
            guard new != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                vm.notice = nil
            }
        }
        .animation(.smooth(duration: 0.25), value: vm.notice)
        .frame(maxWidth: .infinity)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: toggleSidebar) { Image(systemName: "line.3.horizontal") }
                    .accessibilityLabel(String(localized: "Sidebar"))
                    .accessibilityIdentifier("sidebarButton")
            }
            ToolbarItem(placement: .principal) {
                // Model selection lives in the title, like ChatGPT.
                Button { showModelPicker = true } label: {
                    HStack(spacing: 4) {
                        Text(vm.activeModelName ?? (vm.selection == .auto ? "SmartCode" : vm.selectionTitle))
                            .font(.headline)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("modelPickerButton")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(selection: Binding(get: { vm.project?.id }, set: { id in
                        vm.moveToProject(projects.first { $0.id == id })
                    })) {
                        Text("No project").tag(UUID?.none)
                        ForEach(projects) { p in Label(p.name, systemImage: "folder").tag(UUID?.some(p.id)) }
                    } label: {
                        Label(String(localized: "Project"), systemImage: "folder")
                    }
                    .pickerStyle(.menu)
                    Button { vm.projectImportRequested = true } label: {
                        Label(String(localized: "Add project files or ZIP"), systemImage: "doc.zipper")
                    }
                } label: { Image(systemName: "folder.badge.gearshape") }
                .accessibilityLabel(String(localized: "Project"))
                .accessibilityIdentifier("chatProjectMenu")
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
        .sheet(item: Binding(get: { vm.toolApproval },
                             set: { if $0 == nil, vm.toolApproval != nil { vm.resolveApproval(.deny) } })) { request in
            ToolApprovalSheet(request: request) { vm.resolveApproval($0) }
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
        // Sort once per render instead of for every row.
        let messages = vm.messages
        let lastID = messages.last?.id
        let project = vm.project
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Spacing.xl) {
                    ForEach(messages) { message in
                        MessageView(message: message,
                                    isLast: message.id == lastID,
                                    showRouting: app.settings.data.showRoutingExplanation,
                                    onRegenerate: { vm.regenerate() },
                                    onEdit: { editText = message.text; editing = message },
                                    onBranch: {
                                        if let id = vm.branch(from: message) { app.openThread(id) }
                                    },
                                    onRemember: { vm.remember(message.text) },
                                    onContinue: { vm.continueAnswer() },
                                    project: project,
                                    isGenerating: vm.isGenerating,
                                    liveStatus: vm.isGenerating && message.id == lastID ? vm.statusText : nil)
                        .id(message.id)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                removal: .opacity))
                    }
                    if vm.isGenerating && !vm.agentProgress.isEmpty {
                        AgentProgressView(lines: vm.agentProgress)
                    }
                    if vm.isGenerating, messages.last?.role == .user, vm.agentProgress.isEmpty {
                        HStack(spacing: DS.Spacing.s) {
                            TypingIndicator()
                            if let status = vm.statusText { Text(status).font(.footnote).foregroundStyle(.secondary) }
                        }
                            .padding(.leading, DS.Spacing.xs)
                            .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                            .id("typing")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, DS.Spacing.l)
                .padding(.vertical, DS.Spacing.l)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: messages.count)
                .animation(.easeInOut(duration: 0.2), value: vm.isGenerating)
                .frame(maxWidth: DS.maxReadableWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.last?.text) { _, _ in
                // Follow the answer only while you are at the bottom – reading older text is never interrupted.
                if atBottom { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: messages.count) { _, _ in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !atBottom {
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        Haptics.tap()
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 38, height: 38)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.08)))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, DS.Spacing.m)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .accessibilityLabel(String(localized: "Scroll to bottom"))
                    .accessibilityIdentifier("scrollToBottom")
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: atBottom)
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
    let onSuggestion: (String, Bool) -> Void
    let openSettings: () -> Void

    private struct Quick: Identifiable {
        let id: String
        let title: String
        let icon: String
        let prompt: String
        var errorHelp = false
    }

    private var quick: [Quick] {
        [
            Quick(id: "function", title: String(localized: "Write a function"), icon: "function",
                  prompt: String(localized: "Write a function in ") ),
            Quick(id: "error", title: String(localized: "Fix an error"), icon: "stethoscope",
                  prompt: "", errorHelp: true),
            Quick(id: "tests", title: String(localized: "Generate tests"), icon: "checkmark.seal",
                  prompt: String(localized: "Write unit tests for this code:\n")),
            Quick(id: "improve", title: String(localized: "Improve code"), icon: "wand.and.stars",
                  prompt: String(localized: "Improve this code and explain the changes briefly:\n")),
            Quick(id: "website", title: String(localized: "Build a website"), icon: "globe",
                  prompt: String(localized: "Build a modern, responsive website for ")),
            Quick(id: "explain", title: String(localized: "Explain code"), icon: "text.bubble",
                  prompt: String(localized: "Explain this code step by step:\n")),
        ]
    }

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            Spacer()
            Text(hasConnection ? String(localized: "What can I help with?") : String(localized: "Connect an AI to get started"))
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            if hasConnection {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(quick) { q in
                        Button {
                            onSuggestion(q.prompt, q.errorHelp)
                            Haptics.tap()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: q.icon).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                Text(q.title).font(.subheadline).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("quick-\(q.id)")
                    }
                }
                .frame(maxWidth: 460)
                .padding(.top, DS.Spacing.s)
            }
            if !hasConnection {
                Button(String(localized: "Connect")) { openSettings() }
                    .buttonStyle(.borderedProminent)
                    .tint(.primary)
                    .foregroundStyle(Color(uiColor: .systemBackground))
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

struct OfflineBanner: View {
    let resumes: Bool
    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            Image(systemName: "wifi.slash").font(.footnote.weight(.semibold))
            Text(resumes ? String(localized: "No connection. The answer continues automatically when you are back online.")
                         : String(localized: "No internet connection."))
                .font(.footnote)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, 10)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("offlineBanner")
    }
}
