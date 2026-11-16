import SwiftUI
import PDFKit
import KitCore

struct OrganizeTool: View {
    @StateObject private var session = PDFSession()
    @State private var pages: [PageEdit] = []
    @State private var selection = Set<PageEdit.ID>()

    var body: some View {
        SingleDocumentView(session: session) { document in
            PageGrid(document: document, pages: pages, selection: $selection) { id, target in
                pages = pages.moving(id, to: target)
            }
            .task(id: session.url) { revert(document) }
        } sidebar: { document in
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Pages", subtitle: "\(selection.count) of \(pages.count) selected. Drag pages to reorder.") {
                    HStack {
                        Button { rotate(-90) } label: { Label("Rotate Left", systemImage: "rotate.left") }
                        Button { rotate(90) } label: { Label("Rotate Right", systemImage: "rotate.right") }
                    }
                    .disabled(selection.isEmpty)
                    HStack {
                        Button("Delete", role: .destructive) {
                            pages = pages.filter { !selection.contains($0.id) }
                            selection = []
                        }
                        .disabled(selection.isEmpty || selection.count >= pages.count)
                        Spacer()
                        Button(selection.count == pages.count ? "Select None" : "Select All") {
                            selection = selection.count == pages.count ? [] : Set(pages.map(\.id))
                        }
                    }
                    Button("Revert to Original") { revert(document) }
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: "Export PDF", disabled: pages.isEmpty) { export(document) }
            }
        }
    }

    private func rotate(_ degrees: Int) {
        pages = pages.map { edit in
            guard selection.contains(edit.id) else { return edit }
            var turned = edit
            turned.rotation = (((edit.rotation + degrees) % 360) + 360) % 360
            return turned
        }
    }

    private func revert(_ document: PDFDocument) {
        pages = .original(count: document.pageCount)
        selection = []
    }

    private func export(_ document: PDFDocument) {
        let edits = pages, name = session.baseName
        session.run(toolName: "Organize PDF") { folder, _ in
            [try save(try PDFOps.organized(document, edits: edits), in: folder, name: name)]
        }
    }
}
