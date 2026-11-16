import Foundation
import KitCore

enum RenameMode: String, CaseIterable, Identifiable {
    case replace = "Replace Text", add = "Add Text", format = "Format", changeCase = "Change Case"
    var id: String { rawValue }
}

enum RenameCase: String, CaseIterable, Identifiable {
    case lower = "lowercase", upper = "UPPERCASE", title = "Title Case", sentence = "Sentence case"
    var id: String { rawValue }
}

enum RenameDateSource: String, CaseIterable, Identifiable {
    case created = "Date created", modified = "Date modified", today = "Today"
    var id: String { rawValue }
}

enum RenameSort: String, CaseIterable, Identifiable {
    case name = "Name", created = "Date created", modified = "Date modified"
    var id: String { rawValue }
}

struct RenameOptions: Equatable {
    var mode: RenameMode = .replace
    // Replace Text
    var find = ""
    var replacement = ""
    var useRegex = false
    var caseSensitive = false
    // Add Text
    var addText = ""
    var addAtStart = true
    // Format
    var customName = ""
    var useCustomName = false
    var appendDate = false          // false appends a number
    var appendBefore = false
    var separator = " "
    var startNumber = 1
    var digits = 1
    var dateSource: RenameDateSource = .created
    var dateFormat = "yyyy-MM-dd"
    // Change Case
    var caseStyle: RenameCase = .lower
    /// Replace and Change Case also touch the extension when this is on.
    var includeExtension = false
}

struct RenameInput: Equatable {
    var url: URL
    var created: Date
    var modified: Date
}

enum RenameStatus: Equatable {
    case unchanged
    case ready
    case conflict(String)
}

struct RenameItem: Identifiable, Equatable {
    var id: URL { source }
    let source: URL
    let newName: String
    let status: RenameStatus
    var oldName: String { source.lastPathComponent }
    var destination: URL { source.deletingLastPathComponent().appendingPathComponent(newName) }
}

struct RenamePlan: Equatable {
    var items: [RenameItem]
    /// A problem with the options themselves, such as a broken regular expression.
    var optionsError: String?
    var changes: [RenameItem] { items.filter { $0.status == .ready } }
    var conflictCount: Int { items.filter { if case .conflict = $0.status { true } else { false } }.count }
    var canApply: Bool { optionsError == nil && conflictCount == 0 && !changes.isEmpty }
}

enum Rename {
    // MARK: Planning

    static func sorted(_ inputs: [RenameInput], by sort: RenameSort, ascending: Bool) -> [RenameInput] {
        let ordered = inputs.sorted { a, b in
            switch sort {
            case .name: a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
            case .created: a.created < b.created
            case .modified: a.modified < b.modified
            }
        }
        return ascending ? ordered : ordered.reversed()
    }

    /// `exists` answers whether a file is on disk; it is a parameter so tests need no real folder.
    static func plan(
        _ inputs: [RenameInput], options: RenameOptions, now: Date = Date(),
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> RenamePlan {
        var regex: NSRegularExpression?
        if options.mode == .replace, options.useRegex, !options.find.isEmpty {
            do {
                regex = try NSRegularExpression(pattern: options.find, options: options.caseSensitive ? [] : [.caseInsensitive])
            } catch {
                return RenamePlan(items: inputs.map { RenameItem(source: $0.url, newName: $0.url.lastPathComponent, status: .unchanged) },
                                  optionsError: "The pattern is not a valid regular expression.")
            }
        }
        let names = inputs.enumerated().map { index, input in
            newName(for: input, index: index, options: options, regex: regex, now: now)
        }
        return RenamePlan(items: statuses(inputs, names: names, exists: exists), optionsError: nil)
    }

    static func newName(for input: RenameInput, index: Int, options: RenameOptions, regex: NSRegularExpression?, now: Date) -> String {
        let full = input.url.lastPathComponent
        let ext = input.url.pathExtension
        let base = ext.isEmpty ? full : String(full.dropLast(ext.count + 1))
        func join(_ base: String) -> String { ext.isEmpty ? base : base + "." + ext }

        switch options.mode {
        case .replace:
            guard !options.find.isEmpty else { return full }
            let target = options.includeExtension ? full : base
            let result: String
            if let regex {
                result = regex.stringByReplacingMatches(
                    in: target, range: NSRange(target.startIndex..., in: target), withTemplate: options.replacement)
            } else {
                result = target.replacingOccurrences(
                    of: options.find, with: options.replacement,
                    options: options.caseSensitive ? [] : [.caseInsensitive])
            }
            return options.includeExtension ? result : join(result)
        case .add:
            guard !options.addText.isEmpty else { return full }
            return join(options.addAtStart ? options.addText + base : base + options.addText)
        case .format:
            let name = options.useCustomName ? options.customName : base
            let piece = options.appendDate
                ? dateText(for: input, options: options, now: now)
                : numberText(index: index, options: options)
            let combined: String
            if name.isEmpty {
                combined = piece
            } else {
                combined = options.appendBefore ? piece + options.separator + name : name + options.separator + piece
            }
            return join(combined)
        case .changeCase:
            let target = options.includeExtension ? full : base
            let result = convert(target, to: options.caseStyle)
            return options.includeExtension ? result : join(result)
        }
    }

    static func numberText(index: Int, options: RenameOptions) -> String {
        let number = String(options.startNumber + index)
        let padding = max(options.digits - number.count, 0)
        return String(repeating: "0", count: padding) + number
    }

    static func dateText(for input: RenameInput, options: RenameOptions, now: Date) -> String {
        let date: Date
        switch options.dateSource {
        case .created: date = input.created
        case .modified: date = input.modified
        case .today: date = now
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = options.dateFormat.isEmpty ? "yyyy-MM-dd" : options.dateFormat
        return formatter.string(from: date)
    }

    static func convert(_ text: String, to style: RenameCase) -> String {
        switch style {
        case .lower: return text.lowercased()
        case .upper: return text.uppercased()
        case .title: return text.lowercased().capitalized
        case .sentence:
            let lower = text.lowercased()
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }
    }

    // MARK: Conflicts

    /// Why `name` cannot be a file name, or nil when it is fine.
    static func invalidReason(_ name: String) -> String? {
        if name.isEmpty { return "The name would be empty" }
        if name == "." || name == ".." { return "That is not a valid name" }
        if name.contains("/") || name.contains("\0") { return "A name cannot contain a slash" }
        if name.utf8.count > 255 { return "The name is too long" }
        return nil
    }

    /// Names compare case-insensitively and ignoring Unicode form, as on a default Mac volume.
    private static func key(_ directory: URL, _ name: String) -> String {
        directory.standardizedFileURL.path + "/" + name.precomposedStringWithCanonicalMapping.lowercased()
    }

    static func statuses(_ inputs: [RenameInput], names: [String], exists: (URL) -> Bool) -> [RenameItem] {
        let sourceKeys = Set(inputs.map { key($0.url.deletingLastPathComponent(), $0.url.lastPathComponent) })
        var targetCounts: [String: Int] = [:]
        for (input, name) in zip(inputs, names) {
            targetCounts[key(input.url.deletingLastPathComponent(), name), default: 0] += 1
        }
        return zip(inputs, names).map { input, name in
            let directory = input.url.deletingLastPathComponent()
            let own = key(directory, input.url.lastPathComponent)
            let target = key(directory, name)
            let status: RenameStatus
            if name == input.url.lastPathComponent {
                status = .unchanged
            } else if let reason = invalidReason(name) {
                status = .conflict(reason)
            } else if targetCounts[target, default: 0] > 1 {
                status = .conflict("Another file in the list gets the same name")
            } else if target != own, !sourceKeys.contains(target), exists(directory.appendingPathComponent(name)) {
                status = .conflict("A file with this name already exists")
            } else {
                status = .ready
            }
            return RenameItem(source: input.url, newName: name, status: status)
        }
    }

    // MARK: Applying

    struct Move: Equatable {
        let from: URL
        let to: URL
    }

    /// Renames in two steps (to a temporary name, then to the final one) so swaps and chains such as
    /// a->b, b->c work. If anything fails, everything already moved is put back. Returns the moves made.
    static func apply(_ moves: [Move]) throws -> [Move] {
        let manager = FileManager.default
        var staged: [(temp: URL, move: Move)] = []
        do {
            for move in moves {
                let temp = move.from.deletingLastPathComponent().appendingPathComponent(".multitool-\(UUID().uuidString)")
                try manager.moveItem(at: move.from, to: temp)
                staged.append((temp, move))
            }
        } catch {
            for entry in staged.reversed() { try? manager.moveItem(at: entry.temp, to: entry.move.from) }
            throw ToolError("Could not rename: \(error.localizedDescription). Nothing was changed.")
        }
        var finished: [(temp: URL, move: Move)] = []
        do {
            for entry in staged {
                try manager.moveItem(at: entry.temp, to: entry.move.to)
                finished.append(entry)
            }
        } catch {
            for entry in finished.reversed() { try? manager.moveItem(at: entry.move.to, to: entry.temp) }
            for entry in staged.reversed() { try? manager.moveItem(at: entry.temp, to: entry.move.from) }
            throw ToolError("Could not rename: \(error.localizedDescription). Nothing was changed.")
        }
        return moves
    }

    static func undo(_ moves: [Move]) throws {
        _ = try apply(moves.map { Move(from: $0.to, to: $0.from) })
    }

    static func moves(from plan: RenamePlan) -> [Move] {
        plan.changes.map { Move(from: $0.source, to: $0.destination) }
    }
}
