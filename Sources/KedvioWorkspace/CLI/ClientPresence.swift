import AppKit

/// Whether a coding client is on this Mac. The CLI can detect clients but exposes no passive
/// query for it, so the app checks for itself: the client's host app, its config folder, or its
/// command, which is there before the client was ever opened.
/// Reads only; nothing is created.
enum ClientPresence {
    /// Host apps for each client, by bundle identifier.
    static let bundles: [Client: [String]] = [
        .claude: ["com.anthropic.claudefordesktop"],
        .codex: ["com.openai.codex"],
        .openCode: ["ai.opencode.desktop"],
    ]

    /// Where the clients' own installers, Homebrew and npm put their commands. An app opened from
    /// the Dock doesn't get the shell's `PATH`.
    static let programFolders = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "~/.opencode/bin", "~/.npm-global/bin"]

    /// True when the client's host app or command is installed, or its config folder exists.
    static func installed(
        _ client: Client, home: URL = Home.url, root: URL = KedvioPaths.root,
        hasApp: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
        hasFolder: (URL) -> Bool = { url in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
        },
        hasProgram: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> Bool {
        if bundles[client, default: []].contains(where: hasApp) { return true }
        let folder =
            client == .openCode
            ? home.path + "/.config/opencode" : ClientFolder.path(client.coreID, root: root, home: home.path)
        if hasFolder(URL(fileURLWithPath: folder)) { return true }
        return programFolders.contains { hasProgram($0.replacingOccurrences(of: "~", with: home.path) + "/" + client.coreID) }
    }
}
