import SwiftUI
import PDFKit
import KitCore

struct PDFToWordView: View {
    @State private var output: PDFTextRebuild.Output = .docx
    @State private var pageBreaks = true
    @State private var ocr = true

    var body: some View {
        BatchToolView(toolName: "PDF to Word", accepts: [.pdf], actionTitle: "Convert", dropPrompt: "Drop PDFs here") {
            OptionsPanel {
                OptionRow("Format") {
                    Picker("Format", selection: $output) {
                        ForEach(PDFTextRebuild.Output.allCases) { Text($0.title).tag($0) }
                    }
                    .frame(width: 150)
                }
                OptionRow("Page per PDF page") { Toggle("", isOn: $pageBreaks) }
                OptionRow("Read scanned pages") { Toggle("", isOn: $ocr) }
                OptionNote("Headings, paragraphs and lists are rebuilt as plain text. Columns, tables and pictures are not recreated. Scanned pages are read on this Mac.")
            }
        } process: { [output, pageBreaks, ocr] job in
            let target = Output.url(for: job.input, in: job.outputFolder, ext: output.rawValue)
            let input = job.input
            let report = job.progress
            try await offMain {
                guard let document = PDFDocument(url: input) else { throw ToolError("\(input.lastPathComponent) is not a readable PDF.") }
                if document.isLocked { throw ToolError("\(input.lastPathComponent) is password protected.") }
                let converted = try PDFTextRebuild.convert(document, pageBreaks: pageBreaks, ocr: ocr, progress: report)
                if converted.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw ToolError(ocr ? "No text could be found in this PDF." : "This PDF has no text. Turn on Read scanned pages.")
                }
                try PDFTextRebuild.data(for: converted.text, as: output).write(to: target)
            }
            return [target]
        }
    }
}
