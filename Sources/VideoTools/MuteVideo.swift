import SwiftUI
import KitCore

struct MuteVideoView: View {
    var body: some View {
        BatchToolView(toolName: "Mute Video", accepts: VideoKit.videoTypes, actionTitle: "Mute", dropPrompt: "Drop videos or a folder") {
            OptionsPanel("Mute") {
                OptionNote("Removes every audio track. The picture is copied as is, so it is quick and loses no quality. Copies keep the original format.")
            }
        } process: { job in
            let info = try await VideoKit.probeVideo(job.input)
            let output = Output.url(for: job.input, in: job.outputFolder)
            try await FFmpeg.run(VideoArgs.mute(input: job.input.path, output: output.path), duration: info.duration, progress: job.progress)
            return [output]
        }
    }
}
