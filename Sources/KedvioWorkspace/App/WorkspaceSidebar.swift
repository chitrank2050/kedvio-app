import SwiftUI

/// Every place the workspace window can show, in sidebar order. Each CLI command has a home here.
enum SidebarDestination: CaseIterable, Identifiable {
    case overview, events, clients, compression, context
    case tools, mcp, optimizer
    case map, pack, outline, learn, artifacts
    case diagnostics

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .events: "Events"
        case .clients: "Clients"
        case .compression: "Compression"
        case .context: "Context window"
        case .tools: "Tools"
        case .mcp: "MCP servers"
        case .optimizer: "Optimizer"
        case .map: "Map"
        case .pack: "Pack"
        case .outline: "Outline"
        case .learn: "Learn"
        case .artifacts: "Artifacts"
        case .diagnostics: "Diagnostics"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .events: "list.bullet.rectangle"
        case .clients: "desktopcomputer"
        case .compression: "arrow.down.right.and.arrow.up.left"
        case .context: "gauge.with.dots.needle.50percent"
        default: section.symbol
        }
    }

    var group: String {
        switch self {
        case .overview, .events, .clients, .compression, .context: "Insights"
        case .tools, .mcp, .optimizer: "Integrations"
        case .map, .pack, .outline, .learn, .artifacts: "Context"
        case .diagnostics: "System"
        }
    }

    var page: ActivityPage? {
        switch self {
        case .overview: .overview
        case .events: .events
        case .clients: .clients
        case .compression: .compression
        case .context: .context
        default: nil
        }
    }

    var section: WorkspaceSection {
        switch self {
        case .overview, .events, .clients, .compression, .context: .activity
        case .tools: .tools
        case .mcp: .mcp
        case .optimizer: .optimizer
        case .map: .map
        case .pack: .pack
        case .outline: .outline
        case .learn: .learn
        case .artifacts: .artifacts
        case .diagnostics: .diagnostics
        }
    }

    /// ⌘1–⌘9 for the first nine destinations, ⌘0 for Diagnostics; the rest have none.
    var shortcut: Int? {
        if self == .diagnostics { return 0 }
        guard let index = Self.allCases.firstIndex(of: self) else { return nil }
        return index < 9 ? index + 1 : nil
    }

    /// Destinations in sidebar order, grouped under their labels.
    static var groups: [(title: String, destinations: [Self])] {
        var result: [(title: String, destinations: [Self])] = []
        for item in allCases {
            if result.last?.title == item.group {
                result[result.count - 1].destinations.append(item)
            } else {
                result.append((item.group, [item]))
            }
        }
        return result
    }

    /// The destination on screen; nil on Settings, which lives at the foot of the sidebar.
    static func current(section: WorkspaceSection, page: ActivityPage) -> Self? {
        if section == .settings { return nil }
        if section == .activity { return allCases.first { $0.page == page } ?? .overview }
        return allCases.first { $0.section == section && $0.page == nil } ?? .overview
    }
}

private final class SidebarDisclosure: ObservableObject {
    @Published var foldedGroups: Set<String> = []
}

/// One-level sidebar with live figures beside each destination and a status card at the foot.
struct WorkspaceSidebar: View {
    @ObservedObject var state: WorkspaceState
    @ObservedObject var activity: ActivityState
    @ObservedObject var month: ActivityState
    @ObservedObject var dashboard: DashboardState
    let selection: Namespace.ID
    /// Collapsed to icons; names and shortcuts move to the tooltips.
    var rail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @FocusState private var focusedDestination: SidebarDestination?
    @StateObject private var disclosure = SidebarDisclosure()

    private var current: SidebarDestination? { .current(section: state.section, page: dashboard.page) }

    /// Whether one of Activity's pages is open.
    private var activityOpen: Bool { current?.page != nil }

    /// Figures follow the Activity range control (7 or 30 days).
    private var period: ActivityState { dashboard.range == 30 ? month : activity }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Destinations scroll when the window is short; status and Settings stay pinned at the foot.
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 1) {
                    if rail {
                        railGroups
                    } else {
                        ForEach(Array(SidebarDestination.groups.enumerated()), id: \.offset) { index, group in
                            let folded = disclosure.foldedGroups.contains(group.title)
                            Button {
                                if folded {
                                    disclosure.foldedGroups.remove(group.title)
                                } else {
                                    disclosure.foldedGroups.insert(group.title)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(group.title).tracking(0.44)
                                    Image(systemName: folded ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                                .font(KedvioFont.footnote.weight(.medium))
                                .modifier(SidebarAccessory())
                                .padding(.leading, 8)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .modifier(RowHover())
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(folded ? "Collapsed" : "Expanded")
                            .padding(.top, index == 0 ? 2 : 10)
                            if folded {
                                if let current, current.group == group.title { row(current) }
                            } else if group.title == "Insights" {
                                activityTree(group.destinations)
                            } else {
                                ForEach(group.destinations) { row($0) }
                            }
                        }
                    }
                }
                .animation(KedvioMotion.animation(.selection, reduceMotion: reduceMotion), value: current)
                .padding(.horizontal, rail ? 8 : 10)
                .padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(rail ? .never : .automatic)
            UpdateButton(state: state, iconOnly: rail) { state.openSettings(.updates) }
                .padding(.horizontal, rail ? 8 : 10)
                .padding(.top, 8).padding(.bottom, 4)
            status
            // The Settings bar matches the page footer: same height, full-width line on one level.
            Rectangle().fill(KedvioTheme.hairline).frame(height: 1)
            Button {
                state.settingsSection = .general
                state.section = .settings
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").font(KedvioFont.glyph)
                        .modifier(SidebarAccessory(selected: state.section == .settings))
                        .frame(width: 16).frame(maxWidth: rail ? .infinity : nil)
                    if !rail {
                        // Unselected, it takes the row's ink, which brightens on hover.
                        Text("Settings")
                            .fontWeight(state.section == .settings ? .medium : .regular)
                            .foregroundStyle(state.section == .settings ? AnyShapeStyle(KedvioTheme.ink) : AnyShapeStyle(.foreground))
                        Spacer()
                        Keycap("⌘,")
                    }
                }
                .font(KedvioFont.body)
                .padding(.horizontal, 9).frame(height: KedvioTheme.Metric.sidebarRow)
                .modifier(RowHover())
                .padding(.horizontal, 8)
                .frame(height: KedvioTheme.Metric.bar - 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .help("Settings  ⌘,")
            .accessibilityAddTraits(state.section == .settings ? .isSelected : [])
        }
        .animation(KedvioMotion.animation(.selection, reduceMotion: reduceMotion), value: state.section == .settings)
        // The sidebar's counts need RTK's commands for the same report, whichever page is open:
        // a refresh from Optimizer or MCP servers would otherwise leave Events at folds only.
        .task(id: period.report?.checkedAt) {
            guard let report = period.report, dashboard.sourceDate != report.checkedAt else { return }
            await dashboard.loadSources(for: report) { period.report?.checkedAt == report.checkedAt }
        }
    }

    /// Every page as an icon, a rule between groups.
    private var railGroups: some View {
        ForEach(Array(SidebarDestination.groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Rectangle().fill(KedvioTheme.hairline).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 5) }
            ForEach(group.destinations) { row($0) }
        }
    }

    /// Activity and its four pages hang from one parent on a guide line.
    private func activityTree(_ pages: [SidebarDestination]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Button {
                select(.overview)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2")
                        .font(KedvioFont.glyph)
                        .modifier(SidebarAccessory(selected: activityOpen))
                        .frame(width: 16)
                    Text("Activity")
                    Spacer(minLength: 4)
                }
                // The parent of the open page: emphasised, without the selection fill its child has.
                .sidebarRow(selected: false, emphasized: activityOpen, height: KedvioTheme.Metric.sidebarRow, selection: selection)
            }
            .buttonStyle(.plain)
            .help("Activity overview")
            VStack(alignment: .leading, spacing: 1) {
                ForEach(pages) { page in
                    row(page, child: true)
                }
            }
            .padding(.leading, 6)
            .overlay(alignment: .leading) { Rectangle().fill(KedvioTheme.line).frame(width: 1) }
            .padding(.leading, 16)
        }
    }

    /// "Kedvio CLI 0.4.13": one quiet line that says whether the command line answered and which
    /// version it is; the dot says it's healthy.
    private var status: some View {
        let text =
            state.missingCLI
            ? "Kedvio CLI · not installed"
            : state.issue != nil
                ? "Kedvio CLI · unavailable"
                : state.loading
                    ? "Kedvio CLI · checking" : state.catalogue.isEmpty ? "Kedvio CLI" : "Kedvio CLI " + (state.cliVersion ?? "· ready")
        return HStack(spacing: 8) {
            let tint =
                state.missingCLI
                ? KedvioTheme.inkFaint
                : state.issue != nil
                    ? KedvioTheme.danger : state.loading || state.catalogue.isEmpty ? KedvioTheme.inkFaint : KedvioTheme.signal
            Group {
                if state.issue != nil && !state.missingCLI {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                } else {
                    Circle().frame(width: 7, height: 7)
                }
            }
            .foregroundStyle(tint)
            .background(
                Circle().fill(state.issue == nil && !state.catalogue.isEmpty ? KedvioTheme.signalSoft : .clear).frame(width: 13, height: 13)
            )
            if !rail { Text(text).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1) }
        }
        .padding(.horizontal, rail ? 0 : 17)
        .frame(maxWidth: rail ? .infinity : nil)
        .frame(height: 30)
        .contentShape(Rectangle())
        .help(text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private func row(_ destination: SidebarDestination, child: Bool = false) -> some View {
        let selected = destination == current
        let shortcut = destination.shortcut
        return Button {
            select(destination)
        } label: {
            // A child has no icon to space, so "Compression" fits beside its figure when narrow.
            HStack(spacing: child ? 0 : 8) {
                if !child {
                    Image(systemName: destination.symbol)
                        .font(KedvioFont.glyph)
                        .modifier(SidebarAccessory(selected: selected))
                        .frame(width: 16).frame(maxWidth: rail ? .infinity : nil)
                        .accessibilityLabel(destination.title).accessibilityHidden(!rail)
                }
                if !rail {
                    Text(destination.title)
                    Spacer(minLength: 4)
                    trailing(destination)
                }
            }
            .sidebarRow(selected: selected, emphasized: selected, height: child ? 26 : KedvioTheme.Metric.sidebarRow, selection: selection)
        }
        .buttonStyle(.plain)
        .focused($focusedDestination, equals: destination)
        .focusEffectDisabled()
        .overlay {
            if focusedDestination == destination {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .inset(by: -2)
                    .stroke(KedvioTheme.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(shortcut.map { "\(destination.title)  ⌘\($0)" } ?? destination.title)
    }

    @ViewBuilder private func trailing(_ destination: SidebarDestination) -> some View {
        let report = period.report
        switch destination {
        case .overview:
            // Counts show only above zero: a column of zeros on a fresh install is noise.
            if let tokens = report?.tokensSaved(rtk: dashboard.sources?.rtkSavedByDay ?? [:]), tokens > 0 {
                detail(KedvioFormat.compact(tokens))
            }
        case .events:
            // The same rows the Events page lists by default: Kedvio's folds plus RTK's commands,
            // without rewrites or tool calls, which have their own views there.
            if let report {
                let folds = report.recordedEvents.map { $0.filter { !$0.isHook && !$0.isToolCall }.count } ?? report.eventCount
                let rtk =
                    dashboard.sources?.rtkCommands(in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt)?.count
                    ?? 0
                if folds + rtk > 0 { detail((folds + rtk).usFormatted()) }
            }
        case .clients:
            if let events = report?.recordedEvents, !events.isEmpty {
                detail(Set(events.map(\.clientName)).count.usFormatted())
            }
        case .compression:
            if let reduction = report?.outputReduction {
                detail(reduction.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us)))
            }
        case .tools:
            let issues = state.catalogue.filter { ToolsLogic.problem($0) != nil }.count
            if issues > 0 {
                detail("\(issues)", tint: KedvioTheme.warning)
                    .accessibilityLabel("\(issues) need review")
            } else if case let active = state.catalogue.filter({ $0.isActive }).count, active > 0 {
                detail(active.usFormatted())
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func detail(_ text: String, tint: Color? = nil) -> some View {
        let label = Text(text).font(KedvioFont.caption).monospacedDigit()
        if let tint { label.foregroundStyle(tint) } else { label.modifier(SidebarAccessory()) }
    }

    private func select(_ destination: SidebarDestination) {
        state.section = destination.section
        if let page = destination.page { dashboard.navigate(to: page) }
    }
}

extension Tool {
    /// In use in at least one client.
    var isActive: Bool { states.keys.contains { isActive(in: $0) } }
}

extension ActivityReport {
    /// Share of observed input bytes removed before reaching the model, when every observed day reports bytes.
    var outputReduction: Double? {
        let observed = days.filter { $0.events > 0 }
        let inputs = observed.compactMap(\.inputBytes)
        let outputs = observed.compactMap(\.outputBytes)
        guard !observed.isEmpty, inputs.count == observed.count, outputs.count == observed.count else { return nil }
        let input = inputs.reduce(0.0) { $0 + Double($1) }
        guard input > 0 else { return nil }
        return 1 - outputs.reduce(0.0) { $0 + Double($1) } / input
    }
}

/// ⌘1–⌘9 for the first nine destinations and ⌘0 for Diagnostics; the rest have no shortcut.
struct DestinationShortcut: ViewModifier {
    let number: Int?
    func body(content: Content) -> some View {
        if let number {
            content.keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
        } else {
            content
        }
    }
}
