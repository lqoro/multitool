import AVFoundation
import KitCore
import Speech

/// On-device speech-to-text. Uses SpeechAnalyzer on macOS 26 and the older recogniser on 15.
enum SpeechEngine {
    static let directAudioExtensions: Set<String> = ["wav", "aif", "aiff", "caf", "m4a", "mp3", "aac"]

    /// Languages that can be transcribed, sorted by name.
    static func supportedLocales() async -> [Locale] {
        var locales: [Locale]
        if #available(macOS 26, *), SpeechTranscriber.isAvailable {
            locales = await SpeechTranscriber.supportedLocales
        } else {
            locales = SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
        }
        return locales.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
    }

    /// Transcribes `url`, calling `onUpdate` with the words found so far (on the main actor).
    static func transcribe(
        _ url: URL,
        locale: Locale,
        status: @escaping @MainActor (String) -> Void,
        onUpdate: @escaping @MainActor ([TimedWord]) -> Void
    ) async throws -> [TimedWord] {
        try await Permissions.requireSpeechRecognition()
        let audio = try await audioFile(for: url, status: status)
        defer { if audio != url { try? FileManager.default.removeItem(at: audio.deletingLastPathComponent()) } }
        await status("Listening…")
        let words: [TimedWord]
        if #available(macOS 26, *), SpeechTranscriber.isAvailable {
            words = try await analyze(audio, locale: locale, status: status, onUpdate: onUpdate)
        } else {
            words = try await recognize(audio, locale: locale)
            await onUpdate(words)
        }
        guard words.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw ToolError("No speech was found in this recording.")
        }
        return words
    }

    /// Audio the recognisers can read: the file itself, or its soundtrack exported to a temp .m4a.
    private static func audioFile(for url: URL, status: @MainActor (String) -> Void) async throws -> URL {
        if directAudioExtensions.contains(url.pathExtension.lowercased()), (try? AVAudioFile(forReading: url)) != nil { return url }
        await status("Reading the soundtrack…")
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
            throw ToolError("\(url.lastPathComponent) has no audio track.")
        }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ToolError("Could not read the audio in \(url.lastPathComponent).")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("audio.m4a")
        do {
            try await export.export(to: output, as: .m4a)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw ToolError("Could not read the audio in \(url.lastPathComponent): \(error.localizedDescription)")
        }
        return output
    }

    @available(macOS 26, *)
    private static func analyze(
        _ url: URL,
        locale: Locale,
        status: @escaping @MainActor (String) -> Void,
        onUpdate: @escaping @MainActor ([TimedWord]) -> Void
    ) async throws -> [TimedWord] {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw ToolError("Transcription does not support \(locale.displayName).")
        }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            await status("Downloading the \(supported.displayName) speech model…")
            try await request.downloadAndInstall()
            await status("Listening…")
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let collected: [TimedWord] = {
            var words: [TimedWord] = []
            for try await result in transcriber.results {
                words.append(contentsOf: timedWords(result.text, after: words))
                await onUpdate(words)
            }
            return words
        }()
        try await withTaskCancellationHandler {
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
        let words = try await collected
        try Task.checkCancellation()
        return words
    }

    /// Words of one result. Each later result starts with a space so it reads as a new word.
    @available(macOS 26, *)
    private static func timedWords(_ text: AttributedString, after previous: [TimedWord]) -> [TimedWord] {
        var words: [TimedWord] = []
        for run in text.runs {
            guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else { continue }
            words.append(TimedWord(text: String(text[run.range].characters), start: range.start.seconds, end: range.end.seconds))
        }
        return joinResult(words, after: previous)
    }

    static func joinResult(_ words: [TimedWord], after previous: [TimedWord]) -> [TimedWord] {
        guard !previous.isEmpty, var first = words.first, first.text.first?.isWhitespace == false else { return words }
        first.text = " " + first.text
        return [first] + words.dropFirst()
    }

    private static func recognize(_ url: URL, locale: Locale) async throws -> [TimedWord] {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw ToolError("Speech recognition does not support \(locale.displayName).")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw ToolError("On-device recognition is not available for \(locale.displayName). Turn on Dictation for it in System Settings › Keyboard so the language downloads.")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let relay = RecognitionRelay()
        let segments: [SFTranscriptionSegment] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                relay.task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        relay.finish { continuation.resume(returning: result.bestTranscription.segments) }
                    } else if let error {
                        relay.finish { continuation.resume(throwing: error) }
                    }
                }
            }
        } onCancel: {
            relay.task?.cancel()
        }
        return words(from: segments.map { ($0.substring, $0.timestamp, $0.duration) })
    }

    /// Recogniser segments (one per word, no spacing) as timed words with leading spaces.
    static func words(from segments: [(text: String, start: Double, duration: Double)]) -> [TimedWord] {
        segments.enumerated().map { index, segment in
            let attaches = segment.text.first.map { ",.;:!?)%".contains($0) } ?? false
            let text = index == 0 || attaches ? segment.text : " " + segment.text
            return TimedWord(text: text, start: segment.start, end: segment.start + segment.duration)
        }
    }
}

/// The recogniser may call back more than once; a continuation must be resumed exactly once.
private final class RecognitionRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var isFinished = false
    var task: SFSpeechRecognitionTask?

    func finish(_ resume: () -> Void) {
        lock.lock()
        let first = !isFinished
        isFinished = true
        lock.unlock()
        if first { resume() }
    }
}
