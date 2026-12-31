import SwiftUI

/// One `kedvio map` run, read from the text digest itself: the CLI fits its text and JSON forms to
/// the token budget separately, so a list from the JSON would not match the digest beside it.
struct MapReport {
    struct Module: Identifiable {
        let path: String
        let rank: Double
        var signature: String?
        var imports = 0
        var id: String { path }
    }
    /// The text an agent reads, and the budget it was built for.
    let digest: String
    let budget: Int
    let totalModules: Int
    let omittedModules: Int
    private(set) var modules: [Module] = []
    /// Source files the CLI left out for being too large to read.
    private(set) var tooLarge = 0

    /// Nil when the text doesn't start with the CLI's `… N shown, N omitted (N total).` line.
    init?(digest: String, budget: Int) {
        let lines = digest.split(whereSeparator: \.isNewline)
        guard let counts = lines.first?.wholeMatch(of: /.*: \d+ shown, (\d+) omitted \((\d+) total\)\./),
            let omitted = Int(counts.1), let total = Int(counts.2)
        else { return nil }
        self.digest = digest
        self.budget = budget
        omittedModules = omitted
        totalModules = total
        for line in lines.dropFirst() {
            if let left = line.prefixMatch(of: /Left out (\d+) source files? too large to read/) {
                tooLarge = Int(left.1) ?? 0
            } else if line.hasPrefix("\""), let end = line.range(of: "\" rank=", options: .backwards),
                let path = try? JSONDecoder().decode(String.self, from: Data((line[..<end.lowerBound] + "\"").utf8))
            {
                modules.append(Module(path: path, rank: Double(line[end.upperBound...]) ?? 0))
            } else if !modules.isEmpty {
                let detail = line.drop { $0 == " " }
                let last = modules.count - 1
                if detail.hasPrefix("imports: [") {
                    let paths = try? JSONDecoder().decode([String].self, from: Data(detail.dropFirst(9).utf8))
                    modules[last].imports += paths?.count ?? 0
                } else if let more = detail.wholeMatch(of: /\+(\d+) (imports|declarations) omitted/) {
                    if more.2 == "imports" { modules[last].imports += Int(more.1) ?? 0 }
                } else if modules[last].signature == nil {
                    modules[last].signature = String(detail)
                }
            }
        }
    }
}

@MainActor
final class MapState: ContextRun<MapReport> {
    @Published var workspace = ContextWorkspace.initial { didSet { if workspace != oldValue { forget() } } }
    @Published var focus = ""
    @Published var maxTokens = "4000" {
        didSet {
            let clean = digits(maxTokens)
            if clean != maxTokens { maxTokens = clean }
        }
    }
    var canRun: Bool { !workspace.trimmed.isEmpty && (Int(maxTokens) ?? 0) > 0 }

    /// `map <folder> --max-tokens N [--focus file]`.
    nonisolated static func arguments(workspace: String, focus: String, maxTokens: String) -> [String] {
        var args = ["map", workspace, "--max-tokens", maxTokens]
        let focus = focus.trimmed
        if !focus.isEmpty { args += ["--focus", focus] }
        return args
    }

    var arguments: [String] { Self.arguments(workspace: workspace, focus: focus, maxTokens: maxTokens) }

    func run() {
        guard canRun else { return }
        guard let folder = ContextPath.folder(workspace) else {
            load = .failed(ContextPath.missing(workspace))
            return
        }
        ContextWorkspace.remember(folder)
        // The CLI gets no shell, so `~` must be expanded here.
        let args = Self.arguments(workspace: folder, focus: focus, maxTokens: maxTokens)
        let budget = Int(maxTokens) ?? 0
        launch {
            let text = String(decoding: try await KedvioCLI.run(args, timeout: .heavy), as: UTF8.self)
            guard let report = MapReport(digest: text, budget: budget) else {
                throw CLIError(.decoding, message: "Kedvio couldn't read the CLI's `kedvio map` output. Update Kedvio or the CLI.")
            }
            return report
        }
    }
}

/// Map: rank a workspace's modules by how much other code uses them and produce a compact digest.
struct MapView: View {
    static let title = "Map"
    @ObservedObject var state: MapState
    /// Both result cards scroll inside the same height so the pair ends on one line.
    private var resultHeight: CGFloat {
        let rows = state.load.value?.modules.count ?? 0
        return min(ContextMetric.mapList, max(96, CGFloat(rows) * 52))
    }

    var body: some View {
        KedvioPage(
            title: "Workspace map", subtitle: ContextPath.subtitle("Rank modules by use and build a digest", in: state.workspace),
            inlineAction: AnyView(
                ContextToolRunButton(
                    title: state.load.value == nil ? "Generate map" : "Generate again", busy: state.load.isLoading, disabled: !state.canRun,
                    symbol: "map",
                    prominent: state.load.value == nil
                ) { state.run() }
            )
        ) {
            EmptyView()
        } content: {
            KedvioCard(nil, padding: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    ContextWorkspacePicker(path: $state.workspace)
                    HStack(alignment: .bottom, spacing: 8) {
                        LabeledField(label: "Focus", text: $state.focus, prompt: "src/…", mono: true)
                            .frame(maxWidth: 320)
                        LabeledField(label: "Max tokens", text: $state.maxTokens, prompt: "4000", width: ContextMetric.fieldS)
                    }
                }
            }
            switch state.load {
            case .idle:
                ContextPlaceholder(
                    title: "No map yet",
                    detail:
                        "Ranks the folder's Rust, TypeScript, JavaScript, Python and Swift modules by how much the rest of the code uses them, with their main signatures, and writes a digest that fits the token budget. Nothing is written.",
                    action: state.workspace.trimmed.isEmpty ? "Choose folder" : nil,
                    perform: { choosePath(into: $state.workspace) },
                    footnote: state.workspace.trimmed.isEmpty
                        ? "Or paste a path in the Workspace field above"
                        : state.canRun ? "Press ⌘↩ or Generate map above" : "Set a token budget above to start")
            case .loading:
                ContextToolProgress(label: "Ranking modules…", cancel: state.cancel)
            case .failed(let message):
                ContextPlaceholder(
                    title: "Couldn't generate the map", detail: message,
                    action: "Choose folder", perform: { choosePath(into: $state.workspace) })
            case .loaded(let report) where report.totalModules == 0:
                ContextPlaceholder(
                    title: "Nothing to map here",
                    detail: report.tooLarge > 0
                        ? "\(report.tooLarge == 1 ? "The only source file here is" : "All \(report.tooLarge.usFormatted()) source files here are") too large to read."
                        : "Map reads Rust, TypeScript, JavaScript, Python and Swift files, and found none in this folder\(state.focus.trimmed.isEmpty ? "" : " and focus path").",
                    action: "Choose folder", perform: { choosePath(into: $state.workspace) })
            case .loaded(let report):
                let top = report.modules.map(\.rank).max() ?? 1
                // ponytail: equal ranks make every bar full, which says nothing, so hide them.
                let ranked = top > (report.modules.map(\.rank).min() ?? top)
                AdaptivePair(breakpoint: KedvioTheme.Layout.table) {
                    KedvioCard("Ranked modules", flush: true) {
                        Text("\(report.modules.count.usFormatted()) of \(report.totalModules.usFormatted())")
                            .frame(height: KedvioTheme.Metric.controlSmall)
                    } content: {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(report.modules.enumerated()), id: \.element.id) { index, module in
                                    CardRow(first: index == 0) {
                                        Text("\(index + 1)").font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                                            .frame(width: ContextMetric.rankColumn, alignment: .leading)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(module.path).help(module.path).font(KedvioFont.mono).lineLimit(1).truncationMode(.head)
                                            Text(module.signature ?? Self.importsLabel(module.imports))
                                                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                                                .lineLimit(1).truncationMode(.tail)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        if ranked {
                                            ShareBar(value: module.rank / max(top, 0.0001), height: 4).frame(width: ContextMetric.rankBar)
                                        }
                                    }
                                }
                            }
                        }
                        .keyboardScrolls()
                        .frame(minWidth: 0, idealWidth: 320, maxWidth: .infinity)
                        .frame(height: resultHeight)
                        .overlay {
                            if report.modules.isEmpty {
                                Text("No ranked modules. Check the workspace and focus path.")
                                    .font(KedvioFont.caption)
                                    .foregroundStyle(KedvioTheme.inkSecondary)
                                    .padding()
                            }
                        }
                    }
                } trailing: {
                    digestCard(report)
                }
            }
        } footer: {
            Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
            CommandChip(
                command: KedvioCLI.display(
                    MapState.arguments(workspace: ContextPath.footer(state.workspace), focus: state.focus, maxTokens: state.maxTokens)))
            Spacer()
            FooterNote("Read-only · nothing is written")
        }
    }

    nonisolated static func importsLabel(_ count: Int) -> String {
        count == 1 ? "1 import" : "\(count.usFormatted()) imports"
    }

    private func digestCard(_ report: MapReport) -> some View {
        let tokens = (report.digest.utf8.count + 3) / 4
        return KedvioCard("Digest") {
            HStack(spacing: KedvioTheme.Space.m) {
                Text("≈\(KedvioFormat.compact(tokens)) of \(report.budget.usFormatted()) tokens").monospacedDigit()
                // The result's next step is the one filled button.
                Button {
                    Pasteboard.copy(report.digest)
                } label: {
                    Label("Copy digest", systemImage: "doc.on.doc")
                }
                .buttonStyle(.kedvioPrimary).controlSize(.small)
            }
            .help("Copy the text digest an agent reads")
        } content: {
            VStack(spacing: KedvioTheme.Space.m) {
                ContextBudgetBar(value: Double(tokens) / Double(max(report.budget, 1)))
                Text(
                    "\(report.modules.count.usFormatted()) \(report.modules.count == 1 ? "module" : "modules") fit · \(report.omittedModules.usFormatted()) left out"
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView([.vertical, .horizontal]) {
                    Text(report.digest).font(KedvioFont.mono).foregroundStyle(KedvioTheme.inkSecondary)
                        .textSelection(.enabled)
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(KedvioTheme.Space.l)
                }
                .keyboardScrolls()
                .background(
                    KedvioTheme.surfaceSunken,
                    in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
            }
            .frame(height: resultHeight)
        }
    }
}
