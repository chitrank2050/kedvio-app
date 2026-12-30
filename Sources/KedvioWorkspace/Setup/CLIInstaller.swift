import Foundation

/// The Kedvio CLI that ships inside the app, and copying it to `~/.local/bin` when the person asks.
/// Nothing here runs on its own: the app installs only when the person presses Continue in setup,
/// or an Update button, never edits a shell profile, and replaces only `~/.local/bin/kedvio`, after
/// keeping a copy of it.
enum CLIInstaller {
    enum Failure: LocalizedError {
        case notBundled, exists(String), copy(String)

        var errorDescription: String? {
            switch self {
            case .notBundled: "This build of Kedvio doesn't include the CLI. Follow the steps at github.com/chitrank2050/kedvio instead."
            case .exists(let path): "\(Home.abbreviate(path)) already exists, so Kedvio left it alone."
            case .copy(let reason): "Couldn't copy the CLI: \(reason)"
            }
        }
    }

    /// Where the CLI goes: the first place the app looks, and a common folder on PATH.
    nonisolated static var destination: URL { Home.url.appendingPathComponent(".local/bin/kedvio") }

    /// The copy inside the app bundle, when this build has one.
    nonisolated static var bundled: URL? {
        guard let url = Bundle.main.url(forResource: "kedvio", withExtension: nil),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    /// The bundled CLI's version, recorded when the app was built ("0.4.13").
    nonisolated static var bundledVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "KedvioBundledCLI") as? String
    }

    nonisolated static var bundledSize: Int? {
        bundled.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
    }

    /// Copies the bundled CLI into place: into a temporary file beside the destination first,
    /// then renamed, so a half-written binary never sits at the path.
    nonisolated static func install() throws -> URL {
        guard let source = bundled else { throw Failure.notBundled }
        return try install(from: source, to: destination)
    }

    /// The copy itself, with both ends given so tests can use temporary folders. Refuses to
    /// replace anything already at `target`.
    nonisolated static func install(from source: URL, to target: URL) throws -> URL {
        let files = FileManager.default
        if files.fileExists(atPath: target.path) { throw Failure.exists(target.path) }
        do {
            let folder = target.deletingLastPathComponent()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let staging = folder.appendingPathComponent(".kedvio-install-\(UUID().uuidString)")
            try files.copyItem(at: source, to: staging)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
            do {
                try files.moveItem(at: staging, to: target)
            } catch {
                try? files.removeItem(at: staging)
                throw error
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.copy(error.localizedDescription)
        }
        return target
    }

    /// Whether `cli` is the plain file at `target`, which Update may replace. A link there, or a CLI
    /// somewhere else, belongs to Homebrew, Cargo or the person.
    nonisolated static func canUpdate(_ cli: URL, at target: URL = destination) -> Bool {
        let type = try? FileManager.default.attributesOfItem(atPath: target.path)[.type] as? FileAttributeType
        return type == .typeRegular && cli.resolvingSymlinksInPath() == target.resolvingSymlinksInPath()
    }

    /// The bundled version when it is newer than the installed CLI and that CLI is Kedvio's own copy.
    nonisolated static func newer(than installed: String?, bundled: String?, own: Bool) -> String? {
        guard own, let installed, let bundled, installed.compare(bundled, options: .numeric) == .orderedAscending else { return nil }
        return bundled
    }

    nonisolated static func update(replacing version: String) throws {
        guard let source = bundled else { throw Failure.notBundled }
        try update(from: source, to: destination, replacing: version)
    }

    /// Swaps only the program: the old one stays beside it as `kedvio-<version>.bak`, and tools,
    /// settings and history aren't touched. The rename is atomic, so `target` always works.
    nonisolated static func update(from source: URL, to target: URL, replacing version: String) throws {
        let files = FileManager.default
        let folder = target.deletingLastPathComponent()
        let backup = folder.appendingPathComponent("kedvio-\(version).bak")
        let staging = folder.appendingPathComponent(".kedvio-install-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        do {
            // Checked again here: it may have become a link since the button was drawn.
            guard canUpdate(target, at: target) else { throw Failure.exists(target.path) }
            if !files.fileExists(atPath: backup.path) {
                try files.copyItem(at: target, to: backup)
            } else if !files.contentsEqual(atPath: target.path, andPath: backup.path) {
                throw Failure.exists(backup.path)
            }
            try files.copyItem(at: source, to: staging)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
            guard rename(staging.path, target.path) == 0 else {
                throw Failure.copy(String(cString: strerror(errno)))
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.copy(error.localizedDescription)
        }
    }

    /// Whether a login shell finds `kedvio` on its PATH, so the Terminal commands Kedvio shows
    /// work as written. Reads PATH only; nothing is changed.
    nonisolated static func onShellPath() async -> Bool? {
        await Task.detached(priority: .utility) {
            let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "/bin/zsh"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-l", "-c", "command -v kedvio"]
            process.standardInput = FileHandle.nullDevice
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let deadline = Date.now.addingTimeInterval(4)
            while process.isRunning, Date.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
            if process.isRunning { process.terminate(); return nil }
            let found = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return process.terminationStatus == 0 && !found.isEmpty
        }.value
    }

    /// The line to add to a shell profile when `~/.local/bin` isn't on PATH. Shown, never written.
    static let pathLine = #"export PATH="$HOME/.local/bin:$PATH""#
}
