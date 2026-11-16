import KitCore
import SwiftUI

struct ConvertTool: View {
    @State private var format: ImageFormat = .jpeg
    @State private var quality = 0.85
    @State private var keepMetadata = true
    @State private var canWriteWebP = true

    var body: some View {
        let format = format, quality = quality, keepMetadata = keepMetadata
        BatchToolView(
            toolName: "Convert Images", accepts: ImageCodec.inputTypes, actionTitle: "Convert",
            dropPrompt: "Drop images or a folder", canRun: format != .webp || canWriteWebP
        ) {
            OptionsPanel {
                OptionRow("Format") {
                    Picker("Format", selection: $format) {
                        ForEach(ImageFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                if format.isLossy {
                    OptionRow("Quality") { PercentSlider(value: $quality, range: 0.1...1) }
                }
                OptionRow("Keep metadata") { Toggle("Keep metadata", isOn: $keepMetadata).toggleStyle(.switch) }
                OptionNote(hint)
                if format == .webp && !canWriteWebP { ErrorBanner(WebPEncoder.missingMessage) }
            }
            .task { canWriteWebP = await WebPEncoder.backend() != nil }
        } process: { job in
            try await offMain {
                let source = try ImageCodec.load(job.input)
                let output = Output.url(for: job.input, in: job.outputFolder, ext: format.ext)
                try await ImageCodec.write(
                    source.image, to: output, as: format, quality: quality,
                    properties: keepMetadata ? ImageCodec.keptMetadata(source.properties) : [:]
                )
                return [output]
            }
        }
    }

    private var hint: String {
        switch format {
        case .jpeg: "Opens everywhere. See-through areas become white."
        case .png: "Lossless, keeps transparency. Large for photos."
        case .heic: "Small files; best for Apple devices."
        case .tiff: "Lossless, for print and editing. Large files."
        case .webp: "Small files for the web, with transparency."
        }
    }
}
