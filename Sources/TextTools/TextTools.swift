import SwiftUI
import KitCore

/// Registry for this module. One `Tool` per tool; each tool's view lives in its own file.
public enum TextTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(id: "text.transcribe", name: "Transcribe", summary: "Turn speech in audio and video into a timestamped transcript.",
                 category: .text, symbol: "waveform.and.mic", keywords: ["speech", "to text", "srt", "subtitles", "dictation", "captions"]) { TranscribeView() },
            Tool(id: "text.summarize", name: "Summarize", summary: "Summarize text and documents on this Mac.",
                 category: .text, symbol: "text.append", keywords: ["tldr", "key points", "abstract", "apple intelligence"]) { SummarizeView() },
            Tool(id: "text.extracttext", name: "Extract Text", summary: "Recognize text in images, screenshots and scanned PDFs.",
                 category: .text, symbol: "doc.text.viewfinder", keywords: ["ocr", "scan", "image to text", "recognize"]) { ExtractTextView() },
            Tool(id: "text.capturetext", name: "Capture Text", summary: "Select any area of the screen and copy the text in it.",
                 category: .text, symbol: "text.viewfinder", keywords: ["ocr", "screen", "screenshot", "copy"]) { CaptureTextView() },
            Tool(id: "text.translate", name: "Translate", summary: "Translate text, documents and subtitles, keeping formatting and timings.",
                 category: .text, symbol: "character.bubble", keywords: ["language", "srt", "vtt", "docx", "subtitles"]) { TranslateView() },
            Tool(id: "text.speak", name: "Text to Speech", summary: "Read text, documents and PDFs aloud, and save it as audio.",
                 category: .text, symbol: "speaker.wave.2.bubble", keywords: ["tts", "voice", "read aloud", "say", "audio"]) { SpeakView() },
            Tool(id: "text.askdocument", name: "Ask a Document", summary: "Ask questions about a PDF or document and get answers with page references.",
                 category: .text, symbol: "questionmark.bubble", keywords: ["pdf", "chat", "question", "search"]) { AskDocumentView() },
            Tool(id: "text.wordcount", name: "Word Counter", summary: "Count words, characters, sentences and reading time as you type.",
                 category: .text, symbol: "number", keywords: ["characters", "count", "reading time", "statistics"]) { WordCountView() },
            Tool(id: "text.caseconvert", name: "Case Converter", summary: "Switch text between UPPERCASE, Title Case, camelCase, snake_case and more.",
                 category: .text, symbol: "textformat", keywords: ["uppercase", "lowercase", "title", "camel", "snake", "kebab"]) { CaseConvertView() },
        ]
    }
}
