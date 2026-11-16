import SwiftUI
import KitCore

struct ExtractAudioView: View {
    @State private var format = AudioFormat.m4a
    @State private var bitrate = AudioArgs.defaultBitrate

    var body: some View {
        FFmpegGate {
            BatchToolView(
                toolName: "Extract Audio", accepts: AudioTypes.video, actionTitle: "Extract",
                dropPrompt: "Drop videos or a folder"
            ) {
                OptionsPanel {
                    OptionRow("Format") {
                        Picker("Format", selection: $format) {
                            ForEach(AudioFormat.extractChoices) { Text($0.label).tag($0) }
                        }
                        .fixedSize()
                    }
                    if format.hasBitrate {
                        OptionRow("Bitrate") { BitratePicker(bitrate: $bitrate) }
                    }
                    OptionNote(note)
                }
            } process: { job in
                [try await AudioJobs.extract(job.input, into: job.outputFolder, format: format, bitrate: bitrate, progress: job.progress)]
            }
        }
    }

    private var note: String {
        switch format {
        case .m4a: "If the video already has AAC sound it is copied as is, with no quality loss. Otherwise it is encoded at the chosen bitrate."
        case .mp3: "If the video already has MP3 sound it is copied as is. Otherwise it is encoded at the chosen bitrate."
        case .flac: "Lossless, at roughly half the size of WAV."
        default: "Uncompressed. Largest files, best for editing."
        }
    }
}

struct BitratePicker: View {
    @Binding var bitrate: Int

    var body: some View {
        Picker("Bitrate", selection: $bitrate) {
            ForEach(AudioArgs.bitrates, id: \.self) { Text("\($0) kbps").tag($0) }
        }
        .fixedSize()
    }
}
