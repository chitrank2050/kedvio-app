import AppKit

/// Whether a coding client is on this Mac. The CLI can detect clients but exposes no passive
/// query for it, so the app checks for itself: the client's host app, or its config folder.
/// Reads only; nothing is created.
enum ClientPresence {
    /// Host apps for each client, by bundle identifier.
    static let bundles: [Client: [String]] = [
        .claude: ["com.anthropic.claudefordesktop"],
        .codex: ["com.openai.codex"],
        .openCode: ["ai.opencode.desktop"],
    ]

    /// True when the client's host app is installed or its config folder exists.
    static func installed(
        _ client: Client, home: URL = Home.url, root: URL = KedvioPaths.root,
        hasApp: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
        hasFolder: (URL) -> Bool = { url in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
        }
    ) -> Bool {
        if bundles[client, default: []].contains(where: hasApp) { return true }
        let folder =
            client == .openCode
            ? home.path + "/.config/opencode" : ClientFolder.path(client.coreID, root: root, home: home.path)
        return hasFolder(URL(fileURLWithPath: folder))
    }
}
