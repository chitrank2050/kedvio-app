import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct ArtifactsTests {
    /// Captured from `kedvio artifacts list --json` (CLI 0.4.14).
    private let listSample = #"""
        [
          {
            "id": "64f607bb334f4bf96e9bc2a23dd071e43e9a55bc5ea3a413ad19ce963bd756ac",
            "byte_count": 281,
            "line_count": 6,
            "created_at": "2026-12-08T13:48:46.975243Z",
            "client": "claude"
          },
          {
            "id": "4ad22e287700b91baa5e3ec18f11bc64c38e24da9a1a91b434b064dc59f48a52",
            "byte_count": 10915,
            "line_count": 264,
            "created_at": "2026-12-08T13:46:46Z",
            "client": "opencode"
          }
        ]
        """#

    /// Captured from `kedvio manage query --kind storage --json` (CLI 0.4.14).
    private let storageSample = #"""
        {"data":{"artifactBytes":22815,"artifactCount":3,"automaticCleanup":false,"defaultMaxMb":50,"defaultRetentionDays":7},"executable":"/usr/local/bin/kedvio","kind":"storage","root":"/Users/me/Library/Application Support/Kedvio","schema":1}
        """#

    private func artifact(_ id: String, _ bytes: Int, _ created: Date) -> Artifact {
        Artifact(id: id, byteCount: bytes, lineCount: 1, createdAt: created, client: "codex")
    }

    @Test func decodesArtifactList() throws {
        let items = try Artifacts.decodeList(Data(listSample.utf8))
        #expect(items.count == 2)
        #expect(items[0].id.hasSuffix("3bd756ac"))
        #expect(items[0].byteCount == 281)
        #expect(items[0].lineCount == 6)
        #expect(items[0].source == "Claude Code")
        #expect(items[1].source == "OpenCode")
        #expect(items[0].createdAt > items[1].createdAt)
        let expected = try #require(Artifacts.date("2026-12-08T13:46:46Z"))
        #expect(items[1].createdAt == expected)
        #expect(try Artifacts.decodeList(Data("[]".utf8)).isEmpty)
    }

    @Test func decodeFailureIsAnError() {
        // Not a list, a missing field and an unreadable time each throw, never an empty list.
        #expect(throws: DecodingError.self) { try Artifacts.decodeList(Data(#"{"artifacts":[]}"#.utf8)) }
        #expect(throws: DecodingError.self) {
            try Artifacts.decodeList(Data(#"[{"id":"a","line_count":1,"created_at":"2026-12-08T13:46:46Z","client":"claude"}]"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try Artifacts.decodeList(Data(#"[{"id":"a","byte_count":1,"line_count":1,"created_at":"yesterday","client":"claude"}]"#.utf8))
        }
        #expect(throws: (any Error).self) { try Artifacts.decodeList(Data("Error: storage unavailable".utf8)) }
        do {
            _ = try Artifacts.decodeList(Data(#"[{"id":"a"}]"#.utf8))
            Issue.record("expected a decoding error")
        } catch {
            let message = Artifacts.message(for: error, command: Artifacts.listCommand)
            #expect(message.contains("kedvio artifacts list --json"))
            #expect(message.contains("byte_count"))
        }
    }

    @Test func decodesStorageSummary() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase  // as KedvioCLI.decode does
        let summary = try decoder.decode(StorageSummary.self, from: Data(storageSample.utf8))
        #expect(summary.data.artifactBytes == 22815)
        #expect(summary.data.artifactCount == 3)
        #expect(summary.data.defaultMaxMb == 50)
        #expect(summary.data.defaultRetentionDays == 7)
        #expect(summary.data.automaticCleanup == false)
        #expect(summary.root.hasSuffix("Kedvio"))
        let older = #"{"data":{"artifactBytes":0,"artifactCount":0,"defaultMaxMb":50,"defaultRetentionDays":7},"root":"/r"}"#
        #expect(try decoder.decode(StorageSummary.self, from: Data(older.utf8)).data.automaticCleanup == nil)
    }

    @Test func readsChosenLimitsAndOffersValuesInRange() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        func figures(_ extra: String) throws -> StorageSummary.Figures {
            try decoder.decode(
                StorageSummary.self,
                from: Data(
                    #"{"data":{"artifactBytes":0,"artifactCount":0,"defaultMaxMb":50,"defaultRetentionDays":7\#(extra)},"root":"/r"}"#.utf8)
            ).data
        }
        let ranges = #","retentionDaysRange":[1,90],"maxMbRange":[10,500]"#
        let chosen = try figures(#","automaticCleanup":true,"retentionDays":45,"maxMb":100"# + ranges)
        #expect(chosen.days == 45)
        #expect(SavedOutputLimits.days(chosen) == [1, 3, 7, 14, 30, 45, 60, 90])
        #expect(SavedOutputLimits.megabytes(chosen) == [10, 25, 50, 100, 250, 500])
        // A damaged limits file: the defaults stand in, and the choices are still offered.
        let damaged = try figures(#","automaticCleanup":false,"retentionDays":null,"maxMb":null"# + ranges)
        #expect(damaged.limitsDamaged && damaged.megabytes == 50)
        #expect(!chosen.limitsDamaged)
        #expect(!SavedOutputLimits.days(damaged).isEmpty)
        // An older CLI has no limits to choose.
        let old = try figures(#","automaticCleanup":false"#)
        #expect(SavedOutputLimits.days(old).isEmpty && !old.limitsDamaged)
        // One change never carries the other limit, which may be out of date on screen.
        #expect(SavedOutputLimits.change(days: 14).arguments == ["artifacts", "limits", "--days", "14"])
        #expect(SavedOutputLimits.change(maxMb: 100).arguments == ["artifacts", "limits", "--max-mb", "100"])
        #expect(
            SavedOutputLimits.reset(days: 14, maxMb: 50).arguments
                == ["artifacts", "limits", "--days", "14", "--max-mb", "50"])
    }

    @Test func sortByAgeThenId() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let items = [
            artifact("b", 10, now), artifact("a", 30, now), artifact("c", 20, now.addingTimeInterval(-60)),
            artifact("d", 5, now.addingTimeInterval(60)),
        ]
        #expect(Artifacts.sorted(items, by: ArtifactSort()).map(\.id) == ["d", "a", "b", "c"])
        #expect(Artifacts.sorted(items, by: ArtifactSort(column: .age, descending: false)).map(\.id) == ["c", "a", "b", "d"])
        #expect(Artifacts.sorted(items, by: ArtifactSort(column: .size)).map(\.id) == ["a", "c", "b", "d"])
        let flipped = Artifacts.toggled(ArtifactSort(), .age)
        #expect(flipped == ArtifactSort(column: .age, descending: false))
        #expect(Artifacts.toggled(flipped, .size) == ArtifactSort(column: .size, descending: true))
    }

    @Test func pruneRequestFromForm() {
        let request = Artifacts.pruneRequest(days: " 14 ", maxMb: "200")
        #expect(request?.days == 14)
        #expect(request?.maxMb == 200)
        #expect(Artifacts.pruneRequest(days: "", maxMb: "50") == nil)
        #expect(Artifacts.pruneRequest(days: "7", maxMb: "abc") == nil)
        #expect(Artifacts.pruneRequest(days: "0", maxMb: "50") == nil)
        #expect(Artifacts.pruneRequest(days: "-3", maxMb: "50") == nil)
        #expect(Artifacts.pruneRequest(days: "7.5", maxMb: "50") == nil)
        #expect(Artifacts.pruneRequest(days: "7", maxMb: "0") == nil)
    }

    @Test func idDisplayKeepsTail() {
        let id = "64f607bb334f4bf96e9bc2a23dd071e43e9a55bc5ea3a413ad19ce963bd756ac"
        let short = Artifacts.displayID(id, head: 6, tail: 4)
        #expect(short == "64f607…3bd756ac")
        #expect(short.hasSuffix(String(id.suffix(8))))
        #expect(Artifacts.displayID(id, head: 12, tail: 12) == "64f607bb334f…ce963bd756ac")
        #expect(Artifacts.displayID("abc123", head: 6, tail: 8) == "abc123")
        #expect(Artifacts.displayID(id, head: 100, tail: 8) == id)
    }

    @Test func ageAndBytesSplitForFigures() {
        #expect(Artifacts.ageParts(10) == ("<1", "min"))
        #expect(Artifacts.ageParts(150) == ("2", "min"))
        #expect(Artifacts.ageParts(7_300) == ("2", "h"))
        #expect(Artifacts.ageParts(3 * 86_400 + 5) == ("3", "d"))
        #expect(Artifacts.ageParts(-40) == ("<1", "min"))
        let parts = Artifacts.byteParts(0)
        #expect(parts.value == "0" && parts.unit == "B")
    }

    @Test func reclaimableCountsExpiredThenOldestOverLimit() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let day: TimeInterval = 86_400
        let mb = 1_048_576
        let items = [
            artifact("old", 100, now.addingTimeInterval(-10 * day)),
            artifact("mid", mb, now.addingTimeInterval(-2 * day)),
            artifact("new", mb, now.addingTimeInterval(-1 * day)),
        ]
        #expect(Artifacts.reclaimable(items, days: 7, maxMb: 50, now: now) == 100)
        #expect(Artifacts.reclaimable(items, days: 7, maxMb: 1, now: now) == 100 + mb)
        #expect(Artifacts.reclaimable([], days: 7, maxMb: 1, now: now) == 0)
    }

    @Test func statusFollowsRefreshAndFailure() {
        let date = Date(timeIntervalSince1970: 0)
        #expect(Artifacts.status(refreshing: true, hasData: false, staleFailure: nil, checked: nil) == .none)
        #expect(Artifacts.status(refreshing: true, hasData: true, staleFailure: "x", checked: date) == .refreshing)
        #expect(Artifacts.status(refreshing: false, hasData: true, staleFailure: "x", checked: date) == .failed("x"))
        #expect(Artifacts.status(refreshing: false, hasData: true, staleFailure: nil, checked: date) == .checked(date))
    }

    @Test func expandAsksForTheHead() {
        #expect(Artifacts.expandCommand("abc") == ["expand", "abc", "--head", "200"])
    }
}

/// The page state against a fake CLI: malformed list output becomes an error, never "Nothing stored".
@Suite(.serialized) @MainActor struct ArtifactsStateTests {
    private func fakeCLI(_ script: String) throws -> URL {
        let url = scratch.appendingPathComponent("kedvio-artifacts-\(UUID().uuidString).sh")
        try ("#!/bin/sh\n" + script).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private let storage = #"{"data":{"artifactBytes":1,"artifactCount":1,"defaultMaxMb":50,"defaultRetentionDays":7},"root":"/r"}"#

    @Test func malformedListIsAnError() async throws {
        let cli = try fakeCLI(
            """
            case "$1" in
              manage) echo '\(storage)' ;;
              artifacts) echo 'not json' ;;
            esac
            """)
        defer { try? FileManager.default.removeItem(at: cli) }
        let state = ArtifactsState(executable: cli)
        await state.refresh()
        #expect(state.load.value == nil)
        #expect(state.load.failure?.contains("artifacts list") == true)
    }

    /// 20,000 outputs are over 4 MB of list, the usual limit for one CLI read.
    @Test func loadsAVeryLongList() async throws {
        let cli = try fakeCLI(
            """
            case "$1" in
              manage) echo '\(storage)' ;;
              artifacts) awk 'BEGIN { printf "["; for (i = 0; i < 20000; i++) printf "%s{\\"id\\":\\"%064d\\",\\"byte_count\\":3,\\"line_count\\":1,\\"created_at\\":\\"2026-12-08T13:46:46Z\\",\\"client\\":\\"codex\\",\\"command\\":\\"%080d\\"}", (i ? "," : ""), i, i; print "]" }' ;;
            esac
            """)
        defer { try? FileManager.default.removeItem(at: cli) }
        let state = ArtifactsState(executable: cli)
        await state.refresh()
        #expect(state.load.failure == nil)
        #expect(state.load.value?.items.count == 20_000)
    }

    @Test func loadsThenKeepsDataWhenARefreshFails() async throws {
        let marker = scratch.appendingPathComponent("kedvio-artifacts-fail-\(UUID().uuidString)")
        let cli = try fakeCLI(
            """
            if [ -f '\(marker.path)' ]; then echo 'simulated failure' >&2; exit 1; fi
            case "$1" in
              manage) echo '\(storage)' ;;
              artifacts) echo '[{"id":"abc","byte_count":3,"line_count":1,"created_at":"2026-12-08T13:46:46Z","client":"codex"}]' ;;
              expand) echo 'Error expanding artifact: artifact not found' >&2; exit 1 ;;
            esac
            """)
        defer {
            try? FileManager.default.removeItem(at: cli)
            try? FileManager.default.removeItem(at: marker)
        }
        let state = ArtifactsState(executable: cli)
        await state.refresh()
        let snapshot = try #require(state.load.value)
        #expect(snapshot.items.map(\.id) == ["abc"])
        #expect(state.checked != nil)

        // A failed expand shows the CLI's words.
        let item = snapshot.items[0]
        state.sheet = .expand(item)
        await state.expand(item)
        guard case .failed(let message) = state.expandPhase else {
            Issue.record("expected a failure")
            return
        }
        #expect(message.lowercased().contains("artifact not found"))

        try Data().write(to: marker)
        await state.refresh()
        #expect(state.load.value == snapshot)
        #expect(state.staleFailure?.lowercased().contains("simulated failure") == true)
        if case .failed = state.status {} else { Issue.record("expected a failed status, got \(state.status)") }
    }
}
