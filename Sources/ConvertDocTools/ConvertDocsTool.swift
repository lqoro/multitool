import SwiftUI
import KitCore

struct ConvertDocsView: View {
    @State private var format: DocFormat = .docx

    var body: some View {
        BatchToolView(toolName: "Convert Documents", accepts: fileTypes(DocFormat.inputExtensions), actionTitle: "Convert", dropPrompt: "Drop documents here") {
            OptionsPanel {
                OptionRow("Convert to") {
                    Picker("Convert to", selection: $format) {
                        ForEach(DocFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .frame(width: 160)
                }
                OptionNote("Text, fonts, bold and italic, lists and links come across. Tracked changes, comments and complex layouts do not. Pictures are kept for HTML (saved in a folder with the page), RTF (saved as RTFD when a document has pictures) and Markdown (in a folder beside the file). DOCX, DOC and ODT outputs do not carry pictures.")
            }
        } process: { [format] job in
            try await DocConversion.convert(job.input, to: format, in: job.outputFolder)
        }
    }
}
