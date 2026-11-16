import SwiftUI
import PDFKit
import KitCore

struct ExtractPagesTool: View {
    @StateObject private var session = PDFSession()
    @State private var pages: [PageEdit] = []
    @State private var selection = Set<PageEdit.ID>()
    @State private var separateFiles = false
    @State private var typed = ""
    @State private var typedError: String?

    var body: some View {
        SingleDocumentView(session: session) { document in
            PageGrid(document: document, pages: pages, selection: $selection)
                .task(id: session.url) {
                    pages = .original(count: document.pageCount)
                    selection = []
                }
        } sidebar: { document in
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Pages to keep", subtitle: "\(selection.count) of \(pages.count) selected. Click pages to select them.") {
                    HStack {
                        Button("Select All") { selection = Set(pages.map(\.id)) }
                        Button("Select None") { selection = [] }
                    }
                    RangeEntry(text: $typed, error: $typedError, buttonTitle: "Select") {
                        let indexes = Set(try PageRanges.pages(typed, pageCount: document.pageCount))
                        selection.formUnion(pages.filter { indexes.contains($0.sourceIndex) }.map(\.id))
                    }
                    OptionRow("Separate files") { Toggle("", isOn: $separateFiles).toggleStyle(.switch) }
                    OptionNote(separateFiles ? "Each selected page is saved as its own PDF." : "The selected pages are saved together as one PDF.")
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: "Extract", disabled: selection.isEmpty) { export(document) }
            }
        }
    }

    private func export(_ document: PDFDocument) {
        let chosen = pages.filter { selection.contains($0.id) }.map(\.sourceIndex).sorted()
        let separate = separateFiles, name = session.baseName
        session.run(toolName: "Extract Pages") { folder, progress in
            let groups = separate ? chosen.map { [$0] } : [chosen]
            return try groups.enumerated().map { index, group in
                progress(Double(index + 1) / Double(groups.count))
                return try save(try PDFOps.pages(group, of: document), in: folder, name: "\(name) \(PageRanges.label(for: group))")
            }
        }
    }
}
