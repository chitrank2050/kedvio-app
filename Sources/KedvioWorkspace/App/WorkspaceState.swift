import AppKit
import SwiftUI

@MainActor
final class WorkspaceState: ObservableObject {
    @Published var section = WorkspaceSection.activity
    @Published var settingsSection = SettingsSection.general
    /// Goes up each time Settings is asked for, so asking for the same section again scrolls to it.
    @Published private(set) var settingsVisit = 0
    /// Settings runs its update check once when it sees this, then clears it.
    @Published var checkForUpdates = false
    @Published var compactClient = Client.codex
    @Published var selection: Entry?
    @Published var sheet: WorkspaceSheet?
    @Published var invalidClientExecutable = false
    @Published private(set) var catalogue: [Tool] = []
    @Published private(set) var issue: String?
    /// No Kedvio CLI was found: first run, which Get started handles.
    @Published private(set) var missingCLI = false
    /// The CLI's version number ("0.4.13"), shown in the sidebar; nil until it answers.
    @Published private(set) var cliVersion: String?
    /// The bundled CLI's version when it can replace the installed one.
    @Published private(set) var newerCLI: String?
    @Published private(set) var updatingCLI = false
    @Published private(set) var updateCLIIssue: String?
    @Published private(set) var loading = false
    @Published private(set) var lastChecked: Date?
    /// When the CLI file last checked was written, so an update shows without waiting.
    private var cliWritten: Date?
    private var refreshAgain = false
    let sample = ProcessInfo.processInfo.arguments.contains("--sample")

    func openSettings(_ section: SettingsSection) {
        settingsSection = section
        settingsVisit += 1
        self.section = .settings
    }

    func prepareReview(_ request: ToolChangeRequest) {
        guard !sample, request.entry.tool.requiresClientExecutable else {
            sheet = .review(request)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose \(request.entry.client.rawValue) CLI"
        panel.message = "Choose the command-line executable you trust for this client."
        panel.prompt = "Continue to Review"
        panel.canChooseDirectories = false
        panel.begin { [weak self] result in
            guard let self, result == .OK, let selected = panel.url else { return }
            let executable = selected.resolvingSymlinksInPath()
            guard (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                FileManager.default.isExecutableFile(atPath: executable.path)
            else {
                self.invalidClientExecutable = true
                return
            }
            var reviewedRequest = request
            reviewedRequest.clientExecutable = executable
            self.sheet = .review(reviewedRequest)
        }
    }

    /// Replaces the installed CLI with the app's own; history, tools and a copy of the old one stay.
    func updateCLI() async {
        guard !updatingCLI else { return }
        updatingCLI = true
        defer { updatingCLI = false }
        // It may have been updated in a terminal since the button was drawn.
        await refresh()
        guard !loading, newerCLI != nil else { return }
        do {
            try await Task.detached(priority: .userInitiated) { try CLIInstaller.update() }.value
            updateCLIIssue = nil
            await refresh()
        } catch {
            updateCLIIssue = CLIMessage.text(for: error)
        }
    }

    func refresh(ifNeeded: Bool = false) async {
        guard !sample else { return }
        guard !loading else {
            // Something changed while an older read was under way, so read once more after it.
            if !ifNeeded { refreshAgain = true }
            return
        }
        let written = Self.cliWritten()
        if ifNeeded, issue == nil, !Self.isStale(checked: lastChecked, written: cliWritten, now: written) { return }
        loading = true
        issue = nil
        do {
            catalogue = try await CoreCatalogue.load()
            missingCLI = false
            lastChecked = .now
            cliWritten = written
            if let previous = selection, let tool = catalogue.first(where: { $0.id == previous.tool.id }) {
                selection = Entry(tool: tool, client: previous.client)
            } else {
                selection = nil
            }
        } catch {
            catalogue = []
            selection = nil
            issue = CLIMessage.text(for: error)
            if case CoreCatalogue.Failure.missingCLI = error { missingCLI = true } else { missingCLI = false }
        }
        // Read even when the catalogue failed: a CLI too old to answer is the one that needs the update.
        let line = missingCLI ? nil : try? await KedvioCLI.text(["--version"], timeout: .read)
        cliVersion = line.map(Self.versionNumber)
        let own = CLIInstaller.bundled != nil && (try? CoreCatalogue.resolveExecutable()).map { CLIInstaller.canUpdate($0) } == true
        newerCLI = CLIInstaller.newer(than: line.flatMap(CLIInstaller.version(in:)), bundled: CLIInstaller.bundledVersion, own: own)
        loading = false
        if refreshAgain {
            refreshAgain = false
            await refresh()
        }
    }
}

extension WorkspaceState {
    /// Checked five minutes ago or more, or the CLI file has been replaced since.
    nonisolated static func isStale(checked: Date?, written: Date?, now: Date?) -> Bool {
        guard let checked else { return true }
        return written != now || Date.now.timeIntervalSince(checked) >= 300
    }

    nonisolated static func cliWritten() -> Date? {
        guard let file = try? CoreCatalogue.resolveExecutable() else { return nil }
        return try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// "kedvio 0.4.13" → "0.4.13"; the line itself when it has no space.
    nonisolated static func versionNumber(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.split(separator: " ").last.map(String.init) ?? trimmed
    }
}
