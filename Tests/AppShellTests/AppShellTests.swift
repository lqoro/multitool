import Foundation
import SwiftUI
import Testing
import KitCore
@testable import AppShell

private func tool(_ id: String, _ name: String, summary: String = "Does a thing", keywords: [String] = [],
                  category: ToolCategory = .video) -> Tool {
    Tool(id: id, name: name, summary: summary, category: category, symbol: "star", keywords: keywords) { EmptyView() }
}

private let catalog = [
    tool("video.compress", "Compress Video", summary: "Make videos smaller"),
    tool("video.gif", "Video to GIF", summary: "Animated clips"),
    tool("image.compress", "Compress Images", summary: "Shrink photos", category: .images),
    tool("pdf.merge", "Merge PDFs", summary: "Join documents", keywords: ["combine"], category: .docs),
    tool("text.count", "Word Count", summary: "Count words in a compressed form", category: .text),
]

private func ids(_ tools: [Tool]) -> [String] { tools.map(\.id) }

@Suite struct ToolRankingTests {
    @Test func namePrefixBeatsWordPrefix() {
        // "video" starts "Video to GIF" but is only a later word in "Compress Video".
        #expect(ids(ToolRanking.rank(catalog, query: "video")).prefix(2) == ["video.gif", "video.compress"])
    }

    @Test func wordPrefixBeatsSubstring() {
        let tools = [tool("a", "Impress Me"), tool("b", "Press Kit Builder"), tool("c", "Big Press")]
        // "Press Kit Builder" is a name prefix, "Big Press" a word prefix, "Impress Me" a substring.
        #expect(ids(ToolRanking.rank(tools, query: "press")) == ["b", "c", "a"])
    }

    @Test func substringBeatsSummaryAndKeywordMatches() {
        let tools = [tool("summary", "Word Count", summary: "Counts compressed text"), tool("name", "Decompress")]
        #expect(ids(ToolRanking.rank(tools, query: "compress")) == ["name", "summary"])
    }

    @Test func keywordMatchIsIncluded() {
        #expect(ids(ToolRanking.rank(catalog, query: "combine")) == ["pdf.merge"])
    }

    @Test func multiWordQueryMatchesWordPrefixes() {
        #expect(ToolRanking.tier(for: catalog[1], query: "to gif") == .wordPrefix)
    }

    @Test func nonMatchesAreDropped() {
        #expect(ToolRanking.rank(catalog, query: "zzz").isEmpty)
    }

    @Test func recentsBreakTiesWithinATier() {
        let ranked = ToolRanking.rank(catalog, query: "compress", recents: ["image.compress"])
        #expect(ids(ranked).prefix(2) == ["image.compress", "video.compress"])
        #expect(ids(ranked).last == "text.count")
    }

    @Test func recentsDoNotBeatABetterTier() {
        let ranked = ToolRanking.rank(catalog, query: "video", recents: ["video.compress"])
        #expect(ranked.first?.id == "video.gif")
    }

    @Test func emptyQueryKeepsAllWithRecentsFirst() {
        let ranked = ToolRanking.rank(catalog, query: "  ", recents: ["text.count", "pdf.merge"])
        #expect(ids(ranked) == ["text.count", "pdf.merge", "video.compress", "video.gif", "image.compress"])
    }

    @Test func queryIsCaseAndSpaceInsensitive() {
        #expect(ToolRanking.normalise("  Merge   PDF ") == "merge pdf")
        #expect(ToolRanking.rank(catalog, query: "MERGE").first?.id == "pdf.merge")
    }
}

@Suite struct ToolShelfTests {
    @Test func toggleFavouriteAddsThenRemoves() {
        let shelf = ToolShelf().togglingFavourite("a").togglingFavourite("b")
        #expect(shelf.favourites == ["a", "b"])
        #expect(shelf.togglingFavourite("a").favourites == ["b"])
    }

    @Test func togglingReturnsANewValue() {
        let original = ToolShelf()
        _ = original.togglingFavourite("a")
        #expect(original.favourites.isEmpty)
    }

    @Test func recordingOpenMovesToFrontWithoutDuplicates() {
        let shelf = ToolShelf().recordingOpen("a").recordingOpen("b").recordingOpen("a")
        #expect(shelf.recents == ["a", "b"])
    }

    @Test func recentsAreCapped() {
        let shelf = (1...12).reduce(ToolShelf()) { $0.recordingOpen("t\($1)") }
        #expect(shelf.recents.count == ToolShelf.recentLimit)
        #expect(shelf.recents.first == "t12")
        #expect(!shelf.recents.contains("t1"))
    }

    @Test func resolveSkipsMissingIdsAndKeepsOrder() {
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        #expect(ids(ToolShelf.resolve(["pdf.merge", "gone.tool", "video.gif"], in: byID)) == ["pdf.merge", "video.gif"])
    }
}

@Suite struct ShelfStorageTests {
    private func freshDefaults() -> UserDefaults {
        let name = "AppShellTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func roundTrips() {
        let storage = ShelfStorage(defaults: freshDefaults())
        let shelf = ToolShelf(favourites: ["a", "b"], recents: ["c"])
        storage.save(shelf)
        #expect(storage.load() == shelf)
    }

    @Test func emptyDefaultsLoadEmptyShelf() {
        #expect(ShelfStorage(defaults: freshDefaults()).load() == ToolShelf())
    }

    @Test func loadCleansDuplicatesAndOverlongRecents() {
        let defaults = freshDefaults()
        defaults.set(["a", "a", "b"], forKey: ShelfStorage.favouritesKey)
        defaults.set((1...20).map { "t\($0)" } + ["t1"], forKey: ShelfStorage.recentsKey)
        let shelf = ShelfStorage(defaults: defaults).load()
        #expect(shelf.favourites == ["a", "b"])
        #expect(shelf.recents.count == ToolShelf.recentLimit)
    }
}

@MainActor
@Suite struct ShellModelTests {
    private func model() -> ShellModel {
        let name = "AppShellTests.model.\(UUID().uuidString)"
        return ShellModel(tools: catalog + [tool("video.gif", "Duplicate id")], storage: ShelfStorage(defaults: UserDefaults(suiteName: name)!))
    }

    @Test func duplicateIdsKeepFirst() {
        let model = model()
        #expect(model.tools.count == catalog.count)
        #expect(model.tools.first { $0.id == "video.gif" }?.name == "Video to GIF")
    }

    @Test func openRecordsRecentAndChangesRoute() {
        let model = model()
        model.open("pdf.merge")
        #expect(model.currentTool?.id == "pdf.merge")
        #expect(ids(model.recents) == ["pdf.merge"])
        model.goHome()
        #expect(model.isHome)
    }

    @Test func reopeningGivesAFreshVisit() {
        let model = model()
        model.open("pdf.merge")
        let first = model.route
        model.open("pdf.merge")
        #expect(model.route != first)
    }

    @Test func unknownIdsAreIgnored() {
        let model = model()
        model.open("nope")
        model.toggleFavourite("nope")
        #expect(model.isHome)
        #expect(model.favourites.isEmpty)
    }

    @Test func searchRespectsCategoryAndOpensTopHit() {
        let model = model()
        model.query = "compress"
        model.category = .images
        #expect(ids(model.searchResults) == ["image.compress"])
        model.openTopHit()
        #expect(model.currentTool?.id == "image.compress")
    }
}

@MainActor
@Suite struct HotkeyServiceTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "AppShellTests.hotkey.\(UUID().uuidString)")!
    }

    @Test func registersAndReleasesTheShortcut() {
        let service = HotkeyService(defaults: defaults()) {}
        service.apply()
        #expect(service.status == .active)
        service.isEnabled = false
        #expect(service.status == .off)
        service.shutdown()
    }

    @Test func enabledByDefaultAndPersisted() {
        let store = defaults()
        let service = HotkeyService(defaults: store) {}
        #expect(service.isEnabled)
        service.isEnabled = false
        #expect(HotkeyService(defaults: store) {}.isEnabled == false)
        service.shutdown()
    }
}

@MainActor
@Suite struct LauncherModelTests {
    private func launcher(opened: @escaping (String) -> Void = { _ in }) -> LauncherModel {
        let shell = ShellModel(tools: catalog, storage: ShelfStorage(defaults: UserDefaults(suiteName: "AppShellTests.launcher.\(UUID().uuidString)")!))
        return LauncherModel(shell: shell, onOpen: opened)
    }

    @Test func arrowsWrapAndTypingResetsSelection() {
        let model = launcher()
        model.query = "compress"
        #expect(model.results.count == 3)
        model.move(-1)
        #expect(model.selection == 2)
        model.move(1)
        #expect(model.selection == 0)
        model.move(1)
        model.query = "merge"
        #expect(model.selection == 0)
    }

    @Test func returnOpensTheHighlightedTool() {
        var opened: String?
        let model = launcher { opened = $0 }
        model.query = "compress"
        model.move(1)
        model.openSelected()
        #expect(opened == model.results[1].id)
    }

    @Test func noResultsOpensNothing() {
        var opened: String?
        let model = launcher { opened = $0 }
        model.query = "zzz"
        model.openSelected()
        #expect(opened == nil)
    }
}
