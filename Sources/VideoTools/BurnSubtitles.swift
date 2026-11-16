import SwiftUI
import KitCore

struct BurnSubtitlesView: View {
    enum Source: String, CaseIterable, Identifiable {
        case file, transcribe
        var id: String { rawValue }
        var title: String { self == .file ? "Subtitle file" : "Transcribe" }
    }

    @StateObject private var run = SingleRunModel()
    @State private var video: URL?
    @State private var info: MediaInfo?
    @State private var still: NSImage?
    @State private var loadError: String?
    @State private var source = Source.file
    @State private var subtitleFile: URL?
    @State private var cues: [SubtitleCue] = []
    @State private var localeID = SpeechCaptions.defaultLocaleID
    @State private var saveSRT = true
    @State private var style = CaptionStyle()

    private var canRun: Bool { info != nil && (source == .transcribe || !cues.isEmpty) }

    var body: some View {
        FFmpegGate {
            ToolLayout {
                if let video {
                    VStack(spacing: Theme.spacing) {
                        LoadedVideoBar(url: video, detail: info.map { VideoKit.formatTime($0.duration) } ?? "") { load(nil) }
                        preview.frame(maxWidth: .infinity, maxHeight: .infinity).card()
                        if let loadError { ErrorBanner(loadError) }
                    }
                } else {
                    DropZone(types: VideoKit.videoTypes, multiple: false, prompt: "Drop a video to caption") { load($0.first) }
                }
            } sidebar: {
                VStack(spacing: Theme.spacing) {
                    OptionsPanel("Captions") {
                        Picker("Source", selection: $source) {
                            ForEach(Source.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden()
                        if source == .file {
                            HStack {
                                Label(subtitleFile?.lastPathComponent ?? "No file chosen", systemImage: "captions.bubble")
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Choose…") { chooseSubtitles() }.controlSize(.small)
                            }.font(.callout)
                            if subtitleFile != nil { OptionNote("\(cues.count) captions") }
                        } else {
                            OptionRow("Language") {
                                Picker("Language", selection: $localeID) {
                                    ForEach(SpeechCaptions.locales, id: \.identifier) { Text(SpeechCaptions.name(of: $0)).tag($0.identifier) }
                                }.frame(maxWidth: 150)
                            }
                            OptionRow("Also save SRT file") { Toggle("Also save SRT file", isOn: $saveSRT).toggleStyle(.switch) }
                            OptionNote("Speech is transcribed on this Mac. Nothing is uploaded.")
                        }
                    }
                    OptionsPanel("Look") {
                        OptionRow("Size") {
                            Picker("Size", selection: $style.size) {
                                ForEach(CaptionStyle.Size.allCases) { Text($0.title).tag($0) }
                            }.pickerStyle(.segmented).fixedSize()
                        }
                        OptionRow("Position") {
                            Picker("Position", selection: $style.position) {
                                ForEach(CaptionStyle.Position.allCases) { Text($0.title).tag($0) }
                            }.pickerStyle(.segmented).fixedSize()
                        }
                        OptionRow("Style") {
                            Picker("Style", selection: $style.look) {
                                ForEach(CaptionStyle.Look.allCases) { Text($0.title).tag($0) }
                            }.fixedSize()
                        }
                    }
                    Spacer(minLength: 0)
                    RunCard(model: run, actionTitle: "Burn In", canRun: canRun) { burn() }
                }
                .disabled(video == nil)
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let still, let info {
            let size = info.displaySize
            let sample = cues.first?.text ?? "Your captions appear here"
            let stripHeight = CaptionRenderer.stripHeight(for: [sample], width: size.width, height: size.height, style: style)
            let strip = try? CaptionRenderer.strip(text: sample, width: size.width, height: size.height, stripHeight: stripHeight, style: style)
            let y = CaptionRenderer.overlayY(height: size.height, stripHeight: stripHeight, position: style.position)
            GeometryReader { geo in
                let fitted = VideoPreview.fit(ratio: CGFloat(size.width) / CGFloat(max(size.height, 1)), in: geo.size)
                let scale = fitted.width / CGFloat(max(size.width, 1))
                ZStack(alignment: .topLeading) {
                    Image(nsImage: still).resizable().frame(width: fitted.width, height: fitted.height)
                    if let strip {
                        Image(decorative: strip, scale: 1).resizable()
                            .frame(width: fitted.width, height: CGFloat(stripHeight) * scale)
                            .offset(y: CGFloat(y) * scale)
                    }
                }
                .frame(width: fitted.width, height: fitted.height)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        } else if loadError == nil {
            ProgressView()
        }
    }

    private func load(_ url: URL?) {
        run.reset()
        video = url
        info = nil
        still = nil
        loadError = nil
        subtitleFile = nil
        cues = []
        guard let url else { return }
        if let sibling = Subtitles.sibling(of: url) { useSubtitles(sibling) }
        Task {
            do {
                let probed = try await VideoKit.probeVideo(url)
                guard video == url else { return }
                info = probed
                let at = cues.first.map { $0.start + 0.1 } ?? min(1, probed.duration / 2)
                let frame = try await VideoPreview.still(url, at: min(at, max(probed.duration - 0.1, 0)))
                guard video == url else { return }
                still = frame
            } catch {
                guard video == url else { return }
                loadError = error.localizedDescription
            }
        }
    }

    private func chooseSubtitles() {
        guard let url = Files.pick(types: [.init(filenameExtension: "srt"), .init(filenameExtension: "vtt")].compactMap { $0 }, multiple: false).first else { return }
        useSubtitles(url)
    }

    private func useSubtitles(_ url: URL) {
        do {
            cues = try Subtitles.load(url)
            subtitleFile = url
            source = .file
            loadError = nil
        } catch {
            cues = []
            subtitleFile = nil
            loadError = error.localizedDescription
        }
    }

    private func burn() {
        guard let video, let info else { return }
        let (source, fileCues, localeID, saveSRT, style) = (source, cues, localeID, saveSRT, style)
        run.run(toolName: "Burn In Subtitles") { folder, report in
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            var outputs: [URL] = []
            var captions = fileCues
            if source == .transcribe {
                report("Preparing audio…", 0)
                guard info.hasAudio else { throw ToolError("This video has no sound to transcribe.") }
                captions = try await SpeechCaptions.transcribe(video: video, localeID: localeID, workFolder: work, duration: info.duration) {
                    report("Preparing audio…", $0)
                }
                if saveSRT {
                    let srt = Output.url(for: video, in: folder, ext: "srt")
                    try Subtitles.srt(captions).write(to: srt, atomically: true, encoding: .utf8)
                    outputs.append(srt)
                }
            }
            report("Drawing captions…", 0)
            let size = info.displaySize
            let track = try CaptionRenderer.writeTrack(cues: captions, width: size.width, height: size.height, style: style, into: work)
            let ext = ContainerChoice.same.ext(forInput: video.pathExtension)
            let output = Output.url(for: video, in: folder, suffix: " (Subtitled)", ext: ext)
            let args = VideoArgs.burnSubtitles(
                input: video.path, captionList: track.list.path, output: output.path, ext: ext,
                y: CaptionRenderer.overlayY(height: size.height, stripHeight: track.stripHeight, position: style.position),
                sourceAudio: info.audioCodec
            )
            try await FFmpeg.run(args, duration: info.duration) { report("Burning in…", $0) }
            return [output] + outputs
        }
    }
}
