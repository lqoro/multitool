import Foundation
import Testing
@testable import DevTools

struct UnicodeTests {
    private func problems(_ text: String) -> [UnicodeEntry.Problem] { UnicodeLogic.inspect(text).entries.compactMap(\.problem) }

    @Test func plainAsciiHasNoProblems() {
        let result = UnicodeLogic.inspect("Hello, world!\n\tTabs and newlines are fine.\r\n")
        #expect(result.entries.allSatisfy { $0.problem == nil })
        #expect(!result.truncated)
    }
    @Test func detectsZeroWidthCharacters() {
        #expect(problems("a\u{200B}b\u{FEFF}c\u{200C}\u{2060}\u{00AD}") == [.zeroWidth, .zeroWidth, .zeroWidth, .zeroWidth, .zeroWidth])
    }
    @Test func detectsBidiControls() {
        #expect(problems("\u{202E}abc\u{202C}\u{2066}").count == 3)
    }
    @Test func detectsOddSpaces() {
        #expect(problems("a\u{00A0}b\u{2003}c\u{3000}d\u{202F}") == [.oddSpace, .oddSpace, .oddSpace, .oddSpace])
        #expect(problems("a b").isEmpty)
    }
    @Test func detectsLineAndParagraphSeparators() {
        #expect(problems("a\u{2028}b\u{2029}c") == [.oddSpace, .oddSpace])
    }
    @Test func detectsControlCharactersButNotWhitespaceControls() {
        #expect(problems("a\u{0000}b\u{0007}c\u{007F}") == [.control, .control, .control])
        #expect(problems("a\tb\nc\rd").isEmpty)
    }
    @Test func detectsLookalikes() {
        let list = problems("p\u{0430}ypal")
        #expect(list == [.lookalike(imitates: "a")])
        #expect(problems("\u{041E}K") == [.lookalike(imitates: "O")])
        #expect(problems("\u{03BF}") == [.lookalike(imitates: "o")])
        #expect(UnicodeEntry.Problem.lookalike(imitates: "a").label.contains("a"))
    }
    @Test func genuineCyrillicWordsStillFlagTheirLookalikeLetters() {
        // Flagging is per character; the user decides. "ро" in "Москва" imitates p and o.
        #expect(!problems("рос").isEmpty)
    }
    @Test func emojiJoinerSequencesAreNotFlagged() {
        #expect(problems("👨\u{200D}👩\u{200D}👧").isEmpty)
        #expect(problems("❤️\u{200D}🔥").isEmpty)
    }
    @Test func joinerAfterLetterIsStillFlagged() {
        #expect(problems("a\u{200D}b") == [.zeroWidth])
    }
    @Test func entryRangesAreUTF16AndLineUp() {
        let text = "a😀\u{200B}b"
        let entries = UnicodeLogic.inspect(text).entries
        #expect(entries.map(\.range) == [NSRange(location: 0, length: 1), NSRange(location: 1, length: 2), NSRange(location: 3, length: 1), NSRange(location: 4, length: 1)])
        #expect((text as NSString).substring(with: entries[2].range) == "\u{200B}")
    }
    @Test func codePointFormatting() {
        #expect(UnicodeLogic.codePoint("A") == "U+0041")
        #expect(UnicodeLogic.codePoint("😀") == "U+01F600")
        #expect(UnicodeLogic.codePoint("\u{200B}") == "U+200B")
    }
    @Test func namesAndCategories() {
        #expect(UnicodeLogic.name("A") == "LATIN CAPITAL LETTER A")
        #expect(UnicodeLogic.name("\u{200B}") == "ZERO WIDTH SPACE")
        #expect(UnicodeLogic.categoryName(.uppercaseLetter) == "Letter, uppercase (Lu)")
        #expect(UnicodeLogic.categoryName(.format) == "Other, format (Cf)")
        let entry = UnicodeLogic.inspect("é").entries[0]
        #expect(entry.category == "Letter, lowercase (Ll)")
    }
    @Test func controlCharactersGetAliasNames() {
        #expect(UnicodeLogic.name("\u{0007}") == "BELL")
        #expect(UnicodeLogic.name("\n") == "LINE FEED")
        #expect(UnicodeLogic.name("\u{0000}") == "NULL")
        #expect(UnicodeLogic.name("\u{7F}") == "DELETE")
        #expect(UnicodeLogic.name("\u{85}") == "CONTROL U+0085")
    }
    @Test func utf8ByteStrings() {
        #expect(UnicodeLogic.utf8Bytes("A") == "41")
        #expect(UnicodeLogic.utf8Bytes("é") == "C3 A9")
        #expect(UnicodeLogic.utf8Bytes("€") == "E2 82 AC")
        #expect(UnicodeLogic.utf8Bytes("😀") == "F0 9F 98 80")
    }
    @Test func displayGivesVisibleStandIns() {
        #expect(UnicodeLogic.display("A") == "A")
        #expect(UnicodeLogic.display(" ") == "␠")
        #expect(UnicodeLogic.display("\t") == "⇥")
        #expect(UnicodeLogic.display("\n") == "⏎")
        #expect(UnicodeLogic.display("\u{0000}") == "␀")
        #expect(UnicodeLogic.display("\u{7F}") == "␡")
        #expect(UnicodeLogic.display("\u{200B}") == "·")
        #expect(UnicodeLogic.display("\u{00A0}") == "·")
    }
    @Test func inspectCapsEntries() {
        let result = UnicodeLogic.inspect(String(repeating: "a", count: UnicodeLogic.maxEntries + 10))
        #expect(result.entries.count == UnicodeLogic.maxEntries)
        #expect(result.truncated)
        #expect(!UnicodeLogic.inspect(String(repeating: "a", count: UnicodeLogic.maxEntries)).truncated)
    }
    @Test func emptyTextHasNoEntries() {
        let result = UnicodeLogic.inspect("")
        #expect(result.entries.isEmpty && !result.truncated)
    }
    @Test func entryIDsAreSequential() {
        #expect(UnicodeLogic.inspect("abc").entries.map(\.id) == [0, 1, 2])
    }
    @Test func cleanUpHiddenRemovesInvisibleAndNormalisesSpaces() {
        #expect(UnicodeLogic.cleanUp("a\u{200B}b\u{FEFF}c\u{0007}d\u{00A0}e\u{2003}f", mode: .hidden) == "abcd e f")
        #expect(UnicodeLogic.cleanUp("tab\tnew\nline", mode: .hidden) == "tab\tnew\nline")
    }
    @Test func cleanUpHiddenLeavesLookalikes() {
        #expect(UnicodeLogic.cleanUp("p\u{0430}y", mode: .hidden) == "p\u{0430}y")
    }
    @Test func cleanUpCanFixLookalikes() {
        #expect(UnicodeLogic.cleanUp("p\u{0430}y\u{200B}pal", mode: .hiddenAndLookalikes) == "paypal")
        #expect(UnicodeLogic.cleanUp("\u{041E}\u{041A}", mode: .hiddenAndLookalikes) == "OK")
    }
    @Test func cleanUpKeepsEmojiSequencesIntact() {
        let family = "👨\u{200D}👩\u{200D}👧"
        #expect(UnicodeLogic.cleanUp(family, mode: .hiddenAndLookalikes) == family)
    }
    @Test func cleanUpIsIdempotentAndLeavesNoProblems() {
        let dirty = "a\u{200B}\u{00A0}\u{0430}\u{202E}z"
        let once = UnicodeLogic.cleanUp(dirty, mode: .hiddenAndLookalikes)
        #expect(UnicodeLogic.cleanUp(once, mode: .hiddenAndLookalikes) == once)
        #expect(UnicodeLogic.inspect(once).entries.allSatisfy { $0.problem == nil })
    }
    @Test func lookalikeTableMapsOnlyToAsciiAndNeverToItself() {
        for (code, latin) in UnicodeLogic.lookalikes {
            #expect(latin.unicodeScalars.allSatisfy { $0.isASCII }, "U+\(String(code, radix: 16)) should map to ASCII")
            #expect(code > 0x7F)
        }
    }
}
