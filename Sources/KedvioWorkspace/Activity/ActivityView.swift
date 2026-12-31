import SwiftUI

@MainActor
final class ActivityState: ObservableObject {
    @Published private(set) var report: ActivityReport?
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    /// What went wrong on the last refresh, in the CLI's words; nil after a good one.
    @Published private(set) var failure: String?
    /// The last refresh failed because no Kedvio CLI is installed: first run, not an error.
    @Published private(set) var missingCLI = false
    /// The last refresh failed on a damaged history file, which the person can open and mend.
    @Published private(set) var damagedHistory = false

    @Published var selected: Date?

    /// When the last refresh ended, either way.
    @Published private(set) var attemptedAt: Date?

    let dayCount: Int

    init(dayCount: Int = 7) { self.dayCount = dayCount }

    func refresh(ifNeeded: Bool = false) async {
        guard !loading else { return }
        if ifNeeded, !failed, let report,
            Calendar.current.isDateInToday(report.checkedAt),
            Date.now.timeIntervalSince(report.checkedAt) < 300
        {
            return
        }
        loading = true
        defer { loading = false }
        do {
            let updated = try await ActivityReport.load(dayCount: dayCount)
            if let selected, !updated.days.contains(where: { $0.date == selected }) {
                self.selected = nil
            }
            report = updated
            attemptedAt = .now
            failed = false
            failure = nil
            missingCLI = false
            damagedHistory = false
        } catch is CancellationError {
            return
        } catch {
            failed = true
            attemptedAt = .now
            failure = CLIMessage.text(for: error)
            if case CoreCatalogue.Failure.missingCLI = error { missingCLI = true } else { missingCLI = false }
            if case CoreCatalogue.Failure.damagedHistory = error { damagedHistory = true } else { damagedHistory = false }
        }
    }
}

final class WeekPointer: ObservableObject {
    @Published var day: Date?
    /// The legend row under the pointer; the chart dims every other series while it is set.
    @Published var series: String?
}
