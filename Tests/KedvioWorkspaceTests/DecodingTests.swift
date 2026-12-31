import Foundation
import Testing

@testable import KedvioWorkspace

private func decode<T: Decodable>(_ type: T.Type, _ json: String, snake: Bool = false) throws -> T {
    let decoder = JSONDecoder()
    if snake { decoder.keyDecodingStrategy = .convertFromSnakeCase }
    return try decoder.decode(type, from: Data(json.utf8))
}

@Suite struct TranscriptStatusDecoding {
    @Test func capacityAndFold() throws {
        let status = try decode(
            TranscriptStatus.self,
            """
            {"enabled":true,"accepted":15000,
             "coverage":{"backlog":0,"capacity":1,"retired":3},
             "retired_before":"2026-11-30T10:00:00Z"}
            """)
        #expect(status.coverage?.capacity == 1)
        #expect(status.coverage?.retired == 3)
        #expect(status.foldedBefore == Date(timeIntervalSince1970: 1_796_032_800))
    }

    /// Kedvio CLI 0.4.8 and earlier send neither field.
    @Test func withoutNewFields() throws {
        let status = try decode(TranscriptStatus.self, #"{"enabled":true,"accepted":7366,"coverage":{"backlog":0}}"#)
        #expect(status.coverage?.capacity == nil)
        #expect(status.foldedBefore == nil)
    }

    @Test func foldedBeforeIgnoresJunk() throws {
        let status = try decode(TranscriptStatus.self, #"{"enabled":true,"retired_before":"yesterday"}"#)
        #expect(status.foldedBefore == nil)
    }
}

@Suite struct TranscriptNotesLines {
    private let since = Date(timeIntervalSince1970: 1_796_000_000)

    private func status(capacity: Int?, folded: String?) throws -> TranscriptStatus {
        let fold = folded.map { #","retired_before":"\#($0)""# } ?? ""
        let cap = capacity.map { #","capacity":\#($0)"# } ?? ""
        return try decode(TranscriptStatus.self, #"{"enabled":true,"coverage":{"backlog":0\#(cap)}\#(fold)}"#)
    }

    @Test func atCapAndFoldedInPeriod() throws {
        let lines = TranscriptNotes.lines(
            status: try status(capacity: 1, folded: "2026-11-30T10:00:00Z"),
            client: .claude, since: since)
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("Claude Code has more history"))
        #expect(lines[1].hasPrefix("Responses before"))
    }

    @Test func foldBeforePeriodSaysNothing() throws {
        let lines = TranscriptNotes.lines(
            status: try status(capacity: nil, folded: "2026-01-01T00:00:00Z"),
            client: .codex, since: since)
        #expect(lines.isEmpty)
    }

    @Test func nothingToSay() throws {
        #expect(TranscriptNotes.lines(status: try status(capacity: nil, folded: nil), client: .claude, since: since).isEmpty)
        #expect(TranscriptNotes.lines(status: nil, client: .claude, since: since).isEmpty)
    }
}

@Suite struct DoctorDecoding {
    @Test func disabledClientsMeansOff() throws {
        let off = try decode(
            DiagnosticsReport.Component.self,
            """
            {"id":"context7","name":"Context7","installed":true,"healthy":true,"version":"4.0.6",
             "disabled_clients":["claude","codex"]}
            """)
        #expect(off.isOff)
        let on = try decode(
            DiagnosticsReport.Component.self,
            #"{"name":"Serena","installed":true,"healthy":true}"#)
        #expect(!on.isOff)
    }
}

@Suite struct SavingsDecoding {
    @Test func withoutRTK() throws {
        let totals = try decode(
            DashboardTotals.self,
            """
            {"ledger_status":"available","event_count":1168,"estimated_tokens_saved":1080103,
             "rtk_summary":{"status":"unavailable"}}
            """, snake: true)
        #expect(totals.eventCount == 1168)
        #expect(totals.rtkSummary.totals(in: [Date.now]) == nil)
    }
}
