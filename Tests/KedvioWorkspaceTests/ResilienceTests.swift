import Foundation
import Testing

@testable import KedvioWorkspace

/// Faults found by feeding the app damaged files, odd names and a CLI that hangs.
@Suite struct ResilienceTests {
    private func ledger(_ text: String) throws -> URL {
        let url = scratch.appendingPathComponent("kedvio-ledger-\(UUID().uuidString).jsonl")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private let header = #"{"header":{"schema_version":2}}"# + "\n"
    private func event(_ minute: Int) -> String {
        #"{"timestamp":"2026-12-01T10:0\#(minute):00Z","client":"claude","source":"optimizer","tool":"read","input_bytes":4000,"output_bytes":400}"#
            + "\n"
    }
    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @Test func aDamagedLineCostsOnlyItself() throws {
        let read = try ActivitySources.readLedger(
            try ledger(header + event(1) + "{\"a\":\n" + event(2) + "\u{0}\u{0}\n" + "{\"a\":1}\n" + event(3)), decoder: decoder)
        #expect(read.1.count == 3)
        #expect(read.skipped == 3)
    }

    /// Two of these used to overflow when a page added them up, which closed the app.
    @Test func impossibleSizesCountAsDamage() throws {
        let huge = event(2).replacingOccurrences(of: ":4000", with: ":\(Int.max)")
        let read = try ActivitySources.readLedger(try ledger(header + event(1) + huge + huge), decoder: decoder)
        #expect(read.1.count == 1)
        #expect(read.skipped == 2)
    }

    /// Totals the CLI or RTK added up from impossible sizes must not overflow either.
    @Test func impossibleTotalsDontOverflow() throws {
        let end = try #require(ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z"))
        let day = Calendar.current.startOfDay(for: end)
        let report = ActivityReport(days: [ActivityDay(date: day, records: [])], checkedAt: end, eventCount: 1, estimatedTokens: .max)
        #expect(report.tokensSaved(rtk: [day: 10]) == (1 << 50) + 10)
        let rtk = DashboardTotals.RTK(
            status: "available", totalCommands: nil, estimatedTokensSaved: nil,
            daily: [
                .init(date: "2026-12-01", commands: 1, savedTokens: .max), .init(date: "2026-12-01", commands: 1, savedTokens: .max),
                .init(date: "2026-12-01", commands: 1, savedTokens: 7),
            ])
        #expect(rtk.savedByDay.values.reduce(0, +) == 7)
        #expect(rtk.totals(in: Array(rtk.savedByDay.keys))?.tokens == 7)
    }

    /// The CLI is still writing an unfinished last line, so it isn't damage.
    @Test func anUnfinishedLastLineIsNotDamage() throws {
        let read = try ActivitySources.readLedger(try ledger(header + event(1) + "{\"a\":"), decoder: decoder)
        #expect(read.1.count == 1)
        #expect(read.skipped == 0)
    }

    @Test func aDamagedHistoryStillMakesAReport() throws {
        let events = try ActivitySources.readLedger(try ledger(header + event(1) + "{\n" + event(2)), decoder: decoder).1
        let end = try #require(ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z"))
        let report = ActivityReport.mended(events: events, toolCalls: nil, skipped: 1, days: 7, checkedAt: end)
        #expect(report.days.count == 7)
        #expect(report.days.reduce(0) { $0 + $1.events } == 2)
        #expect(report.estimatedTokens == 1_800)
        #expect(report.skippedLines == 1)
    }

    // MARK: RTK history longer than one answer from the CLI

    private func row(_ second: Int, _ label: String) -> RTKCommandsPayload.Row {
        .init(
            timestamp: String(format: "2026-12-01T10:%02d:%02dZ", second / 60, second % 60), label: label, category: "git",
            inputTokens: 10, outputTokens: 1, savedTokens: 9, durationMs: 1, codexSandbox: false)
    }

    /// Stands in for the CLI: newest first, `size` rows a call, `until` included.
    private func pages(_ all: [RTKCommandsPayload.Row], size: Int) -> (String?) -> RTKCommandsPayload.Report? {
        { until in
            let rows = all.filter { until == nil || $0.timestamp <= until! }
            return .init(status: "available", commands: Array(rows.prefix(size)), truncated: rows.count > size)
        }
    }

    @Test func everyCommandIsReadOnceAcrossPages() {
        // Pairs share a timestamp, so page edges fall inside a pair.
        let all = (0..<100).reversed().map { row($0 / 2, "c\($0)") }
        let (rows, issue) = ActivitySources.allCommands(pages(all, size: 7))
        #expect(rows?.map(\.label) == all.map(\.label))
        #expect(issue == nil)
    }

    @Test func aPageThatFailsKeepsTheNewerOnes() {
        let all = (0..<30).reversed().map { row($0, "c\($0)") }
        let page = pages(all, size: 10)
        let (rows, issue) = ActivitySources.allCommands { until in
            if until != nil { throw CoreCatalogue.Failure.timedOut(1) }
            return page(until)
        }
        #expect(rows?.count == 10)
        #expect(issue?.contains("couldn't be read") == true)
    }

    @Test func aHistoryPastTheLastPageSaysSo() {
        let all = (0..<200).reversed().map { row($0, "c\($0)") }
        let (rows, issue) = ActivitySources.allCommands(pages(all, size: 5))
        #expect((rows?.count ?? 0) > 75)
        #expect(issue?.hasPrefix("Only the latest") == true)
    }

    /// The copied command, run through a real shell, gives back exactly the arguments shown.
    @Test(arguments: [
        "/tmp/a;echo hi", "/tmp/Bob's repo; echo hi", "/tmp/$(whoami)", "/tmp/`id`", "/tmp/a&b", "/tmp/a\nb", "src/**",
        "plain/path-1.swift", "",
        "/tmp/a'\u{301};echo hi;'", "/tmp/a\u{0D4E};echo hi", "/tmp/a\u{0D4E} b", "/tmp/é",
    ])
    func copiedCommandsSurviveTheShell(argument: String) throws {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "printf '[%s]' " + KedvioCLI.display([argument, "end"])]
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(output == "[\(argument)][end]")
    }

    @Test func plainCommandsStayUnquoted() {
        #expect(KedvioCLI.display(["map", "~/dev/app", "--max-tokens", "4000"]) == "map ~/dev/app --max-tokens 4000")
        #expect(KedvioCLI.display(["map", "<folder>"]) == "map <folder>")
        #expect(ContextPath.footer("~/a;b") == Home.path + "/a;b")
    }

    /// Lets a check go on only once both have started, so checks that run in turn never meet.
    private actor Meeting {
        private var arrived = 0
        func join() async -> Bool {
            arrived += 1
            for _ in 0..<1_000 where arrived < 2 { try? await Task.sleep(for: .milliseconds(10)) }
            return arrived >= 2
        }
    }

    /// A slow CLI costs one wait, not one per check.
    @MainActor @Test func launchChecksRunSideBySide() async {
        let meeting = Meeting()
        let state = SetupState(
            readers: SetupReaders(
                locate: { URL(fileURLWithPath: "/bin/sh") },
                settings: {
                    #expect(await meeting.join())
                    throw CoreCatalogue.Failure.timedOut(1)
                },
                integrations: {
                    #expect(await meeting.join())
                    throw CoreCatalogue.Failure.timedOut(1)
                }))
        await state.refresh()
        #expect(state.checked)
    }

    @MainActor @Test func windowOpensWhileTheCLIHangs() async {
        let state = SetupState(
            readers: SetupReaders(
                locate: { URL(fileURLWithPath: "/bin/sh") },
                settings: { throw CoreCatalogue.Failure.unavailable },
                integrations: { throw CoreCatalogue.Failure.unavailable }))
        #expect(!state.waited)
        await state.wait(.milliseconds(1))
        #expect(state.waited && !state.checked)
    }

    /// Setup takes the window at launch or not at all: a check that ends late leaves the open page alone.
    @MainActor @Test(arguments: [false, true]) func aLateCheckDoesNotTakeTheWindowBack(opened: Bool) async {
        let state = SetupState(
            readers: SetupReaders(
                locate: { URL(fileURLWithPath: "/bin/sh") },
                settings: { throw CoreCatalogue.Failure.unavailable },
                integrations: {
                    let decoder = JSONDecoder()
                    decoder.keyDecodingStrategy = .convertFromSnakeCase
                    return try decoder.decode(
                        ClientIntegrations.self, from: Data(#"{"schema": 1, "core_version": "0.4.14", "integrations": []}"#.utf8))
                }))
        if opened { await state.wait(.milliseconds(1)) }
        await state.refresh()
        #expect(state.noAgentAtLaunch == !opened)
    }

    @Test func mergingTrimsToolCallsFirstLikeTheCLI() {
        func events(_ count: Int, _ source: String, from start: Int) -> [RecordedEvent] {
            (0..<count).map {
                RecordedEvent(
                    id: 0, timestamp: Date(timeIntervalSince1970: Double(start + $0)), client: "claude", source: source, tool: "t",
                    inputBytes: 1, measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 1)
            }
        }
        let calls = events(3_500, "mcp", from: 0)
        let folds = events(8_000, "optimizer", from: 5_000)
        let merged = ActivitySources.merged(calls, with: folds)
        #expect(merged.count == 10_000)
        #expect(merged.count { $0.isToolCall } == 2_000)
        #expect(ActivitySources.merged(events(10_600, "optimizer", from: 0), with: []).count == 10_000)
    }

    @Test func aBudgetAlwaysFits() { #expect(digits("99999999999999999999999 tokens") == "999999999") }

    @Test func fileErrorsReadAsSentences() {
        #expect(
            CoreCatalogue.sentence("Error generating outline: IO error: stream did not contain valid UTF-8") == "This isn't a text file.")
        #expect(
            CoreCatalogue.sentence("Error generating outline: IO error: Is a directory (os error 21)") == "This is a folder. Choose a file."
        )
    }

    /// A result never stays under another folder's name, and neither does a run still on its way.
    @MainActor @Test func choosingAnotherFolderClearsTheOldResult() async throws {
        let map = MapState()
        let learn = LearnState()
        map.load = .loaded(try #require(MapReport(digest: "Approximate module map: 0 shown, 0 omitted (0 total).\n", budget: 4000)))
        map.workspace = "/another"
        if case .idle = map.load {} else { Issue.record("expected the old map gone") }
        let run = ContextRun<Int>()
        run.launch {
            try? await Task.sleep(for: .milliseconds(50))
            return 1
        }
        run.forget()
        try await Task.sleep(for: .milliseconds(150))
        #expect(run.load.value == nil && !run.load.isLoading)
        learn.load = .loading
        learn.workspace = "/another"
        if case .idle = learn.load {} else { Issue.record("expected the old run gone") }
    }

    @Test func impossibleSizesAreDamage() {
        func event(_ input: Int) -> RecordedEvent {
            RecordedEvent(
                id: 0, timestamp: .now, client: "claude", source: "optimizer", tool: "t", inputBytes: input, measuredInputTokens: nil,
                measuredOutputTokens: nil, outputBytes: 1)
        }
        #expect(event(1).hasPlausibleCounts)
        #expect(!event(-1).hasPlausibleCounts)
        #expect(!event(.max).hasPlausibleCounts)
        // RTK can add a few tokens to a short output; that's a real figure.
        var longer = event(1)
        longer.rtkSavedTokens = -5
        #expect(longer.hasPlausibleCounts)
    }

    @MainActor @Test func theCalendarCountsSavingsNotToolCalls() throws {
        func event(_ source: String) -> RecordedEvent {
            RecordedEvent(
                id: 0, timestamp: .now, client: "claude", source: source, tool: "t", inputBytes: 4_000, measuredInputTokens: nil,
                measuredOutputTokens: nil, outputBytes: 400)
        }
        #expect(ActivityHeatmap.daily([event("optimizer"), event("mcp")]).values.map(\.events) == [1])
        // The first column is a whole week, from its Monday.
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date? {
            Calendar.current.date(from: DateComponents(year: year, month: month, day: day))
        }
        #expect(ActivityHeatmap.firstDay(until: try #require(day(2026, 12, 30))) == day(2025, 12, 29))
    }

    @MainActor @Test func choosingAnotherFileClearsTheOldError() {
        let outline = OutlineState()
        outline.path = "/no/such/file.swift"
        outline.run()
        #expect(outline.load.value == nil)
        if case .failed = outline.load {} else { Issue.record("expected a failure") }
        outline.path = "/another.swift"
        if case .idle = outline.load {} else { Issue.record("expected the old error gone") }
    }

    @Test func arrowKeysGoThroughTheFilledCells() {
        let cells = [3, 8, 20].map { HeatCell(id: $0, title: "", detail: "") }
        #expect(HoverPoint.step(from: nil, by: -1, in: cells)?.id == 20)
        #expect(HoverPoint.step(from: 20, by: -1, in: cells)?.id == 8)
        #expect(HoverPoint.step(from: 20, by: 1, in: cells)?.id == 20)
        #expect(HoverPoint.step(from: 3, by: -1, in: cells)?.id == 3)
        #expect(HoverPoint.step(from: 9, by: 1, in: cells)?.id == 20)
        #expect(HoverPoint.step(from: nil, by: 1, in: []) == nil)
    }
}
