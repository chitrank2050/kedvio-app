import Foundation
import SwiftUI
import Testing

@testable import KedvioWorkspace

@Suite struct RTKAttributionTests {
    private let base = Date(timeIntervalSince1970: 1_796_600_000)

    private func command(_ offset: TimeInterval) -> RecordedEvent {
        RecordedEvent(
            id: -1, timestamp: base.addingTimeInterval(offset), client: nil,
            source: RecordedEvent.rtkCommandSource, tool: "rtk", inputBytes: 0,
            measuredInputTokens: 10, measuredOutputTokens: 5, outputBytes: 0, durationMs: 0)
    }

    @Test func commandsAfterTheRewriteSnapshotWait() {
        let rewrite = RecordedEvent(
            timestamp: base, client: "claude", source: "rtk", tool: "rtk", inputBytes: 0,
            measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 0)
        let day = ActivityDay(date: Calendar.current.startOfDay(for: base), events: 1, estimatedTokens: nil)
        let sources = ActivitySources(totals: nil, rtkCommands: [command(1), command(120)])
        let rows = sources.rtkCommands(in: [day], rewrites: [rewrite], until: base.addingTimeInterval(60)) ?? []
        #expect(rows.count == 1)
        #expect(rows.first?.client == "claude")
        // Matched rows are remembered per period: a later snapshot still gets the newer command.
        let read = { (seconds: Double) in
            sources.rtkCommands(in: [day], rewrites: [rewrite], until: self.base.addingTimeInterval(seconds))
        }
        #expect(read(60)?.map(\.timestamp) == rows.map(\.timestamp))
        #expect(read(180)?.count == 2)
    }
}

/// Tokens and shared components every page builds on.
@Suite("Foundation") @MainActor struct FoundationTests {
    @Test func compactFormatterPromotes() {
        #expect(KedvioFormat.compact(999) == "999")
        #expect(KedvioFormat.compact(1_200) == "1.2K")
        #expect(KedvioFormat.compact(12_345) == "12K")
        #expect(KedvioFormat.compact(999_500) == "1M")
        #expect(KedvioFormat.compact(1_234_567) == "1.2M")
        #expect(KedvioFormat.compact(1_230_000_000) == "1.23B")
    }

    @Test func appearanceStoredIsCaseInsensitive() {
        #expect(AppearanceChoice.stored("System") == .system)
        #expect(AppearanceChoice.stored("system") == .system)
        #expect(AppearanceChoice.stored("DARK") == .dark)
        #expect(AppearanceChoice.stored(nil) == .system)
        #expect(AppearanceChoice.stored("bogus") == .system)
    }

    @Test func appearanceCurrentRewritesStoredValue() throws {
        let suite = "kedvio.tests.appearance"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Light", forKey: AppearanceChoice.key)
        #expect(AppearanceChoice.current(in: defaults) == .light)
        #expect(defaults.string(forKey: AppearanceChoice.key) == "light")
    }

    @Test func sheetWidthFitsWindow() {
        typealias Scaffold = SheetScaffold<EmptyView, EmptyView>
        #expect(Scaffold.width(for: .large, window: 692) == 640)
        #expect(Scaffold.width(for: .medium, window: 1340) == 540)
        #expect(Scaffold.width(for: .large, window: 600) == 548)
    }

    @Test func kpiColumns() {
        #expect(KPIStrip.columns(count: 4, layout: .regular) == 2)
        #expect(KPIStrip.columns(count: 4, layout: .wide) == 4)
        #expect(KPIStrip.columns(count: 3, layout: .compact) == 1)
        // Overview's five tiles fill their rows evenly: 5, 3 + 2, then 2 + 2 + 1.
        let tiles = EqualTilesLayout(minimum: 168, spacing: 1)
        #expect(tiles.columns(for: 1100, count: 5) == 5)
        #expect(tiles.columns(for: 760, count: 5) == 3)
        #expect(tiles.columns(for: 400, count: 5) == 2)
        #expect(tiles.columns(for: 520, count: 4) == 2)
    }

    @Test func sidebarTitlesMatchPages() {
        for destination in SidebarDestination.allCases {
            let page: String =
                switch destination {
                case .overview, .events, .clients, .compression, .context: destination.page?.rawValue ?? ""
                case .tools: ToolsView.title
                case .mcp: MCPServersView.title
                case .optimizer: OptimizerView.title
                case .map: MapView.title
                case .pack: PackView.title
                case .outline: OutlineView.title
                case .learn: LearnView.title
                case .artifacts: ArtifactsView.title
                case .diagnostics: DiagnosticsView.title
                }
            #expect(destination.title == page)
        }
    }
}
