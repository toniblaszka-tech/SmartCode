import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var drawerOpen = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var keyboardVisible = false

    var body: some View {
        @Bindable var app = app
        ZStack {
            if sizeClass == .regular {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    SidebarView { drawerOpen = false }
                        .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
                } detail: {
                    DetailRouter(toggleSidebar: {
                        withAnimation { columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly }
                    })
                }
            } else {
                DrawerContainer(isOpen: $drawerOpen) {
                    SidebarView { withAnimation(DS.Motion.spring) { drawerOpen = false } }
                } content: {
                    // The tab bar gets its own row below the content (no overlay, no inset across
                    // the UIKit-backed NavigationStack) – so it can never cover the composer.
                    VStack(spacing: 0) {
                        DetailRouter(toggleSidebar: { withAnimation(DS.Motion.spring) { drawerOpen.toggle() } })
                        if !keyboardVisible {
                            BottomTabBar(selection: Binding(get: { app.sidebarDestination },
                                                            set: { app.sidebarDestination = $0 }))
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .background((app.settings.data.theme.background ?? Color(uiColor: .systemBackground)).ignoresSafeArea())
                    .animation(.snappy(duration: 0.25), value: keyboardVisible)
                }
            }

            if app.isLocked {
                LockView()
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $app.showSettings) {
            SettingsView()
        }
        .fullScreenCover(isPresented: Binding(
            get: { !app.settings.data.hasCompletedOnboarding && !app.isLocked && !SmartCodeApp.isUITestingShared },
            set: { if !$0 { app.settings.data.hasCompletedOnboarding = true } })) {
            WelcomeView()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .onChange(of: IntentInbox.shared.pending, initial: true) { _, action in
            guard let action else { return }
            IntentInbox.shared.pending = nil
            app.handle(action)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, app.settings.data.faceIDEnabled { app.isLocked = true }
            if phase == .active {
                Task { await app.accounts.refreshStatuses() }
                // Give the network a moment after waking up, then continue cut-off answers.
                Task {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    app.resumeInterruptedChats()
                }
            }
        }
    }
}

/// Shows the screen selected in the sidebar.
struct DetailRouter: View {
    @Environment(AppState.self) private var app
    let toggleSidebar: () -> Void

    var body: some View {
        if app.sidebarDestination == .settings {
            SettingsView(embedded: true)
        } else {
            routed
        }
    }

    private var routed: some View {
        NavigationStack {
            switch app.sidebarDestination {
            case .chats, .archived:
                ChatView(threadID: app.selectedThreadID, toggleSidebar: toggleSidebar)
                    .id(app.chatSessionID)
            case .projects:
                ProjectsView(toggleSidebar: toggleSidebar)
            case .agents:
                AgentsView(toggleSidebar: toggleSidebar)
            case .work:
                WorkListView(toggleSidebar: toggleSidebar)
            case .tools:
                DevToolsView(toggleSidebar: toggleSidebar)
            case .settings:
                EmptyView()
            }
        }
    }
}

/// ChatGPT-style slide-in drawer for compact width.
/// Claude-style sidebar: the chat slides to the right and stays visible at the edge, with
/// rounded corners and a soft dim. Follows the finger (edge swipe to open, swipe anywhere to close)
/// and settles with a native spring.
struct DrawerContainer<Drawer: View, Content: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder var drawer: () -> Drawer
    @ViewBuilder var content: () -> Content
    @GestureState(resetTransaction: Transaction(animation: DS.Motion.spring)) private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            // Like Claude: the chat stays visible as a ~50 pt strip at the right edge.
            let width = max(260, min(geo.size.width - 52, 420))
            let offset = max(0, min(width, (isOpen ? width : 0) + drag))
            let progress = width > 0 ? offset / width : 0
            ZStack(alignment: .leading) {
                drawer()
                    .frame(width: width)
                    .offset(x: (progress - 1) * width * 0.25)   // gentle parallax
                    .opacity(0.35 + 0.65 * progress)
                    .accessibilityHidden(!isOpen)
                content()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .overlay {
                        Color.black.opacity(0.45 * progress)
                            .allowsHitTesting(isOpen)
                            .onTapGesture { withAnimation(DS.Motion.spring) { isOpen = false } }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 48 * progress, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 48 * progress, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08 * progress), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.35 * progress), radius: 24, x: -6)
                    .offset(x: offset)
                    .accessibilityHidden(isOpen)
            }
            .gesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        if isOpen || value.startLocation.x < 32 { state = value.translation.width }
                    }
                    .onEnded { value in
                        guard isOpen || value.startLocation.x < 32,
                              abs(value.translation.width) > abs(value.translation.height) else { return }
                        let predicted = (isOpen ? width : 0) + value.predictedEndTranslation.width
                        let open = predicted > width / 2
                        if open != isOpen { Haptics.tap() }
                        withAnimation(DS.Motion.spring) { isOpen = open }
                    }
            )
        }
        // Full-screen frame so the rounded corners and shadow cover the whole chat;
        // the chat itself still respects the safe areas and the keyboard.
        .ignoresSafeArea(.container)
    }
}

struct LockView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            SmartCodeLogo(size: 72)
            Text("SmartCode is locked").font(.title3.weight(.semibold))
            Button {
                Task { await unlock() }
            } label: {
                Label(String(localized: "Unlock with \(BiometricLock.biometryName)"), systemImage: "faceid")
            }
            .buttonStyle(.primaryPill)
            .tint(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .task { await unlock() }
    }

    private func unlock() async {
        if await BiometricLock.authenticate(reason: String(localized: "Unlock SmartCode")) {
            withAnimation { app.isLocked = false }
        }
    }
}

/// Compact floating tab bar: monochrome icons only, the active tab in a soft pill
/// (white icon), inactive tabs grey. Labels are kept for VoiceOver.
struct BottomTabBar: View {
    @Binding var selection: AppState.SidebarDestination
    @Namespace private var namespace

    private struct Tab: Identifiable {
        let id: String
        let title: String
        let icon: String
        let destination: AppState.SidebarDestination
    }

    private var tabs: [Tab] {
        [
            Tab(id: "chat", title: String(localized: "Chat"), icon: "bubble.left.and.bubble.right", destination: .chats),
            Tab(id: "projects", title: String(localized: "Projects"), icon: "folder", destination: .projects),
            Tab(id: "agents", title: String(localized: "Agents"), icon: "person.2", destination: .agents),
            Tab(id: "tools", title: String(localized: "Tools"), icon: "chevron.left.forwardslash.chevron.right", destination: .tools),
            Tab(id: "settings", title: String(localized: "Settings"), icon: "gearshape", destination: .settings),
        ]
    }

    private func isActive(_ tab: Tab) -> Bool {
        tab.destination == selection || (tab.destination == .chats && selection == .archived)
            || (tab.destination == .agents && selection == .work)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let active = isActive(tab)
                Button {
                    guard !active else { return }
                    Haptics.tap()
                    withAnimation(DS.Motion.spring) { selection = tab.destination }
                } label: {
                    Image(systemName: filledIcon(tab, active))
                        .font(.system(size: 19, weight: .regular))
                        .symbolRenderingMode(.monochrome)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(active ? Color.primary : DS.Palette.textSecondary)
                        .frame(width: 66, height: 42)
                        .background {
                            if active {
                                Capsule()
                                    .fill(DS.Palette.surfaceRaised)
                                    .matchedGeometryEffect(id: "activeTab", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
                .frame(maxWidth: .infinity)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("tab-\(tab.id)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    /// Filled variant for the active tab where SF Symbols has one.
    private func filledIcon(_ tab: Tab, _ active: Bool) -> String {
        guard active else { return tab.icon }
        return tab.icon == "chevron.left.forwardslash.chevron.right" ? tab.icon : tab.icon + ".fill"
    }
}
