import SwiftUI
import KitCore

struct ChangeSpeedView: View {
    static let range = 0.25...4.0
    static let presets: [Double] = [0.25, 0.5, 0.75, 1.25, 1.5, 2, 3, 4]

    @StateObject private var model = BatchModel()
    @State private var speed = 2.0
    @State private var keepPitch = true
    @State private var mute = false
    @State private var container = ContainerChoice.same
    @State private var selectedDuration: Double?

    var body: some View {
        BatchToolView(
            toolName: "Change Speed", accepts: VideoKit.videoTypes, actionTitle: "Change Speed",
            dropPrompt: "Drop videos or a folder", canRun: abs(speed - 1) > 0.001, model: model
        ) {
            OptionsPanel("Speed", subtitle: lengthNote) {
                HStack {
                    Slider(value: $speed, in: Self.range, step: 0.05)
                    Text("\(VideoArgs.fmt(speed))x").monospacedDigit().frame(width: 48, alignment: .trailing)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(Self.presets, id: \.self) { preset in
                        Button("\(VideoArgs.fmt(preset))x") { speed = preset }
                            .buttonStyle(.bordered)
                            .tint(abs(speed - preset) < 0.001 ? .accentColor : nil)
                            .controlSize(.small)
                    }
                }
                OptionRow("Keep original pitch") { Toggle("Keep original pitch", isOn: $keepPitch).toggleStyle(.switch).disabled(mute) }
                OptionRow("Mute audio") { Toggle("Mute audio", isOn: $mute).toggleStyle(.switch) }
                OptionRow("Format") {
                    Picker("Format", selection: $container) {
                        ForEach(ContainerChoice.allCases) { Text($0.title).tag($0) }
                    }.fixedSize()
                }
                if abs(speed - 1) <= 0.001 { OptionNote("Pick a speed other than 1x.") }
            }
        } process: { job in
            let info = try await VideoKit.probeVideo(job.input)
            let ext = container.ext(forInput: job.input.pathExtension)
            let output = Output.url(for: job.input, in: job.outputFolder, suffix: " (\(VideoArgs.fmt(speed))x)", ext: ext)
            let args = VideoArgs.speed(
                input: job.input.path, output: output.path, ext: ext, speed: speed, keepPitch: keepPitch, mute: mute,
                sampleRate: info.hasAudio ? (VideoKit.audioSampleRate(info) ?? 48000) : nil
            )
            try await FFmpeg.run(args, duration: info.duration / speed, progress: job.progress)
            return [output]
        }
        .task(id: model.selectedURL) {
            selectedDuration = nil
            guard let url = model.selectedURL else { return }
            selectedDuration = try? await FFmpeg.probe(url).duration
        }
    }

    private var lengthNote: String? {
        guard let selectedDuration, selectedDuration > 0 else { return nil }
        return "\(VideoKit.formatTime(selectedDuration)) becomes \(VideoKit.formatTime(selectedDuration / speed))"
    }
}
