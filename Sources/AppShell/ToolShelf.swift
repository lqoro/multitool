import Foundation
import KitCore

/// Favourite and recently used tool ids. A value type: every change returns a new shelf.
struct ToolShelf: Equatable {
    static let recentLimit = 8

    var favourites: [String] = []
    var recents: [String] = []

    func isFavourite(_ id: String) -> Bool { favourites.contains(id) }

    /// Adds `id` to the end of the favourites, or removes it if it is already there.
    func togglingFavourite(_ id: String) -> ToolShelf {
        let updated = isFavourite(id) ? favourites.filter { $0 != id } : favourites + [id]
        return ToolShelf(favourites: updated, recents: recents)
    }

    /// Moves `id` to the front of the recents and drops the oldest beyond `recentLimit`.
    func recordingOpen(_ id: String) -> ToolShelf {
        let updated = Array(([id] + recents.filter { $0 != id }).prefix(Self.recentLimit))
        return ToolShelf(favourites: favourites, recents: updated)
    }

    /// The tools for `ids`, in the same order. Ids with no tool (removed or renamed since) are skipped.
    static func resolve(_ ids: [String], in toolsByID: [String: Tool]) -> [Tool] {
        ids.compactMap { toolsByID[$0] }
    }
}

/// Reads and writes a `ToolShelf` in UserDefaults.
struct ShelfStorage {
    static let favouritesKey = "shell.favourites"
    static let recentsKey = "shell.recents"

    var defaults: UserDefaults = .standard

    func load() -> ToolShelf {
        ToolShelf(
            favourites: Self.uniqued(defaults.stringArray(forKey: Self.favouritesKey) ?? []),
            recents: Array(Self.uniqued(defaults.stringArray(forKey: Self.recentsKey) ?? []).prefix(ToolShelf.recentLimit))
        )
    }

    func save(_ shelf: ToolShelf) {
        defaults.set(shelf.favourites, forKey: Self.favouritesKey)
        defaults.set(shelf.recents, forKey: Self.recentsKey)
    }

    /// Stored data is external input: drop repeated ids so lists never show a tool twice.
    private static func uniqued(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
