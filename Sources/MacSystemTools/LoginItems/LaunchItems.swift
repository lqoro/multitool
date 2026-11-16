import Foundation
import KitCore

/// A launchd job described by a plist in one of the LaunchAgents / LaunchDaemons folders.
struct LaunchItem: Identifiable, Equatable {
    enum Scope: String, CaseIterable {
        case userAgent = "Your agents"
        case globalAgent = "Agents for all users"
        case globalDaemon = "System daemons"
        case appleAgent = "Apple agents"
        case appleDaemon = "Apple daemons"

        var folder: String {
            switch self {
            case .userAgent: "~/Library/LaunchAgents"
            case .globalAgent: "/Library/LaunchAgents"
            case .globalDaemon: "/Library/LaunchDaemons"
            case .appleAgent: "/System/Library/LaunchAgents"
            case .appleDaemon: "/System/Library/LaunchDaemons"
            }
        }

        /// Agents run in the logged-in user's launchd domain, so the user can turn them off.
        var isUserDomain: Bool { self == .userAgent || self == .globalAgent }
    }

    let plist: URL
    let label: String
    let program: String?
    let scope: Scope
    let runAtLoad: Bool
    let keepAlive: Bool
    let disabledInPlist: Bool
    var id: String { plist.path }

    var isApple: Bool { scope == .appleAgent || scope == .appleDaemon || label.hasPrefix("com.apple.") }
    /// Turning off is only offered for third-party agents in the user's own domain.
    var canToggle: Bool { scope.isUserDomain && !isApple }
}

enum LaunchItems {
    static let launchctl = "/bin/launchctl"
    static let osascript = "/usr/bin/osascript"

    static func folders(home: URL) -> [(URL, LaunchItem.Scope)] {
        [
            (home.appendingPathComponent("Library/LaunchAgents"), .userAgent),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .globalAgent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .globalDaemon),
            (URL(fileURLWithPath: "/System/Library/LaunchAgents"), .appleAgent),
            (URL(fileURLWithPath: "/System/Library/LaunchDaemons"), .appleDaemon),
        ]
    }

    static func parse(plist dictionary: [String: Any], url: URL, scope: LaunchItem.Scope) -> LaunchItem? {
        let label = dictionary["Label"] as? String ?? url.deletingPathExtension().lastPathComponent
        guard !label.isEmpty else { return nil }
        let program = (dictionary["Program"] as? String) ?? (dictionary["ProgramArguments"] as? [String])?.first
        let keepAlive: Bool
        switch dictionary["KeepAlive"] {
        case let value as Bool: keepAlive = value
        case is [String: Any]: keepAlive = true
        default: keepAlive = false
        }
        return LaunchItem(plist: url, label: label, program: program, scope: scope,
                          runAtLoad: dictionary["RunAtLoad"] as? Bool ?? false, keepAlive: keepAlive,
                          disabledInPlist: dictionary["Disabled"] as? Bool ?? false)
    }

    /// Every plist in the launchd folders. `includeApple` adds /System/Library.
    static func load(home: URL, includeApple: Bool) -> [LaunchItem] {
        var items: [LaunchItem] = []
        for (folder, scope) in folders(home: home) {
            if !includeApple && (scope == .appleAgent || scope == .appleDaemon) { continue }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "plist" {
                guard let data = try? Data(contentsOf: file),
                      let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let item = parse(plist: dictionary, url: file, scope: scope) else { continue }
                items.append(item)
            }
        }
        return items.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    static func userDomain(uid: uid_t = getuid()) -> String { "gui/\(uid)" }

    static func printDisabledArguments(domain: String) -> [String] { ["print-disabled", domain] }
    static let listArguments = ["list"]

    /// Override state from `launchctl print-disabled`: label -> disabled.
    /// Lines look like `"com.foo.agent" => disabled` (older systems: `=> true`).
    static func parseDisabled(_ output: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let arrow = line.range(of: "=>") else { continue }
            let label = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let value = line[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty else { continue }
            switch value {
            case "disabled", "true": result[label] = true
            case "enabled", "false": result[label] = false
            default: break
            }
        }
        return result
    }

    /// Loaded jobs from `launchctl list` ("PID Status Label"): label -> pid (nil when loaded but idle).
    static func parseList(_ output: String) -> [String: Int?] {
        var result: [String: Int?] = [:]
        for line in output.split(whereSeparator: \.isNewline).dropFirst() {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 3 else { continue }
            result[String(columns[2])] = Int(columns[0])
        }
        return result
    }

    /// Commands that turn an agent off (persistently, then stop it now) or back on (then load it now).
    /// Only the first command of each pair must succeed; the second fails harmlessly when the job was
    /// already stopped or loaded.
    static func toggleCommands(for item: LaunchItem, enable: Bool, domain: String) -> [[String]] {
        enable
            ? [["enable", "\(domain)/\(item.label)"], ["bootstrap", domain, item.plist.path]]
            : [["disable", "\(domain)/\(item.label)"], ["bootout", domain, item.plist.path]]
    }

    // MARK: Open at Login apps

    /// Lists login items through System Events, one "name<TAB>path" per line.
    static let loginItemsScript = """
    set out to ""
    tell application "System Events"
        repeat with anItem in login items
            set out to out & (name of anItem) & tab & (path of anItem) & linefeed
        end repeat
    end tell
    return out
    """

    struct LoginApp: Identifiable, Equatable {
        let name: String
        let path: String
        var id: String { path.isEmpty ? name : path }
    }

    static func parseLoginItems(_ output: String) -> [LoginApp] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let name = parts.first, !name.isEmpty else { return nil }
            return LoginApp(name: name, path: parts.count > 1 ? parts[1] : "")
        }
    }
}
