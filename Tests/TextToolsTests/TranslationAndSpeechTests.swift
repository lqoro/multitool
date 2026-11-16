import AppKit
import Foundation
import Testing
@testable import TextTools

struct PlainTranslationTests {
    @Test func keepsLayout() {
        let text = "Title\n\n  - first item\n  - second\n42\n"
        let lines = PlainTranslation.lines(text)
        let units = PlainTranslation.units(lines)
        #expect(units == ["Title", "- first item", "- second"])
        let rebuilt = PlainTranslation.rebuild(lines, translations: units.map { $0.uppercased() })
        #expect(rebuilt == "TITLE\n\n  - FIRST ITEM\n  - SECOND\n42\n")
    }

    @Test func missingTranslationsKeepOriginal() {
        let lines = PlainTranslation.lines("a\nb")
        #expect(PlainTranslation.rebuild(lines, translations: ["x"]) == "x\nb")
    }
}

struct RichTranslationTests {
    private let bold = [NSAttributedString.Key.font: NSFont.boldSystemFont(ofSize: 12)]
    private let plain = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 12)]

    @Test func uniformParagraphIsOnePiece() {
        let document = NSAttributedString(string: "Hello world.\n\n  Second one.  \n", attributes: plain)
        let pieces = RichTranslation.pieces(in: document)
        #expect(pieces.map(\.text) == ["Hello world.", "Second one."])
        let result = RichTranslation.applying(["Bonjour le monde.", "Deuxième."], to: pieces, in: document)
        #expect(result.string == "Bonjour le monde.\n\n  Deuxième.  \n")
    }

    @Test func mixedParagraphKeepsStyles() {
        let document = NSMutableAttributedString(string: "Read ", attributes: plain)
        document.append(NSAttributedString(string: "this", attributes: bold))
        document.append(NSAttributedString(string: " now.", attributes: plain))
        let pieces = RichTranslation.pieces(in: document)
        #expect(pieces.map(\.text) == ["Read", "this", "now."])
        let result = RichTranslation.applying(["Lis", "ceci", "maintenant."], to: pieces, in: document)
        #expect(result.string == "Lis ceci maintenant.")
        let boldRange = (result.string as NSString).range(of: "ceci")
        let font = result.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont
        #expect(font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        let plainFont = result.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(plainFont?.fontDescriptor.symbolicTraits.contains(.bold) == false)
    }

    @Test func skipsPiecesWithoutLetters() {
        let document = NSAttributedString(string: "• \n123\n", attributes: plain)
        #expect(RichTranslation.pieces(in: document).isEmpty)
    }

    @Test func handlesEmoji() {
        let document = NSAttributedString(string: "👍 good", attributes: plain)
        let pieces = RichTranslation.pieces(in: document)
        #expect(RichTranslation.applying(["👍 bien"], to: pieces, in: document).string == "👍 bien")
    }
}

struct SpeechPlanTests {
    @Test func wholeTextOrParagraphs() {
        let text = "First line.\n\nSecond line.\n"
        #expect(SpeechPlan.chunks(text, byParagraph: false).count == 1)
        let chunks = SpeechPlan.chunks(text, byParagraph: true)
        #expect(chunks.map(\.text) == ["First line.", "Second line."])
        #expect((text as NSString).substring(with: chunks[1].range) == "Second line.")
        #expect(SpeechPlan.chunks("  \n", byParagraph: false).isEmpty)
    }

    @Test func detectsLanguage() {
        #expect(SpeechPlan.detectLanguage("Bonjour, je voudrais un café et un croissant s'il vous plaît.") == "fr")
        #expect(SpeechPlan.detectLanguage("The quick brown fox jumps over the lazy dog every morning.") == "en")
    }

    @Test func rateIsClamped() {
        #expect(SpeechSettings.rate(forSpeed: 1) == 0.5)
        #expect(SpeechSettings.rate(forSpeed: 5) == 1)
        #expect(SpeechSettings.rate(forSpeed: 0.5) == 0.25)
    }

    @Test func utteranceSettings() {
        let settings = SpeechSettings(voiceID: nil, speed: 1.5, pitch: 3, pauseBetweenParagraphs: true)
        let utterance = settings.utterance("Hi", isLast: false)
        #expect(utterance.pitchMultiplier == 2)
        #expect(utterance.postUtteranceDelay == SpeechSettings.paragraphPause)
        #expect(settings.utterance("Hi", isLast: true).postUtteranceDelay == 0)
    }

    @Test func voiceRanking() {
        let voices = [
            VoiceOption(id: "a", name: "Albert", language: "en-US", quality: 1, isNovelty: true),
            VoiceOption(id: "b", name: "Bea", language: "en-US", quality: 1),
            VoiceOption(id: "c", name: "Cleo", language: "en-US", quality: 3),
            VoiceOption(id: "d", name: "Dan", language: "en-US", quality: 2),
            VoiceOption(id: "e", name: "Me", language: "en-US", quality: 1, isPersonal: true),
        ]
        #expect(VoiceOption.ranked(voices).map(\.id) == ["e", "c", "d", "b", "a"])
        #expect(voices[2].label == "Cleo (Premium)")
        #expect(voices[4].label == "Me (Personal Voice)")
    }

    @Test func bestLanguagePrefersRegion() {
        let languages = ["en-AU", "en-GB", "en-US", "fr-FR"]
        #expect(VoiceOption.bestLanguage(for: "en", among: languages, preferredRegion: "GB") == "en-GB")
        #expect(VoiceOption.bestLanguage(for: "en", among: languages, preferredRegion: "DE") == "en-AU")
        #expect(VoiceOption.bestLanguage(for: "fr", among: languages, preferredRegion: nil) == "fr-FR")
        #expect(VoiceOption.bestLanguage(for: "de", among: languages, preferredRegion: nil) == nil)
    }

    @Test func commandLines() {
        let input = URL(fileURLWithPath: "/tmp/a b.wav"), output = URL(fileURLWithPath: "/tmp/out.mp3")
        #expect(SpeechRenderer.mp3Arguments(input: input, output: output) == ["-i", "/tmp/a b.wav", "-codec:a", "libmp3lame", "-q:a", "2", "/tmp/out.mp3"])
        #expect(ScreenCapture.arguments(output: URL(fileURLWithPath: "/tmp/x.png")) == ["-i", "-x", "-r", "/tmp/x.png"])
    }
}

struct DocumentTextTests {
    @Test func unwrapsPDFLines() {
        let text = "This is a long line that wraps at the\nedge of the page and keeps going here.\n\nNew para-\ngraph starts."
        #expect(DocumentLoader.unwrapLines(text) == "This is a long line that wraps at the edge of the page and keeps going here.\n\nNew paragraph starts.")
    }

    @Test func decodesText() {
        #expect(DocumentLoader.decodeText(Data("héllo".utf8)) == "héllo")
        #expect(DocumentLoader.decodeText("hi".data(using: .utf16)!) == "hi")
        #expect(DocumentLoader.decodeText(Data([0x63, 0x61, 0x66, 0xE9])) == "café")
        #expect(DocumentLoader.decodeText(Data([0x00, 0xFF, 0x00])) == nil)
    }

    @Test func ocrLayoutReadingOrder() {
        let lines = [
            OCR.Line(text: "world", box: CGRect(x: 0.5, y: 0.8, width: 0.2, height: 0.05)),
            OCR.Line(text: "Hello", box: CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.05)),
            OCR.Line(text: "Next line", box: CGRect(x: 0.1, y: 0.73, width: 0.3, height: 0.05)),
            OCR.Line(text: "Far below", box: CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.05)),
        ]
        #expect(OCR.layout(lines) == "Hello world\nNext line\n\nFar below")
        #expect(OCR.layout([]) == "")
    }

    @Test func documentTypes() {
        #expect(DocumentLoader.documentType(forExtension: "DOCX") == .officeOpenXML)
        #expect(DocumentLoader.documentType(forExtension: "txt") == nil)
    }
}
