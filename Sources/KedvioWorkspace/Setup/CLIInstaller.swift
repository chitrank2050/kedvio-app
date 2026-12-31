import Foundation

/// The Kedvio CLI that ships inside the app, and copying it to `~/.local/bin` when the person asks.
/// Nothing here runs on its own: the app installs only when the person presses Continue in setup,
/// or an Update button, never edits a shell profile, and replaces only `~/.local/bin/kedvio`, after
/// keeping a copy of it.
enum CLIInstaller {
    enum Failure: LocalizedError {
        case notBundled, exists(String), notKedvio(String), changed(String), copy(String)

        var errorDescription: String? {
            switch self {
            case .notBundled: "This build of Kedvio doesn't include the CLI. Follow the steps at github.com/chitrank2050/kedvio instead."
            case .exists(let path): "\(Home.abbreviate(path)) already exists, so Kedvio left it alone."
            case .notKedvio(let path): "\(Home.abbreviate(path)) isn't the Kedvio CLI, so Kedvio left it alone."
            case .changed(let path): "\(Home.abbreviate(path)) changed while Kedvio was updating it, so Kedvio left it alone. Try again."
            case .copy(let reason): "Couldn't copy the CLI: \(reason)"
            }
        }
    }

    /// Where the CLI goes: the first place the app looks, and a common folder on PATH.
    nonisolated static var destination: URL { Home.url.appendingPathComponent(".local/bin/kedvio") }

    /// The copy inside the app bundle, when this build has one.
    nonisolated static var bundled: URL? {
        guard let url = Bundle.main.url(forResource: "kedvio", withExtension: nil),
            FileManager.default.isExecutableFile(atPath: url.path)
        else { return nil }
        return url
    }

    /// The bundled CLI's version, recorded when the app was built ("0.4.13").
    nonisolated static var bundledVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "KedvioBundledCLI") as? String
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
            defer { try? files.removeItem(at: staging) }
            try files.copyItem(at: source, to: staging)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
            try files.moveItem(at: staging, to: target)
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

    /// The version in `kedvio --version`'s line; nil when another program answered.
    nonisolated static func version(in line: String) -> String? {
        let words = line.split(whereSeparator: \.isWhitespace)
        return words.count >= 2 && words[0] == "kedvio" ? ToolsLogic.versionNumber(String(words[1])) : nil
    }

    /// Which file is there and when it was written, to notice a swap.
    nonisolated private static func stamp(_ url: URL) -> [Int]? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return [Int(info.st_ino), Int(info.st_size), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
    }

    nonisolated static func update() throws {
        guard let source = bundled else { throw Failure.notBundled }
        try update(from: source, to: destination, version: bundledVersion)
    }

    /// Swaps only the program: the old one stays beside it as `kedvio-<version>.bak`, and tools,
    /// settings and history aren't touched. The rename is atomic, so `target` always works.
    /// What is there now is asked again here: the button may have been drawn a while ago.
    nonisolated static func update(from source: URL, to target: URL, version new: String?) throws {
        let files = FileManager.default
        let folder = target.deletingLastPathComponent()
        guard canUpdate(target, at: target) else { throw Failure.exists(target.path) }
        let checked = stamp(target)
        guard let answer = try? CoreCatalogue.run(["--version"], executable: target, timeout: .read),
            let version = version(in: String(decoding: answer, as: UTF8.self))
        else { throw Failure.notKedvio(target.path) }
        // Someone updated it in the meantime; nothing older goes over it.
        guard newer(than: version, bundled: new, own: true) != nil else { return }
        let backup = folder.appendingPathComponent("kedvio-\(version).bak")
        let staging = folder.appendingPathComponent(".kedvio-install-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        do {
            if !files.fileExists(atPath: backup.path) {
                try files.copyItem(at: target, to: backup)
            } else if !files.contentsEqual(atPath: target.path, andPath: backup.path) {
                throw Failure.exists(backup.path)
            }
            try files.copyItem(at: source, to: staging)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
            // Another installer may have been here while this one was copying.
            guard let checked, stamp(target) == checked else { throw Failure.changed(target.path) }
            guard rename(staging.path, target.path) == 0 else {
                throw Failure.copy(String(cString: strerror(errno)))
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.copy(error.localizedDescription)
        }
    }
}
