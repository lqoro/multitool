import Testing
@testable import DevTools

struct LoremTests {
    private func make(_ unit: LoremUnit, _ count: Int, _ format: LoremFormat = .plain, classic: Bool = true, seed: UInt64 = 1) -> String {
        var generator = SeededGenerator(seed: seed)
        return LoremLogic.generate(unit: unit, count: count, format: format, startWithClassic: classic, using: &generator)
    }
    private func wordCount(_ text: String) -> Int { text.split { $0.isWhitespace }.count }

    @Test func wordsAreExactCount() {
        for n in [1, 2, 5, 9, 10, 57, 500] { #expect(wordCount(make(.words, n)) == n, "\(n) words") }
    }
    @Test func classicStartAppliesToEveryUnit() {
        #expect(make(.words, 5) == "Lorem ipsum dolor sit amet.")
        #expect(make(.sentences, 2).hasPrefix("Lorem ipsum dolor sit amet, consectetur adipiscing elit."))
        #expect(make(.paragraphs, 2).hasPrefix("Lorem ipsum dolor sit amet, consectetur adipiscing elit."))
    }
    @Test func classicStartCanBeTurnedOff() {
        // With a seeded generator the first words are random, so just check the classic opener is not forced.
        let texts = (1...20).map { make(.sentences, 1, classic: false, seed: UInt64($0)) }
        #expect(texts.contains { !$0.hasPrefix("Lorem ipsum dolor sit amet, consectetur adipiscing elit.") })
    }
    @Test func sentencesEndWithPeriodAndStartCapitalised() {
        let text = make(.sentences, 6, classic: false)
        #expect(text.hasSuffix("."))
        let sentences = text.components(separatedBy: ". ").filter { !$0.isEmpty }
        #expect(sentences.count == 6)
        #expect(sentences.allSatisfy { $0.first?.isUppercase == true })
    }
    @Test func paragraphsAreSeparatedByBlankLines() {
        let text = make(.paragraphs, 4)
        #expect(text.components(separatedBy: "\n\n").count == 4)
        #expect(!text.contains("<p>"))
    }
    @Test func htmlWrapsEachParagraph() {
        let text = make(.paragraphs, 3, .html)
        let lines = text.split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines.allSatisfy { $0.hasPrefix("<p>") && $0.hasSuffix("</p>") })
    }
    @Test func htmlWrapsWordsAndSentencesInOneParagraph() {
        #expect(make(.words, 3, .html).hasPrefix("<p>Lorem ipsum dolor"))
        #expect(make(.words, 3, .html).hasSuffix(".</p>"))
        #expect(make(.sentences, 3, .html).components(separatedBy: "<p>").count == 2)
    }
    @Test func markdownMatchesPlain() {
        #expect(make(.paragraphs, 3, .markdown) == make(.paragraphs, 3, .plain))
    }
    @Test func countIsClamped() {
        #expect(wordCount(make(.words, 0)) == 1)
        #expect(wordCount(make(.words, -5)) == 1)
        #expect(make(.paragraphs, 99_999).components(separatedBy: "\n\n").count == LoremLogic.maxCount)
        #expect(wordCount(make(.words, 999_999)) == 20 * LoremLogic.maxCount)
    }
    @Test func sameSeedGivesSameText() {
        #expect(make(.paragraphs, 3, seed: 5) == make(.paragraphs, 3, seed: 5))
        #expect(make(.paragraphs, 3, seed: 5) != make(.paragraphs, 3, seed: 6))
    }
    @Test func onlyVocabularyWordsAppear() {
        let vocabulary = Set(LoremLogic.vocabulary)
        let words = make(.paragraphs, 5, classic: false).lowercased()
            .split { !$0.isLetter }.map(String.init)
        #expect(words.allSatisfy { vocabulary.contains($0) })
    }
    @Test func wordsHelperHonoursClassicPrefix() {
        var generator = SeededGenerator(seed: 3)
        let words = LoremLogic.words(10, classic: true, using: &generator)
        #expect(Array(words.prefix(5)) == ["lorem", "ipsum", "dolor", "sit", "amet"])
        #expect(words.count == 10)
        var again = SeededGenerator(seed: 3)
        #expect(LoremLogic.words(3, classic: true, using: &again) == ["lorem", "ipsum", "dolor"])
    }
    @Test func convenienceOverloadProducesText() {
        let text = LoremLogic.generate(unit: .sentences, count: 2, format: .plain, startWithClassic: true)
        #expect(text.hasPrefix("Lorem ipsum"))
    }
}
