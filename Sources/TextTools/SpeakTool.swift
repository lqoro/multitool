import AVFoundation
import KitCore
import SwiftUI

/// Live playback with the range of the word being spoken, for highlighting.
@MainActor
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPaused = false
    @Published private(set) var spokenRange: NSRange?
    private let synthesizer = AVSpeechSynthesizer()
    private var offsets: [ObjectIdentifier: Int] = [:]

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// `base` is where `text` starts inside the full text, so highlights line up.
    func speak(_ text: String, base: Int, settings: SpeechSettings) {
        stop()
        let chunks = SpeechPlan.chunks(text, byParagraph: settings.pauseBetweenParagraphs)
        for (index, chunk) in chunks.enumerated() {
            let utterance = settings.utterance(chunk.text, isLast: index == chunks.count - 1)
            offsets[ObjectIdentifier(utterance)] = base + chunk.range.location
            synthesizer.speak(utterance)
        }
        isSpeaking = !chunks.isEmpty
    }

    func togglePause() {
        if isPaused { synthesizer.continueSpeaking() } else { synthesizer.pauseSpeaking(at: .word) }
        isPaused.toggle()
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        offsets = [:]
        finish()
    }

    private func finish() {
        isSpeaking = false
        isPaused = false
        spokenRange = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let offset = self.offsets[id] else { return }
            self.spokenRange = NSRange(location: offset + characterRange.location, length: characterRange.length)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            self.offsets[id] = nil
            if self.offsets.isEmpty { self.finish() }
        }
    }
}

struct SpeakView: View {
    @StateObject private var speaker = Speaker()
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var voices: [VoiceOption] = []
    @AppStorage("text.speak.language") private var language = AVSpeechSynthesisVoice.currentLanguageCode()
    @AppStorage("text.speak.voice") private var voiceID = ""
    @AppStorage("text.speak.speed") private var speed = 1.0
    @AppStorage("text.speak.pitch") private var pitch = 1.0
    @AppStorage("text.speak.pause") private var pauseBetweenParagraphs = false
    @AppStorage("text.speak.format") private var format = SpeechAudioFormat.m4a
    @State private var languageChosenByUser = false
    @State private var sourceName = "Speech"
    @State private var isBusy = false
    @State private var error: String?
    @State private var saved: URL?
    @State private var task: Task<Void, Never>?

    private var settings: SpeechSettings {
        SpeechSettings(voiceID: voiceID.isEmpty ? nil : voiceID, speed: speed, pitch: pitch, pauseBetweenParagraphs: pauseBetweenParagraphs)
    }
    private var languages: [String] { Array(Set(voices.map(\.language))).sorted { languageName($0) < languageName($1) } }
    private var voicesForLanguage: [VoiceOption] { VoiceOption.ranked(voices.filter { $0.language == language }) }

    var body: some View {
        ToolLayout {
            editor
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                options
                Spacer(minLength: 0)
                if let error { ErrorBanner(error) }
                if let saved { ResultBanner("Saved \(saved.lastPathComponent)", urls: [saved]) }
                controls
            }
        }
        .onAppear(perform: loadVoices)
        .onDisappear { speaker.stop() }
        .task(id: text) { autoPickLanguage() }
    }

    // MARK: Text

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Text").font(.headline)
                Spacer()
                if isBusy { ProgressView().controlSize(.small) }
                Button("Open…") { if let url = Files.pick(types: DocumentLoader.types, multiple: false).first { load(url) } }
                Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Button("Clear") { speaker.stop(); text = "" }.disabled(text.isEmpty)
            }
            .controlSize(.small)
            .disabled(speaker.isSpeaking)
            Group {
                if speaker.isSpeaking {
                    ScrollView {
                        Text(highlighted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 5)
                    }
                } else {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text, selection: $selection).scrollContentBackground(.hidden)
                        if text.isEmpty {
                            Text("Type or paste text, or drop a document or PDF").foregroundStyle(.tertiary).padding(.horizontal, 5).allowsHitTesting(false)
                        }
                    }
                }
            }
            .font(.body)
            .padding(6)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { urls in if let url = urls.first, !speaker.isSpeaking { load(url) } }
    }

    private var highlighted: AttributedString {
        var attributed = AttributedString(text)
        if let range = speaker.spokenRange, let swiftRange = Range(range, in: text),
           let lower = AttributedString.Index(swiftRange.lowerBound, within: attributed),
           let upper = AttributedString.Index(swiftRange.upperBound, within: attributed) {
            attributed[lower..<upper].backgroundColor = .accentColor.opacity(0.3)
        }
        return attributed
    }

    private var selectedRange: Range<String.Index>? {
        guard case .selection(let range) = selection?.indices, !range.isEmpty else { return nil }
        return range
    }

    // MARK: Options

    private var options: some View {
        OptionsPanel {
            OptionRow("Language") {
                Picker("Language", selection: Binding(get: { language }, set: { language = $0; languageChosenByUser = true; pickBestVoice() })) {
                    ForEach(languages, id: \.self) { Text(languageName($0)).tag($0) }
                }
                .frame(maxWidth: 160)
            }
            OptionRow("Voice") {
                Picker("Voice", selection: $voiceID) {
                    ForEach(voicesForLanguage) { Text($0.label).tag($0.id) }
                }
                .frame(maxWidth: 160)
            }
            OptionRow("Speed \(String(format: "%.2g×", speed))") { Slider(value: $speed, in: 0.5...2, step: 0.1).frame(width: 110) }
            OptionRow("Pitch \(String(format: "%.2g", pitch))") { Slider(value: $pitch, in: 0.5...2, step: 0.1).frame(width: 110) }
            OptionRow("Pause between paragraphs") { Toggle("Pause", isOn: $pauseBetweenParagraphs).toggleStyle(.switch) }
            OptionRow("Save as") {
                Picker("Format", selection: $format) { ForEach(SpeechAudioFormat.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 150)
            }
            if format == .mp3 && !FFmpeg.isInstalled { OptionNote("MP3 needs FFmpeg (brew install ffmpeg). M4A and WAV work without it.") }
            if AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .notDetermined {
                Button("Use My Personal Voice") {
                    AVSpeechSynthesizer.requestPersonalVoiceAuthorization { _ in Task { @MainActor in loadVoices() } }
                }
                .controlSize(.small)
            }
            OptionNote("More natural voices: System Settings › Accessibility › Spoken Content › System Voice › Manage Voices.")
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                if speaker.isSpeaking {
                    Button(speaker.isPaused ? "Resume" : "Pause") { speaker.togglePause() }
                    Button("Stop") { speaker.stop() }
                } else {
                    Button("Play Selection") { playSelection() }.disabled(selectedRange == nil)
                }
                Spacer()
                if !speaker.isSpeaking {
                    Button("Play") { speaker.speak(text, base: 0, settings: settings) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!hasText)
                }
            }
            HStack {
                Spacer()
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { task?.cancel() }
                } else {
                    Button("Save Audio") { saveAudio() }.disabled(!hasText || (format == .mp3 && !FFmpeg.isInstalled))
                }
            }
        }
        .card()
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: Actions

    private func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    private func loadVoices() {
        voices = AVSpeechSynthesisVoice.speechVoices().map(VoiceOption.init)
        if !languages.contains(language), let first = languages.first { language = first }
        if !voicesForLanguage.contains(where: { $0.id == voiceID }) { pickBestVoice() }
    }

    private func pickBestVoice() {
        voiceID = voicesForLanguage.first?.id ?? ""
    }

    private func autoPickLanguage() {
        guard !languageChosenByUser, let code = SpeechPlan.detectLanguage(text),
              let best = VoiceOption.bestLanguage(for: code, among: languages, preferredRegion: Locale.current.region?.identifier),
              best != language else { return }
        language = best
        pickBestVoice()
    }

    private func playSelection() {
        guard let range = selectedRange else { return }
        speaker.speak(String(text[range]), base: NSRange(range, in: text).location, settings: settings)
    }

    private func load(_ url: URL) {
        guard Files.accepts(url, types: DocumentLoader.types) else {
            error = "\(url.lastPathComponent) is not a document this tool can read."
            return
        }
        isBusy = true
        error = nil
        Task {
            do {
                text = try await DocumentInput.text(of: url)
                sourceName = url.deletingPathExtension().lastPathComponent
                languageChosenByUser = false
            } catch {
                self.error = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func saveAudio() {
        let chunks = SpeechPlan.chunks(text, byParagraph: pauseBetweenParagraphs).map(\.text)
        let settings = settings, format = format, name = sourceName
        error = nil
        saved = nil
        task = Task {
            var folder: URL?, output: URL?
            do {
                let runFolder = try Output.runFolder(for: "Text to Speech")
                folder = runFolder
                let url = Output.uniqueURL(in: runFolder, name: name, ext: format.fileExtension)
                output = url
                try await SpeechRenderer.render(chunks, settings: settings, format: format, to: url)
                saved = url
                if AppSettings.shared.revealWhenDone { Output.reveal([url]) }
            } catch {
                if !(error is CancellationError) { self.error = error.localizedDescription }
                // Only the half-written file this run made; never anything of the user's.
                if let output { try? FileManager.default.removeItem(at: output) }
                if let folder, (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
            task = nil
        }
    }
}
