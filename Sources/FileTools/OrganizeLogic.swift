import Foundation
import UniformTypeIdentifiers
import KitCore

/// "pbs.twimg.com" and anything under it is called "X".
struct SourceRule: Codable, Equatable, Identifiable {
    var id = UUID()
    var host: String
    var name: String
}

enum Organize {
    static let attributeName = "com.apple.metadata:kMDItemWhereFroms"
    static let unknownName = "Unknown"

    static let defaultRules: [SourceRule] = [
        ("twimg.com", "X"), ("x.com", "X"), ("twitter.com", "X"),
        ("cdninstagram.com", "Instagram"), ("instagram.com", "Instagram"),
        ("redd.it", "Reddit"), ("redditmedia.com", "Reddit"), ("redditstatic.com", "Reddit"), ("reddit.com", "Reddit"),
        ("pinimg.com", "Pinterest"), ("pinterest.com", "Pinterest"),
        ("fbcdn.net", "Facebook"), ("facebook.com", "Facebook"),
        ("discordapp.com", "Discord"), ("discordapp.net", "Discord"), ("discord.com", "Discord"),
        ("tumblr.com", "Tumblr"), ("googleusercontent.com", "Google"),
    ].map { SourceRule(host: $0.0, name: $0.1) }

    // MARK: Reading the download address

    /// The addresses macOS stored with a download (file URL first, then the page it came from).
    static func whereFroms(_ url: URL) -> [String] {
        let size = getxattr(url.path, attributeName, nil, 0, 0, 0)
        guard size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, attributeName, &buffer, size, 0, 0) == size,
              let list = try? PropertyListSerialization.propertyList(from: Data(buffer), format: nil) as? [Any] else { return [] }
        return list.compactMap { $0 as? String }
    }

    /// Writes the attribute the way a browser does. Used by tests.
    static func setWhereFroms(_ addresses: [String], on url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: addresses, format: .binary, options: 0)
        let result = data.withUnsafeBytes { setxattr(url.path, attributeName, $0.baseAddress, data.count, 0, 0) }
        guard result == 0 else { throw ToolError("Could not set the download address.") }
    }

    /// Host of the first web address in `addresses`, without "www.".
    static func host(of addresses: [String]) -> String? {
        for address in addresses {
            guard let components = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  var host = components.host?.lowercased(), !host.isEmpty else { continue }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            return host
        }
        return nil
    }

    // MARK: Naming the source

    /// Name for `host`: the first rule it matches (exact or subdomain), else its own registrable domain.
    static func sourceName(host: String, rules: [SourceRule]) -> String {
        for rule in rules {
            let pattern = rule.host.lowercased().trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty else { continue }
            if host == pattern || host.hasSuffix("." + pattern) { return rule.name }
        }
        return registrableDomain(host)
    }

    /// "images.unsplash.com" becomes "unsplash.com"; "news.bbc.co.uk" becomes "bbc.co.uk".
    static func registrableDomain(_ host: String) -> String {
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let secondLevel: Set<String> = ["co", "com", "org", "net", "gov", "edu", "ac"]
        let keep = (labels[labels.count - 1].count == 2 && secondLevel.contains(labels[labels.count - 2])) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// Folder- and album-safe version of a source name.
    static func safeName(_ name: String) -> String {
        var cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return cleaned.isEmpty ? unknownName : cleaned
    }

    // MARK: Planning

    struct Entry: Identifiable, Equatable {
        var id: URL { url }
        let url: URL
        /// Nil when the file has no usable download address.
        let source: String?
    }

    /// Images directly inside `folder` (not its subfolders), with their source names.
    static func entries(in folder: URL, rules: [SourceRule]) throws -> [Entry] {
        let contents = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return contents
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .filter { Files.accepts($0, types: [.image]) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { url in
                let source = host(of: whereFroms(url)).map { safeName(sourceName(host: $0, rules: rules)) }
                return Entry(url: url, source: source)
            }
    }

    /// What will actually be handled: entries with no source only count when `includeUnknown` is on.
    static func planned(_ entries: [Entry], includeUnknown: Bool) -> [(url: URL, group: String)] {
        entries.compactMap { entry in
            if let source = entry.source { return (entry.url, source) }
            return includeUnknown ? (entry.url, unknownName) : nil
        }
    }

    // MARK: Doing it

    /// Copies (or moves) each file into `<destination>/<group>/`. Names are made unique; originals are
    /// untouched when copying. Returns the new files. A failure stops the run and says which file.
    static func place(_ plan: [(url: URL, group: String)], into destination: URL, move: Bool) throws -> [URL] {
        let manager = FileManager.default
        var made: [URL] = []
        for item in plan {
            let folder = destination.appendingPathComponent(item.group, isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = Output.uniqueURL(in: folder, name: item.url.deletingPathExtension().lastPathComponent, ext: item.url.pathExtension)
            do {
                if move { try manager.moveItem(at: item.url, to: target) } else { try manager.copyItem(at: item.url, to: target) }
            } catch {
                throw ToolError("\(item.url.lastPathComponent): \(error.localizedDescription)")
            }
            made.append(target)
        }
        return made
    }

    // MARK: Editable rules, kept between launches

    private static let rulesKey = "organize.sourceRules"

    static func loadRules(_ defaults: UserDefaults = .standard) -> [SourceRule] {
        guard let data = defaults.data(forKey: rulesKey), let rules = try? JSONDecoder().decode([SourceRule].self, from: data) else {
            return defaultRules
        }
        return rules
    }

    static func saveRules(_ rules: [SourceRule], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(rules), forKey: rulesKey)
    }
}
