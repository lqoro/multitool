import SwiftUI
import KitCore

struct VideoToGIFView: View {
    @State private var fps = 15
    @State private var width = 480
    @State private var loopForever = true
    @State private var partOnly = false
    @State private var startText = "0"
    @State private var durationText = "5"

    private var range: (start: Double, duration: Double)? {
        guard let start = VideoKit.parseTime(startText), let duration = VideoKit.parseTime(durationText), duration > 0 else { return nil }
        return (start, duration)
    }

    var body: some View {
        BatchToolView(
            toolName: "Video to GIF", accepts: VideoKit.videoTypes, actionTitle: "Convert",
            dropPrompt: "Drop videos or a folder", canRun: !partOnly || range != nil
        ) {
            OptionsPanel {
                OptionRow("Frame rate") {
                    Picker("Frame rate", selection: $fps) {
                        ForEach([10, 15, 24], id: \.self) { Text("\($0) fps").tag($0) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                OptionRow("Width") {
                    Picker("Width", selection: $width) {
                        ForEach([320, 480, 640], id: \.self) { Text("\($0) px").tag($0) }
                        Text("Original").tag(0)
                    }.fixedSize()
                }
                OptionRow("Loop forever") { Toggle("Loop forever", isOn: $loopForever).toggleStyle(.switch) }
                OptionRow("Convert only part") { Toggle("Convert only part", isOn: $partOnly).toggleStyle(.switch) }
                if partOnly {
                    OptionRow("Start") { TextField("0:00", text: $startText).frame(width: 80).multilineTextAlignment(.trailing) }
                    OptionRow("Duration (s)") { TextField("5", text: $durationText).frame(width: 80).multilineTextAlignment(.trailing) }
                    if range == nil { OptionNote("Enter a start like 12.5 or 1:23 and a duration above zero.") }
                }
                OptionNote("Smaller widths and lower frame rates make smaller GIFs. Videos are never enlarged.")
            }
        } process: { job in
            let info = try await VideoKit.probeVideo(job.input)
            let part = partOnly ? range : nil
            if let part, part.start >= info.duration {
                throw ToolError("The start time is past the end of this video (\(VideoKit.formatTime(info.duration))).")
            }
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "gif")
            let args = VideoArgs.gif(input: job.input.path, output: output.path, fps: fps, width: width == 0 ? nil : width, loopForever: loopForever, range: part)
            let length = part.map { min($0.duration, info.duration - $0.start) } ?? info.duration
            try await FFmpeg.run(args, duration: length, progress: job.progress)
            return [output]
        }
    }
}
