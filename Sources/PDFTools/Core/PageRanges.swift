import Foundation
import KitCore

/// Parses page lists typed by the user, e.g. "1-3, 7, 10-".
enum PageRanges {
    /// Returns one group of zero-based page indexes per comma-separated entry.
    /// "a-b" is a range, "a-" runs to the last page, "-b" starts at the first, "a" is a single page.
    static func parse(_ text: String, pageCount: Int) throws -> [[Int]] {
        let entries = text
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.filter { !$0.isWhitespace } }
            .filter { !$0.isEmpty }
        guard !entries.isEmpty else { throw ToolError("Type at least one page or range, such as 1-3, 7, 10-") }
        return try entries.map { try group(String($0), pageCount: pageCount) }
    }

    /// All pages named by `text`, in the order typed, without duplicates.
    static func pages(_ text: String, pageCount: Int) throws -> [Int] {
        var seen = Set<Int>()
        return try parse(text, pageCount: pageCount).flatMap { $0 }.filter { seen.insert($0).inserted }
    }

    private static func group(_ entry: String, pageCount: Int) throws -> [Int] {
        let parts = entry.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        let first: Int, last: Int
        switch parts.count {
        case 1:
            first = try number(parts[0], in: entry)
            last = first
        case 2:
            guard !(parts[0].isEmpty && parts[1].isEmpty) else { throw ToolError("\"\(entry)\" is not a page range.") }
            first = parts[0].isEmpty ? 1 : try number(parts[0], in: entry)
            last = parts[1].isEmpty ? pageCount : try number(parts[1], in: entry)
        default:
            throw ToolError("\"\(entry)\" is not a page range.")
        }
        guard first >= 1 else { throw ToolError("Page numbers start at 1.") }
        guard first <= last else { throw ToolError("\"\(entry)\" runs backwards. Put the smaller page first.") }
        guard last <= pageCount else {
            throw ToolError("\"\(entry)\" goes past the last page (\(pageCount)).")
        }
        return Array((first - 1)...(last - 1))
    }

    private static func number(_ text: String, in entry: String) throws -> Int {
        guard let value = Int(text) else { throw ToolError("\"\(entry)\" is not a page range.") }
        return value
    }

    /// "3" for one page, "3-7" for a run, "3,5,9" otherwise. One-based, for file names.
    static func label(for indexes: [Int]) -> String {
        guard let first = indexes.first, let last = indexes.last else { return "" }
        if indexes.count == 1 { return "\(first + 1)" }
        let isRun = zip(indexes, indexes.dropFirst()).allSatisfy { $1 == $0 + 1 }
        return isRun ? "\(first + 1)-\(last + 1)" : indexes.map { "\($0 + 1)" }.joined(separator: ",")
    }
}
