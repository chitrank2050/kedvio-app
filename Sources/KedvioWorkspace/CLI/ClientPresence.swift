import AppKit

/// Whether a coding client is on this Mac. The CLI can detect clients but exposes no passive
/// query for it, so the app checks for itself: the client's host app, or its config folder.
/// Reads only; nothing is created.
enum ClientPresence {
    /// Host apps for each client, by bundle identifier.
    static let bundles: [Client: [String]] = [
        .claude: ["com.anthropic.claudefordesktop"],
        .codex: ["com.openai.codex"],
        .openCode: ["ai.opencode.desktop"]
    ]

    /// Config folders the client writes on first use, relative to the home folder.
    static let folders: [Client: [String]] = [
        .claude: [".claude"],
        .codex: [".codex"],
        .openCode: [".config/opencode"]
    ]

    /// True when the client's host app is installed or its config folder exists.
    static func installed(_ client: Client, home: URL = Home.url,
                          hasApp: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
                          hasFolder: (URL) -> Bool = { url in
                              var folder: ObjCBool = false
                              return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
                          }) -> Bool {
        if bundles[client, default: []].contains(where: hasApp) { return true }
        return folders[client, default: []].contains { hasFolder(home.appendingPathComponent($0)) }
    }
}
