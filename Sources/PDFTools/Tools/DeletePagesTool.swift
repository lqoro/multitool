import SwiftUI
import PDFKit
import KitCore

struct DeletePagesTool: View {
    @StateObject private var session = PDFSession()
    @State private var pages: [PageEdit] = []
    @State private var marked = Set<PageEdit.ID>()
    @State private var typed = ""
    @State private var typedError: String?

    var body: some View {
        SingleDocumentView(session: session) { document in
            PageGrid(document: document, pages: pages, selection: $marked, style: .remove)
                .task(id: session.url) {
                    pages = .original(count: document.pageCount)
                    marked = []
                }
        } sidebar: { document in
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Pages to remove", subtitle: "\(marked.count) of \(pages.count) marked. Click a page to mark it.") {
                    HStack {
                        Button("Invert") { marked = Set(pages.map(\.id)).subtracting(marked) }
                        Button("Keep All") { marked = [] }
                    }
                    RangeEntry(text: $typed, error: $typedError, buttonTitle: "Mark") {
                        let indexes = Set(try PageRanges.pages(typed, pageCount: document.pageCount))
                        marked.formUnion(pages.filter { indexes.contains($0.sourceIndex) }.map(\.id))
                    }
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: "Delete Pages",
                           disabled: marked.isEmpty || marked.count == pages.count,
                           note: marked.count == pages.count && !pages.isEmpty ? "Keep at least one page." : nil) {
                    let removed = Set(pages.filter { marked.contains($0.id) }.map(\.sourceIndex))
                    let name = session.baseName
                    session.run(toolName: "Delete Pages") { folder, _ in
                        [try save(try PDFOps.deleting(removed, from: document), in: folder, name: name)]
                    }
                }
            }
        }
    }
}

/// "Type pages: [1-3, 7]  [Mark]" with the parse error shown under it.
struct RangeEntry: View {
    @Binding var text: String
    @Binding var error: String?
    let buttonTitle: String
    let apply: () throws -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Pages, such as 1-3, 7, 10-", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(run)
                Button(buttonTitle, action: run).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    private func run() {
        do {
            try apply()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
