import SwiftUI
import KitCore

struct MergeVideosView: View {
    /// 0 matches the first clip; otherwise the length of the shorter side.
    @State private var shortSide = 0

    /// Output size: the first clip's own size, or a 16:9 / 9:16 frame with the chosen shorter side.
    static func targetSize(firstWidth: Int, firstHeight: Int, shortSide: Int) -> (width: Int, height: Int) {
        guard shortSide > 0 else { return (VideoKit.even(firstWidth), VideoKit.even(firstHeight)) }
        let longSide = VideoKit.even(shortSide * 16 / 9)
        return firstHeight > firstWidth ? (shortSide, longSide) : (longSide, shortSide)
    }

    var body: some View {
        BatchToolView(
            toolName: "Merge Videos", accepts: VideoKit.videoTypes, actionTitle: "Merge", dropPrompt: "Drop two or more videos"
        ) {
            OptionsPanel {
                OptionRow("Resolution") {
                    Picker("Resolution", selection: $shortSide) {
                        Text("Match first clip").tag(0)
                        Text("4K").tag(2160)
                        Text("1080p").tag(1080)
                        Text("720p").tag(720)
                    }.fixedSize()
                }
                OptionNote("The result is one H.264 MP4. Clips with a different shape get black bars, so nothing is stretched or cut off.")
            }
        } processAll: { urls, folder, progress in
            var infos: [MediaInfo] = []
            for url in urls { infos.append(try await VideoKit.probeVideo(url)) }
            let first = infos[0].displaySize
            let size = Self.targetSize(firstWidth: first.width, firstHeight: first.height, shortSide: shortSide)
            let fps = infos[0].fps > 0 ? min(infos[0].fps, 60) : 30
            let output = Output.uniqueURL(in: folder, name: "Merged Video", ext: "mp4")
            let args = VideoArgs.merge(
                inputs: urls.map(\.path), clips: infos.map { MergeClip(hasAudio: $0.hasAudio, duration: $0.duration) },
                output: output.path, width: size.width, height: size.height, fps: fps
            )
            try await FFmpeg.run(args, duration: infos.reduce(0) { $0 + $1.duration }, progress: progress)
            return [output]
        }
    }
}
