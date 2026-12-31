import Foundation

enum ToolChange: String, CaseIterable {
    case install = "install-tool"
    case update = "update-tool"
    case repair = "repair-tool"
    case rollback = "rollback-tool"
    case remove = "remove-tool"

    var title: String {
        switch self {
        case .install: "Install"
        case .update: "Update"
        case .repair: "Repair"
        case .rollback: "Rollback"
        case .remove: "Remove"
        }
    }

    /// The change as a verb for sheet titles ("Roll back Context7").
    var verb: String {
        switch self {
        case .install: "Set up"
        case .update: "Update"
        case .repair: "Repair"
        case .rollback: "Roll back"
        case .remove: "Remove"
        }
    }

    var symbol: String {
        switch self {
        case .install: "square.and.arrow.down"
        case .update: "arrow.up.circle"
        case .repair: "wrench.adjustable"
        case .rollback: "arrow.uturn.backward"
        case .remove: "minus.circle"
        }
    }

    func clients(for entry: Entry) -> [Client] {
        if self == .install {
            return entry.state == .missing ? [entry.client] : []
        }
        guard entry.state == .configured || entry.state == .recorded else { return [] }
        if self == .update || self == .rollback {
            return Client.allCases.filter {
                let state = entry.tool.states[$0]
                return state == .configured || state == .recorded
            }
        }
        return [entry.client]
    }
}

struct ToolChangeRequest: Identifiable {
    let entry: Entry
    let action: ToolChange
    var clientExecutable: URL?
    var clients: [Client] { action.clients(for: entry) }
    var scope: String { clients.map(\.rawValue).joined(separator: ", ") }

    var id: String { "\(entry.id):\(action.rawValue)" }
}

/// A reviewed `setup-client` plan: several catalogue tools configured for one client at once.
struct SetupChange: Identifiable {
    let client: Client
    let tools: [Tool]
    var id: String { client.coreID + ":" + tools.map(\.id).joined(separator: ",") }
}

/// A reviewed `prune-artifacts` plan.
struct PruneChange: Identifiable {
    let days: Int
    let maxMb: Int
    var id: String { "\(days):\(maxMb)" }
}

/// A reviewed `remove-all-managed` plan for the chosen clients; the CLI and data stay.
struct RemoveAllChange: Identifiable {
    let clients: [Client]
    var id: String { clients.map(\.coreID).joined(separator: ",") }
}

/// Consent to read one client's transcripts, or taking it back: token counts only, from its
/// default folder, including the sessions already there. Turning it off keeps the counts.
struct TranscriptChange: Identifiable {
    let client: TranscriptClient
    var enabled = true
    var id: String { "\(client.rawValue):\(enabled)" }
    var action: String { enabled ? "enable-transcript-accounting" : "disable-transcript-accounting" }
}

/// Connect or disconnect the scoped Kedvio MCP server in one client (`connect-mcp` /
/// `disconnect-mcp`). Connecting needs at least one explicit read-only workspace grant; artifact
/// grants are optional. `client` is the CLI's id, which includes MCP-only clients (vscode, antigravity).
struct MCPChange: Identifiable {
    enum Action: String {
        case connect = "connect-mcp"
        case disconnect = "disconnect-mcp"
    }
    let action: Action
    let client: String
    var clientName: String
    var workspaceRoots: [String] = []
    var artifactIDs: [String] = []
    var id: String { action.rawValue + ":" + client + ":" + workspaceRoots.joined(separator: ",") }
}

/// A reviewed `apply-learned-rules` plan: the chosen guidelines of one Learn preview. The CLI
/// writes only those, to the file and from the history that preview read.
struct LearnedRulesChange: Identifiable {
    let snapshotID: String
    let rules: [LearnPreview.Rule]
    let target: String
    var ruleIDs: [String] { rules.map(\.id) }
    var id: String { snapshotID + ":" + ruleIDs.joined(separator: ",") }
}

struct RecordingChange: Identifiable {
    let enabled: Bool
    var id: Bool { enabled }
}

enum ReviewRequest {
    case tool(ToolChangeRequest)
    case recording(RecordingChange)
    case optimizer(OptimizerChange)
    case setup(SetupChange)
    case prune(PruneChange)
    case removeAll(RemoveAllChange)
    case transcripts(TranscriptChange)
    case mcp(MCPChange)
    case learnedRules(LearnedRulesChange)

    /// Lines the review shows word for word, with the file they go to.
    var addedLines: (lines: [String], path: String)? {
        guard case .learnedRules(let request) = self else { return nil }
        return (request.rules.map(\.ruleText), request.target)
    }

    /// The `manage plan` action behind this review.
    var action: String {
        switch self {
        case .prune: "prune-artifacts"
        case .removeAll: "remove-all-managed"
        case .tool(let request): request.action.rawValue
        case .recording: "set-output-recording"
        case .optimizer(let request): request.action
        case .setup: "setup-client"
        case .transcripts(let request): request.action
        case .mcp(let request): request.action.rawValue
        case .learnedRules: "apply-learned-rules"
        }
    }

    /// What the sheet asks the person to do, in sentence case. Tool and client names keep their own casing.
    var title: String {
        switch self {
        case .prune: "Prune stored artifacts"
        case .removeAll: "Remove managed integrations"
        case .setup(let request): "Set up \(request.client.rawValue)"
        case .tool(let request): "\(request.action.verb) \(request.entry.tool.name)"
        case .recording(let request): request.enabled ? "Turn on output recording" : "Turn off output recording"
        case .optimizer(let request): request.enabled ? "Turn on the optimizer" : "Turn off the optimizer"
        case .transcripts(let request):
            request.enabled ? "Allow reading \(request.client.name) transcripts" : "Stop reading \(request.client.name) transcripts"
        case .mcp(let request): request.action == .connect ? "Connect the Kedvio MCP server" : "Disconnect the Kedvio MCP server"
        case .learnedRules(let request):
            "Add \(request.ruleIDs.count == 1 ? "1 guideline" : "\(request.ruleIDs.count) guidelines") to \((request.target as NSString).lastPathComponent)"
        }
    }

    /// What the change applies to, in one line. Destructive changes say what goes and where from.
    var subject: String {
        switch self {
        case .tool(let request):
            request.action == .remove
                ? "Removes Kedvio's \(request.entry.tool.name) registration from \(request.scope)"
                : request.scope.isEmpty ? request.entry.tool.name : "For \(request.scope)"
        case .recording(let request):
            request.enabled
                ? "Records token counts on this Mac from now on, never the output itself"
                : "Stops recording new token counts; past records stay"
        case .optimizer(let request): "For \(request.client.rawValue)"
        case .setup(let request): request.tools.map(\.name).joined(separator: ", ")
        case .prune(let request): "Moves artifacts older than \(request.days) days or above \(request.maxMb) MB into a backup"
        case .removeAll(let request):
            "Removes Kedvio's registrations from \(request.clients.map(\.rawValue).joined(separator: ", ")); the CLI and your data stay"
        case .transcripts(let request):
            request.enabled
                ? (request.client == .codex ? "Token counts and limits from " : "Token counts from ") + request.client.root
                : "Stops new reads; counts already read stay on this Mac"
        case .mcp(let request):
            request.action == .disconnect
                ? "Removes the Kedvio MCP server from \(request.clientName)"
                : ([request.clientName] + request.workspaceRoots.map { $0.replacingOccurrences(of: Home.path, with: "~") })
                    .joined(separator: " · ")
        case .learnedRules(let request): ContextPath.display(request.target)
        }
    }

    /// The committing button's word: what pressing it does.
    var confirmTitle: String {
        switch self {
        case .removeAll: "Remove"
        case .tool(let request): request.action == .remove ? "Remove" : "Apply"
        case .mcp(let request): request.action == .disconnect ? "Disconnect" : "Connect"
        case .transcripts(let request): request.enabled ? "Allow" : "Turn off"
        case .learnedRules: "Add"
        default: "Apply"
        }
    }

    var symbol: String {
        switch self {
        case .setup: "shippingbox"
        case .prune: "archivebox"
        case .removeAll: "trash"
        case .tool(let request): request.action.symbol
        case .recording: "waveform"
        case .optimizer: "gauge.with.dots.needle.67percent"
        case .transcripts: "text.page"
        case .mcp(let request): request.action == .connect ? "point.3.connected.trianglepath.dotted" : "minus.circle"
        case .learnedRules: "lightbulb"
        }
    }

    /// Plans that take something away; their apply button uses the danger style.
    var destructive: Bool {
        switch self {
        case .removeAll: true
        case .tool(let request): request.action == .remove
        case .mcp(let request): request.action == .disconnect
        default: false
        }
    }

    var scope: String? {
        if case .tool(let request) = self { return request.scope }
        return nil
    }

    var clientExecutable: URL? {
        if case .tool(let request) = self { return request.clientExecutable }
        return nil
    }
}

struct ChangePreview {
    struct Effect: Decodable {
        let change: String
        let path: String?
        let network: Bool
    }

    struct Response: Decodable {
        struct Request: Decodable {
            let action: String
            let toolId: String?
            let clients: [String]?
            let enabled: Bool?
            let clientExecutable: String?
            let client: String?
            let tools: [String]?
            let history: String?
            let sourceRoot: String?
            var workspaceRoots: [String]? = nil
            var artifactIds: [String]? = nil
            var days: Int? = nil
            var maxMb: Int? = nil
            var snapshotId: String? = nil
            var ruleIds: [String]? = nil
        }

        let schema: Int
        let id: String
        let expiresAt: TimeInterval
        let request: Request
        let effects: [Effect]
    }

    struct Result: Decodable {
        let schema: Int
        let id: String
        let status: String
        let committed: [String]
        let message: String?
    }

    enum ApplyFailure: LocalizedError {
        case stale
        /// The CLI hasn't finished, so its record isn't a result yet.
        case unfinished

        var errorDescription: String? {
            switch self {
            case .stale: ChangePreview.staleMessage
            case .unfinished: "The change is still running. Check again in a moment."
            }
        }
    }

    /// The reviewed plan expired before the person applied it.
    static let expiredMessage = "This preview expired. Review it again."
    /// The configuration changed after the plan was made, so the CLI refused to apply it.
    static let staleMessage = "The configuration changed since this review. Review the current changes."
    /// An apply that ran out of time and whose operation record still doesn't say how it ended.
    static let unconfirmedMessage = "Kedvio could not confirm the result. Check the refreshed configuration before retrying."

    enum PreviewFailure: LocalizedError {
        case sharedTool
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .sharedTool:
                "The CLI requires all receipt-owned clients for this change. Review the tool’s registrations in Kedvio CLI before continuing."
            case .refused(let message):
                message
            }
        }
    }

    private struct Rejection: Decodable {
        struct Detail: Decodable {
            let code: String
            let message: String?
        }
        let schema: Int
        let error: Detail
    }

    let id: String
    private let executable: URL
    let expiresAt: Date
    let effects: [Effect]

    init(id: String, executable: URL, expiresAt: Date, effects: [Effect]) {
        self.id = id
        self.executable = executable
        self.expiresAt = expiresAt
        self.effects = effects
    }

    /// The `manage plan` arguments for a change, after `manage plan --json`.
    static func arguments(for change: ReviewRequest) throws -> [String] {
        switch change {
        case .tool(let request):
            let clients = request.clients.map(\.coreID)
            guard !clients.isEmpty,
                request.entry.tool.requiresClientExecutable == (request.clientExecutable != nil)
            else { throw CoreCatalogue.Failure.incompatible }
            return ["--action", request.action.rawValue, "--tool-id", request.entry.tool.id]
                + clients.flatMap { ["--managed-client", $0] }
                + (request.clientExecutable.map { ["--client-executable", $0.path] } ?? [])
        case .recording(let request):
            return ["--action", "set-output-recording", "--enabled", String(request.enabled)]
        case .optimizer(let request):
            return ["--action", request.action, "--client", request.client.coreID]
        case .prune(let request):
            return ["--action", "prune-artifacts", "--days", String(request.days), "--max-mb", String(request.maxMb)]
        case .removeAll(let request):
            guard !request.clients.isEmpty else { throw CoreCatalogue.Failure.incompatible }
            return ["--action", "remove-all-managed"] + request.clients.flatMap { ["--managed-client", $0.coreID] }
        case .setup(let request):
            guard !request.tools.isEmpty else { throw CoreCatalogue.Failure.incompatible }
            return ["--action", "setup-client", "--client", request.client.coreID]
                + request.tools.flatMap { ["--tools", $0.id] }
        case .transcripts(let request):
            return ["--action", request.action, "--client", request.client.rawValue]
                + (request.enabled ? ["--source-root", request.client.absoluteRoot, "--history", "existing"] : [])
        case .mcp(let request):
            guard request.action == .disconnect || !request.workspaceRoots.isEmpty else {
                throw CoreCatalogue.Failure.incompatible
            }
            return ["--action", request.action.rawValue, "--client", request.client]
                + (request.action == .connect
                    ? request.workspaceRoots.flatMap { ["--workspace-root", $0] }
                        + request.artifactIDs.flatMap { ["--artifact-id", $0] }
                    : [])
        case .learnedRules(let request):
            guard !request.ruleIDs.isEmpty else { throw CoreCatalogue.Failure.incompatible }
            return ["--action", "apply-learned-rules", "--snapshot-id", request.snapshotID]
                + request.ruleIDs.flatMap { ["--rule-id", $0] }
        }
    }

    static func load(for change: ReviewRequest, executable: URL? = nil) async throws -> ChangePreview {
        return try await Task.detached(priority: .userInitiated) {
            let executable = try executable ?? CoreCatalogue.resolveExecutable()
            let arguments = try Self.arguments(for: change)
            let output = try CoreCatalogue.run(
                ["manage", "plan", "--json"] + arguments,
                executable: executable, timeout: .read, acceptFailureOutput: true)
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            if let rejection = try? decoder.decode(Rejection.self, from: output),
                rejection.schema == 1, rejection.error.code == "shared_installation"
            {
                throw PreviewFailure.sharedTool
            }
            if let rejection = try? decoder.decode(Rejection.self, from: output), rejection.schema == 1 {
                // Show the CLI's own reason, without its machine code prefix.
                let message = rejection.error.message ?? rejection.error.code
                let readable =
                    message.hasPrefix(rejection.error.code + ": ") ? String(message.dropFirst(rejection.error.code.count + 2)) : message
                throw PreviewFailure.refused(readable.prefix(1).uppercased() + readable.dropFirst())
            }
            guard let plan = try? decoder.decode(Response.self, from: output),
                plan.schema == 1, matches(plan.request, change),
                !plan.id.isEmpty, !plan.effects.isEmpty
            else {
                throw CoreCatalogue.Failure.incompatible
            }
            return ChangePreview(
                id: plan.id, executable: executable,
                expiresAt: Date(timeIntervalSince1970: plan.expiresAt), effects: plan.effects
            )
        }.value
    }

    /// The CLI echoes the request it planned; a plan for anything else is never shown.
    static func matches(_ plan: Response.Request, _ change: ReviewRequest) -> Bool {
        switch change {
        case .tool(let request):
            plan.action == request.action.rawValue && plan.toolId == request.entry.tool.id
                && plan.clients?.sorted() == request.clients.map(\.coreID).sorted()
                && plan.clientExecutable == request.clientExecutable?.path
        case .recording(let request):
            plan.action == "set-output-recording" && plan.enabled == request.enabled
        case .optimizer(let request):
            plan.action == request.action && plan.client == request.client.coreID
        case .prune(let request):
            plan.action == "prune-artifacts" && plan.days == request.days && plan.maxMb == request.maxMb
        case .removeAll(let request):
            plan.action == "remove-all-managed"
                && (plan.clients.map { Set($0) == Set(request.clients.map(\.coreID)) } ?? true)
        case .setup(let request):
            plan.action == "setup-client" && plan.client == request.client.coreID
                && Set(plan.tools ?? []) == Set(request.tools.map(\.id))
        case .transcripts(let request):
            plan.action == request.action && plan.client == request.client.rawValue
                && (!request.enabled || (plan.history == "existing" && plan.sourceRoot == request.client.absoluteRoot))
        case .mcp(let request):
            plan.action == request.action.rawValue && plan.client == request.client
                && (request.action == .disconnect
                    || (Set(plan.workspaceRoots ?? []) == Set(request.workspaceRoots)
                        && Set(plan.artifactIds ?? []) == Set(request.artifactIDs)))
        case .learnedRules(let request):
            plan.action == "apply-learned-rules" && plan.snapshotId == request.snapshotID
                && Set(plan.ruleIds ?? []) == Set(request.ruleIDs)
        }
    }

    /// Effects that share one sentence, with every path it touches, in the CLI's order.
    struct EffectGroup: Identifiable, Equatable {
        let change: String
        var paths: [String]
        var network: Bool
        var id: String { change }
    }

    /// Groups effects by their change sentence, keeping first-seen order and dropping repeated paths.
    static func groups(_ effects: [Effect]) -> [EffectGroup] {
        var groups: [EffectGroup] = []
        for effect in effects {
            let change = effect.change.trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = groups.firstIndex(where: { $0.change == change }) {
                if let path = effect.path, !groups[index].paths.contains(path) { groups[index].paths.append(path) }
                groups[index].network = groups[index].network || effect.network
            } else {
                groups.append(EffectGroup(change: change, paths: effect.path.map { [$0] } ?? [], network: effect.network))
            }
        }
        return groups
    }

    /// "1 change" / "3 changes", and "across 12 paths" when there are paths.
    static func summary(_ groups: [EffectGroup]) -> String {
        let changes = groups.count == 1 ? "1 change" : "\(groups.count) changes"
        let paths = Set(groups.flatMap(\.paths)).count
        return paths == 0 ? changes : changes + (paths == 1 ? " to 1 path" : " across \(paths) paths")
    }

    /// Reads how an applied plan ended from its operation record (`manage operation --id`).
    func operation() async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            try readResult(command: "operation", timeout: .read)
        }.value
    }

    /// Applies the reviewed plan. When `manage apply` fails or runs out of time, the operation
    /// record says how it ended; when that can't be read either, the error reaches the caller.
    func apply(timeout: KedvioCLI.Timeout = .write) async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            do {
                return try readResult(command: "apply", timeout: timeout)
            } catch ApplyFailure.stale {
                throw ApplyFailure.stale
            } catch {
                return try readResult(command: "operation", timeout: .read)
            }
        }.value
    }

    private func readResult(command: String, timeout: KedvioCLI.Timeout) throws -> Result {
        let output = try CoreCatalogue.run(
            ["manage", command, "--id", id, "--json"], executable: executable,
            timeout: timeout, acceptFailureOutput: true
        )
        let decoder = JSONDecoder()
        if let rejection = try? decoder.decode(Rejection.self, from: output),
            rejection.schema == 1,
            ["stale_plan", "expired_plan"].contains(rejection.error.code)
        {
            throw ApplyFailure.stale
        }
        guard let result = try? decoder.decode(Result.self, from: output),
            result.schema == 1, result.id == id
        else {
            throw CoreCatalogue.Failure.incompatible
        }
        guard !["pending", "running"].contains(result.status) else { throw ApplyFailure.unfinished }
        return result
    }
}
