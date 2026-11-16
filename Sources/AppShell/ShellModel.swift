import SwiftUI
import KitCore

/// Navigation, search and favourites state for the main window.
@MainActor
final class ShellModel: ObservableObject {
    enum Route: Equatable {
        case home
        /// `visit` changes on every open so the tool's view is rebuilt from scratch.
        case tool(id: String, visit: UUID)
    }

    let tools: [Tool]
    private let toolsByID: [String: Tool]
    private let storage: ShelfStorage

    @Published private(set) var route: Route = .home
    @Published var query = ""
    /// The category filter on the home screen; nil shows every category.
    @Published var category: ToolCategory?
    @Published private(set) var shelf: ToolShelf
    /// Bumped to ask the home screen to put the cursor in the search field.
    @Published private(set) var searchFocusToken = 0

    /// Brings the main window forward (reopening it if it was closed). Set by the app runtime.
    var presentMainWindow: () -> Void = {}

    init(tools: [Tool], storage: ShelfStorage = ShelfStorage()) {
        let unique = Self.uniqued(tools)
        self.tools = unique
        self.toolsByID = Dictionary(uniqueKeysWithValues: unique.map { ($0.id, $0) })
        self.storage = storage
        self.shelf = storage.load()
    }

    /// Keeps the first tool for each id; a repeated id would otherwise break lists and lookups.
    nonisolated static func uniqued(_ tools: [Tool]) -> [Tool] {
        var seen = Set<String>()
        return tools.filter { seen.insert($0.id).inserted }
    }

    // MARK: Derived

    var isHome: Bool { route == .home }

    var currentTool: Tool? {
        guard case let .tool(id, _) = route else { return nil }
        return toolsByID[id]
    }

    var isSearching: Bool { !ToolRanking.normalise(query).isEmpty }
    var favourites: [Tool] { ToolShelf.resolve(shelf.favourites, in: toolsByID) }
    var recents: [Tool] { ToolShelf.resolve(shelf.recents, in: toolsByID) }

    func tools(in category: ToolCategory) -> [Tool] {
        tools.filter { $0.category == category }
    }

    /// Categories shown on the home screen: the selected one, or every category that has tools.
    var visibleCategories: [ToolCategory] {
        if let category { return [category] }
        return ToolCategory.allCases.filter { category in tools.contains { $0.category == category } }
    }

    /// Tools matching the search text inside the selected category, best match first.
    var searchResults: [Tool] {
        let pool = tools.filter { (category == nil || $0.category == category) && $0.matches(query) }
        return ToolRanking.rank(pool, query: query, recents: shelf.recents)
    }

    func isFavourite(_ id: String) -> Bool { shelf.isFavourite(id) }

    // MARK: Actions

    func open(_ id: String) {
        guard toolsByID[id] != nil else { return }
        update(shelf.recordingOpen(id))
        route = .tool(id: id, visit: UUID())
    }

    func goHome() {
        route = .home
    }

    func toggleFavourite(_ id: String) {
        guard toolsByID[id] != nil else { return }
        update(shelf.togglingFavourite(id))
    }

    func focusSearch() {
        route = .home
        searchFocusToken += 1
    }

    func openTopHit() {
        guard isSearching, let first = searchResults.first else { return }
        open(first.id)
    }

    private func update(_ newShelf: ToolShelf) {
        shelf = newShelf
        storage.save(newShelf)
    }
}
