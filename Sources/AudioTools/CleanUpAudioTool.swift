import SwiftUI
import KitCore

struct CleanUpAudioView: View {
    @State private var options = CleanupOptions()

    var body: some View {
        FFmpegGate {
            BatchToolView(
                toolName: "Clean Up Audio", accepts: AudioTypes.audioOrVideo, actionTitle: "Clean Up",
                dropPrompt: "Drop recordings or videos"
            ) {
                OptionsPanel("Noise reduction", subtitle: "For steady noise such as fans, hum and room tone") {
                    Picker("Strength", selection: $options.strength) {
                        ForEach(NoiseStrength.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    OptionNote(strengthNote)
                }
                OptionsPanel("Extras") {
                    OptionRow("Cut rumble and hiss") { Toggle("Cut rumble and hiss", isOn: $options.cutRumbleAndHiss) }
                    OptionRow("Even out loudness") { Toggle("Even out loudness", isOn: $options.evenLoudness) }
                    OptionRow("Remove silences") { Toggle("Remove silences", isOn: $options.removeSilences) }
                    OptionNote("Loudness is set to \(AudioArgs.targetLoudness) LUFS, the usual podcast level. Silences are only removed from audio files; in videos the picture is copied untouched and stays in sync.")
                }
            } process: { job in
                [try await AudioJobs.cleanUp(job.input, into: job.outputFolder, options: options, progress: job.progress)]
            }
        }
    }

    private var strengthNote: String {
        switch options.strength {
        case .light: "Gentle. Best when the noise is faint."
        case .medium: "A good starting point for most recordings."
        case .strong: "For noisy rooms. Voices can sound a little processed."
        }
    }
}
