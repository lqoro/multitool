import SwiftUI
import KitCore

struct ConvertAudioView: View {
    @State private var format = AudioFormat.mp3
    @State private var bitrate = AudioArgs.defaultBitrate
    /// nil keeps each file's own sample rate.
    @State private var sampleRate: Int?

    var body: some View {
        FFmpegGate {
            BatchToolView(
                toolName: "Convert Audio", accepts: [.audio], actionTitle: "Convert",
                dropPrompt: "Drop audio files or a folder"
            ) {
                OptionsPanel {
                    OptionRow("Format") {
                        Picker("Format", selection: $format) {
                            ForEach(AudioFormat.allCases) { Text($0.label).tag($0) }
                        }
                        .fixedSize()
                    }
                    if format.hasBitrate {
                        OptionRow("Bitrate") { BitratePicker(bitrate: $bitrate) }
                    }
                    OptionRow("Sample rate") {
                        Picker("Sample rate", selection: $sampleRate) {
                            Text("Original").tag(Int?.none)
                            ForEach(AudioArgs.sampleRates(for: format), id: \.self) { rate in
                                Text(String(format: "%g kHz", Double(rate) / 1000)).tag(Int?.some(rate))
                            }
                        }
                        .fixedSize()
                        .onChange(of: format) { _, newFormat in
                            if let rate = sampleRate, !AudioArgs.sampleRates(for: newFormat).contains(rate) { sampleRate = nil }
                        }
                    }
                    OptionNote(format.hasBitrate
                        ? "Higher bitrates sound better and make larger files. 192 kbps suits most music; 128 kbps is fine for speech."
                        : "Lossless. 24-bit sources stay 24-bit; everything else is saved as 16-bit.")
                }
            } process: { job in
                [try await AudioJobs.convert(job.input, into: job.outputFolder, format: format, bitrate: bitrate, sampleRate: sampleRate, progress: job.progress)]
            }
        }
    }
}
