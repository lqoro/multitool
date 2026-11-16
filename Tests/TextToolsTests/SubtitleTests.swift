import Testing
@testable import TextTools

struct TimestampTests {
    @Test func srtFormat() {
        #expect(Timestamp.srt(0) == "00:00:00,000")
        #expect(Timestamp.srt(62.345) == "00:01:02,345")
        #expect(Timestamp.srt(3723.5) == "01:02:03,500")
        #expect(Timestamp.srt(-4) == "00:00:00,000")
        #expect(Timestamp.srt(1.9996) == "00:00:02,000")
    }

    @Test func clockFormat() {
        #expect(Timestamp.clock(5) == "0:05")
        #expect(Timestamp.clock(62.9) == "1:02")
        #expect(Timestamp.clock(3723) == "1:02:03")
    }

    @Test func parsing() {
        #expect(Timestamp.parse("00:01:02,345") == 62.345)
        #expect(Timestamp.parse("00:01:02.345") == 62.345)
        #expect(Timestamp.parse("01:02.5") == 62.5)
        #expect(Timestamp.parse(" 7 ") == 7)
        #expect(Timestamp.parse("aa:01") == nil)
        #expect(Timestamp.parse("1:2:3:4") == nil)
        #expect(Timestamp.parse("-1") == nil)
    }
}

struct TranscriptTests {
    private func word(_ text: String, _ start: Double, _ end: Double) -> TimedWord { TimedWord(text: text, start: start, end: end) }

    @Test func groupsAtSentenceEnds() {
        let words = [word("Hello", 0, 0.2), word(" there.", 0.2, 0.6), word(" This", 0.7, 1), word(" works.", 1, 1.5)]
        let segments = Transcript.group(words)
        #expect(segments == [TranscriptSegment(start: 0, end: 0.6, text: "Hello there."), TranscriptSegment(start: 0.7, end: 1.5, text: "This works.")])
    }

    @Test func groupsAtLongPauses() {
        let segments = Transcript.group([word("one", 0, 0.5), word(" two", 2, 2.5)])
        #expect(segments.map(\.text) == ["one", "two"])
    }

    @Test func groupsAtLengthLimit() {
        let words = (0..<30).map { word(" word", Double($0) * 0.3, Double($0) * 0.3 + 0.25) }
        let segments = Transcript.group(words, maxCharacters: 20)
        #expect(segments.count > 1)
        #expect(segments.allSatisfy { $0.text.count <= 20 })
        #expect(segments.first?.start == 0)
    }

    @Test func keepsWordPiecesTogether() {
        // A piece without a leading space continues the previous word, even at the length limit.
        let segments = Transcript.group([word("abcdefghij", 0, 1), word("klm", 1, 1.2)], maxCharacters: 10)
        #expect(segments.map(\.text) == ["abcdefghijklm"])
    }

    @Test func dropsEmptySegments() {
        #expect(Transcript.group([word("   ", 0, 1)]).isEmpty)
        #expect(Transcript.group([]).isEmpty)
    }

    @Test func exportFormats() {
        let segments = [TranscriptSegment(start: 0, end: 1.5, text: "Hi."), TranscriptSegment(start: 65, end: 66, text: "Bye.")]
        #expect(TranscriptFormat.plain.render(segments) == "Hi. Bye.")
        #expect(TranscriptFormat.timestamped.render(segments) == "[0:00] Hi.\n[1:05] Bye.")
        #expect(TranscriptFormat.srt.render(segments) == "1\n00:00:00,000 --> 00:00:01,500\nHi.\n\n2\n00:01:05,000 --> 00:01:06,000\nBye.\n")
        #expect(TranscriptFormat.srt.fileExtension == "srt")
        #expect(TranscriptFormat.timestamped.fileExtension == "txt")
    }

    @Test func recognizerSegmentsGetSpacing() {
        let words = SpeechEngine.words(from: [("Hello", 0, 0.3), ("world", 0.4, 0.3), (",", 0.7, 0), ("again", 0.8, 0.2)])
        #expect(words.map(\.text).joined() == "Hello world, again")
        #expect(words[1].end == 0.7)
    }

    @Test func analyzerResultsAreJoinedWithSpace() {
        let previous = [TimedWord(text: "Hello.", start: 0, end: 1)]
        let next = [TimedWord(text: "Next", start: 1, end: 2), TimedWord(text: " one", start: 2, end: 3)]
        #expect(SpeechEngine.joinResult(next, after: previous).map(\.text) == [" Next", " one"])
        #expect(SpeechEngine.joinResult(next, after: []).map(\.text) == ["Next", " one"])
    }
}

struct SRTTests {
    static let sample = """
    1
    00:00:01,000 --> 00:00:02,500
    Hello <i>there</i>,
    friend.

    2
    00:00:03,000 --> 00:00:04,000
    {\\an8}Second line

    """

    @Test func parsesCues() {
        let cues = SRT.parse(Self.sample)
        #expect(cues.count == 2)
        #expect(cues[0] == SubtitleCue(index: 1, start: 1, end: 2.5, text: "Hello <i>there</i>,\nfriend."))
        #expect(cues[1].start == 3)
    }

    @Test func parsesWebVTT() {
        let vtt = "WEBVTT\n\nNOTE a note\n\nintro\n00:01.000 --> 00:02.000 align:start\nHi\n"
        let cues = SRT.parse(vtt)
        #expect(cues == [SubtitleCue(index: nil, start: 1, end: 2, text: "Hi")])
    }

    @Test func formatRenumbersAndFixesEnds() {
        let text = SRT.format([SubtitleCue(index: 9, start: 5, end: 2, text: "A")])
        #expect(text == "1\n00:00:05,000 --> 00:00:05,000\nA\n")
    }

    @Test func spokenTextStripsTags() {
        #expect(SRT.spokenText(Self.sample) == "Hello there, friend.\nSecond line")
    }

    @Test func roundTripKeepsEverythingButWords() {
        let layout = SubtitleText.layout(Self.sample)
        let units = SubtitleText.units(in: layout)
        #expect(units == ["Hello", "there", ",", "friend.", "Second line"].filter { $0.contains(where: \.isLetter) })
        let result = SubtitleText.applying(units.map { $0.uppercased() }, to: layout).text
        #expect(result.contains("00:00:01,000 --> 00:00:02,500"))
        #expect(result.contains("HELLO <i>THERE</i>,"))
        #expect(result.contains("{\\an8}SECOND LINE"))
        #expect(result.hasPrefix("1\n"))
    }

    @Test func plainCueIsRewrappedToItsLineCount() {
        let block = ["one two", "three four"]
        #expect(SubtitleText.units(for: block) == ["one two three four"])
        #expect(SubtitleText.rebuild(block: block, translations: ["uno dos tres cuatro cinco"]) == ["uno dos tres", "cuatro cinco"])
        #expect(SubtitleText.rewrap("single", lineCount: 2) == ["single"])
    }

    @Test func keepsCRLFAndBOM() {
        let text = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,000\r\nHi\r\n"
        let layout = SubtitleText.layout(text)
        #expect(layout.hasBOM && layout.lineEnding == "\r\n")
        #expect(SubtitleText.applying(["Salut"], to: layout).text == "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,000\r\nSalut\r\n")
    }

    @Test func tokenizesTags() {
        #expect(SubtitleText.tokens("<b>Hi</b> you") == [.tag("<b>"), .text("Hi"), .tag("</b>"), .text(" you")])
        #expect(SubtitleText.tokens("a < b") == [.text("a < b")])
    }
}
