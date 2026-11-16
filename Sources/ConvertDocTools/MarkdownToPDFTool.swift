import SwiftUI
import KitCore

struct MarkdownToPDFView: View {
    @State private var style: MarkdownStyle = .clean
    @State private var paper: PaperSize = .letter

    var body: some View {
        BatchToolView(toolName: "Markdown to PDF", accepts: fileTypes(["md", "markdown", "txt"]), actionTitle: "Convert", dropPrompt: "Drop Markdown files here") {
            OptionsPanel {
                OptionRow("Style") {
                    Picker("Style", selection: $style) { ForEach(MarkdownStyle.allCases) { Text($0.rawValue).tag($0) } }
                        .frame(width: 130)
                }
                OptionRow("Paper") {
                    Picker("Paper", selection: $paper) { ForEach(PaperSize.allCases) { Text($0.rawValue).tag($0) } }
                        .frame(width: 100)
                }
                OptionNote("Images next to the file are embedded. Images linked by web address are downloaded while converting.")
            }
        } process: { [style, paper] job in
            [try await Self.convert(job.input, in: job.outputFolder, style: style, paper: paper)]
        }
    }

    @MainActor
    static func convert(_ input: URL, in folder: URL, style: MarkdownStyle, paper: PaperSize,
                        onWarning: ((String) -> Void)? = nil) async throws -> URL {
        let markdown = try DocConversion.readText(input)
        let name = input.deletingPathExtension().lastPathComponent
        let html = MarkdownHTML.page(from: markdown, title: name, style: style, baseURL: input.deletingLastPathComponent())
        // The page sits beside the Markdown file so the file's folder can be the only readable location.
        // If that folder is read-only, fall back to a scratch folder (relative pictures then won't load).
        let documentFolder = input.deletingLastPathComponent()
        var page = documentFolder.appendingPathComponent(".multitool-\(UUID().uuidString).html")
        var readAccess = documentFolder
        defer { try? FileManager.default.removeItem(at: page) }
        do {
            try html.write(to: page, atomically: true, encoding: .utf8)
        } catch {
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("md-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            page = scratch.appendingPathComponent("page.html")
            readAccess = scratch
            try html.write(to: page, atomically: true, encoding: .utf8)
        }
        // No page scripts; web pictures still load because the converter advertises them.
        let tall = try await WebPDFRenderer.render(.file(page, readAccess: readAccess), width: 720, scriptsEnabled: false) {
            onWarning?("The document is very long and was cut off at the end.")
        }
        let data = try PDFPaginator.paginate(tall, paper: paper.size, margin: 54)
        let target = Output.url(for: input, in: folder, ext: "pdf")
        try data.write(to: target)
        return target
    }
}
