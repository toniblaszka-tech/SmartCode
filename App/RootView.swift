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
                    SidebarView { withAnimation(.snappy) { drawerOpen = false } }
                } content: {
                    DetailRouter(toggleSidebar: { withAnimation(.snappy) { drawerOpen.toggle() } })
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if !keyboardVisible {
                                BottomTabBar(selection: Binding(get: { app.sidebarDestination },
                                                                set: { app.sidebarDestination = $0 }))
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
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
struct DrawerContainer<Drawer: View, Content: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder var drawer: () -> Drawer
    @ViewBuilder var content: () -> Content
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.84, 360)
            let offset = max(0, min(width, (isOpen ? width : 0) + drag))
            ZStack(alignment: .leading) {
                drawer()
                    .frame(width: width)
                    .offset(x: offset - width)
                    .accessibilityHidden(!isOpen)
                content()
                    .frame(width: geo.size.width)
                    .overlay {
                        Color.black.opacity(Double(offset / width) * 0.25)
                            .ignoresSafeArea()
                            .allowsHitTesting(isOpen)
                            .onTapGesture { isOpen = false }
                    }
                    .offset(x: offset)
            }
            .gesture(
                DragGesture(minimumDistance: 20)
                    .updating($drag) { value, state, _ in
                        if isOpen || value.startLocation.x < 30 { state = value.translation.width }
                    }
                    .onEnded { value in
                        let predicted = (isOpen ? width : 0) + value.predictedEndTranslation.width
                        if isOpen || value.startLocation.x < 30 {
                            withAnimation(.snappy) { isOpen = predicted > width / 2 }
                        }
                    }
            )
        }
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
            .buttonStyle(.borderedProminent)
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

/// Slim bottom tab bar: icons with short labels; the active tab sits in a soft pill.
struct BottomTabBar: View {
    @Binding var selection: AppState.SidebarDestination
    @Environment(\.appTheme) private var theme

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
            Tab(id: "tools", title: String(localized: "Tools"), icon: "wrench.and.screwdriver", destination: .tools),
            Tab(id: "settings", title: String(localized: "Settings"), icon: "gearshape", destination: .settings),
        ]
    }

    private func isActive(_ tab: Tab) -> Bool {
        tab.destination == selection || (tab.destination == .chats && selection == .archived)
            || (tab.destination == .agents && selection == .work)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let active = isActive(tab)
                Button {
                    guard !active else { return }
                    withAnimation(.snappy(duration: 0.3)) { selection = tab.destination }
                    Haptics.tap()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: active ? tab.icon + ".fill" : tab.icon)
                            .font(.system(size: 17, weight: active ? .semibold : .regular))
                            .symbolRenderingMode(.monochrome)
                            .frame(height: 22)
                        Text(tab.title)
                            .font(.system(size: 10, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if active {
                            Capsule().fill(Color.primary.opacity(0.09))
                                .matchedGeometryEffect(id: "activeTab", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("tab-\(tab.id)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background {
            Rectangle()
                .fill(theme.background.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.bar))
                .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @Namespace private var namespace
}
