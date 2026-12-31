import Foundation
import Testing

@testable import KedvioWorkspace

@MainActor @Suite("Search") struct SearchTests {
    private let items = SearchItem.all(tools: [Tool(id: "rtk", name: "RTK (Rust Token Killer)", states: [:])])
    private func titles(_ query: String) -> [String] { SearchItem.results(for: query, in: items).map(\.title) }

    @Test func emptyQueryListsEveryPageThenActions() {
        let found = SearchItem.results(for: "  ", in: items)
        #expect(found.prefix(15).map(\.title) == SidebarDestination.allCases.map(\.title) + ["Settings"])
        #expect(found.dropFirst(15).allSatisfy { $0.group == .actions })
    }

    @Test func relatedWordsFindTheirPage() {
        #expect(titles("dark").first == "Theme")
        #expect(titles("Doctor").first == "Diagnostics")
        #expect(titles("rtk").first == "RTK (Rust Token Killer)")
        #expect(titles("context w").first == "Context window")
        #expect(titles("codex").first == "Codex")
    }

    @Test func eventsAreAlwaysOfferedLast() {
        #expect(titles("cargo test") == ["Search events for “cargo test”"])
        #expect(titles("map").last == "Search events for “map”")
    }

    @Test func resultsStayInWholeGroupsWithUniqueIDs() {
        for query in ["", "c", "update", "kedvio", "e"] {
            let found = SearchItem.results(for: query, in: items)
            var runs: [SearchItem.Group] = []
            for item in found where runs.last != item.group { runs.append(item.group) }
            #expect(Set(runs).count == runs.count)
            #expect(Set(found.map(\.id)).count == found.count)
        }
    }

    @Test func keysMoveAroundAndOpen() {
        let search = SearchState()
        var opened: String?
        search.choose = { opened = $0.title }
        search.items = items
        search.query = "theme"
        search.query = ""
        #expect(search.press(126))
        #expect(search.index == search.results.count - 1)
        #expect(search.press(125))
        #expect(search.press(125))
        #expect(search.press(36))
        #expect(opened == "Events")
        #expect(!search.press(0))
    }
}
