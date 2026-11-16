import AVFoundation
import KitCore

enum RecordFormat: String, CaseIterable, Identifiable {
    case m4a, wav
    var id: String { rawValue }
    var label: String { self == .m4a ? "M4A (AAC)" : "WAV" }
}

enum RecorderSettings {
    static let sampleRate = 48000.0
    /// Quietest level the meter shows, in dBFS.
    static let meterFloor: Float = -50

    static func settings(format: RecordFormat, stereo: Bool) -> [String: Any] {
        let channels = stereo ? 2 : 1
        switch format {
        case .m4a:
            return [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 96_000 * channels,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
        case .wav:
            return [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
        }
    }

    /// Maps a level in dBFS (as reported by AVAudioRecorder) to 0...1 for the meter.
    static func meterLevel(decibels: Float) -> Double {
        guard decibels.isFinite else { return 0 }
        return Double(min(max((decibels - meterFloor) / -meterFloor, 0), 1))
    }

    /// "0:07" / "12:34" / "1:02:03" for the recording clock.
    static func clock(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct Recording: Identifiable {
    let id = UUID()
    let url: URL
    let duration: Double
    var transcript: String?
    var transcriptURL: URL?
    var isTranscribing = false
    var error: String?
}

@MainActor
final class RecorderModel: ObservableObject {
    enum State { case idle, recording, paused }

    @Published private(set) var state = State.idle
    @Published private(set) var elapsed = 0.0
    @Published private(set) var level = 0.0
    @Published private(set) var error: String?
    @Published private(set) var recordings: [Recording] = []
    @Published var format = RecordFormat.m4a
    @Published var isStereo = false

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var folder: URL?

    func record() {
        error = nil
        Task {
            do {
                try await Permissions.requireMicrophone()
                try start()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func start() throws {
        guard state == .idle else { return }
        // One folder per visit to the tool, created with the first recording.
        let folder = try self.folder ?? Output.runFolder(for: "Record Audio")
        self.folder = folder
        let url = Output.uniqueURL(in: folder, name: "Recording", ext: format.rawValue)
        let recorder = try AVAudioRecorder(url: url, settings: RecorderSettings.settings(format: format, stereo: isStereo))
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            recorder.deleteRecording()
            throw ToolError("Could not start recording. Check that a microphone is connected.")
        }
        self.recorder = recorder
        elapsed = 0
        state = .recording
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let recorder, state == .recording else { return }
        recorder.updateMeters()
        elapsed = recorder.currentTime
        level = RecorderSettings.meterLevel(decibels: recorder.averagePower(forChannel: 0))
    }

    func togglePause() {
        guard let recorder else { return }
        if state == .recording {
            recorder.pause()
            state = .paused
            level = 0
        } else if state == .paused {
            guard recorder.record() else {
                error = "Could not resume recording."
                return
            }
            state = .recording
        }
    }

    func stop() {
        guard let recorder else { return }
        let duration = state == .recording ? recorder.currentTime : elapsed
        recorder.stop()
        timer?.invalidate()
        (timer, self.recorder, state, level) = (nil, nil, .idle, 0)
        recordings.insert(Recording(url: recorder.url, duration: duration), at: 0)
    }

    func transcribe(_ id: Recording.ID) {
        guard let index = recordings.firstIndex(where: { $0.id == id }), !recordings[index].isTranscribing else { return }
        let url = recordings[index].url
        recordings[index].isTranscribing = true
        recordings[index].error = nil
        Task {
            var text: String?, textURL: URL?, failure: String?
            do {
                let transcript = try await Transcriber.transcribe(url)
                let file = url.deletingPathExtension().appendingPathExtension("txt")
                try transcript.write(to: file, atomically: true, encoding: .utf8)
                (text, textURL) = (transcript, file)
            } catch {
                failure = error.localizedDescription
            }
            guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
            recordings[index].isTranscribing = false
            recordings[index].error = failure
            if let text { recordings[index].transcript = text }
            if let textURL { recordings[index].transcriptURL = textURL }
        }
    }
}
