import SwiftUI

/// `outline <file> --json`: a source file's declarations with line ranges.
struct OutlineReport: Decodable {
    struct Symbol: Decodable, Identifiable {
        let startLine: Int
        let endLine: Int
        let kind: String
        let signature: String
        var doc: String? = nil
        var id: String { "\(startLine)-\(signature)" }

        /// "L8" for one line, "L8–16" for a range.
        var lines: String { startLine == endLine ? "L\(startLine)" : "L\(startLine)–\(endLine)" }
    }
    let filePath: String
    let language: String
    let totalLines: Int
    let totalBytes: Int
    let symbols: [Symbol]

    /// Estimated tokens of the whole file and of the outline an agent gets, both bytes ÷ 4.
    /// The outline is measured as the CLI prints it: a heading, comments and line numbers.
    var outlineTokens: Int {
        let size = String(format: "%.1f", Double(totalBytes) / 1024)
        let heading = "Outline for \(filePath) (\(totalLines) lines, \(size) KB, \(language)):\n\n"
        return symbols.reduce(heading.utf8.count) { total, symbol in
            let comment = symbol.doc.map { "  /// \($0)\n".utf8.count } ?? 0
            let line = String(format: "  L%03d-L%03d: ", symbol.startLine, symbol.endLine).utf8.count + symbol.signature.utf8.count + 1
            return total + comment + line
        } / 4
    }
    var fileTokens: Int { totalBytes / 4 }

    /// The CLI's kind ids in sentence case: `function` → Function.
    static func kindLabel(_ kind: String) -> String {
        let words = kind.split(separator: "_").map(String.init).joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// How many earlier symbols contain each one by line range: 0 for top level, 1 for a member…
    var depths: [Int] {
        // The CLI lists symbols by start line, so one that ended above can't contain a later one.
        var open: [Symbol] = []
        return symbols.map { symbol in
            open.removeAll { $0.endLine < symbol.startLine }
            let depth = open.filter { $0.startLine <= symbol.startLine && $0.endLine >= symbol.endLine }.count
            if symbol.endLine > symbol.startLine { open.append(symbol) }
            return depth
        }
    }

    /// Every signature with its line, one per line, for the clipboard.
    var clipboardText: String {
        symbols.map { "\($0.lines)\t\($0.signature)" }.joined(separator: "\n")
    }
}

@MainActor
final class OutlineState: ContextRun<OutlineReport> {
    @Published var path = "" { didSet { if path != oldValue { forget() } } }
    @Published var typesOnly = false

    var canRun: Bool { !path.trimmed.isEmpty }

    nonisolated static func arguments(path: String, typesOnly: Bool) -> [String] {
        ["outline", path, "--json"] + (typesOnly ? ["--types-only"] : [])
    }

    func run() {
        guard canRun else { return }
        guard let file = ContextPath.folder(path, directory: false) else {
            load = .failed(ContextPath.missing(path, directory: false))
            return
        }
        // The CLI gets no shell, so `~` must be expanded here.
        let args = Self.arguments(path: file, typesOnly: typesOnly)
        launch { try await KedvioCLI.decode(OutlineReport.self, args, timeout: .slowRead) }
    }
}

/// Outline: types, functions and signatures with line numbers.
struct OutlineView: View {
    static let title = "Outline"
    @ObservedObject var state: OutlineState

    var body: some View {
        KedvioPage(
            title: "Symbol outline",
            subtitle: state.path.trimmed.isEmpty
                ? "Inspect signatures and line ranges in a source file."
                : "Signatures and line ranges in \((state.path.trimmed as NSString).lastPathComponent).",
            inlineAction: AnyView(
                ContextToolRunButton(
                    title: "Outline", busy: state.load.isLoading, symbol: "list.bullet.indent",
                    prominent: state.load.value == nil
                ) {
                    if !state.canRun {
                        guard let file = PathPicker.choose(directory: false) else { return }
                        state.path = file
                    }
                    state.run()
                }
            )
        ) {
            EmptyView()
        } content: {
            ContextToolInputs {
                ContextWorkspacePicker(path: $state.path, label: "File", directory: false)
            } fields: {
                SegmentedChoice(options: [("All symbols", false), ("Types only", true)], selection: $state.typesOnly)
                    .accessibilityLabel("Symbols")
                    .onChange(of: state.typesOnly) { _, _ in
                        if state.load.value != nil || state.load.isLoading { state.run() }
                    }
            }
            switch state.load {
            case .idle:
                ContextPlaceholder(
                    title: "No file outlined",
                    detail:
                        "Lists a source file's types and functions with signatures and line ranges, without the bodies, and how many tokens that saves over reading the whole file.",
                    action: state.canRun ? nil : "Choose file",
                    perform: { choosePath(into: $state.path, directory: false) },
                    footnote: state.canRun ? "Press ⌘↩ or Outline above" : "A Swift, Rust, TypeScript, Python or other source file")
            case .loading:
                ContextToolProgress(label: "Reading symbols…", cancel: state.cancel)
            case .failed(let message):
                ContextPlaceholder(
                    title: "Couldn't outline the file", detail: message,
                    action: "Choose file", perform: { choosePath(into: $state.path, directory: false) })
            case .loaded(let report) where report.symbols.isEmpty:
                ContextResultMessage(
                    message:
                        "No symbols in \((report.filePath as NSString).lastPathComponent) (\(languageName(report.language)), \(report.totalLines.usFormatted()) lines). Outline is for source files such as Swift, Rust, TypeScript or Python.",
                    symbol: "list.bullet.indent", empty: true)
            case .loaded(let report):
                let depths = report.depths
                savings(report)
                KedvioCard((report.filePath as NSString).lastPathComponent, flush: true) {
                    // The card above compares the tokens; the list header only counts.
                    Text("\(report.symbols.count.usFormatted()) symbols · \(report.totalLines.usFormatted()) lines")
                        .monospacedDigit()
                        .help(
                            "The outline's tokens against reading all \(report.totalLines.usFormatted()) lines of this \(languageName(report.language)) file"
                        )
                    Button {
                        Pasteboard.copy(report.clipboardText)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.kedvioGhostSmall)
                    .help("Copy every signature with its line number")
                } content: {
                    // ponytail: imports fold into one row; the tree's indent already says what each symbol is.
                    let imports = report.symbols.filter { $0.kind == "import" }
                    LazyVStack(spacing: 0) {
                        if !imports.isEmpty {
                            CardRow(first: true) {
                                Text(imports.count == 1 ? "1 import" : "\(imports.count.usFormatted()) imports")
                                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                                    .help(imports.map(\.signature).joined(separator: "\n"))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(
                                    imports.count == 1
                                        ? imports[0].lines
                                        : "L\(imports.map(\.startLine).min() ?? 1)–\(imports.map(\.startLine).max() ?? 1)"
                                )
                                .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary).monospacedDigit().fixedSize()
                            }
                        }
                        ForEach(Array(report.symbols.enumerated()).filter { $0.element.kind != "import" }, id: \.element.id) {
                            index, symbol in
                            let depth = min(depths[index], 3)
                            CardRow(first: index == 0 && imports.isEmpty) {
                                Text(symbol.signature).help(symbol.signature).font(KedvioFont.mono).lineLimit(1).truncationMode(.tail)
                                    .textSelection(.enabled)
                                    .foregroundStyle(depth == 0 ? KedvioTheme.ink : KedvioTheme.inkSecondary)
                                    .padding(.leading, CGFloat(depth) * 16)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(symbol.lines)
                                    .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary).monospacedDigit().fixedSize()
                            }
                        }
                    }
                }
            }
        } footer: {
            Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
            CommandChip(
                command: KedvioCLI.display(
                    OutlineState.arguments(
                        path: ContextPath.footer(state.path).replacingOccurrences(of: "<folder>", with: "<file>"),
                        typesOnly: state.typesOnly
                    ).filter { $0 != "--json" }))
            Spacer()
            FooterNote("Read-only · nothing is written")
        }
    }

    /// Outline's centrepiece: the tokens not read, and the whole file against its outline.
    private func savings(_ report: OutlineReport) -> some View {
        let whole = max(report.fileTokens, 1)
        return KedvioCard(nil) {
            HStack(alignment: .center, spacing: KedvioTheme.Space.xxl) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("~" + KedvioFormat.compact(max(report.fileTokens - report.outlineTokens, 0)))
                        .font(KedvioFont.metric).monospacedDigit().foregroundStyle(KedvioTheme.signal)
                    Text("tokens not read").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                }
                .frame(width: 140, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    bar("Whole file", "≈" + KedvioFormat.compact(report.fileTokens), 1, KedvioTheme.hairlineStrong)
                    bar(
                        "Outline", "≈" + KedvioFormat.compact(report.outlineTokens), Double(report.outlineTokens) / Double(whole),
                        KedvioTheme.signal)
                }
            }
        }
    }

    private func bar(_ label: String, _ value: String, _ share: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).foregroundStyle(KedvioTheme.inkSecondary)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(KedvioTheme.ink)
            }
            .font(KedvioFont.caption)
            ContextBudgetBar(value: share, tint: tint)
        }
    }
}
