import SwiftUI
import KitCore

struct CompressVideoView: View {
    @State private var quality = VideoQuality.balanced
    @State private var codec = VideoCodec.h264
    @State private var maxSide = 0
    @State private var removeAudio = false
    @State private var hardware = false

    var body: some View {
        BatchToolView(toolName: "Compress Video", accepts: VideoKit.videoTypes, actionTitle: "Compress", dropPrompt: "Drop videos or a folder") {
            OptionsPanel {
                OptionRow("Quality") {
                    Picker("Quality", selection: $quality) {
                        ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                OptionRow("Format") {
                    Picker("Format", selection: $codec) {
                        ForEach(VideoCodec.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                OptionRow("Maximum size") {
                    Picker("Maximum size", selection: $maxSide) {
                        Text("Original").tag(0)
                        Text("1080p").tag(1080)
                        Text("720p").tag(720)
                        Text("480p").tag(480)
                    }.fixedSize()
                }
                OptionRow("Remove audio") { Toggle("Remove audio", isOn: $removeAudio).toggleStyle(.switch) }
                OptionRow("Hardware encoder") { Toggle("Hardware encoder", isOn: $hardware).toggleStyle(.switch) }
                OptionNote(codec == .hevc
                    ? "HEVC gives roughly half the size of H.264 but may not play on older devices."
                    : "H.264 plays everywhere.")
                OptionNote(hardware
                    ? "The hardware encoder is much faster; files come out somewhat larger."
                    : "Videos are never enlarged. Results are MP4.")
            }
        } process: { job in
            let info = try await VideoKit.probeVideo(job.input)
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "mp4")
            let args = VideoArgs.compress(
                input: job.input.path, output: output.path, codec: codec, quality: quality,
                maxShortSide: maxSide == 0 ? nil : maxSide, removeAudio: removeAudio, hardware: hardware
            )
            try await FFmpeg.run(args, duration: info.duration, progress: job.progress)
            Stats.shared.recordSavings(inputBytes: Files.size(job.input), outputBytes: Files.size(output))
            return [output]
        }
    }
}
