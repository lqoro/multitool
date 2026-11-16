import SwiftUI
import KitCore

struct SearchableTool: View {
    @State private var existing = ExistingTextPolicy.leave

    var body: some View {
        BatchToolView(toolName: "Make PDF Searchable", accepts: [.pdf], actionTitle: "Make Searchable", dropPrompt: "Drop scanned PDFs") {
            OptionsPanel {
                OptionRow("Pages that already have text") {
                    Picker("", selection: $existing) {
                        ForEach(ExistingTextPolicy.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                OptionNote(existing == .leave
                    ? "Only pages without text are read. They keep their look."
                    : "Pages with text are redrawn as 300 dpi images and read again, which can make the file bigger.")
                OptionNote("Text is recognised on this Mac. The language is detected automatically.")
            }
        } process: { job in
            let policy = existing
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "pdf")
            try await offMain {
                let document = try PDFOps.open(job.input)
                try PDFOps.write(try PDFOCR.makeSearchable(document, existing: policy, progress: job.progress), to: output)
            }
            return [output]
        }
    }
}
