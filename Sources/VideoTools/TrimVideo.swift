import SwiftUI
import KitCore

enum TrimMath {
    static let minimumLength = 0.1

    /// Keeps start < end inside 0...duration with at least `minimumLength` between them.
    /// `movingStart` says which edge the user is changing; the other stays put where possible.
    static func clamp(start: Double, end: Double, duration: Double, movingStart: Bool) -> (start: Double, end: Double) {
        guard duration > minimumLength else { return (0, max(duration, 0)) }
        var s = min(max(start, 0), duration), e = min(max(end, 0), duration)
        if e - s < minimumLength {
            if movingStart { s = max(e - minimumLength, 0); e = max(e, s + minimumLength) } else { e = min(s + minimumLength, duration); s = min(s, e - minimumLength) }
        }
        return (s, e)
    }
}

struct TrimVideoView: View {
    @StateObject private var playback = PlaybackModel()
    @StateObject private var run = SingleRunModel()
    @State private var url: URL?
    @State private var info: MediaInfo?
    @State private var playable = true
    @State private var still: NSImage?
    @State private var loadError: String?
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var startText = ""
    @State private var endText = ""
    @State private var exact = false

    private var duration: Double { info?.duration ?? 0 }

    var body: some View {
        FFmpegGate {
            ToolLayout {
                if let url {
                    VStack(spacing: Theme.spacing) {
                        LoadedVideoBar(url: url, detail: VideoKit.formatTime(duration)) { load(nil) }
                        preview.frame(maxWidth: .infinity, maxHeight: .infinity).card(padding: 0)
                        if duration > 0 { timeline.card() }
                        if let loadError { ErrorBanner(loadError) }
                    }
                } else {
                    DropZone(types: VideoKit.videoTypes, multiple: false, prompt: "Drop a video to trim") { load($0.first) }
                }
            } sidebar: {
                VStack(spacing: Theme.spacing) {
                    OptionsPanel("Keep", subtitle: duration > 0 ? "\(VideoKit.formatTime(end - start)) of \(VideoKit.formatTime(duration))" : nil) {
                        OptionRow("Start") { timeField($startText, isStart: true) }
                        OptionRow("End") { timeField($endText, isStart: false) }
                        if playable {
                            HStack {
                                Button("Start to Playhead") { set(start: playback.time, end: end, movingStart: true) }
                                Button("End to Playhead") { set(start: start, end: playback.time, movingStart: false) }
                            }.controlSize(.small)
                            Button(playback.isPlaying ? "Pause" : "Play Selection") {
                                playback.isPlaying ? playback.pause() : playback.play(from: start, to: end)
                            }.controlSize(.small)
                        }
                        OptionRow("Exact cut") { Toggle("Exact cut", isOn: $exact).toggleStyle(.switch) }
                        OptionNote(exact
                            ? "The video is re-encoded as MP4 (H.264) so the cut starts exactly where you set it. This takes longer."
                            : "The video is copied without re-encoding, so quality is unchanged. The clip may start a little before your start time (up to a few seconds), because cuts snap back to the previous keyframe. Turn on Exact cut to avoid that.")
                    }
                    Spacer(minLength: 0)
                    RunCard(model: run, actionTitle: "Trim", canRun: url != nil && duration > 0 && end - start >= TrimMath.minimumLength) { trim() }
                }
                .disabled(url == nil)
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if playable {
            PlayerSurface(player: playback.player, controls: .inline)
        } else if let still {
            VStack {
                Image(nsImage: still).resizable().scaledToFit()
                OptionNote("This format can't be played here. Type the start and end times instead.")
            }.padding()
        } else {
            ProgressView()
        }
    }

    private var timeline: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = { (t: Double) in CGFloat(t / duration) * width }
            let time = { (px: CGFloat) in Double(min(max(px, 0), width) / width) * duration }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12)).frame(height: 8)
                Rectangle().fill(Color.accentColor.opacity(0.45))
                    .frame(width: max(x(end) - x(start), 1), height: 8).offset(x: x(start))
                if playable {
                    Rectangle().fill(Color.primary).frame(width: 2, height: 26).offset(x: x(playback.time) - 1)
                }
                handle.offset(x: x(start) - 6)
                    .gesture(DragGesture(coordinateSpace: .named("timeline")).onChanged { set(start: time($0.location.x), end: end, movingStart: true) })
                handle.offset(x: x(end) - 6)
                    .gesture(DragGesture(coordinateSpace: .named("timeline")).onChanged { set(start: start, end: time($0.location.x), movingStart: false) })
            }
            .frame(height: 30)
            .contentShape(Rectangle())
            .onTapGesture { location in if playable { playback.seek(to: time(location.x)) } }
            .coordinateSpace(name: "timeline")
        }
        .frame(height: 30)
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor).frame(width: 12, height: 28)
            .shadow(radius: 1).accessibilityLabel("Trim handle")
    }

    private func timeField(_ text: Binding<String>, isStart: Bool) -> some View {
        TextField("0:00", text: text)
            .frame(width: 90).multilineTextAlignment(.trailing)
            .onSubmit {
                guard let value = VideoKit.parseTime(text.wrappedValue) else { syncText(); return }
                isStart ? set(start: value, end: end, movingStart: true) : set(start: start, end: value, movingStart: false)
            }
    }

    private func set(start newStart: Double, end newEnd: Double, movingStart: Bool) {
        let range = TrimMath.clamp(start: newStart, end: newEnd, duration: duration, movingStart: movingStart)
        start = range.start
        end = range.end
        syncText()
        if playable { playback.seek(to: movingStart ? start : end) }
    }

    private func syncText() {
        startText = VideoKit.formatTime(start)
        endText = VideoKit.formatTime(end)
    }

    private func load(_ newURL: URL?) {
        run.reset()
        url = newURL
        info = nil
        still = nil
        loadError = nil
        playback.load(nil)
        guard let newURL else { return }
        Task {
            do {
                let probed = try await VideoKit.probeVideo(newURL)
                guard url == newURL else { return }
                info = probed
                start = 0
                end = probed.duration
                syncText()
                let canPlay = await VideoPreview.isPlayable(newURL)
                guard url == newURL else { return }
                playable = canPlay
                if canPlay {
                    playback.load(newURL)
                } else {
                    let frame = try await VideoPreview.still(newURL, at: 0)
                    guard url == newURL else { return }
                    still = frame
                }
            } catch {
                guard url == newURL else { return }
                loadError = error.localizedDescription
            }
        }
    }

    private func trim() {
        guard let url else { return }
        let (s, e, total, exact) = (start, end, duration, exact)
        playback.pause()
        run.run(toolName: "Trim Video") { folder, report in
            let output = exact ? Output.url(for: url, in: folder, suffix: " (Trimmed)", ext: "mp4") : Output.url(for: url, in: folder, suffix: " (Trimmed)")
            try await FFmpeg.run(VideoArgs.trim(input: url.path, output: output.path, start: s, end: e, exact: exact), duration: min(e - s, total)) {
                report("Trimming…", $0)
            }
            return [output]
        }
    }
}
