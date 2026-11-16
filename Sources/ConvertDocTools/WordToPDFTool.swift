import SwiftUI
import KitCore

struct WordToPDFView: View {
    static let engines: [OfficeEngine] = [.pages, .libreOffice, .builtIn]
    @State private var engine: OfficeEngine = .builtIn
    @State private var paper: PaperSize = .letter

    var body: some View {
        BatchToolView(toolName: "Word to PDF", accepts: fileTypes(["docx", "doc", "rtf", "rtfd", "odt", "txt", "html", "htm"]), actionTitle: "Convert", dropPrompt: "Drop documents here") {
            OptionsPanel {
                EnginePicker(engines: Self.engines, selection: $engine)
                OptionRow("Paper") {
                    Picker("Paper", selection: $paper) { ForEach(PaperSize.allCases) { Text($0.rawValue).tag($0) } }
                        .frame(width: 100).disabled(engine != .builtIn)
                }
                OptionNote("Pages and LibreOffice keep the original layout and paper size. Built-in needs no other app and applies the paper size above.")
            }
        } process: { [engine, paper] job in
            if engine == .builtIn { return [try await Self.convertBuiltIn(job.input, in: job.outputFolder, paper: paper)] }
            return [try await OfficeEngine.convert(job.input, engine: engine, in: job.outputFolder)]
        }
    }

    @MainActor
    static func convertBuiltIn(_ input: URL, in folder: URL, paper: PaperSize) async throws -> URL {
        let text = try await AttributedReader.read(input)
        guard text.length > 0 else { throw ToolError("\(input.lastPathComponent) is empty.") }
        let data = try BuiltInPDF.render(text, paper: paper.size)
        let target = Output.url(for: input, in: folder, ext: "pdf")
        try data.write(to: target)
        return target
    }
}
