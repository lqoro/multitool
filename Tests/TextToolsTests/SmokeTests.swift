import AppKit
import AVFoundation
import KitCore
import Testing
@testable import TextTools

/// Runs the real frameworks against small files made in a temp folder.
@Suite(.serialized)
struct SmokeTests {
    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TextToolsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func textImage(_ text: String) -> CGImage {
        let size = NSSize(width: 900, height: 200)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            (text as NSString).draw(at: NSPoint(x: 30, y: 70), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    @Test func recognizesTextInImage() throws {
        let text = try OCR.recognize(textImage("Invoice number 4821"))
        #expect(text.contains("Invoice") && text.contains("4821"))
    }

    @Test func recognizesScannedPDFPage() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("scan.pdf")
        let image = textImage("Scanned page text")
        var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let context = CGContext(url as CFURL, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        let loaded = try await DocumentInput.load(url, recognizeScans: false)
        #expect(loaded.pagesWithoutText == [0])
        let text = try await DocumentInput.text(of: url)
        #expect(text.contains("Scanned"))
    }

    @MainActor
    @Test func readsRichDocument() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("doc.rtf")
        let source = NSAttributedString(string: "Hello rich text", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        try source.rtf(from: NSRange(location: 0, length: source.length))!.write(to: url)
        let loaded = try DocumentLoader.load(url)
        #expect(loaded.text.contains("Hello rich text"))
        #expect(loaded.attributed != nil)
        #expect(!loaded.isPaged)
    }

    @Test(arguments: [SpeechAudioFormat.wav, .m4a])
    func rendersSpeech(format: SpeechAudioFormat) async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("speech.\(format.fileExtension)")
        let settings = SpeechSettings(voiceID: nil, speed: 1.2, pitch: 1, pauseBetweenParagraphs: true)
        try await SpeechRenderer.render(["Hello there.", "Second paragraph."], settings: settings, format: format, to: url)
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        #expect(seconds > SpeechSettings.paragraphPause)
    }

    @Test func rendersMP3WithFFmpeg() async throws {
        guard FFmpeg.isInstalled else { return }
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("speech.mp3")
        try await SpeechRenderer.render(["Testing MP3 output."], settings: SpeechSettings(), format: .mp3, to: url)
        #expect(Files.size(url) > 1000)
    }

    @Test func rejectsEmptySpeech() async {
        await #expect(throws: ToolError.self) {
            try await SpeechRenderer.render([], settings: SpeechSettings(), format: .wav, to: URL(fileURLWithPath: "/tmp/never.wav"))
        }
    }
}
