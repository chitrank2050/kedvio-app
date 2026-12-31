import Foundation
import SwiftUI
import Testing

@testable import KedvioWorkspace

@Suite struct CLIInstallerTests {
    private func folder() throws -> URL {
        let url = scratch.appendingPathComponent("kedvio-installer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func copiesIntoANewFolderAsExecutable() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("kedvio-source")
        try Data("#!/bin/sh\necho kedvio\n".utf8).write(to: source)
        let target = root.appendingPathComponent("home/.local/bin/kedvio")
        let installed = try CLIInstaller.install(from: source, to: target)
        #expect(installed == target)
        #expect(FileManager.default.isExecutableFile(atPath: target.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
        #expect(leftovers == ["kedvio"])
    }

    @Test func neverReplacesAnExistingFile() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("kedvio-source")
        try Data("new".utf8).write(to: source)
        let target = root.appendingPathComponent("kedvio")
        try Data("mine".utf8).write(to: target)
        #expect(throws: CLIInstaller.Failure.self) { try CLIInstaller.install(from: source, to: target) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "mine")
    }

    /// Update swaps the program only: history beside it stays, and the old program is kept.
    @Test func updateKeepsTheOldCopyAndEverythingElse() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        try cli("0.5.0", at: source)
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let target = bin.appendingPathComponent("kedvio")
        try cli("0.4.20", at: target)
        try Data("history".utf8).write(to: bin.appendingPathComponent("metrics.jsonl"))
        #expect(CLIInstaller.canUpdate(target, at: target))
        try CLIInstaller.update(from: source, to: target, version: "0.5.0")
        func text(_ name: String) throws -> String { try String(contentsOf: bin.appendingPathComponent(name), encoding: .utf8) }
        #expect(try text("kedvio").contains("0.5.0"))
        #expect(try text("kedvio-0.4.20.bak").contains("0.4.20"))
        #expect(try text("metrics.jsonl") == "history")
        #expect(FileManager.default.isExecutableFile(atPath: target.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path).count == 3)
        // The same or a newer one, put there since the button was drawn, is left alone.
        for version in ["0.5.0", "0.6.0"] {
            try cli(version, at: target, note: "theirs")
            try CLIInstaller.update(from: source, to: target, version: "0.5.0")
            #expect(try text("kedvio").contains("theirs"))
        }
        // A different backup is never overwritten, and the working CLI stays.
        try cli("0.4.20", at: target, note: "another build")
        #expect(throws: CLIInstaller.Failure.self) { try CLIInstaller.update(from: source, to: target, version: "0.5.0") }
        #expect(try !text("kedvio-0.4.20.bak").contains("another build"))
        // A missing source leaves the CLI in place.
        try FileManager.default.removeItem(at: bin.appendingPathComponent("kedvio-0.4.20.bak"))
        #expect(throws: CLIInstaller.Failure.self) {
            try CLIInstaller.update(from: root.appendingPathComponent("gone"), to: target, version: "0.5.0")
        }
        #expect(try text("kedvio").contains("another build"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path).allSatisfy { !$0.hasPrefix(".") })
    }

    /// Another program called `kedvio` is never replaced.
    @Test func updateLeavesAnotherProgramAlone() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("kedvio")
        try cli("0.5.0", at: source)
        try cli("0.4.20", at: target, name: "other")
        #expect(throws: CLIInstaller.Failure.self) { try CLIInstaller.update(from: source, to: target, version: "0.5.0") }
        #expect(try String(contentsOf: target, encoding: .utf8).contains("other 0.4.20"))
        #expect(CLIInstaller.version(in: "kedvio 0.5.0\n") == "0.5.0")
        #expect(CLIInstaller.version(in: "other 0.5.0") == nil)
        #expect(CLIInstaller.version(in: "kedvio wrapper 0.5.0") == nil)
    }

    /// A stand-in program that answers `--version`.
    private func cli(_ version: String, at url: URL, name: String = "kedvio", note: String = "") throws {
        try "#!/bin/sh\n# \(note)\necho '\(name) \(version)'\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @Test func updateLeavesLinksAndOtherInstallsAlone() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let other = root.appendingPathComponent("homebrew-kedvio")
        try Data("theirs".utf8).write(to: other)
        let target = root.appendingPathComponent("kedvio")
        #expect(!CLIInstaller.canUpdate(other, at: target))
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: other)
        #expect(!CLIInstaller.canUpdate(other, at: target))
        // Refused at the last moment too, for a link made after the button was drawn.
        #expect(throws: CLIInstaller.Failure.self) { try CLIInstaller.update(from: other, to: target, version: "0.5.0") }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: target.path) == other.path)
    }

    @Test func refusalSaysWhereItStopped() throws {
        let message = CLIMessage.text(for: CLIInstaller.Failure.exists("/tmp/kedvio"))
        #expect(message.contains("already exists"))
        #expect(CLIMessage.text(for: CLIInstaller.Failure.notBundled).contains("doesn't include"))
    }
}

/// Onboarding's flow and the state it reads: failures stay visible, review never applies by itself.
@Suite("Onboarding") struct OnboardingTests {
    /// A fake CLI: a shell script in a fresh folder, run in place of `kedvio`.
    private func fakeCLI(_ body: String) throws -> URL {
        let folder = scratch.appendingPathComponent("kedvio-onboarding-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("kedvio")
        try ("#!/bin/sh\n" + body + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    /// A defaults domain of its own, so tests never touch the app's preferences.
    /// Named by the calling line: macOS keeps a file for every name ever used.
    private func scratchDefaults(_ line: Int = #line) -> UserDefaults {
        let name = "kedvio-onboarding-tests-\(line)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @MainActor @Test func setupStateSurfacesReadFailure() async throws {
        let cli = try fakeCLI(#"echo "error: measurement settings are unreadable" >&2; exit 2"#)
        let readers = SetupReaders(
            locate: { cli },
            settings: {
                let data = try CoreCatalogue.run(
                    ["manage", "query", "--kind", "measurement-settings", "--json"],
                    executable: cli, timeout: .read)
                return try JSONDecoder().decode(MeasurementSettings.self, from: data)
            },
            integrations: {
                let data = try CoreCatalogue.run(["inspect", "--json"], executable: cli, timeout: .read)
                return try JSONDecoder().decode(ClientIntegrations.self, from: data)
            }
        )
        let state = SetupState(readers: readers)
        await state.refresh()
        #expect(state.checked)
        #expect(state.cli == cli)
        // Couldn't read is not "off": recording stays unknown and the CLI's words are kept.
        #expect(state.recording == nil)
        #expect(state.recordingState == .unknown)
        #expect(state.agentsOn == nil)
        #expect(state.problem?.contains("Measurement settings are unreadable.") == true)
    }

    @MainActor @Test func setupStateReadsRecordingOff() async throws {
        let readers = SetupReaders(
            locate: { URL(fileURLWithPath: "/bin/sh") },
            settings: {
                try JSONDecoder().decode(
                    MeasurementSettings.self,
                    from: Data(
                        #"""
                        {"outputRecording": false, "claude": {"report": null}, "codex": {"report": {"enabled": true}}}
                        """#.utf8))
            },
            integrations: {
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                return try decoder.decode(
                    ClientIntegrations.self,
                    from: Data(
                        #"""
                        {"schema": 1, "core_version": "0.4.14", "integrations": [
                          {"client": "codex", "mechanism": "managed_guidance", "status": "configured", "reason": "", "supported_actions": []},
                          {"client": "claude", "mechanism": "output_hook", "status": "not_configured", "reason": "", "supported_actions": ["enable-optimizer"]},
                          {"client": "claude", "mechanism": "scoped_mcp", "status": "configured", "reason": "", "supported_actions": []}
                        ]}
                        """#.utf8))
            }
        )
        let state = SetupState(readers: readers)
        await state.refresh()
        #expect(state.recordingState == .off)
        #expect(state.transcripts == true)
        #expect(state.agentsOn == [.codex])
        #expect(state.problem == nil)
        #expect(!state.noAgentAtLaunch)
    }

    @MainActor @Test func missingCLIIsNotAProblem() async {
        let state = SetupState(
            readers: SetupReaders(
                locate: { throw CoreCatalogue.Failure.missingCLI },
                settings: { throw CoreCatalogue.Failure.unavailable },
                integrations: { throw CoreCatalogue.Failure.unavailable }))
        await state.refresh()
        #expect(state.cli == nil)
        #expect(state.problem == nil)
        #expect(state.checked)
    }

    @MainActor @Test func stepOrder() {
        let model = OnboardingModel(defaults: scratchDefaults(), locateCLI: { throw CoreCatalogue.Failure.missingCLI })
        model.resume(cliInstalled: false)
        #expect(model.page == .welcome)
        // Review is reached only from setup, with changes queued.
        model.show(.review)
        #expect(model.page == .welcome)
        model.show(.setup)
        #expect(model.page == .setup)
        model.includeSavings = true
        // Without a CLI there is no plan to review, so setup can't be skipped.
        model.start(recordingOn: false, cliInstalled: false)
        #expect(model.page == .setup)
        #expect(model.reviewSteps.isEmpty)
        model.start(recordingOn: false, cliInstalled: true)
        #expect(model.page == .review)
        #expect(model.currentStep == .savings)
        // After the last change, back to setup, which shows what is on.
        model.next()
        #expect(model.page == .setup)
        #expect(model.reviewSteps.isEmpty)
    }

    /// "Turn on" beside Record savings, once an agent is on: that one review, then back to setup.
    @MainActor @Test func savingsAloneCanBeReviewed() {
        let model = OnboardingModel(defaults: scratchDefaults())
        model.show(.setup)
        model.selected = []
        model.includeSavings = true
        model.start(recordingOn: false, cliInstalled: true)
        #expect(model.reviewSteps == [.savings])
        model.next()
        #expect(model.page == .setup)
    }

    @MainActor @Test func resumeSkipsWelcomeWithCLIAndNeverReopensOnReview() {
        let defaults = scratchDefaults()
        defaults.set(OnboardingModel.Page.review.rawValue, forKey: OnboardingModel.pageKey)
        let model = OnboardingModel(defaults: defaults)
        model.resume(cliInstalled: false)
        #expect(model.page == .setup)
        let withCLI = OnboardingModel(defaults: scratchDefaults())
        withCLI.resume(cliInstalled: true)
        #expect(withCLI.page == .setup)
        #expect(withCLI.startedSetUp)
    }

    @Test func reviewStepsSkipWhatIsOn() {
        let steps = OnboardingModel.steps(
            chosen: [.claude, .codex], isOn: { $0 == .codex },
            includeSavings: true, recordingOn: false)
        #expect(steps == [.agent(.claude), .savings])
        #expect(OnboardingModel.steps(chosen: [], isOn: { _ in false }, includeSavings: true, recordingOn: true).isEmpty)
    }

    @MainActor @Test func reviewNeverAutoApplies() async throws {
        let log = scratch.appendingPathComponent("kedvio-onboarding-log-\(UUID().uuidString)")
        // Every call is logged; `manage plan` refuses, so no preview can be had either.
        let cli = try fakeCLI(#"echo "$*" >> '\#(log.path)'; echo '{"schema":1,"error":{"code":"x","message":"x: Plan refused"}}'; exit 1"#)
        let model = OnboardingModel(defaults: scratchDefaults())
        model.show(.setup)
        model.includeSavings = true
        model.start(recordingOn: false, cliInstalled: true)
        #expect(model.page == .review)
        let review = ReviewState(executable: cli)
        let prepared = await model.prepare(review, recordingOn: false)
        #expect(prepared)
        #expect(!review.applying)
        #expect(review.result == nil)
        #expect(review.previewIssue == "Plan refused")
        let calls = try String(contentsOf: log, encoding: .utf8)
        #expect(calls.contains("manage plan"))
        #expect(!calls.contains("apply"))
        #expect(!calls.contains("operation"))
    }

    /// A plan that ran out comes back as a new one to look at; Turn on must not apply it unseen.
    @MainActor @Test func anExpiredPlanWaitsForAnotherLook() async throws {
        let cli = try fakeCLI(
            """
            echo "$2" >> "$0.log"
            if [ "$2" = apply ]; then echo '{"schema":1,"id":"p1","status":"rolled_back","committed":[],"message":"Disk full"}'; exit; fi
            until=4102444800
            [ "$(grep -c plan "$0.log")" = 1 ] && until=$(($(date +%s) + 2))
            echo '{"schema":1,"id":"p1","expires_at":'$until',"request":{"action":"set-output-recording","enabled":true},"effects":[{"change":"Record","network":false,"path":"/s/m"}]}'
            """)
        let review = ReviewState(executable: cli)
        let request = ReviewRequest.recording(RecordingChange(enabled: true))
        review.request = request
        await review.load(request)
        let first = try #require(review.preview)
        try await Task.sleep(for: .seconds(max(0, first.expiresAt.timeIntervalSinceNow) + 0.05))
        await review.applyReviewed()
        #expect(review.stage == .review)
        #expect(review.message == ChangePreview.expiredMessage)
        let calls = try String(contentsOf: URL(fileURLWithPath: cli.path + ".log"), encoding: .utf8)
        #expect(calls.split(separator: "\n") == ["plan", "plan"])
        // Applying the new plan drops the old reason, so a failure shows its own.
        await review.applyReviewed()
        #expect(review.result?.message == "Disk full")
        #expect(review.message == nil)
    }

    @Test func getStartedHidesAfterFirstSavings() {
        func shows(
            cli: Bool = true, hidden: Bool = false, events: Int? = 0, saved: Int = 0,
            overview: Bool = true, checked: Bool = true
        ) -> Bool {
            GetStartedCard.shows(
                onOverview: overview, checked: checked, cliInstalled: cli, hidden: hidden,
                events: events, saved: saved)
        }
        #expect(shows())
        #expect(!shows(events: 1))
        #expect(!shows(events: nil))
        #expect(!shows(saved: 120))
        #expect(!shows(hidden: true))
        #expect(!shows(overview: false))
        #expect(!shows(checked: false))
        // Without a CLI it is the page's only way forward, hidden or not.
        #expect(shows(cli: false, hidden: true, events: 3))
    }
}

@Suite struct GetStartedHeadlineTests {
    @Test func namesTheAgentsThatAreOn() {
        #expect(
            GetStartedCard.headline(agentsOn: [.codex, .claude])
                == "On for Codex and Claude Code. Savings appear after a new session runs a command.")
    }

    @Test func explainsWhenNoAgentIsOn() {
        #expect(GetStartedCard.headline(agentsOn: []) == "Savings appear here after an agent runs a command through Kedvio.")
    }
}

@Suite struct FoldExampleTests {
    /// The welcome figures come from output the CLI's hook folded; changing the text means measuring again.
    @Test func figuresMatchTheMeasuredRun() {
        #expect(FoldExample.output.utf8.count == 3_473)
        #expect(FoldExample.before == "868")
        #expect(FoldExample.after == "88")
        #expect(FoldExample.less == 90)
    }
}

@Suite struct ContrastTests {
    @Test func controlEdgesStepUpWithIncreaseContrast() {
        var environment = EnvironmentValues()
        #expect(ControlEdge().resolve(in: environment) == KedvioTheme.hairlineStrong)
        #expect(ControlEdge(quiet: .clear).resolve(in: environment) == .clear)
        environment._colorSchemeContrast = .increased
        #expect(ControlEdge().resolve(in: environment) == KedvioTheme.controlBorder)
        #expect(ControlEdge(quiet: .clear).resolve(in: environment) == KedvioTheme.controlBorder)
        #expect(ControlEdge(active: KedvioTheme.accent).resolve(in: environment) == KedvioTheme.accent)
    }
}
