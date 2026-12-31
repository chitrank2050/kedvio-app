import Foundation
import Testing

@testable import KedvioWorkspace

/// The menu-bar panel's figures and states, without a view.
@Suite("Menu bar") struct MenuTests {
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_796_600_000)) }

    private func days(_ tokens: [Int?]) -> [ActivityDay] {
        tokens.enumerated().map { index, value in
            let date = calendar.date(byAdding: .day, value: index - tokens.count + 1, to: today)!
            return ActivityDay(date: date, events: value == nil ? 0 : 1, estimatedTokens: value)
        }
    }

    private func report(_ tokens: [Int?], records: [RecordedEvent]? = nil) -> ActivityReport {
        let days = days(tokens)
        let folds = tokens.compactMap { $0 }
        return ActivityReport(
            days: days, checkedAt: today.addingTimeInterval(3600),
            eventCount: days.reduce(0) { $0 + $1.events },
            estimatedTokens: folds.isEmpty ? nil : folds.reduce(0, +),
            recordedEvents: records)
    }

    private func fold(_ client: String, saved bytes: Int) -> RecordedEvent {
        RecordedEvent(
            timestamp: today, client: client, source: "fold", tool: "read", inputBytes: bytes * 4,
            measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 0)
    }

    @Test func heroUsesSharedFormatter() {
        let report = report([nil, 400_000, nil, 600_000, 1_000, nil, 233_567])
        let rtk = [report.days[6].date: 1_000]
        let hero = MenuSummary.hero(report: report, rtk: rtk)
        #expect(hero.total == 1_235_567)
        #expect(hero.value == KedvioFormat.compact(1_235_567))
        #expect(hero.value == "1.2M")
        #expect(hero.todayText == KedvioFormat.compact(234_567))
        // The Overview's figure for the same period.
        #expect(hero.total == report.tokensSaved(rtk: rtk))
        #expect(hero.days == [0, 400_000, 0, 600_000, 1_000, 0, 234_567])
        #expect(hero.activeDays == 4)
        #expect(hero.peak?.index == 3)
        #expect(hero.peakText?.hasPrefix("Peak 600K") == true)
    }

    @Test func heroWithNothingSavedShowsADash() {
        let hero = MenuSummary.hero(report: report(Array(repeating: nil, count: 7)), rtk: [:])
        #expect(hero.value == "—")
        #expect(hero.peak == nil)
        #expect(hero.peakText == nil)
        #expect(hero.summary == "Nothing saved in the last 7 days")
    }

    @Test func clientRowsSortedBySaved() {
        let records = [fold("codex", saved: 100), fold("opencode", saved: 5_000), fold("opencode", saved: 1_000)]
        let command = RecordedEvent(
            id: -1, timestamp: today, client: "codex", source: RecordedEvent.rtkCommandSource,
            tool: "rtk", inputBytes: 0, measuredInputTokens: 10, measuredOutputTokens: 5,
            outputBytes: 0, rtkSavedTokens: 200)
        let rows = MenuSummary.clientRows(
            report: report([nil, 6_100], records: records), commands: [command],
            catalogue: [], issue: false, checked: true)
        #expect(rows.map(\.client) == [.openCode, .codex, .claude])
        #expect(rows.map(\.saved) == [6_000, 300, nil])
        #expect(rows.map(\.savedText) == ["~6K", "~300", "—"])
    }

    @Test func clientsWithNothingSavedKeepAppOrder() {
        let rows = MenuSummary.sorted(
            Client.allCases.reversed().map {
                MenuClient(client: $0, saved: nil, status: .off, detail: "")
            })
        #expect(rows.map(\.client) == Client.allCases)
    }

    @Test func clientToolStateUsesShapes() {
        let tools = [
            Tool(id: "a", name: "A", states: [.codex: .configured, .claude: .drifted, .openCode: .unknown])
        ]
        let codex = MenuSummary.toolState(.codex, catalogue: tools, issue: false, checked: true)
        let claude = MenuSummary.toolState(.claude, catalogue: tools, issue: false, checked: true)
        let open = MenuSummary.toolState(.openCode, catalogue: tools, issue: false, checked: true)
        #expect(codex.0 == .live && codex.1 == "1 tool on")
        #expect(claude.0 == .warning && claude.1 == "A modified" && claude.2?.id == "a")
        #expect(open.0 == .failed && open.1 == "A unreadable")
        #expect(MenuSummary.toolState(.codex, catalogue: tools, issue: false, checked: false).1 == "Checking…")
        #expect(MenuSummary.toolState(.codex, catalogue: tools, issue: true, checked: true).0 == .warning)
    }

    @Test func connectionStateWords() {
        for state in MenuConnection.allCases {
            #expect(!state.word.isEmpty)
            #expect(!state.help.isEmpty)
        }
        #expect(MenuConnection.connected.word == "Connected" && MenuConnection.connected.dot == .live)
        #expect(MenuConnection.cliMissing.word == "CLI missing" && MenuConnection.cliMissing.dot == .failed)
        #expect(MenuConnection.paused.word == "Paused" && MenuConnection.paused.dot == .off)
        #expect(MenuConnection.unavailable.dot == .warning)
        // Each word names one state.
        #expect(Set(MenuConnection.allCases.map(\.word)).count == MenuConnection.allCases.count)
    }

    @Test func footerSaysWhenFiguresAreMissing() {
        #expect(MenuSummary.checked("09:41", rtkIssue: nil) == "Checked 09:41")
        #expect(MenuSummary.checked("09:41", rtkIssue: "RTK's history is locked.") == "Checked 09:41, some figures missing")
    }

    @Test func connectionTransitions() {
        func state(missing: Bool = false, failed: Bool = false, checking: Bool = false, report: Bool = true, active: Bool? = true)
            -> MenuConnection
        {
            MenuSummary.connection(missingCLI: missing, failed: failed, checking: checking, hasReport: report, anyActive: active)
        }
        #expect(state(checking: true, report: false, active: nil) == .checking)
        #expect(state() == .connected)
        #expect(state(checking: true) == .connected)  // a refresh keeps the last state
        #expect(state(active: nil) == .connected)
        #expect(state(active: false) == .paused)
        #expect(state(failed: true) == .unavailable)
        #expect(state(missing: true, failed: true) == .cliMissing)
    }
}
