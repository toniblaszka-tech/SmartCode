import SwiftUI
import SwiftData
import SmartCodeKit

struct RootView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppState.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// UI tests only (`-uitesting -open-sidebar`): start with the sidebar open – tapping the toolbar button in the
    /// simulator is unreliable since iOS 26, the screenshots of the sidebar need it open.
    @State private var drawerOpen = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-sidebar")
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// UI tests only (`-uitesting -open-theme-picker`): the theme picker with its preview cards, for screenshots.
    @State private var themePickerShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-theme-picker")
    /// UI tests only: Settings › Linked Accounts and the sign-in screen, for screenshots.
    @State private var linkedAccountsShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-linked-accounts")
    @State private var signInShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-sign-in")
    @State private var serverFormShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-server-form")
    @State private var securityShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-security-center")
    @State private var betaCodesShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-beta-codes")
    @State private var accessHelpShown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-access-help")
    /// Central keyboard state (tab bar visibility follows the real keyboard frame).
    private var keyboard: KeyboardState { KeyboardState.shared }

    var body: some View {
        @Bindable var app = app
        if SmartCodeApp.isUITestingShared { UITestDiagnostics.rootRenders += 1 }
        return ZStack {
            if sizeClass == .regular {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    SidebarView { drawerOpen = false }
                        .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
                } detail: {
                    DetailRouter(toggleSidebar: {
                        withAnimation(AnimationManager.animation(.drawer)) { columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly }
                    })
                }
            } else {
                DrawerContainer(isOpen: $drawerOpen,
                                background: app.settings.data.theme.pageBackground,
                                sidebarBackground: app.settings.data.theme.sidebarBackground) {
                    SidebarView { withAnimation(DS.Motion.spring) { drawerOpen = false } }
                } content: {
                    // The tab bar gets its own row below the content (no overlay, no inset across
                    // the UIKit-backed NavigationStack) – so it can never cover the composer.
                    VStack(spacing: 0) {
                        DetailRouter(toggleSidebar: { withAnimation(DS.Motion.spring) { drawerOpen.toggle() } })
                        // Hidden only while the keyboard really covers the screen; it comes back with the
                        // keyboard's own animation as soon as the keyboard closes (tap outside, scroll, send).
                        if !keyboard.isVisible {
                            BottomTabBar(selection: Binding(get: { app.sidebarDestination },
                                                            set: { app.sidebarDestination = $0 }))
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
            }

            if app.beta.screen != .open {
                NavigationStack { BetaGateView(screen: app.beta.screen) }
                    .transition(.opacity)
            }
            if app.isLocked {
                LockView()
                    .transition(.opacity)
            }
            if SmartCodeApp.isUITestingShared {
                UITestDiagnosticsLabel().frame(width: 1, height: 1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .sheet(isPresented: $themePickerShown) {
            NavigationStack {
                ScrollView { ThemeSettingsSection().padding(.horizontal) }
                    .scScreen()
                    .navigationTitle(String(localized: "Theme"))
            }
            .accessibilityIdentifier("themePickerSheet")
        }
        .sheet(isPresented: $linkedAccountsShown) {
            NavigationStack { LinkedAccountsView() }
        }
        .sheet(isPresented: $signInShown) {
            NavigationStack { SmartCodeAuthView() }
        }
        .sheet(isPresented: $securityShown) {
            NavigationStack { SecurityCenterView() }
        }
        .sheet(isPresented: $betaCodesShown) {
            NavigationStack { BetaCodesView() }
        }
        .sheet(isPresented: $accessHelpShown) {
            NavigationStack { AccessHelpView() }
        }
        .sheet(isPresented: $serverFormShown) {
            NavigationStack { ServerConnectForm { _ in serverFormShown = false } }
        }
        .sheet(isPresented: $app.showSettings) {
            SettingsView()
        }
        // Sign-in is required: the app opens only with a SmartCode account (UI tests skip it unless they ask
        // for the login screen with -show-login).
        .fullScreenCover(isPresented: Binding(
            get: { (app.sync.phase.needsSignIn || app.sync.needsVerification) && !app.isLocked && (!SmartCodeApp.isUITestingShared || SmartCodeApp.showLoginInTests) },
            set: { _ in })) {
            WelcomeView()
        }
        .sheet(item: Binding(get: { app.sync.isSignedIn && !SmartCodeApp.isUITestingShared ? app.sync.pendingImport : nil },
                             set: { _ in })) { summary in
            ImportDecisionView(summary: summary)
        }
        // Secure Vault: keys that exist only on this device – upload them to the account?
        .alert(String(localized: "Save your API keys with your account?"),
               isPresented: Binding(get: { !app.vault.pendingImport.isEmpty && !SmartCodeApp.isUITestingShared }, set: { _ in })) {
            Button(String(localized: "Sync with my account")) { Task { await app.vault.acceptImport() } }
            Button(String(localized: "Only on this device"), role: .cancel) { app.vault.keepLocalOnly() }
        } message: {
            Text(String(localized: "\(app.vault.pendingImport.count) keys are stored only on this iPhone (\(app.vault.pendingImport.map(VaultNames.label).joined(separator: ", "))). With your account they are stored AES-256 encrypted on your SmartCode server and come back automatically after a new install or on another device. Keys already in your account are not overwritten."))
        }
        // Native "tap outside to close the keyboard" for the whole window (observes taps only).
        .background(KeyboardDismissInstaller().frame(width: 0, height: 0))
        .onChange(of: IntentInbox.shared.pending, initial: true) { _, action in
            guard let action else { return }
            IntentInbox.shared.pending = nil
            app.handle(action)
        }
        // Beta access follows the account (sign-in, verification, sign-out, account switch).
        .task(id: "\(app.sync.isSignedIn)|\(app.sync.profile?.id ?? "")|\(app.sync.profile?.emailVerified == true)") {
            if !app.sync.isSignedIn { app.beta.reset() }
            await app.beta.refresh()
            await app.rules.follow(app.beta)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, app.settings.data.faceIDEnabled { app.isLocked = true }
            if phase == .background { app.backgroundSince = Date() }
            if phase == .active {
                Task {
                    await app.beta.refresh()
                    await app.rules.follow(app.beta)
                }
                app.checkStalledChats()
                Scene3DJobs.shared.app = app
                Scene3DJobs.shared.resumeAll()
                BlenderJobs.shared.app = app
                BlenderJobs.shared.resumeAll()
                Task { await app.accounts.refreshStatuses() }
                Task { await app.vault.restoreIfStale() }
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
        Group {
            if app.sidebarDestination == .settings {
                SettingsView(embedded: true)
            } else {
                routed
            }
        }
        // Tab switches cross-fade (driven by the tab bar's spring).
        .id(tabKey)
        .transition(AnimationManager.tabTransition)
    }

    private var tabKey: String {
        switch app.sidebarDestination {
        case .chats, .archived: return "chats"
        case .projects: return "projects"
        case .agents: return "agents"
        case .work: return "work"
        case .tools: return "tools"
        case .settings: return "settings"
        }
    }

    private var routed: some View {
        NavigationStack {
            switch app.sidebarDestination {
            case .chats, .archived:
                ChatView(threadID: app.selectedThreadID, toggleSidebar: toggleSidebar)
                    .id(app.chatSessionID)
                    .transition(.opacity)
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

/// Claude-style sidebar: the chat slides to the right and stays visible at the edge, with
/// rounded corners and a soft dim. Follows the finger (edge swipe to open, swipe anywhere to close)
/// and settles with a native spring.
///
/// Layout rule (fixes status bar / home indicator overlaps): the container itself stays inside the
/// safe area, so the sidebar, the chat and the tab bar are laid out by the system safe area.
/// Only backgrounds, the dimming and the rounded-corner mask reach into the status bar and
/// home-indicator areas.
struct DrawerContainer<Drawer: View, Content: View>: View {
    @Binding var isOpen: Bool
    var background: Color
    var sidebarBackground: Color
    @ViewBuilder var drawer: () -> Drawer
    @ViewBuilder var content: () -> Content
    @GestureState(resetTransaction: Transaction(animation: DS.Motion.spring)) private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            // Like Claude: the chat stays visible as a ~52 pt strip at the right edge.
            let width = max(260, min(geo.size.width - 52, 420))
            let offset = max(0, min(width, (isOpen ? width : 0) + drag))
            let progress = width > 0 ? offset / width : 0
            let insets = WindowInsets.current
            ZStack(alignment: .leading) {
                sidebarBackground.ignoresSafeArea()
                drawer()
                    .frame(width: width)
                    .offset(x: (progress - 1) * width * 0.2)   // gentle parallax
                    .opacity(0.4 + 0.6 * progress)
                    .accessibilityHidden(!isOpen)
                content()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .background(background.ignoresSafeArea())
                    .overlay {
                        Color.black.opacity(0.45 * progress)
                            .ignoresSafeArea()
                            .allowsHitTesting(isOpen)
                            .onTapGesture { withAnimation(DS.Motion.spring) { isOpen = false } }
                    }
                    // The mask extends over the status bar and home indicator, so the corners sit
                    // at the real screen edges while the content stays in the safe area.
                    .clipShape(ExtendedRoundedRect(radius: 46 * progress, top: insets.top, bottom: insets.bottom))
                    .overlay {
                        ExtendedRoundedRect(radius: 46 * progress, top: insets.top, bottom: insets.bottom)
                            .stroke(Color.white.opacity(0.08 * progress), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.3 * progress), radius: 22, x: -6)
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
    }
}

/// Rounded rectangle that reaches `top`/`bottom` points beyond the view (into the safe areas).
struct ExtendedRoundedRect: Shape {
    var radius: CGFloat
    var top: CGFloat
    var bottom: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = CGRect(x: rect.minX, y: rect.minY - top, width: rect.width, height: rect.height + top + bottom)
        return Path(roundedRect: r, cornerRadius: radius, style: .continuous)
    }
}

/// Safe-area insets of the key window (status bar, home indicator).
enum WindowInsets {
    @MainActor static var current: UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        return window?.safeAreaInsets ?? .zero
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
            withAnimation(AnimationManager.animation(.page)) { app.isLocked = false }
        }
    }
}

/// Compact floating tab bar: monochrome icons only, the active tab in a soft pill
/// (white icon), inactive tabs grey. Labels are kept for VoiceOver.
struct BottomTabBar: View {
    @Environment(\.appTheme) private var theme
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
                    Haptics.selection()
                    AnimationManager.animate(.tab) { selection = tab.destination }
                } label: {
                    Image(systemName: filledIcon(tab, active))
                        .font(.system(size: 19, weight: .regular))
                        .symbolRenderingMode(.monochrome)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(active ? Color.primary : theme.textSecondary)
                        .scaleEffect(active ? 1.0 : 0.94)
                        .frame(width: 66, height: 42)
                        .background {
                            if active {
                                Capsule()
                                    .fill(theme.surfaceRaised)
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
        .motion(.tab, value: selection)
    }

    /// Filled variant for the active tab where SF Symbols has one.
    private func filledIcon(_ tab: Tab, _ active: Bool) -> String {
        guard active else { return tab.icon }
        return tab.icon == "chevron.left.forwardslash.chevron.right" ? tab.icon : tab.icon + ".fill"
    }
}
