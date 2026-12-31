import AppKit
import SwiftUI

/// One thing ⌘K can open. Nothing here changes a client: those rows open the page that reviews the change.
struct SearchItem: Identifiable {
    enum Group: String {
        case pages = "Pages"
        case settings = "Settings"
        case tools = "Tools and clients"
        case actions = "Actions"
        case events = "Events"
    }
    enum Target {
        case page(SidebarDestination)
        case settings(SettingsSection)
        case tools
        case client(Client)
        case events(String)
        case refresh, checkForUpdates, showData, setup
    }

    let group: Group
    let title: String
    var detail = ""
    var symbol = "gearshape"
    /// Shown as a keycap: the key that opens it without search.
    var shortcut: String?
    /// Other words people use for it, lowercase.
    var keywords = ""
    let target: Target

    var id: String { group.rawValue + "/" + title }

    /// How well the typed words fit, best first: the whole title, its start, a word in it, a related word,
    /// then any part of the title. Nil when a word fits nowhere.
    func rank(_ words: [String]) -> Int? {
        let name = Self.plain(title)
        let related = Self.plain(keywords + " " + detail)
        let starts = { (text: String, word: String) in
            text.split { !$0.isLetter && !$0.isNumber && $0 != "." }.contains { $0.hasPrefix(word) }
        }
        if name == words.joined(separator: " ") { return -1 }
        var total = 0
        for word in words {
            if name.hasPrefix(word) { continue }
            if starts(name, word) {
                total += 1
            } else if starts(related, word) {
                total += 2
            } else if word.count > 1, name.contains(word) {
                total += 3
            } else {
                return nil
            }
        }
        return total
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// What `query` finds, grouped, the best group first. Before typing: every page, then the actions.
    static func results(for query: String, in items: [SearchItem]) -> [SearchItem] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return items.filter { $0.group == .pages || $0.group == .actions } }
        let words = plain(text).split(whereSeparator: \.isWhitespace).map(String.init)
        let hits = items.enumerated()
            .compactMap { index, item in item.rank(words).map { (rank: $0, index: index, item: item) } }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map(\.item)
        var groups: [Group] = []
        for hit in hits where !groups.contains(hit.group) { groups.append(hit.group) }
        return groups.flatMap { group in hits.filter { $0.group == group } }
            + [
                SearchItem(
                    group: .events, title: "Search events for “\(text)”", detail: "Opens Events with this search",
                    symbol: "list.bullet.rectangle", target: .events(text))
            ]
    }

    /// Everything but the events row, in the order it is listed. Settings titles match the rows in `WorkspaceSettings`.
    @MainActor static func all(tools: [Tool]) -> [SearchItem] {
        SidebarDestination.allCases.map { page in
            SearchItem(
                group: .pages, title: page.title, detail: page.group, symbol: page.symbol,
                shortcut: page.shortcut.map { "⌘\($0)" }, keywords: page.searchWords, target: .page(page))
        }
            + [
                SearchItem(
                    group: .pages, title: WorkspaceSettings.title, shortcut: "⌘,", keywords: "preferences options",
                    target: .settings(.general))
            ]
            + [
                setting("Theme", .general, "dark light appearance mode"),
                setting("Open at login", .general, "startup launch start"),
                setting("Show in the menu bar", .general, "icon"),
                setting("Get started", .general, "checklist"),
                setting("Record savings", .measurement, "metrics privacy recording"),
                setting("Stored events", .measurement, "history file metrics.jsonl"),
                setting("Codex transcripts", .measurement, "reading consent"),
                setting("Claude Code transcripts", .measurement, "reading consent"),
                setting("Keep for", .savedOutputs, "saved outputs artifacts retention days delete"),
                setting("Use at most", .savedOutputs, "saved outputs artifacts storage space limit MB"),
                setting("Kedvio CLI", .updates, "version upgrade"),
                setting("Catalogue tools", .updates, "upgrade"),
                setting("Local data", .about, "folder files"),
                setting("Remove Kedvio integrations", .uninstall, "delete"),
            ]
            + tools.map {
                SearchItem(group: .tools, title: $0.name, detail: "Open in Tools", symbol: "shippingbox", keywords: $0.id, target: .tools)
            }
            + Client.allCases.map {
                SearchItem(
                    group: .tools, title: $0.rawValue, detail: "Events from this client", symbol: "desktopcomputer",
                    keywords: "agent", target: .client($0))
            }
            + [
                SearchItem(
                    group: .actions, title: "Refresh everything", detail: "Reads your data again", symbol: "arrow.clockwise",
                    keywords: "reload update", target: .refresh),
                SearchItem(
                    group: .actions, title: "Check for updates", detail: "Asks GitHub, changes nothing", symbol: "arrow.down.circle",
                    keywords: "version upgrade", target: .checkForUpdates),
                SearchItem(
                    group: .actions, title: "Show local data in Finder", symbol: "folder", keywords: "files open", target: .showData),
                SearchItem(
                    group: .actions, title: "Run setup again", detail: "Opens the welcome steps", symbol: "play",
                    keywords: "onboarding install", target: .setup),
            ]
    }

    private static func setting(_ title: String, _ section: SettingsSection, _ keywords: String) -> SearchItem {
        SearchItem(group: .settings, title: title, detail: "Settings, \(section.rawValue)", keywords: keywords, target: .settings(section))
    }
}

extension SidebarDestination {
    fileprivate var searchWords: String {
        switch self {
        case .overview: "savings home dashboard"
        case .events: "history log commands folds"
        case .clients: "agents codex claude opencode"
        case .compression: "reduction folds benchmark"
        case .context: "transcripts sessions tokens usage"
        case .tools: "install update catalogue remove"
        case .mcp: "connect"
        case .optimizer: "rewrite hook prompt"
        case .map: "repository repo overview"
        case .pack: "bundle files export"
        case .outline: "signatures structure"
        case .learn: "guidelines agents.md claude.md"
        case .artifacts: "originals storage prune expand"
        case .diagnostics: "doctor health problems errors"
        }
    }
}

@MainActor
final class SearchState: ObservableObject {
    @Published private(set) var isOpen = false
    @Published var query = "" { didSet { update() } }
    @Published private(set) var results: [SearchItem] = []
    @Published private(set) var index = 0
    /// Counts arrow-key moves, so the list scrolls for the keyboard and stays put under the pointer.
    @Published private(set) var keyMoves = 0
    var items: [SearchItem] = [] { didSet { if isOpen { update() } } }
    var choose: (SearchItem) -> Void = { _ in }

    private var monitor: Any?
    private var pointer = NSPoint.zero

    var selected: SearchItem? { results.indices.contains(index) ? results[index] : nil }

    func toggle() { isOpen ? close() : open() }

    func open() {
        // A sheet is waiting for an answer, and the panel would open underneath it.
        guard !isOpen, let window = NSApp.keyWindow ?? NSApp.mainWindow, !window.isSheet, window.attachedSheet == nil else { return }
        // A field on the page, such as Events' search, keeps the keyboard unless it lets go first.
        window.makeFirstResponder(nil)
        query = ""
        pointer = NSEvent.mouseLocation
        isOpen = true
        // Read ahead of the page's own shortcuts: Events uses Esc for Back.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            let code = event.keyCode
            let number = event.windowNumber
            let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
            let used = MainActor.assumeIsolated {
                guard let self, let window, plain, number == window.windowNumber,
                    // An input method is composing: these keys belong to it.
                    (window.firstResponder as? NSTextView)?.hasMarkedText() != true
                else { return false }
                return self.press(code)
            }
            return used ? nil : event
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Esc, Return, keypad Enter, down and up. Any other key goes to the field.
    func press(_ code: UInt16) -> Bool {
        switch code {
        case 53: close()
        case 36, 76: run(selected)
        case 125: move(1)
        case 126: move(-1)
        default: return false
        }
        return true
    }

    func run(_ item: SearchItem?) {
        guard let item else { return }
        close()
        choose(item)
    }

    /// Rows sliding under a still pointer also report a hover; only a pointer that moved selects.
    func hover(_ item: SearchItem) {
        guard NSEvent.mouseLocation != pointer, let row = results.firstIndex(where: { $0.id == item.id }) else { return }
        pointer = NSEvent.mouseLocation
        if index != row { index = row }
    }

    private func move(_ step: Int) {
        guard !results.isEmpty else { return }
        index = (index + step + results.count) % results.count
        pointer = NSEvent.mouseLocation
        keyMoves += 1
        if let selected { AccessibilityNotification.Announcement(selected.title).post() }
    }

    private func update() {
        results = SearchItem.results(for: query, in: items)
        index = 0
        pointer = NSEvent.mouseLocation
    }
}

/// The ⌘K panel over the whole window. It observes the search itself, so typing redraws only this.
struct SearchOverlay: View {
    @ObservedObject var search: SearchState
    @ObservedObject var workspace: WorkspaceState

    var body: some View {
        ZStack(alignment: .top) {
            if search.isOpen {
                Color.black.opacity(0.3)
                    .contentShape(Rectangle())
                    .onTapGesture { search.close() }
                    .accessibilityHidden(true)
                SearchPanel(search: search)
                    .padding(.horizontal, KedvioTheme.Space.xl)
                    .padding(.top, 84)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
        .kedvioAnimation(.hover, value: search.isOpen)
        .onAppear { search.items = SearchItem.all(tools: workspace.catalogue) }
        .onChange(of: workspace.lastChecked) { search.items = SearchItem.all(tools: workspace.catalogue) }
        // A shortcut such as ⌘2 or ⌘, changed the page underneath.
        .onChange(of: workspace.section) { search.close() }
        .onDisappear { search.close() }
    }
}

private struct SearchPanel: View {
    @ObservedObject var search: SearchState
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.inkTertiary)
                    .accessibilityHidden(true)
                TextField(
                    text: $search.query, prompt: Text("Search pages, settings, tools and events").foregroundStyle(KedvioTheme.inkTertiary)
                ) {
                    Text("Search Kedvio")
                }
                .textFieldStyle(.plain)
                .font(KedvioFont.body)
                .foregroundStyle(KedvioTheme.ink)
                .focused($focused)
                Button {
                    search.close()
                } label: {
                    Keycap("esc")
                }
                .buttonStyle(.plain).accessibilityLabel("Close search")
            }
            .padding(.horizontal, KedvioTheme.Space.xl)
            .frame(height: KedvioTheme.Metric.titleBar)
            line
            list
            line
            HStack(spacing: KedvioTheme.Space.xl) {
                hint(["↑", "↓"], "Move")
                hint(["↩"], "Open")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, KedvioTheme.Space.xl)
            .frame(height: KedvioTheme.Metric.controlLarge)
            .accessibilityHidden(true)
        }
        .background(KedvioTheme.surface, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(ControlEdge()) }
        .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
        .frame(maxWidth: 560)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search")
        .accessibilityAddTraits(.isModal)
        .onAppear { focused = true }
    }

    private var line: some View { Rectangle().fill(KedvioTheme.hairline).frame(height: 1) }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(search.results.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || search.results[index - 1].group != item.group {
                            Text(item.group.rawValue)
                                .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                                .id(item.group.rawValue)
                        }
                        row(item, selected: index == search.index)
                    }
                }
                .padding(KedvioTheme.Space.s)
            }
            .frame(height: 336)
            .onChange(of: search.keyMoves) {
                guard let item = search.selected else { return }
                // The first row brings its group title back with it.
                if search.index == 0 { proxy.scrollTo(item.group.rawValue, anchor: .top) } else { proxy.scrollTo(item.id) }
            }
            .onChange(of: search.query) {
                if let first = search.results.first { proxy.scrollTo(first.group.rawValue, anchor: .top) }
            }
        }
    }

    private func row(_ item: SearchItem, selected: Bool) -> some View {
        Button {
            search.run(item)
        } label: {
            HStack(spacing: 10) {
                Group {
                    if case .client(let client) = item.target {
                        ClientIcon(name: client.rawValue, size: 16)
                    } else {
                        Image(systemName: item.symbol).font(KedvioFont.body).foregroundStyle(KedvioTheme.inkTertiary)
                    }
                }
                .frame(width: 18)
                .accessibilityHidden(true)
                Text(item.title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                    .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Text(item.detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                Spacer(minLength: 0)
                if let shortcut = item.shortcut { Keycap(shortcut) }
            }
            .padding(.horizontal, 10)
            .frame(height: KedvioTheme.Metric.controlLarge)
            .background {
                if selected { RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous).fill(KedvioTheme.control) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onContinuousHover { phase in if case .active = phase { search.hover(item) } }
        .id(item.id)
    }

    private func hint(_ keys: [String], _ text: String) -> some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { Keycap($0) }
            Text(text).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        }
    }
}
