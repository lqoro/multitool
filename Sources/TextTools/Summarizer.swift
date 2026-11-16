import Foundation
import KitCore

enum SummaryLength: String, CaseIterable, Identifiable {
    case short = "Short", medium = "Medium", detailed = "Detailed"
    var id: String { rawValue }

    /// Sentences (or bullet points) the summary aims for.
    var sentenceCount: Int {
        switch self {
        case .short: 3
        case .medium: 6
        case .detailed: 10
        }
    }
}

enum SummaryStyle: String, CaseIterable, Identifiable {
    case paragraph = "Paragraph", keyPoints = "Key Points", tldr = "TL;DR"
    var id: String { rawValue }
}

/// Summary without a language model: scores each sentence by how many of the text's frequent
/// content words it carries and keeps the best ones in their original order.
enum ExtractiveSummarizer {
    static let minimumSentenceWords = 4

    struct ScoredSentence: Equatable {
        var index: Int
        var text: String
        var score: Double
    }

    static func score(_ text: String) -> [ScoredSentence] {
        let sentences = Tokenizer.sentences(text)
        let contentWords = sentences.map { sentence in
            Tokenizer.words(sentence).map(Tokenizer.normalized).filter { $0.count > 1 && !StopWords.english.contains($0) }
        }
        var frequency: [String: Int] = [:]
        for word in contentWords.joined() { frequency[word, default: 0] += 1 }
        return sentences.enumerated().map { index, sentence in
            let words = contentWords[index]
            guard !words.isEmpty else { return ScoredSentence(index: index, text: sentence, score: 0) }
            let total = Set(words).reduce(0) { $0 + (frequency[$1] ?? 0) }
            let isTooShort = Tokenizer.words(sentence).count < minimumSentenceWords
            return ScoredSentence(index: index, text: sentence, score: isTooShort ? 0 : Double(total) / Double(words.count).squareRoot())
        }
    }

    /// The `count` best sentences, in reading order.
    static func keySentences(_ text: String, count: Int) -> [String] {
        let scored = score(text)
        let best = scored.sorted { ($0.score, $1.index) > ($1.score, $0.index) }.prefix(max(count, 1))
        return best.sorted { $0.index < $1.index }.map(\.text)
    }

    static func summarize(_ text: String, length: SummaryLength, style: SummaryStyle) -> String {
        switch style {
        case .paragraph: keySentences(text, count: length.sentenceCount).joined(separator: " ")
        case .keyPoints: keySentences(text, count: length.sentenceCount).map { "• " + $0 }.joined(separator: "\n")
        case .tldr: keySentences(text, count: 1).joined()
        }
    }
}

/// Summary with the on-device language model. Long text is summarised in parts, then the parts
/// are summarised together, because the model only takes in a few thousand words at a time.
enum ModelSummarizer {
    static let chunkCharacters = 7000
    static let maximumRounds = 3

    static func instructions(length: SummaryLength, style: SummaryStyle) -> String {
        let shape: String
        switch style {
        case .paragraph: shape = "Write one paragraph of about \(length.sentenceCount) sentences."
        case .keyPoints: shape = "Write \(length.sentenceCount) short bullet points, each on its own line starting with \"• \"."
        case .tldr: shape = "Write a single sentence that gives the gist."
        }
        return "You summarise text. \(shape) Use only what the text says. Write in the language of the text. Reply with the summary only."
    }

    static let partInstructions = "You summarise one part of a longer text. Write a dense paragraph that keeps the facts, names, numbers and dates. Use only what the text says. Write in the language of the text. Reply with the summary only."

    static func summarize(_ text: String, length: SummaryLength, style: SummaryStyle, progress: @escaping (String) -> Void) async throws -> String {
        var working = text
        for _ in 0..<maximumRounds where working.count > chunkCharacters {
            let chunks = TextChunker.split(working, maxCharacters: chunkCharacters)
            var parts: [String] = []
            for (offset, chunk) in chunks.enumerated() {
                try Task.checkCancellation()
                progress("Reading part \(offset + 1) of \(chunks.count)…")
                parts.append(try await OnDeviceModel.respond(instructions: partInstructions, prompt: chunk))
            }
            working = parts.joined(separator: "\n\n")
        }
        guard working.count <= chunkCharacters else { throw ToolError("This text is too long to summarise on device.") }
        progress("Writing the summary…")
        return try await OnDeviceModel.respond(instructions: instructions(length: length, style: style), prompt: working)
    }
}
