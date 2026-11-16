import Testing
@testable import TextTools

struct WordCountTests {
    @Test func emptyText() {
        #expect(TextStatistics("") == TextStatistics(""))
        #expect(TextStatistics("").words == 0)
        #expect(TextStatistics("").report.contains("Words: 0"))
    }

    @Test func basicCounts() {
        let stats = TextStatistics("Hello world. It's a test, e.g. this one.\n\nSecond paragraph here.")
        #expect(stats.words == 11)
        #expect(stats.sentences == 3)
        #expect(stats.paragraphs == 2)
        #expect(stats.lines == 3)
        #expect(stats.characters == 64)
        #expect(stats.charactersWithoutSpaces == 64 - 9 - 2)
    }

    @Test func charactersAsSeen() {
        let stats = TextStatistics("café 👍🏽")
        #expect(stats.characters == 6)
        #expect(stats.bytes == "café 👍🏽".utf8.count)
        #expect(stats.words == 1)
    }

    @Test func contractionsCountOnce() {
        #expect(TextStatistics("don't can't won't").words == 3)
    }

    @Test func abbreviationsCountOnce() {
        #expect(Tokenizer.words("Use e.g. this in the U.S. now") == ["Use", "e.g", "this", "in", "the", "U.S", "now"])
        #expect(Tokenizer.words("End. Start") == ["End", "Start"])
    }

    @Test func chineseIsSegmented() {
        #expect(TextStatistics("我喜欢学习中文").words > 1)
    }

    @Test func topWordsSkipFiller() {
        let stats = TextStatistics("The cat and the cat and the dog. Cats like dogs.")
        #expect(stats.topWords.first == WordFrequency(word: "cat", count: 2))
        #expect(!stats.topWords.contains { $0.word == "the" || $0.word == "and" })
    }

    @Test func readingAndSpeakingTime() {
        let text = Array(repeating: "word", count: 476).joined(separator: " ")
        let stats = TextStatistics(text)
        #expect(stats.readingSeconds == 120)
        #expect(stats.speakingSeconds == 190)
        #expect(stats.uniqueWords == 1)
        #expect(stats.averageWordLength == 4)
    }

    @Test func durationFormatting() {
        #expect(TextStatistics.formatDuration(45) == "45 sec")
        #expect(TextStatistics.formatDuration(120) == "2 min")
        #expect(TextStatistics.formatDuration(200) == "3 min 20 sec")
        #expect(TextStatistics.formatDuration(3900) == "1 hr 5 min")
    }
}

struct ChunkerTests {
    @Test func keepsShortTextWhole() {
        #expect(TextChunker.split("One.\nTwo.", maxCharacters: 100) == ["One.\nTwo."])
    }

    @Test func breaksAtParagraphsThenSentences() {
        let text = "First sentence here. Second sentence here.\nAnother paragraph."
        let chunks = TextChunker.split(text, maxCharacters: 25)
        #expect(chunks.allSatisfy { $0.count <= 25 })
        #expect(chunks.first == "First sentence here.")
        #expect(chunks.joined(separator: " ").contains("Another paragraph."))
    }

    @Test func breaksLongSentencesAtSpaces() {
        let text = Array(repeating: "abcd", count: 20).joined(separator: " ")
        let chunks = TextChunker.split(text, maxCharacters: 12)
        #expect(chunks.allSatisfy { $0.count <= 12 })
        #expect(chunks.joined(separator: " ") == text)
    }

    @Test func cutsWordsLongerThanLimit() {
        let chunks = TextChunker.split(String(repeating: "x", count: 25), maxCharacters: 10)
        #expect(chunks == ["xxxxxxxxxx", "xxxxxxxxxx", "xxxxx"])
    }

    @Test func emptyText() {
        #expect(TextChunker.split("  \n ", maxCharacters: 10).isEmpty)
    }
}

struct SummarizerTests {
    static let text = """
    Solar panels turn sunlight into electricity for homes. Many homes now use solar panels on their roofs. \
    The weather was nice yesterday. Solar electricity lowers the bills of homes that use panels. \
    My cousin likes tea. Panels last for decades, so solar homes save money for years.
    """

    @Test func picksTopicalSentencesInOrder() {
        let sentences = ExtractiveSummarizer.keySentences(Self.text, count: 3)
        #expect(sentences.count == 3)
        #expect(!sentences.contains("My cousin likes tea."))
        #expect(!sentences.contains("The weather was nice yesterday."))
        let positions = sentences.compactMap { Self.text.range(of: $0)?.lowerBound }
        #expect(positions == positions.sorted())
    }

    @Test func styles() {
        let points = ExtractiveSummarizer.summarize(Self.text, length: .short, style: .keyPoints)
        #expect(points.split(separator: "\n").count == 3)
        #expect(points.split(separator: "\n").allSatisfy { $0.hasPrefix("• ") })
        let tldr = ExtractiveSummarizer.summarize(Self.text, length: .detailed, style: .tldr)
        #expect(Tokenizer.sentences(tldr).count == 1)
        #expect(!ExtractiveSummarizer.summarize(Self.text, length: .medium, style: .paragraph).contains("\n"))
    }

    @Test func shortSentencesScoreZero() {
        #expect(ExtractiveSummarizer.score("Solar wins. Solar panels power many homes today.").first?.score == 0)
    }

    @Test func lengthsGrow() {
        #expect(SummaryLength.short.sentenceCount < SummaryLength.medium.sentenceCount)
        #expect(SummaryLength.medium.sentenceCount < SummaryLength.detailed.sentenceCount)
        #expect(ModelSummarizer.instructions(length: .short, style: .keyPoints).contains("3 short bullet points"))
    }
}
