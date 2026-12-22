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
    @State private var showSummary = false
    @State private var showPanel = false
    @Environment(\.appTheme) private var theme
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
            // A question from Siri / Shortcuts ("Ask SmartCode").
            if threadID == nil, let question = app.pendingPrompt, let vm, !vm.isGenerating {
                app.pendingPrompt = nil
                vm.input = question
                vm.send()
            }
        }
    }

    @ViewBuilder
    private func content(_ vm: ChatViewModel) -> some View {
        @Bindable var vm = vm
        Group {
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The composer is a safe-area inset of the chat itself: the list stops above it
        // (nothing hidden), yet messages can scroll softly behind the glass.
        .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 0) {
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
                .keyboardComposerArea()
        }
        }
        .motion(.page, value: vm.messages.isEmpty)
        .motion(.appear, value: vm.errorMessage)
        .motion(.appear, value: NetworkMonitor.shared.isOnline)
        .onChange(of: vm.input) { _, _ in vm.saveDraft() }
        .themedBackground(theme)
        .sheet(item: Binding(get: { vm.promptReview }, set: { new in if new == nil { vm.resolvePromptReview(.cancel) } })) { review in
            PromptReviewSheet(request: review) { decision in vm.resolvePromptReview(decision) }
        }
        .sheet(isPresented: $showSummary) {
            ActivitySummaryView(entries: { vm.activity }, answerText: { vm.messages.last?.text ?? "" },
                                isLive: { vm.isGenerating })
        }
        .inspector(isPresented: $showPanel) {
            ChatSidePanel(vm: vm)
                .inspectorColumnWidth(min: 300, ideal: 360, max: 460)
        }
        .environment(\.codeAction, CodeActionHandler { action, code, language in
            vm.runCodeAction(action, code: code, language: language)
        })
        // smartui forms: the composed message is sent only after the user taps submit.
        .environment(\.dynamicUISubmit, { [weak vm] text in
            guard let vm, !vm.isGenerating else { return }
            vm.input = text
            vm.send()
        })
        .environment(\.researchActions, vm.researchControl != nil ? vm.researchActions : nil)
        .onChange(of: vm.notice) { _, new in
            guard new != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                vm.notice = nil
            }
        }
        .motion(.appear, value: vm.notice)
        .frame(maxWidth: .infinity)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Small round sidebar button (Liquid Glass on iOS 26), white icon – no blue.
            ToolbarItem(placement: .topBarLeading) {
                Button(action: { Haptics.tap(); toggleSidebar() }) {
                    SidebarGlyph()
                }
                .accessibilityLabel(String(localized: "Sidebar"))
                .accessibilityIdentifier("sidebarButton")
            }
            ToolbarItem(placement: .principal) {
                // Model selection stays in the title.
                Button { showModelPicker = true } label: {
                    HStack(spacing: 4) {
                        Text(vm.activeModelName ?? (vm.selection == .auto ? "SmartCode" : vm.selectionTitle))
                            .font(.system(size: 15, weight: .medium))
                            .lineLimit(1)
                            .contentTransition(.opacity)
                            .motion(.quick, value: vm.activeModelName ?? vm.selectionTitle)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("modelPickerButton")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { Haptics.tap(); AnimationManager.animate(.drawer) { showPanel.toggle() } } label: {
                    Image(systemName: "square.on.square")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel(String(localized: "Panel: summary, files, context"))
                .accessibilityIdentifier("sidePanelButton")
            }
            // Everything else in one compact menu.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        app.openThread(nil)
                        app.sidebarDestination = .chats
                    } label: { Label(String(localized: "New chat"), systemImage: "square.and.pencil") }
                    if vm.isGenerating || (vm.messages.last?.activity.count ?? 0) > 0 {
                        Button { showSummary = true } label: { Label(String(localized: "Summary"), systemImage: "list.bullet.below.rectangle") }
                    }
                    Divider()
                    Picker(selection: Binding(get: { vm.project?.id }, set: { id in
                        vm.moveToProject(projects.first { $0.id == id })
                    })) {
                        Text("No project").tag(UUID?.none)
                        ForEach(projects) { p in Label(p.name, systemImage: "folder").tag(UUID?.some(p.id)) }
                    } label: {
                        Label(String(localized: "Project"), systemImage: "folder")
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("chatProjectMenu")
                    Button { vm.projectImportRequested = true } label: {
                        Label(String(localized: "Add project files or ZIP"), systemImage: "doc.zipper")
                    }
                    if let thread = vm.thread {
                        ShareLink(item: ChatExporter.markdown(thread)) {
                            Label(String(localized: "Share chat"), systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel(String(localized: "More"))
                .accessibilityIdentifier("chatMoreMenu")
            }
        }
        .sheet(item: Binding(get: { vm.toolApproval },
                             set: { if $0 == nil, vm.toolApproval != nil { vm.resolveApproval(.deny) } })) { request in
            ToolApprovalSheet(request: request) { vm.resolveApproval($0) }
        }
        .sheet(item: Binding(get: { vm.serverForm }, set: { if $0 == nil, vm.serverForm != nil { vm.finishServerForm(nil) } })) { _ in
            NavigationStack { ServerConnectForm { vm.finishServerForm($0) } }
                .presentationDetents([.large])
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
                        .transition(.asymmetric(insertion: AnimationManager.appearTransition, removal: .opacity))
                    }
                    if vm.isGenerating {
                        VStack(alignment: .leading, spacing: DS.Spacing.s) {
                            WorkingStatusView(start: vm.generationStartedAt ?? Date(),
                                              phase: { vm.workPhase(elapsed: $0) },
                                              onCancel: { vm.stop() })
                            // Live steps (thinking, tools >_, files); tap for the full summary.
                            LiveActivityView(entries: vm.activity) { showSummary = true }
                                .padding(.leading, DS.Spacing.xs)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
                        .id("working")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, DS.Spacing.l)
                .padding(.vertical, DS.Spacing.l)
                .motion(.appear, value: messages.count)
                .motion(.quick, value: vm.isGenerating)
                .frame(maxWidth: DS.maxReadableWidth)
                .frame(maxWidth: .infinity)
                #if DEBUG
                .background(ScrollProbeView())
                #endif
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.last?.text) { _, _ in
                // Follow the answer only while you are at the bottom – reading older text is never interrupted.
                if atBottom { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: messages.count) { _, _ in
                withAnimation(AnimationManager.animation(.appear)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !atBottom {
                    Button {
                        withAnimation(AnimationManager.animation(.appear)) { proxy.scrollTo("bottom", anchor: .bottom) }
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
            .motion(.quick, value: atBottom)
            .onChange(of: vm.isGenerating) { _, _ in
                withAnimation(AnimationManager.animation(.page)) { proxy.scrollTo("bottom", anchor: .bottom) }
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
    @Environment(\.appTheme) private var theme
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
                .font(.system(size: 28, weight: theme.displayFont == "sans" ? .semibold : .regular, design: theme.displayDesign))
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
                    .buttonStyle(.primaryPill)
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

/// "AI is working …" with a live timer and the real current step. No invented percentages.
struct WorkingStatusView: View {
    let start: Date
    let phase: (TimeInterval) -> String
    let onCancel: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(start))
            HStack(spacing: DS.Spacing.m) {
                TypingIndicator()
                VStack(alignment: .leading, spacing: 1) {
                    Text("AI is working…").font(DS.Typo.label)
                    Text(phase(elapsed))
                        .font(DS.Typo.caption)
                        .foregroundStyle(theme.textSecondary)
                        .contentTransition(.opacity)
                        .motion(.quick, value: phase(elapsed))
                }
                Spacer(minLength: 8)
                Text(Self.format(elapsed))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("workingTimer")
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cancelWorkButton")
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("workingStatus")
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

struct AgentProgressView: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote.monospaced()).foregroundStyle(.secondary)
            }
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

/// Claude-style sidebar icon: two lines, the lower one shorter.
struct SidebarGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().frame(width: 18, height: 2)
            Capsule().frame(width: 11, height: 2)
        }
        .foregroundStyle(.primary)
        .frame(width: 22, height: 22, alignment: .center)
        .accessibilityHidden(true)
    }
}
