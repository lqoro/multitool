import Foundation
import NaturalLanguage

enum Tokenizer {
    private static func tokens(_ text: String, unit: NLTokenUnit) -> [String] {
        let tokenizer = NLTokenizer(unit: unit)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
    }

    /// Words as Apple's language tools see them: contractions stay whole, CJK text is segmented.
    /// Pieces joined by a bare period ("e.g", "U.S") are one abbreviation, not two words.
    static func words(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var ranges: [Range<String.Index>] = []
        for range in tokenizer.tokens(for: text.startIndex..<text.endIndex) {
            if let last = ranges.last, text[last.upperBound..<range.lowerBound] == "." {
                ranges[ranges.count - 1] = last.lowerBound..<range.upperBound
            } else {
                ranges.append(range)
            }
        }
        return ranges.map { String(text[$0]) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    static func sentences(_ text: String) -> [String] {
        tokens(text, unit: .sentence).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// Lowercased, with typographic apostrophes straightened, for counting and matching.
    static func normalized(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }
}

enum StopWords {
    /// Common English filler words, left out of "most used" lists and of relevance scoring.
    static let english: Set<String> = Set("""
    a about above after again against all also am an and any are aren't as at be because been before being below \
    between both but by can can't cannot could couldn't did didn't do does doesn't doing don't down during each \
    few for from further had hadn't has hasn't have haven't having he he'd he'll he's her here here's hers herself \
    him himself his how how's i i'd i'll i'm i've if in into is isn't it it's its itself just let's me more most \
    mustn't my myself no nor not of off on once only or other ought our ours ourselves out over own same shan't \
    she she'd she'll she's should shouldn't so some such than that that's the their theirs them themselves then \
    there there's these they they'd they'll they're they've this those through to too under until up very was \
    wasn't we we'd we'll we're we've were weren't what what's when when's where where's which while who who's \
    whom why why's will with won't would wouldn't you you'd you'll you're you've your yours yourself yourselves
    """.split(separator: " ").map(String.init))

    static func contains(_ word: String) -> Bool { english.contains(Tokenizer.normalized(word)) }
}

struct WordFrequency: Equatable {
    var word: String
    var count: Int
}

struct TextStatistics: Equatable {
    static let readingWordsPerMinute = 238.0
    static let speakingWordsPerMinute = 150.0
    static let topWordLimit = 10

    var words = 0
    var characters = 0
    var charactersWithoutSpaces = 0
    var sentences = 0
    var paragraphs = 0
    var lines = 0
    var uniqueWords = 0
    var averageWordLength = 0.0
    var bytes = 0
    var readingSeconds = 0
    var speakingSeconds = 0
    var topWords: [WordFrequency] = []

    init(_ text: String) {
        guard !text.isEmpty else { return }
        let wordList = Tokenizer.words(text)
        let allLines = text.components(separatedBy: .newlines)
        words = wordList.count
        characters = text.count
        charactersWithoutSpaces = text.filter { !$0.isWhitespace }.count
        sentences = Tokenizer.sentences(text).count
        lines = allLines.count
        paragraphs = allLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        bytes = text.utf8.count
        readingSeconds = Self.seconds(words: words, perMinute: Self.readingWordsPerMinute)
        speakingSeconds = Self.seconds(words: words, perMinute: Self.speakingWordsPerMinute)

        var counts: [String: Int] = [:]
        for word in wordList { counts[Tokenizer.normalized(word), default: 0] += 1 }
        uniqueWords = counts.count
        averageWordLength = words == 0 ? 0 : Double(wordList.reduce(0) { $0 + $1.count }) / Double(words)
        topWords = counts
            .filter { $0.key.count > 1 && $0.key.contains(where: \.isLetter) && !StopWords.english.contains($0.key) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(Self.topWordLimit)
            .map { WordFrequency(word: $0.key, count: $0.value) }
    }

    static func seconds(words: Int, perMinute: Double) -> Int {
        Int((Double(words) / perMinute * 60).rounded())
    }

    /// "45 sec", "3 min 20 sec", "1 hr 5 min".
    static func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) sec" }
        if seconds < 3600 { return seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds / 60) min \(seconds % 60) sec" }
        return "\(seconds / 3600) hr \(seconds / 60 % 60) min"
    }

    /// The counts as plain text, for the clipboard.
    var report: String {
        var rows = [
            "Words: \(words)",
            "Characters: \(characters)",
            "Characters (no spaces): \(charactersWithoutSpaces)",
            "Sentences: \(sentences)",
            "Paragraphs: \(paragraphs)",
            "Lines: \(lines)",
            "Unique words: \(uniqueWords)",
            "Average word length: \(String(format: "%.1f", averageWordLength))",
            "Size: \(bytes) bytes",
            "Reading time: \(Self.formatDuration(readingSeconds))",
            "Speaking time: \(Self.formatDuration(speakingSeconds))",
        ]
        if !topWords.isEmpty { rows.append("Most used: " + topWords.map { "\($0.word) (\($0.count))" }.joined(separator: ", ")) }
        return rows.joined(separator: "\n")
    }
}

enum TextChunker {
    /// Splits text into pieces of at most `maxCharacters`, breaking at paragraphs first, then at
    /// sentences, and only inside a sentence when one alone is too long.
    static func split(_ text: String, maxCharacters: Int) -> [String] {
        precondition(maxCharacters > 0)
        var chunks: [String] = []
        var current = ""
        func push(_ piece: String, separator: String) {
            if current.isEmpty {
                current = piece
            } else if current.count + separator.count + piece.count <= maxCharacters {
                current += separator + piece
            } else {
                chunks.append(current)
                current = piece
            }
        }
        for paragraph in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) where !paragraph.isEmpty {
            if paragraph.count <= maxCharacters {
                push(paragraph, separator: "\n")
                continue
            }
            for sentence in Tokenizer.sentences(paragraph) {
                var rest = Substring(sentence)
                while rest.count > maxCharacters {
                    let head = rest.prefix(maxCharacters)
                    let cut = head.lastIndex(where: \.isWhitespace).map { $0 > head.startIndex ? $0 : head.endIndex } ?? head.endIndex
                    push(rest[..<cut].trimmingCharacters(in: .whitespaces), separator: " ")
                    rest = rest[cut...].drop(while: \.isWhitespace)
                }
                if !rest.isEmpty { push(String(rest), separator: " ") }
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
