import SwiftUI

enum Client: String, CaseIterable, Identifiable {
    case codex = "Codex"
    case claude = "Claude Code"
    case openCode = "OpenCode"

    var id: Self { self }

    /// Position of a core client id in the app's one client order (Codex, Claude Code, OpenCode);
    /// ids the app doesn't know, such as VS Code, sort after them.
    static func rank(_ coreID: String) -> Int { allCases.firstIndex { $0.coreID == coreID } ?? allCases.count }

    var coreID: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .openCode: "opencode"
        }
    }
}

enum Configuration: String {
    case missing = "Missing"
    case configured = "Configured"
    case custom = "Custom"
    case drifted = "Modified"
    case recorded = "Recorded"
    /// Shown only, never acted on: the server is installed but the client does not load it.
    case disabled = "Disabled"
    case unsupported = "Unsupported"
    case unknown = "Unknown"

    var explanation: String {
        switch self {
        case .missing: "Kedvio found no registration for this tool in the selected client."
        case .configured: "The registration matches Kedvio’s records."
        case .custom: "This registration was configured outside Kedvio."
        case .drifted: "The registration differs from Kedvio’s records."
        case .recorded: "Kedvio recorded an installation. Its current state could not be checked."
        case .disabled: "Installed, but switched off in this client. Turn it on again from MCP servers."
        case .unsupported: "The Kedvio catalogue does not offer this tool for the selected client."
        case .unknown: "Kedvio could not determine the registration state."
        }
    }

    var tint: Color {
        switch self {
        case .configured: KedvioTheme.signal
        case .custom: KedvioTheme.ink
        case .drifted: KedvioTheme.warning
        case .unknown: KedvioTheme.danger
        case .recorded, .missing, .disabled, .unsupported: KedvioTheme.inkSecondary
        }
    }

    var symbol: String {
        switch self {
        case .missing: "minus.circle"
        case .configured: "checkmark.circle.fill"
        case .custom: "slider.horizontal.3"
        case .drifted: "exclamationmark.triangle.fill"
        case .recorded: "doc.text"
        case .disabled: "pause.circle"
        case .unsupported: "slash.circle"
        case .unknown: "xmark.octagon.fill"
        }
    }
}

struct Tool: Identifiable {
    let id: String
    let name: String
    /// A one-line description. The CLI has no such field, so it is nil for catalogue tools.
    var purpose: String?
    let states: [Client: Configuration]
    /// Clients whose MCP registration is switched off; the state still drives actions.
    var disabled: Set<Client> = []
    /// Clients where the tool is an MCP server Kedvio can switch on and off.
    var switchable: Set<Client> = []
    var supportedActions: Set<ToolChange> = []
    /// Why each action the CLI can't offer right now is unavailable, in the CLI's words.
    var unavailableReasons: [ToolChange: String] = [:]
    var currentVersion: String?
    /// For a plugin the coding client owns: the version Kedvio recorded installing. The client may
    /// have moved it since, so it is shown as recorded, never as installed.
    var recordedVersion: String?
    var catalogVersion: String?
    var requiresClientExecutable = false

    /// In use in a client: a registration is there and not switched off. The one rule behind every
    /// count of tools (sidebar, menu bar, Overview, Clients, Tools).
    func isActive(in client: Client) -> Bool {
        guard !disabled.contains(client), let state = states[client] else { return false }
        return ToolsLogic.inUseStates.contains(state)
    }

    /// "RTK (Rust Token Killer)" → "RTK".
    var shortName: String { name.split(separator: " (").first.map(String.init) ?? name }

    static let examples = [
        Tool(
            id: "context7", name: "Context7", purpose: "Library documentation",
            states: [.codex: .missing, .claude: .configured, .openCode: .custom]),
        Tool(
            id: "codebase-memory", name: "Codebase Memory", purpose: "Repository maps and symbol relationships",
            states: [.codex: .configured, .claude: .missing, .openCode: .unknown]),
        Tool(
            id: "markitdown", name: "MarkItDown", purpose: "Document conversion",
            states: [.codex: .configured, .claude: .configured, .openCode: .missing]),
        Tool(
            id: "ponytail", name: "Ponytail", purpose: "Agent guidance",
            states: [.codex: .custom, .claude: .missing]),
        Tool(
            id: "rtk", name: "RTK", purpose: "Compact terminal output",
            states: [.codex: .configured, .claude: .drifted]),
        Tool(
            id: "serena", name: "Serena", purpose: "Symbol navigation and editing",
            states: [.codex: .missing, .claude: .recorded, .openCode: .missing]),
    ]
}

struct Entry: Identifiable {
    let tool: Tool
    let client: Client

    var id: String { "\(tool.id):\(client.id)" }
    var title: String { "\(tool.name) in \(client.rawValue)" }
    var state: Configuration { tool.states[client] ?? .unsupported }
    /// What to show: Disabled overrides the registration state, which still drives actions.
    var display: Configuration { tool.disabled.contains(client) ? .disabled : state }
}

enum ActivityPage: String, CaseIterable {
    case overview = "Overview"
    case events = "Events"
    case clients = "Clients"
    case compression = "Compression"
    case context = "Context window"

    var symbol: String {
        switch self {
        case .overview: "chart.bar"
        case .events: "tablecells"
        case .clients: "desktopcomputer"
        case .compression: "arrow.down.right.and.arrow.up.left"
        case .context: "gauge.with.dots.needle.50percent"
        }
    }
}

/// A coding client whose transcripts Kedvio can read, with the folder it reads by default.
enum TranscriptClient: String, CaseIterable, Sendable {
    case claude, codex

    var name: String { self == .claude ? "Claude Code" : "Codex" }
    /// The folder with its settings.
    var folder: String { ClientFolder.path(rawValue) }
    var absoluteRoot: String { folder + (self == .claude ? "/projects" : "/sessions") }
    var root: String { Home.abbreviate(absoluteRoot) }
}

extension Tool {
    /// What the tool does, in a few words, for tables and strips.
    var role: String? {
        switch id {
        case "codebase-memory": "Maps how your code connects"
        case "context7": "Looks up library docs and examples"
        case "markitdown": "Turns documents into Markdown"
        case "ponytail": "Keeps code changes small and focused"
        case "rtk": "Shrinks command output before the agent reads it"
        case "serena": "Finds and edits code by symbol"
        default: purpose
        }
    }

    var workspaceSymbol: String {
        switch id {
        case "context7": "books.vertical"
        case "codebase-memory": "point.3.connected.trianglepath.dotted"
        case "markitdown": "doc.richtext"
        case "rtk": "terminal"
        case "serena": "scope"
        case "ponytail": "text.alignleft"
        default: "wrench.and.screwdriver"
        }
    }
}
