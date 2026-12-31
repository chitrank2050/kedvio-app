import AppKit
import SwiftUI
import Testing

@testable import KedvioWorkspace

@MainActor @Suite struct EventsSpeedTests {
    private func events(_ count: Int) -> [RecordedEvent] {
        let now = Date.now
        return (0..<count).map { i in
            let time = now.addingTimeInterval(-Double(i) * 7 * 86_400 / Double(count))
            if i % 3 == 0 {
                return RecordedEvent(
                    id: i, timestamp: time, client: "claude", source: RecordedEvent.rtkCommandSource, tool: "rtk", inputBytes: 0,
                    measuredInputTokens: 900, measuredOutputTokens: 200, outputBytes: 0, commandLabel: "git status", rtkSavedTokens: 700,
                    durationMs: 40)
            }
            return RecordedEvent(
                id: i, timestamp: time, client: "codex", source: "optimizer", tool: "bash", inputBytes: 9_000,
                measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 2_000)
        }
    }

    private func window(_ view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        return window
    }

    private func settle(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        for _ in 0..<3 { RunLoop.main.run(until: .now.addingTimeInterval(0.001)) }
    }

    /// Switching tabs and searching took 6 and 35 seconds with 4,000 events when the list built
    /// every row; it takes well under a second when it builds only what's on screen.
    @Test func staysQuickWithThousandsOfEvents() {
        let filter = EventHistoryFilter(day: nil)
        let window = window(EventHistoryView(filter: filter, events: events(4_000), days: [], total: 4_000, wide: true, width: 1200))
        defer { window.close() }
        settle(window)
        let time = ContinuousClock().measure {
            filter.kind = .folds
            settle(window)
            filter.kind = .all
            filter.query = "git"
            settle(window)
        }
        #expect(time < .seconds(4))
    }

    /// The card's height is added up, not measured, so it has to match what the rows really take.
    @Test(arguments: [true, false], [true, false]) func hugsItsRows(wide: Bool, grouped: Bool) throws {
        let window = window(EventHistoryTable(rows: events(9), wide: wide, grouped: grouped).frame(maxHeight: .infinity, alignment: .top))
        defer { window.close() }
        settle(window)
        func find(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first }
        let scroll = try #require(window.contentView.flatMap(find))
        #expect(scroll.documentView?.frame.height == scroll.frame.height)
    }
}
