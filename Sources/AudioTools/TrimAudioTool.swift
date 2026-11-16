import SwiftUI
import AVFoundation
import KitCore

@MainActor
final class TrimModel: ObservableObject {
    static let toolName = "Trim Audio"
    private static let waveformBuckets = 600

    @Published private(set) var url: URL?
    @Published private(set) var duration = 0.0
    @Published private(set) var peaks: [Float] = []
    @Published private(set) var isLoading = false
    @Published private(set) var canPreview = false
    @Published private(set) var playhead: Double?
    @Published private(set) var progress: Double?
    @Published private(set) var result: URL?
    @Published private(set) var error: String?
    @Published var start = 0.0
    @Published var end = 0.0
    @Published var fadesIn = false
    @Published var fadesOut = false
    @Published var fadeInLength = 2.0
    @Published var fadeOutLength = 2.0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var task: Task<Void, Never>?

    var isPlaying: Bool { playhead != nil }
    var isTrimming: Bool { progress != nil }
    /// Shortest selection allowed, so the handles can never cross.
    var minimumLength: Double { min(0.1, duration) }

    func load(_ file: URL) {
        stopPlayback()
        task?.cancel()
        url = file
        (duration, peaks, start, end, result, error) = (0, [], 0, 0, nil, nil)
        isLoading = true
        task = Task {
            defer { isLoading = false }
            do {
                let wave = try await AudioJobs.waveform(of: file, buckets: Self.waveformBuckets)
                guard !Task.isCancelled, url == file else { return }
                (duration, peaks, end) = (wave.duration, wave.peaks, wave.duration)
                // Core Audio cannot play every format ffmpeg can read; trimming still works without it.
                player = try? AVAudioPlayer(contentsOf: file)
                canPreview = player != nil
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func togglePlayback() {
        if isPlaying { stopPlayback() } else { playSelection() }
    }

    private func playSelection() {
        guard let player else { return }
        player.currentTime = start
        guard player.play() else {
            error = "Could not play this file."
            return
        }
        playhead = start
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let player, player.isPlaying, player.currentTime < end else { return stopPlayback() }
        playhead = player.currentTime
    }

    func stopPlayback() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        playhead = nil
    }

    func trim() {
        guard let url, !isTrimming, end > start else { return }
        stopPlayback()
        (result, error, progress) = (nil, nil, 0)
        let (from, to) = (start, end)
        let fadeIn = fadesIn ? fadeInLength : nil
        let fadeOut = fadesOut ? fadeOutLength : nil
        task = Task {
            defer { progress = nil }
            var folder: URL?
            do {
                let made = try Output.runFolder(for: Self.toolName)
                folder = made
                let output = try await AudioJobs.trim(url, into: made, start: from, end: to, fadeIn: fadeIn, fadeOut: fadeOut) { value in
                    Task { @MainActor in if self.isTrimming { self.progress = value } }
                }
                result = output
                if AppSettings.shared.revealWhenDone { Output.reveal([output]) }
            } catch {
                // Nothing useful was written; do not leave the run folder (or a partial file) behind.
                if let folder { try? FileManager.default.removeItem(at: folder) }
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }

    func cancel() { task?.cancel() }
}

struct TrimAudioView: View {
    @StateObject private var model = TrimModel()

    var body: some View {
        FFmpegGate {
            ToolLayout {
                if model.url == nil {
                    DropZone(types: [.audio], allowsFolders: false, multiple: false, prompt: "Drop an audio file", symbol: "waveform") {
                        if let file = $0.first { model.load(file) }
                    }
                } else {
                    editor
                }
            } sidebar: {
                VStack(spacing: Theme.spacing) {
                    fades
                    Spacer(minLength: 0)
                    actionCard
                }
            }
            .onDisappear { model.stopPlayback() }
        }
    }

    private var editor: some View {
        VStack(spacing: Theme.spacing) {
            HStack {
                Image(systemName: "waveform").foregroundStyle(.secondary)
                Text(model.url?.lastPathComponent ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
                if model.duration > 0 { Text(TimeCode.format(model.duration)).foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                Button("Choose Another…") {
                    if let file = Files.pick(types: [.audio], multiple: false).first { model.load(file) }
                }
                .disabled(model.isTrimming)
            }
            .card(padding: 10)

            Group {
                if model.isLoading {
                    ProgressView("Reading audio…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.duration > 0 {
                    WaveformView(
                        peaks: model.peaks, duration: model.duration, start: $model.start, end: $model.end,
                        playhead: model.playhead, minimumLength: model.minimumLength
                    )
                } else {
                    Text("Nothing to show").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 140, maxHeight: .infinity)
            .card()

            if model.duration > 0 { transport }
            if let error = model.error { ErrorBanner(error) }
            if let result = model.result { ResultBanner("Saved \(result.lastPathComponent)", urls: [result]) }
        }
        .fileDrop { urls in
            guard !model.isTrimming, let file = Files.expand(urls, types: [.audio]).first else { return }
            model.load(file)
        }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button {
                model.togglePlayback()
            } label: {
                Label(model.isPlaying ? "Stop" : "Play Selection", systemImage: model.isPlaying ? "stop.fill" : "play.fill")
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!model.canPreview)
            .help(model.canPreview ? "Play the selected part" : "This format cannot be played here, but it can still be trimmed.")
            Spacer()
            Text("Start").foregroundStyle(.secondary)
            TimeField(label: "Start", value: $model.start, range: 0...max(model.end - model.minimumLength, 0))
            Text("End").foregroundStyle(.secondary)
            TimeField(label: "End", value: $model.end, range: min(model.start + model.minimumLength, model.duration)...model.duration)
            Text("Length \(TimeCode.format(model.end - model.start))").monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
        .card(padding: 10)
    }

    private var fades: some View {
        OptionsPanel("Fades") {
            OptionRow("Fade in") { Toggle("Fade in", isOn: $model.fadesIn) }
            if model.fadesIn { fadeSlider("Fade in length", value: $model.fadeInLength) }
            OptionRow("Fade out") { Toggle("Fade out", isOn: $model.fadesOut) }
            if model.fadesOut { fadeSlider("Fade out length", value: $model.fadeOutLength) }
            OptionNote("Without fades, MP3, M4A and Opus files are cut without re-encoding. The trimmed file keeps the original format.")
        }
    }

    private func fadeSlider(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Slider(value: value, in: AudioArgs.fadeRange, step: 0.5).accessibilityLabel(label)
            Text(String(format: "%.1f s", value.wrappedValue)).monospacedDigit().frame(width: 46, alignment: .trailing)
        }
        .font(.callout)
        .padding(.horizontal, 10)
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress = model.progress {
                ProgressView(value: progress)
                Text("Trimming…").font(.callout).foregroundStyle(.secondary)
            } else {
                Text(model.duration > 0 ? "Keeps \(TimeCode.format(model.end - model.start)) of \(TimeCode.format(model.duration))" : "Add a file to begin")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                Spacer()
                if model.isTrimming {
                    Button("Cancel") { model.cancel() }
                } else {
                    Button("Trim") { model.trim() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.duration <= 0 || model.isLoading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
