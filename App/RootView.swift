import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var drawerOpen = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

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
