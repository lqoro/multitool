import Foundation
import KitCore

/// Orders tools for a typed query. Pure, so it can be unit-tested without any UI.
enum ToolRanking {
    /// How well a tool matches; lower is better.
    enum Tier: Int, Comparable {
        /// The name starts with the query ("comp" → Compress Video).
        case namePrefix
        /// Every query word starts a word of the name ("vid" → Compress Video, "to gif" → Video to GIF).
        case wordPrefix
        /// The query appears somewhere inside the name ("press" → Compress Video).
        case nameSubstring
        /// Only the summary, keywords or category match.
        case secondary

        static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    static func normalise(_ query: String) -> String {
        query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func tier(for tool: Tool, query: String) -> Tier? {
        let query = normalise(query)
        guard !query.isEmpty else { return nil }
        let name = tool.name.lowercased()
        if name.hasPrefix(query) { return .namePrefix }

        let nameWords = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let queryWords = query.split(separator: " ")
        if queryWords.allSatisfy({ word in nameWords.contains { $0.hasPrefix(word) } }) { return .wordPrefix }
        if name.contains(query) { return .nameSubstring }
        return tool.matches(query) ? .secondary : nil
    }

    /// Tools matching `query`, best first. Ties go to the more recently used tool, then to the original
    /// order. An empty query keeps every tool, recently used ones first.
    static func rank(_ tools: [Tool], query: String, recents: [String] = []) -> [Tool] {
        let recency = Dictionary(recents.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let isEmptyQuery = normalise(query).isEmpty

        let scored: [(tool: Tool, tier: Int, recency: Int, order: Int)] = tools.enumerated().compactMap { order, tool in
            let recencyRank = recency[tool.id] ?? Int.max
            if isEmptyQuery { return (tool, 0, recencyRank, order) }
            guard let tier = tier(for: tool, query: query) else { return nil }
            return (tool, tier.rawValue, recencyRank, order)
        }
        return scored
            .sorted { ($0.tier, $0.recency, $0.order) < ($1.tier, $1.recency, $1.order) }
            .map(\.tool)
    }
}
