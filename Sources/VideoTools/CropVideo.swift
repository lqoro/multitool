import SwiftUI
import KitCore

struct CropVideoView: View {
    @StateObject private var playback = PlaybackModel()
    @StateObject private var run = SingleRunModel()
    @State private var url: URL?
    @State private var info: MediaInfo?
    @State private var playable = true
    @State private var still: NSImage?
    @State private var loadError: String?
    @State private var orientation = Orientation()
    @State private var crop = CropMath.full
    @State private var aspect = CropAspect.free
    @State private var container = ContainerChoice.same

    /// Picture size after rotation metadata and the chosen turn.
    private var oriented: (width: Int, height: Int) {
        guard let size = info?.displaySize else { return (0, 0) }
        return orientation.swapsSides ? (size.height, size.width) : (size.width, size.height)
    }
    private var pictureAspect: CGFloat { oriented.height > 0 ? CGFloat(oriented.width) / CGFloat(oriented.height) : 16.0 / 9 }
    private var outputSize: (w: Int, h: Int) {
        let box = VideoArgs.pixelCrop(crop, width: oriented.width, height: oriented.height)
        return (box.w, box.h)
    }

    var body: some View {
        FFmpegGate {
            ToolLayout {
                if let url {
                    VStack(spacing: Theme.spacing) {
                        LoadedVideoBar(url: url, detail: info.map { "\($0.displaySize.width) × \($0.displaySize.height)" } ?? "") { load(nil) }
                        canvas.frame(maxWidth: .infinity, maxHeight: .infinity).card()
                        if playable, info != nil { transport }
                        if let loadError { ErrorBanner(loadError) }
                    }
                } else {
                    DropZone(types: VideoKit.videoTypes, multiple: false, prompt: "Drop a video to crop or rotate") { load($0.first) }
                }
            } sidebar: {
                VStack(spacing: Theme.spacing) {
                    OptionsPanel("Crop", subtitle: info == nil ? nil : "Result: \(outputSize.w) × \(outputSize.h)") {
                        OptionRow("Aspect ratio") {
                            Picker("Aspect ratio", selection: $aspect) {
                                ForEach(CropAspect.allCases) { Text($0.title).tag($0) }
                            }.fixedSize()
                        }
                        Button("Reset Crop") { crop = CropMath.fitted(aspect, pictureAspect: pictureAspect) }.controlSize(.small)
                        OptionNote("Drag the corners to crop and drag inside the frame to move it.")
                    }
                    OptionsPanel("Rotate & flip") {
                        HStack {
                            Button { turn(clockwise: false) } label: { Label("Left", systemImage: "rotate.left") }
                            Button { turn(clockwise: true) } label: { Label("Right", systemImage: "rotate.right") }
                        }
                        HStack {
                            Button { flip(horizontal: true) } label: { Label("Flip H", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                            Button { flip(horizontal: false) } label: { Label("Flip V", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down") }
                        }
                    }
                    OptionsPanel("Output") {
                        OptionRow("Format") {
                            Picker("Format", selection: $container) {
                                ForEach(ContainerChoice.allCases) { Text($0.title).tag($0) }
                            }.fixedSize()
                        }
                    }
                    Spacer(minLength: 0)
                    RunCard(model: run, actionTitle: "Export", canRun: info != nil && (!orientation.isIdentity || crop != CropMath.full)) { export() }
                }
                .disabled(url == nil)
            }
            .onChange(of: aspect) { crop = CropMath.fitted(aspect, pictureAspect: pictureAspect) }
        }
    }

    private var canvas: some View {
        GeometryReader { geo in
            let size = VideoPreview.fit(ratio: pictureAspect, in: geo.size)
            ZStack {
                OrientedPlayerView(player: playback.player, still: playable ? nil : still, orientation: orientation)
                    .frame(width: size.width, height: size.height)
                if info != nil {
                    CropOverlay(crop: $crop, aspect: aspect, pictureAspect: pictureAspect)
                        .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var transport: some View {
        HStack {
            Button { playback.isPlaying ? playback.pause() : playback.play() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
            }
            Slider(value: Binding(get: { playback.time }, set: { playback.seek(to: $0) }), in: 0...max(info?.duration ?? 1, 0.1))
            Text(VideoKit.formatTime(playback.time)).monospacedDigit().foregroundStyle(.secondary)
        }
        .card(padding: 10)
    }

    private func turn(clockwise: Bool) {
        orientation = orientation.rotated(clockwise: clockwise)
        crop = CropMath.fitted(aspect, pictureAspect: pictureAspect)
    }

    /// Mirrors the crop frame with the picture so it keeps covering the same content.
    private func flip(horizontal: Bool) {
        if horizontal {
            orientation.flipH.toggle()
            crop.origin.x = 1 - crop.maxX
        } else {
            orientation.flipV.toggle()
            crop.origin.y = 1 - crop.maxY
        }
    }

    private func load(_ newURL: URL?) {
        run.reset()
        url = newURL
        info = nil
        still = nil
        loadError = nil
        orientation = Orientation()
        playback.load(nil)
        guard let newURL else { return }
        Task {
            do {
                let probed = try await VideoKit.probeVideo(newURL)
                guard url == newURL else { return }
                info = probed
                crop = CropMath.fitted(aspect, pictureAspect: pictureAspect)
                let canPlay = await VideoPreview.isPlayable(newURL)
                guard url == newURL else { return }
                playable = canPlay
                if canPlay {
                    playback.load(newURL)
                } else {
                    let frame = try await VideoPreview.still(newURL, at: min(1, probed.duration / 2))
                    guard url == newURL else { return }
                    still = frame
                }
            } catch {
                guard url == newURL else { return }
                loadError = error.localizedDescription
            }
        }
    }

    private func export() {
        guard let url, let info else { return }
        let (orientation, crop, size, ext) = (orientation, crop, oriented, container.ext(forInput: url.pathExtension))
        playback.pause()
        run.run(toolName: "Crop & Rotate Video") { folder, report in
            let output = Output.url(for: url, in: folder, suffix: " (Cropped)", ext: ext)
            let args = VideoArgs.cropRotate(
                input: url.path, output: output.path, ext: ext, orientation: orientation, crop: crop,
                orientedWidth: size.width, orientedHeight: size.height, sourceAudio: info.audioCodec
            )
            try await FFmpeg.run(args, duration: info.duration) { report("Exporting…", $0) }
            return [output]
        }
    }
}

/// Dimmed surround, frame, and four corner handles over the preview.
private struct CropOverlay: View {
    @Binding var crop: CGRect
    let aspect: CropAspect
    let pictureAspect: CGFloat
    @State private var dragStart: CGRect?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let frame = CGRect(x: crop.minX * w, y: crop.minY * h, width: crop.width * w, height: crop.height * h)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRect(frame)
                }
                .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                Rectangle().strokeBorder(Color.white, lineWidth: 1.5)
                    .background(Color.white.opacity(0.001))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .gesture(DragGesture().onChanged { value in
                        let base = dragStart ?? crop
                        dragStart = base
                        crop = CropMath.moved(base, by: CGSize(width: value.translation.width / w, height: value.translation.height / h))
                    }.onEnded { _ in dragStart = nil })
                ForEach(CropMath.Corner.allCases, id: \.self) { corner in
                    let point = position(of: corner, in: frame)
                    Circle().fill(Color.white).frame(width: 14, height: 14).shadow(radius: 2)
                        .position(point)
                        .gesture(DragGesture(coordinateSpace: .named("crop")).onChanged { value in
                            let target = CGPoint(x: value.location.x / w, y: value.location.y / h)
                            crop = CropMath.resized(crop, corner: corner, to: target, aspect: aspect, pictureAspect: pictureAspect)
                        })
                }
            }
            .coordinateSpace(name: "crop")
        }
    }

    private func position(of corner: CropMath.Corner, in frame: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: CGPoint(x: frame.minX, y: frame.minY)
        case .topRight: CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeft: CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomRight: CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }
}
