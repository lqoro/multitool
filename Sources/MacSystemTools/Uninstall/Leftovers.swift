import Foundation

/// A file or folder an app left in ~/Library.
struct Leftover: Identifiable, Hashable {
    let url: URL
    /// Library subfolder it lives in, e.g. "Caches".
    let place: String
    var size: Int64 = 0
    /// False when the match is uncertain or risky; the item then starts unticked.
    var selectedByDefault = true
    /// Why the item needs a closer look, shown next to it.
    var warning: String?
    var id: String { url.path }
}

/// Files from an app that is no longer installed, grouped by the bundle id they belong to.
struct OrphanGroup: Identifiable {
    let bundleID: String
    var items: [Leftover]
    var id: String { bundleID }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

enum Leftovers {
    /// Library subfolders where apps keep their data. `byName` marks places where apps also use
    /// their display name instead of the bundle id.
    struct Place {
        let path: String
        let byName: Bool
    }

    static let places: [Place] = [
        Place(path: "Application Support", byName: true),
        Place(path: "Caches", byName: true),
        Place(path: "Preferences", byName: false),
        Place(path: "Preferences/ByHost", byName: false),
        Place(path: "Containers", byName: false),
        Place(path: "Group Containers", byName: false),
        Place(path: "Application Scripts", byName: false),
        Place(path: "Saved Application State", byName: false),
        Place(path: "HTTPStorages", byName: false),
        Place(path: "WebKit", byName: false),
        Place(path: "Cookies", byName: false),
        Place(path: "Logs", byName: true),
        Place(path: "LaunchAgents", byName: false),
    ]

    /// Names shorter than this are too generic to match by name ("Mail", "Notes"...).
    static let minimumNameLength = 5
    static let fileSuffixes = [".plist", ".savedState", ".binarycookies"]

    /// Whether a Library entry called `entry` belongs to the app with `bundleID` / `appName`.
    static func matches(entry: String, place: Place, bundleID: String?, appName: String) -> Bool {
        matchesBundleID(entry: entry, place: place, bundleID: bundleID)
            || matchesName(entry: entry, place: place, appName: appName)
    }

    static func matchesBundleID(entry: String, place: Place, bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        let lower = entry.lowercased()
        let id = bundleID.lowercased()
        // "com.foo.app", "com.foo.app.plist", "com.foo.app.helper", "com.foo.app.ABC-123.plist" (ByHost)
        if lower == id || lower.hasPrefix(id + ".") { return true }
        // Group containers: "TEAMID.com.foo.app" or "group.com.foo.app"
        return place.path == "Group Containers" && lower.hasSuffix("." + id)
    }

    static func matchesName(entry: String, place: Place, appName: String) -> Bool {
        place.byName && appName.count >= minimumNameLength && entry.lowercased() == appName.lowercased()
    }

    /// True when the entry's own bundle id equals or extends the id of another installed app, so the data
    /// may belong to that app. `installedIDs` must be lowercased.
    static func belongsToAnotherApp(entry: String, place: Place, ownID: String?, installedIDs: Set<String>) -> Bool {
        guard let entryID = bundleID(fromEntry: entry, place: place)?.lowercased() else { return false }
        let own = ownID?.lowercased()
        return installedIDs.contains { other in
            other != own && (entryID == other || entryID.hasPrefix(other + "."))
        }
    }

    static let launchPlaces: Set<String> = ["LaunchAgents", "LaunchDaemons"]

    /// Existing leftovers for one app under `home`/Library, without sizes.
    /// Items that might belong to another installed app, that matched only by name, or that are launch
    /// agents/daemons come back with `selectedByDefault == false` and a warning.
    static func find(bundleID: String?, appName: String, home: URL, installedIDs: Set<String> = []) -> [Leftover] {
        // Apple's own data is shared with the system; never offered.
        if bundleID?.lowercased().hasPrefix("com.apple.") == true { return [] }
        var found: [Leftover] = []
        for place in places {
            let folder = home.appendingPathComponent("Library").appendingPathComponent(place.path)
            let children = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in children where matches(entry: name, place: place, bundleID: bundleID, appName: appName) {
                var item = Leftover(url: folder.appendingPathComponent(name), place: place.path)
                if belongsToAnotherApp(entry: name, place: place, ownID: bundleID, installedIDs: installedIDs) {
                    item.selectedByDefault = false
                    item.warning = "Its name matches another installed app."
                } else if !matchesBundleID(entry: name, place: place, bundleID: bundleID) {
                    item.selectedByDefault = false
                    item.warning = "Matched by name only. Check it is really this app's."
                } else if launchPlaces.contains(place.path) {
                    item.selectedByDefault = false
                    item.warning = "Launch item: it may be running. Remove it only if you are sure."
                }
                found.append(item)
            }
        }
        return found
    }

    /// The bundle id an entry is named after, or nil if the name is not reverse-DNS.
    /// "com.foo.app.plist" -> "com.foo.app", "ABCDE12345.com.foo.app" -> "com.foo.app".
    static func bundleID(fromEntry entry: String, place: Place) -> String? {
        var name = entry
        for suffix in fileSuffixes where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        var parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if place.path == "Group Containers", let first = parts.first, first == "group" || isTeamID(first) {
            parts.removeFirst()
        }
        if place.path == "Preferences/ByHost", parts.count > 3 {
            // "com.foo.app.<hardware UUID>"
            parts.removeLast()
        }
        guard parts.count >= 3, ["com", "org", "net", "io", "de", "co", "app", "dev", "me", "uk", "fr", "jp", "ch", "nl"].contains(parts[0].lowercased()),
              parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let id = parts.joined(separator: ".")
        return AppBundle.isValidBundleID(id) ? id : nil
    }

    static func isTeamID(_ text: String) -> Bool {
        text.count == 10 && text.unicodeScalars.allSatisfy { CharacterSet.uppercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) }
    }

    /// Whether files for `bundleID` should be listed as orphans: not Apple's and no installed app
    /// whose bundle id equals it or is a prefix of it (helpers and extensions share the app's prefix).
    static func isOrphan(_ bundleID: String, installed: Set<String>) -> Bool {
        let id = bundleID.lowercased()
        if id.hasPrefix("com.apple.") || id.hasPrefix("group.com.apple.") { return false }
        return !installed.contains { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }
    }

    /// Parses `launchctl list` output (PID, status, label per line) into lowercased labels.
    static func parseLoadedLabels(_ output: String) -> Set<String> {
        var labels = Set<String>()
        for line in output.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            if parts.count >= 3 { labels.insert(parts[2].trimmingCharacters(in: .whitespaces).lowercased()) }
        }
        return labels
    }

    /// Whether a loaded launchd job carries this bundle id or sits under it ("com.foo.app.helper").
    static func isLoaded(_ bundleID: String, labels: Set<String>) -> Bool {
        let id = bundleID.lowercased()
        return labels.contains { $0 == id || $0.hasPrefix(id + ".") }
    }

    /// Library entries named after bundle ids that no installed app owns. `installed` and `loadedLabels`
    /// must be lowercased. Ids with a job loaded in launchd are skipped: the software is still running.
    static func orphans(home: URL, installed: Set<String>, loadedLabels: Set<String> = []) -> [OrphanGroup] {
        var groups: [String: [Leftover]] = [:]
        for place in places {
            let folder = home.appendingPathComponent("Library").appendingPathComponent(place.path)
            let children = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in children {
                guard let id = bundleID(fromEntry: name, place: place), isOrphan(id, installed: installed),
                      !isLoaded(id, labels: loadedLabels) else { continue }
                var item = Leftover(url: folder.appendingPathComponent(name), place: place.path)
                if launchPlaces.contains(place.path) {
                    item.selectedByDefault = false
                    item.warning = "Launch item: it may still run in the background. Remove it only if you are sure."
                }
                groups[id.lowercased(), default: []].append(item)
            }
        }
        return groups.map { OrphanGroup(bundleID: $0.key, items: $0.value) }
    }
}
