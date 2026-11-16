import SwiftUI
import AVKit
import KitCore

/// Run state for tools that work on one video at a time (trim, crop, subtitles).
@MainActor
final class SingleRunModel: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var stage = ""
    @Published private(set) var outputs: [URL] = []
    @Published var error: String?
    private var task: Task<Void, Never>?

    /// `work` gets the run folder and a reporter taking a stage label and 0...1 progress.
    func run(toolName: String, work: @escaping (URL, @escaping @Sendable (String, Double) -> Void) async throws -> [URL]) {
        guard !isRunning else { return }
        isRunning = true
        progress = 0
        stage = ""
        outputs = []
        error = nil
        task = Task {
            defer { self.isRunning = false }
            var folder: URL?
            do {
                let made = try Output.runFolder(for: toolName)
                folder = made
                self.outputs = try await work(made) { stage, value in
                    Task { @MainActor in
                        self.stage = stage
                        self.progress = value
                    }
                }
                if AppSettings.shared.revealWhenDone { Output.reveal(self.outputs) }
            } catch is CancellationError {
                self.error = nil
            } catch {
                self.error = error.localizedDescription
            }
            // Leave no empty folder behind when nothing was produced.
            if let folder, self.outputs.isEmpty { try? FileManager.default.removeItem(at: folder) }
        }
    }

    func cancel() { task?.cancel() }

    func reset() {
        guard !isRunning else { return }
        outputs = []
        error = nil
    }
}

/// Sidebar card with the action button, progress, and the result or error of a `SingleRunModel`.
struct RunCard: View {
    @ObservedObject var model: SingleRunModel
    let actionTitle: String
    let canRun: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isRunning {
                ProgressView(value: model.progress)
                Text(model.stage.isEmpty ? "Working…" : model.stage).font(.callout).foregroundStyle(.secondary)
            }
            if let error = model.error { ErrorBanner(error) }
            if let first = model.outputs.first, !model.isRunning {
                ResultBanner("Saved \(first.lastPathComponent)", urls: model.outputs)
            }
            HStack {
                Spacer()
                if model.isRunning {
                    Button("Cancel") { model.cancel() }
                } else {
                    Button(actionTitle, action: action)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canRun)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Header row for a loaded video: name, facts, and a button to pick another one.
struct LoadedVideoBar: View {
    let url: URL
    let detail: String
    let onClose: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "film").foregroundStyle(.secondary)
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Text(detail).foregroundStyle(.secondary).font(.callout).lineLimit(1)
            Spacer()
            Button("Choose Another…", action: onClose).controlSize(.small)
        }
    }
}

struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    var controls: AVPlayerViewControlsStyle = .none

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = controls
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// An AVPlayer with a published playhead, for previews with custom controls.
@MainActor
final class PlaybackModel: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var time = 0.0
    @Published private(set) var isPlaying = false
    /// Playback pauses when it reaches this time.
    var stopAt: Double?
    private var observer: Any?

    init() {
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] now in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = now.seconds.isFinite ? now.seconds : 0
                if let stopAt = self.stopAt, self.time >= stopAt {
                    self.player.pause()
                    self.stopAt = nil
                }
                self.isPlaying = self.player.rate != 0
            }
        }
    }

    func load(_ url: URL?) {
        player.pause()
        player.replaceCurrentItem(with: url.map { AVPlayerItem(url: $0) })
        time = 0
        isPlaying = false
        stopAt = nil
    }

    func seek(to seconds: Double) {
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func play(from start: Double? = nil, to end: Double? = nil) {
        if let start { seek(to: start) }
        stopAt = end
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }
}
