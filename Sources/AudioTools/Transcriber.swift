import AVFoundation
import Speech
import KitCore

enum Permissions {
    /// macOS terminates a process that asks for a protected resource without the matching usage text
    /// in its Info.plist, so check for it first and fail with a message instead.
    static func requireUsageDescription(_ key: String, for what: String) throws {
        guard Bundle.main.object(forInfoDictionaryKey: key) != nil else {
            throw ToolError("This build cannot ask for \(what) access because its Info.plist has no \(key).")
        }
    }

    static func requireMicrophone() async throws {
        try requireUsageDescription("NSMicrophoneUsageDescription", for: "microphone")
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return }
            fallthrough
        default:
            throw ToolError("Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone.")
        }
    }

    static func requireSpeechRecognition() async throws {
        try requireUsageDescription("NSSpeechRecognitionUsageDescription", for: "speech recognition")
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw ToolError("Speech recognition is off. Turn it on in System Settings › Privacy & Security › Speech Recognition.")
        }
    }
}

enum Transcriber {
    /// Transcribes an audio file with the on-device recogniser. Nothing is sent over the network.
    static func transcribe(_ url: URL, locale: Locale = .current) async throws -> String {
        try await Permissions.requireSpeechRecognition()
        let language = locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw ToolError("Speech recognition does not support \(language).")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw ToolError("On-device recognition is not available for \(language). Turn on Dictation for it in System Settings › Keyboard so the language model downloads.")
        }
        guard recognizer.isAvailable else { throw ToolError("Speech recognition is not available right now.") }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let relay = ResultRelay()
        let text: String = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                relay.task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        relay.finish { continuation.resume(returning: result.bestTranscription.formattedString) }
                    } else if let error {
                        relay.finish { continuation.resume(throwing: error) }
                    }
                }
            }
        } onCancel: {
            relay.task?.cancel()
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolError("No speech was found in this recording.") }
        return trimmed
    }
}

/// The recogniser may call back more than once; a continuation must be resumed exactly once.
private final class ResultRelay: @unchecked Sendable {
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
