import SwiftUI

struct OptimizerChange: Identifiable {
    let client: Client
    let enabled: Bool

    var action: String { enabled ? "enable-optimizer" : "disable-optimizer" }
    var id: String { "\(client.coreID):\(action)" }
}

struct ClientIntegrations: Decodable {
    struct Registration: Decodable, Identifiable {
        let client: String
        let mechanism: String
        let status: String
        let reason: String
        let enabled: Bool?
        let supportedActions: [String]
        var id: String { "\(client):\(mechanism)" }

        var clientName: String {
            switch client {
            case "vscode": "VS Code"
            case "antigravity": "Antigravity"
            default: Client.allCases.first { $0.coreID == client }?.rawValue ?? client
            }
        }

        var mechanismName: String {
            switch mechanism {
            case "output_hook": "Output hook"
            case "managed_guidance": "Managed guidance"
            case "output_plugin": "Output plugin"
            case "scoped_mcp": "Folder access"
            default: mechanism
            }
        }

        var statusLabel: String {
            switch status {
            case "configured": "Configured"
            case "not_configured": "Not configured"
            case "drifted": "Modified"
            default: "Unavailable"
            }
        }

        var optimizerChanges: [OptimizerChange] {
            guard mechanism != "scoped_mcp",
                let client = Client.allCases.first(where: { $0.coreID == client })
            else { return [] }
            return [true, false].compactMap { enabled in
                let change = OptimizerChange(client: client, enabled: enabled)
                // Offer only the change that moves away from the current state: a configured
                // mechanism can be turned off, a missing one on; a modified one gets both.
                let redundant = (enabled && status == "configured") || (!enabled && status == "not_configured")
                return supportedActions.contains(change.action) && !redundant ? change : nil
            }
        }
    }

    let schema: Int
    let coreVersion: String
    let integrations: [Registration]

    var optimizerStatus: String {
        guard let enabled = integrations.first(where: { $0.mechanism != "scoped_mcp" })?.enabled else {
            return "Unavailable"
        }
        return enabled ? "On" : "Off"
    }

    static func load() async throws -> Self {
        try await Task.detached(priority: .utility) {
            let output = try CoreCatalogue.run(["inspect", "--json"], timeout: .read)
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let report = try decoder.decode(Self.self, from: output)
            guard report.schema == 1 else { throw CoreCatalogue.Failure.incompatible }
            return report
        }.value
    }
}
