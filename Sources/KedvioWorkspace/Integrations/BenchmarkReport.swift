import Foundation

/// `kedvio benchmark`'s text output, read into figures. Its lines are regular
/// ("name: p50=1.2 ms, p95=3.4 ms"). The parser is strict where it knows the shape: a missing
/// header, or a line in a known section it can't read, throws with that line, so a changed CLI
/// shows its own words instead of a half-empty report. Sections it doesn't know are skipped.
struct BenchmarkReport: Equatable, Sendable {
    struct Timing: Equatable, Sendable {
        let name: String
        let p50: Double
        let p95: Double
    }

    struct Fixture: Equatable, Sendable {
        let name: String
        let input: Int
        let output: Int
        var reduction: Double { input > 0 ? 1 - Double(output) / Double(input) : 0 }
    }

    /// The line the parser could not read, quoted in the message the page shows.
    struct ParseError: LocalizedError, Equatable {
        let line: String
        var errorDescription: String? {
            "Kedvio couldn't read the CLI's `kedvio benchmark` output at “\(line)”. Update Kedvio or the CLI."
        }
    }

    static let header = "Kedvio Performance Benchmark"

    /// Commands and hook overheads, in milliseconds.
    var timings: [Timing] = []
    /// Synthetic shell outputs, folded.
    var fixtures: [Fixture] = []
    /// Ledger operations at each size, "10,000 events · read".
    var ledger: [Timing] = []

    var isEmpty: Bool { timings.isEmpty && fixtures.isEmpty && ledger.isEmpty }

    nonisolated static func parse(_ text: String) throws -> BenchmarkReport {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces) else { throw ParseError(line: "") }
        guard first.hasPrefix(header) else { throw ParseError(line: first) }
        var report = BenchmarkReport()
        var section = ""
        var hookAdded: [(name: String, p50: Double, p95: Double)] = []
        for line in lines.dropFirst() {
            let indented = line.hasPrefix("  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !indented {
                section = trimmed
                if trimmed.contains(" command:") {
                    let name = trimmed.components(separatedBy: " command:")[0]
                    guard let pair = pair(after: "p50=", in: trimmed, p95Key: "p95=") else { throw ParseError(line: trimmed) }
                    report.timings.append(Timing(name: name.capitalizedFirst + " command", p50: pair.0, p95: pair.1))
                } else if trimmed.hasPrefix("non-document hook:") {
                    guard let added = pair(slashAfter: "added-over-control p50/p95=", in: trimmed) else { throw ParseError(line: trimmed) }
                    report.timings.append(Timing(name: "Hook start-up, added", p50: added.0, p95: added.1))
                }
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else {
                if known(section) { throw ParseError(line: trimmed) }
                continue
            }
            let name = String(trimmed[..<colon])
            if section.hasPrefix("synthetic shell-output folding") {
                guard let input = integer(after: "input=", in: trimmed), let output = integer(after: "candidate=", in: trimmed)
                else { throw ParseError(line: trimmed) }
                report.fixtures.append(Fixture(name: name, input: input, output: output))
            } else if section.hasPrefix("experimental Claude hook") {
                guard let added = pair(slashAfter: "in-process added p50/p95=", in: trimmed) else { throw ParseError(line: trimmed) }
                hookAdded.append((name, added.0, added.1))
            } else if section.hasPrefix("metrics ledger") {
                guard let events = integer(after: "", in: name) else { throw ParseError(line: trimmed) }
                let size = "\(KedvioFormat.grouped(events)) events"
                for (key, label) in [("append p50/p95=", "append"), ("read=", "read"), ("prune=", "prune")] {
                    guard let value = pair(slashAfter: key, in: trimmed) else { throw ParseError(line: trimmed) }
                    report.ledger.append(Timing(name: "\(size) · \(label)", p50: value.0, p95: value.1))
                }
            }
        }
        // The Claude hook's cost is the slowest fixture's, the case a user would feel.
        if let worst = hookAdded.max(by: { $0.p95 < $1.p95 }) {
            report.timings.append(Timing(name: "Claude hook, in process", p50: worst.p50, p95: worst.p95))
        }
        guard !report.isEmpty else { throw ParseError(line: first) }
        return report
    }

    private nonisolated static func known(_ section: String) -> Bool {
        ["synthetic shell-output folding", "experimental Claude hook", "metrics ledger"].contains { section.hasPrefix($0) }
    }

    /// "key=1.2 ms, p95=3.4 ms" → (1.2, 3.4).
    private nonisolated static func pair(after key: String, in text: String, p95Key: String) -> (Double, Double)? {
        guard let p50 = number(after: key, in: text), let p95 = number(after: p95Key, in: text) else { return nil }
        return (p50, p95)
    }

    /// "key=1.2/3.4 ms" → (1.2, 3.4).
    private nonisolated static func pair(slashAfter key: String, in text: String) -> (Double, Double)? {
        guard let range = text.range(of: key) else { return nil }
        let rest = text[range.upperBound...].prefix { !$0.isWhitespace && $0 != "," }
        let parts = rest.split(separator: "/")
        guard parts.count == 2, let p50 = Double(parts[0]), let p95 = Double(parts[1]) else { return nil }
        return (p50, p95)
    }

    private nonisolated static func number(after key: String, in text: String) -> Double? {
        guard let range = text.range(of: key) else { return nil }
        return Double(text[range.upperBound...].prefix { $0.isNumber || $0 == "." })
    }

    private nonisolated static func integer(after key: String, in text: String) -> Int? {
        guard let range = key.isEmpty ? text.startIndex..<text.startIndex : text.range(of: key) else { return nil }
        return Int(text[range.upperBound...].prefix(while: \.isNumber))
    }
}

extension String {
    fileprivate var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
