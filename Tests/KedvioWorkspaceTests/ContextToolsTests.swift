import Foundation
import Testing

@testable import KedvioWorkspace

/// Map, Pack, Outline and Learn: argument building, CLI output decoding and the pure rules behind
/// their states. Samples are trimmed from kedvio 0.4.14.
@Suite("Context tools") struct ContextToolsTests {
    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    // MARK: Map

    @Test func mapListMatchesItsDigest() throws {
        let digest = #"""
            Approximate module map: 3 shown, 41 omitted (44 total).
            "src/core/error.rs" rank=0.094299
              pub enum KedvioError
              struct Second
              +2 declarations omitted
            "src/core/paths.rs" rank=0.058874
              imports: ["src/core/error.rs","src/a.rs","src/b.rs"]
              +2 imports omitted
            "src/with \"quote\".rs" rank=0.010000
            """#
        let report = try #require(MapReport(digest: digest, budget: 4000))
        #expect(report.modules.map(\.path) == ["src/core/error.rs", "src/core/paths.rs", #"src/with "quote".rs"#])
        #expect(report.modules.map(\.signature) == ["pub enum KedvioError", nil, nil])
        #expect(report.modules.map(\.imports) == [0, 5, 0])
        #expect(report.modules[0].rank == 0.094299)
        #expect(report.totalModules == 44)
        #expect(report.omittedModules == 41)
        #expect(report.digest == digest)
        #expect(MapView.importsLabel(1) == "1 import")
        #expect(MapView.importsLabel(3) == "3 imports")
    }

    @Test func mapReadsAnEmptyFolderAndRejectsOtherText() {
        let empty = MapReport(digest: "Approximate module map: 0 shown, 0 omitted (0 total).\n", budget: 4000)
        #expect(empty?.totalModules == 0)
        #expect(empty?.modules.isEmpty == true)
        let large = MapReport(
            digest: "Approximate module map: 0 shown, 0 omitted (0 total).\nLeft out 1 source file too large to read: [\"huge.ts\"]\n",
            budget: 4000)
        #expect(large?.tooLarge == 1)
        #expect(MapReport(digest: "", budget: 4000) == nil)
        #expect(MapReport(digest: "Something else", budget: 4000) == nil)
    }

    @Test func mapArgumentsIncludeFocusOnlyWhenSet() {
        #expect(
            MapState.arguments(workspace: "/repo", focus: "", maxTokens: "4000")
                == ["map", "/repo", "--max-tokens", "4000"])
        #expect(
            MapState.arguments(workspace: "/repo", focus: "   ", maxTokens: "4000")
                == ["map", "/repo", "--max-tokens", "4000"])
        #expect(
            MapState.arguments(workspace: "/repo", focus: " src/main.rs ", maxTokens: "500")
                == ["map", "/repo", "--max-tokens", "500", "--focus", "src/main.rs"])
    }

    @Test func footerShowsTheChosenFolder() {
        #expect(ContextPath.footer("  ") == "<folder>")
        #expect(ContextPath.footer(Home.path + "/dev/app") == "~/dev/app")
        // Quoted paths keep the full home path, since the shell skips ~ inside quotes.
        #expect(ContextPath.footer("~/My Code") == Home.path + "/My Code")
    }

    @Test func raisedBudgetLeavesRoomAboveTheEstimate() {
        #expect(PackState.raisedBudget(for: 245_931) == 310_000)
        #expect(PackState.raisedBudget(for: 40_001) == 60_000)
    }

    @Test func sharedFolderIsWholeDirectories() {
        #expect(PackSelection.sharedFolder(["Sources/App/a.swift", "Sources/App/b.swift"]) == "Sources/App/")
        #expect(PackSelection.sharedFolder(["Sources/Apple.swift", "Sources/App/b.swift"]) == "Sources/")
        #expect(PackSelection.sharedFolder(["a.swift", "b.swift"]) == "")
        #expect(PackSelection.sharedFolder(["Sources/App/a.swift"]) == "")
    }

    @Test func outlineNestsMembersByLineRange() {
        let symbol = { (start: Int, end: Int) in
            OutlineReport.Symbol(startLine: start, endLine: end, kind: "function", signature: "s\(start)")
        }
        let report = OutlineReport(
            filePath: "a.swift", language: "swift", totalLines: 40, totalBytes: 400,
            symbols: [symbol(1, 30), symbol(3, 10), symbol(5, 6), symbol(12, 12), symbol(32, 40)])
        #expect(report.depths == [0, 1, 2, 1, 0])
    }

    @Test func learnReasonsReadNaturally() {
        #expect(LearnPreview.tidy("Detected 1 commit(s) addressing tests") == "Detected 1 commit addressing tests")
        #expect(LearnPreview.tidy("Detected 3 commit(s) and 11 file(s)") == "Detected 3 commits and 11 files")
        #expect(LearnState.targetPath(workspace: "~/repo", target: "AGENTS.md") == Home.path + "/repo/AGENTS.md")
    }

    // MARK: Pack

    @Test func packSuggestsOnlyAFolderThatExists() throws {
        let root = scratch.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #expect(PackState.sourcePattern(in: root.path) == nil)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        #expect(PackState.sourcePattern(in: root.path) == "Sources/**")
    }

    @Test func packArgumentsFromState() {
        #expect(
            PackState.arguments(workspace: "/repo", include: "", exclude: "", changedSince: "", maxTokens: "40000", redact: true)
                == ["pack", "/repo", "--max-tokens", "40000"])
        #expect(
            PackState.arguments(
                workspace: "/repo", include: "src/**, *.md,", exclude: " target/** ",
                changedSince: " main ", maxTokens: "9000", redact: false)
                == [
                    "pack", "/repo", "--max-tokens", "9000", "--include", "src/**", "--include", "*.md",
                    "--exclude", "target/**", "--changed-since", "main", "--no-redact",
                ])
    }

    /// Copy and Save must export what the preview showed, not fields edited after it.
    @MainActor @Test func packExportsThePreviewedSettings() async throws {
        let folder = scratch.appendingPathComponent("kedvio-pack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cli = folder.appendingPathComponent("kedvio")
        try """
        #!/bin/sh
        [ -e '\(folder.path)/broken' ] && { echo 'Pack failed' >&2; exit 1; }
        printf '%s\\n' "$@" > '\(folder.path)/args'
        case "$*" in
          *--explain*) echo '{"estimated_bundle_tokens":10,"max_tokens":40000,"files":[],"omissions":{"counts":{},"total":0}}' ;;
          *) echo '<pack/>' ;;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        let state = PackState()
        state.executable = cli
        state.workspace = folder.path
        state.preview()
        for _ in 0..<500 where state.load.value == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(state.load.value != nil)
        let shown = state.arguments
        #expect(state.previewed == shown)
        state.redact = false
        state.include = "secrets/**"
        #expect(state.previewed == shown)
        #expect(state.previewed != state.arguments)

        // What the CLI is really asked for, one argument a line.
        func ran() throws -> [String] {
            try String(contentsOf: folder.appendingPathComponent("args"), encoding: .utf8).split(separator: "\n").map(String.init)
        }
        func settle() async throws {
            for _ in 0..<500 where state.notice?.isWorking == true { try await Task.sleep(for: .milliseconds(10)) }
        }
        var clipboard: [String] = []
        state.putOnClipboard = { clipboard.append($0) }
        state.copy()
        try await settle()
        #expect(try ran() == shown)
        #expect(clipboard == ["<pack/>\n"])
        guard case .done = state.notice else {
            Issue.record("Copy didn't finish: \(String(describing: state.notice))")
            return
        }

        let file = folder.appendingPathComponent("out.xml")
        state.save(to: file)
        try await settle()
        #expect(try ran() == shown + ["--output", file.path])
        guard case .done = state.notice else {
            Issue.record("Save didn't finish: \(String(describing: state.notice))")
            return
        }

        // A failed pack says so and leaves the clipboard alone.
        try Data().write(to: folder.appendingPathComponent("broken"))
        state.copy()
        try await settle()
        #expect(clipboard.count == 1)
        guard case .failed = state.notice else {
            Issue.record("A failed copy looked like it worked")
            return
        }
    }

    @Test func packOverBudgetReadsTheCLIMessage() {
        let message = "Token budget exceeded: estimated 1556302 tokens exceeds maximum limit of 40000"
        #expect(PackState.overBudget(in: message) == PackState.OverBudget(estimated: 1_556_302, limit: 40_000))
        #expect(PackState.overBudget(in: "IO error: No such file or directory (os error 2)") == nil)
    }

    @Test func decodesPackSelection() throws {
        let json = #"""
            {"coverage":"Counts cover encountered omitted entries.","estimated_bundle_tokens":399921,
             "estimator":"ceil_utf8_bytes_div_4",
             "files":[
              {"content_bytes":4742,"estimated_content_tokens":1186,"mode":"full","path":"src/catalog/mod.rs"},
              {"content_bytes":91234,"estimated_content_tokens":2048,"mode":"outline","path":"src/cli.rs"}],
             "kind":"pack_selection","max_tokens":400000,
             "omissions":{"counts":{"git_metadata":1,"not_included":5942,"symlink":2,"workspace_ignore":82},
                          "descendants_enumerated":false,
                          "examples":[{"entry_type":"file","path":".DS_Store","path_truncated":false,"reason":"workspace_ignore"}],
                          "examples_truncated":true,"total":6027},
             "schema":1,"selection":{"changed_since":null,"exclude":[],"include":["src/**"]},
             "serialized_bundle_bytes":1599682}
            """#
        let selection = try decoder().decode(PackSelection.self, from: Data(json.utf8))
        #expect(selection.estimatedBundleTokens == 399_921)
        #expect(selection.maxTokens == 400_000)
        #expect(selection.files.map(\.mode) == ["full", "outline"])
        #expect(selection.omissions.total == 6_027)
        #expect(selection.omissions.counts["not_included"] == 5_942)
        #expect(abs(selection.share - 0.9998) < 0.0001)
    }

    @Test func budgetTint() {
        #expect(BudgetLevel.level(0) == .normal)
        #expect(BudgetLevel.level(0.79) == .normal)
        #expect(BudgetLevel.level(0.8) == .warning)
        #expect(BudgetLevel.level(0.949) == .warning)
        #expect(BudgetLevel.level(0.95) == .danger)
        #expect(BudgetLevel.level(1.4) == .danger)
    }

    // MARK: Outline

    @Test func decodesOutlineReport() throws {
        let json = #"""
            {"file_path":"src/cli.rs","language":"rust","total_lines":1323,"total_bytes":46016,
             "symbols":[
              {"start_line":3,"end_line":3,"kind":"import","signature":"use clap::","doc":"Command-line interface definition and dispatch."},
              {"start_line":8,"end_line":16,"kind":"function","signature":"fn preset_parser() -> clap::builder::PossibleValuesParser"},
              {"start_line":25,"end_line":33,"kind":"type","signature":"pub struct Cli"}]}
            """#
        let report = try decoder().decode(OutlineReport.self, from: Data(json.utf8))
        #expect(report.language == "rust")
        #expect(report.symbols.count == 3)
        #expect(report.symbols[0].doc == "Command-line interface definition and dispatch.")
        #expect(report.symbols[0].lines == "L3")
        #expect(report.symbols[1].lines == "L8–16")
        #expect(report.fileTokens == 11_504)
        // The size of the text the agent gets, with line numbers and comments: 230 bytes.
        #expect(report.outlineTokens == 57)
        #expect(report.clipboardText.hasPrefix("L3\tuse clap::\nL8–16\tfn preset_parser()"))
        #expect(OutlineReport.kindLabel("function") == "Function")
        #expect(report.depths == [0, 0, 0])
        #expect(OutlineReport.kindLabel("type_alias") == "Type alias")
        #expect(OutlineState.arguments(path: "/a.rs", typesOnly: true) == ["outline", "/a.rs", "--json", "--types-only"])
        #expect(OutlineState.arguments(path: "/a.rs", typesOnly: false) == ["outline", "/a.rs", "--json"])
    }

    // MARK: Learn

    @Test func learnNothingToLearnDetection() throws {
        let none = #"""
            {"data":{"rules":[],"schema":1,"snapshot_id":"55af360d075624a9bedeec1b553b05a9","warnings":[]},
             "executable":"/usr/local/bin/kedvio","kind":"learn-preview","root":"/tmp/state","schema":1}
            """#
        let some = #"""
            {"data":{"rules":[
              {"id":"pre_commit_tests","reason":"Detected 3 commit(s) addressing test regressions in recent history.",
               "rule_text":"- **Verification**: Execute targeted tests (`cargo test <target>`) to verify changes locally before committing."}],
              "schema":1,"snapshot_id":"de0e259313e9f9644bcfa5dd926ff9ba","warnings":["History is shallow"]},
             "kind":"learn-preview","schema":1}
            """#
        let empty = try LearnPreview.decode(Data(none.utf8))
        #expect(empty.nothingToLearn)
        let found = try LearnPreview.decode(Data(some.utf8))
        #expect(!found.nothingToLearn)
        #expect(found.snapshotId == "de0e259313e9f9644bcfa5dd926ff9ba")
        #expect(found.rules.first?.id == "pre_commit_tests")
        #expect(found.warnings?.map(\.message) == ["History is shallow"])
        #expect(found.rules.first?.parts.title == "Verification")
        #expect(found.rules.first?.parts.body.hasPrefix("Execute targeted tests") == true)
        #expect(LearnPreview.parts("Plain rule").title == nil)
    }

    @Test func learnPreviewFailureCarriesTheCLIMessage() {
        let failure =
            #"{"error":{"code":"unsafe_path","message":"unsafe_path: management ownership or path could not be verified"},"schema":1}"#
        #expect(throws: CLIError(message: "unsafe_path: management ownership or path could not be verified")) {
            try LearnPreview.decode(Data(failure.utf8))
        }
    }

    @Test func learnArguments() {
        #expect(LearnState.targetPath(workspace: "/repo", target: "AGENTS.md") == "/repo/AGENTS.md")
        #expect(LearnState.targetPath(workspace: "/repo/", target: " docs/CLAUDE.md ") == "/repo/docs/CLAUDE.md")
        #expect(LearnState.targetPath(workspace: "/repo", target: "/elsewhere/AGENTS.md") == "/elsewhere/AGENTS.md")
        #expect(
            LearnState.previewArguments(workspace: "/repo", target: "AGENTS.md", commits: "50")
                == [
                    "manage", "query", "--kind", "learn-preview", "--workspace", "/repo", "--target", "/repo/AGENTS.md",
                    "--commit-count", "50", "--json",
                ])
    }

    /// Adding guidelines is tied to the preview that was read, never to the fields as they are now.
    @MainActor @Test func learnAddsOnlyWhatThePreviewShowed() throws {
        let state = LearnState()
        let rules = ["a", "b"].map { LearnPreview.Rule(id: $0, reason: "", ruleText: "- \($0)") }
        let preview = LearnPreview(rules: rules, snapshotId: "abc")
        state.review(preview)
        #expect(state.change == nil)
        state.selected = ["b"]
        state.target = "OTHER.md"
        state.review(preview)
        let change = try #require(state.change)
        #expect(change.target != state.targetPath)
        // The review shows the kept lines word for word.
        #expect(ReviewRequest.learnedRules(change).addedLines?.lines == ["- b"])
        #expect(
            try ChangePreview.arguments(for: .learnedRules(change))
                == ["--action", "apply-learned-rules", "--snapshot-id", "abc", "--rule-id", "b"])

        func plan(_ snapshot: String, _ rules: String) throws -> ChangePreview.Response.Request {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(
                ChangePreview.Response.Request.self,
                from: Data(
                    #"{"action":"apply-learned-rules","rule_ids":\#(rules),"snapshot_id":"\#(snapshot)"}"#.utf8))
        }
        #expect(ChangePreview.matches(try plan("abc", #"["b"]"#), .learnedRules(change)))
        #expect(!ChangePreview.matches(try plan("other", #"["b"]"#), .learnedRules(change)))
        #expect(!ChangePreview.matches(try plan("abc", #"["a","b"]"#), .learnedRules(change)))
    }

    // MARK: Kit

    @Test func fieldWidthsOnGrid() {
        for value in ContextMetric.all {
            #expect(value.truncatingRemainder(dividingBy: 4) == 0, "\(value) is off the 4 pt grid")
        }
        #expect(ContextMetric.fieldS < ContextMetric.fieldM && ContextMetric.fieldM < ContextMetric.fieldL)
    }

    @Test func pathsShowHomeAsTilde() {
        #expect(ContextPath.display("/Users/a/dev/x", home: "/Users/a") == "~/dev/x")
        #expect(ContextPath.display("/Users/a", home: "/Users/a") == "~")
        #expect(ContextPath.display("/Users/ab/x", home: "/Users/a") == "/Users/ab/x")
    }

    @MainActor @Test func cancelRestoresThePreviousResultAndStopsTheProcess() async throws {
        let run = ContextRun<String>()
        run.launch { "first" }
        for _ in 0..<1_000 where run.load.value == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(run.load.value == "first")
        let started = Date()
        run.launch {
            try await KedvioCLI.text(["-c", "sleep 30"], timeout: .seconds(60), executable: URL(fileURLWithPath: "/bin/sh"))
        }
        #expect(run.load.isLoading)
        try await Task.sleep(nanoseconds: 200_000_000)
        run.cancel()
        #expect(run.load.value == "first")
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(run.load.value == "first")
        #expect(Date().timeIntervalSince(started) < 15)
    }

    @MainActor @Test func failureShowsTheCLIsOwnWords() async throws {
        let run = ContextRun<String>()
        run.launch {
            try await KedvioCLI.text(
                ["-c", "echo 'Error packing workspace: simulated failure' >&2; exit 1"],
                timeout: .read, executable: URL(fileURLWithPath: "/bin/sh"))
        }
        for _ in 0..<1_000 where run.load.isLoading { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(run.load.failure == "Simulated failure.")
        #expect(run.status == .none)
    }
}
