import SwiftUI
import KitCore

struct ExcelToPDFView: View {
    static let engines: [OfficeEngine] = [.numbers, .libreOffice, .builtIn]
    @State private var engine: OfficeEngine = OfficeEngine.available(from: engines).first ?? .builtIn

    var body: some View {
        BatchToolView(toolName: "Excel to PDF", accepts: fileTypes(["xlsx", "xls", "csv", "tsv", "numbers", "ods"]), actionTitle: "Convert", dropPrompt: "Drop spreadsheets here") {
            OptionsPanel {
                EnginePicker(engines: Self.engines, selection: $engine)
                if engine == .builtIn {
                    OptionNote("Built-in handles CSV and TSV only. For Excel, Numbers or ODS files install Numbers or LibreOffice.")
                }
            }
        } process: { [engine] job in
            if engine == .builtIn { return [try await Self.convertCSV(job.input, in: job.outputFolder)] }
            return [try await OfficeEngine.convert(job.input, engine: engine, in: job.outputFolder)]
        }
    }

    @MainActor
    static func convertCSV(_ input: URL, in folder: URL) async throws -> URL {
        let ext = input.pathExtension.lowercased()
        guard ext == "csv" || ext == "tsv" else {
            throw ToolError("Built-in handles CSV and TSV only. Pick Numbers or LibreOffice for \(input.lastPathComponent).")
        }
        let text = try DocConversion.readText(input)
        let rows = CSVTable.parse(text, delimiter: ext == "tsv" ? "\t" : CSVTable.guessDelimiter(text))
        guard !rows.isEmpty else { throw ToolError("\(input.lastPathComponent) is empty.") }
        let html = CSVTable.html(rows: rows, title: input.lastPathComponent)
        let tall = try await WebPDFRenderer.render(.html(html), width: 1000)
        let landscape = CGSize(width: PaperSize.letter.size.height, height: PaperSize.letter.size.width)
        let data = try PDFPaginator.paginate(tall, paper: landscape, margin: 36)
        let target = Output.url(for: input, in: folder, ext: "pdf")
        try data.write(to: target)
        return target
    }
}
