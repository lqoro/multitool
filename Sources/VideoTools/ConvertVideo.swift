import SwiftUI
import KitCore

struct ConvertVideoView: View {
    @State private var ext = "mp4"
    @State private var codec = VideoCodec.h264
    @State private var quality = VideoQuality.high
    @State private var copyStreams = true

    var body: some View {
        BatchToolView(toolName: "Convert Video", accepts: VideoKit.videoTypes, actionTitle: "Convert", dropPrompt: "Drop videos or a folder") {
            OptionsPanel {
                OptionRow("Convert to") {
                    Picker("Convert to", selection: $ext) {
                        Text("MP4").tag("mp4")
                        Text("MOV").tag("mov")
                        Text("WebM").tag("webm")
                        Text("M4V").tag("m4v")
                    }.fixedSize()
                }
                if ext != "webm" {
                    OptionRow("Video codec") {
                        Picker("Video codec", selection: $codec) {
                            ForEach(VideoCodec.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).fixedSize()
                    }
                }
                OptionRow("Quality") {
                    Picker("Quality", selection: $quality) {
                        ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                OptionRow("Copy streams when possible") { Toggle("Copy streams", isOn: $copyStreams).toggleStyle(.switch) }
                OptionNote(ext == "webm"
                    ? "WebM is written with VP9 video and Opus audio."
                    : "When the original codecs already suit the new format they are copied as is: fast, with no quality loss. Codec and quality then only apply to files that need re-encoding.")
            }
        } process: { job in
            let info = try await VideoKit.probeVideo(job.input)
            let output = Output.url(for: job.input, in: job.outputFolder, ext: ext)
            let args = VideoArgs.convert(
                input: job.input.path, output: output.path, ext: ext, codec: codec, quality: quality,
                copyWhenPossible: copyStreams, sourceVideo: info.videoCodec, sourceAudio: info.audioCodec
            )
            try await FFmpeg.run(args, duration: info.duration, progress: job.progress)
            return [output]
        }
    }
}
