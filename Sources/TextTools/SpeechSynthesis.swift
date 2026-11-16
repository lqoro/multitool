import AVFoundation
import KitCore
import NaturalLanguage

struct SpeechSettings: Equatable {
    static let paragraphPause = 0.6
    var voiceID: String?
    var speed = 1.0
    var pitch = 1.0
    var pauseBetweenParagraphs = false

    /// Speed 1 is the system's normal rate; the result stays inside the range the synthesizer accepts.
    static func rate(forSpeed speed: Double) -> Float {
        min(max(AVSpeechUtteranceDefaultSpeechRate * Float(speed), AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    func utterance(_ text: String, isLast: Bool) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        if let voiceID, let voice = AVSpeechSynthesisVoice(identifier: voiceID) { utterance.voice = voice }
        utterance.rate = Self.rate(forSpeed: speed)
        utterance.pitchMultiplier = Float(min(max(pitch, 0.5), 2))
        utterance.postUtteranceDelay = pauseBetweenParagraphs && !isLast ? Self.paragraphPause : 0
        return utterance
    }
}

enum SpeechPlan {
    struct Chunk: Equatable {
        var range: NSRange
        var text: String
    }

    /// The pieces to speak: the whole text, or one per paragraph (line) when pausing between them.
    /// Ranges are UTF-16 offsets into `text`, for highlighting.
    static func chunks(_ text: String, byParagraph: Bool) -> [Chunk] {
        let ns = text as NSString
        guard byParagraph else {
            return text.contains(where: { $0.isLetter || $0.isNumber }) ? [Chunk(range: NSRange(location: 0, length: ns.length), text: text)] : []
        }
        var chunks: [Chunk] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { paragraph, range, _, _ in
            if let paragraph, paragraph.contains(where: { $0.isLetter || $0.isNumber }) { chunks.append(Chunk(range: range, text: paragraph)) }
        }
        return chunks
    }

    /// Language code of the text ("en", "fr"), when it can be told.
    static func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2000)))
        return recognizer.dominantLanguage.map { $0.rawValue }
    }
}

struct VoiceOption: Identifiable, Equatable {
    var id: String
    var name: String
    var language: String
    var quality: Int
    var isPersonal = false
    var isNovelty = false

    var label: String {
        if isPersonal { return "\(name) (Personal Voice)" }
        switch quality {
        case 3: return "\(name) (Premium)"
        case 2: return "\(name) (Enhanced)"
        default: return name
        }
    }

    init(id: String, name: String, language: String, quality: Int, isPersonal: Bool = false, isNovelty: Bool = false) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
        self.isPersonal = isPersonal
        self.isNovelty = isNovelty
    }

    init(_ voice: AVSpeechSynthesisVoice) {
        self.init(id: voice.identifier, name: voice.name, language: voice.language, quality: voice.quality.rawValue,
                  isPersonal: voice.voiceTraits.contains(.isPersonalVoice), isNovelty: voice.voiceTraits.contains(.isNoveltyVoice))
    }

    /// Most natural first: Personal Voice, then Premium, Enhanced, standard, and novelty voices last.
    static func ranked(_ voices: [VoiceOption]) -> [VoiceOption] {
        voices.sorted {
            ($0.isPersonal ? 1 : 0, $0.isNovelty ? 0 : 1, $0.quality, $1.name) > ($1.isPersonal ? 1 : 0, $1.isNovelty ? 0 : 1, $1.quality, $0.name)
        }
    }

    /// The voice language ("en-GB") to use for a detected language code, preferring the user's region.
    static func bestLanguage(for code: String, among languages: [String], preferredRegion: String?) -> String? {
        let matching = languages.filter { $0 == code || $0.hasPrefix(code + "-") }
        if let preferredRegion, let regional = matching.first(where: { $0 == "\(code)-\(preferredRegion)" }) { return regional }
        return matching.sorted().first
    }
}

enum SpeechAudioFormat: String, CaseIterable, Identifiable {
    case m4a = "M4A", wav = "WAV", mp3 = "MP3"
    var id: String { rawValue }
    var fileExtension: String { rawValue.lowercased() }
}

enum SpeechRenderer {
    static func mp3Arguments(input: URL, output: URL) -> [String] {
        ["-i", input.path, "-codec:a", "libmp3lame", "-q:a", "2", output.path]
    }

    /// Speaks `chunks` into an audio file. Paragraph pauses become silence.
    static func render(_ chunks: [String], settings: SpeechSettings, format: SpeechAudioFormat, to url: URL) async throws {
        guard !chunks.isEmpty else { throw ToolError("There is no text to speak.") }
        if format == .mp3 {
            guard FFmpeg.isInstalled else { throw ToolError("MP3 needs FFmpeg. Choose M4A or WAV, or install FFmpeg (brew install ffmpeg).") }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: temp) }
            try await render(chunks, settings: settings, format: .wav, to: temp)
            try await FFmpeg.run(mp3Arguments(input: temp, output: url))
            return
        }
        let writer = BufferWriter(url: url, format: format)
        nonisolated(unsafe) let synthesizer = AVSpeechSynthesizer()
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let utterance = settings.utterance(chunk, isLast: index == chunks.count - 1)
            let gate = UtteranceGate()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    gate.install(continuation)
                    synthesizer.write(utterance) { buffer in
                        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                        if pcm.frameLength == 0 {
                            gate.finish(writer.error.map { .failure($0) } ?? .success(()))
                        } else {
                            writer.append(pcm)
                        }
                    }
                }
            } onCancel: {
                // Stopping the synthesizer may never deliver the final empty buffer, so end the wait ourselves.
                gate.finish(.failure(CancellationError()))
                synthesizer.stopSpeaking(at: .immediate)
            }
            if settings.pauseBetweenParagraphs, index < chunks.count - 1 { writer.appendSilence(seconds: SpeechSettings.paragraphPause) }
        }
        let hasAudio = writer.hasAudio
        writer.close()
        if let error = writer.error { throw error }
        guard hasAudio else { throw ToolError("The voice produced no audio. Try another voice.") }
    }
}

/// Writes synthesizer buffers to a file, creating it on the first buffer once the format is known.
private final class BufferWriter: @unchecked Sendable {
    private let url: URL
    private let format: SpeechAudioFormat
    private var file: AVAudioFile?
    private var lastFormat: AVAudioFormat?
    private(set) var error: Error?
    var hasAudio: Bool { file != nil }

    init(url: URL, format: SpeechAudioFormat) {
        self.url = url
        self.format = format
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard error == nil else { return }
        do {
            if file == nil {
                let pcm = buffer.format
                var settings = pcm.settings
                if format == .m4a {
                    settings = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: pcm.sampleRate,
                        AVNumberOfChannelsKey: pcm.channelCount,
                    ]  // No bit rate: valid AAC rates depend on the voice's sample rate, so the encoder picks.
                }
                file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: pcm.commonFormat, interleaved: pcm.isInterleaved)
            }
            lastFormat = buffer.format
            try file?.write(from: buffer)
        } catch {
            self.error = ToolError("The audio could not be written: \(error.localizedDescription)")
        }
    }

    /// Releasing the file is what flushes it to disk.
    func close() { file = nil }

    func appendSilence(seconds: Double) {
        guard let format = lastFormat, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * seconds)) else { return }
        buffer.frameLength = buffer.frameCapacity
        // A new buffer's memory is not guaranteed to be zeroed.
        let bytes = Int(buffer.frameLength) * Int(format.streamDescription.pointee.mBytesPerFrame)
        for list in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = list.mData { memset(data, 0, min(bytes, Int(list.mDataByteSize))) }
        }
        append(buffer)
    }
}

/// Resumes the wait for one utterance exactly once: when it finishes, or when the task is cancelled
/// (even before the wait started).
private final class UtteranceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var outcome: Result<Void, Error>?

    func install(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        if let outcome {
            lock.unlock()
            continuation.resume(with: outcome)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }
}
