import SwiftUI
import KitCore

struct ResizeVideoView: View {
    struct Preset: Identifiable, Hashable {
        let name: String
        let width: Int
        let height: Int
        var id: String { name }
    }
    static let presets = [
        Preset(name: "4K", width: 3840, height: 2160),
        Preset(name: "1080p", width: 1920, height: 1080),
        Preset(name: "720p", width: 1280, height: 720),
        Preset(name: "480p", width: 854, height: 480),
        Preset(name: "Square", width: 1080, height: 1080),
        Preset(name: "Vertical", width: 1080, height: 1920),
    ]

    @State private var presetName = "1080p"
    @State private var customWidth = 1280
    @State private var customHeight = 720
    @State private var keepAspect = true
    @State private var mode = ResizeMode.fit
    @State private var container = ContainerChoice.same

    private var target: (width: Int, height: Int)? {
        if let preset = Self.presets.first(where: { $0.name == presetName }) {
            return (VideoKit.even(preset.width), VideoKit.even(preset.height))
        }
        guard (16...8192).contains(customWidth), (16...8192).contains(customHeight) else { return nil }
        return (VideoKit.even(customWidth), VideoKit.even(customHeight))
    }

    var body: some View {
        BatchToolView(
            toolName: "Resize Video", accepts: VideoKit.videoTypes, actionTitle: "Resize",
            dropPrompt: "Drop videos or a folder", canRun: target != nil
        ) {
            OptionsPanel("Size", subtitle: target.map { "\($0.width) × \($0.height)" } ?? "Enter a width and height from 16 to 8192") {
                OptionRow("Preset") {
                    Picker("Preset", selection: $presetName) {
                        ForEach(Self.presets) { Text($0.name).tag($0.name) }
                        Divider()
                        Text("Custom").tag("Custom")
                    }.fixedSize()
                }
                if presetName == "Custom" {
                    OptionRow("Width") { TextField("Width", value: $customWidth, format: .number.grouping(.never)).frame(width: 80).multilineTextAlignment(.trailing) }
                    OptionRow("Height") { TextField("Height", value: $customHeight, format: .number.grouping(.never)).frame(width: 80).multilineTextAlignment(.trailing) }
                    OptionNote("Odd sizes are rounded down to the nearest even number.")
                }
                OptionRow("Keep aspect ratio") { Toggle("Keep aspect ratio", isOn: $keepAspect).toggleStyle(.switch) }
                if keepAspect {
                    OptionRow("Fit") {
                        Picker("Fit", selection: $mode) {
                            Text("Fit within size").tag(ResizeMode.fit)
                            Text("Add black bars").tag(ResizeMode.bars)
                            Text("Crop to fill").tag(ResizeMode.fill)
                        }.fixedSize()
                    }
                } else {
                    OptionNote("The picture is stretched to the exact size.")
                }
                OptionRow("Format") {
                    Picker("Format", selection: $container) {
                        ForEach(ContainerChoice.allCases) { Text($0.title).tag($0) }
                    }.fixedSize()
                }
            }
        } process: { job in
            guard let target else { throw ToolError("Enter a valid size.") }
            let info = try await VideoKit.probeVideo(job.input)
            let ext = container.ext(forInput: job.input.pathExtension)
            let output = Output.url(for: job.input, in: job.outputFolder, ext: ext)
            let args = VideoArgs.resize(
                input: job.input.path, output: output.path, ext: ext, width: target.width, height: target.height,
                mode: keepAspect ? mode : .stretch, sourceAudio: info.audioCodec
            )
            try await FFmpeg.run(args, duration: info.duration, progress: job.progress)
            return [output]
        }
    }
}
