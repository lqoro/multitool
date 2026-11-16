import Foundation

/// A piece of a document small enough to hand to the model, with the page it came from.
struct Passage: Equatable, Identifiable {
    let id: Int
    let page: Int
    let text: String
}

struct RankedPassage: Equatable {
    var passage: Passage
    var score: Double
}

struct Exchange: Equatable {
    var question: String
    var answer: String
}

enum Retrieval {
    static let passageCharacters = 900
    static let historyCharacters = 300

    /// Cuts each page into passages. Page numbers start at 1.
    static func passages(pages: [String], maxCharacters: Int = passageCharacters) -> [Passage] {
        var result: [Passage] = []
        for (offset, page) in pages.enumerated() {
            for chunk in TextChunker.split(page, maxCharacters: maxCharacters) {
                result.append(Passage(id: result.count, page: offset + 1, text: chunk))
            }
        }
        return result
    }

    /// Search terms of a text: lowercased content words with plural and possessive endings removed.
    static func terms(_ text: String) -> [String] {
        Tokenizer.words(text).map(Tokenizer.normalized).filter { !StopWords.english.contains($0) }.map(stem)
    }

    static func stem(_ word: String) -> String {
        var stem = word
        if stem.hasSuffix("'s") { stem.removeLast(2) }
        if stem.count > 4, stem.hasSuffix("ies") { return stem.dropLast(3) + "y" }
        if stem.count > 3, stem.hasSuffix("s"), !stem.hasSuffix("ss") { stem.removeLast() }
        return stem
    }

    /// BM25 ranking. Passages that share no term with the query are left out.
    static func rank(query: String, passages: [Passage], limit: Int) -> [RankedPassage] {
        let queryTerms = Set(terms(query))
        guard !queryTerms.isEmpty, !passages.isEmpty else { return [] }
        let documents = passages.map { terms($0.text) }
        let averageLength = max(Double(documents.reduce(0) { $0 + $1.count }) / Double(documents.count), 1)
        var documentFrequency: [String: Int] = [:]
        for document in documents {
            for term in Set(document) where queryTerms.contains(term) { documentFrequency[term, default: 0] += 1 }
        }
        let k1 = 1.5, b = 0.75
        let ranked = zip(passages, documents).compactMap { passage, document -> RankedPassage? in
            var counts: [String: Int] = [:]
            for term in document where queryTerms.contains(term) { counts[term, default: 0] += 1 }
            guard !counts.isEmpty else { return nil }
            let score = counts.reduce(0.0) { total, entry in
                let df = Double(documentFrequency[entry.key] ?? 0), tf = Double(entry.value)
                let idf = log(1 + (Double(passages.count) - df + 0.5) / (df + 0.5))
                return total + idf * tf * (k1 + 1) / (tf + k1 * (1 - b + b * Double(document.count) / averageLength))
            }
            return RankedPassage(passage: passage, score: score)
        }
        return Array(ranked.sorted { ($0.score, $1.passage.id) > ($1.score, $0.passage.id) }.prefix(limit))
    }

    /// Passages to answer from: the best matches, or an even spread over the document when the
    /// question names nothing to match (such as "what is this about?"). Returned in reading order.
    static func context(for question: String, passages: [Passage], limit: Int) -> [Passage] {
        let ranked = rank(query: question, passages: passages, limit: limit).map(\.passage)
        if !ranked.isEmpty { return ranked.sorted { $0.id < $1.id } }
        guard passages.count > limit, limit > 0 else { return passages }
        return (0..<limit).map { passages[$0 * passages.count / limit] }
    }

    /// Passages containing `needle`, ignoring case and accents.
    static func find(_ needle: String, in passages: [Passage]) -> [Passage] {
        let trimmed = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return passages.filter { $0.text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static let instructions = "You answer questions about a document using only the passages you are given. Each passage starts with its page in square brackets. After each fact, cite its page like this: (p. 3). If the passages do not contain the answer, say so. Be concise."

    static func prompt(question: String, passages: [Passage], history: [Exchange]) -> String {
        var parts: [String] = []
        if !history.isEmpty {
            let earlier = history.suffix(2).map { "Q: \(String($0.question.prefix(historyCharacters)))\nA: \(String($0.answer.prefix(historyCharacters)))" }
            parts.append("Earlier in this conversation:\n" + earlier.joined(separator: "\n"))
        }
        parts.append("Passages:\n" + passages.map { "[p. \($0.page)] \($0.text)" }.joined(separator: "\n\n"))
        parts.append("Question: \(question)")
        return parts.joined(separator: "\n\n")
    }

    /// Page numbers an answer cites, such as "(p. 3)", "[p. 4, 7]" or "pages 2 and 5", in order of first mention.
    static func citedPages(in answer: String, pageCount: Int) -> [Int] {
        guard let pattern = try? NSRegularExpression(pattern: #"\b(?:pp?\.|pages?)\s*(\d+(?:\s*(?:,|and|&|-|–)\s*(?:pp?\.\s*)?\d+)*)"#, options: .caseInsensitive) else { return [] }
        var pages: [Int] = []
        let text = answer as NSString
        for match in pattern.matches(in: answer, range: NSRange(location: 0, length: text.length)) {
            let numbers = text.substring(with: match.range(at: 1)).split { !$0.isNumber }.compactMap { Int($0) }
            for page in numbers where (1...max(pageCount, 1)).contains(page) && !pages.contains(page) { pages.append(page) }
        }
        return pages
    }
}
