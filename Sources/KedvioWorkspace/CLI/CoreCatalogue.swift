import Foundation

enum CoreCatalogue {
    enum Failure: LocalizedError {
        case missingCLI, unavailable, incompatible
        /// The CLI ran and failed: the command, and what it said went wrong as a sentence.
        case failed(command: String, reason: String)
        case timedOut(Int)
        /// The history file's own header can't be read, so neither can anything under it.
        case damagedHistory

        var errorDescription: String? {
            switch self {
            case .missingCLI: "Install the Kedvio CLI to load your tool configuration."
            case .unavailable: "Kedvio could not read the tool catalogue."
            case .incompatible: "The installed Kedvio CLI returned an unsupported catalogue."
            case .failed(let command, let reason): "\(command): \(reason)"
            case .timedOut(let seconds): "Kedvio stopped the CLI after \(seconds) s."
            case .damagedHistory:
                "The start of the history file is damaged, so nothing in it can be read: \(Home.abbreviate(KedvioPaths.ledger.path))."
            }
        }

        /// What went wrong without the command, for a page that already says what it was reading.
        var reason: String {
            if case .failed(_, let reason) = self { return reason }
            return errorDescription ?? ""
        }
    }

    /// The command as people would type it, without options: `kedvio metrics transcripts`.
    static func label(_ arguments: [String]) -> String {
        (["kedvio"] + arguments.prefix { !$0.hasPrefix("-") }).joined(separator: " ")
    }

    /// The CLI's error line as a sentence: without its `Error doing x:` lead-in, capitalised and
    /// ending in a full stop. Nil when there was nothing.
    static func sentence(_ line: String) -> String? {
        var text = line
        if text.lowercased().hasPrefix("error"), let colon = text.firstIndex(of: ":") {
            text = String(text[text.index(after: colon)...])
        }
        text = text.trimmingCharacters(in: .whitespaces)
        // The system's own wording for a file that can't be read as source.
        if text.contains("valid UTF-8") { return "This isn't a text file." }
        if text.contains("Is a directory") { return "This is a folder. Choose a file." }
        guard let first = text.first else { return nil }
        text = first.uppercased() + text.dropFirst()
        return text.hasSuffix(".") ? text : text + "."
    }

    private struct Response: Decodable {
        struct Payload: Decodable {
            let tools: [Record]
        }

        struct Record: Decodable {
            struct Registration: Decodable {
                let client: String
                let status: String
                /// Absent from older cores and for tools that are not MCP servers.
                let enabled: Bool?
            }

            let id: String
            let name: String
            let clients: [Registration]
            let supportedActions: [String]
            /// Action name to the reason it can't run now; absent from older cores.
            let unavailableActions: [String: String]?
            let requiresClientExecutable: Bool
            let currentVersion: String?
            let catalogVersion: String?
            /// Versions Kedvio's install ledger recorded; for client-owned plugins the only version known.
            let installedVersions: [String]?
        }

        let schema: Int
        let kind: String
        let data: Payload
    }

    static func load() async throws -> [Tool] {
        try await Task.detached(priority: .userInitiated) {
            let output = try run(["manage", "query", "--kind", "tools", "--json"], timeout: .read)
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            guard let response = try? decoder.decode(Response.self, from: output),
                response.schema == 1, response.kind == "tools",
                Set(response.data.tools.map(\.id)).count == response.data.tools.count
            else {
                throw Failure.incompatible
            }
            return response.data.tools.map { record in
                var states: [Client: Configuration] = [:]
                var disabled: Set<Client> = []
                var switchable: Set<Client> = []
                for registration in record.clients {
                    guard let client = Client.allCases.first(where: { $0.coreID == registration.client }) else {
                        continue
                    }
                    if registration.enabled == false { disabled.insert(client) }
                    if registration.enabled != nil { switchable.insert(client) }
                    states[client] =
                        switch registration.status {
                        case "configured": .configured
                        case "not-configured": .missing
                        case "unmanaged": .custom
                        case "drifted": .drifted
                        case "recorded": .recorded
                        default: .unknown
                        }
                }
                let actions = record.supportedActions.compactMap(ToolChange.init(rawValue:))
                var reasons: [ToolChange: String] = [:]
                for (name, reason) in record.unavailableActions ?? [:] {
                    if let change = ToolChange(rawValue: name) { reasons[change] = reason }
                }
                return Tool(
                    id: record.id, name: record.name, purpose: nil, states: states, disabled: disabled,
                    switchable: switchable,
                    supportedActions: Set(actions), unavailableReasons: reasons,
                    currentVersion: record.currentVersion,
                    recordedVersion: record.currentVersion == nil && record.requiresClientExecutable
                        ? record.installedVersions?.last : nil,
                    catalogVersion: record.catalogVersion,
                    requiresClientExecutable: record.requiresClientExecutable)
            }
        }.value
    }

    /// The CLI to run: `KEDVIO_CLI` when set (test runs), then the usual install locations.
    static func resolveExecutable() throws -> URL {
        let files = FileManager.default
        if let override = ProcessInfo.processInfo.environment["KEDVIO_CLI"], !override.isEmpty {
            guard files.isExecutableFile(atPath: override) else { throw Failure.missingCLI }
            return URL(fileURLWithPath: override).resolvingSymlinksInPath()
        }
        let home = Home.url
        let candidates = [
            home.appendingPathComponent(".local/bin/kedvio").path,
            home.appendingPathComponent(".cargo/bin/kedvio").path,
            "/opt/homebrew/bin/kedvio",
            "/usr/local/bin/kedvio",
        ]
        guard let executable = candidates.first(where: files.isExecutableFile(atPath:)) else {
            throw Failure.missingCLI
        }

        return URL(fileURLWithPath: executable).resolvingSymlinksInPath()
    }

    /// Runs the CLI on the calling thread (callers are already off the main actor), through the
    /// same process code as `KedvioCLI.run`.
    static func run(
        _ arguments: [String],
        executable: URL? = nil,
        timeout: KedvioCLI.Timeout,
        acceptFailureOutput: Bool = false,
        directory: URL? = nil,
        limit: Int = 1_048_576
    ) throws -> Data {
        let executable = try executable ?? resolveExecutable()
        let runner = ProcessRunner(
            executable: executable, arguments: arguments, directory: directory,
            timeout: timeout.seconds, limit: limit)
        let result: ProcessRunner.Result
        do { result = try runner.run() } catch { throw Failure.unavailable }
        if result.overflow {
            throw Failure.failed(
                command: Self.label(arguments),
                reason: "It returned more than \(ProcessRunner.size(limit)) of output.")
        }
        if result.timedOut { throw Failure.timedOut(Int(timeout.seconds)) }
        if let signal = result.signal {
            throw Failure.failed(command: Self.label(arguments), reason: "It stopped (signal \(signal)).")
        }
        guard result.status == 0 || (acceptFailureOutput && !result.output.isEmpty) else {
            throw Failure.failed(
                command: Self.label(arguments),
                reason: Self.sentence(result.errorSummary) ?? "Exited with status \(result.status).")
        }
        return result.output
    }
}
