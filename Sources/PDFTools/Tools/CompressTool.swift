import SwiftUI
import KitCore

struct CompressTool: View {
    @State private var quality = CompressQuality.medium
    @State private var keepText = true

    var body: some View {
        BatchToolView(toolName: "Compress PDF", accepts: [.pdf], actionTitle: "Compress", dropPrompt: "Drop PDFs") {
            OptionsPanel {
                Picker("Quality", selection: $quality) {
                    ForEach(CompressQuality.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                OptionNote("\(quality.note) Images are kept at about \(quality.dpi) dpi.")
                OptionRow("Keep text selectable") { Toggle("", isOn: $keepText).toggleStyle(.switch) }
                OptionNote(keepText
                    ? "Only the images are recompressed, so text can still be searched and copied."
                    : "Each page becomes one picture. Smallest for scans, but text can no longer be selected.")
                OptionNote("A PDF that cannot be made smaller is saved unchanged.")
            }
        } process: { job in
            let quality = quality, keepText = keepText
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "pdf")
            let inputSize = fileSize(job.input)
            try await offMain {
                try PDFCompress.compressFile(job.input, to: output, quality: quality, keepText: keepText, progress: job.progress)
            }
            Stats.shared.recordSavings(inputBytes: inputSize, outputBytes: fileSize(output))
            return [output]
        }
    }
}
