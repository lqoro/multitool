import Foundation
import Speech
import KitCore

/// On-device speech-to-captions for Burn In Subtitles.
enum SpeechCaptions {
    static var locales: [Locale] {
        SFSpeechRecognizer.supportedLocales().sorted {
            name(of: $0).localizedCaseInsensitiveCompare(name(of: $1)) == .orderedAscending
        }
    }

    static func name(of locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// The supported locale closest to the user's language.
    static var defaultLocaleID: String {
        let supported = SFSpeechRecognizer.supportedLocales()
        let current = Locale.current
        if let exact = supported.first(where: { $0.identifier == current.identifier }) { return exact.identifier }
        let language = current.language.languageCode?.identifier
        return supported.first { $0.language.languageCode?.identifier == language }?.identifier ?? "en-US"
    }

    private static func authorize() async throws {
        // Asking without the usage text in Info.plist terminates the process, so check first.
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
            throw ToolError("This build of the app is missing its speech recognition permission text, so it cannot transcribe.")
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw ToolError("Speech recognition is not allowed. Turn it on for this app in System Settings › Privacy & Security › Speech Recognition.")
        }
    }

    /// Transcribes the speech in `video` on this Mac and returns captions.
    static func transcribe(video: URL, localeID: String, workFolder: URL, duration: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> [SubtitleCue] {
        try await authorize()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)) else {
            throw ToolError("Speech recognition does not support this language.")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw ToolError("On-device recognition is not set up for \(name(of: Locale(identifier: localeID))). Add the language under System Settings › Keyboard › Dictation, then try again.")
        }
        guard recognizer.isAvailable else { throw ToolError("Speech recognition is not available right now.") }

        let audio = workFolder.appendingPathComponent("speech.wav")
        try await FFmpeg.run(["-i", video.path, "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", audio.path], duration: duration, progress: progress)

        let request = SFSpeechURLRecognitionRequest(url: audio)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let box = RecognitionBox()
        let words: [TimedWord] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.task = recognizer.recognitionTask(with: request) { result, error in
                    if let result {
                        box.add(result.bestTranscription.segments.map {
                            TimedWord(text: $0.substring, start: $0.timestamp, duration: $0.duration)
                        })
                        if result.isFinal { box.finish(continuation, with: .success(box.words)) }
                    } else if let error {
                        // "No speech detected" still counts as a finished, empty transcript.
                        box.finish(continuation, with: box.words.isEmpty ? .failure(error) : .success(box.words))
                    }
                }
            }
        } onCancel: {
            box.task?.cancel()
        }
        try Task.checkCancellation()
        let cues = Subtitles.cues(from: words)
        guard !cues.isEmpty else { throw ToolError("No speech was recognised in this video.") }
        return cues
    }
}

/// Collects words across recognition callbacks and resumes the continuation exactly once.
private final class RecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [TimedWord] = []
    private var finished = false
    var task: SFSpeechRecognitionTask?

    var words: [TimedWord] {
        lock.lock(); defer { lock.unlock() }
        return collected.sorted { $0.start < $1.start }
    }

    /// Long recordings can arrive as several results; keep words that are new.
    func add(_ words: [TimedWord]) {
        lock.lock(); defer { lock.unlock() }
        let lastEnd = collected.map { $0.start + $0.duration }.max() ?? -1
        collected += words.filter { $0.start >= lastEnd - 0.01 }
    }

    func finish(_ continuation: CheckedContinuation<[TimedWord], Error>, with result: Result<[TimedWord], Error>) {
        lock.lock()
        let already = finished
        finished = true
        lock.unlock()
        if !already { continuation.resume(with: result) }
    }
}
