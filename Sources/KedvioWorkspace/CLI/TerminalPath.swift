import Foundation

/// Whether Terminal finds the `kedvio` command in `~/.local/bin`, which a new account's shell
/// doesn't search. Only reads the shell's own files: running the shell to ask it would run
/// whatever the person has in them.
enum TerminalPath {
    /// The command that adds the folder, or nil when the shell's files already mention it, the
    /// command is somewhere else, or the shell isn't one of the two macOS comes with.
    nonisolated static func fix(
        cli: URL, home: URL = Home.url, shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
        read: (URL) -> String? = { try? String(contentsOf: $0, encoding: .utf8) }
    ) -> String? {
        let files: [String]
        switch URL(fileURLWithPath: shell).lastPathComponent {
        case "zsh": files = [".zshrc", ".zprofile", ".zshenv", ".zlogin"]
        case "bash": files = [".bash_profile", ".bash_login", ".profile", ".bashrc"]
        default: return nil
        }
        // The CLI's path comes with links resolved, and a home folder can be behind one.
        guard cli.deletingLastPathComponent().path == home.appendingPathComponent(".local/bin").resolvingSymlinksInPath().path,
            !files.contains(where: { read(home.appendingPathComponent($0))?.contains(".local/bin") == true })
        else { return nil }
        return #"echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/"# + files[0]
    }
}
