import SwiftUI
import KitCore

struct ReplaceAudioView: View {
    @State private var audio: URL?
    @State private var loop = true
    @State private var originalVolume = 0.0
    @State private var isTargeted = false

    /// Container for the result: the video is copied, so keep its format when it can hold new audio.
    static func outputExt(forInput ext: String) -> String {
        let lower = ext.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm"].contains(lower) ? lower : "mkv"
    }

    var body: some View {
        BatchToolView(
            toolName: "Replace Audio", accepts: VideoKit.videoTypes, actionTitle: "Replace Audio",
            dropPrompt: "Drop the video to give new sound", canRun: audio != nil
        ) {
            OptionsPanel("New audio", subtitle: "An audio file, or a video to take the sound from") {
                VStack(spacing: 6) {
                    Label(audio?.lastPathComponent ?? "Drop audio here", systemImage: audio == nil ? "music.note" : "waveform")
                        .lineLimit(1).truncationMode(.middle)
                    Button(audio == nil ? "Choose Audio…" : "Change…") { choose(Files.pick(types: VideoKit.audioOrVideoTypes, multiple: false)) }
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(isTargeted ? Color.accentColor.opacity(0.15) : Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .fileDrop(isTargeted: $isTargeted, perform: choose)

                OptionRow("If it is shorter") {
                    Picker("If it is shorter", selection: $loop) {
                        Text("Loop to fit the video").tag(true)
                        Text("Play once, then silence").tag(false)
                    }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Original audio")
                        Spacer()
                        Text(originalVolume == 0 ? "Removed" : "\(Int((originalVolume * 100).rounded()))%").foregroundStyle(.secondary).monospacedDigit()
                    }.font(.callout)
                    Slider(value: $originalVolume, in: 0...1, step: 0.05)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                OptionNote("The picture is copied without re-encoding. New audio longer than the video is cut at the end of the video.")
            }
        } process: { job in
            guard let audio else { throw ToolError("Choose the new audio first.") }
            let info = try await VideoKit.probeVideo(job.input)
            guard try await FFmpeg.probe(audio).hasAudio else { throw ToolError("\(audio.lastPathComponent) has no audio track.") }
            let ext = Self.outputExt(forInput: job.input.pathExtension)
            let output = Output.url(for: job.input, in: job.outputFolder, ext: ext)
            let args = VideoArgs.replaceAudio(
                video: job.input.path, audio: audio.path, output: output.path, ext: ext, videoDuration: info.duration,
                loop: loop, originalVolume: originalVolume, videoHasAudio: info.hasAudio
            )
            try await FFmpeg.run(args, duration: info.duration, progress: job.progress)
            return [output]
        }
    }

    private func choose(_ urls: [URL]) {
        if let first = Files.expand(urls, types: VideoKit.audioOrVideoTypes).first { audio = first }
    }
}
