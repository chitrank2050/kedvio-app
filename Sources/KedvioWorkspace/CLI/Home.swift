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
