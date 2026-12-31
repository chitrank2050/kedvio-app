import SwiftUI

// Shared inputs, run state and result area for the Context tools (Map, Pack, Outline, Learn).
// Each page is the same three parts: an Inputs card, a result area with one anatomy
// (empty, running, result, error), and a footer with the equivalent command.

// MARK: - Metrics

/// Sizes of the Context tools, on the 4 pt grid.
enum ContextMetric {
    /// Short numeric fields: token budgets, commit counts.
    static let fieldS: CGFloat = 96
    /// Branch names, file names.
    static let fieldM: CGFloat = 160
    /// Paths and patterns.
    static let fieldL: CGFloat = 240
    /// Least height of a result before the first run's real height is known.
    static let resultHeight: CGFloat = 320
    /// Map's two result cards scroll inside this height, so the pair ends on one line.
    static let mapList: CGFloat = 360
    /// Rank number column in Map.
    static let rankColumn: CGFloat = 24
    /// Width of the relative-rank bar in Map.
    static let rankBar: CGFloat = 64
    /// Kind column in Outline, mode column in Pack.
    static let kindColumn: CGFloat = 72
    /// Line-range and token columns.
    static let numberColumn: CGFloat = 72
    /// Height of the budget meter (a capsule).
    static let meter: CGFloat = 6

    /// Every layout size here except the meter (6, the spec's capsule height); all on the 4 pt grid.
    static var all: [CGFloat] {
        [fieldS, fieldM, fieldL, resultHeight, mapList, rankColumn, rankBar, kindColumn, numberColumn]
    }
}

// MARK: - Run state

/// One user-started CLI run with its result: a page's state object subclasses this.
/// `launch` cancels any run in flight; `cancel` terminates the process (the runner sends SIGTERM,
/// then SIGKILL after 2 s) and puts back what was showing before.
@MainActor
class ContextRun<Value>: ObservableObject {
    @Published var load: LoadState<Value> = .idle
    /// When the current run started, for the elapsed time.
    @Published private(set) var started: Date?
    /// When the shown result arrived, for the header status.
    @Published private(set) var finished: Date?
    private var task: Task<Void, Never>?
    private var previous: LoadState<Value> = .idle

    /// What is on screen, or on its way, is about another file or folder than the one now in the field.
    func forget() {
        cancel()
        load = .idle
    }

    func launch(_ work: @escaping @MainActor @Sendable () async throws -> Value) {
        task?.cancel()
        if !load.isLoading { previous = load }
        load = .loading
        started = Date()
        task = Task { [weak self] in
            let outcome: LoadState<Value>
            do {
                outcome = .loaded(try await work())
            } catch is CancellationError {
                return
            } catch {
                outcome = .failed(CLIMessage.text(for: error))
            }
            guard !Task.isCancelled, let self else { return }
            self.load = outcome
            self.started = nil
            if outcome.value != nil { self.finished = Date() }
            self.task = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        load = previous
        started = nil
    }

    /// The header status for this run.
    var status: PageStatus {
        switch load {
        case .loading: .refreshing
        case .loaded: finished.map(PageStatus.checked) ?? .none
        default: .none
        }
    }
}

/// The state of a page-level side action (copy, save): idle, working, or the outcome.
enum ContextNotice: Equatable {
    case working(String)
    case done(String)
    case failed(String)

    var isWorking: Bool { if case .working = self { true } else { false } }
}

/// Asks for a folder (or a file) and fills `path`; folders are remembered for the other pages.
@MainActor func choosePath(into path: Binding<String>, directory: Bool = true) {
    guard let chosen = PathPicker.choose(directory: directory) else { return }
    path.wrappedValue = chosen
    if directory { ContextWorkspace.remember(chosen) }
}

enum ContextPath {
    /// The page's sentence, naming the folder it works on: "… for my-project." / "… from my-project."
    static func subtitle(_ sentence: String, in folder: String, from: Bool = false) -> String {
        let name = (folder.trimmed as NSString).lastPathComponent
        return name.isEmpty ? sentence + "." : "\(sentence) \(from ? "from" : "for") \(name)."
    }

    /// A path as people read it: the home folder as `~`.
    static func display(_ path: String, home: String = Home.path) -> String {
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// The typed workspace as a real folder path (`~` expanded, since the CLI gets no shell), or nil.
    static func folder(_ typed: String, directory: Bool = true) -> String? {
        let path = (typed.trimmed as NSString).expandingTildeInPath
        var isFolder: ObjCBool = false
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue == directory
        else { return nil }
        return path
    }

    static func missing(_ typed: String, directory: Bool = true) -> String {
        "There's no \(directory ? "folder" : "file") at \(display((typed.trimmed as NSString).expandingTildeInPath)). Choose one, or check the path."
    }

    /// The folder as a footer command shows it: `~` for home, unless it needs quotes, where the shell skips `~`.
    static func footer(_ workspace: String) -> String {
        let path = workspace.trimmed
        if path.isEmpty { return "<folder>" }
        return KedvioCLI.needsQuotes(path) ? (path as NSString).expandingTildeInPath : display(path)
    }
}

enum BudgetLevel: Equatable {
    case normal, warning, danger

    static func level(_ share: Double) -> BudgetLevel {
        share >= 0.95 ? .danger : share >= 0.8 ? .warning : .normal
    }

    var tint: Color {
        switch self {
        case .normal: KedvioTheme.dataMid
        case .warning: KedvioTheme.warning
        case .danger: KedvioTheme.danger
        }
    }
}

// MARK: - Text helpers

/// Keeps only ASCII digits, for numeric fields.
func digits(_ text: String) -> String {
    // Nine digits is past any real budget and always fits the CLI's number.
    String(text.filter { $0.isASCII && $0.isNumber }.prefix(9))
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Human names for the CLI's language ids (`type_script` → TypeScript).
func languageName(_ id: String) -> String {
    let known = [
        "type_script": "TypeScript", "java_script": "JavaScript", "rust": "Rust", "swift": "Swift", "python": "Python",
        "go": "Go", "tsx": "TSX", "jsx": "JSX", "generic": "Plain text", "c_sharp": "C#", "cpp": "C++", "kotlin": "Kotlin",
    ]
    return known[id] ?? id.split(separator: "_").map { $0.capitalized }.joined()
}
