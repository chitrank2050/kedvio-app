import SwiftUI

@main
struct WorkspaceApp: App {
    @StateObject private var state = WorkspaceState()
    @StateObject private var activity = ActivityState()
    @StateObject private var diagnostics = DiagnosticsState()
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("appearance") private var appearance = AppearanceChoice.system.rawValue

    /// Tall enough for the whole sidebar, on first launch and after setup.
    static let windowSize = CGSize(width: 980, height: 720)

    var body: some Scene {
        Window("Kedvio", id: "workspace") {
            WorkspaceWindow(state: state, activity: activity, diagnostics: diagnostics)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(Self.windowSize)
        // Settings is a page of the workspace window; ⌘, opens it there.
        .commands {
            DestinationCommands(state: state)
            CommandGroup(after: .appInfo) { UpdateCommand() }
            CommandGroup(replacing: .appSettings) { SettingsCommand(state: state) }
            CommandGroup(replacing: .help) {
                Link("Kedvio Help", destination: HelpLink.docs)
                Link("Report a Problem", destination: HelpLink.issues)
            }
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            WorkspaceMenu(state: state, activity: activity)
                .onAppear { AppearanceChoice.stored(appearance).apply() }
        } label: {
            Image(nsImage: .kedvioTemplate)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
private final class WorkspaceRefreshState: ObservableObject {
    @Published var checkedAt: Date?
    @Published var running = false
    @Published var failed = false
}

private struct WorkspaceWindow: View {
    @ObservedObject var state: WorkspaceState
    @ObservedObject var activity: ActivityState
    @ObservedObject var diagnostics: DiagnosticsState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("workspaceSidebarVisible") private var sidebarVisible = true
    @StateObject private var dashboard = DashboardState()
    @StateObject private var month = ActivityState(dayCount: 30)
    // Context pages keep their inputs and results across navigation; pages are recreated by `.id`.
    @StateObject private var map = MapState()
    @StateObject private var pack = PackState()
    @StateObject private var outline = OutlineState()
    @StateObject private var learn = LearnState()
    @StateObject private var artifacts = ArtifactsState()
    // Integration pages keep their last report and refresh it in place on each visit.
    @StateObject private var mcp = MCPState(recording: MCPState.readRecordingCLI)
    @StateObject private var optimizer = OptimizerState()
    @Namespace private var selection
    @StateObject private var setup = SetupState()
    @StateObject private var workspaceRefresh = WorkspaceRefreshState()
    /// Set while onboarding is on screen: from launch when there's no CLI, or from Settings. Kept
    /// across launches so quitting mid-setup comes back to it.
    @AppStorage(FirstRunGate.key) private var setupOpen = false

    /// No sidebar and no pages until the CLI is there and an agent is on: without both there is
    /// nothing to read or measure.
    private var showsSetup: Bool { setup.checked && (setup.cli == nil || setup.noAgentAtLaunch || setupOpen) }

    var body: some View {
        Group {
            if !setup.checked && !setup.waited {
                // A blank canvas for the moment it takes to look for the CLI, so the workspace
                // never flashes up before setup replaces it. A CLI that hangs gets a second, no more.
                Color.clear
            } else if showsSetup {
                OnboardingView(setup: setup, workspace: state) { section in
                    setupOpen = false
                    state.section = section
                }
                .transition(.opacity)
            } else {
                GeometryReader { window in
                    let sidebarWidth = KedvioTheme.Layout.sidebar(window: window.size.width)
                    let pageWidth = window.size.width - (sidebarVisible ? sidebarWidth : KedvioTheme.Metric.sidebarRail)
                    content(sidebarWidth: sidebarWidth, pageWidth: pageWidth)
                        .environment(\.pageWidth, pageWidth)
                        .overlay { SearchOverlay(search: dashboard.search, workspace: state) }
                        .focusedSceneValue(\.dashboard, dashboard)
                        .onAppear { dashboard.search.choose = choose }
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : KedvioMotion.page, value: showsSetup)
        .ignoresSafeArea(.container, edges: .top)
        .frame(
            minWidth: showsSetup ? OnboardingView.size.width : sidebarVisible ? 692 : 532,
            minHeight: showsSetup ? 440 : 600
        )
        .background(OnboardingWindowShape(active: showsSetup))
        .modifier(WorkspaceAppearance())
        .task {
            FocusReveal.start()
            AppUpdater.shared.start()
            // Applied here as well as in the workspace, so onboarding opens in the chosen appearance.
            AppearanceChoice.current().apply()
            await setup.refresh()
            if setup.cli == nil { setupOpen = true }
        }
        .task { await setup.wait() }
        // The CLI can be updated in a terminal or in Settings; either way the sidebar's version follows.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in recheckCLI() }
        .onChange(of: state.section) { _, _ in recheckCLI() }
        .onChange(of: setupOpen) { _, open in
            if open { Task { await setup.refresh() } }
        }
    }

    /// Not during setup, which refreshes the workspace itself and waits for the answer.
    private func recheckCLI() {
        guard setup.checked, !showsSetup else { return }
        Task { await state.refresh(ifNeeded: true) }
    }

    private var showsWorkspaceRefresh: Bool {
        switch state.section {
        case .map, .pack, .outline, .learn, .artifacts, .diagnostics: true
        default: false
        }
    }

    private func refreshWorkspace() async {
        guard !workspaceRefresh.running else { return }
        workspaceRefresh.running = true
        defer { workspaceRefresh.running = false }
        let started = Date()
        async let catalogue: Void = state.refresh()
        async let recent: Void = activity.refresh()
        async let monthly: Void = month.refresh()
        async let storage: Void = artifacts.refresh()
        async let optimizerStatus: Void = optimizer.refresh()
        async let doctor: Void = diagnostics.runDoctor()
        async let integrations: Void = diagnostics.readIntegrations()
        _ = await (catalogue, recent, monthly, storage, optimizerStatus, doctor, integrations)
        guard !Task.isCancelled else { return }
        let timestamps = [
            state.lastChecked, activity.report?.checkedAt, month.report?.checkedAt,
            artifacts.checked, optimizer.checked, diagnostics.checkedAt, diagnostics.integrationsAt,
        ]
        workspaceRefresh.failed = !timestamps.contains { ($0 ?? .distantPast) >= started }
        if !workspaceRefresh.failed { workspaceRefresh.checkedAt = .now }
    }

    /// Opens what was picked in ⌘K search.
    private func choose(_ item: SearchItem) {
        switch item.target {
        case .page(let page): dashboard.open(page, in: state)
        case .settings(let section): state.openSettings(section)
        case .tools: dashboard.open(.tools, in: state)
        case .client(let client): openEvents { $0.client = client.rawValue }
        case .events(let text): openEvents { $0.query = text }
        case .refresh:
            Task {
                async let everything: Void = refreshWorkspace()
                async let servers: Void = mcp.refresh()
                _ = await (everything, servers)
            }
        case .checkForUpdates:
            state.checkForUpdates = true
            state.openSettings(.updates)
        case .showData: NSWorkspace.shared.activateFileViewerSelecting([KedvioPaths.root])
        case .setup: FirstRunGate.open()
        }
    }

    private func openEvents(_ change: (EventHistoryFilter) -> Void) {
        dashboard.open(.events, in: state)
        let filter = EventHistoryFilter(day: nil)
        change(filter)
        dashboard.filter = filter
    }

    private func content(sidebarWidth: CGFloat, pageWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            // The title bar is drawn over this reserved strip so it can read the page's actions.
            Color.clear.frame(height: KedvioTheme.Metric.titleBar)
            HStack(spacing: 0) {
                WorkspaceSidebar(
                    state: state, activity: activity, month: month, dashboard: dashboard, selection: selection, rail: !sidebarVisible
                )
                .frame(width: sidebarVisible ? sidebarWidth : KedvioTheme.Metric.sidebarRail)
                .clipped()
                // Tab finishes the title bar, then the sidebar, then the page. Without
                // sections it crosses the window row by row.
                .focusSection()
                .background { SidebarMaterial() }
                .overlay(alignment: .trailing) { Rectangle().fill(KedvioTheme.hairline).frame(width: 1) }
                Group {
                    switch state.section {
                    case .activity:
                        ActivityDashboard(state: activity, month: month, detail: dashboard, workspace: state, setup: setup)
                    case .tools:
                        ToolsView(state: state, week: activity, month: month, dashboard: dashboard)
                    case .diagnostics:
                        DiagnosticsView(
                            state: diagnostics, openTools: { state.section = .tools },
                            openSavedOutputs: { state.openSettings(.savedOutputs) }, open: { state.section = $0 })
                    case .mcp:
                        MCPServersView(state: mcp, week: activity, month: month, dashboard: dashboard, workspace: state)
                    case .optimizer:
                        OptimizerView(state: optimizer, week: activity, month: month, dashboard: dashboard, workspace: state)
                    case .map:
                        MapView(state: map)
                    case .pack:
                        PackView(state: pack)
                    case .outline:
                        OutlineView(state: outline)
                    case .learn:
                        LearnView(state: learn)
                    case .artifacts:
                        ArtifactsView(state: artifacts) { state.section = $0 }
                    case .settings:
                        WorkspaceSettings(
                            initialSection: state.settingsSection, visit: state.settingsVisit, workspace: state,
                            checkForUpdates: $state.checkForUpdates)
                    }
                }
                .environment(\.usesEventsTablePalette, showsWorkspaceRefresh)
                .environment(\.strongerTableContrast, state.section == .settings)
                .id(state.section)
                // The outgoing page clears quickly so two pages' text never overlaps mid-transition.
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 4)),
                        removal: .opacity.animation(.easeOut(duration: 0.08)))
                )
                .animation(KedvioMotion.animation(.page, reduceMotion: reduceMotion), value: state.section)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .focusSection()
            }
        }
        .overlayPreferenceValue(PageToolbarKey.self, alignment: .top) { actions in
            header(actions, sidebarWidth: sidebarWidth, pageWidth: pageWidth).focusSection()
        }
        .modifier(WorkspaceAppearance())
        .task {
            AppearanceChoice.current().apply()
            if workspaceRefresh.checkedAt == nil { await refreshWorkspace() }
        }
    }

    /// Traffic lights and the sidebar toggle over the sidebar; the breadcrumb, which is the page's
    /// title, and the page's own actions over the content.
    private func header(_ actions: AnyView?, sidebarWidth: CGFloat, pageWidth: CGFloat) -> some View {
        let sidebarControlsWidth: CGFloat = 120
        let contentMaximum = state.section == .settings ? KedvioTheme.Metric.formMax : KedvioTheme.Metric.contentMax
        let inset = KedvioTheme.Layout.contentInset(pageWidth: pageWidth, maximum: contentMaximum)
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                if sidebarVisible {
                    HStack(spacing: 6) {
                        KedvioMark().frame(width: 19, height: 19)
                        if sidebarWidth >= KedvioTheme.Metric.sidebarWidth {
                            Text("Kedvio").font(KedvioFont.cardTitle).foregroundStyle(KedvioTheme.ink)
                        }
                    }
                    .fixedSize()
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(reduceMotion ? nil : KedvioMotion.selection) {
                        sidebarVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left").font(KedvioFont.glyphLarge.weight(.regular)).frame(width: 26, height: 26)
                        .modifier(RowHover())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sidebarVisible ? "Collapse sidebar" : "Expand sidebar")
                .help("Toggle sidebar  ⌃⌘S")
                .keyboardShortcut("s", modifiers: [.control, .command])
            }
            .padding(.leading, 86)
            .padding(.trailing, sidebarVisible ? 10 : 4)
            .frame(width: sidebarVisible ? sidebarWidth : sidebarControlsWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background { if sidebarVisible { SidebarMaterial() } }
            .overlay(alignment: .trailing) { if sidebarVisible { Rectangle().fill(KedvioTheme.hairline).frame(width: 1) } }

            // When the sidebar is collapsed, keep the breadcrumb clear of the window controls.
            breadcrumb
                .padding(.leading, sidebarVisible ? inset : max(0, KedvioTheme.Metric.sidebarRail + inset - sidebarControlsWidth))
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                if let actions { actions }
                Button {
                    dashboard.search.open()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(KedvioFont.glyph)
                        Keycap("⌘K")
                    }
                    .padding(.horizontal, 6).frame(height: 26)
                    .modifier(RowHover())
                }
                .buttonStyle(.plain)
                // The keycap, not the hover wash around it, lines up with the page's edge.
                .padding(.trailing, -6)
                .accessibilityLabel("Search")
                .help("Search  ⌘K")
            }
            .padding(.trailing, inset)
            .layoutPriority(1)
        }
        .frame(height: KedvioTheme.Metric.titleBar)
        // Anything too wide spills off the trailing edge instead of shifting the traffic-light column.
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HeaderDragSurface())
    }

    private var breadcrumb: some View {
        let destination = SidebarDestination.current(section: state.section, page: dashboard.page)
        // Activity's pages hang from an Activity parent, so they show three crumbs. When room runs
        // out the parent goes first, then the group.
        return ViewThatFits(in: .horizontal) {
            if let group = destination?.group {
                if destination?.page != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        crumb(group)
                        crumb("Activity")
                        destinationMenu(destination)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    crumb(group)
                    destinationMenu(destination)
                }
            }
            // A borderless menu insets its label by 3pt; when it leads the line (Settings, or a
            // narrow window) pull it back so it lines up with the page text below.
            destinationMenu(destination).padding(.leading, -3)
        }
        .font(KedvioFont.body)
        .tint(KedvioTheme.ink)
        .lineLimit(1)
    }

    /// A crumb above the current page, with the separator that follows it.
    private func crumb(_ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).foregroundStyle(KedvioTheme.inkTertiary)
            Text("/").foregroundStyle(KedvioTheme.inkTertiary).accessibilityHidden(true)
        }
    }

    private func navigate(_ destination: SidebarDestination) {
        dashboard.open(destination, in: state)
    }

    private func destinationMenu(_ destination: SidebarDestination?) -> some View {
        Menu {
            ForEach(SidebarDestination.allCases) { item in
                Button(item.title) { navigate(item) }
            }
        } label: {
            Text(destination?.title ?? "Settings").fontWeight(.semibold).foregroundStyle(KedvioTheme.ink)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Navigate from " + (destination?.title ?? "Settings"))
    }
}

struct HeaderDragSurface: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            // Double-click zooms like a standard title bar; a press-and-drag moves the window.
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

private struct WorkspaceAppearance: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(KedvioTheme.canvas)
            .tint(KedvioTheme.accent)
    }
}

enum WorkspaceSection: String, CaseIterable {
    case activity = "Activity"
    case tools = "Tools"
    case mcp = "MCP servers"
    case optimizer = "Optimizer"
    case map = "Map"
    case pack = "Pack"
    case outline = "Outline"
    case learn = "Learn"
    case artifacts = "Artifacts"
    case diagnostics = "Diagnostics"
    case settings = "Settings"

    var symbol: String {
        switch self {
        case .activity: "chart.bar"
        case .tools: "shippingbox"
        case .mcp: "point.3.connected.trianglepath.dotted"
        case .optimizer: "bolt"
        case .map: "map"
        case .pack: "folder.badge.plus"
        case .outline: "list.bullet.indent"
        case .learn: "lightbulb"
        case .artifacts: "doc.on.doc"
        case .diagnostics: "stethoscope"
        case .settings: "gearshape"
        }
    }
}

/// Kedvio › Settings… (⌘,): brings the workspace window forward on its Settings page.
private struct SettingsCommand: View {
    @ObservedObject var state: WorkspaceState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            state.settingsSection = .general
            state.section = .settings
            openWindow(id: "workspace")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",", modifiers: .command)
    }
}

extension DashboardState {
    func open(_ destination: SidebarDestination, in workspace: WorkspaceState) {
        search.close()
        workspace.section = destination.section
        if let page = destination.page { navigate(to: page) }
    }
}

/// The focused window's dashboard, for the Navigate menu. An object, never a closure: a closure
/// looks new on every redraw, so the menu and the window kept redrawing each other while focused.
private struct DashboardKey: FocusedValueKey {
    typealias Value = DashboardState
}

extension FocusedValues {
    fileprivate var dashboard: DashboardState? {
        get { self[DashboardKey.self] }
        set { self[DashboardKey.self] = newValue }
    }
}

private struct DestinationCommands: Commands {
    let state: WorkspaceState
    @FocusedValue(\.dashboard) private var dashboard

    var body: some Commands {
        CommandMenu("Navigate") {
            Button("Search…") { dashboard?.search.toggle() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(dashboard == nil)
            Divider()
            ForEach(SidebarDestination.allCases) { item in
                Button(item.title) { dashboard?.open(item, in: state) }
                    .modifier(DestinationShortcut(number: item.shortcut))
                    .disabled(dashboard == nil)
            }
        }
    }
}

/// Where the Help menu and Settings › About point.
enum HelpLink {
    static let docs = URL(string: "https://github.com/chitrank2050/kedvio/tree/main/docs")!
    static let issues = URL(string: "https://github.com/chitrank2050/kedvio/issues")!
}
