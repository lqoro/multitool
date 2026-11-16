import SwiftUI
import KitCore

struct PDFToImagesView: View {
    @State private var format: PageImageFormat = .png
    @State private var dpi = 150.0

    var body: some View {
        BatchToolView(toolName: "PDF to Images", accepts: [.pdf], actionTitle: "Convert", dropPrompt: "Drop PDFs here") {
            OptionsPanel {
                OptionRow("Format") {
                    Picker("Format", selection: $format) {
                        ForEach(PageImageFormat.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).frame(width: 170)
                }
                OptionRow("Resolution") {
                    Picker("Resolution", selection: $dpi) {
                        Text("72 dpi").tag(72.0)
                        Text("150 dpi").tag(150.0)
                        Text("300 dpi").tag(300.0)
                    }
                    .frame(width: 110)
                }
                OptionNote("PNG keeps text sharp, JPEG is smaller, HEIC is about half the size of JPEG. A PDF with several pages gets its own folder.")
            }
        } process: { [format, dpi] job in
            let input = job.input, folder = job.outputFolder, report = job.progress
            return try await offMain { try PDFToImages.export(input, format: format, dpi: dpi, into: folder, progress: report) }
        }
    }
}
