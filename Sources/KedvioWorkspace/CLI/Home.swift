import Foundation

/// The home folder Kedvio works in: `$HOME` when it is set, as the CLI does, else the account's
/// home. Every path the app reads or shows goes through this, so the app and the CLI it runs
/// always agree on where configuration and data live.
enum Home {
    nonisolated static var path: String {
        if let home = ProcessInfo.processInfo.environment["HOME"], home.hasPrefix("/") { return home }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    nonisolated static var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    /// "~/…" for a path inside home, the path itself otherwise.
    nonisolated static func abbreviate(_ path: String) -> String {
        path.hasPrefix(Self.path + "/") ? "~" + path.dropFirst(Self.path.count) : path
    }
}

/// Where Claude Code or Codex keeps its settings. `CLAUDE_CONFIG_DIR` and `CODEX_HOME` can move
/// them, but an app opened from the Dock doesn't get those variables, so the CLI records the
/// folder it was set up in.
enum ClientFolder {
    static func path(_ client: String, root: URL = KedvioPaths.root, home: String = Home.path) -> String {
        let record = root.appendingPathComponent("receipts/folder-\(client)")
        if let folder = try? String(contentsOf: record, encoding: .utf8), folder.hasPrefix("/") { return folder }
        return "\(home)/.\(client)"
    }
}
